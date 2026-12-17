extends Node
## Tests for sheets/session/sheet_actions.gd (design 5.8, 6.0): spell slot bounds, pact slots, hit dice (roll + CON),
## class resources, inspiration, short and long rests per edition (hit dice, slots, resources, exhaustion, death saves,
## the paladin's long-rest spell replacement), death saves with the RemoteApi rules, damage and healing, adding items by
## name (rules item in both languages, else free) and the dice formula of every roll key.
## Real 5E 2024 rules package; the 2014 cases use the mini fixture of tests/fixtures/sheets.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_actions_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const MINI14 := "res://tests/fixtures/sheets/rules_mini_2014.json"
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}

var failures := 0
var rs24: RuleSet
var rs14: RuleSet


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
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(MINI14, "file")["ok"]), "the 2014 mini fixture installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("mini-2014")
	if rs24 == null or rs14 == null:
		print("TEST FAIL: rule sets missing")
		failures += 1
		return
	test_slots_and_pact()
	test_hit_die_and_resources()
	test_short_rest()
	test_long_rest_2024()
	test_long_rest_2014()
	test_death_saves()
	test_damage_heal()
	test_items_by_name()
	test_roll_formulas()
	print("sheet_actions_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

func build(rs: RuleSet, cls: String, level: int, species: String = "", extra: Dictionary = {}) -> Dictionary:
	var doc := CharBuild.new_doc("Test " + cls, rs.id, rs.id, bool(extra.get("helper", true)))
	if not species.is_empty():
		doc = _ok(CharBuild.set_species(doc, rs, {"ref": species}), "set_species " + species)
	var base: Dictionary = extra.get("base", STD)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard" if base == STD else "manual", "base": base}), "set_abilities")
	for i in level:
		var a := {"class": cls, "hp_how": "avg"}
		if extra.has("subclass") and i == 2:
			a["subclass"] = extra["subclass"]
		doc = _ok(CharBuild.add_level(doc, rs, a), "add_level %s %d" % [cls, i + 1])
	return doc


func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s" % [what, str(r.get("error", ""))])
	return r["doc"]


func derive(doc: Dictionary, rs: RuleSet) -> Dictionary:
	var d := CharCalc.derive(doc, rs)
	SheetProject.write(doc, d)
	return d

# ---------------------------------------------------------------- tests

func test_slots_and_pact() -> void:
	var wiz := build(rs24, "wizard", 3)
	var d := derive(wiz, rs24)
	var l1 := 0
	for s: Dictionary in d["slots"]:
		if int(s["level"]) == 1:
			l1 = int(s["max"])
	eq(l1, 4, "wizard 3 has four 1st-level slots")
	for i in l1:
		check(bool(SheetActions.use_slot(wiz, d, 1, 1)["ok"]), "slot %d of level 1" % (i + 1))
	check(not bool(SheetActions.use_slot(wiz, d, 1, 1)["ok"]), "no fifth 1st-level slot")
	eq(int(wiz["sheet"]["slots_used"]["1"]), 4, "four slots used")
	check(bool(SheetActions.use_slot(wiz, d, 1, -1)["ok"]), "regain one slot")
	eq(int(wiz["sheet"]["slots_used"]["1"]), 3, "three slots used after regaining")
	check(not bool(SheetActions.use_slot(wiz, d, 3, 1)["ok"]), "a wizard 3 has no 3rd-level slots")
	check(not str(SheetActions.use_slot(wiz, d, 3, 1)["error"]).is_empty(), "refusal carries a message")
	var wl := build(rs24, "warlock", 2)
	var dw := derive(wl, rs24)
	eq(int(dw["pact"]["max"]), 2, "warlock 2 has two pact slots")
	check(bool(SheetActions.use_pact(wl, dw, 1)["ok"]) and bool(SheetActions.use_pact(wl, dw, 1)["ok"]), "two pact slots used")
	check(not bool(SheetActions.use_pact(wl, dw, 1)["ok"]), "no third pact slot")
	check(not bool(SheetActions.use_pact(wiz, d, 1)["ok"]), "a wizard has no pact slots")


func test_hit_die_and_resources() -> void:
	var f := build(rs24, "fighter", 3)
	var d := derive(f, rs24)
	var con := SheetActions.ability_mod(d, "con")
	f["hp"] = 5
	var r := SheetActions.spend_hit_die(f, rs24, d, "d10", 6)
	check(bool(r["ok"]), "spend a d10")
	eq(int(f["hp"]), 5 + 6 + con, "hit die heals roll + CON")
	eq(int(f["sheet"]["hit_dice_spent"]["d10"]), 1, "one d10 spent")
	check(not bool(SheetActions.spend_hit_die(f, rs24, d, "d10", 11)["ok"]), "a d10 roll of 11 is refused")
	check(not bool(SheetActions.spend_hit_die(f, rs24, d, "d8", 3)["ok"]), "a fighter has no d8 hit dice")
	f["sheet"]["hit_dice_spent"]["d10"] = 3
	check(not bool(SheetActions.spend_hit_die(f, rs24, d, "d10", 3)["ok"]), "no hit die left")
	# a roll of 1 with a negative CON never lowers HP
	var weak := build(rs24, "fighter", 1, "", {"base": {"str": 15, "dex": 14, "con": 6, "int": 8, "wis": 10, "cha": 12}, "helper": false})
	var dk := derive(weak, rs24)
	weak["hp"] = 3
	SheetActions.spend_hit_die(weak, rs24, dk, "d10", 1)
	eq(int(weak["hp"]), 3, "roll + CON is at least 0")
	# resources
	var sw := 0
	for res: Dictionary in d["resources"]:
		if str(res["id"]) == "second-wind":
			sw = int(res["max"])
	check(sw >= 2, "fighter 3 has Second Wind uses (%d)" % sw)
	for i in sw:
		check(bool(SheetActions.use_resource(f, d, "second-wind", 1)["ok"]), "Second Wind use %d" % (i + 1))
	check(not bool(SheetActions.use_resource(f, d, "second-wind", 1)["ok"]), "no Second Wind left")
	check(not bool(SheetActions.use_resource(f, d, "rage", 1)["ok"]), "unknown resource refused")
	check(bool(SheetActions.set_inspiration(f, true)["ok"]) and bool(f["sheet"]["inspiration"]), "inspiration on")
	SheetActions.set_inspiration(f, false)
	check(not bool(f["sheet"]["inspiration"]), "inspiration off")


func test_short_rest() -> void:
	var f := build(rs24, "fighter", 3)
	var d := derive(f, rs24)
	var con := SheetActions.ability_mod(d, "con")
	SheetActions.use_resource(f, d, "second-wind", 1)
	f["hp"] = 4
	var r := SheetActions.short_rest(f, rs24, d, {"spend": {"d10": 2}, "rolls": {"d10": [7, 3]}})
	check(bool(r["ok"]), "short rest with two d10")
	eq(int(f["hp"]), mini(int(f["hp_max"]), 4 + 7 + con + 3 + con), "short rest heals each die roll + CON")
	eq(int(f["sheet"]["hit_dice_spent"]["d10"]), 2, "two hit dice spent")
	eq(int(f["sheet"]["resources"]["second-wind"]["used"]), 0, "Second Wind back after a short rest")
	check(not bool(SheetActions.short_rest(f, rs24, d, {"spend": {"d10": 2}, "rolls": {"d10": [5, 5]}})["ok"]), "only one d10 left: refused")
	check(not bool(SheetActions.short_rest(f, rs24, d, {"spend": {"d10": 1}, "rolls": {}})["ok"]), "a spent die needs a roll")
	var wl := build(rs24, "warlock", 2)
	var dw := derive(wl, rs24)
	SheetActions.use_pact(wl, dw, 2)
	SheetActions.short_rest(wl, rs24, dw, {})
	eq(int(wl["sheet"]["pact_used"]), 0, "pact slots back after a short rest")
	check(not str(r["result"]).is_empty() and not wl.has("calendar"), "a rest never touches the calendar")


func test_long_rest_2024() -> void:
	var f := build(rs24, "fighter", 4)
	var d := derive(f, rs24)
	f["hp"] = 3
	f["hp_temp"] = 5
	f["sheet"]["hit_dice_spent"] = {"d10": 4}
	f["conditions"] = ["Exhaustion 2", "Poisoned"]
	f["death_saves"] = {"success": 1, "fail": 1}
	SheetActions.use_resource(f, d, "second-wind", 1)
	var r := SheetActions.long_rest(f, rs24, d, {})
	check(bool(r["ok"]), "long rest")
	eq(int(f["hp"]), int(f["hp_max"]), "long rest: HP to the maximum")
	eq(int(f["hp_temp"]), 0, "long rest: temporary HP gone")
	check(not f["sheet"]["hit_dice_spent"].has("d10"), "2024: every hit die back")
	eq(PeopleUtil.exhaustion_level(f["conditions"]), 1, "long rest: exhaustion −1")
	check("Poisoned" in f["conditions"], "other conditions stay")
	check(not f.has("death_saves"), "long rest erases death_saves")
	eq(int(f["sheet"]["resources"]["second-wind"]["used"]), 0, "resources back")
	# spell slots and the paladin's long_rest_one replacement
	var pal := build(rs24, "paladin", 2)
	var dp := derive(pal, rs24)
	SheetActions.use_slot(pal, dp, 1, 1)
	pal["sheet"]["swaps"] = {}
	SheetActions.long_rest(pal, rs24, dp, {})
	check((pal["sheet"]["slots_used"] as Dictionary).is_empty(), "slots back after a long rest")
	eq(int((pal["sheet"]["swaps"] as Dictionary).get("paladin", {}).get("spells", 0)), 1, "long rest grants the paladin one spell replacement")


func test_long_rest_2014() -> void:
	var f := build(rs14, "fighter", 4)
	var d := derive(f, rs14)
	f["sheet"]["hit_dice_spent"] = {"d10": 4}
	f["conditions"] = ["Exhaustion 2"]
	SheetActions.long_rest(f, rs14, d, {"food": false})
	eq(int(f["sheet"]["hit_dice_spent"]["d10"]), 2, "2014: half the hit dice back (2 of 4)")
	eq(PeopleUtil.exhaustion_level(f["conditions"]), 2, "2014: no food and drink, exhaustion stays")
	SheetActions.long_rest(f, rs14, d, {})
	eq(PeopleUtil.exhaustion_level(f["conditions"]), 1, "2014: with food and drink exhaustion −1")
	check(not f["sheet"]["hit_dice_spent"].has("d10"), "2014: the rest of the hit dice back on the next long rest")
	var one := build(rs14, "fighter", 1)
	var d1 := derive(one, rs14)
	one["sheet"]["hit_dice_spent"] = {"d10": 1}
	SheetActions.long_rest(one, rs14, d1, {})
	check(not one["sheet"]["hit_dice_spent"].has("d10"), "2014: at least one hit die back")
	# 2014 exhaustion 4 halves the HP maximum; a long rest down to 3 restores the full maximum
	var ex := build(rs14, "fighter", 4)
	ex["conditions"] = ["Exhaustion 4"]
	var de := derive(ex, rs14)
	var halved := int(ex["hp_max"])
	SheetActions.long_rest(ex, rs14, de, {})
	check(int(ex["hp"]) > halved, "2014: long rest from exhaustion 4 heals to the un-halved maximum (%d > %d)" % [int(ex["hp"]), halved])


func test_death_saves() -> void:
	var f := build(rs24, "fighter", 1)
	derive(f, rs24)
	f["hp"] = 0
	f.erase("death_saves")
	check(SheetActions.is_dying(f), "0 HP = dying")
	var r := SheetActions.damage(f, 4)
	eq(int(f["death_saves"]["fail"]), 1, "damage at 0 HP is a failed death save (as integrate_w8)")
	eq(int(f["hp"]), 0, "HP stay at 0")
	SheetActions.damage(f, 4, true)
	eq(int(f["death_saves"]["fail"]), 3, "a critical hit at 0 HP is two failures")
	eq(str(SheetActions.death_save(f, {"op": "success"})["result"]["death"]["state"]), "dead", "three failures = dead")
	SheetActions.death_save(f, {"op": "reset"})
	eq(int(f["death_saves"]["fail"]), 0, "reset")
	SheetActions.death_save(f, {"roll": 1})
	eq(int(f["death_saves"]["fail"]), 2, "a natural 1 is two failures")
	SheetActions.death_save(f, {"roll": 12})
	eq(int(f["death_saves"]["success"]), 1, "10 or more is a success")
	SheetActions.death_save(f, {"roll": 9})
	eq(int(f["death_saves"]["fail"]), 3, "below 10 is a failure")
	SheetActions.death_save(f, {"op": "reset"})
	var nat := SheetActions.death_save(f, {"roll": 20})
	check(bool(nat["ok"]) and bool(nat["result"]["death"].get("revived", false)), "a natural 20 revives")
	eq(int(f["hp"]), 1, "natural 20: back with 1 HP")
	check(not f.has("death_saves"), "natural 20: the death saves end (key erased)")
	check(not bool(SheetActions.death_save(f, {"op": "fail"})["ok"]), "no death save with HP")
	check(not bool(SheetActions.death_save(f, {"roll": 21})["ok"]) or not SheetActions.is_dying(f), "roll out of range refused")
	f["hp"] = 0
	SheetActions.death_save(f, {"op": "fail"})
	SheetActions.heal(f, 3)
	check(not f.has("death_saves") and int(f["hp"]) == 3, "healing ends the death saves")
	check(r["changed"].has("death_saves"), "damage at 0 HP reports death_saves as changed")


func test_damage_heal() -> void:
	var f := build(rs24, "fighter", 2)
	derive(f, rs24)
	var mx := int(f["hp_max"])
	f["hp"] = mx
	SheetActions.set_temp(f, 5)
	SheetActions.damage(f, 8)
	eq(int(f["hp_temp"]), 0, "temporary HP absorb first")
	eq(int(f["hp"]), mx - 3, "the rest hits HP")
	SheetActions.heal(f, 100)
	eq(int(f["hp"]), mx, "healing stops at the maximum")
	check(not bool(SheetActions.damage(f, 0)["ok"]), "0 damage refused")


func test_items_by_name() -> void:
	var f := build(rs24, "fighter", 1)
	var r := SheetActions.add_item_by_name(f, rs24, "Kettenpanzer")
	eq(str(r["result"]["ref"]), "item:chain-mail", "German name Kettenpanzer → item:chain-mail")
	eq(str(r["result"]["matched"]), "rules", "matched in the rules package")
	r = SheetActions.add_item_by_name(f, rs24, "chain mail")
	eq(str(r["result"]["ref"]), "item:chain-mail", "English name (any case) → item:chain-mail")
	r = SheetActions.add_item_by_name(f, rs24, "Kettenhemd")
	eq(str(r["result"]["ref"]), "item:chain-shirt", "Kettenhemd is the chain shirt in the German SRD")
	r = SheetActions.add_item_by_name(f, rs24, "Ring of Protection")
	eq(str(r["result"]["ref"]), "magic_item:ring-of-protection", "magic items by name")
	r = SheetActions.add_item_by_name(f, rs24, "Großmutters Teekanne", 2)
	eq(str(r["result"]["matched"]), "free", "unknown name → free item")
	var last: Dictionary = (f["sheet"]["items"] as Array).back()
	check(str(last["ref"]).is_empty() and str(last["name"]) == "Großmutters Teekanne" and int(last["qty"]) == 2, "free item keeps name and quantity")
	eq((f["sheet"]["items"] as Array).size(), 5, "five items added")
	check(not bool(SheetActions.add_item_by_name(f, rs24, "  ")["ok"]), "empty name refused")
	var free := CharBuild.new_doc("Free", "", "free", false)
	r = SheetActions.add_item_by_name(free, null, "Seil")
	check(bool(r["ok"]) and str(r["result"]["matched"]) == "free", "without rules: a free item")


func test_roll_formulas() -> void:
	var f := build(rs24, "fighter", 3)
	var it := CharBuild.add_item(f, rs24, {"ref": "longsword", "equipped": true})
	f = it["doc"]
	var d := derive(f, rs24)
	SheetDoc.effective(d, f)
	var uid := str(it["result"]["uid"])
	var keys := ["check.str", "save.con", "skill.athletics", "skill.sleight-of-hand", "init", "attack." + uid, "damage." + uid, "death",
		"hit_die.d10", "formula:2d6+3"]
	for k: String in keys:
		var r := SheetActions.roll_formula(d, k)
		check(bool(r["ok"]) and bool(DiceEngine.parse(str(r["formula"]))["ok"]), "roll %s parses (%s %s)" % [k, r["formula"], r["error"]])
		check(not str(r["label"]).is_empty(), "roll %s has a label" % k)
	eq(str(SheetActions.roll_formula(d, "save.con")["formula"]), "1d20%+d" % int(d["saves"]["con"]["bonus"]), "save formula = 1d20 + bonus")
	eq(str(SheetActions.roll_formula(d, "hit_die.d10")["formula"]), "1d10%+d" % SheetActions.ability_mod(d, "con") if SheetActions.ability_mod(d, "con") != 0 else "1d10", "hit die formula")
	check(not bool(SheetActions.roll_formula(d, "spell_attack")["ok"]), "a fighter has no spell attack")
	check(not bool(SheetActions.roll_formula(d, "check.xyz")["ok"]), "unknown ability refused")
	check(not bool(SheetActions.roll_formula(d, "bogus")["ok"]), "unknown key refused")
	check(not bool(SheetActions.roll_formula(d, "formula:2d6+")["ok"]), "a broken formula is refused")
	var wiz := build(rs24, "wizard", 1)
	var dw := derive(wiz, rs24)
	SheetDoc.effective(dw, wiz)
	var sa := SheetActions.roll_formula(dw, "spell_attack")
	check(bool(sa["ok"]) and str(sa["formula"]).begins_with("1d20"), "wizard spell attack (%s)" % sa["formula"])
	# overrides count: an own Strength score changes the check
	SheetDoc.set_override(f, "ability.str", 20, int(d["abilities"]["str"]["score"]), "manual", "pin")
	SheetDoc.effective(d, f)
	eq(str(SheetActions.roll_formula(d, "check.str")["formula"]), "1d20+5", "an ability override changes the check")
	# 2024 exhaustion: −2 per level on d20 tests
	f["conditions"] = ["Exhaustion 2"]
	var dx := CharCalc.derive(f, rs24)
	SheetDoc.effective(dx, f)
	var base := int(dx["saves"]["con"]["bonus"])
	eq(str(SheetActions.roll_formula(dx, "save.con")["formula"]), "1d20%+d" % (base - 4) if base - 4 != 0 else "1d20", "exhaustion 2 = −4 on saves")
