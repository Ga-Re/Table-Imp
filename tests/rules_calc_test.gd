extends Node
## Tests for the derive of the rules engine (rules/char_calc.gd, rule_effects.gd, the adapters): ability maths, proficiency,
## saves/skills incl. expertise and Jack of All Trades, initiative, passives, AC cases, HP, spellcasting, exhaustion,
## background/species bonuses, magic items, cantrip scaling, rest grants, free derive and speed of the derive.
## Uses the hand-made mini rules fixtures (no workspace, no compendium).
## Run: DMC_WORKSPACE=<scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_calc_test.gd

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
	check(r24() != null and r14() != null, "both mini fixtures load as rule sets")
	if r24() == null or r14() == null:
		print("rules_calc_test: %d failure(s)" % failures)
		return
	test_mods_and_pb()
	test_saves_skills()
	test_expertise_and_jack()
	test_init_alert_passive()
	test_ac()
	test_hp()
	test_spellcasting()
	test_prepared()
	test_hit_dice_and_exhaustion()
	test_ability_bonuses()
	test_magic_items()
	test_situational()
	test_cantrip_scaling()
	test_rest_grant_and_mc_choice()
	test_feat_list()
	test_resources()
	test_free_derive()
	test_speed()
	print("rules_calc_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- fixtures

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


## A character with class levels (in order), base scores (others 10) and sheet keys.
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


static func item(ref: String, equipped: bool = true, attuned: bool = false, extra: Dictionary = {}) -> Dictionary:
	var it := {"uid": "u" + str(randi() % 100000), "ref": ref, "base": "", "plus": 0, "name": "", "qty": 1, "equipped": equipped, "attuned": attuned,
		"effects": [], "charges": {"max": 0, "used": 0}, "weight": 0.0, "notes": ""}
	for k: Variant in extra:
		it[k] = extra[k]
	return it


static func der(doc: Dictionary, rs: RuleSet) -> Dictionary:
	return CharCalc.derive(doc, rs)


static func score(d: Dictionary, a: String) -> int:
	return int(((d["abilities"] as Dictionary)[a] as Dictionary)["score"])

# ---------------------------------------------------------------- tests

func test_mods_and_pb() -> void:
	for s in range(1, 31):
		eq(CharCalc.ability_mod(s), floori((s - 10) / 2.0), "ability_mod(%d)" % s)
	eq(CharCalc.ability_mod(1), -5, "mod 1")
	eq(CharCalc.ability_mod(9), -1, "mod 9")
	eq(CharCalc.ability_mod(30), 10, "mod 30")
	var rs := r24()
	for pair: Array in [[1, 2], [4, 2], [5, 3], [8, 3], [9, 4], [13, 5], [17, 6], [20, 6]]:
		eq(rs.pb(int(pair[0])), int(pair[1]), "pb level %d" % int(pair[0]))
	eq(int(der(mk(rs, lv("fighter", 5)), rs)["pb"]), 3, "derived pb at level 5")
	eq(int(der(mk(rs, lv("fighter", 5)), rs)["level"]), 5, "derived level")
	eq(CharCalc.hp_avg(10), 6, "hp_avg d10")
	eq(CharCalc.hp_avg(6), 4, "hp_avg d6")


func test_saves_skills() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"], {"str": 16, "dex": 12}, {"choices": {"fighter:skills": ["athletics", "perception"]}})
	var d := der(doc, rs)
	eq(int(d["saves"]["str"]["bonus"]), 5, "fighter STR save 3 + 2")
	eq(int(d["saves"]["str"]["prof"]), 1, "STR save proficient")
	eq(int(d["saves"]["dex"]["bonus"]), 1, "DEX save not proficient")
	eq(d["save_proficiencies"], ["str", "con"], "save proficiencies of the first class")
	eq(int(d["skills"]["athletics"]["bonus"]), 5, "athletics chosen")
	eq(int(d["skills"]["stealth"]["bonus"]), 1, "stealth not proficient")
	eq(float(d["skills"]["athletics"]["prof"]), 1.0, "athletics prof 1")
	# a second class never adds its saves
	var mc := mk(rs, ["fighter", "wizard"], {"str": 14, "int": 14})
	eq(der(mc, rs)["save_proficiencies"], ["str", "con"], "multiclass keeps the first class's saves")


func test_expertise_and_jack() -> void:
	var rs := r24()
	var rogue := mk(rs, ["rogue"], {"dex": 16}, {"choices": {"rogue:skills": ["stealth", "perception", "acrobatics", "insight"],
		"rogue:expertise:1": ["stealth", "perception"]}})
	var d := der(rogue, rs)
	eq(int(d["skills"]["stealth"]["bonus"]), 7, "expertise stealth 3 + 2×2")
	eq(float(d["skills"]["stealth"]["prof"]), 2.0, "expertise prof 2")
	eq(int(d["skills"]["acrobatics"]["bonus"]), 5, "plain proficiency")
	check(not (d["choices"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "rogue:expertise:6"), "level-6 expertise not before level 6")
	# Jack of All Trades (bard 2): half PB rounded down on unproficient checks and initiative
	var bard := mk(rs, lv("bard", 5), {"dex": 14, "cha": 16}, {"choices": {"bard:skills": ["performance", "persuasion", "deception"]}})
	var b := der(bard, rs)
	eq(int(b["pb"]), 3, "bard 5 pb 3")
	eq(int(b["skills"]["arcana"]["bonus"]), 1, "jack: 0 + floor(3/2)")
	eq(float(b["skills"]["arcana"]["prof"]), 0.5, "jack prof 0.5")
	eq(int(b["skills"]["performance"]["bonus"]), 6, "proficient skill unchanged by jack")
	eq(int(b["init"]["bonus"]), 3, "initiative gets jack: 2 + 1")
	eq(int(b["checks"]["str"]), 1, "raw STR check gets jack")


func test_init_alert_passive() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"], {"dex": 14, "wis": 12}, {"choices": {"fighter:skills": ["perception", "athletics"]}})
	var d := der(doc, rs)
	eq(int(d["init"]["bonus"]), 2, "initiative = DEX mod")
	eq(int(d["passive"]["perception"]), 13, "passive perception 10 + 1 + 2")
	eq(int(d["passive"]["insight"]), 11, "passive insight 10 + 1")
	(doc["sheet"]["feats"] as Array).append({"ref": "alert", "from": "manual", "choices": {}})
	var d2 := der(doc, rs)
	eq(int(d2["init"]["bonus"]), 4, "Alert adds the proficiency bonus")
	check((d2["init"]["parts"] as Array).any(func(p: Dictionary) -> bool: return str(p["src"]) == "feat:alert"), "init part names Alert")


func test_ac() -> void:
	var rs := r24()
	var f := mk(rs, ["fighter"], {"dex": 14})
	eq(int(der(f, rs)["ac"]["value"]), 12, "unarmored 10 + 2")
	var chain := mk(rs, ["fighter"], {"dex": 16, "str": 15}, {"items": [item("item:chain-mail")]})
	eq(int(der(chain, rs)["ac"]["value"]), 16, "chain mail ignores DEX")
	var half := mk(rs, ["fighter"], {"dex": 18}, {"items": [item("item:half-plate-armor")]})
	eq(int(der(half, rs)["ac"]["value"]), 17, "half plate: DEX capped at 2")
	var shield := mk(rs, ["fighter"], {"dex": 16, "str": 15}, {"items": [item("item:chain-mail"), item("item:shield")]})
	var ds := der(shield, rs)
	eq(int(ds["ac"]["value"]), 18, "shield +2")
	check((ds["ac"]["parts"] as Array).any(func(p: Dictionary) -> bool: return str(p["src"]) == "item:shield" and int(p["v"]) == 2), "shield part")
	var unequipped := mk(rs, ["fighter"], {"dex": 14}, {"items": [item("item:chain-mail", false)]})
	eq(int(der(unequipped, rs)["ac"]["value"]), 12, "carried armor does not count")
	# barbarian Unarmored Defense works with a shield
	var barb := mk(rs, ["barbarian"], {"dex": 14, "con": 16}, {"items": [item("item:shield")]})
	eq(int(der(barb, rs)["ac"]["value"]), 17, "barbarian 10 + 2 + 3 + shield 2")
	# monk: no shield
	var monk := mk(rs, ["monk"], {"dex": 16, "wis": 16})
	var dm := der(monk, rs)
	eq(int(dm["ac"]["value"]), 16, "monk 10 + 3 + 3")
	eq(str(dm["ac"]["formula"]), "feature:unarmored-defense-monk", "monk formula")
	(monk["sheet"]["items"] as Array).append(item("item:shield"))
	monk["sheet"]["profs_extra"] = {"armor": ["shield"]}       # 2024: an untrained shield adds no AC
	var dm2 := der(monk, rs)
	eq(int(dm2["ac"]["value"]), 15, "monk with shield falls back to 13 + 2")
	eq(str(dm2["ac"]["formula"]), "unarmored", "monk with shield: plain unarmored")
	# the best candidate wins
	var low := mk(rs, ["barbarian"], {"dex": 14, "con": 8})
	var dl := der(low, rs)
	eq(int(dl["ac"]["value"]), 12, "max of candidates (unarmored 12 > barbarian 11)")
	eq((dl["ac"]["candidates"] as Array).size(), 2, "two candidates listed")
	# Defense: +1 only in armor
	var dfs := mk(rs, ["fighter"], {"dex": 14, "str": 15}, {"choices": {"fighter:fighting-style": ["defense"]}, "items": [item("item:chain-mail")]})
	eq(int(der(dfs, rs)["ac"]["value"]), 17, "Defense +1 in armor")
	var dfs2 := mk(rs, ["fighter"], {"dex": 14}, {"choices": {"fighter:fighting-style": ["defense"]}})
	eq(int(der(dfs2, rs)["ac"]["value"]), 12, "Defense nothing without armor")


func test_hp() -> void:
	var rs := r24()
	eq(int(der(mk(rs, ["fighter"], {"con": 14}), rs)["hp_max"]["value"]), 12, "L1 = d10 + CON 2")
	var f3 := mk(rs, lv("fighter", 3), {"con": 14})
	eq(int(der(f3, rs)["hp_max"]["value"]), 28, "L3 avg: 12 + 2 × (6 + 2)")
	f3["sheet"]["abilities_base"]["con"] = 16
	eq(int(der(f3, rs)["hp_max"]["value"]), 31, "CON change is retroactive: 13 + 2 × 9")
	var rolled := mk(rs, lv("fighter", 2), {"con": 14})
	rolled["sheet"]["levels"][1] = {"class": "fighter", "hp_how": "roll", "hp": 3}
	eq(int(der(rolled, rs)["hp_max"]["value"]), 17, "rolled 3: 12 + 3 + 2")
	var tough := mk(rs, lv("fighter", 3), {"con": 14}, {"feats": [{"ref": "tough", "from": "manual", "choices": {}}]})
	eq(int(der(tough, rs)["hp_max"]["value"]), 34, "Tough +2 per level")
	var dwarf := mk(rs, lv("fighter", 3), {"con": 14}, {"species": {"ref": "dwarf", "name": "", "lineage": "", "size": ""}})
	var dd := der(dwarf, rs)
	eq(int(dd["hp_max"]["value"]), 31, "Dwarven Toughness +1 per level")
	check((dd["hp_max"]["parts"] as Array).any(func(p: Dictionary) -> bool: return str(p["src"]) == "species:dwarf" and int(p["v"]) == 3), "toughness part")
	var weak := mk(rs, lv("wizard", 2), {"con": 1})
	eq(int(der(weak, rs)["hp_max"]["value"]), 2, "every level gives at least 1 HP")
	eq(der(mk(rs, []), rs)["hp_max"]["value"], null, "no levels: hp_max null")
	# adapter: avg / roll / max
	var ad := rs.adapter
	eq(int(ad.hp_level(10, "first", 0, {})["value"]), 10, "first = die")
	eq(int(ad.hp_level(10, "avg", 0, {})["value"]), 6, "avg = die/2+1")
	eq(int(ad.hp_level(10, "roll", 7, {})["value"]), 7, "roll kept")
	eq(str(ad.hp_level(10, "roll", 11, {})["error"]), "hp_roll_out_of_range", "roll above the die")
	eq(str(ad.hp_level(10, "roll", 0, {})["error"]), "hp_roll_out_of_range", "roll 0")
	eq(str(ad.hp_level(10, "max", 0, {})["error"]), "hp_max_not_allowed", "max without house rule")
	eq(int(ad.hp_level(10, "max", 0, {"hp_max": true})["value"]), 10, "max with house rule")
	# through CharBuild (helper on)
	var doc := mk(rs, ["fighter"], {"con": 14})
	var r1 := CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "max"})
	check(not bool(r1["ok"]), "add_level max refused without house rule")
	check((r1["errors"] as Array).any(func(i: Dictionary) -> bool: return str(i["code"]) == "hp_max_not_allowed"), "hp_max_not_allowed reported")
	var r2 := CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "max", "house": {"hp_max": true}})
	check(bool(r2["ok"]), "add_level max accepted with house.hp_max")
	if bool(r2["ok"]):
		eq(int(der(r2["doc"], rs)["hp_max"]["value"]), 24, "max level: 12 + 10 + 2")
		eq(str((r2["doc"]["sheet"]["levels"] as Array)[1]["hp_how"]), "max", "hp_how max stored")


func test_spellcasting() -> void:
	var rs := r24()
	var w := mk(rs, ["wizard"], {"int": 16})
	var d := der(w, rs)
	eq(int(d["spell_dc"]), 13, "spell DC 8 + 2 + 3")
	eq(int(d["spell_attack"]), 5, "spell attack 2 + 3")
	eq((d["slots"] as Array).map(func(s: Dictionary) -> int: return int(s["max"])), [2], "wizard 1 slots")
	var w5 := der(mk(rs, lv("wizard", 5), {"int": 16}), rs)
	eq((w5["slots"] as Array).map(func(s: Dictionary) -> int: return int(s["max"])), [4, 3, 2], "full caster 5")
	var p5 := der(mk(rs, lv("paladin", 5), {"cha": 14, "str": 14}), rs)
	eq((p5["slots"] as Array).map(func(s: Dictionary) -> int: return int(s["max"])), [4, 2], "paladin 5 (2024)")
	eq(int(p5["spellcasting"][0]["max_level"]), 2, "paladin 5 casts 2nd level")
	var p1 := der(mk(rs, ["paladin"], {"cha": 14}), rs)
	eq((p1["slots"] as Array).size(), 1, "2024 paladin 1 has slots")
	var q1 := der(mk(r14(), ["paladin"], {"cha": 14}), r14())
	eq((q1["slots"] as Array).size(), 0, "2014 paladin 1 has no slots")
	eq(int(q1["spellcasting"][0]["prepared_max"]), 0, "2014 paladin 1 prepares nothing")
	var used := mk(rs, ["wizard"], {"int": 16}, {"slots_used": {"1": 1}})
	eq(int(der(used, rs)["slots"][0]["used"]), 1, "used slots reported")
	var fighter := der(mk(rs, ["fighter"]), rs)
	eq(int(fighter["spell_dc"]), 0, "non-caster spell DC 0")
	# Rod of the Pact Keeper: +1 DC/attack while attuned
	var wl := mk(rs, ["warlock"], {"cha": 16}, {"items": [item("magic_item:rod-of-the-pact-keeper-1", true, true)]})
	var dw := der(wl, rs)
	eq(int(dw["spell_dc"]), 14, "rod +1 DC")
	eq(int(dw["spell_attack"]), 6, "rod +1 attack")
	eq(int(dw["pact"]["max"]), 1, "warlock 1 pact slot")


func test_prepared() -> void:
	var rs := r24()
	var w := der(mk(rs, ["wizard"], {"int": 16}), rs)
	eq(int(w["spellcasting"][0]["prepared_max"]), 4, "2024 wizard 1 prepares the table value")
	eq(int(w["spellcasting"][0]["cantrips_max"]), 3, "2024 wizard 1 cantrips")
	var w14 := der(mk(r14(), ["wizard"], {"int": 16}), r14())
	eq(int(w14["spellcasting"][0]["prepared_max"]), 4, "2014 wizard 1: INT 3 + 1")
	var w14b := der(mk(r14(), lv("wizard", 3), {"int": 16}), r14())
	eq(int(w14b["spellcasting"][0]["prepared_max"]), 6, "2014 wizard 3: 3 + 3")
	var c14 := der(mk(r14(), ["cleric"], {"wis": 8}), r14())
	eq(int(c14["spellcasting"][0]["prepared_max"]), 1, "2014 cleric WIS 8 at level 1 prepares at least 1")
	var p14 := der(mk(r14(), lv("paladin", 5), {"cha": 14}), r14())
	eq(int(p14["spellcasting"][0]["prepared_max"]), 4, "2014 paladin 5: CHA 2 + 5/2")
	var b14 := der(mk(r14(), ["bard"], {"cha": 14}), r14())
	eq(int(b14["spellcasting"][0]["known_max"]), 4, "2014 bard knows from the table")
	eq(int(b14["spellcasting"][0]["prepared_max"]), -1, "2014 bard does not prepare")


func test_hit_dice_and_exhaustion() -> void:
	eq(r24().adapter.long_rest_hit_dice(5), 5, "2024 long rest: all hit dice")
	eq(r14().adapter.long_rest_hit_dice(5), 2, "2014 long rest: half")
	eq(r14().adapter.long_rest_hit_dice(1), 1, "2014 long rest: at least 1")
	var rs := r24()
	var mc := der(mk(rs, ["fighter", "fighter", "wizard"], {"str": 13, "int": 13}, {"hit_dice_spent": {"d10": 1}}), rs)
	eq(int(mc["hit_dice"]["d10"]["max"]), 2, "d10 hit dice")
	eq(int(mc["hit_dice"]["d10"]["spent"]), 1, "spent d10")
	eq(int(mc["hit_dice"]["d6"]["max"]), 1, "d6 hit dice")
	var ex := mk(rs, ["fighter"])
	ex["conditions"] = ["Exhaustion 3"]
	var de := der(ex, rs)
	eq(int(de["exhaustion"]["d20"]), -6, "2024 exhaustion 3: −6 on d20 tests")
	eq(int(de["exhaustion"]["speed"]), -15, "2024 exhaustion 3: −15 ft")
	var e14 := mk(r14(), lv("fighter", 3), {"con": 14})
	var full := int(der(e14, r14())["hp_max"]["value"])
	e14["conditions"] = ["Exhaustion 4"]
	var half := der(e14, r14())
	eq(int(half["hp_max"]["value"]), full / 2, "2014 exhaustion 4 halves the HP maximum")
	check((half["hp_max"]["parts"] as Array).any(func(p: Dictionary) -> bool: return str(p["src"]) == "exhaustion:4"), "exhaustion part listed")
	e14["conditions"] = ["Exhaustion 3"]
	eq(int(der(e14, r14())["hp_max"]["value"]), full, "exhaustion 3 keeps the maximum")


func test_ability_bonuses() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"], {"str": 15, "con": 13}, {"background": {"ref": "soldier", "name": "", "asi": {"str": 2, "con": 1}}})
	var d := der(doc, rs)
	eq(score(d, "str"), 17, "soldier +2 STR")
	eq(score(d, "con"), 14, "soldier +1 CON")
	check(not CharValidate.has_error(d["issues"]), "valid background ASI has no error")
	doc["sheet"]["background"]["asi"] = {"str": 1, "dex": 1, "con": 1}
	check(not (der(doc, rs)["issues"] as Array).any(func(i: Dictionary) -> bool: return str(i["key"]) == "background.asi"), "+1/+1/+1 valid")
	doc["sheet"]["background"]["asi"] = {"wis": 2, "str": 1}
	check((der(doc, rs)["issues"] as Array).any(func(i: Dictionary) -> bool: return str(i["key"]) == "background.asi" and str(i["sev"]) == "error"),
		"WIS is not a soldier ability")
	doc["sheet"]["background"]["asi"] = {"str": 2, "con": 2}
	check((der(doc, rs)["issues"] as Array).any(func(i: Dictionary) -> bool: return str(i["key"]) == "background.asi"), "+2/+2 invalid")
	# 2014: species + subrace
	var r := r14()
	var dw := mk(r, ["fighter"], {"con": 14, "wis": 10}, {"species": {"ref": "dwarf", "name": "", "lineage": "hill-dwarf", "size": ""}})
	var dd := der(dw, r)
	eq(score(dd, "con"), 16, "2014 dwarf +2 CON")
	eq(score(dd, "wis"), 11, "hill dwarf +1 WIS")
	# cap 20 and the over-max error
	var capd := mk(rs, lv("fighter", 4), {"str": 19}, {"asi": [{"at": 4, "class": "fighter", "inc": {"str": 2}}]})
	eq(score(der(capd, rs), "str"), 20, "ASI capped at 20")
	var over := mk(rs, ["fighter"], {"str": 22})
	var dov := der(over, rs)
	check(bool(dov["abilities"]["str"]["over"]), "22 is over the cap")
	check((dov["issues"] as Array).any(func(i: Dictionary) -> bool: return str(i["code"]) == "ability_over_max"), "ability_over_max")
	# abilities_final: bonuses already inside the base
	var fin := mk(rs, ["fighter"], {"str": 17}, {"abilities_final": true, "background": {"ref": "soldier", "name": "", "asi": {"str": 2, "con": 1}}})
	eq(score(der(fin, rs), "str"), 17, "abilities_final: no background bonus added again")
	# point buy / standard array
	var pb_ok := CharValidate.point_buy({"str": 15, "dex": 15, "con": 15, "int": 8, "wis": 8, "cha": 8}, rs)
	check(bool(pb_ok["ok"]) and int(pb_ok["spent"]) == 27, "point buy 27 valid")
	var pb_over := CharValidate.point_buy({"str": 15, "dex": 15, "con": 15, "int": 15, "wis": 8, "cha": 8}, rs)
	check(not bool(pb_over["ok"]) and int(pb_over["spent"]) == 36, "point buy over budget")
	var pb_rng := CharValidate.point_buy({"str": 16, "dex": 8, "con": 8, "int": 8, "wis": 8, "cha": 8}, rs)
	check(not bool(pb_rng["ok"]) and str(pb_rng["errors"][0]["code"]) == "point_buy_range", "point buy out of range")
	check(bool(CharValidate.standard_array({"str": 8, "dex": 15, "con": 14, "int": 13, "wis": 12, "cha": 10}, rs)["ok"]), "standard array permutation")
	check(not bool(CharValidate.standard_array({"str": 15, "dex": 15, "con": 14, "int": 13, "wis": 12, "cha": 10}, rs)["ok"]), "standard array mismatch")


func test_magic_items() -> void:
	var rs := r24()
	# Ring of Protection: equipped AND attuned
	var ring_eq := mk(rs, ["fighter"], {"dex": 14}, {"items": [item("magic_item:ring-of-protection", true, false)]})
	var d1 := der(ring_eq, rs)
	eq(int(d1["ac"]["value"]), 12, "ring equipped, not attuned: no AC")
	eq(str(d1["items"][0]["why"]), "not_attuned", "ring why not_attuned")
	var ring_att := mk(rs, ["fighter"], {"dex": 14}, {"items": [item("magic_item:ring-of-protection", false, true)]})
	eq(int(der(ring_att, rs)["ac"]["value"]), 12, "ring attuned, not equipped: no AC")
	var ring := mk(rs, ["fighter"], {"dex": 14}, {"items": [item("magic_item:ring-of-protection", true, true)]})
	var d3 := der(ring, rs)
	eq(int(d3["ac"]["value"]), 13, "ring equipped and attuned +1 AC")
	eq(int(d3["saves"]["dex"]["bonus"]), 3, "ring +1 on saves")
	eq(int(d3["saves"]["str"]["bonus"]), 3, "ring +1 on proficient save too")
	eq(int(d3["attunement"]["used"]), 1, "one attuned")
	# Bracers: no armor, no shield
	var br := mk(rs, ["wizard"], {"dex": 14}, {"items": [item("magic_item:bracers-of-defense", true, true)]})
	eq(int(der(br, rs)["ac"]["value"]), 14, "bracers +2 unarmored")
	(br["sheet"]["items"] as Array).append(item("item:shield"))
	br["sheet"]["profs_extra"] = {"armor": ["shield"]}          # 2024: an untrained shield adds no AC
	eq(int(der(br, rs)["ac"]["value"]), 14, "bracers off with a shield (12 + shield 2)")
	var br2 := mk(rs, ["fighter"], {"dex": 14}, {"items": [item("magic_item:bracers-of-defense", true, true), item("item:leather-armor")]})
	eq(int(der(br2, rs)["ac"]["value"]), 13, "bracers off in armor")
	# Amulet of Health: CON 19, never lower
	var am := mk(rs, ["fighter"], {"con": 8}, {"items": [item("magic_item:amulet-of-health", true, true)]})
	var da := der(am, rs)
	eq(score(da, "con"), 19, "amulet sets CON 19")
	eq(int(da["hp_max"]["value"]), 14, "HP uses the set CON")
	var am2 := mk(rs, ["fighter"], {"con": 20}, {"items": [item("magic_item:amulet-of-health", true, true)]})
	eq(score(der(am2, rs), "con"), 20, "amulet does not lower 20")
	# +2 weapon: only itself
	var plus := item("magic_item:weapon-1-2-or-3", true, false, {"base": "item:longsword", "plus": 2})
	var plain := item("item:longsword")
	var wd := mk(rs, ["fighter"], {"str": 16}, {"items": [plus, plain]})
	var dw := der(wd, rs)
	var rows: Array = dw["attacks"]
	var magic_row: Dictionary = {}
	var plain_row: Dictionary = {}
	for r: Dictionary in rows:
		if str(r["uid"]) == str(plus["uid"]):
			magic_row = r
		elif str(r["uid"]) == str(plain["uid"]):
			plain_row = r
	eq(int(magic_row.get("bonus", 0)), 7, "+2 longsword attack 3 + 2 + 2")
	eq(str(magic_row.get("damage", "")), "1d8+5", "+2 longsword damage")
	eq(int(plain_row.get("bonus", 0)), 5, "plain longsword unchanged")
	eq(str(plain_row.get("damage", "")), "1d8+3", "plain longsword damage unchanged")
	eq(str(magic_row.get("versatile", "")), "1d10+5", "versatile damage incl. +2")
	# own effects of free items; curated items ignore stored effects
	var own := item("", true, false, {"name": "Lucky charm", "effects": [{"op": "bonus", "target": "ac", "value": 1}]})
	eq(int(der(mk(rs, ["fighter"], {"dex": 14}, {"items": [own]}), rs)["ac"]["value"]), 13, "own item effect applies")
	var fake := item("magic_item:bag-of-holding", true, false, {"effects": [{"op": "bonus", "target": "ac", "value": 5}]})
	eq(int(der(mk(rs, ["fighter"], {"dex": 14}, {"items": [fake]}), rs)["ac"]["value"]), 12, "curated item ignores own effects")
	# archery / dueling attack targets
	var arch := mk(rs, ["fighter"], {"dex": 16}, {"choices": {"fighter:fighting-style": ["archery"]}, "items": [item("item:longbow"), item("item:dagger")]})
	var dar := der(arch, rs)
	for r: Dictionary in dar["attacks"]:
		if str(r["ref"]) == "item:longbow":
			eq(int(r["bonus"]), 7, "archery +2 on the longbow")
		elif str(r["ref"]) == "item:dagger":
			eq(int(r["bonus"]), 5, "archery not on a melee dagger")
	var duel := mk(rs, ["fighter"], {"str": 16}, {"choices": {"fighter:fighting-style": ["dueling"]}, "items": [item("item:longsword"), item("item:greatsword")]})
	for r: Dictionary in der(duel, rs)["attacks"]:
		if str(r["ref"]) == "item:longsword":
			eq(str(r["damage"]), "1d8+5", "dueling +2 one-handed")
		elif str(r["ref"]) == "item:greatsword":
			eq(str(r["damage"]), "2d6+3", "dueling not two-handed")


func test_situational() -> void:
	var rs := r24()
	var dw := mk(rs, ["fighter"], {"con": 14}, {"species": {"ref": "dwarf", "name": "", "lineage": "", "size": ""}})
	var d := der(dw, rs)
	var sit: Array = (d["situational"] as Dictionary).get("save.con", [])
	check(not sit.is_empty() and str(sit[0]["adv"]) == "adv", "dwarf situational CON save row")
	eq(int(d["saves"]["con"]["bonus"]), 4, "situational row is not added to the save")
	check("poison" in (d["resist"] as Array), "dwarf poison resistance")
	var cloak := mk(rs, ["rogue"], {"dex": 14}, {"items": [item("magic_item:cloak-of-elvenkind", true, true)]})
	var dc := der(cloak, rs)
	check(not ((dc["situational"] as Dictionary).get("skill.stealth", []) as Array).is_empty(), "cloak situational stealth")
	eq(int(dc["skills"]["stealth"]["bonus"]), 2, "cloak adds nothing to stealth")


func test_cantrip_scaling() -> void:
	var rs := r24()
	var spells := [{"ref": "fire-bolt", "name": "", "class": "wizard", "state": "known", "src": "class", "note": ""}]
	for pair: Array in [[1, "1d10"], [4, "1d10"], [5, "2d10"], [10, "2d10"], [11, "3d10"], [17, "4d10"]]:
		var classes := lv("fighter", int(pair[0]) - 1)
		classes.append("wizard")
		var d := der(mk(rs, classes, {"int": 16, "str": 13}, {"spells": spells.duplicate(true)}), rs)
		var row: Dictionary = {}
		for s: Dictionary in d["spells"]:
			if str(s["ref"]) == "fire-bolt":
				row = s
		eq(str(row.get("damage", "")), str(pair[1]), "fire bolt at character level %d" % int(pair[0]))
	eq(CharCalc.scale_dice("1d10", 3), "3d10", "scale_dice")
	var w := der(mk(rs, ["wizard"], {"int": 16}, {"spells": spells.duplicate(true)}), rs)
	check((w["attacks"] as Array).any(func(a: Dictionary) -> bool: return str(a["uid"]) == "spell:fire-bolt" and int(a["bonus"]) == 5), "fire bolt attack row")


func test_rest_grant_and_mc_choice() -> void:
	var rs := r24()
	var hu := der(mk(rs, ["fighter"], {}, {"species": {"ref": "human", "name": "", "lineage": "", "size": "medium"}}), rs)
	check((hu["rest_grants"] as Array).any(func(g: Dictionary) -> bool: return str(g["what"]) == "inspiration" and str(g["on"]) == "long_rest"),
		"Human Resourceful: long rest grants inspiration")
	var fi := der(mk(rs, ["fighter"]), rs)
	check((fi["rest_grants"] as Array).is_empty(), "no rest grant without Resourceful")
	var mc := der(mk(rs, ["fighter", "rogue"], {"str": 13, "dex": 13}), rs)
	check((mc["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "mc:rogue:skills" and int(c["n"]) == 1),
		"rogue multiclass asks 1 skill")
	check("thieves-tools" in (mc["profs"]["tools"] as Array), "rogue multiclass gives thieves' tools")
	check(not (mc["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "rogue:skills"), "no rogue class skills when multiclassing")
	check("heavy" in (mc["profs"]["armor"] as Array), "fighter first: heavy armor")
	var mc2 := der(mk(rs, ["wizard", "fighter"], {"str": 13, "int": 13}), rs)
	check(not ("heavy" in (mc2["profs"]["armor"] as Array)) and "medium" in (mc2["profs"]["armor"] as Array), "fighter as 2nd class: no heavy armor")


func test_feat_list() -> void:
	var rs := r24()
	check(not ("ability-score-improvement" in rs.feats()), "ASI feat hidden from the feat list")
	check(not ("ability-score-improvement" in rs.feats("general")), "ASI feat hidden from general feats")
	check("grappler" in rs.feats("general"), "grappler listed")
	check(rs.is_asi_option("ability-score-improvement"), "ASI option recognised")
	eq(Array(rs.feats("fighting_style")), ["archery", "defense", "dueling"], "fighting style feats")
	var asi_open := der(mk(rs, lv("fighter", 4)), rs)
	check((asi_open["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "fighter:asi:4" and str(c["kind"]) == "asi_or_feat"),
		"level 4 opens the ASI-or-feat choice")


func test_resources() -> void:
	var rs := r24()
	var f := der(mk(rs, lv("fighter", 4)), rs)
	var sw: Array = (f["resources"] as Array).filter(func(r: Dictionary) -> bool: return str(r["id"]) == "second-wind")
	check(sw.size() == 1 and int(sw[0]["max"]) == 3, "second wind from the class column at level 4")
	var b := der(mk(rs, ["bard"], {"cha": 8}), rs)
	var bi: Array = (b["resources"] as Array).filter(func(r: Dictionary) -> bool: return str(r["id"]) == "bardic-inspiration")
	check(bi.size() == 1 and int(bi[0]["max"]) == 1, "bardic inspiration min 1")
	var p := der(mk(rs, lv("paladin", 3), {"str": 13, "cha": 13}), rs)
	var lh: Array = (p["resources"] as Array).filter(func(r: Dictionary) -> bool: return str(r["id"]) == "lay-on-hands")
	check(lh.size() == 1 and int(lh[0]["max"]) == 15, "lay on hands 5 × level")
	var masteries := der(mk(rs, ["fighter"], {}, {"choices": {"fighter:mastery": ["longsword", "greatsword", "longbow"]}}), rs)
	eq((masteries["profs"]["masteries"] as Array).size(), 3, "three weapon masteries chosen")


func test_free_derive() -> void:
	var doc := CharBuild.new_doc("Free", "dnd5e-2024", "dnd5e-2024", true)
	doc["sheet"]["abilities_base"] = {"str": 16, "dex": 14, "con": 12, "int": 10, "wis": 8, "cha": 10}
	doc["level"] = 5
	var d := CharCalc.derive(doc, null)
	check(bool(d["free"]), "free derive flagged")
	eq(str(d["rules_state"]), "missing", "rules package missing")
	eq(d["ac"]["value"], null, "AC unknown without rules")
	eq(int(d["pb"]), 3, "pb from the flat level")
	eq(int(d["abilities"]["str"]["mod"]), 3, "mods still computed")
	check((d["issues"] as Array).any(func(i: Dictionary) -> bool: return str(i["code"]) == "rules_missing"), "rules_missing info")
	doc["sheet"]["rules"] = ""
	eq(str(CharCalc.derive(doc, null)["rules_state"]), "none", "no rules: state none")


func test_speed() -> void:
	var rs := r24()
	var doc := mk(rs, lv("fighter", 3), {"str": 14, "dex": 14, "con": 14}, {"species": {"ref": "dwarf", "name": "", "lineage": "", "size": ""},
		"items": [item("item:chain-mail"), item("item:longsword"), item("item:shield"), item("magic_item:ring-of-protection", true, true)],
		"choices": {"fighter:skills": ["athletics", "perception"], "fighter:fighting-style": ["defense"]}})
	(doc["sheet"]["levels"] as Array).append_array([{"class": "wizard", "hp_how": "avg", "hp": 0}, {"class": "wizard", "hp_how": "avg", "hp": 0}])
	doc["sheet"]["abilities_base"]["int"] = 14
	CharCalc.derive(doc, rs)
	var t0 := Time.get_ticks_usec()
	for i in 100:
		CharCalc.derive(doc, rs)
	var avg_ms := float(Time.get_ticks_usec() - t0) / 100.0 / 1000.0
	print("rules_calc_test: derive of a 2-class doc %.2f ms average" % avg_ms)
	check(avg_ms < 5.0, "derive under 5 ms (%.2f ms)" % avg_ms)
	var d := CharCalc.derive(doc, rs)
	eq(int(d["speed"]["walk"]), 30, "dwarf speed 30 (STR 14 meets chain mail)")
	doc["sheet"]["abilities_base"]["str"] = 12
	eq(int(CharCalc.derive(doc, rs)["speed"]["walk"]), 20, "heavy armor without its STR: −10 ft")
	var wood := mk(rs, ["fighter"], {}, {"species": {"ref": "elf", "name": "", "lineage": "wood-elf", "size": ""}})
	eq(int(der(wood, rs)["speed"]["walk"]), 35, "wood elf 35 ft")
	var drow := mk(rs, ["fighter"], {}, {"species": {"ref": "elf", "name": "", "lineage": "drow", "size": ""}})
	eq(int(der(drow, rs)["darkvision_ft"]), 120, "drow darkvision 120")
	eq(int(der(wood, rs)["darkvision_ft"]), 60, "elf darkvision 60")
