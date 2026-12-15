extends Node
## Wave 10 assets-fix regression tests (headless) — one section per review finding (docs/reports/fix-input/w10-assets.md):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/assetsfix_test.gd
## (F1) Play undo / redo of "Edit defaults → update the copies" on scene-item tokens (hidden / locked / rotation / name)
## (F2) one drop / one import = ONE undo step (Play place_many, Play + editor place_import_rows over several layers)
## (F3) editor and Play size an asset on the Maps layer alike (LibDefaults.ppc_for) and editor map images follow the
##      asset's size live (asset_ppc / LibDefaults.follow_image); old map images keep their size
## (F4) the import preview imports exactly what it lists (opts.only): other files listed, files past the cap optional
## (F5) the folder walk runs once on a worker (LibDrop.collect_async) and the preview reuses its result
## (F6) two Finder drops in a row: both imports get placed (Play and editor)
## (F7) the outliner tooltip describes the wheel
## (F8) old map pictures at scale 1 keep their size on the map (maps and wave-9 scene items)

var failures := 0
var _n := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("assetsfix_test")
	DirAccess.make_dir_recursive_absolute(_dir)
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	await _test_f1()
	await _test_f2_play()
	await _test_f2_editor()
	await _test_f3()
	await _test_f4()
	await _test_f5()
	await _test_f6()
	_test_f7()
	await _test_f8()
	Play.stop()
	print("assetsfix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _png(path: String, w: int, h: int, col: Color) -> String:
	var img := Image.create(maxi(1, w / 8), maxi(1, h / 8), false, Image.FORMAT_RGBA8)
	img.fill(col)
	img.resize(w, h)
	img.save_png(path)
	return path


func _import(name: String, w: int, h: int, col: Color) -> Dictionary:
	_n += 1
	return Library.import_file(_png(_dir.path_join(name + ".png"), w, h, Color(col, 1.0 - _n * 0.002)), {})


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("AF %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _wait_import(rid: String) -> Dictionary:
	for i in 3000:
		var r := Library.last_import_result()
		if str(r.get("request_id", "")) == rid:
			return r
		await frames(1)
	return {}


func _import_rows(paths: PackedStringArray, opts: Dictionary) -> Dictionary:
	var rid := "af-%d-%d" % [_n, randi()]
	_n += 1
	var o := opts.duplicate(true)
	o["request_id"] = rid
	o["silent"] = true
	Library.import_paths(paths, o)
	return await _wait_import(rid)


func _names(res: Dictionary) -> Array:
	var out: Array = []
	for id: Variant in res.get("item_ids", []):
		out.append(str(Library.get_item(str(id)).get("name", "")))
	out.sort()
	return out


func _tok(tid: String) -> Dictionary:
	var t := Play.find_token(tid)
	return {"hidden": t.get("hidden"), "locked": t.get("locked"), "rotation": Store.f(t.get("rotation", 0.0)), "name": t.get("name")}

# ================================================================ F1

func _test_f1() -> void:
	var pic := _import("Goblin face", 256, 256, Color.YELLOW_GREEN)
	var pid := str(pic["id"])
	var crate := _import("F1 crate", 256, 256, Color.SIENNA)
	Play.start_scene(_scene("F1", Model.map("F1", 2000, 1200)))
	await frames(3)
	var te := Play.items.place(pid, Vector2(500, 500), "character", "token")
	var tid := str(te["id"])
	var before := _tok(tid)
	check(before == {"hidden": false, "locked": false, "rotation": 0.0, "name": str(pic.get("name", ""))}, "(F1) token before (%s)" % str(before))
	LibDefaults.save(pid, {"visible": false, "locked": true, "rotation": 90, "label_mode": "custom", "custom_label": "Bossy"})
	var n := Play.items.apply_defaults([pid], PackedStringArray(["visible", "locked", "rotation", "label_mode", "custom_label"]))
	var after := _tok(tid)
	check(n == 1 and after == {"hidden": true, "locked": true, "rotation": 90.0, "name": "Bossy"}, "(F1) the update reached the token (%s)" % str(after))
	check(Play.items.undo(), "(F1) undo returns true")
	check(_tok(tid) == before, "(F1) ONE undo restores hidden / locked / rotation / name (%s)" % str(_tok(tid)))
	check(Play.items.redo() and _tok(tid) == after, "(F1) redo applies the update again (%s)" % str(_tok(tid)))
	check(Play.items.undo() and _tok(tid) == before, "(F1) undo again")
	# the token fields are only part of THIS step: a later hide from the token menu (not an undo step) survives the undo
	# of an unrelated scene-item edit
	var e := Play.items.place(str(crate["id"]), Vector2(900, 500), "prop")
	Play.set_token_hidden(tid, true)
	Play.items.rotate_item(str(e["id"]), 45.0)
	Play.items.undo()
	check(bool(Play.find_token(tid).get("hidden", false)), "(F1) an undo of another edit does not touch the token's hidden flag")
	LibDefaults.save(pid, {"visible": true, "locked": false, "rotation": 0, "label_mode": "none"})
	Play.stop()
	await frames(2)

# ================================================================ F2

func _test_f2_play() -> void:
	var a := _import("F2 A", 256, 256, Color.RED)
	var b := _import("F2 B", 256, 256, Color.BLUE)
	var c := _import("F2 C", 256, 256, Color.GREEN)
	Play.start_scene(_scene("F2", Model.map("F2", 2000, 1200)))
	await frames(3)
	var u0: int = Play.items._undo.size()
	var placed := Play.items.place_many([str(a["id"]), str(b["id"]), str(c["id"])], Vector2(800, 600), "prop")
	check(placed.size() == 3, "(F2) three pictures placed")
	check(Play.items._undo.size() - u0 == 1, "(F2) place_many of 3 = ONE undo step (%d)" % (Play.items._undo.size() - u0))
	check(Play.items.undo() and Play.items.list.is_empty(), "(F2) one undo removes all three (%d left)" % Play.items.list.size())
	check(Play.items.redo() and Play.items.list.size() == 3, "(F2) one redo brings all three back")
	check(not Play.items.in_batch() and not Play.items.get("_quiet"), "(F2) batch closed, not quiet")
	# nothing placed: no empty undo step
	var u1: int = Play.items._undo.size()
	Play.items.place_many(["no-such-id"], Vector2(800, 600), "prop")
	check(Play.items._undo.size() == u1, "(F2) a drop that places nothing adds no step")
	# a mixed-layer import into Play (the preview's rows): ONE undo step
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	var res := {"path_ids": {"/x/a.png": str(a["id"]), "/x/b.png": str(b["id"]), "/x/c.png": str(c["id"])}}
	var rows := [{"path": "/x/a.png", "frame": "prop"}, {"path": "/x/b.png", "frame": "mount"}, {"path": "/x/c.png", "frame": "note"}]
	var n0 := Play.items.list.size()
	var u2: int = Play.items._undo.size()
	var got: Array = pv.call("place_import_rows", res, rows, Vector2(900, 600), "")
	check(got.size() == 3 and Play.items.list.size() == n0 + 3, "(F2) Play import over three layers placed")
	check(Play.items._undo.size() - u2 == 1, "(F2) Play import over three layers = ONE undo step (%d)" % (Play.items._undo.size() - u2))
	Play.items.undo()
	check(Play.items.list.size() == n0, "(F2) one undo removes the whole import")
	pv.queue_free()
	await frames(2)
	Play.stop()
	await frames(2)


func _test_f2_editor() -> void:
	var a := _import("F2E A", 256, 256, Color.ORANGE)
	var b := _import("F2E B", 256, 256, Color.PURPLE)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("F2 editor", 30, 20, 100.0)
	await frames(2)
	ed.assets.place([str(a["id"])], Vector2(100, 100), "prop")   # not the first picture of an empty map
	var objs0: int = ed.arr("object").size()
	var imgs0: int = ed.arr("image").size()
	var res := {"path_ids": {"/y/a.png": str(a["id"]), "/y/b.png": str(b["id"])}}
	var rows := [{"path": "/y/a.png", "frame": "prop"}, {"path": "/y/b.png", "frame": "map"}]
	var got: Array = ed.place_import_rows(res, rows, Vector2(1200, 900), "")
	check(got.size() == 2 and ed.arr("object").size() == objs0 + 1 and ed.arr("image").size() == imgs0 + 1, "(F2) editor import on Props + Maps placed")
	check(not ed.hist.is_open(), "(F2) the transaction is closed")
	ed.undo()
	check(ed.arr("object").size() == objs0 and ed.arr("image").size() == imgs0, "(F2) ONE editor undo removes the import on both layers (%d / %d)" % [ed.arr("object").size(), ed.arr("image").size()])
	ed.redo()
	check(ed.arr("object").size() == objs0 + 1 and ed.arr("image").size() == imgs0 + 1, "(F2) one redo brings both back")
	ed.queue_free()
	await frames(1)

# ================================================================ F3

func _test_f3() -> void:
	var filler := _import("F3 filler", 256, 256, Color.RED)
	var mp := _import("F3 plain floor", 1000, 1000, Color.GRAY)
	var mid := str(mp["id"])
	LibDefaults.save(mid, {"scale_mode": "dpi", "dpi": 50})
	check(is_equal_approx(LibDefaults.ppc_for(Library.get_item(mid)), 50.0), "(F3) ppc_for 50")
	# Play: the Maps layer size
	Play.start_scene(_scene("F3", Model.map("F3", 4000, 4000)))
	await frames(3)
	var pe := Play.items.place(mid, Vector2(2000, 2000), "map")
	await frames(3)
	var pn := Play.get_view().get_item_node("runtime", str(pe["id"])) as MapObject
	var play_cells := (pn.get_local_bounds().size * pn.scale.abs()) / Play.get_view().get_cell_px() if pn != null else Vector2.ZERO
	check(play_cells.is_equal_approx(Vector2(20, 20)), "(F3) Play: 20 x 20 cells (%s)" % str(play_cells))
	Play.stop()
	await frames(2)
	# editor: the same size from a wheel drop on Maps
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("F3 editor", 40, 40, 100.0)
	await frames(2)
	ed.assets.place([str(filler["id"])], Vector2(100, 100), "prop")
	var ep: Array = ed.assets.place([mid], Vector2(2000, 2000), "map")
	await frames(2)
	var iid := str(ep[0]["id"])
	var inode := ed.view.get_item_node("image", iid) as MapImage
	var ed_cells := inode.get_bounds().size / ed.view.get_cell_px() if inode != null else Vector2.ZERO
	check(ed_cells.is_equal_approx(play_cells), "(F3) editor Maps drop = Play size (%s vs %s)" % [str(ed_cells), str(play_cells)])
	var img := ed.find("image", iid)
	check(is_equal_approx(Store.f(img.get("asset_ppc")), 50.0), "(F3) the map image follows its asset (asset_ppc %s)" % str(img.get("asset_ppc")))
	var mid0 := inode.get_bounds().get_center() if inode != null else Vector2.ZERO
	# live: dpi 50 -> 25 doubles the picture, its middle stays
	LibDefaults.save(mid, {"dpi": 25})
	await frames(2)
	inode = ed.view.get_item_node("image", iid) as MapImage
	var live := inode.get_bounds().size / ed.view.get_cell_px() if inode != null else Vector2.ZERO
	check(live.is_equal_approx(Vector2(40, 40)), "(F3) editor map image follows dpi 50 -> 25 live: 40 x 40 cells (%s)" % str(live))
	check(inode != null and inode.get_bounds().get_center().distance_to(mid0) < 1.0, "(F3) its middle stays (%s vs %s)" % [str(inode.get_bounds().get_center() if inode != null else Vector2.ZERO), str(mid0)])
	check(is_equal_approx(Store.f(ed.find("image", iid).get("asset_ppc")), 25.0), "(F3) asset_ppc updated (idempotent)")
	# an undo that restores the old scale is shown at the live size again
	ed.edit("Move", [{"kind": "image", "id": iid}], func(d: Dictionary) -> void: d["opacity"] = 0.5)
	LibDefaults.save(mid, {"dpi": 50})
	await frames(2)
	ed.undo()   # the opacity edit's "before" holds the dpi-25 scale
	await frames(1)
	inode = ed.view.get_item_node("image", iid) as MapImage
	live = inode.get_bounds().size / ed.view.get_cell_px() if inode != null else Vector2.ZERO
	check(live.is_equal_approx(Vector2(20, 20)), "(F3) after an undo the picture still shows the live size (%s)" % str(live))
	# the image tool (From library …) sizes the same way
	ed.set_tool("image")
	check(ed.tool.accept_asset(Library.get_item(mid)), "(F3) image tool accepts the asset")
	var tid: String = ed.tool.place_at(Vector2(500, 500))
	var tnode := ed.view.get_item_node("image", tid) as MapImage
	await frames(1)
	var tcells := tnode.get_bounds().size / ed.view.get_cell_px() if tnode != null else Vector2.ZERO
	check(tcells.is_equal_approx(Vector2(20, 20)) and Store.f(ed.find("image", tid).get("asset_ppc")) > 0.0, "(F3) image tool: same size, live (%s)" % str(tcells))
	# a calibrated picture (own ppc) and an old one (no asset_ppc) keep their size
	ed.edit("Calibrate", [{"kind": "image", "id": tid}], func(d: Dictionary) -> void: d["ppc"] = 77.0)
	var old := Model.map_image(mid)
	old["pos"] = [100.0, 2500.0]
	old.erase("asset_ppc")
	ed.add_items("Old", [{"kind": "image", "item": old}], false)
	var s_t := Store.f(ed.find("image", tid).get("scale"))
	var s_o := Store.f(ed.find("image", str(old["id"])).get("scale"))
	LibDefaults.save(mid, {"dpi": 100})
	await frames(2)
	check(is_equal_approx(Store.f(ed.find("image", tid).get("scale")), s_t), "(F3) a calibrated map image keeps its own size")
	check(is_equal_approx(Store.f(ed.find("image", str(old["id"])).get("scale")), s_o), "(F3) an old map image (no asset_ppc) keeps its size")
	check(is_equal_approx(Store.f(ed.find("image", iid).get("scale")), 1.0), "(F3) the following one is at 100 dpi now (scale 1)")
	ed.queue_free()
	await frames(1)
	LibDefaults.save(mid, {"scale_mode": "auto"})

# ================================================================ F4

func _test_f4() -> void:
	var fold := _dir.path_join("Mixed")
	DirAccess.make_dir_recursive_absolute(fold)
	var barrel := _png(fold.path_join("Barrel 1x1.png"), 64, 64, Color(0.3, 0.2, 0.1))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	var pcm := PackedByteArray()
	pcm.resize(22050)
	wav.data = pcm
	var creak := fold.path_join("creak.wav")
	wav.save_to_wav(creak)
	Store.write_text(fold.path_join("notes.txt"), "x")
	# canvas drop: the sound is LISTED (no layer) but not ticked → only the picture is imported
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([fold]), {"place": true, "view_key": "play"})
	add_child(panel)
	await frames(1)
	check(panel.row_info(creak).get("included") == false and panel.row_info(barrel).get("included") == true, "(F4) canvas: the sound is listed, unticked (%s)" % str(panel.row_info(creak)))
	check(panel.row_info(fold.path_join("notes.txt")).is_empty(), "(F4) files the library cannot import are not listed")
	var res := panel.result()
	check((res["opts"]["only"] as Dictionary).keys() == [barrel], "(F4) only = the ticked files (%s)" % str(res["opts"]["only"]))
	var r1 := await _import_rows(res["paths"], res["opts"])
	check(_names(r1) == ["Barrel 1x1"], "(F4) imported exactly what the preview listed and kept ticked (%s)" % str(_names(r1)))
	panel.queue_free()
	# library: the sound is ticked → both
	var p2 := LibImportPanel.new()
	p2.setup(PackedStringArray([fold]), {"place": false, "view_key": "library"})
	add_child(p2)
	await frames(1)
	check(p2.row_info(creak).get("included") == true, "(F4) library: other files ticked by default")
	var res2 := p2.result()
	check((res2["opts"]["only"] as Dictionary).has(creak) and (res2["rows"] as Array).size() == 1, "(F4) the sound is imported, not placed")
	p2.queue_free()
	# loose files of a Finder drop: listed too, nothing unseen
	var loose := _dir.path_join("loose creak.wav")
	wav.save_to_wav(loose)
	var p3 := LibImportPanel.new()
	p3.setup(PackedStringArray([fold, loose]), {"place": true, "view_key": "play"})
	add_child(p3)
	await frames(1)
	check(not p3.row_info(loose).is_empty() and p3.row_info(loose).get("included") == false, "(F4) a loose sound of the drop is listed (unticked on a canvas)")
	check(not (p3.result()["opts"]["only"] as Dictionary).has(loose), "(F4) … and not imported")
	p3.queue_free()
	# more files than the cap: the rest is imported only when ticked
	var big := _dir.path_join("Big")
	DirAccess.make_dir_recursive_absolute(big)
	for i in LibDrop.FOLDER_MAX + 5:
		var im := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		im.fill(Color8(i % 256, (i / 256) * 60 + 7, 91))
		im.save_png(big.path_join("p%04d.png" % i))
	var col := LibDrop.collect_files(PackedStringArray([big]))
	check((col["files"] as PackedStringArray).size() == LibDrop.FOLDER_MAX and (col["extra"] as PackedStringArray).size() == 5, "(F4) 600 listed, 5 past the cap")
	var p4 := LibImportPanel.new()
	p4.setup(PackedStringArray([big]), {"place": true, "view_key": "play", "collected": col})
	add_child(p4)
	await frames(1)
	var res4 := p4.result()
	check((res4["opts"]["only"] as Dictionary).size() == LibDrop.FOLDER_MAX, "(F4) canvas: the 5 unlisted files are not imported unless ticked")
	p4.set_extra(true)
	check((p4.result()["opts"]["only"] as Dictionary).size() == LibDrop.FOLDER_MAX + 5, "(F4) ticking “Also import …” adds them")
	p4.set_extra(false)
	var r4 := await _import_rows(res4["paths"], res4["opts"])
	check((r4.get("item_ids", []) as Array).size() == LibDrop.FOLDER_MAX, "(F4) %d imported, as listed (got %d)" % [LibDrop.FOLDER_MAX, (r4.get("item_ids", []) as Array).size()])
	p4.queue_free()
	var p5 := LibImportPanel.new()
	p5.setup(PackedStringArray([big]), {"place": false, "view_key": "library", "collected": col})
	add_child(p5)
	await frames(1)
	check((p5.result()["opts"]["only"] as Dictionary).size() == LibDrop.FOLDER_MAX + 5, "(F4) library: “Also import …” is ticked by default (a pack keeps every file)")
	p5.queue_free()
	await frames(1)

# ================================================================ F5

func _test_f5() -> void:
	var fold := _dir.path_join("Mixed")
	var got := {"col": {}, "sync": true}
	var sync_phase := {"on": true}
	LibDrop.collect_async(PackedStringArray([fold]), func(c: Dictionary) -> void:
		got["col"] = c
		got["sync"] = sync_phase["on"])
	sync_phase["on"] = false
	for i in 300:
		if not (got["col"] as Dictionary).is_empty():
			break
		await frames(1)
	check(not (got["col"] as Dictionary).is_empty() and got["sync"] == false, "(F5) a folder is walked off the main thread (answer comes later)")
	check(JSON.stringify(got["col"]) == JSON.stringify(LibDrop.collect_files(PackedStringArray([fold]))), "(F5) same result as collect_files")
	var single := {"col": {}}
	LibDrop.collect_async(PackedStringArray([fold.path_join("Barrel 1x1.png")]), func(c: Dictionary) -> void: single["col"] = c)
	check((single["col"]["files"] as PackedStringArray).size() == 1, "(F5) single files answer at once")
	# the preview reuses the caller's walk (a fake result proves it does not walk again)
	var fake := {"files": PackedStringArray(["/nowhere/a.png", "/nowhere/b.png"]), "others": PackedStringArray(), "extra": PackedStringArray(), "folders": 1, "more": false}
	var p := LibImportPanel.new()
	p.setup(PackedStringArray([fold]), {"place": true, "view_key": "play", "collected": fake})
	check(p.files == fake["files"], "(F5) the preview uses the collected result (no second walk)")
	p.free()

# ================================================================ F6

func _test_f6() -> void:
	Play.start_scene(_scene("F6", Model.map("F6", 2000, 1200)))
	await frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	var a := _png(_dir.path_join("F6 first.png"), 96, 96, Color.CORAL)
	var b := _png(_dir.path_join("F6 second.png"), 96, 96, Color.TEAL)
	var n0 := Play.items.list.size()
	pv.call("_start_import", PackedStringArray([a]), {"defaults": {"frame": "prop"}}, [{"path": a, "frame": "prop"}], Vector2(600, 600), "")
	pv.call("_start_import", PackedStringArray([b]), {"defaults": {"frame": "note"}}, [{"path": b, "frame": "note"}], Vector2(900, 600), "")
	check(int(pv.call("pending_imports")) == 2, "(F6) two pending placements")
	for i in 600:
		if int(pv.call("pending_imports")) == 0:
			break
		await frames(1)
	check(Play.items.list.size() == n0 + 2, "(F6) Play: both Finder drops are placed (%d)" % (Play.items.list.size() - n0))
	pv.queue_free()
	await frames(2)
	Play.stop()
	await frames(2)
	# editor
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("F6 editor", 30, 20, 100.0)
	await frames(2)
	var c := _png(_dir.path_join("F6 third.png"), 96, 96, Color.KHAKI)
	var d := _png(_dir.path_join("F6 fourth.png"), 96, 96, Color.PLUM)
	var calls := {"n": 0}
	ed.import_files(PackedStringArray([c]), func(_ids: Array) -> void: calls["n"] += 1)
	ed.import_files(PackedStringArray([d]), func(_ids: Array) -> void: calls["n"] += 1)
	for i in 600:
		if ed.pending_imports() == 0:
			break
		await frames(1)
	check(calls["n"] == 2, "(F6) editor: both import callbacks ran (%d)" % calls["n"])
	ed.queue_free()
	await frames(1)

# ================================================================ F7

func _test_f7() -> void:
	var src := FileAccess.get_file_as_string("res://play/play_outliner_source.gd")
	check(not src.contains("pictures you drop onto the map land on this layer"), "(F7) the old tooltip is gone")
	var key := "Click: preselected on the drop wheel · hold ⇧ while dropping to place pictures on this layer directly"
	check(src.contains(key), "(F7) the new tooltip is used")
	var de: Dictionary = load("res://play/i18n_de.gd").DATA
	check(de.has(key) and not de.has("Click: pictures you drop onto the map land on this layer"), "(F7) German catalog updated")

# ================================================================ F8

func _test_f8() -> void:
	var gp := _import("F8 cave 30x20", 2100, 1400, Color.SLATE_GRAY)
	var gid := str(gp["id"])
	check(is_equal_approx(LibDefaults.ppc_for(gp), 70.0) and is_equal_approx(LibDefaults.legacy_ppc(gp), 256.0), "(F8) fixture: a 70 px grid, drawn at 256 before wave 10")
	# an old map document: a map picture placed as an object at scale 1
	var doc := Model.map("Old F8", 3000, 2000)
	doc.erase("frames")
	var untouched := {"id": "o2", "asset_id": gid, "layer": "objects", "pos": [900, 500], "scale": 1.0, "rotation": 0}
	doc["objects"] = [untouched]
	MapLevels.migrate(doc)
	check(absf(Store.f(untouched["scale"]) - 70.0 / 256.0) < 0.0001 and int(untouched.get("size_v", 0)) == 1, "(F8) a scale-1 copy keeps its size on the map (%s)" % str(untouched["scale"]))
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	await frames(2)
	var n := v.get_item_node("object", "o2") as MapObject
	var w := (n.get_local_bounds().size.x * absf(n.scale.x)) if n != null else 0.0
	check(absf(w - 2100.0 / 256.0 * v.get_cell_px()) < 1.0, "(F8) drawn as wide as before wave 10 (%s px)" % w)
	v.queue_free()
	# a wave-9 state.json scene item on the Maps layer at scale 1 (fit_scale "map" -> 1)
	var sc := _scene("F8 state", Model.map("F8 state", 3000, 2000))
	Play.start_scene(sc)
	await frames(2)
	Play.save_now()
	Play.stop()
	var path := Campaigns.scene_dir(sc).path_join("state.json")
	var st: Dictionary = Store.read_json(path, {})
	st["items"] = {"version": 1, "list": [{"id": "it9", "asset_id": gid, "frame": "map", "level": "", "pos": [600, 600], "scale": 1.0}]}
	Store.write_json(path, st)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var it := Play.items.find("it9")
	check(absf(Store.f(it.get("scale", 0.0)) - 70.0 / 256.0) < 0.0001, "(F8) the wave-9 scene item keeps its size (%s)" % str(it.get("scale")))
	Play.stop()
	await frames(1)
