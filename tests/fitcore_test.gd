extends Node
## Wave 11 fitcore (step 1 of 6) — the map alignment model + maths (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitcore_test.gd
## (A) record ↔ placed picture round trips at several cell sizes for square / hex_h / hex_v / iso, incl. 90 / 180 / 270°
##     and flips; every record node lands on a map lattice node
## (B) scale_about keeps a picture-local pivot fixed (flip, 90°, 270°)
## (C) normalisation + canonical offsets (equal lattices → equal offsets), bad values
## (D) legacy record derived from the wave-8 grid metadata (file / detected / hex note / meta.grid_type / unknown)
## (E) store / sync of the legacy keys, LibDefaults size resolver, detection never overwrites, set_user_grid keeps the
##     record's aspect / drops it, aspect_lock persisted through a library save
## (F) wrap_doc through the real paths (Play.map_doc_for, CampaignOps.create_map_from_asset; video too) + legacy unchanged
## (G) per-axis stretch survives MapProps.fit ("image" / "grid" / "free") and LibDefaults.follow_image (lattice kept)
## (H) iso lattice: MapGeo cell_of / cell_center / lattice_node / cell_polygon, MapProps.grid_period, MapGrid type index
## (I) MapView: tool layer + masks, grid override (doc.grid untouched), helper grid (forced visible, covers moved pictures)
## (J) old-format fixtures: old maps / library items open unchanged (no new keys stamped), EdOps centre stretch-aware
## (K) fitcore-fix regressions (review of fitcore): MapProps.fit "image" / "grid" keeps hex pictures on the lattice at
##     90 / 180 / 270° and mirrored (every type × quarter × flip); Replace image of an asset-following picture repairs the
##     y factor both ways (aligned ↔ uniform, both size modes; editor dict + Play scene override, map file untouched);
##     follow_image re-snaps after an OFFSET-only record change (stamp asset_align_o; a missing stamp = legacy, unchanged)

var failures := 0
var _checks := 0

const TYPES: Array[String] = ["square", "hex_h", "hex_v", "iso"]


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, tol: float = 0.001) -> void:
	check(absf(a - b) <= tol, "%s (%s vs %s)" % [msg, str(a), str(b)])


func nearv(a: Vector2, b: Vector2, msg: String, tol: float = 0.01) -> void:
	check(a.distance_to(b) <= tol, "%s (%s vs %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_test_a_round_trips()
	_test_b_pivot()
	_test_c_normalize()
	_test_d_legacy()
	_test_e_store()
	_test_f_wrap()
	_test_g_stretch()
	_test_h_iso()
	await _test_i_view()
	await _test_j_old()
	_test_k_fit_hex()
	_test_k_replace()
	_test_k_offset_follow()
	await _test_k_play_replace()
	print("fitcore_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ helpers

func _grid(type: String, px: float, off: Vector2 = Vector2(13, 27)) -> Dictionary:
	var g := Model.grid()
	g["type"] = type
	g["px"] = px
	g["offset"] = [off.x, off.y]
	return g


func _img(rot: float, fh: bool, fv: bool) -> Dictionary:
	var d := Model.map_image("x")
	d["pos"] = [230.0, -50.0]
	d["scale"] = 0.8
	d["rotation"] = rot
	d["flip_h"] = fh
	d["flip_v"] = fv
	return d


## every record node near a few picture points lands on a node of the map grid
func _on_lattice(img: Dictionary, nat: Vector2, rec: Dictionary, grid: Dictionary) -> bool:
	var xf := MapFit.xform(img, nat)
	for f: Vector2 in [Vector2(0.1, 0.1), Vector2(0.9, 0.2), Vector2(0.5, 0.5), Vector2(0.2, 0.85), Vector2(0.95, 0.95)]:
		var m := xf * MapFit.record_node(rec, nat * f)
		if m.distance_to(MapGeo.lattice_node(m, grid)) > 0.02:
			return false
	return true

# ================================================================ (A) round trips

func _test_a_round_trips() -> void:
	var nat := Vector2(1200, 900)
	for t: String in TYPES:
		var rec := MapFit.make(t, Vector2(83.3, 91.7), Vector2(17.3, 41.9), false)
		for g_px: float in [70.0, 100.0, 140.0]:
			for rot: float in [0.0, 90.0, 180.0, 270.0]:
				for flips: Array in [[false, false], [true, false], [false, true], [true, true]]:
					var q := MapProps.quarter(rot)
					var grid := _grid(MapFit.scene_type_for(t, q), g_px)
					var img := _img(rot, flips[0], flips[1])
					var tag := "%s G%d %d° flip %s" % [t, int(g_px), int(rot), str(flips)]
					check(MapFit.place(img, nat, rec, grid), "(A) place " + tag)
					var f := MapProps.factor(img)
					var want := MapFit.factor_for(rec, g_px, q)
					nearv(f, want, "(A) factor " + tag, 0.00001)
					check(_on_lattice(img, nat, rec, grid), "(A) record nodes on the map lattice " + tag)
					var back := MapFit.record_from_image(img, nat, grid, rec)
					check(MapFit.type_of(back) == t, "(A) type back " + tag + " got " + MapFit.type_of(back))
					nearv(MapFit.ppc(back), MapFit.ppc(rec), "(A) ppc back " + tag, 0.001)
					check(MapFit.offset_distance(MapFit.offset(back), MapFit.offset(rec), MapFit.ppc(rec), t) < 0.01,
						"(A) offset back %s (%s vs %s)" % [tag, str(MapFit.offset(back)), str(MapFit.offset(rec))])
					check(bool(back["aspect_lock"]) == false, "(A) aspect_lock from base " + tag)
	# a mismatching grid type / a free angle / no grid: refused with the reason
	var r2 := MapFit.make("hex_h", Vector2(80, 80), Vector2.ZERO)
	check(MapFit.why_not(_grid("square", 100), r2) == MapFit.WHY_TYPE, "(A) hex picture on a square map refused")
	check(MapFit.why_not(_grid("hex_v", 100), r2, {"rotation": 90.0}).is_empty(), "(A) hex rows turned 90° fit hex columns")
	check(MapFit.why_not(_grid("hex_h", 100), r2, {"rotation": 30.0}) == MapFit.WHY_ROTATED, "(A) 30° refused")
	check(MapFit.why_not(_grid("none", 100), r2) == MapFit.WHY_NO_GRID, "(A) no grid refused")
	var img2 := _img(30.0, false, false)
	check(not MapFit.place(img2, nat, MapFit.make("square", Vector2(80, 80), Vector2.ZERO), _grid("square", 100)) and Store.f(img2["scale"]) == 0.8, "(A) refused place changes nothing")
	# near_map: the record node nearest the given point lands on the map node nearest it
	var img3 := _img(0.0, false, false)
	var rec3 := MapFit.make("square", Vector2(50, 50), Vector2(10, 10))
	var before3 := MapFit.xform(img3, nat).affine_inverse() * Vector2(512, 300)
	MapFit.place(img3, nat, rec3, _grid("square", 100, Vector2.ZERO), Vector2(512, 300))
	nearv(MapProps.factor(img3), Vector2(2, 2), "(A) factor 100/50")
	var node3 := MapFit.xform(img3, nat) * MapFit.record_node(rec3, before3)
	check(node3.distance_to(Vector2(512, 300)) < 100.0 and node3.distance_to(MapGeo.lattice_node(node3, _grid("square", 100, Vector2.ZERO))) < 0.01, "(A) near_map: the node near the point lands on the map node (%s)" % str(node3))

# ================================================================ (B) pivot

func _test_b_pivot() -> void:
	var nat := Vector2(1000, 600)
	for rot: float in [0.0, 90.0, 270.0, 37.0]:
		for flips: Array in [[false, false], [true, false], [false, true], [true, true]]:
			var img := _img(rot, flips[0], flips[1])
			var pivot := Vector2(321.5, 77.25)
			var before := MapFit.xform(img, nat) * pivot
			MapFit.scale_about(img, nat, pivot, Vector2(1.7, 0.6))
			var after := MapFit.xform(img, nat) * pivot
			nearv(after, before, "(B) pivot fixed at %d° flip %s" % [int(rot), str(flips)], 0.001)
			nearv(MapProps.factor(img), Vector2(1.7, 0.6), "(B) factor set", 0.00001)
			check(absf(Store.f(img["scale"]) - 1.7) < 0.00001 and absf(Store.v2(img["stretch"]).y - 0.6 / 1.7) < 0.00001 and Store.v2(img["stretch"]).x == 1.0, "(B) scale + stretch form")
	# MapFit.xform == the MapImage node transform (flips included)
	var mi := MapImage.new()
	add_child(mi)
	var d := _img(90.0, true, false)
	d["asset_id"] = ""
	mi.setup(d)
	var nat2 := mi.get_size()
	var p := Vector2(123, 45)
	nearv(mi.get_transform() * p, MapFit.xform(d, nat2) * p, "(B) xform = MapImage node transform (flip_h, 90°)", 0.001)
	mi.queue_free()

# ================================================================ (C) normalize

func _test_c_normalize() -> void:
	var r := MapFit.normalized({"grid_type": "weird", "scale_x": -3, "offset_x": 250.0, "offset_y": -10.0, "extra": 1})
	check(r["grid_type"] == "square" and float(r["scale_x"]) == 1.0 and float(r["scale_y"]) == 1.0, "(C) bad type / scale → square, 1")
	check(not r.has("extra") and int(r["version"]) == MapFit.VERSION and bool(r["aspect_lock"]) and r["source"] == "user", "(C) only record keys + defaults")
	nearv(MapFit.offset(r), Vector2(50, 90), "(C) offset wrapped into one cell (ppc 100)")
	check(Store.f(MapFit.normalized({"scale_x": 1e9})["scale_x"]) <= MapFit.REF_PX / MapFit.MIN_PPC, "(C) scale clamped")
	check(Store.f(MapFit.normalized({"scale_x": 0.8})["scale_y"]) == 0.8, "(C) a missing scale_y = scale_x")
	# equal lattices → equal canonical offsets (hex / iso half shifts folded in)
	for t: String in TYPES:
		var p := Vector2(80, 96)
		var gen_half := {"square": Vector2(80, 0), "hex_h": Vector2(40, MapGeo.HEX_H * 96), "hex_v": Vector2(MapGeo.HEX_H * 80, 48), "iso": Vector2(40, 0.25 * 96)}
		var o := Vector2(11.5, 7.25)
		var a := MapFit.canonical_offset(o, p, t)
		var b := MapFit.canonical_offset(o + (gen_half[t] as Vector2) * 3.0 + MapProps.grid_period(1.0, t) * p * -2.0, p, t)
		nearv(a, b, "(C) canonical offset of the same lattice (%s)" % t, 0.001)
		check(MapFit.offset_distance(o, o + (gen_half[t] as Vector2), p, t) < 0.001, "(C) offset_distance 0 for a lattice shift (%s)" % t)
		check(MapFit.offset_distance(o, o + Vector2(5, 3), p, t) > 1.0, "(C) offset_distance > 0 for another lattice (%s)" % t)

# ================================================================ (D) legacy

func _item(name: String, meta: Dictionary, kind: String = "image") -> Dictionary:
	return Library.create_item(kind, name, {"category": "map_image", "meta": meta})


func _test_d_legacy() -> void:
	var fil := _item("FC legacy file", {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_origin": [150.0, 15.0], "grid_source": "file"})
	var r := MapFit.record(fil)
	check(not MapFit.has_align(fil) and r["state"] == "file" and r["source"] == "legacy" and MapFit.type_of(r) == "square", "(D) legacy record from a file grid")
	nearv(MapFit.ppc(r), Vector2(70, 70), "(D) ppc 70 both axes")
	nearv(MapFit.offset(r), Vector2(10, 15), "(D) crossing wrapped 150/15 → 10/15")
	var hexp := _item("FC legacy hex", {"w": 1600, "h": 1100, "grid_px": 90.0, "grid_source": "detected", "grid_confidence": 0.3, "grid_note": "hex_h", "grid_origin": [20.5, 10.0]})
	check(MapFit.type_of(MapFit.record(hexp)) == "hex_h" and MapFit.record(hexp)["state"] == "estimated", "(D) hex note → hex_h (estimated)")
	var iso := _item("FC legacy iso type", {"w": 1000, "h": 800, "grid_px": 64.0, "grid_source": "user", "grid_type": "iso"})
	check(MapFit.type_of(MapFit.record(iso)) == "iso" and MapProps.item_grid_type(iso) == "iso" and MapProps.item_hex_type(iso).is_empty(), "(D) meta.grid_type iso")
	var none := _item("FC legacy none", {"w": 1000, "h": 800})
	check(MapFit.record(none).is_empty() and MapProps.item_grid_type(none) == "square", "(D) unknown grid → no record")
	var cols := _item("FC legacy cols", {"w": 1400, "h": 700, "cols": 20})
	near(MapFit.ppc(MapFit.record(cols)).x, 70.0, "(D) width ÷ cols")
	# a hex type set explicitly wins over the note
	var hx2 := _item("FC explicit hex_v", {"w": 1000, "h": 800, "grid_px": 60.0, "grid_source": "user", "grid_type": "hex_v", "grid_note": "hex_h"})
	check(MapProps.item_hex_type(hx2) == "hex_v", "(D) explicit grid_type wins over the detector note")

# ================================================================ (E) store / sync / detection

func _test_e_store() -> void:
	var it := _item("FC store", {"w": 2000, "h": 1500, "grid_px": 70.0, "grid_source": "detected", "grid_confidence": 0.5, "grid_note": "tiles", "grid_detect_v": LibGridDetect.VERSION})
	it["defaults"] = {"scale_mode": "dpi", "dpi": 50.0}
	var id := str(it["id"])
	var rec := MapFit.make("iso", Vector2(80, 92.376), Vector2(33, 21), false)
	check(MapFit.save(id, rec), "(E) save")
	var live := Library.get_item(id)
	var meta: Dictionary = live["meta"]
	check(MapFit.has_align(live) and meta["align"]["grid_type"] == "iso" and bool(meta["align"]["aspect_lock"]) == false, "(E) record stored, aspect_lock false persisted")
	near(Store.f(meta["grid_px"]), 80.0, "(E) legacy grid_px = ppc.x", 0.001)
	check(meta["grid_source"] == "user" and meta["grid_type"] == "iso" and not meta.has("grid_note") and not meta.has("grid_confidence") and not meta.has("grid_guess"), "(E) legacy keys synced, unsure markers gone")
	nearv(Store.v2(meta["grid_origin"]), MapFit.offset(MapFit.record(live)), "(E) grid_origin = offset", 0.002)
	check(MapProps.grid_status(live)["state"] == "file" and is_equal_approx(MapProps.item_ppc(live), 80.0), "(E) old readers: known 80 px")
	check(str(LibDefaults.of(live)["scale_mode"]) == "auto", "(E) an explicit size mode went back to auto (the alignment is the size)")
	near(LibDefaults.ppc_for(live), 80.0, "(E) size resolver = the record's x cells", 0.0001)
	near(LibDefaults.aspect_for(live), 92.376 / 80.0, "(E) aspect_for", 0.0001)
	near(MapProps.image_ppc_y({}, live), 92.376, "(E) image_ppc_y from the record", 0.001)
	# a saved + re-read index keeps it (Library reload from disk)
	Library.save_item(live)
	var again := Library.get_item(id)
	check(MapFit.normalized(MapFit.raw(again)).hash() == MapFit.normalized(MapFit.raw(live)).hash(), "(E) record survives a save")
	# detection never overwrites
	check(not Library.needs_grid_detection(id), "(E) no detection wanted for an aligned picture")
	var copy := live.duplicate(true)
	Library.apply_grid_detection(copy, {"ok": true, "px": 55.0, "origin": Vector2(3, 4), "confidence": 0.99, "note": ""})
	check(Store.f(copy["meta"]["grid_px"]) == Store.f(meta["grid_px"]) and copy["meta"]["grid_source"] == "user" and copy["meta"]["grid_type"] == "iso", "(E) a detection result does not touch an aligned picture")
	# detection writes a reliable grid_type on unaligned pictures
	var plain := {"meta": {"w": 1000, "h": 800}}
	Library.apply_grid_detection(plain, {"ok": true, "px": 64.0, "origin": Vector2(5, 6), "confidence": 0.3, "note": "hex_v"})
	check(plain["meta"].get("grid_type", "") == "hex_v", "(E) detection: a recognised hex sets meta.grid_type")
	Library.apply_grid_detection(plain, {"ok": true, "px": 64.0, "origin": Vector2(5, 6), "confidence": 0.99, "note": ""})
	check(plain["meta"].get("grid_type", "") == "square", "(E) detection: a confident square sets meta.grid_type square")
	# set_user_grid: a typed size rescales the record (aspect + offset kept); 0 drops it
	var off0 := MapFit.offset(MapFit.record(live))
	LibDetail.set_user_grid(live, 100.0)
	var r2 := MapFit.record(live)
	nearv(MapFit.ppc(r2), Vector2(100, 100 * 92.376 / 80.0), "(E) set_user_grid keeps the aspect", 0.01)
	check(MapFit.offset_distance(MapFit.offset(r2), off0, MapFit.ppc(r2), "iso") < 0.01 or MapFit.offset(r2).distance_to(MapFit.canonical_offset(off0, MapFit.ppc(r2), "iso")) < 0.01, "(E) offset kept")
	check(bool(r2["aspect_lock"]) == false and MapFit.type_of(r2) == "iso" and is_equal_approx(Store.f(live["meta"]["grid_px"]), 100.0), "(E) type / lock kept, grid_px synced")
	LibDetail.set_user_grid(live, 0.0)
	check(not MapFit.has_align(live) and not live["meta"].has("grid_px") and not live["meta"].has("grid_type"), "(E) 0 = automatic again: record dropped")
	# a recognised hex keeps its type when the user confirms the size (correction b of the analysis)
	var hx := _item("FC hex confirm", {"w": 1600, "h": 1100, "grid_px": 90.0, "grid_source": "detected", "grid_confidence": 0.3, "grid_note": "hex_h"})
	LibDetail.set_user_grid(hx, 92.0)
	check(MapProps.item_hex_type(hx) == "hex_h" and MapProps.grid_status(hx)["state"] == "file", "(E) hex type survives set_user_grid")
	# MapFit.save refuses non-pictures
	var snd := Library.create_item("sound", "FC sound", {})
	check(not MapFit.save(str(snd["id"]), rec), "(E) no record on a sound")

# ================================================================ (F) wrap_doc

func _test_f_wrap() -> void:
	var it := _item("FC wrap", {"w": 1600, "h": 1200})
	var rec := MapFit.make("hex_v", Vector2(80, 96), Vector2(21, 9))
	MapFit.save(str(it["id"]), rec)
	var doc := Play.map_doc_for(str(it["id"]))
	check(not doc.is_empty() and doc["grid"]["type"] == "hex_v" and is_equal_approx(Store.f(doc["grid"]["px"]), 80.0) and bool(doc["grid"]["visible"]), "(F) Play wrap: hex_v grid of 80 px, visible")
	var img: Dictionary = doc["images"][0]
	check(str(img["id"]) == "picture-" + str(it["id"]), "(F) Play wrap: stable image id")
	nearv(Store.v2(img["stretch"]), Vector2(1, 80.0 / 96.0), "(F) Play wrap: y cells stretched to x", 0.0001)
	near(Store.f(img["ppc"]), 80.0, "(F) image ppc")
	near(Store.f(img["ppc_y"]), 96.0, "(F) image ppc_y")
	nearv(Store.v2(doc["size"]), Vector2(1600, roundf(1200 * 80.0 / 96.0)), "(F) doc size h scaled", 0.5)
	check(_on_lattice(img, Vector2(1600, 1200), MapFit.record(Library.get_item(str(it["id"]))), doc["grid"]), "(F) Play wrap: the picture's lattice = the map lattice")
	check(Play.map_signature(str(it["id"]), Play.map_doc_for(str(it["id"]))) == Play.map_signature(str(it["id"]), Play.map_doc_for(str(it["id"]))), "(F) wrapped signature stable")
	# campaign "map from picture"
	var m := CampaignOps.create_map_from_asset(Library.get_item(str(it["id"])))
	var md: Dictionary = Library.load_doc(str(m.get("id", "")))
	check(not md.is_empty() and md["grid"]["type"] == "hex_v" and Store.f(md["images"][0].get("ppc_y", 0.0)) == 96.0, "(F) campaign map keeps the alignment in its file")
	# a MapView showing the wrapped doc leaves the grid where the record put it (align_wrapped_grid is legacy only)
	var view := MapView.new()
	add_child(view)
	var off0 := Store.v2(doc["grid"]["offset"])
	view.set_map(doc)
	nearv(Store.v2(view.get_grid()["offset"]), off0, "(F) MapView keeps the record's offset")
	view.queue_free()
	# video maps
	var vid := _item("FC video", {"w": 1920, "h": 1080}, "video")
	MapFit.save(str(vid["id"]), MapFit.make("square", Vector2(96, 96), Vector2(12, 30)))
	var vd := Play.map_doc_for(str(vid["id"]))
	check(vd["grid"]["type"] == "square" and is_equal_approx(Store.f(vd["grid"]["px"]), 96.0), "(F) video map wraps with its record")
	nearv(Store.v2(vd["grid"]["offset"]), Vector2(12, 30), "(F) video map offset")
	# legacy (no record): unchanged behaviour
	var leg := _item("FC wrap legacy", {"w": 1500, "h": 1100, "grid_px": 100.0, "grid_origin": [30.0, 40.0], "grid_source": "detected", "grid_confidence": 0.95, "grid_detect_v": LibGridDetect.VERSION})
	var ld := Play.map_doc_for(str(leg["id"]))
	check(Store.v2(ld["grid"]["offset"]) == Vector2.ZERO and not ld["images"][0].has("ppc_y") and ld["grid"]["type"] == "square", "(F) legacy picture: Play wrap unchanged")
	check(not MapFit.wrap_doc(Model.map(), leg, Model.map_image(str(leg["id"]))), "(F) wrap_doc refuses a legacy item")

# ================================================================ (G) stretch survives fit / follow

func _test_g_stretch() -> void:
	var doc := Model.map("G", 4000, 3000)
	doc["grid"]["px"] = 100.0
	doc["grid"]["offset"] = [10.0, 20.0]
	var nat := Vector2(2000, 1500)
	var img := Model.map_image("x")
	img["ppc"] = 80.0
	img["ppc_y"] = 100.0
	img["grid_origin"] = [15.0, 25.0]
	var r := MapProps.fit(doc, img, nat, "image", 80.0)
	nearv(Store.v2(r["image"]["stretch"]), Vector2(1.0, 0.8), "(G) image fit: own ppc_y → stretch", 0.00001)
	near(Store.f(r["image"]["scale"]), 1.25, "(G) image fit: scale = 100 / 80")
	var placed := img.duplicate(true)
	for k: String in r["image"]:
		placed[k] = r["image"][k]
	var o := MapFit.xform(placed, nat) * Vector2(15, 25)
	nearv(o, MapGeo.lattice_node(o, doc["grid"]), "(G) image fit: the picture's crossing on a map crossing", 0.02)
	var r2 := MapProps.fit(doc, img, nat, "grid", 80.0)
	nearv(Store.v2(r2["image"]["stretch"]), Vector2(1.0, 0.8), "(G) grid fit keeps the per-axis cells", 0.00001)
	near(Store.f(r2["grid"]["px"]), 80.0 * Store.f(r2["image"]["scale"]), "(G) grid fit: px = ppc × scale")
	img["stretch"] = [1.0, 0.8]
	var r3 := MapProps.fit(doc, img, nat, "free", 80.0)
	nearv(Store.v2(r3["image"]["stretch"]), Vector2(1.0, 0.8), "(G) free keeps the stretch", 0.00001)
	# uniform pictures: exactly as before
	var u := Model.map_image("x")
	var ru := MapProps.fit(doc, u, nat, "image", 80.0)
	check(Store.v2(ru["image"]["stretch"]) == Vector2.ONE, "(G) uniform fit: stretch stays [1, 1]")
	# an explicit ppc_y argument (the library record of a picture without own ppc)
	var r4 := MapProps.fit(doc, Model.map_image("x"), nat, "image", 80.0, 96.0)
	nearv(Store.v2(r4["image"]["stretch"]), Vector2(1.0, 80.0 / 96.0), "(G) ppc_y argument", 0.00001)
	# follow_image per axis, lattice phase kept
	var it := _item("FC follow", {"w": 2000, "h": 1500})
	var id := str(it["id"])
	MapFit.save(id, MapFit.make("square", Vector2(70, 84), Vector2(20, 30)))
	var grid := _grid("square", 100, Vector2(0, 0))
	var d := Model.map_image(id)
	d["pos"] = [300.0, 200.0]
	check(MapFit.place(d, nat, MapFit.record(Library.get_item(id)), grid), "(G) follow: placed")
	d["asset_ppc"] = 70.0
	d["asset_ppc_y"] = 84.0
	check(not LibDefaults.follow_image(d, grid), "(G) follow: nothing to do while the record is unchanged")
	MapFit.save(id, MapFit.make("square", Vector2(60, 66), Vector2(20, 30)))
	check(LibDefaults.follow_image(d, grid), "(G) follow: the record changed")
	nearv(MapProps.factor(d), Vector2(100.0 / 60.0, 100.0 / 66.0), "(G) follow: per-axis factor", 0.0001)
	near(Store.f(d["asset_ppc_y"]), 66.0, "(G) follow: asset_ppc_y updated")
	check(_on_lattice(d, nat, MapFit.record(Library.get_item(id)), grid), "(G) follow: still on the map lattice (lattice phase kept)")
	# a legacy instance (no asset_ppc_y) of a picture that gets a non-square record: y follows too, key added
	var d2 := Model.map_image(id)
	d2["asset_ppc"] = 60.0
	check(LibDefaults.follow_image(d2) and is_equal_approx(Store.f(d2["asset_ppc_y"]), 66.0), "(G) legacy instance: y follows, asset_ppc_y added")
	# MapImage draws the per-axis factor
	var mi := MapImage.new()
	add_child(mi)
	mi.setup(d)
	nearv(mi.scale.abs(), MapProps.factor(d), "(G) MapImage node scale = factor", 0.00001)
	mi.queue_free()

# ================================================================ (H) iso lattice

func _test_h_iso() -> void:
	var g := _grid("iso", 80, Vector2(10, 6))
	for c: Vector2i in [Vector2i(0, 0), Vector2i(3, -2), Vector2i(-5, 7)]:
		var cc := MapGeo.cell_center(c, g)
		check(MapGeo.cell_of(cc, g) == c, "(H) iso cell_of(cell_center) %s" % str(c))
		var poly := MapGeo.cell_polygon(c, g)
		check(poly.size() == 4 and Geometry2D.is_point_in_polygon(cc, poly), "(H) iso diamond contains its centre")
		near(poly[1].x - poly[3].x, 80.0, "(H) diamond width = cell px")
		near(poly[2].y - poly[0].y, 40.0, "(H) diamond height = half the width")
		for v in poly:
			nearv(MapGeo.lattice_node(v + Vector2(3, -2), g), v, "(H) lattice_node snaps to the vertex", 0.001)
	nearv(MapGeo.lattice_node(Vector2(10, 6), g), Vector2(10, 6), "(H) the offset is a node")
	nearv(MapGeo.lattice_node(Vector2(10 + 40, 6 + 20), g), Vector2(50, 26), "(H) the half-shifted node")
	nearv(MapProps.grid_period(80, "iso"), Vector2(80, 40), "(H) iso period")
	near(MapGeo.measure(MapGeo.cell_center(Vector2i(0, 0), g), MapGeo.cell_center(Vector2i(3, 1), g), g)["cells"], 3.0, "(H) iso measure counts diamond steps")
	check(MapGrid.type_index("iso") == 3 and MapGrid.type_index("hex_v") == 2 and MapGrid.type_index("weird") == 0, "(H) shader type index (unknown → square)")
	var mg := MapGrid.new()
	mg.setup(g, Vector2(1000, 800))
	check(mg.visible and int((mg.material as ShaderMaterial).get_shader_parameter("grid_type")) == 3, "(H) MapGrid iso")
	var gn := g.duplicate()
	gn["type"] = "none"
	mg.setup(gn, Vector2(1000, 800))
	check(not mg.visible, "(H) none = hidden")
	gn["type"] = "weird"
	mg.setup(gn, Vector2(1000, 800))
	check(mg.visible and int((mg.material as ShaderMaterial).get_shader_parameter("grid_type")) == 0, "(H) unknown type draws squares")
	mg.free()
	# square / hex lattice nodes
	var sq := _grid("square", 50, Vector2(5, 5))
	nearv(MapGeo.lattice_node(Vector2(31, 79), sq), Vector2(55, 55), "(H) square crossing")
	var hx := _grid("hex_h", 60, Vector2.ZERO)
	nearv(MapGeo.lattice_node(Vector2(31, 36), hx), MapGeo.cell_center(Vector2i(0, 0), hx), "(H) hex centre")
	check(MapGeo.cell_polygon(Vector2i(0, 0), hx).size() == 6 and MapGeo.cell_polygon(Vector2i(0, 0), sq).size() == 4, "(H) cell polygons")

# ================================================================ (I) MapView

func _test_i_view() -> void:
	var view := MapView.new()
	add_child(view)
	view.size = Vector2(800, 600)
	await frames(1)
	check(view.get_map_viewport().canvas_cull_mask == MapView.GM_VIEW_MASK, "(I) GM view mask includes the tool layer")
	check(view.tool_overlay.visibility_layer == MapView.LAYER_TOOL and view.tool_overlay.get_parent() == view.overlay, "(I) tool overlay on LAYER_TOOL under the GM overlay")
	check((MapView.PLAYER_MASK & MapView.LAYER_TOOL) == 0 and (MapView.LOUPE_MASK & MapView.LAYER_TOOL) == 0, "(I) TV and loupe masks exclude the tool layer")
	view.set_player_preview(true)
	check(view.is_player_preview() and view.get_map_viewport().canvas_cull_mask == MapView.PLAYER_MASK, "(I) player preview")
	view.set_player_preview(false)
	check(not view.is_player_preview() and view.get_map_viewport().canvas_cull_mask == MapView.GM_VIEW_MASK, "(I) back to the GM view mask")
	var doc := Model.map("I", 1000, 800)
	doc["grid"]["type"] = "iso"
	var bg := Model.map_image("")
	bg["pos"] = [1500.0, 1200.0]   # moved far past the map edge
	bg["scale"] = 2.0
	bg["stretch"] = [1.0, 0.5]     # per-axis: hit test / bounds follow the node transform
	(doc["images"] as Array).append(bg)
	view.set_map(doc)
	await frames(1)
	var grid_before: Dictionary = doc["grid"].duplicate(true)
	var ol := view.item_outline("image", str(bg["id"]))
	var nat := (view.get_item_node("image", str(bg["id"])) as MapImage).get_size()
	check(ol.size() == 4 and ol[2].distance_to(Vector2(1500, 1200) + nat * Vector2(2.0, 1.0)) < 0.01, "(I) per-axis picture: outline (hit test) %s" % str(ol))
	var node := view.get_item_node("image", str(bg["id"])) as MapImage
	check(node.contains(Vector2(1500, 1200) + nat * Vector2(1.9, 0.95)) and not node.contains(Vector2(1500, 1200) + nat * Vector2(1.9, 1.05)), "(I) MapImage.contains follows the per-axis factor")
	# grid override (Play): drawing only
	view.set_grid_override({"visible": false})
	check(not view.get_grid_node().visible and bool(doc["grid"]["visible"]), "(I) override hides the grid, doc.grid untouched")
	view.set_grid_override({"tv_visible": false})
	check(view.get_grid_node().visible and view.get_grid_node().visibility_layer == MapView.LAYER_GM, "(I) override: GM-only grid")
	check(doc["grid"] == grid_before, "(I) doc.grid never written by the override")
	view.update_grid()
	check(view.get_grid_node().visibility_layer == MapView.LAYER_GM, "(I) override survives update_grid")
	view.set_grid_override({})
	check(view.get_grid_node().visible and view.get_grid_node().visibility_layer == MapView.LAYER_ALL, "(I) override cleared")
	# helper grid: forced visible while the map grid is hidden, GM only, covers the moved picture
	doc["grid"]["visible"] = false
	view.update_grid()
	view.set_grid_helper(true)
	var h := view.get_grid_helper()
	check(h != null and h.visible and h.helper and h.visibility_layer == MapView.LAYER_GM, "(I) helper grid visible on the GM layer though the grid is hidden")
	check(h.get_parent() == view.overlay, "(I) helper under the GM overlay (never on the TV)")
	var img_node := view.get_item_node("image", str(bg["id"])) as MapImage
	check(img_node != null and h.get_rect_px().encloses(img_node.get_bounds()), "(I) helper covers a picture past the map edge (%s / %s)" % [str(h.get_rect_px()), str(img_node.get_bounds() if img_node != null else Rect2())])
	check(int((h.material as ShaderMaterial).get_shader_parameter("grid_type")) == 3 and float((h.material as ShaderMaterial).get_shader_parameter("screen_width")) > 0.0, "(I) helper: iso, hairline")
	view.refresh_grid_helper(Rect2(-3000, -100, 100, 100))
	check(h.get_rect_px().has_point(Vector2(-2990, -50)), "(I) refresh_grid_helper covers an extra rect")
	view.set_grid_helper(true, {"in_loupe": false})
	check(view.get_grid_helper().visibility_layer == MapView.LAYER_TOOL, "(I) helper on the tool layer (not in the loupe)")
	# with a visible map grid: the TV keeps it, the GM view does not draw it twice
	doc["grid"]["visible"] = true
	view.update_grid()
	check(view.get_grid_node().visible and view.get_grid_node().visibility_layer == MapView.LAYER_PLAYER, "(I) map grid: players-only while the helper is on")
	view.set_grid_helper(false)
	check(not view.get_grid_helper().visible and view.get_grid_node().visibility_layer == MapView.LAYER_ALL, "(I) helper off: map grid back for everyone")
	check(doc["grid"]["visible"] == true and doc["grid"]["type"] == "iso", "(I) helper never writes doc.grid")
	view.queue_free()
	await frames(1)

# ================================================================ (J) old formats

func _test_j_old() -> void:
	# an old map (wave 9 shape: no ppc_y / asset_ppc_y anywhere) opens unchanged
	var old := {"version": 1, "name": "Old", "size": [2000, 1500], "grid": {"type": "square", "px": 70.0, "offset": [0, 0]},
		"images": [{"id": "im1", "asset_id": "", "layer": "ground", "pos": [0, 0], "scale": 1.0, "rotation": 0.0, "asset_ppc": 0.0}]}
	var view := MapView.new()
	add_child(view)
	view.set_map(old)
	await frames(1)
	var im: Dictionary = old["images"][0]
	check(not im.has("ppc_y") and not im.has("asset_ppc_y"), "(J) no per-axis keys stamped into an old map")
	check(Store.v2(im["stretch"]) == Vector2.ONE and str(old["grid"]["type"]) == "square", "(J) old map: stretch [1, 1], square grid")
	check(not Model.map_image().has("ppc_y") and not Model.map_image().has("asset_ppc_y") and Model.grid()["type"] == "square", "(J) Model has no per-axis defaults")
	view.queue_free()
	# an old library item: no record, nothing written by reading
	var it := _item("FC old item", {"w": 1400, "h": 1050, "grid_px": 70.0, "grid_source": "file"})
	var before: Dictionary = it["meta"].duplicate(true)
	MapFit.record(it)
	MapProps.item_grid_type(it)
	LibDefaults.ppc_for(it)
	check(it["meta"] == before and not MapFit.has_align(it), "(J) reading never stores a record")
	# EdOps centre is stretch-aware (per-axis pictures keep their middle when turned / scaled)
	var d := Model.map_image("x")
	d["pos"] = [100.0, 50.0]
	d["scale"] = 2.0
	d["stretch"] = [1.0, 0.5]
	var size := Vector2(400, 300)
	nearv(EdOps.image_center(d, size), MapFit.xform(d, size) * (size * 0.5), "(J) EdOps.image_center with stretch")
	var c := EdOps.image_center(d, size)
	EdOps.rotate_item("image", d, c, 90.0, size)
	nearv(EdOps.image_center(d, size), c, "(J) rotating about the centre keeps it (stretch)", 0.02)

# ================================================================ (K) fitcore-fix regressions

## Worst distance (map px / picture px) between the record's lattice and the map lattice, both directions: record nodes
## at a spread of picture points must be map nodes, and map nodes mapped back must be record nodes (density + phase).
func _lattice_err(img: Dictionary, nat: Vector2, rec: Dictionary, grid: Dictionary) -> float:
	var xf := MapFit.xform(img, nat)
	var worst := 0.0
	for f: Vector2 in [Vector2(0.1, 0.1), Vector2(0.9, 0.2), Vector2(0.5, 0.5), Vector2(0.2, 0.85), Vector2(0.95, 0.95)]:
		var m := xf * MapFit.record_node(rec, nat * f)
		worst = maxf(worst, m.distance_to(MapGeo.lattice_node(m, grid)))
	var inv := xf.affine_inverse()
	for f: Vector2 in [Vector2(0.3, 0.3), Vector2(0.7, 0.6)]:
		var l := inv * MapGeo.lattice_node(xf * (nat * f), grid)
		worst = maxf(worst, (l - MapFit.record_node(rec, l)).length())
	return worst


## Finding 1: MapProps.fit ("image" / "grid") fits a lattice NODE — hex pictures were half a hex off at 90 / 180 / 270°
## and mirrored (32 of 64 hex cases). An image carrying the record (ppc / ppc_y / grid_origin, as wrap_doc and
## EdMapPanel.set_background write it) on the map grid type it fits at that quarter turn.
func _test_k_fit_hex() -> void:
	var nat := Vector2(1600, 1200)
	var bad: Array[String] = []
	var n := 0
	for t: String in TYPES:
		var rec := MapFit.make(t, Vector2(80, 92), Vector2(17.3, 41.9), false)
		var p := MapFit.ppc(rec)
		for mode: String in ["image", "grid"]:
			for g_px: float in [100.0, 61.7]:
				for rot: float in [0.0, 90.0, 180.0, 270.0]:
					for fl: Array in [[false, false], [true, false], [false, true], [true, true]]:
						var q := MapProps.quarter(rot)
						var doc := Model.map("K", 4000, 3000)
						doc["grid"] = _grid(MapFit.scene_type_for(t, q), g_px, Vector2(13, 27))
						var img := Model.map_image("x")
						img["ppc"] = p.x
						img["ppc_y"] = p.y
						img["grid_origin"] = [MapFit.offset(rec).x, MapFit.offset(rec).y]
						img["pos"] = [123.0, 77.0]
						img["rotation"] = rot
						img["flip_h"] = fl[0]
						img["flip_v"] = fl[1]
						var res := MapProps.fit(doc, img, nat, mode, p.x)
						for k: String in res["image"]:
							img[k] = res["image"][k]
						for k: String in res["grid"]:
							doc["grid"][k] = res["grid"][k]
						n += 1
						var err := _lattice_err(img, nat, rec, doc["grid"])
						if err > 0.05:
							bad.append("%s %s G%s %d%s%s: %.1f" % [mode, t, str(g_px), int(rot), "H" if fl[0] else "", "V" if fl[1] else "", err])
						if mode == "image":
							near(MapProps.factor(img).x * p.x / MapFit.axis_k(t, q).x, g_px, "(K1) image fit: x cells = the map cell %s %d°" % [t, int(rot)], 0.01)
						else:
							near(Store.f(doc["grid"]["px"]), p.x * Store.f(img["scale"]) / MapFit.axis_k(t, q).x, "(K1) grid fit: px = ppc × scale %s %d°" % [t, int(rot)], 0.001)
	check(bad.is_empty(), "(K1) fit image / grid: every type × quarter × flip on the lattice (%d of %d off: %s)" % [bad.size(), n, str(bad.slice(0, 6))])
	# hex at 0° unflipped is unchanged by the fix (the anchor lattice and the node lattice coincide there)
	var doc0 := Model.map("K0", 4000, 3000)
	doc0["grid"] = _grid("hex_h", 100.0, Vector2(13, 27))
	var i0 := Model.map_image("x")
	i0["ppc"] = 80.0
	i0["grid_origin"] = [17.0, 41.0]
	var r0 := MapProps.fit(doc0, i0, nat, "grid", 80.0)
	var anchor := MapFit.xform({"pos": r0["image"]["pos"], "scale": r0["image"]["scale"], "stretch": r0["image"]["stretch"]}, nat) * Vector2(17, 41)
	check(MapFit.offset_distance(Store.v2(r0["grid"]["offset"]), anchor, Vector2(80, 80) * Store.f(r0["image"]["scale"]), "hex_h") < 0.01, "(K1) hex_h 0°: grid offset = the picture's anchor, as before")


## Finding 2: Replace image of an asset-following picture — the y factor follows the NEW asset's aspect (aligned ↔
## uniform, both size modes), asset_ppc_y describes what is drawn, a stale ppc_y goes with ppc = 0, the stamp follows.
func _test_k_replace() -> void:
	var nat := Vector2(1600, 1200)
	var grid := _grid("square", 100.0, Vector2.ZERO)
	var uni := _item("FC K uniform", {"w": 1600, "h": 1200, "grid_px": 100.0, "grid_source": "user"})
	var ani := _item("FC K aligned", {"w": 1600, "h": 1200})
	var uid := str(uni["id"])
	var aid := str(ani["id"])
	MapFit.save(aid, MapFit.make("square", Vector2(80, 96), Vector2(10, 20)))
	near(LibDefaults.ppc_for(Library.get_item(uid)), 100.0, "(K2) uniform picture: 100 px cells")
	for mode: String in [LibReplace.KEEP_SCALE, LibReplace.FOOTPRINT]:
		# uniform → aligned 80 × 96
		var d := Model.map_image(uid)
		d["pos"] = [200.0, 100.0]
		d["asset_ppc"] = 100.0
		var shown0 := nat * MapProps.factor(d)
		LibReplace.apply_image(d, aid, mode, 100.0, nat, nat)
		var cells := Vector2(80, 96) * MapProps.factor(d)
		near(cells.y / cells.x, 1.0, "(K2) %s uniform → aligned: square cells (%s)" % [mode, str(cells)], 0.0001)
		if mode == LibReplace.KEEP_SCALE:
			nearv(cells, Vector2(100, 100), "(K2) keep scale: the map's cells", 0.01)
		else:
			var shown1 := nat * MapProps.factor(d)
			near(maxf(shown1.x, shown1.y), maxf(shown0.x, shown0.y), "(K2) footprint: the shown longer side stays", 0.01)
		near(Store.f(d.get("asset_ppc_y", 0.0)), 96.0, "(K2) %s asset_ppc_y of the new asset" % mode)
		check(not LibDefaults.follow_image(d, grid), "(K2) %s uniform → aligned: nothing left for follow_image (consistent)" % mode)
		nearv(Store.v2(d.get("asset_align_o", [-1, -1])), MapFit.offset(MapFit.record(Library.get_item(aid))), "(K2) %s stamp = the new record offset" % mode)
		# aligned → uniform (with a stale own ppc / ppc_y of the old picture)
		var e := Model.map_image(aid)
		e["pos"] = [200.0, 100.0]
		e["asset_ppc"] = 80.0
		e["asset_ppc_y"] = 96.0
		e["asset_align_o"] = [10.0, 20.0]
		e["ppc"] = 80.0
		e["ppc_y"] = 96.0
		MapFit.set_factor(e, Vector2(100.0 / 80.0, 100.0 / 96.0))
		LibReplace.apply_image(e, uid, mode, 100.0, nat, nat)
		var cells2 := Vector2(100, 100) * MapProps.factor(e)
		near(cells2.y / cells2.x, 1.0, "(K2) %s aligned → uniform: square cells (%s)" % [mode, str(cells2)], 0.0001)
		if mode == LibReplace.KEEP_SCALE:
			nearv(cells2, Vector2(100, 100), "(K2) keep scale: the map's cells (aligned → uniform)", 0.01)
		check(Store.v2(e["stretch"]) == Vector2.ONE, "(K2) %s aligned → uniform: stretch back to [1, 1] (%s)" % [mode, str(e["stretch"])])
		check(Store.f(e["ppc"]) == 0.0 and not e.has("ppc_y"), "(K2) %s the old picture's ppc and ppc_y are gone" % mode)
		near(Store.f(e["asset_ppc_y"]), 100.0, "(K2) %s asset_ppc_y = the uniform asset's" % mode)
		check(not e.has("asset_align_o"), "(K2) %s a picture without a record: no stamp" % mode)
		check(not LibDefaults.follow_image(e, grid), "(K2) %s aligned → uniform: nothing left for follow_image" % mode)
	# a deliberate extra y stretch of the old instance is carried over (shown cell ratio kept)
	var s := Model.map_image(uid)
	s["asset_ppc"] = 100.0
	s["stretch"] = [1.0, 1.5]
	LibReplace.apply_image(s, aid, LibReplace.KEEP_SCALE, 100.0, nat, nat)
	var c3 := Vector2(80, 96) * MapProps.factor(s)
	near(c3.y / c3.x, 1.5, "(K2) an extra stretch (1.5) stays as a shown cell ratio", 0.0001)
	# a picture with its own size (asset_ppc 0, not following) keeps its stretch exactly (legacy behaviour)
	var o := Model.map_image(uid)
	o["stretch"] = [1.0, 0.7]
	LibReplace.apply_image(o, aid, LibReplace.KEEP_SCALE, 100.0, nat, nat)
	check(Store.v2(o["stretch"]) == Vector2(1.0, 0.7) and not o.has("asset_ppc_y") and not o.has("asset_align_o"), "(K2) not following: stretch kept, no follow keys")
	# an old instance (asset_ppc only) of a uniform picture replaced by another uniform picture: nothing new stamped
	var u2 := _item("FC K uniform 2", {"w": 800, "h": 600, "grid_px": 50.0, "grid_source": "user"})
	var l := Model.map_image(uid)
	l["asset_ppc"] = 100.0
	LibReplace.apply_image(l, str(u2["id"]), LibReplace.KEEP_SCALE, 100.0, nat, Vector2(800, 600))
	check(not l.has("asset_ppc_y") and not l.has("asset_align_o") and not l.has("ppc_y") and Store.v2(l["stretch"]) == Vector2.ONE, "(K2) uniform → uniform: no new keys (%s)" % str(l.keys()))
	near(Store.f(l["scale"]), 2.0, "(K2) uniform → uniform: scale 100 / 50 as before")


## Finding 3: an OFFSET-only change of the record re-snaps placed copies (every type × quarter × flip); a missing stamp
## = legacy (nothing moves, nothing written); the same lattice again = no change.
func _test_k_offset_follow() -> void:
	var nat := Vector2(1600, 1200)
	var bad: Array[String] = []
	for t: String in TYPES:
		var it := _item("FC K offset " + t, {"w": 1600, "h": 1200})
		var id := str(it["id"])
		var rec0 := MapFit.make(t, Vector2(70, 84), Vector2(20, 30), false)
		var rec1 := MapFit.make(t, Vector2(70, 84), Vector2(45, 5), false)
		for rot: float in [0.0, 90.0, 180.0, 270.0]:
			for fl: Array in [[false, false], [true, false], [false, true], [true, true]]:
				MapFit.save(id, rec0)
				var item := Library.get_item(id)
				var q := MapProps.quarter(rot)
				var grid := _grid(MapFit.scene_type_for(t, q), 100.0, Vector2(7, 11))
				var d := Model.map_image(id)
				d["pos"] = [300.0, 200.0]
				d["rotation"] = rot
				d["flip_h"] = fl[0]
				d["flip_v"] = fl[1]
				MapFit.place(d, nat, MapFit.record(item), grid)
				d["asset_ppc"] = LibDefaults.ppc_for(item)
				d["asset_ppc_y"] = LibDefaults.ppc_for(item) * LibDefaults.aspect_for(item)
				var legacy := d.duplicate(true)   # placed before stamps existed
				LibDefaults.stamp_align(d, item)
				check(not LibDefaults.follow_image(d, grid), "(K3) unchanged record: nothing to do")
				MapFit.save(id, rec1)
				var tag := "%s %d%s%s" % [t, int(rot), "H" if fl[0] else "", "V" if fl[1] else ""]
				var before := MapProps.factor(d)
				if not LibDefaults.follow_image(d, grid):
					bad.append(tag + ": not followed")
					continue
				var err := _lattice_err(d, nat, MapFit.record(Library.get_item(id)), grid)
				if err > 0.05 or MapProps.factor(d).distance_to(before) > 0.000001:
					bad.append("%s: %.2f" % [tag, err])
				if MapFit.offset_distance(Store.v2(d["asset_align_o"]), MapFit.offset(rec1), MapFit.ppc(rec1), t) > 0.01:
					bad.append(tag + ": stamp not updated")
				if LibDefaults.follow_image(d, grid):
					bad.append(tag + ": followed twice")
				var lh := legacy.hash()
				if LibDefaults.follow_image(legacy, grid) or legacy.hash() != lh:
					bad.append(tag + ": a legacy copy (no stamp) changed")
	check(bad.is_empty(), "(K3) offset-only record change re-snaps stamped copies, legacy copies untouched (%s)" % str(bad.slice(0, 6)))
	# no grid given (callers without one) / a grid the record cannot fit: nothing changes
	var it2 := _item("FC K offset nogrid", {"w": 1600, "h": 1200})
	var id2 := str(it2["id"])
	MapFit.save(id2, MapFit.make("square", Vector2(70, 70), Vector2(20, 30)))
	var d2 := Model.map_image(id2)
	MapFit.place(d2, nat, MapFit.record(Library.get_item(id2)), _grid("square", 100.0))
	d2["asset_ppc"] = 70.0
	LibDefaults.stamp_align(d2, Library.get_item(id2))
	MapFit.save(id2, MapFit.make("square", Vector2(70, 70), Vector2(45, 5)))
	check(not LibDefaults.follow_image(d2) and not LibDefaults.follow_image(d2, _grid("hex_h", 100.0)), "(K3) no grid / an unfit grid: nothing to do")
	check(LibDefaults.follow_image(d2, _grid("square", 100.0)), "(K3) … and with the map grid it is followed")
	# a size change stamps too; a record dropped later drops a stale stamp at the next follow
	var d3 := Model.map_image(id2)
	d3["asset_ppc"] = 50.0
	check(LibDefaults.follow_image(d3, _grid("square", 100.0)) and d3.has("asset_align_o"), "(K3) a size follow stamps the offset")
	MapFit.clear(Library.get_item(id2))
	Library.save_item(Library.get_item(id2))
	var plain := Model.map_image(id2)
	plain["asset_align_o"] = [1.0, 2.0]
	LibDefaults.stamp_align(plain, Library.get_item(id2))
	check(not plain.has("asset_align_o"), "(K3) stamp_align drops the stamp of a picture without a record")
	check(not Model.map_image().has("asset_align_o"), "(K3) asset_align_o is no Model default")


func _scene_for(title: String, doc: Dictionary) -> Dictionary:
	var c := Campaigns.create_campaign("FC K %s" % title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "FC K %s" % title, {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


## Finding 2 in Play: Replace image of a map-file picture = a scene override that carries the y factor (stretch,
## asset_ppc_y, stamp); the map file is never written; undo restores the aligned picture.
func _test_k_play_replace() -> void:
	var nat := Vector2(1600, 1200)
	var ani := _item("FC KP aligned", {"w": 1600, "h": 1200})
	var uni := _item("FC KP uniform", {"w": 1600, "h": 1200, "grid_px": 100.0, "grid_source": "user"})
	var aid := str(ani["id"])
	var uid := str(uni["id"])
	MapFit.save(aid, MapFit.make("square", Vector2(80, 96), Vector2(10, 20)))
	var doc := Model.map("FC KP", 3000, 2000)
	doc["grid"] = _grid("square", 100.0, Vector2.ZERO)
	var im := Model.map_image(aid)
	im["id"] = "fk1"
	im["pos"] = [400.0, 300.0]
	MapFit.place(im, nat, MapFit.record(Library.get_item(aid)), doc["grid"])
	im["asset_ppc"] = 80.0
	im["asset_ppc_y"] = 96.0
	LibDefaults.stamp_align(im, Library.get_item(aid))
	(doc["images"] as Array).append(im)
	var sc := _scene_for("replace", doc)
	var p := Library.doc_path(str(sc["map_id"]))
	var h0 := FileAccess.get_sha256(p)
	Play.start_scene(sc)
	await frames(3)
	var v := Play.get_view()
	nearv(Vector2(80, 96) * MapProps.factor(v.find_item("image", "fk1")), Vector2(100, 100), "(K4) Play: the aligned picture's cells = the map's", 0.01)
	check(Play.items.replace_asset("image", "fk1", uid, LibReplace.KEEP_SCALE), "(K4) Play: replace the map picture")
	var live := v.find_item("image", "fk1")
	check(str(live.get("asset_id")) == uid, "(K4) Play: new picture shown")
	nearv(Vector2(100, 100) * MapProps.factor(live), Vector2(100, 100), "(K4) Play aligned → uniform: square cells of the map's size (%s)" % str(MapProps.factor(live)), 0.01)
	var ov := Play.items.map_override("fk1")
	check(ov.has("stretch") and ov.has("asset_ppc_y"), "(K4) Play: stretch + asset_ppc_y are scene overrides (%s)" % str(ov.keys()))
	check(FileAccess.get_sha256(p) == h0, "(K4) Play: the map file was never written")
	Play.items.undo()
	live = v.find_item("image", "fk1")
	check(str(live.get("asset_id")) == aid, "(K4) Play undo: the aligned picture again")
	nearv(Vector2(80, 96) * MapProps.factor(live), Vector2(100, 100), "(K4) Play undo: its per-axis cells again (%s)" % str(MapProps.factor(live)), 0.01)
	Play.stop()
	await frames(2)
