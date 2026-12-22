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
## All source computations so far (in compute() and, package 3, in the background) – tests count recomputations with it.
var computed_total := 0

var _walls_rev := 0
var _cache: Dictionary = {}          # source id -> {key, polys: Array[PackedVector2Array], tris: Array}
## Line of sight per source, whatever is lit: source id -> {key, los, box}. In darkness a moved light changes what every
## source sees, but only the lit parts of the same line of sight; the sweep over all walls is the expensive half.
var _los_cache: Dictionary = {}
## Lines of sight worked out so far (tests).
var los_total := 0
var _light_cache: Dictionary = {}    # light key -> {key: String, poly: PackedVector2Array}
var _polys: Array[PackedVector2Array] = []
var _tris: Array = []
var _new: Array[int] = []
var _by_source: Dictionary = {}
# package 3: sources recomputed on WorkerThreadPool (a door opened or closed): their old picture stays until the result
# is taken over in poll_background(); every job has a generation, an entry only takes the result of its own job.
var _jobs: Array[Dictionary] = []    # {gen, id, key, task, out: {polys, tris, box}} – the worker writes only into `out`
var _gen := 0
# the lights and darkness of the last compute(): update_walls() finds the lights a changed wall can reach with them
var _last_lights: Array = []
var _last_limited := false


func set_walls(sight: Array[Dictionary], light: Array[Dictionary]) -> void:
	sight_segments = sight
	light_segments = light
	_walls_rev += 1


## package 3: only a part of the walls changed (a door) inside `changed`: new segment lists, and only the cached results
## whose line of sight can reach `changed` become invalid – a source whose line of sight (not only its lit, visible
## part: in darkness that is far smaller) does not touch it cannot see more or less through it. In darkness every light
## that can reach `changed` may light something else now, so the sources whose line of sight meets that light's reach
## are recomputed too. Entries still waiting for a background result are always invalid again: that result was computed
## with walls that have now changed.
func update_walls(sight: Array[Dictionary], light: Array[Dictionary], changed: Rect2) -> void:
	sight_segments = sight
	light_segments = light
	var area := changed.grow(1.0)
	var lit: Array[Rect2] = []
	if _last_limited:
		var reach_f := MapGeo.basis_reach(ground)
		for l: Dictionary in _last_lights:
			var r := float(l["radius"]) * reach_f
			if r <= 0.0:
				continue
			var lpos: Vector2 = l["pos"]
			var rbox := Rect2(lpos - Vector2(r, r), Vector2(r, r) * 2.0)
			if rbox.intersects(area):
				lit.append(rbox)
				var le: Variant = _light_cache.get(str(l["key"]))
				if le != null:
					(le as Dictionary)["key"] = ""
	for id: Variant in _los_cache.keys():
		if ((_los_cache[id] as Dictionary)["box"] as Rect2).intersects(area):
			_los_cache.erase(id)
	for id: Variant in _cache:
		var e: Dictionary = _cache[id]
		var box: Rect2 = e["box"] if e.has("box") else _box_of(e["polys"])
		var hit := str(e["key"]).is_empty() or box.intersects(area)
		for r in lit:
			hit = hit or box.intersects(r)
		if hit:
			e["key"] = ""
			e.erase("job")            # a running job computed the walls before this change: its result is dropped
			e.erase("want")


## Number of cached sources waiting to be recomputed (tests).
func dirty_count() -> int:
	var n := 0
	for id: Variant in _cache:
		if str((_cache[id] as Dictionary)["key"]).is_empty():
			n += 1
	return n


static func _box_of(polys: Array) -> Rect2:
	var box := Rect2()
	var first := true
	for p: Variant in polys:
		if (p as PackedVector2Array).is_empty():
			continue
		var b := MapGeo.polygon_bounds(p)
		box = b if first else box.merge(b)
		first = false
	return box



## iso-fix: the ground basis of the grid (MapGeo.ground_basis); a change drops the cache.
func set_ground(basis: Transform2D) -> void:
	if basis == ground:
		return
	ground = basis
	clear()


# A LOS polygon clipped to the ground circle of `r` ground px around `center` (a screen circle off iso).
func _clip(poly: PackedVector2Array, center: Vector2, r: float) -> PackedVector2Array:
	return _clip_g(poly, center, r, ground)


static func _clip_g(poly: PackedVector2Array, center: Vector2, r: float, g: Transform2D) -> PackedVector2Array:
	if g == Transform2D.IDENTITY:
		return MapGeo.clip_to_circle(poly, center, r)
	return MapGeo.pick_polygon(Geometry2D.intersect_polygons(poly, MapGeo.basis_circle(center, r, g)), center, poly)


func clear() -> void:
	cancel_background()
	_cache.clear()
	_los_cache.clear()
	_light_cache.clear()
	_polys = []
	_tris = []
	_new = []
	_by_source = {}


## Recompute (cached) and return all currently visible polygons (may overlap).
func compute(sources: Array, lights: Array, bounds: Rect2, limited: bool, cell_px: float, defer: bool = false) -> Array[PackedVector2Array]:
	last_recomputed = 0
	_last_lights = lights
	_last_limited = limited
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
		var waits := entry != null and str(entry["key"]).is_empty() and (defer or (entry as Dictionary).has("job")) \
			and (not (entry as Dictionary).has("job") or str(entry.get("want", "")) == key)
		if waits:
			# package 3: walls changed under it (a door) – keep the old picture, recompute in the background
			if not (entry as Dictionary).has("job"):
				_queue_job(id, s, lights, bounds, limited, cell_px, key)
		elif entry == null or entry["key"] != key:
			var info := {}
			var polys := _compute_source(s, lights, bounds, limited, cell_px, info)
			var t: Array = []
			for p in polys:
				t.append(triangulate(p, pos))
			entry = {"key": key, "polys": polys, "tris": t, "pos": pos, "box": info.get("box", Rect2())}
			_cache[id] = entry
			last_recomputed += 1
			computed_total += 1
			is_new = true
		elif bool(entry.get("fresh", false)):
			entry.erase("fresh")          # taken over from the background: stamp it into the explored fog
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
			_los_cache.erase(id)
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


func _compute_source(s: Dictionary, lights: Array, bounds: Rect2, limited: bool, cell_px: float, info: Dictionary = {}) -> Array[PackedVector2Array]:
	var pos: Vector2 = s["pos"]
	var id := str(s["id"])
	var key := _los_key(s, bounds)
	var e: Variant = _los_cache.get(id)
	if e == null or e["key"] != key:
		var los := sight_polygon(s, bounds, sight_segments, ground)
		e = {"key": key, "los": los, "box": MapGeo.polygon_bounds(los) if los.size() >= 3 else Rect2(pos, Vector2.ZERO)}
		_los_cache[id] = e
		los_total += 1
	info["box"] = e["box"]
	return seen_polys(e["los"], s, lights, limited, cell_px, ground, _light_polygon)


## What a line of sight depends on besides the ground (set_ground() clears it) and door changes (update_walls()).
func _los_key(s: Dictionary, bounds: Rect2) -> String:
	var pos: Vector2 = s["pos"]
	return "%d|%.2f,%.2f|%.1f|%s" % [_walls_rev, pos.x, pos.y, s.get("range", 0.0), bounds]


## The visible polygons of one source – pure (no state), so it also runs on worker threads. light_poly(l) gives a
## light's polygon (cached on the main thread, computed afresh in the background). info["box"] receives the bounds of
## the line of sight (update_walls() decides with it which sources a door can change).
static func source_polys(s: Dictionary, lights: Array, bounds: Rect2, limited: bool, cell_px: float, sight: Array, g: Transform2D, light_poly: Callable, info: Dictionary = {}) -> Array[PackedVector2Array]:
	var los := sight_polygon(s, bounds, sight, g)
	info["los"] = los
	info["box"] = MapGeo.polygon_bounds(los) if los.size() >= 3 else Rect2(s["pos"], Vector2.ZERO)
	return seen_polys(los, s, lights, limited, cell_px, g, light_poly)


## Line of sight of a source inside its range, lit or not.
static func sight_polygon(s: Dictionary, bounds: Rect2, sight: Array, g: Transform2D) -> PackedVector2Array:
	var pos: Vector2 = s["pos"]
	var vrange := float(s.get("range", 0.0))
	var reach := MapGeo.basis_reach(g)
	var los := MapGeo.visibility_polygon(pos, sight, vrange * reach, bounds)
	if vrange > 0.0 and reach != 1.0 and los.size() >= 3:
		los = _clip_g(los, pos, vrange, g)   # iso-fix: the range is a ground circle (a 2:1 ellipse)
	return los


## What a source sees of its line of sight: all of it, or in darkness the lit parts and its own surroundings.
static func seen_polys(los: PackedVector2Array, s: Dictionary, lights: Array, limited: bool, cell_px: float, g: Transform2D, light_poly: Callable) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if los.size() < 3:
		return out
	if not limited:
		out.append(los)
		return out
	var pos: Vector2 = s["pos"]
	var vrange := float(s.get("range", 0.0))
	var dark := maxf(float(s.get("darkvision", 0.0)), SELF_RADIUS * cell_px)
	if vrange > 0.0:
		dark = minf(dark, vrange)
	var own := _clip_g(los, pos, dark, g)
	if own.size() >= 3:
		out.append(own)
	var box := MapGeo.polygon_bounds(los)
	for l in lights:
		var lp: Vector2 = l["pos"]
		var lr: float = l["radius"]
		if lr <= 0.0 or not box.intersects(Rect2(lp - Vector2(lr, lr), Vector2(lr, lr) * 2.0)):
			continue
		var lit: PackedVector2Array = light_poly.call(l)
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
	var poly := light_poly_pure(l, light_segments, ground)
	if _light_cache.size() > 512:
		_light_cache.clear()
	_light_cache[lk] = {"key": key, "poly": poly}
	return poly


## A light's polygon without the cache (worker threads).
static func light_poly_pure(l: Dictionary, light_segs: Array, g: Transform2D) -> PackedVector2Array:
	var pos: Vector2 = l["pos"]
	var angle := float(l.get("angle", 360.0))
	var rot := float(l.get("rotation", 0.0))
	var lr := float(l["radius"])
	var reach := MapGeo.basis_reach(g)
	var segs: Array[Dictionary] = []
	segs.assign(light_segs)
	var poly := MapGeo.visibility_polygon(pos, segs, lr * reach)
	if reach != 1.0 and angle >= 359.0 and poly.size() >= 3:
		poly = _clip_g(poly, pos, lr, g)   # iso-fix: a ground circle
	if angle < 359.0 and poly.size() >= 3:
		var parts := MapGeo.intersect(poly, MapGeo.basis_sector(pos, lr * 1.05, rot, angle, g))
		poly = parts[0] if not parts.is_empty() else PackedVector2Array()
	return poly

# ================================================================ background (package 3)

## Like compute(), but sources whose walls changed (update_walls) keep their old picture and are recomputed on worker
## threads; poll_background() takes the results over. -> true when jobs were started.
func start_background(sources: Array, lights: Array, bounds: Rect2, limited: bool, cell_px: float) -> bool:
	var had := _jobs.size()
	compute(sources, lights, bounds, limited, cell_px, true)
	return _jobs.size() > had


## Take over finished background results (main thread). -> true when something changed; call compute() afterwards to
## rebuild polygons() / triangles() / new_indices().
func poll_background() -> bool:
	var merged := false
	for job: Dictionary in _jobs.duplicate():
		if not WorkerThreadPool.is_task_completed(int(job["task"])):
			continue
		WorkerThreadPool.wait_for_task_completion(int(job["task"]))
		_jobs.erase(job)
		var e: Variant = _cache.get(job["id"])
		if e == null or int((e as Dictionary).get("job", -1)) != int(job["gen"]) or str(e.get("want", "")) != str(job["key"]):
			continue                  # a newer change or a moved source made this result old
		var res: Dictionary = job["out"]
		e["key"] = job["key"]
		e["polys"] = res.get("polys", [] as Array[PackedVector2Array])
		e["tris"] = res.get("tris", [])
		e["box"] = res.get("box", Rect2())
		_los_cache[job["id"]] = {"key": job["los_key"], "los": res.get("los", PackedVector2Array()), "box": e["box"]}
		e["fresh"] = true
		e.erase("job")
		e.erase("want")
		computed_total += 1
		merged = true
	return merged


## Background work still running.
func busy() -> bool:
	return not _jobs.is_empty()


## Drop all background work (map closed, scene stopped): waits for running jobs, keeps no result.
func cancel_background() -> void:
	for job: Dictionary in _jobs:
		WorkerThreadPool.wait_for_task_completion(int(job["task"]))
	_jobs.clear()
	for id: Variant in _cache:
		(_cache[id] as Dictionary).erase("job")


func _queue_job(id: String, s: Dictionary, lights: Array, bounds: Rect2, limited: bool, cell_px: float, key: String) -> void:
	_gen += 1
	# the worker writes only into `out`; the main thread reads it after is_task_completed() and never touches it before
	var out := {}
	var job := {"gen": _gen, "id": id, "key": key, "los_key": _los_key(s, bounds), "task": -1, "out": out}
	var src := s.duplicate(true)
	var ls := lights.duplicate(true)
	var sight := sight_segments.duplicate()
	var lsegs := light_segments.duplicate()
	var g := ground
	job["task"] = WorkerThreadPool.add_task(func() -> void:
		var info := {}
		var polys := MapVision.source_polys(src, ls, bounds, limited, cell_px, sight, g, MapVision.light_poly_pure.bind(lsegs, g), info)
		var tris: Array = []
		for p in polys:
			tris.append(MapVision.triangulate(p, src["pos"]))
		out["polys"] = polys
		out["tris"] = tris
		out["los"] = info.get("los", PackedVector2Array())
		out["box"] = info.get("box", Rect2()), true, "Map sight")   # somebody waits for it: before imports and thumbnails
	_jobs.append(job)
	var e: Dictionary = _cache[id]
	e["job"] = _gen
	e["want"] = key


## A door closed between a..b: cut its shadow out of the old pictures of the sources it touches (update_walls marked
## them), at once – nobody sees through a closed door for a single frame. Where the cut fails, that source shows
## nothing until its new result (too dark is allowed, too much visible never).
func close_door(a: Vector2, b: Vector2) -> void:
	const FAR := 1.0e6
	for id: Variant in _cache:
		var e: Dictionary = _cache[id]
		if not str(e["key"]).is_empty() or not e.has("pos"):
			continue
		var src: Vector2 = e["pos"]
		var polys: Array[PackedVector2Array] = []
		if absf((b - a).cross(src - a)) < 0.01:
			e["polys"] = polys        # standing on the door's line: dark until the new result
			e["tris"] = []
			continue
		var shadow := PackedVector2Array([a, b, b + (b - src).normalized() * FAR, a + (a - src).normalized() * FAR])
		for p: PackedVector2Array in e["polys"]:
			for q in Geometry2D.clip_polygons(p, shadow):
				if q.size() >= 3:
					polys.append(q)
		var tris: Array = []
		for q in polys:
			tris.append(triangulate(q, src))
		e["polys"] = polys
		e["tris"] = tris
