extends "res://tests/review_tv_driver.gd"
## Reviewer driver part 2 (TV display + fog lens): modes, GM overlays, views/rotation, persistence, robustness.
## run: /tmp/dmc-review-tv/run2.sh <case>


static func doc_modes() -> Dictionary:
	if not MapAssets.exists(FLOOR):
		MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(floor_image(2000, 1200)))
	var doc := Model.map("Review modes", 2000, 1200)
	doc["images"].append(Model.map_image(FLOOR))
	doc["grid"]["visible"] = false
	_wall(doc, "solid", [[1000, 0], [1000, 400]], "w1")
	_wall(doc, "window", [[1000, 400], [1000, 500]], "win")
	_wall(doc, "solid", [[1000, 500], [1000, 700]], "w2")
	var ow := _wall(doc, "solid", [[1000, 700], [1000, 800]], "oneway")
	ow["dir"] = Model.DIR_LEFT
	_wall(doc, "solid", [[1000, 800], [1000, 1200]], "w3")
	_token(doc, "pc", "Hero", "pc", [500, 600], "#ffffff")
	_token(doc, "mon", "Monster", "monster", [1600, 300], "#00ffff")
	_token(doc, "mon2", "Lurker", "monster", [250, 250], "#0000ff")
	var l := Model.light()
	l["pos"] = [300, 950]
	l["id"] = "lamp"
	l["bright"] = 1.5
	l["dim"] = 2.0
	l["color"] = "#ffffff"
	doc["lights"].append(l)
	return doc


func vis(p: Vector2) -> bool:
	return view.is_position_visible_to_players(p)


func case_modes() -> void:
	await start(doc_modes(), 1)
	print("RV default fog mode=", view.fog.mode, " enabled=", view.fog.enabled)
	var P := {"near_pc": Vector2(425, 525), "solid_behind": Vector2(1725, 625), "win_mon": Vector2(1615, 315), "oneway_tgt": Vector2(1525, 925), "left_far": Vector2(225, 625), "win_from_right": Vector2(625, 75), "mon2": Vector2(265, 265), "pc": Vector2(515, 615)}
	var img := await shot("m1_both")
	report("A both, pc left (expect win_mon cyan, oneway_tgt floor, solid_behind black)", img, P)
	view.move_token("pc", Vector2(1500, 900))
	await _frames(3)
	Play.fog_reset()
	img = await shot("m2_right")
	report("B pc right behind one-way (expect left_far black, win_from_right floor)", img, P)
	print("RV B vis left_far=", vis(P["left_far"]), " win_from_right=", vis(P["win_from_right"]))
	# manual mode
	view.move_token("pc", Vector2(500, 600))
	Play.set_fog_mode("manual")
	Play.fog_reset()
	img = await shot("m3_manual")
	report("C manual, nothing revealed (expect all black)", img, P)
	print("RV C max whole map: ", maxv(img, Rect2(0, 0, 2000, 1200)))
	view.fog_reveal_rect(Rect2(100, 100, 300, 300))
	img = await shot("m4_manual_rect")
	report("C2 manual rect (100,100,300,300) (expect mon2 blue, rest black)", img, P)
	print("RV C2 in=", px(img, Vector2(175, 175)), " out=", px(img, Vector2(475, 175)), " mon2 player_visible=", view.get_token_node("mon2").player_visible)
	view.fog_hide_rect(Rect2(100, 100, 300, 300))
	img = await shot("m5_manual_hide")
	print("RV C3 after hide: in=", px(img, Vector2(175, 175)), " mon2=", px(img, P["mon2"]), " max=", maxv(img, Rect2(0, 0, 2000, 1200)), " mon2 pv=", view.get_token_node("mon2").player_visible)
	# no tokens at all (physical minis)
	for id in ["pc", "mon", "mon2"]:
		Play.remove_token(id)
	view.fog_brush(Vector2(600, 600), Vector2(800, 600), 100.0, true)
	img = await shot("m6_notokens")
	print("RV D no tokens, brush: in=", px(img, Vector2(725, 575)), " out=", px(img, Vector2(725, 825)), " max_right=", maxv(img, Rect2(1012, 0, 988, 1200)))
	# vision mode ignores manual
	Play.set_fog_mode("vision")
	img = await shot("m7_vision")
	print("RV E vision mode, old manual brush area: in=", px(img, Vector2(725, 575)), " max=", maxv(img, Rect2(0, 0, 2000, 1200)))
	# party marker
	Play.set_fog_mode("both")
	Play.fog_reset()
	var m := Play.place_party_marker(Vector2(500, 600))
	img = await shot("m8_marker")
	report("F party marker at (500,600)", img, P)
	# darkness
	Play.apply_env_preset("dark")
	await _frames(4)
	Play.fog_reset()
	img = await shot("m9_dark")
	var D := {"self": Vector2(525, 575), "lamp": Vector2(325, 925), "unlit": Vector2(825, 175), "dv_ring": Vector2(775, 625)}
	report("G dark, no darkvision", img, D)
	print("RV G vis self=", vis(D["self"]), " lamp=", vis(D["lamp"]), " unlit=", vis(D["unlit"]), " dv_ring=", vis(D["dv_ring"]))
	m["vision"]["darkvision"] = 4.0
	Play.token_updated(str(m["id"]))
	img = await shot("m10_darkvision")
	report("H dark, darkvision 4 cells", img, D)
	print("RV H vis self=", vis(D["self"]), " lamp=", vis(D["lamp"]), " unlit=", vis(D["unlit"]), " dv_ring=", vis(D["dv_ring"]))
	# toggling lamp off
	Play.toggle_light("lamp")
	img = await shot("m11_lamp_off")
	report("I lamp off", img, D)
	print("RV I vis lamp=", vis(D["lamp"]))


func _tools() -> PlayTools:
	return _find(get_tree().root, "Tools") as PlayTools


func _find(n: Node, nm: String) -> Node:
	if n is PlayTools:
		return n
	for c in n.get_children():
		var r := _find(c, nm)
		if r != null:
			return r
	return null


func diff(a: Image, b: Image) -> String:
	var mx := 0
	var cnt := 0
	for y in a.get_height():
		for x in a.get_width():
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			var dd := maxi(absi(ca.r8 - cb.r8), maxi(absi(ca.g8 - cb.g8), absi(ca.b8 - cb.b8)))
			if dd > 2:
				cnt += 1
			mx = maxi(mx, dd)
	return "maxdiff=%d pixels>2=%d" % [mx, cnt]


## GM tool overlays must not change a single pixel of the player texture
func case_gmonly() -> void:
	var doc := build_doc()
	(doc["lights"] as Array).clear()
	(doc["tokens"][3] as Dictionary).erase("light")
	await start(doc, 1)
	Play.toggle_door("door")
	view.move_token("pc", Vector2(900, 600))
	var a := await shot("g1_base")
	var t := _tools()
	print("RV tools found: ", t != null)
	Play.set_selected("pc")
	Play.set_selected("mon")
	t.show_tv_rect = true
	t.set_tool("measure")
	t._m_on = true
	t._m_a = Vector2(300, 300)
	t._m_b = Vector2(900, 700)
	t.measure_shape = "cone"
	t.redraw()
	var b := await shot("g2_measure")
	print("RV measure+selection: ", diff(a, b))
	t.set_tool("fog_brush")
	t._hover = Vector2(600, 500)
	t._rect_on = true
	t._rect_a = Vector2(200, 200)
	t._poly = PackedVector2Array([Vector2(100, 100), Vector2(700, 150), Vector2(500, 800)])
	t._dragging = true
	t._drag_start = Vector2(500, 600)
	t._drag_pos = Vector2(800, 900)
	t.redraw()
	b = await shot("g3_fogtools")
	print("RV fog brush cursor/rect/poly/drag line: ", diff(a, b))
	for g in ["walls", "doors", "lights", "sounds", "notes", "regions", "radii"]:
		view.set_gizmo_visible(g, true)
	Play.add_party_to_initiative()
	Play.initiative.add_token(Play.find_token("mon")) if Play.initiative.has_method("add_token") else null
	b = await shot("g4_gizmos")
	print("RV all gizmos on: ", diff(a, b))
	# HP bars / names: monster visible to players -> name/HP must not be drawn; compare with a no-hp doc
	var tm: Dictionary = Play.find_token("mon")
	view.move_token("pc", Vector2(1300, 600))
	var c := await shot("g5_mon_visible")
	tm["hp"] = 1
	tm["conditions"] = ["Poisoned", "Prone"]
	Play.token_updated("mon")
	var e := await shot("g6_mon_hp_changed")
	print("RV monster hp/conditions change on player texture: ", diff(c, e))
	tm["name"] = "XXXXXXXXXXXXXXXX"
	Play.token_updated("mon")
	e = await shot("g7_mon_renamed")
	print("RV monster rename on player texture (initials M->X expected, no label): ", diff(c, e))
	# hidden token
	var th: Dictionary = Play.find_token("hid")
	view.move_token("hid", Vector2(1400, 500))
	await _frames(4)
	c = await shot("g8_hidden_a")
	view.move_token("hid", Vector2(1600, 700))
	e = await shot("g9_hidden_b")
	print("RV hidden token moved inside visible area: ", diff(c, e), " hidden=", th["hidden"])
	# ping is deliberately shared
	Play.ping(Vector2(1700, 300))
	await _frames(3)


## map pos -> pixel in the ROTATED window texture
func ppr(p: Vector2) -> Vector2i:
	var w := Play.window
	var l := w.logical_size()
	var q := (p - w.get_center()) * w.get_zoom() + l * 0.5
	var s := Vector2(w.size)
	match w.rotation_deg:
		90: q = Vector2(s.x - q.y, q.x)
		180: q = s - q
		270: q = Vector2(q.y, s.y - q.x)
	return Vector2i(q.round())


func pxr(img: Image, p: Vector2) -> String:
	var q := ppr(p)
	if q.x < 0 or q.y < 0 or q.x >= img.get_width() or q.y >= img.get_height():
		return "oob%s" % q
	var c := img.get_pixelv(q)
	return "(%d,%d,%d)@%s" % [c.r8, c.g8, c.b8, q]


func case_views() -> void:
	var doc := build_doc()
	doc["grid"]["px"] = 100
	await start(doc, 1)
	Play.toggle_door("door")
	await _frames(3)
	# --- physical 1:1
	Play.set_tv_mode("physical")
	Play.save_profile({"diagonal_in": 43.0, "width_mm": 0.0, "res_w": 3840, "res_h": 2160, "cell_mm": 25.4, "fine": 1.0})
	await _frames(5)
	var sw := float(Play.screen_size(Play._win_screen).x)
	var width_mm := 43.0 * 25.4 * 16.0 / sqrt(16.0 * 16.0 + 9.0 * 9.0)
	var expect := sw / (width_mm / 25.4) / 100.0
	print("RV physical: zoom=", Play.window.get_zoom(), " expected=", expect, " (screen px w ", sw, ", 43in) cam zoom=", Play.window.cam.get_zoom_factor())
	Play.save_profile({"diagonal_in": 0.0, "width_mm": 1000.0, "res_w": 3840, "res_h": 2160, "cell_mm": 50.8, "fine": 1.1})
	await _frames(3)
	print("RV physical width_mm=1000 cell 50.8 fine 1.1: zoom=", Play.window.get_zoom(), " expected=", sw / 1000.0 * 50.8 / 100.0 * 1.1)
	# --- follow
	Play.set_tv_mode("follow")
	view.set_view(Vector2(700, 500), 1.3)
	await _frames(20)
	print("RV follow: tv center=", Play.window.get_center(), " gm center=", view.get_center(), " tv rect=", Play.window.view_rect(), " gm rect=", view.get_view_rect())
	# --- free
	Play.set_tv_mode("free")
	Play.set_tv_zoom(0.8)
	Play.send_tv_view(Vector2(500, 600), false)
	await _frames(5)
	print("RV free: zoom=", Play.window.get_zoom(), " center=", Play.window.get_center(), " mode=", Play.tv["mode"])
	# --- rotation
	Play.set_tv_mode("fit")
	Play.set_tv_option("show_banner", true)
	for deg in [0, 90, 180, 270]:
		Play.set_tv_rotation(deg)
		var img := await shot("v_rot%d" % deg)
		print("RV rot ", deg, ": logical=", Play.window.logical_size(), " zoom=", Play.window.get_zoom(), " pc=", pxr(img, Vector2(515, 615)), " floorTL=", pxr(img, Vector2(125, 125)), " outside=", pxr(img, Vector2(-30, 600)), " tv_rect=", Play.tv_view_rect())
	Play.show_handout({"id": "h1", "title": "Letter", "text": "# Dear heroes\n\nThis is a **secret** letter."}, 0.0)
	await shot("v_rot270_handout")
	Play.set_tv_rotation(0)
	await shot("v_rot0_handout")
	Play.clear_handout()
	# --- handout auto close
	Play.show_handout({"id": "h2", "title": "Timed", "text": "Timed"}, 1.0)
	await _frames(5)
	print("RV handout timed visible=", Play.window.is_handout_visible())
	await get_tree().create_timer(1.4).timeout
	print("RV handout after 1.4 s visible=", Play.window.is_handout_visible(), " current=", Play.current_handout())
	# --- freeze
	var a := await shot("v_freeze_a")
	Play.set_freeze(true)
	await _frames(3)
	view.move_token("pc", Vector2(1500, 300))
	Play.fog_reveal_all()
	var b := await shot("v_freeze_b")
	print("RV freeze: player texture after token move + reveal all: ", diff(a, b))
	Play.set_freeze(false)
	var c := await shot("v_freeze_c")
	print("RV unfreeze: ", diff(a, c))
	# --- blackout / ready
	Play.set_blackout(true, "")
	var img2 := await shot("v_blackout")
	print("RV blackout max=", _maxall(img2))
	Play.set_blackout(false)
	Play.set_ready_screen(true)
	img2 = await shot("v_ready")
	print("RV ready: floor pixel=", pxr(img2, Vector2(125, 125)), " pc=", pxr(img2, Vector2(1515, 315)))
	Play.set_ready_screen(false)
	# --- calibration
	Play.set_calibration_screen(true)
	await shot("v_calib")
	Play.set_calibration_screen(false)
	# --- initiative strip
	Play.add_party_to_initiative()
	var ini := Play.initiative
	print("RV initiative methods: ", ini.has_method("add_manual"), ini.has_method("add"), ini.has_method("add_combatant"))
	Play.spawn_entry({"id": "e1", "name": "Ogre", "count": 2, "hp": 59, "ac": 11, "creature_id": ""}, true, true, Vector2(1500, 700), false)
	Play.spawn_entry({"id": "e2", "name": "Assassin", "count": 1, "hp": 78, "ac": 15, "creature_id": ""}, true, true, Vector2(300, 300), true)
	Play.set_tv_option("show_initiative", true)
	Play.initiative.start()
	await shot("v_initiative")
	print("RV public_order: ", Play.initiative.public_order())


func _maxall(img: Image) -> int:
	var m := 0
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			m = maxi(m, maxi(c.r8, maxi(c.g8, c.b8)))
	return m


## run 1: explore + save, then quit. run 2 (same WS, {"phase":2}): start again and check.
func case_persist() -> void:
	if int(args.get("phase", 1)) == 1:
		await start(build_doc(), 1)
		Play.toggle_door("door")
		view.move_token("pc", Vector2(1300, 600))
		await _frames(6)
		view.move_token("pc", Vector2(500, 600))
		await _frames(6)
		Play.toggle_door("door")
		view.fog_reveal_rect(Rect2(100, 100, 200, 200))
		Play.set_fog_mode("both")
		var img := await shot("p1")
		report("phase1", img, PTS)
		# no explicit save: rely on what the app does on quit (autosave timers / _exit_tree)
		print("RV phase1 unsaved=", Play.has_unsaved_changes(), " fog pending=", view.fog.is_pending())
		if bool(args.get("wait", false)):
			await get_tree().create_timer(6.0).timeout
		print("RV fog.png exists before quit: ", FileAccess.file_exists(Play.fog_path()))
	else:
		var scs: Array = []
		for c in Campaigns.list_campaigns():
			for s in Campaigns.list_sessions(str(c["id"])):
				scs.append_array(Campaigns.list_scenes(str(c["id"]), str(s["id"])))
		print("RV phase2 scenes=", scs.size())
		if not MapAssets.exists(FLOOR):
			MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(floor_image(2000, 1200)))
		Play.start_scene(scs[0])
		await _frames(10)
		view = Play.get_view()
		print("RV phase2 fog.png exists: ", FileAccess.file_exists(Play.fog_path()), " state exists: ", FileAccess.file_exists(Play.state_path()))
		Play.open_player_preview(Vector2i(1280, 720))
		Play.set_tv_mode("fit")
		var img := await shot("p2")
		report("phase2 (expect right_floor dimmed 35,57,41; manual rect clear)", img, PTS)
		print("RV phase2 manual rect in=", px(img, Vector2(175, 175)), " is_revealed=", view.fog.is_revealed(Vector2(175, 175)), " door=", view.get_door_state("door"))


func case_robust() -> void:
	# scene without map
	var c := Campaigns.create_campaign("R")
	var se := Campaigns.create_session(str(c["id"]), "S")
	var s0 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "No map")
	Play.start_scene(s0)
	await _frames(8)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.open_player_preview(Vector2i(800, 600))   # twice
	await _frames(6)
	var n := 0
	for ch in Play.get_children():
		if ch is PlayWindow:
			n += 1
	print("RV nomap: windows=", n, " has_map=", Play.has_map(), " window.has_map=", Play.window.has_map())
	var img: Image = Play.window.get_texture().get_image()
	img.save_png(OUT + "r_nomap_player.png")
	Play.fog_reveal_all(); Play.fog_reset(); Play.set_tv_mode("fit"); Play.send_tv_view(Vector2(5, 5)); Play.place_party_marker(Vector2(1, 1)); Play.ping(Vector2.ZERO); Play.set_freeze(true); Play.set_freeze(false)
	# scene whose map vanished
	var item: Dictionary = Library.create_item("map", "Gone map", {"doc": build_doc()})
	var s1 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Vanished")
	s1["map_id"] = str(item["id"])
	Campaigns.save_scene(s1)
	Play.switch_scene(s1)
	await _frames(8)
	view.move_token("pc", Vector2(600, 600))
	Play.save_now()
	Play.stop()
	await _frames(4)
	if Library.has_method("delete_item"):
		Library.delete_item(str(item["id"]))
	elif Library.has_method("remove_item"):
		Library.remove_item(str(item["id"]))
	await _frames(4)
	print("RV map item still exists: ", Library.has_item(str(item["id"])))
	Play.start_scene(s1)
	await _frames(8)
	print("RV vanished: running=", Play.is_running(), " has_map=", Play.has_map(), " window.has_map=", Play.window.has_map())
	img = Play.window.get_texture().get_image()
	img.save_png(OUT + "r_vanished_player.png")
	# OS close
	Play.window.close_requested.emit()
	await _frames(4)
	print("RV after OS close: open=", Play.is_player_window_open())
	Play.open_player_preview(Vector2i(1280, 720))
	await _frames(4)
	print("RV reopen: open=", Play.is_player_window_open())
	Play.close_player_window()
	# display index out of range
	App.set_setting("play_screen", 7)
	print("RV screen 7: chosen=", Play.chosen_screen(), " count=", Play.screen_count(), " mode=", Play.window_mode())
	App.set_setting("play_window_mode", "window")
	Play.open_player_window()
	await _frames(6)
	print("RV open with bad index: open=", Play.is_player_window_open(), " size=", Play.window.size if Play.window != null else Vector2i.ZERO)
	Play.close_player_window()
	Play.stop()
	await _frames(4)


func case_big() -> void:
	var W := 8000
	var H := 6000
	var t0 := Time.get_ticks_msec()
	MapAssets.register_texture("review-tv-big", ImageTexture.create_from_image(floor_image(W, H)))
	print("RV big: image gen+upload ms=", Time.get_ticks_msec() - t0)
	var doc := Model.map("Big", W, H)
	var im := Model.map_image("review-tv-big")
	doc["images"].append(im)
	# 30x22 rooms grid of walls with gaps -> ~2600 segments
	var k := 0
	for gx in range(0, W + 1, 400):
		for gy in range(0, H, 400):
			_wall(doc, "solid", [[gx, gy], [gx, gy + 300]], "v%d" % k)
			k += 1
	for gy in range(0, H + 1, 400):
		for gx in range(0, W, 400):
			_wall(doc, "solid", [[gx, gy], [gx + 300, gy]], "h%d" % k)
			k += 1
	print("RV big: walls=", k)
	for i in 5:
		_token(doc, "pc%d" % i, "PC%d" % i, "pc", [3800 + i * 120, 3000], "#ffffff")
	d = seed_data(doc, 1)
	t0 = Time.get_ticks_msec()
	Play.start_scene(d["scenes"][0])
	await _frames(10)
	print("RV big: start_scene+10 frames ms=", Time.get_ticks_msec() - t0)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.set_tv_mode("fit")
	await _frames(10)
	print("RV big: map size=", view.get_map_size(), " mask=", view.fog.mask_size(), " scale=", view.fog._scale, " grid=", view.fog._gw, "x", view.fog._gh)
	# token drag: recompute per move
	var worst := 0.0
	var total := 0.0
	for i in 40:
		var t1 := Time.get_ticks_usec()
		view.move_token("pc0", Vector2(3800 + i * 37, 3000 + i * 23))
		view.flush_updates()
		var ms := (Time.get_ticks_usec() - t1) / 1000.0
		worst = maxf(worst, ms)
		total += ms
		await get_tree().process_frame
	print("RV big: move_token+flush (1 of 5 PCs moving) avg ms=", total / 40.0, " worst=", worst, " recomputed=", view.vision.last_recomputed)
	# frame time while moving
	var f0 := Time.get_ticks_msec()
	for i in 60:
		view.move_token("pc1", Vector2(4000 + i * 20, 3300))
		await get_tree().process_frame
	print("RV big: 60 frames with a moving token ms/frame=", (Time.get_ticks_msec() - f0) / 60.0)
	f0 = Time.get_ticks_msec()
	for i in 60:
		await get_tree().process_frame
	print("RV big: 60 idle frames ms/frame=", (Time.get_ticks_msec() - f0) / 60.0)
	var img := await shot("big")
	print("RV big: map corner px TL=", px(img, Vector2(20, 20)), " BR=", px(img, Vector2(7980, 5980)), " near pc=", px(img, Vector2(3975, 3125)))
	# borders: reveal all, check the last map pixels and just outside
	Play.fog_reveal_all()
	img = await shot("big_all")
	print("RV big reveal all: TL=", px(img, Vector2(20, 20)), " BR=", px(img, Vector2(7980, 5980)), " out_left=", px(img, Vector2(-40, 3000)), " out_right=", px(img, Vector2(8040, 3000)))
	t0 = Time.get_ticks_msec()
	Play.save_now()
	print("RV big: save_now ms=", Time.get_ticks_msec() - t0, " fog.png bytes=", FileAccess.get_file_as_bytes(Play.fog_path()).size())


func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		a += p[i].cross(p[(i + 1) % p.size()])
	return absf(a) * 0.5


func case_degenerate() -> void:
	var bounds := Rect2(0, 0, 2000, 1200)
	# c: collinear chain of walls x=1000 (touching endpoints), many origins, look exactly through each junction
	var walls: Array = []
	var dd := {"walls": walls}
	for y in range(0, 1200, 100):
		_wall(dd, "solid", [[1000, y], [1000, y + 100]], "c%d" % y)
	var segs := MapGeo.wall_segments(walls, "sight", 100.0)
	var leaks := 0
	var worst_area := 0.0
	var n := 0
	for oy in range(5, 1200, 7):
		for ox in [200.0, 500.0, 999.0, 999.9]:
			var o := Vector2(ox, oy)
			var poly := MapGeo.visibility_polygon(o, segs, 0.0, bounds)
			n += 1
			var right := 0.0
			for part in Geometry2D.intersect_polygons(poly, PackedVector2Array([Vector2(1002, -40), Vector2(2040, -40), Vector2(2040, 1240), Vector2(1002, 1240)])):
				right += _area(part)
			worst_area = maxf(worst_area, right)
			if right > 1.0:
				leaks += 1
	print("RV degenerate c (collinear chain): origins=", n, " leaks behind wall=", leaks, " worst leaked area px2=", worst_area)
	# origin exactly on junctions / on the wall line
	for o: Vector2 in [Vector2(1000, 600), Vector2(1000, 650), Vector2(1000, 0), Vector2(1000, 1200), Vector2(1000.0001, 600)]:
		var poly := MapGeo.visibility_polygon(o, segs, 0.0, bounds)
		var l := 0.0
		var r := 0.0
		for part in Geometry2D.intersect_polygons(poly, PackedVector2Array([Vector2(-40, -40), Vector2(998, -40), Vector2(998, 1240), Vector2(-40, 1240)])):
			l += _area(part)
		for part in Geometry2D.intersect_polygons(poly, PackedVector2Array([Vector2(1002, -40), Vector2(2040, -40), Vector2(2040, 1240), Vector2(1002, 1240)])):
			r += _area(part)
		print("RV degenerate origin ON wall ", o, ": pts=", poly.size(), " left area=", int(l), " right area=", int(r), " (half map = 1200000)")
	# closed room, origin on vertex / inside / wall looking along
	walls.clear()
	var room := _wall(dd, "solid", [[400, 400], [800, 400], [800, 800], [400, 800]], "room")
	room["closed"] = true
	_wall(dd, "solid", [[900, 600], [1200, 600]], "along")
	segs = MapGeo.wall_segments(walls, "sight", 100.0)
	for o: Vector2 in [Vector2(600, 600), Vector2(400, 400), Vector2(400, 600), Vector2(850, 600), Vector2(600, 400)]:
		var poly := MapGeo.visibility_polygon(o, segs, 0.0, bounds)
		var inside := 0.0
		for part in Geometry2D.intersect_polygons(poly, PackedVector2Array([Vector2(402, 402), Vector2(798, 402), Vector2(798, 798), Vector2(402, 798)])):
			inside += _area(part)
		print("RV degenerate room origin ", o, ": pts=", poly.size(), " total area=", int(_area(poly)), " inside-room area=", int(inside), " (room=156816) triangulates=", not Geometry2D.triangulate_polygon(poly).is_empty())
	# zero-length + duplicate walls + range
	walls.clear()
	_wall(dd, "solid", [[500, 500], [500, 500]], "zero")
	_wall(dd, "solid", [[700, 300], [700, 900]], "dupA")
	_wall(dd, "solid", [[700, 300], [700, 900]], "dupB")
	_wall(dd, "solid", [[700, 900], [700, 300]], "dupC")
	segs = MapGeo.wall_segments(walls, "sight", 100.0)
	var p2 := MapGeo.visibility_polygon(Vector2(500, 500), segs, 300.0, bounds)
	print("RV degenerate dup walls + range 300: pts=", p2.size(), " area=", int(_area(p2)), " behind dup visible=", Geometry2D.is_point_in_polygon(Vector2(750, 500), p2))
	# origin outside the map
	p2 = MapGeo.visibility_polygon(Vector2(-200, -200), segs, 0.0, bounds)
	print("RV degenerate origin outside map: pts=", p2.size(), " area=", int(_area(p2)))
	# live: token ON the wall of the real map, on a vertex, map border; map resize keeps explored
	await start(build_doc(), 1)
	for o: Vector2 in [Vector2(1000, 300), Vector2(1000, 550), Vector2(0, 0), Vector2(2000, 1200), Vector2(2500, 600)]:
		view.move_token("pc", o)
		Play.fog_reset()
		var img := await shot("deg_%d_%d" % [int(o.x), int(o.y)])
		print("RV live pc at ", o, ": polys=", view.get_visible_polygons().size(), " left=", px(img, Vector2(125, 625)), " right=", px(img, Vector2(1725, 625)), " max_right=", maxv(img, Rect2(1030, 0, 970, 1200)), " max_left=", maxv(img, Rect2(0, 0, 970, 1200)))
	# map resize: explored must stay where it was
	view.move_token("pc", Vector2(500, 600))
	Play.fog_reset()
	view.fog_reveal_rect(Rect2(1400, 200, 300, 300))
	await _frames(6)
	var doc := view.get_map()
	doc["size"] = [3000, 1800]
	view.update_size()
	Play.set_tv_mode("free")
	Play.set_tv_mode("fit")
	var img2 := await shot("deg_resized")
	print("RV resize 2000x1200 -> 3000x1800: mask=", view.fog.mask_size(), " manual rect in=", px(img2, Vector2(1525, 325)), " is_revealed=", view.fog.is_revealed(Vector2(1525, 325)), " new area=", px(img2, Vector2(2500, 1500)), " is_revealed(new)=", view.fog.is_revealed(Vector2(2500, 1500)), " left explored=", px(img2, Vector2(125, 625)))


func case_video() -> void:
	AudioServer.set_bus_mute(0, true)
	Library.import_paths(PackedStringArray(["/tmp/dmc-review-tv/in/bright_16x9.mp4"]), {})
	await _frames(2)
	await Library.wait_idle()
	await _frames(2)
	var ids: Array = Library.query_ids({"kind": "video"})
	print("RV video items: ", ids.size(), " result=", Library.last_import_result())
	if ids.is_empty():
		return
	var c := Campaigns.create_campaign("V")
	var se := Campaigns.create_session(str(c["id"]), "S")
	var s0 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Video scene")
	s0["map_id"] = str(ids[0])
	Campaigns.save_scene(s0)
	Play.start_scene(s0)
	await _frames(10)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.set_tv_mode("fit")
	await _frames(20)
	var ms := view.get_map_size()
	print("RV video map size=", ms, " tokens=", Play.tokens().size(), " fog mode=", view.fog.mode, " enabled=", view.fog.enabled, " playing=", view.is_video_playing())
	var img := await shot("vid1_unexplored")
	print("RV video unexplored: max whole window=", _maxall(img))
	view.fog_reveal_rect(Rect2(ms.x * 0.25, ms.y * 0.25, ms.x * 0.25, ms.y * 0.25))
	img = await shot("vid2_rect")
	var inside := Rect2(ms.x * 0.27, ms.y * 0.27, ms.x * 0.21, ms.y * 0.21)
	print("RV video rect revealed: max inside=", maxv(img, inside), " max right half=", maxv(img, Rect2(ms.x * 0.53, 0, ms.x * 0.47, ms.y)), " max below=", maxv(img, Rect2(0, ms.y * 0.53, ms.x, ms.y * 0.47)))
	await _frames(20)
	var img_b := await shot("vid3_later")
	print("RV video advances on player texture: ", diff(img, img_b), "  max right half later=", maxv(img_b, Rect2(ms.x * 0.53, 0, ms.x * 0.47, ms.y)))
	# party marker -> explored/dim state on video
	Play.place_party_marker(ms * 0.75)
	await _frames(6)
	Play.place_party_marker(Vector2(ms.x * 0.1, ms.y * 0.9))
	Play.set_fog_mode("vision")
	img = await shot("vid4_explored")
	print("RV video explored (all seen once, mode vision, no walls): px centre=", px(img, ms * 0.5))
	# GM leaves the play view: does the TV keep playing?
	App.navigate("notes", {})
	await _frames(20)
	var a := await shot("vid5_away_a")
	await _frames(20)
	var b := await shot("vid5_away_b")
	print("RV video while GM is in Notes: playing=", view.is_video_playing(), " player texture changes: ", diff(a, b))


## after `persist` phase 1 (same WS): the GM enlarges the map in the editor (canvas 2000 -> 4000 wide), then plays again
func case_resized() -> void:
	var scs: Array = []
	for c in Campaigns.list_campaigns():
		for s in Campaigns.list_sessions(str(c["id"])):
			scs.append_array(Campaigns.list_scenes(str(c["id"]), str(s["id"])))
	if not MapAssets.exists(FLOOR):
		MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(floor_image(2000, 1200)))
	var mid := str(scs[0]["map_id"])
	var doc: Dictionary = Library.load_doc(mid).duplicate(true)
	doc["size"] = [4000, 1200]
	var extra := Model.map_image(FLOOR)
	extra["pos"] = [2000, 0]
	doc["images"].append(extra)
	Library.save_doc(mid, doc)
	await _frames(3)
	Play.start_scene(scs[0])
	await _frames(10)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.set_tv_mode("fit")
	var img := await shot("resized")
	print("RV resized map ", view.get_map_size(), ": old explored right room (1725,625)=", px(img, Vector2(1725, 625)), "  NEW never-seen area (3000,625)=", px(img, Vector2(3000, 625)), " (3700,300)=", px(img, Vector2(3700, 300)), "  old manual rect centre (200,200) revealed=", view.fog.is_revealed(Vector2(200, 200)), " stretched (500,200) revealed=", view.fog.is_revealed(Vector2(500, 200)))
