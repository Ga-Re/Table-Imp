extends Node
## wave 11 integrate: the cross-step wiring of "Align map …" through the REAL entry points — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w11_test.gd
## One chain per grid type (square, hex_h, iso), each with a generated picture whose OWN lattice is known:
##  A  import preview row (LibImportPanel, Maps row) → its "Align …" button opens LibAlignDialog → an exact 3-step
##     alignment (OFFSET drag, SIZE radial drag, REFINE handle pull; hex / iso through the bar's grid type) → Done fills the
##     row → the import stores the record on the picture (meta.align + legacy grid_px / grid_type / grid_source synced, no
##     grid detection)
##  B  "New map from image" (LibNewMapPanel) adopts the record + grid type: the map grid lies exactly on the picture's own
##     lattice; a second map from the same picture; a picture scene (scene.map_id = the picture) with saved play state
##  C  the scene in Play: "Align map …" on the locked background through the real play view = only this scene (M5): a
##     scene override, ONE Play undo step, the map file hash never changes; M7 the TV is held (the GM's Freeze untouched;
##     GM Freeze on before → still on after) and nothing of the tool can reach the TV (gizmo on the tool layer under the
##     GM-only overlay, helper grid GM-only, loupe mask without the tool layer, bar / loupe inside the GM view);
##     M10 "Show grid" / "Grid on TV" / ⇧G never change the pose, the map file or the library record
##  D  opt-in "Also save on the picture" (Refine pull): the record lands on the picture (no undo: a Play ⌘Z keeps it);
##     the M6 question lists the OTHER map and the held picture scene (never this map); "Update" rewrites the other map
##     onto the new record and drops the picture scene's hold; this map's file is still unchanged
##  E  map editor: "Apply the picture's alignment" on the first map (one undo step, the grid follows the NEW record);
##     ⇧G hide / show keeps the pose, stamps and the library record; library map "Align map …" (open_align) starts the
##     session on that map's background
##  F  old format: a wave-10 map file + a wave-10 state.json open in Play and the editor unchanged (no keys stamped, the
##     map file hash unchanged, grid switches leave no trace when switched back), an unaligned picture keeps the legacy
##     new-map path
## The windowed TV pixel proof of the same chain (picture scenes, hex + iso): tests/integrate_w11_pixel_shot.gd.

var failures := 0
var _checks := 0
var _n := 0
var _dir := ""
var pv: Control
var ed: MapEditorView
var H: GDScript = load("res://tests/fitsession_host.gd")

const NAT := Vector2(1000, 800)
const CHAINS := {
	"square": {"ppc": Vector2(76, 84), "anchor": Vector2(17, 29)},
	"hex_h": {"ppc": Vector2(88, 96), "anchor": Vector2(21, 13)},
	"iso": {"ppc": Vector2(120, 66), "anchor": Vector2(9, 27)},
}


func check(cond: bool, msg: String) -> void:
	_checks += 1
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
	_dir = App.cache_dir("integrate_w11_test")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var only := OS.get_environment("IW11_TYPES")   # e.g. "iso" (debugging); empty = all three
	for t: String in CHAINS.keys():
		if only.is_empty() or only.split(",").has(t):
			await _chain(t)
	await _test_f_old_format()
	await _close_questions()
	Play.stop()
	await frames(2)
	if pv != null and is_instance_valid(pv):
		Play.claim_view(null)
		pv.queue_free()
	if ed != null and is_instance_valid(ed):
		ed.queue_free()
	await frames(2)
	print("integrate_w11_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ helpers

func _png(name: String, type: String, ppc: Vector2, anchor: Vector2) -> String:
	_n += 1
	var im: Image = H.call("make_picture", type, ppc, anchor, Vector2i(NAT), _n % 2 == 0)
	im.set_pixel(1, 1, Color8((_n * 31) % 256, (_n * 7) % 256, 201))   # unique content (the library de-duplicates)
	var p := _dir.path_join("%s-%d.png" % [name, _n])
	im.save_png(p)
	return p


func _import(paths: PackedStringArray, opts: Dictionary) -> Dictionary:
	var res: Array = [{}]
	var cb := func(r: Dictionary) -> void: res[0] = r
	Library.import_finished.connect(cb, CONNECT_ONE_SHOT)
	Library.import_paths(paths, opts)
	var t0 := Time.get_ticks_msec()
	while (res[0] as Dictionary).is_empty() and Time.get_ticks_msec() - t0 < 30000:
		await get_tree().process_frame
	await Library.wait_idle()
	return res[0]


func _scene(title: String, map_id: String) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("IW11 %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _map_hash(map_id: String) -> String:
	var p := Library.doc_path(map_id)
	return FileAccess.get_sha256(p) if FileAccess.file_exists(p) else "missing"


func _ensure_view() -> void:
	if pv != null and is_instance_valid(pv):
		return
	pv = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 860)
	add_child(pv)
	await frames(3)


func _start(sc: Dictionary, image_id: String) -> void:
	Play.start_scene(sc)
	await frames(2)
	await _ensure_view()
	await frames(2)
	for i in 60:
		var n := Play.get_view().get_item_node("image", image_id) as MapImage
		if n != null and n.get_size().x > 0.0:
			break
		await frames(1)


func _tools() -> PlayTools:
	return pv.get("tools") as PlayTools


func _key(code: Key, mods: Dictionary = {}) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.meta_pressed = bool(mods.get("cmd", false))
	e.shift_pressed = bool(mods.get("shift", false))
	return e


func _send_key(e: InputEventKey) -> void:
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)


func _pose_of(d: Dictionary) -> String:
	return var_to_str([d.get("pos"), d.get("scale"), d.get("stretch"), d.get("rotation"), d.get("flip_h"), d.get("flip_v"), d.get("ppc"), d.get("ppc_y"), d.get("grid_origin")])


func _meta_json(pic_id: String) -> String:
	return JSON.stringify(Library.get_item(pic_id).get("meta", {}))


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


## Largest distance (map px) between the picture's lattice (record `rec`, ORIGINAL picture px) placed by `pose` and the
## map grid, both directions, over the whole picture.
func _lattice_err(pose: Dictionary, rec: Dictionary, grid: Dictionary, nat: Vector2) -> float:
	var xf := MapFit.xform(pose, nat)
	var inv := xf.affine_inverse()
	var e := 0.0
	for i in 7:
		for j in 7:
			var l := Vector2(nat.x * (0.08 + 0.84 * i / 6.0), nat.y * (0.08 + 0.84 * j / 6.0))
			var m := xf * MapFit.record_node(rec, l)
			e = maxf(e, m.distance_to(MapGeo.lattice_node(m, grid)))
			var sn := MapGeo.lattice_node(xf * l, grid)
			var tn := MapFit.record_node(rec, inv * sn)
			e = maxf(e, (xf * tn).distance_to(sn))
	return e


## An exact alignment of a running session onto the true record `rec`: OFFSET drag (a record node onto the crosshair),
## SIZE radial drag (the x factor), REFINE handle pull (the y factor). The session is left running (Done is the caller's).
func _align_exact(s: MapFitSession, rec: Dictionary) -> void:
	var G := MapGeo.grid_px(s.grid)
	var q := s.quarter()
	var nat := s.natural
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


## Is `node` culled for a viewport with cull `mask`? (Godot draws an item only if it AND every CanvasItem parent share a
## bit with the mask — §5.)
func _culled_for(node: Node, mask: int) -> bool:
	var n := node
	while n != null:
		if n is CanvasItem and ((n as CanvasItem).visibility_layer & mask) == 0:
			return true
		if n is Viewport:
			return false
		n = n.get_parent()
	return false

# ================================================================ one chain per grid type

func _chain(type: String) -> void:
	var tag := "[%s]" % type
	var ppc: Vector2 = CHAINS[type]["ppc"]
	var anchor: Vector2 = CHAINS[type]["anchor"]
	var truth := MapFit.make(type, ppc, anchor, false)
	# ------------------------------------------------------------ A  import preview → Align … → record on the picture
	var path := _png("W11 %s harbour" % type, type, ppc, anchor)
	var panel := LibImportPanel.new()
	add_child(panel)
	panel.setup(PackedStringArray([path]), {"view_key": "library"})
	var t0 := Time.get_ticks_msec()
	while not panel.scan_done() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	await frames(3)
	panel.set_frame(path, "map")
	check(bool(panel.row_info(path).get("align_button", false)), "A%s the Maps row of the import preview has the Align button" % tag)
	var dlg := panel.open_align(path)
	check(dlg != null, "A%s the row's Align button opens the alignment dialog" % tag)
	if dlg == null:
		panel.queue_free()
		return
	t0 = Time.get_ticks_msec()
	while not dlg.is_ready_to_align() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	check(dlg.is_ready_to_align() and dlg.host != null and dlg.host.loupe != null and dlg.host.bar != null, "A%s the dialog runs the 3-step session (bar + loupe)" % tag)
	if MapGeo.grid_type(dlg.session.grid) != type:
		dlg._on_grid_type(type)   # the bar's grid type chooser
	check(MapGeo.grid_type(dlg.session.grid) == type and str(dlg.doc["grid"]["type"]) == type, "A%s the dialog grid is %s" % [tag, type])
	_align_exact(dlg.session, truth)
	check(dlg.session.step == MapFitSession.REFINE and not dlg.session.aspect_lock, "A%s REFINE decoupled X / Y (aspect lock off)" % tag)
	dlg.session.done()
	await frames(3)
	var row_rec: Dictionary = panel.aligns.get(path, {})
	check(not row_rec.is_empty() and bool(panel.row_info(path).get("aligned", false)), "A%s Done fills the preview row" % tag)
	check(MapFit.type_of(row_rec) == type and MapFit.ppc(row_rec).distance_to(ppc) < 0.05, "A%s the row's record = the picture's true cells (%s)" % [tag, str(MapFit.ppc(row_rec))])
	check(MapFit.offset_distance(MapFit.offset(row_rec), anchor, ppc, type) < 0.1, "A%s …and its true lattice anchor (%s)" % [tag, str(MapFit.offset(row_rec))])
	var res := panel.result()
	panel.queue_free()
	var r := await _import(res["paths"], res["opts"])
	var pid := str((r.get("path_ids", {}) as Dictionary).get(path, ""))
	var pic := Library.get_item(pid)
	check(MapFit.has_align(pic), "A%s the import stores the record on the library picture" % tag)
	var rec0 := MapFit.record(pic)
	rec0.erase("state")
	check(MapFit.ppc(rec0).distance_to(MapFit.ppc(row_rec)) < 0.001 and MapFit.type_of(rec0) == type and not bool(rec0["aspect_lock"]), "A%s stored record = the dialog's (type, cells, aspect_lock false)" % tag)
	var meta: Dictionary = pic.get("meta", {})
	check(str(meta.get("grid_type", "")) == type and str(meta.get("grid_source", "")) == "user" and absf(Store.f(meta.get("grid_px", 0)) - MapFit.ppc(rec0).x) < 0.001, "A%s legacy keys synced (grid_type, grid_source user, grid_px)" % tag)
	check(not Library.needs_grid_detection(pid), "A%s detection never runs over a user alignment" % tag)
	# ------------------------------------------------------------ B  new maps from the picture + a picture scene
	var maps: Array[Dictionary] = []
	for nm: String in ["A", "B"]:
		var np := LibNewMapPanel.new()
		add_child(np)
		check(np.setup(pid), "B%s new-map form %s" % [tag, nm])
		check(str(UI.option_value(np.type_opt)) == type, "B%s the form shows the picture's grid type" % tag)
		check(LibAlignUpdate.same_record(Library.get_item(pid), np.current_record()), "B%s the form uses the stored record" % tag)
		np.name_edit.text = "W11 %s map %s" % [type, nm]
		var mi := np.create(self)
		np.queue_free()
		check(not mi.is_empty(), "B%s map %s created" % [tag, nm])
		maps.append(mi)
	await frames(2)
	check(Library.align_questions_pending() == 0 and _questions().is_empty(), "B%s an unchanged record asks nothing" % tag)
	var map_a := str(maps[0]["id"])
	var map_b := str(maps[1]["id"])
	var doc_a := Library.load_doc(map_a)
	var bg_a: Dictionary = (doc_a["images"] as Array)[0]
	var bg_id := str(bg_a["id"])
	check(MapGeo.grid_type(doc_a["grid"]) == type and absf(MapGeo.grid_px(doc_a["grid"]) - MapFit.ppc(rec0).x) < 0.01, "B%s the new map's grid: type %s, cell = the record's x cells (%s)" % [tag, str(doc_a["grid"]["type"]), str(doc_a["grid"]["px"])])
	check(absf(Store.f(bg_a.get("ppc", 0)) - MapFit.ppc(rec0).x) < 0.01 and Store.v2(bg_a.get("grid_origin", [0, 0])).is_finite(), "B%s the map file keeps the picture's own cells (ppc %s)" % [tag, str(bg_a.get("ppc"))])
	var e_a := _lattice_err(bg_a, truth, doc_a["grid"], NAT)
	check(e_a < 0.05, "B%s the map grid lies on the picture's own lattice (worst %.4f px)" % [tag, e_a])
	# a picture scene with saved play state (held when the record changes, offered for the update)
	var psc := _scene("W11 %s picture scene" % type, pid)
	await _start(psc, "picture-" + pid)
	check(Play.has_map() and MapGeo.grid_type(Play.get_view().get_grid()) == type, "B%s the picture scene wraps the picture with its record" % tag)
	var pic_node := Play.get_view().find_item("image", "picture-" + pid)
	var e_p := _lattice_err(pic_node, truth, Play.get_view().get_grid(), NAT)
	check(e_p < 0.05, "B%s …exactly on its lattice (worst %.4f px)" % [tag, e_p])
	Play.save_now()
	Play.stop()
	await frames(2)
	# ------------------------------------------------------------ C  Play: only this scene, TV safety, grid switches
	var sc := _scene("W11 %s" % type, map_a)
	await _start(sc, bg_id)
	var v := Play.get_view()
	var tools := _tools()
	var h_a := _map_hash(map_a)
	var h_b := _map_hash(map_b)
	var it0 := v.find_item("image", bg_id).duplicate(true)
	check(bool(it0.get("locked", false)), "C%s the background is locked (unlock-first)" % tag)
	var undo0: int = (Play.items.get("_undo") as Array).size()
	check(bool(pv.call("start_align", "image", bg_id)) and tools.fit_running(), "C%s \"Align map …\" starts on the locked background" % tag)
	var s := tools.fit.session
	check(s != null and MapGeo.grid_type(s.grid) == type and s.refine_ok(), "C%s the session works on the %s grid with per-axis Refine" % [tag, type])
	# M7 + TV safety (pixel proof: integrate_w11_pixel_shot.gd)
	check(Play.is_tv_held(PlayFit.HOLD_KEY) and not bool(Play.tv["freeze"]), "C%s M7 the TV is held, the GM's own Freeze flag untouched" % tag)
	var host := tools.fit.host
	check(host.gizmo.get_parent() == v.tool_overlay and v.tool_overlay.visibility_layer == MapView.LAYER_TOOL, "C%s the gizmo is on the tool layer" % tag)
	check(_culled_for(host.gizmo, MapView.PLAYER_MASK) and _culled_for(host.gizmo, MapView.LOUPE_MASK) and not _culled_for(host.gizmo, MapView.GM_VIEW_MASK), "C%s the gizmo: GM view only (never the TV, never the loupe)" % tag)
	var helper := v.get_grid_helper()
	check(v.is_grid_helper_on() and helper != null and _culled_for(helper, MapView.PLAYER_MASK) and not _culled_for(helper, MapView.GM_VIEW_MASK), "C%s the helper grid is GM-only" % tag)
	check(host.loupe.get_viewport_node().canvas_cull_mask == MapView.LOUPE_MASK and (MapView.LOUPE_MASK & MapView.LAYER_TOOL) == 0, "C%s the loupe renders without the tool layer" % tag)
	check(pv.is_ancestor_of(host.bar) and pv.is_ancestor_of(host.loupe), "C%s bar + loupe are controls of the GM view" % tag)
	s.press(s.crosshair + Vector2(10, 10))
	s.motion(s.crosshair + Vector2(23, 17))
	s.release(s.crosshair + Vector2(23, 17))
	check(near(Store.v2(v.find_item("image", bg_id).get("pos")), Store.v2(it0.get("pos")) + Vector2(13, 7), 0.01), "C%s the live preview moves the picture" % tag)
	check(Play.items.map_override(bg_id).is_empty(), "C%s nothing written during the session" % tag)
	check(tools.fit.done(), "C%s Done" % tag)
	await frames(2)
	check(not Play.is_tv_held() and not tools.fit_running(), "C%s the TV hold is released after Done" % tag)
	var o := Play.items.map_override(bg_id)
	# M5: the override holds the new pose and the picture's own cells / lattice anchor of THIS alignment (= the
	# session's record; values equal to the map file — here the cells — are never stored as overrides)
	var live_bg := v.find_item("image", bg_id)
	var lrec: Dictionary = tools.fit.last_result.get("record", {})
	check(o.has("pos") and not o.has("locked"), "C%s M5 a scene override with the new pose (%s)" % [tag, str(o.keys())])
	check(not lrec.is_empty() and absf(Store.f(live_bg.get("ppc", 0)) - MapFit.ppc(lrec).x) < 0.01 \
			and MapFit.offset_distance(Store.v2(live_bg.get("grid_origin", [0, 0])), MapFit.offset(lrec), MapFit.ppc(lrec), type) < 0.01, \
			"C%s the scene's picture carries the session's record (ppc %s, grid_origin %s)" % [tag, str(live_bg.get("ppc")), str(live_bg.get("grid_origin"))])
	check((Play.items.get("_undo") as Array).size() == undo0 + 1, "C%s ONE Play undo step for the session" % tag)
	check(bool(v.find_item("image", bg_id).get("locked", false)) and not o.has("locked"), "C%s the lock is back (no lock override)" % tag)
	check(_map_hash(map_a) == h_a, "C%s the map file was never written (D2)" % tag)
	var aligned := _pose_of(v.find_item("image", bg_id))
	check(Play.items.undo() and Play.items.map_override(bg_id).is_empty() and _pose_of(v.find_item("image", bg_id)) == _pose_of(it0), "C%s ⌘Z: the map's version again" % tag)
	check(Play.items.redo() and _pose_of(v.find_item("image", bg_id)) == aligned, "C%s redo: aligned again" % tag)
	# GM Freeze state is restored exactly (headless: the flag + the hold; pixels: the pixel shot)
	tools.fit.begin("image", bg_id)
	check(tools.fit_running() and Play.is_tv_held(), "C%s a second session holds the TV" % tag)
	tools.fit.cancel()
	await frames(1)
	check(not Play.is_tv_held() and not bool(Play.tv["freeze"]) and _pose_of(v.find_item("image", bg_id)) == aligned, "C%s Cancel: hold released, Freeze off as before, pose back" % tag)
	# M10: grid switches never touch the alignment
	var lib0 := _meta_json(pid)
	check(Play.items.grid_shown() and Play.items.grid_on_tv(), "C%s the grid is shown and on the TV" % tag)
	check(Play.items.toggle_grid() and not Play.items.grid_shown() and v.get_grid_override().get("visible", true) == false, "C%s \"Show grid\" off for this scene" % tag)
	check(_pose_of(v.find_item("image", bg_id)) == aligned and _map_hash(map_a) == h_a and _meta_json(pid) == lib0, "C%s hiding the grid keeps the pose, the map file and the record" % tag)
	check(Play.items.toggle_grid_tv() and Play.items.grid_shown() and Play.items.grid_on_tv(), "C%s \"Grid on TV\" (turning it on shows the grid)" % tag)
	Play.items.toggle_grid_tv()
	check(Play.items.grid_shown() and not Play.items.grid_on_tv() and _pose_of(v.find_item("image", bg_id)) == aligned, "C%s grid off the TV only; pose unchanged" % tag)
	Play.items.toggle_grid_tv()
	_send_key(_key(KEY_G, {"shift": true}))
	check(not Play.items.grid_shown(), "C%s ⇧G hides the grid in Play" % tag)
	_send_key(_key(KEY_G, {"shift": true}))
	check(Play.items.grid_shown() and Play.items.grid_over.is_empty(), "C%s ⇧G shows it again (no switch left)" % tag)
	check(_pose_of(v.find_item("image", bg_id)) == aligned and _map_hash(map_a) == h_a and _meta_json(pid) == lib0, "C%s ⇧G never touches pose, map file or record" % tag)
	for i in 6:
		Play.items.undo()
	check(_map_hash(map_a) == h_a and _meta_json(pid) == lib0, "C%s undoing the grid switches touches no file" % tag)
	while Play.items.map_override(bg_id).is_empty() and Play.items.redo():
		pass
	# ------------------------------------------------------------ D  opt-in "Also save on the picture" + M6 update
	if Play.items.map_override(bg_id).is_empty():
		Play.items.redo()
	check(bool(pv.call("start_align", "image", bg_id)), "D%s start" % tag)
	s = tools.fit.session
	var bar := pv.call("align_bar") as MapFitBar
	var cb := bar.option_box(PlayFit.SAVE_OPTION) if bar != null else null
	check(cb != null and not cb.button_pressed, "D%s \"Also save on the picture\" offered, OFF by default (M5)" % tag)
	if cb == null:
		tools.fit.cancel()
		Play.stop()
		return
	cb.button_pressed = true
	check(s.next() and s.next() and s.step == MapFitSession.REFINE, "D%s REFINE" % tag)
	var a := s.crosshair
	var G := MapGeo.grid_px(s.grid)
	var local := s.xform().affine_inverse() * (a + Vector2(3.0 * G, 2.0 * G))
	check(s.refine_pair(local, a + Vector2(3.0 * G, 2.0 * G + 9.0)), "D%s Refine pull (Y)" % tag)
	var rec_new := s.live_record()
	var undo1: int = (Play.items.get("_undo") as Array).size()
	tools.fit.done()
	await frames(6)
	var rec_lib := MapFit.record(Library.get_item(pid))
	check(MapFit.ppc(rec_lib).distance_to(MapFit.ppc(rec_new)) < 0.01 and MapFit.ppc(rec_lib).distance_to(MapFit.ppc(rec0)) > 0.5, "D%s the new record is on the picture (%s, was %s)" % [tag, str(MapFit.ppc(rec_lib)), str(MapFit.ppc(rec0))])
	check((Play.items.get("_undo") as Array).size() == undo1 + 1, "D%s still ONE Play undo step" % tag)
	check(_map_hash(map_a) == h_a and _map_hash(map_b) == h_b, "D%s no map file written before the GM answers" % tag)
	var qs := _questions()
	for i in 20:
		if not qs.is_empty():
			break
		await frames(2)
		qs = _questions()
	check(qs.size() == 1, "D%s M6 the update question opens (%d)" % [tag, qs.size()])
	var txt := _texts(qs[0]) if not qs.is_empty() else ""
	check(txt.contains("W11 %s map B" % type) and txt.contains("W11 %s picture scene" % type), "D%s it lists the other map and the picture scene" % tag)
	check(not txt.contains("W11 %s map A" % type), "D%s …never this scene's map" % tag)
	check(not _state(psc).get("picture_hold", {}).is_empty(), "D%s the picture scene is held on its old alignment meanwhile" % tag)
	if not qs.is_empty():
		(qs[0] as ConfirmationDialog).get_ok_button().pressed.emit()
		await frames(6)
	var doc_b := Library.load_doc(map_b)
	var bg_b: Dictionary = (doc_b["images"] as Array)[0]
	check(_map_hash(map_b) != h_b, "D%s \"Update\" rewrote the other map" % tag)
	var e_b := _lattice_err(bg_b, rec_lib, doc_b["grid"], NAT)
	check(e_b < 0.05 and absf(MapFit.ppc(rec_lib).y - Store.f(bg_b.get("ppc_y", bg_b.get("ppc", 0)))) < 0.01, "D%s …onto the new record (worst %.4f px, ppc_y %s)" % [tag, e_b, str(bg_b.get("ppc_y"))])
	check(_state(psc).get("picture_hold", {}).is_empty(), "D%s …and dropped the picture scene's hold" % tag)
	check(_map_hash(map_a) == h_a, "D%s this scene's map file is still unchanged" % tag)
	check(Play.items.undo() and MapFit.ppc(MapFit.record(Library.get_item(pid))).distance_to(MapFit.ppc(rec_new)) < 0.01, "D%s a Play ⌘Z keeps the library record (no undo — said in the UI)" % tag)
	Play.stop()
	await frames(2)
	await _close_questions()
	# ------------------------------------------------------------ E  map editor
	if ed == null or not is_instance_valid(ed):
		ed = MapEditorView.new()
		ed.size = Vector2(1600, 1000)
		add_child(ed)
		await frames(2)
	check(ed.open_map(map_a), "E%s the editor opens map A" % tag)
	await frames(2)
	var n0: int = ed.hist.ur.get_history_count()
	check(ed.fit.apply_picture_alignment(), "E%s \"Apply the picture's alignment\"" % tag)
	check(ed.hist.ur.get_history_count() == n0 + 1, "E%s one undo step" % tag)
	var ebg := MapProps.background(ed.doc)
	var e_e := _lattice_err(ebg, rec_lib, ed.doc["grid"], NAT)
	check(e_e < 0.05 and MapGeo.grid_type(ed.doc["grid"]) == type, "E%s the map follows the NEW record (worst %.4f px)" % [tag, e_e])
	var ej := JSON.stringify(ebg)
	var lib1 := _meta_json(pid)
	ed.view.grab_focus()
	var k := _key(KEY_G, {"shift": true})
	# scene-editor package P1: ⇧G is the VIEW grid of the quick bar — the document (and its history) stay untouched
	check(ed.handle_key(k) and not bool(ed.view.effective_grid().get("visible", true)) and bool(ed.doc["grid"].get("visible", true)), "E%s ⇧G hides the grid in the editor" % tag)
	check(JSON.stringify(MapProps.background(ed.doc)) == ej and _meta_json(pid) == lib1, "E%s …the pose / stamps / record unchanged" % tag)
	ed.handle_key(_key(KEY_G, {"shift": true}))
	check(bool(ed.view.effective_grid().get("visible", true)) and JSON.stringify(MapProps.background(ed.doc)) == ej, "E%s ⇧G shows it again, still unchanged" % tag)
	check(ed.hist.ur.get_history_count() == n0 + 1, "E%s ⇧G adds no undo step" % tag)
	ed.undo()
	check(_lattice_err(MapProps.background(ed.doc), truth, ed.doc["grid"], NAT) < 0.05, "E%s undo: back on the original alignment" % tag)
	# the library map entry "Align map …" → the editor session on that map's background
	check(ed.open_align(map_b) and ed.fit.running() and str(ed.fit.target.get("id", "")) == str(bg_b["id"]), "E%s library map \"Align map …\" starts on map B's background" % tag)
	ed.fit.cancel()
	await frames(1)
	check(not ed.fit.running() and JSON.stringify(MapProps.background(ed.doc)) == JSON.stringify(bg_b), "E%s Cancel leaves map B as it was" % tag)

# ================================================================ F  old format

func _test_f_old_format() -> void:
	var path := _png("W11 old cellar", "square", Vector2(100, 100), Vector2.ZERO)
	var pic := Library.import_file(path, {"category": "map_image"})
	var pid := str(pic["id"])
	# a wave-8 picture: a grid size from the file name, no record, no grid_type
	var live := Library.get_item(pid)
	(live["meta"] as Dictionary)["grid_px"] = 100.0
	(live["meta"] as Dictionary)["grid_source"] = "file"
	(live["meta"] as Dictionary).erase("grid_type")
	Library.save_item(live)
	pic = Library.get_item(pid)
	check(not MapFit.has_align(pic), "F an old picture has no record")
	var leg := MapFit.record(Library.get_item(pid))
	check(not leg.is_empty() and MapFit.type_of(leg) == "square", "F …a legacy record is derived on read")
	check(not (Library.get_item(pid).get("meta", {}) as Dictionary).has("align"), "F …and never stamped")
	# a wave-10 map file (no levels, no ppc_y / asset_align_o) and a wave-10 state (map_over pos / scale / fit only)
	var doc := {"name": "Old W11 map", "size": [1200, 1000], "grid": {"type": "square", "px": 100, "offset": [0, 0], "visible": true},
		"fog": {"enabled": false},
		"images": [{"id": "bg1", "asset_id": pid, "pos": [0, 0], "scale": 1, "rotation": 0, "background": true, "locked": true, "fit": "free", "ppc": 0, "grid_origin": [0, 0]}],
		"tokens": [{"id": "t1", "name": "Aria", "pos": [550, 450], "size": 1}]}
	var item := Library.create_item("map", "Old W11 map", {"doc": doc})
	var mid := str(item["id"])
	var h0 := _map_hash(mid)
	var sc := _scene("W11 old", mid)
	await _start(sc, "bg1")
	Play.save_now()
	Play.stop()
	await frames(2)
	var st0 := _state(sc)
	st0["items"] = {"version": 1, "list": [], "map_over": {"bg1": {"kind": "image", "level": "main", "pos": [12.0, 14.0], "scale": 1.25, "fit": "free"}}}
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st0)
	await _start(Campaigns.find_scene(str(sc["id"])), "bg1")
	var v := Play.get_view()
	var bg := v.find_item("image", "bg1")
	check(near(Store.v2(bg.get("pos")), Vector2(12, 14)) and is_equal_approx(Store.f(bg.get("scale")), 1.25), "F the old scene override applies")
	check(not bg.has("ppc_y") and not bg.has("asset_align_o") and Play.items.grid_over.is_empty() and Play.picture_hold.is_empty(), "F no new keys stamped in Play")
	Play.items.toggle_grid()
	Play.items.toggle_grid()
	var ex := Play.items.export_state()
	check(not ex.has("grid_over") and not ((ex.get("map_over", {}) as Dictionary).get("bg1", {}) as Dictionary).has("ppc_y"), "F the exported state has no new keys (switched back = no switch)")
	Play.save_now()
	Play.stop()
	await frames(2)
	var st := _state(sc)
	check(not st.has("picture_hold") and not (st.get("items", {}) as Dictionary).has("grid_over"), "F state.json gained no wave-11 keys")
	check(_map_hash(mid) == h0, "F the old map file is unchanged after Play")
	if ed == null or not is_instance_valid(ed):
		ed = MapEditorView.new()
		ed.size = Vector2(1600, 1000)
		add_child(ed)
		await frames(2)
	check(ed.open_map(mid), "F the old map opens in the editor")
	await frames(2)
	var ebg := ed.find("image", "bg1")
	check(not ebg.has("ppc_y") and not ebg.has("asset_align_o") and not ebg.has("asset_ppc_y"), "F the editor stamps nothing on open")
	var before := JSON.stringify(ebg)
	ed.view.grab_focus()
	ed.handle_key(_key(KEY_G, {"shift": true}))
	ed.handle_key(_key(KEY_G, {"shift": true}))
	check(JSON.stringify(ed.find("image", "bg1")) == before, "F ⇧G twice leaves the old background byte-identical")
	check(_map_hash(mid) == h0, "F the file is untouched by opening / toggling")
	ed.close_map()
	await frames(1)
	# an unaligned picture keeps the legacy new-map path
	var np := LibNewMapPanel.new()
	add_child(np)
	np.setup(pid)
	check(np.current_record().is_empty(), "F legacy picture: the new map is made the old way (no record)")
	np.queue_free()
