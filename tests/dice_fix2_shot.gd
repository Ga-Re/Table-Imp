extends Node
## Visual driver for the dice-fix round 2 (R2-1 Imp crit card, R2-3 endless hint error, R2-4 save link
## "vs DC" in the tray and on the player display, R2-2 long-formula hint) at the minimum window:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-dice-fix/r2/en/ tools/shot.sh dashboard /tmp/dmc-shots-w7-dice-fix/r2/en/last.png 4 '{}' res://tests/dice_fix2_shot.gd

const IMP := "Melee Weapon Attack: +5 to hit, reach 5 ft., one target. Hit: 5 (1d4 + 3) piercing damage, and the target must make a DC 11 Constitution saving throw, taking 10 (3d6) poison damage on a failed save, or half as much damage on a successful one."

var OUT := "/tmp/dmc-shots-w7-dice-fix/r2/"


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


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	App.navigate("dashboard", {})
	await frames(10)
	App.set_setting("dice_visibility", "gm")
	DiceTray.hub().clear()
	var atk_p: Dictionary = {}
	var save_p: Dictionary = {}
	for r: Dictionary in DiceText.find_rolls(IMP, "Sting", "Imp"):
		if r["payload"]["k"] == "attack":
			atk_p = r["payload"]
		elif r["payload"]["k"] == "save":
			save_p = r["payload"]
	var cs := 1
	while not bool(DiceEngine.roll("1d20+5", {"seed": cs})["crit"]):
		cs += 1
	var atk := DiceTray.roll_payload(atk_p, {"seed": cs, "open": false})
	DiceTray.roll_damage(atk, str((atk["damage"] as Array)[0]), {"seed": 4, "open": false})
	DiceTray.roll_payload(save_p, {"seed": 9, "open": false})
	DiceTray.hub().history_changed.emit()
	var tray := DiceTray.instance()
	if tray == null:
		print("DRIVER FAIL: no tray")
		return
	tray.open_tray(true)
	var f: LineEdit = tray.get("_formula")
	f.text = "1d6r<6!"
	f.text_changed.emit(f.text)
	await snap("1_endless_save_crit", 30)
	var sc: ScrollContainer = tray.get("_scroll")
	sc.scroll_vertical = 100000
	await snap("1b_imp_attack_card", 8)
	sc.scroll_vertical = 0
	var parts := PackedStringArray()
	for i in 50:
		parts.append("1d100000r<5000")
	f.text = "+".join(parts)
	f.text_changed.emit(f.text)
	await snap("2_long_formula_hint", 8)
	f.text = "1,5d6"
	f.text_changed.emit(f.text)
	await snap("3_decimal_comma", 8)
	# public save on the real player window: "vs DC 11", no verdict
	Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
	await frames(10)
	DiceTray.roll_payload(save_p, {"seed": 9, "visibility": "public", "open": false})
	if Play.window != null:
		await get_tree().create_timer(1.6).timeout
		await snap("4_player_window_save", 2, Play.window)
	Play.close_player_window()
	await frames(6)
	App.set_setting("dice_visibility", "gm")
