extends Node
## Wave 7 "map properties" tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapprops_test.gd
## Model fields + migration, MapProps math (fit modes, rotation, calibration), engine hooks (stretch, grid on TV),
## the editor's Map tab (background, grid, calibration, map sounds, one undo step each), the TV scale chain
## (70 / 100 / 140 / 256 px cells, map + scene switches, image / video maps) and map sounds in the Play mixer.

var failures := 0
var ed: MapEditorView


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, eps: float = 0.01) -> void:
	check(absf(a - b) <= eps, "%s (got %f, expected %f)" % [msg, a, b])


func nearv(a: Vector2, b: Vector2, msg: String, eps: float = 0.05) -> void:
	check(a.distance_to(b) <= eps, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	_test_model()
	_test_math()
	await _test_engine()
	await _test_editor()
	_test_tv_scale_pure()
	await _test_play()
	_test_i18n()
	print("mapprops_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ model

func _test_model() -> void:
	var m := Model.map()
	check(m.has("map_sounds") and (m["map_sounds"] as Array).is_empty(), "map has map_sounds")
	check(bool(m["grid"]["tv_visible"]) and Store.f(m["grid"]["line_width"]) == 0.0, "grid tv_visible / line_width defaults")
	var img := Model.map_image("a")
	check(img["fit"] == "free" and not bool(img["background"]) and Store.v2(img["stretch"]) == Vector2.ONE and Store.f(img["ppc"]) == 0.0, "map_image wave 7 defaults")
	var e := Model.map_sound_entry("s")
	check(not str(e["id"]).is_empty() and bool(e["loop"]) and bool(e["enabled"]) and Store.f(e["fade_in"]) == 2.0, "map_sound_entry defaults")
	# migration of an old document
	var old := {"version": 1, "name": "Alt", "size": [1000, 800], "grid": {"type": "square", "px": 70.0},
		"images": [{"id": "i1", "asset_id": "x", "pos": [0, 0], "scale": 1.0}],
		"map_sounds": [{"asset_id": "s1"}, "junk"]}
	Model.fill(old, Model.map())
	MapProps.migrate(old)
	check(bool(old["grid"]["tv_visible"]), "old grid gets tv_visible")
	check(old["images"][0]["fit"] == "free" and old["images"][0]["id"] == "i1", "old image gets fit, keeps id")
	check((old["map_sounds"] as Array).size() == 1 and not str(old["map_sounds"][0]["id"]).is_empty() and bool(old["map_sounds"][0]["loop"]), "old map sounds migrated (junk dropped, id added)")

# ================================================================ math

func _test_math() -> void:
	var doc := Model.map("M", 3000, 2000)
	check(MapProps.background_index(doc) == -1, "no background without images")
	var a := Model.map_image("a")
	a["layer"] = "objects"
	var b := Model.map_image("b")
	(doc["images"] as Array).append_array([a, b])
	check(MapProps.background_index(doc) == 1, "unflagged: first image on the ground layer")
	a["background"] = true
	check(MapProps.background_index(doc) == 0, "flagged image wins")
	near(MapProps.item_ppc({"meta": {"grid_px": 140.0}}), 140.0, "item ppc from grid_px")
	near(MapProps.item_ppc({"meta": {"w": 2000, "cols": 20}}), 100.0, "item ppc from cols")
	near(MapProps.item_ppc({"meta": {}}), 0.0, "item ppc unknown")
	# rotation keeps the offset (bounds top-left)
	var nat := Vector2(2000, 1400)
	nearv(MapProps.pos_for_offset(Vector2.ZERO, nat, 90.0), Vector2(1400, 0), "90°: pos for offset 0")
	nearv(MapProps.pos_for_offset(Vector2(10, 20), nat, 180.0), Vector2(2010, 1420), "180°: pos for offset")
	var img := Model.map_image("p")
	img["rotation"] = 90.0
	img["pos"] = [1400.0, 0.0]
	nearv(MapProps.offset_of(img, nat), Vector2.ZERO, "offset of a 90° image")
	nearv(MapProps.bounds_size(img, nat), Vector2(1400, 2000), "bounds of a 90° image")
	# fit modes
	img = Model.map_image("p")
	img["pos"] = [30.0, 10.0]
	var r := MapProps.fit(doc, img, nat, "grid", 140.0)
	near(float(r["grid"]["px"]), 140.0, "grid follows image: px")
	nearv(Store.v2(r["grid"]["offset"]), Vector2(30, 10), "grid follows image: offset = picture corner")
	r = MapProps.fit(doc, img, nat, "image", 140.0)
	near(float(r["image"]["scale"]), 100.0 / 140.0, "image follows grid: scale", 0.0001)
	check((r["grid"] as Dictionary).is_empty(), "image follows grid leaves the grid alone")
	nearv(Store.v2(r["image"]["pos"]), Vector2(0, 0), "image follows grid: corner snapped to the grid")
	r = MapProps.fit(doc, img, nat, "stretch", 0.0)
	nearv(Store.v2(r["image"]["stretch"]), Vector2(1.5, 2000.0 / 1400.0), "stretch fills the map", 0.001)
	img["rotation"] = 90.0
	r = MapProps.fit(doc, img, nat, "stretch", 0.0)
	var fitted := img.duplicate(true)
	for k: String in r["image"]:
		fitted[k] = r["image"][k]
	nearv(MapProps.bounds_size(fitted, nat), Vector2(3000, 2000), "rotated stretch covers the map", 0.5)
	nearv(MapProps.offset_of(fitted, nat), Vector2.ZERO, "rotated stretch starts at 0,0", 0.5)
	# calibration
	var cb := MapProps.calibrate_box(Rect2(25, 10, 320, 160), 4, 2)
	near(float(cb["px"]), 80.0, "box calibration px")
	nearv(cb["offset"], Vector2(25, 10), "box calibration offset")
	var cs := MapProps.calibrate_span(Vector2(30, 20), Vector2(30 + 5 * 70, 20), 5)
	near(float(cs["px"]), 70.0, "two-click calibration px")
	nearv(cs["offset"], Vector2(30, 20), "two-click calibration offset")
	cs = MapProps.calibrate_span(Vector2(400, 400), Vector2(120, 120), 4)
	near(float(cs["px"]), 70.0, "diagonal two-click (reversed) px")
	check(float(MapProps.calibrate_span(Vector2.ZERO, Vector2(0.5, 0), 3)["px"]) == 0.0, "too short span rejected")
	var gl := MapProps.grid_lines(Rect2(0, 0, 350, 140), 70.0, Vector2(10, 0))
	check((gl["x"] as PackedFloat32Array).size() == 5 and (gl["y"] as PackedFloat32Array).size() == 3, "grid preview lines")

# ================================================================ engine hooks

func _test_engine() -> void:
	var view := MapView.new()
	view.size = Vector2(800, 600)
	add_child(view)
	var doc := Model.map("E", 2000, 1000)
	var img := Model.map_image("")
	img["scale"] = 2.0
	img["stretch"] = [1.5, 0.5]
	(doc["images"] as Array).append(img)
	view.set_map(doc)
	await get_tree().process_frame
	var n := view.get_item_node("image", str(img["id"]))
	check(n != null and n.scale.is_equal_approx(Vector2(3.0, 1.0)), "MapImage applies stretch × scale")
	var grid: MapGrid = view.get("_grid")
	check(grid.visibility_layer == MapView.LAYER_ALL, "grid on the TV by default")
	doc["grid"]["tv_visible"] = false
	view.update_grid()
	check(grid.visibility_layer == MapView.LAYER_GM, "grid GM-only when not shown on the TV")
	doc["grid"]["line_width"] = 6.0
	view.update_grid()
	near(float((grid.material as ShaderMaterial).get_shader_parameter("line_width")), 6.0, "explicit line width")
	view.queue_free()

# ================================================================ editor Map tab

func _test_editor() -> void:
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Taverne", 3000, 2000))
	ed.show_map_properties()
	await get_tree().process_frame
	await get_tree().process_frame
	var p := ed.map_panel
	check(p != null and p.is_visible_in_tree(), "Map tab visible")
	# scene-editor package P1: the map settings window — "general" of the dock tab is "size" (Size & levels) now
	for key in ["general", "background", "grid", "trace", "size", "tv", "sounds"]:
		check(p.is_section_open(key), "section %s built" % key)
	var pic := Library.create_item("image", "Taverne 20x14", {"category": "map_image", "meta": {"w": 1400, "h": 980, "grid_px": 70.0}})
	var snd := Library.create_item("sound", "Tavernenlärm", {"category": "ambience"})
	var sfx := Library.create_item("sound", "Knarren", {"category": "sfx"})
	# ---- background (one undo step, empty map takes the picture's size and grid)
	var before := JSON.stringify(ed.doc)
	var bid := p.set_background(str(pic["id"]))
	check(not bid.is_empty() and ed.arr("image").size() == 1, "background added")
	check(bool(ed.arr("image")[0]["background"]), "background flagged")
	check(ed.doc["size"] == [1400.0, 980.0], "empty map takes the picture size")
	near(Store.f(ed.doc["grid"]["px"]), 70.0, "empty map takes the picture grid")
	ed.hist.undo()
	check(JSON.stringify(ed.doc) == before, "background: one undo step")
	ed.hist.redo()
	check(ed.arr("image").size() == 1, "redo background")
	check(p.set_background(str(snd["id"])).is_empty(), "a sound is no background")
	await get_tree().process_frame
	# ---- rotation keeps the offset
	p.set_bg("rotation", 90.0)
	var bg := MapProps.background(ed.doc)
	nearv(Store.v2(bg["pos"]), Vector2(980, 0), "90° background keeps its corner at 0,0", 0.5)
	p.set_bg("rotation", 0.0)
	# ---- fit: image follows grid, then the grid changes → the image follows
	p.set_grid("px", 100.0)
	check(p.set_fit("image"), "fit image follows grid")
	bg = MapProps.background(ed.doc)
	near(Store.f(bg["scale"]), 100.0 / 70.0, "image scaled to the grid", 0.0001)
	before = JSON.stringify(ed.doc)
	p.set_grid("px", 140.0)
	bg = MapProps.background(ed.doc)
	near(Store.f(bg["scale"]), 2.0, "image follows a grid change", 0.0001)
	ed.hist.undo()
	check(JSON.stringify(ed.doc) == before, "grid change + follow = one undo step")
	# ---- grid follows image
	check(p.set_fit("grid"), "fit grid follows image")
	near(Store.f(ed.doc["grid"]["px"]), 70.0 * Store.f(MapProps.background(ed.doc)["scale"]), "grid = picture cells × scale", 0.01)
	# ---- stretch + map size from image
	check(p.set_fit("stretch"), "fit stretch")
	bg = MapProps.background(ed.doc)
	var nat := EdMapPanel.natural_size(ed, bg)
	nearv(MapProps.bounds_size(bg, nat), Store.v2(ed.doc["size"]), "stretched picture covers the map", 0.5)
	p.set_fit("free")
	p.set_bg("scale", 2.0)
	p.set_bg("offset", [100.0, 50.0])
	nearv(MapProps.offset_of(MapProps.background(ed.doc), nat), Vector2(100, 50), "offset set")
	check(p.size_from_background(), "map size from image")
	check(ed.doc["size"] == [2800.0, 1960.0], "map size = scaled picture")
	nearv(MapProps.offset_of(MapProps.background(ed.doc), nat), Vector2.ZERO, "picture moved to the corner")
	# ---- fit modes needing the picture's cell size refuse without it
	var pic2 := Library.create_item("image", "Ohne Raster", {"category": "map_image", "meta": {"w": 800, "h": 600}})
	p.set_background(str(pic2["id"]))
	check(not p.set_fit("image"), "image follows grid needs px per cell")
	# ---- wave 11 (fiteditor, M11): the grid tool's picture calibration is gone — "Align map …" stores the picture's px per
	# cell (a Refine pull of 4 × 3 picture cells of 60 px onto 4 × 3 map cells), one undo step
	ed.set_tool("grid")
	var g: EdTool = ed.tool
	check(not g.has_method("apply_span") and not g.has_method("start_calibration"), "the grid tool has no picture calibration any more")
	check(ed.begin_align("image", str(MapProps.background(ed.doc)["id"])), "Align map … on the background")
	if ed.fit.question != null:
		ed.fit.confirm_question()
	var s := ed.fit.session
	s.next()
	s.next()
	var gp := MapGeo.grid_px(s.grid)
	var xf0 := s.xform()
	check(s.refine_pair(s.anchor_local + Vector2(4, 3) * 60.0, s.crosshair + xf0.x.normalized() * 4.0 * gp + xf0.y.normalized() * 3.0 * gp), "refine pull")
	ed.fit.done()
	bg = MapProps.background(ed.doc)
	near(Store.f(bg["ppc"]), 60.0, "the alignment stored the picture's px per cell", 0.01)
	check(p.set_fit("image"), "after aligning image-follows-grid works")
	near(Store.f(MapProps.background(ed.doc)["scale"]), gp / 60.0, "the aligned picture keeps its scale", 0.0001)
	p.set_grid("px", 75.0)
	p.set_grid("offset", [0.0, 0.0])
	near(Store.f(MapProps.background(ed.doc)["scale"]), 75.0 / 60.0, "image follows the new cell size", 0.0001)
	g = ed.get_tool("grid")
	# ⌘ + arrows: cell size
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_RIGHT
	g.on_key(k, {"cmd": true, "shift": false, "alt": false})
	near(Store.f(ed.doc["grid"]["px"]), 75.1, "⌘→ grows the cell size")
	g.on_key(k, {"cmd": false, "shift": false, "alt": false})
	near(Store.v2(ed.doc["grid"]["offset"]).x, fposmod(1.0, 75.1), "→ shifts the grid", 0.02)
	var ppc_now := Store.f(MapProps.background(ed.doc)["ppc"])
	g.call("reset_grid")
	near(Store.f(ed.doc["grid"]["px"]), ppc_now, "reset (image follows grid): cell size = the picture's own px per cell", 0.05)
	near(Store.f(MapProps.background(ed.doc)["scale"]), 1.0, "reset (image follows grid): picture back at scale 1", 0.001)
	p.set_fit("free")
	ed.hist.undo()
	ed.hist.undo()
	ed.hist.redo()
	near(Store.f(ed.doc["grid"]["px"]), ppc_now, "undo / redo of the reset", 0.05)
	# ---- grid on the TV
	p.set_grid("tv_visible", false)
	check(not bool(ed.doc["grid"]["tv_visible"]), "tv_visible stored")
	check((ed.view.get("_grid") as MapGrid).visibility_layer == MapView.LAYER_GM, "editor view grid GM-only")
	# ---- map sounds
	before = JSON.stringify(ed.doc)
	var sid := p.add_sound(str(snd["id"]))
	check(not sid.is_empty() and (ed.doc["map_sounds"] as Array).size() == 1, "map sound added")
	check(p.add_sound(str(pic["id"])).is_empty(), "an image is no map sound")
	var rid := p.add_sound(str(sfx["id"]))
	check(bool(p._sound(rid)["random"]), "effects are added as random one-shots")
	var mid := JSON.stringify(ed.doc)
	p.set_sound(sid, "volume", 0.5)
	p.set_sound(sid, "volume", 0.4)
	near(Store.f(p._sound(sid)["volume"]), 0.4, "volume set")
	ed.hist.undo()
	check(JSON.stringify(ed.doc) == mid, "rapid volume edits = one undo step")
	p.set_sound(rid, "interval_min", 90.0)
	check(Store.f(p._sound(rid)["interval_max"]) >= 90.0, "interval max follows min")
	p.move_sound(rid, -1)
	check(str(ed.doc["map_sounds"][0]["id"]) == rid, "map sound moved up")
	p.remove_sound(sid)
	check((ed.doc["map_sounds"] as Array).size() == 1, "map sound removed")
	ed.hist.undo()
	check((ed.doc["map_sounds"] as Array).size() == 2, "remove undone")
	await get_tree().process_frame
	await get_tree().process_frame
	var cards := 0
	for c in _all_children(p._sections["sounds"]):
		if c is PanelContainer and c.get_child_count() > 0 and c.get_child(0) is EdForm:
			cards += 1
	check(cards == 2, "one card per map sound (got %d)" % cards)
	p.toggle_preview(sid)
	check(p.is_previewing(sid), "preview on")
	p.toggle_preview(sid)
	check(not p.is_previewing(), "preview off")
	var data := {"type": "library_item", "id": str(snd["id"]), "ids": [str(snd["id"])], "kind": "sound"}
	check(EdMapPanel._drop_ids(data, ["sound"]).size() == 1 and EdMapPanel._drop_ids(data, ["image"]).is_empty(), "drop payload filter")
	# ---- TV info in the panel
	var info := p.tv_info()
	near(Store.f(info["cell_mm"]), Store.f(Play.profile().get("cell_mm", 25.4)), "panel shows the TV cell size")
	check(not p._tv_main.text.is_empty(), "TV line filled")
	# ---- persistence: map sounds + new fields survive save / load
	ed.save_sync()
	var back: Dictionary = Library.load_doc(ed.map_id) if not ed.map_id.is_empty() else ed.doc
	check(back.get("map_sounds", []).size() == 2 or ed.map_id.is_empty(), "map sounds saved")
	ed.queue_free()
	await get_tree().process_frame


func _all_children(n: Node) -> Array:
	var out: Array = []
	for c in n.get_children():
		out.append(c)
		out.append_array(_all_children(c))
	return out

# ================================================================ TV scale chain

func _profile() -> Dictionary:
	var p := PlayCalibration.default_profile(3840, 2160)
	p["diagonal_in"] = 55.0
	p["fine"] = 1.02
	return p


func _test_tv_scale_pure() -> void:
	var p := _profile()
	var zooms: Array = []
	for ppc: float in [70.0, 100.0, 140.0, 256.0]:
		for w: float in [3840.0, 1920.0]:
			var info := PlayTvScale.for_grid(ppc, p, w)
			near(Store.f(info["cell_mm"]), 25.4, "TV cell for %d px cells at %d px width" % [int(ppc), int(w)], 0.0001)
			# on the glass: zoom × px per cell screen px, at the effective ppi
			near(Store.f(info["zoom"]) * ppc / Store.f(info["ppi"]) * 25.4, 25.4, "zoom × cell / ppi (%d px)" % int(ppc), 0.0001)
		zooms.append(Store.f(PlayTvScale.for_grid(ppc, p, 3840.0)["zoom"]) * ppc)
	for z: float in zooms:
		near(z, zooms[0], "screen px per cell identical for every map", 0.0001)
	p["cell_mm"] = 38.1
	near(Store.f(PlayTvScale.for_grid(256.0, p, 3840.0)["cell_mm"]), 38.1, "1.5 inch cells")
	check(PlayTvScale.describe(PlayTvScale.for_grid(100.0, p, 3840.0)).contains("38.1") or I18n.language == "de", "describe shows mm")


## Real Play flow: scenes with 70 / 100 / 140 / 256 px maps, an image map and a video map → after every switch
## the physical size of a cell on the TV is the calibrated one.
func _test_play() -> void:
	var p := _profile()
	PlayCalibration.save_profile(Play.profile_key(), p)
	var snd_a := Library.create_item("sound", "Kamin", {"category": "ambience"})
	var snd_b := Library.create_item("sound", "Donner", {"category": "sfx"})
	var c := Campaigns.create_campaign("Mapprops")
	var s := Campaigns.create_session(str(c["id"]), "Eins")
	var scenes: Array = []
	var ppcs := [70.0, 100.0, 140.0, 256.0]
	for ppc: float in ppcs:
		var doc := Model.map("Karte %d" % int(ppc), int(ppc * 20), int(ppc * 12))
		doc["grid"]["px"] = ppc
		if ppc == 70.0:
			var e1 := Model.map_sound_entry(str(snd_a["id"]))
			var e2 := Model.map_sound_entry(str(snd_b["id"]))
			e2["random"] = true
			doc["map_sounds"] = [e1, e2]
		elif ppc == 100.0:
			doc["map_sounds"] = [Model.map_sound_entry(str(snd_a["id"]))]
		var item := Library.create_item("map", "Karte %d" % int(ppc), {"doc": doc})
		var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Szene %d" % int(ppc))
		sc["map_id"] = str(item["id"])
		Campaigns.save_scene(sc)
		scenes.append(sc)
	var pic := Library.create_item("image", "Bildkarte_20x10", {"category": "map_image", "meta": {"w": 2800, "h": 1400, "cols": 20}})
	var vid := Library.create_item("video", "Videokarte", {"category": "map_video", "meta": {"w": 1920, "h": 1080, "grid_px": 96.0}})
	for it: Dictionary in [pic, vid]:
		var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), str(it["name"]))
		sc["map_id"] = str(it["id"])
		Campaigns.save_scene(sc)
		scenes.append(sc)
	var expected_px := [70.0, 100.0, 140.0, 256.0, 140.0, 96.0]
	for i in scenes.size():
		Play.switch_scene(Campaigns.find_scene(str(scenes[i]["id"])))
		await get_tree().process_frame
		var gp := Play.get_view().get_cell_px()
		near(gp, expected_px[i], "scene %d: map px per cell" % i)
		check(str(Play.tv["mode"]) == "physical", "scene %d starts in Physical 1:1" % i)
		var ppi := PlayCalibration.profile_ppi(Play.profile(), Play.physical_px_width()) * Store.f(p["fine"])
		var mm := Play.tv_zoom() * gp / ppi * 25.4
		near(mm, 25.4, "scene %d (%d px cells): 1 cell on the TV" % [i, int(gp)], 0.0001)
		near(Store.f(PlayTvScale.for_map(Play.active_map())["cell_mm"]), 25.4, "scene %d: PlayTvScale agrees" % i, 0.0001)
	# ---- map sounds: start with the map, crossfade on switch, live state persisted per scene
	var a: PlayAudio = Play.audio
	Play.switch_scene(Campaigns.find_scene(str(scenes[0]["id"])))
	await get_tree().process_frame
	check(a.map_sound_count() == 2, "map sounds of the 70 px map loaded")
	var fire := a.map_sound(0)
	check(fire.is_active() and a.map_sound(1).is_active() and a.map_sound(1).is_random(), "map sounds started (loop + random)")
	check(fire._player.bus == AudioBuses.map_bus(), "map sounds play on the Map bus")
	a.set_map_sound_volume(0, 0.3)
	a.set_map_sound_muted(1, true)
	near(fire.volume(), 0.3, "live volume")
	check(a.map_sound(1).volume() == 0.0, "muted = silent")
	var st := Play.export_state()
	check((st["audio"]["map_sounds"] as Dictionary).size() == 2, "live map sound state exported")
	Play.switch_scene(Campaigns.find_scene(str(scenes[1]["id"])))
	await get_tree().process_frame
	check(a.map_sound_count() == 1 and is_same(a.map_sound(0), fire), "same sound on the next map keeps playing (crossfade)")
	near(fire.volume(), 0.8, "next map: its own volume")
	Play.switch_scene(Campaigns.find_scene(str(scenes[2]["id"])))
	await get_tree().process_frame
	check(a.map_sound_count() == 0, "map without sounds: map sounds fade out")
	Play.switch_scene(Campaigns.find_scene(str(scenes[0]["id"])))
	await get_tree().process_frame
	check(a.map_sound_count() == 2, "back on the first map")
	near(a.map_sound(0).volume(), 0.3, "live volume restored from the scene state")
	check(a.map_sound(1).is_muted(), "mute restored from the scene state")
	a.set_map_sound_on(0, false)
	check(not a.map_sound(0).is_active(), "map sound switched off")
	var kept := a.map_sound(1)
	a.reload_map_sounds()
	check(a.map_sound_count() == 2 and is_same(a.map_sound(1), kept) and a.map_sound(1).is_muted() and not a.map_sound(0).is_active(), "reload keeps nodes + live state")
	# mixer rows
	var panel := PlaySoundPanel.new()
	panel.size = Vector2(400, 900)
	add_child(panel)
	panel.rebuild()
	check(panel._map_list.get_child_count() == 2, "mixer shows one row per map sound")
	panel.queue_free()
	Play.stop()
	await get_tree().process_frame
	check(a.map_sound_count() == 0, "stop unloads the map sounds")

# ================================================================ i18n

func _test_i18n() -> void:
	var prev := I18n.language
	I18n.setup("de")
	check(I18n.t("Map sounds") != "Map sounds", "German: Map sounds")
	check(I18n.t("Grid & calibration") != "Grid & calibration", "German: Grid & calibration")
	check(I18n.t("Grid follows image") != "Grid follows image", "German: fit label")
	I18n.setup(prev)
