extends Node
## dicegap-fix (wave 8): regression tests for the review findings on wave8-dicegap —
## 1 crit / fumble words from the rolled face (cs / cf ranges, non-d20 groups), 2 SRD 5.2 class / species features on
## character saves, 3 stats() speed on division chains (bottom-up distributions + deadline), 4 exact division range with
## an unbounded divisor, 5 upper-case German ability abbreviations with umlauts, 6 wider stat-block patterns.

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
	_crit_words_engine()
	await _crit_words_tray_tv_log()
	_class_features()
	_feature_rolls()
	_umlaut_abbreviations()
	_division_chain_speed()
	_division_avg_exact()
	_division_range_unbounded()
	_division_exploding_avg()
	_stat_block_patterns()
	DiceTray.hub().clear()
	App.set_setting("dice_visibility", "gm")
	print("dicegapfix_test: %d checks, %d failure(s)" % [checks, failures])

# ================================================================ 1. crit / fumble words

## First seeded roll of `f` whose crit candidate die shows `face` ({} if none within 4000 seeds).
func _roll_face(f: String, face: int) -> Dictionary:
	for s in 4000:
		var r := DiceEngine.roll(f, {"seed": s})
		if int(r.get("crit_raw", -1)) == face:
			r["seed"] = s
			return r
	return {}


## The face of the first dice group's first kept die (for groups without a crit candidate).
func _roll_first_die(f: String, face: int) -> Dictionary:
	for s in 4000:
		var r := DiceEngine.roll(f, {"seed": s})
		var d: Dictionary = r["terms"][0]["dice"][0]
		if int(d["raw"]) == face:
			r["seed"] = s
			return r
	return {}


func _crit_words_engine() -> void:
	var r19 := _roll_face("1d20cs>=19+5", 19)
	ok(not r19.is_empty() and bool(r19["crit"]) and int(r19["crit_sides"]) == 20, "cs>=19: a 19 is a crit")
	ok(DiceEngine.crit_text(r19) == I18n.t("Critical (natural %d)!") % 19 and not DiceEngine.crit_text(r19).contains("20"),
		"a 19 in a cs range is worded 'Critical (natural 19)!', never 'Natural 20!': %s" % DiceEngine.crit_text(r19))
	ok(DiceEngine.crit_text(r19, true) == I18n.t("critical, natural %d##dicelog") % 19, "log words: %s" % DiceEngine.crit_text(r19, true))
	var r20 := _roll_face("1d20cs>=19+5", 20)
	ok(DiceEngine.crit_text(r20) == I18n.t("Natural 20!") and DiceEngine.crit_text(r20, true) == I18n.t("natural 20##dicelog"), "a real 20 stays 'Natural 20!'")
	var f3 := _roll_face("1d20cf<=3+5", 3)
	ok(bool(f3["fumble"]) and DiceEngine.crit_text(f3) == I18n.t("Fumble (natural %d)") % 3, "cf<=3: a 3 is 'Fumble (natural 3)': %s" % DiceEngine.crit_text(f3))
	ok(DiceEngine.crit_text(f3, true) == I18n.t("fumble, natural %d##dicelog") % 3, "fumble log words")
	var f1 := _roll_face("1d20cf<=3+5", 1)
	ok(DiceEngine.crit_text(f1) == I18n.t("Natural 1"), "a real 1 stays 'Natural 1'")
	var plain := _roll_face("1d20+5", 13)
	ok(DiceEngine.crit_text(plain).is_empty(), "no crit, no words")
	# attacks
	var atk := r19.duplicate()
	atk["kind"] = "attack"
	ok(DiceEngine.crit_text(atk) == I18n.t("Critical hit (natural %d)!") % 19, "attack crit on a 19: %s" % DiceEngine.crit_text(atk))
	var atk20 := r20.duplicate()
	atk20["kind"] = "attack"
	ok(DiceEngine.crit_text(atk20) == I18n.t("Critical hit!"), "attack crit on a 20: 'Critical hit!'")
	# non-d20 groups: crit / fumble only from ranges that were written
	var d12_1 := _roll_first_die("1d12cs>=11", 1)
	ok(not d12_1.is_empty() and not bool(d12_1["fumble"]) and not bool(d12_1["crit"]), "1d12cs>=11 rolled 1: no default fumble on a d12")
	ok(not bool(d12_1["terms"][0]["dice"][0].get("fumble", false)), "…and the die chip is not red")
	var d12_11 := _roll_face("1d12cs>=11", 11)
	ok(bool(d12_11["crit"]) and DiceEngine.crit_text(d12_11) == I18n.t("Critical (natural %d)!") % 11, "1d12cs>=11 rolled 11: 'Critical (natural 11)!'")
	ok(DiceEngine.crit_text(d12_11, true) == I18n.t("critical, natural %d##dicelog") % 11, "…log: never 'natural 20'")
	var d12_12 := _roll_face("1d12cs>=11", 12)
	ok(DiceEngine.crit_text(d12_12) == I18n.t("Critical (natural %d)!") % 12, "a 12 on a d12 is not called 'Natural 20!'")
	var d12_cf := _roll_first_die("1d12cf<=2", 12)
	ok(not bool(d12_cf["crit"]), "1d12cf<=2 rolled 12: no default crit on a d12")
	ok(DiceEngine.validate("1d2cs>=1").is_empty(), "a d2 without cf may crit on every face (no default fumble to overlap)")
	ok(not DiceEngine.validate("1d20cs>=1").is_empty(), "a d20 keeps its default fumble on 1: cs>=1 overlaps")
	# a 20 with advantage that was dropped stays no crit; seeded crit rate with cs>=19 is still 10 %
	var n := 0
	for s in 20000:
		if bool(DiceEngine.roll("1d20cs>=19", {"seed": s})["crit"]):
			n += 1
	ok(absf(n / 20000.0 - 0.10) < 0.01, "cs>=19 crit rate 0.10 (%.4f)" % (n / 20000.0))


func _crit_words_tray_tv_log() -> void:
	var r := DiceTray.roll("1d20cs>=19+5", {"seed": int(_roll_face("1d20cs>=19+5", 19)["seed"]), "open": false, "visibility": "gm"})
	var tray := DiceTray.new()
	add_child(tray)
	var out: Array = tray.call("_outcome", r)
	ok(not out.is_empty() and str(out[0]) == I18n.t("Critical (natural %d)!") % 19 and out[1] == AppTheme.SUCCESS, "tray card: %s" % [out])
	var fr := DiceTray.roll("1d20cf<=3+5", {"seed": int(_roll_face("1d20cf<=3+5", 3)["seed"]), "open": false, "visibility": "gm"})
	out = tray.call("_outcome", fr)
	ok(str(out[0]) == I18n.t("Fumble (natural %d)") % 3 and out[1] == AppTheme.DANGER, "tray fumble card: %s" % [out])
	var d12 := DiceTray.roll("1d12cs>=11", {"seed": int(_roll_first_die("1d12cs>=11", 1)["seed"]), "open": false, "visibility": "gm"})
	out = tray.call("_outcome", d12)
	ok(out.is_empty(), "tray: a 1 on 1d12cs>=11 has no 'Natural 1' card: %s" % [out])
	var atk := DiceTray.roll("1d20cs>=19+5", {"seed": int(_roll_face("1d20cs>=19+5", 19)["seed"]), "kind": "attack", "open": false, "visibility": "gm"})
	out = tray.call("_outcome", atk)
	ok(str(out[0]) == I18n.t("Critical hit (natural %d)!") % 19, "tray attack card: %s" % [out])
	tray.queue_free()
	# German words
	var de := DiceEngine.crit_text(r)
	I18n.setup("de")
	var de_txt := DiceEngine.crit_text(r)
	var de_fum := DiceEngine.crit_text(fr)
	I18n.setup("en")
	ok(de_fum == "Patzer (natürliche 3)", "DE fumble: %s" % de_fum)   # i18n-ok
	ok(de_txt == "Kritisch (natürliche 19)!" and de == "Critical (natural 19)!", "EN / DE words: %s / %s" % [de, de_txt])   # i18n-ok
	# TV sub-line
	var ov := DiceTvOverlay.new()
	ov.size = Vector2(1920, 1080)
	add_child(ov)
	await _frames()
	ov.show_result(r)
	ok(ov.sub_text() == I18n.t("Critical (natural %d)!") % 19, "TV sub-line: %s" % ov.sub_text())
	ov.show_result(fr)
	ok(ov.sub_text() == I18n.t("Fumble (natural %d)") % 3, "TV fumble sub-line: %s" % ov.sub_text())
	ov.show_result(d12)
	ok(ov.sub_text().is_empty(), "TV: no sub-line for a 1 on 1d12cs>=11")
	var r20 := DiceTray.roll("1d20+3", {"seed": int(_roll_face("1d20+3", 20)["seed"]), "open": false, "visibility": "gm"})
	ov.show_result(r20)
	ok(ov.sub_text() == I18n.t("Natural 20!"), "TV: a real 20 is still 'Natural 20!'")
	ov.queue_free()
	await _frames()
	# session log entry (round 2: a real check instead of the old NOTE — DiceHub rewords the entry journal/ logged
	# from `rolled`, whether or not journal/'s dice_text uses crit_text itself)
	var camp := Campaigns.create_campaign("Dicegapfix log")
	var sess := Campaigns.create_session(str(camp["id"]), "Dicegapfix log S1")
	await _frames()
	ok(SessionLog.start(str(camp["id"]), str(sess["id"])), "session log live")
	var lr := DiceTray.roll("1d20cs>=19+5", {"seed": int(_roll_face("1d20cs>=19+5", 19)["seed"]), "open": false, "visibility": "public"})
	var line := ""
	for e: Dictionary in SessionLog.entries(str(camp["id"]), str(sess["id"])):
		if str((e["refs"] as Dictionary).get("roll", "")) == str(lr["id"]):
			line = str(e["text"])
	ok(line.contains(I18n.t("critical, natural %d##dicelog") % 19) and not line.contains("natural 20"), "log line: %s" % line)
	SessionLog.stop()

# ================================================================ 2. class / species features on saves

func _pc(cls: String, level: int, ab: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var c := {"id": "c_" + cls.to_lower().replace(" ", "_"), "name": cls, "class_name": cls, "level": level,
		"abilities": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10}}
	for k: String in ab:
		c["abilities"][k] = ab[k]
	c.merge(extra, true)
	return c


func _class_features() -> void:
	# Monk 14: Disciplined Survivor — proficient in all saves (PB +5 at level 14)
	var monk := _pc("Monk", 14, {"str": 10, "dex": 18, "con": 12, "int": 10, "wis": 16, "cha": 8})
	ok(SaveBonus.for_entity(monk, "wis") == 8 and SaveBonus.for_entity(monk, "con") == 6 and SaveBonus.for_entity(monk, "int") == 5
		and SaveBonus.for_entity(monk, "cha") == 4, "Monk 14: Wis +8, Con +6, Int +5, Cha +4 (got %d %d %d %d)" % [
		SaveBonus.for_entity(monk, "wis"), SaveBonus.for_entity(monk, "con"), SaveBonus.for_entity(monk, "int"), SaveBonus.for_entity(monk, "cha")])
	ok(SaveBonus.proficient_saves(monk) == ["str", "dex", "con", "int", "wis", "cha"], "Monk 14 proficient in all six")
	ok((SaveBonus.detail(monk, "wis")["features"] as Array).has("Disciplined Survivor"), "feature named in the detail")
	ok(SaveBonus.explain(SaveBonus.detail(monk, "wis")).contains(SaveBonus.feature_text("Disciplined Survivor")), "tooltip explains it")
	var monk13 := _pc("Monk", 13, {"wis": 16})
	ok(SaveBonus.for_entity(monk13, "wis") == 3, "Monk 13: Wis +3 (not yet)")
	# Rogue 15: Slippery Mind — + Wis and Cha
	var rogue := _pc("Rogue", 15, {"dex": 20, "int": 12, "wis": 12, "cha": 14})
	ok(SaveBonus.for_entity(rogue, "wis") == 6 and SaveBonus.for_entity(rogue, "cha") == 7, "Rogue 15: Wis +6, Cha +7")
	ok(SaveBonus.for_entity(rogue, "dex") == 10 and SaveBonus.for_entity(rogue, "str") == 0, "Rogue 15: Dex +10 (class), Str +0")
	ok(SaveBonus.for_entity(_pc("Rogue", 14, {"wis": 12}), "wis") == 1, "Rogue 14: Wis +1 (not yet)")
	# Paladin 6: Aura of Protection — + Cha mod (min +1) on own saves
	var pal := _pc("Paladin", 6, {"str": 16, "dex": 10, "con": 14, "wis": 12, "cha": 16})
	ok(SaveBonus.for_entity(pal, "dex") == 3 and SaveBonus.for_entity(pal, "con") == 5 and SaveBonus.for_entity(pal, "wis") == 7
		and SaveBonus.for_entity(pal, "cha") == 9, "Paladin 6 Cha 16: Dex +3, Con +5, Wis +7, Cha +9 (got %d %d %d %d)" % [
		SaveBonus.for_entity(pal, "dex"), SaveBonus.for_entity(pal, "con"), SaveBonus.for_entity(pal, "wis"), SaveBonus.for_entity(pal, "cha")])
	var pd := SaveBonus.detail(pal, "dex")
	ok(int(pd["aura"]) == 3 and SaveBonus.explain(pd).contains(I18n.t("+ Aura of Protection %s") % "+3"), "tooltip: %s" % SaveBonus.explain(pd))
	ok(int(SaveBonus.detail(_pc("Paladin", 6, {"cha": 8}), "dex")["aura"]) == 1, "aura is at least +1 (Cha 8)")
	ok(int(SaveBonus.detail(_pc("Paladin", 5, {"cha": 16}), "dex")["aura"]) == 0, "Paladin 5: no aura yet")
	ok(int(SaveBonus.detail(pal, "dex", ["Stunned"])["aura"]) == 0 and SaveBonus.detail(pal, "con", ["Incapacitated"])["bonus"] == 2,
		"aura inactive while Incapacitated (Stunned includes it)")
	var multi := _pc("Fighter 3 / Paladin 6", 9, {"str": 16, "con": 14, "cha": 14})
	ok(SaveBonus.for_entity(multi, "con") == 2 + 4 + 2 and SaveBonus.for_entity(multi, "wis") == 2,
		"multiclass Fighter 3 / Paladin 6: class saves of the first class + aura (got Con %d, Wis %d)" % [SaveBonus.for_entity(multi, "con"), SaveBonus.for_entity(multi, "wis")])
	ok(SaveBonus.class_levels(multi) == {"fighter": 3, "paladin": 6}, "class levels parsed: %s" % SaveBonus.class_levels(multi))
	ok(int(SaveBonus.detail(_pc("Fighter / Paladin", 9, {"cha": 16}), "dex")["aura"]) == 0, "levels per class unknown: nothing assumed")
	ok(SaveBonus.class_levels(_pc("Schurkin", 15, {})) == {"rogue": 15}, "German class word + character level")   # i18n-ok
	# listed saves (stat blocks) win: no aura / proficiency added on top
	var listed := _pc("Paladin", 10, {"cha": 18}, {"saves": "Wis +9"})
	ok(SaveBonus.for_entity(listed, "wis") == 9 and int(SaveBonus.detail(listed, "wis")["aura"]) == 0, "a listed save stays as printed")
	# monsters never get class features
	ok((SaveBonus.detail({"abilities": {"dex": 14}, "cr": "5", "class_name_x": "Monk"}, "dex")["features"] as Array).is_empty(), "monsters: no features")
	# Barbarian 2 Danger Sense, Evasion, Gnomish Cunning
	var barb := _pc("Barbarian", 2, {"dex": 14})
	ok(SaveBonus.detail(barb, "dex")["mode"] == "adv" and SaveBonus.detail(barb, "con")["mode"] == "", "Danger Sense: advantage on Dex saves only")
	ok(SaveBonus.detail(_pc("Barbarian", 1, {}), "dex")["mode"] == "", "Barbarian 1: no Danger Sense")
	ok(SaveBonus.detail(barb, "dex", ["Unconscious"])["mode"] == "", "no Danger Sense while Incapacitated")
	ok(bool(SaveBonus.detail(_pc("Rogue", 7, {}), "dex")["evasion"]) and bool(SaveBonus.detail(_pc("Monk", 7, {}), "dex")["evasion"])
		and not bool(SaveBonus.detail(_pc("Rogue", 6, {}), "dex")["evasion"]) and not bool(SaveBonus.detail(_pc("Rogue", 7, {}), "con")["evasion"]),
		"Evasion: Rogue / Monk 7, Dex only")
	var gnome := _pc("Wizard", 3, {}, {"species": "Rock Gnome"})
	ok(SaveBonus.detail(gnome, "int")["mode"] == "adv" and SaveBonus.detail(gnome, "cha")["mode"] == "adv" and SaveBonus.detail(gnome, "dex")["mode"] == "",
		"Gnomish Cunning: advantage on Int / Wis / Cha")
	ok(SaveBonus.detail(_pc("Magier", 3, {}, {"species": "Felsgnom"}), "wis")["mode"] == "adv", "German species word")   # i18n-ok
	# targets: modes of conditions and features stay separate and cancel exactly once
	var t := SaveTargets.for_character(barb, "dex", ["Restrained"])
	ok(t["mode"] == "" and t["cond_mode"] == "dis" and t["feature_mode"] == "adv", "Restrained + Danger Sense cancel: %s" % [t])
	ok(DiceEngine.save_mode(t, "adv") == "" and DiceEngine.save_mode(t, "dis") == "", "another adv / dis source does not tip it")
	ok(DiceEngine.save_mode({"mode": "adv"}, "") == "adv" and DiceEngine.save_mode({"mode": "adv"}, "dis") == "" and DiceEngine.save_mode({}, "dis") == "dis",
		"save_mode basics")
	var tb := SaveTargets.for_character(barb, "dex")
	ok(tb["mode"] == "adv" and tb["bonus"] == 2, "Danger Sense target rolls with advantage")
	# SRD 5.2 Exhaustion: −2 per level on d20 tests (a bare "Exhaustion" = level 1, said in the row)
	var ex := SaveTargets.for_character(_pc("Fighter", 5, {"con": 14}), "con", ["Exhaustion"])
	ok(int(ex["bonus"]) == 2 + 3 - 2 and int(ex["penalty"]) == -2 and bool(ex["exhaustion_assumed"]), "Exhaustion (no level): −2 → %d" % ex["bonus"])
	var ex3 := SaveTargets.for_character(_pc("Fighter", 5, {"con": 14}), "wis", ["Exhaustion 3"])
	ok(int(ex3["bonus"]) == 0 - 6 and int(ex3["exhaustion"]) == 3 and not bool(ex3["exhaustion_assumed"]), "Exhaustion 3: −6 → %d" % ex3["bonus"])
	ok(int(SaveBonus.condition_effect(["Exhaustion:2", "Restrained"], "dex")["penalty"]) == -4 and SaveBonus.condition_effect(["Exhaustion:2", "Restrained"], "dex")["mode"] == "dis",
		"Exhaustion:2 and Restrained together")
	ok(int(SaveBonus.condition_effect(["Poisoned"], "con")["penalty"]) == 0, "other conditions: no penalty")


func _feature_rolls() -> void:
	# Evasion: a Dex save for half damage → none on a success, half on a failure
	var good := [{"id": "a", "name": "Rogue", "bonus": 100, "evasion": true}, {"id": "b", "name": "Fighter", "bonus": 100}]
	var res := DiceEngine.roll_saves(10, "dex", good, {"seed": 3, "damage": 21, "half": true})
	ok(int(res[0]["damage"]) == 0 and int(res[1]["damage"]) == 10, "success: Evasion 0, others half (%d / %d)" % [res[0]["damage"], res[1]["damage"]])
	var bad := [{"id": "a", "name": "Rogue", "bonus": -100, "evasion": true}, {"id": "b", "name": "Fighter", "bonus": -100}]
	res = DiceEngine.roll_saves(10, "dex", bad, {"seed": 3, "damage": 21, "half": true})
	ok(int(res[0]["damage"]) == 10 and int(res[1]["damage"]) == 21, "failure: Evasion half, others all")
	res = DiceEngine.roll_saves(10, "dex", bad, {"seed": 3, "damage": 21, "half": false})
	ok(int(res[0]["damage"]) == 21, "Evasion only for effects with half damage")
	res = DiceEngine.roll_saves(10, "con", bad, {"seed": 3, "damage": 21, "half": true})
	ok(int(res[0]["damage"]) == 21, "Evasion only on Dex saves")
	# the tray records it (card / log text) and the advantage source
	var rogue := _pc("Rogue", 7, {"dex": 18})
	var tg := SaveTargets.for_character(rogue, "dex")
	var tr_res := DiceTray.roll_saves(10, "dex", [tg], {"seed": 2, "damage": 20, "half": true, "open": false, "visibility": "gm"})
	var sv: Dictionary = tr_res["saves"][0]
	ok(tr_res["ok"] and bool(sv.get("evasion", false)) and int(sv["damage"]) == (0 if bool(sv["success"]) else 10), "tray save with Evasion: %s" % [sv])
	var rec := DiceTray.hub().find(str(sv["record_id"])) if DiceTray.hub().has_method("find") else {}
	if not rec.is_empty():
		ok(str(rec["breakdown"]).contains(I18n.t("(Evasion: no damage on a success, half on a failure)")), "breakdown names Evasion: %s" % rec["breakdown"])
	var barb := SaveTargets.for_character(_pc("Barbarian", 5, {"dex": 14}), "dex")
	var br := DiceTray.roll_saves(15, "dex", [barb], {"seed": 5, "open": false, "visibility": "gm"})
	ok(str(br["saves"][0]["mode"]) == "adv", "Danger Sense: the save is rolled with advantage")
	# seeded: Danger Sense success rate matches advantage (bonus +2 vs DC 15: p = 1 − 0.6² = 0.64)
	var n := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for i in 20000:
		if bool(DiceEngine.roll_saves(15, "dex", [barb], {"rng": rng})[0]["success"]):
			n += 1
	ok(absf(n / 20000.0 - 0.64) < 0.012, "advantage success rate 0.64 (%.4f)" % (n / 20000.0))
	# picker: a click modifier is one more source, never overriding a cancellation
	var picker := SavePicker.new()
	add_child(picker)
	picker.setup({"k": "save", "dc": 14, "ab": "dex"}, {"adv": true})
	var rows: Array = picker.get("_rows")
	var t2 := SaveTargets.for_character(_pc("Barbarian", 3, {"dex": 14}), "dex", ["Restrained"])
	picker.call("_add_row", picker.get("_man_box"), t2, true)
	var sel := picker.selected_targets()
	var mine: Dictionary = {}
	for s: Dictionary in sel:
		if str(s.get("id", "")) == str(t2["id"]):
			mine = s
	ok(not mine.is_empty() and str(mine["mode"]) == "" and DiceEngine.save_mode(mine) == "", "picker: Restrained + Danger Sense + ⇧ stays a straight roll: %s" % [mine])
	var info: Label = (picker.get("_rows") as Array).back()["info"]
	ok(info.visible and info.text.contains(I18n.t("Danger Sense")) and info.text.contains(I18n.t("Restrained")), "row note: %s" % info.text)
	picker.queue_free()
	ok(rows != null, "picker rows exist")


# ================================================================ 5. umlauts

func _umlaut_abbreviations() -> void:
	ok(SaveBonus.listed_saves("STÄ +5") == {"str": 5}, "STÄ +5 → str 5: %s" % SaveBonus.listed_saves("STÄ +5"))   # i18n-ok
	var de := SaveBonus.listed_saves("STÄ +5, GES +2, KON +3, WEI −1")   # i18n-ok
	ok(de == {"str": 5, "dex": 2, "con": 3, "wis": -1}, "German capital row: %s" % de)
	ok(SaveBonus.listed_saves("Stä +5") == {"str": 5} and SaveBonus.listed_saves("Stärke +5") == {"str": 5} and SaveBonus.listed_saves("DEX +4") == {"dex": 4},   # i18n-ok
		"other spellings still work")
	ok(SaveBonus.for_entity({"abilities": {"str": 10}, "saves": "STÄ +5", "cr": "2"}, "str") == 5, "a creature with STÄ +5 saves at +5")   # i18n-ok

# ================================================================ 3. stats speed on division chains

func _chain(first: String, rest: String, n: int) -> String:
	var parts := PackedStringArray([first])
	for i in n - 1:
		parts.append(rest)
	return "/".join(parts)


func _division_chain_speed() -> void:
	DiceEngine.stats("1d2/1d2")    # warm-up (regex caches)
	for f: String in [_chain("1d2", "1d2", 200), _chain("1d20", "1d2", 200), _chain("1d6", "1d2", 100),
			"(1d100+1d100+1d100+1d100+1d100+1d100+1d100)/2", _chain("1d100", "1d3", 200)]:
		ok(DiceEngine.validate(f).is_empty(), "valid: %s…" % f.left(30))
		var t0 := Time.get_ticks_usec()
		var st := DiceEngine.stats(f)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		ok(st["ok"] and ms < 30.0, "stats(%s…, %d chars) in %.1f ms (< 30)" % [f.left(24), f.length(), ms])
		print("  stats %-28s %5d chars  %6.2f ms  avg_known=%s" % [f.left(28), f.length(), ms, st["avg_known"]])
	# keystroke simulation: the tray hint calls stats() for every prefix
	var full := _chain("1d2", "1d2", 200)
	var worst := 0.0
	var step := 0
	for i in range(4, full.length() + 1, 4):
		var t0 := Time.get_ticks_usec()
		DiceEngine.stats(full.left(i))
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
		step += 1
	ok(worst < 30.0, "worst keystroke over %d prefixes: %.1f ms (< 30)" % [step, worst])
	# the wall-clock deadline: an expired budget gives up instead of working on
	var b := {"left": DiceEngine.STATS_BUDGET, "until": Time.get_ticks_usec() - 1}
	ok(not DiceEngine._spend(b, 1.0) and int(b["left"]) == 0, "past the deadline no more exact work is done")


## Exact averages from the bottom-up distributions equal brute-force enumeration.
func _division_avg_exact() -> void:
	var cases := {
		"1d4/1d3/1d2": func() -> float:
			var s := 0.0
			for a in range(1, 5):
				for b in range(1, 4):
					for c in range(1, 3):
						s += DiceEngine.floor_div(DiceEngine.floor_div(a, b), c)
			return s / 24.0,
		"(1d6-3)/(1d2)": func() -> float:
			var s := 0.0
			for a in range(1, 7):
				for b in range(1, 3):
					s += DiceEngine.floor_div(a - 3, b)
			return s / 12.0,
		"1d8/(1d4/1d2+1)": func() -> float:
			var s := 0.0
			for a in range(1, 9):
				for b in range(1, 5):
					for c in range(1, 3):
						s += DiceEngine.floor_div(a, DiceEngine.floor_div(b, c) + 1)
			return s / 64.0,
		"-(1d6)/2*1d4": func() -> float:
			var s := 0.0
			for a in range(1, 7):
				for b in range(1, 5):
					s += DiceEngine.floor_div(-a, 2) * b
			return s / 24.0,
	}
	for f: String in cases:
		var st := DiceEngine.stats(f)
		var exact: float = (cases[f] as Callable).call()
		ok(st["ok"] and st["avg_known"] and absf(float(st["avg"]) - exact) < 1e-9, "%s: avg %.6f = brute force %.6f" % [f, float(st["avg"]), exact])


# ================================================================ 4. division range with an unbounded divisor

func _division_range_unbounded() -> void:
	var cases := {"-10/(1d6!)": [-10, -1], "10/(-1d6!)": [-10, -1], "10/(1d6!)": [0, 10], "-10/(-1d6!)": [0, 10],
		"(1d6-3)/(1d6!)": [-2, 3], "(1d6-3)/(-1d6!)": [-3, 2], "0/(1d6!)": [0, 0]}
	for f: String in cases:
		var st := DiceEngine.stats(f)
		var want: Array = cases[f]
		ok(st["ok"] and int(st["min"]) == int(want[0]) and int(st["max"]) == int(want[1]), "%s: range %d…%d (want %d…%d)" % [f, st["min"], st["max"], want[0], want[1]])
		# seeded rolls stay inside and reach both ends
		var lo := 1 << 40
		var hi := -(1 << 40)
		var rng := RandomNumberGenerator.new()
		rng.seed = 4242
		for i in 40000:
			var v := int(DiceEngine.roll(f, {"rng": rng})["total"])
			lo = mini(lo, v)
			hi = maxi(hi, v)
		ok(lo >= int(st["min"]) and hi <= int(st["max"]), "%s: 40 000 rolls inside %d…%d (saw %d…%d)" % [f, st["min"], st["max"], lo, hi])
		ok(lo == int(want[0]) and hi == int(want[1]), "%s: both ends are really rolled (saw %d…%d)" % [f, lo, hi])

## Divisions by / of exploding dice now have an exact average (chain-sum tables, tail < 1e-13) — seeded means agree.
func _division_exploding_avg() -> void:
	for f: String in ["-10/(1d6!)", "100/(2d6!)", "(1d6!)/2", "(2d6!!)/(1d4)", "1d20/(1d4!)", "(1d6!>=5)/3"]:
		var st := DiceEngine.stats(f)
		ok(st["ok"] and bool(st["avg_known"]), "%s: average known now" % f)
		var rng := RandomNumberGenerator.new()
		rng.seed = 99
		var sum := 0.0
		var n := 40000
		for i in n:
			sum += int(DiceEngine.roll(f, {"rng": rng})["total"])
		var mean := sum / n
		var tol := maxf(0.05, absf(float(st["avg"])) * 0.02)
		ok(absf(mean - float(st["avg"])) < tol, "%s: seeded mean %.4f vs exact %.4f" % [f, mean, float(st["avg"])])
	ok(DiceTray.stats_text(DiceEngine.stats("-10/(1d6!)")).begins_with(I18n.t("Range %s – %s") % ["−10", "−1"]), "hint: %s" % DiceTray.stats_text(DiceEngine.stats("-10/(1d6!)")))
	ok(DiceTray.stats_text(DiceEngine.stats("2d6")).begins_with(I18n.t("Range %d–%d") % [2, 12]), "positive ranges unchanged")
	ok(not bool(DiceEngine.stats("10/(4d6!kh3)")["avg_known"]) and DiceTray.stats_text(DiceEngine.stats("10/(4d6!kh3)")).contains(I18n.t("average not computed (too many combinations)")),
		"exploding keep/drop divisor: honest 'not computed'")

# ================================================================ 6. stat-block patterns

func _payloads(text: String) -> Array:
	var out: Array = []
	for r: Dictionary in DiceText.find_rolls(text, "Test", "Who"):
		out.append(r["payload"])
	return out


func _first(text: String, kind: String) -> Dictionary:
	for p: Dictionary in _payloads(text):
		if str(p["k"]) == kind:
			return p
	return {}


func _stat_block_patterns() -> void:
	var d := _first("Hit: 13 (2d8 + 1d6 + 2) fire damage.", "damage")
	ok(str(d.get("f", "")) == "2d8+1d6+2" and str(d.get("t", "")) == "fire", "several dice in one average: %s" % [d])
	var atk := _first("Melee Weapon Attack: –1 to hit, reach 5 ft.", "attack")
	ok(int(atk.get("b", 0)) == -1, "en-dash minus to hit: %s" % [atk])
	var a2 := _first("Melee Attack Roll: + 4, reach 5 ft.", "attack")
	ok(int(a2.get("b", 0)) == 4, "spaced '+ 4' attack roll: %s" % [a2])
	ok(str(_first("The target must succeed on a DC 13 Dex save or be knocked prone.", "save").get("ab", "")) == "dex", "DC 13 Dex save → dex")
	ok(str(_first("must make a DC 14 Con. saving throw", "save").get("ab", "")) == "con", "Con. abbreviation → con")
	ok(str(_first("Das Ziel muss einen GES-Rettungswurf gegen SG 13 bestehen.", "save").get("ab", "")) == "dex", "GES-Rettungswurf → dex")   # i18n-ok
	ok(str(_first("Das Ziel muss einen KON-Rettungswurf SG 12 schaffen.", "save").get("ab", "")) == "con", "KON-Rettungswurf → con")   # i18n-ok
	var spell := _first("Spellcasting. The mage casts one of the following spells, using Intelligence as the spellcasting ability (spell save DC 14, +6 to hit with spell attacks):", "save")
	ok(not spell.is_empty() and int(spell["dc"]) == 14 and not spell.has("ab"), "spell save DC: no ability guessed (the GM picks it): %s" % [spell])
	var chk := _first("The creature can use its action to make a DC 12 Wisdom (Perception) check to spot it.", "check")
	ok(int(chk.get("dc", 0)) == 12 and str(chk.get("ab", "")) == "wis" and _first("make a DC 12 Wisdom (Perception) check", "save").is_empty(),
		"DC 12 Wisdom (Perception) check is a check link, not a save: %s" % [chk])
	var chk_de := _first("Eine Kreatur kann eine Weisheitsprobe (Wahrnehmung) gegen SG 12 ablegen.", "check")   # i18n-ok
	ok(int(chk_de.get("dc", 0)) == 12 and str(chk_de.get("ab", "")) == "wis", "German 'Weisheitsprobe … gegen SG 12' → check: %s" % [chk_de])
	var both := _payloads("must succeed on a DC 13 Strength (Athletics) check or a DC 14 Dexterity saving throw")
	ok(both.size() == 2 and both[0]["k"] == "check" and both[1]["k"] == "save" and both[1]["ab"] == "dex", "check then save in one sentence: %s" % [both])
	var esc := _first("the target is Grappled (escape DC 13).", "check")
	ok(int(esc.get("dc", 0)) == 13, "escape DC is a check (Athletics / Acrobatics), not a save: %s" % [esc])
	var chk_de2 := _first("SG 12 Weisheitsprobe (Wahrnehmung), um es zu bemerken.", "check")   # i18n-ok
	ok(int(chk_de2.get("dc", 0)) == 12 and str(chk_de2.get("ab", "")) == "wis", "SG 12 Weisheitsprobe → check: %s" % [chk_de2])   # i18n-ok
	var cr := DiceTray.roll_payload(chk, {"seed": 1, "open": false, "visibility": "gm"})
	ok(cr["ok"] and int(cr.get("versus", -1)) == 12 and int(cr["target"]) == -1, "check link rolls 1d20 vs DC 12 without a verdict")
	var tray := DiceTray.new()
	add_child(tray)
	var out: Array = tray.call("_outcome", cr)
	ok(str(out[0]) == I18n.t("vs DC %d: add the bonus of whoever makes the check") % 12, "check card wording: %s" % [out])
	tray.queue_free()
	ok(DiceText.describe(chk) == "%s 12 · %s" % [I18n.t("DC"), I18n.t("%s check") % I18n.t("Wisdom")], "describe: %s" % DiceText.describe(chk))
	# no false abbreviations inside words
	ok(not _first("DC 10 saving throw or it is pushed into the wall", "save").has("ab"), "'into' is not Int")
	# the old SRD patterns still work
	var fire := _first("Fire Breath (Recharge 5–6). Each creature in a 15-foot cone must make a DC 13 Dexterity saving throw, taking 24 (7d6) fire damage on a failed save, or half as much damage on a successful one.", "save")
	ok(str(fire.get("ab", "")) == "dex" and int(fire["dc"]) == 13 and (fire.get("d", []) as Array) == ["7d6[fire]"] and bool(fire.get("h", false)), "SRD breath weapon: %s" % [fire])
	var grap := _payloads("Hit: 7 (1d8 + 3) bludgeoning damage, and the target is Grappled (escape DC 13).")
	var kinds := []
	for p: Dictionary in grap:
		kinds.append(p["k"])
	ok(kinds.has("damage"), "grapple damage still linked: %s" % [kinds])
