class_name EdRooms
extends RefCounted
## Rooms of the Room tool (R) merge (wave 5). Pure functions over the map
## document, covered by tests/editor_w5_test.gd; the results are MapBuild edits
## ({remove, add, rooms}) that MapEditorView.apply_edit() performs as ONE undo step.
##
## A "wall room" is a closed wall loop drawn by the room tool: its wall (later split by doors),
## its doors and its fog region share a `group`. Older ungrouped closed walls count as rooms too.
## Groups that own a floor shape are buildings (MapBuild.rooms(), building tool) and are left alone.
##
##   EdRooms.rooms(doc)                                  -> [{group, outline, walls, doors, regions, preset}]
##   EdRooms.touching(rooms, polygon)                    -> the rooms the polygon overlaps or touches
##   EdRooms.preview(rooms, polygon, subtract)           -> outlines after merging / carving (live preview)
##   EdRooms.add_edit(doc, polygon, preset, opts)        -> edit: new room merged with every touching room
##   EdRooms.subtract_edit(doc, polygon, opts)           -> edit: polygon carved out of every overlapped room

const TOL := 2.0


## Wall rooms of a document. outline = region polygon of the group, else the closed wall, else the
## loop chained from the group's wall pieces and doors.
static func rooms(doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var floors := {}
	for sh in (doc.get("shapes", []) as Array):
		if sh is Dictionary and not str(sh.get("group", "")).is_empty():
			floors[str(sh["group"])] = true
	var groups := {}
	var order: Array[String] = []
	for w in (doc.get("walls", []) as Array):
		if not (w is Dictionary):
			continue
		var g := str(w.get("group", ""))
		var id := str(w.get("id", ""))
		var is_door := int(w.get("door", 0)) != Model.DOOR_NONE
		if g.is_empty():
			# legacy room: an ungrouped closed loop
			var p := EdOps.pts(w)
			if not is_door and bool(w.get("closed", false)) and p.size() >= 3 and absf(MapGeo.polygon_area(p)) > 4.0:
				out.append({"group": "", "outline": p, "walls": [id], "doors": [], "regions": [], "preset": str(w.get("preset", "solid"))})
			continue
		if floors.has(g):
			continue
		if not groups.has(g):
			groups[g] = {"group": g, "outline": PackedVector2Array(), "walls": [], "doors": [], "regions": [], "preset": ""}
			order.append(g)
		var r: Dictionary = groups[g]
		if is_door:
			(r["doors"] as Array).append(id)
		else:
			(r["walls"] as Array).append(id)
			if str(r["preset"]).is_empty():
				r["preset"] = str(w.get("preset", "solid"))
	for rg in (doc.get("regions", []) as Array):
		if rg is Dictionary and groups.has(str(rg.get("group", ""))):
			var r2: Dictionary = groups[str(rg["group"])]
			(r2["regions"] as Array).append(str(rg.get("id", "")))
			if (r2["outline"] as PackedVector2Array).is_empty():
				var rp := EdOps.pts(rg)
				if rp.size() >= 3:
					r2["outline"] = rp
	var by_id := {}
	for w2 in (doc.get("walls", []) as Array):
		if w2 is Dictionary:
			by_id[str(w2.get("id", ""))] = w2
	for g2: String in order:
		var r3: Dictionary = groups[g2]
		if (r3["walls"] as Array).is_empty():
			continue
		if (r3["outline"] as PackedVector2Array).is_empty():
			var pieces: Array[PackedVector2Array] = []
			for id2: String in (r3["walls"] as Array) + (r3["doors"] as Array):
				var wd: Dictionary = by_id.get(id2, {})
				var wp := EdOps.pts(wd)
				if bool(wd.get("closed", false)) and wp.size() > 2:
					wp.append(wp[0])
				pieces.append(wp)
			r3["outline"] = chain(pieces)
		if (r3["outline"] as PackedVector2Array).size() >= 3:
			out.append(r3)
	return out


## Chain polylines that share end points into ONE closed loop (wall pieces + doors of a room).
## Returns the loop without the repeated start point, or [] if they do not form exactly one loop.
static func chain(pieces: Array[PackedVector2Array]) -> PackedVector2Array:
	var none := PackedVector2Array()
	var left: Array[PackedVector2Array] = []
	for p in pieces:
		if p.size() >= 2:
			left.append(p)
	if left.is_empty():
		return none
	var last: PackedVector2Array = left.pop_back()
	var loop := last.duplicate()
	var guard := 0
	while not left.is_empty() and guard < 10000:
		guard += 1
		var tail := loop[loop.size() - 1]
		var found := -1
		var rev := false
		for i in left.size():
			if left[i][0].distance_to(tail) <= TOL:
				found = i
				break
			if left[i][left[i].size() - 1].distance_to(tail) <= TOL:
				found = i
				rev = true
				break
		if found < 0:
			return none
		var nxt := left[found]
		left.remove_at(found)
		if rev:
			nxt.reverse()
		for k in range(1, nxt.size()):
			loop.append(nxt[k])
	if loop.size() < 4 or loop[0].distance_to(loop[loop.size() - 1]) > TOL:
		return none
	loop.remove_at(loop.size() - 1)
	return MapBuild.clean_polygon(loop)


## Rooms whose outline overlaps or touches `polygon` (a shared edge counts).
static func touching(all: Array[Dictionary], polygon: PackedVector2Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in all:
		if _outer_count(Geometry2D.merge_polygons(polygon, r["outline"])) == 1:
			out.append(r)
	return out


## Rooms whose area really overlaps `polygon` (subtract: touching is not enough).
static func overlapping(all: Array[Dictionary], polygon: PackedVector2Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in all:
		var area := 0.0
		for q in Geometry2D.intersect_polygons(polygon, r["outline"]):
			area += absf(MapGeo.polygon_area(q))
		if area > 1.0:
			out.append(r)
	return out


## Outlines shown while dragging: merged (the new outline plus every room it touches) or carved.
## {outlines: [PackedVector2Array], holes: [PackedVector2Array] (subtract: inner rings; merge: the
## old outlines of the merged rooms), count: rooms affected}
static func preview(all: Array[Dictionary], polygon: PackedVector2Array, subtract: bool) -> Dictionary:
	var outs: Array[PackedVector2Array] = []
	var holes: Array[PackedVector2Array] = []
	if polygon.size() < 3:
		return {"outlines": outs, "holes": holes, "count": 0}
	if subtract:
		var hit := overlapping(all, polygon)
		for r in hit:
			var parts := carve(r["outline"], polygon)
			outs.append_array(parts["outer"])
			holes.append_array(parts["holes"])
		return {"outlines": outs, "holes": holes, "count": hit.size()}
	var t := touching(all, polygon)
	var polys: Array[PackedVector2Array] = [polygon]
	for r in t:
		polys.append(r["outline"])
		holes.append(r["outline"])        # old outlines: their inner parts disappear
	if not t.is_empty():
		outs = MapBuild.union_all(polys)
	else:
		outs.append(polygon)
	return {"outlines": outs, "holes": holes, "count": t.size()}


## Clip `polygon` out of `outline`: {outer: [pieces that remain], holes: [inner loops]}.
static func carve(outline: PackedVector2Array, polygon: PackedVector2Array) -> Dictionary:
	var outer: Array[PackedVector2Array] = []
	var holes: Array[PackedVector2Array] = []
	for q in Geometry2D.clip_polygons(outline, polygon):
		var pq: PackedVector2Array = q
		if pq.size() < 3 or absf(MapGeo.polygon_area(pq)) < 1.0:
			continue
		if Geometry2D.is_polygon_clockwise(pq):
			holes.append(MapBuild.clean_polygon(pq))
		else:
			outer.append(MapBuild.clean_polygon(pq))
	return {"outer": outer, "holes": holes}


## The room tool: a new room from `polygon`, merged with every wall room it overlaps or touches
## (interior walls, interior doors and the extra regions disappear; doors on the new outline stay with
## their id and state). opts: with_region (true), region_name, merge (true).
static func add_edit(doc: Dictionary, polygon: PackedVector2Array, preset: String = "solid", opts: Dictionary = {}) -> Dictionary:
	var poly := MapBuild.clean_polygon(EdOps.dedupe(polygon, true))
	if poly.size() < 3 or absf(MapGeo.polygon_area(poly)) < 4.0:
		return {}
	var hit: Array[Dictionary] = []
	if bool(opts.get("merge", true)):
		hit = touching(rooms(doc), poly)
	var polys: Array[PackedVector2Array] = [poly]
	for r in hit:
		polys.append(r["outline"])
	var outlines: Array[PackedVector2Array] = [poly]
	if not hit.is_empty():
		outlines = MapBuild.union_all(polys)
	return _rebuild(doc, hit, outlines, [], preset, opts)


## Carve `polygon` out of every wall room it overlaps (Alt / Option while drawing). Rooms that are
## cut in two become two rooms; a carve fully inside a room leaves a wall ring (pillar) inside it;
## nothing left removes the room. Returns {} if no room is hit.
static func subtract_edit(doc: Dictionary, polygon: PackedVector2Array, opts: Dictionary = {}) -> Dictionary:
	var poly := MapBuild.clean_polygon(EdOps.dedupe(polygon, true))
	if poly.size() < 3:
		return {}
	var hit := overlapping(rooms(doc), poly)
	if hit.is_empty():
		return {}
	var edit := {"remove": [], "add": [], "rooms": []}
	for r in hit:
		var parts := carve(r["outline"], poly)
		var one: Array[Dictionary] = [r]
		var o2 := opts.duplicate()
		o2["with_region"] = not (r["regions"] as Array).is_empty()
		var e := _rebuild(doc, one, parts["outer"], parts["holes"], str(r["preset"]), o2)
		(edit["remove"] as Array).append_array(e["remove"])
		(edit["add"] as Array).append_array(e["add"])
		(edit["rooms"] as Array).append_array(e["rooms"])
	return edit


static func _outer_count(polys: Array) -> int:
	var n := 0
	for p in polys:
		if not Geometry2D.is_polygon_clockwise(p):
			n += 1
	return n


# Replace the rooms `old` by rooms with `outlines` (+ hole rings inside the first one).
static func _rebuild(doc: Dictionary, old: Array[Dictionary], outlines: Array[PackedVector2Array], holes: Array[PackedVector2Array], preset: String, opts: Dictionary) -> Dictionary:
	var edit := {"remove": [], "add": [], "rooms": []}
	var walls_by_id := {}
	for w in (doc.get("walls", []) as Array):
		if w is Dictionary:
			walls_by_id[str(w.get("id", ""))] = w
	var regions_by_id := {}
	for rg in (doc.get("regions", []) as Array):
		if rg is Dictionary:
			regions_by_id[str(rg.get("id", ""))] = rg
	var t_wall: Dictionary = {}
	var t_region: Dictionary = {}
	var doors: Array[Dictionary] = []
	var any_region := false
	for r in old:
		for wid: String in r["walls"]:
			if t_wall.is_empty() and walls_by_id.has(wid):
				t_wall = walls_by_id[wid]
			(edit["remove"] as Array).append({"kind": "wall", "id": wid})
		for did: String in r["doors"]:
			(edit["remove"] as Array).append({"kind": "wall", "id": did})
			if walls_by_id.has(did):
				doors.append(walls_by_id[did])
		for rid: String in r["regions"]:
			any_region = true
			if t_region.is_empty() and regions_by_id.has(rid):
				t_region = regions_by_id[rid]
			(edit["remove"] as Array).append({"kind": "region", "id": rid})
	var with_region := bool(opts.get("with_region", true)) or any_region
	var used_region := false
	var first := true
	for outline in outlines:
		if outline.size() < 3:
			continue
		var group := Store.new_id()
		(edit["rooms"] as Array).append(group)
		var w := Model.wall(preset)
		if not t_wall.is_empty() and str(t_wall.get("preset", "")) == preset:
			w = t_wall.duplicate(true)
			w["door"] = Model.DOOR_NONE
		w["id"] = Store.new_id()
		w["closed"] = true
		w["group"] = group
		w["points"] = Store.points_arr(outline)
		var pieces: Array[Dictionary] = [w]
		var ring := outline.duplicate()
		ring.append(outline[0])
		for d in doors:
			var dp := EdOps.pts(d)
			if dp.size() < 2:
				continue
			var da := dp[0]
			var db := dp[dp.size() - 1]
			if MapGeo.dist_to_polyline(da, ring) > TOL or MapGeo.dist_to_polyline(db, ring) > TOL or MapGeo.dist_to_polyline((da + db) * 0.5, ring) > TOL:
				continue
			pieces = _cut_pieces(pieces, da, db)
			var keep: Dictionary = d.duplicate(true)
			keep["group"] = group
			(edit["add"] as Array).append({"kind": "wall", "data": keep})
		for p in pieces:
			(edit["add"] as Array).append({"kind": "wall", "data": p})
		if first:
			for h in holes:
				var hw := Model.wall(preset)
				hw["closed"] = true
				hw["group"] = group
				hw["points"] = Store.points_arr(h)
				(edit["add"] as Array).append({"kind": "wall", "data": hw})
		first = false
		if with_region:
			var reg: Dictionary
			if not t_region.is_empty() and not used_region:
				reg = t_region.duplicate(true)     # keeps id, name, note, revealed
				used_region = true
			else:
				reg = Model.region(str(opts.get("region_name", t_region.get("name", I18n.t("Room")))))
				if not t_region.is_empty():
					reg["revealed"] = bool(t_region.get("revealed", false))
			reg["points"] = Store.points_arr(outline)
			reg["group"] = group
			(edit["add"] as Array).append({"kind": "region", "data": reg})
	return edit


static func _cut_pieces(items: Array[Dictionary], a: Vector2, b: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in items:
		var pts := EdOps.pts(it)
		var parts := MapBuild.cut_polyline(pts, bool(it.get("closed", false)) and pts.size() > 2, a, b, TOL)
		if parts.is_empty():
			out.append(it)
			continue
		var first := true
		for p in parts:
			if p.size() < 2:
				continue
			var d: Dictionary = it.duplicate(true)
			if not first:
				d["id"] = Store.new_id()
			first = false
			d["points"] = Store.points_arr(p)
			d["closed"] = false
			out.append(d)
	return out
