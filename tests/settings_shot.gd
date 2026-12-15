extends "res://tests/atlas_land_shot.gd"
## Visual driver: settings in tabs (appearance with design previews, table, about) and the first-start page.
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/settings_shot.gd


func run() -> void:
	App.set_continuous("settings_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	App.navigate("settings", {"tab": "appearance"})
	await get_tree().create_timer(6.0).timeout
	await snap("s1_appearance")
	App.navigate("settings", {"tab": "table"})
	await get_tree().create_timer(0.6).timeout
	await snap("s2_table")
	App.navigate("settings", {"tab": "general"})
	await get_tree().create_timer(0.6).timeout
	await snap("s3_general")
	App.navigate("settings", {"tab": "about"})
	await get_tree().create_timer(0.6).timeout
	await snap("s4_about")
	# the first-start page
	var main: Node = get_tree().root.find_children("*", "", false, false).filter(func(n: Node) -> bool: return n.has_method("_build_welcome"))[0]
	for c: Node in main.get_children():
		if c is Control:
			(c as Control).visible = false
	main.call("_build_welcome")
	await get_tree().create_timer(4.0).timeout
	await snap("s5_welcome")
