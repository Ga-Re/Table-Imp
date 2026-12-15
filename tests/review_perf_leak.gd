extends Node
## Reviewer driver (performance lens), windowed:
##  A) idle after leaving animated views (torch play scene + TV preview, asset editor preview,
##     video map, market, notes editor, library detail) - leaked continuous keys / timers / _process
##  B) node/object/memory growth over 20 open/close cycles of maps, scenes, asset docs, pickers.

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _scan(n: Node, procs: Array, timers: Array, cams: Array) -> void:
	if n != self and n.get_script() != null and n.is_processing() and n.has_method("_process"):
		procs.append("%s[%s vis=%s]" % [n.name, str((n.get_script() as Script).resource_path).get_file(), str((n as CanvasItem).is_visible_in_tree()) if n is CanvasItem else "-"])
	if n is Timer and not (n as Timer).is_stopped():
		timers.append("%s/%s wait=%.2f oneshot=%s" % [n.get_parent().name, n.name, (n as Timer).wait_time, (n as Timer).one_shot])
	if n is Camera2D:
		cams.append(n)
	for c in n.get_children(true):
		_scan(c, procs, timers, cams)


## frames drawn in `sec`; first raw, then with the P1 workaround (camera internal processing off)
func idle(label: String, sec: float = 2.0) -> void:
	var procs: Array = []
	var timers: Array = []
	var cams: Array = []
	var f0 := Engine.get_frames_drawn()
	await _wait(sec)
	var raw := Engine.get_frames_drawn() - f0
	_scan(get_tree().root, procs, timers, cams)
	var restore: Array = []
	for c: Camera2D in cams:
		if c.is_processing_internal():
			restore.append(c)
			c.set_process_internal(false)
	f0 = Engine.get_frames_drawn()
	await _wait(sec)
	var fixed := Engine.get_frames_drawn() - f0
	for c: Camera2D in restore:
		if is_instance_valid(c):
			c.set_process_internal(true)
	print("IDLE2 %-34s drawn=%3d drawn_without_P1=%3d lowproc=%s keys=%s procs=%s timers=%s threads_audio=%d" % [label, raw, fixed, OS.low_processor_usage_mode, str(App._continuous.keys()), str(procs), str(timers), AudioServer.get_bus_count()])


func mem() -> Dictionary:
	return {"static_mb": snappedf(OS.get_static_memory_usage() / 1048576.0, 0.1), "nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"objs": int(Performance.get_monitor(Performance.OBJECT_COUNT)), "res": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"vram_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"texmem_mb": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1),
		"tex_cache_mb": snappedf(Library.texture_cache_bytes() / 1048576.0, 0.1)}


func delta(label: String, a: Dictionary, b: Dictionary) -> void:
	var parts := PackedStringArray()
	for k: String in a:
		parts.append("%s %s->%s" % [k, str(a[k]), str(b[k])])
	print("LEAK %-30s %s" % [label, "  ".join(parts)])


func _png(path: String, w: int, h: int, seed_v: int) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	img.fill(Color.from_hsv(rng.randf(), 0.5, 0.7))
	for i in 60:
		img.fill_rect(Rect2i(rng.randi_range(0, w - 8), rng.randi_range(0, h - 8), rng.randi_range(4, w / 3), rng.randi_range(4, h / 3)), Color.from_hsv(rng.randf(), 0.5, 0.6))
	img.save_png(path)


func make_map(name: String, bg: String, objs: Array, comp: String, n_lights: int) -> String:
	var doc := Model.map(name, 4000, 3000)
	doc["environment"]["darkness"] = 0.7
	doc["environment"]["global_light"] = false
	if not bg.is_empty():
		var im := Model.map_image(bg)
		doc["images"].append(im)
	var rng := RandomNumberGenerator.new()
	rng.seed = name.hash()
	for i in 200:
		var o := Model.map_object(objs[i % objs.size()])
		o["pos"] = [rng.randf_range(0, 4000), rng.randf_range(0, 3000)]
		doc["objects"].append(o)
	if not comp.is_empty():
		for i in 3:
			var o2 := Model.map_object(comp)
			o2["pos"] = [1500 + i * 300, 1500]
			doc["objects"].append(o2)
	for i in n_lights:
		var l := Model.light()
		l["pos"] = [rng.randf_range(200, 3800), rng.randf_range(200, 2800)]
		l["anim"] = {"type": "torch", "speed": 1.0, "intensity": 0.5}
		doc["lights"].append(l)
	for i in 20:
		var w := Model.wall("solid")
		w["points"] = [[rng.randf_range(0, 4000), rng.randf_range(0, 3000)], [rng.randf_range(0, 4000), rng.randf_range(0, 3000)]]
		doc["walls"].append(w)
	for i in 4:
		var t := Model.token("PC%d" % i)
		t["kind"] = "pc"
		t["pos"] = [1800 + i * 120, 1700]
		doc["tokens"].append(t)
	return str(Library.create_item("map", name, {"doc": doc})["id"])


func run() -> void:
	await Library.wait_idle()
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
	DirAccess.make_dir_recursive_absolute(tmp)
	var objs: Array = []
	for i in 8:
		_png(tmp.path_join("o%d.png" % i), 256, 256, i + 1)
		objs.append(str(Library.import_file(tmp.path_join("o%d.png" % i), {"category": "object"}).get("id", "")))
	var bgs: Array = []
	for i in 2:
		_png(tmp.path_join("bg%d.png" % i), 4096, 3072, 50 + i)
		bgs.append(str(Library.import_file(tmp.path_join("bg%d.png" % i), {"category": "map"}).get("id", "")))
	await Library.wait_idle()
	print("LEAK kinds=", Library.kind_counts())
	var comps: Array = Array(Library.query_ids({"kind": "composite"}))
	# own torch composite: sprite + torch light + fire particles + sound
	var cdoc := Model.composite("Review torch")
	var cs := Model.component("sprite"); cs["sprite"]["asset_id"] = objs[0]; cs["sprite"]["anim"] = {"type": "flicker", "speed": 1.0, "amount": 0.2}
	var snd: Array = Array(Library.query_ids({"kind": "sound"}))
	var csnd := Model.component("sound")
	if not snd.is_empty():
		csnd["sound"]["asset_id"] = snd[0]
	cdoc["components"] = [cs, Model.component("light"), Model.component("particles"), csnd]
	var torch := str(Library.create_item("composite", "Review torch", {"doc": cdoc})["id"])
	var cdoc2: Dictionary = cdoc.duplicate(true)
	var torch2 := str(Library.create_item("composite", "Review torch 2", {"doc": cdoc2})["id"])
	print("LEAK starter composites=", comps.size(), " sounds=", snd.size(), " torch=", torch)
	var map_a := make_map("Leak A", bgs[0], objs, torch, 12)
	var map_b := make_map("Leak B", bgs[1], objs, torch, 12)
	# video map
	var map_v := ""
	if not VideoTools.ffmpeg_path().is_empty():
		var src := tmp.path_join("lava.mp4")
		(load("res://tests/video_test.gd") as GDScript).call("make_video", src, "1920x1080", 4.0, true, 30)
		Library.import_paths(PackedStringArray([src]), {"silent": true})
		await Library.wait_idle()
		var vids := Library.query_ids({"kind": "video"})
		print("LEAK video items=", vids.size())
		if not vids.is_empty():
			map_v = make_map("Leak Video", vids[0], objs, "", 20)
	var camp := Campaigns.create_campaign("Perf")
	var sess := Campaigns.create_session(str(camp["id"]), "S1")
	var scenes: Array = []
	for m: String in [map_a, map_b, map_v]:
		var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Scene " + m)
		sc["map_id"] = m
		Campaigns.save_scene(sc)
		scenes.append(sc)
	Library.flush()
	await _wait(1.0)

	# ---------------------------------------------------------------- A) idle
	await idle("dashboard (fresh)")
	App.navigate("play", {})
	await _wait(0.5)
	Play.start_scene(scenes[0])
	await _wait(1.5)
	Play.open_player_preview()
	await _wait(1.5)
	await idle("play torch scene + TV preview")
	App.navigate("dashboard", {})
	await _wait(1.0)
	await idle("dashboard, scene still running+TV")
	App.navigate("play", {})
	await _wait(0.5)
	Play.stop()
	await _wait(1.0)
	await idle("play after Play.stop()")
	App.navigate("dashboard", {})
	await _wait(1.0)
	await idle("dashboard after play")
	App.navigate("asset_editor", {"asset_id": torch})
	await _wait(2.0)
	await idle("asset_editor torch preview")
	App.navigate("library", {})
	await _wait(1.0)
	await idle("library after asset_editor")
	App.navigate("map_editor", {"map_id": map_a})
	await _wait(2.0)
	await idle("map_editor torch map")
	App.navigate("notes", {})
	await _wait(1.0)
	await idle("notes after map_editor")
	if not map_v.is_empty():
		App.navigate("map_editor", {"map_id": map_v})
		await _wait(2.5)
		await idle("map_editor VIDEO map + 20 torches")
		App.navigate("compendium", {})
		await _wait(1.0)
		await idle("compendium after video map editor")
		App.navigate("play", {})
		await _wait(0.3)
		Play.start_scene(scenes[2])
		await _wait(2.0)
		Play.open_player_preview()
		await _wait(1.5)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		var f0 := Engine.get_frames_drawn()
		var t0 := Time.get_ticks_msec()
		await _wait(4.0)
		print("IDLE2 play VIDEO map + 20 torch lights + TV, vsync off: %.0f fps  static=%.0f MB" % [(Engine.get_frames_drawn() - f0) * 1000.0 / (Time.get_ticks_msec() - t0), OS.get_static_memory_usage() / 1048576.0])
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
		Play.stop()
		await _wait(1.0)
		App.navigate("settings", {})
		await _wait(1.0)
		await idle("settings after video play")
	App.navigate("market", {})
	await _wait(3.0)
	await idle("market")
	App.navigate("people", {})
	await _wait(1.0)
	await idle("people after market")
	var note := Notes.create_note("", "Idle note", {"body": "# Hello\n\nSome **text**."})
	App.navigate("notes", {"note_id": str(note.get("id", ""))})
	await _wait(1.5)
	var foc := get_viewport().gui_get_focus_owner()
	var re := _find_class(get_tree().root, "rich_editor.gd")
	if re != null:
		(re as Control).grab_focus()
	await _wait(0.5)
	await idle("notes, rich editor focused (%s)" % (re != null), 3.0)
	App.navigate("dashboard", {})
	await _wait(1.0)
	await idle("dashboard after notes", 3.0)

	# ---------------------------------------------------------------- B) cycles
	App.navigate("map_editor", {"map_id": map_a})
	await _wait(1.5)
	App.navigate("map_editor", {"map_id": map_b})
	await _wait(1.5)
	var m0 := mem()
	for i in 20:
		App.navigate("map_editor", {"map_id": map_a if i % 2 == 0 else map_b})
		await _wait(0.35)
	await _wait(1.5)
	delta("20x map editor A<->B", m0, mem())
	App.navigate("play", {})
	await _wait(0.5)
	Play.start_scene(scenes[0]); await _wait(1.0); Play.open_player_preview(); await _wait(1.0); Play.stop(); await _wait(1.0)
	m0 = mem()
	for i in 20:
		Play.start_scene(scenes[i % 2])
		await _wait(0.3)
		Play.open_player_preview()
		await _wait(0.3)
		Play.stop()
		await _wait(0.15)
	await _wait(1.5)
	delta("20x play start/TV/stop", m0, mem())
	App.navigate("asset_editor", {"asset_id": torch})
	await _wait(1.0)
	App.navigate("asset_editor", {"asset_id": torch2})
	await _wait(1.0)
	m0 = mem()
	for i in 20:
		App.navigate("asset_editor", {"asset_id": torch if i % 2 == 0 else torch2})
		await _wait(0.3)
	await _wait(1.5)
	delta("20x asset editor docs", m0, mem())
	AssetPicker.pick(self, {"kind": "image"}, func(_it: Dictionary) -> void: pass)
	await _wait(1.0)
	_close_dialogs()
	await _wait(1.0)
	m0 = mem()
	for i in 20:
		AssetPicker.pick(self, {"kind": "image"}, func(_it: Dictionary) -> void: pass)
		await _wait(0.35)
		_close_dialogs()
		await _wait(0.1)
	await _wait(1.5)
	delta("20x AssetPicker dialog", m0, mem())
	var views := ["dashboard", "campaigns", "library", "people", "notes", "compendium", "market", "settings"]
	for v: String in views:
		App.navigate(v, {})
		await _wait(0.4)
	m0 = mem()
	for i in 5:
		for v: String in views:
			App.navigate(v, {})
			await _wait(0.25)
	await _wait(1.0)
	delta("5x tour of 8 main views", m0, mem())
	Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	App.navigate("dashboard", {})
	await _wait(1.0)
	await idle("dashboard at the very end", 3.0)


func _close_dialogs() -> void:
	for c in get_tree().root.get_children():
		if c is ConfirmationDialog:
			(c as ConfirmationDialog).canceled.emit()
			(c as ConfirmationDialog).hide()


func _find_class(n: Node, script_file: String) -> Node:
	if n.get_script() != null and str((n.get_script() as Script).resource_path).get_file() == script_file and n is Control and (n as Control).is_visible_in_tree():
		return n
	for c in n.get_children(true):
		var r := _find_class(c, script_file)
		if r != null:
			return r
	return null
