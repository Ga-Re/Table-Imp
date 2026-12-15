extends Node
## Visual driver for the dice-fix findings (tray width at the minimum window, hints, TV overlay hosted
## in the real player window):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-dice-fix/en/ tools/shot.sh dashboard /tmp/dmc-shots-w7-dice-fix/en/last.png 4 '{}' res://tests/dice_fix_shot.gd

var OUT := "/tmp/dmc-shots-w7-dice-fix/"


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
	App.set_setting("dice_visibility", "public")
	DiceTray.hub().clear()
	# the reviewer's case: attack with a crit and long extra damage buttons, a huge reroll formula, a typed DC
	DiceTray.roll("1000d100000r<100000", {"seed": 2, "visibility": "gm"})
	var cs := 1
	while not bool(DiceEngine.roll("1d20+7", {"seed": cs})["crit"]):
		cs += 1
	var atk := DiceTray.roll("1d20+7", {"seed": cs, "kind": "attack", "label": "Longsword · attack", "who": "Knight",
		"damage": ["2d6+4[Slashing]", "2d4[Fire]", "1d6[Poison]"], "visibility": "gm"})
	var crit := DiceTray.roll_damage(atk, "2d6+4[Slashing]", {"seed": 4})
	DiceTray.reroll(crit)
	DiceTray.roll("1d20+4 vs 15", {"seed": 3, "visibility": "gm"})
	DiceTray.hub().history_changed.emit()
	var tray := DiceTray.instance()
	if tray == null:
		print("DRIVER FAIL: no tray")
		return
	tray.open_tray(true)
	var f: LineEdit = tray.get("_formula")
	f.text = "d20+5 adv"
	f.text_changed.emit(f.text)
	await snap("1_min_window_tray", 30)
	var sc: ScrollContainer = tray.get("_scroll")
	sc.scroll_vertical = 100000
	await snap("1b_huge_card", 8)
	var cards: Dictionary = tray.get("_cards")
	if cards.has(str(atk["id"])):
		var c: Control = cards[str(atk["id"])]
		sc.scroll_vertical = int(c.position.y)
	await snap("1c_attack_card_crit", 8)
	sc.scroll_vertical = 0
	f.text = "2d6+3"
	f.text_changed.emit(f.text)
	tray.call("_roll_mode", "adv")
	await snap("2_adv_on_damage", 8)
	f.text = "3d6!"
	f.text_changed.emit(f.text)
	await snap("3_explode_hint", 8)
	# real player window (windowed preview) hosting the dice overlay
	Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
	await frames(10)
	print("TV connected: ", DiceTray.hub().tv_connected())
	f.text = ""
	f.text_changed.emit(f.text)
	await snap("4_tray_tv_open", 6)
	DiceTray.roll_payload({"k": "attack", "b": 6, "l": "Rend", "w": "Owlbear", "d": ["2d8+4[Slashing]"]}, {"adv": true, "seed": 21, "visibility": "public"})
	await get_tree().create_timer(0.35).timeout
	if Play.window != null:
		await snap("5_player_window_rolling", 1, Play.window)
		await get_tree().create_timer(1.2).timeout
		await snap("6_player_window_result", 2, Play.window)
	Play.close_player_window()
	await frames(6)
	await snap("7_tray_tv_closed", 6)
	App.set_setting("dice_visibility", "gm")
