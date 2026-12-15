extends EdTool
## Messen (M): ruler with waypoints (MapView.measure / measure_path) and area templates
## (circle, cone, line) as a preview — nothing is written to the map.

## English source labels, translated at display (EdOps.tr_items).
const RULES := [["5e (diagonal = 1 cell)", "chebyshev"], ["5-10-5 (alternating)", "alternating"], ["Manhattan", "manhattan"], ["Straight line", "euclidean"]]

var shape := "ruler"              # ruler | circle | cone | line
var rule := "chebyshev"
var cone_angle := 53.0            # degrees (5e: cone width = length)
var line_width := 1.0             # cells
var _pts := PackedVector2Array()  # ruler waypoints / [origin] for templates
var _cur := Vector2.ZERO
var _active := false              # measuring in progress (cursor is the live end)
var _press := Vector2.ZERO
var _down := false
var _result: Label


func hint() -> String:
	if shape == "ruler":
		if _active:
			return I18n.t("Click to set a waypoint · double click / Enter / right click finishes · ⌫ last waypoint · ESC clears")
		return I18n.t("Click or drag to measure a distance · further clicks set waypoints · ⇧ without snapping")
	return I18n.t("Drag from the origin to show the template (%s) · ESC clears") % {"circle": I18n.t("Circle"), "cone": I18n.t("Cone"), "line": I18n.t("Line")}[shape]


## Distance of the current path incl. the live end (public for tests): {cells, units, unit, text}.
func measurement() -> Dictionary:
	var p := path()
	if p.size() < 2:
		return {"cells": 0.0, "units": 0.0, "unit": str(doc()["grid"].get("unit", "ft")), "text": ""}
	return view.measure_path(p, rule) if p.size() > 2 else view.measure(p[0], p[1], rule)


func path() -> PackedVector2Array:
	var p := _pts.duplicate()
	if _active and (p.is_empty() or p[p.size() - 1].distance_to(_cur) > 0.5):
		p.append(_cur)
	return p


## Template polygon for the current origin → cursor (public for tests).
## wave 11 (KEY iso): built on the GROUND plane (MapGeo.to_ground) and projected back — on iso maps a circle is a 2:1
## ellipse, the cone opens and the line has its width on the floor; square / hex maps are unchanged (ground = map).
func template_polygon() -> PackedVector2Array:
	if _pts.is_empty():
		return PackedVector2Array()
	var grid: Dictionary = doc()["grid"]
	var o := MapGeo.to_ground(_pts[0], grid)
	var cur := MapGeo.to_ground(_cur, grid)
	var len := o.distance_to(cur)
	if len < 1.0:
		return PackedVector2Array()
	match shape:
		"circle":
			return MapGeo.from_ground_poly(MapGeo.circle_polygon(o, len, 64), grid)
		"cone":
			return MapGeo.from_ground_poly(MapGeo.sector_polygon(o, len, rad_to_deg((cur - o).angle()), cone_angle, 24), grid)
		"line":
			var n := (cur - o).normalized().orthogonal() * line_width * cell() * 0.5
			return MapGeo.from_ground_poly(PackedVector2Array([o + n, cur + n, cur - n, o - n]), grid)
	return PackedVector2Array()


func _snap(p: Vector2, m: Dictionary) -> Vector2:
	if not ed.snap_on or mod(m, "shift"):
		return p
	# rulers run from cell center to cell center (or corners with half snapping)
	return view.snap(p, "half")


func on_press(p: Vector2, m: Dictionary) -> void:
	var q := _snap(p, m)
	_press = p
	_down = true
	_cur = q
	if shape != "ruler":
		_pts = PackedVector2Array([q])
		_active = true
		return
	if not _active:
		_pts = PackedVector2Array([q])
		_active = true
	else:
		if _pts[_pts.size() - 1].distance_to(q) > 0.5:
			_pts.append(q)
		if mod(m, "double"):
			_active = false
	ed.refresh_hint()
	_update_result()


func on_move(p: Vector2, m: Dictionary) -> void:
	if _active:
		_cur = _snap(p, m)
		_update_result()
		redraw()


func on_release(p: Vector2, m: Dictionary) -> void:
	if not _down:
		return
	_down = false
	if not _active:
		return
	var dragged := p.distance_to(_press) > 6.0 * px()
	if shape != "ruler":
		if dragged:
			_cur = _snap(p, m)
			_active = false       # keep the template on screen until the next click
		return
	if dragged and _pts.size() == 1:
		_pts.append(_snap(p, m))
		_active = false
		ed.refresh_hint()
	_update_result()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if _active and shape == "ruler":
		_pts = path()
		_active = false
		ed.refresh_hint()
		return true
	if not _pts.is_empty():
		cancel()
		return true
	return false


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	match e.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			if _active:
				_pts = path()
				_active = false
				ed.refresh_hint()
				return true
		KEY_BACKSPACE:
			if _active and _pts.size() > 1:
				_pts.remove_at(_pts.size() - 1)
				_update_result()
				return true
	return false


func cancel() -> bool:
	if _pts.is_empty() and not _active:
		return false
	_pts = PackedVector2Array()
	_active = false
	_down = false
	ed.refresh_hint()
	_update_result()
	redraw()
	return true


func deactivate() -> void:
	cancel()


func _update_result() -> void:
	if _result == null or not is_instance_valid(_result):
		return
	if shape == "ruler":
		var r := measurement()
		_result.text = str(r.get("text", "")) if not str(r.get("text", "")).is_empty() else "—"
	elif not _pts.is_empty():
		_result.text = str(view.measure(_pts[0], _cur, "euclidean").get("text", "—"))
	else:
		_result.text = "—"


func draw(ci: MapDrawNode) -> void:
	var col := AppTheme.ACCENT
	if shape == "ruler":
		var p := path()
		if p.size() < 2:
			if _active:
				draw_handle(ci, _cur, col, 3.5)
			return
		ci.draw_polyline(p, Color(0, 0, 0, 0.55), 5.0 * px(), true)
		ci.draw_polyline(p, col, 2.5 * px(), true)
		for i in p.size():
			draw_handle(ci, p[i], Color.WHITE if i == 0 else col, 4.0)
		for i in range(1, p.size() - 1):
			draw_label(ci, p[i], str(view.measure_path(p.slice(0, i + 1), rule).get("text", "")), AppTheme.MUTED)
		draw_label(ci, p[p.size() - 1], str(measurement().get("text", "")))
		return
	if _pts.is_empty():
		return
	var poly := template_polygon()
	if poly.size() >= 3:
		fill_poly(ci, poly, Color(col, 0.22))
		draw_path(ci, poly, col, 2.0, true)
	draw_dashed(ci, _pts[0], _cur, Color(col, 0.8))
	draw_handle(ci, _pts[0], Color.WHITE, 4.0)
	var txt := str(view.measure(_pts[0], _cur, "euclidean").get("text", ""))
	if shape == "circle":
		txt = I18n.t("Radius %s") % txt
	draw_label(ci, _cur, txt)


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Type"))
	opt_chips(box, "shape", [[I18n.t("Ruler"), "ruler"], [I18n.t("Circle"), "circle"], [I18n.t("Cone"), "cone"], [I18n.t("Line"), "line"]], func() -> void:
		cancel()
		ed.rebuild_options.call_deferred())
	var f := EdForm.new()
	f.getter = func(path_: String) -> Variant: return get(path_)
	f.setter = func(path_: String, v: Variant) -> void:
		set(path_, v)
		_update_result()
		redraw()
	match shape:
		"ruler":
			f.option(I18n.t("Counting rule"), "rule", EdOps.tr_items(RULES))
		"cone":
			f.slider(I18n.t("Opening angle"), "cone_angle", 15.0, 180.0, 1.0)
		"line":
			f.spin(I18n.t("Width"), "line_width", 0.25, 10.0, 0.25, I18n.t(" cells"))
	box.add_child(f)
	opt_title(box, I18n.t("Result"))
	_result = UI.h2("—")
	box.add_child(_result)
	var g: Dictionary = doc()["grid"]
	opt_note(box, I18n.t("1 cell = %s %s (set in the grid tool). Measurements and templates are only a preview and are not saved.") % [EdOps.num(Store.f(g.get("units_per_cell", 5.0), 5.0), 0.01), str(g.get("unit", "ft"))])
	_update_result()
