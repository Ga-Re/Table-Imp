class_name GenLists
extends RefCounted
## The lists the generators draw from: the supplied ones, those of installed list packages (GenPacks) and the GM's own –
## what is switched off, added or changed in them, and named selections that say which lists are used.
##
## `<workspace>/gen/lists.json`: {version, changes: {list: {entry: {off, f, if, text, cp}}}, added: {list: [entry]},
##   own: [{id, name, mode, target, row, species, learn}], sets: [{id, name}], on: {set: {list: bool}}, learn: {list: bool}}
## The supplied lists are never written to: a change is kept beside them, so an update of the app or of a package keeps it.
##
##   GenLists.draw("npc.traits", rng, ctx)       one entry in the form the generator knows ([English, German, …]), null = none
##   GenLists.many("tavern.dishes", rng, ctx, "low")   all that fit, shuffled, the frequent ones more often in front
##   GenLists.rows(id) / set_entry / add_entries / remove_entry      what the editor shows and changes
##   GenLists.sets() / active() / choose(id) / switch(list, on)      selections; each world has its preset one
##
## ctx says what is known when an entry is drawn: {species, occupation, tavern, place: [EnemyDB.ENVIRONMENTS keys]}. An entry
## with a condition ("only by the coast") is left out when that is known and does not fit.
## As long as nothing was changed, everything is drawn as supplied (same seed, same result).
##
## Names: every supplied culture has a list of its own ("names.elvish": first names for women and men, family names). Its switch
## is that of the culture; the list "Name cultures" shows all of them at once. Besides, new names are made up from the syllables
## of the culture (GenNames) unless that is switched off (set_learn).

const STANDARD := "std"
const SETTING := "gen_set"                   # {world id: selection that is used instead of the preset one}
const RARE := 1
const NORMAL := 2
const OFTEN := 3
const FACTOR := {1: 0.25, 2: 1.0, 3: 3.0}
const CULTURE := "list:"                     # culture key of an own list of names
const NAMES := "names."                      # + key of a supplied culture: the list with its names
const CULTURES := "names.cultures"           # the supplied cultures themselves
const NAME_USERS := ["names", "npc", "tavern", "hook", "shop"]
const MAX_DEPTH := 6

## Generators that use lists: key, label, icon.
const GENS := [["npc", "NPC", "user"], ["tavern", "Tavern", "flame"], ["rumour", "Rumour", "message-square"], ["hook", "Plot hook", "scroll"],
	["treasure", "Treasure", "crown"], ["shop", "Shop", "store"], ["names", "Names", "tag"]]
## id = <file>.<key> in assets/data/generators; shape: pair | mf (one word for women, one for men) | noun | weight | species | item |
## culture | name (entries of NAME_GROUPS); users: the generators that draw from it; hint: how an entry has to read so that the sentence fits.
const BASE := [
	{"id": "npc.occupations", "name": "Occupations##genlist", "shape": "mf", "users": ["npc", "tavern", "hook", "shop"], "groups": "occupation"},
	{"id": "npc.species", "name": "Species##genlist", "shape": "species", "users": ["npc", "tavern", "hook", "shop"]},
	{"id": "npc.ages", "name": "Ages##genlist", "shape": "weight", "users": ["npc"]},
	{"id": "npc.builds", "name": "Builds##genlist", "users": ["npc"]},
	{"id": "npc.features", "name": "Features##genlist", "users": ["npc"], "hint": "The sentence is “… has …”: write “a crooked nose”."},
	{"id": "npc.clothing", "name": "Clothing##genlist", "users": ["npc"], "hint": "Write it with its verb: “wears a leather apron”."},
	{"id": "npc.traits", "name": "Personality traits##genlist", "users": ["npc", "tavern", "shop"], "hint": "Write it with its verb: “trusts nobody at first”."},
	{"id": "npc.voices", "name": "Voices##genlist", "users": ["npc"]},
	{"id": "npc.quirks", "name": "Quirks##genlist", "users": ["npc"]},
	{"id": "npc.motivations", "name": "Motivations##genlist", "users": ["npc"]},
	{"id": "npc.secrets", "name": "Secrets##genlist", "users": ["npc"]},
	{"id": "names.cultures", "name": "Name cultures##genlist", "shape": "culture", "users": NAME_USERS, "fixed": true},
	{"id": "names.places", "name": "Whole place names##genlist", "path": ["places", "whole"], "users": ["hook"], "hint": "Complete names, they are drawn as they are."},
	{"id": "names.places_a", "name": "Place names, first part##genlist", "path": ["places", "a"], "users": ["hook"], "hint": "The first part of a place name: “Bracken” + “ford”."},
	{"id": "names.places_b", "name": "Place names, second part##genlist", "path": ["places", "b"], "users": ["hook"], "hint": "The second part of a place name: “Bracken” + “ford”."},
	{"id": "tavern.names", "name": "Whole tavern names##genlist", "users": ["tavern"], "hint": "Complete names, they are drawn as they are."},
	{"id": "tavern.adjectives", "name": "Tavern names, first part##genlist", "users": ["tavern"], "hint": "The first part of “The Laughing Dragon”."},
	{"id": "tavern.nouns", "name": "Tavern names, second part##genlist", "shape": "noun", "users": ["tavern"], "groups": "gender", "hint": "The second part of “The Laughing Dragon”."},
	{"id": "tavern.places", "name": "Kinds of house##genlist", "users": ["tavern"], "hint": "For names like “Mara's Rest”."},
	{"id": "tavern.light", "name": "Light##genlist", "users": ["tavern"], "hint": "A whole sentence without the full stop."},
	{"id": "tavern.smell", "name": "Smells##genlist", "users": ["tavern"], "hint": "The sentence is “It smells of …”."},
	{"id": "tavern.sound", "name": "Sounds##genlist", "users": ["tavern"], "hint": "A whole sentence without the full stop."},
	{"id": "tavern.crowd", "name": "Guests##genlist", "users": ["tavern"], "hint": "A whole sentence without the full stop."},
	{"id": "tavern.features", "name": "Special features##genlist", "users": ["tavern"]},
	{"id": "tavern.dishes", "name": "Dishes##genlist", "users": ["tavern"], "groups": "class"},
	{"id": "tavern.drinks", "name": "Drinks##genlist", "users": ["tavern"], "groups": "class"},
	{"id": "tavern.patron_doing", "name": "What patrons do##genlist", "users": ["tavern"], "hint": "Write it with its verb: “sits alone, staring at the door”."},
	{"id": "rumours.whole", "name": "Whole rumours##genlist", "users": ["rumour", "tavern"], "hint": "Complete sentences, they are drawn as they are."},
	{"id": "rumours.subjects", "name": "Rumours: who##genlist", "users": ["rumour", "tavern"], "hint": "The first half of a rumour: “the mayor” + “has not been seen for three days”."},
	{"id": "rumours.events", "name": "Rumours: what##genlist", "users": ["rumour", "tavern"], "hint": "The second half of a rumour: “the mayor” + “has not been seen for three days”."},
	{"id": "rumours.openers", "name": "Rumours: beginnings##genlist", "users": ["rumour", "tavern"], "hint": "{x} stands for the rumour: “They say {x}.”"},
	{"id": "rumours.sources", "name": "Heard from##genlist", "users": ["rumour"]},
	{"id": "rumours.truth", "name": "Truth##genlist", "shape": "weight", "users": ["rumour"]},
	{"id": "rumours.hooks", "name": "Plot hooks##genlist", "users": ["hook"], "hint": "{npc}, {place} and {reward} are filled in."},
	{"id": "treasure.gems", "name": "Gems##genlist", "users": ["treasure"], "groups": "value"},
	{"id": "treasure.gem_forms", "name": "Cuts of gems##genlist", "users": ["treasure"]},
	{"id": "treasure.art", "name": "Art objects##genlist", "users": ["treasure"], "groups": "value"},
	{"id": "shop.items", "name": "Goods##genlist", "shape": "item", "users": ["shop"], "groups": "goods"},
]
const OCCUPATION_TAGS := [["tavern", "Tavern folk"], ["craft", "Crafts"], ["rural", "Countryside"], ["trade", "Trade"],
	["criminal", "Underworld"], ["law", "Law & order"], ["faith", "Faith"], ["learned", "Scholars"], ["noble", "Nobility"],
	["martial", "Soldiers"], ["entertain", "Entertainers"], ["travel", "Travellers"], ["poor", "Poor folk"]]
const CLASSES := [["low", "Simple##meal"], ["mid", "Decent##meal"], ["high", "Fine##meal"]]
const GOODS := [["gear", "Equipment"], ["weapon", "Weapons"], ["ammo", "Ammunition"], ["armor", "Armor"], ["alchemy", "Alchemy##goods"]]
## Entries of a list of names: whose name it is (supplied lists have no places).
const NAME_GROUPS := [["f", "First name, female"], ["m", "First name, male"], ["", "First name"], ["last", "Family name"], ["place", "Place##name of a place"]]


class Hub extends RefCounted:
	signal changed


static var _hub: Hub
static var _doc: Dictionary = {}
static var _from := ""
static var _rev := 0
static var _pools: Dictionary = {}           # "set|list" -> pool
static var _pools_rev := -1
static var _stamps: Dictionary = {}
static var _depth := 0
static var _ctx: Dictionary = {}
static var _bare: RegEx
static var _defs: Dictionary = {}            # id -> definition of a supplied list


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub


## Goes up with every change (caches of other classes).
static func rev() -> int:
	return _rev

# ================================================================ file

static func path() -> String:
	return App.ws("gen", "lists.json")


static func doc() -> Dictionary:
	if _from != path():
		_from = path()
		var d: Variant = Store.read_json(_from, {})
		_doc = d if d is Dictionary else {}
		for k: String in ["changes", "added", "on", "learn"]:
			if not (_doc.get(k) is Dictionary):
				_doc[k] = {}
		for k: String in ["own", "sets"]:
			_doc[k] = (_doc.get(k) as Array).filter(func(e: Variant) -> bool: return e is Dictionary and not str((e as Dictionary).get("id", "")).is_empty()) if _doc.get(k) is Array else []
		_rev += 1
	return _doc


static func _save() -> void:
	_rev += 1
	if App.configured:
		_doc["version"] = 1
		Store.ensure_dir(_from.get_base_dir())
		Store.write_json(_from, _doc)
	hub().changed.emit()


## Tests, a package was installed or removed: read and build everything again.
static func forget() -> void:
	_from = ""
	_rev += 1
	hub().changed.emit()


## Everything as it is now, for an undo: put_back(snapshot).
static func snapshot() -> Dictionary:
	return doc().duplicate(true)


static func put_back(snap: Dictionary) -> void:
	doc()
	_doc = snap.duplicate(true)
	_save()

# ================================================================ which lists there are

## Definitions of the supplied lists: BASE, and behind the cultures a list of names for each of them.
static func supplied() -> Dictionary:
	if _defs.is_empty():
		for b: Dictionary in BASE:
			_defs[b["id"]] = b
			if b["id"] == CULTURES:
				for k: String in GenEngine.data("names").get("cultures", {}):
					_defs[NAMES + k] = {"id": NAMES + k, "culture": k, "shape": "name", "path": ["cultures", k, "names"], "users": NAME_USERS, "groups": "name"}
	return _defs


## All lists: supplied, from packages, own. {id, name, from ("base" | "pack" | "own"), pack (its name), shape, users, groups, hint,
## mode ("" | "add" | "replace" | "row" | "culture" | "free"), target, row {gen, label, chance, gm}, species, learn, fixed,
## culture (key of the supplied culture whose names these are)}
static func all() -> Array:
	var key := "all|" + I18n.language
	var got: Variant = _cached(key)
	if got is Array:
		return got
	var out: Array = []
	for b: Dictionary in supplied().values():
		var culture := str(b.get("culture", ""))
		out.append({"id": b["id"], "name": I18n.t(str(b["name"])) if culture.is_empty() else I18n.t("Names: %s") % GenEngine.loc(GenNames.culture(culture).get("label", culture)),
			"from": "base", "pack": "", "shape": str(b.get("shape", "pair")), "users": b["users"], "groups": str(b.get("groups", "")), "hint": I18n.t(str(b["hint"])) if b.has("hint") else "",
			"mode": "", "target": "", "row": {}, "species": "", "learn": true, "fixed": bool(b.get("fixed", false)), "culture": culture})
	for l: Dictionary in GenPacks.lists():
		out.append(_whole(l, "pack"))
	for l: Dictionary in doc()["own"]:
		out.append(_whole(l, "own"))
	for l: Dictionary in out:
		l["learn"] = bool(_doc["learn"].get(l["id"], l["learn"]))
	_pools[key] = out
	return out


static func _whole(l: Dictionary, from: String) -> Dictionary:
	var mode := str(l.get("mode", "free"))
	var target := _base_def(str(l.get("target", ""))) if mode in ["add", "replace"] else {}
	if target.is_empty() and mode in ["add", "replace"]:
		mode = "free"
	var row: Dictionary = l["row"] if l.get("row") is Dictionary else {}
	var users: Array = target.get("users", [])
	if mode == "row":
		users = [str(row.get("gen", "npc"))]
	elif mode == "culture":
		users = NAME_USERS
	return {"id": str(l["id"]), "name": GenEngine.loc(l.get("name", "")), "from": from, "pack": GenEngine.loc(l.get("pack", "")), "mode": mode,
		"shape": "name" if mode == "culture" else str(target.get("shape", "pair")), "users": users, "groups": "name" if mode == "culture" else str(target.get("groups", "")),
		"hint": I18n.t(str(target["hint"])) if target.has("hint") else "", "target": str(target.get("id", "")), "row": row,
		"species": str(l.get("species", "")), "learn": bool(l.get("learn", true)), "fixed": false, "culture": ""}


static func _base_def(id: String) -> Dictionary:
	return supplied().get(id, {})


## A list by id or name ({} = unknown).
static func get_list(id: String) -> Dictionary:
	var by: Variant = _cached("by|" + I18n.language)
	if not (by is Dictionary):
		by = {}
		for l: Dictionary in all():
			by[str(l["id"])] = l
		_pools["by|" + I18n.language] = by
	if (by as Dictionary).has(id):
		return by[id]
	var low := id.strip_edges().to_lower()
	for l: Dictionary in all():
		if str(l["name"]).to_lower() == low:
			return l
	return {}


static func exists(id: String) -> bool:
	return not get_list(id).is_empty()


## The lists a generator draws from. Kinds of own generators ("own:<id>"): the ones its rows name.
static func lists_for(kind: String) -> Array:
	if kind.begins_with("own:"):
		var ids := GenKit.lists_of(kind.substr(4))
		return all().filter(func(l: Dictionary) -> bool: return ids.has(l["id"]) or ids.has(l["target"]) or (l["mode"] == "row" and (l["users"] as Array).has(kind)))
	return all().filter(func(l: Dictionary) -> bool: return (l["users"] as Array).has(kind))


## {on, all, own}: "7 of 9 lists on, 2 of your own".
static func count_for(kinds: Array) -> Dictionary:
	var seen := {}
	var on := 0
	var own := 0
	var pack := 0
	for k: String in kinds:
		for l: Dictionary in lists_for(k):
			if seen.has(l["id"]):
				continue
			seen[l["id"]] = true
			if is_on(str(l["id"])):
				on += 1
				own += int(l["from"] == "own")
				pack += int(l["from"] == "pack")
	return {"on": on, "all": seen.size(), "own": own, "pack": pack}


## [[key, label], …] an entry of this list can belong to ([] = free words).
static func group_items(l: Dictionary) -> Array:
	match str(l.get("groups", "")):
		"occupation":
			return OCCUPATION_TAGS.map(func(t: Array) -> Array: return [t[0], I18n.t(str(t[1]))])
		"gender":
			return [["m", "der"], ["f", "die"], ["n", "das"]] if GenEngine.lang_of() == "de" else []  # i18n-ok (German articles)
		"class":
			return CLASSES.map(func(t: Array) -> Array: return [t[0], I18n.t(str(t[1]))])
		"goods":
			return GOODS.map(func(t: Array) -> Array: return [t[0], I18n.t(str(t[1]))])
		"name":
			return NAME_GROUPS.slice(0, NAME_GROUPS.size() if str(l["culture"]).is_empty() else -1).map(func(t: Array) -> Array: return [t[0], I18n.t(str(t[1]))])
		"value":
			var id := str(l["target"]) if not str(l.get("target", "")).is_empty() else str(l["id"])
			var by: Variant = _raw_data(_base_def(id))
			return (by as Dictionary).keys().map(func(k: String) -> Array: return [k, GenEngine.gold(int(k))]) if by is Dictionary else []
	return []


## Does this list have a word for the group of an entry in the current language?
static func has_groups(l: Dictionary) -> bool:
	return not bool(l.get("fixed", false)) and not str(l.get("shape", "")) in ["weight", "species", "culture"] and (str(l.get("groups", "")).is_empty() or not group_items(l).is_empty())

# ================================================================ entries

static func _raw_data(b: Dictionary) -> Variant:
	if b.is_empty():
		return []
	var id := str(b["id"])
	var d: Variant = GenEngine.data(id.get_slice(".", 0))
	for k: String in b.get("path", [id.get_slice(".", 1)]):
		d = (d as Dictionary).get(k, []) if d is Dictionary else []
	return d


## Supplied entries of a list as [{key, raw, group, w}] (packages: their own form is brought into that of the target).
static func _source(l: Dictionary) -> Array:
	var out: Array = []
	var used := {}
	if l["from"] == "pack":
		for e: Dictionary in GenPacks.entries(str(l["id"])):
			out.append({"key": _free(str(GenEngine.loc(e["text"], "en")), used), "raw": _raw_of(l, e), "group": str(e.get("group", "")), "w": 1.0,
				"f": clampi(int(e.get("f", NORMAL)), RARE, OFTEN), "if": e.get("if", {}) if e.get("if") is Dictionary else {}, "fill": true})
		return out
	if l["from"] != "base":
		return out
	var d: Variant = _raw_data(_base_def(str(l["id"])))
	if d is Dictionary and str(l["shape"]) == "culture":
		for k: String in d:
			out.append({"key": k, "raw": k, "group": "", "w": 1.0})
	elif d is Dictionary:
		for g: String in d:
			for v: Variant in d[g]:
				var e: Array = v if v is Array else [v, v]         # names are the same in both languages
				out.append({"key": _free(str(e[0]), used), "raw": e, "group": g, "w": 1.0})
	else:
		for e: Variant in d if d is Array else []:
			if e is Dictionary:
				out.append({"key": str(e["key"]), "raw": e, "group": "", "w": float(e.get("w", 1.0))})
				continue
			var g := ""
			var w := 1.0
			match str(l["shape"]):
				"mf", "noun", "item":
					g = str(e[3])
				"weight":
					w = float(e[2])
			out.append({"key": _free(str(e[0]), used), "raw": e, "group": g, "w": w})
	return out


static func _free(key: String, used: Dictionary) -> String:
	var n := int(used.get(key, 0))
	used[key] = n + 1
	return key if n == 0 else "%s#%d" % [key, n + 1]


## An entry in the form its generator draws: [English, German, …].
static func _raw_of(l: Dictionary, e: Dictionary) -> Variant:
	var t: Variant = e.get("text", "")
	var en := GenEngine.loc(t, "en").strip_edges()
	var de := GenEngine.loc(t, "de").strip_edges()
	var g := str(e.get("group", ""))
	match str(l["shape"]):
		"mf":
			var p := _halves(de)
			return [_halves(en)[0], p[0], p[1], g]
		"noun":
			var p := _halves(de)
			return [_halves(en)[0], p[0], p[1], g if g in ["m", "f", "n"] else "m"]
		"weight":
			return [en, de, 1.0]
		"item":
			return [en, de, int(e.get("cp", 100)), g if not g.is_empty() else "gear"]
		"species":
			var p := _halves(de)
			return {"key": str(e.get("key", e.get("id", en))), "en": _halves(en)[0], "de_m": p[0], "de_f": p[1], "w": 5.0, "cultures": GenNames.keys()}
	return [en, de]


## "Wirt / Wirtin" → ["Wirt", "Wirtin"]; one word stands for both.
static func _halves(s: String) -> PackedStringArray:
	var p := s.split(" / ", false)
	return PackedStringArray([p[0].strip_edges(), p[1].strip_edges()]) if p.size() > 1 else PackedStringArray([s, s])


## How an entry reads in the editor.
static func _text_of(l: Dictionary, raw: Variant) -> String:
	if raw is Dictionary:
		return str(raw["en"]) if GenEngine.lang_of() == "en" else _both(str(raw["de_m"]), str(raw["de_f"]))
	if str(l["shape"]) == "culture":
		return GenEngine.loc(GenNames.culture(str(raw)).get("label", raw))
	if GenEngine.lang_of() == "de" and str(l["shape"]) in ["mf", "noun"]:
		return _both(str(raw[1]), str(raw[2]))
	return GenEngine.loc(raw)


static func _both(a: String, b: String) -> String:
	return a if a == b else "%s / %s" % [a, b]


## All entries of a list for the editor: [{key, text, group, f, off, if, cp, own (added by the GM), changed, raw, w, fill}].
static func rows(id: String) -> Array:
	var key := "rows|%s|%s" % [I18n.language, id if id != CULTURES else id + "|" + active()]
	var got: Variant = _cached(key)
	if got is Array:
		return got
	var l := get_list(id)
	var out: Array = []
	if l.is_empty():
		return out
	var changes: Dictionary = doc()["changes"].get(l["id"], {})
	for s: Dictionary in _source(l):
		var c: Dictionary = changes.get(s["key"], {})
		var raw: Variant = s["raw"]
		var row := {"key": s["key"], "group": s["group"], "f": int(c.get("f", s.get("f", NORMAL))), "off": bool(c.get("off", false)), "if": c.get("if", s.get("if", {})),
			"cp": int(raw[2]) if str(l["shape"]) == "item" else 0, "own": false, "changed": not c.is_empty(), "raw": raw, "w": s["w"], "fill": bool(s.get("fill", false))}
		if c.has("text") or c.has("cp"):
			row["cp"] = int(c.get("cp", row["cp"]))
			if str(l["shape"]) != "species":
				row["raw"] = _raw_of(l, {"text": c.get("text", _text_of(l, raw)), "group": s["group"], "cp": row["cp"]})
			row["fill"] = c.has("text") or row["fill"]
		row["text"] = _text_of(l, row["raw"])
		if l["id"] == CULTURES:
			row["off"] = not is_on(NAMES + str(s["key"]))
		out.append(row)
	for a: Dictionary in doc()["added"].get(l["id"], []):
		var raw: Variant = _raw_of(l, a)
		out.append({"key": str(a["id"]), "text": _text_of(l, raw), "group": str(a.get("group", "")), "f": int(a.get("f", NORMAL)), "off": bool(a.get("off", false)),
			"if": a.get("if", {}), "cp": int(a.get("cp", 0)), "own": true, "changed": false, "raw": raw, "w": 5.0 if str(l["shape"]) in ["species"] else 3.0 if str(l["shape"]) == "weight" else 1.0, "fill": true})
	_pools[key] = out
	return out


static func row_of(id: String, key: String) -> Dictionary:
	for r: Dictionary in rows(id):
		if r["key"] == key:
			return r
	return {}


## {all, own, off}: "78 + 6".
static func size_of(id: String) -> Dictionary:
	var out := {"all": 0, "own": 0, "off": 0}
	for r: Dictionary in rows(id):
		out["own" if r["own"] else "all"] += 1
		if r["off"]:
			out["off"] += 1
	return out


static func is_changed(id: String) -> bool:
	if id == CULTURES and supplied().values().any(func(b: Dictionary) -> bool: return b.has("culture") and not is_on(str(b["id"]))):
		return true
	return doc()["learn"].has(id) or not (doc()["changes"].get(id, {}) as Dictionary).is_empty() or (get_list(id).get("from", "") != "own" and not (doc()["added"].get(id, []) as Array).is_empty())

# ================================================================ changing entries

## patch: {off, f, if, text, cp, group}. A supplied entry keeps what it was; a value that is back at the usual one is forgotten.
static func set_entry(id: String, key: String, patch: Dictionary) -> void:
	if id == CULTURES and patch.has("off"):        # a culture is on or off with its names
		switch(NAMES + key, not bool(patch["off"]))
		patch = patch.duplicate()
		patch.erase("off")
		if patch.is_empty():
			return
	var added: Array = doc()["added"].get(id, [])
	for a: Dictionary in added:
		if str(a["id"]) == key:
			a.merge(patch, true)
			_save()
			return
	var by: Dictionary = (_doc["changes"] as Dictionary).get_or_add(id, {})
	var c: Dictionary = by.get_or_add(key, {})
	var s := {}
	for e: Dictionary in _source(get_list(id)):
		if e["key"] == key:
			s = e
	for k: String in patch:
		var usual: Variant = {"off": false, "f": int(s.get("f", NORMAL)), "if": s.get("if", {}), "text": _text_of(get_list(id), s["raw"]) if not s.is_empty() else ""}.get(k)
		if patch[k] == usual:
			c.erase(k)
		else:
			c[k] = patch[k]
	if c.is_empty():
		by.erase(key)
	if by.is_empty():
		(_doc["changes"] as Dictionary).erase(id)
	_save()


## A supplied entry as it came.
static func reset_entry(id: String, key: String) -> void:
	var by: Dictionary = doc()["changes"].get(id, {})
	if by.erase(key):
		if by.is_empty():
			(_doc["changes"] as Dictionary).erase(id)
		_save()


## New entries [{text, group, f, if, cp}] at the end. Texts that are there already are left out. -> how many
static func add_entries(id: String, list: Array) -> int:
	var l := get_list(id)
	if l.is_empty() or bool(l["fixed"]):
		return 0
	var there := {}
	for r: Dictionary in rows(id):
		there["%s|%s" % [str(r["text"]).to_lower(), r["group"] if l["shape"] == "name" else ""]] = true
	var into: Array = (doc()["added"] as Dictionary).get_or_add(id, [])
	var n := 0
	for e: Dictionary in list:
		var t: Variant = e.get("text", "")
		var shown := GenEngine.loc(t).strip_edges()
		var mark := "%s|%s" % [shown.to_lower(), str(e.get("group", "")) if l["shape"] == "name" else ""]
		if shown.is_empty() or there.has(mark):
			continue
		there[mark] = true
		var a := {"id": Store.new_id(), "text": t}
		for k: String in ["group", "f", "if", "cp"]:
			if e.has(k):
				a[k] = e[k]
		into.append(a)
		n += 1
	if into.is_empty():
		(_doc["added"] as Dictionary).erase(id)
	if n > 0:
		_save()
	return n


static func remove_entry(id: String, key: String) -> void:
	var added: Array = doc()["added"].get(id, [])
	for i in added.size():
		if str(added[i]["id"]) == key:
			added.remove_at(i)
			if added.is_empty():
				(_doc["added"] as Dictionary).erase(id)
			_save()
			return


## A supplied list as it came: without changes and without added entries.
static func reset(id: String) -> void:
	(doc()["changes"] as Dictionary).erase(id)
	(_doc["added"] as Dictionary).erase(id)
	(_doc["learn"] as Dictionary).erase(id)
	if id == CULTURES:                             # all of them on
		for b: Dictionary in supplied().values():
			if b.has("culture"):
				((_doc["on"] as Dictionary).get(active(), {}) as Dictionary).erase(b["id"])
	_save()


## A list of names: shall new ones be made up besides those in the list?
static func set_learn(id: String, on: bool) -> void:
	if get_list(id).get("from", "") == "own":
		update_list(id, {"learn": on})
		return
	(doc()["learn"] as Dictionary).erase(id)
	_rev += 1
	if bool(get_list(id).get("learn", true)) != on:
		_doc["learn"][id] = on
	_save()

# ================================================================ own lists

## def: {name, mode, target, row, species, learn}. The list is on in the selection that is in use. -> its id
static func create_list(def: Dictionary, entries: Array = []) -> String:
	var l := def.duplicate(true)
	l["id"] = Store.new_id()
	(doc()["own"] as Array).append(l)
	((_doc["on"] as Dictionary).get_or_add(active(), {}) as Dictionary)[l["id"]] = true
	_save()
	add_entries(str(l["id"]), entries)
	return str(l["id"])


static func update_list(id: String, patch: Dictionary) -> void:
	for l: Dictionary in doc()["own"]:
		if str(l["id"]) == id:
			l.merge(patch, true)
			_save()
			return


static func remove_list(id: String) -> void:
	_doc["own"] = (doc()["own"] as Array).filter(func(l: Dictionary) -> bool: return str(l["id"]) != id)
	(_doc["added"] as Dictionary).erase(id)
	(_doc["changes"] as Dictionary).erase(id)
	for s: String in _doc["on"]:
		(_doc["on"][s] as Dictionary).erase(id)
	_save()


## The entries of a list as they can be added to another one.
static func copy_entries(id: String) -> Array:
	var l := get_list(id)
	return rows(id).map(func(r: Dictionary) -> Dictionary:
		var e := {"text": _pair_of(l, r["raw"]), "group": r["group"], "f": r["f"]}
		if not (r["if"] as Dictionary).is_empty():
			e["if"] = (r["if"] as Dictionary).duplicate(true)
		if int(r["cp"]) > 0:
			e["cp"] = r["cp"]
		return e)


static func _pair_of(l: Dictionary, raw: Variant) -> Variant:
	if raw is Dictionary:
		return [str(raw["en"]), _both(str(raw["de_m"]), str(raw["de_f"]))]
	if str(l["shape"]) == "culture":
		return GenNames.culture(str(raw)).get("label", raw)
	if str(l["shape"]) in ["mf", "noun"]:
		return [str(raw[0]), _both(str(raw[1]), str(raw[2]))]
	return [str(raw[0]), str(raw[1])]


## An own list with the same entries. A supplied list is copied to be used instead of it.
static func duplicate_list(id: String) -> String:
	var l := get_list(id)
	if l.is_empty() or bool(l["fixed"]):
		return ""
	var def := {"name": I18n.t("%s (copy)") % str(l["name"]), "mode": "replace", "target": l["id"]} if l["from"] == "base" else \
		{"name": I18n.t("%s (copy)") % str(l["name"]), "mode": l["mode"], "target": l["target"], "row": (l["row"] as Dictionary).duplicate(true), "species": l["species"], "learn": l["learn"]}
	return create_list(def, copy_entries(id))

# ================================================================ selections

## [{id, name, from ("std" | "own" | "pack")}], the standard one first.
static func sets() -> Array:
	var out: Array = [{"id": STANDARD, "name": I18n.t("Standard##selection"), "from": "std"}]
	for s: Dictionary in doc()["sets"]:
		out.append({"id": str(s["id"]), "name": str(s.get("name", "")), "from": "own"})
	for s: Dictionary in GenPacks.sets():
		out.append({"id": str(s["id"]), "name": GenEngine.loc(s["name"]), "from": "pack"})
	return out


static func set_name_of(id: String) -> String:
	for s: Dictionary in sets():
		if s["id"] == id:
			return str(s["name"])
	return ""


static func _has_set(id: String) -> bool:
	return id == STANDARD or (doc()["sets"] as Array).any(func(s: Dictionary) -> bool: return str(s["id"]) == id) or GenPacks.sets().any(func(s: Dictionary) -> bool: return str(s["id"]) == id)


## The selection a world starts with.
static func preset(wid: String = WorldPrefs.world_in_use()) -> String:
	if wid.is_empty():
		return STANDARD
	var id := str(WorldPrefs.sec(wid, "generators")["set"])
	return id if not id.is_empty() and _has_set(id) else STANDARD


static func set_preset(wid: String, id: String) -> void:
	WorldPrefs.put(wid, "generators", {"set": "" if id == STANDARD else id})
	_rev += 1
	hub().changed.emit()


## The selection in use: what was chosen last in this world, else its preset one.
static func active() -> String:
	var wid := WorldPrefs.world_in_use()
	var now: Variant = App.get_setting(SETTING, {})
	var id := str((now as Dictionary).get(wid, "")) if now is Dictionary else ""
	return id if not id.is_empty() and _has_set(id) else preset(wid)


static func choose(id: String) -> void:
	var wid := WorldPrefs.world_in_use()
	var now: Variant = App.get_setting(SETTING, {})
	var d: Dictionary = (now as Dictionary).duplicate() if now is Dictionary else {}
	if id == preset(wid):
		d.erase(wid)
	else:
		d[wid] = id
	App.set_setting(SETTING, d)
	hub().changed.emit()


static func is_on(list_id: String, set_id: String = active()) -> bool:
	var culture := str(_base_def(list_id).get("culture", ""))
	if not culture.is_empty() and (not _switch_of(CULTURES, set_id) or bool((doc()["changes"].get(CULTURES, {}).get(culture, {}) as Dictionary).get("off", false))):
		return false
	return _switch_of(list_id, set_id)


static func _switch_of(list_id: String, set_id: String) -> bool:
	var v: Variant = (doc()["on"].get(set_id, {}) as Dictionary).get(list_id)
	if v is bool:
		return v
	for s: Dictionary in GenPacks.sets():
		if str(s["id"]) == set_id:
			if (s.get("off", []) as Array).has(list_id):
				return false
			if (s.get("lists", []) as Array).has(list_id):
				return true
	return not _base_def(list_id).is_empty()


static func switch(list_id: String, on: bool, set_id: String = active()) -> void:
	var by: Dictionary = (doc()["on"] as Dictionary).get_or_add(set_id, {})
	var culture := str(_base_def(list_id).get("culture", ""))
	if on and not culture.is_empty():
		var was: Dictionary = _doc["changes"].get(CULTURES, {})       # switched off before the names had lists of their own
		if was.has(culture) and (was[culture] as Dictionary).erase("off") and (was[culture] as Dictionary).is_empty():
			was.erase(culture)
		if not _switch_of(CULTURES, set_id):       # none was on: only this one now
			for b: Dictionary in supplied().values():
				if b.has("culture"):
					by[b["id"]] = false
			by[CULTURES] = true
	by[list_id] = on
	_save()


static func switch_all(ids: Array, on: bool, set_id: String = active()) -> void:
	for id: String in ids:
		((doc()["on"] as Dictionary).get_or_add(set_id, {}) as Dictionary)[id] = on
	_save()


## A new selection that starts like the one in use. -> its id
static func create_set(name: String, like: String = active()) -> String:
	var id := Store.new_id()
	var on := {}
	for l: Dictionary in all():
		on[l["id"]] = _switch_of(str(l["id"]), like)
	(doc()["sets"] as Array).append({"id": id, "name": name})
	_doc["on"][id] = on
	_save()
	return id


static func rename_set(id: String, name: String) -> void:
	for s: Dictionary in doc()["sets"]:
		if str(s["id"]) == id:
			s["name"] = name
			_save()


static func remove_set(id: String) -> void:
	_doc["sets"] = (doc()["sets"] as Array).filter(func(s: Dictionary) -> bool: return str(s["id"]) != id)
	(_doc["on"] as Dictionary).erase(id)
	_save()

# ================================================================ drawing

static func _cached(key: String) -> Variant:
	doc()
	if _pools_rev != _rev:
		_pools_rev = _rev
		_pools.clear()
		_stamps.clear()
	return _pools.get(key)


## {plain, base (raw entries as supplied; by group for grouped lists), rows [{raw, w, if, group, fill, more (not supplied)}]}
static func _pool(id: String, set_id: String) -> Dictionary:
	var key := set_id + "|" + id
	var got: Variant = _cached(key)
	if got is Dictionary:
		return got
	var l := get_list(id)
	var more: Array = []
	var base: bool = not l.is_empty() and (l["from"] != "base" or l["shape"] == "name" or is_on(id, set_id))         # names of a culture that is off: only when it is asked for
	if not l.is_empty() and l["from"] == "base":
		for o: Dictionary in all():
			if o["target"] == id and is_on(str(o["id"]), set_id):
				more.append(o["id"])
				if o["mode"] == "replace":
					base = false
	var plain: bool = base and more.is_empty() and not l.is_empty() and l["from"] == "base" and l["shape"] != "name" and not is_changed(id)
	var out := {"plain": plain, "base": _raw_data(_base_def(id)) if plain else [], "rows": []}
	if not plain:
		for part: String in ([id] if base else []) + more:
			for r: Dictionary in rows(part):
				if not r["off"]:
					out["rows"].append({"raw": r["raw"], "w": float(r["w"]) * float(FACTOR[clampi(int(r["f"]), RARE, OFTEN)]), "if": r["if"], "group": r["group"], "fill": r["fill"], "more": part != id or r["own"]})
	_pools[key] = out
	return out


## Does an entry fit what is known? Something that is not known never rules it out.
static func fits(cond: Dictionary, ctx: Dictionary) -> bool:
	for k: String in cond:
		var want: Variant = cond[k]
		if not (want is Array) or (want as Array).is_empty():
			continue
		var is_there: Array = ctx[k] if ctx.get(k) is Array else [ctx[k]] if ctx.has(k) and not str(ctx[k]).is_empty() else []
		if is_there.is_empty():
			continue
		if not is_there.any(func(v: Variant) -> bool: return (want as Array).has(v)):
			return false
	return true


## Does an entry of the lists in use have a condition of this kind ("place", …)? Then the generators ask for it.
static func asks_for(what: String) -> bool:
	var key := "asks|%s|%s" % [what, active()]
	var got: Variant = _cached(key)
	if not (got is bool):
		got = all().any(func(l: Dictionary) -> bool: return is_on(str(l["id"])) and (l["from"] != "base" or is_changed(str(l["id"]))) and rows(str(l["id"])).any(func(r: Dictionary) -> bool:
			return not bool(r["off"]) and not ((r["if"] as Dictionary).get(what, []) as Array).is_empty()))
		_pools[key] = got
	return got


static func _fitting(pool: Dictionary, ctx: Dictionary, group: Variant) -> Array:
	var want: Array = group if group is Array else ([] if str(group).is_empty() else [group])
	return (pool["rows"] as Array).filter(func(r: Dictionary) -> bool:
		return (want.is_empty() or want.has(r["group"])) and fits(r["if"], ctx))


static func _base_of(pool: Dictionary, l: Dictionary, group: Variant) -> Array:
	var d: Variant = pool["base"]
	if d is Dictionary and str(l["shape"]) != "culture":
		return (d as Dictionary).get(str(group), [])
	if d is Dictionary:
		return (d as Dictionary).keys()
	var want: Array = group if group is Array else ([] if str(group).is_empty() else [group])
	return d if want.is_empty() else (d as Array).filter(func(e: Array) -> bool: return want.has(str(e[3])))


## One entry in its raw form, null when nothing fits. group: only entries of this group (a String or an Array of them).
static func draw(id: String, r: RandomNumberGenerator, ctx: Dictionary = {}, group: Variant = "") -> Variant:
	var l := get_list(id)
	if l.is_empty():
		return null
	var pool := _pool(id, active())
	if pool["plain"]:
		var base := _base_of(pool, l, group)
		match str(l["shape"]):
			"species":
				return GenEngine.pick_weighted(base, r)
			"weight":
				return base[GenEngine.weighted_index(base.map(func(e: Array) -> float: return float(e[2])), r)] if not base.is_empty() else null
		return GenEngine.pick(base, r)
	var fit := _fitting(pool, ctx, group)
	if fit.is_empty():
		return null
	var row: Dictionary = fit[GenEngine.weighted_index(fit.map(func(e: Dictionary) -> float: return e["w"]), r)]
	return _filled(row, r)


## Is there anything to draw?
static func has(id: String, ctx: Dictionary = {}, group: Variant = "") -> bool:
	var pool := _pool(id, active())
	return not _base_of(pool, get_list(id), group).is_empty() if pool["plain"] else not _fitting(pool, ctx, group).is_empty()


## A name or a rumour that is whole already, out of the list `id`; null = it is to be put together of parts. What the GM or a
## package has added comes more often than what was supplied. must: there are no parts.
static func whole(id: String, r: RandomNumberGenerator, ctx: Dictionary = {}, must: bool = false) -> Variant:
	if not must:
		var more := (_pool(id, active())["rows"] as Array).filter(func(e: Dictionary) -> bool: return e["more"] and fits(e["if"], ctx))
		if not more.is_empty() and r.randf() < 0.4:
			return _filled(more[GenEngine.weighted_index(more.map(func(e: Dictionary) -> float: return e["w"]), r)], r)
		if r.randf() >= 0.25:
			return null
	return draw(id, r, ctx)


## The text of one entry in the current language ("" = nothing fits).
static func text(id: String, r: RandomNumberGenerator, ctx: Dictionary = {}, group: Variant = "") -> String:
	var raw: Variant = draw(id, r, ctx, group)
	return "" if raw == null else read(id, raw, r)


## Raw entry → text (words with two forms: one of them).
static func read(id: String, raw: Variant, r: RandomNumberGenerator = null) -> String:
	var l := get_list(id)
	if raw is Dictionary:
		return GenEngine._species_label(raw, "f" if r != null and r.randf() < 0.5 else "m")
	if str(l.get("shape", "")) == "culture":
		return GenEngine.loc(GenNames.culture(str(raw)).get("label", raw))
	if str(l.get("shape", "")) == "mf" and GenEngine.lang_of() == "de":
		return str(raw[2] if r != null and r.randf() < 0.5 else raw[1])
	if str(l.get("shape", "")) == "name":
		return _halves(GenEngine.loc(raw))[1 if r != null and r.randf() < 0.5 else 0]
	return GenEngine.loc(raw)


## All entries that fit, raw, in random order; the frequent ones tend to be in front.
static func many(id: String, r: RandomNumberGenerator, ctx: Dictionary = {}, group: Variant = "") -> Array:
	var l := get_list(id)
	if l.is_empty():
		return []
	var pool := _pool(id, active())
	if pool["plain"]:
		var out := _base_of(pool, l, group).duplicate()
		GenEngine._shuffle(out, r)
		return out
	var fit := _fitting(pool, ctx, group)
	var order: Array = []
	for i in fit.size():
		order.append([pow(maxf(r.randf(), 0.000001), 1.0 / maxf(0.01, float(fit[i]["w"]))), i])
	order.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return order.map(func(o: Array) -> Variant: return _filled(fit[int(o[1])], r))


## Dice and references of an entry the GM (or a package) wrote are rolled now.
static func _filled(row: Dictionary, r: RandomNumberGenerator) -> Variant:
	var raw: Variant = row["raw"]
	if not row["fill"] or not (raw is Array):
		return raw
	var out: Array = (raw as Array).duplicate()
	var last := ""
	var made := ""
	for i in mini(out.size(), 3):
		if out[i] is String and _has_more(out[i]):
			if out[i] != last:                 # the same words in both languages are rolled once
				last = out[i]
				made = fill(last, r)
			out[i] = made
	return out


static func _has_more(s: String) -> bool:
	return s.contains("[[") or _bare_rx().search(s) != null


static func _bare_rx() -> RegEx:
	if _bare == null:
		_bare = RegEx.create_from_string("(?<![\\w\\[:])\\d{1,3}[dDwW]\\d{1,4}(?:\\s?[+\\-x×*]\\s?\\d+)?(?![\\w\\]])")
	return _bare


## "2d6 sheep" and [[references]] in a text are rolled: dice, [[list:…]], [[table:…]], [[gen:…]] (GenTables).
static func fill(s: String, r: RandomNumberGenerator) -> String:
	if _depth >= MAX_DEPTH:
		return "…"
	if _depth == 0:
		_ctx = GenTables.new_context()
	_depth += 1
	var out := ""
	var at := 0
	while at < s.length():                     # dice outside of [[ ]]
		var a := s.find("[[", at)
		var b := s.find("]]", a) if a >= 0 else -1
		out += _roll_bare(s.substr(at, (a if a >= 0 and b >= 0 else s.length()) - at), r)
		if a < 0 or b < 0:
			break
		out += s.substr(a, b + 2 - a)
		at = b + 2
	if out.contains("[["):
		out = GenTables.expand(out, r, 0, {}, [], _ctx)
	_depth -= 1
	return out


static func _roll_bare(s: String, r: RandomNumberGenerator) -> String:
	var out := ""
	var at := 0
	for m in _bare_rx().search_all(s):
		out += s.substr(at, m.get_start() - at) + str(GenEngine.roll_dice(m.get_string(), r))
		at = m.get_end()
	return out + s.substr(at)


## `n` different entries as texts (fewer when the list is shorter); like direct() it also works for a list that is off.
static func direct_many(id: String, n: int, r: RandomNumberGenerator, ctx: Dictionary = {}, group: Variant = "") -> Array:
	var got := many(id, r, ctx, group)
	if got.is_empty():
		got = _fitting({"rows": rows(id).filter(func(e: Dictionary) -> bool: return not e["off"])}, ctx, group).map(func(e: Dictionary) -> Variant: return e["raw"])
		GenEngine._shuffle(got, r)
	return got.slice(0, n).map(func(raw: Variant) -> String: return read(id, raw, r))


## [[list:Ship names]]
static func ref(name: String, r: RandomNumberGenerator) -> String:
	var l := get_list(name.strip_edges())
	if l.is_empty():
		return "[%s?]" % name
	if _depth >= MAX_DEPTH:
		return "…"
	_depth += 1
	var out := direct(str(l["id"]), r)
	_depth -= 1
	return out


## Text of one entry of a list that is named directly: it is used even when the selection leaves it out.
static func direct(id: String, r: RandomNumberGenerator, ctx: Dictionary = {}, group: Variant = "") -> String:
	var raw: Variant = draw(id, r, ctx, group)
	if raw == null:
		var there := {"rows": rows(id).filter(func(e: Dictionary) -> bool: return not e["off"])}
		var fit := _fitting(there, ctx, group)
		if fit.is_empty():
			return ""
		raw = _filled(fit[GenEngine.weighted_index(fit.map(func(e: Dictionary) -> float: return float(FACTOR[clampi(int(e["f"]), RARE, OFTEN)])), r)], r)
	return read(id, raw, r)

# ================================================================ rows that lists add to a generator

## Own lists that give a generator another line: [{id, label, chance, gm}] in the selection in use.
static func rows_for(kind: String) -> Array:
	var out: Array = []
	var set_id := active()
	for l: Dictionary in all():
		if l["mode"] == "row" and (l["users"] as Array).has(kind) and is_on(str(l["id"]), set_id):
			var row: Dictionary = l["row"]
			var label := GenEngine.loc(row.get("label", ""))
			out.append({"id": l["id"], "label": label if not label.is_empty() else str(l["name"]), "chance": clampi(int(row.get("chance", 100)), 1, 100), "gm": bool(row.get("gm", false))})
	return out

# ================================================================ own name cultures

## Lists of names that are on: definitions (mode "culture").
static func cultures() -> Array:
	var got: Variant = _cached("cultures|" + active())
	if got is Array:
		return got
	var out := all().filter(func(l: Dictionary) -> bool: return l["mode"] == "culture" and is_on(str(l["id"])) and not rows(str(l["id"])).is_empty())
	_pools["cultures|" + active()] = out
	return out


## Names of one group of a list of names. "" (first names for everyone) also counts for women and men.
static func names_of(id: String, group: String, gender: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	for r: Dictionary in rows(id):
		if not r["off"] and (r["group"] == group or (r["group"] == "" and group in ["f", "m"])):
			out.append(form(str(r["text"]), gender))
	return out


## One name of a group out of a list of names, the frequent ones more often ("" = there is none).
static func name_of(id: String, group: String, r: RandomNumberGenerator, gender: String = "", lang: String = "") -> String:
	var raw: Variant = draw(id, r, {}, [group, ""] if group in ["f", "m"] else [group])
	return "" if raw == null else form(GenEngine.loc(raw, lang), gender)


## "Sokolov / Sokolova": the first form is that of a man, the second that of a woman.
static func form(text: String, gender: String) -> String:
	return _halves(text)[1 if gender == "f" else 0]

# ================================================================ sameness

## 0 as long as the generators draw as supplied, else a number that stands for the lists in use. A result made with other lists
## cannot be made again in another language (GenEngine.can_translate).
static func stamp() -> int:
	var set_id := active()
	_cached("")
	if _stamps.has(set_id):
		return _stamps[set_id]
	var ids: Array = []
	var plain := true
	for l: Dictionary in all():
		var on := is_on(str(l["id"]), set_id)
		if on:
			ids.append(l["id"])
		if on != (l["from"] == "base") or (on and is_changed(str(l["id"]))):
			plain = false
	_stamps[set_id] = 0 if plain else (hash(JSON.stringify([ids, _doc["changes"], _doc["added"], _doc["own"], _doc["learn"]])) & 0x7fffffff) | 1
	return _stamps[set_id]
