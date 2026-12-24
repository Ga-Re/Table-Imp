class_name LibPrepMask
extends LibPrepStep
## What the steps "Zones" and "Ground" of "Prepare map" share: a mask of the picture is painted with Select, Brush, Polygon,
## Magic wand and Eraser. The subclass says which mask and layer (mask(), layer()), what its values mean (tint_of(),
## last_number()) and builds the panel. A value is what stands in R of the mask; 0 = nothing (Eraser).
##
## Select and Magic wand make a SELECTION, choose(value) gives it that value. Brush and Polygon paint with `kind`.
## Every change is one step of the window's history.

const KEY_OF := {"select": KEY_V, "brush": KEY_B, "polygon": KEY_P, "wand": KEY_W, "eraser": KEY_E}

## Brush radius in cells and wand tolerance: kept while the app runs, the same in all steps.
static var opts := {"size": 0.5, "tolerance": 30.0}

## The value Brush and Polygon paint with.
var kind := 1
## …and what it becomes when nothing else is chosen.
var first_kind := 1
## The selected area (ZoneOps; {} = none) and where the wand was put on (px of `small`, INF = no wand selection).
var selection: Dictionary = {}
var wand_at := Vector2.INF
var small: Image                     # the picture for the wand

var _has := false                    # anything painted (as of the last _recount)
var _counted := false
var _before: Image                   # the mask before the running stroke
var _stroke := Rect2i()
var _last := Vector2.ZERO
var _cur := Vector2.INF
var _poly: PackedVector2Array = []   # map px
var _count_gen := 0
var _wand_busy := false
var _wand_again := false

# ================================================================ for the subclass

func mask() -> Image:
	return null


func layer() -> ZoneMaskLayer:
	return null


## Highest number key that means something.
func last_number() -> int:
	return 0


func tint_of(_value: int) -> Color:
	return Color.WHITE


## Is anything set in the mask?
func any_set() -> bool:
	return false


## English names of the undo steps: "set" | "paint" | "erase".
func step_name(_what: String) -> String:
	return ""


## What else belongs to an undo step.
func extra() -> Dictionary:
	return {}


func put_extra(_state: Dictionary) -> void:
	pass


## The mask changed a moment ago (panel, check list).
func _count() -> void:
	pass


## The list with the values (part of the panel that is swapped when the selection changes).
func _kind_list() -> Control:
	return null


func leave() -> void:
	_finish_drawn()
	cancel_gesture()
	select({})


## Another step, another tool or Done while an outline is open: it is closed, not thrown away (Esc does that).
func _finish_drawn() -> void:
	if _poly.size() > 2:
		_close_polygon()


func dirty() -> bool:
	return _poly.size() > 2


func filled() -> bool:
	return _has if _counted else any_set()


# ================================================================ tools

func tools() -> Array:
	var out: Array = []
	for d: Array in [["select", I18n.t("Select##rail"), "mouse-pointer-2"], ["brush", I18n.t("Brush##rail"), "brush"], ["polygon", I18n.t("Polygon"), "pentagon"],
			["wand", I18n.t("Magic wand"), "wand-sparkles"], ["eraser", I18n.t("Eraser"), "eraser"]]:
		var k := OS.get_keycode_string(KEY_OF[d[0]])
		out.append({"id": d[0], "label": d[1], "icon": d[2], "key": k, "tooltip": "%s (%s)" % [d[1], k]})
	return out


func set_tool(id: String) -> void:
	_finish_drawn()
	super(id)
	if not _selects():
		select({})
		if kind == 0:
			kind = first_kind


func _selects() -> bool:
	return tool in ["select", "wand"]


# ================================================================ mask changes (one undo step each)

func _begin() -> void:
	_before = mask().duplicate()
	_stroke = Rect2i()


func _painted(r: Rect2i) -> void:
	if not r.has_area():
		return
	_stroke = r if not _stroke.has_area() else _stroke.merge(r)
	layer().mark_dirty(r)


## Takes what was painted since _begin() into the history. state: extra() after it ({} = as it is).
func _commit(label: String, state: Dictionary = {}, auto: bool = false) -> void:
	var r := _stroke.intersection(Rect2i(Vector2i.ZERO, mask().get_size()))
	var old := _before
	_before = null
	_stroke = Rect2i()
	var was := extra()
	if not state.is_empty():
		put_extra(state)
	var now := extra()
	if not r.has_area():
		return
	var a := old.get_region(r).get_data()
	var b := mask().get_region(r).get_data()
	if a == b:
		return
	var pa := a.compress(FileAccess.COMPRESSION_ZSTD)
	var pb := b.compress(FileAccess.COMPRESSION_ZSTD)
	dlg.commit(label, _restore.bind(r, pb, a.size(), now), _restore.bind(r, pa, a.size(), was), pa.size() + pb.size(), auto)
	_recount()


func _restore(r: Rect2i, packed: PackedByteArray, bytes: int, state: Dictionary) -> void:
	select({})
	put_extra(state)
	var part := Image.create_from_data(r.size.x, r.size.y, false, Image.FORMAT_RGB8, packed.decompress(bytes, FileAccess.COMPRESSION_ZSTD))
	mask().blit_rect(part, Rect2i(Vector2i.ZERO, r.size), r.position)
	layer().mark_dirty(r)
	_recount()


## Replace the whole mask (same size) as one step.
func _set_mask(label: String, to: Image, state: Dictionary, auto: bool = false) -> void:
	_begin()
	mask().blit_rect(to, Rect2i(Vector2i.ZERO, to.get_size()), Vector2i.ZERO)
	_painted(Rect2i(Vector2i.ZERO, to.get_size()))
	_commit(label, state, auto)


## _count() follows a moment after the last change.
func _recount() -> void:
	_has = any_set()
	_counted = true
	_count_gen += 1
	var gen := _count_gen
	if not dlg.is_inside_tree():
		_count()
		return
	dlg.get_tree().create_timer(0.15).timeout.connect(func() -> void:
		if gen == _count_gen and is_instance_valid(dlg) and dlg.is_inside_tree():
			_count())


# ================================================================ selection

func select(area: Dictionary) -> void:
	selection = area
	if area.is_empty():
		wand_at = Vector2.INF
	if layer() != null:
		layer().select(area)


func _pick(pos: Vector2) -> void:
	var t := dlg.to_texel(pos)
	wand_at = Vector2.INF
	select(ZoneOps.area_at(mask(), t) if Rect2i(Vector2i.ZERO, mask().get_size()).has_point(Vector2i(t.floor())) else {})


## A number key was pressed (0 … last_number()).
func choose_number(n: int) -> void:
	choose(n)


## A value was chosen (panel row, number key).
func choose(k: int) -> void:
	if _selects():
		if selection.is_empty():
			return
		_begin()
		_painted(ZoneOps.set_area(mask(), selection, k, false))
		_commit(step_name("set"))
		selection["kind"] = k
		selection["unsure"] = false
	elif k == 0:
		return
	kind = k if k != 0 else kind
	dlg.refresh_panel()


## A ready area may reach into what the user set already: that stays out.
func _only_unset(area: Dictionary) -> Dictionary:
	if area.is_empty():
		return area
	var size := mask().get_size()
	var kinds := mask().duplicate() as Image
	kinds.convert(Image.FORMAT_R8)
	var d := kinds.get_data()
	var out := PackedByteArray()
	out.resize(size.x * size.y)
	var rows: PackedInt32Array = area["rows"]
	for i in range(0, rows.size(), 3):
		var y := rows[i] * size.x
		for x in range(y + rows[i + 1], y + rows[i + 2]):
			if d[x] == 0:
				out[x] = 1
	return ZoneOps.area_from_bytes(out, size)


# ================================================================ magic wand (worker, newest tolerance wins)

func _wand(pos: Vector2) -> void:
	if small == null:
		return
	var p := dlg.to_orig(pos) / dlg.orig
	if not Rect2(0, 0, 1, 1).has_point(p):
		select({})
		dlg.refresh_panel()
		return
	wand_at = p * Vector2(small.get_size())
	_run_wand()


func _run_wand() -> void:
	if _wand_busy:
		_wand_again = true
		return
	_wand_busy = true
	_wand_again = false
	var at := wand_at
	var tol := float(opts["tolerance"])
	var pic := small
	var ref: WeakRef = weakref(self)
	Store.spawn(func() -> void:
		var area := ZoneOps.wand(pic, at, tol)
		(func() -> void:
			var me: LibPrepMask = ref.get_ref()
			if me != null and is_instance_valid(me.dlg):
				me._wand_done(at, area)).call_deferred(), "Magic wand", true)


func _wand_done(at: Vector2, area: Dictionary) -> void:
	_wand_busy = false
	if wand_at == Vector2.INF or tool != "wand" or dlg.current() != self:
		return
	if at == wand_at:
		# the wand area in texels of the mask, so that the panel's share and the outline fit
		var a := ZoneOps.scaled_area(area, mask().get_size()) if not area.is_empty() else {}
		if not a.is_empty():
			a["kind"] = -1               # a colour, nothing set yet: no value is marked in the panel
		select(a)
		wand_at = at
		dlg.swap_part(_kind_list())  # the tolerance slider may be in the user's hand
		dlg.refresh()
	if _wand_again or at != wand_at:
		_run_wand()


# ================================================================ input

func _radius() -> float:
	return float(opts["size"]) * LibPrepareDialog.CELL


func _paint(a: Vector2, b: Vector2) -> void:
	var ta := dlg.to_texel(a)
	var per := dlg.to_texel(a + Vector2(_radius(), 0)).distance_to(ta)
	_painted(ZoneOps.paint_capsule(mask(), ta, dlg.to_texel(b), per, kind if tool == "brush" else 0))


func press(pos: Vector2, e: InputEventMouseButton) -> void:
	_cur = pos
	match tool:
		"select":
			_pick(pos)
			dlg.refresh_panel()
		"wand":
			_wand(pos)
		"brush", "eraser":
			_begin()
			_last = pos
			_paint(pos, pos)
		"polygon":
			if _poly.size() >= 3 and (e.double_click or pos.distance_to(_poly[0]) < 10.0 * dlg.px()):
				_close_polygon()
			elif _poly.is_empty() or _poly[-1].distance_to(pos) > dlg.px():
				_poly.append(pos)


func motion(pos: Vector2, _e: InputEventMouseMotion) -> void:
	_cur = pos
	if _before != null and tool in ["brush", "eraser"]:
		_paint(_last, pos)
		_last = pos


func release(pos: Vector2, _e: InputEventMouseButton) -> void:
	if _before != null and tool in ["brush", "eraser"]:
		_paint(_last, pos)
		_commit(step_name("paint" if tool == "brush" else "erase"))


func pointer_left() -> void:
	if _before == null:
		_cur = Vector2.INF


func _close_polygon() -> void:
	var pts := PackedVector2Array()
	for p in _poly:
		pts.append(dlg.to_texel(p))
	_poly.clear()
	_begin()
	_painted(ZoneOps.paint_polygon(mask(), pts, kind))
	_commit(step_name("paint"))


func alt_wheel(dir: int) -> bool:
	if not tool in ["brush", "eraser"]:
		return false
	_step_size(dir)
	return true


func _step_size(dir: int) -> void:
	var s := float(opts["size"])
	opts["size"] = clampf(snappedf(s + dir * (0.05 if s < 0.5 else (0.1 if s < 1.5 else 0.25)), 0.05), 0.1, 6.0)
	dlg.refresh_panel()


func key(e: InputEventKey) -> bool:
	var dir := EdBrushTool.bracket_dir(e)
	if dir != 0 and tool in ["brush", "eraser"]:
		_step_size(dir)
		return true
	if e.keycode == KEY_BACKSPACE and not _poly.is_empty():
		_poly.resize(_poly.size() - 1)
		return true
	if e.alt_pressed or e.shift_pressed or UI.cmd_pressed(e) or e.echo:
		return false
	var n := e.keycode - KEY_0 if e.keycode >= KEY_0 and e.keycode <= KEY_9 else e.keycode - KEY_KP_0
	if n >= 0 and n <= last_number() and tool != "eraser" and _before == null:
		choose_number(n)
		return true
	return false


func enter_key() -> bool:
	if _poly.size() < 3:
		return not _poly.is_empty()
	_close_polygon()
	return true


func cancel_gesture() -> bool:
	if not _poly.is_empty():
		_poly.clear()
		return true
	if _before == null:
		return false
	if _stroke.has_area():
		var r := _stroke.intersection(Rect2i(Vector2i.ZERO, mask().get_size()))
		mask().blit_rect(_before, r, r.position)
		layer().mark_dirty(r)
	_before = null
	_stroke = Rect2i()
	return true


func drop_selection() -> bool:
	if selection.is_empty():
		return false
	select({})
	dlg.refresh_panel()
	return true


func can_undo() -> bool:
	return not _poly.is_empty()


## ⌘Z while drawing a polygon takes the last corner back.
func undo() -> bool:
	if not _poly.is_empty():
		_poly.resize(_poly.size() - 1)
		return true
	return cancel_gesture()


func draw(ci: MapDrawNode, p_px: float) -> void:
	var dark := Color(0, 0, 0, 0.65)
	if tool in ["brush", "eraser"] and _cur.is_finite() and (_before != null or dlg.pointer_on_map()):
		var ring: Color = Color.WHITE if tool == "eraser" else tint_of(kind).lightened(0.35)
		ci.draw_arc(_cur, _radius(), 0.0, TAU, 64, dark, 3.6 * p_px, true)
		ci.draw_arc(_cur, _radius(), 0.0, TAU, 64, ring, 1.6 * p_px, true)
	if _poly.is_empty():
		return
	var line := _poly.duplicate()
	if _cur.is_finite():
		line.append(_cur)
	if line.size() > 1:
		ci.draw_polyline(line, dark, 4.0 * p_px, true)
		ci.draw_polyline(line, on_map(AppTheme.ACCENT), 2.0 * p_px, true)
	if _poly.size() >= 2 and _cur.is_finite():
		ci.draw_dashed_line(_cur, _poly[0], Color(on_map(AppTheme.ACCENT), 0.7), 1.5 * p_px, 6.0 * p_px)
	for i in _poly.size():
		var r := (6.0 if i == 0 and _poly.size() >= 3 else 4.0) * p_px
		ci.draw_circle(_poly[i], r, dark)
		ci.draw_circle(_poly[i], r * 0.7, on_map(AppTheme.ACCENT))


# ================================================================ panel

func _small(text: String) -> Label:
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _note(icon: String, text: String) -> Control:
	var i := UI.icon_rect(icon, 16, AppTheme.WARNING if icon == "triangle-alert" else AppTheme.MUTED)
	i.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var l := _small(text)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := UI.panel(UI.margin(UI.hbox([i, l], 8), 8), "Inset")
	box.name = "Note"
	return box


func _grow(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


func _swatch_of(tint: Color, empty: bool, px: float) -> Control:
	return LibGroundsPanel.swatch(tint, empty, px)


## Size (brush, eraser) or tolerance (wand) of the active tool; null for the others.
func _tool_form() -> EdForm:
	if not tool in ["brush", "eraser", "wand"]:
		return null
	var form := EdForm.new().bind_dict(opts, func(path: String) -> void:
		if path == "tolerance" and wand_at != Vector2.INF:
			_run_wand()
		dlg.refresh())
	form.name = "ToolOptions"
	form.label_width = 76.0
	if tool == "wand":
		form.slider(I18n.t("Tolerance"), "tolerance", 5.0, 80.0, 1.0)
	else:
		form.slider(I18n.t("Size"), "size", 0.1, 6.0, 0.05)
	return form


## "Selected: 12 % of the map" ("" = no selection).
func _share_text() -> String:
	if selection.is_empty():
		return ""
	var share := float(selection["share"]) * 100.0
	return I18n.t("Selected: %s of the map") % (("%d %%" % roundi(share)) if share >= 1.0 else I18n.t("less than 1 %"))
