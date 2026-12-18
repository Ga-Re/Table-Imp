class_name RulesSchema
extends RefCounted
## Format check of a rules package ("table-imp-rules", design 3.2). Pure and static: check(d) returns English error
## lines ([] = valid). The schema is the authority for every rules package (official, from a file, or bundled in a
## .timp package); the generator in tools/rules/ runs a Python port of the same rules before it writes.
##
## What is checked:
##   * format, format_version (newer than FORMAT_VERSION → "This rules package needs a newer Table Imp."), id, edition;
##   * limits (file size, number of classes, features, spells …, name lengths);
##   * every effect: the op is in EFFECT_OPS, its fields are well-formed, bonus/situational targets are known,
##     every `when` gate is known, every value is a value spec of the closed grammar below;
##   * internal references: features of level rows and subclasses, subclass classes and spells, list ids of choices
##     and equipment picks, equipment refs in armor/weapons/gear, background feats; every caster class has cast.swap;
##     every equip has options or groups;
##   * the optional keys of option lists (Eldritch Invocations, Metamagic): a feature's prereq {level, feature, spell,
##     cantrip} and repeatable, a choose's group / replace / grant / known / range_min, a note's spell_mod {ref, damage},
##     a spell's range_ft. They are checked only when present, so a package without them stays valid. Packages that use
##     them carry format_version 2.
##
## Value specs (no formulas, no parser): a number, a reference "@…" of the PRE-DERIVE namespace, or an object
## {ref, mul, div, add, min, max} → clamp(floor(ref * mul / div) + add, min, max). The namespace is closed:
## @pb, @level, @caster_level, @plus, @mod.<a>, @score.<a>, @class.<slug>, @class_col.<slug>.<column>. Everything else
## (@ac, @hp.max, @calc.* …) is an error, so effects can never depend on derived values (no loops).

const FORMAT := "table-imp-rules"
## 2: option lists (Eldritch Invocations, Metamagic) with prereq / repeatable / group / replace / grant / known / range_min
## and spell_mod, spells with range_ft and the damage scale "beams". An app that reads format 1 would misread them (a
## target pick as a granted spell, no prerequisites), so it refuses these packages ("needs a newer Table Imp").
const FORMAT_VERSION := 2
const MAX_BYTES := 2 * 1024 * 1024
const LIMITS := {"classes": 64, "subclasses": 256, "features": 2000, "species": 128, "backgrounds": 256, "feats": 512,
	"spells": 1000, "magic_items": 1500, "gear": 1000}
const NAME_MAX := 80
const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]

const EFFECT_OPS := ["prof", "choose", "expertise", "half_prof", "asi", "set_score", "ac_formula", "bonus", "set_min", "speed",
	"resource", "spell", "spell_list_extra", "resist", "immune", "cond_immune", "mastery", "situational", "rest_grant", "note", "flag"]
## Keys of the "flag" op (switches the derive reads; ignore_armor_str: heavy armor never lowers the speed, 2014 dwarf).
const FLAGS := ["ignore_armor_str"]
## half_prof targets: every check without proficiency (2014 Jack of All Trades, also Initiative) or only skills (2024).
const HALF_PROF_TARGETS := ["checks_unproficient", "skills_unproficient"]
## Resource resets: short (all back on a short or long rest), short_one (one back on a short rest, all on a long rest), long,
## none.
const RESETS := ["short", "short_one", "long", "none"]
## Fixed bonus targets; prefixed targets (save.<a>, check.<a>, skill.<s>, passive.<s>, speed.<mode>) are checked by pattern.
const BONUS_TARGETS := ["ac", "init", "speed", "hp_per_level", "hp_flat", "save.all", "check.all", "spell_dc", "spell_attack",
	"darkvision_ft", "carry_mult", "attack.self", "damage.self", "attack.weapon", "damage.weapon", "attack.melee", "attack.ranged",
	"damage.melee", "damage.ranged"]
## Extra targets a situational row may name (shown next to the roll, never added).
const SITUATIONAL_EXTRA := ["attack", "death", "damage", "check", "save"]
const SPEED_MODES := ["walk", "climb", "swim", "fly", "burrow"]
const WHEN_GATES := ["armor", "no_armor", "no_shield", "shield", "no_heavy_armor", "this_worn", "one_handed_melee", "ranged",
	"melee", "attuned"]
const CHOICE_KINDS := ["skill", "save", "armor", "weapon", "tool", "language", "expertise", "feat", "feature", "spell", "ability",
	"asi", "mastery", "size", "lineage", "list", "land", "item", "damage", "other"]
const PROF_KINDS := ["skill", "save", "armor", "weapon", "tool", "language"]
const SWAP_MODES := ["level_up_one", "long_rest_one", "long_rest_any", "never"]
## choose.replace: when one chosen option of the choice's group may be swapped ("level_up": one per level of its class).
const CHOICE_REPLACE := ["level_up"]
## choose.known / prereq.cantrip: a known cantrip of the owner class that deals damage ("damage") or deals damage with an
## attack roll ("attack").
const KNOWN_FILTERS := ["damage", "attack"]
const REST_GRANTS := ["inspiration"]
const VALUE_KEYS := ["ref", "mul", "div", "add", "min", "max"]
## List ids every rules package understands without a `lists` entry (RuleSet.list_values).
const BUILTIN_LISTS := ["skills", "abilities", "languages", "standard_languages", "rare_languages", "tools", "artisan_tools",
	"instruments", "gaming", "other_tools", "weapons", "martial_weapons", "simple_weapons", "mastery_weapons", "armor",
	"origin_feats", "general_feats", "fighting_style_feats", "epic_boon_feats", "feats", "proficient_skills", "sizes", "classes"]

static var _ref_re: RegEx


static func _ref_regex() -> RegEx:
	if _ref_re == null:
		_ref_re = RegEx.create_from_string(
			"^@(pb|level|caster_level|plus|(mod|score)\\.(str|dex|con|int|wis|cha)|class\\.[a-z0-9][a-z0-9-]*|class_col\\.[a-z0-9][a-z0-9-]*\\.[a-z0-9_]+)$")
	return _ref_re


## English error lines; [] = the package is valid. size_bytes: the file size when known (0 = not checked).
static func check(d: Variant, size_bytes: int = 0) -> Array[String]:
	var errs: Array[String] = []
	if not (d is Dictionary):
		errs.append("The rules package is not a JSON object.")
		return errs
	var data: Dictionary = d
	if size_bytes > MAX_BYTES:
		errs.append("The rules package is larger than 2 MB.")
	if str(data.get("format", "")) != FORMAT:
		errs.append("This is not a Table Imp rules package (format).")
		return errs
	var fv: Variant = data.get("format_version")
	if not (fv is int or fv is float) or int(fv) < 1:
		errs.append("format_version is missing.")
		return errs
	if int(fv) > FORMAT_VERSION:
		errs.append("This rules package needs a newer Table Imp.")
		return errs
	var id := str(data.get("id", ""))
	if not is_valid_id(id):
		errs.append("id must be lower-case letters, digits and '-' (at most 64 characters).")
	if not (str(data.get("edition", "")) in ["2024", "2014"]):
		errs.append("edition must be \"2024\" or \"2014\".")
	if str(data.get("version", "")).strip_edges().is_empty():
		errs.append("version is missing.")
	_check_name(data.get("title"), "title", errs, true)
	# tables must be objects when present
	for key: String in ["core", "armor", "weapons", "gear", "spells", "magic_items", "classes", "subclasses", "features", "species",
			"backgrounds", "feats", "lists", "aliases"]:
		if data.has(key) and not (data[key] is Dictionary):
			errs.append("%s must be an object." % key)
	if not errs.is_empty():
		return errs
	for key: String in LIMITS:
		if _dict(data, key).size() > int(LIMITS[key]):
			errs.append("Too many %s (at most %d)." % [key, int(LIMITS[key])])
	if not errs.is_empty():
		return errs
	_check_core(data, errs)
	_check_items(data, errs)
	_check_classes(data, errs)
	_check_subclasses(data, errs)
	_check_features(data, errs)
	_check_species(data, errs)
	_check_backgrounds(data, errs)
	_check_feats(data, errs)
	_check_spells(data, errs)
	_check_magic_items(data, errs)
	_check_lists(data, errs)
	return errs


static func is_valid_id(id: String) -> bool:
	if id.is_empty() or id.length() > 64:
		return false
	return RegEx.create_from_string("^[a-z0-9][a-z0-9-]*$").search(id) != null


## "" when v is a valid value spec, else the reason.
static func value_spec_error(v: Variant) -> String:
	if v is int or v is float:
		return ""
	if v is String:
		return "" if _ref_regex().search(v) != null else "unknown value reference %s" % v
	if v is Dictionary:
		var o: Dictionary = v
		for k: Variant in o:
			if not (str(k) in VALUE_KEYS):
				return "unknown value key %s" % str(k)
		if not o.has("ref"):
			return "value object without ref"
		var r: Variant = o["ref"]
		if not (r is int or r is float):
			if not (r is String) or _ref_regex().search(r) == null:
				return "unknown value reference %s" % str(r)
		for k: String in ["mul", "div", "add", "min", "max"]:
			if o.has(k) and o[k] != null and not (o[k] is int or o[k] is float):
				return "%s must be a number" % k
		if o.has("div") and o["div"] != null and float(o["div"]) == 0.0:
			return "div must not be 0"
		return ""
	return "a value must be a number, a reference or an object"


## True when `t` is a bonus target (situational: also the extra roll targets).
static func target_ok(t: String, situational: bool = false) -> bool:
	if t in BONUS_TARGETS:
		return true
	if situational and t in SITUATIONAL_EXTRA:
		return true
	var parts := t.split(".")
	if parts.size() != 2:
		return false
	match parts[0]:
		"save", "check":
			return parts[1] in ABILITIES or parts[1] == "all"
		"skill", "passive":
			return RegEx.create_from_string("^[a-z][a-z-]*$").search(parts[1]) != null
		"speed":
			return parts[1] in SPEED_MODES
		"attack", "damage":
			return situational and parts[1] in ["self", "weapon", "melee", "ranged", "spell"]
	return false


## Error lines of one effect (path names it in the messages). data: the whole package (list refs).
static func effect_errors(e: Variant, path: String, data: Dictionary) -> Array[String]:
	var errs: Array[String] = []
	if not (e is Dictionary):
		errs.append("%s: an effect must be an object" % path)
		return errs
	var ef: Dictionary = e
	var op := str(ef.get("op", ""))
	if not (op in EFFECT_OPS):
		errs.append("%s: unknown effect op \"%s\"" % [path, op])
		return errs
	if ef.has("when"):
		if not (ef["when"] is Array):
			errs.append("%s: when must be a list" % path)
		else:
			for g: Variant in ef["when"]:
				if not (str(g) in WHEN_GATES):
					errs.append("%s: unknown when gate \"%s\"" % [path, str(g)])
	match op:
		"prof":
			if not (str(ef.get("kind", "")) in PROF_KINDS):
				errs.append("%s: prof needs kind skill/save/armor/weapon/tool/language" % path)
			if str(ef.get("key", "")).is_empty():
				errs.append("%s: prof needs a key" % path)
		"choose":
			if str(ef.get("id", "")).is_empty():
				errs.append("%s: choose needs an id" % path)
			if not (str(ef.get("kind", "")) in CHOICE_KINDS):
				errs.append("%s: unknown choice kind \"%s\"" % [path, str(ef.get("kind", ""))])
			_value(ef.get("n", 1), path + ".n", errs)
			_from(ef.get("from", []), path + ".from", data, errs)
			if ef.has("group") and (not (ef["group"] is String) or str(ef["group"]).is_empty()):
				errs.append("%s: choose group must be a text" % path)
			if ef.has("replace") and not (str(ef["replace"]) in CHOICE_REPLACE):
				errs.append("%s: unknown choose replace \"%s\"" % [path, str(ef["replace"])])
			if ef.has("grant") and not (ef["grant"] is bool):
				errs.append("%s: choose grant must be true or false" % path)
			if ef.has("known") and not (str(ef["known"]) in KNOWN_FILTERS):
				errs.append("%s: choose known must be damage or attack" % path)
			if ef.has("range_min") and (not (ef["range_min"] is int or ef["range_min"] is float) or float(ef["range_min"]) < 0.0):
				errs.append("%s: choose range_min must be a number of feet (0 or more)" % path)
		"expertise":
			if str(ef.get("key", "")).is_empty():
				errs.append("%s: expertise needs a key" % path)
		"half_prof":
			if not (str(ef.get("target", "")) in HALF_PROF_TARGETS):
				errs.append("%s: half_prof target must be checks_unproficient or skills_unproficient" % path)
			if ef.has("abilities"):
				if not (ef["abilities"] is Array):
					errs.append("%s: half_prof abilities must be a list" % path)
				else:
					for a: Variant in ef["abilities"]:
						if not (str(a) in ABILITIES):
							errs.append("%s: half_prof ability %s" % [path, str(a)])
			if not (str(ef.get("round", "down")) in ["down", "up"]):
				errs.append("%s: half_prof round must be down or up" % path)
		"flag":
			if not (str(ef.get("key", "")) in FLAGS):
				errs.append("%s: unknown flag \"%s\"" % [path, str(ef.get("key", ""))])
		"asi":
			if ef.has("inc"):
				if not (ef["inc"] is Dictionary):
					errs.append("%s: asi inc must be an object" % path)
				else:
					for a: Variant in ef["inc"]:
						if not (str(a) in ABILITIES) or not (ef["inc"][a] is int or ef["inc"][a] is float):
							errs.append("%s: asi inc %s" % [path, str(a)])
			elif ef.get("choose") is Dictionary:
				var c: Dictionary = ef["choose"]
				_value(c.get("n", 1), path + ".choose.n", errs)
				_from(c.get("from", ABILITIES), path + ".choose.from", data, errs)
			else:
				errs.append("%s: asi needs inc or choose" % path)
			if ef.has("cap") and not (ef["cap"] is int or ef["cap"] is float):
				errs.append("%s: cap must be a number" % path)
		"set_score":
			if not (str(ef.get("ability", "")) in ABILITIES):
				errs.append("%s: set_score needs an ability" % path)
			if not (ef.get("value") is int or ef.get("value") is float):
				errs.append("%s: set_score value must be a number" % path)
		"ac_formula":
			if not (ef.get("base") is int or ef.get("base") is float):
				errs.append("%s: ac_formula needs a base number" % path)
			if ef.has("add"):
				if not (ef["add"] is Array):
					errs.append("%s: ac_formula add must be a list" % path)
				else:
					for a: Variant in ef["add"]:
						if not (str(a) in ABILITIES):
							errs.append("%s: ac_formula add %s" % [path, str(a)])
		"bonus", "set_min":
			if not target_ok(str(ef.get("target", ""))):
				errs.append("%s: unknown target \"%s\"" % [path, str(ef.get("target", ""))])
			_value(ef.get("value"), path + ".value", errs)
		"speed":
			if not (str(ef.get("mode", "")) in SPEED_MODES):
				errs.append("%s: unknown speed mode" % path)
			var sv: Variant = ef.get("value")
			if not (sv is String and (sv as String).begins_with("=") and (sv as String).substr(1) in SPEED_MODES):
				_value(sv, path + ".value", errs)
		"resource":
			if str(ef.get("id", "")).is_empty():
				errs.append("%s: resource needs an id" % path)
			_value(ef.get("max"), path + ".max", errs)
			if not (str(ef.get("reset", "long")) in RESETS):
				errs.append("%s: resource reset must be short, short_one, long or none" % path)
			if ef.has("min"):
				_value(ef["min"], path + ".min", errs)
		"spell":
			if str(ef.get("ref", "")).is_empty():
				errs.append("%s: spell needs a ref" % path)
			elif not _dict(data, "spells").is_empty() and not _dict(data, "spells").has(str(ef["ref"])):
				errs.append("%s: unknown spell \"%s\"" % [path, str(ef["ref"])])
		"spell_list_extra":
			if str(ef.get("class", "")).is_empty() or not (ef.get("refs") is Array):
				errs.append("%s: spell_list_extra needs class and refs" % path)
		"resist", "immune", "cond_immune":
			if str(ef.get("key", "")).is_empty():
				errs.append("%s: %s needs a key" % [path, op])
		"mastery":
			_value(ef.get("n"), path + ".n", errs)
		"situational":
			if not target_ok(str(ef.get("target", "")), true):
				errs.append("%s: unknown target \"%s\"" % [path, str(ef.get("target", ""))])
			_check_name(ef.get("text"), path + ".text", errs, false)
			if not (str(ef.get("adv", "")) in ["", "adv", "dis"]):
				errs.append("%s: adv must be adv, dis or empty" % path)
		"rest_grant":
			if not (str(ef.get("what", "")) in REST_GRANTS) or str(ef.get("on", "long_rest")) != "long_rest":
				errs.append("%s: rest_grant needs what inspiration and on long_rest" % path)
		"note":
			_check_name(ef.get("text"), path + ".text", errs, false)
			if ef.has("spell_mod"):
				errs.append_array(spell_mod_errors(ef["spell_mod"], path + ".spell_mod", data))
	return errs


## Error lines of a note's spell_mod {ref: spell slug | "choice:<choice id>", damage: value spec}.
static func spell_mod_errors(sm: Variant, path: String, data: Dictionary) -> Array[String]:
	var errs: Array[String] = []
	if not (sm is Dictionary) or str((sm as Dictionary).get("ref", "")).is_empty():
		errs.append("%s needs a ref" % path)
		return errs
	var d: Dictionary = sm
	var ref := str(d["ref"])
	if not ref.begins_with("choice:") and not _dict(data, "spells").is_empty() and not _dict(data, "spells").has(ref):
		errs.append("%s: unknown spell \"%s\"" % [path, ref])
	for k: Variant in d:
		if not (str(k) in ["ref", "damage"]):
			errs.append("%s: unknown key %s" % [path, str(k)])
	if d.has("damage"):
		_value(d["damage"], path + ".damage", errs)
	return errs


## Error lines of a feature's prereq {level: 1..20, feature: feature id, spell: spell slug, cantrip: damage | attack}.
static func prereq_errors(pre: Variant, path: String, data: Dictionary) -> Array[String]:
	var errs: Array[String] = []
	if not (pre is Dictionary):
		errs.append(path + " must be an object")
		return errs
	for k: Variant in pre:
		var v: Variant = pre[k]
		match str(k):
			"level":
				if not (v is int or v is float) or int(v) < 1 or int(v) > 20:
					errs.append(path + ".level must be 1..20")
			"feature":
				if not _dict(data, "features").has(str(v)):
					errs.append("%s: unknown feature \"%s\"" % [path, str(v)])
			"spell":
				if not _dict(data, "spells").is_empty() and not _dict(data, "spells").has(str(v)):
					errs.append("%s: unknown spell \"%s\"" % [path, str(v)])
			"cantrip":
				if not (str(v) in KNOWN_FILTERS):
					errs.append(path + ".cantrip must be damage or attack")
			_:
				errs.append("%s: unknown key %s" % [path, str(k)])
	return errs

# ---------------------------------------------------------------- sections

static func _check_core(data: Dictionary, errs: Array[String]) -> void:
	var core := _dict(data, "core")
	for key: String in ["pb", "xp"]:
		if core.has(key) and not (core[key] is Array):
			errs.append("core.%s must be a list" % key)
	if core.has("skills"):
		if not (core["skills"] is Dictionary):
			errs.append("core.skills must be an object")
		else:
			for s: Variant in core["skills"]:
				if not (str(core["skills"][s]) in ABILITIES):
					errs.append("core.skills.%s: unknown ability" % str(s))
	if core.has("mc_slots") and not (core["mc_slots"] is Array):
		errs.append("core.mc_slots must be a list")


static func _check_items(data: Dictionary, errs: Array[String]) -> void:
	for table: String in ["armor", "weapons", "gear"]:
		var t := _dict(data, table)
		for slug: Variant in t:
			if not (t[slug] is Dictionary):
				errs.append("%s.%s must be an object" % [table, str(slug)])
				continue
			_check_name((t[slug] as Dictionary).get("name"), "%s.%s.name" % [table, str(slug)], errs, false)


static func _check_classes(data: Dictionary, errs: Array[String]) -> void:
	var features := _dict(data, "features")
	var classes := _dict(data, "classes")
	for slug: Variant in classes:
		var path := "classes.%s" % str(slug)
		if not (classes[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		var c: Dictionary = classes[slug]
		_check_name(c.get("name"), path + ".name", errs, false)
		if not (c.get("hd") is int or c.get("hd") is float):
			errs.append(path + ".hd must be a number")
		if c.has("levels"):
			if not (c["levels"] is Array) or (c["levels"] as Array).size() > 20:
				errs.append(path + ".levels must be a list of at most 20 rows")
			else:
				var i := 0
				for row: Variant in c["levels"]:
					i += 1
					if not (row is Dictionary):
						errs.append("%s.levels[%d] must be an object" % [path, i])
						continue
					for fid: Variant in (row as Dictionary).get("f", []):
						if not features.has(str(fid)):
							errs.append("%s.levels[%d]: unknown feature \"%s\"" % [path, i, str(fid)])
		if c.has("cast"):
			if not (c["cast"] is Dictionary):
				errs.append(path + ".cast must be an object")
			else:
				_check_swap(c["cast"], path + ".cast", errs)
		if c.has("equip"):
			_check_equip(c["equip"], path + ".equip", data, errs)
		for e_i in _arr(c, "effects").size():
			errs.append_array(effect_errors(_arr(c, "effects")[e_i], "%s.effects[%d]" % [path, e_i], data))
		var mc: Variant = c.get("mc", {})
		if mc is Dictionary and (mc as Dictionary).get("gain") is Dictionary:
			var gain: Dictionary = (mc as Dictionary)["gain"]
			var ch: Variant = gain.get("choose", [])
			if ch is Array:
				for k in (ch as Array).size():
					# multiclass choices are choose entries; their "op" may be left out
					var e: Variant = (ch as Array)[k]
					if e is Dictionary and not (e as Dictionary).has("op"):
						e = (e as Dictionary).merged({"op": "choose"})
					errs.append_array(effect_errors(e, "%s.mc.gain.choose[%d]" % [path, k], data))


static func _check_swap(cast: Dictionary, path: String, errs: Array[String]) -> void:
	if not (cast.get("swap") is Dictionary):
		errs.append(path + ": a caster needs swap modes (cast.swap)")
		return
	for what: String in ["spells", "cantrips"]:
		if not (str((cast["swap"] as Dictionary).get(what, "")) in SWAP_MODES):
			errs.append("%s.swap.%s: unknown swap mode" % [path, what])


static func _check_equip(eq: Variant, path: String, data: Dictionary, errs: Array[String]) -> void:
	if not (eq is Dictionary):
		errs.append(path + " must be an object")
		return
	var e: Dictionary = eq
	if not (e.get("options") is Array) and not (e.get("groups") is Array):
		errs.append(path + " needs options or groups")
		return
	for o: Variant in _arr(e, "options"):
		if not (o is Dictionary):
			errs.append(path + ".options: an option must be an object")
			continue
		for it: Variant in _arr(o, "items"):
			_check_equip_item(it, path + ".options." + str((o as Dictionary).get("id", "?")), data, errs)
	for g: Variant in _arr(e, "groups"):
		if not (g is Dictionary) or not ((g as Dictionary).get("from") is Array):
			errs.append(path + ".groups: a group needs from")
			continue
		for alt: Variant in (g as Dictionary)["from"]:
			if not (alt is Array):
				errs.append(path + ".groups: each alternative must be a list")
				continue
			for it: Variant in alt:
				_check_equip_item(it, path + ".groups." + str((g as Dictionary).get("id", "?")), data, errs)
	for it: Variant in _arr(e, "fixed"):
		_check_equip_item(it, path + ".fixed", data, errs)
	if e.has("wealth") and not (e["wealth"] is Dictionary):
		errs.append(path + ".wealth must be an object")


static func _check_equip_item(it: Variant, path: String, data: Dictionary, errs: Array[String]) -> void:
	if not (it is Dictionary):
		errs.append(path + ": an item must be an object")
		return
	var d: Dictionary = it
	if d.has("ref"):
		var ref := str(d["ref"])
		if not (_dict(data, "armor").has(ref) or _dict(data, "weapons").has(ref) or _dict(data, "gear").has(ref) or _dict(data, "magic_items").has(ref)):
			errs.append("%s: unknown item \"%s\"" % [path, ref])
	elif d.has("pick"):
		if d.has("from"):
			_from(d["from"], path + ".from", data, errs)
		elif not d.has("same_as"):
			errs.append(path + ": a pick needs from or same_as")
	else:
		errs.append(path + ": an item needs ref or pick")


static func _check_subclasses(data: Dictionary, errs: Array[String]) -> void:
	var subs := _dict(data, "subclasses")
	var features := _dict(data, "features")
	var spells := _dict(data, "spells")
	for slug: Variant in subs:
		var path := "subclasses.%s" % str(slug)
		if not (subs[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		var s: Dictionary = subs[slug]
		_check_name(s.get("name"), path + ".name", errs, false)
		if not _dict(data, "classes").has(str(s.get("class", ""))):
			errs.append("%s: unknown class \"%s\"" % [path, str(s.get("class", ""))])
		var fs: Variant = s.get("features", {})
		if fs is Dictionary:
			for lv: Variant in fs:
				for fid: Variant in (fs[lv] if fs[lv] is Array else []):
					if not features.has(str(fid)):
						errs.append("%s.features: unknown feature \"%s\"" % [path, str(fid)])
		var lists: Array = []
		if s.get("spells") is Dictionary:
			lists.append(s["spells"])
		if s.get("spells_by_land") is Dictionary:
			for land: Variant in s["spells_by_land"]:
				if s["spells_by_land"][land] is Dictionary:
					lists.append(s["spells_by_land"][land])
		if not spells.is_empty():
			for sp: Variant in lists:
				for lv: Variant in sp:
					for ref: Variant in (sp[lv] if sp[lv] is Array else []):
						if not spells.has(str(ref)):
							errs.append("%s.spells: unknown spell \"%s\"" % [path, str(ref)])
		if s.has("cast") and s["cast"] is Dictionary:
			_check_swap(s["cast"], path + ".cast", errs)
		for e_i in _arr(s, "effects").size():
			errs.append_array(effect_errors(_arr(s, "effects")[e_i], "%s.effects[%d]" % [path, e_i], data))


static func _check_features(data: Dictionary, errs: Array[String]) -> void:
	var fs := _dict(data, "features")
	for fid: Variant in fs:
		var path := "features.%s" % str(fid)
		if not (fs[fid] is Dictionary):
			errs.append(path + " must be an object")
			continue
		_check_name((fs[fid] as Dictionary).get("name"), path + ".name", errs, false)
		var effs := _arr(fs[fid], "effects")
		for i in effs.size():
			errs.append_array(effect_errors(effs[i], "%s.effects[%d]" % [path, i], data))
		if (fs[fid] as Dictionary).has("prereq"):
			errs.append_array(prereq_errors(fs[fid]["prereq"], path + ".prereq", data))
		if (fs[fid] as Dictionary).has("repeatable") and not (fs[fid]["repeatable"] is bool):
			errs.append(path + ".repeatable must be true or false")


static func _check_species(data: Dictionary, errs: Array[String]) -> void:
	var sp := _dict(data, "species")
	for slug: Variant in sp:
		var path := "species.%s" % str(slug)
		if not (sp[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		var s: Dictionary = sp[slug]
		_check_name(s.get("name"), path + ".name", errs, false)
		var effs := _arr(s, "effects")
		for i in effs.size():
			errs.append_array(effect_errors(effs[i], "%s.effects[%d]" % [path, i], data))
		var lin: Variant = s.get("lineages", {})
		if lin is Dictionary:
			for l: Variant in lin:
				if not (lin[l] is Dictionary):
					errs.append("%s.lineages.%s must be an object" % [path, str(l)])
					continue
				_check_name((lin[l] as Dictionary).get("name"), "%s.lineages.%s.name" % [path, str(l)], errs, false)
				var le := _arr(lin[l], "effects")
				for i in le.size():
					errs.append_array(effect_errors(le[i], "%s.lineages.%s.effects[%d]" % [path, str(l), i], data))


static func _check_backgrounds(data: Dictionary, errs: Array[String]) -> void:
	var bg := _dict(data, "backgrounds")
	for slug: Variant in bg:
		var path := "backgrounds.%s" % str(slug)
		if not (bg[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		var b: Dictionary = bg[slug]
		_check_name(b.get("name"), path + ".name", errs, false)
		if b.get("feat") is Dictionary and not _dict(data, "feats").has(str((b["feat"] as Dictionary).get("ref", ""))):
			errs.append("%s.feat: unknown feat \"%s\"" % [path, str((b["feat"] as Dictionary).get("ref", ""))])
		if b.has("equip"):
			_check_equip(b["equip"], path + ".equip", data, errs)
		var effs := _arr(b, "effects")
		for i in effs.size():
			errs.append_array(effect_errors(effs[i], "%s.effects[%d]" % [path, i], data))


static func _check_feats(data: Dictionary, errs: Array[String]) -> void:
	var ft := _dict(data, "feats")
	for slug: Variant in ft:
		var path := "feats.%s" % str(slug)
		if not (ft[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		_check_name((ft[slug] as Dictionary).get("name"), path + ".name", errs, false)
		var effs := _arr(ft[slug], "effects")
		for i in effs.size():
			errs.append_array(effect_errors(effs[i], "%s.effects[%d]" % [path, i], data))


static func _check_spells(data: Dictionary, errs: Array[String]) -> void:
	var sp := _dict(data, "spells")
	for slug: Variant in sp:
		if not (sp[slug] is Dictionary):
			errs.append("spells.%s must be an object" % str(slug))
			continue
		var s: Dictionary = sp[slug]
		_check_name(s.get("name"), "spells.%s.name" % str(slug), errs, false)
		if not (s.get("level") is int or s.get("level") is float) or int(s["level"]) < 0 or int(s["level"]) > 9:
			errs.append("spells.%s.level must be 0..9" % str(slug))
		if s.has("range_ft") and (not (s["range_ft"] is int or s["range_ft"] is float) or float(s["range_ft"]) < 0.0):
			errs.append("spells.%s.range_ft must be a number of feet (0 or more)" % str(slug))


static func _check_magic_items(data: Dictionary, errs: Array[String]) -> void:
	var mi := _dict(data, "magic_items")
	for slug: Variant in mi:
		var path := "magic_items.%s" % str(slug)
		if not (mi[slug] is Dictionary):
			errs.append(path + " must be an object")
			continue
		var m: Dictionary = mi[slug]
		_check_name(m.get("name"), path + ".name", errs, false)
		if m.has("plus") and not (m["plus"] is Array):
			errs.append(path + ".plus must be a list")
		var effs := _arr(m, "effects")
		for i in effs.size():
			errs.append_array(effect_errors(effs[i], "%s.effects[%d]" % [path, i], data))


static func _check_lists(data: Dictionary, errs: Array[String]) -> void:
	var lists := _dict(data, "lists")
	for k: Variant in lists:
		if not (lists[k] is Array):
			errs.append("lists.%s must be a list" % str(k))

# ---------------------------------------------------------------- helpers

static func _value(v: Variant, path: String, errs: Array[String]) -> void:
	var e := value_spec_error(v)
	if not e.is_empty():
		errs.append("%s: %s" % [path, e])


## A choice list: an Array of keys or a list id (lists, core tables, built-ins, "spells:<class>[:<level>]", "feats:<category>").
static func _from(v: Variant, path: String, data: Dictionary, errs: Array[String]) -> void:
	if v is Array or v is Dictionary:
		return
	if not (v is String):
		errs.append(path + ": from must be a list or a list id")
		return
	if not list_known(v, data):
		errs.append("%s: unknown list \"%s\"" % [path, v])


static func list_known(id: String, data: Dictionary) -> bool:
	if id in BUILTIN_LISTS or _dict(data, "lists").has(id):
		return true
	if id.begins_with("spells:") or id.begins_with("feats:") or id.begins_with("class_skills:"):
		return true
	var core := _dict(data, "core")
	if core.get("tools") is Dictionary and (core["tools"] as Dictionary).has(id):
		return true
	if core.get("languages") is Dictionary and (core["languages"] as Dictionary).has(id):
		return true
	return false


## A name is a string or {lang: string}; each at most NAME_MAX characters (titles: twice that).
static func _check_name(v: Variant, path: String, errs: Array[String], title: bool) -> void:
	if v == null:
		return
	var limit := NAME_MAX * (2 if title else 1)
	var texts: Array = []
	if v is String:
		texts.append(v)
	elif v is Dictionary:
		texts.append_array((v as Dictionary).values())
	else:
		errs.append(path + " must be a text or {lang: text}")
		return
	if title:
		for t: Variant in texts:
			if str(t).length() > limit:
				errs.append("%s is longer than %d characters" % [path, limit])
		return
	for t: Variant in texts:
		if str(t).length() > limit and not path.ends_with(".text"):
			errs.append("%s is longer than %d characters" % [path, limit])


static func _dict(d: Variant, key: String) -> Dictionary:
	if d is Dictionary and (d as Dictionary).get(key) is Dictionary:
		return (d as Dictionary)[key]
	return {}


static func _arr(d: Variant, key: String) -> Array:
	if d is Dictionary and (d as Dictionary).get(key) is Array:
		return (d as Dictionary)[key]
	return []
