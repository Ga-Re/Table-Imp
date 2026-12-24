class_name LibFolders
extends RefCounted
## The user's own folders in the Library: `Library.folders`. Folders are a VIEW over all collections (own content, starter,
## packs) – no file moves and no collection file changes. An item lies in exactly one folder or in none (the top of its
## category). Main thread only (but suggest(), which is pure).
##
##   <workspace>/library/folders.json   {version, folders: [{id, cat, parent, name, icon, color}], items: {folder id: [item id]},
##                                       kept: {key: folder id}}   (guarded write: .lastgood, see Store.write_guarded)
##
## Category (cat): the entries of the library's rail that hold items (CATS). Videos count as map pictures, like in the rail;
## terrain, paths, patterns, roofs and textures share "surface". An item that changes its category leaves its folder until it
## comes back; items whose collection is missing right now (damaged index, disk away) keep their place in the file.
## kept: where the items of a DELETED collection lay, by content / place in the pack – the same pack imported again (also a
## newer version of it, also beside the old one) falls into the same folders. Single deleted items are forgotten.
##
## Every operation returns a step {id, moved, skipped, …} ({} = nothing changed, the reason is in last_error, translated).
## undo(step) takes it back and returns the step that does it again.

signal changed                        # folders or their contents changed (batched, deferred)

const VERSION := 1
const CATS := ["map", "map_image", "image", "surface", "token", "effect", "sound", "light", "composite", "creature", "handout"]
const NONE := "-"                     # filter key "folder": items in no folder
const OFFER_KEY := "library/folder_offer"   # setting (default true): offer folders for new items after an import
const MAX_DEPTH := 8
const MAX_FOLDERS := 5000
const MAX_NAME := 60
const MAX_KEPT := 20000
const NOTICE := "broken:libfolders"
const _WORKER_FROM := 3000            # so many sorted items: the file is written on a worker

var last_error := ""
## The file could not be read: nothing is changed or saved until the user decides (notice).
var broken := false

var _lib: Node                        # the Library autoload
var _path := ""
var _gen := 0                         # bumped with the workspace: steps of another one are refused
var _folders: Dictionary = {}         # id -> {id, cat, parent, name, icon, color}
var _of: Dictionary = {}              # item id -> folder id, as stored (the item may be missing or of another category)
var _raw: Dictionary = {}             # folder id -> {item id: true}, the same the other way round
var _eff: Dictionary = {}             # item id -> folder id, only what is really shown there
var _in: Dictionary = {}              # folder id -> {item id: true} of _eff
var _kept: Dictionary = {}
var _more: Dictionary = {}            # keys of a newer version in the file: written back
var _indexed := false                 # _eff / _in are up to date
var _kids: Dictionary = {}            # "cat|parent" -> [folder id] sorted by name (built when asked for)
var _live: Dictionary = {}            # pack key -> item id of a sorted item (see _keys_of)
var _live_ok := false
var _step: Dictionary = {}            # what the running operation changed
var _depth := 0
var _dirty := false
var _writing := false                 # a worker has the newest state and has not written it yet
var _emit_pending := false
var _mutex := Mutex.new()             # guards _seq; held while the file is written
var _seq := 0


func _init(lib: Node) -> void:
	_lib = lib

# ================================================================ load / save

## Read and check the file. Works on any thread (the library's index loader). -> what take() needs.
## A file that is gone although there is a backup, or that holds something else than folders, counts as damaged: the user is
## asked, and the good backup is not replaced.
static func read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"path": path, "broken": true} if Store.has_backup(path) else clean({}).merged({"path": path, "broken": false})
	var data: Variant = Store.read_json(path)
	if Store.read_failed(path) or not (data is Dictionary and data.get("folders") is Array and data.get("items") is Dictionary):
		return {"path": path, "broken": true}
	Store.read_json_guarded(path)       # only now: this read brings the backup up to date
	return clean(data).merged({"path": path, "broken": false})


## Worker: items of an import whose workspace was left meanwhile (Library._register_late) go into their folder in the file of
## that workspace. Nothing when the folder is gone there or the file cannot be read.
static func add_late(path: String, items: Array, fid: String) -> void:
	if fid.is_empty() or not FileAccess.file_exists(path):
		return
	var got := read_file(path)
	if bool(got["broken"]) or not (got["folders"] as Dictionary).has(fid):
		return
	var cat := str(got["folders"][fid]["cat"])
	var data: Dictionary = Store.read_json(path)
	var list: Array = data["items"][fid] if data["items"].get(fid) is Array else []
	for it: Dictionary in items:
		if _cat(str(it["kind"]), str(it["category"]), Library.is_map_picture(it)) == cat and not list.has(it["id"]):
			list.append(it["id"])
	data["items"][fid] = list
	Store.write_json_guarded(path, data, (got["of"] as Dictionary).size() < _WORKER_FROM, false)


## Any content -> {folders, of, kept, more}: unknown parents and circles go to the top, an item named twice stays in the
## first folder, two folders of one name in one place get different names, everything unusable is left out.
static func clean(data: Dictionary) -> Dictionary:
	var folders := {}
	var list: Variant = data.get("folders", [])
	for f: Variant in list if list is Array else []:
		if not (f is Dictionary) or folders.size() >= MAX_FOLDERS:
			continue
		var id := str(f.get("id", ""))
		var cat := str(f.get("cat", ""))
		if id.is_empty() or id == NONE or folders.has(id) or cat.is_empty():
			continue
		var name := clean_name(str(f.get("name", "")))
		folders[id] = {"id": id, "cat": cat, "parent": str(f.get("parent", "")) if f.get("parent") != null else "",
			"name": name if not name.is_empty() else "?", "icon": WikiLook.clean_icon(f.get("icon", "")), "color": WikiLook.clean_color(f.get("color", ""))}
	_repair(folders)
	var of := {}
	var items: Variant = data.get("items", {})
	if items is Dictionary:
		for fid: Variant in items:
			if folders.has(str(fid)) and items[fid] is Array:
				for id: Variant in items[fid]:
					if id is String and not (id as String).is_empty() and not of.has(id):
						of[id] = str(fid)
	var kept := {}
	var k: Variant = data.get("kept", {})
	if k is Dictionary:
		for key: Variant in k:
			if folders.has(str(k[key])) and kept.size() < MAX_KEPT:
				kept[str(key)] = str(k[key])
	var more := {}
	for key: Variant in data:
		if not str(key) in ["version", "folders", "items", "kept"]:
			more[key] = data[key]
	return {"folders": folders, "of": of, "kept": kept, "more": more}


## Parents that are missing, of another category, too deep or in a circle -> top; names unique among neighbours. In place.
static func _repair(folders: Dictionary) -> void:
	for id: String in folders:
		var f: Dictionary = folders[id]
		var p := str(f["parent"])
		if not p.is_empty() and (not folders.has(p) or folders[p]["cat"] != f["cat"]):
			f["parent"] = ""
	for id: String in folders:
		var n := 0
		var at := str(folders[id]["parent"])
		while not at.is_empty() and at != id and n < MAX_DEPTH:
			at = str(folders[at]["parent"])
			n += 1
		if at == id or n >= MAX_DEPTH:
			folders[id]["parent"] = ""
	var taken := {}
	for id: String in folders:
		var f: Dictionary = folders[id]
		var place := "%s|%s|" % [f["cat"], f["parent"]]
		var name := str(f["name"])
		var n := 2
		while taken.has(place + name.to_lower()):
			name = "%s %d" % [str(f["name"]).left(MAX_NAME - 5), n]
			n += 1
		f["name"] = name
		taken[place + name.to_lower()] = true


## The library leaves its workspace.
func reset(path: String) -> void:
	_gen += 1
	_path = path
	broken = false
	_dirty = false
	_writing = false
	_step = {}
	_depth = 0
	_folders = {}
	_of = {}
	_kept = {}
	_more = {}
	_raw = {}
	_stale()


## Result of read_file(), once the items are known.
func take(data: Dictionary) -> void:
	if str(data.get("path", "")) != _path:
		return
	broken = bool(data.get("broken", false))
	_folders = data.get("folders", {})
	_of = data.get("of", {})
	_kept = data.get("kept", {})
	_more = data.get("more", {})
	_raw = {}
	for id: String in _of:
		(_raw.get_or_add(_of[id], {}) as Dictionary)[id] = true
	_stale()
	if broken:
		_offer_restore()
	else:
		App.clear_notice(NOTICE)
	_emit()


func _stale() -> void:
	_indexed = false
	_eff = {}
	_in = {}
	_kids = {}
	_live = {}
	_live_ok = false


func _offer_restore() -> void:
	var path := _path
	var backup := Store.has_backup(path)
	App.notice(NOTICE, func() -> String: return I18n.t("Your folders in the library could not be read. All items are there; the folders are not saved until you decide."),
		func() -> String: return I18n.t("Restore the last version") if backup else I18n.t("Start without folders"),
		func() -> void:
			if path != _path:
				return
			if FileAccess.file_exists(path) and not Store.read_failed(path):
				Store.copy_file(path, Store._corrupt_name(path))      # readable, but no folders: Store made no copy
			if backup:
				var err := Store.restore_backup(path)
				if err.is_empty():
					take(read_file(path))
				if not broken:
					return
				App.toast(I18n.t(err) if not err.is_empty() else I18n.t("The earlier version cannot be read either."), "error")
			App.clear_notice(NOTICE)
			broken = false              # the damaged file stays as its .corrupt copy
			_save_soon()
			_emit())


func _save_soon() -> void:
	_dirty = true
	_lib.call("_save_later")


## Called by the library's save timer.
func save_pending() -> void:
	if not _dirty or broken or _path.is_empty():
		return
	if _of.size() < _WORKER_FROM:
		flush()
		return
	_dirty = false
	_writing = true
	var snap := _snapshot()             # ids only: quick; the text is made on the worker
	var path := _path
	_lib.call("_spawn", _save_thread.bind(path, snap, _claim(), _gen), true, "Library folders")


## Write now (quitting, leaving the workspace).
func flush() -> void:
	if not (_dirty or _writing) or broken or _path.is_empty():
		return
	_dirty = false
	_writing = false
	_claim()
	_mutex.lock()
	Store.write_json_guarded(_path, _snapshot(), _of.size() < _WORKER_FROM)
	_mutex.unlock()


func _claim() -> int:
	_mutex.lock()
	_seq += 1
	var s := _seq
	_mutex.unlock()
	return s


func _save_thread(path: String, snap: Dictionary, seq: int, gen: int) -> void:
	var bytes := JSON.stringify(snap, "", false).to_utf8_buffer()
	var ok := true
	_mutex.lock()
	if seq == _seq:
		ok = Store.write_guarded(path, bytes, true)
	_mutex.unlock()
	_saved.call_deferred(gen, seq, ok)


func _saved(gen: int, seq: int, ok: bool) -> void:
	if gen != _gen or seq != _seq:
		return
	_writing = false
	if not ok:
		_dirty = true                   # Store tries again by itself and tells the user; once more when quitting


func _snapshot() -> Dictionary:
	var list: Array = []
	for id: String in _folders:
		list.append((_folders[id] as Dictionary).duplicate())
	var items := {}
	for fid: String in _raw:
		if not (_raw[fid] as Dictionary).is_empty():
			items[fid] = (_raw[fid] as Dictionary).keys()
	var out := _more.duplicate(true)
	out.merge({"version": VERSION, "folders": list, "items": items, "kept": _kept.duplicate()}, true)
	return out

# ================================================================ categories

## The folder category of an item (dictionary or id), "" = none.
func cat_of(item: Variant) -> String:
	var it: Dictionary = item if item is Dictionary else _lib.call("get_item", str(item))
	return "" if it.is_empty() else _cat(str(it.get("kind", "")), str(it.get("category", "")), Library.is_map_picture(it))


static func _cat(kind: String, category: String, map_picture: bool) -> String:
	if map_picture:
		return "map_image"
	if kind == "image":
		if category in ["texture", "terrain", "path", "pattern", "roof"]:
			return "surface"
		return category if category in ["token", "effect"] else "image"
	return kind if CATS.has(kind) else ""


## Filter (Library.query) of all items of a category.
static func filter_of(cat: String) -> Dictionary:
	match cat:
		"map_image": return {"map_picture": true}
		"image": return {"kind": "image", "category": ["object", "portal", "wall", "light_texture", "portrait", "other", ""], "map_picture": false}
		"surface": return {"kind": "image", "category": ["texture", "terrain", "path", "pattern", "roof"], "map_picture": false}
		"token", "effect": return {"kind": "image", "category": cat, "map_picture": false}
	return {"kind": cat}


## The categories the items of a filter can have (for a browser that shows only terrain, only tokens …), in the order of CATS.
func cats_of_filter(filter: Dictionary) -> PackedStringArray:
	var found := {}
	var subs: Array = filter["any"] if filter.get("any") is Array and not (filter["any"] as Array).is_empty() else [{}]
	for sub: Variant in subs:
		var f := filter.duplicate()
		f.erase("any")
		if sub is Dictionary:
			f.merge(sub, true)
		for facet: String in _lib.call("_facets_for", f):
			var p := facet.split("\n")
			found[_cat(p[0], p[1], p[2] == "1")] = true
	var out := PackedStringArray()
	for c: String in CATS:
		if found.has(c):
			out.append(c)
	return out

# ================================================================ reading

func has_folder(fid: String) -> bool:
	return _folders.has(fid)


## Copy of {id, cat, parent, name, icon, color}, {} = unknown.
func get_folder(fid: String) -> Dictionary:
	return (_folders.get(fid, {}) as Dictionary).duplicate()


## Folder of an item, "" = none.
func folder_of(item_id: String) -> String:
	if not _indexed:
		_ensure()
	return _eff.get(item_id, "")


## Names from the top down to the folder.
func path_of(fid: String) -> PackedStringArray:
	var out := PackedStringArray()
	while _folders.has(fid) and out.size() <= MAX_DEPTH:
		out.append(str(_folders[fid]["name"]))
		fid = str(_folders[fid]["parent"])
	out.reverse()
	return out


## "Stone / Walls"
func path_text(fid: String) -> String:
	return " / ".join(path_of(fid))


## Sub-folders of a folder ("" = the top of the category), by name.
func children(cat: String, parent: String = "") -> Array:
	if _kids.is_empty():
		for id: String in _folders:
			var f: Dictionary = _folders[id]
			(_kids.get_or_add("%s|%s" % [f["cat"], f["parent"]], []) as Array).append(id)
		for k: String in _kids:
			(_kids[k] as Array).sort_custom(func(a: String, b: String) -> bool:
				return str(_folders[a]["name"]).naturalnocasecmp_to(str(_folders[b]["name"])) < 0)
	return (_kids.get("%s|%s" % [cat, parent], []) as Array).duplicate()


## The folder and everything below it.
func branch(fid: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not _folders.has(fid):
		return out
	out.append(fid)
	var i := 0
	while i < out.size():
		for k: String in children(str(_folders[fid]["cat"]), out[i]):
			out.append(k)
		i += 1
	return out


## Item ids in a folder, unsorted (sorted and filtered: Library.query_ids({"folder": fid, …})).
func items_in(fid: String, deep: bool = true) -> PackedStringArray:
	_ensure()
	var out := PackedStringArray()
	for f in branch(fid) if deep else PackedStringArray([fid]):
		out.append_array(PackedStringArray((_in.get(f, {}) as Dictionary).keys()))
	return out


## All folders of a category, each followed by its sub-folders: [{id, cat, parent, name, icon, color, depth, count (directly
## inside), total (with sub-folders)}]. filter: count only these items (same keys as Library.query; "folder" is ignored).
func tree(cat: String, filter: Dictionary = {}) -> Array:
	var n := counts(cat, filter)
	var out: Array = []
	_walk(cat, "", 0, n, out)
	return out


func _walk(cat: String, parent: String, depth: int, n: Dictionary, out: Array) -> int:
	var sum := 0
	for id: String in children(cat, parent):
		var e := (_folders[id] as Dictionary).duplicate()
		e["depth"] = depth
		e["count"] = int(n.get(id, 0))
		out.append(e)
		e["total"] = int(e["count"]) + _walk(cat, id, depth + 1, n, out)
		sum += int(e["total"])
	return sum


## folder id -> number of items directly inside, "" -> items of the category in no folder, NONE is not used.
func counts(cat: String, filter: Dictionary = {}) -> Dictionary:
	_ensure()
	var f := filter.duplicate()
	for k: String in ["folder", "folder_only", "limit", "sort"]:
		f.erase(k)
	var out := {}
	if f.is_empty():
		var sum := 0
		for id: String in _folders:
			if _folders[id]["cat"] == cat:
				out[id] = (_in.get(id, {}) as Dictionary).size()
				sum += int(out[id])
		out[""] = int(_lib.call("count", filter_of(cat))) - sum
		return out
	var base := filter_of(cat)
	base.merge(f, true)
	var key := "folders " + var_to_str(base)
	var cache: Dictionary = _lib.get("_query_cache")       # dropped by the library and by _touched() on every change
	if cache.has(key):
		return (cache[key] as Dictionary).duplicate()
	for id: String in _lib.call("query_ids", base):
		var fid: String = _eff.get(id, "")
		out[fid] = int(out.get(fid, 0)) + 1
	_lib.call("_cache_result", key, out)
	return out.duplicate()


## Folder with this path of names (ignoring case), "" = there is none.
func find(cat: String, path: Array) -> String:
	var at := ""
	for name: Variant in path:
		at = _child_named(cat, at, str(name))
		if at.is_empty():
			return ""
	return at


func _child_named(cat: String, parent: String, name: String, but: String = "") -> String:
	var low := name.to_lower()
	for id: String in children(cat, parent):
		if id != but and str(_folders[id]["name"]).to_lower() == low:
			return id
	return ""


## For the library's queries. filter.folder = folder id or Array of them, with everything below (filter.folder_only = true:
## without); NONE = items in no folder. -> {folder id: true}, "" stands for no folder.
func wanted(filter: Dictionary) -> Dictionary:
	_ensure()
	var out := {}
	var v: Variant = filter.get("folder")
	for f: Variant in v if v is Array or v is PackedStringArray else [v]:
		if str(f) == NONE:
			out[""] = true
		elif filter.get("folder_only", false) == true:
			out[str(f)] = true
		else:
			for b in branch(str(f)):
				out[b] = true
	return out


## Number of items in these folders (a set of wanted()); all items when "" is one of them.
func size_of(set: Dictionary) -> int:
	if set.has(""):
		return int(_lib.call("item_count"))
	var n := 0
	for f: String in set:
		n += (_in.get(f, {}) as Dictionary).size()
	return n


## The items of these folders as {item id: true}.
func set_of(set: Dictionary) -> Dictionary:
	if set.size() == 1:
		return _in.get(set.keys()[0], {})
	var out := {}
	for f: String in set:
		out.merge(_in.get(f, {}))
	return out

# ================================================================ names

## A folder name as it is stored, "" = not usable.
static func clean_name(name: String) -> String:
	var s := ""
	for ch in name:
		s += " " if ch.unicode_at(0) < 32 or ch.unicode_at(0) == 127 else ch
	s = s.strip_edges()
	return "" if s.contains("/") or s.contains("\\") else s.left(MAX_NAME).strip_edges()


## Why `name` cannot be a folder below `parent` (translated, for the name dialog), "" = it can. but: the folder being renamed.
func check_name(cat: String, parent: String, name: String, but: String = "") -> String:
	if name.strip_edges().is_empty():
		return I18n.t("Enter a name.")
	if name.contains("/") or name.contains("\\"):
		return I18n.t("A folder name cannot contain “/”.")
	var clean_n := clean_name(name)
	if clean_n.is_empty():
		return I18n.t("This name cannot be used for a folder.")
	if not _child_named(cat, parent, clean_n, but).is_empty():
		return I18n.t("A folder with this name already exists here.")
	return ""

# ================================================================ operations

## New folder; ids: items that move into it at once ("new folder from selection"). step.id = the new folder.
func create(cat: String, name: String, parent: String = "", look: Dictionary = {}, ids: Array = []) -> Dictionary:
	if not _may():
		return {}
	if not CATS.has(cat) or (not parent.is_empty() and str(get_folder(parent).get("cat", "")) != cat):
		return _no(I18n.t("The folder is gone."))
	var err := check_name(cat, parent, name)
	if err.is_empty() and path_of(parent).size() >= MAX_DEPTH:
		err = I18n.t("Folders cannot be nested deeper than %d levels.") % MAX_DEPTH
	if err.is_empty() and _folders.size() >= MAX_FOLDERS:
		err = I18n.t("There are too many folders.")
	if not err.is_empty():
		return _no(err)
	_begin()
	var fid := _new_folder(cat, parent, clean_name(name), look)
	_step["id"] = fid
	_assign(ids, fid)
	return _end()


func rename(fid: String, name: String) -> Dictionary:
	if not _may_folder(fid):
		return {}
	var f := get_folder(fid)
	var err := check_name(str(f["cat"]), str(f["parent"]), name, fid)
	if not err.is_empty():
		return _no(err)
	f["name"] = clean_name(name)
	return _change(fid, f)


## Symbol and colour ("" = standard).
func set_look(fid: String, icon: String, color: String) -> Dictionary:
	if not _may_folder(fid):
		return {}
	var f := get_folder(fid)
	f["icon"] = WikiLook.clean_icon(icon)
	f["color"] = WikiLook.clean_color(color)
	return _change(fid, f)


## Why a folder cannot go below `parent` ("" = the top), "" = it can (also for the drag preview).
func check_move(fid: String, parent: String) -> String:
	if not _folders.has(fid) or (not parent.is_empty() and not _folders.has(parent)):
		return I18n.t("The folder is gone.")
	var f: Dictionary = _folders[fid]
	if parent == str(f["parent"]):
		return I18n.t("The folder is already there.")
	if not parent.is_empty() and _folders[parent]["cat"] != f["cat"]:
		return I18n.t("This folder belongs to another category.")
	var below := branch(fid)
	if below.has(parent):
		return I18n.t("A folder cannot be moved into itself.")
	if not _child_named(str(f["cat"]), parent, str(f["name"])).is_empty():
		return I18n.t("A folder with this name already exists here.")
	var top := path_of(fid).size()
	var deepest := top
	for b in below:
		deepest = maxi(deepest, path_of(b).size())
	if path_of(parent).size() + deepest - top + 1 > MAX_DEPTH:
		return I18n.t("Folders cannot be nested deeper than %d levels.") % MAX_DEPTH
	return ""


func move_folder(fid: String, parent: String) -> Dictionary:
	if not _may_folder(fid):
		return {}
	var err := check_move(fid, parent)
	if not err.is_empty():
		return _no(err)
	var f := get_folder(fid)
	f["parent"] = parent
	return _change(fid, f)


func _change(fid: String, f: Dictionary) -> Dictionary:
	_begin()
	_put_folder(fid, f)
	_step["id"] = fid
	return _end()


## Remove a folder: its items and sub-folders move up one level (a sub-folder whose name is taken there joins that folder).
## No item is ever deleted. step.moved = the items that moved.
func delete(fid: String) -> Dictionary:
	if not _may_folder(fid):
		return {}
	_begin()
	_step["id"] = str(_folders[fid]["parent"])
	_dissolve(fid, str(_folders[fid]["parent"]))
	return _end()


## Move items into a folder ("" = out of every folder). Items of another category are left alone (step.skipped).
func assign(ids: Array, fid: String) -> Dictionary:
	if not _may(fid):
		return {}
	_begin()
	_step["id"] = fid
	_assign(ids, fid)
	var step := _step
	var out := _end()
	if out.is_empty() and int(step["skipped"]) > 0:
		last_error = I18n.t("These items belong to another category.")
	return out


## Take a step back. -> the step that does it again ({} = nothing to do, or the step is from another workspace). Items deleted
## meanwhile stay deleted; what lies in a folder that disappears moves up.
func undo(step: Dictionary) -> Dictionary:
	if not _may() or int(step.get("gen", -1)) != _gen:
		return {}
	_begin()
	_step["id"] = str(step.get("id", ""))
	var gone: Array = []
	var back: Dictionary = step["folders"]
	for id: String in back:
		if back[id] == null:
			gone.append(id)
		else:
			_put_folder(id, (back[id] as Dictionary).duplicate())
	var items: Dictionary = step["items"]
	for id: String in items:
		if _lib.call("has_item", id):
			_put_item(id, items[id] if _folders.has(items[id]) else "")
	for key: String in step["kept"]:
		_put_kept(key, step["kept"][key] if _folders.has(step["kept"][key]) else "")
	for id: String in gone:
		if _folders.has(id):
			_dissolve(id, str(_folders[id]["parent"]))
	# the tree may have changed since: missing parents, circles, taken names
	var fixed := _folders.duplicate(true)
	_repair(fixed)
	for id: String in fixed:
		_put_folder(id, fixed[id])
	return _end()

# ================================================================ suggestion

## What LibFolderSuggest may know about items. ids empty = all of the category; sorted = also items that lie in a folder.
func records(cat: String, ids: Array = [], sorted: bool = false) -> Array:
	var out: Array = []
	for id: Variant in ids if not ids.is_empty() else Array(_lib.call("query_ids", filter_of(cat))):
		var it: Dictionary = _lib.call("get_item", str(id))
		if it.is_empty() or cat_of(it) != cat or (not sorted and not folder_of(str(id)).is_empty()):
			continue
		var meta: Dictionary = it["meta"]
		var file := str(meta.get("dd_path", it["file"]))
		out.append({"id": str(id), "name": str(it["name"]), "category": str(it["category"]), "tags": (it["tags"] as Array).duplicate(),
			"file": file.trim_prefix("files/"), "type": str(meta.get("type", "")) if str(it["kind"]) == "creature" else "", "collection": str(it["collection"])})
	return out


## Folders the app would make for the items that lie in none – changes nothing. -> {cat, groups: [{key, name (in the app's
## language), icon, color, folder (id of a folder that is there and fits, "" = a new one), ids, on}], rest: [ids]}. on = false:
## a new folder for a single entry, only shown as a possibility (the basic materials are on when the whole category is asked for).
## The dialog edits the groups (name, on, ids; merge = move the ids) and hands them to apply_suggestion().
func suggest(cat: String, ids: Array = [], sorted: bool = false) -> Dictionary:
	return _named(LibFolderSuggest.suggest(cat, records(cat, ids, sorted), _tops(cat), _group_names(cat), ids.is_empty()))


## The same on a worker (await): thousands of items.
func suggest_async(cat: String, ids: Array = [], sorted: bool = false) -> Dictionary:
	var recs := records(cat, ids, sorted)
	var tops := _tops(cat)
	var names := _group_names(cat)
	var out: Dictionary = await Store.run_async(func() -> Dictionary: return LibFolderSuggest.suggest(cat, recs, tops, names, ids.is_empty()), "Library folder suggestion")
	return _named(out)


## For the quiet offer after an import: {category: suggestion} of new items (import result item_ids) that fit somewhere. The offer
## counts the groups that are on – the same ones the dialog has ticked.
func suggest_new(ids: Array) -> Dictionary:
	var by := {}
	for id: Variant in ids:
		var c := cat_of(str(id))
		if not c.is_empty():
			(by.get_or_add(c, []) as Array).append(id)
	var out := {}
	for c: String in by:
		var s := suggest(c, by[c])
		if not (s["groups"] as Array).is_empty():
			out[c] = s
	return out


func _tops(cat: String) -> Array:
	return children(cat).map(func(id: String) -> Dictionary: return {"id": id, "name": str(_folders[id]["name"])})


static func _group_names(cat: String) -> Dictionary:
	var out := {}
	for g: Array in LibFolderSuggest.groups_of(cat):
		out[g[1]] = I18n.t(str(g[1]))
	return out


func _named(s: Dictionary) -> Dictionary:
	for g: Dictionary in s["groups"]:
		var there := get_folder(str(g["folder"]))
		g["name"] = I18n.t(str(g["name"])) if there.is_empty() else str(there["name"])
	return s


## Carry out a (changed) suggestion as ONE step: groups with on = false or without items are left out, a group goes into its
## `folder`, else into the folder at the top that has its name, else into a new one. step.made = number of new folders.
func apply_suggestion(cat: String, groups: Array) -> Dictionary:
	if not _may() or not CATS.has(cat):
		return {}
	_begin()
	for g: Variant in groups:
		if not (g is Dictionary) or g.get("on", true) == false or not (g.get("ids") is Array) or (g["ids"] as Array).is_empty():
			continue
		var fid := str(g.get("folder", ""))
		if not _folders.has(fid) or _folders[fid]["cat"] != cat:
			fid = _ensure_path(cat, [g.get("name", "")], [g])
		if not fid.is_empty():
			_assign(g["ids"], fid)
	return _end()


## Folder of a path of names, made where it is missing ("" = unusable). looks: [{icon, color}] for the new ones. Own step
## unless an operation runs.
func ensure_path(cat: String, names: Array, looks: Array = []) -> String:
	if not _may() or not CATS.has(cat):
		return ""
	_begin()
	var fid := _ensure_path(cat, names, looks)
	_end()
	return fid


func _ensure_path(cat: String, names: Array, looks: Array) -> String:
	if names.is_empty() or names.size() > MAX_DEPTH or names.any(func(n: Variant) -> bool: return clean_name(str(n)).is_empty()):
		return ""
	var at := ""
	for i in names.size():
		var name := clean_name(str(names[i]))
		var next := _child_named(cat, at, name)
		if next.is_empty():
			if _folders.size() >= MAX_FOLDERS:
				return ""
			next = _new_folder(cat, at, name, looks[i] if i < looks.size() and looks[i] is Dictionary else {})
		at = next
	return at

# ================================================================ packages

## {cat, path: [names], looks: [{icon, color}]} of an item's folder for a package, {} = none.
func export_place(item_id: String) -> Dictionary:
	var fid := folder_of(item_id)
	if fid.is_empty():
		return {}
	var looks: Array = []
	var at := fid
	while _folders.has(at):
		looks.push_front({"icon": str(_folders[at]["icon"]), "color": str(_folders[at]["color"])})
		at = str(_folders[at]["parent"])
	return {"cat": str(_folders[fid]["cat"]), "path": Array(path_of(fid)), "looks": looks}


## A NEW item of a package goes into the folder it had there (foreign data: checked). Items that lie somewhere stay.
func import_place(item_id: String, place: Variant) -> void:
	if not (place is Dictionary) or broken or not folder_of(item_id).is_empty():
		return
	var cat := cat_of(item_id)
	if cat.is_empty() or str(place.get("cat", "")) != cat or not (place.get("path") is Array):
		return
	var looks: Variant = place.get("looks", [])
	_begin()
	var fid := _ensure_path(cat, place["path"], looks if looks is Array else [])
	if not fid.is_empty():
		_assign([item_id], fid)
	_end()

# ================================================================ hooks of the library

## The item is new, changed or gone from the index.
func sync(id: String) -> void:
	if not _indexed:
		return
	var fid: String = _of.get(id, "")
	if not fid.is_empty() and (not _lib.call("has_item", id) or cat_of(id) != str(_folders[fid]["cat"])):
		fid = ""
	var was: String = _eff.get(id, "")
	if was == fid:
		return
	if not was.is_empty():
		(_in[was] as Dictionary).erase(id)
		_eff.erase(id)
	if not fid.is_empty():
		_eff[id] = fid
		(_in.get_or_add(fid, {}) as Dictionary)[id] = true
	_touched()


## Items are being deleted (before or after they left the index).
func forget(ids: Array) -> void:
	if broken:
		return
	var any := false
	for id: Variant in ids:
		var fid: String = _of.get(str(id), "")
		if fid.is_empty():
			continue
		any = true
		_of.erase(str(id))
		(_raw[fid] as Dictionary).erase(str(id))
		if _eff.has(str(id)):
			(_in[_eff[str(id)]] as Dictionary).erase(str(id))
			_eff.erase(str(id))
	if any:
		_save_soon()
		_touched()


## A whole collection is about to go (its items are still known): their folders are kept for the day it is imported again.
func forget_collection(items: Array, keep: bool = true) -> void:
	if broken:
		return
	var ids: Array = []
	for it: Dictionary in items:
		var id := str(it["id"])
		ids.append(id)
		if keep and _of.has(id):
			for key in _keys_of(it):
				_kept.erase(key)        # the newest last
				_kept[key] = _of[id]
	if _kept.size() > MAX_KEPT:
		for key: String in _kept.keys().slice(0, _kept.size() - MAX_KEPT):
			_kept.erase(key)
	forget(ids)


## A copy lies in the folder of the original.
func duplicated(from: String, to: String) -> void:
	place_new(to, folder_of(from))


## Put a new item (just made, just imported) into a folder; no step, nothing when it does not belong there. -> done?
func place_new(id: String, fid: String) -> bool:
	if broken or not _folders.has(fid) or cat_of(id) != str(_folders[fid]["cat"]):
		return false
	_put_item(id, fid)
	_save_soon()
	_touched()
	return true


## New items of an import. fid: folder chosen for the import (opts.folder); else a pack that was sorted before finds its places.
func imported(items: Array, fid: String = "") -> void:
	if broken:
		return
	for it: Dictionary in items:
		var id := str(it["id"])
		if _of.has(id):
			continue
		if not fid.is_empty() and place_new(id, fid):
			continue
		if _folders.is_empty():
			return
		var keys := _keys_of(it)
		var to := ""
		for key in keys:
			to = str(_kept.get(key, ""))
			if to.is_empty() and not key.begins_with("h:"):
				_ensure_live()
				to = folder_of(str(_live.get(key, "")))
			if not to.is_empty():
				break
		if not to.is_empty() and place_new(id, to):
			for key in keys:
				_kept.erase(key)


## Files dropped onto a folder that were in the library already: the ones in no folder go in.
func imported_known(ids: Array, fid: String) -> void:
	for id: Variant in ids:
		if _lib.call("has_item", str(id)) and folder_of(str(id)).is_empty():
			place_new(str(id), fid)


## By what an item of a deleted / updated pack is recognised: content, and its place in the pack.
static func _keys_of(it: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var meta: Dictionary = it["meta"] if it.get("meta") is Dictionary else {}
	var src: Dictionary = it["source"] if it.get("source") is Dictionary else {}
	if not str(meta.get("hash", "")).is_empty():
		out.append("h:" + str(meta["hash"]).left(32))
	if not str(src.get("pack_id", "")).is_empty() and not str(meta.get("dd_path", "")).is_empty():
		out.append("d:%s|%s" % [src["pack_id"], meta["dd_path"]])
	elif not str(src.get("page_url", "")).is_empty() and not str(it.get("file", "")).is_empty():
		out.append("u:%s|%s" % [src["page_url"], it["file"]])
	return out


func _ensure_live() -> void:
	if _live_ok:
		return
	_live_ok = true
	for id: String in _of:
		_note_live(id)


func _note_live(id: String) -> void:
	var it: Dictionary = _lib.call("get_item", id)
	if not it.is_empty():
		for key in _keys_of(it):
			if not key.begins_with("h:"):
				_live[key] = id

# ================================================================ inside

func _ensure() -> void:
	if _indexed or not bool(_lib.call("is_loaded")):
		return
	_indexed = true
	_eff = {}
	_in = {}
	for id: String in _of:
		var it: Dictionary = _lib.call("get_item", id)
		var fid: String = _of[id]
		if not it.is_empty() and cat_of(it) == str(_folders[fid]["cat"]):
			_eff[id] = fid
			(_in.get_or_add(fid, {}) as Dictionary)[id] = true


## Can folders be changed now (loaded, not damaged)? The reason is in last_error.
func can_change() -> bool:
	return _may()


## For operations on one folder: "" is none.
func _may_folder(fid: String) -> bool:
	if _may(fid) and fid.is_empty():
		last_error = I18n.t("The folder is gone.")
	return last_error.is_empty()


## May something be changed now? Sets last_error. fid "" = no folder is needed.
func _may(fid: String = "") -> bool:
	last_error = ""
	if not bool(_lib.call("is_loaded")):
		last_error = I18n.t("The library is still loading.")
	elif broken:
		last_error = I18n.t("The folders are read-only until you decide – see the notice at the top.")
	elif not fid.is_empty() and not _folders.has(fid):
		last_error = I18n.t("The folder is gone.")
	else:
		_ensure()
	return last_error.is_empty()


func _no(err: String) -> Dictionary:
	last_error = err
	return {}


func _begin() -> void:
	if _depth == 0:
		_ensure()
		_step = {"gen": _gen, "id": "", "moved": 0, "skipped": 0, "made": 0, "folders": {}, "items": {}, "kept": {}}
	_depth += 1


func _end() -> Dictionary:
	_depth -= 1
	if _depth > 0:
		return {}
	var s := _step
	_step = {}
	for id: String in (s["folders"] as Dictionary).keys():       # changed and changed back
		if s["folders"][id] != null and _folders.has(id) and s["folders"][id] == _folders[id]:
			s["folders"].erase(id)
	for id: String in (s["items"] as Dictionary).keys():
		if s["items"][id] == str(_of.get(id, "")):
			s["items"].erase(id)
	s["moved"] = (s["items"] as Dictionary).size()
	if (s["folders"] as Dictionary).is_empty() and (s["items"] as Dictionary).is_empty():
		return {}
	_save_soon()
	_touched()
	return s


func _touched() -> void:
	(_lib.get("_query_cache") as Dictionary).clear()
	_emit()


func _emit() -> void:
	if not _emit_pending:
		_emit_pending = true
		_emit_now.call_deferred()


func _emit_now() -> void:
	_emit_pending = false
	changed.emit()


func _new_folder(cat: String, parent: String, name: String, look: Dictionary) -> String:
	var fid := Store.new_id()
	_put_folder(fid, {"id": fid, "cat": cat, "parent": parent, "name": name, "icon": WikiLook.clean_icon(look.get("icon", "")),
		"color": WikiLook.clean_color(look.get("color", ""))})
	_step["made"] = int(_step["made"]) + 1
	return fid


## f = null: the folder goes.
func _put_folder(fid: String, f: Variant) -> void:
	if f != null and _folders.get(fid) == f:
		return
	if not (_step["folders"] as Dictionary).has(fid):
		_step["folders"][fid] = _folders.get(fid)
	if f == null:
		_folders.erase(fid)
		_raw.erase(fid)
		_in.erase(fid)
	else:
		_folders[fid] = f
	_kids = {}


func _assign(ids: Array, fid: String) -> void:
	var cat := str(_folders[fid]["cat"]) if not fid.is_empty() else ""
	for v: Variant in ids:
		var id := str(v)
		if not _lib.call("has_item", id) or (not cat.is_empty() and cat_of(id) != cat):
			_step["skipped"] = int(_step["skipped"]) + 1
		else:
			_put_item(id, fid)


## fid "" = out of every folder.
func _put_item(id: String, fid: String) -> void:
	var was: String = _of.get(id, "")
	if was == fid:
		return
	if _depth > 0 and not (_step["items"] as Dictionary).has(id):
		_step["items"][id] = was
	if not was.is_empty():
		(_raw[was] as Dictionary).erase(id)
	if fid.is_empty():
		_of.erase(id)
	else:
		_of[id] = fid
		(_raw.get_or_add(fid, {}) as Dictionary)[id] = true
		if _live_ok:
			_note_live(id)
	# as sync(), without telling anybody yet
	var old: String = _eff.get(id, "")
	if not old.is_empty():
		(_in[old] as Dictionary).erase(id)
		_eff.erase(id)
	if _indexed and not fid.is_empty() and _lib.call("has_item", id) and cat_of(id) == str(_folders[fid]["cat"]):
		_eff[id] = fid
		(_in.get_or_add(fid, {}) as Dictionary)[id] = true


func _put_kept(key: String, fid: String) -> void:
	if not (_step["kept"] as Dictionary).has(key):
		_step["kept"][key] = str(_kept.get(key, ""))
	if fid.is_empty():
		_kept.erase(key)
	else:
		_kept[key] = fid


## Everything of a folder goes to `into` ("" = the top), then the folder goes.
func _dissolve(fid: String, into: String) -> void:
	var cat := str(_folders[fid]["cat"])
	for id: String in (_raw.get(fid, {}) as Dictionary).keys():
		_put_item(id, into)
	for key: String in _kept.keys():
		if _kept[key] == fid:
			_put_kept(key, into)
	for kid: String in children(cat, fid):
		var same := _child_named(cat, into, str(_folders[kid]["name"]), fid)
		if same.is_empty():
			var f := get_folder(kid)
			f["parent"] = into
			_put_folder(kid, f)
		else:
			_dissolve(kid, same)
	_put_folder(fid, null)
