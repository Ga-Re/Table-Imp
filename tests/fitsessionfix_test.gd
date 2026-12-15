extends Node
## wave 11 (KEY fitsession-fix): regression tests for the review findings of step "fitsession"
## (docs/reports/fix-input/w11-fitsession.md → docs/reports/wave11-fitsession-fix.md).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitsessionfix_test.gd
## 1 ⌘Z / Back after a grid-type change: session, the host's map grid and the chooser agree; record type = map type
## 2 grid-type change in SIZE / REFINE starts again at OFFSET: the pivot is the picture point under the crosshair
## 3 Esc during a drag after a ⌘ toggle restores the PRESS pose and drops the drag's history entry (OFFSET / SIZE)
## 4 Space + left drag pans the view during a session (real viewport input), a plain drag still moves the picture
## 5 an aborted Refine pull restores aspect_lock
## 6 nudge / pinch undo merging ends at step changes and other entries; separate pinch gestures = separate entries
## 7 ⌘⇧Z / ⌘Y are consumed inside the session
## 8 the Refine hint names hexes / diamonds / crossings per grid type (EN + DE)
## 9 bar: options are row-3 siblings centred on the row; visible unchecked box
## 10 result().pose / live preview are fit "free" once changed; Cancel / no change keep the original fit

var failures := 0
var checks := 0
const G := 100.0
const NAT := Vector2(1600, 1200)


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func grid_of(t: String) -> Dictionary:
	var g := Model.grid()
	g["type"] = t
	g["px"] = G
	g["offset"] = [0.0, 0.0]
	return g


func mk(t: String, rot: float = 0.0) -> MapFitSession:
	var rec := MapFit.make(MapFit.scene_type_for(t, MapProps.quarter(rot)), Vector2(80, 92), Vector2(23, 31))
	var img := Model.map_image("pic")
	img["rotation"] = rot
	MapFit.set_factor(img, MapFit.factor_for(rec, G, MapProps.quarter(rot)) * 0.93)
	img["pos"] = [300.0, 200.0]
	var s := MapFitSession.new()
	s.begin({"kind": "image", "id": "pic"}, img, NAT, grid_of(t), {"view_rect": Rect2(-5000, -5000, 20000, 20000), "px": 1.0})
	return s


func key(code: int, cmd := false, shift := false) -> InputEventKey:
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = code
	k.physical_keycode = code
	k.meta_pressed = cmd and OS.get_name() == "macOS"
	k.ctrl_pressed = cmd and OS.get_name() != "macOS"
	k.shift_pressed = shift
	return k


func new_host(t: String = "square") -> Control:
	var h: Control = load("res://tests/fitsession_host.gd").new()
	h.set_anchors_preset(Control.PRESET_TOP_LEFT)
	h.size = Vector2(1400, 900)
	add_child(h)
	h.setup_map(t, {"ppc": Vector2(80, 92), "anchor": Vector2(23, 31)})
	await frames(3)
	h.frame_picture()
	await frames(2)
	return h


func chooser(h: Control) -> String:
	return str(UI.option_value(h.host.bar._type))


func run() -> void:
	await test_grid_undo()
	test_grid_in_size()
	test_abort_after_toggle()
	await test_space_pan()
	test_coalesce()
	test_redo_keys()
	test_refine_hint()
	await test_bar()
	test_fit_free()
	print("fitsessionfix_test: %d checks" % checks)


# ================================================================ 1

func test_grid_undo() -> void:
	var h: Control = await new_host("square")
	var view: MapView = h.view
	var s: MapFitSession = h.start()
	await frames(1)
	var restored: Array = []
	s.grid_restored.connect(func(g: Dictionary) -> void: restored.append(str(g.get("type"))))
	h.host.bar.grid_type_chosen.emit("hex_h")
	await frames(1)
	check(s.scene_type() == "hex_h" and str(view.get_grid()["type"]) == "hex_h" and chooser(h) == "hex_h",
		"1 choosing Hex (rows): session %s / map %s / chooser %s" % [s.scene_type(), str(view.get_grid()["type"]), chooser(h)])
	check(h.host.handle_key(key(KEY_Z, true)), "1 ⌘Z consumed")
	await frames(1)
	check(s.scene_type() == "square", "1 ⌘Z: session grid square again (%s)" % s.scene_type())
	check(str(view.get_grid()["type"]) == "square", "1 ⌘Z: the map's grid follows (%s)" % str(view.get_grid()["type"]))
	check(chooser(h) == "square", "1 ⌘Z: the chooser follows (%s)" % chooser(h))
	check(restored == ["square"], "1 grid_restored emitted once with the old grid (%s)" % str(restored))
	check(h.host._helper_key == var_to_str(s.grid), "1 helper grid redrawn for the restored grid")
	check(s.history_size() == 0, "1 the restoring set_grid call pushed nothing (%d)" % s.history_size())
	# hex again, Next, Back: the step entry after the change keeps hex
	h.host.bar.grid_type_chosen.emit("hex_h")
	s.next()
	check(s.back() and s.step == MapFitSession.OFFSET and s.scene_type() == "hex_h" and str(view.get_grid()["type"]) == "hex_h",
		"1 Back after a grid change keeps the new grid (session %s, map %s)" % [s.scene_type(), str(view.get_grid()["type"])])
	# Next again, Done: the record's type is the map's
	s.next()
	s.done()
	await frames(2)
	var res: Dictionary = h.results[h.results.size() - 1][1]
	var rec: Dictionary = res["record"]
	check(str(rec.get("grid_type")) == str(view.get_grid()["type"]), "1 Done: record grid_type %s = map grid %s" % [str(rec.get("grid_type")), str(view.get_grid()["type"])])
	# ⌘Z after hex chosen in SIZE: back to SIZE with square, map and chooser too; Back then works
	var s2: MapFitSession = h.start()
	await frames(1)
	if str(view.get_grid()["type"]) != "square":
		h.host.bar.grid_type_chosen.emit("square")
		s2._hist.clear()
	s2.next()
	h.host.bar.grid_type_chosen.emit("iso")
	await frames(1)
	check(s2.step == MapFitSession.OFFSET and chooser(h) == "iso", "1 grid change in SIZE → OFFSET (step %d, chooser %s)" % [s2.step, chooser(h)])
	s2.next()
	s2.step_back()
	s2.step_back()
	await frames(1)
	check(s2.step == MapFitSession.SIZE and s2.scene_type() == "square" and str(view.get_grid()["type"]) == "square" and chooser(h) == "square",
		"1 ⌘Z ×2 → SIZE with the old grid everywhere (step %d, session %s, map %s, chooser %s)" % [s2.step, s2.scene_type(), str(view.get_grid()["type"]), chooser(h)])
	check(s2.back() and s2.step == MapFitSession.OFFSET, "1 Back works after that ⌘Z sequence (step %d)" % s2.step)
	s2.cancel()
	await frames(2)
	h.queue_free()
	await frames(2)


# ================================================================ 2

func test_grid_in_size() -> void:
	for from_step: int in [MapFitSession.SIZE, MapFitSession.REFINE]:
		for t: String in ["hex_h", "iso"]:
			var s := mk("square")
			s.go_to(from_step)
			s.magnify(1.04)
			var h0 := s.history_size()
			s.set_grid(grid_of(t))
			var tag := "2 %s → %s:" % [MapFitSession.STEP_KEYS[from_step], t]
			check(s.step == MapFitSession.OFFSET, "%s back at OFFSET (step %d)" % [tag, s.step])
			check(s.history_size() == h0 + 1, "%s one history entry" % tag)
			check(s.crosshair.distance_to(MapGeo.lattice_node(s.crosshair, s.grid)) < 0.001, "%s crosshair on a node of the new grid" % tag)
			check((s.xform() * s.anchor_local).distance_to(s.crosshair) < 0.01, "%s pivot = picture point under the crosshair" % tag)
			check(not s.handle_node.is_finite() and not s.two_mode, "%s no stale handle / two mode" % tag)
			s.next()
			s.magnify(1.1)
			check((s.xform() * s.anchor_local).distance_to(s.crosshair) < 0.01, "%s a pinch scales about the crosshair (%.3f)" % [tag, (s.xform() * s.anchor_local).distance_to(s.crosshair)])
			var rec: Dictionary = s.result()["record"]
			var node := MapFit.record_node(rec, s.anchor_local)
			check(node.distance_to(s.anchor_local) < 0.01, "%s record anchored at the crosshair point" % tag)
			s.step_back()   # pinch
			s.step_back()   # next
			s.step_back()   # set_grid
			check(s.step == from_step and s.scene_type() == "square", "%s ⌘Z → %s with the square grid (step %d, %s)" % [tag, MapFitSession.STEP_KEYS[from_step], s.step, s.scene_type()])
	# the same grid again is no change
	var s3 := mk("square")
	var h3 := s3.history_size()
	s3.set_grid(grid_of("square"))
	check(s3.history_size() == h3, "2 the same grid again: no history entry")


# ================================================================ 3 + 5

func test_abort_after_toggle() -> void:
	# OFFSET (probe A)
	var s := mk("square")
	var start_pos := Store.v2(s.pose["pos"])
	var h0 := s.history_size()
	s.press(Vector2(1000, 800), {"cmd": false})
	s.motion(Vector2(1100, 800), {"cmd": false})
	s.motion(Vector2(1100, 800), {"cmd": true})
	s.motion(Vector2(1200, 800), {"cmd": true})
	s.key(key(KEY_ESCAPE))
	check(Store.v2(s.pose["pos"]).distance_to(start_pos) < 0.001, "3 OFFSET Esc after ⌘ toggle: start pose back (%s, start %s)" % [str(Store.v2(s.pose["pos"])), str(start_pos)])
	check(s.history_size() == h0 and s.active(), "3 OFFSET: drag entry removed, session still running (%d → %d)" % [h0, s.history_size()])
	# toggle ⌘ off again mid-drag (fine → coarse)
	s.press(Vector2(1000, 800), {"cmd": true})
	s.motion(Vector2(1100, 800), {"cmd": true})
	s.motion(Vector2(1100, 800), {"cmd": false})
	s.motion(Vector2(1150, 800), {"cmd": false})
	s.key(key(KEY_ESCAPE))
	check(Store.v2(s.pose["pos"]).distance_to(start_pos) < 0.001, "3 OFFSET Esc after ⌘ release: start pose back")
	# a finished drag with a toggle stays one entry and ⌘Z restores the press pose
	s.press(Vector2(1000, 800))
	s.motion(Vector2(1100, 800))
	s.motion(Vector2(1100, 800), {"cmd": true})
	s.motion(Vector2(1200, 800), {"cmd": true})
	s.release(Vector2(1200, 800), {"cmd": true})
	check(s.history_size() == h0 + 1, "3 drag with a toggle = one entry")
	s.step_back()
	check(Store.v2(s.pose["pos"]).distance_to(start_pos) < 0.001, "3 ⌘Z after that drag → press pose")
	# SIZE
	s = mk("square")
	s.next()
	var f0 := MapProps.factor(s.pose)
	var c := s.crosshair
	s.press(c + Vector2(300, 0))
	s.motion(c + Vector2(360, 0))
	s.motion(c + Vector2(360, 0), {"cmd": true})
	s.motion(c + Vector2(400, 0), {"cmd": true})
	s.key(key(KEY_ESCAPE))
	check(MapProps.factor(s.pose).distance_to(f0) < 0.0000001, "3 SIZE Esc after ⌘ toggle: start factor back")
	# 5: REFINE pull, Esc → aspect lock back (probe C), also after a ⌘ toggle
	for toggle: bool in [false, true]:
		s = mk("square")
		s.next()
		s.next()
		var lock0 := s.aspect_lock
		var pose0 := s.pose.duplicate(true)
		var hs := s.history_size()
		var hm := s.handle_map()
		s.press(hm)
		s.motion(hm + Vector2(15, 9))
		if toggle:
			s.motion(hm + Vector2(15, 9), {"cmd": true})
			s.motion(hm + Vector2(30, 19), {"cmd": true})
		check(not s.aspect_lock, "5 the pull cleared aspect lock (toggle %s)" % str(toggle))
		s.key(key(KEY_ESCAPE))
		check(s.aspect_lock == lock0, "5 Esc restores aspect_lock %s (toggle %s, got %s)" % [str(lock0), str(toggle), str(s.aspect_lock)])
		check(var_to_str(s.pose) == var_to_str(pose0) and s.history_size() == hs, "5 Esc restores the pose and drops the entry (toggle %s)" % str(toggle))
		check(bool(s.result()["record"].get("aspect_lock", false)) == lock0, "5 record.aspect_lock after the aborted pull = %s" % str(lock0))


# ================================================================ 4

func test_space_pan() -> void:
	var h: Control = await new_host("square")
	var view: MapView = h.view
	var img_id := str(h.img["id"])
	var s: MapFitSession = h.start()
	await frames(2)
	var vp := get_viewport()
	var p0 := view.get_global_rect().get_center() + Vector2(40, 30)
	var drag := func(delta: Vector2) -> void:
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = true
		mb.position = p0
		mb.global_position = p0
		vp.push_input(mb)
		for i in 3:
			var mm := InputEventMouseMotion.new()
			mm.position = p0 + delta * float(i + 1) / 3.0
			mm.global_position = mm.position
			mm.relative = delta / 3.0
			mm.button_mask = MOUSE_BUTTON_MASK_LEFT
			vp.push_input(mm)
		var mu := InputEventMouseButton.new()
		mu.button_index = MOUSE_BUTTON_LEFT
		mu.pressed = false
		mu.position = p0 + delta
		mu.global_position = mu.position
		vp.push_input(mu)
	var sp := key(KEY_SPACE)
	Input.parse_input_event(sp)
	await frames(1)
	check(Input.is_key_pressed(KEY_SPACE), "4 (setup) Space held")
	var before := Store.v2(view.find_item("image", img_id)["pos"])
	var cam0 := view.get_view_rect()
	drag.call(Vector2(60, 25))
	await frames(2)
	var sp_up := key(KEY_SPACE)
	sp_up.pressed = false
	Input.parse_input_event(sp_up)
	await frames(1)
	var after := Store.v2(view.find_item("image", img_id)["pos"])
	var cam1 := view.get_view_rect()
	check(after.distance_to(before) < 0.001, "4 Space + left drag: the picture stays (moved %s)" % str(after - before))
	check(cam1.position.distance_to(cam0.position) > 1.0, "4 Space + left drag pans the view (moved %s)" % str(cam1.position - cam0.position))
	check(not view.is_panning() and s.history_size() == 0 and s.dragging == "", "4 the pan ended, no session entry")
	# a plain left drag still moves the picture
	drag.call(Vector2(60, 25))
	await frames(2)
	var moved := Store.v2(view.find_item("image", img_id)["pos"])
	check(moved.distance_to(after) > 1.0, "4 a plain left drag moves the picture (%s)" % str(moved - after))
	s.cancel()
	await frames(2)
	h.queue_free()
	await frames(2)


# ================================================================ 6

func test_coalesce() -> void:
	# probe D: Offset nudge → Enter → Size nudge → ⌘Z undoes only the Size nudge
	var s := mk("square")
	s.nudge(Vector2i(1, 0))
	s.key(key(KEY_ENTER))
	var f_before := MapProps.factor(s.pose)
	s.nudge(Vector2i(1, 0))
	check(MapProps.factor(s.pose).distance_to(f_before) > 0.0000001, "6 (setup) the Size nudge scaled")
	s.step_back()
	check(s.step == MapFitSession.SIZE and MapProps.factor(s.pose).distance_to(f_before) < 0.0000001,
		"6 ⌘Z after Offset nudge → Enter → Size nudge: step %d (want SIZE), factor back" % s.step)
	# probe D2: nudge → Two crossings → nudge → ⌘Z = the Two-crossings result
	s = mk("square")
	s.next()
	s.nudge(Vector2i(1, 0))
	s.set_two_mode(true)
	s.press(s.crosshair + Vector2(13, 7))
	s.release(s.crosshair + Vector2(13, 7))
	s.press(s.crosshair + Vector2(313, 207))
	s.release(s.crosshair + Vector2(313, 207))
	var after_two := s.pose.duplicate(true)
	s.nudge(Vector2i(1, 0))
	s.step_back()
	check(var_to_str(s.pose) == var_to_str(after_two), "6 nudge → Two crossings → nudge → ⌘Z: back to the Two-crossings result")
	# a nudge, aspect lock toggled, a nudge = two entries
	s = mk("square")
	s.next()
	var h0 := s.history_size()
	s.nudge(Vector2i(1, 0))
	s.set_aspect_lock(false)
	s.nudge(Vector2i(1, 0))
	check(s.history_size() == h0 + 2, "6 nudge / aspect lock / nudge = 2 entries (%d)" % (s.history_size() - h0))
	# consecutive nudges still merge
	s = mk("square")
	h0 = s.history_size()
	for i in 5:
		s.nudge(Vector2i(0, 1))
	check(s.history_size() == h0 + 1, "6 a run of nudges = one entry")
	# pinch: one gesture = one entry, a pause = a new one, a nudge in between ends it
	s = mk("square")
	s.next()
	h0 = s.history_size()
	s.magnify(1.02)
	s.magnify(1.02)
	check(s.history_size() == h0 + 1, "6 one pinch gesture = one entry")
	s._pinch_ms -= MapFitSession.PINCH_GAP_MS + 50
	var f_mid := MapProps.factor(s.pose)
	s.magnify(1.05)
	check(s.history_size() == h0 + 2, "6 a second pinch gesture = its own entry (%d)" % (s.history_size() - h0))
	s.step_back()
	check(MapProps.factor(s.pose).distance_to(f_mid) < 0.0000001, "6 ⌘Z undoes only the second pinch")
	s.magnify(1.02)
	s.nudge(Vector2i(1, 0))
	s.magnify(1.02)
	check(s.history_size() == h0 + 4, "6 pinch / nudge / pinch = 3 more entries (%d)" % (s.history_size() - h0 - 1))


# ================================================================ 7

func test_redo_keys() -> void:
	var s := mk("square")
	s.nudge(Vector2i(1, 0))
	var hs := s.history_size()
	var pose := var_to_str(s.pose)
	check(s.key(key(KEY_Z, true, true)), "7 ⌘⇧Z consumed")
	check(s.key(key(KEY_Y, true)), "7 ⌘Y consumed")
	check(s.history_size() == hs and var_to_str(s.pose) == pose and s.active(), "7 redo keys change nothing")
	var other := key(KEY_S, true)
	check(not s.key(other), "7 other ⌘ keys still pass (⌘S)")


# ================================================================ 8

func test_refine_hint() -> void:
	var want := {
		"square": "Refine: drag at the handle until the map's own crossing sits on it – X and Y are scaled separately",
		"hex_h": "Refine: drag at the handle until the centre of one of the map's own hexes sits on it – X and Y are scaled separately",
		"hex_v": "Refine: drag at the handle until the centre of one of the map's own hexes sits on it – X and Y are scaled separately",
		"iso": "Refine: drag at the handle until a corner of one of the map's own diamonds sits on it – X and Y are scaled separately",
	}
	var lang := TranslationServer.get_locale()
	for code: String in ["en", "de"]:
		I18n.setup(code)
		for t: String in want:
			var s := mk(t)
			s.go_to(MapFitSession.REFINE)
			var hint := s.hint()
			check(hint.begins_with(I18n.t(want[t])), "8 %s %s Refine hint: %s" % [code, t, hint])
			if code == "de":
				check(I18n.t(want[t]) != want[t], "8 German text for the %s Refine hint" % t)
	I18n.setup("en" if lang.begins_with("en") or lang.is_empty() else lang)


# ================================================================ 9

func test_bar() -> void:
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var bar := MapFitBar.new()
	host.add_child(bar)
	bar.set_options([{"id": "save", "label": "Also save on the picture", "value": false, "tooltip": "Writes the alignment to the library picture (no undo)."}])
	bar.fit_width(1100)
	bar.show_bar(true)
	var s := mk("square")
	s.next()
	bar.sync(s)
	await frames(4)
	var opt := bar.option_box("save")
	var grid_cb := bar.check_box("grid")
	check(opt != null and opt.get_parent() == grid_cb.get_parent(), "9 the option is a row-3 sibling of Show grid")
	var oy := opt.get_global_rect().get_center().y
	var gy := grid_cb.get_global_rect().get_center().y
	if absf(opt.get_global_rect().position.y - grid_cb.get_global_rect().position.y) < grid_cb.size.y:   # same line
		check(absf(oy - gy) <= 1.0, "9 option centred like Show grid (Δy %.1f)" % (oy - gy))
	# checkbox (wave 12): the app theme draws a visible unchecked box everywhere — the bar no longer
	# overrides it per control (tests/checkbox_theme_test.gd covers the icons themselves)
	for cb: CheckBox in [opt, grid_cb, bar.check_box("lock"), bar.check_box("free")]:
		check(not cb.has_theme_icon_override("unchecked") and not cb.has_theme_icon_override("unchecked_disabled"), "9 %s uses the theme's unchecked box" % cb.text)
	var img := UI.svg_image(UI.check_svg("off"), AppTheme.CHECK_PX, AppTheme.CHECK_PX, 18, 18)
	check(img != null and img.get_width() == UI.s(AppTheme.CHECK_PX), "9 theme box icon size = UI.s(18)")
	# composite over the bar surface: the outline must stand out, the inside stays close to the surface
	var surf := AppTheme.SURFACE2
	var edge := img.get_pixel(maxi(1, int(UI.s(AppTheme.CHECK_PX) * 1.75 / 18.0)), img.get_height() / 2)   # on the 1.5-wide rim
	var mid := img.get_pixel(img.get_width() / 2, img.get_height() / 2)
	var on_edge := surf.lerp(Color(edge, 1.0), edge.a)
	var on_mid := surf.lerp(Color(mid, 1.0), mid.a)
	check(on_edge.get_luminance() - surf.get_luminance() > 0.25, "9 outline visible on the bar (Δ luminance %.2f)" % (on_edge.get_luminance() - surf.get_luminance()))
	check(absf(on_mid.get_luminance() - surf.get_luminance()) < 0.1, "9 inside stays dark (Δ %.2f)" % (on_mid.get_luminance() - surf.get_luminance()))
	# options replaced: the old box goes, the row keeps its other controls
	var n0 := grid_cb.get_parent().get_child_count()
	bar.set_options([{"id": "a", "label": "Show grid"}, {"id": "b", "label": "Show grid"}])
	await frames(1)
	check(bar.option_box("save") == null and bar.option_box("a") != null and grid_cb.get_parent().get_child_count() == n0 + 1,
		"9 set_options replaces the host's boxes only (%d → %d children)" % [n0, grid_cb.get_parent().get_child_count()])
	host.queue_free()
	await frames(2)


# ================================================================ 10

func test_fit_free() -> void:
	var seen: Array = []
	var s := mk("square")
	s.pose["fit"] = "image"
	s.base["fit"] = "image"
	s.apply_pose = func(p: Dictionary) -> void: seen.append(str(p.get("fit", "free")))
	s.press(Vector2(1000, 800))
	s.motion(Vector2(1050, 800))
	check(not seen.is_empty() and seen[seen.size() - 1] == "free", "10 live preview of a moved picture is fit free (%s)" % str(seen))
	s.release(Vector2(1050, 800))
	check(str(s.result()["pose"].get("fit")) == "free", "10 result().pose fit free after an OFFSET drag")
	s.step_back()
	check(str(s.pose.get("fit")) == "image", "10 ⌘Z to the start pose: its own fit again")
	s.nudge(Vector2i(1, 0))
	s.cancel()
	check(str(s.pose.get("fit")) == "image" and str(s.result()["pose"].get("fit")) == "image", "10 Cancel keeps the original fit")
	var s2 := mk("square")
	s2.pose["fit"] = "grid"
	s2.base["fit"] = "grid"
	s2.done()
	check(str(s2.result()["pose"].get("fit")) == "grid" and not bool(s2.result()["changed"]), "10 no change: the fit stays")
	var s3 := mk("square")
	s3.pose["fit"] = "stretch"
	s3.base["fit"] = "stretch"
	s3.go_to(MapFitSession.REFINE)
	s3.refine_pair(s3.anchor_local + Vector2(240, 184), s3.crosshair + Vector2(300, 200))
	check(str(s3.result()["pose"].get("fit")) == "free", "10 Refine result is fit free")
	var o := mk("square")
	o.pose.erase("fit")
	o.base.erase("fit")
	o.nudge(Vector2i(1, 0))
	check(not o.result()["pose"].has("fit"), "10 a pose without fit (objects) gets no fit key")
