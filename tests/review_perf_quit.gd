extends Node
## Reviewer driver: does the real app crash at quit after a map with a background image was opened
## in the editor? env RV_BG=1 with background, 0 without. Windowed.

func run() -> void:
	await Library.wait_idle()
	var doc := Model.map("Quit", 2000, 1500)
	if OS.get_environment("RV_BG") == "1":
		var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
		DirAccess.make_dir_recursive_absolute(tmp)
		var img := Image.create(1024, 768, false, Image.FORMAT_RGBA8)
		img.fill(Color.DARK_GREEN)
		img.save_png(tmp.path_join("bg.png"))
		var bg := str(Library.import_file(tmp.path_join("bg.png"), {"category": "map"}).get("id", ""))
		doc["images"].append(Model.map_image(bg))
	var id := str(Library.create_item("map", "Quit", {"doc": doc})["id"])
	App.navigate("map_editor", {"map_id": id})
	await get_tree().create_timer(2.0).timeout
	App.navigate("dashboard", {})
	await get_tree().create_timer(1.0).timeout
	print("QUIT bg=", OS.get_environment("RV_BG"), " -> sending WM_CLOSE_REQUEST like the window close button")
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	await get_tree().create_timer(0.5).timeout
