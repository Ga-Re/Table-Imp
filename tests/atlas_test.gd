extends Node
## World maps (campaigns stage C2): data, distances, journeys, scenes, canvas input, tab, player display.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/atlas_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func picture(name: String, w: int, h: int) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.4, 0.3))
	var p := App.cache_dir("atlas_test").path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p).get("id", ""))


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("World")
	var cid := str(c["id"])
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Harbour fight")
	var world := picture("world", 800, 400)
	var city := picture("city", 300, 300)
	check(not world.is_empty() and not city.is_empty(), "pictures imported")
	test_data(cid, sc, world, city)
	test_damaged(cid)
	test_travel()
	await test_canvas(cid)
	await test_panel(cid, sc)
	await test_play(cid, sc)
	test_copy(c)
	print("atlas_test: %d failure(s)" % failures)


func test_data(cid: String, sc: Dictionary, world: String, city: String) -> void:
	var m := Atlas.add_map(cid, world)
	var m2 := Atlas.add_map(cid, city, "City")
	eq([m["name"], m["w"], m["h"]], ["World map", 800, 400], "first map is the world map, with its size")
	var p := Atlas.add_place(cid, str(m["id"]), Vector2(0.25, 0.5), "Harbour town")
	var q := Atlas.add_place(cid, str(m["id"]), Vector2(0.75, 0.5), "")
	eq(q["name"], "Place", "a place always has a name")
	p["submap_id"] = str(m2["id"])
	var inn := Atlas.add_place(cid, str(m2["id"]), Vector2(1.4, -2), "Inn")
	eq(inn["pos"], [1.0, 0.0], "places stay on the picture")
	eq(Atlas.place_path(cid, str(inn["id"])), "Harbour town › Inn", "path over the detailed map")
	inn["submap_id"] = str(m["id"])         # a circle of maps
	check(Atlas.place_path(cid, str(inn["id"])).length() < 400, "maps that point at each other do not hang")
	inn["submap_id"] = ""
	Atlas.save(cid)
	Atlas.set_scene_place(sc, str(p["id"]))
	eq(Atlas.scenes_at(cid, str(p["id"])).size(), 1, "scene at the place")
	eq(Atlas.scenes_at(cid, "").size(), 0, "no place = no scenes")
	Atlas.scene_started(sc)
	eq(Atlas.state(cid)["party"]["place_id"], p["id"], "a started scene moves the party")
	Atlas.move_place(cid, str(p["id"]), Vector2(0.3, 0.5))
	check(Store.v2(Atlas.state(cid)["party"]["pos"]).distance_to(Vector2(0.3, 0.5)) < 0.0001, "the party moves with its place")
	Atlas.move_place(cid, str(p["id"]), Vector2(0.25, 0.5))
	Atlas.reread()
	eq([Atlas.maps(cid).size(), Atlas.places_of(cid, str(m["id"])).size()], [2, 2], "saved on disk")


func test_damaged(cid: String) -> void:
	var good := FileAccess.get_file_as_string(Atlas.path(cid))
	var wpath := Atlas.world_path(str(Campaigns.get_campaign(cid)["world_id"]))
	var good_world := FileAccess.get_file_as_string(wpath)
	for bad: String in ["{", "[]", "{\"maps\": 3, \"places\": {}, \"party\": 1, \"travel\": null}", "{\"maps\": [1, {\"id\": \"a\"}], \"places\": [{\"id\": \"x\", \"map_id\": \"gone\"}, {\"id\": \"y\", \"map_id\": \"a\", \"note_ids\": 4}]}"]:
		Store.write_text(Atlas.path(cid), bad)
		Store.write_text(wpath, bad)
		Atlas.reread()
		check(Atlas.maps(cid).size() <= 1 and Atlas.state(cid)["party"] is Dictionary and Atlas.hours_per_day(cid) == 8.0, "odd file: %s" % bad)
	eq(Atlas.places_of(cid, "a").size(), 1, "odd file: the usable place stays")
	Store.write_text(Atlas.path(cid), good)
	Store.write_text(wpath, good_world)
	Atlas.reread()


func test_travel() -> void:
	var m := {"w": 800, "h": 400, "per_width": 100.0, "unit": "miles"}
	eq(Atlas.distance(m, PackedVector2Array([Vector2(0, 0), Vector2(1, 0)])), 100.0, "width = 100 miles")
	check(absf(Atlas.distance(m, PackedVector2Array([Vector2(0, 0), Vector2(0, 1)])) - 50.0) < 0.001, "height respects the picture's shape")
	eq(Atlas.travel_time(12.0, 24.0, 8.0), {"walk": 240, "total": 240}, "half a day's march = 4 hours")
	eq(Atlas.travel_time(24.0, 24.0, 8.0), {"walk": 480, "total": 480}, "one day: there in the evening")
	eq(Atlas.travel_time(60.0, 24.0, 8.0), {"walk": 1200, "total": 2 * 1440 + 240}, "two and a half days")
	eq(Atlas.travel_time(0.0, 24.0, 8.0), {"walk": 0, "total": 0}, "no way, no time")


func _mouse(c: Control, pos: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, dbl: bool = false) -> void:
	for down: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = button
		ev.pressed = down
		ev.double_click = dbl and down
		ev.position = pos
		c.call("_gui_input", ev)


func _drag(c: Control, from: Vector2, to: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = from
	c.call("_gui_input", ev)
	for i in 4:
		var mo := InputEventMouseMotion.new()
		mo.position = from.lerp(to, float(i + 1) / 4.0)
		mo.relative = (to - from) / 4.0
		c.call("_gui_input", mo)
	ev = ev.duplicate()
	ev.pressed = false
	ev.position = to
	c.call("_gui_input", ev)


func test_canvas(cid: String) -> void:
	var m: Dictionary = Atlas.maps(cid)[0]
	var cv := AtlasCanvas.new()
	cv.size = Vector2(800, 600)
	add_child(cv)
	cv.show_map(cid, str(m["id"]))
	for i in 100:
		if cv.has_picture():
			break
		await frames(2)
	check(cv.has_picture(), "canvas: picture loaded")
	eq(cv.to_screen(Vector2(0.25, 0.5)).round(), Vector2(200, 300), "canvas: fits the width, centred")
	var p: Dictionary = Atlas.places_of(cid, str(m["id"]))[0]
	var got := {"clicked": "", "moved": null, "empty": null}
	cv.place_clicked.connect(func(id: String) -> void: got["clicked"] = id)
	cv.place_moved.connect(func(_id: String, pos: Vector2) -> void: got["moved"] = pos)
	cv.empty_activated.connect(func(pos: Vector2) -> void: got["empty"] = pos)
	_mouse(cv, Vector2(200, 300))
	eq([got["clicked"], got["moved"]], [p["id"], null], "canvas: a click selects and does not move")
	_drag(cv, Vector2(200, 300), Vector2(280, 300))
	check(got["moved"] != null and (got["moved"] as Vector2).distance_to(Vector2(0.35, 0.5)) < 0.001, "canvas: drag moves a place (%s)" % str(got["moved"]))
	_mouse(cv, Vector2(400, 420), MOUSE_BUTTON_LEFT, true)
	check(got["empty"] != null, "canvas: double click on the empty map")
	cv.zoom_by(4.0, Vector2(200, 300))
	check(cv.to_screen(Vector2(0.25, 0.5)).distance_to(Vector2(200, 300)) < 1.0, "canvas: zooms around the pointer")
	cv.zoom_by(0.001, Vector2(0, 0))
	eq(cv.visible_section(), Rect2(0, 0, 1, 1), "canvas: never smaller than the whole map")
	cv.mode = "measure"
	_mouse(cv, Vector2(204, 302))
	_mouse(cv, cv.to_screen(Vector2(0.75, 0.5)) + Vector2(3, 3))
	eq(cv.route, PackedVector2Array([Vector2(0.25, 0.5), Vector2(0.75, 0.5)]), "canvas: the way snaps to places")
	cv.player = true
	_mouse(cv, Vector2(100, 300))
	eq(cv.route.size(), 2, "canvas: the player display takes no input")
	cv.queue_free()
	await frames()


func test_panel(cid: String, sc: Dictionary) -> void:
	var view := CampaignView.new()
	view.size = Vector2(1200, 760)
	add_child(view)
	await frames()
	view.open({"campaign_id": cid, "tab": "atlas"})
	await frames()
	var panel := (view.detail_panel() as CampaignDetailPanel).atlas
	eq(view.detail_panel().current_tab_key(), "atlas", "tab opens")
	var map_id := panel.canvas.map_id
	Atlas.set_scale(cid, map_id, PackedVector2Array([Vector2(0, 0.5), Vector2(0.5, 0.5)]), 60.0, "miles")
	eq(Atlas.get_map(cid, map_id)["per_width"], 120.0, "scale from a known distance")
	panel.set_mode("measure")
	panel.canvas.route = PackedVector2Array([Vector2(0.25, 0.5), Vector2(0.75, 0.5)])
	panel.canvas.route_changed.emit()
	var before := CampaignCalendar.now(cid)
	var q: Dictionary = Atlas.places_of(cid, map_id)[1]
	panel.travel()
	eq(CampaignCalendar.now(cid) - before, 2 * 1440 + 240, "journey: 60 miles at 24 a day moves the calendar")
	eq(Atlas.state(cid)["party"]["place_id"], q["id"], "journey: the party is at the place where the way ends")
	# typing in the side panel keeps its field
	panel.show_place(str(q["id"]))
	var name: LineEdit = panel._side.find_children("*", "LineEdit", true, false)[0]
	name.text = "Tower"
	name.text_changed.emit("Tower")
	check(str(Atlas.get_place(cid, str(q["id"]))["name"]) != "Tower", "side panel: a name that is being typed is not saved yet")
	name.text_submitted.emit("Tower")
	check(is_instance_valid(name) and not name.is_queued_for_deletion() and str(Atlas.get_place(cid, str(q["id"]))["name"]) == "Tower", "side panel: Enter saves the name and does not rebuild the field")
	Atlas.get_place(cid, str(q["id"]))["npc_ids"] = ["gone"]
	Atlas.get_place(cid, str(q["id"]))["note_ids"] = ["gone"]
	Atlas.save(cid)
	await frames()
	# the scene page
	view.open({"scene_id": str(sc["id"])})
	await frames()
	var row: HBoxContainer = view.detail_panel().get("_place_row")
	check(row.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.text == "Harbour town"), "scene page names the place")
	# removing the map releases the scene
	var only := Atlas.add_map(cid, str(Atlas.maps(cid)[0]["asset_id"]), "Temp")
	var tp := Atlas.add_place(cid, str(only["id"]), Vector2(0.5, 0.5), "T")
	var old := str(sc["place_id"])
	Atlas.set_scene_place(sc, str(tp["id"]))
	Atlas.remove_map(cid, str(only["id"]))
	eq(str(sc["place_id"]), "", "removed map: the scene has no place any more")
	Atlas.set_scene_place(sc, old)
	var camp := Campaigns.get_campaign(cid)
	CampaignSettings.set_module(camp, "atlas", false)
	Campaigns.save_campaign(camp)
	await frames(10)
	check(not (view.detail_panel().get("_place_row") as Control).visible, "module off: no place row")
	Atlas.state(cid)["party"] = {}
	Atlas.scene_started(sc)
	eq(Atlas.state(cid)["party"], {}, "module off: scenes do not move the party")
	CampaignSettings.set_module(camp, "atlas", true)
	Campaigns.save_campaign(camp)
	view.queue_free()
	await frames()


func test_play(cid: String, sc: Dictionary) -> void:
	Play.start_scene(sc)
	await frames(3)
	eq(str((Atlas.state(cid)["party"] as Dictionary).get("place_id", "")), str(sc["place_id"]), "play: starting the scene places the party")
	var w := PlayWindow.new()
	add_child(w)
	await frames()
	var m: Dictionary = Atlas.maps(cid)[0]
	w.show_handout({"atlas": {"campaign_id": cid, "map_id": str(m["id"]), "section": Rect2(0.2, 0.2, 0.4, 0.4)}, "caption": ""})
	var cv: AtlasCanvas = w.get("_handout_atlas")
	check(cv.visible and cv.player and not (w.get("_handout_card") as Control).visible, "player display: the map instead of the text card")
	w.show_handout({"bbcode": "Hi"})
	check(not cv.visible and (w.get("_handout_card") as Control).visible, "player display: a text handout again")
	w.queue_free()
	AtlasPanel.present(cid, str(m["id"]))
	eq(str((Play.current_handout()["atlas"] as Dictionary)["map_id"]), str(m["id"]), "play: the map is the current handout")
	eq(RemoteApi.handout_view(Play.current_handout())["title"], str(m["name"]), "remote: phones get only the title")
	Play.stop()
	await frames()


func test_copy(c: Dictionary) -> void:
	var cid := str(c["id"])
	var copy := str(CampaignOps.duplicate_campaign(c)["id"])
	eq(Atlas.maps(copy).size(), Atlas.maps(cid).size(), "copy: maps")
	var sc := Campaigns.list_scenes(copy, str(Campaigns.list_sessions(copy)[0]["id"]))[0]
	eq(Atlas.place_path(copy, str(sc["place_id"])), "Harbour town", "copy: the scenes keep their places")
	eq(Campaigns.get_campaign(copy)["world_id"], c["world_id"], "copy: the same world")
	var added := Atlas.add_place(copy, str(Atlas.maps(copy)[0]["id"]), Vector2.ZERO, "In the world")
	check(not Atlas.get_place(cid, str(added["id"])).is_empty(), "copy: a new place belongs to the world, both campaigns see it")
	Atlas.set_status(copy, str(added["id"]), "known")
	eq([Atlas.status(Atlas.get_place(copy, str(added["id"]))), Atlas.status(Atlas.get_place(cid, str(added["id"])))], ["known", "unknown"], "copy: what the players know stays per campaign")
	Atlas.remove_place(copy, str(added["id"]))
