class_name MapBuild
extends RefCounted
## Generators for editor tools that create several items at once. Pure: they return new
## dictionaries and never touch a document — the editor appends them (one undo step) and calls
## `view.add_item(kind, id)` for each.
##
##   MapBuild.building(points, opts)  -> [{kind, data}]  floor shape + visible wall path + vision wall
##   MapBuild.scatter(center, radius_cells, asset_ids, cell_px, opts) -> [Model.map_object()]
##   MapBuild.curve_wall(points, closed, smooth, preset) -> Model.wall() following a smooth curve

## Building tool. `points`: 2 opposite corners for kind "rect" / "ellipse", polygon corners for
## "polygon" (map px). opts:
##   kind ("rect"), rotation (degrees, rect / ellipse),
##   floor (Dictionary merged into Model.pattern_shape(): asset_id / builtin / tile_cells / tint …; false = no floor),
##   wall (Dictionary merged into Model.path(): asset_id / builtin / width …; false = no visible wall),
##   wall_preset ("solid"; "" = no vision wall), floor_layer ("ground"), wall_layer ("objects").
## All created items share a new `group` id. Returns [{kind: "shape" | "path" | "wall", data}].
static func building(points: PackedVector2Array, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var kind := str(opts.get("kind", "rect"))
	var group := Store.new_id()
	var shape := Model.pattern_shape("", kind)
	shape["points"] = Store.points_arr(points)
	shape["rotation"] = Store.f(opts.get("rotation", 0.0))
	shape["layer"] = str(opts.get("floor_layer", "ground"))
	shape["group"] = group
	var outline := MapItems.polygon("shape", shape)
	if outline.size() < 3:
		return out
	if opts.get("floor", {}) is Dictionary:
		shape.merge(opts.get("floor", {}), true)
		shape["kind"] = kind
		out.append({"kind": "shape", "data": shape})
	if opts.get("wall", {}) is Dictionary:
		var p := Model.path()
		p["builtin"] = "stone_wall"
		p["layer"] = str(opts.get("wall_layer", "objects"))
		p["closed"] = true
		p["smooth"] = 0.0
		p["z"] = 10
		p["group"] = group
		p.merge(opts.get("wall", {}), true)
		p["points"] = Store.points_arr(outline)
		out.append({"kind": "path", "data": p})
	var preset := str(opts.get("wall_preset", "solid"))
	if not preset.is_empty():
		var w := Model.wall(preset)
		w["points"] = Store.points_arr(outline)
		w["closed"] = true
		w["group"] = group
		out.append({"kind": "wall", "data": w})
	return out


## Scatter brush: random objects inside a circle. Returns Model.map_object() dictionaries.
## opts: count (default: density * area), density (objects per cell², default 0.6),
##       spacing (min. distance in cells, default 0.5), avoid (PackedVector2Array of positions that
##       are already taken, e.g. earlier dabs of the same stroke),
##       rotation_min / rotation_max (degrees, default 0 / 360), scale_min / scale_max (0.8 / 1.2),
##       flip (random horizontal flip, default true), tints (Array of "#rrggbb" picked at random),
##       layer ("objects"), z (0), gm_only (false), seed (int, default random).
static func scatter(center: Vector2, radius_cells: float, asset_ids: Array, cell_px: float, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if asset_ids.is_empty() or radius_cells <= 0.0:
		return out
	var rng := RandomNumberGenerator.new()
	if opts.has("seed"):
		rng.seed = int(opts["seed"])
	else:
		rng.randomize()
	var radius := radius_cells * cell_px
	var count := int(opts.get("count", maxi(1, int(round(Store.f(opts.get("density", 0.6), 0.6) * PI * radius_cells * radius_cells)))))
	var spacing := maxf(0.0, Store.f(opts.get("spacing", 0.5), 0.5)) * cell_px
	var taken := PackedVector2Array()
	if opts.get("avoid") is PackedVector2Array:
		taken = (opts["avoid"] as PackedVector2Array).duplicate()
	var rot_min := Store.f(opts.get("rotation_min", 0.0))
	var rot_max := Store.f(opts.get("rotation_max", 360.0), 360.0)
	var sc_min := maxf(0.05, Store.f(opts.get("scale_min", 0.8), 0.8))
	var sc_max := maxf(sc_min, Store.f(opts.get("scale_max", 1.2), 1.2))
	var tints: Array = opts.get("tints", []) if opts.get("tints") is Array else []
	var tries := count * 12
	while out.size() < count and tries > 0:
		tries -= 1
		var p := center + Vector2.from_angle(rng.randf() * TAU) * sqrt(rng.randf()) * radius
		var ok := true
		if spacing > 0.0:
			for q in taken:
				if q.distance_squared_to(p) < spacing * spacing:
					ok = false
					break
		if not ok:
			continue
		taken.append(p)
		var o := Model.map_object(str(asset_ids[rng.randi() % asset_ids.size()]))
		o["pos"] = [snappedf(p.x, 0.1), snappedf(p.y, 0.1)]
		o["rotation"] = snappedf(rng.randf_range(rot_min, rot_max), 0.1)
		o["scale"] = snappedf(rng.randf_range(sc_min, sc_max), 0.01)
		o["flip_h"] = bool(opts.get("flip", true)) and rng.randf() < 0.5
		if not tints.is_empty():
			o["tint"] = str(tints[rng.randi() % tints.size()])
		o["layer"] = str(opts.get("layer", "objects"))
		o["z"] = int(opts.get("z", 0))
		o["gm_only"] = bool(opts.get("gm_only", false))
		out.append(o)
	return out


## A Model.wall() whose points follow the smoothed curve through `points` (curved walls).
static func curve_wall(points: PackedVector2Array, closed: bool = false, smooth: float = 0.6, preset: String = "solid", max_seg: float = 40.0) -> Dictionary:
	var w := Model.wall(preset)
	var c := MapPathMesh.smooth(points, closed, smooth, max_seg)
	w["points"] = Store.points_arr(MapContour.simplify(c, 1.0, closed) if c.size() > 8 else c)
	w["closed"] = closed and c.size() > 2
	return w

# ================================================================ edits (wave 5)
# The functions below do not touch the document either: they return an EDIT
#   {remove: [{kind, id}], add: [{kind, data}], door: Dictionary (insert only), rooms: [group ids]}
# Replacements keep the id (same id in remove + add). apply_edit(doc, edit) performs it and returns
# the touched [{kind, id}] for view.update_item(kind, id) (which also removes erased items).
# Snapshot the affected arrays before applying for undo.

const CUT_TOL := 2.0          # px: max. distance of a door end from the wall line
const SNAP_EPS := 0.5


## Perform an edit on the document (replacements stay at the position of the old item).
## Returns [{kind, id}] of every item to refresh with view.update_item(kind, id).
static func apply_edit(doc: Dictionary, edit: Dictionary) -> Array[Dictionary]:
	var touched: Array[Dictionary] = []
	var slot := {}                                  # "kind|id" -> index of a removed item
	for r: Dictionary in edit.get("remove", []):
		var kind := str(r["kind"])
		var list := MapItems.list(doc, kind) if MapItems.is_kind(kind) else (doc.get(MapView.ALL_ARRAYS.get(kind, ""), []) as Array)
		for i in list.size():
			if list[i] is Dictionary and str(list[i].get("id", "")) == str(r["id"]):
				slot["%s|%s" % [kind, r["id"]]] = i
				list[i] = null
				break
		touched.append({"kind": kind, "id": str(r["id"])})
	for a: Dictionary in edit.get("add", []):
		var kind2 := str(a["kind"])
		var arr_name := str(MapView.ALL_ARRAYS.get(kind2, ""))
		if not (doc.get(arr_name) is Array):
			doc[arr_name] = []
		var list2: Array = doc[arr_name]
		var key := "%s|%s" % [kind2, a["data"]["id"]]
		if slot.has(key):
			list2[int(slot[key])] = a["data"]
			slot.erase(key)
		else:
			list2.append(a["data"])
		var t := {"kind": kind2, "id": str(a["data"]["id"])}
		if not touched.has(t):
			touched.append(t)
	for kind3: String in MapView.ALL_ARRAYS:
		var v: Variant = doc.get(MapView.ALL_ARRAYS[kind3])
		if v is Array:
			doc[MapView.ALL_ARRAYS[kind3]] = (v as Array).filter(func(x: Variant) -> bool: return x != null)
	return touched


## Cut a door into a wall between a and b (map px, usually MapGeo.snap_door() output).
## EVERY non-door wall with a segment on the same line overlapping a-b is cut (two rooms sharing an
## edge both have a wall there — cutting only one keeps the line of sight closed), and so is the
## wall art of those rooms (closed / open paths with smooth 0) and any blocking path (wall_preset).
## `wall_id` (may be "") must be among the cut walls if given. opts: preset ("door" | "secret"),
## door_state, tolerance (px, default 2). Returns an edit with `door` = the new door wall, or {}
## if nothing lies on that line (or a door is already there).
static func insert_door_into_wall(doc: Dictionary, wall_id: String, a: Vector2, b: Vector2, opts: Dictionary = {}) -> Dictionary:
	if a.distance_to(b) < 1.0:
		return {}
	var tol := Store.f(opts.get("tolerance", CUT_TOL), CUT_TOL)
	var walls: Array = doc.get("walls", []) if doc.get("walls") is Array else []
	for w in walls:
		if w is Dictionary and int(w.get("door", 0)) != Model.DOOR_NONE:
			var dp := Store.points(w.get("points", []))
			if dp.size() >= 2 and MapGeo.segments_overlap(a, b, dp[0], dp[dp.size() - 1], tol, a.distance_to(b) * 0.5):
				return {}
	var edit := {"remove": [], "add": [], "door": {}, "rooms": []}
	var group := ""
	var hit_given := wall_id.is_empty()
	var template: Dictionary = {}
	for w in walls:
		if not (w is Dictionary) or int(w.get("door", 0)) != Model.DOOR_NONE:
			continue
		var parts := _cut_wall(w, a, b, tol)
		if parts.is_empty():
			continue
		if str(w.get("id", "")) == wall_id:
			hit_given = true
			template = w
		if template.is_empty():
			template = w
		if group.is_empty():
			group = str(w.get("group", ""))
		_replace(edit, "wall", w, parts)
	if not hit_given or template.is_empty():
		return {}
	var paths: Array = doc.get("paths", []) if doc.get("paths") is Array else []
	for p in paths:
		if not (p is Dictionary) or Store.f(p.get("smooth", 0.0)) > 0.01:
			continue
		var pparts := _cut_polyline_dict(p, a, b, tol)
		if not pparts.is_empty():
			_replace(edit, "path", p, pparts)
	var door := Model.wall(str(opts.get("preset", "door")))
	door["points"] = [[a.x, a.y], [b.x, b.y]]
	door["group"] = group
	door["door_state"] = int(opts.get("door_state", Model.DOOR_CLOSED))
	(edit["add"] as Array).append({"kind": "wall", "data": door})
	edit["door"] = door
	return edit


static func _replace(edit: Dictionary, kind: String, old: Dictionary, parts: Array[Dictionary]) -> void:
	(edit["remove"] as Array).append({"kind": kind, "id": str(old.get("id", ""))})
	for p in parts:
		if (p.get("points", []) as Array).size() >= 2:
			(edit["add"] as Array).append({"kind": kind, "data": p})


# wall dict -> replacement dicts (first keeps the id) or [] if the wall does not run along a-b
static func _cut_wall(w: Dictionary, a: Vector2, b: Vector2, tol: float) -> Array[Dictionary]:
	return _cut_polyline_dict(w, a, b, tol)


static func _cut_polyline_dict(item: Dictionary, a: Vector2, b: Vector2, tol: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pts := Store.points(item.get("points", []))
	var closed := bool(item.get("closed", false)) and pts.size() > 2
	var pieces := cut_polyline(pts, closed, a, b, tol)
	if pieces.is_empty():
		return out
	for i in pieces.size():
		var d: Dictionary = item.duplicate(true)
		if i > 0:
			d["id"] = Store.new_id()
		# an empty piece = the whole polyline lay inside the gap (callers drop < 2 points)
		d["points"] = Store.points_arr(pieces[i]) if pieces[i].size() >= 2 else []
		d["closed"] = false
		out.append(d)
	return out


## Remove the stretch a-b from a polyline (closed polylines are opened at the gap). Returns the
## remaining pieces (>= 2 points each), or [] if no segment runs along a-b (within tol px); if the
## whole polyline lies inside the gap the result is ONE empty piece. A gap may span several
## collinear segments.
static func cut_polyline(pts: PackedVector2Array, closed: bool, a: Vector2, b: Vector2, tol: float = CUT_TOL) -> Array[PackedVector2Array]:
	var none: Array[PackedVector2Array] = []
	var n := pts.size()
	if n < 2:
		return none
	var seq := pts.duplicate()
	if closed:
		seq.append(pts[0])
	var pieces: Array[PackedVector2Array] = []
	var cur := PackedVector2Array([seq[0]])
	var cut_any := false
	for i in seq.size() - 1:
		var p := seq[i]
		var q := seq[i + 1]
		var seg_len := p.distance_to(q)
		var gap := false
		var t0 := 0.0
		var t1 := 0.0
		if seg_len > 0.001:
			var pa := MapGeo.project_on_segment(a, p, q)
			var pb := MapGeo.project_on_segment(b, p, q)
			if float(pa["dist"]) <= tol and float(pb["dist"]) <= tol:
				t0 = clampf(minf(float(pa["t"]), float(pb["t"])), 0.0, 1.0)
				t1 = clampf(maxf(float(pa["t"]), float(pb["t"])), 0.0, 1.0)
				gap = (t1 - t0) * seg_len > SNAP_EPS
		if not gap:
			cur.append(q)
			continue
		cut_any = true
		if t0 * seg_len > SNAP_EPS:
			cur.append(p.lerp(q, t0))
		if cur.size() >= 2:
			pieces.append(cur)
		cur = PackedVector2Array()
		if (1.0 - t1) * seg_len > SNAP_EPS:
			cur.append(p.lerp(q, t1))
			cur.append(q)
		else:
			cur.append(q)
	if not cut_any:
		return none
	if cur.size() >= 2:
		pieces.append(cur)
	if pieces.is_empty():
		pieces.append(PackedVector2Array())
		return pieces
	# closed: the last piece ends where the first one starts -> join them
	if closed and pieces.size() >= 2:
		var first := pieces[0]
		var last := pieces[pieces.size() - 1]
		if first[0].distance_to(pts[0]) < 0.01 and last[last.size() - 1].distance_to(pts[0]) < 0.01:
			var joined := last.duplicate()
			for k in range(1, first.size()):
				joined.append(first[k])
			pieces.remove_at(pieces.size() - 1)
			pieces[0] = joined
	return pieces

# ---------------------------------------------------------------- rooms

## Rooms of a document = items sharing a `group` with a floor shape (building() output):
## [{group, outline: PackedVector2Array (floor polygon), shape: Dictionary, paths: [ids],
##   walls: [ids of non-door walls], doors: [ids of door walls]}]
static func rooms(doc: Dictionary, cell_px: float = 100.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var by_group := {}
	for sh in (doc.get("shapes", []) as Array):
		if not (sh is Dictionary) or str(sh.get("group", "")).is_empty():
			continue
		var g := str(sh["group"])
		if by_group.has(g):
			continue
		var outline := MapItems.polygon("shape", sh, cell_px)
		if outline.size() < 3:
			continue
		var r := {"group": g, "outline": outline, "shape": sh, "paths": [], "walls": [], "doors": []}
		by_group[g] = r
		out.append(r)
	for p in (doc.get("paths", []) as Array):
		if p is Dictionary and by_group.has(str(p.get("group", ""))):
			(by_group[str(p["group"])]["paths"] as Array).append(str(p.get("id", "")))
	for w in (doc.get("walls", []) as Array):
		if w is Dictionary and by_group.has(str(w.get("group", ""))):
			var key := "doors" if int(w.get("door", 0)) != Model.DOOR_NONE else "walls"
			(by_group[str(w["group"])][key] as Array).append(str(w.get("id", "")))
	return out


## Group ids of the rooms whose floor overlaps or touches `polygon` (shared edges count).
static func rooms_touching(doc: Dictionary, polygon: PackedVector2Array, cell_px: float = 100.0) -> Array[String]:
	var out: Array[String] = []
	for r in rooms(doc, cell_px):
		if _outer_count(Geometry2D.merge_polygons(polygon, r["outline"])) == 1:
			out.append(str(r["group"]))
	return out


## Room tool: a new room from `points` (building() arguments + opts) that is
## merged with every room it overlaps or touches (opts.merge = false: never). Returns an edit
## (rooms = group ids of the resulting rooms).
static func add_room(doc: Dictionary, points: PackedVector2Array, cell_px: float = 100.0, opts: Dictionary = {}) -> Dictionary:
	var items := building(points, opts)
	if items.is_empty():
		return {}
	var shape: Dictionary = {}
	for e in items:
		if e["kind"] == "shape":
			shape = e["data"]
	var poly := MapItems.polygon("shape", shape, cell_px) if not shape.is_empty() else PackedVector2Array()
	var touching: Array[String] = []
	if bool(opts.get("merge", true)) and poly.size() >= 3:
		touching = rooms_touching(doc, poly, cell_px)
	if touching.is_empty() or shape.is_empty():
		var edit := {"remove": [], "add": [], "rooms": []}
		for e in items:
			(edit["add"] as Array).append(e)
			if e["kind"] == "shape":
				(edit["rooms"] as Array).append(str(e["data"].get("group", "")))
		return edit
	return merge_rooms(doc, touching, cell_px, {"polygon": poly, "template": items})


## Merge rooms (group ids) into one outline per connected piece: floors are united
## (Geometry2D.merge_polygons), interior walls and wall art disappear, doors that still lie on the
## new outline are cut into the new wall (same id and state), interior doors are removed.
## opts: polygon (extra outline to add, e.g. a room being drawn), template ([{kind, data}] from
## building(): style of floor / wall art / wall; default: the first room's items).
static func merge_rooms(doc: Dictionary, groups: Array, cell_px: float = 100.0, opts: Dictionary = {}) -> Dictionary:
	var all := rooms(doc, cell_px)
	var sel: Array[Dictionary] = []
	var polys: Array[PackedVector2Array] = []
	for r in all:
		if groups.has(r["group"]):
			sel.append(r)
			polys.append(r["outline"])
	if opts.get("polygon") is PackedVector2Array and (opts["polygon"] as PackedVector2Array).size() >= 3:
		polys.append(opts["polygon"])
	if polys.is_empty():
		return {}
	var merged := union_all(polys)
	return _rebuild_rooms(doc, sel, merged, opts)


## Cut `polygon` out of a room (group id): the floor is clipped (Geometry2D.clip_polygons), walls
## and wall art follow the new outline(s), doors still on the outline are kept. Several pieces
## become several rooms; nothing left removes the room. Returns an edit.
static func subtract(doc: Dictionary, group: String, polygon: PackedVector2Array, cell_px: float = 100.0, opts: Dictionary = {}) -> Dictionary:
	var sel: Array[Dictionary] = []
	var pieces: Array[PackedVector2Array] = []
	for r in rooms(doc, cell_px):
		if r["group"] == group:
			sel.append(r)
			for q in Geometry2D.clip_polygons(r["outline"], polygon):
				var pq: PackedVector2Array = q
				if pq.size() >= 3 and not Geometry2D.is_polygon_clockwise(pq):
					pieces.append(clean_polygon(pq))
	if sel.is_empty():
		return {}
	return _rebuild_rooms(doc, sel, pieces, opts)


## Union of polygons -> outer polygons only (holes dropped), collinear vertices removed.
static func union_all(polys: Array[PackedVector2Array]) -> Array[PackedVector2Array]:
	var acc: Array[PackedVector2Array] = []
	for p in polys:
		var cur := p
		var keep: Array[PackedVector2Array] = []
		for q in acc:
			var m := Geometry2D.merge_polygons(cur, q)
			if _outer_count(m) == 1:
				for x in m:
					if not Geometry2D.is_polygon_clockwise(x):
						cur = x
			else:
				keep.append(q)
		keep.append(cur)
		acc = keep
	var out: Array[PackedVector2Array] = []
	for p2 in acc:
		out.append(clean_polygon(p2))
	return out


## Drop duplicate and collinear vertices (union results keep the old corners on straight edges).
static func clean_polygon(poly: PackedVector2Array, eps: float = 0.01) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for p in poly:
		if pts.is_empty() or pts[pts.size() - 1].distance_to(p) > eps:
			pts.append(p)
	if pts.size() > 1 and pts[0].distance_to(pts[pts.size() - 1]) <= eps:
		pts.remove_at(pts.size() - 1)
	var changed := true
	while changed and pts.size() > 3:
		changed = false
		for i in pts.size():
			var a := pts[(i - 1 + pts.size()) % pts.size()]
			var b := pts[i]
			var c := pts[(i + 1) % pts.size()]
			if absf((b - a).cross(c - b)) <= eps * maxf(1.0, a.distance_to(c)):
				pts.remove_at(i)
				changed = true
				break
	return pts


static func _outer_count(polys: Array) -> int:
	var n := 0
	for p in polys:
		if not Geometry2D.is_polygon_clockwise(p):
			n += 1
	return n


# Replace the rooms `sel` by rooms with the outlines `outlines` (style from opts.template or the
# first selected room).
static func _rebuild_rooms(doc: Dictionary, sel: Array[Dictionary], outlines: Array[PackedVector2Array], opts: Dictionary) -> Dictionary:
	var edit := {"remove": [], "add": [], "rooms": []}
	var t_shape: Dictionary = {}
	var t_path: Dictionary = {}
	var t_wall: Dictionary = {}
	var tmpl: Variant = opts.get("template", [])
	if tmpl is Array:
		for e in tmpl:
			if e is Dictionary and e.get("data") is Dictionary:
				match str(e.get("kind", "")):
					"shape":
						t_shape = e["data"]
					"path":
						t_path = e["data"]
					"wall":
						t_wall = e["data"]
	var doors: Array[Dictionary] = []
	var walls_by_id := {}
	for w in (doc.get("walls", []) as Array):
		if w is Dictionary:
			walls_by_id[str(w.get("id", ""))] = w
	var paths_by_id := {}
	for p in (doc.get("paths", []) as Array):
		if p is Dictionary:
			paths_by_id[str(p.get("id", ""))] = p
	for r in sel:
		if t_shape.is_empty():
			t_shape = r["shape"]
		(edit["remove"] as Array).append({"kind": "shape", "id": str(r["shape"].get("id", ""))})
		for pid: String in r["paths"]:
			if t_path.is_empty() and paths_by_id.has(pid):
				t_path = paths_by_id[pid]
			(edit["remove"] as Array).append({"kind": "path", "id": pid})
		for wid: String in r["walls"]:
			if t_wall.is_empty() and walls_by_id.has(wid):
				t_wall = walls_by_id[wid]
			(edit["remove"] as Array).append({"kind": "wall", "id": wid})
		for did: String in r["doors"]:
			(edit["remove"] as Array).append({"kind": "wall", "id": did})
			if walls_by_id.has(did):
				doors.append(walls_by_id[did])
	for outline in outlines:
		if outline.size() < 3:
			continue
		var group := Store.new_id()
		(edit["rooms"] as Array).append(group)
		var sh: Dictionary = t_shape.duplicate(true)
		sh["id"] = Store.new_id()
		sh["kind"] = "polygon"
		sh["rotation"] = 0.0
		sh["smooth"] = 0.0
		sh["points"] = Store.points_arr(outline)
		sh["group"] = group
		(edit["add"] as Array).append({"kind": "shape", "data": sh})
		var new_walls: Array[Dictionary] = []
		var new_paths: Array[Dictionary] = []
		if not t_path.is_empty():
			var p2: Dictionary = t_path.duplicate(true)
			p2["id"] = Store.new_id()
			p2["closed"] = true
			p2["smooth"] = 0.0
			p2["points"] = Store.points_arr(outline)
			p2["group"] = group
			new_paths.append(p2)
		if not t_wall.is_empty():
			var w2: Dictionary = t_wall.duplicate(true)
			w2["id"] = Store.new_id()
			w2["closed"] = true
			w2["points"] = Store.points_arr(outline)
			w2["group"] = group
			new_walls.append(w2)
		# doors still on this outline are cut into the new wall + wall art
		var closed_line := outline.duplicate()
		closed_line.append(outline[0])
		for d in doors:
			var dp := Store.points(d.get("points", []))
			if dp.size() < 2:
				continue
			var da := dp[0]
			var db := dp[dp.size() - 1]
			if MapGeo.dist_to_polyline(da, closed_line) > CUT_TOL or MapGeo.dist_to_polyline(db, closed_line) > CUT_TOL or MapGeo.dist_to_polyline((da + db) * 0.5, closed_line) > CUT_TOL:
				continue
			new_walls = _cut_list(new_walls, da, db)
			new_paths = _cut_list(new_paths, da, db)
			var keep: Dictionary = d.duplicate(true)
			keep["group"] = group
			(edit["add"] as Array).append({"kind": "wall", "data": keep})
		for w3 in new_walls:
			(edit["add"] as Array).append({"kind": "wall", "data": w3})
		for p3 in new_paths:
			(edit["add"] as Array).append({"kind": "path", "data": p3})
	return edit


static func _cut_list(items: Array[Dictionary], a: Vector2, b: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in items:
		var parts := _cut_polyline_dict(it, a, b, CUT_TOL)
		if parts.is_empty():
			out.append(it)
		else:
			for p in parts:
				if (p["points"] as Array).size() >= 2:
					out.append(p)
	return out
