extends Node
## Tests for rules/multiclass.gd: prerequisites (any/all groups, leaving and entering class), caster level and the shared
## slot table per edition (paladin 3 + wizard 2: 2024 → [4,3], 2014 → [4,2]), pact magic kept separate, the proficiencies
## a later class grants and the multiclass choice points.
## Run: DMC_WORKSPACE=<scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_multiclass_test.gd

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
		print("rules_multiclass_test: %d failure(s)" % failures)
		return
	test_meets()
	test_can_add()
	test_caster_level_and_slots()
	test_pact()
	test_gains()
	print("rules_multiclass_test: %d failure(s)" % failures)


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


static func mk(rs: RuleSet, classes: Array, ab: Dictionary = {}) -> Dictionary:
	var doc := CharBuild.new_doc("T", rs.id, rs.id, true)
	var base := {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10}
	for k: Variant in ab:
		base[k] = ab[k]
	doc["sheet"]["abilities_base"] = base
	var i := 0
	for c: Variant in classes:
		(doc["sheet"]["levels"] as Array).append({"class": str(c), "hp_how": "first" if i == 0 else "avg", "hp": 0})
		i += 1
	return doc


static func maxes(d: Dictionary) -> Array:
	return (d["slots"] as Array).map(func(s: Dictionary) -> int: return int(s["max"]))


func test_meets() -> void:
	var rs := r24()
	check(bool(Multiclass.meets({"str": 13, "dex": 8}, rs, "fighter")["ok"]), "fighter: STR 13")
	check(bool(Multiclass.meets({"str": 8, "dex": 13}, rs, "fighter")["ok"]), "fighter: or DEX 13")
	var f := Multiclass.meets({"str": 12, "dex": 12}, rs, "fighter")
	check(not bool(f["ok"]) and bool(f["any"]) and (f["missing"] as Array).size() == 2, "fighter: neither – both alternatives listed")
	check(bool(Multiclass.meets({"dex": 13, "wis": 13}, rs, "monk")["ok"]), "monk: DEX and WIS 13")
	var m := Multiclass.meets({"dex": 13, "wis": 12}, rs, "monk")
	check(not bool(m["ok"]) and (m["missing"] as Array).size() == 1 and str(m["missing"][0]["ability"]) == "wis", "monk: WIS missing")
	check(not bool(Multiclass.meets({"str": 13, "cha": 12}, rs, "paladin")["ok"]), "paladin needs STR and CHA")


func test_can_add() -> void:
	var rs := r24()
	check(bool(Multiclass.can_add(mk(rs, []), rs, "wizard")["ok"]), "first class: no prerequisite")
	check(bool(Multiclass.can_add(mk(rs, ["fighter"], {"str": 8, "dex": 8}), rs, "fighter")["ok"]), "continuing a class needs nothing")
	var no_int := Multiclass.can_add(mk(rs, ["fighter"], {"str": 14, "int": 8}), rs, "wizard")
	check(not bool(no_int["ok"]), "entering wizard needs INT 13")
	check((no_int["missing"] as Array).any(func(x: Dictionary) -> bool: return str(x["class"]) == "wizard" and str(x["ability"]) == "int"), "missing INT named")
	check(bool(Multiclass.can_add(mk(rs, ["fighter"], {"str": 14, "int": 13}), rs, "wizard")["ok"]), "INT 13 is enough")
	var leaving := Multiclass.can_add(mk(rs, ["fighter"], {"str": 12, "dex": 12, "int": 13}), rs, "wizard")
	check(not bool(leaving["ok"]), "leaving fighter needs STR or DEX 13")
	check((leaving["missing"] as Array).any(func(x: Dictionary) -> bool: return str(x["class"]) == "fighter"), "the current class is named")
	check(not bool(Multiclass.can_add(mk(rs, ["fighter"], {"str": 14}), rs, "artificer")["ok"]), "unknown class")
	# scores after bonuses count (soldier +2 STR)
	var bonus := mk(rs, ["wizard"], {"int": 14, "str": 11})
	bonus["sheet"]["background"] = {"ref": "soldier", "name": "", "asi": {"str": 2, "con": 1}}
	check(bool(Multiclass.can_add(bonus, rs, "fighter")["ok"]), "STR 11 + 2 from the background meets 13")
	# through CharBuild with the helper on
	var r := CharBuild.add_level(mk(rs, ["fighter"], {"str": 14, "int": 8}), rs, {"class": "wizard", "hp_how": "avg"})
	check(not bool(r["ok"]) and str(r["error"]).contains("13"), "add_level refused with a text naming the need")


func test_caster_level_and_slots() -> void:
	var levels := {"paladin": 3, "wizard": 2}
	eq(Multiclass.caster_level(levels, r24(), {}), 4, "2024 paladin 3 + wizard 2: caster level 4 (half rounded up)")
	eq(Multiclass.slots(levels, r24(), {}), [4, 3], "2024 slots [4,3]")
	eq(Multiclass.caster_level(levels, r14(), {}), 3, "2014: caster level 3 (half rounded down)")
	eq(Multiclass.slots(levels, r14(), {}), [4, 2], "2014 slots [4,2]")
	var d24 := CharCalc.derive(mk(r24(), ["paladin", "paladin", "paladin", "wizard", "wizard"], {"str": 13, "cha": 13, "int": 13}), r24())
	eq(maxes(d24), [4, 3], "derived 2024 multiclass slots")
	var d14 := CharCalc.derive(mk(r14(), ["paladin", "paladin", "paladin", "wizard", "wizard"], {"str": 13, "cha": 13, "int": 13}), r14())
	eq(maxes(d14), [4, 2], "derived 2014 multiclass slots")
	# a single spellcasting class uses its own table
	eq(Multiclass.slots({"paladin": 5}, r24(), {}), [4, 2], "single paladin 5: own table")
	eq(Multiclass.slots({"fighter": 3, "wizard": 1}, r24(), {}), [2], "fighter + wizard 1: wizard table")
	eq(Multiclass.slots({"fighter": 5}, r24(), {}), [], "no caster: no slots")
	eq(Multiclass.slots({"paladin": 1, "wizard": 1}, r14(), {}), [2], "2014 paladin 1 does not count yet")
	eq(Multiclass.caster_type(r24(), "warlock"), "pact", "warlock is a pact caster")
	eq(Multiclass.caster_level({"warlock": 5, "wizard": 3}, r24(), {}), 3, "pact levels do not count")


func test_pact() -> void:
	var rs := r24()
	eq(Multiclass.pact({"warlock": 3}, rs), {"level": 2, "max": 2}, "warlock 3: two 2nd-level pact slots")
	eq(Multiclass.pact({"warlock": 11}, rs), {"level": 5, "max": 3}, "warlock 11")
	var d := CharCalc.derive(mk(rs, ["warlock", "warlock", "warlock", "wizard", "wizard"], {"cha": 13, "int": 13}), rs)
	eq(maxes(d), [3], "warlock 3 + wizard 2: wizard's own slots")
	eq(int(d["pact"]["level"]), 2, "pact slots separate: level")
	eq(int(d["pact"]["max"]), 2, "pact slots separate: count")
	eq(Multiclass.pact({"fighter": 3}, rs), {"level": 0, "max": 0}, "no pact without a warlock")


func test_gains() -> void:
	var rs := r24()
	var g := Multiclass.proficiencies_gained(rs, "fighter")
	eq(g.get("armor", []), ["light", "medium", "shield"], "fighter MC armor")
	eq(g.get("weapons", []), ["martial"], "fighter MC weapons")
	var rogue := Multiclass.proficiencies_gained(rs, "rogue")
	check(rogue.get("choose") is Array and (rogue["choose"] as Array).size() == 1, "rogue MC: one choice")
	eq(Multiclass.proficiencies_gained(rs, "wizard"), {}, "wizard MC grants nothing")
	var d := CharCalc.derive(mk(rs, ["wizard", "fighter"], {"str": 13, "int": 13}), rs)
	var armor: Array = d["profs"]["armor"]
	check("light" in armor and "medium" in armor and "shield" in armor and not ("heavy" in armor), "wizard → fighter armor gains")
	check("martial" in (d["profs"]["weapons"] as Array), "martial weapons gained")
	check(not (d["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "fighter:skills"), "no fighter skill choice as 2nd class")
	var b := CharCalc.derive(mk(rs, ["fighter", "bard"], {"str": 13, "cha": 13}), rs)
	check((b["choices_open"] as Array).any(func(c: Dictionary) -> bool: return str(c["id"]) == "mc:bard:skills" and int(c["n"]) == 1), "bard MC: one skill")
	var r := CharBuild.set_choice(mk(rs, ["fighter", "rogue"], {"str": 13, "dex": 13}), rs, {"id": "mc:rogue:skills", "values": ["stealth"]})
	check(bool(r["ok"]), "rogue MC skill chosen")
	check(float(CharCalc.derive(r["doc"], rs)["skills"]["stealth"]["prof"]) == 1.0, "stealth proficient")
	check(not bool(CharBuild.set_choice(mk(rs, ["fighter", "rogue"], {"str": 13, "dex": 13}), rs, {"id": "mc:rogue:skills", "values": ["arcana"]})["ok"]),
		"arcana not on the rogue list")
