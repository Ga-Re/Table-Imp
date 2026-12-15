extends Node
## Integration screenshot tour (wave 5): every sidebar view with seeded data at the maximised window and
## at the minimum window (1100×680 logical). Language comes from <DMC_WORKSPACE>/settings.json.
##   DMC_WORKSPACE=/tmp/ws-de INT_OUT=/tmp/dmc-shots-w5-integrate/de/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w5-integrate/de/last.png 2 '{}' res://tests/integrate_tour.gd
## Env: INT_SIZES = "max,min" (default), INT_VIEWS = comma list (default all sidebar views)

var OUT := "/tmp/dmc-shots-w5-integrate/"


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(8)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("INT shot %s %s" % [name, img.get_size()])


func run() -> void:
	if not OS.get_environment("INT_OUT").is_empty():
		OUT = OS.get_environment("INT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var sizes := OS.get_environment("INT_SIZES")
	if sizes.is_empty():
		sizes = "max,min"
	var ids: Array = ["dashboard", "campaigns", "play", "map_editor", "asset_editor", "library", "people", "generators", "notes", "compendium", "market", "settings"]
	if not OS.get_environment("INT_VIEWS").is_empty():
		ids = Array(OS.get_environment("INT_VIEWS").split(","))
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	var es: Node = (load("res://tests/enemies_shot.gd") as GDScript).new()
	add_child(es)
	await es.call("seed_data")
	var n: Dictionary = Notes.create_note(str(d["campaign"]["id"]), "Rumours in Greyfall", {"folder": "Lore/Village", "body": "# Rumours\n\n- The miller found **silver dust** in the flour\n- Something sings in the third tunnel at night\n"})
	await _frames(5)
	var boss: Array = Library.query({"kind": "creature", "text": "Goblin Boss"})
	for size: String in sizes.split(","):
		var w := get_window()
		if size == "min":
			w.mode = Window.MODE_WINDOWED
			await _frames(3)
			w.size = Vector2i(UI.s(1100), UI.s(680))
		else:
			w.mode = Window.MODE_MAXIMIZED
		await _frames(10)
		for id: String in ids:
			var args := {}
			var sc: Dictionary = d["scenes"]["entrance"]
			match id:
				"campaigns": args = {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}
				"play": args = {"scene_id": sc["id"]}
				"map_editor": args = {"map_id": d["map_id"]}
				"people": args = {"character_id": d["characters"][1]["id"]}
				"notes": args = {"note_id": n["id"]}
				"generators": args = {"section": "encounter"}   # enemiestab (wave 9): the Enemies view is a people tab now
			App.navigate(id, args)
			await _frames(20)
			await _shot("%s_%s" % [size, id])
	if Play.has_method("stop"):
		Play.stop()
