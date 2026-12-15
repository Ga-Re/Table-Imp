extends Node
## Wave 11 fitlibrary-fix — regression tests for the review findings of step "fitlibrary" (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitlibrary_fix_test.gd
## (H) #1 picture scenes are HELD on the old wrap before a record change is saved (state.json "picture_hold"; Play shows
##     the held wrap): "Not now" keeps the hold + fog file, an unchanged Done offers the held scene again, "Update"
##     migrates (fog / tokens) and drops the hold; a RUNNING picture scene never live-reloads with the picture moved
##     (save_and_ask path and the Play catch-all for a direct MapFit.save), "Update" restarts it on the new wrap; an old
##     state.json without the key follows the picture (missing key = legacy)
## (M) #1c "Update" for MAPS: the explored fog of the map's scenes and the map's own editor fog follow the background
##     (per level, fog_size), a RUNNING scene of the map is stopped before the files change and started again
## (D) #2a the detail cell-size field of an aligned picture holds + asks (typed and cleared); #2b a duplicate import
##     aligned in a Play / editor preview (no library view) gets the question from Library itself
## (Q) #3 the align dialog is hidden before its caller gets the record; questions open one after another (queue)
## (R) #4 "Free rotation" is off in the library dialog, with the reason
## (S) #5 size_text names the alignment (per-axis cells) / a typed size; the detail pane fits its width in German

var failures := 0
var _checks := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, tol: float = 0.01) -> void:
	check(absf(a - b) <= tol, "%s (%s vs %s)" % [msg, str(a), str(b)])


func nearv(a: Vector2, b: Vector2, msg: String, tol: float = 0.05) -> void:
	check(a.distance_to(b) <= tol, "%s (%s vs %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_tmp = App.cache_dir("fitlibrary_fix_test")
	await Library.wait_idle()
	var only := OS.get_environment("FLF_PARTS")
	var on := func(k: String) -> bool: return only.is_empty() or only.split(",").has(k)
	if on.call("h"):
		await _test_h_hold()
	if on.call("r"):
		await _test_h_running()
	if on.call("m"):
		await _test_m_map_fog()
	if on.call("d"):
		await _test_d_detail_import()
	if on.call("q"):
		await _test_q_dialog_queue()
	if on.call("s"):
		await _test_s_size_text_width()
	await _close_questions()
	print("fitlibrary_fix_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ helpers

func _item(name: String, meta: Dictionary) -> Dictionary:
	return Library.create_item("image", name, {"category": "map_image", "meta": meta})


func _scene(title: String, map_id: String) -> Dictionary:
	var c := Campaigns.create_campaign("FLF %s" % title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _fog_png(path: String, size: Vector2i, white: Rect2i) -> void:
	var im := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	im.fill(Color.BLACK)
	im.fill_rect(white, Color.WHITE)
	im.save_png(path)


func _white_bounds(path: String) -> Rect2i:
	var im := Image.load_from_file(path)
	if im == null:
		return Rect2i()
	var lo := Vector2i(100000, 100000)
	var hi := Vector2i(-1, -1)
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).g > 0.5:
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	return Rect2i(lo, hi - lo + Vector2i.ONE) if hi.x >= 0 else Rect2i()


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


## Answer the open question: "Update" (true) / "Not now" (false); waits until the queue moved on.
func _answer(update: bool) -> void:
	var qs := _questions()
	if qs.is_empty():
		return
	var d: ConfirmationDialog = qs[0]
	if update:
		d.get_ok_button().pressed.emit()
	else:
		d.get_cancel_button().pressed.emit()
	await frames(4)


func _close_questions() -> void:
	for i in 10:
		if _questions().is_empty() and Library.align_questions_pending() == 0:
			return
		await _answer(false)
		await frames(2)


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _live_picture(pid: String) -> Dictionary:
	return Play.get_view().find_item("image", "picture-" + pid) if Play.get_view() != null else {}

# ================================================================ (H) holds, not running

func _test_h_hold() -> void:
	var pic := _item("FLF hold", {"w": 2000, "h": 1600})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	var ps := _scene("FLF held scene", pid)
	var dir := Campaigns.scene_dir(ps)
	var tk := Model.token("On")
	tk["pos"] = [250.0, 350.0]
	Store.write_json(dir.path_join("state.json"), {"map_id": pid, "map": {"tokens": [tk]}, "fog_size": [2000.0, 1600.0]})
	_fog_png(dir.path_join("fog.png"), Vector2i(500, 400), Rect2i(100, 200, 50, 100))   # map (400..600, 800..1200)
	var fog_hash := FileAccess.get_sha256(dir.path_join("fog.png"))
	# a never-started picture scene (no state): not held, it simply follows
	var fresh := _scene("FLF fresh scene", pid)
	var rec := MapFit.make("square", Vector2(100, 125), Vector2.ZERO, false)
	LibAlignUpdate.save_and_ask(self, pid, rec)
	var st := _state(ps)
	check(st.get("picture_hold") is Dictionary, "(H) the picture scene is held before the record changed")
	check(not _state(fresh).has("picture_hold"), "(H) a never-started scene is not held")
	var hold: Dictionary = st.get("picture_hold", {})
	var held_doc := Play.scene_doc_for(pid, hold)
	var held_img: Dictionary = held_doc["images"][0]
	nearv(Store.v2(held_img["stretch"]), Vector2(1, 1), "(H) the held wrap keeps the old picture pose")
	nearv(Store.v2(held_doc["size"]), Vector2(2000, 1600), "(H) …and the old map size")
	nearv(Store.v2((Play.map_doc_for(pid)["images"][0] as Dictionary)["stretch"]), Vector2(1, 0.8), "(H) the picture itself has the new alignment")
	await frames(3)
	var qs := _questions()
	check(qs.size() == 1, "(H) the M6 question is open (%d)" % qs.size())
	if qs.size() == 1:
		var t := _texts(qs[0])
		check(t.contains("FLF held scene") and not t.contains("FLF fresh scene"), "(H) it lists the held scene only")
		check(t.contains("keep its old alignment until they are updated"), "(H) it says held scenes keep the old alignment")
	# "Not now": hold + fog file kept
	await _answer(false)
	check(_questions().is_empty(), "(H) Not now closes the question")
	check(_state(ps).get("picture_hold") is Dictionary and FileAccess.get_sha256(dir.path_join("fog.png")) == fog_hash, "(H) Not now keeps the hold and the fog file")
	# the held scene in Play: the old picture pose (its fog still covers the same picture area)
	Play.start_scene(ps)
	await frames(4)
	var img := _live_picture(pid)
	nearv(Store.v2(img.get("stretch", [0, 0])), Vector2(1, 1), "(H) Play shows the held picture pose")
	nearv(Play.get_view().get_map_size(), Vector2(2000, 1600), "(H) …and the held map size")
	check(not Play.picture_hold.is_empty() and Play.export_state().get("picture_hold") is Dictionary, "(H) Play keeps the hold in its state")
	Play.stop()
	await frames(2)
	# an unchanged Done offers the held scene again (maps: nothing changed)
	var pu := LibAlignUpdate.pending_users(pid, Library.get_item(pid).duplicate(true))
	check((pu["scenes"] as Array).size() == 1 and (pu["maps"] as Array).is_empty(), "(H) pending: the held scene, no maps (%d, %d)" % [(pu["scenes"] as Array).size(), (pu["maps"] as Array).size()])
	LibAlignUpdate.save_and_ask(self, pid, rec)
	await frames(3)
	check(_questions().size() == 1, "(H) an unchanged Done asks again for the held scene")
	await _answer(true)
	var st2 := _state(ps)
	check(not st2.has("picture_hold"), "(H) Update drops the hold")
	var wb := _white_bounds(dir.path_join("fog.png"))
	check(absi(wb.position.y - 160) <= 1 and absi(wb.size.y - 80) <= 2, "(H) Update moves the explored fog with the picture (%s)" % str(wb))
	nearv(Store.v2(st2["fog_size"]), Vector2(2000, 1280), "(H) fog_size follows")
	nearv(Store.v2(st2["map"]["tokens"][0]["pos"]), Vector2(250, 250), "(H) the token on a cell moved + snapped")
	Play.start_scene(ps)
	await frames(4)
	nearv(Store.v2(_live_picture(pid).get("stretch", [0, 0])), Vector2(1, 0.8), "(H) after Update Play shows the new alignment")
	check(Play.picture_hold.is_empty(), "(H) …without a hold")
	Play.stop()
	await frames(2)
	# old format: a state.json without the key follows the picture and is not stamped
	var old_sc := _scene("FLF old state", pid)
	Store.write_json(Campaigns.scene_dir(old_sc).path_join("state.json"), {"version": 1, "map_id": pid, "map": {"tokens": []}})
	Play.start_scene(old_sc)
	await frames(4)
	nearv(Store.v2(_live_picture(pid).get("stretch", [0, 0])), Vector2(1, 0.8), "(H) old state: follows the picture")
	check(not Play.export_state().has("picture_hold"), "(H) old state: no hold stamped")
	Play.stop()
	await frames(2)

# ================================================================ (H) running picture scene

func _test_h_running() -> void:
	var pic := _item("FLF running", {"w": 1000, "h": 800})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	var ps := _scene("FLF running scene", pid)
	Play.start_scene(ps)
	await frames(4)
	var t := Model.token("Run")
	t["pos"] = [150.0, 450.0]
	Play.add_token(t)
	await frames(2)
	var r0 := Play.live_reloads
	LibAlignUpdate.save_and_ask(self, pid, MapFit.make("square", Vector2(100, 80), Vector2.ZERO, false))
	check(not Play.picture_hold.is_empty(), "(H) running: Play holds the scene before the record is saved")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500:
		await get_tree().process_frame
	check(Play.live_reloads == r0, "(H) running: no live reload while the question is open (%d → %d)" % [r0, Play.live_reloads])
	nearv(Store.v2(_live_picture(pid).get("stretch", [0, 0])), Vector2(1, 1), "(H) running: the picture did not move")
	nearv(Play.get_view().get_map_size(), Vector2(1000, 800), "(H) running: the map size did not change")
	check(_questions().size() == 1 and _texts(_questions()[0]).contains("running in Play"), "(H) running: the question names the running scene")
	await _answer(true)
	await frames(4)
	check(Play.is_running() and str(Play.active_scene().get("id", "")) == str(ps["id"]), "(H) running: the scene runs again")
	check(Play.picture_hold.is_empty(), "(H) running: no hold after Update")
	nearv(Store.v2(_live_picture(pid).get("stretch", [0, 0])), Vector2(1, 1.25), "(H) running: the new alignment after Update")
	nearv(Store.v2(Play.find_token(str(t["id"])).get("pos", [0, 0])), Vector2(150, 550), "(H) running: the token moved with the picture (snapped)")
	# Play's catch-all: a record saved WITHOUT the library pipeline (MapFit.save directly) never moves the running picture
	MapFit.save(pid, MapFit.make("square", Vector2(100, 125), Vector2.ZERO, false))
	Play.reload_map_live(true)
	await frames(2)
	check(not Play.picture_hold.is_empty(), "(H) catch-all: the running scene is held")
	nearv(Store.v2(_live_picture(pid).get("stretch", [0, 0])), Vector2(1, 1.25), "(H) catch-all: the picture keeps its pose")
	check(Play.export_state().get("picture_hold") is Dictionary, "(H) catch-all: the hold is saved with the state")
	var u := LibAlignUpdate.pending_users(pid, Library.get_item(pid).duplicate(true))
	check((u["scenes"] as Array).size() == 1 and bool(u["scenes"][0]["running"]), "(H) catch-all: the held running scene is offered for an update")
	Play.stop()
	await frames(2)

# ================================================================ (M) map scenes' fog

func _test_m_map_fog() -> void:
	var pic := _item("FLF map pic", {"w": 2000, "h": 1600})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	var m := CampaignOps.create_map_from_asset(Library.get_item(pid), "FLF map")
	var mid := str(m["id"])
	var md := Library.load_doc(mid)
	var wall := Model.wall("solid")
	wall["points"] = [[100.0, 100.0], [500.0, 100.0]]
	md["walls"] = [wall]
	Library.save_doc(mid, md)
	var efog := Library.doc_path(mid).get_basename() + ".fog.png"
	_fog_png(efog, Vector2i(500, 400), Rect2i(100, 200, 50, 100))
	var sc := _scene("FLF map scene", mid)
	var dir := Campaigns.scene_dir(sc)
	Store.write_json(dir.path_join("state.json"), {"map_id": mid, "map": {"tokens": []}, "fog_size": [2000.0, 1600.0]})
	_fog_png(dir.path_join("fog.png"), Vector2i(500, 400), Rect2i(100, 200, 50, 100))
	var sc2 := _scene("FLF map scene running", mid)
	var old := Library.get_item(pid).duplicate(true)
	MapFit.save(pid, MapFit.make("square", Vector2(100, 125), Vector2.ZERO, false))
	var res := LibAlignUpdate.update_map_doc(Library.load_doc(mid), Library.get_item(pid), old)
	check((res["fog_t"] as Dictionary).size() == 1, "(M) update_map_doc reports the background's fog transform")
	var u := LibAlignUpdate.users(pid)
	var q := LibAlignUpdate.question_content(u)
	add_child(q)
	check(_texts(q).contains("explored fog moves with the picture"), "(M) the question says the explored fog moves with the picture")
	q.queue_free()
	# a running scene of the map
	Play.start_scene(sc2)
	await frames(4)
	var stats := LibAlignUpdate.apply(pid, old, u)
	await frames(4)
	check(int(stats["maps"]) == 1 and (stats["skipped"] as Array).is_empty(), "(M) apply: the map, nothing skipped (%s)" % str(stats))
	var wb := _white_bounds(dir.path_join("fog.png"))
	check(absi(wb.position.y - 160) <= 1 and absi(wb.size.y - 80) <= 2 and absi(wb.position.x - 100) <= 1, "(M) the scene's explored fog follows the background (%s)" % str(wb))
	nearv(Store.v2(_state(sc)["fog_size"]), Vector2(2000, 1280), "(M) the scene's fog_size = the new map size")
	var eb := _white_bounds(efog)
	check(absi(eb.position.y - 160) <= 1 and absi(eb.size.y - 80) <= 2, "(M) the map's own editor fog follows too (%s)" % str(eb))
	check(Play.is_running() and str(Play.active_scene().get("id", "")) == str(sc2["id"]), "(M) the running scene of the map runs again")
	nearv(Play.get_view().get_map_size(), Vector2(2000, 1280), "(M) …on the updated map")
	Play.stop()
	await frames(2)

# ================================================================ (D) detail field + duplicate import

func _test_d_detail_import() -> void:
	var pic := _item("FLF detail", {"w": 2000, "h": 1600})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 125), Vector2.ZERO, false))
	CampaignOps.create_map_from_asset(Library.get_item(pid), "FLF detail map")
	var ps := _scene("FLF detail scene", pid)
	Store.write_json(Campaigns.scene_dir(ps).path_join("state.json"), {"map_id": pid, "map": {"tokens": []}})
	var owner_ctl := Control.new()
	add_child(owner_ctl)
	var row := LibDetail.grid_row(owner_ctl, pid, false)
	owner_ctl.add_child(row)
	await frames(2)
	var edit := row.find_child("GridPx", true, false) as LineEdit
	edit.text = "120"
	edit.text_submitted.emit("120")
	await frames(3)
	nearv(MapFit.ppc(MapFit.record(Library.get_item(pid))), Vector2(120, 150), "(D) typed: the record is rescaled")
	check(_state(ps).get("picture_hold") is Dictionary, "(D) typed: the picture scene is held first")
	var qs := _questions()
	check(qs.size() == 1 and _texts(qs[0]).contains("FLF detail map") and _texts(qs[0]).contains("FLF detail scene"), "(D) typed: the M6 question lists the map and the scene")
	await _answer(false)
	edit.text = ""
	edit.text_submitted.emit("")
	await frames(3)
	check(not MapFit.has_align(Library.get_item(pid)), "(D) cleared: the record is dropped")
	qs = _questions()
	check(qs.size() == 1 and _texts(qs[0]).contains("FLF detail scene") and not _texts(qs[0]).contains("FLF detail map"), "(D) cleared: the question offers the held scene (maps keep their own alignment)")
	await _answer(false)
	owner_ctl.queue_free()
	# a duplicate import aligned in a Play / editor drop preview: no library view involved — Library asks itself
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(70, 70), Vector2.ZERO, Vector2i(700, 560), false)
	var p := _tmp.path_join("Dupe.png")
	im.save_png(p)
	var first := Library.import_file(p, {"category": "map_image"})
	var did := str(first.get("id", ""))
	await Library.wait_idle()
	var dsc := _scene("FLF dupe scene", did)
	Store.write_json(Campaigns.scene_dir(dsc).path_join("state.json"), {"map_id": did, "map": {"tokens": []}})
	Library.import_paths(PackedStringArray([p]), {"category": "map_image", "per_path": {p: {"align": MapFit.make("square", Vector2(70, 84), Vector2(5, 5), false)}}})
	var t0 := Time.get_ticks_msec()
	while _questions().is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await get_tree().process_frame
	await Library.wait_idle()
	check(MapFit.has_align(Library.get_item(did)), "(D) the duplicate got the record")
	check(_state(dsc).get("picture_hold") is Dictionary, "(D) its picture scene is held")
	check(_questions().size() == 1 and _texts(_questions()[0]).contains("FLF dupe scene"), "(D) Library asks the M6 question itself")
	await _answer(false)

# ================================================================ (Q) dialog order + queue, (R) free rotation

func _test_q_dialog_queue() -> void:
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(80, 80), Vector2(10, 10), Vector2i(1200, 960), false)
	var path := _tmp.path_join("Dialog pic.png")
	im.save_png(path)
	var pic := Library.import_file(path, {"category": "map_image"})
	await Library.wait_idle()
	var pid := str(pic.get("id", ""))
	MapFit.save(pid, MapFit.make("square", Vector2(80, 80), Vector2(10, 10)))
	var seen := {"visible": true, "called": false}
	var holder: Array = []
	var dlg := LibAlignDialog.open(self, {"item_id": pid}, func(_rec: Dictionary) -> void:
		seen["called"] = true
		var d: LibAlignDialog = holder[0]
		seen["visible"] = d.dialog != null and is_instance_valid(d.dialog) and d.dialog.visible)
	holder.append(dlg)
	var t0 := Time.get_ticks_msec()
	while not dlg.is_ready_to_align() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	check(dlg.is_ready_to_align(), "(Q) the dialog starts")
	# (R) free rotation is off with the reason
	var fr := dlg.host.bar.check_box("free")
	check(fr != null and fr.disabled and not fr.button_pressed and not dlg.session.two_free, "(R) Free rotation is disabled in the library dialog")
	check(fr != null and fr.tooltip_text == I18n.t(LibAlignDialog.FREE_ROTATION_WHY), "(R) …with the reason as tooltip")
	dlg.session.next()
	dlg.session.done()
	await frames(2)
	check(bool(seen["called"]) and not bool(seen["visible"]), "(Q) the dialog is hidden before the caller gets the record (no second exclusive child)")
	# two questions at once (one import changed two pictures): one at a time
	var a := _item("FLF q a", {"w": 1000, "h": 800})
	var b := _item("FLF q b", {"w": 1000, "h": 800})
	for it: Dictionary in [a, b]:
		var id := str(it["id"])
		MapFit.save(id, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
		var sc := _scene("FLF q scene " + str(it["name"]), id)
		Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), {"map_id": id, "map": {"tokens": []}})
	var order: Array = []
	for it: Dictionary in [a, b]:
		var id := str(it["id"])
		var old := LibAlignUpdate.save_held(id, MapFit.make("square", Vector2(100, 120), Vector2.ZERO, false))
		LibAlignUpdate.after_change(self, id, old, func(_s: Dictionary) -> void: order.append(id))
	await frames(3)
	check(_questions().size() == 1 and Library.align_questions_pending() == 2, "(Q) one question visible, the second waits (%d, %d)" % [_questions().size(), Library.align_questions_pending()])
	await _answer(false)
	await frames(2)
	check(_questions().size() == 1 and order == [str(a["id"])], "(Q) the second question opens after the first closed (%s)" % str(order))
	await _answer(false)
	await frames(2)
	check(_questions().is_empty() and order.size() == 2 and Library.align_questions_pending() == 0, "(Q) both answered in order")

# ================================================================ (S) size text + detail width

func _test_s_size_text_width() -> void:
	var al := _item("FLF size", {"w": 1760, "h": 1344})
	MapFit.save(str(al["id"]), MapFit.make("square", Vector2(80, 96), Vector2(10, 12), false))
	var txt := LibDefaults.size_text(Library.get_item(str(al["id"])))
	check(txt == "22 × 14 cells · aligned", "(S) an aligned map picture: per-axis cells + 'aligned' (%s)" % txt)
	var srow := LibDetail.grid_row(self, str(al["id"]), false)
	add_child(srow)
	check((srow.find_child("GridSource", true, false) as Label).text == "per cell (aligned)", "(S) the grid source line of an aligned picture says 'aligned'")
	srow.queue_free()
	var desc := Library.describe(Library.get_item(str(al["id"])))
	check(desc.contains("22 × 14 cells"), "(S) the detail's description line counts per axis too (%s)" % desc)
	var ty := _item("FLF typed", {"w": 1400, "h": 1050})
	var live := Library.get_item(str(ty["id"]))
	LibDetail.set_user_grid(live, 70.0)
	Library.save_item(live)
	var txt2 := LibDefaults.size_text(Library.get_item(str(ty["id"])))
	check(txt2.ends_with("· entered"), "(S) a typed cell size says 'entered' (%s)" % txt2)
	var fn := _item("FLF file 20x15", {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_source": "file", "size_source": "file"})
	check(LibDefaults.size_text(fn).ends_with("· from the file name"), "(S) a file-name size keeps its source")
	# the detail pane of an aligned picture fits its width in German (minimum window: the pane's 330 px)
	I18n.setup("de")
	var det := LibDetail.new()
	det.size = Vector2(UI.s(330), UI.s(700))
	add_child(det)
	det.show_items(PackedStringArray([str(al["id"])]))
	await frames(4)
	var scroll := det.get_child(0) as ScrollContainer
	var content := scroll.get_child(0) as Control if scroll != null and scroll.get_child_count() > 0 else null
	var avail := scroll.size.x if scroll != null else 0.0
	var need := content.get_combined_minimum_size().x if content != null else 9999.0
	check(need <= avail + 0.5, "(S) the detail content fits the pane in German (%.0f ≤ %.0f)" % [need, avail])
	det.queue_free()
	I18n.setup("en")
	await frames(2)
