extends Node
## Visual driver (wave 10, KEY assets): the layer wheel, its Token / Picture follow-up, labels on the canvas, the import
## preview of a folder with mixed files, the "Edit defaults" dialog content and the editor inspector rows.
##   AS_SIZE=max|min AS_OUT=/tmp/dmc-shots-w10-assets/en/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-assets/en/last.png 2 '{}' res://tests/assets_shot.gd
## Shots: <size>_1_wheel (Play: wheel over the map, Props focused with its pill), <size>_2_wheel_char (Token / Picture),
## <size>_3_import (import preview of a folder: thumbnails, sizes from the file names, layers), <size>_4_defaults (edit
## defaults content), <size>_5_editor (map editor inspector of a picture with the new rows). Native dialogs are separate
## OS windows, so the dialog CONTENT is shown in an overlay panel of the view here (ARCHITECTURE §6b).

var OUT := "/tmp/dmc-shots-w10-assets/en/"
var SIZE := "max"


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 14) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("AS shot ", name, " ", img.get_size())


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func _png(path: String, w: int, h: int, body: Color, edge: Color, round_shape: bool) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(w, h) * 0.5
	for y in h:
		for x in w:
			var d := (Vector2(x, y) - c) / c
			var inside := d.length() <= 1.0 if round_shape else (absf(d.x) <= 0.92 and absf(d.y) <= 0.92)
			if inside:
				var rim := (d.length() > 0.86) if round_shape else (absf(d.x) > 0.8 or absf(d.y) > 0.8)
				img.set_pixel(x, y, edge if rim else body.lerp(edge, 0.25 * absf(sin(float(x) * 0.25))))
	img.save_png(path)


func _overlay(content: Control, w: float, h: float) -> PanelContainer:
	var p := UI.panel(UI.margin(content, 14), "Card")
	p.custom_minimum_size = UI.sv(w, h)
	get_tree().root.add_child(p)
	await frames(2)
	var ws := Vector2(get_window().size)
	p.size = Vector2(minf(UI.s(w), ws.x - UI.s(20)), minf(maxf(UI.s(h), p.get_combined_minimum_size().y), ws.y - UI.s(20)))
	p.position = (ws - p.size) * 0.5
	return p


func run() -> void:
	if not OS.get_environment("AS_OUT").is_empty():
		OUT = OS.get_environment("AS_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("AS_SIZE").is_empty():
		SIZE = OS.get_environment("AS_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var seed: GDScript = load("res://tests/play_seed.gd")
	var data: Dictionary = seed.call("seed_all")
	# pictures of a "Finder folder": sizes in the names, a sub-folder, a text file that is not listed
	var dir := App.cache_dir("as_shot").path_join("Dungeon pack")
	DirAccess.make_dir_recursive_absolute(dir.path_join("Tokens"))
	var specs: Array = [["Crate 1x1", 256, 256, Color("#8a5a2b"), Color("#4a2d12"), false], ["Ogre_2x2", 400, 400, Color("#6b8e3d"), Color("#2c3d12"), true],
		["Tokens/Goblin token 1x1", 300, 300, Color("#4f7a3a"), Color("#1d2e12"), true], ["Wagon 2x3", 300, 450, Color("#9b6b3d"), Color("#3b2410"), false],
		["Torch 150dpi", 150, 150, Color("#ffb040"), Color("#7a3a00"), true], ["Cave 20x14", 1400, 980, Color("#4a4f58"), Color("#22252b"), false]]
	var files := PackedStringArray()
	for s: Array in specs:
		var p := dir.path_join("%s.png" % s[0])
		_png(p, s[1], s[2], s[3], s[4], s[5])
		files.append(p)
	Store.write_text(dir.path_join("readme.txt"), "own content")
	var holder := {"r": {}}
	Library.import_finished.connect(func(r: Dictionary) -> void: holder["r"] = r, CONNECT_ONE_SHOT)
	Library.import_paths(PackedStringArray(files.slice(0, 2)), {"silent": true})
	for i in 300:
		if not (holder["r"] as Dictionary).is_empty():
			break
		await frames(1)
	await Library.wait_idle()
	var ids := {}
	for id: Variant in Library.query_ids({"kind": "image"}):
		ids[str(Library.get_item(str(id)).get("name", ""))] = str(id)
	var crate := str(ids.get("Crate 1x1", ""))
	var ogre := str(ids.get("Ogre 2x2", ids.get("Ogre_2x2", "")))
	LibDefaults.save(crate, {"label_mode": "filename"})
	LibDefaults.save(ogre, {"label_mode": "custom", "custom_label": "Ogre (asleep)"})
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	var pv: Control = _find(get_tree().root, "ask_drop_layer")
	if pv == null:
		print("ERROR: play view not found")
		return
	var v := Play.get_view()
	var cell := v.get_cell_px()
	var first: Dictionary = Play.tokens()[0] if not Play.tokens().is_empty() else {}
	var ap := Store.v2(first.get("pos", [600, 600]))
	Play.items.place(crate, ap + Vector2(cell * 2, cell * 1), "prop")
	Play.items.place(ogre, ap + Vector2(cell * -2, cell * 1.5), "prop")
	v.fit_rect(Rect2(ap - Vector2(cell * 5, cell * 3), Vector2(cell * 10, cell * 7)), false)
	Play.items.clear_selection()
	await frames(6)
	# 1: the wheel over the map (as after a library drop), Props preselected
	App.set_setting("play_drop_frame", "prop")
	var at := ap + Vector2(cell * 0.5, -cell * 1.0)
	var wpos: Vector2 = v.get_global_transform_with_canvas() * v.map_to_screen(at)
	var w: LayerWheel = pv.call("ask_drop_layer", [crate], at, wpos, false)
	await snap("1_wheel", 20)
	# 2: Characters → Token / Picture
	if w != null:
		w.choose("character")
		await snap("2_wheel_char", 20)
		w.cancel()
	await frames(10)
	# 3: import preview of the folder (dialog content in an overlay)
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([dir]), {"place": true, "view_key": "play"})
	var ov := await _overlay(panel, 760, 520)
	for i in 300:
		await frames(1)
		if panel.scan_done():
			break
	await frames(4)
	await snap("3_import")
	ov.queue_free()
	await frames(2)
	# 4: edit defaults of the ogre
	var dp := LibDefaultsPanel.new()
	dp.setup([ogre])
	var ov2 := await _overlay(dp, 520, 320)
	await snap("4_defaults")
	ov2.queue_free()
	Play.stop()
	await frames(4)
	# 5: map editor — a picture selected, the inspector with layer / label / GM note / edit defaults
	App.navigate("map_editor", {})
	await frames(10)
	var ed := _find(get_tree().root, "show_map_properties") as MapEditorView
	if ed == null:
		print("ERROR: editor not found")
		return
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	var doc: Dictionary = demo.call("build_doc")
	var item := Library.create_item("map", "Asset demo", {"doc": doc})
	ed.open_map(str(item["id"]))
	await frames(12)
	var placed: Array = ed.assets.place([ogre], ed.view.get_center(), "prop")
	if not placed.is_empty():
		ed.edit("gm note", placed, func(d: Dictionary) -> void: d["gm_note"] = "Wakes up at the first loud noise.")
		ed.select(placed)
		ed.show_dock_tab("inspector")
	await snap("5_editor", 20)
