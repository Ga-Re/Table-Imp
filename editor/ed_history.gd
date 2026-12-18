class_name EdHistory
extends RefCounted
## Undo / redo of the map editor: ONE UndoRedo, fed by before/after snapshots.
##
##   hist.begin("Wand zeichnen")
##   hist.touch("wall", id)            # BEFORE adding / changing / removing that item
##   hist.touch_section("grid")        # ... or a whole document key (grid, environment, fog, layers, size, name, walls …)
##   ... mutate the document, call view.update_item() for live feedback ...
##   hist.commit()                     # or hist.rollback() (ESC)
##
## Undo / redo re-apply the snapshots to the document and notify the MapView granularly
## (update_item per touched item; rebuild only for bulk changes).

signal changed                    ## an action was committed, undone or redone
signal applied(kinds: Dictionary) ## after undo / redo: {kind or "section:<key>": true}

const MERGE_MS := 1500
const BULK := 400

var ur := UndoRedo.new()
var doc: Dictionary = {}
var view: MapView
## wave 7 (levels): func(level_id: String) -> void. Undo / redo of a change made on another level first shows
## that level (the editor's switch_level), so the snapshots are applied to the right content.
var level_switcher: Callable

var _open := false
var _name := ""
var _merge := ""
var _entries: Array = []          # [{kind, id, before, bi, after, ai}]
var _touched: Dictionary = {}     # "kind:id" -> entry
var _sections: Dictionary = {}    # key -> {before, after}
var _last_merge := ""
var _last_time := 0
var _last_entries: Array = []
var _last_sections: Dictionary = {}
var _last_version := 0
var _last_level := ""
var _idx: Dictionary = {}          # kind -> {id: index} (validated cache)
var _idx_size: Dictionary = {}
## wave 11 (fiteditor): the owner of a LONG transaction (the "Align map …" session keeps one open for its live preview).
## Before another begin() / add_custom() would commit it half-way, this is called once (the owner finishes its session
## — commit or rollback — and release()s); see hold().
var _held: Callable = Callable()


## UndoRedo is a plain Object (not RefCounted): it is freed with the history, else it (and every queued snapshot)
## would stay alive until exit.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(ur):
		ur.free()


## wave 11 (fiteditor): mark the open transaction as held by a long-running owner (the align session). Another edit
## that starts meanwhile first calls `on_interrupt` (which must close the transaction: commit() or rollback()).
func hold(on_interrupt: Callable) -> void:
	_held = on_interrupt


## wave 11 (fiteditor): the held transaction's owner is done with it (call before its commit() / rollback()).
func release() -> void:
	_held = Callable()


func is_held() -> bool:
	return _open and _held.is_valid()


## Code that would JOIN an open transaction ("own := not is_open()") calls this first: a held one is finished by its
## owner, so an edit never lands inside the alignment session's undo step.
func finish_held() -> void:
	_interrupt()


## A held transaction is finished by its owner before anything else uses the history.
func _interrupt() -> void:
	if not _held.is_valid():
		return
	var f := _held
	_held = Callable()
	if _open:
		f.call()


func reset(p_doc: Dictionary, p_view: MapView) -> void:
	_held = Callable()
	doc = p_doc
	view = p_view
	ur.clear_history()
	_open = false
	_entries = []
	_touched = {}
	_sections = {}
	_last_merge = ""
	changed.emit()


func is_open() -> bool:
	return _open


## Start a transaction. merge_key: consecutive transactions with the same non-empty key within
## MERGE_MS collapse into one undo step (slider drags, typing, nudging).
func begin(name: String, merge_key: String = "") -> void:
	_interrupt()
	if _open:
		commit()
	_open = true
	_name = name
	_merge = merge_key
	_entries = []
	_touched = {}
	_sections = {}
	_idx = {}


func _array(kind: String) -> Array:
	var key: String = MapView.ALL_ARRAYS.get(kind, "")
	if key.is_empty():
		return []
	if not (doc.get(key) is Array):
		doc[key] = []
	return doc[key]


func _index_of(arr: Array, id: String) -> int:
	for i in arr.size():
		if arr[i] is Dictionary and str(arr[i].get("id", "")) == id:
			return i
	return -1


## Index lookup through a per-kind id -> index cache. The cache is validated on every hit, so
## it may go stale when arrays are mutated between calls (then it is rebuilt once).
func _lookup(kind: String, arr: Array, id: String) -> int:
	var cache: Dictionary = _idx.get(kind, {})
	if cache.has(id):
		var i := int(cache[id])
		if i < arr.size() and arr[i] is Dictionary and str(arr[i].get("id", "")) == id:
			return i
	elif _idx.has(kind) and int(_idx_size.get(kind, -1)) == arr.size():
		return -1
	cache = {}
	for i in arr.size():
		if arr[i] is Dictionary:
			cache[str(arr[i].get("id", ""))] = i
	_idx[kind] = cache
	_idx_size[kind] = arr.size()
	return int(cache.get(id, -1))


## Snapshot one item before it is added / changed / removed (idempotent per transaction).
func touch(kind: String, id: String) -> void:
	if not _open:
		begin("Änderung")
	var key := kind + ":" + id
	if _touched.has(key):
		return
	var arr := _array(kind)
	var i := _lookup(kind, arr, id)
	var e := {"kind": kind, "id": id, "before": (arr[i] as Dictionary).duplicate(true) if i >= 0 else null, "bi": i, "after": null, "ai": -1}
	_touched[key] = e
	_entries.append(e)


## Snapshot a whole document key (deep copy) before changing it.
func touch_section(key: String) -> void:
	if not _open:
		begin("Änderung")
	if _sections.has(key):
		return
	var v: Variant = doc.get(key)
	_sections[key] = {"before": v.duplicate(true) if (v is Dictionary or v is Array) else v, "after": null}


## Close the transaction. Returns false if nothing changed (no undo step is created).
## fiteditor-fix: a HELD transaction committed by anyone but its owner (who release()s first) is finished by the owner
## instead ("if is_open(): commit()" callers such as EdLevels.level_edit): the session ends as Done on its own level,
## restores its own lock and writes its stamps inside its one undo step.
func commit() -> bool:
	if _held.is_valid():
		_interrupt()
		return false
	if not _open:
		return false
	_open = false
	_idx = {}
	var entries: Array = []
	for e: Dictionary in _entries:
		var arr := _array(str(e["kind"]))
		var i := _lookup(str(e["kind"]), arr, str(e["id"]))
		e["ai"] = i
		e["after"] = (arr[i] as Dictionary).duplicate(true) if i >= 0 else null
		if e["before"] == null and e["after"] == null:
			continue
		if e["before"] != null and e["after"] != null and e["bi"] == e["ai"] and (e["before"] as Dictionary) == (e["after"] as Dictionary):
			continue
		entries.append(e)
	var sections := {}
	for key: String in _sections:
		var s: Dictionary = _sections[key]
		var v: Variant = doc.get(key)
		s["after"] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		if typeof(s["before"]) != typeof(s["after"]) or s["before"] != s["after"]:
			sections[key] = s
	_entries = []
	_touched = {}
	_sections = {}
	if entries.is_empty() and sections.is_empty():
		return false
	var now := Time.get_ticks_msec()
	if not _merge.is_empty() and _merge == _last_merge and now - _last_time < MERGE_MS and ur.get_version() == _last_version and _last_level == _level() and _merge_into_last(entries, sections):
		_last_time = now
		changed.emit()
		return true
	var lvl := _level()
	ur.create_action(_name)
	ur.add_do_method(_apply_on.bind(lvl, entries, sections, true))
	ur.add_undo_method(_apply_on.bind(lvl, entries, sections, false))
	ur.commit_action(false)
	_last_level = lvl
	_last_merge = _merge
	_last_time = now
	_last_entries = entries
	_last_sections = sections
	_last_version = ur.get_version()
	changed.emit()
	return true


func _merge_into_last(entries: Array, sections: Dictionary) -> bool:
	# Only merge when the new transaction touches a subset of the previous one.
	var by_key := {}
	for e: Dictionary in _last_entries:
		by_key[str(e["kind"]) + ":" + str(e["id"])] = e
	for e: Dictionary in entries:
		if not by_key.has(str(e["kind"]) + ":" + str(e["id"])):
			return false
	for key: String in sections:
		if not _last_sections.has(key):
			return false
	for e: Dictionary in entries:
		var prev: Dictionary = by_key[str(e["kind"]) + ":" + str(e["id"])]
		prev["after"] = e["after"]
		prev["ai"] = e["ai"]
	for key: String in sections:
		_last_sections[key]["after"] = sections[key]["after"]
	return true


## Abort the open transaction and restore the snapshots (ESC during a drag).
## fiteditor-fix: like commit(), a held transaction is never rolled back half-way by another caller — its owner
## finishes it (Done) first; the caller's own (not yet begun) gesture has nothing to roll back.
func rollback() -> void:
	if _held.is_valid():
		_interrupt()
		return
	if not _open:
		return
	_open = false
	_idx = {}
	for e: Dictionary in _entries:
		var arr := _array(str(e["kind"]))
		var i := _lookup(str(e["kind"]), arr, str(e["id"]))
		e["ai"] = i
		e["after"] = arr[i] if i >= 0 else null
	var entries := _entries
	var sections := _sections
	_entries = []
	_touched = {}
	_sections = {}
	_apply(entries, sections, false)


func _apply(entries: Array, sections: Dictionary, forward: bool) -> void:
	var state_key := "after" if forward else "before"
	var index_key := "ai" if forward else "bi"
	var kinds := {}
	_idx = {}
	if entries.size() > 64:
		# bulk: filter each array once instead of searching per entry
		var ids := {}
		for e: Dictionary in entries:
			ids.get_or_add(str(e["kind"]), {})[str(e["id"])] = true
			kinds[str(e["kind"])] = true
		for kind: String in ids:
			var arr := _array(kind)
			var gone: Dictionary = ids[kind]
			var keep: Array = arr.filter(func(it: Variant) -> bool: return not (it is Dictionary and gone.has(str(it.get("id", "")))))
			arr.assign(keep)
	else:
		for e: Dictionary in entries:
			var arr := _array(str(e["kind"]))
			var i := _index_of(arr, str(e["id"]))
			if i >= 0:
				arr.remove_at(i)
			kinds[str(e["kind"])] = true
	var ins: Array = entries.filter(func(e: Dictionary) -> bool: return e[state_key] != null)
	ins.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a[index_key]) < int(b[index_key]))
	for e: Dictionary in ins:
		var arr := _array(str(e["kind"]))
		arr.insert(clampi(int(e[index_key]), 0, arr.size()), (e[state_key] as Dictionary).duplicate(true))
	var bulk := entries.size() > BULK
	for key: String in sections:
		var v: Variant = sections[key][state_key]
		doc[key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		kinds["section:" + key] = true
		if MapView.ALL_ARRAYS.values().has(key):
			bulk = true
	if view != null:
		if bulk:
			view.rebuild()
		else:
			for key: String in sections:
				match key:
					"grid":
						view.update_grid()
					"environment":
						view.update_environment()
					"fog":
						view.update_fog_settings()
					"size":
						view.update_size()
					"layers", "groups", "frames":
						view.update_layer_flags()   # layersedit-fix: falls back to update_layers() on structure changes
					"terrain":
						view.update_terrain()
					"cave":
						view.update_cave()
			for e: Dictionary in entries:
				view.update_item(str(e["kind"]), str(e["id"]))
	applied.emit(kinds)


func can_undo() -> bool:
	return ur.has_undo()


func can_redo() -> bool:
	return ur.has_redo()


func undo_name() -> String:
	return ur.get_current_action_name() if ur.has_undo() else ""


func undo() -> bool:
	_interrupt()
	if _open:
		rollback()
		return true
	if not ur.has_undo():
		return false
	_last_merge = ""
	ur.undo()
	changed.emit()
	return true


func redo() -> bool:
	if _open or not ur.has_redo():
		return false
	_last_merge = ""
	ur.redo()
	changed.emit()
	return true


## Register an already-applied action with custom do / undo callables (fog mask snapshots).
## level_bound (wave 7): undo / redo first show the level the action was made on (false for actions that
## restore whole level structures themselves).
func add_custom(name: String, do_fn: Callable, undo_fn: Callable, level_bound: bool = true) -> void:
	_interrupt()
	if _open:
		commit()
	var lvl := _level() if level_bound else ""
	ur.create_action(name)
	ur.add_do_method(_guarded.bind(lvl, do_fn))
	ur.add_undo_method(_guarded.bind(lvl, undo_fn))
	ur.commit_action(false)
	_last_level = lvl
	_last_merge = ""
	changed.emit()


# ================================================================ levels (wave 7)

func _level() -> String:
	return MapLevels.active_id(doc) if not doc.is_empty() else ""


func _ensure_level(lvl: String) -> void:
	if lvl.is_empty() or doc.is_empty() or lvl == MapLevels.active_id(doc) or not MapLevels.has(doc, lvl):
		return
	if level_switcher.is_valid():
		level_switcher.call(lvl)


func _apply_on(lvl: String, entries: Array, sections: Dictionary, forward: bool) -> void:
	_ensure_level(lvl)
	_apply(entries, sections, forward)


func _guarded(lvl: String, fn: Callable) -> void:
	_ensure_level(lvl)
	if fn.is_valid():
		fn.call()
