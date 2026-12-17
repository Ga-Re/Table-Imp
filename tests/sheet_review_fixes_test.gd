extends Node
## Regression tests for the review findings on the character sheet / rules helper (December 2026): ability increase order,
## data fixes of the official rules packages (wizard prepared column, Goliath carrying capacity, short_one resources, Font
## of Inspiration, Remarkable Athlete, Faerie Fire, dwarf speed), Jack of All Trades per edition, untrained shields,
## expertise without proficiency, Magic Initiate's ability, level-up spell states, ability overrides in the derive,
## migration offsets/pins and new characters without rules data, and the views around them.
## Uses the official packages in official-packages/ (read directly, and installed into the isolated test workspace).
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_review_fixes_test.gd

const R24 := "res://official-packages/rules-dnd5e-2024.json"
const R14 := "res://official-packages/rules-dnd5e-2014.json"

var failures := 0
var r24: RuleSet
var r14: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	I18n.setup("en")
	r24 = _load(R24)
	r14 = _load(R14)
	check(r24 != null and r14 != null, "official rules packages load")
	if r24 == null or r14 == null:
		print("sheet_review_fixes_test: %d failure(s)" % failures)
		return
	test_asi_order()
	test_wizard_prepared()
	test_goliath_carry()
	test_jack_of_all_trades()
	test_short_one()
	test_level_up_spell_state()
	test_expertise_needs_proficiency()
	test_shield_training()
	test_magic_initiate_ability()
	test_dwarf_heavy_armor()
	test_faerie_fire()
	test_font_and_remarkable_athlete()
	test_ability_override_in_derive()
	# migration, sessions and views: the packages installed into the isolated workspace
	for path: String in [R24, R14]:
		var ir := RuleSets.install_file(path, "official")
		check(bool(ir.get("ok", false)), "install %s: %s" % [path, str(ir.get("error", ""))])
	test_import_offset_sources()
	test_migration_ability_pins_first()
	test_new_character_without_rules()
	test_text_pins_survive_language_switch()
	await test_add_panel_filters_follow_helper()
	test_step_spells_homebrew()
	await test_sheet_window_design_change()
	await test_sidebar_narrow()
	test_level_tip_rules_missing()
	SheetWindow.close_all()
	await get_tree().process_frame
	print("sheet_review_fixes_test: %d failure(s)" % failures)


static func _load(path: String) -> RuleSet:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return RuleSet.from_data(d, "file") if d is Dictionary else null


## A character with class levels (in order), base scores and sheet keys (rules_calc_test style).
static func mk(rs: RuleSet, classes: Array, ab: Dictionary = {}, extra: Dictionary = {}) -> Dictionary:
	var doc := CharBuild.new_doc("T", rs.id, rs.id, true)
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


static func lv(cls: String, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(cls)
	return out


static func item(ref: String, equipped: bool = true) -> Dictionary:
	return {"uid": "u" + ref.replace(":", "_"), "ref": ref, "base": "", "plus": 0, "name": "", "qty": 1, "equipped": equipped, "attuned": false,
		"effects": [], "charges": {"max": 0, "used": 0}, "weight": 0.0, "notes": ""}


static func codes(issues: Variant) -> Array:
	var out: Array = []
	for i: Variant in (issues if issues is Array else []):
		out.append(str((i as Dictionary).get("code", "")))
	return out


static func score(d: Dictionary, a: String) -> int:
	return int(d["abilities"][a]["score"])

# ---------------------------------------------------------------- rules

## Primal Champion (cap 25) and an Epic Boon are collected before the ASIs: the increases must still apply in level order.
func test_asi_order() -> void:
	var doc := mk(r24, lv("barbarian", 20), {"str": 15, "dex": 14, "con": 13},
		{"background": {"ref": "soldier", "name": "", "asi": {"str": 1, "dex": 1, "con": 1}},
		"asi": [{"at": 4, "class": "barbarian", "inc": {"str": 2}}, {"at": 8, "class": "barbarian", "inc": {"str": 2}},
			{"at": 12, "class": "barbarian", "inc": {"con": 2}}, {"at": 16, "class": "barbarian", "inc": {"con": 2}}]})
	var d := CharCalc.derive(doc, r24)
	eq(score(d, "str"), 24, "2024 barbarian 20: STR 15+1+2+2 then Primal Champion +4")
	eq(score(d, "con"), 22, "2024 barbarian 20: CON 13+1+2+2 then Primal Champion +4")
	check(not bool(d["abilities"]["str"]["over"]), "STR 24 is within the Primal Champion cap")
	# 2014: Half-Orc (+2 STR, +1 CON), ASIs up to 20, then +4 / +4 (cap 24)
	var d14 := CharCalc.derive(mk(r14, lv("barbarian", 20), {"str": 15, "con": 13},
		{"species": {"ref": "half-orc", "name": "", "lineage": "", "size": ""},
		"asi": [{"at": 4, "class": "barbarian", "inc": {"str": 2}}, {"at": 8, "class": "barbarian", "inc": {"str": 1, "con": 1}},
			{"at": 12, "class": "barbarian", "inc": {"con": 2}}, {"at": 16, "class": "barbarian", "inc": {"con": 2}},
			{"at": 19, "class": "barbarian", "inc": {"con": 2}}]}), r14)
	eq(score(d14, "str"), 24, "2014 half-orc barbarian 20: STR 20 + Primal Champion")
	eq(score(d14, "con"), 24, "2014 half-orc barbarian 20: CON 20 + Primal Champion")


func test_wizard_prepared() -> void:
	var want := [4, 5, 6, 7, 9, 10, 11, 12, 14, 15, 16, 16, 17, 18, 19, 21, 22, 23, 24, 25]
	for i in 20:
		eq(r24.adapter.prepared_max(r24, "wizard", i + 1, 5), want[i], "2024 wizard prepared spells at level %d" % (i + 1))
	eq(r24.adapter.prepared_max(r24, "cleric", 20, 5), 22, "2024 cleric keeps its own column")


func test_goliath_carry() -> void:
	var d := CharCalc.derive(mk(r24, ["bard"], {"str": 8}, {"species": {"ref": "goliath", "name": "", "lineage": "", "size": ""}}), r24)
	eq(d["carry"]["capacity"], 240.0, "2024 goliath STR 8 carries 8 × 30 lb")
	var h := CharCalc.derive(mk(r24, ["bard"], {"str": 8}, {"species": {"ref": "human", "name": "", "lineage": "", "size": "medium"}}), r24)
	eq(h["carry"]["capacity"], 120.0, "a human STR 8 carries 8 × 15 lb")


## 2024 Jack of All Trades: skill checks only; 2014: every untrained check, Initiative included.
func test_jack_of_all_trades() -> void:
	var d := CharCalc.derive(mk(r24, lv("bard", 2), {"str": 8, "dex": 14}), r24)
	eq(d["init"]["bonus"], 2, "2024 bard 2: no Jack of All Trades on Initiative")
	eq(d["checks"]["str"], -1, "2024 bard 2: no Jack of All Trades on a raw Strength check")
	eq(d["skills"]["athletics"]["bonus"], 0, "2024 bard 2: Jack of All Trades on Athletics")
	var d14 := CharCalc.derive(mk(r14, lv("bard", 2), {"str": 8, "dex": 14}), r14)
	eq(d14["init"]["bonus"], 3, "2014 bard 2: Jack of All Trades on Initiative")
	eq(d14["checks"]["str"], 0, "2014 bard 2: Jack of All Trades on a raw Strength check")


## 2024 Second Wind / Rage: one use back on a short rest, all on a long rest.
func test_short_one() -> void:
	var doc := mk(r24, lv("fighter", 5), {"con": 14}, {"resources": {"second-wind": {"used": 3}, "action-surge": {"used": 1}}})
	var d := CharCalc.derive(doc, r24)
	var sw := {}
	for r: Dictionary in d["resources"]:
		if str(r["id"]) == "second-wind":
			sw = r
	eq(sw.get("reset"), "short_one", "2024 Second Wind resets one use on a short rest")
	var r := SheetActions.short_rest(doc, r24, d, {})
	check(bool(r["ok"]), "short rest ok")
	eq(doc["sheet"]["resources"]["second-wind"]["used"], 2, "short rest: one Second Wind use back")
	eq(doc["sheet"]["resources"]["action-surge"]["used"], 0, "short rest: Action Surge back completely")
	SheetActions.long_rest(doc, r24, CharCalc.derive(doc, r24), {})
	eq(doc["sheet"]["resources"]["second-wind"]["used"], 0, "long rest: every Second Wind use back")
	var bb := mk(r24, lv("barbarian", 6), {}, {"resources": {"rage": {"used": 4}}})
	SheetActions.short_rest(bb, r24, CharCalc.derive(bb, r24), {})
	eq(bb["sheet"]["resources"]["rage"]["used"], 3, "2024 barbarian 6: one Rage back on a short rest")
	var b14 := mk(r14, lv("barbarian", 6), {}, {"resources": {"rage": {"used": 4}}})
	SheetActions.short_rest(b14, r14, CharCalc.derive(b14, r14), {})
	eq(b14["sheet"]["resources"]["rage"]["used"], 4, "2014 barbarian: no Rage back on a short rest")


## add_level gives new spells the same default state as add_spell (2014 known casters: known).
func test_level_up_spell_state() -> void:
	var doc := mk(r14, lv("bard", 3), {"cha": 16})
	for s: String in ["vicious-mockery", "friends", "healing-word", "charm-person", "sleep", "heroism", "thunderwave"]:
		doc = CharBuild.apply_raw(doc, r14, "add_spell", {"ref": s, "class": "bard"})["doc"]
	var r := CharBuild.add_level(doc, r14, {"class": "bard", "spells": {"add": ["hold-person", "shatter", "silence", "invisibility"]}})
	check(not bool(r["ok"]), "2014 bard 4 with 10 known spells (max 7) is refused")
	check("too_many_known" in codes(r.get("errors", [])), "the refusal is too_many_known")
	var r2 := CharBuild.add_level(doc, r14, {"class": "bard", "spells": {"add": ["hold-person"]}})
	check(bool(r2["ok"]), "2014 bard 4 with one new known spell is fine: %s" % str(codes(r2.get("errors", []))))
	if bool(r2["ok"]):
		var st := ""
		for s: Dictionary in r2["doc"]["sheet"]["spells"]:
			if str(s["ref"]) == "hold-person":
				st = str(s["state"])
		eq(st, "known", "a spell added on a 2014 bard level-up is known, not prepared")


## Expertise only in skills the character is proficient in.
func test_expertise_needs_proficiency() -> void:
	var doc := CharBuild.new_doc("R", r24.id, r24.id, true)
	doc = CharBuild.set_abilities(doc, r24, {"method": "standard", "base": {"str": 8, "dex": 15, "con": 13, "int": 14, "wis": 12, "cha": 10}})["doc"]
	var bad := CharBuild.add_level(doc, r24, {"class": "rogue", "choices": {"rogue:skills": ["stealth", "acrobatics", "perception", "insight"],
		"rogue:expertise:1": ["stealth", "athletics"]}})
	check(not bool(bad["ok"]), "rogue expertise in untrained Athletics is refused")
	check("choice_invalid" in codes(bad.get("errors", [])), "refused as choice_invalid")
	var good := CharBuild.add_level(doc, r24, {"class": "rogue", "choices": {"rogue:skills": ["stealth", "acrobatics", "perception", "insight"],
		"rogue:expertise:1": ["stealth", "perception"]}})
	check(bool(good["ok"]), "rogue expertise in trained skills is fine")
	if bool(good["ok"]):
		var d := CharCalc.derive(good["doc"], r24)
		eq(d["skills"]["stealth"]["prof"], 2.0, "expertise doubles a trained skill")
		var exp: Dictionary = {}
		for c: Dictionary in d["choices"]:
			if str(c["id"]) == "rogue:expertise:1":
				exp = c
		check(not ("athletics" in exp.get("from", [])) and "stealth" in exp.get("from", []), "the expertise list holds trained skills only")
	# free derive path: a hand-made sheet with an untrained expertise pick gets no double bonus
	var raw := mk(r14, lv("bard", 3), {"cha": 16}, {"choices": {"bard:skills": ["persuasion", "deception", "performance"],
		"bard:expertise:3": ["persuasion", "athletics"]}})
	var d14 := CharCalc.derive(raw, r14)
	eq(d14["skills"]["athletics"]["bonus"], 1, "2014 bard 3: untrained Athletics stays at Jack of All Trades (+1)")
	check("choice_invalid" in codes(d14["issues"]), "the untrained expertise pick is an invalid choice")


func test_shield_training() -> void:
	var doc := mk(r24, ["wizard"], {"dex": 14}, {"items": [item("item:shield")]})
	var d := CharCalc.derive(doc, r24)
	eq(d["ac"]["value"], 12, "2024 wizard with a shield but no training: no shield AC")
	check("shield_unproficient" in codes(d["issues"]), "2024: warning no AC bonus")
	var d14 := CharCalc.derive(mk(r14, ["wizard"], {"dex": 14}, {"items": [item("item:shield")]}), r14)
	eq(d14["ac"]["value"], 14, "2014 wizard with a shield: the shield still counts")
	check("armor_unproficient" in codes(d14["issues"]) and not ("shield_unproficient" in codes(d14["issues"])),
		"2014: the untrained-armor warning (disadvantage, no spellcasting) instead of 'no AC bonus'")
	var df := CharCalc.derive(mk(r24, ["fighter"], {"dex": 14}, {"items": [item("item:shield")]}), r24)
	eq(df["ac"]["value"], 14, "2024 fighter with shield training: +2")


func test_magic_initiate_ability() -> void:
	var doc := CharBuild.new_doc("MI", r24.id, r24.id, true)
	doc = CharBuild.set_abilities(doc, r24, {"method": "standard", "base": {"str": 15, "dex": 13, "con": 14, "int": 8, "wis": 12, "cha": 10}})["doc"]
	doc = CharBuild.set_background(doc, r24, {"ref": "acolyte", "asi": {"wis": 2, "cha": 1}, "choices": {"feat:magic-initiate:cantrips": ["guidance", "sacred-flame"],
		"feat:magic-initiate:spell": ["guiding-bolt"], "feat:magic-initiate:ability": ["wis"]}})["doc"]
	doc = CharBuild.add_level(doc, r24, {"class": "fighter"})["doc"]
	var d := CharCalc.derive(doc, r24)
	var by := {}
	for s: Dictionary in d["spells"]:
		by[str(s["ref"])] = s
	check(by.has("sacred-flame") and by.has("guiding-bolt"), "Magic Initiate spells are listed")
	eq(by.get("sacred-flame", {}).get("dc"), 12, "Sacred Flame DC 8 + 2 + WIS 2")
	eq(by.get("guiding-bolt", {}).get("attack_bonus"), 4, "Guiding Bolt attack +4")
	var row := {}
	for a: Dictionary in d["attacks"]:
		if str(a["ref"]) == "spell:guiding-bolt":
			row = a
	eq(row.get("roll"), "1d20+4", "the attack row of Guiding Bolt uses the chosen ability")


func test_dwarf_heavy_armor() -> void:
	var doc := mk(r14, ["cleric"], {"str": 12}, {"species": {"ref": "dwarf", "name": "", "lineage": "hill-dwarf", "size": ""}, "items": [item("item:chain-mail")]})
	var d := CharCalc.derive(doc, r14)
	eq(d["speed"]["walk"], 25, "2014 hill dwarf in chain mail with STR 12: speed 25")
	var h := CharCalc.derive(mk(r14, ["cleric"], {"str": 11}, {"species": {"ref": "human", "name": "", "lineage": "", "size": ""}, "items": [item("item:chain-mail")]}), r14)
	eq(h["speed"]["walk"], 20, "2014 human in chain mail with STR 12 (11 + 1): speed 30 − 10")


func test_faerie_fire() -> void:
	var doc := mk(r14, ["bard"], {"cha": 16})
	var r := CharBuild.add_spell(doc, r14, {"ref": "faerie-fire", "class": "bard"})
	check(bool(r["ok"]), "Faerie Fire is on the 2014 bard list: %s" % str(codes(r.get("errors", []))))


func test_font_and_remarkable_athlete() -> void:
	for rs: RuleSet in [r24, r14]:
		var d := CharCalc.derive(mk(rs, lv("bard", 5), {"cha": 16}), rs)
		var bi: Array = (d["resources"] as Array).filter(func(x: Dictionary) -> bool: return str(x["id"]) == "bardic-inspiration")
		eq(bi.size(), 1, "%s bard 5: one Bardic Inspiration resource" % rs.id)
		if bi.size() == 1:
			eq(bi[0]["reset"], "short", "%s bard 5: Bardic Inspiration back on a short rest" % rs.id)
			eq(bi[0]["max"], 3, "%s bard 5: 3 uses" % rs.id)
		var d4 := CharCalc.derive(mk(rs, lv("bard", 4), {"cha": 16}), rs)
		for x: Dictionary in d4["resources"]:
			if str(x["id"]) == "bardic-inspiration":
				eq(x["reset"], "long", "%s bard 4: Bardic Inspiration only on a long rest" % rs.id)
	var ch := CharCalc.derive(mk(r14, lv("fighter", 7), {"dex": 14}, {"subclasses": {"fighter": "champion"}}), r14)
	eq(ch["init"]["bonus"], 4, "2014 champion 7: Remarkable Athlete adds half PB rounded up to Initiative")
	eq(ch["checks"]["int"], 0, "Remarkable Athlete does not touch Intelligence checks")


## Ability overrides (pin / offset) change every dependent value, while the rule score stays the override's reference.
func test_ability_override_in_derive() -> void:
	var doc := mk(r24, ["fighter"], {"str": 16})
	SheetDoc.set_override(doc, "ability.str", 20, 16, "foreign", "pin")
	var d := CharCalc.derive(doc, r24)
	eq(score(d, "str"), 16, "the rule score stays 16")
	eq(d["abilities"]["str"]["mod"], 5, "the modifier follows the pinned 20")
	eq(d["saves"]["str"]["bonus"], 7, "STR save (proficient) uses the pinned score")
	eq(d["skills"]["athletics"]["bonus"], 5, "Athletics uses the pinned score")
	var eff := SheetDoc.effective(d, doc)
	eq(eff["ability.str"], 20, "the effective score is the pin")
	SheetDoc.set_override(doc, "ability.str", 18, 16, "import", "offset")
	d = CharCalc.derive(doc, r24)
	eq(d["abilities"]["str"]["mod"], 4, "an offset (+2) gives STR 18")
	# free derive (no rules): a manual pin of the helper-off projection
	var free := mk(r24, ["fighter"], {"dex": 10})
	SheetDoc.set_override(free, "ability.dex", 16, 10, "manual", "pin")
	var fd := CharCalc.derive(free, null)
	eq(fd["init"]["bonus"], 3, "free derive: Initiative uses the pinned DEX")
	eq(SaveBonus.ability_mod(16), 3, "sanity: SaveBonus.ability_mod")

# ---------------------------------------------------------------- migration and sessions

static func read_json(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


func legacy(fx: String) -> Dictionary:
	return Model.fill(read_json("res://tests/fixtures/sheets/legacy_%s.json" % fx), Model.character())


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


## AC 18 typed by hand (chain mail + shield, not migrated) is an import offset: putting the armour on must not count twice.
func test_import_offset_sources() -> void:
	var res := SheetMigrate.migrate_v0(legacy("hilldwarf"), {"rule_sets": {"dnd5e-2014": r14}, "rules_id": "dnd5e-2014",
		"default_rules": "dnd5e-2014", "helper_default": true, "now": 1766000000})
	var d: Dictionary = res["doc"]
	var o: Dictionary = SheetDoc.dig(d, ["sheet", "overrides", "ac"]) if SheetDoc.dig(d, ["sheet", "overrides", "ac"]) is Dictionary else {}
	eq(o.get("mode"), "offset", "hill dwarf: AC 18 is an import offset")
	check(o.get("srcs") is Array, "the offset records the sources of the computed AC")
	var der0 := CharCalc.derive(d, r14)
	check(SheetDoc.release_pins(d, der0).is_empty(), "nothing released right after the migration")
	eq(SheetDoc.effective(der0, d)["ac"], 18, "the imported AC stays 18")
	for ref: String in ["item:chain-mail", "item:shield"]:
		var r := CharBuild.apply_raw(d, r14, "add_item", {"ref": ref, "equipped": true})
		check(bool(r["ok"]), "add %s" % ref)
		d = r["doc"]
	var der := CharCalc.derive(d, r14)
	eq(der["ac"]["value"], 18, "chain mail + shield: AC 18 by the rules")
	var rel := SheetDoc.release_pins(d, der)
	check("ac" in rel, "the import offset is released once the armour counts (%s)" % [rel])
	eq(SheetDoc.effective(der, d)["ac"], 18, "AC 18, not 27")
	# a level-up (no new source) keeps an import offset
	var res2 := SheetMigrate.migrate_v0(legacy("hilldwarf"), {"rule_sets": {"dnd5e-2014": r14}, "rules_id": "dnd5e-2014",
		"default_rules": "dnd5e-2014", "helper_default": true, "now": 1766000000})
	var d2: Dictionary = res2["doc"]
	d2["sheet"]["helper"] = false
	var r2 := CharBuild.apply_raw(d2, r14, "add_level", {"class": "cleric", "hp_how": "avg"})
	d2 = r2["doc"]
	var der2 := CharCalc.derive(d2, r14)
	check(not ("ac" in SheetDoc.release_pins(d2, der2)), "a level-up keeps the imported AC")
	eq(SheetDoc.effective(der2, d2)["ac"], 18, "AC still 18 after the level-up")


## Ability pins are created before the numeric offsets, against the derive that already uses them.
func test_migration_ability_pins_first() -> void:
	var lg := legacy("hilldwarf")
	lg["sheet_test_marker"] = true
	var res := SheetMigrate.migrate_v0(lg, {"rule_sets": {"dnd5e-2014": r14}, "rules_id": "dnd5e-2014", "default_rules": "dnd5e-2014",
		"helper_default": true, "now": 1766000000})
	var d: Dictionary = res["doc"]
	var der := CharCalc.derive(d, r14)
	var eff := SheetDoc.effective(der, d)
	for k: Array in [["ac", "ac"], ["init", "init_bonus"], ["passive_perception", "passive_perception"], ["spell_dc", "spell_save_dc"], ["hp_max", "hp_max"]]:
		eq(eff.get(k[0]), lg.get(k[1]), "migrated %s keeps the old value" % k[0])


func test_new_character_without_rules() -> void:
	var res := SheetMigrate.migrate_v0(Model.character("Neu"), {"rule_sets": {}, "default_rules": "dnd5e-2024", "helper_default": true, "now": 1766000000})
	eq(SheetDoc.sheet(res["doc"]).get("helper"), false, "new character, rules package missing: helper off")
	var res2 := SheetMigrate.migrate_v0(Model.character("Pf"), {"rule_sets": {"dnd5e-2024": r24}, "campaign_system": "pf2e",
		"default_rules": "dnd5e-2024", "helper_default": true, "now": 1766000000})
	eq(str(SheetDoc.sheet(res2["doc"]).get("rules", "")), "", "pf2e: no rules")
	eq(SheetDoc.sheet(res2["doc"]).get("helper"), false, "pf2e: helper off")
	var res3 := SheetMigrate.migrate_v0(Model.character("Mit"), {"rule_sets": {"dnd5e-2024": r24}, "default_rules": "dnd5e-2024",
		"helper_default": true, "now": 1766000000})
	eq(SheetDoc.sheet(res3["doc"]).get("helper"), true, "rules package installed: helper = setting (on)")


## Text pins of a migration made in German survive a switch to English and back (the player's own wording stays).
func test_text_pins_survive_language_switch() -> void:
	I18n.setup("de")
	var lg := legacy("multi")
	lg["id"] = "review-multi"
	Campaigns.save_character(lg)
	var s := SheetSession.open("review-multi")
	check(s != null, "session of the migrated character")
	if s == null:
		I18n.setup("en")
		return
	var ov: Dictionary = SheetDoc.sheet(s.doc).get("overrides", {})
	check(ov.has("class_text"), "class text pinned after the German migration (%s)" % [ov.keys()])
	I18n.setup("en")
	s._derive(false)
	ov = SheetDoc.sheet(s.doc).get("overrides", {})
	check(ov.has("class_text"), "English UI: the class text pin stays")
	eq(str(s.doc.get("class_name", "")), "Kämpferin 3 / Magierin 2", "English UI: the own wording stays")
	I18n.setup("de")
	s._derive(false)
	eq(str(s.doc.get("class_name", "")), "Kämpferin 3 / Magierin 2", "back in German: the own wording stays")
	check(SheetDoc.sheet(s.doc).get("overrides", {}).has("background_text"), "background pin stays")
	I18n.setup("en")
	s.close()

# ---------------------------------------------------------------- views

func _save_doc(doc: Dictionary) -> String:
	Campaigns.save_character(doc)
	return str(doc["id"])


func test_add_panel_filters_follow_helper() -> void:
	var doc := mk(r24, ["wizard"], {"int": 15, "dex": 14})
	doc["sheet"]["helper"] = false
	var s := SheetSession.open(_save_doc(doc))
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	await frames(1)
	var all_btn := p.find_child("ShowAll", true, false) as Control
	check(all_btn != null and not all_btn.visible, "helper off: no 'Show all'")
	check(bool(s.act("set_helper", {"on": true})["ok"]), "helper on")
	await frames(2)
	all_btn = p.find_child("ShowAll", true, false) as Control
	check(all_btn != null and all_btn.visible, "helper switched on while open: 'Show all' appears")
	var cls := p.find_child("Class", true, false) as OptionButton
	check(cls != null and cls.item_count == 1, "strict: only the wizard in the class list")
	p.queue_free()
	s.close()


func test_step_spells_homebrew() -> void:
	var w := WizardCreate.make({})
	w.set_step_value("rules", "name", "Hexe")
	w.set_step_value("rules", "rules", "dnd5e-2024")
	w.set_step_value("class", "class", "wizard")
	var st := w.step("spells") as StepSpells
	check(st != null, "spells step")
	if st == null:
		w.free()
		return
	check(bool(st.add("", "wizard", "prepared", {"ref": "", "name": "Frost Lance", "src": "manual"})["ok"]), "homebrew pick")
	st.add("", "wizard", "prepared", {"ref": "", "name": "Ember Ward", "src": "manual"})
	st.add("", "wizard", "prepared", {"ref": "", "name": "Frost Lance", "src": "manual"})
	eq(st.picks().size(), 2, "two homebrew picks (the same one twice counts once)")
	var doc := mk(r24, ["wizard"], {"int": 15})
	var r := st.apply(doc)
	eq(r["errors"], [], "homebrew picks apply without errors")
	var names: Array = []
	for sp: Dictionary in r["doc"]["sheet"]["spells"]:
		names.append(str(sp.get("name", "")))
	check("Frost Lance" in names and "Ember Ward" in names, "both homebrew spells on the sheet (%s)" % [names])
	st.remove("name:Frost Lance", "wizard")
	eq(st.picks().size(), 1, "a homebrew pick is removed by its name")
	w.free()


func test_sheet_window_design_change() -> void:
	var id := _save_doc(mk(r24, ["fighter"], {"str": 15}))
	var w := SheetWindow.open(self, id, "play")
	await frames(2)
	check(w != null, "sheet window opens")
	if w == null:
		return
	var view0 := w.view
	w.hide()
	var old_bg := AppTheme.BG
	AppTheme.BG = Color("#f4f1ea")
	var w2 := SheetWindow.open(self, id, "play")
	await frames(2)
	check(w2 == w, "the kept window is reused")
	var sb := (w.get_node("Background") as PanelContainer).get_theme_stylebox("panel") as StyleBoxFlat
	check(sb != null and sb.bg_color.is_equal_approx(AppTheme.BG), "the background follows the new design")
	check(w.view != view0, "the view is rebuilt for the new design")
	AppTheme.BG = old_bg
	w.hide()


func test_sidebar_narrow() -> void:
	var id := _save_doc(mk(r24, ["wizard"], {"int": 15}))
	var s := SheetSession.open(id)
	var v := SheetViews.make("sidebar", s, "play") as SheetViewSidebar
	var host := Control.new()
	host.size = Vector2(1280, 720)
	get_tree().root.add_child(host)
	host.add_child(v)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(3)
	v.update_narrow(UI.s(1280))
	SheetViewSidebar.add_open = true
	v.set_add_open(true)
	check(v.add_panel() == null or v.add_panel_open(), "wide: the add panel is open")
	v.update_narrow(UI.s(640))   # a 640 px sheet window (the view itself cannot get narrower than its columns)
	await frames(1)
	if v.add_panel() != null:
		check(not v.add_panel_open(), "narrow: the add panel is hidden")
		check(SheetViewSidebar.add_open, "narrow: the remembered state stays open")
		v.set_add_open(true)
		check(v.add_panel_open(), "narrow: it can be opened by hand")
		v.update_narrow(UI.s(1280))
		check(v.add_panel_open(), "wide again: open")
		v.update_narrow(UI.s(640))
		check(not v.add_panel_open(), "narrow again: hidden")
	host.queue_free()
	s.close()


func test_level_tip_rules_missing() -> void:
	var doc := CharBuild.new_doc("Fremd", "homebrew-rules", "free", true)
	var id := _save_doc(doc)
	var s := SheetSession.open(id)
	check(s != null and s.strict() and not s.helper_available(), "helper on, rules package missing")
	var tb := SheetToolbar.new()
	add_child(tb)
	tb.setup(s)
	if SheetToolbar.wizard(SheetToolbar.WIZARD_LEVEL) != null:
		check(not tb.level_btn.tooltip_text.contains("⋯"), "the level tip does not point to the ⋯ menu: %s" % tb.level_btn.tooltip_text)
		check(tb.level_btn.tooltip_text.contains("not installed"), "the level tip names the missing rules package")
	tb.queue_free()
	s.close()
