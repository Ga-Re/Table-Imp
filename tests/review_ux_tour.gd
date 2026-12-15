extends Node
## Reviewer driver (UX lens): tours all main views and saves a screenshot of each.
## Env: RV_MODE = empty | seeded ; RV_SIZES = "max,min" ; RV_VIEWS = comma list (default all) ; RV_TAG = file prefix

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("/tmp/dmc-review-ux")
	var p := "/tmp/dmc-review-ux/%s.png" % name
	img.save_png(p)
	print("RV shot %s %dx%d" % [p, img.get_width(), img.get_height()])


func run() -> void:
	var mode := OS.get_environment("RV_MODE")
	var sizes := OS.get_environment("RV_SIZES")
	if sizes.is_empty():
		sizes = "max"
	var tag := OS.get_environment("RV_TAG")
	var views_env := OS.get_environment("RV_VIEWS")
	var ids: Array = ["dashboard", "campaigns", "play", "map_editor", "asset_editor", "library", "people", "notes", "compendium", "market", "settings"]
	if not views_env.is_empty():
		ids = Array(views_env.split(","))
	await Library.wait_idle()
	var d := {}
	var note_id := ""
	if mode == "seeded":
		var seed_script: GDScript = load("res://tests/campaign_shot_seed.gd")
		d = seed_script.call("seed_all")
		var n: Dictionary = Notes.create_note(str(d["campaign"]["id"]), "Gerüchte in Grauenfels", {"folder": "Lore/Dorf", "body": "# Gerüchte\n\n- Der Müller hat **Silberstaub** im Mehl gefunden\n- Im dritten Stollen singt es nachts\n\n| Wer | Was |\n|---|---|\n| Henrike | weiß mehr |\n"})
		note_id = str(n["id"])
		Notes.create_note(str(d["campaign"]["id"]), "Einkaufsliste für Session 3", {})
		Notes.create_note("", "Hausregeln", {})
		await _frames(5)
	for size: String in sizes.split(","):
		if size == "min":
			var w := get_window()
			w.mode = Window.MODE_WINDOWED
			await _frames(3)
			w.size = Vector2i(UI.s(1100), UI.s(680))
			await _frames(10)
		print("RV window size ", get_window().size, " scale ", UI.scale)
		for id: String in ids:
			var args := {}
			if mode == "seeded":
				var sc: Dictionary = d["scenes"]["entrance"]
				match id:
					"campaigns": args = {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}
					"play": args = {"scene_id": sc["id"]}
					"map_editor": args = {"map_id": d["map_id"]}
					"people": args = {"character_id": d["characters"][1]["id"]}
					"notes": args = {"note_id": note_id}
			App.navigate(id, args)
			await _frames(25)
			await _shot("%s%s_%s_%s" % [tag, mode, size, id])
