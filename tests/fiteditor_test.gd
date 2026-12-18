extends Node
## wave 11 (KEY fiteditor): "Align map …" in the map editor (EdFit) — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fiteditor_test.gd
## A  begin → live preview inside ONE held transaction → Done = ONE undo step ("Align map"); stamps (ppc / ppc_y /
##    grid_origin = the record), the own lock lifted during the session and restored; undo / redo exact
## B  Esc / the bar's Cancel / a tool switch roll everything back (no undo step); keys through the REAL input path
##    (Viewport.push_input → MapEditorView._input): arrows nudge, ⌘Z steps back inside the session, Esc cancels; redo ignored
## C  locks: layer / fixed layer / group locks refused with the reason, nothing starts
## D  grid type mismatch (picture record hex_h on a square map): the question offers "Switch the map grid to …"; the switch
##    is part of the session's undo step (Cancel puts the old grid back); unticked = the map grid stays; gridless maps
## E  M8 warning: walls / tokens / regions on the picture + explored fog are counted (outside the picture: not)
## F  "Apply the picture's alignment": the background's grid follows its stored record (one undo step)
## G  ⇧G (show / hide grid) never changes the alignment (pose, stamps, library record); the session swallows it
## H  context menu / outliner / inspector / grid tool: ONE "Align map …" entry, enabled on square, hex and iso; a gridless
##    map without a picture grid type: disabled; the grid tool's picture calibration is gone (M11)
## I  map objects: uniform only (Refine disabled with the reason), one undo step
## J  "Also save on the picture": the record lands on the library item; THIS map is not offered for the M6 update, another
##    map that uses the picture is
## K  M4: a new map from a picture / a new background offers "Align map …" in a banner; its action starts the tool
## L  Two crossings with free rotation: the pose keeps the exact angle, no record / stamps, fit free
## M  another edit during the session ends it as Done first (both are undo steps of their own)
## N  per-level grids: the session aligns against the ACTIVE level's grid
## O  old-format fixture: a wave-10 map (no ppc_y / asset_align_o, asset-sized copy) opens unchanged; Cancel leaves it
##    byte-identical; Done makes an asset-sized copy own-sized
## fiteditor-fix (review findings, docs/reports/wave11-fiteditor-fix.md):
## P  #1 a level edit (Layers tab: elevation; Add level) or any direct hist.commit() / rollback() during a session ends it
##    as Done on ITS level first: the own lock is back, the stamps are written, "Align map" is one complete undo step
## Q  #2 "Create from image" (create_map with a picture) adopts the picture's alignment record (hex_h, iso, per-axis
##    square): grid type, cell, offset and the picture's stamps follow the record, the lattice coincides; legacy unchanged
## R  #3 grid tool "Reset grid" right after an exact alignment keeps the grid on the picture's lattice (all four types ×
##    quarter turns × flip; plus the "image follows grid" branch with per-axis cells at 90°)
## S  #4 image tool "Grid from image" without a known cell size points to "Align map …" (starts it), not the grid tool

var failures := 0
var _n := 0
var _dir := ""
var ed: MapEditorView
var H: GDScript = load("res://tests/fitsession_host.gd")


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func near(a: Vector2, b: Vector2, tol: float = 0.01) -> bool:
	return a.distance_to(b) <= tol


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("fiteditor_test")
	ed = MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	await _test_a_commit()
	await _test_b_cancel_keys()
	await _test_c_locks()
	await _test_d_mismatch()
	await _test_e_warning()
	await _test_f_apply()
	await _test_g_grid_toggle()
	await _test_h_entries()
	await _test_i_object()
	await _test_k_banner()
	await _test_l_free_rotation()
	await _test_m_interrupt()
	await _test_n_levels()
	await _test_o_old_format()
	await _test_p_level_edit()
	await _test_q_create_from_image()
	await _test_r_reset_grid()
	await _test_s_grid_from_image()
	await _test_j_save_on_picture()   # last: it may leave the M6 question open
	ed.queue_free()
	await frames(2)
	print("fiteditor_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

## A picture with a square lattice of 80 × 92 px cells (anchor 23, 31), imported into the library.
func _picture(name: String, type: String = "square", ppc: Vector2 = Vector2(80, 92), size: Vector2i = Vector2i(1000, 800)) -> Dictionary:
	_n += 1
	var im: Image = H.call("make_picture", type, ppc, Vector2(23, 31), size, _n % 2 == 0)
	im.set_pixel(1, 1, Color8(_n % 256, (_n * 7) % 256, 200))   # unique content: the library de-duplicates by hash
	var p := _dir.path_join("%s-%d.png" % [name, _n])
	im.save_png(p)
	return Library.import_file(p, {"category": "map_image"})


## A fresh library map with the picture as its background (grid: square 100 px, offset 0, visible) — editor open.
func _map_with(pic: Dictionary, grid_type: String = "square") -> String:
	_n += 1
	ed.create_map("Fit editor %d" % _n, 12, 10, 100.0)
	await frames(1)
	var bid := ed.map_panel.set_background(str(pic["id"]))
	ed.edit_section("grid", "grid", func() -> void:
		ed.doc["grid"]["type"] = grid_type
		ed.doc["grid"]["px"] = 100.0
		ed.doc["grid"]["offset"] = [0.0, 0.0]
		ed.doc["grid"]["visible"] = true)
	var bg := ed.find("image", bid)
	ed.hist.begin("place")
	ed.hist.touch("image", bid)
	bg["pos"] = [37.0, 21.0]
	bg["scale"] = 1.1
	bg["stretch"] = [1.0, 1.0]
	bg["fit"] = "free"
	ed.view.update_item("image", bid)
	ed.hist.commit()
	ed.view.flush_updates()
	await frames(1)
	return bid


func _item_json(kind: String, id: String) -> String:
	return JSON.stringify(ed.find(kind, id))


func _key(code: Key, cmd := false, shift := false) -> InputEventKey:
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = code
	k.meta_pressed = cmd
	k.shift_pressed = shift
	return k


## A key through the real input path (MapEditorView._input first, then the focused control).
func _push_key(code: Key, cmd := false, shift := false) -> void:
	get_viewport().push_input(_key(code, cmd, shift))
	var up := _key(code, cmd, shift)
	up.pressed = false
	get_viewport().push_input(up)


func _drag(s: MapFitSession, a: Vector2, b: Vector2, mods: Dictionary = {}) -> void:
	s.press(a, mods)
	s.motion(a.lerp(b, 0.5), mods)
	s.motion(b, mods)
	s.release(b, mods)


func _hist_count() -> int:
	return ed.hist.ur.get_history_count()

# ================================================================ A: begin / Done / one undo step

func _test_a_commit() -> void:
	var pic := _picture("A")
	var bid := await _map_with(pic)
	var before := _item_json("image", bid)
	check(bool(ed.find("image", bid).get("locked", false)), "A the background starts locked (map image default)")
	var n0 := _hist_count()
	check(ed.begin_align("image", bid), "A begin_align starts")
	check(ed.fit.running(), "A the session runs")
	check(ed.hist.is_open() and ed.hist.is_held(), "A one held transaction is open")
	check(not bool(ed.find("image", bid).get("locked", true)), "A the own lock is lifted inside the session")
	check(ed.fit.host.bar != null and ed.fit.host.bar.get_parent() == ed.map_host, "A the step bar is on the map host")
	check(ed.fit.host.bar.option_box(EdFit.SAVE_OPTION) != null and not ed.fit.host.bar.option_value(EdFit.SAVE_OPTION), "A “Also save on the picture” offered, default off")
	check(ed.tool.id == "select" and bool(ed.tool.call("hides_selection")), "A the select tool hides its selection outline")
	check(ed.tool.hint() == ed.fit.session.hint(), "A the status hint is the session's")
	var s := ed.fit.session
	# OFFSET: drag the picture by (13, 7) — live in the document
	var p0 := Store.v2(ed.find("image", bid)["pos"])
	_drag(s, Vector2(400, 300), Vector2(413, 307))
	check(near(Store.v2(ed.find("image", bid)["pos"]), p0 + Vector2(13, 7)), "A OFFSET drag moves the picture live (%s)" % str(ed.find("image", bid)["pos"]))
	check(ed.hist.is_open() and _hist_count() == n0, "A no undo step while aligning")
	check(s.next(), "A next → SIZE")
	var f0 := MapProps.factor(ed.find("image", bid))
	s.nudge(Vector2i(1, 0), true)
	check(MapProps.factor(ed.find("image", bid)).x > f0.x, "A SIZE nudge scales")
	check(s.next(), "A next → REFINE")
	var anchor := s.anchor_local
	var lp := anchor + Vector2(4.0 * 80.0, 3.0 * 92.0)
	check(s.refine_pair(lp, s.crosshair + Vector2(400, 300)), "A REFINE pull")
	var fr := MapProps.factor(ed.find("image", bid))
	check(absf(fr.x - 100.0 / 80.0) < 0.001 and absf(fr.y - 100.0 / 92.0) < 0.001, "A REFINE: X and Y decoupled (%s)" % str(fr))
	check(ed.fit.done(), "A Done")
	await frames(1)
	check(not ed.fit.running() and not ed.hist.is_open(), "A the session ended, the transaction is closed")
	check(_hist_count() == n0 + 1, "A exactly ONE undo step (%d → %d)" % [n0, _hist_count()])
	check(ed.hist.undo_name() == I18n.t("Align map"), "A the step is called “Align map” (%s)" % ed.hist.undo_name())
	var it := ed.find("image", bid)
	check(bool(it.get("locked", false)), "A the own lock is back")
	var rec: Dictionary = ed.fit.last_result.get("record", {})
	check(not rec.is_empty(), "A the session produced a record")
	var rp := MapFit.ppc(rec)
	check(absf(Store.f(it.get("ppc")) - rp.x) < 0.001 and absf(Store.f(it.get("ppc_y")) - rp.y) < 0.001, "A ppc / ppc_y stamped from the record (%s / %s vs %s)" % [it.get("ppc"), it.get("ppc_y"), rp])
	check(absf(rp.x - 80.0) < 0.01 and absf(rp.y - 92.0) < 0.01, "A the record's cells are the picture's (%s)" % rp)
	check(near(Store.v2(it.get("grid_origin")), MapFit.offset(rec), 0.001), "A grid_origin = the record's anchor")
	check(str(it.get("fit")) == "free", "A a free picture stays free")
	check(near(MapProps.factor(it), fr, 0.0001), "A the aligned factor is kept on Done")
	var after := _item_json("image", bid)
	ed.undo()
	check(_item_json("image", bid) == before, "A undo restores the picture exactly (lock, pose, no stamps)")
	ed.redo()
	check(_item_json("image", bid) == after, "A redo brings the alignment back")
	check(not MapFit.has_align(Library.get_item(str(pic["id"]))), "A the library picture is untouched (option off)")

# ================================================================ B: cancel paths + real keys

func _test_b_cancel_keys() -> void:
	var pic := _picture("B")
	var bid := await _map_with(pic)
	var before := _item_json("image", bid)
	var grid_before := JSON.stringify(ed.doc["grid"])
	var n0 := _hist_count()
	# Esc through the real input path
	check(ed.begin_align("image", bid), "B start")
	var s := ed.fit.session
	_drag(s, Vector2(300, 300), Vector2(340, 330))
	check(_item_json("image", bid) != before, "B the drag changed the picture")
	get_viewport().gui_release_focus()   # the map view has no focus: keys still reach the session (MapEditorView._input)
	var px := s.px
	var p1 := Store.v2(ed.find("image", bid)["pos"])
	_push_key(KEY_RIGHT)
	check(near(Store.v2(ed.find("image", bid)["pos"]), p1 + Vector2(px, 0), 0.0001), "B → nudges 1 screen px through MapEditorView._input")
	_push_key(KEY_RIGHT, false, true)
	check(near(Store.v2(ed.find("image", bid)["pos"]), p1 + Vector2(11.0 * px, 0), 0.0001), "B ⇧→ nudges 10 px")
	_push_key(KEY_Z, true)
	check(near(Store.v2(ed.find("image", bid)["pos"]), p1, 0.0001) and ed.fit.running(), "B ⌘Z = one step back inside the session (the nudge series)")
	ed.redo()
	check(ed.fit.running() and near(Store.v2(ed.find("image", bid)["pos"]), p1, 0.0001), "B redo is ignored inside the session")
	ed.undo()   # the toolbar / editor ⌘Z goes to the session too
	check(ed.fit.running() and near(Store.v2(ed.find("image", bid)["pos"]), Store.v2(JSON.parse_string(before)["pos"]), 0.0001), "B editor undo steps back to the start pose (session still running)")
	_drag(s, Vector2(300, 300), Vector2(320, 300))
	_push_key(KEY_DELETE)
	check(not ed.find("image", bid).is_empty() and ed.fit.running(), "B Delete is swallowed while aligning")
	_push_key(KEY_W)
	check(ed.tool.id == "select" and ed.fit.running(), "B tool shortcuts are swallowed while aligning")
	_push_key(KEY_ESCAPE)
	await frames(1)
	check(not ed.fit.running(), "B Esc cancels")
	check(_item_json("image", bid) == before, "B Esc restores the picture exactly (incl. the lock)")
	check(JSON.stringify(ed.doc["grid"]) == grid_before and _hist_count() == n0 and not ed.hist.is_open(), "B no undo step after a cancel")
	# the bar's Cancel
	check(ed.begin_align("image", bid), "B start again")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(260, 280))
	ed.fit.host.bar.button("cancel").pressed.emit()
	await frames(1)
	check(not ed.fit.running() and _item_json("image", bid) == before, "B the bar's Cancel restores everything")
	# a tool switch cancels like every editor gesture
	check(ed.begin_align("image", bid), "B start a third time")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(390, 300))
	ed.set_tool("wall")
	await frames(1)
	check(not ed.fit.running() and _item_json("image", bid) == before and _hist_count() == n0, "B a tool switch cancels")
	ed.set_tool("select")

# ================================================================ C: locks

func _test_c_locks() -> void:
	var pic := _picture("C")
	var bid := await _map_with(pic)
	var it := ed.find("image", bid)
	# a locked sub-layer
	var lid := str(it.get("layer", ""))
	var l := ed.layer(lid)
	check(not l.is_empty(), "C the picture is on a sub-layer")
	l["locked"] = true
	var pf := ed.fit.preflight("image", bid)
	check(str(pf["error"]) == I18n.t(EdFit.WHY_SUBLAYER) % str(l.get("name", "")), "C locked sub-layer: refused with the reason (%s)" % pf["error"])
	check(not ed.begin_align("image", bid) and not ed.fit.running(), "C nothing starts on a locked sub-layer")
	l["locked"] = false
	# a locked fixed layer (Maps)
	var frame := MapLayers.item_frame("image", it, ed.doc.get("layers", []))
	MapLayers.set_frame_setting(ed.doc, frame, "locked", true)
	check(str(ed.fit.preflight("image", bid)["error"]) == I18n.t(EdFit.WHY_FRAME) % MapLayers.label(frame), "C locked fixed layer: refused with the reason")
	check(not ed.begin_align("image", bid), "C nothing starts on a locked fixed layer")
	MapLayers.set_frame_setting(ed.doc, frame, "locked", false)
	# a locked group
	var gid := "grp-fit"
	MapLayers.groups_of(ed.doc).append({"id": gid, "name": "G", "visible": true, "locked": true, "collapsed": false})
	it["group"] = gid
	check(str(ed.fit.preflight("image", bid)["error"]) == I18n.t(EdFit.WHY_GROUP), "C locked group: refused with the reason")
	it.erase("group")
	# the own lock alone is fine (lifted inside the session)
	check(bool(it.get("locked", false)) and str(ed.fit.preflight("image", bid)["error"]).is_empty(), "C an own lock is no refusal")

# ================================================================ D: grid type mismatch

func _test_d_mismatch() -> void:
	var pic := _picture("D", "hex_h", Vector2(90, 90))
	check(MapFit.save(str(pic["id"]), MapFit.make("hex_h", Vector2(90, 90), Vector2(10, 12))), "D the picture has a hex record")
	var bid := await _map_with(Library.get_item(str(pic["id"])))
	# set_background placed it on the square grid — the map grid is square again (_map_with)
	check(MapGeo.grid_type(ed.doc["grid"]) == "square", "D the map grid is square")
	var before := _item_json("image", bid)
	var n0 := _hist_count()
	var pf := ed.fit.preflight("image", bid)
	check((pf["mismatch"] as Dictionary).get("picture") == "hex_h" and (pf["mismatch"] as Dictionary).get("map") == "square", "D preflight finds the mismatch (%s)" % str(pf["mismatch"]))
	check(ed.begin_align("image", bid) and not ed.fit.running() and ed.fit.question != null, "D the question opens first")
	check(ed.fit.question_switch != null and ed.fit.question_switch.button_pressed and not ed.fit.question_switch.disabled, "D “Switch the map grid to …” is offered, on by default")
	check(ed.fit.question_switch.text == I18n.t("Switch the map grid to “%s”") % I18n.t("Hex (rows)"), "D the switch names the picture's type (%s)" % ed.fit.question_switch.text)
	check(ed.fit.confirm_question() and ed.fit.running(), "D OK starts the session")
	check(MapGeo.grid_type(ed.doc["grid"]) == "hex_h" and ed.fit.session.scene_type() == "hex_h", "D the map grid switched to hex rows inside the session")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(310, 300))
	ed.fit.cancel()
	await frames(1)
	check(MapGeo.grid_type(ed.doc["grid"]) == "square" and _item_json("image", bid) == before and _hist_count() == n0, "D Cancel puts the old grid back (one transaction)")
	# confirm + Done: one undo step for the switch and the alignment
	ed.begin_align("image", bid)
	ed.fit.confirm_question()
	_drag(ed.fit.session, Vector2(300, 300), Vector2(310, 305))
	ed.fit.done()
	await frames(1)
	check(MapGeo.grid_type(ed.doc["grid"]) == "hex_h" and _hist_count() == n0 + 1, "D Done: switch + alignment = ONE undo step")
	ed.undo()
	check(MapGeo.grid_type(ed.doc["grid"]) == "square" and _item_json("image", bid) == before, "D undo restores the grid type and the picture")
	# unticked: the map grid stays
	ed.begin_align("image", bid)
	ed.fit.question_switch.button_pressed = false
	ed.fit.confirm_question()
	check(ed.fit.running() and MapGeo.grid_type(ed.doc["grid"]) == "square", "D unticked: aligned on the square grid")
	ed.fit.cancel()
	# the bar's grid type chooser switches the map grid inside the session (⌘Z puts it back)
	ed.begin_align("image", bid)
	ed.fit.question_switch.button_pressed = false
	ed.fit.confirm_question()
	ed.fit.host.bar.grid_type_chosen.emit("iso")
	check(MapGeo.grid_type(ed.doc["grid"]) == "iso" and ed.fit.session.scene_type() == "iso", "D the bar's chooser switches the map grid")
	ed.fit.session.step_back()
	check(MapGeo.grid_type(ed.doc["grid"]) == "square", "D ⌘Z puts the map grid back")
	ed.fit.cancel()
	await frames(1)
	# a gridless map: the switch is required; without a picture type nothing starts
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = "none")
	var pf2 := ed.fit.preflight("image", bid)
	check((pf2["mismatch"] as Dictionary).get("map") == "none", "D gridless map + hex picture: switch offered")
	ed.begin_align("image", bid)
	check(ed.fit.question_switch != null and ed.fit.question_switch.disabled and ed.fit.question_switch.button_pressed, "D gridless: the switch is required")
	ed.fit.confirm_question()
	check(ed.fit.running() and MapGeo.grid_type(ed.doc["grid"]) == "hex_h", "D gridless: the map gets the picture's grid type")
	ed.fit.cancel()
	await frames(1)
	check(MapGeo.grid_type(ed.doc["grid"]) == "none", "D gridless: Cancel removes the grid again")
	var plain := _picture("Dplain")
	var bid2 := await _map_with(plain)
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = "none")
	check(str(ed.fit.preflight("image", bid2)["error"]) == I18n.t(EdFit.WHY_GRIDLESS), "D gridless map + unknown picture grid: refused with the reason")

# ================================================================ E: M8 warning

func _test_e_warning() -> void:
	var pic := _picture("E")
	var bid := await _map_with(pic)
	var w := Model.wall()
	w["points"] = [[200.0, 200.0], [600.0, 200.0]]
	var t := Model.token("Aria")
	t["pos"] = [450.0, 450.0]
	var far := Model.token("Far")
	far["pos"] = [5000.0, 5000.0]
	ed.add_items("add", [{"kind": "wall", "item": w}, {"kind": "token", "item": t}, {"kind": "token", "item": far}], false)
	ed.view.flush_updates()
	var warn: Dictionary = ed.fit.preflight("image", bid)["warn"]
	check(int(warn.get("walls", 0)) == 1 and int(warn.get("tokens", 0)) == 1, "E walls / tokens on the picture counted, the far token not (%s)" % str(warn))
	check(not warn.has("fog"), "E no explored fog yet")
	ed.fog_dirty = true
	warn = ed.fit.preflight("image", bid)["warn"]
	check(bool(warn.get("fog", false)), "E explored fog is mentioned")
	ed.fog_dirty = false
	var txt := EdFit.warn_text(warn)
	check(txt.contains(I18n.t("1 wall")) and txt.contains(I18n.t("1 token")) and txt.contains(I18n.t("explored fog")), "E the warning names what does not move (%s)" % txt)
	check(ed.begin_align("image", bid) and ed.fit.question != null and ed.fit.question_switch == null, "E the warning asks first (no grid switch)")
	check(ed.fit.confirm_question() and ed.fit.running(), "E the GM can continue")
	ed.fit.cancel()
	await frames(1)

# ================================================================ F: apply the picture's alignment

func _test_f_apply() -> void:
	var pic := _picture("F")
	var bid := await _map_with(pic)
	var pid := str(pic["id"])
	check(not ed.fit.apply_picture_alignment(), "F refused without a stored record")
	var rec := MapFit.make("square", Vector2(80, 96), Vector2(10, 20), false)
	check(MapFit.save(pid, rec), "F the picture gets a record")
	var before := _item_json("image", bid)
	var grid_before := JSON.stringify(ed.doc["grid"])
	var n0 := _hist_count()
	check(ed.fit.apply_picture_alignment(), "F applied")
	check(_hist_count() == n0 + 1, "F one undo step")
	var bg := ed.find("image", bid)
	var g: Dictionary = ed.doc["grid"]
	var f := MapProps.factor(bg)
	check(absf(f.x - 1.1) < 0.0001, "F the picture keeps its x factor (%s)" % f)
	check(absf(MapGeo.grid_px(g) - 1.1 * 80.0) < 0.01, "F the grid cell = the picture's cell (%s)" % MapGeo.grid_px(g))
	check(absf(f.y - MapGeo.grid_px(g) / 96.0) < 0.0001, "F the y factor follows the record's aspect (%s)" % f)
	check(absf(Store.f(bg["ppc"]) - 80.0) < 0.001 and absf(Store.f(bg["ppc_y"]) - 96.0) < 0.001 and near(Store.v2(bg["grid_origin"]), Vector2(10, 20)), "F stamps")
	var nat := EdMapPanel.natural_size(ed, bg)
	var xf := MapFit.xform(bg, nat)
	var worst := 0.0
	for i in 4:
		var node := xf * (Vector2(10, 20) + Vector2(80.0 * (i + 1), 96.0 * (i + 2)))
		worst = maxf(worst, node.distance_to(MapGeo.lattice_node(node, g)))
	check(worst < 0.01, "F the picture's crossings lie on the map grid (worst %.4f)" % worst)
	ed.undo()
	check(_item_json("image", bid) == before and JSON.stringify(ed.doc["grid"]) == grid_before, "F undo restores grid and picture")
	# the Map tab button
	ed.show_map_properties("background")
	await frames(2)
	ed.map_panel.rebuild()
	ed.map_panel.refresh()
	var btn := ed.map_panel.find_child("ApplyPictureAlignment", true, false) as Button
	var al := ed.map_panel.find_child("AlignMap", true, false) as Button
	check(btn != null and not btn.disabled, "F the Map tab offers “Apply the picture's alignment”")
	check(al != null and not al.disabled and al.text == I18n.t("Align map …"), "F the Map tab offers “Align map …”")
	MapFit.clear(Library.get_item(pid))
	Library.save_item(Library.get_item(pid))

# ================================================================ G: grid toggle never touches the alignment

func _test_g_grid_toggle() -> void:
	var pic := _picture("G")
	var bid := await _map_with(pic)
	ed.begin_align("image", bid)
	_drag(ed.fit.session, Vector2(300, 300), Vector2(317, 309))
	ed.fit.done()
	await frames(1)
	var aligned := _item_json("image", bid)
	var lib := JSON.stringify(Library.get_item(str(pic["id"])).get("meta", {}))
	ed.view.grab_focus()
	check(bool(ed.doc["grid"].get("visible", true)), "G grid visible")
	# scene-editor package P1: ⇧G switches the VIEW grid (quick bar) — the document keeps its own "show grid"
	var doc_before := JSON.stringify(ed.doc)
	check(ed.handle_key(_key(KEY_G, false, true)), "G ⇧G handled")
	check(not bool(ed.view.effective_grid().get("visible", true)) and bool(ed.doc["grid"].get("visible", true)), "G ⇧G hides the grid in the view only")
	check(JSON.stringify(ed.doc) == doc_before, "G the document is untouched")
	check(_item_json("image", bid) == aligned, "G hiding the grid keeps the alignment (pose + stamps)")
	ed.handle_key(_key(KEY_G, false, true))
	check(bool(ed.view.effective_grid().get("visible", true)) and _item_json("image", bid) == aligned, "G showing it again keeps it too")
	check(JSON.stringify(Library.get_item(str(pic["id"])).get("meta", {})) == lib, "G the library picture is untouched")
	# the map's own "show grid" (map settings, an undo step) keeps the alignment too
	ed.set_grid_visible(false)
	ed.undo()
	check(bool(ed.doc["grid"].get("visible", true)) and _item_json("image", bid) == aligned, "G undo of the map's grid switch keeps the alignment")
	# inside a session ⇧G is swallowed (the bar's “Show grid” is the helper grid)
	ed.begin_align("image", bid)
	check(ed.handle_key(_key(KEY_G, false, true)) and bool(ed.doc["grid"].get("visible", true)) and ed.fit.running(), "G ⇧G inside a session changes nothing and keeps it running")
	ed.fit.host.bar.show_grid_toggled.emit(false)
	check(not ed.view.is_grid_helper_on() and bool(ed.doc["grid"].get("visible", true)), "G the bar's Show grid only switches the helper grid")
	ed.fit.cancel()
	await frames(1)
	check(_item_json("image", bid) == aligned, "G nothing changed")
	# the player view (⇧P) never shows the tool: switching it on ends the session (kept) first
	ed.begin_align("image", bid)
	check(ed.fit.running() and ed.view.get_grid_helper() != null and ed.fit.host.gizmo.get_parent() == ed.view.tool_overlay and ed.view.tool_overlay.visibility_layer == MapView.LAYER_TOOL, "G the gizmo is on the tool layer (never the loupe / the TV)")
	ed.set_player_preview(true)
	check(not ed.fit.running() and not ed.view.is_grid_helper_on(), "G the player view ends the session and its helper grid")
	ed.set_player_preview(false)

# ================================================================ H: entries on every grid type

func _texts(entries: Array) -> Dictionary:
	var out := {}
	for e: Variant in entries:
		if e is Dictionary and (e as Dictionary).has("text"):
			out[str(e["text"])] = not bool((e as Dictionary).get("disabled", false))
	return out


func _test_h_entries() -> void:
	var pic := _picture("H")
	var bid := await _map_with(pic)
	ed.set_tool("select")
	var c := ed.view.item_bounds("image", bid).get_center()
	# an unlocked prop picture on the map: its item menu
	var prop := _picture("Hprop", "square", Vector2(64, 64), Vector2i(256, 256))
	var o := Model.map_object(str(prop["id"]))
	o["pos"] = [700.0, 600.0]
	ed.fix_layer(o, "object")
	ed.add_items("add", [{"kind": "object", "item": o}], false)
	ed.view.flush_updates()
	await frames(1)
	for t: String in ["square", "hex_h", "hex_v", "iso"]:
		ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = t)
		ed.clear_selection()
		# right-click on the LOCKED background: the map menu aligns it
		var tx := _texts(ed.context_entries(c))
		check(tx.has(I18n.t("Align map …")) and bool(tx[I18n.t("Align map …")]), "H %s: right-click on the locked map picture: an enabled “Align map …”" % t)
		check(not tx.has(I18n.t("Align to grid …")) and not tx.has(I18n.t("Align to grid (square grids only)")), "H %s: no second align entry" % t)
		var ent := ed.context_entries(Vector2(700, 600))
		var to := _texts(ent)
		check(to.has(I18n.t("Align map …")) and bool(to[I18n.t("Align map …")]), "H %s: the object's item menu has an enabled “Align map …”" % t)
		var n_align := ent.filter(func(e: Dictionary) -> bool: return str(e.get("text", "")).begins_with(I18n.t("Align map"))).size()
		check(n_align == 1, "H %s: exactly one align entry (%d)" % [t, n_align])
		for e: Dictionary in ed.context_entries(c):
			if str(e.get("text", "")) == I18n.t("Align map …"):
				(e["call"] as Callable).call()
				break
		check(ed.fit.running() or ed.fit.question != null, "H %s: the entry starts the tool on the locked picture" % t)
		if ed.fit.question != null:
			ed.fit.confirm_question()
		check(ed.fit.running() and str(ed.fit.target.get("id", "")) == bid, "H %s: aligning the background" % t)
		ed.fit.cancel()
		await frames(1)
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = "none")
	var tn := _texts(ed.context_entries(c))
	check(tn.has(I18n.t("Align map (the map has no grid)")) and not bool(tn[I18n.t("Align map (the map has no grid)")]), "H gridless + unknown picture grid: disabled with the reason")
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["type"] = "square")
	# outliner item menu
	var src := EdOutlinerSource.new(ed, ed._layers)
	var menu := src.context_menu({"type": "item", "kind": "image", "id": bid, "key": "image:" + bid, "raw_name": "bg"}, [])
	var names := menu.filter(func(x: Variant) -> bool: return x is Array).map(func(x: Array) -> String: return str(x[0]))
	check(names.count(I18n.t("Align map …")) == 1, "H the outliner item menu has ONE “Align map …”")
	# inspector
	ed.select([{"kind": "image", "id": bid}])
	ed.focus_inspector()
	await frames(2)
	var found := 0
	for b: Node in ed.find_children("*", "Button", true, false):
		if (b as Button).text == I18n.t("Align map …") and (b as Button).is_visible_in_tree():
			found += 1
	check(found >= 1, "H the inspector / Map tab show “Align map …” (%d)" % found)
	# the image tool button + the grid tool cross-link, no calibration left (M11)
	var g := ed.get_tool("grid")
	for m: String in ["apply_box", "apply_span", "apply_calibration", "pick_origin", "start_calibration", "measure", "preview_result"]:
		check(not g.has_method(m), "H M11: the grid tool has no “%s” any more" % m)
	check(not ed.map_panel.has_method("start_calibration") and not ed.map_panel.has_method("sync_calibration"), "H M11: the Map tab has no picture calibration")
	ed.set_tool("grid")
	await frames(1)
	var links := 0
	for b: Node in ed.find_children("*", "Button", true, false):
		if (b as Button).text == I18n.t("Align map …") and (b as Button).is_visible_in_tree() and not (b as Button).disabled:
			links += 1
	check(links >= 1, "H M11: the grid tool links to “Align map …”")
	check(ed.tool.hint().contains(I18n.t("Align map …")) or ed.tool.hint().contains("“"), "H M11: the grid tool hint names the alignment tool")
	ed.set_tool("select")

# ================================================================ I: map objects (uniform)

func _test_i_object() -> void:
	var pic := _picture("I")
	await _map_with(pic)
	var prop := _picture("Iprop", "square", Vector2(64, 64), Vector2i(256, 256))
	var o := Model.map_object(str(prop["id"]))
	o["pos"] = [500.0, 400.0]
	ed.fix_layer(o, "object")
	ed.add_items("add", [{"kind": "object", "item": o}], false)
	ed.view.flush_updates()
	await frames(1)
	var oid := str(o["id"])
	var before := _item_json("object", oid)
	var n0 := _hist_count()
	check(ed.begin_align("object", oid) and ed.fit.running(), "I object session starts")
	var s := ed.fit.session
	check(s.uniform_only and not s.refine_ok() and s.why_no_refine() == MapFitSession.WHY_UNIFORM, "I Refine disabled with the reason")
	check(ed.fit.host.bar.option_box(EdFit.SAVE_OPTION) == null, "I no “Also save on the picture” for objects")
	_drag(s, Vector2(500, 400), Vector2(520, 410))
	s.next()
	s.nudge(Vector2i(1, 0), true)
	check(not s.next(), "I no REFINE step for objects")
	ed.fit.done()
	await frames(1)
	var od := ed.find("object", oid)
	check(_item_json("object", oid) != before and _hist_count() == n0 + 1, "I one undo step")
	check(not od.has("stretch") and not od.has("ppc_y"), "I objects stay uniform (no stretch / ppc_y)")
	ed.undo()
	check(_item_json("object", oid) == before, "I undo restores the object")

# ================================================================ K: M4 banner

func _test_k_banner() -> void:
	var pic := _picture("K")
	ed.create_map("Banner map", 20, 15, 100.0, Library.get_item(str(pic["id"])))
	await frames(2)
	var b: Variant = ed.map_host.get_meta(LibActionBanner.META_KEY) if ed.map_host.has_meta(LibActionBanner.META_KEY) else null
	check(b is LibActionBanner and is_instance_valid(b), "K a new map from a picture offers aligning in a banner")
	if b is LibActionBanner:
		check((b as LibActionBanner).action_button.text == I18n.t("Align map …"), "K the banner's action is “Align map …”")
		(b as LibActionBanner).action_button.pressed.emit()
		await frames(1)
		check(ed.fit.running() or ed.fit.question != null, "K the banner's action starts the tool")
		if ed.fit.question != null:
			ed.fit.confirm_question()
		ed.fit.cancel()
		await frames(1)
	# a new background on an existing map
	var pic2 := _picture("K2")
	if is_instance_valid(b) and b is Node:
		(b as Node).queue_free()
	await frames(1)
	ed.map_panel.set_background(str(pic2["id"]))
	await frames(2)
	var b2: Variant = ed.map_host.get_meta(LibActionBanner.META_KEY) if ed.map_host.has_meta(LibActionBanner.META_KEY) else null
	check(is_instance_valid(b2) and b2 is LibActionBanner, "K a new background offers aligning too")

# ================================================================ L: two crossings + free rotation

func _test_l_free_rotation() -> void:
	var pic := _picture("L")
	var bid := await _map_with(pic)
	ed.begin_align("image", bid)
	var s := ed.fit.session
	s.next()
	s.set_two_mode(true)
	s.two_free = true
	s.two_cols = 3
	s.two_rows = 0 + 1
	var a := Vector2(300, 300)
	var b := a + Vector2(330, 40)
	s.press(a)
	s.release(a)
	s.press(b)
	var rot := Store.f(ed.find("image", bid).get("rotation", 0.0))
	check(not MapProps.is_right_angle(rot), "L free rotation keeps the exact angle (%.3f°)" % rot)
	ed.fit.save_on_picture = true
	ed.fit.done()
	await frames(1)
	var it := ed.find("image", bid)
	check((ed.fit.last_result.get("record", {}) as Dictionary).is_empty(), "L no record at a free angle")
	check(not it.has("ppc_y") and Store.f(it.get("ppc", 0.0)) < 1.0 and str(it.get("fit")) == "free", "L no stamps, fit free")
	check(not MapFit.has_align(Library.get_item(str(pic["id"]))), "L nothing saved on the picture at a free angle")
	check(not MapProps.is_right_angle(Store.f(it.get("rotation", 0.0))), "L the turned pose is committed")

# ================================================================ M: another edit interrupts

func _test_m_interrupt() -> void:
	var pic := _picture("M")
	var bid := await _map_with(pic)
	var n0 := _hist_count()
	ed.begin_align("image", bid)
	_drag(ed.fit.session, Vector2(300, 300), Vector2(330, 300))
	var aligned_pos := Store.v2(ed.find("image", bid)["pos"])
	ed.edit_section("Rename", "name", func() -> void: ed.doc["name"] = "Renamed during align")
	check(not ed.fit.running() and not ed.hist.is_open(), "M another edit ends the session first")
	check(_hist_count() == n0 + 2, "M the alignment and the edit are two undo steps (%d)" % (_hist_count() - n0))
	check(near(Store.v2(ed.find("image", bid)["pos"]), aligned_pos), "M the alignment was kept (Done)")
	check(bool(ed.find("image", bid).get("locked", false)), "M the lock is back")
	ed.undo()
	ed.undo()
	check(not near(Store.v2(ed.find("image", bid)["pos"]), aligned_pos), "M both undo")

# ================================================================ N: per-level grids

func _test_n_levels() -> void:
	var pic := _picture("N")
	await _map_with(pic)
	var lid := ed.levels.add_level("Upper", true)
	check(not lid.is_empty() and MapLevels.active_id(ed.doc) == lid, "N a second level is active")
	ed.edit_section("grid", "grid", func() -> void:
		ed.doc["grid"]["type"] = "hex_v"
		ed.doc["grid"]["px"] = 90.0)
	var img := Model.map_image(str(pic["id"]))
	img["locked"] = false
	ed.fix_layer(img, "image")
	ed.add_items("add", [{"kind": "image", "item": img}], false)
	ed.view.flush_updates()
	await frames(1)
	check(ed.begin_align("image", str(img["id"])), "N align on the upper level")
	check(ed.fit.running() and ed.fit.session.scene_type() == "hex_v" and absf(ed.fit.session.cell_px() - 90.0) < 0.001, "N the session uses the ACTIVE level's grid (%s)" % ed.fit.session.scene_type())
	ed.fit.cancel()
	await frames(1)

# ================================================================ O: old-format fixture

func _test_o_old_format() -> void:
	var pic := _picture("O")
	var pid := str(pic["id"])
	# a wave-10 map file: no levels key, no ppc_y / asset_align_o, an asset-sized copy + the background
	var doc := {"name": "Old map", "size": [1200, 1000], "grid": {"type": "square", "px": 100, "offset": [0, 0], "visible": true},
		"images": [
			{"id": "bg1", "asset_id": pid, "pos": [0, 0], "scale": 1, "rotation": 0, "background": true, "locked": true, "fit": "free", "ppc": 0, "grid_origin": [0, 0]},
			{"id": "cp1", "asset_id": pid, "pos": [100, 100], "scale": 1.25, "rotation": 0, "locked": false, "fit": "free", "asset_ppc": 80},
		]}
	var item := Library.create_item("map", "Old fixture", {"doc": doc})
	check(ed.open_map(str(item["id"])), "O the wave-10 map opens")
	await frames(2)
	var bg := ed.find("image", "bg1")
	check(not bg.has("ppc_y") and not bg.has("asset_align_o") and not bg.has("asset_ppc_y"), "O no new keys stamped by opening")
	var before := _item_json("image", "bg1")
	ed.begin_align("image", "bg1")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(310, 300))
	ed.fit.cancel()
	await frames(1)
	check(_item_json("image", "bg1") == before, "O Cancel leaves the old background byte-identical")
	# the asset-sized copy becomes own-sized when aligned
	check(Store.f(ed.find("image", "cp1").get("asset_ppc", 0)) > 0.0, "O the copy follows its asset")
	ed.begin_align("image", "cp1")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(305, 300))
	ed.fit.done()
	await frames(1)
	var cp := ed.find("image", "cp1")
	check(Store.f(cp.get("asset_ppc", 0)) == 0.0 and not cp.has("asset_ppc_y") and not cp.has("asset_align_o"), "O an aligned copy is own-sized")
	check(not ed.find("image", "bg1").has("ppc_y"), "O the other picture got no keys")
	ed.undo()
	check(Store.f(ed.find("image", "cp1").get("asset_ppc", 0)) > 0.0, "O undo: the copy follows its asset again")

# ================================================================ fiteditor-fix helpers

## Largest distance (map px) between the picture's true lattice (record `rec`, picture px) placed by `pose` and the map
## grid, both directions, over the whole picture.
func _lattice_err(pose: Dictionary, rec: Dictionary, grid: Dictionary, nat: Vector2) -> float:
	var xf := MapFit.xform(pose, nat)
	var inv := xf.affine_inverse()
	var e := 0.0
	for i in 9:
		for j in 9:
			var l := Vector2(nat.x * (0.05 + 0.9 * i / 8.0), nat.y * (0.05 + 0.9 * j / 8.0))
			var m := xf * MapFit.record_node(rec, l)
			e = maxf(e, m.distance_to(MapGeo.lattice_node(m, grid)))
			var sn := MapGeo.lattice_node(xf * l, grid)
			var tn := MapFit.record_node(rec, inv * sn)
			e = maxf(e, (xf * tn).distance_to(sn))
	return e


## An exact alignment through the real session (OFFSET drag onto a node, SIZE radial drag, REFINE handle pull) of the
## background `bid` to the true record `rec` on a grid of G px at quarter turn q. The session is left running.
func _align_exact(bid: String, rec: Dictionary, G: float, q: int, nat: Vector2) -> void:
	ed.fit.start("image", bid)
	var s := ed.fit.session
	var l := MapFit.record_node(rec, s.xform().affine_inverse() * s.crosshair)
	var m := s.xform() * l
	var p0 := s.crosshair + Vector2(33, -47)
	s.press(p0)
	s.motion(p0 + (s.crosshair - m))
	s.release(p0 + (s.crosshair - m))
	s.next()
	var want := MapFit.factor_for(rec, G, q)
	var k := want.x / MapProps.factor(s.pose).x
	var d := Vector2(0.6, 0.8)
	s.press(s.crosshair + d * 3.0 * G)
	s.release(s.crosshair + d * 3.0 * G * k)
	s.next()
	s.motion(s.crosshair + Vector2(4.3 * G, 3.2 * G))
	var hm := s.handle_map()
	s.press(hm)
	var hl := s.handle_local
	var ideal := s.pose.duplicate(true)
	MapFit.scale_about(ideal, nat, s.anchor_local, want)
	var t := MapFit.xform(ideal, nat) * hl
	s.motion(t)
	s.release(t)

# ================================================================ P: level edits during a session (#1)

func _test_p_level_edit() -> void:
	# (a) a level property (Layers tab → Levels: Elevation) while aligning
	var pic := _picture("P")
	var bid := await _map_with(pic)
	var before := _item_json("image", bid)
	var n0 := _hist_count()
	check(ed.begin_align("image", bid), "P begin")
	_drag(ed.fit.session, Vector2(300, 300), Vector2(350, 320))
	var moved := Store.v2(ed.find("image", bid)["pos"])
	var lid := MapLevels.active_id(ed.doc)
	check(ed.levels.set_level_prop(lid, "elevation", 10.0), "P set_level_prop works during a session")
	await frames(1)
	check(not ed.fit.running() and not ed.hist.is_open() and not ed.hist.is_held(), "P the level edit ended the session first")
	check(bool(ed.find("image", bid).get("locked", false)), "P the own lock is back after the level edit")
	check(Store.f(ed.find("image", bid).get("ppc", 0.0)) >= 1.0, "P the stamps are written (ppc %s)" % ed.find("image", bid).get("ppc"))
	check(near(Store.v2(ed.find("image", bid)["pos"]), moved), "P the alignment was kept (Done)")
	check(_hist_count() == n0 + 2, "P “Align map” and “Change level” are two undo steps (%d)" % (_hist_count() - n0))
	ed.undo()
	check(ed.hist.undo_name() == I18n.t("Align map"), "P the step before the level edit is “Align map” (%s)" % ed.hist.undo_name())
	ed.undo()
	check(_item_json("image", bid) == before, "P undo of “Align map” restores the picture exactly (lock included)")
	# (b) "Add level" while aligning: the active level changes — the session ends on ITS level first
	var pic2 := _picture("P2")
	var bid2 := await _map_with(pic2)
	var lvl0 := MapLevels.active_id(ed.doc)
	var before2 := _item_json("image", bid2)
	var n1 := _hist_count()
	ed.begin_align("image", bid2)
	_drag(ed.fit.session, Vector2(300, 300), Vector2(350, 320))
	ed.fit.session.next()
	ed.fit.session.nudge(Vector2i(1, 0), true)
	var nid := ed.levels.add_level("Upper", true)
	await frames(1)
	check(not nid.is_empty() and not ed.fit.running() and not ed.hist.is_open(), "P Add level ended the session")
	check(_hist_count() == n1 + 2, "P “Align map” + “Add level” = two undo steps (%d)" % (_hist_count() - n1))
	ed.levels.switch_level(lvl0)
	await frames(1)
	var it := ed.find("image", bid2)
	check(bool(it.get("locked", false)), "P the background's own lock is back on its level")
	check(Store.f(it.get("ppc", 0.0)) >= 1.0 and it.has("grid_origin"), "P the stamps are on the background (%s)" % it.get("ppc"))
	var aligned2 := _item_json("image", bid2)
	ed.undo()   # Add level
	check(_item_json("image", bid2) == aligned2, "P undo of Add level keeps the alignment")
	ed.undo()   # Align map
	check(_item_json("image", bid2) == before2, "P undo of “Align map” restores the picture exactly")
	ed.redo()
	check(_item_json("image", bid2) == aligned2, "P redo brings the complete alignment back (lock + stamps)")
	# (c) any other caller committing / rolling back the open transaction finishes the session (Done) first
	var pic3 := _picture("P3")
	var bid3 := await _map_with(pic3)
	for how: String in ["commit", "rollback"]:
		var b3 := _item_json("image", bid3)
		ed.begin_align("image", bid3)
		_drag(ed.fit.session, Vector2(300, 300), Vector2(320, 300))
		var pos3 := Store.v2(ed.find("image", bid3)["pos"])
		var n3 := ed.hist.ur.get_current_action()
		if how == "commit":
			check(not ed.hist.commit(), "P a foreign commit() commits nothing itself")
		else:
			ed.hist.rollback()
		await frames(1)
		check(not ed.fit.running() and not ed.hist.is_open() and not ed.hist.is_held(), "P a foreign %s() ended the session" % how)
		check(ed.hist.ur.get_current_action() == n3 + 1 and ed.hist.undo_name() == I18n.t("Align map"), "P a foreign %s(): exactly the one “Align map” step" % how)
		check(near(Store.v2(ed.find("image", bid3)["pos"]), pos3) and bool(ed.find("image", bid3).get("locked", false)), "P a foreign %s(): alignment kept, lock back" % how)
		ed.undo()
		check(_item_json("image", bid3) == b3, "P a foreign %s(): undo restores exactly" % how)

# ================================================================ Q: "Create from image" adopts the record (#2)

func _test_q_create_from_image() -> void:
	var cases := [
		["hex_h", Vector2(80, 92)],
		["iso", Vector2(80, 80 * 1.1547)],
		["square", Vector2(80, 92)],
		["hex_v", Vector2(77, 88)],
	]
	for c: Array in cases:
		var t := str(c[0])
		var pp: Vector2 = c[1]
		var pic := _picture("Q" + t)
		var pid := str(pic["id"])
		var rec := MapFit.make(t, pp, Vector2(23, 31))
		check(MapFit.save(pid, rec), "Q %s record saved" % t)
		ed.create_map("From image " + t, 30, 20, 100.0, Library.get_item(pid))
		await frames(2)
		ed.view.flush_updates()
		var bg := MapProps.background(ed.doc)
		check(not bg.is_empty() and str(bg.get("asset_id", "")) == pid, "Q %s the picture is the background" % t)
		var g: Dictionary = ed.doc["grid"]
		check(MapGeo.grid_type(g) == t, "Q %s the new map's grid type follows the record (%s)" % [t, MapGeo.grid_type(g)])
		check(absf(MapGeo.grid_px(g) - pp.x) < 0.01, "Q %s the cell = the record's x cells (%s)" % [t, MapGeo.grid_px(g)])
		check(absf(Store.f(bg.get("ppc", 0)) - pp.x) < 0.01 and absf(Store.f(bg.get("ppc_y", 0)) - pp.y) < 0.01, "Q %s the picture carries the record's cells" % t)
		var ro := MapFit.offset(MapFit.record(Library.get_item(pid)))
		check(near(Store.v2(bg.get("grid_origin", [0, 0])), ro, 0.01), "Q %s the picture carries the record's anchor (%s vs %s)" % [t, bg.get("grid_origin"), ro])
		var nat := EdMapPanel.natural_size(ed, bg)
		var e := _lattice_err(bg, MapFit.record(Library.get_item(pid)), g, nat)
		check(e < 0.05, "Q %s the picture's lattice coincides with the new map grid (off %.3f)" % [t, e])
		var node := ed.view.get_item_node("image", str(bg["id"])) as Node2D
		check(node != null and (node.transform * nat).distance_to(MapFit.xform(bg, nat) * nat) < 0.05, "Q %s the shown picture = the stored pose" % t)
	# legacy: a picture without a record keeps the old path (square, no per-axis keys)
	var leg := _picture("Qleg")
	ed.create_map("From legacy image", 30, 20, 100.0, Library.get_item(str(leg["id"])))
	await frames(2)
	var lbg := MapProps.background(ed.doc)
	check(MapGeo.grid_type(ed.doc["grid"]) == "square" and not lbg.has("ppc_y"), "Q a picture without a record: legacy path (square, no ppc_y)")
	for w: Node in ed.map_host.find_children("*", "LibActionBanner", true, false):
		w.queue_free()
	await frames(1)

# ================================================================ R: "Reset grid" after aligning (#3)

func _test_r_reset_grid() -> void:
	var pic := _picture("R", "square", Vector2(80, 92), Vector2i(1400, 1000))
	var bid := await _map_with(pic)
	var nat := EdMapPanel.natural_size(ed, ed.find("image", bid))
	var grid_tool := ed.get_tool("grid")
	var bad := 0
	var n := 0
	for st: String in ["square", "hex_h", "hex_v", "iso"]:
		for rot: float in [0.0, 90.0, 180.0, 270.0]:
			for fl: bool in [false, true]:
				n += 1
				var q := MapProps.quarter(rot)
				var pt := MapFit.scene_type_for(st, q)
				var rec := MapFit.make(pt, Vector2(83, 83 * (1.1547 if pt == "iso" else 1.13)), Vector2(41, 17))
				var G := 100.0
				ed.hist.begin("setup")
				ed.hist.touch_section("grid")
				ed.hist.touch("image", bid)
				ed.doc["grid"]["type"] = st
				ed.doc["grid"]["px"] = G
				ed.doc["grid"]["offset"] = [12.0, 7.0]
				var bg := ed.find("image", bid)
				bg["rotation"] = rot
				bg["fit"] = "free"
				bg["flip_h"] = fl
				bg["flip_v"] = false
				bg.erase("ppc_y")
				bg["ppc"] = 0.0
				MapFit.set_factor(bg, MapFit.factor_for(rec, G, q) * Vector2(0.93, 0.96))
				bg["pos"] = [50.0, 40.0]
				ed.view.update_grid()
				ed.view.update_item("image", bid)
				ed.hist.commit()
				ed.view.flush_updates()
				_align_exact(bid, rec, G, q, nat)
				ed.fit.done()
				await frames(1)
				var tag := "%s %d°%s" % [st, int(rot), " flip" if fl else ""]
				var e0 := _lattice_err(ed.find("image", bid), rec, ed.doc["grid"], nat)
				check(e0 < 0.01, "R %s exact alignment (off %.4f)" % [tag, e0])
				grid_tool.call("reset_grid")
				var e1 := _lattice_err(ed.find("image", bid), rec, ed.doc["grid"], nat)
				if e1 > 0.05:
					bad += 1
				check(e1 < 0.05, "R %s “Reset grid” keeps the grid on the picture's lattice (off %.3f, grid %s)" % [tag, e1, JSON.stringify(ed.doc["grid"])])
	check(bad == 0 and n == 32, "R %d cases, %d off" % [n, bad])
	# "image follows grid" with per-axis cells at 90°: reset = the picture at its native size, the grid on its lattice
	var rec2 := MapFit.make("square", Vector2(80, 92), Vector2(23, 31))
	ed.hist.begin("setup image fit")
	ed.hist.touch_section("grid")
	ed.hist.touch("image", bid)
	ed.doc["grid"]["type"] = "square"
	ed.doc["grid"]["px"] = 100.0
	ed.doc["grid"]["offset"] = [0.0, 0.0]
	var b2 := ed.find("image", bid)
	b2["rotation"] = 90.0
	b2["flip_h"] = false
	b2["ppc"] = 80.0
	b2["ppc_y"] = 92.0
	b2["grid_origin"] = [23.0, 31.0]
	b2["scale"] = 1.0
	b2["stretch"] = [1.0, 1.0]
	b2["pos"] = [900.0, 30.0]
	ed.hist.commit()
	EdMapPanel.refit(ed, b2, "image")
	ed.view.flush_updates()
	check(_lattice_err(ed.find("image", bid), rec2, ed.doc["grid"], nat) < 0.05, "R image fit: aligned before the reset")
	grid_tool.call("reset_grid")
	ed.view.flush_updates()
	var b3 := ed.find("image", bid)
	var e2 := _lattice_err(b3, rec2, ed.doc["grid"], nat)
	check(e2 < 0.05, "R image fit (per-axis, 90°): “Reset grid” keeps the lattice (off %.3f)" % e2)
	check(absf(Store.f(b3.get("scale", 0.0)) - 1.0) < 0.0001 and str(b3.get("fit")) == "image", "R image fit: the picture at its native size (scale %s)" % b3.get("scale"))

# ================================================================ S: image tool "Grid from image" (#4)

func _test_s_grid_from_image() -> void:
	_n += 1
	var im := Image.create(900, 700, false, Image.FORMAT_RGB8)
	im.fill(Color(0.31, 0.3, 0.29))
	im.set_pixel(2, 2, Color8(_n % 256, 11, 99))
	var p := _dir.path_join("S-plain-%d.png" % _n)
	im.save_png(p)
	var pic := Library.import_file(p, {"category": "map_image"})
	await Library.wait_idle()
	var bid := await _map_with(Library.get_item(str(pic["id"])))
	var toasts: Array = []
	var rec := func(text: String, _kind: String) -> void: toasts.append(text)
	App.toast_requested.connect(rec)
	ed.set_tool("image")
	ed.get_tool("image").call("use_image_grid", bid)
	await frames(1)
	App.toast_requested.disconnect(rec)
	var want := I18n.t("No grid size is known for this image – fit it onto the map grid with “Align map …”.")
	check(toasts.has(want), "S the toast points to “Align map …” (%s)" % str(toasts))
	check(not str(toasts).contains("grid tool (G)") and not str(toasts).contains("Raster-Werkzeug"), "S no reference to the removed grid-tool calibration")
	check(ed.tool.id != "grid", "S the grid tool is not opened (%s)" % ed.tool.id)
	check(ed.fit.running() or ed.fit.question != null, "S “Align map …” starts on the picture")
	if ed.fit.question != null and not ed.fit.running():
		ed.fit.confirm_question()
	ed.fit.cancel()
	await frames(1)

# ================================================================ J: also save on the picture

func _test_j_save_on_picture() -> void:
	var pic := _picture("J")
	var pid := str(pic["id"])
	var bid := await _map_with(pic)
	ed.save_now(true)
	var mine := ed.map_id
	check(FileAccess.get_file_as_string(Library.doc_path(mine)).contains(pid), "J this map's file uses the picture")
	ed.begin_align("image", bid)
	ed.fit.host.bar.option_box(EdFit.SAVE_OPTION).button_pressed = true
	check(ed.fit.save_on_picture, "J the option is on")
	var s := ed.fit.session
	_drag(s, Vector2(300, 300), Vector2(311, 304))
	s.next()
	s.nudge(Vector2i(1, 0))
	var pend0 := Library.align_questions_pending()
	ed.fit.done()
	await frames(2)
	var it := Library.get_item(pid)
	check(MapFit.has_align(it), "J the record is saved on the library picture")
	var rec: Dictionary = ed.fit.last_result.get("record", {})
	check(MapFit.ppc(MapFit.record(it)).distance_to(MapFit.ppc(rec)) < 0.01, "J the saved record = the session's")
	check(Library.align_questions_pending() == pend0, "J THIS map is not offered for the M6 update")
	check(ed.hist.can_undo() and ed.hist.undo_name() == I18n.t("Align map"), "J the map edit is still one undo step (the library write has none)")
	# another map that uses the picture is offered
	var other := Model.map("Other", 1200, 1000)
	var im := Model.map_image(pid)
	im["background"] = true
	other["images"] = [im]
	Library.create_item("map", "Other user", {"doc": other})
	ed.begin_align("image", bid)
	ed.fit.save_on_picture = true
	ed.fit.session.next()
	ed.fit.session.nudge(Vector2i(1, 0), true)
	ed.fit.done()
	await frames(2)
	check(Library.align_questions_pending() > pend0, "J another map that uses the picture is offered (M6)")
	for w: Node in get_tree().root.find_children("*", "AcceptDialog", true, false):
		(w as AcceptDialog).hide()
		w.queue_free()
	await frames(2)
