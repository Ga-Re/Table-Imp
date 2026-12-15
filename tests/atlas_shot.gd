extends Node
## Visual driver (world maps): C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/atlas_shot.gd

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
	App.navigate("campaigns", {"campaign_id": cid, "tab": "atlas"})
	await snap("a0_empty")
	var m := Atlas.add_map(cid, world_picture())
	var city := Atlas.add_map(cid, str(sc["map_id"]), "Grauenfels – Stadt")
	var mid := str(m["id"])
	var p := Atlas.add_place(cid, mid, Vector2(0.42, 0.42), "Grauenfels")
	p["icon"] = "castle"; p["revealed"] = true; p["submap_id"] = str(city["id"])
	var q := Atlas.add_place(cid, mid, Vector2(0.62, 0.55), "Alter Stollen")
	q["icon"] = "skull"; q["color"] = "#e06c5c"
	var r := Atlas.add_place(cid, mid, Vector2(0.5, 0.7), "Hafen Nebelbucht")
	r["icon"] = "tent"; r["color"] = "#5fa8d3"; r["revealed"] = true
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0), Vector2(1, 0)]), 400, "Meilen")
	Atlas.party_to_place(cid, str(p["id"]))
	Atlas.set_scene_place(sc, str(p["id"]))
	await get_tree().create_timer(0.5).timeout
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	var panel := (view.detail_panel() as CampaignDetailPanel).atlas
	panel.show_map(mid)
	await snap("a1_list")
	panel.show_place(str(p["id"]))
	await snap("a2_place")
	panel.set_mode("measure")
	panel.canvas.route = PackedVector2Array([Vector2(0.42, 0.42), Vector2(0.48, 0.55), Vector2(0.5, 0.7)])
	panel.canvas.route_changed.emit()
	await snap("a3_travel")
	panel.show_map(str(city["id"]))
	await get_tree().create_timer(2.0).timeout
	await snap("a4_mapfile")
	panel.show_map(mid)
	view.open({"scene_id": str(sc["id"])})
	await snap("a5_scene")
	var d := AtlasPlacePicker.open(view.detail_panel(), sc, func() -> void: pass)
	await snap("a6_picker", d)
	d.hide()
	d.queue_free()
	Play.open_player_preview(Vector2i(1280, 720))
	AtlasPanel.present(cid, mid)
	await get_tree().create_timer(0.6).timeout
	await snap("a7_tv", Play.window)
	Play.close_player_window()
