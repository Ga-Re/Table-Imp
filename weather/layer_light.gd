extends SubViewport
## Light map of a WeatherLayer (R shadows, G light in the air, B clouds), rendered only when the sun or the clouds moved.
## The clock owns the state of the clouds; the choice of the gap a shaft of light falls through is made here, seeded.

const Pass := preload("shaders/sunlight.gdshader")
## Own seeded cloud texture: assets/textures/weather/clouds.webp (tools/gen_weather_clouds.gd). Tileable.
const CLOUDS := "textures/weather"
## Length unit of the light: the map height of the tech demo, about 22 cells.
const REF := 1325.0
const CLOUD_ORIGIN := Vector2(0.15, 0.37)
const GAP_HEIGHT := 1.22
const LONG := 600.0
const LONG_MAX := 1024.0

static var _clouds: Texture2D
static var _cloud_data: Image

## Large maps: how much larger the clouds are. Above 1 the haze between them also gets a pattern of its own length and
## direction, so that the same cloud does not come back in a row.
var spread := 1.0
var economy := false
var effect := ShaderMaterial.new()
var passes := 0
var _rect := ColorRect.new()
var _world := Vector2(2048, 1325)
var _aspect := Vector2(1.5, 1.0)
var _haze := Vector2.RIGHT
var _has_relief := false
var _last: Array = []
var _cycle := -1
var _gap := Vector2.ZERO
var _gap_quality := 0.0


static func clouds() -> Texture2D:
	if _clouds == null:
		_clouds = ImageTexture.create_from_image(cloud_image())
	return _clouds


## Shades of grey with mipmaps; an even grey when the file is missing or broken.
static func cloud_image() -> Image:
	var img := AppAssets.image(AppAssets.find(AppAssets.at(CLOUDS), "clouds", AppAssets.IMAGES), 2048)
	if img == null:
		img = Image.create_empty(4, 4, false, Image.FORMAT_L8)
		img.fill(Color(0.48, 0.48, 0.48))
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)
	img.generate_mipmaps()
	return img


func _init() -> void:
	name = "Light"
	disable_3d = true
	msaa_2d = Viewport.MSAA_DISABLED
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	effect.shader = Pass
	effect.set_shader_parameter("clouds", clouds())
	effect.set_shader_parameter("cloud_origin", CLOUD_ORIGIN)
	effect.set_shader_parameter("altitude", GAP_HEIGHT)
	_rect.material = effect
	add_child(_rect)
	configure(_world)


func configure(world: Vector2) -> void:
	_world = world
	_aspect = world / REF
	effect.set_shader_parameter("aspect", _aspect)
	_haze = Vector2.from_angle(0.9) * 0.38 if spread > 1.0 else Vector2.RIGHT
	effect.set_shader_parameter("haze", _haze)
	var long := maxf(world.x, world.y)
	var px := clampf(long * LONG / 2048.0, LONG, LONG_MAX) * (0.65 if economy else 1.0)
	size = Vector2i((world * (px / long)).ceil()).max(Vector2i(4, 4))
	_rect.size = Vector2(size)
	_cycle = -1
	_last = []


func set_relief(tex: Texture2D, any_height: bool) -> void:
	effect.set_shader_parameter("elevation", tex)
	_has_relief = any_height
	_cycle = -1
	_last = []


## From the ground to the sun. In the morning the light comes from the right, in the evening from the left.
static func sun_vector(hour: float) -> Vector2:
	var we := cos((hour - 6.0) * PI / 12.0)
	return Vector2(0.31 * we, -0.102 - 0.128 * we * we)


## True when the map was rendered anew.
func update(w: WeatherClock) -> bool:
	var cover := w.level("cloud")
	var sun := w.level("sun")
	var rays := w.level("rays")
	# clouds that cannot be seen need no new picture
	var moving := cover > 0.001
	var now := [w.hour, cover, sun, rays, w.cloud_scale, w.shaft_frequency] + ([w.cloud_offset, w.cloud_age] if moving else [])
	if now == _last:
		return false
	_last = now
	effect.set_shader_parameter("coverage", cover)
	effect.set_shader_parameter("cloud_offset", w.cloud_offset)
	effect.set_shader_parameter("cloud_age", w.cloud_age)
	var scale_uv := 0.68 / maxf(0.25, w.cloud_scale) / spread
	effect.set_shader_parameter("cloud_scale", scale_uv)
	var to_sun := sun_vector(w.hour)
	effect.set_shader_parameter("to_sun", to_sun)
	effect.set_shader_parameter("daylight", sun * maxf(0.0, sin((w.hour - 6.0) * PI / 12.0)))
	effect.set_shader_parameter("cast_objects", _has_relief and sun > 0.08)
	var q := 0.5 - cover
	var threshold := 0.48 + 0.48 * q + 1.82 * q * q * q
	effect.set_shader_parameter("threshold", threshold)
	var envelope := w.shaft_envelope()
	var beams := rays > 0.001 and sun > 0.001 and w.hour > 6.0 and w.hour < 18.0 and cover > 0.025 and cover < 0.975 and envelope > 0.0
	if beams and _cycle != w.shaft_cycle:
		_cycle = w.shaft_cycle
		_pick_gap(w, to_sun, scale_uv, threshold)
	effect.set_shader_parameter("gap_position", _gap + w.cloud_offset)
	effect.set_shader_parameter("gap_strength", envelope * _gap_quality if beams else 0.0)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	passes += 1
	return true


func _noise(uv: Vector2) -> float:
	var p := Vector2i(uv.posmod(1.0) * Vector2(_cloud_data.get_size()))
	return _cloud_data.get_pixelv(p.min(_cloud_data.get_size() - Vector2i.ONE)).r


# cloud_density() of the shader
func _density(uv: Vector2, age: float) -> float:
	var p := uv * TAU
	var curl := Vector2(sin(2.0 * p.y + 0.19 * age), cos(3.0 * p.x - 0.143 * age))
	var fine := Vector2(cos(6.0 * p.x + 3.0 * p.y - 0.31 * age), sin(5.0 * p.y - 4.0 * p.x + 0.254 * age))
	var q := uv + curl * 0.016 + fine * 0.004
	var base := _noise(q)
	var billow := _noise(Vector2(q.y, -q.x) * 2.0 + Vector2(0.31, 0.43) + Vector2(0.007, -0.005) * age)
	var humidity := _noise(Vector2(uv.dot(_haze), uv.dot(_haze.orthogonal() * -1.0)) + Vector2(0.68, 0.27) + Vector2(0.011, 0.008) * age - curl * 0.025)
	return 0.48 + 0.84 * (base - 0.48) + 0.37 * (billow - 0.48) + 0.43 * (humidity - 0.48)


# One opening in the moving clouds with denser clouds on both sides of it.
func _pick_gap(w: WeatherClock, direction: Vector2, scale_uv: float, threshold: float) -> void:
	if _cloud_data == null:
		_cloud_data = clouds().get_image()
		if _cloud_data == null or _cloud_data.is_empty():
			_cloud_data = Image.create_empty(4, 4, false, Image.FORMAT_L8)
		_cloud_data = _cloud_data.duplicate()
		if _cloud_data.is_compressed():
			_cloud_data.decompress()
		_cloud_data.resize(256, 256, Image.INTERPOLATE_TRILINEAR)
	var best := -1.0
	var along := direction.normalized()
	var across := along.orthogonal()
	var rng := RandomNumberGenerator.new()
	rng.seed = 52613
	for i in 112:
		var mid := Vector2(rng.randf_range(0.24, 0.76), rng.randf_range(0.22, 0.74)) * _aspect
		var candidate := mid + direction * (GAP_HEIGHT - 0.5) - w.cloud_offset
		var uv := candidate * scale_uv + CLOUD_ORIGIN
		var opening := 1.0 - smoothstep(threshold - 0.085, threshold - 0.008, _density(uv, w.cloud_age))
		if opening < 0.25:
			continue
		var sides := [0.0, 0.0]
		for side in 2:
			for dist: float in [0.052, 0.088, 0.128]:
				var at := uv + across * (side * 2.0 - 1.0) * dist * scale_uv
				sides[side] = maxf(sides[side], smoothstep(threshold - 0.025, threshold + 0.073, _density(at, w.cloud_age)))
		var flank := minf(sides[0], sides[1])
		if flank < 0.12:
			continue
		var inner := 0.0
		for v: Vector2 in [along, -along, across, -across]:
			inner += 1.0 - smoothstep(threshold - 0.075, threshold + 0.015, _density(uv + v * 0.023 * scale_uv, w.cloud_age))
		var score := opening * flank * (0.35 + 0.1625 * inner)
		if score > best:
			best = score
			_gap = candidate
	_gap_quality = smoothstep(0.15, 0.83, best)
