extends Node
## World map in the Play view: W, ⇧W, journeys by a click, scenes of encounters.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_world_test.gd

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


func key(view: Control, code: Key, shift: bool = false) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.shift_pressed = shift
	view.call("_unhandled_key_input", e)


func run() -> void:
	get_window().size = Vector2i(1400, 860)
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var view: Control = (load("res://play/play_view.gd") as GDScript).new()
	view.size = Vector2(1400, 860)
	add_child(view)
	Play.start_scene(sc)
	await frames(4)
	check(Play.has_map() and not view.world_open() and view._strip.visible, "a scene begins on its battle map")
	key(view, KEY_W)
	check(view.world_open() and not view._strip.visible and not view._bar.visible, "W opens the world map, the battle tools rest")
	check(not PlayWorldMap.on_tv(), "the players notice nothing")
	# a campaign without a world map shows how to get one; then one is there
	var f := App.cache_dir("atlas_test").path_join("world.png")
	Image.create(800, 400, false, Image.FORMAT_RGB8).save_png(f)
	var mid := str(Atlas.add_map(cid, str(Library.import_file(f).get("id", "")))["id"])
	var a := Atlas.add_place(cid, mid, Vector2(0.2, 0.5), "West")
	var b := Atlas.add_place(cid, mid, Vector2(0.6, 0.5), "East")
	Atlas.party_to_place(cid, str(a["id"]))
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0.5), Vector2(1, 0.5)]), 240.0, "miles")
	key(view, KEY_ESCAPE)
	check(not view.world_open() and view._strip.visible, "Esc goes back")
	key(view, KEY_W)
	await frames(4)
	var panel: AtlasPanel = view.world_map().panel
	eq(panel.canvas.map_id, mid, "the map of the party")
	# keys of the battle map rest
	var tool_before: String = view.tools.tool
	key(view, KEY_M)
	eq(view.tools.tool, tool_before, "tool letters do nothing over the world map")
	# ⇧W
	key(view, KEY_W, true)
	check(PlayWorldMap.on_tv() and view.world_open(), "⇧W shows it to the players")
	key(view, KEY_W, true)
	check(not PlayWorldMap.on_tv(), "and takes it away")
	# travel by a click on a place
	check(panel.can_travel_to(Store.v2(b["pos"])) and not panel.can_travel_to(Store.v2(a["pos"])), "only to somewhere else")
	panel.travel_to(Store.v2(b["pos"]))
	eq([panel.canvas.route.size(), panel._page()], [2, "measure"], "the way is there, only to be confirmed")
	panel.set_out()
	AtlasTrip.go(cid)
	check(not panel.can_travel_to(Store.v2(a["pos"])), "not while on the road")
	# an encounter becomes the running scene and back again
	var day: Dictionary = AtlasTrip.of(cid)["log"][0]
	AtlasTrip.set_encounter(cid, day, AtlasMeet.generate({"mood": "friendly", "seed": 4}))
	AtlasPanel.present(cid, mid)
	panel.play_encounter(mid, day)
	await frames(4)
	eq(str(Play.active_scene()["kind"]), "social", "the encounter runs")
	check(not view.world_open() and view._nomap.visible and view._nomap_world.visible, "its text is there, with a button back to the map")
	check(PlayWorldMap.on_tv(), "without a map of its own the players keep the world map")
	key(view, KEY_W)
	await frames(2)
	check(view.world_open() and view.world_map().panel._page() == "measure" and AtlasTrip.is_on(cid), "W: the journey goes on")
	Play.start_scene(sc)
	await frames(4)
	check(not view.world_open() and not PlayWorldMap.on_tv(), "a scene with a map: everybody sees the battle map")
	# a travel scene without a map
	var t := CampaignOps.create_scene(cid, str(sc["session_id"]), "On the road", "travel")
	Play.start_scene(t)
	await frames(4)
	check(view.world_open(), "a travel scene without a map opens the world map")
	# module off
	var camp := Campaigns.get_campaign(cid)
	CampaignSettings.set_module(camp, "atlas", false)
	Campaigns.save_campaign(camp)
	Play.start_scene(sc)
	await frames(4)
	key(view, KEY_W)
	check(not view.world_open() and not view._world_btn.visible, "module off: no globe, no W")
	Play.stop()
	await frames(2)
	view.queue_free()
	await frames()
	print("play_world_test: %d failure(s)" % failures)
