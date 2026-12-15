extends Node
## Regression tests for the wave-7 review findings of dice/ (docs/reports/wave7-dice-fix.md).

var failures := 0


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	DiceTray.hub().clear()
	_crit_reroll()
	_reroll_keeps_options()
	_crit_keep_groups()
	_adv_needs_d20()
	_exact_stats()
	_constants()
	_caps_and_huge()
	_d20_tests_text()
	await _shortcut_before_gui()
	await _tray_width()
	await _tray_adv_button()
	await _tv_hosting()
	DiceTray.hub().clear()
	print("dice_fix_test: %d failure(s)" % failures)


func _frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame

# ---------------------------------------------------------------- 2: Roll again on crit damage

func _crit_reroll() -> void:
	var r := DiceTray.roll("2d6+3", {"crit": true, "seed": 1, "open": false})
	ok(r["notation"] == "4d6 + 3", "crit 2d6+3 → 4d6 + 3 (%s)" % r["notation"])
	for i in 3:
		r = DiceTray.reroll(r)
		ok(r["ok"] and r["notation"] == "4d6 + 3" and bool(r["critical_damage"]), "Roll again #%d stays 4d6 + 3 (%s)" % [i + 1, r.get("notation")])
	var atk := {"crit": true, "payload": {"l": "Bite"}, "visibility": "gm", "who": "Wolf"}
	var d := DiceTray.roll_damage(atk, "2d4+2[piercing]", {"seed": 2, "open": false})
	ok(str(d["notation"]).begins_with("4d4"), "crit damage 4d4 (%s)" % d["notation"])
	var d2 := DiceTray.reroll(d)
	ok(str(d2["notation"]).begins_with("4d4") and d2["label"] == d["label"] and d2["who"] == "Wolf", "Roll again of crit damage stays 4d4 (%s)" % d2["notation"])

# ---------------------------------------------------------------- 9: Roll again keeps DC + mode

func _reroll_keeps_options() -> void:
	var r := DiceTray.roll("1d20+4 vs 15", {"seed": 3, "open": false})
	var r2 := DiceTray.reroll(r)
	ok(int(r2["target"]) == 15 and str(r2["breakdown"]).contains("15"), "Roll again keeps the DC (target %d)" % int(r2["target"]))
	var a := DiceTray.roll("1d20+2", {"mode": "adv", "seed": 4, "open": false})
	var a2 := DiceTray.reroll(a)
	ok(a2["mode"] == "adv" and a2["notation"] == "2d20kh1 + 2", "Roll again keeps advantage (%s / %s)" % [a2["mode"], a2["notation"]])
	var w := DiceTray.roll("d20 dis", {"seed": 5, "open": false})
	ok(DiceTray.reroll(w)["notation"] == "2d20kl1", "typed 'dis' + mode survive Roll again")
	var t := DiceTray.roll("Longsword: 1d8+3 slashing", {"seed": 6, "open": false})
	ok(DiceTray.reroll(t)["label"] == t["label"], "Roll again keeps the label")
	var s := DiceTray.roll_payload({"k": "save", "dc": 13, "ab": "dex"}, {"seed": 7, "dis": true, "open": false})
	var s2 := DiceTray.reroll(s)
	ok(int(s2.get("versus", -1)) == 13 and s2["mode"] == "dis", "stat-block save re-roll keeps DC + disadvantage")

# ---------------------------------------------------------------- 8: crit with keep/drop

func _crit_keep_groups() -> void:
	var r := DiceEngine.roll("4d6kh3", {"crit": true, "seed": 9})
	var dice: Array = r["terms"][0]["dice"]
	var kept := 0
	for d: Dictionary in dice:
		kept += 1 if d["kept"] else 0
	ok(dice.size() == 8 and kept == 6, "crit 4d6kh3: 8 dice, 6 kept (%d, %d)" % [dice.size(), kept])
	ok(str(r["notation"]) == "2×4d6kh3", "crit keep notation 2×4d6kh3 (%s)" % r["notation"])
	# each half keeps its own highest three
	for half in 2:
		var part: Array = dice.slice(half * 4, half * 4 + 4)
		var vals: Array = []
		var sum_kept := 0
		for d: Dictionary in part:
			vals.append(int(d["value"]))
			if d["kept"]:
				sum_kept += int(d["value"])
		vals.sort()
		ok(sum_kept == int(vals[1]) + int(vals[2]) + int(vals[3]), "half %d keeps its own highest 3" % half)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var tot := 0.0
	var tot_dl := 0.0
	var n := 3000
	for i in n:
		tot += int(DiceEngine.roll("4d6kh3", {"crit": true, "rng": rng})["total"])
		tot_dl += int(DiceEngine.roll("4d6dl1", {"crit": true, "rng": rng})["total"])
	ok(absf(tot / n - 24.49) < 0.35, "crit 4d6kh3 mean ≈ 24.49 (SRD: rolled twice), got %.2f" % (tot / n))
	ok(absf(tot_dl / n - 24.49) < 0.35, "crit 4d6dl1 mean ≈ 24.49, got %.2f" % (tot_dl / n))
	var plain := DiceEngine.roll("1d8+3", {"crit": true, "seed": 5})
	ok(plain["notation"] == "2d8 + 3", "plain crit notation unchanged")

# ---------------------------------------------------------------- 7: adv/dis never invents a d20 in damage

func _adv_needs_d20() -> void:
	ok(not DiceEngine.validate("2d6+3 adv").is_empty(), "2d6+3 adv is an error")
	var r := DiceEngine.roll("2d6+3", {"mode": "adv"})
	ok(not r["ok"], "mode adv on a damage formula is not rolled")
	ok(DiceEngine.parse("+3 adv")["notation"] == "2d20kh1 + 3", "constants only still imply a d20")
	ok(DiceEngine.parse("adv")["notation"] == "2d20kh1", "adv alone = 2d20kh1")
	ok(DiceEngine.parse("1d20+1d4 adv")["notation"] == "2d20kh1 + 1d4", "d20 + bless die with advantage")

# ---------------------------------------------------------------- 6: exact range / average

func _exact_stats() -> void:
	var cases := [
		["d20+5 adv", 6, 25, 18.825],
		["2d20kh1+5 vs 15", 6, 25, 18.825],
		["1d20+5 dis", 6, 25, 12.175],
		["4d6kh3", 3, 18, 15869.0 / 1296.0],
		["4d6dl1", 3, 18, 15869.0 / 1296.0],
		["4d6min2", 8, 24, 14.6667],
		["2d6r1", 4, 12, 8.0],
		["2d6ro1", 2, 12, 7.8333],
		["2d6+3", 5, 15, 10.0],
		["1d20-1d4", -3, 19, 8.0],
		["4dF", -4, 4, 0.0],
		["2d8max6", 2, 12, 8.25],
	]
	for c: Array in cases:
		var st := DiceEngine.stats(str(c[0]))
		ok(st["ok"] and int(st["min"]) == int(c[1]) and int(st["max"]) == int(c[2]), "%s range %d–%d (got %d–%d)" % [c[0], c[1], c[2], st["min"], st["max"]])
		ok(st["avg_known"] and absf(float(st["avg"]) - float(c[3])) < 0.002, "%s average %.4f (got %.4f)" % [c[0], c[3], st["avg"]])
	var ex := DiceEngine.stats("1d6!")
	ok(ex["open_max"] and not ex["open_min"] and int(ex["min"]) == 1 and absf(float(ex["avg"]) - 4.2) < 0.001, "1d6! min 1, no max, avg 4.2: %s" % [ex])
	ok(DiceTray.stats_text(ex).contains("4.2"), "hint text for exploding dice: %s" % DiceTray.stats_text(ex))
	var sub := DiceEngine.stats("10-1d6!")
	ok(sub["open_min"] and not sub["open_max"], "subtracted explosion: open minimum")
	var big := DiceEngine.stats("1000d100000kh500")
	ok(big["ok"] and not big["avg_known"], "huge keep group: average omitted instead of a wrong one")
	# dicegap (wave 8): the hint now SAYS that the average was not computed (was: silently left out)
	ok(not DiceTray.stats_text(big).contains("average ") or DiceTray.stats_text(big).contains("not computed"), "no average number in the hint when unknown: %s" % DiceTray.stats_text(big))
	# Monte Carlo cross-check of a mixed formula
	var f := "3d6kl2+1d4min3-1d8r<3+2"
	var st2 := DiceEngine.stats(f)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var tot := 0.0
	for i in 6000:
		tot += int(DiceEngine.roll(f, {"rng": rng})["total"])
	ok(absf(tot / 6000.0 - float(st2["avg"])) < 0.15, "MC mean %.3f vs exact %.3f for %s" % [tot / 6000.0, st2["avg"], f])
	var t0 := Time.get_ticks_msec()
	DiceEngine.stats("1d100000r<5000")
	DiceEngine.stats("20d20kh10")
	ok(Time.get_ticks_msec() - t0 < 400, "stats stay fast (%d ms)" % (Time.get_ticks_msec() - t0))

# ---------------------------------------------------------------- 11: constants bounded

func _constants() -> void:
	for f: String in ["1d6+99999999999999999999", "1d6+9223372036854775807+1", "1d6+1000001", "1d20 vs 99999999999", "99999999999999999999d6", "1d99999999999999", "4d6min99999999999"]:
		var e := DiceEngine.validate(f)
		ok(not e.is_empty(), "'%s' is rejected" % f)
	ok(DiceEngine.validate("1d6+99999999999999999999").contains("1000000"), "readable limit message")
	var r := DiceEngine.roll("1d6+1000000", {"seed": 1})
	ok(r["ok"] and int(r["total"]) > 1000000, "1,000,000 is still allowed")

# ---------------------------------------------------------------- 5 + 12: per-roll extra-dice cap, huge breakdowns

func _caps_and_huge() -> void:
	var t0 := Time.get_ticks_msec()
	var r := DiceEngine.roll("1000d100000r<100000", {"seed": 1})
	var dt := Time.get_ticks_msec() - t0
	var n := 0
	for t: Dictionary in r["terms"]:
		if t["kind"] == "dice":
			n += (t["dice"] as Array).size()
	ok(r["ok"] and bool(r["capped"]) and n == 1000 + DiceEngine.MAX_EXTRA, "reroll cap per roll (%d dice)" % n)
	ok(str(r["breakdown"]).length() < 2000, "breakdown is shortened (%d chars)" % str(r["breakdown"]).length())
	ok(str(r["breakdown"]).contains(str(DiceEngine.MAX_EXTRA)), "breakdown says the cap was hit")
	ok(dt < 1500, "huge reroll formula rolls quickly (%d ms)" % dt)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var tot := 0.0
	var any_over := false
	for i in 12:
		var e := DiceEngine.roll("1000d2!", {"rng": rng})
		tot += int(e["total"])
		any_over = any_over or (e["terms"][0]["dice"] as Array).size() > 1100
		ok(not bool(e["capped"]), "1000d2! does not hit the cap")
	ok(absf(tot / 12.0 - 3000.0) < 150.0 and any_over, "1000d2! averages ≈ 3000 (got %.0f)" % (tot / 12.0))
	var small := DiceEngine.roll("3d6!", {"seed": 2})
	ok(not bool(small["capped"]) and not str(small["breakdown"]).contains("…"), "normal rolls: no cap note")

# ---------------------------------------------------------------- 10: rules terms are no rolls

func _d20_tests_text() -> void:
	var t := "Each creature in a 60-foot Cone must make a DC 22 Strength Saving Throw. Failure: The target has Disadvantage on Strength-based D20 Tests for 1 minute."
	for r: Dictionary in DiceText.find_rolls(t, "Weakening Breath"):
		ok(r["payload"]["k"] != "damage", "no damage link on 'D20 Tests' (%s)" % [r["payload"]])
	ok(DiceText.find_rolls("a D20 Test", "").is_empty(), "'D20 Test' is not a roll")
	ok(DiceText.find_rolls("Vorteil auf W20-Proben", "").is_empty(), "German 'W20-Proben' is not a roll")
	ok(DiceText.find_rolls("its next d20 roll", "").is_empty(), "'d20 roll' is not a roll")
	var keep := DiceText.find_rolls("The target regains 2d8 + 4 Hit Points and rolls a d6.")
	ok(keep.size() == 2, "real bare dice still link (%d)" % keep.size())

# ---------------------------------------------------------------- 1: ⌘⇧D before GUI / editor handlers

class Dup extends Control:
	var dups := 0
	func _gui_input(e: InputEvent) -> void:
		var k := e as InputEventKey
		if k != null and k.pressed and k.keycode == KEY_D and (k.meta_pressed or k.ctrl_pressed):
			dups += 1          # ⌘D duplicate that ignores Shift (like campaign_view's tree handler)
			accept_event()


class DupUnhandled extends Node:
	var dups := 0
	func _unhandled_key_input(e: InputEvent) -> void:
		var k := e as InputEventKey
		if k != null and k.pressed and k.keycode == KEY_D and (k.meta_pressed or k.ctrl_pressed):
			dups += 1
			get_viewport().set_input_as_handled()


func _key(echo: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = KEY_D
	ev.pressed = true
	ev.echo = echo
	ev.meta_pressed = true
	ev.shift_pressed = true
	return ev


func _shortcut_before_gui() -> void:
	var tray := DiceTray.new()
	tray.size = Vector2(1400, 800)
	var dup := Dup.new()
	dup.focus_mode = Control.FOCUS_ALL
	dup.size = Vector2(200, 200)
	var dun := DupUnhandled.new()
	add_child(dup)
	add_child(dun)
	add_child(tray)            # added last, like app/main.gd's overlay above the views
	await _frames()
	dup.grab_focus()
	get_viewport().push_input(_key())
	await _frames()
	ok(tray.is_open(), "⌘⇧D opens the tray although a focused control handles ⌘D")
	ok(dup.dups == 0 and dun.dups == 0, "focused / unhandled ⌘D handlers do not duplicate (%d, %d)" % [dup.dups, dun.dups])
	get_viewport().push_input(_key(true))
	await _frames()
	ok(tray.is_open() and dup.dups == 0 and dun.dups == 0, "echo of ⌘⇧D is swallowed and does not toggle")
	var plain := InputEventKey.new()
	plain.keycode = KEY_D
	plain.pressed = true
	plain.meta_pressed = true
	dup.grab_focus()           # opening the tray focused its formula field
	get_viewport().push_input(plain)
	await _frames()
	ok(dup.dups == 1, "plain ⌘D still reaches the editor (%d)" % dup.dups)
	dup.release_focus()
	get_viewport().push_input(_key())
	await _frames()
	ok(not tray.is_open(), "⌘⇧D closes the tray")
	dup.queue_free()
	dun.queue_free()
	tray.queue_free()
	await _frames()

# ---------------------------------------------------------------- 4: the drawer keeps its width

func _tray_width() -> void:
	var tray := DiceTray.new()
	tray.size = Vector2(UI.s(1100), UI.s(680))
	add_child(tray)
	await _frames()
	tray.open_tray(false)
	var atk := DiceTray.roll("1d20+5", {"seed": 1, "kind": "attack", "label": "Very long attack name with many words · attack",
		"damage": ["2d6+4[Slashing]", "2d4[Fire and some very long damage type text]", "1d6[Poison]"], "open": false})
	atk["crit"] = true          # "Critical damage" + long captions
	DiceTray.hub().history_changed.emit()
	DiceTray.roll("1000d100000r<100000", {"seed": 2, "open": false})
	for i in 3:
		DiceTray.roll("8d6[fire]+4d6[necrotic]+2d8[radiant]+30", {"seed": i, "open": false})
	await _frames(6)
	var panel: PanelContainer = tray.get("_panel")
	ok(panel.size.x <= UI.s(DiceTray.W) + 1.0, "drawer stays %.0f px wide (got %.0f)" % [UI.s(DiceTray.W), panel.size.x])
	tray.queue_free()
	DiceTray.hub().clear()
	await _frames()

# ---------------------------------------------------------------- 7: tray Advantage button

func _tray_adv_button() -> void:
	var tray := DiceTray.new()
	add_child(tray)
	await _frames()
	var f: LineEdit = tray.get("_formula")
	var n := DiceTray.hub().history.size()
	f.text = "2d6+3"
	tray.call("_roll_mode", "adv")
	ok(DiceTray.hub().history.size() == n, "Advantage on a damage formula rolls nothing")
	ok(not (tray.get("_hint") as Label).text.is_empty(), "…and explains why")
	f.text = "1d20+4"
	tray.call("_roll_mode", "adv")
	ok(DiceTray.hub().history.size() == n + 1 and DiceTray.hub().history.back()["notation"] == "2d20kh1 + 4", "Advantage on 1d20+4")
	f.text = ""
	tray.call("_roll_mode", "dis")
	ok(DiceTray.hub().history.back()["notation"] == "2d20kl1", "Disadvantage on an empty field rolls a d20")
	tray.queue_free()
	await _frames()

# ---------------------------------------------------------------- 3: public rolls reach the player window

func _tv_hosting() -> void:
	DiceTray.hub().clear()
	App.set_setting("dice_visibility", "public")
	var tray := DiceTray.new()
	add_child(tray)
	await _frames()
	var note: Label = tray.get("_tv_note")
	ok(note.visible and note.text.contains("Play"), "no player display: honest note (%s)" % note.text)
	var pub := DiceTray.roll("1d20", {"seed": 1, "open": false})
	ok(not bool(pub["shown_on_tv"]), "public roll without a display is not marked as shown")
	DiceTray.show_on_tv(pub)
	ok(not bool(pub["shown_on_tv"]), "Show on TV without a display does not claim success")
	var play := get_node_or_null("/root/Play")
	var win := PlayWindow.new()
	win.visible = false
	add_child(win)
	var old: Variant = null
	if play != null:
		old = play.get("window")
		play.set("window", win)
		play.emit_signal("tv_changed")
	else:
		DiceTvOverlay.host_in(win)
	await _frames(3)
	var ovs: Array = []
	for c in win.find_children("*", "Control", true, false):
		if c is DiceTvOverlay:
			ovs.append(c)
	ok(ovs.size() == 1, "one dice overlay hosted in the player window (%d)" % ovs.size())
	ok(DiceTvOverlay.host_in(win) == ovs[0] if ovs.size() == 1 else false, "host_in is idempotent")
	var stage: Variant = win.get("_stage")
	ok(ovs.size() == 1 and stage is Control and (ovs[0] as Node).get_parent() == stage, "overlay sits on the rotating stage")
	ok(DiceTray.hub().tv_connected() and not note.visible, "display open: no warning")
	var pub2 := DiceTray.roll("2d6", {"seed": 2, "open": false, "visibility": "public"})
	ok(bool(pub2["shown_on_tv"]) and ovs.size() == 1 and (ovs[0] as DiceTvOverlay).is_showing(), "public roll animates on the player window")
	DiceTray.show_on_tv(pub)
	ok(bool(pub["shown_on_tv"]), "earlier roll can be revealed now")
	if play != null:
		play.set("window", old)
	win.queue_free()
	await _frames(3)
	if play != null:
		play.emit_signal("tv_changed")
	await _frames(3)
	ok(not DiceTray.hub().tv_connected() and note.visible, "display closed: warning again")
	App.set_setting("dice_visibility", "gm")
	tray.queue_free()
	await _frames()
