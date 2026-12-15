extends "res://tests/atlas_land_shot.gd"
## Visual driver (world map in Play, encounters): C1_OUT=<dir> TT_LANG=de C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/play_world_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("atlas_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var mid := str(Atlas.add_map(cid, world_picture())["id"])
	var ids := []
	for d: Array in [["Grauenfels", 0.42, 0.42, "castle", "#e0a84a", "known"], ["Alter Stollen", 0.62, 0.55, "skull", "#e06c5c", "rumour"], ["Hafen Nebelbucht", 0.5, 0.7, "tent", "#5fa8d3", "known"]]:
		var p := Atlas.add_place(cid, mid, Vector2(d[1], d[2]), str(d[0]))
		p["icon"] = d[3]; p["color"] = d[4]; p["revealed"] = d[5] == "known"; p["rumour"] = d[5] == "rumour"
		ids.append(str(p["id"]))
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0), Vector2(1, 0)]), 400, "Meilen")
	var pts := func(a: Array) -> PackedVector2Array: return PackedVector2Array(a.map(func(q: Array) -> Vector2: return Vector2(q[0], q[1])))
	AtlasLand.add_route(cid, mid, pts.call([[0.42, 0.42], [0.47, 0.5], [0.49, 0.62], [0.5, 0.7]]))["name"] = "Küstenstraße"
	Atlas.party_to_place(cid, ids[0])
	Play.start_scene(sc)
	await get_tree().create_timer(1.0).timeout
	await snap("p0_battle")
	var view: Control = get_tree().root.find_children("*", "PlayWorldMap", true, false)[0].get_parent().get_parent()
	while not view.has_method("set_world"):
		view = view.get_parent()
	view.set_world(true)
	var panel: AtlasPanel = view.world_map().panel
	await get_tree().create_timer(0.6).timeout
	panel.show_place(ids[2])
	await snap("p1_place")
	Atlas.state(cid)["travel"]["means"] = "coach"
	panel.travel_to(Store.v2(Atlas.get_place(cid, ids[2])["pos"]))
	await snap("p2_plan")
	panel.set_out()
	AtlasTrip.go(cid)
	AtlasWalk.stop(cid)
	var day: Dictionary = AtlasTrip.of(cid)["log"][0]
	for s in 80:
		var r := AtlasMeet.generate({"mood": "friendly", "seed": s})
		if r["title"] == "Reisender Händler":
			AtlasTrip.set_encounter(cid, day, r, "")
			break
	panel.fill_card()
	await snap("p3_suggestion")
	AtlasTrip.decide(cid, day, true)
	await snap("p4_happens")
	var dlg := AtlasMeetPanel.choose(panel, cid, mid, Vector2(0.45, 0.45), func(_r: Dictionary) -> void: pass)
	await snap("p5_choose", dlg)
	dlg.queue_free()
	panel.play_encounter(mid, day)
	await get_tree().create_timer(0.8).timeout
	await snap("p6_scene")
	view.set_world(true)
	panel.set_mode("meet")
	AtlasMeet.prepare(cid, {"title": "Der alte Freund", "mood": "friendly", "text": "Er hat Neuigkeiten aus der Hauptstadt."})
	AtlasMeet.prepare(cid, {"title": "Wegelagerer der Roten Hand", "mood": "hostile"})
	await snap("p7_list")
	panel.meet = str(AtlasMeet.list(cid)[0]["id"])
	panel.fill_card()
	await snap("p8_one")
	App.navigate("generators", {"section": "travel"})
	await get_tree().create_timer(0.8).timeout
	await snap("p9_generator")
	Play.stop()
	App.set_continuous("atlas_shot", false)
