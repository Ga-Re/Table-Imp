class_name SheetDoc
extends RefCounted
## The structured character sheet: the `sheet` key of a character document (version 1) and its overrides.
##
## A character file keeps every flat key it always had. Two groups:
##   * STATE_KEYS are authoritative and flat (hp, conditions, purses …); the sheet AND other modules write them.
##   * PROJECTION_KEYS are computed (rules engine, or overrides in free mode) and written by SheetProject only.
## `sheet` holds the structured data (classes, choices, items, spells …). It stays {} until SheetMigrate.ensure fills it;
## an empty sheet never gets fake defaults.
##
## Overrides (`sheet.overrides[key]`): {value, rule, origin, mode, note, at, default?}
##   value   own value (number or text)
##   rule    computed value when the override was created / last confirmed
##   origin  "import" (migration) | "foreign" (another writer changed a projection key) | "manual" (typed in free mode)
##   mode    "offset" (numbers: effective = r + value − rule, follows the rules) | "pin" (effective = value)
##   default import only: the old value was the old factory default (FACTORY_DEFAULTS), probably never typed
## With the helper ON, import/foreign pins are released as soon as their computed value moves; import offsets of the
## migration are released when a new source counts for their value (release_pins).
##
## Units: speed and darkvision_ft in feet; the flat `darkvision` key is in grid cells (SheetProject converts).
## Pure and static; no autoload writes. Comparisons go through same(): JSON numbers come back as float.

const VERSION := 1
const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
## Override keys without a prefix. Prefixed keys: "ability.<a>" (score), "save.<a>" (bonus), "skill.<s>" (bonus).
const OVERRIDABLE: Array[String] = ["ac", "hp_max", "init", "speed", "passive_perception", "spell_dc", "spell_attack", "darkvision_ft",
	"size", "level", "pb", "languages_text", "class_text", "subclass_text", "species_text", "background_text"]
const PREFIXES: Array[String] = ["ability.", "save.", "skill."]
## Override keys holding text (always pins).
const TEXT_KEYS: Array[String] = ["size", "languages_text", "class_text", "subclass_text", "species_text", "background_text"]
## The identity names (species, class, subclass, background). An EMPTY own text of these is no own value: it never hides
## the name the sheet knows (effective), and normalize drops it (older migrations pinned the empty old texts).
const NAME_KEYS: Array[String] = ["class_text", "subclass_text", "species_text", "background_text"]
## Old Model.character() values: an imported value equal to these was probably never typed (override flag "default").
const FACTORY_DEFAULTS := {"ac": 10, "hp_max": 10, "speed": 30, "init": 0, "passive_perception": 10, "spell_dc": 0, "darkvision_ft": 0}
const STATE_KEYS: Array[String] = ["hp", "hp_temp", "conditions", "death_saves", "purses", "ammo", "rations", "notes", "status", "player_id",
	"portrait_asset", "token_asset", "token_size", "token_crop", "light", "vision_range", "name", "alignment", "deity"]
const PROJECTION_KEYS: Array[String] = ["abilities", "level", "class_name", "subclass", "species", "background", "ac", "hp_max", "init_bonus",
	"speed", "passive_perception", "spell_save_dc", "darkvision", "save_proficiencies", "languages"]
## Override key -> flat projection key (sheet.proj fallback, foreign edits). darkvision_ft <-> darkvision converts ft <-> cells.
const PROJ_OF := {"ac": "ac", "hp_max": "hp_max", "init": "init_bonus", "speed": "speed", "passive_perception": "passive_perception",
	"spell_dc": "spell_save_dc", "darkvision_ft": "darkvision", "level": "level", "class_text": "class_name", "subclass_text": "subclass",
	"species_text": "species", "background_text": "background", "languages_text": "languages"}
const ORIGINS: Array[String] = ["import", "foreign", "manual"]
const MODES: Array[String] = ["offset", "pin"]
const FT_PER_CELL := 5.0
const _UID_CHARS := "0123456789abcdefghijklmnopqrstuvwxyz"


## A complete `sheet` value (version 1) with every key at its default.
static func empty(rules_id: String, template_id: String, helper: bool) -> Dictionary:
	return {
		"v": VERSION,
		"rules": rules_id,                 # RuleSet id; kept even when that rules package is not installed
		"rules_version": "",               # rules package version last derived with
		"template": template_id,
		"template_version": "",            # template version last applied ("" = none yet)
		"helper": helper,                  # rules helper on/off
		"rev": 0,                          # +1 on every save through the session/service
		"proj": {},                        # last projected values {PROJECTION_KEY: value} (SheetProject only)
		"legacy_until": 0,                 # migrated: choice points at character level <= this are "taken before the sheet existed"
		"swaps": {},                       # spell replacement budget per class
		"abilities_base": {"str": 8, "dex": 8, "con": 8, "int": 8, "wis": 8, "cha": 8},
		"abilities_method": "manual",      # standard | point_buy | roll | manual | legacy
		"abilities_rolls": [],
		"abilities_final": false,          # migrated: abilities_base already contains every bonus
		"species": {"ref": "", "name": "", "lineage": "", "size": ""},
		"background": {"ref": "", "name": "", "asi": {}},
		"levels": [],                      # index i = character level i+1: {class, hp, hp_how first|avg|roll|max|manual|legacy}
		"subclasses": {},
		"classes_free": [],                # [{name, level}]
		"choices": {},
		"feats": [],
		"asi": [],
		"profs_extra": {"skills": {}, "saves": [], "armor": [], "weapons": [], "tools": [], "languages": []},
		"profs_removed": {"saves": []},
		"spells": [],
		"slots_used": {},
		"pact_used": 0,
		"hit_dice_spent": {},
		"resources": {},
		"items": [],
		"attacks_extra": [],
		"inspiration": false,
		"xp": 0,
		"text": {"appearance": "", "backstory": "", "personality": "", "ideals": "", "bonds": "", "flaws": "", "allies": "", "other": ""},
		"custom": {},
		"overrides": {},
		"mapped": {},
	}


## True when the character has a structured sheet (sheet.v >= 1).
static func has_sheet(doc: Dictionary) -> bool:
	var sh: Variant = doc.get("sheet")
	return sh is Dictionary and Store.i((sh as Dictionary).get("v"), 0) >= 1


## doc.sheet with every missing key filled and the types fixed (in place). Without a sheet: a detached default value
## (nothing is written into the document).
static func sheet(doc: Dictionary) -> Dictionary:
	if not has_sheet(doc):
		return empty("", "", false)
	var sh: Dictionary = doc["sheet"]
	Model.fill(sh, empty(str(sh.get("rules", "")), str(sh.get("template", "")), bool(sh.get("helper", false))))
	normalize(doc)
	return sh


## Types after a JSON load: numbers that are counts or scores become ints again. Unknown keys are kept untouched.
static func normalize(doc: Dictionary) -> void:
	var sh: Variant = doc.get("sheet")
	if not (sh is Dictionary):
		return
	var s: Dictionary = sh
	for k: String in ["v", "rev", "legacy_until", "pact_used", "xp"]:
		if s.has(k):
			s[k] = Store.i(s[k])
	for k: String in ["helper", "inspiration", "abilities_final"]:
		if s.has(k):
			s[k] = _bool(s[k])
	if s.get("abilities_base") is Dictionary:
		_ints_in(s["abilities_base"])
	if s.get("abilities_rolls") is Array:
		for r: Variant in s["abilities_rolls"]:
			if r is Array:
				_ints_arr(r)
	if s.get("background") is Dictionary and (s["background"] as Dictionary).get("asi") is Dictionary:
		_ints_in(s["background"]["asi"])
	for key: String in ["slots_used", "hit_dice_spent"]:
		if s.get(key) is Dictionary:
			_ints_in(s[key])
	if s.get("levels") is Array:
		for l: Variant in s["levels"]:
			if l is Dictionary and (l as Dictionary).has("hp"):
				l["hp"] = Store.i(l["hp"])
	if s.get("classes_free") is Array:
		for c: Variant in s["classes_free"]:
			if c is Dictionary and (c as Dictionary).has("level"):
				c["level"] = Store.i(c["level"])
	if s.get("asi") is Array:
		for a: Variant in s["asi"]:
			if a is Dictionary:
				if (a as Dictionary).has("at"):
					a["at"] = Store.i(a["at"])
				if (a as Dictionary).get("inc") is Dictionary:
					_ints_in(a["inc"])
	if s.get("resources") is Dictionary:
		for id: Variant in s["resources"]:
			var r: Variant = s["resources"][id]
			if r is Dictionary and (r as Dictionary).has("used"):
				r["used"] = Store.i(r["used"])
	if s.get("swaps") is Dictionary:
		for c: Variant in s["swaps"]:
			if s["swaps"][c] is Dictionary:
				_ints_in(s["swaps"][c])
	if s.get("items") is Array:
		for it: Variant in s["items"]:
			if not (it is Dictionary):
				continue
			var item: Dictionary = it
			for k: String in ["qty", "plus"]:
				if item.has(k):
					item[k] = Store.i(item[k])
			for k: String in ["equipped", "attuned"]:
				if item.has(k):
					item[k] = _bool(item[k])
			if item.has("weight"):
				item["weight"] = Store.f(item["weight"])
			if item.get("charges") is Dictionary:
				_ints_in(item["charges"])
	if s.get("overrides") is Dictionary:
		for key: Variant in (s["overrides"] as Dictionary).keys():
			if is_empty_name(str(key), s["overrides"][key]):
				(s["overrides"] as Dictionary).erase(key)
		for key: Variant in s["overrides"]:
			var o: Variant = s["overrides"][key]
			if not (o is Dictionary):
				continue
			for f: String in ["value", "rule"]:
				if (o as Dictionary).get(f) is float and not (str(key) in TEXT_KEYS):
					o[f] = _num(o[f])
			if (o as Dictionary).has("at"):
				o["at"] = Store.i(o["at"])
	if s.get("proj") is Dictionary:
		var p: Dictionary = s["proj"]
		for k: String in ["level", "ac", "hp_max", "init_bonus", "speed", "passive_perception", "spell_save_dc"]:
			if p.get(k) is float:
				p[k] = Store.i(p[k])
		if p.has("darkvision"):
			p["darkvision"] = Store.f(p["darkvision"])
		if p.get("abilities") is Dictionary:
			_ints_in(p["abilities"])
	if s.get("mapped") is Dictionary and (s["mapped"] as Dictionary).has("at"):
		s["mapped"]["at"] = Store.i(s["mapped"]["at"])


## {class key: level} from sheet.levels (rules classes, by slug) and sheet.classes_free (free names, lower case).
## {} when the character has no sheet (SaveBonus then parses class_name as before).
static func class_levels(doc: Dictionary) -> Dictionary:
	var out := {}
	if not has_sheet(doc):
		return out
	var sh: Dictionary = doc["sheet"]
	if sh.get("levels") is Array:
		for l: Variant in sh["levels"]:
			if l is Dictionary:
				var c := str((l as Dictionary).get("class", "")).strip_edges()
				if not c.is_empty():
					out[c] = int(out.get(c, 0)) + 1
	if sh.get("classes_free") is Array:
		for c: Variant in sh["classes_free"]:
			if c is Dictionary:
				var n := str((c as Dictionary).get("name", "")).strip_edges().to_lower()
				if not n.is_empty():
					out[n] = maxi(int(out.get(n, 0)), Store.i((c as Dictionary).get("level"), 0))
	return out


## Display text of a class list [{name, level}]: one class -> "Kämpfer"; several -> "Kämpfer 3 / Magier 2". # i18n-ok
static func class_text(classes: Array) -> String:
	var names: Array[String] = []
	var parts: Array[String] = []
	for c: Variant in classes:
		if not (c is Dictionary):
			continue
		var n := str((c as Dictionary).get("name", "")).strip_edges()
		if n.is_empty():
			n = str((c as Dictionary).get("slug", "")).strip_edges()
		if n.is_empty():
			continue
		names.append(n)
		parts.append("%s %d" % [n, Store.i((c as Dictionary).get("level"), 0)])
	if names.size() == 1:
		return names[0]
	return " / ".join(parts)


## The computed (rules) value of an override key in `derived` (CharCalc.derive output), or null when the derive could not
## compute it (key absent, e.g. free derive with rs == null).
static func computed(derived: Dictionary, key: String) -> Variant:
	match key:
		"ac":
			return _num(dig(derived, ["ac", "value"]))
		"hp_max":
			return _num(dig(derived, ["hp_max", "value"]))
		"init":
			return _num(dig(derived, ["init", "bonus"]))
		"speed":
			return _num(dig(derived, ["speed", "walk"]))
		"passive_perception":
			return _num(dig(derived, ["passive", "perception"]))
		"spell_dc", "spell_attack", "darkvision_ft", "level", "pb":
			return _num(derived.get(key))
		"size", "class_text", "species_text", "background_text":
			var t: Variant = derived.get(key)
			if t == null and key == "class_text" and derived.get("classes") is Array and not (derived["classes"] as Array).is_empty():
				return class_text(derived["classes"])
			if t == null:
				return null
			return str(t)
		"subclass_text":
			if derived.has("subclass_text"):
				if derived["subclass_text"] == null:
					return null
				return str(derived["subclass_text"])
			if derived.get("classes") is Array:
				for c: Variant in derived["classes"]:
					if c is Dictionary and not str((c as Dictionary).get("subclass_name", "")).is_empty():
						return str(c["subclass_name"])
				return ""
			return null
		"languages_text":
			var lt: Variant = dig(derived, ["profs", "languages_text"])
			if lt == null:
				return null
			return str(lt)
	if key.begins_with("ability."):
		return _num(dig(derived, ["abilities", key.trim_prefix("ability."), "score"]))
	if key.begins_with("save."):
		return _num(dig(derived, ["saves", key.trim_prefix("save."), "bonus"]))
	if key.begins_with("skill."):
		return _num(dig(derived, ["skills", key.trim_prefix("skill."), "bonus"]))
	return null


## The value of an override key as last projected (sheet.proj), in the override's units (darkvision: ft). null = none.
static func proj_value(doc: Dictionary, key: String) -> Variant:
	var sh: Variant = doc.get("sheet")
	if not (sh is Dictionary) or not ((sh as Dictionary).get("proj") is Dictionary):
		return null
	var proj: Dictionary = sh["proj"]
	if key.begins_with("ability."):
		return _num(dig(proj, ["abilities", key.trim_prefix("ability.")]))
	if not PROJ_OF.has(key) or not proj.has(PROJ_OF[key]) or proj[PROJ_OF[key]] == null:
		return null
	var v: Variant = proj[PROJ_OF[key]]
	if key == "darkvision_ft":
		return int(round(Store.f(v) * FT_PER_CELL))
	if key in TEXT_KEYS:
		return str(v)
	return _num(v)


## Applies the overrides (offset/pin) to the computed values -> the effective values {override key: value}, also stored as
## derived["eff"]. Keys the derive could not compute fall back to sheet.proj (rules package missing, 3.6); while the rules
## package is missing (derived.rules_state "missing") sheet.proj is preferred for every projected key without an override.
static func effective(derived: Dictionary, doc: Dictionary) -> Dictionary:
	var sh: Dictionary = doc.get("sheet") if doc.get("sheet") is Dictionary else {}
	var ov: Dictionary = sh.get("overrides") if sh.get("overrides") is Dictionary else {}
	var missing := str(derived.get("rules_state", "")) == "missing"
	var keys: Array[String] = OVERRIDABLE.duplicate()
	for a: String in ABILITIES:
		keys.append("ability." + a)
		keys.append("save." + a)
	if derived.get("skills") is Dictionary:
		for s: Variant in derived["skills"]:
			keys.append("skill." + str(s))
	for k: Variant in ov:
		if not (str(k) in keys) and is_overridable(str(k)):
			keys.append(str(k))
	var eff := {}
	for key: String in keys:
		var r: Variant = computed(derived, key)
		var p: Variant = proj_value(doc, key)
		var v: Variant = null
		var o: Variant = ov.get(key)
		if o is Dictionary and not is_empty_name(key, o):
			v = _apply(o, r, p)
		elif missing and p != null:
			v = p
		elif r != null:
			v = r
		else:
			v = p
		if v != null:
			eff[key] = v
	derived["eff"] = eff
	return eff


## Creates or replaces an override. Ignored for keys outside OVERRIDABLE (warning). Text keys and non-numeric values are
## always pins. `extra` adds optional fields such as {"default": true} or {"note": "…"}.
static func set_override(doc: Dictionary, key: String, value: Variant, rule: Variant, origin: String, mode: String, extra: Dictionary = {}) -> void:
	if not is_overridable(key):
		push_warning("SheetDoc.set_override: not overridable: " + key)
		return
	if not (doc.get("sheet") is Dictionary):
		doc["sheet"] = {}
	var sh: Dictionary = doc["sheet"]
	if not (sh.get("overrides") is Dictionary):
		sh["overrides"] = {}
	var m := mode if mode in MODES else "pin"
	if key in TEXT_KEYS or not _is_num(value) or (rule != null and not _is_num(rule)):
		m = "pin"
	var rec := {"value": _plain(value, key), "rule": _plain(rule, key), "origin": origin if origin in ORIGINS else "manual", "mode": m,
		"note": "", "at": int(Time.get_unix_time_from_system())}
	for k: Variant in extra:
		rec[k] = extra[k]
	sh["overrides"][key] = rec


## Removes an override ("↺ Regelwert"). Returns true when there was one.
static func clear_override(doc: Dictionary, key: String) -> bool:
	var sh: Variant = doc.get("sheet")
	if sh is Dictionary and (sh as Dictionary).get("overrides") is Dictionary:
		return (sh["overrides"] as Dictionary).erase(key)
	return false


## Drops overrides the rules have caught up with and returns the dropped keys (for the "follows the rules now" note):
##   * helper ON: every import/foreign PIN whose computed value moved (r != rule). A pin without a rule value (created while
##     the rules could not be computed) gets the current computed value as its rule instead. A text pin whose rule names the
##     same thing in another UI language (`same_text.call(key, rule, r)` -> bool) did not move: its rule is updated.
##   * helper on or off: an import OFFSET with recorded sources (`srcs`, migration) as soon as a new source counts for the
##     value (armour put on, a feat or proficiency added) – the gap stood for exactly such things, so it must not count twice.
## Manual pins and other offsets never drop. Nothing happens while the rules package is missing (rules_state "missing").
static func release_pins(doc: Dictionary, derived: Dictionary, same_text: Callable = Callable()) -> Array[String]:
	var out: Array[String] = []
	var sh: Variant = doc.get("sheet")
	if not (sh is Dictionary) or str(derived.get("rules_state", "")) == "missing":
		return out
	if not ((sh as Dictionary).get("overrides") is Dictionary):
		return out
	var helper := _bool((sh as Dictionary).get("helper", false))
	var ov: Dictionary = sh["overrides"]
	for key: Variant in ov.keys():
		var o: Variant = ov[key]
		if not (o is Dictionary):
			continue
		var od: Dictionary = o
		if str(od.get("mode", "")) == "offset" and str(od.get("origin", "")) == "import" and od.get("srcs") is Array:
			var had: Array = od["srcs"]
			for src: String in sources(derived, str(key)):
				if not (src in had):
					ov.erase(key)
					out.append(str(key))
					break
			continue
		if not helper or str(od.get("mode", "")) != "pin" or not (str(od.get("origin", "")) in ["import", "foreign"]):
			continue
		var r: Variant = computed(derived, str(key))
		if r == null:
			continue
		if od.get("rule") == null:
			od["rule"] = r
			continue
		if not same(r, od["rule"]):
			if str(key) in TEXT_KEYS and same_text.is_valid() and bool(same_text.call(str(key), str(od["rule"]), str(r))):
				od["rule"] = r
				continue
			ov.erase(key)
			out.append(str(key))
	return out


## Override keys whose import offsets track their sources (release_pins). hp_max is left out: its gap is mostly rolled hit
## points, which no later source replaces.
const SOURCE_KEYS: Array[String] = ["ac", "init", "speed", "passive_perception", "spell_dc"]


## The sources a computed value is made of (sorted): items, feats, features, choices, proficiency ("pb", "half_prof"),
## spellcasting classes – without the parts every character has (base 10, ability modifiers, species speed). [] for keys
## outside SOURCE_KEYS.
static func sources(derived: Dictionary, key: String) -> Array:
	var parts: Variant = null
	var out: Array = []
	match key:
		"ac":
			parts = dig(derived, ["ac", "parts"])
		"init":
			parts = dig(derived, ["init", "parts"])
		"speed":
			parts = dig(derived, ["speed", "parts"])
		"passive_perception":
			parts = dig(derived, ["skills", "perception", "parts"])
		"spell_dc":
			for sc: Variant in (derived.get("spellcasting") if derived.get("spellcasting") is Array else []):
				if sc is Dictionary:
					out.append("class:" + str((sc as Dictionary).get("class", "")))
	if parts is Array:
		for p: Variant in parts:
			var src := str((p as Dictionary).get("src", "")) if p is Dictionary else ""
			if src.is_empty() or src in ["base", "mod", "dex", "con", "species", "armor_str"] or src.begins_with("exhaustion"):
				continue
			if not (src in out):
				out.append(src)
	out.sort()
	return out


## True for an override of an identity name (NAME_KEYS) whose own text is empty – no own value (see NAME_KEYS).
static func is_empty_name(key: String, o: Variant) -> bool:
	if not (key in NAME_KEYS) or not (o is Dictionary):
		return false
	var v: Variant = (o as Dictionary).get("value")
	return v == null or str(v).strip_edges().is_empty()


static func is_overridable(key: String) -> bool:
	if key in OVERRIDABLE:
		return true
	if key.begins_with("ability.") or key.begins_with("save."):
		return key.get_slice(".", 1) in ABILITIES and key.get_slice_count(".") == 2
	if key.begins_with("skill."):
		var s := key.trim_prefix("skill.")
		return not s.is_empty() and RegEx.create_from_string("^[a-z][a-z0-9_-]*$").search(s) != null
	return false


## A short id for rows inside a sheet (items "i…", attack rows "a…"): prefix + 8 random base-36 characters.
static func new_uid(prefix: String) -> String:
	var s := prefix
	for n in 8:
		s += _UID_CHARS[randi() % _UID_CHARS.length()]
	return s


## Display label of an override key (markers, issue lists). Skills are game terms of the rules data: pass `skill_name`
## (slug -> label) to name them; without it the slug is shown.
static func label(key: String, skill_name: Callable = Callable()) -> String:
	match key:
		"ac": return I18n.t("Armor class")
		"hp_max": return I18n.t("Hit point maximum")
		"init": return I18n.t("Initiative")
		"speed": return I18n.t("Speed##sheet")
		"passive_perception": return I18n.t("Passive Perception")
		"spell_dc": return I18n.t("Spell save DC")
		"spell_attack": return I18n.t("Spell attack bonus")
		"darkvision_ft": return I18n.t("Darkvision")
		"size": return I18n.t("Size")
		"level": return I18n.t("Level")
		"pb": return I18n.t("Proficiency bonus")
		"languages_text": return I18n.t("Languages")
		"class_text": return I18n.t("Class")
		"subclass_text": return I18n.t("Subclass")
		"species_text": return I18n.t("Species")
		"background_text": return I18n.t("Background")
	if key.begins_with("ability."):
		return ability_name(key.trim_prefix("ability."))
	if key.begins_with("save."):
		return I18n.tf("%s saving throw", [ability_name(key.trim_prefix("save."))])
	if key.begins_with("skill."):
		var s := key.trim_prefix("skill.")
		return str(skill_name.call(s)) if skill_name.is_valid() else s.replace("_", " ").replace("-", " ").capitalize()
	return key


static func ability_name(a: String) -> String:
	match a:
		"str": return I18n.t("Strength")
		"dex": return I18n.t("Dexterity")
		"con": return I18n.t("Constitution")
		"int": return I18n.t("Intelligence")
		"wis": return I18n.t("Wisdom")
		"cha": return I18n.t("Charisma")
	return a


## Deep equality for JSON data: ints and floats compare by value, other types must match.
static func same(a: Variant, b: Variant) -> bool:
	if _is_num(a) and _is_num(b):
		return absf(float(a) - float(b)) < 0.0001
	if (a is String or a is StringName) and (b is String or b is StringName):
		return str(a) == str(b)
	if typeof(a) != typeof(b):
		return false
	if a is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not same(da[k], db[k]):
				return false
		return true
	if a is Array:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in aa.size():
			if not same(aa[i], ab[i]):
				return false
		return true
	return a == b

# ---------------------------------------------------------------- internals

static func _apply(o: Dictionary, r: Variant, p: Variant) -> Variant:
	var value: Variant = o.get("value")
	if str(o.get("mode", "pin")) == "offset" and _is_num(value):
		if r != null and _is_num(r) and _is_num(o.get("rule")):
			return _num(float(r) + float(value) - float(o["rule"]))
		# the rules cannot be computed now: the last projected (effective) value, else the own value
		return p if p != null else _num(value)
	return value


## The value at `path` inside nested Dictionaries (null when any step is missing).
static func dig(d: Variant, path: Array) -> Variant:
	var cur: Variant = d
	for k: Variant in path:
		if not (cur is Dictionary) or not (cur as Dictionary).has(k):
			return null
		cur = cur[k]
	return cur


## int for whole numbers, float otherwise; null for non-numbers.
static func _num(v: Variant) -> Variant:
	if v is int:
		return v
	if v is float:
		return int(v) if is_equal_approx(v, roundf(v)) else v
	return null


static func _is_num(v: Variant) -> bool:
	return v is int or v is float


static func _plain(v: Variant, key: String) -> Variant:
	if key in TEXT_KEYS:
		if v == null:
			return null
		return str(v)
	if _is_num(v):
		return _num(v)
	return v


static func _bool(v: Variant) -> bool:
	if v is bool:
		return v
	if _is_num(v):
		return float(v) != 0.0
	return str(v).to_lower() == "true"


static func _ints_in(d: Dictionary) -> void:
	for k: Variant in d:
		if d[k] is float:
			d[k] = int(d[k])


static func _ints_arr(a: Array) -> void:
	for i in a.size():
		if a[i] is float:
			a[i] = int(a[i])
