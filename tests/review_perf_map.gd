extends Node
## Reviewer driver (performance lens): map stress — 4,000 objects, 3,000 wall points, 60 lights,
## 40 tokens, 20 sounds. Editor latencies, MapView rebuild, vision recompute, fog, pan/zoom frame time.
## env RV_OBJECTS / RV_DARK override the defaults.

var _gaps: PackedFloat32Array = []
var _last := 0
var _tick: Callable = Callable()


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_gaps.append((now - _last) / 1000.0)
	_last = now
	if _tick.is_valid():
		_tick.call()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func frames(label: String, sec: float, tick: Callable = Callable()) -> void:
	await get_tree().process_frame
	_gaps.clear(); _last = 0
	_tick = tick
	await _wait(sec)
	_tick = Callable()
	var g := Array(_gaps)
	g.sort()
	var n := g.size()
	if n == 0:
		print("MAP   %-46s no frames" % label)
		return
	var sum := 0.0
	for v: float in g:
		sum += v
	print("MAP   %-46s frames=%4d avg=%6.2f ms median=%6.2f p95=%6.2f max=%6.1f  (%.0f fps)" % [label, n, sum / n, g[n / 2], g[int(n * 0.95)], g[n - 1], 1000.0 * n / sum])


func ms(label: String, c: Callable) -> float:
	var t0 := Time.get_ticks_usec()
	c.call()
	var t := (Time.get_ticks_usec() - t0) / 1000.0
	print("MAP %-48s %8.2f ms" % [label, t])
	return t


func mem() -> String:
	return "static=%.0fMB nodes=%d objs=%d orphans=%d" % [OS.get_static_memory_usage() / 1048576.0,
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))]


func _png(path: String, w: int, h: int, seed_v: int) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var base := Color.from_hsv(rng.randf(), 0.5, 0.7)
	img.fill(base)
	for i in 40:
		img.fill_rect(Rect2i(rng.randi_range(0, w - 8), rng.randi_range(0, h - 8), rng.randi_range(4, w / 3), rng.randi_range(4, h / 3)), Color.from_hsv(rng.randf(), 0.5, 0.6))
	img.save_png(path)


func light_stats(view: MapView) -> String:
	var on := 0
	var shadow := 0
	var total := 0
	var stack: Array = [view.get_map_viewport()]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is PointLight2D:
			total += 1
			if (n as PointLight2D).enabled and (n as PointLight2D).is_visible_in_tree():
				on += 1
				if (n as PointLight2D).shadow_enabled:
					shadow += 1
		for c in n.get_children(true):
			stack.append(c)
	return "PointLight2D total=%d enabled=%d shadowed=%d" % [total, on, shadow]


func build_doc(assets: Array, bg: String, snd: Array, n_obj: int, dark: bool) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var W := 8000
	var H := 6000
	var doc := Model.map("Stress map", W, H)
	if dark:
		doc["environment"]["darkness"] = 0.8
		doc["environment"]["global_light"] = false
	var im := Model.map_image(bg)
	im["scale"] = float(W) / 4096.0
	doc["images"].append(im)
	for i in n_obj:
		var o := Model.map_object(assets[i % assets.size()])
		o["pos"] = [rng.randf_range(0, W), rng.randf_range(0, H)]
		o["rotation"] = rng.randf_range(0, 360)
		o["z"] = i % 5
		doc["objects"].append(o)
	for i in 300:                       # 300 walls x 10 points = 3,000 wall points
		var w := Model.wall("solid")
		var p := Vector2(rng.randf_range(200, W - 200), rng.randf_range(200, H - 200))
		var dir := Vector2.RIGHT.rotated(rng.randf_range(0, TAU))
		var pts: Array = []
		for k in 10:
			pts.append([p.x, p.y])
			dir = dir.rotated(rng.randf_range(-0.9, 0.9))
			p = (p + dir * rng.randf_range(60, 160)).clamp(Vector2.ZERO, Vector2(W, H))
		w["points"] = pts
		doc["walls"].append(w)
	for i in 60:
		var l := Model.light()
		l["pos"] = [rng.randf_range(0, W), rng.randf_range(0, H)]
		if i % 2 == 0:
			l["anim"] = {"type": "torch", "speed": 1.0, "intensity": 0.5}
		doc["lights"].append(l)
	for i in 40:
		var t := Model.token("T%d" % i)
		t["kind"] = "pc" if i < 6 else "monster"
		t["pos"] = [rng.randf_range(500, W - 500), rng.randf_range(500, H - 500)] if i >= 6 else [3000 + i * 150, 3000]
		if i < 6:
			t["vision"] = {"enabled": true, "range": 0.0, "darkvision": 12.0}
		doc["tokens"].append(t)
	for i in 20:
		var s := Model.sound(snd[i % snd.size()] if not snd.is_empty() else "")
		s["pos"] = [rng.randf_range(0, W), rng.randf_range(0, H)]
		doc["sounds"].append(s)
	return doc


func run() -> void:
	await Library.wait_idle()
	var n_obj := int(OS.get_environment("RV_OBJECTS")) if OS.has_environment("RV_OBJECTS") else 4000
	var dark := OS.get_environment("RV_DARK") == "1"
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
	DirAccess.make_dir_recursive_absolute(tmp)
	var assets: Array = []
	for i in 16:
		_png(tmp.path_join("obj%d.png" % i), 128, 128, i + 1)
		var r := Library.import_file(tmp.path_join("obj%d.png" % i), {"category": "object"})
		assets.append(str(r.get("id", "")))
	_png(tmp.path_join("bg.png"), 4096, 4096, 99)
	var rb := Library.import_file(tmp.path_join("bg.png"), {"category": "map"})
	var bg := str(rb.get("id", ""))
	var snd: Array = Array(Library.query_ids({"kinds": ["sound"]}))
	print("MAP assets=", assets.size(), " first=", assets[0], " bg=", bg, " sounds=", snd.size(), " objects=", n_obj, " dark=", dark)
	var doc := build_doc(assets, bg, snd, n_obj, dark)
	var t_c := Time.get_ticks_usec()
	var item := Library.create_item("map", "Stress map", {"doc": doc})
	print("MAP Library.create_item(map doc) incl. JSON write  %.2f ms" % ((Time.get_ticks_usec() - t_c) / 1000.0))
	var map_id := str(item["id"])
	print("MAP doc json bytes=", FileAccess.get_file_as_bytes(Library.doc_path(map_id)).size())
	ms("Library.load_doc(map)", func() -> void: Library.load_doc(map_id))
	ms("Library.save_doc(map)  (what autosave does)", func() -> void: Library.save_doc(map_id, doc))
	print("MAP before editor ", mem())
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	App.set_continuous("review_map", true)

	# ---------------- editor
	ms("EDITOR navigate(map_editor, map_id)", func() -> void: App.navigate("map_editor", {"map_id": map_id}))
	await frames("editor: first 3 s after open (loading)", 3.0)
	print("MAP editor open ", mem())
	var ed: Node = get_tree().root.get_node("Main").get("_views")["map_editor"]
	var view: MapView = ed.get("view")
	print("MAP ", light_stats(view), " zoom=", view.get_zoom())
	await frames("editor: idle, fit view (everything on screen)", 3.0)
	var c := view.get_center()
	view.set_view(c, 1.0)
	await _wait(0.5)
	print("MAP zoom 1.0: ", light_stats(view))
	await frames("editor: idle, zoom 1.0", 3.0)
	var ph := [0.0]
	await frames("editor: pan 12 px/frame at zoom 1.0", 3.0, func() -> void: view.pan_by(Vector2(12, 7)))
	await frames("editor: zoom in/out continuously", 3.0, func() -> void:
		ph[0] += 0.05
		view.set_zoom(0.6 + 0.45 * sin(ph[0])))
	view.fit(false)
	await _wait(0.5)
	ms("view.rebuild()", func() -> void: view.rebuild())
	ms("view.flush_updates() after rebuild", func() -> void: view.flush_updates())
	await frames("editor: 2 s after rebuild", 2.0)
	var o0: Dictionary = doc["objects"][10]
	ms("move 1 object: update_item + flush", func() -> void:
		o0["pos"] = [o0["pos"][0] + 10.0, o0["pos"][1]]
		view.update_item("object", str(o0["id"]))
		view.flush_updates())
	var w0: Dictionary = doc["walls"][10]
	ms("move 1 wall vertex: update_item + flush", func() -> void:
		w0["points"][1] = [w0["points"][1][0] + 10.0, w0["points"][1][1]]
		view.update_item("wall", str(w0["id"]))
		view.flush_updates())
	var l0: Dictionary = doc["lights"][3]
	ms("move 1 light: update_item + flush", func() -> void:
		l0["pos"] = [l0["pos"][0] + 10.0, l0["pos"][1]]
		view.update_item("light", str(l0["id"]))
		view.flush_updates())
	ms("pick_first at center (all kinds)", func() -> void: view.pick_first(view.get_center()))
	ms("pick_rect whole map", func() -> void: view.pick_rect(view.get_map_rect()))
	ms("ed.select([1 object])", func() -> void: ed.call("select", [{"kind": "object", "id": str(o0["id"])}]))
	await frames("editor: frames after single select", 1.0)
	ms("ed.nudge_selection (1 object)", func() -> void: ed.call("nudge_selection", Vector2.RIGHT, false))
	await frames("editor: frames after nudge 1", 1.0)
	ms("ed.undo()", func() -> void: ed.call("undo"))
	ms("ed.select_all()", func() -> void: ed.call("select_all"))
	await frames("editor: frames with everything selected", 2.0)
	ms("ed.nudge_selection (all selected)", func() -> void: ed.call("nudge_selection", Vector2.RIGHT, false))
	await frames("editor: frames after nudge all", 2.0)
	ms("ed.undo() (all)", func() -> void: ed.call("undo"))
	await frames("editor: frames after undo all", 2.0)
	if ed.call("begin_move", Store.v2(o0["pos"])):
		var mp := [Store.v2(o0["pos"])]
		await frames("editor: drag-move ALL selected, 4 px/frame", 3.0, func() -> void:
			mp[0] += Vector2(4, 2)
			ed.call("update_move", mp[0]))
		ms("ed.end_move(commit)", func() -> void: ed.call("end_move", true))
	ms("ed.clear_selection()", func() -> void: ed.call("clear_selection"))
	ms("ed.save()" if ed.has_method("save") else "ed.save n/a", func() -> void:
		if ed.has_method("save"): ed.call("save"))
	print("MAP editor end ", mem())

	# ---------------- play
	var camp := Campaigns.create_campaign("Perf")
	var sess := Campaigns.create_session(str(camp["id"]), "S1")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Stress scene")
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	ms("PLAY navigate(play)", func() -> void: App.navigate("play", {}))
	await _wait(1.0)
	ms("Play.start_scene", func() -> void: Play.start_scene(sc))
	await frames("play: first 3 s after start", 3.0)
	var pv := Play.get_view()
	print("MAP play ", mem(), " ", light_stats(pv), " continuous=", App._continuous.keys())
	await frames("play: idle fit view (GM only)", 3.0)
	ms("Play.open_player_preview()", func() -> void: Play.open_player_preview())
	await _wait(1.5)
	print("MAP play+TV ", light_stats(pv), " continuous=", App._continuous.keys())
	await frames("play: idle, GM + player window", 3.0)
	var pc: Dictionary = pv.get_map()["tokens"][0]
	var pid := str(pc["id"])
	var pos := [Store.v2(pc["pos"])]
	ms("move_token(pc) + flush (vision+fog+sound)", func() -> void:
		pos[0] += Vector2(50, 0)
		pv.move_token(pid, pos[0])
		pv.flush_updates())
	var tot := 0.0
	for i in 20:
		var t0 := Time.get_ticks_usec()
		pos[0] += Vector2(37, 11 if i % 2 == 0 else -11)
		pv.move_token(pid, pos[0])
		pv.flush_updates()
		tot += (Time.get_ticks_usec() - t0) / 1000.0
		await get_tree().process_frame
	print("MAP move_token(pc)+flush avg over 20 moves        %8.2f ms" % (tot / 20.0))
	await frames("play: token moving every frame (GM+TV)", 3.0, func() -> void:
		pos[0] += Vector2(6, 0)
		pv.move_token(pid, pos[0]))
	if pv.begin_token_drag(pid):
		await frames("play: token DRAG every frame (GM+TV)", 3.0, func() -> void:
			pos[0] += Vector2(-6, 0)
			pv.drag_token(pid, pos[0]))
		pv.end_token_drag(pid, true)
	var bp := [Vector2(1000, 1000)]
	await frames("play: fog brush stroke every frame", 3.0, func() -> void:
		var a: Vector2 = bp[0]
		bp[0] += Vector2(9, 5)
		pv.fog_brush(a, bp[0], 150.0, true))
	await frames("play: GM pan 12 px/frame (GM+TV)", 3.0, func() -> void: pv.pan_by(Vector2(12, 7)))
	ms("Play.save_now()", func() -> void: Play.save_now())
	await _wait(0.5)
	ms("pv.fog_save(tmp png)", func() -> void: pv.fog_save(tmp.path_join("fog.png")))
	ms("Play.stop()", func() -> void: Play.stop())
	await _wait(1.0)
	print("MAP after stop ", mem(), " continuous=", App._continuous.keys())
	App.set_continuous("review_map", false)
	App.navigate("dashboard", {})
	await _wait(1.0)
	print("MAP end ", mem(), " continuous=", App._continuous.keys())
