extends EdTool
## Region (N): named room polygons for one-click fog reveal in play. Draw as polygon (clicks) or
## rectangle (drag); "Bearbeiten" selects regions, moves them and drags their corners. The option
## panel lists all regions (rename, reveal at start, delete).

var mode := "polygon"             # polygon | rect | edit
var _pts := PackedVector2Array()
var _cur := Vector2.ZERO
var _a := Vector2.ZERO
var _dragging := false
var _vertex := -1
var _vertex_id := ""
var _moving := false
var _list: ItemList
var _form: EdForm
var _form_box: VBoxContainer
var _last_sel := "-"


func hint() -> String:
	match mode:
		"rect":
			return I18n.t("Drag a rectangle to create a region · ⇧ without snapping · ESC cancels")
		"edit":
			return I18n.t("Click selects a region · drag moves it · drag corners · ⌥click a corner deletes it · click an edge to insert a corner · Del deletes the region")
	if _pts.is_empty():
		return I18n.t("Click to set the first corner of the region · Tab switches the mode")
	return I18n.t("Click: next corner · Enter / double click / right click or the first point: close · ⌫ last corner · ESC discards")


## Create a region from an outline. Returns its id ("" if degenerate). Public for tests.
func create_region(points: PackedVector2Array, region_name: String = "") -> String:
	var p := EdOps.dedupe(points, true)
	if p.size() < 3 or absf(MapGeo.polygon_area(p)) < 4.0:
		return ""
	var r := EdOps.make_region(p, region_name if not region_name.is_empty() else EdOps.next_name(ed.arr("region"), I18n.t("Room")))
	ed.add_items(I18n.t("Create region"), [{"kind": "region", "item": r}])
	return str(r["id"])


func rename(region_id: String, new_name: String) -> void:
	ed.edit(I18n.t("Rename region"), [{"kind": "region", "id": region_id}], func(d: Dictionary) -> void: d["name"] = new_name)


func _tol() -> float:
	return 9.0 * px()


func _region_at(p: Vector2) -> String:
	# smallest region containing the point (nested rooms stay reachable)
	var best := ""
	var best_area := INF
	for r: Variant in ed.arr("region"):
		if not (r is Dictionary):
			continue
		var rp := EdOps.pts(r)
		if rp.size() >= 3 and Geometry2D.is_point_in_polygon(p, rp):
			var a := absf(MapGeo.polygon_area(rp))
			if a < best_area:
				best_area = a
				best = str(r.get("id", ""))
	return best


func on_press(p: Vector2, m: Dictionary) -> void:
	var q := ed.snap(p, m, true)
	match mode:
		"polygon":
			if _pts.size() >= 3 and q.distance_to(_pts[0]) <= _tol():
				_finish()
				return
			if _pts.is_empty() or q.distance_to(_pts[_pts.size() - 1]) > 0.5:
				_pts.append(q)
			if mod(m, "double") and _pts.size() >= 3:
				_finish()
			ed.refresh_hint()
		"rect":
			_a = q
			_cur = q
			_dragging = true
		"edit":
			_press_edit(p, m)


func _press_edit(p: Vector2, m: Dictionary) -> void:
	var cur := ed.single("region")
	if not cur.is_empty():
		var rp := EdOps.pts(cur)
		var nv := EdOps.nearest_vertex(rp, p)
		var id := str(cur["id"])
		if int(nv["index"]) >= 0 and float(nv["dist"]) <= _tol():
			if mod(m, "alt"):
				if rp.size() > 3:
					rp.remove_at(int(nv["index"]))
					ed.edit(I18n.t("Delete corner"), [{"kind": "region", "id": id}], func(d: Dictionary) -> void: EdOps.set_pts(d, rp))
				return
			_vertex = int(nv["index"])
			_vertex_id = id
			ed.hist.begin(I18n.t("Change region"))
			ed.hist.touch("region", id)
			return
		var ns := EdOps.nearest_segment(rp, true, p)
		if int(ns["index"]) >= 0 and float(ns["dist"]) <= _tol() * 0.7:
			ed.hist.begin(I18n.t("Insert corner"))
			ed.hist.touch("region", id)
			rp.insert(int(ns["index"]) + 1, ns["point"])
			EdOps.set_pts(cur, rp)
			view.update_item("region", id)
			_vertex = int(ns["index"]) + 1
			_vertex_id = id
			return
	var hit := _region_at(p)
	if hit.is_empty():
		ed.clear_selection()
		return
	ed.select([{"kind": "region", "id": hit}])
	_moving = ed.begin_move(p)
	if mod(m, "double"):
		ed.focus_inspector()


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m, true)
	if _vertex >= 0:
		var r := ed.find("region", _vertex_id)
		var rp := EdOps.pts(r)
		if _vertex < rp.size() and rp[_vertex] != _cur:
			rp[_vertex] = _cur
			EdOps.set_pts(r, rp)
			view.update_item("region", _vertex_id)
	elif _moving:
		ed.update_move(p, m)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _vertex >= 0:
		_vertex = -1
		ed.hist.commit()
	elif _moving:
		_moving = false
		ed.end_move(true)
	elif _dragging:
		_dragging = false
		create_region(EdOps.room_points("rect", _a, _cur))


func _finish() -> void:
	var points := _pts
	_pts = PackedVector2Array()
	if create_region(points).is_empty():
		App.toast(I18n.t("A region needs at least three corners."), "warning")
	ed.refresh_hint()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if mode == "polygon" and not _pts.is_empty():
		_finish()
		return true
	return false


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	match e.keycode:
		KEY_TAB:
			set_mode({"polygon": "rect", "rect": "edit", "edit": "polygon"}[mode])
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if mode == "polygon" and _pts.size() >= 3:
				_finish()
				return true
		KEY_BACKSPACE, KEY_DELETE:
			if mode == "polygon" and not _pts.is_empty():
				_pts.remove_at(_pts.size() - 1)
				ed.refresh_hint()
				return true
	return false


func set_mode(v: String) -> void:
	cancel()
	mode = v
	ed.rebuild_options.call_deferred()
	ed.refresh_hint()
	redraw()


func cancel() -> bool:
	if _vertex >= 0:
		_vertex = -1
		ed.hist.rollback()
		return true
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if _dragging or not _pts.is_empty():
		_dragging = false
		_pts = PackedVector2Array()
		ed.refresh_hint()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	var col := AppTheme.INFO
	match mode:
		"polygon":
			if _pts.is_empty():
				draw_handle(ci, _cur, col, 3.5)
				return
			var pl := _pts.duplicate()
			pl.append(_cur)
			fill_poly(ci, pl, Color(col, 0.15))
			ci.draw_polyline(pl, col, 2.0 * px(), true)
			draw_dashed(ci, _cur, _pts[0], Color(col, 0.6))
			for i in _pts.size():
				draw_handle(ci, _pts[i], Color.WHITE if i == 0 else col)
		"rect":
			if _dragging:
				var r := Rect2(_a, _cur - _a).abs()
				ci.draw_rect(r, Color(col, 0.15))
				ci.draw_rect(r, col, false, 2.0 * px())
			else:
				draw_handle(ci, _cur, col, 3.5)
		"edit":
			var cur := ed.single("region")
			if not cur.is_empty():
				var rp := EdOps.pts(cur)
				for i in rp.size():
					draw_handle(ci, rp[i], AppTheme.ACCENT if i == _vertex else Color.WHITE, 4.5, true)

# ---------------------------------------------------------------- options

func on_selection_changed() -> void:
	var cur := str(ed.single("region").get("id", ""))
	if cur != _last_sel:
		_last_sel = cur
		_sync_list()
		_build_form.call_deferred()


func on_doc_changed() -> void:
	_fill_list()
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func _fill_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.clear()
	for r: Variant in ed.arr("region"):
		if not (r is Dictionary):
			continue
		var i := _list.add_item(str(r.get("name", I18n.t("Room"))), UI.icon("eye" if bool(r.get("revealed", false)) else "pentagon", 16))
		_list.set_item_metadata(i, str(r.get("id", "")))
		_list.set_item_tooltip(i, I18n.t("Revealed at the start") if bool(r.get("revealed", false)) else I18n.t("Hidden at the start"))
	_sync_list()


func _sync_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.deselect_all()
	for i in _list.item_count:
		if ed.is_selected("region", str(_list.get_item_metadata(i))):
			_list.select(i, false)


func _build_form() -> void:
	if _form_box == null or not is_instance_valid(_form_box):
		return
	UI.clear(_form_box)
	_form = null
	var cur := ed.single("region")
	if cur.is_empty():
		return
	var id := str(cur["id"])
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant: return EdForm.get_value(ed.find("region", id), path)
	_form.setter = func(path: String, value: Variant) -> void:
		ed.edit(I18n.t("Change region"), [{"kind": "region", "id": id}], func(d: Dictionary) -> void: EdForm.set_value(d, path, value), "region:" + path)
	_form.title(I18n.t("Selected region"))
	EdForms.region(_form)
	_form_box.add_child(_form)
	_form_box.add_child(UI.flow([
		UI.button(I18n.t("Centre view"), "maximize", func() -> void: view.fit_rect(view.item_bounds("region", id))),
		UI.button(I18n.t("Delete"), "trash-2", func() -> void: ed.remove_items(I18n.t("Delete region"), [{"kind": "region", "id": id}])),
	], 6))


func build_options(box: VBoxContainer) -> void:
	opt_chips(box, "mode", [[I18n.t("Polygon"), "polygon"], [I18n.t("Rectangle"), "rect"], [I18n.t("Edit"), "edit"]], func() -> void: set_mode(mode))
	opt_title(box, I18n.t("Regions of this map"))
	_list = ItemList.new()
	_list.custom_minimum_size.y = UI.s(120)
	_list.auto_height = true
	_list.select_mode = ItemList.SELECT_MULTI
	_list.item_selected.connect(func(i: int) -> void: ed.select([{"kind": "region", "id": str(_list.get_item_metadata(i))}]))
	_list.multi_selected.connect(func(_i: int, _on: bool) -> void:
		var items: Array = []
		for i in _list.get_selected_items():
			items.append({"kind": "region", "id": str(_list.get_item_metadata(i))})
		ed.select(items))
	_list.item_activated.connect(func(i: int) -> void:
		var rid := str(_list.get_item_metadata(i))
		UI.prompt(ed, I18n.t("Rename region"), I18n.t("Name"), _list.get_item_text(i), func(t: String) -> void: rename(rid, t)))
	box.add_child(_list)
	_form_box = UI.vbox([], 8)
	box.add_child(_form_box)
	opt_note(box, I18n.t("In play, regions reveal a whole room with one click. “Revealed at the start” shows the room to the players from the beginning. Double click in the list to rename."))
	_last_sel = str(ed.single("region").get("id", ""))
	_fill_list()
	_build_form()
