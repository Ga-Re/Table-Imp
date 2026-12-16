extends Node
## Package 2, task 6: Play has one calm hint line (one row, readable, a tool hint can be closed for good), the weather
## offer waits in the Sound tab instead of covering the map, and "?" lists every shortcut.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_hints_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	App.set_setting("play_hints_off", [])
	var c := Campaigns.create_campaign("Hints")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Hints")
	sc["map_id"] = str(Library.create_item("map", "Hints", {"doc": Model.map("Hints", 2400, 1600)})["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await _frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1440, 860)
	add_child(pv)
	await _frames(8)
	await _hint_line(pv)
	_colours()
	await _weather(pv)
	await _shortcuts(pv)
	pv.queue_free()
	Play.stop()
	await _frames(2)
	I18n.setup(I18n.DEFAULT)


func _hint_line(pv: Control) -> void:
	var tools: PlayTools = pv.get("tools")
	var hint: Label = pv.get("_hint")
	var panel := hint.get_meta("panel") as Control
	tools.set_tool("select")
	pv.call("_update_hint")
	await _frames(3)
	check(panel.is_visible_in_tree() and not hint.text.is_empty(), "select tool: the hint is shown")
	check(hint.autowrap_mode == TextServer.AUTOWRAP_OFF, "the hint does not wrap")
	check(hint.get_line_count() == 1, "the hint is one line (%d)" % hint.get_line_count())
	check(panel.mouse_filter == Control.MOUSE_FILTER_IGNORE and hint.mouse_filter == Control.MOUSE_FILTER_IGNORE, "the hint line lets clicks through to the map")
	var close: Button = pv.get("_hint_close")
	check(close.mouse_filter == Control.MOUSE_FILTER_STOP, "only × takes the click")
	check(close != null and close.is_visible_in_tree(), "a tool hint can be closed")
	close.pressed.emit()
	await _frames(2)
	check(not panel.is_visible_in_tree(), "closed: the hint is gone")
	check((App.get_setting("play_hints_off", []) as Array).has("select"), "closed: remembered")
	check(bool(pv.call("hint_dismissed", "select")), "hint_dismissed(select)")
	tools.set_tool("measure")
	pv.call("_update_hint")
	await _frames(2)
	check(panel.is_visible_in_tree(), "another tool still shows its hint")
	tools.set_tool("select")
	pv.call("_update_hint")
	await _frames(2)
	check(not panel.is_visible_in_tree(), "back to select: stays closed")
	# a state hint (several tokens selected) is shown anyway and cannot be closed
	var t1 := Model.token("A")
	var t2 := Model.token("B")
	t1["pos"] = [300, 300]
	t2["pos"] = [500, 300]
	Play.add_token(t1)
	Play.add_token(t2)
	Play.select_tokens([str(t1["id"]), str(t2["id"])])
	pv.call("_update_hint")
	await _frames(2)
	check(Play.selection_size() >= 2, "two tokens selected")
	check(panel.is_visible_in_tree() and not close.is_visible_in_tree(), "several tokens: the state hint shows, without ×")
	Play.select_tokens([])
	pv.call("_update_hint")
	await _frames(1)


func _colours() -> void:
	for look: String in ["standard", "parchment", "dwarf"]:
		AppLooks.apply(look)
		var cols: Array = PlayView.hint_colors()
		var k := AppLooks.contrast(cols[0], cols[1])
		check(k >= 4.5, "%s: hint text on its ground %.2f ≥ 4.5" % [look, k])
	AppLooks.apply("standard")


func _weather(pv: Control) -> void:
	var dock: AppTabPages = pv.get("_dock")
	var offer := {"label": "Rain", "icon": "cloud-rain", "items": [{"id": "x", "name": "Rain loop"}], "stale": []}
	Play.sky.current_offer = offer
	Play.sky.offer.emit(offer)
	await _frames(3)
	check(pv.get("_weather_bar") == null, "no weather bar over the map")
	for n: Node in (pv.get("_map_host") as Node).find_children("*", "Button", true, false):
		check(not (n as Button).is_visible_in_tree() or (n as Button).text != tr("Apply all"), "nothing about the weather over the map")
	check(str(dock.tabs.badge("sound").get("kind")) == "dot", "the Sound tab shows a dot (%s)" % str(dock.tabs.badge("sound")))
	dock.select("sound")
	await _frames(3)
	var found := false
	for n: Node in dock.page("sound").find_children("*", "Button", true, false):
		found = found or ((n as Button).text == tr("Apply all") and (n as Button).is_visible_in_tree())
	check(found, "the Sound tab offers “Apply all”")
	Play.sky.dismiss_offer()
	await _frames(3)
	check(dock.tabs.badge("sound").is_empty(), "dismissed: the dot is gone")
	# a second offer during the scene: still nothing over the map
	Play.sky.current_offer = offer
	Play.sky.offer.emit(offer)
	await _frames(3)
	check(pv.get("_weather_bar") == null and str(dock.tabs.badge("sound").get("kind")) == "dot", "a later offer: only the dot")
	Play.sky.dismiss_offer()
	await _frames(1)


func _shortcuts(pv: Control) -> void:
	var rows: Array = PlayShortcuts.rows()
	var keys := rows.map(func(r: Array) -> String: return str(r[0]))
	for g: Array in PlayShortcuts.GENERAL:
		check(keys.has(str(g[0])), "the list has %s" % g[0])
	for want: String in ["Space", "B", "F", "W", "O", "H", "⇧G", "⌘K", "⌘⇧D", "?"]:
		check(keys.has(want), "the list names %s" % want)
	for id: String in PlayTools.ORDER:
		check(keys.has(str(PlayTools.TOOLS[id][2])), "the list has the tool key of %s" % id)
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = KEY_SLASH
	e.shift_pressed = true
	e.unicode = 63
	pv._unhandled_key_input(e)
	await _frames(2)
	var wins := get_tree().root.find_children("*", "Window", true, false).filter(func(w: Node) -> bool: return w.has_meta("play_shortcuts"))
	check(wins.size() == 1, "“?” opens the shortcut window (%d)" % wins.size())
	if wins.size() == 1:
		var esc := InputEventKey.new()
		esc.pressed = true
		esc.keycode = KEY_ESCAPE
		(wins[0] as Window).window_input.emit(esc)       # headless: the key arrives through the window's input
		await _frames(2)
		check(not is_instance_valid(wins[0]) or not (wins[0] as Window).visible, "Esc closes it")
	check(pv.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.tooltip_text.begins_with(tr("Keyboard shortcuts"))), "a toolbar button opens the list too")
