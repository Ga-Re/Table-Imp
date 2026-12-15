extends Node
## Wave 3 map engine tests (headless): model round trip with old maps, path mesh, contour
## extraction, rasteriser, terrain splat painting / flood fill / PNG round trip, cave mask + derived
## walls, MapView integration of the new kinds (build, pick, bounds, z order, roofs, state),
## MapItems transforms, MapBuild, MapPrefab, built-in textures.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, eps: float, msg: String) -> void:
	if absf(a - b) > eps:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s ± %s" % [msg, a, b, eps])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	test_model()
	test_path_mesh()
	test_contour()
	test_raster()
	test_items()
	test_build_and_prefab()
	test_textures()
	await test_terrain()
	await test_cave()
	await test_view()
	await test_big_map()
	print("map_decor_test: %s" % ("ok" if failures == 0 else "%d failures" % failures))

# ---------------------------------------------------------------- model

func test_model() -> void:
	# an "old" wave-2 document: none of the new keys
	var old := {"version": 1, "name": "Old", "size": [1000, 800], "walls": [Model.wall()], "objects": []}
	Model.fill(old, Model.map())
	for key in ["paths", "shapes", "waters", "roofs", "labels", "traces"]:
		check(old.get(key) is Array and (old[key] as Array).is_empty(), "old map gets empty array " + key)
	check(old.get("terrain") is Dictionary and old["terrain"]["enabled"] == false, "old map gets disabled terrain")
	check(old.get("cave") is Dictionary and old["cave"]["enabled"] == false, "old map gets disabled cave")
	check((old["walls"] as Array).size() == 1, "old content untouched")
	# partial terrain dictionaries are completed
	var partial := {"terrain": {"enabled": true}}
	Model.fill(partial, Model.map())
	check(partial["terrain"].has("slots") and partial["terrain"]["base"]["builtin"] == "grass", "partial terrain filled")
	# JSON round trip of every new factory
	var doc := Model.map("New", 2000, 1500)
	var p := Model.path()
	p["points"] = [[0, 0], [100, 50], [200, 0]]
	doc["paths"].append(p)
	doc["shapes"].append(Model.pattern_shape("", "ellipse"))
	doc["waters"].append(Model.water_shape("stroke", "lava"))
	doc["roofs"].append(Model.roof())
	doc["labels"].append(Model.text_label("Tavern"))
	doc["traces"].append(Model.trace_image("abc"))
	var back: Variant = JSON.parse_string(JSON.stringify(doc))
	check(back is Dictionary, "json parses")
	var d2: Dictionary = back
	Model.fill(d2, Model.map())
	check(str(d2["paths"][0]["id"]) == str(p["id"]) and Store.points(d2["paths"][0]["points"]).size() == 3, "path survives json")
	check(str(d2["waters"][0]["shallow"]) == str(Model.WATER_PRESETS["lava"]["shallow"]), "water preset colours stored")
	check(str(d2["labels"][0]["text"]) == "Tavern", "label text")
	check(Model.TERRAIN_SLOTS == 6, "6 terrain slots")
	for kind in MapItems.KINDS:
		var it := MapItems.create(kind)
		check(it.has("id") and MapView.ALL_ARRAYS.has(kind), "factory for " + kind)
	check(MapView.KINDS.size() == 9 and MapView.ARRAYS.size() == 9, "legacy KINDS / ARRAYS unchanged")

# ---------------------------------------------------------------- path mesh

func test_path_mesh() -> void:
	var pts := PackedVector2Array([Vector2(0, 0), Vector2(300, 0), Vector2(300, 300), Vector2(600, 300)])
	var c := MapPathMesh.smooth(pts, false, 1.0, 20.0)
	check(c.size() > pts.size() * 3, "smooth adds samples (%d)" % c.size())
	for p in pts:
		check(float(MapPathMesh.nearest(c, p)["dist"]) < 0.01, "curve passes through control point %s" % p)
	check(MapPathMesh.smooth(pts, false, 0.0) == pts, "smooth 0 keeps the polyline")
	var ring := MapPathMesh.smooth(PackedVector2Array([Vector2(0, 0), Vector2(200, 0), Vector2(200, 200), Vector2(0, 200)]), true, 1.0)
	check(ring[0].distance_to(ring[ring.size() - 1]) > 1.0, "closed curve has no duplicated end point")
	near(MapPathMesh.length(PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(100, 100)])), 200.0, 0.01, "length")
	check(MapPathMesh.sample(PackedVector2Array([Vector2(0, 0), Vector2(100, 0)]), 25.0).is_equal_approx(Vector2(25, 0)), "sample")

	# straight strip: 2 sections, 2 columns
	var straight := MapPathMesh.build(PackedVector2Array([Vector2(0, 0), Vector2(400, 0)]), false, 100.0, {"tile_len": 200.0})
	check((straight["pieces"] as Array).size() == 1, "one piece")
	var piece: Dictionary = straight["pieces"][0]
	check((piece["vertices"] as PackedVector2Array).size() == 4 and (piece["indices"] as PackedInt32Array).size() == 6, "straight strip = 1 quad")
	near((piece["uvs"] as PackedVector2Array)[2].x, 2.0, 0.001, "uv.x = length / tile_len")
	check((piece["bounds"] as Rect2).is_equal_approx(Rect2(0, -50, 400, 100)), "piece bounds %s" % piece["bounds"])
	near(float(straight["length"]), 400.0, 0.01, "strip length")
	check((straight["outline"] as PackedVector2Array).size() == 4, "outline polygon")

	# sharp corner gets a round joint fan
	var corner := MapPathMesh.build(PackedVector2Array([Vector2(0, 0), Vector2(200, 0), Vector2(200, 200)]), false, 60.0)
	check(int(corner["sections"]) >= 2 + 6, "round joint sections: %d" % corner["sections"])
	for v: Vector2 in (corner["pieces"][0]["vertices"] as PackedVector2Array):
		check(v.x <= 230.01 and v.y >= -30.01, "joint stays within the half width (%s)" % v)

	# edge fading: 4 columns, outer alpha 0
	var faded := MapPathMesh.build(PackedVector2Array([Vector2(0, 0), Vector2(400, 0)]), false, 100.0, {"fade_edges": 0.25, "fade_start": 100.0, "fade_end": 100.0})
	var fp: Dictionary = faded["pieces"][0]
	var cols: PackedColorArray = fp["colors"]
	check((fp["vertices"] as PackedVector2Array).size() == 4 * 4, "fade: 4 sections x 4 columns, got %d" % (fp["vertices"] as PackedVector2Array).size())
	check(cols[0].a == 0.0 and cols[1].a == 0.0, "start is fully transparent")
	check(cols[4].a == 0.0 and cols[5].a == 1.0 and cols[6].a == 1.0 and cols[7].a == 0.0, "edge columns transparent, inner opaque")
	near((fp["uvs"] as PackedVector2Array)[5].y, 0.25, 0.001, "inner column v")

	# closed loop: integer number of tiles, last section == first
	var loop := MapPathMesh.build(ring, true, 40.0, {"tile_len": 130.0})
	var lp: Dictionary = loop["pieces"][0]
	var luv: PackedVector2Array = lp["uvs"]
	var u_end := luv[luv.size() - 1].x
	near(u_end, roundf(u_end), 0.0001, "closed loop has an integer tile count (%s)" % u_end)
	var lv: PackedVector2Array = lp["vertices"]
	check(((lv[lv.size() - 2] + lv[lv.size() - 1]) * 0.5).distance_to(ring[0]) < 0.5, "closed loop ends where it starts")

	# splitting into pieces for the light limit
	var long_pts := PackedVector2Array()
	for i in 60:
		long_pts.append(Vector2(i * 150.0, sin(i * 0.5) * 200.0))
	var split := MapPathMesh.build(MapPathMesh.smooth(long_pts, false, 0.5), false, 80.0, {"max_extent": 2048.0})
	check((split["pieces"] as Array).size() >= 4, "long path is split (%d pieces)" % (split["pieces"] as Array).size())
	for pc: Dictionary in split["pieces"]:
		var b: Rect2 = pc["bounds"]
		check(maxf(b.size.x, b.size.y) < 2048.0 + 400.0, "piece extent %s" % b.size)
	check(MapPathMesh.to_mesh(split["pieces"][0]) != null, "ArrayMesh builds")
	check((MapPathMesh.build(PackedVector2Array([Vector2.ZERO]), false, 10.0)["pieces"] as Array).is_empty(), "degenerate path = no mesh")

# ---------------------------------------------------------------- contour

func _mask(w: int, h: int, rects: Array, holes: Array = []) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_L8)
	for r: Rect2i in rects:
		img.fill_rect(r, Color.WHITE)
	for r: Rect2i in holes:
		img.fill_rect(r, Color.BLACK)
	return img.get_data()


func test_contour() -> void:
	var loops := MapContour.trace(_mask(32, 32, [Rect2i(8, 8, 10, 12)]), 32, 32)
	check(loops.size() == 1, "one blob = one loop (%d)" % loops.size())
	near(absf(MapContour.area(loops[0])), 10.0 * 12.0, 4.0, "loop area ~ blob area")
	var b := MapGeo.polygon_bounds(loops[0])
	check(b.position.distance_to(Vector2(8, 8)) < 0.6 and b.end.distance_to(Vector2(18, 20)) < 0.6, "loop bounds %s" % b)
	var simple := MapContour.simplify(loops[0], 0.75)
	check(simple.size() >= 4 and simple.size() <= 8 and simple.size() < loops[0].size(), "simplified to corners (%d of %d)" % [simple.size(), loops[0].size()])
	near(absf(MapContour.area(simple)), 120.0, 12.0, "area kept after simplification")
	# hole: two loops with opposite orientation
	var ring := MapContour.trace(_mask(40, 40, [Rect2i(5, 5, 30, 30)], [Rect2i(15, 15, 10, 10)]), 40, 40)
	check(ring.size() == 2, "blob with hole = 2 loops (%d)" % ring.size())
	if ring.size() == 2:
		check(signf(MapContour.area(ring[0])) != signf(MapContour.area(ring[1])), "hole has the opposite orientation")
	# touching the border still gives closed loops; two blobs = two loops
	var two := MapContour.trace(_mask(30, 20, [Rect2i(0, 0, 6, 6), Rect2i(20, 10, 10, 10)]), 30, 20)
	check(two.size() == 2, "two blobs (%d)" % two.size())
	check(MapContour.trace(_mask(8, 8, []), 8, 8).is_empty(), "empty mask = no loops")
	# image entry point with downsampling returns original coordinates
	var img := Image.create(200, 200, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 1))
	img.fill_rect(Rect2i(40, 60, 100, 80), Color.WHITE)
	var big := MapContour.trace_image(img, 0.5, 100)
	check(big.size() == 1, "trace_image loop")
	if big.size() == 1:
		var bb := MapGeo.polygon_bounds(big[0])
		check(bb.position.distance_to(Vector2(40, 60)) < 2.5 and bb.end.distance_to(Vector2(140, 140)) < 2.5, "downsampled loop in original coords %s" % bb)
	var walls := MapContour.to_walls(MapContour.simplify_all(loops, 0.75), 25.0, Vector2(100, 0), "terrain", "cave", "cave:")
	check(walls.size() == 1 and walls[0]["closed"] == true and str(walls[0]["id"]) == "cave:0" and str(walls[0]["group"]) == "cave", "to_walls")
	check(int(walls[0]["sight"]) == Model.SENSE_LIMITED, "wall preset applied")
	check(MapGeo.polygon_bounds(Store.points(walls[0]["points"])).position.distance_to(Vector2(300, 200)) < 16.0, "wall points scaled + offset")

# ---------------------------------------------------------------- raster

func _count(img: Image, threshold: int = 128) -> int:
	var n := 0
	for v in img.get_data():
		if v >= threshold:
			n += 1
	return n


func test_raster() -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_L8)
	MapRaster.fill_polygons(img, [PackedVector2Array([Vector2(10, 10), Vector2(50, 10), Vector2(50, 30), Vector2(10, 30)])], Color.WHITE)
	check(_count(img) == 40 * 20, "rect raster area %d" % _count(img))
	var tri := Image.create(64, 64, false, Image.FORMAT_L8)
	MapRaster.fill_polygons(tri, [PackedVector2Array([Vector2(0, 0), Vector2(64, 0), Vector2(0, 64)])], Color.WHITE)
	near(float(_count(tri)), 2048.0, 40.0, "triangle raster area")
	# even-odd hole
	var holed := Image.create(64, 64, false, Image.FORMAT_L8)
	MapRaster.fill_polygons(holed, [MapGeo.rect_polygon(Rect2(4, 4, 40, 40)), MapGeo.rect_polygon(Rect2(14, 14, 20, 20))], Color.WHITE)
	check(_count(holed) == 1600 - 400, "even-odd hole %d" % _count(holed))
	# anti-aliased coverage with transform, clipped at the border
	var cov := MapRaster.coverage([MapGeo.circle_polygon(Vector2(100, 100), 80.0, 48)], 20, 20, Transform2D(0.0, Vector2(0.1, 0.1), 0.0, Vector2.ZERO))
	check(cov.get_size() == Vector2i(20, 20), "coverage size")
	near(float(_count(cov)), PI * 64.0, 14.0, "circle coverage area")
	var edge_vals := 0
	for v in cov.get_data():
		if v > 20 and v < 235:
			edge_vals += 1
	check(edge_vals > 8, "coverage is anti-aliased (%d partial texels)" % edge_vals)
	var rgba := MapRaster.coverage([MapGeo.rect_polygon(Rect2(2, 2, 4, 4))], 8, 8, Transform2D.IDENTITY, Color(1, 0, 0), Image.FORMAT_RGBA8)
	check(rgba.get_pixel(0, 0).r > 0.99 and rgba.get_pixel(0, 0).a < 0.01 and rgba.get_pixel(4, 4).a > 0.99, "rgba coverage keeps colour, alpha = coverage")
	var br := MapRaster.brush(32, 0.5, Color(0, 1, 0), 0.5)
	check(br.get_size() == Vector2i(32, 32) and absf(br.get_pixel(16, 16).a - 0.5) < 0.03 and br.get_pixel(0, 0).a < 0.02 and br.get_pixel(16, 16).g > 0.98, "brush image")
	check(MapRaster.blurred(cov, 2).get_size() == cov.get_size(), "blurred keeps size")

# ---------------------------------------------------------------- items

func test_items() -> void:
	var s := Model.pattern_shape("", "rect")
	s["points"] = [[100, 100], [300, 200]]
	var poly := MapItems.polygon("shape", s)
	check(poly.size() == 4 and MapItems.bounds("shape", s).is_equal_approx(Rect2(100, 100, 200, 100)), "rect polygon / bounds")
	check(MapItems.hit("shape", s, Vector2(150, 150)) and not MapItems.hit("shape", s, Vector2(50, 150)), "rect hit")
	MapItems.rotate("shape", s, Vector2(200, 150), 90.0)
	near(float(s["rotation"]), 90.0, 0.001, "box rotation stored")
	var rb := MapItems.bounds("shape", s)
	check(rb.size.is_equal_approx(Vector2(100, 200)), "rotated box bounds %s" % rb)
	MapItems.translate("shape", s, Vector2(10, -20))
	check(MapItems.anchor("shape", s).is_equal_approx(Vector2(210, 130)), "translate moves the anchor")
	MapItems.to_polygon("shape", s)
	check(str(s["kind"]) == "polygon" and MapItems.points(s).size() == 4 and is_zero_approx(float(s["rotation"])), "to_polygon bakes rotation")
	check(MapItems.bounds("shape", s).size.is_equal_approx(Vector2(100, 200)), "polygon bounds after bake")
	var idx := MapItems.insert_point("shape", s, MapItems.bounds("shape", s).position + Vector2(50, 0))
	check(idx >= 0 and MapItems.points(s).size() == 5, "insert_point")
	check(MapItems.point_at(s, MapItems.points(s)[idx], 2.0) == idx, "point_at")

	var e := Model.water_shape("ellipse")
	e["points"] = [[0, 0], [200, 100]]
	check(MapItems.polygon("water", e).size() >= 32 and MapItems.hit("water", e, Vector2(100, 50)) and not MapItems.hit("water", e, Vector2(5, 5)), "ellipse")
	var st := Model.water_shape("stroke")
	st["points"] = [[0, 0], [400, 0]]
	st["width"] = 1.0
	check(MapItems.hit("water", st, Vector2(200, 40), 100.0) and not MapItems.hit("water", st, Vector2(200, 60), 100.0), "stroke hit uses width")
	check(MapItems.polygons("water", st, 100.0).size() >= 1, "stroke polygons")

	var p := Model.path()
	p["points"] = [[0, 0], [500, 0]]
	p["width"] = 2.0
	check(MapItems.bounds("path", p, 100.0).is_equal_approx(Rect2(0, -100, 500, 200)), "path bounds use width in cells")
	check(MapItems.hit("path", p, Vector2(250, 90), 100.0) and not MapItems.hit("path", p, Vector2(250, 120), 100.0), "path hit")
	MapItems.scale("path", p, Vector2.ZERO, 2.0)
	check(Store.points(p["points"])[1] == Vector2(1000, 0) and float(p["width"]) == 2.0, "scale keeps cell-based width")
	MapItems.scale("path", p, Vector2.ZERO, 0.5, true)
	check(float(p["width"]) == 1.0, "scale_sizes scales the width")
	var dup := MapItems.clone("path", p, Vector2(0, 50))
	check(str(dup["id"]) != str(p["id"]) and Store.points(dup["points"])[0] == Vector2(0, 50) and Store.points(p["points"])[0] == Vector2.ZERO, "duplicate")

	var l := Model.text_label("Hello")
	l["pos"] = [500, 500]
	var lb := MapItems.bounds("label", l, 100.0)
	check(lb.has_area() and lb.has_point(Vector2(500, 500)), "label bounds around its centre %s" % lb)
	MapItems.rotate("label", l, Vector2(400, 500), 180.0)
	check(Store.v2(l["pos"]).is_equal_approx(Vector2(300, 500)) and is_equal_approx(float(l["rotation"]), 180.0), "label rotate")

	var doc := Model.map()
	MapItems.add(doc, "roof", Model.roof())
	var rid := str(doc["roofs"][0]["id"])
	check(not MapItems.find(doc, "roof", rid).is_empty(), "find")
	check(not MapItems.remove(doc, "roof", rid).is_empty() and (doc["roofs"] as Array).is_empty(), "remove")
	for kind in MapItems.KINDS:
		check(MapItems.LABELS.has(kind) and MapItems.PLURALS.has(kind) and UI.icon(str(MapItems.ICONS[kind])) != null, "label / icon for " + kind)

# ---------------------------------------------------------------- build / prefab

func test_build_and_prefab() -> void:
	var b := MapBuild.building(PackedVector2Array([Vector2(100, 100), Vector2(500, 400)]), {"floor": {"builtin": "wood_planks"}, "wall": {"width": 0.3}})
	check(b.size() == 3, "building = floor + wall path + vision wall (%d)" % b.size())
	var kinds := {}
	var group := ""
	for e in b:
		kinds[e["kind"]] = e["data"]
		check(group.is_empty() or group == str(e["data"]["group"]), "building items share a group")
		group = str(e["data"]["group"])
	check(kinds.has("shape") and kinds.has("path") and kinds.has("wall"), "building kinds")
	check(str(kinds["shape"]["builtin"]) == "wood_planks" and str(kinds["shape"]["kind"]) == "rect", "floor options merged")
	check(bool(kinds["path"]["closed"]) and Store.points(kinds["path"]["points"]).size() == 4 and float(kinds["path"]["width"]) == 0.3, "wall path follows the outline")
	check(bool(kinds["wall"]["closed"]) and Store.points(kinds["wall"]["points"]).size() == 4, "vision wall")
	check(MapBuild.building(PackedVector2Array([Vector2(0, 0), Vector2(300, 300)]), {"kind": "ellipse", "wall": false, "wall_preset": ""}).size() == 1, "floor-only building")
	check(MapBuild.building(PackedVector2Array([Vector2(0, 0)]), {}).is_empty(), "degenerate building")

	var sc := MapBuild.scatter(Vector2(1000, 1000), 3.0, ["a", "b", "c"], 100.0, {"count": 20, "spacing": 0.5, "seed": 7, "scale_min": 0.5, "scale_max": 1.5, "tints": ["#ff0000", "#00ff00"]})
	check(sc.size() == 20, "scatter count %d" % sc.size())
	var ids := {}
	for o in sc:
		ids[o["asset_id"]] = true
		var pos := Store.v2(o["pos"])
		check(pos.distance_to(Vector2(1000, 1000)) <= 300.5, "scatter inside the radius")
		check(float(o["scale"]) >= 0.5 and float(o["scale"]) <= 1.5 and str(o["tint"]) in ["#ff0000", "#00ff00"], "scatter jitter ranges")
		for o2 in sc:
			if o2 != o:
				check(pos.distance_to(Store.v2(o2["pos"])) >= 49.9, "scatter spacing")
	check(ids.size() >= 2, "scatter uses several assets")
	var sc2 := MapBuild.scatter(Vector2(1000, 1000), 3.0, ["a", "b", "c"], 100.0, {"count": 20, "spacing": 0.5, "seed": 7})
	check(Store.v2(sc2[0]["pos"]) == Store.v2(sc[0]["pos"]), "scatter is deterministic with a seed")
	var cw := MapBuild.curve_wall(PackedVector2Array([Vector2(0, 0), Vector2(200, 100), Vector2(400, 0)]), false, 1.0)
	check(Store.points(cw["points"]).size() > 3 and not bool(cw["closed"]), "curve wall")

	# prefab
	var doc := Model.map()
	for e in b:
		(doc[MapView.ALL_ARRAYS[e["kind"]]] as Array).append(e["data"])
	var light := Model.light()
	light["pos"] = [300, 250]
	doc["lights"].append(light)
	var sel: Array = [{"kind": "light", "id": light["id"]}]
	for e in b:
		sel.append({"kind": e["kind"], "id": e["data"]["id"]})
	var pf := MapPrefab.capture(doc, sel, "Room", 100.0)
	check(MapPrefab.item_count(pf) == 4, "prefab captured 4 items")
	check(Store.v2(pf["size"]).is_equal_approx(Vector2(400, 300)), "prefab size %s" % [pf["size"]])
	check(Store.v2(pf["items"]["lights"][0]["pos"]).is_equal_approx(Vector2(0, 0)), "prefab positions are relative to the centre")
	check(Store.v2(light["pos"]) == Vector2(300, 250), "capture does not touch the document")
	var id := MapPrefab.save(pf)
	var listed := MapPrefab.list()
	check(listed.size() == 1 and str(listed[0]["name"]) == "Room" and int(listed[0]["count"]) == 4 and (listed[0]["size"] as Vector2).is_equal_approx(Vector2(4, 3)), "prefab list")
	var loaded := MapPrefab.load_prefab(id)
	var inst := MapPrefab.instantiate(loaded, Vector2(2000, 2000), 50.0)
	check(inst.size() == 4, "instantiate")
	var groups := {}
	for e in inst:
		check(str(e["data"]["id"]) != "" and not MapItems.find(doc, e["kind"], str(e["data"]["id"])).has("id"), "fresh ids")
		if e["kind"] == "light":
			check(Store.v2(e["data"]["pos"]).is_equal_approx(Vector2(2000, 2000)), "stamped at the target position")
		if e["kind"] == "wall":
			check(MapGeo.polygon_bounds(Store.points(e["data"]["points"])).is_equal_approx(Rect2(1900, 1925, 200, 150)), "prefab scaled to the target grid")
		if e["data"].has("group") and not str(e["data"]["group"]).is_empty():
			groups[str(e["data"]["group"])] = true
	check(groups.size() == 1 and not groups.has(group), "group ids are remapped")
	var rot := MapPrefab.instantiate(loaded, Vector2.ZERO, 100.0, {"rotation": 90.0})
	for e in rot:
		if e["kind"] == "wall":
			check(MapGeo.polygon_bounds(Store.points(e["data"]["points"])).size.is_equal_approx(Vector2(300, 400)), "rotated stamp")
	MapPrefab.delete(id)
	check(MapPrefab.list().is_empty(), "prefab deleted")

# ---------------------------------------------------------------- textures

func test_textures() -> void:
	check(MapTextures.keys("terrain").size() >= 6 and MapTextures.keys("pattern").size() >= 4 and MapTextures.keys("path").size() >= 3 and MapTextures.keys("roof").size() >= 3 and MapTextures.keys("wall").size() >= 2, "built-in sets")
	var t0 := Time.get_ticks_msec()
	for key in ["grass", "stone", "stone_tiles", "wood_planks", "cobblestone", "bricks", "dirt_road", "stone_wall", "roof_shingles", "roof_thatch"]:
		var img := MapTextures.generate(key)
		var def: Dictionary = MapTextures.BUILTIN[key]
		check(img.get_width() == int(def.get("w", 512)) and img.get_height() == int(def.get("h", 512)) and img.get_format() == Image.FORMAT_RGBA8, key + " size / format")
		# tiles horizontally: the wrap-around column step is not larger than steps inside
		var w := img.get_width()
		var seam := 0.0
		var inside := 0.0
		for y in range(0, img.get_height(), 4):
			var a := img.get_pixel(w - 1, y)
			var b := img.get_pixel(0, y)
			var c := img.get_pixel(w / 2 - 1, y)
			var d := img.get_pixel(w / 2, y)
			seam += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
			inside += absf(c.r - d.r) + absf(c.g - d.g) + absf(c.b - d.b)
		check(seam <= inside * 3.0 + 2.5, "%s tiles seamlessly in x (seam %.2f vs inside %.2f)" % [key, seam, inside])
	print("  built-in textures: 10 generated in %d ms" % (Time.get_ticks_msec() - t0))
	var strip := MapTextures.generate("dirt_road")
	check(strip.get_pixel(100, 0).a < 0.05 and strip.get_pixel(100, strip.get_height() / 2).a > 0.95, "path strip fades towards its edges")
	check(MapTextures.generate("stone_wall").get_pixel(50, 0).a > 0.99, "wall strip is opaque")
	check(MapTextures.builtin("grass") != null and MapTextures.builtin("grass") == MapTextures.builtin("grass"), "builtin texture cached")
	check(MapTextures.builtin("nope") == MapTextures.builtin("blank"), "unknown key falls back")
	near(MapTextures.tile_cells({"builtin": "stone_tiles"}), 4.0, 0.001, "builtin tile size")
	near(MapTextures.tile_cells({"builtin": "stone_tiles", "tile_cells": 2.5}), 2.5, 0.001, "explicit tile size wins")
	near(MapTextures.path_width({"builtin": "stone_wall"}), 0.3, 0.001, "builtin path width")
	near(MapTextures.path_width({"builtin": "stone_wall", "width": 1.25}), 1.25, 0.001, "explicit width wins")
	check(not MapTextures.has_source({"asset_id": "", "builtin": ""}) and MapTextures.has_source({"builtin": "sand"}), "has_source")
	check(MapTextures.preview("bricks", 32).get_size() == Vector2i(32, 32), "preview image")
	# a registered in-memory texture is used instead of the builtin
	var tex := ImageTexture.create_from_image(Image.create(64, 32, false, Image.FORMAT_RGBA8))
	MapAssets.register_texture("t-road", tex)
	var got := {"tex": null}
	var sink := _Sink.new()
	MapTextures.request({"asset_id": "t-road", "builtin": "dirt_road"}, sink, &"take")
	check(sink.tex == tex, "library / registered texture resolves by asset id")
	MapTextures.request({"asset_id": "missing-id", "builtin": "dirt_road"}, sink, &"take")
	check(sink.tex == MapTextures.builtin("dirt_road"), "missing asset falls back to the builtin")
	MapAssets.unregister("t-road")


class _Sink extends RefCounted:
	var tex: Texture2D
	func take(t: Texture2D, _id: String) -> void:
		tex = t

# ---------------------------------------------------------------- terrain

func test_terrain() -> void:
	var t := MapTerrain.new()
	add_child(t)
	var cfg := Model.terrain()
	check(not t.setup(cfg, Vector2(2000, 1500), 100.0) and not t.is_configured(), "disabled terrain allocates nothing")
	cfg["enabled"] = true
	check(t.setup(cfg, Vector2(2000, 1500), 100.0), "enabled terrain allocates")
	check(t.tex_size == Vector2i(160, 120) and is_equal_approx(t.texel_px, 12.5), "splat resolution 8 texels per cell (%s)" % t.tex_size)
	check(t.chunk_count() == 2 and t.planes.size() == 2, "chunks / planes")
	check(t.dominant_at(Vector2(500, 500)) == 0 and is_equal_approx(t.weights_at(Vector2(500, 500))[0], 1.0), "fresh terrain = base")

	t.paint(Vector2(500, 500), 2, 2.0, 0.2, 1.0)
	var w := t.weights_at(Vector2(500, 500))
	check(w[2] > 0.98 and w[0] < 0.02, "full-strength dab sets the slot (%s)" % w)
	check(t.dominant_at(Vector2(500, 500)) == 2 and t.dominant_at(Vector2(900, 500)) == 0, "dab is local")
	var edge := t.weights_at(Vector2(500 + 190, 500))
	check(edge[2] > 0.02 and edge[2] < 0.98, "soft edge (%s)" % edge[2])
	# painting another slot on top replaces proportionally; weights stay normalised
	t.paint(Vector2(500, 500), 5, 1.0, 0.2, 0.5)
	w = t.weights_at(Vector2(500, 500))
	near(w[5], 0.5, 0.03, "half-strength dab of a plane-2 slot")
	near(w[2], 0.5, 0.03, "previous slot reduced")
	var sum := 0.0
	for v in w:
		sum += v
	near(sum, 1.0, 0.02, "weights sum to 1")
	# erase = paint the base
	t.paint(Vector2(500, 500), 0, 1.0, 0.0, 1.0)
	check(t.weights_at(Vector2(500, 500))[0] > 0.98, "slot 0 paints the base back")
	# stroke covers the whole segment
	t.paint_stroke(Vector2(200, 1200), Vector2(1700, 1200), 1, 1.0, 0.3, 1.0, true)
	for x in [200, 600, 1000, 1400, 1700]:
		check(t.dominant_at(Vector2(x, 1200)) == 1, "stroke covers x=%d" % x)
	check(t.dominant_at(Vector2(1000, 1000)) == 0, "stroke has the brush width")
	check(t.is_pending(), "edits are flushed lazily")
	var emitted := [0]
	t.changed.connect(func() -> void: emitted[0] += 1)
	await frames(2)
	check(emitted[0] == 1 and not t.is_pending(), "one changed signal per frame (%d)" % emitted[0])

	# flood fill: the stroke area (slot 1) becomes slot 3, the rest stays
	var filled := t.flood_fill(Vector2(1000, 1200), 3)
	check(filled > 50, "flood fill cells %d" % filled)
	check(t.dominant_at(Vector2(300, 1200)) == 3 and t.dominant_at(Vector2(1600, 1200)) == 3, "flood fill reached the whole stroke")
	check(t.dominant_at(Vector2(1000, 800)) == 0, "flood fill stayed inside")
	# flood fill of the base with a barrier
	var n_free := t.flood_fill(Vector2(100, 100), 4, func(a: Vector2, b: Vector2) -> bool: return (a.x < 1000.0) != (b.x < 1000.0))
	check(n_free > 100 and t.dominant_at(Vector2(300, 300)) == 4 and t.dominant_at(Vector2(1500, 300)) == 0, "barrier stops the fill")
	t.fill_polygon(PackedVector2Array([Vector2(1200, 100), Vector2(1800, 100), Vector2(1800, 600), Vector2(1200, 600)]), 6, 0.0)
	check(t.dominant_at(Vector2(1500, 350)) == 6 and t.dominant_at(Vector2(1100, 350)) != 6, "fill_polygon")

	# PNG round trip
	var path := App.cache_dir("test").path_join("terrain_test.png")
	check(t.save_png(path), "save_png")
	var saved := Image.load_from_file(path)
	check(saved.get_size() == Vector2i(160, 240), "PNG = planes stacked (%s)" % saved.get_size())
	var t2 := MapTerrain.new()
	add_child(t2)
	t2.setup(cfg, Vector2(2000, 1500), 100.0)
	check(t2.load_png(path), "load_png")
	for pos: Vector2 in [Vector2(300, 1200), Vector2(1500, 350), Vector2(300, 300), Vector2(1500, 1000)]:
		check(t2.dominant_at(pos) == t.dominant_at(pos), "loaded splat equals the saved one at %s" % pos)
	# resize of the map keeps the content
	t2.setup(cfg, Vector2(2600, 1500), 100.0)
	check(t2.tex_size.x == 208 and t2.dominant_at(Vector2(300, 1200)) == 3 and t2.dominant_at(Vector2(2500, 300)) == 0, "map resize keeps painted terrain")
	t.fill_slot(2)
	check(t.dominant_at(Vector2(50, 50)) == 2 and t.dominant_at(Vector2(1900, 1400)) == 2, "fill_slot")
	cfg["enabled"] = false
	t.setup(cfg, Vector2(2000, 1500), 100.0)
	check(not t.is_configured() and t.chunk_count() == 0, "disabling frees the splat")
	t.queue_free()
	t2.queue_free()

# ---------------------------------------------------------------- cave

func test_cave() -> void:
	var c := MapCave.new()
	add_child(c)
	var cfg := Model.cave()
	cfg["enabled"] = true
	check(c.setup(cfg, Vector2(2000, 1500), 100.0), "cave allocates")
	check(c.tex_size == Vector2i(80, 60) and c.is_blank(), "cave mask 4 texels per cell")
	c.dig_stroke(Vector2(400, 700), Vector2(1400, 700), 1.5)
	c.dig(Vector2(1400, 700), 3.0)
	check(c.is_open(Vector2(900, 700)) and c.is_open(Vector2(1400, 500)) and not c.is_open(Vector2(900, 300)), "dig opens the mask")
	check(not c.is_blank(), "not blank after digging")
	var loops := c.contours()
	check(loops.size() == 1, "one cave = one contour (%d)" % loops.size())
	if loops.size() == 1:
		var b := MapGeo.polygon_bounds(loops[0])
		check(absf(b.position.x - 276.0) < 40.0 and absf(b.end.x - 1647.0) < 40.0 and absf(b.position.y - 453.0) < 40.0, "contour in map px %s" % b)
		check(loops[0].size() < 120, "contour simplified (%d points)" % loops[0].size())
	# a rock pillar = second loop
	c.dig(Vector2(1400, 700), 0.6, 0.2, false)
	check(not c.is_open(Vector2(1400, 700)), "fill closes again")
	check(c.contours().size() == 2, "pillar adds a hole loop")
	var walls := c.build_walls("solid", "cave")
	check(walls.size() == 2 and bool(walls[0]["closed"]) and str(walls[0]["group"]) == "cave", "build_walls")
	c.dig_polygon(PackedVector2Array([Vector2(100, 1100), Vector2(500, 1100), Vector2(500, 1400), Vector2(100, 1400)]))
	check(c.is_open(Vector2(300, 1250)) and c.contours().size() == 3, "dig_polygon")
	var got := []
	c.contours_ready.connect(func(l: Array) -> void: got.append(l.size()))
	c.request_contours()
	await frames(2)
	check(got == [3], "request_contours delivers %s" % [got])
	var path := App.cache_dir("test").path_join("cave_test.png")
	check(c.save_png(path) and Image.load_from_file(path).get_format() == Image.FORMAT_L8, "cave mask saved as L8 PNG")
	c.reset()
	check(c.contours().is_empty(), "reset")
	check(c.load_png(path) and c.contours().size() == 3, "cave mask loaded")
	c.queue_free()

# ---------------------------------------------------------------- view

func test_view() -> void:
	var view := MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	var doc := Model.map("Decor", 4000, 3000)
	doc["fog"]["enabled"] = false
	view.set_map(doc)
	await frames(3)

	var road := Model.path()
	road["points"] = [[200, 1500], [1500, 1200], [3000, 1700]]
	road["width"] = 1.5
	doc["paths"].append(road)
	var floor := Model.pattern_shape("", "rect")
	floor["points"] = [[1000, 400], [2000, 1000]]
	doc["shapes"].append(floor)
	var lake := Model.water_shape("ellipse")
	lake["points"] = [[2400, 400], [3400, 1000]]
	doc["waters"].append(lake)
	var roof := Model.roof()
	roof["points"] = [[1000, 400], [2000, 1000]]
	doc["roofs"].append(roof)
	var label := Model.text_label("The Prancing Pony")
	label["pos"] = [1500, 300]
	doc["labels"].append(label)
	var trace := Model.trace_image("trace-tex")
	MapAssets.register_texture("trace-tex", ImageTexture.create_from_image(Image.create(400, 300, false, Image.FORMAT_RGBA8)))
	trace["pos"] = [100, 100]
	doc["traces"].append(trace)
	for kind in ["path", "shape", "water", "roof", "label", "trace"]:
		var item: Dictionary = (doc[MapView.ALL_ARRAYS[kind]] as Array)[0]
		view.add_item(kind, str(item["id"]))
		check(view.get_item_node(kind, str(item["id"])) is MapDecor, kind + " node created")
		check(view.find_item(kind, str(item["id"])) == item, kind + " find_item")
		check(view.item_bounds(kind, str(item["id"])).has_area(), kind + " has bounds")
		check(view.item_outline(kind, str(item["id"])).size() >= 3, kind + " has an outline")
	await frames(2)
	var path_node: MapPath = view.get_item_node("path", str(road["id"]))
	check(path_node.piece_count() >= 1 and path_node.get_curve().size() > 3, "path mesh built")
	check((view.get_item_node("shape", str(floor["id"])) as MapShape).piece_count() == 1, "shape polygon built")
	check((view.get_item_node("water", str(lake["id"])) as MapWater).mask_size().x > 8, "water mask built")
	check(view.item_bounds("trace", str(trace["id"])).is_equal_approx(Rect2(100, 100, 400, 300)), "trace bounds from the image size")
	check(view.get_item_node("trace", str(trace["id"])).visibility_layer == MapView.LAYER_GM, "trace image is GM only")

	# picking: roof is above the floor shape, label above everything; trace only on request
	var hits := view.pick(Vector2(1500, 700))
	check(hits.size() >= 2 and hits[0]["kind"] == "roof" and hits[1]["kind"] == "shape", "pick order roof > shape: %s" % [hits])
	check(view.pick_first(Vector2(1500, 300)).get("kind", "") == "label", "pick label")
	check(view.pick_first(Vector2(2900, 700)).get("kind", "") == "water", "pick water")
	check(view.pick_first(Vector2(850, 1345)).get("kind", "") == "path", "pick path on its curve: %s" % [view.pick(Vector2(850, 1345))])
	check(view.pick(Vector2(850, 1345 - 260)).is_empty(), "path pick respects the width")
	check(view.pick(Vector2(200, 200)).is_empty() and view.pick_first(Vector2(200, 200), ["trace"]).get("kind", "") == "trace", "trace only when asked for")
	check(view.pick_first(Vector2(1500, 700), ["shape"]).get("id", "") == floor["id"], "pick filtered by kind")
	check(view.roof_at(Vector2(1500, 700)) == str(roof["id"]), "roof_at")
	var marquee := view.pick_rect(Rect2(900, 200, 1200, 900))
	var mk := {}
	for h in marquee:
		mk[h["kind"]] = true
	check(mk.has("shape") and mk.has("roof") and mk.has("label") and not mk.has("water") and not mk.has("path"), "pick_rect kinds %s" % [mk.keys()])
	floor["locked"] = true
	view.update_item("shape", str(floor["id"]))
	check(view.pick_first(Vector2(1500, 700), ["shape"]).is_empty() and not view.pick_first(Vector2(1500, 700), ["shape"], {"include_locked": true}).is_empty(), "locked items are skipped")
	floor["locked"] = false

	# z order inside the flat layer: water < shape < path by default, z overrides
	var flat: Node = path_node.get_parent()
	var order := func() -> Array:
		var out: Array = []
		for c in flat.get_children():
			out.append((c as MapDecor).kind)
		return out
	check(order.call() == ["water", "shape", "path"], "default flat order %s" % [order.call()])
	lake["z"] = 5
	view.update_item("water", str(lake["id"]))
	check(order.call() == ["shape", "path", "water"], "z moves water on top %s" % [order.call()])
	lake["z"] = 0
	view.update_item("water", str(lake["id"]))

	# cheap updates: tint does not rebuild the mesh
	var mesh_before: Node = path_node.get_child(0)
	road["tint"] = "#ff8080"
	view.update_item("path", str(road["id"]))
	check(path_node.get_child(0) == mesh_before and path_node.modulate.g < 0.6, "tint change keeps the mesh")
	road["points"].append([3500, 2500])
	view.update_item("path", str(road["id"]))
	check(path_node.get_child(0) != mesh_before, "geometry change rebuilds the mesh")
	check(view.item_bounds("path", str(road["id"])).end.y > 2400.0, "bounds follow")

	# blocking path = derived wall
	check(view.has_line_of_sight(Vector2(1000, 1000), Vector2(1000, 2000)), "decorative path does not block")
	road["wall_preset"] = "solid"
	view.update_item("path", str(road["id"]))
	check(not view.has_line_of_sight(Vector2(1000, 1000), Vector2(1000, 2000)), "path with wall_preset blocks sight")
	var derived := view.derived_walls()
	check(derived.size() == 1 and str(derived[0]["id"]) == "path:" + str(road["id"]), "derived_walls lists it")
	check((doc["walls"] as Array).is_empty(), "document walls untouched")
	road["wall_preset"] = ""
	view.update_item("path", str(road["id"]))
	check(view.has_line_of_sight(Vector2(1000, 1000), Vector2(1000, 2000)) and view.derived_walls().is_empty(), "derived wall removed again")

	# roofs: GM toggle, auto-hide under a PC, state
	var roof_node: MapRoof = view.get_item_node("roof", str(roof["id"]))
	var changes: Array = []
	view.roof_changed.connect(func(id: String, hidden: bool) -> void: changes.append(hidden))
	check(not view.is_roof_hidden(str(roof["id"])), "roof visible at first")
	check(roof_node.get_child(0).visibility_layer == MapView.LAYER_ALL, "visible roof is on the shared layer")
	view.set_roof_hidden(str(roof["id"]), true)
	check(view.is_roof_hidden(str(roof["id"])) and roof_node.get_child(0).visibility_layer == MapView.LAYER_GM and roof_node.get_child(0).modulate.a < 0.5, "hidden roof = GM ghost")
	check(view.export_state()["roofs"][roof["id"]] == true, "roof state exported")
	view.import_state({"roofs": {roof["id"]: false}})
	check(not view.is_roof_hidden(str(roof["id"])) and roof["hidden"] == false, "roof state imported")
	var pc := Model.token("Hero")
	pc["pos"] = [3000, 2500]
	view.add_token(pc)
	view.flush_updates()
	check(not view.is_roof_hidden(str(roof["id"])), "PC outside: roof stays")
	view.move_token(str(pc["id"]), Vector2(1500, 700))
	view.flush_updates()
	check(view.is_roof_hidden(str(roof["id"])) and roof_node.auto_hidden and roof["hidden"] == false, "PC underneath: roof auto-hides without touching the document")
	view.move_token(str(pc["id"]), Vector2(3000, 2500))
	view.flush_updates()
	check(not view.is_roof_hidden(str(roof["id"])), "PC left: roof is back")
	check(changes == [true, false, true, false], "roof_changed signals %s" % [changes])
	view.gm_roof_alpha = 0.4
	check(roof_node.get_child_count() == 2 and roof_node.get_child(0).visibility_layer == MapView.LAYER_PLAYER and roof_node.get_child(1).visibility_layer == MapView.LAYER_GM, "GM see-through copy")
	near((roof_node.get_child(1) as Node2D).modulate.a, 0.4, 0.01, "GM copy alpha")
	view.gm_roof_alpha = 1.0
	check(roof_node.get_child_count() == 1, "GM copy removed")
	check(MapRoof.faces(roof).size() == 2, "gable roof = 2 faces")
	roof["style"] = "hip"
	check(MapRoof.faces(roof).size() == 4, "hip roof = 4 faces")

	# GM-only flags and layers
	label["gm_only"] = true
	view.update_item("label", str(label["id"]))
	check(view.get_item_node("label", str(label["id"])).visibility_layer == MapView.LAYER_GM, "gm_only label on the GM layer")
	floor["layer"] = "gm"
	view.update_item("shape", str(floor["id"]))
	check(view.get_item_node("shape", str(floor["id"])).get_parent().get_parent().visibility_layer == MapView.LAYER_GM, "item moved to the GM-only layer")
	floor["layer"] = "ground"
	view.update_item("shape", str(floor["id"]))
	doc["layers"][0]["visible"] = false
	view.update_layers()
	check(view.get_item_node("shape", str(floor["id"])) != null and not view.get_item_node("shape", str(floor["id"])).is_visible_in_tree(), "update_layers keeps decor nodes, hides the layer")
	check(view.pick_first(Vector2(1500, 900), ["shape"]).is_empty(), "hidden layer is not picked")
	doc["layers"][0]["visible"] = true
	view.update_layers()
	check(view.get_item_node("shape", str(floor["id"])).is_visible_in_tree(), "layer visible again")

	# water animation bookkeeping
	view.flush_updates()
	check((view.get_item_node("water", str(lake["id"])) as MapWater).is_animated(), "water is animated by default")
	view.water_animated = false
	view.flush_updates()
	check(not view.is_water_animating() and not (view.get_item_node("water", str(lake["id"])) as MapWater).is_animated(), "static quality stops the animation")
	view.water_animated = true

	# terrain + cave through the view, incl. files and derived cave walls
	doc["terrain"]["enabled"] = true
	view.update_terrain()
	check(view.terrain.is_configured() and view.terrain.tex_size == Vector2i(320, 240), "view terrain %s" % view.terrain.tex_size)
	view.terrain.paint_stroke(Vector2(500, 2500), Vector2(1500, 2500), 1, 2.0)
	doc["cave"]["enabled"] = true
	view.update_cave()
	view.cave.dig_stroke(Vector2(2500, 2300), Vector2(3500, 2300), 2.0)
	view.refresh_cave_walls()
	check(view.derived_walls().size() == 1 and str(view.derived_walls()[0]["id"]) == "cave:0", "cave contour becomes a derived wall")
	check(view.has_line_of_sight(Vector2(2600, 2300), Vector2(3400, 2300)), "free sight inside the cave")
	check(not view.has_line_of_sight(Vector2(3000, 2300), Vector2(3000, 2800)), "cave wall blocks sight")
	check(view.is_move_blocked(Vector2(3000, 2300), Vector2(3000, 2800)), "cave wall blocks movement")
	var base := App.cache_dir("test").path_join("decor_map")
	check(view.terrain_save(base + ".terrain.png") and view.cave_save(base + ".cave.png"), "terrain / cave saved")
	check(str(doc["terrain"]["file"]).ends_with("decor_map.terrain.png") and not str(doc["terrain"]["file"]).is_absolute_path(), "file stored workspace-relative: %s" % doc["terrain"]["file"])

	# reload the whole document through JSON: everything comes back, masks are loaded from the PNGs
	var copy: Dictionary = JSON.parse_string(JSON.stringify(doc))
	var view2 := MapView.new()
	view2.size = Vector2(800, 600)
	add_child(view2)
	view2.set_map(copy)
	await frames(3)
	check(view2.terrain.dominant_at(Vector2(1000, 2500)) == 1, "terrain restored from its PNG")
	check(view2.cave.is_open(Vector2(3000, 2300)), "cave restored from its PNG")
	view2.refresh_cave_walls()
	check(view2.derived_walls().size() == 1, "cave walls derived after loading")
	for kind in MapView.DECOR_KINDS:
		check(view2.decor_ids(kind).size() == 1, "reloaded " + kind)
	# switching to another map drops the painted layers
	view2.set_map(Model.map("Empty", 1000, 1000))
	check(not view2.terrain.is_configured() and not view2.cave.is_configured() and view2.derived_walls().is_empty(), "new map starts clean")
	view2.queue_free()

	# remove + rebuild
	for kind in MapView.DECOR_KINDS:
		var arr: Array = doc[MapView.ALL_ARRAYS[kind]]
		var id := str(arr[0]["id"])
		arr.clear()
		view.remove_item(kind, id)
		check(view.get_item_node(kind, id) == null, kind + " removed")
	doc["paths"].append(road)
	view.rebuild()
	check(view.decor_ids("path").size() == 1 and view.terrain.dominant_at(Vector2(1000, 2500)) == 1, "rebuild keeps painted terrain and re-creates items")
	doc["cave"]["enabled"] = false
	view.update_cave()
	check(view.derived_walls().is_empty(), "disabling the cave removes its walls")
	MapAssets.unregister("trace-tex")
	view.queue_free()

# ---------------------------------------------------------------- performance

func test_big_map() -> void:
	# 200 x 200 cells
	var t := MapTerrain.new()
	add_child(t)
	var cfg := Model.terrain()
	cfg["enabled"] = true
	var t0 := Time.get_ticks_usec()
	t.setup(cfg, Vector2(20000, 20000), 100.0)
	var alloc_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(t.tex_size == Vector2i(1600, 1600) and t.chunk_count() == 169, "200x200 cells: %s texels, %d chunks" % [t.tex_size, t.chunk_count()])
	t0 = Time.get_ticks_usec()
	var p := Vector2(3000, 3000)
	for i in 100:
		var q := p + Vector2(60, 25)
		t.paint_stroke(p, q, 1 + i % 6, 3.0, 0.6, 0.8)
		p = q
	var stroke_ms := (Time.get_ticks_usec() - t0) / 100000.0
	t0 = Time.get_ticks_usec()
	t.flush()
	var flush_ms := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	var n := t.flood_fill(Vector2(15000, 15000), 2)
	var flood_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(n > 30000, "flood fill of the open base on the big map (%d cells)" % n)
	t0 = Time.get_ticks_usec()
	t.flush()
	var full_flush_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var c := MapCave.new()
	add_child(c)
	var cc := Model.cave()
	cc["enabled"] = true
	c.setup(cc, Vector2(20000, 20000), 100.0)
	for i in 40:
		c.dig_stroke(Vector2(1000 + i * 400, 2000 + (i % 5) * 900), Vector2(1400 + i * 400, 2000 + ((i + 1) % 5) * 900), 2.0)
	t0 = Time.get_ticks_usec()
	var loops := c.contours()
	var contour_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(loops.size() >= 1, "big cave contours")
	print("  PERF 200x200 cells: terrain alloc %.1f ms · brush segment (r = 3 cells) %.2f ms · upload after stroke %.1f ms · flood fill %.1f ms (+ full upload %.1f ms) · cave contour (800x800 mask) %.1f ms, %d loops" % [alloc_ms, stroke_ms, flush_ms, flood_ms, full_flush_ms, contour_ms, loops.size()])
	check(stroke_ms < 8.0, "brush segment stays interactive (%.2f ms)" % stroke_ms)
	t.queue_free()
	c.queue_free()
	await frames(1)
