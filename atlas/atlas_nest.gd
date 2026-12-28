class_name AtlasNest
extends RefCounted
## Maps inside maps: a place or a region can have maps of its own (a region its country, a town its streets, a tavern its
## taproom), one or several levels ("Upper town", "Sewers", "Cellar").
##   thing.submap_id = the first one, thing.level_name = its name ("" = the name of the thing),
##   thing.levels = [{map_id, name}] = the others.
## A wiki page can stand on several maps (a town on the world map and on the map of its region): `siblings`. They share name,
## text and what the players know (Atlas._push_pages), and the maps of one of them belong to all.
##   owner(cid, map_id)   whose map this is; path() the way down to it; missing() what the larger map shows here and this one lacks

const MAX_DEPTH := 12


## [{map_id, name}] of a thing, the first level first (only maps that exist).
static func maps_of(cid: String, thing: Dictionary) -> Array:
	var out := _own_maps(thing)
	for s: Dictionary in siblings(cid, thing):
		for l: Dictionary in _own_maps(s):
			if not out.any(func(o: Dictionary) -> bool: return o["map_id"] == l["map_id"]):
				out.append(l)
	return out.filter(func(l: Dictionary) -> bool: return not Atlas.get_map(cid, str(l["map_id"])).is_empty())


static func _own_maps(thing: Dictionary) -> Array:
	var out: Array = []
	if not str(thing.get("submap_id", "")).is_empty():
		out.append({"map_id": str(thing["submap_id"]), "name": str(thing.get("level_name", ""))})
	for l: Variant in (thing["levels"] if thing.get("levels") is Array else []):
		if l is Dictionary and not str((l as Dictionary).get("map_id", "")).is_empty():
			out.append({"map_id": str(l["map_id"]), "name": str(l.get("name", ""))})
	return out


static func leads_to(thing: Dictionary, map_id: String) -> bool:
	return not map_id.is_empty() and str(thing.get("map_id", "")) != map_id and _own_maps(thing).any(func(l: Dictionary) -> bool: return l["map_id"] == map_id)


## The first map of a thing ("" = none).
static func detail(cid: String, thing: Dictionary) -> String:
	if thing.is_empty():
		return ""
	var all := maps_of(cid, thing)
	return str(all[0]["map_id"]) if not all.is_empty() else ""


## {id: true} of every place and region that has a map of its own (for drawing: one pass over all).
static func with_maps(cid: String) -> Dictionary:
	var there := {}
	for m: Dictionary in Atlas.maps(cid):
		there[str(m["id"])] = true
	var all := Atlas.paged(Atlas.state(cid))
	var pages := {}
	var out := {}
	for t: Dictionary in all:
		if _own_maps(t).any(func(l: Dictionary) -> bool: return there.has(l["map_id"])):
			out[str(t["id"])] = true
			if not str(t.get("page_id", "")).is_empty():
				pages[str(t["page_id"])] = true
	for t: Dictionary in all:
		if pages.has(str(t.get("page_id", ""))):
			out[str(t["id"])] = true
	return out


## A place or a region by its id ({} = gone; a route is none).
static func thing(cid: String, id: String) -> Dictionary:
	var p := Atlas.get_place(cid, id)
	if p.is_empty():
		p = AtlasLand.get_shape(cid, id)
	return p if p.has("page_id") or p.has("submap_id") else {}


## The same wiki page on other maps.
static func siblings(cid: String, of: Dictionary) -> Array:
	return siblings_in(Atlas.state(cid), of)


static func siblings_in(st: Dictionary, of: Dictionary) -> Array:
	var pid := str(of.get("page_id", ""))
	return Atlas.paged(st).filter(func(p: Dictionary) -> bool: return str(p.get("page_id", "")) == pid and str(p["id"]) != str(of["id"])) if not pid.is_empty() else []

# ================================================================ the way up

## The place or region whose map this is ({} = a map of its own). When a town stands on two maps, the one further down counts.
static func owner(cid: String, map_id: String) -> Dictionary:
	return owner_in(Atlas.state(cid), map_id)


static func owner_in(st: Dictionary, map_id: String) -> Dictionary:
	var best := {}
	var deep := -1
	for p: Dictionary in Atlas.paged(st):
		if leads_to(p, map_id):
			var d := depth_in(st, str(p["map_id"]), [map_id])
			if d > deep:
				best = p
				deep = d
	return best


## How many maps lie above a map. Maps can lead to each other: `seen` stops that.
static func depth_in(st: Dictionary, map_id: String, seen: Array = []) -> int:
	if seen.has(map_id) or seen.size() > MAX_DEPTH:
		return -1 if seen.has(map_id) else 0
	var best := 0
	for p: Dictionary in Atlas.paged(st):
		if leads_to(p, map_id):
			best = maxi(best, 1 + depth_in(st, str(p["map_id"]), seen + [map_id]))
	return best


## From the top map down to this one: [{map_id, title, thing (id of what it shows, "" = the top one)}].
static func path(cid: String, map_id: String) -> Array:
	var out: Array = []
	var at := map_id
	while out.size() < MAX_DEPTH and not out.any(func(e: Dictionary) -> bool: return e["map_id"] == at):
		var m := Atlas.get_map(cid, at)
		if m.is_empty():
			break
		var up := owner(cid, at)
		out.push_front({"map_id": at, "title": str(m["name"]) if up.is_empty() else str(up["name"]), "thing": str(up.get("id", ""))})
		if up.is_empty():
			break
		at = str(up["map_id"])
	return out

# ================================================================ changes (each saves)

static func add_map(cid: String, id: String, map_id: String, name: String = "") -> void:
	var t := thing(cid, id)
	if t.is_empty() or map_id.is_empty() or str(t["map_id"]) == map_id or maps_of(cid, t).any(func(l: Dictionary) -> bool: return l["map_id"] == map_id):
		return
	if str(t["submap_id"]).is_empty():
		t["submap_id"] = map_id
		t["level_name"] = name.strip_edges()
	else:
		(t["levels"] as Array).append({"map_id": map_id, "name": name.strip_edges()})
	Atlas.save(cid)


static func rename_level(cid: String, id: String, map_id: String, name: String) -> void:
	for t: Dictionary in _with_siblings(cid, id):
		if str(t["submap_id"]) == map_id:
			t["level_name"] = name.strip_edges()
		for l: Dictionary in t["levels"]:
			if str(l["map_id"]) == map_id:
				l["name"] = name.strip_edges()
	Atlas.save(cid)


## The map stays, it only belongs to nothing any more.
static func unlink(cid: String, id: String, map_id: String) -> void:
	for t: Dictionary in _with_siblings(cid, id):
		unlink_from(t, map_id)
	Atlas.save(cid)


## The next level takes the place of the first one.
static func unlink_from(t: Dictionary, map_id: String) -> void:
	t["levels"] = (t["levels"] as Array).filter(func(l: Dictionary) -> bool: return str(l["map_id"]) != map_id)
	if str(t["submap_id"]) == map_id:
		var next: Variant = (t["levels"] as Array).pop_front()
		t["submap_id"] = str(next["map_id"]) if next is Dictionary else ""
		t["level_name"] = str(next["name"]) if next is Dictionary else ""


static func _with_siblings(cid: String, id: String) -> Array:
	var t := thing(cid, id)
	return [t] + siblings(cid, t) if not t.is_empty() else []


static func clean(t: Dictionary, map_ids: Dictionary) -> void:
	var out: Array = []
	for l: Variant in (t["levels"] if t.get("levels") is Array else []):
		if l is Dictionary and map_ids.has(str((l as Dictionary).get("map_id", ""))):
			out.append({"map_id": str(l["map_id"]), "name": str(l.get("name", ""))})
	t["levels"] = out

# ================================================================ larger map -> map of a region

## What lies in the region on the larger map and is not on this map yet: [place or region].
static func missing(cid: String, map_id: String) -> Array:
	var up := owner(cid, map_id)
	if up.is_empty() or not AtlasLand.is_region(up):
		return []
	var on := {}
	for l: Dictionary in maps_of(cid, up):
		for p: Dictionary in Atlas.places_of(cid, str(l["map_id"])) + AtlasLand.regions_of(cid, str(l["map_id"])):
			on[str(p["page_id"])] = true
	var there := AtlasHome.inside(cid, up)
	return ((there["places"] as Array) + (there["regions"] as Array)).filter(func(p: Dictionary) -> bool: return not str(p["page_id"]).is_empty() and not on.has(str(p["page_id"])))


## Puts something of the larger map on this one too (the same wiki page).
static func take(cid: String, id: String, map_id: String, pos: Vector2) -> Dictionary:
	var from := Atlas.get_place(cid, id)
	if from.is_empty():
		return {}
	var p := from.duplicate(true)
	p.merge({"id": Store.new_id(), "map_id": map_id, "pos": Atlas._pos(pos), "submap_id": "", "level_name": "", "levels": []}, true)
	(Atlas.state(cid)["places"] as Array).append(p)
	Atlas.save(cid)
	return p

# ================================================================ zooming in

## What the view has been zoomed into and has a map of its own ("" = nothing): a place near the pointer, or the region that
## fills the view.
## From when on: WorldPrefs map_look.dive_at (zoom, 1 = the whole map) and .dive_fill (part of the view a region covers).
static func under(cv: AtlasCanvas, at: Vector2) -> String:
	var look := WorldPrefs.of(cv.cid, "map_look")
	if cv._zoom >= Store.f(look["dive_at"], 4.0) - 0.001:
		var best := ""
		var d := float(UI.s(120))
		for p: Dictionary in Atlas.places_of(cv.cid, cv.map_id):
			var dist := cv.to_screen(Store.v2(p["pos"])).distance_to(at)
			if dist < d and cv.nested().has(str(p["id"])):
				d = dist
				best = str(p["id"])
		if not best.is_empty():
			return best
	var seen := cv.visible_section()
	for r: Dictionary in AtlasLand.regions_around(cv.cid, cv.map_id, seen.get_center()):
		if not cv.nested().has(str(r["id"])):
			continue
		if fills(r, seen) >= Store.f(look["dive_fill"], 0.8) - 0.001:
			return str(r["id"])
	return ""


## How much of a section of the map the frame of a region covers (0 – 1).
static func fills(r: Dictionary, seen: Rect2) -> float:
	var box := Rect2(Store.v2(r["points"][0]), Vector2.ZERO)
	for v in AtlasLand.unpack(r["points"]):
		box = box.expand(v)
	return box.intersection(seen).get_area() / seen.get_area() if seen.has_area() else 0.0
