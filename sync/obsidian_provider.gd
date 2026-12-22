class_name ObsidianProvider
extends FolderProvider
## An Obsidian vault (or a folder in one) as a sync target: the folder sync, plus pages that look like the wiki.
## Every wiki page gets the Table Imp CSS class, a generated info box and – NPCs – portrait, stat block and actions
## (see ObsidianMd). The sync engine never sees these additions: read() takes them away, write() puts them back.
##
## config: {path: the notes folder, vault: the vault it lies in, snippet, templates, templates_dir, npc}
## Runs on a worker thread, so everything it shows comes from a snapshot (ObsidianPages.snapshot) set before the run:
##   pages    note id -> {classes, props, top, section?, bottom, files: [{src, dst}]}
## What was changed in Obsidian is collected for the main thread (ObsidianPages.apply):
##   incoming note id -> {portrait?, statblock?, section?}
##   fresh    note id -> {props, section, has_section}   a copied page that got its own id in this run

const SYS_DIR := "_Table_Imp"
const OLD_SYS_DIR := "_Table Imp"          # its name in the first version (ObsidianVault.migrate renames it)
const PICTURES := "Pictures"

var pages: Dictionary = {}
var decor_state_path := ""
var incoming: Dictionary = {}
var fresh: Dictionary = {}
var rewritten := 0
var _state: Dictionary = {}
var _state_loaded := false
var _unapplied: Dictionary = {}          # id -> entry before a change from Obsidian was taken over (null = none)
var _skip: PackedStringArray = PackedStringArray()


func _init(cfg: Dictionary = {}) -> void:
	super(cfg)
	_skip.append(SYS_DIR.to_lower())
	_skip.append(OLD_SYS_DIR.to_lower())
	# templates the user keeps in an own folder of the vault that happens to lie below the notes folder
	var vault := str(cfg.get("vault", "")).trim_suffix("/")
	var tdir := str(cfg.get("templates_dir", "")).strip_edges()
	if not vault.is_empty() and not tdir.is_empty() and not root.is_empty():
		var abs := vault.path_join(tdir)
		if abs.begins_with(root + "/"):
			_skip.append(abs.substr(root.length() + 1).to_lower())


func is_system(rel: String) -> bool:
	var l := rel.to_lower()
	for s in _skip:
		if l == s or l.begins_with(s + "/"):
			return true
	return false


func list_remote() -> Dictionary:
	var res := super()
	if res["ok"]:
		res["entries"] = (res["entries"] as Array).filter(func(e: Dictionary) -> bool: return not is_system(str(e["path"])))
	return res


func list_dirs() -> Dictionary:
	var res := super()
	if res["ok"]:
		var dirs := PackedStringArray()
		for d: String in res["dirs"]:
			if not is_system(d):
				dirs.append(d)
		res["dirs"] = dirs
	return res


func list_attachments() -> Dictionary:
	var res := super()
	if res["ok"]:
		for p: String in (res["files"] as Dictionary).keys():
			if is_system(p):
				(res["files"] as Dictionary).erase(p)
	return res


func read(remote_id: String) -> Dictionary:
	var r := super(remote_id)
	if r.get("ok", false):
		r["markdown"] = ObsidianMd.undecorate(str(r["markdown"]))["text"]
	return r


func write(remote_id: String, path: String, markdown: String, meta: Dictionary = {}) -> Dictionary:
	var id := str(meta.get("id", ""))
	if id.is_empty():
		id = str(SyncEngine.parse_note(markdown)["id"])
	var rel := _resolve(remote_id) if not remote_id.is_empty() else path
	var old := {}
	if not rel.is_empty() and FileAccess.file_exists(root.path_join(rel)):
		var r := Store.read_text_checked(root.path_join(rel))
		if not r["ok"]:
			return fail(I18n.t("File is not readable: %s") % rel)
		old = ObsidianMd.undecorate(str(r["text"]))
	var text := markdown
	if pages.has(id):
		var d := _effective(id, old)
		_copy_files(d)
		text = ObsidianMd.decorate(markdown, d)
		_remember(id, d)
	elif not old.is_empty() and bool(old["decorated"]):
		fresh[id] = old                                  # a copy of a page: its own id is written back just now
	return super(remote_id, path, text, meta)


## After the run: every page shows what Table Imp knows now (a changed stat block, a new connection), and what was
## changed in Obsidian is collected. notes: the sync state of the target ({id: {remote_path}}).
func refresh(notes: Dictionary) -> void:
	for id: String in pages:
		if Store.quitting():
			keep_decor()
			return
		var st: Variant = notes.get(id)
		if not (st is Dictionary) or str((st as Dictionary).get("remote_path", "")).is_empty():
			continue
		var p := root.path_join(str(st["remote_path"]))
		var r := Store.read_text_checked(p)
		if not r["ok"] or str(r["text"]).strip_edges().is_empty():
			continue
		var raw := str(r["text"])
		var u := ObsidianMd.undecorate(raw)
		var d := _effective(id, u)
		_copy_files(d)
		var want := ObsidianMd.decorate(str(u["text"]), d)
		if SyncEngine.norm(want) != SyncEngine.norm(raw):
			if atomic_write(p, want):
				rewritten += 1
		_remember(id, d)
	_save_decor()


## The decoration of a page for this run: the snapshot, but what the user changed in Obsidian since the last run
## (compared with what was written then) stays and is handed to the main thread.
func _effective(id: String, old: Dictionary) -> Dictionary:
	var d: Dictionary = (pages[id] as Dictionary).duplicate(true)
	_load_decor()
	var last: Variant = _state.get(id)
	if old.is_empty() or not bool(old.get("decorated", false)) or not (last is Dictionary):
		return d
	var got: Dictionary = incoming.get(id, {})
	var props: Dictionary = d.get("props", {})
	var last_props: Dictionary = (last as Dictionary).get("props", {}) if (last as Dictionary).get("props") is Dictionary else {}
	for key: String in props.keys():
		if not last_props.has(key):
			continue
		var theirs := str((old["props"] as Dictionary).get(key, ""))
		if theirs != str(last_props[key]):
			props[key] = theirs
			got[key] = theirs
	if d.has("section") and (last as Dictionary).has("section") and bool(old.get("has_section", false)):
		if _lines(str(old["section"])) != _lines(str(last["section"])):
			d["section"] = str(old["section"])
			got["section"] = str(old["section"])
	if not got.is_empty():
		incoming[id] = got
	return d


static func _lines(s: String) -> String:
	var out := PackedStringArray()
	for l in s.replace("\r\n", "\n").split("\n"):
		if not l.strip_edges().is_empty():
			out.append(l.strip_edges())
	return "\n".join(out)


func _remember(id: String, d: Dictionary) -> void:
	_load_decor()
	var e := {"props": (d.get("props", {}) as Dictionary).duplicate()}
	if d.has("section"):
		e["section"] = str(d["section"])
	if incoming.has(id) and not _unapplied.has(id):
		_unapplied[id] = _state.get(id)
	_state[id] = e


## Pictures the info box shows (portrait, page picture): copied into the vault once and when they change.
func _copy_files(d: Dictionary) -> void:
	for f: Dictionary in d.get("files", []):
		var src := str(f.get("src", ""))
		var dst := root.path_join(str(f.get("dst", "")))
		if src.is_empty() or not FileAccess.file_exists(src):
			continue
		if FileAccess.file_exists(dst) and FileAccess.get_modified_time(dst) >= FileAccess.get_modified_time(src):
			continue
		Store.ensure_dir(dst.get_base_dir())
		DirAccess.copy_absolute(src, dst)


func _load_decor() -> void:
	if _state_loaded:
		return
	_state_loaded = true
	if not decor_state_path.is_empty() and FileAccess.file_exists(decor_state_path):
		var v: Variant = Store.read_json(decor_state_path, {})
		if v is Dictionary:
			_state = v


## End of the notes step (the run may stop here): remember what the pages were written with. What was changed in Obsidian
## and is not applied to its NPC yet keeps its old entry, so the next run finds the change again.
func keep_decor() -> void:
	_load_decor()
	var now := _state.duplicate()
	for id: String in _unapplied:
		if _unapplied[id] == null:
			_state.erase(id)
		else:
			_state[id] = _unapplied[id]
	_save_decor()
	_state = now


func _save_decor() -> void:
	if decor_state_path.is_empty():
		return
	for id: String in _state.keys():
		if not pages.has(id):
			_state.erase(id)
	Store.write_json(decor_state_path, _state)
