extends "res://tests/atlas_land_shot.gd"
## Visual driver: the main views in the design of the run (light designs: hard-coded colours show up here).
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/look_tour_shot.gd


func run() -> void:
	App.set_continuous("look_tour", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	var cid := str(Campaigns.create_campaign("Grauenfels")["id"]) if Campaigns.has_method("create_campaign") else ""
	await get_tree().create_timer(1.0).timeout
	for v: String in ["dashboard", "campaigns", "people", "notes", "wiki", "compendium", "library", "market", "generators", "play", "map_editor"]:
		App.navigate(v)
		await get_tree().create_timer(1.6).timeout
		await snap("t_" + v)
