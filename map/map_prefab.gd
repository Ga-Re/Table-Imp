class_name MapPrefab
extends RefCounted
## Prefabs: a selection of map items saved as a reusable stamp (Model.prefab()).
## Works for every item kind of a map (MapView.ALL_ARRAYS: walls, objects, lights, paths, shapes,
## roofs, labels …). Prefabs are plain JSON files in `<workspace>/prefabs/<id>.json`.
##
##   var pf := MapPrefab.capture(doc, [{kind, id}, …], "Guard room", view.get_cell_px())
##   var id := MapPrefab.save(pf)
##   for e in MapPrefab.instantiate(MapPrefab.load_prefab(id), map_pos, view.get_cell_px()):
##       doc[MapView.ALL_ARRAYS[e.kind]].append(e.data); view.add_item(e.kind, e.data.id)

const DIR := "prefabs"


static func _dir() -> String:
	return App.ws(DIR)


static func _translate(d: Dictionary, delta: Vector2) -> void:
	if d.get("points") is Array:
		var p := Store.points(d["points"])
		for i in p.size():
			p[i] += delta
		d["points"] = Store.points_arr(p)
	elif d.has("pos"):
		d["pos"] = Store.arr(Store.v2(d["pos"]) + delta)


static func _item_bounds(d: Dictionary) -> Rect2:
	if d.get("points") is Array:
		var p := Store.points(d["points"])
		return MapGeo.polygon_bounds(p)
	var pos := Store.v2(d.get("pos", [0, 0]))
	return Rect2(pos, Vector2.ZERO)


## Copy the given items ([{kind, id}]) of a map document into a new prefab. Positions become
## relative to the centre of the selection. cell_px = the map's grid size.
static func capture(doc: Dictionary, items: Array, name: String, cell_px: float) -> Dictionary:
	var pf := Model.prefab(name)
	pf["cell_px"] = cell_px
	var copies: Array = []
	var box := Rect2()
	var first := true
	for e: Variant in items:
		if not (e is Dictionary):
			continue
		var kind := str((e as Dictionary).get("kind", ""))
		var key: String = MapView.ALL_ARRAYS.get(kind, "")
		if key.is_empty():
			continue
		for d: Variant in doc.get(key, []):
			if d is Dictionary and str((d as Dictionary).get("id", "")) == str((e as Dictionary).get("id", "")):
				var c: Dictionary = (d as Dictionary).duplicate(true)
				copies.append([key, c])
				var b := _item_bounds(c)
				box = b if first else box.merge(b)
				first = false
				break
	if first:
		return pf
	var center := box.get_center()
	for pair: Array in copies:
		_translate(pair[1], -center)
		if not (pf["items"] as Dictionary).has(pair[0]):
			pf["items"][pair[0]] = []
		(pf["items"][pair[0]] as Array).append(pair[1])
	pf["size"] = [box.size.x, box.size.y]
	return pf


## Number of items in a prefab.
static func item_count(prefab: Dictionary) -> int:
	var n := 0
	var items: Variant = prefab.get("items", {})
	if items is Dictionary:
		for k: String in items:
			if items[k] is Array:
				n += (items[k] as Array).size()
	return n


## New items for stamping a prefab at `pos` (map px) on a map with `cell_px` px per cell:
## [{kind, data}] with fresh ids (and fresh group ids). opts: rotation (degrees around pos).
static func instantiate(prefab: Dictionary, pos: Vector2, cell_px: float, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var items: Variant = prefab.get("items", {})
	if not (items is Dictionary):
		return out
	var factor := cell_px / maxf(1.0, Store.f(prefab.get("cell_px", 100.0), 100.0))
	var rot := Store.f(opts.get("rotation", 0.0))
	var groups := {}
	for kind: String in MapView.ALL_ARRAYS:
		var key: String = MapView.ALL_ARRAYS[kind]
		if not (items.get(key) is Array):
			continue
		for src: Variant in items[key]:
			if not (src is Dictionary):
				continue
			var d: Dictionary = (src as Dictionary).duplicate(true)
			d["id"] = Store.new_id()
			var g := str(d.get("group", ""))
			if not g.is_empty():
				if not groups.has(g):
					groups[g] = Store.new_id()
				d["group"] = groups[g]
			_transform(kind, d, factor, rot)
			_translate(d, pos)
			out.append({"kind": kind, "data": d})
	return out


static func _transform(kind: String, d: Dictionary, factor: float, rot: float) -> void:
	if MapItems.is_kind(kind):
		if not is_equal_approx(factor, 1.0):
			MapItems.scale(kind, d, Vector2.ZERO, factor)
		if not is_zero_approx(rot):
			MapItems.rotate(kind, d, Vector2.ZERO, rot)
		return
	var xf := Transform2D(deg_to_rad(rot), Vector2.ZERO).scaled(Vector2(factor, factor))
	if d.get("points") is Array:
		var p := Store.points(d["points"])
		for i in p.size():
			p[i] = xf * p[i]
		d["points"] = Store.points_arr(p)
	elif d.has("pos"):
		d["pos"] = Store.arr(xf * Store.v2(d["pos"]))
		if d.has("rotation") and not is_zero_approx(rot):
			d["rotation"] = fposmod(Store.f(d["rotation"]) + rot, 360.0)
		if kind == "image" and not is_equal_approx(factor, 1.0):
			d["scale"] = Store.f(d.get("scale", 1.0), 1.0) * factor

# ================================================================ storage

## Save a prefab into the workspace. Returns its id (existing `id` in the prefab is reused), "" when it could not be
## written yet (Store tells the user and tries again).
static func save(prefab: Dictionary) -> String:
	var id := str(prefab.get("id", ""))
	if id.is_empty():
		id = Store.new_id()
		prefab["id"] = id
	Store.ensure_dir(_dir())
	return id if Store.write_json(_dir().path_join(id + ".json"), prefab, false) else ""


static func load_prefab(id: String) -> Dictionary:
	var data: Variant = Store.read_json(_dir().path_join(id + ".json"))
	if not (data is Dictionary):
		return {}
	return Model.fill(data, Model.prefab())


static func delete(id: String) -> void:
	var path := _dir().path_join(id + ".json")
	if FileAccess.file_exists(path):
		Store.trash(path)


## All saved prefabs, sorted by name: [{id, name, count, size: Vector2 (cells)}].
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in Store.list_files(_dir(), "json"):
		var data: Variant = Store.read_json(_dir().path_join(f))
		if not (data is Dictionary):
			continue
		var d: Dictionary = data
		var cell := maxf(1.0, Store.f(d.get("cell_px", 100.0), 100.0))
		out.append({"id": str(d.get("id", f.get_basename())), "name": str(d.get("name", "")), "count": item_count(d), "size": Store.v2(d.get("size", [0, 0])) / cell})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out
