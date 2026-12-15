extends Node
## Visual driver for the dice tray + TV overlay (ARCHITECTURE §6b):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-dice/en/ tools/shot.sh people /tmp/dmc-shots-w7-dice/en/last.png 4 '{}' res://tests/dice_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.

var OUT := "/tmp/dmc-shots-w7-dice/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size(), " t=", Time.get_ticks_msec())


func seed_boss() -> String:
	await Library.wait_idle()
	var boss := EnemyDB.create_custom("Goblin Boss")
	var d := Library.load_doc(str(boss["id"]))
	d["size"] = "Small"
	d["type"] = "Humanoid (Goblinoid)"
	d["cr"] = "1"
	d["ac"] = 17
	d["hp"] = 21
	d["hit_dice"] = "6d6"
	d["speed"] = "30 ft."
	d["init_bonus"] = 2
	d["abilities"] = {"str": 10, "dex": 15, "con": 10, "int": 10, "wis": 8, "cha": 10}
	d["saves"] = "Dex +4, Wis +1"
	d["skills"] = "Stealth +6, Sleight of Hand +4"
	d["languages"] = "Common, Goblin"
	d["actions"] = [
		{"name": "Scimitar", "desc": "*Melee Attack Roll:* +4, reach 5 ft. *Hit:* 5 (1d6 + 2) Slashing damage, plus 2 (1d4) Slashing damage if the attack roll had Advantage.", "kind": "action"},
		{"name": "Firebomb (Recharge 5–6)", "desc": "*Dexterity Saving Throw:* DC 12, each creature in a 10-foot Emanation. *Failure:* 7 (2d6) Fire damage. *Success:* Half damage.", "kind": "action"},
	]
	EnemyDB.save_custom(str(boss["id"]), d)
	EnemyDB.reset_cache()
	return str(boss["id"])


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var id := await seed_boss()
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1440), UI.s(900))
	App.navigate("people", {"tab": "enemies", "item_id": id})   # enemiestab (wave 9)
	await frames(10)
	App.set_setting("dice_visibility", "gm")
	# a few rolls: attack with advantage + its damage, a save vs DC, a recharge, a public roll, a typed formula
	var atk := DiceTray.roll_payload({"k": "attack", "b": 4, "l": "Scimitar", "w": "Goblin Boss", "d": ["1d6+2[Slashing]", "1d4[Slashing]"]}, {"adv": true, "seed": 12})
	DiceTray.roll_damage(atk, "1d6+2[Slashing]", {"seed": 3})
	DiceTray.roll_payload({"k": "recharge", "min": 5, "l": "Firebomb", "w": "Goblin Boss"}, {"seed": 4})
	DiceTray.roll_payload({"k": "save", "dc": 12, "ab": "dex", "l": "Firebomb"}, {"seed": 8, "visibility": "public"})
	DiceTray.roll("4d6kh3", {"seed": 2, "label": "Ability score"})
	var crit := DiceTray.roll("1d20+5", {"seed": 31, "label": "Attack roll", "kind": "attack", "damage": ["1d8+3[piercing]"]})
	if not bool(crit.get("crit", false)):
		for s in 400:
			crit = DiceEngine.roll("1d20+5", {"seed": s})
			if crit["crit"]:
				crit = DiceTray.roll("1d20+5", {"seed": s, "label": "Longbow · attack", "kind": "attack", "who": "Bandit Captain", "damage": ["1d8+3[piercing]"]})
				break
	if DiceTray.instance() != null:
		DiceTray.instance().open_tray(true)
	var tray := DiceTray.instance()
	if tray != null:
		var f: LineEdit = tray.get("_formula")
		f.text = "2d20kh1+5 vs 15"
		f.text_changed.emit(f.text)
	await snap("1_enemies_tray", 30)
	# minimum window
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await snap("2_min_window", 30)
	# TV overlay preview (hosted on a dark full-window layer, as the player window would)
	win.size = Vector2i(UI.s(1440), UI.s(900))
	var layer := CanvasLayer.new()
	layer.layer = 50
	get_tree().root.add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color("#2a3a2a")
	layer.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var ov := DiceTvOverlay.new()
	layer.add_child(ov)
	ov.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(4)
	var pub := DiceTray.roll_payload({"k": "attack", "b": 6, "l": "Rend", "w": "Owlbear", "d": ["2d8+4[Slashing]"]}, {"adv": true, "seed": 21, "visibility": "public"})
	await get_tree().create_timer(0.35).timeout
	await snap("3_tv_rolling", 1)
	await get_tree().create_timer(1.0).timeout
	await snap("4_tv_result", 2)
	ov.show_result(DiceEngine.roll("8d6[fire]", {"seed": 5, "label": "Fireball"}))
	await get_tree().create_timer(1.3).timeout
	await snap("5_tv_many", 2)
	if not pub.get("ok", false):
		print("DRIVER FAIL: public roll")
