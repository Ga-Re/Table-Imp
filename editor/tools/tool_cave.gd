extends EdBrushTool
## Cave brush (C): carves organic cave floor out of rock (add) or fills it with rock again
## (subtract). The vision / movement walls follow the contour
## automatically (regenerated a moment after every stroke); "Bake to walls" turns them into
## normal editable walls. ⌥ inverts the brush, [ ] change its size. One stroke = one undo step.

var mode := "dig"                # dig | fill
var softness := 0.35
var _undo := EdMaskUndo.new()
var _carve := true


func cave() -> Dictionary:
	return doc()["cave"]


func hint() -> String:
	return I18n.t("Drag to carve the cave (⌥: fill with rock) · [ ] brush size · walls follow the contour · ESC discards the stroke") if mode == "dig" else I18n.t("Drag to fill with rock (⌥: carve) · [ ] brush size · ESC discards the stroke")


func ensure_enabled() -> void:
	if EdMaskUndo.enable(ed, "cave", I18n.t("Enable cave")):
		ed.rebuild_options()

# ---------------------------------------------------------------- public operations (tests)

## One complete stroke through `points`; carve = dig open floor, else fill with rock.
func stroke(points: PackedVector2Array, carve: bool = true) -> bool:
	if points.is_empty():
		return false
	ensure_enabled()
	if not _undo.begin(ed, "cave"):
		return false
	var r := radius_px()
	_undo.cover_segment(points[0], points[0], r)
	view.cave.dig(points[0], size, softness, carve)
	for i in range(1, points.size()):
		_segment(points[i - 1], points[i], carve)
	var changed := _undo.commit(I18n.t("Carve cave") if carve else I18n.t("Fill cave"))
	_walls_changed()
	return changed


func _segment(a: Vector2, b: Vector2, carve: bool) -> void:
	_undo.cover_segment(a, b, radius_px())
	if carve:
		view.cave.dig_stroke(a, b, size, softness)
	else:
		view.cave.fill_stroke(a, b, size, softness)


func _walls_changed() -> void:
	if App.is_headless():
		view.refresh_cave_walls()


## Carve (or fill) a polygon, e.g. a room.
func dig_polygon(points: PackedVector2Array, carve: bool = true) -> bool:
	if points.size() < 3:
		return false
	ensure_enabled()
	if not _undo.begin(ed, "cave"):
		return false
	var b := MapGeo.polygon_bounds(points).grow(cell())
	_undo.cover_segment(b.position, b.end, 0.0)
	view.cave.dig_polygon(points, carve)
	var changed := _undo.commit(I18n.t("Carve cave") if carve else I18n.t("Fill cave"))
	_walls_changed()
	return changed


## Everything rock again.
func reset() -> void:
	if not _undo.begin(ed, "cave"):
		return
	_undo.cover_all()
	view.cave.reset()
	_undo.commit(I18n.t("Reset cave"))
	_walls_changed()


## Turn the automatic contour walls into normal walls (doc.walls) and switch the automatic ones
## off. Returns the number of walls created. One undo step.
func bake_walls() -> int:
	if not view.cave.is_configured():
		return 0
	var walls := view.cave.build_walls(str(cave().get("wall_preset", "solid")), "cave-" + Store.new_id().right(6))
	if walls.is_empty():
		App.toast(I18n.t("Nothing is carved yet."), "warning")
		return 0
	ed.hist.begin(I18n.t("Bake cave walls"))
	ed.hist.touch_section("cave")
	var list: Array = []
	for w in walls:
		list.append({"kind": "wall", "item": w})
	ed.add_items(I18n.t("Bake cave walls"), list, false)
	cave()["walls"] = false
	view.update_cave()
	ed.hist.commit()
	ed.rebuild_options()
	App.toast(I18n.t("%d walls created from the cave contour.") % walls.size(), "success")
	return walls.size()

# ---------------------------------------------------------------- input

func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image" or not str(item.get("category", "")) in ["terrain", "texture", "pattern"]:
		return false
	ed.edit_section(I18n.t("Change cave"), "cave", func() -> void: (cave()["floor"] as Dictionary)["asset_id"] = str(item.get("id", "")))
	return true


func on_press(p: Vector2, m: Dictionary) -> void:
	_cur = p
	ensure_enabled()
	if not _undo.begin(ed, "cave"):
		return
	_carve = (mode == "dig") != mod(m, "alt")
	_down = true
	_last = p
	_undo.cover_segment(p, p, radius_px())
	view.cave.dig(p, size, softness, _carve)


func on_move(p: Vector2, _m: Dictionary) -> void:
	_cur = p
	if _down:
		_segment(_last, p, _carve)
		_last = p
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _down:
		_down = false
		_undo.commit(I18n.t("Carve cave") if _carve else I18n.t("Fill cave"))
		_walls_changed()


func cancel() -> bool:
	if _down:
		_down = false
		_undo.abort()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	draw_cursor(ci, Color.WHITE if mode == "dig" else Color(1.0, 0.6, 0.45), 1.0 - softness)

# ---------------------------------------------------------------- options

func _slot_palette(title: String, key: String, fold_key: String) -> Control:
	var pal := EdTexturePalette.create(["terrain", "texture", "pattern"], ["terrain", "pattern"], cave().get(key, {}), func(src: Dictionary) -> void:
		ed.edit_section(I18n.t("Change cave"), "cave", func() -> void: (cave()[key] as Dictionary).merge(src, true)))
	return UI.fold(title, pal, bool(EdForm._fold_state.get(fold_key, false)), func(on: bool) -> void: EdForm._fold_state[fold_key] = on)


func build_options(box: VBoxContainer) -> void:
	opt_chips(box, "mode", [[I18n.t("Carve"), "dig", I18n.t("Add open cave floor")], [I18n.t("Fill"), "fill", I18n.t("Subtract: fill with rock again")]], func() -> void: ed.refresh_hint())
	opt_title(box, I18n.t("Brush"))
	opt_size(box, I18n.t("Size"))
	opt_slider(box, I18n.t("Softness"), "softness", 0.0, 1.0, 0.05, "", true)
	opt_title(box, I18n.t("Cave"))
	var f := section_form("cave", I18n.t("Change cave"), func(path: String) -> void:
		if path == "walls" or path == "wall_preset":
			_walls_changed())
	f.check(I18n.t("Everything else is solid rock"), "solid", I18n.t("Classic dungeon look: only carved areas are open"))
	f.spin(I18n.t("Rock rim"), "rim", 0.0, 3.0, 0.05, I18n.t(" cells"))
	f.slider(I18n.t("Roughness"), "roughness", 0.0, 1.0, 0.05, true)
	f.slider(I18n.t("Inner shadow"), "shade", 0.0, 1.0, 0.05, true)
	f.spin(I18n.t("Outline"), "edge", 0.0, 1.0, 0.01, I18n.t(" cells"))
	f.color(I18n.t("Outline colour"), "edge_color")
	f.title(I18n.t("Vision walls"))
	f.check(I18n.t("Walls follow the contour automatically"), "walls")
	f.option(I18n.t("Blocks like"), "wall_preset", EdForms.wall_preset_items(I18n.t("Nothing")).slice(1))
	box.add_child(f)
	box.add_child(_slot_palette(I18n.t("Floor texture"), "floor", "cave-floor"))
	box.add_child(_slot_palette(I18n.t("Rock texture"), "rock", "cave-rock"))
	box.add_child(UI.flow([
		UI.button(I18n.t("Bake to walls"), "brick-wall", func() -> void: bake_walls(), "", I18n.t("Turn the contour into normal walls that can be edited with the wall tool")),
		UI.button(I18n.t("Reset cave"), "rotate-ccw", func() -> void: reset(), "", I18n.t("Fill everything with rock again")),
	], 6))
	if not bool(cave().get("enabled", false)):
		opt_note(box, I18n.t("The cave layer is switched on with the first stroke."))
