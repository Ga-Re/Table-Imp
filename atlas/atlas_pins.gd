class_name AtlasPins
extends RefCounted
## Which places of a map have room at the present zoom, as on a street map: large ones first (WorldPrefs.rank), a small one
## too close to another becomes a dot or stays away until the map is zoomed in, a name that would run into another is left
## out. Works in pixels of the whole picture, so moving the map changes nothing.

const FULL := 0
const PLAIN := 1                         # pin without its name
const DOT := 2
const HIDDEN := 3
const SPACE := [0.0, 0.15, 0.6, 1.3]     # free room around a pin by rank, in pin radii


## places: what is there for the viewer. style: "all" | "dot" | "hide". extent: size of the whole picture in pixels, r: radius
## of a pin, text_size(name) -> Vector2 of a name (zero = names are not shown). -> {place id: FULL | PLAIN | DOT | HIDDEN}
static func arrange(places: Array, style: String, extent: Vector2, r: float, text_size: Callable) -> Dictionary:
	var out := {}
	if style == "all":
		for p: Dictionary in places:
			out[str(p["id"])] = FULL
		return out
	var order: Array = []
	for i in places.size():
		order.append([WorldPrefs.rank(places[i]), i])
	order.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or a[0] == b[0] and a[1] < b[1])
	var taken := {}                          # cell -> [Rect2]
	var cell := maxf(8.0, r * 5.0)
	var kept: Array = []
	for e: Array in order:
		var p: Dictionary = places[e[1]]
		var at := Store.v2(p["pos"]) * extent
		var pin := Rect2(at - Vector2.ONE * r, Vector2.ONE * r * 2.0)
		if int(e[0]) > 0 and _hits(taken, cell, pin.grow(r * float(SPACE[int(e[0])]))):
			out[str(p["id"])] = DOT if style == "dot" else HIDDEN
			continue
		_take(taken, cell, pin)
		kept.append([p, at])
		out[str(p["id"])] = FULL
	# the names only take room that no pin needs
	for k: Array in kept:
		var size: Vector2 = text_size.call(str(k[0]["name"]))
		if size.x <= 0.0:
			continue
		var name := Rect2((k[1] as Vector2) + Vector2(-size.x * 0.5, r * 1.2), size)
		if WorldPrefs.rank(k[0]) > 0 and _hits(taken, cell, name):
			out[str(k[0]["id"])] = PLAIN
		else:
			_take(taken, cell, name)
	return out


static func _cells(cell: float, box: Rect2) -> Rect2i:
	var a := Vector2i((box.position / cell).floor())
	return Rect2i(a, Vector2i((box.end / cell).floor()) - a + Vector2i.ONE)


static func _hits(taken: Dictionary, cell: float, box: Rect2) -> bool:
	var c := _cells(cell, box)
	for x in range(c.position.x, c.end.x):
		for y in range(c.position.y, c.end.y):
			for t: Rect2 in taken.get(Vector2i(x, y), []):
				if t.intersects(box):
					return true
	return false


static func _take(taken: Dictionary, cell: float, box: Rect2) -> void:
	var c := _cells(cell, box)
	for x in range(c.position.x, c.end.x):
		for y in range(c.position.y, c.end.y):
			if not taken.has(Vector2i(x, y)):
				taken[Vector2i(x, y)] = []
			(taken[Vector2i(x, y)] as Array).append(box)
