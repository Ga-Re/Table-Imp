extends Node
## Tests for sheets/rest (design 5.12, 5.8, 4.4, Q4): the rest dialog's calendar check box (off on open, hidden without a
## campaign and with the calendar module off, labelled with the rest length incl. gritty rests), the short rest (spent hit
## dice heal roll + CON each, typed or rolled, live preview, calendar untouched unless ticked), the long rest per edition
## (HP, hit dice, slots, resources, exhaustion with/without food in 2014, death saves erased; summary lines), the calendar
## advanced by 60 / 480 / gritty 480 minutes only when ticked, and the "rests" widget opening the dialog.
## Real 5E 2024 and 2014 rules packages installed into the scratch workspace.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_rest_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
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


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	test_calendar_checkbox()
	test_short_rest()
	test_short_rest_rolled()
	test_calendar_advance()
	test_long_rest_2024()
	test_long_rest_2014()
	await test_widget()
	test_german()
	I18n.setup("en")
	print("sheet_rest_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

## A saved character with the helper on; returns its id.
func character(rs: RuleSet, cls: String, level: int, char_name: String) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}), "set_abilities")
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}), "add_level %s %d" % [cls, i + 1])
	Campaigns.save_character(doc)
	return str(doc["id"])


func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s" % [what, str(r.get("error", ""))])
	return r["doc"]


## A campaign holding these characters.
func campaign(campaign_name: String, ids: Array, settings: Dictionary = {}, calendar: bool = true) -> String:
	var c := Campaigns.create_campaign(campaign_name)
	for k: String in settings:
		c["settings"][k] = settings[k]
	for id: Variant in ids:
		(c["character_ids"] as Array).append(str(id))
	if not calendar:
		CampaignSettings.set_module(c, "calendar", false)
	Campaigns.save_campaign(c)
	return str(c["id"])


func session_of(id: String) -> SheetSession:
	var s := SheetSession.open(id)
	check(s != null, "session opens")
	return s


## The dialog content inside the tree (a SpinBox reports value changes only there).
func mk(s: SheetSession, long: bool) -> RestDialog:
	var d := RestDialog.make(s, long)
	add_child(d)
	return d


func con_of(s: SheetSession) -> int:
	return SheetActions.ability_mod(s.derived, "con")

# ---------------------------------------------------------------- tests

func test_calendar_checkbox() -> void:
	var with_cal := character(rs24, "fighter", 2, "Cal")
	var cid := campaign("With calendar", [with_cal])
	var s := session_of(with_cal)
	eq(s.campaign_id(), cid, "the character's campaign")
	for long: bool in [false, true]:
		var d := mk(s, long)
		check(d.calendar_check != null, "check box built")
		check(d.calendar_check.visible, "shown with a campaign calendar (long=%s)" % long)
		check(not d.calendar_check.button_pressed, "unchecked on open (long=%s)" % long)
		d.free()
	var d1 := mk(s, false)
	check(d1.calendar_check.text.contains("(1 h)"), "short rest label: 1 h (%s)" % d1.calendar_check.text)
	eq(d1.calendar_check.tooltip_text, CampaignRules.rest_label(cid, false), "tooltip: the calendar's rest label")
	d1.free()
	var d2 := mk(s, true)
	check(d2.calendar_check.text.contains("(8 h)"), "long rest label: 8 h (%s)" % d2.calendar_check.text)
	d2.free()
	# ticked once, the next dialog starts unticked again
	var d3 := mk(s, false)
	d3.calendar_check.button_pressed = true
	d3.free()
	var d4 := mk(s, false)
	check(not d4.calendar_check.button_pressed, "the tick is not remembered")
	d4.free()
	# no campaign
	var lone := character(rs24, "fighter", 1, "Lone")
	var sl := session_of(lone)
	eq(sl.campaign_id(), "", "no campaign")
	var d5 := mk(sl, false)
	check(not d5.calendar_check.visible, "hidden without a campaign")
	d5.free()
	# calendar module off
	var off := character(rs24, "fighter", 1, "Off")
	var cid_off := campaign("No calendar", [off], {}, false)
	check(not CampaignSettings.module_on(cid_off, "calendar"), "calendar module off")
	var so := session_of(off)
	var d6 := mk(so, true)
	check(not d6.calendar_check.visible, "hidden with the calendar module off")
	d6.calendar_check.button_pressed = true      # even a forced tick on a hidden box never moves the calendar
	var t := CampaignCalendar.now(cid_off)
	check(bool(d6.apply()["ok"]), "long rest without the calendar")
	eq(CampaignCalendar.now(cid_off), t, "hidden check box: calendar untouched")
	d6.free()
	# gritty rests
	var grit := character(rs24, "fighter", 1, "Grit")
	var cg := campaign("Gritty", [grit], {"rules": {"on": {"gritty": true}, "own": []}})
	var sg := session_of(grit)
	var d7 := mk(sg, false)
	check(d7.calendar_check.text.contains("(8 h)"), "gritty short rest label: 8 h")
	eq(d7.calendar_check.tooltip_text, CampaignRules.rest_label(cg, false), "gritty tooltip")
	d7.free()
	var d8 := mk(sg, true)
	check(d8.calendar_check.text.contains("(7 days)"), "gritty long rest label: 7 days")
	d8.free()


func test_short_rest() -> void:
	var id := character(rs24, "fighter", 3, "Short")
	var cid := campaign("Short rests", [id])
	var s := session_of(id)
	var con := con_of(s)
	s.doc["hp"] = 4
	s.edited(["hp"])
	var t := CampaignCalendar.now(cid)
	var d := mk(s, false)
	check(d.spend_spins.has("d10"), "a fighter spends d10")
	if not d.spend_spins.has("d10"):
		d.free()
		return
	var sp: SpinBox = d.spend_spins["d10"]
	eq(int(sp.max_value), 3, "up to three d10 left")
	eq(d.preview.text, "No hit dice spent.", "preview without spent dice")
	sp.value = 2
	eq((d.roll_spins["d10"] as Array).size(), 2, "two value fields for two spent dice")
	(d.roll_spins["d10"][0] as SpinBox).value = 7
	eq(int(d.healing()["missing"]), 1, "one die still without a value")
	check(d.preview.text.contains("not rolled yet"), "preview names the missing die")
	(d.roll_spins["d10"][1] as SpinBox).value = 3
	var heal := maxi(0, 7 + con) + maxi(0, 3 + con)
	eq(int(d.healing()["hp"]), heal, "live preview: roll + CON per die")
	check(d.preview.text.contains(str(heal)), "preview shows the healing (%s)" % d.preview.text)
	eq(d.choice(), {"spend": {"d10": 2}, "rolls": {"d10": [7, 3]}}, "the dialog's choice")
	var r := d.apply()
	check(bool(r["ok"]), "short rest taken")
	eq(int(s.doc["hp"]), mini(int(s.doc["hp_max"]), 4 + heal), "short rest heals roll + CON each")
	eq(int(s.doc["sheet"]["hit_dice_spent"]["d10"]), 2, "two d10 spent")
	check(not bool(r["calendar"]), "the calendar was not advanced")
	eq(CampaignCalendar.now(cid), t, "unticked short rest: calendar untouched")
	check(s.can_undo(), "the rest is one undo step")
	d.free()
	# fewer dice left now: the next dialog offers only one
	var d2 := mk(s, false)
	eq(int((d2.spend_spins["d10"] as SpinBox).max_value), 1, "one d10 left")
	d2.free()
	# no hit dice to spend: the rest still works (resources)
	var free := CharBuild.new_doc("Free", "", "free", false)
	Campaigns.save_character(free)
	var sf := session_of(str(free["id"]))
	var df := mk(sf, false)
	check(df.spend_spins.is_empty(), "no hit dice without classes")
	check(bool(df.apply()["ok"]), "a short rest without hit dice works")
	df.free()


func test_short_rest_rolled() -> void:
	var id := character(rs24, "fighter", 2, "Roller")
	var s := session_of(id)
	var con := con_of(s)
	s.doc["hp"] = 1
	s.edited(["hp"])
	var d := mk(s, false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	d.use_rng(rng)
	(d.spend_spins["d10"] as SpinBox).value = 2
	var got := d.roll_missing("d10")
	eq(got.size(), 2, "the Roll button rolls both dice")
	for v: int in got:
		check(v >= 1 and v <= 10, "a d10 roll is 1..10 (%d)" % v)
	var expect := 0
	for v: int in got:
		expect += maxi(0, v + con)
	eq(int(d.healing()["hp"]), expect, "rolled values feed the preview")
	eq(d.roll_missing("d10").size(), 0, "nothing left to roll")
	(d.spend_spins["d10"] as SpinBox).value = 1
	eq((d.roll_spins["d10"] as Array).size(), 1, "spending fewer dice drops a value field")
	var r := d.apply()
	check(bool(r["ok"]), "rolled short rest taken")
	eq(int(s.doc["hp"]), mini(int(s.doc["hp_max"]), 1 + maxi(0, got[0] + con)), "heals the rolled die + CON")
	d.free()
	# dice without a value are rolled when the rest is taken
	var d2 := mk(s, false)
	d2.use_rng(rng)
	(d2.spend_spins["d10"] as SpinBox).value = 1
	var before := int(s.doc["sheet"]["hit_dice_spent"]["d10"])
	check(bool(d2.apply()["ok"]), "missing values are rolled on apply")
	eq(int(s.doc["sheet"]["hit_dice_spent"]["d10"]), before + 1, "the die was spent")
	d2.free()


func test_calendar_advance() -> void:
	var a := character(rs24, "fighter", 2, "Tick")
	var cid := campaign("Ticks", [a])
	var s := session_of(a)
	s.doc["hp"] = 2
	s.edited(["hp"])
	var t := CampaignCalendar.now(cid)
	var d := mk(s, false)
	(d.spend_spins["d10"] as SpinBox).value = 1
	(d.roll_spins["d10"][0] as SpinBox).value = 5
	d.calendar_check.button_pressed = true
	var r := d.apply()
	check(bool(r["ok"]) and bool(r["calendar"]), "ticked short rest")
	eq(CampaignCalendar.now(cid) - t, 60, "ticked short rest: +60 minutes")
	eq(int(s.doc["sheet"]["hit_dice_spent"]["d10"]), 1, "ticked short rest still applies the rest")
	d.free()
	t = CampaignCalendar.now(cid)
	var dl := mk(s, true)
	dl.calendar_check.button_pressed = true
	check(bool(dl.apply()["ok"]), "ticked long rest")
	eq(CampaignCalendar.now(cid) - t, 480, "ticked long rest: +480 minutes")
	eq(int(s.doc["hp"]), int(s.doc["hp_max"]), "ticked long rest still applies the rest")
	dl.free()
	t = CampaignCalendar.now(cid)
	var du := mk(s, true)
	var ru := du.apply()
	check(bool(ru["ok"]) and not bool(ru["calendar"]), "unticked long rest")
	eq(CampaignCalendar.now(cid), t, "unticked long rest: calendar untouched")
	du.free()
	# gritty: the short rest takes 8 hours
	var g := character(rs24, "fighter", 1, "Gritty")
	var cg := campaign("Gritty ticks", [g], {"rules": {"on": {"gritty": true}, "own": []}})
	var sg := session_of(g)
	t = CampaignCalendar.now(cg)
	var dg := mk(sg, false)
	dg.calendar_check.button_pressed = true
	check(bool(dg.apply()["ok"]), "gritty ticked short rest")
	eq(CampaignCalendar.now(cg) - t, 480, "gritty ticked short rest: +480 minutes")
	dg.free()
	# a refused rest never moves the calendar
	var dr := mk(s, false)
	dr.calendar_check.button_pressed = true
	(dr.spend_spins["d10"] as SpinBox).value = 1
	(dr.roll_spins["d10"][0] as SpinBox).value = 4
	s.doc["sheet"]["hit_dice_spent"] = {"d10": 2}     # spent meanwhile, the dialog not told yet
	t = CampaignCalendar.now(cid)
	var rr := dr.apply()
	check(not bool(rr["ok"]) and not bool(rr["calendar"]), "a refused rest reports the error")
	check(not str(rr.get("error", "")).is_empty(), "the refusal has a message")
	eq(CampaignCalendar.now(cid), t, "a refused rest leaves the calendar alone")
	# once the session tells the dialog, it follows: no die left to spend
	s.edited([])
	eq(int((dr.spend_spins["d10"] as SpinBox).max_value), 0, "the dialog follows session changes")
	eq((dr.roll_spins["d10"] as Array).size(), 0, "no value field without a die left")
	dr.free()


func test_long_rest_2024() -> void:
	var id := character(rs24, "paladin", 2, "Pal")
	var s := session_of(id)
	var r0 := s.act("use_slot", {"level": 1, "delta": 1})
	check(bool(r0["ok"]), "a slot used")
	s.doc["hp"] = 0
	s.doc["hp_temp"] = 3
	s.doc["death_saves"] = {"success": 1, "fail": 2}
	s.doc["sheet"]["hit_dice_spent"] = {"d10": 2}
	s.doc["conditions"] = ["Exhaustion 2"]
	s.edited([])
	var d := mk(s, true)
	check(d.food_check == null, "2024 never asks for food")
	var lines := d.summary_lines()
	var text := "\n".join(lines)
	check(text.contains("Hit points: 0 → %d" % int(s.doc["hp_max"])), "summary: hit points (%s)" % text)
	check(text.contains("Hit dice: 2 of 2"), "summary: every hit die back (2024)")
	check(text.contains("Spell slots: 1"), "summary: one slot back")
	check(text.contains("Exhaustion: 2 → 1"), "summary: exhaustion −1")
	check(text.contains("death saving throws end"), "summary: death saves end")
	check(text.contains("Temporary hit points end"), "summary: temporary HP end")
	var r := d.apply()
	check(bool(r["ok"]), "long rest taken")
	eq(int(s.doc["hp"]), int(s.doc["hp_max"]), "long rest: HP to the maximum")
	eq(int(s.doc["hp_temp"]), 0, "long rest: temporary HP gone")
	check(not (s.doc["sheet"]["hit_dice_spent"] as Dictionary).has("d10"), "2024: every hit die back")
	check((s.doc["sheet"]["slots_used"] as Dictionary).is_empty(), "long rest: slots back")
	check(not s.doc.has("death_saves"), "long rest erases death_saves")
	eq(PeopleUtil.exhaustion_level(s.doc["conditions"]), 1, "long rest: exhaustion −1")
	d.free()
	var d2 := mk(s, true)
	var after := d2.summary_lines()
	check(not "\n".join(after).contains("Hit points"), "after the rest nothing about hit points")
	d2.free()


func test_long_rest_2014() -> void:
	var id := character(rs14, "fighter", 4, "Old")
	var s := session_of(id)
	s.doc["sheet"]["hit_dice_spent"] = {"d10": 4}
	s.doc["conditions"] = ["Exhaustion 2"]
	s.edited([])
	var d := mk(s, true)
	check(d.food_check != null and d.food_check.button_pressed, "2014 with exhaustion: food and drink asked, ticked")
	check("\n".join(d.summary_lines()).contains("Hit dice: 2 of 4"), "summary: half the hit dice back (2014)")
	d.food_check.button_pressed = false
	check("\n".join(d.summary_lines()).contains("stays at 2"), "summary: no food, exhaustion stays")
	check(bool(d.apply()["ok"]), "2014 long rest without food")
	eq(int(s.doc["sheet"]["hit_dice_spent"]["d10"]), 2, "2014: half the hit dice back (2 of 4)")
	eq(PeopleUtil.exhaustion_level(s.doc["conditions"]), 2, "2014: no food, exhaustion stays")
	d.free()
	var d2 := mk(s, true)
	check(bool(d2.apply()["ok"]), "2014 long rest with food")
	eq(PeopleUtil.exhaustion_level(s.doc["conditions"]), 1, "2014: with food exhaustion −1")
	check(not (s.doc["sheet"]["hit_dice_spent"] as Dictionary).has("d10"), "2014: the rest of the hit dice back")
	d2.free()
	var d3 := mk(s, true)
	check(d3.food_check != null, "still exhausted: food asked")
	d3.free()


func test_widget() -> void:
	var id := character(rs24, "fighter", 1, "Widget")
	var s := session_of(id)
	check(SheetWidgets.available("rests"), "the rests widget script is there")
	var w := SheetWidgets.make("rests", {"w": "rests"}, s, "play")
	check(not w.has_meta("sheet_missing"), "not the placeholder")
	add_child(w)
	await frames()
	var b_short: Button = w.hook("_rest_short")
	var b_long: Button = w.hook("_rest_long")
	check(b_short != null and b_long != null, "both buttons")
	if b_short == null or b_long == null:
		w.queue_free()
		return
	check(not b_short.disabled and not b_long.disabled, "enabled while editable")
	b_short.pressed.emit()
	await frames()
	var dlg: RestDialog = w.hook("_rest_dialog")
	check(dlg != null and not dlg.long, "Short rest opens the short rest dialog")
	check(dlg != null and dlg.dialog != null and dlg.dialog.is_inside_tree() and dlg.dialog.visible, "the dialog is shown")
	if dlg != null and dlg.dialog != null:
		dlg.dialog.queue_free()
	await frames()
	b_long.pressed.emit()
	await frames()
	dlg = w.hook("_rest_dialog")
	check(dlg != null and dlg.long, "Long rest opens the long rest dialog")
	if dlg != null and dlg.dialog != null:
		check(dlg.dialog.title == CampaignRules.rest_label("", true), "dialog title: the rest label")
		dlg.dialog.queue_free()
	await frames()
	w.queue_free()
	var pv := SheetWidgets.make("rests", {"w": "rests"}, s, "preview")
	add_child(pv)
	var pb: Button = pv.hook("_rest_short")
	check(pb != null and pb.disabled, "preview: disabled")
	check((pv as Object).call("open_rest", false) == null, "preview: no dialog")
	pv.queue_free()
	await frames()


func test_german() -> void:
	I18n.setup("de")
	var id := character(rs24, "fighter", 1, "Deutsch")
	campaign("Deutsch", [id])
	var s := session_of(id)
	var d := mk(s, false)
	eq(d.calendar_check.text, "Kampagnenkalender vorrücken (1 Std.)", "German check box")
	d.free()
	var dl := mk(s, true)
	eq(dl.calendar_check.text, "Kampagnenkalender vorrücken (8 Std.)", "German check box (long)")
	dl.free()
