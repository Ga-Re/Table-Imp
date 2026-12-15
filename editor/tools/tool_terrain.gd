extends EdBrushTool
## Terrain brush (Y): paints ground textures that blend softly into each other (splat map with a
## base texture and up to six slots). Modes: paint, flood
## fill, erase (= back to the base texture).
##
## The brush is an airbrush (TerrainAirbrush): a soft round stamp whose paint builds up gradually
## while you drag over an area again or hold the button (Intensity = how fast; 100 % paints at
## once). Shortcuts: [ ] size, ⇧[ ] or { } intensity, ⌥ + wheel size, ⇧ + wheel intensity,
## 0–6 slot, ⌥click picks the slot under the cursor, ESC discards the stroke. One stroke (incl. the
## time the button was held) is one undo step; only the touched 128-texel tiles are stored and
## re-uploaded, so painting stays smooth on very large maps.

const SLOT_SETTING := "editor_terrain_slots"
const BRUSH_SETTING := "editor_terrain_brush"

var slot := 1                    # 0 = base texture, 1..n = slots
var mode := "paint"              # paint | fill | erase
var softness := 0.7              # edge falloff of the brush (0 = hard edge)
var intensity := 0.3             # how fast paint builds up (1 = paints at once)
var strength := 1.0              # flow of the scripted instant paint_stroke() API
var stop_at_walls := true        # flood fill does not cross walls
var _undo := EdMaskUndo.new()
var _air: TerrainAirbrush
var _ticker: TerrainTicker
var _slot_btns: Array[Button] = []
var _slot_lbl: Label
var _pal: EdTexturePalette
var _slot_form: EdForm
var _int_slider: HSlider
var _blend_chips: Array[Button] = []    # [Organic, Smooth]
var _organic_box: Collapsible
var _blend_form: EdForm


func _init_tool() -> void:
	size = 2.0
	var b: Variant = App.get_setting(BRUSH_SETTING, null)
	if b is Dictionary:
		var d: Dictionary = b
		size = clampf(Store.f(d.get("size", size), size), size_min, size_max)
		intensity = clampf(Store.f(d.get("intensity", intensity), intensity), 0.01, 1.0)
		softness = clampf(Store.f(d.get("softness", softness), softness), 0.0, 1.0)


func _remember_brush() -> void:
	var d := {"size": snappedf(size, 0.01), "intensity": snappedf(intensity, 0.01), "softness": snappedf(softness, 0.01)}
	if App.get_setting(BRUSH_SETTING, {}) != d:
		App.set_setting(BRUSH_SETTING, d)


func terrain() -> Dictionary:
	return doc()["terrain"]


func slots() -> Array:
	var t := terrain()
	if not (t.get("slots") is Array):
		t["slots"] = []
	return t["slots"]


## The dictionary of a slot (0 = base).
func slot_dict(i: int) -> Dictionary:
	if i <= 0:
		return terrain().get("base", {})
	var s := slots()
	return s[i - 1] if i - 1 < s.size() else {}


func activate() -> void:
	slot = clampi(slot, 0, slots().size())


func deactivate() -> void:
	super.deactivate()
	_remember_brush()


func hint() -> String:
	match mode:
		"fill":
			return I18n.t("Click fills the connected area with the selected texture · ⌥click picks the texture under the cursor")
		"erase":
			return I18n.t("Hold and drag to fade back to the base texture · [ ] size · ⇧[ ] intensity · ESC discards the stroke")
	return I18n.t("Hold and drag to build up the texture · [ ] size · ⇧[ ] intensity · 0–6 slot · ⌥click picks · ESC discards the stroke")


## Switch the terrain layer on (first use on a map). With a background image the base stays
## transparent so the image is not covered.
func ensure_enabled() -> void:
	var t := terrain()
	if bool(t.get("enabled", false)):
		return
	var remembered: Variant = App.get_setting(SLOT_SETTING, null)
	if remembered is Dictionary and (remembered as Dictionary).get("slots") is Array and str(t.get("file", "")).is_empty():
		t["base"] = Model.fill(((remembered as Dictionary).get("base", {}) as Dictionary).duplicate(true), Model.terrain_slot())
		var list: Array = []
		for s: Variant in (remembered as Dictionary)["slots"]:
			if s is Dictionary and list.size() < Model.TERRAIN_SLOTS:
				list.append(Model.fill((s as Dictionary).duplicate(true), Model.terrain_slot()))
		if not list.is_empty():
			t["slots"] = list
	if not (doc().get("images", []) as Array).is_empty():
		t["base"] = Model.terrain_slot("")
	EdMaskUndo.enable(ed, "terrain", I18n.t("Enable terrain"))
	slot = clampi(slot, 0, slots().size())
	ed.rebuild_options()


func _effective_slot() -> int:
	return 0 if mode == "erase" else slot

# ---------------------------------------------------------------- public operations (tests)

## One complete brush stroke through `points` (one undo step).
func paint_stroke(points: PackedVector2Array, p_slot: int = -1) -> bool:
	if points.is_empty():
		return false
	ensure_enabled()
	var s := _effective_slot() if p_slot < 0 else p_slot
	if not _undo.begin(ed, "terrain"):
		return false
	var r := radius_px()
	_undo.cover_segment(points[0], points[0], r)
	view.terrain.paint(points[0], s, size, softness, strength)
	for i in range(1, points.size()):
		_undo.cover_segment(points[i - 1], points[i], r)
		view.terrain.paint_stroke(points[i - 1], points[i], s, size, softness, strength)
	return _undo.commit(I18n.t("Paint terrain"))


## Flood fill from a map position. Returns the number of filled cells of the coarse grid.
func flood(p: Vector2, p_slot: int = -1) -> int:
	ensure_enabled()
	if not _undo.begin(ed, "terrain"):
		return 0
	_undo.cover_all()
	var n := view.terrain.flood_fill(p, slot if p_slot < 0 else p_slot, Callable(view, "is_move_blocked") if stop_at_walls else Callable())
	_undo.commit(I18n.t("Fill terrain"))
	return n


## Whole map = one slot (0 = clear back to the base texture).
func fill_all(p_slot: int) -> void:
	ensure_enabled()
	if not _undo.begin(ed, "terrain"):
		return
	_undo.cover_all()
	view.terrain.fill_slot(p_slot)
	_undo.commit(I18n.t("Fill terrain") if p_slot > 0 else I18n.t("Clear terrain"))


## Fill a polygon (e.g. a selected floor shape outline) with a slot.
func fill_polygon(points: PackedVector2Array, p_slot: int, feather_cells: float = 0.25) -> void:
	if points.size() < 3:
		return
	ensure_enabled()
	if not _undo.begin(ed, "terrain"):
		return
	var b := MapGeo.polygon_bounds(points).grow((feather_cells * 4.0 + 1.0) * cell())
	_undo.cover_segment(b.position, b.end, 0.0)
	view.terrain.fill_polygon(points, p_slot, feather_cells)
	_undo.commit(I18n.t("Fill terrain"))


## Change the texture of a slot (0 = base): src = {asset_id} or {asset_id: "", builtin}.
func set_slot_texture(i: int, src: Dictionary) -> void:
	if slot_dict(i).is_empty():
		return
	ed.edit_section(I18n.t("Change terrain texture"), "terrain", func() -> void:
		slot_dict(i).merge(src, true))
	_remember_slots()


## Add a texture slot (up to Model.TERRAIN_SLOTS). Returns its number, 0 if all are used.
func add_slot(src: Dictionary = {}) -> int:
	if slots().size() >= Model.TERRAIN_SLOTS:
		App.toast(I18n.t("All %d texture slots are in use — change the texture of an existing slot instead.") % Model.TERRAIN_SLOTS, "warning")
		return 0
	var used := {}
	for s: Variant in slots():
		used[str((s as Dictionary).get("builtin", ""))] = true
	var d := Model.terrain_slot("grass")
	for key in MapTextures.keys("terrain"):
		if not used.has(key) and key != str(terrain().get("base", {}).get("builtin", "")):
			d["builtin"] = key
			break
	d.merge(src, true)
	ed.edit_section(I18n.t("Add terrain texture"), "terrain", func() -> void: slots().append(d))
	slot = slots().size()
	_remember_slots()
	ed.rebuild_options()
	return slot


func _remember_slots() -> void:
	App.set_setting(SLOT_SETTING, {"base": (terrain().get("base", {}) as Dictionary).duplicate(true), "slots": slots().duplicate(true)})


func set_slot(i: int) -> void:
	var was := _effective_slot()
	slot = clampi(i, 0, slots().size())
	if mode == "erase":
		mode = "paint"
		ed.rebuild_options()
	else:
		_sync_slot_ui()
	if _down and _effective_slot() != was:
		_switch_stroke_slot()
	redraw()


## The slot changed while the button is held (0–6 key): the stroke so far is committed (one undo
## step) and painting continues with the new slot from the cursor position.
func _switch_stroke_slot() -> void:
	var p := _cur
	_finish_stroke()
	if _start_stroke(p):
		_run_ticker(true)

# ---------------------------------------------------------------- input

func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image" or not str(item.get("category", "")) in ["terrain", "texture", "pattern"]:
		return false
	set_slot_texture(slot, {"asset_id": str(item.get("id", ""))})
	return true


func on_press(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if mod(m, "alt"):
		if view.terrain.is_configured():
			set_slot(view.terrain.dominant_at(p))
			ed.rebuild_options()
		return
	if mode == "fill":
		flood(p)
		return
	if _start_stroke(p):
		_run_ticker(true)


func on_move(p: Vector2, _m: Dictionary) -> void:
	_cur = p
	if _down and _air != null:
		_air.move_to(p)
	redraw()


## Per frame while the button is held (TerrainTicker): paint along the new path and build up.
func tick(dt: float) -> void:
	if not _down or _air == null:
		_run_ticker(false)
		return
	if not ed.is_visible_in_tree():
		on_release(_cur, {})
		return
	_air.tick(dt)


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _down:
		_finish_stroke()


## ESC / ⌘Z / tool switch: discard the stroke in progress. When the editor is being hidden (view
## change, window switch) the stroke is committed instead, so the paint is not lost.
func cancel() -> bool:
	_run_ticker(false)
	if _down and ed != null and not ed.is_visible_in_tree():
		_finish_stroke()
		return true
	if _down:
		_down = false
		if _air != null:
			_air.abort()
			_air = null
		_undo.abort()
		return true
	return false


func _start_stroke(p: Vector2) -> bool:
	ensure_enabled()
	if not _undo.begin(ed, "terrain"):
		return false
	_air = view.terrain.airbrush(_effective_slot())
	_air.radius_px = radius_px()
	_air.softness = softness
	_air.intensity = intensity
	_air.before_dab = _cover
	if not _air.begin(p):
		_air = null
		_undo.abort()
		return false
	_down = true
	_last = p
	return true


func _cover(c: Vector2, r: float) -> void:
	_undo.cover_segment(c, c, r)


func _finish_stroke() -> bool:
	_run_ticker(false)
	_down = false
	if _air != null:
		_air.finish()
		_air = null
	var ok := _undo.commit(I18n.t("Erase terrain") if mode == "erase" else I18n.t("Paint terrain"))
	_remember_brush()
	return ok


func _run_ticker(on: bool) -> void:
	if on and (_ticker == null or not is_instance_valid(_ticker)):
		_ticker = TerrainTicker.new()
		_ticker.on_tick = tick
		ed.add_child(_ticker)
	if _ticker != null and is_instance_valid(_ticker):
		_ticker.run(on)


## Scripted airbrush stroke (tests, demos): press at points[0], follow the polyline at constant
## speed for `duration_s` seconds at `fps` frames per second (a single point = holding still),
## release. Uses the tool's size / intensity / softness. True if it changed the splat.
func simulate_stroke(points: PackedVector2Array, duration_s: float, fps: float = 60.0) -> bool:
	if points.is_empty() or not _start_stroke(points[0]):
		return false
	var total := 0.0
	for i in range(1, points.size()):
		total += points[i - 1].distance_to(points[i])
	var frames := maxi(1, roundi(duration_s * fps))
	for f in range(1, frames + 1):
		if total > 0.0:
			_air.move_to(_point_at(points, total * float(f) / float(frames)))
		_air.tick(1.0 / fps)
	return _finish_stroke()


static func _point_at(points: PackedVector2Array, dist: float) -> Vector2:
	for i in range(1, points.size()):
		var seg := points[i - 1].distance_to(points[i])
		if dist <= seg and seg > 0.0:
			return points[i - 1].lerp(points[i], dist / seg)
		dist -= seg
	return points[points.size() - 1]


## Change the intensity by `dir` steps (fine steps below 10 %).
func step_intensity(dir: int, coarse: float = 0.1) -> void:
	var st := coarse
	if intensity < 0.099 or (dir < 0 and intensity <= 0.101):
		st = 0.02
	set_intensity(snappedf(intensity + st * dir, 0.01))


func set_intensity(v: float) -> void:
	intensity = clampf(v, 0.01, 1.0)
	if _air != null:
		_air.intensity = intensity
	if _int_slider != null and is_instance_valid(_int_slider):
		_int_slider.set_value_no_signal(intensity)
		_int_slider.value_changed.emit(intensity)
	redraw()


func set_size(v: float) -> void:
	super.set_size(v)
	if _air != null:
		_air.radius_px = radius_px()


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if not mod(m, "cmd"):
		var dir := bracket_dir(e)
		if dir != 0 and (mod(m, "shift") or is_brace(e)):
			step_intensity(dir)
			return true
		if dir != 0:
			step_size(dir)
			return true
	if not mod(m, "cmd") and not mod(m, "shift") and not mod(m, "alt") and e.keycode >= KEY_0 and e.keycode <= KEY_6:
		var n := int(e.keycode - KEY_0)
		if n <= slots().size():
			set_slot(n)
			return true
	return super.on_key(e, m)


func on_wheel(dir: int, m: Dictionary) -> bool:
	if mod(m, "shift") and not mod(m, "alt"):
		step_intensity(dir, 0.05)
		return true
	return super.on_wheel(dir, m)


func draw(ci: MapDrawNode) -> void:
	if mode == "fill":
		draw_handle(ci, _cur, AppTheme.ACCENT, 4.0)
		return
	var col := Color.WHITE if mode != "erase" else Color(1.0, 0.55, 0.5)
	# falloff preview: faint discs that fade towards the rim (stronger = higher intensity)
	var r := radius_px()
	var inner := 1.0 - maxf(0.05, softness)
	var a := 0.07 + 0.14 * intensity
	for i in 4:
		var t := float(i) / 4.0
		ci.draw_circle(_cur, r * lerpf(1.0, inner, t), Color(col, a * (0.35 + 0.65 * t) / 2.2))
	draw_cursor(ci, col, inner)

# ---------------------------------------------------------------- options

func _slot_button(i: int, group: ButtonGroup) -> Button:
	var b := Button.new()
	b.theme_type_variation = "Tool"
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.expand_icon = true
	b.custom_minimum_size = UI.sv(44, 44)
	b.add_theme_constant_override("icon_max_width", UI.s(34))
	var src := slot_dict(i)
	b.icon = EdTexturePalette.swatch(src, EdTexturePalette.icon_to.bind(b, ""))
	b.self_modulate = Color.WHITE
	b.tooltip_text = "%s · %s  (%d)" % [I18n.t("Base") if i == 0 else I18n.t("Slot %d") % i, EdTexturePalette.source_name(src), i]
	b.set_pressed_no_signal(i == slot)
	b.pressed.connect(func() -> void: set_slot(i))
	return b


func _sync_slot_ui() -> void:
	for i in _slot_btns.size():
		if is_instance_valid(_slot_btns[i]):
			_slot_btns[i].set_pressed_no_signal(i == slot)
	if _slot_lbl != null and is_instance_valid(_slot_lbl):
		_slot_lbl.text = "%s  ·  %s" % [I18n.t("Base texture") if slot == 0 else I18n.t("Slot %d") % slot, EdTexturePalette.source_name(slot_dict(slot))]
	if _pal != null and is_instance_valid(_pal):
		if _pal.allow_none != (slot == 0):
			_pal.allow_none = slot == 0
			_pal._current = slot_dict(slot)
			_pal.refresh()
		_pal.set_current(slot_dict(slot))
	if _slot_form != null and is_instance_valid(_slot_form):
		_slot_form.refresh()


func _blend() -> float:
	return clampf(Store.f(terrain().get("blend", 0.6), 0.6), 0.0, 1.0)


## Smooth (linear) or organic (height) blending of the whole map, one undo step.
func set_smooth_blending(on: bool) -> void:
	if on == (_blend() <= 0.0):
		return
	var t := terrain()
	var organic := clampf(Store.f(t.get("blend_organic", 0.6), 0.6), 0.05, 1.0)
	if on and _blend() > 0.0:
		organic = _blend()
	ed.edit_section(I18n.t("Change terrain"), "terrain", func() -> void:
		terrain()["blend_organic"] = organic
		terrain()["blend"] = 0.0 if on else organic)
	_sync_blend_ui()


func _sync_blend_ui() -> void:
	var smooth := _blend() <= 0.0
	for i in _blend_chips.size():
		if is_instance_valid(_blend_chips[i]):
			_blend_chips[i].set_pressed_no_signal(smooth == (i == 1))
	if _organic_box != null and is_instance_valid(_organic_box):
		_organic_box.expanded = not smooth
	if _blend_form != null and is_instance_valid(_blend_form):
		_blend_form.refresh()


func on_doc_changed() -> void:
	# undo / redo may have changed the slot list
	if _slot_btns.size() != slots().size() + 1:
		slot = clampi(slot, 0, slots().size())
		ed.rebuild_options.call_deferred()
	else:
		_sync_slot_ui()
	_sync_blend_ui()


func build_options(box: VBoxContainer) -> void:
	opt_chips(box, "mode", [[I18n.t("Paint"), "paint"], [I18n.t("Fill"), "fill", I18n.t("Flood fill the connected area")], [I18n.t("Erase"), "erase", I18n.t("Back to the base texture")]])
	opt_title(box, I18n.t("Textures"))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 4)
	_slot_btns.clear()
	for i in slots().size() + 1:
		var b := _slot_button(i, group)
		_slot_btns.append(b)
		flow.add_child(b)
	if slots().size() < Model.TERRAIN_SLOTS:
		var add := UI.icon_button("plus", I18n.t("Add a texture slot (up to 6)"), func() -> void: add_slot())
		add.custom_minimum_size = UI.sv(44, 44)
		flow.add_child(add)
	box.add_child(flow)
	_slot_lbl = UI.label("", "Small")
	_slot_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_slot_lbl.clip_text = true
	box.add_child(_slot_lbl)
	var tex_box := UI.vbox([], 6)
	_pal = EdTexturePalette.create(["terrain", "texture", "pattern"], ["terrain", "pattern"], slot_dict(slot), func(src: Dictionary) -> void:
		set_slot_texture(slot, src)
		ed.rebuild_options.call_deferred(), true)
	tex_box.add_child(_pal)
	_slot_form = EdForm.new()
	_slot_form.getter = func(path: String) -> Variant: return EdForm.get_value(slot_dict(slot), path)
	_slot_form.setter = func(path: String, value: Variant) -> void:
		ed.edit_section(I18n.t("Change terrain texture"), "terrain", func() -> void: EdForm.set_value(slot_dict(slot), path, value), "terrain-slot:" + path)
		_remember_slots()
	_slot_form.spin(I18n.t("Tile size"), "tile_cells", 0.0, 60.0, 0.25, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural size of the texture")
	_slot_form.color(I18n.t("Tint"), "tint")
	tex_box.add_child(_slot_form)
	box.add_child(UI.fold(I18n.t("Texture of the selected slot"), tex_box, EdForm._fold_state.get("terrain-tex", false), func(on: bool) -> void: EdForm._fold_state["terrain-tex"] = on))
	opt_title(box, I18n.t("Brush"))
	opt_size(box, I18n.t("Size"))
	_int_slider = opt_slider(box, I18n.t("Intensity"), "intensity", 0.01, 1.0, 0.01, "", true)
	_int_slider.tooltip_text = I18n.t("How fast the texture appears while you hold the mouse button. Low values build up gradually; 100 % paints at once.")
	var soft_sl := opt_slider(box, I18n.t("Softness"), "softness", 0.0, 1.0, 0.05, "", true)
	soft_sl.tooltip_text = I18n.t("Edge falloff of the brush: 0 = hard edge, 100 % = fades out from the centre")
	box.add_child(UI.check(I18n.t("Fill stops at walls"), stop_at_walls, func(on: bool) -> void: stop_at_walls = on))
	opt_note(box, I18n.t("Paint builds up the longer you hold the button: a quick swipe is faint, a slow drag or a second pass is stronger. [ ] size · ⇧[ ] or { } intensity · ⌥ + wheel size · ⇧ + wheel intensity"))
	opt_title(box, I18n.t("Whole map"))
	var smooth := _blend() <= 0.0
	# two visible chips instead of a check box: the theme draws an unchecked box almost invisibly
	var blend_group := ButtonGroup.new()
	_blend_chips.clear()
	for it: Array in [[I18n.t("Organic"), false, I18n.t("The edges break up along the texture (Dungeondraft terrain textures use their height map). Low paint stays hidden until it builds up.")],
			[I18n.t("Smooth"), true, I18n.t("The textures cross-fade evenly; even a little paint shows.")]]:
		var on: bool = it[1]
		var chip := UI.chip(str(it[0]), smooth == on)
		chip.button_group = blend_group
		chip.tooltip_text = str(it[2])
		chip.pressed.connect(func() -> void: set_smooth_blending(on))
		_blend_chips.append(chip)
	box.add_child(UI.form_row(I18n.t("Blending"), UI.flow(_blend_chips, 4), 92))
	_blend_form = section_form("terrain", I18n.t("Change terrain"), func(_path: String) -> void: terrain()["blend_organic"] = _blend())
	_blend_form.slider(I18n.t("Edge break-up"), "blend", 0.05, 1.0, 0.05, true).tooltip_text = I18n.t("How strongly the edges break up along the texture")
	_organic_box = UI.collapsible(_blend_form, not smooth)
	box.add_child(_organic_box)
	box.add_child(UI.flow([
		UI.button(I18n.t("Fill map with slot"), "paintbrush", func() -> void: fill_all(slot), "", I18n.t("Paint the whole map with the selected texture")),
		UI.button(I18n.t("Clear terrain"), "eraser", func() -> void: fill_all(0), "", I18n.t("Remove all paint (back to the base texture)")),
	], 6))
	if not bool(terrain().get("enabled", false)):
		opt_note(box, I18n.t("The terrain layer is switched on with the first stroke. On maps with a background image the base stays transparent."))
	_sync_slot_ui()
