class_name GitHubProvider
extends SyncProvider
## A folder in a GitHub repository through the official REST API (no git binary, no clone): the same layout and file
## format as FolderProvider (Markdown with dmc_* frontmatter). ONE commit per sync run (git database API), so the
## repository history is a readable backup; deleted notes stay recoverable from the history.
##
##   list   GET   /repos/{o}/{r}/git/ref/heads/{branch}               (head commit; 409 = empty repository)
##          GET   /repos/{o}/{r}/git/trees/{head}?recursive=1          (blob SHAs = cheap change detection)
##   read   GET   /repos/{o}/{r}/git/blobs/{sha}                      (base64, files up to 100 MB)
##   write / delete / move / make_dir / remove_dir are STAGED in memory (blob SHA computed locally); the engine calls
##   commit_changes() once at the end of the run:
##          POST  /git/blobs (new contents) → POST /git/trees {base_tree} → POST /git/commits {parents: [head]}
##          → PATCH /git/refs/heads/{branch} {force: false}
##   The non-forced ref update is the write guard: when anything was pushed to the branch since the listing, GitHub
##   refuses it ("not a fast forward"), nothing is changed and the engine rolls its state back (next run).
##   An EMPTY repository gets its first commit through the contents API (PUT /contents/{path}), then as above.
##
## config: {repo: "owner/name" or a github.com link, branch ("" = default branch), dir (sub-folder, "" = root),
##          token (fine-grained personal access token with "Contents: read and write" on that one repository;
##          kept in the keychain, see SyncSecrets)}
## On the go: GitHub's web editor / github.dev, Working Copy (iOS), GitJournal, Obsidian with the Git plugin.
## Empty note folders are kept with an empty ".gitkeep" file (git itself has no empty directories).

const API := "https://api.github.com"
const API_VERSION := "2022-11-28"
const MIN_INTERVAL_MS := 250
const MAX_RETRIES := 2
const MAX_FILE := 50_000_000            # GitHub warns above 50 MB and refuses files above 100 MB
const COMMIT_PREFIX := "Table Imp: "
const KEEP_FILE := ".gitkeep"

var _branch := ""
var _shas: Dictionary = {}               # rel path -> blob sha of the visible .md notes (listing + staged changes)
var _files: Dictionary = {}              # rel path -> blob sha of EVERY file below the folder (also hidden ones)
var _base: Dictionary = {}               # the same for the listed commit (before the staged changes)
var _head := ""                          # commit the listing was made from ("" = empty repository)
var _tree := ""                          # its tree
var _stage: Dictionary = {}              # rel path -> {sha ("" = delete), bytes, upload: bool}, in staging order
var _lines: PackedStringArray = []       # commit message lines
## Directories (lower-case, relative) that the staged changes leave without any file — git drops them, the engine
## must not read that as "the user deleted the folder in the target".
var pruned: Dictionary = {}


func _init(cfg: Dictionary = {}) -> void:
	super(cfg)
	_branch = str(cfg.get("branch", "")).strip_edges()


func capabilities() -> Dictionary:
	return {"frontmatter": true, "folders": true, "note_folders": true, "delete": true, "rename": true, "two_way": true,
		"lossy": false, "threaded": false}

# ================================================================ static helpers (pure)

## "owner/name", "https://github.com/owner/name(.git)(/tree/…)", "git@github.com:owner/name.git" -> "owner/name" ("" if invalid)
static func normalize_repo(text: String) -> String:
	var s := text.strip_edges().trim_suffix("/")
	for p in ["https://github.com/", "http://github.com/", "github.com/", "git@github.com:"]:
		if s.to_lower().begins_with(p):
			s = s.substr(p.length())
	s = s.trim_suffix(".git")
	var parts := s.split("/", false)
	if parts.size() < 2:
		return ""
	var owner := parts[0]
	var name := parts[1].trim_suffix(".git")
	for part in [owner, name]:
		for ch in part:
			if not (ch.is_valid_identifier() or ch.is_valid_int() or ch in ["-", ".", "_"]):
				return ""
	return "%s/%s" % [owner, name]


## The git blob SHA-1 of a file content ("blob <size>\0<content>"), as GitHub reports it in tree listings.
static func blob_sha(bytes: PackedByteArray) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA1)
	hc.update(("blob %d" % bytes.size()).to_utf8_buffer())
	hc.update(PackedByteArray([0]))
	if not bytes.is_empty():
		hc.update(bytes)
	return hc.finish().hex_encode()


static func _b64(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes) if not bytes.is_empty() else ""


## Commit message for the staged changes: one line for a single change, otherwise a summary line and a list.
static func commit_message(lines: PackedStringArray) -> String:
	if lines.size() == 1:
		return COMMIT_PREFIX + lines[0]
	var head := COMMIT_PREFIX + I18n.t("%d changes") % lines.size()
	return head + "\n\n" + "\n".join(Array(lines).map(func(l: String) -> String: return "- " + l))


static func encode_path(rel: String) -> String:
	var segs := PackedStringArray()
	for s in rel.split("/", false):
		segs.append(s.uri_encode())
	return "/".join(segs)


static func headers(token: String) -> Array:
	return ["Authorization: Bearer " + token.strip_edges(), "Accept: application/vnd.github+json",
		"X-GitHub-Api-Version: " + API_VERSION, "Content-Type: application/json"]


## Translated message for a failed call.
static func error_message(code: int, data: Variant, net_error: String = "") -> String:
	var msg := str((data as Dictionary).get("message", "")) if data is Dictionary else ""
	match code:
		0:
			return I18n.t("GitHub not reachable (%s).") % net_error if not net_error.is_empty() else I18n.t("GitHub not reachable.")
		401:
			return I18n.t("GitHub refused the token (expired or wrong).")
		403:
			if msg.to_lower().contains("rate limit"):
				return I18n.t("GitHub rate limit reached – try again in an hour.")
			return I18n.t("The token may not write to this repository (it needs “Contents: Read and write”).")
		404:
			return I18n.t("Repository, branch or file not found – or the token has no access to the repository.")
		409, 422:
			return I18n.t("Changed on GitHub during the sync – it follows in the next run.")
	if code >= 500:
		return I18n.t("GitHub server error (HTTP %d) – try again later.") % code
	return I18n.t("Unexpected answer from GitHub (HTTP %d): %s") % [code, msg]


## git/trees answer -> {ok, files: [{path, sha}] (visible notes), all: {path: sha} (every blob below dir), truncated}
static func parse_tree(data: Variant, dir: String) -> Dictionary:
	if not (data is Dictionary) or not ((data as Dictionary).get("tree") is Array):
		return {"ok": false, "files": [], "all": {}, "truncated": false}
	var files: Array[Dictionary] = []
	var all := {}
	var prefix := dir.trim_suffix("/") + "/" if not dir.is_empty() else ""
	for it in data["tree"]:
		if not (it is Dictionary) or str(it.get("type", "")) != "blob":
			continue
		var p := str(it.get("path", ""))
		if not prefix.is_empty():
			if not p.begins_with(prefix):
				continue
			p = p.substr(prefix.length())
		all[p] = str(it.get("sha", ""))
		var hidden := false
		for seg in p.split("/"):
			if seg.begins_with("."):
				hidden = true
		if hidden or not p.to_lower().ends_with(".md") or FolderProvider.is_conflict_copy(p.get_file()):
			continue
		files.append({"path": p, "sha": str(it.get("sha", ""))})
	return {"ok": true, "files": files, "all": all, "truncated": bool(data.get("truncated", false))}

# ================================================================ calls

func _token() -> String:
	return str(config.get("token", "")).strip_edges()


func _repo() -> String:
	return normalize_repo(str(config.get("repo", "")))


func _dir() -> String:
	return SyncLayout.clean_folder(str(config.get("dir", "")))


func _full(rel: String) -> String:
	return _dir().path_join(rel) if not _dir().is_empty() else rel


## -> {ok, code, data, error}. Overridden by tests (in-memory GitHub).
func _call(method: int, path: String, body: Variant = null) -> Dictionary:
	if _token().is_empty():
		return {"ok": false, "code": 0, "data": null, "error": I18n.t("No GitHub token set.")}
	var tree := Engine.get_main_loop() as SceneTree
	var http: Node = tree.root.get_node("Http")
	var res := {}
	var payload := ""
	if body != null:
		# syncimg-fix: a picture blob body (base64, up to ~67 MB) is serialised off the main thread
		if _is_big(body):
			payload = await SyncAttach.off_main(func() -> String: return JSON.stringify(body))
		else:
			payload = JSON.stringify(body)
	for attempt in MAX_RETRIES + 1:
		res = await http.fetch(API + path, {"method": method, "body": payload,
			"headers": headers(_token()), "min_interval_ms": MIN_INTERVAL_MS, "timeout": 40 if not _is_big(body) else 300})
		var code := int(res.get("code", 0))
		var hdrs: Dictionary = res.get("headers", {})
		if (code == 429 or (code == 403 and str(hdrs.get("retry-after", "")) != "")) and attempt < MAX_RETRIES:
			await tree.create_timer(clampf(str(hdrs.get("retry-after", "5")).to_float(), 1.0, 60.0)).timeout
			continue
		break
	var raw: PackedByteArray = res.get("body", PackedByteArray())
	var data: Variant = null
	if raw.size() > BIG_BODY:
		data = await SyncAttach.off_main(func() -> Variant: return SyncHttp.json(res))      # a picture blob answer
	else:
		data = http.json(res)
	var c := int(res.get("code", 0))
	if not res.get("ok", false) or c >= 400:
		return {"ok": false, "code": c, "data": data, "error": error_message(c, data, str(res.get("error", "")))}
	return {"ok": true, "code": c, "data": data, "error": ""}


const BIG_BODY := 256 * 1024


static func _is_big(body: Variant) -> bool:
	return body is Dictionary and str((body as Dictionary).get("content", "")).length() > BIG_BODY


func _ensure_branch() -> Dictionary:
	if not _branch.is_empty():
		return {"ok": true}
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s" % _repo())
	if not r["ok"]:
		return r
	_branch = str((r["data"] as Dictionary).get("default_branch", "main")) if r["data"] is Dictionary else "main"
	return {"ok": true}


func check() -> Dictionary:
	if _token().is_empty():
		return fail(I18n.t("Please enter the access token."))
	if _repo().is_empty():
		return fail(I18n.t("Please enter the repository as owner/name."))
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s" % _repo())
	if not r["ok"]:
		return fail(r["error"])
	var data: Dictionary = r["data"] if r["data"] is Dictionary else {}
	var perms: Dictionary = data.get("permissions", {}) if data.get("permissions") is Dictionary else {}
	if perms.has("push") and not bool(perms["push"]):
		return fail(I18n.t("The token may not write to this repository (it needs “Contents: Read and write”)."))
	if _branch.is_empty():
		_branch = str(data.get("default_branch", "main"))
	var listing: Dictionary = await list_remote()
	if not listing.get("ok", false):
		return fail(str(listing.get("error", "")))
	var count := (listing.get("entries", []) as Array).size()
	var info := (I18n.t("Connected to %s (%s) – %d Markdown file.") if count == 1 else I18n.t("Connected to %s (%s) – %d Markdown files.")) % [_repo(), _branch, count]
	if bool(data.get("private", true)) == false:
		info += " " + I18n.t("Note: this repository is PUBLIC – everyone can read your notes.")
	return {"ok": true, "error": "", "info": info}


func list_remote() -> Dictionary:
	if _repo().is_empty():
		return {"ok": false, "error": I18n.t("Please enter the repository as owner/name."), "entries": [], "warnings": []}
	var b: Dictionary = await _ensure_branch()
	if not b["ok"]:
		return {"ok": false, "error": b["error"], "entries": [], "warnings": []}
	_shas.clear()
	_files.clear()
	_base.clear()
	_stage.clear()
	_lines.clear()
	pruned.clear()
	_head = ""
	_tree = ""
	var ref: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/ref/heads/%s" % [_repo(), encode_path(_branch)])
	if not ref["ok"]:
		if int(ref["code"]) == 409:
			return {"ok": true, "error": "", "entries": [], "warnings": []}          # empty repository
		return {"ok": false, "error": ref["error"], "entries": [], "warnings": []}
	var obj: Variant = (ref["data"] as Dictionary).get("object") if ref["data"] is Dictionary else null
	if not (obj is Dictionary) or str(obj.get("sha", "")).is_empty():
		return {"ok": false, "error": I18n.t("Unexpected answer from GitHub (no file list)."), "entries": [], "warnings": []}
	var head := str(obj["sha"])
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/trees/%s?recursive=1" % [_repo(), head])
	if not r["ok"]:
		return {"ok": false, "error": r["error"], "entries": [], "warnings": []}
	var t := parse_tree(r["data"], _dir())
	if not t["ok"]:
		return {"ok": false, "error": I18n.t("Unexpected answer from GitHub (no file list)."), "entries": [], "warnings": []}
	if t["truncated"]:
		return {"ok": false, "error": I18n.t("The repository is too large for a complete file list – use a smaller repository for your notes."), "entries": [], "warnings": []}
	_head = head
	_tree = str((r["data"] as Dictionary).get("sha", ""))
	_files = t["all"]
	_base = (t["all"] as Dictionary).duplicate()
	var entries: Array[Dictionary] = []
	for f: Dictionary in t["files"]:
		_shas[str(f["path"])] = str(f["sha"])
		entries.append({"remote_id": str(f["path"]), "path": str(f["path"]), "mtime": 0, "rev": str(f["sha"])})
	return {"ok": true, "error": "", "entries": entries, "warnings": []}


func read(remote_id: String) -> Dictionary:
	if _stage.has(remote_id):
		var st: Dictionary = _stage[remote_id]
		if str(st["sha"]).is_empty():
			return fail(I18n.t("Not found on GitHub: %s") % remote_id)
		if st["upload"]:
			return {"ok": true, "error": "", "markdown": (st["bytes"] as PackedByteArray).get_string_from_utf8(), "mtime": 0, "rev": str(st["sha"])}
	var sha := str(_files.get(remote_id, ""))
	if sha.is_empty():
		return await _read_contents(remote_id)
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/blobs/%s" % [_repo(), sha])
	if not r["ok"]:
		return fail(r["error"])
	var data: Dictionary = r["data"] if r["data"] is Dictionary else {}
	if str(data.get("encoding", "base64")) != "base64":
		return fail(I18n.t("Unexpected answer from GitHub (HTTP %d): %s") % [200, "encoding"])
	var text := Marshalls.base64_to_raw(str(data.get("content", "")).replace("\n", "")).get_string_from_utf8()
	return {"ok": true, "error": "", "markdown": text, "mtime": 0, "rev": sha}


## A file the listing does not know (e.g. created after it): read through the contents API.
func _read_contents(remote_id: String) -> Dictionary:
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/contents/%s?ref=%s" % [_repo(), encode_path(_full(remote_id)), _branch.uri_encode()])
	if not r["ok"]:
		return fail(r["error"])
	var data: Dictionary = r["data"] if r["data"] is Dictionary else {}
	if str(data.get("encoding", "")) != "base64":
		return fail(I18n.t("The file is too large for the GitHub API (over 1 MB)."), {"skip": true})
	var text := Marshalls.base64_to_raw(str(data.get("content", "")).replace("\n", "")).get_string_from_utf8()
	return {"ok": true, "error": "", "markdown": text, "mtime": 0, "rev": str(data.get("sha", ""))}


## Staged: the content goes to GitHub with the commit at the end of the run (commit_changes).
func write(remote_id: String, path: String, markdown: String, meta: Dictionary = {}) -> Dictionary:
	var rel := remote_id if not remote_id.is_empty() else path
	if rel.is_empty():
		return fail(I18n.t("No target path."))
	var bytes := markdown.to_utf8_buffer()
	if bytes.size() > MAX_FILE:
		return fail(I18n.t("The note is larger than 50 MB and cannot be sent to GitHub."), {"skip": true})
	var b: Dictionary = await _ensure_branch()
	if not b["ok"]:
		return fail(b["error"])
	var sha := blob_sha(bytes)
	if str(_files.get(rel, "")) == sha and not _stage.has(rel):
		return {"ok": true, "error": "", "remote_id": rel, "path": rel, "mtime": 0, "rev": sha}      # unchanged
	var known := _files.has(rel)
	_stage_put(rel, sha, bytes, true)
	_shas[rel] = sha
	var title := str(meta.get("title", rel.get_file().get_basename()))
	_lines.append(title if known else I18n.t("add %s") % title)
	return {"ok": true, "error": "", "remote_id": rel, "path": rel, "mtime": 0, "rev": sha}


func delete(remote_id: String) -> Dictionary:
	if not _files.has(remote_id):
		return {"ok": true, "error": ""}            # already gone
	_stage_remove(remote_id)
	_shas.erase(remote_id)
	_lines.append(I18n.t("delete %s") % remote_id.get_file().get_basename())
	_note_pruned(remote_id.get_base_dir())
	return {"ok": true, "error": ""}


func move(remote_id: String, new_path: String) -> Dictionary:
	if remote_id == new_path:
		return {"ok": true, "error": "", "remote_id": remote_id, "path": remote_id}
	if _files.has(new_path):
		return fail(I18n.t("Target already exists: %s") % new_path)
	if not _files.has(remote_id):
		return fail(I18n.t("Not found on GitHub: %s") % remote_id)
	var sha := str(_files[remote_id])
	var st: Dictionary = _stage.get(remote_id, {})
	# the content is already on GitHub (same blob) unless it was staged in this run
	_stage_put(new_path, sha, st.get("bytes", PackedByteArray()), bool(st.get("upload", false)))
	_stage_remove(remote_id)
	if _shas.has(remote_id):
		_shas.erase(remote_id)
		_shas[new_path] = sha
	_lines.append(I18n.t("move %s → %s") % [remote_id, new_path])
	if remote_id.get_base_dir() != new_path.get_base_dir():
		_note_pruned(remote_id.get_base_dir())
	return {"ok": true, "error": "", "remote_id": new_path, "path": new_path}


func _stage_put(rel: String, sha: String, bytes: PackedByteArray, upload: bool) -> void:
	_stage.erase(rel)                               # re-insert: staging order = commit order
	_stage[rel] = {"sha": sha, "bytes": bytes, "upload": upload}
	_files[rel] = sha


## Stage the removal of `rel`: a file of the listed commit is deleted in the tree, a file that was only staged in
## this run is simply not sent.
func _stage_remove(rel: String) -> void:
	_stage.erase(rel)
	if _base.has(rel):
		_stage[rel] = {"sha": "", "bytes": PackedByteArray(), "upload": false}
	_files.erase(rel)


## Record `dir` and its parents as pruned while no file is left below them.
func _note_pruned(dir: String) -> void:
	var d := dir
	while not d.is_empty() and d != ".":
		var prefix := d + "/"
		for f: String in _files:
			if f.begins_with(prefix):
				return
		pruned[d.to_lower()] = true
		d = d.get_base_dir()


## SyncEngine hook: send everything staged in this run as ONE commit. -> {ok, error, commit}
func commit_changes() -> Dictionary:
	if _stage.is_empty():
		return {"ok": true, "error": "", "commit": ""}
	if _head.is_empty():
		var boot: Dictionary = await _bootstrap()
		if not boot["ok"] or _stage.is_empty():
			return boot
	var entries: Array = []
	for rel: String in _stage:
		var st: Dictionary = _stage[rel]
		var sha := str(st["sha"])
		if st["upload"]:
			var data: PackedByteArray = st["bytes"]
			var b64 := ""
			if data.size() > BIG_BODY:
				b64 = await SyncAttach.off_main(func() -> String: return _b64(data))
			else:
				b64 = _b64(data)
			var bl: Dictionary = await _call(HTTPClient.METHOD_POST, "/repos/%s/git/blobs" % _repo(), {"content": b64, "encoding": "base64"})
			if not bl["ok"]:
				return fail(bl["error"])
			var got := str((bl["data"] as Dictionary).get("sha", "")) if bl["data"] is Dictionary else ""
			if not got.is_empty():
				sha = got
		entries.append({"path": _full(rel), "mode": "100644", "type": "blob", "sha": sha if not sha.is_empty() else null})
	var tr_res: Dictionary = await _call(HTTPClient.METHOD_POST, "/repos/%s/git/trees" % _repo(), {"base_tree": _tree, "tree": entries})
	if not tr_res["ok"]:
		return fail(tr_res["error"])
	var tree := str((tr_res["data"] as Dictionary).get("sha", "")) if tr_res["data"] is Dictionary else ""
	var cm: Dictionary = await _call(HTTPClient.METHOD_POST, "/repos/%s/git/commits" % _repo(), {"message": commit_message(_lines), "tree": tree, "parents": [_head]})
	if not cm["ok"]:
		return fail(cm["error"])
	var commit := str((cm["data"] as Dictionary).get("sha", "")) if cm["data"] is Dictionary else ""
	var up: Dictionary = await _call(HTTPClient.METHOD_PATCH, "/repos/%s/git/refs/heads/%s" % [_repo(), encode_path(_branch)], {"sha": commit, "force": false})
	if not up["ok"]:
		if int(up["code"]) in [409, 422]:
			return fail(I18n.t("someone else changed the branch on GitHub during the sync"))
		return fail(up["error"])
	_head = commit
	_tree = tree
	_stage.clear()
	_lines.clear()
	return {"ok": true, "error": "", "commit": commit}


## Empty repository: the git database API refuses to work before the first commit, so the first staged file is
## committed through the contents API; then the listing is read again and the rest follows as one commit.
func _bootstrap() -> Dictionary:
	var first := ""
	for rel: String in _stage:
		if (_stage[rel] as Dictionary)["upload"]:
			first = rel
			break
	if first.is_empty():
		_stage.clear()
		return {"ok": true, "error": "", "commit": ""}
	var st: Dictionary = _stage[first]
	var put: Dictionary = await _call(HTTPClient.METHOD_PUT, "/repos/%s/contents/%s" % [_repo(), encode_path(_full(first))],
		{"message": COMMIT_PREFIX + I18n.t("add %s") % first.get_file().get_basename(), "content": _b64(st["bytes"]), "branch": _branch})
	if not put["ok"]:
		return fail(put["error"])
	_stage.erase(first)
	var ref: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/ref/heads/%s" % [_repo(), encode_path(_branch)])
	var obj: Variant = (ref["data"] as Dictionary).get("object") if ref["ok"] and ref["data"] is Dictionary else null
	if not (obj is Dictionary):
		return fail(ref["error"] if not str(ref.get("error", "")).is_empty() else I18n.t("Unexpected answer from GitHub (no file list)."))
	_head = str(obj["sha"])
	var cm: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/commits/%s" % [_repo(), _head])
	var tree: Variant = (cm["data"] as Dictionary).get("tree") if cm["ok"] and cm["data"] is Dictionary else null
	if not (tree is Dictionary):
		return fail(cm["error"] if not str(cm.get("error", "")).is_empty() else I18n.t("Unexpected answer from GitHub (no file list)."))
	_tree = str(tree.get("sha", ""))
	return {"ok": true, "error": "", "commit": _head}

# ---------------------------------------------------------------- pictures (wave 9, syncimg; see SyncAttach)

## Same layout as the cloud folder ("attachments/", "<Campaign>/attachments/"). Pictures go into the same ONE commit
## of the run as git blobs (POST /git/blobs, base64): the git database API takes blobs up to 100 MB, unlike the
## contents API (1 MB for reads); like notes, pictures above MAX_FILE (50 MB, GitHub's own warning size) are not sent
## (clear problem message, the note text is synced anyway). The blob SHA is the revision: an unchanged picture is
## recognised without any transfer, also after a rename.
func attachment_caps() -> Dictionary:
	return {"kind": "path", "shared": true}


## -> {ok, files: {rel path: blob sha}} of every visible picture below the folder (after the staged changes).
func list_attachments() -> Dictionary:
	var out := {}
	for f: String in _files:
		if not SyncAttach.is_image_name(f):
			continue
		var hidden := false
		for seg in f.split("/"):
			if seg.begins_with("."):
				hidden = true
		if not hidden:
			out[f] = str(_files[f])
	return {"ok": true, "files": out}


func put_attachment(want: String, bytes: PackedByteArray, _name: String, opts: Dictionary = {}) -> Dictionary:
	if want.is_empty() or not SyncAttach.is_image_name(want):
		return fail(I18n.t("Not a supported picture – only pictures are synced."), {"skip": true})
	if bytes.size() > MAX_FILE:
		return fail(I18n.t("The picture is larger than 50 MB and cannot be sent to GitHub."), {"skip": true})
	var b: Dictionary = await _ensure_branch()
	if not b["ok"]:
		return fail(b["error"])
	var sha: String = await SyncAttach.off_main(func() -> String: return blob_sha(bytes))     # git SHA-1, off the main thread
	if str(_files.get(want, "")) == sha:
		return {"ok": true, "error": "", "ref": want, "rev": sha, "same": true}
	if _files.has(want) and not bool(opts.get("overwrite", false)):
		return fail(I18n.t("Target already exists: %s") % want, {"exists": true})
	var known := _files.has(want)
	_stage_put(want, sha, bytes, true)
	_lines.append((I18n.t("update picture %s") if known else I18n.t("add picture %s")) % want.get_file())
	return {"ok": true, "error": "", "ref": want, "rev": sha}


func get_attachment(ref: String) -> Dictionary:
	if _stage.has(ref) and bool(_stage[ref]["upload"]):
		return {"ok": true, "error": "", "bytes": _stage[ref]["bytes"], "name": ref.get_file(), "rev": str(_stage[ref]["sha"])}
	var sha := str(_files.get(ref, ""))
	if sha.is_empty() or not SyncAttach.is_image_name(ref):
		return fail(I18n.t("Not found on GitHub: %s") % ref, {"missing": true})
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/repos/%s/git/blobs/%s" % [_repo(), sha])
	if not r["ok"]:
		return fail(r["error"], {"missing": int(r["code"]) == 404})
	var data: Dictionary = r["data"] if r["data"] is Dictionary else {}
	var b64 := str(data.get("content", ""))
	var bytes: PackedByteArray = await SyncAttach.off_main(func() -> PackedByteArray: return Marshalls.base64_to_raw(b64.replace("\n", "")))
	return {"ok": true, "error": "", "bytes": bytes, "name": ref.get_file(), "rev": sha}


func move_attachment(ref: String, new_path: String) -> Dictionary:
	if not _files.has(ref):
		return fail(I18n.t("Not found on GitHub: %s") % ref)
	if _files.has(new_path):
		return fail(I18n.t("Target already exists: %s") % new_path)
	var sha := str(_files[ref])
	var st: Dictionary = _stage.get(ref, {})
	_stage_put(new_path, sha, st.get("bytes", PackedByteArray()), bool(st.get("upload", false)))
	_stage_remove(ref)
	_lines.append(I18n.t("rename picture %s → %s") % [ref.get_file(), new_path.get_file()])
	return {"ok": true, "error": "", "ref": new_path, "rev": sha}

# ---------------------------------------------------------------- note folders (.gitkeep)

## -> {ok, dirs, empty: {dir: true}} after the staged changes (empty = no visible file in the whole subtree).
func list_dirs() -> Dictionary:
	var dirs := {}
	var visible := {}
	for f: String in _files:
		var parts := f.split("/")
		var hidden_file := parts[parts.size() - 1].begins_with(".")
		var acc := ""
		for i in parts.size() - 1:
			if parts[i].begins_with("."):
				break
			acc = parts[i] if acc.is_empty() else acc + "/" + parts[i]
			dirs[acc] = true
			if not hidden_file:
				visible[acc] = true
	var empty := {}
	for d: String in dirs:
		if not visible.has(d):
			empty[d] = true
	return {"ok": true, "dirs": PackedStringArray(dirs.keys()), "empty": empty}


func make_dir(rel: String) -> Dictionary:
	if rel.is_empty():
		return fail(I18n.t("No target path."))
	for f: String in _files:
		if f.begins_with(rel + "/"):
			return {"ok": true, "error": ""}
	var keep := rel.path_join(KEEP_FILE)
	_stage_put(keep, blob_sha(PackedByteArray()), PackedByteArray(), true)
	_lines.append(I18n.t("folder %s") % rel)
	return {"ok": true, "error": ""}


## Removes a folder only when its subtree holds no visible file (hidden files like .gitkeep go with it).
func remove_dir(rel: String) -> Dictionary:
	if rel.is_empty():
		return fail("")
	var inside: Array[String] = []
	for f: String in _files:
		if f.begins_with(rel + "/"):
			var hidden := false
			for seg in f.substr(rel.length() + 1).split("/"):
				if seg.begins_with("."):
					hidden = true
			if not hidden:
				return fail(I18n.t("The folder is not empty."))
			inside.append(f)
	for f in inside:
		_stage_remove(f)
	if not inside.is_empty():
		_lines.append(I18n.t("remove folder %s") % rel)
	return {"ok": true, "error": ""}
