class_name GenEngine
extends RefCounted
## Random generators for the GM (F5): names, quick NPCs, taverns, rumours, plot hooks, treasure, shops.
## Static, headless-safe and deterministic: the same (kind, opts, seed, kept fields) always gives the same
## result. Tables live in res://assets/data/generators/*.json (own content; SRD 5.2.1 prices / magic item names, CC-BY-4.0,
## attributed in every result that uses them). Text pairs are [English, German]; a result is written in the
## language that is active when it is generated (like other generated workspace content).
##
## RESULT (plain Dictionary, JSON-safe):
##   {kind, seed, opts, lang, title, attribution (String, "" = none),
##    fields: [{key, label (English source — translate with I18n.t at display), text, items: Array[String]
##              (optional list), data: Dictionary, locked: bool, derived: bool (computed, cannot be locked)}]}
##
## Typical use:
##   var r := GenEngine.generate("npc", {"species": "dwarf"})     # random seed
##   r = GenEngine.set_locked(r, "name", true)
##   r = GenEngine.reroll(r)               # everything except locked fields
##   r = GenEngine.reroll(r, "secret")     # only this field
##   GenEngine.to_markdown(r) / GenEngine.save_note(r, campaign_id) / GenEngine.add_to_scene(r, scene)

const KINDS := ["npc", "tavern", "rumour", "hook", "treasure", "shop", "table", "names", "own"]
## English source labels (translate at display).
const KIND_LABELS := {
	"npc": "NPC", "tavern": "Tavern", "rumour": "Rumour", "hook": "Plot hook", "treasure": "Treasure",
	"shop": "Shop", "table": "Roll table", "names": "Names", "encounter": "Encounter",
}
const TIERS := ["t1", "t2", "t3", "t4"]
const RARITIES := ["common", "uncommon", "rare", "very rare", "legendary"]
## English source labels of rarities (the compendium catalog translates "<Label>##rarity").
const RARITY_LABELS := {"common": "Common##rarity", "uncommon": "Uncommon##rarity", "rare": "Rare##rarity", "very rare": "Very rare##rarity", "legendary": "Legendary##rarity"}
## SRD 5.2.1 attribution; %s = what is used ("Prices", …). German text kept here (generated content keeps
## the language of its creation time, like other workspace content).
const SRD_ATTRIBUTION_EN := "%s: System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of the Coast LLC, https://www.dndbeyond.com/srd, licensed under CC-BY-4.0 (https://creativecommons.org/licenses/by/4.0/legalcode)."
const SRD_ATTRIBUTION_DE := "%s: Systemreferenzdokument 5.2.1 („SRD 5.2.1“) von Wizards of the Coast LLC, https://www.dndbeyond.com/srd, lizenziert gemäß CC-BY-4.0 (https://creativecommons.org/licenses/by/4.0/legalcode.de)."  # i18n-ok
## what → [English, German]
const SRD_USES := {
	"prices": ["Prices", "Preise"],  # i18n-ok
	"values": ["Prices and magic item values", "Preise und Werte magischer Gegenstände"],  # i18n-ok
	"all": ["Prices, magic item names and values", "Preise, Namen und Werte magischer Gegenstände"],  # i18n-ok
	"coins": ["Coin values", "Münzwerte"],  # i18n-ok
}
## Compendium systems whose magic items use the 5e rarities, so the SRD 5.2.1 value table applies.
## "auto" draws magic items only from enabled compendium sources of these systems (never PF2E etc.).
const MAGIC_SYSTEMS := ["dnd5e-2024", "dnd5e-2014", "black-flag", "a5e"]
## Field dependencies per kind: field → fields that are computed from it. Re-rolling a field re-rolls its
## unlocked dependants too; a field whose dependant is locked cannot be re-rolled alone (can_reroll), and a
## full re-roll keeps the fields a locked field depends on — so a result never contradicts itself.
const DEPS := {
	"npc": {"species": ["name", "occupation"]},
	"tavern": {"quality": ["menu", "rooms"]},
	"shop": {"kind": ["stock", "magic"], "mood": ["stock", "magic"]},
	"hook": {"giver": ["hook"], "place": ["hook"], "reward": ["hook"]},
}

const MADE := 2                          # goes up when the same seed gives something else although the lists are the same

static var _data: Dictionary = {}
static var _mark := 0

# ================================================================ data & helpers

## Parsed res://assets/data/generators/<name>.json (cached; {} if missing).
static func data(name: String) -> Dictionary:
	if _data.has(name):
		return _data[name]
	_data[name] = AppAssets.data(AppAssets.at("data/generators/%s.json" % name))
	return _data[name]


## "de" or "en": `lang` if given, else the active UI language.
static func lang_of(lang: String = "") -> String:
	var l := lang if not lang.is_empty() else I18n.language
	return "de" if l == "de" else "en"


## Text of a table entry: [English, German] pair → by language; Dictionary {en, de}; anything else → str().
static func loc(v: Variant, lang: String = "") -> String:
	if v is Array:
		var a: Array = v
		if a.is_empty():
			return ""
		if lang_of(lang) == "de" and a.size() > 1 and a[1] is String:
			return str(a[1])
		return str(a[0])
	if v is Dictionary:
		return str((v as Dictionary).get(lang_of(lang), (v as Dictionary).get("en", "")))
	return "" if v == null else str(v)


## Deterministic RNG for (seed, salt).
static func rng(seed_v: int, salt: String = "") -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash("%d|%s" % [seed_v, salt])
	return r


static func new_seed() -> int:
	return int(randi() & 0x7fffffff)


static func pick(arr: Variant, r: RandomNumberGenerator) -> Variant:
	if not (arr is Array) or (arr as Array).is_empty():
		return null
	return arr[r.randi_range(0, (arr as Array).size() - 1)]


## Index chosen by numeric weights (≤ 0 never chosen; all ≤ 0 → 0).
static func weighted_index(weights: Array, r: RandomNumberGenerator) -> int:
	var total := 0.0
	for w: Variant in weights:
		total += maxf(0.0, float(w))
	if total <= 0.0:
		return 0
	var x := r.randf() * total
	for i in weights.size():
		x -= maxf(0.0, float(weights[i]))
		if x < 0.0:
			return i
	return weights.size() - 1


## Element of an Array of Dictionaries weighted by d[key] (default 1).
static func pick_weighted(arr: Array, r: RandomNumberGenerator, key: String = "w") -> Variant:
	if arr.is_empty():
		return null
	var ws: Array = []
	for e: Variant in arr:
		ws.append(float((e as Dictionary).get(key, 1.0)) if e is Dictionary else 1.0)
	return arr[weighted_index(ws, r)]


static func cap_first(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if not s.is_empty() else s


## 12345 → "12,345" (en) / "12.345" (de).
static func num(n: int, lang: String = "") -> String:
	var neg := n < 0
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = ("." if lang_of(lang) == "de" else ",") + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if neg else "") + s + out


## Price in copper → "2 gp 5 sp" (translated coin abbreviations: "2 GM 5 SM").
static func price(cp: int) -> String:
	var own := CampaignMoney.generator_coins()      # the campaign's own currency
	if not own.is_empty():
		return CampaignMoney.text(own, cp)
	if cp <= 0:
		return "0 " + I18n.t("cp")
	var gp := cp / 100
	var sp := (cp % 100) / 10
	var c := cp % 10
	var parts: Array[String] = []
	if gp > 0:
		parts.append("%s %s" % [num(gp), I18n.t("gp")])
	if sp > 0:
		parts.append("%d %s" % [sp, I18n.t("sp")])
	if c > 0:
		parts.append("%d %s" % [c, I18n.t("cp")])
	return " ".join(parts)


## A value in whole gold pieces, in the campaign's currency.
static func gold(gp: int) -> String:
	var own := CampaignMoney.generator_coins()
	return "%s %s" % [num(gp), I18n.t("gp")] if own.is_empty() else CampaignMoney.text(own, float(gp) * 100.0)


## Round a copper price to a "shop" value (no 7 sp 3 cp for a sword).
static func round_price(cp: float) -> int:
	if cp < 10.0:
		return maxi(1, roundi(cp))
	if cp < 100.0:
		return roundi(cp / 5.0) * 5
	if cp < 1000.0:
		return roundi(cp / 10.0) * 10
	return roundi(cp / 100.0) * 100


## SRD 5.2.1 attribution line. what: "prices" | "values" | "all" (prices, magic item names and values).
static func srd_attribution(lang: String = "", what: String = "all") -> String:
	var u: Array = SRD_USES.get(what, SRD_USES["all"])
	var de := lang_of(lang) == "de"
	return (SRD_ATTRIBUTION_DE if de else SRD_ATTRIBUTION_EN) % str(u[1] if de else u[0])


## Attribution of a result that used magic item rows (magic_items() records): SRD 5.2.1 for prices and values
## (+ names when bundled SRD items are used) and one line per compendium source whose items were used, from
## that source's own licence / attribution.
static func magic_attribution(rows: Array) -> String:
	var srd_names := false
	var srcs: Array[String] = []
	for row: Variant in rows:
		if not (row is Dictionary):
			continue
		if str((row as Dictionary).get("source", "")) == "compendium":
			var sid := str((row as Dictionary).get("source_id", ""))
			if not sid.is_empty() and not srcs.has(sid):
				srcs.append(sid)
		else:
			srd_names = true
	var lines: Array[String] = [srd_attribution("", "all" if srd_names or srcs.is_empty() else "values")]
	var comp := _autoload("Compendium")
	for sid in srcs:
		var info: Dictionary = comp.call("get_source", sid) if comp != null and comp.has_method("get_source") else {}
		var nm := str(info.get("name", sid))
		var lic := str(info.get("license", ""))
		var attr := str(info.get("attribution", "")).replace("\n", " ").strip_edges()
		var txt := attr if not attr.is_empty() else (I18n.t("%s, licence: %s") % [nm, lic] if not lic.is_empty() else nm)
		lines.append(I18n.t("Magic item names from %s: %s") % [nm, txt])
	return "\n".join(lines)

# ================================================================ dice

## "2d6+3", "d8", "1d4-1", "3d6x10" / "3d6*10" / "3d6×10", "d%", "2W6" (German), "5". mul applies after mod.
## -> {ok, n, sides, mod, mul}  — the simple form, rolled by this engine (stable seeded results).
## gengap (wave 8): everything richer that the dice module understands — keep/drop ("4d6kh3"), exploding
## ("1d6!"), rerolls, min/max, several dice groups ("1d8+2d6"), parentheses and * / ("(2d6+3)*2", "8d6/2") —
## is delegated to DiceEngine: -> {ok, dice_engine: true, formula}. Only plain formulas are accepted there
## (no trailing label text, no adv/dis, no "vs DC"), so a table reference like "[[2d6 goblins]]" or "[[adv]]"
## stays a table name.
static func parse_dice(expr: String) -> Dictionary:
	var e := expr.strip_edges().to_lower().replace(" ", "").replace("w", "d").replace("×", "x").replace("*", "x")
	e = e.replace("d%", "d100")
	var re := RegEx.create_from_string("^(\\d*)d(\\d+)([+-]\\d+)?(?:x(\\d+))?$")
	var m := re.search(e)
	if m != null:
		var n := int(m.get_string(1)) if not m.get_string(1).is_empty() else 1
		var sides := int(m.get_string(2))
		if n < 1 or n > 1000 or sides < 1 or sides > 10000:
			return {"ok": false}
		return {"ok": true, "n": n, "sides": sides, "mod": int(m.get_string(3)) if not m.get_string(3).is_empty() else 0,
			"mul": int(m.get_string(4)) if not m.get_string(4).is_empty() else 1}
	if e.is_valid_int():
		return {"ok": true, "n": 0, "sides": 0, "mod": int(e), "mul": 1}
	return _dice_engine_parse(expr)


## A formula DiceEngine rolls for us, or {"ok": false}. Must contain a dice group and nothing but notation.
static func _dice_engine_parse(expr: String) -> Dictionary:
	var f := expr.strip_edges()
	if f.is_empty() or f.length() > 120:
		return {"ok": false}
	# only notation characters: digits, d/w/f, k h l r o ! < > = % ( ) + - * / × ÷ x, min/max, cs/cf, spaces
	if RegEx.create_from_string("(?i)^[0-9dwfkhlro!<>=%()+\\-−*/×÷x \\[\\]a-z]*$").search(f) == null:
		return {"ok": false}
	if RegEx.create_from_string("(?i)\\d*[dw](\\d|%|f)").search(f) == null:
		return {"ok": false}
	# "3d6x10" multiplies (an "x" between a number / ")" and a number / "("), "4d6max2" keeps its "x"
	var g := RegEx.create_from_string("(?<=[0-9)])\\s*[xX×]\\s*(?=[0-9(])").sub(f, "*", true)
	var p: Dictionary = DiceEngine.parse(g)
	if not bool(p.get("ok", false)):
		return {"ok": false}
	if not str(p.get("label", "")).is_empty() or not str(p.get("mode", "")).is_empty() or int(p.get("target", -1)) >= 0:
		return {"ok": false}
	for t: Dictionary in p.get("terms", []):
		if not str(t.get("label", "")).is_empty():
			return {"ok": false}
	return {"ok": true, "dice_engine": true, "formula": g, "n": 0, "sides": 0, "mod": 0, "mul": 1}


static func valid_dice(expr: String) -> bool:
	return bool(parse_dice(expr).get("ok", false))


## Rolled total (never below 0); invalid expressions roll 0.
static func roll_dice(expr: String, r: RandomNumberGenerator) -> int:
	var d := parse_dice(expr)
	if not d.get("ok", false):
		return 0
	if bool(d.get("dice_engine", false)):
		var res: Dictionary = DiceEngine.roll(str(d["formula"]), {"rng": r})
		return maxi(0, int(res.get("total", 0))) if bool(res.get("ok", false)) else 0
	var t := 0
	for _i in int(d["n"]):
		t += r.randi_range(1, int(d["sides"]))
	return maxi(0, (t + int(d["mod"])) * int(d["mul"]))


static func dice_range(expr: String) -> Vector2i:
	var d := parse_dice(expr)
	if not d.get("ok", false):
		return Vector2i.ZERO
	if bool(d.get("dice_engine", false)):
		var st: Dictionary = DiceEngine.stats(str(d["formula"]))
		if not bool(st.get("ok", false)):
			return Vector2i.ZERO
		return Vector2i(maxi(0, int(st.get("min", 0))), maxi(0, int(st.get("max", 0))))
	var lo := maxi(0, (int(d["n"]) + int(d["mod"])) * int(d["mul"]))
	var hi := maxi(0, (int(d["n"]) * int(d["sides"]) + int(d["mod"])) * int(d["mul"]))
	return Vector2i(lo, hi)

# ================================================================ results

## Generate a result. kind: see KINDS ("table" needs opts.table_id — see GenTables).
## seed < 0 → random. keep: {field key: field dict} taken over unchanged (locks / single-field re-roll).
static func generate(kind: String, opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	match kind:
		"npc":
			return npc(opts, seed_v, keep)
		"tavern":
			return tavern(opts, seed_v, keep)
		"rumour":
			return rumour(opts, seed_v, keep)
		"hook":
			return hook(opts, seed_v, keep)
		"treasure":
			return treasure(opts, seed_v, keep)
		"shop":
			return shop(opts, seed_v, keep)
		"names":
			return names_result(opts, seed_v)
		"own":
			return GenKit.generate(opts, seed_v, keep)
		"table":
			if opts.has("encounter_id"):
				return GenTables.roll_encounter_result(GenTables.get_encounter_table(str(opts["encounter_id"])), seed_v)
			return GenTables.roll_result(GenTables.find(str(opts.get("table_id", opts.get("table", "")))), opts, seed_v)
	return {}


## Re-roll: field "" → every unlocked field (fields a locked field depends on stay too, see DEPS);
## otherwise that field plus the fields that depend on it (DEPS). Locks are kept. A single field that
## cannot be re-rolled (locked, derived, or a dependant is locked: can_reroll) returns the result unchanged.
static func reroll(result: Dictionary, field: String = "", seed_v: int = -1) -> Dictionary:
	if result.is_empty():
		return result
	var kind := str(result.get("kind", ""))
	var redo := {}
	var pinned := {}
	if not field.is_empty():
		if not can_reroll(result, field):
			return result
		redo[field] = true
		for k: String in dependants(kind, field, result):
			redo[k] = true
	else:
		for f: Dictionary in result.get("fields", []):
			if bool(f.get("locked", false)):
				for k: String in depends_on(kind, str(f["key"]), result):
					pinned[k] = true
	var keep := {}
	for f: Dictionary in result.get("fields", []):
		if bool(f.get("derived", false)):
			continue
		var key := str(f["key"])
		if bool(f.get("locked", false)) or (not field.is_empty() and not redo.has(key)) or (field.is_empty() and pinned.has(key)):
			keep[key] = f
	if not field.is_empty():
		keep[ONLY_KEY] = true                # a line that may be missing and is missing stays away
	var opts: Dictionary = result.get("opts", {})
	var out := generate(kind, opts, seed_v, keep)
	return out if not out.is_empty() else result


## gengap (wave 8): the same result in the CURRENT language (lang_of()). Built-in generators are bilingual and
## seeded per field, so every field is made again with its own seed (`field.seed`) — same picks, new language;
## locks are kept. Results of roll tables (user text) and results from before wave 8 (fields without a seed)
## cannot be re-made: they are returned unchanged (German treasure / shop results still get relocalize()).
## Returns a NEW dictionary when it translated, else `result` itself.
static func translate(result: Dictionary) -> Dictionary:
	var kind := str(result.get("kind", ""))
	if result.is_empty() or str(result.get("lang", "")) == lang_of() or not can_translate(result):
		return relocalize(result) if not result.is_empty() else result
	var seeds := {}
	var locked := {}
	var keep := {}
	for f: Dictionary in result.get("fields", []):
		if f.has("seed"):
			seeds[str(f["key"])] = int(f["seed"])
		else:
			keep[str(f["key"])] = f          # a locked field made by hand (e.g. a name from the Names tab)
		if bool(f.get("locked", false)):
			locked[str(f["key"])] = true
	keep[SEEDS_KEY] = seeds
	keep[NAMES_KEY] = proper_names(result)
	var out := generate(kind, result.get("opts", {}), int(result.get("seed", 0)), keep)
	if out.is_empty():
		return result
	for f: Dictionary in out.get("fields", []):
		if locked.has(str(f["key"])):
			f["locked"] = true
	return out


## gengap-fix (wave 8): proper names of a result that translate() keeps as they are — a person or place the GM
## has already introduced must not get another name after a language switch ("Lina Barleywater" stays,
## not "Lina Gerstenwasser"). {field key: name} for the NPC / tavern "name" and the hook "place", the person
## name of "owner" / "giver" (tavern, shop, hook), and [names] for the tavern's "patrons".
static func proper_names(result: Dictionary) -> Dictionary:
	var out := {}
	var kind := str(result.get("kind", ""))
	for f: Dictionary in result.get("fields", []):
		var key := str(f.get("key", ""))
		var data: Dictionary = f.get("data", {}) if f.get("data") is Dictionary else {}
		if (key == "name" and kind in ["npc", "tavern"]) or (key == "place" and kind == "hook"):
			if not str(f.get("text", "")).is_empty():
				out[key] = str(f["text"])
		elif key in ["owner", "giver"] and not str(data.get("name", "")).is_empty():
			out[key] = str(data["name"])
		elif key == "patrons":
			var list: Array = []
			for it: Variant in f.get("items", []):
				var s := str(it)
				var i := s.find(" (")
				list.append(s.substr(0, i) if i > 0 else "")
			out[key] = list
	return out


## Puts the kept proper names (proper_names) back into a freshly generated field.
static func _restore_names(f: Dictionary, key: String, v: Variant) -> void:
	if v is Array:
		var items: Array = f.get("items", [])
		for i in mini(items.size(), (v as Array).size()):
			var old := str(v[i])
			var s := str(items[i])
			var p := s.find(" (")
			if not old.is_empty() and p > 0:
				items[i] = old + s.substr(p)
		return
	var name := str(v)
	if name.is_empty():
		return
	var data: Dictionary = f.get("data", {}) if f.get("data") is Dictionary else {}
	if data.has("name"):
		var fresh := str(data["name"])
		data["name"] = name
		var t := str(f.get("text", ""))
		if not fresh.is_empty() and t.begins_with(fresh):
			f["text"] = name + t.substr(fresh.length())
	else:
		f["text"] = name


## Where the last results were kept before there was a history (GenHistory takes them over): {tab id: [result, …]}.
static func recent_path() -> String:
	return App.ws("gen", "recent.json")


## True when translate() can re-make the result: a built-in generator and every field knows its seed.
static func can_translate(result: Dictionary) -> bool:
	if not (str(result.get("kind", "")) in ["npc", "tavern", "rumour", "hook", "treasure", "shop"]):
		return false
	var fields: Array = result.get("fields", [])
	if fields.is_empty() or int(result.get("lists", 0)) != lists_mark():      # other lists would give other results
		return false
	for f: Dictionary in fields:
		if not f.has("seed") and not bool(f.get("locked", false)):
			return false
	return true


## What depends on what in a result: DEPS, own generators bring theirs along (result.deps).
static func _deps(kind: String, result: Dictionary) -> Dictionary:
	return result["deps"] if result.get("deps") is Dictionary else DEPS.get(kind, {})


## Fields computed from `key` (transitively, DEPS).
static func dependants(kind: String, key: String, result: Dictionary = {}) -> Array[String]:
	var out: Array[String] = []
	var deps := _deps(kind, result)
	var todo: Array = [key]
	while not todo.is_empty():
		var k := str(todo.pop_back())
		for d: Variant in deps.get(k, []):
			if not out.has(str(d)) and str(d) != key:
				out.append(str(d))
				todo.append(d)
	return out


## Fields that `key` is computed from (transitively, DEPS).
static func depends_on(kind: String, key: String, result: Dictionary = {}) -> Array[String]:
	var out: Array[String] = []
	var deps := _deps(kind, result)
	var todo: Array = [key]
	while not todo.is_empty():
		var k := str(todo.pop_back())
		for src: String in deps:
			if (deps[src] as Array).has(k) and not out.has(src) and src != key:
				out.append(src)
				todo.append(src)
	return out


## Key of a LOCKED field that depends on `key` ("" if none) — such a field blocks re-rolling `key` alone.
## Another one like this result: a generator with the same options, the same table. {} = the table is gone.
static func again(result: Dictionary) -> Dictionary:
	var o: Dictionary = result.get("opts", {})
	match str(result.get("kind", "")):
		"names":
			return names_result(o)
		"encounter":
			return {}
		"table":
			var enc := GenTables.get_encounter_table(str(o.get("encounter_id", "")))
			if not enc.is_empty():
				return GenTables.roll_encounter_result(enc)
			return GenTables.roll_result(GenTables.get_table(str(o.get("table_id", ""))))
		"treasure":
			if not str(o.get("table_id", "")).is_empty():
				var t := LootTables.get_table(str(o["table_id"]))
				return LootTables.roll(t, {"table_id": str(t["id"])}) if not t.is_empty() else {}
	return reroll(result)


static func reroll_blocker(result: Dictionary, key: String) -> String:
	for k in dependants(str(result.get("kind", "")), key, result):
		if bool(get_field(result, k).get("locked", false)):
			return k
	return ""


## True when re-rolling only `key` is possible: the field exists, is neither locked nor derived and no
## field that depends on it is locked.
static func can_reroll(result: Dictionary, key: String) -> bool:
	var f := get_field(result, key)
	if f.is_empty() or bool(f.get("locked", false)) or bool(f.get("derived", false)):
		return false
	return reroll_blocker(result, key).is_empty()


static func set_locked(result: Dictionary, key: String, on: bool) -> Dictionary:
	for f: Dictionary in result.get("fields", []):
		if str(f.get("key", "")) == key and not bool(f.get("derived", false)):
			f["locked"] = on
	return result


static func get_field(result: Dictionary, key: String) -> Dictionary:
	for f: Dictionary in result.get("fields", []):
		if str(f.get("key", "")) == key:
			return f
	return {}


static func field_text(result: Dictionary, key: String) -> String:
	var f := get_field(result, key)
	if f.is_empty():
		return ""
	var items: Array = f.get("items", [])
	return str(f.get("text", "")) if items.is_empty() else "\n".join(PackedStringArray(items))


## Markdown of a result (labels translated now). with_title: "# Title" first line.
## One paragraph per field ("**Label:** text", blank line between) and lists as "- item" after a blank line:
## no trailing-space hard breaks and no trailing newline, so the note survives a Notion round trip unchanged.
## Lines only for the GM (field.gm) are "> [!gm]" callouts, which players never get; players = without them.
static func to_markdown(result: Dictionary, with_title: bool = true, players: bool = false) -> String:
	var blocks: PackedStringArray = []
	if with_title and not str(result.get("title", "")).is_empty():
		blocks.append("# " + str(result["title"]))
	for f: Dictionary in result.get("fields", []):
		var gm := bool(f.get("gm", false))
		if gm and players:
			continue
		var from := blocks.size()
		var items: Array = f.get("items", [])
		var label := I18n.t(str(f.get("label", f.get("key", ""))))
		var text := str(f.get("text", "")).strip_edges()
		blocks.append(("**%s:** %s" % [label, text]) if not text.is_empty() else ("**%s:**" % label))
		if not items.is_empty():
			var lines: PackedStringArray = []
			# loot: items that are entries of the Compendium or the wiki are written as links
			var lrows: Array = (f.get("data", {}) as Dictionary).get("rows", []) if f.get("data") is Dictionary and str(result.get("kind", "")) == "treasure" else []
			for i in items.size():
				var it: Variant = items[i]
				if lrows.size() == items.size() and lrows[i] is Dictionary:
					it = LootTables.link_line(str(it), lrows[i])
				lines.append("- " + str(it).replace("\n", " "))
			blocks.append("\n".join(lines))
		if gm:
			var said := "\n\n".join(blocks.slice(from))
			blocks.resize(from)
			blocks.append("> [!gm] %s\n> " % I18n.t("Only for you") + "\n> ".join(said.split("\n")))
	for a in str(result.get("attribution", "")).split("\n", false):
		if not a.strip_edges().is_empty():
			blocks.append("*" + a.strip_edges() + "*")
	return "\n\n".join(blocks).strip_edges()


## What a result is, in the current language: "NPC", "Loot table", the name of an own generator.
static func kind_label(result: Dictionary) -> String:
	var kind := str(result.get("kind", ""))
	if kind == "own":
		var n := GenKit.name_of(str((result.get("opts", {}) as Dictionary).get("generator", "")))
		return n if not n.is_empty() else str(result.get("generator", I18n.t("Own generator")))
	if kind == "treasure" and LootTables.is_loot_opts(result.get("opts", {})):
		return I18n.t("Loot")
	return I18n.t(str(KIND_LABELS.get(kind, "")))


static func kind_icon(result: Dictionary) -> String:
	match str(result.get("kind", "")):
		"own":
			var i := GenKit.icon_of(str((result.get("opts", {}) as Dictionary).get("generator", "")))
			return i if not i.is_empty() else str(result.get("icon", "wand-sparkles"))
		"treasure":
			return "package" if LootTables.is_loot_opts(result.get("opts", {})) else "crown"
		"npc":
			return "user"
		"tavern":
			return "flame"
		"rumour":
			return "message-square"
		"hook":
			return "scroll"
		"shop":
			return "store"
		"names":
			return "tag"
		"encounter":
			return "swords"
	return "table"


## The result in one line (session log): "Title: text · text".
static func one_line(result: Dictionary) -> String:
	var parts := PackedStringArray()
	for f: Dictionary in result.get("fields", []):
		var text := str(f.get("text", "")).replace("\n", " ").strip_edges()
		var items: Array = f.get("items", [])
		if not items.is_empty():
			text = (text + " " if not text.is_empty() else "") + ", ".join(items.map(func(i: Variant) -> String: return str(i).replace("\n", " ")))
		if not text.is_empty() and text != str(result.get("title", "")):
			parts.append(text)
	return ("%s: %s" % [result.get("title", ""), " · ".join(parts)]) if not str(result.get("title", "")).is_empty() else " · ".join(parts)


## Notes type used when saving: npc → "npc", tavern / shop → "location", others → "note".
static func note_type(result: Dictionary) -> String:
	match str(result.get("kind", "")):
		"npc":
			return "npc"
		"tavern", "shop":
			return "location"
		"own":
			return "npc" if str(result.get("save", "")) == "npc" else "note"
	return "note"


## Save as a Markdown note (Notes API). opts: type (default note_type), session, scene, folder, tags.
## Returns the note ({} if the Notes autoload is unavailable).
static func save_note(result: Dictionary, campaign_id: String, opts: Dictionary = {}) -> Dictionary:
	var notes := _autoload("Notes")
	if notes == null or result.is_empty():
		return {}
	var title := str(result.get("title", "")).strip_edges()
	if title.is_empty():
		title = I18n.t(str(KIND_LABELS.get(str(result.get("kind", "")), "Note")))
	var o := {
		"type": str(opts.get("type", note_type(result))), "body": to_markdown(result, false),
		"tags": opts.get("tags", [generated_tag()]),
	}
	for k: String in ["session", "scene", "folder"]:
		if opts.has(k):
			o[k] = opts[k]
	return notes.call("create_note", campaign_id, title, o)


## Tag of generated notes / NPCs, in the language active at creation time (ARCHITECTURE §6e; gengap-fix).
static func generated_tag() -> String:
	return I18n.t("generated##tag")


## Add to a scene: a note linked to the scene (shown in the scene's notes). Returns the note.
## gengap-fix (wave 8): an NPC result first becomes a real NPC (people/ NpcStore, in the scene's campaign); the
## scene note is that NPC's own note (linked, frontmatter dmc_npc), so it is never offered for conversion.
## The returned note then carries "npc_id".
static func add_to_scene(result: Dictionary, scene: Dictionary) -> Dictionary:
	if scene.is_empty() or result.is_empty():
		return {}
	var cid := str(scene.get("campaign_id", ""))
	if note_type(result) == "npc":
		var npc := NpcStore.create_from_result(result, cid)
		if npc.is_empty():
			return {}
		var n := NpcStore.create_note(str(npc["id"]), {
			"campaign": cid, "session": str(scene.get("session_id", "")), "scene": str(scene.get("id", "")),
		})
		if n.is_empty():
			return {}
		n["npc_id"] = str(npc["id"])
		return n
	return save_note(result, cid, {
		"session": str(scene.get("session_id", "")), "scene": str(scene.get("id", "")),
	})


static func _autoload(name: String) -> Node:
	var ml := Engine.get_main_loop()
	if ml is SceneTree:
		return (ml as SceneTree).root.get_node_or_null(name)
	return null

# ================================================================ step machinery

static func _begin(kind: String, opts: Dictionary, seed_v: int, keep: Dictionary) -> Dictionary:
	# gengap (wave 8): keep[SEEDS_KEY] = {field key: seed} regenerates those fields with their own seeds
	# (translate()); it is not a field.
	var seeds: Dictionary = {}
	var names: Dictionary = {}
	var only := keep.has(ONLY_KEY)
	if keep.has(SEEDS_KEY) or keep.has(NAMES_KEY) or only:
		keep = keep.duplicate()
		seeds = keep.get(SEEDS_KEY, {})
		names = keep.get(NAMES_KEY, {})
		keep.erase(SEEDS_KEY)
		keep.erase(NAMES_KEY)
		keep.erase(ONLY_KEY)
	return {"kind": kind, "opts": opts.duplicate(true), "seed": seed_v, "keep": keep, "fields": [], "ctx": {}, "lang": lang_of(), "seeds": seeds, "names": names, "only": only}


const SEEDS_KEY := "__field_seeds"
## gengap-fix (wave 8): keep[NAMES_KEY] = proper_names(result) — translate() keeps those names.
const NAMES_KEY := "__proper_names"
## keep[ONLY_KEY]: one line is rolled again; lines that did not come up before do not turn up now.
const ONLY_KEY := "__only"


## One field: taken from `keep` or generated by fn.call(rng, ctx) -> {text, items?, data?}.
## Every generated field remembers the seed it was made with (`seed`), so translate() can make it again.
static func _step(st: Dictionary, key: String, label: String, fn: Callable, derived: bool = false) -> Dictionary:
	var f: Dictionary
	var keep: Dictionary = st["keep"]
	if keep.has(key) and not derived:
		f = (keep[key] as Dictionary).duplicate(true)
	else:
		var fs := int((st.get("seeds", {}) as Dictionary).get(key, st["seed"]))
		f = fn.call(rng(fs, key), st["ctx"])
		f["locked"] = false
		f["seed"] = fs
		var names: Dictionary = st.get("names", {})
		if names.has(key):
			_restore_names(f, key, names[key])
	f["key"] = key
	f["label"] = label
	if derived:
		f["derived"] = true
	if not f.has("text"):
		f["text"] = ""
	(st["fields"] as Array).append(f)
	(st["ctx"] as Dictionary)[key] = f
	return f


static func _finish(st: Dictionary, order: Array, title: String, attribution: String = "") -> Dictionary:
	_extra_rows(st)
	var fields: Array = st["fields"]
	var at := {}                             # lines that are not in `order` (of own lists) come last, as they were made
	for i in fields.size():
		var o := order.find(str(fields[i]["key"]))
		at[str(fields[i]["key"])] = o if o >= 0 else 1000 + i
	fields.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return at[str(a["key"])] < at[str(b["key"])])
	var out := {
		"kind": st["kind"], "seed": st["seed"], "opts": st["opts"], "lang": st["lang"],
		"title": title, "attribution": attribution, "fields": fields,
	}
	out["lists"] = lists_mark()
	return out


## Stands for what the generators draw from: the supplied entries (more of them come with an update), the lists of the GM and the
## way it is done (MADE). A result with another mark cannot be made again with the same words.
static func lists_mark() -> int:
	if _mark == 0:
		_mark = hash([MADE, ["npc", "names", "tavern", "rumours", "treasure", "shop"].map(func(f: String) -> int: return data(f).hash())])
	return (hash([_mark, GenLists.stamp()]) & 0x7fffffff) | 1


## A line that is drawn from one list. Without anything to draw there is no line.
static func _list_step(st: Dictionary, key: String, label: String, list: String, ctx: Dictionary = {}, cap := true) -> Dictionary:
	if not (st["keep"] as Dictionary).has(key) and not GenLists.has(list, ctx):
		return {}
	return _step(st, key, label, func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var t := loc(GenLists.draw(list, r, ctx))
		return {"text": cap_first(t) if cap else t})


## May a line with a chance (percent) appear? Lines that are kept stay.
static func _comes(st: Dictionary, key: String, chance: int) -> bool:
	if (st["keep"] as Dictionary).has(key):
		return true
	if bool(st.get("only", false)):
		return false
	return chance >= 100 or rng(int((st.get("seeds", {}) as Dictionary).get(key, st["seed"])), key + "?").randf() * 100.0 < chance


## Lines that own lists add to this generator (GenLists.rows_for).
static func _extra_rows(st: Dictionary) -> void:
	if str(st["kind"]) == "own" or GenLists.stamp() == 0:
		return
	for x: Dictionary in GenLists.rows_for(str(st["kind"])):
		var key := "x_" + str(x["id"])
		if not _comes(st, key, int(x["chance"])) or (not (st["keep"] as Dictionary).has(key) and not GenLists.has(str(x["id"]), st.get("known", {}))):
			continue
		var f := _step(st, key, str(x["label"]), func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			return {"text": cap_first(GenLists.text(str(x["id"]), r, st.get("known", {})))})
		if x["gm"]:
			f["gm"] = true


## What is known before anything is drawn: the surroundings (opts.env = EnemyDB.ENVIRONMENTS key).
static func _known(opts: Dictionary) -> Dictionary:
	var env := str(opts.get("env", ""))
	if env.is_empty():
		return {}
	return {"place": [env, "urban"] if str(opts.get("settlement", "")) in ["town", "city"] else [env]}


## An entry of a list a sentence cannot do without: when the lists give nothing, one of the supplied ones.
static func _must(list: String, r: RandomNumberGenerator, ctx: Dictionary = {}, group: String = "") -> Variant:
	var raw: Variant = GenLists.draw(list, r, ctx, group)
	if raw != null:
		return raw
	var d: Variant = data(list.get_slice(".", 0)).get(list.get_slice(".", 1), [])
	return pick(d.get(group, []) if d is Dictionary else d, r)

# ================================================================ names & NPCs

## Name cultures for option lists: [{key, label, group}].
static func cultures() -> Array[Dictionary]:
	return GenNames.cultures()


## Species for option lists: [{key, label}] (SRD 5.2.1 species, translated).
## in_use: without those that are switched off in the lists.
static func species_list(in_use := false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in GenLists.rows("npc.species"):
		if not (in_use and e["off"]):
			out.append({"key": str(e["raw"]["key"]), "label": _species_label(e["raw"], "m")})
	return out


## `count` names. opts: culture ("" = any), gender ("f"|"m"|""), surname (bool, default true), seed.
static func names(count: int, opts: Dictionary = {}) -> PackedStringArray:
	var seed_v := int(opts.get("seed", new_seed()))
	var out := PackedStringArray()
	var keys := GenNames.keys()
	var tries := 0
	while out.size() < count and tries < count * 4:
		var r := rng(seed_v, "name%d" % tries)
		tries += 1
		var c := str(opts.get("culture", ""))
		if c.is_empty() or c == "any":
			c = GenNames.any_key(r, keys)
		var n := GenNames.full(c, str(opts.get("gender", "")), r, "", bool(opts.get("surname", true)))
		if not n.is_empty() and not out.has(n):
			out.append(n)
	return out


## A random encounter (EncounterGen) as a result: who, how many, how hard. {} without creatures.
static func encounter_result(res: Dictionary) -> Dictionary:
	var groups: Array = res.get("groups", [])
	if groups.is_empty():
		return {}
	var items: Array = []
	var names := PackedStringArray()
	for g: Dictionary in groups:
		names.append("%d × %s" % [int(g.get("count", 1)), str(g.get("name", "?"))])
		items.append("%s (%s)" % [names[-1], I18n.t("CR %s") % str(g.get("cr", "0"))])
	var fields: Array = [{"key": "enemies", "label": "Enemies", "text": "", "items": items, "locked": false, "data": {"groups": groups.duplicate(true)}}]
	if not str(res.get("rating", "")).is_empty():
		fields.append({"key": "difficulty", "label": "Difficulty", "text": EncounterGen.difficulty_label(str(res["rating"])), "locked": false, "derived": true})
	return {"kind": "encounter", "seed": int(res.get("seed", 0)), "opts": {}, "lang": lang_of(), "title": ", ".join(names.slice(0, 3)) + (" …" if names.size() > 3 else ""), "attribution": "", "fields": fields}


## A list of names as a result. opts: count, culture, gender, surname, label (what they are: "Elvish"), samples (names whose
## letters they follow, then without a culture).
static func names_result(opts: Dictionary, seed_v: int = -1) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var n := clampi(int(opts.get("count", 24)), 1, 100)
	var list := PackedStringArray()
	if opts.get("samples") is Array:
		var r := rng(seed_v, "markov")
		for _i in n * 3:
			var made := GenNames.markov(PackedStringArray(opts["samples"]), r)
			if not made.is_empty() and not list.has(made):
				list.append(made)
			if list.size() >= n:
				break
	else:
		list = names(n, opts.merged({"seed": seed_v}, true))
	if list.is_empty():
		return {}
	return {"kind": "names", "seed": seed_v, "opts": opts.duplicate(true), "lang": lang_of(), "attribution": "",
		"title": I18n.t("%d names · %s") % [list.size(), str(opts.get("label", I18n.t("Any##culture")))],
		"fields": [{"key": "names", "label": "Names", "text": "", "items": Array(list), "locked": false}]}


static func place_name(seed_v: int = -1) -> String:
	return GenNames.place(rng(seed_v if seed_v >= 0 else new_seed(), "place"))


static func _species_label(s: Dictionary, gender: String) -> String:
	if lang_of() == "de":
		return str(s.get("de_f" if gender == "f" else "de_m", s.get("en", "")))
	return str(s.get("en", ""))


static func _species(key: String) -> Dictionary:
	if key.is_empty():
		return {}
	for e: Dictionary in GenLists.rows("npc.species"):
		if str(e["raw"]["key"]) == key:
			return e["raw"]
	return {}


## Species / gender / age / culture of an NPC. opts: species, gender, culture.
static func _who(r: RandomNumberGenerator, opts: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var sp := _species(str(opts.get("species", "")))
	if sp.is_empty():
		var any: Variant = GenLists.draw("npc.species", r, ctx)
		sp = any if any is Dictionary else pick_weighted(data("npc").get("species", []), r)
	var gender := str(opts.get("gender", ""))
	if gender != "f" and gender != "m":
		gender = "f" if r.randf() < 0.5 else "m"
	var drawn: Variant = GenLists.draw("npc.ages", r, ctx.merged({"species": str(sp.get("key", ""))}))
	var age: Array = drawn if drawn is Array else ["", "", 1]
	var culture := str(opts.get("culture", ""))
	if culture.is_empty() or culture == "any":
		culture = GenNames.for_species(str(sp.get("key", "human")), r) if not (WorldPrefs.name_lists().is_empty() and GenLists.cultures().is_empty()) else ""
	if culture.is_empty():
		var usual: Array = sp.get("cultures", ["northern"])
		if GenLists.stamp() != 0:                # cultures that are switched off
			var on := GenNames.keys()
			usual = usual.filter(func(k: String) -> bool: return on.has(k))
			culture = GenNames.any_key(r, usual if not usual.is_empty() else on)
		else:
			culture = str(pick(usual, r))
	return {"species": str(sp.get("key", "human")), "gender": gender, "age": age, "culture": culture,
		"species_label": _species_label(sp, gender)}


static func _gender_label(g: String) -> String:
	return loc(data("npc").get("genders", {}).get(g, ["", ""]))


## -> {text, tag (the group of the occupation)}
static func _occupation(r: RandomNumberGenerator, gender: String, tag: String = "", ctx: Dictionary = {}) -> Dictionary:
	var o: Variant = GenLists.draw("npc.occupations", r, ctx, tag)
	if o == null and not tag.is_empty():
		o = GenLists.draw("npc.occupations", r, ctx)
	if not (o is Array):
		return {"text": "", "tag": ""}
	return {"text": str((o[2] if gender == "f" else o[1]) if lang_of() == "de" else o[0]), "tag": str(o[3])}


## Compact NPC for taverns / shops: {name, species_label, gender, culture, occupation, trait}
static func _mini_npc(r: RandomNumberGenerator, opts: Dictionary = {}, ctx: Dictionary = {}) -> Dictionary:
	var who := _who(r, opts, ctx)
	var known := ctx.merged({"species": who["species"]}, true)
	var name := GenNames.full(str(who["culture"]), str(who["gender"]), r)
	var work := _occupation(r, str(who["gender"]), str(opts.get("occupation_tag", "")), known)
	known["occupation"] = work["tag"]
	return {
		"name": name,
		"species_label": who["species_label"], "gender": who["gender"], "culture": who["culture"],
		"occupation": work["text"],
		"trait": loc(GenLists.draw("npc.traits", r, known)),
	}


## "Mara (dwarf), trusts nobody at first" – without a comma when nothing follows.
static func _said_of(name: String, more: String) -> String:
	return name if more.is_empty() else "%s, %s" % [name, more]


## Quick NPC. opts: species, gender ("f"|"m"), culture, occupation_tag (npc.json tags: tavern, craft, rural,
## trade, criminal, law, faith, learned, noble, martial, entertain, travel, poor).
static func npc(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var st := _begin("npc", opts, seed_v, keep)
	var de := lang_of() == "de"
	var known := _known(opts)
	_step(st, "species", "Species", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var who := _who(r, opts, known)
		var age := loc([who["age"][0], who["age"][1]])
		return {"text": "%s (%s)" % [who["species_label"], _said_of(_gender_label(str(who["gender"])), age)], "data": who})
	var who: Dictionary = (st["ctx"]["species"] as Dictionary).get("data", {})
	_step(st, "name", "Name", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		return {"text": GenNames.full(str(who.get("culture", "northern")), str(who.get("gender", "")), r)})
	known["species"] = str(who.get("species", ""))
	if (st["keep"] as Dictionary).has("occupation") or GenLists.has("npc.occupations", known):
		var work := _step(st, "occupation", "Occupation", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var o := _occupation(r, str(who.get("gender", "m")), str(opts.get("occupation_tag", "")), known)
			return {"text": cap_first(str(o["text"])), "data": {"tag": o["tag"]}})
		known["occupation"] = str((work.get("data", {}) as Dictionary).get("tag", ""))
	st["known"] = known
	if (st["keep"] as Dictionary).has("appearance") or ["npc.builds", "npc.features", "npc.clothing"].any(func(l: String) -> bool: return GenLists.has(l, known)):
		_step(st, "appearance", "Appearance##npc", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var parts := PackedStringArray()
			for l: Array in [["npc.builds", "%s"], ["npc.features", "hat %s" if de else "has %s"], ["npc.clothing", "%s"]]:
				var t := loc(GenLists.draw(str(l[0]), r, known))
				if not t.is_empty():
					parts.append(str(l[1]) % t)
			return {"text": cap_first("; ".join(parts) + ".")})
	for k: Array in [["personality", "Personality", "traits"], ["voice", "Voice & mannerism", "voices"], ["quirk", "Quirk", "quirks"],
			["motivation", "Motivation", "motivations"], ["secret", "Secret", "secrets"]]:
		var f := _list_step(st, k[0], k[1], "npc." + str(k[2]), known)
		if k[0] == "secret" and not f.is_empty():
			f["gm"] = true
	var title := str((st["ctx"]["name"] as Dictionary).get("text", ""))
	return _finish(st, ["name", "species", "occupation", "appearance", "personality", "voice", "quirk", "motivation", "secret"], title)

# ================================================================ taverns

static func tavern_tiers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t: Dictionary in data("tavern").get("tiers", []):
		out.append({"key": str(t["key"]), "label": loc(t["label"])})
	return out


static func _tier(key: String) -> Dictionary:
	for t: Dictionary in data("tavern").get("tiers", []):
		if str(t["key"]) == key:
			return t
	return {}


## Tavern / inn name: "The Laughing Dragon" / "Zum Lachenden Drachen".
static func tavern_name(r: RandomNumberGenerator, ctx: Dictionary = {}) -> String:
	var de := lang_of() == "de"
	var nouns := GenLists.has("tavern.nouns", ctx)
	var ways: Array = [5 if nouns and GenLists.has("tavern.adjectives", ctx) else 0, 3 if nouns else 0, 2 if GenLists.has("tavern.places", ctx) else 0]
	var none: bool = ways.max() == 0
	var whole: Variant = GenLists.whole("tavern.names", r, ctx, none)
	if whole != null:
		return loc(whole)
	if none:
		ways = [5, 3, 2]
	var on := GenNames.keys()
	var from: Array = ["northern", "highland", "southern", "halfling", "dwarvish", "eastern"].filter(func(k: String) -> bool: return on.has(k)) + \
		on.filter(func(k: String) -> bool: return k.begins_with(GenLists.CULTURE))
	match weighted_index(ways, r):
		0:
			var a: Array = _must("tavern.adjectives", r, ctx)
			var n: Array = _must("tavern.nouns", r, ctx)
			if de:
				return "%s %s %s" % ["Zur" if str(n[3]) == "f" else "Zum", a[1], n[2]]
			return "The %s %s" % [a[0], n[0]]
		1:
			var n1: Array = _must("tavern.nouns", r, ctx)
			var n2: Array = _must("tavern.nouns", r, ctx)
			if n1 == n2:
				n2 = _must("tavern.nouns", r, ctx)
			return ("%s & %s" % [n1[1], n2[1]]) if de else ("The %s & %s" % [n1[0], n2[0]])
		_:
			var key := str(pick(from, r)) if not from.is_empty() else GenNames.any_key(r)
			var g := "f" if r.randf() < 0.5 else "m"
			var who := GenNames.full(key, g, r, "", false)
			var pl := loc(_must("tavern.places", r, ctx))
			if de:
				var gen := who + ("’" if who.right(1) in ["s", "x", "z"] else "s")
				return "%s %s" % [gen, pl]
			return "%s's %s" % [who, pl]


## Tavern. opts: tier (squalid | poor | modest | comfortable | wealthy | aristocratic), culture (owner).
static func tavern(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var st := _begin("tavern", opts, seed_v, keep)
	var d := data("tavern")
	var de := lang_of() == "de"
	var known := _known(opts)
	_step(st, "name", "Name", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		return {"text": tavern_name(r, known)})
	_step(st, "quality", "Quality", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var t := _tier(str(opts.get("tier", "")))
		if t.is_empty():
			t = pick_weighted(d.get("tiers", []), r)
		return {"text": loc(t["label"]), "data": {"tier": str(t["key"]), "meal": int(t["meal"]), "room": int(t["room"])}})
	var q: Dictionary = (st["ctx"]["quality"] as Dictionary).get("data", {})
	var tier_i := maxi(0, ["squalid", "poor", "modest", "comfortable", "wealthy", "aristocratic"].find(str(q.get("tier", "modest"))))
	known["tavern"] = str(q.get("tier", ""))
	st["known"] = known
	if (st["keep"] as Dictionary).has("atmosphere") or ["light", "smell", "sound", "crowd"].any(func(l: String) -> bool: return GenLists.has("tavern." + l, known)):
		_step(st, "atmosphere", "Atmosphere", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var parts := PackedStringArray()
			for l: String in ["light", "smell", "sound", "crowd"]:
				var t := loc(GenLists.draw("tavern." + l, r, known))
				if not t.is_empty():
					parts.append((("Es riecht nach %s." if de else "It smells of %s.") if l == "smell" else "%s.") % t)
			return {"text": " ".join(parts)})
	_list_step(st, "feature", "Special feature", "tavern.features", known, false)
	_step(st, "owner", "Owner", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var m := _mini_npc(r, {"culture": opts.get("culture", ""), "occupation_tag": "tavern"}, known)
		return {"text": _said_of("%s (%s)" % [m["name"], m["species_label"]], str(m["trait"])), "data": m})
	_step(st, "menu", "Menu", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var group := "low" if tier_i <= 1 else ("mid" if tier_i <= 3 else "high")
		var meal := int(q.get("meal", 10))
		var items: Array = []
		var rows: Array = []
		var dishes := GenLists.many("tavern.dishes", r, known, group)
		for i in mini(dishes.size(), r.randi_range(2, 4)):
			var cp := round_price(meal * r.randf_range(0.6, 1.5))
			rows.append({"name": loc(dishes[i]), "cp": cp})
		for it: Dictionary in d.get("srd_items", []):
			if tier_i >= int(it.get("min", 0)) and tier_i <= int(it.get("max", 5)) and r.randf() < 0.75:
				rows.append({"name": loc(it["name"]), "cp": int(it["cp"]), "srd": true})
		var drinks := GenLists.many("tavern.drinks", r, known, group)
		for i in mini(drinks.size(), r.randi_range(1, 2)):
			rows.append({"name": loc(drinks[i]), "cp": round_price(4.0 * pow(3.0, tier_i * 0.6) * r.randf_range(0.8, 1.6))})
		for row: Dictionary in rows:
			items.append("%s — %s" % [row["name"], price(int(row["cp"]))])
		return {"items": items, "data": {"rows": rows}})
	_step(st, "rooms", "Lodging", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var n := r.randi_range(2, 4 + tier_i * 2)
		var free := r.randi_range(0, n)
		var fmt := "%s pro Nacht · %d Zimmer, %d frei" if de else "%s per night · %d rooms, %d free"
		return {"text": fmt % [price(int(q.get("room", 50))), n, free], "data": {"rooms": n, "free": free}})
	if (st["keep"] as Dictionary).has("patrons") or GenLists.has("tavern.patron_doing", known):
		_step(st, "patrons", "Notable patrons", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var items: Array = []
			var doing := GenLists.many("tavern.patron_doing", r, known)
			for i in mini(doing.size(), r.randi_range(2, 3)):
				var m := _mini_npc(r, {}, known)
				items.append("%s (%s) %s" % [m["name"], _said_of(str(m["species_label"]), str(m["occupation"])), loc(doing[i])])
			return {"items": items})
	if (st["keep"] as Dictionary).has("rumour") or _has_rumours(known):
		_step(st, "rumour", "Rumour", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			return {"text": _rumour_text(r, known)})
	var title := str((st["ctx"]["name"] as Dictionary).get("text", ""))
	return _finish(st, ["name", "quality", "atmosphere", "feature", "owner", "menu", "rooms", "patrons", "rumour"], title, srd_attribution("", "prices"))


static func _shuffle(a: Array, r: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := r.randi_range(0, i)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t

# ================================================================ rumours & hooks

static func _has_rumours(ctx: Dictionary) -> bool:
	return _has_rumour_parts(ctx) or GenLists.has("rumours.whole", ctx)


static func _has_rumour_parts(ctx: Dictionary) -> bool:
	return GenLists.has("rumours.subjects", ctx) and GenLists.has("rumours.events", ctx)


static func _rumour_text(r: RandomNumberGenerator, ctx: Dictionary = {}) -> String:
	var whole: Variant = GenLists.whole("rumours.whole", r, ctx, not _has_rumour_parts(ctx))
	if whole != null:
		return loc(whole)
	var who := loc(_must("rumours.subjects", r, ctx))
	var x := "%s %s" % [who, loc(_must("rumours.events", r, ctx))]
	var opener := loc(_must("rumours.openers", r, ctx))
	return cap_first(opener.replace("{x}", x) if opener.contains("{x}") else "%s %s" % [opener, x])


## Rumour: text, truth (true / false / partly true), source.
static func rumour(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var st := _begin("rumour", opts, seed_v, keep)
	var known := _known(opts)
	st["known"] = known
	_step(st, "rumour", "Rumour", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		return {"text": _rumour_text(r, known)})
	var truth := _list_step(st, "truth", "Truth", "rumours.truth", known)
	if not truth.is_empty():
		truth["gm"] = true
	_list_step(st, "source", "Heard from", "rumours.sources", known)
	return _finish(st, ["rumour", "truth", "source"], I18n.t("Rumour"))


## Reward range in gp per tier for plot hooks.
const HOOK_REWARD := {"t1": [25, 200], "t2": [200, 1000], "t3": [1000, 5000], "t4": [5000, 25000]}


## Plot hook. opts: tier (t1..t4, reward size), culture (quest giver).
static func hook(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var st := _begin("hook", opts, seed_v, keep)
	var known := _known(opts)
	st["known"] = known
	_step(st, "giver", "Quest giver", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var m := _mini_npc(r, {"culture": opts.get("culture", "")}, known)
		return {"text": "%s (%s)" % [m["name"], _said_of(str(m["species_label"]), str(m["occupation"]))], "data": m})
	_step(st, "place", "Place##location", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		return {"text": GenNames.place(r)})
	_step(st, "reward", "Reward", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var rg: Array = HOOK_REWARD.get(str(opts.get("tier", "t1")), [25, 200])
		var gp := int(round_price(r.randi_range(int(rg[0]), int(rg[1])) * 100.0) / 100)
		gp = maxi(5, (gp / 5) * 5)
		return {"text": gold(gp), "data": {"gp": gp}})
	var giver: Dictionary = st["ctx"]["giver"]
	var place: String = str((st["ctx"]["place"] as Dictionary).get("text", ""))
	var reward: String = str((st["ctx"]["reward"] as Dictionary).get("text", ""))
	_step(st, "hook", "Plot hook", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var t := loc(_must("rumours.hooks", r, known))
		var who := str((giver.get("data", {}) as Dictionary).get("name", giver.get("text", "")))
		return {"text": t.replace("{npc}", who).replace("{place}", place).replace("{reward}", reward)})
	return _finish(st, ["hook", "giver", "place", "reward"], "%s: %s" % [I18n.t("Plot hook"), place])

# ================================================================ treasure

## Tier key for a challenge rating (float; "1/4" strings allowed).
static func tier_for_cr(cr: Variant) -> String:
	var v := 0.0
	var s := str(cr)
	if s.contains("/"):
		var p := s.split("/")
		v = float(p[0]) / maxf(1.0, float(p[1]))
	else:
		v = float(s) if s.is_valid_float() else 0.0
	for t: Dictionary in data("treasure").get("tiers", []):
		if v <= float(t["cr_max"]):
			return str(t["key"])
	return "t4"


static func treasure_tiers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t: Dictionary in data("treasure").get("tiers", []):
		out.append({"key": str(t["key"]), "label": loc(t["label"])})
	return out


static func _ttier(key: String) -> Dictionary:
	for t: Dictionary in data("treasure").get("tiers", []):
		if str(t["key"]) == key:
			return t
	var all: Array = data("treasure").get("tiers", [])
	return all[0] if not all.is_empty() else {}


static func _roll_coins(spec: Dictionary, r: RandomNumberGenerator, into: Dictionary) -> void:
	for coin: String in spec:
		var s: Array = spec[coin]
		var n := roll_dice(str(s[0]), r) * int(s[1])
		into[coin] = int(into.get(coin, 0)) + n


static func coins_gp(coins: Dictionary) -> float:
	var cpv: Dictionary = data("treasure").get("coin_cp", {"cp": 1, "sp": 10, "ep": 50, "gp": 100, "pp": 1000})
	var cp := 0.0
	for c: String in coins:
		cp += float(coins[c]) * float(cpv.get(c, 0))
	return cp / 100.0


static func coins_text(coins: Dictionary) -> String:
	var own := CampaignMoney.generator_coins()
	if not own.is_empty():
		var cp := coins_gp(coins) * 100.0
		return CampaignMoney.text(own, cp) if cp > 0.0 else I18n.t("No coins")
	var parts: Array[String] = []
	for c: String in ["pp", "gp", "ep", "sp", "cp"]:
		if int(coins.get(c, 0)) > 0:
			parts.append("%s %s" % [num(int(coins[c])), I18n.t(c)])
	return " · ".join(parts) if not parts.is_empty() else I18n.t("No coins")


## Value in gp of a magic item record ({rarity, consumable, value_gp}) by the SRD 5.2.1 table.
static func magic_value(item: Dictionary) -> int:
	if item.has("value_gp"):
		return int(item["value_gp"])
	var vals: Dictionary = data("srd_magic_items").get("rarity_values_gp", {})
	var v := int(vals.get(str(item.get("rarity", "")).to_lower(), 0))
	return v / 2 if bool(item.get("consumable", false)) else v


## Magic items of a rarity. source:
##   "auto" — enabled compendium sources of a 5e system (MAGIC_SYSTEMS; never PF2E or other systems), else
##            the bundled SRD 5.2.1 list (per rarity / category: an empty compendium pool falls back to it)
##   "srd"  — only the bundled SRD 5.2.1 list
##   <compendium source id> — only that source (falls back to the bundled list when it has none)
## categories: [] = any, else compendium/SRD categories ("potion", "scroll", "weapon", "armor", "ring", …).
## -> Array of {name, rarity, category, consumable, id ("" for bundled), source ("compendium" | "srd"),
##    source_id (compendium source id, "" for bundled), name_en (English name), translated (bool: false = no German
##    name known, "name" stays English)}. "name" is in the active language (GenItems). Attribute with magic_attribution(rows).
static func magic_items(rarity: String, categories: Array = [], source: String = "auto") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var comp := _autoload("Compendium")
	var rank := RARITIES.find(rarity) + 1
	if source != "srd" and comp != null and rank > 0 and comp.has_method("search"):
		var o := {"num_min": float(rank), "num_max": float(rank)}
		if source != "auto" and not source.is_empty():
			o["source"] = source
		var rows: Array = comp.call("search", "", ["magic_item"], 0, o)
		for row: Dictionary in rows:
			if (source == "auto" or source.is_empty()) and not (str(row.get("system", "")) in MAGIC_SYSTEMS):
				continue
			var cat := ""
			for t: Variant in row.get("tags", []):
				if str(t).begins_with("category:"):
					cat = str(t).substr(9).to_lower()
			if not categories.is_empty() and not _cat_match(cat, categories):
				continue
			# the source's (English) name: German names come from GenItems, not from a compendium translation pack
			var nm := str(row.get("name_en", row.get("name", "")))
			var ce := {"name": nm, "rarity": rarity, "category": cat, "consumable": is_consumable(nm, cat),
				"id": str(row.get("id", "")), "source": "compendium", "source_id": str(row.get("source", ""))}
			# gengap-fix (wave 8): SRD 5.2.1 value overrides (Spell Scrolls) of the same bundled item
			var rec := GenItems.srd_record(nm)
			if bool(rec.get("exact", false)) and rec.has("value_gp") and str(rec.get("rarity", "")) == rarity:
				ce["value_gp"] = int(rec["value_gp"])
			out.append(_named(ce))
		if not out.is_empty():
			return out
	var gone := WorldPrefs.banned(WorldPrefs.world_in_use(), "magic_item")
	for it: Dictionary in data("srd_magic_items").get("items", []):
		if str(it.get("rarity", "")) != rarity or not gone.is_empty() and gone.has(WorldPrefs.slug(it)):
			continue
		if not categories.is_empty() and not _cat_match(str(it.get("category", "")), categories):
			continue
		var e := {"name": str(it["name"]), "rarity": rarity, "category": str(it.get("category", "")),
			"consumable": bool(it.get("consumable", false)), "id": "", "source": "srd", "source_id": ""}
		if it.has("value_gp"):
			e["value_gp"] = int(it["value_gp"])
		out.append(_named(e))
	return out


## gengap-fix (wave 8): true when a magic item is a consumable (SRD 5.2.1 halves its value). The bundled SRD list
## decides when it knows the item or its base item (GenItems.srd_record: "Ammunition of Dragon Slaying" →
## "Ammunition of Slaying", "Dust of …", "Elemental Gem", "Necklace of Fireballs"); otherwise the category
## (potion, scroll, ammunition; Spell Scrolls are valued by level, not halved) and the name decide.
static func is_consumable(name_en: String, category: String = "") -> bool:
	var rec := GenItems.srd_record(name_en)
	if not rec.is_empty():
		return bool(rec.get("consumable", false))
	if name_en.strip_edges().to_lower().begins_with("spell scroll"):
		return false
	if category.to_lower() in ["potion", "scroll", "ammunition"]:
		return true
	if _consumable_rx == null:
		_consumable_rx = RegEx.create_from_string("(?i)^(potion|oil|philter|elixir|dust|bead|ammunition|arrows?|bolts?|sling bullets?|needles?)(?=[ ,(]|$)")
	return _consumable_rx.search(name_en.strip_edges()) != null


static var _consumable_rx: RegEx


## gengap (wave 8): item names in the active language. Keeps the English name in "name_en"; "translated" is
## false when no German name is known (GenItems) — the name then stays English and the result says so.
static func _named(e: Dictionary) -> Dictionary:
	var en := str(e.get("name", ""))
	e["name_en"] = en
	e["translated"] = true
	if lang_of() == "de":
		var de := GenItems.german(en)
		e["translated"] = not de.is_empty()
		if not de.is_empty():
			e["name"] = de
	return e


## Enabled compendium sources with magic items that the GM can choose as the magic item source:
## [{id, name, system, license, count, auto (bool: part of "auto", i.e. a 5e system)}]. PF2E is never offered.
static func magic_sources() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var comp := _autoload("Compendium")
	if comp == null or not comp.has_method("sources") or not comp.has_method("search"):
		return out
	# ONE pass over the compendium index, counted per source (not one full scan per source)
	var per_source := {}
	for row: Dictionary in comp.call("search", "", ["magic_item"], 0, {}):
		var sid := str(row.get("source", ""))
		per_source[sid] = int(per_source.get(sid, 0)) + 1
	for s: Dictionary in comp.call("sources"):
		var sys := str(s.get("system", ""))
		if not bool(s.get("enabled", true)) or sys == "pf2e":
			continue
		var n := int(per_source.get(str(s.get("id", "")), 0))
		if n <= 0:
			continue
		out.append({"id": str(s["id"]), "name": str(s.get("name", s["id"])), "system": sys, "license": str(s.get("license", "")),
			"count": n, "auto": sys in MAGIC_SYSTEMS})
	return out


static func _cat_match(cat: String, cats: Array) -> bool:
	for c: Variant in cats:
		if cat.begins_with(str(c)) or str(c) == "any":
			return true
	return false


## True when "auto" draws from the compendium, i.e. an enabled 5e source has magic items (else the bundled
## SRD 5.2.1 names are used).
static func compendium_has_magic_items() -> bool:
	for s in magic_sources():
		if bool(s["auto"]):
			return true
	return false


static func _magic_line(it: Dictionary) -> String:
	var q := int(it.get("qty", 1))
	var nm := ("%s ×%d" % [it["name"], q]) if q > 1 else str(it["name"])
	return "%s (%s) — %s" % [nm, I18n.t(str(RARITY_LABELS.get(str(it["rarity"]), it["rarity"]))), gold(int(it.get("gp", magic_value(it))))]


## gengap-fix (wave 8): identity of a magic item across sources and spellings — its German name when one is
## known (bundled data: "Ammunition (+1)" and "Ammunition, +1" are the same item), else the English name.
static func item_key(e: Dictionary) -> String:
	var en := str(e.get("name_en", e.get("name", "")))
	var de := GenItems.bundled_german(en)
	return ("de:" + de) if not de.is_empty() else ("en:" + GenItems.norm(en))


## Bundled SRD 5.2.1 items of a rarity (and categories) that `pool` does not have yet (by item_key).
static func _top_up(pool: Array, rarity: String, categories: Array) -> Array:
	var have := {}
	for e: Dictionary in pool:
		have[item_key(e)] = true
	var out: Array = []
	for e: Dictionary in magic_items(rarity, categories, "srd"):
		if not have.has(item_key(e)):
			have[item_key(e)] = true
			out.append(e)
	return out


## gengap (wave 8): re-applies the current German item names (GenItems, incl. the GM's own names) to the magic
## items of a German treasure / shop result — after the GM added names in "German item names …".
static func relocalize(result: Dictionary) -> Dictionary:
	if str(result.get("lang", "")) != "de":
		return result
	var loot := LootTables.is_loot_opts(result.get("opts", {}))
	var f := get_field(result, "items" if loot else "magic")
	if f.is_empty() or not (f.get("data") is Dictionary):
		return result
	var rows: Array = (f["data"] as Dictionary).get("rows", [])
	var items: Array = []
	for it: Dictionary in rows:
		if loot and not (it.has("rarity") and it.has("source")):
			items.append(LootTables.item_line(it))
			continue
		var en := str(it.get("name_en", it.get("name", "")))
		var de := GenItems.german(en)
		it["name_en"] = en
		it["translated"] = not de.is_empty()
		it["name"] = de if not de.is_empty() else en
		items.append(LootTables.item_line(it) if loot else _magic_line(it))
	if not items.is_empty():
		f["items"] = items
	result.erase("warning")
	result.erase("untranslated")
	return _flag_untranslated(result, rows.filter(func(row: Dictionary) -> bool: return not loot or (row.has("rarity") and row.has("source"))))


## Treasure. opts: mode ("individual" | "hoard"), tier (t1..t4) or cr, count (creatures, individual mode),
## magic_source ("auto" | "srd"). Tables are OWN content (the SRD 5.2.1 has no treasure tables); coin values,
## magic item values and fallback item names follow SRD 5.2.1.
static func treasure(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	# loot tables (December 2026): rows with chance and amount instead of the tier tables
	if LootTables.is_loot_opts(opts):
		return LootTables.treasure(opts, seed_v, keep)
	var st := _begin("treasure", opts, seed_v, keep)
	var tier_key := str(opts.get("tier", ""))
	if tier_key.is_empty() and opts.has("cr"):
		tier_key = tier_for_cr(opts["cr"])
	var tier := _ttier(tier_key)
	var hoard := str(opts.get("mode", "individual")) == "hoard"
	var count := clampi(int(opts.get("count", 1)), 1, 100)
	st["known"] = _known(opts)
	# gengap (wave 8): loot of an encounter — opts.groups [{name, cr, count}]: individual treasure per creature
	# at ITS challenge tier, a hoard at the tier of the strongest creature
	var groups := _loot_groups(opts.get("groups", []))
	if not groups.is_empty():
		var top := 0.0
		count = 0
		for g: Dictionary in groups:
			top = maxf(top, cr_num(g["cr"]))
			count += int(g["count"])
		tier = _ttier(tier_for_cr(top))
		_step(st, "creatures", "Defeated", func(_r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var items: Array = []
			for g: Dictionary in groups:
				items.append(("%d × %s (%s)" % [int(g["count"]), g["name"], I18n.t("CR %s") % str(g["cr"])]) if int(g["count"]) > 1 else ("%s (%s)" % [g["name"], I18n.t("CR %s") % str(g["cr"])]))
			return {"items": items, "data": {"groups": groups}}, true)
	_step(st, "coins", "Coins", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var coins := {}
		if hoard:
			_roll_coins((tier.get("hoard", {}) as Dictionary).get("coins", {}), r, coins)
		elif not groups.is_empty():
			for g: Dictionary in groups:
				var gt := _ttier(tier_for_cr(g["cr"]))
				for _i in int(g["count"]):
					var row2: Dictionary = pick_weighted(gt.get("individual", []), r)
					_roll_coins(row2.get("coins", {}), r, coins)
		else:
			for _i in count:
				var row: Dictionary = pick_weighted(tier.get("individual", []), r)
				_roll_coins(row.get("coins", {}), r, coins)
		return {"text": coins_text(coins), "data": {"coins": coins, "gp": coins_gp(coins)}})
	if hoard:
		var hd: Dictionary = tier.get("hoard", {})
		_step(st, "valuables", "Gems & art objects", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var v: Dictionary = hd.get("valuables", {})
			var rows: Array = []
			if r.randi_range(1, 100) <= int(v.get("chance", 0)):
				var n := roll_dice(str(v.get("count", "1d4")), r)
				var bands: Array = v.get("bands", [])
				if GenLists.stamp() != 0:            # lists that are switched off or have nothing of a value
					bands = bands.filter(func(b: Array) -> bool: return GenLists.has("treasure.gems" if str(b[1]) == "gem" else "treasure.art", {}, str(int(b[0]))))
					n = n if not bands.is_empty() else 0
				var bw: Array = []
				for b: Array in bands:
					bw.append(b[2])
				# one band per hoard keeps the list readable (like a pouch of matching stones)
				var used := {}
				for _i in n:
					var b: Array = bands[weighted_index(bw, r)]
					var gp := int(b[0])
					var nm := ""
					# gengap (wave 8): no object twice in one hoard — re-draw a few times, else count it (×2)
					for _try in 6:
						nm = valuable_name(str(b[1]), gp, r)
						if not used.has(nm):
							break
					if used.has(nm):
						var prev: Dictionary = rows[int(used[nm])]
						prev["qty"] = int(prev.get("qty", 1)) + 1
						prev["gp"] = int(prev["gp"]) + gp
						continue
					used[nm] = rows.size()
					rows.append({"name": nm, "gp": gp, "type": str(b[1]), "qty": 1, "unit_gp": gp})
			var items: Array = []
			for row: Dictionary in rows:
				var q := int(row.get("qty", 1))
				items.append(("%s ×%d — %s" % [row["name"], q, gold(int(row["gp"]))]) if q > 1 else ("%s — %s" % [row["name"], gold(int(row["gp"]))]))
			return {"text": "" if not items.is_empty() else I18n.t("Nothing found"), "items": items, "data": {"rows": rows}})
		_step(st, "magic", "Magic items", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var m: Dictionary = hd.get("magic", {})
			var n := roll_dice(str(m.get("count", "1d4-1")), r)
			var rw: Dictionary = m.get("rarity", {})
			var keys := rw.keys()
			var ws: Array = []
			for k: Variant in keys:
				ws.append(rw[k])
			var rows: Array = []
			var pools := {}
			var used := {}                   # item_key -> index in rows
			var src := str(opts.get("magic_source", "auto"))
			for _i in n:
				var rar := str(keys[weighted_index(ws, r)])
				if not pools.has(rar):
					pools[rar] = magic_items(rar, [], src)
				var pool: Array = pools[rar]
				if pool.is_empty():
					continue
				# gengap (wave 8): the same item never twice in one hoard
				var free: Array = pool.filter(func(e: Dictionary) -> bool: return not used.has(item_key(e)))
				if free.is_empty() and src != "srd":
					# gengap-fix (wave 8): a compendium pool of this rarity is used up (SRD 5.2 on Open5e has one
					# common item) — top it up from the bundled SRD 5.2.1 list, without items it already has
					var extra := _top_up(pool, rar, [])
					pool.append_array(extra)
					free = extra.filter(func(e: Dictionary) -> bool: return not used.has(item_key(e)))
				if free.is_empty():
					# still nothing new: count the repeat on the existing row ("… ×2"), value summed
					var again: Dictionary = pool[r.randi_range(0, pool.size() - 1)]
					var prev: Dictionary = rows[int(used[item_key(again)])]
					prev["qty"] = int(prev.get("qty", 1)) + 1
					prev["gp"] = int(prev["gp"]) + magic_value(prev)
					continue
				var it: Dictionary = (free[r.randi_range(0, free.size() - 1)] as Dictionary).duplicate()
				used[item_key(it)] = rows.size()
				it["gp"] = magic_value(it)
				rows.append(it)
			var items: Array = []
			for it2: Dictionary in rows:
				items.append(_magic_line(it2))
			return {"text": "" if not items.is_empty() else I18n.t("Nothing found"), "items": items, "data": {"rows": rows}})
	_step(st, "total", "Total value", func(_r: RandomNumberGenerator, c: Dictionary) -> Dictionary:
		var gp := float(((c.get("coins", {}) as Dictionary).get("data", {}) as Dictionary).get("gp", 0.0))
		for k: String in ["valuables", "magic"]:
			for row: Dictionary in ((c.get(k, {}) as Dictionary).get("data", {}) as Dictionary).get("rows", []):
				gp += float(row.get("gp", 0))
		return {"text": "≈ " + gold(roundi(gp)), "data": {"gp": gp}}, true)
	var tl := loc(tier.get("label", ""))
	var title := ("%s (%s)" % [I18n.t("Treasure hoard"), tl]) if hoard else ("%s (%s)" % [I18n.t("Individual treasure"), tl] + (" × %d" % count if count > 1 else ""))
	if not groups.is_empty():
		var names: PackedStringArray = []
		for g: Dictionary in groups:
			names.append(str(g["name"]))
		var who := ", ".join(names.slice(0, 3)) + (" …" if names.size() > 3 else "")
		title = (I18n.t("Loot hoard: %s") if hoard else I18n.t("Loot: %s")) % who
	var magic_rows: Array = ((st["ctx"].get("magic", {}) as Dictionary).get("data", {}) as Dictionary).get("rows", [])
	return _flag_untranslated(_finish(st, ["creatures", "coins", "valuables", "magic", "total"], title, magic_attribution(magic_rows) if not magic_rows.is_empty() else srd_attribution("", "coins")), magic_rows)


## A gem ("Agate (polished)") or an art object of this value in gold pieces.
static func valuable_name(kind: String, gp: int, r: RandomNumberGenerator) -> String:
	if kind != "gem":
		return loc(_must("treasure.art", r, {}, str(gp)))
	var g := loc(_must("treasure.gems", r, {}, str(gp)))
	var form := loc(GenLists.draw("treasure.gem_forms", r))
	return g if form.is_empty() else "%s (%s)" % [g, form]


## gengap (wave 8): cleaned encounter groups for loot: [{name, cr (String), count}] (count ≥ 1, unnamed → "?").
## Accepts EncounterGen groups, Model.encounter_entry() dicts and plain {name, cr, count}.
static func _loot_groups(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for g: Variant in raw:
		if not (g is Dictionary):
			continue
		var d: Dictionary = g
		var n := maxi(1, int(d.get("count", d.get("qty", 1))))
		out.append({"name": str(d.get("name", "?")), "cr": str(d.get("cr", "0")), "count": n})
	return out


## Challenge rating as a number: "1/4" → 0.25, "5" → 5.0, junk → 0.
static func cr_num(cr: Variant) -> float:
	var s := str(cr).strip_edges()
	if s.contains("/"):
		var p := s.split("/")
		return float(p[0]) / maxf(1.0, float(p[1]))
	return float(s) if s.is_valid_float() else 0.0


## gengap (wave 8): a German result whose magic items include names without a German name gets a warning
## (shown under the card title) and "untranslated" = [English names].
static func _flag_untranslated(result: Dictionary, magic_rows: Array) -> Dictionary:
	var missing := GenItems.untranslated(magic_rows)
	if not missing.is_empty() and str(result.get("lang", "")) == "de":
		result["untranslated"] = Array(missing)
		result["warning"] = I18n.t("%d item names have no German name yet and are shown in English. Add your own under “German item names …”.") % missing.size()
	return result

# ================================================================ shops

static func shop_kinds() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k: Dictionary in data("shop").get("kinds", []):
		out.append({"key": str(k["key"]), "label": loc(k["label"])})
	return out


static func settlements() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s: Dictionary in data("shop").get("settlements", []):
		out.append({"key": str(s["key"]), "label": loc(s["label"])})
	return out


static func _find_key(list: Array, key: String) -> Dictionary:
	for e: Dictionary in list:
		if str(e.get("key", "")) == key:
			return e
	return {}


## Shop inventory. opts: kind (general | weapons | armor | alchemist | magic), settlement (village | town | city).
## Prices: SRD 5.2.1 equipment prices and magic item values × the shop's price mood.
static func shop(opts: Dictionary = {}, seed_v: int = -1, keep: Dictionary = {}) -> Dictionary:
	if seed_v < 0:
		seed_v = new_seed()
	var st := _begin("shop", opts, seed_v, keep)
	var level: Dictionary = opts["level"] if opts.get("level") is Dictionary else {}      # what things cost in this place (CampaignMoney.prices)
	CampaignMoney.at_page = str(opts.get("place", ""))
	var d := data("shop")
	var settle := _find_key(d.get("settlements", []), str(opts.get("settlement", "town")))
	if settle.is_empty():
		settle = _find_key(d.get("settlements", []), "town")
	var known := _known(opts)
	st["known"] = known
	_step(st, "kind", "Shop", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var k := _find_key(d.get("kinds", []), str(opts.get("kind", "")))
		if k.is_empty():
			k = pick(d.get("kinds", []), r)
		return {"text": "%s (%s)" % [loc(k["label"]), loc(settle.get("label", ""))], "data": {"kind": str(k["key"])}})
	var kind := _find_key(d.get("kinds", []), str(((st["ctx"]["kind"] as Dictionary).get("data", {}) as Dictionary).get("kind", "general")))
	_step(st, "owner", "Shopkeeper", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var m := _mini_npc(r, {"occupation_tag": "trade"}, known)
		return {"text": _said_of("%s (%s)" % [m["name"], m["species_label"]], str(m["trait"])), "data": m})
	_step(st, "mood", "Prices", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var m: Dictionary = pick_weighted(d.get("moods", []), r)
		var here := "" if level.is_empty() or is_equal_approx(CampaignMoney.factor({"percent": level.get("percent", 100.0)}, ""), 1.0) else " · " + I18n.t("%s: prices %d %%") % [level.get("place", ""), roundi(Store.f(level["percent"]))]
		return {"text": cap_first(loc(m.get("label", ""))) + here, "data": {"factor": float(m.get("factor", 1.0))}})
	var factor := float(((st["ctx"]["mood"] as Dictionary).get("data", {}) as Dictionary).get("factor", 1.0))
	var stock_tags: Array = kind.get("tags", [])
	if not stock_tags.is_empty():       # the magic shop sells magic items only (no empty "Stock" row)
		_step(st, "stock", "Stock", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			return _shop_stock(r, kind, settle, factor, level, known))
	if kind.has("magic"):
		_step(st, "magic", "Magic items", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var cats: Array = kind.get("magic", [])
			var allowed: Dictionary = settle.get("magic", {})
			var rows: Array = []
			for rar: String in allowed:
				var rg: Array = allowed[rar]
				var n := r.randi_range(int(rg[0]), int(rg[1]))
				if cats.has("potion"):
					n = maxi(n, 1) if rar == "common" else n
				var src := str(opts.get("magic_source", "auto"))
				var pool: Array = magic_items(rar, [] if cats.has("any") else cats, src)
				_shuffle(pool, r)
				if n > pool.size() and src != "srd":
					# gengap-fix (wave 8): a small compendium pool is topped up from the bundled SRD 5.2.1 list
					var extra := _top_up(pool, rar, [] if cats.has("any") else cats)
					_shuffle(extra, r)
					pool.append_array(extra)
				for i in mini(n, pool.size()):
					var it: Dictionary = pool[i].duplicate()
					it["gp"] = maxi(1, roundi(magic_value(it) * factor * CampaignMoney.factor(level, [it.get("name", ""), it.get("name_en", "")])))
					rows.append(it)
			var items: Array = []
			for it2: Dictionary in rows:
				items.append(_magic_line(it2))
			return {"text": "" if not items.is_empty() else I18n.t("Nothing in stock"), "items": items, "data": {"rows": rows}})
	var title := loc(kind.get("label", ""))
	var owner_name := str((((st["ctx"]["owner"] as Dictionary).get("data", {})) as Dictionary).get("name", ""))
	if not owner_name.is_empty():
		title = "%s – %s" % [title, owner_name]
	var magic_rows: Array = ((st["ctx"].get("magic", {}) as Dictionary).get("data", {}) as Dictionary).get("rows", [])
	CampaignMoney.at_page = ""
	return _flag_untranslated(_finish(st, ["kind", "owner", "mood", "stock", "magic"], title, magic_attribution(magic_rows) if not magic_rows.is_empty() else srd_attribution("", "prices")), magic_rows)


static func _shop_stock(r: RandomNumberGenerator, kind: Dictionary, settle: Dictionary, factor: float, level: Dictionary = {}, known: Dictionary = {}) -> Dictionary:
	var pool := GenLists.many("shop.items", r, known, kind.get("tags", []))
	var cr: Array = kind.get("count", [0, 0])
	var n := mini(pool.size(), roundi(r.randi_range(int(cr[0]), int(cr[1])) * float(settle.get("stock", 1.0))))
	var rows: Array = []
	for i in n:
		var it: Array = pool[i]
		var qty := r.randi_range(1, 3) if str(it[3]) in ["weapon", "armor"] else r.randi_range(1, 8)
		rows.append({"name": loc([it[0], it[1]]), "cp": round_price(float(it[2]) * factor * CampaignMoney.factor(level, [it[0], it[1]])), "qty": qty})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	var items: Array = []
	for row: Dictionary in rows:
		items.append("%s — %s (×%d)" % [row["name"], price(int(row["cp"])), row["qty"]])
	return {"text": "" if not items.is_empty() else I18n.t("Nothing in stock"), "items": items, "data": {"rows": rows}}
