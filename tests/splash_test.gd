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
	check(bg.get_luminance() < 0.15, "a dark ground behind the logo (%s)" % bg.to_html(false))
