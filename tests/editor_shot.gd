extends Node
## Visual driver for the map editor (tools/shot.sh map_editor out.png 40 '{}' res://tests/editor_shot.gd).
## Scenario via environment variable DMC_ED_SHOT:
##   start | select | wall | light | object | fog | token | grid | layers | inspector | preview | props | export | measure | stress

func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	var scenario := OS.get_environment("DMC_ED_SHOT")
	if scenario.is_empty():
		scenario = "select"
	await Library.wait_idle()
	var ed := _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	if scenario == "start":
		for i in 3:
			var d: Dictionary = demo.call("build_doc")
			d["name"] = ["Demo-Gewölbe", "Krypta der Stille", "Wachturm"][i]
			if i > 0:
				d["images"] = []
			Library.create_item("map", str(d["name"]), {"doc": d})
		Library.create_item("map", "Leere Wiese", {"doc": Model.map("Leere Wiese", 2000, 2000)})
		await _frames(4)
		ed.close_map()
		return
	var doc: Dictionary = demo.call("build_doc")
	if scenario == "stress":
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		for i in 1200:
			var w := Model.wall()
			var p := Vector2(rng.randf_range(0, 2900), rng.randf_range(0, 1900))
			w["points"] = [[p.x, p.y], [p.x + rng.randf_range(-120, 120), p.y + rng.randf_range(-120, 120)], [p.x + rng.randf_range(-160, 160), p.y + rng.randf_range(-160, 160)]]
			doc["walls"].append(w)
		for i in 3000:
			var o := Model.map_object("starter-img-fass" if i % 2 == 0 else "starter-img-kiste")
			o["pos"] = [rng.randf_range(0, 3000), rng.randf_range(0, 2000)]
			o["scale"] = 0.5
			doc["objects"].append(o)
	var item := Library.create_item("map", str(doc.get("name", "Demo")), {"doc": doc})
	ed.open_map(str(item["id"]))
	await _frames(12)
	match scenario:
		"select":
			ed.select([{"kind": "object", "id": str(ed.arr("object")[0]["id"])}])
			ed.show_dock_tab("tool")
		"inspector":
			ed.select([{"kind": "light", "id": str(ed.arr("light")[0]["id"])}])
			ed.show_dock_tab("inspector")
		"wall":
			ed.set_tool("wall")
			ed.tool.add_point(Vector2(1500, 1300))
			ed.tool.add_point(Vector2(1900, 1300))
			ed.tool.add_point(Vector2(1900, 1700))
			ed.tool.on_move(Vector2(1600, 1750), {})
		"light":
			ed.set_tool("light")
			ed.select([{"kind": "light", "id": str(ed.arr("light")[0]["id"])}])
		"object":
			ed.set_tool("object")
			ed.use_asset(Library.get_item("starter-asset-lagerfeuer"))
			ed.tool.on_move(Vector2(1500, 900), {})
			ed.show_dock_tab("assets")
		"fog":
			ed.set_tool("fog")
			ed.tool.rect_op(Rect2(300, 300, 900, 700), true)
			ed.tool.on_move(Vector2(1700, 900), {})
		"token":
			ed.set_tool("token")
			var ids := ed.view.token_ids()
			if ids.size() > 0:
				ed.select([{"kind": "token", "id": ids[0]}])
		"grid":
			ed.set_tool("grid")
		"layers":
			ed.show_dock_tab("layers")
		"preview":
			ed.set_tool("token")
			ed.set_player_preview(true)
		"measure":
			ed.set_tool("measure")
			ed.tool.on_press(Vector2(400, 500), {})
			ed.tool.on_release(Vector2(400, 500), {})
			ed.tool.on_move(Vector2(900, 500), {})
			ed.tool.on_press(Vector2(900, 500), {})
			ed.tool.on_release(Vector2(900, 500), {})
			ed.tool.on_move(Vector2(900, 900), {})
		"props":
			var c := EdDialogs.properties_content(ed)
			_show_dialog(ed, tr("Map properties"), c["content"])
		"export":
			var c2 := EdExport.image_content(ed)
			_show_dialog(ed, tr("Export as image"), c2["content"])
		"stress":
			var t0 := Time.get_ticks_msec()
			for i in 30:
				ed.view.pan_by(Vector2(8, 3))
				await get_tree().process_frame
			print("STRESS windowed: 30 pan frames in %d ms" % (Time.get_ticks_msec() - t0))
			ed.set_tool("select")
			ed.select(ed.view.pick_rect(Rect2(500, 500, 800, 600), ["object"]))
	ed.redraw()
	await _frames(6)
	var out := OS.get_environment("DMC_ED_EXPORT")
	if not out.is_empty():
		await EdExport.export_uvtt(ed, out, {"ppc": 50.0, "lighting": false, "grid": false})
		await EdExport.export_image(ed, out.get_basename() + ".png", {"ppc": 40.0, "grid": true, "lighting": true, "format": "png"})


## Native dialogs are separate windows: show their content inside the view for the screenshot.
func _show_dialog(ed: MapEditorView, title: String, content: Control) -> void:
	var p := UI.panel(UI.vbox([UI.h3(title), UI.sep(), content], 10), "Card")
	p.custom_minimum_size.x = UI.s(560)
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.add_child(p)
	ed.add_child(c)
