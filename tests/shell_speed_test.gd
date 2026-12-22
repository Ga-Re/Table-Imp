extends Node
## Speed of the shell (audit packages 3 and 4): the start screen is built once per frame, lets go of its world map, rests
## without input; order of the warm-up; preview of long Markdown texts; the slow log; no connection or node is left behind.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.set_setting("setup_done", true)
	_warm_order()
	await _dashboard()
	await _map_memory()
	await _map_rest()
	await _markdown()
	await _slow_log()
	await _shell()


func _warm_order() -> void:
	App.set_setting("last_app_view", "wiki")
	var first: Array = ViewWarmup._first_first(ViewWarmup.all_paths())
	check(first.slice(0, 4) == ["res://campaign/campaign_view.gd", "res://play/play_view.gd", "res://world/world_view.gd", "res://wiki/wiki_view.gd"],
		"with the start screen its own views come first (%s)" % [first.slice(0, 4)])
	check(first.size() == ViewWarmup.all_paths().size(), "every script stays in the list once")
	App.set_setting("start_screen", false)
	first = ViewWarmup._first_first(ViewWarmup.all_paths())
	check(first[0] == "res://wiki/wiki_view.gd", "without it the view used last comes first")
	App.set_setting("start_screen", true)
	var q: Array[String] = ["res://a.gd", "res://campaign/campaign_view.gd", "res://market/market_view.gd"]
	ViewWarmup._queue = q
	ViewWarmup.raise("market")
	check(ViewWarmup._queue == ["res://market/market_view.gd", "res://a.gd", "res://campaign/campaign_view.gd"], "the view pointed at comes next")
	ViewWarmup.raise("market")
	ViewWarmup.raise("play")
	ViewWarmup.raise("no such view")
	check(ViewWarmup._queue.size() == 3, "a view that is not waiting changes nothing")
	ViewWarmup._queue.clear()


func _dashboard() -> void:
	var cids: Array = []
	for i in 3:
		cids.append(str(Campaigns.create_campaign("Tempo %d" % i)["id"]))
	var view: Control = (load("res://app/views/dashboard_view.gd") as GDScript).new()
	view.size = Vector2(1440, 900)
	var host := Control.new()
	add_child(host)
	host.add_child(view)
	var row: StartRow = view.get("_cards_box")
	var added := [0]
	row.child_entered_tree.connect(func(_n: Node) -> void: added[0] += 1)
	view.call("open", {})
	check(not bool(view.get("_dirty")) and not (view.get("_cards") as Array).is_empty(), "open() builds at once")
	var one: int = added[0]
	await _frames(6)
	check(added[0] == one, "the first opening builds the tiles once (%d for %d)" % [added[0], one])
	# several changes in one frame: one rebuild, with all of them
	added[0] = 0
	for i in 3:
		var c := Campaigns.get_campaign(str(cids[i]))
		c["name"] = "Neu %d" % i
		Campaigns.save_campaign(c)
	check(bool(view.get("_dirty")) and not bool(view.call("is_first_picture_ready")), "a waiting change counts as not ready")
	await _frames(3)
	check(added[0] == one, "three saves, one rebuild (%d tiles for %d)" % [added[0], one])
	var names: Array = (view.get("_camps") as Array).map(func(c: Dictionary) -> String: return str(c["name"]))
	check(names.has("Neu 0") and names.has("Neu 1") and names.has("Neu 2"), "with every change (%s)" % [names])
	# a change while hidden shows after coming back, built once
	host.visible = false
	var h := Campaigns.get_campaign(str(cids[0]))
	h["name"] = "Versteckt"
	Campaigns.save_campaign(h)
	await _frames(2)
	added[0] = 0
	host.visible = true
	view.call("open", {})
	await _frames(3)
	check(added[0] == one, "coming back after a change builds once (%d for %d)" % [added[0], one])
	check((view.get("_camps") as Array).any(func(c: Dictionary) -> bool: return str(c["name"]) == "Versteckt"), "and shows the change")
	# also without open()
	host.visible = false
	h["name"] = "Nur sichtbar"
	Campaigns.save_campaign(h)
	host.visible = true
	await _frames(2)
	check((view.get("_camps") as Array).any(func(c: Dictionary) -> bool: return str(c["name"]) == "Nur sichtbar"), "becoming visible alone is enough")
	# a campaign without players: nothing is left behind
	await _frames(2)
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	for i in 8:
		view.call("_mark_dirty")
		await _frames(2)
	var after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(after <= before, "no node is lost per rebuild (%d → %d)" % [before, after])
	host.queue_free()
	await _frames(2)


func _tour(asset: String) -> Dictionary:
	return {"asset_id": asset, "stops": [{"name": "A", "pos": Vector2(0.2, 0.3)}, {"name": "B", "pos": Vector2(0.7, 0.6)}], "pins": []}


func _map_memory() -> void:
	var img := Image.create(5000, 2500, false, Image.FORMAT_RGB8)
	img.fill(Color("#35608a"))
	var path := App.cache_dir("shell_speed").path_join("world.jpg")
	img.save_jpg(path)
	var id := str(Library.import_file(path).get("id", ""))
	await Library.wait_idle()
	var m := StartMap.new()
	m.size = Vector2(800, 500)
	add_child(m)
	Library.request_texture(id, func(_t: Variant) -> void: pass, StartMap.map_side(get_window().current_screen))       # what StartWindow does
	m.show_tour(_tour(id))
	for i in 400:
		if not m.is_waiting():
			break
		await _frames(1)
	var layer: Dictionary = (m.get("_layers") as Array).back()
	check((layer["tex"] as Texture2D).get_width() == mini(5000, StartMap.map_side(get_window().current_screen)), "the background is reduced (%s)" % (layer["tex"] as Texture2D).get_size())
	check(Library.is_texture_cached(id, StartMap.map_side(get_window().current_screen)) and not Library.is_texture_cached(id), "one picture, not the full one as well")
	await _frames(5)
	var ref: WeakRef = weakref(layer["tex"])
	m.visible = false
	await _frames(2)
	m.rest()
	await _frames(2)
	Library.drop_unused_textures()
	await _frames(2)
	check(ref.get_ref() == null, "at rest the world map is let go of")
	m.visible = true
	for i in 400:
		if layer["tex"] != null:
			break
		await _frames(1)
	check(layer["tex"] != null and (layer["tex"] as Texture2D).get_width() == mini(5000, StartMap.map_side(get_window().current_screen)), "and it comes back")
	m.queue_free()
	await _frames(2)


func _map_rest() -> void:
	var m := StartMap.new()
	m.size = Vector2(800, 500)
	add_child(m)
	m.set_process(false)                 # stepped by hand
	var img := Image.create(64, 40, false, Image.FORMAT_RGBA8)
	var layer: Dictionary = m.call("_new_layer", "map:x", "map")
	layer["tex"] = ImageTexture.create_from_image(img)
	layer["tour"] = _tour("x")
	layer["dur"] = StartMap.LEG
	layer["to"] = {"c": Vector2(0.9, 0.9), "z": 2.0}
	m.call("_push", layer)
	m.call("_push", layer)
	check((m.get("_layers") as Array).size() == 1, "a sharper picture for the same map adds no second layer")
	var cam := func() -> Vector2: return (m.call("_camera", layer) as Dictionary)["c"]
	var step := func(seconds: float) -> float:          # biggest movement in one step
		var worst := 0.0
		for i in int(seconds / 0.02):
			var a: Vector2 = cam.call()
			m.call("_process", 0.02)
			worst = maxf(worst, a.distance_to(cam.call()))
		return worst
	var usual: float = step.call(6.0)
	check(m.is_drifting() and usual > 0.0, "the tour moves")
	m.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	m.call("_process", 0.02)
	check(m.is_drifting(), "it slows down first")
	var worst: float = step.call(StartMap.EASE_S + 0.1)
	var t: float = m.get("_time")
	var at: Vector2 = cam.call()
	step.call(60.0)
	check(not m.is_drifting() and not m.is_moving() and is_equal_approx(m.get("_time"), t) and at == cam.call(), "at rest while another app is in front")
	m.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	worst = maxf(worst, step.call(2.0))
	check(m.is_drifting() and at != cam.call() and worst <= usual * 1.1, "it goes on from there without a jump (%.4f, usual %.4f)" % [worst, usual])
	# without input
	step.call(StartMap.IDLE_S + StartMap.EASE_S)
	check(not m.is_drifting(), "at rest after %d s without input" % int(StartMap.IDLE_S))
	# a flight asked for meanwhile still arrives, then it rests again
	m.call("_fly", layer, Vector2(0.3, 0.3), StartMap.FLY)
	step.call(StartMap.FLY + 0.1)
	check((cam.call() as Vector2).is_equal_approx(Vector2(0.3, 0.3)) and not m.is_moving(), "a flight to another place arrives (%s)" % [cam.call()])
	get_viewport().push_input(InputEventMouseMotion.new())
	step.call(0.1)
	check(m.is_drifting(), "input wakes it")
	m.queue_free()
	await _frames(1)


func _markdown() -> void:
	var ed := MarkdownEditor.new()
	add_child(ed)
	ed.set_view("markdown")
	ed.set_mode("split")
	var edit: CodeEdit = ed.get("_edit")
	var pv: RichTextLabel = ed.get("_preview")
	edit.text = "short one"
	edit.text_changed.emit()
	check(pv.get_parsed_text().contains("short one"), "a short text shows at once")
	var long := "word ".repeat(2000)
	edit.text = long + "first"
	edit.text_changed.emit()
	check(not pv.get_parsed_text().contains("first"), "a long text waits a moment")
	await get_tree().create_timer(MarkdownEditor.PREVIEW_DELAY + 0.1).timeout
	check(pv.get_parsed_text().contains("first"), "and is there when typing stops")
	edit.text = long + "second"
	edit.text_changed.emit()
	ed.flush()
	check(pv.get_parsed_text().contains("second"), "leaving the field shows it at once")
	edit.text = long + "third"
	edit.text_changed.emit()
	ed.load_text("another document")
	await get_tree().create_timer(MarkdownEditor.PREVIEW_DELAY + 0.1).timeout
	check(pv.get_parsed_text().strip_edges() == "another document", "another document is not overwritten by the old text")
	ed.queue_free()
	await _frames(1)


func _slow_log() -> void:
	check(SlowLog.split_text(1000, 3000, 5000, 905000, 906000) == "code 3, drawing 2, input and waiting 900", "a click handler counts as input: " + SlowLog.split_text(1000, 3000, 5000, 905000, 906000))
	check(SlowLog.split_text(1000, 0, 0, 401000, 501000) == "nothing drawn, code 100, input and waiting 400", "nothing drawn: " + SlowLog.split_text(1000, 0, 0, 401000, 501000))
	App.set_setting("developer_mode", true)
	SlowLog.start_wait_ms = 0
	SlowLog.sync(self)
	await _frames(2)
	var log: SlowLog = SlowLog._node
	var w := Window.new()
	add_child(w)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	w.window_input.emit(e)
	check(str(log.get("_last_input")).begins_with("click"), "a click in a dialog is noted (%s)" % log.get("_last_input"))
	w.queue_free()
	if OS.get_name() == "macOS":
		OS.delay_msec(SlowLog.STALL_MS + 250)        # its thread starts the "sample" tool now
		var t := Time.get_ticks_msec()
		remove_child(log)
		check(Time.get_ticks_msec() - t < 300, "ending it does not wait for the tool (%d ms)" % (Time.get_ticks_msec() - t))
		check(SlowLog._node == null, "and it is really off")
		log.queue_free()
	App.set_setting("developer_mode", false)
	SlowLog.sync(self)
	await _frames(2)


func _shell() -> void:
	var count := App.workspace_changed.get_connections().size()
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	# the second line of a sidebar entry: laid out once, again only when it comes or goes
	var b: Button = main.get("_nav_buttons")["campaigns"]
	var l: Label = main.get("_nav_subs")["campaigns"]
	l.text = "Tempo"
	main.call("_show_nav_subtitles", true)
	var sb := b.get_theme_stylebox("normal")
	var h := b.get_combined_minimum_size().y
	check(l.visible, "the second line shows")
	main.call("_show_nav_subtitles", true)
	check(b.get_theme_stylebox("normal") == sb, "nothing is made again while nothing changed")
	main.call("_show_nav_subtitles", false)
	check(not l.visible and b.get_combined_minimum_size().y < h, "without it the entry is as low as the others")
	main.call("_show_nav_subtitles", true)
	check(l.visible and is_equal_approx(b.get_combined_minimum_size().y, h), "and it comes back")
	l.text = ""
	main.call("_show_nav_subtitles", true)
	check(not l.visible, "an empty one goes")
	var one := App.workspace_changed.get_connections().size()
	main.queue_free()
	await _frames(3)
	var main2: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main2)
	await _frames(5)
	check(one > count and App.workspace_changed.get_connections().size() <= one, "a rebuilt shell adds no connection (%d, then %d)" % [one, App.workspace_changed.get_connections().size()])
	main2.queue_free()
	await _frames(3)
