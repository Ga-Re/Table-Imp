extends Node
## Review fix C (token art package, Play side):
##   A  a sheet HP edit survives a sheet condition tick (the combatant follows the sheet's HP)
##   B  "Concentration" is the combatant's flag: a sheet entry becomes the flag, Play switches it off (sheet follows),
##      damage asks for the check, going down ends it, old saved states are normalised
##   C  condition chips / the initiative summary show own names as typed (no auto-translate)
##   D  "Replace image" + undo / redo restore the round crop and art_own
##   E  the quick bar's animation switch reaches the TV's level view (GM peek)
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/play_review_c_test.gd

var failures := 0
var pv: Control
var _lid := ""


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
	MapAssets.register_texture("rc_portrait", ImageTexture.create_from_image(Image.create(80, 120, false, Image.FORMAT_RGBA8)))
	MapAssets.register_texture("rc_new", ImageTexture.create_from_image(Image.create(64, 64, false, Image.FORMAT_RGBA8)))
	var c := Campaigns.create_campaign("Review C")
	var ada := Model.character("Ada")
	ada["hp"] = 20
	ada["hp_max"] = 20
	ada["portrait_asset"] = "rc_portrait"
	ada["token_crop"] = {"x": 0.5, "y": 0.4, "zoom": 1.0}
	Campaigns.save_character(ada)
	(c["character_ids"] as Array).append(ada["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var doc := Model.map("M", 1200, 1000)
	doc["fog"]["enabled"] = false
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Upper")
	_lid = str(up["id"])
	var item: Dictionary = Library.create_item("map", "M", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Fight")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	pv = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 860)
	add_child(pv)
	await frames(3)
	check(Play.has_map(), "scene running")

	await _test_a_hp(str(ada["id"]))
	await _test_b_concentration(str(ada["id"]))
	await _test_c_names()
	await _test_d_replace_undo(str(ada["id"]))
	await _test_e_tv_level_anim()

	Play.stop()
	await frames(2)
	pv.queue_free()
	MapAssets.unregister("rc_portrait")
	MapAssets.unregister("rc_new")
	print("play_review_c_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _test_a_hp(chid: String) -> void:
	var ini := Play.initiative
	var live: Dictionary = Campaigns.get_character(chid)
	var cmb := ini.add_character(live, 12.0)
	var cid := str(cmb["id"])
	live["hp"] = 7
	Campaigns.save_character(live)
	eq(Store.i(ini.find(cid)["hp"]), 7, "A the combatant follows the sheet's HP")
	live = Campaigns.get_character(chid)
	live["conditions"] = ["Prone"]
	Campaigns.save_character(live)
	eq(Store.i(Campaigns.get_character(chid)["hp"]), 7, "A a sheet condition tick keeps the sheet's HP")
	eq(ini.find(cid)["conditions"], ["Prone"], "A the condition reaches the combatant")
	# healed on the sheet from 0 and Unconscious unticked: the combatant follows both
	ini.damage(cid, 50)
	check(Store.i(Campaigns.get_character(chid)["hp"]) == 0 and (Campaigns.get_character(chid)["conditions"] as Array).has("Unconscious"), "A down: the sheet shows 0 HP + Unconscious")
	live = Campaigns.get_character(chid)
	live["hp"] = 5
	live["hp_temp"] = 3
	live["conditions"] = ["Prone"]
	Campaigns.save_character(live)
	var c2 := ini.find(cid)
	check(Store.i(c2["hp"]) == 5 and Store.i(c2["hp_temp"]) == 3 and not (c2["conditions"] as Array).has("Unconscious"), "A heal on the sheet: combatant 5 HP (+3), not Unconscious")
	eq(Store.i(Campaigns.get_character(chid)["hp"]), 5, "A … and the sheet stays at 5")
	ini.remove(cid)
	live = Campaigns.get_character(chid)
	live["conditions"] = []
	live["hp"] = 20
	live["hp_temp"] = 0
	Campaigns.save_character(live)
	await frames(1)


func _test_b_concentration(chid: String) -> void:
	var ini := Play.initiative
	var live: Dictionary = Campaigns.get_character(chid)
	var tk := Play.token_from_character(live)
	tk["id"] = "tok-ada"
	tk["pos"] = [200.0, 200.0]
	Play.add_token(tk)
	var cmb := ini.add_character(live, 12.0)
	var cid := str(cmb["id"])
	cmb["token_id"] = "tok-ada"
	ini.changed.emit()
	# the player ticks Concentration on the sheet
	live = Campaigns.get_character(chid)
	live["conditions"] = ["Concentration", "Prone"]
	Campaigns.save_character(live)
	var c := ini.find(cid)
	check(bool(c["concentration"]) and not (c["conditions"] as Array).has("Concentration"), "B a sheet entry becomes the flag (%s)" % str(c["conditions"]))
	eq(Play.token_conditions("tok-ada").count("Concentration"), 1, "B shown once on the token")
	check((Campaigns.get_character(chid)["conditions"] as Array).has("Concentration"), "B the sheet keeps its chip on")
	# the GM switches it off in Play: really off, and the sheet follows
	check(not Play.token_toggle_condition("tok-ada", "Concentration"), "B GM toggle -> off")
	check(not Play.token_conditions("tok-ada").has("Concentration") and not bool(ini.find(cid)["concentration"]), "B off on the token and the combatant")
	check(not (Campaigns.get_character(chid)["conditions"] as Array).has("Concentration"), "B the sheet chip goes off too")
	check((Campaigns.get_character(chid)["conditions"] as Array).has("Prone"), "B other sheet conditions stay")
	check(Play.token_toggle_condition("tok-ada", "Concentration"), "B GM toggle -> on")
	check((Campaigns.get_character(chid)["conditions"] as Array).has("Concentration"), "B the sheet chip comes on")
	# damage asks for the check; going down ends it (sheet too)
	var res := ini.damage(cid, 4)
	eq(Store.i(res.get("concentration_dc", 0)), 10, "B damage -> concentration check DC 10")
	ini.damage(cid, 100)
	check(not bool(ini.find(cid)["concentration"]) and not (Campaigns.get_character(chid)["conditions"] as Array).has("Concentration"), "B down ends concentration (sheet too)")
	# the mirror does not churn: no change -> the sheet is not rewritten in another order
	live = Campaigns.get_character(chid)
	live["hp"] = 10
	live["conditions"] = ["Concentration", "Prone"]
	Campaigns.save_character(live)
	ini.changed.emit()
	eq(Campaigns.get_character(chid)["conditions"], ["Concentration", "Prone"], "B the sheet's order is kept when nothing changed")
	ini.remove(cid)
	Play.remove_token("tok-ada")
	live = Campaigns.get_character(chid)
	live["conditions"] = []
	live["hp"] = 20
	Campaigns.save_character(live)
	# an older saved state with the entry in the list
	var other := PlayInitiative.new()
	var old := PlayInitiative.combatant("Old", "pc")
	old["conditions"] = ["Concentration", "Blinded"]
	other.from_dict({"round": 1, "turn": 0, "combatants": [old]})
	var oc: Dictionary = other.combatants[0]
	check(bool(oc["concentration"]) and oc["conditions"] == ["Blinded"], "B old saved state: entry -> flag")
	check(not other.toggle_condition(str(oc["id"]), "Concentration") and not bool(oc["concentration"]), "B … and it can be switched off")
	await frames(1)


func _test_c_names() -> void:
	var own := ConditionStore.add_custom("", "Flying")
	var t := Model.token("Bat")
	t["id"] = "tok-bat"
	t["kind"] = "monster"
	t["pos"] = [400.0, 300.0]
	t["conditions"] = [own]
	Play.add_token(t)
	await frames(1)
	var menu: PlayActionMenu = pv.call("action_menu")
	menu.open_item("token", "tok-bat", Vector2(400, 300), Vector2(500, 400))
	await frames(1)
	var hit: Array = []
	for b: Node in menu.find_children("*", "Button", true, false):
		if (b as Button).tooltip_text == "Flying":
			hit.append(b)
	check(not hit.is_empty(), "C token menu has the own condition's chip")
	for b: Button in hit:
		eq(b.auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "C token menu chip: own name not auto-translated")
	menu.close()
	var c := PlayInitiative.combatant("Bat", "monster")
	c["conditions"] = [own]
	var panel := PlayInitiativePanel.new()
	var det: Control = panel._details(c)
	var chip_ok := false
	for b: Node in det.find_children("*", "Button", true, false):
		if (b as Button).tooltip_text == "Flying":
			chip_ok = (b as Button).auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED
	check(chip_ok, "C initiative chip: own name not auto-translated")
	det.free()
	var row: Control = panel._row(c, false)
	var lab_ok := false
	for l: Node in row.find_children("*", "Label", true, false):
		if (l as Label).text == "Flying":
			lab_ok = (l as Label).auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED
	check(lab_ok, "C initiative summary: own name not auto-translated")
	row.free()
	panel.free()
	Play.remove_token("tok-bat")
	ConditionStore.remove_custom("", own)
	await frames(1)


func _test_d_replace_undo(chid: String) -> void:
	var t := Play.token_from_character(Campaigns.get_character(chid))
	t["id"] = "tok-rep"
	t["pos"] = [600.0, 600.0]
	Play.add_token(t)
	await frames(1)
	var crop: Variant = (t.get("art_crop", {}) as Dictionary).duplicate(true)
	check(str(t["asset_id"]) == "rc_portrait" and not (crop as Dictionary).is_empty() and not t.has("art_own"), "D token = round crop of the portrait, follows its character")
	check(Play.items.replace_asset("token", "tok-rep", "rc_new", LibReplace.FOOTPRINT), "D Replace image")
	t = Play.find_token("tok-rep")
	check(str(t["asset_id"]) == "rc_new" and not t.has("art_crop") and bool(t.get("art_own", false)), "D replaced: own picture, no crop")
	check(Play.items.undo(), "D undo")
	t = Play.find_token("tok-rep")
	check(str(t["asset_id"]) == "rc_portrait" and t.get("art_crop") == crop and not t.has("art_own"), "D undo: portrait + crop back, follows its source again (%s)" % str(t))
	eq(str(t.get("art_src", "")), "rc_portrait", "D undo: art_src back (final gate), so re-resolving may replace the picture again")
	var n := Play.get_view().get_token_node("tok-rep")
	check(n != null and n.is_cropped(), "D undo: the map shows the round crop again")
	check(Play.items.redo(), "D redo")
	t = Play.find_token("tok-rep")
	check(str(t["asset_id"]) == "rc_new" and not t.has("art_crop") and bool(t.get("art_own", false)), "D redo: own picture again")
	Play.remove_token("tok-rep")
	await frames(1)


func _test_e_tv_level_anim() -> void:
	pv.call("set_animations", false)
	check(not Play.get_view().animations_enabled, "E animations off on the GM view")
	check(Play.tv_level.start(_lid), "E TV level view (peek) started")
	check(Play.tv_level.is_active() and not Play.tv_level.view.animations_enabled, "E the TV level view starts with animations off")
	pv.call("set_animations", true)
	check(Play.tv_level.view.animations_enabled, "E switching on reaches the TV level view")
	pv.call("set_animations", false)
	check(not Play.tv_level.view.animations_enabled, "E switching off reaches the TV level view")
	pv.call("set_animations", true)
	Play.tv_level.stop()
	await frames(1)
