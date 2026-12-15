extends Node
## Visual driver for the wave-7 map properties review fixes (KEY mapprops-fix):
##   tools/shot.sh map_editor /tmp/dmc-shots-w7-mapprops-fix/fitimage.png 40 '{"s": "fitimage"}' res://tests/mapprops_fix_shot.gd
## Scenarios ("s"):
##   fitimage  picture with 140 px cells whose first line is at 37 / 11 px: calibrated, "Image follows grid", then the
##             cell size changed to 100 px → the red map grid must lie exactly on the black picture lines
##   fitgrid   same picture moved to 300 / 200, "Grid follows image" → red grid on the black lines
##   guess     a picture whose cell size is only the importer's guess → info line says "estimated"

const M := {}


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _grid_pic(w: int, h: int, cell: int, ox: int, oy: int, file: String, name: String) -> Dictionary:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color("#c9b98f"))
	var x := ox
	while x < w:
		img.fill_rect(Rect2i(x - 2, 0, 5, h), Color.BLACK)
		x += cell
	var y := oy
	while y < h:
		img.fill_rect(Rect2i(0, y - 2, w, 5), Color.BLACK)
		y += cell
	var path := App.ws(file)
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": name})


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "fitimage"))
	await Library.wait_idle()
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Phase", {"doc": Model.map("Phase", 3000, 2000)})
	ed.open_map(str(item["id"]))
	await _frames(6)
	ed.show_map_properties()
	await _frames(4)
	var p := ed.map_panel
	if scenario == "guess":
		# 1400 × 1400 px at 70 px cells: the importer guesses 200 px
		var g := _grid_pic(1400, 1400, 70, 0, 0, "cave_1400.png", "Cave (no grid in the name)")
		p.set_background(str(g.get("id", "")))
		await _frames(20)
		for key: String in ["general", "background", "grid", "tv", "sounds"]:
			EdMapPanel._folds[key] = key == "background"
		p.rebuild()
		ed.view.fit()
		await _frames(40)
		return
	var pic := _grid_pic(1437, 1131, 140, 37, 11, "grid140_offset.png", "Grid 140 offset 37-11")
	p.set_background(str(pic.get("id", "")))
	await _frames(20)
	ed.set_tool("grid")
	# wave 11 (fiteditor, M11): the calibration is gone — the picture's own cell size + crossing (what it stored)
	p.set_bg("ppc", 140.0)
	p.set_bg("grid_origin", [37.0, 11.0])
	await _frames(4)
	if scenario == "fitgrid":
		p.set_bg("offset", [300.0, 200.0])
		p.set_grid("offset", [0.0, 0.0])
		p.set_fit("grid")
	else:
		p.set_fit("image")
		p.set_grid("px", 100.0)
	await _frames(10)
	var gr: Dictionary = ed.doc["grid"]
	gr["color"] = "#ff0000"
	gr["opacity"] = 1.0
	gr["line_width"] = 2.0
	ed.view.update_grid()
	for key: String in ["general", "background", "grid", "tv", "sounds"]:
		EdMapPanel._folds[key] = key == "background"
	p.rebuild()
	var bg := MapProps.background(ed.doc)
	ed.view.set_view(MapProps.image_xform(bg) * Vector2(37 + 280, 11 + 280), 1.2)
	print("SHOT %s: grid=%s bg=%s" % [scenario, str(ed.doc["grid"]), str(bg)])
	ed.view.queue_redraw()
	await _frames(40)
