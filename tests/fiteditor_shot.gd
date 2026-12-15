extends Node
## Visual driver (wave 11, KEY fiteditor): "Align map …" in the real map editor.
##   FE_PART=1|2|3 FE_LANG=en|de FE_SIZE=max|min FE_OUT=/tmp/dmc-shots-w11-fiteditor/ \
##   tools/shot.sh map_editor /tmp/dmc-shots-w11-fiteditor/last.png 3 '{}' res://tests/fiteditor_shot.gd
## Shots <OUT><lang>_<size>_<n>_<what>.png:
##   part 1: 1_banner (M4: new map from a picture → banner "Align map …"), 2_offset (OFFSET: crosshair, loupe 3×, bar)
##   part 2: 3_size (SIZE: highlighted cell, loupe on the pointer), 4_refine (REFINE: handle + lever, aspect lock off)
##   part 3: 5_question (M8 warning + "Switch the map grid to …", the native dialog's content shown as a card),
##           6_maptab (Map tab: "Align map …" / "Apply the picture's alignment", Grid section without calibration),
##           7_gridtool (grid tool options: pure grid settings + the cross-link)
##   part 4 (fiteditor-fix): 8_create_hex ("Create from image" of a picture with a hex_h record: the new map's hex grid
##           lies on the picture's hexes, banner "placed with its saved alignment"), 9_grid_from_image (image tool "Grid
##           from image" without a known cell size: the toast points to "Align map …" and the tool starts)

var OUT := "/tmp/dmc-shots-w11-fiteditor/"
var H: GDScript = load("res://tests/fitsession_host.gd")
var _lang := "en"
var _size := "max"
var ed: MapEditorView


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


func _snap(name: String, settle: int = 20) -> void:
	await _frames(settle)
	OS.low_processor_usage_mode = false
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		var p := OUT.path_join("%s_%s_%s.png" % [_lang, _size, name])
		img.save_png(p)
		print("FE shot ", p)


## A 1600 × 1200 parchment picture with a square lattice of 80 × 92 px cells (anchor 23 / 31) — imported.
func _picture(name: String, type: String = "square") -> Dictionary:
	var im: Image = H.call("make_picture", type, Vector2(80, 92) if type == "square" else Vector2(90, 90), Vector2(23, 31), Vector2i(1600, 1200), false)
	var path := App.ws("%s.png" % name)
	im.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": name})


func run() -> void:
	if not OS.get_environment("FE_OUT").is_empty():
		OUT = OS.get_environment("FE_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_lang = OS.get_environment("FE_LANG") if not OS.get_environment("FE_LANG").is_empty() else "en"
	_size = OS.get_environment("FE_SIZE") if not OS.get_environment("FE_SIZE").is_empty() else "max"
	var part := OS.get_environment("FE_PART") if not OS.get_environment("FE_PART").is_empty() else "1"
	App.set_language(_lang)
	var win := get_window()
	if _size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	ed = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	match part:
		"1":
			await _part1()
		"2":
			await _part2()
		"4":
			await _part4()
		_:
			await _part3()


func _new_map(pic: Dictionary) -> void:
	ed.create_map("Harbour", 20, 15, 100.0, pic)
	await _frames(10)
	ed.edit_section("grid", "grid", func() -> void:
		ed.doc["grid"]["px"] = 100.0
		ed.doc["grid"]["offset"] = [0.0, 0.0]
		ed.doc["grid"]["opacity"] = 0.0)
	var bg := MapProps.background(ed.doc)
	ed.hist.begin("off")
	ed.hist.touch("image", str(bg["id"]))
	bg["pos"] = [-31.0, -17.0]
	bg["scale"] = 1.17
	ed.view.update_item("image", str(bg["id"]))
	ed.hist.commit()
	await _frames(4)


func _start() -> void:
	var bg := MapProps.background(ed.doc)
	ed.view.set_view(Vector2(760, 560), 0.9)
	await _frames(4)
	ed.begin_align("image", str(bg["id"]))
	if ed.fit.question != null:
		ed.fit.confirm_question()
	await _frames(4)


func _part1() -> void:
	var pic := _picture("Harbour 20x15")
	await _new_map(pic)
	ed.offer_align()   # the banner (create_map offered it before the test offset; show it again for the shot)
	await _snap("1_banner", 30)
	await _start()
	var s := ed.fit.session
	var c := s.crosshair
	s.press(c + Vector2(40, 30))
	s.motion(c + Vector2(52, 36))
	s.release(c + Vector2(52, 36))
	await _snap("2_offset", 30)


func _part2() -> void:
	var pic := _picture("Harbour 20x15")
	await _new_map(pic)
	await _start()
	var s := ed.fit.session
	s.next()
	var poly := s.highlight_polygon()
	if poly.size() > 2:
		s.motion(poly[2] + Vector2(6, 4))
	await _snap("3_size", 30)
	s.next()
	var h := s.handle_map()
	if h.is_finite():
		s.press(h)
		s.motion(h + Vector2(14, -9))
	await _snap("4_refine", 30)


func _part3() -> void:
	var pic := _picture("Hex harbour", "hex_h")
	MapFit.save(str(pic["id"]), MapFit.make("hex_h", Vector2(90, 90), Vector2(23, 31)))
	await _new_map(Library.get_item(str(pic["id"])))
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = "square")
	var w := Model.wall()
	w["points"] = [[300.0, 300.0], [900.0, 300.0], [900.0, 700.0]]
	var t := Model.token("Aria")
	t["pos"] = [550.0, 450.0]
	ed.add_items("add", [{"kind": "wall", "item": w}, {"kind": "token", "item": t}], false)
	await _frames(4)
	ed.view.set_view(Vector2(760, 560), 0.6)
	var bg := MapProps.background(ed.doc)
	ed.begin_align("image", str(bg["id"]))
	await _frames(4)
	# the native question window is not in the screenshot: show its content as a card in the middle of the editor
	var q := ed.fit.question
	if q != null:
		var content: Control = null
		for c in q.get_children():
			if c is VBoxContainer:
				content = c
		if content != null:
			q.remove_child(content)
			var card := PanelContainer.new()
			card.theme_type_variation = "Card"
			var title := UI.label(I18n.t("Align map"), "H3")
			var buttons := UI.hbox([UI.spacer(), UI.button(I18n.t("Cancel")), UI.primary(I18n.t("Start aligning"))], 8)
			card.add_child(UI.margin(UI.vbox([title, content, buttons], 14), 18))
			ed.add_child(card)
			card.custom_minimum_size.x = UI.s(480)
			await _frames(2)
			card.position = (ed.size - card.size) * 0.5
			await _snap("5_question", 20)
			card.queue_free()
		q.hide()
		q.queue_free()
		ed.fit.question = null
	await _frames(2)
	ed.show_map_properties("background")
	for key: String in ["general", "background", "grid", "tv", "sounds"]:
		EdMapPanel._folds[key] = key in ["background", "grid"]
	ed.map_panel.rebuild()
	await _frames(6)
	ed.map_panel.reveal("background")
	await _snap("6_maptab", 20)
	ed.map_panel.reveal("grid")
	await _snap("6b_maptab_grid", 20)
	ed.set_tool("grid")
	ed.show_dock_tab("tool")
	await _snap("7_gridtool", 20)


func _part4() -> void:
	var pic := _picture("Hex harbour", "hex_h")
	MapFit.save(str(pic["id"]), MapFit.make("hex_h", Vector2(90, 90), Vector2(23, 31)))
	ed.create_map("Hex harbour", 20, 15, 100.0, Library.get_item(str(pic["id"])))
	await _frames(10)
	ed.edit_section("grid", "grid", func() -> void:
		ed.doc["grid"]["opacity"] = 0.85
		ed.doc["grid"]["color"] = "#ff3060")
	ed.view.set_view(Vector2(420, 330), 1.6)
	await _snap("8_create_hex", 30)
	var im := Image.create(1400, 1000, false, Image.FORMAT_RGB8)
	im.fill(Color(0.55, 0.47, 0.36))
	var path := App.ws("Plain cave.png")
	im.save_png(path)
	var plain := Library.import_file(path, {"category": "map_image", "name": "Plain cave"})
	await Library.wait_idle()
	ed.create_map("Plain cave", 14, 10, 100.0, Library.get_item(str(plain["id"])))
	await _frames(10)
	for b: Node in ed.map_host.find_children("*", "LibActionBanner", true, false):
		b.queue_free()
	var bg := MapProps.background(ed.doc)
	ed.view.set_view(Vector2(700, 500), 0.8)
	ed.set_tool("image")
	ed.select([{"kind": "image", "id": str(bg["id"])}])
	ed.get_tool("image").call("use_image_grid", str(bg["id"]))
	if ed.fit.question != null:
		ed.fit.confirm_question()
	await _snap("9_grid_from_image", 12)
