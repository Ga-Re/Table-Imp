extends Node
## Wave 11 fitlibrary (step 3 of 6) — the library side of "Align map …" (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitlibrary_test.gd
## (O) old library index fixture (wave-10 collection.json without align / grid_type / defaults) loads unchanged; legacy
##     records are derived, nothing is stamped; the detail / new-map paths of such a picture behave as before
## (A) import with an alignment from the import preview (per_path align → item record, legacy keys synced AFTER the
##     layer sizing of the file name, no grid detection), the preview row's Align button (Maps rows / video only),
##     a duplicate import carries the record onto the EXISTING item (result.align_changed with the old item)
## (D) LibAlignDialog on a library picture (downscaled texture → record back in ORIGINAL px) and on a file path
##     (worker decode), Done / Cancel
## (B) detail grid row (type line + Align map …), LibDefaultsPanel "Map grid" section (map pictures only; Save writes the
##     record, grid_update), set_user_grid keeps the record in sync
## (N) "New map from image": legacy path unchanged, grid type choice → record + wrapped map of that type, Align result →
##     wrap_doc with per-axis cells (iso), the M6 users are taken before the new map exists
## (U) M6: users (maps with a non-following copy, picture scenes; asset-following copies not listed), question content,
##     apply: background grid follows the picture (token on a cell snapped, walls untouched, size follows), secondary
##     picture placed on the lattice, the map's scenes' saved tokens snapped, the picture scene's state migrated (tokens,
##     scene items, cameras, fog PNG + fog_size, pose override dropped), an untouched map's file unchanged; a RUNNING
##     picture scene is saved, migrated and started again
## (V) UVTT import prefills the record (source import); Replace image applies the new picture's record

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
	_tmp = App.cache_dir("fitlibrary_test")
	var only := OS.get_environment("FL_PARTS")   # e.g. "a,d" (debugging); empty = everything
	var on := func(k: String) -> bool: return only.is_empty() or only.split(",").has(k)
	if on.call("o"):
		await _test_o_old_index()
	await Library.wait_idle()
	if on.call("a"):
		await _test_a_import()
	if on.call("d"):
		await _test_d_dialog()
	if on.call("b"):
		_test_b_detail_defaults()
	if on.call("n"):
		_test_n_new_map()
	if on.call("u"):
		await _test_u_update()
	if on.call("r"):
		await _test_u_running()
	if on.call("v"):
		_test_v_uvtt_replace()
	print("fitlibrary_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ helpers

## A test picture with its own lattice (fitsession_host.make_picture) saved as PNG; returns the path.
func _png(name: String, type: String, ppc: Vector2, anchor: Vector2, size: Vector2i) -> String:
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", type, ppc, anchor, size, false)
	var p := _tmp.path_join(name + ".png")
	im.save_png(p)
	return p


func _import(paths: PackedStringArray, opts: Dictionary) -> Dictionary:
	Library.import_paths(paths, opts)
	var res: Array = [{}]
	var cb := func(r: Dictionary) -> void: res[0] = r
	Library.import_finished.connect(cb, CONNECT_ONE_SHOT)
	while (res[0] as Dictionary).is_empty():
		await get_tree().process_frame
	await Library.wait_idle()
	return res[0]


func _item(name: String, meta: Dictionary, kind: String = "image") -> Dictionary:
	return Library.create_item(kind, name, {"category": "map_image" if kind == "image" else "map_video", "meta": meta})


func _scene(title: String, map_id: String) -> Dictionary:
	var c := Campaigns.create_campaign("FL %s" % title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = map_id
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))

# ================================================================ (O) old library index fixture

func _test_o_old_index() -> void:
	var dir := App.ws("library", "collections", "w10fixture")
	Store.ensure_dir(dir)
	var pic := {"id": "w10pic", "kind": "image", "name": "Old cellar", "category": "map_image", "tags": ["old"], "favorite": false,
		"collection": "w10fixture", "file": "files/cellar.png", "created": "2026-10-01T10:00:00", "updated": "2026-10-01T10:00:00",
		"source": {"origin": "cellar.png"}, "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_origin": [10.0, 20.0], "grid_source": "file", "hash": "abc"}}
	var mp := {"id": "w10map", "kind": "map", "name": "Old cellar map", "category": "", "tags": [], "favorite": false,
		"collection": "w10fixture", "file": "", "created": "2026-10-01T10:00:00", "updated": "2026-10-01T10:00:00",
		"source": {}, "meta": {"w": 1400, "h": 1050, "grid_px": 70.0, "thumb_asset": "w10pic"}}
	Store.write_json(dir.path_join("collection.json"), {"id": "w10fixture", "name": "Wave 10 fixture", "created": "2026-10-01T10:00:00", "items": [pic, mp]})
	var doc := Model.map("Old cellar map", 1400, 1050)
	doc["grid"]["px"] = 70.0
	var img := Model.map_image("w10pic")
	img["background"] = true
	doc["images"] = [img]
	Store.ensure_dir(dir.path_join("docs"))
	Store.write_json(dir.path_join("docs").path_join("w10map.json"), doc)
	var map_hash := FileAccess.get_sha256(dir.path_join("docs").path_join("w10map.json"))
	Library.call("_reload")
	while not Library.is_loaded():
		await get_tree().process_frame
	await Library.wait_idle()
	var it := Library.get_item("w10pic")
	check(not it.is_empty(), "(O) the old picture loads")
	check(not MapFit.has_align(it) and not (it["meta"] as Dictionary).has("align"), "(O) no record stamped on an old picture")
	var r := MapFit.record(it)
	nearv(MapFit.ppc(r), Vector2(70, 70), "(O) legacy record from grid_px")
	check(str(r.get("state", "")) == "file", "(O) legacy record state file")
	check(LibDetail.grid_type_text(it) == "Grid type: Squares", "(O) the detail's type line of an old picture (%s)" % LibDetail.grid_type_text(it))
	var u := LibAlignUpdate.users("w10pic")
	check((u["maps"] as Array).size() == 1 and str(u["maps"][0]["id"]) == "w10map", "(O) the old map is found as a user")
	check(FileAccess.get_sha256(dir.path_join("docs").path_join("w10map.json")) == map_hash, "(O) finding users never writes a map")
	Library.flush()
	var raw: Variant = Store.read_json(dir.path_join("collection.json"))
	var raw_meta: Dictionary = ((raw as Dictionary)["items"] as Array)[0]["meta"]
	check(not raw_meta.has("align") and not raw_meta.has("grid_type"), "(O) the old index on disk gets no align / grid_type by loading")

# ================================================================ (A) import

func _test_a_import() -> void:
	# a "20x15" map picture of 1400 × 1050 px: the file name says 70 px per cell (meta_for_layer on the Maps layer) —
	# the preview's alignment (72 × 74, own offset) must win (the hook runs AFTER the layer sizing)
	var path := _png("Keep 20x15", "square", Vector2(72, 74), Vector2(11, 23), Vector2i(1400, 1050))
	var panel := LibImportPanel.new()
	add_child(panel)
	panel.setup(PackedStringArray([path]), {"view_key": "library"})
	while not panel.scan_done():
		await get_tree().process_frame
	await frames(3)
	var info := panel.row_info(path)
	check(str(info.get("frame", "")) == "map", "(A) the preview puts the map picture on Maps (%s)" % str(info.get("frame")))
	check(bool(info.get("align_button", false)), "(A) a Maps row has the Align button")
	panel.set_frame(path, "prop")
	check(not bool(panel.row_info(path).get("align_button", true)), "(A) a Props row has no Align button")
	panel.set_frame(path, "map")
	check(bool(panel.row_info(path).get("align_button", false)), "(A) back on Maps: the button again")
	var rec := MapFit.make("square", Vector2(72, 74), Vector2(11, 23), false)
	panel.set_align(path, rec)
	check(bool(panel.row_info(path)["aligned"]) and str(panel.row_info(path)["size"]).begins_with("Aligned"), "(A) the row shows the alignment (%s)" % str(panel.row_info(path)["size"]))
	var res := panel.result()
	var per: Dictionary = res["opts"]["per_path"]
	check((per[path] as Dictionary).get("align") is Dictionary, "(A) result carries per_path align")
	panel.set_frame(path, "prop")
	check(not ((panel.result()["opts"]["per_path"] as Dictionary)[path] as Dictionary).has("align"), "(A) a Props row drops the alignment from the import")
	panel.set_frame(path, "map")
	res = panel.result()
	panel.queue_free()
	var r := await _import(res["paths"], res["opts"])
	var id := str((r.get("path_ids", {}) as Dictionary).get(path, ""))
	var it := Library.get_item(id)
	check(MapFit.has_align(it), "(A) the imported picture has the record")
	var st := MapFit.record(it)
	nearv(MapFit.ppc(st), Vector2(72, 74), "(A) record cells")
	check(MapFit.offset_distance(MapFit.offset(st), Vector2(11, 23), Vector2(72, 74), "square") < 0.01, "(A) record offset")
	check(bool(st["aspect_lock"]) == false, "(A) aspect_lock persisted")
	var meta: Dictionary = it["meta"]
	near(Store.f(meta.get("grid_px", 0)), 72.0, "(A) legacy grid_px synced after the file-name sizing")
	check(str(meta.get("grid_source", "")) == "user" and str(meta.get("grid_type", "")) == "square", "(A) grid_source user + grid_type")
	check(not Library.needs_grid_detection(id), "(A) no grid detection for an aligned import")
	check(not r.has("align_changed"), "(A) a new picture is no 'changed' record")
	# duplicate: the same file again, aligned differently → the EXISTING item gets the record, the view is told
	var panel2 := LibImportPanel.new()
	add_child(panel2)
	panel2.setup(PackedStringArray([path]), {"view_key": "library"})
	while not panel2.scan_done():
		await get_tree().process_frame
	await frames(2)
	panel2.set_frame(path, "map")
	panel2.set_align(path, MapFit.make("square", Vector2(70, 70), Vector2(5, 5)))
	var res2 := panel2.result()
	panel2.queue_free()
	var r2 := await _import(res2["paths"], res2["opts"])
	check(int(r2.get("duplicates", 0)) == 1 and str((r2["path_ids"] as Dictionary).get(path, "")) == id, "(A) duplicate import names the existing item")
	nearv(MapFit.ppc(MapFit.record(Library.get_item(id))), Vector2(70, 70), "(A) the duplicate's alignment reached the existing picture")
	var ch: Array = r2.get("align_changed", [])
	check(ch.size() == 1 and str(ch[0]["id"]) == id and MapFit.has_align(ch[0]["old"]), "(A) align_changed lists the picture with its old item")
	if ch.size() == 1:
		nearv(MapFit.ppc(MapFit.record(ch[0]["old"])), Vector2(72, 74), "(A) …the old item still has the old record")
	# the same record again: nothing changed, nothing listed
	var r3 := await _import(res2["paths"], res2["opts"])
	check(not r3.has("align_changed"), "(A) an unchanged duplicate record is not listed")
	# a single-file library import without a preview: plain import (no record; the view's banner offers aligning)
	var p2 := _png("Plain map", "square", Vector2(80, 80), Vector2.ZERO, Vector2i(800, 640))
	var r4 := await _import(PackedStringArray([p2]), {"category": "map_image"})
	var plain := Library.get_item(str((r4["path_ids"] as Dictionary).get(p2, "")))
	check(not plain.is_empty() and not MapFit.has_align(plain), "(A) a plain import has no record")
	var lv: GDScript = load("res://library/library_view.gd")
	check(bool(lv.call("is_map_picture", plain)), "(A) a plain map import counts as a map picture (banner)")

# ================================================================ (D) the dialog

func _test_d_dialog() -> void:
	# a picture wider than Library.MAX_TEXTURE_PX: the texture is downscaled, the record stays in ORIGINAL px
	var w := Library.MAX_TEXTURE_PX + 400
	var path := _png("Wide map", "square", Vector2(84, 84), Vector2(21, 7), Vector2i(w, 420))
	var r := await _import(PackedStringArray([path]), {"category": "map_image", "per_path": {path: {"align": MapFit.make("square", Vector2(84, 84), Vector2(21, 7))}}})
	var id := str((r["path_ids"] as Dictionary).get(path, ""))
	check(MapFit.has_align(Library.get_item(id)), "(D) wide picture imported with its record")
	var got: Array = []
	var dlg := LibAlignDialog.open(self, {"item_id": id}, func(rec: Dictionary) -> void: got.append(rec))
	var t0 := Time.get_ticks_msec()
	while not dlg.is_ready_to_align() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	check(dlg.is_ready_to_align(), "(D) the dialog loads the picture and starts the session")
	check(dlg.tex_scale.x > 1.0, "(D) the texture is downscaled (%s)" % str(dlg.tex_scale))
	nearv(dlg.orig, Vector2(w, 420), "(D) original size kept", 0.5)
	check(dlg.host != null and dlg.host.bar != null and dlg.host.loupe != null, "(D) bar + loupe of the session")
	dlg.session.next()
	dlg.session.next()
	dlg.session.done()
	await frames(2)
	check(got.size() == 1, "(D) Done hands the record over")
	if got.size() == 1:
		var rec: Dictionary = got[0]
		nearv(MapFit.ppc(rec), Vector2(84, 84), "(D) the record is in ORIGINAL picture px (%s)" % str(MapFit.ppc(rec)), 0.05)
		check(MapFit.offset_distance(MapFit.offset(rec), Vector2(21, 7), Vector2(84, 84), "square") < 0.1, "(D) …and its offset (%s)" % str(MapFit.offset(rec)))
	nearv(MapFit.ppc(MapFit.record(Library.get_item(id))), Vector2(84, 84), "(D) the dialog itself writes nothing")
	await frames(2)
	check(not is_instance_valid(dlg) or dlg.is_queued_for_deletion() or dlg.dialog == null or not is_instance_valid(dlg.dialog) or dlg.dialog.is_queued_for_deletion(), "(D) the dialog closes")
	# a FILE (not imported): worker decode; a nudge in OFFSET moves the record's offset; Cancel hands nothing over
	var fpath := _png("Not imported", "hex_h", Vector2(90, 90), Vector2(30, 40), Vector2i(1200, 900))
	var got2: Array = []
	var d2 := LibAlignDialog.open(self, {"path": fpath, "grid_type": "hex_h", "record": MapFit.make("hex_h", Vector2(90, 90), Vector2(30, 40))}, func(rec: Dictionary) -> void: got2.append(rec))
	t0 = Time.get_ticks_msec()
	while not d2.is_ready_to_align() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	check(d2.is_ready_to_align(), "(D) a file path is decoded on a worker")
	check(str(d2.doc["grid"]["type"]) == "hex_h", "(D) the dialog's scene grid has the picture's type")
	d2.session.cancel()
	await frames(2)
	check(got2.is_empty(), "(D) Cancel hands nothing over")
	var got3: Array = []
	var d3 := LibAlignDialog.open(self, {"path": fpath, "grid_type": "hex_h", "record": MapFit.make("hex_h", Vector2(90, 90), Vector2(30, 40))}, func(rec: Dictionary) -> void: got3.append(rec))
	t0 = Time.get_ticks_msec()
	while not d3.is_ready_to_align() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	d3._on_grid_type("iso")
	check(str(d3.doc["grid"]["type"]) == "iso" and MapGeo.grid_type(d3.session.grid) == "iso", "(D) the bar's grid type switches the dialog grid")
	d3.session.done()
	await frames(2)
	check(got3.size() == 1 and MapFit.type_of(got3[0]) == "iso", "(D) the record has the chosen type")

# ================================================================ (B) detail + defaults

func _test_b_detail_defaults() -> void:
	var it := _item("FL detail", {"w": 1600, "h": 1200})
	var id := str(it["id"])
	var row := LibDetail.grid_row(self, id, false)
	add_child(row)
	var tl := row.find_child("GridTypeInfo", true, false) as Label
	check(tl != null and tl.text == "Grid type: Squares", "(B) detail type line of an unaligned picture")
	check(row.find_child("AlignMap", true, false) is Button, "(B) detail has 'Align map …'")
	row.queue_free()
	MapFit.save(id, MapFit.make("hex_v", Vector2(80, 92), Vector2(3, 4)))
	check(LibDetail.grid_type_text(Library.get_item(id)) == "Grid type: Hex (columns) · aligned · 80 × 92 px", "(B) aligned type line (%s)" % LibDetail.grid_type_text(Library.get_item(id)))
	# set_user_grid keeps the record in sync (x typed, y keeps the aspect, type kept)
	var live := Library.get_item(id)
	LibDetail.set_user_grid(live, 100.0)
	nearv(MapFit.ppc(MapFit.record(live)), Vector2(100, 115), "(B) set_user_grid rescales the record")
	check(MapFit.type_of(MapFit.record(live)) == "hex_v" and str(live["meta"]["grid_type"]) == "hex_v", "(B) set_user_grid keeps the type")
	near(Store.f(live["meta"]["grid_px"]), 100.0, "(B) legacy grid_px synced")
	LibDetail.set_user_grid(live, 0.0)
	check(not MapFit.has_align(live), "(B) an empty size drops the record")
	Library.save_item(live)
	# defaults panel: "Map grid" only for a single map picture
	var panel := LibDefaultsPanel.new()
	panel.setup([id])
	add_child(panel)
	check(panel.find_child("MapGridType", true, false) is OptionButton, "(B) defaults: Map grid section for a map picture")
	panel.set_grid_record(MapFit.make("iso", Vector2(120, 70), Vector2(9, 9), false))
	var gr := panel.grid_record()
	check(MapFit.type_of(gr) == "iso", "(B) defaults: the Align result fills the section")
	panel.apply_grid()
	check(bool(panel.grid_update.get("changed", false)), "(B) defaults Save: grid_update.changed")
	nearv(MapFit.ppc(MapFit.record(Library.get_item(id))), Vector2(120, 70), "(B) defaults Save writes the record")
	panel.queue_free()
	var panel2 := LibDefaultsPanel.new()
	panel2.setup([id])
	add_child(panel2)
	(panel2.find_child("MapGridY", true, false) as SpinBox).value = 60.0
	panel2.apply_grid()
	nearv(MapFit.ppc(MapFit.record(Library.get_item(id))), Vector2(120, 60), "(B) typed Y cell size saved")
	check(MapFit.type_of(MapFit.record(Library.get_item(id))) == "iso", "(B) typed values keep the type")
	panel2.queue_free()
	var tok := Library.create_item("image", "FL token", {"category": "token", "meta": {"w": 256, "h": 256}})
	var panel3 := LibDefaultsPanel.new()
	panel3.setup([str(tok["id"])])
	add_child(panel3)
	check(panel3.find_child("MapGridType", true, false) == null, "(B) defaults: no Map grid section for a token")
	panel3.queue_free()

# ================================================================ (N) new map

func _test_n_new_map() -> void:
	# legacy: an unaligned square picture with a file grid → as before (square, px 70, crossing), no record written
	var leg := _item("FL legacy", {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_origin": [10.0, 20.0], "grid_source": "file"})
	var p := LibNewMapPanel.new()
	add_child(p)
	check(p.setup(str(leg["id"])), "(N) form for a picture")
	check(p.current_record().is_empty(), "(N) legacy: no record")
	var m := p.create()
	var doc := Library.load_doc(str(m["id"]))
	check(str(doc["grid"]["type"]) == "square" and is_equal_approx(Store.f(doc["grid"]["px"]), 70.0), "(N) legacy grid")
	nearv(Store.v2(doc["grid"]["offset"]), Vector2(10, 20), "(N) legacy crossing")
	check(not MapFit.has_align(Library.get_item(str(leg["id"]))), "(N) legacy: the picture gets no record")
	p.queue_free()
	# grid type chosen in the form → a record of that type, the map gets it
	var hx := _item("FL hex", {"w": 1600, "h": 1200, "grid_px": 80.0, "grid_source": "file"})
	var p2 := LibNewMapPanel.new()
	add_child(p2)
	p2.setup(str(hx["id"]))
	UI.option_select(p2.type_opt, "hex_h")
	p2._on_type()
	var m2 := p2.create()
	var d2 := Library.load_doc(str(m2["id"]))
	check(str(d2["grid"]["type"]) == "hex_h", "(N) the chosen grid type reaches the map (%s)" % str(d2["grid"]["type"]))
	check(MapFit.type_of(MapFit.record(Library.get_item(str(hx["id"])))) == "hex_h" and MapFit.has_align(Library.get_item(str(hx["id"]))), "(N) the picture stores the type")
	p2.queue_free()
	# Align result (iso, per-axis) → wrap_doc with stretch; doc size follows the y cells; the record is saved
	var iso := _item("FL iso", {"w": 1600, "h": 1200})
	var p3 := LibNewMapPanel.new()
	add_child(p3)
	p3.setup(str(iso["id"]))
	p3.set_aligned(MapFit.make("iso", Vector2(80, 46), Vector2(12, 5), false))
	check(str(UI.option_value(p3.type_opt)) == "iso" and is_equal_approx(p3.px.value, 80.0), "(N) the Align result fills the form")
	var m3 := p3.create()
	var d3 := Library.load_doc(str(m3["id"]))
	check(str(d3["grid"]["type"]) == "iso" and is_equal_approx(Store.f(d3["grid"]["px"]), 80.0), "(N) iso map with the record's cells")
	var bg: Dictionary = d3["images"][0]
	near(Store.v2(bg["stretch"]).y, 80.0 / 46.0, "(N) per-axis stretch on the background", 0.0001)
	near(Store.v2(d3["size"]).y, roundf(1200.0 * 80.0 / 46.0), "(N) map height follows the y cells", 1.0)
	nearv(MapFit.ppc(MapFit.record(Library.get_item(str(iso["id"])))), Vector2(80, 46), "(N) the record is saved on the picture")
	p3.queue_free()

# ================================================================ (U) M6 update

func _fog_png(path: String, size: Vector2i, white: Rect2i) -> void:
	var im := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	im.fill(Color.BLACK)
	im.fill_rect(white, Color.WHITE)
	im.save_png(path)


func _white_bounds(path: String) -> Rect2i:
	var im := Image.load_from_file(path)
	var lo := Vector2i(100000, 100000)
	var hi := Vector2i(-1, -1)
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).g > 0.5:
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	return Rect2i(lo, hi - lo + Vector2i.ONE) if hi.x >= 0 else Rect2i()


func _test_u_update() -> void:
	var nat := Vector2(2000, 1600)
	var pic := _item("FL shared", {"w": 2000, "h": 1600})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	# M1: the picture wrapped into a map (background, grid follows it) + a wall + a token on a cell
	var m1 := CampaignOps.create_map_from_asset(Library.get_item(pid), "FL M1")
	var d1 := Library.load_doc(str(m1["id"]))
	var wall := Model.wall("solid")
	wall["points"] = [[100.0, 100.0], [500.0, 100.0]]
	d1["walls"] = [wall]
	var tk := Model.token("T1")
	tk["pos"] = [150.0, 150.0]
	d1["tokens"] = [tk]
	Library.save_doc(str(m1["id"]), d1)
	# M2: another map where the picture is a SECOND picture (not the background)
	var d2 := Model.map("FL M2", 4000, 3000)
	d2["grid"]["px"] = 50.0
	var bgp := _item("FL other bg", {"w": 4000, "h": 3000, "grid_px": 50.0, "grid_source": "file"})
	var b2 := Model.map_image(str(bgp["id"]))
	b2["background"] = true
	var s2 := Model.map_image(pid)
	s2["id"] = "second"
	s2["pos"] = [500.0, 400.0]
	s2["scale"] = 0.5
	d2["images"] = [b2, s2]
	var m2 := Library.create_item("map", "FL M2", {"doc": d2})
	# M3: only an asset-following copy → follows live, not listed
	var d3 := Model.map("FL M3", 3000, 3000)
	var b3 := Model.map_image(str(bgp["id"]))
	b3["background"] = true
	var f3 := Model.map_image(pid)
	f3["asset_ppc"] = 100.0
	d3["images"] = [b3, f3]
	var m3 := Library.create_item("map", "FL M3", {"doc": d3})
	var h3 := FileAccess.get_sha256(Library.doc_path(str(m3["id"])))
	# a scene of M1 with saved play state: a token on a cell
	var sm := _scene("FL scene of M1", str(m1["id"]))
	var smt := Model.token("PT")
	smt["pos"] = [350.0, 250.0]
	Store.write_json(Campaigns.scene_dir(sm).path_join("state.json"), {"map_id": str(m1["id"]), "map": {"tokens": [smt]}})
	# the picture scene: tokens (one on a cell, one off), a scene item, fog, cameras, a pose override of the picture
	var ps := _scene("FL picture scene", pid)
	var dir := Campaigns.scene_dir(ps)
	var on := Model.token("On")
	on["pos"] = [250.0, 350.0]
	var off := Model.token("Off")
	off["pos"] = [333.0, 333.0]
	var st := {"map_id": pid, "map": {"tokens": [on, off]}, "fog_size": [2000.0, 1600.0],
		"tv": {"center": [1000.0, 800.0], "zoom": 0.5}, "gm_view": {"center": [400.0, 400.0], "zoom": 1.0},
		"items": {"version": 1, "list": [{"id": "si", "pos": [600.0, 1000.0], "frame": "prop"}],
			"map_over": {"picture-" + pid: {"kind": "image", "level": "", "pos": [0.0, 0.0], "scale": 1.0, "gm_only": true}}}}
	Store.write_json(dir.path_join("state.json"), st)
	_fog_png(dir.path_join("fog.png"), Vector2i(500, 400), Rect2i(100, 200, 50, 100))   # mask scale 0.25: map (400..600, 800..1200)
	# --- users
	var old := Library.get_item(pid).duplicate(true)
	MapFit.save(pid, MapFit.make("square", Vector2(100, 125), Vector2(10, 0), false))
	var u := LibAlignUpdate.users(pid)
	var mids: Array = (u["maps"] as Array).map(func(e: Dictionary) -> String: return str(e["id"]))
	check(mids.has(str(m1["id"])) and mids.has(str(m2["id"])), "(U) users: both maps with a picture of their own (%s)" % str(mids))
	check(not mids.has(str(m3["id"])), "(U) users: an asset-following copy is not listed")
	check((u["scenes"] as Array).size() == 1 and str(u["scenes"][0]["scene"]["id"]) == str(ps["id"]), "(U) users: the picture scene")
	var m1e: Dictionary = (u["maps"] as Array).filter(func(e: Dictionary) -> bool: return str(e["id"]) == str(m1["id"]))[0]
	check(int(m1e["content"]["walls"]) == 1 and int(m1e["content"]["tokens"]) == 1 and (m1e["scenes"] as Array).size() == 1, "(U) users: M1's content + its scene")
	var q := LibAlignUpdate.question_content(u)
	add_child(q)
	var texts := _texts(q)
	check(texts.contains("Also update the 3 maps/scenes that use this picture?"), "(U) the question names the count")
	check(texts.contains("1 wall") and texts.contains("Walls, lights and other content"), "(U) the question warns about content")
	check(texts.contains("Scenes that show the picture directly") and texts.contains("cannot be undone"), "(U) scenes note + no-undo note")
	q.queue_free()
	check(not LibAlignUpdate.same_record(old, MapFit.record(Library.get_item(pid))), "(U) the record changed")
	# --- apply
	var stats := LibAlignUpdate.apply(pid, old, u)
	check(int(stats["maps"]) == 2 and int(stats["scenes"]) == 1, "(U) apply: 2 maps, 1 scene (%s)" % str(stats))
	# M1: background keeps x, y follows the aspect, the grid follows the picture
	var n1 := Library.load_doc(str(m1["id"]))
	var bg1: Dictionary = MapProps.background(n1)
	nearv(MapProps.factor(bg1), Vector2(1.0, 0.8), "(U) M1 background factor (x kept, y = 100/125)", 0.0001)
	check(str(n1["grid"]["type"]) == "square" and is_equal_approx(Store.f(n1["grid"]["px"]), 100.0), "(U) M1 grid px")
	nearv(Store.v2(n1["grid"]["offset"]), Vector2(10, 0), "(U) M1 grid offset through the record anchor", 0.01)
	nearv(Store.v2(n1["tokens"][0]["pos"]), Vector2(160, 150), "(U) M1 token on a cell → the new cell", 0.01)
	check(var_to_str(n1["walls"][0]["points"]) == var_to_str([[100.0, 100.0], [500.0, 100.0]]), "(U) M1 walls untouched")
	nearv(Store.v2(n1["size"]), Vector2(2000, 1280), "(U) M1 size follows the picture", 0.5)
	nearv(Vector2(Store.f(bg1["ppc"]), Store.f(bg1["ppc_y"])), Vector2(100, 125), "(U) M1 picture carries the record cells")
	# M2: the second picture is on the lattice with the record
	var n2 := Library.load_doc(str(m2["id"]))
	var sec: Dictionary = {}
	for im: Dictionary in n2["images"]:
		if str(im["id"]) == "second":
			sec = im
	nearv(MapProps.factor(sec), Vector2(0.5, 0.4), "(U) M2 second picture factor (50 px cells)", 0.0001)
	var node := MapFit.xform(sec, nat) * MapFit.record_node(MapFit.record(Library.get_item(pid)), nat * 0.5)
	nearv(node, MapGeo.lattice_node(node, n2["grid"]), "(U) M2 record node on a map node", 0.01)
	check(is_equal_approx(Store.f(n2["grid"]["px"]), 50.0), "(U) M2 grid untouched")
	check(FileAccess.get_sha256(Library.doc_path(str(m3["id"]))) == h3, "(U) M3 (follows by itself) not written")
	# the scene of M1: its saved token on a cell → the new cell
	var smst: Dictionary = Store.read_json(Campaigns.scene_dir(sm).path_join("state.json"), {})
	nearv(Store.v2(smst["map"]["tokens"][0]["pos"]), Vector2(360, 250), "(U) the map's scene token snapped", 0.01)
	# the picture scene: T = y × 0.8, tokens / items / cameras / fog follow, the pose override goes, gm_only stays
	var pst: Dictionary = Store.read_json(dir.path_join("state.json"), {})
	var toks: Array = pst["map"]["tokens"]
	nearv(Store.v2(toks[0]["pos"]), Vector2(260, 250), "(U) picture scene: the token on a cell moved + snapped", 0.01)
	nearv(Store.v2(toks[1]["pos"]), Vector2(333, 266.4), "(U) picture scene: the free token moved with the picture", 0.01)
	nearv(Store.v2(pst["items"]["list"][0]["pos"]), Vector2(600, 800), "(U) picture scene: scene item moved", 0.01)
	nearv(Store.v2(pst["tv"]["center"]), Vector2(1000, 640), "(U) picture scene: TV centre moved", 0.01)
	var ov: Dictionary = pst["items"]["map_over"].get("picture-" + pid, {})
	check(not ov.has("pos") and not ov.has("scale") and bool(ov.get("gm_only", false)), "(U) picture scene: pose override dropped, visibility kept (%s)" % str(ov))
	nearv(Store.v2(pst["fog_size"]), Vector2(2000, 1280), "(U) picture scene: fog_size = the new map size")
	var wb := _white_bounds(dir.path_join("fog.png"))
	check(absi(wb.position.x - 100) <= 1 and absi(wb.position.y - 160) <= 1 and absi(wb.size.y - 80) <= 2, "(U) picture scene: explored fog moved with the picture (%s)" % str(wb))
	# the wrapped doc now has the new grid (Play reads it live)
	var wd := LibAlignUpdate.wrapped_doc(Library.get_item(pid))
	nearv(Store.v2(wd["size"]), Vector2(2000, 1280), "(U) the wrapped doc follows the record", 0.5)


func _texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	for c in node.get_children():
		out += _texts(c)
	return out


## A RUNNING picture scene: saved, migrated, started again (the live tokens are where the file says).
func _test_u_running() -> void:
	var pic := _item("FL running", {"w": 1000, "h": 800})
	var pid := str(pic["id"])
	MapFit.save(pid, MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	var ps := _scene("FL running scene", pid)
	Play.start_scene(ps)
	await frames(4)
	check(Play.is_running() and Play.has_map(), "(U) the picture scene runs")
	var t := Model.token("Run")
	t["pos"] = [150.0, 450.0]
	Play.add_token(t)
	await frames(2)
	var old := Library.get_item(pid).duplicate(true)
	MapFit.save(pid, MapFit.make("square", Vector2(100, 80), Vector2.ZERO, false))
	var u := LibAlignUpdate.users(pid)
	check((u["scenes"] as Array).size() == 1 and bool(u["scenes"][0]["running"]), "(U) running scene flagged")
	var stats := LibAlignUpdate.apply(pid, old, u)
	await frames(4)
	check(int(stats["scenes"]) == 1 and Play.is_running() and str(Play.active_scene().get("id", "")) == str(ps["id"]), "(U) the scene runs again (%s)" % str(stats))
	var live := Play.find_token(str(t["id"]))
	nearv(Store.v2(live.get("pos", [0, 0])), Vector2(150, 550), "(U) the live token moved with the picture (y × 1.25, snapped)", 0.01)
	nearv(Play.get_view().get_map_size(), Vector2(1000, 1000), "(U) the live map has the new size", 0.5)
	Play.stop()
	await frames(2)

# ================================================================ (V) UVTT + Replace

func _test_v_uvtt_replace() -> void:
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(64, 64), Vector2.ZERO, Vector2i(640, 512), true)
	var b64 := Marshalls.raw_to_base64(im.save_png_to_buffer())
	var vtt := {"format": 0.3, "resolution": {"map_origin": {"x": 0, "y": 0}, "map_size": {"x": 10, "y": 8}, "pixels_per_grid": 64},
		"line_of_sight": [], "portals": [], "lights": [], "image": b64}
	var p := _tmp.path_join("Cave.dd2vtt")
	Store.write_json(p, vtt)
	var map_item := Library.import_file(p)
	check(str(map_item.get("kind", "")) == "map", "(V) UVTT import gives a map")
	var img_id := str((map_item.get("meta", {}) as Dictionary).get("thumb_asset", ""))
	var it := Library.get_item(img_id)
	check(MapFit.has_align(it), "(V) the UVTT picture has a record")
	var rec := MapFit.record(it)
	nearv(MapFit.ppc(rec), Vector2(64, 64), "(V) UVTT record cells")
	check(str(rec["source"]) == "import" and str(it["meta"]["grid_source"]) == "file", "(V) UVTT record source import / grid_source file")
	# Replace image: the new picture's record places it on the map grid (near the old middle)
	var a := _item("FL rep A", {"w": 1000, "h": 1000, "grid_px": 100.0, "grid_source": "file"})
	var b := _item("FL rep B", {"w": 1200, "h": 900})
	MapFit.save(str(b["id"]), MapFit.make("square", Vector2(60, 75), Vector2(7, 9), false))
	var grid := Model.grid()
	grid["px"] = 50.0
	grid["offset"] = [5.0, 5.0]
	var d := Model.map_image(str(a["id"]))
	d["pos"] = [100.0, 100.0]
	d["scale"] = 0.5
	LibReplace.apply_image(d, str(b["id"]), LibReplace.FOOTPRINT, 50.0, Vector2(1000, 1000), Vector2(1200, 900), grid)
	var nat := Vector2(1200, 900)
	nearv(MapProps.factor(d), Vector2(50.0 / 60.0, 50.0 / 75.0), "(V) Replace: the record's cells win", 0.0001)
	var brec := MapFit.record(Library.get_item(str(b["id"])))
	var node := MapFit.xform(d, nat) * MapFit.record_node(brec, nat * 0.5)
	nearv(node, MapGeo.lattice_node(node, grid), "(V) Replace: on the lattice", 0.01)
	nearv(MapFit.xform(d, nat) * (nat * 0.5), Vector2(350, 350), "(V) Replace: near the old middle", 50.0)
	var e := Model.map_image(str(a["id"]))
	e["scale"] = 0.5
	LibReplace.apply_image(e, str(b["id"]), LibReplace.KEEP_SCALE, 50.0, Vector2(1000, 1000), Vector2(1200, 900))
	check(not e.has("ppc_y"), "(V) Replace without a grid: legacy (no record applied)")
