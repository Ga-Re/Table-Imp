class_name DockResizer
extends Control
## The grip on the edge of a side panel (Play, map editor): it draws the dividing line, and dragging it changes the panel
## width. The width is remembered (setting, unscaled px) and limited so the map keeps its room: at least MIN_W, at most
## MAX_FRAC of the window. The limit never changes the saved width (a width saved in a large window comes back there).

signal resized_by_user(w: float)

const MIN_W := 300.0
const MAX_FRAC := 0.45
const GRIP_W := 6.0

var _target: Control
var _key := ""
var _default := 400.0
var _w := 0.0
var _drag := false
var _start_x := 0.0
var _start_w := 0.0


## The width (unscaled) for a window `window_w` (unscaled) wide.
static func width_for(setting_key: String, default_w: float, window_w: float, min_w: float = MIN_W, max_frac: float = MAX_FRAC) -> float:
	var saved: Variant = App.get_setting(setting_key, default_w)
	var w := float(saved) if (saved is float or saved is int) and float(saved) > 0.0 else default_w
	return clampf(w, min_w, maxf(min_w, max_frac * window_w))


func _init() -> void:
	custom_minimum_size.x = UI.s(GRIP_W)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_HSIZE
	tooltip_text = I18n.t("Drag to change the width of the side panel")


## target: the panel whose width this grip sets (it sits on the panel's left edge).
func setup(target: Control, setting_key: String, default_w: float) -> DockResizer:
	_target = target
	_key = setting_key
	_default = default_w
	if target.has_signal("widest_changed"):
		# a page that builds its content later (e.g. the TV tab) may need more room: the panel follows once
		target.connect("widest_changed", func() -> void: apply.call_deferred())
	apply()
	return self


func _enter_tree() -> void:
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(apply):
		vp.size_changed.connect(apply)
	apply.call_deferred()


func _exit_tree() -> void:
	var vp := get_viewport()
	if vp != null and vp.size_changed.is_connected(apply):
		vp.size_changed.disconnect(apply)


func _window_w() -> float:
	return (get_viewport_rect().size.x if is_inside_tree() else 1440.0 * UI.scale) / maxf(0.01, UI.scale)


## The narrowest the panel may get: MIN_W, or what its widest page needs.
func min_width() -> float:
	var need := 0.0
	if _target != null and _target.has_method("widest_page"):
		need = float(_target.call("widest_page")) / maxf(0.01, UI.scale)
	return maxf(MIN_W, ceilf(need))


## The remembered width for the current window.
func apply() -> void:
	if _target == null or _drag:
		return
	_w = width_for(_key, _default, _window_w(), min_width())
	_target.custom_minimum_size.x = UI.s(_w)


func current_width() -> float:
	return _w


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_drag = true
			_start_x = mb.global_position.x
			_start_w = _w
		elif _drag:
			_drag = false
			App.set_setting(_key, roundf(_w))
			resized_by_user.emit(_w)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null and _drag:
		# the panel is on the right: dragging the grip to the left widens it
		var want := _start_w + (_start_x - mm.global_position.x) / maxf(0.01, UI.scale)
		_w = clampf(want, min_width(), maxf(min_width(), MAX_FRAC * _window_w()))
		_target.custom_minimum_size.x = UI.s(_w)
		accept_event()


func _draw() -> void:
	var x := floorf(size.x * 0.5)
	draw_rect(Rect2(x, 0, maxf(1.0, UI.s(1)), size.y), AppTheme.BORDER)
