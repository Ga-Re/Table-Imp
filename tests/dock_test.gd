extends Node
## Package 2, task 5: the side panels of Play and the map editor have one width that does not jump between tabs, can be
## dragged and is remembered; their tabs follow the one tab rule.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/dock_test.gd

var failures := 0
var _host: Control


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("de")
	# the views hang below a Control with the app theme, as in the app window (a plain Node would cut the theme off)
	_host = Control.new()
	_host.theme = AppTheme.build()
	_host.size = Vector2(1440, 900)
	add_child(_host)
	_width_for()
	await _play()
	await _editor()
	I18n.setup(I18n.DEFAULT)


func _width_for() -> void:
	App.set_setting("x_dock_w", null)
	check(is_equal_approx(DockResizer.width_for("x_dock_w", 400, 1800), 400.0), "no saved width: the default")
	App.set_setting("x_dock_w", 700)
	check(is_equal_approx(DockResizer.width_for("x_dock_w", 400, 1100), 495.0), "saved 700 in a 1100 window: at most 45 %% (got %.0f)" % DockResizer.width_for("x_dock_w", 400, 1100))
	check(is_equal_approx(DockResizer.width_for("x_dock_w", 400, 1800), 700.0), "saved 700 in a 1800 window: 700")
	App.set_setting("x_dock_w", 120)
	check(is_equal_approx(DockResizer.width_for("x_dock_w", 400, 1800), 300.0), "saved 120: at least 300")
	App.set_setting("x_dock_w", 700)
	DockResizer.width_for("x_dock_w", 400, 1100)
	check(int(App.get_setting("x_dock_w", 0)) == 700, "the limit does not change the saved width")


func _scene_with_map(name: String) -> Dictionary:
	var c := Campaigns.create_campaign(name)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), name)
	sc["map_id"] = str(Library.create_item("map", name, {"doc": Model.map(name, 2400, 1600)})["id"])
	Campaigns.save_scene(sc)
	return {"campaign": c, "scene": Campaigns.find_scene(str(sc["id"]))}


func _play() -> void:
	App.set_setting("play_dock_w", null)
	App.set_setting("play_dock_tab", 3)           # an old saved tab index (before tab keys)
	get_tree().root.size = Vector2i(1440, 900)
	var d := _scene_with_map("Dock")
	Play.start_scene(d["scene"])
	await _frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1440, 860)
	_host.add_child(pv)
	await _frames(6)
	var dock = pv.get("_dock")
	check(dock is AppTabPages, "play: the side panel is AppTabPages")
	if not (dock is AppTabPages):
		pv.queue_free()
		Play.stop()
		return
	var pages := dock as AppTabPages
	check(pages.current_key() == "sound", "play: an old saved tab index 3 opens “sound” (%s)" % pages.current_key())
	check(str(App.get_setting("play_dock_tab", "")) == "sound", "play: the tab is now saved by key")
	# one width for every tab (also TV)
	var w0 := pages.size.x
	check(absf(w0 - UI.s(400)) <= 1.0, "play: default width 400 (%.0f)" % w0)
	for k: String in pages.keys():
		pages.select(k)
		await _frames(3)
		check(absf(pages.size.x - w0) <= 1.0, "play: tab %s keeps the width (%.0f vs %.0f)" % [k, pages.size.x, w0])
		var need := pages.page(k).get_combined_minimum_size().x
		check(need <= pages.size.x + 0.5, "play: tab %s fits the panel (needs %.0f of %.0f)" % [k, need, pages.size.x])
	# at the default width every Play tab stays in the bar (icons), whichever tab is open
	for k: String in pages.keys():
		pages.select(k)
		await _frames(3)
		check(pages.tabs.overflow_keys().is_empty(), "play 400: no tab in More with %s open (%s)" % [k, str(pages.tabs.overflow_keys())])
	# drag 80 px to the left: wider, remembered
	var grip: DockResizer = pv.find_children("*", "DockResizer", true, false)[0]
	_drag(grip, -80)
	await _frames(3)
	check(absf(pages.size.x - (w0 + UI.s(80))) <= 2.0, "play: dragging widens the panel (%.0f)" % pages.size.x)
	check(absf(float(App.get_setting("play_dock_w", 0)) - 480.0) <= 1.0, "play: the width is saved (%s)" % str(App.get_setting("play_dock_w", 0)))
	await _tabs_at(pages, 300, "play narrowest")
	App.set_setting("play_dock_w", 480)
	grip.apply()
	await _frames(2)
	# a switched-off module hides its tab, not offered in More
	pages.select("initiative")
	var c: Dictionary = d["campaign"]
	CampaignSettings.set_module(c, "combat", false)
	Campaigns.save_campaign(c)
	await _frames(5)
	check(pages.is_page_hidden("initiative") and not pages.tabs.overflow_keys().has("initiative"), "play: the switched-off tab is gone")
	check(pages.current_key() == "scene", "play: the hidden tab gives way to “scene” (%s)" % pages.current_key())
	CampaignSettings.set_module(c, "combat", true)
	Campaigns.save_campaign(c)
	await _frames(3)
	pv.queue_free()
	await _frames(2)
	# rebuilt: the same width
	var pv2: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv2.size = Vector2(1440, 860)
	_host.add_child(pv2)
	await _frames(6)
	var p2 := pv2.get("_dock") as AppTabPages
	check(absf(p2.size.x - UI.s(480)) <= 1.0, "play: rebuilt with the saved width (%.0f)" % p2.size.x)
	pv2.queue_free()
	Play.stop()
	App.set_setting("play_dock_w", null)
	await _frames(2)


## The narrowest the grip allows (dragged far to the right): tabs and every page still fit.
func _tabs_at(pages: AppTabPages, _w: float, what: String) -> void:
	var grip: DockResizer = pages.get_parent().find_children("*", "DockResizer", false, false)[0] if not pages.get_parent().find_children("*", "DockResizer", false, false).is_empty() else null
	if grip == null:
		for n: Node in pages.get_tree().root.find_children("*", "DockResizer", true, false):
			if (n as DockResizer).get("_target") == pages:
				grip = n
	check(grip != null, "%s: the panel has a grip" % what)
	if grip == null:
		return
	_drag(grip, 2000)
	await _frames(3)
	check(pages.size.x <= UI.s(maxf(DockResizer.MIN_W, pages.widest_page() / UI.scale)) + 2.0, "%s: dragged to the narrowest width (%.0f)" % [what, pages.size.x])
	var t := pages.tabs
	check(t.get_combined_minimum_size().x <= t.size.x + 0.5, "%s: the tabs fit" % what)
	check(not t.overflow_keys().has(t.current_key()), "%s: the current tab is reachable" % what)
	var cur := pages.current_key()
	for k: String in pages.keys():
		if pages.is_page_hidden(k):
			continue
		pages.select(k)
		await _frames(2)
		var need := pages.page(k).get_combined_minimum_size().x
		check(need <= pages.size.x + 0.5, "%s: tab %s fits (needs %.0f of %.0f)" % [what, k, need, pages.size.x])
	pages.select(cur)


func _drag(grip: Control, dx: float) -> void:
	var at := grip.get_global_rect().get_center()
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = at
	down.global_position = at
	grip._gui_input(down)
	var mv := InputEventMouseMotion.new()
	mv.position = at + Vector2(UI.s(dx), 0)
	mv.global_position = mv.position
	mv.button_mask = MOUSE_BUTTON_MASK_LEFT
	grip._gui_input(mv)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = mv.position
	up.global_position = mv.position
	grip._gui_input(up)


func _editor() -> void:
	App.set_setting("editor_dock_w", null)
	var d := _scene_with_map("Ed")
	var ed: Control = (load("res://editor/map_editor_view.gd") as GDScript).new()
	ed.size = Vector2(1440, 860)
	_host.add_child(ed)
	await _frames(4)
	ed.call("open", {"map_id": str(d["scene"]["map_id"])})
	await _frames(8)
	var dock = ed.get("_dock")
	check(dock is AppTabPages, "editor: the side panel is AppTabPages")
	if not (dock is AppTabPages):
		ed.queue_free()
		return
	var pages := dock as AppTabPages
	# scene-editor package P1: Properties (tool options + inspector) · Layers · Assets; the map's properties are a window
	check(Array(pages.keys()) == ["props", "layers", "assets"], "editor: the three tabs (%s)" % str(pages.keys()))
	var w0 := pages.size.x
	for k: String in ["inspector", "assets", "layers", "tool", "props"]:
		ed.call("show_dock_tab", k)
		await _frames(3)
		var want := "props" if k in ["tool", "inspector"] else k
		k = want
		check(pages.current_key() == want, "editor: show_dock_tab(%s)" % k)
		check(absf(pages.size.x - w0) <= 1.0, "editor: tab %s keeps the width (%.0f vs %.0f)" % [k, pages.size.x, w0])
		var need := pages.page(k).get_combined_minimum_size().x
		check(need <= pages.size.x + 0.5, "editor: tab %s fits the panel (needs %.0f of %.0f)" % [k, need, pages.size.x])
	check(not ed.find_children("*", "DockResizer", true, false).is_empty(), "editor: the panel can be dragged")
	await _tabs_at(pages, 300, "editor narrowest")
	ed.queue_free()
	await _frames(2)
