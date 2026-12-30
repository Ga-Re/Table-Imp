class_name AtlasTown
extends RefCounted
## What a town is made of. Its places have a kind (field "category" of their wiki page) with a symbol, opening hours (fields
## "hours" and "closed", plain text the GM can type in the wiki too) and a battle map (field "map"). Its districts are the
## regions on its own map; how rich and how safe one is stands in WorldLocal (wealth, safe_day, safe_night), who rules it in
## the wiki (relation "rules").

## [key, label, symbol, colour, usual opening hours, what GenEngine sells there ("" = nothing of its own, "menu" = a tavern)]
const KINDS := [
	["tavern", "Tavern", "beer", "#e0a84a", "11:00–01:00", "menu"], ["inn", "Inn", "bed", "#d98c4a", "00:00–24:00", "menu"],
	["shop", "Shop##place", "store", "#7fb069", "08:00–18:00", "general"], ["market", "Market", "tent", "#a3b85c", "07:00–14:00", "general"],
	["smithy", "Smithy", "hammer", "#b0785a", "07:00–18:00", "weapons"], ["alchemist", "Alchemist##place", "flask-conical", "#6fc2a8", "09:00–18:00", "alchemist"],
	["magic_shop", "Magic shop", "sparkles", "#b48ead", "10:00–17:00", "magic"], ["temple", "Temple", "church", "#e8d9a0", "", ""],
	["guard", "Guard post", "shield", "#5fa8d3", "", ""], ["gate", "Town gate", "door-open", "#9aa7b8", "06:00–22:00", ""],
	["harbour", "Harbour", "anchor", "#4f93b8", "", ""], ["guildhall", "Guild house", "landmark", "#c9a66b", "09:00–17:00", ""],
	["town_hall", "Town hall", "flag", "#d8d8d8", "09:00–16:00", ""], ["bank", "Bank", "coins", "#e2c94c", "09:00–16:00", ""],
	["library", "Library##place", "library", "#8fa3d8", "09:00–18:00", ""], ["palace", "Palace", "crown", "#e6b93f", "", ""],
	["home", "House##place", "house", "#b7a58c", "", ""], ["graveyard", "Graveyard", "skull", "#9b9b9b", "", ""]]

## [key, label, prices in percent, colour]
const WEALTH := [["poor", "Poor##district", 80.0, "#a0674f"], ["modest", "Modest##district", 90.0, "#c19a5b"], ["middle", "Average##district", 100.0, "#a9b36a"],
	["rich", "Wealthy##district", 130.0, "#5fae8b"], ["noble", "Very rich##district", 170.0, "#5b8fd6"]]
## [key, label, chance of an encounter per hour in percent, colour]
const SAFETY := [["guarded", "Guarded", 2.0, "#5b9fd6"], ["quiet", "Quiet##district", 5.0, "#74b06a"], ["uneasy", "Uneasy##district", 15.0, "#e0b04a"],
	["dangerous", "Dangerous##district", 30.0, "#d9604f"]]
## Colours of the rulers on the map, in the order of their names.
const RULERS := ["#5b9fd6", "#d9604f", "#74b06a", "#b48ead", "#e0b04a", "#5fc2b8", "#d98cb3", "#a0785a", "#8fa3d8", "#b7c45c"]
## What the districts of a map can be coloured by.
const PAINTS := [["", "Own colours"], ["wealth", "Wealth"], ["day", "Safety by day"], ["night", "Safety at night"], ["ruler", "Who rules"]]

static var _hours: Dictionary = {}       # text -> [[from, to]]


static func kind(key: String) -> Array:
	for k: Array in KINDS:
		if k[0] == key:
			return k
	return []


## The kinds as options of the wiki field.
static func options() -> Array:
	return KINDS.map(func(k: Array) -> Array: return [k[0], k[1]])


static func step(list: Array, key: String) -> Array:
	for s: Array in list:
		if s[0] == key:
			return s
	return []


static func page_of(thing: Dictionary) -> Dictionary:
	var id := str(thing.get("page_id", ""))
	return Notes.get_note(id) if not id.is_empty() else {}


static func kind_of(p: Dictionary) -> String:
	return str(Wiki.field(entry_of(p), "category")).strip_edges()


## The page of a place without its text (asked for by every place of a map; see Notes.entry).
static func entry_of(p: Dictionary) -> Dictionary:
	return Notes.entry(str(p.get("page_id", "")))


## A place becomes a tavern, a temple …: its page says so, its pin gets the symbol, a business its usual opening hours.
static func set_kind(cid: String, p: Dictionary, key: String) -> void:
	var n := page_of(p)
	if n.is_empty():
		return
	var old := kind(kind_of(p))
	var now := kind(key)
	Wiki.set_field(n, "category", key, false)
	var hours := str(Wiki.field(n, "hours"))
	if not now.is_empty() and (hours.is_empty() or not old.is_empty() and hours == old[4]):
		Wiki.set_field(n, "hours", now[4], false)
	Notes.save_note(n)
	if not now.is_empty():
		p["icon"] = now[2]
		p["color"] = now[3]
	elif not old.is_empty() and str(p["icon"]) == old[2]:
		p["icon"] = Atlas.ICONS[0]
		p["color"] = Atlas.COLORS[0]
	Atlas.save(cid)


## The map of a town, a village, a castle: its regions are districts.
static func is_town_map(cid: String, map_id: String) -> bool:
	var o := AtlasNest.owner(cid, map_id)
	return not o.is_empty() and not AtlasLand.is_region(o)

# ================================================================ opening hours

## "08:00–12:00, 14–18" -> [[480, 720], [840, 1080]] in minutes of the day; one past midnight ends after 1440.
static func parse_hours(text: String) -> Array:
	if _hours.has(text):
		return _hours[text]
	var out: Array = []
	var rx := RegEx.create_from_string("(?i)(\\d{1,2})(?:[:.](\\d{2}))?\\s*(?:uhr|h)?\\s*(?:-|–|—|bis|to|until)\\s*(\\d{1,2})(?:[:.](\\d{2}))?")   # i18n-ok
	for m in rx.search_all(text):
		var from := m.get_string(1).to_int() * 60 + m.get_string(2).to_int()
		var to := m.get_string(3).to_int() * 60 + m.get_string(4).to_int()
		if from <= 1440 and to <= 1440:
			out.append([from, to if to > from else to + 1440])
	_hours[text] = out
	return out


## {known, open, until (absolute minute of the next change, -1 = none in the next days), why ("" | "day" | "feast" | a state of AtlasNews)}
static func hours_at(cid: String, n: Dictionary, t: int) -> Dictionary:
	var spans := parse_hours(str(Wiki.field(n, "hours")))
	var out := {"known": not spans.is_empty(), "open": true, "until": -1, "why": ""}
	if cid.is_empty() or Atlas.is_world(cid):
		return out
	var day := CalendarDef.day_of_minute(t)
	var state := AtlasNews.at(cid, str(n["id"]))
	if AtlasNews.closes(state, str(Wiki.field(n, "category"))):
		out.merge({"open": false, "why": str(state["key"])}, true)
		return out
	if spans.is_empty():
		return out
	var times: Array = []                    # opening times of yesterday to a week from now, absolute
	for d in range(day - 1, day + 9):
		if closed_why(cid, n, d).is_empty():
			for s: Array in spans:
				times.append([d * 1440 + int(s[0]), d * 1440 + int(s[1])])
	times.sort()
	var joined: Array = []
	for s: Array in times:
		if not joined.is_empty() and int(s[0]) <= int(joined[-1][1]):
			joined[-1][1] = maxi(int(joined[-1][1]), int(s[1]))
		else:
			joined.append(s.duplicate())
	joined = AtlasNews.change_hours(state, str(Wiki.field(n, "category")), joined, day)
	out["open"] = false
	for s: Array in joined:
		if t >= int(s[0]) and t < int(s[1]):
			out["open"] = true
			out["until"] = int(s[1]) if int(s[1]) < (day + 8) * 1440 else -1
			return out
		if int(s[0]) > t:
			out["until"] = int(s[0])
			break
	out["why"] = closed_why(cid, n, day)
	return out


## "" = open on this day, "day" = its day of rest, "feast" = closed because of a festival.
static func closed_why(cid: String, n: Dictionary, day: int) -> String:
	var words := closed_words(n)
	if words.is_empty():
		return ""
	var def := CampaignCalendar.defn(cid)
	if words.has(CalendarDef.weekday_name(def, day).to_lower()):
		return "day"
	if rests_on_feasts(n) and not WorldFeasts.on_day(cid, def, day).filter(func(f: Dictionary) -> bool: return _held_at(cid, n, f["feast"])).is_empty():
		return "feast"
	return ""


static func closed_words(n: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for w in str(Wiki.field(n, "closed")).to_lower().split(","):
		if not w.strip_edges().is_empty():
			out.append(w.strip_edges())
	return out


static func rests_on_feasts(n: Dictionary) -> bool:
	for w in closed_words(n):
		if w in ["festivals", "feasts", "holidays", "feste", "feiertage", I18n.t("Festivals").to_lower()]:   # i18n-ok
			return true
	return false


## A festival of the whole world, or of a town or region this page lies in.
static func _held_at(cid: String, n: Dictionary, f: Dictionary) -> bool:
	var where := WorldFeasts.places(f)
	if where.is_empty():
		return true
	for pid in WorldLocal.chain(WorldPrefs.world_for(cid), str(n["id"])):
		if where.has(pid):
			return true
	return false


## "Open until 18:00", "Closed, opens at 08:00", "Closed today (festival)" – or the hours themselves in a world without a clock.
static func hours_text(cid: String, n: Dictionary) -> String:
	var text := str(Wiki.field(n, "hours")).strip_edges()
	if Atlas.is_world(cid):
		return text
	var state := AtlasNews.at(cid, str(n["id"]))
	if AtlasNews.closes(state, str(Wiki.field(n, "category"))):
		return I18n.t("Closed (%s)") % I18n.t(str(AtlasNews.info(str(state["key"]))[1]))
	if not CampaignSettings.module_on(cid, "calendar") or parse_hours(text).is_empty():
		return text
	var now := CampaignCalendar.now(cid)
	var h := hours_at(cid, n, now)
	var until := int(h["until"])
	var clock := CalendarDef.time_text(until, CampaignCalendar.defn(cid)) if until >= 0 else ""
	if bool(h["open"]):
		return I18n.t("Open until %s") % clock if until >= 0 else I18n.t("Always open")
	if str(h["why"]) != "":
		return I18n.t("Closed today (festival)") if h["why"] == "feast" else I18n.t("Closed today (day of rest)")
	return I18n.t("Closed, opens at %s") % clock if until >= 0 else I18n.t("Closed")


## {place id: true} of the places of a map that are closed at this hour of the campaign.
static func closed_places(cid: String, map_id: String) -> Dictionary:
	var out := {}
	if cid.is_empty() or Atlas.is_world(cid) or not CampaignSettings.module_on(cid, "calendar"):
		return out
	var now := CampaignCalendar.now(cid)
	for p: Dictionary in Atlas.places_of(cid, map_id):
		var n := entry_of(p)
		if not n.is_empty() and not bool(hours_at(cid, n, now)["open"]):
			out[str(p["id"])] = true
	return out

# ================================================================ districts

static func wealth(wid: String, pages: PackedStringArray) -> Array:
	return step(WEALTH, str(WorldLocal.find(wid, pages, "wealth", "")[0]))


## What the wealth does to the prices: only that of a page further down than the one whose own price level applies.
static func wealth_factor(wid: String, pages: PackedStringArray) -> float:
	var priced := str(WorldLocal.find(wid, pages, "price", 0.0)[1])
	var below := pages if priced.is_empty() else pages.slice(0, pages.find(priced))
	var w := wealth(wid, below)
	return float(w[2]) / 100.0 if not w.is_empty() else 1.0


## The step of safety by day or at night ([] = nobody said). What is only known by day counts for the night too.
static func safety(wid: String, pages: PackedStringArray, night: bool) -> Array:
	var s := step(SAFETY, str(WorldLocal.find(wid, pages, "safe_night" if night else "safe_day", "")[0]))
	return s if not s.is_empty() or not night else safety(wid, pages, false)


## Pages of the factions, houses and people who rule a district or town.
static func rulers(page_id: String) -> Array:
	var n := Notes.get_note(page_id) if not page_id.is_empty() else {}
	return Wiki.reverse(n).filter(func(r: Dictionary) -> bool: return r["rel"] == "rules") if not n.is_empty() else []


## One ruler for a district ("" = nobody); the others give it up.
static func set_ruler(page_id: String, ruler_id: String) -> void:
	var n := Notes.get_note(page_id)
	if n.is_empty():
		return
	for r: Dictionary in rulers(page_id):
		if str(r["id"]) != ruler_id:
			Wiki.remove_link(Notes.get_note(str(r["id"])), "rules", str(n["title"]))
	if not ruler_id.is_empty():
		Wiki.add_link(Notes.get_note(ruler_id), "rules", page_id)


## How the regions of a map are coloured: {colors: {region id: Color}, legend: [[label, Color]]} for one of PAINTS.
static func paint(cid: String, map_id: String, how: String) -> Dictionary:
	var out := {"colors": {}, "legend": []}
	if how.is_empty():
		return out
	var wid := Atlas.world_of(cid)
	var found := {}                          # label -> [regions, Color]
	for r: Dictionary in AtlasLand.regions_of(cid, map_id):
		var pid := str(r["page_id"])
		var pages := WorldLocal.chain(wid, pid)
		if how == "ruler":
			var who := rulers(pid)
			if not who.is_empty():
				(found.get_or_add(str(who[0]["title"]), [[], Color.WHITE])[0] as Array).append(str(r["id"]))
			continue
		var s := wealth(wid, pages) if how == "wealth" else safety(wid, pages, how == "night")
		if not s.is_empty():
			(found.get_or_add(I18n.t(str(s[1])), [[], Color(str(s[3]))])[0] as Array).append(str(r["id"]))
	var names := found.keys()
	if how == "ruler":
		names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		for i in names.size():
			found[names[i]][1] = Color(RULERS[i % RULERS.size()])
	else:
		names = (WEALTH if how == "wealth" else SAFETY).map(func(s: Array) -> String: return I18n.t(str(s[1]))).filter(func(t: String) -> bool: return found.has(t))
	for t: String in names:
		out["legend"].append([t, found[t][1]])
		for id: String in found[t][0]:
			out["colors"][id] = found[t][1]
	return out

# ================================================================ battle map

static func battle_map(cid: String, n: Dictionary) -> String:
	for ref: String in WikiSource.raw_refs(WikiSource.Ctx.new(Atlas.world_of(cid)), n, "map"):
		var id := ref.get_slice("/", 1)
		if ref.begins_with("map/") and Library.has_item(id):
			return id
	return ""


static func set_battle_map(cid: String, page_id: String, map_item: String) -> void:
	var n := Notes.get_note(page_id)
	if n.is_empty():
		return
	var wid := Atlas.world_of(cid)
	var field := WikiTpl.find_field(WikiTplStd.get_template("location"), "map")
	WikiSource.write(WikiSource.Ctx.new(wid), n, field, ["map/" + map_item] if not map_item.is_empty() else [])
	Notes.save_note(n)


## The scene at a place on its battle map; made in the running session when there is none that is not over.
static func scene_at(cid: String, p: Dictionary) -> Dictionary:
	var map_item := battle_map(cid, page_of(p))
	if map_item.is_empty() or Atlas.is_world(cid):
		return {}
	for sc in Atlas.scenes_at(cid, str(p["id"])):
		if str(sc.get("map_id", "")) == map_item and str(sc.get("status", "")) != "done":
			return sc
	var sc := CampaignOps.create_scene(cid, AtlasTrip._session_for(cid), str(p["name"]))
	if sc.is_empty():
		return {}
	sc["map_id"] = map_item
	Campaigns.save_scene(sc)
	if SceneMigration.scene_needs_migration(sc):
		SceneMigration.adopt_map_for_new_scene(sc)
		Campaigns.save_scene(sc)
	Atlas.set_scene_place(sc, str(p["id"]))
	return sc
