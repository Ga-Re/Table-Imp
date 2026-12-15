class_name WebDavProvider
extends SyncProvider
## WebDAV folder (Nextcloud, ownCloud, Synology, Koofr, mailbox.org, any WebDAV server): the same layout and
## file format as FolderProvider (Markdown with dmc_* frontmatter), but over the network. Two-way with diff3
## merges (the engine), ETags as cheap change detection ("rev") and as write guard: an existing file is only
## overwritten when its ETag still matches (If-Match), a new file is never written over one created meanwhile
## (If-None-Match: *). Deleted notes are MOVEd into "<root>/.trash/" (hidden, never listed).
##
## config: {url, user, token (password / app password — kept in the keychain, see SyncSecrets),
##          tls_cert (optional PEM text of a certificate the user trusts for a self-signed server; public, not a secret)}
## Blocking network IO through WebDavClient -> capability `threaded` (NotesSync runs it on a worker thread).

const TRASH_DIR := ".trash"
## Hidden temporary name of a note during a case-only rename: ".dmc-rename-<unix time>.<µs>-<New name>.md"
const RENAME_PREFIX := ".dmc-rename-"

var client: WebDavClient
## remote_id (decoded relative path) -> ETag, from the last listing / read / write
var _etags: Dictionary = {}
## decoded relative directories known to exist: lower-case key -> name as listed / created
var _dirs: Dictionary = {}
## directories renamed during this run (case-only folder renames): old relative path -> new relative path
var _alias: Dictionary = {}
## Depth "infinity" refused by the server -> walk the tree with Depth 1
var _finite := false
## Directories (lower-case, relative) this instance removed because moving / deleting a note left them empty —
## the engine must not read that as "the user deleted the folder in the target".
var pruned: Dictionary = {}
## The root folder may be created when it is missing (MKCOL). The engine allows it only while nothing has been
## synced with this target yet: a folder that disappeared later is reported instead of silently re-created empty.
var may_create_root := false
## A temporary rename name younger than this (seconds) may belong to a rename running right now on another device;
## older ones are left-overs of an interrupted rename and are restored / cleaned up by list_remote().
var leftover_age := 120
## hidden ".dmc-rename-…" files seen by the last walk (relative paths)
var _leftovers: Array[String] = []
## temporary names THIS target's sync left behind (rollback failed) — recovered in the next run regardless of their
## age; kept in <state dir>/webdav_stranded.json (SyncEngine hook set_state_dir)
var _stranded: Array = []
var _state_dir := ""
const STRANDED_FILE := "webdav_stranded.json"
var _images: Dictionary = {}                 # syncimg: rel path -> ETag of every picture (from the last listing)


## SyncEngine hook: the per-target state folder.
func set_state_dir(dir: String) -> void:
	_state_dir = dir
	var data: Variant = Store.read_json(dir.path_join(STRANDED_FILE), []) if not dir.is_empty() else []
	_stranded = data if data is Array else []


func _save_stranded() -> void:
	if _state_dir.is_empty():
		return
	if _stranded.is_empty():
		DirAccess.remove_absolute(_state_dir.path_join(STRANDED_FILE))
	else:
		Store.write_json(_state_dir.path_join(STRANDED_FILE), _stranded)


## SyncEngine hook: number of notes already synced with this target (before the listing).
func set_tracked_count(n: int) -> void:
	may_create_root = n == 0


func _init(cfg: Dictionary = {}) -> void:
	super(cfg)
	client = WebDavClient.new(str(cfg.get("url", "")), str(cfg.get("user", "")).strip_edges(), str(cfg.get("token", "")))
	client.trusted_pem = str(cfg.get("tls_cert", ""))


func capabilities() -> Dictionary:
	return {"frontmatter": true, "folders": true, "note_folders": true, "delete": true, "rename": true, "two_way": true,
		"lossy": false, "threaded": true, "mtime_granularity": 2}


## Problem with the configuration that makes any request pointless ("" = fine).
func config_problem() -> String:
	if str(config.get("url", "")).strip_edges().is_empty():
		return I18n.t("No server address set.")
	if not client.url_error().is_empty():
		return client.url_error()
	if client.scheme == "http" and not WebDavClient.is_local_host(client.host):
		return I18n.t("Unencrypted http:// is only allowed for servers in your home network. Use https://.")
	if not str(config.get("tls_cert", "")).strip_edges().is_empty() and cert_info(str(config["tls_cert"])).is_empty():
		return I18n.t("The trusted certificate cannot be read (PEM format expected).")
	return ""


## "SHA-256 AB:CD:…" fingerprint of a PEM certificate ("" when it is not a readable certificate).
static func cert_info(pem: String) -> String:
	var cert := X509Certificate.new()
	if not pem.contains("-----BEGIN CERTIFICATE-----") or cert.load_from_string(pem) != OK:
		return ""
	var b64 := ""
	var inside := false
	# integrate (wave 8, foundation-fix request): read the base64 from the PEM text itself. Godot 4.7's
	# X509Certificate PEM export (save_to_string) copies the PEM writer's NUL into the String ("Unexpected NUL character").
	for raw in pem.split("\n"):
		var line := raw.strip_edges()
		if line == "-----BEGIN CERTIFICATE-----":
			inside = true
		elif inside and line.begins_with("-----END"):
			break
		elif inside:
			b64 += line
	var der := Marshalls.base64_to_raw(b64)
	if der.is_empty():
		return ""
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(der)
	var hex := hc.finish().hex_encode().to_upper()
	var pairs := PackedStringArray()
	for i in range(0, hex.length(), 2):
		pairs.append(hex.substr(i, 2))
	return "SHA-256 " + ":".join(pairs)


## Translated message for a failed request.
func explain(r: Dictionary, what: String = "") -> String:
	var code := int(r.get("code", 0))
	match code:
		0:
			return str(r.get("error", I18n.t("Server not reachable.")))
		401:
			var how := str((r.get("headers", {}) as Dictionary).get("www-authenticate", ""))
			if not how.is_empty() and not how.to_lower().contains("basic") and WebDavClient.digest_challenge(how).is_empty():
				return I18n.t("The server only accepts a login method Table Imp does not support (neither Basic nor Digest).")
			return I18n.t("Login failed: check the user name and the (app) password.")
		403:
			return I18n.t("Access denied by the server (HTTP 403): %s") % what
		404:
			return I18n.t("Not found on the server: %s") % what
		405, 501:
			return I18n.t("The server does not support this WebDAV operation (HTTP %d).") % code
		301, 302, 307, 308:
			var loc := str((r.get("headers", {}) as Dictionary).get("location", ""))
			return I18n.t("The server redirects to another address: %s – enter that address instead.") % loc
		412:
			return I18n.t("Changed on the server during the sync – it follows in the next run.")
		423:
			return I18n.t("The file is locked on the server: %s") % what
		507:
			return I18n.t("The server storage is full (HTTP 507).")
	if code >= 500:
		return I18n.t("Server error (HTTP %d) – try again later.") % code
	return I18n.t("Unexpected answer from the server (HTTP %d).") % code


func check() -> Dictionary:
	var p := config_problem()
	if not p.is_empty():
		return fail(p)
	var r := _propfind("", "0")
	if r["code"] == 404:
		# the folder does not exist yet: create it (the parent has to exist)
		var mk := client.request("MKCOL", client.base_path)
		if not mk["ok"] and mk["code"] != 405:
			client.close()
			return fail(I18n.t("The folder does not exist on the server and could not be created: %s") % explain(mk, client.base_path.uri_file_decode()))
		r = _propfind("", "0")
	if not r["ok"]:
		client.close()
		return fail(explain(r, client.base_path.uri_file_decode()))
	var items := WebDavClient.parse_multistatus(r["body"])
	if items.is_empty() or not bool(items[0].get("collection", false)):
		client.close()
		return fail(I18n.t("The address is not a WebDAV folder."))
	# write / read / delete check with a hidden probe file
	var probe := client.path_of(".dmc-write-test")
	var w := client.request("PUT", probe, {"Content-Type": "text/plain; charset=utf-8"}, "Table Imp write test".to_utf8_buffer())
	if not w["ok"]:
		client.close()
		return fail(I18n.t("The folder is not writable: %s") % explain(w, ".dmc-write-test"))
	var g := client.request("GET", probe)
	client.request("DELETE", probe)
	if not g["ok"] or (g["body"] as PackedByteArray).get_string_from_utf8() != "Table Imp write test":
		client.close()
		return fail(I18n.t("Writing works, but reading the file back failed."))
	var listing := list_remote()
	client.close()
	var count := (listing.get("entries", []) as Array).size()
	var info := (I18n.t("Connected – write and read check passed, %d Markdown file found.") if count == 1 else I18n.t("Connected – write and read check passed, %d Markdown files found.")) % count
	if client.auth_scheme == "digest":
		info += " " + I18n.t("(Digest login)")
	if not client.trusted_pem.strip_edges().is_empty():
		info += " " + I18n.t("(own trusted certificate)")
	return {"ok": true, "error": "", "info": info}


func _propfind(rel: String, depth: String) -> Dictionary:
	var body := "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/><d:getetag/><d:getlastmodified/><d:getcontentlength/></d:prop></d:propfind>"
	return client.request("PROPFIND", client.path_of(rel, true), {"Depth": depth, "Content-Type": "application/xml; charset=utf-8"}, body.to_utf8_buffer())


## Walk the tree below the root. -> {ok, error, files: [{rel, etag, mtime}], dirs: {rel: has_visible_file_in_subtree}}
func _walk() -> Dictionary:
	var files: Array[Dictionary] = []
	var dirs := {}
	_images = {}
	if not _finite:
		var r := _propfind("", "infinity")
		if r["ok"]:
			_collect(r["body"], "", files, dirs, true)
			return {"ok": true, "error": "", "files": files, "dirs": dirs}
		if r["code"] == 404:
			return _missing_root(files, dirs)
		if r["code"] != 403 and r["code"] != 400 and r["code"] != 501:
			return {"ok": false, "error": explain(r, client.base_path.uri_file_decode()), "files": files, "dirs": dirs}
		_finite = true
	var queue: Array[String] = [""]
	while not queue.is_empty():
		var rel: String = queue.pop_front()
		var r1 := _propfind(rel, "1")
		if not r1["ok"]:
			if rel.is_empty():
				if r1["code"] == 404:
					return _missing_root(files, dirs)
				return {"ok": false, "error": explain(r1, client.base_path.uri_file_decode()), "files": files, "dirs": dirs}
			continue
		for sub: String in _collect(r1["body"], rel, files, dirs, false):
			queue.append(sub)
	return {"ok": true, "error": "", "files": files, "dirs": dirs}


## The root folder does not exist: create it on the first sync (empty listing), otherwise report it.
func _missing_root(files: Array[Dictionary], dirs: Dictionary) -> Dictionary:
	var shown := client.base_path.uri_file_decode()
	if not may_create_root:
		return {"ok": false, "error": I18n.t("The folder %s no longer exists on the server – nothing was changed. Check the address or create the folder again.") % shown, "files": files, "dirs": dirs}
	var mk := client.request("MKCOL", client.base_path)
	if not mk["ok"] and mk["code"] != 405:
		return {"ok": false, "error": I18n.t("The folder does not exist on the server and could not be created: %s") % explain(mk, shown), "files": files, "dirs": dirs}
	return {"ok": true, "error": "", "files": files, "dirs": dirs}


## Adds the entries of one multistatus answer for the collection `rel`. Returns the sub-directories found
## (decoded, relative). Hidden names (".trash", ".obsidian" …) are skipped with their whole subtree.
func _collect(body: PackedByteArray, rel: String, files: Array[Dictionary], dirs: Dictionary, deep: bool) -> Array[String]:
	var subs: Array[String] = []
	var items := WebDavClient.parse_multistatus(body)
	if items.is_empty():
		return subs
	# the requested collection itself is the shortest href: everything else is relative to it
	var self_href := str(items[0]["href"])
	for it in items:
		if str(it["href"]).trim_suffix("/").length() < self_href.trim_suffix("/").length():
			self_href = str(it["href"])
	var prefix := self_href.trim_suffix("/") + "/"
	for it in items:
		var href := str(it["href"]).trim_suffix("/")
		if href == self_href.trim_suffix("/") or int(it.get("status", 200)) >= 300:
			continue
		var tail := href.substr(prefix.length()) if href.begins_with(prefix) else href.get_file()
		if tail.is_empty():
			continue
		var hidden := false
		var segs := tail.split("/")
		for seg in segs:
			if seg.begins_with("."):
				hidden = true
		if hidden:
			if not it["collection"] and segs[segs.size() - 1].begins_with(RENAME_PREFIX) and not tail.get_base_dir().contains("/.") and not tail.get_base_dir().begins_with("."):
				var lr := tail if rel.is_empty() else rel + "/" + tail
				if not _leftovers.has(lr):
					_leftovers.append(lr)
			continue
		var r := tail if rel.is_empty() else rel + "/" + tail
		if it["collection"]:
			if not dirs.has(r):
				dirs[r] = false
			_dirs[r.to_lower()] = r
			if not deep:
				subs.append(r)
			continue
		# any visible file makes all its ancestors non-empty
		var d := r.get_base_dir()
		while not d.is_empty() and d != ".":
			dirs[d] = true
			d = d.get_base_dir()
		if SyncAttach.is_image_name(r) and not FolderProvider.is_conflict_copy(r.get_file()):
			_images[r] = str(it.get("etag", ""))           # pictures (syncimg): listed for SyncAttach
		if not r.to_lower().ends_with(".md") or FolderProvider.is_conflict_copy(r.get_file()):
			continue
		files.append({"rel": r, "etag": str(it.get("etag", "")), "mtime": int(it.get("mtime", 0))})
	return subs


func list_remote() -> Dictionary:
	var p := config_problem()
	if not p.is_empty():
		return {"ok": false, "error": p, "entries": [], "warnings": []}
	_leftovers.clear()
	var walk := _walk()
	if not walk["ok"]:
		return {"ok": false, "error": walk["error"], "entries": [], "warnings": []}
	var warnings: Array[String] = []
	if (not _leftovers.is_empty() or not _stranded.is_empty()) and _recover_leftovers(walk["files"], warnings):
		walk = _walk()
		if not walk["ok"]:
			return {"ok": false, "error": walk["error"], "entries": [], "warnings": warnings}
	var entries: Array[Dictionary] = []
	for f: Dictionary in walk["files"]:
		var rel := str(f["rel"])
		_etags[rel] = str(f["etag"])
		entries.append({"remote_id": rel, "path": rel, "mtime": int(f["mtime"]), "rev": str(f["etag"])})
	return {"ok": true, "error": "", "entries": entries, "warnings": warnings}


## A note case rename that was interrupted between its two steps left the note under its hidden temporary name.
## Without a visible note of that name the note is moved to it (restored); next to one it is a stale copy and goes
## into .trash/ (recoverable). Younger temporary names are left alone (see leftover_age). -> true when changed.
func _recover_leftovers(files: Array, warnings: Array[String]) -> bool:
	var visible := {}
	for f: Dictionary in files:
		visible[str(f["rel"]).to_lower()] = true
	var now := int(Time.get_unix_time_from_system())
	var changed := false
	for lr in _leftovers:
		var m := RegEx.create_from_string("^\\.dmc-rename-(\\d+)(?:\\.\\d+)?-(.+)$").search(lr.get_file())
		if m == null or m.get_string(2).begins_with("."):
			continue
		var stamp := m.get_string(1).to_int()
		if stamp > 1_000_000_000 and now - stamp < leftover_age and not _stranded.has(lr):
			continue                                    # maybe a rename in progress on another device
		var dir := lr.get_base_dir()
		var target := m.get_string(2) if dir.is_empty() else dir + "/" + m.get_string(2)
		if visible.has(target.to_lower()):
			var dest := "%s/%s" % [TRASH_DIR, lr]
			var r := _move_raw(lr, dest)
			if r["code"] == 412:
				r = _move_raw(lr, "%s/%s %d" % [TRASH_DIR, lr, now])
			if r["ok"]:
				changed = true
				_stranded.erase(lr)
				warnings.append(I18n.t("An interrupted rename had left a copy of “%s” under a temporary name on the server – moved into .trash.") % target)
			continue
		var back := _move_raw(lr, target)
		if back["ok"]:
			changed = true
			_stranded.erase(lr)
			visible[target.to_lower()] = true
			warnings.append(I18n.t("An interrupted rename had left “%s” under a temporary name on the server – restored.") % target)
	# forget recorded names that are gone (restored by hand, another device …)
	for k in _stranded.duplicate():
		if not _leftovers.has(str(k)):
			_stranded.erase(k)
	_save_stranded()
	return changed


## After a request whose answer was lost (code 0): true when the move `src` -> `dst` happened nevertheless
## (src gone, dst there).
func _moved_anyway(r: Dictionary, src: String, dst: String, as_dir: bool = false) -> bool:
	if int(r.get("code", -1)) != 0:
		return false
	var a := client.request("PROPFIND", client.path_of(src, as_dir), {"Depth": "0"})
	if int(a["code"]) != 404:
		return false
	return int(client.request("PROPFIND", client.path_of(dst, as_dir), {"Depth": "0"})["code"]) == 207


func read(remote_id: String) -> Dictionary:
	remote_id = FolderProvider.resolve_alias(_alias, remote_id)
	var r := client.request("GET", client.path_of(remote_id))
	if not r["ok"]:
		return fail(explain(r, remote_id))
	var hdrs: Dictionary = r["headers"]
	if hdrs.has("etag"):
		_etags[remote_id] = str(hdrs["etag"])
	return {"ok": true, "error": "", "markdown": (r["body"] as PackedByteArray).get_string_from_utf8(),
		"mtime": WebDavClient.parse_http_date(str(hdrs.get("last-modified", ""))), "rev": str(hdrs.get("etag", ""))}


func write(remote_id: String, path: String, markdown: String, _meta: Dictionary = {}) -> Dictionary:
	var rel := FolderProvider.resolve_alias(_alias, remote_id) if not remote_id.is_empty() else path
	if rel.is_empty():
		return fail(I18n.t("No target path."))
	var mk := _ensure_dirs(rel.get_base_dir())
	if not mk.is_empty():
		return fail(mk)
	var headers := {"Content-Type": "text/markdown; charset=utf-8"}
	var etag := str(_etags.get(rel, ""))
	if remote_id.is_empty():
		headers["If-None-Match"] = "*"
	elif not etag.is_empty() and not etag.begins_with("W/"):
		headers["If-Match"] = etag
	var r := client.request("PUT", client.path_of(rel), headers, markdown.to_utf8_buffer())
	if not r["ok"]:
		var res := fail(explain(r, rel))
		if r["code"] == 412:
			res["skip"] = true
			if remote_id.is_empty():
				res["error"] = I18n.t("A file with this name was created on the server meanwhile – the note follows in the next run.")
		return res
	var hdrs: Dictionary = r["headers"]
	var new_tag := str(hdrs.get("etag", hdrs.get("oc-etag", "")))
	var mtime := 0
	if new_tag.is_empty() or not hdrs.has("etag"):
		# no ETag in the answer: ask for it, so the next run does not read the note again
		var pf := client.request("PROPFIND", client.path_of(rel), {"Depth": "0"})
		if pf["ok"]:
			var items := WebDavClient.parse_multistatus(pf["body"])
			if not items.is_empty():
				new_tag = str(items[0].get("etag", ""))
				mtime = int(items[0].get("mtime", 0))
	_etags[rel] = new_tag
	return {"ok": true, "error": "", "remote_id": rel, "path": rel, "mtime": mtime, "rev": new_tag}


## Create the missing collections of a decoded relative directory. Returns "" or an error.
func _ensure_dirs(dir: String) -> String:
	if dir.is_empty() or dir == ".":
		return ""
	var acc := ""
	for seg in dir.split("/", false):
		acc = seg if acc.is_empty() else acc + "/" + seg
		var known := str(_dirs.get(acc.to_lower(), ""))
		if known == acc:
			continue
		# unknown, or known in another case only (a case-sensitive server needs its own folder; a case-insensitive
		# one answers 405)
		var r := client.request("MKCOL", client.path_of(acc, true))
		# 405 = exists already; 301 = some servers redirect an existing collection to the slash form
		if not r["ok"] and r["code"] != 405 and r["code"] != 301:
			return I18n.t("Could not create the folder “%s” on the server: %s") % [acc, explain(r, acc)]
		if known.is_empty() or r["ok"]:
			_dirs[acc.to_lower()] = acc
	return ""


func _move_raw(from_rel: String, to_rel: String) -> Dictionary:
	var mk := _ensure_dirs(to_rel.get_base_dir())
	if not mk.is_empty():
		return {"ok": false, "code": 0, "error": mk, "headers": {}}
	return client.request("MOVE", client.path_of(from_rel), {"Destination": client.absolute_url(client.path_of(to_rel)), "Overwrite": "F"})


## Case-only rename ("goblin.md" -> "Goblin.md") on a case-insensitive server: the target "exists" (it is the same
## file), so MOVE with Overwrite: F answers 412. Rename through a temporary hidden name in the same folder instead
## (never Overwrite: T, which could delete the file itself). Moved back when the second step fails; when even that
## fails the error names the temporary name and the next run restores the note from it (_recover_leftovers).
func _move_case(from_rel: String, to_rel: String) -> Dictionary:
	var dir := from_rel.get_base_dir()
	var tmp := "%s%d.%06d-%s" % [RENAME_PREFIX, int(Time.get_unix_time_from_system()), Time.get_ticks_usec() % 1000000, to_rel.get_file()]
	if not dir.is_empty():
		tmp = dir + "/" + tmp
	var a := _move_raw(from_rel, tmp)
	if not a["ok"] and not _moved_anyway(a, from_rel, tmp):
		return a
	var b := _move_raw(tmp, to_rel)
	if b["ok"] or _moved_anyway(b, tmp, to_rel):
		return {"ok": true, "code": 201, "error": "", "headers": {}}
	var back := _move_raw(tmp, from_rel)
	if not back["ok"] and not _moved_anyway(back, tmp, from_rel):
		b["code"] = 0
		b["error"] = I18n.t("The note “%s” could not be renamed and is on the server under the temporary name “%s” for now – the next sync restores it.") % [from_rel, tmp]
		b["stop"] = true                          # SyncEngine: do not write the note this run (it is not at its path)
		if not _stranded.has(tmp):
			_stranded.append(tmp)
			_save_stranded()
	return b


## Soft delete: MOVE into <root>/.trash/ (hidden, never synced). Falls back to DELETE when MOVE is refused.
func delete(remote_id: String) -> Dictionary:
	remote_id = FolderProvider.resolve_alias(_alias, remote_id)
	var dest := TRASH_DIR + "/" + remote_id
	var r := _move_raw(remote_id, dest)
	if r["code"] == 412:
		dest = "%s/%s %d.%s" % [TRASH_DIR, remote_id.get_basename(), int(Time.get_unix_time_from_system()), remote_id.get_extension()]
		r = _move_raw(remote_id, dest)
	if r["code"] == 404:
		return {"ok": true, "error": ""}
	if not r["ok"] and (r["code"] == 405 or r["code"] == 501 or r["code"] == 403):
		r = client.request("DELETE", client.path_of(remote_id))
		if r["code"] == 404:
			return {"ok": true, "error": ""}
	if not r["ok"]:
		return fail(explain(r, remote_id))
	_etags.erase(remote_id)
	_prune(remote_id.get_base_dir())
	return {"ok": true, "error": ""}


func move(remote_id: String, new_path: String) -> Dictionary:
	remote_id = FolderProvider.resolve_alias(_alias, remote_id)
	if remote_id == new_path:
		return {"ok": true, "error": "", "remote_id": remote_id, "path": remote_id}
	var fd := remote_id.get_base_dir()
	var td := new_path.get_base_dir()
	if fd != td and fd.to_lower() == td.to_lower():
		# the folder was renamed only in its case: rename the folder itself (on a case-insensitive server moving the
		# file into "Goblins/" would land in the existing "goblins/" again)
		var d := _rename_dir_case(fd, td)
		if not d["ok"] and int(d.get("code", 0)) != 412:
			return fail(str(d["error"]) if not str(d.get("error", "")).is_empty() else explain(d, fd))
		# 412: a separate folder with the new name exists (case-sensitive server) -> the file moves into it below
		remote_id = FolderProvider.resolve_alias(_alias, remote_id)
		if remote_id == new_path:
			return {"ok": true, "error": "", "remote_id": new_path, "path": new_path}
	var r := _move_raw(remote_id, new_path)
	if r["code"] == 412 and remote_id.to_lower() == new_path.to_lower():
		r = _move_case(remote_id, new_path)
	if r["code"] == 412:
		return fail(I18n.t("Target already exists: %s") % new_path)
	if not r["ok"]:
		var res := fail(explain(r, remote_id))
		res["stop"] = r.get("stop", false)
		return res
	if _etags.has(remote_id):
		_etags[new_path] = _etags[remote_id]
		_etags.erase(remote_id)
	if fd != td:
		_prune(fd)
	return {"ok": true, "error": "", "remote_id": new_path, "path": new_path}


## Case-only rename of the directory chain `from_dir` -> `to_dir` ("goblins/orcs" -> "Goblins/Orcs"), segment by
## segment: first a plain MOVE (works on case-sensitive servers); when the server answers 412 (on a case-insensitive
## server the new name IS the folder) in two steps through a temporary name in the same parent folder. A failed second
## step is rolled back. -> {ok, code, error}
func _rename_dir_case(from_dir: String, to_dir: String) -> Dictionary:
	var fs := from_dir.split("/", false)
	var ts := to_dir.split("/", false)
	for i in fs.size():
		var parent := "/".join(ts.slice(0, i))
		var old := FolderProvider.resolve_alias(_alias, fs[i] if parent.is_empty() else parent + "/" + fs[i])
		var new := ts[i] if parent.is_empty() else parent + "/" + ts[i]
		if old == new:
			continue
		var r := _rename_collection(old, new)
		if not r["ok"]:
			return r
	return {"ok": true, "code": 201, "error": ""}


func _move_collection(from_rel: String, to_rel: String) -> Dictionary:
	return client.request("MOVE", client.path_of(from_rel, true), {"Destination": client.absolute_url(client.path_of(to_rel, true)), "Overwrite": "F"})


func _rename_collection(old: String, new: String) -> Dictionary:
	var direct := _move_collection(old, new)
	if direct["ok"]:
		_renamed(old, new)
		return direct
	if int(direct["code"]) != 412:
		return direct
	var parent := old.get_base_dir()
	var tmp_name := "%s~dmc-rename-%d" % [old.get_file(), Time.get_ticks_usec()]
	var tmp := tmp_name if parent.is_empty() else parent + "/" + tmp_name
	var a := _move_collection(old, tmp)
	if not a["ok"] and not _moved_anyway(a, old, tmp, true):
		return a
	var b := _move_collection(tmp, new)
	if b["ok"] or _moved_anyway(b, tmp, new, true):
		_renamed(old, new)
		return {"ok": true, "code": 201, "error": ""}
	var back := _move_collection(tmp, old)
	if not back["ok"] and not _moved_anyway(back, tmp, old, true):
		_renamed(old, tmp)
		b["code"] = 0
		b["error"] = I18n.t("The folder “%s” could not be renamed and is now named “%s”.") % [old, tmp]
	return b


## Bookkeeping after a directory rename: alias, ETags and known directories follow the new path.
func _renamed(old: String, new: String) -> void:
	_alias[old] = new
	for k: String in _etags.keys():
		if k.begins_with(old + "/"):
			_etags[new + k.substr(old.length())] = _etags[k]
			_etags.erase(k)
	for k: String in _dirs.keys():
		if k == old.to_lower() or k.begins_with(old.to_lower() + "/"):
			var name := new + str(_dirs[k]).substr(old.length())
			_dirs.erase(k)
			_dirs[name.to_lower()] = name


## Remove `dir` (and then its parents) while it is completely empty — also no hidden file — after the last note was
## moved away or deleted. Recorded in `pruned` so the engine does not take it for a folder the user deleted.
func _prune(dir: String) -> void:
	var d := dir
	while not d.is_empty() and d != ".":
		var r := _propfind(d, "1")
		if not r["ok"]:
			return
		var items := WebDavClient.parse_multistatus(r["body"])
		if items.size() != 1:
			return                                     # something (also hidden) is still inside
		var del := client.request("DELETE", client.path_of(d, true))
		if not del["ok"]:
			return
		pruned[d.to_lower()] = true
		_dirs.erase(d.to_lower())
		d = d.get_base_dir()

## SyncEngine hook: one line for the sync log with the requests of this run ("" when none were made).
func request_stats() -> String:
	return format_stats(client.stats, client.connections)


## "WebDAV requests: 1 PROPFIND, 2 GET, 1 PUT" (fixed method order, unknown methods last).
static func format_stats(stats: Dictionary, connections: int = 0) -> String:
	var parts := PackedStringArray()
	var order := ["PROPFIND", "GET", "PUT", "MKCOL", "MOVE", "DELETE"]
	for m: String in order:
		if int(stats.get(m, 0)) > 0:
			parts.append("%d %s" % [int(stats[m]), m])
	for m: String in stats:
		if not order.has(m) and int(stats[m]) > 0:
			parts.append("%d %s" % [int(stats[m]), m])
	if parts.is_empty():
		return ""
	var line := I18n.t("WebDAV requests: %s") % ", ".join(parts)
	if connections > 0:
		line += " · " + (I18n.t("%d connection") if connections == 1 else I18n.t("%d connections")) % connections
	return line


# ---------------------------------------------------------------- directories (note folders)

## -> {ok, dirs: PackedStringArray, empty: {dir: true}} (empty = no visible file in the whole subtree)
# ---------------------------------------------------------------- pictures (wave 9, syncimg; see SyncAttach)

## Same layout as the cloud folder: "attachments/" and "<Campaign>/attachments/" on the server, pictures as binary
## PUT (If-None-Match: * for new files, If-Match: <ETag> when a changed picture replaces its old version).
func attachment_caps() -> Dictionary:
	return {"kind": "path", "shared": true}


## -> {ok, files: {rel path: ETag}} (from the listing of this run)
func list_attachments() -> Dictionary:
	return {"ok": true, "files": _images.duplicate()}


func put_attachment(want: String, bytes: PackedByteArray, _name: String, opts: Dictionary = {}) -> Dictionary:
	if want.is_empty() or not SyncAttach.is_image_name(want):
		return fail(I18n.t("Not a supported picture – only pictures are synced."), {"skip": true})
	var mk := _ensure_dirs(want.get_base_dir())
	if not mk.is_empty():
		return fail(mk)
	var headers := {"Content-Type": str(SyncAttach.MIME.get(want.get_extension().to_lower(), "application/octet-stream"))}
	var overwrite := bool(opts.get("overwrite", false))
	var rev := str(opts.get("rev", ""))
	if overwrite and not rev.is_empty() and not rev.begins_with("W/"):
		headers["If-Match"] = rev
	elif not overwrite:
		headers["If-None-Match"] = "*"
	var r := client.request("PUT", client.path_of(want), headers, bytes)
	if not r["ok"]:
		if r["code"] == 412 and not overwrite:
			# a file of that name is there: identical content counts as sent, other content is kept
			var g := client.request("GET", client.path_of(want))
			if g["ok"] and (g["body"] as PackedByteArray) == bytes:
				return {"ok": true, "error": "", "ref": want, "rev": str((g["headers"] as Dictionary).get("etag", "")), "same": true}
			return fail(I18n.t("Target already exists: %s") % want, {"exists": true})
		if r["code"] == 412:
			return fail(I18n.t("The picture was changed on the server meanwhile – it follows in the next run."))
		if r["code"] == 413:
			return fail(I18n.t("The server refuses a file of this size (%s).") % Store.human_size(bytes.size()), {"skip": true})
		return fail(explain(r, want))
	var hdrs: Dictionary = r["headers"]
	var tag := str(hdrs.get("etag", hdrs.get("oc-etag", "")))
	if tag.is_empty():
		var pf := client.request("PROPFIND", client.path_of(want), {"Depth": "0"})
		if pf["ok"]:
			var items := WebDavClient.parse_multistatus(pf["body"])
			if not items.is_empty():
				tag = str(items[0].get("etag", ""))
	_images[want] = tag
	return {"ok": true, "error": "", "ref": want, "rev": tag}


func get_attachment(ref: String) -> Dictionary:
	if not SyncAttach.is_image_name(ref):
		return fail(I18n.t("Not a supported picture – only pictures are synced."), {"missing": true})
	var r := client.request("GET", client.path_of(ref))
	if not r["ok"]:
		return fail(explain(r, ref), {"missing": r["code"] == 404})
	return {"ok": true, "error": "", "bytes": r["body"], "name": ref.get_file(), "rev": str((r["headers"] as Dictionary).get("etag", ""))}


func move_attachment(ref: String, new_path: String) -> Dictionary:
	var r := _move_raw(ref, new_path)
	if not r["ok"] and not _moved_anyway(r, ref, new_path):
		return fail(explain(r, ref))
	_images.erase(ref)
	_images[new_path] = ""
	return {"ok": true, "error": "", "ref": new_path, "rev": ""}


func list_dirs() -> Dictionary:
	var walk := _walk()
	if not walk["ok"]:
		return {"ok": false, "dirs": PackedStringArray(), "empty": {}}
	var dirs := PackedStringArray()
	var empty := {}
	var map: Dictionary = walk["dirs"]
	for d: String in map:
		dirs.append(d)
		if not map[d]:
			empty[d] = true
	return {"ok": true, "dirs": dirs, "empty": empty}


func make_dir(rel: String) -> Dictionary:
	if rel.is_empty():
		return fail(I18n.t("No target path."))
	var e := _ensure_dirs(rel)
	return {"ok": e.is_empty(), "error": e}


## Removes a collection only when its subtree holds no visible file.
func remove_dir(rel: String) -> Dictionary:
	if rel.is_empty():
		return fail("")
	var r := _propfind(rel, "1")
	if not r["ok"]:
		return fail(explain(r, rel))
	var files: Array[Dictionary] = []
	var dirs := {}
	var subs := _collect(r["body"], rel, files, dirs, false)
	if not files.is_empty():
		return fail(I18n.t("The folder is not empty."))
	for d: String in dirs:
		if dirs[d]:
			return fail(I18n.t("The folder is not empty."))
	for s in subs:
		var inner := remove_dir(s)
		if not inner.get("ok", false):
			return inner
	var del := client.request("DELETE", client.path_of(rel, true))
	if del["ok"] or del["code"] == 404:
		_dirs.erase(rel.to_lower())
		return {"ok": true, "error": ""}
	return fail(explain(del, rel))
