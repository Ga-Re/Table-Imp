extends Node
## Wave 10 assets tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/assets_test.gd
## (1) file names: "WxH" / "<n>dpi" parsing (D6), meta per chosen layer, import guess for pieces vs maps
## (2) LibDefaults: derived + stored defaults, the one size resolver (live, D3), size_known, apply_to / push_to
## (3) import with shared + per-file defaults, path ids, exclude, the chosen layer decides the size meaning (D6)
## (4) old formats: library index, map docs, state.json load unchanged; the legacy size migration of map pictures
## (5) rendering: canvas label (child of the item: hidden item = hidden label), map image flip + GM only, token flip
## (6) Play: placement copies the defaults (Map layer locked), known sizes kept, Token / Picture (D1), conversions both
##     ways, label / GM note / flip, "Edit defaults" → update the copies (one undo step each)
## (7) the layer wheel + LibDrop (preselection, ⇧ skips, Characters → Token / Picture), the import preview panel
## (8) editor: placing on a chosen layer, layer change afterwards with conversions + undo, apply defaults on the map
## (9) the edit-defaults panel writes only touched fields; i18n keys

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
	_dir = App.cache_dir("assets_test")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	_test_names()
	_test_defaults()
	await _test_import()
	await _test_old_formats()
	await _test_render()
	await _test_play()
	await _test_wheel()
	await _test_preview()
	await _test_editor()
	await _test_defaults_panel()
	_test_i18n()
	Play.stop()
	print("assets_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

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
	return Library.import_file(_png("%s" % name, w, h, Color(col, 1.0 - _n * 0.001)), opts)


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("AS %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}

# ================================================================ (1) file names

func _test_names() -> void:
	check(LibDefaults.name_size("Ogre_2x2") == {"cols": 2, "rows": 2}, "(1) Ogre_2x2 -> 2x2 (%s)" % str(LibDefaults.name_size("Ogre_2x2")))
	check(LibDefaults.name_size("map 30x20 140dpi") == {"cols": 30, "rows": 20, "dpi": 140}, "(1) map 30x20 140dpi")
	check(LibDefaults.name_size("token-1x1@2x") == {"cols": 1, "rows": 1}, "(1) token-1x1@2x -> 1x1, the retina suffix is no size")
	check(LibDefaults.name_size("WOLF 2X3") == {"cols": 2, "rows": 3}, "(1) upper case")
	check(LibDefaults.name_size("crate 3 × 2") == {"cols": 3, "rows": 2}, "(1) spaces and ×")
	check(LibDefaults.name_size("wallpaper 1920x1080").is_empty(), "(1) 4-digit screen sizes are no grid")
	check(LibDefaults.name_size("torch_150dpi") == {"dpi": 150}, "(1) 150dpi")
	check(LibDefaults.name_size("cave 1200DPI") == {"dpi": 1200}, "(1) 4-digit dpi")
	check(LibDefaults.name_size("tiny 5dpi").is_empty(), "(1) absurd dpi refused")
	check(LibDefaults.name_size("chair").is_empty(), "(1) nothing in the name")
	# meaning by the chosen layer (D6)
	var prop := LibDefaults.meta_for_layer("Ogre 2x2", 400, 400, "prop")
	check(is_equal_approx(Store.f(prop.get("ppc")), 200.0) and str(prop.get("size_source")) == "file", "(1) footprint on Props: 200 px per cell (%s)" % str(prop))
	var mp := LibDefaults.meta_for_layer("Ogre 2x2", 400, 400, "map")
	check(is_equal_approx(Store.f(mp.get("grid_px")), 200.0) and str(mp.get("grid_source")) == "file" and not mp.has("ppc"), "(1) map grid on Maps (%s)" % str(mp))
	var wag := LibDefaults.meta_for_layer("wagon 2x3", 450, 300, "prop")
	check(is_equal_approx(Store.f(wag.get("ppc")), 150.0) and int(wag.get("cols", 0)) == 3 and int(wag.get("rows", 0)) == 2, "(1) swapped reading wagon 2x3 at 450x300 (%s)" % str(wag))
	var dpi := LibDefaults.meta_for_layer("torch 150dpi", 300, 300, "attachment")
	check(is_equal_approx(Store.f(dpi.get("ppc")), 150.0), "(1) dpi for every layer")
	# import guess: small WxH = a piece, big / long = a map (old expectations stay)
	var g := LibImport.guess_image("Ogre_2x2.png", [], 400, 400)
	check(str(g["category"]) == "object" and is_equal_approx(Store.f(g["meta"].get("ppc")), 200.0) and str(g["meta"].get("size_source")) == "file", "(1) Ogre_2x2 is a piece of 2x2 cells (%s)" % str(g))
	g = LibImport.guess_image("goblin_token 1x1.png", [], 300, 300)
	check(str(g["category"]) == "token" and is_equal_approx(Store.f(g["meta"].get("ppc")), 300.0), "(1) token 1x1 (%s)" % str(g))
	g = LibImport.guess_image("torch 150dpi.png", [], 300, 300)
	check(str(g["category"]) == "object" and is_equal_approx(Store.f(g["meta"].get("ppc")), 150.0), "(1) torch 150dpi -> 150 px per cell (%s)" % str(g))
	g = LibImport.guess_image("Dungeon_30x40.jpg", [], 2100, 2800)
	check(str(g["category"]) == "map_image" and is_equal_approx(Store.f(g["meta"].get("grid_px")), 70.0), "(1) maps unchanged")
	g = LibImport.guess_image("chair.png", [], 256, 256)
	check(is_equal_approx(Store.f(g["meta"].get("ppc")), 256.0) and not g["meta"].has("size_source"), "(1) no size in the name: 256 default, size unknown")

# ================================================================ (2) defaults + size

func _test_defaults() -> void:
	var map_it := {"kind": "image", "category": "map_image", "meta": {"w": 2100, "h": 1400, "grid_px": 70.0, "grid_source": "file"}}
	var obj := {"kind": "image", "category": "object", "meta": {"w": 512, "h": 512, "ppc": 256.0}}
	var tok := {"kind": "image", "category": "token", "meta": {"w": 300, "h": 300, "ppc": 300.0, "size_source": "file"}}
	check(LibDefaults.of(map_it)["frame"] == "map" and LibDefaults.of(map_it)["locked"] == true, "(2) map picture: Map layer, locked")
	check(LibDefaults.of(obj)["frame"] == "prop" and LibDefaults.of(obj)["locked"] == false and LibDefaults.of(obj)["visible"] == true, "(2) object: Props, unlocked, visible")
	check(LibDefaults.of(tok)["frame"] == "character", "(2) token picture: Characters")
	check(LibDefaults.frame_for({"kind": "image", "category": "terrain"}) == "", "(2) textures are not placed as pictures")
	check(LibDefaults.frame_for({"kind": "composite"}) == "prop" and LibDefaults.frame_for({"kind": "video"}) == "map", "(2) composite / video")
	# size resolver (one rule for editor + Play)
	check(is_equal_approx(LibDefaults.ppc_for(map_it), 70.0), "(2) a map picture uses its grid (not 256)")
	check(is_equal_approx(LibDefaults.ppc_for(obj), 256.0), "(2) object: meta.ppc")
	check(LibDefaults.natural_cells(map_it).is_equal_approx(Vector2(30, 20)), "(2) 30 x 20 cells")
	check(LibDefaults.size_known(map_it) and LibDefaults.size_known(tok) and not LibDefaults.size_known(obj), "(2) size_known: grid / file yes, 256 default no")
	var dpi := obj.duplicate(true)
	dpi["defaults"] = {"scale_mode": "dpi", "dpi": 128}
	check(is_equal_approx(LibDefaults.ppc_for(dpi), 128.0) and LibDefaults.size_known(dpi), "(2) mode dpi")
	var cols := obj.duplicate(true)
	cols["defaults"] = {"scale_mode": "cols", "cols": 4}
	check(is_equal_approx(LibDefaults.ppc_for(cols), 128.0) and LibDefaults.natural_cells(cols).is_equal_approx(Vector2(4, 4)), "(2) mode cols: 4 cells wide")
	var rows := {"kind": "image", "category": "object", "meta": {"w": 600, "h": 300}, "defaults": {"scale_mode": "rows", "rows": 3}}
	check(is_equal_approx(LibDefaults.ppc_for(rows), 100.0), "(2) mode rows: 3 cells high")
	check(is_equal_approx(LibDefaults.ppc_for({}), Model.ASSET_PPC), "(2) unknown item: 256")
	check(LibDefaults.clean({"frame": "nope", "rotation": 270, "visible": 0, "scale_mode": "x", "dpi": "-4", "bogus": 1}) == {"rotation": -90.0, "visible": false, "dpi": 0.0}, "(2) clean() types and filters")
	# apply_to / push_to
	var it := {"id": "x", "name": "Crate", "kind": "image", "category": "object", "meta": {"w": 256, "h": 256},
		"defaults": {"visible": false, "rotation": 90, "label_mode": "filename"}}
	var o := LibDefaults.apply_to(Model.map_object("x"), it, "object")
	check(o["gm_only"] == true and is_equal_approx(Store.f(o["rotation"]), 90.0) and str(o["label"]) == "Crate" and o["locked"] == false and int(o.get("size_v", 0)) == 1, "(2) apply_to copies visible / rotation / label (%s)" % str(o))
	var t := LibDefaults.apply_to(Model.token("T"), {"id": "x", "name": "Ogre", "kind": "image", "defaults": {"label_mode": "custom", "custom_label": "Big Ogre", "visible": false}}, "token")
	check(t["hidden"] == true and str(t["name"]) == "Big Ogre", "(2) token: hidden + custom name")
	it["defaults"] = {"visible": true, "label_mode": "custom", "custom_label": "Box"}
	check(LibDefaults.push_to(o, it, "object", PackedStringArray(["visible", "label_mode"])) and o["gm_only"] == false and str(o["label"]) == "Box", "(2) push_to updates the copied fields")
	check(not LibDefaults.push_to(o, it, "object", PackedStringArray(["visible"])), "(2) push_to reports no change")

# ================================================================ (3) import with defaults

func _test_import() -> void:
	var a := _png("Ogre_2x2", 400, 400, Color.DARK_GREEN)
	var b := _png("Cave 30x20", 2100, 1400, Color.DIM_GRAY)
	var c := _png("Skip me", 64, 64, Color.RED)
	var rid := "req-%d" % randi()
	Library.import_paths(PackedStringArray([a, b, c]), {"request_id": rid, "silent": true, "defaults": {"visible": false, "label_mode": "filename"},
		"per_path": {a: {"defaults": {"frame": "map"}}, b: {"defaults": {"frame": "prop"}}}, "exclude": {c: true}})
	var res := {}
	for i in 400:
		await frames(1)
		var r := Library.last_import_result()
		if str(r.get("request_id", "")) == rid:
			res = r
			break
	check(not res.is_empty(), "(3) the import result carries the request id")
	var pids: Dictionary = res.get("path_ids", {})
	check(pids.has(a) and pids.has(b) and not pids.has(c), "(3) path ids for the imported files, the excluded one skipped (%s)" % str(pids.keys()))
	var ia := Library.get_item(str(pids.get(a, "")))
	var ib := Library.get_item(str(pids.get(b, "")))
	check(str(ia.get("category", "")) == "map_image" and is_equal_approx(Store.f((ia.get("meta", {}) as Dictionary).get("grid_px", 0)), 200.0), "(3) Ogre 2x2 imported for the Map layer = a 2x2 map grid (%s)" % str(ia.get("meta")))
	check(str(ib.get("category", "")) == "object" and is_equal_approx(Store.f((ib.get("meta", {}) as Dictionary).get("ppc", 0)), 70.0), "(3) Cave 30x20 imported for Props = a 30x20-cell piece (%s / %s)" % [str(ib.get("category")), str(ib.get("meta"))])
	check(LibDefaults.raw(ia) == {"frame": "map", "visible": false, "label_mode": "filename"}, "(3) shared + per-file defaults stored (%s)" % str(LibDefaults.raw(ia)))
	check(is_equal_approx(MapAssets.ppc(str(ib["id"])), 70.0), "(3) MapAssets.ppc uses the resolver")
	# a duplicate import maps the path to the existing item
	var rid2 := "req2-%d" % randi()
	Library.import_paths(PackedStringArray([a]), {"request_id": rid2, "silent": true})
	for i in 300:
		await frames(1)
		if str(Library.last_import_result().get("request_id", "")) == rid2:
			break
	check(str((Library.last_import_result().get("path_ids", {}) as Dictionary).get(a, "")) == str(ia["id"]), "(3) a duplicate maps to the existing item")

# ================================================================ (4) old formats

func _test_old_formats() -> void:
	# library entry written before wave 10 (no "defaults")
	var old := {"id": "old1", "kind": "image", "name": "Old", "category": "object", "tags": [], "collection": "local", "file": "", "meta": {"w": 256, "h": 256, "ppc": 256.0}, "source": {}, "favorite": false}
	Model.fill(old, Model.library_item("image", ""))
	check(old.get("defaults") is Dictionary and (old["defaults"] as Dictionary).is_empty() and LibDefaults.of(old)["frame"] == "prop", "(4) old library entry: empty defaults, derived values")
	# old map doc: objects without label / gm_note, map images without the new keys -> lossless + migration
	var gp_item := _import("Old cave 30x20", 2100, 1400, Color.SLATE_GRAY)
	var gid := str(gp_item["id"])
	check(str(gp_item.get("category", "")) == "map_image" and is_equal_approx(LibDefaults.ppc_for(gp_item), 70.0), "(4) fixture map picture with a 70 px grid")
	var doc := Model.map("Old", 3000, 2000)
	doc.erase("frames")
	var touched := {"id": "o1", "asset_id": gid, "layer": "objects", "pos": [500, 500], "scale": 2.0, "rotation": 0}
	var untouched := {"id": "o2", "asset_id": gid, "layer": "objects", "pos": [900, 500], "scale": 1.0, "rotation": 0}
	var plain := {"id": "o3", "asset_id": "", "layer": "objects", "pos": [100, 100], "scale": 1.5}
	doc["objects"] = [touched, untouched, plain]
	doc["images"] = [{"id": "i1", "asset_id": gid, "layer": "ground", "pos": [0, 0], "scale": 1.0}]
	MapLevels.migrate(doc)
	check(absf(Store.f(touched["scale"]) - 2.0 * 70.0 / 256.0) < 0.001 and int(touched.get("size_v", 0)) == 1, "(4) a hand-sized copy keeps its size on the map (%s)" % str(touched["scale"]))
	# assets-fix (review finding 8): an untouched copy at scale 1 keeps its size on the map too (old maps open unchanged)
	check(absf(Store.f(untouched["scale"]) - 70.0 / 256.0) < 0.001 and int(untouched.get("size_v", 0)) == 1, "(4) an untouched copy keeps its size on the map (%s)" % str(untouched["scale"]))
	check(not plain.has("size_v") and is_equal_approx(Store.f(plain["scale"]), 1.5), "(4) other objects untouched")
	var before := JSON.stringify(doc)
	MapLevels.migrate(doc)
	check(JSON.stringify(doc) == before, "(4) idempotent")
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	await frames(2)
	var img_node := v.get_item_node("image", "i1") as MapImage
	check(img_node != null and img_node.visibility_layer == 1 and img_node.scale.x > 0.0, "(4) an old map image renders as before (visible, not flipped)")
	v.queue_free()
	# old state.json items (wave 9 format) load and gain the new fields on save
	var sdoc := Model.map("State", 2000, 1200)
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = [250, 250]
	tk.erase("gm_note")
	tk.erase("flip_h")
	tk.erase("flip_v")
	sdoc["tokens"].append(tk)
	var sc := _scene("Old state", sdoc)
	Play.start_scene(sc)
	await frames(2)
	Play.save_now()
	Play.stop()
	# the scene's state.json as wave 9 wrote it: one scene item without the wave-10 keys
	var st := _state(sc)
	st["items"] = {"version": 1, "list": [{"id": "it1", "asset_id": gid, "frame": "map", "level": "", "pos": [600, 600], "scale": 3.0}]}
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var it := Play.items.find("it1")
	check(not it.is_empty() and str(it.get("label", "x")) == "" and str(it.get("gm_note", "x")) == "", "(4) old scene item gains label / gm_note defaults")
	check(absf(Store.f(it.get("scale", 0.0)) - 3.0 * 70.0 / 256.0) < 0.001, "(4) old hand-sized scene map picture keeps its size (%s)" % str(it.get("scale")))
	Play.save_now()
	var saved: Dictionary = _state(sc)
	var sl: Array = (saved.get("items", {}) as Dictionary).get("list", [])
	check(sl.size() == 1 and (sl[0] as Dictionary).has("label") and int((sl[0] as Dictionary).get("size_v", 0)) == 1, "(4) saved with the new fields")
	Play.stop()

# ================================================================ (5) rendering

func _test_render() -> void:
	var tex_img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	tex_img.fill(Color.ORANGE)
	MapAssets.register_texture("as-art", ImageTexture.create_from_image(tex_img))
	var doc := Model.map("Render", 2000, 1200)
	var o := Model.map_object("as-art")
	o["id"] = "lab1"
	o["pos"] = [500, 500]
	o["label"] = "Crate A"
	var hid := Model.map_object("as-art")
	hid["id"] = "lab2"
	hid["pos"] = [900, 500]
	hid["label"] = "Secret"
	hid["gm_only"] = true
	doc["objects"] = [o, hid]
	var im := Model.map_image("as-art")
	im["id"] = "img1"
	im["pos"] = [100, 100]
	im["flip_h"] = true
	im["gm_only"] = true
	im["label"] = "Floor"
	doc["images"] = [im]
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	await frames(3)
	var n1 := v.get_item_node("object", "lab1") as MapObject
	var n2 := v.get_item_node("object", "lab2") as MapObject
	check(n1 != null and n1.label_node() != null and n1.label_node().text == "Crate A", "(5) the label node shows the label")
	check(n1 != null and n1.label_node().get_parent() == n1 and n1.visibility_layer == 1, "(5) the label is a child of a visible item (TV layer)")
	check(n2 != null and n2.visibility_layer == 2 and n2.label_node() != null and n2.label_node().get_parent() == n2, "(5) a hidden item's label lives under the GM-only item (never on the TV)")
	if n1 != null and n1.label_node() != null:
		var g := n1.label_node().get_global_transform()
		check(is_equal_approx(g.get_rotation(), 0.0) and g.get_scale().is_equal_approx(Vector2.ONE), "(5) label drawn upright and unscaled")
	var mi := v.get_item_node("image", "img1") as MapImage
	check(mi != null and mi.visibility_layer == 2, "(5) a hidden map image is GM only")
	check(mi != null and mi.scale.x < 0.0, "(5) a flipped map image mirrors")
	if mi != null:
		var b := mi.get_bounds()
		check(b.position.is_equal_approx(Vector2(100, 100)), "(5) a flipped map image keeps its place (%s)" % str(b))
	# label update + removal
	o["label"] = ""
	v.update_item("object", "lab1")
	check(n1.label_node() == null, "(5) an empty label hides the node")
	# token flip
	var t := Model.token("Flip")
	t["id"] = "tf"
	t["asset_id"] = "as-art"
	t["pos"] = [300, 300]
	t["flip_h"] = true
	v.add_token(t)
	await frames(2)
	var tn := v.get_token_node("tf")
	var spr: Sprite2D = tn.get("_sprite") if tn != null else null
	check(spr != null and spr.scale.x < 0.0 and spr.scale.y > 0.0, "(5) a flipped token mirrors its art")
	v.queue_free()

# ================================================================ (6) Play

func _play_doc() -> Dictionary:
	var doc := Model.map("Play", 2000, 1200)
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = [250, 250]
	doc["tokens"].append(tk)
	return doc


func _test_play() -> void:
	var crate := _import("Crate", 256, 256, Color.SADDLE_BROWN)
	var cid := str(crate["id"])
	LibDefaults.save(cid, {"visible": false, "rotation": 90, "label_mode": "custom", "custom_label": "Crate A"})
	var ogre := _import("Ogre_2x2", 400, 400, Color.OLIVE)
	var oid := str(ogre["id"])
	check(str(ogre.get("category")) == "object" and LibDefaults.size_known(ogre), "(6) Ogre_2x2 has a known size")
	var sc := _scene("Play", _play_doc())
	Play.start_scene(sc)
	await frames(3)
	var e := Play.items.place(cid, Vector2(810, 610), "prop")
	var d := Play.items.find(str(e.get("id", "")))
	check(d.get("gm_only") == true and is_equal_approx(Store.f(d.get("rotation")), 90.0) and str(d.get("label")) == "Crate A" and d.get("locked") == false, "(6) placing copies the defaults (%s)" % str(d))
	var m := Play.items.place(cid, Vector2(1210, 610), "map")
	check(Play.items.find(str(m["id"])).get("locked") == true, "(6) a picture on the Map layer starts locked")
	var big := Play.items.place(oid, Vector2(410, 810), "prop")
	check(is_equal_approx(Store.f(Play.items.find(str(big["id"])).get("scale")), 1.0), "(6) a known size is kept (2x2 cells, no layer fit)")
	var pic := Play.items.place(oid, Vector2(610, 810), "character", "picture")
	check(str(pic.get("kind")) == "runtime" and str(Play.items.find(str(pic["id"])).get("frame")) == "character", "(6) D1 Picture on Characters stays a picture")
	var tok := Play.items.place(oid, Vector2(1010, 810), "character", "token")
	var tt := Play.find_token(str(tok.get("id", "")))
	check(str(tok.get("kind")) == "token" and is_equal_approx(Store.f(tt.get("size")), 2.0) and bool(tt.get("scene_item", false)), "(6) D1 Token on Characters: a 2-cell token (%s)" % str(tt.get("size")))
	# token -> picture -> token
	var back := Play.items.to_item(str(tok["id"]), "prop")
	var bd := Play.items.find(back)
	check(not back.is_empty() and Play.find_token(str(tok["id"])).is_empty() and str(bd.get("frame")) == "prop" and is_equal_approx(Store.f(bd.get("scale")), 1.0), "(6) To picture: the token becomes a 2-cell picture on Props")
	check(Play.items.undo() and not Play.find_token(str(tok["id"])).is_empty() and Play.items.find(back).is_empty(), "(6) undo brings the token back (one step)")
	var conv := Play.items.to_layer([{"kind": "runtime", "id": str(pic["id"])}], "character", "token")
	check(conv.size() == 1 and str(conv[0]["kind"]) == "token" and Play.items.find(str(pic["id"])).is_empty(), "(6) To token from the item menu")
	check(Play.items.undo() and not Play.items.find(str(pic["id"])).is_empty(), "(6) undo of To token")
	# attachments move with a conversion
	var torch := Play.items.place(cid, Vector2(1010, 810), "attachment")
	Play.items.attach("runtime", str(torch["id"]), "token", str(tok["id"]))
	var nid := Play.items.to_item(str(tok["id"]), "character")
	check(MapAttach.parent_id(Play.items.find(str(torch["id"]))) == nid, "(6) an attachment follows the conversion")
	# label / GM note / flip (one undo step each)
	Play.items.set_label(str(e["id"]), "Kiste")
	check(str(Play.items.find(str(e["id"])).get("label")) == "Kiste", "(6) set_label")
	Play.items.set_gm_note("runtime", str(e["id"]), "Trap inside")
	Play.items.set_gm_note("token", "pc1", "Owes the GM a drink")
	Play.items.toggle_flip("runtime", str(e["id"]))
	check(bool(Play.items.find(str(e["id"])).get("flip_h")) and str(Play.find_token("pc1").get("gm_note")) == "Owes the GM a drink", "(6) flip + token GM note")
	Play.items.undo()
	check(not bool(Play.items.find(str(e["id"])).get("flip_h")), "(6) undo flip")
	Play.items.undo()
	check(str(Play.find_token("pc1").get("gm_note", "")) == "", "(6) undo token GM note")
	Play.items.redo()
	# GM note never reaches the TV / phones: the remote token export is a whitelist
	var snap := JSON.stringify(RemoteApi.gm_state({}, 0, 0)) + JSON.stringify(RemoteApi.player_state("", "party", {}))
	check(not snap.contains("Owes the GM a drink") and not snap.contains("Trap inside"), "(6) the GM note is in no remote snapshot")
	# edit defaults -> update the copies in this scene (one undo step)
	var copies := Play.items.count_copies([cid])
	check(copies >= 3, "(6) copies of the crate in this scene (%d)" % copies)
	LibDefaults.save(cid, {"visible": true, "custom_label": "Box"})
	var n := Play.items.apply_defaults([cid], PackedStringArray(["visible", "custom_label"]))
	check(n >= 2 and Play.items.find(str(e["id"])).get("gm_only") == false and str(Play.items.find(str(e["id"])).get("label")) == "Box", "(6) apply_defaults updates the copies (%d)" % n)
	Play.items.undo()
	check(Play.items.find(str(e["id"])).get("gm_only") == true, "(6) one undo reverts every copy")
	# size is live: a new px per cell resizes the placed copy at once
	var node := Play.get_view().get_item_node("runtime", str(big["id"])) as MapObject
	var w0 := node.get_local_bounds().size.x if node != null else 0.0
	LibDefaults.save(oid, {"scale_mode": "cols", "cols": 4})
	await frames(2)
	node = Play.get_view().get_item_node("runtime", str(big["id"])) as MapObject
	check(node != null and is_equal_approx(node.get_local_bounds().size.x, w0 * 2.0), "(6) D3 live size: 4 cells wide now (%s -> %s)" % [w0, node.get_local_bounds().size.x if node != null else -1.0])
	LibDefaults.save(oid, {"scale_mode": "auto"})
	# saved in the scene
	Play.save_now()
	var saved := _state(sc)
	var found := false
	for it: Variant in (saved.get("items", {}) as Dictionary).get("list", []):
		if str((it as Dictionary).get("id", "")) == str(e["id"]):
			found = str((it as Dictionary).get("gm_note", "")) == "Trap inside"
	check(found, "(6) GM note saved in state.json")
	Play.stop()

# ================================================================ (7) wheel + drop logic

func _test_wheel() -> void:
	App.set_setting("play_drop_frame", "mount")
	App.set_setting("play_drop_char", "picture")
	var got := {"frame": "", "mode": "?"}
	var w := LibDrop.choose(self, Vector2(400, 300), "play", {"ask_char": true}, func(f: String, cm: String) -> void:
		got["frame"] = f
		got["mode"] = cm)
	await frames(1)
	check(w != null and LayerWheel.current() == w and w.entries.size() == 6, "(7) the wheel opens with the six picture layers")
	check(w.focused_id() == "mount", "(7) the remembered layer is preselected")
	check(w.ring_radius() >= UI.s(LayerWheel.BUTTON_D) * 0.9, "(7) separate circular buttons (no overlap)")
	var c0 := w.button_center(0)
	var c1 := w.button_center(1)
	check(c0.distance_to(c1) > UI.s(LayerWheel.BUTTON_D), "(7) neighbouring buttons do not touch")
	w.choose("character")
	check(not w.is_closing() and w.entries.size() == 2 and w.focused_id() == "picture", "(7) Characters asks Token / Picture (remembered choice preselected)")
	w.choose("token")
	check(got["frame"] == "character" and got["mode"] == "token", "(7) result character + token")
	check(LibDrop.remembered_frame("play") == "character" and LibDrop.remembered_char("play") == "token", "(7) choices remembered per view")
	check(LibDrop.remembered_frame("editor") == "prop", "(7) the editor keeps its own remembered layer")
	# ⇧ skips the wheel
	got = {"frame": "", "mode": "?"}
	var w2 := LibDrop.choose(self, Vector2(400, 300), "play", {"shift": true, "ask_char": true}, func(f: String, cm: String) -> void:
		got["frame"] = f
		got["mode"] = cm)
	check(w2 == null and got["frame"] == "character" and got["mode"] == "token", "(7) ⇧: no wheel, remembered layer + choice")
	# keyboard: arrows move the focus, Enter chooses; Esc cancels
	got = {"frame": "", "mode": "?"}
	var cancelled := {"n": 0}
	var w3 := LibDrop.choose(self, Vector2(400, 300), "editor", {}, func(f: String, cm: String) -> void:
		got["frame"] = f
		got["mode"] = cm)
	w3.cancelled.connect(func() -> void: cancelled["n"] += 1)
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_RIGHT
	w3._key(k)
	check(w3.focused_id() == "mount", "(7) → moves the focus")
	k.keycode = KEY_ENTER
	w3._key(k)
	check(got["frame"] == "mount" and got["mode"] == "", "(7) Enter chooses (no Token / Picture without images)")
	var w4 := LibDrop.choose(self, Vector2(400, 300), "editor", {}, func(_f: String, _cm: String) -> void: got["frame"] = "WRONG")
	w4.cancelled.connect(func() -> void: cancelled["n"] += 1)
	k.keycode = KEY_ESCAPE
	w4._key(k)
	check(cancelled["n"] == 1 and got["frame"] == "mount", "(7) Esc cancels without placing")
	await frames(2)
	check(LayerWheel.current() == null, "(7) no wheel left open")
	# folder collection: pictures and videos only
	var sub := _dir.path_join("Folder Drop")
	DirAccess.make_dir_recursive_absolute(sub.path_join("Props"))
	_png("Folder Drop/Props/Barrel 1x1", 128, 128, Color.BROWN)
	_png("Folder Drop/Cave 20x20", 1400, 1400, Color.GRAY)
	Store.write_text(sub.path_join("readme.txt"), "x")
	var col := LibDrop.collect_files(PackedStringArray([sub]))
	check((col["files"] as PackedStringArray).size() == 2 and int(col["folders"]) == 1, "(7) a folder drop lists only its pictures (%s)" % str(col["files"]))

# ================================================================ (7b) import preview

func _test_preview() -> void:
	var sub := _dir.path_join("Folder Drop")
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([sub]), {"place": true, "view_key": "play"})
	add_child(panel)
	for i in 300:
		await frames(1)
		if panel.scan_done():
			break
	await frames(2)
	var barrel := sub.path_join("Props/Barrel 1x1.png")
	var cave := sub.path_join("Cave 20x20.png")
	var rb := panel.row_info(barrel)
	var rc := panel.row_info(cave)
	check(rb.get("has_thumb") == true and rc.get("has_thumb") == true, "(7b) thumbnails decoded on a worker")
	check(str(rb.get("frame")) == "prop" and str(rc.get("frame")) == "map", "(7b) detected layers: barrel Props, cave Maps (%s / %s)" % [rb.get("frame"), rc.get("frame")])
	check(str(rb.get("size")).contains("1 × 1") and str(rc.get("size")).contains("20 × 20"), "(7b) detected sizes shown (%s | %s)" % [rb.get("size"), rc.get("size")])
	panel.set_frame(barrel, "attachment")
	panel.set_included(cave, false)
	var res := panel.result()
	check((res["rows"] as Array).size() == 1 and str(res["rows"][0]["frame"]) == "attachment", "(7b) per-file layer + exclude")
	check((res["opts"]["exclude"] as Dictionary).has(cave) and str(res["opts"]["per_path"][barrel]["defaults"]["frame"]) == "attachment", "(7b) import options carry exclude + per-file layer")
	check(res["opts"]["defaults"].get("visible") == true and res["place"] == true, "(7b) shared defaults + place")
	panel.queue_free()
	await frames(1)

# ================================================================ (8) editor

func _test_editor() -> void:
	var crate := _import("Editor crate", 256, 256, Color.PERU)
	var cid := str(crate["id"])
	LibDefaults.save(cid, {"label_mode": "filename"})
	var mp := _import("Editor cave 30x20", 2100, 1400, Color.DARK_SLATE_GRAY)
	var mid := str(mp["id"])
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("Assets map", 30, 20, 100.0)
	await frames(2)
	var p2: Array = ed.assets.place([cid], Vector2(800, 800), "mount")
	var placed: Array = ed.assets.place([mid], Vector2(1500, 1000), "map")
	check(placed.size() == 1 and str(placed[0]["kind"]) == "image", "(8) Map layer: a map image")
	var img := ed.find("image", str(placed[0]["id"]))
	check(absf(Store.f(img.get("scale")) - 100.0 / 70.0) < 0.001 and img.get("locked") == true, "(8) D6 on Maps: the picture's 30x20 grid matches the map grid, locked (%s)" % str(img.get("scale")))
	var o := ed.find("object", str(p2[0]["id"]))
	check(str(o.get("frame")) == "mount" and str(o.get("label")) == str(crate["name"]), "(8) Mounts: object with frame mount + label from the defaults")
	var p3: Array = ed.assets.place([cid], Vector2(900, 900), "character", "token")
	# scene editor F1: the map editor builds the MAP — "Characters + Token" gives the picture there (tokens belong to scenes)
	check(str(p3[0]["kind"]) == "object" and ed.assets.frame_of("object", ed.find("object", str(p3[0]["id"]))) == "character", "(8) Characters + Token in the map editor: a picture on Characters (F1)")
	var p4: Array = ed.assets.place([cid], Vector2(1000, 900), "character", "picture")
	check(str(p4[0]["kind"]) == "object" and str(ed.find("object", str(p4[0]["id"])).get("frame")) == "character", "(8) Characters + Picture: object on Characters")
	# one undo step per drop
	var nobj: int = ed.arr("object").size()
	ed.undo()
	check(ed.arr("object").size() == nobj - 1, "(8) undo removes the last drop")
	ed.redo()
	# layer afterwards with conversions
	var conv := ed.assets.to_layer([{"kind": "object", "id": str(p2[0]["id"])}], "prop")
	check(conv.size() == 1 and str(ed.find("object", str(p2[0]["id"])).get("frame")) == "" and MapLayers.item_frame("object", ed.find("object", str(p2[0]["id"])), ed.doc["layers"]) == "prop", "(8) object to Props")
	var c2 := ed.assets.to_layer([{"kind": "image", "id": str(placed[0]["id"])}], "note")
	check(c2.size() == 1 and str(c2[0]["kind"]) == "object" and ed.find("image", str(placed[0]["id"])).is_empty(), "(8) map image to Notes becomes an object")
	var co := ed.find("object", str(c2[0]["id"]))
	check(str(co.get("frame")) == "note" and absf(Store.f(co.get("scale")) - 1.0) < 0.001, "(8) converted object keeps its size on the map (%s)" % str(co.get("scale")))
	ed.undo()
	check(not ed.find("image", str(placed[0]["id"])).is_empty() and ed.find("object", str(c2[0]["id"])).is_empty(), "(8) one undo reverts the conversion")
	# an older map's own token (from before the scene editor) still converts to a picture
	var old_tok := ed.assets.new_token(Library.get_item(cid), Vector2(900, 1000))
	ed.add_items("token", [{"kind": "token", "item": old_tok}], false)
	var c3 := ed.assets.to_layer([{"kind": "token", "id": str(old_tok["id"])}], "prop")
	check(c3.size() == 1 and str(c3[0]["kind"]) == "object", "(8) token to Props becomes a picture")
	var c4 := ed.assets.to_layer([{"kind": "object", "id": str(c3[0]["id"])}], "character", "token")
	check(c4.size() == 1 and str(c4[0]["kind"]) == "object" and ed.assets.frame_of("object", ed.find("object", str(c4[0]["id"]))) == "character", "(8) F1: 'To token' in the map editor keeps the picture (on Characters)")
	# apply defaults to the copies on this map
	var n0 := ed.assets.copies([cid]).size()
	LibDefaults.save(cid, {"visible": false})
	var n := ed.assets.apply_defaults([cid], PackedStringArray(["visible"]))
	check(n0 >= 3 and n >= 2 and ed.find("object", str(p2[0]["id"])).get("gm_only") == true, "(8) apply_defaults on the map (%d of %d)" % [n, n0])
	ed.undo()
	check(ed.find("object", str(p2[0]["id"])).get("gm_only") == false, "(8) undo of apply_defaults")
	# wheel from a library drop in the editor
	App.set_setting("editor_drop_frame", "note")
	var w := ed.ask_drop_layer([cid], Vector2(600, 600), Vector2(500, 400), false)
	check(w != null and w.focused_id() == "note", "(8) the editor opens the wheel with its remembered layer")
	if w != null:
		var before: int = ed.arr("object").size()
		w.choose("note")
		check(ed.arr("object").size() == before + 1, "(8) choosing on the wheel places the picture")
	var none := ed.ask_drop_layer([cid], Vector2(600, 600), Vector2(500, 400), true)
	check(none == null, "(8) ⇧ drop in the editor: no wheel")
	ed.queue_free()
	await frames(1)

# ================================================================ (9) defaults panel

func _test_defaults_panel() -> void:
	var it := _import("Panel crate", 256, 256, Color.TAN)
	var id := str(it["id"])
	var p := LibDefaultsPanel.new()
	p.setup([id])
	add_child(p)
	check(p.changes().is_empty(), "(9) nothing touched, nothing written")
	p.set_field("frame", "map")
	check(p.changes().get("frame") == "map" and p.changes().get("locked") == true, "(9) a new layer brings its derived lock")
	p.set_field("scale_mode", "cols")
	p.set_field("value", 2.0)
	p.set_field("label_mode", "custom")
	p.set_field("custom_label", "Lid")
	var keys := p.apply()
	var d := LibDefaults.of(Library.get_item(id))
	check(d["frame"] == "map" and d["scale_mode"] == "cols" and is_equal_approx(float(d["cols"]), 2.0) and d["custom_label"] == "Lid", "(9) saved (%s)" % str(d))
	check(keys.has("frame") and keys.has("label_mode") and not keys.has("scale_mode"), "(9) the copied keys are reported, size keys are live (%s)" % str(keys))
	check(LibDefaults.natural_cells(Library.get_item(id)).is_equal_approx(Vector2(2, 2)), "(9) 2 cells wide now")
	p.queue_free()


func _test_i18n() -> void:
	var lib: Dictionary = load("res://library/i18n_de.gd").DATA
	var play: Dictionary = load("res://play/i18n_de.gd").DATA
	var edi: Dictionary = load("res://editor/i18n_de.gd").DATA
	for key: String in ["Edit defaults", "Import pictures", "Size on the map", "Token (initiative, HP, vision)", "Pixels per cell", "Cells wide"]:
		check(lib.has(key), "(i18n) library: German for '%s'" % key)
	for key: String in ["To picture", "To token", "GM note", "⇧ drop onto"]:
		check(play.has(key), "(i18n) play: German for '%s'" % key)
	for key: String in ["Fixed layer", "To layer “%s” (picture)", "Label on the map"]:
		check(edi.has(key), "(i18n) editor: German for '%s'" % key)
	check(str(lib.get("Edit defaults …")) == str(play.get("Edit defaults …")) and str(play.get("Edit defaults …")) == str(edi.get("Edit defaults …")), "(i18n) one German wording across modules")
