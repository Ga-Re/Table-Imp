extends Node
## Visual driver (wave 11, KEY fitlibrary): the library side of "Align map …" in the real app window.
##   FL_LANG=en|de FL_SIZE=max|min FL_OUT=/tmp/dmc-shots-w11-fitlibrary/ FL_PART=1|2 \
##   tools/shot.sh library /tmp/dmc-shots-w11-fitlibrary/last.png 3 '{}' res://tests/fitlibrary_shot.gd
## Native dialogs are separate OS windows (not in a screenshot): their CONTENT is shown in a card of the dialog's size
## over the library view (§6b). Shots <OUT><lang>_<size>_<n>_<what>.png:
##   part 1: 1_dialog_offset, 2_dialog_size, 3_dialog_refine (LibAlignDialog on a library picture)
##   part 2: 4_import_preview (row Align buttons, one aligned), 5_new_map (grid type + Align), 6_update_question,
##           7_library_detail (detail grid row + the "Align map …" banner)

var OUT := "/tmp/dmc-shots-w11-fitlibrary/"
var tag := ""
var _tmp := ""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	OS.low_processor_usage_mode = false
	for n in get_tree().root.get_children():
		if n is CanvasItem:
			(n as CanvasItem).queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("SHOT ", OUT + tag + "_" + name + ".png")


func _png(name: String, type: String, ppc: Vector2, anchor: Vector2, size: Vector2i, dark: bool) -> String:
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", type, ppc, anchor, size, dark)
	var p := _tmp.path_join(name + ".png")
	im.save_png(p)
	return p


## A card of a dialog's size (logical px) centred in the window, holding `content` — what the native dialog shows.
func _card(content: Control, w: float, h: float, title: String) -> Control:
	var layer := Control.new()
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)
	var head := UI.label(title, "H3")
	var box := UI.vbox([head, content], 10)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var card := UI.panel(UI.margin(box, 12), "Card")
	var ws := Vector2(get_window().size) / UI.scale
	var cw := minf(w, ws.x - 40.0)
	var ch := minf(h, ws.y - 40.0) if h > 0.0 else 0.0
	card.custom_minimum_size = UI.sv(cw, ch)
	card.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	card.grow_vertical = Control.GROW_DIRECTION_BOTH
	layer.add_child(card)
	get_tree().root.add_child(layer)
	return layer


func _library_view() -> Control:
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var sc: Variant = n.get_script()
		if sc is Script and (sc as Script).resource_path == "res://library/library_view.gd":
			return n as Control
		stack.append_array(n.get_children())
	return null


func run() -> void:
	if not OS.get_environment("FL_OUT").is_empty():
		OUT = OS.get_environment("FL_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_tmp = App.cache_dir("fitlibrary_shot")
	var lang := OS.get_environment("FL_LANG") if not OS.get_environment("FL_LANG").is_empty() else "en"
	var size := OS.get_environment("FL_SIZE") if not OS.get_environment("FL_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(10)
	App.navigate("library", {})
	await Library.wait_idle()
	OS.low_processor_usage_mode = false
	var part := OS.get_environment("FL_PART")
	# a map picture in the library with its own lattice (aligned slightly off) + a plain one
	var p1 := _png("Crypt of bones 22x16", "square", Vector2(80, 84), Vector2(23, 31), Vector2i(1760, 1344), true)
	var pic := Library.import_file(p1, {"category": "map_image"})
	var pid := str(pic.get("id", ""))
	MapFit.save(pid, MapFit.make("square", Vector2(78, 78), Vector2(10, 12)))
	if part in ["", "1"]:
		var dlg := LibAlignDialog.new()
		dlg.custom_minimum_size = Vector2.ZERO
		var layer := _card(dlg, LibAlignDialog.DIALOG_W, LibAlignDialog.DIALOG_H, I18n.t("Align map – %s") % str(pic.get("name", "")))
		dlg.setup({"item_id": pid, "note": "Done saves the alignment on the library picture. This cannot be undone."})
		var t0 := Time.get_ticks_msec()
		while not dlg.is_ready_to_align() and Time.get_ticks_msec() - t0 < 15000:
			await _frames(1)
		await _frames(6)
		var s := dlg.session
		await _shot("1_dialog_offset")
		s.next()
		var poly := s.highlight_polygon()
		if poly.size() > 2:
			s.motion(poly[2] + Vector2(12, 9))
		await _frames(3)
		await _shot("2_dialog_size")
		s.next()
		s.motion(s.crosshair + Vector2(3.2, 2.2) * s.cell_px())
		await _frames(3)
		await _shot("3_dialog_refine")
		s.cancel()
		await _frames(2)
		layer.queue_free()
		await _frames(2)
	if part in ["", "2"]:
		# 4 import preview: two map pictures (one aligned) + a token
		var a := _png("Harbour 30x20", "square", Vector2(70, 70), Vector2.ZERO, Vector2i(2100, 1400), false)
		var b := _png("Hex steppe", "hex_h", Vector2(90, 90), Vector2(30, 40), Vector2i(1800, 1200), false)
		var c := _png("Goblin token", "square", Vector2(256, 256), Vector2.ZERO, Vector2i(256, 256), true)
		var panel := LibImportPanel.new()
		panel.setup(PackedStringArray([a, b, c]), {"view_key": "library"})
		var layer2 := _card(panel, 760, 520, I18n.t("Import pictures"))
		while not panel.scan_done():
			await _frames(1)
		await _frames(4)
		panel.set_frame(a, "map")
		panel.set_frame(b, "map")
		panel.set_frame(c, "character")
		panel.set_align(a, MapFit.make("square", Vector2(70, 70.5), Vector2(3, 2), false))
		await _shot("4_import_preview")
		layer2.queue_free()
		await _frames(2)
		# 5 new map form, aligned iso
		var iso := Library.import_file(_png("Iso tower", "iso", Vector2(120, 69), Vector2(10, 4), Vector2i(1920, 1104), false), {"category": "map_image"})
		var nm := LibNewMapPanel.new()
		nm.setup(str(iso["id"]))
		var layer3 := _card(nm, 560, 0, I18n.t("New map from image"))
		nm.set_aligned(MapFit.make("iso", Vector2(120, 69.3), Vector2(10, 4), false))
		await _shot("5_new_map")
		layer3.queue_free()
		await _frames(2)
		# 6 the update question: a map with content, a map of it in a scene, a picture scene
		var m1 := CampaignOps.create_map_from_asset(Library.get_item(pid), "Crypt of bones")
		var d1 := Library.load_doc(str(m1["id"]))
		var wall := Model.wall("solid")
		wall["points"] = [[100.0, 100.0], [500.0, 100.0]]
		var tk := Model.token("Ogre")
		tk["pos"] = [150.0, 150.0]
		d1["walls"] = [wall, wall.duplicate(true)]
		d1["tokens"] = [tk]
		Library.save_doc(str(m1["id"]), d1)
		var camp := Campaigns.create_campaign("The Sunless Citadel")
		var ses := Campaigns.create_session(str(camp["id"]), I18n.t("Session %d") % 3)
		var sc := Campaigns.create_scene(str(camp["id"]), str(ses["id"]), "Crypt (picture only)")
		sc["map_id"] = pid
		Campaigns.save_scene(sc)
		var sc2 := Campaigns.create_scene(str(camp["id"]), str(ses["id"]), "Crypt fight")
		sc2["map_id"] = str(m1["id"])
		Campaigns.save_scene(sc2)
		var u := LibAlignUpdate.users(pid)
		var q := LibAlignUpdate.question_content(u)
		var layer4 := _card(q, 560, 0, I18n.t("Update maps and scenes"))
		await _shot("6_update_question")
		layer4.queue_free()
		await _frames(2)
		# 7 the library view: detail of the aligned picture + the import banner
		var lv := _library_view()
		if lv != null:
			lv.call("_show_item", pid)
			await _frames(6)
			LibActionBanner.show_on(lv, I18n.t("“%s” imported. Align its grid now?") % "Harbour 30x20", I18n.t("Align map …"), Callable(), 0.0)
			await _frames(6)
			await _shot("7_library_detail")
	if part == "3":
		# comparison: the detail of a starter picture without a grid row (layout of the pane at this size)
		var lv2 := _library_view()
		var ids := Library.query_ids({"kind": "image", "category": "object"})
		if lv2 != null and not ids.is_empty():
			lv2.call("_show_item", ids[0])
			await _frames(6)
			await _shot("8_detail_object")
