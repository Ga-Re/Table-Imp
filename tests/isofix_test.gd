extends Node
## Wave 11 iso-fix — regression tests for the review findings of step "iso" (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/isofix_test.gd
## (1) vertex positions: cell_of keeps the row parity of a vertex token (iso ↓ runs straight, px 93.7 + odd offsets) and
##     vertex-to-vertex measures are exact (iso and square)
## (2) radii in cells are FLOOR radii on iso: MapVision range / darkvision / lights, MapLight's projected light, MapSound
##     distances, the fog brush, the light / sound gizmo rings — square maps unchanged
## (3) Play arrow keys on a multi-selection on iso keep the formation
## (4) doors on iso: a click door of N cells is N floor cells; snap switch / step chips disabled with the reason
## (5) building / floor / roof / water rectangles + ellipses follow the iso lattice (stored as polygons); square unchanged
## (6) Play duplicates on iso land on the neighbouring diamond (one cell)
## (7) the drag distance label sits above a big dragged token (drawn by the footprint node above the token)

var failures := 0
var _checks := 0
var _n := 0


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


func grid_of(type: String, px: float = 100.0, off: Vector2 = Vector2.ZERO) -> Dictionary:
	var g := Model.grid()
	g["type"] = type
	g["px"] = px
	g["offset"] = [off.x, off.y]
	return g


func run() -> void:
	await Library.wait_idle()
	_test_1_vertices()
	_test_2_maths()
	await _test_2_view()
	await _test_play()
	await _test_editor()
	Play.stop()
	await frames(2)
	print("isofix_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d failures" % failures])

# ---------------------------------------------------------------- (1)

func _test_1_vertices() -> void:
	# the reviewer's probe: a size-2 token on vertex (i, 3), px 93.7, ↓ six times → x stays within half a diamond
	for off: Vector2 in [Vector2.ZERO, Vector2(33.3, 11.1), Vector2(12.345, 6.789), Vector2(13.25, -7.5)]:
		for px: float in [93.7, 100.0, 70.0, 141.5]:
			var g := grid_of("iso", px, off)
			var drift := 0
			var back := 0
			var bad_measure := 0
			for i in range(-6, 7):
				for j in range(-6, 7):
					var v := MapGeo.snap_center(MapGeo.iso_from_ab(Vector2(i, j), g) + Vector2(0.3, 0.2), g, 2.0)
					var p := v
					var maxdx := 0.0
					for k in 8:
						p = MapGeo.step_cell(p, Vector2i(0, 1), g)
						maxdx = maxf(maxdx, absf(p.x - v.x))
					if maxdx > px * 0.5 + 0.01:
						drift += 1
					var q := MapGeo.step_cell(MapGeo.step_cell(v, Vector2i(0, 1), g), Vector2i(0, 1), g)
					if q.distance_to(v + Vector2(0, px * MapGeo.ISO_H)) > 0.05:
						back += 1
					for d: Vector2i in [Vector2i(3, 0), Vector2i(0, 3), Vector2i(2, 2), Vector2i(-3, 1), Vector2i(1, -4)]:
						var w := MapGeo.snap_center(MapGeo.iso_from_ab(Vector2(i + d.x, j + d.y), g) + Vector2(-0.2, 0.3), g, 2.0)
						if absf(float(MapGeo.measure(v, w, g)["cells"]) - maxi(absi(d.x), absi(d.y))) > 0.01:
							bad_measure += 1
			check(drift == 0, "(1) iso px %s off %s: no vertex token drifts sideways on ↓×8 (%d of 169)" % [px, off, drift])
			check(back == 0, "(1) iso px %s off %s: ↓↓ from a vertex = one diamond height straight down (%d of 169)" % [px, off, back])
			check(bad_measure == 0, "(1) iso px %s off %s: vertex-to-vertex measures exact (%d of 845 wrong)" % [px, off, bad_measure])
			var sq := grid_of("square", px, off)
			var bad_sq := 0
			for i in range(-6, 7):
				for j in range(-6, 7):
					var a := MapGeo.snap_center(off + Vector2(i, j) * px + Vector2(0.3, 0.2), sq, 2.0)
					var b := MapGeo.snap_center(off + Vector2(i + 2, j - 3) * px + Vector2(-0.2, 0.3), sq, 2.0)
					if absf(float(MapGeo.measure(a, b, sq)["cells"]) - 3.0) > 0.01:
						bad_sq += 1
			check(bad_sq == 0, "(1) square px %s off %s: vertex-to-vertex measures exact (%d of 169 wrong)" % [px, off, bad_sq])
	# the exact probe sequence: (−140.55, 70.27) ↓ alternates within ±46.85
	var g2 := grid_of("iso", 93.7)
	var p2 := MapGeo.snap_center(MapGeo.iso_from_ab(Vector2(0, 3), g2) + Vector2(1, 1), g2, 2.0)
	var x0 := p2.x
	for k in 6:
		p2 = MapGeo.step_cell(p2, Vector2i(0, 1), g2)
		check(absf(p2.x - x0) <= 46.86, "(1) probe ↓ #%d stays within half a diamond (x %s)" % [k + 1, p2.x])
	# a point really inside a cell is never moved to the next one (the tolerance is tiny)
	check(MapGeo.cell_of(Vector2(99.9, 50), grid_of("square")) == Vector2i(0, 0), "(1) 0.1 px before a line stays in its cell")
	check(MapGeo.cell_of(Vector2(99.99999, 50), grid_of("square")) == Vector2i(1, 0), "(1) float noise on a line counts as on the line")

# ---------------------------------------------------------------- (2) maths

func _test_2_maths() -> void:
	var g := grid_of("iso", 100.0, Vector2(37, 11))
	var gb := MapGeo.ground_basis(g)
	check(MapGeo.ground_basis(grid_of("square")) == Transform2D.IDENTITY and MapGeo.ground_basis(grid_of("hex_h")) == Transform2D.IDENTITY, "(2) ground basis = identity off iso")
	for p: Vector2 in [Vector2(10, 20), Vector2(-50, 80), Vector2(300, -10)]:
		nearv(MapGeo.from_ground(MapGeo.to_ground(Vector2(37, 11), g) + p, g), Vector2(37, 11) + gb.basis_xform(p), "(2) ground basis = the linear part of from_ground")
	var c := Vector2(500, 400)
	var bc := MapGeo.basis_circle(c, 300.0, gb, 48)
	var gc := MapGeo.ground_circle(c, 300.0, g, 48)
	var maxx := 0.0
	var maxy := 0.0
	for i in bc.size():
		near(MapGeo.ground_dist(bc[i], c, g), 300.0, "(2) basis circle point at ground distance r", 0.01)
		maxx = maxf(maxx, absf(bc[i].x - c.x))
		maxy = maxf(maxy, absf(bc[i].y - c.y))
	near(maxx, 300.0 * sqrt(0.5), "(2) half width r·√½", 0.5)
	near(maxy, 300.0 * sqrt(0.5) * 0.5, "(2) half height r·√½·½", 0.5)
	check(gc.size() == bc.size(), "(2) same shape as ground_circle")
	near(MapGeo.basis_reach(gb), sqrt(0.5), "(2) reach √½")
	# a cone pointing right on the screen points right on the screen (its axis), opening taken on the floor
	var cone := MapGeo.basis_sector(c, 300.0, 0.0, 90.0, gb)
	var tip := Vector2.ZERO
	for q in cone:
		if (q - c).length() > tip.length():
			tip = q - c
	check(absf(tip.normalized().y) < 0.75 and tip.x > 0.0, "(2) a right-pointing cone opens to the right (%s)" % str(tip))
	near(rad_to_deg(MapGeo.ground_angle(PI * 0.5, gb)), 45.0, "(2) screen down = ground 45° (a + b)", 0.01)
	# ground capsule: a band of ellipses
	var cap := MapGeo.ground_capsule(c, c + Vector2(200, 0), 100.0, g)
	check(Geometry2D.is_point_in_polygon(c + Vector2(100, 30), cap) and not Geometry2D.is_point_in_polygon(c + Vector2(100, 60), cap), "(2) iso capsule is flat (2:1)")
	var capsq := MapGeo.ground_capsule(c, c + Vector2(200, 0), 100.0, grid_of("square"))
	check(Geometry2D.is_point_in_polygon(c + Vector2(100, 90), capsq), "(2) square capsule unchanged")
	# MapVision: range / darkvision / lights are floor circles on iso
	var mv := MapVision.new()
	mv.set_walls([], [])
	var bounds := Rect2(-2000, -2000, 5000, 5000)
	var src := [{"id": "t", "pos": c, "range": 600.0, "darkvision": 0.0}]
	var sq_polys := mv.compute(src, [], bounds, false, 100.0)
	check(sq_polys.size() == 1 and _ext(sq_polys[0], c).y > 590.0, "(2) square vision: a 600 px circle")
	mv.set_ground(gb)
	var iso_polys := mv.compute(src, [], bounds, false, 100.0)
	check(iso_polys.size() == 1, "(2) iso vision polygon")
	if iso_polys.size() == 1:
		var e := _ext(iso_polys[0], c)
		near(e.x, 600.0 * sqrt(0.5), "(2) iso vision reaches r·√½ sideways", 2.0)
		near(e.y, 600.0 * sqrt(0.5) * 0.5, "(2) iso vision reaches r·√½·½ down (6 cells, not 12)", 2.0)
	# limited (darkness): darkvision circle + a light, both floor shapes
	var src2 := [{"id": "t", "pos": c, "range": 0.0, "darkvision": 400.0}]
	var lit := [{"key": "L", "pos": c + Vector2(1000, 0), "radius": 300.0, "angle": 360.0, "rotation": 0.0}]
	var dk := mv.compute(src2, lit, bounds, true, 100.0)
	var own := PackedVector2Array()
	var lp := PackedVector2Array()
	for poly in dk:
		if Geometry2D.is_point_in_polygon(c, poly):
			own = poly
		elif Geometry2D.is_point_in_polygon(c + Vector2(1000, 0), poly):
			lp = poly
	check(own.size() >= 3 and lp.size() >= 3, "(2) darkvision + light polygons")
	if own.size() >= 3:
		near(_ext(own, c).y, 400.0 * sqrt(0.5) * 0.5, "(2) darkvision is a floor circle", 2.0)
	if lp.size() >= 3:
		near(_ext(lp, c + Vector2(1000, 0)).x, 300.0 * sqrt(0.5), "(2) a light's vision area is a floor circle", 2.0)
		near(_ext(lp, c + Vector2(1000, 0)).y, 300.0 * sqrt(0.5) * 0.5, "(2) … half as high", 2.0)
	# sounds: floor distance
	var sd := {"radius": 6.0, "volume": 1.0, "trigger": "proximity", "easing": false, "enabled": true}
	check(float(MapSound.gain_for(sd, c, 600.0, PackedVector2Array([c + Vector2(0, 400)]), [])["gain"]) > 0.0, "(2) square: a listener 400 px below hears a 6-cell sound")
	check(float(MapSound.gain_for(sd, c, 600.0, PackedVector2Array([c + Vector2(0, 400)]), [], gb)["gain"]) == 0.0, "(2) iso: 400 px below is 11.3 cells on the floor — silent")
	check(float(MapSound.gain_for(sd, c, 600.0, PackedVector2Array([c + Vector2(300, 0)]), [], gb)["gain"]) > 0.0, "(2) iso: 300 px across (4.2 cells) is heard")


# largest |dx|, |dy| of a polygon around c
func _ext(poly: PackedVector2Array, c: Vector2) -> Vector2:
	var e := Vector2.ZERO
	for q in poly:
		e = Vector2(maxf(e.x, absf(q.x - c.x)), maxf(e.y, absf(q.y - c.y)))
	return e

# ---------------------------------------------------------------- (2) MapView: light nodes, fog brush, gizmos

func _test_2_view() -> void:
	# MapLight under a rotated, scaled parent: the projected light is the floor ellipse, cones point along the screen dir
	var gb := MapGeo.ground_basis(grid_of("iso"))
	var parent := Node2D.new()
	parent.rotation = 0.7
	parent.scale = Vector2(2, 2)
	add_child(parent)
	var ml := MapLight.new()
	parent.add_child(ml)
	ml.setup(Model.fill({"bright": 2.0, "dim": 4.0}, Model.light()), 100.0)
	ml.set_ground(gb)
	var G := ml.light.global_transform
	var want := gb * Transform2D(0.0, Vector2(2, 2), 0.0, Vector2.ZERO)
	# same ellipse: G·Gᵀ = W·Wᵀ
	var gg := Vector3(G.x.x * G.x.x + G.y.x * G.y.x, G.x.x * G.x.y + G.y.x * G.y.y, G.x.y * G.x.y + G.y.y * G.y.y)
	var ww := Vector3(want.x.x * want.x.x + want.y.x * want.y.x, want.x.x * want.x.y + want.y.x * want.y.y, want.x.y * want.x.y + want.y.y * want.y.y)
	check(gg.distance_to(ww) < 0.001, "(2) a round light under a rotated parent = the floor ellipse (%s vs %s)" % [gg, ww])
	parent.rotation = 1.3
	await frames(1)
	G = ml.light.global_transform
	gg = Vector3(G.x.x * G.x.x + G.y.x * G.y.x, G.x.x * G.x.y + G.y.x * G.y.y, G.x.y * G.x.y + G.y.y * G.y.y)
	check(gg.distance_to(ww) < 0.001, "(2) … and stays the floor ellipse when the parent turns")
	ml.setup(Model.fill({"bright": 2.0, "dim": 4.0, "angle": 60.0, "rotation": 0.0}, Model.light()), 100.0)
	G = ml.light.global_transform
	var axis := G.basis_xform(Vector2(1, 0)).normalized()
	nearv(axis, Vector2.from_angle(1.3), "(2) a cone's axis keeps its screen direction (parent rotation)", 0.001)
	ml.set_ground(Transform2D.IDENTITY)
	near(ml.light.rotation, 0.0, "(2) identity basis: the old plain rotation")
	check(ml.light.scale.is_equal_approx(Vector2.ONE), "(2) identity basis: no light scale")
	parent.queue_free()
	# MapView on an iso map: light nodes get the basis, fog brush = floor capsule, gizmo ring = ellipse
	var doc := Model.map("Iso fog", 3000, 2000)
	doc["grid"] = grid_of("iso", 100.0)
	doc["fog"]["enabled"] = true
	doc["fog"]["mode"] = "manual"
	var l := Model.light()
	l["id"] = "L1"
	l["pos"] = [800, 600]
	l["dim"] = 4.0
	l["bright"] = 2.0
	doc["lights"].append(l)
	var s := Model.sound()
	s["id"] = "S1"
	s["pos"] = [900, 600]
	doc["sounds"].append(s)
	var view := MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	await frames(1)
	view.set_map(doc)
	await frames(3)
	var ln := view.get_item_node("light", "L1") as MapLight
	check(ln != null and ln.get_ground() == gb, "(2) MapView hands the iso ground basis to its lights")
	var sn := view.get_item_node("sound", "S1") as MapSound
	check(sn != null and sn.ground == gb, "(2) … and to its sounds")
	check(view.vision.ground == gb, "(2) … and to the vision")
	var c := Vector2(1500, 1000)
	view.fog_brush(c, c, 800.0, true)
	check(view.fog.is_revealed(c + Vector2(450, 0)), "(2) iso fog brush: 450 px across (636 ground px) revealed")
	check(not view.fog.is_revealed(c + Vector2(680, 0)), "(2) iso fog brush: 680 px across (962 ground px) closed")
	check(view.fog.is_revealed(c + Vector2(0, 240)), "(2) iso fog brush: 240 px down (679 ground px) revealed")
	check(not view.fog.is_revealed(c + Vector2(0, 330)), "(2) iso fog brush: 330 px down (933 ground px) closed — was revealed by a screen circle")
	# switching the grid to square: everything back to screen circles
	view.get_map()["grid"]["type"] = "square"
	view.update_grid()
	await frames(2)
	check(ln.get_ground() == Transform2D.IDENTITY and view.vision.ground == Transform2D.IDENTITY, "(2) square grid: identity basis again")
	view.fog_brush(c + Vector2(0, -400), c + Vector2(0, -400), 300.0, true)
	check(view.fog.is_revealed(c + Vector2(0, -150)), "(2) square fog brush unchanged (a circle)")
	view.queue_free()
	await frames(1)

# ---------------------------------------------------------------- (3) (6) (7) Play

func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("ISOFIX %s %d" % [title, _n])
	var se := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _test_play() -> void:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color.BURLYWOOD)
	MapAssets.register_texture("isofix-crate", ImageTexture.create_from_image(img))
	var doc := Model.map("Iso play fix", 2000, 1400)
	doc["grid"] = grid_of("iso", 100.0, Vector2(1000, 0))
	var og := Model.token("Ogre")
	og["id"] = "ogre"
	og["size"] = 2.0
	og["pos"] = Store.arr(MapGeo.iso_from_ab(Vector2(12, 3), doc["grid"]))
	doc["tokens"].append(og)
	var sc := _scene("P", doc)
	Play.start_scene(sc)
	await frames(2)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 860)
	add_child(pv)
	await frames(4)
	var v := Play.get_view()
	var g := v.get_grid()
	var items := Play.items
	# (3) two props in diamonds of different rows, ↓ moves both by the same step
	var pa := MapGeo.cell_center(Vector2i(6, 4), g)
	var pb := MapGeo.cell_center(Vector2i(7, 4), g)
	var A := items.place("isofix-crate", pa, "prop")
	var B := items.place("isofix-crate", pb, "prop")
	var ida := str(A["id"])
	var idb := str(B["id"])
	var a0 := Store.v2(items.find(ida).get("pos"))
	var b0 := Store.v2(items.find(idb).get("pos"))
	items.select([ida, idb])
	for k in 3:
		items.nudge(Vector2i(0, 1))
		var a1 := Store.v2(items.find(ida).get("pos"))
		var b1 := Store.v2(items.find(idb).get("pos"))
		nearv(b1 - a1, b0 - a0, "(3) ↓ #%d keeps the formation of two pictures" % (k + 1))
	var a3 := Store.v2(items.find(ida).get("pos"))
	check(absf(a3.x - a0.x) <= 50.01 and absf(a3.y - a0.y - 75.0) < 0.01, "(3) the lead still runs straight down (%s → %s)" % [a0, a3])
	items.nudge(Vector2i(1, 0))
	nearv(Store.v2(items.find(idb).get("pos")) - Store.v2(items.find(ida).get("pos")), b0 - a0, "(3) → keeps the formation too")
	# (6) a duplicate lands on the neighbouring diamond (one 5e cell), not three away
	var ap := Store.v2(items.find(ida).get("pos"))
	var made := items.duplicate_items([ida])
	check(made.size() == 1, "(6) one copy")
	if made.size() == 1:
		var dp := Store.v2(items.find(made[0]).get("pos"))
		near(float(MapGeo.measure(ap, dp, g)["cells"]), 1.0, "(6) the copy is one cell away (%s → %s)" % [ap, dp])
		nearv(dp, ap + Vector2(100, 0), "(6) the copy is the next diamond to the right")
		nearv(dp, MapGeo.cell_center(MapGeo.cell_of(dp, g), g), "(6) the copy sits in a diamond centre")
	# (7) the drag label of the size-2 ogre is above its art
	var tl := pv.get("tools") as PlayTools
	var op := Store.v2(Play.find_token("ogre").get("pos"))
	tl.set("_press_token", "ogre")
	tl.set("_drag_start", op)
	tl.set("_drag_pos", op + Vector2(0, 100))
	tl.set("_dragging", true)
	var lp := tl.drag_label_pos()
	var tn := v.get_token_node("ogre")
	check(tn != null and lp.y < tn.position.y - tn.get_radius_px(), "(7) the label is above the dragged token's art (%s, token %s r %s)" % [lp, tn.position if tn else Vector2.ZERO, tn.get_radius_px() if tn else 0.0])
	tl.set("_dragging", false)
	check(tl.drag_label_pos() == Vector2.INF, "(7) no label without a drag")
	pv.queue_free()
	Play.claim_view(null)
	await frames(2)
	# square map: duplicates keep the old offset (one cell right and down)
	var sqd := Model.map("Square dup", 2000, 1400)
	var sc2 := _scene("Q", sqd)
	Play.start_scene(sc2)
	await frames(3)
	var C := Play.items.place("isofix-crate", Vector2(450, 450), "prop")
	var cp := Store.v2(Play.items.find(str(C["id"])).get("pos"))
	var made2 := Play.items.duplicate_items([str(C["id"])])
	if made2.size() == 1:
		nearv(Store.v2(Play.items.find(made2[0]).get("pos")), cp + Vector2(100, 100), "(6) square duplicates unchanged")
	else:
		check(false, "(6) square duplicate made")

# ---------------------------------------------------------------- (4) (5) editor

func _test_editor() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1800, 1100)
	await frames(1)
	var doc := Model.map("Iso edit fix", 3000, 2000)
	doc["grid"] = grid_of("iso", 100.0)
	ed.load_doc(doc)
	await frames(1)
	var g: Dictionary = ed.doc["grid"]
	# (4) a click door on a lattice wall: width 1 = 1 floor cell
	var wa := MapGeo.iso_from_ab(Vector2(10, 4), g)
	var wb := MapGeo.iso_from_ab(Vector2(16, 4), g)
	var w := Model.wall("solid")
	EdOps.set_pts(w, PackedVector2Array([wa, wb]))
	ed.add_items("w", [{"kind": "wall", "item": w}])
	ed.set_tool("door")
	var mid := (wa + wb) * 0.5
	var o: Dictionary = ed.tool.call("opening", str(w["id"]), mid, mid)
	check(not o.is_empty(), "(4) an opening on the lattice wall")
	if not o.is_empty():
		near(MapGeo.ground_dist(o["a"], o["b"], g) / 100.0, 1.0, "(4) the click door is 1 floor cell long", 0.002)
		near(float(o["cells"]), 1.0, "(4) and says 1 cell", 0.002)
		near((o["a"] as Vector2).distance_to(o["b"]), wa.distance_to(MapGeo.iso_from_ab(Vector2(11, 4), g)), "(4) = one diamond edge on the screen", 0.05)
	ed.tool.set("default_width", 2.0)
	var o2: Dictionary = ed.tool.call("opening", str(w["id"]), mid, mid)
	if not o2.is_empty():
		near(float(o2["cells"]), 2.0, "(4) width 2 = 2 floor cells", 0.002)
	ed.tool.set("default_width", 1.0)
	# a wall across the lattice (screen-vertical): 1 floor cell = a quarter diamond height … ×2 = 0.5 · px · ½ … check by floor
	var o3 := EdDoors.opening_on_wall(PackedVector2Array([Vector2(500, 300), Vector2(500, 900)]), false, Vector2(500, 600), Vector2(500, 600), g, {"width": 1.0, "snap": true})
	near(MapGeo.ground_dist(o3["a"], o3["b"], g), 100.0, "(4) on any wall direction the door is 1 floor cell", 0.05)
	check(not bool(o3["snapped"]), "(4) iso openings are never snapped")
	# square unchanged: a click door unsnapped = 1 cell of screen px
	var o4 := EdDoors.opening_on_wall(PackedVector2Array([Vector2(0, 50), Vector2(1000, 50)]), false, Vector2(433, 50), Vector2(433, 50), grid_of("square"), {"width": 1.0, "snap": false})
	near((o4["a"] as Vector2).distance_to(o4["b"]), 100.0, "(4) square click door unchanged")
	# the snapping controls are off on iso, with the reason
	var box := VBoxContainer.new()
	add_child(box)
	ed.tool.build_options(box)
	var snap_cb: CheckBox = null
	var chips: Array[BaseButton] = []
	for n in box.find_children("*", "BaseButton", true, false):
		if n is CheckBox and (n as CheckBox).text == I18n.t("Snap to the grid"):
			snap_cb = n
		if n is Button and (n as Button).text in [I18n.t("Whole cells"), I18n.t("Half cells")]:
			chips.append(n)
	check(snap_cb != null and snap_cb.disabled and snap_cb.tooltip_text == I18n.t(MapGeo.WHY_ISO_DOORS), "(4) 'Snap to the grid' disabled with the reason")
	check(chips.size() == 2 and chips.all(func(b: BaseButton) -> bool: return b.disabled and b.tooltip_text == I18n.t(MapGeo.WHY_ISO_DOORS)), "(4) Whole / Half cells disabled with the reason")
	box.queue_free()
	# (5) building: walls along the lattice (the reviewer's drag)
	ed.set_tool("building")
	var v1 := MapGeo.iso_from_ab(Vector2(2, 2), g)
	var v2 := MapGeo.iso_from_ab(Vector2(6, 2), g) + Vector2(0, 150)
	var bid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([v1, v2]))
	check(not bid.is_empty(), "(5) a building on iso")
	var walls := 0
	for wl in ed.doc["walls"]:
		if str(wl.get("group", "")) != "":
			walls += 1
			for p in EdOps.pts(wl):
				nearv(MapGeo.lattice_node(p, g), p, "(5) building wall corner on a diamond vertex", 0.05)
	check(walls >= 1, "(5) the building has its vision wall")
	var room: PackedVector2Array = ed.get_tool("room").call("room_outline", v1, v2)
	var bshape := {}
	for sh in ed.doc["shapes"]:
		if str(sh.get("group", "")) != "":
			bshape = sh
	check(str(bshape.get("kind", "")) == "polygon", "(5) the building floor is a polygon")
	var bp := MapItems.points(bshape)
	for q in room:
		var hit := false
		for p in bp:
			if p.distance_to(q) < 0.05:
				hit = true
		check(hit, "(5) the building floor = the room tool's outline for the same drag (%s)" % q)
	# floor tool: rectangle + ellipse on the floor, also through the real gesture
	ed.set_tool("floor")
	ed.tool.set("shape", "rect")
	var fid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([v1, v2]))
	var fs := ed.find("shape", fid)
	check(str(fs.get("kind", "")) == "polygon" and MapItems.points(fs).size() == 4, "(5) floor rectangle = a 4-corner floor polygon")
	for p in MapItems.points(fs):
		nearv(MapGeo.lattice_node(p, g), p, "(5) floor corner on a diamond vertex", 0.05)
	var n0 := (ed.doc["shapes"] as Array).size()
	ed.tool.on_press(MapGeo.iso_from_ab(Vector2(10, 10), g), {})
	ed.tool.on_move(MapGeo.iso_from_ab(Vector2(13, 12), g), {})
	ed.tool.on_release(MapGeo.iso_from_ab(Vector2(13, 12), g), {})
	check((ed.doc["shapes"] as Array).size() == n0 + 1, "(5) the floor gesture made one shape")
	var gs: Dictionary = ed.doc["shapes"][n0] if (ed.doc["shapes"] as Array).size() > n0 else {}
	check(str(gs.get("kind", "")) == "polygon", "(5) the dragged floor rectangle is a polygon")
	for p in MapItems.points(gs):
		nearv(MapGeo.lattice_node(p, g), p, "(5) dragged floor corner on a diamond vertex", 0.05)
	ed.tool.set("shape", "ellipse")
	var eid: String = ed.tool.call("add_shape", "ellipse", PackedVector2Array([MapGeo.iso_from_ab(Vector2(0, 10), g), MapGeo.iso_from_ab(Vector2(4, 14), g)]))
	var es := ed.find("shape", eid)
	var ec := MapGeo.iso_from_ab(Vector2(2, 12), g)
	check(str(es.get("kind", "")) == "polygon" and MapItems.points(es).size() >= 16, "(5) floor ellipse = a polygon")
	for p in MapItems.points(es):
		near(MapGeo.ground_dist(p, ec, g), 200.0, "(5) floor ellipse points on the floor circle", 0.1)
	# roof: flat, on the lattice
	ed.set_tool("roof")
	var rid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([v1, v2]))
	var rf := ed.find("roof", rid)
	check(str(rf.get("kind", "")) == "polygon" and str(rf.get("style", "")) == "flat", "(5) an iso roof rectangle is a flat polygon roof")
	# water rectangle: sharp polygon
	ed.set_tool("water")
	var wid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([v1, v2]))
	var wt := ed.find("water", wid)
	check(str(wt.get("kind", "")) == "polygon" and is_zero_approx(Store.f(wt.get("smooth", 1.0))), "(5) an iso water rectangle is a sharp polygon")
	# square map: unchanged box items
	ed.load_doc(Model.map("Square fix", 3000, 2000))
	await frames(1)
	ed.set_tool("floor")
	var sid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([Vector2(100, 100), Vector2(400, 300)]))
	check(str(ed.find("shape", sid).get("kind", "")) == "rect", "(5) square floor rectangles stay rect items")
	ed.set_tool("roof")
	var rid2: String = ed.tool.call("add_shape", "rect", PackedVector2Array([Vector2(100, 100), Vector2(400, 300)]))
	check(str(ed.find("roof", rid2).get("kind", "")) == "rect", "(5) square roofs stay rect (gable / hip)")
	ed.queue_free()
	await frames(1)
