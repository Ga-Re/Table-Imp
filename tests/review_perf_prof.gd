extends Node
## Reviewer driver (performance lens): where does the time go when one wall vertex / one PC token
## moves on the stress map (see review_perf_map.gd)?

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func ms(label: String, c: Callable, reps: int = 1) -> void:
	var t0 := Time.get_ticks_usec()
	for i in reps:
		c.call()
	print("PROF %-56s %8.2f ms" % [label, (Time.get_ticks_usec() - t0) / 1000.0 / reps])


func frame_gap(label: String, n: int = 3) -> void:
	var worst := 0.0
	var t := Time.get_ticks_usec()
	for i in n:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - t) / 1000.0)
		t = now
	print("PROF %-56s %8.2f ms (worst of next %d frames)" % [label, worst, n])


func run() -> void:
	await Library.wait_idle()
	var gen: Node = (load("res://tests/review_perf_map.gd") as GDScript).new()
	var n_obj := int(OS.get_environment("RV_OBJECTS")) if OS.has_environment("RV_OBJECTS") else 4000
	var doc: Dictionary = gen.call("build_doc", [""], "", [], n_obj, OS.get_environment("RV_DARK") == "1")
	gen.free()
	if OS.get_environment("RV_NOWALLS") == "1":
		doc["walls"] = []
	var item := Library.create_item("map", "Prof map", {"doc": doc})
	var camp := Campaigns.create_campaign("Perf")
	var sess := Campaigns.create_session(str(camp["id"]), "S1")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Stress scene")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	App.set_continuous("review_prof", true)
	App.navigate("map_editor", {"map_id": str(item["id"])})
	await _wait(2.0)
	var ed: Node = get_tree().root.get_node("Main").get("_views")["map_editor"]
	var view: MapView = ed.get("view")
	var d: Dictionary = view.get_map()
	var walls: Array = d["walls"]
	print("PROF objects=%d walls=%d wall_points=%d tokens=%d" % [(d["objects"] as Array).size(), walls.size(), walls.size() * 10, (d["tokens"] as Array).size()])
	if not walls.is_empty():
		var w0: Dictionary = walls[10]
		ms("EDITOR wall vertex: update_item only", func() -> void:
			w0["points"][1] = [w0["points"][1][0] + 3.0, w0["points"][1][1]]
			view.update_item("wall", str(w0["id"])))
		ms("  flush_updates (total)", func() -> void: view.flush_updates())
		for ch: String in ["sight", "light", "sound", "move"]:
			ms("  part: MapGeo.wall_segments(%s)" % ch, func() -> void: MapGeo.wall_segments(view.call("_arr", "walls"), ch, 100.0))
		ms("  part: _rebuild_derived", func() -> void: view.call("_rebuild_derived"))
		ms("  part: vision.set_walls + _update_vision", func() -> void:
			view.vision.set_walls(view.get("_segs")["sight"], view.get("_segs")["light"])
			view.call("_update_vision"))
		ms("  part: _update_token_visibility", func() -> void: view.call("_update_token_visibility"))
		ms("  part: _update_roofs", func() -> void: view.call("_update_roofs"))
		ms("  part: _apply_sounds", func() -> void: view.call("_apply_sounds"))
		ms("  part: _collect_emitters", func() -> void: view.call("_collect_emitters"))
		ms("  part: _update_culling", func() -> void: view.call("_update_culling"))
		ms("  part: _redraw_gizmos (queue)", func() -> void: view.call("_redraw_gizmos"))
		await frame_gap("  frame after gizmo redraw (walls_draw etc.)")
		ms("  1 visibility_polygon (PC0, sight segs)", func() -> void:
			MapGeo.visibility_polygon(Store.v2(d["tokens"][0]["pos"]), view.get("_segs")["sight"], 0.0, view.get_map_rect()))
		print("PROF   vision.last_recomputed=", view.vision.last_recomputed, " sight segs=", (view.get("_segs")["sight"] as Array).size())
	var tk: Dictionary = d["tokens"][0]
	ms("EDITOR token: update_item + flush", func() -> void:
		tk["pos"] = [tk["pos"][0] + 20.0, tk["pos"][1]]
		view.update_item("token", str(tk["id"]))
		view.flush_updates())
	await frame_gap("  frame after token move")

	App.navigate("play", {})
	await _wait(0.5)
	Play.start_scene(sc)
	await _wait(2.5)
	var pv := Play.get_view()
	var pc: Dictionary = pv.get_map()["tokens"][0]
	var pid := str(pc["id"])
	var pos := [Store.v2(pc["pos"])]
	for round_i in 2:
		if round_i == 1:
			Play.open_player_preview()
			await _wait(1.5)
			print("PROF --- with player window")
		ms("PLAY move_token (incl. token_moved handlers)", func() -> void:
			pos[0] += Vector2(40, 0)
			pv.move_token(pid, pos[0]))
		ms("  flush_updates (total)", func() -> void: pv.flush_updates())
		await frame_gap("  worst frame after move (fog stamp, redraw)", 4)
		pos[0] += Vector2(40, 0)
		pv.move_token(pid, pos[0])
		ms("  part: _update_vision", func() -> void:
			pv.vision.clear()
			pv.call("_update_vision"))
		print("PROF   recomputed=", pv.vision.last_recomputed, " polys=", pv.get_visible_polygons().size())
		ms("  part: _update_token_visibility", func() -> void: pv.call("_update_token_visibility"))
		ms("  part: _apply_sounds", func() -> void: pv.call("_apply_sounds"))
		ms("  part: _update_culling", func() -> void: pv.call("_update_culling"))
		ms("  part: fog.set_visible_polygons", func() -> void: pv.fog.set_visible_polygons(pv.get_visible_polygons()))
		await frame_gap("  worst frame after fog.set_visible_polygons", 4)
		ms("  Play.export_state()", func() -> void: Play.export_state())
		ms("  Play.save_now()", func() -> void: Play.save_now())
		await frame_gap("  idle frames", 6)
	Play.stop()
	App.set_continuous("review_prof", false)
