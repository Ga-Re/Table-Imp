class_name AtlasStroll
extends RefCounted
## The party inside a town: ways count in minutes, a part of the party can go its own way, a journey ends at the gate, and
## the district decides how likely an encounter is (AtlasTown.SAFETY, per hour).
##
## atlas.json of the campaign: groups [{id, characters [ids], map_id, pos, place_id, at (minute of the calendar this group has
##   reached, -1 = it is with the clock)}], stroll {map_id, who, day} (the last way, `day` like a day of AtlasTrip).
## `who` everywhere: "" = the party, else the id of a group. Whoever is in no group is with the party.
## The clock belongs to the party: a group that walks only gets ahead of it (at), the GM lets the clock follow (catch_up).

const CROSS := 20.0                      # minutes to walk across the map of a town without a scale
const CROSS_HOUSE := 2.0                 # … of a tavern, a temple


static func clean(d: Dictionary, map_ids: Dictionary) -> void:
	var out: Array = []
	var taken := {}
	for g: Variant in (d["groups"] if d.get("groups") is Array else []):
		if not (g is Dictionary) or not map_ids.has(str((g as Dictionary).get("map_id", ""))):
			continue
		Model.fill(g, {"id": Store.new_id(), "characters": [], "pos": [0.5, 0.5], "place_id": "", "at": -1})
		var ids: Array = (g["characters"] if g["characters"] is Array else []).filter(func(id: Variant) -> bool: return not taken.has(str(id)))
		g["characters"] = ids
		for id: Variant in ids:
			taken[str(id)] = true
		if not ids.is_empty():
			out.append(g)
	d["groups"] = out
	var s: Variant = d.get("stroll")
	if not (s is Dictionary) or not map_ids.has(str((s as Dictionary).get("map_id", ""))) or not ((s as Dictionary).get("day") is Dictionary):
		d["stroll"] = {}

# ================================================================ who is where

static func groups(cid: String) -> Array:
	return Atlas.state(cid)["groups"]


static func group(cid: String, who: String) -> Dictionary:
	for g: Dictionary in groups(cid):
		if str(g["id"]) == who:
			return g
	return {}


## {map_id, pos, place_id} of the party or a group ({} = on no map).
static func spot(cid: String, who: String) -> Dictionary:
	return Atlas.state(cid)["party"] if who.is_empty() else group(cid, who)


## The characters that walk together.
static func members(cid: String, who: String) -> Array:
	var away := {}
	for g: Dictionary in groups(cid):
		if who.is_empty() or str(g["id"]) == who:
			for id: Variant in g["characters"]:
				away[str(id)] = true
	return CampaignOps.party_of(cid).filter(func(ch: Dictionary) -> bool: return away.has(str(ch["id"])) != who.is_empty())


static func names(cid: String, who: String) -> String:
	return ", ".join(PackedStringArray(members(cid, who).map(func(ch: Dictionary) -> String: return str(ch["name"]))))


## "The party", or the names of a group.
static func title(cid: String, who: String) -> String:
	if who.is_empty():
		return I18n.t("The party")
	var t := names(cid, who)
	return t if not t.is_empty() else I18n.t("Group##party")


## These characters go their own way, from where they stand now. -> id of the group ("" = nobody would be left).
static func split(cid: String, ids: Array) -> String:
	var all := CampaignOps.party_of(cid).map(func(ch: Dictionary) -> String: return str(ch["id"]))
	var go := ids.map(func(id: Variant) -> String: return str(id)).filter(func(id: String) -> bool: return all.has(id))
	if go.is_empty():
		return ""
	var from := spot(cid, "")
	var at := -1
	for g: Dictionary in groups(cid):
		if (g["characters"] as Array).any(func(id: Variant) -> bool: return str(id) == go[0]):
			from = g
			at = Store.i(g["at"], -1)
	var rest := members(cid, "").filter(func(ch: Dictionary) -> bool: return not go.has(str(ch["id"])))
	if from.is_empty() or rest.is_empty():
		return ""
	var made := {"id": Store.new_id(), "characters": go, "map_id": str(from["map_id"]), "pos": (from["pos"] as Array).duplicate(), "place_id": str(from.get("place_id", "")), "at": at}
	var left: Array = []
	for g: Dictionary in groups(cid):
		g["characters"] = (g["characters"] as Array).filter(func(id: Variant) -> bool: return not go.has(str(id)))
		if not (g["characters"] as Array).is_empty():
			left.append(g)
	left.append(made)
	Atlas.state(cid)["groups"] = left
	Atlas.save(cid)
	return str(made["id"])


## The group is with the party again.
static func join(cid: String, who: String) -> void:
	Atlas.state(cid)["groups"] = groups(cid).filter(func(g: Dictionary) -> bool: return str(g["id"]) != who)
	Atlas.save(cid)


static func put(cid: String, who: String, map_id: String, pos: Vector2, place_id: String = "") -> void:
	if who.is_empty():
		if place_id.is_empty():
			Atlas.move_party(cid, map_id, pos)
		else:
			Atlas.party_to_place(cid, place_id)
		return
	var g := group(cid, who)
	if g.is_empty():
		return
	AtlasWalk.stop(cid)
	g.merge({"map_id": map_id, "pos": Atlas._pos(pos), "place_id": place_id}, true)
	Atlas.save(cid)


## Minute of the calendar a group has reached (never before the clock), -1 = the campaign has no calendar.
static func time_of(cid: String, who: String) -> int:
	if not CampaignSettings.module_on(cid, "calendar"):
		return -1
	var now := CampaignCalendar.now(cid)
	return maxi(now, Store.i(group(cid, who).get("at", -1), -1)) if not who.is_empty() else now


## The clock follows a group that is ahead.
static func catch_up(cid: String, who: String) -> void:
	var ahead := time_of(cid, who) - time_of(cid, "")
	if ahead > 0:
		CampaignCalendar.travel(cid, ahead)
	var g := group(cid, who)
	if not g.is_empty():
		g["at"] = -1
		Atlas.save(cid, "-")

# ================================================================ minutes

## Minutes to walk across the picture of a map that has no scale.
static func cross(cid: String, map_id: String) -> float:
	var own := Store.f(Atlas.get_map(cid, map_id).get("cross", 0.0))
	if own > 0.0:
		return own
	return CROSS if AtlasTown.kind(AtlasTown.kind_of(AtlasNest.owner(cid, map_id))).is_empty() else CROSS_HOUSE


## How far one walks in a minute, in a unit of length. Town maps are often in feet or metres.
static func per_minute(cid: String, unit: String) -> float:
	var quick := WorldPrefs.pace(cid, "normal", "km") / 39.0         # the world may have its own pace
	match unit.strip_edges().to_lower().trim_suffix("."):
		"m", "meter", "metre", "meters", "metres": return 80.0 * quick   # i18n-ok
		"ft", "feet", "foot", "fuß", "fuss": return 264.0 * quick   # i18n-ok
		"yd", "yard", "yards": return 88.0 * quick   # i18n-ok
	return (4.8 if Atlas.is_metric(unit) else 3.0) / 60.0 * quick


static func minutes(cid: String, map_id: String, points: PackedVector2Array) -> float:
	var m := Atlas.get_map(cid, map_id)
	if m.is_empty() or points.size() < 2:
		return 0.0
	if Atlas.has_scale(m):
		return Atlas.distance(m, points) / per_minute(cid, str(m["unit"]))
	return Atlas.path_length(m, points) * cross(cid, map_id)


static func text(mins: float) -> String:
	var n := maxi(1, roundi(mins))
	if mins < 0.75:
		return I18n.t("less than a minute")
	if n < 60:
		return I18n.t("%d minutes") % n if n > 1 else I18n.t("1 minute")
	return I18n.t("%d h %02d min") % [n / 60, n % 60]

# ================================================================ encounters

static func is_night(cid: String, t: int = -1) -> bool:
	if Atlas.is_world(cid) or not CampaignSettings.module_on(cid, "calendar"):
		return false
	return str(CampaignCalendar.light_state(cid, t if t >= 0 else CampaignCalendar.now(cid), false).get("phase", "")) == "night"


## The step of AtlasTown.SAFETY at a spot ([] = nobody said).
static func safety_at(cid: String, map_id: String, pos: Vector2, night: bool) -> Array:
	var pages := WorldLocal.chain(Atlas.world_of(cid), WorldLocal._page_at(cid, map_id, pos, ""))
	var s := AtlasTown.safety(Atlas.world_of(cid), pages, night)
	var state := AtlasNews.of(cid, pages)
	if s.is_empty() and not state.is_empty() and Store.f(state["risk"], 100.0) > 100.0:
		s = AtlasTown.step(AtlasTown.SAFETY, "uneasy")       # nobody said how safe it is, but there is a siege
	return s


## What a siege, a festival … does to the encounters at a spot (1 = nothing).
static func unrest(cid: String, map_id: String, pos: Vector2) -> float:
	var state := AtlasNews.at(cid, WorldLocal._page_at(cid, map_id, pos, ""))
	return Store.f(state["risk"], 100.0) / 100.0 if not state.is_empty() else 1.0


## What a way leads through: {minutes, chance (percent for the whole way), parts [{title, minutes, step, pos, risk}]}.
static func plan(cid: String, map_id: String, points: PackedVector2Array, night: bool) -> Dictionary:
	var out := {"minutes": minutes(cid, map_id, points), "chance": 0.0, "parts": []}
	var m := Atlas.get_map(cid, map_id)
	if m.is_empty() or points.is_empty():
		return out
	var n := 24 if points.size() > 1 else 1
	var calm := 1.0
	for i in n:
		var pos := AtlasLand.cut(m, points, 0.0, (i + 0.5) / n)[-1] if n > 1 else points[0]
		var r := AtlasLand.region_at(cid, map_id, pos)
		var parts: Array = out["parts"]
		if parts.is_empty() or str(parts[-1]["id"]) != str(r.get("id", "")):
			parts.append({"id": str(r.get("id", "")), "title": str(r.get("name", AtlasNest.owner(cid, map_id).get("name", ""))), "minutes": 0.0,
				"step": safety_at(cid, map_id, pos, night), "pos": pos, "risk": 0.0})
		parts[-1]["minutes"] += float(out["minutes"]) / n
	for p: Dictionary in out["parts"]:
		p["risk"] = risk(p["step"], float(p["minutes"]) * unrest(cid, map_id, p["pos"]))
		calm *= 1.0 - float(p["risk"]) / 100.0
	out["chance"] = (1.0 - calm) * 100.0
	return out


## Chance in percent for a time in a district.
static func risk(step: Array, mins: float) -> float:
	return (1.0 - pow(1.0 - float(step[2]) / 100.0, mins / 60.0)) * 100.0 if not step.is_empty() else 0.0

# ================================================================ walking

## The party or a group walks a way in a town. The clock moves on with the party when the GM wants that (travel.town_clock).
## opts (tests): d100, seed. Returns the entry with its possible encounter: only a suggestion, the GM decides.
static func go(cid: String, who: String, map_id: String, points: PackedVector2Array, opts: Dictionary = {}) -> Dictionary:
	var m := Atlas.get_map(cid, map_id)
	if points.size() < 2 or m.is_empty():
		return {}
	AtlasWalk.stop(cid)
	var way := plan(cid, map_id, points, is_night(cid, time_of(cid, who)))
	var st := Atlas.state(cid)
	var end := points[points.size() - 1]
	var target := AtlasTrip.place_near(cid, map_id, end)
	var stand := {"map_id": map_id, "pos": Atlas._pos(end), "place_id": str(target.get("id", ""))}
	if who.is_empty():
		if AtlasTrip.is_on(cid):
			AtlasTrip._archive(cid)
		st["party"] = stand
		st["trail"] = {"map_id": map_id, "points": AtlasLand.pack(points), "days": 0.0}
	else:
		group(cid, who).merge(stand, true)
	return _pass(cid, who, map_id, way, maxi(1, roundi(float(way["minutes"]))), points, opts)


## Time passes where they stand.
static func wait(cid: String, who: String, mins: int, opts: Dictionary = {}) -> Dictionary:
	var here := spot(cid, who)
	if here.is_empty() or mins <= 0:
		return {}
	AtlasWalk.stop(cid)
	var points := PackedVector2Array([Store.v2(here["pos"])])
	var way := plan(cid, str(here["map_id"]), points, is_night(cid, time_of(cid, who)))
	way["minutes"] = float(mins)
	(way["parts"][0] as Dictionary)["risk"] = risk(way["parts"][0]["step"], mins * unrest(cid, str(here["map_id"]), points[0]))
	way["chance"] = way["parts"][0]["risk"]
	return _pass(cid, who, str(here["map_id"]), way, mins, points, opts)


static func _pass(cid: String, who: String, map_id: String, way: Dictionary, mins: int, points: PackedVector2Array, opts: Dictionary) -> Dictionary:
	var st := Atlas.state(cid)
	var cal := CampaignSettings.module_on(cid, "calendar")
	var from := time_of(cid, who)
	var clock := cal and who.is_empty() and bool((st["travel"] as Dictionary)["town_clock"])
	var day := _meeting(cid, map_id, way, from, opts)
	day["label"] = (CalendarDef.time_text(from, CampaignCalendar.defn(cid)) + " · " if cal else "") + title(cid, who) + " · " + text(mins)
	st["stroll"] = {"map_id": map_id, "who": who, "day": day}
	if not who.is_empty() and cal:
		group(cid, who)["at"] = from + mins
	if points.size() > 1:
		AtlasWalk.start(cid, Atlas.get_map(cid, map_id), points, 0.0, 0.0, {"who": who, "label": text(mins), "end": text(mins), "minutes": mins if clock else 0})
	Atlas.save(cid)
	if clock:
		CampaignCalendar.travel(cid, mins)
		Atlas._step_took(cid, mins)
	return day


static func _meeting(cid: String, map_id: String, way: Dictionary, t: int, opts: Dictionary) -> Dictionary:
	var parts: Array = way["parts"]
	var chance := float(way["chance"]) if bool((Atlas.state(cid)["travel"] as Dictionary)["suggest"]) else 0.0
	var dice := int(opts.get("d100", 0))
	if dice <= 0:
		dice = randi_range(1, 100)
	# where it happens: the more dangerous the district, the more likely there
	var at: Dictionary = parts[0]
	var sum := 0.0
	for p: Dictionary in parts:
		sum += float(p["risk"])
	var pick := randf() * sum
	for p: Dictionary in parts:
		pick -= float(p["risk"])
		if pick <= 0.0 and float(p["risk"]) > 0.0:
			at = p
			break
	var day := {"date": t, "pos": Atlas._pos(at["pos"]), "where": str(at["title"]), "region": str(at["title"]), "chance": chance, "roll": dice,
		"hit": chance > 0.0 and dice <= maxi(1, roundi(chance)), "result": {}}
	Model.fill(day, {"effort": 1.0, "weather": {}, "terrain": "", "decided": "", "means": "", "scene_id": ""})
	if day["hit"]:
		var o := opts.duplicate()
		o["night"] = is_night(cid, t)
		day["result"] = AtlasMeet.suggest(cid, map_id, at["pos"], AtlasTrip._rule(cid, map_id, AtlasLand.region_at(cid, map_id, at["pos"])), o)
	return day


static func last(cid: String, map_id: String) -> Dictionary:
	var s: Dictionary = Atlas.state(cid)["stroll"]
	return s if str(s.get("map_id", "")) == map_id else {}

# ================================================================ in at the gate, out again

## The town (place with a map of its own) somebody stands at from outside ({} = none).
static func door(cid: String, who: String) -> Dictionary:
	var here := spot(cid, who)
	var p := Atlas.get_place(cid, str(here.get("place_id", "")))
	return p if not AtlasNest.detail(cid, p).is_empty() else {}


## Where one can come in: the gates and harbours on the maps of a town.
static func gates(cid: String, town: Dictionary) -> Array:
	var out: Array = []
	for l: Dictionary in AtlasNest.maps_of(cid, town):
		out.append_array(Atlas.places_of(cid, str(l["map_id"])).filter(func(p: Dictionary) -> bool: return AtlasTown.kind_of(p) in ["gate", "harbour"]))
	return out


## Onto the map of the town: at one of its places ("" = in the middle). The trail of the journey stays on the larger map.
static func enter(cid: String, who: String, town: Dictionary, place_id: String = "") -> String:
	var p := Atlas.get_place(cid, place_id)
	var map_id := str(p["map_id"]) if not p.is_empty() else AtlasNest.detail(cid, town)
	if map_id.is_empty():
		return ""
	if not who.is_empty():
		put(cid, who, map_id, Store.v2(p.get("pos", [0.5, 0.5])), place_id)
		return map_id
	var trail: Dictionary = Atlas.state(cid)["trail"]
	AtlasWalk.stop(cid)
	Atlas.state(cid)["party"] = {"map_id": map_id, "pos": Atlas._pos(Store.v2(p.get("pos", [0.5, 0.5]))), "place_id": place_id}
	Atlas.state(cid)["trail"] = trail
	var m := Atlas.get_map(cid, map_id)
	if AtlasVeil.follows_party(m):
		var at := Store.v2(p.get("pos", [0.5, 0.5]))
		AtlasVeil.stroke(cid, m, at, at, AtlasVeil.sight(m))
		AtlasVeil.keep(cid, m)
	Atlas.save(cid)
	return map_id


## Back to the larger map, onto the town there. -> its map ("" = there is none)
static func leave(cid: String, who: String) -> String:
	var up := AtlasNest.owner(cid, str(spot(cid, who).get("map_id", "")))
	if up.is_empty() or AtlasLand.is_region(up):
		return ""
	put(cid, who, str(up["map_id"]), Store.v2(up["pos"]), str(up["id"]))
	return str(up["map_id"])
