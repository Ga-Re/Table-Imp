class_name GenKit
extends RefCounted
## Own generators: rows that are drawn from lists, rolled, filled into a pattern, taken from another generator or fixed.
## `<workspace>/gen/own/<id>.json`: {id, name, icon, save (template of the wiki entry, "" = note), title (id of the row that
## names the result, "" = the first), rows: [{id, label, kind, chance (percent), gm, …}]}; packages bring more (GenPacks), read only.
##
## Kinds of a row:
##   pattern  {text}                  "The [[list:Adjectives]] {Name}": references as in roll tables, dice, {label of a row above}
##   list     {list, count, group}    entries of a list; count = number or dice, more than one = a list
##   dice     {dice, text}            "4d10+20", text "{n} tons"
##   gen      {gen, part, opts, alone}   another generator: a whole result or one line of it. gen = npc | name | place | tavern |
##                                    rumour | hook | treasure | shop | own:<id> | table:<id>. Lines of the same generator belong
##                                    together: the menu fits the quality of the tavern (alone = a roll of its own)
##   text     {text}                  as it is
##
## The result is an ordinary GenEngine result of the kind "own" (opts.generator): locks, re-rolling one line, saving and
## the history work as with the supplied generators.

const KINDS := [["pattern", "Pattern", "type"], ["list", "List##gen", "list"], ["dice", "Dice", "dices"], ["gen", "Generator", "wand-sparkles"], ["text", "Fixed text", "pencil"]]
## Generators a row can take something from: key, label, icon, lines.
const SOURCES := [
	["npc", "NPC", "user", [["name", "Name"], ["species", "Species"], ["occupation", "Occupation"], ["appearance", "Appearance##npc"], ["personality", "Personality"],
		["voice", "Voice & mannerism"], ["quirk", "Quirk"], ["motivation", "Motivation"], ["secret", "Secret"]]],
	["name", "Name of a person", "tag", []],
	["place", "Name of a place", "map-pin", []],
	["tavern", "Tavern", "flame", [["name", "Name"], ["quality", "Quality"], ["atmosphere", "Atmosphere"], ["feature", "Special feature"], ["owner", "Owner"],
		["menu", "Menu"], ["rooms", "Lodging"], ["patrons", "Notable patrons"], ["rumour", "Rumour"]]],
	["rumour", "Rumour", "message-square", [["rumour", "Rumour"], ["truth", "Truth"], ["source", "Heard from"]]],
	["hook", "Plot hook", "scroll", [["hook", "Plot hook"], ["giver", "Quest giver"], ["place", "Place##location"], ["reward", "Reward"]]],
	["treasure", "Treasure", "crown", [["coins", "Coins"], ["valuables", "Gems & art objects"], ["magic", "Magic items"], ["total", "Total value"]]],
	["shop", "Shop", "store", [["kind", "Shop"], ["owner", "Shopkeeper"], ["mood", "Prices"], ["stock", "Stock"], ["magic", "Magic items"]]],
]
## Lines that carry prices or values of the SRD: a result with one of them names the source.
const PRICED := ["menu", "rooms", "coins", "valuables", "magic", "total", "stock"]
## Supplied generators as a starting point: kind -> [icon, save, rows [label, list or "", line, for the GM]].
const TEMPLATES := {
	"npc": ["user", "npc", [["Name", "", "name", false], ["Species", "", "species", false], ["Occupation", "", "occupation", false], ["Appearance##npc", "", "appearance", false],
		["Personality", "npc.traits", "", false], ["Voice & mannerism", "npc.voices", "", false], ["Quirk", "npc.quirks", "", false],
		["Motivation", "npc.motivations", "", false], ["Secret", "npc.secrets", "", true]]],
	"tavern": ["flame", "location", [["Name", "", "name", false], ["Quality", "", "quality", false], ["Atmosphere", "", "atmosphere", false],
		["Special feature", "tavern.features", "", false], ["Owner", "", "owner", false], ["Menu", "", "menu", false], ["Lodging", "", "rooms", false],
		["Notable patrons", "", "patrons", false], ["Rumour", "", "rumour", false]]],
	"rumour": ["message-square", "clue", [["Rumour", "", "rumour", false], ["Truth", "rumours.truth", "", true], ["Heard from", "rumours.sources", "", false]]],
	"hook": ["scroll", "quest", [["Plot hook", "", "hook", false], ["Quest giver", "", "giver", false], ["Place##location", "", "place", false], ["Reward", "", "reward", false]]],
	"treasure": ["crown", "item", [["Coins", "", "coins", false], ["Gems & art objects", "", "valuables", false], ["Magic items", "", "magic", false], ["Total value", "", "total", false]]],
	"shop": ["store", "shop", [["Shop", "", "kind", false], ["Shopkeeper", "", "owner", false], ["Prices", "", "mood", false], ["Stock", "", "stock", false], ["Magic items", "", "magic", false]]],
}


class Hub extends RefCounted:
	signal changed


static var _hub: Hub
static var _defs: Array = []
static var _from := ""
static var _depth := 0


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub

# ================================================================ files

static func dir() -> String:
	return App.ws("gen", "own")


static func _path(id: String) -> String:
	return dir().path_join(id + ".json")


## Own generators, then those of packages: definitions with "from" ("own" | "pack") and "pack" (its name).
static func all() -> Array:
	return _own() + GenPacks.generators()


static func _own() -> Array:
	if _from != dir():
		_from = dir()
		_defs = []
		for f in DirAccess.get_files_at(_from) if DirAccess.dir_exists_absolute(_from) else PackedStringArray():
			if f.ends_with(".json"):
				var d: Variant = Store.read_json(_from.path_join(f), {})
				if d is Dictionary and not (d as Dictionary).is_empty():
					_defs.append(clean(d, f.get_basename()))
		_sort()
	return _defs


static func _sort() -> void:
	_defs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return GenEngine.loc(a["name"]).naturalnocasecmp_to(GenEngine.loc(b["name"])) < 0)


## A definition with everything in place.
static func clean(d: Dictionary, id: String = "") -> Dictionary:
	var out := {"id": str(d.get("id", id)), "name": d.get("name", ""), "icon": str(d.get("icon", "wand-sparkles")), "save": str(d.get("save", "")),
		"title": str(d.get("title", "")), "rows": [], "from": "own", "pack": ""}
	if not UI.has_icon(out["icon"]):
		out["icon"] = "wand-sparkles"
	for r: Variant in d.get("rows", []) if d.get("rows") is Array else []:
		if r is Dictionary:
			(out["rows"] as Array).append(clean_row(r))
	return out


static func clean_row(r: Dictionary) -> Dictionary:
	var kind := str(r.get("kind", "text"))
	if not KINDS.any(func(k: Array) -> bool: return k[0] == kind):
		kind = "text"
	var id := str(r.get("id", ""))
	return {"id": id if not id.is_empty() else "r" + Store.new_id().replace("-", "").right(8), "label": r.get("label", ""), "kind": kind, "chance": clampi(int(r.get("chance", 100)), 1, 100), "gm": bool(r.get("gm", false)),
		"text": r.get("text", ""), "list": str(r.get("list", "")), "count": str(r.get("count", "1")), "group": str(r.get("group", "")), "dice": str(r.get("dice", "")),
		"gen": str(r.get("gen", "")), "part": str(r.get("part", "")), "alone": bool(r.get("alone", false)), "opts": (r["opts"] as Dictionary).duplicate(true) if r.get("opts") is Dictionary else {}}


static func get_def(id: String) -> Dictionary:
	for d: Dictionary in all():
		if d["id"] == id:
			return d
	return {}


## By id or name, whatever the case.
static func find(name_or_id: String) -> Dictionary:
	var d := get_def(name_or_id)
	if not d.is_empty():
		return d
	var low := name_or_id.strip_edges().to_lower()
	for e: Dictionary in all():
		if GenEngine.loc(e["name"]).to_lower() == low:
			return e
	return {}


static func name_of(id: String) -> String:
	return GenEngine.loc(get_def(id).get("name", ""))


static func icon_of(id: String) -> String:
	return str(get_def(id).get("icon", ""))


## Without what is at its usual value: small files, easy to read and to share.
static func to_file(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in ["id", "name", "icon", "save", "title"]:
		if not (d.get(k) is String and str(d[k]).is_empty()):
			out[k] = d.get(k)
	var usual := clean_row({"id": "x"})
	out["rows"] = (d["rows"] as Array).map(func(r: Dictionary) -> Dictionary:
		var o := {}
		for k: String in r:
			if k in ["id", "kind"] or r[k] != usual.get(k):
				o[k] = r[k]
		return o)
	return out


static func save(def: Dictionary) -> void:
	_own()
	var d := clean(def)
	for i in _defs.size():
		if _defs[i]["id"] == d["id"]:
			_defs.remove_at(i)
			break
	_defs.append(d)
	_sort()
	if App.configured:
		Store.ensure_dir(dir())
		Store.write_json(_path(str(d["id"])), to_file(d))
	hub().changed.emit()


static func create(name: String, icon := "wand-sparkles", rows: Array = [], save_as := "") -> Dictionary:
	var d := clean({"id": Store.new_id(), "name": name, "icon": icon, "save": save_as, "rows": rows})
	save(d)
	return get_def(str(d["id"]))


static func remove(id: String) -> void:
	_own()
	_defs = _defs.filter(func(d: Dictionary) -> bool: return d["id"] != id)
	if FileAccess.file_exists(_path(id)):
		Store.trash(_path(id))
	hub().changed.emit()


## An own copy, also of a generator of a package.
static func duplicate_def(id: String) -> Dictionary:
	var d := get_def(id)
	if d.is_empty():
		return {}
	var c := d.duplicate(true)
	c["id"] = Store.new_id()
	c["name"] = I18n.t("%s (copy)") % GenEngine.loc(d["name"])
	save(c)
	return get_def(str(c["id"]))


## A supplied generator as rows of its own, to change.
static func from_supplied(kind: String, opts: Dictionary = {}) -> Dictionary:
	if not TEMPLATES.has(kind):
		return {}
	var t: Array = TEMPLATES[kind]
	var rows: Array = []
	for r: Array in t[2]:
		var row := {"label": I18n.t(str(r[0])), "gm": r[3]}
		if not str(r[1]).is_empty():
			row.merge({"kind": "list", "list": r[1]})
		else:
			row.merge({"kind": "gen", "gen": kind, "part": r[2], "opts": opts.duplicate(true)})
		rows.append(row)
	return create(I18n.t("My %s") % I18n.t(str(GenEngine.KIND_LABELS[kind])), str(t[0]), rows, str(t[1]))


## Tests, a package was installed or removed.
static func forget() -> void:
	_from = ""
	hub().changed.emit()

# ================================================================ rolling

static func generate(opts: Dictionary, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	var def: Dictionary = opts["def"] if opts.get("def") is Dictionary else get_def(str(opts.get("generator", "")))
	if def.is_empty() or _depth >= GenLists.MAX_DEPTH:
		return {}
	if seed_v < 0:
		seed_v = GenEngine.new_seed()
	_depth += 1
	var o := opts.duplicate()
	o.erase("def")                               # the editor tries a generator that is not saved yet
	var st := GenEngine._begin("own", o, seed_v, keep)
	var known := GenEngine._known(opts)
	var said := {}                               # label (lower case) -> text of the rows above
	var sources := {}                            # generator with its settings -> its result
	var order: Array = []
	for row: Dictionary in def["rows"]:
		var key := str(row["id"])
		var label := GenEngine.loc(row["label"])
		if not GenEngine._comes(st, key, int(row["chance"])):
			continue
		var f := GenEngine._step(st, key, label, func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary: return _row(row, r, st, said, known, sources))
		if str(f["text"]).is_empty() and (f.get("items", []) as Array).is_empty():
			(st["fields"] as Array).erase(f)
			continue
		if row["gm"]:
			f["gm"] = true
		else:
			f.erase("gm")
		order.append(key)
		said[label.to_lower()] = str(f["text"]) if (f.get("items", []) as Array).is_empty() else ", ".join(PackedStringArray(f["items"]))
	_depth -= 1
	var out := GenEngine._finish(st, order, _title(def, st))
	out["generator"] = GenEngine.loc(def["name"])
	out["icon"] = def["icon"]
	out["save"] = def["save"]
	out["deps"] = _deps_of(def)
	var credits := PackedStringArray()
	for row: Dictionary in def["rows"]:
		var src: Dictionary = sources.get(_source_key(row), {})
		if row["kind"] == "gen" and (PRICED.has(row["part"]) or (str(row["part"]).is_empty() and str(row["gen"]) in ["treasure", "shop"])):
			for line in str(src.get("attribution", "")).split("\n", false):
				if not credits.has(line):
					credits.append(line)
	out["attribution"] = "\n".join(credits)
	return out


static func _title(def: Dictionary, st: Dictionary) -> String:
	var ctx: Dictionary = st["ctx"]
	var t := ""
	if ctx.has(str(def["title"])):
		t = str(ctx[str(def["title"])]["text"])
	elif not (st["fields"] as Array).is_empty():
		t = str(st["fields"][0]["text"])
	t = t.replace("\n", " ").strip_edges()
	if t.length() > 80:
		t = t.left(78).strip_edges() + " …"
	return t if not t.is_empty() else GenEngine.loc(def["name"])


static func _row(row: Dictionary, r: RandomNumberGenerator, st: Dictionary, said: Dictionary, known: Dictionary, sources: Dictionary) -> Dictionary:
	match str(row["kind"]):
		"pattern":
			return {"text": GenEngine.cap_first(GenLists.fill(_with_rows(GenEngine.loc(row["text"]), said), r))}
		"list":
			var n := maxi(0, GenEngine.roll_dice(str(row["count"]), r)) if str(row["count"]).strip_edges() != "1" else 1
			if n == 1:
				return {"text": GenEngine.cap_first(GenLists.direct(str(row["list"]), r, known, str(row["group"])))}
			return {"items": GenLists.direct_many(str(row["list"]), n, r, known, str(row["group"])).map(func(t: String) -> String: return GenEngine.cap_first(t))}
		"dice":
			var n := GenEngine.num(GenEngine.roll_dice(str(row["dice"]), r))
			var t := _with_rows(GenEngine.loc(row["text"]), said)
			return {"text": n if t.strip_edges().is_empty() else t.replace("{n}", n) if t.contains("{n}") else "%s %s" % [n, t]}
		"gen":
			return _from_gen(row, r, st, sources)
	return {"text": GenEngine.loc(row["text"])}


## {Name} → what the row "Name" says.
static func _with_rows(t: String, said: Dictionary) -> String:
	if not t.contains("{"):
		return t
	for label: String in said:
		var at := t.to_lower().find("{" + label + "}")
		while at >= 0:
			t = t.left(at) + str(said[label]) + t.substr(at + label.length() + 2)
			at = t.to_lower().find("{" + label + "}", at + str(said[label]).length())
	return t


## Rows with the same key belong together: they show lines of the same person, the same tavern. A whole result stands alone.
static func _source_key(row: Dictionary) -> String:
	return str(row["gen"]) + "|" + JSON.stringify(row["opts"], "", true) + ("|" + str(row["id"]) if str(row["part"]).is_empty() or bool(row["alone"]) else "")


static func _from_gen(row: Dictionary, r: RandomNumberGenerator, st: Dictionary, sources: Dictionary) -> Dictionary:
	var gen := str(row["gen"])
	var o: Dictionary = row["opts"]
	var part := str(row["part"])
	match gen.get_slice(":", 0):
		"name":
			var c := str(o.get("culture", ""))
			return {"text": GenNames.full(c if not c.is_empty() else GenNames.any_key(r), str(o.get("gender", "")), r, "", bool(o.get("surname", true)))}
		"place":
			return {"text": GenNames.place(r)}
		"table":
			var t := GenTables.find(gen.substr(6))
			return {"text": str(GenTables.roll(t, {"seed": r.randi() & 0x7fffffff}).get("text", "")) if not t.is_empty() else ""}
	var key := _source_key(row)
	if not sources.has(key):
		# lines that stay keep the others of their generator as they are: a new menu still fits the quality
		var kept := {}
		for f: Variant in (st["keep"] as Dictionary).values():
			if f is Dictionary and f.get("data") is Dictionary and str(f["data"].get("from", "")) == key and f["data"].get("src") is Dictionary:
				kept[str(f["data"]["src"]["key"])] = f["data"]["src"]
		var env := {"env": st["opts"]["env"]} if (st["opts"] as Dictionary).has("env") else {}
		var seed_v := r.randi() & 0x7fffffff if part.is_empty() or bool(row["alone"]) else int(st["seed"])
		sources[key] = generate({"generator": gen.substr(4)}.merged(env), seed_v, kept) if gen.begins_with("own:") else GenEngine.generate(gen, o.merged(env), seed_v, kept)
	var res: Dictionary = sources[key]
	if res.is_empty():
		return {}
	if not part.is_empty():
		var src := GenEngine.get_field(res, part).duplicate(true)
		if src.is_empty():
			return {}
		src["locked"] = false
		return {"text": src.get("text", ""), "items": (src.get("items", []) as Array).duplicate(), "data": {"from": key, "src": src}}
	return short(res)


## A whole result in one line of another one.
static func short(res: Dictionary) -> Dictionary:
	match str(res.get("kind", "")):
		"npc":
			var who: Dictionary = GenEngine.get_field(res, "species").get("data", {})
			return {"text": GenEngine._said_of("%s (%s)" % [res["title"], who.get("species_label", "")], GenEngine.field_text(res, "occupation"))}
		"tavern":
			return {"text": "%s (%s)" % [res["title"], GenEngine.field_text(res, "quality")]}
		"rumour", "hook":
			return {"text": GenEngine.field_text(res, str(res["kind"]))}
		"treasure":
			var items: Array = []
			for k: String in ["coins", "valuables", "magic"]:
				var f := GenEngine.get_field(res, k)
				items.append_array(f.get("items", []) if not (f.get("items", []) as Array).is_empty() else [f["text"]] if k == "coins" and not f.is_empty() else [])
			return {"items": items}
		"shop":
			return {"text": str(res["title"]), "items": GenEngine.get_field(res, "stock").get("items", [])}
	return {"text": str(res.get("title", ""))}


## What has to be rolled again with a row: rows that name it in {…}, and lines of the same generator that depend on it.
static func _deps_of(def: Dictionary) -> Dictionary:
	var out := {}
	var rows: Array = def["rows"]
	for a: Dictionary in rows:
		var hit: Array = []
		var mark := "{" + GenEngine.loc(a["label"]).to_lower() + "}"
		var below := false
		for b: Dictionary in rows:
			if b == a:
				below = true
				continue
			if below and str(b["kind"]) in ["pattern", "dice"] and GenEngine.loc(b["text"]).to_lower().contains(mark):
				hit.append(b["id"])
			elif a["kind"] == "gen" and b["kind"] == "gen" and _source_key(a) == _source_key(b) and not str(b["part"]).is_empty() \
					and ((GenEngine.DEPS.get(a["gen"], {}) as Dictionary).get(a["part"], []) as Array).has(b["part"]):
				hit.append(b["id"])
		if not hit.is_empty():
			out[a["id"]] = hit
	return out


## [[gen:Ship]] = what a result of it is called, [[gen:Ship:Captain]] = one line of it.
static func ref(spec: String, r: RandomNumberGenerator) -> String:
	var def := find(spec)
	var part := ""
	if def.is_empty() and spec.contains(":"):
		def = find(spec.get_slice(":", 0))
		part = spec.substr(spec.find(":") + 1).strip_edges().to_lower()
	if def.is_empty():
		return "[gen:%s?]" % spec
	var res := generate({"generator": def["id"]}, r.randi() & 0x7fffffff)
	if res.is_empty():
		return "…"
	for f: Dictionary in res["fields"]:
		if str(f["label"]).to_lower() == part:
			return GenEngine.field_text(res, str(f["key"])).replace("\n", ", ")
	return str(res["title"])

# ================================================================ for the editor

## Ids of the lists a generator names in its rows.
static func lists_of(id: String) -> Array:
	var out: Array = []
	for row: Dictionary in get_def(id).get("rows", []):
		if row["kind"] == "list":
			out.append(row["list"])
		elif row["kind"] == "pattern":
			for m in GenTables._rx(GenTables.REF_RE).search_all(GenEngine.loc(row["text"])):
				if m.get_string(1).to_lower().begins_with("list:"):
					out.append(str(GenLists.get_list(m.get_string(1).substr(5)).get("id", "")))
	return out


## What a row takes its text from, in words: "Ship names + adjectives", "NPC: Name", "4d10+20 tons".
static func row_text(row: Dictionary) -> String:
	match str(row["kind"]):
		"list":
			var l := GenLists.get_list(str(row["list"]))
			var n := str(l["name"]) if not l.is_empty() else I18n.t("List is missing")
			return n if str(row["count"]).strip_edges() == "1" else "%s × %s" % [row["count"], n]
		"dice":
			var t := GenEngine.loc(row["text"])
			return str(row["dice"]) if t.is_empty() else t.replace("{n}", str(row["dice"])) if t.contains("{n}") else "%s %s" % [row["dice"], t]
		"gen":
			return gen_text(str(row["gen"]), str(row["part"]))
	return GenEngine.loc(row["text"])


static func gen_text(gen: String, part: String) -> String:
	if gen.begins_with("own:"):
		var d := get_def(gen.substr(4))
		if d.is_empty():
			return I18n.t("Generator is missing")
		for r: Dictionary in d["rows"]:
			if r["id"] == part:
				return "%s: %s" % [GenEngine.loc(d["name"]), GenEngine.loc(r["label"])]
		return GenEngine.loc(d["name"])
	if gen.begins_with("table:"):
		var t := GenTables.find(gen.substr(6))
		return I18n.t("Roll table: %s") % str(t["name"]) if not t.is_empty() else I18n.t("Table is missing")
	for s: Array in SOURCES:
		if s[0] == gen:
			for p: Array in s[3]:
				if p[0] == part:
					return "%s: %s" % [I18n.t(str(s[1])), I18n.t(str(p[1]))]
			return I18n.t(str(s[1]))
	return I18n.t("Generator is missing")
