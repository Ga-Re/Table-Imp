class_name QuickBar
extends PanelContainer
## The floating quick bar of a map canvas (map editor, scene editor, play view): VIEW-only switches
## that are never written into the map document.
##
##   Grid · Snap · Animation   │   Select · Pan · Fit
##
##   var qb := QuickBar.new().setup({
##       "grid": func(on: bool) -> void: …,   "snap": func(on: bool) -> void: …,   "anim": func(on: bool) -> void: …,
##       "select": func() -> void: …,          "pan": func() -> void: …,            "fit": func() -> void: …})
##   qb.attach(map_host)                        # bottom centre, 16 px above the edge; banners keep clear of it
##   qb.set_state({"grid": true, "snap": true, "anim": true, "mode": "select"})   # mode "select" | "pan" | "" (none)
##
## A missing callable hides its button. The toggles are a dot (on / off) + icon + label; Select / Pan are a radio pair
## (the Tool variation), Fit is a plain action. On a narrow canvas the labels fold away (icons and dots stay).
## Styling comes from the theme variations only ("Overlay" panel, "Flat" / "Tool" buttons), so every design dresses it.

signal bottom_reserve_changed
## A right click somewhere on the bar: where it stands is chosen there.
signal menu_asked
## Placed anew (another edge, another size).
signal moved

const MARGIN := 16.0      # gap to the edge of the host (logical px)

var _opts: Dictionary = {}
var _state := {"grid": true, "snap": true, "anim": true, "mode": "select"}
var _toggles: Dictionary = {}    # key -> Button
var _dots: Dictionary = {}       # key -> _Dot
var _labels: Array[Label] = []
var _select: Button
var _pan: Button
var _fit: Button
var _compact := false
var _host: Control
var _row := BoxContainer.new()
var _switches := BoxContainer.new()
var _actions := BoxContainer.new()
var _divider := VSeparator.new()
var _across := HSeparator.new()
var _grip: Button
var _edge := "bottom"
var _obstacles: Array[Control] = []
## Something else stands above the bar at the bottom (Play: the turn strip): banners keep clear of it, too (px).
var extra := 0.0:
	set(v):
		if not is_equal_approx(v, extra):
			extra = v
			_reserve()


## Builds the bar. opts: callables grid(on) / snap(on) / anim(on) / select() / pan() / fit().
func setup(opts: Dictionary) -> QuickBar:
	_opts = opts
	name = "QuickBar"
	theme_type_variation = "Overlay"
	mouse_filter = Control.MOUSE_FILTER_STOP
	for box: BoxContainer in [_row, _switches, _actions]:
		box.add_theme_constant_override("separation", UI.s(4))
	add_child(_row)
	_row.add_child(_switches)
	var toggles: Array = [
		["grid", "grid-3x3", I18n.t("Grid##quickbar"), I18n.t("Grid on/off (⇧G)")],
		["snap", "crosshair", I18n.t("Snap##quickbar"), I18n.t("Snap on/off (hold ⇧ to bypass it for a moment)")],
		["anim", "play", I18n.t("Animation##quickbar"), I18n.t("Animations on/off")],
	]
	var any_toggle := false
	for t: Array in toggles:
		var key := str(t[0])
		var b := _toggle(key, str(t[1]), str(t[2]), str(t[3]))
		b.visible = (_opts.get(key, Callable()) as Callable).is_valid()
		any_toggle = any_toggle or b.visible
		_switches.add_child(b)
	_divider.custom_minimum_size.y = UI.s(20)
	_divider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_across.custom_minimum_size.x = UI.s(20)
	_across.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_across.hide()
	_row.add_child(_divider)
	_row.add_child(_across)
	_row.add_child(_actions)
	var group := ButtonGroup.new()
	group.allow_unpress = true
	_select = UI.tool_button("mouse-pointer-2", I18n.t("Select (V)"), group)
	_select.name = "QbSelect"
	_select.pressed.connect(func() -> void: _on_mode("select"))
	_pan = UI.tool_button("hand", I18n.t("Pan (hold Space)"), group)
	_pan.name = "QbPan"
	_pan.pressed.connect(func() -> void: _on_mode("pan"))
	_fit = UI.icon_button("maximize", I18n.t("Fit the whole map (⇧1)"), func() -> void: _call("fit"), 18)
	_fit.name = "QbFit"
	for b: Button in [_select, _pan, _fit]:
		b.custom_minimum_size = UI.sv(32, 32)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_actions.add_child(b)
	_select.visible = (_opts.get("select", Callable()) as Callable).is_valid()
	_pan.visible = (_opts.get("pan", Callable()) as Callable).is_valid()
	_fit.visible = (_opts.get("fit", Callable()) as Callable).is_valid()
	_switches.visible = any_toggle
	_actions.visible = _select.visible or _pan.visible or _fit.visible
	_divider.visible = _switches.visible and _actions.visible
	set_state(_state)
	return self


## Places the bar at the bottom centre of `host` (MARGIN above the edge) and reserves that strip for bottom-centre
## banners of the host (LibActionBanner reads LibActionBanner.RESERVE_META). The labels fold away when the host is narrow.
func attach(host: Control) -> void:
	_host = host
	host.add_child(self)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_bottom = -UI.s(MARGIN)
	host.resized.connect(_fit_host)
	minimum_size_changed.connect(_reserve)
	_reserve()
	_fit_host.call_deferred()


## The bar can be moved to any edge of the canvas (EdWorkspace.bind_toolbars).
func enable_docking(on_input: Callable) -> void:
	_grip = UI.icon_button("grip-vertical", I18n.t("Drag to another edge of the map · Right-click: choose the edge"), Callable(), 14)
	_grip.name = "QuickBarGrip"
	_grip.mouse_default_cursor_shape = CURSOR_MOVE
	_grip.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_grip.gui_input.connect(on_input)
	_row.add_child(_grip)
	_row.move_child(_grip, 0)
	gui_input.connect(_ask_menu)
	for b in find_children("*", "Button", true, false):
		b.gui_input.connect(_ask_menu)
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_END
	minimum_size_changed.connect(_place_on_edge, CONNECT_DEFERRED)


func _ask_menu(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		menu_asked.emit()
		accept_event()


func avoid(other: Control) -> void:
	_obstacles.append(other)
	other.item_rect_changed.connect(_place_on_edge, CONNECT_DEFERRED)
	other.visibility_changed.connect(_place_on_edge, CONNECT_DEFERRED)


func place_on(edge: String, editing: bool) -> void:
	_edge = edge
	_grip.visible = editing
	_fit_host()


func _place_on_edge() -> void:
	if not is_inside_tree() or _grip == null:
		return
	var was := get_rect()
	reset_size()
	var room := (_host.size - size).max(Vector2.ZERO)
	var pos := room * 0.5
	var margin := UI.s(MARGIN)
	match _edge:
		"left": pos.x = margin
		"right": pos.x = room.x - margin
		"top": pos.y = margin
		"bottom": pos.y = room.y - margin
	# Keep the level switch and the scene hint reachable on narrow canvases.
	if _edge != "bottom":
		for other in _obstacles:
			if not is_instance_valid(other) or not other.visible or not other.is_inside_tree():
				continue
			var there := Rect2(other.global_position - _host.global_position, other.size)
			if there.grow(UI.s(6)).intersects(Rect2(pos, size)):
				pos.y = there.end.y + UI.s(8)
	position = pos.clamp(Vector2.ZERO, room).round()
	_reserve()
	if get_rect() != was:
		moved.emit()


## Shows the state without calling anything: {grid?, snap?, anim?, mode?} (missing keys keep their value).
func set_state(st: Dictionary) -> void:
	for k: String in ["grid", "snap", "anim"]:
		if st.has(k):
			_state[k] = bool(st[k])
			var b: Button = _toggles.get(k)
			if b != null:
				b.set_pressed_no_signal(bool(_state[k]))
				(_dots[k] as _Dot).set_on(bool(_state[k]))
	if st.has("mode"):
		_state["mode"] = str(st["mode"])
		if _select != null:
			_select.set_pressed_no_signal(_state["mode"] == "select")
			_pan.set_pressed_no_signal(_state["mode"] == "pan")


func get_state() -> Dictionary:
	return _state.duplicate()


## Labels hidden (dots + icons only).
func set_compact(on: bool) -> void:
	if on == _compact:
		return
	_compact = on
	for l in _labels:
		l.visible = not on
	for k: String in _toggles:
		var b: Button = _toggles[k]
		(b.get_node("Content") as MarginContainer).add_theme_constant_override("margin_left", UI.s(8 if on else 22))
		(_dots[k] as _Dot).set_compact(on)
		_sync_toggle_size(b)
	reset_size()


func is_compact() -> bool:
	return _compact


## The toggle / mode button of `key` ("grid" | "snap" | "anim" | "select" | "pan" | "fit"), for tests.
func button(key: String) -> Button:
	match key:
		"select":
			return _select
		"pan":
			return _pan
		"fit":
			return _fit
	return _toggles.get(key)


## Simulates a click (tests): toggles flip, the others run their action.
func press(key: String) -> void:
	var b := button(key)
	if b == null:
		return
	if _toggles.has(key):
		b.button_pressed = not b.button_pressed
	else:
		b.pressed.emit()


func _toggle(key: String, icon_name: String, text: String, tip: String) -> Button:
	var b := Button.new()
	b.name = "Qb" + key.capitalize()
	b.theme_type_variation = "Flat"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var dot := _Dot.new()
	var lbl := UI.label(text, "Small")
	lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_labels.append(lbl)
	var row := UI.hbox([UI.icon_rect(icon_name, 16, AppTheme.TEXT), lbl], 6)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var m := UI.margin(row, 0, 8, 4)
	m.add_theme_constant_override("margin_left", UI.s(22)) # padding + dot + gap
	m.name = "Content"
	for c: Control in [row, m]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(m)
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(dot)
	dot.set_compact(false)
	m.minimum_size_changed.connect(func() -> void: _sync_toggle_size(b))
	b.toggled.connect(func(on: bool) -> void:
		_state[key] = on
		dot.set_on(on)
		var cb: Callable = _opts.get(key, Callable())
		if cb.is_valid():
			cb.call(on))
	_toggles[key] = b
	_dots[key] = dot
	return b


func _sync_toggle_size(b: Button) -> void:
	var m := b.get_node_or_null("Content") as Control
	if m != null:
		b.custom_minimum_size = Vector2(m.get_combined_minimum_size().x, maxf(m.get_combined_minimum_size().y, UI.s(32)))


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		for k: String in _toggles:
			_sync_toggle_size(_toggles[k] as Button)


func _on_mode(mode: String) -> void:
	_state["mode"] = mode
	_select.set_pressed_no_signal(mode == "select")
	_pan.set_pressed_no_signal(mode == "pan")
	_call(mode)


func _call(key: String) -> void:
	var cb: Callable = _opts.get(key, Callable())
	if cb.is_valid():
		cb.call()


## What the bar itself takes at the bottom of the canvas (px).
func own_reserve() -> float:
	return get_combined_minimum_size().y + UI.s(MARGIN) + UI.s(8) if _edge == "bottom" else 0.0


func edge() -> String:
	return _edge


func _reserve() -> void:
	if _host != null and is_instance_valid(_host):
		var reserve := own_reserve() + extra
		if _host.get_meta(LibActionBanner.RESERVE_META, -1.0) == reserve:
			return
		_host.set_meta(LibActionBanner.RESERVE_META, reserve)
		if _grip != null and _host.has_meta(LibActionBanner.META_KEY):
			var banner: Variant = _host.get_meta(LibActionBanner.META_KEY)
			if is_instance_valid(banner) and banner is LibActionBanner:
				banner.position.y = _host.size.y - UI.s(18) - reserve - banner.size.y
		bottom_reserve_changed.emit()


## Narrow canvas: the labels fold away so the bar never covers the whole width.
func _fit_host() -> void:
	if _host == null or not is_instance_valid(_host) or _host.size.x <= 1.0:
		return
	if _grip != null:
		var vertical := _edge in ["left", "right"]
		_switches.vertical = vertical
		_actions.vertical = vertical
		_row.vertical = vertical
		_divider.visible = not vertical
		_across.visible = vertical
		set_compact(vertical)
		if not vertical and get_combined_minimum_size().x + UI.s(48) > _host.size.x:
			set_compact(true)
		# Extremely short or narrow canvas: put the two groups alongside one another.
		var axis := 1 if vertical else 0
		if get_combined_minimum_size()[axis] > _host.size[axis]:
			_row.vertical = not vertical
			_divider.visible = vertical
			_across.visible = not vertical
		_place_on_edge()
		return
	var was := _compact
	set_compact(false)
	var need := get_combined_minimum_size().x + UI.s(48)
	set_compact(need > _host.size.x)
	if was != _compact:
		reset_size()


## The on / off dot of a toggle (accent when on, faint when off).
class _Dot extends Control:
	var _on := true

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Keep the icon centred independently of the status dot in icon-only rows.
	func set_compact(compact: bool) -> void:
		var diameter := UI.s(5 if compact else 8)
		set_anchors_preset(PRESET_TOP_RIGHT if compact else PRESET_CENTER_LEFT)
		offset_left = -UI.s(4) - diameter if compact else UI.s(8)
		offset_top = UI.s(4) if compact else -diameter * 0.5
		offset_right = offset_left + diameter
		offset_bottom = offset_top + diameter

	func set_on(on: bool) -> void:
		_on = on
		queue_redraw()

	func is_on() -> bool:
		return _on

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		draw_circle(size * 0.5, r, AppTheme.ACCENT if _on else AppTheme.FAINT, true, -1.0, true)
