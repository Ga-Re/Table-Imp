class_name AtlasTrip
extends RefCounted
## A journey day by day, and the journeys of the past. Data in atlas.json:
##   trip: {map_id, points, f (share of the way that is done), from, to, start (calendar minute, -1 = none), log: [day …],
##          label (counter on the player display)} ({} = not on the road)
##   journeys: [{id, map_id, points, days, from, to, start, end, log}] the oldest first
##   day = {effort (1 = full way, 0.5, 0 = rest), date (minute), weather: {icon, label, temp} ({} = none), where, region, terrain, pos,
##          chance, roll (d100), hit (there is an encounter), decided ("" = the GM has not said yet, "yes", "no"),
##          result (see AtlasMeet), scene_id, means}
## Every go() is one undo step and moves the calendar.

const MAX_JOURNEYS := 60
const EFFORTS := [["Full way", 1.0], ["Half the way", 0.5], ["Day of rest", 0.0]]


static func clean(d: Dictionary, map_ids: Dictionary) -> void:
	var t: Variant = d["trip"]
	if not (t is Dictionary) or not map_ids.has(str((t as Dictionary).get("map_id", ""))) or not (t.get("points") is Array) or (t["points"] as Array).size() < 2:
		d["trip"] = {}
	else:
		_fill(t)
		t["f"] = clampf(Store.f(t.get("f", 0.0)), 0.0, 1.0)
	var out: Array = []
	for j: Variant in (d["journeys"] if d["journeys"] is Array else []):
		if j is Dictionary and map_ids.has(str((j as Dictionary).get("map_id", ""))) and j.get("points") is Array and (j["points"] as Array).size() >= 2:
			_fill(j)
			out.append(j)
	d["journeys"] = out


static func _fill(t: Dictionary) -> void:
	Model.fill(t, {"id": Store.new_id(), "f": 1.0, "from": "", "to": "", "start": -1, "end": -1, "days": 0.0, "log": [], "label": ""})
	if str(t["id"]).is_empty():
		t["id"] = Store.new_id()
	if not (t["log"] is Array):
		t["log"] = []
	t["log"] = (t["log"] as Array).filter(func(e: Variant) -> bool: return e is Dictionary)
	for e: Dictionary in t["log"]:
		Model.fill(e, {"effort": 1.0, "date": -1, "weather": {}, "where": "", "region": "", "terrain": "", "pos": [0.5, 0.5], "chance": 0.0, "roll": 0, "hit": false, "decided": "", "means": "", "result": {}, "scene_id": ""})
		if not (e["result"] is Dictionary):
			e["result"] = {}
		if not (e["weather"] is Dictionary):
			e["weather"] = {}


static func of(cid: String) -> Dictionary:
	return Atlas.state(cid)["trip"]


static func is_on(cid: String, map_id: String = "") -> bool:
	var t := of(cid)
	return not t.is_empty() and (map_id.is_empty() or str(t["map_id"]) == map_id)


static func way(t: Dictionary) -> PackedVector2Array:
	return AtlasLand.unpack(t["points"])


static func name_of(t: Dictionary) -> String:
	if str(t["from"]).is_empty() and str(t["to"]).is_empty():
		return I18n.t("Journey")
	return "%s → %s" % [t["from"] if not str(t["from"]).is_empty() else "…", t["to"] if not str(t["to"]).is_empty() else "…"]


static func place_near(cid: String, map_id: String, pos: Vector2) -> Dictionary:
	for p: Dictionary in Atlas.places_of(cid, map_id):
		if Store.v2(p["pos"]).distance_to(pos) < 0.0005:
			return p
	return {}


static func _now(cid: String) -> int:
	return CampaignCalendar.now(cid) if CampaignSettings.module_on(cid, "calendar") else -1

# ================================================================ on the road

## Set out: the party stands at the beginning, go() walks the days.
static func set_out(cid: String, map_id: String, points: PackedVector2Array) -> bool:
	var m := Atlas.get_map(cid, map_id)
	if points.size() < 2 or not Atlas.has_scale(m):
		return false
	if is_on(cid):
		_archive(cid)
	AtlasWalk.stop(cid)
	var st := Atlas.state(cid)
	var from := place_near(cid, map_id, points[0])
	st["trip"] = {"map_id": map_id, "points": AtlasLand.pack(points), "f": 0.0, "from": str(from.get("name", "")),
		"to": str(place_near(cid, map_id, points[points.size() - 1]).get("name", "")), "start": _now(cid), "log": [], "label": ""}
	_fill(st["trip"])
	st["party"] = {"map_id": map_id, "pos": Atlas._pos(points[0]), "place_id": str(from.get("id", ""))}
	st["trail"] = {}
	Atlas.save(cid)
	return true


static func plan_of(cid: String) -> Dictionary:
	var t := of(cid)
	return AtlasLand.plan(cid, str(t["map_id"]), way(t))


## Travel days that are still to walk.
static func days_left(cid: String) -> float:
	if not is_on(cid):
		return 0.0
	var p := plan_of(cid)
	return maxf(0.0, float(p["days"]) - AtlasLand.days_at(p, Store.f(of(cid)["f"])))


## The next day (effort: EFFORTS), or with until_event day after day until there is an encounter or the party arrives.
## opts (tests): d100 [one number per day], seed. Returns the days that passed.
static func go(cid: String, effort: float = 1.0, until_event: bool = false, opts: Dictionary = {}) -> Array:
	if not is_on(cid):
		return []
	AtlasWalk.stop(cid)
	var t := of(cid)
	var m := Atlas.get_map(cid, str(t["map_id"]))
	var points := way(t)
	var plan := plan_of(cid)
	if float(plan["days"]) <= 0.0:
		return []
	var f0 := Store.f(t["f"])
	if not (t["log"] as Array).is_empty() and bool(t["log"][-1]["hit"]) and str(t["log"][-1]["decided"]).is_empty():
		t["log"][-1]["decided"] = "no"       # the party went on: the suggestion did not happen
	var minutes := 0
	var passed: Array = []
	while passed.size() < 400:
		var day := _day(cid, t, m, points, plan, effort, minutes, (opts.get("d100", []) as Array)[passed.size()] if passed.size() < (opts.get("d100", []) as Array).size() else 0, opts)
		minutes += int(day["minutes"])
		day.erase("minutes")
		passed.append(day)
		(t["log"] as Array).append(day)
		if Store.f(t["f"]) >= 1.0 or not until_event or bool(day["hit"]) or effort <= 0.0:
			break
	var f1 := Store.f(t["f"])
	var n := (t["log"] as Array).size()
	var all := n + ceili(maxf(0.0, float(plan["days"]) - AtlasLand.days_at(plan, f1)) - 0.001)
	var label := I18n.t("Day %d of %d##journey") % [n, all]
	var weather: Dictionary = passed.back()["weather"]
	if not weather.is_empty():
		label += " · %s, %s" % [weather["label"], weather["temp"]]
	t["label"] = label
	var st := Atlas.state(cid)
	var place := place_near(cid, str(t["map_id"]), points[points.size() - 1]) if f1 >= 1.0 else {}
	var pos := points[points.size() - 1] if f1 >= 1.0 else AtlasLand.cut(m, points, 0.0, f1)[-1] if f1 > 0.0 else points[0]
	st["party"] = {"map_id": str(t["map_id"]), "pos": Atlas._pos(pos), "place_id": str(place.get("id", "")) if f1 > 0.0 else str((st["party"] as Dictionary).get("place_id", ""))}
	if f1 > 0.0:
		st["trail"] = {"map_id": str(t["map_id"]), "points": AtlasLand.pack(AtlasLand.cut(m, points, 0.0, f1)), "days": float(n)}
	if f1 > f0:
		AtlasWalk.start(cid, m, AtlasLand.cut(m, points, f0, f1), float(passed.size()), 0.0,
			{"before": AtlasLand.cut(m, points, 0.0, f0) if f0 > 0.0 else PackedVector2Array(), "label": label,
			"end": (I18n.t("Arrived after one day") if n == 1 else I18n.t("Arrived after %d days") % n) if f1 >= 1.0 else label,
			"minutes": minutes if minutes > 0 and CampaignSettings.module_on(cid, "calendar") else 0})
	if f1 >= 1.0:
		_archive(cid, minutes)
	Atlas.save(cid)
	if minutes > 0 and CampaignSettings.module_on(cid, "calendar"):
		CampaignCalendar.travel(cid, minutes)
		Atlas._step_took(cid, minutes)
	return passed


static func _day(cid: String, t: Dictionary, m: Dictionary, points: PackedVector2Array, plan: Dictionary, effort: float, before: int, d100: int, opts: Dictionary) -> Dictionary:
	var f0 := Store.f(t["f"])
	var d0 := AtlasLand.days_at(plan, f0)
	var d1 := minf(float(plan["days"]), d0 + effort)
	var arrives := effort > 0.0 and float(plan["days"]) - d1 < 0.02
	var f1 := 1.0 if arrives else AtlasLand.share_at(plan, d1)
	var hours := 24.0 if bool(plan["water"]) else Atlas.hours_per_day(cid)
	var minutes := maxi(1, roundi((float(plan["days"]) - d0) * hours * 60.0)) if arrives else 1440
	# what happens, happens somewhere on the way of this day
	var rng := RandomNumberGenerator.new()
	if opts.has("seed"):
		rng.seed = int(opts["seed"]) + (t["log"] as Array).size()
	else:
		rng.randomize()
	var f := lerpf(f0, f1, rng.randf_range(0.15, 0.85))
	var spot := AtlasLand.cut(m, points, 0.0, f)[-1] if f > 0.0 else points[0]
	t["f"] = f1
	var day := {"effort": effort, "date": -1, "weather": {}, "pos": Atlas._pos(spot), "scene_id": "", "minutes": minutes, "means": str(AtlasLand.means(cid)["label"])}
	if CampaignSettings.module_on(cid, "calendar"):
		day["date"] = CampaignCalendar.now(cid) + before
		if CampaignSettings.module_on(cid, "weather"):
			var w := CampaignCalendar.weather_state(cid, int(day["date"]) + mini(minutes, 480) / 2)
			if bool(w.get("enabled", false)):
				day["weather"] = {"icon": w["icon"], "label": w["label"], "temp": w["temp_text"]}
	day.merge(roll(cid, str(t["map_id"]), spot, d100, opts))
	var on := AtlasLand.route_near(cid, str(t["map_id"]), spot, AtlasLand.NEAR)
	if not on.is_empty():
		day["where"] = AtlasLand.title(on["route"]) + ("" if str(day["region"]).is_empty() else " · " + str(day["region"]))
	return day


## Does something happen at this spot today? {where, region, terrain, chance, roll, hit, result}. It is only a suggestion:
## the GM decides (decide()). d100: 0 = roll.
static func roll(cid: String, map_id: String, pos: Vector2, d100: int = 0, opts: Dictionary = {}) -> Dictionary:
	var r := AtlasLand.region_at(cid, map_id, pos)
	var rule := _rule(cid, map_id, r)
	var chance := clampf(Store.f(rule.get("chance", 0.0)), 0.0, 100.0) if bool((Atlas.state(cid)["travel"] as Dictionary)["suggest"]) else 0.0
	var dice := d100 if d100 > 0 else randi_range(1, 100)
	var out := {"where": AtlasLand.title(r), "region": str(r.get("name", "")), "terrain": str(r.get("terrain", "")), "chance": chance, "roll": dice,
		"hit": chance > 0.0 and dice <= roundi(chance), "decided": "", "result": {}}
	if out["hit"]:
		out["result"] = AtlasMeet.suggest(cid, map_id, pos, rule, opts)
	return out


static func _rule(cid: String, map_id: String, region: Dictionary) -> Dictionary:
	return region if not region.is_empty() else Atlas.get_map(cid, map_id).get("wild", {})


static func encounter_text(day: Dictionary) -> String:
	if not bool(day["hit"]) or str(day["decided"]) == "no":
		return I18n.t("No encounter") + (" (%s)" % (I18n.t("rolled %d, up to %d needed") % [Store.i(day["roll"]), roundi(Store.f(day["chance"]))]) if Store.f(day["chance"]) > 0.0 and not bool(day["hit"]) else "")
	if (day["result"] as Dictionary).is_empty():
		return I18n.t("The encounter table of this land no longer exists.")
	var who := AtlasMeet.enemies_text(day["result"])
	var title := AtlasMeet.title_of(day["result"])
	return title if who.is_empty() or who == title else "%s: %s" % [title, who]


## Another suggestion for a day.
static func reroll(cid: String, map_id: String, day: Dictionary) -> void:
	var pos := Store.v2(day["pos"])
	set_encounter(cid, day, AtlasMeet.suggest(cid, map_id, pos, _rule(cid, map_id, AtlasLand.region_at(cid, map_id, pos)), {"not": str((day["result"] as Dictionary).get("prepared_id", ""))}), "")


## The GM puts an encounter on a day (chosen, made or suggested).
static func set_encounter(cid: String, day: Dictionary, result: Dictionary, decided: String = "yes") -> void:
	day["hit"] = true
	day["result"] = result
	day["decided"] = ""
	day["scene_id"] = ""
	if decided.is_empty():
		Atlas.save(cid)
	else:
		decide(cid, day, decided == "yes")


## It happens, or it does not.
static func decide(cid: String, day: Dictionary, happens: bool) -> void:
	day["decided"] = "yes" if happens else "no"
	var mine := AtlasMeet.get_one(cid, str((day["result"] as Dictionary).get("prepared_id", "")))
	if happens and not mine.is_empty():
		mine["used"] = Store.i(mine["used"]) + 1
	Atlas.save(cid)


## The rest of the way at once would be go(cid, 1, true) in a loop; this ends the journey where the party stands.
static func stop_here(cid: String) -> void:
	if is_on(cid):
		AtlasWalk.stop(cid)
		_archive(cid)
		Atlas.save(cid)


## The trip becomes a journey of the past (nothing is kept when the party never left).
static func _archive(cid: String, minutes: int = 0) -> void:
	var st := Atlas.state(cid)
	var t: Dictionary = st["trip"]
	st["trip"] = {}
	if t.is_empty() or Store.f(t["f"]) <= 0.0:
		return
	var m := Atlas.get_map(cid, str(t["map_id"]))
	var done := Store.f(t["f"]) >= 1.0
	remember(cid, {"map_id": str(t["map_id"]), "points": t["points"] if done else AtlasLand.pack(AtlasLand.cut(m, way(t), 0.0, Store.f(t["f"]))),
		"days": float((t["log"] as Array).size()), "from": t["from"], "to": t["to"] if done else "", "start": t["start"],
		"end": CampaignCalendar.now(cid) + minutes if CampaignSettings.module_on(cid, "calendar") else -1, "log": t["log"]})

# ================================================================ journeys of the past

static func remember(cid: String, j: Dictionary) -> void:
	var st := Atlas.state(cid)
	j["id"] = Store.new_id()
	_fill(j)
	(st["journeys"] as Array).append(j)
	while (st["journeys"] as Array).size() > MAX_JOURNEYS:
		(st["journeys"] as Array).pop_front()
	if not (st["trail"] as Dictionary).is_empty():
		st["trail"]["journey"] = j["id"]     # the trail on the map is this journey


static func journeys_of(cid: String, map_id: String) -> Array:
	return (Atlas.state(cid)["journeys"] as Array).filter(func(j: Dictionary) -> bool: return str(j["map_id"]) == map_id)


static func forget(cid: String, id: String) -> void:
	var st := Atlas.state(cid)
	st["journeys"] = (st["journeys"] as Array).filter(func(j: Dictionary) -> bool: return str(j["id"]) != id)
	if str((st["trail"] as Dictionary).get("journey", "")) == id:
		st["trail"] = {}
	Atlas.save(cid)


## "4 days"; since = after "for" ("on the road for 4 days"), German needs another case there.
static func days_text(days: float, since: bool = false) -> String:
	var n := MapGeo.format_distance(days, "")
	if absf(days - 1.0) < 0.05:
		return I18n.t("one day##since") if since else I18n.t("one day##duration")
	return I18n.t("%s days##since") % n if since else I18n.t("%s days##duration") % n


static func date_text(cid: String, minute: int) -> String:
	return CampaignCalendar.date_text(cid, minute) if minute >= 0 and CampaignSettings.module_on(cid, "calendar") else ""


static func day_line(cid: String, day: Dictionary) -> String:
	var parts := PackedStringArray()
	if Store.f(day["effort"]) <= 0.0:
		parts.append(I18n.t("Day of rest"))
	if not (day["weather"] as Dictionary).is_empty():
		parts.append("%s, %s" % [day["weather"]["label"], day["weather"]["temp"]])
	parts.append(str(day["where"]) if not str(day["where"]).is_empty() else AtlasLand.title({}))
	if bool(day["hit"]) and str(day["decided"]) != "no":
		parts.append(encounter_text(day))
	return " · ".join(parts)


## The journey as a note (Markdown).
static func diary(cid: String, j: Dictionary) -> String:
	var out := PackedStringArray()
	var from := date_text(cid, Store.i(j["start"], -1))
	var to := date_text(cid, Store.i(j["end"], -1))
	if not from.is_empty():
		out.append("*%s*\n" % (from if from == to or to.is_empty() else "%s – %s" % [from, to]))
	for i in (j["log"] as Array).size():
		var day: Dictionary = j["log"][i]
		var date := date_text(cid, Store.i(day["date"], -1))
		out.append("- **%s**%s: %s" % [I18n.t("Day %d") % (i + 1), " (%s)" % date if not date.is_empty() else "", day_line(cid, day)])
	return "\n".join(out)

# ================================================================ scenes

## The scene of an encounter at its spot of the map: the one the GM has prepared, else a new one in the running or the next
## session. {} = none could be made.
static func make_scene(cid: String, map_id: String, day: Dictionary) -> Dictionary:
	if Atlas.get_map(cid, map_id).is_empty():
		return {}
	var result: Dictionary = day["result"]
	var mood := str(result.get("mood", "neutral"))
	var mine := AtlasMeet.get_one(cid, str(result.get("prepared_id", "")))
	var sc := Campaigns.find_scene(str(mine.get("scene_id", ""))) if not str(mine.get("scene_id", "")).is_empty() else {}
	if not sc.is_empty() and bool(mine["repeat"]) and Store.i(mine["used"]) > 1:
		sc = CampaignOps.duplicate_scene(sc)          # it happened before: the old scene keeps its state
	if sc.is_empty():
		sc = scene_for(cid, result)
		if sc.is_empty():
			return {}
	var tag := "encounter%s" % sc["id"]
	var p := Atlas.add_place(cid, map_id, Store.v2(day["pos"]), str(sc["title"]), tag)
	p["icon"] = {"hostile": "swords", "friendly": "tent"}.get(mood, "footprints")
	p["color"] = {"hostile": Atlas.COLORS[1], "friendly": Atlas.COLORS[2]}.get(mood, Atlas.COLORS[3])
	day["scene_id"] = str(sc["id"])
	day["decided"] = "yes"
	Atlas.set_scene_place(sc, str(p["id"]), tag)
	Atlas.save(cid, tag)
	return sc


## A new scene with the text and the enemies of an encounter.
static func scene_for(cid: String, result: Dictionary) -> Dictionary:
	var kind := str({"hostile": "combat", "friendly": "social"}.get(str(result.get("mood", "")), "exploration"))
	var sc := CampaignOps.create_scene(cid, _session_for(cid), AtlasMeet.title_of(result), kind)
	if not sc.is_empty():
		sc["encounter"] = CampaignTableRoll.entries(result)
		sc["description"] = str(result.get("text", ""))
		Campaigns.save_scene(sc)
	return sc


## The session being played, else the first one that is not over, else a new one.
static func _session_for(cid: String) -> String:
	var running := Play.active_scene()
	if str(running.get("campaign_id", "")) == cid:
		return str(running["session_id"])
	var next := ""
	for s in Campaigns.list_sessions(cid):
		if str(s.get("status", "")) == "running":
			return str(s["id"])
		if next.is_empty() and str(s.get("status", "")) != "done":
			next = str(s["id"])
	return next if not next.is_empty() else str(CampaignOps.create_session(cid)["id"])
