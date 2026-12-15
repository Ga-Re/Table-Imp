extends Node
## Reviewer driver (performance lens): orphan nodes in the map editor after bulk edits (4,000 objects).

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func st(label: String) -> void:
	print("ORPH %-44s nodes=%d orphans=%d objs=%d static=%.0f MB" % [label, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT)), OS.get_static_memory_usage() / 1048576.0])


func run() -> void:
	await Library.wait_idle()
	var gen: Node = (load("res://tests/review_perf_map.gd") as GDScript).new()
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
	DirAccess.make_dir_recursive_absolute(tmp)
	gen.call("_png", tmp.path_join("o.png"), 128, 128, 1)
	var obj := str(Library.import_file(tmp.path_join("o.png"), {"category": "object"}).get("id", ""))
	var doc: Dictionary = gen.call("build_doc", [obj], "", [], 4000, false)
	doc["walls"] = []
	gen.free()
	var id := str(Library.create_item("map", "Orph", {"doc": doc})["id"])
	var id2 := str(Library.create_item("map", "Other", {"doc": Model.map("Other")})["id"])
	App.navigate("map_editor", {"map_id": id})
	await _wait(2.5)
	var ed: Node = get_tree().root.get_node("Main").get("_views")["map_editor"]
	st("editor open")
	ed.call("select_all")
	await _wait(0.5)
	st("select_all")
	for i in 4:
		ed.call("nudge_selection", Vector2.RIGHT, false)
		await _wait(0.5)
		st("nudge all #%d" % (i + 1))
	for i in 4:
		ed.call("undo")
		await _wait(0.5)
		st("undo #%d" % (i + 1))
	ed.call("clear_selection")
	await _wait(1.0)
	st("clear_selection + 1 s")
	if OS.get_environment("RV_ORPH_DUMP") == "1":
		Node.print_orphan_nodes()
	App.navigate("map_editor", {"map_id": id2})
	await _wait(1.5)
	st("other (empty) map opened")
	App.navigate("dashboard", {})
	await _wait(1.0)
	st("dashboard")
