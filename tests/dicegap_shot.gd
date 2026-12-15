extends Node
## Visual driver for dicegap (wave 8) at the minimum window (1100×680): the save target picker (party, then
## combatants in a running Play scene), the save group card, the TV save card, the covered-TV note under a
## blackout, and the hint / cards of the new notation.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-dicegap/en/ tools/shot.sh dashboard /tmp/dmc-shots-w8-dicegap/en/last.png 4 '{}' res://tests/dicegap_shot.gd
## (German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.)

const BREATH := "Fire Breath (Recharge 5–6). The drake exhales fire in a 15-foot cone. Each creature in that area must make a DC 15 Dexterity saving throw, taking 35 (10d6) fire damage on a failed save, or half as much damage on a successful one."

var OUT := "/tmp/dmc-shots-w8-dicegap/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10, vp: Viewport = null) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var v := vp if vp != null else get_tree().root
	var img := v.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func _char(name: String, cls: String, ab: Dictionary, lvl: int = 5) -> Dictionary:
	var c := Model.character(name)
	c["class_name"] = cls
	c["level"] = lvl
	c["abilities"] = ab
	Campaigns.save_character(c)
	return c


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	App.set_setting("dice_visibility", "gm")
	DiceTray.hub().clear()
	# ---- party + a custom enemy
	var camp: Dictionary = Campaigns.create_campaign("Ember Road")
	var a := _char("Aria Vell", "Rogue", {"str": 10, "dex": 18, "con": 12, "int": 14, "wis": 10, "cha": 8})
	var b := _char("Borin Ashfist", "Fighter", {"str": 17, "dex": 10, "con": 16, "int": 8, "wis": 12, "cha": 10})
	var c := _char("Cel Morrow", "Wizard", {"str": 8, "dex": 14, "con": 13, "int": 18, "wis": 12, "cha": 10})
	camp["character_ids"] = [a["id"], b["id"], c["id"]]
	Campaigns.save_campaign(camp)
	var drake := Model.creature("Ash Drake")
	drake["cr"] = "5"
	drake["abilities"] = {"str": 18, "dex": 12, "con": 17, "int": 6, "wis": 11, "cha": 9}
	drake["saves"] = "Dex +4, Con +6"
	drake["actions"] = [{"name": "Fire Breath (Recharge 5–6)", "desc": BREATH, "kind": "action"}]
	var item: Dictionary = Library.create_item("creature", "Ash Drake", {"category": "creature"})
	Library.save_doc(str(item["id"]), drake)
	var goblin := Model.creature("Goblin Scout")
	goblin["cr"] = "1/4"
	goblin["abilities"] = {"str": 8, "dex": 14, "con": 10, "int": 10, "wis": 8, "cha": 8}
	goblin["saves"] = ""
	var gitem: Dictionary = Library.create_item("creature", "Goblin Scout", {"category": "creature"})
	Library.save_doc(str(gitem["id"]), goblin)
	App.navigate("dashboard", {})
	await frames(10)
	var save_p: Dictionary = {}
	for r: Dictionary in DiceText.find_rolls(BREATH, "Fire Breath (Recharge 5–6)", "Ash Drake"):
		if r["payload"]["k"] == "save":
			save_p = r["payload"]
	var tray := DiceTray.instance()
	if tray == null:
		print("DRIVER FAIL: no tray")
		return
	# 1: picker with the party (outside Play)
	DiceTray.ask_save(save_p, {})
	await snap("1_save_picker_party", 30)
	# 2: a running Play scene with combatants (one hidden, one paralyzed)
	var sess: Dictionary = Campaigns.create_session(camp["id"], "Session 3")
	sess["status"] = "running"
	Campaigns.save_session(sess)
	var scene: Dictionary = Campaigns.create_scene(camp["id"], sess["id"], "Ash Pit")
	Play.start_scene(scene)
	await frames(10)
	Play.add_party_to_initiative(true)
	var e1 := Model.encounter_entry("Ash Drake")
	e1["creature_id"] = item["id"]
	Play.initiative.add_encounter_entry(e1)
	var e2 := Model.encounter_entry("Goblin Scout")
	e2["creature_id"] = gitem["id"]
	e2["count"] = 2
	var gobs := Play.initiative.add_encounter_entry(e2)
	gobs[0]["conditions"] = ["Paralyzed"]
	gobs[1]["hidden"] = true
	for cm: Dictionary in Play.initiative.combatants:
		if cm["character_id"] == b["id"]:
			cm["conditions"] = ["Restrained"]
	App.navigate("play", {})
	await frames(10)
	tray.open_tray(false)
	DiceTray.ask_save(save_p, {})
	await snap("2_save_picker_combatants", 20)
	var sc: ScrollContainer = tray.get("_scroll")
	sc.scroll_vertical = 100000
	await snap("2b_save_picker_bottom", 8)
	# select the goblins too, then roll
	var pk := tray.picker()
	for row: Dictionary in pk.get("_rows"):
		var t: Dictionary = row["target"]
		if str(t.get("kind", "")) == "monster" and str(t["name"]).begins_with("Goblin"):
			(row["check"] as CheckBox).button_pressed = true
	pk.call("_submit")
	await frames(8)
	sc.scroll_vertical = 0
	await snap("3_save_group_card", 12)
	# 4: public group on the real player window
	Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
	await frames(10)
	DiceTray.roll_saves(15, "dex", pk.selected_targets(), {"label": "Fire Breath", "who": "Ash Drake", "damage": "10d6[fire]", "half": true, "visibility": "public", "seed": 21, "open": false})
	if Play.window != null:
		await get_tree().create_timer(1.6).timeout
		await snap("4_tv_save_card", 2, Play.window)
	# 5: blackout covers the TV: the roll is not animated and the tray says why
	App.set_setting("dice_visibility", "public")
	Play.set_blackout(true)
	await frames(4)
	DiceTray.roll("1d20+5", {"seed": 3, "open": false})
	tray.call("_update_tv_note")
	await snap("5_tray_tv_covered", 10)
	if Play.window != null:
		await get_tree().create_timer(0.8).timeout
		await snap("5b_tv_blackout_no_dice", 2, Play.window)
	Play.set_blackout(false)
	App.set_setting("dice_visibility", "gm")
	Play.close_player_window()
	await frames(6)
	# 6: new notation in the hint + cards
	DiceTray.roll("3d6!!", {"seed": 14, "open": false})
	var s := 1
	while int(DiceEngine.roll("1d20cs>=19+5", {"seed": s})["crit_raw"]) != 19:
		s += 1
	var atk := DiceTray.roll("1d20cs>=19+5", {"seed": s, "open": false, "kind": "attack", "label": "Rapier · attack", "damage": ["1d8+4[piercing]"]})
	DiceTray.roll_damage(atk, "1d8+4[piercing]", {"seed": 2, "open": false})
	DiceTray.roll("(2d6+3)*2", {"seed": 5, "open": false})
	DiceTray.roll("8d6/2 fire", {"seed": 6, "open": false})
	var f: LineEdit = tray.get("_formula")
	f.text = "(2d6+3)*2"
	f.text_changed.emit(f.text)
	await snap("6_notation_hint_cards", 12)
	f.text = "1d20+7cs>=19"
	f.text_changed.emit(f.text)
	await snap("6b_notation_error", 8)
	Play.stop()
	await frames(4)
