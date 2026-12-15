class_name EdBrushTool
extends EdTool
## Shared behaviour of the round brushes (terrain, cave, scatter): radius in cells, [ ] and
## Alt + wheel change it (the typed character counts, so ⌥5 / ⌥6 work on German keyboards), the
## cursor ring follows the mouse.

var size := 1.5                   # brush radius in cells
var size_min := 0.25
var size_max := 12.0
var _cur := Vector2.ZERO
var _down := false
var _last := Vector2.ZERO
var _size_slider: HSlider


func radius_px() -> float:
	return size * cell()


func set_size(v: float) -> void:
	size = clampf(snappedf(v, 0.05), size_min, size_max)
	if _size_slider != null and is_instance_valid(_size_slider):
		_size_slider.set_value_no_signal(size)
		_size_slider.value_changed.emit(size)
	redraw()


func step_size(dir: int) -> void:
	var step := 0.25 if size < 3.0 else 0.5
	set_size(size + step * dir)


## -1 for "[" / "{", +1 for "]" / "}", else 0. Checks the typed character too: on German and
## other layouts the brackets are ⌥5 / ⌥6 (keycode 5 / 6) and the braces ⌥8 / ⌥9.
static func bracket_dir(e: InputEventKey) -> int:
	if e.keycode == KEY_BRACKETLEFT or e.unicode == 91 or e.unicode == 123:
		return -1
	if e.keycode == KEY_BRACKETRIGHT or e.unicode == 93 or e.unicode == 125:
		return 1
	return 0


## True for "{" / "}" (Shift + bracket on US layouts).
static func is_brace(e: InputEventKey) -> bool:
	return e.unicode == 123 or e.unicode == 125


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if mod(m, "cmd"):
		return false
	var dir := bracket_dir(e)
	if dir != 0:
		step_size(dir)
		return true
	return false


func on_wheel(dir: int, m: Dictionary) -> bool:
	if mod(m, "alt"):
		step_size(dir)
		return true
	return false


func draw_cursor(ci: MapDrawNode, color: Color = Color.WHITE, inner: float = -1.0) -> void:
	var r := radius_px()
	ci.draw_arc(_cur, r, 0.0, TAU, 64, Color(0, 0, 0, 0.55), 3.0 * px(), true)
	ci.draw_arc(_cur, r, 0.0, TAU, 64, color, 1.4 * px(), true)
	if inner > 0.0 and inner < 0.98:
		ci.draw_arc(_cur, r * inner, 0.0, TAU, 48, Color(color, 0.45), 1.0 * px(), true)
	ci.draw_circle(_cur, 1.6 * px(), color)


## Slider row for the brush size (kept in sync with [ ]).
func opt_size(box: VBoxContainer, label: String) -> void:
	_size_slider = opt_slider(box, label, "size", size_min, size_max, 0.05, I18n.t(" cells"))


## Generic slider bound to a property of this tool.
func opt_slider(box: VBoxContainer, label: String, prop: String, min_v: float, max_v: float, step: float, suffix: String = "", percent: bool = false) -> HSlider:
	var val := UI.label("", "Small")
	val.custom_minimum_size.x = UI.s(58)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var fmt := func(v: float) -> String:
		if percent:
			return "%d %%" % roundi(v * 100.0)
		return EdOps.num(v, step) + suffix
	var sl := UI.slider(min_v, max_v, step, float(get(prop)))
	val.text = fmt.call(sl.value)
	sl.value_changed.connect(func(v: float) -> void:
		val.text = fmt.call(v)
		if not is_equal_approx(float(get(prop)), v):
			set(prop, v)
			redraw())
	box.add_child(UI.form_row(label, UI.hbox([sl, val], 6), 92))
	return sl
