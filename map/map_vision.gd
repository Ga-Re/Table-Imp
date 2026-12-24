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
# package 3 / performance package 4: sources worked out on WorkerThreadPool. Their old picture stays until the result
# is taken over in poll_background(). One slot per source (MapSightJobs): one job in flight plus the newest request.
#   "door"   a door opened or closed under a source (compute(..., defer = true)): package 3
#   "ahead"  several sources moved in a look ahead (compute(..., ahead = true)): performance package 4, see compute()
var _jobs := MapSightJobs.new()
## Rises with every change of walls, doors or ground. A background result worked out before the change is never taken
## over (the cache key alone does not tell: a door leaves _walls_rev alone and marks only the entries it can reach).
var _epoch := 0
var _frozen: Dictionary = {}         # {epoch, sight, light}: the segment lists the jobs of this epoch read, never changed
## What the last REAL sight (compute() that was no look ahead) held per source: id -> {e: cache entry, los: its line of
## sight entry}. The look aheads of a gesture put other pictures into _cache; when the gesture is taken back, the real
## sight finds every source at the place and with the lights of before and takes these again instead of working six
## lines of sight out behind the jobs the gesture left on the pool. Emptied by every change of walls, doors or ground.
var _real: Dictionary = {}
## false = a gesture that is taken back is worked out again like any other real sight (the reference of the tests).
var keep_real := true
## Performance package 4 — look aheads (compute(..., ahead = true)): from this many sources that need a NEW LINE OF SIGHT
## on, those sources keep their last picture and are worked out in the background — and with them the sources that
## stand still and only need new lit parts (in darkness a carried light changes what everybody sees). Fewer (one
## dragged figure) are worked out at once as before, and so is everything that is no look ahead. 0 = never in the
## background.
var ahead_from := 2
## A look-ahead result for a place its figure has left again in the same gesture is still shown: during a steady drag
## every result is for a place of a frame or two ago, the picture lags one job behind the figure (the look ahead that
## was worked out on the main thread before lagged up to four times its own cost). false = strictly: only a result for
## the newest place asked for is shown, so the picture stands still until the pointer rests.
var ahead_lag := true
## The real sight (and what a look ahead works out at once): from this many sources that need a new line of sight on,
## they are worked out side by side on the pool and waited for in the same call — same results, a third of the time
## for six sources. 0 = one after the other on the main thread (the reference of the tests).
var parallel_from := 2
## Background results taken over / thrown away so far (tests, profiling).
var jobs_taken := 0
var jobs_dropped := 0
# the lights and darkness of the last compute(): update_walls() finds the lights a changed wall can reach with them
var _last_lights: Array = []
var _last_limited := false


func set_walls(sight: Array[Dictionary], light: Array[Dictionary]) -> void:
	sight_segments = sight
	light_segments = light
	_walls_rev += 1
	_epoch += 1
	_real.clear()
	_jobs.drop()                      # every key changes with _walls_rev: no result in flight can be used


## package 3: only a part of the walls changed (a door) inside `changed`: new segment lists, and only the cached results
## whose line of sight can reach `changed` become invalid – a source whose line of sight (not only its lit, visible
## part: in darkness that is far smaller) does not touch it cannot see more or less through it. In darkness every light
## that can reach `changed` may light something else now, so the sources whose line of sight meets that light's reach
## are recomputed too. Entries still waiting for a background result are always invalid again: that result was computed
## with walls that have now changed.
## Performance package 4: EVERY background job is dropped, not only those of the marked entries — a job worked out for
## the place a figure was dragged to may see the changed wall although the picture its entry still holds (the place
## before) does not reach it. Also used for a wall that changed in place (MapView._patch_walls); the light polygons of
## lights that did not count at the last compute() (switched off, no darkness then) are forgotten as well.
## A marked entry remembers the key its picture was worked out for (`was`): the real sight lets a source wait for the
## background only with the picture of exactly the place and lights asked for (see compute()).
func update_walls(sight: Array[Dictionary], light: Array[Dictionary], changed: Rect2) -> void:
	sight_segments = sight
	light_segments = light
	_epoch += 1
	_real.clear()
	_jobs.drop()
	var area := changed.grow(1.0)
	var lit: Array[Rect2] = []
	if not _last_limited:
		_light_cache.clear()          # unused without darkness: nothing to keep right
	else:
		var counted := {}
		for l: Dictionary in _last_lights:
			counted[str(l["key"])] = true
		for lk: Variant in _light_cache.keys():
			if not counted.has(lk):
				_light_cache.erase(lk)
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
		e.erase("want")
		if hit:
			if not str(e["key"]).is_empty():
				e["was"] = e["key"]
			e["key"] = ""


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
	_epoch += 1
	_real.clear()
	_cache.clear()
	_los_cache.clear()
	_light_cache.clear()
	_polys = []
	_tris = []
	_new = []
	_by_source = {}


# What compute() does with a source.
const _HIT := 0      # its picture is current
const _WAIT := 1     # a door changed under it: the (cut) old picture stays, the new one comes from the background
const _LATER := 2    # a look ahead of several moved sources: the last picture stays, the new one comes from the background
const _NOW := 3      # worked out in this call


## Recompute (cached) and return all currently visible polygons (may overlap).
## defer (package 3): sources marked by update_walls() keep their (cut) picture and are worked out in the background.
## ahead (performance package 4): this is a LOOK AHEAD (a drag, an editor move) — shown, never explored, nobody told.
## If at least `ahead_from` sources need a new line of sight, each of them keeps the last picture it has and is worked
## out in the background, and so are the sources that only need new lit parts; poll_background() takes the results
## over. Everything else is worked out here as always: one moved source, sources that only need new lit parts while
## fewer than `ahead_from` moved, new sources, sources a wall marked.
##
## WHAT A SOURCE MAY KEEP SHOWING MEANWHILE
## * In a look ahead: only a complete, true sight of a place it stood at — where it really stands, or an earlier place
##   of the same gesture — with the walls, range, darkvision, bounds, darkness and the set of lights of NOW (`ctx`).
##   A door that changed under it leaves that picture, cut at once where the door closed (close_door), until the
##   background result. When one of the others changed, the source is worked out in this call instead.
## * In the real sight (ahead = false): nothing but its own picture. Every source is a hit, is worked out before this
##   returns, or — only when a door changed under it (`defer`) — waits for the background with the picture that was
##   worked out for EXACTLY the place, range and lights asked for now (`was`; package 3: opening shows later, closing
##   is cut at once). A source that holds the picture of another place (the look ahead of a gesture that ends in this
##   call, a move in the same flush as the door) is worked out here: that picture would be shown as its sight, told
##   to everybody and burnt into the explored fog. So what is explored and told is what the frame-only code explores.
func compute(sources: Array, lights: Array, bounds: Rect2, limited: bool, cell_px: float, defer: bool = false, ahead: bool = false) -> Array[PackedVector2Array]:
	MapSightJobs.reap()                  # pool tasks nobody needed any more: let go of those that are through
	last_recomputed = 0
	_last_lights = lights
	_last_limited = limited
	var lights_sig := ""
	var lights_set := 0
	if limited:
		var parts := PackedStringArray()
		var names := PackedStringArray()
		for l in lights:
			parts.append("%s:%.1f,%.1f,%.1f,%.0f,%.0f" % [l["key"], l["pos"].x, l["pos"].y, l["radius"], l.get("angle", 360.0), l.get("rotation", 0.0)])
			names.append("%s:%.1f,%.0f" % [l["key"], l["radius"], l.get("angle", 360.0)])
		lights_sig = "|".join(parts)
		lights_set = "|".join(names).hash()   # which lights count, wherever they stand and point
	var sig_hash := lights_sig.hash()
	# 1. what every source needs
	var n := sources.size()
	var keys := PackedStringArray()
	var ctxs := PackedStringArray()
	var modes := PackedInt32Array()
	keys.resize(n)
	ctxs.resize(n)
	modes.resize(n)
	var moved: Array[int] = []           # sources to work out that need a new line of sight for it
	var relit: Array[int] = []           # … and those that keep their line of sight and only need its lit parts anew
	var alive := {}
	for i in n:
		var s: Dictionary = sources[i]
		var id := str(s["id"])
		alive[id] = true
		var pos: Vector2 = s["pos"]
		var key := "%d|%.2f,%.2f|%.1f|%.1f|%s|%s|%s" % [_walls_rev, pos.x, pos.y, s.get("range", 0.0), s.get("darkvision", 0.0), bounds, limited, sig_hash]
		keys[i] = key
		ctxs[i] = "%d|%.1f|%.1f|%s|%s|%d" % [_walls_rev, s.get("range", 0.0), s.get("darkvision", 0.0), bounds, limited, lights_set]
		var entry: Variant = _cache.get(id)
		if entry != null and entry["key"] == key:
			modes[i] = _HIT
			continue
		if not ahead and keep_real:
			# a gesture was taken back: the real sight of before it is the one asked for again
			var r: Variant = _real.get(id)
			if r != null and r["e"]["key"] == key:
				entry = r["e"]
				entry["fresh"] = true        # "new" like the picture the frame-only code works out here again
				_cache[id] = entry
				if r["los"] != null:
					_los_cache[id] = r["los"]
				modes[i] = _HIT
				continue
		if entry != null and str(entry["key"]).is_empty():
			# package 3: walls changed under it (a door) – keep the old picture while its job is the one for this place.
			# Only a picture that may be shown (see above): otherwise the source is worked out in this call.
			var may := str(entry.get("ctx", "")) == ctxs[i] if ahead else str(entry.get("was", "")) == key
			var f := _jobs.flying(id)
			if may and (defer or f != null) and (f == null or f.key == key):
				modes[i] = _WAIT
				continue
		modes[i] = _NOW
		var le: Variant = _los_cache.get(id)
		if le == null or le["key"] != _los_key(s, bounds):
			moved.append(i)
		else:
			relit.append(i)
	# 2. a look ahead of several moved sources: later, where the picture a source holds may stay (see above)
	var late := ahead and ahead_from > 0 and moved.size() >= ahead_from
	var at_once: Array[int] = []
	for i in moved:
		if _may_lag(str(sources[i]["id"]), keys[i], ctxs[i], late, ahead):
			modes[i] = _LATER
		else:
			at_once.append(i)
	# … and with them the sources that stand still while a light moves along: their lit parts alone cost a
	# millisecond or more each on a map with many lights, in every step of the gesture
	var have := {}                       # index -> the line of sight such a source keeps, for its job
	for i in relit:
		var id := str(sources[i]["id"])
		if _may_lag(id, keys[i], ctxs[i], late, ahead):
			modes[i] = _LATER
			have[i] = {"los": _los_cache[id]["los"], "box": _los_cache[id]["box"]}
	# 3. several sources at once: side by side on the pool, waited for here (the main thread takes its share)
	var inp := {}                        # the frozen inputs of this call's jobs, made when the first one needs them
	var done := {}                       # index -> finished job
	if parallel_from > 0 and at_once.size() >= parallel_from:
		inp = _job_inputs(lights, limited)
		var batch: Array[MapSightJobs.Job] = []
		for i in at_once:
			var id := str(sources[i]["id"])
			var job := _jobs.take(id, keys[i])       # a look ahead asked for exactly this already: finish that job
			if job == null or int(job.meta.get("epoch", -1)) != _epoch:
				job = MapSightJobs.make(id, keys[i], job_work.bind((sources[i] as Dictionary).duplicate(true), bounds, limited, cell_px, inp, {}))
			done[i] = job
			batch.append(job)
		if not _jobs.hold:
			for k in range(1, batch.size()):
				MapSightJobs.to_pool(batch[k])
		MapSightJobs.finish_all(batch)
		for job in batch:                    # the light polygons they made: what is worked out below finds them
			_keep_lights(job.out)
	# 4. the pictures, in the order of the sources
	var out: Array[PackedVector2Array] = []
	var tris: Array = []
	var fresh: Array[int] = []
	var by_source := {}
	for i in n:
		var s: Dictionary = sources[i]
		var id := str(s["id"])
		var pos: Vector2 = s["pos"]
		var entry: Variant = _cache.get(id)
		var is_new := false
		match modes[i]:
			_WAIT:
				if _jobs.flying(id) == null:
					if inp.is_empty():
						inp = _job_inputs(lights, limited)
					_ask(id, s, keys[i], ctxs[i], "door", bounds, limited, cell_px, inp)
				entry["want"] = keys[i]
			_LATER:
				if _jobs.newest_key(id) != keys[i]:
					if inp.is_empty():
						inp = _job_inputs(lights, limited)
					_ask(id, s, keys[i], ctxs[i], "ahead", bounds, limited, cell_px, inp, have.get(i, {}))
				entry["want"] = keys[i]
			_NOW:
				_jobs.drop(id)           # whatever is in flight for it was asked for another place
				if done.has(i):
					entry = _store(id, keys[i], ctxs[i], pos, _los_key(s, bounds), (done[i] as MapSightJobs.Job).out)
					los_total += 1
				else:
					var info := {}
					var polys := _compute_source(s, lights, bounds, limited, cell_px, info)
					var t: Array = []
					for p in polys:
						t.append(triangulate(p, pos))
					entry = {"key": keys[i], "polys": polys, "tris": t, "pos": pos, "box": info.get("box", Rect2()), "ctx": ctxs[i]}
					_cache[id] = entry
					computed_total += 1
				last_recomputed += 1
				is_new = true
			_:
				if _jobs.has(id):
					_jobs.drop(id)       # back at the place its picture is for: a job for another place is of no use
				entry.erase("want")
				if bool(entry.get("fresh", false)):
					entry.erase("fresh")          # taken over from the background: stamp it into the explored fog
					is_new = true
		by_source[id] = entry["polys"]
		for k in (entry["polys"] as Array).size():
			if is_new:
				fresh.append(out.size())
			out.append(entry["polys"][k])
			tris.append(entry["tris"][k])
	for id in _cache.keys():
		if not alive.has(id):
			_cache.erase(id)
			_los_cache.erase(id)
			_jobs.drop(id)
	for i: int in done:
		MapSightJobs.spent(done[i])
	if not ahead:
		# what the real sight holds now (a source that waits for a door holds no picture of its own yet)
		_real = {}
		for i in n:
			if modes[i] != _WAIT:
				var id := str(sources[i]["id"])
				_real[id] = {"e": _cache[id], "los": _los_cache.get(id)}
	_polys = out
	_tris = tris
	_new = fresh
	_by_source = by_source
	return out


# May this source keep the picture it holds in this look ahead and be worked out in the background?
# (… or newest_key: the last one still on its way when the others have arrived — its job for exactly this place is
# under way, working it out here as well would be the same work twice)
func _may_lag(id: String, key: String, ctx: String, late: bool, ahead: bool) -> bool:
	if not (late or (ahead and ahead_from > 0 and _jobs.newest_key(id) == key)):
		return false
	var entry: Variant = _cache.get(id)
	return entry != null and not str(entry["key"]).is_empty() and str(entry.get("ctx", "")) == ctx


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
	var key := light_key(_walls_rev, l)
	var lk := str(l["key"])
	var entry: Variant = _light_cache.get(lk)
	if entry != null and entry["key"] == key:
		return entry["poly"]
	var poly := light_poly_pure(l, light_segments, ground)
	if _light_cache.size() > 512:
		_light_cache.clear()
	_light_cache[lk] = {"key": key, "poly": poly}
	return poly


## What a cached light polygon depends on besides door changes (update_walls()) and the ground.
static func light_key(walls_rev: int, l: Dictionary) -> String:
	var pos: Vector2 = l["pos"]
	return "%d|%.1f,%.1f|%.1f|%.0f|%.0f" % [walls_rev, pos.x, pos.y, l["radius"], float(l.get("angle", 360.0)), float(l.get("rotation", 0.0))]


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

# ================================================================ background (package 3, performance package 4)

## Like compute(), but sources whose walls changed (update_walls) keep their old picture and are recomputed on worker
## threads; poll_background() takes the results over. -> true when jobs were started.
func start_background(sources: Array, lights: Array, bounds: Rect2, limited: bool, cell_px: float) -> bool:
	var had := _jobs.started
	compute(sources, lights, bounds, limited, cell_px, true)
	return _jobs.started > had


## Take over finished background results (main thread). -> true when something changed; call compute() afterwards to
## rebuild polygons() / triangles() / new_indices() — compute() alone decides what is shown, a result that no longer
## fits what a source may show (see there) is worked out again in that call.
## A result that is handed out here was never dropped, so it is still wanted: walls, doors and ground are those it was
## worked out with (the epoch is checked once more), and its source has not been worked out otherwise since.
func poll_background() -> bool:
	var merged := false
	for job in _jobs.poll():
		var e: Variant = _cache.get(job.slot)
		var ok := e != null and int(job.meta.get("epoch", -1)) == _epoch
		if ok and job.tag == "ahead" and not ahead_lag:
			ok = str(e.get("want", "")) == job.key   # strictly: only the place that is wanted now
		if not ok:
			jobs_dropped += 1
			continue
		var ne := _store(job.slot, job.key, str(job.meta.get("ctx", "")), job.meta.get("pos", Vector2.ZERO), str(job.meta.get("los_key", "")), job.out)
		ne["fresh"] = true
		if e.has("want"):
			ne["want"] = e["want"]
		jobs_taken += 1
		merged = true
	return merged


## Background work still running.
func busy() -> bool:
	return _jobs.busy()


## The job queue (tests hold results back with it: MapSightJobs.hold / release).
func jobs() -> MapSightJobs:
	return _jobs


## Drop all background work (map closed, scene stopped): no result is kept, and afterwards no thread works on a job of
## this vision any more (waits for jobs a thread has begun, at most the rest of one each).
func cancel_background() -> void:
	_jobs.clear()
	for id: Variant in _cache:
		(_cache[id] as Dictionary).erase("want")


# The cache entry of a source from a job's result; the place it was worked out for is kept (close_door cuts from it).
func _store(id: String, key: String, ctx: String, pos: Vector2, los_key: String, res: Dictionary) -> Dictionary:
	var e := {"key": key, "polys": res.get("polys", [] as Array[PackedVector2Array]), "tris": res.get("tris", []), "pos": pos, "box": res.get("box", Rect2()), "ctx": ctx}
	_cache[id] = e
	_los_cache[id] = {"key": los_key, "los": res.get("los", PackedVector2Array()), "box": e["box"]}
	_keep_lights(res)
	computed_total += 1
	return e


# The light polygons a job made or was handed by another job: the next compute() finds them.
func _keep_lights(res: Dictionary) -> void:
	var made: Dictionary = res.get("lights", {})
	for lk: Variant in made:
		if _light_cache.size() > 512:
			_light_cache.clear()
		_light_cache[lk] = {"key": made[lk][0], "poly": made[lk][1]}


# have: {los, box} of a source that keeps its line of sight — its job works out the lit parts only.
func _ask(id: String, s: Dictionary, key: String, ctx: String, tag: String, bounds: Rect2, limited: bool, cell_px: float, inp: Dictionary, have: Dictionary = {}) -> void:
	# (a look ahead takes its turn on the pool: it is asked for in every frame of a drag — MapSightJobs.at_once)
	_jobs.ask(id, key, job_work.bind(s.duplicate(true), bounds, limited, cell_px, inp, have), tag,
		{"epoch": _epoch, "ctx": ctx, "pos": s["pos"], "los_key": _los_key(s, bounds)}, tag == "ahead")


## The light polygons the jobs of one compute() share (any thread). A light that moved is needed by every source that
## can see its reach; each job making it for itself cost six jobs six light polygons each when a party carries six
## torches. Here each is made once: by the first job that asks, and whoever needs it meanwhile waits for that thread.
class Lit extends RefCounted:
	## Light polygons made here so far (tests).
	var made := 0
	var _lock := Mutex.new()
	var _cells: Dictionary = {}      # light key -> Cell

	class Cell extends RefCounted:
		var lock := Mutex.new()
		var done := false
		var key := ""
		var poly := PackedVector2Array()

	## [cache key, polygon] of light `l`. wait = false: [] when another thread is making it right now.
	func get_poly(l: Dictionary, inp: Dictionary, wait: bool = true) -> Array:
		var lk := str(l["key"])
		_lock.lock()
		var c: Cell = _cells.get(lk)
		if c == null:
			c = Cell.new()
			_cells[lk] = c
		_lock.unlock()
		if wait:
			c.lock.lock()
		elif not c.lock.try_lock():
			return []
		if not c.done:
			c.poly = MapVision.light_poly_pure(l, inp["light"], inp["ground"])
			c.key = MapVision.light_key(int(inp["rev"]), l)
			c.done = true
			_lock.lock()
			made += 1
			_lock.unlock()
		var got := [c.key, c.poly]
		c.lock.unlock()
		return got


# What the jobs of one compute() read: copies and lists that are never changed afterwards. The segment lists are
# copied once per epoch; the light polygons that are current are handed along, and the missing ones are made once for
# all jobs of this call (Lit).
func _job_inputs(lights: Array, limited: bool) -> Dictionary:
	if _frozen.is_empty() or int(_frozen["epoch"]) != _epoch:
		var sight := sight_segments.duplicate()
		var light := light_segments.duplicate()
		sight.make_read_only()
		light.make_read_only()
		_frozen = {"epoch": _epoch, "sight": sight, "light": light}
	var lit := {}
	if limited:
		for l: Dictionary in lights:
			var le: Variant = _light_cache.get(str(l["key"]))
			if le != null and le["key"] == light_key(_walls_rev, l):
				lit[str(l["key"])] = le["poly"]
	return {"sight": _frozen["sight"], "light": _frozen["light"], "ground": ground, "rev": _walls_rev, "lit": lit, "lights": lights.duplicate(true), "share": Lit.new()}


## The work of one job: the pictures of one source — any thread; it touches only what it was given (inp:
## _job_inputs(), whose shared light polygons are behind locks) and what it returns.
## have: {los, box} — the line of sight is the one the source already has, only its lit parts are worked out.
static func job_work(src: Dictionary, bounds: Rect2, limited: bool, cell_px: float, inp: Dictionary, have: Dictionary = {}) -> Dictionary:
	var los: PackedVector2Array
	var box: Rect2
	if have.is_empty():
		los = sight_polygon(src, bounds, inp["sight"], inp["ground"])
		box = MapGeo.polygon_bounds(los) if los.size() >= 3 else Rect2(src["pos"], Vector2.ZERO)
	else:
		los = have["los"]
		box = have["box"]
	var made := {}
	if limited and los.size() >= 3:
		# first the lights nobody is making yet, so that jobs which need the same lights do not queue up behind one
		# another for each of them in turn; seen_polys() then takes them in order and waits only for what is left
		var lit: Dictionary = inp["lit"]
		for l: Dictionary in inp["lights"]:
			var lk := str(l["key"])
			var lp: Vector2 = l["pos"]
			var lr: float = l["radius"]
			if lr <= 0.0 or lit.has(lk) or made.has(lk) or not box.intersects(Rect2(lp - Vector2(lr, lr), Vector2(lr, lr) * 2.0)):
				continue
			var got: Array = (inp["share"] as Lit).get_poly(l, inp, false)
			if not got.is_empty():
				made[lk] = got
	var polys := seen_polys(los, src, inp["lights"], limited, cell_px, inp["ground"], _job_light.bind(inp, made))
	var tris: Array = []
	for p in polys:
		tris.append(triangulate(p, src["pos"]))
	return {"polys": polys, "tris": tris, "los": los, "box": box, "lights": made}


static func _job_light(l: Dictionary, inp: Dictionary, made: Dictionary) -> PackedVector2Array:
	var lk := str(l["key"])
	var lit: Dictionary = inp["lit"]
	if lit.has(lk):
		return lit[lk]
	if not made.has(lk):
		made[lk] = (inp["share"] as Lit).get_poly(l, inp)
	return made[lk][1]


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
