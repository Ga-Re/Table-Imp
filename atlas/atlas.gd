class_name Atlas
extends RefCounted
## World, region and city maps with places (stage C2). Static data layer, headless-safe.
##
## Since December 2026 the maps belong to the WORLD of the campaign (Wiki), all its campaigns share them:
##   worlds/atlas/<wid>.json: {version, maps, places, regions, routes} without the keys of OWN_*;
##   campaigns/<cid>/atlas.json: {version: 2, world_id, own: {maps: {id: {veil, old_trails, phones, tv_names}},
##     places: {id: {revealed, rumour}}, shapes: {id: {shown}}}, party, party_asset, trail, trip, journeys, encounters, travel}.
## state(cid) puts both together (as below), save() splits them again and refreshes the other open campaigns of the world.
## For questions before a map or place is removed: "" or a line that the other campaigns of the world lose it too.
static func shared_note(cid: String) -> String:
	var wid := _world_for(cid)
	var others := Wiki.campaigns_of(wid).size() - 1 if not wid.is_empty() else 0
	if others <= 0:
		return ""
	return "\n" + I18n.t("It belongs to the world “%s”: its other campaigns (%d) lose it too.") % [Wiki.get_world(wid)["name"], others]


## A campaign file of the old kind (maps inside, version 1) moves its maps into the world when it is read.
## Every place of a world is a wiki page (place.page_id, template "location" or "region"): the page title is its name, the page's section
## only for the GM its description, what the players know of it is the wiki knowledge of the campaign (Wiki.known). The
## world file keeps the name as well (so a lost page can be made again). Edits on either side reach the other at once.
## A campaign without a world keeps everything in its own file (the old kind).
##
## The state of a campaign:
##   {version: 1,
##    maps:   [{id, name, asset_id (library picture or map file), w, h (picture size, 0 = unknown),
##              per_width (distance covered by the picture's whole width, 0 = no scale), unit,
##              pins, labels (size factors), tv_names (names on the player display), veil: see AtlasVeil,
##              wild {table_id, chance, friendly}: encounters outside of all regions, old_trails "" | "me" | "all",
##              phones (released for the phones of the players, remote/remote_atlas.gd)}],
##    places: [{id, map_id, name, icon, icon_asset (own picture), color, pos: [x, y] (0..1 of the picture), description,
##              revealed, rumour (see status()), submap_id (a more detailed map of this place), note_ids, npc_ids}],
##    party:  {map_id, pos, place_id} ({} = not placed), party_asset: own picture of the party marker,
##    trail:  {map_id, points, days, journey} the way of the last journey ({} = none),
##    regions, routes: see AtlasLand; trip, journeys: see AtlasTrip,
##    encounters: see AtlasMeet,
##    travel: {pace (distance per travel day on foot), hours (per travel day), means (AtlasLand.MEANS), factors {means: own factor},
##             suggest (roll for encounters on the way), roads (use roads that are near)}}
## A SCENE stores its place itself (scene.place_id, "" = none) – one scene is at one place.
##
## The state is shared and cached: change it, then call save(). bus().changed(cid) fires on every save ("" = everything was reloaded).
## Every save is one step for undo() / redo(); saves with the same `tag` shortly after each other (typing, sliders) are one step.
## undo() and reread() replace the dictionaries: look places up by id again after bus().replaced.

const VERSION := 2
## What every campaign of a world has for itself (what its players saw and know).
const OWN_MAP := ["veil", "old_trails", "phones", "tv_names"]
const OWN_PLACE := ["revealed", "rumour"]
const OWN_SHAPE := ["shown"]
const SHARED := ["maps", "places", "regions", "routes"]
const UNDO_MAX := 60
const TYPING_MS := 1500
const ICONS := ["map-pin", "castle", "house", "store", "tent", "door-open", "mountain", "trees", "skull", "swords", "flag", "star", "flame", "footprints"]
const COLORS := ["#e0a84a", "#e06c5c", "#7fb069", "#5fa8d3", "#b48ead", "#d8d8d8"]
## Distance per travel day (8 hours) of the SRD 5.2 travel paces: [key, label, miles, kilometres].
## What the players know about a place: [key, icon, label]. A rumour is only a "?" for them.
const STATES := [["unknown", "eye-off", "Unknown to the players"], ["rumour", "circle-help", "Rumour: the players see a “?”"], ["known", "eye", "Known to the players"]]
const PACES := [["fast", "Fast", 30.0, 48.0], ["normal", "Normal", 24.0, 39.0], ["slow", "Slow", 18.0, 29.0]]


class Bus extends RefCounted:
	signal changed(cid: String)
	signal replaced(cid: String)           # undo, redo, reload: the old dictionaries are dead
	signal walking(cid: String)            # a journey began, was skipped or has arrived (AtlasWalk)


static var _bus: Bus
static var _cache: Dictionary = {}       # cid -> state
static var _root := ""                   # workspace the cache belongs to
static var _history: Dictionary = {}     # cid -> {undo: Array, redo: Array, last: state as saved, tag, at}
static var _released: Dictionary = {}    # cid -> {scene id: its place before the change that is about to be saved}
static var _wids: Dictionary = {}        # cid -> world the cached state was put together with ("" = none)
static var _written: Dictionary = {}     # wid -> JSON of the world part as last written
static var _seen: Dictionary = {}        # page id -> [title, GM text] as the maps last had them
static var _pushing := false             # writing pages: the notes / wiki signals that this causes are ours


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
		App.workspace_changed.connect(func() -> void:
			AtlasVeil.forget()
			AtlasLandDraw.forget()
			AtlasLand.forget()
			reread())
		Notes.changed.connect(_on_note)
		Wiki.bus().changed.connect(_on_wiki)
	return _bus


static func path(cid: String) -> String:
	return Campaigns.campaign_dir(cid).path_join("atlas.json")


static func world_path(wid: String) -> String:
	return App.ws("worlds", "atlas", Store.safe_filename(wid) + ".json")


## The world whose maps the campaign uses ("" = none: everything stays in the campaign file).
static func _world_for(cid: String) -> String:
	var wid := str(Campaigns.get_campaign(cid).get("world_id", ""))
	return wid if not wid.is_empty() and not Wiki.get_world(wid).is_empty() else ""


## The maps of a world (read from its file, for lists outside of a campaign).
static func world_maps(wid: String) -> Array:
	var w: Variant = Store.read_json(world_path(wid), {})
	var out: Array = []
	if w is Dictionary and w.get("maps") is Array:
		for m: Variant in w["maps"]:
			if m is Dictionary and not str((m as Dictionary).get("id", "")).is_empty():
				out.append(m)
	return out


## Places of a world (read from its file).
static func world_places(wid: String) -> Array:
	var w: Variant = Store.read_json(world_path(wid), {})
	return (w["places"] as Array).filter(func(p: Variant) -> bool: return p is Dictionary) if w is Dictionary and w.get("places") is Array else []


## Places -> pages: a place without a page gets one (an unclaimed place page of the same title, else a new one; a place on
## the map of another place lies in that one), changed names and descriptions go to the page, changed knowledge to the wiki.
static func _push_pages(cid: String, wid: String, st: Dictionary) -> void:
	_pushing = true
	var claimed := {}
	for p: Dictionary in st["places"]:
		if not str(p.get("page_id", "")).is_empty():
			claimed[str(p["page_id"])] = true
	var fresh: Array = []
	for p: Dictionary in st["places"]:
		if str(p.get("page_id", "")).is_empty():
			var pid := Wiki.find(wid, str(p["name"]))
			if pid.is_empty() or claimed.has(pid) or not Wiki.is_place(Notes.get_note(pid)):
				var n := Wiki.create_page(wid, "location", str(p["name"]), Wiki.with_gm_text("", str(p.get("description", ""))))
				pid = str(n.get("id", ""))
				_seen[pid] = [str(n.get("title", "")), str(p.get("description", ""))]
				p["name"] = str(n.get("title", p["name"]))
			else:
				_seen[pid] = [str(Notes.get_note(pid)["title"]), ""]   # the description goes in below
			if pid.is_empty():
				continue
			p["page_id"] = pid
			claimed[pid] = true
			fresh.append(p)
	for p: Dictionary in fresh:                # where it lies: the place whose map it is on
		var up := {}
		for q: Dictionary in st["places"]:
			if str(q["submap_id"]) == str(p["map_id"]) and str(q["map_id"]) != str(p["map_id"]):
				up = q
		var n := Notes.get_note(str(p["page_id"]))
		if not up.is_empty() and not str(up.get("page_id", "")).is_empty() and not n.is_empty() and Wiki.parent_title(n).is_empty():
			Wiki.add_link(n, "located_in", str(up["page_id"]))
	var known := Wiki.known_map(cid)
	var pages: Array = []
	for p: Dictionary in st["places"]:
		var pid := str(p.get("page_id", ""))
		if pid.is_empty():
			continue
		var seen: Array = _seen.get(pid, ["", ""])
		if str(seen[0]) != str(p["name"]) or str(seen[1]) != str(p.get("description", "")):
			var n := Notes.get_note(pid)
			if not n.is_empty():
				var title := str(p["name"]).strip_edges()
				if not title.is_empty() and title != str(n["title"]):
					n["title"] = Wiki.unique_title(wid, title, pid)
				n["body"] = Wiki.with_gm_text(str(n["body"]), str(p.get("description", "")))
				Notes.save_note(n)
				_seen.erase(pid)
				pages.append(pid)
		var k := status(p)
		if k != str(known.get(pid, "unknown")):
			Wiki.set_known(cid, pid, k)
	_pushing = false
	for pid: String in pages:                # the other open campaigns of the world
		_seen[pid] = []
		_on_note(pid)


## A page was edited (notes view, Obsidian …): the places of open campaigns follow.
static func _on_note(id: String) -> void:
	if _pushing or not _seen.has(id):
		return
	var n := Notes.get_note(id)
	if n.is_empty():
		return
	var title := str(n["title"])
	var text := Wiki.gm_text(str(n["body"]))
	_seen[id] = [title, text]
	for cid: String in _cache.keys():
		_patch(cid, func(p: Dictionary) -> bool:
			if str(p.get("page_id", "")) != id or (str(p["name"]) == title and str(p["description"]) == text):
				return false
			p["name"] = title
			p["description"] = text
			return true)


## The wiki knowledge changed (page view, discoveries): the places of the open campaigns of that world follow.
static func _on_wiki(wid: String) -> void:
	if _pushing:
		return
	for cid: String in _cache.keys():
		if str(_wids.get(cid, "")) != wid and not wid.is_empty():
			continue
		var known := Wiki.known_map(cid)
		_patch(cid, func(p: Dictionary) -> bool:
			var pid := str(p.get("page_id", ""))
			if pid.is_empty():
				return false
			var k := str(known.get(pid, "unknown"))
			if k == status(p):
				return false
			p["revealed"] = k == "known"
			p["rumour"] = k == "rumour"
			return true)


## Changes the places of a cached campaign (and of its undo base, so the change is no undo step) with `change`
## (place -> true if it changed something); tells the maps.
static func _patch(cid: String, change: Callable) -> void:
	var hit := false
	for p: Dictionary in (_cache[cid] as Dictionary).get("places", []):
		if change.call(p):
			hit = true
	if not hit:
		return
	var h: Dictionary = _history.get(cid, {})
	if h.get("last") is Dictionary:
		for p: Dictionary in (h["last"] as Dictionary).get("places", []):
			change.call(p)
	bus().changed.emit(cid)


## The world file goes to the trash with its world (Wiki.delete_world).
static func delete_world(wid: String) -> void:
	if FileAccess.file_exists(world_path(wid)):
		Store.trash(world_path(wid))
	_written.erase(wid)


## The campaign was moved to another world: its maps are the ones of the new world from now on.
static func world_changed(cid: String) -> void:
	if _cache.has(cid):
		_cache.erase(cid)
		_history.erase(cid)
		_wids.erase(cid)
		AtlasWalk.stop(cid)
		bus().replaced.emit(cid)
		bus().changed.emit(cid)


## A campaign file of the old kind: its maps are still inside (moved into the world when it is read).
static func is_old_file(cid: String) -> bool:
	if not FileAccess.file_exists(path(cid)):
		return false
	var d: Variant = Store.read_json(path(cid), {})
	return d is Dictionary and (d as Dictionary).get("maps") is Array and not (d["maps"] as Array).is_empty()


static func blank() -> Dictionary:
	return {"version": VERSION, "maps": [], "places": [], "party": {}, "party_asset": "", "trail": {},
		"regions": [], "routes": [], "trip": {}, "journeys": [], "encounters": [],
		"travel": {"pace": 0.0, "hours": 8.0, "means": "foot", "factors": {}, "suggest": true, "roads": true}}


static func state(cid: String) -> Dictionary:
	if _root != App.workspace:
		_root = App.workspace
		_cache.clear()
		_history.clear()
		_wids.clear()
		_written.clear()
		_seen.clear()
	if cid.is_empty():
		return blank()
	bus()
	if not _cache.has(cid):
		var moved := [false]
		_cache[cid] = _clean(_read(cid, moved))
		_history[cid] = {"undo": [], "redo": [], "last": (_cache[cid] as Dictionary).duplicate(true), "tag": "", "at": 0}
		if moved[0] and DirAccess.dir_exists_absolute(Campaigns.campaign_dir(cid)):
			_write(cid)
	return _cache[cid]


## Campaign file + world file -> the state of the campaign. moved[0] = true: an old campaign file gave its maps to the world.
static func _read(cid: String, moved: Array) -> Dictionary:
	var v: Variant = Store.read_json(path(cid), {})
	var d: Dictionary = v if v is Dictionary else {}
	var wid := _world_for(cid)
	_wids[cid] = wid
	if wid.is_empty():
		return d
	var wv: Variant = Store.read_json(world_path(wid), {})
	var w: Dictionary = wv if wv is Dictionary else {}
	if d.get("maps") is Array:
		var parts := _split(d)
		for key: String in SHARED:
			w[key] = _merge_by_id(w.get(key), parts[1][key])
		d = parts[0]
		moved[0] = true
	var st := _compose(d, w, cid)
	if not moved[0] and _needs_pages(st, d):
		moved[0] = true
	return st


## A place without a page, or knowledge from before the pages still in the campaign file: the next write settles it.
static func _needs_pages(st: Dictionary, camp: Dictionary) -> bool:
	for p: Dictionary in st.get("places", []):
		if str(p.get("page_id", "")).is_empty():
			return true
	var own: Variant = camp.get("own")
	return own is Dictionary and (own as Dictionary).get("places") is Dictionary and not ((own as Dictionary)["places"] as Dictionary).is_empty()


## Items of b replace the ones of a with the same id, the others are added.
static func _merge_by_id(a: Variant, b: Variant) -> Array:
	var out: Array = (a as Array).duplicate() if a is Array else []
	var at := {}
	for i in out.size():
		if out[i] is Dictionary:
			at[str(out[i].get("id", ""))] = i
	for o: Variant in (b if b is Array else []):
		if not (o is Dictionary):
			continue
		var id := str((o as Dictionary).get("id", ""))
		if at.has(id):
			out[at[id]] = o
		else:
			at[id] = out.size()
			out.append(o)
	return out


static func _own_key(key: String) -> String:
	return {"maps": "maps", "places": "places"}.get(key, "shapes")


static func _own_keys(key: String) -> Array:
	return {"maps": OWN_MAP, "places": OWN_PLACE}.get(key, OWN_SHAPE)


## The campaign part with its own values + the world part -> one state (new dictionaries, the inputs stay as they are).
## Places with a page get name, description and what the players of `cid` know from the wiki.
static func _compose(camp: Dictionary, w: Dictionary, cid: String) -> Dictionary:
	var st := camp.duplicate(true)
	var own: Dictionary = st["own"] if st.get("own") is Dictionary else {}
	st.erase("own")
	st.erase("world_id")
	var known := Wiki.known_map(cid) if not cid.is_empty() else {}
	for key: String in SHARED:
		var mine: Variant = own.get(_own_key(key), {})
		var arr: Array = []
		for o: Variant in (w.get(key) if w.get(key) is Array else []):
			if not (o is Dictionary):
				continue
			var c: Dictionary = (o as Dictionary).duplicate(true)
			for k: String in _own_keys(key):
				c.erase(k)
			if key == "places" and not str(c.get("page_id", "")).is_empty():
				_from_page(c, known)
			var s: Variant = (mine as Dictionary).get(str(c.get("id", ""))) if mine is Dictionary else null
			if s is Dictionary:                  # the place has no page yet, or the campaign file is from before the pages
				c.merge((s as Dictionary).duplicate(true), true)
			arr.append(c)
		st[key] = arr
	return st


## Name, description and the players' knowledge of a place from its page (page gone: page_id "", made again on the next save).
static func _from_page(p: Dictionary, known: Dictionary) -> void:
	var pid := str(p["page_id"])
	var n := Notes.get_note(pid)
	if n.is_empty():
		p["page_id"] = ""
		return
	p["name"] = str(n["title"])
	p["description"] = Wiki.gm_text(str(n["body"]))
	_seen[pid] = [p["name"], p["description"]]
	var k := str(known.get(pid, "unknown"))
	p["revealed"] = k == "known"
	p["rumour"] = k == "rumour"


## A state -> [campaign part with "own", world part]. Shallow: the values are the ones of the state (write them at once).
static func _split(st: Dictionary) -> Array:
	var camp := {}
	var world := {"version": VERSION}
	var own := {"maps": {}, "places": {}, "shapes": {}}
	for k: Variant in st:
		if not SHARED.has(str(k)):
			camp[k] = st[k]
	for key: String in SHARED:
		var arr: Array = []
		for o: Variant in (st.get(key) if st.get(key) is Array else []):
			if not (o is Dictionary):
				continue
			var c: Dictionary = (o as Dictionary).duplicate()
			var paged := key == "places" and not str(c.get("page_id", "")).is_empty()
			var s := {}
			for k: String in _own_keys(key):
				if c.has(k):
					s[k] = c[k]
					c.erase(k)
			if paged:
				c.erase("description")          # on the page; the knowledge is the wiki's
			else:
				own[_own_key(key)][str(c.get("id", ""))] = s
			arr.append(c)
		world[key] = arr
	camp["own"] = own
	camp["version"] = VERSION
	return [camp, world]


## Writes the state of the campaign: its own file, and the world file when the world part changed (then the other open
## campaigns of the world get it too).
## -> true when both are on disk (else Store tells the user and tries again by itself).
static func _write(cid: String) -> bool:
	var st := state(cid)
	var wid: String = _wids.get(cid, "")
	if wid.is_empty():
		return Store.write_json(path(cid), st)
	_push_pages(cid, wid, st)
	var parts := _split(st)
	parts[0]["world_id"] = wid
	var ok := Store.write_json(path(cid), parts[0])
	var text := JSON.stringify(parts[1])
	if text == str(_written.get(wid, "")) and FileAccess.file_exists(world_path(wid)):
		return ok
	if Store.write_json(world_path(wid), parts[1]):
		_written[wid] = text
	else:
		_written.erase(wid)
		ok = false
	for other: String in _cache.keys():
		if other != cid and str(_wids.get(other, "")) == wid:
			var ost: Dictionary = _cache[other]
			var fresh := _clean(_compose(_split(ost)[0], parts[1], other))
			ost.clear()
			ost.merge(fresh)
			_history[other] = {"undo": [], "redo": [], "last": ost.duplicate(true), "tag": "", "at": 0}
			bus().replaced.emit(other)
			bus().changed.emit(other)
	return ok


## Forget what was read (after sync / external changes). Not called "reload": from outside that would be GDScript.reload().
static func reread() -> void:
	_cache.clear()
	_history.clear()
	_wids.clear()
	_written.clear()
	_seen.clear()
	if _bus != null:
		_bus.replaced.emit("")
		_bus.changed.emit("")


static func _clean(d: Dictionary) -> Dictionary:
	Model.fill(d, blank())
	var maps: Array = []
	var ids := {}
	for m: Variant in (d["maps"] if d["maps"] is Array else []):
		if m is Dictionary and not str((m as Dictionary).get("id", "")).is_empty():
			Model.fill(m, _blank_map())
			for k: String in ["pins", "labels"]:
				m[k] = clampf(Store.f(m[k], 1.0), 0.3, 4.0)
			if not (m["veil"] is Dictionary):
				m["veil"] = {}
			Model.fill(m["veil"], AtlasVeil.blank())
			if not bool(m["veil"].get("fine", false)):         # up to December 2026 the view was 0.05, much too far
				m["veil"]["fine"] = true
				if absf(Store.f(m["veil"]["sight"]) - 0.05) < 0.0001:
					m["veil"]["sight"] = AtlasVeil.SIGHT
			if not (m["wild"] is Dictionary):
				m["wild"] = {}
			Model.fill(m["wild"], _blank_map()["wild"])
			maps.append(m)
			ids[str(m["id"])] = true
	d["maps"] = maps
	var places: Array = []
	for p: Variant in (d["places"] if d["places"] is Array else []):
		if p is Dictionary and ids.has(str((p as Dictionary).get("map_id", ""))) and not str((p as Dictionary).get("id", "")).is_empty():
			Model.fill(p, _blank_place())
			for k: String in ["note_ids", "npc_ids"]:
				if not (p[k] is Array):
					p[k] = []
			places.append(p)
	d["places"] = places
	if not (d["party"] is Dictionary) or not ids.has(str((d["party"] as Dictionary).get("map_id", ""))):
		d["party"] = {}
	if not (d["trail"] is Dictionary) or not ids.has(str((d["trail"] as Dictionary).get("map_id", ""))) or not ((d["trail"] as Dictionary).get("points") is Array):
		d["trail"] = {}
	AtlasLand.clean(d, ids)
	AtlasTrip.clean(d, ids)
	AtlasMeet.clean(d)
	if not (d["travel"] is Dictionary):
		d["travel"] = blank()["travel"]
	Model.fill(d["travel"], blank()["travel"])
	if not (d["travel"]["factors"] is Dictionary):
		d["travel"]["factors"] = {}
	return d


## tag: see the head of this file; "-" = nothing the user did (no undo step). -> true when it is on disk.
static func save(cid: String, tag: String = "") -> bool:
	if cid.is_empty() or not DirAccess.dir_exists_absolute(Campaigns.campaign_dir(cid)):
		return false
	state(cid)
	_remember(cid, tag)
	var ok := _write(cid)
	bus().changed.emit(cid)
	return ok

# ================================================================ undo

static func _remember(cid: String, tag: String) -> void:
	var h: Dictionary = _history[cid]
	var scenes: Dictionary = _released.get(cid, {})
	_released.erase(cid)
	var before: Dictionary = h["last"]
	if tag != "-" and scenes.is_empty() and before == state(cid):
		return
	h["last"] = state(cid).duplicate(true)
	if tag == "-":
		return
	var now := Time.get_ticks_msec()
	var same := not tag.is_empty() and tag == str(h["tag"]) and now - int(h["at"]) < TYPING_MS
	h["tag"] = tag
	h["at"] = now
	(h["redo"] as Array).clear()
	if same and not (h["undo"] as Array).is_empty():
		((h["undo"] as Array).back()["scenes"] as Dictionary).merge(scenes)
		return
	(h["undo"] as Array).append({"state": before, "scenes": scenes, "minutes": 0})
	if (h["undo"] as Array).size() > UNDO_MAX:
		(h["undo"] as Array).pop_front()


static func can_undo(cid: String) -> bool:
	state(cid)
	return not (_history.get(cid, {}).get("undo", []) as Array).is_empty()


static func can_redo(cid: String) -> bool:
	state(cid)
	return not (_history.get(cid, {}).get("redo", []) as Array).is_empty()


static func undo(cid: String) -> bool:
	return _step(cid, "undo", "redo")


static func redo(cid: String) -> bool:
	return _step(cid, "redo", "undo")


static func _step(cid: String, from: String, to: String) -> bool:
	state(cid)
	var h: Dictionary = _history.get(cid, {})
	if h.is_empty() or (h[from] as Array).is_empty():
		return false
	AtlasWalk.stop(cid)
	var step: Dictionary = (h[from] as Array).pop_back()
	var back := {"state": h["last"], "scenes": {}, "minutes": -int(step["minutes"])}
	for sid: String in step["scenes"]:
		var sc := Campaigns.find_scene(sid)
		if not sc.is_empty():
			back["scenes"][sid] = str(sc.get("place_id", ""))
			sc["place_id"] = str(step["scenes"][sid])
			Campaigns.save_scene(sc)
	(h[to] as Array).append(back)
	h["last"] = step["state"]
	h["tag"] = ""
	var st := state(cid)                   # the same dictionary goes on living, its content is the old one
	st.clear()
	st.merge((step["state"] as Dictionary).duplicate(true))
	_write(cid)
	if int(step["minutes"]) != 0:
		CampaignCalendar.advance(cid, int(step["minutes"]), "set")
	bus().replaced.emit(cid)
	bus().changed.emit(cid)
	return true


## The last step also moved the calendar: undo takes the time back.
static func _step_took(cid: String, minutes: int) -> void:
	var steps: Array = _history[cid]["undo"]
	if not steps.is_empty():
		(steps.back() as Dictionary)["minutes"] = int(steps.back()["minutes"]) - minutes


static func _note_scene(cid: String, scene: Dictionary) -> void:
	var changed: Dictionary = _released.get_or_add(cid, {})
	if not changed.has(str(scene["id"])):
		changed[str(scene["id"])] = str(scene.get("place_id", ""))

# ================================================================ maps

static func _blank_map() -> Dictionary:
	return {"name": "", "asset_id": "", "w": 0, "h": 0, "per_width": 0.0, "unit": "", "pins": 1.0, "labels": 1.0, "tv_names": true,
		"veil": AtlasVeil.blank(), "wild": {"table_id": "", "chance": 0.0, "friendly": 60.0}, "old_trails": "me", "phones": false}


## Width / height of the picture.
static func aspect(m: Dictionary) -> float:
	var w := Store.f(m.get("w", 0))
	var h := Store.f(m.get("h", 0))
	return w / h if w > 0.0 and h > 0.0 else 1.0


static func maps(cid: String) -> Array:
	return state(cid)["maps"]


static func get_map(cid: String, map_id: String) -> Dictionary:
	for m: Dictionary in maps(cid):
		if str(m["id"]) == map_id:
			return m
	return {}


## The first map is the world map.
static func add_map(cid: String, asset_id: String, name: String = "") -> Dictionary:
	var it := Library.get_item(asset_id)
	var n := name.strip_edges()
	if n.is_empty():
		n = I18n.t("World map") if maps(cid).is_empty() else str(it.get("name", I18n.t("Map")))
	var m := _blank_map()
	m.merge({"id": Store.new_id(), "name": n, "asset_id": asset_id}, true)
	_take_size(m, it)
	maps(cid).append(m)
	save(cid)
	return m


static func set_map_asset(cid: String, map_id: String, asset_id: String) -> void:
	var m := get_map(cid, map_id)
	if not m.is_empty():
		m["asset_id"] = asset_id
		_take_size(m, Library.get_item(asset_id))
		save(cid)


static func _take_size(m: Dictionary, it: Dictionary) -> void:
	var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
	m["w"] = Store.i(meta.get("w", 0))
	m["h"] = Store.i(meta.get("h", 0))


## Remove a map with its places; the scenes of these places lose their place.
static func remove_map(cid: String, map_id: String) -> void:
	var st := state(cid)
	for p: Dictionary in places_of(cid, map_id):
		_release_scenes(cid, str(p["id"]))
	st["places"] = (st["places"] as Array).filter(func(p: Dictionary) -> bool: return str(p["map_id"]) != map_id)
	st["maps"] = (st["maps"] as Array).filter(func(m: Dictionary) -> bool: return str(m["id"]) != map_id)
	for p: Dictionary in st["places"]:
		if str(p["submap_id"]) == map_id:
			p["submap_id"] = ""
	if str((st["party"] as Dictionary).get("map_id", "")) == map_id:
		st["party"] = {}
	if str((st["trail"] as Dictionary).get("map_id", "")) == map_id:
		st["trail"] = {}
	if str((st["trip"] as Dictionary).get("map_id", "")) == map_id:
		st["trip"] = {}
	for key: String in ["regions", "routes", "journeys"]:
		st[key] = (st[key] as Array).filter(func(r: Dictionary) -> bool: return str(r["map_id"]) != map_id)
	save(cid)


## The place that leads to this map ({} = a top-level map).
static func parent_place(cid: String, map_id: String) -> Dictionary:
	for p: Dictionary in state(cid)["places"]:
		if str(p["submap_id"]) == map_id and str(p["map_id"]) != map_id:
			return p
	return {}

# ================================================================ places

static func _blank_place() -> Dictionary:
	return {"map_id": "", "name": "", "icon": ICONS[0], "icon_asset": "", "color": COLORS[0], "pos": [0.5, 0.5], "description": "",
		"revealed": false, "rumour": false, "submap_id": "", "note_ids": [], "npc_ids": []}


static func places_of(cid: String, map_id: String) -> Array:
	return (state(cid)["places"] as Array).filter(func(p: Dictionary) -> bool: return str(p["map_id"]) == map_id)


static func get_place(cid: String, place_id: String) -> Dictionary:
	if not place_id.is_empty():
		for p: Dictionary in state(cid)["places"]:
			if str(p["id"]) == place_id:
				return p
	return {}


static func add_place(cid: String, map_id: String, pos: Vector2, name: String, tag: String = "") -> Dictionary:
	var p := _blank_place()
	p["id"] = Store.new_id()
	p["map_id"] = map_id
	p["name"] = name.strip_edges() if not name.strip_edges().is_empty() else I18n.t("Place##location")
	p["pos"] = _pos(pos)
	(state(cid)["places"] as Array).append(p)
	save(cid, tag)
	return p


## "unknown" | "rumour" | "known"
static func status(p: Dictionary) -> String:
	return "known" if bool(p.get("revealed", false)) else ("rumour" if bool(p.get("rumour", false)) else "unknown")


static func set_status(cid: String, place_id: String, key: String) -> void:
	var p := get_place(cid, place_id)
	if not p.is_empty():
		p["revealed"] = key == "known"
		p["rumour"] = key == "rumour"
		save(cid)


## Places of this map (map_id "" = of every map) for the search: text in name, description or the names of linked things;
## kind: "" | a status | "scenes" | "submap" | "party".
static func find_places(cid: String, map_id: String, text: String, kind: String = "") -> Array:
	var words := text.strip_edges().to_lower().split(" ", false)
	var with_scene := {}
	var titles := {}
	if kind == "scenes" or not words.is_empty():
		for s in Campaigns.list_sessions(cid):
			for sc in Campaigns.list_scenes(cid, str(s["id"])):
				var pid := str(sc.get("place_id", ""))
				if not pid.is_empty():
					with_scene[pid] = true
					titles[pid] = str(titles.get(pid, "")) + " " + str(sc["title"])
	var out := (state(cid)["places"] as Array).filter(func(p: Dictionary) -> bool:
		if not map_id.is_empty() and str(p["map_id"]) != map_id:
			return false
		match kind:
			"": pass
			"scenes":
				if not with_scene.has(str(p["id"])):
					return false
			"submap":
				if str(p["submap_id"]).is_empty():
					return false
			_:
				if status(p) != kind:
					return false
		if words.is_empty():
			return true
		var hay := "%s %s %s" % [p["name"], p["description"], titles.get(str(p["id"]), "")]
		for nid: Variant in p["npc_ids"]:
			hay += " " + str(NpcStore.get_npc(str(nid)).get("name", ""))
		hay = hay.to_lower()
		for w in words:
			if not hay.contains(w):
				return false
		return true)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func _pos(v: Vector2) -> Array:
	return [snappedf(clampf(v.x, 0.0, 1.0), 0.00001), snappedf(clampf(v.y, 0.0, 1.0), 0.00001)]


static func move_place(cid: String, place_id: String, pos: Vector2) -> void:
	var p := get_place(cid, place_id)
	if p.is_empty():
		return
	p["pos"] = _pos(pos)
	var party: Dictionary = state(cid)["party"]
	if str(party.get("place_id", "")) == place_id:
		party["pos"] = (p["pos"] as Array).duplicate()
	save(cid)


static func remove_place(cid: String, place_id: String) -> void:
	var st := state(cid)
	_release_scenes(cid, place_id)
	st["places"] = (st["places"] as Array).filter(func(p: Dictionary) -> bool: return str(p["id"]) != place_id)
	if str((st["party"] as Dictionary).get("place_id", "")) == place_id:
		st["party"]["place_id"] = ""
	save(cid)


## "Coast › Harbour town": the place with the names of the maps that lead to it.
static func place_path(cid: String, place_id: String) -> String:
	var p := get_place(cid, place_id)
	if p.is_empty():
		return ""
	var parts: Array = [str(p["name"])]
	var map_id := str(p["map_id"])
	for _i in 8:                           # maps can point at each other: never loop forever
		var up := parent_place(cid, map_id)
		if up.is_empty() or parts.has(str(up["name"])):
			break
		parts.push_front(str(up["name"]))
		map_id = str(up["map_id"])
	return " › ".join(PackedStringArray(parts))

# ================================================================ scenes

static func scenes_at(cid: String, place_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in Campaigns.list_sessions(cid):
		for sc in Campaigns.list_scenes(cid, str(s["id"])):
			if str(sc.get("place_id", "")) == place_id and not place_id.is_empty():
				out.append(sc)
	return out


static func set_scene_place(scene: Dictionary, place_id: String, tag: String = "") -> void:
	if str(scene.get("place_id", "")) == place_id:
		return
	var cid := str(scene["campaign_id"])
	state(cid)
	_note_scene(cid, scene)
	scene["place_id"] = place_id
	Campaigns.save_scene(scene)
	_remember(cid, tag)
	bus().changed.emit(cid)


static func _release_scenes(cid: String, place_id: String) -> void:
	for sc in scenes_at(cid, place_id):
		_note_scene(cid, sc)
		sc["place_id"] = ""
		Campaigns.save_scene(sc)


## Play started a scene: the party is now at the scene's place.
static func scene_started(scene: Dictionary) -> void:
	var cid := str(scene.get("campaign_id", ""))
	if not CampaignSettings.module_on(cid, "atlas"):
		return
	var p := get_place(cid, str(scene.get("place_id", "")))
	if not p.is_empty() and str((state(cid)["party"] as Dictionary).get("place_id", "")) != str(p["id"]):
		party_to_place(cid, str(p["id"]))

# ================================================================ party

static func party_to_place(cid: String, place_id: String) -> void:
	var p := get_place(cid, place_id)
	if not p.is_empty():
		_put_party(cid, str(p["map_id"]), Store.v2(p["pos"]), place_id)


static func move_party(cid: String, map_id: String, pos: Vector2) -> void:
	_put_party(cid, map_id, pos, "")


static func _put_party(cid: String, map_id: String, pos: Vector2, place_id: String) -> void:
	AtlasWalk.stop(cid)
	var st := state(cid)
	st["party"] = {"map_id": map_id, "pos": _pos(pos), "place_id": place_id}
	if not AtlasTrip.is_on(cid):
		st["trail"] = {}                     # on the road it belongs to the trip
	var m := get_map(cid, map_id)
	if AtlasVeil.follows_party(m):
		AtlasVeil.stroke(cid, m, pos, pos, AtlasVeil.sight(m))
		AtlasVeil.keep(cid, m)
	save(cid)


## The party walks a way (points 0..1 of the picture): marker, trail, veil and calendar change at once (one undo step),
## the maps show the walk (AtlasWalk). minutes = time that passes, days = travel days (0 = the map has no scale).
static func journey(cid: String, map_id: String, points: PackedVector2Array, minutes: int = 0, days: float = 0.0) -> void:
	if points.size() < 2 or get_map(cid, map_id).is_empty():
		return
	AtlasWalk.stop(cid)
	var st := state(cid)
	if AtlasTrip.is_on(cid):
		AtlasTrip._archive(cid)
	var m := get_map(cid, map_id)
	var end := points[points.size() - 1]
	var target := AtlasTrip.place_near(cid, map_id, end)
	st["party"] = {"map_id": map_id, "pos": _pos(end), "place_id": str(target.get("id", ""))}
	st["trail"] = {"map_id": map_id, "points": AtlasLand.pack(points), "days": days}
	var now := CampaignCalendar.now(cid) if CampaignSettings.module_on(cid, "calendar") else -1
	AtlasTrip.remember(cid, {"map_id": map_id, "points": AtlasLand.pack(points), "days": days, "from": str(AtlasTrip.place_near(cid, map_id, points[0]).get("name", "")),
		"to": str(target.get("name", "")), "start": now, "end": now + minutes if now >= 0 else -1})
	var counts := minutes > 0 and CampaignSettings.module_on(cid, "calendar")
	AtlasWalk.start(cid, m, points, days, float(minutes) / 60.0, {"minutes": minutes if counts else 0})
	save(cid)
	if counts:
		CampaignCalendar.travel(cid, minutes)
		_step_took(cid, minutes)


static func remove_party(cid: String) -> void:
	AtlasWalk.stop(cid)
	AtlasTrip._archive(cid)
	state(cid)["party"] = {}
	state(cid)["trail"] = {}
	save(cid)


static func clear_trail(cid: String) -> void:
	state(cid)["trail"] = {}
	save(cid)

# ================================================================ distance and travel

static func has_scale(m: Dictionary) -> bool:
	return Store.f(m.get("per_width", 0.0)) > 0.0


## Length of a path (points 0..1 of the picture) in picture widths.
static func path_length(m: Dictionary, points: PackedVector2Array) -> float:
	var w := maxf(1.0, Store.f(m.get("w", 0)))
	var h := Store.f(m.get("h", 0))
	var tall := h / w if h > 0.0 and Store.f(m.get("w", 0)) > 0.0 else 1.0
	var sum := 0.0
	for i in range(1, points.size()):
		var d := points[i] - points[i - 1]
		sum += Vector2(d.x, d.y * tall).length()
	return sum


static func distance(m: Dictionary, points: PackedVector2Array) -> float:
	return path_length(m, points) * Store.f(m.get("per_width", 0.0))


## Set the scale from a path whose real length is known.
static func set_scale(cid: String, map_id: String, points: PackedVector2Array, length: float, unit: String) -> bool:
	var m := get_map(cid, map_id)
	var l := path_length(m, points) if not m.is_empty() else 0.0
	if l <= 0.0001 or length <= 0.0:
		return false
	m["per_width"] = length / l
	m["unit"] = unit.strip_edges()
	save(cid)
	return true


static func is_metric(unit: String) -> bool:
	var u := unit.strip_edges().to_lower()
	return u == "km" or u.begins_with("kilo")


## Distance per travel day: the value the GM set, else the normal pace.
static func pace(cid: String, unit: String) -> float:
	var v := Store.f((state(cid)["travel"] as Dictionary).get("pace", 0.0))
	return v if v > 0.0 else float(PACES[1][3] if is_metric(unit) else PACES[1][2])


static func hours_per_day(cid: String) -> float:
	return clampf(Store.f((state(cid)["travel"] as Dictionary).get("hours", 8.0), 8.0), 1.0, 24.0)


## Minutes on the calendar for a journey: whole travel days take 24 hours (walking, then camping), the last part only
## its walking time. {walk (minutes on the road), total (minutes that pass)}.
static func travel_time(length: float, per_day: float, hours: float) -> Dictionary:
	if length <= 0.0 or per_day <= 0.0:
		return {"walk": 0, "total": 0}
	var days := length / per_day
	var whole := floori(days + 0.0001)
	var rest := maxf(0.0, days - float(whole))
	if rest < 0.0005 and whole > 0:
		# exactly n days: arrival at the end of the last day's walk, not the next morning
		whole -= 1
		rest = 1.0
	return {"walk": roundi(days * hours * 60.0), "total": whole * 1440 + roundi(rest * hours * 60.0)}


static func length_text(m: Dictionary, points: PackedVector2Array) -> String:
	var d := distance(m, points)
	return "%s %s" % [num(d) if d < 100.0 else str(roundi(d)), str(m.get("unit", ""))]


## One decimal with the separator of the language ("2.5" / "2,5").
static func num(v: float) -> String:
	var t := "%.1f" % v
	return t.replace(".", ",") if I18n.t(MapGeo.DECIMAL_POINT) == "," else t


## Copy for a duplicated campaign (in the same world: the maps stay the world's, the copy gets party, journeys and what
## the players know). Without a world the notes of the old campaign get new files, so their links are dropped.
static func copy_to(from_cid: String, to_cid: String) -> void:
	if not FileAccess.file_exists(path(from_cid)):
		return
	var st := state(from_cid).duplicate(true)
	var to_world := _world_for(to_cid)
	if not to_world.is_empty() and to_world != _world_for(from_cid):
		var wv: Variant = Store.read_json(world_path(to_world), {})   # never carry maps into another world
		st = _clean(_compose(_split(st)[0], wv if wv is Dictionary else {}, to_cid))
	elif to_world.is_empty():
		for p: Dictionary in st["places"]:
			p["note_ids"] = []
	for t: Dictionary in (st["journeys"] as Array) + ([st["trip"]] if not (st["trip"] as Dictionary).is_empty() else []):
		for day: Dictionary in t["log"]:
			day["scene_id"] = ""
	state(to_cid)
	_cache[to_cid] = st
	save(to_cid, "-")
