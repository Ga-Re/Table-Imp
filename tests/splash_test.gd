extends Node
## Package 3, task 1: the app starts with the Table Imp logo on a dark ground instead of the engine's start screen.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/splash_test.gd

var failures := 0
const PATH := "res://app/icon/splash.png"


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	check(str(ProjectSettings.get_setting("application/boot_splash/image", "")) == PATH, "start image is the logo (%s)" % ProjectSettings.get_setting("application/boot_splash/image", ""))
	check(bool(ProjectSettings.get_setting("application/boot_splash/show_image", false)), "the start image is shown")
	# Godot 4.7: stretch_mode 0 = "Disabled" – the logo keeps its own size, centred (formerly fullsize = false)
	check(int(ProjectSettings.get_setting("application/boot_splash/stretch_mode", -1)) == 0, "the logo is not stretched over the window")
	check(FileAccess.file_exists(PATH), "the logo file is in the project")
	var bytes := FileAccess.get_file_as_bytes(PATH)
	check(bytes.size() > 0 and bytes.size() <= 2 * 1024 * 1024, "the logo file is at most 2 MB (%d bytes)" % bytes.size())
	var img := Image.new()
	check(img.load_png_from_buffer(bytes) == OK, "the logo loads as PNG")
	check(img.get_width() > 0 and maxi(img.get_width(), img.get_height()) <= 1024, "the logo is at most 1024 px (%d × %d)" % [img.get_width(), img.get_height()])
	var bg: Color = ProjectSettings.get_setting("application/boot_splash/bg_color", Color.WHITE)
	check(bg.a == 0.0, "nothing behind the icon (%s)" % bg.to_html())
	check(img.get_pixel(0, 0).a == 0.0, "the picture is the icon alone")
	for k: String in ["borderless", "transparent"]:
		check(bool(ProjectSettings.get_setting("display/window/size/" + k, false)), "the window starts " + k)
	check(bool(ProjectSettings.get_setting("display/window/per_pixel_transparency/allowed", false)), "see-through windows are allowed")
	check(not StartWindow.active(), "a test has no start picture")
	# where the window goes
	var screens := [Rect2i(0, 0, 1920, 1080), Rect2i(1920, 0, 3000, 2000)]
	var small := Vector2i(800, 600)
	var t := StartWindow.target({}, screens, 1, small)
	check(t["mode"] == "maximized" and t["rect"] == screens[1], "nothing saved: the whole screen it opened on")
	t = StartWindow.target({"mode": "maximized", "screen": 1, "x": 100, "y": 50, "w": 900, "h": 700}, screens, 0, small)
	check(t["rect"] == screens[1] and t["frame"] == Rect2i(100, 50, 900, 700), "maximized on the screen of last time, the normal place kept")
	t = StartWindow.target({"mode": "maximized", "screen": 4, "x": 9000, "y": 0, "w": 900, "h": 700}, screens, 0, small)
	check(t["rect"] == screens[0] and not (t["frame"] as Rect2i).has_area(), "the screen is gone")
	t = StartWindow.target({"mode": "windowed", "screen": 0, "x": 100, "y": 50, "w": 900, "h": 700}, screens, 1, small)
	check(t["mode"] == "windowed" and t["rect"] == Rect2i(100, 50, 900, 700), "a normal window at its place")
	t = StartWindow.target({"mode": "windowed", "x": 9000, "y": 50, "w": 900, "h": 700}, screens, 0, small)
	check(t["mode"] == "maximized", "a normal window off every screen: maximized")
	check(StartWindow.target({"mode": "fullscreen", "screen": 0}, screens, 1, small)["mode"] == "fullscreen", "full screen again")
