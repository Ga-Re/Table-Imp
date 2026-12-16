extends Node
## Play, dock tab "Tokens": the rows show and change the map's selection —
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_tokens_tab_test.gd
## Clicks run through PlayTokensPanel's real row input on a real play view.

var failures := 0
var _panel: PlayTokensPanel


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _click(id: String, mods: String = "", button: MouseButton = MOUSE_BUTTON_LEFT, dbl: bool = false) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = button
	mb.pressed = true
	mb.double_click = dbl
	mb.shift_pressed = mods.contains("shift")
	mb.meta_pressed = mods.contains("cmd") and OS.get_name() == "macOS"
	mb.ctrl_pressed = mods.contains("cmd") and OS.get_name() != "macOS"
	((_rows()[id] as Dictionary)["row"] as Control).gui_input.emit(mb)


func _rows() -> Dictionary:
	return _panel.get("_rows")


## Ids of the rows that look selected.
func _marked() -> Array:
	var out: Array = []
	for id: String in _rows():
		var box := ((_rows()[id] as Dictionary)["row"] as Control).get_theme_stylebox("panel") as StyleBoxFlat
		var accent := ((_rows()[id] as Dictionary)["name"] as Label).get_theme_color("font_color") == AppTheme.ACCENT
		check((box.bg_color.a > 0.1) == accent, "row colour and name colour agree")
		if accent:
			out.append(id)
	return out


func run() -> void:
	await Library.wait_idle()
	var doc := Model.map("Tab", 2400, 1600)
	for i in 6:
		var t := Model.token("NPC")
		t["id"] = "t%d" % i
		t["kind"] = "npc"
		t["pos"] = [250 + i * 200, 250]
		doc["tokens"].append(t)
	var c := Campaigns.create_campaign("Tokens tab")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Tab")
	sc["map_id"] = str(Library.create_item("map", "Tab", {"doc": doc})["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	_panel = pv.find_children("*", "PlayTokensPanel", true, false)[0]
	(pv.get("_dock") as AppTabPages).select("tokens")
	await frames(3)
	var ids := Array(_panel.get("_order"))
	check(ids.size() == 6 and _marked().is_empty(), "six rows, none selected (%s)" % [ids])
	var count: Label = _panel.get("_count")

	_click(ids[1])
	check(Array(Play.selected_tokens) == [ids[1]] and _marked() == [ids[1]], "click selects one")
	var row: Control = (_rows()[ids[1]] as Dictionary)["row"]
	_click(ids[3], "cmd")
	check(Play.selected_tokens.size() == 2 and _marked() == [ids[1], ids[3]], "⌘click adds")
	check(count.text.contains("2"), "the heading counts the selection: " + count.text)
	_click(ids[1], "cmd")
	check(_marked() == [ids[3]], "⌘click removes")
	_click(ids[2])
	_click(ids[5], "shift")
	check(_marked() == [ids[2], ids[3], ids[4], ids[5]] and Play.selected_token == ids[5], "⇧click selects the range")
	_click(ids[0], "shift")
	check(_marked() == [ids[0], ids[1], ids[2]], "⇧click upwards from the same start")
	await frames(2)
	check(is_instance_valid(row) and (_rows()[ids[1]] as Dictionary)["row"] == row, "selecting does not rebuild the rows")

	# map → tab
	Play.set_selection([{"kind": "token", "id": ids[4]}, {"kind": "token", "id": ids[5]}])
	check(_marked() == [ids[4], ids[5]], "a selection on the map shows in the tab")
	Play.clear_selection()
	check(_marked().is_empty() and not count.text.contains("·"), "cleared: " + count.text)

	# right click: the map's action menu, for one token and for the group
	var menu: PlayActionMenu = pv.call("action_menu")
	_click(ids[2], "", MOUSE_BUTTON_RIGHT)
	check(menu.visible and menu.kind == "token" and menu.item_id == ids[2] and _marked() == [ids[2]], "right click selects and opens the token menu")
	menu.close()
	_click(ids[3], "cmd")
	_click(ids[3], "", MOUSE_BUTTON_RIGHT)
	check(menu.visible and menu.kind == "multi" and _marked().size() == 2, "right click on a member opens the group menu (%s)" % menu.kind)
	menu.close()
	_click(ids[0], "", MOUSE_BUTTON_LEFT, true)
	check(_marked() == [ids[0]], "double click keeps the token selected")

	# a token that goes away leaves list and selection
	_click(ids[1], "cmd")
	Play.remove_token(ids[0])
	await frames(3)
	check(_rows().size() == 5 and _marked() == [ids[1]], "removed token is gone, the other stays selected (%s)" % [_marked()])
	Play.claim_view(null)
	pv.queue_free()
	await frames(2)
	Play.stop()
	print("play_tokens_tab_test: ", "ok" if failures == 0 else "%d failure(s)" % failures)
