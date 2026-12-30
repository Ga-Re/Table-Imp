class_name MapFlame
extends Node2D
## A fire on the map, from a candle to a hearth. Part of a composite (preset "fire" of a particles component). Fires are a computed
## film (flame.gdshader, assets/effects/fire_0 … 4.webp: the same fire bent more and more), a candle is one dancing tongue
## (flame_single.gdshader). It moves only through advance(), so a map with animations off shows it standing still.
##
## Data (component.particles): width, depth (cells), rough 0 quiet … 1 wild, lean 0 … 1 (bends towards the component's direction, up
## when it is not rotated), glow, speed, color, wind 0 … 1 (how much of the map's wind reaches it), single (one tongue, a candle),
## view (VIEWS, "" = as the map says), spots [[x, y] cells] for several equal flames (a candle holder). What is missing comes from
## the size, see value().

## [English name, icon, values]: ready-made fires for the asset editor
const STYLES := {
	"candle": ["Candle", {"width": 0.07, "depth": 0.07, "rough": 0.4, "lean": 0.0, "glow": 0.3, "speed": 1.0, "wind": 0.8, "single": true}],
	"torch": ["Torch", {"width": 0.24, "depth": 0.24, "rough": 0.7, "lean": 0.4, "glow": 0.4, "speed": 1.1, "wind": 1.0, "single": false}],
	"campfire": ["Campfire", {"width": 0.62, "depth": 0.62, "rough": 0.7, "lean": 0.0, "glow": 0.45, "speed": 1.0, "wind": 1.0, "single": false}],
	"brazier": ["Brazier", {"width": 0.5, "depth": 0.5, "rough": 0.75, "lean": 0.0, "glow": 0.5, "speed": 1.0, "wind": 1.0, "single": false}],
	"hearth": ["Hearth", {"width": 0.75, "depth": 0.42, "rough": 0.7, "lean": 0.0, "glow": 0.45, "speed": 0.9, "wind": 0.25, "single": false}],
}
## Where a map is looked at from: how far its flames show upwards. See view_of().
const VIEWS := {"top": 0.0, "tilted": 0.7, "iso": 1.35}
const VIEW_LABELS := {"top": "Straight from above", "tilted": "Slightly tilted", "iso": "Isometric"}
const FILMS := "res://assets/effects/fire_%d.webp"
const LEVELS := 5
## The computed room is this much wider than the fire in it.
const FILM_ROOM := 2.55
## The picture is this much larger than the flame: it lies down in the wind, and it glows.
const ROOM := 3.7
const ROOM_SINGLE := 6.0

static var _white: Texture2D
static var _film: Texture2DArray

var half := Vector2(0.3, 0.3)            # cells, of one of the fires in _spots
var speed := 1.0
var share := 1.0                         # of the wind that reaches it
var view := ""
var lean := 0.0
var single := false
var _cell := 100.0
var _shift := 0.0
var _spots := PackedVector2Array([Vector2.ZERO])
var _room := Vector2.ONE
var _air := [Vector2.ZERO, Vector2.ZERO]  # [wind, bend] the shader has


## One number of the data; what older fires do not have comes from their size.
static func value(pd: Dictionary, key: String) -> float:
	var old := maxf(0.05, Store.f(pd.get("size", 0.25), 0.25) * 2.2)
	if pd.has(key) or not key in ["single", "wind"]:
		var none: float = {"width": old, "depth": Store.f(pd.get("width", old), old), "rough": 0.7, "lean": 0.0, "glow": 0.4, "speed": 1.0}.get(key, 0.0)
		return (1.0 if pd[key] else 0.0) if pd.get(key) is bool else Store.f(pd.get(key, none), none)
	var wide := value(pd, "width")
	var deep := value(pd, "depth")
	if key == "single":
		return 1.0 if maxf(wide, deep) < 0.16 else 0.0
	return 0.25 if wide > deep * 1.5 else (0.8 if maxf(wide, deep) < 0.16 else 1.0)      # hearth, candle, open fire


## The view of a map: environment.fire_view, "" = from above, on an isometric grid as that grid.
static func view_of(map: Dictionary) -> String:
	var own := str((map.get("environment", {}) as Dictionary).get("fire_view", ""))
	if VIEWS.has(own):
		return own
	return "iso" if MapGeo.grid_type(map.get("grid", {})) == "iso" else "top"


## The films as layers of one texture, read when the first fire burns.
static func films() -> Texture2DArray:
	if _film == null:
		var layers: Array[Image] = []
		for i in LEVELS:
			var img := Image.new()
			if img.load_webp_from_buffer(FileAccess.get_file_as_bytes(FILMS % i)) != OK:
				img = Image.create(2048, 1920, false, Image.FORMAT_L8)
				push_error("MapFlame: %s is missing" % (FILMS % i))
			img.convert(Image.FORMAT_L8)
			layers.append(img)
		_film = Texture2DArray.new()
		_film.create_from_images(layers)
	return _film


func setup(pd: Dictionary, cell_px: float) -> void:
	var full := Vector2(maxf(0.02, value(pd, "width")), maxf(0.02, value(pd, "depth")))
	speed = maxf(0.0, value(pd, "speed"))
	share = clampf(value(pd, "wind"), 0.0, 1.0)
	lean = clampf(value(pd, "lean"), 0.0, 1.0)
	single = value(pd, "single") > 0.5
	view = str(pd.get("view", ""))
	_cell = cell_px
	_shift = float(hash(get_instance_id()) % 977) * 0.37
	var places := Store.points(pd.get("spots", []))
	if places.is_empty():
		places = PackedVector2Array([Vector2.ZERO])
	# a long fire burns in several places next to each other
	var side := PackedVector2Array([Vector2.ZERO])
	var short := minf(full.x, full.y)
	var long := maxf(full.x, full.y)
	if not single and long > short * 1.25:
		var one := short * 1.05
		var n := clampi(ceili(long / one * 1.6), 2, 8)
		var axis := Vector2.RIGHT if full.x > full.y else Vector2.DOWN
		side.clear()
		for i in n:
			side.append((axis * (float(i) / (n - 1) - 0.5) + axis.orthogonal() * (0.03 if i % 2 == 0 else -0.05) * one) * (long - one * 0.8))
		full = Vector2.ONE * one
	_spots.clear()
	for at in places:
		for s in side:
			_spots.append(at + s)
	half = full * 0.5
	_room = full * (ROOM_SINGLE if single else ROOM)
	var m := ShaderMaterial.new()
	m.shader = preload("flame_single.gdshader") if single else preload("flame.gdshader")
	if not single:
		m.set_shader_parameter("film", films())
		m.set_shader_parameter("size", minf(full.x, full.y) * FILM_ROOM)
	m.set_shader_parameter("half_size", half)
	m.set_shader_parameter("room", _room)
	m.set_shader_parameter("rough", clampf(value(pd, "rough"), 0.0, 1.0))
	m.set_shader_parameter("glow", clampf(value(pd, "glow"), 0.0, 2.0) / side.size())
	m.set_shader_parameter("color", Store.color(pd.get("color", "#ffb561"), Color("#ffb561")))
	m.set_shader_parameter("wind", Vector2.ZERO)
	m.set_shader_parameter("bend", Vector2.ZERO)
	material = m
	_air = [Vector2.ZERO, Vector2.ZERO]
	advance(0.0)
	queue_redraw()


func advance(t: float) -> void:
	(material as ShaderMaterial).set_shader_parameter("t", fposmod(t * speed + _shift, 3600.0))


## The wind over the map (direction × strength, 0 calm … 1.7 storm) and where the map is looked at from. to_map: how this flame lies
## on the map (turned, mirrored) – wind and view do not turn with the asset.
func set_air(wind: Vector2, map_view: String, to_map: Transform2D) -> void:
	var blow := into(wind * share, to_map)
	var bend := into(Vector2(0, -float(VIEWS.get(view if VIEWS.has(view) else map_view, 0.0))), to_map) + Vector2(0, -lean)
	if blow != _air[0] or bend != _air[1]:
		_air = [blow, bend]
		(material as ShaderMaterial).set_shader_parameter("wind", blow)
		(material as ShaderMaterial).set_shader_parameter("bend", bend)


## A direction on the map, of the same length, as a part lying there with to_map has to point.
static func into(v: Vector2, to_map: Transform2D) -> Vector2:
	if v == Vector2.ZERO or is_zero_approx(to_map.determinant()):
		return v
	return to_map.affine_inverse().basis_xform(v).normalized() * v.length()


## How far it can show around its middle (px).
func reach_px() -> float:
	var far := 0.0
	for s in _spots:
		far = maxf(far, s.length())
	return (far + _room.length()) * _cell


func _draw() -> void:
	if _white == null:
		var img := Image.create(1, 1, false, Image.FORMAT_L8)
		img.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(img)
	for i in _spots.size():
		draw_texture_rect(_white, Rect2((_spots[i] - _room) * _cell, _room * 2.0 * _cell), false, Color(fposmod(_shift * 0.137 + i * 0.381, 1.0), 1, 1))
