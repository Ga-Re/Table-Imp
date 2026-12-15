extends Node
## Wave 8 (KEY mapgap): regression tests for the closed map / editor / library gaps (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapgap_test.gd
##  1  free background rotation (numeric field, chips, select-tool handle with 15° snapping, one undo step each),
##     fits refused at non-right angles, calibration on pictures rotated by 30° / 45° / 120° (also stretched)
##     measured along the picture's own axes
##  2  grid crossing of the picture: numeric field (set_bg grid_origin), undo; wave 11 (fiteditor, M11): the "pick a grid
##     crossing" click mode is gone — "Align map …" stores the picture's crossing on Done
##  3  hex calibration maths (two clicks on hex centres K apart, box around N × M hexes, both orientations); wave 11
##     (fiteditor, M11): the grid tool's hex calibration is gone — "Align map …" runs on the hex lattice
##  4  (detection itself: tests/mapgap_detect_test.gd) a picture chosen as background gets its grid detected and
##     applied as its own undo step; a grid the user changed meanwhile is kept
##  5  "Image px / cell" shows the effective value + its source, never 0, stores only a real change
##  6  library duplicate / rename / delete handle the per-level sidecar files
##  7  the ghost of the level below plans terrain, caves and composites
##  8  removing a layer reassigns the items of hidden levels too; ⌘⇧D does not duplicate; library detail grid row

const Pics := preload("res://tests/mapgap_detect_test.gd")

var failures := 0
var ed: MapEditorView
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, eps: float = 0.01) -> void:
	check(absf(a - b) <= eps, "%s (got %f, expected %f)" % [msg, a, b])


func run() -> void:
	await Library.wait_idle()
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	_test_rotated_math()
	_test_hex_math()
	await _open_editor()
	await _test_rotation_editor()
	await _test_origin()
	await _test_hex_tool()
	await _test_ppc_field()
	await _test_detect_background()
	await _test_layers_levels()
	_test_cmd_d()
	ed.queue_free()
	await get_tree().process_frame
	_test_sidecars()
	_test_ghost_plan()
	_test_detail_grid()
	print("mapgap_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _open_editor() -> void:
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Gap", 4000, 3000))
	ed.show_map_properties()
	await get_tree().process_frame


func _bg() -> Dictionary:
	return MapProps.background(ed.doc)

# ================================================================ 1: calibration math on rotated pictures

## A placed picture with its own grid: ppc picture px per cell, crossing `o` (picture px).
func _placed(deg: float, scale: float, stretch: Vector2) -> Dictionary:
	var img := Model.map_image("x")
	img["pos"] = [900.0, 400.0]
	img["rotation"] = deg
	img["scale"] = scale
	img["stretch"] = [stretch.x, stretch.y]
	return img


func _test_rotated_math() -> void:
	var ppc := 140.0
	var o := Vector2(37.0, 11.0)
	for spec: Array in [[30.0, 1.0, Vector2.ONE], [45.0, 0.8, Vector2.ONE], [120.0, 1.3, Vector2.ONE], [30.0, 1.0, Vector2(1.25, 0.8)], [-15.0, 0.7, Vector2(0.9, 1.4)]]:
		var img := _placed(spec[0], spec[1], spec[2])
		var xf := MapProps.image_xform(img)
		var tag := "%s° ×%s stretch %s" % [str(spec[0]), str(spec[1]), str(spec[2])]
		check(not MapProps.is_right_angle(Store.f(img["rotation"])) and not MapProps.fit_possible(img, "grid") and not MapProps.fit_possible(img, "image") and MapProps.fit_possible(img, "free"), "%s: only free fit" % tag)
		# span: 5 cells along the picture's x axis, 4 along its y axis, 3 along its diagonal
		for sp: Array in [[Vector2(5, 0), 5], [Vector2(0, 4), 4], [Vector2(3, 3), 3]]:
			var a := xf * (o + Vector2(2, 1) * ppc)
			var b := xf * (o + (Vector2(2, 1) + (sp[0] as Vector2)) * ppc)
			var r := MapProps.calibrate({"rotation": spec[0], "pos": img["pos"], "scale": spec[1], "stretch": img["stretch"]}, "square", "span", a, b, 1, 1, int(sp[1]))
			check(bool(r.get("picture_axes", false)), "%s span %s: measured on the picture" % [tag, str(sp[0])])
			near(float(r.get("ppc", 0.0)), ppc, "%s span %s: ppc" % [tag, str(sp[0])], 0.05)
			var ro: Vector2 = r.get("origin", Vector2(-1, -1))
			check(Vector2(fposmod(ro.x - o.x + 70.0, 140.0) - 70.0, fposmod(ro.y - o.y + 70.0, 140.0) - 70.0).length() < 0.05, "%s span %s: origin %s" % [tag, str(sp[0]), str(ro)])
			var f := MapProps.factor(img)
			near(float(r["px"]), ppc * (f.x + f.y) * 0.5, "%s span: map cell = ppc × mean factor" % tag, 0.05)
		# box from a crossing to the opposite corner of 5 × 3 cells of the picture
		var swap := absf(xf.x.normalized().y) > absf(xf.x.normalized().x)
		var cols := 5
		var rows := 3
		var ext := Vector2(rows, cols) if swap else Vector2(cols, rows)
		var a2 := xf * (o + Vector2(1, 2) * ppc)
		var b2 := xf * (o + (Vector2(1, 2) + ext) * ppc)
		var rb := MapProps.calibrate(img, "square", "box", a2, b2, cols, rows, 1)
		near(float(rb.get("ppc", 0.0)), ppc, "%s box: ppc" % tag, 0.05)
		var bo: Vector2 = rb.get("origin", Vector2(-1, -1))
		check(Vector2(fposmod(bo.x - o.x + 70.0, 140.0) - 70.0, fposmod(bo.y - o.y + 70.0, 140.0) - 70.0).length() < 0.05, "%s box: origin %s" % [tag, str(bo)])
		# fit() at a non-right angle changes nothing and stays free
		var res := MapProps.fit(Model.map("M", 4000, 3000), img, Vector2(2800, 2100), "image", ppc)
		check(str(res["image"]["fit"]) == "free" and (res["grid"] as Dictionary).is_empty(), "%s: fit image refused (free)" % tag)
		near(Store.f(res["image"]["rotation"]), MapProps.norm_deg(float(spec[0])), "%s: fit keeps the angle" % tag)
	# right angles keep the map-space measurement (wave 7 behaviour)
	var r90 := MapProps.calibrate(_placed(90.0, 1.0, Vector2.ONE), "square", "span", Vector2(100, 100), Vector2(800, 100), 1, 1, 5)
	check(not bool(r90["picture_axes"]) and absf(float(r90["px"]) - 140.0) < 0.01, "90°: map-space span as before")
	check(MapProps.norm_deg(-30.0) == 330.0 and MapProps.norm_deg(725.0) == 5.0, "norm_deg")

# ================================================================ 3: hex math

## Bounding box of the hex corners of cells [c0, c0+cols) × [r0, r0+rows).
func _hex_bbox(grid: Dictionary, c0: int, r0: int, cols: int, rows: int) -> Rect2:
	var gtype := str(grid["type"])
	var px := Store.f(grid["px"])
	var start := PI / 6.0 if gtype == "hex_h" else 0.0
	var r := Rect2()
	var first := true
	for y in range(r0, r0 + rows):
		for x in range(c0, c0 + cols):
			var cell := Vector2i(x, y) if gtype == "hex_h" else Vector2i(x, y)
			var c := MapGeo.cell_center(cell, grid)
			for k in 6:
				var p := c + Vector2(cos(start + k * PI / 3.0), sin(start + k * PI / 3.0)) * MapGeo.HEX_R * px
				if first:
					r = Rect2(p, Vector2.ZERO)
					first = false
				else:
					r = r.expand(p)
	return r


## Largest distance of a few centres of grid b to the nearest centre of grid a (0 = same lattice).
func _lattice_err(a: Dictionary, b: Dictionary) -> float:
	var worst := 0.0
	for c: Vector2i in [Vector2i(0, 0), Vector2i(3, 2), Vector2i(7, 5), Vector2i(-2, 4), Vector2i(10, 9)]:
		var p := MapGeo.cell_center(c, b)
		var q := MapGeo.cell_center(MapGeo.cell_of(p, a), a)
		worst = maxf(worst, p.distance_to(q))
	return worst


func _test_hex_math() -> void:
	for gtype: String in ["hex_h", "hex_v"]:
		var grid := {"type": gtype, "px": 87.3, "offset": [23.0, 41.0]}
		# straight line along a row (hex_h) / column (hex_v)
		var step := Vector2i(5, 0) if gtype == "hex_h" else Vector2i(0, 5)
		var a := MapGeo.cell_center(Vector2i(2, 2), grid)
		var b := MapGeo.cell_center(Vector2i(2, 2) + step, grid)
		var r := MapProps.calibrate_hex_span(a, b, 5, gtype)
		near(float(r["px"]), 87.3, "%s span: px" % gtype, 0.01)
		check(_lattice_err(grid, {"type": gtype, "px": r["px"], "offset": Store.arr(r["offset"])}) < 0.05, "%s span: same hex lattice" % gtype)
		# diagonal straight line: 4 hexes
		var diag := Vector2i(2, 4) if gtype == "hex_h" else Vector2i(4, 2)
		var d := MapProps.calibrate_hex_span(MapGeo.cell_center(Vector2i(2, 2), grid), MapGeo.cell_center(Vector2i(2, 2) + diag, grid), 4, gtype)
		near(float(d["px"]), 87.3, "%s diagonal span: px" % gtype, 0.01)
		check(_lattice_err(grid, {"type": gtype, "px": d["px"], "offset": Store.arr(d["offset"])}) < 0.05, "%s diagonal span: same lattice" % gtype)
		# box tightly around 4 × 3 hexes (first row / column unshifted)
		var bb := _hex_bbox(grid, 2, 2, 4, 3)
		var rb := MapProps.calibrate_hex_box(bb, 4, 3, gtype)
		near(float(rb["px"]), 87.3, "%s box: px" % gtype, 0.02)
		check(_lattice_err(grid, {"type": gtype, "px": rb["px"], "offset": Store.arr(rb["offset"])}) < 0.1, "%s box: same lattice (err %.3f)" % [gtype, _lattice_err(grid, {"type": gtype, "px": rb["px"], "offset": Store.arr(rb["offset"])})])
		# the calibrate() front door picks the hex variants
		var rc := MapProps.calibrate({}, gtype, "span", a, b, 1, 1, 5)
		near(float(rc["px"]), 87.3, "%s calibrate(): hex span" % gtype, 0.01)
		check(not MapProps.hex_outlines(Rect2(0, 0, 600, 400), 87.3, Vector2(23, 41), gtype).is_empty(), "%s preview outlines" % gtype)

# ================================================================ 1: rotation in the editor

func _test_rotation_editor() -> void:
	var p := ed.map_panel
	var item := Library.create_item("image", "Rot 140", {"category": "map_image", "meta": {"w": 2800, "h": 2100, "grid_px": 140.0}})
	var bid := p.set_background(str(item["id"]))
	check(not bid.is_empty(), "background set")
	await get_tree().process_frame
	check(p.set_fit("image"), "image fit at 0°")
	var nat := EdMapPanel.natural_size(ed, _bg())
	var centre := MapProps.image_xform(_bg()) * (nat * 0.5)
	var steps := ed.hist.ur.get_version()
	p.set_bg("rotation", 30.0)
	near(Store.f(_bg()["rotation"]), 30.0, "free angle stored")
	check(ed.hist.ur.get_version() == steps + 1, "rotation = one undo step")
	check(MapProps.image_xform(_bg()) * (nat * 0.5) == centre or (MapProps.image_xform(_bg()) * (nat * 0.5)).distance_to(centre) < 0.05, "free angle turns around the centre")
	check(str(_bg()["fit"]) == "free", "image fit left at 30°")
	var node := ed.view.get_item_node("image", bid) as MapImage
	check(node != null and node.get_transform().is_equal_approx(MapProps.image_xform(_bg())), "MapImage node (editor = Play = TV world) has the 30° transform")
	_toasts.clear()
	check(not p.set_fit("grid") and not p.set_fit("image") and not p.set_fit("stretch"), "grid-aligning fits refused at 30°")
	check(_toasts.any(func(t: String) -> bool: return t.contains("30")), "refusal explained (%s)" % str(_toasts))
	check(p.set_fit("free"), "free fit still possible")
	ed.hist.undo()
	near(Store.f(_bg()["rotation"]), 0.0, "undo: back to 0°")
	check(str(_bg()["fit"]) == "image", "undo: fit back")
	ed.hist.redo()
	near(Store.f(_bg()["rotation"]), 30.0, "redo: 30°")
	# quick chip 90°: right angle → offset kept, fit allowed again
	p.set_bg("rotation", 90.0)
	near(Store.f(_bg()["rotation"]), 90.0, "chip 90°")
	check(p.set_fit("image"), "fits possible again at 90°")
	p.set_bg("rotation", -45.0)
	near(Store.f(_bg()["rotation"]), 315.0, "negative angle normalised")
	# the panel's field and chips show it
	p.refresh()
	var spins := _find(p, func(n: Node) -> bool: return n is SpinBox and (n as SpinBox).suffix == "°")
	check(not spins.is_empty() and absf((spins[0] as SpinBox).value - 315.0) < 0.01, "rotation field shows 315°")
	# select tool: round handle, 15° snapping, ⇧ free, one undo step, fit → free
	p.set_bg("rotation", 0.0)
	p.set_fit("image")
	p.set_bg("locked", false)     # map images are locked by default; the handle needs an unlocked picture
	ed.set_tool("select")
	ed.select([{"kind": "image", "id": bid}])
	var sel: EdTool = ed.tool
	var fr: Dictionary = sel.call("frame")
	check(not fr.is_empty(), "selection frame of the picture")
	if not fr.is_empty():
		ed.snap_on = true
		var pivot: Vector2 = fr["center"]
		var h: Vector2 = fr["rot_handle"]
		var v0 := ed.hist.ur.get_version()
		sel.on_press(h, {})
		var to := pivot + (h - pivot).rotated(deg_to_rad(37.0))
		sel.on_move(to, {"shift": false})
		near(MapProps.norm_deg(Store.f(_bg()["rotation"])), 30.0, "handle snaps to 15° steps (37° → 30°)", 0.05)
		sel.on_move(to, {"shift": true})
		near(MapProps.norm_deg(Store.f(_bg()["rotation"])), 37.0, "⇧: free angle", 0.05)
		sel.on_release(to, {"shift": true})
		check(ed.hist.ur.get_version() == v0 + 1, "handle rotation = one undo step")
		check(str(_bg()["fit"]) == "free", "turned by hand: fit free")
		ed.hist.undo()
		near(Store.f(_bg()["rotation"]), 0.0, "undo handle rotation")
	ed.set_tool("select")
	ed.clear_selection()
	# wave 11 (fiteditor, M11): the grid tool's picture calibration is gone (its maths: section 1 above) — a picture turned
	# by 30° is aligned with "Align map …": Offset / Size run, Refine and the picture's record need a right angle
	p.set_bg("rotation", 30.0)
	check(ed.begin_align("image", bid) and ed.fit.running(), "30°: Align map … runs")
	check(not ed.fit.session.refine_ok() and ed.fit.session.why_no_refine() == MapFit.WHY_ROTATED, "30°: Refine unavailable with the reason")
	ed.fit.session.press(Vector2(900, 900))
	ed.fit.session.motion(Vector2(930, 910))
	ed.fit.session.release(Vector2(930, 910))
	ed.fit.done()
	check((ed.fit.last_result.get("record", {}) as Dictionary).is_empty() and Store.f(_bg().get("ppc", 0.0)) < 1.0, "30°: no record, no stamps")
	check(not ed.get_tool("grid").has_method("apply_span") and not ed.get_tool("grid").has_method("apply_box"), "M11: no calibration in the grid tool")
	ed.hist.undo()
	p.set_bg("rotation", 0.0)
	p.set_bg("ppc", 0.0)
	ed.set_tool("select")

# ================================================================ 2: grid crossing (origin)

func _test_origin() -> void:
	var p := ed.map_panel
	p.set_bg("offset", [0.0, 0.0])
	var v0 := ed.hist.ur.get_version()
	p.set_bg("grid_origin", [12.5, 34.0])
	check(Store.v2(_bg()["grid_origin"]) == Vector2(12.5, 34.0), "origin typed in")
	check(ed.hist.ur.get_version() == v0 + 1, "origin field = one undo step")
	p.refresh()
	var spins := _find(p, func(n: Node) -> bool: return n is SpinBox and absf((n as SpinBox).value - 12.5) < 0.001)
	check(not spins.is_empty(), "origin field shows 12.5")
	ed.hist.undo()
	check(Store.v2(_bg()["grid_origin"]) != Vector2(12.5, 34.0), "undo origin")
	# wave 11 (fiteditor, M11): no "pick a grid crossing" button any more — "Align map …" stores the picture's crossing
	check(_find(p, func(n: Node) -> bool: return n is Button and (n as Button).tooltip_text == I18n.t("Pick a grid crossing on the picture")).is_empty(), "the crossing pick button is gone")
	check(ed.begin_align("image", str(_bg()["id"])) and ed.fit.running(), "Align map … on the background")
	var s := ed.fit.session
	s.press(Vector2(700, 700))
	s.motion(Vector2(721, 709))
	s.release(Vector2(721, 709))
	var v1 := ed.hist.ur.get_version()
	ed.fit.done()
	var rec: Dictionary = ed.fit.last_result.get("record", {})
	check(not rec.is_empty() and Store.v2(_bg()["grid_origin"]).distance_to(MapFit.offset(rec)) < 0.001, "Done stores the picture's crossing (%s)" % str(_bg().get("grid_origin")))
	check(ed.hist.ur.get_version() == v1 + 1, "the alignment = one undo step")
	ed.hist.undo()
	check(Store.v2(_bg()["grid_origin"]).distance_to(MapFit.offset(rec)) > 0.01 or MapFit.offset(rec) == Vector2.ZERO, "undo")
	ed.set_tool("select")

# ================================================================ 3: hex through the grid tool

func _test_hex_tool() -> void:
	# wave 11 (fiteditor, M11): hex maps are aligned with "Align map …" (the grid tool's hex calibration is gone; its maths
	# is section 3 above): the session runs on the map's hex lattice; Two crossings is refused there with the reason
	var p := ed.map_panel
	p.set_grid("type", "hex_h")
	check(ed.begin_align("image", str(_bg()["id"])) and ed.fit.running(), "hex: Align map … runs")
	var s := ed.fit.session
	check(s.scene_type() == "hex_h", "hex: on the map's hex lattice")
	s.next()
	check(not s.two_ok() and s.why_no_two() == MapFitSession.WHY_TWO_HEX, "hex: Two crossings refused with the reason")
	check(s.next() and s.step == MapFitSession.REFINE, "hex: Refine available")
	ed.fit.cancel()
	var g: EdTool = ed.get_tool("grid")
	check(not g.has_method("start_calibration") and str(g.hint()).length() > 0, "hex: no calibration in the grid tool, hint")
	p.set_grid("type", "square")
	ed.set_tool("select")

# ================================================================ 5: "Image px / cell" field

func _test_ppc_field() -> void:
	var p := ed.map_panel
	ed.load_doc(Model.map("Ppc", 3000, 2000))
	await get_tree().process_frame
	var file_item := Library.create_item("image", "Seventy", {"category": "map_image", "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_source": "file"}})
	p.set_background(str(file_item["id"]))
	p.rebuild()
	var e: LineEdit = p.get("_ppc_edit")
	check(e != null, "ppc field exists")
	if e == null:
		return
	var src := _sibling_label(e)
	check(e.text.is_empty() and e.placeholder_text.contains("70"), "field shows the effective 70 as its hint (text '%s', hint '%s')" % [e.text, e.placeholder_text])
	check(not e.placeholder_text.begins_with("0") and not e.text.begins_with("0"), "never a misleading 0")
	check(src != null and (src.text.contains("from the file") or src.text.contains("Datei")), "source 'from the file' (%s)" % (src.text if src else "-"))
	var v0 := ed.hist.ur.get_version()
	e.text = "70"
	e.text_submitted.emit(e.text)
	check(ed.hist.ur.get_version() == v0 and Store.f(_bg()["ppc"]) == 0.0, "typing the same value stores nothing")
	e.text = "72,5"
	e.text_submitted.emit(e.text)
	near(Store.f(_bg()["ppc"]), 72.5, "typed override stored")
	p.refresh()
	check(e.text == "72.5" and (src.text.contains("calibrated") or src.text.contains("kalibriert") or src.text.contains("eingegeben")), "override shown with its source (%s / %s)" % [e.text, src.text])
	ed.hist.undo()
	p.refresh()
	check(Store.f(_bg()["ppc"]) == 0.0 and e.text.is_empty(), "undo: back to the file value")
	# detected / please check / estimated sources
	for spec: Array in [[0.9, "detected", "detected"], [0.45, "detected", "please check"], [0.1, "estimated", "estimated"]]:
		var it := Library.create_item("image", "Det %s" % str(spec[0]), {"category": "map_image", "meta": {"w": 1000, "h": 1000, "grid_px": 100.0, "grid_source": spec[1], "grid_confidence": spec[0], "grid_detect_v": LibGridDetect.VERSION}})
		p.set_background(str(it["id"]))
		p.rebuild()
		e = p.get("_ppc_edit")
		src = _sibling_label(e)
		check(e.placeholder_text.contains("100") and src != null and src.text.contains(str(spec[2])), "source label '%s' (%s)" % [spec[2], src.text if src else "-"])
	# unknown: no number at all, the hint says so
	var unk := Library.create_item("image", "Unknown", {"category": "object", "meta": {"w": 1000, "h": 1000}})
	p.set_background(str(unk["id"]))
	p.rebuild()
	e = p.get("_ppc_edit")
	check(e.text.is_empty() and not e.placeholder_text.contains("0 px"), "unknown: empty field, no 0 (hint '%s')" % e.placeholder_text)


func _sibling_label(e: Control) -> Label:
	if e == null or e.get_parent() == null:
		return null
	for c in e.get_parent().get_children():
		if c is Label:
			return c
	return null

# ================================================================ 4: detection when a picture becomes the background

func _test_detect_background() -> void:
	var dir := OS.get_user_data_dir().path_join("mapgap_bg")
	Store.ensure_dir(dir)
	var path := dir.path_join("Ruins battle map.png")
	Pics.make(1500, 1100, 100.0, Vector2(30, 40), {"noise": 0.2}).save_png(path)
	ed.load_doc(Model.map("Detect", 3000, 2000))
	await get_tree().process_frame
	var ids := {"v": []}
	ed.import_files(PackedStringArray([path]), func(got: Array) -> void: ids["v"] = got, {"category": "map_image"})
	for i in 300:
		if not (ids["v"] as Array).is_empty():
			break
		await get_tree().process_frame
	check(not (ids["v"] as Array).is_empty(), "picture imported")
	if (ids["v"] as Array).is_empty():
		return
	var aid := str(ids["v"][0])
	# the import itself queued a detection; choosing it as background waits for it
	_toasts.clear()
	var bid := ed.map_panel.set_background(aid)
	check(not bid.is_empty(), "imported picture is the background")
	for i in 400:
		if not Library.is_detecting_grid(aid):
			break
		await get_tree().process_frame
	await get_tree().process_frame
	var st := MapProps.grid_status(Library.get_item(aid))
	check(str(st["state"]) == "detected" and absf(float(st["px"]) - 100.0) < 0.5, "library item detected 100 px (%s)" % str(st))
	near(Store.f(ed.doc["grid"]["px"]), 100.0, "map grid = detected cell size", 0.5)
	var off := Store.v2(ed.doc["grid"]["offset"])
	check(Vector2(fposmod(off.x - 30.0 + 50.0, 100.0) - 50.0, fposmod(off.y - 40.0 + 50.0, 100.0) - 50.0).length() < 2.0, "map grid through the detected crossing (%s)" % str(off))
	check(Vector2(ed.doc["size"][0], ed.doc["size"][1]) == Vector2(1500, 1100), "empty map took the picture size")
	# apply_detection never overrides a grid the user changed
	ed.map_panel.set_grid("px", 90.0)
	check(not ed.map_panel.apply_detection(aid, {"px": 100.0, "offset": [30.0, 40.0]}), "changed grid kept")
	near(Store.f(ed.doc["grid"]["px"]), 90.0, "user grid kept")


# ================================================================ 8: layers × levels, ⌘D

func _test_layers_levels() -> void:
	var doc := Model.map("Layers", 2000, 1500)
	MapLevels.migrate(doc)
	(doc["layers"] as Array).append({"id": "extra", "name": "Extra", "visible": true, "locked": false, "gm_only": false})
	var sh := Model.map_image("pic")
	sh["layer"] = "extra"
	(doc["images"] as Array).append(sh)
	var up := MapLevels.add(doc, "Upper")
	var hidden_img := Model.map_image("pic2")
	hidden_img["layer"] = "extra"
	MapLevels.switch(doc, str(up["id"]))
	(doc["images"] as Array).append(hidden_img)
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	ed.load_doc(doc)
	await get_tree().process_frame
	var lt: EdLayers = ed.get("_layers")
	check(lt != null and lt.remove_layer("extra"), "layer removed")
	# layersedit (wave 9): every level owns its sub-layers now — removing "extra" on this level leaves the other
	# level's own "extra" (and its items) alone (before wave 9 the list was shared and the items had to move)
	var hd: Dictionary = MapLevels.data_of(ed.doc, str(up["id"]))
	var kept := false
	for im: Dictionary in hd.get("images", []):
		if str(im["id"]) == str(hidden_img["id"]) and str(im.get("layer", "")) == "extra":
			kept = true
	check(kept and not MapLayers.find_layer(hd.get("layers", []), "extra").is_empty(), "the other level keeps its own sub-layer and items")
	ed.hist.undo()
	var back := false
	for l: Dictionary in MapLevels.list(ed.doc):
		if str(l["id"]) == str(up["id"]):
			for im2: Dictionary in (l["data"] as Dictionary).get("images", []):
				back = back or (str(im2["id"]) == str(hidden_img["id"]) and str(im2.get("layer", "")) == "extra")
	check(back, "undo restores the hidden level's layer")


func _test_cmd_d() -> void:
	var doc := Model.map("Dup", 2000, 1500)
	ed.load_doc(doc)
	var w := Model.wall()
	w["points"] = [[100.0, 100.0], [400.0, 100.0]]
	ed.add_items("Wall", [{"kind": "wall", "item": w}])
	ed.select([{"kind": "wall", "id": str(w["id"])}])
	var n0 := ed.arr("wall").size()
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_D
	k.meta_pressed = true
	k.shift_pressed = true
	check(not ed.handle_key(k), "⌘⇧D is not the duplicate shortcut (dice tray)")
	check(ed.arr("wall").size() == n0, "⌘⇧D duplicated nothing")
	k.shift_pressed = false
	check(ed.handle_key(k), "⌘D handled")
	check(ed.arr("wall").size() == n0 + 1, "⌘D duplicates")

# ================================================================ 6: sidecars

func _touch_png(path: String, c: Color) -> void:
	var img := Image.create(16, 16, false, Image.FORMAT_RGB8)
	img.fill(c)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)


func _test_sidecars() -> void:
	var doc := Model.map("Tower", 1000, 800)
	MapLevels.migrate(doc)
	var item := Library.create_item("map", "Tower", {"doc": doc})
	var id := str(item["id"])
	var base := Library.doc_path(id).get_basename()
	var ws := App.ws()
	var rel := func(p: String) -> String: return p.substr(ws.length() + 1)
	var up := MapLevels.add(doc, "Upper")
	var uid := str(up["id"])
	var t_main := base + ".terrain.png"
	var t_up := MapLevels.level_file(base + ".terrain.png", uid)
	var c_up := MapLevels.level_file(base + ".cave.png", uid)
	var f_main := base + ".fog.png"
	var f_up := MapLevels.level_file(base + ".fog.png", uid)
	for pth: String in [t_main, t_up, c_up, f_main, f_up]:
		_touch_png(pth, Color.RED)
	doc["terrain"] = Model.terrain()
	doc["terrain"]["enabled"] = true
	doc["terrain"]["file"] = rel.call(t_main)
	var ud: Dictionary = up["data"]
	ud["terrain"] = Model.terrain()
	ud["terrain"]["enabled"] = true
	ud["terrain"]["file"] = rel.call(t_up)
	ud["cave"] = Model.cave()
	ud["cave"]["enabled"] = true
	ud["cave"]["file"] = rel.call(c_up)
	Library.save_doc(id, doc)
	var files := Library.map_sidecar_files(id)
	for pth: String in [t_main, t_up, c_up, f_main, f_up]:
		check(files.has(pth), "sidecar listed: %s" % pth.get_file())
	# duplicate: own copies of every level's files, references rewritten per level
	var copy := Library.duplicate_item(id)
	var cid := str(copy["id"])
	var cbase := Library.doc_path(cid).get_basename()
	var cdoc := Library.load_doc(cid)
	var cup := {}
	for l: Dictionary in cdoc.get("levels", []):
		if str(l["id"]) == uid:
			cup = l["data"]
	var ct := MapMaskLayer.resolve_path(str(cdoc["terrain"]["file"]))
	var ctu := MapMaskLayer.resolve_path(str((cup.get("terrain", {}) as Dictionary).get("file", "")))
	var ccu := MapMaskLayer.resolve_path(str((cup.get("cave", {}) as Dictionary).get("file", "")))
	check(ct == cbase + ".terrain.png" and FileAccess.file_exists(ct), "copy: main terrain own file (%s)" % ct)
	check(ctu == MapLevels.level_file(cbase + ".terrain.png", uid) and FileAccess.file_exists(ctu), "copy: upper terrain own file (%s)" % ctu)
	check(ccu == MapLevels.level_file(cbase + ".cave.png", uid) and FileAccess.file_exists(ccu), "copy: upper cave own file (%s)" % ccu)
	check(FileAccess.file_exists(cbase + ".fog.png") and FileAccess.file_exists(MapLevels.level_file(cbase + ".fog.png", uid)), "copy: fog of both levels")
	check(Library.map_sidecar_files(cid).size() == 5, "copy has 5 sidecars (%d)" % Library.map_sidecar_files(cid).size())
	# rename: names only, files stay
	var live := Library.get_item(id)
	live["name"] = "Tower renamed"
	Library.save_item(live)
	check(Library.map_sidecar_files(id).size() == 5, "rename keeps the sidecars")
	# a third map shares the original's upper terrain (pre-wave-5 copy): delete keeps that one
	var share := Model.map("Share", 1000, 800)
	share["terrain"] = Model.terrain()
	share["terrain"]["file"] = rel.call(t_up)
	var sitem := Library.create_item("map", "Share", {"doc": share})
	Library.delete_item(id)
	check(not FileAccess.file_exists(t_main) and not FileAccess.file_exists(c_up) and not FileAccess.file_exists(f_up) and not FileAccess.file_exists(f_main), "delete: the map's level files are gone")
	check(FileAccess.file_exists(t_up), "delete: a file another map uses is kept")
	check(FileAccess.file_exists(ctu) and FileAccess.file_exists(ccu), "delete: the copy's files are untouched")
	Library.delete_item(str(sitem["id"]))
	Library.delete_item(cid)
	check(not FileAccess.file_exists(ctu) and not FileAccess.file_exists(ccu) and not FileAccess.file_exists(cbase + ".fog.png"), "copy deleted with its level files")
	check(not FileAccess.file_exists(t_up), "last user gone: shared file trashed")

# ================================================================ 7: ghost

func _test_ghost_plan() -> void:
	var comp := Library.create_item("composite", "Torch", {})
	var img := Library.create_item("image", "Crate", {"category": "object", "meta": {"w": 256, "h": 256}})
	var data := {
		"images": [Model.map_image("")],
		"terrain": {"enabled": true, "file": ""},
		"cave": {"enabled": true, "file": ""},
		"objects": [Model.map_object(str(comp["id"])), Model.map_object(str(img["id"]))],
		"walls": [],
	}
	var plan := MapLevelGhost.plan(data, [{"id": "ground"}, {"id": "objects"}])
	var kinds := plan.map(func(x: Array) -> String: return str(x[1]))
	check(kinds.has("terrain") and kinds.has("cave"), "ghost draws terrain + cave (%s)" % str(kinds))
	check(kinds.has("composite") and kinds.has("object"), "ghost draws composites + image objects (%s)" % str(kinds))
	check(kinds.find("image") < kinds.find("terrain") and kinds.find("terrain") < kinds.find("cave") and kinds.find("cave") < kinds.find("object"), "ghost order: images < terrain < cave < objects")
	data["terrain"]["enabled"] = false
	check(not MapLevelGhost.plan(data, []).map(func(x: Array) -> String: return str(x[1])).has("terrain"), "disabled terrain not drawn")

# ================================================================ 8: library detail grid row

func _test_detail_grid() -> void:
	var it := Library.create_item("image", "Grid row", {"category": "map_image", "meta": {"w": 1400, "h": 1400, "grid_px": 70.0, "grid_source": "detected", "grid_confidence": 0.45, "grid_detect_v": LibGridDetect.VERSION}})
	var row := LibDetail.grid_row(self, str(it["id"]))
	var texts := _find(row, func(n: Node) -> bool: return n is Label).map(func(n: Node) -> String: return (n as Label).text)
	check(str(texts).contains("please check"), "detail: 'please check' shown (%s)" % str(texts))
	row.free()
	var live := Library.get_item(str(it["id"]))
	LibDetail.set_user_grid(live, 72.0)
	Library.save_item(live)
	check(MapProps.grid_status(live)["state"] == "file" and MapProps.item_ppc(live) == 72.0, "a typed library value is known")
	check(not Library.needs_grid_detection(str(it["id"])), "a typed value is never re-detected")
	var row2 := LibDetail.grid_row(self, str(it["id"]))
	var t2 := _find(row2, func(n: Node) -> bool: return n is Label).map(func(n: Node) -> String: return (n as Label).text)
	check(str(t2).contains("entered"), "detail: 'entered' (%s)" % str(t2))
	row2.free()


func _find(n: Node, pred: Callable) -> Array:
	var out: Array = []
	for c in n.get_children():
		if pred.call(c):
			out.append(c)
		out.append_array(_find(c, pred))
	return out
