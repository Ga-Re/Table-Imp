class_name AtlasHome
extends RefCounted
## Where places and regions of the world maps lie, and the field "Lies in" (located_in) of their wiki pages.
##   a place lies in the smallest region around it, else in the place or region whose own map it is on (AtlasNest);
##   a region lies in the smallest larger region around it, else in the place or region whose own map it is on.
##   What stands on several maps lies where the map furthest down says.
## settle() keeps the field in step when something moves, a border changes or a region goes. `lies` ({page id: page id of its
## parent}, kept in the world file) is what the maps wrote last: a field that says something else was set by the GM and stays.

const INSIDE := 0.8                      # so much of its corners a region must have in another one to lie in it


## {page id: page id it lies in ("" = nowhere)} for everything on the maps of a state (or of a world file).
static func homes(st: Dictionary) -> Dictionary:
	var by_map := {}                     # map id -> [[region, points, area]], the smallest first
	for r: Dictionary in st.get("regions", []):
		(by_map.get_or_add(str(r["map_id"]), []) as Array).append([r, AtlasLand.unpack(r["points"]), AtlasLand.area(r)])
	for list: Array in by_map.values():
		list.sort_custom(func(a: Array, b: Array) -> bool: return a[2] < b[2])
	var up := {}                         # map id -> page of the place or region it shows
	var deep := {}                       # map id -> maps above it
	for m: Dictionary in st.get("maps", []):
		var owner := AtlasNest.owner_in(st, str(m["id"]))
		deep[str(m["id"])] = AtlasNest.depth_in(st, str(m["id"])) if not owner.is_empty() else 0
		if not owner.is_empty():
			up[str(m["id"])] = _page(owner)
	var deepest := func(a: Dictionary, b: Dictionary) -> bool: return int(deep.get(str(a["map_id"]), 0)) > int(deep.get(str(b["map_id"]), 0))
	var out := {}
	var places: Array = (st.get("places", []) as Array).duplicate()
	places.sort_custom(deepest)
	for p: Dictionary in places:
		var own := _page(p)
		if own.is_empty() or out.has(own):
			continue
		var at := Store.v2(p["pos"])
		var home := ""
		for e: Array in by_map.get(str(p["map_id"]), []):
			if _page(e[0]) != own and Geometry2D.is_point_in_polygon(at, e[1]):
				home = _page(e[0])
				break
		out[own] = home if not home.is_empty() else str(up.get(str(p["map_id"]), ""))
	var order := by_map.keys()
	order.sort_custom(func(a: String, b: String) -> bool: return int(deep.get(a, 0)) > int(deep.get(b, 0)))
	for map_id: String in order:
		var list: Array = by_map[map_id]
		for i in list.size():
			var own := _page(list[i][0])
			if own.is_empty() or out.has(own):
				continue
			var home := ""
			for j in range(i + 1, list.size()):
				if _inside(list[i][1], list[j][1]):
					home = _page(list[j][0])
					break
			out[own] = home if not home.is_empty() else str(up.get(map_id, ""))
	for own: String in out:              # maps can lead to each other: nothing lies in itself
		var at := str(out[own])
		var n := 0
		while not at.is_empty() and at != own and n < 30:
			at = str(out.get(at, ""))
			n += 1
		if at == own or n >= 30:
			out[own] = ""
	return out


static func _page(thing: Dictionary) -> String:
	return str(thing.get("page_id", ""))


static func _inside(small: PackedVector2Array, big: PackedVector2Array) -> bool:
	var n := 0
	for v in small:
		if Geometry2D.is_point_in_polygon(v, big):
			n += 1
	return n >= ceili(small.size() * INSIDE)


## Brings "Lies in" of the pages in step with the maps; changes `lies`.
static func settle(wid: String, st: Dictionary, lies: Dictionary) -> void:
	var now := homes(st)
	for pid: String in now:
		var want := str(now[pid])
		var old := str(lies.get(pid, ""))
		if want == old:
			continue
		var n := Notes.get_note(pid)
		if n.is_empty():
			continue
		var v: Variant = (n.get("extra", {}) as Dictionary).get("located_in")
		var links: Array = v if v is Array else ([v] if v is String and not str(v).is_empty() else [])
		var mine := links.filter(func(l: Variant) -> bool: return not old.is_empty() and Wiki.find(wid, Wiki._title_of_link(str(l))) == old)
		if links.is_empty() or not mine.is_empty():
			if not mine.is_empty():
				if v is String:
					n["extra"]["located_in"] = [v]
				Wiki.remove_link(n, "located_in", Wiki._title_of_link(str(mine[0])), false)
			if not want.is_empty():
				Wiki.add_link(n, "located_in", want, false)
			Notes.save_note(n)
		if want.is_empty():
			lies.erase(pid)
		else:
			lies[pid] = want


## The places and smaller regions in a region, by name.
static func inside(cid: String, region: Dictionary) -> Dictionary:
	var map_id := str(region["map_id"])
	var points := AtlasLand.unpack(region["points"])
	var by_name := func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0
	var places := Atlas.places_of(cid, map_id).filter(func(p: Dictionary) -> bool: return Geometry2D.is_point_in_polygon(Store.v2(p["pos"]), points))
	var size := AtlasLand.area(region)
	var regions := AtlasLand.regions_of(cid, map_id).filter(func(r: Dictionary) -> bool:
		return str(r["id"]) != str(region["id"]) and AtlasLand.area(r) < size and _inside(AtlasLand.unpack(r["points"]), points))
	places.sort_custom(by_name)
	regions.sort_custom(by_name)
	return {"places": places, "regions": regions}


## Wiki pages of places and regions that are on no map yet: [light entry]. parent: only those that lie in this page.
static func unplaced(cid: String, parent: String = "") -> Array:
	var wid := Atlas.world_of(cid)
	if wid.is_empty():
		return []
	var on := {}
	for t: Dictionary in Atlas.paged(Atlas.state(cid)):
		on[_page(t)] = true
	return Wiki.pages(wid, "place").filter(func(n: Dictionary) -> bool:
		return not on.has(str(n["id"])) and (parent.is_empty() or Wiki.find(wid, Wiki.parent_title(n)) == parent and not Wiki.parent_title(n).is_empty()))
