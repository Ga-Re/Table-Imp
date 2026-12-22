extends EdTool
## Nebel (F): fog settings and manual reveal / hide tools (brush, rectangle, polygon, all / none)
## acting on the engine's fog mask. The manually revealed state is the map's INITIAL fog and is
## saved next to the map document (EdOps.fog_path). Undo works through mask snapshots.

var shape := "brush"              # brush | rect | polygon
var reveal := true
var brush := 1.5                  # radius in cells
var _down := false
var _last := Vector2.ZERO
var _a := Vector2.ZERO
var _b := Vector2.ZERO
var _pts := PackedVector2Array()
var _cur := Vector2.ZERO
var _invert := false
var _state := PackedByteArray()   # PNG of the mask after the last operation (undo "before")
var _state_level := ""            # the level _state belongs to
var _busy := false
var _form: EdForm
var _warned := false


func hint() -> String:
	var fog: Dictionary = doc()["fog"]
	if not bool(fog.get("enabled", true)):
		return I18n.t("Fog is switched off for this map – enable it in the options")
	match shape:
		"rect":
			if reveal:
				return I18n.t("Drag a rectangle to reveal · ⌥ inverts · the state is saved as the initial fog of the map")
			return I18n.t("Drag a rectangle to hide · ⌥ inverts · the state is saved as the initial fog of the map")
		"polygon":
			if reveal:
				return I18n.t("Click to set corners, Enter / double click / right click reveals the area · ⌥ inverts · ESC discards")
			return I18n.t("Click to set corners, Enter / double click / right click hides the area · ⌥ inverts · ESC discards")
	if reveal:
		return I18n.t("The brush reveals · [ ] changes the size · ⌥ inverts · the state is saved as the initial fog of the map")
	return I18n.t("The brush hides · [ ] changes the size · ⌥ inverts · the state is saved as the initial fog of the map")


func activate() -> void:
	_warned = false
	_capture_state.call_deferred()


func _capture_state() -> void:
	var d := doc()
	var lid := MapLevels.active_id(d)
	_state_level = lid
	var png := await _snapshot()
	if is_same(d, doc()) and lid == MapLevels.active_id(d):
		_state = png


func _snapshot() -> PackedByteArray:
	if App.is_headless():
		return PackedByteArray()
	if view.fog.is_pending():
		await view.fog.flushed
	var img := view.fog.get_explored_image()
	if img == null:
		return PackedByteArray()
	img.convert(Image.FORMAT_RGB8)
	return img.save_png_to_buffer()


func _restore(png: PackedByteArray) -> void:
	if png.is_empty():
		return
	var img := Image.new()
	if img.load_png_from_buffer(png) == OK:
		view.fog.set_explored_image(img)
		_state = png
		ed.mark_fog_dirty()


## Record the finished fog operation for undo and mark the fog as unsaved.
func _committed(action: String) -> void:
	ed.mark_fog_dirty()
	if App.is_headless() or _busy:
		return
	_busy = true
	var before := _state
	var d := doc()
	var lid := MapLevels.active_id(d)
	var after := await _snapshot()
	_busy = false
	if after.is_empty() or not is_same(d, doc()) or lid != MapLevels.active_id(d):
		return   # another level (or map) is shown by now: `after` is not this level's fog
	_state = after
	if not before.is_empty():
		ed.hist.add_custom(action, _restore.bind(after), _restore.bind(before))


func _check_mode() -> void:
	var fog: Dictionary = doc()["fog"]
	if not _warned and str(fog.get("mode", "both")) == "vision":
		_warned = true
		App.toast(I18n.t("Manual revealing has no effect in “Token vision only” mode – switch the mode to “Manual” or “Both”."), "warning")

# ---------------------------------------------------------------- operations (public for tests)

func brush_stroke(a: Vector2, b: Vector2, do_reveal: bool) -> void:
	view.fog_brush(a, b, brush * cell(), do_reveal)


func rect_op(r: Rect2, do_reveal: bool) -> void:
	if do_reveal:
		view.fog_reveal_rect(r)
	else:
		view.fog_hide_rect(r)
	_committed(I18n.t("Reveal fog") if do_reveal else I18n.t("Hide fog"))


func polygon_op(points: PackedVector2Array, do_reveal: bool) -> void:
	if points.size() < 3:
		return
	if do_reveal:
		view.fog_reveal_polygon(points)
	else:
		view.fog_hide_polygon(points)
	_committed(I18n.t("Reveal fog") if do_reveal else I18n.t("Hide fog"))


func reveal_all() -> void:
	view.fog_reveal_all()
	_committed(I18n.t("Reveal all"))


func hide_all() -> void:
	view.fog_reset()
	for r: Variant in ed.arr("region"):
		if r is Dictionary and bool(r.get("revealed", false)):
			ed.edit(I18n.t("Hide regions"), [{"kind": "region", "id": str(r.get("id", ""))}], func(d: Dictionary) -> void: d["revealed"] = false)
	_committed(I18n.t("Reset fog"))

# ---------------------------------------------------------------- input

func on_press(p: Vector2, m: Dictionary) -> void:
	_check_mode()
	_invert = mod(m, "alt")
	match shape:
		"brush":
			_down = true
			_last = p
			brush_stroke(p, p, reveal != _invert)
		"rect":
			_down = true
			_a = p
			_b = p
		"polygon":
			_pts.append(ed.snap(p, m))
			if mod(m, "double") and _pts.size() >= 3:
				_finish_polygon()
			ed.refresh_hint()


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if _down and shape == "brush":
		if p.distance_to(_last) > 1.5 * px():
			brush_stroke(_last, p, reveal != _invert)
			_last = p
	elif _down and shape == "rect":
		_b = ed.snap(p, m)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if not _down:
		return
	_down = false
	if shape == "brush":
		_committed(I18n.t("Fog brush"))
	elif shape == "rect":
		var r := Rect2(_a, _b - _a).abs()
		if r.size.x > 2.0 and r.size.y > 2.0:
			rect_op(r, reveal != _invert)


func _finish_polygon() -> void:
	var points := EdOps.dedupe(_pts, true)
	_pts = PackedVector2Array()
	polygon_op(points, reveal != _invert)
	ed.refresh_hint()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if shape == "polygon" and not _pts.is_empty():
		_finish_polygon()
		return true
	return true


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	match e.keycode:
		KEY_BRACKETLEFT:
			brush = maxf(0.25, brush - (0.25 if brush <= 2.0 else 0.5))
		KEY_BRACKETRIGHT:
			brush = minf(30.0, brush + (0.25 if brush < 2.0 else 0.5))
		KEY_ENTER, KEY_KP_ENTER:
			if shape == "polygon" and _pts.size() >= 3:
				_finish_polygon()
				return true
			return false
		KEY_BACKSPACE:
			if shape == "polygon" and not _pts.is_empty():
				_pts.remove_at(_pts.size() - 1)
				return true
			return false
		_:
			return false
	if _form != null and is_instance_valid(_form):
		_form.refresh()
	return true


func cancel() -> bool:
	if _down and shape == "rect":
		_down = false
		return true
	if not _pts.is_empty():
		_pts = PackedVector2Array()
		ed.refresh_hint()
		return true
	if _down:
		_down = false
		_committed(I18n.t("Fog brush"))
	return false


func draw(ci: MapDrawNode) -> void:
	var col := AppTheme.SUCCESS if reveal != _invert or not _down and reveal else AppTheme.DANGER
	match shape:
		"brush":
			# iso-fix: the brush is a floor circle (a 2:1 ellipse on iso, MapView.fog_brush)
			var ring := MapGeo.ground_circle(_cur, brush * cell(), view.get_grid(), 64)
			ring.append(ring[0])
			ci.draw_polyline(ring, col, 1.6 * px(), true)
		"rect":
			if _down:
				var r := Rect2(_a, _b - _a).abs()
				ci.draw_rect(r, Color(col, 0.15))
				ci.draw_rect(r, col, false, 1.5 * px())
		"polygon":
			if not _pts.is_empty():
				var pl := _pts.duplicate()
				pl.append(_cur)
				fill_poly(ci, pl, Color(col, 0.15))
				pl.append(_pts[0])
				ci.draw_polyline(pl, col, 1.5 * px(), true)
				for q in _pts:
					draw_handle(ci, q, col, 3.5)


func on_doc_changed() -> void:
	if MapLevels.active_id(doc()) != _state_level:   # undo must never bring back another level's fog
		_state = PackedByteArray()
		_capture_state.call_deferred()
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func build_options(box: VBoxContainer) -> void:
	var sf := EdForm.new()
	sf.getter = func(path: String) -> Variant: return EdForm.get_value(doc()["fog"], path)
	sf.setter = func(path: String, value: Variant) -> void:
		ed.edit_section(I18n.t("Change fog"), "fog", func() -> void: EdForm.set_value(doc()["fog"], path, value), "fog:" + path)
		ed.refresh_hint()
	sf.check(I18n.t("Fog of war enabled"), "enabled")
	sf.option(I18n.t("Mode"), "mode", [[I18n.t("Both (vision + manual)"), "both"], [I18n.t("Token vision only"), "vision"], [I18n.t("Manual only (for minis)"), "manual"]])
	sf.color(I18n.t("Unexplored"), "unexplored")
	sf.slider(I18n.t("Explored dimming"), "explored_alpha", 0.0, 1.0, 0.05, true)
	sf.slider(I18n.t("GM veil"), "gm_alpha", 0.0, 1.0, 0.05, true)
	box.add_child(sf)
	opt_title(box, I18n.t("Reveal manually"))
	opt_chips(box, "shape", [[I18n.t("Brush"), "brush"], [I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"]], func() -> void:
		_pts = PackedVector2Array()
		_down = false)
	opt_chips(box, "reveal", [[I18n.t("Reveal"), true], [I18n.t("Hide##fog"), false]])
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant: return get(path)
	_form.setter = func(path: String, v: Variant) -> void:
		set(path, v)
		redraw()
	_form.slider(I18n.t("Brush size"), "brush", 0.25, 30.0, 0.25)
	box.add_child(_form)
	box.add_child(UI.flow([
		UI.button(I18n.t("Reveal all"), "eye", reveal_all),
		UI.button(I18n.t("Hide all"), "eye-off", func() -> void:
			UI.confirm(ed, I18n.t("Reset fog"), I18n.t("Hide the whole map again? This also resets revealed regions."), hide_all, I18n.t("Hide##fog"))),
	], 6))
	opt_note(box, I18n.t("Whatever is revealed here is visible to the players from the start. The state is saved with the map (next to the map document in the library). In the editor the dark veil shows what is hidden."))
