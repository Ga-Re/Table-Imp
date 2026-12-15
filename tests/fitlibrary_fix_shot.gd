extends Node
## Visual driver (wave 11, KEY fitlibrary-fix): what the review fixes changed on screen.
##   FLF_LANG=en|de FLF_SIZE=max|min FLF_OUT=/tmp/dmc-shots-w11-fitlibrary-fix/ \
##   tools/shot.sh library /tmp/dmc-shots-w11-fitlibrary-fix/last.png 3 '{}' res://tests/fitlibrary_fix_shot.gd
## Native dialogs are separate OS windows: their CONTENT is shown in a card of the dialog's size (§6b). Shots
## <OUT><lang>_<size>_<n>_<what>.png:
##   1_dialog_two_crossings  the library dialog in SIZE with "Two crossings" on: "Free rotation" disabled (#4)
##   2_update_question       the M6 question for a map with walls + a HELD picture scene (#1 texts)
##   3_library_detail        the detail of an aligned map picture: size line "… cells · aligned", grid type line (#5)
##   4_detail_object         a starter object's detail (the pane width at this window size, #5)

var OUT := "/tmp/dmc-shots-w11-fitlibrary-fix/"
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
	card.custom_minimum_size = UI.sv(minf(w, ws.x - 40.0), minf(h, ws.y - 40.0) if h > 0.0 else 0.0)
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
	if not OS.get_environment("FLF_OUT").is_empty():
		OUT = OS.get_environment("FLF_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_tmp = App.cache_dir("fitlibrary_fix_shot")
	var lang := OS.get_environment("FLF_LANG") if not OS.get_environment("FLF_LANG").is_empty() else "en"
	var size := OS.get_environment("FLF_SIZE") if not OS.get_environment("FLF_SIZE").is_empty() else "max"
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
	var p1 := _png("Crypt of bones 22x16", "square", Vector2(80, 84), Vector2(23, 31), Vector2i(1760, 1344), true)
	var pic := Library.import_file(p1, {"category": "map_image"})
	var pid := str(pic.get("id", ""))
	MapFit.save(pid, MapFit.make("square", Vector2(80, 84), Vector2(23, 31), false))
	# 1 the dialog, SIZE step, Two crossings on → the cells row with "Free rotation" (disabled in the library)
	var dlg := LibAlignDialog.new()
	dlg.custom_minimum_size = Vector2.ZERO
	var layer := _card(dlg, LibAlignDialog.DIALOG_W, LibAlignDialog.DIALOG_H, I18n.t("Align map – %s") % str(pic.get("name", "")))
	dlg.setup({"item_id": pid, "note": "Done saves the alignment on the library picture. This cannot be undone."})
	var t0 := Time.get_ticks_msec()
	while not dlg.is_ready_to_align() and Time.get_ticks_msec() - t0 < 15000:
		await _frames(1)
	await _frames(4)
	if dlg.is_ready_to_align():
		# what _start does after the host opened (the card path skips the native dialog, not _start)
		dlg.session.next()
		dlg.host.bar.sync(dlg.session)
		var two := dlg.host.bar.button("two") if dlg.host.bar.has_method("button") else null
		if two is BaseButton:
			(two as BaseButton).button_pressed = true
		else:
			dlg.session.set_two_mode(true)
			dlg.host.bar.sync(dlg.session)
		await _frames(20)
	await _shot("1_dialog_two_crossings")
	if dlg.session != null:
		dlg.session.cancel()
	await _frames(2)
	layer.queue_free()
	await _frames(2)
	# 2 the update question: a map with walls / a token, a HELD picture scene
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
	sc = Campaigns.find_scene(str(sc["id"]))
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), {"map_id": pid, "map": {"tokens": [tk.duplicate(true)]}})
	var old := LibAlignUpdate.save_held(pid, MapFit.make("square", Vector2(80, 96), Vector2(23, 31), false))
	var q := LibAlignUpdate.question_content(LibAlignUpdate.pending_users(pid, old))
	var layer2 := _card(q, 560, 0, I18n.t("Update maps and scenes"))
	await _shot("2_update_question")
	layer2.queue_free()
	await _frames(2)
	# 3 the library detail of the aligned picture
	var lv := _library_view()
	if lv != null:
		lv.call("_show_item", pid)
		await _frames(8)
		await _shot("3_library_detail")
		var ids := Library.query_ids({"kind": "image", "category": "object"})
		if not ids.is_empty():
			lv.call("_show_item", ids[0])
			await _frames(8)
			await _shot("4_detail_object")
