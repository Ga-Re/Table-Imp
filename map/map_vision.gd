class_name MapVision
extends RefCounted
## Vision of the party: one visibility result per vision source, cached and recomputed only when
## its inputs change (source moved, walls / doors changed, lights changed while darkness applies).
##
##   var v := MapVision.new()
##   v.set_walls(MapGeo.wall_segments(walls, "sight", px), MapGeo.wall_segments(walls, "light", px))
##   var polys := v.compute(sources, lights, bounds, limited, cell_px)
##
## source: {id: String, pos: Vector2, range: float px (0 = unlimited), darkvision: float px}
## light:  {key: String, pos: Vector2, radius: float px, angle: float deg, rotation: float deg}
## limited = environment darkness applies (darkness > 0 and not global_light):
##   visible area = LOS ∩ (union of light areas ∪ darkvision circle ∪ a small circle around the token)
## otherwise visible area = LOS (clipped to range).

## Radius (cells) a token always perceives around itself, even in total darkness.
const SELF_RADIUS := 0.75

## iso-fix: MapGeo.ground_basis of the map grid — every radius (range, darkvision, the own circle, lights) is a GROUND
## radius; on iso its area is the 2:1 ellipse basis · circle (a circle for the identity). Set through set_ground().
var ground := Transform2D.IDENTITY
var sight_segments: Array[Dictionary] = []
var light_segments: Array[Dictionary] = []
## Statistics for tests / profiling: number of polygons actually recomputed by the last compute().
var last_recomputed := 0

var _walls_rev := 0
var _cache: Dictionary = {}          # source id -> {key, polys: Array[PackedVector2Array], tris: Array}
var _light_cache: Dictionary = {}    # light key -> {key: String, poly: PackedVector2Array}
var _polys: Array[PackedVector2Array] = []
var _tris: Array = []
var _new: Array[int] = []
var _by_source: Dictionary = {}


func set_walls(sight: Array[Dictionary], light: Array[Dictionary]) -> void:
	sight_segments = sight
	light_segments = light
	_walls_rev += 1


## iso-fix: the ground basis of the grid (MapGeo.ground_basis); a change drops the cache.
func set_ground(basis: Transform2D) -> void:
	if basis == ground:
		return
	ground = basis
	clear()


# A LOS polygon clipped to the ground circle of `r` ground px around `center` (a screen circle off iso).
func _clip(poly: PackedVector2Array, center: Vector2, r: float) -> PackedVector2Array:
	if ground == Transform2D.IDENTITY:
		return MapGeo.clip_to_circle(poly, center, r)
	return MapGeo.pick_polygon(Geometry2D.intersect_polygons(poly, MapGeo.basis_circle(center, r, ground)), center, poly)


func clear() -> void:
	_cache.clear()
	_light_cache.clear()
	_polys = []
	_tris = []
	_new = []
	_by_source = {}


## Recompute (cached) and return all currently visible polygons (may overlap).
func compute(sources: Array, lights: Array, bounds: Rect2, limited: bool, cell_px: float) -> Array[PackedVector2Array]:
	last_recomputed = 0
	var lights_sig := ""
	if limited:
		var parts := PackedStringArray()
		for l in lights:
			parts.append("%s:%.1f,%.1f,%.1f,%.0f,%.0f" % [l["key"], l["pos"].x, l["pos"].y, l["radius"], l.get("angle", 360.0), l.get("rotation", 0.0)])
		lights_sig = "|".join(parts)
	var alive := {}
	var out: Array[PackedVector2Array] = []
	var tris: Array = []
	var fresh: Array[int] = []
	var by_source := {}
	for s in sources:
		var id := str(s["id"])
		alive[id] = true
		var pos: Vector2 = s["pos"]
		var key := "%d|%.2f,%.2f|%.1f|%.1f|%s|%s|%s" % [_walls_rev, pos.x, pos.y, s.get("range", 0.0), s.get("darkvision", 0.0), bounds, limited, lights_sig.hash()]
		var entry: Variant = _cache.get(id)
		var is_new := false
		if entry == null or entry["key"] != key:
			var polys := _compute_source(s, lights, bounds, limited, cell_px)
			var t: Array = []
			for p in polys:
				t.append(triangulate(p, pos))
			entry = {"key": key, "polys": polys, "tris": t}
			_cache[id] = entry
			last_recomputed += 1
			is_new = true
		by_source[id] = entry["polys"]
		for i in (entry["polys"] as Array).size():
			if is_new:
				fresh.append(out.size())
			out.append(entry["polys"][i])
			tris.append(entry["tris"][i])
	for id in _cache.keys():
		if not alive.has(id):
			_cache.erase(id)
	_polys = out
	_tris = tris
	_new = fresh
	_by_source = by_source
	return out


## Cached triangulations of polygons() (parallel array, see triangulate()).
func triangles() -> Array:
	return _tris


## Indices into polygons() of the polygons recomputed by the last compute() (the others did not
## change, so they need not be stamped into the explored fog mask again).
func new_indices() -> Array[int]:
	return _new


## Triangulation for drawing: {points, indices}. Visibility polygons are star-shaped around their
## source, so a triangle FAN around `origin` is valid and O(n) (ear clipping of a 5,000 vertex
## polygon took ~20 ms; review-perf P2). Verified by orientation; falls back to ear clipping.
static func triangulate(poly: PackedVector2Array, origin: Vector2) -> Dictionary:
	var n := poly.size()
	if n < 3:
		return {}
	var orient := 0.0
	var ok := Geometry2D.is_point_in_polygon(origin, poly)
	if ok:
		for i in n:
			var c := (poly[i] - origin).cross(poly[(i + 1) % n] - origin)
			if absf(c) < 1e-6:
				continue
			if orient == 0.0:
				orient = signf(c)
			elif signf(c) != orient:
				ok = false
				break
	if ok and orient != 0.0:
		var pts := poly.duplicate()
		pts.append(origin)
		var idx := PackedInt32Array()
		idx.resize(n * 3)
		for i in n:
			idx[i * 3] = n
			idx[i * 3 + 1] = i
			idx[i * 3 + 2] = (i + 1) % n
		return {"points": pts, "indices": idx}
	var ear := Geometry2D.triangulate_polygon(poly)
	if ear.is_empty():
		return {}
	return {"points": poly, "indices": ear}


## Result of the last compute().
func polygons() -> Array[PackedVector2Array]:
	return _polys


func polygons_of(source_id: String) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	out.assign(_by_source.get(source_id, []))
	return out


## Is a map position inside the area currently visible to any source?
func is_visible(pos: Vector2) -> bool:
	for p in _polys:
		if Geometry2D.is_point_in_polygon(pos, p):
			return true
	return false


func _compute_source(s: Dictionary, lights: Array, bounds: Rect2, limited: bool, cell_px: float) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	var pos: Vector2 = s["pos"]
	var vrange := float(s.get("range", 0.0))
	var reach := MapGeo.basis_reach(ground)
	var los := MapGeo.visibility_polygon(pos, sight_segments, vrange * reach, bounds)
	if vrange > 0.0 and reach != 1.0 and los.size() >= 3:
		los = _clip(los, pos, vrange)   # iso-fix: the range is a ground circle (a 2:1 ellipse)
	if los.size() < 3:
		return out
	if not limited:
		out.append(los)
		return out
	var dark := maxf(float(s.get("darkvision", 0.0)), SELF_RADIUS * cell_px)
	if vrange > 0.0:
		dark = minf(dark, vrange)
	var own := _clip(los, pos, dark)
	if own.size() >= 3:
		out.append(own)
	var box := MapGeo.polygon_bounds(los)
	for l in lights:
		var lp: Vector2 = l["pos"]
		var lr: float = l["radius"]
		if lr <= 0.0 or not box.intersects(Rect2(lp - Vector2(lr, lr), Vector2(lr, lr) * 2.0)):
			continue
		var lit := _light_polygon(l)
		if lit.size() < 3:
			continue
		out.append_array(MapGeo.intersect(los, lit))
	return out


func _light_polygon(l: Dictionary) -> PackedVector2Array:
	var pos: Vector2 = l["pos"]
	var angle := float(l.get("angle", 360.0))
	var rot := float(l.get("rotation", 0.0))
	var key := "%d|%.1f,%.1f|%.1f|%.0f|%.0f" % [_walls_rev, pos.x, pos.y, l["radius"], angle, rot]
	var lk := str(l["key"])
	var entry: Variant = _light_cache.get(lk)
	if entry != null and entry["key"] == key:
		return entry["poly"]
	var lr := float(l["radius"])
	var reach := MapGeo.basis_reach(ground)
	var poly := MapGeo.visibility_polygon(pos, light_segments, lr * reach)
	if reach != 1.0 and angle >= 359.0 and poly.size() >= 3:
		poly = _clip(poly, pos, lr)   # iso-fix: a ground circle
	if angle < 359.0 and poly.size() >= 3:
		var parts := MapGeo.intersect(poly, MapGeo.basis_sector(pos, lr * 1.05, rot, angle, ground))
		poly = parts[0] if not parts.is_empty() else PackedVector2Array()
	if _light_cache.size() > 512:
		_light_cache.clear()
	_light_cache[lk] = {"key": key, "poly": poly}
	return poly
