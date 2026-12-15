extends Node
## Visual driver for the wave-8 map gaps (KEY mapgap):
##   tools/shot.sh map_editor /tmp/dmc-shots-w8-mapgap/en/rot.png 40 '{"s": "rot"}' res://tests/mapgap_shot.gd
## Scenarios ("s"):
##   rot     Map tab: 70 px picture "from the file" rotated by 30° (ppc field with its source, rotation field +
##           chips, grid crossing row, disabled fit chips), map shows the tilted picture
##   calrot  two-click calibration running on the 30° picture: live preview of the picture's own tilted grid
##   hex     hex picture, two-click hex calibration running (hex preview)
##   detect  gridded picture without a size in its name chosen as background of an empty map → detected grid
##   ghost   two levels: the level below has painted terrain, a cave and composites; shown dimmed under the upper
##   lib     library view with the detected picture selected (detail: grid row "detected · confidence")
##   min     rot at the minimum window (1100 × 680)
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.

const M := {}
const Pics := preload("res://tests/mapgap_detect_test.gd")


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and ((n.get_script() as Script).get_global_name() == cls or (n.get_script() as Script).resource_path == cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


## Battle map picture with a grid: floor, walls, a few crates; cells of `cell` px.
func _picture(name: String, w: int, h: int, cell: float, off: Vector2, file: String) -> Dictionary:
	var img := Pics.make(w, h, cell, off, {"texture": true, "alpha": 0.55, "thick": 2, "seed": 4})
	for wall: Rect2i in [Rect2i(0, 0, w, 30), Rect2i(0, 0, 30, h), Rect2i(w - 30, 0, 30, h), Rect2i(0, h - 30, w, 30), Rect2i(w / 3, 0, 30, h / 2)]:
		img.fill_rect(wall, Color("#2a2520"))
	img.fill_rect(Rect2i(int(off.x + cell * 2), int(off.y + cell * 2), int(cell * 2), int(cell)), Color("#5b3b22"))
	var path := App.ws(file)
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": name})


## A picture with a pointy-top hex grid (cells of `px` px).
func _hex_picture(w: int, h: int, px: float) -> Dictionary:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color("#7f8a5c"))
	var grid := {"type": "hex_h", "px": px, "offset": [20.0, 10.0]}
	var col := Color("#2f3324")
	for cy in range(-1, int(h / (px * MapGeo.HEX_H)) + 2):
		for cx in range(-1, int(w / px) + 2):
			var c := MapGeo.cell_center(Vector2i(cx, cy), grid)
			for k in 6:
				var a := c + Vector2(cos(PI / 6.0 + k * PI / 3.0), sin(PI / 6.0 + k * PI / 3.0)) * MapGeo.HEX_R * px
				var b := c + Vector2(cos(PI / 6.0 + (k + 1) * PI / 3.0), sin(PI / 6.0 + (k + 1) * PI / 3.0)) * MapGeo.HEX_R * px
				for i in 40:
					var p := a.lerp(b, i / 40.0)
					if p.x >= 1 and p.y >= 1 and p.x < w - 2 and p.y < h - 2:
						img.fill_rect(Rect2i(int(p.x), int(p.y), 2, 2), col)
	var path := App.ws("overland_hex.png")
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": "Overland hexes"})


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "rot"))
	if scenario == "min":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(8)
		scenario = "rot"
	await Library.wait_idle()
	if scenario == "lib":
		await _lib()
		return
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Crypt", {"doc": Model.map("Crypt", 3200, 2400)})
	ed.open_map(str(item["id"]))
	await _frames(6)
	ed.show_map_properties()
	await _frames(4)
	var p := ed.map_panel
	match scenario:
		"rot", "calrot":
			var pic := _picture("Crypt 20x14", 1400, 980, 70.0, Vector2.ZERO, "crypt_20x14.png")
			p.set_background(str(pic.get("id", "")))
			p.set_bg("offset", [0.0, 0.0])
			p.set_bg("rotation", 30.0)
			ed.doc["grid"]["px"] = 70.0
			ed.view.update_grid()
			await _frames(4)
			ed.view.fit()
			if scenario == "calrot":
				ed.align_background()   # wave 11 (fiteditor, M11): "Align map …" replaced the calibration
				if ed.fit.question != null:
					ed.fit.confirm_question()
				p.reveal("background")
			else:
				p.reveal("background")
		"hex":
			var hp := _hex_picture(1600, 1100, 90.0)
			p.set_background(str(hp.get("id", "")))
			p.set_grid("type", "hex_h")
			await _frames(4)
			ed.view.fit()
			ed.align_background()   # wave 11 (fiteditor, M11): "Align map …" replaced the hex calibration
			if ed.fit.question != null:
				ed.fit.confirm_question()
			p.reveal("background")
		"detect":
			var path := App.ws("ruins.png")
			Pics.make(1500, 1100, 100.0, Vector2(30, 40), {"texture": true, "alpha": 0.5, "thick": 2}).save_png(path)
			var it := Library.import_file(path, {"category": "map_image", "name": "Ruins"})
			ed.load_doc(Model.map("Ruins", 1000, 800))
			await _frames(2)
			p.set_background(str(it.get("id", "")))
			for i in 240:
				if not Library.is_detecting_grid(str(it.get("id", ""))):
					break
				await get_tree().process_frame
			await _frames(4)
			ed.view.fit()
			p.reveal("background")
		"ghost":
			await _ghost(ed)
	ed.view.queue_redraw()
	await _frames(30)


func _ghost(ed: MapEditorView) -> void:
	var doc := Model.map("Keep", 2400, 1600)
	doc["grid"]["px"] = 100.0
	ed.load_doc(doc)
	await _frames(4)
	# lower level: painted terrain (two slots), a cave, composites (torches / braziers of the starter content)
	ed.doc["terrain"]["enabled"] = true
	if (ed.doc["terrain"]["slots"] as Array).is_empty():
		(ed.doc["terrain"]["slots"] as Array).append(Model.terrain_slot("dirt"))
		(ed.doc["terrain"]["slots"] as Array).append(Model.terrain_slot("cobblestone"))
	ed.view.update_terrain()
	await _frames(2)
	ed.view.terrain.fill_polygon(PackedVector2Array([Vector2(200, 200), Vector2(1300, 200), Vector2(1300, 900), Vector2(200, 900)]), 1)
	ed.view.terrain.fill_polygon(PackedVector2Array([Vector2(500, 950), Vector2(1100, 950), Vector2(1100, 1400), Vector2(500, 1400)]), 2)
	ed.mark_paint_dirty("terrain")
	ed.doc["cave"]["enabled"] = true
	ed.view.update_cave()
	await _frames(2)
	ed.view.cave.dig_polygon(PackedVector2Array([Vector2(1500, 300), Vector2(2200, 380), Vector2(2150, 1300), Vector2(1600, 1200)]))
	ed.mark_paint_dirty("cave")
	var comps := Library.query({"kind": "composite"})
	var list: Array = []
	for i in mini(3, comps.size()):
		var o := Model.map_object(str(comps[i]["id"]))
		o["pos"] = [400.0 + i * 300.0, 600.0]
		list.append({"kind": "object", "item": o})
	if not list.is_empty():
		ed.add_items("Torches", list)
	await _frames(10)
	var upper: String = ed.levels.add_level("Upper floor", true)
	await _frames(4)
	# upper level: a few walls only, so the dimmed level below is easy to see
	var w := Model.wall()
	w["points"] = [[300.0, 250.0], [1250.0, 250.0], [1250.0, 850.0], [300.0, 850.0]]
	w["closed"] = true
	ed.add_items("Walls", [{"kind": "wall", "item": w}])
	ed.view.set_show_level_below(true)
	ed.view.set_level_below_alpha(0.55)
	await _frames(8)
	ed.view.fit()
	print("ghost level: %s (upper %s)" % [ed.view.ghost_level(), upper])
	await _frames(60)


func _lib() -> void:
	var path := App.ws("ruins.png")
	Pics.make(1500, 1100, 100.0, Vector2(30, 40), {"texture": true, "alpha": 0.5, "thick": 2}).save_png(path)
	var it := Library.import_file(path, {"category": "map_image", "name": "Ruins"})
	print("lib: imported %d ms" % Time.get_ticks_msec())
	for i in 50:
		if not Library.is_detecting_grid(str(it.get("id", ""))) and str((Library.get_item(str(it.get("id", ""))).get("meta", {}) as Dictionary).get("grid_source", "")) == "detected":
			break
		await get_tree().create_timer(0.1).timeout
	var lv: Node = _find(get_tree().root, "res://library/library_view.gd")
	if lv != null:
		lv.call("_show_item", str(it.get("id", "")))
	print("lib: shown %d ms" % Time.get_ticks_msec())
	await _frames(10)
	print("lib: end %d ms" % Time.get_ticks_msec())
