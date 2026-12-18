extends Node
## Tests for rules/char_validate.gd: every issue code of design 2.7 – with the rules helper ON the CharBuild action is
## refused (ok false, doc unchanged), with the helper OFF it is applied and the issue is only a hint. Also: warnings
## (armor/shield training, unknown refs) never refuse, info codes (legacy choices, rules missing/updated, free class),
## deviations, the RulesSchema checks (self-reference "@ac", unknown when gate, newer format) and issue texts.
## Run: DMC_WORKSPACE=<scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_validate_test.gd

const MINI24 := "res://tests/fixtures/sheets/rules_mini_2024.json"
const MINI14 := "res://tests/fixtures/sheets/rules_mini_2014.json"

var failures := 0
var _r24: RuleSet
var _r14: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s (%s), expected %s (%s)" % [msg, a, type_string(typeof(a)), b, type_string(typeof(b))])


func run() -> void:
	check(r24() != null and r14() != null, "mini fixtures load")
	if r24() == null or r14() == null:
		print("rules_validate_test: %d failure(s)" % failures)
		return
	test_ability_codes()
	test_class_codes()
	test_feat_codes()
	test_choice_codes()
	test_spell_codes()
	test_slots_overused()
	test_item_codes()
	test_hp_codes()
	test_warnings_allowed()
	test_info_codes()
	test_deviations()
	test_schema()
	test_texts()
	print("rules_validate_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- helpers

static func load_rs(path: String) -> RuleSet:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return RuleSet.from_data(d, "file") if d is Dictionary else null


func r24() -> RuleSet:
	if _r24 == null:
		_r24 = load_rs(MINI24)
	return _r24


func r14() -> RuleSet:
	if _r14 == null:
		_r14 = load_rs(MINI14)
	return _r14


static func lv(cls: String, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(cls)
	return out


static func mk(rs: RuleSet, classes: Array, ab: Dictionary = {}, extra: Dictionary = {}, helper: bool = true) -> Dictionary:
	var doc := CharBuild.new_doc("T", rs.id, rs.id, helper)
	var sh: Dictionary = doc["sheet"]
	var base := {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10}
	for k: Variant in ab:
		base[k] = ab[k]
	sh["abilities_base"] = base
	var i := 0
	for c: Variant in classes:
		(sh["levels"] as Array).append({"class": str(c), "hp_how": "first" if i == 0 else "avg", "hp": 0})
		i += 1
	for k: Variant in extra:
		sh[k] = extra[k]
	return doc


static func item(uid: String, ref: String, equipped: bool = true, attuned: bool = false, extra: Dictionary = {}) -> Dictionary:
	var it := {"uid": uid, "ref": ref, "base": "", "plus": 0, "name": "", "qty": 1, "equipped": equipped, "attuned": attuned, "effects": [],
		"charges": {"max": 0, "used": 0}, "weight": 0.0, "notes": ""}
	for k: Variant in extra:
		it[k] = extra[k]
	return it


static func helper_off(doc: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	d["sheet"]["helper"] = false
	return d


static func codes(issues: Array) -> Array:
	return issues.map(func(i: Dictionary) -> String: return str(i["code"]))


## Helper on: the action is refused with `code`; helper off: applied (the issue stays visible as a hint).
func strict(code: String, doc: Dictionary, rs: RuleSet, fn: Callable, a: Dictionary) -> Dictionary:
	var before := JSON.stringify(doc)
	var r: Dictionary = fn.call(doc, rs, a)
	check(not bool(r["ok"]), "%s: refused with the helper on" % code)
	check(code in codes(r["errors"]), "%s: reported (got %s)" % [code, codes(r["errors"])])
	check(not str(r["error"]).is_empty(), "%s: refusal has a text" % code)
	eq(JSON.stringify(r["doc"]), before, "%s: refused doc unchanged" % code)
	eq(JSON.stringify(doc), before, "%s: input doc never changed" % code)
	var off := helper_off(doc)
	var r2: Dictionary = fn.call(off, rs, a)
	check(bool(r2["ok"]), "%s: applied with the helper off (%s)" % [code, str(r2["error"])])
	return r2


func issues_of(doc: Dictionary, rs: RuleSet) -> Array:
	return CharCalc.derive(doc, rs)["issues"]

# ---------------------------------------------------------------- codes

func test_ability_codes() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"])
	strict("ability_over_max", doc, rs, CharBuild.set_abilities, {"method": "legacy", "base": {"str": 22, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10}})
	var over := strict("point_buy_over", doc, rs, CharBuild.set_abilities, {"method": "point_buy", "base": {"str": 15, "dex": 15, "con": 15, "int": 15, "wis": 8, "cha": 8}})
	check("point_buy_over" in codes(issues_of(over["doc"], rs)), "point_buy_over stays a hint with the helper off")
	strict("point_buy_range", doc, rs, CharBuild.set_abilities, {"method": "point_buy", "base": {"str": 16, "dex": 8, "con": 8, "int": 8, "wis": 8, "cha": 8}})
	strict("standard_array_mismatch", doc, rs, CharBuild.set_abilities, {"method": "standard", "base": {"str": 15, "dex": 15, "con": 13, "int": 12, "wis": 10, "cha": 8}})
	var ok := CharBuild.set_abilities(doc, rs, {"method": "standard", "base": {"str": 15, "dex": 14, "con": 13, "int": 12, "wis": 10, "cha": 8}})
	check(bool(ok["ok"]), "standard array accepted")
	var pb := CharBuild.set_abilities(doc, rs, {"method": "point_buy", "base": {"str": 15, "dex": 15, "con": 15, "int": 8, "wis": 8, "cha": 8}})
	check(bool(pb["ok"]), "point buy 27 accepted")
	var manual := CharBuild.set_abilities(doc, rs, {"method": "manual", "base": {"str": 18, "dex": 18, "con": 18, "int": 18, "wis": 18, "cha": 18}})
	check(not bool(manual["ok"]), "manual 18s refused with the helper on")
	check(bool(CharBuild.set_abilities(helper_off(doc), rs, {"method": "manual", "base": {"str": 18, "dex": 18, "con": 18, "int": 18, "wis": 18, "cha": 18}})["ok"]),
		"manual 18s allowed with the helper off")
	var rolled := CharBuild.set_abilities(doc, rs, {"method": "roll", "rolls": [[6, 6, 6, 1], [5, 5, 5, 1], [4, 4, 4, 1], [3, 3, 3, 1], [2, 2, 2, 1], [1, 1, 1, 1]],
		"base": {"str": 18, "dex": 15, "con": 12, "int": 9, "wis": 6, "cha": 3}})
	check(bool(rolled["ok"]), "rolled scores used once each accepted")
	var bad_roll := CharBuild.set_abilities(doc, rs, {"method": "roll", "rolls": [[6, 6, 6, 1], [5, 5, 5, 1], [4, 4, 4, 1], [3, 3, 3, 1], [2, 2, 2, 1], [1, 1, 1, 1]],
		"base": {"str": 18, "dex": 18, "con": 12, "int": 9, "wis": 6, "cha": 3}})
	check(not bool(bad_roll["ok"]), "a roll used twice refused")
	# 2024 background ASI only among the background's abilities
	var bg := mk(rs, ["fighter"], {}, {"background": {"ref": "soldier", "name": "", "asi": {}}})
	strict("choice_invalid", bg, rs, CharBuild.set_background, {"ref": "soldier", "asi": {"wis": 2, "str": 1}})
	check(bool(CharBuild.set_background(bg, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}})["ok"]), "soldier +2 STR +1 CON accepted")


func test_class_codes() -> void:
	var rs := r24()
	var f := mk(rs, ["fighter"], {"str": 14, "int": 8})
	strict("mc_prereq", f, rs, CharBuild.add_level, {"class": "wizard", "hp_how": "avg"})
	f["sheet"]["abilities_base"]["int"] = 13
	check(bool(CharBuild.add_level(f, rs, {"class": "wizard", "hp_how": "avg"})["ok"]), "wizard multiclass with INT 13")
	strict("subclass_level", mk(rs, ["fighter"]), rs, CharBuild.set_subclass, {"class": "fighter", "ref": "champion"})
	check(bool(CharBuild.set_subclass(mk(rs, lv("fighter", 3)), rs, {"class": "fighter", "ref": "champion"})["ok"]), "subclass at level 3")
	strict("subclass_wrong_class", mk(rs, lv("fighter", 3)), rs, CharBuild.set_subclass, {"class": "fighter", "ref": "life-domain"})
	# 2014 cleric: domain at level 1
	check(bool(CharBuild.set_subclass(mk(r14(), ["cleric"]), r14(), {"class": "cleric", "ref": "life-domain"})["ok"]), "2014 domain at level 1")
	# ASI only at ASI levels
	strict("asi_not_at_level", mk(rs, lv("fighter", 3)), rs, CharBuild.add_feat, {"ref": "grappler", "from": "level:3", "class": "fighter"})
	var bad_asi := mk(rs, lv("fighter", 3))
	var r := CharBuild.add_level(bad_asi, rs, {"class": "fighter", "hp_how": "avg", "asi": {"str": 3}})
	check(not bool(r["ok"]), "an ASI of +3 refused")
	var good := CharBuild.add_level(bad_asi, rs, {"class": "fighter", "hp_how": "avg", "asi": {"str": 1, "con": 1}})
	check(bool(good["ok"]), "level 4 ASI +1/+1 accepted")


func test_feat_codes() -> void:
	var rs := r24()
	var weak := mk(rs, lv("fighter", 4), {"str": 12, "dex": 12})
	strict("feat_prereq", weak, rs, CharBuild.add_feat, {"ref": "grappler", "from": "level:4", "class": "fighter"})
	var strong := mk(rs, lv("fighter", 4), {"str": 13, "dex": 12})
	check(bool(CharBuild.add_feat(strong, rs, {"ref": "grappler", "from": "level:4", "class": "fighter"})["ok"]), "grappler with STR 13")
	var low := mk(rs, lv("fighter", 3), {"str": 15})
	check(not bool(CharBuild.add_feat(low, rs, {"ref": "grappler", "from": "manual"})["ok"]), "grappler needs level 4")
	var alert := mk(rs, ["fighter"], {}, {"feats": [{"ref": "alert", "from": "manual", "choices": {}}]})
	strict("feat_repeat", alert, rs, CharBuild.add_feat, {"ref": "alert", "from": "manual"})
	check(bool(CharBuild.add_feat(mk(rs, ["fighter"]), rs, {"ref": "alert", "from": "manual"})["ok"]), "alert without prerequisite")
	var fa := CharValidate.feat_allowed(weak, rs, CharCalc.derive(weak, rs), "grappler", 4)
	check(not bool(fa["ok"]) and str(fa["reason"]) == "prereq", "feat_allowed: prerequisite missing")
	var fs := mk(rs, ["wizard"])
	check(not bool(CharValidate.feat_allowed(fs, rs, CharCalc.derive(fs, rs), "defense", 1)["ok"]), "fighting style feat needs the feature")


func test_choice_codes() -> void:
	var rs := r24()
	var f := mk(rs, ["fighter"])
	strict("choice_invalid", f, rs, CharBuild.set_choice, {"id": "fighter:skills", "values": ["arcana", "athletics"]})
	check(not bool(CharBuild.set_choice(f, rs, {"id": "fighter:skills", "values": ["athletics", "athletics"]})["ok"]), "duplicate choice refused")
	check(not bool(CharBuild.set_choice(f, rs, {"id": "fighter:skills", "values": ["athletics", "perception", "survival"]})["ok"]), "too many refused")
	check(bool(CharBuild.set_choice(f, rs, {"id": "fighter:skills", "values": ["athletics", "perception"]})["ok"]), "valid choice accepted")
	# choice_missing is a warning and never blocks
	var iss := issues_of(f, rs)
	var miss: Array = iss.filter(func(i: Dictionary) -> bool: return str(i["code"]) == "choice_missing")
	check(not miss.is_empty() and miss.all(func(i: Dictionary) -> bool: return str(i["sev"]) == "warn"), "choice_missing is a warning")
	var off := helper_off(f)
	var on := CharBuild.set_helper(off, rs, {"on": true})
	check(bool(on["ok"]), "open choices do not block switching the helper on")
	# legacy_until: choices at levels ≤ legacy_until are info choice_legacy
	var legacy := mk(rs, lv("fighter", 5), {}, {"legacy_until": 5})
	var li := issues_of(legacy, rs)
	check(not ("choice_missing" in codes(li)), "legacy: no choice_missing")
	check("choice_legacy" in codes(li), "legacy: choice_legacy")
	check(li.filter(func(i: Dictionary) -> bool: return str(i["code"]) == "choice_legacy").all(func(i: Dictionary) -> bool: return str(i["sev"]) == "info"),
		"choice_legacy is info")
	legacy["sheet"]["legacy_until"] = 3
	var li2 := issues_of(legacy, rs)
	check((li2.filter(func(i: Dictionary) -> bool: return str(i["code"]) == "choice_missing") as Array).any(func(i: Dictionary) -> bool: return str(i["key"]) == "choices.fighter:asi:4"),
		"the level-4 ASI after legacy_until 3 is missing")
	# species lineage / size
	var spc := mk(rs, ["fighter"])
	check(not bool(CharBuild.set_species(spc, rs, {"ref": "elf", "lineage": "hill-dwarf"})["ok"]), "foreign lineage refused")
	check(not bool(CharBuild.set_species(spc, rs, {"ref": "dwarf", "size": "small"})["ok"]), "dwarf cannot be small")
	check(bool(CharBuild.set_species(spc, rs, {"ref": "human", "size": "small"})["ok"]), "human may be small")
	# ASI feat: the same ability twice is allowed (same)
	var asi_feat := mk(rs, lv("fighter", 4), {"str": 14})
	var ra := CharBuild.add_feat(asi_feat, rs, {"ref": "ability-score-improvement", "from": "level:4", "class": "fighter",
		"choices": {"feat:ability-score-improvement:asi": ["str", "str"]}})
	check(bool(ra["ok"]), "ASI feat +2 to one ability (%s)" % str(ra["error"]))
	if bool(ra["ok"]):
		eq(int(CharCalc.derive(ra["doc"], rs)["abilities"]["str"]["score"]), 16, "ASI feat +2 STR")


func test_spell_codes() -> void:
	var rs := r24()
	var w := mk(rs, ["wizard"], {"int": 16})
	strict("spell_not_on_list", w, rs, CharBuild.add_spell, {"ref": "cure-wounds", "class": "wizard", "state": "prepared"})
	strict("spell_level_too_high", w, rs, CharBuild.add_spell, {"ref": "fireball", "class": "wizard", "state": "prepared"})
	check(bool(CharBuild.add_spell(w, rs, {"ref": "magic-missile", "class": "wizard", "state": "prepared"})["ok"]), "magic missile accepted")
	var full := mk(rs, ["wizard"], {"int": 16}, {"spells": [sp("magic-missile", "wizard"), sp("shield", "wizard"), sp("mage-armor", "wizard"), sp("sleep", "wizard")]})
	strict("too_many_prepared", full, rs, CharBuild.add_spell, {"ref": "thunderwave", "class": "wizard", "state": "prepared"})
	check(bool(CharBuild.add_spell(full, rs, {"ref": "thunderwave", "class": "wizard", "state": "known"})["ok"]), "an unprepared spellbook spell is not counted")
	var cants := mk(rs, ["wizard"], {"int": 16}, {"spells": [sp("fire-bolt", "wizard", "known"), sp("light", "wizard", "known"), sp("prestidigitation", "wizard", "known")]})
	strict("too_many_cantrips", cants, rs, CharBuild.add_spell, {"ref": "dancing-lights", "class": "wizard", "state": "known"})
	var r := r14()
	var bard := mk(r, ["bard"], {"cha": 14}, {"spells": [sp("sleep", "bard", "known"), sp("thunderwave", "bard", "known"), sp("charm-person", "bard", "known"),
		sp("healing-word", "bard", "known")]})
	strict("too_many_known", bard, r, CharBuild.add_spell, {"ref": "cure-wounds", "class": "bard", "state": "known"})
	# spell_allowed for pickers
	var d := CharCalc.derive(w, rs)
	check(not bool(CharValidate.spell_allowed(w, rs, d, rs.spell("fireball"), "wizard")["ok"]), "fireball not allowed at wizard 1")
	check(not bool(CharValidate.spell_allowed(w, rs, d, rs.spell("healing-word"), "wizard")["ok"]), "healing word not on the wizard list")
	check(bool(CharValidate.spell_allowed(w, rs, d, rs.spell("magic-missile"), "wizard")["ok"]), "magic missile allowed")
	# always-prepared subclass spells do not count and need no list
	var life := mk(rs, lv("cleric", 3), {"wis": 16}, {"subclasses": {"cleric": "life-domain"}})
	var dl := CharCalc.derive(life, rs)
	check((dl["spells"] as Array).any(func(s: Dictionary) -> bool: return str(s["ref"]) == "aid" and bool(s["always"])), "life domain spells always prepared")
	check(not CharValidate.has_error(dl["issues"]), "domain spells give no error")


static func sp(ref: String, cls: String, state: String = "prepared") -> Dictionary:
	return {"ref": ref, "name": "", "class": cls, "state": state, "src": "class", "note": ""}


func test_slots_overused() -> void:
	var rs := r24()
	var w := mk(rs, ["wizard"], {"int": 16}, {"slots_used": {"1": 3}})
	check("slots_overused" in codes(issues_of(w, rs)), "slots_overused")
	w["sheet"]["slots_used"] = {"1": 2}
	check(not ("slots_overused" in codes(issues_of(w, rs))), "all slots used is fine")
	var wl := mk(rs, ["warlock"], {"cha": 14}, {"pact_used": 2})
	check("slots_overused" in codes(issues_of(wl, rs)), "pact slots overused")


func test_item_codes() -> void:
	var rs := r24()
	var items := [item("a", "magic_item:ring-of-protection", true, true), item("b", "magic_item:amulet-of-health", true, true),
		item("c", "magic_item:bracers-of-defense", true, true), item("d", "magic_item:cloak-of-elvenkind", true, false)]
	var doc := mk(rs, ["fighter"], {}, {"items": items})
	strict("attunement_over", doc, rs, CharBuild.update_item, {"uid": "d", "attuned": true})
	var ia := CharValidate.item_allowed(doc, rs, (doc["sheet"]["items"] as Array)[3].merged({"attuned": true}, true))
	check(not bool(ia["ok"]) and str(ia["reason"]) == "attunement_over", "item_allowed: 4th attunement")
	var bag := mk(rs, ["fighter"], {}, {"items": [item("a", "magic_item:bag-of-holding")]})
	strict("attune_not_required", bag, rs, CharBuild.update_item, {"uid": "a", "attuned": true})
	var rod := mk(rs, ["fighter"], {}, {"items": [item("a", "magic_item:rod-of-the-pact-keeper-1")]})
	strict("attune_class", rod, rs, CharBuild.update_item, {"uid": "a", "attuned": true})
	var wl := mk(rs, ["warlock"], {"cha": 14}, {"items": [item("a", "magic_item:rod-of-the-pact-keeper-1")]})
	check(bool(CharBuild.update_item(wl, rs, {"uid": "a", "attuned": true})["ok"]), "a warlock attunes the rod")
	var wpn := mk(rs, ["fighter"], {}, {"items": [item("a", "magic_item:weapon-1-2-or-3", true, false, {"base": "item:longsword", "plus": 1})]})
	strict("plus_invalid", wpn, rs, CharBuild.update_item, {"uid": "a", "plus": 4})
	check(bool(CharBuild.update_item(wpn, rs, {"uid": "a", "plus": 3})["ok"]), "+3 is a listed value")
	check(not bool(CharBuild.add_item(mk(rs, ["fighter"]), rs, {"ref": "magic_item:weapon-1-2-or-3", "base": "item:longsword", "plus": 0})["ok"]),
		"a variant item needs its +N")


func test_hp_codes() -> void:
	var rs := r24()
	var f := mk(rs, ["fighter"])
	var r := strict("hp_roll_out_of_range", f, rs, CharBuild.add_level, {"class": "fighter", "hp_how": "roll", "hp_roll": 11})
	check("hp_roll_out_of_range" in codes(issues_of(r["doc"], rs)), "out-of-range roll stays visible with the helper off")
	strict("hp_max_not_allowed", f, rs, CharBuild.add_level, {"class": "fighter", "hp_how": "max"})
	check(bool(CharBuild.add_level(f, rs, {"class": "fighter", "hp_how": "roll", "hp_roll": 10})["ok"]), "a roll of 10 on d10")


func test_warnings_allowed() -> void:
	var rs := r24()
	var w := mk(rs, ["wizard"], {}, {"items": [item("a", "item:chain-mail", false), item("b", "item:shield", false)]})
	var r := CharBuild.update_item(w, rs, {"uid": "a", "equipped": true})
	check(bool(r["ok"]), "wearing armor without training is allowed")
	check("armor_unproficient" in codes(r["errors"]), "armor_unproficient warned")
	var r2 := CharBuild.update_item(w, rs, {"uid": "b", "equipped": true})
	check(bool(r2["ok"]) and "shield_unproficient" in codes(r2["errors"]), "shield_unproficient warned")
	var r3 := CharBuild.add_item(w, rs, {"ref": "item:no-such-thing"})
	check(bool(r3["ok"]) and "unknown_ref" in codes(r3["errors"]), "unknown_ref is a warning")
	var r4 := CharBuild.add_item(w, rs, {"name": "Grandmother's locket"})
	check(bool(r4["ok"]) and r4["errors"].is_empty(), "a free item")


func test_info_codes() -> void:
	var rs := r24()
	var free := CharBuild.new_doc("T", "dnd5e-2014", "dnd5e-2014", true)
	var fi := CharCalc.derive(free, null)["issues"] as Array
	check("rules_missing" in codes(fi), "rules_missing without the package")
	check(fi.filter(func(i: Dictionary) -> bool: return str(i["code"]) == "rules_missing").all(func(i: Dictionary) -> bool: return str(i["sev"]) == "info"),
		"rules_missing is info")
	check(CharValidate.text(fi.filter(func(i: Dictionary) -> bool: return str(i["code"]) == "rules_missing")[0]).contains("5E 2014"), "rules_missing names the package")
	var upd := mk(rs, ["fighter"], {}, {"rules_version": "0.9.0"})
	check("rules_updated" in codes(issues_of(upd, rs)), "rules_updated")
	var fc := mk(rs, [], {}, {"classes_free": [{"name": "Witch hunter", "level": 3}]})
	var fci := issues_of(fc, rs)
	check("free_class" in codes(fci), "free_class info")
	eq(int(CharCalc.derive(fc, rs)["level"]), 3, "free class levels count")
	eq(str(CharCalc.derive(fc, rs)["class_text"]), "Witch hunter", "free class text")
	var unk := mk(rs, ["fighter"], {}, {"species": {"ref": "dragon-turtle", "name": "", "lineage": "", "size": ""}})
	check("unknown_ref" in codes(issues_of(unk, rs)), "unknown species")


func test_deviations() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"], {"dex": 14}, {"overrides": {"ac": {"value": 18, "rule": 16, "origin": "import", "mode": "offset"},
		"class_text": {"value": "Kämpferin", "rule": "Kämpfer", "origin": "import", "mode": "pin"}},
		"profs_extra": {"skills": {}, "saves": [{"key": "wis", "origin": "import"}], "armor": [], "weapons": [], "tools": [], "languages": []},
		"profs_removed": {"saves": ["con"]}})
	var d := CharCalc.derive(doc, rs)
	var dv := CharValidate.deviations(doc, d)
	var ac: Array = dv.filter(func(x: Dictionary) -> bool: return str(x["key"]) == "ac")
	check(ac.size() == 1 and int(ac[0]["rule"]) == 12 and int(ac[0]["value"]) == 14, "offset deviation: rule 12, effective 12 + 2")
	check(dv.any(func(x: Dictionary) -> bool: return str(x["key"]) == "class_text" and str(x["value"]) == "Kämpferin"), "text pin deviation")
	check(dv.any(func(x: Dictionary) -> bool: return str(x["kind"]) == "prof_extra" and str(x["key"]) == "save.wis"), "imported extra save")
	check(dv.any(func(x: Dictionary) -> bool: return str(x["kind"]) == "prof_removed" and str(x["key"]) == "save.con"), "removed save")
	eq(d["save_proficiencies"], ["str", "wis"], "saves: + wis − con")
	check((d["issues"] as Array).filter(func(i: Dictionary) -> bool: return str(i["sev"]) == "deviation").size() == 4, "four deviation issues")
	# with the helper on a value can only be removed
	var r := CharBuild.set_override(doc, rs, {"key": "ac", "value": 20})
	check(not bool(r["ok"]) and "helper_locked" in codes(r["errors"]), "set_override refused with the helper on")
	var r2 := CharBuild.set_override(doc, rs, {"key": "ac", "value": null})
	check(bool(r2["ok"]) and not (r2["doc"]["sheet"]["overrides"] as Dictionary).has("ac"), "override removed")


func test_schema() -> void:
	var base: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MINI24))
	eq(RulesSchema.check(base), [] as Array[String], "the 2024 mini fixture is valid")
	eq(RulesSchema.check(JSON.parse_string(FileAccess.get_file_as_string(MINI14))), [] as Array[String], "the 2014 mini fixture is valid")
	var self_ref: Dictionary = base.duplicate(true)
	self_ref["feats"]["alert"]["effects"] = [{"op": "bonus", "target": "ac", "value": "@ac"}]
	var e1 := RulesSchema.check(self_ref)
	check(e1.any(func(e: String) -> bool: return e.contains("@ac")), "value @ac is rejected (%s)" % str(e1))
	check(RuleSet.from_data(self_ref) == null, "from_data refuses it")
	for bad: Variant in ["@hp.max", "@calc.x", "@mod.luck", "pb", {"ref": "@ac"}, {"ref": "@pb", "div": 0}, {"ref": "@pb", "zap": 1}]:
		check(not RulesSchema.value_spec_error(bad).is_empty(), "value spec %s rejected" % str(bad))
	for good: Variant in [2, "@pb", "@level", "@mod.cha", "@score.str", "@class.monk", "@class_col.fighter.second_wind", "@plus", "@caster_level",
			{"ref": "@mod.cha", "min": 1}, {"ref": "@class.paladin", "mul": 5}]:
		eq(RulesSchema.value_spec_error(good), "", "value spec %s valid" % str(good))
	var gate: Dictionary = base.duplicate(true)
	gate["feats"]["defense"]["effects"] = [{"op": "bonus", "target": "ac", "value": 1, "when": ["moonlight"]}]
	check(RulesSchema.check(gate).any(func(e: String) -> bool: return e.contains("moonlight")), "unknown when gate rejected")
	var op: Dictionary = base.duplicate(true)
	op["feats"]["alert"]["effects"] = [{"op": "eval", "code": "OS.get_name()"}]
	check(not RulesSchema.check(op).is_empty(), "unknown op rejected")
	var tgt: Dictionary = base.duplicate(true)
	tgt["feats"]["alert"]["effects"] = [{"op": "bonus", "target": "hp.max", "value": 1}]
	check(not RulesSchema.check(tgt).is_empty(), "unknown target rejected")
	var newer: Dictionary = base.duplicate(true)
	newer["format_version"] = RulesSchema.FORMAT_VERSION + 1
	eq(RulesSchema.check(newer), ["This rules package needs a newer Table Imp."] as Array[String], "newer format refused")
	var ref: Dictionary = base.duplicate(true)
	(ref["classes"]["fighter"]["levels"][0]["f"] as Array).append("no-such-feature")
	check(RulesSchema.check(ref).any(func(e: String) -> bool: return e.contains("no-such-feature")), "unknown feature ref")
	var swap: Dictionary = base.duplicate(true)
	(swap["classes"]["wizard"]["cast"] as Dictionary).erase("swap")
	check(not RulesSchema.check(swap).is_empty(), "a caster without swap modes")
	var eq_bad: Dictionary = base.duplicate(true)
	eq_bad["classes"]["fighter"]["equip"] = {"gp": 5}
	check(not RulesSchema.check(eq_bad).is_empty(), "equip without options or groups")
	var item_bad: Dictionary = base.duplicate(true)
	(item_bad["classes"]["fighter"]["equip"]["options"][0]["items"] as Array).append({"ref": "lightsaber"})
	check(not RulesSchema.check(item_bad).is_empty(), "unknown equipment ref")
	var many: Dictionary = base.duplicate(true)
	for i in 65:
		many["classes"]["c%d" % i] = {"name": "x", "hd": 8}
	check(not RulesSchema.check(many).is_empty(), "too many classes")
	check(not RulesSchema.check(base, RulesSchema.MAX_BYTES + 1).is_empty(), "file over 2 MB")
	var long_name: Dictionary = base.duplicate(true)
	long_name["feats"]["alert"]["name"] = "x".repeat(81)
	check(not RulesSchema.check(long_name).is_empty(), "name over 80 characters")


func test_texts() -> void:
	var prev := I18n.language
	var iss := CharValidate.issue("error", "too_many_prepared", "spells.wizard", ["Wizard", 5, 4])
	eq(CharValidate.text(iss), "Wizard: 5 of 4 prepared spells.", "English issue text")
	I18n.setup("de")
	check(CharValidate.text(iss).contains("vorbereitet"), "German issue text (%s)" % CharValidate.text(iss))
	for code: Variant in CharValidate.MSG:
		check(I18n.t(str(CharValidate.MSG[code])) != str(CharValidate.MSG[code]), "German text for %s" % str(code))
	I18n.setup(prev)
