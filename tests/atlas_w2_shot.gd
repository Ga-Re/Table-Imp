extends Node
## Visual driver (world maps, second stage): C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/atlas_w2_shot.gd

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
	await snap("b1_tab")
	panel.set_big(true)
	await snap("b2_big")
	panel.tray._search.text = "nebel"
	panel.tray.fill()
	await snap("b3_search")
	panel.tray.clear_search()
	panel.tray.show_tab("scenes")
	await snap("b4_scenes")
	panel.tray.show_tab("places")
	panel.show_place(ids[0])
	await snap("b5_place")
	panel.set_mode("map")
	await snap("b6_map")
	panel.set_mode("veil")
	var v := AtlasVeil.of(Atlas.get_map(cid, mid))
	v["on"] = true
	Atlas.party_to_place(cid, ids[0])
	AtlasVeil.stroke(cid, Atlas.get_map(cid, mid), Vector2(0.42, 0.42), Vector2(0.36, 0.3), 0.08)
	AtlasVeil.keep(cid, Atlas.get_map(cid, mid))
	Atlas.save(cid)
	await snap("b7_veil")
	Play.open_player_preview(Vector2i(1280, 720))
	AtlasPanel.present(cid, mid)
	await snap("b8_tv", Play.window)
	panel.move_frame(Rect2(0.25, 0.25, 0.42, 0.5))
	await get_tree().create_timer(1.6).timeout
	await snap("b9_frame")
	await snap("b9_tv", Play.window)
	panel.set_mode("measure")
	panel.canvas.route = PackedVector2Array([Vector2(0.42, 0.42), Vector2(0.47, 0.5), Vector2(0.46, 0.6), Vector2(0.5, 0.7)])
	panel.canvas.route_changed.emit()
	await snap("c1_travel")
	panel.travel()
	await get_tree().create_timer(3.2).timeout
	await snap("c2_walk_tv", Play.window)
	await snap("c2_walk")
	AtlasWalk.stop(cid)
	await snap("c3_arrived_tv", Play.window)
	var state := Atlas.state(cid)
	var token := ""
	for it: Dictionary in Library.query({"kind": "creature"}):
		token = str(it["id"])
		break
	state["party_asset"] = token
	Atlas.get_map(cid, mid)["pins"] = 1.7
	Atlas.get_map(cid, mid)["labels"] = 1.4
	Atlas.save(cid)
	await snap("c4_look_tv", Play.window)
	Play.close_player_window()
	App.set_continuous("atlas_shot", false)
