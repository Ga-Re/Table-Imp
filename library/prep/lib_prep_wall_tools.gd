class_name LibPrepWallTools
extends RefCounted
## Geometry behind the wall step of "Prepare map" (LibPrepWalls): find, snap, cut, close, move. Pure and static.
##
## ITEMS   one list for everything the step edits: the record's walls (as they are) plus its open passages as two-point
##         items with preset "passage" (items() / walls_of() / passages_of()). Points are ORIGINAL picture px on a lattice
##         of 0.01 px, as MapPrep stores them. Functions return a NEW list; changed items are copies, all others stay the
##         same dictionaries with the same numbers, so nothing drifts however often the picture is opened and saved.
## SHAPES  the same items in MAP px of the window ([{id, pts, closed, opening}], shapes()): what the mouse works on.
## OPENING a door, secret door, window or open passage: an item between the ends of the walls beside it.

const PASSAGE := "passage"
const WALL_TYPES: Array[String] = ["solid", "terrain", "invisible", "ethereal"]
const OPENING_TYPES: Array[String] = ["door", "secret", "window", PASSAGE]
## Original px: points closer than this are one joint.
const JOINT := 0.03
## Smallest opening a drag can make, in cells.
const MIN_OPENING := 0.1

# ================================================================ items

static func items(walls: Array, passages: Array) -> Array:
	var out := walls.duplicate()
	for p: Dictionary in passages:
		out.append({"id": str(p["id"]), "points": [p["a"], p["b"]], "closed": false, "preset": PASSAGE, "door_state": 0, "auto": false})
	return out


static func walls_of(list: Array) -> Array:
	return list.filter(func(w: Dictionary) -> bool: return str(w["preset"]) != PASSAGE)


static func passages_of(list: Array) -> Array:
	var out: Array = []
	for w: Dictionary in list:
		if str(w["preset"]) == PASSAGE:
			out.append({"id": str(w["id"]), "a": w["points"][0], "b": w["points"][-1]})
	return out


static func is_opening(w: Dictionary) -> bool:
	return OPENING_TYPES.has(str(w["preset"]))


static func index_of(list: Array, id: String) -> int:
	for i in list.size():
		if str((list[i] as Dictionary)["id"]) == id:
			return i
	return -1


static func find(list: Array, id: String) -> Dictionary:
	var i := index_of(list, id)
	return list[i] if i >= 0 else {}


## The list with item `id` replaced by `by` (possibly none) at the same place.
static func replaced(list: Array, id: String, by: Array) -> Array:
	var i := index_of(list, id)
	if i < 0:
		return list
	return list.slice(0, i) + by + list.slice(i + 1)


static func make(points: PackedVector2Array, preset: String, closed: bool = false, state: int = 0) -> Dictionary:
	return {"id": Store.new_id(), "points": to_arr(points), "closed": closed and points.size() > 2, "preset": preset, "door_state": state, "auto": false}


## The border lines of two walls that become one.
static func merged_from(a: Dictionary, b: Dictionary) -> Array:
	var out := from_of(a).duplicate()
	for line: Array in from_of(b):
		if not out.has(line):
			out.append(line)
	return out


static func snapped_point(p: Vector2) -> Vector2:
	var a := to_pair(p)
	return Vector2(a[0], a[1])


static func to_pair(p: Vector2) -> Array:
	return [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]


static func to_arr(points: PackedVector2Array) -> Array:
	var out: Array = []
	for p in points:
		out.append(to_pair(p))
	return out


## The border lines a wall was generated from ([] = drawn by hand): those it keeps, or its own points while untouched.
static func from_of(w: Dictionary) -> Array:
	if w.get("from") is Array:
		return w["from"]
	if not bool(w.get("auto", false)):
		return []
	var line: Array = (w["points"] as Array).duplicate()
	if bool(w.get("closed", false)) and line.size() > 2:
		line.append(line[0])
	return [line]


## The generated wall `w` became the user's own: `out` (it, or a piece of it) remembers the border it came from.
static func made_own(out: Dictionary, from: Array) -> void:
	out["auto"] = false
	if from.is_empty():
		out.erase("from")
	else:
		out["from"] = from


## Copy with other points. An untouched generated wall stays "auto" only when keep_auto.
static func with_points(w: Dictionary, points: Array, keep_auto: bool) -> Dictionary:
	var out := w.duplicate()
	out["points"] = points
	if points.size() < 3:
		out["closed"] = false
	if not keep_auto:
		made_own(out, from_of(w))
	return out

# ================================================================ map px: find and snap

static func shapes(list: Array, pose: Transform2D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w: Dictionary in list:
		var pts: PackedVector2Array = pose * Store.points(w["points"])
		out.append({"id": str(w["id"]), "pts": pts, "closed": bool(w.get("closed", false)) and pts.size() > 2, "opening": is_opening(w)})
	return out


## What lies under the mouse: {id, vertex (-1 = on the line), seg, point (map px), dist} or {}. Points of `first` (the
## selected item) win, then points, then lines; an opening wins over the walls beside it.
static func hit(list: Array[Dictionary], pos: Vector2, tol: float, first: String = "") -> Dictionary:
	var best := {}
	var rank := INF
	for s in list:
		var pts: PackedVector2Array = s["pts"]
		if pts.size() < 2:
			continue
		var bonus := (tol * 0.35 if bool(s["opening"]) else 0.0) + (tol * 4.0 if s["id"] == first else 0.0)
		var v := EdOps.nearest_vertex(pts, pos)
		if float(v["dist"]) <= tol:
			# a short piece must stay clickable on its line
			var r := float(v["dist"]) - bonus - tol * 2.0
			if r < rank:
				rank = r
				best = {"id": s["id"], "vertex": int(v["index"]), "seg": -1, "point": pts[int(v["index"])], "dist": float(v["dist"])}
			continue
		var n := EdOps.nearest_segment(pts, bool(s["closed"]), pos)
		if float(n["dist"]) <= tol:
			var r := float(n["dist"]) - (bonus if bool(s["opening"]) else 0.0)
			if r < rank:
				rank = r
				best = {"id": s["id"], "vertex": -1, "seg": int(n["index"]), "point": n["point"], "dist": float(n["dist"])}
	return best


## Snap a point: wall ends and corners first, then wall lines, then the grid (grid {} = off).
## skip: {id: [vertex …]} = points that move themselves. Returns {pos, on: "point" | "line" | "grid" | ""}.
static func snap(list: Array[Dictionary], pos: Vector2, radius: float, grid: Dictionary = {}, skip: Dictionary = {}) -> Dictionary:
	var best := radius
	var out := {"pos": pos, "on": ""}
	for s in list:
		var pts: PackedVector2Array = s["pts"]
		var mine: Array = skip.get(s["id"], [])
		for i in pts.size():
			var d := pts[i].distance_to(pos)
			if d <= best and not mine.has(i):
				best = d
				out = {"pos": pts[i], "on": "point"}
	if str(out["on"]) == "point":
		return out
	best = radius * 0.7
	for s in list:
		var pts: PackedVector2Array = s["pts"]
		var mine: Array = skip.get(s["id"], [])
		for i in EdOps.seg_count(pts.size(), bool(s["closed"])):
			var j := (i + 1) % pts.size()
			if mine.has(i) or mine.has(j):
				continue
			var q := Geometry2D.get_closest_point_to_segment(pos, pts[i], pts[j])
			if q.distance_to(pos) <= best:
				best = q.distance_to(pos)
				out = {"pos": q, "on": "line"}
	if str(out["on"]) == "line":
		return out
	if not grid.is_empty():
		return {"pos": MapGeo.snap_point(pos, grid, "half"), "on": "grid"}
	return out


## Level or upright to `from` when nearly so (within `reach`).
static func straighten(from: Vector2, pos: Vector2, reach: float) -> Vector2:
	var d := (pos - from).abs()
	if d.y <= reach and d.x > d.y * 4.0:
		return Vector2(pos.x, from.y)
	if d.x <= reach and d.y > d.x * 4.0:
		return Vector2(from.x, pos.y)
	return pos

# ================================================================ openings

## Where an opening goes on a wall (map px): a == b (click) = `width` cells around it, else the drag a-b. On a straight
## stretch as in the map editor (EdDoors, optionally on the grid); on a curved wall, whose pieces are shorter than the
## opening, straight across the bend. {a, b, cells, snapped, bent} or {}.
static func opening_on(shape: Dictionary, a: Vector2, b: Vector2, grid: Dictionary, width: float, on_grid: bool) -> Dictionary:
	var pts: PackedVector2Array = shape["pts"]
	var closed := bool(shape["closed"])
	var cell := MapGeo.grid_px(grid)
	var n := EdOps.nearest_segment(pts, closed, a)
	var i := int(n["index"])
	if i < 0:
		return {}
	var click := a.distance_to(b) < 2.0
	var seg_len := pts[i].distance_to(pts[(i + 1) % pts.size()])
	if (click and seg_len < width * cell - 0.5) or (not click and int(EdOps.nearest_segment(pts, closed, b)["index"]) != i):
		var bent := _bent(pts, closed, a, b, width * cell if click else 0.0)
		if not bent.is_empty():
			bent["cells"] = (bent["a"] as Vector2).distance_to(bent["b"]) / cell
			return bent
	var o := EdDoors.opening_on_wall(pts, closed, a, b, grid, {"width": width, "step": 0.5, "snap": on_grid, "cell_px": cell})
	if not o.is_empty():
		o["bent"] = false
	return o


static func _bent(pts: PackedVector2Array, closed: bool, a: Vector2, b: Vector2, width: float) -> Dictionary:
	var seq := pts.duplicate()
	if closed:
		seq.append(pts[0])
	var at := PackedFloat32Array([0.0])
	for i in range(1, seq.size()):
		at.append(at[i - 1] + seq[i - 1].distance_to(seq[i]))
	var total := at[at.size() - 1]
	var from := _along(seq, at, a)
	var to := _along(seq, at, b)
	if width > 0.0:
		if total < width * (2.0 if closed else 1.0):
			return {}
		from -= width * 0.5
		to = from + width
		if not closed:
			from = clampf(from, 0.0, total - width)
			to = from + width
	else:
		if from > to:
			var t := from
			from = to
			to = t
		if closed and to - from > total * 0.5:
			var t := from
			from = to - total
			to = t
	var p := _place(seq, at, from, closed)
	var q := _place(seq, at, to, closed)
	var chord := p.distance_to(q)
	if chord < 1.0:
		return {}
	# only a gentle bend: around a real corner the opening stays on its own piece
	for i in at.size():
		for turn: float in [-total, 0.0, total] if closed else [0.0]:
			var d := at[i] + turn
			if d > from and d < to and Geometry2D.get_closest_point_to_segment(seq[i], p, q).distance_to(seq[i]) > chord * 0.22:
				return {}
	return {"a": p, "b": q, "cells": 0.0, "snapped": false, "bent": true}


static func _along(seq: PackedVector2Array, at: PackedFloat32Array, p: Vector2) -> float:
	var n := EdOps.nearest_segment(seq, false, p)
	var i := maxi(0, int(n["index"]))
	return at[i] + seq[i].distance_to(n["point"])


static func _place(seq: PackedVector2Array, at: PackedFloat32Array, d: float, closed: bool) -> Vector2:
	var total := at[at.size() - 1]
	d = fposmod(d, total) if closed else clampf(d, 0.0, total)
	var i := clampi(at.bsearch(d, false) - 1, 0, seq.size() - 2)
	var l := at[i + 1] - at[i]
	return seq[i].lerp(seq[i + 1], (d - at[i]) / l if l > 0.0001 else 0.0)


## Would a-b (original px) lie on or across an opening that is there already?
static func taken(list: Array, a: Vector2, b: Vector2, tol: float) -> bool:
	for w: Dictionary in list:
		if not is_opening(w):
			continue
		var p := Store.points(w["points"])
		var c := p[0]
		var d := p[p.size() - 1]
		if MapGeo.segments_overlap(a, b, c, d, tol * 2.0, maxf(1.0, tol)) or MapGeo.segments_overlap(c, d, a, b, tol * 2.0, maxf(1.0, tol)):
			return true
		var x: Variant = Geometry2D.segment_intersects_segment(a, b, c, d)
		if x != null:
			var at: Vector2 = x
			if minf(minf(at.distance_to(a), at.distance_to(b)), minf(at.distance_to(c), at.distance_to(d))) > tol:
				return true
	return false


## Cut an opening into wall `wall_id` and into every other wall on that line (two rooms may share an edge). a, b original
## px. The opening lies exactly between the cut ends. Openings are never cut.
## {items, id} or {error: "taken" (there is one already) | "none" (does not fit)}.
static func insert_opening(list: Array, wall_id: String, a: Vector2, b: Vector2, bent: bool, preset: String, state: int, tol: float) -> Dictionary:
	var w := find(list, wall_id)
	if w.is_empty() or is_opening(w):
		return {"error": "none"}
	# an end beside a corner of the wall goes into the corner: no sliver of wall, no gap
	for p in Store.points(w["points"]):
		a = p if p.distance_to(a) < 0.75 else a
		b = p if p.distance_to(b) < 0.75 else b
	a = snapped_point(a)
	b = snapped_point(b)
	if a.distance_to(b) < 1.0:
		return {"error": "none"}
	if taken(list, a, b, tol):
		return {"error": "taken"}
	var door := make(PackedVector2Array([a, b]), preset, false, state)
	var out: Array = []
	var cut := false
	for o: Dictionary in list:
		var parts: Variant = null
		if not is_opening(o):
			parts = _cut(o, a, b, bent, tol)
		if parts == null:
			out.append(o)
		else:
			out.append_array(parts)
		if str(o["id"]) == wall_id and parts != null:
			cut = true
			out.append(door)
	return {"items": out, "id": str(door["id"])} if cut else {"error": "none"}


# The pieces of a wall without the stretch a-b (the first keeps the id), null = the wall does not run there
static func _cut(w: Dictionary, a: Vector2, b: Vector2, bent: bool, tol: float) -> Variant:
	var pts := Store.points(w["points"])
	var closed := bool(w.get("closed", false)) and pts.size() > 2
	var lines: Array[PackedVector2Array] = []
	if bent:
		var parts := ZoneOps.cut_gap(pts, closed, a, b, tol)
		if parts.size() == 1 and bool(parts[0]["closed"]) == closed and (parts[0]["pts"] as PackedVector2Array) == pts:
			return null
		for p in parts:
			lines.append(p["pts"])
	else:
		lines = MapBuild.cut_polyline(pts, closed, a, b, tol)
		if lines.is_empty():
			return null
	var out: Array = []
	for l in lines:
		if l.size() < 2:
			continue
		for e: int in [0, l.size() - 1]:     # cut ends meet the opening exactly
			if not pts.has(l[e]):
				l[e] = a if l[e].distance_to(a) <= l[e].distance_to(b) else b
		var arr := to_arr(EdOps.dedupe(l))
		if arr.size() < 2:
			continue
		var d := with_points(w, arr, true)
		d["closed"] = false
		if not out.is_empty():
			d["id"] = Store.new_id()
		out.append(d)
	return out


## A wall just drawn, without the stretches where openings are already: it must not block them.
static func cut_by_openings(w: Dictionary, list: Array, tol: float) -> Array:
	var parts: Array = [w]
	for o: Dictionary in list:
		if not is_opening(o):
			continue
		var p := Store.points(o["points"])
		var next: Array = []
		for part: Dictionary in parts:
			var cut: Variant = _cut(part, p[0], p[p.size() - 1], false, tol)
			if cut == null:
				next.append(part)
			else:
				next.append_array(cut)
		parts = next
	return parts


# The wall that goes on from end `p` of an opening; out = the direction away from the opening.
# {id, last (p is its last point), fit (1 = straight on)} or {}
static func _neighbour(list: Array, own: String, p: Vector2, out: Vector2) -> Dictionary:
	var best := {}
	for w: Dictionary in list:
		if str(w["id"]) == own or is_opening(w) or bool(w.get("closed", false)):
			continue
		var pts := Store.points(w["points"])
		for last: bool in [false, true]:
			var e := pts[pts.size() - 1] if last else pts[0]
			if e.distance_to(p) > JOINT:
				continue
			var fit := (pts[pts.size() - 2] - e if last else pts[1] - e).normalized().dot(out)
			if best.is_empty() or fit > float(best["fit"]):
				best = {"id": str(w["id"]), "last": last, "fit": fit}
	return best


## Take an opening away: the wall it was cut into is whole again. An opening that stands free just goes.
static func close_opening(list: Array, id: String) -> Array:
	var o := find(list, id)
	if o.is_empty():
		return list
	var p := Store.points(o["points"])
	var a := p[0]
	var b := p[p.size() - 1]
	var dir := (b - a).normalized()
	var l := _neighbour(list, id, a, -dir)
	var r := _neighbour(list, id, b, dir)
	var gone := replaced(list, id, [])
	var ring: bool = not l.is_empty() and not r.is_empty() and l["id"] == r["id"]
	if not ring and maxf(float(l.get("fit", -1.0)), float(r.get("fit", -1.0))) < 0.5:
		return gone
	if l.is_empty() or r.is_empty():
		var only := r if l.is_empty() else l
		var w := find(list, str(only["id"]))
		var pts := Store.points(w["points"])
		if bool(only["last"]):
			pts.append(a if l.is_empty() else b)
		else:
			pts.insert(0, a if l.is_empty() else b)
		return replaced(gone, str(w["id"]), [with_points(w, to_arr(_without_flat(pts, false, [a, b])), true)])
	var wl := find(list, str(l["id"]))
	if ring:
		var pts := Store.points(wl["points"])
		var whole := with_points(wl, wl["points"], true)
		if pts.size() > 2:
			whole["points"] = to_arr(_without_flat(pts, true, [a, b]))
			whole["closed"] = (whole["points"] as Array).size() > 2
		return replaced(gone, str(wl["id"]), [whole])
	var wr := find(list, str(r["id"]))
	var pl := Store.points(wl["points"])
	if not bool(l["last"]):
		pl.reverse()
	if str(wl["preset"]) != str(wr["preset"]):
		pl.append(b)
		return replaced(gone, str(wl["id"]), [with_points(wl, to_arr(_without_flat(pl, false, [a, b])), true)])
	var pr := Store.points(wr["points"])
	if bool(r["last"]):
		pr.reverse()
	pl.append_array(pr)
	var both_auto := bool(wl.get("auto", false)) and bool(wr.get("auto", false))
	var one := with_points(wl, to_arr(_without_flat(pl, false, [a, b])), both_auto)
	if not both_auto:
		made_own(one, merged_from(wl, wr))
	return replaced(replaced(gone, str(wr["id"]), []), str(wl["id"]), [one])


# without those of the points `at` that lie on a straight line between their neighbours
static func _without_flat(pts: PackedVector2Array, closed: bool, at: Array) -> PackedVector2Array:
	var out := EdOps.dedupe(pts, closed)
	for p: Vector2 in at:
		var n := out.size()
		var i := out.find(p)
		if i < 0 or n < 3 or (not closed and (i == 0 or i == n - 1)):
			continue
		if Geometry2D.get_closest_point_to_segment(p, out[(i + n - 1) % n], out[(i + 1) % n]).distance_to(p) <= JOINT:
			out.remove_at(i)
	return out

# ================================================================ points

## Every point lying exactly where point `vertex` of item `id` lies: they move together. [{id, vertex}]
static func joined(list: Array, id: String, vertex: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var w := find(list, id)
	if w.is_empty() or vertex < 0 or vertex >= (w["points"] as Array).size():
		return out
	var at := Store.v2(w["points"][vertex])
	for o: Dictionary in list:
		var pts: Array = o["points"]
		for i in pts.size():
			if absf(float(pts[i][0]) - at.x) <= JOINT and absf(float(pts[i][1]) - at.y) <= JOINT:
				out.append({"id": str(o["id"]), "vertex": i})
	return out


static func moved(list: Array, refs: Array[Dictionary], to: Vector2, keep_auto: bool = false) -> Array:
	var out := list.duplicate()
	for r in refs:
		var i := index_of(out, str(r["id"]))
		var pts: Array = (out[i]["points"] as Array).duplicate()
		pts[int(r["vertex"])] = to_pair(to)
		out[i] = with_points(out[i], pts, keep_auto)
	return out


static func with_point(list: Array, id: String, seg: int, p: Vector2) -> Array:
	var w := find(list, id)
	var pts: Array = (w["points"] as Array).duplicate()
	pts.insert(seg + 1, to_pair(p))
	return replaced(list, id, [with_points(w, pts, false)])


static func without_point(list: Array, id: String, vertex: int) -> Array:
	var w := find(list, id)
	var pts: Array = (w["points"] as Array).duplicate()
	pts.remove_at(vertex)
	return replaced(list, id, [with_points(w, pts, false)] if pts.size() > 1 else [])


## After a drag: points dropped onto their neighbour become one, an end dropped onto the own start closes the wall.
## [] = an opening would have vanished (the drag does not count).
static func tidied(list: Array, ids: Array) -> Array:
	for id: String in ids:
		var w := find(list, id)
		if w.is_empty():
			continue
		var pts := Store.points(w["points"])
		if is_opening(w):
			if pts[0].distance_to(pts[pts.size() - 1]) < 2.0:
				return []
			continue
		var closed := bool(w.get("closed", false))
		var p := EdOps.dedupe(pts, closed)
		if not closed and p.size() > 3 and p[0].distance_to(p[p.size() - 1]) <= JOINT:
			p.remove_at(p.size() - 1)
			closed = true
		if p.size() == pts.size():
			continue
		var by: Array = []
		if p.size() > 1:
			var n := with_points(w, to_arr(p), false)
			n["closed"] = closed and p.size() > 2
			by.append(n)
		list = replaced(list, id, by)
	return list


## Can an opening slide along its wall? {dir, len, back, on}: original px its first / last point may move outwards
## (-1 = no wall goes straight on there).
static func rail(list: Array, id: String) -> Dictionary:
	var w := find(list, id)
	if w.is_empty() or not is_opening(w):
		return {}
	var p := Store.points(w["points"])
	var a := p[0]
	var b := p[p.size() - 1]
	var dir := (b - a).normalized()
	return {"a": a, "b": b, "dir": dir, "len": a.distance_to(b), "back": _room(list, id, a, -dir), "on": _room(list, id, b, dir)}


static func _room(list: Array, own: String, p: Vector2, out: Vector2) -> float:
	var room := -1.0
	for r in _straight_on(list, own, p, out):
		var pts := Store.points(find(list, str(r["id"]))["points"])
		var v := int(r["vertex"])
		var l := pts[v].distance_to(pts[1 if v == 0 else v - 1])
		room = l if room < 0.0 else minf(room, l)
	return room


# ends at p of walls that go straight on
static func _straight_on(list: Array, own: String, p: Vector2, out: Vector2) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	for w: Dictionary in list:
		if str(w["id"]) == own or is_opening(w) or bool(w.get("closed", false)):
			continue
		var pts := Store.points(w["points"])
		for v: int in [0, pts.size() - 1]:
			if pts[v].distance_to(p) <= JOINT and (pts[1 if v == 0 else v - 1] - pts[v]).normalized().dot(out) > 0.999:
				res.append({"id": str(w["id"]), "vertex": v})
	return res


## Slide an opening (which 2) or one of its ends (0, 1) along its wall by `by` original px; the walls beside it follow.
## Stops before the next corner and before the opening gets smaller than `least`.
static func slid(list: Array, id: String, which: int, by: float, least: float) -> Array:
	var r := rail(list, id)
	var dir: Vector2 = r["dir"]
	var out := list
	if which == 2:
		by = clampf(by, -maxf(0.0, float(r["back"]) - 1.0), maxf(0.0, float(r["on"]) - 1.0))
	elif which == 0:
		by = clampf(by, -maxf(0.0, float(r["back"]) - 1.0), maxf(0.0, float(r["len"]) - least))
	else:
		by = clampf(by, -maxf(0.0, float(r["len"]) - least), maxf(0.0, float(r["on"]) - 1.0))
	for e: int in [0, 1]:
		if which != 2 and which != e:
			continue
		var p: Vector2 = r["a"] if e == 0 else r["b"]
		var refs := _straight_on(list, id, p, -dir if e == 0 else dir)
		refs.append({"id": id, "vertex": e})
		out = moved(out, refs, p + dir * by, true)
	return out
