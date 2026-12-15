extends Node
## Wave 11 iso (step 6 of 6) — the "iso" grid type complete for play (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/iso_test.gd
## (A) MapGeo iso maths: ground plane round trips, cell_of / cell_center, snap_point (full / half / quarter),
##     snap_center + footprints for sizes ½ … 4, step_cell (D17 neighbour step, every diamond reachable, straight runs),
##     measure (5e / 5-10-5 / Manhattan / straight line) — and square / hex unchanged
## (B) areas on the ground: ground_circle, footprint polygons, Play templates (circle / cone / cube) + save targets,
##     "reveal here", the remote fog circle, editor measure templates
## (C) doors: no snapping on iso (reason shown), square / hex unchanged
## (D) Play: arrow keys move a token / picture one diamond, token drop snapping by size, encounter placement on diamonds
## (E) editor: grid type options (Isometric), grid tool info / note, snapping of tools, token tool, door tool note,
##     status bar cell, "Align to grid" door action refused with the reason
## (F) library thumbnails draw the iso lattice; TV 1:1 text names the diamond width; old maps unchanged

var failures := 0
var _checks := 0
var _dir := ""
var _n := 0
var pv: Control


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


func iso(px: float = 100.0, off: Vector2 = Vector2.ZERO) -> Dictionary:
	var g := Model.grid()
	g["type"] = "iso"
	g["px"] = px
	g["offset"] = [off.x, off.y]
	return g


func run() -> void:
	await Library.wait_idle()
	_test_a_maths()
	_test_b_areas()
	_test_c_doors()
	_dir = App.cache_dir("iso_test")
	await _test_d_play()
	await _test_e_editor()
	_test_f_library_tv_old()
	Play.stop()
	await frames(2)
	if pv != null and is_instance_valid(pv):
		pv.queue_free()
		await frames(2)
	print("iso_test: %d checks, %s" % [_checks, "ok" if failures == 0 else "%d FAILED" % failures])


# ---------------------------------------------------------------- (A)

func _test_a_maths() -> void:
	for px: float in [100.0, 70.0, 141.5]:
		for off: Vector2 in [Vector2.ZERO, Vector2(13.25, -7.5)]:
			var g := iso(px, off)
			var h := px * MapGeo.ISO_H
			# ground round trip
			for p: Vector2 in [Vector2(0, 0), Vector2(123.4, 56.7), Vector2(-301.0, 812.0)]:
				nearv(MapGeo.from_ground(MapGeo.to_ground(p, g), g), p, "(A) ground round trip px=%s" % px)
			nearv(MapGeo.to_ground(off, g), off, "(A) the offset is a fixed point")
			# one ground cell along x = one step a+1 = (w/2, h/2) on the screen
			nearv(MapGeo.from_ground(off + Vector2(px, 0), g) - off, Vector2(px * 0.5, h * 0.5), "(A) ground x = lattice a")
			nearv(MapGeo.from_ground(off + Vector2(0, px), g) - off, Vector2(-px * 0.5, h * 0.5), "(A) ground y = lattice b")
			# cell centre / cell_of round trip + snap_point
			for i in range(-3, 4):
				for j in range(-3, 4):
					var c := Vector2i(i, j)
					var cc := MapGeo.cell_center(c, g)
					check(MapGeo.cell_of(cc, g) == c, "(A) cell_of(cell_center) %s px=%s" % [str(c), px])
					nearv(MapGeo.snap_center(cc + Vector2(px * 0.1, h * 0.05), g, 1.0), cc, "(A) size-1 snap into the diamond centre %s" % str(c))
					var top := MapGeo.cell_polygon(c, g)[0]
					nearv(MapGeo.snap_point(top + Vector2(px * 0.05, h * 0.05), g, "full"), top, "(A) full snap = diamond vertex")
					nearv(MapGeo.snap_point(cc + Vector2(px * 0.02, 0), g, "half"), cc, "(A) half snap reaches the centre")
					# edge midpoint (top → right vertex) with half snapping
					var right := MapGeo.cell_polygon(c, g)[1]
					var mid := (top + right) * 0.5
					nearv(MapGeo.snap_point(mid + Vector2(0, h * 0.04), g, "half"), mid, "(A) half snap reaches the edge midpoint")
					nearv(MapGeo.snap_point(mid + Vector2(0, h * 0.04), g, "full"), top if mid.distance_to(top) < mid.distance_to(right) else MapGeo.snap_point(mid + Vector2(0, h * 0.04), g, "full"), "(A) full snap = a vertex")
					check(MapGeo.snap_point(cc + Vector2(px * 0.02, 0), g, "none") == cc + Vector2(px * 0.02, 0), "(A) snap none = unchanged")
			# quarter snap: a quarter-diamond point
			var q := MapGeo.from_ground(off + Vector2(px * 0.25, px * 0.75), g)
			nearv(MapGeo.snap_point(q + Vector2(1, 0.5), g, "quarter"), q, "(A) quarter snap")
			# even footprints sit on a vertex, odd ones in a centre, < 1 in a quarter diamond centre
			var p0 := MapGeo.cell_center(Vector2i(2, 1), g) + Vector2(3, 2)
			var s2 := MapGeo.snap_center(p0, g, 2.0)
			nearv(MapGeo.lattice_node(s2, g), s2, "(A) size 2 sits on a vertex")
			var s3 := MapGeo.snap_center(p0, g, 3.0)
			nearv(MapGeo.cell_center(MapGeo.cell_of(s3, g), g), s3, "(A) size 3 sits in a centre")
			var sh := MapGeo.snap_center(p0, g, 0.5)
			var ab := MapGeo.iso_ab(sh, g) * 2.0
			near(ab.x - floorf(ab.x), 0.5, "(A) size ½ in a quarter-diamond centre (a)")
			near(ab.y - floorf(ab.y), 0.5, "(A) size ½ in a quarter-diamond centre (b)")
			# footprints: N × N diamonds, the block's centre is the snapped centre
			for n: int in [1, 2, 3, 4]:
				var sc := MapGeo.snap_center(p0, g, float(n))
				var cells := MapGeo.footprint_cells(sc, g, float(n))
				check(cells.size() == n * n, "(A) footprint %d has %d cells" % [n, cells.size()])
				var sum := Vector2.ZERO
				for cl in cells:
					sum += MapGeo.cell_center(cl, g)
				nearv(sum / float(cells.size()), sc, "(A) footprint %d is centred on the snapped centre" % n)
				var poly := MapGeo.footprint_polygon(sc, g, float(n))
				check(poly.size() == 4, "(A) footprint polygon has 4 corners")
				near(poly[1].x - poly[3].x, n * px, "(A) footprint %d is %d diamonds wide" % [n, n])
				near(poly[2].y - poly[0].y, n * h, "(A) footprint %d is %d diamonds high" % [n, n])
				for cl in cells:
					check(Geometry2D.is_point_in_polygon(MapGeo.cell_center(cl, g), poly), "(A) footprint polygon contains its cells")
			# step_cell: every press = one diamond (5e), left/right = one width, straight up/down after two presses
			var start := MapGeo.cell_center(Vector2i(0, 0), g) + Vector2(2, 1)
			nearv(MapGeo.step_cell(start, Vector2i(1, 0), g) - start, Vector2(px, 0), "(A) right = one diamond width")
			nearv(MapGeo.step_cell(start, Vector2i(-1, 0), g) - start, Vector2(-px, 0), "(A) left = one diamond width")
			for dir: Vector2i in [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
				var a := start
				var b := MapGeo.step_cell(a, dir, g)
				var ca := MapGeo.cell_of(a, g)
				var cb := MapGeo.cell_of(b, g)
				check(absi(ca.x - cb.x) + absi(ca.y - cb.y) == 1, "(A) %s steps to an EDGE neighbour (%s → %s)" % [str(dir), str(ca), str(cb)])
				near(MapGeo.measure(a, b, g)["cells"], 1.0, "(A) one press = one cell (5e)")
				nearv(b - MapGeo.cell_center(cb, g), a - MapGeo.cell_center(ca, g), "(A) the offset from the centre is kept")
			for dir2: Vector2i in [Vector2i(0, 1), Vector2i(0, -1)]:
				for row_start: Vector2i in [Vector2i(0, 0), Vector2i(1, 0)]:
					var a2 := MapGeo.cell_center(row_start, g)
					var b2 := MapGeo.step_cell(MapGeo.step_cell(a2, dir2, g), dir2, g)
					nearv(b2 - a2, Vector2(0, dir2.y * h), "(A) two presses %s run straight (row parity %d)" % [str(dir2), (row_start.x + row_start.y) % 2])
					nearv(MapGeo.step_cell(MapGeo.step_cell(a2, dir2, g), -dir2, g), a2, "(A) down then up returns")
			# every diamond in a block is reachable with the four arrows (BFS)
			var seen := {Vector2i(0, 0): true}
			var queue: Array[Vector2i] = [Vector2i(0, 0)]
			while not queue.is_empty():
				var c0: Vector2i = queue.pop_front()
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nc := MapGeo.cell_of(MapGeo.step_cell(MapGeo.cell_center(c0, g), d, g), g)
					if absi(nc.x) <= 3 and absi(nc.y) <= 3 and not seen.has(nc):
						seen[nc] = true
						queue.append(nc)
			check(seen.size() == 49, "(A) arrows reach every diamond of a 7 × 7 block (%d)" % seen.size())
			# measure: diamond steps along the lattice, the square rules
			var m0 := MapGeo.cell_center(Vector2i(0, 0), g)
			var m1 := MapGeo.cell_center(Vector2i(3, 1), g)
			near(MapGeo.measure(m0, m1, g, "chebyshev")["cells"], 3.0, "(A) 5e: max(3, 1)")
			near(MapGeo.measure(m0, m1, g, "manhattan")["cells"], 4.0, "(A) Manhattan 3 + 1")
			near(MapGeo.measure(m0, MapGeo.cell_center(Vector2i(2, 2), g), g, "alternating")["cells"], 3.0, "(A) 5-10-5: 2 diagonals = 3")
			near(MapGeo.measure(m0, m1, g, "euclidean")["cells"], sqrt(10.0), "(A) straight line = ground distance", 0.001)
			near(MapGeo.measure(m0, m0 + Vector2(px, 0), g, "euclidean")["cells"], sqrt(2.0), "(A) one diamond width = √2 cells on the ground", 0.001)
			near(MapGeo.measure(m0, m0 + Vector2(px, 0), g)["cells"], 1.0, "(A) one diamond width = 1 cell (5e diagonal)")
			check(str(MapGeo.measure(m0, m1, g)["text"]) == "15 ft", "(A) text 15 ft (%s)" % str(MapGeo.measure(m0, m1, g)["text"]))
	# square / hex / none unchanged: ground = identity, step / snap / measure as before
	for t: String in ["square", "hex_h", "hex_v", "none"]:
		var gs := Model.grid()
		gs["type"] = t
		gs["px"] = 70.0
		gs["offset"] = [5.0, 9.0]
		var p := Vector2(123.4, 87.6)
		check(MapGeo.to_ground(p, gs) == p and MapGeo.from_ground(p, gs) == p, "(A) %s ground = identity" % t)
		near(MapGeo.ground_dist(p, Vector2(10, 10), gs), p.distance_to(Vector2(10, 10)), "(A) %s ground distance = distance" % t)
		near(MapGeo.measure(p, Vector2(10, 10), gs, "euclidean")["cells"], p.distance_to(Vector2(10, 10)) / 70.0, "(A) %s straight line unchanged" % t)
	var sq := Model.grid()
	sq["px"] = 50.0
	nearv(MapGeo.step_cell(Vector2(25, 25), Vector2i(1, 0), sq), Vector2(75, 25), "(A) square step unchanged")
	nearv(MapGeo.snap_center(Vector2(60, 60), sq, 2.0), Vector2(50, 50), "(A) square size-2 snap unchanged")
	nearv(MapGeo.snap_point(Vector2(60, 60), sq, "full"), Vector2(50, 50), "(A) square full snap unchanged")
	check(MapGeo.footprint_cells(Vector2(50, 50), sq, 2.0).size() == 4, "(A) square footprint 2 = 4 cells")
	check(MapGeo.footprint_cells(Vector2(50, 50), sq, 2.0)[0] == Vector2i(0, 0), "(A) square footprint starts top-left")


# ---------------------------------------------------------------- (B)

func _test_b_areas() -> void:
	var g := iso(100.0, Vector2(20, 10))
	var c := MapGeo.cell_center(Vector2i(4, 2), g)
	var poly := MapGeo.ground_circle(c, 300.0, g, 64)
	var xs := Vector2(INF, -INF)
	var ys := Vector2(INF, -INF)
	for p in poly:
		xs = Vector2(minf(xs.x, p.x), maxf(xs.y, p.x))
		ys = Vector2(minf(ys.x, p.y), maxf(ys.y, p.y))
		near(MapGeo.ground_dist(p, c, g), 300.0, "(B) every point of the ground circle is 3 cells away", 0.01)
	near((xs.y - xs.x) * 0.5, 300.0 * sqrt(0.5), "(B) the ellipse's half width = r · √½", 1.0)
	near((ys.y - ys.x) * 0.5, 300.0 * sqrt(0.5) * MapGeo.ISO_H, "(B) the ellipse's half height = r · √½ · ½", 1.0)
	var sqg := Model.grid()
	check(MapGeo.ground_circle(Vector2(5, 5), 50.0, sqg, 32) == MapGeo.circle_polygon(Vector2(5, 5), 50.0, 32), "(B) square ground circle = circle")


# ---------------------------------------------------------------- (C)

func _test_c_doors() -> void:
	var g := iso()
	var d := MapGeo.snap_door(Vector2(10, 10), Vector2(80, 50), g)
	nearv(d["a"], Vector2(10, 10), "(C) iso door end a unchanged")
	nearv(d["b"], Vector2(80, 50), "(C) iso door end b unchanged")
	near(float(d["cells"]), MapGeo.ground_dist(Vector2(10, 10), Vector2(80, 50), g) / 100.0, "(C) iso door length in ground cells")
	var e := EdDoors.snap(Vector2(10, 10), Vector2(80, 50), g, 1.0)
	nearv(e["a"], Vector2(10, 10), "(C) EdDoors.snap leaves iso doors alone")
	var sq := Model.grid()
	var s := MapGeo.snap_door(Vector2(10, 10), Vector2(180, 12), sq)
	nearv(s["a"], Vector2(0, 0), "(C) square door snapping unchanged")
	check(not I18n.t(MapGeo.WHY_ISO_DOORS).is_empty(), "(C) the reason text exists")


# ---------------------------------------------------------------- (D) Play

## An iso map 2000 × 1400 (cell 100, fog manual), tokens: pc1 (size 1) on diamond (6, 4), ogre (size 2) on a vertex.
func _iso_doc() -> Dictionary:
	var doc := Model.map("Iso play", 2000, 1400)
	doc["grid"] = iso(100.0, Vector2(1000, 0))
	doc["grid"]["visible"] = true
	doc["fog"]["enabled"] = true
	doc["fog"]["mode"] = "manual"
	var g: Dictionary = doc["grid"]
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = Store.arr(MapGeo.cell_center(Vector2i(6, 4), g))
	doc["tokens"].append(tk)
	var og := Model.token("Ogre")
	og["id"] = "ogre"
	og["size"] = 2.0
	og["pos"] = Store.arr(MapGeo.iso_from_ab(Vector2(12, 3), g))
	doc["tokens"].append(og)
	return doc


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("ISO %s %d" % [title, _n])
	var se := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e


func _send_key(e: InputEventKey) -> void:
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)


func _test_d_play() -> void:
	var sc := _scene("D", _iso_doc())
	var h0 := FileAccess.get_sha256(Library.doc_path(str(sc["map_id"])))
	Play.start_scene(sc)
	await frames(2)
	pv = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 860)
	add_child(pv)
	await frames(4)
	var v := Play.get_view()
	var g := v.get_grid()
	check(MapGeo.grid_type(g) == "iso", "(D) the Play view has the iso grid")
	# arrow keys: one diamond per press (D17) through the real input path
	Play.set_selected("pc1")
	get_viewport().gui_release_focus()
	var p0 := Store.v2(Play.find_token("pc1").get("pos"))
	_send_key(_key(KEY_RIGHT))
	await frames(1)
	var p1 := Store.v2(Play.find_token("pc1").get("pos"))
	nearv(p1, p0 + Vector2(100, 0), "(D) → moves one diamond width")
	_send_key(_key(KEY_DOWN))
	await frames(1)
	var p2 := Store.v2(Play.find_token("pc1").get("pos"))
	var c1 := MapGeo.cell_of(p1, g)
	var c2 := MapGeo.cell_of(p2, g)
	check(absi(c1.x - c2.x) + absi(c1.y - c2.y) == 1, "(D) ↓ steps to an edge neighbour (%s → %s)" % [str(c1), str(c2)])
	nearv(p2, MapGeo.cell_center(c2, g), "(D) the token stays in a diamond centre")
	_send_key(_key(KEY_DOWN))
	await frames(1)
	nearv(Store.v2(Play.find_token("pc1").get("pos")), p1 + Vector2(0, 50), "(D) ↓↓ runs straight down one diamond height")
	_send_key(_key(KEY_UP))
	_send_key(_key(KEY_UP))
	_send_key(_key(KEY_LEFT))
	await frames(1)
	nearv(Store.v2(Play.find_token("pc1").get("pos")), p0, "(D) ↑↑← returns to the start")
	Play.set_selected("")
	# token drag snapping by size: size 1 → a diamond centre, size 2 → a vertex (footprint = 2 × 2 diamonds)
	v.begin_token_drag("pc1")
	v.begin_token_drag("ogre")
	var d1 := v.drag_token("pc1", MapGeo.cell_center(Vector2i(3, 7), g) + Vector2(14, 6))
	nearv(d1, MapGeo.cell_center(Vector2i(3, 7), g), "(D) a dragged size-1 token snaps into the diamond centre")
	var d2 := v.drag_token("ogre", MapGeo.iso_from_ab(Vector2(9, 9), g) + Vector2(11, -4))
	nearv(d2, MapGeo.iso_from_ab(Vector2(9, 9), g), "(D) a dragged size-2 token snaps onto a diamond vertex")
	check(MapGeo.footprint_cells(d2, g, 2.0) == [Vector2i(8, 8), Vector2i(9, 8), Vector2i(8, 9), Vector2i(9, 9)], "(D) its footprint is the 2 × 2 diamond block (%s)" % str(MapGeo.footprint_cells(d2, g, 2.0)))
	var tl := pv.get("tools") as PlayTools
	tl.set("_press_token", "ogre")
	tl.set("_drag_start", d2)
	tl.set("_drag_pos", d2)
	tl.set("_dragging", true)
	var fpp := tl.footprint_preview()
	check(fpp.size() == 4 and absf(fpp[1].x - fpp[3].x - 200.0) < 0.01, "(D) Play outlines the 2 × 2 diamond footprint of the dragged ogre")
	tl.set("_dragging", false)
	check(tl.footprint_preview().is_empty(), "(D) no footprint outline without a drag")
	v.end_token_drag("pc1", false)
	v.end_token_drag("ogre", false)
	v.move_token("pc1", p0, true)
	v.move_token("ogre", MapGeo.iso_from_ab(Vector2(12, 3), g), true)
	# measuring template: the circle lies on the floor (an ellipse), save targets by ground distance
	var tools := pv.get("tools") as PlayTools
	var a := MapGeo.cell_center(Vector2i(6, 4), g)
	v.move_token("pc1", a + Vector2(60, 20), true)    # ground 102 px: inside a 141 px circle
	v.move_token("ogre", a + Vector2(0, 60), true)    # screen 60 px, but ground 170 px: outside
	tools.set_template("circle", a, a + Vector2(100, 0))
	var el := tools.template_polygon()
	check(el.size() >= 32, "(D) the iso circle template is an ellipse polygon")
	var hh := 0.0
	for q in el:
		hh = maxf(hh, absf(q.y - a.y))
	near(hh, 141.42 * sqrt(0.5) * 0.5, "(D) the ellipse is half as high as wide", 1.0)
	var tg := tools.save_targets()
	check(tg.has("pc1") and not tg.has("ogre"), "(D) save targets by ground distance (%s)" % str(tg))
	tools.set_template("cube", a, a + Vector2(100, 0))
	var cube := tools.template_polygon()
	check(cube.size() == 4, "(D) cube template = 4 corners")
	near(MapGeo.ground_dist(cube[0], cube[1], g), MapGeo.ground_dist(cube[1], cube[2], g), "(D) the cube is a square on the floor", 0.05)
	tools.set_template("cone", a, a + Vector2(100, 0))
	check(tools.template_polygon().size() == 14, "(D) cone template on the floor")
	tools.set_template("line", a, a + Vector2(300, 0))
	check(str(v.measure(a, a + Vector2(300, 0)).get("text", "")) == "15 ft", "(D) ruler: 3 diamond widths = 3 cells (5e) = 15 ft")
	# reveal here (3 cells): the circle on the floor
	var rp := MapGeo.cell_center(Vector2i(10, 2), g)
	check(not v.fog.is_revealed(rp), "(D) fog closed before")
	Play.reveal_cells(rp, 3.0)
	check(v.fog.is_revealed(rp), "(D) reveal here: centre revealed")
	check(v.fog.is_revealed(rp + Vector2(150, 0)), "(D) reveal here: 150 px across (212 ground px) revealed")
	check(v.fog.is_revealed(rp + Vector2(0, 50)), "(D) reveal here: 50 px down (141 ground px) revealed")
	check(not v.fog.is_revealed(rp + Vector2(0, 160)), "(D) reveal here: 160 px down (453 ground px) stays closed")
	check(not v.fog.is_revealed(rp + Vector2(260, 0)), "(D) reveal here: 260 px across (368 ground px) stays closed")
	# the phones' fog circle goes the same way
	var rp2 := MapGeo.cell_center(Vector2i(2, 10), g)
	Play.remote_fog_circle(rp2, 2.0, true)
	check(v.fog.is_revealed(rp2 + Vector2(100, 0)) and not v.fog.is_revealed(rp2 + Vector2(0, 120)), "(D) remote fog circle = floor ellipse")
	var snap := RemoteApi._gm_map(0, 0)
	check(bool(snap.get("iso", false)), "(D) the phones' map snapshot says iso")
	# encounter placement on diamonds: distinct diamond centres around the anchor
	var spots := Play.placement_positions(a, 6, g)
	var cells := {}
	for sp in spots:
		nearv(sp, MapGeo.cell_center(MapGeo.cell_of(sp, g), g), "(D) placement on a diamond centre")
		cells[MapGeo.cell_of(sp, g)] = true
		check(MapGeo.measure(a, sp, g)["cells"] <= 1.0, "(D) placement within one diamond step of the anchor")
	check(cells.size() == 6, "(D) six different diamonds")
	check(FileAccess.get_sha256(Library.doc_path(str(sc["map_id"]))) == h0, "(D) the map file is never written in Play")


# ---------------------------------------------------------------- (E) editor

func _test_e_editor() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1800, 1100)
	await frames(1)
	var doc := Model.map("Iso edit", 3000, 2000)
	doc["grid"] = iso(100.0)
	ed.load_doc(doc)
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await frames(1)
	var g: Dictionary = ed.doc["grid"]
	# grid type options: Isometric in the Map tab and the grid tool
	ed.set_tool("grid")
	var box := VBoxContainer.new()
	add_child(box)
	ed.tool.build_options(box)
	var txt := _texts(box)
	check(txt.contains(I18n.t("Isometric")) or _option_has(box, I18n.t("Isometric")), "(E) the grid tool offers Isometric")
	check(txt.contains(I18n.t("Map: %s diamonds wide × %s high  (%d × %d px)").split(":")[0]), "(E) the grid tool counts diamonds")
	var fold := _find_collapsible(box)
	check(fold != null and fold.expanded, "(E) the iso note is shown on an iso grid")
	box.queue_free()
	# snapping of the editor tools goes through MapGeo.snap_point (diamond lattice)
	var v := MapGeo.cell_polygon(Vector2i(5, 5), g)[0]
	nearv(ed.snap(v + Vector2(6, 3)), v, "(E) editor snap reaches a diamond vertex / edge lattice")
	# token tool: footprint snapping by size
	ed.set_tool("token")
	nearv(ed.view.snap_center(MapGeo.cell_center(Vector2i(4, 9), g) + Vector2(9, 2), 1.0), MapGeo.cell_center(Vector2i(4, 9), g), "(E) token tool snaps to a diamond centre")
	# room tool: a rectangle room follows the lattice (a ground rectangle)
	ed.set_tool("room")
	var room: PackedVector2Array = ed.tool.call("room_outline", MapGeo.iso_from_ab(Vector2(2, 2), g), MapGeo.iso_from_ab(Vector2(5, 4), g))
	check(room.size() == 4, "(E) the room outline has 4 corners")
	for q in room:
		nearv(MapGeo.lattice_node(q, g), q, "(E) every room corner is a diamond vertex")
	# measure tool: a circle template is an ellipse on the floor
	ed.set_tool("measure")
	var mt := ed.tool
	mt.set("shape", "circle")
	var c0 := MapGeo.cell_center(Vector2i(10, 10), g)
	mt.set("_pts", PackedVector2Array([c0]))
	mt.set("_cur", c0 + Vector2(100, 0))
	var poly: PackedVector2Array = mt.call("template_polygon")
	var top := INF
	var left := INF
	for q in poly:
		top = minf(top, q.y)
		left = minf(left, q.x)
		near(MapGeo.ground_dist(q, c0, g), 141.42, "(E) editor circle template = ground circle", 0.1)
	near(c0.y - top, (c0.x - left) * 0.5, "(E) the editor ellipse is 2:1", 1.0)
	# doors: not snapped on iso, reason in the tool and on the door's context menu
	check(not ed.doors_snap_to_grid(), "(E) doors do not snap on iso")
	ed.set_tool("door")
	check(not bool(ed.tool.call("snapping", {})), "(E) the door tool does not snap")
	var box2 := VBoxContainer.new()
	add_child(box2)
	ed.tool.build_options(box2)
	check(_texts(box2).contains(I18n.t(MapGeo.WHY_ISO_DOORS)), "(E) the door tool shows the reason")
	var dis := _buttons_named(box2, I18n.t("Align to grid"))
	check(not dis.is_empty() and dis[0].disabled, "(E) the door tool's Align to grid is disabled on iso")
	box2.queue_free()
	check(str(ed.tool.call("hint")).contains(I18n.t("not snapped on isometric grids")), "(E) the door hint names it")
	var fid: String = ed.tool.call("add_free", Vector2(103, 207), Vector2(251, 260))
	var fp := EdOps.pts(ed.find("wall", fid))
	nearv(fp[0], ed.snap(Vector2(103, 207), {}, true), "(E) a free door end uses the normal (diamond) snap, not the square door lattice")
	ed.select([{"kind": "wall", "id": fid}])
	var found := false
	for en: Dictionary in ed.context_entries(Vector2(150, 230)):
		if str(en.get("text", "")).begins_with(I18n.t("Align to grid")):
			found = true
			check(bool(en.get("disabled", false)) and str(en["text"]) == I18n.t("Align to grid (not on isometric grids)"), "(E) the door's Align to grid is disabled with the reason")
	check(found, "(E) the door menu still lists Align to grid")
	var before := JSON.stringify(ed.doc)
	ed.align_door_to_grid(fid)
	check(JSON.stringify(ed.doc) == before, "(E) Align to grid changes nothing on iso")
	# status bar: the diamond under the pointer
	ed.mouse_map = MapGeo.cell_center(Vector2i(7, 3), g)
	ed.call("_update_status_pos")
	var want := I18n.t("Cell %d, %d   ·   %d, %d px   ·   %d %%") % [7, 3, roundi(ed.mouse_map.x), roundi(ed.mouse_map.y), roundi(ed.view.get_zoom() * 100.0)]
	check((ed.get("_status_pos") as Label).text == want, "(E) status bar shows the diamond (%s)" % (ed.get("_status_pos") as Label).text)
	# square map: the door tool snaps as before
	var sq := Model.map("Square", 3000, 2000)
	ed.load_doc(sq)
	check(ed.doors_snap_to_grid(), "(E) square maps keep door snapping")
	ed.queue_free()
	await frames(1)


func _texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	if node is Button:
		out += (node as Button).text + "\n"
		out += (node as Button).tooltip_text + "\n"
	for c in node.get_children():
		out += _texts(c)
	return out


func _option_has(node: Node, label: String) -> bool:
	if node is OptionButton:
		for i in (node as OptionButton).item_count:
			if (node as OptionButton).get_item_text(i) == label:
				return true
	for c in node.get_children():
		if _option_has(c, label):
			return true
	return false


func _find_collapsible(node: Node) -> Collapsible:
	if node is Collapsible:
		return node
	for c in node.get_children():
		var f := _find_collapsible(c)
		if f != null:
			return f
	return null


# ---------------------------------------------------------------- (F)

func _test_f_library_tv_old() -> void:
	# library thumbnail: the iso lattice lines (both diagonal families), square unchanged
	var canvas := Image.create(400, 300, false, Image.FORMAT_RGBA8)
	canvas.fill(Color.WHITE)
	var g := iso(80.0, Vector2(40, 0))
	g["color"] = "#000000"
	g["opacity"] = 1.0
	LibMapThumb._draw_grid(canvas, g, 1.0)
	var on_line := 0
	var off_line := 0
	for i in 40:
		# points on the a-lines (x/w + y/h integer) and on diamond centres
		var pa := MapGeo.iso_from_ab(Vector2(i % 7, 0.37 * (i % 5)), g)
		if Rect2(2, 2, 396, 296).has_point(pa):
			if canvas.get_pixelv(Vector2i(roundi(pa.x), int(pa.y))).r < 0.9 or canvas.get_pixelv(Vector2i(roundi(pa.x), int(pa.y) + 1)).r < 0.9 or canvas.get_pixelv(Vector2i(roundi(pa.x), int(pa.y) - 1)).r < 0.9:
				on_line += 1
		var pc := MapGeo.cell_center(Vector2i(i % 6, i % 4), g)
		if Rect2(2, 2, 396, 296).has_point(pc) and canvas.get_pixelv(Vector2i(roundi(pc.x), roundi(pc.y))).r < 0.9:
			off_line += 1
	check(on_line >= 20, "(F) the thumbnail draws the iso lines (%d)" % on_line)
	check(off_line == 0, "(F) no line through the diamond centres (%d)" % off_line)
	# TV 1:1: one cell = the diamond width
	var info := PlayTvScale.for_map({"grid": iso(100.0)})
	check(bool(info.get("iso", false)), "(F) the TV scale knows the iso grid")
	check(PlayTvScale.describe(info).contains(I18n.t("On the TV: 1 cell (diamond width) = %s mm (calibrated)").split("(diamond width)")[0]), "(F) the TV text names the diamond width")
	var sq_info := PlayTvScale.for_map({"grid": Model.grid()})
	check(not bool(sq_info.get("iso", false)) and not PlayTvScale.describe(sq_info).contains("(diamond width)"), "(F) square TV text unchanged")
	near(float(info["zoom"]), float(sq_info["zoom"]), "(F) the 1:1 zoom of a 100 px iso grid = a 100 px square grid")
	# old map grids (no type key / wave-9 fixture): square maths exactly as before, nothing stamped
	var old := {"px": 70.0, "offset": [10, 20], "snap": "half"}
	var oj := JSON.stringify(old)
	nearv(MapGeo.step_cell(Vector2(45, 55), Vector2i(0, 1), old), Vector2(45, 125), "(F) old grid: step = one square")
	nearv(MapGeo.snap_center(Vector2(50, 60), old, 1.0), Vector2(45, 55), "(F) old grid: size-1 snap = square centre")
	nearv(MapGeo.snap_point(Vector2(50, 60), old), Vector2(45, 55), "(F) old grid: half snap")
	near(MapGeo.measure(Vector2(45, 55), Vector2(255, 125), old)["cells"], 3.0, "(F) old grid: 5e measure")
	check(MapGeo.to_ground(Vector2(3, 4), old) == Vector2(3, 4), "(F) old grid: ground = map")
	check(JSON.stringify(old) == oj, "(F) the maths never write into the grid")


func _buttons_named(node: Node, text: String) -> Array[Button]:
	var out: Array[Button] = []
	if node is Button and (node as Button).text == text:
		out.append(node)
	for c in node.get_children():
		out.append_array(_buttons_named(c, text))
	return out
