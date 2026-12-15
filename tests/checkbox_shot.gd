extends Node
## Visual driver (wave 12, KEY checkbox, N9): the app's own check boxes, radios and switches.
##   CB_LANG=en|de CB_SIZE=max|min CB_OUT=/tmp/dmc-shots-w12-checkbox/ \
##   tools/shot.sh settings /tmp/dmc-shots-w12-checkbox/last.png 3 '{}' res://tests/checkbox_shot.gd
## Shots <OUT><lang>_<size>_<n>.png:
##   1_settings_list   settings page, the UI-scale OptionButton list open (radio items)
##   2_gallery_menu    boxes / radios / switches (on, off, disabled) on BG, SURFACE, Card, SURFACE3, Inset
##                     panels + a PopupMenu with check and radio items (embedded so the shot sees it)
##   3_editor_form     map editor inspector of a light (EdForm check boxes)
##   4_import_tree     library import preview (Tree check cells, one unticked)
##   5_fitbar          "Align map …" bar (Lock aspect / Show grid / Free rotation / option)
##   6_sync            notes sync panel (switches)
##   7_outliner_menu   (checkbox-fix) editor outliner item menu of an attached object: the constraint rows are real
##                     check rows (theme box) — before: faked "check" / "square" icons
##   8_campaign_toggles (checkbox-fix) scene-audio layer on/off + handout "Shown" = the app's box; the session
##                     checklist keeps its green circle (N9)

var OUT := "/tmp/dmc-shots-w12-checkbox/"
var tag := "en_max"
var _overlay_node: Control = null


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String, wait: int = 12) -> void:
	await _frames(wait)
	OS.low_processor_usage_mode = false
	# integrate (wave 12): a windowed (minimum size) window that macOS does not show on screen gets no frame_post_draw —
	# draw it ourselves (as scenecomp_shot does)
	RenderingServer.force_draw(false)
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("CB shot ", name, " ", img.get_size())


func _find_script(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find_script(c, cls)
		if r != null:
			return r
	return null


func _find_class(n: Node, cls: String, out: Array) -> void:
	if n.get_class() == cls:
		out.append(n)
	for c in n.get_children():
		_find_class(c, cls, out)


func _overlay(content: Control, w: float, h: float) -> void:
	_unmount()
	var p := UI.panel(UI.margin(content, 14), "Card")
	p.custom_minimum_size = UI.sv(w, h)
	get_tree().root.add_child(p)
	await _frames(2)
	var ws := Vector2(get_window().size)
	p.size = Vector2(minf(UI.s(w), ws.x - UI.s(20)), minf(maxf(UI.s(h), p.get_combined_minimum_size().y), ws.y - UI.s(20)))
	p.position = (ws - p.size) * 0.5
	_overlay_node = p


func _unmount() -> void:
	if _overlay_node != null:
		_overlay_node.queue_free()
		_overlay_node = null


func run() -> void:
	if not OS.get_environment("CB_OUT").is_empty():
		OUT = OS.get_environment("CB_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var lang := OS.get_environment("CB_LANG") if not OS.get_environment("CB_LANG").is_empty() else "en"
	var size := OS.get_environment("CB_SIZE") if not OS.get_environment("CB_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(8)
	OS.low_processor_usage_mode = false
	get_tree().root.gui_embed_subwindows = true   # popups inside the root viewport, so the shot sees them
	await _settings()
	await _gallery()
	await _editor()
	await _import_tree()
	await _fitbar()
	await _sync()
	await _outliner_menu()
	await _campaign_toggles()
	get_tree().root.gui_embed_subwindows = false


# ---------------------------------------------------------------- 1

func _settings() -> void:
	App.navigate("settings", {})
	await _frames(8)
	var opts: Array = []
	_find_class(get_tree().root, "OptionButton", opts)
	var scale_opt: OptionButton = null
	for o: OptionButton in opts:
		if o.is_visible_in_tree() and o.item_count == 5:
			scale_opt = o
	if scale_opt == null and not opts.is_empty():
		scale_opt = opts[0]
	if scale_opt != null:
		scale_opt.show_popup()
	await _shot("1_settings_list")
	if scale_opt != null:
		scale_opt.get_popup().hide()


# ---------------------------------------------------------------- 2

func _row_for(bg_name: String, panel: Control) -> Control:
	var group := ButtonGroup.new()
	var r1 := CheckBox.new()
	r1.text = tr("Keep the footprint on the map") if bg_name == "Card" else "Radio A"
	r1.button_group = group
	r1.button_pressed = true
	var r2 := CheckBox.new()
	r2.text = "Radio B"
	r2.button_group = group
	var d1 := UI.check(tr("GM only"), true)
	d1.disabled = true
	var d2 := UI.check(tr("Loop"), false)
	d2.disabled = true
	var s3 := UI.toggle("", false)
	s3.disabled = true
	var row := UI.flow([UI.label(bg_name, "Small"), UI.check(tr("Switched on"), true), UI.check(tr("Random"), false), d1, d2,
		r1, r2, UI.toggle(tr("Sync when the app starts"), true), UI.toggle("", false), s3], 14)
	panel.add_child(UI.margin(row, 10))
	return panel


func _gallery() -> void:
	var col := UI.vbox([], 10)
	var bg := PanelContainer.new()
	bg.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 8))
	col.add_child(_row_for("BG", bg))
	var surf := PanelContainer.new()
	col.add_child(_row_for("SURFACE", surf))
	col.add_child(_row_for("Card", UI.panel(null, "Card")))
	var s3 := PanelContainer.new()
	s3.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE3, 8))
	col.add_child(_row_for("SURFACE3", s3))
	col.add_child(_row_for("Inset", UI.panel(null, "Inset")))
	await _overlay(col, 1000, 420)
	_overlay_node.position.y = UI.s(20)
	await _frames(2)
	var pm := PopupMenu.new()
	pm.add_check_item(tr("Show grid"))
	pm.set_item_checked(0, true)
	pm.add_check_item(tr("Grid on TV"))
	pm.add_separator()
	pm.add_radio_check_item("Square")
	pm.set_item_checked(3, true)
	pm.add_radio_check_item("Hex")
	pm.add_radio_check_item("Iso")
	pm.add_separator()
	pm.add_check_item(tr("GM only"))
	pm.set_item_disabled(7, true)
	pm.add_item(tr("Edit"))
	get_tree().root.add_child(pm)
	var below := _overlay_node.position + Vector2(UI.s(40), _overlay_node.size.y + UI.s(16))
	pm.popup(Rect2i(Vector2i(below), Vector2i.ZERO))
	await _frames(2)
	await _shot("2_gallery_menu")
	pm.queue_free()
	_unmount()


# ---------------------------------------------------------------- 3

func _editor() -> void:
	App.navigate("map_editor", {})
	await _frames(10)
	var ed: MapEditorView = _find_script(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	var doc: Dictionary = demo.call("build_doc")
	var item := Library.create_item("map", "Checkbox demo", {"doc": doc})
	ed.open_map(str(item["id"]))
	await _frames(12)
	var lights: Array = ed.doc.get("lights", [])
	if not lights.is_empty():
		ed.select([{"kind": "light", "id": str((lights[0] as Dictionary)["id"])}])
		ed.show_dock_tab("inspector")
	await _shot("3_editor_form", 20)


# ---------------------------------------------------------------- 4

func _import_tree() -> void:
	var dir := App.ws("cb_import")
	DirAccess.make_dir_recursive_absolute(dir)
	var paths: Array = []
	for n: Array in [["Ogre_2x2.png", Color("#7a5a3a")], ["Crate.png", Color("#9a7a4a")], ["Cave map 30x20 140dpi.png", Color("#3a4a5a")], ["Torch.png", Color("#c08030")]]:
		var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
		img.fill(n[1])
		var p: String = dir.path_join(n[0])
		img.save_png(p)
		paths.append(p)
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([dir]), {"place": false})
	await _overlay(panel, 760, 480)
	for i in 300:
		await _frames(1)
		if panel.scan_done():
			break
	await _frames(4)
	panel.set_included(str(paths[1]), false)
	await _shot("4_import_tree")
	_unmount()


# ---------------------------------------------------------------- 5

func _fitbar() -> void:
	var bar := MapFitBar.new()
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_tree().root.add_child(host)
	host.add_child(bar)
	bar.set_options([{"id": "save", "label": "Also save on the picture", "value": false, "tooltip": "Writes the alignment to the library picture (no undo)."}])
	bar.fit_width(float(get_window().size.x))
	var rec := MapFit.make("square", Vector2(80, 92), Vector2(23, 31))
	var img := Model.map_image("pic")
	MapFit.set_factor(img, MapFit.factor_for(rec, 100.0, 0) * 0.93)
	img["pos"] = [300.0, 200.0]
	var g := Model.grid()
	g["type"] = "square"
	g["px"] = 100.0
	g["offset"] = [0.0, 0.0]
	var s := MapFitSession.new()
	s.begin({"kind": "image", "id": "pic"}, img, Vector2(1600, 1200), g, {"view_rect": Rect2(-5000, -5000, 20000, 20000), "px": 1.0})
	s.next()
	bar.sync(s)
	bar.show_bar(true)
	await _frames(4)
	var lock := bar.check_box("lock")
	if lock != null:
		lock.disabled = false
	await _shot("5_fitbar", 16)
	host.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 6

func _sync() -> void:
	App.navigate("notes", {})
	await _frames(6)
	await _overlay(SyncPanel.new(), 780, 560)
	await _shot("6_sync", 16)
	_unmount()


# ---------------------------------------------------------------- 7 (checkbox-fix)

func _outliner_menu() -> void:
	App.navigate("map_editor", {})
	await _frames(6)
	var ed: MapEditorView = _find_script(get_tree().root, "MapEditorView")
	if ed == null or ed.doc.is_empty():
		print("ERROR: editor / map missing for the outliner menu")
		return
	var objs: Array = ed.doc.get("objects", [])
	if objs.size() < 2:
		print("ERROR: demo map has fewer than 2 objects")
		return
	var parent := str((objs[1] as Dictionary)["id"])
	var child := str((objs[0] as Dictionary)["id"])
	ed._layers.attach_items([{"kind": "object", "id": child}], "object", parent)
	ed.links.toggle_inherit("object", child, "scale", false)   # one unchecked row in the shot
	await _frames(4)
	var src := EdOutlinerSource.new(ed, ed._layers)
	var entries: Array = src.context_menu({"type": "item", "kind": "object", "id": child, "key": "object:" + child, "raw_name": "Torch"}, [])
	var m := UI.context_menu_build(entries)
	get_tree().root.add_child(m)
	m.popup(Rect2i(Vector2i(UI.sv(360, 40)), Vector2i.ZERO))
	await _frames(2)
	await _shot("7_outliner_menu", 12)
	m.queue_free()


# ---------------------------------------------------------------- 8 (checkbox-fix)

func _campaign_toggles() -> void:
	var col := UI.vbox([], 12)
	var panel := SceneDetailPanel.new()
	col.add_child(panel.call("_handout_row", {"title": "Letter of the duke", "asset_id": "", "shown": true}, 0, 2))
	col.add_child(panel.call("_handout_row", {"title": "Map of the keep", "asset_id": "", "shown": false}, 1, 2))
	col.add_child(UI.hbox([UI.label(tr("Session checklist"), "Small"), CampaignUi.check(tr("Done"), true, Callable()),
		CampaignUi.check(tr("Done"), false, Callable())], 12))
	var audio := SceneAudioEditor.new()
	col.add_child(audio)
	audio.setup({"playlist": [], "soundboard": [], "ambience": [
		{"asset_id": "rain", "enabled": true, "volume": 0.6},
		{"asset_id": "fire", "enabled": false, "volume": 0.4}]}, Callable())
	await _overlay(UI.scroll(col), 900, 600)
	await _shot("8_campaign_toggles", 16)
	audio.stop_audio()
	_unmount()
	panel.free()
