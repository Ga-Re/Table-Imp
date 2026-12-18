extends Node
## The app window is maximized only on the first build of the shell in an app process; a rebuild (design change,
## language change, first-start setup — all reload the main scene) keeps window mode, size and position.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/window_reload_test.gd

const Main := preload("res://app/main.gd")

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	# the decision alone: first build maximizes, every later one does not
	Main._window_opened = false
	check(Main.take_window_start(false), "cold start: the window is maximized")
	check(not Main.take_window_start(false), "design change (scene reload): not maximized again")
	check(not Main.take_window_start(false), "language change (scene reload): not maximized again")
	# headless never maximizes, but the first build still counts as the start
	Main._window_opened = false
	check(not Main.take_window_start(true), "headless: never maximized")
	check(not Main.take_window_start(false), "after the first build: not maximized")
	# the reload path: the shell is built, freed and built again, like reload_current_scene does
	Main._window_opened = false
	await Library.wait_idle()
	var first: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(first)
	await _frames(3)
	check(Main._window_opened, "the first build marks the window as opened")
	first.queue_free()
	await _frames(2)
	AppLooks.apply("standard")                   # what AppLooks.choose() does before the reload
	var second: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(second)
	await _frames(3)
	check(Main._window_opened, "still opened after the rebuild")
	check(not Main.take_window_start(false), "after a rebuild a real window would not be maximized")
	second.queue_free()
	await _frames(2)
	_window_state()


## Remembered window between app starts (WindowState): the pure screen check and the saved shape.
func _window_state() -> void:
	var screen := Rect2i(0, 0, 1920, 1080)
	var second := Rect2i(1920, 0, 2560, 1440)
	var min_size := Vector2i(1000, 640)
	check(WindowState.fits({"x": 100, "y": 80, "w": 1200, "h": 800}, [screen], min_size), "a window on the screen fits")
	check(WindowState.fits({"x": 2100, "y": 100, "w": 1400, "h": 900}, [screen, second], min_size), "on the second screen fits")
	check(not WindowState.fits({"x": 2100, "y": 100, "w": 1400, "h": 900}, [screen], min_size), "second screen unplugged: does not fit")
	check(not WindowState.fits({"x": 1850, "y": 100, "w": 1200, "h": 800}, [screen], min_size), "only a sliver on the screen: does not fit")
	check(not WindowState.fits({"x": 0, "y": 0, "w": 600, "h": 400}, [screen], min_size), "smaller than the minimum: does not fit")
	check(not WindowState.fits({}, [screen], min_size), "nothing saved: does not fit")
	var old: Variant = App.get_setting(WindowState.KEY, {})
	App.set_setting(WindowState.KEY, {})
	check(not WindowState.restore(get_window()), "nothing saved: restore says maximize")
	App.set_setting(WindowState.KEY, {"mode": "windowed", "x": 99999, "y": 99999, "w": 1200, "h": 800})
	check(not WindowState.restore(get_window()), "windowed but off every screen: restore says maximize")
	App.set_setting(WindowState.KEY, {"mode": "maximized", "x": 99999, "y": 0, "w": 1200, "h": 800})
	check(WindowState.restore(get_window()), "maximized is restored even when the old frame is off screen")
	var cap := WindowState.capture(get_window())
	check(cap.has_all(["mode", "x", "y", "w", "h", "screen"]), "capture has mode, frame and screen")
	App.set_setting(WindowState.KEY, old)
