class_name SaveBonus
extends RefCounted
## Saving-throw bonus of anything that can make a save (dicegap, wave 8). Pure static, headless-safe.
##
##   SaveBonus.for_entity(data, "dex") -> int          the bonus to add to the d20
##   SaveBonus.detail(data, "dex") -> Dictionary        {bonus, mod, pb, proficient, source, ability}
##
## `data` may be any of:
##   * a custom enemy / library creature (Model.creature(): abilities, cr, saves "Dex +4, Wis +2" — English or
##     German abbreviations / names — also a {dex: 4} dictionary),
##   * a compendium monster's normalised data (abilities, pb, cr, saves {dex: 4}),
##   * a player character (Model.character(): abilities, level, class_name) — proficient saves come from an
##     explicit list (`save_proficiencies` / `save_profs`: ["dex", "int"], if people/ ever stores one), else
##     from the class (the SRD 5.2 class table below, the first class of a multiclass "Fighter 3 / Wizard 2"),
##     else from a compendium class entry with the same name ("Saving throws: Strength, Constitution").
## source: "listed" (the stat block lists this save), "proficient" (character: proficiency from list / class),
## "ability" (plain ability modifier), "unknown" (no ability scores at all → 0).
##
## Conditions (SRD 5.2, Rules Glossary): Paralyzed, Petrified, Stunned, Unconscious → automatic failure on
## Strength and Dexterity saves; Restrained → disadvantage on Dexterity saves; Exhaustion → −2 per level on every save
## (a bare "Exhaustion" counts as level 1). condition_effect() applies them.
##
## Class and species features that change a CHARACTER's own saves (SRD 5.2, dicegap-fix), level-gated by the level in
## that class ("Rogue 15", "Fighter 3 / Monk 14", or the character level for a single class):
##   Monk 14 Disciplined Survivor → proficient in all saves; Rogue 15 Slippery Mind → + Wis and Cha;
##   Paladin 6 Aura of Protection → + Cha modifier (min +1) to every save (inactive while Incapacitated);
##   Barbarian 2 Danger Sense → advantage on Dex saves (not while Incapacitated);
##   Monk 7 / Rogue 7 Evasion → Dex saves for half damage: none on a success, half on a failure (not while Incapacitated);
##   Gnome (species) Gnomish Cunning → advantage on Int, Wis and Cha saves.
## detail() reports them in `features` (English names, translate at display), `aura`, `mode`, `evasion`.
## Not modelled (choices or position, the GM decides per roll): a paladin's aura for ALLIES (10 ft), Indomitable /
## Disciplined Survivor rerolls, feats and items — the picker's bonus field stays editable.
##
## Characters with a structured sheet (sheet.v >= 1) whose rules package is installed (design 1.7): the number comes from the sheet's own derive
## (SheetService.peek – never migrates or saves), so a Play save equals the save shown on the sheet, including items
## (Ring of Protection), feats, manual save proficiencies and overrides. detail() then adds `sheet: true`, `other`
## (bonus parts besides modifier, proficiency and aura) and `situational` ([{text, adv}] rows of the sheet, shown, never
## added). class_levels() reads sheet.levels when the sheet has them. Without a sheet the old path above applies.
##
## Game facts only (SRD 5.2, CC-BY-4.0): class saving-throw proficiencies and features, proficiency bonus by level / CR.

const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]

## Saving-throw proficiencies of the SRD 5.2 classes (same in 5.1). Keys: lower-case English class names.
const CLASS_SAVES := {
	"barbarian": ["str", "con"], "bard": ["dex", "cha"], "cleric": ["wis", "cha"], "druid": ["int", "wis"],
	"fighter": ["str", "con"], "monk": ["str", "dex"], "paladin": ["wis", "cha"], "ranger": ["str", "dex"],
	"rogue": ["dex", "int"], "sorcerer": ["con", "cha"], "warlock": ["wis", "cha"], "wizard": ["int", "wis"],
}
## Class words players commonly type in German (input matching only, never displayed). # i18n-ok
const CLASS_ALIASES := {
	"barbar": "barbarian", "barbarin": "barbarian", "barde": "bard", "bardin": "bard", "kleriker": "cleric",   # i18n-ok
	"klerikerin": "cleric", "druide": "druid", "druidin": "druid", "kämpfer": "fighter", "kaempfer": "fighter",   # i18n-ok
	"kämpferin": "fighter", "krieger": "fighter", "kriegerin": "fighter", "mönch": "monk", "moench": "monk",   # i18n-ok
	"nonne": "monk", "paladina": "paladin", "waldläufer": "ranger", "waldlaeufer": "ranger",   # i18n-ok
	"waldläuferin": "ranger", "schurke": "rogue", "schurkin": "rogue", "zauberer": "sorcerer",   # i18n-ok
	"zauberin": "sorcerer", "hexenmeister": "warlock", "hexenmeisterin": "warlock", "magier": "wizard",   # i18n-ok
	"magierin": "wizard",   # i18n-ok
}
## Ability words (English + German, names and the usual abbreviations) → key.
const ABILITY_WORDS := {
	"str": "str", "strength": "str", "stä": "str", "stärke": "str", "staerke": "str",   # i18n-ok
	"dex": "dex", "dexterity": "dex", "ges": "dex", "geschicklichkeit": "dex",   # i18n-ok
	"con": "con", "constitution": "con", "kon": "con", "konstitution": "con",   # i18n-ok
	"int": "int", "intelligence": "int", "intelligenz": "int",   # i18n-ok
	"wis": "wis", "wisdom": "wis", "wei": "wis", "weisheit": "wis",   # i18n-ok
	"cha": "cha", "charisma": "cha",
}
## English source names (translate at display: I18n.t(ABILITY_NAMES[k])).
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}

const AUTO_FAIL_CONDITIONS := ["Paralyzed", "Petrified", "Stunned", "Unconscious"]
## Conditions that include Incapacitated (SRD 5.2): features "not while Incapacitated" stop working.
const INCAPACITATED_CONDITIONS := ["Incapacitated", "Paralyzed", "Petrified", "Stunned", "Unconscious"]
## Species words with Gnomish Cunning (English + German input; matching only). # i18n-ok
const GNOME_WORDS := ["gnome", "gnom", "gnomin"]   # i18n-ok


## The bonus to add to the d20 of a saving throw ("dex", "con", …). Unknown ability → 0.
static func for_entity(data: Dictionary, ability: String) -> int:
	return int(detail(data, ability)["bonus"])


## {bonus, mod (ability modifier), pb (proficiency bonus), proficient (bool), source, ability,
##  features (English feature names that changed this save), aura (Aura of Protection bonus included in bonus, 0 = none),
##  mode ("" | "adv": a feature grants advantage), evasion (bool: Evasion applies to a Dex save for half damage)}.
## conditions (English condition names): Incapacitated switches off aura, Danger Sense and Evasion.
static func detail(data: Dictionary, ability: String, conditions: Array = []) -> Dictionary:
	var ab := ability_key(ability)
	var out := {"bonus": 0, "mod": 0, "pb": proficiency_bonus(data), "proficient": false, "source": "unknown", "ability": ab,
		"features": [], "aura": 0, "mode": "", "evasion": false}
	if ab.is_empty():
		return out
	if _is_character(data):
		_character_features(data, ab, conditions, out)
		if _sheet_detail(data, ab, out):
			return out
	var feat: Array = out["features"]
	var abilities: Variant = data.get("abilities")
	var has_scores := abilities is Dictionary and (abilities as Dictionary).has(ab)
	if has_scores:
		out["mod"] = ability_mod(abilities[ab])
		out["bonus"] = out["mod"]
		out["source"] = "ability"
	# 1. a listed save (stat blocks): the number printed there wins
	var listed := listed_saves(data.get("saves"))
	if listed.has(ab):
		out["bonus"] = int(listed[ab])
		out["source"] = "listed"
		out["proficient"] = has_scores and int(listed[ab]) > int(out["mod"])
		_drop_number_features(out)          # a printed number already contains proficiency and aura
		return out
	# 2. characters: explicit proficiency list, else the class (+ Disciplined Survivor / Slippery Mind)
	if not has_scores:
		_drop_number_features(out)
		return out
	var profs := proficient_saves(data)
	if profs.has(ab):
		out["proficient"] = true
		out["bonus"] = int(out["mod"]) + int(out["pb"])
		out["source"] = "proficient"
	# Aura of Protection: + Cha modifier (min +1) on the paladin's own saves
	if feat.has("Aura of Protection"):
		out["aura"] = maxi(1, ability_mod((abilities as Dictionary).get("cha", 10)))
		out["bonus"] = int(out["bonus"]) + int(out["aura"])
	return out


## Sheet characters (sheet.v >= 1): bonus, proficiency, modifier and pb from the sheet's derive (SheetService.peek), the
## effective value (overrides) included. The Aura of Protection part is reported in `aura` and dropped while Incapacitated
## (the sheet shows it always). false = no sheet derive for this ability (the old path runs).
static func _sheet_detail(data: Dictionary, ab: String, out: Dictionary) -> bool:
	if not SheetDoc.has_sheet(data):
		return false
	var d := SheetService.peek(data)
	if str(d.get("rules_state", "")) != "ok":
		# rules package not installed (3.6) or a free sheet (pf2e / own systems: no rules, the class table of the old path
		# still applies): the flat projection and the old path are the truth
		return false
	var saves: Variant = d.get("saves")
	if not (saves is Dictionary) or not ((saves as Dictionary).get(ab) is Dictionary):
		return false
	var row: Dictionary = saves[ab]
	var bonus := int(row.get("bonus", 0))
	var eff: Variant = d.get("eff")
	if eff is Dictionary and ((eff as Dictionary).get("save." + ab) is int or (eff as Dictionary).get("save." + ab) is float):
		bonus = int(eff["save." + ab])
	var abil: Variant = d.get("abilities")
	var mod := ability_mod((data.get("abilities", {}) as Dictionary).get(ab, 10)) if data.get("abilities") is Dictionary else 0
	if abil is Dictionary and (abil as Dictionary).get(ab) is Dictionary:
		mod = int(((abil as Dictionary)[ab] as Dictionary).get("mod", mod))
	var prof := int(row.get("prof", 0)) > 0
	var pb := int(d.get("pb", out["pb"]))
	var aura := 0
	for p: Variant in row.get("parts", []):
		if p is Dictionary and str((p as Dictionary).get("src", "")).ends_with("aura-of-protection"):
			aura += int((p as Dictionary).get("v", 0))
	var feat: Array = out["features"]
	if aura != 0 and not feat.has("Aura of Protection"):
		bonus -= aura                          # Incapacitated (or no paladin level known): the aura does not apply
		aura = 0
	out["mod"] = mod
	out["pb"] = pb
	out["proficient"] = prof
	out["bonus"] = bonus
	out["aura"] = aura
	out["source"] = "proficient" if prof else "ability"
	out["sheet"] = true
	out["other"] = bonus - mod - (pb if prof else 0) - aura
	var sit: Array = []
	var rows: Variant = d.get("situational")
	if rows is Dictionary:
		for key: String in ["save." + ab, "save.all"]:
			for r: Variant in (rows as Dictionary).get(key, []):
				if r is Dictionary and not _known_feature(feat, r):
					sit.append({"text": str((r as Dictionary).get("text", "")), "adv": str((r as Dictionary).get("adv", ""))})
	out["situational"] = sit
	# Monk 14 / Rogue 15 (set semantics): their proficiency is already part of the sheet's save list – never added twice
	return true


## A situational row of the sheet that repeats a feature detail() already names (Danger Sense, Gnomish Cunning).
static func _known_feature(features: Array, row: Dictionary) -> bool:
	var src := str(row.get("src", ""))
	var text := str(row.get("text", ""))
	for f: Variant in features:
		var n := str(f)
		if src.ends_with(n.to_lower().replace(" ", "-")) or text == n or text == I18n.t(n):
			return true
	return false


## Features that only change the number (not the roll mode / damage) are meaningless when the number is given.
static func _drop_number_features(out: Dictionary) -> void:
	out["aura"] = 0
	for f: String in ["Aura of Protection", "Disciplined Survivor", "Slippery Mind"]:
		(out["features"] as Array).erase(f)


## Level in each class of a character: "Fighter 3 / Wizard 2" → {fighter: 3, wizard: 2}; a single class without a number
## takes the character level ("Rogue", level 15 → {rogue: 15}). Several classes without numbers: the levels are unknown
## (→ {fighter: 0, wizard: 0}: no level-gated feature is assumed).
static func class_levels(data: Dictionary) -> Dictionary:
	if SheetDoc.has_sheet(data):
		var sh: Variant = data["sheet"]
		if sh is Dictionary and (sh as Dictionary).get("levels") is Array and not ((sh as Dictionary)["levels"] as Array).is_empty():
			return SheetDoc.class_levels(data)
	var out := {}
	var text := str(data.get("class_name", ""))
	var rx := RegEx.create_from_string("([A-Za-zÄÖÜäöüß]+)\\s*(\\d+)?")   # i18n-ok
	var numbered := false
	for m in rx.search_all(text):
		var w := m.get_string(1).to_lower()
		var key := w if CLASS_SAVES.has(w) else str(CLASS_ALIASES.get(w, ""))
		if key.is_empty():
			continue
		var n := m.get_string(2).to_int() if not m.get_string(2).is_empty() else 0
		numbered = numbered or n > 0
		out[key] = maxi(int(out.get(key, 0)), n)
	if out.size() == 1 and not numbered:
		var lvl: Variant = data.get("level", 1)
		out[out.keys()[0]] = clampi(int(lvl) if (lvl is int or lvl is float) else 1, 1, 20)
	return out


## SRD 5.2 class / species features on a character's own save of `ab` (see the header). Fills out.features, mode,
## evasion (the aura's value is computed by detail()).
static func _character_features(data: Dictionary, ab: String, conditions: Array, out: Dictionary) -> void:
	var lv := class_levels(data)
	var incap := false
	for c: Variant in Conditions.rules_keys(conditions):   # own conditions count as the rule conditions they imply
		if str(c) in INCAPACITATED_CONDITIONS:
			incap = true
	var feat: Array = out["features"]
	if int(lv.get("monk", 0)) >= 14:
		feat.append("Disciplined Survivor")
	if int(lv.get("rogue", 0)) >= 15 and (ab == "wis" or ab == "cha"):
		feat.append("Slippery Mind")
	if int(lv.get("paladin", 0)) >= 6 and not incap:
		feat.append("Aura of Protection")          # detail() adds the Charisma modifier
	if int(lv.get("barbarian", 0)) >= 2 and ab == "dex" and not incap:
		feat.append("Danger Sense")
		out["mode"] = "adv"
	if (int(lv.get("monk", 0)) >= 7 or int(lv.get("rogue", 0)) >= 7) and ab == "dex" and not incap:
		feat.append("Evasion")
		out["evasion"] = true
	var species := str(data.get("species", "")).to_lower()
	for w in RegEx.create_from_string("[a-zäöüß]+").search_all(species):   # i18n-ok
		var word := w.get_string(0)
		var gnome := false
		for g: String in GNOME_WORDS:
			gnome = gnome or word.ends_with(g)          # "Gnome", "Rock Gnome", "Felsgnom" # i18n-ok
		if gnome and ab in ["int", "wis", "cha"]:
			feat.append("Gnomish Cunning")
			out["mode"] = "adv"
			break


## Ability key of a word ("Dexterity", "Ges", "dex" → "dex"; "" if none).
static func ability_key(word: String) -> String:
	var w := word.strip_edges().to_lower().trim_suffix(".")
	return str(ABILITY_WORDS.get(w, ""))


## floor((score − 10) / 2)
static func ability_mod(score: Variant) -> int:
	var s := 10
	if score is int or score is float:
		s = int(score)
	elif str(score).is_valid_int():
		s = str(score).to_int()
	return floori((s - 10) / 2.0)


## Proficiency bonus: data.pb if given; characters by level (1–4 +2 … 17–20 +6); creatures by CR
## (0–4 +2, 5–8 +3, … 29–30 +9). Unknown → +2.
static func proficiency_bonus(data: Dictionary) -> int:
	var pb := int(data.get("pb", 0)) if (data.get("pb") is int or data.get("pb") is float) else 0
	if pb > 0:
		return pb
	if _is_character(data):
		var lvl := clampi(int(data.get("level", 1)) if (data.get("level") is int or data.get("level") is float) else 1, 1, 20)
		return 2 + (lvl - 1) / 4
	var cr := cr_value(data.get("cr", ""))
	if cr >= 0.0:
		return 2 + maxi(0, int(ceil(cr)) - 1) / 4
	return 2


static func _is_character(data: Dictionary) -> bool:
	return data.has("class_name") or data.has("player_id")


## "1/4" → 0.25, "5" → 5.0, 2 → 2.0; −1 if unknown.
static func cr_value(cr: Variant) -> float:
	if cr is int or cr is float:
		return float(cr)
	var s := str(cr).strip_edges()
	if s.is_empty():
		return -1.0
	if s.contains("/"):
		var p := s.split("/")
		if p.size() == 2 and p[0].strip_edges().is_valid_int() and p[1].strip_edges().is_valid_int() and p[1].to_int() != 0:
			return float(p[0].to_int()) / float(p[1].to_int())
		return -1.0
	return s.to_float() if s.is_valid_float() else -1.0


## Saves listed in a stat block: {dex: 4, wis: 2}. Accepts {dex: 4} / {"Dexterity": 4} dictionaries and text
## ("Dex +4, Wis +2", "Geschicklichkeit +4; Weisheit +2", "DEX +4 WIS −1").
static func listed_saves(v: Variant) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for k: Variant in v:
			var key := ability_key(str(k))
			var val: Variant = v[k]
			if not key.is_empty() and (val is int or val is float or str(val).strip_edges().trim_prefix("+").is_valid_int()):
				out[key] = int(val) if (val is int or val is float) else str(val).strip_edges().trim_prefix("+").to_int()
		return out
	var text := str(v).replace("−", "-").replace("–", "-")
	if text.strip_edges().is_empty():
		return out
	# explicit upper-case umlauts: (?i) does not fold Ä/Ö/Ü, and German stat blocks print "STÄ GES KON …"
	var rx := RegEx.create_from_string("([A-Za-zÄÖÜäöüß]+)\\.?\\s*([+\\-]\\s?\\d+)")   # i18n-ok
	for m in rx.search_all(text):
		var key := ability_key(m.get_string(1))
		if not key.is_empty() and not out.has(key):
			out[key] = m.get_string(2).replace(" ", "").trim_prefix("+").to_int()
	return out


## Ability keys a CHARACTER is proficient in: explicit list, else the class table, else the compendium class.
static func proficient_saves(data: Dictionary) -> Array[String]:
	var out := _base_saves(data)
	# SRD 5.2 features (any class of a multiclass, by its own level): Monk 14 all saves, Rogue 15 + Wis and Cha
	var lv := class_levels(data)
	var extra: Array[String] = []
	if int(lv.get("monk", 0)) >= 14:
		extra.assign(ABILITIES)
	elif int(lv.get("rogue", 0)) >= 15:
		extra.assign(["wis", "cha"])
	for a: String in extra:
		if not out.has(a):
			out.append(a)
	if not extra.is_empty():
		var ordered: Array[String] = []
		for a: String in ABILITIES:
			if out.has(a):
				ordered.append(a)
		return ordered
	return out


## Explicit list, else the (first) class's table entry, else the compendium class.
static func _base_saves(data: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for key: String in ["save_proficiencies", "save_profs"]:
		var v: Variant = data.get(key)
		if v is Array and not (v as Array).is_empty():
			for a: Variant in v:
				var k := ability_key(str(a))
				if not k.is_empty() and not out.has(k):
					out.append(k)
			return out
	var cls := class_key(str(data.get("class_name", "")))
	if CLASS_SAVES.has(cls):
		for a: String in CLASS_SAVES[cls]:
			out.append(a)
		return out
	return _compendium_class_saves(str(data.get("class_name", "")))


## "Fighter 3 / Wizard 2" → "fighter"; "Kämpferin" → "fighter"; unknown classes → their first word (lower case).
static func class_key(class_name_text: String) -> String:
	var words := RegEx.create_from_string("[A-Za-zÄÖÜäöüß]+").search_all(class_name_text)   # i18n-ok
	for m in words:
		var w := m.get_string(0).to_lower()
		if CLASS_SAVES.has(w):
			return w
		if CLASS_ALIASES.has(w):
			return str(CLASS_ALIASES[w])
	return words[0].get_string(0).to_lower() if not words.is_empty() else ""


## Homebrew / imported classes: the compendium's class entry ("saving_throws": "Strength, Constitution").
static func _compendium_class_saves(class_name_text: String) -> Array[String]:
	var out: Array[String] = []
	var name := class_name_text.strip_edges()
	var cut := RegEx.create_from_string("[\\d/(]").search(name)
	if cut != null:
		name = name.substr(0, cut.get_start()).strip_edges()
	if name.is_empty():
		return out
	var loop := Engine.get_main_loop()
	var comp: Node = (loop as SceneTree).root.get_node_or_null("Compendium") if loop is SceneTree else null
	if comp == null or not comp.has_method("search"):
		return out
	var rows: Variant = comp.call("search", name, ["class"], 20)
	if not (rows is Array):
		return out
	for row: Variant in rows:
		if not (row is Dictionary) or str((row as Dictionary).get("name", "")).to_lower() != name.to_lower():
			continue
		var e: Variant = comp.call("get_entry", str(row.get("id", "")))
		var d: Variant = (e as Dictionary).get("data", {}) if e is Dictionary else {}
		var st := str((d as Dictionary).get("saving_throws", "")) if d is Dictionary else ""
		for w in RegEx.create_from_string("[A-Za-zÄÖÜäöüß]+").search_all(st):   # i18n-ok
			var k := ability_key(w.get_string(0))
			if not k.is_empty() and not out.has(k):
				out.append(k)
		if not out.is_empty():
			return out
	return out


## SRD 5.2 conditions on a save: {auto_fail: bool, mode: "" | "dis", reason: English condition name,
##  penalty (int ≤ 0: Exhaustion −2 per level on every d20 test), exhaustion (level, 0 = none),
##  exhaustion_assumed (bool: the condition carried no level — level 1 is assumed, the GM can change the bonus)}.
## Exhaustion is read as "Exhaustion", "Exhaustion 3", "Exhaustion:3" (dicegap-fix).
## Own conditions ("custom:<id>") count as the rule conditions they imply (Conditions.rules_keys, active world).
static func condition_effect(conditions: Array, ability: String) -> Dictionary:
	var ab := ability_key(ability)
	var out := {"auto_fail": false, "mode": "", "reason": "", "penalty": 0, "exhaustion": 0, "exhaustion_assumed": false}
	conditions = Conditions.rules_keys(conditions)
	for c: Variant in conditions:
		var name := str(c).strip_edges()
		if name.begins_with("Exhaustion"):
			var digits := RegEx.create_from_string("\\d+").search(name)
			var lvl := clampi(digits.get_string(0).to_int(), 1, 6) if digits != null else 1
			out["exhaustion"] = maxi(int(out["exhaustion"]), lvl)
			out["exhaustion_assumed"] = digits == null and int(out["exhaustion"]) == 1
			out["penalty"] = -2 * int(out["exhaustion"])
	for c: Variant in conditions:
		var name := str(c)
		if (ab == "str" or ab == "dex") and name in AUTO_FAIL_CONDITIONS:
			out["auto_fail"] = true
			out["reason"] = name
			return out
		if ab == "dex" and name == "Restrained":
			out["mode"] = "dis"
			out["reason"] = name
	return out


## Short explanation of a detail() for tooltips ("Dex +3 + proficiency +2", "listed in the stat block").
static func explain(d: Dictionary) -> String:
	var ab := str(d.get("ability", ""))
	var abn := I18n.t(str(ABILITY_NAMES.get(ab, "Saving throw")))
	var s := ""
	match str(d.get("source", "")):
		"listed":
			return I18n.t("%s save as listed in the stat block") % abn
		"proficient":
			s = I18n.t("%s modifier %s + proficiency bonus %s") % [abn, _signed(int(d["mod"])), _signed(int(d["pb"]))]
		"ability":
			s = I18n.t("%s modifier %s (not proficient)") % [abn, _signed(int(d["mod"]))]
		_:
			return I18n.t("No ability scores known: enter the bonus by hand")
	if int(d.get("aura", 0)) > 0:
		s += " " + I18n.t("+ Aura of Protection %s") % _signed(int(d["aura"]))
	if int(d.get("other", 0)) != 0:
		s += " + %s %s" % [I18n.t("Bonus"), _signed(int(d["other"]))]
	var lines := PackedStringArray([s])
	for f: Variant in d.get("features", []):
		lines.append("· " + feature_text(str(f)))
	for r: Variant in d.get("situational", []):
		if r is Dictionary and not str((r as Dictionary).get("text", "")).is_empty():
			lines.append("· " + str(r["text"]))
	return "\n".join(lines)


## One line per SRD 5.2 feature (translated): what it does to this save.
static func feature_text(feature: String) -> String:
	match feature:
		"Disciplined Survivor":
			return I18n.t("Disciplined Survivor (Monk 14): proficient in all saving throws")
		"Slippery Mind":
			return I18n.t("Slippery Mind (Rogue 15): proficient in Wisdom and Charisma saves")
		"Aura of Protection":
			return I18n.t("Aura of Protection (Paladin 6): + Charisma modifier (min. +1) on own saves; allies within 10 ft add it by hand")
		"Danger Sense":
			return I18n.t("Danger Sense (Barbarian 2): advantage on Dexterity saves")
		"Evasion":
			return I18n.t("Evasion (Monk / Rogue 7): no damage on a success, half on a failure (effects with half damage)")
		"Gnomish Cunning":
			return I18n.t("Gnomish Cunning (Gnome): advantage on Intelligence, Wisdom and Charisma saves")
	return I18n.t(feature)


static func _signed(v: int) -> String:
	return ("+%d" % v) if v >= 0 else ("−%d" % -v)
