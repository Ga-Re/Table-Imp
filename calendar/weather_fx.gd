class_name WeatherFx
extends Control
## TV weather overlay driven by the campaign calendar: rain (slanted by the wind), snow (drifting), ground fog,
## drifting cloud shadows, wind gusts and lightning flashes. One cheap procedural canvas shader on a full-rect
## ColorRect child (no particles; clouds and fog come from FxLowPass at half resolution) — host it above the map in the
## player window (mouse-transparent). Decoration: it asks for App.AMBIENT_FPS only.
## Animates (App.set_continuous) only while an effect is active AND the node is visible in the tree; the shader
## rect is hidden (not drawn at all) while no effect is active. The host may hide the node freely.
##
##   var fx := WeatherFx.new(); window.add_child(fx); fx.set_anchors_preset(Control.PRESET_FULL_RECT)
##   fx.follow(campaign_id)              # tracks CampaignCalendar weather changes automatically
##   fx.set_effects({rain = 0.8, clouds = 0.6, lightning = true})   # or drive it manually

const KEYS: Array[String] = ["rain", "snow", "fog", "clouds", "wind"]

## Clouds (R) and fog (G) of FxLowPass.
const LOW_SHADER := "
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform float fog = 0.0;
uniform float clouds = 0.0;
uniform float wind = 0.0;
uniform float wind_dir = 1.0;
uniform float clock = 0.0;
uniform vec2 px_size = vec2(1920.0, 1080.0);

float h21(vec2 p) { p = fract(p * vec2(234.34, 435.345)); p += dot(p, p + 34.23); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), u.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), u.x), u.y);
}
float fbm3(vec2 p) { return vnoise(p) * 0.57 + vnoise(p * 2.03 + 5.1) * 0.29 + vnoise(p * 4.11 + 1.3) * 0.14; }

void fragment() {
	vec2 uv = UV * px_size / px_size.y;
	float t = clock;
	vec2 a = vec2(0.0);
	if (clouds > 0.001) {
		// slow cloud shadows passing over the table
		float n = fbm3(uv * 0.9 + vec2(t * 0.02 * wind_dir * (0.4 + wind), t * 0.006));
		a.x = smoothstep(0.45, 0.75, n) * 0.32 * clouds;
	}
	if (fog > 0.001) {
		float n = fbm3(uv * 1.5 + vec2(t * 0.03 * wind_dir, t * 0.01)) * fbm3(uv * 0.8 - vec2(t * 0.017, 0.0) + 3.0);
		a.y = smoothstep(0.1, 0.5, n) * 0.78 * fog;
	}
	COLOR = vec4(a, 0.0, 1.0);
}
"

const SHADER := "
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D low_tex : filter_linear, repeat_disable;
uniform float clock = 0.0;
uniform float rain = 0.0;
uniform float snow = 0.0;
uniform float fog = 0.0;
uniform float clouds = 0.0;
uniform float wind = 0.0;
uniform float flash = 0.0;
uniform float strength = 1.0;
uniform float wind_dir = 1.0;
uniform vec2 px_size = vec2(1920.0, 1080.0);

float h21(vec2 p) { p = fract(p * vec2(234.34, 435.345)); p += dot(p, p + 34.23); return fract(p.x * p.y); }

// slanted streaks moving down; slant follows the wind
float drops(vec2 uv, float density, float scale, float speed, float t, float slant) {
	uv.x += uv.y * slant;
	vec2 g = vec2(uv.x * scale, uv.y * scale * 0.32 - t * speed * 3.5);
	vec2 cell = floor(g);
	g.y += h21(vec2(cell.x, 1.7)) * 13.0;
	cell = floor(g);
	vec2 f = fract(g);
	float on = step(1.0 - density, h21(cell + 0.31));
	float w = 1.0 - smoothstep(0.0, 0.09, abs(f.x - 0.5));
	float len = smoothstep(0.0, 0.25, f.y) * (1.0 - smoothstep(0.55, 1.0, f.y));
	return on * w * len;
}

// round flakes falling slowly and drifting sideways
float flakes(vec2 uv, float density, float scale, float speed, float t, float drift) {
	vec2 g = uv * scale;
	g.y -= t * speed;
	g.x -= t * drift + sin(t * 0.7 + floor(g.y) * 2.3) * 0.3;
	vec2 cell = floor(g);
	vec2 f = fract(g) - 0.5;
	vec2 o = vec2(h21(cell + 2.2), h21(cell + 7.9)) * 0.6 - 0.3;
	float r = mix(0.06, 0.15, h21(cell + 4.4));
	return step(1.0 - density, h21(cell)) * (1.0 - smoothstep(r * 0.35, r, length(f - o)));
}

void fragment() {
	vec2 uv = UV * px_size / px_size.y;
	float t = clock;
	vec4 col = vec4(0.0);
	vec2 low = clouds > 0.001 || fog > 0.001 ? texture(low_tex, UV).rg : vec2(0.0);
	if (clouds > 0.001) {
		col = vec4(0.02, 0.03, 0.06, low.r);
	}
	if (fog > 0.001) {
		float a = low.g;
		col.rgb = mix(col.rgb, vec3(0.8, 0.83, 0.87), a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	if (rain > 0.001) {
		float slant = 0.08 + wind * 0.45 * wind_dir;
		float d = drops(uv, 0.16 * rain, 36.0, 2.8, t, slant) * 0.6
			+ drops(uv + 2.9, 0.14 * rain, 55.0, 3.6, t, slant) * 0.4
			+ drops(uv + 6.3, 0.12 * rain, 82.0, 4.4, t, slant) * 0.25;
		float a = clamp(d, 0.0, 1.0) * 0.6 + 0.08 * rain;
		vec3 c = mix(vec3(0.09, 0.12, 0.19), vec3(0.76, 0.84, 0.96), clamp(d * 1.7, 0.0, 1.0));
		col.rgb = mix(col.rgb, c, a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	if (snow > 0.001) {
		float drift = (0.05 + wind * 0.5) * wind_dir;
		float s = flakes(uv, 0.5 * snow, 8.0, 0.11, t, drift) + flakes(uv + 4.7, 0.45 * snow, 14.0, 0.17, t, drift * 1.3) * 0.8
			+ flakes(uv + 9.1, 0.4 * snow, 23.0, 0.24, t, drift * 1.6) * 0.6;
		float a = clamp(s, 0.0, 1.0) * 0.92;
		col.rgb = mix(col.rgb, vec3(0.97, 0.98, 1.0), a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	if (wind > 0.001) {
		// thin fast gust lines
		vec2 g = vec2(uv.x * 7.0 - t * 4.0 * wind_dir * (0.6 + wind), uv.y * 30.0);
		g.y += sin(g.x * 1.7 + floor(g.y) * 3.1) * 0.18;
		float row = floor(g.y);
		float on = step(0.93, h21(vec2(row, floor(g.x))));
		float line = (1.0 - smoothstep(0.0, 0.07, abs(fract(g.y) - 0.5))) * on;
		float fade = smoothstep(0.0, 0.45, fract(g.x)) * (1.0 - smoothstep(0.55, 1.0, fract(g.x)));
		float a = line * fade * 0.14 * wind;
		col.rgb = mix(col.rgb, vec3(0.9, 0.92, 0.95), a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	col.a *= strength;
	if (flash > 0.001) {
		col.rgb = mix(col.rgb, vec3(0.93, 0.95, 1.0), flash);
		col.a = max(col.a, flash * 0.8);
	}
	COLOR = col;
}
"

static var _shader: Shader
static var _low_shader: Shader

## Overall opacity (a GM preview uses < 1).
var strength := 1.0: set = set_strength
## Campaign followed via follow() ("" = manual).
var campaign_id := ""
## The overlay stays as it is and costs nothing (the GM's animation switch).
var frozen := false: set = set_frozen

var _clock := randf() * 60.0             # seconds of the shader; stands still while frozen
var _low: FxLowPass                      # only once clouds or fog were needed
var _fx: Dictionary = {}
var _rect: ColorRect
var _mat: ShaderMaterial
var _wind_dir := 1.0
var _flash := 0.0
var _next_flash := 0.0
var _burst := 0
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_rect = ColorRect.new()
	_rect.color = Color.WHITE
	_rect.material = _mat
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.visible = false
	add_child(_rect)
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(false)
	resized.connect(_on_resized)
	visibility_changed.connect(_refresh)


func _exit_tree() -> void:
	App.set_continuous(_key(), false)
	if CampaignCalendar.bus().changed.is_connected(_on_calendar_changed):
		CampaignCalendar.bus().changed.disconnect(_on_calendar_changed)


func _enter_tree() -> void:
	if not campaign_id.is_empty() and not CampaignCalendar.bus().changed.is_connected(_on_calendar_changed):
		CampaignCalendar.bus().changed.connect(_on_calendar_changed)
	_refresh.call_deferred()


func _key() -> String:
	return "weatherfx_%d" % get_instance_id()


func _on_resized() -> void:
	_mat.set_shader_parameter("px_size", Vector2(maxf(1.0, size.x), maxf(1.0, size.y)))
	if _low != null:
		_low.fit(size)
		_refresh()


## Parameter of both shaders (each ignores what it does not have).
func _param(key: String, value: Variant) -> void:
	_mat.set_shader_parameter(key, value)
	if _low != null:
		_low.material.set_shader_parameter(key, value)


func _is_soft() -> bool:
	return float(_fx.get("fog", 0.0)) > 0.001 or float(_fx.get("clouds", 0.0)) > 0.001


func _make_low() -> void:
	if _low_shader == null:
		_low_shader = Shader.new()
		_low_shader.code = LOW_SHADER
	_low = FxLowPass.new(_low_shader)
	add_child(_low)
	_low.fit(size)
	_mat.set_shader_parameter("low_tex", _low.get_texture())
	_param("clock", _clock)
	_param("wind_dir", _wind_dir)


func set_frozen(on: bool) -> void:
	if frozen == on:
		return
	frozen = on
	if on:
		_flash = 0.0                       # no flash stays on the picture
		_param("flash", 0.0)
	_refresh()


## Follow the weather of a campaign's calendar ("" stops following and clears the effects).
func follow(cid: String) -> void:
	if CampaignCalendar.bus().changed.is_connected(_on_calendar_changed):
		CampaignCalendar.bus().changed.disconnect(_on_calendar_changed)
	campaign_id = cid
	if cid.is_empty():
		set_effects({})
		return
	if is_inside_tree():
		CampaignCalendar.bus().changed.connect(_on_calendar_changed)
	set_effects(CampaignCalendar.fx_state(cid))


func _on_calendar_changed(cid: String) -> void:
	if cid == campaign_id:
		set_effects(CampaignCalendar.fx_state(cid))


## Show the effects of a CalendarWeather weather dictionary.
func set_weather(weather: Dictionary) -> void:
	set_effects(CalendarWeather.fx_state(weather))


## fx: {rain, snow, fog, clouds, wind: 0..1, lightning: bool} (missing keys = 0 / off).
func set_effects(fx: Dictionary) -> void:
	_fx = {}
	for k in KEYS:
		_fx[k] = clampf(Store.f(fx.get(k, 0.0)), 0.0, 1.0)
	if _low == null and _is_soft():
		_make_low()
	for k in KEYS:
		_param(k, _fx[k])
	_fx["lightning"] = bool(fx.get("lightning", false))
	if not _fx["lightning"]:
		_flash = 0.0
		_mat.set_shader_parameter("flash", 0.0)
	else:
		_next_flash = _rng.randf_range(1.5, 5.0)
	_refresh()


func effects() -> Dictionary:
	return _fx.duplicate()


func set_strength(v: float) -> void:
	strength = v
	_mat.set_shader_parameter("strength", v)


## Wind direction: 1 = to the right, -1 = to the left.
func set_wind_direction(dir: float) -> void:
	_wind_dir = -1.0 if dir < 0.0 else 1.0
	_param("wind_dir", _wind_dir)
	_refresh()


## One lightning flash now.
func flash_now() -> void:
	if frozen:
		return
	_flash = 1.0
	_burst = _rng.randi_range(0, 2)
	_refresh()


func is_active() -> bool:
	for k in KEYS:
		if float(_fx.get(k, 0.0)) > 0.001:
			return true
	return bool(_fx.get("lightning", false)) or _flash > 0.001


## True while this node keeps the app redrawing continuously.
func is_animating() -> bool:
	return is_processing()


func _refresh() -> void:
	var active := is_active()
	_rect.visible = active
	var shown := active and is_inside_tree() and is_visible_in_tree()
	var on := shown and not frozen
	App.set_continuous(_key(), on, true)
	set_process(on)
	if _low != null:
		_low.run(on and _is_soft())
		if shown and frozen and _is_soft():
			_low.once()


func _process(delta: float) -> void:
	_clock = fmod(_clock + delta, 3600.0)
	_param("clock", _clock)
	if bool(_fx.get("lightning", false)):
		_next_flash -= delta
		if _next_flash <= 0.0:
			_flash = 1.0
			_burst = _rng.randi_range(0, 2)
			_next_flash = _rng.randf_range(4.0, 13.0)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 3.0)
		if _flash < 0.35 and _burst > 0:
			_burst -= 1
			_flash = _rng.randf_range(0.6, 0.9)
		_mat.set_shader_parameter("flash", _flash * _flash * strength)
		if _flash <= 0.0 and not is_active():
			_refresh()
