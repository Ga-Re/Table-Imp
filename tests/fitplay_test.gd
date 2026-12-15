extends Node
## wave 11 (KEY fitplay): "Align map …" in PLAY (PlayFit) + the scene's grid switches — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitplay_test.gd
## A  M5 only this scene: a session on the (locked) background through the REAL play view → live preview only, nothing
##    written meanwhile; Done = ONE Play undo step: a scene override with the pose + the picture's own cells (ppc / ppc_y /
##    grid_origin, per-axis after Refine); own lock lifted while aligning and back after; undo / redo exact; the map file
##    hash never changes; the override survives a live reload and a restart; the remote's map_rev is bumped
## B  keys through the play view (_input): ⌘Z = one step back inside the session (no Play undo step), arrows nudge, other
##    map keys (H, ⇧G, tool letters) are swallowed, B / F pass; Esc cancels — everything back, no undo step, TV released
## C  is_busy: a live reload waits while aligning; a forced reload cancels the session (map's version back)
## D  "Also save on the picture" (opt-in): the record lands on the library picture (no undo: a Play undo keeps it); the M6
##    question lists another map that uses the picture, never this map
## E  M7 TV hold: Play.set_tv_hold("fit") while the session runs, released after Done / Cancel; the GM's Freeze flag is
##    never touched (window pixels: fitplay_pixel_shot.gd)
## F  M10 grid switches: "Show grid" / "Grid on TV" / ⇧G (G stays the fog polygon), only the drawing (doc.grid, the map
##    file, any alignment stay); export / load / snapshot / undo / redo; live reload; TV level view; old states
## G  refusals with reasons (layer lock, grid type mismatch, gridless) and the M8 warning question (token on the picture)
## H  map objects + scene items: uniform only (Refine disabled, no "save on the picture"), Two crossings ×4, one step;
##    a save meanwhile writes the scene item as it was (fit_base)
## I  old format: a wave-10 state (map_over without ppc_y / grid_origin, no grid_over) loads unchanged
## J  entry points: ONE "Align map …" in the map item / scene item menus (no "Align to grid …"), the map menu (+ "Show
##    grid ⇧G", "Grid on TV"), the grid note's dialog, the D10 ⌘click path
## K  the play view goes away during a session: the item comes back, the TV hold ends
## fitplay-fix (review of step fitplay):
## L  (finding 1) a LEGACY picture scene (grid_px / grid_origin, no record) aligned with "Also save on the picture": the
##    scene is held on its old wrap — its grid keeps the legacy crossing offset after a live reload and two restarts, and
##    the picture stays exactly where Done put it (MapView.wrap_item = Play.shown_picture_item())
## M  (finding 2) the MAP menu's "Align map …" targets the LOCKED map picture placed during play / the locked map object
##    on the Maps layer under the pointer (right-click opens the map menu there), the background only elsewhere
## N  (finding 3) a picture scene with an ESTIMATED grid: "Align map …" from the grid note → Done shows the grid for the
##    scene in the same undo step, the grid note goes; ⌘Z brings both back
## O  (finding 4) "Also save on the picture" for a map picture placed during play on the Maps layer: offered (not for a
##    prop), the uniform record lands on the library picture (= the picture's true lattice), the item keeps its aligned
##    look although its size follows the picture's new cells, ⌘Z gives back exactly the look before the session

var failures := 0
var _n := 0
var _dir := ""
var pv: Control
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
	_dir = App.cache_dir("fitplay_test")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	await _test_a_scene_override()
	await _test_b_keys_cancel()
	await _test_c_reload_busy()
	await _test_d_save_on_picture()
	await _test_e_tv_hold()
	await _test_f_grid_switches()
	await _test_g_refusals_warning()
	await _test_h_objects_items()
	await _test_i_old_format()
	await _test_j_entries()
	await _test_k_view_gone()
	await _close_questions()
	# fitplay-fix (review findings 1–4)
	await _test_l_legacy_hold_restart()
	await _test_m_menu_target()
	await _test_n_estimated_note()
	await _test_o_save_placed_map()
	await _close_questions()
	Play.stop()
	await frames(2)
	print("fitplay_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _picture(name: String, type: String = "square", ppc: Vector2 = Vector2(80, 92), size: Vector2i = Vector2i(1000, 800)) -> Dictionary:
	_n += 1
	var im: Image = H.call("make_picture", type, ppc, Vector2(23, 31), size, _n % 2 == 0)
	im.set_pixel(1, 1, Color8(_n % 256, (_n * 7) % 256, 200))   # unique content: the library de-duplicates by hash
	var p := _dir.path_join("%s-%d.png" % [name, _n])
	im.save_png(p)
	return Library.import_file(p, {"category": "map_image"})


func _crate() -> Dictionary:
	_n += 1
	var im := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	im.fill(Color(0.7, 0.45, 0.2, 1.0 - _n * 0.001))
	var p := _dir.path_join("crate-%d.png" % _n)
	im.save_png(p)
	return Library.import_file(p)


## A map 2000 × 1400 (square grid 100, visible) with the picture as the locked background at (37, 41), a token far
## away from the picture and a map object.
func _doc(pic_id: String, crate_id: String = "") -> Dictionary:
	var doc := Model.map("Fit play", 2000, 1400)
	doc["fog"]["enabled"] = false
	doc["grid"]["type"] = "square"
	doc["grid"]["px"] = 100.0
	doc["grid"]["offset"] = [0.0, 0.0]
	doc["grid"]["visible"] = true
	var im := Model.map_image(pic_id)
	im["id"] = "bg"
	im["background"] = true
	im["pos"] = [37.0, 41.0]
	doc["images"].append(im)
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = [1750, 1250]
	doc["tokens"].append(tk)
	if not crate_id.is_empty():
		var o := Model.map_object(crate_id)
		o["id"] = "mo1"
		o["pos"] = [1550, 350]
		doc["objects"].append(o)
	return doc


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("FP %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _ensure_view() -> void:
	if pv != null and is_instance_valid(pv):
		return
	pv = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 860)
	add_child(pv)
	await frames(3)


func _start(sc: Dictionary) -> void:
	Play.start_scene(sc)
	await frames(2)
	await _ensure_view()
	await frames(2)
	# the picture's size is known (texture or library meta) before a session starts
	for i in 30:
		var n := Play.get_view().get_item_node("image", "bg") as MapImage
		if n == null or n.get_size().x > 0.0:
			break
		await frames(1)


func _tools() -> PlayTools:
	return pv.get("tools") as PlayTools


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _map_hash(map_id: String) -> String:
	var p := Library.doc_path(map_id)
	return FileAccess.get_sha256(p) if FileAccess.file_exists(p) else "missing"


func _key(code: Key, mods: Dictionary = {}) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.meta_pressed = bool(mods.get("cmd", false))
	e.shift_pressed = bool(mods.get("shift", false))
	return e


## A key through the REAL input path (Viewport.push_input: the play view's _input first, the focused map, then
## _unhandled_key_input) — tests look at the effects.
func _send_key(e: InputEventKey) -> void:
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)


func _bg() -> Dictionary:
	return Play.get_view().find_item("image", "bg")


func _pose_of(d: Dictionary) -> String:
	return var_to_str([d.get("pos"), d.get("scale"), d.get("stretch"), d.get("rotation"), d.get("flip_h"), d.get("flip_v")])


## Same pose within float precision (state.json round trip).
func _pose_near(a: Dictionary, b: Dictionary) -> bool:
	if not near(Store.v2(a.get("pos")), Store.v2(b.get("pos")), 0.001) or absf(Store.f(a.get("scale", 1.0)) - Store.f(b.get("scale", 1.0))) > 0.00001:
		return false
	if not near(Store.v2(a.get("stretch", [1, 1])), Store.v2(b.get("stretch", [1, 1])), 0.00001):
		return false
	return is_equal_approx(Store.f(a.get("rotation", 0.0)), Store.f(b.get("rotation", 0.0))) and a.get("flip_h") == b.get("flip_h") and a.get("flip_v") == b.get("flip_v")


func _questions() -> Array:
	var out: Array = []
	for n in get_tree().root.get_children():
		if n is ConfirmationDialog and (n as ConfirmationDialog).visible and not n.is_queued_for_deletion() \
				and (n as ConfirmationDialog).title == I18n.t("Update maps and scenes"):
			out.append(n)
	return out


func _texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	if node is Button:
		out += (node as Button).text + "\n"
	for c in node.get_children():
		out += _texts(c)
	return out


func _close_questions() -> void:
	for i in 10:
		var qs := _questions()
		if qs.is_empty() and Library.align_questions_pending() == 0:
			return
		if not qs.is_empty():
			(qs[0] as ConfirmationDialog).get_cancel_button().pressed.emit()
		await frames(4)

# ================================================================ A  only this scene: override, one undo step

func _test_a_scene_override() -> void:
	var pic := _picture("A bg")
	var sc := _scene("A", _doc(str(pic["id"])))
	await _start(sc)
	var map_id := str(sc["map_id"])
	var h0 := _map_hash(map_id)
	var v := Play.get_view()
	var tools := _tools()
	var it0 := _bg().duplicate(true)
	check(bool(it0.get("locked")), "A the background is locked (map default)")
	var undo0: int = (Play.items.get("_undo") as Array).size()
	var hits := {"n": 0}
	var on_pic := func() -> void: hits["n"] += 1
	Play.map_picture_changed.connect(on_pic)
	var was_wired := bool(Remote.get("_wired"))
	if not was_wired:
		Remote.call("_wire")
	var rev0 := int(Remote.map_rev)
	check(bool(pv.call("start_align", "image", "bg")) and tools.fit_running(), "A starts on the LOCKED background (own lock: no refusal)")
	check(not bool(_bg().get("locked")), "A the own lock is lifted while aligning (live copy only)")
	check(Play.is_tv_held(PlayFit.HOLD_KEY) and not bool(Play.tv["freeze"]), "A M7: the TV is held, the GM's Freeze flag untouched")
	check(tools.is_busy() and Play.is_interaction_busy(), "A is_busy while the session runs (a live reload waits)")
	check(pv.call("align_bar") is MapFitBar and (pv.call("align_bar") as MapFitBar).visible, "A the step bar is shown")
	check(tools.fit.host.loupe != null and tools.fit.host.gizmo.get_parent() == v.tool_overlay, "A loupe + gizmo on the tool layer")
	var s := tools.fit.session
	check(not s.uniform_only and s.refine_ok(), "A map picture: per-axis Refine available")
	s.press(Vector2(500, 400))
	s.motion(Vector2(513, 407))
	s.release(Vector2(513, 407))
	check(near(Store.v2(_bg().get("pos")), Vector2(50, 48), 0.01), "A the live preview moves the picture (%s)" % str(_bg().get("pos")))
	check(Play.items.map_override("bg").is_empty() and (Play.items.get("_undo") as Array).size() == undo0, "A nothing written / no undo step during the session")
	check(not (Play.items.export_state().get("map_over", {}) as Dictionary).has("bg"), "A a save meanwhile writes no override")
	check(s.next() and s.next() and s.step == MapFitSession.REFINE, "A REFINE step")
	var a := s.crosshair
	var local := s.xform().affine_inverse() * (a + Vector2(300, 200))
	check(s.refine_pair(local, a + Vector2(300, 212)), "A Refine pull (Y only)")
	var rec_live := s.live_record()
	check(tools.fit.done(), "A Done")
	await frames(1)
	check(not tools.fit_running() and not Play.is_tv_held(), "A the session ended, the TV hold released")
	var o := Play.items.map_override("bg")
	check(o.has("pos") and o.has("stretch") and o.has("ppc") and o.has("grid_origin") and str(o.get("fit", "free")) == "free", "A scene override: pose + the picture's own cells (%s)" % str(o.keys()))
	check(o.has("ppc_y") and absf(Store.f(o.get("ppc_y")) - Store.f(o.get("ppc"))) > 0.5, "A per-axis cells kept for this scene (ppc %s / ppc_y %s)" % [str(o.get("ppc")), str(o.get("ppc_y"))])
	var rp := MapFit.ppc(rec_live)
	check(absf(Store.f(o.get("ppc")) - rp.x) < 0.01 and absf(Store.f(o.get("ppc_y")) - rp.y) < 0.01, "A the stamps = the session's record")
	check(not o.has("locked") and bool(_bg().get("locked")), "A the lock is back, no lock override")
	check((Play.items.get("_undo") as Array).size() == undo0 + 1, "A ONE Play undo step for the whole session")
	check(_map_hash(map_id) == h0, "A the map file was never written")
	check(hits["n"] >= 1 and int(Remote.map_rev) > rev0, "A the remote's map_rev is bumped (phones refresh)")
	var after := _pose_of(_bg())
	var after_d := _bg().duplicate(true)
	var st_after: Array = (_bg().get("stretch", [1, 1]) as Array).duplicate()
	check(absf(float(st_after[1]) - float(st_after[0])) > 0.001, "A the picture is stretched per axis now (%s)" % str(st_after))
	# undo / redo
	check(Play.items.undo(), "A undo")
	check(_pose_of(_bg()) == _pose_of(it0) and Play.items.map_override("bg").is_empty() and not _bg().has("ppc_y"), "A undo: the map's version again (%s)" % _pose_of(_bg()))
	check(Play.items.redo() and _pose_of(_bg()) == after, "A redo: aligned again")
	# live reload + restart keep it
	check(Play.reload_map_live(true) and _pose_of(Play.get_view().find_item("image", "bg")) == after, "A a live reload keeps the scene's alignment")
	Play.save_now()
	var st := _state(sc)
	check(((st.get("items", {}) as Dictionary).get("map_over", {}) as Dictionary).has("bg"), "A saved in state.json items.map_over")
	Play.stop()
	await frames(2)
	await _start(Campaigns.find_scene(str(sc["id"])))
	check(_pose_near(_bg(), after_d) and Play.items.map_override("bg").has("ppc_y") and Play.items.map_override("bg").has("grid_origin"), "A back after a restart (%s vs %s; %s)" % [_pose_of(_bg()), after, str(Play.items.map_override("bg"))])
	check(_map_hash(map_id) == h0, "A the map file is still unchanged")
	Play.map_picture_changed.disconnect(on_pic)
	if not was_wired:
		Remote.call("_unwire")
	Play.stop()
	await frames(2)

# ================================================================ B  keys, step back, cancel

func _test_b_keys_cancel() -> void:
	var pic := _picture("B bg")
	var sc := _scene("B", _doc(str(pic["id"])))
	await _start(sc)
	var tools := _tools()
	var it0 := _bg().duplicate(true)
	var undo0: int = (Play.items.get("_undo") as Array).size()
	check(bool(pv.call("start_align", "image", "bg")), "B start")
	var s := tools.fit.session
	s.press(Vector2(500, 400))
	s.motion(Vector2(540, 420))
	s.release(Vector2(540, 420))
	check(near(Store.v2(_bg().get("pos")), Vector2(77, 61)), "B dragged")
	_send_key(_key(KEY_Z, {"cmd": true}))
	check(tools.fit_running(), "B ⌘Z goes to the session (still running)")
	check(near(Store.v2(_bg().get("pos")), Vector2(37, 41)) and (Play.items.get("_undo") as Array).size() == undo0, "B ⌘Z = one step back inside the session (no Play undo)")
	var px := Play.get_view().get_px_size()
	_send_key(_key(KEY_RIGHT))
	check(near(Store.v2(_bg().get("pos")), Vector2(37 + px, 41), 0.001), "B arrow nudges 1 screen px (%s)" % str(_bg().get("pos")))
	_send_key(_key(KEY_RIGHT, {"shift": true}))
	check(near(Store.v2(_bg().get("pos")), Vector2(37 + 11.0 * px, 41), 0.001), "B ⇧arrow nudges 10 px")
	var tool0 := tools.tool
	var go0 := Play.items.grid_over.duplicate()
	_send_key(_key(KEY_G, {"shift": true}))
	check(Play.items.grid_over == go0, "B ⇧G is swallowed while aligning (no grid switch)")
	_send_key(_key(KEY_N))
	check(tools.tool == tool0, "B tool letters are off while aligning")
	Play.set_selected("pc1")
	_send_key(_key(KEY_H))
	check(not bool(Play.find_token("pc1").get("hidden", false)), "B H does nothing while aligning")
	_send_key(_key(KEY_B))
	check(bool(Play.tv["blackout"]) and tools.fit_running(), "B B (blackout) still works while aligning")
	Play.set_blackout(false)
	_send_key(_key(KEY_ESCAPE))
	check(not tools.fit_running(), "B Esc cancels")
	await frames(1)
	check(_pose_of(_bg()) == _pose_of(it0) and bool(_bg().get("locked")), "B everything back (pose, lock)")
	check(Play.items.map_override("bg").is_empty() and (Play.items.get("_undo") as Array).size() == undo0, "B no override, no undo step")
	check(not Play.is_tv_held() and not tools.is_busy(), "B TV released, not busy")
	check(pv.call("align_bar") == null, "B no bar after the session")
	Play.stop()
	await frames(2)

# ================================================================ C  live reload waits / a forced reload cancels

func _test_c_reload_busy() -> void:
	var pic := _picture("C bg")
	var sc := _scene("C", _doc(str(pic["id"])))
	await _start(sc)
	var tools := _tools()
	var it0 := _bg().duplicate(true)
	check(bool(pv.call("start_align", "image", "bg")), "C start")
	var s := tools.fit.session
	s.press(Vector2(500, 400))
	s.motion(Vector2(520, 400))
	s.release(Vector2(520, 400))
	var n0 := Play.live_reloads
	check(not Play.reload_map_live() and Play.live_reloads == n0, "C a live reload waits while aligning")
	check(Play.reload_map_live(true), "C a forced reload")
	await frames(1)
	check(not tools.fit_running() and not Play.is_tv_held(), "C the forced reload ended the session")
	check(_pose_of(_bg()) == _pose_of(it0) and bool(_bg().get("locked")) and Play.items.map_override("bg").is_empty(), "C the map's version after the reload")
	Play.stop()
	await frames(2)

# ================================================================ D  "Also save on the picture" + M6

func _test_d_save_on_picture() -> void:
	var pic := _picture("D bg")
	var pid := str(pic["id"])
	var sc := _scene("D", _doc(pid))
	# another map that uses the picture as its own-sized background
	var other := Library.create_item("map", "D other map", {"doc": _doc(pid)})
	await _start(sc)
	var tools := _tools()
	var h_this := _map_hash(str(sc["map_id"]))
	var h_other := _map_hash(str(other["id"]))
	check(not MapFit.has_align(Library.get_item(pid)), "D the picture has no record yet")
	check(bool(pv.call("start_align", "image", "bg")), "D start")
	var bar := pv.call("align_bar") as MapFitBar
	var cb := bar.option_box(PlayFit.SAVE_OPTION) if bar != null else null
	check(cb != null and not cb.button_pressed, "D \"Also save on the picture\" offered, default OFF (M5)")
	check(cb != null and cb.tooltip_text == I18n.t(PlayFit.SAVE_TIP) and cb.tooltip_text.contains("without undo"), "D its tooltip says: library change without undo")
	cb.button_pressed = true
	check(tools.fit.save_on_picture, "D opted in")
	var s := tools.fit.session
	s.press(Vector2(500, 400))
	s.motion(Vector2(509, 404))
	s.release(Vector2(509, 404))
	var pend0 := Library.align_questions_pending()
	tools.fit.done()
	await frames(3)
	var it := Library.get_item(pid)
	check(MapFit.has_align(it), "D the record is on the library picture")
	var rec := MapFit.record(it)
	var lr: Dictionary = tools.fit.last_result.get("record", {})
	check(not lr.is_empty() and MapFit.ppc(rec).distance_to(MapFit.ppc(lr)) < 0.01, "D the stored record = the session's")
	check(Library.align_questions_pending() > pend0, "D the M6 question asks about the other map")
	var qs := _questions()
	var txt := _texts(qs[0]) if not qs.is_empty() else ""
	check(txt.contains("D other map") and not txt.contains(str(Library.get_item(str(sc["map_id"])).get("name", "?")) + "\n"), "D the question lists the other map, never this one")
	check(not Play.items.map_override("bg").is_empty(), "D this scene got its override (the alignment is shown here)")
	check(Play.items.undo() and Play.items.map_override("bg").is_empty() and MapFit.has_align(Library.get_item(pid)), "D a Play undo keeps the library record (no undo — said in the UI)")
	await _close_questions()
	check(_map_hash(str(sc["map_id"])) == h_this and _map_hash(str(other["id"])) == h_other, "D no map file written (\"Not now\")")
	Play.stop()
	await frames(2)

# ================================================================ E  TV hold bookkeeping (window pixels: the pixel shot)

func _test_e_tv_hold() -> void:
	var pic := _picture("E bg")
	await _start(_scene("E", _doc(str(pic["id"]))))
	var tools := _tools()
	check(not Play.is_tv_held(), "E no hold before")
	Play.set_tv_hold("other", true)
	check(bool(pv.call("start_align", "image", "bg")) and Play.is_tv_held(PlayFit.HOLD_KEY) and Play.is_tv_held("other"), "E holds stack")
	tools.fit.done()
	await frames(1)
	check(not Play.is_tv_held(PlayFit.HOLD_KEY) and Play.is_tv_held("other"), "E Done releases only the session's hold")
	Play.set_tv_hold("other", false)
	check(not Play.is_tv_held() and not bool(Play.tv["freeze"]), "E all released, the GM's Freeze flag untouched")
	var src := FileAccess.get_file_as_string("res://play/play_fit.gd")
	check(src.contains("Play.set_tv_hold(HOLD_KEY, true)") and not src.contains("set_frozen("), "E the session freezes through the Play API, never the window directly")
	Play.stop()
	await frames(2)

# ================================================================ F  grid switches (M10)

func _test_f_grid_switches() -> void:
	var pic := _picture("F bg")
	var doc := _doc(str(pic["id"]))
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Upper")
	var sc := _scene("F", doc)
	await _start(sc)
	var v := Play.get_view()
	var map_id := str(sc["map_id"])
	var h0 := _map_hash(map_id)
	var pose0 := _pose_of(_bg())
	var undo0: int = (Play.items.get("_undo") as Array).size()
	check(Play.items.grid_shown() and Play.items.grid_on_tv(), "F grid shown + on the TV (the map's values)")
	check(Play.items.toggle_grid() and not Play.items.grid_shown(), "F Show grid → off")
	check(not bool(v.effective_grid().get("visible")) and bool(v.get_grid().get("visible")) and not v.get_grid_node().visible, "F only the drawing: doc.grid keeps visible = true")
	check(Play.items.export_state().get("grid_over", {}) == {"visible": false}, "F saved as items.grid_over")
	check(_pose_of(_bg()) == pose0 and Play.items.map_override("bg").is_empty() and _map_hash(map_id) == h0, "F never changes the alignment / the map file")
	check((Play.items.get("_undo") as Array).size() == undo0 + 1, "F one undo step")
	check(Play.items.undo() and Play.items.grid_shown() and Play.items.grid_over.is_empty() and v.get_grid_node().visible, "F undo")
	check(Play.items.redo() and not Play.items.grid_shown(), "F redo")
	# ⇧G in Play = Show grid (the play view's key path); G alone stays the fog polygon tool
	_send_key(_key(KEY_G, {"shift": true}))
	check(Play.items.grid_shown() and Play.items.grid_over.is_empty(), "F ⇧G shows the grid again")
	_send_key(_key(KEY_G))
	check(_tools().tool == "fog_poly", "F G is still the fog polygon tool")
	_tools().set_tool("select")
	# Grid on TV
	check(Play.items.toggle_grid_tv() and not Play.items.grid_on_tv() and Play.items.grid_shown(), "F Grid on TV → off (the GM keeps it)")
	check(v.get_grid_node().visibility_layer == MapView.LAYER_GM and v.get_grid_node().visible, "F the grid is GM-only now")
	check(Play.items.toggle_grid_tv() and Play.items.grid_on_tv() and Play.items.grid_over.is_empty(), "F Grid on TV → on (back to the map's look)")
	Play.items.toggle_grid()
	check(Play.items.toggle_grid_tv() and Play.items.grid_shown() and Play.items.grid_on_tv(), "F Grid on TV also shows a hidden grid")
	Play.items.set_grid_switches({"visible": false})
	# TV level view (GM peek) gets the same switches
	check(Play.tv_level.start(str(up["id"])) and Play.tv_level.view.get_grid_override() == {"visible": false}, "F the TV level view gets the scene's switches")
	Play.items.toggle_grid()
	check(Play.tv_level.view.get_grid_override().is_empty(), "F … and follows a toggle")
	Play.items.toggle_grid()
	Play.tv_level.stop()
	# live reload + restart
	check(Play.reload_map_live(true) and v.get_grid_override() == {"visible": false}, "F a live reload keeps the switch")
	Play.save_now()
	check(((_state(sc).get("items", {}) as Dictionary).get("grid_over", {}) as Dictionary) == {"visible": false}, "F state.json items.grid_over")
	Play.stop()
	await frames(2)
	check(Play.get_view().get_grid_override().is_empty(), "F no switch left on the live view after the scene")
	await _start(Campaigns.find_scene(str(sc["id"])))
	check(not Play.items.grid_shown() and Play.get_view().get_grid_override() == {"visible": false}, "F back after a restart")
	check(_map_hash(map_id) == h0, "F the map file is still unchanged")
	# the action menu has the two check rows
	var menu: PlayActionMenu = pv.call("action_menu")
	menu.open_map(Vector2(1800, 1300), Vector2(600, 400))
	await frames(1)
	var t := _texts(menu)
	check(t.contains(I18n.t("Show grid") + "  ⇧G") and t.contains(I18n.t("Grid on TV")) and t.contains(I18n.t("Align map …")), "F map menu: Show grid ⇧G, Grid on TV, Align map …")
	menu.close()
	Play.stop()
	await frames(2)

# ================================================================ G  refusals + M8

func _test_g_refusals_warning() -> void:
	var pic := _picture("G bg")
	var doc := _doc(str(pic["id"]))
	var tk := Model.token("Goblin")
	tk["id"] = "gob"
	tk["pos"] = [450, 350]   # on the picture
	doc["tokens"].append(tk)
	await _start(_scene("G", doc))
	var tools := _tools()
	# layer lock (this scene) → refused with the reason
	Play.items.set_frame_locked("map", true)
	var pf := tools.fit.preflight("image", "bg")
	check(str(pf["error"]).contains(MapLayers.label("map")), "G a locked Maps layer is refused with the reason (%s)" % str(pf["error"]))
	check(not bool(pv.call("start_align", "image", "bg")) and not tools.fit_running(), "G nothing starts")
	Play.items.set_frame_locked("map", false)
	# M8: a token on the picture → the question; the GM can continue
	pf = tools.fit.preflight("image", "bg")
	check(int((pf["warn"] as Dictionary).get("tokens", 0)) == 1 and not (pf["warn"] as Dictionary).has("walls"), "G M8: 1 token on the picture (the far one not)")
	check(PlayFit.warn_text(pf["warn"]).contains(I18n.t("1 token")), "G warning text")
	check(bool(pv.call("start_align", "image", "bg")) and tools.fit.question != null and not tools.fit_running(), "G the question opens first")
	check(tools.fit.confirm_question() and tools.fit_running(), "G continue → the session runs")
	tools.fit.cancel()
	await frames(1)
	# the picture's own grid type differs from the map grid: Play never switches the map grid
	MapFit.save(str(pic["id"]), MapFit.make("hex_h", Vector2(80, 80), Vector2(0, 0)))
	pf = tools.fit.preflight("image", "bg")
	check(str(pf["error"]).contains(I18n.t("Hex (rows)")), "G grid type mismatch refused with the reason (%s)" % str(pf["error"]))
	MapFit.clear(Library.get_item(str(pic["id"])))
	Library.save_item(Library.get_item(str(pic["id"])))
	# a gridless map
	Play.active_map()["grid"]["type"] = "none"
	Play.get_view().update_grid()
	check(not str(tools.fit.preflight("image", "bg")["error"]).is_empty() and not bool(pv.call("start_align", "image", "bg")), "G a gridless map is refused")
	Play.stop()
	await frames(2)

# ================================================================ H  objects + scene items (uniform)

func _test_h_objects_items() -> void:
	var pic := _picture("H bg")
	var crate := _crate()
	var cid := str(crate["id"])
	var sc := _scene("H", _doc(str(pic["id"]), cid))
	await _start(sc)
	var v := Play.get_view()
	var tools := _tools()
	var h0 := _map_hash(str(sc["map_id"]))
	await frames(2)
	var sc0 := Store.f(v.find_item("object", "mo1").get("scale", 1.0), 1.0)
	check(bool(pv.call("start_align", "object", "mo1")) and tools.fit_running(), "H map object: session")
	var s := tools.fit.session
	check(s.uniform_only and not s.refine_ok(), "H objects: uniform only (Refine disabled)")
	var bar := pv.call("align_bar") as MapFitBar
	check(bar != null and bar.option_box(PlayFit.SAVE_OPTION) == null, "H no \"save on the picture\" for objects")
	check(s.next() and s.step == MapFitSession.SIZE, "H SIZE step")
	var c0 := Store.v2(v.find_item("object", "mo1").get("pos"))
	s.set_two_mode(true)
	s.press(c0 + Vector2(-25, -25))
	s.release(c0 + Vector2(-25, -25))
	s.press(c0 + Vector2(0, 0))
	check(not s.two_mode, "H Two crossings applied")
	tools.fit.done()
	await frames(1)
	var o := Play.items.map_override("mo1")
	check(absf(Store.f(o.get("scale", 0.0)) - sc0 * 4.0) < 0.01 * sc0, "H aligned ×4 for this scene (%s vs %s)" % [str(o.get("scale")), sc0])
	check(_map_hash(str(sc["map_id"])) == h0, "H the map file stays")
	check(Play.items.undo() and absf(Store.f(v.find_item("object", "mo1").get("scale", 1.0), 1.0) - sc0) < 0.0001, "H one undo step")
	# a picture placed during play (scene item)
	var e := Play.items.place(cid, Vector2(1500, 900), "prop")
	var id := str(e["id"])
	await frames(2)
	var p0 := Store.v2(Play.items.find(id).get("pos"))
	var undo0: int = (Play.items.get("_undo") as Array).size()
	check(bool(pv.call("start_align", "runtime", id)) and tools.fit.session.uniform_only, "H scene item: uniform session")
	s = tools.fit.session
	s.press(p0)
	s.motion(p0 + Vector2(12, 5))
	s.release(p0 + Vector2(12, 5))
	check(near(Store.v2(Play.items.find(id).get("pos")), p0 + Vector2(12, 5), 0.01), "H live preview")
	var saved: Array = Play.items.export_state()["list"]
	var sv: Dictionary = saved.filter(func(x: Dictionary) -> bool: return str(x.get("id", "")) == id)[0]
	check(near(Store.v2(sv.get("pos")), p0, 0.01), "H a save meanwhile writes the item as it was (fit_base)")
	tools.fit.done()
	await frames(1)
	check(near(Store.v2(Play.items.find(id).get("pos")), p0 + Vector2(12, 5), 0.01) and (Play.items.get("_undo") as Array).size() == undo0 + 1, "H committed as ONE step")
	check(Play.items.fit_base.is_empty(), "H fit_base cleared")
	check(Play.items.undo() and near(Store.v2(Play.items.find(id).get("pos")), p0, 0.01), "H undo")
	Play.stop()
	await frames(2)

# ================================================================ I  old format

func _test_i_old_format() -> void:
	var pic := _picture("I bg")
	var sc := _scene("I", _doc(str(pic["id"])))
	await _start(sc)
	Play.save_now()
	Play.stop()
	await frames(2)
	var st := _state(sc)
	# a wave-10 state: items with a map_over of the old shape (pos / scale / fit only), no grid_over
	st["items"] = {"version": 1, "list": [], "map_over": {"bg": {"kind": "image", "level": "main", "pos": [12.0, 14.0], "scale": 1.25, "fit": "free"}}}
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	await _start(Campaigns.find_scene(str(sc["id"])))
	check(near(Store.v2(_bg().get("pos")), Vector2(12, 14)) and is_equal_approx(Store.f(_bg().get("scale")), 1.25), "I the old override applies")
	check(not _bg().has("ppc_y") and Play.items.grid_over.is_empty() and Play.items.grid_shown(), "I no new keys stamped, no grid switch")
	var ex := Play.items.export_state()
	check(not ex.has("grid_over") and not ((ex["map_over"] as Dictionary)["bg"] as Dictionary).has("ppc_y"), "I exported unchanged")
	# a broken grid_over is ignored
	Play.save_now()
	Play.stop()
	await frames(2)
	st = _state(sc)
	(st["items"] as Dictionary)["grid_over"] = "nonsense"
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	await _start(Campaigns.find_scene(str(sc["id"])))
	check(Play.items.grid_over.is_empty(), "I a broken grid_over is ignored")
	Play.stop()
	await frames(2)

# ================================================================ J  entry points

func _test_j_entries() -> void:
	var pic := _picture("J bg")
	var crate := _crate()
	await _start(_scene("J", _doc(str(pic["id"]), str(crate["id"]))))
	var tools := _tools()
	for kind: String in ["image", "object"]:
		var id := "bg" if kind == "image" else "mo1"
		var labels: Array = PlayOutlinerSource.map_item_menu(kind, id).filter(func(x: Variant) -> bool: return x != null).map(func(x: Array) -> String: return str(x[0]))
		check(labels.count(I18n.t("Align map …")) == 1 and not labels.has(I18n.t("Align to grid …")), "J %s menu: ONE \"Align map …\"" % kind)
	var e := Play.items.place(str(crate["id"]), Vector2(1500, 900), "prop")
	var il: Array = PlayOutlinerSource.item_menu(str(e["id"])).filter(func(x: Variant) -> bool: return x != null).map(func(x: Array) -> String: return str(x[0]))
	check(il.count(I18n.t("Align map …")) == 1, "J scene item menu: ONE \"Align map …\"")
	check(PlayFit.target_at(Vector2(300, 300)) == {"kind": "image", "id": "bg"} and PlayFit.target_at() == {"kind": "image", "id": "bg"}, "J the map menu aligns the picture under the pointer / the background")
	# D10: ⌘click on the locked background → its menu → "Align map …"
	var got := {"kind": ""}
	var cb := func(k: String, i: String, _p: Vector2, _s: Vector2) -> void:
		got["kind"] = k
		got["id"] = i
	tools.item_menu_requested.connect(cb)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.meta_pressed = true
	tools.call("_on_map_input", mb, Vector2(300, 300))
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	tools.call("_on_map_input", up, Vector2(300, 300))
	tools.item_menu_requested.disconnect(cb)
	check(str(got["kind"]) == "image" and str(got.get("id", "")) == "bg", "J D10 ⌘click picks the locked background (%s)" % str(got))
	var entry: Array = []
	for x: Variant in PlayOutlinerSource.map_item_menu("image", "bg"):
		if x != null and str((x as Array)[0]) == I18n.t("Align map …"):
			entry = x
	check(not entry.is_empty(), "J its menu has the entry")
	if not entry.is_empty():
		(entry[2] as Callable).call()
		check(tools.fit_running() and str(tools.fit.target.get("id", "")) == "bg", "J … and it starts the tool")
		tools.fit.cancel()
	await frames(1)
	Play.stop()
	await frames(2)
	# the grid note of a picture scene with an estimated grid: its dialog offers "Align map …"
	var est := _picture("J est")
	var ei := Library.get_item(str(est["id"]))
	(ei["meta"] as Dictionary)["grid_guess"] = 70
	(ei["meta"] as Dictionary).erase("grid_px")
	(ei["meta"] as Dictionary).erase("grid_source")
	Library.save_item(ei)
	var c := Campaigns.create_campaign("FP J picture")
	var se := Campaigns.create_session(str(c["id"]), "S1")
	var psc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Picture")
	psc["map_id"] = str(est["id"])
	Campaigns.save_scene(psc)
	Play.start_scene(Campaigns.find_scene(str(psc["id"])))
	await frames(4)
	check(str(pv.call("grid_note_text")).contains("Align map …") and not str(pv.call("grid_note_text")).contains("(G)"), "J the grid note text points to \"Align map …\" (not the grid tool)")
	var d: AcceptDialog = pv.call("_explain_grid")
	check(d != null and d.get_ok_button().text == I18n.t("Align map …"), "J the grid note dialog's button is \"Align map …\"")
	if d != null:
		d.get_ok_button().pressed.emit()
		await frames(2)
		check(tools.fit_running() and str(tools.fit.target.get("id", "")) == "picture-" + str(est["id"]), "J … it starts on the picture")
		tools.fit.cancel()
	await frames(1)
	Play.stop()
	await frames(2)

# ================================================================ K  the view goes away mid-session

func _test_k_view_gone() -> void:
	var pic := _picture("K bg")
	await _start(_scene("K", _doc(str(pic["id"]))))
	var it0 := _bg().duplicate(true)
	check(bool(pv.call("start_align", "image", "bg")), "K start")
	var s := _tools().fit.session
	s.press(Vector2(500, 400))
	s.motion(Vector2(530, 400))
	s.release(Vector2(530, 400))
	Play.claim_view(null)
	pv.queue_free()
	pv = null
	await frames(3)
	check(not Play.is_tv_held(), "K the TV hold ended")
	check(_pose_of(_bg()) == _pose_of(it0) and bool(_bg().get("locked")), "K the picture is back (pose, lock)")
	check(Play.items.map_override("bg").is_empty(), "K nothing written")
	await _ensure_view()
	Play.stop()
	await frames(2)

# ================================================================ fitplay-fix helpers

## A picture made with a known square lattice (P px per cell, a crossing at A), unique content.
func _lattice_picture(tag: String, P: Vector2, A: Vector2, size: Vector2i = Vector2i(1000, 800)) -> String:
	_n += 1
	var im: Image = H.call("make_picture", "square", P, A, size, _n % 2 == 0)
	im.set_pixel(1, 1, Color8(_n % 256, (_n * 13) % 256, 77))
	var p := _dir.path_join("%s-%d.png" % [tag, _n])
	im.save_png(p)
	return str(Library.import_file(p, {"category": "map_image"})["id"])


## A scene whose map IS the library picture (wrapped on the fly).
func _picture_scene(title: String, pic_id: String) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("FP %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = pic_id
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _start_node(sc: Dictionary, kind: String, id: String) -> void:
	Play.start_scene(sc)
	await frames(2)
	await _ensure_view()
	await frames(2)
	for i in 40:
		var n := Play.get_view().get_item_node(kind, id)
		if n != null and ((n is MapImage and (n as MapImage).get_size().x > 0.0) or (n is MapObject and not (n as MapObject).is_placeholder())):
			break
		await frames(1)


## Worst distance (map px) of the picture's square lattice nodes (A + P·(i, j)) from the scene grid's crossings.
func _lattice_err(node: Node2D, P: Vector2, A: Vector2, grid: Dictionary, natural: Vector2) -> float:
	if node == null:
		return INF
	var px := Store.f(grid.get("px", 100.0))
	var off := Store.v2(grid.get("offset", [0, 0]))
	var worst := 0.0
	for j in range(0, int(natural.y / P.y)):
		for i in range(0, int(natural.x / P.x)):
			var m := node.transform * (A + P * Vector2(i, j))
			var q := (m - off) / px
			worst = maxf(worst, (q - q.round()).length() * px)
	return worst


func _grid_same(a: Dictionary, b: Dictionary) -> bool:
	return is_equal_approx(Store.f(a.get("px")), Store.f(b.get("px"))) and near(Store.v2(a.get("offset", [0, 0])), Store.v2(b.get("offset", [0, 0])), 0.001)


func _xf_near(a: Transform2D, b: Transform2D) -> bool:
	return near(a.origin, b.origin, 0.001) and near(a.x, b.x, 0.00001) and near(a.y, b.y, 0.00001)

# ================================================================ L  legacy picture scene + save on the picture (finding 1)

func _test_l_legacy_hold_restart() -> void:
	var P := Vector2(80, 80)
	var A := Vector2(23, 31)
	var pid := _lattice_picture("L legacy", P, A)
	var it := Library.get_item(pid)
	MapFit.clear(it)
	var meta: Dictionary = it["meta"]
	meta["grid_px"] = 90.0      # a WRONG legacy grid with a crossing — the GM fits the picture onto it
	meta["grid_origin"] = [5.0, 9.0]
	meta["grid_source"] = "file"
	meta.erase("grid_type")
	Library.save_item(it)
	var img_id := "picture-" + pid
	var sc := _picture_scene("L", pid)
	await _start_node(sc, "image", img_id)
	var v := Play.get_view()
	var g0 := v.get_grid().duplicate(true)
	check(is_equal_approx(Store.f(g0.get("px")), 90.0) and near(Store.v2(g0.get("offset")), Vector2(5, 9)), "L the legacy wrap: grid 90 through the crossing (5, 9) (%s)" % str(g0))
	check(bool(pv.call("start_align", "image", img_id)), "L start")
	var bar := pv.call("align_bar") as MapFitBar
	var cb := bar.option_box(PlayFit.SAVE_OPTION) if bar != null else null
	check(cb != null, "L \"Also save on the picture\" offered")
	if cb != null:
		cb.button_pressed = true
	var s := _tools().fit.session
	var natural := (v.get_item_node("image", img_id) as MapImage).get_size()
	var ideal := s.pose.duplicate(true)
	check(MapFit.place(ideal, natural, MapFit.make("square", P, A), v.get_grid()), "L place")
	s.pose = ideal
	s.call("_emit_pose")
	_tools().fit.done()
	await frames(3)
	await _close_questions()
	check(MapFit.has_align(Library.get_item(pid)), "L the record is on the library picture")
	check(not Play.picture_hold.is_empty(), "L the running scene is held on its old wrap")
	var xf := (v.get_item_node("image", img_id) as Node2D).transform
	check(_grid_same(v.get_grid(), g0), "L grid unchanged after Done (%s)" % str(v.get_grid()))
	check(_lattice_err(v.get_item_node("image", img_id), P, A, v.get_grid(), natural) < 0.05, "L exact after Done")
	check(Play.reload_map_live(true), "L a forced live reload")
	await frames(2)
	v = Play.get_view()
	check(_grid_same(v.get_grid(), g0), "L live reload: the grid keeps the held crossing (%s)" % str(v.get_grid()))
	check(_lattice_err(v.get_item_node("image", img_id), P, A, v.get_grid(), natural) < 0.05, "L live reload: exact")
	for round_i in 2:
		Play.save_now()
		Play.stop()
		await frames(2)
		await _start_node(Campaigns.find_scene(str(sc["id"])), "image", img_id)
		v = Play.get_view()
		var n := v.get_item_node("image", img_id) as Node2D
		check(_grid_same(v.get_grid(), g0), "L restart %d: grid %s/%s -> %s/%s" % [round_i + 1, str(g0.get("px")), str(g0.get("offset")), str(v.get_grid().get("px")), str(v.get_grid().get("offset"))])
		check(n != null and _xf_near(n.transform, xf), "L restart %d: the picture where Done put it" % (round_i + 1))
		check(_lattice_err(n, P, A, v.get_grid(), natural) < 0.05, "L restart %d: lattice exact (worst %.4f px)" % [round_i + 1, _lattice_err(n, P, A, v.get_grid(), natural)])
	# the TV level view takes the same wrap item (a picture scene has one level — the item is handed over anyway)
	check(str(Play.shown_picture_item().get("id", "")) == pid and Play.shown_picture_item().get("meta", {}).get("grid_px") == 90.0, "L Play.shown_picture_item() = the held item")
	check(v.wrap_item.get("meta", {}).get("grid_px") == 90.0, "L the live view was wrapped from the held item")
	Play.stop()
	await frames(2)

# ================================================================ M  map menu target (finding 2)

func _test_m_menu_target() -> void:
	var pic := _picture("M bg")
	var pid2 := _lattice_picture("M placed", Vector2(70, 70), Vector2(5, 5), Vector2i(600, 500))
	var pid3 := _lattice_picture("M object", Vector2(60, 60), Vector2(5, 5), Vector2i(400, 300))
	var doc := _doc(str(pic["id"]))
	var o := Model.map_object(pid3)
	o["id"] = "mapobj"
	o["layer"] = "ground"   # the first sub-layer = the Maps layer
	o["pos"] = [400.0, 1200.0]
	o["locked"] = true
	doc["objects"].append(o)
	await _start(_scene("M", doc))
	var tools := _tools()
	var e := Play.items.place(pid2, Vector2(1400, 600), "map")
	await frames(3)
	var rid := str(e.get("id", ""))
	var d := Play.items.find(rid)
	check(str(d.get("frame", "")) == "map" and bool(d.get("locked", false)), "M a map picture placed during play: Maps layer, locked (%s / %s)" % [str(d.get("frame")), str(d.get("locked"))])
	var at := Play.get_view().item_bounds("runtime", rid).get_center()
	# the right-click there opens the MAP menu (locked items are not picked) …
	var got := {"kind": "map-menu"}
	var cb := func(k: String, i: String, _p: Vector2, _s: Vector2) -> void:
		got["kind"] = k
		got["id"] = i
	tools.item_menu_requested.connect(cb)
	tools.call("_context", at)
	tools.item_menu_requested.disconnect(cb)
	check(str(got["kind"]) == "map-menu", "M right-click on the locked scene picture opens the map menu (%s)" % str(got))
	# … whose "Align map …" now aligns the picture under the pointer, not the background
	check(PlayFit.target_at(at) == {"kind": "runtime", "id": rid}, "M target = the locked scene map picture (%s)" % str(PlayFit.target_at(at)))
	var menu: PlayActionMenu = pv.call("action_menu")
	menu.open_map(at, Vector2(600, 400))
	await frames(1)
	var started := false
	for b: Button in menu.find_children("*", "Button", true, false):
		if b.text.begins_with(I18n.t("Align map …")):
			b.pressed.emit()
			started = true
			break
	await frames(1)
	check(started and tools.fit_running() and tools.fit.target == {"kind": "runtime", "id": rid}, "M the map menu's \"Align map …\" starts on the scene picture (%s)" % str(tools.fit.target))
	check(tools.fit_running() and not bool(Play.items.find(rid).get("locked", true)), "M its own lock is lifted while aligning")
	tools.fit.cancel()
	await frames(1)
	check(bool(Play.items.find(rid).get("locked", false)), "M … and back after Cancel")
	# a locked map OBJECT on the Maps layer
	var ob := Play.get_view().item_bounds("object", "mapobj").get_center()
	check(PlayFit.target_at(ob) == {"kind": "object", "id": "mapobj"}, "M target = the locked map object on the Maps layer (%s)" % str(PlayFit.target_at(ob)))
	check(bool(pv.call("align_map_at", ob)) and tools.fit.target == {"kind": "object", "id": "mapobj"}, "M align_map_at starts on the map object")
	tools.fit.cancel()
	await frames(1)
	# elsewhere on the picture: the background; a prop over the background is never the target
	var crate := _crate()
	var pe := Play.items.place(str(crate["id"]), Vector2(300, 300), "prop")
	check(not pe.is_empty(), "M a prop placed over the background")
	check(PlayFit.target_at(Vector2(300, 300)) == {"kind": "image", "id": "bg"}, "M a prop is skipped: the background under it (%s)" % str(PlayFit.target_at(Vector2(300, 300))))
	check(PlayFit.target_at() == {"kind": "image", "id": "bg"}, "M no point: the background")
	Play.stop()
	await frames(2)

# ================================================================ N  estimated grid + grid note (finding 3)

func _test_n_estimated_note() -> void:
	var est := _picture("N est")
	var ei := Library.get_item(str(est["id"]))
	(ei["meta"] as Dictionary)["grid_guess"] = 70
	(ei["meta"] as Dictionary).erase("grid_px")
	(ei["meta"] as Dictionary).erase("grid_source")
	MapFit.clear(ei)
	Library.save_item(ei)
	var img_id := "picture-" + str(est["id"])
	await _start_node(_picture_scene("N", str(est["id"])), "image", img_id)
	await frames(2)
	var v := Play.get_view()
	var note := pv.get("_grid_note") as Control
	check(not Play.items.grid_shown() and note != null and note.visible, "N estimated: grid hidden, the grid note shows")
	var undo0: int = (Play.items.get("_undo") as Array).size()
	var dlg: AcceptDialog = pv.call("_explain_grid")
	dlg.get_ok_button().pressed.emit()
	await frames(2)
	check(_tools().fit_running() and str(_tools().fit.target.get("id", "")) == img_id, "N the note's \"Align map …\" starts on the picture")
	var s := _tools().fit.session
	s.press(Vector2(400, 300))
	s.motion(Vector2(417, 309))
	s.release(Vector2(417, 309))
	_tools().fit.done()
	await frames(2)
	check(bool(_tools().fit.last_result.get("committed", false)) and bool(_tools().fit.last_result.get("grid_shown", false)), "N committed + the grid shown")
	check(Play.items.grid_shown() and v.get_grid_node().visible and Play.items.grid_on_tv(), "N the grid is visible now (GM + TV) for this scene")
	check(not bool(v.get_grid().get("visible", true)), "N only the scene switch: doc.grid stays as wrapped")
	check((Play.items.get("_undo") as Array).size() == undo0 + 1, "N ONE undo step (alignment + grid)")
	check(not note.visible, "N the grid note is gone")
	check(Play.items.undo(), "N undo")
	await frames(1)
	check(not Play.items.grid_shown() and Play.items.map_override(img_id).is_empty(), "N undo: grid hidden again, no override")
	check(note.visible, "N undo: the grid note is back")
	check(Play.items.redo() and Play.items.grid_shown() and not note.visible, "N redo: aligned + grid + no note")
	# a picture scene whose grid is KNOWN gets no grid switch from an alignment
	Play.stop()
	await frames(2)
	var pid := _lattice_picture("N known", Vector2(80, 80), Vector2(23, 31))
	var ki := Library.get_item(pid)
	(ki["meta"] as Dictionary)["grid_px"] = 80.0
	(ki["meta"] as Dictionary)["grid_source"] = "file"
	Library.save_item(ki)
	await _start_node(_picture_scene("N2", pid), "image", "picture-" + pid)
	Play.items.set_grid_switches({"visible": false})   # the GM hid it on purpose
	var u1: int = (Play.items.get("_undo") as Array).size()
	check(not PlayFit.grid_hidden_by_note("picture-" + pid), "N a known grid hidden by the GM is not the note's case")
	check(bool(pv.call("start_align", "image", "picture-" + pid)), "N2 start")
	s = _tools().fit.session
	s.press(Vector2(400, 300))
	s.motion(Vector2(410, 300))
	s.release(Vector2(410, 300))
	_tools().fit.done()
	await frames(1)
	check(not Play.items.grid_shown() and (Play.items.get("_undo") as Array).size() == u1 + 1, "N2 the GM's hidden grid stays hidden")
	Play.stop()
	await frames(2)

# ================================================================ O  save on the picture for a placed map picture (finding 4)

func _test_o_save_placed_map() -> void:
	var P := Vector2(80, 80)
	var A := Vector2(23, 31)
	var pid := _lattice_picture("O placed", P, A)
	var it := Library.get_item(pid)
	MapFit.clear(it)
	(it["meta"] as Dictionary)["ppc"] = 200.0   # drawn with 200 px per cell before (file name "200dpi" …)
	Library.save_item(it)
	var bg := _picture("O bg")
	var crate := _crate()
	await _start(_scene("O", _doc(str(bg["id"]))))
	var v := Play.get_view()
	var tools := _tools()
	# a prop: no option (not a map picture)
	var pe := Play.items.place(str(crate["id"]), Vector2(1700, 300), "prop")
	await frames(2)
	check(bool(pv.call("start_align", "runtime", str(pe["id"]))), "O prop start")
	var bar := pv.call("align_bar") as MapFitBar
	check(bar != null and bar.option_box(PlayFit.SAVE_OPTION) == null, "O no \"save on the picture\" for a prop")
	tools.fit.cancel()
	await frames(1)
	# the map picture placed during play on the Maps layer
	var e := Play.items.place(pid, Vector2(900, 700), "map")
	var rid := str(e.get("id", ""))
	await frames(3)
	check(absf(MapAssets.ppc(pid) - 200.0) < 0.01, "O sized by 200 px per cell before")
	var b_before := v.item_bounds("runtime", rid)
	var undo0: int = (Play.items.get("_undo") as Array).size()
	check(bool(pv.call("start_align", "runtime", rid)) and tools.fit.session.uniform_only, "O map picture placed during play: uniform session")
	bar = pv.call("align_bar") as MapFitBar
	var cb := bar.option_box(PlayFit.SAVE_OPTION) if bar != null else null
	check(cb != null and not cb.button_pressed, "O \"Also save on the picture\" offered, default off (M5)")
	if cb != null:
		cb.button_pressed = true
	var s := tools.fit.session
	var natural := MapAssets.image_size(pid)
	var ideal := s.pose.duplicate(true)
	check(MapFit.place(ideal, natural, MapFit.make("square", P, A), v.get_grid()), "O place")
	s.pose = ideal
	s.call("_emit_pose")
	await frames(1)
	var b_aligned := v.item_bounds("runtime", rid)
	tools.fit.done()
	await frames(3)
	await _close_questions()
	var rec := MapFit.record(Library.get_item(pid))
	check(MapFit.has_align(Library.get_item(pid)), "O the record is on the library picture")
	check(MapFit.ppc(rec).distance_to(P) < 0.02 and bool(rec.get("aspect_lock", false)), "O uniform record, aspect lock on (%s)" % str(rec))
	check(MapFit.offset_distance(MapFit.offset(rec), A, P, "square") < 0.05, "O the record = the picture's true lattice (%s)" % str(MapFit.offset(rec)))
	check(absf(MapAssets.ppc(pid) - P.x) < 0.02, "O the picture's cells now size every copy (%s)" % str(MapAssets.ppc(pid)))
	var b_after := v.item_bounds("runtime", rid)
	check(near(b_after.position, b_aligned.position, 0.05) and near(b_after.size, b_aligned.size, 0.05), "O the item keeps its aligned look (%s vs %s)" % [str(b_after), str(b_aligned)])
	check(absf(Store.f(Play.items.find(rid).get("scale", 0.0)) - 1.0) < 0.001, "O aligned at scale 1 of the picture's own cells (%s)" % str(Play.items.find(rid).get("scale")))
	check((Play.items.get("_undo") as Array).size() == undo0 + 1, "O ONE undo step")
	check(Play.items.undo(), "O undo")
	await frames(2)
	var b_undo := v.item_bounds("runtime", rid)
	check(near(b_undo.position, b_before.position, 0.05) and near(b_undo.size, b_before.size, 0.05), "O undo: exactly the look before the session (%s vs %s)" % [str(b_undo), str(b_before)])
	check(MapFit.has_align(Library.get_item(pid)), "O undo keeps the library record (no undo — said in the UI)")
	Play.stop()
	await frames(2)
