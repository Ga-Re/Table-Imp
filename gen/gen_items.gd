class_name GenItems
extends RefCounted
## German names of magic items (gengap, wave 8).
##
## Generated results are written in the language active at generation time; magic item names come from the
## bundled SRD 5.2.1 list or from compendium sources, which are English. In German they are localised here:
##   1. the GM's own names (workspace file gen/item_names.json {"de": {"English name": "German name"}})
##   2. the bundled list: res://assets/data/generators/srd_magic_items.json "de" (this app's own wording of every SRD 5.2.1 name)
##   3. res://assets/data/generators/item_names_de.json "names": other spellings used by compendium sources (SRD 5.1 / 2014 …)
##   4. patterns: "+1 Weapon" / "Weapon, +1" / "Weapon (+1)", "Spell Scroll (3rd Level)", and
##      "<known name> (<variant>)" with the variant word list ("Armor of Resistance (Fire)" → "… (Feuer)")
##      gengap-fix: per-weapon / per-armour spellings with the SRD weapon & armour names ("bases" in
##      item_names_de.json): "Longsword (+1)", "Defender (Glaive)", "Vicious Rapier" → "Grausames Rapier",
##      "Vorpal Glaive" → "Vorpal-Glefe", "Flame Tongue Rapier" → "Flammenzunge (Rapier)", "Longsword of
##      Wounding" → "Langschwert des Verwundens", "Ammunition of Dragon Slaying" → "Tödliche Munition (Drachen)",
##      giant kinds of "… Giant Strength" items ("(Fire)" → "(Feuerriese)").
## A name none of these know stays English (honest: there is no machine-readable German SRD); the Treasure and
## Shop tabs say how many names are affected and offer "German item names …" to add own names (GenItemNamesDialog).

const OVERRIDES_FILE := "item_names.json"

static var _table: Dictionary = {}          # normalised English name -> German (bundled)
static var _variants: Dictionary = {}       # normalised variant word -> German
# gengap-fix (wave 8): per-weapon / per-armour spellings of compendium sources (SRD 5.2 on Open5e:
# "Longsword (+1)", "Vicious Rapier", "Defender (Glaive)", "Longsword of Wounding", "Ammunition of Dragon Slaying")
static var _bases: Dictionary = {}          # normalised weapon / armour name -> [German, gender "m"|"f"|"n"|"pl"]
static var _base_keys: Array = []           # _bases keys, longest first (suffix / prefix matching)
static var _prefixes: Dictionary = {}       # "vicious" -> {adj: "Grausam"} | {compound: "Vorpal"}
static var _of_suffixes: Dictionary = {}    # "wounding" -> "des Verwundens"
static var _creatures: Dictionary = {}      # "dragon" -> "Drachen"
static var _giants: Dictionary = {}         # "fire" -> "Feuerriese" (variants of a "… Giant Strength" item)
static var _bundled_by_de: Dictionary = {}  # German name of a bundled SRD item -> its record (srd_record)
static var _bundled_by_en: Dictionary = {}  # normalised English name of a bundled SRD item -> its record
static var _record_cache: Dictionary = {}   # normalised name -> srd_record result (bundled data only)
static var _overrides: Dictionary = {}      # normalised English name -> German (GM's own)
static var _overrides_raw: Dictionary = {}  # English name (as typed) -> German
static var _overrides_path := ""


## Display name of an item in `lang` ("" = active UI language): German when known, else the English name.
static func localize(name_en: String, lang: String = "") -> String:
	if GenEngine.lang_of(lang) != "de":
		return name_en
	var de := german(name_en)
	return de if not de.is_empty() else name_en


## True when `name_en` has a German name (bundled, pattern or the GM's own).
static func has_german(name_en: String) -> bool:
	return not german(name_en).is_empty()


## German name of an English item name, "" when unknown.
static func german(name_en: String) -> String:
	return _german(name_en, true)


## own = false ignores the GM's own names (bundled data and patterns only).
static func _german(name_en: String, own: bool) -> String:
	var name := name_en.strip_edges()
	if name.is_empty():
		return ""
	_load()
	var key := norm(name)
	if own and _overrides.has(key):
		return str(_overrides[key])
	if _table.has(key):
		return str(_table[key])
	return _pattern(name, own)


## German name of a magic item OR of a plain SRD weapon / armour ("Longsword" → "Langschwert"), "" unknown.
static func _thing(name: String, own: bool) -> String:
	var g := _german(name, own)
	if not g.is_empty():
		return g
	var b: Array = _bases.get(norm(name), [])
	return str(b[0]) if not b.is_empty() else ""


## gengap-fix (wave 8): the bundled SRD 5.2.1 record of a magic item name — the same item (exact English name,
## or another spelling with the same German name: "Ammunition (+3)" = "Ammunition, +3") or, failing that, its
## base item ("Ammunition of Dragon Slaying" → "Ammunition of Slaying", "Elemental Gem (Blue Sapphire)" →
## "Elemental Gem"). A copy with "exact" (bool: the same item, not only the base); {} when unknown.
## The generators take consumable and value_gp from it for compendium items.
static func srd_record(name_en: String) -> Dictionary:
	_load()
	var key := norm(name_en)
	if key.is_empty():
		return {}
	if not _record_cache.has(key):
		_record_cache[key] = _find_record(name_en, key)
	return (_record_cache[key] as Dictionary).duplicate()


static func _find_record(name_en: String, key: String) -> Dictionary:
	if _bundled_by_en.has(key):
		var r0: Dictionary = (_bundled_by_en[key] as Dictionary).duplicate()
		r0["exact"] = true
		return r0
	var de := _german(name_en, false)
	if de.is_empty():
		return {}
	if _bundled_by_de.has(de):
		var r1: Dictionary = (_bundled_by_de[de] as Dictionary).duplicate()
		r1["exact"] = true
		return r1
	var m := _rx("^(.+?)\\s*\\([^()]+\\)$").search(de)
	if m != null and _bundled_by_de.has(m.get_string(1)):
		var r2: Dictionary = (_bundled_by_de[m.get_string(1)] as Dictionary).duplicate()
		r2["exact"] = false
		return r2
	return {}


## Lower case, typographic apostrophes straightened, whitespace collapsed.
static func norm(s: String) -> String:
	var t := s.strip_edges().to_lower().replace("’", "'").replace("‘", "'")
	while t.contains("  "):
		t = t.replace("  ", " ")
	return t


static func _pattern(name: String, own: bool = true) -> String:
	var m: RegExMatch
	# "+1 Weapon" / "+1 Longsword"
	m = _rx("^\\+(\\d)\\s+(.+)$").search(name)
	if m != null:
		var base := _thing(m.get_string(2), own)
		return "" if base.is_empty() else "%s, +%s" % [base, m.get_string(1)]
	# "Weapon, +1" / "Weapon +1" / "Weapon (+1)" / "Longsword (+1)"
	m = _rx("^(.+?),?\\s*\\(?\\+(\\d)\\)?$").search(name)
	if m != null:
		var base2 := _thing(m.get_string(1), own)
		return "" if base2.is_empty() else "%s, +%s" % [base2, m.get_string(2)]
	# "Spell Scroll (3rd Level)" / "Spell Scroll (Level 3)" / "Spell Scroll (3rd-Level)"
	m = _rx("(?i)^spell scroll\\s*\\((?:level\\s*(\\d)|(\\d)(?:st|nd|rd|th)[ -]level)\\)$").search(name)
	if m != null:
		var lvl := m.get_string(1) if not m.get_string(1).is_empty() else m.get_string(2)
		return "Zauberschriftrolle (Grad %s)" % lvl  # i18n-ok
	# "Ammunition of Dragon Slaying" / "Arrow of Undead Slaying" → "Tödliche Munition (Drachen)"
	m = _rx("(?i)^(ammunition|arrows?|bolts?) of (.+) slaying$").search(name)
	if m != null:
		var what := "Arrow" if m.get_string(1).to_lower().begins_with("arrow") else "Ammunition"
		var base_s := _german("%s of Slaying" % what, own)
		var c := str(_creatures.get(norm(m.get_string(2)), ""))
		if c.is_empty():
			c = _variant(m.get_string(2), "")
		return "" if base_s.is_empty() or c.is_empty() else "%s (%s)" % [base_s, c]
	# "<known> (<variant>)" or "<known>, <variant>" — the variant may be a weapon / armour ("Defender (Glaive)")
	m = _rx("^(.+?)\\s*\\(([^()]+)\\)$").search(name)
	if m == null:
		m = _rx("^(.+?),\\s*([^,]+)$").search(name)
	if m != null:
		var base3 := _german(m.get_string(1), own)
		var v := _variant(m.get_string(2), m.get_string(1))
		if not base3.is_empty() and not v.is_empty():
			return "%s (%s)" % [base3, v]
	var key := norm(name)
	# "<weapon / armour> of <quality>": "Longsword of Wounding" → "Langschwert des Verwundens"
	for b: String in _base_keys:
		if key.begins_with(b + " of "):
			var suffix := str(_of_suffixes.get(key.substr(b.length() + 4), ""))
			if not suffix.is_empty():
				return "%s %s" % [_bases[b][0], suffix]
			break
	# "<prefix> <weapon / armour>": "Vicious Rapier" → "Grausames Rapier", "Vorpal Glaive" → "Vorpal-Glefe",
	# "Flame Tongue Rapier" → "Flammenzunge (Rapier)"
	for b2: String in _base_keys:
		if key.ends_with(" " + b2) and key.length() > b2.length() + 1:
			var pre := name.strip_edges().left(name.strip_edges().length() - b2.length()).strip_edges()
			var base_de := str(_bases[b2][0])
			var rule: Dictionary = _prefixes.get(norm(pre), {})
			if rule.has("adj"):
				return "%s %s" % [_decline(str(rule["adj"]), str(_bases[b2][1])), base_de]
			if rule.has("compound"):
				return "%s-%s" % [rule["compound"], base_de]
			for cand: String in [pre, pre + " Weapon", pre + " Sword", pre + " Axe", pre + " Armor"]:
				var item := _german(cand, own)
				if not item.is_empty():
					return "%s (%s)" % [item, base_de]
			break
	return ""


## Strong adjective ending before a noun without article: m "-er", f / plural "-e", n "-es".
static func _decline(adj: String, gender: String) -> String:
	match gender:
		"m":
			return adj + "er"
		"n":
			return adj + "es"
	return adj + "e"


## German variant word(s): "Fire" → "Feuer", "Red" → "Rot", "Acid or Cold" → "Säure oder Kälte", a weapon or
## armour ("Glaive" → "Glefe"). Of a "… Giant Strength" item the giant kinds: "Fire" → "Feuerriese".
static func _variant(v: String, base_en: String = "") -> String:
	_load()
	var key := norm(v)
	var giant := norm(base_en).contains("giant")
	if giant and _giants.has(key):
		return str(_giants[key])
	if _variants.has(key):
		return str(_variants[key])
	if _bases.has(key):
		return str(_bases[key][0])
	var parts := key.split(" or ")
	if parts.size() > 1:
		var out: PackedStringArray = []
		for p in parts:
			var one := _variant(p.strip_edges(), base_en)
			if one.is_empty():
				return ""
			out.append(one)
		return " oder ".join(out)  # i18n-ok
	return ""


static var _rx_cache: Dictionary = {}


static func _rx(p: String) -> RegEx:
	if not _rx_cache.has(p):
		_rx_cache[p] = RegEx.create_from_string(p)
	return _rx_cache[p]


static func _load() -> void:
	if _table.is_empty():
		for it: Dictionary in GenEngine.data("srd_magic_items").get("items", []):
			if it.has("de"):
				_table[norm(str(it["name"]))] = str(it["de"])
		var extra := GenEngine.data("item_names_de")
		var names: Dictionary = extra.get("names", {})
		for k: String in names:
			if not _table.has(norm(k)):
				_table[norm(k)] = str(names[k])
		var vars: Dictionary = extra.get("variants", {})
		for k: String in vars:
			_variants[norm(k)] = str(vars[k])
		var bases: Dictionary = extra.get("bases", {})
		for k: String in bases:
			var b: Variant = bases[k]
			if b is Array and (b as Array).size() >= 2:
				_bases[norm(k)] = [str(b[0]), str(b[1])]
		_base_keys = _bases.keys()
		_base_keys.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
		for k: String in extra.get("prefixes", {}):
			_prefixes[norm(k)] = extra["prefixes"][k]
		for k: String in extra.get("of_suffixes", {}):
			_of_suffixes[norm(k)] = str(extra["of_suffixes"][k])
		for k: String in extra.get("creature_types", {}):
			_creatures[norm(k)] = str(extra["creature_types"][k])
		for k: String in extra.get("giant_variants", {}):
			_giants[norm(k)] = str(extra["giant_variants"][k])
		for it: Dictionary in GenEngine.data("srd_magic_items").get("items", []):
			_bundled_by_en[norm(str(it["name"]))] = it
			if it.has("de"):
				_bundled_by_de[str(it["de"])] = it
	var path := overrides_path()
	if path != _overrides_path:
		_overrides_path = path
		_read_overrides()


# ================================================================ the GM's own names

## Absolute path of the workspace file with the GM's own German item names.
static func overrides_path() -> String:
	var app := GenEngine._autoload("App")
	if app == null:
		return ""
	return str(app.call("ws", "gen", OVERRIDES_FILE))


static func _read_overrides() -> void:
	_overrides.clear()
	_overrides_raw.clear()
	if _overrides_path.is_empty() or not FileAccess.file_exists(_overrides_path):
		return
	var d: Variant = Store.read_json(_overrides_path, {})
	if not (d is Dictionary):
		return
	var de: Variant = (d as Dictionary).get("de", {})
	if de is Dictionary:
		for k: Variant in de:
			var v := str((de as Dictionary)[k]).strip_edges()
			if not v.is_empty():
				_overrides_raw[str(k)] = v
				_overrides[norm(str(k))] = v


## The GM's own names {English: German}.
static func overrides() -> Dictionary:
	_load()
	return _overrides_raw.duplicate()


## Does the item have a German name of the GM's own?
static func has_own(name_en: String) -> bool:
	_load()
	return _overrides.has(norm(name_en))


## Set (or with "" remove) the GM's own German name of an item. Saved at once.
static func set_override(name_en: String, de: String) -> void:
	_load()
	var n := name_en.strip_edges()
	if n.is_empty():
		return
	for k: String in _overrides_raw.keys():
		if norm(k) == norm(n):
			_overrides_raw.erase(k)
	if not de.strip_edges().is_empty():
		_overrides_raw[n] = de.strip_edges()
	_overrides.clear()
	for k: String in _overrides_raw:
		_overrides[norm(k)] = _overrides_raw[k]
	if not _overrides_path.is_empty():
		Store.write_json(_overrides_path, {"de": _overrides_raw})


## German name from the bundled data or patterns only (ignores the GM's own names) — "" when unknown.
static func bundled_german(name_en: String) -> String:
	return _german(name_en, false)


## Every magic item name the generators can draw: the bundled SRD list plus the magic items of enabled
## compendium sources of a 5e system. [{name, source ("srd" | source id), german ("" unknown), own (bool)}],
## sorted by name. One compendium pass (call on user action, e.g. when the names dialog opens).
static func known_names() -> Array[Dictionary]:
	_load()
	var seen := {}
	var out: Array[Dictionary] = []
	for it: Dictionary in GenEngine.data("srd_magic_items").get("items", []):
		_add_known(out, seen, str(it["name"]), "srd")
	var comp := GenEngine._autoload("Compendium")
	if comp != null and comp.has_method("search"):
		for row: Dictionary in comp.call("search", "", ["magic_item"], 0, {}):
			if str(row.get("system", "")) in GenEngine.MAGIC_SYSTEMS:
				_add_known(out, seen, str(row.get("name_en", row.get("name", ""))), str(row.get("source", "")))   # English: translation packs aside
	for k: String in _overrides_raw:
		_add_known(out, seen, k, "own")
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func _add_known(out: Array[Dictionary], seen: Dictionary, name: String, source: String) -> void:
	var key := norm(name)
	if key.is_empty() or seen.has(key):
		return
	seen[key] = true
	out.append({"name": name.strip_edges(), "source": source, "german": german(name), "own": _overrides.has(key)})


## Names of `rows` (magic item rows with "name_en") that have no German name.
static func untranslated(rows: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for r: Variant in rows:
		if r is Dictionary and not bool((r as Dictionary).get("translated", true)):
			var n := str((r as Dictionary).get("name_en", (r as Dictionary).get("name", "")))
			if not out.has(n):
				out.append(n)
	return out


## Forget cached data (tests; after the workspace changed).
static func reset() -> void:
	_table.clear()
	_variants.clear()
	_bases.clear()
	_base_keys.clear()
	_prefixes.clear()
	_of_suffixes.clear()
	_creatures.clear()
	_giants.clear()
	_bundled_by_de.clear()
	_bundled_by_en.clear()
	_record_cache.clear()
	_overrides.clear()
	_overrides_raw.clear()
	_overrides_path = ""
