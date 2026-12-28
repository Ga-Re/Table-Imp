class_name StartData
extends RefCounted
## Data of the start screen (app/views/dashboard_view.gd): the campaign, world and player tiles, the texts of the big title area
## and the tours over the world maps. Static and headless-safe; reads only (nothing is created or saved here).
##
## A TOUR is the world map of a world and the places on it in the order the view wanders through them:
##   {asset_id, map_id, aspect (width / height), stops: [{name, pos: Vector2 (0..1 of the picture)}],
##    pins: [{cid, label, pos, color}] (where the parties of the campaigns are)}
## {} = the world has no world map with a picture.

## Colours of campaigns and worlds, picked by id (a campaign keeps its colour).
const COLORS := ["#eb9a5f", "#7fcadb", "#a5d495", "#bfaeff", "#e3c48f", "#e98a9a", "#8fb6ea"]
## Colours of the party discs.
const PARTY_COLORS := ["#e8b07a", "#9fc7e8", "#b8d49a", "#d9b3e6", "#e8d39f", "#e8a09f", "#a9d6cf"]
const STATUS := {"active": "Active", "paused": "Paused", "finished": "Finished"}
## Most submaps a party position is followed up to the world map.
const MAX_DEPTH := 8


static func color_of(id: String) -> Color:
	return Color(COLORS[absi(id.hash()) % COLORS.size()])


## The colour of a campaign or world: its own "accent" (set by the guided setup, StartSetup) or else the one of its id.
static func accent_of(doc: Dictionary, id: String) -> Color:
	var hex := str(doc.get("accent", ""))
	return Color(hex) if Color.html_is_valid(hex) else color_of(id)


# ================================================================ campaigns

## The campaigns shown as tiles: the most recently played first, then the ones never played; finished ones only with
## `finished` (they follow at the end).
static func campaigns(finished: bool = false) -> Array:
	var out: Array = []
	for c: Dictionary in Campaigns.list_campaigns():
		if str(c.get("status", "active")) == "finished" and not finished:
			continue
		out.append(campaign(c))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var fa := str(a["status"]) == "finished"
		var fb := str(b["status"]) == "finished"
		if fa != fb:
			return fb
		# played ones first, the most recently played first; then the ones never played, the newest first
		var pa := not str(a["played"]).is_empty()
		var pb := not str(b["played"]).is_empty()
		if pa != pb:
			return pa
		if str(a["sort"]) != str(b["sort"]):
			return str(a["sort"]) > str(b["sort"])
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func finished_count() -> int:
	return Campaigns.list_campaigns().filter(func(c: Dictionary) -> bool: return str(c.get("status", "")) == "finished").size()


## Everything the tile and the title area show of one campaign.
static func campaign(c: Dictionary) -> Dictionary:
	var cid := str(c["id"])
	var last := {}
	var next := {}
	for s: Dictionary in Campaigns.list_sessions(cid):
		if str(s.get("status", "")) == "done":
			if last.is_empty() or Store.i(s["number"]) > Store.i(last["number"]):
				last = s
		elif next.is_empty() or _session_key(s) < _session_key(next):
			next = s
	var wid := str(c.get("world_id", ""))
	var w := Wiki.get_world(wid)
	var party: Array = []
	var level := 0
	for ch: Dictionary in Campaigns.characters_of_campaign(cid):
		var name := str(ch.get("name", "")).strip_edges()
		party.append({"name": name, "initial": name.left(1).to_upper() if not name.is_empty() else "?",
			"color": Color(PARTY_COLORS[party.size() % PARTY_COLORS.size()])})
		level = maxi(level, Store.i(ch.get("level", 1)))
	if party.is_empty():
		# no characters yet: the players of the campaign (the guided setup only asks for their names)
		for pid: Variant in c.get("player_ids", []):
			var pl := Campaigns.get_player(str(pid))
			var pname := str(pl.get("name", "")).strip_edges()
			if pname.is_empty():
				continue
			party.append({"name": pname, "initial": pname.left(1).to_upper(), "color": Color(PARTY_COLORS[party.size() % PARTY_COLORS.size()])})
	var recap := Markdown.summary(str(last.get("summary", "")), 260) if not last.is_empty() else ""
	if recap.is_empty():
		recap = Markdown.summary(str(c.get("pitch", "")), 260)
	if recap.is_empty():
		recap = Markdown.summary(str(c.get("description", "")), 260)
	var played := str(last.get("date", ""))
	return {
		"id": cid, "name": str(c.get("name", "")), "status": str(c.get("status", "active")),
		"status_label": I18n.t(str(STATUS.get(str(c.get("status", "active")), "Active"))),
		"system": system_label(str(c.get("system", ""))),
		"world_id": wid, "world_name": str(w.get("name", "")),
		"color": accent_of(c, cid), "cover": str(c.get("cover_asset", "")),
		# what the start screen shows behind this campaign (campaign settings): auto | map | cover | image | design
		"bg": str(c.get("start_bg", "auto")), "bg_asset": str(c.get("start_bg_asset", "")), "bg_blur": bool(c.get("start_bg_blur", true)),
		"last_session": last, "next_session": next,
		"session_number": Store.i(next.get("number", Store.i(last.get("number", 0)) + 1)),
		"played": played, "played_text": ago_text(played) if not played.is_empty() else I18n.t("Not played yet"),
		"next_text": next_text(next),
		"recap": recap, "recap_is_session": not last.is_empty() and not Markdown.summary(str(last.get("summary", ""))).is_empty(),
		"party": party, "level": level,
		"date": CampaignCalendar.date_text(cid, CampaignCalendar.now(cid)) if CampaignCalendar.has_calendar(cid) else "",
		# for the order of the tiles: last played, else last changed
		"sort": played if not played.is_empty() else str(c.get("updated", "")).left(10),
	}


static func _session_key(s: Dictionary) -> String:
	if str(s.get("status", "")) == "running":
		return "0000"
	var d := str(s.get("date", ""))
	return d if not d.is_empty() else "9999-%05d" % Store.i(s.get("number", 0))


static func system_label(key: String) -> String:
	for s: Array in CampaignOps.SYSTEMS:
		if str(s[1]) == key:
			return I18n.t(str(s[0]))
	return key


## ISO date of a planned session ("0" = in progress, so it sorts first; "" = none).
static func next_date(s: Dictionary) -> String:
	if s.is_empty():
		return ""
	return "0" if str(s.get("status", "")) == "running" else str(s.get("date", ""))


## "Next session: Thu, 2026-12-24" | "Session in progress" | "No date yet".
static func next_text(s: Dictionary) -> String:
	if s.is_empty():
		return I18n.t("No session planned")
	if str(s.get("status", "")) == "running":
		return I18n.t("Session in progress")
	var d := str(s.get("date", ""))
	return I18n.t("Next session: %s") % CampaignOps.format_date(d, true) if not d.is_empty() else I18n.t("Next session: no date yet")


## "today" | "yesterday" | "3 days ago" | "2 weeks ago" | "4 months ago" for an ISO date ("" = "").
static func ago_text(iso: String, today: String = "") -> String:
	if iso.length() < 10:
		return ""
	var now := today if not today.is_empty() else Time.get_date_string_from_system()
	var days := int((Time.get_unix_time_from_datetime_string(now.left(10)) - Time.get_unix_time_from_datetime_string(iso.left(10))) / 86400)
	if days <= 0:
		return I18n.t("Played today") if days == 0 else I18n.t("Planned")
	if days == 1:
		return I18n.t("Played yesterday")
	if days < 14:
		return I18n.t("Played %d days ago") % days
	if days < 60:
		return I18n.t("Played %d weeks ago") % (days / 7)
	if days < 730:
		return I18n.t("Played %d months ago") % (days / 30)
	return I18n.t("Played %d years ago") % (days / 365)


## The scene "Continue" starts: the session in progress, else the next one, else the last one (DashboardView.resume_scene
## picks the scene inside it). {} = no scene at all.
static func resume_session(cid: String) -> Dictionary:
	var info := campaign(Campaigns.get_campaign(cid))
	for s: Dictionary in [info["next_session"], info["last_session"]]:
		if not s.is_empty() and not Campaigns.list_scenes(cid, str(s["id"])).is_empty():
			return s
	return {}

# ================================================================ worlds

## Every world with at least one campaign or one page; the general world only when something lives in it.
static func worlds() -> Array:
	var out: Array = []
	var pages := _pages_by_world()
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		var camps := Wiki.campaigns_of(wid)
		if bool(w.get("general", false)) and camps.is_empty() and not pages.has(wid):
			continue
		out.append(world(w, pages.get(wid, []), camps))
	return out


static func _pages_by_world() -> Dictionary:
	var out := {}
	for n: Dictionary in Notes.list_notes("*"):
		var wid := Wiki.world_id_of(n)
		if wid.is_empty():
			continue
		if not out.has(wid):
			out[wid] = []
		(out[wid] as Array).append(n)
	return out


static func world(w: Dictionary, pages: Array, camps: Array) -> Dictionary:
	var wid := str(w["id"])
	var counts := {"place": 0, "npc": 0}
	var quests := 0
	for p: Dictionary in pages:
		var k := "place" if Wiki.is_place(p) else Wiki.kind_of(p)
		if counts.has(k):
			counts[k] = int(counts[k]) + 1
		if k == "quest" and str(Wiki.field(p, "status")) in ["", "open", "active"]:
			quests += 1
	var recent := pages.duplicate()
	recent.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
	var names: Array = []
	var newest := ""
	var date := ""
	for c: Dictionary in camps:
		names.append(str(c.get("name", "")))
		var cid := str(c["id"])
		if CampaignCalendar.has_calendar(cid) and str(c.get("updated", "")) > newest:
			newest = str(c.get("updated", ""))
			date = CampaignCalendar.date_text(cid, CampaignCalendar.now(cid))
	return {
		"id": wid, "name": str(w.get("name", "")), "color": accent_of(w, wid),
		"description": Markdown.summary(str(w.get("description", "")), 260),
		"campaign_ids": camps.map(func(c: Dictionary) -> String: return str(c["id"])), "campaign_names": names,
		"pages": pages.size(), "places": counts["place"], "npcs": counts["npc"], "quests": quests,
		"recent": recent.slice(0, 3).map(func(p: Dictionary) -> String: return str(p["title"])),
		"date": date,
	}

# ================================================================ players

## The tiles of the players tab: the active players first, then the inactive ones, each by name. Players are global:
## one player can play in campaigns of several worlds.
static func players() -> Array:
	var out: Array = []
	for p: Dictionary in Campaigns.list_players():
		out.append(player(p))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["active"]) != bool(b["active"]):
			return bool(a["active"])
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


## Everything the tile of one player shows: {id, name, initial, color, active, campaigns: [{id, name, world_id,
## world_name, status}], campaign_text, characters: [names], picture (Library id of a character's portrait or token)}.
static func player(p: Dictionary) -> Dictionary:
	var pid := str(p["id"])
	var camps: Array = []
	var parts: Array = []
	for c: Dictionary in PlayerWindow.campaigns_of(pid):
		var wname := str(Wiki.world_of(str(c["id"])).get("name", ""))
		camps.append({"id": str(c["id"]), "name": str(c.get("name", "")), "world_id": str(c.get("world_id", "")), "world_name": wname,
			"status": str(c.get("status", "active"))})
		parts.append("%s (%s)" % [c.get("name", ""), wname] if not wname.is_empty() else str(c.get("name", "")))
	var names: Array = []
	var picture := ""
	for ch: Dictionary in Campaigns.characters_of_player(pid):
		names.append(str(ch.get("name", "")))
		for key: String in ["portrait_asset", "token_asset"]:
			if picture.is_empty() and not str(ch.get(key, "")).is_empty():
				picture = str(ch[key])
	var name := str(p.get("name", "")).strip_edges()
	var hex := str(p.get("color", ""))
	return {
		"id": pid, "name": name, "initial": name.left(1).to_upper() if not name.is_empty() else "?",
		"color": Color(hex) if Color.html_is_valid(hex) else color_of(pid), "active": bool(p.get("active", true)),
		"campaigns": camps, "campaign_text": " · ".join(parts), "characters": names, "picture": picture,
	}

# ================================================================ tours

## The tour over the world map of a world, with the parties of its campaigns as pins.
static func tour(wid: String) -> Dictionary:
	if wid.is_empty():
		return {}
	var maps := Atlas.world_maps(wid)
	var wm := {}
	for m: Dictionary in maps:
		if not str(m.get("asset_id", "")).is_empty():
			wm = m
			break
	if wm.is_empty():
		return {}
	var places := Atlas.world_places(wid)
	var things := places + Atlas.world_regions(wid)
	var stops: Array = []
	for p: Dictionary in places:
		if str(p.get("map_id", "")) == str(wm["id"]) and _pos(p.get("pos")) != null:
			stops.append({"name": str(p.get("name", "")), "pos": _pos(p["pos"]), "id": str(p.get("id", ""))})
	var pins: Array = []
	for c: Dictionary in Wiki.campaigns_of(wid):
		var at: Variant = party_on(str(c["id"]), wm, maps, things)
		if at != null:
			pins.append({"cid": str(c["id"]), "pos": at["pos"], "label": str(at["label"]), "color": color_of(str(c["id"])), "name": str(c.get("name", ""))})
	return {"asset_id": str(wm["asset_id"]), "map_id": str(wm["id"]), "aspect": Atlas.aspect(wm), "stops": order(stops), "pins": pins}


## Where the party of a campaign stands on the world map `wm`: {pos, label (place name or "")}, null = not placed
## or on a map that does not lead to the world map. A party on the map of a place counts as standing at that place.
static func party_on(cid: String, wm: Dictionary, maps: Array, places: Array) -> Variant:
	var st: Variant = Store.read_json(Atlas.path(cid), {})
	var party: Variant = (st as Dictionary).get("party", {}) if st is Dictionary else {}
	if not (party is Dictionary) or (party as Dictionary).is_empty():
		return null
	var map_id := str(party.get("map_id", ""))
	var pos: Variant = _pos(party.get("pos"))
	var label := ""
	var place_id := str(party.get("place_id", ""))
	for p: Dictionary in places:
		if not place_id.is_empty() and str(p.get("id", "")) == place_id:
			label = str(p.get("name", ""))
			if pos == null and str(p.get("map_id", "")) == map_id:
				pos = _pos(p.get("pos"))
	var depth := 0
	while map_id != str(wm["id"]) and depth < MAX_DEPTH:
		depth += 1
		var up := {}
		for p: Dictionary in places:
			if AtlasNest.leads_to(p, map_id):
				up = p
				break
		if up.is_empty():
			return null
		map_id = str(up.get("map_id", ""))
		pos = _pos(up.get("pos")) if up.has("pos") else AtlasLandDraw.middle(AtlasLand.unpack(up.get("points")))
		label = str(up.get("name", "")) if label.is_empty() else label
	if map_id != str(wm["id"]) or pos == null:
		return null
	return {"pos": pos, "label": label}


## Places in the order of a round trip: each time the nearest place not visited yet (from the first one).
static func order(stops: Array) -> Array:
	if stops.size() < 3:
		return stops.duplicate()
	var left := stops.duplicate()
	var out: Array = [left.pop_front()]
	while not left.is_empty():
		var here: Vector2 = out[out.size() - 1]["pos"]
		var best := 0
		for i in left.size():
			if here.distance_squared_to(left[i]["pos"]) < here.distance_squared_to(left[best]["pos"]):
				best = i
		out.append(left[best])
		left.remove_at(best)
	return out


## Index of the stop nearest to `pos` (-1 = no stops).
static func nearest(stops: Array, pos: Vector2) -> int:
	var best := -1
	for i in stops.size():
		if best < 0 or pos.distance_squared_to(stops[i]["pos"]) < pos.distance_squared_to(stops[best]["pos"]):
			best = i
	return best


static func _pos(v: Variant) -> Variant:
	if v is Array and (v as Array).size() >= 2:
		var p := Vector2(Store.f(v[0]), Store.f(v[1]))
		if p.x >= 0.0 and p.x <= 1.0 and p.y >= 0.0 and p.y <= 1.0:
			return p
	if v is Vector2:
		return v
	return null


# ================================================================ next steps after the guided setup

## The list "Next steps" of a campaign made by the guided setup (StartSetup): what is still missing, read from the data
## (nothing is ticked by hand). [{id, label, sub, done, cta}]; [] = the campaign does not exist.
static func checklist(cid: String) -> Array:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return []
	var wid := str(c.get("world_id", ""))
	var w := Wiki.get_world(wid)
	var has_map := not Atlas.world_maps(wid).is_empty()
	var has_place := not Atlas.world_places(wid).is_empty()
	if not has_place:
		for n: Dictionary in Notes.list_notes("*"):
			if Wiki.world_id_of(n) == wid and Wiki.is_place(n):
				has_place = true
				break
	var has_scene := false
	for s: Dictionary in Campaigns.list_sessions(cid):
		if not Campaigns.list_scenes(cid, str(s["id"])).is_empty():
			has_scene = true
			break
	return [
		{"id": "base", "label": I18n.t("World and campaign created"), "sub": "%s · %s" % [w.get("name", ""), c.get("name", "")], "done": true, "cta": ""},
		{"id": "map", "label": I18n.t("Add a world map"), "sub": I18n.t("Then the start screen wanders over your world"), "done": has_map, "cta": I18n.t("Choose map")},
		{"id": "place", "label": I18n.t("Create the first place in the wiki"), "sub": I18n.t("And mark it on the world map"), "done": has_place, "cta": I18n.t("Create place")},
		{"id": "scene", "label": I18n.t("Prepare the first scene"), "sub": I18n.t("For the first session"), "done": has_scene, "cta": I18n.t("Prepare")},
	]
