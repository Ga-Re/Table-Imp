class_name WorldPrefs
extends RefCounted
## What the GM sets for a whole world (world window) beyond units, currency and calendar. Kept in world.settings.<section>,
## a missing value = the default below, so a world without any of this behaves as before. Static, headless-safe.
##
##   sec(wid, key)          a section to read or edit (then Wiki.save_world)
##   of(cid, key)           the same for the world of a campaign, or of a world key of Atlas
##   put(wid, key, {…})     changes values of a section and saves the world

const DEFAULTS := {
	# maps: one = the sizes apply to every map (else each map has its own pins / labels); zoom "all" | "dot" | "hide":
	# what happens to small places without room; names: who reads what on the map
	"map_look": {"one": false, "pins": 1.0, "labels": 1.0, "borders": 1.0, "fill": 1.0, "zoom": "hide", "dive": "ask", "door": "ask",
		"dive_at": 4.0, "dive_fill": 0.8,    # from which zoom a place opens; how much of the view a region has to fill
		"names": {"gm": {"regions": true, "places": true}, "players": {"regions": true, "places": true}}},
	# unit "" = as each map says, "km", "mi", "km_mi", "mi_km"; slow / normal / fast in km per day (0 = usual); hours per day (0 = 8)
	# own: [{one, many, km}] = own steps of distance ("2 leagues"), unit then also "own", "own_km", "own_mi"
	"travel": {"unit": "", "own": [], "slow": 0.0, "normal": 0.0, "fast": 0.0, "hours": 0.0},
	"local": {},                             # page id -> what applies there (WorldLocal)
	"measures": {"weight": {}, "volume": {}},
	"entries": {"currency": {}},             # currency id -> its wiki page (WorldEntries)
	"feasts": {"list": []},                  # festivals (WorldFeasts)
	# steps [{key, name}] = own names for the steps of reputation; phones: the players see theirs (WorldFactions)
	"factions": {"steps": [], "phones": true},
	# new_state: what the players know of a new place; wiki / maps on the phones "" = as each campaign says, "on", "off"
	"players": {"new_state": "unknown", "wiki": "", "maps": "", "date": false, "hide_npcs": false, "npc_name": ""},
	# sources [] = every compendium that is switched on; banned: type -> {slug: name}
	"compendium": {"sources": [], "banned": {}},
	# languages [{name, note}]; only = the ones of the rules are not offered; follow: people speak the languages of their
	# people, species {key of a people: [languages]} where it is not the usual one, everyone = what all speak (WorldTongues)
	"languages": {"list": [], "only": false, "follow": true, "species": {}, "everyone": "common"},
	# names [{id, name, species (GenEngine key, "" = everyone), f: [], m: [], last: [], similar}]; only = no other names
	"names": {"list": [], "only": false},
	"tables": {"loot": "", "meet": ""},
	"generators": {"set": ""},               # the selection of lists the generators start with (GenLists), "" = the standard one
	# what new campaigns of the world start with
	"start": {"on": false, "rules": {}, "modules": {}},
	"guard": {"archived": false, "locked": false},
}
const KM_PER_MILE := 1.609344
const RANKS := [["Automatic##place size", 0], ["Always show", 4], ["Large", 1], ["Medium", 2], ["Small", 3]]

static var _people: Dictionary = {}      # page id -> population
static var _people_rev := -1
static var _spoken := PackedStringArray()
static var _spoken_rev := -1
static var _spoken_at := ""


static func sec(wid: String, key: String) -> Dictionary:
	return Wiki.section(wid, key, (DEFAULTS[key] as Dictionary).duplicate(true))


static func world_for(cid: String) -> String:
	if cid.is_empty():
		return ""
	return Atlas.world_of(cid) if Atlas.is_world(cid) else str(Campaigns.get_campaign(cid).get("world_id", ""))


## The world whose content applies: the one of the running scene, else the current one ("" = none).
static func world_in_use() -> String:
	if Play.is_running():
		var wid := str(Play.active_campaign().get("world_id", ""))
		if not wid.is_empty():
			return wid
	return WorldContext.world_id()


static func of(cid: String, key: String) -> Dictionary:
	return sec(world_for(cid), key)


static func put(wid: String, key: String, patch: Dictionary) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return
	sec(wid, key).merge(patch, true)
	Wiki.save_world(w)

# ================================================================ protection

static func locked(wid: String) -> bool:
	return not wid.is_empty() and bool(sec(wid, "guard")["locked"])


static func locked_for(cid: String) -> bool:
	return locked(world_for(cid))


## Tells why nothing happens. -> true = the world is protected.
static func refuse(wid: String) -> bool:
	if not locked(wid):
		return false
	App.toast(I18n.t("The world “%s” is protected. You can unlock it in its settings.") % str(Wiki.get_world(wid).get("name", "")), "warning")
	return true


static func archived(wid: String) -> bool:
	return not wid.is_empty() and bool(sec(wid, "guard")["archived"])

# ================================================================ maps

## How a map of a campaign (or world key) looks: {pins, labels, borders, fill, zoom, regions, places} – the last two: names shown.
static func look(cid: String, m: Dictionary, players: bool) -> Dictionary:
	var s := of(cid, "map_look")
	var one := bool(s["one"])
	var names: Dictionary = (s["names"] as Dictionary)["players" if players else "gm"]
	var tv := not players or bool(m.get("tv_names", true))
	return {"pins": Store.f(s["pins"] if one else m.get("pins", 1.0), 1.0), "labels": Store.f(s["labels"] if one else m.get("labels", 1.0), 1.0),
		"borders": Store.f(s["borders"], 1.0), "fill": Store.f(s["fill"], 1.0), "zoom": str(s["zoom"]),
		"regions": bool(names["regions"]) and tv, "places": bool(names["places"]) and tv}


## How important a place is when there is no room for all: 0 = always shown, 1 large … 3 small. The GM's own choice, else its
## population in the wiki, else its symbol.
static func rank(p: Dictionary) -> int:
	var own := Store.i(p.get("rank", 0))
	if own > 0:
		return 0 if own == 4 else clampi(own, 1, 3)
	var n := _population(str(p.get("page_id", "")))
	if n > 0:
		return 1 if n >= 5000 else (2 if n >= 500 else 3)
	if str(p.get("icon", "")) == "castle" or not str(p.get("submap_id", "")).is_empty():
		return 1
	return 2 if str(p.get("icon", "")) in ["house", "map-pin", "star", "mountain"] else 3


static func _population(pid: String) -> int:
	if pid.is_empty():
		return 0
	if _people_rev != Wiki.revision():
		_people_rev = Wiki.revision()
		_people.clear()
	if not _people.has(pid):
		_people[pid] = Store.i(Wiki.field(Notes.entry(pid), "population"))
	return _people[pid]


static func is_mile(unit: String) -> bool:
	return unit.strip_edges().to_lower() in ["mi", "mi.", "mile", "miles", "meile", "meilen"]


## A distance of a map as text, in the unit(s) of the world: "120 km (75 mi)". Units the app does not know stay.
static func distance_text(cid: String, value: float, unit: String) -> String:
	var want := str(of(cid, "travel")["unit"]) if not cid.is_empty() else ""
	var metric := Atlas.is_metric(unit)
	if want.is_empty() or not metric and not is_mile(unit):
		return ("%s %s" % [_num(value), unit]).strip_edges()
	var km := value if metric else value * KM_PER_MILE
	var parts := PackedStringArray()
	for u in want.split("_"):
		if u == "own":
			var own := step_text(steps(of(cid, "travel")), km)
			if not own.is_empty():
				parts.append(own)
			continue
		parts.append("%s %s" % [_num(km if u == "km" else km / KM_PER_MILE), "km" if u == "km" else I18n.t("mi")])
	if parts.is_empty():
		return ("%s %s" % [_num(value), unit]).strip_edges()
	return parts[0] if parts.size() == 1 else "%s (%s)" % [parts[0], parts[1]]


## The usable own steps of distance, the longest first.
static func steps(travel: Dictionary) -> Array:
	var out := (travel["own"] as Array).filter(func(s: Variant) -> bool:
		return s is Dictionary and Store.f((s as Dictionary).get("km")) > 0.0 and not str((s as Dictionary).get("many", "")).strip_edges().is_empty())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.f(a["km"]) > Store.f(b["km"]))
	return out


## A distance in the longest step that fits into it, else in the shortest: "2 leagues".
static func step_text(list: Array, km: float) -> String:
	if list.is_empty():
		return ""
	var step: Dictionary = list[-1]
	for s: Dictionary in list:
		if km >= Store.f(s["km"]) * 0.999:
			step = s
			break
	var n := km / Store.f(step["km"])
	var one := str(step.get("one", "")).strip_edges()
	return "%s %s" % [Measures.small(n), one if absf(n) <= 1.001 and n > 0.001 and not one.is_empty() else str(step["many"]).strip_edges()]


static func _num(v: float) -> String:
	return Atlas.num(v).trim_suffix(".0").trim_suffix(",0") if v < 100.0 else str(roundi(v))


## The distance of a travel day at "slow" | "normal" | "fast" in the unit of a map (Atlas.PACES unless the world has its own).
static func pace(cid: String, key: String, unit: String) -> float:
	var own := Store.f(of(cid, "travel").get(key, 0.0))
	var metric := Atlas.is_metric(unit)
	if own > 0.0:
		return snappedf(own if metric else own / KM_PER_MILE, 0.1)
	for pc: Array in Atlas.PACES:
		if str(pc[0]) == key:
			return float(pc[3] if metric else pc[2])
	return 0.0

# ================================================================ players

## The players of every campaign of a world learn of a new place at once, if the world says so.
static func announce(wid: String, page_id: String) -> void:
	var state := str(sec(wid, "players")["new_state"])
	if state == "unknown" or page_id.is_empty():
		return
	for c: Dictionary in Wiki.campaigns_of(wid):
		if Wiki.known(str(c["id"]), page_id) == "unknown":
			Wiki.set_known(str(c["id"]), page_id, state)


## The name of an NPC as the players may read it.
static func npc_name(cid: String, page_id: String, name: String) -> String:
	if page_id.is_empty() or cid.is_empty():
		return name
	var s := of(cid, "players")
	if not bool(s["hide_npcs"]) or Wiki.known(cid, page_id) == "known":
		return name
	var own := str(s["npc_name"]).strip_edges()
	return own if not own.is_empty() else I18n.t("Unknown person")

## The name of a combatant for the players (Initiative.public_order).
static func fighter_name(c: Dictionary) -> String:
	if str(c.get("kind", "")) == "pc" or str(c.get("token_id", "")).is_empty():
		return str(c["name"])
	var cid := str(Play.active_scene().get("campaign_id", ""))
	if cid.is_empty() or not bool(of(cid, "players")["hide_npcs"]):
		return str(c["name"])
	var npc := NpcStore.get_npc(str(Play.find_token(str(c["token_id"])).get("npc_id", "")))
	return npc_name(cid, str(npc.get("page_id", "")), str(c["name"]))

# ================================================================ content

## Slug of an entry in the lists of what does not exist in a world: the same for every compendium and for the rules data.
static func slug(row: Dictionary) -> String:
	var en := str(row.get("name_en", ""))
	return Store.slugify(en if not en.is_empty() else str(row.get("name", "")), 80)


static func banned(wid: String, type: String) -> Dictionary:
	if wid.is_empty():
		return {}
	var b: Variant = (sec(wid, "compendium")["banned"] as Dictionary).get(type, {})
	return b if b is Dictionary else {}


## Rules keys (species, classes, spells …) without the ones that do not exist in the world of a campaign.
static func allowed(cid: String, type: String, keys: PackedStringArray, keep: String = "") -> PackedStringArray:
	var b := banned(world_for(cid), type)
	if b.is_empty():
		return keys
	return PackedStringArray(Array(keys).filter(func(k: String) -> bool: return k == keep or not b.has(k)))


static func languages(wid: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not wid.is_empty():
		for l: Variant in sec(wid, "languages")["list"]:
			var n := str((l as Dictionary).get("name", "")).strip_edges() if l is Dictionary else ""
			if not n.is_empty() and not out.has(n):
				out.append(n)
	return out


## The languages of every world: a character keeps its language when it changes the world.
static func all_languages() -> PackedStringArray:
	if _spoken_rev != Wiki.world_revision() or _spoken_at != App.workspace:
		_spoken_rev = Wiki.world_revision()
		_spoken_at = App.workspace
		_spoken.clear()
		for w: Dictionary in Wiki.worlds():
			for n in languages(str(w["id"])):
				if not _spoken.has(n):
					_spoken.append(n)
	return _spoken


## The languages a character of a campaign can choose from `values` (rules keys and names of every world). keep: chosen already.
static func language_choices(cid: String, values: Array, keep: Array) -> Array:
	var wid := world_for(cid)
	var own := languages(wid)
	var only := not own.is_empty() and bool(sec(wid, "languages")["only"])
	var all := all_languages()
	return values.filter(func(v: Variant) -> bool: return keep.has(v) or own.has(str(v)) or not only and not all.has(str(v)))


## The name lists of the world in use: [{id, name, species, first, last, similar}] with at least one name.
static func name_lists() -> Array:
	var wid := world_in_use()
	if wid.is_empty():
		return []
	return (sec(wid, "names")["list"] as Array).filter(func(l: Variant) -> bool:
		return l is Dictionary and not (str((l as Dictionary).get("id", "")).is_empty() or (names_of(l, "f") + names_of(l, "m")).is_empty()))


static func names_of(list: Dictionary, key: String) -> Array:
	return list[key] if list.get(key) is Array else []


static func only_own_names() -> bool:
	var wid := world_in_use()
	return not wid.is_empty() and bool(sec(wid, "names")["only"]) and not name_lists().is_empty()


## The table a world falls back to ("loot" | "meet"), "" = none.
static func table(wid: String, key: String) -> String:
	return str(sec(wid, "tables")[key]) if not wid.is_empty() else ""
