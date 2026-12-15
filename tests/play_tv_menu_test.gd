extends Node
## Menu of the player display (split button) and the quick calibration with the test square.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_tv_menu_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	# math: the square was drawn with a 43″ guess; it measured 93 mm → the display is smaller than guessed
	var p := PlayCalibration.default_profile(1920, 1080)
	var w0 := PlayCalibration.profile_width_mm(p)
	check(w0 == 0.0, "not calibrated")
	var guess := PlayCalibration.width_mm_from_diagonal(43.0, 16.0, 9.0)
	var w := PlayCalibrationQuick.width_from_measure(p, 1920.0, 93.0)
	check(absf(w - guess * 0.93) < 0.01, "93 of 100 mm: the picture is 7 % narrower (%s / %s)" % [w, guess])
	p["width_mm"] = w
	check(absf(PlayCalibrationQuick.width_from_measure(p, 1920.0, 100.0) - w) < 0.001, "measured exactly 100 mm: nothing changes")
	p["fine"] = 1.05
	check(absf(PlayCalibrationQuick.width_from_measure(p, 1920.0, 105.0) - w) < 0.01, "a fine-tuning from before is taken into account")
	var before: Variant = App.get_setting(PlayCalibration.SETTINGS_KEY, {})
	var q := PlayCalibrationQuick.apply_measure(90.0)
	check(PlayCalibration.is_calibrated(Play.profile()) and is_equal_approx(Store.f(q["fine"]), 1.0) and Store.f(q["width_mm"]) > 0.0, "a measurement calibrates the display")
	App.set_setting(PlayCalibration.SETTINGS_KEY, before)
	# the menu
	var menu := PlayTvMenu.content(self)
	add_child(menu)
	var texts: Array = menu.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	for t: String in ["Open player display", "Pause screen", "Black screen (B)", "Freeze picture (F)", "Calibrate …", "0°", "90°"]:
		check(texts.has(t), "menu has “%s” (%s)" % [t, texts])
	for b: Button in menu.find_children("*", "CheckButton", true, false):
		if b.text == "Black screen (B)":
			b.button_pressed = true
	check(bool(Play.tv["blackout"]), "blackout from the menu")
	Play.set_blackout(false, "")
	menu.queue_free()
	# the top bar has the split button and no more TV buttons
	var view: Control = (load("res://play/play_view.gd") as GDScript).new()
	view.size = Vector2(1300, 800)
	add_child(view)
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(4)
	var row: Control = view.get("_top_row")
	var top: Array = row.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	check(not top.has("Blackout") and not top.has("Freeze") and not top.has("Ready") and row.find_children("*", "OptionButton", true, false).size() == 1, "only the scene picker is left in the top bar (%s)" % [top])
	Play.set_freeze(true)
	Play.set_blackout(true, "")
	await frames()
	var states: HBoxContainer = view.get("_tv_states")
	check(states.get_child_count() == 1, "only blackout shows (no window: no freeze)")
	(states.get_child(0) as Button).pressed.emit()
	check(not bool(Play.tv["blackout"]), "a click on the state switches it off")
	Play.stop()
	view.queue_free()
	await frames()
	print("play_tv_menu_test: %d failure(s)" % failures)
