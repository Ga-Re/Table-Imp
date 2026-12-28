class_name AtlasPlan
extends RefCounted
## Draws the plan of a town: outline, districts, streets from the gates to the market place, houses, walls, water, the land
## around it. The same seed and options give the same town. The picture is an SVG (sharp, works without a renderer); the
## districts, streets, gates and free spots come with it, so that the app can put them on the map as things of its own.

const SIZE := Vector2(2000, 1400)
## [key, label, metres across the picture, radius of the town, districts, gates, area of a plot]
const SIZES := [["village", "Village", 500.0, 330.0, 2, 2, 1500.0], ["town", "Town", 1000.0, 430.0, 4, 3, 760.0],
	["city", "City", 1800.0, 540.0, 7, 4, 430.0], ["metropolis", "Large city", 3000.0, 610.0, 11, 5, 330.0]]
const WATERS := [["none", "No water"], ["river", "River"], ["coast", "Coast"]]
const LOOKS := [["colour", "Coloured"], ["paper", "Parchment"]]

const PALETTE := {
	"colour": {"land": "#a9b97e", "field": ["#c2bd74", "#b4b86c", "#cbb87b", "#9fb06f"], "town": "#d6c8a4", "street": "#e9dfc3", "edge": "#b7a57c", "water": "#6d9fb8", "shore": "#557f96", "tree": "#6f8d55",
		"roofs": ["#a65a45", "#b86b4c", "#94503f", "#b98558", "#8f6a52", "#a87357"], "ink": "#4b3a2e", "big": "#6d7f93", "wall": "#8b8378", "plaza": "#efe6cd"},
	"paper": {"land": "#e4d6b4", "field": ["#dccca5", "#e0d2ab", "#d8c79d", "#dfd0a9"], "town": "#eadfc3", "street": "#f6eed9", "edge": "#b69f74", "water": "#b9c4b8", "shore": "#8c9a90", "tree": "#b3a77b",
		"roofs": ["#cdb78c", "#c6ae82", "#d3bf97", "#bfa679"], "ink": "#6b5236", "big": "#a5885a", "wall": "#6b5236", "plaza": "#f8f2e1"}}


static func size_of(key: String) -> Array:
	for s: Array in SIZES:
		if s[0] == key:
			return s
	return SIZES[1]


static func size_for(people: int) -> String:
	return "town" if people <= 0 else ("village" if people < 1000 else ("town" if people < 6000 else ("city" if people < 30000 else "metropolis")))


## opts: size, water, look, wall, seed. -> {svg, districts [{key, name, wealth, day, night, points}], streets [{name, points}],
## gates [[name index 0..3, pos]], harbour (pos or null), spots [[pos, district]]}; all positions 0..1 of the picture.
static func make(opts: Dictionary) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = int(opts.get("seed", 1))
	var size := size_of(str(opts.get("size", "town")))
	var col: Dictionary = PALETTE.get(str(opts.get("look", "colour")), PALETTE["colour"])
	var water := str(opts.get("water", "none"))
	var data := GenEngine.data("town")
	var rad: float = size[3]
	var mid := SIZE * 0.5
	# outline
	var ring := PackedVector2Array()
	for i in 20:
		ring.append(mid + Vector2.from_angle(TAU * i / 20.0) * Vector2(rad * r.randf_range(0.86, 1.1), rad * r.randf_range(0.8, 1.0)))
	var town := Geometry2D.convex_hull(ring)
	town.remove_at(town.size() - 1)              # the first point again
	var coast := []                              # [point, direction into the land]
	var river := PackedVector2Array()
	var river_w := 0.0
	if water == "coast":
		var into: Vector2 = [Vector2.RIGHT, Vector2.LEFT, Vector2.UP][r.randi_range(0, 2)]
		coast = [mid - into * rad * 0.62 * Vector2(1, 0.9), into]
		town = clip(town, coast[0] + into * 16.0, into)
	elif water == "river":
		river_w = clampf(rad * 0.075, 26.0, 44.0)
		river = _river(r, mid, rad)
	# districts: every point belongs to the nearest seed
	var seeds := PackedVector2Array([mid + Vector2(r.randf_range(-0.08, 0.08), r.randf_range(-0.08, 0.08)) * rad])
	var n: int = size[4]
	var inner := 4 if n > 8 else 0
	for ring_n: Array in [[inner, 0.46], [n - 1 - inner, 0.8 if inner > 0 else 0.62]]:
		var turn := r.randf() * TAU
		for i in int(ring_n[0]):
			seeds.append(mid + Vector2.from_angle(turn + TAU * (i + r.randf_range(-0.18, 0.18)) / int(ring_n[0])) * rad * float(ring_n[1]) * Vector2(1, 0.9))
	var cells: Array = []
	for i in seeds.size():
		var c := town
		for j in seeds.size():
			if i != j and c.size() > 2:
				c = clip(c, (seeds[i] + seeds[j]) * 0.5, (seeds[i] - seeds[j]).normalized())
		if c.size() > 2 and area(c) > rad * rad * 0.04:
			cells.append(c)
	var plaza := centre(cells[0])
	var plaza_r := rad * (0.1 if n > 2 else 0.13)
	# streets
	var gates := _gates(r, town, plaza, int(size[5]), coast)
	var wide := clampf(rad * 0.045, 13.0, 22.0)
	var main: Array = []
	for g: Vector2 in gates:
		var along := g - plaza
		main.append(PackedVector2Array([plaza, plaza + along * 0.5 + along.orthogonal() * r.randf_range(-0.07, 0.07), g]))
	var side := _borders(cells, town)
	# houses
	var svg := PackedStringArray()
	svg.append('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % [SIZE.x, SIZE.y, SIZE.x, SIZE.y])
	svg.append('<rect width="%d" height="%d" fill="%s"/>' % [SIZE.x, SIZE.y, col["land"]])
	_country(svg, r, mid, rad, col, coast, river, river_w, gates, plaza, wide)
	svg.append(_poly(Geometry2D.offset_polygon(town, 8.0)[0], col["town"], col["edge"], 3.0))
	if not river.is_empty():
		svg.append(_line(river, col["shore"], river_w + 6.0))
		svg.append(_line(river, col["water"], river_w))
	for s: PackedVector2Array in side:
		svg.append(_line(s, col["street"], wide * 0.55))
	for s: PackedVector2Array in main:
		svg.append(_line(s, col["edge"], wide + 3.0))
	for s: PackedVector2Array in main:
		svg.append(_line(s, col["street"], wide))
	svg.append('<circle cx="%.1f" cy="%.1f" r="%.1f" fill="%s" stroke="%s" stroke-width="2"/>' % [plaza.x, plaza.y, plaza_r, col["plaza"], col["edge"]])
	var roofs := {}                              # colour -> path
	var spots: Array = []
	for ci in cells.size():
		var free := func(p: PackedVector2Array) -> bool:
			var c := centre(p)
			if c.distance_to(plaza) < plaza_r + 12.0 or not river.is_empty() and _distance(river, c) < river_w * 0.5 + 12.0:
				return false
			for s: PackedVector2Array in main:
				if not Geometry2D.intersect_polyline_with_polygon(s, p).is_empty():
					return false
				for v: Vector2 in p:
					if _distance(s, v) < wide * 0.5 + 2.0:
						return false
			return true
		var blocks: Array = []
		for inset: PackedVector2Array in Geometry2D.offset_polygon(cells[ci], -wide * 0.36):
			split(inset, float(size[6]) * 9.0, r, blocks)
		var landmark := -1                       # one large building in every district
		var best := INF
		for b in blocks.size():
			var d := centre(blocks[b]).distance_to(centre(cells[ci]) if ci > 0 else plaza + Vector2(0, plaza_r + 40.0))
			if d < best and free.call(blocks[b]):
				best = d
				landmark = b
		for b in blocks.size():
			for yard: PackedVector2Array in Geometry2D.offset_polygon(blocks[b], -3.0):
				if b == landmark and area(yard) > 200.0:
					var hall := Geometry2D.offset_polygon(yard, -minf(9.0, sqrt(area(yard)) * 0.16))
					if not hall.is_empty():
						_add(roofs, col["big"], hall[0])
						spots.push_front([centre(hall[0]) / SIZE, ci])
						continue
				var plots: Array = []
				split(yard, float(size[6]), r, plots)
				for p: PackedVector2Array in plots:
					if r.randf() < 0.1 or not free.call(p):
						continue
					var house := Geometry2D.offset_polygon(p, -r.randf_range(0.8, 2.2))
					if house.is_empty() or area(house[0]) < 40.0:
						continue
					_add(roofs, (col["roofs"] as Array)[r.randi_range(0, (col["roofs"] as Array).size() - 1)], house[0])
					if r.randf() < 0.12:
						spots.append([centre(house[0]) / SIZE, ci])
	for c: String in roofs:
		svg.append('<path d="%s" fill="%s" stroke="%s" stroke-width="1.1" stroke-linejoin="round"/>' % ["".join(PackedStringArray(roofs[c])), c, col["ink"]])
	if bool(opts.get("wall", true)):
		_wall(svg, town, gates, coast, col, plaza)
	svg.append("</svg>")
	var out := {"svg": "\n".join(svg), "streets": [], "gates": [], "spots": spots, "harbour": null, "plaza": plaza / SIZE,
		"districts": _named(r, cells, data, coast, river), "metres": float(size[2])}
	for g: Vector2 in gates:
		var a := (g - mid).normalized()
		out["gates"].append([(1 if a.x > 0 else 3) if absf(a.x) > absf(a.y) else (2 if a.y > 0 else 0), g / SIZE])
	var names: Array = (data.get("main_streets", []) as Array).duplicate()
	var lanes: Array = (data.get("streets", []) as Array).duplicate()
	for s: Array in main.map(func(q: PackedVector2Array) -> Array: return [q, names]) + side.map(func(q: PackedVector2Array) -> Array: return [q, lanes]):
		var pool: Array = s[1]
		var title: String = GenEngine.loc(pool.pop_at(r.randi_range(0, pool.size() - 1))) if not pool.is_empty() else ""
		out["streets"].append({"name": title, "points": PackedVector2Array(Array(s[0]).map(func(v: Vector2) -> Vector2: return v / SIZE))})
	if water != "none":
		out["harbour"] = _harbour(town, coast, river, plaza) / SIZE
	return out


static func image(plan: Dictionary, scale: float = 1.0) -> Image:
	var img := Image.new()
	return img if img.load_svg_from_string(str(plan["svg"]), scale) == OK else null

# ================================================================ geometry (convex polygons)

## The part of a convex polygon on the side of a line a normal points to.
static func clip(p: PackedVector2Array, at: Vector2, normal: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		var da := (a - at).dot(normal)
		var db := (b - at).dot(normal)
		if da >= 0.0:
			out.append(a)
		if (da > 0.0 and db < 0.0) or (da < 0.0 and db > 0.0):
			out.append(a.lerp(b, da / (da - db)))
	return out


static func area(p: PackedVector2Array) -> float:
	var sum := 0.0
	for i in p.size():
		sum += p[i].cross(p[(i + 1) % p.size()])
	return absf(sum) * 0.5


static func centre(p: PackedVector2Array) -> Vector2:
	var sum := Vector2.ZERO
	var a := 0.0
	for i in p.size():
		var c := p[i].cross(p[(i + 1) % p.size()])
		sum += (p[i] + p[(i + 1) % p.size()]) * c
		a += c
	return sum / (3.0 * a) if absf(a) > 0.001 else p[0]


## Cuts a convex polygon across its longest side until the parts are small enough.
static func split(p: PackedVector2Array, most: float, r: RandomNumberGenerator, out: Array, deep: int = 0) -> void:
	if p.size() < 3 or deep > 12:
		return
	if area(p) <= most:
		out.append(p)
		return
	var long := Vector2.ZERO
	for i in p.size():
		var e := p[(i + 1) % p.size()] - p[i]
		if e.length_squared() > long.length_squared():
			long = e
	var across := long.normalized().rotated(r.randf_range(-0.06, 0.06))
	var low := INF
	var high := -INF
	for v in p:
		low = minf(low, v.dot(across))
		high = maxf(high, v.dot(across))
	var at := across * lerpf(low, high, r.randf_range(0.4, 0.6))
	split(clip(p, at, across), most, r, out, deep + 1)
	split(clip(p, at, -across), most, r, out, deep + 1)


static func _distance(line: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in range(1, line.size()):
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, line[i - 1], line[i]).distance_to(p))
	return best


static func _river(r: RandomNumberGenerator, mid: Vector2, rad: float) -> PackedVector2Array:
	var turn := r.randf_range(-0.5, 0.5) + (PI * 0.5 if r.randf() < 0.5 else 0.0)
	var along := Vector2.from_angle(turn)
	var off := along.orthogonal() * rad * r.randf_range(0.28, 0.42) * (1.0 if r.randf() < 0.5 else -1.0)
	var raw := PackedVector2Array()
	for i in 9:
		raw.append(mid + off + along * lerpf(-1500.0, 1500.0, i / 8.0) + along.orthogonal() * r.randf_range(-0.12, 0.12) * rad)
	var curve := Curve2D.new()                   # round bends
	for i in raw.size():
		var t := (raw[mini(i + 1, raw.size() - 1)] - raw[maxi(i - 1, 0)]) / 6.0
		curve.add_point(raw[i], -t, t)
	return curve.tessellate(5, 2.0)


static func _gates(r: RandomNumberGenerator, town: PackedVector2Array, plaza: Vector2, n: int, coast: Array) -> Array:
	var out: Array = []
	var turn := r.randf() * TAU
	for i in n:
		var dir := Vector2.from_angle(turn + TAU * (i + r.randf_range(-0.12, 0.12)) / n)
		if not coast.is_empty() and dir.dot(coast[1]) < -0.35:
			continue                             # into the sea
		for j in town.size():
			var hit: Variant = Geometry2D.segment_intersects_segment(plaza, plaza + dir * 4000.0, town[j], town[(j + 1) % town.size()])
			if hit is Vector2:
				out.append(hit)
				break
	return out


## The borders between the districts, each once.
static func _borders(cells: Array, town: PackedVector2Array) -> Array:
	var out: Array = []
	var seen := {}
	for c: PackedVector2Array in cells:
		for i in c.size():
			var a := c[i]
			var b := c[(i + 1) % c.size()]
			var half := (a + b) * 0.5
			var key := Vector2i((half / 6.0).round())
			if a.distance_to(b) < 24.0 or _distance(town + PackedVector2Array([town[0]]), half) < 4.0 or seen.has(key):
				continue
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					seen[key + Vector2i(x, y)] = true
			out.append(PackedVector2Array([a, b]))
	return out


## A kind and a name for every district; the first one is the old town, the one at the water the harbour.
static func _named(r: RandomNumberGenerator, cells: Array, data: Dictionary, coast: Array, river: PackedVector2Array) -> Array:
	var pool: Array = (data.get("districts", []) as Array).duplicate()
	var old: Dictionary = pool.pop_front()
	var harbour := {}
	for d: Dictionary in pool:
		if str(d.get("need", "")) == "water":
			harbour = d
	pool.erase(harbour)
	var near := -1
	var best := INF
	for i in range(1, cells.size()):
		var c := centre(cells[i])
		var far := (c - (coast[0] as Vector2)).dot(coast[1]) if not coast.is_empty() else (_distance(river, c) if not river.is_empty() else INF)
		if far < best:
			best = far
			near = i
	var out: Array = []
	for i in cells.size():
		var d: Dictionary = old if i == 0 else (harbour if i == near else pool.pop_at(r.randi_range(0, pool.size() - 1)))
		out.append({"key": d["key"], "name": GenEngine.loc(d["name"]), "wealth": d["wealth"], "day": d["day"], "night": d["night"],
			"points": PackedVector2Array(Array(cells[i]).map(func(v: Vector2) -> Vector2: return v / SIZE))})
	return out


static func _harbour(town: PackedVector2Array, coast: Array, river: PackedVector2Array, plaza: Vector2) -> Vector2:
	if not coast.is_empty():
		var at := plaza - (coast[1] as Vector2) * ((plaza - (coast[0] as Vector2)).dot(coast[1]) - 10.0)
		return at
	var best := plaza
	var d := INF
	for v in river:
		if Geometry2D.is_point_in_polygon(v, town) and absf(v.distance_to(plaza)) < d:
			d = v.distance_to(plaza)
			best = v
	return best

# ================================================================ drawing

static func _pts(p: PackedVector2Array) -> String:
	return " ".join(PackedStringArray(Array(p).map(func(v: Vector2) -> String: return "%.1f,%.1f" % [v.x, v.y])))


static func _poly(p: PackedVector2Array, fill: String, stroke: String, w: float) -> String:
	return '<polygon points="%s" fill="%s" stroke="%s" stroke-width="%.1f" stroke-linejoin="round"/>' % [_pts(p), fill, stroke, w]


static func _line(p: PackedVector2Array, stroke: String, w: float) -> String:
	return '<polyline points="%s" fill="none" stroke="%s" stroke-width="%.1f" stroke-linejoin="round" stroke-linecap="round"/>' % [_pts(p), stroke, w]


static func _add(roofs: Dictionary, colour: String, p: PackedVector2Array) -> void:
	if not roofs.has(colour):
		roofs[colour] = []
	(roofs[colour] as Array).append("M" + "L".join(PackedStringArray(Array(p).map(func(v: Vector2) -> String: return "%.1f %.1f" % [v.x, v.y]))) + "Z")


## Fields, trees, the sea and the roads that leave the town.
static func _country(svg: PackedStringArray, r: RandomNumberGenerator, mid: Vector2, rad: float, col: Dictionary, coast: Array, river: PackedVector2Array, river_w: float, gates: Array, plaza: Vector2, wide: float) -> void:
	var dry := func(p: Vector2, gap: float) -> bool:
		return (coast.is_empty() or (p - (coast[0] as Vector2)).dot(coast[1]) > gap) and (river.is_empty() or _distance(river, p) > river_w * 0.5 + gap)
	for i in 46:
		var dir := Vector2.from_angle(r.randf() * TAU)
		var at := mid + dir * rad * r.randf_range(1.2, 2.1)
		var turn := r.randf() * PI
		var a := Vector2.from_angle(turn) * r.randf_range(36.0, 82.0)
		var b := Vector2.from_angle(turn + PI * 0.5) * r.randf_range(26.0, 58.0)
		if not dry.call(at, 100.0):
			continue
		var c: String = (col["field"] as Array)[r.randi_range(0, 3)]
		svg.append(_poly(PackedVector2Array([at - a - b, at + a - b, at + a + b, at - a + b]), c, col["edge"], 1.2))
		for k in 4:
			var s := lerpf(-0.7, 0.7, k / 3.0)
			svg.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="1" stroke-opacity="0.5"/>' % [(at - a + b * s).x, (at - a + b * s).y, (at + a + b * s).x, (at + a + b * s).y, col["edge"]])
	if not coast.is_empty():
		var into: Vector2 = coast[1]
		var along := into.orthogonal()
		var shore := PackedVector2Array()
		for i in 41:
			shore.append((coast[0] as Vector2) + along * lerpf(-1700.0, 1700.0, i / 40.0) + into * r.randf_range(-9.0, 9.0))
		shore.append((coast[0] as Vector2) + along * 1700.0 - into * 2200.0)
		shore.append((coast[0] as Vector2) - along * 1700.0 - into * 2200.0)
		svg.append(_poly(shore, col["water"], col["shore"], 5.0))
		for k in 3:                              # landing stages
			var foot := plaza - into * (plaza - (coast[0] as Vector2)).dot(into) + along * (k - 1) * rad * 0.22 + into * 14.0
			svg.append(_line(PackedVector2Array([foot, foot - into * rad * 0.16]), col["ink"], 8.0))
			svg.append(_line(PackedVector2Array([foot, foot - into * rad * 0.16]), col["street"], 5.0))
	elif not river.is_empty():
		svg.append(_line(river, col["shore"], river_w + 6.0))
		svg.append(_line(river, col["water"], river_w))
	for g: Vector2 in gates:
		var way := PackedVector2Array([g, g + (g - plaza).normalized().rotated(r.randf_range(-0.25, 0.25)) * 420.0, g + (g - plaza).normalized().rotated(r.randf_range(-0.3, 0.3)) * 1500.0])
		svg.append(_line(way, col["edge"], wide * 0.8 + 3.0))
		svg.append(_line(way, col["street"], wide * 0.8))
	for i in 26:
		var at := mid + Vector2.from_angle(r.randf() * TAU) * rad * r.randf_range(1.18, 2.2)
		for k in r.randi_range(4, 11):
			var p := at + Vector2(r.randf_range(-46, 46), r.randf_range(-34, 34))
			if dry.call(p, 24.0) and gates.all(func(g: Vector2) -> bool: return Geometry2D.get_closest_point_to_segment(p, g, g + (g - plaza).normalized() * 700.0).distance_to(p) > 70.0):
				svg.append('<circle cx="%.1f" cy="%.1f" r="%.1f" fill="%s" stroke="%s" stroke-width="1" stroke-opacity="0.6"/>' % [p.x, p.y, r.randf_range(7.0, 13.0), col["tree"], col["ink"]])


## Wall with towers and gatehouses; open towards the sea.
static func _wall(svg: PackedStringArray, town: PackedVector2Array, gates: Array, coast: Array, col: Dictionary, plaza: Vector2) -> void:
	var ring: PackedVector2Array = Geometry2D.offset_polygon(town, 12.0)[0]
	var at_sea := func(p: Vector2) -> bool: return not coast.is_empty() and (p - (coast[0] as Vector2)).dot(coast[1]) < 26.0
	var towers := PackedVector2Array()
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		if at_sea.call(a) and at_sea.call(b):
			continue
		svg.append(_line(PackedVector2Array([a, b]), col["ink"], 11.0))
		svg.append(_line(PackedVector2Array([a, b]), col["wall"], 7.0))
		if towers.is_empty() or Array(towers).all(func(t: Vector2) -> bool: return t.distance_to(a) > 60.0):
			towers.append(a)
	for t in towers:
		svg.append('<circle cx="%.1f" cy="%.1f" r="11" fill="%s" stroke="%s" stroke-width="2.5"/>' % [t.x, t.y, col["wall"], col["ink"]])
	for g: Vector2 in gates:
		var out := (g - plaza).normalized()
		var at := g + out * 12.0
		var w := out.orthogonal() * 20.0
		svg.append(_poly(PackedVector2Array([at - w - out * 12, at + w - out * 12, at + w + out * 12, at - w + out * 12]), col["wall"], col["ink"], 2.5))
		svg.append(_line(PackedVector2Array([at - out * 13, at + out * 13]), col["street"], 11.0))
