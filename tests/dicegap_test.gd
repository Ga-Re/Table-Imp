extends Node
## dicegap (wave 8): regression tests for the closed dice gaps — real saving throws (SaveBonus, SaveTargets,
## DiceEngine.roll_saves, DiceTray.roll_saves + picker, session-log text, TV group card), notation (* / ( ), !!,
## cs / cf, limits, seeded statistics), the TV overlay under an opaque layer, escape-DC cut-off, stats speed.

var failures := 0
var checks := 0


func ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	DiceTray.hub().clear()
	App.set_setting("dice_visibility", "gm")
	_arithmetic()
	_arithmetic_stats()
	_limits_and_errors()
	_compound()
	_crit_ranges()
	_explode_keep_exact()
	_stats_speed()
	_save_bonus()
	_engine_saves()
	_save_text_payloads()
	await _tray_saves()
	await _picker()
	await _tv_covered()
	DiceTray.hub().clear()
	App.set_setting("dice_visibility", "gm")
	print("dicegap_test: %d checks, %d failure(s)" % [checks, failures])

# ================================================================ notation: * / ( )

func _total(f: String, seed_v: int = 1) -> int:
	return int(DiceEngine.roll(f, {"seed": seed_v})["total"])


func _arithmetic() -> void:
	ok(_total("2+3*4") == 14 and _total("(2+3)*4") == 20, "precedence: 2+3*4 = 14, (2+3)*4 = 20")
	ok(_total("7/2") == 3 and _total("-7/2") == -4 and _total("7/-2") == -4 and _total("-7/-2") == 3, "division rounds down (5e)")
	ok(_total("20/3/2") == 3 and _total("2*3/4") == 1 and _total("2*(3/4)") == 0, "left-to-right, every division step rounds down")
	ok(_total("10-2-3") == 5 and _total("10-(2-3)") == 11 and _total("-(2+3)") == -5, "minus is left-associative, unary minus on a group")
	ok(_total("2 × 3 ÷ 2") == 3, "× and ÷ work like * and /")
	for s in 20:
		var r := DiceEngine.roll("(2d6+3)*2", {"seed": s})
		var dice := int(r["terms"][0]["subtotal"])
		if int(r["total"]) != (dice + 3) * 2:
			ok(false, "(2d6+3)*2 = 2·(dice+3): %s" % r["breakdown"])
			break
	var h := DiceEngine.roll("8d6/2", {"seed": 4})
	ok(int(h["total"]) == floori(int(h["terms"][0]["subtotal"]) / 2.0), "8d6/2 halves the dice, rounded down: %s" % h["breakdown"])
	var lab := DiceEngine.roll("(1d8+3)[fire]*2", {"seed": 2})
	ok(lab["ok"] and str(lab["breakdown"]).contains("fire") and str(lab["notation"]).contains("[fire]"), "group label survives: %s" % lab["notation"])
	ok(DiceEngine.parse(str(DiceEngine.parse("((1d4+1)*(2))+3")["notation"]))["ok"], "notation of a nested formula parses again")
	var flat := DiceEngine.parse("(1d6)+(2)")
	ok(flat["ok"] and not flat.has("expr") and (flat["terms"] as Array).size() == 2, "+/− only with parentheses keeps the flat term list")
	var neg := DiceEngine.parse("1d20-(1d4+1)")
	ok(neg["ok"] and int(neg["terms"][1]["sign"]) == -1 and int(neg["terms"][2]["sign"]) == -1, "1d20−(1d4+1): both inner terms subtracted")
	var crit := DiceEngine.roll("(1d8+3)*2", {"seed": 3, "crit": true})
	ok(int(crit["terms"][0]["count"]) == 2 and int(crit["total"]) == (int(crit["terms"][0]["subtotal"]) + 3) * 2, "crit doubles the dice inside a product, not the constants")
	ok(DiceEngine.validate("2d6 * 1d4 fire").is_empty() and str(DiceEngine.parse("2d6 * 1d4 fire")["label"]) == "fire", "trailing label after a product")


## Seeded Monte-Carlo means agree with the exact stats() of non-linear formulas.
func _arithmetic_stats() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8128
	for f: String in ["(2d6+3)*2", "8d6/2", "1d20/1d4", "(1d6+1)*(1d4-5)", "4d6kh3/2", "10/(1d4)"]:
		var st := DiceEngine.stats(f)
		var p := DiceEngine.parse(f)
		var n := 40000
		var sum := 0.0
		var lo := 1 << 40
		var hi := -(1 << 40)
		for i in n:
			var t := int(DiceEngine.roll_parsed(p, {"rng": rng})["total"])
			sum += t
			lo = mini(lo, t)
			hi = maxi(hi, t)
		var mc := sum / n
		ok(st["ok"] and st["avg_known"] and absf(mc - float(st["avg"])) < 0.05 * maxf(1.0, absf(float(st["avg"]))),
			"%s: exact average %.3f vs seeded mean %.3f" % [f, st["avg"], mc])
		ok(lo >= int(st["min"]) and hi <= int(st["max"]), "%s: rolls %d..%d inside the exact range %d..%d" % [f, lo, hi, st["min"], st["max"]])
	var s2 := DiceEngine.stats("(2d6+3)*2")
	ok(int(s2["min"]) == 10 and int(s2["max"]) == 30 and absf(float(s2["avg"]) - 20.0) < 1e-9, "(2d6+3)*2: 10–30, average 20")
	ok(int(DiceEngine.stats("8d6/2")["min"]) == 4 and int(DiceEngine.stats("8d6/2")["max"]) == 24, "8d6/2: 4–24")


func _limits_and_errors() -> void:
	var cases := {
		"1d6/0": "0", "1d6/(1d4-1)": "0", "1d6/(1d4-4)": "0", "(1d6": "", "1d6)": "", "()": "", "2d6 3": "+", "2d6*": "",
		"1000d100000*1000000*1000000": "", "1d6/(1d6!-1)": "0",
	}
	for f: String in cases:
		var e := DiceEngine.validate(f)
		ok(not e.is_empty() and (str(cases[f]).is_empty() or e.contains(str(cases[f]))), "'%s' → readable error: %s" % [f, e])
	var deep := "1d6"
	for i in DiceEngine.MAX_DEPTH + 2:      # the outermost pair is stripped as "outer parentheses"
		deep = "(" + deep + "+1)"
	ok(not DiceEngine.validate(deep).is_empty(), "nesting deeper than %d is refused" % DiceEngine.MAX_DEPTH)
	var shallow := "1d6"
	for i in 6:
		shallow = "(" + shallow + "+1)*1"
	ok(DiceEngine.validate(shallow).is_empty(), "moderate nesting is fine: %s" % DiceEngine.validate(shallow))
	var long_f := ""
	for i in 1100:
		long_f += "1+"
	ok(DiceEngine.validate(long_f + "1").contains("%d" % DiceEngine.MAX_LEN), "over-long formula refused with the limit in the message")
	var many := ""
	for i in DiceEngine.MAX_TERMS + 1:
		many += "1d2*"
	ok(not DiceEngine.validate(many + "1").is_empty(), "too many terms / too large refused")
	ok(DiceEngine.validate("1d6/(1d4+1)").is_empty(), "a divisor that is never 0 is fine")
	ok(DiceEngine.floor_div(-1, 2) == -1 and DiceEngine.floor_div(1, -2) == -1 and DiceEngine.floor_div(4, 2) == 2, "floor_div")
	var t0 := Time.get_ticks_usec()
	for f: String in [deep, long_f, many, "((((((((1d100000kh1*1d100000)/1d100000)+1d100000)*2)/3)+1)*2)"]:
		DiceEngine.stats(f)
		DiceEngine.validate(f)
	ok((Time.get_ticks_usec() - t0) / 1000.0 < 150.0, "hostile formulas stay cheap (%.1f ms)" % ((Time.get_ticks_usec() - t0) / 1000.0))

# ================================================================ "!!" compounding

func _compound() -> void:
	var p := DiceEngine.parse("3d6!!")
	ok(p["ok"] and bool(p["terms"][0]["compound"]) and str(p["notation"]) == "3d6!!", "3d6!! parses as compounding: %s" % p["notation"])
	ok(DiceEngine.parse("1d10!!>8")["notation"] == "1d10!!>8", "compound with a compare point")
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var big := false
	var n := 30000
	var sum := 0.0
	var dice_ok := true
	for i in n:
		var r := DiceEngine.roll_parsed(p, {"rng": rng})
		sum += int(r["total"])
		var ds: Array = r["terms"][0]["dice"]
		if ds.size() != 3:
			dice_ok = false
		for d: Dictionary in ds:
			if int(d["value"]) > 6:
				big = true
				var chain: Array = d["chain"]
				var s := 0
				for v: int in chain:
					s += v
				dice_ok = dice_ok and s == int(d["value"]) and int(chain[0]) == 6 and bool(d["exploded"])
	ok(dice_ok, "compounding keeps exactly 3 dice, each the sum of its chain")
	ok(big, "a compounded die exceeds 6")
	var st := DiceEngine.stats("3d6!!")
	ok(st["open_max"] and absf(float(st["avg"]) - 12.6) < 1e-6 and absf(sum / n - 12.6) < 0.15, "3d6!! average 12.6 (seeded mean %.3f)" % (sum / n))
	var bd: String = DiceEngine.roll("3d6!!", {"seed": 5})["breakdown"]
	ok(str(bd).begins_with("3d6!! ["), "breakdown: %s" % bd)
	ok(not DiceEngine.validate("1d6!!>=1").is_empty() and not DiceEngine.validate("1d6!!!").is_empty(), "endless / tripled compounding refused")
	# keep on compounding dice: exact (chain distribution) vs seeded mean
	var sk := DiceEngine.stats("4d6!!kh3")
	var pk := DiceEngine.parse("4d6!!kh3")
	var s2 := 0.0
	for i in n:
		s2 += int(DiceEngine.roll_parsed(pk, {"rng": rng})["total"])
	ok(sk["avg_known"] and absf(s2 / n - float(sk["avg"])) < 0.15, "4d6!!kh3 exact %.3f vs seeded %.3f" % [sk["avg"], s2 / n])

# ================================================================ cs / cf

func _crit_ranges() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var p := DiceEngine.parse("1d20cs>=19+7")
	ok(p["ok"] and str(p["notation"]).contains("cs>=19"), "1d20cs>=19+7 parses: %s" % p["notation"])
	ok(DiceEngine.validate("1d20+7cs>=19").contains("1d20cs>=19+7"), "cs glued to a number: readable error naming both spellings")
	ok(DiceEngine.parse("1d20+7 cs>=19")["ok"], "1d20+7 cs>=19 (loose) parses")
	var loose := DiceEngine.parse("d20+7 cs19 cf2")
	ok(loose["ok"] and str(loose["terms"][0]["crit_cmp"]["op"]) == ">=" and int(loose["terms"][0]["fumble_cmp"]["v"]) == 2, "loose cs19 / cf2 belong to the d20 (bare number = range)")
	var crits := 0
	var fumbles := 0
	var n := 20000
	var flags_ok := true
	for i in n:
		var r := DiceEngine.roll_parsed(loose, {"rng": rng})
		var raw := int(r["crit_raw"])
		if bool(r["crit"]) != (raw >= 19) or bool(r["fumble"]) != (raw <= 2):
			flags_ok = false
		crits += int(bool(r["crit"]))
		fumbles += int(bool(r["fumble"]))
	ok(flags_ok, "crit / fumble flags follow the ranges exactly")
	ok(absf(float(crits) / n - 0.10) < 0.01 and absf(float(fumbles) / n - 0.10) < 0.01, "seeded rates: crit %.3f, fumble %.3f (expect 0.10)" % [float(crits) / n, float(fumbles) / n])
	# exact (= 19 only) and other dice
	var eq := DiceEngine.parse("1d20cs=19")
	ok(eq["ok"] and DiceEngine.is_crit_face(eq["terms"][0], 19) and not DiceEngine.is_crit_face(eq["terms"][0], 20), "cs=19 means exactly 19")
	var d12 := DiceEngine.roll("1d12cs>=11", {"seed": 1})
	ok(d12["ok"], "per-group crit range on a d12")
	var hit12 := false
	for s in 60:
		var r := DiceEngine.roll("1d12cs>=11", {"seed": s})
		if int(r["crit_raw"]) >= 11:
			hit12 = hit12 or bool(r["crit"])
			if not bool(r["crit"]):
				ok(false, "d12 face %d should crit" % r["crit_raw"])
	ok(hit12, "a d12 with cs>=11 crits on 11 / 12")
	# errors
	for f: String in ["2d6+3 cs>=6", "1d20cs>=21", "1d20cf<=0", "1d20cs>=10cf<=10", "1d20cs>=19cs>=18", "1d20cs"]:
		ok(not DiceEngine.validate(f).is_empty(), "'%s' refused: %s" % [f, DiceEngine.validate(f)])
	# the crit range drives crit damage: an attack crit on 19 doubles the damage dice
	DiceTray.hub().clear()
	var atk: Dictionary = {}
	for s in 400:
		var r := DiceTray.roll("1d20cs>=19+5", {"seed": s, "open": false, "kind": "attack", "damage": ["1d8+3"]})
		if int(r["crit_raw"]) == 19:
			atk = r
			break
	ok(not atk.is_empty() and bool(atk["crit"]), "a natural 19 is a crit with cs>=19")
	if not atk.is_empty():
		var dmg := DiceTray.roll_damage(atk, "1d8+3", {"seed": 1, "open": false})
		ok(int(dmg["terms"][0]["count"]) == 2 and bool(dmg["critical_damage"]), "…and its damage dice are doubled")
	# advantage keeps the crit range
	var adv := DiceEngine.parse("d20+4 adv cs>=18")
	ok(adv["ok"] and int(adv["terms"][0]["count"]) == 2 and adv["terms"][0].has("crit_cmp"), "advantage + crit range")
	DiceTray.hub().clear()


## The wave-7 gap "explode + keep/drop: no average" is closed: the hint is exact (seeded check).
func _explode_keep_exact() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for f: String in ["4d6!kh3", "4d6!dh1", "5d4!dh2", "4d6!dl1", "3d6!kl1"]:
		var st := DiceEngine.stats(f)
		var p := DiceEngine.parse(f)
		var n := 60000
		var sum := 0.0
		for i in n:
			sum += int(DiceEngine.roll_parsed(p, {"rng": rng})["total"])
		ok(st["avg_known"] and absf(sum / n - float(st["avg"])) < 0.03 * float(st["avg"]), "%s exact %.4f vs seeded %.4f" % [f, st["avg"], sum / n])


func _stats_speed() -> void:
	var parts := PackedStringArray()
	for i in 30:
		parts.append("4d100000kh3")
	for f: String in ["+".join(parts), "1d100000!!kh1+1d100000!kh1", "1000d100000!kh500", "8d100000/2", "(1d100000*1d100000)/1d100000"]:
		var t0 := Time.get_ticks_usec()
		var st := DiceEngine.stats(f)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		ok(st["ok"] and ms < 60.0, "stats('%s…') in %.1f ms" % [f.substr(0, 24), ms])
	var huge := DiceTray.stats_text(DiceEngine.stats("1000d100000kh500"))
	ok(huge.contains("not computed") and huge.contains("Range"), "hint says the average was not computed: %s" % huge)

# ================================================================ saving throws

func _save_bonus() -> void:
	var gob := Model.creature("Goblin")
	gob["abilities"] = {"str": 8, "dex": 14, "con": 10, "int": 10, "wis": 8, "cha": 8}
	gob["cr"] = "1/4"
	gob["saves"] = "Dex +4, Wis +1"
	ok(SaveBonus.for_entity(gob, "dex") == 4 and SaveBonus.detail(gob, "dex")["source"] == "listed", "listed Dex save of a custom enemy")
	ok(SaveBonus.for_entity(gob, "con") == 0 and SaveBonus.for_entity(gob, "str") == -1, "unlisted saves = ability modifier")
	ok(SaveBonus.for_entity(gob, "Dexterity") == 4, "ability by full name")
	ok(SaveBonus.proficiency_bonus(gob) == 2, "CR 1/4 → PB +2")
	var de := Model.creature("Ork")   # i18n-ok
	de["abilities"] = {"str": 16, "dex": 12, "con": 16, "int": 7, "wis": 11, "cha": 10}
	de["saves"] = "Stä +5, Kon +5, Weisheit +2"   # i18n-ok
	ok(SaveBonus.for_entity(de, "str") == 5 and SaveBonus.for_entity(de, "con") == 5 and SaveBonus.for_entity(de, "wis") == 2, "German save list")
	var cmp := {"abilities": {"str": 19, "dex": 10, "con": 17, "int": 12, "wis": 13, "cha": 15}, "saves": {"str": 7, "con": 6}, "cr": "8", "pb": 3}
	ok(SaveBonus.for_entity(cmp, "con") == 6 and SaveBonus.for_entity(cmp, "dex") == 0 and SaveBonus.for_entity(cmp, "cha") == 2, "compendium monster saves dictionary")
	for pair: Array in [["0", 2], ["4", 2], ["5", 3], ["8", 3], ["9", 4], ["17", 6], ["21", 7], ["30", 9]]:
		ok(SaveBonus.proficiency_bonus({"cr": pair[0]}) == int(pair[1]), "CR %s → PB +%d" % pair)
	var rogue := Model.character("Aria")
	rogue["class_name"] = "Rogue"
	rogue["level"] = 5
	rogue["abilities"] = {"str": 10, "dex": 18, "con": 12, "int": 14, "wis": 10, "cha": 8}
	ok(SaveBonus.for_entity(rogue, "dex") == 7 and SaveBonus.for_entity(rogue, "int") == 5, "Rogue 5: Dex +4+3, Int +2+3 (proficient)")
	ok(SaveBonus.for_entity(rogue, "str") == 0 and SaveBonus.for_entity(rogue, "cha") == -1, "Rogue: not proficient in Str / Cha")
	ok(SaveBonus.detail(rogue, "dex")["source"] == "proficient" and SaveBonus.detail(rogue, "con")["source"] == "ability", "detail source")
	var multi := rogue.duplicate(true)
	multi["class_name"] = "Kämpferin 3 / Magierin 2"   # i18n-ok
	multi["level"] = 5
	ok(SaveBonus.for_entity(multi, "con") == 1 + 3 and SaveBonus.for_entity(multi, "dex") == 4, "multiclass: the first class (German word) gives the saves")
	var explicit := rogue.duplicate(true)
	explicit["save_proficiencies"] = ["wis"]
	ok(SaveBonus.for_entity(explicit, "wis") == 3 and SaveBonus.for_entity(explicit, "dex") == 4, "an explicit proficiency list wins over the class")
	ok(SaveBonus.proficiency_bonus({"class_name": "Wizard", "level": 17}) == 6 and SaveBonus.proficiency_bonus({"class_name": "Wizard", "level": 1}) == 2, "PB by level")
	for c: String in CLASS_LIST:
		ok(SaveBonus.CLASS_SAVES.has(c) and (SaveBonus.CLASS_SAVES[c] as Array).size() == 2, "class table: %s" % c)
	ok(SaveBonus.for_entity({}, "dex") == 0 and SaveBonus.detail({}, "dex")["source"] == "unknown", "no data → 0, unknown")
	var cond := SaveBonus.condition_effect(["Paralyzed"], "dex")
	ok(bool(cond["auto_fail"]) and not bool(SaveBonus.condition_effect(["Paralyzed"], "wis")["auto_fail"]), "Paralyzed: auto-fail Str/Dex only")
	ok(SaveBonus.condition_effect(["Restrained"], "dex")["mode"] == "dis" and SaveBonus.condition_effect(["Restrained"], "con")["mode"] == "", "Restrained: disadvantage on Dex")
	ok(not SaveBonus.explain(SaveBonus.detail(rogue, "dex")).is_empty(), "explain text")


const CLASS_LIST := ["barbarian", "bard", "cleric", "druid", "fighter", "monk", "paladin", "ranger", "rogue", "sorcerer", "warlock", "wizard"]


func _engine_saves() -> void:
	ok(DiceEngine.half_damage(27) == 13 and DiceEngine.half_damage(1) == 0 and DiceEngine.half_damage(-3) == 0, "half damage rounds down")
	ok(DiceEngine.save_damage(27, false, true) == 27 and DiceEngine.save_damage(27, true, true) == 13 and DiceEngine.save_damage(27, true, false) == 0, "save_damage")
	var targets := [{"name": "Aria", "bonus": 7, "id": "a"}, {"name": "Borin", "bonus": -1, "id": "b"},
		{"name": "Cel", "bonus": 30, "id": "c", "auto_fail": true}, {"name": "Dun", "bonus": 2, "id": "d", "mode": "dis"}]
	var res := DiceEngine.roll_saves(15, "dex", targets, {"seed": 11, "damage": 27, "half": true})
	ok(res.size() == 4, "one result per target")
	var all_ok := true
	for e: Dictionary in res:
		var expect: bool = int(e["total"]) >= 15 and not bool(e["auto_fail"])
		all_ok = all_ok and bool(e["success"]) == expect and int(e["total"]) == int(e["roll"]) + int(e["bonus"])
		all_ok = all_ok and int(e["damage"]) == (13 if bool(e["success"]) else 27)
	ok(all_ok, "success = total ≥ DC; damage 27 / 13: %s" % [res.map(func(e: Dictionary) -> String: return "%s %d %s %d" % [e["name"], e["total"], e["success"], e["damage"]])])
	ok(not bool(res[2]["success"]) and int(res[2]["total"]) >= 15, "auto-fail ignores a high total")
	ok(res[3]["mode"] == "dis" and int(res[3]["result"]["terms"][0]["count"]) == 2, "per-target disadvantage")
	var again := DiceEngine.roll_saves(15, "dex", targets, {"seed": 11, "damage": 27, "half": true})
	ok(again.map(func(e: Dictionary) -> int: return int(e["total"])) == res.map(func(e: Dictionary) -> int: return int(e["total"])), "seeded: deterministic")
	var adv_dis := DiceEngine.roll_saves(10, "dex", [{"name": "X", "bonus": 0, "mode": "dis"}], {"seed": 1, "mode": "adv"})
	ok(adv_dis[0]["mode"] == "", "target disadvantage + roll advantage cancel")
	# seeded statistics: P(d20 + 5 >= 15) = 11/20
	var rng := RandomNumberGenerator.new()
	rng.seed = 31337
	var succ := 0
	var n := 20000
	for i in n:
		succ += int(bool(DiceEngine.roll_saves(15, "dex", [{"name": "X", "bonus": 5}], {"rng": rng})[0]["success"]))
	ok(absf(float(succ) / n - 0.55) < 0.012, "seeded success rate %.3f (expect 0.55)" % (float(succ) / n))


func _save_text_payloads() -> void:
	var t51 := "Fire Breath (Recharge 5–6). The dragon exhales fire in a 30-foot cone. Each creature in that area must make a DC 17 Dexterity saving throw, taking 56 (16d6) fire damage on a failed save, or half as much damage on a successful one."
	var r := DiceText.find_rolls(t51, "Fire Breath", "Young Red Dragon")
	var sv: Dictionary = {}
	for x: Dictionary in r:
		if x["payload"]["k"] == "save":
			sv = x["payload"]
	ok(int(sv.get("dc", 0)) == 17 and sv.get("ab") == "dex" and sv.get("d") == ["16d6[fire]"] and bool(sv.get("h", false)), "SRD 5.1 breath: save payload carries damage + half: %s" % [sv])
	var t52 := "Dexterity Saving Throw: DC 13, each creature in a 15-foot Cone. Failure: 22 (5d8) Fire damage. Success: Half damage."
	var r2 := DiceText.find_rolls(t52, "Fire Breath")
	var sv2: Dictionary = r2.filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "save")[0]["payload"]
	ok(sv2.get("d") == ["5d8[Fire]"] and bool(sv2.get("h", false)), "SRD 5.2 save: Failure damage + Success: Half: %s" % [sv2])
	var t_no := "The target must succeed on a DC 13 Wisdom saving throw or be frightened. On a failure it takes 7 (2d6) psychic damage."
	var sv3: Dictionary = DiceText.find_rolls(t_no).filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "save")[0]["payload"]
	ok(sv3.get("d") == ["2d6[psychic]"] and not bool(sv3.get("h", true)), "no half without the wording: %s" % [sv3])
	var de := "Jede Kreatur im Bereich muss einen SG-15-Rettungswurf auf Geschicklichkeit ablegen. SG 15 Geschicklichkeit: 35 (10W6) Feuerschaden, bei Erfolg halb so viel Schaden."   # i18n-ok
	var sv4: Array = DiceText.find_rolls(de).filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "save")
	ok(not sv4.is_empty() and sv4.back()["payload"].get("d") == ["10d6[Feuer]"] and bool(sv4.back()["payload"].get("h", false)), "German: damage + 'halb so viel': %s" % [sv4.map(func(x: Dictionary) -> Dictionary: return x["payload"])])   # i18n-ok
	# wave-7 gap: a grapple's escape DC no longer cuts the attack's later hit damage
	var grab := "Melee Weapon Attack: +6 to hit, reach 5 ft., one target. Hit: 10 (2d6 + 3) bludgeoning damage, and the target is grappled (escape DC 13). Until this grapple ends, the creature takes 5 (1d10) acid damage at the start of each of its turns, plus 3 (1d6) poison damage."
	var atk: Dictionary = DiceText.find_rolls(grab, "Pseudopod").filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "attack")[0]["payload"]
	ok(atk["d"] == ["2d6+3[bludgeoning]", "1d10[acid]", "1d6[poison]"], "escape DC is no save part: %s" % [atk["d"]])
	var imp := "Melee Weapon Attack: +5 to hit, reach 5 ft., one target. Hit: 5 (1d4 + 3) piercing damage, and the target must make a DC 11 Constitution saving throw, taking 10 (3d6) poison damage on a failed save, or half as much damage on a successful one."
	var ia: Array = DiceText.find_rolls(imp, "Sting", "Imp")
	var ia_atk: Dictionary = ia.filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "attack")[0]["payload"]
	var ia_sv: Dictionary = ia.filter(func(x: Dictionary) -> bool: return x["payload"]["k"] == "save")[0]["payload"]
	ok(ia_atk["d"] == ["1d4+3[piercing]"] and ia_sv.get("d") == ["3d6[poison]"] and bool(ia_sv.get("h", false)), "Imp: hit damage on the attack, poison on the save")


func _tray_saves() -> void:
	DiceTray.hub().clear()
	var got: Array = []
	var cb := func(r: Dictionary) -> void: got.append(r)
	DiceTray.hub().rolled.connect(cb)
	var targets := [{"name": "Aria", "bonus": 7, "id": "char:a"}, {"name": "Shadow", "bonus": 3, "id": "cmb:s", "hidden": true},
		{"name": "Borin", "bonus": 1, "id": "char:b", "auto_fail": true, "reason": "Paralyzed"}]
	var res := DiceTray.roll_saves(15, "dex", targets, {"seed": 5, "damage": "8d6", "half": true, "label": "Fireball", "who": "Mage", "visibility": "public", "open": false})
	DiceTray.hub().rolled.disconnect(cb)
	ok(res["ok"] and (res["saves"] as Array).size() == 3 and not (res["damage"] as Dictionary).is_empty(), "roll_saves: damage + 3 saves")
	ok(got.size() == 4 and got[0]["kind"] == "damage" and got[1]["kind"] == "save", "rolled signal: damage first, then one save per target (%d)" % got.size())
	var gid := str(res["group"])
	ok(DiceTray.hub().group_members(gid).size() == 4, "all four share the group id")
	var total := int(res["damage_total"])
	for e: Dictionary in res["saves"]:
		ok(int(e["damage"]) == (DiceEngine.half_damage(total) if bool(e["success"]) else total), "%s takes %d of %d" % [e["name"], e["damage"], total])
	ok(not bool(res["saves"][2]["success"]), "Paralyzed Borin fails automatically")
	ok(got[2]["visibility"] == "gm" and got[1]["visibility"] == "public", "a hidden combatant's save stays GM only")
	ok(str(got[1]["label"]).contains("15") and (str(got[1]["label"]).contains("success") or str(got[1]["label"]).contains("failure")), "label carries DC + verdict: %s" % got[1]["label"])
	ok(str(got[3]["label"]).contains("automatic failure"), "auto-fail label: %s" % got[3]["label"])
	# session-log line (journal formats DiceHub results itself)
	var line := str(SessionLog.dice_text(got[1]))
	ok(line.begins_with("Aria: ") and line.contains("DC 15") and line.contains("= %d" % int(got[1]["total"])), "session log line: %s" % line)
	ok(str(SessionLog.dice_text(got[1])).contains("damage"), "…with the damage taken")
	# no TV listener: nothing claims to be shown
	ok(not bool(got[1]["shown_on_tv"]), "no player display: not marked as shown")
	# roll again
	var n := DiceTray.hub().history.size()
	var again := DiceTray.reroll(got[1])
	ok(again["ok"] and DiceTray.hub().history.size() == n + 4 and str(again["group"]) != gid, "Roll again re-rolls the whole group")
	# int damage (already rolled) and no damage
	var r2 := DiceTray.roll_saves(12, "wis", [{"name": "X", "bonus": 2}], {"seed": 1, "damage": 20, "open": false})
	ok(int(r2["saves"][0]["damage"]) in [0, 20], "int damage without half: 0 or full")
	var r3 := DiceTray.roll_saves(12, "wis", [{"name": "X", "bonus": 2}], {"seed": 1, "open": false})
	ok(int(r3["saves"][0]["damage"]) == -1 and not str(DiceTray.hub().history.back()["label"]).contains("damage"), "no damage: no damage text")
	ok(not DiceTray.roll_saves(12, "wis", [], {})["ok"], "no targets: error")
	ok(not DiceTray.roll_saves(12, "wis", [{"name": "X"}], {"damage": "2d6 3"})["ok"], "bad damage formula: error, nothing recorded")
	# a save link with targets in roll_payload
	var pl := {"k": "save", "dc": 13, "ab": "con", "l": "Sting", "w": "Imp", "d": ["3d6[poison]"], "h": true}
	var rp := DiceTray.roll_payload(pl, {"targets": [{"name": "Aria", "bonus": 1}], "seed": 3, "open": false})
	ok(rp["ok"] and int(rp["damage_total"]) >= 3 and (rp["saves"] as Array).size() == 1, "roll_payload(save, {targets}) rolls real saves with the link's damage")
	# without targets: the old raw d20 (vs DC, no verdict)
	var raw := DiceTray.roll_payload(pl, {"seed": 3, "open": false})
	ok(int(raw.get("versus", -1)) == 13 and int(raw["target"]) == -1, "no targets: raw d20 vs DC as before")
	# handle_meta without a tray instance falls back to the raw roll
	var m := DiceTray.hub().history.size()
	ok(DiceTray.handle_meta(DiceText.meta_for(pl)) and DiceTray.hub().history.size() == m + 1, "handle_meta(save) without a tray: raw roll")


func _picker() -> void:
	# a campaign with a party
	var camp: Dictionary = Campaigns.create_campaign("Dicegap test")
	var a := Model.character("Aria")
	a["class_name"] = "Rogue"
	a["level"] = 5
	a["abilities"] = {"str": 10, "dex": 18, "con": 12, "int": 14, "wis": 10, "cha": 8}
	Campaigns.save_character(a)
	var b := Model.character("Borin")
	b["class_name"] = "Fighter"
	b["level"] = 5
	b["abilities"] = {"str": 16, "dex": 10, "con": 16, "int": 8, "wis": 12, "cha": 10}
	b["conditions"] = ["Restrained"]
	Campaigns.save_character(b)
	var gone := Model.character("Old Hero")
	gone["status"] = "retired"
	Campaigns.save_character(gone)
	camp["character_ids"] = [a["id"], b["id"], gone["id"]]
	Campaigns.save_campaign(camp)
	ok(SaveTargets.campaigns().any(func(x: Array) -> bool: return x[1] == camp["id"]), "campaign with characters is offered")
	App.set_setting("dice_save_campaign", camp["id"])
	ok(SaveTargets.default_campaign() == camp["id"], "default campaign = last choice")
	var party := SaveTargets.party(camp["id"], "dex")
	ok(party.size() == 2, "retired characters are left out (%d)" % party.size())
	var by := {}
	for t: Dictionary in party:
		by[t["name"]] = t
	ok(int(by["Aria"]["bonus"]) == 7 and int(by["Borin"]["bonus"]) == 0 and by["Borin"]["mode"] == "dis", "party bonuses + Restrained → dis")
	var cmb := PlayInitiative.combatant("Borin", "pc")
	cmb["character_id"] = b["id"]
	cmb["conditions"] = ["Stunned"]
	var ct := SaveTargets.for_combatant(cmb, "str")
	ok(int(ct["bonus"]) == 3 + 3 and bool(ct["auto_fail"]) and ct["reason"] == "Stunned", "combatant → its character, live conditions (Stunned)")
	var unknown := SaveTargets.for_combatant(PlayInitiative.combatant("Mystery"), "dex")
	ok(int(unknown["bonus"]) == 0 and unknown["detail"]["source"] == "unknown", "combatant without stats: 0, unknown")
	ok(not SaveTargets.has_combatants(), "no Play scene: no combatants section")
	# the tray + picker
	var tray := DiceTray.new()
	tray.size = Vector2(UI.s(1100), UI.s(680))
	add_child(tray)
	await _frames()
	var pl := {"k": "save", "dc": 15, "ab": "dex", "l": "Fireball", "w": "Mage", "d": ["8d6[fire]"], "h": true}
	ok(DiceTray.ask_save(pl, {}), "ask_save opens the picker in the tray")
	await _frames(3)
	ok(tray.is_open() and tray.is_picker_open(), "tray + picker open")
	var panel: Control = tray.get("_panel")
	ok(panel.get_combined_minimum_size().x <= UI.s(DiceTray.W) + 1.0, "the picker never widens the drawer (%.0f ≤ %.0f)" % [panel.get_combined_minimum_size().x, UI.s(DiceTray.W)])
	var pk: SavePicker = tray.picker()
	var sel := pk.selected_targets()
	ok(sel.size() == 2 and sel.any(func(t: Dictionary) -> bool: return t["name"] == "Aria" and int(t["bonus"]) == 7), "party preselected with bonuses: %s" % [sel])
	ok((pk.get("_damage") as LineEdit).text == "8d6[fire]" and (pk.get("_half") as CheckBox).button_pressed, "damage + half prefilled from the link")
	# change the ability → bonuses follow
	var opt: OptionButton = pk.get("_ability")
	UI.option_select(opt, "int")
	pk.call("_refresh_bonuses")
	ok(pk.selected_targets().any(func(t: Dictionary) -> bool: return t["name"] == "Aria" and int(t["bonus"]) == 5), "ability change recomputes (Aria Int +5)")
	UI.option_select(opt, "dex")
	pk.call("_refresh_bonuses")
	# manual target
	(pk.get("_man_name") as LineEdit).text = "Wolf"
	(pk.get("_man_bonus") as SpinBox).value = 2
	pk.call("_add_manual")
	ok(pk.selected_targets().size() == 3, "manual target added")
	# an edited bonus wins
	var n0 := DiceTray.hub().history.size()
	pk.call("_submit")
	await _frames(3)
	var mem := DiceTray.hub().history.slice(n0)
	ok(mem.size() == 4 and mem[0]["kind"] == "damage", "picker rolled damage + 3 saves (%d)" % mem.size())
	ok(not tray.is_picker_open(), "picker folds away after rolling")
	var cards: Dictionary = tray.get("_cards")
	ok(cards.has("g:" + str(mem[0]["group"])), "one group card in the history")
	# picker with mods: advantage for everybody, Borin's Restrained cancels it
	DiceTray.ask_save(pl, {"adv": true})
	await _frames()
	var modes := {}
	for t: Dictionary in tray.picker().selected_targets():
		modes[t["name"]] = t["mode"]
	ok(modes.get("Aria") == "adv" and modes.get("Borin") == "", "⇧ advantage for all; Restrained cancels it for Borin: %s" % [modes])
	tray.hide_picker()
	# handle_meta with a tray: opens the picker instead of rolling
	var n1 := DiceTray.hub().history.size()
	ok(DiceTray.handle_meta(DiceText.meta_for(pl)) and DiceTray.hub().history.size() == n1 and tray.is_picker_open(), "save link click opens the picker (no roll yet)")
	tray.picker().raw_d20.emit(pl, {})
	await _frames()
	ok(DiceTray.hub().history.size() == n1 + 1 and int(DiceTray.hub().history.back().get("versus", -1)) == 15, "“Only a d20” keeps the raw roll")
	tray.queue_free()
	await _frames()
	# German captions are longer: the drawer must still keep its width (picker + group card)
	I18n.setup("de")
	var tray_de := DiceTray.new()
	tray_de.size = Vector2(UI.s(1100), UI.s(680))
	add_child(tray_de)
	await _frames()
	DiceTray.ask_save(pl, {})
	DiceTray.roll_saves(15, "dex", [{"name": "Goblin Scout 2 with a very long name", "bonus": 2, "hidden": true, "auto_fail": true, "reason": "Paralyzed"}],
		{"seed": 2, "damage": "8d6", "half": true, "label": "Fire Breath", "open": false})
	await _frames(3)
	var pde: Control = tray_de.get("_panel")
	ok(pde.get_combined_minimum_size().x <= UI.s(DiceTray.W) + 1.0, "German: the drawer keeps its width (%.0f ≤ %.0f)" % [pde.get_combined_minimum_size().x, UI.s(DiceTray.W)])
	ok(str(DiceTray.hub().history.back()["label"]).begins_with("Rettungswurf auf"), "German log label: %s" % DiceTray.hub().history.back()["label"])
	tray_de.queue_free()
	await _frames()
	I18n.setup("en")
	App.set_setting("dice_save_campaign", "")


func _tv_covered() -> void:
	DiceTray.hub().clear()
	var ov := DiceTvOverlay.new()
	ov.size = Vector2(1920, 1080)
	add_child(ov)
	await _frames()
	ok(DiceTray.hub().tv_connected() and DiceTray.hub().tv_visible() and not ov.is_covered(), "overlay listening and visible")
	var pub := DiceTray.roll("1d20", {"seed": 1, "visibility": "public", "open": false})
	ok(bool(pub["shown_on_tv"]) and ov.is_showing(), "public roll shown")
	ov.set_blocked(true)
	ok(not ov.is_showing() and not DiceTray.hub().tv_visible(), "set_blocked(true) clears the roll; hub reports not visible")
	var pub2 := DiceTray.roll("1d20", {"seed": 2, "visibility": "public", "open": false})
	ok(not bool(pub2["shown_on_tv"]) and not ov.is_showing(), "covered: a public roll is not animated and not marked shown")
	ov.set_blocked(false)
	DiceTray.show_on_tv(pub2)
	ok(bool(pub2["shown_on_tv"]) and ov.is_showing(), "uncovered: it can be revealed later")
	# a public save group = ONE TV card without hidden targets
	ov.clear()
	var res := DiceTray.roll_saves(14, "con", [{"name": "Aria", "bonus": 3}, {"name": "Lurker", "bonus": 2, "hidden": true}, {"name": "Borin", "bonus": 5}],
		{"seed": 4, "visibility": "public", "open": false})
	var shown: Dictionary = ov.get("_res")
	ok(ov.is_showing() and shown.get("kind") == "saves" and (shown.get("saves", []) as Array).size() == 2, "group shown once, hidden target left out")
	var members := DiceTray.hub().group_members(str(res["group"]))
	ok(bool(members[0]["shown_on_tv"]) and not bool(members[1]["shown_on_tv"]) and members[1]["visibility"] == "gm", "members marked; hidden one stays GM only")
	# inside a real PlayWindow: Play's blackout / Ready / calibration cover it without any play/ change
	ov.queue_free()
	await _frames()
	var play := get_node_or_null("/root/Play")
	if play == null:
		ok(false, "Play autoload missing")
		return
	var win := PlayWindow.new()
	win.visible = false
	add_child(win)
	var old: Variant = play.get("window")
	play.set("window", win)
	await _frames(2)
	var host: DiceTvOverlay = DiceTvOverlay.host_in(win)
	ok(host == win.get("dice"), "host_in uses PlayWindow's own overlay (public var), never a second one")
	var tv: Dictionary = play.get("tv")
	var bo := bool(tv.get("blackout", false))
	tv["blackout"] = true
	ok(host.is_covered() and not DiceTray.hub().tv_visible(), "Play blackout covers the dice")
	var r := DiceTray.roll("1d20", {"seed": 3, "visibility": "public", "open": false})
	ok(not bool(r["shown_on_tv"]) and not host.is_showing(), "…a public roll under the blackout is not animated")
	tv["blackout"] = bo
	tv["ready"] = true
	ok(host.is_covered(), "Ready screen covers the dice")
	tv["ready"] = false
	ok(not host.is_covered() and DiceTray.hub().tv_visible(), "uncovered again")
	DiceTray.roll("1d20", {"seed": 4, "visibility": "public", "open": false})
	ok(host.is_showing(), "public roll animates again")
	tv["blackout"] = true
	play.emit_signal("tv_changed")
	ok(not host.is_showing(), "blackout switched on mid-roll: cleared at once (no redraw behind it)")
	tv["blackout"] = bo
	play.set("window", old)
	win.queue_free()
	await _frames(3)
