extends Node
## Conditions catalogue (conditions/): built-ins, own conditions, global + world merge, labels, rules_keys, menus, phone
## whitelist, persistence and workspace switch.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/conditions_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	_test_builtins()
	var keys := _test_custom_global()
	var wid := _test_world(keys)
	_test_rules(keys)
	_test_labels_de(keys)
	_test_menus(keys, wid)
	_test_gate()
	_test_three_pictures(wid)
	await _test_sheet_widget(keys, wid)
	await _test_play(keys, wid)
	_test_remove(keys)
	await _test_persistence(keys)
	await _test_review_b(keys, wid)
	await _test_final_gate(keys, wid)
	print("conditions_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


## The effect, the symbol at the edge and the Compendium picture are separate. A symbol stored the old way (the effect
## placed "badge") reads as the symbol; the next change of the effect or the symbol keeps both.
func _test_three_pictures(wid: String) -> void:
	var k := ConditionStore.add_custom("", "Two pictures")
	ConditionStore.set_def("", k, {"art": {"asset_id": "fx", "placement": "badge"}, "picture": {"asset_id": "card"}})
	var d := Conditions.def(k, "-")
	check(str(d["badge"]["asset_id"]) == "fx" and str(d["art"]["asset_id"]) == "" and str(d["art"]["placement"]) == "over" and str(d["picture"]["asset_id"]) == "card",
		"an effect stored at the edge reads as the symbol; the Compendium picture is its own: %s" % str(d))
	check(Conditions.badge_asset(d) == "fx" and Conditions.effect_asset(d) == "", "badge_asset / effect_asset")
	# a new effect next to the old-style symbol: both stay
	ConditionStore.set_def("", k, {"art": {"asset_id": "aura", "placement": "under"}})
	d = Conditions.def(k, "-")
	check(str(d["badge"]["asset_id"]) == "fx" and str(d["art"]["asset_id"]) == "aura" and str(d["art"]["placement"]) == "under" and not d.has("art_as_badge"),
		"an effect added to an old-style symbol: both stay, stored the new way: %s" % str(d))
	ConditionStore.set_def("", k, {"badge": {"asset_id": ""}})
	check(Conditions.badge_asset(Conditions.def(k, "-")) == "" and Conditions.effect_asset(Conditions.def(k, "-")) == "aura", "the symbol removed: the effect stays")
	# the Compendium picture as the symbol
	ConditionStore.set_def("", k, {"badge": {"use_picture": true}})
	eq(Conditions.badge_asset(Conditions.def(k, "-")), "card", "use_picture: the Compendium picture is the symbol")
	ConditionStore.set_def("", k, {"badge": {"asset_id": "own"}})
	eq(Conditions.badge_asset(Conditions.def(k, "-")), "own", "… a symbol picture of its own goes first")
	eq(Conditions.picture_of(k, "-"), "card", "picture_of: the Compendium picture")
	ConditionStore.set_def(wid, k, {"picture": {"asset_id": "card2"}})
	check(Conditions.picture_of(k, wid) == "card2" and Conditions.picture_of(k, "-") == "card", "a world has its own Compendium picture")
	ConditionStore.reset_def(wid, k)
	var old := ConditionStore.add_custom("", "Stored symbol")
	ConditionStore.set_def("", old, {"badge": {"asset_id": "sym", "opacity": 0.5}})
	var od := Conditions.def(old, "-")
	check(str(od["badge"]["asset_id"]) == "sym" and is_equal_approx(float(od["badge"]["opacity"]), 0.5) and str(od["art"]["asset_id"]) == "",
		"a stored symbol is the symbol: %s" % str(od))
	ConditionStore.set_def("", old, {"art": {"asset_id": "fx2", "placement": "under"}})
	od = Conditions.def(old, "-")
	check(str(od["art"]["asset_id"]) == "fx2" and str(od["art"]["placement"]) == "under" and str(od["badge"]["asset_id"]) == "sym", "an effect next to it: both")
	ConditionStore.set_def("", old, {"art": {"asset_id": ""}})
	check(str(Conditions.def(old, "-")["art"]["asset_id"]).is_empty(), "… and the old symbol does not come back when it is removed")
	ConditionStore.remove_custom("", k)
	ConditionStore.remove_custom("", old)


func _test_builtins() -> void:
	var all := Conditions.all("-")
	eq(all.size(), Model.CONDITIONS.size(), "only rule conditions without own ones")
	eq(Conditions.menu_keys("-"), Model.CONDITIONS, "menu keys = Model.CONDITIONS order")
	check(not bool(Conditions.def("Invisible", "-")["players"]) and not bool(Conditions.def("Charmed", "-")["players"]), "Invisible / Charmed: GM only by default")
	check(bool(Conditions.def("Prone", "-")["players"]) and bool(Conditions.def("Concentration", "-")["players"]), "others: players see them")
	var p := Conditions.def("Prone", "-")
	check(bool(p["builtin"]) and str(p["name"]) == "Prone" and str(p["art"]["asset_id"]) == "" and p["implies"] == [], "built-in def shape: %s" % str(p))
	eq(str(Conditions.def("Exhaustion 3", "-")["key"]), "Exhaustion", "exhaustion levels share the Exhaustion def")
	var u := Conditions.def("Bogus", "-")
	check(str(u["name"]) == "Bogus" and not bool(u["builtin"]) and (u["art"] as Dictionary).is_empty() and bool(u["players"]), "unknown key def")
	eq(Conditions.label("Prone"), "Prone", "en label")
	eq(Conditions.label("Exhaustion 3"), "Exhaustion 3", "en label: exhaustion level")
	eq(Conditions.label("Exhaustion"), "Exhaustion", "en label: exhaustion level 1")
	eq(Conditions.short("Prone"), "PRO", "short")
	eq(Conditions.short("Exhaustion 3"), "EX3", "short: exhaustion level")
	eq(Conditions.short("Exhaustion"), "EXH", "short: exhaustion level 1")
	for k: String in ["Prone", "Concentration", "Exhaustion 3", "Exhaustion:2", "custom:AB12cd", "custom:" + Store.new_id()]:
		check(Conditions.is_known(k), "is_known: " + k)
	for k: String in ["", "Burning", "Exhaustion 7", "Exhaustionfoo", "custom:", "custom:<script>", "<script>", "custom:a b", "prone"]:
		check(not Conditions.is_known(k), "not known: " + k)


func _test_custom_global() -> Dictionary:
	var fired: Array = []
	var cb := func(w: String) -> void: fired.append(w)
	ConditionStore.changed.connect(cb)
	var burn := ConditionStore.add_custom("", "Burning")
	check(Conditions.is_custom(burn) and burn.length() <= 40, "custom key format: " + burn)
	check(fired.has(""), "changed fired for global")
	eq(Conditions.label(burn), "Burning", "custom label = name")
	eq(Conditions.short(burn), "BUR", "custom short")
	var keys := Conditions.menu_keys("-")
	check(keys.back() == burn and keys.slice(0, Model.CONDITIONS.size()) == Model.CONDITIONS, "custom after the rule conditions")
	var d := Conditions.def(burn, "-")
	check(str(d["scope"]) == "global" and bool(d["players"]) and not bool(d["builtin"]), "custom def defaults (%s)" % str(d))
	ConditionStore.set_def("", burn, {"name": "  Ablaze  "})
	eq(Conditions.label(burn), "Ablaze", "renamed")
	ConditionStore.set_def("", "Prone", {"name": "Lying", "implies": ["Stunned"], "players": false})
	check(Conditions.label("Prone") == "Prone" and Conditions.def("Prone", "-")["implies"] == [] and not bool(Conditions.def("Prone", "-")["players"]), "built-in: name / implies ignored, players stored")
	ConditionStore.reset_def("", "Prone")
	check(bool(Conditions.def("Prone", "-")["players"]), "reset_def: back to default")
	var frozen := ConditionStore.add_custom("", "Frozen")
	ConditionStore.set_def("", frozen, {"implies": ["Restrained", "Bogus", "custom:xyz", "Restrained"]})
	eq(Conditions.def(frozen, "-")["implies"], ["Restrained"], "implies: built-in keys only, de-duplicated")
	var stone := ConditionStore.add_custom("", "Turned to salt")
	ConditionStore.set_def("", stone, {"implies": ["Petrified"]})
	var unnamed := ConditionStore.add_custom("", "   ")
	eq(Conditions.label(unnamed), "New condition", "empty name → default name")
	ConditionStore.set_def("", burn, {"art": {"asset_id": "img1", "placement": "under", "scale": 9.0, "opacity": 0.5}})
	ConditionStore.set_def("", burn, {"art": {"placement": "nowhere"}})
	var art: Dictionary = Conditions.def(burn, "-")["art"]
	check(art["asset_id"] == "img1" and art["placement"] == "under" and is_equal_approx(float(art["scale"]), Conditions.SCALE_MAX) and is_equal_approx(float(art["opacity"]), 0.5),
		"art merged per field, clamped, bad placement ignored (%s)" % str(art))
	ConditionStore.changed.disconnect(cb)
	return {"burn": burn, "frozen": frozen, "stone": stone, "unnamed": unnamed}


func _test_world(keys: Dictionary) -> String:
	var n_worlds := Wiki.worlds().size()
	check(ConditionStore.add_custom("no-such-world", "X").is_empty(), "no custom condition for a missing world")
	ConditionStore.set_def("no-such-world", "Prone", {"hidden": true})
	eq(Wiki.worlds().size(), n_worlds, "a missing world is never made")
	eq(ConditionStore.world_data("no-such-world"), ConditionStore.blank(), "missing world: blank data")
	var w := Wiki.create_world("Cond world")
	var wid := str(w["id"])
	eq(ConditionStore.world_data(wid), ConditionStore.blank(), "world without section: blank")
	check(not (Wiki.get_world(wid)["settings"] as Dictionary).has("conditions"), "reading does not add a section")
	ConditionStore.set_def(wid, "Prone", {"bogus": 1, "name": "X"})
	ConditionStore.reset_def(wid, "Prone")
	ConditionStore.remove_custom(wid, "custom:NOPE")
	check(not (Wiki.get_world(wid)["settings"] as Dictionary).has("conditions"), "no-op writes do not add a section")
	var fired: Array = []
	var cb := func(x: String) -> void: fired.append(x)
	ConditionStore.changed.connect(cb)
	var bless := ConditionStore.add_custom(wid, "Blessed")
	check(fired.has(wid), "changed fired with the world id")
	ConditionStore.changed.disconnect(cb)
	keys["bless"] = bless
	check(Conditions.menu_keys(wid).has(bless) and Conditions.menu_keys(wid).has(str(keys["burn"])), "world sees global + own")
	check(not Conditions.menu_keys("-").has(bless), "global does not see the world's own")
	eq(str(Conditions.def(bless, wid)["scope"]), "world", "world custom scope")
	ConditionStore.set_def(wid, "Prone", {"hidden": true})
	check(not Conditions.menu_keys(wid).has("Prone") and Conditions.menu_keys("-").has("Prone"), "world hides Prone, global keeps it")
	check(Conditions.all(wid, true).any(func(d: Dictionary) -> bool: return d["key"] == "Prone"), "all(with_hidden) lists hidden ones")
	check(Conditions.chip_keys(["Prone", "Exhaustion 3"], wid).has("Prone"), "chip_keys: a carried hidden condition stays")
	ConditionStore.set_def(wid, str(keys["burn"]), {"art": {"asset_id": "img2"}, "players": false})
	var a: Dictionary = Conditions.def(str(keys["burn"]), wid)["art"]
	check(a["asset_id"] == "img2" and a["placement"] == "under" and is_equal_approx(float(a["opacity"]), 0.5), "world override merges per field over global (%s)" % str(a))
	check(not bool(Conditions.def(str(keys["burn"]), wid)["players"]) and bool(Conditions.def(str(keys["burn"]), "-")["players"]), "world players override")
	ConditionStore.set_def(wid, str(keys["burn"]), {"name": "Feuer"})   # i18n-ok
	eq(Conditions.label(str(keys["burn"]), wid), "Feuer", "world renames a global custom")   # i18n-ok
	ConditionStore.reset_def(wid, str(keys["burn"]))
	check(Conditions.def(str(keys["burn"]), wid)["art"]["asset_id"] == "img1" and Conditions.label(str(keys["burn"]), wid) == "Ablaze", "reset_def(world) → global def")
	var stored: Dictionary = (Wiki.get_world(wid)["settings"] as Dictionary).get("conditions", {})
	check((stored.get("custom", []) as Array).any(func(e: Dictionary) -> bool: return e["key"] == bless) and (stored["defs"] as Dictionary).has("Prone"),
		"world.settings.conditions persisted (%s)" % str(stored))
	# active world: "" lookups follow it
	Conditions.active_world = wid
	check(Conditions.menu_keys().has(bless) and Conditions.label(bless) == "Blessed", "active world used for \"\"")
	Conditions.active_world = ""
	check(not Conditions.menu_keys().has(bless), "no active world → global only")
	eq(Conditions.label(bless), "Unknown condition", "custom of another world: unknown label without its world")
	# a foreign write into the world json is seen (Wiki.save_world → changed)
	var fired2: Array = []
	var cb2 := func(x: String) -> void: fired2.append(x)
	ConditionStore.changed.connect(cb2)
	var ww := Wiki.get_world(wid)
	(ww["settings"]["conditions"]["custom"] as Array).append({"key": "custom:FOREIGN1", "name": "Foreign"})
	Wiki.save_world(ww)
	check(fired2.has(wid) and Conditions.label("custom:FOREIGN1", wid) == "Foreign", "foreign write to the world is picked up")
	ConditionStore.changed.disconnect(cb2)
	return wid


func _test_rules(keys: Dictionary) -> void:
	var frozen := str(keys["frozen"])
	var stone := str(keys["stone"])
	var burn := str(keys["burn"])
	eq(Conditions.rules_keys(["Prone", frozen, "Restrained", burn, "Exhaustion 2", stone], "-"), ["Prone", "Restrained", "Exhaustion 2", "Petrified"], "rules_keys: implies expanded, plain customs dropped")
	eq(Conditions.rules_keys([burn], "-"), [], "a custom without implies is inert")
	var ce := SaveBonus.condition_effect([frozen], "dex")
	check(ce["mode"] == "dis" and ce["reason"] == "Restrained", "save: Frozen counts as Restrained (%s)" % str(ce))
	var ce2 := SaveBonus.condition_effect([stone], "str")
	check(bool(ce2["auto_fail"]) and ce2["reason"] == "Petrified", "save: auto-fail through implies")
	check(not bool(SaveBonus.condition_effect([burn], "dex")["auto_fail"]) and SaveBonus.condition_effect([burn], "dex")["mode"] == "", "save: inert custom")
	check(bool(SaveBonus.condition_effect(["Paralyzed"], "dex")["auto_fail"]) and int(SaveBonus.condition_effect(["Exhaustion:2"], "dex")["penalty"]) == -4, "save: built-ins unchanged")
	var tok := {"kind": "monster", "disposition": "hostile", "hp": 5, "hp_max": 5, "conditions": [stone]}
	check(not CampaignRules._fights(tok), "flanking: Incapacitated via implies does not fight")
	tok["conditions"] = [burn]
	check(CampaignRules._fights(tok), "flanking: inert custom fights")
	# Incapacitated family through implies switches off Danger Sense
	var barb := {"id": "c_barbarian", "name": "Barbarian", "class_name": "Barbarian", "level": 2, "abilities": {"str": 10, "dex": 14, "con": 10, "int": 10, "wis": 10, "cha": 10}}
	var free := SaveBonus.detail(barb, "dex", [])
	var down := SaveBonus.detail(barb, "dex", [stone])
	check(free["mode"] == "adv" and down["mode"] == "", "detail: implied Petrified counts as Incapacitated (Danger Sense off: %s / %s)" % [free.get("mode"), down.get("mode")])


func _test_labels_de(keys: Dictionary) -> void:
	var poisoned := ConditionStore.add_custom("", "Poisoned")   # a user name that equals a translatable key
	I18n.setup("de")
	eq(Conditions.label("Prone"), "Liegend", "de label")   # i18n-ok
	eq(Conditions.label("Exhaustion 3"), I18n.t("Exhaustion %d") % 3, "de label: exhaustion level")
	eq(Conditions.short("Prone"), "LIE", "de short")
	eq(Conditions.short("Exhaustion 3"), I18n.t("Exhaustion").left(2).to_upper() + "3", "de short: exhaustion level")
	eq(Conditions.label(str(keys["burn"])), "Ablaze", "de: custom name untouched")
	eq(Conditions.label(poisoned), "Poisoned", "de: custom name never translated")
	eq(PlayPanel.condition_label(poisoned), "Poisoned", "de: PlayPanel label of a custom")
	eq(PeopleUtil.condition_label(poisoned), "Poisoned", "de: PeopleUtil label of a custom")
	eq(PlayPanel.condition_label("Poisoned"), "Vergiftet", "de: PlayPanel label of a built-in")
	eq(str(Conditions.def("Prone", "-")["name"]), "Liegend", "de: def name of a built-in")   # i18n-ok
	I18n.setup("en")
	ConditionStore.remove_custom("", poisoned)


func _test_menus(keys: Dictionary, wid: String) -> void:
	var burn := str(keys["burn"])
	var order := PlayActionMenu.condition_order([])
	check(order.slice(0, PlayActionMenu.QUICK_CONDITIONS.size()) == Array(PlayActionMenu.QUICK_CONDITIONS) and order.has(burn), "action menu: quick first, custom listed")
	ConditionStore.set_def("", "Deafened", {"hidden": true})
	check(not PlayActionMenu.condition_order([]).has("Deafened") and PlayActionMenu.condition_order(["Deafened"]).has("Deafened"), "action menu: hidden only when carried")
	ConditionStore.reset_def("", "Deafened")
	var c := PlayInitiative.combatant("Gob", "monster")
	c["conditions"] = ["Exhaustion 2"]
	var chips := PlayInitiativePanel._chip_keys(c)
	check(chips.has(burn) and chips.has("Exhaustion") and not chips.has("Exhaustion 2"), "initiative chips: custom + one exhaustion chip")
	var rc := RemoteApi._conditions()
	check(rc.any(func(e: Dictionary) -> bool: return e["key"] == burn and e["label"] == "Ablaze"), "phone chip list carries custom key + name")
	check(rc.size() == Conditions.menu_keys().size(), "phone chips = menu keys")
	eq(PlayPanel.condition_label(burn), "Ablaze", "PlayPanel label")
	eq(PeopleUtil.condition_label(str(keys["bless"]), wid), "Blessed", "PeopleUtil label with a world")


## Gate A2: patches with nothing valid write nothing; damaged lists give no junk chips; long own names are cut on chips.
func _test_gate() -> void:
	ConditionStore.set_def("", "Blinded", {"art": {"placement": "bogus", "scale": "big"}})
	check(not (ConditionStore.global_data()["defs"] as Dictionary).has("Blinded"), "gate: an art patch with nothing valid writes no override")
	var w2 := Wiki.create_world("Gate world")
	ConditionStore.set_def(str(w2["id"]), "Prone", {"art": {"opacity": "x"}})
	check(not (Wiki.get_world(str(w2["id"]))["settings"] as Dictionary).has("conditions"), "gate: invalid art patch adds no world section")
	check(not Conditions.chip_keys([null, "", "Prone"], "-").has("<null>"), "gate: a null entry gives no chip")
	var long_name := "A very long own condition name that goes on and on"
	var lk := ConditionStore.add_custom("", long_name)
	eq(Conditions.label(lk, "-"), long_name, "gate: the full name is kept")
	var cut := Conditions.chip_text(Conditions.label(lk, "-"))
	check(cut.length() == Conditions.CHIP_MAX and cut.ends_with("…"), "gate: chip text cut (%s)" % cut)
	eq(Conditions.chip_text("Prone"), "Prone", "gate: short labels unchanged")
	var c := PlayInitiative.combatant("Gob", "monster")
	var panel := PlayInitiativePanel.new()
	var det: Control = panel._details(c) if panel.has_method("_details") else null
	if det != null:
		var found := false
		for b: Node in det.find_children("*", "Button", true, false):
			if (b as Button).tooltip_text == long_name:
				found = true
				check((b as Button).text == cut, "gate: initiative chip shows the cut name")
		check(found, "gate: initiative chip for the long custom")
		det.free()
	panel.free()
	ConditionStore.remove_custom("", lk)


func _test_sheet_widget(keys: Dictionary, wid: String) -> void:
	var c := Campaigns.create_campaign("Cond campaign")
	c["world_id"] = wid
	var ch := Model.character("Cora")
	ch["conditions"] = ["Prone", "custom:GONE1234"]
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := SheetSession.open(str(ch["id"]))
	var host := VBoxContainer.new()
	add_child(host)
	var wd := SheetWidgets.make("conditions", {"w": "conditions"}, s, "edit")
	host.add_child(wd)
	await frames(2)
	var flow := wd.find_child("Chips", true, false)
	var names: Array = []
	for b: Node in flow.get_children():
		names.append((b as Button).text)
	check(names.has("Ablaze") and names.has("Blessed"), "sheet chips: global + world customs (%s)" % str(names))
	check(names.has("Prone"), "sheet: hidden Prone stays because Cora carries it")
	check(names.has("Unknown condition"), "sheet: a carried unknown custom stays switchable")
	var bless_chip := wd.find_child("Cond_" + str(keys["bless"]).replace(":", "_"), true, false) as Button
	check(bless_chip != null, "custom chip node")
	if bless_chip != null:
		bless_chip.button_pressed = true
		check((s.doc.get("conditions", []) as Array).has(str(keys["bless"])), "custom chip writes its key")
	var n_before := flow.get_child_count()
	var extra := ConditionStore.add_custom(wid, "Hasted")
	await frames(2)
	flow = wd.find_child("Chips", true, false)
	check(flow.get_child_count() == n_before + 1, "sheet chips rebuilt when the catalogue changes")
	ConditionStore.remove_custom(wid, extra)
	host.queue_free()
	s.flush()


func _test_play(keys: Dictionary, wid: String) -> void:
	var c := Campaigns.create_campaign("Cond play")
	c["world_id"] = wid
	var ada := Model.character("Ada")
	ada["hp"] = 20
	ada["hp_max"] = 20
	Campaigns.save_character(ada)
	(c["character_ids"] as Array).append(ada["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item: Dictionary = Library.create_item("map", "Cond map", {"doc": Model.map("Cond map", 1000, 800)})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Fight")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	check(Play.is_running(), "scene runs")
	eq(Conditions.active_world, wid, "Play sets the active world")
	var ini := Play.initiative
	var boss := PlayInitiative.combatant("Boss", "monster")
	boss["hp"] = 30
	boss["hp_max"] = 30
	ini.add(boss)
	var burn := str(keys["burn"])
	var bless := str(keys["bless"])
	check(RemoteApi.gm_command("init.cond", {"id": boss["id"], "cond": burn})["ok"] and ini.has_condition(str(boss["id"]), burn), "phone: custom condition accepted")
	check(RemoteApi.gm_command("init.cond", {"id": boss["id"], "cond": bless})["ok"] and ini.has_condition(str(boss["id"]), bless), "phone: world custom accepted")
	for junk: String in ["custom:<b>", "Burning", "Exhaustion 3", "custom:", "x".repeat(60)]:
		check(not RemoteApi.gm_command("init.cond", {"id": boss["id"], "cond": junk})["ok"], "phone: junk refused: " + junk.left(20))
	check(RemoteApi.gm_command("init.cond", {"id": boss["id"], "cond": "Prone"})["ok"], "phone: built-in still accepted")
	var row: Dictionary = (RemoteApi._gm_initiative()["combatants"] as Array).filter(func(r: Dictionary) -> bool: return r["id"] == boss["id"])[0]
	check((row["cond_on"] as Array).has(burn) and (row["cond_labels"] as Array).has("Ablaze") and (row["cond_labels"] as Array).has("Blessed"), "GM phone row: custom on + labels (%s)" % str(row["cond_labels"]))
	# Concentration: a sheet's list entry + the flag → once
	var tk := Model.token("Conny")
	tk["id"] = "tok-conc"
	tk["pos"] = [200.0, 200.0]
	Play.add_token(tk)
	var pc := ini.add_character({"id": "conc-pc", "name": "Conny", "conditions": ["Concentration"]}, 10.0)
	pc["token_id"] = "tok-conc"
	ini.set_concentration(str(pc["id"]), true)
	eq(Play.token_conditions("tok-conc").count("Concentration"), 1, "token_conditions: Concentration once")
	# sheet → combatant: a condition set on the sheet while the character fights must survive the next initiative change
	var cmb := ini.add_character(Campaigns.get_character(str(ada["id"])), 12.0)
	check(not cmb.is_empty(), "Ada fights")
	var live: Dictionary = Campaigns.get_character(str(ada["id"]))
	live["conditions"] = ["Blinded"]
	Campaigns.save_character(live)
	ini.damage(str(boss["id"]), 1)
	var after: Array = Campaigns.get_character(str(ada["id"])).get("conditions", [])
	print("CONDITIONS sheet->combatant: sheet now %s, combatant %s" % [str(after), str(ini.find(str(cmb["id"]))["conditions"])])
	check(after.has("Blinded"), "sheet condition survives an initiative change (sheet → combatant)")
	Play.stop()
	await frames()
	eq(Conditions.active_world, "", "stopping Play clears the active world")


func _test_remove(keys: Dictionary) -> void:
	var burn := str(keys["burn"])
	ConditionStore.remove_custom("", burn)
	check(not Conditions.menu_keys("-").has(burn), "removed custom leaves the menus")
	check(not Conditions.all("-", true).any(func(d: Dictionary) -> bool: return d["key"] == burn), "removed custom never listed")
	eq(Conditions.label(burn), "Ablaze", "removed custom keeps its name (tombstone)")
	check(Conditions.is_known(burn) and bool(Conditions.def(burn, "-")["removed"]), "removed custom still known, flagged removed")
	check(Conditions.chip_keys([burn], "-").has(burn), "a carried removed custom stays switchable")
	eq(Conditions.label("custom:NEVERSEEN"), "Unknown condition", "never-seen custom label")
	ConditionStore.set_def("", burn, {"players": false})
	check(bool(Conditions.def(burn, "-")["removed"]), "set_def on a removed custom does not revive it")
	check(not Conditions.menu_keys("-").has(burn), "still not in the menus")


func _test_persistence(keys: Dictionary) -> void:
	var path := ConditionStore.path()
	check(FileAccess.file_exists(path), "global file written: " + path)
	var disk: Variant = Store.read_json(path, {})
	check(disk is Dictionary and int(disk.get("version", 0)) == 1 and (disk["custom"] as Array).any(func(e: Dictionary) -> bool: return e["key"] == keys["frozen"]), "global file content")
	var home := App.workspace
	var fired: Array = []
	var cb := func(w: String) -> void: fired.append(w)
	ConditionStore.changed.connect(cb)
	App.set_workspace(home + "-cond-other")
	check(fired.has(""), "workspace switch: changed fired")
	check(not Conditions.menu_keys("-").has(str(keys["frozen"])) and Conditions.menu_keys("-") == Model.CONDITIONS, "other workspace: only rule conditions")
	App.set_workspace(home)
	check(Conditions.menu_keys("-").has(str(keys["frozen"])), "back: own conditions loaded from disk")
	eq(Conditions.def(str(keys["frozen"]), "-")["implies"], ["Restrained"], "back: implies kept")
	ConditionStore.changed.disconnect(cb)
	_remove_tree(home + "-cond-other")
	await frames()


## Removes the test's second workspace folder (only that one).
func _remove_tree(p: String) -> void:
	if not p.ends_with("-cond-other") or not DirAccess.dir_exists_absolute(p):
		return
	for d in DirAccess.get_directories_at(p):
		_remove_tree_any(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


func _remove_tree_any(p: String) -> void:
	for d in DirAccess.get_directories_at(p):
		_remove_tree_any(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


# ================================================================ review fix B

## "Unknown condition" has its own German word (the scene editor's trigger text keeps "Bedingung"); phones label a
## character's world conditions without a running scene; phones get library pictures with their blend.
func _test_review_b(keys: Dictionary, wid: String) -> void:
	I18n.setup("de")
	eq(Conditions.label("custom:NEVERSEEN"), "Unbekannter Zustand", "review B: de label of an unknown own condition")
	eq(I18n.t("Unknown condition"), "Unbekannte Bedingung", "review B: the scene editor's trigger text keeps its own German")
	I18n.setup("en")
	eq(Conditions.label("custom:NEVERSEEN"), "Unknown condition", "review B: en label (context suffix stripped)")
	# a character of a campaign of the world that has the own condition "Blessed"; no scene runs
	var bless := str(keys["bless"])
	check(not Play.is_running() and Conditions.active_world.is_empty(), "review B: no scene runs")
	var camp := Campaigns.create_campaign("Review B", wid)
	var ch := Model.character("Ada")
	ch["conditions"] = [bless, "Prone", "Exhaustion 3"]
	Campaigns.save_character(ch)
	camp["character_ids"] = [str(ch["id"])]
	Campaigns.save_campaign(camp)
	eq(RemoteApi.condition_world(str(ch["id"])), wid, "review B: the character's condition world")
	var v := RemoteApi.character_view(Campaigns.get_character(str(ch["id"])))
	var labels: Array = (v["conditions"] as Array).map(func(c: Dictionary) -> String: return str(c["label"]))
	eq(labels, ["Blessed", "Prone", "Exhaustion 3"], "review B: phone labels use the character's world")
	var lone := Model.character("Loner")
	Campaigns.save_character(lone)
	eq(RemoteApi.condition_world(str(lone["id"])), "-", "review B: no campaign → global only")
	# phones: a library picture with a blend comes blended
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 1, 0))
	for y in range(12, 20):
		for x in range(12, 20):
			img.set_pixel(x, y, Color(1, 0.5, 0))
	var dir := App.cache_dir("conditions_test")
	img.save_png(dir.path_join("keyed.png"))
	var pid := str(Library.import_file(dir.path_join("keyed.png"), {"category": "portrait"}).get("id", ""))
	var media := RemoteMedia.new()
	add_child(media)
	var got: Array = []
	media.get_image(pid, 32, func(b: PackedByteArray, _m: String) -> void: got.append(b))
	await _until(func() -> bool: return got.size() == 1)
	var plain := Image.new()
	check(got.size() == 1 and plain.load_webp_from_buffer(got[0]) == OK and plain.get_pixel(1, 1).a > 0.9, "review B: phone picture without blend: opaque green")
	Library.set_blend(pid, {"mode": "key", "color": "#00ff00", "tolerance": 0.2, "softness": 0.1})
	media.get_image(pid, 32, func(b: PackedByteArray, _m: String) -> void: got.append(b))
	await _until(func() -> bool: return got.size() == 2)
	var keyed := Image.new()
	check(got.size() == 2 and keyed.load_webp_from_buffer(got[1]) == OK and keyed.get_pixel(1, 1).a < 0.1 and keyed.get_pixel(16, 16).a > 0.9,
		"review B: phone picture with the blend baked (green gone, centre kept)")
	media.queue_free()


func _until(cond: Callable, sec: float = 20.0) -> void:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until and not cond.call():
		await get_tree().process_frame


## Final gate: the party table labels with the character's world; ConditionStore.restore_play_world; package imports
## settle art_src (PkgWorld.settle_token_art) so a shipped picture is never replaced or blanked.
func _test_final_gate(keys: Dictionary, wid: String) -> void:
	var bless := str(keys["bless"])
	check(not Play.is_running(), "final: no scene runs")
	var camp: Dictionary = {}
	for c: Dictionary in Campaigns.list_campaigns():
		if str(c["name"]) == "Review B":
			camp = c
	check(not camp.is_empty(), "final: the review B campaign exists")
	# the party table of the wiki's party page (WikiParty; it replaced the people view's party panel)
	var table := WikiParty.table(str(camp.get("id", "")), "", wid)
	add_child(table)
	await frames(1)
	var texts: Array = []
	for l: Node in table.find_children("*", "Label", true, false):
		texts.append((l as Label).text)
	check(texts.any(func(x: String) -> bool: return x.contains("Blessed")), "final: party table shows the world's own condition by name")
	check(not texts.any(func(x: String) -> bool: return x.contains("Unknown condition")), "final: party table has no 'Unknown condition'")
	var ids: Array = camp.get("character_ids", [])
	if not ids.is_empty():
		eq(str(WikiParty.values(Campaigns.get_character(str(ids[0])), str(camp["id"]))["conditions"]), "Blessed, Prone, Exhaustion 3",
			"final: party table conditions in the character's world")
	table.queue_free()
	# restore_play_world: an editor's world is given back; without Play that is none
	ConditionStore.set_active_world(wid)
	eq(Conditions.active_world, wid, "final: an editor's world is active")
	ConditionStore.restore_play_world()
	eq(Conditions.active_world, "", "final: restore_play_world without Play → no world")
	eq([Conditions.label(bless), Conditions.label(bless, wid)], ["Unknown condition", "Blessed"], "final: labels follow the restored world")
	# settle_token_art
	var npc := NpcStore.create("Final Mira", {"token_asset": "fin-tok"})
	var toks: Array = [
		{"name": "cmp", "compendium_id": "no-such-monster-final", "asset_id": "shipped", "art_src": "shipped"},
		{"name": "npc", "npc_id": str(npc["id"]), "asset_id": "fin-tok", "art_src": "old-id"},
		{"name": "npc-other", "npc_id": str(npc["id"]), "asset_id": "other", "art_src": "other"},
		{"name": "plain", "asset_id": "pic", "art_src": "zzz"},
		{"name": "empty", "compendium_id": "x", "asset_id": "", "art_src": "zzz"},
		{"name": "own", "npc_id": str(npc["id"]), "asset_id": "mine", "art_own": true, "art_src": "mine"},
		{"name": "old", "npc_id": str(npc["id"]), "asset_id": "older"},
	]
	var doc := {"levels": {"a": {"add": {"tokens": toks}}}}
	PkgWorld.settle_token_art(doc)
	var by := {}
	for t: Dictionary in toks:
		by[t["name"]] = t
	check(bool(by["cmp"].get("art_own", false)) and not by["cmp"].has("art_src"), "final: compendium token without local art keeps its shipped picture (%s)" % str(by["cmp"]))
	eq(str(by["cmp"]["asset_id"]), "shipped", "final: shipped picture kept")
	check(str(by["npc"].get("art_src", "")) == "fin-tok" and not by["npc"].has("art_own"), "final: a token with its source's picture follows (%s)" % str(by["npc"]))
	check(bool(by["npc-other"].get("art_own", false)) and not by["npc-other"].has("art_src"), "final: a picture the source does not give is own")
	check(not by["plain"].has("art_src") and not by["plain"].has("art_own"), "final: a token without a source loses only art_src")
	check(not by["empty"].has("art_src") and not by["empty"].has("art_own"), "final: no picture → no art_src")
	check(bool(by["own"]["art_own"]) and not by["own"].has("art_src"), "final: art_own stays, art_src dropped")
	check(not by["old"].has("art_src") and not by["old"].has("art_own"), "final: an old token (no art_src) is left to TokenArt's old-token rule")
	check(not TokenArt.resolve_token(by["cmp"]) and str(by["cmp"]["asset_id"]) == "shipped", "final: re-resolving keeps the shipped picture")
