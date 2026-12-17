extends Node
## Tests for the character-sheet additions of campaign/campaign_rules.gd (design 5.11, Q2, Q3): the house rule hp_max_level
## (with its effect flag, listed like every rule), the table setting phone_sheet (off by default, stored in rules.on, never
## listed by active() / markdown()), the helpers hp_max_level(cid) / phone_sheet(cid), the rest durations and the form
## check boxes "Rule_hp_max_level" and "Setting_phone_sheet" that edit the dict.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_rules_sheet_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	I18n.setup("en")
	test_tables()
	test_defaults_and_helpers()
	test_lists()
	test_durations()
	test_form()
	I18n.setup("de")
	test_german()
	I18n.setup("en")
	print("campaign_rules_sheet_test: %d failure(s)" % failures)


func campaign(campaign_name: String, settings: Dictionary = {}) -> String:
	var c := Campaigns.create_campaign(campaign_name)
	for k: String in settings:
		c["settings"][k] = settings[k]
	Campaigns.save_campaign(c)
	return str(c["id"])


func _row(table: Array, key: String) -> Array:
	for r: Array in table:
		if str(r[0]) == key:
			return r
	return []


func test_tables() -> void:
	var r := _row(CampaignRules.RULES, "hp_max_level")
	check(not r.is_empty(), "RULES contains hp_max_level")
	eq(r.size(), 4, "hp_max_level has key, label, text, effect")
	check(not r.is_empty() and bool(r[3]), "hp_max_level works in the app (effect flag)")
	eq(str(r[1]) if not r.is_empty() else "", "Maximum hit points on level-up", "hp_max_level label")
	var t := _row(CampaignRules.TABLE_SETTINGS, "phone_sheet")
	check(not t.is_empty() and t.size() == 4, "TABLE_SETTINGS contains phone_sheet")
	check(_row(CampaignRules.RULES, "phone_sheet").is_empty(), "phone_sheet is not a house rule")
	var keys := {}
	for row: Array in CampaignRules.RULES + CampaignRules.TABLE_SETTINGS:
		check(not keys.has(str(row[0])), "unique key %s" % row[0])
		keys[str(row[0])] = true


func test_defaults_and_helpers() -> void:
	var cid := campaign("Sheets")
	check(not CampaignRules.phone_sheet(cid), "phone_sheet off by default")
	check(not CampaignRules.hp_max_level(cid), "hp_max_level off by default")
	check(not CampaignRules.phone_sheet(""), "no campaign: phone_sheet off")
	check(not CampaignRules.hp_max_level(""), "no campaign: hp_max_level off")
	check(not CampaignRules.phone_sheet("nope"), "unknown campaign: phone_sheet off")
	(CampaignRules.of(cid)["on"] as Dictionary)["phone_sheet"] = true
	check(CampaignRules.phone_sheet(cid) and CampaignRules.is_on(cid, "phone_sheet"), "phone_sheet on after set")
	(CampaignRules.of(cid)["on"] as Dictionary)["hp_max_level"] = true
	check(CampaignRules.hp_max_level(cid), "hp_max_level on after set")
	Campaigns.save_campaign(Campaigns.get_campaign(cid))
	var disk: Variant = Store.read_json(Campaigns.campaign_dir(cid).path_join("campaign.json"), {})
	check(disk is Dictionary and SheetDoc.dig(disk, ["settings", "rules", "on", "phone_sheet"]) == true, "phone_sheet saved in settings.rules.on")
	var odd := campaign("Odd", {"rules": {"on": [1], "own": "x"}})
	check(not CampaignRules.phone_sheet(odd) and not CampaignRules.hp_max_level(odd), "odd settings: both off")


func test_lists() -> void:
	var cid := campaign("Listed", {"rules": {"on": {"phone_sheet": true, "hp_max_level": true, "gritty": true}, "own": ["Pizza"]}})
	var titles: Array = CampaignRules.active(cid).map(func(r: Array) -> String: return str(r[0]))
	eq(titles, ["Slow healing (gritty rests)", "Maximum hit points on level-up", "Pizza"], "active(): the house rules without the table setting")
	var md := CampaignRules.markdown(cid)
	check(md.contains("Maximum hit points on level-up"), "markdown lists hp_max_level")
	check(not md.contains("phone") and not md.contains("Players tick"), "markdown never lists phone_sheet")
	var only := campaign("Only phones", {"rules": {"on": {"phone_sheet": true}, "own": []}})
	eq(CampaignRules.active(only), [], "only the table setting on: no house rules")
	eq(CampaignRules.markdown(only), "", "only the table setting on: empty markdown")


func test_durations() -> void:
	var plain := campaign("Plain")
	var gritty := campaign("Gritty", {"rules": {"on": {"gritty": true}, "own": []}})
	eq([CampaignRules.rest_duration(plain, false), CampaignRules.rest_duration(plain, true)], ["1 h", "8 h"], "rest durations")
	eq([CampaignRules.rest_duration(gritty, false), CampaignRules.rest_duration(gritty, true)], ["8 h", "7 days"], "gritty rest durations")
	eq(CampaignRules.rest_duration("", false), "1 h", "no campaign: standard")


func test_form() -> void:
	var rules := {"on": {}, "own": []}
	var calls := [0]
	var f := CampaignRules.form(rules, func() -> void: calls[0] += 1)
	add_child(f)
	var hp: CheckBox = f.find_child("Rule_hp_max_level", true, false)
	var ph: CheckBox = f.find_child("Setting_phone_sheet", true, false)
	check(hp != null, "form has Rule_hp_max_level")
	check(ph != null, "form has Setting_phone_sheet")
	check(f.find_child("Rule_phone_sheet", true, false) == null, "phone_sheet is not in the rule list")
	check(f.find_child("TableSettings", true, false) != null, "form has the players' phones section")
	if hp == null or ph == null:
		f.queue_free()
		return
	check(not hp.button_pressed and not ph.button_pressed, "both unchecked for an empty dict")
	ph.button_pressed = true
	check(bool((rules["on"] as Dictionary).get("phone_sheet", false)), "Setting_phone_sheet sets rules.on.phone_sheet")
	hp.button_pressed = true
	check(bool((rules["on"] as Dictionary).get("hp_max_level", false)), "Rule_hp_max_level sets rules.on.hp_max_level")
	eq(calls[0], 2, "changed() after each tick")
	ph.button_pressed = false
	check(not (rules["on"] as Dictionary).has("phone_sheet"), "unticking erases the key (absent = off)")
	eq(calls[0], 3, "changed() after unticking")
	f.queue_free()
	var pre := {"on": {"phone_sheet": true}, "own": []}
	var g := CampaignRules.form(pre, func() -> void: pass)
	var ph2: CheckBox = g.find_child("Setting_phone_sheet", true, false)
	check(ph2 != null and ph2.button_pressed, "the form shows a stored table setting")
	g.free()


func test_german() -> void:
	var gritty := campaign("Hart", {"rules": {"on": {"gritty": true}, "own": []}})
	eq(CampaignRules.rest_duration(gritty, true), "7 Tage", "German: 7 Tage")
	eq(CampaignRules.rest_duration("", false), "1 Std.", "German: 1 Std.")
	var f := CampaignRules.form({"on": {}, "own": []}, func() -> void: pass)
	var ph: CheckBox = f.find_child("Setting_phone_sheet", true, false)
	check(ph != null and ph.text == "Spieler haken ihren Bogen auf dem Handy ab", "German label of phone_sheet")
	var hp: CheckBox = f.find_child("Rule_hp_max_level", true, false)
	check(hp != null and hp.text == "Maximale Trefferpunkte beim Stufenaufstieg", "German label of hp_max_level")
	var found := false
	for l: Node in f.find_children("*", "Label", true, false):
		if (l as Label).text == "SPIELER-HANDYS":
			found = true
	check(found, "German section title Spieler-Handys")
	f.free()
