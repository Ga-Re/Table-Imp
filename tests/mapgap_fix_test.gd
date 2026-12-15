extends Node
## Wave 8 review fixes (KEY mapgap-fix), regression tests for docs/reports/fix-input/w8-mapgap.md (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapgap_fix_test.gd
##  #2  box calibration on a picture stretched non-uniformly at 0° / 90° / 180° / 270° ("Stretch to map"): exact
##      picture px per cell and grid crossing (was 147 px / 50–87 px off); wave 11 (fiteditor, M11): in the editor the
##      grid tool's calibration is gone — "Align map …" on the stretched picture stores the same values
##  #3  a picture wrapped into a map (Play.map_doc_for) gets its grid through the picture's detected crossing when
##      MapView shows it (TV = same MapView world); maps that are not such a wrapper are left alone
##  #4  typing the shown estimated / "please check" px per cell confirms it (stored, one undo step, fits work)
##  #5  a typed px per cell keeps the picture's detected grid crossing (field, reset grid, undo, reset)
##  #7  deleting maps checks the other maps once per call through a cached reference scan: fast, and still exact
##      (shared mask kept, last user trashes it, a save that drops a reference is seen)
##  #8  duplicating a map copies the fog of its existing levels only (no orphan fog of a deleted level)
## (#1 / #6 – detection: tests/mapgap_fix_detect_test.gd)

var failures := 0
var ed: MapEditorView


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, eps: float = 0.01) -> void:
	check(absf(a - b) <= eps, "%s (got %f, expected %f)" % [msg, a, b])


func run() -> void:
	await Library.wait_idle()
	_test_stretch_math()
	await _test_wrapped_grid()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	await _test_stretch_tool()
	await _test_confirm_estimate()
	await _test_typed_keeps_origin()
	ed.queue_free()
	await get_tree().process_frame
	_test_fog_copy()
	await _test_delete_batch()
	print("mapgap_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _origin_err(got: Vector2, o: Vector2, ppc: float) -> float:
	return Vector2(fposmod(got.x - o.x + ppc * 0.5, ppc) - ppc * 0.5, fposmod(got.y - o.y + ppc * 0.5, ppc) - ppc * 0.5).length()

# ================================================================ #2 stretched pictures at right angles

func _stretched(deg: float, scale: float, stretch: Vector2) -> Dictionary:
	var img := Model.map_image("x")
	img["pos"] = [600.0, 300.0]
	img["rotation"] = deg
	img["scale"] = scale
	img["stretch"] = [stretch.x, stretch.y]
	img["fit"] = "stretch"
	return img


## Map-space drag corners of a block of cols × rows MAP cells starting at picture cell (1, 2).
func _box(img: Dictionary, ppc: float, o: Vector2, cols: int, rows: int) -> Array:
	var xf := MapProps.image_xform(img)
	var swap := absf(xf.x.normalized().y) > absf(xf.x.normalized().x)
	var ext := Vector2(rows, cols) if swap else Vector2(cols, rows)
	return [xf * (o + Vector2(1, 2) * ppc), xf * (o + (Vector2(1, 2) + ext) * ppc)]


func _test_stretch_math() -> void:
	var ppc := 140.0
	var o := Vector2(37.0, 11.0)
	# the reviewer's cases (ppc was 147.09 / 146.94 / 153.26, origin 49–87 px off)
	for spec: Array in [[0.0, 1.0, Vector2(1.25, 0.8)], [90.0, 1.0, Vector2(1.25, 0.8)], [180.0, 0.7, Vector2(1.4, 0.9)], [270.0, 1.0, Vector2(1.1, 0.6)]]:
		var img := _stretched(spec[0], spec[1], spec[2])
		var tag := "%s° ×%s stretch %s" % [str(spec[0]), str(spec[1]), str(spec[2])]
		var ab := _box(img, ppc, o, 5, 3)
		var r := MapProps.calibrate(img, "square", "box", ab[0], ab[1], 5, 3, 1)
		near(float(r.get("ppc", 0.0)), ppc, "%s box: picture px per cell" % tag, 0.05)
		check(_origin_err(r.get("origin", Vector2(-99, -99)), o, ppc) < 0.05, "%s box: origin %s" % [tag, str(r.get("origin"))])
		check(bool(r.get("picture_axes", false)), "%s box: measured along the picture's axes" % tag)
		# the map grid goes through a real crossing of the picture
		var pt: Vector2 = r["point"]
		var local := MapProps.image_xform(img).affine_inverse() * pt
		check(_origin_err(local, o, ppc) < 0.05, "%s box: map grid point on a picture crossing" % tag)
		# spans stay exact (they already were)
		var xf := MapProps.image_xform(img)
		var rs := MapProps.calibrate(img, "square", "span", xf * (o + Vector2(2, 1) * ppc), xf * (o + Vector2(6, 1) * ppc), 1, 1, 4)
		near(float(rs.get("ppc", 0.0)), ppc, "%s span: ppc" % tag, 0.05)
	# uniform scale at right angles: unchanged map-space measurement (wave 7 behaviour)
	var plain := _stretched(90.0, 1.3, Vector2.ONE)
	var ab2 := _box(plain, ppc, o, 5, 3)
	var r2 := MapProps.calibrate(plain, "square", "box", ab2[0], ab2[1], 5, 3, 1)
	check(not bool(r2["picture_axes"]), "uniform scale: map-space box as before")
	near(float(r2["ppc"]), ppc, "uniform scale: ppc", 0.05)
	check(_origin_err(r2["origin"], o, ppc) < 0.05, "uniform scale: origin")


func _test_stretch_tool() -> void:
	var item := Library.create_item("image", "Stretch pic", {"category": "map_image", "meta": {"w": 1400, "h": 1400}})
	var doc := Model.map("Stretch", 1750, 1120)
	var img := Model.map_image(str(item["id"]))
	img["background"] = true
	img["stretch"] = [1.25, 0.8]
	img["fit"] = "stretch"
	(doc["images"] as Array).append(img)
	ed.load_doc(doc)
	await get_tree().process_frame
	var tool: EdTool = ed.get_tool("grid")
	check(not tool.has_method("apply_box") and not tool.has_method("measure"), "M11: the grid tool has no picture calibration any more")
	var bg := MapProps.background(ed.doc)
	var v0 := ed.hist.ur.get_version()
	check(ed.begin_align("image", str(bg["id"])), "Align map … on the stretched picture")
	if ed.fit.question != null:
		ed.fit.confirm_question()
	var s := ed.fit.session
	# OFFSET: the picture crossing nearest the crosshair onto it; REFINE: 4 × 3 picture cells onto 4 × 3 map cells
	var loc := s.xform().affine_inverse() * s.crosshair
	var cross := Vector2(37, 11) + ((loc - Vector2(37, 11)) / 140.0).round() * 140.0
	s.press(s.xform() * cross)
	s.motion(s.crosshair)
	s.release(s.crosshair)
	s.next()
	s.next()
	var g := MapGeo.grid_px(s.grid)
	var xf := s.xform()
	check(s.refine_pair(s.anchor_local + Vector2(4, 3) * 140.0, s.crosshair + xf.x.normalized() * 4.0 * g + xf.y.normalized() * 3.0 * g), "refine pull")
	ed.fit.done()
	bg = MapProps.background(ed.doc)
	near(Store.f(bg["ppc"]), 140.0, "aligned stretched picture: ppc 140 stored", 0.05)
	near(Store.f(bg.get("ppc_y", bg["ppc"])), 140.0, "aligned stretched picture: ppc_y 140", 0.05)
	check(_origin_err(Store.v2(bg["grid_origin"]), Vector2(37, 11), 140.0) < 0.05, "aligned: picture origin 37/11 (%s)" % str(bg["grid_origin"]))
	check(ed.hist.ur.get_version() == v0 + 1, "one undo step")
	ed.hist.undo()
	check(Store.f(MapProps.background(ed.doc)["ppc"]) == 0.0, "undo restores")

# ================================================================ #3 wrapped pictures (Play / TV)

func _test_wrapped_grid() -> void:
	var det := Library.create_item("image", "Wrapped detected", {"category": "map_image", "meta": {"w": 1500, "h": 1100, "grid_px": 100.0, "grid_origin": [30.0, 40.0], "grid_source": "detected", "grid_confidence": 0.95, "grid_detect_v": LibGridDetect.VERSION}})
	var doc := Play.map_doc_for(str(det["id"]))
	check(not doc.is_empty() and bool(doc["grid"]["visible"]) and Store.v2(doc["grid"]["offset"]) == Vector2.ZERO, "Play wraps the picture with the grid at the corner (play/ unchanged)")
	var view := MapView.new()
	add_child(view)
	view.size = Vector2(800, 600)
	await get_tree().process_frame
	view.set_map(doc)
	var off := Store.v2(view.get_grid()["offset"])
	check(off.distance_to(Vector2(30, 40)) < 0.01, "MapView: grid through the picture's crossing 30/40 (%s)" % str(off))
	check(Store.v2(doc["grid"]["offset"]).distance_to(Vector2(30, 40)) < 0.01, "the shown doc (Play's _map) has the offset, so tokens snap to the picture's cells")
	near(Store.f(doc["grid"]["px"]), 100.0, "cell size unchanged")
	# a declared size with a crossing beyond one cell is wrapped into the lattice
	var fil := Library.create_item("image", "Wrapped file", {"category": "map_image", "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_origin": [150.0, 15.0], "grid_source": "file"}})
	var d2 := Play.map_doc_for(str(fil["id"]))
	view.set_map(d2)
	check(Store.v2(view.get_grid()["offset"]).distance_to(Vector2(10, 15)) < 0.01, "file grid: crossing 150/15 wrapped to 10/15 (%s)" % str(view.get_grid()["offset"]))
	# left alone: an estimate (grid hidden anyway), a picture without a crossing, a map that is more than a wrapper
	var est := Library.create_item("image", "Wrapped estimate", {"category": "map_image", "meta": {"w": 1500, "h": 1100, "grid_px": 100.0, "grid_origin": [30.0, 40.0], "grid_source": "detected", "grid_confidence": 0.4}})
	var d3 := Play.map_doc_for(str(est["id"]))
	check(not MapProps.align_wrapped_grid(d3, est), "check / estimate: not aligned (grid stays hidden)")
	var none := Library.create_item("image", "Wrapped corner", {"category": "map_image", "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_source": "file"}})
	check(not MapProps.align_wrapped_grid(Play.map_doc_for(str(none["id"])), none), "no crossing: nothing to do")
	var d4 := Play.map_doc_for(str(det["id"]))
	(d4["walls"] as Array).append(Model.wall())
	check(not MapProps.align_wrapped_grid(d4, det), "a map with walls is a real map: grid untouched")
	var d5 := Play.map_doc_for(str(det["id"]))
	(d5["images"][0] as Dictionary)["background"] = true
	check(not MapProps.align_wrapped_grid(d5, det), "an editor background (placed with its grid) is untouched")
	var d6 := Play.map_doc_for(str(det["id"]))
	d6["grid"]["offset"] = [5.0, 5.0]
	check(not MapProps.align_wrapped_grid(d6, det), "a grid the user moved is untouched")
	var d7 := Play.map_doc_for(str(det["id"]))
	(d7["images"][0] as Dictionary)["scale"] = 1.5
	check(not MapProps.align_wrapped_grid(d7, det), "a scaled picture is untouched")
	view.queue_free()
	await get_tree().process_frame

# ================================================================ #4 confirm an estimate by typing it

func _ppc_type(text: String) -> void:
	var e: LineEdit = ed.map_panel.get("_ppc_edit")
	e.text = text
	e.text_submitted.emit(text)


func _test_confirm_estimate() -> void:
	var p := ed.map_panel
	for spec: Array in [["estimated", 0.1], ["detected", 0.45]]:
		ed.load_doc(Model.map("Confirm", 3000, 2000))
		await get_tree().process_frame
		var it := Library.create_item("image", "Confirm %s" % str(spec[1]), {"category": "map_image", "meta": {"w": 1000, "h": 1000, "grid_px": 100.0, "grid_source": spec[0], "grid_confidence": spec[1], "grid_guess": true, "grid_detect_v": LibGridDetect.VERSION}})
		p.set_background(str(it["id"]))
		p.rebuild()
		var bg := MapProps.background(ed.doc)
		check(MapProps.image_ppc(bg, it) == 0.0, "%s: not known before" % str(spec[0]))
		check(not p.set_fit("grid"), "%s: grid fit refused while unknown" % str(spec[0]))
		var v0 := ed.hist.ur.get_version()
		_ppc_type("100")
		bg = MapProps.background(ed.doc)
		near(Store.f(bg["ppc"]), 100.0, "%s: typing the shown 100 stores it" % str(spec[0]))
		check(ed.hist.ur.get_version() == v0 + 1, "%s: one undo step" % str(spec[0]))
		check(MapProps.image_ppc(bg, it) == 100.0, "%s: image_ppc known now" % str(spec[0]))
		check(p.set_fit("grid"), "%s: grid fit works after confirming" % str(spec[0]))
		ed.hist.undo()
		ed.hist.undo()
		check(Store.f(MapProps.background(ed.doc)["ppc"]) == 0.0, "%s: undo removes the confirmation" % str(spec[0]))
	# a KNOWN value typed again is still a no-op (wave 8 behaviour kept)
	ed.load_doc(Model.map("Known", 3000, 2000))
	await get_tree().process_frame
	var known := Library.create_item("image", "Known 70", {"category": "map_image", "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_source": "file"}})
	p.set_background(str(known["id"]))
	p.rebuild()
	var v1 := ed.hist.ur.get_version()
	_ppc_type("70")
	check(ed.hist.ur.get_version() == v1 and Store.f(MapProps.background(ed.doc)["ppc"]) == 0.0, "known value typed again: nothing stored")

# ================================================================ #5 a typed value keeps the detected crossing

func _test_typed_keeps_origin() -> void:
	var p := ed.map_panel
	ed.load_doc(Model.map("Origin", 3000, 2000))
	await get_tree().process_frame
	var it := Library.create_item("image", "Detected 30/40", {"category": "map_image", "meta": {"w": 1500, "h": 1100, "grid_px": 100.0, "grid_origin": [30.0, 40.0], "grid_source": "detected", "grid_confidence": 0.95, "grid_detect_v": LibGridDetect.VERSION}})
	p.set_background(str(it["id"]))
	p.rebuild()
	var v0 := ed.hist.ur.get_version()
	_ppc_type("50")
	var bg := MapProps.background(ed.doc)
	near(Store.f(bg["ppc"]), 50.0, "typed 50 stored")
	check(MapProps.image_origin(bg, it).distance_to(Vector2(30, 40)) < 0.01, "image_origin keeps the detected 30/40 (%s)" % str(MapProps.image_origin(bg, it)))
	check(ed.hist.ur.get_version() == v0 + 1, "ppc + origin in ONE undo step")
	p.refresh()
	# the "Grid crossing" fields show it
	var sx := _origin_spins()
	check(sx.size() == 2 and absf(sx[0].value - 30.0) < 0.01 and absf(sx[1].value - 40.0) < 0.01, "Grid crossing row shows 30/40")
	# Reset grid: through the picture's lines at 30 + 50k / 40 + 50k
	ed.get_tool("grid").call("reset_grid")
	var off := Store.v2(ed.doc["grid"]["offset"])
	check(off.distance_to(Vector2(30, 40)) < 0.01 and absf(Store.f(ed.doc["grid"]["px"]) - 50.0) < 0.01, "reset grid: 50 px through 30/40 (%s)" % str(off))
	ed.hist.undo()
	ed.hist.undo()
	bg = MapProps.background(ed.doc)
	check(Store.f(bg["ppc"]) == 0.0 and Store.v2(bg["grid_origin"]) == Vector2.ZERO, "undo: ppc and copied origin gone together")
	# the reset button (value of the file again) drops an origin that only mirrored the item's
	_ppc_type("50")
	p.set_bg("ppc", 0.0)
	bg = MapProps.background(ed.doc)
	check(Store.v2(bg["grid_origin"]) == Vector2.ZERO and MapProps.image_origin(bg, it).distance_to(Vector2(30, 40)) < 0.01, "reset: back to the item's crossing")
	# an origin the user calibrated / picked is never overwritten by the copy
	p.set_bg("grid_origin", [12.0, 13.0])
	_ppc_type("60")
	check(Store.v2(MapProps.background(ed.doc)["grid_origin"]).distance_to(Vector2(12, 13)) < 0.01, "own origin kept")


func _origin_spins() -> Array:
	var out: Array = []
	var stack: Array = [ed.map_panel]
	var row: Control = null
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label and (n as Label).text == I18n.t("Grid crossing"):
			row = n.get_parent() as Control
		for c in n.get_children():
			stack.append(c)
	if row == null:
		return out
	var stack2: Array = [row]
	while not stack2.is_empty():
		var m: Node = stack2.pop_front()
		if m is SpinBox:
			out.append(m)
		for c in m.get_children():
			stack2.append(c)
	return out

# ================================================================ #8 fog copy

func _png(path: String) -> void:
	var img := Image.create(16, 16, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)


func _test_fog_copy() -> void:
	var doc := Model.map("Tower", 1000, 800)
	MapLevels.migrate(doc)
	var item := Library.create_item("map", "Tower fog", {"doc": doc})
	var id := str(item["id"])
	var base := Library.doc_path(id).get_basename()
	var up := MapLevels.add(doc, "Upper")
	var gone := MapLevels.add(doc, "Attic")
	var uid := str(up["id"])
	var gid := str(gone["id"])
	for pth: String in [base + ".fog.png", MapLevels.level_file(base + ".fog.png", uid), MapLevels.level_file(base + ".fog.png", gid)]:
		_png(pth)
	MapLevels.remove(doc, gid)   # like the editor's delete level: the file stays for undo
	Library.save_doc(id, doc)
	var copy := Library.duplicate_item(id)
	var cbase := Library.doc_path(str(copy["id"])).get_basename()
	check(FileAccess.file_exists(cbase + ".fog.png") and FileAccess.file_exists(MapLevels.level_file(cbase + ".fog.png", uid)), "copy: fog of the existing levels")
	check(not FileAccess.file_exists(MapLevels.level_file(cbase + ".fog.png", gid)), "copy: no fog of the deleted level (orphan)")
	check(FileAccess.file_exists(MapLevels.level_file(base + ".fog.png", gid)), "original keeps its file (undo)")
	Library.delete_items([id, str(copy["id"])])

# ================================================================ #7 delete batch

func _test_delete_batch() -> void:
	var ws := App.ws()
	var walls: Array = []
	for i in 500:
		var w := Model.wall()
		w["points"] = [[i, i], [i + 50, i + 7]]
		walls.append(w)
	var made: Array = []
	for i in 120:
		var d := Model.map("Painted %d" % i, 2000, 2000)
		d["walls"] = walls
		d["terrain"] = Model.terrain()
		d["terrain"]["enabled"] = true
		var it := Library.create_item("map", "Painted %d" % i, {"doc": d})
		var b := Library.doc_path(str(it["id"])).get_basename()
		_png(b + ".terrain.png")
		d["terrain"]["file"] = (b + ".terrain.png").substr(ws.length() + 1)
		Library.save_doc(str(it["id"]), d)
		made.append(str(it["id"]))
	# a legacy copy (before wave 5) shares map 0's terrain file
	var shared_rel := str(Library.load_doc(str(made[0]))["terrain"]["file"])
	var legacy := Model.map("Legacy", 2000, 2000)
	legacy["terrain"] = Model.terrain()
	legacy["terrain"]["file"] = shared_rel
	var leg := Library.create_item("map", "Legacy", {"doc": legacy})
	# the reference cache is warmed on a worker (as after loading the library)
	Library.call("_warm_mask_refs")
	for i in 200:
		if (Library.get("_mask_ref_cache") as Dictionary).size() >= made.size():
			break
		await get_tree().process_frame
	check((Library.get("_mask_ref_cache") as Dictionary).size() >= made.size(), "reference cache warmed on a worker")
	var t0 := Time.get_ticks_msec()
	Library.delete_items(made.slice(0, 30))
	var ms := Time.get_ticks_msec() - t0
	print("mapgap_fix_test: delete 30 of %d painted maps (%d KB docs): %d ms" % [made.size() + 1, FileAccess.get_file_as_bytes(Library.doc_path(str(made[40]))).size() / 1024, ms])
	check(ms < 1500, "deleting 30 maps stays well below a second or two (%d ms; before: one full parse of every other doc per deleted map)" % ms)
	check(FileAccess.file_exists(App.ws(shared_rel)), "a mask another map still uses is kept")
	var b1 := Library.doc_path(str(made[40])).get_basename()
	check(FileAccess.file_exists(b1 + ".terrain.png"), "masks of the other maps untouched")
	for i in range(1, 30):
		var gone_any := true
		for f in DirAccess.get_files_at(Library.doc_path(str(made[40])).get_base_dir()):
			if f.begins_with(str(made[i]) + "."):
				gone_any = false
		check(gone_any, "deleted map %d: its sidecars are gone" % i)
	# cache follows saves: a second legacy copy shares map 50's file, the cache knows it, then the copy drops the
	# reference (save_doc) → deleting map 50 must trash its file (a stale cache would keep it)
	var rel50 := str(Library.load_doc(str(made[50]))["terrain"]["file"])
	var leg2doc := Model.map("Legacy 2", 1000, 1000)
	leg2doc["terrain"] = Model.terrain()
	leg2doc["terrain"]["file"] = rel50
	var leg2 := Library.create_item("map", "Legacy 2", {"doc": leg2doc})
	Library.delete_items([str(made[51])])   # fills the cache entry of "Legacy 2" (it references rel50)
	check(FileAccess.file_exists(App.ws(rel50)), "map 50's file is in use by Legacy 2")
	leg2doc["terrain"]["file"] = ""
	Library.save_doc(str(leg2["id"]), leg2doc)
	Library.delete_items([str(made[50])])
	check(not FileAccess.file_exists(App.ws(rel50)), "a save that dropped the reference is seen: map 50's file trashed with it")
	Library.delete_items(made.slice(52) + made.slice(30, 50) + [str(leg["id"]), str(leg2["id"])])
