extends Node
## Wave 10 interact tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/interact_test.gd
## (1) MapGeo.step_cell: exactly one cell, hex neighbours (D17)
## (2) MapAlign: two crossings of the picture's grid -> instance pos / scale / rotation (square grid; hex / none refused)
## (3) removed: the wave-10 MapAlignGesture was deleted after wave 11 (the "Align map …" session's Two crossings quick
##     fit replaced it, tests/fitsession_test.gd D)
## (4) mirror maths: EdOps.mirror_item, PlayItemTools.pose_after_scale (D4)
## (5) LibReplace size maths (D16): footprint vs scale factor for objects, tokens, map images
## (6) D12 rendering: hidden items semi-transparent for the GM (GM-only node), Play dims hidden layers / GM-only sub-layers
## (7) Play D2: per-scene overrides of map objects / images (layer, lock, visibility, replace, align — wave 11 fitplay:
##     the "Align map …" result, PlayItems.apply_fit) — map file hash unchanged, undo / redo, saved + loaded, live reload
##     keeps them, old state.json (object_gm) migrates
## (8) Play handles: 4 corners, multi-selection, flip past the centre, token resize, one undo step per gesture
## (9) Play arrows (exactly one cell, locks, hex), D10 double-click / ⌘click select locked items, replace + align (wave 11
##     fitplay, M3: the "Align map …" session — its Two crossings quick fit ×4, one undo step, Esc cancels)
## (10) editor: D10 clicks, flip by handle (single + multi mirror), align (wave 11: the "Align map …" session with its
##      Two crossings quick fit), replace — each one undo step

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


func near(a: Vector2, b: Vector2, tol: float = 0.6) -> bool:
	return a.distance_to(b) <= tol


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("interact_test")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	_test_step_cell()
	_test_align_math()
	_test_mirror()
	_test_replace_math()
	await _test_render()
	await _test_play_overrides()
	await _test_play_handles()
	await _test_play_arrows_locked()
	await _test_editor()
	Play.stop()
	print("interact_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _png(name: String, w: int, h: int, col: Color) -> String:
	var p := _dir.path_join(name + ".png")
	var img := Image.create(maxi(1, w / 8), maxi(1, h / 8), false, Image.FORMAT_RGBA8)
	img.fill(col)
	img.resize(w, h)
	img.save_png(p)
	return p


func _import(name: String, w: int, h: int, col: Color, opts: Dictionary = {}) -> Dictionary:
	_n += 1
	return Library.import_file(_png(name, w, h, Color(col, 1.0 - _n * 0.001)), opts)


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("IA %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _map_hash(map_id: String) -> String:
	var p := Library.doc_path(map_id)
	return FileAccess.get_sha256(p) if FileAccess.file_exists(p) else "missing"

# ================================================================ (1) step_cell

func _test_step_cell() -> void:
	var sq := {"type": "square", "px": 100.0, "offset": [0, 0]}
	check(MapGeo.step_cell(Vector2(150, 150), Vector2i(1, 0), sq) == Vector2(250, 150), "(1) square: one cell right")
	check(MapGeo.step_cell(Vector2(130, 170), Vector2i(0, -1), sq) == Vector2(130, 70), "(1) square: an off-centre item keeps its offset")
	for type: String in ["hex_h", "hex_v"]:
		var hx := {"type": type, "px": 100.0, "offset": [0, 0]}
		var c := MapGeo.cell_center(Vector2i(4, 4), hx)
		for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := MapGeo.step_cell(c, dir, hx)
			check(absf(n.distance_to(c) - 100.0) < 1.0, "(1) %s %s: the neighbouring hex is one cell away (%s)" % [type, dir, n.distance_to(c)])
			check(n == MapGeo.cell_center(MapGeo.cell_of(n, hx), hx), "(1) %s %s: lands on a hex centre" % [type, dir])
		# repeated presses run straight (zig-zag around the line)
		var p := c
		var axis := 1 if type == "hex_h" else 0
		var d := Vector2i(0, -1) if type == "hex_h" else Vector2i(-1, 0)
		for i in 4:
			p = MapGeo.step_cell(p, d, hx)
		var drift := absf(p.x - c.x) if axis == 1 else absf(p.y - c.y)
		check(drift <= 50.5, "(1) %s: four steps stay on a straight line (drift %s)" % [type, drift])

# ================================================================ (2) align maths

func _world(c: Vector2, rot_deg: float, s: float, local: Vector2) -> Vector2:
	return c + (local * s).rotated(deg_to_rad(rot_deg))


func _test_align_math() -> void:
	var grid := {"type": "square", "px": 100.0, "offset": [0, 0]}
	# a picture whose own grid is 70 natural px per cell, placed askew (3°), scaled 1.3, somewhere off the grid
	var c := Vector2(512, 498)
	var a := _world(c, 3.0, 1.3, Vector2(-280, -280))
	var b := _world(c, 3.0, 1.3, Vector2(-210, -210))
	var r := MapAlign.solve(c, 3.0, 1.3, a, b, 1, 1, grid)
	check(not r.is_empty(), "(2) solve gives a transform")
	var nc: Vector2 = r["center"]
	var ns := float(r["scale"])
	var nr := float(r["rotation"])
	check(absf(ns - 100.0 / 70.0) < 0.0005, "(2) scale: 70 px cells -> 100 px map cells (%s)" % ns)
	check(is_zero_approx(nr), "(2) rotation squared to the grid (%s)" % nr)
	var wa := _world(nc, nr, ns, Vector2(-280, -280))
	var wb := _world(nc, nr, ns, Vector2(-210, -210))
	check(near(wa, MapAlign.crossing(wa, grid), 0.01), "(2) the picture's crossing A lies on a map crossing (%s)" % wa)
	check(near(wb - wa, Vector2(100, 100), 0.01), "(2) A -> B is one map cell (%s)" % (wb - wa))
	# 3 × 2 cells, dragged leftwards, free rotation keeps the exact angle
	var a2 := _world(c, 3.0, 1.3, Vector2(0, 0))
	var b2 := _world(c, 3.0, 1.3, Vector2(-210, 140))
	var r2 := MapAlign.solve(c, 3.0, 1.3, a2, b2, 3, 2, grid, true)
	var wb2 := _world(r2["center"], float(r2["rotation"]), float(r2["scale"]), Vector2(-210, 140))
	var wa2 := _world(r2["center"], float(r2["rotation"]), float(r2["scale"]), Vector2(0, 0))
	check(near(wb2 - wa2, Vector2(-300, 200), 0.05), "(2) 3 × 2 cells to the lower left (%s)" % (wb2 - wa2))
	check(absf(float(r2["rotation"])) < 0.01, "(2) free rotation: the exact angle (picture now square to the map)")
	# refused
	check(MapAlign.solve(c, 0, 1, a, b, 1, 1, {"type": "hex_h", "px": 100.0}).is_empty() and not MapAlign.why_not({"type": "hex_h"}).is_empty(), "(2) hex grid refused with a reason")
	check(MapAlign.solve(c, 0, 1, a, b, 1, 1, {"type": "none", "px": 100.0}).is_empty() and not MapAlign.why_not({"type": "none"}).is_empty(), "(2) no grid refused")
	check(MapAlign.solve(c, 0, 1, a, a, 1, 1, grid).is_empty(), "(2) the same point twice refused")
	# a map image (pos = top-left, 700 × 700 px, own grid every 70 px, origin at its corner)
	var img := Model.map_image("x")
	img["pos"] = [37.0, 21.0]
	img["scale"] = 1.1
	img["fit"] = "grid"
	var size := Vector2(700, 700)
	var tl := Vector2(37, 21)
	var ia := tl + Vector2(140, 140) * 1.1
	var ib := tl + Vector2(210, 210) * 1.1
	check(MapAlign.apply_image(img, size, ia, ib, 1, 1, grid), "(2) apply_image")
	var npos := Store.v2(img["pos"])
	var sc := Store.f(img["scale"])
	check(absf(sc - 100.0 / 70.0) < 0.0005 and str(img["fit"]) == "free", "(2) image scale + fit free (%s %s)" % [sc, img["fit"]])
	var cross := npos + Vector2(140, 140) * sc
	check(near(cross, MapAlign.crossing(cross, grid), 0.01), "(2) the image's grid crossing lies on the map grid (%s)" % cross)
	var obj := Model.map_object("x")
	obj["pos"] = [Store.arr(c)[0], Store.arr(c)[1]]
	obj["rotation"] = 3.0
	obj["scale"] = 1.3
	obj["flip_h"] = true
	check(MapAlign.apply_object(obj, a, b, 1, 1, grid) and absf(Store.f(obj["scale"]) - 100.0 / 70.0) < 0.0005 and bool(obj["flip_h"]), "(2) apply_object writes pos / rotation / scale only (flip kept)")

# ================================================================ (4) mirror maths

func _test_mirror() -> void:
	var o := Model.map_object("x")
	o["pos"] = [100.0, 40.0]
	o["rotation"] = 30.0
	EdOps.mirror_item("object", o, Vector2.ZERO, Vector2i(-1, 1))
	check(Store.v2(o["pos"]) == Vector2(-100, 40) and is_equal_approx(Store.f(o["rotation"]), -30.0) and bool(o["flip_h"]), "(4) mirror x: pos, −rotation, flip_h (%s)" % str(o))
	EdOps.mirror_item("object", o, Vector2.ZERO, Vector2i(-1, -1))
	check(Store.v2(o["pos"]) == Vector2(100, -40) and is_equal_approx(Store.f(o["rotation"]), 150.0) and bool(o["flip_h"]) and not bool(o["flip_v"]), "(4) mirror both = a half turn, no flip (%s)" % str(o))
	var w := Model.wall("solid")
	EdOps.set_pts(w, PackedVector2Array([Vector2(10, 0), Vector2(50, 20)]))
	EdOps.mirror_item("wall", w, Vector2(0, 0), Vector2i(1, -1))
	check(EdOps.pts(w)[1] == Vector2(50, -20), "(4) wall points mirrored")
	var img := Model.map_image("x")
	img["pos"] = [100.0, 0.0]
	EdOps.mirror_item("image", img, Vector2(0, 0), Vector2i(-1, 1), Vector2(200, 100))
	check(near(EdOps.image_center(img, Vector2(200, 100)), Vector2(-200, 50)) and bool(img["flip_h"]), "(4) map image: centre mirrored + flip_h")
	var st := {"pos": Vector2(600, 600), "rot": 20.0, "scale": 1.0, "flip_h": false, "flip_v": false}
	var p1 := PlayItemTools.pose_after_scale(st, Vector2(600, 600), 1.5, Vector2i(-1, 1), true)
	check(near(p1["pos"], Vector2(600, 600)) and bool(p1["flip_h"]) and is_equal_approx(float(p1["rotation"]), 20.0), "(4) single item: flips in place, rotation kept")
	var p2 := PlayItemTools.pose_after_scale(st, Vector2(700, 600), 1.0, Vector2i(-1, 1), false)
	check(near(p2["pos"], Vector2(800, 600)) and bool(p2["flip_h"]) and is_equal_approx(float(p2["rotation"]), 340.0), "(4) multi: mirrored around the pivot, −rotation (%s)" % str(p2))

# ================================================================ (5) replace maths

func _test_replace_math() -> void:
	check(is_equal_approx(LibReplace.object_scale(1.0, Vector2(200, 200), Vector2(400, 200), LibReplace.FOOTPRINT), 0.5), "(5) footprint: the longer side stays")
	check(is_equal_approx(LibReplace.object_scale(1.5, Vector2(200, 200), Vector2(400, 200), LibReplace.KEEP_SCALE), 1.5), "(5) scale factor kept")
	check(is_equal_approx(LibReplace.token_size(2.0, Vector2(100, 100), Vector2(200, 200), LibReplace.FOOTPRINT), 2.0), "(5) token footprint: same cells")
	check(is_equal_approx(LibReplace.token_size(1.0, Vector2(100, 100), Vector2(200, 200), LibReplace.KEEP_SCALE), 2.0), "(5) token scale factor: follows the natural size")
	var img := Model.map_image("old")
	img["pos"] = [0.0, 0.0]
	img["scale"] = 1.0
	img["ppc"] = 70.0
	LibReplace.apply_image(img, "new", LibReplace.FOOTPRINT, 100.0, Vector2(1000, 500), Vector2(500, 500))
	check(is_equal_approx(Store.f(img["scale"]), 2.0) and str(img["asset_id"]) == "new" and is_zero_approx(Store.f(img["ppc"])), "(5) map image footprint: 1000 px -> 500 px picture doubles (%s)" % str(img["scale"]))
	check(near(MapAlign.image_center(img, Vector2(500, 500)), Vector2(500, 250)), "(5) map image keeps its centre (%s)" % MapAlign.image_center(img, Vector2(500, 500)))

# ================================================================ (6) rendering D12

func _test_render() -> void:
	var a := _import("Dim crate", 256, 256, Color.SADDLE_BROWN)
	var doc := Model.map("Dim", 1000, 800)
	var o := Model.map_object(str(a["id"]))
	o["id"] = "o1"
	o["pos"] = [200, 200]
	o["gm_only"] = true
	doc["objects"].append(o)
	var im := Model.map_image(str(a["id"]))
	im["id"] = "i1"
	im["gm_only"] = true
	im["opacity"] = 0.8
	doc["images"].append(im)
	var dr := Model.drawing("rect")
	dr["id"] = "d1"
	dr["points"] = [[10, 10], [60, 60]]
	dr["gm_only"] = true
	doc["drawings"].append(dr)
	var tk := Model.token("Ghost")
	tk["id"] = "t1"
	tk["hidden"] = true
	tk["pos"] = [500, 500]
	doc["tokens"].append(tk)
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	await frames(2)
	var on := v.get_item_node("object", "o1") as MapObject
	check(on != null and is_equal_approx(on.modulate.a, MapView.GM_HIDDEN_ALPHA) and on.visibility_layer == 2, "(6) hidden object: GM-only node, semi-transparent (%s)" % (on.modulate.a if on != null else -1.0))
	var inode := v.get_item_node("image", "i1")
	check(inode != null and absf(inode.modulate.a - 0.8 * MapView.GM_HIDDEN_ALPHA) < 0.001 and inode.visibility_layer == 2, "(6) hidden map image: opacity × 0.5, GM only")
	var dn := v.get_item_node("drawing", "d1")
	check(dn != null and is_equal_approx(dn.modulate.a, MapView.GM_HIDDEN_ALPHA), "(6) hidden drawing dimmed")
	var tn := v.get_token_node("t1")
	check(tn != null and is_equal_approx(tn.modulate.a, MapView.GM_HIDDEN_ALPHA) and tn.visibility_layer == 2, "(6) hidden token dimmed (as before)")
	o["gm_only"] = false
	v.update_item("object", "o1")
	check(is_equal_approx(on.modulate.a, 1.0) and on.visibility_layer == 1, "(6) shown again: opaque, for everyone")
	# layers: the editor does not dim whole layers, Play does (dim_gm_layers)
	v.set_frames_gm({"prop": true})
	check(is_equal_approx(v.band_node("prop").modulate.a, 1.0), "(6) without dim_gm_layers a hidden band stays opaque")
	v.dim_gm_layers = true
	check(is_equal_approx(v.band_node("prop").modulate.a, MapView.GM_HIDDEN_ALPHA) and v.band_node("prop").visibility_layer == 2, "(6) Play: hidden Props band semi-transparent + GM only")
	check(is_equal_approx(v.band_node("overhead").modulate.a, MapView.GM_HIDDEN_ALPHA), "(6) the overhead band follows Props")
	v.set_frames_gm({"character": true})
	check(is_equal_approx(v.band_node("prop").modulate.a, 1.0), "(6) shown again: opaque")
	var tk2 := Model.token("Bandit")
	tk2["id"] = "t2"
	tk2["kind"] = "monster"
	tk2["pos"] = [300, 300]
	v.add_token(tk2)
	v.set_frames_gm({"character": true})
	v.flush_updates()
	var tn2 := v.get_token_node("t2")
	check(tn2 != null and tn2.layer_dim and is_equal_approx(tn2.modulate.a, MapView.GM_HIDDEN_ALPHA), "(6) a token on a hidden Characters layer is dimmed for the GM")
	var layers: Array = doc["layers"]
	var gm_layer := MapLayers.find_layer(layers, "objects")
	gm_layer["gm_only"] = true
	v.update_layers()
	check(is_equal_approx(v.get_layer_node("objects").modulate.a, MapView.GM_HIDDEN_ALPHA), "(6) GM-only sub-layer semi-transparent in Play")
	v.dim_gm_layers = false
	check(is_equal_approx(v.get_layer_node("objects").modulate.a, 1.0) and not v.get_token_node("t2").layer_dim, "(6) dimming off again (editor look)")
	v.queue_free()
	await frames(1)

# ================================================================ (7) Play: map overrides (D2)

func _play_doc(asset: String, pic: String) -> Dictionary:
	var doc := Model.map("Overrides", 2000, 1200)
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = [250, 250]
	doc["tokens"].append(tk)
	var o := Model.map_object(asset)
	o["id"] = "mo1"
	o["pos"] = [650, 650]
	doc["objects"].append(o)
	var im := Model.map_image(pic)
	im["id"] = "mi1"
	im["pos"] = [0, 0]
	doc["images"].append(im)
	return doc


func _test_play_overrides() -> void:
	var crate := _import("Map crate", 256, 256, Color.PERU)
	var pic := _import("Map floor", 700, 500, Color.DIM_GRAY, {"category": "map_image"})
	var ogre := _import("Ogre_2x2", 400, 400, Color.OLIVE)
	var sc := _scene("Overrides", _play_doc(str(crate["id"]), str(pic["id"])))
	var map_id := str(sc["map_id"])
	var h0 := _map_hash(map_id)
	Play.start_scene(sc)
	await frames(3)
	var v := Play.get_view()
	check(v.dim_gm_layers, "(7) Play's GM view dims hidden layers")
	# visibility through the old API = an override (undoable now)
	Play.set_object_hidden("mo1", true)
	check(bool(v.find_item("object", "mo1").get("gm_only")) and bool(Play.items.map_override("mo1").get("gm_only")), "(7) hide map object -> override")
	check(Play.items.set_map_override("object", "mo1", {"locked": true}) and bool(v.find_item("object", "mo1").get("locked")), "(7) lock override")
	check(Play.items.map_to_layer("object", "mo1", "mount") and str(v.find_item("object", "mo1").get("frame")) == "mount", "(7) layer override -> Mounts")
	var node := v.get_item_node("object", "mo1")
	check(node != null and node.get_parent() == v.frame_node("mount"), "(7) the node moved to the Mounts band")
	check(Play.items.set_map_override("image", "mi1", {"gm_only": true}) and v.get_item_node("image", "mi1").visibility_layer == 2, "(7) map image hidden for this scene")
	Play.items.set_map_override("object", "mo1", {"locked": false})
	check(Play.items.replace_asset("object", "mo1", str(ogre["id"]), LibReplace.FOOTPRINT), "(7) replace the map object's picture")
	var mo := v.find_item("object", "mo1")
	check(str(mo.get("asset_id")) == str(ogre["id"]) and absf(Store.f(mo.get("scale")) - 0.5) < 0.01, "(7) footprint kept: 2-cell picture at ×0.5 (%s)" % str(mo.get("scale")))
	# wave 11 (fitplay): "Align map …" ends in PlayItems.apply_fit — here a result twice as large (this scene only)
	var fsz := Play.items.fit_sizes("object", "mo1")
	var fpose := MapFitSession.object_pose(v.find_item("object", "mo1"), fsz["local_size"], fsz["natural"])
	MapFit.set_factor(fpose, MapProps.factor(fpose) * 2.0)
	check(Play.items.apply_fit("object", "mo1", fpose, {}, fsz) and absf(Store.f(v.find_item("object", "mo1").get("scale")) - 1.0) < 0.01, "(7) align the map object (Align map … result: ×2 → %s)" % str(v.find_item("object", "mo1").get("scale")))
	check(_map_hash(map_id) == h0, "(7) the map file was never written")
	var ov: Dictionary = Play.items.export_state().get("map_over", {})
	check(ov.has("mo1") and ov.has("mi1") and str((ov["mo1"] as Dictionary).get("kind")) == "object", "(7) overrides in state.json items.map_over (%s)" % str(ov.keys()))
	# undo / redo
	Play.items.undo()
	check(str(v.find_item("object", "mo1").get("asset_id")) == str(ogre["id"]) and absf(Store.f(v.find_item("object", "mo1").get("scale")) - 0.5) < 0.01, "(7) undo of align")
	Play.items.undo()
	check(str(v.find_item("object", "mo1").get("asset_id")) == str(crate["id"]), "(7) undo of replace: the old picture again (%s / %s)" % [str(v.find_item("object", "mo1").get("asset_id")), str(Play.items.map_override("mo1"))])
	Play.items.redo()
	check(str(v.find_item("object", "mo1").get("asset_id")) == str(ogre["id"]), "(7) redo")
	# saved + loaded
	Play.save_now()
	Play.stop()
	await frames(2)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	v = Play.get_view()
	var mo2 := v.find_item("object", "mo1")
	check(str(mo2.get("asset_id")) == str(ogre["id"]) and str(mo2.get("frame")) == "mount" and bool(mo2.get("gm_only")), "(7) overrides back after a restart (%s)" % str(mo2))
	check(bool(v.find_item("image", "mi1").get("gm_only")), "(7) image override back")
	# live reload (editor save) keeps them, the map file stays the editor's
	check(Play.reload_map_live(true), "(7) live reload")
	check(str(v.find_item("object", "mo1").get("frame")) == "mount" and bool(v.find_item("image", "mi1").get("gm_only")), "(7) live reload keeps the overrides")
	# back to the map's version
	check(Play.items.reset_map_override("object", "mo1") and str(v.find_item("object", "mo1").get("asset_id")) == str(crate["id"]) and str(v.find_item("object", "mo1").get("frame")) == "" and not bool(v.find_item("object", "mo1").get("gm_only")), "(7) back to the map's version")
	check(Play.items.map_override("mo1").is_empty(), "(7) no override left")
	check(_map_hash(map_id) == h0, "(7) the map file is still unchanged")
	# old state: object_gm of earlier builds becomes an override; a state without items.map_over loads unchanged
	Play.stop()
	var st := _state(sc)
	st.erase("items")
	st["object_gm"] = {"mo1": true}
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	check(bool(Play.get_view().find_item("object", "mo1").get("gm_only")) and bool(Play.items.map_override("mo1").get("gm_only")), "(7) old object_gm migrates into the overrides")
	check(Play.items.list.is_empty(), "(7) old state without items loads unchanged")
	Play.stop()

# ================================================================ (8) Play handles

func _test_play_handles() -> void:
	var crate := _import("Handle crate", 256, 256, Color.SANDY_BROWN)
	var cid := str(crate["id"])
	var sc := _scene("Handles", _play_doc(cid, cid))
	Play.start_scene(sc)
	await frames(3)
	var v := Play.get_view()
	var e1 := Play.items.place(cid, Vector2(650, 650), "prop")
	var e2 := Play.items.place(cid, Vector2(850, 650), "prop")
	var id1 := str(e1["id"])
	var id2 := str(e2["id"])
	await frames(1)
	var tools := PlayItemTools.new(v)
	# single item: 4 corners + rotate, scale past the centre flips
	Play.items.select([id1])
	var h := tools.handles()
	check((h.get("corners", []) as PackedVector2Array).size() == 4 and h.has("rotate"), "(8) single: four corner handles + rotate handle")
	var corner: Vector2 = (h["corners"] as PackedVector2Array)[2]
	check(tools.press_handle(corner) and tools.mode == "scale", "(8) press a corner handle")
	var mirror := Vector2(2.0 * 650.0 - corner.x, corner.y)
	tools.motion(mirror, false, true)
	check(tools.drag_label().contains("⇄"), "(8) the drag label shows the flip")
	tools.release(mirror)
	var d1 := Play.items.find(id1)
	check(bool(d1.get("flip_h")) and not bool(d1.get("flip_v")) and absf(Store.f(d1.get("scale")) - 1.0) < 0.02, "(8) past the middle -> flip_h, size kept (%s)" % str(d1))
	check(Play.items.undo() and not bool(Play.items.find(id1).get("flip_h")), "(8) one undo step")
	# grow 2x (snapped to half cells)
	tools.press_handle(corner)
	tools.motion(Vector2(650, 650) + (corner - Vector2(650, 650)) * 2.0, false, false)
	tools.release(Vector2.ZERO)
	check(absf(Store.f(Play.items.find(id1).get("scale")) - 2.0) < 0.01, "(8) corner drag scales proportionally (%s)" % Store.f(Play.items.find(id1).get("scale")))
	Play.items.undo()
	# multi-selection: one frame, mirrored around its centre
	Play.items.select([id1, id2])
	var hm := tools.handles()
	check((hm.get("ids", []) as Array).size() == 2, "(8) multi-selection handles")
	var piv: Vector2 = hm["center"]
	var c2: Vector2 = (hm["corners"] as PackedVector2Array)[2]
	tools.press_handle(c2)
	var mc := Vector2(2.0 * piv.x - c2.x, c2.y)
	tools.motion(mc, false, true)
	tools.release(mc)
	check(near(Store.v2(Play.items.find(id1).get("pos")), Vector2(850, 650), 1.0) and near(Store.v2(Play.items.find(id2).get("pos")), Vector2(650, 650), 1.0), "(8) multi: positions mirrored (%s / %s)" % [Play.items.find(id1).get("pos"), Play.items.find(id2).get("pos")])
	check(bool(Play.items.find(id1).get("flip_h")) and bool(Play.items.find(id2).get("flip_h")), "(8) multi: every item flipped")
	check(Play.items.undo() and near(Store.v2(Play.items.find(id1).get("pos")), Vector2(650, 650), 1.0) and not bool(Play.items.find(id2).get("flip_h")), "(8) multi: one undo step")
	# multi rotate
	Play.items.select([id1, id2])
	hm = tools.handles()
	tools.press_handle(hm["rotate"])
	var pv: Vector2 = hm["center"]
	var r0: Vector2 = hm["rotate"]
	tools.motion(pv + (r0 - pv).rotated(PI * 0.5), false, false)
	tools.release(Vector2.ZERO)
	check(near(Store.v2(Play.items.find(id1).get("pos")), Vector2(750, 550), 1.5) and is_equal_approx(Store.f(Play.items.find(id1).get("rotation")), 90.0), "(8) multi rotate around the frame centre (%s)" % str(Play.items.find(id1).get("pos")))
	Play.items.undo()
	# multi move: pressing a selected item keeps the selection, both move
	Play.items.select([id1, id2])
	tools.press_item(id1, Vector2(650, 650))
	tools.motion(Vector2(750, 750), false, false)
	tools.release(Vector2(750, 750))
	check(near(Store.v2(Play.items.find(id2).get("pos")), Vector2(950, 750), 1.0), "(8) both selected items move together (%s)" % str(Play.items.find(id2).get("pos")))
	check(Play.items.undo() and near(Store.v2(Play.items.find(id2).get("pos")), Vector2(850, 650), 1.0), "(8) one undo step for the multi move")
	# locked: no handles, no move
	Play.items.set_locked(id1, true)
	Play.items.select([id1])
	check(tools.handles().is_empty(), "(8) a locked item gets no handles")
	tools.press_item(id1, Vector2(650, 650))
	tools.motion(Vector2(950, 950), false, false)
	tools.release(Vector2(950, 950))
	check(near(Store.v2(Play.items.find(id1).get("pos")), Vector2(650, 650)), "(8) D9: a locked item does not move")
	Play.items.set_locked(id1, false)
	# token resize (character tokens resizable) + flip, undo covers the token
	Play.items.clear_selection()
	Play.set_selected("pc1")
	var th := tools.token_handles()
	check((th.get("corners", []) as PackedVector2Array).size() == 4, "(8) the selected token has corner handles")
	var tc: Vector2 = (th["corners"] as PackedVector2Array)[2]
	tools.press_handle(tc)
	check(tools.mode == "token_scale", "(8) token corner pressed")
	tools.motion(Vector2(250, 250) + (tc - Vector2(250, 250)) * 2.0, false, false)
	tools.release(Vector2.ZERO)
	check(is_equal_approx(Store.f(Play.find_token("pc1").get("size")), 2.0), "(8) token size 2 cells (%s)" % Play.find_token("pc1").get("size"))
	check(Play.items.undo() and is_equal_approx(Store.f(Play.find_token("pc1").get("size")), 1.0), "(8) undo of the token resize")
	Play.stop()

# ================================================================ (9) Play arrows, locked selection, replace, align

func _test_play_arrows_locked() -> void:
	var crate := _import("Arrow crate", 256, 256, Color.TAN)
	var ogre := _import("Big_2x2", 400, 400, Color.DARK_OLIVE_GREEN)
	var cid := str(crate["id"])
	var sc := _scene("Arrows", _play_doc(cid, cid))
	Play.start_scene(sc)
	await frames(3)
	var v := Play.get_view()
	var e := Play.items.place(cid, Vector2(650, 650), "prop")
	var id := str(e["id"])
	var p0 := Store.v2(Play.items.find(id).get("pos"))
	Play.items.select([id])
	check(Play.items.nudge(Vector2i(1, 0)) == 1 and Store.v2(Play.items.find(id).get("pos")) == p0 + Vector2(100, 0), "(9) arrow: exactly one cell")
	Play.items.set_locked(id, true)
	check(Play.items.nudge(Vector2i(1, 0)) == 0 and Store.v2(Play.items.find(id).get("pos")) == p0 + Vector2(100, 0), "(9) a locked item stays")
	Play.items.set_locked(id, false)
	Play.items.set_frame_locked("prop", true)
	check(Play.items.nudge(Vector2i(1, 0)) == 0, "(9) an item on a locked layer stays (gap fix)")
	Play.items.set_frame_locked("prop", false)
	Play.items.clear_selection()
	Play.set_selected("pc1")
	var tp := Store.v2(Play.find_token("pc1").get("pos"))
	check(Play.items.nudge(Vector2i(0, 1)) == 1 and Store.v2(Play.find_token("pc1").get("pos")) == tp + Vector2(0, 100), "(9) token: one cell down")
	Play.items.set_token_locked("pc1", true)
	check(Play.items.nudge(Vector2i(0, 1)) == 0, "(9) a locked token stays (no 'wall' toast)")
	Play.items.set_token_locked("pc1", false)
	# hex grid: the neighbouring hex
	var g: Dictionary = Play.active_map()["grid"]
	g["type"] = "hex_h"
	v.update_grid()
	var hp := MapGeo.cell_center(MapGeo.cell_of(Store.v2(Play.find_token("pc1").get("pos")), g), g)
	v.move_token("pc1", hp)
	Play.items.nudge(Vector2i(0, -1))
	var np := Store.v2(Play.find_token("pc1").get("pos"))
	check(absf(np.distance_to(hp) - 100.0) < 1.0 and near(np, MapGeo.cell_center(MapGeo.cell_of(np, g), g), 0.05), "(9) hex: the neighbouring hex (%s)" % np.distance_to(hp))
	check(MapFitSession.why_not(v.get_grid()) == "", "(9) wave 11: \"Align map …\" works on hex grids too (no refusal)")
	g["type"] = "square"
	v.update_grid()
	# D10: double-click / ⌘click select a locked item
	Play.set_selected("")
	Play.items.set_locked(id, true)
	var at := Store.v2(Play.items.find(id).get("pos"))
	check(Play.items.pick(at).is_empty(), "(9) a normal click does not reach the locked item")
	var lk := Play.items.pick_locked(at)
	check(str(lk.get("id", "")) == id, "(9) pick_locked finds it")
	var host := Control.new()
	add_child(host)
	var pt := PlayTools.new()
	add_child(pt)
	pt.setup(v, host)
	var got := {"kind": ""}
	pt.item_menu_requested.connect(func(k: String, i: String, _p: Vector2, _s: Vector2) -> void:
		got["kind"] = k
		got["id"] = i)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.double_click = true
	pt._on_map_input(mb, at)
	check(Play.items.is_selected(id) and str(got["kind"]) == "runtime", "(9) D10 double-click selects the locked picture and opens its menu")
	Play.items.clear_selection()
	got["kind"] = ""
	var mb2 := InputEventMouseButton.new()
	mb2.button_index = MOUSE_BUTTON_LEFT
	mb2.pressed = true
	mb2.meta_pressed = true
	pt._on_map_input(mb2, at)
	check(Play.items.is_selected(id) and str(got["kind"]) == "runtime", "(9) D10 ⌘click selects the locked picture")
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	pt._on_map_input(up, at)
	# locked map object (map file) via double-click -> its menu
	Play.items.set_map_override("object", "mo1", {"locked": true})
	got["kind"] = ""
	pt._on_map_input(mb, Vector2(650, 650) + Vector2(0, 0))
	check(str(got["kind"]) in ["object", "runtime"], "(9) double-click on a locked map object opens a menu (%s)" % got["kind"])
	pt._on_map_input(up, Vector2(650, 650))
	# align via the tools — wave 11 (fitplay, M3): "Align map …" (the 3-step session, PlayFit) replaced the two-crossings
	# gesture; "Two crossings" lives on as the quick fit of its SIZE step (two crossings 1 × 1 cell apart, 25 map px → ×4)
	Play.items.set_locked(id, false)
	check(pt.begin_align("runtime", id) and pt.fit_running(), "(9) align session starts")
	var fs := pt.fit.session
	check(fs.uniform_only and not fs.refine_ok(), "(9) scene items: uniform only (Refine disabled)")
	check(fs.next() and fs.step == MapFitSession.SIZE, "(9) SIZE step")
	var c0 := Store.v2(Play.items.find(id).get("pos"))
	fs.set_two_mode(true)
	fs.press(c0 + Vector2(-50, -50))
	fs.release(c0 + Vector2(-50, -50))
	fs.press(c0 + Vector2(-25, -25))
	check(not fs.two_mode, "(9) the second click marks the second crossing")
	pt.fit.done()
	check(not pt.fit_running(), "(9) Done ends the session")
	var d := Play.items.find(id)
	check(absf(Store.f(d.get("scale")) - 4.0) < 0.01, "(9) a quarter-cell own grid -> scaled ×4 (%s)" % Store.f(d.get("scale")))
	var corner := Store.v2(d.get("pos")) + Vector2(-50, -50) * 4.0
	check(near(corner, MapGeo.lattice_node(corner, Play.get_view().get_grid()), 0.05), "(9) the marked crossing lies on the grid")
	check(Play.items.undo() and absf(Store.f(Play.items.find(id).get("scale")) - 1.0) < 0.01, "(9) undo of align (one step)")
	check(pt.begin_align("runtime", id) and pt.cancel() and not pt.fit_running(), "(9) Esc cancels the session")
	pt.queue_free()
	host.queue_free()
	# replace a scene item: footprint vs scale factor
	check(Play.items.replace_asset("runtime", id, str(ogre["id"]), LibReplace.FOOTPRINT) and absf(Store.f(Play.items.find(id).get("scale")) - 0.5) < 0.01, "(9) replace with footprint: ×0.5 (%s)" % Store.f(Play.items.find(id).get("scale")))
	Play.items.undo()
	check(Play.items.replace_asset("runtime", id, str(ogre["id"]), LibReplace.KEEP_SCALE) and absf(Store.f(Play.items.find(id).get("scale")) - 1.0) < 0.01, "(9) replace keeping the scale factor")
	check(str(Play.items.find(id).get("frame")) == "prop", "(9) the layer stays")
	Play.items.undo()
	check(str(Play.items.find(id).get("asset_id")) == cid, "(9) undo of replace")
	# token replace: undo covers the token
	var t0 := str(Play.find_token("pc1").get("asset_id", ""))
	check(Play.items.replace_asset("token", "pc1", str(ogre["id"]), LibReplace.FOOTPRINT) and str(Play.find_token("pc1").get("asset_id")) == str(ogre["id"]), "(9) token picture replaced")
	check(Play.items.undo() and str(Play.find_token("pc1").get("asset_id", "")) == t0, "(9) undo of the token replace")
	Play.stop()
	await frames(1)

# ================================================================ (10) editor

func _test_editor() -> void:
	var crate := _import("Ed crate", 256, 256, Color.BURLYWOOD)
	var ogre := _import("Ed ogre_2x2", 400, 400, Color.OLIVE_DRAB)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("Interact map", 30, 20, 100.0)
	await frames(2)
	var o := Model.map_object(str(crate["id"]))
	o["pos"] = [650.0, 650.0]
	o["locked"] = true
	ed.fix_layer(o, "object")
	ed.add_items("object", [{"kind": "object", "item": o}], false)
	var o2 := Model.map_object(str(crate["id"]))
	o2["pos"] = [850.0, 650.0]
	ed.fix_layer(o2, "object")
	ed.add_items("object", [{"kind": "object", "item": o2}], false)
	ed.view.flush_updates()
	await frames(1)
	ed.set_tool("select")
	var t: EdTool = ed.tool
	ed.clear_selection()
	t.on_press(Vector2(650, 650), {})
	t.on_release(Vector2(650, 650), {})
	check(not ed.is_selected("object", str(o["id"])), "(10) a plain click does not select a locked item")
	t.on_press(Vector2(650, 650), {"double": true})
	t.on_release(Vector2(650, 650), {"double": true})
	check(ed.is_selected("object", str(o["id"])), "(10) D10 double-click selects a locked item")
	ed.clear_selection()
	t.on_press(Vector2(650, 650), {"cmd": true})
	t.on_release(Vector2(650, 650), {"cmd": true})
	check(ed.is_selected("object", str(o["id"])), "(10) D10 ⌘click selects a locked item")
	check(Vector2(650, 650) == Store.v2(ed.find("object", str(o["id"])).get("pos")), "(10) …and it does not move")
	ed.set_locked_selection(false)
	# single flip by handle
	ed.select([{"kind": "object", "id": str(o["id"])}])
	var f: Dictionary = t.call("frame")
	var corner: Vector2 = (f["corners"] as PackedVector2Array)[2]
	check(bool(t.call("begin_transform", "scale", corner)), "(10) scale gesture")
	var mp := Vector2(2.0 * 650.0 - corner.x, corner.y)
	var sf: Dictionary = t.call("scale_of", mp)
	check(sf["flip"] == Vector2i(-1, 1) and absf(float(sf["f"]) - 1.0) < 0.01, "(10) past the middle: flip x (%s)" % str(sf))
	t.call("apply_transform", float(sf["f"]), sf["flip"])
	t.call("end_transform")
	check(bool(ed.find("object", str(o["id"])).get("flip_h")), "(10) the object is flipped")
	ed.undo()
	check(not bool(ed.find("object", str(o["id"])).get("flip_h")), "(10) undo of the flip")
	# multi: mirrored around the frame centre
	ed.select([{"kind": "object", "id": str(o["id"])}, {"kind": "object", "id": str(o2["id"])}])
	f = t.call("frame")
	check(bool(t.call("begin_transform", "scale", (f["corners"] as PackedVector2Array)[2])), "(10) multi scale gesture")
	t.call("apply_transform", 1.0, Vector2i(-1, 1))
	t.call("end_transform")
	check(near(Store.v2(ed.find("object", str(o["id"])).get("pos")), Vector2(850, 650)) and bool(ed.find("object", str(o2["id"])).get("flip_h")), "(10) multi mirrored + flipped")
	ed.undo()
	check(near(Store.v2(ed.find("object", str(o["id"])).get("pos")), Vector2(650, 650)), "(10) one undo step")
	# align — wave 11 (fiteditor, M3): "Align map …" (the 3-step tool) replaced the two-crossings gesture; "Two crossings"
	# lives on as the quick fit of its SIZE step (here: two crossings 1 × 1 cell apart, 25 map px → ×4)
	check(ed.begin_align("object", str(o["id"])) and ed.fit.running(), "(10) align session")
	var fs := ed.fit.session
	check(fs.uniform_only and not fs.refine_ok(), "(10) objects: uniform only (Refine disabled)")
	check(fs.next() and fs.step == MapFitSession.SIZE, "(10) SIZE step")
	fs.set_two_mode(true)
	fs.press(Vector2(600, 600))
	fs.release(Vector2(600, 600))
	fs.press(Vector2(625, 625))
	check(not fs.two_mode, "(10) two crossings applied")
	ed.fit.done()
	var od := ed.find("object", str(o["id"]))
	check(absf(Store.f(od.get("scale")) - 4.0) < 0.01, "(10) aligned: ×4 (%s)" % Store.f(od.get("scale")))
	check(not ed.fit.running(), "(10) the session ended")
	ed.undo()
	check(absf(Store.f(ed.find("object", str(o["id"])).get("scale")) - 1.0) < 0.01, "(10) undo of align (one step)")
	# replace
	check(ed.replace_image_with("object", str(o["id"]), str(ogre["id"]), LibReplace.FOOTPRINT), "(10) replace")
	var rd := ed.find("object", str(o["id"]))
	check(str(rd.get("asset_id")) == str(ogre["id"]) and absf(Store.f(rd.get("scale")) - 0.5) < 0.01 and near(Store.v2(rd.get("pos")), Vector2(650, 650)), "(10) footprint kept, place kept (%s)" % str(rd.get("scale")))
	ed.undo()
	check(str(ed.find("object", str(o["id"])).get("asset_id")) == str(crate["id"]), "(10) undo of replace")
	# group part with ⌥ (was ⌘)
	var e2: Array = ed.context_entries(Vector2(850, 650))
	var texts := e2.map(func(x: Dictionary) -> String: return str(x.get("text", "")))
	check(texts.has(I18n.t("Replace image …")) and texts.has(I18n.t("Align map …")) and not texts.has(I18n.t("Align to grid …")), "(10) context menu: Replace image / ONE Align map … (wave 11)")
	ed.queue_free()
	await frames(1)
