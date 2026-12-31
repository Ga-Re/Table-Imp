extends EdTool
## Prefabs (Q): save the current selection as a reusable building block (a furnished room, a
## camp, a trap corridor) and stamp it onto any map — rescaled to that map's grid, rotatable.
## Prefabs are stored in the workspace (prefabs/<id>.json) and can contain every kind of item.
## R rotates the stamp by 90°, ⌥wheel by 15°; one stamp is one undo step.

var current := ""                # prefab id selected for stamping
var rotation := 0.0
var _prefab: Dictionary = {}
var _ghost: Array = []           # [PackedVector2Array] outlines around the origin
var _ghost_key := ""
var _cur := Vector2.ZERO
var _list: ItemList
var _name: LineEdit
var _entries: Array[Dictionary] = []


func hint() -> String:
	if current.is_empty():
		return I18n.t("Select items and save them as a prefab, or choose a prefab from the list to stamp it")
	return I18n.t("Click to stamp the prefab · R rotates by 90° · ⌥wheel rotates · ⇧ without snapping · ESC puts the stamp away")


func activate() -> void:
	_entries = MapPrefab.list()
	if not current.is_empty() and MapPrefab.load_prefab(current).is_empty():
		set_current("")


## Save the selection as a prefab. Returns its id ("" if nothing usable is selected).
func save_selection(prefab_name: String) -> String:
	var items: Array = ed.sel.filter(func(s: Dictionary) -> bool: return s["kind"] != "trace")
	if items.is_empty():
		App.toast(I18n.t("Select the items for the prefab first."), "warning")
		return ""
	var nm := prefab_name.strip_edges()
	if nm.is_empty():
		nm = I18n.t("Prefab %d") % (MapPrefab.list().size() + 1)
	var pf := MapPrefab.capture(doc(), items, nm, cell())
	if MapPrefab.item_count(pf) == 0:
		return ""
	var pid := MapPrefab.save(pf)
	if pid.is_empty():
		return ""
	_entries = MapPrefab.list()
	set_current(pid)
	_fill_list()
	App.toast(I18n.t("Prefab “%s” saved (%d items).") % [nm, MapPrefab.item_count(pf)], "success")
	return pid


func set_current(pid: String) -> void:
	current = pid
	_prefab = MapPrefab.load_prefab(pid) if not pid.is_empty() else {}
	if _prefab.is_empty():
		current = ""
	_ghost_key = ""
	ed.refresh_hint()
	redraw()


## Stamp a prefab at a map position (one undo step). Returns the new entries [{kind, id}].
func stamp(pid: String, pos: Vector2, rot: float = 0.0) -> Array:
	var pf := _prefab if pid == current and not _prefab.is_empty() else MapPrefab.load_prefab(pid)
	if pf.is_empty():
		return []
	var list: Array = []
	for e in MapPrefab.instantiate(pf, pos, cell(), {"rotation": rot}):
		var d: Dictionary = e["data"]
		if d.has("layer") and str(e["kind"]) in EdOps.LAYER_KINDS:
			ed.fix_layer(d, str(e["kind"]))
		list.append({"kind": e["kind"], "item": d})
	if list.is_empty():
		return []
	ed.add_items(I18n.t("Stamp prefab"), list)
	return ed.sel.duplicate()


func rename(pid: String, new_name: String) -> void:
	var pf := MapPrefab.load_prefab(pid)
	if pf.is_empty() or new_name.strip_edges().is_empty():
		return
	pf["id"] = pid
	pf["name"] = new_name.strip_edges()
	MapPrefab.save(pf)
	_entries = MapPrefab.list()
	_fill_list()


func delete(pid: String) -> void:
	MapPrefab.delete(pid)
	if current == pid:
		set_current("")
	_entries = MapPrefab.list()
	_fill_list()


func _build_ghost() -> void:
	var key := "%s|%s|%s" % [current, str(rotation), str(cell())]
	if key == _ghost_key:
		return
	_ghost_key = key
	_ghost = []
	if _prefab.is_empty():
		return
	var c := cell()
	for e in MapPrefab.instantiate(_prefab, Vector2.ZERO, c, {"rotation": rotation}):
		var kind := str(e["kind"])
		var d: Dictionary = e["data"]
		var poly := PackedVector2Array()
		if MapItems.is_kind(kind):
			poly = MapItems.polygon(kind, d, c)
			if poly.size() >= 3:
				poly.append(poly[0])
		elif d.get("points") is Array:
			poly = Store.points(d["points"])
			if bool(d.get("closed", false)) and poly.size() > 2:
				poly.append(poly[0])
		elif d.has("pos"):
			poly = MapGeo.circle_polygon(Store.v2(d["pos"]), c * 0.35, 12)
			poly.append(poly[0])
		if poly.size() >= 2 and _ghost.size() < 400:
			_ghost.append(poly)


func on_press(p: Vector2, m: Dictionary) -> void:
	if current.is_empty():
		# no stamp: behave like a simple selector so that a prefab can be put together here
		var hit := view.pick_first(p, [])
		if hit.is_empty():
			if not mod(m, "shift"):
				ed.clear_selection()
		else:
			var g := ed.group_members(str(hit["kind"]), str(hit["id"]))
			ed.select(g if not g.is_empty() else [hit], mod(m, "shift"))
		return
	stamp(current, ed.snap(p, m), rotation)


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m)
	redraw()


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if e.keycode == KEY_R and not mod(m, "cmd") and not current.is_empty():
		rotation = fposmod(rotation + (-90.0 if mod(m, "shift") else 90.0), 360.0)
		return true
	return false


func on_wheel(dir: int, m: Dictionary) -> bool:
	if mod(m, "alt") and not current.is_empty():
		rotation = fposmod(rotation + 15.0 * dir, 360.0)
		return true
	return false


func cancel_gesture() -> bool:
	return false


func cancel() -> bool:
	if not current.is_empty():
		set_current("")
		if _list != null and is_instance_valid(_list):
			_list.deselect_all()
		return true
	return false


func deactivate() -> void:
	pass


func draw(ci: MapDrawNode) -> void:
	if current.is_empty():
		return
	_build_ghost()
	for poly: PackedVector2Array in _ghost:
		var moved := PackedVector2Array()
		moved.resize(poly.size())
		for i in poly.size():
			moved[i] = poly[i] + _cur
		ci.draw_polyline(moved, Color(0, 0, 0, 0.5), 3.0 * px(), true)
		ci.draw_polyline(moved, Color(AppTheme.ACCENT, 0.95), 1.3 * px(), true)
	draw_handle(ci, _cur, AppTheme.ACCENT, 3.5)

# ---------------------------------------------------------------- options

func on_selection_changed() -> void:
	if _name != null and is_instance_valid(_name):
		_name.placeholder_text = I18n.t("Name of the new prefab") if not ed.sel.is_empty() else I18n.t("Select items on the map first")


func _fill_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.clear()
	for e in _entries:
		var sz: Vector2 = e["size"]
		var i := _list.add_item("%s   ·   %s   ·   %s × %s" % [str(e["name"]), I18n.t("%d items") % int(e["count"]), EdOps.num(sz.x, 0.1), EdOps.num(sz.y, 0.1)], UI.icon("package", 16, AppTheme.MUTED))
		_list.set_item_metadata(i, str(e["id"]))
		if str(e["id"]) == current:
			_list.select(i)


func _selected_id() -> String:
	if _list == null or not is_instance_valid(_list):
		return current
	var s := _list.get_selected_items()
	return str(_list.get_item_metadata(s[0])) if not s.is_empty() else ""


func build_options(box: VBoxContainer) -> void:
	_entries = MapPrefab.list()
	opt_title(box, I18n.t("New prefab"))
	_name = UI.line_edit("")
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.text_submitted.connect(func(t: String) -> void:
		if not save_selection(t).is_empty():
			_name.text = "")
	box.add_child(_name)
	box.add_child(UI.button(I18n.t("Save selection as prefab"), "package", func() -> void:
		if not save_selection(_name.text).is_empty():
			_name.text = "", "", I18n.t("Everything that is selected becomes one reusable building block")))
	on_selection_changed()
	opt_title(box, I18n.t("Stamp"))
	_list = ItemList.new()
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.custom_minimum_size.y = UI.s(180)
	_list.focus_mode = Control.FOCUS_NONE
	_list.item_selected.connect(func(i: int) -> void: set_current(str(_list.get_item_metadata(i))))
	box.add_child(_list)
	_fill_list()
	if _entries.is_empty():
		opt_note(box, I18n.t("No prefabs yet. Select a furnished room (⇧click or a frame with the select tool) and save it here."))
	var turn := UI.button("90°", "rotate-cw", func() -> void:
		rotation = fposmod(rotation + 90.0, 360.0)
		redraw(), "", I18n.t("Rotate the stamp (R)"))
	turn.set_meta("own_keys", true)
	box.add_child(UI.flow([
		turn,
		UI.button(I18n.t("Rename"), "pencil", func() -> void:
			var pid := _selected_id()
			if not pid.is_empty() and not _name.text.strip_edges().is_empty():
				rename(pid, _name.text)
				_name.text = ""
			elif not pid.is_empty():
				App.toast(I18n.t("Type the new name into the field above first.")), "", I18n.t("Give the selected prefab the name typed above")),
		UI.button(I18n.t("Delete"), "trash-2", func() -> void:
			var pid := _selected_id()
			if pid.is_empty():
				return
			if App.is_headless():
				delete(pid)
			else:
				UI.confirm(ed, I18n.t("Delete prefab"), I18n.t("Delete this prefab? Stamped copies on maps are kept."), func() -> void: delete(pid), I18n.t("Delete"))),
	], 6))
	opt_note(box, I18n.t("Prefabs keep their size in grid cells and adapt to the grid of the map. Painted terrain and cave areas are not part of a prefab."))
