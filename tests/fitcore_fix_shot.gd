extends Node
## Visual driver (wave 11, KEY fitcore-fix): a HEX picture turned 90° and mirrored, "Image follows grid", then the cell
## size changed (EdMapPanel.follow_grid → refit → MapProps.fit "image") — the picture's black hex centre dots must sit in
## the middle of the red map hexes (before the fix they were half a hex off).
##   FF_LANG=en|de FF_SIZE=max|min FF_OUT=/tmp/dmc-shots-w11-fitcore-fix/ \
##   tools/shot.sh map_editor /tmp/dmc-shots-w11-fitcore-fix/last.png 3 '{}' res://tests/fitcore_fix_shot.gd
## Shot: <OUT><lang>_<size>_hex90.png

var OUT := "/tmp/dmc-shots-w11-fitcore-fix/"
const PPC := Vector2(80, 92)
const ANCHOR := Vector2(17.3, 41.9)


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


func _line(img: Image, a: Vector2, b: Vector2, col: Color) -> void:
	var n := int(ceilf(a.distance_to(b)))
	for i in n + 1:
		var p := a.lerp(b, float(i) / maxf(1.0, n))
		var r := Rect2i(int(p.x) - 1, int(p.y) - 1, 3, 3).intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
		if r.size.x > 0 and r.size.y > 0:
			img.fill_rect(r, col)


## 1600 × 1200 picture with a pointy-top hex lattice of 80 × 92 px cells (per-axis), anchor 17.3 / 41.9: thin dark hex
## outlines and a black dot on every hex centre.
func _hex_pic() -> Dictionary:
	var w := 1600
	var h := 1200
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color("#c9b98f"))
	var unit := {"type": "hex_h", "px": 1.0, "offset": [0.0, 0.0]}
	for cy in range(-1, 16):
		for cx in range(-1, 22):
			var poly := MapGeo.cell_polygon(Vector2i(cx, cy), unit)
			var c := ANCHOR + MapGeo.cell_center(Vector2i(cx, cy), unit) * PPC
			for i in poly.size():
				_line(img, ANCHOR + poly[i] * PPC, ANCHOR + poly[(i + 1) % poly.size()] * PPC, Color("#6b5a3a"))
			var dot := Rect2i(int(c.x) - 6, int(c.y) - 6, 13, 13).intersection(Rect2i(0, 0, w, h))
			if dot.size.x > 0 and dot.size.y > 0:
				img.fill_rect(dot, Color.BLACK)
	var path := App.ws("hex_80x92.png")
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": "Hex 80 × 92"})


func run() -> void:
	if not OS.get_environment("FF_OUT").is_empty():
		OUT = OS.get_environment("FF_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var lang := OS.get_environment("FF_LANG") if not OS.get_environment("FF_LANG").is_empty() else "en"
	var size := OS.get_environment("FF_SIZE") if not OS.get_environment("FF_SIZE").is_empty() else "max"
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var pic := _hex_pic()
	var pid := str(pic.get("id", ""))
	MapFit.save(pid, MapFit.make("hex_h", PPC, ANCHOR, false))
	var item := Library.create_item("map", "Hex 90", {"doc": Model.map("Hex 90", 3000, 2000)})
	ed.open_map(str(item["id"]))
	await _frames(6)
	ed.show_map_properties()
	await _frames(4)
	var p := ed.map_panel
	p.set_background(pid)   # empty map: the record is applied (hex_h grid, stretch, ppc / ppc_y / grid_origin)
	await _frames(10)
	p.set_grid("type", "hex_v")   # rows turned 90° = columns
	p.set_bg("flip_h", true)
	p.set_bg("rotation", 90.0)
	p.set_fit("image")
	p.set_grid("px", 90.0)        # "Image follows grid": follow_grid → refit → MapProps.fit("image")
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
	var nat := Vector2(1600, 1200)
	var rec := MapFit.record(Library.get_item(pid))
	var worst := 0.0
	for f: Vector2 in [Vector2(0.2, 0.2), Vector2(0.5, 0.5), Vector2(0.8, 0.7)]:
		var m := MapFit.xform(bg, nat) * MapFit.record_node(rec, nat * f)
		worst = maxf(worst, m.distance_to(MapGeo.lattice_node(m, gr)))
	print("FF %s %s: grid=%s bg=%s worst centre distance %.3f px %s" % [lang, size, str(gr.get("type")), str({"rot": bg.get("rotation"), "flip_h": bg.get("flip_h"), "scale": bg.get("scale"), "stretch": bg.get("stretch")}), worst, "OK" if worst < 0.05 else "TEST FAIL"])
	ed.view.set_view(MapFit.xform(bg, nat) * (nat * 0.5), 1.3)
	ed.view.queue_redraw()
	await _frames(30)
	OS.low_processor_usage_mode = false
	RenderingServer.force_draw(false)
	var shot := get_tree().root.get_texture().get_image()
	if shot != null:
		shot.save_png(OUT + "%s_%s_hex90.png" % [lang, size])
		print("FF shot ", lang, " ", size, " ", shot.get_size())
