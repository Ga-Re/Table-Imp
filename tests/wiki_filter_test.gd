extends Node
## The wiki list's filter (WikiFilter, WikiFilterPanel: several choices per group, taking them back, the smart folder
## made from it) and the side panel that folds to a narrow bar (AppSidePane).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_filter_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	var cid := str(Campaigns.create_campaign("Filter")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var id := {}
	for e: Array in [["mara", "npc", ["harbour", "Friend"]], ["bram", "npc", ["harbour"]], ["ork", "enemy", ["villain"]],
			["town", "location", ["harbour", "villain"]], ["memo", "note", []]]:
		var p := Wiki.new_entry(wid, str(e[1]), str(e[0]))
		p["tags"] = e[2]
		Notes.save_note(p)
		id[e[0]] = str(p["id"])
	Wiki.set_known(cid, id["mara"], "known")
	Wiki.set_known(cid, id["town"], "rumour")
	var list := WikiList.new()
	list.size = Vector2(320, 760)
	add_child(list)
	list.show_world(wid, cid, "", "")
	await frames()
	var names := func(prefs: Dictionary) -> String:
		list.prefs = prefs
		list.refresh()
		var out := list.shown_pages().map(func(p: Dictionary) -> String: return str(p["title"]))
		out.sort()
		return ",".join(PackedStringArray(out))
	for c: Array in [
			[{}, "bram,mara,memo,ork,town"],
			[{"cat": "people"}, "bram,mara,ork"],                      # saved by an older version
			[{"cat": ["people", "places"]}, "bram,mara,ork,town"],
			[{"cat": ["people", "places"], "tpl": ["enemy"]}, "ork,town"],
			[{"tpl": ["npc", "note"]}, "bram,mara,memo"],
			[{"tag": ["friend", "villain"]}, "mara,ork,town"],
			[{"tag": ["harbour", "villain"], "tag_all": true}, "town"],
			[{"tag": ["harbour"], "not_tag": ["villain"]}, "bram,mara"],
			[{"know": ["known", "rumour"]}, "mara,town"],
			[{"missing": ["tags"]}, "memo"],
			[{"age": "1", "cat": ["places"]}, "town"],
			[{"scope": "campaign"}, ""]]:
		eq(names.call(c[0]), c[1], "filter %s" % str(c[0]))
	# the panel: chips change the choices, folded they stay and can be taken back
	names.call({})
	list.show_filters(true)
	await frames()
	var panel: WikiFilterPanel = list.get("_filters")
	check(panel.is_open(), "the filter unfolds")
	_press(panel, I18n.t("Known##wiki"))
	await frames()
	_press(panel, I18n.t("Rumour"))
	await frames()
	eq(list.shown_pages().size(), 2, "two chips of one group")
	eq(list.filter_count(), 2, "…two filters")
	_press(panel, "#harbour")
	await frames()
	_press(panel, "#villain")
	await frames()
	check(panel.find_child("TagMode", true, false) != null, "two tags: one or all of them")
	eq(list.filter_count(), 4, "four filters")
	list.show_filters(false)
	await frames()
	eq(panel.picks().size(), 4, "folded: the choices stay as chips")
	var chips := panel.find_child("FilterPicks", true, false)
	check((chips as Control).visible, "…they are seen")
	for i in 4:
		(chips.get_child(0) as Button).pressed.emit()
		await frames()
	eq(list.filter_count(), 0, "a click takes each back")
	check(not (chips as Control).visible, "…and the row goes")
	# the smart folder shows what the filter showed
	var prefs := {"cat": ["people"], "tpl": ["npc", "enemy"], "tag": ["friend", "villain"], "not_tag": ["x"], "know": ["known", "unknown"]}
	var want: String = names.call(prefs)
	var draft := WikiSmart.from_filter(wid, prefs, "")
	check(not draft.is_empty(), "several choices of one category make a smart folder")
	var folder := WikiSmart.save_folder(wid, draft)
	names.call({})
	var got := list.folder_pages(WikiList.META_SMART + str(folder["id"]), cid).map(func(p: Dictionary) -> String: return str(p["title"]))
	got.sort()
	eq(want, "mara,ork", "the filter")
	eq(",".join(PackedStringArray(got)) if not got.is_empty() else "", "mara", "the smart folder for the players' campaign shows only what they know")
	check(WikiSmart.from_filter(wid, {"cat": ["people", "places"]}, "").is_empty(), "two categories: no smart folder")
	list.queue_free()
	await frames()
	await _side()
	print("wiki_filter_test: %d failure(s)" % failures)


func _press(panel: Control, text: String) -> void:
	for b: Node in panel.find_children("*", "Button", true, false):
		if (b as Button).text.begins_with(text):
			(b as Button).pressed.emit()
			return
	check(false, "no chip “%s”" % text)


func _side() -> void:
	var pane := AppSidePane.new()
	var content := Panel.new()
	add_child(pane)
	var field := LineEdit.new()
	pane.setup(UI.vbox([field]), content, [])
	pane.size = UI.sv(1000, 600)
	await frames()
	var open_w := content.size.x
	check(absf(content.position.x - pane.panel_px() - UI.s(AppSidePane.GRIP_W)) < 2.0, "unfolded: the content stands beside the panel")
	(pane.find_child("SideToggle", true, false) as Button).pressed.emit()
	await frames()
	check(not pane.pinned and not pane.is_open(), "the button folds it")
	check(content.size.x > open_w + UI.s(200), "…the content gets the room")
	check((pane.get("_bar") as Control).visible, "…a narrow bar stays")
	var w := content.size.x
	pane.slide_out()
	await frames()
	check(pane.is_open() and (pane.get("_clip") as Control).visible, "it slides out")
	eq(content.size.x, w, "…over the content, which stays where it is")
	pane.slide_in()
	await frames()
	check(not (pane.get("_clip") as Control).visible, "…and back")
	# the pointer: on the bar it slides out, on the panel it stays, beside it it goes; not while something is typed
	await _point(Vector2(UI.s(800), UI.s(200)), 0.3)
	check(not pane.is_open(), "the pointer elsewhere: it stays folded")
	await _point(Vector2(UI.s(20), UI.s(200)), 0.3)
	check(pane.is_open(), "pointing at the bar slides it out")
	await _point(Vector2(UI.s(200), UI.s(200)), 0.6)
	check(pane.is_open(), "…on the panel it stays")
	field.grab_focus()
	await _point(Vector2(UI.s(800), UI.s(200)), 0.6)
	check(pane.is_open(), "…while something is typed too")
	field.release_focus()
	await get_tree().create_timer(0.6).timeout
	check(not pane.is_open(), "…and leaves with the pointer")
	# slid out it has the grip too
	await _point(Vector2(UI.s(20), UI.s(200)), 0.3)
	var grip := pane.find_child("SideGrip", true, false) as Control
	check(grip.visible and absf(grip.position.x + grip.size.x * 0.5 - pane.panel_px()) < 2.0, "slid out: the grip is at its edge")
	pane.width = 500.0
	await frames()
	check(absf((pane.get("_clip") as Control).size.x - UI.s(500)) < 2.0, "…and sets its width")
	eq(content.size.x, w, "…the content stays")
	pane.width = pane.default_w
	pane.slide_in()
	AppSidePane.test_pointer = null
	(pane.get("_toggles")[1] as Button).pressed.emit()
	await frames()
	eq(content.size.x, open_w, "the button on the bar unfolds it again")
	pane.queue_free()


func _point(pos: Vector2, wait: float) -> void:
	AppSidePane.test_pointer = pos
	await get_tree().create_timer(wait).timeout
