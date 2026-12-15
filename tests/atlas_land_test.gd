extends Node
## World maps, third stage: regions, routes, plan of a way, travel day by day, encounters, journeys of the past.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/atlas_land_test.gd

var failures := 0
var cid := ""
var mid := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func near(a: float, b: float, msg: String, d: float = 0.01) -> void:
	if absf(a - b) > d:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func P(list: Array) -> PackedVector2Array:
	return PackedVector2Array(list.map(func(a: Array) -> Vector2: return Vector2(a[0], a[1])))


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("World")
	cid = str(c["id"])
	var img := Image.create(800, 400, false, Image.FORMAT_RGB8)
	var f := App.cache_dir("atlas_test").path_join("world.png")
	img.save_png(f)
	mid = str(Atlas.add_map(cid, str(Library.import_file(f).get("id", "")))["id"])
	Atlas.set_scale(cid, mid, P([[0, 0.5], [1, 0.5]]), 240.0, "miles")      # one width = 10 days at the normal pace
	test_clean()
	test_regions()
	test_routes()
	test_plan()
	test_roads_near()
	test_trip()
	test_encounters()
	await test_panel(c)
	print("atlas_land_test: %d failure(s)" % failures)


func test_clean() -> void:
	var good := FileAccess.get_file_as_string(Atlas.path(cid))
	var wpath := Atlas.world_path(str(Campaigns.get_campaign(cid)["world_id"]))
	var good_world := FileAccess.get_file_as_string(wpath)
	Store.write_text(Atlas.path(cid), JSON.stringify({"maps": [{"id": "a"}], "regions": [3, {"id": "r", "map_id": "a", "points": [[0, 0]]}, {"id": "s", "map_id": "a", "points": [[0, 0], [1, 0], [1, 1]], "pace": "x"}, {"id": "t", "map_id": "gone", "points": [[0, 0], [1, 0], [1, 1]]}],
		"routes": {}, "trip": {"map_id": "a", "points": 4}, "journeys": [{"map_id": "a", "points": [[0, 0], [1, 1]], "log": [1, {}]}]}))
	Atlas.reread()
	var st := Atlas.state(cid)
	eq([(st["regions"] as Array).size(), st["regions"][0]["pace"], st["routes"], st["trip"], (st["journeys"] as Array).size(), st["journeys"][0]["log"].size()], [1, 1.0, [], {}, 1, 1], "odd file: only usable parts stay")
	eq(AtlasTrip.day_line(cid, st["journeys"][0]["log"][0]).is_empty(), false, "a half empty day can be shown")
	Store.write_text(Atlas.path(cid), good)
	Store.write_text(wpath, good_world)
	Atlas.reread()


func test_regions() -> void:
	var big := AtlasLand.add_region(cid, mid, P([[0.4, 0.0], [0.8, 0.0], [0.8, 1.0], [0.4, 1.0]]))
	var small := AtlasLand.add_region(cid, mid, P([[0.5, 0.4], [0.6, 0.4], [0.6, 0.6], [0.5, 0.6]]))
	eq(AtlasLand.add_region(cid, mid, P([[0, 0], [1, 1]])), {}, "two points are no region")
	eq([AtlasLand.region_at(cid, mid, Vector2(0.55, 0.5))["id"], AtlasLand.region_at(cid, mid, Vector2(0.45, 0.5))["id"], AtlasLand.region_at(cid, mid, Vector2(0.1, 0.5))], [small["id"], big["id"], {}], "the smallest region counts")
	AtlasLand.set_terrain(cid, str(big["id"]), "forest")
	eq(big["pace"], 0.5, "forest is difficult terrain")
	AtlasLand.set_terrain(cid, str(small["id"]), "grassland")
	eq(small["pace"], 1.0, "grassland is not")
	AtlasLand.remove(cid, str(small["id"]))
	Atlas.undo(cid)
	eq(AtlasLand.regions_of(cid, mid).size(), 2, "undo brings a region back")
	AtlasLand.remove(cid, str(small["id"]))
	check(Geometry2D.is_point_in_polygon(AtlasLandDraw.middle(P([[0, 0], [1, 0], [1, 1], [0.9, 1], [0.9, 0.1], [0, 0.1]])), P([[0, 0], [1, 0], [1, 1], [0.9, 1], [0.9, 0.1], [0, 0.1]])), "the name of a bent region is inside of it")


func test_routes() -> void:
	# a road from west to east, one to the south that begins on it, and a river that crosses the road
	var road := AtlasLand.add_route(cid, mid, P([[0.1, 0.5], [0.5, 0.5], [0.9, 0.5]]))
	var south := AtlasLand.add_route(cid, mid, P([[0.7, 0.5], [0.7, 0.9]]))
	var river := AtlasLand.add_route(cid, mid, P([[0.3, 0.1], [0.3, 0.9]]))
	river["kind"] = "river"
	Atlas.save(cid)
	var w := AtlasLand.find_way(cid, mid, Vector2(0.1, 0.5), Vector2(0.7, 0.9))
	check(w.size() >= 2 and w[w.size() - 1].is_equal_approx(Vector2(0.7, 0.9)) and Array(w).any(func(v: Vector2) -> bool: return v.distance_to(Vector2(0.7, 0.5)) < 0.005), "the way follows the road and turns off (%s)" % w)
	eq(AtlasLand.find_way(cid, mid, Vector2(0.2, 0.5), Vector2(0.4, 0.5)), P([[0.4, 0.5]]), "along the same piece: straight")
	eq(AtlasLand.find_way(cid, mid, Vector2(0.1, 0.5), Vector2(0.3, 0.9)), P([[0.3, 0.9]]), "a bridge is no harbour: road and river are not joined")
	eq(AtlasLand.find_way(cid, mid, Vector2(0.15, 0.15), Vector2(0.7, 0.9)).size(), 1, "from the open land: straight")
	river["points"] = AtlasLand.pack(P([[0.3, 0.1], [0.3, 0.5]]))
	Atlas.save(cid)
	eq(AtlasLand.find_way(cid, mid, Vector2(0.3, 0.1), Vector2(0.5, 0.5)).size(), 2, "a river that ends at the road is joined with it")
	eq([AtlasLand.route_pace(cid, Atlas.get_map(cid, mid), road), AtlasLand.route_pace(cid, Atlas.get_map(cid, mid), river)], [24.0, 24.0], "usual pace")
	river["kind"] = "sea"
	eq(AtlasLand.route_pace(cid, Atlas.get_map(cid, mid), river), 48.0, "ships")
	river["pace"] = 60.0
	eq(AtlasLand.route_pace(cid, Atlas.get_map(cid, mid), river), 60.0, "own pace")
	Atlas.save(cid)
	check(not south.is_empty(), "south road")


func test_plan() -> void:
	# open land 0.2 → 0.4 (2 days), forest 0.4 → 0.6 at half pace (4 days)
	var p := AtlasLand.plan(cid, mid, P([[0.2, 0.2], [0.6, 0.2]]))
	near(float(p["days"]), 6.0, "difficult terrain takes twice as long", 0.05)
	eq((p["parts"] as Array).map(func(a: Array) -> String: return a[0]), ["Open country", "Region 1"], "parts of the way")
	near(AtlasLand.days_at(p, 0.5), 2.0, "half of the length after two days", 0.05)
	near(AtlasLand.share_at(p, 4.0), 0.75, "and back", 0.01)
	var road := AtlasLand.plan(cid, mid, P([[0.1, 0.5], [0.5, 0.5], [0.9, 0.5]]))
	near(float(road["days"]), 8.0, "a road through the forest is not slowed", 0.02)
	eq(road["total"], 7 * 1440 + 480, "calendar time as before: there on the evening of the last day")
	var ship := AtlasLand.plan(cid, mid, P([[0.3, 0.1], [0.3, 0.35]]))
	near(float(ship["days"]), 0.25 * 0.5 * 240.0 / 60.0, "ship: own pace", 0.01)
	near(float(ship["total"]), float(ship["days"]) * 1440.0, "ship: sails day and night", 2.0)
	eq(AtlasLand.plan(cid, mid, P([[0.1, 0.1]]))["days"], 0.0, "no way")
	var m := Atlas.get_map(cid, mid)
	var c := AtlasLand.cut(m, P([[0, 0.5], [0.5, 0.5], [1, 0.5]]), 0.25, 0.75)
	check(c.size() == 3 and c[0].is_equal_approx(Vector2(0.25, 0.5)) and c[2].is_equal_approx(Vector2(0.75, 0.5)), "a piece of a way")
	eq(AtlasLand.cut(m, P([[0, 0.5], [1, 0.5]]), 0.0, 1.0).size(), 2, "the whole way")


func test_trip() -> void:
	Atlas.add_place(cid, mid, Vector2(0.1, 0.5), "West")
	var east := Atlas.add_place(cid, mid, Vector2(0.45, 0.5), "East")
	var now := CampaignCalendar.now(cid)
	check(AtlasTrip.set_out(cid, mid, P([[0.1, 0.5], [0.45, 0.5]])), "set out")      # 3.5 days on the road
	eq([AtlasTrip.name_of(AtlasTrip.of(cid)), Atlas.state(cid)["party"]["pos"]], ["West → East", [0.1, 0.5]], "the party stands at the start")
	near(AtlasTrip.days_left(cid), 3.5, "days to go")
	var day: Dictionary = AtlasTrip.go(cid)[0]
	near(Store.v2(Atlas.state(cid)["party"]["pos"]).x, 0.2, "one day further", 0.002)
	eq([CampaignCalendar.now(cid) - now, day["hit"], day["where"]], [1440, false, "Route 1"], "a day has passed, nothing happens without a chance")
	check(not (day["weather"] as Dictionary).is_empty() and not str(day["weather"]["label"]).is_empty(), "with its weather")
	check(str(AtlasTrip.of(cid)["label"]).begins_with("Day 1 of 4"), "counter for the players (%s)" % AtlasTrip.of(cid)["label"])
	AtlasTrip.go(cid, 0.5)
	near(AtlasTrip.days_left(cid), 2.0, "half a day's way")
	AtlasTrip.go(cid, 0.0)
	near(AtlasTrip.days_left(cid), 2.0, "a day of rest")
	eq(CampaignCalendar.now(cid) - now, 3 * 1440, "every day takes a day")
	Atlas.undo(cid)
	eq([CampaignCalendar.now(cid) - now, (AtlasTrip.of(cid)["log"] as Array).size()], [2 * 1440, 2], "undo takes one day back")
	Atlas.reread()
	eq((AtlasTrip.of(cid)["log"] as Array).size(), 2, "a trip is saved")
	Atlas.move_party(cid, mid, Vector2(0.5, 0.2))
	check(AtlasTrip.is_on(cid) and not (Atlas.state(cid)["trail"] as Dictionary).is_empty(), "putting the party aside (a scene) does not end the trip")
	AtlasTrip.go(cid)
	AtlasTrip.go(cid)
	eq([AtlasTrip.is_on(cid), Atlas.state(cid)["party"]["place_id"], CampaignCalendar.now(cid) - now], [false, east["id"], 3 * 1440 + 480], "arrived in the evening")
	var j: Dictionary = AtlasTrip.journeys_of(cid, mid).back()
	eq([j["days"], (j["log"] as Array).size(), AtlasTrip.name_of(j), Atlas.state(cid)["trail"]["journey"]], [4.0, 4, "West → East", j["id"]], "kept as a journey")
	check(AtlasTrip.diary(cid, j).count("\n- ") == 4, "diary with a line per day: %s" % AtlasTrip.diary(cid, j))
	AtlasTrip.set_out(cid, mid, P([[0.1, 0.5], [0.45, 0.5]]))
	var n := AtlasTrip.journeys_of(cid, mid).size()
	AtlasTrip.stop_here(cid)
	eq([AtlasTrip.is_on(cid), AtlasTrip.journeys_of(cid, mid).size()], [false, n], "a trip that never left leaves nothing")
	AtlasTrip.forget(cid, str(j["id"]))
	eq(Atlas.state(cid)["trail"], {}, "deleting the journey takes its trail along")
	Atlas.journey(cid, mid, P([[0.1, 0.5], [0.45, 0.5]]), 100, 3.5)
	eq(AtlasTrip.journeys_of(cid, mid).back()["to"], "East", "a journey in one go is kept too")


func test_encounters() -> void:
	var t := EncounterTables.create("Road")
	var row := Model.encounter_table_row("enemies")
	row["enemies"] = [{"ref": "", "name": "Wolf", "qty": "3"}]
	t["rows"] = [row]
	EncounterTables.save(t)
	var forest: Dictionary = AtlasLand.regions_of(cid, mid)[0]
	forest["table_id"] = t["id"]
	forest["chance"] = 25.0
	Atlas.save(cid)
	var miss := AtlasTrip.roll(cid, mid, Vector2(0.45, 0.2), 26)
	var hit := AtlasTrip.roll(cid, mid, Vector2(0.45, 0.2), 25)
	eq([miss["hit"], hit["hit"], hit["where"], hit["terrain"], hit["result"]["groups"][0]["count"]], [false, true, "Region 1", "forest", 3], "d100 up to the chance")
	eq(AtlasTrip.roll(cid, mid, Vector2(0.1, 0.1), 1)["hit"], false, "open country: no chance set")
	Atlas.get_map(cid, mid)["wild"] = {"table_id": "gone", "chance": 100.0}
	var lost := AtlasTrip.roll(cid, mid, Vector2(0.1, 0.1), 1)
	eq([lost["hit"], lost["result"]], [true, {}], "deleted table: an encounter without a result")
	check(not AtlasTrip.encounter_text(lost).is_empty() and AtlasTrip.encounter_text(hit).contains("3 × Wolf"), "texts")
	Atlas.get_map(cid, mid)["wild"] = {"table_id": "", "chance": 0.0}
	Atlas.save(cid)
	# 0.2 → 0.6: two days open land, then the forest
	AtlasTrip.set_out(cid, mid, P([[0.2, 0.2], [0.6, 0.2]]))
	var now := CampaignCalendar.now(cid)
	var days := AtlasTrip.go(cid, 1.0, true, {"d100": [1, 1, 90, 10], "seed": 4})
	eq([days.size(), days[3]["hit"], CampaignCalendar.now(cid) - now], [4, true, 4 * 1440], "on until something happens")
	var wet: Dictionary = AtlasTrip.of(cid)["log"][3]
	var sc := AtlasTrip.make_scene(cid, mid, wet)
	eq([sc["kind"], (sc["encounter"] as Array).size(), sc["encounter"][0]["count"], wet["scene_id"]], ["combat", 1, 3, sc["id"]], "a scene with the enemies")
	var spot := Atlas.get_place(cid, str(sc["place_id"]))
	check(not spot.is_empty() and Atlas.status(spot) == "unknown" and Store.v2(spot["pos"]).is_equal_approx(Store.v2(wet["pos"])), "at its spot of the map, unknown to the players")
	Atlas.undo(cid)
	eq([Atlas.get_place(cid, str(spot["id"])), AtlasTrip.of(cid)["log"][3]["scene_id"]], [{}, ""], "one undo step")
	var left := AtlasTrip.days_left(cid)
	AtlasTrip.go(cid, 1.0, true, {"d100": [99, 99, 99, 99, 99, 99]})
	check(left > 1.9 and not AtlasTrip.is_on(cid), "and on to the end")
	Atlas.undo(cid)
	eq(CampaignCalendar.now(cid) - now, 4 * 1440, "several days at once are one undo step")
	AtlasTrip.stop_here(cid)
	var j: Dictionary = AtlasTrip.journeys_of(cid, mid).back()
	check((j["points"] as Array)[-1] != [0.6, 0.2] and str(j["to"]).is_empty(), "ended on the way: only the part that was walked")
	var copy := str(CampaignOps.duplicate_campaign(Campaigns.get_campaign(cid))["id"])
	eq([AtlasLand.regions_of(copy, mid).size(), (Atlas.state(copy)["journeys"] as Array).size()], [1, (Atlas.state(cid)["journeys"] as Array).size()], "copied with the campaign")


func _press(c: Control, pos: Vector2, down: bool, dbl: bool = false, button: MouseButton = MOUSE_BUTTON_LEFT, alt: bool = false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = down
	ev.double_click = dbl
	ev.alt_pressed = alt
	ev.position = pos
	c.call("_gui_input", ev)


func _click(c: Control, pos: Vector2, dbl: bool = false, button: MouseButton = MOUSE_BUTTON_LEFT, alt: bool = false) -> void:
	_press(c, pos, true, dbl, button, alt)
	_press(c, pos, false, false, button, alt)


func _move(c: Control, pos: Vector2) -> void:
	var mo := InputEventMouseMotion.new()
	mo.position = pos
	c.call("_gui_input", mo)


func _button(panel: AtlasPanel, text: String) -> Button:
	for b: Button in panel._side.find_children("*", "Button", true, false):
		if b.text == text:
			return b
	failures += 1
	print("TEST FAIL: no button “%s”" % text)
	return Button.new()


func test_panel(c: Dictionary) -> void:
	var view := CampaignView.new()
	view.size = Vector2(1280, 780)
	add_child(view)
	await frames()
	view.open({"campaign_id": cid, "tab": "atlas"})
	await frames(6)
	var panel := (view.detail_panel() as CampaignDetailPanel).atlas
	var cv := panel.canvas
	panel.show_map(mid)
	for i in 100:
		if cv.has_picture():
			break
		await frames(2)
	await frames(4)
	cv.fit_free()
	# draw a region
	panel.set_mode("land")
	_button(panel, "Draw region").pressed.emit()
	eq(cv.draft_kind, "region", "drawing")
	var n := AtlasLand.regions_of(cid, mid).size()
	for p: Vector2 in [Vector2(0.05, 0.05), Vector2(0.15, 0.05), Vector2(0.15, 0.2), Vector2(0.06, 0.2)]:
		_click(cv, cv.to_screen(p))
	_click(cv, cv.to_screen(Vector2(0.05, 0.05)))
	var r := AtlasLand.get_shape(cid, cv.shape)
	eq([AtlasLand.regions_of(cid, mid).size(), (r["points"] as Array).size(), cv.draft_kind], [n + 1, 4, ""], "a click on the first point closes the region, its page opens")
	# drag a point, add one, remove it
	_press(cv, cv.to_screen(Vector2(0.15, 0.2)), true)
	_move(cv, cv.to_screen(Vector2(0.2, 0.25)))
	check(Store.v2((r["points"] as Array)[2]).distance_to(Vector2(0.15, 0.2)) < 0.002, "nothing is saved while dragging")
	_press(cv, cv.to_screen(Vector2(0.2, 0.25)), false)
	check(Store.v2(AtlasLand.get_shape(cid, cv.shape)["points"][2]).distance_to(Vector2(0.2, 0.25)) < 0.002, "point dragged")
	_press(cv, cv.to_screen(Vector2(0.1, 0.05)), true)
	_press(cv, cv.to_screen(Vector2(0.1, 0.05)), false)
	eq((AtlasLand.get_shape(cid, cv.shape)["points"] as Array).size(), 5, "point added in the middle of an edge")
	_click(cv, cv.to_screen(Vector2(0.1, 0.05)), false, MOUSE_BUTTON_RIGHT)
	eq((AtlasLand.get_shape(cid, cv.shape)["points"] as Array).size(), 4, "right click removes a point")
	_click(cv, cv.to_screen(Vector2(0.95, 0.95)))
	eq(cv.shape, "", "a click beside it: back to the list")
	_click(cv, cv.to_screen(Vector2(0.12, 0.12)))
	eq(cv.shape, r["id"], "a click into it selects it")
	# a route that starts at a place
	panel.set_mode("land")
	_button(panel, "Draw route").pressed.emit()
	_click(cv, cv.to_screen(Vector2(0.1, 0.5)) + Vector2(3, 2))
	_click(cv, cv.to_screen(Vector2(0.1, 0.8)))
	_click(cv, cv.to_screen(Vector2(0.1, 0.8)), true)
	var route := AtlasLand.get_shape(cid, cv.shape)
	eq([AtlasLand.is_region(route), route["points"][0]], [false, [0.1, 0.5]], "a double click ends a route; it starts exactly at the place")
	# the pages can be built for everything
	for kind: String in ["river", "sea", "trail"]:
		route["kind"] = kind
		Atlas.save(cid)
		check(panel._side.get_child_count() > 3, "page of a route: " + kind)
	route["kind"] = "road"
	Atlas.save(cid)
	# measuring follows the routes
	panel.set_mode("measure")
	_click(cv, cv.to_screen(Vector2(0.1, 0.8)))
	_click(cv, cv.to_screen(Vector2(0.45, 0.5)))
	check(cv.route.size() == 3 and cv.route[1].distance_to(Vector2(0.1, 0.5)) < 0.005, "the way follows the roads (%s)" % cv.route)
	var back := InputEventKey.new()
	back.keycode = KEY_BACKSPACE
	back.pressed = true
	cv._gui_input(back)
	eq(cv.route.size(), 1, "⌫ takes back the whole click")
	_click(cv, cv.to_screen(Vector2(0.45, 0.5)), false, MOUSE_BUTTON_LEFT, true)
	eq(cv.route.size(), 2, "with Alt straight on")
	cv._gui_input(back)
	_click(cv, cv.to_screen(Vector2(0.45, 0.5)))
	# day by day
	_button(panel, "Travel day by day").pressed.emit()
	check(AtlasTrip.is_on(cid, mid) and cv.mode == "select" and panel._page() == "measure", "on the road, nothing to measure")
	check(cv.route.is_empty(), "the measured way is gone")
	_button(panel, "Next day").pressed.emit()
	eq((AtlasTrip.of(cid)["log"] as Array).size(), 1, "next day")
	_click(cv, cv.to_screen(Vector2(0.45, 0.5)))
	eq([panel._page(), panel._side.visible], ["select", true], "a place can be opened on the way")
	panel.set_mode("measure")
	_button(panel, "On until something happens").pressed.emit()
	check(not AtlasTrip.is_on(cid), "arrived")
	_button(panel, "Travel diary as a note")
	panel.show_journey("")
	eq(cv.mode, "measure", "back to measuring")
	check(panel._side.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.text.contains("→")), "list of earlier journeys")
	# player display
	var tv := AtlasCanvas.new()
	tv.player = true
	tv.size = Vector2(800, 400)
	add_child(tv)
	tv.show_map(cid, mid)
	await frames()
	tv.queue_free()
	view.queue_free()
	await frames()
	check(c.size() > 0, "done")


## Roads near the party are used, also as a detour; the GM can switch them off.
func test_roads_near() -> void:
	var road := AtlasLand.add_route(cid, mid, P([[0.1, 0.5], [0.5, 0.45], [0.9, 0.5]]))
	var w := AtlasLand.find_way(cid, mid, Vector2(0.12, 0.54), Vector2(0.88, 0.55))
	check(w.size() >= 3 and Array(w.slice(0, -1)).all(func(v: Vector2) -> bool: return not AtlasLand.route_near(cid, mid, v, 0.003).is_empty()), "close to a road: along it (%s)" % w)
	eq(w[w.size() - 1], Vector2(0.88, 0.55), "and on to the goal")
	eq(AtlasLand.find_way(cid, mid, Vector2(0.12, 0.54), Vector2(0.88, 0.55), false).size(), 1, "roads off: across the land")
	eq(AtlasLand.find_way(cid, mid, Vector2(0.12, 0.95), Vector2(0.88, 0.95)).size(), 1, "far from the road: straight")
	Atlas.state(cid)["travel"]["means"] = "fly"
	eq(AtlasLand.find_way(cid, mid, Vector2(0.12, 0.54), Vector2(0.88, 0.55)).size(), 1, "flying needs no road")
	Atlas.state(cid)["travel"]["means"] = "foot"
	AtlasLand.remove(cid, str(road["id"]))
