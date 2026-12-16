extends "res://tests/atlas_land_shot.gd"
## Package 3 (windowed driver): frame costs and stalls measured in a real window. Writes PASS / FAIL lines and the
## measured values to C1_OUT/perf.txt. PERF_ONLY=market,door,open,mem limits the sections.
##   DMC_WORKSPACE=<tmp> C1_OUT=<dir> tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/perf_shot.gd

var _lines := PackedStringArray()
var only := OS.get_environment("PERF_ONLY")


func line(ok: bool, text: String) -> void:
	_lines.append(("PASS " if ok else "FAIL ") + text)
	print(("PASS " if ok else "FAIL ") + text)


func want(section: String) -> bool:
	return only.is_empty() or only.contains(section)


## Mean frame time (ms) over `n` frames, drawing continuously with vsync off.
func frame_cost(n: int = 120) -> float:
	await get_tree().process_frame
	var t0 := Time.get_ticks_usec()
	for i in n:
		await RenderingServer.frame_post_draw
	return (Time.get_ticks_usec() - t0) / 1000.0 / n


## Longest gap between two frames (ms) while `seconds` pass.
func longest_frame(seconds: float) -> float:
	var worst := 0.0
	var last := Time.get_ticks_usec()
	var until := last + int(seconds * 1_000_000.0)
	while Time.get_ticks_usec() < until:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	return worst


func run() -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1440), UI.s(900))
	await get_tree().create_timer(0.8).timeout
	await Library.wait_idle()
	if want("open"):
		await _open_views()
	if want("market"):
		await _market()
	if want("door"):
		await _door()
	if want("mem"):
		await _mem()
	_write()


func _write() -> void:
	var f := FileAccess.open(out.path_join("perf.txt"), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_lines) + "\n")
		f.close()


## A picture of the window (keeps drawing meanwhile: an idle app draws no frame to wait for).
func shot(name: String) -> void:
	_write()
	App.set_continuous("perf_shot_snap", true)
	await snap(name)
	App.set_continuous("perf_shot_snap", false)


## A local catalogue of 60 packages with pictures, so the grid shows 48 cards with thumbnails.
func _market_source() -> Dictionary:
	var dir := App.cache_dir("perf_market")
	var pkgs: Array = []
	for i in 60:
		var img := Image.create(320, 200, false, Image.FORMAT_RGB8)
		img.fill(Color.from_hsv(float(i) / 60.0, 0.5, 0.7))
		var pic := dir.path_join("p%d.png" % i)
		img.save_png(pic)
		pkgs.append({"id": "p%d" % i, "title": "Paket %d" % i, "type": "map", "url": "https://example.org/p%d.zip" % i, "thumbnail_url": pic, "license": "CC-BY-4.0", "author": "Perf"})
	var idx := dir.path_join("index.json")
	var fa := FileAccess.open(idx, FileAccess.WRITE)
	fa.store_string(JSON.stringify({"packages": pkgs}))
	fa.close()
	return MarketSources.normalize({"id": "perf", "name": "Perf", "type": "dmc_index", "url": idx})


func _market() -> void:
	MarketSources.save_all([_market_source()])
	# first open: no frame may stall long
	App.navigate("market")
	var first := await longest_frame(2.0)
	line(first <= 150.0, "market first open: longest frame %.0f ms (goal 100 ms)" % first)
	await get_tree().create_timer(2.0).timeout
	var cards := get_tree().root.find_children("*", "MarketCard", true, false)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	OS.low_processor_usage_mode = false
	App.set_continuous("perf_shot", true)
	var now := await frame_cost()
	# the same grid with the former per-card clipping, for the before / after table
	for c: Node in cards:
		(c as CanvasItem).clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	var before := await frame_cost()
	for c: Node in cards:
		(c as CanvasItem).clip_children = CanvasItem.CLIP_CHILDREN_DISABLED
	App.set_continuous("perf_shot", false)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	line(now <= 7.5, "market frame cost %.1f ms with %d cards (goal 5 ms; with per-card clipping %.1f ms)" % [now, cards.size(), before])
	await shot("market")



## A wall-heavy map (≈ 2 800 sight segments) in Play with the player display open; one door that all six figures see is
## switched 10 times. The longest frame around each switch counts (GM map and player display).
func _door() -> void:
	var T: GDScript = load("res://tests/door_vision_test.gd")
	var doc: Dictionary = T.call("build_doc", "square", true)
	var item := Library.create_item("map", "Türen", {"doc": doc})
	var c := Campaigns.create_campaign("Leistung")
	var se := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Türen")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	App.navigate("play")
	await get_tree().create_timer(1.5).timeout
	if OS.get_environment("PERF_NOTV").is_empty():
		Play.set_window_mode("preview")
		Play.open_player_window()
	await get_tree().create_timer(1.5).timeout
	var id: String = T.call("door_id", doc, 2, 1)
	# the same map without touching a door: what a frame costs anyway (two windows, 6 000 × 3 900 px map)
	var base := 0.0
	for i in 5:
		await get_tree().create_timer(0.3).timeout
		Play.get_view().queue_redraw()
		App.set_continuous("perf_base", true)
		var last := Time.get_ticks_usec()
		for f in 8:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			base = maxf(base, (now - last) / 1000.0)
			last = now
		App.set_continuous("perf_base", false)
	_lines.append("INFO door map without a door switch: longest frame %.0f ms (drawing continuously)" % base)
	var worst := 0.0
	var per: Array = []
	for i in 10:
		await get_tree().create_timer(0.3).timeout
		var last := Time.get_ticks_usec()
		var t0 := last
		Play.toggle_door(id)
		var t1 := Time.get_ticks_usec()
		Play.get_view().flush_updates()
		var call_ms := (Time.get_ticks_usec() - t0) / 1000.0
		var flush_ms := (Time.get_ticks_usec() - t1) / 1000.0
		var merge_ms := 0.0
		var w := 0.0
		for f in 8:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			w = maxf(w, (now - last) / 1000.0)
			last = now
			if Play.get_view().vision.busy() == false and merge_ms == 0.0:
				var m0 := Time.get_ticks_usec()
				Play.get_view().flush_updates()
				merge_ms = (Time.get_ticks_usec() - m0) / 1000.0
		per.append("%s %.0f(flush %.1f, merge %.1f)/%.0f" % ["open" if i % 2 == 0 else "close", call_ms, flush_ms, merge_ms, w])
		worst = maxf(worst, w)
	print("DOOR per toggle (call/longest frame ms): ", ", ".join(PackedStringArray(per)))
	_lines.append("INFO door per toggle (call ms / longest frame ms): " + ", ".join(PackedStringArray(per)))
	# a frame of this map costs ~17 ms anyway (large map, vsync): what counts is what a door switch adds to it
	var added := worst - base
	line(added <= 16.0, "door on a wall-heavy map with the player display open: adds %.0f ms to the longest frame (%.0f vs %.0f ms without a switch; goal 16 ms)" % [added, worst, base])
	await shot("door")
	Play.close_player_window()
	Play.stop()



## First opening of the heavy views after the app ran a few seconds (their code was warmed up in the background).
func _open_views() -> void:
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	await get_tree().create_timer(5.0).timeout
	var parts := PackedStringArray()
	var worst := 0.0
	for id: String in ["play", "map_editor", "campaigns"]:
		var t0 := Time.get_ticks_usec()
		if id == "play":
			Play.start_scene((d["scenes"] as Array)[0])
		App.navigate(id)
		await RenderingServer.frame_post_draw
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		parts.append("%s %.0f ms" % [id, ms])
		worst = maxf(worst, ms)
		await get_tree().create_timer(1.0).timeout
	line(worst <= 225.0, "first opening after warming up: %s (goal 150 ms; before: play 703, map editor 557, campaigns 480 ms)" % ", ".join(parts))
	Play.stop()
	App.navigate("dashboard")
	await get_tree().create_timer(0.5).timeout



## Video memory after 10 large maps in the map editor, back on the overview: start + one map + 100 MB at most.
func _mem() -> void:
	var maps: Array[String] = []
	for i in 10:
		var img := Image.create(4096, 3072, false, Image.FORMAT_RGB8)
		img.fill(Color.from_hsv(i / 10.0, 0.5, 0.6))
		var p := App.cache_dir("perf_mem").path_join("karte%d.png" % i)
		img.save_png(p)
		var id := str(Library.import_file(p).get("id", ""))
		var doc := Model.map("Karte %d" % i, 4096, 3072)
		var mi := Model.map_image(id)
		mi["background"] = true
		doc["images"] = [mi]
		maps.append(str(Library.create_item("map", "Karte %d" % i, {"doc": doc})["id"]))
	await Library.wait_idle()
	App.navigate("dashboard")
	await get_tree().create_timer(1.0).timeout
	var start := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	var one := 0.0
	for i in 10:
		App.navigate("map_editor", {"map_id": maps[i]})
		await get_tree().create_timer(1.5).timeout
		if i == 0:
			one = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) - start
	App.navigate("dashboard")
	await get_tree().create_timer(1.5).timeout
	var after := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	var mb := 1048576.0
	line(after - start <= one + 100.0 * mb, "video memory after 10 large maps, back on the overview: +%.0f MB (one map +%.0f MB; before this package: +64 MB per map, 884 MB after 10)" % [(after - start) / mb, one / mb])
