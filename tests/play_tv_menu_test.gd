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
	for t: String in ["Open player display", "Pause", "Black (B)", "Freeze (F)", "Calibrate …", "Preview window"]:
		check(texts.has(t), "menu has “%s” (%s)" % [t, texts])
	for nm: String in ["Status", "Rot_0", "Rot_90", "Rot_180", "Rot_270", "Codes", "PausePicture", "Screen", "View"]:
		check(menu.find_child(nm, true, false) != null, "menu has %s" % nm)
	check((menu.find_child("State", true, false) as Label).text == "Off", "closed display: the status card says Off")
	check((menu.find_child("Freeze", true, false) as Button).disabled, "nothing to freeze without a display")
	check((menu.find_child("Codes", true, false) as Button).disabled, "no codes without display / remote")
	(menu.find_child("Black", true, false) as Button).button_pressed = true
	check(bool(Play.tv["blackout"]), "blackout from the menu")
	(menu.find_child("Rot_90", true, false) as Button).pressed.emit()
	check(Store.i(Play.tv["rotation"]) == 90, "rotation from its small screen")
	Play.set_tv_rotation(0)
	# the pause picture is kept and can be taken away again
	Play.set_ready_image("no-such-picture")
	check(str(Play.tv["ready_image"]) == "no-such-picture" and str((App.get_setting("play_tv", {}) as Dictionary).get("ready_image", "")) == "no-such-picture", "the pause picture is saved")
	Play.set_ready_image("")
	check(str(Play.tv["ready_image"]) == "", "pause picture removed")
	Play.set_qr_screen(true)
	check(not Play.tv_qr, "no codes on a display that is not open")
	Play.set_blackout(false, "")
	menu.queue_free()
	# the top bar has ONE button for the player display and no more TV buttons
	var view: Control = (load("res://play/play_view.gd") as GDScript).new()
	view.size = Vector2(1300, 800)
	add_child(view)
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(4)
	var row: Control = view.get("_top_row")
	var top: Array = row.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	check(not top.has("Blackout") and not top.has("Freeze") and not top.has("Ready") and row.find_children("*", "OptionButton", true, false).size() == 1, "only the scene picker is left in the top bar (%s)" % [top])
	var tv_btn: Button = view.get("_tv_open")
	check(view.get("_tv_more") == null and tv_btn.text.ends_with("Off"), "one button that tells the state (%s)" % tv_btn.text)
	Play.set_freeze(true)
	Play.set_blackout(true, "")
	await frames()
	check((PlayTvMenu.state()["key"]) == "off", "state stays Off while the display is closed")
	var states: HBoxContainer = view.get("_tv_states")
	check(states.get_child_count() == 1, "only blackout shows (no window: no freeze)")
	(states.get_child(0) as Button).pressed.emit()
	check(not bool(Play.tv["blackout"]), "a click on the state switches it off")
	await _control_picture()
	Play.stop()
	view.queue_free()
	await frames()
	print("play_tv_menu_test: %d failure(s)" % failures)


## The GM's control picture: its switch and its settings in the menu, the window's bar and how the picture is fitted.
func _control_picture() -> void:
	var before: Variant = App.get_setting(PlayMonitor.SETTING, {})
	App.set_setting(PlayMonitor.SETTING, {})
	check(str(PlayMonitor.where()) == "window" and PlayMonitor.upright(), "starts as an upright window")
	var places: Array = PlayMonitor.places()
	check(places.size() == 1 + Play.screen_count() and str(places[0][1]) == "window", "a window or one of the screens (%s)" % [places])
	PlayMonitor.set_where(0)
	check(PlayMonitor.where() is int and int(PlayMonitor.where()) == 0, "a screen is remembered")
	PlayMonitor.set_where(7)
	check(str(PlayMonitor.where()) == "window", "a screen that is gone falls back to the window")
	PlayMonitor.set_upright(false)
	var menu := PlayTvMenu.content(self)
	add_child(menu)
	await frames()
	var sw := menu.find_child("Monitor", true, false) as BaseButton
	var place := menu.find_child("MonitorPlace", true, false) as OptionButton
	var as_tv := menu.find_child("MonitorAsDisplay", true, false) as CheckBox
	check(sw != null and not sw.button_pressed, "the menu has the control picture's own switch, off")
	check(place != null and place.item_count == places.size(), "… and where it is shown")
	check(as_tv != null and as_tv.button_pressed, "… and whether it is turned as on the display")
	menu.queue_free()
	# the window (headless: built without being opened)
	var m := PlayMonitor.new()
	add_child(m)
	m.size = Vector2i(800, 600)
	await frames()
	var names: Array = m.find_children("*", "Button", true, false).map(func(b: Button) -> String: return str(b.name))
	for n: String in ["Ready", "Blackout", "Freeze", "Close"]:
		check(names.has(n), "the bar has “%s” (%s)" % [n, names])
	var pause := m.find_child("Ready", true, false) as Button
	var freeze := m.find_child("Freeze", true, false) as Button
	check(freeze.disabled, "nothing to freeze without a display")
	pause.button_pressed = true
	check(bool(Play.tv["ready"]), "the bar's Pause pauses the display")
	await frames()
	check((m.find_child("State", true, false) as Label).text == str(PlayTvMenu.state()["text"]), "the bar tells the state")
	Play.set_ready_screen(false)
	await frames()
	check(not pause.button_pressed, "… and follows a change from elsewhere")
	check((m.find_child("Picture", true, false) as PlayMonitor.Picture).picture_rect() == Rect2(), "no display: no picture")
	m.queue_free()
	App.set_setting(PlayMonitor.SETTING, before)
	await frames()
