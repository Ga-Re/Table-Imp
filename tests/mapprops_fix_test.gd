extends Node
## Wave 7 review fixes of the map properties (KEY mapprops-fix), headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapprops_fix_test.gd
## 1  fit modes / reset keep the calibrated grid phase of the picture (img.grid_origin)
## 2  the importer's grid GUESS (meta.grid_guess) is not a known cell size
## 3  set_background never takes over an overlay image on a higher layer
## 4  aligning a rotated, non-uniformly stretched background stores the right ppc (wave 11, fiteditor M11: "Align map …"
##    replaced the grid tool's calibration, see _align_to)
## 5  a map-disabled map sound switched on in the mixer is restored with the scene
## 6  "Fade all" (panic) keeps map sounds off when the scene is entered again

var failures := 0
var ed: MapEditorView
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, eps: float = 0.01) -> void:
	check(absf(a - b) <= eps, "%s (got %f, expected %f)" % [msg, a, b])


## Distance of map point p to the nearest crossing of the map grid (px, offset).
func grid_err(p: Vector2) -> Vector2:
	var px := Store.f(ed.doc["grid"]["px"])
	var off := Store.v2(ed.doc["grid"]["offset"])
	return Vector2(fposmod(p.x - off.x + px * 0.5, px) - px * 0.5, fposmod(p.y - off.y + px * 0.5, px) - px * 0.5)


## Map position of a picture px of the background (as drawn by its MapImage node).
func pic(local: Vector2) -> Vector2:
	return MapProps.image_xform(MapProps.background(ed.doc)) * local


## wave 11 (fiteditor, M11): the old box / two-click calibration is gone — "Align map …" puts the background's crossings
## (cells `ppc` picture px, first crossing `origin`) onto the map grid: OFFSET (the crossing nearest the crosshair onto
## it) + REFINE (a pull 4 × 3 picture cells away onto 4 × 3 map cells, per picture axis), Done stamps ppc / grid_origin.
func _align_to(ppc: float, origin: Vector2) -> bool:
	var bg := MapProps.background(ed.doc)
	if bg.is_empty() or not ed.begin_align("image", str(bg["id"])):
		return false
	if ed.fit.question != null:
		ed.fit.confirm_question()
	var s := ed.fit.session
	var loc := s.xform().affine_inverse() * s.crosshair
	var cross := origin + ((loc - origin) / ppc).round() * ppc
	var at := s.xform() * cross
	s.press(at)
	s.motion(s.crosshair)
	s.release(s.crosshair)
	s.next()
	s.next()
	var g := MapGeo.grid_px(s.grid)
	var xf := s.xform()
	var ok := s.refine_pair(s.anchor_local + Vector2(4, 3) * ppc, s.crosshair + xf.x.normalized() * 4.0 * g + xf.y.normalized() * 3.0 * g)
	ed.fit.done()
	return ok


func run() -> void:
	await Library.wait_idle()
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	_test_math()
	await _open_editor()
	await _test_phase()
	_test_rotated_stretch()
	await _test_guess()
	await _test_overlay()
	ed.queue_free()
	await get_tree().process_frame
	await _test_audio()
	print("mapprops_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _open_editor() -> void:
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Fix", 3000, 2000))
	ed.show_map_properties()
	await get_tree().process_frame

# ================================================================ pure math

func _test_math() -> void:
	check(Store.v2(Model.map_image("a")["grid_origin"]) == Vector2.ZERO, "map_image has grid_origin [0, 0]")
	var old := {"images": [{"id": "i", "asset_id": "x"}]}
	MapProps.migrate(old)
	check(old["images"][0].has("grid_origin"), "migration fills grid_origin")
	# fit with a non-zero picture grid phase: 140 px cells, first crossing at 37 / 11
	var doc := Model.map("M", 3000, 2000)
	doc["grid"]["px"] = 100.0
	doc["grid"]["offset"] = [20.0, 30.0]
	var img := Model.map_image("x")
	img["pos"] = [5.0, 7.0]
	img["grid_origin"] = [37.0, 11.0]
	var nat := Vector2(2837, 1971)
	var r := MapProps.fit(doc, img, nat, "image", 140.0)
	var placed := img.duplicate()
	for k: String in r["image"]:
		placed[k] = r["image"][k]
	var o := MapProps.image_xform(placed) * Vector2(37 + 140 * 3, 11 + 140 * 2)
	var e := Vector2(fposmod(o.x - 20.0 + 50.0, 100.0) - 50.0, fposmod(o.y - 30.0 + 50.0, 100.0) - 50.0)
	check(e.length() < 0.05, "fit image: picture crossings on the map grid (err %s)" % str(e))
	var g := MapProps.fit(doc, img, nat, "grid", 140.0)
	near(Store.f(g["grid"]["px"]), 140.0, "fit grid: px")
	check(Store.v2(g["grid"]["offset"]).distance_to(Vector2(42, 18)) < 0.01, "fit grid: offset = picture origin on the map (got %s)" % str(g["grid"]["offset"]))
	# origin_for is the inverse of origin_on_map (rotated, scaled)
	var rot := Model.map_image("x")
	rot["pos"] = [1000.0, 50.0]
	rot["rotation"] = 90.0
	rot["scale"] = 2.0
	var lo := MapProps.origin_for(rot, MapProps.image_xform(rot) * Vector2(37 + 140, 11 + 280), 140.0)
	check(lo.distance_to(Vector2(37, 11)) < 0.02, "origin_for on a rotated picture (got %s)" % str(lo))
	# map_axis_factor swaps at 90 / 270°
	rot["stretch"] = [0.5, 1.5]
	check(MapProps.map_axis_factor(rot) == Vector2(3.0, 1.0), "map_axis_factor swaps at 90°")
	near(MapProps.ppc_from_map_px(rot, 420.0, 0), 140.0, "ppc from a map-x span at 90°")
	near(MapProps.ppc_from_map_px(rot, 140.0, 1), 140.0, "ppc from a map-y span at 90°")
	check(int(MapProps.calibrate_span(Vector2.ZERO, Vector2(700, 3), 5)["axis"]) == 0, "span axis x")
	check(int(MapProps.calibrate_span(Vector2.ZERO, Vector2(2, 700), 5)["axis"]) == 1, "span axis y")
	check(int(MapProps.calibrate_span(Vector2.ZERO, Vector2(700, 700), 5)["axis"]) == -1, "diagonal span: both axes")
	# guess handling
	check(MapProps.item_ppc({"meta": {"grid_px": 200.0, "grid_guess": true}}) == 0.0, "a grid guess is not a known ppc")
	near(MapProps.item_ppc_estimate({"meta": {"grid_px": 200.0, "grid_guess": true}}), 200.0, "estimate of a guess")
	near(MapProps.item_ppc({"meta": {"grid_px": 140.0}}), 140.0, "a declared grid stays known")
	check(MapProps.item_ppc_estimate({"meta": {"grid_px": 140.0}}) == 0.0, "no estimate for a declared grid")
	# background lookup ignores overlays on higher layers
	var d2 := Model.map("O", 1000, 1000)
	var ov := Model.map_image("o")
	ov["layer"] = "objects"
	(d2["images"] as Array).append(ov)
	check(MapProps.background_index(d2) == -1, "only an overlay on 'objects': no background")
	var gr := Model.map_image("g")
	(d2["images"] as Array).append(gr)
	check(MapProps.background_index(d2) == 1, "first image on the ground layer is the background")

# ================================================================ 1: grid phase

func _test_phase() -> void:
	var p := ed.map_panel
	var item := Library.create_item("image", "Phase 140", {"category": "map_image", "meta": {"w": 2837, "h": 1971}})
	var bid := p.set_background(str(item["id"]))
	check(not bid.is_empty(), "background set")
	await get_tree().process_frame
	var node := ed.view.get_item_node("image", bid) as MapImage
	check(node != null and node.get_transform().is_equal_approx(MapProps.image_xform(MapProps.background(ed.doc))), "image_xform = the MapImage node transform")
	var g: EdTool = ed.get_tool("grid")
	check(_align_to(140.0, Vector2(37, 11)), "aligned (Align map …)")
	var bg := MapProps.background(ed.doc)
	near(Store.f(bg["ppc"]), 140.0, "ppc stored")
	check(Store.v2(bg["grid_origin"]).distance_to(Vector2(37, 11)) < 0.02, "grid origin stored (got %s)" % str(bg["grid_origin"]))
	var probe := Vector2(37 + 140 * 7, 11 + 140 * 4)
	# image follows grid: the picture stays on the calibrated grid
	check(p.set_fit("image"), "fit image")
	check(grid_err(pic(probe)).length() < 0.05, "image follows grid keeps the calibrated phase (err %s)" % str(grid_err(pic(probe))))
	p.set_grid("px", 100.0)
	check(grid_err(pic(probe)).length() < 0.05, "image follows grid after a cell size change (err %s)" % str(grid_err(pic(probe))))
	near(Store.f(MapProps.background(ed.doc)["scale"]), 100.0 / 140.0, "picture scaled with the grid", 0.0001)
	p.set_grid("offset", [55.0, 12.0])
	g.call("reset_grid")   # image mode: picture back to scale 1, grid through the picture's crossings
	near(Store.f(ed.doc["grid"]["px"]), 140.0, "reset in image mode: px = ppc")
	near(Store.f(MapProps.background(ed.doc)["scale"]), 1.0, "reset in image mode: scale 1")
	check(grid_err(pic(probe)).length() < 0.05, "reset in image mode keeps the phase (err %s)" % str(grid_err(pic(probe))))
	# grid follows image: the grid takes the picture's phase, not its corner
	p.set_fit("free")
	p.set_bg("offset", [300.0, 200.0])
	p.set_grid("offset", [0.0, 0.0])
	check(p.set_fit("grid"), "fit grid")
	check(Store.v2(ed.doc["grid"]["offset"]).distance_to(Vector2(fposmod(337.0, 140.0), fposmod(211.0, 140.0))) < 0.01, "grid follows image: offset through the picture's crossings (got %s)" % str(ed.doc["grid"]["offset"]))
	check(grid_err(pic(probe)).length() < 0.05, "grid follows image: crossings match")
	p.set_bg("offset", [333.0, 150.0])   # moving the picture moves the grid with it
	check(grid_err(pic(probe)).length() < 0.05, "grid follows a moved picture")
	# free mode + reset: grid through the picture's crossings
	p.set_fit("free")
	p.set_grid("offset", [1.0, 2.0])
	p.set_grid("px", 90.0)
	g.call("reset_grid")
	near(Store.f(ed.doc["grid"]["px"]), 140.0, "reset free: px")
	check(grid_err(pic(probe)).length() < 0.05, "reset free keeps the phase")
	# rotated 90° picture, image follows grid
	p.set_bg("rotation", 90.0)
	g.call("reset_grid")
	check(grid_err(pic(probe)).length() < 0.05, "reset on a 90° picture keeps the phase (err %s)" % str(grid_err(pic(probe))))
	p.set_grid("px", 120.0)
	check(p.set_fit("image"), "fit image at 90°")
	check(grid_err(pic(probe)).length() < 0.05, "image follows grid at 90° (err %s)" % str(grid_err(pic(probe))))
	# a new picture forgets the old phase
	var other := Library.create_item("image", "Other", {"category": "map_image", "meta": {"w": 1000, "h": 800}})
	p.set_background(str(other["id"]))
	bg = MapProps.background(ed.doc)
	check(Store.v2(bg["grid_origin"]) == Vector2.ZERO and Store.f(bg["ppc"]) == 0.0, "replaced picture: ppc + origin reset")
	# undo brings the calibrated phase back
	ed.hist.undo()
	check(Store.v2(MapProps.background(ed.doc)["grid_origin"]).distance_to(Vector2(37, 11)) < 0.02, "undo restores the origin")
	p.set_bg("rotation", 0.0)
	p.set_fit("free")

# ================================================================ 4: rotated + stretched calibration

func _test_rotated_stretch() -> void:
	var p := ed.map_panel
	p.set_bg("rotation", 90.0)
	check(p.set_fit("stretch"), "stretch at 90°")
	var st := Store.v2(MapProps.background(ed.doc)["stretch"])
	check(absf(st.x - st.y) > 0.1, "non-uniform stretch (%s)" % str(st))
	# wave 11: "Align map …" at 90° — the Refine pull scales each PICTURE axis (picture y = map x here)
	check(_align_to(140.0, Vector2(37, 11)), "aligned at 90° stretched")
	var bg := MapProps.background(ed.doc)
	near(Store.f(bg["ppc"]), 140.0, "ppc along the picture's x at 90° stretched", 0.05)
	near(Store.f(bg.get("ppc_y", bg["ppc"])), 140.0, "ppc along the picture's y at 90° stretched", 0.05)
	check(Store.v2(bg["grid_origin"]).distance_to(Vector2(37, 11)) < 0.05, "origin on a rotated stretched picture (%s)" % str(bg["grid_origin"]))
	check(grid_err(pic(Vector2(37 + 140 * 6, 11 + 140 * 5))).length() < 0.05, "the picture's crossings lie on the map grid at 90°")
	p.set_bg("rotation", 0.0)
	p.set_fit("free")

# ================================================================ 2: grid guess

func _test_guess() -> void:
	ed.load_doc(Model.map("Guess", 3000, 2000))
	await get_tree().process_frame
	var p := ed.map_panel
	var item := Library.create_item("image", "Cave", {"category": "map_image", "meta": {"w": 1400, "h": 1400, "grid_px": 200.0, "grid_guess": true}})
	_toasts.clear()
	p.set_background(str(item["id"]))
	check(ed.doc["size"] == [1400.0, 1400.0], "empty map takes the picture size")
	near(Store.f(ed.doc["grid"]["px"]), 200.0, "estimate used as a start value")
	check(_toasts.any(func(t: String) -> bool: return t.contains("estimated") or t.contains("geschätzt")), "the GM is told the grid is only estimated")
	check(MapProps.image_ppc(MapProps.background(ed.doc), item) == 0.0, "estimate is not the picture's known ppc")
	check(not p.set_fit("image"), "image follows grid refused without calibration")
	check(not p.set_fit("grid"), "grid follows image refused without calibration")
	p.rebuild()
	var found := {"est": false, "file": false}
	for n in _labels(p):
		if n.text.contains("200 px"):
			found["est"] = found["est"] or n.text.contains("estimated") or n.text.contains("geschätzt")
			found["file"] = found["file"] or n.text.contains("from the file") or n.text.contains("aus der Datei")
	check(found["est"] and not found["file"], "info line says 'estimated', not 'from the file'")
	# Play wraps the image: scale with the estimate, but no (possibly wrong) grid drawn on the TV
	var wrapped := Play.map_doc_for(str(item["id"]))
	near(Store.f(wrapped["grid"]["px"]), 200.0, "Play wrap: estimate as px")
	check(not bool(wrapped["grid"]["visible"]), "Play wrap: estimated grid hidden")
	var known := Library.create_item("image", "Known", {"category": "map_image", "meta": {"w": 1400, "h": 1400, "grid_px": 70.0}})
	var w2 := Play.map_doc_for(str(known["id"]))
	check(Store.f(w2["grid"]["px"]) == 70.0 and bool(w2["grid"]["visible"]), "Play wrap: a declared grid is shown")


func _labels(n: Node) -> Array[Label]:
	var out: Array[Label] = []
	for c in n.get_children():
		if c is Label:
			out.append(c)
		out.append_array(_labels(c))
	return out

# ================================================================ 3: overlay is not the background

func _test_overlay() -> void:
	var doc := Model.map("Overlay", 3000, 2000)
	var ov_item := Library.create_item("image", "Web", {"category": "object", "meta": {"w": 400, "h": 300}})
	var ov := Model.map_image(str(ov_item["id"]))
	ov["layer"] = "objects"
	ov["pos"] = [1200.0, 800.0]
	(doc["images"] as Array).append(ov)
	ed.load_doc(doc)
	await get_tree().process_frame
	var p := ed.map_panel
	check(p.background().is_empty(), "overlay-only map: no background in the panel")
	var pic := Library.create_item("image", "Map", {"category": "map_image", "meta": {"w": 2000, "h": 1400, "grid_px": 100.0}})
	var bid := p.set_background(str(pic["id"]))
	check(ed.arr("image").size() == 2, "background added next to the overlay")
	var by_id := {}
	for it: Dictionary in ed.arr("image"):
		by_id[str(it["id"])] = it
	check(by_id.has(str(ov["id"])) and str(by_id[str(ov["id"])]["asset_id"]) == str(ov_item["id"]) and not bool(by_id[str(ov["id"])]["background"]), "overlay unchanged")
	check(str(by_id[bid]["layer"]) == "ground" and bool(by_id[bid]["background"]), "new background on the ground layer")
	p.remove_background()
	check(ed.arr("image").size() == 1 and str(ed.arr("image")[0]["id"]) == str(ov["id"]), "remove takes the background, not the overlay")

# ================================================================ 5 / 6: map sounds in Play

func _test_audio() -> void:
	var snd := Library.create_item("sound", "Tavern", {"category": "ambience"})
	var snd2 := Library.create_item("sound", "Wind", {"category": "ambience"})
	var c := Campaigns.create_campaign("Fix")
	var s := Campaigns.create_session(str(c["id"]), "S")
	var doc := Model.map("Tavern", 2000, 1400)
	var e1 := Model.map_sound_entry(str(snd["id"]))
	var e2 := Model.map_sound_entry(str(snd2["id"]))
	e2["enabled"] = false
	doc["map_sounds"] = [e1, e2]
	var item := Library.create_item("map", "Tavern", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "A")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	var sc2 := Campaigns.create_scene(str(c["id"]), str(s["id"]), "B")
	Campaigns.save_scene(sc2)
	var a: PlayAudio = Play.audio
	Play.switch_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	var wi := a.find_map_sound(str(e2["id"]))
	check(wi >= 0 and not a.map_sound(wi).is_active(), "map-disabled sound starts off")
	a.set_map_sound_on(wi, true)
	Play.save_now()
	Play.switch_scene(Campaigns.find_scene(str(sc2["id"])))
	await get_tree().process_frame
	Play.switch_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	wi = a.find_map_sound(str(e2["id"]))
	check(wi >= 0 and a.map_sound(wi).is_active(), "GM's 'on' for a map-disabled sound restored with the scene")
	check(a.map_sound(a.find_map_sound(str(e1["id"]))).is_active(), "enabled sound plays")
	# panic: off, and stays off when the scene is entered again
	a.panic(0.05)
	for ms in a.map_sounds():
		check(not ms.is_active() and ms.live.get("on") == false, "panic switches map sound %s off" % ms.entry_id())
	Play.save_now()
	var st: Variant = Store.read_json(Play.state_path(), {})
	var saved: Dictionary = (st as Dictionary).get("audio", {}).get("map_sounds", {})
	check(saved.get(str(e1["id"]), {}).get("on") == false, "panic persisted in state.json")
	Play.switch_scene(Campaigns.find_scene(str(sc2["id"])))
	await get_tree().process_frame
	Play.switch_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	for ms in a.map_sounds():
		check(not ms.is_active(), "after panic + re-enter map sound %s stays off" % ms.entry_id())
	# the GM can switch it on again
	var ti := a.find_map_sound(str(e1["id"]))
	a.set_map_sound_on(ti, true)
	check(a.map_sound(ti).is_active(), "switch on again after panic")
	Play.stop()
	await get_tree().process_frame
