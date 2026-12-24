class_name GroundMap
extends RefCounted
## What is the ground at a place of a map? Asked at every step of a walking figure (PlaySteps), so it is fast: a few hits
## and one texel, nothing is loaded twice. Static, main thread.
##
##   GroundMap.at(view, map_pos) -> key of GroundKinds, "" = not known
##   GroundMap.info(view, map_pos) -> {"key", "from": "path" | "shape" | "water" | "object" | "cave" | "terrain" | "image" | "default" | "weather" | "",
##     "under": only for "weather": the ground below it}
##   GroundMap.sounding(info) -> the key whose steps are heard there
##
## The answer is the topmost surface somebody stands ON, in the order it is drawn: sub-layers top → bottom, in each one
## roads / floor shapes / water, objects whose picture has a ground set by hand (a bridge), painted cave floor and
## terrain, then prepared pictures (MapPrep.load_ground, in the picture's pose). What is hidden, GM-only or overhead does not count, and
## what has no known ground (a hedge texture nobody gave one) lets the next one below answer. Last the map's own ground:
## doc.environment.ground (a key; no default key in Model.map, so old map files do not change; per level like all of
## environment). The view shows one level at a time, so the answer is that of the shown level.
##
## WEATHER  set weather_ground = func(view: MapView, map_pos: Vector2, key: String) -> String: it gets the answer and
##   returns what counts (snow cover outdoors → "snow", else `key`). Reset it to Callable() when the weather ends.

static var weather_ground := Callable()

const MAX_MASKS := 6
## What is more transparent than this is no floor.
const MIN_OPACITY := 0.35

## How long the list of the objects that are floors is used (ms): placing one while somebody walks is noticed a moment later.
const FLOORS_MS := 1000

static var _masks: Dictionary = {}       # picture id -> {ws, base, keys: {number: key}, data: the RGB8 mask, size}
static var _hand: Dictionary = {}        # library id -> the ground set by hand ("" = none)
static var _hand_rev := 0
static var _floors: Dictionary = {}      # object layer (instance id) -> {n: children, at: ms, rev, list: the MapObjects with a ground}


## MapPrep.forget() hands it on: the entry was saved or is gone ("" = all entries).
static func forget(id: String = "") -> void:
	if id.is_empty():
		_masks.clear()
		_hand.clear()
		_floors.clear()
	else:
		_masks.erase(id)
		if not _hand.erase(id):
			return
	_hand_rev += 1


static func at(view: MapView, map_pos: Vector2) -> String:
	return str(info(view, map_pos)["key"])


static func info(view: MapView, map_pos: Vector2) -> Dictionary:
	if view == null or view.get_map().is_empty():
		return {"key": "", "from": ""}
	var r := _drawn(view, map_pos)
	if r.is_empty():
		var key := map_ground(view.get_map())
		r = {"key": key, "from": "default" if not key.is_empty() else ""}
	if weather_ground.is_valid():
		var w := str(weather_ground.call(view, map_pos, r["key"]))
		if w != str(r["key"]):
			r = {"key": w, "from": "weather", "under": r["key"]}
	return r


## Snow lies there but the app and the GM have no steps on snow: the ground below is heard. (Sounds that the GM switched off
## stay off.)
static func sounding(r: Dictionary) -> String:
	var key := str(r["key"])
	var under := str(r.get("under", ""))
	return under if not under.is_empty() and not GroundKinds.knows_sounds(key) and GroundKinds.has_sounds(under) else key


## The ground of the whole map (its shown level) where nothing else is known; "" = not set.
static func map_ground(doc: Dictionary) -> String:
	var env: Variant = doc.get("environment")
	return str((env as Dictionary).get("ground", "")) if env is Dictionary else ""


static func set_map_ground(doc: Dictionary, key: String) -> void:
	if not (doc.get("environment") is Dictionary):
		doc["environment"] = {}
	if key.is_empty():
		(doc["environment"] as Dictionary).erase("ground")
	else:
		doc["environment"]["ground"] = key


static func _drawn(view: MapView, pos: Vector2) -> Dictionary:
	var doc := view.get_map()
	for i in range(view._layer_order.size() - 1, -1, -1):
		var layer: Dictionary = view._layers[view._layer_order[i]]
		var l: Dictionary = layer["data"]
		if str(layer["band"]) == "overhead" or not bool(l.get("visible", true)) or bool(l.get("gm_only", false)) \
				or not MapLayers.frame_visible(doc, MapLayers.layer_frame(l)):
			continue
		var key := ""
		var floors := _floors_of(layer["obj"])
		for k in range(floors.size() - 1, -1, -1):
			var at: Variant = floors[k]
			if not is_instance_valid(at):
				continue
			var o: MapObject = at
			if not o.visible or bool(o.data.get("gm_only", false)):
				continue
			key = _by_hand(str(o.data.get("asset_id", "")))
			if not key.is_empty() and o.contains(pos):
				return {"key": key, "from": "object"}
		var kids := (layer["flat"] as Node).get_children()
		for k in range(kids.size() - 1, -1, -1):
			var n := kids[k] as MapDecor
			if n == null or not n.visible or bool(n.data.get("gm_only", false)) or Store.f(n.data.get("opacity", 1.0), 1.0) < MIN_OPACITY or not n.contains(pos):
				continue
			key = str(GroundKinds.WATERS.get(str(n.data.get("preset", "water")), "water")) if n.kind == "water" else GroundKinds.of_source(n.data)
			if not key.is_empty():
				return {"key": key, "from": n.kind}
		if view._ground_extra.get_parent() == layer["node"]:
			key = _cave(view.cave, pos)
			if not key.is_empty():
				return {"key": key, "from": "cave"}
			key = _terrain(view.terrain, pos)
			if not key.is_empty():
				return {"key": key, "from": "terrain"}
		kids = (layer["img"] as Node).get_children()
		for k in range(kids.size() - 1, -1, -1):
			var im := kids[k] as MapImage
			if im == null or not im.visible or bool(im.data.get("gm_only", false)) or Store.f(im.data.get("opacity", 1.0), 1.0) < MIN_OPACITY:
				continue
			key = _picture(im.data, pos)
			if not key.is_empty():
				return {"key": key, "from": "image"}
	return {}


# ground the GM gave the picture of an object himself; a guess does not count here (a wooden barrel is no floor)
static func _by_hand(id: String) -> String:
	if id.is_empty():
		return ""
	if not _hand.has(id):
		var meta: Variant = Library.get_item(id).get("meta")
		var key := str((meta as Dictionary).get("ground", "")) if meta is Dictionary else ""
		_hand[id] = "" if key == GroundKinds.NONE else key
	return _hand[id]


# the objects of a layer somebody can stand on, in their order: a big map has thousands of others
static func _floors_of(layer: Node) -> Array:
	var c: Dictionary = _floors.get(layer.get_instance_id(), {})
	var now := Time.get_ticks_msec()
	if not c.is_empty() and c["n"] == layer.get_child_count() and c["rev"] == _hand_rev and now - int(c["at"]) < FLOORS_MS:
		return c["list"]
	var list := []
	for n in layer.get_children():
		if n is MapObject and not _by_hand(str((n as MapObject).data.get("asset_id", ""))).is_empty():
			list.append(n)
	if _floors.size() > 64:
		_floors.clear()
	_floors[layer.get_instance_id()] = {"n": layer.get_child_count(), "at": now, "rev": _hand_rev, "list": list}
	return list


static func _terrain(t: MapTerrain, pos: Vector2) -> String:
	if t == null or not t.visible or not t.is_configured() or not Rect2(Vector2.ZERO, t.map_size).has_point(pos):
		return ""
	var slot := t.dominant_at(pos)
	var src: Variant = t.settings.get("base")
	if slot > 0:
		var slots: Variant = t.settings.get("slots")
		src = slots[slot - 1] if slots is Array and slot <= (slots as Array).size() else null
	return GroundKinds.of_source(src) if src is Dictionary and MapTextures.has_source(src) else ""


static func _cave(c: MapCave, pos: Vector2) -> String:
	if c == null or not c.visible or not c.is_configured() or not Rect2(Vector2.ZERO, c.map_size).has_point(pos) or not c.is_open(pos):
		return ""
	var src: Variant = c.settings.get("floor")
	return GroundKinds.of_source(src) if src is Dictionary and MapTextures.has_source(src) else ""


## The ground a prepared picture has at a place; img = the placed picture (Model.map_image).
static func _picture(img: Dictionary, pos: Vector2) -> String:
	var id := str(img.get("asset_id", ""))
	var item := Library.get_item(id)
	if not MapPrep.has_ground(item):
		return ""
	var orig := MapPrep.orig_size(item)
	if orig.x <= 0.0 or orig.y <= 0.0:
		return ""
	var p := MapFit.xform(img, orig).affine_inverse() * pos
	if p.x < 0.0 or p.y < 0.0 or p.x >= orig.x or p.y >= orig.y:
		return ""
	return ground_in(item, p)


## The same at a place of the picture itself (original px).
static func ground_in(item: Dictionary, p: Vector2) -> String:
	var m := _mask(item)
	var data: PackedByteArray = m["data"]
	if not data.is_empty():
		var s: Vector2i = m["size"]
		var t := Vector2i(p * Vector2(s) / MapPrep.orig_size(item)).clamp(Vector2i.ZERO, s - Vector2i.ONE)
		var i := (t.y * s.x + t.x) * 3
		var n := data[i]
		if n > 0 and data[i + 1] < 128 and (m["keys"] as Dictionary).has(n):
			return m["keys"][n]
	return m["base"]


static func _mask(item: Dictionary) -> Dictionary:
	var id := str(item.get("id", ""))
	var ws := App.ws()
	var c: Dictionary = _masks.get(id, {})
	if not c.is_empty() and c["ws"] == ws:           # (every save drops it: forget)
		return c
	var g := MapPrep.load_ground(id)
	c = {"ws": ws, "base": str(g.get("base", "")), "keys": {}, "data": PackedByteArray(), "size": Vector2i.ZERO}
	for r: Dictionary in g.get("table", []):
		c["keys"][int(r["id"])] = str(r["key"])
	var im: Image = g.get("mask")
	if im != null:
		c["size"] = im.get_size()
		c["data"] = im.get_data()
	_masks.erase(id)
	_masks[id] = c
	if _masks.size() > MAX_MASKS:
		_masks.erase(_masks.keys()[0])
	return c


## The library picture somebody would have to prepare so that the ground at this place is known: the topmost shown map picture
## there; "" = none.
static func picture_at(view: MapView, pos: Vector2) -> String:
	if view == null or view.get_map().is_empty():
		return ""
	for i in range(view._layer_order.size() - 1, -1, -1):
		var kids := (view._layers[view._layer_order[i]]["img"] as Node).get_children()
		for k in range(kids.size() - 1, -1, -1):
			var im := kids[k] as MapImage
			if im == null or not im.is_visible_in_tree() or bool(im.data.get("gm_only", false)):
				continue
			var item := Library.get_item(str(im.data.get("asset_id", "")))
			var orig := MapPrep.orig_size(item)
			if orig.x > 0.0 and orig.y > 0.0 and Rect2(Vector2.ZERO, orig).has_point(MapFit.xform(im.data, orig).affine_inverse() * pos):
				return str(item["id"])
	return ""


## Read the masks of the shown pictures now – called when a walk starts, not at its first step.
static func warm_up(view: MapView) -> void:
	for im: Variant in view.get_map().get("images", []):
		if im is Dictionary:
			var item := Library.get_item(str((im as Dictionary).get("asset_id", "")))
			if MapPrep.has_ground(item):
				_mask(item)
