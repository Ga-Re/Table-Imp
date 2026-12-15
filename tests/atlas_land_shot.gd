extends Node
## Visual driver (world maps, third stage): C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/atlas_land_shot.gd

var out := OS.get_environment("C1_OUT")


func snap(name: String, vp: Viewport = null) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	(vp if vp != null else get_viewport()).get_texture().get_image().save_png(out.path_join(name + ".png"))


func world_picture() -> String:
	var n := FastNoiseLite.new()
	n.seed = 7
	n.frequency = 0.004
	var img := Image.create(1600, 1000, false, Image.FORMAT_RGB8)
	for y in 1000:
		for x in 1600:
			var v := n.get_noise_2d(x, y) + 0.25 - 0.9 * Vector2((x - 800) / 1100.0, (y - 500) / 700.0).length()
			img.set_pixel(x, y, Color("#2c5673") if v < -0.16 else (Color("#d9c48a") if v < -0.12 else (Color("#6f8f4e") if v < 0.12 else Color("#8d8577"))))
	var p := App.cache_dir("atlas_shot").path_join("Welt.png")
	img.save_png(p)
	return str(Library.import_file(p).get("id", ""))


func run() -> void:
	App.set_language(OS.get_environment("TT_LANG") if not OS.get_environment("TT_LANG").is_empty() else "en")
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
	var m := Atlas.add_map(cid, world_picture())
	var city := Atlas.add_map(cid, str(sc["map_id"]), "Grauenfels – Stadt")
	var mid := str(m["id"])
	var ids := []
	for d: Array in [["Grauenfels", 0.42, 0.42, "castle", "#e0a84a", "known"], ["Alter Stollen", 0.62, 0.55, "skull", "#e06c5c", "rumour"], ["Hafen Nebelbucht", 0.5, 0.7, "tent", "#5fa8d3", "known"],
			["Turm des Sehers", 0.68, 0.34, "star", "#b48ead", "unknown"], ["Finsterhain", 0.33, 0.6, "trees", "#7fb069", "rumour"], ["Zollbrücke", 0.55, 0.45, "flag", "#d8d8d8", "known"]]:
		var p := Atlas.add_place(cid, mid, Vector2(d[1], d[2]), str(d[0]))
		p["icon"] = d[3]; p["color"] = d[4]; p["revealed"] = d[5] == "known"; p["rumour"] = d[5] == "rumour"
		ids.append(str(p["id"]))
	Atlas.get_place(cid, ids[0])["submap_id"] = str(city["id"])
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0), Vector2(1, 0)]), 400, "Meilen")
	Atlas.set_scene_place(sc, ids[0])
	Atlas.party_to_place(cid, ids[0])
	App.navigate("campaigns", {"campaign_id": cid, "tab": "atlas"})
	await get_tree().create_timer(0.6).timeout
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	var panel := (view.detail_panel() as CampaignDetailPanel).atlas
	panel.show_map(mid)
	var wolves := EncounterTables.create("Wald bei Tag", "Wald")
	var row := Model.encounter_table_row("enemies")
	row["enemies"] = [{"ref": "", "name": "Wolf", "qty": "1d4+1", "cr": "1/4"}]
	row["text"] = "Das Rudel folgt der Gruppe schon eine Weile."
	wolves["rows"] = [row]
	EncounterTables.save(wolves)
	var pts := func(a: Array) -> PackedVector2Array: return PackedVector2Array(a.map(func(q: Array) -> Vector2: return Vector2(q[0], q[1])))
	var forest := AtlasLand.add_region(cid, mid, pts.call([[0.36, 0.34], [0.44, 0.33], [0.5, 0.4], [0.5, 0.6], [0.44, 0.66], [0.34, 0.64], [0.31, 0.5]]))
	forest["name"] = "Finsterhain"; forest["color"] = "#7fb069"; forest["table_id"] = wolves["id"]; forest["chance"] = 30.0; forest["shown"] = true
	AtlasLand.set_terrain(cid, str(forest["id"]), "forest")
	var hills := AtlasLand.add_region(cid, mid, pts.call([[0.53, 0.28], [0.66, 0.24], [0.76, 0.36], [0.74, 0.52], [0.62, 0.5], [0.54, 0.42]]))
	hills["name"] = "Graue Höhen"; hills["color"] = "#b48ead"; hills["shown"] = true
	AtlasLand.set_terrain(cid, str(hills["id"]), "mountain")
	var road := AtlasLand.add_route(cid, mid, pts.call([[0.42, 0.42], [0.47, 0.47], [0.5, 0.45], [0.55, 0.45], [0.6, 0.5], [0.62, 0.55]]))
	road["name"] = "Königsstraße"
	var trail := AtlasLand.add_route(cid, mid, pts.call([[0.5, 0.45], [0.52, 0.55], [0.49, 0.62], [0.5, 0.7]]))
	trail["name"] = "Schmugglerpfad"; trail["kind"] = "trail"
	var sea := AtlasLand.add_route(cid, mid, pts.call([[0.5, 0.7], [0.58, 0.72], [0.66, 0.66], [0.72, 0.72], [0.84, 0.7]]))
	sea["name"] = "Fährlinie"; sea["kind"] = "sea"
	Atlas.save(cid)
	panel.set_big(true)
	panel.set_mode("land")
	await snap("l1_list")
	panel.canvas.shape = str(forest["id"])
	panel.fill_card()
	await snap("l2_region")
	panel.canvas.shape = str(sea["id"])
	panel.fill_card()
	await snap("l3_route")
	panel.set_mode("measure")
	var way := PackedVector2Array([Vector2(0.42, 0.42)])
	way.append_array(AtlasLand.find_way(cid, mid, way[0], Vector2(0.5, 0.7)))
	way.append(Vector2(0.35, 0.55))
	panel.canvas.route = way
	panel.canvas.route_changed.emit()
	await snap("l4_plan")
	Play.open_player_preview(Vector2i(1280, 720))
	AtlasPanel.present(cid, mid)
	panel.set_out()
	panel.travel_on(1.0, false)
	AtlasTrip.go(cid)
	AtlasTrip.go(cid, 1.0, true, {"d100": [90, 90, 90, 5, 5, 5, 5, 5], "seed": 2})
	panel.fill_card()
	await get_tree().create_timer(2.0).timeout
	await snap("l5_tv", Play.window)
	await snap("l5_day")
	AtlasWalk.stop(cid)
	var day: Dictionary = (AtlasTrip.of(cid)["log"] as Array).back() if AtlasTrip.is_on(cid) else {}
	print("SHOT day ", day)
	while AtlasTrip.is_on(cid):
		panel.travel_on(1.0, true)
	AtlasWalk.stop(cid)
	await snap("l6_arrived")
	panel.show_journey("")
	await snap("l7_past")
	Play.close_player_window()
	App.set_continuous("atlas_shot", false)
