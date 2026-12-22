class_name AssetSession
extends RefCounted
## Editing session of ONE composite document: the working copy, selection, clipboard and
## full undo/redo (snapshot based on Godot's UndoRedo). No nodes — the widgets of the asset
## editor listen to the signals and call the edit methods.
##
##   var s := AssetSession.new()
##   s.load(doc)                                   # deep copy, sanitized
##   var c := s.add_component("light")             # every edit is one undo step
##   s.set_prop(c.id, "light.bright", 6.0, "Bright radius")   # rapid repeats merge into one step
##   s.undo(); s.redo()
##
## The working dictionary `doc` keeps its identity for the whole session (undo restores its
## CONTENT), so renderers may hold on to it.

## The document changed. structural = components were added / removed / reordered or anything
## else that needs a full rebuild; otherwise `ids` lists the components whose values changed
## (empty = asset level values such as name / size).
signal changed(structural: bool, ids: PackedStringArray)
signal selection_changed
signal dirty_changed(dirty: bool)
signal history_changed

const MERGE_MS := 750

static var clipboard: Array = []

var doc: Dictionary = Model.composite()
var selection: PackedStringArray = PackedStringArray()
var dirty := false

var _ur := UndoRedo.new()
var _saved: Dictionary = {}
var _drag_before: Dictionary = {}
var _dragging := false
var _last_key := ""
var _last_tick := 0
var _paste_count := 0
var _serial := 0
var _action_name := ""


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _ur != null:
		_ur.free()



func _init() -> void:
	_ur.max_steps = EdHistory.MAX_STEPS


## The editor is done with this session: the undo steps hold the session itself, without this it would never be freed.
func close() -> void:
	_ur.clear_history(false)

# ================================================================ loading

## Start editing a copy of `source` (history and selection are reset).
func load(source: Dictionary) -> void:
	_ur.clear_history(false)
	doc.clear()
	doc.merge(AssetDoc.sanitize(source.duplicate(true)))
	selection = PackedStringArray()
	_saved = doc.duplicate(true)
	_last_key = ""
	_set_dirty(false)
	changed.emit(true, PackedStringArray())
	selection_changed.emit()
	history_changed.emit()


## Deep copy for saving.
func snapshot() -> Dictionary:
	return doc.duplicate(true)


func mark_saved() -> void:
	_saved = doc.duplicate(true)
	_last_key = ""          # the next edit starts a new undo step
	_set_dirty(false)


func _set_dirty(on: bool) -> void:
	if dirty != on:
		dirty = on
		dirty_changed.emit(on)

# ================================================================ queries

func components() -> Array:
	return AssetDoc.components(doc)


func find(id: String) -> Dictionary:
	return AssetDoc.find(doc, id)


func index_of(id: String) -> int:
	return AssetDoc.index_of(doc, id)


func selected() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in components():
		if selection.has(str(c["id"])):
			out.append(c)
	return out


## The single selected component ({} if none or several).
func primary() -> Dictionary:
	return find(selection[0]) if selection.size() == 1 else {}


func is_locked(id: String) -> bool:
	return bool(find(id).get("locked", false))

# ================================================================ selection

func select(ids: Array, additive: bool = false) -> void:
	var next := PackedStringArray(selection) if additive else PackedStringArray()
	for id: Variant in ids:
		var s := str(id)
		if index_of(s) < 0:
			continue
		if additive and next.has(s):
			next.remove_at(next.find(s))
		elif not next.has(s):
			next.append(s)
	_set_selection(next)


func select_all() -> void:
	var next := PackedStringArray()
	for c: Dictionary in components():
		if not bool(c.get("locked", false)):
			next.append(str(c["id"]))
	_set_selection(next)


func clear_selection() -> void:
	_set_selection(PackedStringArray())


func _set_selection(next: PackedStringArray) -> void:
	if next != selection:
		selection = next
		selection_changed.emit()


func _prune_selection() -> void:
	var next := PackedStringArray()
	for id in selection:
		if index_of(id) >= 0:
			next.append(id)
	_set_selection(next)

# ================================================================ undo core

## Run `mutator` (a Callable that edits `doc`) as one undo step. `key` identifies continuous
## edits (slider drags, typing): steps with the same key within MERGE_MS merge into one.
func edit(label: String, mutator: Callable, structural: bool = true, ids: PackedStringArray = PackedStringArray(), key: String = "") -> void:
	var before := doc.duplicate(true)
	mutator.call()
	if structural:
		AssetDoc.renumber(doc)
	_commit(label, before, structural, ids, key)


func _commit(label: String, before: Dictionary, structural: bool, ids: PackedStringArray, key: String = "") -> void:
	var after := doc.duplicate(true)
	if before == after:
		return
	var now := Time.get_ticks_msec()
	var merge := not key.is_empty() and key == _last_key and now - _last_tick < MERGE_MS and _ur.has_undo()
	_last_key = key
	_last_tick = now
	if not merge:
		# Godot merges consecutive actions with the same name (MERGE_ENDS keeps the first undo
		# state and the last do state); a serial number keeps unrelated steps apart.
		_serial += 1
		_action_name = "%s\t%d" % [label, _serial]
	_ur.create_action(_action_name, UndoRedo.MERGE_ENDS if merge else UndoRedo.MERGE_DISABLE)
	_ur.add_do_method(_restore.bind(after, structural, ids))
	_ur.add_undo_method(_restore.bind(before, structural, ids))
	_ur.commit_action(false)
	_after_change(structural, ids)


func _restore(state: Dictionary, structural: bool, ids: PackedStringArray) -> void:
	doc.clear()
	doc.merge(state.duplicate(true))
	_last_key = ""
	_prune_selection()
	# a restore may bring back / remove components: always treat as structural unless the
	# step was a pure value edit
	_after_change(structural, ids)


func _after_change(structural: bool, ids: PackedStringArray) -> void:
	# (UndoRedo.get_version() drifts when actions merge, so compare the content instead:
	# undoing back to the saved state is clean again)
	_set_dirty(doc != _saved)
	changed.emit(structural, ids)
	history_changed.emit()


func can_undo() -> bool:
	return _ur.has_undo()


func can_redo() -> bool:
	return _ur.has_redo()


func undo_label() -> String:
	return _ur.get_current_action_name().get_slice("\t", 0) if _ur.has_undo() else ""


func undo() -> bool:
	_end_drag_silently()
	return _ur.undo()


func redo() -> bool:
	_end_drag_silently()
	return _ur.redo()

# ---- interactive drags: mutate `doc` freely between begin_drag() and end_drag()

func begin_drag() -> void:
	_drag_before = doc.duplicate(true)
	_dragging = true


func is_dragging() -> bool:
	return _dragging


## Notify listeners during a drag (no undo step yet).
func drag_update(ids: PackedStringArray, structural: bool = false) -> void:
	changed.emit(structural, ids)


func end_drag(label: String, ids: PackedStringArray, structural: bool = false) -> void:
	if not _dragging:
		return
	_dragging = false
	_commit(label, _drag_before, structural, ids)
	_drag_before = {}


func cancel_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	doc.clear()
	doc.merge(_drag_before)
	_drag_before = {}
	changed.emit(true, PackedStringArray())


func _end_drag_silently() -> void:
	if _dragging:
		cancel_drag()

# ================================================================ asset level

func set_name(name: String) -> void:
	name = name.strip_edges()
	if name.is_empty() or name == str(doc.get("name", "")):
		return
	edit(I18n.t("Rename"), func() -> void: doc["name"] = name, false, PackedStringArray(), "asset.name")


func set_size(size: Vector2) -> void:
	size = Vector2(clampf(size.x, 0.25, 40.0), clampf(size.y, 0.25, 40.0))
	if size.is_equal_approx(Store.v2(doc.get("size", [1, 1]), Vector2.ONE)):
		return
	edit(I18n.t("Change footprint"), func() -> void: doc["size"] = Store.arr(size), false, PackedStringArray(), "asset.size")

# ================================================================ components

## Append a new component on top and select it. opts: see AssetDoc.new_component().
func add_component(type: String, opts: Dictionary = {}) -> Dictionary:
	if not AssetDoc.TYPES.has(type):
		return {}
	var c := AssetDoc.new_component(doc, type, opts)
	edit(AssetDoc.add_label(type), func() -> void: (doc["components"] as Array).append(c))
	select([c["id"]])
	return c


func remove_components(ids: Array) -> int:
	var victims: Array = []
	for c: Dictionary in components():
		if ids.has(str(c["id"])):
			victims.append(c)
	if victims.is_empty():
		return 0
	edit(I18n.t("Delete"), func() -> void:
		for v: Dictionary in victims:
			(doc["components"] as Array).erase(v))
	_prune_selection()
	return victims.size()


func remove_selected() -> int:
	return remove_components(Array(selection))


## Duplicate components (inserted directly above their originals); the copies get selected.
func duplicate_components(ids: Array, offset: Vector2 = Vector2(0.5, 0.5)) -> Array[Dictionary]:
	var copies: Array[Dictionary] = []
	var sources: Array = []
	for c: Dictionary in components():
		if ids.has(str(c["id"])):
			sources.append(c)
	if sources.is_empty():
		return copies
	edit(I18n.t("Duplicate"), func() -> void:
		var comps: Array = doc["components"]
		for src: Dictionary in sources:
			var d := AssetDoc.duplicate_component(doc, src, offset)
			d["locked"] = false
			comps.insert(comps.find(src) + 1, d)
			copies.append(d))
	select(copies.map(func(c: Dictionary) -> String: return str(c["id"])))
	return copies


func duplicate_selected() -> Array[Dictionary]:
	return duplicate_components(Array(selection))


## Move a component to list index `to` (0 = bottom / drawn first).
func move_component(id: String, to: int) -> bool:
	var from := index_of(id)
	var comps := components()
	to = clampi(to, 0, comps.size() - 1)
	if from < 0 or from == to:
		return false
	edit(I18n.t("Change order"), func() -> void:
		var c: Dictionary = comps[from]
		comps.remove_at(from)
		comps.insert(to, c))
	return true


## Move several components so that they sit (in their current relative order) at `to`,
## counted in the list WITHOUT the moved ones.
func move_components(ids: Array, to: int) -> bool:
	var comps := components()
	var moving: Array = []
	var rest: Array = []
	for c: Dictionary in comps:
		if ids.has(str(c["id"])):
			moving.append(c)
		else:
			rest.append(c)
	if moving.is_empty():
		return false
	to = clampi(to, 0, rest.size())
	var next: Array = rest.slice(0, to) + moving + rest.slice(to)
	if next == comps:
		return false
	edit(I18n.t("Change order"), func() -> void:
		comps.clear()
		comps.append_array(next))
	return true


## Step selected components one place up (+1, towards the front) or down (-1).
func shift_component(id: String, delta: int) -> bool:
	var i := index_of(id)
	return move_component(id, i + delta) if i >= 0 else false


func rename_component(id: String, name: String) -> void:
	name = name.strip_edges()
	var c := find(id)
	if c.is_empty() or name.is_empty() or name == str(c.get("name", "")):
		return
	edit(I18n.t("Rename"), func() -> void: c["name"] = name, false, PackedStringArray([id]), "name:" + id)


## Set one value of a component by path ("pos", "rotation", "sprite.width", "light.anim.type" …).
## Repeated calls for the same component + path merge into one undo step.
## structural = true forces a rebuild of the preview (asset / type changes).
func set_prop(id: String, path: String, value: Variant, label: String = "", structural: bool = false) -> void:
	if label.is_empty():
		label = I18n.t("Change")
	var c := find(id)
	if c.is_empty() or _same(AssetDoc.value_at(c, path), value):
		return
	var fn := func() -> void:
		AssetDoc.set_value_at(c, path, value.duplicate(true) if (value is Array or value is Dictionary) else value)
	edit(label, fn, structural, PackedStringArray([id]), "%s:%s" % [path, id])


## Set several paths at once as a single undo step: values = {path: value}.
func set_props(id: String, values: Dictionary, label: String = "", structural: bool = false, key: String = "") -> void:
	if label.is_empty():
		label = I18n.t("Change")
	var c := find(id)
	if c.is_empty():
		return
	var fn := func() -> void:
		for p: String in values:
			var v: Variant = values[p]
			AssetDoc.set_value_at(c, p, v.duplicate(true) if (v is Array or v is Dictionary) else v)
	edit(label, fn, structural, PackedStringArray([id]), key)


static func _same(a: Variant, b: Variant) -> bool:
	var na := typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT
	var nb := typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT
	if na and nb:
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


func set_visible(id: String, on: bool) -> void:
	set_prop(id, "visible", on, I18n.t("Show") if on else I18n.t("Hide"))


func set_locked(id: String, on: bool) -> void:
	set_prop(id, "locked", on, I18n.t("Lock") if on else I18n.t("Unlock"))
	if on and selection.has(id):
		select([id], true)


## Put components on a switch ("" = always on). Sound blockers are skipped (always active).
## One undo step; structural, because the runtime groups parts per switch when it builds.
func assign_switch(ids: Array, switch_id: String) -> int:
	if not switch_id.is_empty() and AssetDoc.find_switch(doc, switch_id).is_empty():
		return 0
	var targets: Array = []
	for c: Dictionary in components():
		if ids.has(str(c["id"])) and AssetDoc.SWITCH_TYPES.has(str(c["type"])) and str(c.get("switch", "")) != switch_id:
			targets.append(c)
	if targets.is_empty():
		return 0
	edit(I18n.t("Assign switch"), func() -> void:
		for c: Dictionary in targets:
			c["switch"] = switch_id)
	return targets.size()

# ================================================================ switches (ARCHITECTURE §6f)

## Declare a new switch. With `adopt` = true and no switch declared yet, every light / particles /
## sound part without a switch is put on it — exactly the parts the map's implicit "Light" switch
## covered, so declaring the first switch never changes what "Extinguish" did before.
## `assign` = component ids to put on the new switch as well. Returns the switch dictionary.
func add_switch(label: String = "", assign: Array = [], adopt: bool = true) -> Dictionary:
	var first := AssetDoc.switches(doc).is_empty()
	var sw := AssetDoc.new_switch(doc, label)
	var sid := str(sw["id"])
	edit(I18n.t("Add switch"), func() -> void:
		if not (doc.get("switches") is Array):
			doc["switches"] = []
		(doc["switches"] as Array).append(sw)
		for c: Dictionary in components():
			if not AssetDoc.SWITCH_TYPES.has(str(c["type"])):
				continue
			if assign.has(str(c["id"])):
				c["switch"] = sid
			elif first and adopt and str(c["type"]) in MapComposite.SWITCHABLE_TYPES and str(c.get("switch", "")).is_empty():
				c["switch"] = sid)
	return sw


## Delete a switch; its parts become "always on".
func remove_switch(id: String) -> bool:
	var sw := AssetDoc.find_switch(doc, id)
	if sw.is_empty():
		return false
	edit(I18n.t("Delete switch"), func() -> void:
		(doc["switches"] as Array).erase(sw)
		for c: Dictionary in components():
			if str(c.get("switch", "")) == id:
				c["switch"] = "")
	return true


## Change one field of a switch: "label" (String), "icon" (String), "default_on" (bool).
## Typing / toggling the same field merges into one undo step.
func set_switch_value(id: String, key: String, value: Variant) -> void:
	var sw := AssetDoc.find_switch(doc, id)
	if sw.is_empty() or not (key in ["label", "icon", "default_on"]):
		return
	if key == "label":
		value = str(value).strip_edges()
		if str(value).is_empty():
			return
	if _same(sw.get(key), value):
		return
	var labels := {"label": I18n.t("Rename switch"), "icon": I18n.t("Switch icon"), "default_on": I18n.t("Switch at start")}
	edit(str(labels[key]), func() -> void: sw[key] = value, true, PackedStringArray(), "switch:%s:%s" % [key, id])


## Move a switch one place up (-1) or down (+1) in the action menu order.
func move_switch(id: String, delta: int) -> bool:
	var list := AssetDoc.switches(doc)
	var sw := AssetDoc.find_switch(doc, id)
	var from := list.find(sw)
	var to := clampi(from + delta, 0, list.size() - 1)
	if from < 0 or from == to:
		return false
	edit(I18n.t("Change order"), func() -> void:
		list.remove_at(from)
		list.insert(to, sw))
	return true


## Move components by a delta in cells (arrow keys). Locked components stay.
func nudge(ids: Array, delta: Vector2) -> void:
	var moved := PackedStringArray()
	var targets: Array = []
	for c: Dictionary in components():
		if ids.has(str(c["id"])) and not bool(c.get("locked", false)):
			targets.append(c)
			moved.append(str(c["id"]))
	if targets.is_empty():
		return
	var fn := func() -> void:
		for c: Dictionary in targets:
			c["pos"] = Store.arr(Store.v2(c.get("pos", [0, 0])) + delta)
	edit(I18n.t("Move"), fn, false, moved, "nudge:" + ",".join(moved))

# ================================================================ clipboard

func copy_selected() -> int:
	var sel := selected()
	if sel.is_empty():
		return 0
	clipboard = []
	for c in sel:
		clipboard.append(c.duplicate(true))
	_paste_count = 0
	return clipboard.size()


func can_paste() -> bool:
	return not clipboard.is_empty()


## Paste the clipboard on top. With `at` (cells) the group is centered there, otherwise each
## paste is offset a little from the previous one.
func paste(at: Variant = null) -> Array[Dictionary]:
	var copies: Array[Dictionary] = []
	if clipboard.is_empty():
		return copies
	_paste_count += 1
	var offset := Vector2(0.5, 0.5) * _paste_count
	if at is Vector2:
		var center := Vector2.ZERO
		for c: Dictionary in clipboard:
			center += Store.v2(c.get("pos", [0, 0]))
		offset = (at as Vector2) - center / float(clipboard.size())
	edit(I18n.t("Paste"), func() -> void:
		for src: Dictionary in clipboard:
			var d := AssetDoc.duplicate_component(doc, src, offset)
			d["locked"] = false
			(doc["components"] as Array).append(d)
			copies.append(d))
	select(copies.map(func(c: Dictionary) -> String: return str(c["id"])))
	return copies
