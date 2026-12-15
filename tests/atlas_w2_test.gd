extends Node
## World maps, second stage: states of a place, search, undo, veil, journey on the maps, frame of the player display,
## things dragged onto the map, look, large view.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/atlas_w2_test.gd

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
	cid = str(c["id"])
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Harbour fight")
	mid = str(Atlas.add_map(cid, picture("world", 800, 400))["id"])
	Atlas.add_map(cid, picture("city", 300, 300), "City")
	test_old_file()
	test_states_and_search(sc)
	test_undo(sc)
	test_veil()
	await test_journey()
	test_sections()
	await test_panel(c, sc)
	print("atlas_w2_test: %d failure(s)" % failures)


func map() -> Dictionary:
	return Atlas.get_map(cid, mid)


func test_old_file() -> void:
	var good := FileAccess.get_file_as_string(Atlas.path(cid))
	var wpath := Atlas.world_path(str(Campaigns.get_campaign(cid)["world_id"]))
	var good_world := FileAccess.get_file_as_string(wpath)
	Store.write_text(Atlas.path(cid), JSON.stringify({"version": 1, "maps": [{"id": "a", "name": "Old", "asset_id": "x", "w": 10, "h": 10}], "places": [{"id": "p", "map_id": "a", "name": "P", "revealed": true}], "party": {"map_id": "a", "pos": [0.1, 0.1], "place_id": ""}, "trail": {"map_id": "gone"}}))
	Atlas.reread()
	var m := Atlas.get_map(cid, "a")
	eq([m["pins"], m["labels"], m["tv_names"], AtlasVeil.is_on(m), Atlas.status(Atlas.get_place(cid, "p")), Atlas.state(cid)["trail"], Atlas.state(cid)["party_asset"]], [1.0, 1.0, true, false, "known", {}, ""], "a file of the first version opens with the usual look")
	Store.write_text(Atlas.path(cid), JSON.stringify({"maps": [{"id": "a", "pins": "big", "veil": 3}], "trail": 4}))
	Atlas.reread()
	eq([Atlas.get_map(cid, "a")["pins"], AtlasVeil.is_on(Atlas.get_map(cid, "a"))], [1.0, false], "odd values are replaced")
	Store.write_text(Atlas.path(cid), good)
	Store.write_text(wpath, good_world)
	Atlas.reread()


func test_states_and_search(sc: Dictionary) -> void:
	var a := Atlas.add_place(cid, mid, Vector2(0.25, 0.5), "Harbour town")
	var b := Atlas.add_place(cid, mid, Vector2(0.75, 0.5), "Tower")
	var inn := Atlas.add_place(cid, str(Atlas.maps(cid)[1]["id"]), Vector2(0.5, 0.5), "Harbour inn")
	eq(Atlas.status(a), "unknown", "new places are unknown")
	Atlas.set_status(cid, str(a["id"]), "rumour")
	eq([Atlas.status(a), a["revealed"]], ["rumour", false], "a rumour is not revealed for older versions of the app")
	Atlas.set_status(cid, str(a["id"]), "known")
	eq([Atlas.status(a), a["rumour"]], ["known", false], "known")
	Atlas.set_scene_place(sc, str(b["id"]))
	var names := func(list: Array) -> Array: return list.map(func(p: Dictionary) -> String: return p["name"])
	eq(names.call(Atlas.find_places(cid, "", "harb")), ["Harbour inn", "Harbour town", "Tower"], "search: names, and the scenes that happen there")
	eq(names.call(Atlas.find_places(cid, mid, "harbour TOWN")), ["Harbour town"], "search: all words, this map")
	eq(names.call(Atlas.find_places(cid, "", "", "scenes")), ["Tower"], "filter: with scenes")
	eq(names.call(Atlas.find_places(cid, "", "", "known")), ["Harbour town"], "filter: known")
	eq(inn["map_id"] != mid, true, "the inn is on the other map")


func test_undo(sc: Dictionary) -> void:
	var n := (Atlas.state(cid)["places"] as Array).size()
	var p: Dictionary = Atlas.find_places(cid, mid, "tower")[0]
	var id := str(p["id"])
	Atlas.move_place(cid, id, Vector2(0.1, 0.1))
	Atlas.remove_place(cid, id)
	eq(str(Campaigns.find_scene(str(sc["id"]))["place_id"]), "", "deleting a place releases its scene")
	check(Atlas.undo(cid), "undo")
	eq([(Atlas.state(cid)["places"] as Array).size(), str(Campaigns.find_scene(str(sc["id"]))["place_id"])], [n, id], "undo brings the place and its scene back")
	Atlas.undo(cid)
	check(Store.v2(Atlas.get_place(cid, id)["pos"]).is_equal_approx(Vector2(0.75, 0.5)), "second undo: the place is where it was")
	Atlas.redo(cid)
	eq(Atlas.get_place(cid, id)["pos"], [0.1, 0.1], "redo")
	Atlas.undo(cid)
	Atlas.get_place(cid, id)["name"] = "Old tower"
	Atlas.save(cid, "name")
	Atlas.get_place(cid, id)["name"] = "Old tower!"
	Atlas.save(cid, "name")
	check(not Atlas.can_redo(cid), "a new change ends redo")
	Atlas.undo(cid)
	eq(Atlas.get_place(cid, id)["name"], "Tower", "typing is one step")
	Atlas.save(cid)
	check(Atlas.can_redo(cid), "a save without a change is no step")
	var heard := []
	var ear := func(c: String) -> void: heard.append(c)
	Atlas.bus().changed.connect(ear)
	Atlas.reread()
	Atlas.save(cid)
	Atlas.bus().changed.disconnect(ear)
	check(heard.has("") and heard.has(cid), "open maps still hear changes after everything was read again")
	eq(Atlas.get_place(cid, id)["name"], "Tower", "undo is on disk")


func test_veil() -> void:
	var m := map()
	AtlasVeil.of(m)["on"] = true
	eq([AtlasVeil.explored(cid, m, Vector2(0.5, 0.5)), AtlasVeil.texture(cid, m).get_size()], [0.0, Vector2(1024, 512)], "everything is covered, the mask has the shape of the picture")
	var tex := AtlasVeil.texture(cid, m)
	AtlasVeil.stroke(cid, m, Vector2(0.2, 0.5), Vector2(0.4, 0.5), 0.05)
	check(AtlasVeil.explored(cid, m, Vector2(0.3, 0.5)) > 0.95 and AtlasVeil.explored(cid, m, Vector2(0.3, 0.9)) < 0.05, "a stroke lifts along its line")
	AtlasVeil.keep(cid, m)
	Atlas.save(cid)
	check(is_same(tex, AtlasVeil.texture(cid, m)), "all views keep the same texture")
	AtlasVeil.stroke(cid, m, Vector2(0.3, 0.5), Vector2(0.3, 0.5), 0.05, true)
	AtlasVeil.keep(cid, m)
	Atlas.save(cid)
	check(AtlasVeil.explored(cid, m, Vector2(0.3, 0.5)) < 0.05, "the veil can be put back")
	Atlas.undo(cid)
	check(AtlasVeil.explored(cid, map(), Vector2(0.3, 0.5)) > 0.95, "undo of a stroke")
	Atlas.reread()
	AtlasVeil._shared.clear()
	check(AtlasVeil.explored(cid, map(), Vector2(0.3, 0.5)) > 0.95 and AtlasVeil.explored(cid, map(), Vector2(0.9, 0.5)) < 0.05, "the veil is saved")
	Atlas.move_party(cid, mid, Vector2(0.9, 0.5))
	check(AtlasVeil.explored(cid, map(), Vector2(0.9, 0.5)) > 0.95, "it lifts where the party is put")
	AtlasVeil.of(map())["data"] = "not a picture"
	eq(AtlasVeil.explored(cid, map(), Vector2(0.9, 0.5)), 0.0, "damaged data: covered, no error")


func test_journey() -> void:
	AtlasVeil.fill(cid, map(), false)
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0.5), Vector2(1, 0.5)]), 100.0, "miles")
	var now := CampaignCalendar.now(cid)
	var way := PackedVector2Array([Vector2(0.25, 0.5), Vector2(0.5, 0.2), Vector2(0.75, 0.5)])
	var target: Dictionary = Atlas.find_places(cid, mid, "tower")[0]
	Atlas.journey(cid, mid, way, 2000, 2.5)
	var st := Atlas.state(cid)
	eq([st["party"]["place_id"], (st["trail"]["points"] as Array).size(), CampaignCalendar.now(cid) - now], [target["id"], 3, 2000], "a journey is saved at once")
	check(AtlasWalk.is_walking(cid, mid) and AtlasWalk.progress() < 0.5, "and the maps show the walk")
	check(AtlasVeil.explored(cid, map(), Vector2(0.75, 0.5)) < 0.1, "the veil at the end is still there")
	check(AtlasWalk.position().distance_to(way[0]) < 0.2, "the party begins at the start")
	eq(AtlasWalk.counter(), "Day 1 of 3", "day counter")
	check(AtlasWalk.shown_time(cid) - now < 200, "the shown clock starts at the departure, not at the arrival")
	var wd := CalendarWidget.new()
	wd.set_campaign(cid)
	add_child(wd)
	var start_text := str(wd.get("_time").text) + str(wd.get("_date").text)
	AtlasWalk._run["t0"] = int(AtlasWalk._run["t0"]) - int(float(AtlasWalk._run["seconds"]) * 500.0)
	AtlasWalk.tick()
	check(absi(AtlasWalk.shown_time(cid) - now - 1000) < 100, "half way: half of the time has passed on the shown clock")
	wd.refresh()
	check(str(wd.get("_time").text) + str(wd.get("_date").text) != start_text and str(wd.get("_time").text) != CalendarDef.time_text(CampaignCalendar.now(cid)), "the calendar in the top bar counts up")
	wd.queue_free()
	check(AtlasVeil.explored(cid, map(), Vector2(0.4, 0.32)) > 0.9 and AtlasVeil.explored(cid, map(), Vector2(0.75, 0.5)) < 0.1, "half way: lifted up to the party")
	eq(AtlasWalk.way_until(1.0)[2], way[2], "the whole way ends at its end")
	var rest := AtlasWalk.rest()
	check(rest[0].distance_to(AtlasWalk.position()) < 0.01 and rest[rest.size() - 1] == way[2], "the rest of the way begins at the party")
	AtlasWalk.stop(cid)
	check(not AtlasWalk.is_walking(cid) and AtlasVeil.explored(cid, map(), Vector2(0.75, 0.5)) > 0.9, "cut short: everything is as after the walk")
	eq(AtlasWalk.shown_time(cid), CampaignCalendar.now(cid), "cut short: the clock shows the arrival")
	Atlas.undo(cid)
	eq([CampaignCalendar.now(cid), Atlas.state(cid)["trail"]], [now, {}], "undo takes the journey and its time back")
	check(AtlasVeil.explored(cid, map(), Vector2(0.5, 0.2)) < 0.1, "and the veil")
	Atlas.redo(cid)
	eq(CampaignCalendar.now(cid) - now, 2000, "redo travels again")
	Atlas.journey(cid, mid, way)
	eq([AtlasWalk.counter(), CampaignCalendar.now(cid) - now], ["", 2000], "without a scale: no counter, no time")
	Atlas.move_party(cid, mid, Vector2(0.5, 0.5))
	eq([AtlasWalk.is_walking(cid), Atlas.state(cid)["trail"]], [false, {}], "putting the party somewhere ends the walk and its trail")
	await frames()


func test_sections() -> void:
	# a 2:1 picture on a 1:1 screen: the whole picture leaves room above and below
	eq(AtlasCanvas.section_on(Rect2(), 1.0, 2.0), Rect2(0, -0.5, 1, 2), "whole picture on another shape of screen")
	eq(AtlasCanvas.section_on(Rect2(0.25, 0.25, 0.5, 0.5), 2.0, 2.0), Rect2(0.25, 0.25, 0.5, 0.5), "same shape: the section itself")
	eq(AtlasCanvas.clamp_section(Rect2(0.8, -0.3, 0.5, 0.5)), Rect2(0.5, 0, 0.5, 0.5), "the frame stays on the picture")
	var r := AtlasPanel.section_around(PackedVector2Array([Vector2(0.1, 0.1), Vector2(0.6, 0.3)]))
	check(r.has_point(Vector2(0.1, 0.1)) and r.has_point(Vector2(0.6, 0.3)) and Rect2(0, 0, 1, 1).encloses(r), "section with the whole way")


func _press(c: Control, pos: Vector2, down: bool, alt: bool = false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = down
	ev.alt_pressed = alt
	ev.position = pos
	c.call("_gui_input", ev)


func _move(c: Control, pos: Vector2) -> void:
	var mo := InputEventMouseMotion.new()
	mo.position = pos
	c.call("_gui_input", mo)


func test_panel(c: Dictionary, sc: Dictionary) -> void:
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
	check(absf(cv.picture_rect().position.x) < 1.0 and absf(cv.picture_rect().size.x - cv.size.x) < 1.0 and cv.pad > 200.0, "the map is as big as the tab")
	cv._pan(Vector2(-5000, 0))
	check(absf(cv.picture_rect().end.x - (cv.size.x - cv.pad)) < 1.0, "and can be pulled out from under the card")
	cv.fit_free()
	check(cv.picture_rect().end.x <= cv.size.x - cv.pad + 1.0 and cv.visible_section().is_equal_approx(Rect2(0, 0, 1, 1)), "the whole map beside the card")
	# search
	panel.tray._search.text = "tower"
	panel.tray.fill()
	eq((cv.only as Dictionary).size(), 1, "search: only the hits stay bright")
	panel.tray.clear_search()
	eq(cv.only, null, "search cleared")
	# drag a scene, an NPC and a note onto the map
	var npc := NpcStore.create("Mira")
	var note := Notes.create_note(cid, "Old legend")
	var data := {"type": CampaignTree.DRAG_TYPE, "meta": {"kind": "scene", "campaign_id": cid, "session_id": sc["session_id"], "scene_id": sc["id"]}}
	var spot := cv.to_screen(Vector2(0.4, 0.8))
	check(cv._can_drop_data(spot, data), "a scene of the campaign tree can be dropped")
	check(not cv._can_drop_data(spot, {"type": CampaignTree.DRAG_TYPE, "meta": {"kind": "scene", "campaign_id": "other"}}), "a scene of another campaign cannot")
	check(not cv._can_drop_data(spot, "text") and not cv._can_drop_data(Vector2(-50, -50), data), "nor anything else, nor outside the picture")
	var before := str(Campaigns.find_scene(str(sc["id"]))["place_id"])
	cv._drop_data(spot, data)
	var made := str(Campaigns.find_scene(str(sc["id"]))["place_id"])
	eq([Atlas.get_place(cid, made)["name"], cv.selected], ["Harbour fight", made], "dropped on the empty map: a new place of its name, selected")
	cv._drop_data(cv.to_screen(Vector2(0.4, 0.8)), {"type": "dmc_npc", "id": npc["id"]})
	cv._drop_data(cv.to_screen(Vector2(0.4, 0.8)), {"type": "dmc_notes", "ids": [note["id"]]})
	eq([Atlas.get_place(cid, made)["npc_ids"], Atlas.get_place(cid, made)["note_ids"]], [[npc["id"]], [note["id"]]], "dropped on a place: linked")
	panel.undo()
	panel.undo()
	panel.undo()
	eq([Atlas.get_place(cid, made), str(Campaigns.find_scene(str(sc["id"]))["place_id"])], [{}, before], "a drop is one undo step")
	# click instead of drag
	panel.tray.show_tab("npcs")
	panel.tray.put_requested.emit({"type": "dmc_npc", "id": npc["id"]}, "Mira")
	eq(cv.mode, "place", "an entry was clicked: waits for the map")
	_press(cv, cv.to_screen(Vector2(0.6, 0.85)), true)
	check(Atlas.find_places(cid, mid, "mira").size() == 1 and cv.mode == "select", "then a click puts it there")
	panel.undo()
	panel.tray.show_tab("places")
	# veil brush
	AtlasVeil.fill(cid, map(), false)
	Atlas.save(cid)
	panel.set_mode("veil")
	cv.brush = 0.05
	_press(cv, cv.to_screen(Vector2(0.2, 0.2)), true)
	_move(cv, cv.to_screen(Vector2(0.3, 0.2)))
	_press(cv, cv.to_screen(Vector2(0.3, 0.2)), false)
	check(AtlasVeil.explored(cid, map(), Vector2(0.25, 0.2)) > 0.9, "brush lifts the veil")
	_press(cv, cv.to_screen(Vector2(0.25, 0.2)), true, true)
	_press(cv, cv.to_screen(Vector2(0.25, 0.2)), false)
	check(AtlasVeil.explored(cid, map(), Vector2(0.25, 0.2)) < 0.1, "Alt puts it back")
	panel.undo()
	check(AtlasVeil.explored(cid, map(), Vector2(0.25, 0.2)) > 0.9, "a stroke is one undo step")
	# pages
	panel.set_mode("map")
	eq([cv.mode, panel._side.find_children("*", "HSlider", true, false).size()], ["select", 2], "page of the map")
	panel.set_mode("measure")
	# frame of the player display
	check(not panel.is_on_tv() and not cv.frame_on, "not on the player display yet")
	panel.set_mode("select")
	panel.show_to_players()
	check(panel.is_on_tv() and cv.frame_on, "shown: the frame appears")
	var f := cv._frame_screen()
	eq(cv.frame_part(f.position), "tl", "corner")
	_press(cv, f.position, true)
	_move(cv, f.get_center())
	_press(cv, f.get_center(), false)
	var sec: Rect2 = (Play.current_handout()["atlas"] as Dictionary)["section"]
	check(absf(sec.size.x / sec.size.y * 2.0 - cv.frame_aspect) < 0.01 and sec.size.x < 0.8, "a corner zooms and keeps the shape of the screen (%s)" % sec)
	var plate := cv._plate().get_center()
	eq(cv.frame_part(plate), "move", "plate")
	_press(cv, plate, true)
	_move(cv, plate + Vector2(-60, 0))
	_press(cv, plate + Vector2(-60, 0), false)
	var moved: Rect2 = (Play.current_handout()["atlas"] as Dictionary)["section"]
	check(moved.position.x < sec.position.x - 0.01 and is_equal_approx(moved.size.x, sec.size.x), "the plate moves it live")
	# a journey outside the section takes the frame along
	cv.route = PackedVector2Array([Vector2(0.05, 0.1), Vector2(0.95, 0.9)])
	panel.travel()
	sec = (Play.current_handout()["atlas"] as Dictionary)["section"]
	check(sec.has_point(Vector2(0.05, 0.1)) and sec.has_point(Vector2(0.95, 0.9)), "the journey is in the picture")
	check(not panel._side.find_children("*", "Button", true, false).is_empty() and not panel.tray.visible, "the card shows the journey")
	AtlasWalk.stop(cid)
	check(panel.tray.visible, "then the list again")
	Play.clear_handout()
	check(not cv.frame_on, "hidden: no frame")
	# player canvas glides
	var tv := AtlasCanvas.new()
	tv.player = true
	tv.size = Vector2(800, 400)
	add_child(tv)
	tv.show_map(cid, mid)
	tv.glide(Rect2(0.2, 0.2, 0.3, 0.3))
	eq(tv.focus_rect, Rect2(0.2, 0.2, 0.3, 0.3), "player display takes the section")
	tv.queue_free()
	# large view
	panel.set_big(true)
	await frames()
	check(panel.is_big() and cv.is_visible_in_tree() and cv.size.x > 1000.0, "large view fills the window (%s)" % cv.size)
	panel.set_big(false)
	await frames()
	check(not panel.is_big() and panel.is_ancestor_of(cv), "and back")
	panel.set_big(true)
	var over: Control = panel._over
	view.open({"scene_id": str(sc["id"])})
	await frames(4)
	check(not is_instance_valid(cv) and not is_instance_valid(over), "opening a scene from the large view closes it")
	view.queue_free()
	await frames()
	check(c.size() > 0, "done")
