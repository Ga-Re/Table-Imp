class_name SyncAttach
extends RefCounted
## Pictures of notes for ONE sync target (wave 9, syncimg). Used by SyncEngine; never touches autoloads or the scene
## tree (worker-thread safe for blocking providers).
##
## The engine compares notes in their REMOTE FORM. Picture links are part of that form:
##   local note   ![Karte](../attachments/karte-1a2b3c4d5e.png)          (relative to the local note file, Notes contract)
##   remote form  path targets (cloud folder / WebDAV / GitHub):  ![Karte](../../attachments/karte-1a2b3c4d5e.png)
##                (relative to the REMOTE note path; the remote attachment folders are "attachments/" for global notes
##                and "<Campaign>/attachments/" for campaign notes — Obsidian's "same folder layout")
##                Joplin:  ![Karte](:/<resource id>)        Notion: ![Karte](notion-file:<file id>/<name>)
## to_remote() rewrites a local note (form) with the index only (no transfer); pictures the index does not know (or whose
## file changed) stay as written and are returned as `pending` — the engine uploads them right before it writes the note
## (upload()) and computes the form again. to_local() turns a remote form into local links, downloading what it does not
## know yet (into the note's local attachments/ folder, identical content reused). Unchanged pictures are never sent or
## fetched twice: the per-target index (<state>/attachments.json) remembers for every remote picture its local file, the
## content hash (SHA-256), size + mtime of the local file (cheap freshness check) and the remote revision.
##
## Provider hooks (all optional; a provider without attachment_caps() leaves pictures alone, text only as before):
##   attachment_caps() -> {kind: "path"|"id"|"notion"|"prefix", shared: bool (a remote picture may be used by any note),
##                         prefix: "<ref prefix>" (kind prefix: every ref is "<prefix><id>", LegendKeeper "lk-asset:"),
##                         ephemeral: "<ref prefix>" (refs that only live until the next write, Notion uploads)}
##   list_attachments() -> {ok, files: {remote path: rev}}                       (path kind: every picture of the target)
##   put_attachment(want: String, bytes, name, opts {overwrite, rev}) -> {ok, ref, rev, same, exists, skip, error}
##   get_attachment(ref) -> {ok, bytes, name, rev, missing, error}
##   move_attachment(ref, new_path) -> {ok, ref, rev, error}                      (path kind, optional: local renames)
##   attachment_limit() -> int            (optional: the target's current per-file limit; re-checks "too large" problems)
##   attachment_placeable(form, start, end) -> bool   (optional, Notion: a picture there can become a block of its own)
##   attachment_link_ref(target) -> String (optional, Notion: the stable ref of a web link to one of its own files)
##   attachment_stats() -> {sent, bytes, names} (optional: pictures the provider sent by itself, e.g. Notion re-uploads)
##
## syncimg-fix: <img src> tags (Joplin writes them for resized pictures) are picture references too: locally they become
## ![alt|WxH](link) (the app shows them with their size), the target's original tag is kept in the index per note and
## written back unchanged as long as caption and size are the same. Pictures changed on BOTH sides (path targets) keep
## the target's version next to the local file before the local one replaces it. Lasting problems ("too large") remember
## size + mtime of the file (and the target's limit): a changed file, a raised limit or one day later it is tried again.

const NotesScript := preload("res://core/notes.gd")
const INDEX_FILE := "attachments.json"
const PERM_RETRY_S := 86400                   # a lasting problem without a known cause change is re-checked once a day
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "tga"]
const MAX_BYTES := 100 * 1024 * 1024          # the notes store refuses larger pictures too
const MIME := {"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif",
	"svg": "image/svg+xml", "bmp": "image/bmp", "tga": "image/x-tga"}

var provider
var workspace := ""
var state_dir := ""
var layout: SyncLayout
var kind := ""                 # path | id | notion
var shared := true
var ephemeral := ""
## remote ref -> {local (workspace-relative path), hash, size, mtime, rrev, notes: {note id: 1}}
var files: Dictionary = {}
## local key (workspace-relative path) -> {title, name, error, perm (bool: retried only after a change), at}
var problems: Dictionary = {}
## path kind: remote path -> rev of every picture in the target (null = not listed)
var remote_files: Variant = null
var stats := {"sent": 0, "received": 0, "bytes_sent": 0, "bytes_received": 0, "moved": 0, "updated": 0}
var log: Array[String] = []
## Notices for the target status (a picture changed on both sides …), once per run.
var warnings: Array[String] = []
## The target's current per-file limit (attachment_limit(); -1 = not asked).
var limit_now := -1
## kind "prefix" (LegendKeeper): the remote form references a picture as "<prefix><id>" (e.g. lk-asset:<asset id>).
var prefix := ""

var _hash_cache: Dictionary = {}      # local key -> {size, mtime, hash} computed off the main thread (prewarm)

var _by_local: Dictionary = {}        # local key -> Array of refs
var _remote_lower: Dictionary = {}    # lower-case remote path -> remote path
var _names: Dictionary = {}           # lower-case file name -> remote path (Obsidian "shortest path" embeds)
var _local_names: Dictionary = {}     # notes root -> {lower-case file name: abs path}
var _pre: Dictionary = {}             # ref -> entry before the first change of this run (null = new) — batched rollback
var _problem_seen: Dictionary = {}    # local keys with a problem in THIS run
var _cur_note := ""
## No picture index existed for this target (first run of a target synced before wave 9): every note is checked once.
var first_run := false


static func supports(p) -> bool:
	return p != null and p.has_method("attachment_caps")


func _init(p = null, ws: String = "", sdir: String = "", lay: SyncLayout = null) -> void:
	provider = p
	workspace = ws.trim_suffix("/")
	state_dir = sdir
	layout = lay if lay != null else SyncLayout.new()
	if p != null and p.has_method("attachment_caps"):
		var caps: Dictionary = p.attachment_caps()
		kind = str(caps.get("kind", ""))
		shared = bool(caps.get("shared", true))
		ephemeral = str(caps.get("ephemeral", ""))
		prefix = str(caps.get("prefix", ""))
	load_index()

# ================================================================ index

func load_index() -> void:
	files = {}
	problems = {}
	if state_dir.is_empty():
		return
	first_run = not kind.is_empty() and not FileAccess.file_exists(state_dir.path_join(INDEX_FILE))
	var data: Variant = Store.read_json(state_dir.path_join(INDEX_FILE), {})
	if data is Dictionary:
		if data.get("files") is Dictionary:
			files = data["files"]
		if data.get("problems") is Dictionary:
			problems = data["problems"]
	for ref in files.keys():
		if not (files[ref] is Dictionary):
			files.erase(ref)
	_rebuild()


func save_index() -> void:
	if state_dir.is_empty():
		return
	if kind.is_empty():
		return
	Store.write_json(state_dir.path_join(INDEX_FILE), {"version": 1, "kind": kind, "files": files, "problems": problems})


func _rebuild() -> void:
	_by_local = {}
	for ref: String in files:
		var key := str(files[ref].get("local", ""))
		if not _by_local.has(key):
			_by_local[key] = []
		(_by_local[key] as Array).append(ref)


func _put_entry(ref: String, entry: Dictionary) -> void:
	_remember(ref)
	files[ref] = entry
	_rebuild()


func _drop_entry(ref: String) -> void:
	if not files.has(ref):
		return
	_remember(ref)
	files.erase(ref)
	_rebuild()


func _remember(ref: String) -> void:
	if not _pre.has(ref):
		_pre[ref] = (files[ref] as Dictionary).duplicate(true) if files.has(ref) else null


## Batched provider (GitHub) whose commit failed: the remote pictures of this run were never sent.
func rollback() -> void:
	for ref: String in _pre:
		if _pre[ref] == null:
			files.erase(ref)
		else:
			files[ref] = _pre[ref]
	_pre = {}
	stats["sent"] = 0
	stats["bytes_sent"] = 0
	_rebuild()


## Remote listing of a path provider (call once per run after list_remote()).
func set_remote_files(listing: Dictionary) -> void:
	remote_files = listing
	_remote_lower = {}
	_names = {}
	for p: String in listing:
		_remote_lower[p.to_lower()] = p
		var n := p.get_file().to_lower()
		# Obsidian resolves an embed by name; with twins the one nearest the root wins
		if not _names.has(n) or str(_names[n]).count("/") > p.count("/"):
			_names[n] = p

# ================================================================ paths

func local_key(abs_path: String) -> String:
	var p := abs_path.simplify_path()
	if not workspace.is_empty() and p.begins_with(workspace + "/"):
		return p.substr(workspace.length() + 1)
	return p


func local_abs(key: String) -> String:
	return key if key.is_absolute_path() else workspace.path_join(key)


## Notes root of a local note file ("" when it lies outside the workspace's notes roots).
func local_root(note_path: String) -> String:
	var p := note_path.simplify_path()
	var g := workspace.path_join("notes")
	if p.begins_with(g + "/"):
		return g
	var c := workspace.path_join("campaigns")
	if p.begins_with(c + "/"):
		var parts := p.substr(c.length() + 1).split("/")
		if parts.size() >= 3 and parts[1] == "notes":
			return c.path_join(parts[0]).path_join("notes")
	return ""


func _campaign_of_root(root: String) -> String:
	var c := workspace.path_join("campaigns") + "/"
	return root.substr(c.length()).get_slice("/", 0) if root.begins_with(c) else ""


## Remote attachment folder for pictures of a local notes root.
func remote_base(root: String) -> String:
	var cid := _campaign_of_root(root)
	if cid.is_empty() or not layout.data.has(cid):
		return NotesScript.ATTACH_DIR
	return SyncLayout.clean(str(layout.data[cid].get("name", ""))).path_join(NotesScript.ATTACH_DIR)


## Where a local picture goes in a path target: below the remote attachment folder with the same sub-path it has in
## the local one (pictures outside it: only the file name).
func remote_path_for(abs_path: String, root: String) -> String:
	var base := remote_base(root)
	var att := root.path_join(NotesScript.ATTACH_DIR) + "/"
	var sub := abs_path.substr(att.length()) if abs_path.begins_with(att) else abs_path.get_file()
	return base.path_join(sub)


func _names_for(root: String) -> Dictionary:
	if root.is_empty():
		return {}
	if not _local_names.has(root):
		_local_names[root] = NotesScript.image_names(root)
	return _local_names[root]


func resolve_local(note_path: String, target: String, wiki: bool) -> String:
	var root := local_root(note_path)
	var dir := note_path.get_base_dir()
	var p := NotesScript.resolve_target(dir, root, target, wiki, {})
	if p.is_empty() and not root.is_empty():
		p = NotesScript.resolve_target(dir, root, target, wiki, _names_for(root))
	return p.simplify_path() if not p.is_empty() else ""


static func is_image_name(name: String) -> bool:
	return IMAGE_EXTS.has(name.get_extension().to_lower())


## True when `text` may contain picture references (Markdown, embeds or <img> tags).
static func has_pictures(text: String) -> bool:
	return text.contains("![") or text.containsn("<img")


## Picture references of a text: Notes.parse_image_refs (Markdown + embeds) plus <img src> tags, in document order.
static func refs_of(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = NotesScript.parse_image_refs(text)
	if text.containsn("<img"):
		out.append_array(html_refs(text))
		out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["start"]) < int(y["start"]))
	return out


## <img src="…"> tags outside code, as entries like Notes.parse_image_refs: kind "html", target = the src value,
## alt / width / height from the attributes (0 = not given), start/end = the whole tag, target_start/end = the src value.
static func html_refs(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not text.containsn("<img"):
		return out
	var tag_rx := NotesScript._rx("syncimg_html_img", "(?i)<img\\b[^>\\n]*>")
	var fence_rx := NotesScript._rx("fence", "^ {0,3}(`{3,}|~{3,})")
	var off := 0
	var fence := ""
	for line in text.split("\n"):
		var start := off
		off += line.length() + 1
		var fm := fence_rx.search(line)
		if not fence.is_empty():
			if fm != null and fm.get_string(1)[0] == fence[0] and fm.get_string(1).length() >= fence.length():
				fence = ""
			continue
		if fm != null:
			fence = fm.get_string(1)
			continue
		if not line.containsn("<img"):
			continue
		var masked := NotesScript._mask_code_spans(line)
		for m in tag_rx.search_all(masked):
			var tag := line.substr(m.get_start(), m.get_end() - m.get_start())
			var src := _attr(tag, "src")
			if src.is_empty() or str(src["value"]).strip_edges().is_empty():
				continue
			var target := str(src["value"])
			var w := str(_attr(tag, "width").get("value", ""))
			var h := str(_attr(tag, "height").get("value", ""))
			out.append({"raw": tag, "kind": "html", "target": target, "path": unescape_html(target).uri_file_decode(), "title": "",
				"alt": unescape_html(str(_attr(tag, "alt").get("value", ""))),
				"width": int(w) if w.is_valid_int() else 0, "height": int(h) if h.is_valid_int() else 0,
				"start": start + m.get_start(), "end": start + m.get_end(),
				"target_start": start + m.get_start() + int(src["start"]), "target_end": start + m.get_start() + int(src["end"]),
				"remote": NotesScript.is_remote_target(target)})
	return out


## Attribute `name` of an HTML tag -> {value, start, end} (offsets of the value inside the tag) or {}.
static func _attr(tag: String, name: String) -> Dictionary:
	var rx := RegEx.create_from_string("(?i)\\s" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))")
	var m := rx.search(tag)
	if m == null:
		return {}
	for g in [1, 2, 3]:
		if m.get_start(g) >= 0:
			return {"value": m.get_string(g), "start": m.get_start(g), "end": m.get_end(g)}
	return {}


static func unescape_html(s: String) -> String:
	return s.replace("&quot;", "\"").replace("&#39;", "'").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")


static func escape_html(s: String) -> String:
	return s.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;").replace(">", "&gt;")


## Run `fn` (heavy pure work: reading, hashing, base64, request bodies) off the main thread and wait for it without
## blocking frames. Already on a worker thread (blocking providers) or without a scene tree: runs it directly.
## Always call with await.
static func off_main(fn: Callable) -> Variant:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or OS.get_thread_caller_id() != OS.get_main_thread_id():
		return fn.call()
	var holder := {}
	var task := WorkerThreadPool.add_task(func() -> void: holder["r"] = fn.call())
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return holder.get("r")


## {bytes, hash, size} of a local file (call through off_main).
static func read_hashed(abs_path: String) -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(abs_path)
	return {"bytes": bytes, "hash": NotesScript.attachment_hash(bytes) if not bytes.is_empty() else "", "size": bytes.size()}


static func hash_file(abs_path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(abs_path)
	return NotesScript.attachment_hash(bytes) if not bytes.is_empty() else ""


## A remote path (decoded, root-relative) for a link written in a remote note in `remote_dir` ("" = not a picture of
## this target). Path kind only.
func _remote_ref_of(ref: Dictionary, remote_dir: String) -> String:
	if bool(ref.get("remote", false)):
		return ""
	var raw := str(ref.get("path", "")).strip_edges()
	if raw.is_empty() or raw.is_absolute_path() or raw.begins_with("file:"):
		return ""
	var cands: Array[String] = []
	var wiki := str(ref.get("kind", "")) == "wiki"
	cands.append((remote_dir.path_join(raw) if not remote_dir.is_empty() else raw))
	if wiki:
		cands.append(raw)
	for c in cands:
		var s := c.simplify_path()
		if s.begins_with("..") or s.begins_with("/"):
			continue
		if files.has(s):
			return s
		if _remote_lower.has(s.to_lower()):
			return str(_remote_lower[s.to_lower()])
	# Obsidian: embeds and bare file names ("shortest path" links) are found by name anywhere in the vault
	if wiki or not raw.contains("/"):
		var by_name := str(_names.get(raw.get_file().to_lower(), ""))
		if not by_name.is_empty():
			return by_name
	if remote_files == null and not wiki:
		var s2 := cands[0].simplify_path()
		if not s2.begins_with("..") and is_image_name(s2):
			return s2                                   # no listing: try it (a missing file keeps the link)
	return ""


func _ref_of(ref: Dictionary, remote_dir: String) -> String:
	var t := str(ref.get("target", "")).strip_edges()
	match kind:
		"path":
			return _remote_ref_of(ref, remote_dir)
		"id":
			var m := RegEx.create_from_string("^:/([0-9a-fA-F]{32})$").search(t)
			return m.get_string(1).to_lower() if m != null else ""
		"prefix":
			if not prefix.is_empty() and t.begins_with(prefix) and t.length() > prefix.length():
				return t
		"notion":
			if t.begins_with("notion-file:") or (not ephemeral.is_empty() and t.begins_with(ephemeral)):
				return t
			if bool(ref.get("remote", false)) and provider != null and provider.has_method("attachment_link_ref"):
				return str(provider.attachment_link_ref(t))          # a (pre-signed) link to one of Notion's own files
	return ""

# ================================================================ local -> remote

## Remote form of a local note. form: the note in its remote form with LOCAL picture links; note_path: its local file;
## remote_dir: directory of the note in the target (path kind). -> {text, pending: [{abs, key, target, wiki}], map: {ref: {path, target}}}
func to_remote(form: String, note_path: String, remote_dir: String, note_id: String) -> Dictionary:
	var out := {"text": form, "pending": [], "map": {}}
	if kind.is_empty() or not has_pictures(form):
		return out
	var refs := refs_of(form)
	var text := form
	var seen := {}
	var placeable: bool = kind == "notion" and provider != null and provider.has_method("attachment_placeable")
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		if bool(ref["remote"]):
			continue
		if str(ref["kind"]) == "html" and kind == "notion":
			continue                                   # Notion pages have no <img> tags
		if placeable and not bool(provider.attachment_placeable(text, int(ref["start"]), int(ref["end"]))):
			continue                                   # in a table / list item / quote: stays as written (lossless stand-in)
		var wiki := str(ref["kind"]) == "wiki"
		var abs := resolve_local(note_path, str(ref["target"]), wiki)
		if abs.is_empty() or not is_image_name(abs):
			continue                                   # missing / not a picture: stays as written
		var rref := ref_for_local(abs, note_id)
		if rref.is_empty():
			if not seen.has(abs):
				seen[abs] = true
				(out["pending"] as Array).push_front({"abs": abs, "key": local_key(abs), "target": str(ref["target"]), "wiki": wiki, "alt": str(ref["alt"])})
			continue
		(out["map"] as Dictionary)[rref] = {"path": abs, "target": str(ref["target"]), "wiki": wiki}
		text = _splice_remote(text, ref, rref, remote_dir, note_id)
	out["text"] = text
	return out


## The link a remote note in `remote_dir` uses for the remote picture `rref` (Markdown target form).
func _remote_target(rref: String, remote_dir: String) -> String:
	match kind:
		"path":
			return NotesScript.relative_link("/" + remote_dir, "/" + rref)
		"id":
			return ":/" + rref
	return rref


func _splice_remote(text: String, ref: Dictionary, rref: String, remote_dir: String, note_id: String = "") -> String:
	var wiki := str(ref["kind"]) == "wiki"
	var tag := _html_tag_for(ref, rref, remote_dir, note_id)
	if not tag.is_empty():
		return text.substr(0, int(ref["start"])) + tag + text.substr(int(ref["end"]))
	if str(ref["kind"]) == "html":
		return text.substr(0, int(ref["target_start"])) + escape_html(_remote_target(rref, remote_dir)) + text.substr(int(ref["target_end"]))
	if kind == "path":
		var t := ""
		if wiki:
			var name := rref.get_file()
			t = name if str(_names.get(name.to_lower(), rref)) == rref else rref
			return text.substr(0, int(ref["target_start"])) + t + text.substr(int(ref["target_end"]))
		t = NotesScript.relative_link("/" + remote_dir, "/" + rref)
		return text.substr(0, int(ref["target_start"])) + t + text.substr(int(ref["target_end"]))
	var target := (":/" + rref) if kind == "id" else rref
	if wiki:
		return text.substr(0, int(ref["start"])) + "![%s](%s)" % [_alt_with_size(ref), target] + text.substr(int(ref["end"]))
	return text.substr(0, int(ref["target_start"])) + target + text.substr(int(ref["target_end"]))


## The target's own <img> tag for a picture note `note_id` showed as a tag there (kept by to_local), pointing at `rref`:
## unchanged while caption and size are the same, else a plain tag with the new values. "" = the note showed Markdown.
func _html_tag_for(ref: Dictionary, rref: String, remote_dir: String, note_id: String) -> String:
	if note_id.is_empty() or str(ref["kind"]) == "html" or not files.has(rref):
		return ""
	var hs: Variant = (files[rref] as Dictionary).get("html")
	if not (hs is Dictionary) or not ((hs as Dictionary).get(note_id) is Dictionary):
		return ""
	var h: Dictionary = hs[note_id]
	var src := escape_html(_remote_target(rref, remote_dir))
	var alt := str(ref.get("alt", "")).replace("\\]", "]")
	var w := int(ref.get("width", 0))
	var hh := int(ref.get("height", 0))
	if alt == str(h.get("alt", "")) and w == int(h.get("w", 0)) and hh == int(h.get("h", 0)):
		var t := str(h.get("tag", ""))
		if int(h.get("s1", 0)) > int(h.get("s0", 0)) and int(h.get("s1", 0)) <= t.length():
			return t.substr(0, int(h["s0"])) + src + t.substr(int(h["s1"]))
	var out := "<img src=\"%s\" alt=\"%s\"" % [src, escape_html(alt)]
	if w > 0:
		out += " width=\"%d\"" % w
	if hh > 0:
		out += " height=\"%d\"" % hh
	if kind == "id":
		out += " class=\"jop-noMdConv\""          # Joplin's rich text editor keeps such a tag as it is
	return out + ">"


## Remember that note `note_id` shows `rref` as the <img> tag `ref` in the target.
func _remember_html(rref: String, note_id: String, ref: Dictionary) -> void:
	if note_id.is_empty() or not files.has(rref):
		return
	_remember(rref)
	var e: Dictionary = files[rref]
	if not (e.get("html") is Dictionary):
		e["html"] = {}
	var s := int(ref["start"])
	(e["html"] as Dictionary)[note_id] = {"tag": str(ref["raw"]), "s0": int(ref["target_start"]) - s, "s1": int(ref["target_end"]) - s,
		"alt": str(ref.get("alt", "")), "w": int(ref.get("width", 0)), "h": int(ref.get("height", 0))}


static func _alt_with_size(ref: Dictionary) -> String:
	var alt := str(ref.get("alt", ""))
	var w := int(ref.get("width", 0))
	var h := int(ref.get("height", 0))
	if w > 0:
		alt += ("|%dx%d" % [w, h]) if h > 0 else ("|%d" % w)
	return alt.replace("]", "\\]")


## The remote picture for a local file when the index knows it and the file did not change ("" otherwise).
func ref_for_local(abs_path: String, note_id: String = "") -> String:
	var key := local_key(abs_path)
	var cands: Array = _by_local.get(key, [])
	if cands.is_empty():
		return ""
	if not _fresh(abs_path, cands):
		return ""
	var best := ""
	for ref: String in cands:
		var notes: Dictionary = files[ref].get("notes", {})
		if not note_id.is_empty() and notes.has(note_id):
			return ref
		if best.is_empty() or ref < best:
			best = ref
	return best if shared else ""


## True when the local file still has the content recorded for `refs` (size + mtime, else its hash).
func _fresh(abs_path: String, refs: Array) -> bool:
	var e: Dictionary = files[refs[0]]
	var fa := FileAccess.open(abs_path, FileAccess.READ)
	if fa == null:
		return false
	var size := fa.get_length()
	fa.close()
	var mtime := int(FileAccess.get_modified_time(abs_path))
	if size == int(e.get("size", -1)) and mtime == int(e.get("mtime", -1)):
		return true
	var h := ""
	var c: Variant = _hash_cache.get(local_key(abs_path))
	if c is Dictionary and int(c["size"]) == size and int(c["mtime"]) == mtime:
		h = str(c["hash"])                        # hashed off the main thread by prewarm()
	else:
		h = NotesScript.attachment_hash(FileAccess.get_file_as_bytes(abs_path))
	if h != str(e.get("hash", "")):
		return false
	for ref: String in refs:
		files[ref]["size"] = size
		files[ref]["mtime"] = mtime
	return true


## Start of a run: local pictures whose size / mtime moved since the index saw them are hashed OFF the main thread
## once, so _fresh() (called from the synchronous remote-form code) never reads and hashes big files on it.
func prewarm() -> void:
	var jobs: Array = []
	for key: String in _by_local:
		var cands: Array = _by_local[key]
		if cands.is_empty():
			continue
		var abs := local_abs(key)
		var fa := FileAccess.open(abs, FileAccess.READ)
		if fa == null:
			continue
		var size := fa.get_length()
		fa.close()
		var mtime := int(FileAccess.get_modified_time(abs))
		var e: Dictionary = files[cands[0]]
		if size != int(e.get("size", -1)) or mtime != int(e.get("mtime", -1)):
			jobs.append({"key": key, "abs": abs, "size": size, "mtime": mtime})
	for p: Dictionary in perm_files():
		jobs.append(p)
	if jobs.is_empty():
		return
	var hashes: Variant = await off_main(func() -> Array:
		var out: Array = []
		for j: Dictionary in jobs:
			out.append(hash_file(str(j["abs"])))
		return out)
	for i in jobs.size():
		var j: Dictionary = jobs[i]
		_hash_cache[str(j["key"])] = {"size": int(j["size"]), "mtime": int(j["mtime"]), "hash": str((hashes as Array)[i])}


## Local files of lasting problems whose size / mtime changed (their hash tells whether the content really did).
func perm_files() -> Array:
	var out: Array = []
	for key: String in problems:
		var p: Dictionary = problems[key]
		if key.begins_with("remote:") or not bool(p.get("perm", false)) or _by_local.has(key):
			continue
		var abs := local_abs(key)
		if not FileAccess.file_exists(abs):
			continue
		var fa := FileAccess.open(abs, FileAccess.READ)
		if fa == null:
			continue
		var size := fa.get_length()
		fa.close()
		var mtime := int(FileAccess.get_modified_time(abs))
		if size != int(p.get("size", -1)) or mtime != int(p.get("mtime", -1)):
			out.append({"key": key, "abs": abs, "size": size, "mtime": mtime})
	return out


## True when a lasting problem of the local picture `key` still holds: the file did not change since (size + mtime, or
## the same content), the target's limit did not grow above it and it is less than a day old. Otherwise the picture is
## tried again (the status card promises that pictures follow once the cause is fixed).
func blocked(key: String) -> bool:
	var pr: Variant = problems.get(key)
	if not (pr is Dictionary) or not bool((pr as Dictionary).get("perm", false)):
		return false
	var p: Dictionary = pr
	if int(Time.get_unix_time_from_system()) - int(p.get("at", 0)) > PERM_RETRY_S:
		return false
	var lim := int(p.get("limit", 0))
	if lim > 0 and limit_now > lim:
		return false                               # the target accepts larger files now (other plan)
	if not p.has("size"):
		return true                                # recorded by an older version: re-checked after a day
	var abs := local_abs(key)
	var fa := FileAccess.open(abs, FileAccess.READ)
	if fa == null:
		return true
	var size := fa.get_length()
	fa.close()
	var mtime := int(FileAccess.get_modified_time(abs))
	if size == int(p.get("size", -1)) and mtime == int(p.get("mtime", -1)):
		return true
	if size != int(p.get("size", -1)) or str(p.get("hash", "")).is_empty():
		return false
	var c: Variant = _hash_cache.get(key)
	var h := str(c["hash"]) if c is Dictionary and int(c["size"]) == size and int(c["mtime"]) == mtime else hash_file(abs)
	return h == str(p["hash"])                    # only touched: still the same picture


## True when some lasting problem names a size limit of the target (worth asking attachment_limit()).
func has_limit_problems() -> bool:
	for key: String in problems:
		if bool(problems[key].get("perm", false)) and int(problems[key].get("limit", 0)) > 0:
			return true
	return false

# ================================================================ uploads

## Send the pictures of `pending` (to_remote) to the target. Failures are recorded as problems; the picture then stays
## as written in the remote note (the text is synced anyway). -> {sent, failed, transient (bool: retry next run)}
func upload(pending: Array, note_id: String, title: String, note_path: String) -> Dictionary:
	var res := {"sent": 0, "failed": 0, "transient": false}
	_cur_note = note_id
	var root := local_root(note_path)
	for p: Dictionary in pending:
		var abs := str(p["abs"])
		var key := str(p["key"])
		if not ref_for_local(abs, note_id).is_empty():
			continue                                    # sent meanwhile (same picture twice in one note)
		if blocked(key):
			continue                                    # a lasting problem whose cause did not change
		var rd: Dictionary = await off_main(func() -> Dictionary: return read_hashed(abs))      # read + SHA-256 off the main thread
		var bytes: PackedByteArray = rd["bytes"]
		var name := abs.get_file()
		var stat := {"size": bytes.size(), "mtime": int(FileAccess.get_modified_time(abs)), "hash": str(rd["hash"])}
		if bytes.is_empty():
			_problem(key, title, name, I18n.t("The picture file could not be read."), false)
			res["failed"] += 1
			continue
		var ext := NotesScript.sniff_image_ext(bytes)
		if ext.is_empty():
			ext = name.get_extension().to_lower()
		if not IMAGE_EXTS.has(ext):
			_problem(key, title, name, I18n.t("Not a supported picture – only pictures are synced."), true, stat)
			res["failed"] += 1
			continue
		if bytes.size() > MAX_BYTES:
			_problem(key, title, name, I18n.t("The picture is larger than 100 MB."), true, stat)
			res["failed"] += 1
			continue
		var hash := str(rd["hash"])
		var r: Dictionary = await _send_one(abs, key, bytes, hash, name, root, note_id, title)
		if r.get("ok", false):
			var ref := str(r["ref"])
			var notes := {note_id: 1} if not note_id.is_empty() else {}
			if files.has(ref):
				notes.merge(files[ref].get("notes", {}))
			_put_entry(ref, {"local": key, "hash": hash, "size": bytes.size(), "mtime": int(FileAccess.get_modified_time(abs)),
				"rrev": str(r.get("rev", "")), "notes": notes})
			problems.erase(key)
			if not bool(r.get("same", false)) and not bool(r.get("reused", false)):
				stats["sent"] += 1
				stats["bytes_sent"] += bytes.size()
				res["sent"] += 1
				log.append(I18n.t("↑ picture %s") % name)
		else:
			var perm := bool(r.get("skip", false))
			if perm and int(r.get("limit", 0)) > 0:
				stat["limit"] = int(r["limit"])
			_problem(key, title, name, str(r.get("error", I18n.t("Error"))), perm, stat)
			res["failed"] += 1
			if not perm:
				res["transient"] = true
	return res


## Path targets: the picture at `want` that the index knows as revision `old_rev` has another revision in the listing
## (changed in the target too). Keep the target's version next to the local file before the local one replaces it.
## -> {ok, rev (the listed revision to replace), same (the target already has the new content), error}
func _keep_remote_version(want: String, abs: String, hash: String, old_hash: String, title: String) -> Dictionary:
	var g: Dictionary = await provider.get_attachment(want)
	if not g.get("ok", false):
		if bool(g.get("missing", false)):
			return {"ok": true, "rev": "", "same": false}
		return {"ok": false, "error": I18n.t("The picture was changed in the target meanwhile – it follows in the next run.")}
	var bytes: PackedByteArray = g.get("bytes", PackedByteArray())
	var rh: String = await off_main(func() -> String: return NotesScript.attachment_hash(bytes))
	var rev := str(g.get("rev", ""))
	if rh == hash:
		return {"ok": true, "rev": rev, "same": true}
	if rh != old_hash:
		var imp: Dictionary = await off_main(func() -> Dictionary: return import_bytes(abs.get_base_dir(), bytes, want.get_file()))
		if not imp.get("ok", false):
			return {"ok": false, "error": I18n.t("The picture was changed in the target meanwhile – it follows in the next run.")}
		stats["received"] += 1
		stats["bytes_received"] += bytes.size()
		var msg := I18n.t("Picture changed on both sides – the target's version was saved as “%s”.") % str(imp["path"]).get_file()
		warnings.append("%s: %s" % [title, msg] if not title.is_empty() else msg)     # shown once as a notice in the log
	return {"ok": true, "rev": rev, "same": false}


func _send_one(abs: String, key: String, bytes: PackedByteArray, hash: String, name: String, root: String, note_id: String, title: String = "") -> Dictionary:
	# the same content is known under another local file: a local rename / copy
	var same_ref := ""
	for ref: String in files:
		var e: Dictionary = files[ref]
		if str(e.get("hash", "")) == hash and str(e.get("local", "")) != key:
			if not FileAccess.file_exists(local_abs(str(e.get("local", "")))) or same_ref.is_empty():
				same_ref = ref
	if kind != "path":
		# renamed locally (the old file is gone): the remote picture is the same — nothing to send
		var same_page := not same_ref.is_empty() and (files[same_ref].get("notes", {}) as Dictionary).has(note_id)
		if not same_ref.is_empty() and (shared or same_page) and not FileAccess.file_exists(local_abs(str(files[same_ref].get("local", "")))):
			var reuse := str(same_ref)
			_drop_entry(reuse)
			return {"ok": true, "ref": reuse, "rev": "", "reused": true}
		return await provider.put_attachment("", bytes, name, {"mime": MIME.get(name.get_extension().to_lower(), "application/octet-stream"), "hash": hash})
	var want := remote_path_for(abs, root)
	# a picture renamed locally (same content, old file gone): move it in the target instead of sending it again
	if not same_ref.is_empty() and same_ref != want and not FileAccess.file_exists(local_abs(str(files[same_ref].get("local", "")))) \
			and provider.has_method("move_attachment") and not _remote_has(want):
		var mv: Dictionary = await provider.move_attachment(same_ref, want)
		if mv.get("ok", false):
			_drop_entry(same_ref)
			_track_remote(str(mv.get("ref", want)), str(mv.get("rev", "")))
			stats["moved"] += 1
			log.append(I18n.t("→ picture renamed in the target: %s") % str(mv.get("ref", want)))
			return {"ok": true, "ref": str(mv.get("ref", want)), "rev": str(mv.get("rev", "")), "reused": true}
	# a changed picture keeps its place (the old entry of this local file)
	var old_rev := ""
	var old_hash := ""
	var overwrite := false
	for ref: String in _by_local.get(key, []):
		if ref == want:
			old_rev = str(files[ref].get("rrev", ""))
			old_hash = str(files[ref].get("hash", ""))
			overwrite = true
	if overwrite and remote_files != null:
		# syncimg-fix: changed in the target as well since the last run? Its version must not be lost.
		var listed := str((remote_files as Dictionary).get(str(_remote_lower.get(want.to_lower(), want)), ""))
		if not listed.is_empty() and listed != old_rev:
			var kept: Dictionary = await _keep_remote_version(want, abs, hash, old_hash, title)
			if not kept.get("ok", false):
				return {"ok": false, "error": str(kept.get("error", ""))}
			if bool(kept.get("same", false)):
				return {"ok": true, "ref": want, "rev": str(kept.get("rev", listed)) if not str(kept.get("rev", "")).is_empty() else listed, "same": true}
			old_rev = str(kept.get("rev", "")) if not str(kept.get("rev", "")).is_empty() else listed
	var attempt := want
	for i in 3:
		var r: Dictionary = await provider.put_attachment(attempt, bytes, name, {"overwrite": overwrite, "rev": old_rev})
		if r.get("ok", false):
			_track_remote(str(r.get("ref", attempt)), str(r.get("rev", "")))
			return r
		if not bool(r.get("exists", false)):
			return r
		# another picture of that name is in the target: keep it, use a name with the content hash
		var base := want.get_basename()
		attempt = "%s-%s.%s" % [base, hash.left(NotesScript.ATTACH_HASH_LEN), want.get_extension()] if i == 0 else "%s-%s-%d.%s" % [base, hash.left(NotesScript.ATTACH_HASH_LEN), i + 1, want.get_extension()]
		overwrite = false
	return {"ok": false, "error": I18n.t("Target already exists: %s") % want}


func _remote_has(path: String) -> bool:
	return remote_files != null and _remote_lower.has(path.to_lower())


func _track_remote(path: String, rev: String) -> void:
	if remote_files == null or kind != "path":
		return
	(remote_files as Dictionary)[path] = rev
	_remote_lower[path.to_lower()] = path
	if not _names.has(path.get_file().to_lower()):
		_names[path.get_file().to_lower()] = path


## A provider exchanged refs while writing (Notion: an upload became a file of the page).
func remap(changes: Dictionary, note_id: String) -> void:
	for old: String in changes:
		var new := str(changes[old])
		if not files.has(old) or new.is_empty():
			continue
		var e: Dictionary = (files[old] as Dictionary).duplicate(true)
		if not note_id.is_empty():
			(e["notes"] as Dictionary)[note_id] = 1
		_drop_entry(old)
		_put_entry(new, e)


## Refs that only lived until the write (uploads not attached): forget them, their pictures are sent again.
func drop_ephemeral() -> int:
	if ephemeral.is_empty():
		return 0
	var n := 0
	for ref: String in files.keys():
		if ref.begins_with(ephemeral):
			_drop_entry(ref)
			n += 1
	return n


## extra: {size, mtime, hash, limit} of a lasting problem (blocked() compares them later).
func _problem(key: String, title: String, name: String, error: String, perm: bool, extra: Dictionary = {}) -> void:
	var p := {"title": title, "name": name, "error": error, "perm": perm, "note": _cur_note, "at": int(Time.get_unix_time_from_system())}
	if perm:
		p.merge(extra)
	problems[key] = p
	_problem_seen[key] = true
	log.append("! " + I18n.t("Picture “%s” in “%s” not synced: %s") % [name, title, error])

# ================================================================ remote -> local

## A picture a provider could not place while writing note `note_id` (Notion: re-upload / block append failed).
## f: {ref, path, name, error}. Transient: the note is sent again next run (the engine sets att_push).
func write_failed(f: Dictionary, note_id: String, title: String) -> void:
	_cur_note = note_id
	var path := str(f.get("path", ""))
	var key := local_key(path) if not path.is_empty() else "remote:" + str(f.get("ref", ""))
	var name := str(f.get("name", ""))
	if name.is_empty():
		name = path.get_file() if not path.is_empty() else str(f.get("ref", "")).get_file()
	_problem(key, title, name, str(f.get("error", I18n.t("Error"))), false)


## Forget a ref (an upload the provider placed as a stand-in on purpose: it is not retried).
func forget_ref(ref: String) -> void:
	_drop_entry(ref)


## Local text for a remote form. note_path: the local note file the links start from; remote_path: the note in the
## target; old_raw: the local text before (embeds stay embeds). <img> tags become ![alt|WxH](link) (their tag is kept in
## the index for the way back). -> {text, retry (bool: a download failed for a moment)}
func to_local(theirs: String, note_id: String, title: String, note_path: String, remote_path: String, old_raw: String = "") -> Dictionary:
	var out := {"text": theirs, "retry": false}
	if kind.is_empty() or not has_pictures(theirs):
		return out
	_cur_note = note_id
	var refs := refs_of(theirs)
	if refs.is_empty():
		return out
	var root := local_root(note_path)
	var ldir := note_path.get_base_dir()
	var remote_dir := remote_path.get_base_dir()
	var prefer_wiki := {}
	if old_raw.contains("![["):
		for r0 in NotesScript.parse_image_refs(old_raw):
			if str(r0["kind"]) == "wiki":
				var a0 := resolve_local(note_path, str(r0["target"]), true)
				if not a0.is_empty():
					prefer_wiki[a0] = true
	var text := theirs
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		if str(ref["kind"]) == "html" and kind == "notion":
			continue
		var rref := _ref_of(ref, remote_dir)
		if rref.is_empty():
			continue
		var abs := ""
		if files.has(rref) and FileAccess.file_exists(local_abs(str(files[rref].get("local", "")))):
			abs = local_abs(str(files[rref]["local"]))
			if not note_id.is_empty():
				(files[rref]["notes"] as Dictionary)[note_id] = 1
		else:
			if root.is_empty():
				continue
			var g: Dictionary = await provider.get_attachment(rref)
			if not g.get("ok", false):
				if not bool(g.get("missing", false)):
					out["retry"] = true
					_problem("remote:" + rref, title, rref.get_file(), str(g.get("error", I18n.t("Error"))), false)
				continue
			var bytes: PackedByteArray = g.get("bytes", PackedByteArray())
			var name := str(g.get("name", ""))
			if name.is_empty():
				name = rref.get_file()
			var att_dir := root.path_join(NotesScript.ATTACH_DIR)
			var imp: Dictionary = await off_main(func() -> Dictionary: return import_bytes(att_dir, bytes, name))
			if not imp.get("ok", false):
				_problem("remote:" + rref, title, name, I18n.t(str(imp.get("error", "Error"))), true)
				continue
			abs = str(imp["path"])
			problems.erase("remote:" + rref)
			_put_entry(rref, {"local": local_key(abs), "hash": str(imp["hash"]), "size": bytes.size(),
				"mtime": int(FileAccess.get_modified_time(abs)), "rrev": str(g.get("rev", "")), "notes": {note_id: 1} if not note_id.is_empty() else {}})
			stats["received"] += 1
			stats["bytes_received"] += bytes.size()
			log.append(I18n.t("↓ picture %s") % abs.get_file())
		if str(ref["kind"]) == "html":
			_remember_html(rref, note_id, ref)
		text = _splice_local(text, ref, abs, root, ldir, prefer_wiki.has(abs))
	out["text"] = text
	return out


## to_local() without any transfer: only pictures the index knows (conflict display, "keep both"). Pure file IO.
func to_local_known(theirs: String, note_path: String, remote_path: String) -> String:
	if kind.is_empty() or not has_pictures(theirs):
		return theirs
	var refs := refs_of(theirs)
	var root := local_root(note_path)
	var text := theirs
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		if str(ref["kind"]) == "html" and kind == "notion":
			continue
		var rref := _ref_of(ref, remote_path.get_base_dir())
		if rref.is_empty() or not files.has(rref):
			continue
		var abs := local_abs(str(files[rref].get("local", "")))
		if FileAccess.file_exists(abs):
			text = _splice_local(text, ref, abs, root, note_path.get_base_dir(), false)
	return text


# ================================================================ migration (targets synced before wave 9)

## Picture references of a LOCAL note that do not resolve to a local file but look like references of this target:
## what a text-only version (wave 8) copied from the target as it was — vault paths relative to the remote note,
## Joplin ":/<id>" resources (also <img> tags), pre-signed Notion links (they expire after an hour).
func foreign_refs(raw: String, note_path: String, remote_dir: String) -> Array:
	var out: Array = []
	if kind.is_empty() or not has_pictures(raw):
		return out
	for ref: Dictionary in refs_of(raw):
		if str(ref["kind"]) == "html" and kind == "notion":
			continue
		if not bool(ref["remote"]):
			var abs := ""
			if str(ref["kind"]) == "wiki":
				abs = resolve_local(note_path, str(ref["target"]), true)       # embeds are found by name by nature
			else:
				# strictly relative to the note (the by-name fallback would accept a vault link once its picture
				# was fetched, and the note would keep the vault's path)
				var t := str(ref["path"])
				abs = t if t.is_absolute_path() else note_path.get_base_dir().path_join(t).simplify_path()
			if not abs.is_empty() and FileAccess.file_exists(abs):
				continue                               # a working local picture
		if not _ref_of(ref, remote_dir).is_empty():
			out.append(ref)
	return out


## Re-point the foreign references of a local note (foreign_refs) to the local files the index knows for them (fetched
## from the target by to_local() before). Pure file IO. -> the new text (unchanged when nothing is known)
func relink(raw: String, note_id: String, note_path: String, remote_dir: String) -> String:
	var refs := foreign_refs(raw, note_path, remote_dir)
	var root := local_root(note_path)
	var text := raw
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		var rref := _ref_of(ref, remote_dir)
		if not files.has(rref):
			continue
		var abs := local_abs(str(files[rref].get("local", "")))
		if not FileAccess.file_exists(abs):
			continue
		if not note_id.is_empty():
			(files[rref]["notes"] as Dictionary)[note_id] = 1
		if str(ref["kind"]) == "html":
			_remember_html(rref, note_id, ref)
		text = _splice_local(text, ref, abs, root, note_path.get_base_dir(), false)
	return text


func _splice_local(text: String, ref: Dictionary, abs: String, root: String, ldir: String, want_wiki: bool) -> String:
	if str(ref["kind"]) == "html":
		# the app shows Markdown pictures with their size; the target's tag comes back with to_remote()
		return text.substr(0, int(ref["start"])) + "![%s](%s)" % [_alt_with_size(ref), NotesScript.relative_link(ldir, abs)] + text.substr(int(ref["end"]))
	var wiki := str(ref["kind"]) == "wiki"
	if wiki or want_wiki:
		var name := abs.get_file()
		var t := name
		if not root.is_empty() and NotesScript.resolve_target(ldir, root, name, true, {}).simplify_path() != abs:
			t = abs.substr(root.length() + 1) if abs.begins_with(root + "/") else NotesScript.relative_link(ldir, abs).uri_file_decode()
		if wiki:
			return text.substr(0, int(ref["target_start"])) + t + text.substr(int(ref["target_end"]))
		var inner := t
		var alt := str(ref.get("alt", ""))
		if not alt.is_empty():
			inner += "|" + alt
		if int(ref.get("width", 0)) > 0:
			inner += ("|%dx%d" % [int(ref["width"]), int(ref["height"])]) if int(ref.get("height", 0)) > 0 else ("|%d" % int(ref["width"]))
		return text.substr(0, int(ref["start"])) + "![[%s]]" % inner + text.substr(int(ref["end"]))
	var link := NotesScript.relative_link(ldir, abs)
	return text.substr(0, int(ref["target_start"])) + link + text.substr(int(ref["target_end"]))


## Store downloaded picture bytes in a local attachment folder (Notes.import_attachment semantics, thread-safe):
## keeps `name` when free or identical, another file of that name gets "-<hash>", identical content under another
## name is reused. -> {ok, path, hash, reused, error (English source)}
static func import_bytes(att_dir: String, bytes: PackedByteArray, name: String) -> Dictionary:
	var info := NotesScript.image_source_info(bytes, name)
	if not bool(info["ok"]):
		return {"ok": false, "path": "", "hash": "", "reused": false, "error": str(info["error"])}
	if NotesScript.sniff_image_ext(bytes).is_empty() and name.get_extension().to_lower() != "tga":
		return {"ok": false, "path": "", "hash": "", "reused": false, "error": "Not a supported picture (PNG, JPEG, WebP, GIF, SVG, BMP, TGA)."}
	var file := Store.safe_filename(name.get_file().uri_file_decode()).replace("%", "")
	var ext := str(info["ext"])
	if file.get_extension().to_lower() != ext and not (ext == "jpg" and file.get_extension().to_lower() == "jpeg"):
		file = (file.get_basename() if IMAGE_EXTS.has(file.get_extension().to_lower()) else file) + "." + ext
	var hash := NotesScript.attachment_hash(bytes)
	Store.ensure_dir(att_dir)
	var same := NotesScript._same_content(att_dir, bytes, hash, file)
	if not same.is_empty():
		return {"ok": true, "path": same, "hash": hash, "reused": true, "error": ""}
	if FileAccess.file_exists(att_dir.path_join(file)):
		file = "%s-%s.%s" % [file.get_basename(), hash.left(NotesScript.ATTACH_HASH_LEN), file.get_extension()]
	var k := 2
	var want := file
	while FileAccess.file_exists(att_dir.path_join(file)):
		file = "%s-%d.%s" % [want.get_basename(), k, want.get_extension()]
		k += 1
	var path := att_dir.path_join(file)
	if not Store.write_bytes(path, bytes):
		return {"ok": false, "path": "", "hash": hash, "reused": false, "error": "The picture could not be saved."}
	return {"ok": true, "path": path, "hash": hash, "reused": false, "error": ""}

# ================================================================ pictures changed in the target (path kind)

## After the notes: pictures the index knows whose remote revision changed (edited in place on the phone / in
## Obsidian) are fetched again; pictures gone from the target are forgotten. Local pictures are never deleted.
func refresh_from_remote() -> void:
	if kind != "path" or remote_files == null:
		return
	var listing: Dictionary = remote_files
	for ref: String in files.keys():
		var e: Dictionary = files[ref]
		if not listing.has(ref):
			if _remote_lower.has(ref.to_lower()):
				continue
			_drop_entry(ref)                       # deleted or renamed in the target: the notes say where it went
			continue
		var rev := str(listing[ref])
		if rev.is_empty() or str(e.get("rrev", "")).is_empty() or rev == str(e.get("rrev", "")):
			if str(e.get("rrev", "")).is_empty() and not rev.is_empty():
				files[ref]["rrev"] = rev
			continue
		var abs := local_abs(str(e.get("local", "")))
		var g: Dictionary = await provider.get_attachment(ref)
		if not g.get("ok", false):
			continue
		var bytes: PackedByteArray = g.get("bytes", PackedByteArray())
		var hs: Array = await off_main(func() -> Array: return [NotesScript.attachment_hash(bytes), hash_file(abs) if FileAccess.file_exists(abs) else ""])
		var hash := str(hs[0])
		files[ref]["rrev"] = str(g.get("rev", rev)) if not str(g.get("rev", "")).is_empty() else rev
		if hash == str(e.get("hash", "")):
			continue                               # only the revision moved (touched, re-uploaded by a client)
		stats["received"] += 1
		stats["bytes_received"] += bytes.size()
		var local_same := FileAccess.file_exists(abs) and str(hs[1]) == str(e.get("hash", ""))
		if local_same and NotesScript.image_source_info(bytes, ref.get_file())["ok"] and Store.write_bytes(abs, bytes):
			_remember(ref)
			files[ref]["hash"] = hash
			files[ref]["size"] = bytes.size()
			files[ref]["mtime"] = int(FileAccess.get_modified_time(abs))
			stats["updated"] += 1
			log.append(I18n.t("↓ picture changed in the target: %s") % abs.get_file())
		elif FileAccess.file_exists(abs):
			# changed on both sides: the local picture stays, the target's version is kept next to it
			var imp: Dictionary = await off_main(func() -> Dictionary: return import_bytes(abs.get_base_dir(), bytes, ref.get_file()))
			if imp.get("ok", false):
				warnings.append(I18n.t("Picture changed on both sides – the target's version was saved as “%s”.") % str(imp["path"]).get_file())


## Problems of earlier runs whose picture was synced meanwhile, or whose note is gone, are dropped.
func prune_problems(local_ids: Dictionary) -> void:
	for key: String in problems.keys():
		if _problem_seen.has(key):
			continue
		var p: Dictionary = problems[key]
		if key.begins_with("remote:"):
			if not bool(p.get("perm", false)):
				problems.erase(key)                # a download that failed for a moment: said in its run only
			continue
		var cands: Array = _by_local.get(key, [])
		if not FileAccess.file_exists(local_abs(key)) or (not cands.is_empty() and _fresh(local_abs(key), cands)):
			problems.erase(key)
			continue
		# the note that showed the picture is gone (or no longer synced with this target)
		var holder := str(p.get("note", ""))
		if not holder.is_empty() and not local_ids.has(holder):
			problems.erase(key)


## Problems for the target status: [{title, name, error}] (newest first, at most `limit`).
func problem_list(limit: int = 20) -> Array:
	var out: Array = []
	for key: String in problems:
		var p: Dictionary = problems[key]
		out.append({"title": str(p.get("title", "")), "name": str(p.get("name", key.get_file())), "error": str(p.get("error", "")), "at": int(p.get("at", 0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) > int(b["at"]))
	return out.slice(0, limit)
