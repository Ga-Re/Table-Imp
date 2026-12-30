class_name MapRoute
extends RefCounted
## Walking routes for figures (Play's walk tool): from A to B around walls, closed doors, windows, prepared rock, the map's
## edge and enemies. Pure data + a cached walk grid; draws nothing, moves nothing, changes no document. Main thread.
## (Not MapPath: that is the drawn road / hedge.)
##
##   var route := MapRoute.new(view)                 # one per MapView; follows walls, doors, level, grid by itself
##   route.prepare(size)                             # optional: build the grid on a worker (when the tool is chosen)
##   var r := route.plan(from, to, {"size": 1.0, "snap": true, "rule": rule, "occupants": MapRoute.occupants(tokens, token, ids)})
##   var g := route.plan_group(members, to, "file", opts)
##   var cut := MapRoute.split(r["points"], view.get_grid(), speed_units, rule)
##   route.check(points, {size, occupants})          # is a way found earlier still open? "" = yes; cheap
##   route.retreat(trail, {size, snap, occupants})   # back the way he came to the first place with room; cheap
##
## RESULT of plan(): {ok, reason, points, end, target, moved, cells, units, unit, text, run}
##   ok       there is a way                     points   PackedVector2Array, map px, first = from, last = end ([] = no way)
##   reason   "" | "here" (ok, already there) | "blocked" (no way) | "enemies" (only enemies are in the way) |
##            "no_space" (nowhere to stand near the target) | "start" (the figure is walled in / too big where it stands) |
##            "outside" | "building" (opts.wait = false and the grid is not ready) | "too_big" (far too many cells)
##   end      where the figure ends              target   what was asked for (snapped with opts.snap) — for the "blocked" mark
##   moved    end is not the asked place         cells / units / unit / text  as MapGeo.measure_path
##   run      length on the floor in cells (straight lines, for an even walking speed)
## OPTS: size (cells, 1), snap (true), rule ("chebyshev"), occupants ([]), reach (cells around the target in which a free
##   end is looked for, 3), wait (true; false = never build on the main thread)
## OCCUPANT: {pos: Vector2 map px, size: cells, hostile: bool} — hostile = walked around; nobody ends on any of them.
##
## CELL SPACE: everything is worked out in cells relative to grid.offset; an iso map is unprojected to its square floor
## (MapGeo.iso_ab), so distances and figures are right there too. Nodes lie 1/4 cell apart, aligned so that every cell
## centre, corner and hex edge midpoint is a node (huge maps: 1/2 cell). A node is free when a figure's CLEARANCE circle
## fits: smaller than the figure (it passes a one-cell gap at any angle); bends are moved away from corners afterwards.
## Open doors: a narrower clearance at the opening, for figures the door is wide enough for.
## Not supported: one-way walls (they block both ways); LIMITED walls do not block (as MapView.is_move_blocked).

const FORMATIONS: Array[String] = ["spread", "keep", "file", "pairs"]
## Clearance radius of a figure of one cell: square / iso / gridless, and hex (its one-cell gap is a hex edge, 0.58 cells).
## Smaller figures in proportion; bigger ones get the same slack, not more (a Huge figure does not fit two cells).
const CLEAR := 0.32
const CLEAR_HEX := 0.2
## The clearance bends are given where there is room.
const SOFT := 0.46
## Above this many nodes the grid is coarser; above the second there is none.
const MAX_FINE := 700000
const MAX_NODES := 2500000
const MAX_JUMP := 400000
const MAX_GRIDS := 4
## A free end that needs a wall to be crossed counts as this many cells farther away.
const BEHIND := 10.0

static var _masks: Dictionary = {}      # asset id -> {rev, data, size} of the last zone mask (one entry)
static var _spirals: Dictionary = {}    # radius -> Array of Vector2i, nearest first

var last_plan_ms := 0.0
var last_build_ms := 0.0

var _view: MapView
var _doc: Dictionary = {}
var _src: Dictionary = {}               # see _collect()
var _src_dirty := true
var _wall_rev := -1
var _look := 0
var _door_rev := 0
var _grids: Array[Grid] = []            # last used at the end

# ================================================================ source

func _init(view: MapView = null) -> void:
	_view = view
	if view != null:
		view.door_changed.connect(_on_door)      # methods, not lambdas: those would keep this route alive as long as the view
		view.rebuilt.connect(invalidate)
		view.level_changed.connect(_on_level)


func _on_door(_id: String, _state: int) -> void:
	_door_rev += 1


func _on_level(_level: String) -> void:
	invalidate()


## Work on a bare document (tests, tools without a view). Call again / invalidate() after a change.
func use_doc(doc: Dictionary) -> void:
	_doc = doc
	invalidate()


## Look at walls, grid and picture again at the next plan. Grids whose input is still the same are kept.
func invalidate() -> void:
	_src_dirty = true
	_door_rev += 1


func _map() -> Dictionary:
	return _view.get_map() if _view != null else _doc


## Is the grid for figures of `size` cells ready? Starts building it on a worker thread if not.
func prepare(size: float = 1.0) -> bool:
	var g := _grid(size, false)
	return g != null and g.error.is_empty()


## Bring _src up to date. false = no map.
func _sync() -> bool:
	var doc := _map()
	if doc.is_empty():
		return false
	if _view != null:
		_view.flush_walls()
		if _view.walls_rev != _wall_rev:
			_wall_rev = _view.walls_rev
			_src_dirty = true
			_door_rev += 1
	var bg := MapProps.background(doc)
	var item := Library.get_item(str(bg.get("asset_id", ""))) if not str(bg.get("asset_id", "")).is_empty() else {}
	var meta: Variant = item.get("meta")
	var look := hash([doc.get("grid"), doc.get("size"), bg, (meta as Dictionary).get("prep") if meta is Dictionary else null])
	if look != _look:
		_look = look
		_src_dirty = true
	if _src_dirty:
		_src_dirty = false
		_src = _collect(doc, bg, item)
	return true


# {type, px, to_map: Transform2D (cells -> map px), size, a, b: segment ends (cells), doors: {id: {a, b, mid, width}}, rock…, sig}
func _collect(doc: Dictionary, bg: Dictionary, item: Dictionary) -> Dictionary:
	var grid: Dictionary = doc.get("grid", {})
	var px := MapGeo.grid_px(grid)
	var type := MapGeo.grid_type(grid)
	var off := Store.v2(grid.get("offset", [0, 0]))
	var to_map := Transform2D(Vector2(px, 0), Vector2(0, px), off)
	if type == "iso":
		var b := MapGeo.ground_basis(grid)
		to_map = Transform2D(b.x * px, b.y * px, off)
	var inv := to_map.affine_inverse()
	var walls: Array = doc.get("walls", [])
	var doors := {}
	for w: Variant in walls:
		if not (w is Dictionary) or int((w as Dictionary).get("door", 0)) == Model.DOOR_NONE:
			continue
		var shut: Dictionary = (w as Dictionary).duplicate()
		shut["door_state"] = Model.DOOR_CLOSED
		var da := PackedVector2Array()
		var db := PackedVector2Array()
		_ends(MapGeo.wall_segments([shut], "move", px), inv, {}, da, db)
		var id := str(shut.get("id", ""))
		if da.is_empty() or doors.has(id):
			continue
		var p0 := da[0]
		var p1 := db[db.size() - 1]
		doors[id] = {"a": da, "b": db, "mid": (p0 + p1) * 0.5, "width": p0.distance_to(p1)}
	var a := PackedVector2Array()
	var b2 := PackedVector2Array()
	_ends(_view.wall_segments("move") if _view != null else MapGeo.wall_segments(walls, "move", px), inv, doors, a, b2)
	var src := {"type": type, "px": px, "to_map": to_map, "size": Store.v2(doc.get("size", [0, 0])), "a": a, "b": b2, "doors": doors,
		"rock": PackedByteArray(), "rock_size": Vector2i.ZERO, "rock_xf": Transform2D.IDENTITY}
	var rock_key := ""
	var orig := MapPrep.orig_size(item)
	if MapPrep.has_prep(item) and orig.x > 0.0 and orig.y > 0.0:
		var m := _mask(item)
		if not (m["data"] as PackedByteArray).is_empty():
			var ms: Vector2i = m["size"]
			src["rock"] = m["data"]
			src["rock_size"] = ms
			src["rock_xf"] = Transform2D(0.0, Vector2(ms) / orig, 0.0, Vector2.ZERO) * MapFit.xform(bg, orig).affine_inverse() * to_map
			rock_key = str([item.get("id"), m["rev"], src["rock_xf"]])
	src["sig"] = hash([type, to_map, src["size"], a, b2, doors, rock_key])
	return src


static func _ends(segs: Array[Dictionary], inv: Transform2D, skip: Dictionary, a: PackedVector2Array, b: PackedVector2Array) -> void:
	for s in segs:
		if int(s["level"]) != Model.SENSE_LIMITED and not skip.has(s["wall"]):
			a.append(inv * (s["a"] as Vector2))
			b.append(inv * (s["b"] as Vector2))


# the kinds of the zone mask, one byte per texel ([] = no rock in it)
static func _mask(item: Dictionary) -> Dictionary:
	var id := str(item.get("id", ""))
	var rev := str(((item["meta"] as Dictionary)["prep"] as Dictionary).get("rev", 0))
	var c: Dictionary = _masks.get(id, {})
	if c.is_empty() or c["rev"] != rev:
		c = {"rev": rev, "data": PackedByteArray(), "size": Vector2i.ZERO}
		var img := MapPrep.load_mask(id)
		if img != null:
			c["size"] = img.get_size()
			img.convert(Image.FORMAT_R8)
			var d := img.get_data()
			if d.has(MapPrep.ROCK):
				c["data"] = d
		_masks = {id: c}
	return c

# ================================================================ grids

func _grid(size: float, wait: bool) -> Grid:
	if not _sync():
		return null
	size = snappedf(clampf(size, 0.25, 20.0), 0.05)
	var g: Grid = null
	for i in _grids.size():
		if _grids[i].sig == int(_src["sig"]) and _grids[i].size == size:
			g = _grids[i]
			_grids.remove_at(i)
			break
	if g == null:
		g = Grid.new()
		g.setup(_src, size, _open_doors())
		g.door_rev = _door_rev
		if g.error.is_empty() and not wait:
			MapTasks.spawn(_build_job.bind(g), "walk grid")
			g.started = true
	_grids.append(g)
	if _grids.size() > MAX_GRIDS:
		_grids.remove_at(0)
	if not g.error.is_empty():
		return g
	if not g.ready:
		if not wait:
			return null
		if g.started:
			while not g.ready:
				OS.delay_usec(200)
		else:
			g.build()
	last_build_ms = g.build_ms
	if g.door_rev != _door_rev:
		g.door_rev = _door_rev
		g.set_open(_open_doors())
	return g


static func _build_job(g: Grid) -> void:
	g.build()


func _open_doors() -> Dictionary:
	var out := {}
	for w: Variant in _map().get("walls", []):
		if w is Dictionary and int((w as Dictionary).get("door", 0)) != Model.DOOR_NONE and int((w as Dictionary).get("door_state", 0)) == Model.DOOR_OPEN:
			out[str((w as Dictionary).get("id", ""))] = true
	return out

# ================================================================ planning

## The way of one figure (map px), see the head of the file.
func plan(from: Vector2, to: Vector2, opts: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var occ := _cells_of(opts.get("occupants", []))
	var r := _plan(from, to, opts, occ, Vector2.INF)
	last_plan_ms = (Time.get_ticks_usec() - t0) / 1000.0
	return r


## Several figures. members: [{id, from: Vector2, size}], the first one leads: it goes to `to`. formation: "spread" (free
## places around the target) | "keep" (the same offsets to the leader) | "file" (one behind the other on the leader's way) |
## "pairs" (two abreast). A place that is not free gives the nearest free one. The occupants must not contain the members.
## Returns {ok (somebody can walk), reason (the leader's), order: [ids, the leader first], plans: {id: result of plan()}}.
func plan_group(members: Array, to: Vector2, formation: String, opts: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var out := {"ok": false, "reason": "", "order": [], "plans": {}}
	if members.is_empty() or not _sync():
		out["reason"] = "start"
		return out
	var occ := _cells_of(opts.get("occupants", []))
	var o := opts.duplicate()
	var biggest := 1.0
	for m: Dictionary in members:
		biggest = maxf(biggest, float(m.get("size", 1.0)))
	o["reach"] = maxf(float(opts.get("reach", 3.0)), 3.0 + ceilf(sqrt(float(members.size()))) * biggest)
	var lead: Dictionary = members[0]
	o["size"] = float(lead.get("size", 1.0))
	# the leader looks for its place as a single figure does
	var lo := o.duplicate()
	lo["reach"] = float(opts.get("reach", 3.0))
	var lp := _plan(lead["from"], to, lo, occ, Vector2.INF)
	_book(out, lead, lp, occ)
	out["reason"] = lp["reason"]
	var inv := (_src["to_map"] as Transform2D).affine_inverse()
	var to_map: Transform2D = _src["to_map"]
	var goal: Vector2 = inv * ((lp["end"] if bool(lp["ok"]) else lp["target"]) as Vector2)
	var lead_from: Vector2 = inv * (lead["from"] as Vector2)
	var rest := members.slice(1)
	var near_to := goal if formation == "spread" else lead_from
	var dist := {}
	for m: Dictionary in rest:
		dist[m["id"]] = (inv * (m["from"] as Vector2)).distance_squared_to(near_to)
	rest.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return dist[a["id"]] < dist[b["id"]])
	var trail := PackedVector2Array()       # the leader's way backwards from its end, in cells
	if bool(lp["ok"]):
		for p: Vector2 in lp["points"]:
			trail.append(inv * p)
		trail.reverse()
	if trail.size() < 2 and formation in ["file", "pairs"]:
		formation = "spread"
	var back := 0.0
	var prev_size := float(lead.get("size", 1.0))
	var beside := formation == "pairs"      # the next one walks beside the one before it
	for m: Dictionary in rest:
		var size := float(m.get("size", 1.0))
		o["size"] = size
		var want := goal
		var eye := goal
		match formation:
			"keep":
				want = goal + (inv * (m["from"] as Vector2)) - lead_from
			"file", "pairs":
				if beside:
					var here := _along(trail, back)
					var side := _heading(trail, back).orthogonal() * (prev_size + size) * 0.5
					eye = here
					want = here + side
					if not _would_fit(want, size, o, occ, here):
						want = here - side
				else:
					back += (prev_size + size) * 0.5
					for i in 9:          # on slanting stretches the next cell may still be the one before
						if _would_fit(_along(trail, back + i * 0.25), size, o, occ, Vector2.INF):
							back += i * 0.25
							break
					want = _along(trail, back)
					eye = want
				if formation == "pairs":
					beside = not beside
				prev_size = maxf(size, prev_size) if formation == "pairs" and not beside else size
		_book(out, m, _plan(m["from"], to_map * want, o, occ, eye), occ)
	last_plan_ms = (Time.get_ticks_usec() - t0) / 1000.0
	return out


func _book(out: Dictionary, m: Dictionary, r: Dictionary, occ: Array[Dictionary]) -> void:
	(out["order"] as Array).append(m["id"])
	out["plans"][m["id"]] = r
	if bool(r["ok"]):
		out["ok"] = true
	# one that cannot walk stays where it is: nobody ends there
	var at: Vector2 = r["end"] if bool(r["ok"]) else m["from"]
	occ.append({"c": (_src["to_map"] as Transform2D).affine_inverse() * at, "size": float(m.get("size", 1.0)), "hostile": false})


# would a figure asked to stand at `c` get this very place?
func _would_fit(c: Vector2, size: float, opts: Dictionary, occ: Array[Dictionary], eye: Vector2) -> bool:
	var g := _grid(size, bool(opts.get("wait", true)))
	if g == null or not g.error.is_empty():
		return true
	var p := _snapped(c, size) if _snaps(opts) else c
	return g.is_free(p) and _fits(p, size, occ) and (eye == Vector2.INF or not g.crosses(eye, p))


func _snaps(opts: Dictionary) -> bool:
	return bool(opts.get("snap", true)) and str(_src["type"]) != "none"


func _snapped(c: Vector2, size: float) -> Vector2:
	var to_map: Transform2D = _src["to_map"]
	return to_map.affine_inverse() * MapGeo.snap_center(to_map * c, _map().get("grid", {}), size)


func _cells_of(list: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _sync():
		return out
	var inv := (_src["to_map"] as Transform2D).affine_inverse()
	for o: Dictionary in list:
		out.append({"c": inv * (o["pos"] as Vector2), "size": float(o.get("size", 1.0)), "hostile": bool(o.get("hostile", false))})
	return out


## Is the rest of a way (map px) still open? "" = yes | "blocked" (a wall or closed door crosses it) | "enemies" (a hostile
## figure stands on it) | "taken" (somebody stands at its end) | "building" (the walk grid is being built on a worker: ask
## again next frame). end: false = its last point is only a point on the way. Much cheaper than plan().
func check(points: PackedVector2Array, opts: Dictionary, end: bool = true) -> String:
	if points.is_empty() or not _sync():
		return ""
	var size := float(opts.get("size", 1.0))
	var g := _grid(size, false)
	if g == null:
		return "building"
	if not g.error.is_empty():
		return ""
	var pts := (_src["to_map"] as Transform2D).affine_inverse() * points
	for i in range(1, pts.size()):
		if g.crosses(pts[i - 1], pts[i]):
			return "blocked"
	var occ := _cells_of(opts.get("occupants", []))
	for o in occ:
		if not bool(o["hostile"]):
			continue
		var r := g.enemy_reach(float(o["size"])) * 0.85      # a way round somebody runs right along his reach
		for i in pts.size():
			if Geometry2D.get_closest_point_to_segment(o["c"], pts[maxi(0, i - 1)], pts[i]).distance_to(o["c"]) < r:
				return "enemies"
	return "taken" if end and not _fits(pts[pts.size() - 1], size, occ) else ""


## Back along the way somebody came (map px, first = where he is now, last = where he set out) to the first place with room:
## the points of that way ([] = none). It ends before a wall or closed door that crosses it by now, and before it comes
## nearer to a hostile figure than he may stand (or stands now). opts: size, snap, occupants.
func retreat(trail: PackedVector2Array, opts: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	if trail.size() < 2 or not _sync():
		return out
	var size := float(opts.get("size", 1.0))
	var g := _grid(size, true)
	if g == null or not g.error.is_empty():
		return out
	var to_map: Transform2D = _src["to_map"]
	var line := to_map.affine_inverse() * trail
	var occ := _cells_of(opts.get("occupants", []))
	var keep: Array[Vector3] = []            # hostile ones: middle, distance kept
	for o in occ:
		if bool(o["hostile"]):
			var c: Vector2 = o["c"]
			keep.append(Vector3(c.x, c.y, minf(g.enemy_reach(float(o["size"])), c.distance_to(line[0])) - 0.05))
	var long := 0.0
	for i in range(1, line.size()):
		long += line[i].distance_to(line[i - 1])
	var bends := PackedVector2Array([line[0]])
	var i := 1                               # the next bend, `run` cells along the line
	var run := line[0].distance_to(line[1])
	var last := line[0]
	for k in ceili(long / 0.25) + 1:
		var d := minf(k * 0.25, long)
		while i < line.size() - 1 and run <= d:
			if not _open(g, last, line[i], keep):
				return out
			last = line[i]
			bends.append(last)
			i += 1
			run += line[i].distance_to(line[i - 1])
		var at := _along(line, d)
		if not _open(g, last, at, keep):
			return out
		last = at
		var p := _snapped(at, size) if _snaps(opts) else at
		if g.is_free(p) and _fits(p, size, occ) and _open(g, at, p, keep):
			for q in [at, p]:
				if not (q as Vector2).is_equal_approx(bends[bends.size() - 1]):
					bends.append(q)
			out = to_map * bends
			out[0] = trail[0]
			return out
	return out


# a straight step (cells) without a wall and without coming too near to anybody in `keep`
static func _open(g: Grid, a: Vector2, b: Vector2, keep: Array[Vector3]) -> bool:
	if g.crosses(a, b):
		return false
	for e in keep:
		var c := Vector2(e.x, e.y)
		if Geometry2D.get_closest_point_to_segment(c, a, b).distance_to(c) < e.z:
			return false
	return true


# eye: free places that this point (cells) sees come first (INF = the target itself)
func _plan(from: Vector2, to: Vector2, opts: Dictionary, occ: Array[Dictionary], eye: Vector2) -> Dictionary:
	var grid: Dictionary = _map().get("grid", {})
	var size := float(opts.get("size", 1.0))
	var r := {"ok": false, "reason": "", "points": PackedVector2Array(), "end": from, "target": to, "moved": false,
		"cells": 0.0, "units": 0.0, "unit": str(grid.get("unit", "ft")), "text": "", "run": 0.0}
	var g := _grid(size, bool(opts.get("wait", true)))
	if g == null or not g.error.is_empty():
		r["reason"] = "building" if g == null else g.error
		return r
	var to_map: Transform2D = _src["to_map"]
	var inv := to_map.affine_inverse()
	var snap := _snaps(opts)
	if snap:
		r["target"] = MapGeo.snap_center(to, grid, size)
	var reach := float(opts.get("reach", 3.0))
	var ms: Vector2 = _src["size"]
	var inside := to.clamp(Vector2.ZERO, ms)
	if (inv * inside).distance_to(inv * to) > reach:
		r["reason"] = "outside"
		return r
	var enemies := g.block(occ)
	var c_from := inv * from
	var starts := g.starts(c_from)
	var pick := {"reason": "start"} if starts.is_empty() else _pick_end(g, inv * inside, size, snap, occ, starts, reach, eye)
	r["reason"] = pick["reason"]
	if str(pick["reason"]).is_empty():
		var end: Vector2 = pick["c"]
		var node := g.near_free(end)
		var way := PackedVector2Array()
		var label := g.label_of(node)
		way = g.way(c_from, starts[label], node, end)
		if way.is_empty():
			r["reason"] = "enemies" if enemies else "blocked"
		else:
			var pts := to_map * way
			pts[0] = from
			var e := MapGeo.snap_center(pts[pts.size() - 1], grid, size) if snap else (to if bool(pick["exact"]) else pts[pts.size() - 1])
			pts[pts.size() - 1] = e
			r["ok"] = true
			r["points"] = pts
			r["end"] = e
			r["moved"] = e.distance_to(r["target"]) > 0.01 * float(_src["px"])
			var m := MapGeo.measure_path(pts, grid, str(opts.get("rule", "chebyshev")))
			for k: String in ["cells", "units", "unit", "text"]:
				r[k] = m[k]
			var run := 0.0
			for i in range(1, way.size()):
				run += way[i].distance_to(way[i - 1])
			r["run"] = run
			if from.distance_to(e) < 0.01 * float(_src["px"]):
				r["reason"] = "here"
	g.unblock()
	return r


# The nearest place to stand near `c`: {reason, c, exact}. A place that cannot be reached is not silently replaced by one on
# the other side of the wall: only when both are about equally near (a click on the wall itself).
func _pick_end(g: Grid, c: Vector2, size: float, snap: bool, occ: Array[Dictionary], starts: Dictionary, reach: float, eye: Vector2) -> Dictionary:
	var look := c if eye == Vector2.INF else eye
	var first := _snapped(c, size) if snap else c
	if g.is_free(first) and _fits(first, size, occ) and not g.crosses(look, first):
		if starts.has(g.label_of(g.near_free(first))):
			return {"reason": "", "c": first, "exact": true}
	var hex := str(_src["type"]).begins_with("hex")
	var step := Vector2(0.5, 0.5) if size < 0.99 else Vector2.ONE
	if not snap:
		step = Vector2(g.sx, g.sy)
		first = g.pos_of(g.node_near(c))
	var n := ceili(reach / minf(step.x, step.y)) + 1
	var best := INF
	var best_c := Vector2.ZERO
	var natural := INF
	var grid: Dictionary = _map().get("grid", {})
	var to_map: Transform2D = _src["to_map"]
	var inv := to_map.affine_inverse()
	var cell := MapGeo.cell_of(to_map * first, grid) if hex and snap else Vector2i.ZERO
	for o: Vector2i in _spiral(n):
		if minf(natural, best) < INF and Vector2(o).length() * minf(step.x, step.y) * (0.8 if hex else 1.0) - 1.5 > minf(best, natural + 0.75):
			break
		var p := inv * MapGeo.cell_center(cell + o, grid) if hex and snap else first + Vector2(o) * step
		var d := p.distance_to(c)
		if d > reach + 0.75 or d >= best or not g.is_free(p) or not _fits(p, size, occ):
			continue
		if g.crosses(look, p):
			d += BEHIND
		natural = minf(natural, d)
		if d < best and starts.has(g.label_of(g.near_free(p))):
			best = d
			best_c = p
	if natural == INF:
		return {"reason": "no_space"}
	if best > natural + 0.75:
		return {"reason": "blocked"}
	if not snap:          # from the node on towards the very point, as far as the figure fits
		var node := best_c
		for i in range(1, 9):
			var p := c.lerp(node, i / 8.0)
			if g.is_free(p) and _fits(p, size, occ) and not g.crosses(node, p):
				return {"reason": "", "c": p, "exact": false}
	return {"reason": "", "c": best_c, "exact": false}


# does a figure at `c` stand clear of all others? (cells; blocks on square floors, circles on hex / without a grid)
func _fits(c: Vector2, size: float, occ: Array[Dictionary]) -> bool:
	var round_ := str(_src["type"]) in ["hex_h", "hex_v", "none"]
	for o in occ:
		var d := ((o["c"] as Vector2) - c).abs()
		var lim := (size + float(o["size"])) * 0.5 * (0.93 if round_ else 0.85)
		if (d.length() if round_ else maxf(d.x, d.y)) < lim:
			return false
	return true


static func _spiral(n: int) -> Array:
	n = clampi(n, 1, 80)
	if not _spirals.has(n):
		var list: Array = []
		for y in range(-n, n + 1):
			for x in range(-n, n + 1):
				if x * x + y * y <= n * n:
					list.append(Vector2i(x, y))
		list.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			var da := a.length_squared()
			var db := b.length_squared()
			return da < db if da != db else (a.y < b.y if a.y != b.y else a.x < b.x))
		_spirals[n] = list
	return _spirals[n]


# the point `dist` cells along a line (its last point when it is shorter)
static func _along(line: PackedVector2Array, dist: float) -> Vector2:
	for i in range(1, line.size()):
		var l := line[i].distance_to(line[i - 1])
		if dist <= l and l > 0.0:
			return line[i - 1].lerp(line[i], dist / l)
		dist -= l
	return line[line.size() - 1]


# walking direction there, one of eight (the line runs backwards)
static func _heading(line: PackedVector2Array, dist: float) -> Vector2:
	var d := _along(line, dist) - _along(line, dist + 0.7)
	if d.length_squared() < 0.0001:
		d = line[0] - line[line.size() - 1]
	if d.length_squared() < 0.0001:
		return Vector2.RIGHT
	var v := Vector2.from_angle(snappedf(d.angle(), PI / 4.0))
	return v / maxf(absf(v.x), absf(v.y))

# ================================================================ helpers for the tool

## Cut a way where its measured length (MapGeo.measure_path with `rule`) goes beyond `units` (map units, e.g. the speed).
## {near: points up to there, far: points beyond it ([] = all within reach)}; both contain the cutting point.
static func split(points: PackedVector2Array, grid: Dictionary, units: float, rule: String = "chebyshev") -> Dictionary:
	var out := {"near": points, "far": PackedVector2Array()}
	if points.size() < 2 or float(MapGeo.measure_path(points, grid, rule)["units"]) <= units + 0.001:
		return out
	var head := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		head.append(points[i])
		if float(MapGeo.measure_path(head, grid, rule)["units"]) > units + 0.001:
			var lo := 0.0
			var hi := 1.0
			for k in 16:
				var t := (lo + hi) * 0.5
				head[i] = points[i - 1].lerp(points[i], t)
				if float(MapGeo.measure_path(head, grid, rule)["units"]) > units + 0.001:
					hi = t
				else:
					lo = t
			head[i] = points[i - 1].lerp(points[i], lo)
			var tail := PackedVector2Array([head[i]])
			tail.append_array(points.slice(i))
			return {"near": head, "far": tail}
	return out


## "party" | "hostile" | "neutral" of a token. A monster is hostile even with the default ring "friendly" (as JournalHp).
static func side_of(t: Dictionary) -> String:
	var kind := str(t.get("kind", "pc"))
	var ring := str(t.get("disposition", ""))
	if kind == "pc":
		return "party"
	if ring == "hostile" or (kind == "monster" and ring != "neutral"):
		return "hostile"
	return "party" if ring == "friendly" else "neutral"


## Occupants for plan() from the tokens of the level, as `mover` (a token) sees them: hostile = the other side. Without the
## ids in `skip` (the walking figures), party markers and everything attached to another item (riders, torches).
## down: ids of defeated figures — they can be crossed.
static func occupants(tokens: Array, mover: Dictionary, skip: Array = [], down: Array = []) -> Array:
	var out: Array = []
	var me := side_of(mover)
	for t: Variant in tokens:
		if not (t is Dictionary):
			continue
		var d: Dictionary = t
		var id := str(d.get("id", ""))
		if skip.has(id) or id == str(mover.get("id", "?")) or str(d.get("kind", "")) == "marker" or not str(d.get("attached_to", "")).is_empty():
			continue
		var s := side_of(d)
		out.append({"id": id, "pos": Store.v2(d.get("pos", [0, 0])), "size": Store.f(d.get("size", 1.0), 1.0),
			"hostile": s != me and s != "neutral" and me != "neutral" and not down.has(id)})
	return out

# ================================================================ the walk grid

## Free / solid nodes for one clearance. setup() on the main thread, build() on any, the rest on the main thread.
class Grid extends RefCounted:
	var sig := 0
	var size := 1.0
	var error := ""
	var started := false
	var ready := false
	var door_rev := 0
	var build_ms := 0.0
	var sx := 0.25
	var sy := 0.25
	var nx := 0
	var ny := 0

	var _org := Vector2.ZERO                # node (0, 0) in cells
	var _r := 0.32                          # clearance radius
	var _r_door := 0.2
	var _soft := 0.46
	var _area := PackedVector2Array()       # the map's outline, a little inset
	var _a := PackedVector2Array()          # segments: the walls, then those of the doors
	var _b := PackedVector2Array()
	var _on := PackedByteArray()            # 0 = segment of an open door
	var _doors: Dictionary = {}             # id -> {from, to: segment range, mid, width, open}
	var _buckets: Dictionary = {}           # cell key -> PackedInt32Array of segments
	var _rock := PackedByteArray()
	var _rock_size := Vector2i.ZERO
	var _rock_xf := Transform2D.IDENTITY
	var _base := PackedByteArray()          # 1 = outside / rock, 2 = too near to rock
	var _solid := PackedByteArray()         # 1 = no standing here, 2 = an enemy, for one plan only (block())
	var _nav: AStarGrid2D
	var _run_key := PackedInt32Array()      # first node of each free run (ascending) …
	var _run_end := PackedInt32Array()
	var _run_label := PackedInt32Array()    # … and its connected area
	var _labels_old := true
	var _blocked := PackedInt32Array()      # nodes made solid for one plan (enemies)


	func setup(src: Dictionary, p_size: float, open: Dictionary) -> void:
		sig = int(src["sig"])
		size = p_size
		var type := str(src["type"])
		var hex := type.begins_with("hex")
		var ms: Vector2 = src["size"]
		var inv := (src["to_map"] as Transform2D).affine_inverse()
		var inset := minf(0.1 * float(src["px"]), minf(ms.x, ms.y) * 0.25)
		_area = inv * MapGeo.rect_polygon(Rect2(Vector2.ZERO, ms).grow(-inset))
		var box := MapGeo.polygon_bounds(_area)
		var div := 4
		while true:
			sx = (MapGeo.HEX_H if type == "hex_v" else 1.0) / div
			sy = (MapGeo.HEX_H if type == "hex_h" else 1.0) / div
			_org = Vector2(MapGeo.HEX_R if type == "hex_v" else 0.0, MapGeo.HEX_R if type == "hex_h" else 0.0)
			_org += ((box.position - _org) / Vector2(sx, sy)).ceil() * Vector2(sx, sy)
			nx = maxi(1, floori((box.end.x - _org.x) / sx + 0.001) + 1)
			ny = maxi(1, floori((box.end.y - _org.y) / sy + 0.001) + 1)
			if div == 2 or nx * ny <= MapRoute.MAX_FINE:
				break
			div = 2
		if nx * ny > MapRoute.MAX_NODES or ms.x <= 0.0 or ms.y <= 0.0:
			error = "too_big"
			return
		# a diagonal step between two free nodes can only cross a wall when the clearance is less than half the step
		var least := Vector2(sx, sy).length() * 0.5 + 0.005
		var one := MapRoute.CLEAR_HEX if hex else MapRoute.CLEAR
		_r = maxf(least, one * size if size < 1.0 else size * 0.5 - (0.5 - one))
		_r_door = maxf(least, _r - 0.12)
		_soft = maxf(_r, MapRoute.SOFT * size)
		_a = (src["a"] as PackedVector2Array).duplicate()
		_b = (src["b"] as PackedVector2Array).duplicate()
		_on.resize(_a.size())
		_on.fill(1)
		for id: String in src["doors"]:
			var d: Dictionary = src["doors"][id]
			var from := _a.size()
			_a.append_array(d["a"])
			_b.append_array(d["b"])
			_doors[id] = {"from": from, "to": _a.size(), "mid": d["mid"], "width": d["width"], "open": open.has(id)}
			for i in range(from, _a.size()):
				_on.append(0 if open.has(id) else 1)
		_rock = src["rock"]
		_rock_size = src["rock_size"]
		_rock_xf = src["rock_xf"]


	func build() -> void:
		var t0 := Time.get_ticks_usec()
		_fill_area()
		_solid = _base.duplicate()
		if not _rock.is_empty():
			_add_rock()
		for i in _a.size():
			_put_in_buckets(i)
			if _on[i] == 1:
				_stamp(_a[i], _b[i])
		for d: Dictionary in _doors.values():
			if bool(d["open"]):
				_refresh(d)
		_nav = AStarGrid2D.new()
		_nav.region = Rect2i(0, 0, nx, ny)
		_nav.offset = _org
		_nav.cell_size = Vector2(sx, sy)
		_nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ALWAYS     # safe, see `least` in setup()
		_nav.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		_nav.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		_nav.jumping_enabled = nx * ny <= MapRoute.MAX_JUMP     # measured: 3 x faster on 100 x 100 cells, slower on 200 x 200
		_nav.update()
		_nav.fill_solid_region(_nav.region, true)
		_label()
		for i in _run_key.size():
			var k := _run_key[i]
			_nav.fill_solid_region(Rect2i(k % nx, k / nx, _run_end[i] - k, 1), false)
		build_ms = (Time.get_ticks_usec() - t0) / 1000.0
		ready = true


	# base: 0 inside the map's outline (convex), 1 outside
	func _fill_area() -> void:
		var ones := PackedByteArray()
		ones.resize(nx)
		ones.fill(1)
		var zeros := PackedByteArray()
		zeros.resize(nx)
		var n := _area.size()
		for iy in ny:
			var y := _org.y + iy * sy
			var lo := INF
			var hi := -INF
			for i in n:
				var p := _area[i]
				var q := _area[(i + 1) % n]
				if (p.y < y - 0.0001 and q.y < y - 0.0001) or (p.y > y + 0.0001 and q.y > y + 0.0001):
					continue
				if absf(p.y - q.y) < 0.0001:
					lo = minf(lo, minf(p.x, q.x))
					hi = maxf(hi, maxf(p.x, q.x))
				else:
					var x := p.x + (q.x - p.x) * clampf((y - p.y) / (q.y - p.y), 0.0, 1.0)
					lo = minf(lo, x)
					hi = maxf(hi, x)
			var i0 := nx
			var i1 := nx
			if lo <= hi:
				i0 = clampi(ceili((lo - _org.x) / sx - 0.001), 0, nx)
				i1 = clampi(floori((hi - _org.x) / sx + 0.001) + 1, i0, nx)
			_base.append_array(ones.slice(0, i0))
			_base.append_array(zeros.slice(0, i1 - i0))
			_base.append_array(ones.slice(0, nx - i1))


	func _add_rock() -> void:
		var w := _rock_size.x
		var h := _rock_size.y
		var du := _rock_xf.x * sx
		var hit := PackedInt32Array()
		for iy in ny:
			var u := _rock_xf * (_org + Vector2(0.0, iy * sy))
			var k := iy * nx
			for ix in nx:
				if u.x >= 0.0 and u.y >= 0.0 and u.x < w and u.y < h and _rock[int(u.y) * w + int(u.x)] == MapPrep.ROCK and _base[k + ix] == 0:
					_base[k + ix] = 1
					hit.append(k + ix)
				u += du
		var near: Array[Vector2i] = []
		var m := ceili(_r / minf(sx, sy))
		for y in range(-m, m + 1):
			for x in range(-m, m + 1):
				if Vector2(x * sx, y * sy).length() < _r - 0.02 and (x != 0 or y != 0):
					near.append(Vector2i(x, y))
		for k in hit:
			_solid[k] = 1
			var x := k % nx
			var y := k / nx
			if (x == 0 or _base[k - 1] == 1) and (x == nx - 1 or _base[k + 1] == 1) and (y == 0 or _base[k - nx] == 1) and (y == ny - 1 or _base[k + nx] == 1):
				continue
			for o in near:
				var x2 := x + o.x
				var y2 := y + o.y
				if x2 >= 0 and y2 >= 0 and x2 < nx and y2 < ny and _base[y2 * nx + x2] == 0:
					_base[y2 * nx + x2] = 2
					_solid[y2 * nx + x2] = 1


	# every node nearer than _r to the segment becomes solid, row by row
	func _stamp(a: Vector2, b: Vector2) -> void:
		var r := _r - 0.002
		var d := b - a
		var len_ := d.length()
		if len_ > 0.0:
			d /= len_
		var i0 := maxi(0, ceili((minf(a.y, b.y) - r - _org.y) / sy))
		var i1 := mini(ny - 1, floori((maxf(a.y, b.y) + r - _org.y) / sy))
		for iy in range(i0, i1 + 1):
			var y := _org.y + iy * sy
			var lo := INF
			var hi := -INF
			var ya := y - a.y
			var yb := y - b.y
			if absf(ya) < r:
				var h := sqrt(r * r - ya * ya)
				lo = a.x - h
				hi = a.x + h
			if absf(yb) < r:
				var h := sqrt(r * r - yb * yb)
				lo = minf(lo, b.x - h)
				hi = maxf(hi, b.x + h)
			# the band between the ends: |across| <= r and 0 <= along <= length
			var l := -INF
			var g := INF
			if absf(d.y) > 0.00001:
				var c := ya * d.x / d.y
				var e := r / absf(d.y)
				l = c - e
				g = c + e
			elif absf(ya) > r:
				l = INF
			if absf(d.x) > 0.00001:
				var p := -ya * d.y / d.x
				var q := (len_ - ya * d.y) / d.x
				l = maxf(l, minf(p, q))
				g = minf(g, maxf(p, q))
			elif ya * d.y < 0.0 or ya * d.y > len_:
				l = INF
			if l <= g:
				lo = minf(lo, a.x + l)
				hi = maxf(hi, a.x + g)
			if lo > hi:
				continue
			var k := iy * nx
			for ix in range(maxi(0, ceili((lo - _org.x) / sx)), mini(nx - 1, floori((hi - _org.x) / sx)) + 1):
				_solid[k + ix] = 1


	static func _key(x: int, y: int) -> int:
		return (y + 100000) * 1000000 + x + 100000


	func _put_in_buckets(i: int) -> void:
		var a := _a[i]
		var b := _b[i]
		var n := maxi(1, ceili(a.distance_to(b) / 3.0))
		for k in n:
			var p := a.lerp(b, float(k) / n)
			var q := a.lerp(b, float(k + 1) / n)
			for y in range(floori(minf(p.y, q.y)), floori(maxf(p.y, q.y)) + 1):
				for x in range(floori(minf(p.x, q.x)), floori(maxf(p.x, q.x)) + 1):
					var key := _key(x, y)
					if not _buckets.has(key):
						_buckets[key] = PackedInt32Array([i])
					else:
						var l: PackedInt32Array = _buckets[key]
						if l[l.size() - 1] != i:
							l.append(i)
							_buckets[key] = l


	# closed / solid segments with a part in the box
	func _segs_in(box: Rect2) -> PackedInt32Array:
		var out := PackedInt32Array()
		var seen := {}
		for y in range(floori(box.position.y), floori(box.end.y) + 1):
			for x in range(floori(box.position.x), floori(box.end.x) + 1):
				var l: Variant = _buckets.get(_key(x, y))
				if l == null:
					continue
				for i: int in l:
					if _on[i] == 1 and not seen.has(i):
						seen[i] = true
						out.append(i)
		return out


	# ---------------------------------------------------------------- doors

	## The doors that are open now ({id: true}); only the surroundings of changed ones are worked out again.
	func set_open(open: Dictionary) -> void:
		for id: String in _doors:
			var d: Dictionary = _doors[id]
			if bool(d["open"]) == open.has(id):
				continue
			d["open"] = open.has(id)
			for i in range(int(d["from"]), int(d["to"])):
				_on[i] = 0 if open.has(id) else 1
			_refresh(d)
			_labels_old = true


	func _refresh(door: Dictionary) -> void:
		var box := Rect2(_a[int(door["from"])], Vector2.ZERO)
		for i in range(int(door["from"]), int(door["to"])):
			box = box.expand(_a[i]).expand(_b[i])
		box = box.grow(_r + 0.3)
		var near: Array[int] = []
		near.assign(Array(_segs_in(box.grow(_r))))
		var wide: Array[Vector3] = []       # openings (mid, reach²) where the narrow clearance counts
		for d: Dictionary in _doors.values():
			if bool(d["open"]) and float(d["width"]) >= size - 0.45 and box.grow(float(d["width"])).has_point(d["mid"]):
				var m: Vector2 = d["mid"]
				wide.append(Vector3(m.x, m.y, pow(float(d["width"]) * 0.5 + _r, 2.0)))
		for iy in range(maxi(0, ceili((box.position.y - _org.y) / sy)), mini(ny - 1, floori((box.end.y - _org.y) / sy)) + 1):
			for ix in range(maxi(0, ceili((box.position.x - _org.x) / sx)), mini(nx - 1, floori((box.end.x - _org.x) / sx)) + 1):
				var p := Vector2(_org.x + ix * sx, _org.y + iy * sy)
				var k := iy * nx + ix
				var r := _r
				for o in wide:
					if p.distance_squared_to(Vector2(o.x, o.y)) <= o.z:
						r = _r_door
				var s := 1 if _base[k] == 1 or (_base[k] == 2 and r == _r) else 0
				if s == 0:
					var r2 := (r - 0.002) * (r - 0.002)
					for i in near:
						if Geometry2D.get_closest_point_to_segment(p, _a[i], _b[i]).distance_squared_to(p) < r2:
							s = 1
							break
				if s != _solid[k]:
					_solid[k] = s
					if _nav != null:
						_nav.set_point_solid(Vector2i(ix, iy), s == 1)


	# ---------------------------------------------------------------- connected areas

	# runs of free nodes per row, joined with those they touch (also diagonally) in the row above
	func _label() -> void:
		_labels_old = false
		_run_key.clear()
		_run_end.clear()
		_run_label.clear()
		var parent := PackedInt32Array()
		var prev_from := 0
		var prev_to := 0
		for iy in ny:
			var from := _run_key.size()
			var k := iy * nx
			var end := k + nx
			var p := prev_from
			while k < end:
				k = _solid.find(0, k)
				if k < 0 or k >= end:
					break
				var e := _solid.find(1, k)
				if e < 0 or e > end:
					e = end
				var me := _run_key.size()
				_run_key.append(k)
				_run_end.append(e)
				parent.append(me)
				while p < prev_to and _run_end[p] + nx < k:
					p += 1
				var q := p
				while q < prev_to and _run_key[q] + nx <= e:
					var ra := q
					while parent[ra] != ra:
						parent[ra] = parent[parent[ra]]
						ra = parent[ra]
					var rb := me
					while parent[rb] != rb:
						parent[rb] = parent[parent[rb]]
						rb = parent[rb]
					if ra != rb:
						parent[maxi(ra, rb)] = mini(ra, rb)
					q += 1
				k = e
			prev_from = from
			prev_to = _run_key.size()
		_run_label.resize(parent.size())
		for i in parent.size():
			_run_label[i] = _run_label[parent[i]] if parent[i] != i else i


	## Number of the connected area of a node (-1 = solid). Enemies do not count here.
	func label_of(n: Vector2i) -> int:
		if _labels_old:
			_label()
		if n.x < 0:
			return -1
		var k := n.y * nx + n.x
		var i := _run_key.bsearch(k, false) - 1
		return _run_label[i] if i >= 0 and k < _run_end[i] else -1


	# ---------------------------------------------------------------- questions

	func pos_of(n: Vector2i) -> Vector2:
		return _org + Vector2(n) * Vector2(sx, sy)


	func node_near(c: Vector2) -> Vector2i:
		return Vector2i(((c - _org) / Vector2(sx, sy)).round()).clamp(Vector2i.ZERO, Vector2i(nx - 1, ny - 1))


	func _is_free(n: Vector2i) -> bool:
		return n.x >= 0 and n.y >= 0 and n.x < nx and n.y < ny and _solid[n.y * nx + n.x] == 0


	## The free node a figure at `c` stands on or right beside ((-1, -1) = none).
	func near_free(c: Vector2) -> Vector2i:
		var n := node_near(c)
		if _is_free(n):
			return n
		var best := Vector2i(-1, -1)
		var best_d := INF
		for y in range(-1, 2):
			for x in range(-1, 2):
				var m := n + Vector2i(x, y)
				var d := pos_of(m).distance_squared_to(c)
				if d < best_d and _is_free(m):
					best_d = d
					best = m
		return best


	## Can the figure stand at `c` (walls, rock, the map's edge, enemies)?
	func is_free(c: Vector2) -> bool:
		var n := node_near(c)
		var off := (pos_of(n) - c).abs()
		if off.x > sx * 0.51 or off.y > sy * 0.51:
			return false                    # outside the grid
		if off.length_squared() < 0.0001:
			return _is_free(n)
		# between the nodes: the exact distance (enemies: see MapRoute._fits)
		return _base[n.y * nx + n.x] == 0 and near_free(c).x >= 0 and wall_near(c, _r).is_empty()


	## The nearest wall point within `r` cells: {d, p} ({} = none).
	func wall_near(c: Vector2, r: float) -> Dictionary:
		var best := r * r
		var out := {}
		for i in _segs_in(Rect2(c, Vector2.ZERO).grow(r)):
			var p := Geometry2D.get_closest_point_to_segment(c, _a[i], _b[i])
			var d := p.distance_squared_to(c)
			if d < best:
				best = d
				out = {"d": sqrt(d), "p": p}
		return out


	## Does the straight line cross a wall? Walls right at `a` are left out (a figure standing on a wall may leave).
	func crosses(a: Vector2, b: Vector2) -> bool:
		if a.is_equal_approx(b):
			return false
		var n := maxi(1, ceili(a.distance_to(b) / 2.0))
		for k in n:
			var p := a.lerp(b, float(k) / n)
			for i in _segs_in(Rect2(p, Vector2.ZERO).expand(a.lerp(b, float(k + 1) / n))):
				if Geometry2D.segment_intersects_segment(a, b, _a[i], _b[i]) != null \
						and Geometry2D.get_closest_point_to_segment(a, _a[i], _b[i]).distance_squared_to(a) > 0.0009:
					return true
		return false


	## Where a figure at `c` enters the grid: {area: node}; {} = it cannot move. More than one area when it stands on a wall.
	func starts(c: Vector2) -> Dictionary:
		var out := {}
		var n := node_near(c)
		var in_rock := _base[n.y * nx + n.x] == 1
		for leave: bool in ([false, true] if in_rock else [false]):
			var first := INF
			for o: Vector2i in MapRoute._spiral(ceili((1.0 + size * 0.5) / minf(sx, sy)) * (2 if leave else 1)):
				var m := n + o
				if not _is_free(m):
					continue
				var p := pos_of(m)
				var d := p.distance_to(c)
				if d > first + 0.6:
					break
				var l := label_of(m)
				if out.has(l) or (not leave and crosses(c, p)):
					continue
				first = minf(first, d)
				out[l] = m
			if not out.is_empty():
				break
		return out


	## How near the middle of a figure may come to that of an enemy of `other` cells.
	func enemy_reach(other: float) -> float:
		return _r + other * 0.45


	## Make the surroundings of hostile figures solid until unblock(). true = there are any.
	func block(occ: Array[Dictionary]) -> bool:
		if _labels_old:
			_label()                        # without the enemies
		var any := false
		for o in occ:
			if not bool(o["hostile"]):
				continue
			any = true
			var c: Vector2 = o["c"]
			var r := enemy_reach(float(o["size"]))
			for iy in range(maxi(0, ceili((c.y - r - _org.y) / sy)), mini(ny - 1, floori((c.y + r - _org.y) / sy)) + 1):
				var y := _org.y + iy * sy - c.y
				var h := sqrt(maxf(0.0, r * r - y * y))
				for ix in range(maxi(0, ceili((c.x - h - _org.x) / sx)), mini(nx - 1, floori((c.x + h - _org.x) / sx)) + 1):
					var k := iy * nx + ix
					if _solid[k] == 0:
						_solid[k] = 2
						_blocked.append(k)
						_nav.set_point_solid(Vector2i(ix, iy), true)
		return any


	func unblock() -> void:
		for k in _blocked:
			_solid[k] = 0
			_nav.set_point_solid(Vector2i(k % nx, k / nx), false)
		_blocked.clear()


	# ---------------------------------------------------------------- the way

	## The straightened way in cells: from, …, end ([] = none).
	func way(from: Vector2, start: Vector2i, goal: Vector2i, end: Vector2) -> PackedVector2Array:
		if not _is_free(start) or not _is_free(goal):
			return PackedVector2Array()
		var raw := _nav.get_point_path(start, goal)
		if raw.is_empty():
			return raw
		var pts := PackedVector2Array([from])
		for i in raw.size():
			if i > 0 and i < raw.size() - 1 and (raw[i] - raw[i - 1]).normalized().is_equal_approx((raw[i + 1] - raw[i]).normalized()):
				continue
			if not raw[i].is_equal_approx(pts[pts.size() - 1]):
				pts.append(raw[i])
		if not end.is_equal_approx(pts[pts.size() - 1]):
			pts.append(end)
		elif pts.size() == 1:
			pts.append(end)
		# the grid only knows eight directions: twice more with points along the legs, from the start and from the end, so
		# that the bends move to where they belong
		var line := _pull(pts)
		for pass_ in 2:
			if line.size() < 3:
				break
			line = _pull(_dense(line))
			line.reverse()
		if line.size() > 1 and line[0] != from:
			line.reverse()
		return _round_corners(line)


	func _dense(pts: PackedVector2Array) -> PackedVector2Array:
		var out := PackedVector2Array([pts[0]])
		var n := pts.size()
		for i in range(1, n):
			# a leg into or out of a tight spot stays as it is
			var tight := (i == 1 or i == n - 1) and not _clear(pts[i - 1], pts[i])
			var k := 1 if tight else ceili(pts[i].distance_to(pts[i - 1]) / 0.36)
			for j in range(1, k):
				out.append(pts[i - 1].lerp(pts[i], float(j) / k))
			out.append(pts[i])
		return out


	# leave out every point that is not needed to get around something
	func _pull(pts: PackedVector2Array) -> PackedVector2Array:
		var out := PackedVector2Array([pts[0]])
		var i := 0
		var n := pts.size()
		while i < n - 1:
			# farther and farther in doubled steps, then back in halved ones
			var j := i + 1
			var step := 1
			while j + step < n and _clear(pts[i], pts[j + step]):
				j += step
				step *= 2
			while step > 0:
				if j + step < n and _clear(pts[i], pts[j + step]):
					j += step
				step /= 2
			out.append(pts[j])
			i = j
		return out


	# Is the straight line free for the figure? The nodes on both sides of it, column by column along its longer axis.
	func _clear(a: Vector2, b: Vector2) -> bool:
		var p := (a - _org) / Vector2(sx, sy)
		var q := (b - _org) / Vector2(sx, sy)
		var flat := absf(q.x - p.x) >= absf(q.y - p.y)
		if not flat:
			p = Vector2(p.y, p.x)
			q = Vector2(q.y, q.x)
		if p.x > q.x:
			var t := p
			p = q
			q = t
		var i0 := ceili(p.x - 0.001)
		var i1 := floori(q.x + 0.001)
		if i1 - i0 < 1:
			return not crosses(a, b) and _is_free(node_near(b))
		var k := (q.y - p.y) / (q.x - p.x)
		var along := 1 if flat else nx
		var across := nx if flat else 1
		var most := (nx if flat else ny) - 1
		var most2 := (ny if flat else nx) - 1
		if i0 < 0 or i1 > most:
			return false
		for i in range(i0, i1 + 1):
			var v := p.y + (i - p.x) * k
			var f := floori(v + 0.02)
			if f < 0 or f > most2:
				return false
			var at := i * along + f * across
			var s0 := _solid[at]
			var s1 := s0 if v - f <= 0.02 else (_solid[at + across] if f < most2 else 1)
			if s0 == 0 and s1 == 0:
				continue
			# between a free node and one too near to a wall: the exact distance decides (not beside rock and enemies)
			if (s0 != 0 and s1 != 0) or s0 == 2 or s1 == 2 or _base[at] != 0 or (f < most2 and _base[at + across] != 0):
				return false
			var c := _org + (Vector2(i, v) if flat else Vector2(v, i)) * Vector2(sx, sy)
			if not wall_near(c, _r).is_empty():
				return false
		return true


	# move the bends away from the walls they hug, as far as there is room
	func _round_corners(pts: PackedVector2Array) -> PackedVector2Array:
		for i in range(1, pts.size() - 1):
			var w := wall_near(pts[i], _soft)
			if w.is_empty() or float(w["d"]) < 0.01:
				continue
			var q: Vector2 = w["p"]
			var dir := (pts[i] - q) / float(w["d"])
			for t: float in [1.0, 0.5]:
				var p := q + dir * lerpf(float(w["d"]), _soft, t)
				var other := wall_near(p, _soft)
				if (other.is_empty() or float(other["d"]) >= float(w["d"])) and _clear(pts[i - 1], p) and _clear(p, pts[i + 1]):
					pts[i] = p
					break
		return pts
