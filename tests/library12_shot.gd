extends Node
## Visual driver (wave 12, KEY library): map FILES vs map PICTURES in the real app window (N6 + N7).
##   L12_LANG=en|de L12_SIZE=max|min L12_OUT=/tmp/dmc-shots-w12-library/ \
##   tools/shot.sh library /tmp/dmc-shots-w12-library/last.png 3 '{}' res://tests/library12_shot.gd
## Native dialogs are separate OS windows: their CONTENT is shown in a card of the dialog's size (§6b).
## Shots <OUT><lang>_<size>_<n>_<what>.png:
##   1_maps (rail "Maps": map files with the map badge), 2_map_pictures (rail "Map pictures" + chips, picture badges),
##   3_detail_map ("Background picture: X [Show]"), 4_detail_picture ("Used in 2 maps [Open]"),
##   5_compact (compact list with badges), 6_reuse (the N7 question, one map), 7_reuse_several, 8_picker (scene map
##   picker: map files first, chip row), 9_editor_tab (library-fix: map editor palette "Map pictures" = the library rule,
##   incl. an "object" picture whose default layer is Maps)

var OUT := "/tmp/dmc-shots-w12-library/"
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
	# integrate (wave 12): a windowed (minimum size) window that macOS does not show on screen gets no frame_post_draw —
	# draw it ourselves (as scenecomp_shot does)
	RenderingServer.force_draw(false)
	RenderingServer.force_draw(false)
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("SHOT ", OUT + tag + "_" + name + ".png")


func _picture(name: String, seed_v: int, dark: bool, cat: String = "map_image") -> Dictionary:
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(70, 70), Vector2.ZERO, Vector2i(1400, 980), dark)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	# a few coloured "rooms" so the thumbnails look like battle maps
	for i in 7:
		var c := Color.from_hsv(rng.randf(), 0.35 + rng.randf() * 0.3, 0.45 + rng.randf() * 0.35)
		var r := Rect2i(rng.randi_range(0, 1000), rng.randi_range(0, 700), rng.randi_range(140, 420), rng.randi_range(140, 300))
		im.fill_rect(r, c)
	var p := _tmp.path_join(name + ".png")
	im.save_png(p)
	return Library.import_file(p, {"category": cat})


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
	if not OS.get_environment("L12_OUT").is_empty():
		OUT = OS.get_environment("L12_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_tmp = App.cache_dir("library12_shot")
	Store.ensure_dir(_tmp)
	var lang := OS.get_environment("L12_LANG") if not OS.get_environment("L12_LANG").is_empty() else "en"
	var size := OS.get_environment("L12_SIZE") if not OS.get_environment("L12_SIZE").is_empty() else "max"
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
	await Library.wait_idle()
	OS.low_processor_usage_mode = false
	# seed: map pictures, a video map, maps made from pictures (same thumbnails!), a drawn map
	var camp := _picture("Bandit camp", 3, false)
	var crypt := _picture("Crypt of bones", 7, true)
	var harbour := _picture("Harbour 30x20", 11, false)
	_picture("Forest road", 17, false)
	_picture("Sewer junction", 23, true)
	var tower := _picture("Ruined tower (default layer Maps)", 29, false, "object")
	tower["defaults"] = {"frame": "map"}
	Library.save_item(tower)
	var vid := Library.create_item("video", "Lava cave (animated)", {"category": "map_video", "meta": {"w": 1920, "h": 1080}})
	var m1 := CampaignOps.create_map_from_asset(Library.get_item(str(camp["id"])), "Bandit camp")
	var m2 := CampaignOps.create_map_from_asset(Library.get_item(str(camp["id"])), "Bandit camp – after the raid")
	CampaignOps.create_map_from_asset(Library.get_item(str(crypt["id"])), "Crypt of bones")
	CampaignOps.create_map_from_asset(Library.get_item(str(harbour["id"])), "Harbour")
	CampaignOps.create_map_from_asset(vid, "Lava cave")
	Library.create_item("map", "Drawn tavern", {"doc": Model.map("Drawn tavern", 2000, 1400)})
	App.navigate("library", {"kind": "map"})
	await _frames(20)
	await Library.wait_idle()
	var lv := _library_view()
	if lv == null:
		return
	var browser: AssetBrowser = lv.get("_browser")
	browser.set_icon_size(120)
	await get_tree().create_timer(1.2).timeout      # thumbnails (worker)
	await _shot("1_maps")
	lv.call("open", {"kind": "map_image"})
	await get_tree().create_timer(1.0).timeout
	await _shot("2_map_pictures")
	lv.call("open", {"kind": "map", "item_id": str(m1["id"])})
	await get_tree().create_timer(0.8).timeout
	await _shot("3_detail_map")
	lv.call("open", {"kind": "map_image", "item_id": str(camp["id"])})
	await get_tree().create_timer(0.8).timeout
	await _shot("4_detail_picture")
	browser.set_icon_size(48)
	await get_tree().create_timer(1.0).timeout
	await _shot("5_compact")
	browser.set_icon_size(120)
	# the N7 question (one map / several maps) — content in a card of the dialog's width
	var one := LibMapReuse.new()
	one.setup(str(crypt["id"]))
	var layer := _card(one, 520, 0, I18n.t("This picture is already a map"))
	await _shot("6_reuse")
	layer.queue_free()
	var several := LibMapReuse.new()
	several.setup(str(camp["id"]))
	layer = _card(several, 520, 0, I18n.t("This picture is already a map"))
	await _shot("7_reuse_several")
	layer.queue_free()
	await _frames(2)
	# the scene map picker: map files first, pictures under their own chip (content of the picker dialog)
	AssetPicker.pick_map(lv, func(_it: Dictionary) -> void: pass, I18n.t("Choose a map, map image or video"))
	await _frames(4)
	var dlg: AcceptDialog = null
	for c in get_tree().root.get_children():
		if c is ConfirmationDialog and not c.is_queued_for_deletion():
			dlg = c
	if dlg != null:
		var content: Control = dlg.get_child(dlg.get_child_count() - 1) as Control
		for c in dlg.get_children():
			if c is VBoxContainer:
				content = c
		dlg.hide()
		dlg.remove_child(content)
		content.custom_minimum_size = Vector2.ZERO
		layer = _card(content, 800, 520, I18n.t("Choose a map, map image or video"))
		await get_tree().create_timer(1.0).timeout
		await _shot("8_picker")
		layer.queue_free()
		dlg.queue_free()
	# library-fix: the map editor's palette tab "Map pictures" lists what the library's rail lists (Library.is_map_picture)
	App.navigate("map_editor", {"map_id": str(m1["id"])})
	await _frames(20)
	var ed: MapEditorView = null
	for n in get_tree().root.find_children("*", "MapEditorView", true, false):
		ed = n as MapEditorView
	if ed != null:
		ed.show_dock_tab("assets")
		await _frames(4)
		var box: Node = ed.find_child("assets", true, false)
		for b in box.find_children("*", "Button", true, false):
			if (b as Button).toggle_mode and (b as Button).text == I18n.t("Map pictures"):
				(b as Button).pressed.emit()
				(b as Button).button_pressed = true
		await get_tree().create_timer(1.2).timeout
		await _shot("9_editor_tab")
	if m2.is_empty():
		print("seed failed")
