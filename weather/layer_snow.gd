extends Node
## Flight of the snowflakes of a WeatherLayer: one simulation for all views, on the GPU. Each step reads one buffer and
## writes the other (snow_step.gdshader); fall.gdshader draws from the result.

const Step := preload("shaders/snow_step.gdshader")
const COLS := 116

var capacity := 0
var steps := 0
var texture: Texture2D
var _pages: Array[SubViewport] = []
var _mats: Array[ShaderMaterial] = []
var _page := -1
var _active := 0


func _init() -> void:
	name = "Snow"


## seeds: 4 floats per flake, the same as in the MultiMesh.
func configure(count: int, seeds: PackedFloat32Array) -> void:
	for p in _pages:
		p.queue_free()
	_pages.clear()
	_mats.clear()
	reset()
	capacity = count
	var rows := maxi(1, ceili(float(count) / COLS))
	var bytes := PackedByteArray()
	bytes.resize(COLS * rows * 4)
	for i in count * 4:
		bytes[i] = int(seeds[i] * 255.0 + 0.5)
	var seed_map := ImageTexture.create_from_image(Image.create_from_data(COLS, rows, false, Image.FORMAT_RGBA8, bytes))
	for i in 2:
		var page := SubViewport.new()
		page.size = Vector2i(COLS, 2 * rows)
		page.disable_3d = true
		page.transparent_bg = true
		page.msaa_2d = Viewport.MSAA_DISABLED
		page.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var quad := ColorRect.new()
		quad.size = Vector2(page.size)
		var mat := ShaderMaterial.new()
		mat.shader = Step
		mat.set_shader_parameter("seeds", seed_map)
		quad.material = mat
		page.add_child(quad)
		add_child(page)
		_pages.append(page)
		_mats.append(mat)


func set_terrain(world: Vector2, relief: Texture2D, wind: Texture2D) -> void:
	for m in _mats:
		m.set_shader_parameter("map_size", world)
		m.set_shader_parameter("relief_map", relief)
		m.set_shader_parameter("lee_map", wind)


## Flakes start anew (other relief, or no snow for a while).
func reset() -> void:
	_page = -1
	_active = 0
	texture = null


func step(dt: float, w: WeatherClock, count: int) -> void:
	if _pages.is_empty() or (dt <= 0.0 and _page >= 0 and count <= _active):
		return
	var i := (_page + 1) % 2
	var m := _mats[i]
	if _page >= 0:
		_mats[_page].set_shader_parameter("previous", null)
		m.set_shader_parameter("previous", _pages[_page].get_texture())
	else:
		_mats[1 - i].set_shader_parameter("previous", null)
		m.set_shader_parameter("previous", null)
	m.set_shader_parameter("previous_count", 0 if _page < 0 else _active)
	_active = count
	m.set_shader_parameter("active_count", count)
	m.set_shader_parameter("step_s", dt)
	m.set_shader_parameter("time_s", w.clock)
	m.set_shader_parameter("air", w.snow_velocity)
	m.set_shader_parameter("blizzard", w.storm)
	_pages[i].render_target_update_mode = SubViewport.UPDATE_ONCE
	texture = _pages[i].get_texture()
	_page = i
	steps += 1
