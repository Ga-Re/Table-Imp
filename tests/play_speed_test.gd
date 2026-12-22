extends Node
## Speed paths of play/, remote/, calendar/ and journal/ (audit packages 3-5), headless:
##   the players' map picture renders only when needed and never misses an announced change (PlayWindow) · level fog across
##   a live reload · outliner tree · weather and fog layers · phone lists, revisions and pictures · panels that wait while hidden.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s: %s, expected %s" % [msg, str(a).left(300), str(b).left(300)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	test_meter()
	await test_tv_picture()
	await test_follow_while_resting()
	await test_fog_over_reload()
	await test_outliner()
	await test_weather()
	await test_phone_lists()
	await test_phone_pictures()
	await test_hidden_panels()
	print("play_speed_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _token(id: String, pos: Vector2, kind: String = "pc") -> Dictionary:
	var t := Model.token(id)
	t.merge({"id": id, "pos": Store.arr(pos), "kind": kind}, true)
	return t


func _start(doc: Dictionary, title: String) -> Dictionary:
	var c := Campaigns.create_campaign(title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(Library.create_item("map", title, {"doc": doc})["id"])
	Campaigns.save_scene(sc)
	sc = Campaigns.find_scene(str(sc["id"]))
	Play.start_scene(sc)
	return sc

# ================================================================ meter

func test_meter() -> void:
	var m := AudioMeter.new()
	m.size = Vector2(36, 6)
	m.level = 0.5
	var look: Array = m._look
	m.level = 0.51
	check(is_same(m._look, look) and m.level > 0.5, "less than a pixel: the value follows, nothing is drawn")
	for i in 40:
		m.level = 0.95
	eq(m._look, [34, AudioMeter._color(0.95)], "a new width and colour are drawn")
	for i in 40:
		m.level = 0.0
	eq(m._look[0], 0, "and the end")
	m.free()

# ================================================================ the players' map picture

func _live(w: PlayWindow) -> bool:
	return w.player_viewport().render_target_update_mode == SubViewport.UPDATE_ALWAYS


## Lets the announced changes run out: afterwards the picture rests.
func _cool(w: PlayWindow) -> void:
	w._hot_until = 0
	w._hot_frames = 0
	w._drawn_at = Time.get_ticks_msec()
	w._late.stop()
	w._before_draw()


func test_tv_picture() -> void:
	var doc := Model.map("Tv", 2000, 1200)
	doc["tokens"].append(_token("pc1", Vector2(250, 250)))
	var door := Model.wall("door")
	door.merge({"id": "door1", "points": [[1000, 500], [1000, 600]], "door": Model.DOOR_DOOR}, true)
	doc["walls"].append(door)
	var light := Model.light()
	light.merge({"id": "l1", "pos": [500, 500]}, true)
	doc["lights"].append(light)
	_start(doc, "Tv")
	await frames(3)
	var v := Play.get_view()
	v.set_animations_enabled(false)
	await frames(2)
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	w.attach(v, true)
	Play._wire_window(w)
	await frames(2)
	check(not w.is_processing() and w.find_children("*", "", true, false).all(func(n: Node) -> bool: return not n.is_processing()), "an open display asks for nothing by itself")
	w.world_changed()
	check(_live(w), "attached: live")
	var was := OS.low_processor_usage_mode
	OS.low_processor_usage_mode = true
	for i in PlayWindow.HOT_FRAMES:
		w._hot_until = 0
		w._before_draw()
		check(_live(w), "at least %d frames after a change" % PlayWindow.HOT_FRAMES)
	_cool(w)
	check(not _live(w) and not w._late.is_stopped(), "nothing changed: the map does not take part, the timer makes up for it")
	w._on_late()
	check(_live(w), "made up for")
	w._before_draw()
	check(_live(w), "in the next frame")
	w._before_draw()
	check(not _live(w), "once")
	# everything that changes the map picture
	var steps := {
		"token moved": func() -> void: v.move_token("pc1", Vector2(400, 300)),
		"token turned": func() -> void: v.set_token_rotation("pc1", 90.0),
		"door": func() -> void: Play.toggle_door("door1"),
		"light": func() -> void: Play.toggle_light("l1"),
		"hit points": func() -> void: Play.token_add_hp("pc1", -1),
		"darkness": func() -> void: Play.set_darkness(0.5),
		"fog": func() -> void: v.fog_reveal_rect(Rect2(100, 100, 300, 300)),
		"grid switch": func() -> void: Play.items.set_grid_switches({"visible": false}),
		"camera": func() -> void: w.set_view(Vector2(700, 700), 0.7),
		"size": func() -> void: w.size += Vector2i(40, 0),
		"rebuilt": func() -> void: v.rebuild(),
	}
	for name: String in steps:
		await frames(3)
		_cool(w)
		(steps[name] as Callable).call()
		await frames(4)
		check(_hot(w), "announced: " + name)
	_cool(w)
	App.set_continuous("test", true)
	w._before_draw()
	check(_live(w), "live while anything in the app is animated")
	App.set_continuous("test", false)
	OS.low_processor_usage_mode = true
	_cool(w)
	v.set_process(true)
	w._before_draw()
	check(_live(w), "live while the map view steps")
	v.set_process(false)
	w.set_frozen(true)
	w.world_changed()
	w._before_draw()
	w._on_late()
	check(not _live(w) and w.fx.covered, "frozen: never, and no effects run underneath")
	w.set_frozen(false)
	check(_live(w) and not w.fx.covered, "back")
	w.set_blackout(true)
	w.world_changed()
	check(not _live(w), "covered: never")
	w.set_blackout(false)
	check(_live(w), "uncovered: at once")
	w.attach(null, false)
	check(not v.token_moved.is_connected(w.world_changed), "let go of the map")
	w.queue_free()
	await frames(2)
	OS.low_processor_usage_mode = was
	v.set_animations_enabled(true)
	Play.stop()
	await frames(2)


## The GM works elsewhere for minutes (the hidden map view gives up its buffers): "Follow GM view" keeps the players' picture.
func test_follow_while_resting() -> void:
	eq([Play.pace_mode(false, true), Play.pace_mode(true, true), Play.pace_mode(false, false)],
		[DisplayServer.VSYNC_DISABLED, DisplayServer.VSYNC_ENABLED, DisplayServer.VSYNC_ENABLED], "the display sets the pace only while the main window is not drawn")
	_start(Model.map("Rest", 3000, 2000), "Rest")
	await frames(3)
	var v := Play.get_view()
	var host := Control.new()
	host.size = Vector2(1200, 800)
	add_child(host)
	v.reparent(host, false)
	v.show()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(2)
	v.fit(false)
	var mode := str(Play.tv["mode"])
	Play.set_tv_mode("follow")
	var before := [v.get_view_rect(), Play.tv_zoom(), Play.tv_view_rect()]
	host.hide()
	v.call("_rest_viewport")
	eq(v.get_map_viewport().size, MapView.REST_SIZE, "the hidden view rests")
	check(v.get_view_rect().is_equal_approx(before[0]) and is_equal_approx(Play.tv_zoom(), before[1]) and Play.tv_view_rect().is_equal_approx(before[2]),
		"follow: the same picture while it rests (%s / %s)" % [Play.tv_zoom(), before[1]])
	host.show()
	Play.set_tv_mode(mode)
	v.reparent(self, false)
	host.queue_free()
	Play.stop()
	await frames(2)


func _hot(w: PlayWindow) -> bool:
	return w._hot_until > 0

# ================================================================ fog

func test_fog_over_reload() -> void:
	var doc := Model.map("Fog", 2000, 1200)
	doc["fog"].merge({"enabled": true}, true)
	doc["tokens"].append(_token("pc1", Vector2(250, 250)))
	MapLevels.migrate(doc)
	var up := str(MapLevels.add(doc, "Up")["id"])
	_start(doc, "Fog")
	await frames(3)
	var v := Play.get_view()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	v.fog_reveal_rect(Rect2(1500, 800, 200, 200))
	v.set_level(up)
	await frames(3)
	v.fog_reveal_rect(Rect2(300, 800, 200, 200))
	check(Play.reload_map_live(true), "reloaded")
	await frames(3)
	eq(MapLevels.active_id(Play.active_map()), up, "the same level")
	check(v.fog.is_revealed(Vector2(400, 900)) and not v.fog.is_revealed(Vector2(1600, 900)), "the shown level keeps its fog")
	v.set_level(MapLevels.FIRST_ID)
	await frames(3)
	check(v.fog.is_revealed(Vector2(1600, 900)) and not v.fog.is_revealed(Vector2(400, 900)), "a hidden level keeps its own")
	Play.stop()
	await frames(2)

# ================================================================ outliner

func test_outliner() -> void:
	var doc := Model.map("Outline", 2000, 1200)
	var layer := str((doc["layers"] as Array)[0]["id"])
	for i in MapOutliner.CAP + 40:
		var o := {"asset_id": "", "pos": [10 * i, 10]}
		o.merge({"id": "o%d" % i, "layer": layer, "name": "Crate %d" % i}, true)
		doc["objects"].append(o)
	_start(doc, "Outline")
	await frames(3)
	var o := PlayOutliner.new()
	var src := PlayOutlinerSource.new()
	o.set_source(src)
	o.size = Vector2(300, 600)
	add_child(o)
	await frames(3)
	var row := o.row("layer:" + layer)
	check(row != null and row.get_text(0).contains("(%d)" % (MapOutliner.CAP + 40)), "all items are counted")
	eq(row.get_child_count(), MapOutliner.CAP + 1, "shown up to the limit, and the rest as one line")
	check(row.get_child(MapOutliner.CAP - 1).get_text(0).contains("Crate 40"), "in the right order")
	src.hold = true
	check(is_same(src.tree(), src.tree()), "one tree per rebuild")
	src.hold = false
	check(not is_same(src.tree(), src.tree()), "and a fresh one otherwise")
	o.focus_key("layer:" + layer)
	o.rebuild()
	check(not src.hold and str(o.get_focus().get("key", "")) == "layer:" + layer, "the focus stays")
	o.queue_free()
	# the map's menu reads the scene's file only when there is something to compare
	eq(int(PlaySceneKeep.summary()["total"]), 0, "nothing to keep")
	Play.stop()
	await frames(2)

# ================================================================ weather

func test_weather() -> void:
	var fx := WeatherFx.new()
	add_child(fx)
	fx.size = Vector2(801, 600)
	fx.set_effects({"rain": 0.5})
	await frames(1)
	check(fx._low == null and fx.is_animating(), "rain needs no soft layer")
	check(App._continuous.get(fx._key()) == true, "weather is decoration: 30 pictures per second are enough")
	fx.set_effects({"rain": 0.5, "fog": 0.7, "clouds": 0.3})
	eq(fx._low.size, Vector2i(401, 300), "the soft layer has half the size")
	eq(fx._low.render_target_update_mode, SubViewport.UPDATE_ALWAYS, "and runs")
	for k: String in ["fog", "clouds", "wind", "clock", "px_size", "wind_dir"]:
		eq(fx._low.material.get_shader_parameter(k), fx._mat.get_shader_parameter(k) if k != "wind_dir" else 1.0, "both layers agree on " + k)
	fx.set_wind_direction(-1.0)
	eq(fx._low.material.get_shader_parameter("wind_dir"), -1.0, "wind direction reaches both")
	fx.set_frozen(true)
	var t: float = fx._clock
	await frames(3)
	check(fx._clock == t and not fx.is_animating() and fx._rect.visible and not App._continuous.has(fx._key()), "frozen: it stays, and costs nothing")
	fx.set_effects({"fog": 0.2})
	eq(fx._low.render_target_update_mode, SubViewport.UPDATE_ONCE, "another weather shows while frozen")
	fx.frozen = false
	await frames(2)
	check(fx._clock > t and fx.is_animating(), "and goes on")
	fx.set_effects({"rain": 0.5})
	eq(fx._low.render_target_update_mode, SubViewport.UPDATE_DISABLED, "no fog: the soft layer rests")
	fx.queue_free()
	var p := PlayFx.new()
	p.size = Vector2(800, 600)
	add_child(p)
	p.set_state({"fog": 0.6})
	eq([p._low.size, p._low.render_target_update_mode, p._low.material.get_shader_parameter("fog")], [Vector2i(400, 300), SubViewport.UPDATE_ALWAYS, 0.6], "mist")
	check(App._continuous.get(p._key()) == true, "ambient too")
	p.set_covered(true)
	p.flash_now()
	check(not p.visible and p._flash == 0.0 and p._low.render_target_update_mode == SubViewport.UPDATE_DISABLED, "covered: nothing runs and no flash waits")
	p.set_covered(false)
	check(p.visible and p.is_processing(), "back again")
	p.queue_free()
	await frames(1)

# ================================================================ phones

func test_phone_lists() -> void:
	var c := Campaigns.create_campaign("Phones")
	var cid := str(c["id"])
	var hero := Model.character("Ada")
	Campaigns.save_character(hero)
	(c["character_ids"] as Array).append(hero["id"])
	Campaigns.save_campaign(c)
	var wid := str(Wiki.world_of(cid)["id"])
	var ids: Array = []
	for i in 30:
		ids.append(str(Wiki.create_page(wid, "location" if i % 2 else "npc", "Page %d" % i)["id"]))
	Wiki.set_phones(cid, true)
	var fresh := func() -> Dictionary:
		RemoteWiki._lists.clear()
		return RemoteWiki.state(str(hero["id"]), "player")
	var ask := func() -> Dictionary: return RemoteWiki.state(str(hero["id"]), "player")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 60:
		var id: String = ids[rng.randi() % ids.size()]
		match rng.randi() % 5:
			0, 1:
				Wiki.set_known(cid, id, ["known", "rumour", "unknown"][rng.randi() % 3])
			2:
				var n := Notes.get_note(id).duplicate(true)
				n["title"] = "Name %d" % i
				Notes.save_note(n)
			3:
				App.set_language("de" if App.language() == "en" else "en")
			4:
				if ids.size() > 10:
					Notes.delete_note(id)
					ids.erase(id)
		var got: Dictionary = ask.call()
		check(is_same(got, ask.call()), "kept while nothing changes")
		eq(got, fresh.call(), "step %d: the kept list is the fresh one" % i)
	App.set_language("en")
	Wiki.set_phones(cid, false)
	eq((ask.call() as Dictionary)["on"], false, "switched off")
	# world maps: revision and pictures
	var img := Image.create(64, 32, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	var assets: Array = []
	for i in 5:
		var path := App.ws("cache", "speed_%d.png" % i)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		img.set_pixel(i, 0, Color.BLUE)
		img.save_png(path)
		assets.append(str((await Library.import_file(path)).get("id", "")))
	var mid := str(Atlas.add_map(cid, assets[0])["id"])
	var m := Atlas.get_map(cid, mid)
	m["phones"] = true
	Atlas.save(cid)
	var places: Array = []
	for i in 4:
		var p := Atlas.add_place(cid, mid, Vector2(0.2 * i, 0.5), "P%d" % i)
		p["icon_asset"] = assets[i + 1]
		places.append(str(p["id"]))
	for i in 40:
		match i % 4:
			0:
				Atlas.set_status(cid, places[rng.randi() % 4], ["known", "rumour", "unknown"][rng.randi() % 3])
			1:
				m["labels"] = not bool(m["labels"])
				Atlas.save(cid)
			2:
				AtlasVeil.of(m)["on"] = rng.randi() % 3 > 0
				AtlasVeil.stroke(cid, m, Vector2(rng.randf(), 0.5), Vector2(0.2, 0.5), 0.1)
				AtlasVeil.keep(cid, m)
				Atlas.save(cid)
			3:
				Atlas.party_to_place(cid, places[rng.randi() % 4])
		var kept := RemoteAtlas.revision(cid, m)
		RemoteAtlas._revs.clear()
		eq(kept, RemoteAtlas.revision(cid, m), "the kept revision is the fresh one")
		var shown: Array = RemoteAtlas.state(str(hero["id"]), "player")["maps"]
		for a: String in assets + [""]:
			var want := not a.is_empty() and shown.any(func(e: Dictionary) -> bool: return str((e["party"] as Dictionary).get("pic", "")) == a or (e["places"] as Array).any(func(p: Dictionary) -> bool: return str(p.get("pic", "")) == a))
			eq(RemoteAtlas.allowed_picture(a, str(hero["id"]), "player"), want, "a picture is given out exactly when the phone shows it")


func test_phone_pictures() -> void:
	var dir := App.ws("cache", "speed_pics")
	DirAccess.make_dir_recursive_absolute(dir)
	var media := RemoteMedia.new()
	add_child(media)
	var got: Array = []
	for i in 8:
		var img := Image.create(400, 300, false, Image.FORMAT_RGB8)
		img.fill(Color.from_hsv(i / 8.0, 1, 1))
		img.save_png(dir.path_join("%d.png" % i))
		media.get_file_image(dir.path_join("%d.png" % i), 100, func(b: PackedByteArray, mime: String) -> void: got.append([b, mime]))
	eq([media._decoding, media._jobs.size()], [RemoteMedia.DECODES, 8 - RemoteMedia.DECODES], "two at a time")
	for i in 300:
		if got.size() == 8:
			break
		await frames(1)
	eq([got.size(), media._decoding, media._jobs.size()], [8, 0, 0], "all delivered")
	var pic := Image.new()
	check(pic.load_webp_from_buffer(got[0][0]) == OK and pic.get_width() == 100 and got[0][1] == "image/webp", "shrunk")
	var sum := 0
	for k: String in media._cache:
		sum += (media._cache[k][0] as PackedByteArray).size()
	eq(media._cached, sum, "the size of the cache is known")
	var big := PackedByteArray()
	big.resize(RemoteMedia.CACHE_BYTES / 3)
	for i in 5:
		media._done("big%d" % i, big, "x", media._gen)
	check(media._cached <= RemoteMedia.CACHE_BYTES and media._cache.has("big4") and not media._cache.has("big0"), "the oldest go when it is full")
	# world map and preview pictures are packed on a worker
	var world := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	world.fill(Color.RED)
	var one: Array = []
	media._wait["w"] = [func(b: PackedByteArray, mime: String) -> void: one.append(b); one.append(mime)]
	Store.spawn(media._encode_webp.bind("w", world, 0.8, media._gen), "test")
	for i in 100:
		if not one.is_empty():
			break
		await frames(1)
	check(one.size() == 2 and pic.load_webp_from_buffer(one[0]) == OK and one[1] == "image/webp", "packed beside the app")
	# cleared in the middle: everybody gets an answer, nothing late is kept
	var late: Array = []
	for i in 5:
		media.get_file_image(dir.path_join("%d.png" % i), 90 + i, func(b: PackedByteArray, _m: String) -> void: late.append(b.size()))
	media.clear()
	eq(late, [0, 0, 0, 0, 0], "told at once")
	for i in 60:
		await frames(1)
	eq([media._cache.size(), media._decoding, late.size()], [0, 0, 5], "and nothing after it")
	media.queue_free()

# ================================================================ panels

func test_hidden_panels() -> void:
	var c := Campaigns.create_campaign("Panels")
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "S1")
	var sid := str(s["id"])
	var box := Control.new()
	box.size = Vector2(900, 900)
	add_child(box)
	var p := SessionLogPanel.new()
	p.setup({"campaign_id": cid, "session_id": sid})
	box.add_child(p)
	await frames(2)
	var texts := func() -> Array: return p._tree.get_root().get_children().map(func(it: TreeItem) -> String: return "%s|%s|%s" % [it.get_metadata(0), it.get_text(0), it.get_text(1)])
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in 60:
		var all: Array = SessionLog.entries(cid, sid)
		match rng.randi() % 6:
			0, 1, 2:
				for j in 1 + rng.randi() % 3:
					SessionLog.add_to(cid, sid, ["note", "loot", "npc"][rng.randi() % 3], "Entry %d-%d" % [i, j], {})
			3:
				if not all.is_empty():
					SessionLog.update_entry(cid, sid, str(all[rng.randi() % all.size()]["id"]), {"text": "Changed %d" % i})
			4:
				if not all.is_empty():
					SessionLog.remove_entry(cid, sid, str(all[rng.randi() % all.size()]["id"]))
			5:
				p._filter = "" if not p._filter.is_empty() else "loot"
				p._fill_tree()
		await frames(2)
		var got: Array = texts.call()
		var count := p._count.text
		p._update_tree()
		p._fill_tree()
		eq(got, texts.call(), "step %d: the list equals a new one" % i)
		eq(count, p._count.text, "step %d: and its number" % i)
	p._filter = ""
	p._fill_tree()
	var first := p._tree.get_root().get_first_child()
	SessionLog.set_summary(cid, sid, "Typed")
	await frames(2)
	check(is_same(first, p._tree.get_root().get_first_child()), "typing the summary leaves the list alone")
	SessionLog.add_to(cid, sid, "note", "New", {})
	await frames(2)
	check(is_instance_valid(first) and first.get_prev() == p._tree.get_root().get_first_child(), "a new entry is one new row on top")
	box.visible = false
	SessionLog.add_to(cid, sid, "note", "While hidden", {})
	await frames(2)
	check(not str(texts.call()).contains("While hidden") and p._stale, "hidden: it waits")
	box.visible = true
	await frames(1)
	check(str(texts.call()).contains("While hidden") and not p._stale, "shown: it is up to date")
	var cal := CalendarPanel.new()
	cal.setup(cid)
	box.add_child(cal)
	await frames(2)
	box.visible = false
	var day := cal._last_now_day
	CampaignCalendar.advance(cid, 60 * 24 * 3)
	await frames(2)
	check(cal._stale and cal._last_now_day == day, "hidden calendar: it waits")
	box.visible = true
	await frames(1)
	check(not cal._stale and cal._last_now_day == day + 3, "shown: up to date")
	box.queue_free()
	await frames(2)
