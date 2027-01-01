class_name FigureSpots
extends RefCounted
## Where several figures stand that are put on a map together: each on the free place nearest to the pointer, large ones on as
## many cells as they need. Pure maths, for the preview while dragging and for the drop itself.
##
##   FigureSpots.around(at, [1.0, 1.0, 2.0], grid, [[pos, cells], …], bounds, snap) -> [Vector2, …]    [] = no room

const REACH := 9                          # cells around the pointer that are looked at


## The first figure stands where the pointer is (its cell, without snapping exactly there) if that place is free.
static func around(at: Vector2, sizes: Array, grid: Dictionary, taken: Array = [], bounds := Rect2(), snap := true) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var cell := maxf(8.0, MapGeo.grid_px(grid))
	var held: Array = []                     # [ground position, half of its side]
	for t: Array in taken:
		held.append([MapGeo.to_ground(t[0], grid), maxf(0.5, float(t[1])) * cell * 0.5])
	var places := {}                         # size -> places from near to far (many figures of one size)
	for s: Variant in sizes:
		var size := maxf(0.5, float(s))
		if not places.has(size):
			places[size] = _places(at, size, cell, grid, bounds, snap)
		var half := size * cell * 0.5
		var found := false
		for p: Vector2 in places[size]:
			var g := MapGeo.to_ground(p, grid)
			if held.any(func(h: Array) -> bool: return _meet(g, half, h[0], h[1])):
				continue
			held.append([g, half])
			out.append(p)
			found = true
			break
		if not found:
			return []
	return out


static func _places(at: Vector2, size: float, cell: float, grid: Dictionary, bounds: Rect2, snap: bool) -> Array:
	var out: Array = []
	var seen := {}
	var ground := MapGeo.to_ground(at, grid)
	for y in range(-REACH, REACH + 1):
		for x in range(-REACH, REACH + 1):
			var p := MapGeo.from_ground(ground + Vector2(x, y) * cell, grid)
			if snap:
				p = MapGeo.snap_center(p, grid, maxf(1.0, size))
			var key := Vector2i(p.round())
			if seen.has(key) or bounds.has_area() and not bounds.has_point(p):
				continue
			seen[key] = true
			# (rows fill up from left to right where two places are equally far)
			out.append([MapGeo.to_ground(p, grid).distance_to(ground) + float(x + y * 2) * 0.001 * cell, p])
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return out.map(func(a: Array) -> Vector2: return a[1])


static func _meet(a: Vector2, ha: float, b: Vector2, hb: float) -> bool:
	var reach := (ha + hb) * 0.92
	return absf(a.x - b.x) < reach and absf(a.y - b.y) < reach
