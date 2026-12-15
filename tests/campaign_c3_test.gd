extends Node
## Units, currency with purses, house rules (campaigns stage C3).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_c3_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	for c in Campaigns.list_campaigns():
		Campaigns.delete_campaign(str(c["id"]))
	test_units()
	test_money()
	test_purses()
	test_generators()
	test_rules()
	test_flanking()
	await test_ui()
	await test_play()
	print("campaign_c3_test: %d failure(s)" % failures)


func campaign(name: String, settings: Dictionary = {}) -> String:
	var c := Campaigns.create_campaign(name)
	for k: String in settings:
		c["settings"][k] = settings[k]
	Campaigns.save_campaign(c)
	return str(c["id"])


func test_units() -> void:
	var cid := campaign("Units")
	eq(CampaignUnits.feet(cid, 30.0), "30 ft", "off: as before")
	eq(CampaignUnits.text("", 6, "30 ft", "map"), "30 ft", "no campaign: as before")
	cid = campaign("Goblins", {"units": {"on": true, "count": 0.5, "one": "goblin", "many": "goblins", "show": {"map": {"gm": "both", "players": "own"}, "sheet": {"gm": "original"}}}})
	eq(CampaignUnits.text(cid, 6, "30 ft", "map"), "3 goblins (30 ft)", "GM: both")
	eq(CampaignUnits.text(cid, 6, "30 ft", "map", true), "3 goblins", "players: own unit only")
	eq(CampaignUnits.text(cid, 1, "5 ft", "map", true), "½ goblin", "half a goblin")
	eq(CampaignUnits.text(cid, 5, "25 ft", "map", true), "2½ goblins", "two and a half")
	eq(CampaignUnits.text(cid, 0, "0 ft", "map", true), "0 goblins", "nothing")
	eq(CampaignUnits.feet(cid, 30), "30 ft", "sheet for the GM: original")
	eq(CampaignUnits.feet(cid, 30, true), "3 goblins (30 ft)", "sheet for players: missing setting = both")
	eq([CampaignUnits.number(1.3), CampaignUnits.number(2.97), CampaignUnits.number(0.25)], ["1.3", "3", "¼"], "numbers")


func test_money() -> void:
	var std := CampaignMoney.preset_coins("standard")
	var own := CampaignMoney.preset_coins("gulden")
	eq(CampaignMoney.text(own, 1250), "12 gl 50 ct", "12 gold 5 silver in guilders and cents")
	eq(CampaignMoney.text(own, 0), "0 ct", "nothing")
	var p := {"gp": 1, "sp": 2, "cp": 5}
	check(not CampaignMoney.pay(std, p, 200), "not enough money")
	eq(p, {"gp": 1, "sp": 2, "cp": 5}, "nothing is taken then")
	check(CampaignMoney.pay(std, p, 30), "pays with change")
	eq(CampaignMoney.worth(std, p), 95.0, "exactly the price is gone")
	for seed_i in 300:
		var r := RandomNumberGenerator.new()
		r.seed = seed_i
		var list := std if seed_i % 2 == 0 else own
		var q := {}
		for c: Dictionary in list:
			q[c["id"]] = r.randi_range(0, 6)
		var have := CampaignMoney.worth(list, q)
		var cost := float(r.randi_range(0, 900))
		var ok := CampaignMoney.pay(list, q, cost)
		if ok != (cost <= have) or absf(CampaignMoney.worth(list, q) - (have - cost if ok else have)) > 0.001 or q.values().any(func(n: Variant) -> bool: return int(n) < 0):
			check(false, "pay: seed %d (%s of %s → %s)" % [seed_i, cost, have, q])
			break
	eq(CampaignMoney.exchange({"gp": 3, "sp": 4, "pp": 1}, std, own), {"guilder": 13, "cent": 40}, "exchange into other coins")
	eq(CampaignMoney.exchange({"gp": 3, "ep": 2}, std, std.filter(func(c: Dictionary) -> bool: return c["id"] != "ep")), {"gp": 4}, "coins that stay keep their number")
	eq(CampaignMoney.coins_of({"preset": "custom", "coins": [3, {"id": "x", "value": 0}]}).size(), 5, "a currency without usable coins = standard")


func test_purses() -> void:
	var cid := campaign("Purses")
	var c := Campaigns.get_campaign(cid)
	for n: String in ["Ada", "Bo", "Cy"]:
		var ch := Model.character(n)
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
	var gone := Model.character("Retired")
	gone["status"] = "retired"
	Campaigns.save_character(gone)
	(c["character_ids"] as Array).append(gone["id"])
	CampaignMoney.give(CampaignMoney.coins(cid), CampaignMoney.party_purse(cid), 1000)
	var each := CampaignMoney.share_out(cid)
	eq(each, 333.0, "10 gold for three: 3 gold 3 silver 3 copper each")
	var list := CampaignMoney.coins(cid)
	eq(CampaignMoney.worth(list, CampaignMoney.party_purse(cid)), 1.0, "the rest stays in the party purse")
	var ada: Dictionary = Campaigns.characters_of_campaign(cid).filter(func(x: Dictionary) -> bool: return x["name"] == "Ada")[0]
	eq(CampaignMoney.worth(list, CampaignMoney.character_purse(ada, cid)), 333.0, "Ada has her share")
	check(not Campaigns.get_character(str(gone["id"]))["purses"].has(cid), "retired characters get nothing")
	CampaignMoney.set_currency(c, {"preset": "gulden", "coins": []})
	eq(CampaignMoney.purse_text(CampaignMoney.coins(cid), CampaignMoney.character_purse(Campaigns.get_character(str(ada["id"])), cid)), "3 gl 33 ct", "new currency: purses are exchanged")
	Campaigns.reload()
	eq(CampaignMoney.purse_text(CampaignMoney.coins(cid), CampaignMoney.character_purse(Campaigns.get_character(str(ada["id"])), cid)), "3 gl 33 ct", "saved")
	eq(CampaignOps.duplicate_campaign(Campaigns.get_campaign(cid))["purse"], {}, "copy: the money is not doubled")


func test_generators() -> void:
	var cid := campaign("Loot", {"currency": {"preset": "gulden"}})
	GenActions.set_campaign("")
	eq(GenEngine.price(250), "2 gp 5 sp", "no campaign: standard coins")
	GenActions.set_campaign(cid)
	eq(GenEngine.price(250), "2 gl 50 ct", "prices in the campaign's currency")
	var r := GenEngine.treasure({"mode": "hoard", "tier": "t1"}, 5)
	var coins := GenEngine.get_field(r, "coins")
	check(str(coins["text"]).contains("gl") and not str(coins["text"]).contains("gp"), "treasure in guilders (%s)" % coins["text"])
	check(GenActions.to_purse(r, cid), "coins go into the party purse")
	check(absf(CampaignMoney.worth(CampaignMoney.coins(cid), CampaignMoney.party_purse(cid)) - GenEngine.coins_gp(coins["data"]["coins"]) * 100.0) < 1.0, "with the same worth")
	check(not GenActions.to_purse(GenEngine.rumour(), cid), "a rumour has no coins")
	GenActions.set_campaign("")


func test_rules() -> void:
	var cid := campaign("Rules", {"rules": {"on": {"gritty": true, "rations": true, "ammo": true}, "own": ["Pizza gives inspiration", "  "]}})
	eq(CampaignRules.active(cid).map(func(r: Array) -> String: return r[0]), ["Count ammunition", "Count rations", "Slow healing (gritty rests)", "Pizza gives inspiration"], "active rules")
	var c := Campaigns.get_campaign(cid)
	var a := Model.character("Full")
	a["rations"] = 10
	var b := Model.character("Hungry")
	b["rations"] = 1
	for ch: Dictionary in [a, b]:
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var t := CampaignCalendar.now(cid)
	CampaignCalendar.short_rest(cid)
	eq(CampaignCalendar.now(cid) - t, 480, "gritty: short rest = 8 h")
	eq(Store.i(a["rations"]), 10, "same day: nothing is eaten")
	CampaignCalendar.long_rest(cid)
	eq(CampaignCalendar.now(cid) - t, 480 + 7 * 1440, "gritty: long rest = 7 days")
	eq([Store.i(a["rations"]), Store.i(b["rations"])], [3, 0], "a ration per day, never below zero")
	CampaignCalendar.set_now(cid, CampaignCalendar.now(cid) + 5 * 1440)
	CampaignCalendar.advance(cid, -1440)
	eq(Store.i(a["rations"]), 3, "setting the date or going back eats nothing")
	var plain := campaign("Plain")
	CampaignCalendar.long_rest(plain)
	eq(CampaignRules.rest_minutes(plain, true), 480, "without the rule: 8 hours")
	var odd := campaign("Odd", {"rules": {"on": [1], "own": "x"}, "units": 5, "currency": []})
	eq([CampaignRules.active(odd), CampaignUnits.feet(odd, 30), CampaignMoney.coins(odd).size()], [[], "30 ft", 5], "odd settings in the file are ignored")


func tok(id: String, x: float, y: float, side: String, size: float = 1.0) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["pos"] = [x * 100.0, y * 100.0]
	t["size"] = size
	t["disposition"] = side
	return t


func test_flanking() -> void:
	var f := func(list: Array) -> Array:
		var k := CampaignRules.flanked(list, 100.0).keys()
		k.sort()
		return k
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 5, "friendly"), tok("b", 6, 5, "friendly")]), ["o"], "left and right")
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 4, "friendly"), tok("b", 6, 6, "friendly")]), ["o"], "corner to corner")
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 5, "friendly"), tok("b", 5, 6, "friendly")]), [], "around the corner is not opposite")
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 5, "friendly"), tok("b", 7, 5, "friendly")]), [], "too far away")
	eq(f.call([tok("a", 5, 5, "friendly"), tok("o", 5, 4, "hostile"), tok("p", 5, 6, "hostile")]), ["a"], "heroes can be flanked too")
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 5, "friendly"), tok("b", 6, 5, "neutral")]), [], "neutral tokens do not count")
	eq(f.call([tok("big", 5.5, 5.5, "hostile", 2), tok("a", 4, 5, "friendly"), tok("b", 7, 6, "friendly")]), ["big"], "large creature")
	var down := tok("b", 6, 5, "friendly")
	down["hp_max"] = 10
	eq(f.call([tok("o", 5, 5, "hostile"), tok("a", 4, 5, "friendly"), down]), [], "someone at 0 HP does not flank")


func test_ui() -> void:
	var w := CampaignWizard.open(self, func(_o: Dictionary) -> void: pass)
	await frames()
	w._name.text = "Wizard"
	w._name.text_changed.emit("Wizard")
	w.go(2)
	(w._pages[2].find_children("*", "CheckBox", true, false)[0] as CheckBox).button_pressed = true
	var preset: OptionButton = w.find_child("CurrencyPreset", true, false)
	UI.option_select(preset, "custom")
	preset.item_selected.emit(preset.selected)
	w.go(3)
	(w.find_child("Rule_flanking", true, false) as CheckBox).button_pressed = true
	var opts := w.options()
	w._close()
	var c := CampaignOps.create_campaign("Wizard", opts)
	var cid := str(c["id"])
	eq([CampaignUnits.feet(cid, 5), CampaignRules.is_on(cid, "flanking"), CampaignMoney.coins(cid).size()], ["½ Goblin (5 ft)", true, 3], "wizard → campaign")
	var view := CampaignView.new()
	view.size = Vector2(1200, 760)
	add_child(view)
	await frames()
	view.open({"campaign_id": cid, "tab": "settings"})
	await frames()
	var p := view.detail_panel() as CampaignDetailPanel
	(p.find_child("Rule_rations", true, false) as CheckBox).button_pressed = true
	check(CampaignRules.is_on(cid, "rations"), "settings tab: rule")
	var own: TextEdit = p.find_child("OwnRules", true, false)
	own.text = "One\n\nTwo"
	own.text_changed.emit()
	eq(CampaignRules.of(cid)["own"], ["One", "Two"], "settings tab: own rules")
	check(p._purse.change(500.0) and not p._purse.change(-900.0), "party purse: receive, not enough to pay")
	view.flush()
	var disk: Dictionary = Store.read_json(Campaigns.campaign_dir(cid).path_join("campaign.json"), {})
	check((disk["settings"]["rules"]["on"] as Dictionary).has("rations") and not (disk["purse"] as Dictionary).is_empty(), "settings tab: saved")
	view.queue_free()
	var ch := Model.character("Sheet")
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var sheet: Control = load("res://people/character_sheet.gd").new()
	sheet.size = Vector2(700, 700)
	add_child(sheet)
	sheet.call("edit", str(ch["id"]))
	await frames()
	var eds := sheet.find_children("*", "PurseEditor", true, false)
	eq(eds.size(), 1, "character sheet: one purse")
	(eds[0] as PurseEditor).change(123.0)
	sheet.call("flush")
	eq(CampaignMoney.worth(CampaignMoney.coins(cid), (Campaigns.get_character(str(ch["id"]))["purses"] as Dictionary)[cid]), 123.0, "character sheet: money is saved")
	sheet.queue_free()
	await frames()


func test_play() -> void:
	var cid := campaign("Play", {"rules": {"on": {"ammo": true, "flanking": true}}, "units": {"on": true, "count": 0.5, "one": "goblin", "many": "goblins", "combat_original": true, "tv_measure": true}})
	var c := Campaigns.get_campaign(cid)
	var ch := Model.character("Archer")
	ch["ammo"] = 2
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Field")
	Play.start_scene(sc)
	await frames()
	eq(CampaignUnits.text(cid, 2, "10 ft", "map"), "1 goblin (10 ft)", "play: own unit outside combat")
	Play.initiative.add({"name": "Orc", "init": 12})
	eq(CampaignUnits.text(cid, 2, "10 ft", "map"), "10 ft", "play: original in combat")
	check(PlayPanel.stat_block_md("", "", str(ch["id"])).contains("**Ammunition** 2"), "play: ammunition in the stat block")
	eq(RemoteApi.character_view(ch)["speed_text"], "30 ft", "phone: original in combat")
	Play.initiative.clear()
	eq(RemoteApi.character_view(ch)["speed_text"], "3 goblins (30 ft)", "phone: own unit")
	Play.stop()
	await frames()
