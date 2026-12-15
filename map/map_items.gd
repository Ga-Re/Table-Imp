class_name MapItems
extends RefCounted
## Uniform, pure access to the drawn map content kinds (wave 3):
##
##   kind    document array   factory                  geometry
##   path    doc.paths        Model.path()             points = control points of a curve + width
##   shape   doc.shapes       Model.pattern_shape()    rect / ellipse (2 corner points + rotation) | polygon
##   water   doc.waters       Model.water_shape()      rect / ellipse | polygon | stroke (points + width)
##   roof    doc.roofs        Model.roof()             rect (2 corner points + rotation) | polygon
##   label   doc.labels       Model.text_label()       pos (+ rotation)
##   trace   doc.traces       Model.trace_image()      pos = top-left (+ scale, rotation)
##
## Everything here works on the dictionaries only (no nodes), so the editor can use it for
## select / move / rotate / scale / duplicate / delete and for undo snapshots. After changing a
## dictionary call `view.update_item(kind, id)`.

const KINDS: Array[String] = ["path", "shape", "water", "roof", "label", "trace"]
const ARRAYS := {"path": "paths", "shape": "shapes", "water": "waters", "roof": "roofs", "label": "labels", "trace": "traces"}
## English display names (translate with I18n.t()).
const LABELS := {"path": "Path", "shape": "Floor shape", "water": "Water", "roof": "Roof", "label": "Text label", "trace": "Trace image"}
const PLURALS := {"path": "Paths", "shape": "Floor shapes", "water": "Water areas", "roof": "Roofs", "label": "Text labels", "trace": "Trace images"}
const ICONS := {"path": "route", "shape": "square", "water": "droplets", "roof": "house", "label": "type", "trace": "image"}
## Kinds whose geometry is a `points` array.
const POINT_KINDS: Array[String] = ["path", "shape", "water", "roof"]


static func is_kind(kind: String) -> bool:
	return ARRAYS.has(kind)


## A new item with defaults (Model factory of the kind).
static func create(kind: String) -> Dictionary:
	match kind:
		"path":
			return Model.path()
		"shape":
			return Model.pattern_shape()
		"water":
			return Model.water_shape()
		"roof":
			return Model.roof()
		"label":
			return Model.text_label()
		"trace":
			return Model.trace_image()
	return {}


## The document array of a kind (created if missing).
static func list(doc: Dictionary, kind: String) -> Array:
	var key: String = ARRAYS.get(kind, "")
	if key.is_empty():
		return []
	if not (doc.get(key) is Array):
		doc[key] = []
	return doc[key]


static func find(doc: Dictionary, kind: String, id: String) -> Dictionary:
	for d: Variant in list(doc, kind):
		if d is Dictionary and str((d as Dictionary).get("id", "")) == id:
			return d
	return {}


static func add(doc: Dictionary, kind: String, item: Dictionary) -> void:
	var l := list(doc, kind)
	if not l.has(item):
		l.append(item)


## Erase an item by id. Returns the removed dictionary ({} if it was not there).
static func remove(doc: Dictionary, kind: String, id: String) -> Dictionary:
	var l := list(doc, kind)
	for i in l.size():
		if l[i] is Dictionary and str((l[i] as Dictionary).get("id", "")) == id:
			var d: Dictionary = l[i]
			l.remove_at(i)
			return d
	return {}

# ================================================================ geometry

static func points(item: Dictionary) -> PackedVector2Array:
	return Store.points(item.get("points", []))


static func set_points(item: Dictionary, pts: PackedVector2Array) -> void:
	item["points"] = Store.points_arr(pts)


## True for shapes stored as two opposite corners (+ rotation): rect / ellipse.
static func is_box(kind: String, item: Dictionary) -> bool:
	return kind in ["shape", "water", "roof"] and str(item.get("kind", "")) in ["rect", "ellipse"]


## Unrotated box of a rect / ellipse item.
static func box(item: Dictionary) -> Rect2:
	var p := points(item)
	if p.size() < 2:
		return Rect2(p[0] if p.size() == 1 else Vector2.ZERO, Vector2.ZERO)
	return Rect2(p[0], p[1] - p[0]).abs()


## Centre line of a path / water stroke (smoothed), map px.
static func curve(kind: String, item: Dictionary) -> PackedVector2Array:
	var closed := kind == "path" and bool(item.get("closed", false))
	return MapPathMesh.smooth(points(item), closed, Store.f(item.get("smooth", 0.5), 0.5))


## Width of a path / water stroke in map px.
static func width_px(kind: String, item: Dictionary, cell_px: float) -> float:
	if kind == "path":
		return MapTextures.path_width(item) * cell_px
	return maxf(0.05, Store.f(item.get("width", 2.0), 2.0)) * cell_px


static func _rotated(poly: PackedVector2Array, center: Vector2, degrees: float) -> PackedVector2Array:
	if is_zero_approx(degrees):
		return poly
	var xf := Transform2D(deg_to_rad(degrees), Vector2.ZERO)
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = center + xf * (poly[i] - center)
	return out


## Outline polygon of an item in map px: the filled area of shapes / water / roofs (rotation and
## smoothing applied), the band of a path or stroke, the text box of a label, the picture frame of
## a trace image. Empty if the item has too few points.
static func polygon(kind: String, item: Dictionary, cell_px: float = 100.0) -> PackedVector2Array:
	match kind:
		"path":
			var c := curve(kind, item)
			if c.size() < 2:
				return PackedVector2Array()
			return MapPathMesh.build(c, bool(item.get("closed", false)), width_px(kind, item, cell_px))["outline"]
		"label":
			return MapLabel.corners(item, cell_px)
		"trace":
			var size := MapAssets.image_size(str(item.get("asset_id", "")))
			if size.x <= 0.0:
				size = Vector2(cell_px, cell_px) * 4.0
			var xf := Transform2D(deg_to_rad(Store.f(item.get("rotation", 0.0))), Store.v2(item.get("pos", [0, 0])))
			var s := size * maxf(0.001, Store.f(item.get("scale", 1.0), 1.0))
			return PackedVector2Array([xf * Vector2.ZERO, xf * Vector2(s.x, 0), xf * s, xf * Vector2(0, s.y)])
	var sk := str(item.get("kind", "polygon"))
	if sk == "stroke":
		var c2 := curve(kind, item)
		var w := width_px(kind, item, cell_px) * 0.5
		if c2.size() == 1:
			return MapGeo.circle_polygon(c2[0], w, 32)
		if c2.size() < 2:
			return PackedVector2Array()
		var polys := Geometry2D.offset_polyline(c2, w, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
		var best := PackedVector2Array()
		var area := 0.0
		for p: PackedVector2Array in polys:
			var a := absf(MapGeo.polygon_area(p))
			if a > area:
				area = a
				best = p
		return best
	if sk == "rect" or sk == "ellipse":
		if points(item).size() < 2:
			return PackedVector2Array()
		var r := box(item)
		var poly := MapGeo.rect_polygon(r) if sk == "rect" else MapGeo.ellipse_polygon(r, 72)
		return _rotated(poly, r.get_center(), Store.f(item.get("rotation", 0.0)))
	var pts := MapPathMesh.dedupe(points(item), true)
	if pts.size() < 3:
		return PackedVector2Array()
	var sm := Store.f(item.get("smooth", 0.0))
	return MapPathMesh.smooth(pts, true, sm) if sm > 0.001 else pts


## All filled polygons of a water stroke (outer outline + holes of self-overlapping strokes), or
## [polygon()] for everything else. Even-odd rule applies.
static func polygons(kind: String, item: Dictionary, cell_px: float = 100.0) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if str(item.get("kind", "")) == "stroke" and kind == "water":
		var c := curve(kind, item)
		if c.size() >= 2:
			for p: PackedVector2Array in Geometry2D.offset_polyline(c, width_px(kind, item, cell_px) * 0.5, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND):
				out.append(p)
			return out
	var poly := polygon(kind, item, cell_px)
	if poly.size() >= 3:
		out.append(poly)
	return out


## Map-space bounding box (Rect2() if the item has no geometry yet).
static func bounds(kind: String, item: Dictionary, cell_px: float = 100.0) -> Rect2:
	var poly := polygon(kind, item, cell_px)
	if poly.is_empty():
		var p := points(item)
		return MapGeo.polygon_bounds(p) if not p.is_empty() else Rect2()
	return MapGeo.polygon_bounds(poly)


## Reference position: centre of the points / box, `pos` for labels and trace images.
static func anchor(kind: String, item: Dictionary) -> Vector2:
	if kind == "label" or kind == "trace":
		return Store.v2(item.get("pos", [0, 0]))
	var p := points(item)
	if p.is_empty():
		return Vector2.ZERO
	return MapGeo.polygon_bounds(p).get_center()


## Is map_pos on the item? tolerance in map px (paths / strokes: added to the half width).
static func hit(kind: String, item: Dictionary, map_pos: Vector2, cell_px: float = 100.0, tolerance: float = 0.0) -> bool:
	if kind == "path" or (kind == "water" and str(item.get("kind", "")) == "stroke"):
		var c := curve(kind, item)
		if c.is_empty():
			return false
		var closed := kind == "path" and bool(item.get("closed", false))
		return float(MapPathMesh.nearest(c, map_pos, closed)["dist"]) <= width_px(kind, item, cell_px) * 0.5 + tolerance
	var poly := polygon(kind, item, cell_px)
	if poly.size() < 3:
		return false
	if Geometry2D.is_point_in_polygon(map_pos, poly):
		return true
	return tolerance > 0.0 and MapGeo.dist_to_polyline(map_pos, poly, true) <= tolerance

# ================================================================ transforms (in place)

static func translate(kind: String, item: Dictionary, delta: Vector2) -> void:
	if kind == "label" or kind == "trace":
		item["pos"] = Store.arr(Store.v2(item.get("pos", [0, 0])) + delta)
		return
	var p := points(item)
	for i in p.size():
		p[i] += delta
	set_points(item, p)


## Rotate around `pivot` by `degrees` (clockwise on screen).
static func rotate(kind: String, item: Dictionary, pivot: Vector2, degrees: float) -> void:
	var xf := Transform2D(deg_to_rad(degrees), Vector2.ZERO)
	if kind == "label" or kind == "trace":
		item["pos"] = Store.arr(pivot + xf * (Store.v2(item.get("pos", [0, 0])) - pivot))
		item["rotation"] = fposmod(Store.f(item.get("rotation", 0.0)) + degrees, 360.0)
		return
	if is_box(kind, item):
		var r := box(item)
		var c := pivot + xf * (r.get_center() - pivot)
		set_points(item, PackedVector2Array([c - r.size * 0.5, c + r.size * 0.5]))
		item["rotation"] = fposmod(Store.f(item.get("rotation", 0.0)) + degrees, 360.0)
		return
	var p := points(item)
	for i in p.size():
		p[i] = pivot + xf * (p[i] - pivot)
	set_points(item, p)


## Scale around `pivot`. Sizes given in cells (path width, font size, stroke width) only change
## with scale_sizes = true (use false when the grid is rescaled together with the content).
static func scale(kind: String, item: Dictionary, pivot: Vector2, factor: float, scale_sizes: bool = false) -> void:
	if factor <= 0.0:
		return
	if kind == "label" or kind == "trace":
		item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * factor)
		if kind == "trace":
			item["scale"] = Store.f(item.get("scale", 1.0), 1.0) * factor
		elif scale_sizes:
			item["font_size"] = Store.f(item.get("font_size", 0.6), 0.6) * factor
		return
	var p := points(item)
	for i in p.size():
		p[i] = pivot + (p[i] - pivot) * factor
	set_points(item, p)
	if scale_sizes and (kind == "path" or str(item.get("kind", "")) == "stroke"):
		var w := Store.f(item.get("width", 0.0))
		if kind == "path" and w <= 0.0:
			w = MapTextures.path_width(item)
		item["width"] = w * factor


## Deep copy with a new id, moved by `offset`.
static func clone(kind: String, item: Dictionary, offset: Vector2 = Vector2.ZERO) -> Dictionary:
	var d: Dictionary = item.duplicate(true)
	d["id"] = Store.new_id()
	if offset != Vector2.ZERO:
		translate(kind, d, offset)
	return d


## Turn a rect / ellipse into a polygon with the rotation baked in (for point editing).
static func to_polygon(kind: String, item: Dictionary, cell_px: float = 100.0) -> void:
	if not is_box(kind, item):
		return
	var sk := str(item.get("kind", "rect"))
	var r := box(item)
	var poly := MapGeo.rect_polygon(r) if sk == "rect" else MapGeo.ellipse_polygon(r, 24)
	poly = _rotated(poly, r.get_center(), Store.f(item.get("rotation", 0.0)))
	item["kind"] = "polygon"
	item["rotation"] = 0.0
	if sk == "ellipse" and item.has("smooth"):
		item["smooth"] = 1.0
	set_points(item, poly)


## Insert a control point on the nearest segment of a path / polygon. Returns its index (-1 if
## the item has fewer than 2 points).
static func insert_point(kind: String, item: Dictionary, map_pos: Vector2) -> int:
	var p := points(item)
	if p.size() < 2:
		return -1
	var closed := bool(item.get("closed", false)) if kind == "path" else str(item.get("kind", "polygon")) == "polygon"
	var hit_info := MapPathMesh.nearest(p, map_pos, closed)
	var at := int(hit_info["segment"]) + 1
	p.insert(at, map_pos)
	set_points(item, p)
	return at


## Index of the control point within `radius` map px of map_pos (-1 if none).
static func point_at(item: Dictionary, map_pos: Vector2, radius: float) -> int:
	var p := points(item)
	var best := -1
	var bd := radius
	for i in p.size():
		var d := p[i].distance_to(map_pos)
		if d <= bd:
			bd = d
			best = i
	return best
