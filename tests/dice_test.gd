extends Node
## Dice engine, stat-block parsing, hub/tray static API, TV overlay (headless).

const CompRender := preload("res://compendium/compendium_render.gd")

var failures := 0


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	_parse_basics()
	_errors()
	_roll_seeded()
	_keep_drop()
	_explode_reroll_minmax()
	_adv_dis()
	_crit_doubling()
	_labels_and_target()
	_stats()
	_stat_text()
	_linkify()
	_hub_and_tray()
	_renderers()
	await _tray_ui()
	await _tv_overlay()
	print("dice_test: %d failure(s)" % failures)


func _parse_basics() -> void:
	var p := DiceEngine.parse("2d6+3")
	ok(p["ok"], "2d6+3 parses")
	ok((p["terms"] as Array).size() == 2, "two terms")
	ok(p["notation"] == "2d6 + 3", "notation 2d6 + 3, got %s" % p["notation"])
	p = DiceEngine.parse("d%")
	ok(p["ok"] and int(p["terms"][0]["sides"]) == 100 and int(p["terms"][0]["count"]) == 1, "d% = 1d100")
	p = DiceEngine.parse("4dF")
	ok(p["ok"] and int(p["terms"][0]["sides"]) == 0, "dF fudge")
	p = DiceEngine.parse("2W6 − 1")
	ok(p["ok"] and p["notation"] == "2d6 - 1", "German W and unicode minus, got %s" % p.get("notation"))
	p = DiceEngine.parse("(1d8 + 3)")
	ok(p["ok"] and p["notation"] == "1d8 + 3", "outer parentheses")
	p = DiceEngine.parse("1d8+2d6-1d4+5")
	ok(p["ok"] and (p["terms"] as Array).size() == 4 and int(p["terms"][2]["sign"]) == -1, "multiple terms with signs")
	p = DiceEngine.parse("-1d4")
	ok(p["ok"] and int(p["terms"][0]["sign"]) == -1, "leading minus")


func _errors() -> void:
	for f: String in ["", "2d", "2d6+", "2d6 3", "0d6", "2d0", "1d6!!x", "2d6r", "3d6kh4", "1d1!", "(1d6)+(", "d20 adv dis", "1001d6"]:   # dicegap (wave 8): "(1d6)+(2)" is valid now (parentheses)
		var e := DiceEngine.validate(f)
		ok(not e.is_empty(), "invalid formula '%s' gives an error" % f)
	ok(DiceEngine.validate("2d6 3").contains("+"), "readable message mentions the missing operator")
	var r := DiceEngine.roll("abc")
	ok(not r["ok"] and not str(r["error"]).is_empty(), "roll of garbage is not ok and has error")


func _roll_seeded() -> void:
	var a := DiceEngine.roll("3d6+2", {"seed": 42})
	var b := DiceEngine.roll("3d6+2", {"seed": 42})
	ok(a["ok"] and a["total"] == b["total"], "same seed → same total")
	var dice: Array = a["terms"][0]["dice"]
	ok(dice.size() == 3, "3 dice rolled")
	var sum := 0
	for d: Dictionary in dice:
		ok(int(d["value"]) >= 1 and int(d["value"]) <= 6, "d6 value in range")
		sum += int(d["value"])
	ok(int(a["total"]) == sum + 2, "total = dice + 2")
	ok(str(a["breakdown"]).ends_with("= %d" % int(a["total"])), "breakdown ends with total: %s" % a["breakdown"])
	# distribution sanity over many rolls with one rng
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var lo := 99
	var hi := 0
	for i in 600:
		var t := int(DiceEngine.roll("1d20", {"rng": rng})["total"])
		lo = mini(lo, t)
		hi = maxi(hi, t)
	ok(lo == 1 and hi == 20, "d20 covers 1..20 (got %d..%d)" % [lo, hi])
	var f := DiceEngine.roll("4dF", {"seed": 3})
	for d: Dictionary in f["terms"][0]["dice"]:
		ok(int(d["value"]) >= -1 and int(d["value"]) <= 1, "fudge die in −1..1")


func _keep_drop() -> void:
	for s in 20:
		var r := DiceEngine.roll("4d6kh3", {"seed": s})
		var dice: Array = r["terms"][0]["dice"]
		var vals: Array = []
		var kept := 0
		for d: Dictionary in dice:
			vals.append(int(d["value"]))
			if d["kept"]:
				kept += 1
		vals.sort()
		ok(kept == 3, "kh3 keeps 3")
		ok(int(r["total"]) == int(vals[1]) + int(vals[2]) + int(vals[3]), "kh3 keeps the highest three (seed %d)" % s)
		var r2 := DiceEngine.roll("4d6dl1", {"seed": s})
		ok(int(r2["total"]) == int(r["total"]), "dl1 equals kh3 for the same seed")
		var r3 := DiceEngine.roll("4d6d1", {"seed": s})
		ok(int(r3["total"]) == int(r["total"]), "d1 shorthand = dl1")
		var r4 := DiceEngine.roll("2d20kl1", {"seed": s})
		var d4: Array = r4["terms"][0]["dice"]
		ok(int(r4["total"]) == mini(int(d4[0]["value"]), int(d4[1]["value"])), "kl1 keeps the lower")
		var r5 := DiceEngine.roll("5d6dh2", {"seed": s})
		var v5: Array = []
		for d: Dictionary in r5["terms"][0]["dice"]:
			v5.append(int(d["value"]))
		v5.sort()
		ok(int(r5["total"]) == int(v5[0]) + int(v5[1]) + int(v5[2]), "dh2 drops the highest two")
	# ties: exactly one die kept
	var tie := DiceEngine.roll_parsed({"ok": true, "terms": [{"kind": "dice", "sign": 1, "count": 2, "sides": 1, "keep": "kh", "keep_n": 1,
		"explode": {}, "reroll": {}, "reroll_once": false, "min": 0, "max": 0, "label": ""}], "label": "", "mode": "", "target": -1})
	var kept_n := 0
	for d: Dictionary in tie["terms"][0]["dice"]:
		kept_n += 1 if d["kept"] else 0
	ok(kept_n == 1, "ties keep exactly one die")


func _explode_reroll_minmax() -> void:
	var saw_explosion := false
	for s in 60:
		var r := DiceEngine.roll("3d6!", {"seed": s})
		var dice: Array = r["terms"][0]["dice"]
		var booms := 0
		for d: Dictionary in dice:
			if d["exploded"]:
				booms += 1
				ok(int(d["raw"]) == 6, "only sixes explode")
		ok(dice.size() == 3 + booms, "each explosion adds a die")
		if booms > 0:
			saw_explosion = true
	ok(saw_explosion, "some explosion within 60 seeds")
	var r := DiceEngine.roll("2d6!>=5", {"seed": 1})
	ok(r["ok"] and str(r["notation"]).contains("!>=5"), "explode compare notation: %s" % r.get("notation"))
	for s in 40:
		var rr := DiceEngine.roll("4d6r1", {"seed": s})
		for d: Dictionary in rr["terms"][0]["dice"]:
			if d["kept"]:
				ok(int(d["value"]) != 1, "r1: no kept ones")
			else:
				ok(d["rerolled"] and int(d["value"]) == 1, "r1: discarded dice are the ones")
		var ro := DiceEngine.roll("4d6ro<3", {"seed": s})
		var discarded := 0
		for d: Dictionary in ro["terms"][0]["dice"]:
			discarded += 1 if d["rerolled"] else 0
		ok(discarded <= 4, "ro rerolls at most once per die")
		var mn := DiceEngine.roll("4d6min3", {"seed": s})
		for d: Dictionary in mn["terms"][0]["dice"]:
			ok(int(d["value"]) >= 3, "min3 raises dice")
		var mx := DiceEngine.roll("4d6max4", {"seed": s})
		for d: Dictionary in mx["terms"][0]["dice"]:
			ok(int(d["value"]) <= 4, "max4 caps dice")
	ok(not DiceEngine.validate("1d6r<7").is_empty(), "rerolling everything is rejected")
	ok(not DiceEngine.validate("1d6!>0").is_empty(), "exploding everything is rejected")


func _adv_dis() -> void:
	var p := DiceEngine.parse("d20+5 adv")
	ok(p["ok"] and p["mode"] == "adv" and p["notation"] == "2d20kh1 + 5", "d20 adv → 2d20kh1 (%s)" % p.get("notation"))
	p = DiceEngine.parse("dis")
	ok(p["ok"] and p["notation"] == "2d20kl1", "dis alone → 2d20kl1")
	p = DiceEngine.parse("+3 Vorteil")
	ok(p["ok"] and p["notation"] == "2d20kh1 + 3", "German Vorteil with implied d20: %s" % p.get("notation"))
	var r := DiceEngine.roll("1d20+2", {"mode": "dis", "seed": 9})
	var dice: Array = r["terms"][0]["dice"]
	ok(dice.size() == 2 and int(r["total"]) == mini(int(dice[0]["value"]), int(dice[1]["value"])) + 2, "mode dis option")
	ok(not DiceEngine.validate("3d20 adv").is_empty(), "adv needs a single d20")
	# crit / fumble flags with seeds
	var crit_seen := false
	var fumble_seen := false
	for s in 400:
		var a := DiceEngine.roll("1d20+4", {"seed": s})
		var raw := int(a["terms"][0]["dice"][0]["raw"])
		ok(bool(a["crit"]) == (raw == 20), "crit flag matches natural 20")
		ok(bool(a["fumble"]) == (raw == 1), "fumble flag matches natural 1")
		crit_seen = crit_seen or a["crit"]
		fumble_seen = fumble_seen or a["fumble"]
	ok(crit_seen and fumble_seen, "crits and fumbles occur")
	var many := DiceEngine.roll("3d20", {"seed": 1})
	ok(not many["crit"] and not many["fumble"], "no crit flag for sums of several d20")


func _crit_doubling() -> void:
	var r := DiceEngine.roll("1d8+3", {"crit": true, "seed": 5})
	ok(r["ok"] and int(r["terms"][0]["count"]) == 2 and (r["terms"][0]["dice"] as Array).size() == 2, "crit doubles the dice")
	ok(r["critical_damage"] and str(r["notation"]).begins_with("2d8"), "crit notation 2d8 + 3")
	var sum := 0
	for d: Dictionary in r["terms"][0]["dice"]:
		sum += int(d["value"])
	ok(int(r["total"]) == sum + 3, "crit: modifier not doubled")
	var r2 := DiceEngine.roll("2d6[slashing]+1d4[fire]+2", {"crit": true, "seed": 5})
	ok(int(r2["terms"][0]["count"]) == 4 and int(r2["terms"][1]["count"]) == 2, "crit doubles every dice group")


func _labels_and_target() -> void:
	var p := DiceEngine.parse("2d6+3 slashing")
	ok(p["ok"] and p["label"] == "slashing", "trailing label")
	p = DiceEngine.parse("Longsword: 1d8+3")
	ok(p["ok"] and p["label"] == "Longsword" and p["notation"] == "1d8 + 3", "leading label with colon")
	p = DiceEngine.parse("1d8[piercing]+2d6[poison]")
	ok(p["ok"] and p["terms"][0]["label"] == "piercing" and p["terms"][1]["label"] == "poison", "term labels")
	var r := DiceEngine.roll("1d20+4 vs 15", {"seed": 2})
	ok(r["ok"] and int(r["target"]) == 15 and bool(r["success"]) == (int(r["total"]) >= 15), "vs target")
	ok(str(r["breakdown"]).contains("DC 15"), "breakdown names the DC")
	r = DiceEngine.roll("1d20", {"label": "Stealth", "seed": 1})
	ok(r["label"] == "Stealth", "opts.label")


func _stats() -> void:
	var s := DiceEngine.stats("2d6+3")
	ok(s["ok"] and int(s["min"]) == 5 and int(s["max"]) == 15 and is_equal_approx(float(s["avg"]), 10.0), "stats 2d6+3")
	s = DiceEngine.stats("4d6kh3")
	ok(int(s["min"]) == 3 and int(s["max"]) == 18, "stats kh3")
	s = DiceEngine.stats("1d20-1d4")
	ok(int(s["min"]) == -3 and int(s["max"]) == 19, "stats with subtraction")


func _stat_text() -> void:
	var t := "Melee Attack Roll: +4, reach 5 ft. Hit: 5 (1d6 + 2) Slashing damage, plus 2 (1d4) Slashing damage if the attack roll had Advantage."
	var rolls := DiceText.find_rolls(t, "Scimitar", "Goblin")
	ok(rolls.size() == 3, "SRD 5.2 attack: 3 rolls (got %d)" % rolls.size())
	if rolls.size() == 3:
		var atk: Dictionary = rolls[0]["payload"]
		ok(atk["k"] == "attack" and int(atk["b"]) == 4 and atk["w"] == "Goblin" and atk["l"] == "Scimitar", "attack payload")
		ok((atk["d"] as Array) == ["1d6+2[Slashing]", "1d4[Slashing]"], "attack carries damage formulas: %s" % [atk["d"]])
		ok(t.substr(int(rolls[0]["start"]), int(rolls[0]["end"]) - int(rolls[0]["start"])) == "+4", "attack span is the bonus")
		var dmg: Dictionary = rolls[1]["payload"]
		ok(dmg["k"] == "damage" and dmg["f"] == "1d6+2" and dmg["t"] == "Slashing", "damage payload")
		ok(t.substr(int(rolls[1]["start"]), int(rolls[1]["end"]) - int(rolls[1]["start"])) == "5 (1d6 + 2)", "damage span")
	var t14 := "Melee Weapon Attack: +5 to hit, reach 5 ft., one target. Hit: 7 (1d8 + 3) piercing damage."
	rolls = DiceText.find_rolls(t14, "Bite")
	ok(rolls.size() == 2 and rolls[0]["payload"]["k"] == "attack" and int(rolls[0]["payload"]["b"]) == 5, "SRD 5.1 '+5 to hit'")
	ok(rolls.size() == 2 and rolls[1]["payload"]["t"] == "piercing", "lowercase damage type")
	var save := "Dexterity Saving Throw: DC 21, each creature in a 60-foot Cone. Failure: 59 (17d6) Fire damage. Success: Half damage."
	rolls = DiceText.find_rolls(save, "Fire Breath (Recharge 5–6)")
	ok(rolls.size() == 2 and rolls[0]["payload"]["k"] == "save" and int(rolls[0]["payload"]["dc"]) == 21 and rolls[0]["payload"]["ab"] == "dex", "SRD 5.2 save DC with ability")
	ok(rolls.size() == 2 and rolls[1]["payload"]["f"] == "17d6" and rolls[0]["payload"]["l"] == "Fire Breath", "save damage + clean action label")
	rolls = DiceText.find_rolls("The target must succeed on a DC 13 Constitution saving throw or take 10 (3d6) poison damage.")
	ok(rolls.size() == 2 and rolls[0]["payload"]["ab"] == "con", "SRD 5.1 save wording")
	rolls = DiceText.find_rolls("Fire Breath (Recharge 5–6).")
	ok(rolls.size() == 1 and rolls[0]["payload"]["k"] == "recharge" and int(rolls[0]["payload"]["min"]) == 5, "recharge 5–6")
	rolls = DiceText.find_rolls("Lightning (Recharge 6)")
	ok(rolls.size() == 1 and int(rolls[0]["payload"]["min"]) == 6, "recharge 6")
	rolls = DiceText.find_rolls("Nahkampf-Angriffswurf: +4, Reichweite 1,5 m. Treffer: 5 (1W6 + 2) Hiebschaden. SG 12 Geschicklichkeit. Aufladung 5–6")
	ok(rolls.size() == 4, "German wording: 4 rolls (got %d)" % rolls.size())
	if rolls.size() == 4:
		ok(rolls[1]["payload"]["f"] == "1d6+2" and rolls[1]["payload"]["t"] == "Hieb", "German W dice + Hiebschaden")
		ok(rolls[2]["payload"]["k"] == "save" and rolls[2]["payload"]["ab"] == "dex", "German SG + ability")
	rolls = DiceText.find_rolls("The target regains 2d8 + 4 Hit Points.")
	ok(rolls.size() == 1 and rolls[0]["payload"]["f"] == "2d8+4", "bare dice: %s" % [rolls])
	rolls = DiceText.find_rolls("+12 to hit with spell attacks (spell save DC 20)")
	ok(rolls.size() == 2 and (rolls[0]["payload"]["d"] as Array).is_empty(), "spell attack without damage")
	# every recognised formula is valid for the engine
	for r: Dictionary in DiceText.find_rolls(t + " " + t14 + " " + save):
		if r["payload"].has("f"):
			ok(DiceEngine.validate(str(r["payload"]["f"])).is_empty(), "formula valid: %s" % r["payload"]["f"])
		if r["payload"].has("d"):
			for f: String in r["payload"]["d"]:
				ok(DiceEngine.validate(f).is_empty(), "damage formula valid: %s" % f)


func _linkify() -> void:
	var bb := "[b][i]Scimitar.[/i][/b] [i]Melee Attack Roll:[/i] +4, reach 5 ft. [i]Hit:[/i] 5 (1d6 + 2) Slashing damage."
	var out := DiceText.linkify(bb, "Scimitar", "Goblin")
	ok(out.count("[url=dice:") == 2, "two links in BBCode (%s)" % out)
	ok(out.count("[url=") == out.count("[/url]"), "balanced url tags")
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.text = out
	add_child(rt)
	ok(rt.get_parsed_text().contains("+4, reach 5 ft.") and rt.get_parsed_text().contains("5 (1d6 + 2) Slashing"), "linkified text reads the same")
	rt.queue_free()
	# payload round trip
	var m0 := out.find("[url=") + 5
	var meta := out.substr(m0, out.find("]", m0) - m0)
	var p := DiceText.payload(meta)
	ok(p.get("k") == "attack" and int(p.get("b", 0)) == 4 and p.get("w") == "Goblin", "payload round trip: %s" % [p])
	ok(DiceText.payload("https://example.com").is_empty(), "other links are not dice")
	# a span crossing a tag is left alone; escaped brackets survive
	var tricky := "[lb]note[rb] DC [b]13[/b] and 2 (1d4) cold"
	var t2 := DiceText.linkify(tricky)
	ok(t2.count("[url=") == 1 and t2.contains("[lb]note[rb]"), "tag-crossing span skipped, escapes kept: %s" % t2)
	# fact line bonuses
	var line := "[color=#e0a84a][b]Saving throws[/b][/color]  Dex +4, Wis +2"
	var linked := DiceText.link_bonuses(line, "save", "Goblin")
	ok(linked.count("[url=dice:") == 2 and linked.begins_with("[color=#e0a84a][b]Saving throws[/b][/color]"), "bonus links: %s" % linked)
	var sk := DiceText.link_bonuses("[color=#e0a84a][b]Skills[/b][/color]  Sleight of Hand +5, Stealth +6", "check")
	ok(sk.contains("Sleight of Hand +5[/color][/url]"), "multi-word skill: %s" % sk)
	ok(DiceText.describe({"k": "save", "dc": 13, "ab": "dex"}).contains("13"), "describe save")


func _hub_and_tray() -> void:
	var hub := DiceTray.hub()
	hub.clear()
	var got: Array = []
	var tv: Array = []
	var on_roll := func(r: Dictionary) -> void: got.append(r)
	var on_tv := func(r: Dictionary) -> void: tv.append(r)
	hub.rolled.connect(on_roll)
	hub.tv_requested.connect(on_tv)
	var r := DiceTray.roll("2d6+1", {"seed": 1, "visibility": "gm", "label": "Test"})
	ok(r["ok"] and got.size() == 1 and tv.is_empty(), "GM-only roll: rolled emitted, not on TV")
	ok(str(r["id"]) != "" and r["visibility"] == "gm" and hub.history.size() == 1, "recorded in history")
	var pub := DiceTray.roll("1d20", {"seed": 2, "visibility": "public"})
	ok(tv.size() == 1 and tv[0]["id"] == pub["id"] and pub["shown_on_tv"], "public roll goes to the TV")
	DiceTray.show_on_tv(r)
	ok(tv.size() == 2 and r["shown_on_tv"], "GM roll revealed on demand")
	var bad := DiceTray.roll("2d", {})
	ok(not bad["ok"] and hub.history.size() == 2, "invalid formula not recorded")
	# stat-block payloads
	var atk := DiceTray.roll_payload({"k": "attack", "b": 5, "l": "Bite", "w": "Wolf", "d": ["2d4+3[piercing]"]}, {"adv": true, "seed": 3, "visibility": "gm"})
	ok(atk["ok"] and atk["kind"] == "attack" and atk["mode"] == "adv" and atk["notation"] == "2d20kh1 + 5" and atk["who"] == "Wolf", "attack with advantage: %s" % atk.get("notation"))
	ok(atk["damage"] == ["2d4+3[piercing]"], "attack keeps its damage formulas")
	var atk_crit := atk.duplicate(true)
	atk_crit["crit"] = true
	var dmg := DiceTray.roll_damage(atk_crit, "2d4+3[piercing]", {"seed": 4})
	ok(dmg["ok"] and dmg["critical_damage"] and int(dmg["terms"][0]["count"]) == 4, "damage after a critical hit doubles the dice")
	var plain := DiceTray.roll_damage(atk, "2d4+3", {"seed": 4})
	ok(int(plain["terms"][0]["count"]) == 2 or bool(atk["crit"]), "normal damage keeps the dice count")
	var sv := DiceTray.roll_payload({"k": "save", "dc": 13, "ab": "con"}, {"seed": 5})
	ok(sv["ok"] and int(sv["target"]) == -1 and int(sv.get("versus", -1)) == 13 and not bool(sv["success"]), "save link: vs DC 13, no verdict (saver's bonus unknown)")
	var rc := DiceTray.roll_payload({"k": "recharge", "min": 5, "l": "Breath"}, {"seed": 6})
	ok(rc["ok"] and int(rc["target"]) == 5 and bool(rc["success"]) == (int(rc["total"]) >= 5), "recharge 5–6")
	var ck := DiceTray.roll_payload({"k": "check", "b": -1, "l": "Stealth"}, {"dis": true, "seed": 7})
	ok(ck["ok"] and ck["notation"] == "2d20kl1 - 1" and ck["label"] == "Stealth", "check with disadvantage: %s" % ck.get("notation"))
	ok(not DiceTray.handle_meta("note:abc"), "handle_meta ignores other links")
	var n := hub.history.size()
	ok(DiceTray.handle_meta(DiceText.meta_for({"k": "damage", "f": "1d6"})) and hub.history.size() == n + 1, "handle_meta rolls dice links")
	hub.rolled.disconnect(on_roll)
	hub.tv_requested.disconnect(on_tv)
	hub.clear()
	ok(hub.history.is_empty(), "clear")


func _renderers() -> void:
	var doc := Model.creature()
	doc["name"] = "Goblin Boss"
	doc["init_bonus"] = 2
	doc["saves"] = "Dex +4, Wis +1"
	doc["skills"] = "Stealth +6"
	doc["actions"] = [{"kind": "action", "name": "Scimitar", "desc": "*Melee Attack Roll:* +4, reach 5 ft. *Hit:* 5 (1d6 + 2) Slashing damage."},
		{"kind": "action", "name": "Fire Breath (Recharge 5–6)", "desc": "*Dexterity Saving Throw:* DC 13, each creature in a 15-foot Cone. *Failure:* 10 (3d6) Fire damage."}]
	var bb := EnemyRender.bbcode(doc)
	var metas := _metas(bb)
	var kinds := {}
	for p: Dictionary in metas:
		kinds[str(p.get("k"))] = int(kinds.get(str(p.get("k")), 0)) + 1
	ok(int(kinds.get("attack", 0)) == 1 and int(kinds.get("damage", 0)) == 2 and int(kinds.get("save", 0)) == 1 and int(kinds.get("recharge", 0)) == 1, "enemy stat block links: %s" % [kinds])
	ok(int(kinds.get("init", 0)) == 1 and int(kinds.get("check", 0)) == 6 + 2 + 1, "init tile, 6 ability tiles, 2 saves, 1 skill: %s" % [kinds])
	for p: Dictionary in metas:
		ok(p.get("w") == "Goblin Boss", "links carry the creature name")
	ok(bb.count("[url=") == bb.count("[/url]"), "enemy bbcode balanced")
	var rt := EnemyRender.rich_label()
	add_child(rt)
	rt.text = bb
	ok(rt.get_parsed_text().contains("Scimitar."), "enemy stat block still renders")
	rt.queue_free()
	var entry := {"type": "monster", "name": "Red Dragon Wyrmling", "data": {"init_bonus": 4, "cr": "4", "abilities": {"str": 19, "dex": 10, "con": 17, "int": 12, "wis": 11, "cha": 15},
		"saves_text": "Dex +2, Wis +2", "actions": [{"kind": "action", "name": "Rend", "desc": "Melee Attack Roll: +6, reach 5 ft. Hit: 9 (1d10 + 4) Slashing damage plus 3 (1d6) Fire damage."}]}}
	var cb := CompRender.bbcode(entry, {}, true)
	var cm := _metas(cb)
	var attack := {}
	for p: Dictionary in cm:
		if p.get("k") == "attack":
			attack = p
	ok(int(attack.get("b", 0)) == 6 and (attack.get("d", []) as Array).size() == 2 and attack.get("w") == "Red Dragon Wyrmling", "compendium attack link: %s" % [attack])
	ok(cb.count("[url=") == cb.count("[/url]"), "compendium bbcode balanced")
	var without_head := _metas(CompRender.bbcode(entry, {}, false))
	ok(without_head.size() == cm.size() - 7, "head links (init + 6 abilities) only with the head")


func _tray_ui() -> void:
	var tray := DiceTray.new()
	tray.size = Vector2(1400, 800)
	add_child(tray)
	await get_tree().process_frame
	ok(DiceTray.instance() == tray, "tray registers itself")
	ok(not tray.is_open(), "tray starts closed")
	var ev := InputEventKey.new()
	ev.keycode = KEY_D
	ev.pressed = true
	ev.meta_pressed = true
	ev.shift_pressed = true
	tray._input(ev)
	ok(tray.is_open(), "⌘⇧D opens the tray")
	DiceTray.roll("2d6", {"seed": 1})
	DiceTray.roll_payload({"k": "attack", "b": 3, "d": ["1d6+1"]}, {"seed": 2})
	await get_tree().process_frame
	var cards: Dictionary = tray.get("_cards")
	ok(cards.size() == 2, "two history cards (got %d)" % cards.size())
	var f: LineEdit = tray.get("_formula")
	f.text = "4d6kh3"
	tray.call("_roll_field")
	ok(DiceTray.hub().history.back()["notation"] == "4d6kh3", "formula field rolls")
	f.text = "2d"
	tray.call("_roll_field")
	var hint: Label = tray.get("_hint")
	ok(not hint.text.is_empty() and DiceTray.hub().history.size() == 3, "invalid formula shows an error and is not rolled")
	DiceTray.hub().clear()
	await get_tree().process_frame
	ok((tray.get("_cards") as Dictionary).is_empty(), "clear removes the cards")
	tray._input(ev)
	ok(not tray.is_open(), "⌘⇧D closes the tray")
	tray.queue_free()
	await get_tree().process_frame
	ok(DiceTray.instance() == null, "instance cleared when freed")


func _metas(bb: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := bb.find("[url=dice:")
	while at >= 0:
		var end := bb.find("]", at)
		out.append(DiceText.payload(bb.substr(at + 5, end - at - 5)))
		at = bb.find("[url=dice:", end)
	return out


func _tv_overlay() -> void:
	var ov := DiceTvOverlay.new()
	ov.size = Vector2(1920, 1080)
	add_child(ov)
	ok(DiceTray.hub().tv_connected(), "overlay listens to the hub")
	DiceTray.roll("4d6kh3", {"seed": 11, "visibility": "public"})
	ok(ov.is_showing(), "overlay shows public rolls")
	ov.clear()
	ok(not ov.is_showing(), "overlay clear")
	DiceTray.roll("1d20", {"seed": 11, "visibility": "gm"})
	ok(not ov.is_showing(), "GM-only rolls never reach the overlay")
	for s: int in [4, 6, 8, 10, 12, 20, 100, 0, 3]:
		ok(DiceTvOverlay.die_shape(s, 10.0).size() >= 3, "die shape for d%d" % s)
	ov.queue_free()
	await get_tree().process_frame
	ok(not DiceTray.hub().tv_connected(), "overlay disconnects when freed")
	DiceTray.hub().clear()
