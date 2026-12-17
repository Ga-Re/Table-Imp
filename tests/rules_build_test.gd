extends Node
## Tests for rules/char_build.gd: every transform returns a changed deep copy and never touches its input; level-up and
## remove_last_level (exact restore), species/background/abilities, choices and feats, spells with the swap budget
## (bard level-up grant, paladin long-rest grant, cleric free, 2014 cantrips never), items, starting equipment
## (2024 options, picks and same_as, 2014 groups and wealth, gold returned), set_helper (refused without rules or with
## errors, manual overrides dropped or kept as offsets), set_override, set_rules and grant_swaps.
## Run: DMC_WORKSPACE=<scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_build_test.gd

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
		print("rules_build_test: %d failure(s)" % failures)
		return
	test_new_doc()
	test_identity()
	test_add_and_remove_level()
	test_choices_and_feats()
	test_spells()
	test_swaps()
	test_items()
	test_equipment_2024()
	test_equipment_2014()
	test_set_helper()
	test_set_override()
	test_set_rules()
	print("rules_build_test: %d failure(s)" % failures)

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


static func sp(ref: String, cls: String, state: String = "prepared") -> Dictionary:
	return {"ref": ref, "name": "", "class": cls, "state": state, "src": "class", "note": ""}


static func codes(issues: Array) -> Array:
	return issues.map(func(i: Dictionary) -> String: return str(i["code"]))


## Strip the run-dependent parts of a Derived for an exact comparison.
static func snap(d: Dictionary) -> String:
	return JSON.stringify(d, "", true)

# ---------------------------------------------------------------- tests

func test_new_doc() -> void:
	var doc := CharBuild.new_doc("Ada", "dnd5e-2024", "dnd5e-2024", true)
	eq(str(doc["name"]), "Ada", "name")
	check(doc.has("save_proficiencies"), "save_proficiencies key")
	check(not doc.has("death_saves"), "no death_saves default")
	var sh: Dictionary = doc["sheet"]
	eq(int(sh["v"]), 1, "sheet version 1")
	eq(str(sh["rules"]), "dnd5e-2024", "rules id")
	check(bool(sh["helper"]), "helper flag")
	for k: String in ["proj", "legacy_until", "swaps", "abilities_base", "species", "background", "levels", "subclasses", "classes_free", "choices",
			"feats", "asi", "profs_extra", "profs_removed", "spells", "slots_used", "pact_used", "hit_dice_spent", "resources", "items",
			"attacks_extra", "inspiration", "xp", "text", "custom", "overrides", "mapped"]:
		check(sh.has(k), "sheet key %s" % k)
	# a doc without sheet is filled by every action
	var bare := Model.character("Bare")
	var r := CharBuild.set_choice(bare, null, {"id": "x", "values": ["a"]})
	check(bool(r["ok"]) and (r["doc"]["sheet"] as Dictionary).has("levels"), "actions fill a missing sheet")
	check(not bare.has("sheet") or (bare["sheet"] as Dictionary).is_empty(), "input untouched")


func test_identity() -> void:
	var rs := r24()
	var doc := mk(rs, [])
	var r := CharBuild.set_species(doc, rs, {"ref": "elf", "lineage": "high-elf", "choices": {"species:elf:spell-ability": ["int"]}})
	check(bool(r["ok"]), "set_species elf/high-elf")
	eq(str(r["doc"]["sheet"]["species"]["lineage"]), "high-elf", "lineage stored")
	eq(str(doc["sheet"]["species"]["ref"]), "", "input doc unchanged")
	var r2 := CharBuild.set_species(r["doc"], rs, {"ref": "dwarf"})
	eq(str(r2["doc"]["sheet"]["species"]["lineage"]), "", "changing the species clears the lineage")
	check(not (r2["doc"]["sheet"]["choices"] as Dictionary).has("species:elf:spell-ability"), "old species choices removed")
	var b := CharBuild.set_background(r2["doc"], rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}, "choices": {"background:soldier:tool": ["dice-set"]}})
	check(bool(b["ok"]), "set_background soldier")
	var d := CharCalc.derive(b["doc"], rs)
	check("dice-set" in (d["profs"]["tools"] as Array), "soldier tool choice")
	check("athletics" in Array(d["skills"].keys()) and float(d["skills"]["athletics"]["prof"]) == 1.0, "soldier skills")
	check((d["feats"] as Array).any(func(f: Dictionary) -> bool: return str(f["ref"]) == "savage-attacker" and str(f["src"]) == "background"), "origin feat")
	eq(d["profs"]["languages"], ["common"], "2024: Common fixed")
	check((d["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "languages:start" and int(c["n"]) == 2), "2024: choose 2 languages")
	var a := CharBuild.set_abilities(b["doc"], rs, {"method": "standard", "base": {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}})
	check(bool(a["ok"]), "standard array")
	eq(int(CharCalc.derive(a["doc"], rs)["abilities"]["str"]["score"]), 17, "standard 15 + soldier 2")
	# acolyte: Magic Initiate with the cleric list preset
	var ac := CharBuild.set_background(mk(rs, ["fighter"]), rs, {"ref": "acolyte", "asi": {"wis": 2, "cha": 1}})
	var dac := CharCalc.derive(ac["doc"], rs)
	check(not (dac["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "feat:magic-initiate:list"), "acolyte: list preset to cleric")
	var mi: Array = (dac["choices_open"] as Array).filter(func(c: Dictionary) -> bool: return str(c["id"]) == "feat:magic-initiate:cantrips")
	check(mi.size() == 1 and int(mi[0]["n"]) == 2, "acolyte: two cantrips to choose")
	# 2014: species languages + subrace bonus
	var r14d := CharBuild.set_species(mk(r14(), ["fighter"]), r14(), {"ref": "dwarf", "lineage": "hill-dwarf"})
	var d14 := CharCalc.derive(r14d["doc"], r14())
	check("dwarvish" in (d14["profs"]["languages"] as Array) and "common" in (d14["profs"]["languages"] as Array), "2014 dwarf languages")
	eq(str(d14["species_text"]), "Hill Dwarf", "2014 species text = subrace")


func test_add_and_remove_level() -> void:
	var rs := r24()
	var doc := mk(rs, [], {"str": 15, "con": 14, "int": 13})
	var r1 := CharBuild.add_level(doc, rs, {"class": "fighter"})
	check(bool(r1["ok"]), "first level")
	eq(str(r1["doc"]["sheet"]["levels"][0]["hp_how"]), "first", "level 1 = first")
	eq(int(CharCalc.derive(r1["doc"], rs)["hp_max"]["value"]), 12, "level 1 HP")
	var r2 := CharBuild.add_level(r1["doc"], rs, {"class": "fighter", "hp_how": "roll", "hp_roll": 7})
	eq(int(CharCalc.derive(r2["doc"], rs)["hp_max"]["value"]), 21, "rolled 7 + 2")
	var r3 := CharBuild.add_level(r2["doc"], rs, {"class": "fighter", "hp_how": "avg", "subclass": "champion"})
	check(bool(r3["ok"]), "level 3 with subclass")
	var before := CharCalc.derive(r3["doc"], rs)
	var r4 := CharBuild.add_level(r3["doc"], rs, {"class": "fighter", "hp_how": "avg", "asi": {"str": 1, "con": 1},
		"choices": {"fighter:skills": ["athletics", "perception"]}})
	check(bool(r4["ok"]), "level 4 with ASI and choices")
	eq(int(CharCalc.derive(r4["doc"], rs)["abilities"]["str"]["score"]), 16, "ASI applied")
	var back := CharBuild.remove_last_level(r4["doc"], rs)
	check(bool(back["ok"]), "remove_last_level")
	eq(snap(CharCalc.derive(back["doc"], rs)), snap(before), "remove_last_level restores the previous derive exactly")
	var r5 := CharBuild.add_level(r4["doc"], rs, {"class": "wizard", "hp_how": "avg", "spells": {"add": [{"ref": "magic-missile", "state": "prepared"}]}})
	check(bool(r5["ok"]), "multiclass wizard with INT 13 and a spell")
	var before5 := CharCalc.derive(r4["doc"], rs)
	var back5 := CharBuild.remove_last_level(r5["doc"], rs)
	eq(snap(CharCalc.derive(back5["doc"], rs)), snap(before5), "removing the wizard level restores spells and swaps")
	var feat_lv := CharBuild.add_level(r3["doc"], rs, {"class": "fighter", "hp_how": "avg", "feat": {"ref": "alert"}})
	check(bool(feat_lv["ok"]), "level 4 feat Alert")
	eq(snap(CharCalc.derive(CharBuild.remove_last_level(feat_lv["doc"], rs)["doc"], rs)), snap(before), "feat level removed exactly")
	check(not bool(CharBuild.remove_last_level(mk(rs, []), rs)["ok"]), "nothing to remove")
	var sub := CharBuild.remove_last_level(r3["doc"], rs)
	check(not (sub["doc"]["sheet"]["subclasses"] as Dictionary).has("fighter"), "subclass removed with its level")


func test_choices_and_feats() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"])
	var c := CharBuild.set_choice(doc, rs, {"id": "fighter:fighting-style", "values": ["defense"]})
	check(bool(c["ok"]), "fighting style choice")
	var c2 := CharBuild.set_choice(c["doc"], rs, {"id": "fighter:fighting-style", "values": []})
	check(not (c2["doc"]["sheet"]["choices"] as Dictionary).has("fighter:fighting-style"), "empty values clear a choice")
	var f := CharBuild.add_feat(doc, rs, {"ref": "tough", "from": "manual"})
	check(bool(f["ok"]), "add_feat")
	var rm := CharBuild.remove_feat(f["doc"], rs, {"ref": "tough"})
	check(bool(rm["ok"]) and (rm["doc"]["sheet"]["feats"] as Array).is_empty(), "remove_feat by ref")
	check(not bool(CharBuild.remove_feat(doc, rs, {"index": 3})["ok"]), "remove_feat unknown index")
	var hu := mk(rs, ["fighter"], {}, {"species": {"ref": "human", "name": "", "lineage": "", "size": "medium"}})
	var v := CharBuild.set_choice(hu, rs, {"id": "species:human:versatile", "values": ["alert"]})
	check(bool(v["ok"]), "human versatile origin feat")
	eq(int(CharCalc.derive(v["doc"], rs)["init"]["bonus"]), 2, "versatile Alert adds PB to initiative")
	check(not bool(CharBuild.set_choice(hu, rs, {"id": "species:human:versatile", "values": ["grappler"]})["ok"]), "versatile only origin feats")
	var pr := CharBuild.set_choice(mk(rs, ["cleric"]), rs, {"id": "cleric:divine-order", "values": ["divine-order-protector"]})
	check(bool(pr["ok"]) and "heavy" in (CharCalc.derive(pr["doc"], rs)["profs"]["armor"] as Array), "Protector gives heavy armor")


func test_spells() -> void:
	var rs := r24()
	var w := mk(rs, ["wizard"], {"int": 16})
	var a := CharBuild.add_spell(w, rs, {"ref": "magic-missile", "class": "wizard"})
	check(bool(a["ok"]), "add_spell")
	eq(str(a["doc"]["sheet"]["spells"][0]["state"]), "prepared", "default state prepared (2024)")
	var c := CharBuild.add_spell(a["doc"], rs, {"ref": "fire-bolt", "class": "wizard"})
	eq(str(c["doc"]["sheet"]["spells"][1]["state"]), "known", "cantrips are known")
	var s := CharBuild.set_spell_state(c["doc"], rs, {"ref": "magic-missile", "class": "wizard", "state": "known"})
	check(bool(s["ok"]) and str(s["doc"]["sheet"]["spells"][0]["state"]) == "known", "unprepare")
	var rm := CharBuild.remove_spell(s["doc"], rs, {"ref": "magic-missile", "class": "wizard"})
	check(bool(rm["ok"]) and (rm["doc"]["sheet"]["spells"] as Array).size() == 1, "remove_spell")
	check(not bool(CharBuild.remove_spell(w, rs, {"ref": "nope", "class": "wizard"})["ok"]), "remove unknown spell")
	var b14 := CharBuild.add_spell(mk(r14(), ["bard"], {"cha": 14}), r14(), {"ref": "sleep", "class": "bard"})
	eq(str(b14["doc"]["sheet"]["spells"][0]["state"]), "known", "2014 bard knows spells")


func test_swaps() -> void:
	var rs := r24()
	# bard (level_up_one): at its maximum, a replacement needs a level-up grant
	var bard := mk(rs, ["bard"], {"cha": 14}, {"spells": [sp("sleep", "bard"), sp("thunderwave", "bard"), sp("charm-person", "bard"), sp("healing-word", "bard")]})
	var r := CharBuild.remove_spell(bard, rs, {"ref": "sleep", "class": "bard"})
	check(not bool(r["ok"]) and "swap_not_allowed" in codes(r["errors"]), "bard replacement refused without budget")
	check(bool(CharBuild.remove_spell(CharBuild.set_helper(bard, rs, {"on": false})["doc"], rs, {"ref": "sleep", "class": "bard"})["ok"]),
		"helper off: no swap checks")
	var g := CharBuild.grant_swaps(bard, rs, {"event": "level_up", "class": "bard"})
	eq(int(g["doc"]["sheet"]["swaps"]["bard"]["spells"]), 1, "level-up grant")
	var r2 := CharBuild.remove_spell(g["doc"], rs, {"ref": "sleep", "class": "bard"})
	check(bool(r2["ok"]), "bard replacement allowed after the grant")
	eq(int(r2["doc"]["sheet"]["swaps"]["bard"]["spells"]), 0, "the grant is used up")
	var refill := CharBuild.add_spell(r2["doc"], rs, {"ref": "cure-wounds", "class": "bard", "state": "prepared"})
	check(bool(refill["ok"]), "filling the free place is not a replacement")
	check(not bool(CharBuild.remove_spell(refill["doc"], rs, {"ref": "thunderwave", "class": "bard"})["ok"]), "a second replacement refused")
	var lvl := CharBuild.add_level(bard, rs, {"class": "bard", "hp_how": "avg"})
	eq(int(lvl["doc"]["sheet"]["swaps"]["bard"]["spells"]), 1, "add_level grants the bard's replacement")
	eq(int(CharCalc.derive(lvl["doc"], rs)["swaps"]["bard"]["spells"]["left"]), 1, "derived swaps left")
	# paladin (long_rest_one)
	var pal := mk(rs, ["paladin"], {"cha": 14, "str": 13}, {"spells": [sp("bless", "paladin"), sp("cure-wounds", "paladin")]})
	var p1 := CharBuild.set_spell_state(pal, rs, {"ref": "bless", "class": "paladin", "state": "known"})
	check(not bool(p1["ok"]), "paladin cannot unprepare at the maximum without a long rest")
	check(int(CharBuild.add_level(pal, rs, {"class": "paladin", "hp_how": "avg"})["doc"]["sheet"]["swaps"].get("paladin", {}).get("spells", 0)) == 0,
		"a level-up gives the paladin no replacement")
	var lr := CharBuild.grant_swaps(pal, rs, {"event": "long_rest"})
	var p2 := CharBuild.set_spell_state(lr["doc"], rs, {"ref": "bless", "class": "paladin", "state": "known"})
	check(bool(p2["ok"]), "paladin replacement after a long rest")
	eq(int(p2["doc"]["sheet"]["swaps"]["paladin"]["spells"]), 0, "long-rest grant used")
	# cleric (long_rest_any): free
	var cl := mk(rs, ["cleric"], {"wis": 14}, {"spells": [sp("bless", "cleric"), sp("cure-wounds", "cleric"), sp("healing-word", "cleric"), sp("command", "cleric")]})
	check(bool(CharBuild.remove_spell(cl, rs, {"ref": "bless", "class": "cleric"})["ok"]), "cleric replaces freely")
	eq(int(CharCalc.derive(cl, rs)["swaps"]["cleric"]["spells"]["left"]), -1, "cleric: unlimited")
	# 2014 cantrips: never
	var w14 := mk(r14(), ["wizard"], {"int": 16}, {"spells": [sp("fire-bolt", "wizard", "known"), sp("light", "wizard", "known"), sp("prestidigitation", "wizard", "known")]})
	var w14g := CharBuild.grant_swaps(w14, r14(), {"event": "long_rest"})
	var c14 := CharBuild.remove_spell(w14g["doc"], r14(), {"ref": "light", "class": "wizard"})
	check(not bool(c14["ok"]) and "swap_not_allowed" in codes(c14["errors"]), "2014 cantrip never replaced")
	eq(r14().swap_mode("wizard", "cantrips"), "never", "2014 cantrip swap mode")
	eq(rs.swap_mode("wizard", "cantrips"), "long_rest_one", "2024 wizard cantrips")
	eq(rs.swap_mode("fighter", "spells"), "never", "non-caster")


func test_items() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter"])
	var a := CharBuild.add_item(doc, rs, {"ref": "longsword", "qty": 1})
	check(bool(a["ok"]), "add_item by bare slug")
	var it: Dictionary = a["doc"]["sheet"]["items"][0]
	eq(str(it["ref"]), "item:longsword", "bare slug resolved to item:")
	var uid := str(it["uid"])
	eq(str(a["result"]["uid"]), uid, "uid returned")
	var u := CharBuild.update_item(a["doc"], rs, {"uid": uid, "equipped": true, "notes": "family blade", "qty": 2})
	check(bool(u["ok"]) and bool(u["doc"]["sheet"]["items"][0]["equipped"]) and int(u["doc"]["sheet"]["items"][0]["qty"]) == 2, "update_item")
	check((CharCalc.derive(u["doc"], rs)["attacks"] as Array).size() == 1, "equipped weapon gives an attack row")
	var r := CharBuild.remove_item(u["doc"], rs, {"uid": uid})
	check(bool(r["ok"]) and (r["doc"]["sheet"]["items"] as Array).is_empty(), "remove_item")
	check(not bool(CharBuild.update_item(doc, rs, {"uid": "zz"})["ok"]), "unknown uid")
	var m := CharBuild.add_item(doc, rs, {"ref": "ring-of-protection"})
	eq(str(m["doc"]["sheet"]["items"][0]["ref"]), "magic_item:ring-of-protection", "magic item slug resolved")
	var two := CharBuild.add_item(a["doc"], rs, {"ref": "dagger"})
	check(str(two["doc"]["sheet"]["items"][0]["uid"]) != str(two["doc"]["sheet"]["items"][1]["uid"]), "unique uids")


func test_equipment_2024() -> void:
	var rs := r24()
	var f := mk(rs, ["fighter"], {"str": 15})
	var c := CharBuild.apply_starting_equipment(f, rs, {"class": {"option": "C"}})
	check(bool(c["ok"]), "fighter option C")
	eq(int(c["gp"]), 155, "option C gives 155 GP")
	eq((c["doc"]["sheet"]["items"] as Array).size(), 0, "option C gives no items")
	var a := CharBuild.apply_starting_equipment(f, rs, {"class": {"option": "A"}})
	check(bool(a["ok"]), "fighter option A")
	eq(int(a["gp"]), 4, "option A gold")
	var refs: Array = (a["doc"]["sheet"]["items"] as Array).map(func(x: Dictionary) -> String: return str(x["ref"]))
	eq(refs, ["item:chain-mail", "item:greatsword", "item:flail", "item:javelin", "item:dungeoneers-pack"], "option A items")
	check(not ("item:shield" in refs), "no shield in fighter option A")
	eq(int((a["doc"]["sheet"]["items"] as Array)[3]["qty"]), 8, "8 javelins")
	check(not bool(CharBuild.apply_starting_equipment(f, rs, {"class": {"option": "D"}})["ok"]), "unknown option refused")
	# bard A needs the instrument pick
	var b := mk(rs, ["bard"], {"cha": 14})
	var b1 := CharBuild.apply_starting_equipment(b, rs, {"class": {"option": "A"}})
	check(not bool(b1["ok"]), "bard A without the instrument refused")
	var b2 := CharBuild.apply_starting_equipment(b, rs, {"class": {"option": "A"}, "picks": {"instrument": "lute"}})
	check(bool(b2["ok"]), "bard A with a lute")
	check((b2["doc"]["sheet"]["items"] as Array).any(func(x: Dictionary) -> bool: return str(x["ref"]) == "item:lute"), "lute added")
	check(not bool(CharBuild.apply_starting_equipment(b, rs, {"class": {"option": "A"}, "picks": {"instrument": "longsword"}})["ok"]),
		"a longsword is not an instrument")
	# class + background, same_as pick (Soldier gaming set = the chosen tool)
	var s := mk(rs, ["fighter"], {}, {"background": {"ref": "soldier", "name": "", "asi": {"str": 2, "con": 1}},
		"choices": {"background:soldier:tool": ["dice-set"]}})
	var sb := CharBuild.apply_starting_equipment(s, rs, {"class": {"option": "A"}, "background": {"option": "A"}})
	check(bool(sb["ok"]), "fighter A + soldier A")
	eq(int(sb["gp"]), 18, "4 + 14 GP")
	check((sb["doc"]["sheet"]["items"] as Array).any(func(x: Dictionary) -> bool: return str(x["ref"]) == "item:dice-set"), "same_as: the chosen gaming set")
	var sc := CharBuild.apply_starting_equipment(s, rs, {"class": {"option": "C"}, "background": {"option": "B"}})
	eq(int(sc["gp"]), 205, "155 + 50 GP")
	var helper_off := CharBuild.set_helper(b, rs, {"on": false})["doc"] as Dictionary
	check(not bool(CharBuild.apply_starting_equipment(helper_off, rs, {"class": {"option": "A"}})["ok"]),
		"a missing pick cannot be applied even without the helper")


func test_equipment_2014() -> void:
	var rs := r14()
	var f := mk(rs, ["fighter"], {"str": 15})
	var g := CharBuild.apply_starting_equipment(f, rs, {"class": {"groups": {"g1": 0, "g2": 0, "g3": 1}}, "picks": {"martial": "longsword"}})
	check(bool(g["ok"]), "2014 fighter groups with a martial pick")
	var refs: Array = (g["doc"]["sheet"]["items"] as Array).map(func(x: Dictionary) -> String: return str(x["ref"]))
	eq(refs, ["item:chain-mail", "item:longsword", "item:shield", "item:explorers-pack"], "group items")
	check(not bool(CharBuild.apply_starting_equipment(f, rs, {"class": {"groups": {"g1": 0, "g2": 0, "g3": 1}}, "picks": {"martial": "dagger"}})["ok"]),
		"a dagger is not a martial weapon")
	var two := CharBuild.apply_starting_equipment(f, rs, {"class": {"groups": {"g1": 1, "g2": 1, "g3": 0}}, "picks": {"martial": ["rapier", "flail"]}})
	check(bool(two["ok"]), "two martial weapons")
	check(not bool(CharBuild.apply_starting_equipment(f, rs, {"class": {"groups": {"g1": 1, "g2": 1, "g3": 0}}, "picks": {"martial": ["rapier"]}})["ok"]),
		"two picks needed")
	check(not bool(CharBuild.apply_starting_equipment(f, rs, {"class": {"groups": {"g1": 0}}})["ok"]), "every group needs a choice")
	var w := CharBuild.apply_starting_equipment(f, rs, {"class": {"wealth": 120}})
	check(bool(w["ok"]) and int(w["gp"]) == 120 and (w["doc"]["sheet"]["items"] as Array).is_empty(), "starting wealth 120 GP")
	check(not bool(CharBuild.apply_starting_equipment(f, rs, {"class": {"wealth": 300}})["ok"]), "wealth above 5d4 × 10 refused")


func test_set_helper() -> void:
	var rs := r24()
	var free := mk(rs, ["fighter"], {"dex": 14}, {}, false)
	free["sheet"]["overrides"] = {"ac": {"value": 18, "rule": 12, "origin": "manual", "mode": "pin"},
		"class_text": {"value": "Kämpferin", "rule": "Fighter", "origin": "manual", "mode": "pin"}}
	var no_rs := CharBuild.set_helper(free, null, {"on": true})
	check(not bool(no_rs["ok"]) and "rules_missing" in codes(no_rs["errors"]), "helper on refused without the rules package")
	var keep := CharBuild.set_helper(free, rs, {"on": true, "manual": "offset"})
	check(bool(keep["ok"]), "helper on, keep own values")
	var ov: Dictionary = keep["doc"]["sheet"]["overrides"]
	eq(str(ov["ac"]["mode"]), "offset", "AC kept as offset")
	eq(str(ov["ac"]["origin"]), "import", "AC origin import")
	eq(str(ov["class_text"]["mode"]), "pin", "text stays a pin")
	var d := CharCalc.derive(keep["doc"], rs)
	eq(CharCalc.override_effective(ov["ac"], CharCalc.rule_value(d, "ac")), 18, "effective AC unchanged after the conversion")
	# the offset follows the rules: chain mail + shield raise the rule value
	var armored: Dictionary = keep["doc"].duplicate(true)
	(armored["sheet"]["items"] as Array).append({"uid": "s", "ref": "item:shield", "equipped": true})
	eq(CharCalc.override_effective(ov["ac"], CharCalc.rule_value(CharCalc.derive(armored, rs), "ac")), 20, "offset moves with a shield (+2)")
	var drop := CharBuild.set_helper(free, rs, {"on": true, "manual": "drop"})
	check(bool(drop["ok"]) and (drop["doc"]["sheet"]["overrides"] as Dictionary).is_empty(), "drop removes manual overrides")
	var bad := mk(rs, ["fighter"], {"str": 22}, {}, false)
	var rb := CharBuild.set_helper(bad, rs, {"on": true})
	check(not bool(rb["ok"]) and "ability_over_max" in codes(rb["errors"]), "helper on refused with STR 22")
	check(not str(rb["error"]).is_empty(), "refusal text")
	var off := CharBuild.set_helper(keep["doc"], rs, {"on": false})
	check(bool(off["ok"]) and not bool(off["doc"]["sheet"]["helper"]), "helper off")
	eq(str(off["doc"]["sheet"]["overrides"]["ac"]["origin"]), "manual", "import override becomes manual")
	eq(int(off["doc"]["sheet"]["overrides"]["ac"]["value"]), 18, "with its effective value")
	# helper off without the package: the projected values become pins
	var proj := mk(rs, ["fighter"], {}, {"proj": {"ac": 17, "hp_max": 31, "darkvision": 12.0, "class_name": "Kämpfer"}})
	var po := CharBuild.set_helper(proj, null, {"on": false})
	var pov: Dictionary = po["doc"]["sheet"]["overrides"]
	check(bool(po["ok"]) and int(pov["ac"]["value"]) == 17 and int(pov["hp_max"]["value"]) == 31, "proj values pinned")
	eq(int(pov["darkvision_ft"]["value"]), 60, "darkvision cells → ft")


func test_set_override() -> void:
	var rs := r24()
	var free := mk(rs, ["fighter"], {"dex": 14}, {}, false)
	var o := CharBuild.set_override(free, rs, {"key": "ac", "value": 15})
	check(bool(o["ok"]), "free override")
	var rec: Dictionary = o["doc"]["sheet"]["overrides"]["ac"]
	check(int(rec["value"]) == 15 and int(rec["rule"]) == 12 and str(rec["origin"]) == "manual" and str(rec["mode"]) == "pin", "override record")
	var cl := CharBuild.set_override(o["doc"], rs, {"key": "ac", "value": null})
	check(not (cl["doc"]["sheet"]["overrides"] as Dictionary).has("ac"), "override cleared")
	var on := mk(rs, ["fighter"])
	check(not bool(CharBuild.set_override(on, rs, {"key": "ac", "value": 15})["ok"]), "refused with the helper on")


func test_set_rules() -> void:
	var rs := r24()
	var doc := mk(rs, ["fighter", "fighter", "fighter", "artificer"], {"dex": 13, "wis": 13}, {"species": {"ref": "elf", "name": "", "lineage": "wood-elf", "size": ""},
		"background": {"ref": "soldier", "name": "", "asi": {}}, "subclasses": {"fighter": "champion"},
		"feats": [{"ref": "alert", "from": "manual", "choices": {}}], "spells": [sp("fire-bolt", "wizard", "known")]})
	var r := CharBuild.set_rules(doc, r14(), {"template": "dnd5e-2014"})
	check(bool(r["ok"]), "switch to 2014")
	var sh: Dictionary = r["doc"]["sheet"]
	eq(str(sh["rules"]), r14().id, "rules id switched")
	eq(str(sh["species"]["ref"]), "elf", "elf exists in both")
	eq(str(sh["species"]["lineage"]), "", "wood elf is not a 2014 subrace here")
	eq(str(sh["background"]["ref"]), "", "soldier unknown in the 2014 mini set")
	eq(str(sh["background"]["name"]), "Soldier", "its name kept as free text")
	eq((sh["levels"] as Array).size(), 3, "fighter levels kept")
	eq(str((sh["classes_free"] as Array)[0]["name"]) if not (sh["classes_free"] as Array).is_empty() else "", "Artificer", "an unknown class becomes a free class")
	eq(str(sh["subclasses"]["fighter"]), "champion", "champion kept")
	eq((sh["feats"] as Array).size(), 0, "alert dropped (not in 2014)")
	check(not (r["result"]["issues"] as Array).is_empty(), "unmapped parts reported")
	check(not bool(CharBuild.set_rules(doc, null, {})["ok"]), "set_rules needs a rule set")
