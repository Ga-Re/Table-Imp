extends Node
## Tests for SheetFormula (sheets/core/sheet_formula.gd): identifiers without "-", precedence, floor division, comparisons,
## and/or/not, lazy if, every function, limits, refs through the resolver, namespace whitelist, injection strings, calc
## ordering with cycles, dice templates and the LRU cache.
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_formula_test.gd

var failures := 0

const VALUES := {
	"mod.str": 3.0, "ability.str": 16.0, "skill.sleight_of_hand": 7.0, "skill.athletics": 5.0, "pb": 2.0, "level": 3.0,
	"helper": true, "spell.any": false, "res.second_wind.max": 2.0, "slots.3.max": 2.0, "custom.renown": 4.0,
	"speed.fly": 0.0, "coins.gp": 12.0, "class_col.fighter.second_wind": 2.0, "mod.dex": -1.0,
}


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	var same := false
	if (a is float or a is int) and (b is float or b is int):
		same = float(a) == float(b)
	elif typeof(a) == typeof(b):
		same = a == b
	if not same:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func resolve(ref: String) -> Variant:
	if ref == "items.weight":
		return [1.5, 2.0, 0.5]
	if ref == "spells.prepared":
		return [1.0, 1.0, 0.0, 1.0]
	return VALUES.get(ref)


func val(src: String) -> Variant:
	var r := SheetFormula.evaluate(src, resolve)
	if not bool(r["ok"]):
		failures += 1
		print("TEST FAIL: %s did not evaluate: %s" % [src, r["error"]])
		return null
	return r["value"]


func fails(src: String, msg: String) -> void:
	var r := SheetFormula.evaluate(src, resolve)
	check(not bool(r["ok"]), "%s should fail (%s), got %s" % [src, msg, r.get("value")])


func compile_fails(src: String, msg: String) -> void:
	var c := SheetFormula.compile(src)
	check(not bool(c["ok"]), "%s should not compile (%s)" % [src, msg])


func run() -> void:
	test_idents()
	test_arithmetic()
	test_logic()
	test_functions()
	test_limits()
	test_namespace()
	test_injection()
	test_order()
	test_dice()
	test_cache()
	print("sheet_formula_test: %d failure(s)" % failures)


func test_idents() -> void:
	eq(val("@mod.str-1"), 2.0, "@mod.str-1 is the modifier minus one")
	eq(val("@mod.str - 1"), 2.0, "with spaces")
	eq(val("@skill.sleight_of_hand"), 7.0, "slug with underscores resolves")
	eq(val("@res.second_wind.max"), 2.0, "resource ref")
	eq(val("@class_col.fighter.second_wind"), 2.0, "class column ref")
	eq(val("@slots.3.max"), 2.0, "slots ref with a number part")
	var c := SheetFormula.compile("@mod.str-1+@pb*@mod.str")
	eq(Array(c["refs"]), ["mod.str", "pb"], "refs unique and in order, without @")
	compile_fails("@skill.sleight-of-hand", "a '-' is never part of an identifier: @skill.sleight - of - hand → unknown names")
	compile_fails("@Mod.str", "upper case")
	compile_fails("@", "empty ref")
	compile_fails("@mod.", "trailing dot")


func test_arithmetic() -> void:
	eq(val("1 + 2 * 3"), 7.0, "* before +")
	eq(val("(1 + 2) * 3"), 9.0, "parentheses")
	eq(val("10 - 4 - 3"), 3.0, "left associative minus")
	eq(val("2 * 3 % 4"), 2.0, "* and % left to right")
	eq(val("7 / 2"), 3.0, "division rounds down")
	eq(val("-3 / 2"), -2.0, "floor division of negatives")
	eq(val("-7 % 3"), 2.0, "floor modulo")
	eq(val("--4"), 4.0, "double negation")
	eq(val("1.5 * 2"), 3.0, "decimals")
	eq(val("@ability.str * 15"), 240.0, "carry capacity")
	eq(val("true + true"), 2.0, "bools as numbers")
	fails("1 / 0", "division by zero")
	fails("5 % 0", "modulo by zero")
	compile_fails("1 +", "missing operand")
	compile_fails("(1 + 2", "missing )")
	compile_fails("1 2", "two numbers")
	compile_fails("1d20", "dice are not formulas")


func test_logic() -> void:
	eq(val("1 < 2"), true, "<")
	eq(val("2 <= 2"), true, "<=")
	eq(val("3 > 4"), false, ">")
	eq(val("4 >= 5"), false, ">=")
	eq(val("@pb == 2"), true, "==")
	eq(val("@pb != 2"), false, "!=")
	eq(val("@spell.any or @helper == 0"), false, "or of two false")
	eq(val("@spell.any or @helper"), true, "or")
	eq(val("@helper and @level >= 3"), true, "and")
	eq(val("not @spell.any"), true, "not")
	eq(val("not 1 < 2"), false, "not binds weaker than comparisons")
	eq(val("1 < 2 and 3 < 2 or true"), true, "and before or")
	eq(val("false and 1 / 0"), false, "and is lazy")
	eq(val("true or 1 / 0"), true, "or is lazy")
	compile_fails("1 < 2 < 3", "chained comparison")
	compile_fails("1 = 2", "single =")


func test_functions() -> void:
	eq(val("if(1, 1, 1/0)"), 1.0, "lazy if (else branch never evaluated)")
	eq(val("if(0, 1/0, 5)"), 5.0, "lazy if (then branch never evaluated)")
	eq(val("min(3, 1, 2)"), 1.0, "min")
	eq(val("max(3, 1, 2)"), 3.0, "max")
	eq(val("floor(2.7)"), 2.0, "floor")
	eq(val("floor(-2.5)"), -3.0, "floor negative")
	eq(val("ceil(2.1)"), 3.0, "ceil")
	eq(val("round(2.5)"), 3.0, "round")
	eq(val("clamp(15, 0, 10)"), 10.0, "clamp high")
	eq(val("clamp(-5, 0, 10)"), 0.0, "clamp low")
	eq(val("abs(-4)"), 4.0, "abs")
	eq(val("mod(15)"), 2.0, "mod(15)")
	eq(val("mod(8)"), -1.0, "mod(8)")
	eq(val("mod(@ability.str)"), 3.0, "mod of a ref")
	eq(val("sum(@items.weight)"), 4.0, "sum of a list ref")
	eq(val("count(@spells.prepared)"), 3.0, "count of a list ref (non-zero entries)")
	eq(val("sum(1, 2, 3)"), 6.0, "sum of numbers")
	compile_fails("@items.weight + 1", "list ref outside sum/count")
	compile_fails("max(@items.weight)", "list ref in another function")
	compile_fails("clamp(1, 2)", "wrong arity")
	compile_fails("abs()", "no arguments")
	compile_fails("min", "function without (")
	compile_fails("min(1,2,3,4,5,6,7,8,9)", "more than 8 arguments")


func test_limits() -> void:
	var long := "1+".repeat(128) + "1"
	check(long.length() == 257, "long formula has 257 chars")
	compile_fails(long, "257 characters")
	var depth16 := "(".repeat(16) + "1" + ")".repeat(16)
	check(bool(SheetFormula.compile(depth16)["ok"]), "16 levels of nesting are fine")
	compile_fails("(".repeat(17) + "1" + ")".repeat(17), "depth 17")
	compile_fails("-".repeat(17) + "1", "17 nested negations")
	var nodes128 := "-1" + "+1".repeat(63)      # 1 negation + 64 numbers + 63 operators = 128 nodes
	check(bool(SheetFormula.compile(nodes128)["ok"]), "128 nodes are fine")
	compile_fails("1+".repeat(64) + "1", "129 nodes")
	fails("1000 * 10000", "1e7 result")
	compile_fails("10000000", "number above 1e6")
	fails("1000 * 1000 + 1", "just above 1e6")
	eq(val("1000 * 1000"), 1000000.0, "exactly 1e6 is fine")
	check(bool(SheetFormula.compile("@ac+".repeat(31) + "@ac")["ok"]), "32 refs are fine")
	compile_fails("@ac+".repeat(32) + "@ac", "33 refs")
	fails("@class.unknown", "a known namespace with an unknown key fails at evaluation (no value)")


func test_namespace() -> void:
	for ok: String in ["level", "pb", "xp", "helper", "ability.str", "mod.cha", "save.wis", "check.int", "skill.stealth",
			"passive.perception", "ac", "init", "speed", "speed.fly", "hp", "hp.max", "hp.temp", "class.fighter",
			"class_col.fighter.second_wind", "caster_level", "spell.any", "spell.dc", "spell.attack", "slots.1.max",
			"slots.9.used", "res.rage.max", "res.second_wind.used", "custom.renown", "calc.carry", "exhaustion",
			"inspiration", "coins.gp", "items.weight", "spells.prepared", "@mod.str"]:
		check(SheetFormula.namespace_ok(ok), "namespace ok: " + ok)
	for bad: String in ["foo", "foo.bar", "ability.luck", "mod", "speed.teleport", "hp.min", "slots.10.max", "slots.0.max",
			"slots.1.left", "res.rage", "spell.level", "coins.mp", "items.count", "level.5", "class_col.fighter", "os.name"]:
		check(not SheetFormula.namespace_ok(bad), "namespace rejected: " + bad)
	compile_fails("@os.name", "unknown namespace")
	compile_fails("@foo + 1", "unknown plain ref")
	check(SheetFormula.is_list_ref("@items.weight") and not SheetFormula.is_list_ref("ac"), "is_list_ref")


func test_injection() -> void:
	for src: String in ["OS.get_name()", "instance_from_id(1)", "str_to_var(\"x\")", "\"a\".get(\"x\")", "`rm -rf`",
			"$Node", "get(\"x\")", "call(\"quit\")", "load(\"res://x.gd\")", "ClassDB.instantiate(\"Node\")", "@mod.str.call()",
			"1; quit()", "preload(\"x\")", "[1, 2]", "{}", "a.b", "self", "Engine", "@mod.str#", "1\n+1"]:
		compile_fails(src, "injection string")


func test_order() -> void:
	var o := SheetFormula.order({"push": "@calc.carry * 2", "carry": "@ability.str * 15", "base": "10"})
	check(bool(o["ok"]), "order ok: %s" % o["error"])
	var keys: Array = o["order"]
	check(keys.find("carry") < keys.find("push"), "carry before push")
	eq(keys.size(), 3, "all keys ordered")
	var cyc := SheetFormula.order({"a": "@calc.b + 1", "b": "@calc.c", "c": "@calc.a"})
	check(not bool(cyc["ok"]) and (cyc["cycle"] as Array).size() >= 3, "cycle found: %s" % [cyc["cycle"]])
	var self_ref := SheetFormula.order({"a": "@calc.a"})
	check(not bool(self_ref["ok"]) and (self_ref["cycle"] as Array).has("a"), "self reference is a cycle")
	var missing := SheetFormula.order({"a": "@calc.nope"})
	check(not bool(missing["ok"]) and str(missing["error"]).contains("nope"), "unknown calc key reported")


func test_dice() -> void:
	var r := SheetFormula.dice_text("1d20+{@skill.athletics}", resolve)
	check(bool(r["ok"]), "dice text ok: %s" % r["error"])
	eq(r["formula"], "1d20+5", "dice text filled")
	var neg := SheetFormula.dice_text("1d20+{@mod.dex}", resolve)
	eq(neg["formula"], "1d20-1", "+- folded to -")
	var neg2 := SheetFormula.dice_text("1d8 + {@mod.dex} + {-@mod.dex}", resolve)
	check(bool(neg2["ok"]), "folded with spaces: %s" % neg2["error"])
	eq(neg2["formula"], "1d8 -1 + 1", "+ - folded")
	eq(SheetFormula.fold_signs("1d4--2"), "1d4+2", "-- folded to +")
	check(not bool(SheetFormula.dice_text("1d20+{@skill.athletics", resolve)["ok"]), "unmatched {")
	check(not bool(SheetFormula.dice_text("1d20+}", resolve)["ok"]), "unmatched }")
	check(not bool(SheetFormula.dice_text("1d{@pb}((", resolve)["ok"]), "result must be a dice formula")
	check(not bool(SheetFormula.dice_text("1d20+{@os.name}", resolve)["ok"]), "bad ref in a dice text")


func test_cache() -> void:
	var a := SheetFormula.compile_cached("@pb + 41")
	var b := SheetFormula.compile_cached("@pb + 41")
	check(is_same(a, b) and is_same(a["ast"], b["ast"]), "LRU returns the same compiled AST")
	for i in SheetFormula.CACHE_SIZE:
		SheetFormula.compile_cached("%d + 1" % i)
	var c := SheetFormula.compile_cached("@pb + 41")
	check(not is_same(a, c), "evicted after %d other sources" % SheetFormula.CACHE_SIZE)
	var d := SheetFormula.compile_cached("@pb + 41")
	check(is_same(c, d), "cached again")
	var e := SheetFormula.eval_ast(c["ast"], resolve)
	eq(e["value"], 43.0, "eval_ast of a cached AST")
