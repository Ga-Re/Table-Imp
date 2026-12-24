extends SubViewport
## Map of the light that comes into rooms through windows and open doors (WeatherWindows): R sun on the floor, G sunbeam in
## the air, B plain daylight. Drawn anew only when the sun, a door or a wall moved; without a window it costs nothing.

const Pass := preload("shaders/rooms.gdshader")
const PX_PER_CELL := 20.0
const LONG_MIN := 256.0
const LONG_MAX := 2048.0
## The sun is looked up in steps of so many hours.
const HOUR_STEP := 0.05

## Sunbeams now, level px (for the motes of dust).
var beams: Array[Rect2] = []
var passes := 0
var _px := Vector2.ONE
var _list: Array[Dictionary] = []
var _hour := -100.0
var _mesh: Dictionary = {}
var _node := Node2D.new()


func _init() -> void:
	name = "Rooms"
	disable_3d = true
	transparent_bg = false
	msaa_2d = Viewport.MSAA_DISABLED
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.name = "Black"
	add_child(back)
	var m := ShaderMaterial.new()
	m.shader = Pass
	_node.material = m
	_node.draw.connect(_draw_light)
	add_child(_node)


func configure(size_px: Vector2, cells: Vector2) -> void:
	_px = size_px
	var long := maxf(cells.x, cells.y)
	size = Vector2i((cells * (clampf(long * PX_PER_CELL, LONG_MIN, LONG_MAX) / long)).ceil()).max(Vector2i(4, 4))
	(get_child(0) as ColorRect).size = Vector2(size)
	_node.scale = Vector2(size) / _px
	_hour = -100.0


func set_windows(list: Array[Dictionary]) -> bool:
	if list.is_empty() and _list.is_empty():
		return false
	_list = list
	_hour = -100.0
	return true


func has_windows() -> bool:
	return not _list.is_empty()


## True when the light moved. sun_vector: hour -> to_sun, as in layer_light.gd.
func update(hour: float, sun_vector: Callable) -> bool:
	var at := snappedf(hour, HOUR_STEP)
	if at == _hour:
		return false
	_hour = at
	_mesh = WeatherWindows.light(_list, sun_vector.call(at) if at > 6.0 and at < 18.0 else Vector2.ZERO)
	beams = _mesh["rects"]
	_node.queue_redraw()
	render_target_update_mode = SubViewport.UPDATE_ONCE
	passes += 1
	return true


func _draw_light() -> void:
	var pts: PackedVector2Array = _mesh.get("points", PackedVector2Array())
	if pts.is_empty():
		return
	RenderingServer.canvas_item_add_triangle_array(_node.get_canvas_item(), PackedInt32Array(range(pts.size())), pts, _mesh["colors"], _mesh["uvs"])
