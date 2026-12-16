extends "res://tests/atlas_land_shot.gd"
## UI audit driver C: map editor (start screen, open map, dock tabs, tools) and asset editor (start, torch).
##   AUDIT_TAG=x C1_OUT=<dir> C1_SIZE=1100x680 tools/shot.sh map_editor <dir>/end.png 5 '{}' res://tests/audit_prep_c.gd

var tag := OS.get_environment("AUDIT_TAG")


func sh(n: String, vp: Viewport = null) -> void:
	await snap(tag + "_" + n, vp)


func run() -> void:
	App.set_continuous("audit_c", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(int(sz.get_slice("x", 0))), UI.s(int(sz.get_slice("x", 1))))
	await get_tree().create_timer(0.6).timeout
	await Library.wait_idle()
	var ed: MapEditorView = get_tree().root.find_children("*", "MapEditorView", true, false)[0]
	await sh("c01_editor_start_empty")
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	for i in 2:
		var dd: Dictionary = demo.call("build_doc")
		dd["name"] = ["Krypta der Stille", "Wachturm"][i]
		Library.create_item("map", str(dd["name"]), {"doc": dd})
	var doc: Dictionary = demo.call("build_doc")
	var item := Library.create_item("map", "Demo-Gewölbe", {"doc": doc})
	ed.close_map()
	await get_tree().create_timer(0.5).timeout
	await sh("c02_editor_start_maps")
	ed.open_map(str(item["id"]))
	await get_tree().create_timer(0.8).timeout
	await sh("c03_editor_open")
	for t: String in ["tool", "inspector", "layers", "assets", "map"]:
		if t == "inspector":
			ed.select([{"kind": "light", "id": str(ed.arr("light")[0]["id"])}])
		ed.show_dock_tab(t)
		await get_tree().create_timer(0.3).timeout
		await sh("c04_dock_" + t)
	ed.select([])
	for t: String in ["wall", "light", "fog", "token", "region"]:
		ed.set_tool(t)
		ed.show_dock_tab("tool")
		await get_tree().create_timer(0.25).timeout
		await sh("c05_tool_" + t)
	ed.set_tool("select")
	App.navigate("asset_editor")
	await get_tree().create_timer(0.8).timeout
	await sh("c06_asset_start")
	var av: Node = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.has_method("new_from_template") and n.has_method("show_start"))[0]
	av.call("new_from_template", "torch")
	await get_tree().create_timer(0.8).timeout
	await sh("c07_asset_torch")
	var session: AssetSession = av.get("session")
	for c: Dictionary in session.components():
		if c["type"] == "light":
			session.select([c["id"]])
			break
	await get_tree().create_timer(0.3).timeout
	await sh("c08_asset_light_selected")
	av.call("new_asset")
	await get_tree().create_timer(0.6).timeout
	await sh("c09_asset_empty")
	App.set_continuous("audit_c", false)
