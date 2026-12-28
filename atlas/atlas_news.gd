class_name AtlasNews
extends RefCounted
## What is going on in a town, for one campaign (atlas.json):
##   town_states: {page id: {key (STATES), price (percent on everything), risk (percent of the usual encounters), until (minute of
##                 the calendar, 0 = until the GM ends it), music, sounds, weather ("" = as always)}}
##   notices: [{id, page_id, kind "rumour" | "job", title, text, secret (only the GM: is it true, who told it), giver, reward,
##              public (on the phones), quest_id}]
## A state counts for everything that lies in the town: prices (CampaignMoney.prices), opening hours (AtlasTown.hours_at),
## encounters (AtlasStroll.plan), mood (WorldMood.here). The app shows it, the GM decides when it begins and ends.

## [key, label, symbol, colour, prices %, encounters %, kinds that close, what it does]
const STATES := [
	["siege", "Siege", "swords", "#d9604f", 200, 200, ["gate", "harbour"], "The gates are closed, everything is dear."],
	["festival", "Festival##town", "music", "#e0a84a", 110, 120, [], "Taverns, inns and the market are open day and night."],
	["plague", "Plague", "skull", "#8fae5a", 140, 60, ["market", "tavern", "inn", "guildhall", "library"], "Markets, taverns and guild houses are closed, the streets are empty."],
	["curfew", "Curfew", "moon", "#7f8fd8", 100, 150, [], "Everything is closed from 20:00 to 06:00."],
	["riot", "Riots", "flame", "#e07a3f", 130, 300, ["bank", "town_hall", "magic_shop"], "The streets are dangerous, rich houses keep their doors shut."]]
const NIGHT := [20 * 60, 6 * 60]         # curfew


static func clean(d: Dictionary) -> void:
	d["town_states"] = d["town_states"] if d["town_states"] is Dictionary else {}
	for k: String in (d["town_states"] as Dictionary).keys():
		if not (d["town_states"][k] is Dictionary) or info(str(d["town_states"][k].get("key", ""))).is_empty():
			d["town_states"].erase(k)
		else:
			Model.fill(d["town_states"][k], blank(str(d["town_states"][k]["key"])))
	d["notices"] = (d["notices"] as Array).filter(func(n: Variant) -> bool: return n is Dictionary and (n as Dictionary).has("id")) if d["notices"] is Array else []
	for n: Dictionary in d["notices"]:
		Model.fill(n, blank_notice())


static func info(key: String) -> Array:
	for s: Array in STATES:
		if s[0] == key:
			return s
	return []


static func blank(key: String) -> Dictionary:
	var i := info(key)
	return {"key": key, "price": float(i[4]) if not i.is_empty() else 100.0, "risk": float(i[5]) if not i.is_empty() else 100.0, "until": 0, "music": "", "sounds": [], "weather": ""}

# ================================================================ states

## The state of the nearest page of a chain (WorldLocal.chain), {} = everything as usual.
static func of(cid: String, pages: PackedStringArray) -> Dictionary:
	if cid.is_empty() or Atlas.is_world(cid):
		return {}
	var all: Dictionary = Atlas.state(cid)["town_states"]
	if all.is_empty():
		return {}
	for pid in pages:
		if all.has(pid) and not is_over(cid, all[pid]):
			return all[pid]
	return {}


static func at(cid: String, page_id: String) -> Dictionary:
	return of(cid, WorldLocal.chain(WorldPrefs.world_for(cid), page_id)) if not Atlas.is_world(cid) and not (Atlas.state(cid)["town_states"] as Dictionary).is_empty() else {}


static func is_over(cid: String, e: Dictionary) -> bool:
	return Store.i(e["until"]) > 0 and CampaignSettings.module_on(cid, "calendar") and CampaignCalendar.now(cid) >= Store.i(e["until"])


static func set_state(cid: String, page_id: String, e: Dictionary) -> void:
	if e.is_empty():
		(Atlas.state(cid)["town_states"] as Dictionary).erase(page_id)
	else:
		Atlas.state(cid)["town_states"][page_id] = e
	Atlas.save(cid)


static func closes(e: Dictionary, kind: String) -> bool:
	return not e.is_empty() and (info(str(e["key"]))[6] as Array).has(kind)


## Opening times [[from, to]] (absolute minutes) as the state changes them.
static func change_hours(e: Dictionary, kind: String, times: Array, day: int) -> Array:
	match str(e.get("key", "")):
		"festival":
			return [[(day - 1) * 1440, (day + 9) * 1440]] if kind in ["tavern", "inn", "market"] and not times.is_empty() else times
		"curfew":
			var out: Array = []
			for d in range(day - 1, day + 10):
				for s: Array in times:
					var from := maxi(int(s[0]), d * 1440 + int(NIGHT[1]))
					var to := mini(int(s[1]), d * 1440 + int(NIGHT[0]))
					if from < to:
						out.append([from, to])
			return out
	return times


## "Siege · until 4 Hammer" for buttons.
static func text(cid: String, e: Dictionary) -> String:
	var out := I18n.t(str(info(str(e["key"]))[1]))
	if Store.i(e["until"]) > 0 and CampaignSettings.module_on(cid, "calendar"):
		out += " · " + I18n.t("until %s") % CalendarDef.date_text(CampaignCalendar.defn(cid), Store.i(e["until"]))
	return out

# ================================================================ notices

static func blank_notice() -> Dictionary:
	return {"id": "", "page_id": "", "kind": "rumour", "title": "", "text": "", "secret": "", "giver": "", "reward": "", "public": false, "quest_id": ""}


static func notices(cid: String, page_id: String) -> Array:
	return (Atlas.state(cid)["notices"] as Array).filter(func(n: Dictionary) -> bool: return str(n["page_id"]) == page_id)


static func notice(cid: String, id: String) -> Dictionary:
	for n: Dictionary in Atlas.state(cid)["notices"]:
		if str(n["id"]) == id:
			return n
	return {}


static func add(cid: String, page_id: String, fields: Dictionary) -> Dictionary:
	var n := blank_notice()
	n.merge(fields, true)
	n.merge({"id": Store.new_id(), "page_id": page_id}, true)
	(Atlas.state(cid)["notices"] as Array).append(n)
	Atlas.save(cid)
	return n


static func remove(cid: String, id: String) -> void:
	Atlas.state(cid)["notices"] = (Atlas.state(cid)["notices"] as Array).filter(func(n: Dictionary) -> bool: return str(n["id"]) != id)
	Atlas.save(cid)


## A new rumour or job; places of the larger map stand in for the invented ones.
static func generate(cid: String, page_id: String, kind: String, seed_v: int = -1) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = seed_v if seed_v >= 0 else randi()
	if kind == "rumour":
		var made := GenEngine.rumour({}, r.randi())
		return {"kind": "rumour", "title": I18n.t("Rumour"), "text": GenEngine.field_text(made, "rumour"), "secret": "%s · %s" % [GenEngine.field_text(made, "truth"), GenEngine.field_text(made, "source")]}
	var levels := EncounterMath.party_levels(cid) if not Atlas.is_world(cid) else []
	var top := 1
	for l: Variant in levels:
		top = maxi(top, Store.i(l, 1))
	var hook := GenEngine.hook({"tier": "t1" if top < 5 else ("t2" if top < 11 else ("t3" if top < 17 else "t4"))}, r.randi())
	var body := GenEngine.field_text(hook, "hook")
	var near: Array = []
	for t: Dictionary in Atlas.paged(Atlas.state(cid)):
		if str(t.get("page_id", "")) == page_id:
			for p: Dictionary in Atlas.places_of(cid, str(t["map_id"])):
				if str(p.get("page_id", "")) != page_id:
					near.append(str(p["name"]))
	if not near.is_empty():
		body = body.replace(GenEngine.field_text(hook, "place"), near[r.randi_range(0, near.size() - 1)])
	var giver := GenEngine.field_text(hook, "giver")
	return {"kind": "job", "title": I18n.t("Job from %s") % giver.get_slice(" (", 0), "text": body, "giver": giver, "reward": GenEngine.field_text(hook, "reward")}


## The quest page of a notice; made the first time. -> page id
static func to_quest(cid: String, id: String) -> String:
	var n := notice(cid, id)
	if n.is_empty():
		return ""
	if Notes.has_note(str(n["quest_id"])):
		return str(n["quest_id"])
	var page := Wiki.new_entry(Atlas.world_of(cid), "quest", str(n["title"]), cid if not Atlas.is_world(cid) else "")
	if page.is_empty():
		return ""
	page["body"] = (str(n["text"]) + ("\n\n**%s:** %s" % [I18n.t("Quest giver"), n["giver"]] if not str(n["giver"]).is_empty() else "") + "\n\n" + str(page["body"])).strip_edges()
	if not str(n["secret"]).is_empty():
		page["body"] = Wiki.with_gm_text(str(page["body"]), str(n["secret"]))
	Wiki.set_field(page, "status", "open", false)
	Wiki.set_field(page, "reward_text", str(n["reward"]), false)
	Wiki.add_link(page, "quest_place", str(n["page_id"]), false)
	Notes.save_note(page)
	n["quest_id"] = str(page["id"])
	Atlas.save(cid)
	return str(page["id"])
