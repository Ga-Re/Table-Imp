class_name PlayFx
extends ColorRect
## Screen-space weather / ambience overlay (rain, snow, drifting fog, embers, lightning flash).
## One cheap procedural shader on a full-rect ColorRect; used on the player display and (dimmed)
## on the GM map. Requests continuous redraw (App.AMBIENT_FPS) only while something animated is visible. The fog comes
## from FxLowPass at half resolution.

const KEYS: Array[String] = ["rain", "snow", "fog", "embers"]
## English labels, translated at display: PlayFx.label(key).
const LABELS := {"rain": "Rain", "snow": "Snow", "fog": "Mist##weather", "embers": "Embers", "lightning": "Lightning flashes"}
const ICONS := {"rain": "cloud-rain", "snow": "snowflake", "fog": "cloud-fog", "embers": "flame", "lightning": "cloud-lightning"}

## Fog (G) of FxLowPass.
const LOW_SHADER := "
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform float fog = 0.0;
uniform vec2 px_size = vec2(1920.0, 1080.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) { return noise(p) * 0.55 + noise(p * 2.1 + 7.3) * 0.3 + noise(p * 4.3 + 1.7) * 0.15; }

void fragment() {
	vec2 uv = UV * px_size / px_size.y;
	float t = TIME;
	float n = fbm(uv * 1.6 + vec2(t * 0.035, t * 0.012)) * fbm(uv * 0.9 - vec2(t * 0.02, 0.0) + 4.0);
	COLOR = vec4(0.0, smoothstep(0.12, 0.55, n) * 0.75 * fog, 0.0, 1.0);
}
"

const SHADER := "
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D low_tex : filter_linear, repeat_disable;
uniform float rain = 0.0;
uniform float snow = 0.0;
uniform float fog = 0.0;
uniform float embers = 0.0;
uniform float flash = 0.0;
uniform float strength = 1.0;
uniform vec2 px_size = vec2(1920.0, 1080.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

float rain_layer(vec2 uv, float scale, float speed, float t) {
	uv.x += uv.y * 0.12;
	vec2 g = uv * vec2(scale * 2.2, scale * 0.16);
	g.y -= t * speed;
	vec2 id = floor(g);
	g.y += hash(vec2(id.x, 3.0)) * 17.0;
	id = floor(g);
	vec2 f = fract(g);
	float on = step(1.0 - 0.35 * rain, hash(id));
	float streak = smoothstep(0.5, 0.0, abs(f.x - 0.5) * 6.0) * smoothstep(0.0, 0.2, f.y) * smoothstep(1.0, 0.5, f.y);
	return on * streak;
}

float flake_layer(vec2 uv, float scale, float speed, float t, float amount, float sway) {
	vec2 g = uv * scale;
	g.y -= t * speed;
	g.x += sin(t * 0.6 + floor(g.y) * 1.7) * sway;
	vec2 id = floor(g);
	vec2 f = fract(g) - 0.5;
	float h = hash(id);
	vec2 o = vec2(hash(id + 3.1), hash(id + 9.7)) * 0.6 - 0.3;
	float r = mix(0.05, 0.14, hash(id + 5.5));
	return step(1.0 - amount, h) * smoothstep(r, r * 0.3, length(f - o));
}

void fragment() {
	vec2 uv = UV * px_size / px_size.y;
	float t = TIME;
	vec4 col = vec4(0.0);
	if (fog > 0.001) {
		col = vec4(vec3(0.78, 0.82, 0.86), texture(low_tex, UV).g);
	}
	if (rain > 0.001) {
		float r = rain_layer(uv, 34.0, 2.6, t) * 0.5 + rain_layer(uv + 3.7, 52.0, 3.4, t) * 0.35 + rain_layer(uv + 9.1, 78.0, 4.2, t) * 0.2;
		float a = clamp(r, 0.0, 1.0) * 0.55 + 0.10 * rain;
		vec3 c = mix(vec3(0.10, 0.13, 0.20), vec3(0.75, 0.83, 0.95), clamp(r * 1.6, 0.0, 1.0));
		col.rgb = mix(col.rgb, c, a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	if (snow > 0.001) {
		float s = flake_layer(uv, 9.0, -0.10, t, 0.5 * snow, 0.25) + flake_layer(uv + 4.2, 15.0, -0.16, t, 0.45 * snow, 0.2) * 0.8 + flake_layer(uv + 8.8, 24.0, -0.22, t, 0.4 * snow, 0.15) * 0.6;
		float a = clamp(s, 0.0, 1.0) * 0.9;
		col.rgb = mix(col.rgb, vec3(0.96, 0.98, 1.0), a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	if (embers > 0.001) {
		float e = flake_layer(uv, 11.0, 0.22, t, 0.22 * embers, 0.35) + flake_layer(uv + 2.9, 19.0, 0.3, t, 0.18 * embers, 0.3) * 0.8;
		float a = clamp(e, 0.0, 1.0) * (0.75 + 0.25 * sin(t * 9.0 + uv.x * 40.0));
		col.rgb = mix(col.rgb, vec3(1.0, 0.55, 0.15), a / max(0.001, a + col.a * (1.0 - a)));
		col.a = a + col.a * (1.0 - a);
	}
	col.a *= strength;
	if (flash > 0.001) {
		col.rgb = mix(col.rgb, vec3(0.92, 0.95, 1.0), flash);
		col.a = max(col.a, flash * 0.85);
	}
	COLOR = col;
}
"

static var _shader: Shader
static var _low_shader: Shader

## How strongly the particles are drawn (GM overlay uses < 1).
var strength := 1.0: set = set_strength

var _state: Dictionary = {}
var _mat: ShaderMaterial
var _low: FxLowPass                      # only once fog was needed
var _flash := 0.0
var _next_flash := 0.0
var _burst := 0


func _init() -> void:
	color = Color.WHITE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	material = _mat
	visible = false
	set_process(false)
	resized.connect(_on_resized)
	visibility_changed.connect(_refresh)


func _ready() -> void:
	_refresh()                       # becoming ready switches _process on


func _exit_tree() -> void:
	App.set_continuous(_key(), false)


func _key() -> String:
	return "playfx_%d" % get_instance_id()


func _on_resized() -> void:
	_mat.set_shader_parameter("px_size", Vector2(maxf(1.0, size.x), maxf(1.0, size.y)))
	if _low != null:
		_low.fit(size)


## Translated display name of an effect key.
static func label(key: String) -> String:
	return I18n.t(str(LABELS[key])) if LABELS.has(key) else key


static func default_state() -> Dictionary:
	return {"rain": 0.0, "snow": 0.0, "fog": 0.0, "embers": 0.0, "lightning": false}


static func is_active(state: Dictionary) -> bool:
	for k in KEYS:
		if float(state.get(k, 0.0)) > 0.001:
			return true
	return bool(state.get("lightning", false))


func set_strength(v: float) -> void:
	strength = v
	_mat.set_shader_parameter("strength", v)


## state: {rain, snow, fog, embers: 0..1, lightning: bool}
func set_state(state: Dictionary) -> void:
	_state = state.duplicate()
	for k in KEYS:
		_mat.set_shader_parameter(k, clampf(float(state.get(k, 0.0)), 0.0, 1.0))
	if _low == null and _fog() > 0.001:
		if _low_shader == null:
			_low_shader = Shader.new()
			_low_shader.code = LOW_SHADER
		_low = FxLowPass.new(_low_shader)
		add_child(_low)
		_low.fit(size)
		_mat.set_shader_parameter("low_tex", _low.get_texture())
	if _low != null:
		_low.material.set_shader_parameter("fog", _fog())
	if not bool(state.get("lightning", false)):
		_flash = 0.0
		_mat.set_shader_parameter("flash", 0.0)
	else:
		_next_flash = randf_range(2.0, 6.0)
	_refresh()


func _fog() -> float:
	return clampf(float(_state.get("fog", 0.0)), 0.0, 1.0)


## Single lightning flash right now (also used by the GM "Blitz" button).
func flash_now() -> void:
	if covered:
		return                       # nobody can see it, and it must not wait for the picture to come back
	_flash = 1.0
	_burst = randi_range(0, 2)
	visible = true
	_refresh()


func is_animated() -> bool:
	return is_active(_state) or _flash > 0.001


## playgap (wave 8): an opaque layer of the player window (blackout, "Ready", calibration) covers the effect —
## it stops (no continuous redraw) and comes back with the same state when uncovered.
var covered := false


func set_covered(on: bool) -> void:
	if covered == on:
		return
	covered = on
	_refresh()


func _refresh() -> void:
	var active := is_animated() and not covered
	if visible != active and (active or _flash <= 0.001):
		visible = active
		return                       # visibility_changed calls _refresh again
	var on := active and is_visible_in_tree() and is_inside_tree()
	App.set_continuous(_key(), on, true)
	set_process(on)
	if _low != null:
		_low.run(on and _fog() > 0.001)


func _process(delta: float) -> void:
	if bool(_state.get("lightning", false)):
		_next_flash -= delta
		if _next_flash <= 0.0:
			_flash = 1.0
			_burst = randi_range(0, 2)
			_next_flash = randf_range(4.0, 14.0)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 3.2)
		if _flash < 0.35 and _burst > 0:
			_burst -= 1
			_flash = randf_range(0.6, 0.9)
		_mat.set_shader_parameter("flash", _flash * _flash * strength)
		if _flash <= 0.0:
			_refresh()
