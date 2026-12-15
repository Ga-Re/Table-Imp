extends Node
## Visual driver (wave 11, KEY fitplay): "Align map …" + the grid switches in the real Play view.
##   FPS_PART=1|2 FPS_LANG=en|de FPS_SIZE=max|min FPS_OUT=/tmp/dmc-shots-w11-fitplay/ \
##   tools/shot.sh play /tmp/dmc-shots-w11-fitplay/last.png 3 '{}' res://tests/fitplay_shot.gd
## Shots <OUT><lang>_<size>_<n>_<what>.png:
##   part 1: 1_question (M8: a token + a wall on the picture — the native dialog's content shown as a card),
##           2_offset (the step bar, loupe, crosshair; the hint "the player display stays frozen"; TV preview open),
##           3_size (SIZE: Two crossings row, "Also save on the picture" ticked), 4_refine (REFINE: handle)
##   part 2: 5_map_menu (right-click on the map: Show grid ⇧G, Grid on TV, Align map …), 6_grid_hidden (after ⇧G: the
##           grid is hidden for this scene, toast), 7_grid_note (a picture scene with an estimated grid: the note's dialog
##           content with "Align map …" / "Open in the library" shown as a card)
##   part 3 (fitplay-fix): 8_menu_placed (right-click on a LOCKED map picture placed during play: the map menu, its
##           "Align map …" aligns that picture), 9_placed_bar (the session on it: "Also save on the picture" offered),
##           10_note_done (estimated picture scene after "Align map …" → Done: grid shown, no grid note, the toast)

var OUT := "/tmp/dmc-shots-w11-fitplay/"
var H: GDScript = load("res://tests/fitsession_host.gd")
var _lang := "en"
var _size := "max"


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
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
		print("FPS shot ", p)


func _picture(name: String) -> Dictionary:
	var im: Image = H.call("make_picture", "square", Vector2(80, 92), Vector2(23, 31), Vector2i(1600, 1200), false)
	var path := App.ws("%s.png" % name)
	im.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": name})


func _scene(title: String, map_id: String) -> Dictionary:
	var c := Campaigns.create_campaign("Fit play shots %s" % title)
	var s := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _map_doc(pic_id: String) -> Dictionary:
	var doc := Model.map("Harbour", 2000, 1500)
	doc["fog"]["enabled"] = false
	doc["grid"]["visible"] = true
	doc["grid"]["px"] = 100.0
	doc["grid"]["opacity"] = 0.5
	var im := Model.map_image(pic_id)
	im["id"] = "bg"
	im["background"] = true
	MapFit.set_factor(im, Vector2(1.17, 1.17))
	im["pos"] = [37.0, 21.0]
	doc["images"].append(im)
	var tk := Model.token("Aria")
	tk["pos"] = [650, 450]
	doc["tokens"].append(tk)
	var w := Model.wall()
	w["points"] = [[300, 300], [900, 300]]
	doc["walls"].append(w)
	return doc


## The content of a native dialog as a card over the view (native windows are not in the screenshot).
func _card(host: Control, title: String, content: Control, buttons: Array) -> PanelContainer:
	if content.get_parent() != null:
		content.get_parent().remove_child(content)
	var card := PanelContainer.new()
	card.theme_type_variation = "Card"
	var row := UI.hbox([UI.spacer()], 8)
	for b: Variant in buttons:
		row.add_child(b)
	card.add_child(UI.margin(UI.vbox([UI.label(title, "H3"), content, row], 14), 18))
	host.add_child(card)
	card.custom_minimum_size.x = UI.s(480)
	await _frames(2)
	card.position = (host.size - card.size) * 0.5
	return card


func run() -> void:
	if not OS.get_environment("FPS_OUT").is_empty():
		OUT = OS.get_environment("FPS_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_lang = OS.get_environment("FPS_LANG") if not OS.get_environment("FPS_LANG").is_empty() else "en"
	_size = OS.get_environment("FPS_SIZE") if not OS.get_environment("FPS_SIZE").is_empty() else "max"
	var part := OS.get_environment("FPS_PART") if not OS.get_environment("FPS_PART").is_empty() else "1"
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
	var pic := _picture("Harbour map")
	var item := Library.create_item("map", "Harbour", {"doc": _map_doc(str(pic["id"]))})
	Play.start_scene(_scene("Harbour", str(item["id"])))
	await _frames(12)
	var pv: Control = _find(get_tree().root, "align_bar")
	if pv == null:
		print("ERROR: play view not found")
		return
	var v := Play.get_view()
	v.set_view(Vector2(900, 650), 0.55 if _size == "max" else 0.4)
	match part:
		"1":
			await _part1(pv, v)
		"2":
			await _part2(pv, v)
		"3":
			await _part3(pv, v)


func _part1(pv: Control, v: MapView) -> void:
	var tools: PlayTools = pv.get("tools")
	Play.open_player_preview(Vector2i(640, 400))
	await _frames(6)
	get_window().grab_focus()
	pv.call("start_align", "image", "bg")
	await _frames(4)
	var q := tools.fit.question
	if q != null:
		var content: Control = null
		for c in q.get_children():
			if c is VBoxContainer:
				content = c
		if content != null:
			var card := await _card(pv, I18n.t("Align map"), content, [UI.button(I18n.t("Cancel")), UI.primary(I18n.t("Start aligning"))])
			await _snap("1_question", 16)
			card.queue_free()
		tools.fit.confirm_question()
	await _frames(4)
	if not tools.fit_running():
		print("ERROR: no session")
		return
	var s := tools.fit.session
	s.press(s.crosshair + Vector2(10, 10))
	s.motion(s.crosshair + Vector2(31, 22))
	s.release(s.crosshair + Vector2(31, 22))
	await _snap("2_offset", 20)
	s.next()
	s.set_two_mode(true)
	var bar := pv.call("align_bar") as MapFitBar
	if bar != null and bar.option_box(PlayFit.SAVE_OPTION) != null:
		bar.option_box(PlayFit.SAVE_OPTION).button_pressed = true
	s.motion(s.crosshair + Vector2(140, 90))
	await _snap("3_size", 20)
	s.set_two_mode(false)
	s.next()
	s.motion(s.crosshair + Vector2(330, 240))
	await _snap("4_refine", 20)
	tools.fit.cancel()
	Play.close_player_window()
	await _frames(4)


func _part2(pv: Control, v: MapView) -> void:
	var menu: PlayActionMenu = pv.call("action_menu")
	var at := Vector2(1700, 1200)
	menu.open_map(at, v.map_to_screen(at) * 0.0 + Vector2(v.size.x * 0.55, v.size.y * 0.35))
	await _snap("5_map_menu", 20)
	menu.close()
	var e := InputEventKey.new()
	e.keycode = KEY_G
	e.shift_pressed = true
	e.pressed = true
	get_viewport().push_input(e)
	await _snap("6_grid_hidden", 12)
	Play.stop()
	await _frames(4)
	# a picture scene whose grid is only estimated: the grid note in the option bar + its dialog
	var est := _picture("Cave picture")
	var ei := Library.get_item(str(est["id"]))
	(ei["meta"] as Dictionary)["grid_guess"] = 70
	(ei["meta"] as Dictionary).erase("grid_px")
	(ei["meta"] as Dictionary).erase("grid_source")
	(ei["meta"] as Dictionary).erase("align")
	Library.save_item(ei)
	Play.start_scene(_scene("Cave", str(est["id"])))
	await _frames(12)
	var d: AcceptDialog = pv.call("_explain_grid")
	if d != null:
		var content: Control = null
		for c in d.get_children():
			if c is VBoxContainer:
				content = c
		if content != null:
			var card := await _card(pv, I18n.t("Grid of this picture"), content, [UI.button(I18n.t("Cancel")), UI.primary(I18n.t("Align map …"))])
			await _snap("7_grid_note", 16)
			card.queue_free()
		d.hide()
		d.queue_free()
	Play.stop()
	await _frames(4)


func _part3(pv: Control, v: MapView) -> void:
	var tools: PlayTools = pv.get("tools")
	var im: Image = H.call("make_picture", "square", Vector2(70, 70), Vector2(5, 5), Vector2i(700, 560), true)
	var path := App.ws("Island.png")
	im.save_png(path)
	var isl := Library.import_file(path, {"category": "map_image", "name": "Island"})
	var e := Play.items.place(str(isl["id"]), Vector2(1350, 800), "map")
	await _frames(6)
	var rid := str(e.get("id", ""))
	var at := v.item_bounds("runtime", rid).get_center()
	var menu: PlayActionMenu = pv.call("action_menu")
	menu.open_map(at, v.map_to_screen(at))
	await _snap("8_menu_placed", 20)
	menu.close()
	pv.call("align_map_at", at)
	await _frames(4)
	if tools.fit_running():
		var s := tools.fit.session
		s.next()
		await _snap("9_placed_bar", 20)
		tools.fit.cancel()
	await _frames(2)
	Play.stop()
	await _frames(4)
	var est := _picture("Cave picture")
	var ei := Library.get_item(str(est["id"]))
	(ei["meta"] as Dictionary)["grid_guess"] = 70
	(ei["meta"] as Dictionary).erase("grid_px")
	(ei["meta"] as Dictionary).erase("grid_source")
	(ei["meta"] as Dictionary).erase("align")
	Library.save_item(ei)
	Play.start_scene(_scene("Cave", str(est["id"])))
	await _frames(12)
	v = Play.get_view()
	v.set_view(Vector2(800, 600), 0.55 if _size == "max" else 0.4)
	var d: AcceptDialog = pv.call("_explain_grid")
	if d != null:
		d.get_ok_button().pressed.emit()
		d.hide()
		d.queue_free()
	await _frames(4)
	if tools.fit_running():
		var s2 := tools.fit.session
		s2.press(s2.crosshair + Vector2(10, 10))
		s2.motion(s2.crosshair + Vector2(24, 17))
		s2.release(s2.crosshair + Vector2(24, 17))
		tools.fit.done()
	await _snap("10_note_done", 16)
	Play.stop()
	await _frames(4)
