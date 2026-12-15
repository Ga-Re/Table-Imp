class_name MapTerrain
extends MapMaskLayer
## Painted ground of a map (doc.terrain, Model.terrain()): a splat map blends the base texture
## with up to Model.TERRAIN_SLOTS painted textures; the borders are broken up with noise.
##
## Slot numbering everywhere: 0 = base texture, 1..6 = doc.terrain.slots[slot - 1].
## The splat has two planes (RGB of plane 0 = slots 1-3, plane 1 = slots 4-6); the base weight is
## 1 - sum. Painting is a lerp of both planes towards the unit vector of the slot, so the weights
## always sum to <= 1.
##
##   view.terrain.paint_stroke(a, b, slot, radius_cells, softness, strength)   (instant dabs)
##   view.terrain.airbrush(slot) -> TerrainAirbrush                            (gradual brush)
##   view.terrain.flood_fill(map_pos, slot)       view.terrain.fill_all(slot)
##   view.terrain.fill_polygon(points, slot)      view.terrain.weights_at(map_pos)
##
## Blending (doc.terrain.blend): 0 = smooth (linear cross-fade of the weights); > 0 = organic
## height blending: near a transition the "taller" texture wins; the height is the
## texture's alpha channel when it carries a height map (Dungeondraft terrain textures, detected
## once per library image on a worker), otherwise its brightness relative to its average + noise.

const SHADER := "
shader_type canvas_item;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex0 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex1 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex2 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex3 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex4 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex5 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex6 : filter_linear_mipmap, repeat_enable;
uniform vec4 tint0 = vec4(1.0);
uniform vec4 tint1 = vec4(1.0);
uniform vec4 tint2 = vec4(1.0);
uniform vec4 tint3 = vec4(1.0);
uniform vec4 tint4 = vec4(1.0);
uniform vec4 tint5 = vec4(1.0);
uniform vec4 tint6 = vec4(1.0);
uniform float scale0 = 0.002;
uniform float scale1 = 0.002;
uniform float scale2 = 0.002;
uniform float scale3 = 0.002;
uniform float scale4 = 0.002;
uniform float scale5 = 0.002;
uniform float scale6 = 0.002;
// 1 = the slot texture carries a height map in its alpha channel (as some asset packs ship their textures)
uniform float hmode0 = 0.0;
uniform float hmode1 = 0.0;
uniform float hmode2 = 0.0;
uniform float hmode3 = 0.0;
uniform float hmode4 = 0.0;
uniform float hmode5 = 0.0;
uniform float hmode6 = 0.0;
// 0 = smooth (linear) blending; > 0 = organic height blending, the value is its strength
uniform float blend = 0.6;
uniform float noise_scale = 0.001;
uniform float plane_step = 0.5;
uniform vec2 texel_uv = vec2(0.01);
uniform float texel_px = 12.5;
uniform int slot_count = 3;
varying vec2 wpos;
varying vec4 vcol;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	vcol = COLOR;
}

float lum(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

// height of a texture sample: the alpha height map or, for plain textures, the
// brightness relative to the texture's average (dark joints and cracks are low) mixed with noise
float height(vec4 c, vec4 avg, float hmode, float n) {
	if (hmode > 0.5) {
		return c.a;
	}
	return clamp(0.5 + (lum(c.rgb) - lum(avg.rgb)) * 1.8, 0.0, 1.0) * 0.5 + n * 0.5;
}

float lifted(float w, float h, float amp) {
	return w + amp * (h - 0.5) * smoothstep(0.0, 0.25, w);
}

void fragment() {
	vec3 a = texture(TEXTURE, UV).rgb;
	vec3 b = slot_count > 3 ? texture(TEXTURE, UV + vec2(0.0, plane_step)).rgb : vec3(0.0);
	float w0 = clamp(1.0 - (a.r + a.g + a.b + b.r + b.g + b.b), 0.0, 1.0);
	float w1 = a.r;
	float w2 = a.g;
	float w3 = a.b;
	float w4 = b.r;
	float w5 = b.g;
	float w6 = b.b;
	bool organic = blend > 0.01;
	vec3 na = vec3(0.5);
	vec3 nb = vec3(0.5);
	if (organic) {
		na = texture(noise_tex, wpos * noise_scale).rgb;
		nb = texture(noise_tex, wpos * noise_scale * 1.7 + vec2(0.37, 0.61)).gbr;
	}
	vec4 c0 = vec4(0.0); vec4 c1 = vec4(0.0); vec4 c2 = vec4(0.0); vec4 c3 = vec4(0.0);
	vec4 c4 = vec4(0.0); vec4 c5 = vec4(0.0); vec4 c6 = vec4(0.0);
	float H0 = 0.5; float H1 = 0.5; float H2 = 0.5; float H3 = 0.5; float H4 = 0.5; float H5 = 0.5; float H6 = 0.5;
	if (w0 > 0.002) { vec2 uv = wpos * scale0; c0 = texture(tex0, uv); if (organic && tint0.a > 0.0) { H0 = height(c0, textureLod(tex0, uv, 14.0), hmode0, 0.5 * (na.g + nb.r)); } }
	if (w1 > 0.002) { vec2 uv = wpos * scale1; c1 = texture(tex1, uv); if (organic) { H1 = height(c1, textureLod(tex1, uv, 14.0), hmode1, na.r); } }
	if (w2 > 0.002) { vec2 uv = wpos * scale2; c2 = texture(tex2, uv); if (organic) { H2 = height(c2, textureLod(tex2, uv, 14.0), hmode2, na.g); } }
	if (w3 > 0.002) { vec2 uv = wpos * scale3; c3 = texture(tex3, uv); if (organic) { H3 = height(c3, textureLod(tex3, uv, 14.0), hmode3, na.b); } }
	if (w4 > 0.002) { vec2 uv = wpos * scale4; c4 = texture(tex4, uv); if (organic) { H4 = height(c4, textureLod(tex4, uv, 14.0), hmode4, nb.r); } }
	if (w5 > 0.002) { vec2 uv = wpos * scale5; c5 = texture(tex5, uv); if (organic) { H5 = height(c5, textureLod(tex5, uv, 14.0), hmode5, nb.g); } }
	if (w6 > 0.002) { vec2 uv = wpos * scale6; c6 = texture(tex6, uv); if (organic) { H6 = height(c6, textureLod(tex6, uv, 14.0), hmode6, nb.b); } }
	float b0 = w0; float b1 = w1; float b2 = w2; float b3 = w3; float b4 = w4; float b5 = w5; float b6 = w6;
	if (organic) {
		// height blending: the taller surface wins near the transition (snow fills the cracks first)
		float amp = 0.8 * blend;
		float depth = mix(0.5, 0.12, blend);
		float h0 = w0 > 0.002 ? lifted(w0, H0, amp) : -1.0;
		float h1 = w1 > 0.002 ? lifted(w1, H1, amp) : -1.0;
		float h2 = w2 > 0.002 ? lifted(w2, H2, amp) : -1.0;
		float h3 = w3 > 0.002 ? lifted(w3, H3, amp) : -1.0;
		float h4 = w4 > 0.002 ? lifted(w4, H4, amp) : -1.0;
		float h5 = w5 > 0.002 ? lifted(w5, H5, amp) : -1.0;
		float h6 = w6 > 0.002 ? lifted(w6, H6, amp) : -1.0;
		float m = max(max(max(h0, h1), max(h2, h3)), max(max(h4, h5), h6)) - depth;
		b0 = max(h0 - m, 0.0);
		b1 = max(h1 - m, 0.0);
		b2 = max(h2 - m, 0.0);
		b3 = max(h3 - m, 0.0);
		b4 = max(h4 - m, 0.0);
		b5 = max(h5 - m, 0.0);
		b6 = max(h6 - m, 0.0);
	}
	float sum = b0 + b1 + b2 + b3 + b4 + b5 + b6;
	vec3 col = vec3(0.0);
	float alpha = 0.0;
	if (b0 > 0.0005) { col += b0 * tint0.a * c0.rgb * tint0.rgb; alpha += b0 * tint0.a; }
	if (b1 > 0.0005) { col += b1 * tint1.a * c1.rgb * tint1.rgb; alpha += b1 * tint1.a; }
	if (b2 > 0.0005) { col += b2 * tint2.a * c2.rgb * tint2.rgb; alpha += b2 * tint2.a; }
	if (b3 > 0.0005) { col += b3 * tint3.a * c3.rgb * tint3.rgb; alpha += b3 * tint3.a; }
	if (b4 > 0.0005) { col += b4 * tint4.a * c4.rgb * tint4.rgb; alpha += b4 * tint4.a; }
	if (b5 > 0.0005) { col += b5 * tint5.a * c5.rgb * tint5.rgb; alpha += b5 * tint5.a; }
	if (b6 > 0.0005) { col += b6 * tint6.a * c6.rgb * tint6.rgb; alpha += b6 * tint6.a; }
	alpha /= max(sum, 0.0001);
	COLOR = vec4(col / max(alpha * sum, 0.0001), alpha) * vcol;
}
"
const FLOOD_MAX := 256

static var _shader: Shader

var settings: Dictionary = {}
var cell_px := 100.0
var _slot_keys: Array[String] = []
var _slot_src: Array[Dictionary] = []

## library image id -> true if its alpha channel is a height map (detected once per session)
static var _alpha_height: Dictionary = {}
static var _alpha_pending: Dictionary = {}


func _init() -> void:
	plane_count = 2
	pad = 1
	save_format = Image.FORMAT_RGB8
	fill_color = Color(0, 0, 0, 1)
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	chunk_material = ShaderMaterial.new()
	chunk_material.shader = _shader
	chunk_material.set_shader_parameter("noise_tex", MapTextures.noise_texture())
	for i in 7:
		_slot_keys.append("?")
		_slot_src.append({})


## Apply doc.terrain. Allocates the splat when enabled, frees it when disabled; returns true if
## the splat was (re)allocated (the caller then loads the PNG).
func setup(terrain: Dictionary, p_map_size: Vector2, p_cell_px: float) -> bool:
	settings = terrain
	cell_px = p_cell_px
	if not bool(terrain.get("enabled", false)):
		visible = false
		clear()
		return false
	visible = true
	var was := is_configured()
	var before := tex_size
	configure(p_map_size, p_cell_px, Store.f(terrain.get("texel", 8), 8.0))
	apply_settings()
	return not was or before != tex_size


## Refresh textures / tints / blending after doc.terrain changed (no splat changes).
func apply_settings() -> void:
	var slots: Array = settings.get("slots", []) if settings.get("slots") is Array else []
	var n := mini(slots.size(), Model.TERRAIN_SLOTS)
	chunk_material.set_shader_parameter("slot_count", n)
	chunk_material.set_shader_parameter("blend", clampf(Store.f(settings.get("blend", 0.6), 0.6), 0.0, 1.0))
	chunk_material.set_shader_parameter("noise_scale", 1.0 / (cell_px * 9.0))
	for i in 7:
		var src: Dictionary = {}
		if i == 0:
			src = settings.get("base", {}) if settings.get("base") is Dictionary else {}
		elif i - 1 < n and slots[i - 1] is Dictionary:
			src = slots[i - 1]
		_slot_src[i] = src
		var present := MapTextures.has_source(src)
		var tint := Store.color(src.get("tint", "#ffffff"))
		tint.a = 1.0 if present else 0.0
		chunk_material.set_shader_parameter("tint%d" % i, tint)
		chunk_material.set_shader_parameter("scale%d" % i, 1.0 / (maxf(0.25, MapTextures.tile_cells(src, 5.0)) * cell_px))
		var key := (str(src.get("asset_id", "")) + "|" + str(src.get("builtin", ""))) if present else ""
		if key != _slot_keys[i]:
			_slot_keys[i] = key
			if present:
				MapTextures.request(src, self, StringName("_on_tex%d" % i))
			else:
				chunk_material.set_shader_parameter("tex%d" % i, MapFog.white_texture())


func _set_tex(i: int, tex: Texture2D) -> void:
	if tex == null:
		tex = MapTextures.builtin(str(_slot_src[i].get("builtin", "blank")))
	chunk_material.set_shader_parameter("tex%d" % i, tex)
	_update_height_mode(i)


## Organic blending uses the alpha channel of a library texture as height map when it has one.
func _update_height_mode(i: int) -> void:
	var id := str(_slot_src[i].get("asset_id", ""))
	var on := false
	if not id.is_empty() and MapAssets.kind(id) == "image":
		if _alpha_height.has(id):
			on = bool(_alpha_height[id])
		elif not _alpha_pending.has(id):
			var path := Library.file_path(id)
			if path.is_empty():
				_alpha_height[id] = false
			else:
				_alpha_pending[id] = true
				MapTasks.spawn(MapTerrain._detect_task.bind(id, path, get_instance_id()), "Terrain height map")
	chunk_material.set_shader_parameter("hmode%d" % i, 1.0 if on else 0.0)


## True if an image's alpha channel varies enough to be a height map (not just a few
## anti-aliased pixels).
static func is_height_alpha(img: Image) -> bool:
	if img == null or img.is_empty():
		return false
	var work: Image = img.duplicate()
	if work.is_compressed():
		work.decompress()
	if work.detect_alpha() != Image.ALPHA_BLEND:
		return false
	work.clear_mipmaps()
	work.convert(Image.FORMAT_RGBA8)
	work.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	var data := work.get_data()
	var lo := 255
	var hi := 0
	var low := 0
	for i in range(3, data.size(), 4):
		lo = mini(lo, data[i])
		hi = maxi(hi, data[i])
		if data[i] < 230:
			low += 1
	return hi - lo > 48 and low * 50 >= data.size() / 4


static func _detect_task(id: String, path: String, oid: int) -> void:
	var img := LibImport.load_image(path)
	MapTerrain._detect_done.call_deferred(id, is_height_alpha(img), oid)


static func _detect_done(id: String, on: bool, oid: int) -> void:
	_alpha_pending.erase(id)
	_alpha_height[id] = on
	var o := instance_from_id(oid) as MapTerrain
	if o != null and is_instance_valid(o):
		for i in 7:
			if str(o._slot_src[i].get("asset_id", "")) == id:
				o._update_height_mode(i)


func _on_tex0(tex: Texture2D, _id: String) -> void: _set_tex(0, tex)
func _on_tex1(tex: Texture2D, _id: String) -> void: _set_tex(1, tex)
func _on_tex2(tex: Texture2D, _id: String) -> void: _set_tex(2, tex)
func _on_tex3(tex: Texture2D, _id: String) -> void: _set_tex(3, tex)
func _on_tex4(tex: Texture2D, _id: String) -> void: _set_tex(4, tex)
func _on_tex5(tex: Texture2D, _id: String) -> void: _set_tex(5, tex)
func _on_tex6(tex: Texture2D, _id: String) -> void: _set_tex(6, tex)


## Number of usable slots (without the base).
func slot_count() -> int:
	var slots: Variant = settings.get("slots", [])
	return mini((slots as Array).size(), Model.TERRAIN_SLOTS) if slots is Array else 0


# plane colours that represent "100 % slot"
static func slot_colors(slot: int) -> Array:
	var a := Color(0, 0, 0, 1)
	var b := Color(0, 0, 0, 1)
	match slot:
		1: a.r = 1.0
		2: a.g = 1.0
		3: a.b = 1.0
		4: b.r = 1.0
		5: b.g = 1.0
		6: b.b = 1.0
	return [a, b]


## A gradual (airbrush) stroke painting `slot` (0 = back to the base): set radius_px / softness /
## intensity on the returned object, then begin(p) / move_to(p) / tick(delta) / finish().
func airbrush(slot: int) -> TerrainAirbrush:
	return TerrainAirbrush.new(self, slot_colors(slot))


## One brush dab. radius in cells; softness 0..1 (edge falloff); strength 0..1 (flow per dab).
func paint(map_pos: Vector2, slot: int, radius_cells: float, softness: float = 0.6, strength: float = 1.0) -> void:
	stamp(map_pos, radius_cells * cell_px, softness, strength, slot_colors(slot))


## Brush stroke segment from a to b: call per mouse move with the previous and the new position.
## The dab at `a` is not repeated unless include_start is true (begin a stroke with paint()).
func paint_stroke(a: Vector2, b: Vector2, slot: int, radius_cells: float, softness: float = 0.6, strength: float = 1.0, include_start: bool = false) -> void:
	stroke(a, b, radius_cells * cell_px, softness, strength, slot_colors(slot), include_start)


## Whole map = this slot (0 = back to the base texture).
func fill_slot(slot: int) -> void:
	fill_all(slot_colors(slot))


## Fill a polygon (map px) with a slot; feather in cells softens the border.
func fill_polygon(points: PackedVector2Array, slot: int, feather_cells: float = 0.25) -> void:
	fill_polygons([points], slot_colors(slot), feather_cells * cell_px)


## Weights at a map position: [base, slot1 .. slot6], sum = 1.
func weights_at(map_pos: Vector2) -> PackedFloat32Array:
	var out := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	if not is_configured():
		return out
	var a := value_at(map_pos, 0)
	var b := value_at(map_pos, 1)
	out[1] = a.r
	out[2] = a.g
	out[3] = a.b
	out[4] = b.r
	out[5] = b.g
	out[6] = b.b
	out[0] = clampf(1.0 - (a.r + a.g + a.b + b.r + b.g + b.b), 0.0, 1.0)
	return out


## Slot with the largest weight at a map position (0 = base).
func dominant_at(map_pos: Vector2) -> int:
	var w := weights_at(map_pos)
	var best := 0
	for i in range(1, 7):
		if w[i] > w[best]:
			best = i
	return best


## Flood fill: replaces the connected area that has the same dominant texture as the clicked
## position with `slot`. Works on a coarse grid (<= 256 cells per side) so it stays fast on big
## maps; the result is feathered. Optional `barrier`: Callable(a: Vector2, b: Vector2) -> bool
## that returns true when the fill must not spread from a to b (e.g. view.is_move_blocked).
## Returns the number of coarse cells filled.
func flood_fill(map_pos: Vector2, slot: int, barrier: Callable = Callable()) -> int:
	if not is_configured():
		return 0
	var k := maxi(1, int(ceil(float(maxi(tex_size.x, tex_size.y)) / FLOOD_MAX)))
	var gw := int(ceil(float(tex_size.x) / k))
	var gh := int(ceil(float(tex_size.y) / k))
	var da := _coarse(planes[0], gw, gh)
	var db := _coarse(planes[1], gw, gh)
	# dominant slot per coarse cell
	var dom := PackedByteArray()
	dom.resize(gw * gh)
	for i in gw * gh:
		var o := i * 3
		var best := 0
		var bv := 255 - (da[o] + da[o + 1] + da[o + 2] + db[o] + db[o + 1] + db[o + 2])
		for c in 3:
			if da[o + c] > bv:
				bv = da[o + c]
				best = c + 1
			if db[o + c] > bv:
				bv = db[o + c]
				best = c + 4
		dom[i] = best
	var start := Vector2i(to_texel(map_pos) / float(k))
	if start.x < 0 or start.y < 0 or start.x >= gw or start.y >= gh:
		return 0
	var target := dom[start.y * gw + start.x]
	var mark := PackedByteArray()
	mark.resize(gw * gh)
	var stack := PackedInt32Array([start.y * gw + start.x])
	mark[stack[0]] = 1
	var count := 0
	var cell_map := float(k) * texel_px
	var use_barrier := barrier.is_valid()
	var x0 := start.x
	var x1 := start.x
	var y0 := start.y
	var y1 := start.y
	while not stack.is_empty():
		var i := stack[stack.size() - 1]
		stack.remove_at(stack.size() - 1)
		count += 1
		var x := i % gw
		var y := i / gw
		x0 = mini(x0, x)
		x1 = maxi(x1, x)
		y0 = mini(y0, y)
		y1 = maxi(y1, y)
		for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx := x + dir.x
			var ny := y + dir.y
			if nx < 0 or ny < 0 or nx >= gw or ny >= gh:
				continue
			var ni := ny * gw + nx
			if mark[ni] == 1 or dom[ni] != target:
				continue
			if use_barrier and barrier.call((Vector2(x, y) + Vector2(0.5, 0.5)) * cell_map, (Vector2(nx, ny) + Vector2(0.5, 0.5)) * cell_map):
				continue
			mark[ni] = 1
			stack.append(ni)
	# coarse RGBA masks (one per plane colour) -> upscaled with bilinear filtering -> blended
	var bw := x1 - x0 + 3
	var bh := y1 - y0 + 3
	var cols := slot_colors(slot)
	var images: Array = []
	for p in 2:
		var col: Color = cols[p]
		var data := PackedByteArray()
		data.resize(bw * bh * 4)
		var r8 := int(col.r * 255.0)
		var g8 := int(col.g * 255.0)
		var b8 := int(col.b * 255.0)
		for by in bh:
			var gy := y0 - 1 + by
			for bx in bw:
				var gx := x0 - 1 + bx
				var o := (by * bw + bx) * 4
				data[o] = r8
				data[o + 1] = g8
				data[o + 2] = b8
				if gx >= 0 and gy >= 0 and gx < gw and gy < gh and mark[gy * gw + gx] == 1:
					data[o + 3] = 255
		var img := Image.create_from_data(bw, bh, false, Image.FORMAT_RGBA8, data)
		if k > 1:
			img.resize(bw * k, bh * k, Image.INTERPOLATE_BILINEAR)
		images.append(img)
	blend_images(images, Vector2i((x0 - 1) * k, (y0 - 1) * k))
	return count


static func _coarse(plane: Image, gw: int, gh: int) -> PackedByteArray:
	var img: Image = plane.duplicate()
	img.convert(Image.FORMAT_RGB8)
	if img.get_width() != gw or img.get_height() != gh:
		img.resize(gw, gh, Image.INTERPOLATE_BILINEAR)
	return img.get_data()
