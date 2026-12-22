extends Node
## Views of the start screen (December 2026): StartViews (order, pins, groups, columns), StartRow in its three layouts, and
## the start screen with every view in every place.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/start_views_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	App.set_setting("start_motion", false)
	test_order()
	test_columns()
	await test_row()
	await test_view()
	await test_settings()
	for k: String in StartViews.KEYS:
		App.settings.erase(k)
	App.set_setting("start_motion", true)


func _ids(list: Array) -> Array:
	return list.map(func(e: Dictionary) -> String: return str(e["id"]))


func test_order() -> void:
	var l := [
		{"id": "a", "name": "Berg 10", "world_id": "w1", "world_name": "Nord", "played": "2026-12-01", "session_number": 4, "status": "paused", "next_session": {}},
		{"id": "b", "name": "Berg 9", "world_id": "", "world_name": "", "played": "", "session_number": 1, "status": "active", "next_session": {"status": "running"}},
		{"id": "c", "name": "adler", "world_id": "w1", "world_name": "Nord", "played": "2026-12-20", "session_number": 4, "status": "active", "next_session": {"date": "2026-12-28"}},
		{"id": "d", "name": "Zinne", "world_id": "w2", "world_name": "Eis", "played": "2026-11-20", "session_number": 9, "status": "finished", "next_session": {}},
	]
	eq(_ids(StartViews.sorted(l, "c", "", false, [])), ["a", "b", "c", "d"], "usual order: as given")
	eq(_ids(StartViews.sorted(l, "c", "", false, ["c:d"])), ["d", "a", "b", "c"], "pinned ones first")
	eq(_ids(StartViews.sorted(l, "c", "name", false, [])), ["c", "b", "a", "d"], "by name, numbers as numbers")
	eq(_ids(StartViews.sorted(l, "c", "played", true, [])), ["c", "a", "d", "b"], "last played first, never played last")
	eq(_ids(StartViews.sorted(l, "c", "played", false, [])), ["d", "a", "c", "b"], "never played last the other way round too")
	eq(_ids(StartViews.sorted(l, "c", "session", true, [])), ["d", "a", "c", "b"], "equal ones keep their order")
	eq(_ids(StartViews.sorted(l, "c", "next", false, [])), ["b", "c", "a", "d"], "the running session, then dates, then none")
	eq(_ids(StartViews.sorted(l, "c", "status", false, [])), ["b", "c", "a", "d"], "active, paused, finished")
	var g := StartViews.by_world(l, ["c:c"])
	eq(g.map(func(x: Dictionary) -> String: return str(x["title"])), [I18n.t("Pinned##start"), "Nord", "Eis", I18n.t("No world")], "groups")
	eq(_ids(g[1]["entries"]), ["a"], "a pinned campaign is not in its world's group again")
	StartViews.pick_sort("c", "played")
	eq(StartViews.sort_of("c"), {"key": "played", "desc": true}, "last played begins with the newest")
	StartViews.pick_sort("c", "played")
	eq(StartViews.sort_of("c"), {"key": "played", "desc": false}, "again: the other direction")
	eq(StartViews.sort_of("w"), {"key": "", "desc": false}, "every tab has its own order")
	StartViews.set_sort("c", "", false)
	StartViews.toggle_fav("c:x")
	check(StartViews.favs() == ["c:x"], "pin")
	StartViews.toggle_fav("c:x")
	check(StartViews.favs().is_empty(), "unpin")


func test_columns() -> void:
	for tab: String in StartViews.COLUMNS:
		for w: float in [330.0, 480.0, 700.0, 1000.0, 1700.0]:
			var right := StartLine.room_right(3)
			var spans := StartViews.column_spans(StartViews.COLUMNS[tab], UI.s(w), StartLine.room_left(), right)
			var end := StartLine.room_left()
			check(spans[0].y >= UI.s(60), "%s at %d: the name has room (%s)" % [tab, w, spans[0]])
			for s: Vector2 in spans:
				if s.y > 0.0:
					check(s.x >= end - 0.5, "%s at %d: columns do not overlap" % [tab, w])
					end = s.x + s.y
			check(end <= UI.s(w) - right + 1.0, "%s at %d: the columns end before the buttons" % [tab, w])


func _box(w: float, h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, h)
	return c


func test_row() -> void:
	var row := StartRow.new()
	row.motion = false
	row.gap = Vector2(10, 10) / UI.scale
	row.size = Vector2(340, 100)
	add_child(row)
	row.add_heading("One")
	for k: String in ["a", "b", "c", "d"]:
		row.add_tile(_box(100, 50), k)
	row.add_heading("Two")
	row.add_tile(_box(100, 50), "e")
	row.add_tile(_box(100, 50), "new")
	await frames(2)
	var pos := func(k: String) -> Vector2:
		for s: Node in row.get_children():
			if str(s.get_meta("key")) == k:
				return (s as Control).position
		return Vector2(-1, -1)
	check(pos.call("a").y == pos.call("e").y and pos.call("e").x > pos.call("d").x, "line: all in one row")
	check(row.custom_minimum_size.x > 600.0, "line: as wide as its tiles")
	row.mode = "flow"
	row.arrange()
	row.size.x = 340                      # the start screen's scroll container does this
	check(pos.call("a").y == pos.call("c").y and pos.call("d").y > pos.call("c").y, "flow: three fit, the fourth is in the next row")
	check(pos.call("e").x == 0.0 and pos.call("e").y > pos.call("d").y, "flow: a group begins a row")
	check(row.custom_minimum_size.x == 0.0 and row.custom_minimum_size.y >= pos.call("e").y + 50, "flow: as high as its rows")
	row.mode = "list"
	row.arrange()
	check(pos.call("b").x == 0.0 and pos.call("b").y > pos.call("a").y, "list: one below the other")
	eq(row.shown_headings(), ["One", "Two"], "both headings")
	row.filter(func(k: String) -> bool: return k in ["b", "new"])
	eq(row.shown_headings(), ["One"], "no heading over an empty group")
	eq(row.shown_keys(), ["b", "new"], "filtered")
	row.queue_free()
	await frames(1)


func test_view() -> void:
	var w := Wiki.create_world("Nordmark")
	var cids: Array = []
	for i in 7:
		cids.append(str(Campaigns.create_campaign("Kampagne %d" % i, str(w["id"]) if i < 4 else "")["id"]))
	var p := Model.player("Anna")
	Campaigns.save_player(p)
	var view: Control = (load("res://app/views/dashboard_view.gd") as GDScript).new()
	view.size = Vector2(1440, 900) * UI.scale
	add_child(view)
	view.call("open", {"tab": "campaigns"})
	await frames()
	var row: StartRow = view.get("_cards_box")
	eq(row.mode, "line", "large tiles: one row, as always")
	for place: String in StartViews.PLACES:
		App.set_setting("start_place", place)
		for tab: String in ["campaigns", "worlds", "players"]:
			view.call("open", {"tab": tab})
			for v: Array in StartViews.VIEWS:
				StartViews.set_view(str(view.get("_tab")), str(v[0]))
				await frames(5)
				var what := "%s / %s / %s" % [place, tab, v[0]]
				check(not row.shown_keys().is_empty(), what + ": tiles")
				eq(row.mode, "list" if v[0] == "list" else "flow" if place == "side" or v[0] == "small" else "line", what + ": layout")
				_no_overlap(row, what)
				var scroll: ScrollContainer = view.get("_cards_scroll")
				var r := scroll.get_global_rect()
				check(r.size.y >= UI.s(120) and Rect2(Vector2.ZERO, view.size).grow(1).encloses(r), what + ": the tiles are on the screen (%s)" % r)
				check(not (view.get("_upper") as Control).get_global_rect().intersects((view.get("_panel") as Control).get_global_rect()), what + ": beside or below the title area")
				if place != "side":
					check(absf(r.end.y - (view.get("_body") as Control).get_global_rect().end.y) < 2.0, what + ": the tiles reach the bottom")
				check((view.get("_head") as Control).visible == (v[0] == "list"), what + ": column titles only over the list")
	# a narrow window has no room for the column
	view.size = Vector2(1000, 760) * UI.scale
	await frames(5)
	eq(str(view.get("_place")), "half", "narrow window: the lower half instead of the column")
	view.size = Vector2(1440, 900) * UI.scale
	App.set_setting("start_place", "half")
	view.call("open", {"tab": "campaigns"})
	# pins and groups
	StartViews.toggle_fav("c:" + str(cids[2]))
	await frames(3)
	eq(row.keys()[0], "c:" + str(cids[2]), "the pinned campaign is the first tile")
	App.set_setting("start_group", true)
	await frames(3)
	eq(row.shown_headings().slice(0, 2), [I18n.t("Pinned##start"), "Nordmark"], "groups by world, the pinned one first")
	_no_overlap(row, "groups")
	# quick actions and the menu
	for v: Array in StartViews.VIEWS:
		StartViews.set_view("c", str(v[0]))
		await frames(3)
		var card: StartCard = (view.get("_cards") as Array)[0]
		eq(card.actions.size(), 3, "%s: continue, prepare, wiki" % v[0])
		eq(card.menu_items().size(), 6, "%s: menu with open, the actions and pin" % v[0])
		card.pin_toggled.emit()
		await frames(3)
		check(StartViews.favs().is_empty(), "%s: the star unpins" % v[0])
		StartViews.toggle_fav("c:" + str(cids[2]))
		await frames(3)
	eq((view.call("order_items") as Array).size(), 10, "order menu: usual, six columns, a line, reverse, groups")
	view.queue_free()
	await frames(2)


func _no_overlap(row: StartRow, what: String) -> void:
	var rects: Array[Rect2] = []
	for s: Node in row.get_children():
		if (s as Control).visible:
			var r := (s as Control).get_rect().grow(-0.5)
			for o: Rect2 in rects:
				check(not o.intersects(r), "%s: tiles overlap" % what)
			rects.append(r)


func test_settings() -> void:
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	sv.size = Vector2(1300, 900) * UI.scale
	add_child(sv)
	sv.call("open", {"tab": "start"})
	await frames(3)
	eq((sv.get("_tabs") as AppTabPages).current_key(), "start", "Settings → Start screen")
	var b := sv.find_child("Place_side", true, false) as Button
	b.button_pressed = true
	eq(StartViews.place(), "side", "the place is chosen in the settings")
	sv.queue_free()
	await frames(2)
