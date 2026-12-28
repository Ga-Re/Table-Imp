class_name WikiTplStd
extends RefCounted
## The standard templates and categories of the wiki (plan docs/PLAN-wiki-merge.md §3.2). Data only; WikiTpl resolves
## them per world (deviations, own templates, categories, on/off).
##
## A template:  {key, label, icon, color, badge, scope ("world" | "campaign"), combat: bool, family: bool,
##               words: {lang: [link words]}, description, fields: [field], tabs: [[tab key, label, hidden]],
##               sections: [[section key, tab key]] (display order; tab "" = hidden), builtin: true}
## A field:     {key, label, type, multi, max, add_option, create, default, sources, rel, reverse}
##   type:      text | number | select | scale | longtext | checklist | wares
##   select:    sources (WikiSource) + multi / max / add_option / create / default; rel = the wiki relation that stores
##              the value (Wiki.RELATIONS, "" = a plain frontmatter key), reverse = the field shows/edits the other side.
##   wares:     the item column uses sources.
## Section keys: SECTIONS below, "f:<field key>" (longtext / checklist / wares fields) and "via:<templates>.<field>"
## (computed: entries of the templates whose field points here).
## Labels are English source strings (I18n.t). Keys are English and never translated (frontmatter, sync, links).

const TYPES := ["text", "number", "select", "scale", "longtext", "checklist", "wares"]
## Field types that are sections of their own (not in the profile box).
const SECTION_TYPES := ["longtext", "checklist", "wares"]
const SCALE := ["hostile", "unfriendly", "wary", "neutral", "friendly", "allied", "devoted"]
const SCALE_LABELS := ["Hostile##scale", "Unfriendly##scale", "Wary##scale", "Neutral##scale", "Friendly##scale", "Allied##scale", "Devoted##scale"]

## [key, English label, kind, hideable]. kind: text | secret | combat | computed | relations | embed
const SECTIONS := [
	["body", "Description & notes", "text", false],
	["secret", "Secrets – GM only", "secret", false],
	["combat", "Combat stats", "combat", true],
	["family", "Family tree", "computed", true],
	["relations", "Relations", "relations", true],
	["refs", "Links & backlinks", "computed", true],
	["sheet", "Character sheet", "embed", true],
	["pc_combat", "Combat – live from the sheet", "embed", true],
	["party", "Party overview", "embed", true],
	["reputation", "Reputation with the factions", "computed", true],
	["residents", "Inhabitants", "computed", true],
	["members", "Members & hierarchy", "computed", true],
	["involved", "Involved", "computed", true],
	["region_places", "Places in this region", "computed", true],
	["children", "Shops & places here", "computed", true],
	["representatives", "Representatives", "computed", true],
	["settlements", "Settlements", "computed", true],
	["temples", "Temples", "computed", true],
	["followers", "Followers", "computed", true],
	["quests", "Quests", "computed", true],
	["clues", "Clues", "computed", true],
	["timeline", "Timeline", "computed", true],
	["foes", "Foes", "computed", true],
	["festivals", "Festivals", "computed", true],
	["feast", "In the calendar", "embed", true],
]
## What the named computed sections collect: [templates ("" = all), field or relation pointing here].
const VIA := {
	"residents": ["npc,pc,enemy", "lives_in"], "members": ["", "member_of"], "representatives": ["npc,pc,enemy", "species"],
	"settlements": ["location", "peoples"], "temples": ["location", "patron"], "followers": ["", "worships"],
	"quests": ["quest", "part_of"], "clues": ["clue", "quest"], "children": ["", "located_in"], "region_places": ["location", "located_in"],
}
## Sections the editor offers under "+ Section" (combat and family come with their switches).
const POOL := ["relations", "refs", "residents", "members", "involved", "region_places", "children", "representatives", "settlements",
	"temples", "followers", "quests", "clues", "timeline", "foes", "reputation", "festivals"]

## [id, English label, template keys]
const CATEGORIES := [
	["people", "People", ["npc", "pc", "enemy", "party"]],
	["places", "Places##category", ["location", "region"]],
	["world", "World & history", ["faction", "event", "lore"]],
	["faith", "Faith & cultures", ["deity", "culture"]],
	["ages", "History & time", ["era", "festival", "house"]],
	["adventure", "Adventures##category", ["quest", "questline"]],
	["items", "Items##category", ["item", "weapon", "armour", "consumable", "wondrous", "valuable"]],
	["blocks", "Adventure building blocks", ["encounter", "clue", "hazard"]],
	["trade", "Trade & travel", ["shop", "vehicle", "route"]],
	["campaign", "Campaign##category", ["session_note", "scene_note", "handout", "journal"]],
	["notes", "Notes##category", ["note"]],
]
const MISC := "misc"
const MISC_LABEL := "Other##category"
## Switched on in every world; the rest ships switched off.
const CORE := ["npc", "pc", "enemy", "party", "location", "region", "faction", "event", "lore", "quest", "questline", "item",
	"weapon", "armour", "consumable", "wondrous", "valuable", "session_note", "scene_note", "handout", "journal", "note"]
const PEOPLE := ["npc", "pc", "enemy"]
## Templates whose pages are places (map markers, "lies in" chains, Atlas).
const PLACES := ["location", "region"]
## The population of a place is a number (since December 2026: WikiMigrate step 10); what is more than the number ("ca.",
## a range, words) stands in the text field after it.
const POPULATION := "population"
const POPULATION_NOTE := "population_note"
## English folder of a template's pages inside the world folder (never translated: sync targets and packages show them).
const FOLDERS := {"npc": "NPCs", "pc": "Player characters", "enemy": "Enemies", "party": "Parties", "location": "Places", "region": "Regions",
	"faction": "Factions", "event": "History", "lore": "Lore", "quest": "Quests", "questline": "Quest lines", "item": "Items",
	"weapon": "Weapons", "armour": "Armour", "consumable": "Consumables", "wondrous": "Magic items", "valuable": "Valuables",
	"session_note": "Sessions", "scene_note": "Scenes", "handout": "Handouts", "journal": "Journal", "note": "Notes", "deity": "Deities",
	"culture": "Peoples", "shop": "Shops", "vehicle": "Vehicles", "route": "Routes", "encounter": "Encounters", "clue": "Clues",
	"hazard": "Hazards", "era": "Eras", "festival": "Festivals", "house": "Houses"}
## Note type (Notes.TYPES) of a template's pages; the rest are "note".
const NOTE_TYPES := {"npc": "npc", "enemy": "npc", "location": "location", "region": "location", "quest": "quest", "questline": "quest",
	"session_note": "session", "scene_note": "scene", "handout": "handout", "journal": "journal"}

static var _cache: Dictionary = {}


## key -> template (fresh deep copies; never mutate the cache).
static func all() -> Dictionary:
	if _cache.is_empty():
		_cache = _build()
	return _cache.duplicate(true)


static func get_template(key: String) -> Dictionary:
	if _cache.is_empty():
		_cache = _build()
	return (_cache.get(key, {}) as Dictionary).duplicate(true)


static func has(key: String) -> bool:
	if _cache.is_empty():
		_cache = _build()
	return _cache.has(key)


static func keys() -> Array:
	if _cache.is_empty():
		_cache = _build()
	return _cache.keys()


static func section_info(key: String) -> Array:
	for s: Array in SECTIONS:
		if str(s[0]) == key:
			return s
	return []

# ================================================================ field helpers (std data only)

static func _field(key: String, label: String, type: String, opts: Dictionary = {}) -> Dictionary:
	var f := {"key": key, "label": label, "type": type, "multi": false, "max": 0, "add_option": false, "create": false,
		"default": {}, "sources": [], "rel": "", "reverse": false}
	f.merge(opts, true)
	return f


static func _sel(key: String, label: String, sources: Array, opts: Dictionary = {}) -> Dictionary:
	var o := {"sources": sources, "create": true}
	o.merge(opts, true)
	return _field(key, label, "select", o)


## Own options: [[value, English label], …] or plain strings.
static func _opt(values: Array) -> Dictionary:
	var out: Array = []
	for v: Variant in values:
		out.append(v if v is Array else [str(v), str(v)])
	return {"kind": "options", "options": out}


static func _wiki(templates: String, where: Array = []) -> Dictionary:
	return {"kind": "wiki", "templates": Array(templates.split(",", false)), "categories": [], "where": where}


static func _cmp(types: String, where: Array = []) -> Dictionary:
	return {"kind": "compendium", "types": Array(types.split(",", false)), "where": where}


static func _src(kind: String, opts: Dictionary = {}) -> Dictionary:
	var s := {"kind": kind}
	s.merge(opts, true)
	return s


## A condition whose value is the field `path` of this entry ("quest>region" = the region of the quest of this entry).
static func _from_field(field: String, op: String, path: String) -> Dictionary:
	return {"field": field, "op": op, "value": {"field": path}}


static func _t(key: String, label: String, tab_sections: String = "") -> Array:
	return [key, label, tab_sections]

# ================================================================ the templates

static func _tpl(key: String, label: String, icon: String, color: String, badge: String, scope: String, words: Dictionary,
		description: String, fields: Array, tabs: Array, flags: Dictionary = {}) -> Dictionary:
	var t := {"key": key, "label": label, "icon": icon, "color": color, "badge": badge, "scope": scope,
		"combat": bool(flags.get("combat", false)), "family": bool(flags.get("family", false)), "words": words,
		"description": description, "fields": fields, "tabs": [], "sections": [], "builtin": true, "start": ""}
	for tab: Array in tabs:
		t["tabs"].append([str(tab[0]), str(tab[1]), false])
		for s in str(tab[2]).split(",", false):
			t["sections"].append([s.strip_edges(), str(tab[0])])
	return t


static func _people() -> Dictionary:
	return _wiki("npc,pc,enemy")


static func _species_field() -> Dictionary:
	return _sel("species", "Species", [_wiki("culture"), _cmp("species"), _src("values")])


static func _languages_field() -> Dictionary:
	return _sel("languages", "Languages", [_opt([["common", "Common##language"]]), _src("values")], {"multi": true, "add_option": true, "create": false})


## What sort of thing an item is, from an ordinary one to an artifact; every item template has it. Own values can be typed.
## start = what a new entry begins with.
static func _rarity(start: String = "") -> Dictionary:
	return _sel("rarity", "Rarity##item", [_opt([["", "–"], ["normal", "Normal##item"], ["masterwork", "Masterwork"], ["common", "Common (magic)"],
		["uncommon", "Uncommon"], ["rare", "Rare"], ["very rare", "Very rare"], ["legendary", "Legendary"], ["artifact", "Artifact"], ["quest", "Quest item"]])],
		{"add_option": true, "create": false, "default": {} if start.is_empty() else {"value": "opt/" + start}})


static func _build() -> Dictionary:
	var out := {}
	var general := "General##tab"
	var secrets := "Secrets##tab"
	var refs := "References##tab"
	var npc_life := _opt([["alive", "Alive##npc"], ["missing", "Missing##npc"], ["dead", "Dead##npc"]])
	var attitude := _opt([["", "Unknown##attitude"], ["friendly", "Friendly##attitude"], ["neutral", "Neutral##attitude"], ["hostile", "Hostile##attitude"]])
	var lives_in := _sel("lives_in", "Lives in", [_wiki("location,region")], {"rel": "lives_in"})
	var member_of := _sel("member_of", "Faction", [_wiki("faction,house")], {"multi": true, "rel": "member_of"})
	var worships := _sel("worships", "Deity", [_wiki("deity")], {"rel": "worships"})
	var origin := _sel("origin", "Origin", [_wiki("location,region")])
	var rulers := _sel("rulers", "Ruled by", [_wiki("npc,pc,enemy,faction,house")], {"multi": true, "rel": "rules", "reverse": true})

	out["npc"] = _tpl("npc", "NPC##wiki", "user", "#e2ad6b", "N", "world", {"en": ["npc", "nonplayer"], "de": ["nsc", "nichtspielercharakter"]},
		"Non-player characters with profile, relations and combat stats.",
		[_field("occupation", "Occupation", "text"), _species_field(), _sel("class", "Class", [_cmp("class")]),
			_sel("background", "Background", [_cmp("background")]), _field("gender", "Gender", "text"), _field("age", "Age", "text"),
			_sel("life", "State##npc", [npc_life]), _sel("attitude", "Attitude", [attitude]), lives_in, member_of, worships, origin,
			_languages_field(), _field("voice", "Voice", "text"),
			_field("appearance", "Appearance", "longtext", {"aka": ["Appearance##npc"]}), _field("personality", "Personality", "longtext"),
			_field("motivation", "Goals", "longtext", {"aka": ["Motivation"]}), _field("quirk", "Quirk", "longtext")],
		[_t("general", general, "body,f:appearance,f:personality,f:motivation,f:quirk"), _t("relations", "Relations##tab", "relations,family"),
			_t("combat", "Combat##tab", "combat"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")],
		{"combat": true, "family": true})

	out["pc"] = _tpl("pc", "Player character", "star", "#7db7e8", "PC", "campaign", {"en": ["pc", "playercharacter", "character"], "de": ["sc", "spielercharakter", "charakter"]},
		"The characters of your players, with the character sheet inside.",
		[_sel("player", "Player", [_src("players")], {"create": true}), _species_field(), _sel("class", "Class", [_cmp("class")]),
			_field("level", "Level", "number"), _sel("background", "Background", [_cmp("background")]),
			_sel("status", "Status", [_opt([["active", "Active##pc"], ["paused", "Paused##pc"], ["dead", "Dead##pc"], ["retired", "Retired##pc"]])]),
			origin.duplicate(true), worships.duplicate(true), _languages_field(),
			_field("goals", "Goals", "longtext"), _field("bonds", "Bonds", "longtext")],
		[_t("general", general, "body"), _t("combat", "Combat##tab", "pc_combat"), _t("sheet", "Character sheet", "sheet"),
			_t("hooks", "Hooks & goals", "f:goals,f:bonds,relations,family"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")],
		{"family": true})

	out["enemy"] = _tpl("enemy", "Enemy##wiki", "skull", "#ef918b", "E", "world", {"en": ["enemy", "villain"], "de": ["gegner", "schurke"]},
		"Story enemies with combat stats. Monsters live in the compendium.",
		[_field("occupation", "Role", "text"), _sel("basis", "Based on", [_cmp("monster")]),
			_sel("threat", "Threat", [_opt([["low", "Low##threat"], ["medium", "Medium##threat"], ["high", "High##threat"], ["deadly", "Deadly##threat"]])]),
			member_of.duplicate(true), lives_in.duplicate(true),
			_field("motives", "Motives", "longtext"), _field("tactics", "Tactics", "longtext"), _field("weaknesses", "Weaknesses", "longtext")],
		[_t("general", general, "body,f:motives"), _t("tactics", "Tactics & combat", "f:tactics,f:weaknesses,combat"),
			_t("allies", "Allies & faction", "relations,family"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")],
		{"combat": true, "family": true})

	out["party"] = _tpl("party", "Party", "users", "#93cf9d", "Pa", "campaign", {"en": ["party"], "de": ["gruppe"]},
		"One per campaign: the table overview, members, reputation and funds.",
		[_field("motto", "Motto", "text")],
		[_t("overview", "Overview##tab", "party,body"), _t("members", "Members##tab", "members"), _t("reputation", "Reputation##tab", "reputation"),
			_t("secrets", secrets, "secret")])

	out["location"] = _tpl("location", "Location##wiki", "map-pin", "#d4ba7f", "L", "world", {"en": ["location", "place"], "de": ["ort"]},
		"Cities, villages, buildings, dungeons.",
		[_sel("category", "Kind##place", [_opt([["city", "City"], ["town", "Town"], ["village", "Village"], ["dungeon", "Dungeon"], ["building", "Building"],
				["landmark", "Landmark"], ["wilderness", "Wilderness"]] + AtlasTown.options() + [["other", "Other##kind"]])]),
			_sel("located_in", "Lies in", [_wiki("location,region")], {"rel": "located_in"}), _field("population", "Population", "number"),
			_field("population_note", "Population note", "text"), rulers,
			_sel("peoples", "Peoples", [_wiki("culture"), _cmp("species")], {"multi": true}), _sel("patron", "Patron deity", [_wiki("deity")]),
			_sel("map", "Map", [_src("library", {"kinds": ["map"]})], {"create": false}),
			_sel("music", "Mood music", [_src("library", {"kinds": ["sound"]})], {"create": false}),
			_sel("marker", "World map marker", [_src("atlas")], {"create": false}),
			_field("hours", "Opening hours", "text"), _field("closed", "Closed on", "text"), _sel("staff", "Owner & staff", [_people()], {"multi": true}),
			_field("stock", "Goods & prices", "wares", {"sources": [_cmp("item,magic_item"), _wiki("item")]}),
			_field("features", "Features", "longtext", {"aka": ["Sights##wiki template"]}), _field("rumours", "Rumours", "longtext", {"aka": ["Rumours##wiki template"]}),
			_field("dangers", "Dangers", "longtext")],
		[_t("general", general, "body,f:features,festivals"), _t("residents", "Inhabitants", "residents,relations"), _t("places", "Shops & places", "children"), _t("stock", "Goods & prices", "f:stock"),
			_t("rumours", "Rumours & dangers", "f:rumours,f:dangers"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["region"] = _tpl("region", "Region", "mountain", "#86c6ba", "R", "world", {"en": ["region"], "de": ["region", "gebiet"]},
		"Regions with their places.",
		[_sel("located_in", "Lies in", [_wiki("region")], {"rel": "located_in"}), _field("climate", "Climate", "text"), rulers.duplicate(true),
			_field("landscape", "Landscape", "longtext")],
		[_t("general", general, "body,f:landscape,region_places,festivals,secret,relations,refs")])

	out["faction"] = _tpl("faction", "Faction", "shield", "#bba7ea", "F", "world", {"en": ["faction"], "de": ["fraktion"]},
		"Guilds, orders, cults, gangs.",
		[_sel("category", "Kind##faction", [_opt([["guild", "Guild"], ["house", "House"], ["cult", "Cult"], ["order", "Order"], ["army", "Army"],
				["company", "Company"], ["other", "Other##kind"]])]),
			_sel("rulers", "Leader", [_people()], {"multi": true, "rel": "rules", "reverse": true}),
			_sel("seat", "Seat", [_wiki("location")], {"rel": "seat"}), _sel("parent", "Part of", [_wiki("faction,house")]),
			_field("reputation", "Reputation with the party", "scale"), _field("goal", "Goal", "text"),
			_field("goals", "Goals", "longtext", {"aka": ["Goals and methods##wiki template"]}), _field("means", "Means", "longtext", {"aka": ["Resources##wiki template"]})],
		[_t("general", general, "body,f:goals,f:means"), _t("members", "Members & hierarchy", "members"), _t("relations", "Relations##tab", "relations"),
			_t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["event"] = _tpl("event", "Event", "history", "#a9b6c9", "Ev", "world", {"en": ["event"], "de": ["ereignis"]},
		"Events with year and date.",
		[_field("year", "Year", "number"), _sel("date", "Date", [_src("calendar")], {"create": false}),
			_sel("quest_place", "Takes place in", [_wiki("location,region")], {"rel": "quest_place"}),
			_sel("involved", "Involved", [_wiki("")], {"multi": true, "rel": "involved"}), _sel("era", "Era", [_wiki("era")]),
			_field("consequences", "Consequences", "longtext", {"aka": ["Consequences##wiki template"]})],
		[_t("general", general, "body,f:consequences,secret,relations,refs")])

	out["lore"] = _tpl("lore", "Lore", "sparkles", "#eba77c", "Lo", "world", {"en": ["lore"], "de": ["lore", "wissen"]},
		"Legends, history, magic, customs.",
		[_sel("category", "Kind##lore", [_opt([["legend", "Legend"], ["history", "History##lore"], ["magic", "Magic"], ["custom", "Custom##lore"]])])],
		[_t("general", general, "body,secret,relations,refs")])

	out["quest"] = _tpl("quest", "Quest", "flag", "#e9c75e", "Q", "campaign", {"en": ["quest"], "de": ["quest", "auftrag"]},
		"Quests with steps and the people involved.",
		[_sel("status", "Status", [_opt([["open", "Open##quest"], ["active", "Active##quest"], ["done", "Done##quest"], ["failed", "Failed##quest"]])]),
			_field("level", "Level##quest", "text"), _sel("region", "Region", [_wiki("region")]),
			_sel("quest_place", "Takes place in", [_wiki("location,region", [_from_field("", "located_in", "region")])], {"rel": "quest_place"}),
			_sel("giver", "Quest giver", [_wiki("npc,pc,enemy,faction,house", [_from_field("", "located_in", "region")])], {"multi": true, "rel": "giver"}),
			_sel("reward", "Reward", [_wiki("item"), _cmp("item,magic_item")], {"multi": true, "rel": "reward"}), _field("reward_text", "Reward (text)", "text"),
			_sel("part_of", "Quest line", [_wiki("questline")], {"rel": "part_of"}),
			_sel("first_session", "First in", [_src("sessions")], {"create": false, "default": {"session": true}}),
			_field("steps", "Steps", "checklist"), _field("failure", "Consequences of failure", "longtext")],
		[_t("overview", "Overview##tab", "body,f:failure"), _t("steps", "Steps", "f:steps"), _t("involved", "Involved", "involved,relations"),
			_t("clues", "Clues", "clues"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["questline"] = _tpl("questline", "Quest line", "route", "#e9c75e", "QL", "campaign", {"en": ["questline"], "de": ["questreihe"]},
		"Several quests as one story arc.",
		[_sel("status", "Status", [_opt([["open", "Open##quest"], ["active", "Active##quest"], ["done", "Done##quest"], ["failed", "Failed##quest"]])]),
			_sel("giver", "Quest giver", [_wiki("npc,pc,enemy,faction,house")], {"multi": true, "rel": "giver"})],
		[_t("general", general, "body,quests,secret,relations,refs")])

	out["item"] = _tpl("item", "Item##wiki", "package", "#dfa5cf", "It", "world", {"en": ["item"], "de": ["gegenstand"]},
		"Special items of the world.",
		[_sel("category", "Kind##item", [_opt([["weapon", "Weapon"], ["armour", "Armour"], ["artefact", "Artefact"], ["tool", "Tool"], ["document", "Document"],
				["treasure", "Treasure"], ["other", "Other##kind"]])]),
			_rarity("normal"),
			_sel("basis", "Based on", [_cmp("item,magic_item")]), _field("value", "Value##item", "text"), _field("weight", "Weight", "text"),
			_sel("owner", "Owner##item", [_opt([["party", "The party"]]), _wiki("npc,pc,enemy,faction,house,location")], {"rel": "owner"}),
			_sel("found_at", "Found at", [_wiki("location,region")]), _field("properties", "Properties", "longtext", {"aka": ["Properties##wiki template"]})],
		[_t("general", general, "body,f:properties,secret,relations,refs")])

	# items (December 2026): the category "Items" — loot tables and the treasure generator link to these pages
	var owner_f := func() -> Dictionary:
		return _sel("owner", "Owner##item", [_opt([["party", "The party"]]), _wiki("npc,pc,enemy,faction,house,location")], {"rel": "owner"})
	var found_f := func() -> Dictionary:
		return _sel("found_at", "Found at", [_wiki("location,region")])

	out["weapon"] = _tpl("weapon", "Weapon##wiki", "sword", "#ef918b", "Wp", "world", {"en": ["weapon"], "de": ["waffe"]},
		"Weapons with damage, properties and value.",
		[_sel("weapon_kind", "Kind##item", [_opt([["simple_melee", "Simple melee weapon"], ["martial_melee", "Martial melee weapon"],
				["simple_ranged", "Simple ranged weapon"], ["martial_ranged", "Martial ranged weapon"], ["other", "Other##kind"]])]),
			_field("damage", "Damage##item", "text"), _field("weapon_props", "Weapon properties", "text"), _field("range", "Range##item", "text"),
			_rarity("normal"), _sel("basis", "Based on", [_cmp("item,magic_item")]), _field("value", "Value##item", "text"), _field("weight", "Weight", "text"),
			owner_f.call(), found_f.call(), _field("properties", "Properties", "longtext")],
		[_t("general", general, "body,f:properties,secret,relations,refs")])

	out["armour"] = _tpl("armour", "Armour##wiki", "shield", "#a9b6c9", "Ar", "world", {"en": ["armour", "armor"], "de": ["ruestung"]},
		"Armour and shields with armour class and value.",
		[_sel("armour_kind", "Kind##item", [_opt([["light", "Light armour"], ["medium", "Medium armour"], ["heavy", "Heavy armour"], ["shield", "Shield"],
				["other", "Other##kind"]])]),
			_field("ac", "Armour class", "text"), _field("strength", "Strength needed", "text"), _field("stealth", "Stealth##item", "text"),
			_rarity("normal"), _sel("basis", "Based on", [_cmp("item,magic_item")]), _field("value", "Value##item", "text"), _field("weight", "Weight", "text"),
			owner_f.call(), found_f.call(), _field("properties", "Properties", "longtext")],
		[_t("general", general, "body,f:properties,secret,relations,refs")])

	out["consumable"] = _tpl("consumable", "Potion & consumable", "scroll", "#8fd6a4", "Co", "world",
		{"en": ["potion", "consumable", "scroll"], "de": ["trank", "verbrauchsgut", "schriftrolle"]},
		"Potions, scrolls, poisons and everything else that is used up.",
		[_sel("consumable_kind", "Kind##item", [_opt([["potion", "Potion"], ["scroll", "Scroll"], ["poison", "Poison"], ["ammunition", "Ammunition"],
				["food", "Food & drink"], ["other", "Other##kind"]])]),
			_field("uses", "Uses", "number"), _rarity("normal"), _sel("basis", "Based on", [_cmp("item,magic_item,spell")]),
			_field("value", "Value##item", "text"), _field("weight", "Weight", "text"), owner_f.call(), found_f.call(),
			_field("effect", "Effect", "longtext")],
		[_t("general", general, "body,f:effect,secret,relations,refs")])

	out["wondrous"] = _tpl("wondrous", "Magic item##wiki", "wand-sparkles", "#bba7ea", "Mg", "world",
		{"en": ["magicitem"], "de": ["magischergegenstand", "artefakt"]},
		"Magic items with rarity, attunement and charges.",
		[_sel("magic_kind", "Kind##item", [_opt([["weapon", "Weapon"], ["armour", "Armour"], ["ring", "Ring"], ["rod", "Rod"], ["staff", "Staff"],
				["wand", "Wand##item"], ["wondrous", "Wondrous item"], ["artefact", "Artefact"]])]),
			_rarity(), _sel("attunement", "Attunement", [_opt([["no", "Not needed"], ["yes", "Needed"]])]), _field("attunement_by", "Attunement by", "text"),
			_field("charges", "Charges", "text"), _sel("basis", "Based on", [_cmp("item,magic_item")]),
			_field("value", "Value##item", "text"), _field("weight", "Weight", "text"), owner_f.call(), found_f.call(),
			_field("effect", "Effect", "longtext"), _field("history", "History##item", "longtext")],
		[_t("general", general, "body,f:effect"), _t("history", "History##item", "f:history"), _t("secrets", secrets, "secret"), _t("refs", refs, "relations,refs")])

	out["valuable"] = _tpl("valuable", "Valuable", "sparkles", "#e9c75e", "Va", "world",
		{"en": ["valuable", "gem", "treasure"], "de": ["wertgegenstand", "edelstein", "schatz"]},
		"Gems, art objects, jewellery and trade goods: things that are mainly worth something.",
		[_sel("valuable_kind", "Kind##item", [_opt([["gem", "Gem"], ["art", "Art object"], ["jewellery", "Jewellery"], ["trade", "Trade good"],
				["other", "Other##kind"]])]),
			_rarity("normal"), _field("value", "Value##item", "text"), _field("weight", "Weight", "text"), owner_f.call(), found_f.call(),
			_field("properties", "Properties", "longtext")],
		[_t("general", general, "body,f:properties,secret,relations,refs")])

	out["session_note"] = _tpl("session_note", "Session note", "calendar", "#a9b6c9", "S", "campaign", {"en": ["sessionnote"], "de": ["sessionnotiz"]},
		"Preparation and notes of a session.",
		[_sel("session", "Session", [_src("sessions")], {"create": false, "default": {"session": true}}),
			_sel("date", "In-game date", [_src("calendar")], {"create": false, "default": {"date": true}}), _field("threads", "Open threads", "checklist")],
		[_t("general", general, "body,f:threads,secret,refs")])

	out["scene_note"] = _tpl("scene_note", "Scene note", "film", "#a9b6c9", "Sc", "campaign", {"en": ["scenenote"], "de": ["szenennotiz"]},
		"Notes of a scene.", [_sel("scene", "Scene", [_src("scenes")], {"create": false})],
		[_t("general", general, "body,secret,refs")])

	out["handout"] = _tpl("handout", "Handout", "file-text", "#c9d1dc", "H", "campaign", {"en": ["handout"], "de": ["handout"]},
		"Texts and pictures for the players.", [_sel("recipients", "Given to", [_src("players")], {"multi": true, "create": false})],
		[_t("general", general, "body,secret,refs")])

	out["journal"] = _tpl("journal", "Journal", "book", "#c9d1dc", "J", "campaign", {"en": ["journal"], "de": ["tagebuch"]},
		"The campaign journal.", [_sel("session", "Session", [_src("sessions")], {"create": false, "default": {"session": true}}),
			_sel("decided", "Decided in", [_src("log")], {"create": false}), _sel("weather", "Weather", [_src("weather")], {"create": false})],
		[_t("general", general, "body,secret,refs")])

	out["note"] = _tpl("note", "Note", "notebook-pen", "#c9d1dc", "No", "world", {"en": ["note"], "de": ["notiz"]},
		"Free notes; folders stay.", [], [_t("general", general, "body,secret,refs")])

	out["deity"] = _tpl("deity", "Deity", "sun", "#f0d58a", "De", "world", {"en": ["deity", "god"], "de": ["gottheit", "gott"]},
		"Gods with domains, church and myths.",
		[_sel("domains", "Domains", [_opt(["Life", "Light", "War", "Death", "Knowledge", "Nature", "Tempest", "Trickery", "Forge", "Grave", "Order", "Peace", "Twilight", "Arcana"]),
				_src("values")], {"multi": true, "add_option": true, "create": false}),
			_field("symbol", "Holy symbol", "text"), _field("alignment", "Alignment", "text"),
			_field("commandments", "Commandments", "longtext", {"aka": ["Teachings##wiki template", "Teachings"]}),
			_field("worship", "Worship", "longtext", {"aka": ["Worship##wiki template"]}), _field("myths", "Myths", "longtext", {"aka": ["Myths##wiki template"]})],
		[_t("general", general, "body,f:commandments"), _t("church", "Church & followers", "f:worship,festivals,followers,temples"), _t("myths", "Myths", "f:myths"),
			_t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["culture"] = _tpl("culture", "People & culture", "globe", "#d8b48a", "Pe", "world", {"en": ["culture", "people"], "de": ["volk", "kultur"]},
		"Peoples with customs, language and settlements.",
		[_languages_field(), _field("government", "Government", "text"),
			_field("appearance", "Appearance", "longtext"), _field("customs", "Customs", "longtext"), _field("values_text", "Values##culture", "longtext")],
		[_t("general", general, "body,f:appearance,f:customs"), _t("society", "Society", "f:values_text"), _t("representatives", "Representatives", "representatives"),
			_t("settlements", "Settlements", "settlements"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["shop"] = _tpl("shop", "Shop & merchant", "store", "#e2c08d", "Sh", "world", {"en": ["shop", "merchant"], "de": ["laden", "händler"]},
		"Shops with their stock and staff.",
		[_sel("located_in", "Location", [_wiki("location")], {"rel": "located_in"}),
			_sel("shopkeeper", "Owner##shop", [_wiki("npc,pc,enemy", [_from_field("", "located_in", "located_in")])]),
			_sel("prices", "Price level", [_opt([["cheap", "Cheap"], ["normal", "Normal##price"], ["expensive", "Expensive"]])]),
			_field("stock", "Stock", "wares", {"sources": [_cmp("item,magic_item"), _wiki("item")]}), _field("rumours", "Rumours", "longtext")],
		[_t("general", general, "body"), _t("stock", "Stock", "f:stock"), _t("staff", "Owner & staff", "residents,relations"),
			_t("rumours", "Rumours", "f:rumours"), _t("secrets", secrets, "secret")])

	out["vehicle"] = _tpl("vehicle", "Vehicle", "compass", "#7fb3d5", "Ve", "world", {"en": ["vehicle", "ship"], "de": ["fahrzeug", "schiff"]},
		"Ships and boats with captain, home port and cargo.",
		[_sel("type", "Type##vehicle", [_opt([["cog", "Cog"], ["galley", "Galley"], ["riverboat", "Riverboat"], ["caravel", "Caravel"], ["airship", "Airship"]])], {"add_option": true}),
			_sel("faction", "Faction", [_wiki("faction,house")]),
			_sel("captain", "Captain", [_wiki("npc,pc,enemy", [_from_field("member_of", "is", "faction")])]),
			_sel("home_port", "Home port", [_wiki("location")]), _field("crew", "Crew", "number"),
			_sel("condition", "Condition##vehicle", [_opt([["seaworthy", "Seaworthy"], ["damaged", "Damaged"], ["wreck", "Wreck"]])]),
			_field("cargo", "Cargo & freight", "longtext"), _field("route", "Route", "longtext")],
		[_t("general", general, "body"), _t("cargo", "Cargo & route", "f:cargo,f:route"), _t("crew", "Crew##tab", "members"), _t("secrets", secrets, "secret")])

	out["route"] = _tpl("route", "Travel route", "map", "#9fc5a8", "Rt", "world", {"en": ["route"], "de": ["route", "reiseroute"]},
		"Routes with stages and dangers.",
		[_sel("from", "From", [_wiki("location,region")]), _sel("to", "To", [_wiki("location,region")]), _field("duration", "Duration", "text"),
			_field("stages", "Stages", "checklist"), _field("dangers", "Dangers & encounters", "longtext")],
		[_t("route", "Route##tab", "body,f:stages"), _t("dangers", "Dangers & encounters", "f:dangers"), _t("secrets", secrets, "secret"), _t("refs", refs, "refs")])

	out["encounter"] = _tpl("encounter", "Encounter", "swords", "#ef918b", "En", "campaign", {"en": ["encounter"], "de": ["begegnung"]},
		"Prepared fights and encounters with a list of foes.",
		[_sel("quest_place", "Location##encounter", [_wiki("location,region")], {"rel": "quest_place"}),
			_sel("difficulty", "Difficulty", [_opt([["easy", "Easy"], ["medium", "Medium##difficulty"], ["hard", "Hard"], ["deadly", "Deadly##threat"]])]),
			_sel("scene", "Scene / map", [_src("scenes"), _src("library", {"kinds": ["map"]})], {"create": false}),
			_field("foe_list", "Foes", "wares", {"sources": [_cmp("monster"), _wiki("enemy,npc")]}),
			_field("tactics", "Tactics", "longtext"), _field("reward_text", "Reward", "longtext")],
		[_t("overview", "Overview##tab", "body"), _t("foes", "Foes & tactics", "f:foe_list,f:tactics"), _t("reward", "Reward", "f:reward_text"),
			_t("secrets", secrets, "secret")])

	out["clue"] = _tpl("clue", "Clue", "search", "#e9c75e", "Cl", "campaign", {"en": ["clue"], "de": ["hinweis"]},
		"Clues: where they are found and where they lead. Found = known to the players.",
		[_sel("quest", "Quest", [_wiki("quest")]),
			_sel("found_at", "Found at", [_wiki("location,region", [_from_field("", "located_in", "quest>region")])]),
			_sel("leads_to", "Leads to", [_wiki("")], {"multi": true})],
		[_t("general", general, "body,secret,refs")])

	out["hazard"] = _tpl("hazard", "Trap & puzzle", "triangle-alert", "#ef918b", "Tr", "world", {"en": ["trap", "puzzle", "hazard"], "de": ["falle", "rätsel"]},
		"Traps, puzzles and obstacles.",
		[_sel("kind", "Kind##hazard", [_opt([["trap", "Trap"], ["puzzle", "Puzzle"], ["obstacle", "Obstacle"]])]), _field("dc", "DC", "number"),
			_field("trigger", "Trigger", "text"), _field("effect", "Effect", "longtext"), _field("solution", "Solution", "longtext"),
			_field("consequences", "Consequences", "longtext")],
		[_t("general", general, "body,f:effect"), _t("solution", "Solution", "f:solution"), _t("consequences", "Consequences", "f:consequences"),
			_t("secrets", secrets, "secret")])

	out["era"] = _tpl("era", "Era", "hourglass", "#a9b6c9", "Er", "world", {"en": ["era"], "de": ["zeitalter", "epoche"]},
		"Ages with a timeline of their events.",
		[_field("start", "From year", "number"), _field("end", "To year", "number"), _field("powers", "Rulers & powers", "longtext")],
		[_t("general", general, "body"), _t("timeline", "Timeline", "timeline"), _t("powers", "Rulers & powers", "f:powers"), _t("secrets", secrets, "secret")])

	out["festival"] = _tpl("festival", "Festival", "tent", "#e9a5b8", "Fe", "world", {"en": ["festival", "holiday"], "de": ["fest", "feiertag"]},
		"Holidays and markets that stand in the calendar.",
		[_sel("held_in", "Where##festival", [_wiki("location,region")], {"multi": true}), _sel("honours", "Deity", [_wiki("deity")]),
			_field("customs", "Customs", "longtext")],
		[_t("general", general, "feast,body,f:customs,secret,relations,refs")])

	out["house"] = _tpl("house", "House & dynasty", "crown", "#bba7ea", "Ho", "world", {"en": ["house", "dynasty"], "de": ["haus", "dynastie"]},
		"Noble houses with coat of arms, seat and family tree.",
		[_field("arms", "Coat of arms", "text"), _sel("seat", "Seat", [_wiki("location")], {"rel": "seat"}),
			_sel("rulers", "Head of the house", [_people()], {"rel": "rules", "reverse": true}), _field("motto", "Motto", "text")],
		[_t("general", general, "body"), _t("members", "Members & family tree", "members,family"), _t("relations", "Relations##tab", "relations"),
			_t("secrets", secrets, "secret")],
		{"family": true})
	return out
