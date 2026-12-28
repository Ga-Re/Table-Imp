extends MarginContainer
## The size of the interface. While the slider is dragged only the number changes; the window follows on release, so the
## slider stays in its place under the pointer.

signal scale_requested(factor: float)

const STOPS := [50, 70, 85, 100, 115, 130, 150]

var _slider: HSlider
var _percent: Label
var _dragging := false


func _ready() -> void:
	_slider = UI.slider(STOPS.front(), STOPS.back(), 1, float(App.get_setting("ui_scale", 1.0)) * 100.0)
	_slider.name = "InterfaceScale"
	_slider.tooltip_text = tr("Hold Shift to adjust without snapping. Use the arrow keys for 1 % steps.")
	_slider.focus_mode = Control.FOCUS_ALL
	_slider.scrollable = false
	_slider.custom_minimum_size.y = UI.s(28)
	_slider.draw.connect(_draw_stops)
	_slider.drag_started.connect(func() -> void: _dragging = true)
	_slider.drag_ended.connect(_end_drag)
	_slider.value_changed.connect(_change)
	_percent = UI.label("%d %%" % _slider.value)
	_percent.custom_minimum_size.x = UI.s(56)
	_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_percent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var reset := UI.icon_button("rotate-ccw", tr("Automatic (100 %)"), func() -> void: _slider.value = 100)
	add_child(UI.panel(UI.hbox([_slider, _percent, reset], 10), "Inset"))
	visibility_changed.connect(_finish_if_hidden)
	get_window().focus_exited.connect(_end_drag.bind(false))


func _draw_stops() -> void:
	var knob := _slider.get_theme_icon("grabber").get_width()
	var y := _slider.size.y * 0.5
	for stop: int in STOPS:
		var ratio := inverse_lerp(_slider.min_value, _slider.max_value, float(stop))
		var x := knob * 0.5 + (_slider.size.x - knob) * ratio
		var color := AppTheme.ACCENT if stop == _slider.value else AppTheme.MUTED
		_slider.draw_line(Vector2(x, y + UI.s(6)), Vector2(x, y + UI.s(11)), color, UI.s(2))


func _change(value: float) -> void:
	if _dragging and not Input.is_key_pressed(KEY_SHIFT):
		for stop: int in STOPS:
			if absf(value - stop) <= 1.0:
				value = stop
				_slider.set_value_no_signal(value)
				break
	_percent.text = "%d %%" % value
	if not _dragging:
		_request(value)


func _end_drag(_changed: bool) -> void:
	if not _dragging:
		return
	_dragging = false
	_request(_slider.value)


## The slider keeps the focus: the settings window scrolls to it once everything has its new size.
func _request(value: float) -> void:
	if _slider.is_visible_in_tree():
		_slider.grab_focus()
	scale_requested.emit(value / 100.0)


func _finish_if_hidden() -> void:
	if _dragging and not is_visible_in_tree():
		_end_drag(true)
