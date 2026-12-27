extends MarginContainer
## Keep the track under the pointer while the rest of the window changes size.

signal scale_requested(factor: float, commit: bool)

const STOPS := [85, 100, 115, 130, 150]

var _panel: PanelContainer
var _slider: HSlider
var _percent: Label
var _dragging := false
var _origin: Vector2
var _start_factor: float


func _ready() -> void:
	_slider = UI.slider(STOPS.front(), STOPS.back(), 1, float(App.get_setting("ui_scale", 1.0)) * 100.0)
	_slider.name = "InterfaceScale"
	_slider.tooltip_text = tr("Hold Shift to adjust without snapping. Use the arrow keys for 1 % steps.")
	_slider.focus_mode = Control.FOCUS_ALL
	_slider.scrollable = false
	_slider.custom_minimum_size.y = UI.s(28)
	_slider.draw.connect(_draw_stops)
	_slider.drag_started.connect(_begin_drag)
	_slider.drag_ended.connect(_end_drag)
	_slider.value_changed.connect(_change)
	_percent = UI.label("%d %%" % _slider.value)
	_percent.custom_minimum_size.x = UI.s(56)
	_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_percent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var reset := UI.icon_button("rotate-ccw", tr("Automatic (100 %)"), func() -> void: _slider.value = 100)
	_panel = UI.panel(UI.hbox([_slider, _percent, reset], 10), "Inset")
	add_child(_panel)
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


func _begin_drag() -> void:
	_dragging = true
	custom_minimum_size = _panel.get_combined_minimum_size()
	_origin = _panel.global_position
	_start_factor = get_window().content_scale_factor
	_panel.top_level = true
	_panel.position = _origin
	# Some designs use translucent cards. Keep the floating row legible over moving text.
	var background := AppTheme.sb(Color(AppTheme.SURFACE2, 1.0), 8, AppTheme.ACCENT, 1)
	var inset := _panel.get_theme_stylebox("panel")
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		background.set_content_margin(side, inset.get_margin(side))
	background.shadow_size = UI.s(8)
	_panel.add_theme_stylebox_override("panel", background)


func _change(value: float) -> void:
	if _dragging and not Input.is_key_pressed(KEY_SHIFT):
		for stop: int in STOPS:
			if absf(value - stop) <= 1.0:
				value = stop
				_slider.set_value_no_signal(value)
				break
	_percent.text = "%d %%" % value
	scale_requested.emit(value / 100.0, not _dragging)
	if _dragging:
		var zoom := _start_factor / get_window().content_scale_factor
		_panel.scale = Vector2.ONE * zoom
		_panel.position = _origin * zoom


func _end_drag(_changed: bool) -> void:
	if not _dragging:
		return
	_dragging = false
	_panel.remove_theme_stylebox_override("panel")
	_panel.top_level = false
	_panel.scale = Vector2.ONE
	_panel.position = Vector2.ZERO
	custom_minimum_size = Vector2.ZERO
	queue_sort()
	scale_requested.emit(_slider.value / 100.0, true)


func _finish_if_hidden() -> void:
	if _dragging and not is_visible_in_tree():
		_end_drag(true)
