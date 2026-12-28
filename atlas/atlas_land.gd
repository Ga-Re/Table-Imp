class_name AtlasLand
extends RefCounted
## Regions and fixed routes of a world map, and what they mean for a journey (plan()). Data in atlas.json:
##   regions: [{id, map_id, name, color, terrain (EnemyDB.ENVIRONMENTS key, "" = none), points: [[x, y], …] (closed),
##              pace (factor for the way across the land, 1 = as usual), table_id (EncounterTables, "" = suggestions of AtlasMeet),
##              chance (% per day), friendly (% of the suggestions that are peaceful), shown (drawn for the players, its page is
##              known to them), rumour, page_id, description (from the GM section of its wiki page, see Atlas)}]
##   routes:  [{id, map_id, name, kind (KINDS), points, pace (distance per day, 0 = the usual one), shown}]
##   map.wild: {table_id, chance} for the land outside of all regions
## Points are 0..1 of the picture. `shown` = on the player display too (below the veil).

## Roads and trails: the pace of the party, hard country does not slow it. Ships: own pace, 24 hours a day.
const KINDS := [["road", "Road##route"], ["trail", "Trail##route"], ["river", "River##route"], ["sea", "Ship route"]]
## How the party travels: [key, label, way per day compared with walking, the same away from roads, flies over hard country].
## Own values of this app (the SRD knows one pace for everybody); the GM can change the factor (travel.factors).
const MEANS := [["foot", "On foot", 1.0, 1.0, false], ["horse", "On horseback", 1.5, 1.0, false], ["cart", "With a cart", 1.0, 0.5, false],
	["coach", "By coach", 1.5, 0.5, false], ["fly", "Flying", 2.0, 1.0, true]]
## Usual distance per day on the water: [miles, kilometres]. River = keelboat (1 mph), sea = sailing ship (2 mph), SRD speeds × 24 hours.
const WATER := {"river": [24.0, 39.0], "sea": [48.0, 77.0]}
## Terrain that counts as difficult (half pace) when it is chosen for a region.
const HARD := ["arctic", "forest", "mountain", "swamp"]
const NEAR := 0.003                      # points closer than this (widths of the picture) are the same spot
const ACCESS := 0.06                     # so far (widths of the picture) the party walks to reach a road
const ROAD_LOVE := 1.6                   # a road may take this much longer than the straight way
const STEP := 0.004                      # sampling of the way across the land

static var _nets: Dictionary = {}        # map id -> {hash, nodes, edges}


static func blank_region() -> Dictionary:
	return {"map_id": "", "name": "", "color": "#7fb069", "terrain": "", "points": [], "pace": 1.0, "table_id": "", "chance": 20.0, "friendly": 60.0, "shown": false,
		"rumour": false, "page_id": "", "description": "", "submap_id": "", "level_name": "", "levels": []}


static func blank_route() -> Dictionary:
	return {"map_id": "", "name": "", "kind": "road", "points": [], "pace": 0.0, "shown": true}


static func clean(d: Dictionary, map_ids: Dictionary) -> void:
	for key: String in ["regions", "routes"]:
		var out: Array = []
		for r: Variant in (d[key] if d[key] is Array else []):
			if not (r is Dictionary) or not map_ids.has(str((r as Dictionary).get("map_id", ""))) or str((r as Dictionary).get("id", "")).is_empty():
				continue
			Model.fill(r, blank_region() if key == "regions" else blank_route())
			if r["points"] is Array and (r["points"] as Array).size() >= (3 if key == "regions" else 2):
				r["pace"] = maxf(0.0, Store.f(r["pace"], 1.0))
				if key == "regions":
					AtlasNest.clean(r, map_ids)
				out.append(r)
		d[key] = out


static func regions_of(cid: String, map_id: String) -> Array:
	return (Atlas.state(cid)["regions"] as Array).filter(func(r: Dictionary) -> bool: return str(r["map_id"]) == map_id)


static func routes_of(cid: String, map_id: String) -> Array:
	return (Atlas.state(cid)["routes"] as Array).filter(func(r: Dictionary) -> bool: return str(r["map_id"]) == map_id)


## A region or a route ({} = gone).
static func get_shape(cid: String, id: String) -> Dictionary:
	if not id.is_empty():
		for key: String in ["regions", "routes"]:
			for r: Dictionary in Atlas.state(cid)[key]:
				if str(r["id"]) == id:
					return r
	return {}


static func is_region(r: Dictionary) -> bool:
	return r.has("terrain")


## page_id: the wiki page of a region that was on no map so far.
static func add_region(cid: String, map_id: String, points: PackedVector2Array, page_id: String = "") -> Dictionary:
	var r := blank_region()
	var n := regions_of(cid, map_id).size()
	r["color"] = Atlas.COLORS[(n + 2) % Atlas.COLORS.size()]
	r["name"] = (I18n.t("District %d") if AtlasTown.is_town_map(cid, map_id) else I18n.t("Region %d")) % (n + 1)
	Atlas._put_status(r, str(WorldPrefs.of(cid, "players")["new_state"]))
	var page := Notes.get_note(page_id) if not page_id.is_empty() else {}
	if not page.is_empty():
		r["page_id"] = page_id
		r["name"] = str(page["title"])
		r["description"] = Wiki.gm_text(str(page["body"]))
		Atlas._put_status(r, str(Atlas._known_map(cid).get(page_id, "unknown")))
	return _add(cid, "regions", r, map_id, points)


static func add_route(cid: String, map_id: String, points: PackedVector2Array) -> Dictionary:
	var r := blank_route()
	r["name"] = I18n.t("Route %d") % (routes_of(cid, map_id).size() + 1)
	return _add(cid, "routes", r, map_id, points)


static func _add(cid: String, key: String, r: Dictionary, map_id: String, points: PackedVector2Array) -> Dictionary:
	if points.size() < (3 if key == "regions" else 2):
		return {}
	r["id"] = Store.new_id()
	r["map_id"] = map_id
	r["points"] = pack(points)
	(Atlas.state(cid)[key] as Array).append(r)
	Atlas.save(cid)
	return r


static func set_points(cid: String, id: String, points: PackedVector2Array) -> void:
	var r := get_shape(cid, id)
	if not r.is_empty() and points.size() >= (3 if is_region(r) else 2):
		r["points"] = pack(points)
		Atlas.save(cid)


static func remove(cid: String, id: String, with_page: bool = false) -> void:
	var pid := str(get_shape(cid, id).get("page_id", ""))
	with_page = with_page and AtlasNest.siblings(cid, get_shape(cid, id)).is_empty()
	for key: String in ["regions", "routes"]:
		Atlas.state(cid)[key] = (Atlas.state(cid)[key] as Array).filter(func(r: Dictionary) -> bool: return str(r["id"]) != id)
	Atlas.save(cid)
	if with_page:
		Atlas.drop_page(pid)


static func set_terrain(cid: String, id: String, terrain: String) -> void:
	var r := get_shape(cid, id)
	if not r.is_empty():
		r["terrain"] = terrain
		r["pace"] = 0.5 if HARD.has(terrain) else 1.0
		Atlas.save(cid)


static func pack(points: PackedVector2Array) -> Array:
	return Array(points).map(func(v: Vector2) -> Array: return Atlas._pos(v))


static func unpack(points: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Variant in (points if points is Array else []):
		out.append(Store.v2(p))
	return out

# ================================================================ geometry (flat = widths of the picture in both directions)

static func _tall(m: Dictionary) -> float:
	return 1.0 / Atlas.aspect(m)


static func _flat(p: Vector2, tall: float) -> Vector2:
	return Vector2(p.x, p.y * tall)


static func area(r: Dictionary) -> float:
	var p := unpack(r["points"])
	var sum := 0.0
	for i in p.size():
		sum += p[i].cross(p[(i + 1) % p.size()])
	return absf(sum) * 0.5


## The region at a point; the smallest one where several overlap ({} = none).
static func region_at(cid: String, map_id: String, pos: Vector2) -> Dictionary:
	return _pick_region(_prepared(cid, map_id), pos)


## Every region around a point, the smallest first.
static func regions_around(cid: String, map_id: String, pos: Vector2) -> Array:
	return _prepared(cid, map_id).filter(func(e: Array) -> bool: return Geometry2D.is_point_in_polygon(pos, e[1])).map(func(e: Array) -> Dictionary: return e[0])


static func _prepared(cid: String, map_id: String) -> Array:
	var out: Array = []
	for r: Dictionary in regions_of(cid, map_id):
		out.append([r, unpack(r["points"]), area(r)])
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[2] < b[2])
	return out


static func _pick_region(prepared: Array, pos: Vector2) -> Dictionary:
	for e: Array in prepared:
		if Geometry2D.is_point_in_polygon(pos, e[1]):
			return e[0]
	return {}


## The route that passes closest, at most `reach` widths away: {route, pos, i (segment)} or {}.
static func route_near(cid: String, map_id: String, pos: Vector2, reach: float) -> Dictionary:
	var tall := _tall(Atlas.get_map(cid, map_id))
	var f := _flat(pos, tall)
	var best := {}
	for r: Dictionary in routes_of(cid, map_id):
		var p := unpack(r["points"])
		for i in range(1, p.size()):
			var c := Geometry2D.get_closest_point_to_segment(f, _flat(p[i - 1], tall), _flat(p[i], tall))
			var d := c.distance_to(f)
			if d <= reach:
				reach = d
				best = {"route": r, "pos": Vector2(c.x, c.y / tall), "i": i}
	return best


## {key, label, factor, off (factor away from roads), flies} of how the party travels now.
static func means(cid: String) -> Dictionary:
	var travel: Dictionary = Atlas.state(cid)["travel"]
	var m: Array = MEANS[0]
	for e: Array in MEANS:
		if str(e[0]) == str(travel.get("means", "foot")):
			m = e
	var own := Store.f((travel.get("factors", {}) as Dictionary).get(m[0], 0.0))
	return {"key": m[0], "label": I18n.t(str(m[1])), "factor": clampf(own, 0.1, 20.0) if own > 0.0 else float(m[2]), "off": float(m[3]), "flies": bool(m[4])}


## Distance per travel day on a route (the unit of the map).
static func route_pace(cid: String, m: Dictionary, r: Dictionary) -> float:
	if Store.f(r["pace"]) > 0.0:
		return Store.f(r["pace"])
	var unit := str(m.get("unit", ""))
	if WATER.has(str(r["kind"])):
		return float(WATER[str(r["kind"])][1 if Atlas.is_metric(unit) else 0])
	var how := means(cid)
	return Atlas.pace(cid, unit) * float(how["factor"]) * (float(how["off"]) if str(r["kind"]) == "trail" else 1.0)      # wheels are slow on a trail


static func is_water(r: Dictionary) -> bool:
	return WATER.has(str(r.get("kind", "")))


static func kind_label(kind: String) -> String:
	for k: Array in KINDS:
		if str(k[0]) == kind:
			return I18n.t(str(k[1]))
	return ""


static func title(r: Dictionary) -> String:
	if r.is_empty():
		return I18n.t("Open country")
	return str(r["name"]) if not str(r["name"]).strip_edges().is_empty() else (EnemyDB.env_label(str(r["terrain"])) if is_region(r) else kind_label(str(r["kind"])))

# ================================================================ network of routes

## Nodes and edges of all routes of a map. Routes join where a point of one lies on the other; roads and trails also where
## they cross (so do waterways), but a bridge over a river is no harbour.
static func _net(cid: String, m: Dictionary) -> Dictionary:
	var routes := routes_of(cid, str(m["id"]))
	var key := [cid, m["w"], m["h"], m["unit"], Atlas.pace(cid, str(m["unit"])), routes.map(func(r: Dictionary) -> Array: return [r["points"], r["kind"], route_pace(cid, m, r)])].hash()
	var old: Dictionary = _nets.get(str(m["id"]), {})
	if not old.is_empty() and int(old["hash"]) == key:
		return old
	var tall := _tall(m)
	var nodes := PackedVector2Array()        # flat
	var grid := {}                           # cell of the size NEAR -> nodes in it
	var segs: Array = []                     # [a, b, pace, water, {node: t}]
	for r: Dictionary in routes:
		var p := unpack(r["points"])
		var speed := route_pace(cid, m, r)
		for i in range(1, p.size()):
			var a := _flat(p[i - 1], tall)
			var b := _flat(p[i], tall)
			if a.distance_to(b) > 0.00001:
				segs.append([a, b, speed, is_water(r), {_node(nodes, grid, a): 0.0, _node(nodes, grid, b): 1.0}])
	for pair in _close_pairs(segs):
		var one: Array = segs[pair / segs.size()]
		var two: Array = segs[pair % segs.size()]
		var x: Variant = Geometry2D.segment_intersects_segment(one[0], one[1], two[0], two[1])
		if x != null:
			var n := _node(nodes, grid, x)
			for s: Array in [one, two]:
				if not (s[4] as Dictionary).has(n):
					s[4][n] = _along(s, nodes[n])
	var xs := PackedFloat32Array()           # nodes from left to right: a segment only looks at those beside it
	var order: Array = range(nodes.size())
	order.sort_custom(func(a: int, b: int) -> bool: return nodes[a].x < nodes[b].x)
	for n: int in order:
		xs.append(nodes[n].x)
	for s: Array in segs:
		var lo := (s[0] as Vector2).min(s[1]) - Vector2.ONE * NEAR * 1.01
		var hi := (s[0] as Vector2).max(s[1]) + Vector2.ONE * NEAR * 1.01
		var beside := PackedInt32Array()
		for i in range(xs.bsearch(lo.x), xs.size()):
			if xs[i] > hi.x:
				break
			var y := nodes[order[i]].y
			if y >= lo.y and y <= hi.y:
				beside.append(order[i])
		beside.sort()
		for n in beside:
			if not (s[4] as Dictionary).has(n) and Geometry2D.get_closest_point_to_segment(nodes[n], s[0], s[1]).distance_to(nodes[n]) <= NEAR:
				s[4][n] = _along(s, nodes[n])
	var edges: Array = []
	for n in nodes.size():
		edges.append([])
	for s: Array in segs:
		var on: Array = (s[4] as Dictionary).keys()
		on.sort_custom(func(a: int, b: int) -> bool: return s[4][a] < s[4][b])
		for i in range(1, on.size()):
			var cost: float = nodes[on[i - 1]].distance_to(nodes[on[i]]) / s[2]
			edges[on[i - 1]].append([on[i], cost])
			edges[on[i]].append([on[i - 1], cost])
	var net := {"hash": key, "nodes": nodes, "edges": edges, "segs": segs}
	_nets[str(m["id"])] = net
	return net


## Pairs i * count + j (i < j, sorted) of segments of the same kind (land or water) whose bounding boxes touch.
static func _close_pairs(segs: Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	var lo := PackedVector2Array()
	var hi := PackedVector2Array()
	for s: Array in segs:
		lo.append((s[0] as Vector2).min(s[1]) - Vector2.ONE * 0.0001)
		hi.append((s[0] as Vector2).max(s[1]) + Vector2.ONE * 0.0001)
	var order: Array = range(segs.size())
	order.sort_custom(func(a: int, b: int) -> bool: return lo[a].x < lo[b].x)
	for k in order.size():
		var i: int = order[k]
		var right := hi[i].x
		var top := lo[i].y
		var bottom := hi[i].y
		for l in range(k + 1, order.size()):
			var j: int = order[l]
			if lo[j].x > right:
				break
			if lo[j].y <= bottom and hi[j].y >= top and segs[i][3] == segs[j][3]:
				out.append(mini(i, j) * segs.size() + maxi(i, j))
	out.sort()
	return out


## The node at a spot (the first one closer than NEAR), added when there is none.
static func _node(nodes: PackedVector2Array, grid: Dictionary, p: Vector2) -> int:
	var cell := Vector2i((p / NEAR).floor())
	var best := nodes.size()
	for y in range(cell.y - 1, cell.y + 2):
		for x in range(cell.x - 1, cell.x + 2):
			for i: int in grid.get(Vector2i(x, y), []):
				if i < best and nodes[i].distance_to(p) <= NEAR:
					best = i
	if best == nodes.size():
		nodes.append(p)
		if not grid.has(cell):
			grid[cell] = []
		(grid[cell] as Array).append(best)
	return best


## Another workspace: its networks go.
static func forget() -> void:
	_nets.clear()


static func _along(s: Array, p: Vector2) -> float:
	var d: Vector2 = s[1] - s[0]
	return clampf((p - (s[0] as Vector2)).dot(d) / d.length_squared(), 0.0, 1.0)


## The way from one point to another: over the roads when both ends are close to the same network (or on a waterway), the
## party walks to the road, along it and from it to the goal. A road is taken even when it is a detour, up to ROAD_LOVE times
## as long as straight on. Returns the points after `from`, the last is `to`. roads = false: straight across the land.
static func find_way(cid: String, map_id: String, from: Vector2, to: Vector2, roads: bool = true) -> PackedVector2Array:
	var straight := PackedVector2Array([to])
	var m := Atlas.get_map(cid, map_id)
	if not roads or m.is_empty() or routes_of(cid, map_id).is_empty():
		return straight
	var how := means(cid)
	if bool(how["flies"]):
		return straight
	var net := _net(cid, m)
	var nodes: PackedVector2Array = net["nodes"]
	var tall := _tall(m)
	var a := _flat(from, tall)
	var b := _flat(to, tall)
	var regions := _prepared(cid, map_id)
	var base := Atlas.pace(cid, str(m["unit"])) * float(how["factor"]) * float(how["off"])
	var starts := {}                         # node -> [cost from `from`, where the road begins]
	var ends := {}                           # node -> [cost to `to`, where the road is left]
	var best := _off_cost(a, b, tall, regions, base) * ROAD_LOVE
	var direct := PackedVector2Array([b])
	var last := -1
	for s: Array in net["segs"]:
		var reach := NEAR if bool(s[3]) else ACCESS          # nobody boards a ship in the middle of a river
		var pa := Geometry2D.get_closest_point_to_segment(a, s[0], s[1])
		var pb := Geometry2D.get_closest_point_to_segment(b, s[0], s[1])
		var ca := _off_cost(a, pa, tall, regions, base) * ROAD_LOVE if pa.distance_to(a) <= reach else INF
		var cb := _off_cost(b, pb, tall, regions, base) * ROAD_LOVE if pb.distance_to(b) <= reach else INF
		for n: int in s[4]:
			var c := ca + nodes[n].distance_to(pa) / float(s[2])
			if c < float((starts.get(n, [INF]) as Array)[0]):
				starts[n] = [c, pa]
			c = cb + nodes[n].distance_to(pb) / float(s[2])
			if c < float((ends.get(n, [INF]) as Array)[0]):
				ends[n] = [c, pb]
		var same := ca + cb + pa.distance_to(pb) / float(s[2])
		if same < best:
			best = same
			direct = PackedVector2Array([pa, pb, b])
	var cost := {}
	var back := {}
	var open := {}
	var done := {}
	for n: int in starts:
		cost[n] = starts[n][0]
		open[n] = cost[n]
	while not open.is_empty():
		var at := -1
		for n: int in open:
			if at < 0 or open[n] < open[at]:
				at = n
		open.erase(at)
		done[at] = true
		for e: Array in net["edges"][at]:
			var c: float = cost[at] + e[1]
			if not done.has(e[0]) and c < float(cost.get(e[0], INF)):
				cost[e[0]] = c
				open[e[0]] = c
				back[e[0]] = at
	for n: int in ends:
		if cost.has(n) and cost[n] + ends[n][0] < best - 0.0000001:
			best = cost[n] + ends[n][0]
			last = n
	var flat := direct
	if last >= 0:
		flat = PackedVector2Array([ends[last][1], b])
		var first := last
		while last >= 0:
			flat.insert(0, nodes[last])
			first = last
			last = int(back.get(last, -1))
		flat.insert(0, starts[first][1])
	var out := PackedVector2Array()
	var before := a
	for i in flat.size():
		if flat[i].distance_to(before) > 0.0005 or i == flat.size() - 1:
			out.append(Vector2(flat[i].x, flat[i].y / tall) if i < flat.size() - 1 else to)
			before = flat[i]
	if out.size() > 1 and _flat(out[out.size() - 2], tall).distance_to(b) <= 0.0005:
		out.remove_at(out.size() - 2)
	return out


## Travel days across the land between two flat points.
static func _off_cost(a: Vector2, b: Vector2, tall: float, regions: Array, base: float) -> float:
	var long := a.distance_to(b)
	if long <= 0.0:
		return 0.0
	if regions.is_empty():
		return long / base
	var n := clampi(ceili(long / 0.02), 1, 40)
	var sum := 0.0
	for i in n:
		var p := a.lerp(b, (i + 0.5) / n)
		sum += long / n / (base * clampf(Store.f(_pick_region(regions, Vector2(p.x, p.y / tall)).get("pace", 1.0), 1.0), 0.05, 10.0))
	return sum

# ================================================================ plan of a way

## How long the party needs for a way: {length (widths), days, walk (minutes on the road), total (minutes that pass),
## at / time (length and travel days up to each sample), water (the end is on a ship), parts: [[title, days, shape id], …] in order}.
static func plan(cid: String, map_id: String, points: PackedVector2Array) -> Dictionary:
	var m := Atlas.get_map(cid, map_id)
	var out := {"length": 0.0, "days": 0.0, "walk": 0, "total": 0, "at": PackedFloat32Array([0.0]), "time": PackedFloat32Array([0.0]), "water": false, "parts": []}
	if m.is_empty() or points.size() < 2 or not Atlas.has_scale(m):
		return out
	var tall := _tall(m)
	var per_width := Store.f(m["per_width"])
	var how := means(cid)
	var base := Atlas.pace(cid, str(m["unit"])) * float(how["factor"]) * float(how["off"])
	var hours := Atlas.hours_per_day(cid)
	var regions := _prepared(cid, map_id)
	var at: PackedFloat32Array = out["at"]
	var time: PackedFloat32Array = out["time"]
	var length := 0.0
	var days := 0.0
	var walk := 0.0
	var water := false
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var long := _flat(a, tall).distance_to(_flat(b, tall))
		if long <= 0.0:
			continue
		var route := _route_under(cid, map_id, a, b)
		var n := 1 if not route.is_empty() or regions.is_empty() else clampi(ceili(long / STEP), 1, 400)
		water = is_water(route)
		for k in n:
			var what := route if not route.is_empty() else _pick_region(regions, a.lerp(b, (k + 0.5) / n))
			var speed := route_pace(cid, m, route) if not route.is_empty() else base * (1.0 if bool(how["flies"]) else clampf(Store.f(what.get("pace", 1.0), 1.0), 0.05, 10.0))
			var d := long / n * per_width / speed
			length += long / n
			days += d
			walk += d * (24.0 if water else hours) * 60.0
			at.append(length)
			time.append(days)
			var parts: Array = out["parts"]
			var id := str(what.get("id", ""))
			if not parts.is_empty() and str(parts.back()[2]) == id:
				parts.back()[1] += d
			else:
				parts.append([title(what), d, id])
	out["at"] = at
	out["time"] = time
	out["length"] = length
	out["days"] = days
	out["water"] = water
	out["walk"] = roundi(walk)
	out["total"] = int(Atlas.travel_time(days, 1.0, 24.0 if water else hours)["total"])
	return out


## The route both ends and the middle of a piece lie on ({} = across the land).
static func _route_under(cid: String, map_id: String, a: Vector2, b: Vector2) -> Dictionary:
	var mid := route_near(cid, map_id, (a + b) * 0.5, NEAR)
	if mid.is_empty():
		return {}
	var tall := _tall(Atlas.get_map(cid, map_id))
	for r: Dictionary in routes_of(cid, map_id):
		var p := unpack(r["points"])
		var hits := 0
		for q: Vector2 in [a, a.lerp(b, 0.25), (a + b) * 0.5, a.lerp(b, 0.75), b]:
			for i in range(1, p.size()):
				var f := _flat(q, tall)
				if Geometry2D.get_closest_point_to_segment(f, _flat(p[i - 1], tall), _flat(p[i], tall)).distance_to(f) <= NEAR:
					hits += 1
					break
		if hits == 5:
			return r
	return {}


static func _interpolate(x: float, from: PackedFloat32Array, to: PackedFloat32Array) -> float:
	for i in range(1, from.size()):
		if from[i] >= x:
			var d := from[i] - from[i - 1]
			return lerpf(to[i - 1], to[i], (x - from[i - 1]) / d if d > 0.0 else 1.0)
	return to[to.size() - 1]


## Travel days needed up to a share of the way (0..1), and back.
static func days_at(p: Dictionary, f: float) -> float:
	return _interpolate(f * float(p["length"]), p["at"], p["time"])


static func share_at(p: Dictionary, days: float) -> float:
	return _interpolate(days, p["time"], p["at"]) / maxf(0.000001, float(p["length"]))


## The piece of a way between two shares of its length.
static func cut(m: Dictionary, points: PackedVector2Array, f0: float, f1: float) -> PackedVector2Array:
	var total := Atlas.path_length(m, points)
	var tall := _tall(m)
	var out := PackedVector2Array()
	var sum := 0.0
	for i in range(1, points.size()):
		var d := _flat(points[i], tall).distance_to(_flat(points[i - 1], tall))
		var s0 := sum / total if total > 0.0 else 0.0
		var s1 := (sum + d) / total if total > 0.0 else 1.0
		sum += d
		if s1 < f0 or s0 > f1 or d <= 0.0:
			continue
		if out.is_empty():
			out.append(points[i - 1].lerp(points[i], clampf((f0 - s0) / (s1 - s0), 0.0, 1.0)))
		var e := points[i - 1].lerp(points[i], clampf((f1 - s0) / (s1 - s0), 0.0, 1.0))
		if e.distance_to(out[out.size() - 1]) > 0.0000001:
			out.append(e)
	return out
