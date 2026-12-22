extends Node
## Speed packages 3-5, foundation: frame limit for ambient animation, picture queue of Http, sorted note list, texture
## sizes and priorities, memory of fit_image.   tools/godot.sh -s res://tools/test.gd -- res://tests/speed_core_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _until(cond: Callable, sec: float = 15.0) -> bool:
	var end := Time.get_ticks_msec() + int(sec * 1000.0)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return cond.call()


func run() -> void:
	await Library.wait_idle()
	await _redraw()
	await _http()
	_notes()
	_fit()
	await _textures()
	await _priority()


# ---------------------------------------------------------------- frame limit

func _redraw() -> void:
	App._smooth_until = 0
	check(OS.low_processor_usage_mode and Engine.max_fps == 0 and not App.is_processing(), "idle: low-processor mode, no limit, no process")
	App.set_continuous("t_rain", true, true)
	check(not OS.low_processor_usage_mode and Engine.max_fps == App.AMBIENT_FPS, "only ambient: limited")
	App.set_continuous("t_cam", true)
	check(Engine.max_fps == 0, "an interactive key lifts the limit")
	App.set_continuous("t_cam", false)
	check(Engine.max_fps == App.AMBIENT_FPS, "limited again when it ends")
	App.set_continuous("t_rain", true)
	check(Engine.max_fps == 0, "the last call of a key counts (interactive)")
	App.set_continuous("t_rain", true, true)
	check(Engine.max_fps == App.AMBIENT_FPS, "the last call of a key counts (ambient)")
	App.keep_smooth(0.2)
	check(Engine.max_fps == 0, "keep_smooth lifts at once")
	App.keep_smooth(0.0)
	await get_tree().process_frame
	check(Engine.max_fps == 0, "a shorter call does not end a longer one")
	check(await _until(func() -> bool: return Engine.max_fps == App.AMBIENT_FPS, 2.0), "limited again after the time")
	# input in the main window and in a second one that opens while the limit is on
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	for e: InputEvent in [wheel, InputEventMouseMotion.new(), InputEventPanGesture.new(), InputEventMagnifyGesture.new(), InputEventKey.new()]:
		App._smooth_until = 0
		App._limit_rate()
		check(Engine.max_fps == App.AMBIENT_FPS, "limited before %s" % e.get_class())
		get_window().window_input.emit(e)
		check(Engine.max_fps == 0, "%s lifts the limit at once" % e.get_class())
	var w := Window.new()
	add_child(w)
	App._watch_input(w)
	App._watch_input(w)
	App._smooth_until = 0
	App._limit_rate()
	w.window_input.emit(wheel)
	check(Engine.max_fps == 0, "input in another window lifts it too")
	w.queue_free()
	App._watch_input(null)
	App.set_continuous("t_rain", false)
	check(OS.low_processor_usage_mode and Engine.max_fps == 0 and not App.is_processing(), "back to idle")
	App.keep_smooth(0.0)


# ---------------------------------------------------------------- http

func _http() -> void:
	var srv := TCPServer.new()
	if srv.listen(0, "127.0.0.1") != OK:
		check(false, "test server")
		return
	var stop := [false]
	var peers: Array = []
	var serve := func() -> void:
		while not stop[0]:
			while srv.is_connection_available():
				peers.append(srv.take_connection())
			for p: StreamPeerTCP in peers.duplicate():
				p.poll()
				if p.get_available_bytes() > 0:
					var q := p.get_utf8_string(p.get_available_bytes())
					var busy := q.begins_with("GET /busy")
					p.put_data(("HTTP/1.1 %s\r\nContent-Length: 2\r\nConnection: close\r\n%s\r\nok" % ["429 Busy" if busy else "200 OK", "Retry-After: 7\r\n" if busy else ""]).to_utf8_buffer())
					peers.erase(p)
			await get_tree().process_frame
	serve.call()
	var base := "http://127.0.0.1:%d" % srv.get_local_port()
	var host: String = Http._host_of(base)
	var t := Time.get_ticks_msec()
	var done := [0]
	for i in 10:
		(func() -> void:
			var r: Dictionary = await Http.fetch(base + "/p%d" % i, {"picture": true})
			done[0] += 1 if r["ok"] else 0).call()
	check(not Http._host_next_ms.has(host), "pictures do not delay API calls")
	check(await _until(func() -> bool: return done[0] == 10), "10 pictures")
	print("MEASURED 10 pictures of one host: %d ms (with 250 ms spacing at least 2250)" % (Time.get_ticks_msec() - t))
	check(Time.get_ticks_msec() - t < 1800, "pictures use the small interval")
	t = Time.get_ticks_msec()
	await Http.fetch(base + "/a")
	await Http.fetch(base + "/b")
	check(Time.get_ticks_msec() - t >= 240, "API calls keep their 250 ms")
	check(Http.picture_wait_ms(base + "/x") <= Http.PICTURE_INTERVAL_MS, "an API call does not delay pictures")
	var r: Dictionary = await Http.fetch(base + "/busy", {"picture": true})
	check(int(r["code"]) == 429 and Http.picture_wait_ms(base + "/x") > 6000, "429 pauses the pictures of the host (Retry-After)")
	check(int(Http._host_next_ms[host]) <= Time.get_ticks_msec() + 250, "… but not its API calls")
	stop[0] = true
	await get_tree().process_frame
	srv.stop()


# ---------------------------------------------------------------- notes

func _same_as_fresh(where: String) -> void:
	var want: Array = Notes._index.values()
	want.sort_custom(Notes._by_title)
	var got := Notes.list_notes()
	var ok := got.size() == want.size()
	for i in got.size() if ok else 0:
		ok = ok and is_same(got[i], want[i])
	check(ok, "sorted list = index after " + where)


func _notes() -> void:
	var cid := str(Campaigns.create_campaign("Sorted")["id"])
	var ids: Array = []
	for i in 300:
		ids.append(str(Notes.create_note(cid if i % 3 == 0 else "", "Page %d" % ((i * 7919) % 97), {"scene": "s%d" % (i % 5)})["id"]))
		if i % 50 == 0:
			_same_as_fresh("create")
	_same_as_fresh("creating 300 with equal titles")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 200:
		var id := str(ids[rng.randi() % ids.size()])
		var n := Notes.get_note(id)
		match rng.randi() % 5 if not n.is_empty() else 9:
			0:
				n["title"] = "Renamed %d" % (rng.randi() % 50)
				Notes.save_note(n)
			1: Notes.save_note(n)
			2: Notes.delete_note(id)
			3: Notes.move_note(id, "Folder %d" % (rng.randi() % 3))
			4: Notes.move_note_root(id, cid if str(n["campaign"]).is_empty() else "", "")
		_same_as_fresh("step %d" % i)
	var some: Dictionary = Notes.list_notes("")[3]
	var rev := Notes.revision
	Notes.get_note(str(some["id"]))
	check(Notes.revision == rev, "reading an unchanged note keeps the revision")
	Store.write_text(str(some["path"]), FileAccess.get_file_as_string(str(some["path"])).replace(str(some["title"]), "AAA outside"))
	var n2 := Notes.get_note(str(some["id"]))
	check(str(n2["title"]) == "AAA outside" and Notes.revision > rev, "a file changed outside is noticed by get_note")
	check(str(Notes.list_notes("")[0]["title"]) == "AAA outside", "… and sorted in")
	_same_as_fresh("outside change")
	rev = Notes.revision
	Notes.rename_folder(cid, "Folder 1", "Ordner")
	check(Notes.revision > rev or Notes.notes_in_folder(cid, "Folder 1").is_empty(), "renaming a folder counts")
	Notes.delete_folder(cid, "Ordner", true)
	_same_as_fresh("deleting a folder")
	var mine := Notes.list_notes()
	mine.clear()
	check(not Notes.list_notes().is_empty(), "the caller's list is its own")
	var per := 0
	for i in 5:
		per += Notes.notes_for_scene("s%d" % i).size()
	check(per == Notes.list_notes().filter(func(e: Dictionary) -> bool: return str(e["scene"]).begins_with("s")).size(), "notes per scene")
	Notes.rescan()
	_same_as_fresh("rescan")


# ---------------------------------------------------------------- pictures

func _fit() -> void:
	for c: Array in [[5000, 3000, 4096], [9000, 100, 4096], [3000, 5000, 2048], [600, 600, 128], [4096, 4096, 4096]]:
		var img := Image.create(c[0], c[1], false, Image.FORMAT_RGB8)
		var k := LibImport.fit_image(img, c[2])
		check(maxi(img.get_width(), img.get_height()) == c[2] and is_equal_approx(k, maxi(c[0], c[1]) / float(c[2])), "fit %s -> %s" % [c, img.get_size()])


func _picture(name_: String, side: int) -> String:
	var img := Image.create(side, side / 2, false, Image.FORMAT_RGB8)
	img.fill(Color(randf(), 0.5, 0.5))
	var p := App.cache_dir("speed").path_join(name_ + ".png")
	img.save_png(p)
	return str(Library.import_file(p)["id"])


func _load(id: String, side: int = 0, high: bool = false) -> Texture2D:
	var got: Array = []
	Library.request_texture(id, func(t: Texture2D) -> void: got.append(t), side, high)
	await _until(func() -> bool: return not got.is_empty())
	return got[0] if not got.is_empty() else null


func _textures() -> void:
	var id := _picture("a", 3000)
	var bytes := Library.texture_cache_bytes()
	var small := await _load(id, 1000)
	check(small != null and small.get_width() == 1024, "max_side 1000 -> 1024 px")
	check(small.get_image().get_format() == Image.FORMAT_RGBA8, "RGBA8 before the upload")
	check(not Library.is_texture_cached(id) and Library.is_texture_cached(id, 1000) and not Library.is_texture_cached(id, 2048), "cached in this size only")
	check(is_equal_approx(Library.texture_scale(id), 1.0) and absf(Library.texture_scale(id, small) - 3000.0 / 1024.0) < 0.01, "texture_scale of the full picture and of the small one")
	check(await _load(id, 1024) == small, "the same size is shared")
	var full := await _load(id)
	check(full != null and full.get_width() == 3000, "the full picture is a load of its own")
	check(await _load(id, 512) == full, "a loaded full picture answers every size")
	check(await _load(id, 4096) == full, "a limit above the picture means the full one")
	# the same decode for a small request while the full one is on its way
	Library._tex_drop(id)
	check(Library.texture_cache_bytes() == bytes and not Library.is_texture_cached(id, 1000), "dropping an item drops all sizes")
	var got: Array = []
	var cb := func(t: Texture2D) -> void: got.append(t)
	Library.request_texture(id, cb)
	Library.request_texture(id, cb, 512)
	await _until(func() -> bool: return got.size() == 2)
	check(got[0] == got[1], "one decode for both")
	# a changed blend: no size keeps the old picture, also not one that is being loaded
	Library._tex_drop(id)
	small = await _load(id, 1024)
	Library.set_blend(id, {"mode": "key", "color": "#ffffff", "tolerance": 0.1, "softness": 0.1})
	check(not Library.is_texture_cached(id, 1024), "set_blend drops the small picture")
	got.clear()
	Library.request_texture(id, cb, 1024)
	Library.set_blend(id, {})
	Library.request_texture(id, cb, 1024, true)
	await _until(func() -> bool: return got.size() == 2)
	check(got.size() == 2 and got[0] == got[1] and (got[0] as Texture2D).get_width() == 1024 and Library.is_texture_cached(id, 1024), "blend changed while loading: again, same size")
	# eviction takes single sizes
	got.clear()
	small = null
	full = await _load(id)
	Library.drop_unused_textures()
	check(Library.is_texture_cached(id) and not Library._tex.has(id + "|1024"), "the unused size goes, the shown one stays")
	check(await _load("unknown", 512) == null, "unknown item: null")
	Library.delete_items([id])
	check(not Library.is_texture_cached(id), "a deleted item has no picture")
	full = null


func _priority() -> void:
	var ids: Array = []
	for i in 8:
		ids.append(_picture("p%d" % i, 1600))
	await _until(func() -> bool: return Library._tasks.is_empty(), 5.0)
	var stop := [false]
	var busy: Array = []
	for i in OS.get_processor_count():                   # fills every low-priority thread
		busy.append(WorkerThreadPool.add_task(func() -> void:
			while not stop[0]:
				OS.delay_msec(5)))
	await get_tree().create_timer(0.1).timeout
	var got: Array = []
	var cb := func(t: Texture2D) -> void: got.append(t)
	var first: Array = []                                # the pictures arrive in any order: the first one is kept apart
	var cb_first := func(t: Texture2D) -> void:
		first.append(t)
		got.append(t)
	Library.request_texture(ids[0], cb_first)
	await get_tree().create_timer(0.3).timeout
	check(got.is_empty(), "a normal request waits behind the busy threads")
	var most := 0
	for id: String in ids:                               # the first one is hurried up, the others are new
		Library.request_texture(id, cb_first if id == ids[0] else cb, 0, true)
		most = maxi(most, Library._tex_high_running)
	var t := Time.get_ticks_msec()
	check(await _until(func() -> bool:
		most = maxi(most, Library._tex_high_running)
		return got.size() == 9), "high priority passes them, also for the waiting request (%d of 9)" % got.size())
	print("MEASURED 8 map pictures while all low-priority threads are busy: %d ms" % (Time.get_ticks_msec() - t))
	check(most == Library._TEX_HIGH_WORKERS, "at most %d at once (%d)" % [Library._TEX_HIGH_WORKERS, most])
	check(first.size() == 2 and first[0] != null and first[0] == first[1], "both callers of the first picture get the same texture")
	stop[0] = true
	for b: int in busy:
		WorkerThreadPool.wait_for_task_completion(b)
	await _until(func() -> bool: return Library._tex_high_running == 0)
	check(Library._tex_high_running == 0 and Library._tex_wait.is_empty() and Library._tex_jobs.is_empty(), "nothing left behind")
	var r: Variant = await Store.run_async(func() -> int: return 7, "test", true)
	check(r == 7 and Store.pending_tasks() == 0, "run_async with high priority")
