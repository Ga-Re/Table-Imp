class_name RemoteAtlas
extends RefCounted
## World maps on the players' phones. A map is there when the GM has released it (switch "On the players' phones", map.phones),
## also while the TV shows something else. A phone gets exactly what the player display would show of it:
##   view()     known places, rumours as "?" (no name), the party, the trail – never unknown places, descriptions, notes or rolls
##   picture()  the map with the veil and the released regions and routes ALREADY DRAWN IN. The bare picture never leaves the app:
##              what is covered is not in the file. Not available = no picture, never an uncovered one.

const MAX_PX := 2048

static var _held: Dictionary = {}        # "cid/map" -> view before the journey that is being shown right now
static var _revs: Dictionary = {}        # "cid/map" -> [what the picture shows, its revision]


## Campaign whose maps this device may see ("" = none): the running one; a character link also outside of a game its own.
static func campaign_for(character_id: String, role: String) -> String:
	var running := RemoteApi.running_campaign_id()
	if role == "party":
		return running
	if role != "player" or character_id.is_empty():
		return ""
	if RemoteApi.in_running_campaign(character_id):
		return running
	for c in Campaigns.list_campaigns():
		if (c.get("character_ids", []) as Array).has(character_id) and not released(str(c["id"])).is_empty():
			return str(c["id"])
	return ""


static func released(cid: String) -> Array:
	if cid.is_empty() or not CampaignSettings.module_on(cid, "atlas"):
		return []
	var world := str(WorldPrefs.of(cid, "players")["maps"])       # the world can decide for all its campaigns
	if not world.is_empty():
		return Atlas.maps(cid) if world == "on" else []
	return Atlas.maps(cid).filter(func(m: Dictionary) -> bool: return bool(m.get("phones", false)))


static func state(character_id: String, role: String) -> Dictionary:
	var cid := campaign_for(character_id, role)
	return {"orders": RemoteTown.orders(cid, character_id), "can_mark": not character_id.is_empty(), "maps": released(cid).map(func(m: Dictionary) -> Dictionary:
		var v := view(cid, m).duplicate()
		v["marks"] = RemoteTown.marks(cid, str(m["id"]), character_id)
		return v)}


static func view(cid: String, m: Dictionary) -> Dictionary:
	var id := str(m["id"])
	var key := "%s/%s" % [cid, id]
	if AtlasWalk.is_walking(cid, id) and _held.has(key):
		return _held[key]                    # the TV still shows the walk: the phones do not run ahead
	var st := Atlas.state(cid)
	var look := WorldPrefs.look(cid, m, true)
	var names := bool(look["places"])
	var places: Array = []
	for p: Dictionary in Atlas.places_of(cid, id):
		match Atlas.status(p):
			"known":
				var known := {"x": p["pos"][0], "y": p["pos"][1], "name": str(p["name"]) if names else "", "icon": str(p["icon"]), "color": _color(str(p["color"])), "pic": _pic(str(p["icon_asset"])), "rank": WorldPrefs.rank(p)}
				RemoteTown.add_ways(cid, p, known)
				places.append(known)
			"rumour":
				places.append({"x": p["pos"][0], "y": p["pos"][1], "rumour": true, "rank": WorldPrefs.rank(p)})
	var party: Dictionary = st["party"]
	var trails: Array = []
	if str(m.get("old_trails", "")) == "all":
		for j: Dictionary in AtlasTrip.journeys_of(cid, id):
			if str(j["id"]) != str((st["trail"] as Dictionary).get("journey", "")):
				trails.append({"old": true, "points": j["points"]})
	if str((st["trail"] as Dictionary).get("map_id", "")) == id:
		trails.append({"old": false, "points": st["trail"]["points"]})
	var out := {"id": id, "name": str(m["name"]), "rev": revision(cid, m), "aspect": snappedf(Atlas.aspect(m), 0.0001), "places": places, "trails": trails,
		"party": {"x": party["pos"][0], "y": party["pos"][1], "at_place": not str(party.get("place_id", "")).is_empty(), "pic": _pic(str(st["party_asset"]))} if str(party.get("map_id", "")) == id else {},
		"label": str(AtlasTrip.of(cid)["label"]) if AtlasTrip.is_on(cid, id) else "", "pins": look["pins"], "zoom": look["zoom"],
		"areas": RemoteTown.areas(cid, id), "up": RemoteTown.up(cid, id), "news": RemoteTown.news(cid, id), "groups": _groups(cid, id)}
	_held[key] = out
	return out


## The parts of the party that go their own way on this map.
static func _groups(cid: String, map_id: String) -> Array:
	return AtlasStroll.groups(cid).filter(func(g: Dictionary) -> bool: return str(g["map_id"]) == map_id).map(func(g: Dictionary) -> Dictionary:
		return {"x": g["pos"][0], "y": g["pos"][1], "name": AtlasStroll.names(cid, str(g["id"]))})


static func _color(c: String) -> String:
	return "#" + Color.from_string(c, Color("#e0a84a")).to_html(false)


static func _pic(asset: String) -> String:
	return asset if not asset.is_empty() and Library.has_item(asset) else ""


## Changes when the picture of the map looks different for the players.
static func revision(cid: String, m: Dictionary) -> String:
	var id := str(m["id"])
	var shown := func(list: Array) -> Array: return list.filter(func(r: Dictionary) -> bool: return bool(r["shown"]))
	var what := [m["asset_id"], str(Library.get_item(str(m["asset_id"])).get("updated", "")), AtlasVeil.is_on(m), AtlasVeil.of(m).get("data", "") if AtlasVeil.is_on(m) else "",
		shown.call(AtlasLand.regions_of(cid, id)), shown.call(AtlasLand.routes_of(cid, id)), WorldPrefs.look(cid, m, true)]
	# asked for with every push to every phone: the text and its checksum are made only when something differs
	var key := "%s/%s" % [cid, id]
	var last: Array = _revs.get(key, [])
	if last.is_empty() or last[0] != what:
		last = [what.duplicate(true), str(what).md5_text().left(12)]
		_revs[key] = last
	return last[1]


## The map a device asks for, {} = it may not have it.
static func allowed_map(map_id: String, character_id: String, role: String) -> Dictionary:
	for m: Dictionary in released(campaign_for(character_id, role)):
		if str(m["id"]) == map_id:
			return m
	return {}


## An own picture of a visible place or of the party.
static func allowed_picture(asset: String, character_id: String, role: String) -> bool:
	if asset.is_empty():
		return false
	if _pic(asset).is_empty():
		return false
	var cid := campaign_for(character_id, role)
	for m: Dictionary in released(cid):
		var id := str(m["id"])
		if AtlasWalk.is_walking(cid, id):            # view() holds back what the TV has not shown yet
			var v := view(cid, m)
			if str((v["party"] as Dictionary).get("pic", "")) == asset or (v["places"] as Array).any(func(p: Dictionary) -> bool: return str(p.get("pic", "")) == asset):
				return true
			continue
		var st := Atlas.state(cid)
		if str(st["party_asset"]) == asset and str((st["party"] as Dictionary).get("map_id", "")) == id:
			return true
		if Atlas.places_of(cid, id).any(func(p: Dictionary) -> bool: return str(p["icon_asset"]) == asset and Atlas.status(p) == "known"):
			return true
	return false

# ================================================================ picture

## The map as the players may see it; null = not available. host: a node in the tree.
static func picture(host: Node, cid: String, m: Dictionary) -> Image:
	if App.is_headless():
		return _plain(cid, m)
	while AtlasWalk.is_walking(cid, str(m["id"])):          # the veil is still being lifted on the TV
		await host.get_tree().process_frame
	AtlasWalk.tick()
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.size = Vector2i(64, 64)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	host.add_child(vp)
	var cv := AtlasCanvas.new()
	cv.player = true
	cv.bare = true
	vp.add_child(cv)
	cv.show_map(cid, str(m["id"]))
	var tree := host.get_tree()
	var since := Time.get_ticks_msec()
	while is_instance_valid(cv) and not cv.is_sharp() and Time.get_ticks_msec() - since < 12000:
		await tree.process_frame
	if not is_instance_valid(cv) or not cv.has_picture():
		if is_instance_valid(vp):
			vp.queue_free()
		return null
	var t := cv.picture_size()
	var size := (t * minf(1.0, MAX_PX / maxf(t.x, t.y))).round().max(Vector2.ONE)
	vp.size = Vector2i(size)
	cv.size = size
	cv.pin_scale = maxf(size.x, size.y) / 1100.0 / maxf(0.01, UI.scale)
	cv.queue_redraw()
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	App.set_continuous("remote_atlas", true)
	for i in 4:
		await RenderingServer.frame_post_draw
	App.set_continuous("remote_atlas", false)
	var img := vp.get_texture().get_image() if is_instance_valid(vp) else null
	if is_instance_valid(vp):
		vp.queue_free()
	return img


## Without a renderer (headless): picture and veil, no regions.
static func _plain(cid: String, m: Dictionary) -> Image:
	var path := Library.file_path(str(m["asset_id"])) if Library.has_item(str(m["asset_id"])) else ""
	var img := LibImport.load_image(path) if not path.is_empty() else null
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	LibImport.fit_image(img, MAX_PX)
	if AtlasVeil.is_on(m):
		var mask: Image = AtlasVeil.mask(cid, m)
		var cover := Image.create(mask.get_width(), mask.get_height(), false, Image.FORMAT_RGBA8)
		for y in mask.get_height():
			for x in mask.get_width():
				cover.set_pixel(x, y, Color(0.72, 0.67, 0.55, 1.0 - smoothstep(0.4, 0.6, mask.get_pixel(x, y).r)))
		cover.resize(img.get_width(), img.get_height(), Image.INTERPOLATE_BILINEAR)
		img.blend_rect(cover, Rect2i(Vector2i.ZERO, cover.get_size()), Vector2i.ZERO)
	return img
