class_name MapCave
extends MapMaskLayer
## Cave layer of a map (doc.cave, Model.cave()): a carve mask (1 = open floor, 0 = rock) painted
## with the cave brush. The shader draws the floor texture, an organic rock rim (or solid rock
## everywhere with `solid`), a dark edge line and an inner shadow. The contour of the mask can be
## turned into walls: `contours()` / `build_walls()` (marching squares + simplification), or
## asynchronously with `request_contours()` (used by MapView for the derived cave walls).
##
##   view.cave.dig_stroke(a, b, radius_cells)            view.cave.fill_stroke(a, b, radius_cells)
##   view.cave.dig_polygon(points, true)                 view.cave.is_open(map_pos)
##   var walls := view.cave.build_walls("solid", "cave") # Array of Model.wall() dictionaries

const SHADER := "
shader_type canvas_item;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D floor_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 floor_tint = vec4(1.0);
uniform vec4 rock_tint = vec4(1.0);
uniform vec4 edge_color : source_color = vec4(0.04, 0.04, 0.05, 1.0);
uniform float floor_scale = 0.002;
uniform float rock_scale = 0.002;
uniform float noise_scale = 0.002;
uniform float warp_texels = 0.6;
uniform float rim_texels = 1.8;
uniform float edge_texels = 0.4;
uniform float shade = 0.55;
uniform float solid = 0.0;
uniform float plane_step = 1.0;
uniform vec2 texel_uv = vec2(0.01);
uniform float texel_px = 25.0;
varying vec2 wpos;
varying vec4 vcol;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	vcol = COLOR;
}

void fragment() {
	vec3 n = texture(noise_tex, wpos * noise_scale).rgb;
	vec3 n2 = texture(noise_tex, wpos * noise_scale * 2.7 + vec2(0.31, 0.57)).rgb;
	vec2 uv = UV + ((n.rg - 0.5) * 2.0 + (n2.gb - 0.5)) * texel_uv * warp_texels;
	float m = texture(TEXTURE, uv).r;
	float wide = 0.0;
	float e = 0.0;
	float er = max(edge_texels, 0.15);
	for (int i = 0; i < 8; i++) {
		float ang = float(i) * 0.7853982;
		vec2 dir = vec2(cos(ang), sin(ang)) * texel_uv;
		wide += texture(TEXTURE, uv + dir * rim_texels).r;
		e += texture(TEXTURE, uv + dir * er).r;
	}
	wide *= 0.125;
	e *= 0.125;
	float aa = max(fwidth(m) * 0.75, 0.02);
	float open = smoothstep(0.5 - aa, 0.5 + aa, m);
	// floor with inner shadow towards the wall
	vec3 fl = texture(floor_tex, wpos * floor_scale).rgb * floor_tint.rgb;
	float inner = clamp((1.0 - wide) * 2.0, 0.0, 1.0);
	fl *= 1.0 - shade * inner * (0.75 + 0.5 * n2.r);
	// rock: lighter crest next to the opening, darker away from it
	vec3 rk = texture(rock_tex, wpos * rock_scale).rgb * rock_tint.rgb;
	float crest = clamp(wide * 2.0, 0.0, 1.0);
	rk *= 0.75 + 0.7 * crest;
	float rim_a = max(solid, smoothstep(0.02, 0.2, wide + (n2.b - 0.5) * 0.08));
	vec3 col = mix(rk, fl, open);
	// dark line on the boundary
	float line = (1.0 - abs(e * 2.0 - 1.0)) * step(0.001, edge_texels);
	col = mix(col, edge_color.rgb, clamp(line * 1.6, 0.0, 1.0) * edge_color.a);
	float a = max(open, rim_a);
	COLOR = vec4(col, a) * vcol;
}
"

## Result of the last request_contours(): closed loops in map px.
signal contours_ready(loops: Array)

static var _shader: Shader

var settings: Dictionary = {}
var cell_px := 100.0
var _keys := ["?", "?"]
var _contour_gen := 0


func _init() -> void:
	plane_count = 1
	pad = 4
	save_format = Image.FORMAT_L8
	fill_color = Color(0, 0, 0, 1)
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	chunk_material = ShaderMaterial.new()
	chunk_material.shader = _shader
	chunk_material.set_shader_parameter("noise_tex", MapTextures.noise_texture())


## Apply doc.cave. Returns true if the mask was (re)allocated (the caller then loads the PNG).
func setup(cave: Dictionary, p_map_size: Vector2, p_cell_px: float) -> bool:
	settings = cave
	cell_px = p_cell_px
	if not bool(cave.get("enabled", false)):
		visible = false
		clear()
		return false
	visible = true
	var was := is_configured()
	var before := tex_size
	configure(p_map_size, p_cell_px, Store.f(cave.get("texel", 4), 4.0))
	apply_settings()
	return not was or before != tex_size


## Refresh textures / colours after doc.cave changed (no mask changes).
func apply_settings() -> void:
	var m := chunk_material
	var tpc := cell_px / texel_px          # texels per cell
	m.set_shader_parameter("solid", 1.0 if bool(settings.get("solid", false)) else 0.0)
	m.set_shader_parameter("shade", clampf(Store.f(settings.get("shade", 0.55), 0.55), 0.0, 1.0))
	m.set_shader_parameter("edge_color", Store.color(settings.get("edge_color", "#0b0a0c"), Color("#0b0a0c")))
	m.set_shader_parameter("rim_texels", clampf(Store.f(settings.get("rim", 0.45), 0.45) * tpc, 0.5, float(pad) - 1.2))
	m.set_shader_parameter("edge_texels", clampf(Store.f(settings.get("edge", 0.1), 0.1) * tpc, 0.0, 1.5))
	m.set_shader_parameter("warp_texels", clampf(Store.f(settings.get("roughness", 0.6), 0.6), 0.0, 1.0) * 0.22 * tpc)
	m.set_shader_parameter("noise_scale", 1.0 / (cell_px * 5.0))
	var names := ["floor", "rock"]
	for i in 2:
		var src: Dictionary = settings.get(names[i], {}) if settings.get(names[i]) is Dictionary else {}
		m.set_shader_parameter(names[i] + "_tint", Store.color(src.get("tint", "#ffffff")))
		m.set_shader_parameter(names[i] + "_scale", 1.0 / (maxf(0.25, MapTextures.tile_cells(src, 5.0)) * cell_px))
		var key := str(src.get("asset_id", "")) + "|" + str(src.get("builtin", ""))
		if key != _keys[i]:
			_keys[i] = key
			MapTextures.request(src, self, &"_on_floor" if i == 0 else &"_on_rock")


func _on_floor(tex: Texture2D, _id: String) -> void:
	chunk_material.set_shader_parameter("floor_tex", tex if tex != null else MapTextures.builtin("cave_floor"))


func _on_rock(tex: Texture2D, _id: String) -> void:
	chunk_material.set_shader_parameter("rock_tex", tex if tex != null else MapTextures.builtin("rock"))


## One dab of the cave brush: dig = carve open floor, else fill with rock. radius in cells.
func dig(map_pos: Vector2, radius_cells: float, softness: float = 0.35, carve: bool = true) -> void:
	stamp(map_pos, radius_cells * cell_px, softness, 1.0, [Color.WHITE if carve else Color.BLACK])


## Brush stroke segment that carves the cave.
func dig_stroke(a: Vector2, b: Vector2, radius_cells: float, softness: float = 0.35) -> void:
	stroke(a, b, radius_cells * cell_px, softness, 1.0, [Color.WHITE], true)


## Brush stroke segment that fills the cave with rock again.
func fill_stroke(a: Vector2, b: Vector2, radius_cells: float, softness: float = 0.35) -> void:
	stroke(a, b, radius_cells * cell_px, softness, 1.0, [Color.BLACK], true)


## Carve (or fill) a whole polygon (map px), e.g. a room or a "blast open" entrance.
func dig_polygon(points: PackedVector2Array, carve: bool = true) -> void:
	fill_polygons([points], [Color.WHITE if carve else Color.BLACK])


## Everything rock again.
func reset() -> void:
	fill_all([Color.BLACK])


## Is this map position carved (open floor)?
func is_open(map_pos: Vector2) -> bool:
	return is_configured() and value_at(map_pos, 0).r >= 0.5


## True if nothing is carved.
func is_blank() -> bool:
	if not is_configured() or not touched:
		return true
	var probe: Image = planes[0].duplicate()
	probe.convert(Image.FORMAT_L8)
	probe.resize(maxi(1, probe.get_width() / 4), maxi(1, probe.get_height() / 4), Image.INTERPOLATE_BILINEAR)
	for v in probe.get_data():
		if v >= 64:
			return false
	return true


static func _trace(l8: Image, texel: float, eps_px: float) -> Array[PackedVector2Array]:
	var loops := MapContour.trace(l8.get_data(), l8.get_width(), l8.get_height(), 128)
	var out: Array[PackedVector2Array] = []
	for loop in loops:
		var s := MapContour.simplify(loop, eps_px / texel, true)
		if s.size() < 3:
			continue
		for i in s.size():
			s[i] = s[i] * texel
		out.append(s)
	return out


func _contour_source() -> Image:
	var img: Image = planes[0].duplicate()
	img.convert(Image.FORMAT_L8)
	return img


## Contour loops of the carved area in map px (closed; holes = rock pillars come as separate
## loops). simplify_cells = Douglas-Peucker tolerance. Synchronous — fine up to ~100x100 cells,
## use request_contours() for live updates on big maps.
func contours(simplify_cells: float = 0.08) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if not is_configured():
		return out
	return _trace(_contour_source(), texel_px, simplify_cells * cell_px)


## Closed Model.wall() dictionaries along the contour (not added to the document).
func build_walls(preset: String = "solid", group: String = "cave", simplify_cells: float = 0.08) -> Array[Dictionary]:
	return MapContour.to_walls(contours(simplify_cells), 1.0, Vector2.ZERO, preset, group)


## Trace the contour on a worker thread; emits contours_ready(loops) on the main thread. A newer
## request cancels older ones.
func request_contours(simplify_cells: float = 0.08) -> void:
	_contour_gen += 1
	var gen := _contour_gen
	if not is_configured():
		contours_ready.emit([])
		return
	var img := _contour_source()
	var texel := texel_px
	var eps := simplify_cells * cell_px
	if DisplayServer.get_name() == "headless":
		_contours_done(gen, _trace(img, texel, eps))
		return
	# static task + instance id: a lambda bound to this node would keep it referenced by the pool
	MapTasks.spawn(_trace_task.bind(get_instance_id(), gen, img, texel, eps), "MapCave contour")


static func _trace_task(oid: int, gen: int, img: Image, texel: float, eps: float) -> void:
	_trace_deliver.call_deferred(oid, gen, _trace(img, texel, eps))


static func _trace_deliver(oid: int, gen: int, loops: Array) -> void:
	var o := instance_from_id(oid) as MapCave
	if o != null:
		o._contours_done(gen, loops)


func _contours_done(gen: int, loops: Array) -> void:
	if gen == _contour_gen:
		contours_ready.emit(loops)
