extends Node
## Visual driver (wave 10, KEY assets-fix): the import preview after the review fixes — pictures with a layer, other
## importable files listed "Library only" (unticked on a canvas drop, ticked in the library), the warning + "Also import
## the N files that are not listed" checkbox past the cap; plus a Maps-layer picture dropped in the editor (sized like Play).
##   AF_SIZE=max|min AF_OUT=/tmp/dmc-shots-w10-assets-fix/en/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-assets-fix/en/last.png 2 '{}' res://tests/assetsfix_shot.gd
## Shots: <size>_1_preview_canvas, <size>_2_preview_library, <size>_3_editor_map. Dialog content is shown in an overlay
## (native dialogs are separate OS windows, ARCHITECTURE §6b).

var OUT := "/tmp/dmc-shots-w10-assets-fix/en/"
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
		print("AF shot ", name, " ", img.get_size())


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func _png(path: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	for i in mini(w, h):
		img.set_pixel(i, i, col.darkened(0.5))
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
	if not OS.get_environment("AF_OUT").is_empty():
		OUT = OS.get_environment("AF_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("AF_SIZE").is_empty():
		SIZE = OS.get_environment("AF_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	# a "Finder folder": pictures (sizes in the names), a sound, a ZIP archive, a text file (not importable, not listed)
	var dir := App.cache_dir("af_shot").path_join("Tavern pack")
	DirAccess.make_dir_recursive_absolute(dir.path_join("Sounds"))
	var specs: Array = [["Barrel 1x1", 128, 128, Color("#8a5a2b")], ["Table 2x1", 256, 128, Color("#7a4a22")],
		["Bard token 1x1", 200, 200, Color("#4f6aa0")], ["Tavern 24x16", 1680, 1120, Color("#5a4f45")]]
	for s: Array in specs:
		_png(dir.path_join("%s.png" % s[0]), s[1], s[2], s[3])
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	var pcm := PackedByteArray()
	pcm.resize(4410)
	wav.data = pcm
	wav.save_to_wav(dir.path_join("Sounds/Fireplace.wav"))
	var zp := ZIPPacker.new()
	if zp.open(dir.path_join("Extra props.zip")) == OK:
		zp.start_file("readme.txt")
		zp.write_file("x".to_utf8_buffer())
		zp.close_file()
		zp.close()
	Store.write_text(dir.path_join("readme.txt"), "own content")
	var col := LibDrop.collect_files(PackedStringArray([dir]))
	# as if the folder held more files than the preview lists (the cap is 600): 37 unlisted pictures
	var fake_extra := PackedStringArray()
	for i in 37:
		fake_extra.append(dir.path_join("More/p%02d.png" % i))
	col["extra"] = fake_extra
	col["more"] = true
	var seed: GDScript = load("res://tests/play_seed.gd")
	var data: Dictionary = seed.call("seed_all")
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	# 1: canvas drop (Play): sound + archive listed "Library only", unticked; the unlisted files unticked
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([dir]), {"place": true, "view_key": "play", "collected": col})
	var ov := await _overlay(panel, 760, 520)
	for i in 300:
		await frames(1)
		if panel.scan_done():
			break
	panel.tree.scroll_to_item(panel.tree.get_root().get_child(panel.tree.get_root().get_child_count() - 1))
	await snap("1_preview_canvas")
	ov.queue_free()
	await frames(2)
	# 2: the library's own import: other files and the unlisted ones ticked
	var p2 := LibImportPanel.new()
	p2.setup(PackedStringArray([dir]), {"place": false, "view_key": "library", "collected": col})
	var ov2 := await _overlay(p2, 760, 520)
	for i in 300:
		await frames(1)
		if p2.scan_done():
			break
	p2.tree.scroll_to_item(p2.tree.get_root().get_child(p2.tree.get_root().get_child_count() - 1))
	await snap("2_preview_library")
	ov2.queue_free()
	Play.stop()
	await frames(4)
	# 3: editor — the tavern picture dropped on the Maps layer of an existing map (sized by the asset's grid, live)
	var holder := {"r": {}}
	Library.import_finished.connect(func(r: Dictionary) -> void: holder["r"] = r, CONNECT_ONE_SHOT)
	Library.import_paths(PackedStringArray([dir.path_join("Tavern 24x16.png")]), {"silent": true, "defaults": {"frame": "map"}})
	for i in 300:
		if not (holder["r"] as Dictionary).is_empty():
			break
		await frames(1)
	var tav := str((holder["r"] as Dictionary).get("primary_id", ""))
	App.navigate("map_editor", {})
	await frames(10)
	var ed := _find(get_tree().root, "show_map_properties") as MapEditorView
	if ed == null:
		print("ERROR: editor not found")
		return
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	var doc: Dictionary = demo.call("build_doc")
	var item := Library.create_item("map", "Asset fix demo", {"doc": doc})
	ed.open_map(str(item["id"]))
	await frames(12)
	if not tav.is_empty():
		var placed: Array = ed.assets.place([tav], ed.view.get_center(), "map")
		ed.select(placed)
		ed.show_dock_tab("inspector")
	await snap("3_editor_map", 20)
