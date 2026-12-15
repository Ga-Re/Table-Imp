class_name MapDecor
extends Node2D
## Base node of the drawn map content (MapPath, MapShape, MapWater, MapRoof, MapLabel, MapTrace).
## Uniform interface used by MapView for building, sorting, hit-testing and selection frames:
##   setup(dict, cell_px)   (re)apply the document entry — cheap when nothing relevant changed
##   get_bounds() / get_outline() / contains(map_pos, tolerance)
## Geometry lives in map space: the node itself stays at the origin (except where noted).

## Split meshes / polygons larger than this so that at most 15 lights hit one canvas item.
const MAX_EXTENT := 2048.0

var kind := ""
var data: Dictionary = {}
var cell_px := 100.0
## Set by MapView before setup(): the item's layer is GM-only.
var layer_gm_only := false

var _bounds := Rect2()
var _outline := PackedVector2Array()


func setup(d: Dictionary, p_cell_px: float) -> void:
	data = d
	cell_px = p_cell_px
	_apply()


func _apply() -> void:
	pass


func z() -> int:
	return Store.i(data.get("z", 0))


func is_locked() -> bool:
	return bool(data.get("locked", false))


## Map-space bounding box.
func get_bounds() -> Rect2:
	return _bounds


## Map-space outline polygon (selection frame).
func get_outline() -> PackedVector2Array:
	return _outline


## Hit test; tolerance in map px.
func contains(map_pos: Vector2, tolerance: float = 0.0) -> bool:
	if not _bounds.grow(tolerance).has_point(map_pos):
		return false
	return MapItems.hit(kind, data, map_pos, cell_px, tolerance)


## Needs continuous redraw while on screen (animated water).
func is_animated() -> bool:
	return false


func _refresh_geometry() -> void:
	_outline = MapItems.polygon(kind, data, cell_px)
	_bounds = MapGeo.polygon_bounds(_outline) if not _outline.is_empty() else Rect2()


func _tint() -> Color:
	var c := Store.color(data.get("tint", "#ffffff"))
	c.a *= clampf(Store.f(data.get("opacity", 1.0), 1.0), 0.0, 1.0)
	return c


func _free_children(parent: Node = null) -> void:
	if parent == null:
		parent = self
	for c in parent.get_children():
		parent.remove_child(c)
		c.queue_free()


## Cut a polygon into pieces of at most `extent` px (light limit). Small polygons are returned as is.
static func split_polygon(poly: PackedVector2Array, extent: float = MAX_EXTENT) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if poly.size() < 3:
		return out
	var b := MapGeo.polygon_bounds(poly)
	if b.size.x <= extent * 1.25 and b.size.y <= extent * 1.25:
		out.append(poly)
		return out
	var nx := int(ceil(b.size.x / extent))
	var ny := int(ceil(b.size.y / extent))
	var step := Vector2(b.size.x / nx, b.size.y / ny)
	for iy in ny:
		for ix in nx:
			var cell := MapGeo.rect_polygon(Rect2(b.position + Vector2(ix, iy) * step, step))
			for piece: PackedVector2Array in Geometry2D.intersect_polygons(poly, cell):
				if piece.size() >= 3 and not Geometry2D.is_polygon_clockwise(piece):
					out.append(piece)
	if out.is_empty():
		out.append(poly)
	return out


## UVs (texture px) for map-space points of a tiled texture: one tile = tile_px map px, rotated by
## rotation_deg around `origin`.
static func tile_uvs(pts: PackedVector2Array, tex_size: Vector2, tile_px: float, rotation_deg: float = 0.0, origin: Vector2 = Vector2.ZERO, flip_v: bool = false) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	var k := tex_size.x / maxf(1.0, tile_px)
	var xf := Transform2D(-deg_to_rad(rotation_deg), Vector2.ZERO)
	for i in pts.size():
		var q := xf * (pts[i] - origin) * k
		if flip_v:
			q.y = -q.y
		out[i] = q
	return out


## Textured Polygon2D with repeat + mipmaps (shared setup of shapes and roofs).
static func make_polygon(poly: PackedVector2Array, tex: Texture2D, color: Color, antialias: bool) -> Polygon2D:
	var p := Polygon2D.new()
	p.polygon = poly
	p.texture = tex
	p.color = color
	p.antialiased = antialias
	p.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	p.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return p


static func make_outline(poly: PackedVector2Array, width: float, color: Color) -> Line2D:
	var l := Line2D.new()
	l.points = poly
	l.closed = true
	l.width = width
	l.default_color = color
	l.joint_mode = Line2D.LINE_JOINT_ROUND
	l.antialiased = true
	return l
