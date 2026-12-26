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
## Memory (packages 3–5, editor-3): at most so many undo steps, and roughly so many bytes of snapshots; the oldest whole
## steps are dropped first. The newest MIN_STEPS always stay.
const MAX_STEPS := 200
const MAX_BYTES := 128 * 1024 * 1024
const MIN_STEPS := 5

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
var _sizes: Array[int] = []        # estimated bytes of every action of `ur`, oldest first
var _version0 := 0                 # version before the action being created
var _last_value: Dictionary = {}   # the {before, after} of the last add_value() step (merging)
## wave 11 (fiteditor): the owner of a LONG transaction (the "Align map …" session keeps one open for its live preview).
## Before another begin() / add_custom() would commit it half-way, this is called once (the owner finishes its session
## — commit or rollback — and release()s); see hold().
var _held: Callable = Callable()


func _init() -> void:
	ur.max_steps = MAX_STEPS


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
	_sizes.clear()
	_open = false
	_idx = {}
	_entries = []
	_touched = {}
	_sections = {}
	_last_merge = ""
	_last_entries = []
	_last_sections = {}
	_last_value = {}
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
	_create_action(_name)
	ur.add_do_method(_apply_on.bind(weakref(self), lvl, entries, sections, true))
	ur.add_undo_method(_apply_on.bind(weakref(self), lvl, entries, sections, false))
	_commit_action(weigh(entries) + weigh(sections))
	_last_level = lvl
	_last_value = {}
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
			var by_kind := {}
			for e: Dictionary in entries:
				(by_kind.get_or_add(str(e["kind"]), []) as Array).append(str(e["id"]))
			for kind: String in by_kind:
				view.update_items(kind, by_kind[kind])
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
## restore whole level structures themselves). bytes: rough size of what the callables keep (memory limit).
func add_custom(name: String, do_fn: Callable, undo_fn: Callable, level_bound: bool = true, bytes: int = 0) -> void:
	_interrupt()
	if _open:
		commit()
	var lvl := _level() if level_bound else ""
	_create_action(name)
	ur.add_do_method(_guarded.bind(weakref(self), lvl, do_fn))
	ur.add_undo_method(_guarded.bind(weakref(self), lvl, undo_fn))
	_commit_action(bytes)
	_last_level = lvl
	_last_merge = ""
	_last_entries = []
	_last_sections = {}
	_last_value = {}
	changed.emit()


## Register an already-applied change of ONE value: apply_fn(value) sets it. Changes with the same non-empty merge_key
## within MERGE_MS (nothing else in between, same level) become one step from the first `before` to the last `after`.
func add_value(name: String, apply_fn: Callable, before: Variant, after: Variant, merge_key: String = "", bytes: int = 0) -> void:
	_interrupt()
	if _open:
		commit()
	var now := Time.get_ticks_msec()
	if not merge_key.is_empty() and not _last_value.is_empty() and _last_merge == merge_key and _last_value["after"] == before and now - _last_time < MERGE_MS \
			and ur.get_version() == _last_version and _last_level == _level():
		_last_value["after"] = after
		_last_time = now
		changed.emit()
		return
	var step := {"before": before, "after": after}
	add_custom(name, func() -> void: apply_fn.call(step["after"]), func() -> void: apply_fn.call(step["before"]), true, bytes)
	_last_value = step
	_last_merge = merge_key
	_last_time = now
	_last_version = ur.get_version()


## A change that belongs to the step just made: it joins the last action when that one was made after version v0 (and is
## named `name`), else it becomes a step of its own.
func join_custom(name: String, v0: int, do_fn: Callable, undo_fn: Callable, level_bound: bool = true, bytes: int = 0) -> void:
	if _open or ur.get_version() == v0 or ur.get_current_action_name() != name:
		add_custom(name, do_fn, undo_fn, level_bound, bytes)
		return
	_create_action(name, UndoRedo.MERGE_ALL)
	ur.add_do_method(do_fn)
	ur.add_undo_method(undo_fn)
	_commit_action(bytes)
	_last_merge = ""
	_last_value = {}


# ================================================================ memory limit

## create_action() with the list of sizes in step (it drops the redo steps; actions made past this class count 0).
func _create_action(name: String, mode: UndoRedo.MergeMode = UndoRedo.MERGE_DISABLE) -> void:
	_sizes.resize(ur.get_current_action() + 1)
	_version0 = ur.get_version()
	ur.create_action(name, mode)


## Finish the action being created. The oldest actions beyond MAX_BYTES are dropped with it: Godot drops from the front
## while there are more than max_steps, so max_steps is lowered for this one commit.
func _commit_action(bytes: int) -> void:
	_sizes.append(bytes)
	var keep := 0
	var sum := 0
	for i in range(_sizes.size() - 1, -1, -1):
		sum += _sizes[i]
		if sum > MAX_BYTES and keep >= MIN_STEPS:
			break
		keep += 1
	ur.max_steps = clampi(keep, 1, MAX_STEPS)
	ur.commit_action(false)
	ur.max_steps = MAX_STEPS
	if ur.get_version() == _version0 and _sizes.size() > 1:   # merged into the last action
		_sizes.pop_back()
		_sizes[-1] += bytes
	_sizes = _sizes.slice(maxi(0, _sizes.size() - ur.get_history_count()))


## Estimated bytes of all snapshots the history keeps.
func used_bytes() -> int:
	var n := 0
	for b in _sizes:
		n += b
	return n


## Rough size in memory of a document part. Long arrays are estimated from some of their entries, so it stays cheap for
## whole maps; texts are shared with the document and not counted.
static func weigh(v: Variant) -> int:
	match typeof(v):
		TYPE_DICTIONARY:
			var n := 200
			for k: Variant in v:
				n += 80 + weigh(v[k])
			return n
		TYPE_ARRAY:
			var a: Array = v
			var n2 := 80 + a.size() * 24
			if a.size() <= 16:
				for x: Variant in a:
					n2 += weigh(x)
				return n2
			var s := 0
			for i in 16:
				s += weigh(a[i * a.size() / 16])
			return n2 + s * a.size() / 16
		TYPE_PACKED_BYTE_ARRAY:
			return (v as PackedByteArray).size()
		TYPE_PACKED_VECTOR2_ARRAY:
			return (v as PackedVector2Array).size() * 8
	return 0


# ================================================================ levels (wave 7)

func _level() -> String:
	return MapLevels.active_id(doc) if not doc.is_empty() else ""


func _ensure_level(lvl: String) -> void:
	if lvl.is_empty() or doc.is_empty() or lvl == MapLevels.active_id(doc) or not MapLevels.has(doc, lvl):
		return
	if level_switcher.is_valid():
		level_switcher.call(lvl)


## UndoRedo retains the target of an action. A bound method on the history itself would keep
## the history and its entire document alive past the last editor that owns it.
static func _apply_on(owner: WeakRef, lvl: String, entries: Array, sections: Dictionary, forward: bool) -> void:
	var history: EdHistory = owner.get_ref()
	if history != null:
		history._ensure_level(lvl)
		history._apply(entries, sections, forward)


static func _guarded(owner: WeakRef, lvl: String, fn: Callable) -> void:
	var history: EdHistory = owner.get_ref()
	if history == null:
		return
	history._ensure_level(lvl)
	if fn.is_valid():
		fn.call()
