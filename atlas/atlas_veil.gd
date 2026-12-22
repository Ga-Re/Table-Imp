class_name AtlasVeil
extends RefCounted
## The veil over unexplored land of a world map. Explored = white, covered = black in a small picture (longest edge SIDE)
## that all views of the map share, so a stroke of the GM shows on the player display while it is drawn.
##
## Stored in the map: veil = {on, auto (lifts around the party), sight (radius, 0..1 of the picture's width),
## data (PNG as base64, "" = everything is covered)}. stroke() changes only the shared picture; keep() puts it into the
## map document, the caller then saves.

const SIDE := 1024
const BRUSH := 96                         # larger brushes are this one (radius in pixels) made bigger
const SIGHT := 0.015                      # how far the party sees at first: share of the width of the picture

static var _shared: Dictionary = {}      # "cid/map" -> {data, img, tex}
static var _brushes: Dictionary = {}     # "radius/cover" -> Image
static var _clouds: ImageTexture
static var _shader: Shader


static func blank() -> Dictionary:
	return {"on": false, "auto": true, "sight": SIGHT, "data": ""}


static func of(m: Dictionary) -> Dictionary:
	return m.get("veil", {}) if m.get("veil") is Dictionary else {}


static func is_on(m: Dictionary) -> bool:
	return bool(of(m).get("on", false))


static func follows_party(m: Dictionary) -> bool:
	return is_on(m) and bool(of(m).get("auto", true))


static func sight(m: Dictionary) -> float:
	return clampf(Store.f(of(m).get("sight", SIGHT), SIGHT), 0.001, 0.5)


static func texture(cid: String, m: Dictionary) -> Texture2D:
	return _entry(cid, m)["tex"]


## The mask itself (white = explored). Treat as read only.
static func mask(cid: String, m: Dictionary) -> Image:
	return _entry(cid, m)["img"]


static func _entry(cid: String, m: Dictionary) -> Dictionary:
	var key := "%s/%s" % [cid, m["id"]]
	var data := str(of(m).get("data", ""))
	var e: Dictionary = _shared.get(key, {})
	if e.is_empty() or str(e["data"]) != data:
		var img := _decode(data, m)
		if not e.is_empty() and (e["img"] as Image).get_size() == img.get_size():
			(e["tex"] as ImageTexture).update(img)          # views keep their texture
			e["img"] = img
			e["data"] = data
		else:
			e = {"data": data, "img": img, "tex": ImageTexture.create_from_image(img)}
		_shared[key] = e
	return e


static func _decode(data: String, m: Dictionary) -> Image:
	if not data.is_empty():
		var img := Image.new()
		if img.load_png_from_buffer(Marshalls.base64_to_raw(data)) == OK and maxi(img.get_width(), img.get_height()) <= SIDE * 4:
			img.convert(Image.FORMAT_RGBA8)
			return img
	var a := Atlas.aspect(m)
	var size := Vector2i(SIDE, maxi(8, roundi(SIDE / a))) if a >= 1.0 else Vector2i(maxi(8, roundi(SIDE * a)), SIDE)
	var black := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	black.fill(Color.BLACK)
	return black


## Uncover (or cover) everything closer than `radius` (0..1 of the width) to the line from → to.
static func stroke(cid: String, m: Dictionary, from: Vector2, to: Vector2, radius: float, cover: bool = false) -> void:
	var e := _entry(cid, m)
	var img: Image = e["img"]
	var size := Vector2(img.get_size())
	var r := clampi(roundi(radius * size.x), 2, 800)
	var brush := _brush(r, cover)
	var a := from * size
	var b := to * size
	var n := maxi(1, ceili(a.distance_to(b) / maxf(1.0, r * 0.25)))
	for i in n + 1:
		img.blend_rect(brush, Rect2i(Vector2i.ZERO, brush.get_size()), Vector2i((a.lerp(b, float(i) / n)).round()) - Vector2i(r, r))
	(e["tex"] as ImageTexture).update(img)


static func way(cid: String, m: Dictionary, points: PackedVector2Array, radius: float) -> void:
	for i in range(1, points.size()):
		stroke(cid, m, points[i - 1], points[i], radius)


static func fill(cid: String, m: Dictionary, explored: bool) -> void:
	var e := _entry(cid, m)
	(e["img"] as Image).fill(Color.WHITE if explored else Color.BLACK)
	(e["tex"] as ImageTexture).update(e["img"])
	keep(cid, m)


static func keep(cid: String, m: Dictionary) -> void:
	var e := _entry(cid, m)
	e["data"] = _encode(e["img"])
	of(m)["data"] = e["data"]


static func _encode(img: Image) -> String:
	var small: Image = img.duplicate()
	small.convert(Image.FORMAT_L8)
	return Marshalls.raw_to_base64(small.save_png_to_buffer())


## The map document already holds the end of a journey, the shared picture still its beginning (AtlasWalk lifts it bit by bit).
static func keep_ahead(cid: String, m: Dictionary, points: PackedVector2Array, radius: float) -> void:
	var e := _entry(cid, m)
	var start: Image = (e["img"] as Image).duplicate()
	way(cid, m, points, radius)
	keep(cid, m)
	e["img"] = start
	(e["tex"] as ImageTexture).update(start)


## Show what the map document holds (after a journey).
static func settle(cid: String, map_id: String) -> void:
	var key := "%s/%s" % [cid, map_id]
	if _shared.has(key):
		(_shared[key] as Dictionary)["data"] = "?"


## Another workspace: the pictures of its maps go.
static func forget() -> void:
	_shared.clear()


## How much is uncovered at a point, 0..1.
static func explored(cid: String, m: Dictionary, pos: Vector2) -> float:
	var img: Image = _entry(cid, m)["img"]
	var p := Vector2i(pos * Vector2(img.get_size())).clamp(Vector2i.ZERO, img.get_size() - Vector2i.ONE)
	return img.get_pixelv(p).r


## Round, full in the middle, then soft: the clouds fray this soft part.
static func _brush(r: int, cover: bool) -> Image:
	var key := "%d/%s" % [r, cover]
	if not _brushes.has(key):
		if _brushes.size() > 24:
			_brushes.clear()
		var d := r * 2 + 1
		if r > BRUSH:                        # pixel by pixel a large one takes too long
			var big: Image = _brush(BRUSH, cover).duplicate()
			big.resize(d, d, Image.INTERPOLATE_BILINEAR)
			_brushes[key] = big
			return big
		var bytes := PackedByteArray()
		bytes.resize(d * d * 4)
		var c := 0 if cover else 255
		for y in d:
			for x in d:
				var t := Vector2(x - r, y - r).length() / float(r)
				var i := (y * d + x) * 4
				bytes[i] = c
				bytes[i + 1] = c
				bytes[i + 2] = c
				bytes[i + 3] = roundi(255.0 * (1.0 - smoothstep(0.45, 1.0, t)))
		_brushes[key] = Image.create_from_data(d, d, false, Image.FORMAT_RGBA8, bytes)
	return _brushes[key]

# ================================================================ look

## Clouds with frayed edges. strength: 1 = the players see nothing below, less = the GM still sees the land.
static func material(strength: float) -> ShaderMaterial:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = """shader_type canvas_item;
uniform sampler2D clouds : repeat_enable, filter_linear_mipmap;
uniform vec3 light = vec3(0.80, 0.74, 0.62);
uniform vec3 shade = vec3(0.66, 0.60, 0.49);
uniform float strength = 1.0;
uniform float aspect = 1.0;
void fragment() {
	float v = 1.0 - texture(TEXTURE, UV).r;
	vec2 p = UV * vec2(aspect, 1.0);
	float n = texture(clouds, p * 1.7).r * 0.65 + texture(clouds, p * 5.3 + 0.37).r * 0.35;
	float a = smoothstep(0.40, 0.62, v + (n - 0.5) * 0.75 * (1.0 - abs(v * 2.0 - 1.0)));
	vec3 c = mix(shade, light, smoothstep(0.2, 0.8, n));
	c *= mix(0.80, 1.0, smoothstep(0.55, 1.0, v));
	COLOR = vec4(c, a * strength);
}
"""
	if _clouds == null:
		var n := FastNoiseLite.new()
		n.seed = 11
		n.frequency = 0.012
		n.fractal_octaves = 4
		var img := n.get_seamless_image(256, 256)
		img.generate_mipmaps()
		_clouds = ImageTexture.create_from_image(img)
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.set_shader_parameter("clouds", _clouds)
	mat.set_shader_parameter("strength", strength)
	return mat
