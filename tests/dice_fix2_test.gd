extends Node
## Regression tests for the wave-7 round-2 review findings of dice/ (R2-1 … R2-5,
## docs/reports/wave7-dice-fix.md "Round 2").

var failures := 0

const IMP := "Melee Weapon Attack: +5 to hit, reach 5 ft., one target. Hit: 5 (1d4 + 3) piercing damage, and the target must make a DC 11 Constitution saving throw, taking 10 (3d6) poison damage on a failed save, or half as much damage on a successful one."
const WYVERN := "Melee Weapon Attack: +7 to hit, reach 10 ft., one creature. Hit: 11 (2d6 + 4) piercing damage. The target must make a DC 15 Constitution saving throw, taking 24 (7d6) poison damage on a failed save, or half as much damage on a successful one."
const SPIDER_52 := "Melee Attack Roll: +5, reach 5 ft. Hit: 7 (1d8 + 3) Piercing damage plus 9 (2d8) Poison damage."
const SAVE_52 := "Melee Attack Roll: +6, reach 5 ft. Hit: 8 (1d10 + 3) Piercing damage. Constitution Saving Throw: DC 13, the target. Failure: 14 (4d6) Poison damage."
const GERMAN := "Nahkampf-Angriffswurf: +4, Reichweite 1,5 m. Treffer: 5 (1W6 + 2) Stichschaden, und das Ziel muss einen SG 11 Konstitutionsrettungswurf ablegen, bei einem Misserfolg 7 (2W6) Giftschaden."
const ZOMBIE := "Undead Fortitude. If damage reduces the zombie to 0 Hit Points, it makes a Constitution saving throw (DC 5 plus the damage taken) unless the damage is Radiant or from a Critical Hit."


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	DiceTray.hub().clear()
	_save_damage_not_attack_damage()
	_stats_fast_and_exact()
	await _hint_fast_in_tray()
	_endless_explode_reroll()
	_save_links_without_verdict()
	_second_rules_and_targets()
	DiceTray.hub().clear()
	print("dice_fix2_test: %d failure(s)" % failures)


func _frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func _attack(text: String) -> Dictionary:
	for r: Dictionary in DiceText.find_rolls(text, "Sting", "Imp"):
		if r["payload"]["k"] == "attack":
			return r["payload"]
	return {}

# ---------------------------------------------------------------- R2-1: save damage is not hit damage

func _save_damage_not_attack_damage() -> void:
	var a := _attack(IMP)
	ok(a.get("d") == ["1d4+3[piercing]"], "Imp Sting: only the hit damage on the attack (%s)" % [a.get("d")])
	var poison := false
	for r: Dictionary in DiceText.find_rolls(IMP, "Sting", "Imp"):
		if r["payload"]["k"] == "damage" and r["payload"]["f"] == "3d6":
			poison = true
	ok(poison, "the save damage 3d6 is still its own (non-crit) damage link")
	ok(_attack(WYVERN).get("d") == ["2d6+4[piercing]"], "Wyvern Stinger: %s" % [_attack(WYVERN).get("d")])
	ok(_attack(SPIDER_52).get("d") == ["1d8+3[Piercing]", "2d8[Poison]"], "SRD 5.2 'plus … Poison damage' stays hit damage: %s" % [_attack(SPIDER_52).get("d")])
	ok(_attack(SAVE_52).get("d") == ["1d10+3[Piercing]"], "SRD 5.2 'Saving Throw: … Failure:' stops: %s" % [_attack(SAVE_52).get("d")])
	ok(_attack(GERMAN).get("d") == ["1d6+2[Stich]"], "German SG … Rettungswurf stops: %s" % [_attack(GERMAN).get("d")])
	# two attacks in one text: each keeps its own damage
	var two := DiceText.find_rolls("Claw: +4 to hit. Hit: 6 (1d8 + 2) slashing damage. Bite: +6 to hit. Hit: 9 (2d6 + 2) piercing damage.")
	var ds: Array = []
	for r: Dictionary in two:
		if r["payload"]["k"] == "attack":
			ds.append(r["payload"]["d"])
	ok(ds == [["1d8+2[slashing]"], ["2d6+2[piercing]"]], "two attacks keep their own damage: %s" % [ds])
	# end to end: a natural 20 doubles only the hit damage, and the card offers no '+ 3d6 poison' button
	var cs := 1
	while not bool(DiceEngine.roll("1d20+5", {"seed": cs})["crit"]):
		cs += 1
	var atk := DiceTray.roll_payload(a, {"seed": cs, "open": false})
	ok(bool(atk["crit"]) and atk["damage"] == ["1d4+3[piercing]"], "crit attack carries only the hit damage: %s" % [atk.get("damage")])
	var dmg := DiceTray.roll_damage(atk, "1d4+3[piercing]", {"seed": 2})
	ok(int(dmg["terms"][0]["count"]) == 2 and int(dmg["terms"][0]["sides"]) == 4, "crit doubles the hit dice: %s" % dmg["notation"])

# ---------------------------------------------------------------- R2-2: one budget, closed forms

func _join(part: String, n: int) -> String:
	var a := PackedStringArray()
	for i in n:
		a.append(part)
	return "+".join(a)


func _stats_fast_and_exact() -> void:
	for f: String in ["1d100000", "3d100000kh3", "1d100000r<5000", _join("3d100000kh3", 20), _join("1d100000r<5000", 50),
			_join("1d100000", 200), _join("25d1000kh12", 40), _join("4d100000kh3", 30), _join("300d100kh299", 3)]:
		var t0 := Time.get_ticks_usec()
		var st := DiceEngine.stats(f)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		ok(st["ok"] and ms < 60.0, "stats('%s…', %d chars) in %.1f ms" % [f.substr(0, 24), f.length(), ms])
	var big := DiceEngine.stats(_join("1d100000", 200))
	ok(big["avg_known"] and absf(float(big["avg"]) - 200 * 50000.5) < 0.01 and int(big["max"]) == 20000000, "200×1d100000 exact: %s" % [big])
	var rr := DiceEngine.stats("1d100000r<5000")
	ok(int(rr["min"]) == 5000 and absf(float(rr["avg"]) - 52500.0) < 0.001, "1d100000r<5000 closed form: %s" % [rr])
	var keep_all := DiceEngine.stats("3d100000kh3")
	ok(keep_all["avg_known"] and absf(float(keep_all["avg"]) - 150001.5) < 0.001, "keep-all group = plain group: %s" % [keep_all])
	ok(not DiceEngine.stats(_join("25d1000kh12", 40))["avg_known"], "budget is shared by the whole formula: average omitted")
	ok(DiceEngine.stats("25d1000kh12")["avg_known"], "…but one such group alone is exact")
	# the closed form matches the per-face table on many rule combinations
	for f: String in ["1d6", "2d6r1", "2d6ro1", "1d20r<3", "1d20ro<3", "1d8r>6", "1d10r=5", "4d6min2", "2d8max6", "1d12min3max9",
			"1d6min5max3", "1d6!", "1d6!>=5", "1d10!>8r1", "1d6!ro<6", "4dF", "4dFr<0", "4dFro0", "1d6r1min3", "1d100max1",
			"1d6min9", "2d6!r<3max5", "1d4r4", "1d6r>=4", "1d6r<=2!"]:
		var t: Dictionary = DiceEngine.parse(f)["terms"][0]
		var a := DiceEngine.face_summary(t)
		var b := DiceEngine.face_dist(t)
		var pd: PackedFloat64Array = b["p"]
		var same := int(a["lo"]) == int(b["lo"]) and int(a["hi"]) == int(b["lo"]) + pd.size() - 1 \
			and absf(float(a["e"]) - float(b["e"])) < 1e-9 and absf(float(a["q"]) - float(b["q"])) < 1e-9
		ok(same, "face_summary == face_dist for %s: %s vs lo %d hi %d e %f q %f" % [f, a, b["lo"], int(b["lo"]) + pd.size() - 1, b["e"], b["q"]])
	# Monte Carlo of closed-form plain groups with rerolls + clamps + explosions
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for f: String in ["2d10r<4min5+1d6!r1", "3d8ro>6max7-1d4"]:
		var st := DiceEngine.stats(f)
		var tot := 0.0
		for i in 6000:
			tot += int(DiceEngine.roll(f, {"rng": rng})["total"])
		ok(absf(tot / 6000.0 - float(st["avg"])) < 0.2, "MC mean %.3f vs exact %.3f for %s" % [tot / 6000.0, st["avg"], f])


func _hint_fast_in_tray() -> void:
	var tray := DiceTray.new()
	add_child(tray)
	await _frames()
	var f: LineEdit = tray.get("_formula")
	var hint: Label = tray.get("_hint")
	var worst := 0.0
	var long := _join("1d100000r<5000", 50)
	# type the formula key by key (every prefix fires text_changed → hint)
	var steps: Array = range(1, long.length(), 7)
	steps.append(long.length())
	for i: int in steps:
		f.text = long.substr(0, i)
		var t0 := Time.get_ticks_usec()
		f.text_changed.emit(f.text)
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
	ok(worst < 60.0, "hint per keystroke stays fast (worst %.1f ms)" % worst)
	ok(hint.text.contains("2625000"), "hint shows the exact average: %s" % hint.text)
	tray.queue_free()
	await _frames()

# ---------------------------------------------------------------- R2-3: endless explode + reroll rejected

func _endless_explode_reroll() -> void:
	for f: String in ["1d6r<6!", "1d2!r1", "1d6!>=2r1", "1d20!r<20", "3d4!>=3r<3", "1d6!>3r<=3", "1d10!r<10"]:
		var e := DiceEngine.validate(f)
		ok(e == I18n.t("Exploding on every result would never end."), "'%s' rejected as endless (%s)" % [f, e])
		var r := DiceEngine.roll(f, {"seed": 1})
		ok(not r["ok"], "'%s' is not rolled" % f)
	for f: String in ["1d6!r1", "1d6ro<6!", "3d6!>=5r1", "1d20!r<19", "1d6!>=5r6", "1d6!r>3"]:
		var r := DiceEngine.roll(f, {"seed": 1})
		ok(r["ok"] and not bool(r.get("capped", false)), "'%s' still rolls and ends (%s)" % [f, r["error"]])

# ---------------------------------------------------------------- R2-4: save links without a verdict

func _save_links_without_verdict() -> void:
	var sv := DiceTray.roll_payload({"k": "save", "dc": 13, "ab": "dex", "l": "Fire Breath", "w": "Dragon"}, {"seed": 3, "open": false, "visibility": "gm"})
	ok(sv["ok"] and int(sv["target"]) == -1 and int(sv.get("versus", -1)) == 13, "save: target -1, versus 13 (%s / %s)" % [sv["target"], sv.get("versus")])
	ok(not str(sv["breakdown"]).contains(I18n.t("(DC %d: failure)") % 13) and not str(sv["breakdown"]).contains(I18n.t("(DC %d: success)") % 13), "no verdict in the breakdown: %s" % sv["breakdown"])
	ok(str(sv["breakdown"]).contains(I18n.t("(vs DC %d)") % 13), "breakdown says vs DC 13: %s" % sv["breakdown"])
	var again := DiceTray.reroll(sv)
	ok(int(again.get("versus", -1)) == 13 and int(again["target"]) == -1, "Roll again keeps 'vs DC' without verdict")
	# typed DCs (the typed formula contains the bonus) keep their verdict
	var typed := DiceTray.roll("1d20+4 vs 15", {"seed": 3, "open": false})
	ok(int(typed["target"]) == 15 and not typed.has("versus"), "typed 'vs 15' keeps its verdict")
	# the card shows "vs DC" and no success/failure
	var tray := DiceTray.new()
	add_child(tray)
	var out: Array = tray.call("_outcome", sv)
	ok(not out.is_empty() and str(out[0]).contains("13") and not str(out[0]).contains(I18n.t("DC %d: failure") % 13), "card outcome: %s" % [out])
	tray.free()
	# the session log line has no verdict either
	if ResourceLoader.exists("res://journal/session_log.gd"):
		var s: Variant = load("res://journal/session_log.gd")
		var line := str((s as GDScript).call("dice_text", sv))
		ok(not line.to_lower().contains("failure") and not line.to_lower().contains("success"), "log line without verdict: %s" % line)
	# "DC 5 plus the damage taken" is not a fixed DC
	var z := DiceText.find_rolls(ZOMBIE, "Undead Fortitude", "Zombie")
	var saves := z.filter(func(r: Dictionary) -> bool: return r["payload"]["k"] == "save")
	ok(saves.is_empty(), "'DC 5 plus the damage taken' is not linked: %s" % [z])
	ok(DiceText.find_rolls("(DC 5 + the damage taken)").is_empty(), "'DC 5 + …' is not linked")
	var plain := DiceText.find_rolls("a DC 15 Wisdom saving throw")
	ok(plain.size() == 1 and int(plain[0]["payload"]["dc"]) == 15, "'DC 15' still linked whole (no 'DC 1' backtracking)")
	ok(DiceText.find_rolls("DC 15 plus").is_empty(), "'DC 15 plus' does not fall back to 'DC 1'")

# ---------------------------------------------------------------- R2-5: second rules / targets / dice after a comma

func _second_rules_and_targets() -> void:
	for f: String in ["4d6r1r2", "4d6ro1r2", "4d6min2min3", "2d8max6max5", "1d20 vs 15 dc 12", "1d20 dc 12 vs 15", "1d20+3 sg 10 vs 11",
			"1,5d6", "2d6,1d4", "2d6 fire, 1d4 cold", "1d8, -1d4", "2d6,d8"]:
		var p := DiceEngine.parse(f)
		ok(not p["ok"] and not str(p["error"]).is_empty(), "'%s' is an error (got notation '%s', label '%s')" % [f, p["notation"], p["label"]])
	ok(DiceEngine.validate("1,5d6").contains("5d6"), "decimal comma message names the dice: %s" % DiceEngine.validate("1,5d6"))
	ok(DiceEngine.validate("1d20 vs 15 dc 12") == I18n.t("Only one target (vs / DC) per formula."), "second target message")
	# still fine
	for f: String in ["4d6min2max5", "2d6r1", "1d20+5, Stealth", "1d6, 2 targets", "1d20+4 vs 15", "Scimitar: 1d6+2 slashing", "4d6kh3r1min2"]:
		ok(DiceEngine.parse(f)["ok"], "'%s' still parses (%s)" % [f, DiceEngine.validate(f)])
	ok(DiceEngine.parse("1d20+5, Stealth")["label"] == "Stealth", "comma label kept")
