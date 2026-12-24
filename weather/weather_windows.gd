class_name WeatherWindows
extends RefCounted
## Sunlight through windows and open doors: which walls let it in, and what it lights on the floor at an hour.
## Static, no nodes. Only where one side of the wall is under the sky and the other one sheltered (WeatherMask.exposure):
## a door between two rooms brings no light of its own, but light passes through it.
##
##   var list := WeatherWindows.find(walls, light_segments, exposure, size_px, cell_px)
##   var mesh := WeatherWindows.light(list, to_sun)          to_sun = sun_vector() of layer_light.gd
##
## An entry of the list: {a, b (level px), inward (unit vector into the room), window (false = door), near (segments that can
## stop the light)}. Lengths of the light are cells.

## A window reaches this far up in the light's height unit (WeatherMask.H_HOUSE is a roof); a door starts at the floor.
## Taller than real ones: the patch has to be seen on a map.
const TOP := 0.6
const SILL := 0.1
## Cells the plain daylight of a window reaches into the room.
const GLOW := 2.2
const MAX_REACH := 6.0
## Longer pieces of glass are looked at in parts (cells), each with rays so far apart.
const PART := 2.0
const RAY := 0.12
const MAX_WINDOWS := 400
## Distances from the wall (cells) at which its sides are compared: painted walls are thick.
const LOOK: Array[float] = [0.3, 0.55, 0.85, 1.2]
const BUCKET := 8.0


## walls: Model.wall() dictionaries, segments: MapGeo.wall_segments(…, "light") of the same level (closed doors block, windows
## and open doors do not).
static func find(walls: Array, segments: Array, exposure: Image, size_px: Vector2, cell: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if exposure == null or exposure.is_empty() or cell <= 0.0 or size_px.x < 1.0 or size_px.y < 1.0:
		return out
	for w: Variant in walls:
		if not w is Dictionary or not lets_light_in(w):
			continue
		var pts := Store.points(w.get("points", []))
		if bool(w.get("closed", false)) and pts.size() > 2:
			pts.append(pts[0])
		for i in range(1, pts.size()):
			var long := pts[i - 1].distance_to(pts[i]) / cell
			if long < 0.1:
				continue
			var parts := maxi(1, ceili(long / PART - 0.25))
			for k in parts:
				var a := pts[i - 1].lerp(pts[i], float(k) / parts)
				var b := pts[i - 1].lerp(pts[i], float(k + 1) / parts)
				var inward := _inward(a, b, exposure, size_px, cell)
				if inward != Vector2.ZERO and out.size() < MAX_WINDOWS:
					out.append({"a": a, "b": b, "inward": inward, "window": int(w.get("door", 0)) == Model.DOOR_NONE, "cell": cell, "near": []})
	if not out.is_empty():
		_neighbours(out, segments, cell)
	return out


## A window, or a door that stands open.
static func lets_light_in(w: Dictionary) -> bool:
	if int(w.get("door", 0)) != Model.DOOR_NONE:
		return int(w.get("door_state", 0)) == Model.DOOR_OPEN
	return str(w.get("preset", "")) == "window" and int(w.get("light", 0)) < Model.SENSE_NORMAL


# the direction from the sky into the room; zero when both sides are alike
static func _inward(a: Vector2, b: Vector2, exposure: Image, size_px: Vector2, cell: float) -> Vector2:
	var mid := (a + b) * 0.5
	var n := (b - a).normalized().orthogonal()
	for d in LOOK:
		var one := _open(mid + n * d * cell, exposure, size_px)
		var two := _open(mid - n * d * cell, exposure, size_px)
		if one + two == 1:            # 1 = sky, 0 = sheltered floor, 9 = neither
			return -n if one == 1 else n
	return Vector2.ZERO


static func _open(p: Vector2, exposure: Image, size_px: Vector2) -> int:
	if not Rect2(Vector2.ZERO, size_px).has_point(p):
		return 9
	var c := exposure.get_pixelv(Vector2i(p / size_px * Vector2(exposure.get_size())).min(exposure.get_size() - Vector2i.ONE))
	if maxf(c.r, c.g) > 0.5:
		return 1
	return 0 if c.a > 0.5 else 9


# the segments around every window, once: the light then only looks at those
static func _neighbours(list: Array[Dictionary], segments: Array, cell: float) -> void:
	var size := BUCKET * cell
	var buckets := {}
	for i in segments.size():
		var s: Dictionary = segments[i]
		var a: Vector2 = s["a"]
		var b: Vector2 = s["b"]
		var from := Vector2i((a.min(b) / size).floor())
		var to := Vector2i((a.max(b) / size).floor())
		if (to.x - from.x + 1) * (to.y - from.y + 1) > 4096:
			continue
		for y in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				(buckets.get_or_add(Vector2i(x, y), []) as Array).append(i)
	for w in list:
		var box := Rect2(w["a"], Vector2.ZERO).expand(w["b"]).grow(MAX_REACH * cell)
		var from := Vector2i((box.position / size).floor())
		var to := Vector2i((box.end / size).floor())
		var seen := {}
		var near: Array[PackedVector2Array] = []
		for y in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				for i: int in buckets.get(Vector2i(x, y), []):
					if seen.has(i):
						continue
					seen[i] = true
					var s: Dictionary = segments[i]
					if int(s["level"]) >= Model.SENSE_NORMAL and box.intersects(Rect2(s["a"], Vector2.ZERO).expand(s["b"]).grow(0.5)):
						near.append(PackedVector2Array([s["a"], s["b"]]))
		w["near"] = near


## Triangles of the light in level px for rooms.gdshader: {points, uvs (share of the width, cells from the wall),
## colors (sill, top, width in 1/16 cell units, kind), rects: [Rect2 of a sunbeam]}. to_sun = Vector2.ZERO: no sun.
static func light(list: Array[Dictionary], to_sun: Vector2) -> Dictionary:
	var out := {"points": PackedVector2Array(), "uvs": PackedVector2Array(), "colors": PackedColorArray(), "rects": [] as Array[Rect2]}
	var way := -to_sun * (1325.0 / WeatherKinds.CELL)         # cells per unit of height
	var dir := way.normalized()
	for w in list:
		var inward: Vector2 = w["inward"]
		_strip(out, w, inward, 0.0, GLOW, 1.0, 0.35)
		var facing := dir.dot(inward)
		if to_sun == Vector2.ZERO or facing < 0.12:
			continue
		var top := minf(way.length() * TOP, MAX_REACH - 1.0)
		var box := _strip(out, w, dir, way.length() * SILL if bool(w["window"]) else 0.0, top, 0.5 if bool(w["window"]) else 0.0, 0.0)
		if box.get_area() > 1.0:
			(out["rects"] as Array[Rect2]).append(box)
	return out


# parallel rays (spread 0) or a fan from the wall into the room; each ends at the first wall
static func _strip(out: Dictionary, w: Dictionary, dir: Vector2, sill: float, top: float, kind: float, spread: float) -> Rect2:
	var a: Vector2 = w["a"]
	var b: Vector2 = w["b"]
	var cell: float = w["cell"]
	var inward: Vector2 = w["inward"]
	var width := a.distance_to(b) / cell
	var n := clampi(ceili(width / RAY), 6, 24)
	var full := top + 0.9
	var tint := Color(sill / 16.0, top / 16.0, minf(1.0, width / 16.0), kind)
	var side := (b - a).normalized()
	var points: PackedVector2Array = out["points"]
	var uvs: PackedVector2Array = out["uvs"]
	var colors: PackedColorArray = out["colors"]
	var box := Rect2(a, Vector2.ZERO).expand(b)
	var last_from := Vector2.ZERO
	var last_to := Vector2.ZERO
	var last_long := 0.0
	for i in n + 1:
		var u := float(i) / n
		# a hair off the wall and its ends, so that they do not stop their own light
		var from := a.lerp(b, lerpf(0.01, 0.99, u)) + inward * cell * 0.03
		var ray := (dir + side * spread * (u * 2.0 - 1.0)).normalized()
		var long := _free(from, ray, full * cell, w["near"]) / cell
		var to := from + ray * long * cell
		if i > 0:
			var v := float(i - 1) / n
			points.append_array([last_from, from, to, last_from, to, last_to])
			uvs.append_array([Vector2(v, 0), Vector2(u, 0), Vector2(u, long), Vector2(v, 0), Vector2(u, long), Vector2(v, last_long)])
			for k in 6:
				colors.append(tint)
		box = box.expand(to)
		last_from = from
		last_to = to
		last_long = long
	# packed arrays are values: write them back
	out["points"] = points
	out["uvs"] = uvs
	out["colors"] = colors
	return box


static func _free(from: Vector2, dir: Vector2, long: float, near: Array[PackedVector2Array]) -> float:
	var best := long
	for s in near:
		var e := s[1] - s[0]
		var den := dir.cross(e)
		if absf(den) < 0.000001:
			continue
		var q := s[0] - from
		var t := q.cross(e) / den
		if t <= 0.0 or t >= best:
			continue
		var u := q.cross(dir) / den
		if u >= -0.0001 and u <= 1.0001:
			best = t
	return best
