class_name MapWater
extends MapDecor
## Water / lava area (Model.water_shape()): rect, ellipse, polygon or brush stroke.
## The area is rasterised on the CPU into a small anti-aliased coverage mask (plus a blurred copy
## for the depth gradient); a shader turns it into water with a soft, wobbling shore, foam and
## animated ripples. Animation runs on shader TIME — MapView requests continuous redraw only while
## animated water is on screen (and `view.water_animated` is on).

const MAX_MASK := 384
const SHADER := "
shader_type canvas_item;
%s
uniform sampler2D depth_tex : filter_linear, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 shallow : source_color = vec4(0.3, 0.7, 0.75, 1.0);
uniform vec4 deep : source_color = vec4(0.08, 0.3, 0.43, 1.0);
uniform vec4 foam : source_color = vec4(0.9, 0.97, 0.97, 1.0);
uniform float opacity = 0.9;
uniform float cell_px = 100.0;
uniform float wave_scale = 1.0;
uniform float speed = 1.0;
uniform float anim = 1.0;
uniform vec2 warp_uv = vec2(0.01);
varying vec2 wpos;
varying vec4 vcol;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	vcol = COLOR;
}

void fragment() {
	float t = TIME * speed * anim;
	vec2 p = wpos / cell_px / max(0.05, wave_scale);
	vec2 n1 = texture(noise_tex, p * 0.045 + vec2(t * 0.011, t * 0.007)).rg;
	vec2 n2 = texture(noise_tex, p * 0.09 - vec2(t * 0.009, -t * 0.012)).gb;
	vec2 warp = n1 + n2 - 1.0;
	float m = texture(TEXTURE, UV + warp * warp_uv).r;
	float d = texture(depth_tex, UV + warp * warp_uv * 0.5).r;
	float edge = smoothstep(0.44, 0.56, m);
	float shore = smoothstep(0.5, 0.98, m);
	float deepf = smoothstep(0.5, 0.97, d) * shore;
	vec3 col = mix(shallow.rgb, deep.rgb, deepf);
	// ripples: bright lines where two drifting noise fields cross
	float r1 = texture(noise_tex, p * 0.16 + warp * 0.05 + vec2(t * 0.02, -t * 0.008)).r;
	float r2 = texture(noise_tex, p * 0.21 - warp * 0.04 + vec2(-t * 0.015, t * 0.017)).g;
	float ripple = 1.0 - smoothstep(0.0, 0.035, abs(r1 - r2));
	col += foam.rgb * ripple * 0.10 * (0.35 + 0.65 * shore);
	// soft light / dark swell
	col *= 0.93 + 0.14 * texture(noise_tex, p * 0.06 + vec2(t * 0.006, t * 0.01)).b;
	// foam along the shore, pulsing outwards
	float band = (1.0 - shore) * edge;
	float lap = smoothstep(0.55, 0.95, sin((m * 5.0 - t * 0.35 + n1.x * 2.0) * 6.2831) * 0.5 + 0.5);
	col = mix(col, foam.rgb, clamp(band * (0.28 + 0.45 * lap), 0.0, 1.0) * foam.a);
	float a = edge * mix(opacity * 0.62, opacity, deepf);
	COLOR = vec4(col, a) * vcol;
}
"

static var _shaders: Dictionary = {}

var _quad: Sprite2D
var _mat: ShaderMaterial
var _sig := 0
var _anim_enabled := true
var _mask_size := Vector2i.ZERO


func _init() -> void:
	kind = "water"


static func _shader(glow: bool) -> Shader:
	if not _shaders.has(glow):
		var s := Shader.new()
		s.code = SHADER % ("render_mode unshaded;" if glow else "")
		_shaders[glow] = s
	return _shaders[glow]


func _apply() -> void:
	visibility_layer = MapView.LAYER_GM if bool(data.get("gm_only", false)) else MapView.LAYER_ALL
	var sig := hash([data.get("kind"), data.get("points"), data.get("rotation"), data.get("smooth"), data.get("width"), data.get("shore"), data.get("depth"), cell_px])
	if sig != _sig:
		_sig = sig
		_build_mask()
	if _mat == null:
		return
	var glow := Store.f(data.get("glow", 0.0)) >= 0.5
	if _mat.shader != _shader(glow):
		_mat.shader = _shader(glow)
	_mat.set_shader_parameter("shallow", Store.color(data.get("shallow", "#4fb3bf")))
	_mat.set_shader_parameter("deep", Store.color(data.get("deep", "#16506e")))
	_mat.set_shader_parameter("foam", Store.color(data.get("foam", "#e8f7f8")))
	_mat.set_shader_parameter("opacity", clampf(Store.f(data.get("opacity", 0.9), 0.9), 0.0, 1.0))
	_mat.set_shader_parameter("cell_px", cell_px)
	_mat.set_shader_parameter("wave_scale", maxf(0.05, Store.f(data.get("wave_scale", 1.0), 1.0)))
	_mat.set_shader_parameter("speed", Store.f(data.get("speed", 1.0), 1.0))
	_mat.set_shader_parameter("anim", 1.0 if (_anim_enabled and bool(data.get("animated", true))) else 0.0)


## Global animation switch (static quality option of the view).
func set_animation_enabled(on: bool) -> void:
	_anim_enabled = on
	if _mat != null:
		_mat.set_shader_parameter("anim", 1.0 if (on and bool(data.get("animated", true))) else 0.0)


func is_animated() -> bool:
	return _quad != null and _anim_enabled and bool(data.get("animated", true)) and absf(Store.f(data.get("speed", 1.0), 1.0)) > 0.001 and is_visible_in_tree()


## Size of the coverage mask in texels (tests).
func mask_size() -> Vector2i:
	return _mask_size


## Coverage mask of a water item: {image (L8), depth (L8), rect (map px), texel (map px)} or {}.
static func build_mask(d: Dictionary, cell: float) -> Dictionary:
	var polys := MapItems.polygons("water", d, cell)
	if polys.is_empty():
		return {}
	var box := MapGeo.polygon_bounds(polys[0])
	for i in range(1, polys.size()):
		box = box.merge(MapGeo.polygon_bounds(polys[i]))
	var shore := maxf(0.05, Store.f(d.get("shore", 0.6), 0.6)) * cell
	var texel := clampf(shore * 0.5, cell / 16.0, cell * 0.5)
	if str(d.get("kind", "")) == "stroke":
		texel = minf(texel, maxf(cell / 16.0, Store.f(d.get("width", 2.0), 2.0) * cell / 6.0))
	var rect := box.grow(texel * 3.0)
	var longest := maxf(rect.size.x, rect.size.y)
	if longest / texel > MAX_MASK:
		texel = longest / MAX_MASK
		rect = box.grow(texel * 3.0)
	var w := maxi(4, int(ceil(rect.size.x / texel)))
	var h := maxi(4, int(ceil(rect.size.y / texel)))
	rect.size = Vector2(w, h) * texel
	var xf := Transform2D(0.0, Vector2(1.0 / texel, 1.0 / texel), 0.0, -rect.position / texel)
	var img := MapRaster.coverage(polys, w, h, xf)
	var depth_px := maxf(texel, Store.f(d.get("depth", 1.5), 1.5) * cell)
	var levels := clampi(int(round(log(depth_px / texel) / log(2.0))), 1, 5)
	return {"image": img, "depth": MapRaster.blurred(img, levels), "rect": rect, "texel": texel}


func _build_mask() -> void:
	_refresh_geometry()
	var m := build_mask(data, cell_px)
	if m.is_empty():
		if _quad != null:
			_quad.queue_free()
			_quad = null
			_mat = null
		_mask_size = Vector2i.ZERO
		return
	var img: Image = m["image"]
	var rect: Rect2 = m["rect"]
	_mask_size = img.get_size()
	if _outline.is_empty():
		_bounds = rect
	if _quad == null:
		_quad = Sprite2D.new()
		_quad.centered = false
		_quad.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_mat = ShaderMaterial.new()
		_mat.shader = _shader(false)
		_mat.set_shader_parameter("noise_tex", MapTextures.noise_texture())
		_quad.material = _mat
		add_child(_quad)
	_quad.texture = ImageTexture.create_from_image(img)
	_mat.set_shader_parameter("depth_tex", ImageTexture.create_from_image(m["depth"]))
	_quad.position = rect.position
	_quad.scale = Vector2(m["texel"], m["texel"])
	var warp := cell_px * 0.16 * maxf(0.05, Store.f(data.get("wave_scale", 1.0), 1.0))
	_mat.set_shader_parameter("warp_uv", Vector2(warp / rect.size.x, warp / rect.size.y))
