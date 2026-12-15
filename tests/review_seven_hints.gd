extends Node
var failures := 0
func run() -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	for i in 10: await get_tree().process_frame
	App.navigate("map_editor", {})
	for i in 10: await get_tree().process_frame
	var ed: MapEditorView = RvSeven.find_script(main, "map_editor_view.gd")[0]
	ed.create_map("RV", 30, 20, 100.0)
	for i in 10: await get_tree().process_frame
	for tid in ["building", "floor", "path", "roof", "terrain", "water", "cave", "scatter", "prefab", "trace", "text", "select"]:
		ed.set_tool(tid)
		await get_tree().process_frame
		print("HINT %s: %s" % [tid, ed.tool.hint()])
		var props := []
		for p in ed.tool.get_property_list():
			if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
				props.append("%s=%s" % [p["name"], str(ed.tool.get(p["name"])).left(80)])
		print("   ", props)
	print("DOCKEYS ", ed.doc.keys())
