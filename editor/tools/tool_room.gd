extends EdTool
## Room (R): rectangle / ellipse / polygon room shapes that become closed wall loops in one
## gesture — optionally with a fog-reveal region of the same outline. Wave 5: a
## room drawn over / against an existing room MERGES with it (interior walls go, doors on the outline
## stay); with ⌥ held the shape is CARVED out of the rooms it overlaps. The merged / carved outline is
## previewed while dragging; the whole gesture is one undo step.

var shape := "rect"              # rect | ellipse | polygon
var preset := "solid"
var with_region := true
var merge := true                # merge with touching rooms
var segments := 32
var _alt := false                # ⌥ held: subtract
var _rooms_cache: Array[Dictionary] = []
var _preview: Dictionary = {}
var _a := Vector2.ZERO
var _b := Vector2.ZERO
var _dragging := false
var _pts := PackedVector2Array()
var _cur := Vector2.ZERO


func hint() -> String:
	if _alt:
		return I18n.t("⌥ subtract: the shape is carved out of the rooms it overlaps · release ⌥ to add")
	if shape == "polygon":
		if _pts.is_empty():
			return I18n.t("Click to set the first corner of the room")
		return I18n.t("Click: next corner · Enter / double click / right click or the first point: close the room · ⌫ last corner · ESC discards")
	if with_region:
		return I18n.t("Drag to create the room as a closed wall + region · touching rooms merge · ⌥ carves · ⇧ without snapping · ESC cancels")
	return I18n.t("Drag to create the room as a closed wall · touching rooms merge · ⌥ carves · ⇧ without snapping · ESC cancels")


## Create the room from an outline (merged with touching rooms unless `merge` is off), or carve
## the outline out of the overlapped rooms (subtract). Returns the id of the first created wall
## ("" if degenerate / nothing to carve). One undo step. Public for tests.
func create_room(points: PackedVector2Array, subtract: bool = false) -> String:
	var wp := EdOps.dedupe(points, true)
	if wp.size() < 3 or absf(MapGeo.polygon_area(wp)) < 4.0:
		return ""
	var edit: Dictionary
	if subtract:
		edit = EdRooms.subtract_edit(doc(), wp)
		if edit.is_empty():
			App.toast(I18n.t("Nothing to carve: draw over a room."))
			return ""
	else:
		edit = EdRooms.add_edit(doc(), wp, preset, {"with_region": with_region, "merge": merge,
			"region_name": EdOps.next_name(ed.arr("region"), I18n.t("Room"))})
	if edit.is_empty():
		return ""
	var action := I18n.t("Carve room") if subtract else (I18n.t("Merge rooms") if _merges(edit) else I18n.t("Create room"))
	ed.apply_edit(action, edit)
	for a: Dictionary in edit.get("add", []):
		if a["kind"] == "wall" and int((a["data"] as Dictionary).get("door", 0)) == Model.DOOR_NONE:
			return str(a["data"]["id"])
	return "removed" if subtract else ""


static func _merges(edit: Dictionary) -> bool:
	for r: Dictionary in edit.get("remove", []):
		if r["kind"] == "wall":
			return true
	return false


## Rectangle / ellipse room outline between two map points. wave 11 (KEY iso): drawn on the GROUND plane and
## projected back, so on iso maps a rectangle room follows the diamond lattice (a parallelogram on the screen) and an
## ellipse lies on the floor; square / hex maps unchanged (ground = map). Public for tests.
func room_outline(a: Vector2, b: Vector2) -> PackedVector2Array:
	var g: Dictionary = doc()["grid"]
	return MapGeo.from_ground_poly(EdOps.room_points(shape, MapGeo.to_ground(a, g), MapGeo.to_ground(b, g), segments), g)


## Outline of the gesture in progress (empty if none).
func _gesture_outline() -> PackedVector2Array:
	if shape == "polygon":
		if _pts.size() < 2:
			return PackedVector2Array()
		var pl := _pts.duplicate()
		pl.append(_cur)
		return pl
	if not _dragging:
		return PackedVector2Array()
	return room_outline(_a, _b)


func _update_preview() -> void:
	var poly := EdOps.dedupe(_gesture_outline(), true)
	if poly.size() < 3 or absf(MapGeo.polygon_area(poly)) < 4.0 or (not merge and not _alt):
		_preview = {}
		return
	_preview = EdRooms.preview(_rooms_cache, poly, _alt)


func on_press(p: Vector2, m: Dictionary) -> void:
	var q := ed.snap(p, m, true)
	_alt = mod(m, "alt")
	if (shape != "polygon" or _pts.is_empty()):
		_rooms_cache = EdRooms.rooms(doc())
	if shape == "polygon":
		if _pts.size() >= 3 and q.distance_to(_pts[0]) <= 9.0 * px():
			_finish_polygon()
			return
		if _pts.is_empty() or q.distance_to(_pts[_pts.size() - 1]) > 0.5:
			_pts.append(q)
		if mod(m, "double") and _pts.size() >= 3:
			_finish_polygon()
		ed.refresh_hint()
		return
	_a = q
	_b = q
	_dragging = true


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m, true)
	if _alt != mod(m, "alt"):
		_alt = mod(m, "alt")
		ed.refresh_hint()
	if _dragging:
		_b = _cur
	if _dragging or (shape == "polygon" and not _pts.is_empty()):
		_update_preview()
	redraw()


func on_release(_p: Vector2, m: Dictionary) -> void:
	if not _dragging:
		return
	_dragging = false
	_alt = mod(m, "alt")
	create_room(room_outline(_a, _b), _alt)
	_preview = {}
	_alt = false
	ed.refresh_hint()


func _finish_polygon() -> void:
	var points := _pts
	_pts = PackedVector2Array()
	create_room(points, _alt)
	_preview = {}
	_alt = false
	ed.refresh_hint()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if shape == "polygon" and not _pts.is_empty():
		_finish_polygon()
		return true
	return false


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	if shape != "polygon" or _pts.is_empty():
		return false
	if e.keycode == KEY_ENTER or e.keycode == KEY_KP_ENTER:
		_finish_polygon()
		return true
	if e.keycode == KEY_BACKSPACE or e.keycode == KEY_DELETE:
		_pts.remove_at(_pts.size() - 1)
		ed.refresh_hint()
		return true
	return false


func cancel() -> bool:
	_preview = {}
	if _dragging or not _pts.is_empty():
		_dragging = false
		_pts = PackedVector2Array()
		ed.refresh_hint()
		return true
	return false


## Live preview of the merged / carved outline (accent = result, red = carved area).
func _draw_preview(ci: MapDrawNode) -> void:
	if _preview.is_empty():
		return
	var n := int(_preview.get("count", 0))
	var outs: Array = _preview.get("outlines", [])
	var gesture := _gesture_outline()
	if _alt:
		var red := AppTheme.DANGER
		fill_poly(ci, gesture, Color(red, 0.22))
		draw_path(ci, gesture, red, 2.0, true)
		for o: PackedVector2Array in outs:
			draw_path(ci, o, Color(0.07, 0.07, 0.09, 0.85), 6.0, true)
			draw_path(ci, o, AppTheme.ACCENT, 3.0, true)
		for h: PackedVector2Array in _preview.get("holes", []):
			draw_path(ci, h, AppTheme.ACCENT, 3.0, true)
		var lbl := I18n.t("Carves %d rooms") % n if n != 1 else I18n.t("Carves 1 room")
		draw_label(ci, _cur + Vector2(0, 26) * px(), lbl if n > 0 else I18n.t("Nothing to carve"), red)
		return
	if n <= 0:
		return
	# walls that disappear: old outlines dashed in red, the new outline drawn over them
	for old: PackedVector2Array in _preview.get("holes", []):
		for i in old.size():
			draw_dashed(ci, old[i], old[(i + 1) % old.size()], Color(AppTheme.DANGER, 0.85), 2.0, 8.0)
	for o: PackedVector2Array in outs:
		fill_poly(ci, o, Color(AppTheme.ACCENT, 0.10))
		draw_path(ci, o, Color(0.07, 0.07, 0.09, 0.85), 6.0, true)
		draw_path(ci, o, AppTheme.ACCENT, 3.0, true)
	draw_label(ci, _cur + Vector2(0, 26) * px(), (I18n.t("Merges with %d rooms") % n) if n != 1 else I18n.t("Merges with 1 room"), AppTheme.ACCENT)


func draw(ci: MapDrawNode) -> void:
	var col := Store.color(Model.WALL_PRESETS.get(preset, Model.WALL_PRESETS["solid"])["color"])
	if not _preview.is_empty() and (_alt or int(_preview.get("count", 0)) > 0):
		# the result is what counts: the drawn shape only as a thin dashed guide, the merged /
		# carved outline on top
		var g := _gesture_outline()
		for i in g.size():
			draw_dashed(ci, g[i], g[(i + 1) % g.size()], Color(col, 0.7), 1.2)
		_draw_preview(ci)
		if _dragging:
			var sz := (_b - _a).abs() / cell()
			draw_label(ci, _b, I18n.t("%s × %s cells") % [EdOps.num(sz.x, 0.1), EdOps.num(sz.y, 0.1)])
		return
	if shape == "polygon":
		if _pts.is_empty():
			draw_handle(ci, _cur, col, 3.5)
			return
		var pl := _pts.duplicate()
		pl.append(_cur)
		if _pts.size() >= 2:
			fill_poly(ci, pl, Color(col, 0.12))
		ci.draw_polyline(pl, col, 3.0 * px(), true)
		draw_dashed(ci, _cur, _pts[0], Color(col, 0.6))
		for i in _pts.size():
			draw_handle(ci, _pts[i], Color.WHITE if i == 0 else col)
		return
	if not _dragging:
		draw_handle(ci, _cur, col, 3.5)
		return
	var points := room_outline(_a, _b)
	fill_poly(ci, points, Color(col, 0.12))
	draw_path(ci, points, col, 3.0, true)
	var g: Dictionary = doc()["grid"]
	var size := (MapGeo.to_ground(_b, g) - MapGeo.to_ground(_a, g)).abs() / cell()   # wave 11 (KEY iso): floor cells
	draw_label(ci, _b, I18n.t("%s × %s cells") % [EdOps.num(size.x, 0.1), EdOps.num(size.y, 0.1)])


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Shape"))
	opt_chips(box, "shape", [[I18n.t("Rectangle"), "rect"], [I18n.t("Ellipse"), "ellipse"], [I18n.t("Polygon"), "polygon"]], func() -> void:
		cancel()
		ed.rebuild_options.call_deferred())
	if shape == "ellipse":
		var f := EdForm.new().bind_dict({"segments": segments}, func(_p: String) -> void: pass)
		f.setter = func(_p: String, v: Variant) -> void: segments = int(v)
		f.getter = func(_p: String) -> Variant: return segments
		f.spin_int(I18n.t("Segments"), "segments", 8, 96)
		box.add_child(f)
	opt_title(box, I18n.t("Wall type"))
	var items: Array = []
	for p: String in ["solid", "terrain", "invisible", "ethereal", "window"]:
		items.append([I18n.t(str(Model.WALL_PRESETS[p]["label"])), p])
	opt_chips(box, "preset", items)
	opt_title(box, I18n.t("Merging"))
	box.add_child(UI.check(I18n.t("Merge with touching rooms"), merge, func(on: bool) -> void:
		merge = on
		ed.refresh_hint()))
	opt_note(box, I18n.t("A room drawn over or against another room becomes one room: walls inside disappear, doors on the outline stay. Hold ⌥ while drawing to carve the shape out of the rooms below."))
	opt_title(box, I18n.t("Fog"))
	box.add_child(UI.check(I18n.t("Create a region for the room"), with_region, func(on: bool) -> void:
		with_region = on
		ed.refresh_hint()))
	opt_note(box, I18n.t("In play, regions reveal a room with one click. Select one to rename it in the Properties tab."))
