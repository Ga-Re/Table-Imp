class_name MapFitBar
extends PanelContainer
## wave 11 (KEY fitsession): the step bar of "Align map …" — GM only (a Control of the GM window). Signals only, no model
## access: the host (MapFitHost) connects them to a MapFitSession and feeds the state back with sync(session) / setters.
##   row 1  icon · chips "1 Offset · 2 Size · 3 Refine" · Back / Next / Done / Cancel
##   row 2  hint of the step (translated by the session)
##   row 3  grid type (Squares / Hex rows / Hex columns / Isometric) · Aspect lock · Loupe 2× 3× 4× · Show grid ·
##          Two crossings (Size step) · the host's own options (e.g. "Also save on the picture")
##   row 4  (animated) Two crossings: cells between the crossings cols × rows · Free rotation
## Rows wrap (flow containers), so the bar fits the minimum window (1100 × 680 logical) in English and German; the host
## calls fit_width(available width). Fades in / out (show_bar).
## fitsession-fix: the host's options are direct children of row 3 (centred on the row like "Show grid"), and the bar's
## check boxes draw a visible unchecked box (the app theme's default one is near-black on the bar surface) — bar only.

signal step_chosen(step: int)
signal back_pressed
signal next_pressed
signal done_pressed
signal cancel_pressed
signal grid_type_chosen(grid_type: String)
signal aspect_lock_toggled(on: bool)
signal loupe_zoom_chosen(k: int)
signal show_grid_toggled(on: bool)
signal two_crossings_toggled(on: bool)
signal cells_changed(cols: int, rows: int)
signal free_rotation_toggled(on: bool)
signal option_toggled(id: String, on: bool)

const MAX_W := 900.0
const MIN_W := 420.0

var _chips: Array[Button] = []
var _back: Button
var _next: Button
var _done: Button
var _cancel: Button
var _hint: Label
var _type: OptionButton
var _type_box: Control
var _lock: CheckBox
var _zoom: Dictionary = {}   # k → chip
var _grid: CheckBox
var _two: Button
var _two_row: Collapsible
var _cols: SpinBox
var _rows: SpinBox
var _free: CheckBox
var _row3: HFlowContainer
var _opts: Dictionary = {}   # id → CheckBox (children of _row3)
var _tw: Tween
var _syncing := false
var _btns: HBoxContainer
var _embedded := false


func _init() -> void:
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.ACCENT, 1.0, 12.0, 8.0))
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 15
	visible = false
	modulate.a = 0.0
	custom_minimum_size.x = UI.s(MIN_W)
	_build()


func _build() -> void:
	# row 1: steps + buttons
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var steps := UI.hbox([UI.icon_rect("grid-3x3", 18, AppTheme.ACCENT)], 6)
	for i in MapFitSession.STEP_LABELS.size():
		var idx := i
		var c := UI.chip("%d  %s" % [i + 1, tr(MapFitSession.STEP_LABELS[i])], i == 0)
		c.button_group = group
		c.toggled.connect(func(on: bool) -> void:
			if on and not _syncing:
				step_chosen.emit(idx))
		_chips.append(c)
		steps.add_child(c)
	_back = UI.button(tr("Back"), "chevron-left", func() -> void: back_pressed.emit(), "Flat", tr("One step back (⌘Z undoes the last change)"))
	_next = UI.button(tr("Next"), "chevron-right", func() -> void: next_pressed.emit(), "Primary", tr("Next step (Enter)"))
	_next.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_done = UI.button(tr("Done"), "check", func() -> void: done_pressed.emit(), "", tr("Finish the alignment"))
	_cancel = UI.button(tr("Cancel"), "x", func() -> void: cancel_pressed.emit(), "Flat", tr("Cancel – everything goes back (Esc)"))
	_btns = UI.hbox([_back, _next, _done, _cancel], 6)
	_btns.alignment = BoxContainer.ALIGNMENT_END
	_btns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row1 := UI.flow([steps, _btns], 8)
	# row 2: hint
	_hint = UI.label("", "Small")
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# row 3: context
	var types: Array = []
	for t: String in MapFit.GRID_TYPES:
		types.append([tr(MapFit.TYPE_LABELS[t]), t])
	_type = UI.option(types, "square", func(v: Variant) -> void:
		if not _syncing:
			grid_type_chosen.emit(str(v)))
	_type_box = UI.hbox([UI.label(tr("Grid"), "Small"), _type], 4)
	_lock = UI.check(tr("Aspect lock"), true, func(on: bool) -> void:
		if not _syncing:
			aspect_lock_toggled.emit(on))
	_lock.tooltip_text = tr("On: X and Y are scaled together. Refine turns it off when it scales them separately.")
	var zgroup := ButtonGroup.new()
	zgroup.allow_unpress = false
	var zoom_box := UI.hbox([UI.icon_rect("search", 16, AppTheme.MUTED), UI.label(tr("Loupe"), "Small")], 4)
	zoom_box.tooltip_text = tr("Loupe zoom (⌥ + mouse wheel)")
	for k: int in MapLoupe.ZOOMS:
		var kk := k
		var z := UI.chip("%d×" % k, k == MapLoupe.DEFAULT_ZOOM)
		z.button_group = zgroup
		z.tooltip_text = tr("Loupe zoom (⌥ + mouse wheel)")
		z.toggled.connect(func(on: bool) -> void:
			if on and not _syncing:
				loupe_zoom_chosen.emit(kk))
		_zoom[k] = z
		zoom_box.add_child(z)
	_grid = UI.check(tr("Show grid"), true, func(on: bool) -> void:
		if not _syncing:
			show_grid_toggled.emit(on))
	_grid.tooltip_text = tr("The helper grid of the alignment (only you see it; the map's own grid setting is not changed)")
	_two = UI.button(tr("Two crossings"), "crosshair", Callable(), "Flat", tr("Quick fit: mark two crossings of the map's own grid a known number of cells apart"))
	_two.toggle_mode = true
	_two.toggled.connect(func(on: bool) -> void:
		if not _syncing:
			two_crossings_toggled.emit(on))
	_row3 = UI.flow([_type_box, _lock, zoom_box, _grid, _two], 10)
	# row 4: two crossings
	_cols = UI.spin(1, 50, 1, 1)
	_rows = UI.spin(1, 50, 1, 1)
	for sp: SpinBox in [_cols, _rows]:
		sp.custom_minimum_size.x = UI.s(64)
		sp.value_changed.connect(func(_v: float) -> void:
			if not _syncing:
				cells_changed.emit(int(_cols.value), int(_rows.value)))
	_free = UI.check(tr("Free rotation"), false, func(on: bool) -> void:
		if not _syncing:
			free_rotation_toggled.emit(on))
	_free.tooltip_text = tr("Keep the exact angle of the two crossings (for pictures drawn askew). Off: the picture is squared to the grid.")
	var row4 := UI.flow([UI.label(tr("Cells between the crossings"), "Small"), _cols, UI.label("×", ""), _rows, _free], 6)
	_two_row = UI.collapsible(row4, false)
	add_child(UI.vbox([row1, _hint, _row3, _two_row], 6))


# ================================================================ setters (no signals emitted)

## For a host with step buttons of its own (the "Prepare map" window, LibPrepGrid): no Back / Next / Done / Cancel here
## and chips without numbers; `extra` (optional) takes the place of the buttons.
func set_embedded(extra: Control = null) -> void:
	_embedded = true
	for b: Button in [_back, _next, _done, _cancel]:
		b.visible = false
	for i in _chips.size():
		_chips[i].text = tr(MapFitSession.STEP_LABELS[i])
	if extra != null:
		_btns.add_child(extra)


## Width for a host `avail_w` px wide (keeps a margin; MIN_W … MAX_W logical px).
func fit_width(avail_w: float) -> void:
	var w := clampf(avail_w - UI.s(24), minf(UI.s(MIN_W), avail_w), UI.s(MAX_W))
	custom_minimum_size.x = w
	if is_equal_approx(anchor_left, 0.5) and is_equal_approx(anchor_right, 0.5):
		# centred at the top (the host's layout): keep it centred — setting `size` would only move the right edge
		offset_left = -w * 0.5
		offset_right = w * 0.5
	else:
		size.x = w


func set_step(s: int, can_back: bool, can_next: bool) -> void:
	_syncing = true
	for i in _chips.size():
		_chips[i].set_pressed_no_signal(i == s)
	_back.disabled = not can_back
	_next.visible = can_next and not _embedded
	_done.theme_type_variation = "" if can_next else "Primary"
	_two.visible = s == MapFitSession.SIZE
	_lock.visible = s != MapFitSession.OFFSET
	_syncing = false


## Refine (chip 3) available? Otherwise disabled with the reason (English source) as its tooltip.
func set_refine_available(on: bool, reason: String = "") -> void:
	if _chips.size() > 2:
		_chips[2].disabled = not on
		_chips[2].tooltip_text = "" if on else tr(reason)


func set_hint(text: String) -> void:
	_hint.text = text


func set_grid_type(t: String, editable: bool = true, reason: String = "") -> void:
	_syncing = true
	UI.option_select(_type, t)
	_type.disabled = not editable
	_type.tooltip_text = tr(reason) if not reason.is_empty() else ""
	_syncing = false


func set_grid_type_visible(on: bool) -> void:
	_type_box.visible = on


func set_aspect_lock(on: bool, editable: bool = true) -> void:
	_lock.set_pressed_no_signal(on)
	_lock.disabled = not editable


func set_loupe_zoom(k: int) -> void:
	_syncing = true
	for kk: int in _zoom:
		(_zoom[kk] as Button).set_pressed_no_signal(kk == k)
	_syncing = false


func set_show_grid(on: bool) -> void:
	_grid.set_pressed_no_signal(on)


## Two crossings: active (the row unfolds), available (else disabled with the reason).
func set_two_crossings(active: bool, available: bool = true, reason: String = "") -> void:
	_two.set_pressed_no_signal(active)
	_two.disabled = not available
	_two.tooltip_text = tr("Quick fit: mark two crossings of the map's own grid a known number of cells apart") if available else tr(reason)
	if _two_row.is_expanded() != active:
		_two_row.set_expanded(active, is_inside_tree() and is_visible_in_tree())


func set_cells(cols: int, rows: int) -> void:
	_syncing = true
	_cols.set_value_no_signal(cols)
	_rows.set_value_no_signal(rows)
	_syncing = false


func set_free_rotation(on: bool) -> void:
	_free.set_pressed_no_signal(on)


## The host's own options: [{id, label (English), value (bool), tooltip (English, optional)}] → check boxes.
func set_options(list: Array) -> void:
	for old: Variant in _opts.values():
		var oc := old as CheckBox
		if is_instance_valid(oc):
			_row3.remove_child(oc)
			oc.queue_free()
	_opts.clear()
	for o: Variant in list:
		if not (o is Dictionary):
			continue
		var od: Dictionary = o
		var id := str(od.get("id", ""))
		var cb := UI.check(tr(str(od.get("label", id))), bool(od.get("value", false)), func(on: bool) -> void:
			option_toggled.emit(id, on))
		if od.has("tooltip"):
			cb.tooltip_text = tr(str(od["tooltip"]))
		_opts[id] = cb
		_row3.add_child(cb)


func set_option(id: String, on: bool) -> void:
	if _opts.has(id):
		(_opts[id] as CheckBox).set_pressed_no_signal(on)


func option_value(id: String) -> bool:
	return _opts.has(id) and (_opts[id] as CheckBox).button_pressed


## Everything from a session at once (state only; the session is not model data).
func sync(s: MapFitSession) -> void:
	if s == null:
		return
	set_step(s.step, s.can_back(), s.can_next())
	set_refine_available(s.refine_ok(), s.why_no_refine())
	set_hint(s.hint())
	set_aspect_lock(s.aspect_lock, s.step == MapFitSession.SIZE and not s.uniform_only and s.right_angle())
	set_loupe_zoom(s.loupe_zoom)
	set_show_grid(s.show_grid)
	set_two_crossings(s.two_mode, s.two_ok(), s.why_no_two())
	set_cells(s.two_cols, s.two_rows)
	set_free_rotation(s.two_free)


## Fade in / out.
func show_bar(on: bool) -> void:
	if _tw != null and _tw.is_valid():
		_tw.kill()
	if not is_inside_tree():
		visible = on
		modulate.a = 1.0 if on else 0.0
		return
	_tw = create_tween()
	if on:
		if not visible:
			modulate.a = 0.0
		visible = true
		_tw.tween_property(self, "modulate:a", 1.0, 0.15)
	else:
		_tw.tween_property(self, "modulate:a", 0.0, 0.12)
		_tw.tween_callback(func() -> void: visible = false)


## Fade out, then free (the tween belongs to the bar: nothing dangles if the bar's parent goes first).
func fade_out_and_free() -> void:
	if _tw != null and _tw.is_valid():
		_tw.kill()
	if not is_inside_tree():
		queue_free()
		return
	_tw = create_tween()
	_tw.tween_property(self, "modulate:a", 0.0, 0.12)
	_tw.tween_callback(queue_free)


# test / driver access
func chip(i: int) -> Button:
	return _chips[i]


func button(which: String) -> Button:
	return {"back": _back, "next": _next, "done": _done, "cancel": _cancel, "two": _two}.get(which)


func hint_label() -> Label:
	return _hint


func option_box(id: String) -> CheckBox:
	return _opts.get(id) as CheckBox


func check_box(which: String) -> CheckBox:
	return {"lock": _lock, "grid": _grid, "free": _free}.get(which) as CheckBox
