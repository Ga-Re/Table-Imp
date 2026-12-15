extends Node
## wave 11 (KEY fitsession): the 3-step "Align map …" session (MapFitSession), the loupe maths (MapLoupe) and the bar /
## host glue (MapFitBar, MapFitHost) on a real MapView (headless).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/fitsession_test.gd
## A steps: transitions, crosshair start, Back / go_to / ⌘Z, Done / Cancel
## B OFFSET: drag gain, ⌘ fine + re-anchor without a jump, arrow nudges (1 / 10 screen px), coalesced undo
## C SIZE: uniform about the anchor, aspect lock off (per map axis, swapped at 90°), pinch, nudges
## D Two crossings: square (= the wave-10 MapAlign solve), click-click, free rotation, iso, hex refused
## E REFINE: per-axis pull (square, flip, 90° / 270° swap, iso, hex_h, hex_v), handle ≥ 2 cells, uniform_only
## F Back / Cancel restore; result() record = the picture's true record for every grid type
## G loupe placement maths + zoom memory (setting, ⌥+wheel)
## H host on a MapView: gizmo on the tool layer, helper grid, loupe mask, input first, live apply, Esc restores, bar

var failures := 0
var checks := 0
const G := 100.0
const NAT := Vector2(1600, 1200)


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: Variant, b: Variant, eps: float, msg: String) -> void:
	checks += 1
	var ok := false
	if a is Vector2 and b is Vector2:
		eps = maxf(eps, 0.0005)   # Vector2 is float32: ~1e-4 at map coordinates of a few thousand px
		ok = (a as Vector2).distance_to(b as Vector2) <= eps
	elif (a is float or a is int) and (b is float or b is int):
		ok = absf(float(a) - float(b)) <= eps
	if not ok:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s (±%s)" % [msg, str(a), str(b), str(eps)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func grid_of(t: String, off: Vector2 = Vector2.ZERO) -> Dictionary:
	var g := Model.grid()
	g["type"] = t
	g["px"] = G
	g["offset"] = [off.x, off.y]
	return g


## A misaligned pose of a picture whose own lattice is `rec_true` (record of picture px), rotated / flipped.
func pose_for(rec_true: Dictionary, rot: float = 0.0, flip_h: bool = false, k: Vector2 = Vector2(0.93, 0.93), shift: Vector2 = Vector2(37, 21)) -> Dictionary:
	var img := Model.map_image("pic")
	img["rotation"] = rot
	img["flip_h"] = flip_h
	var q := MapProps.quarter(rot)
	MapFit.set_factor(img, MapFit.factor_for(rec_true, G, q) * k)
	img["pos"] = [0.0, 0.0]
	var c := MapFit.xform(img, NAT) * (NAT * 0.5)
	var pos := Vector2(1200, 900) - c + shift
	img["pos"] = [pos.x, pos.y]
	return img


func session_for(scene_t: String, pose: Dictionary, opts: Dictionary = {}) -> MapFitSession:
	var s := MapFitSession.new()
	var o := {"view_rect": Rect2(-500, -500, 4000, 3000), "px": 1.0}
	o.merge(opts, true)
	s.begin({"kind": "image", "id": "pic"}, pose, NAT, grid_of(scene_t), o)
	return s


## OFFSET: put the picture node nearest the crosshair under it by a real drag; returns that picture node (local).
func align_offset(s: MapFitSession, rec_true: Dictionary) -> Vector2:
	var l := MapFit.record_node(rec_true, s.xform().affine_inverse() * s.crosshair)
	var m := s.xform() * l
	var p0 := s.crosshair + Vector2(40, 40)
	s.press(p0)
	s.motion(p0 + (s.crosshair - m))
	s.release(p0 + (s.crosshair - m))
	return l


## SIZE: uniform drag to the factor where the picture's x cells match.
func size_uniform_x(s: MapFitSession, rec_true: Dictionary) -> void:
	var want := MapFit.factor_for(rec_true, G, s.quarter()).x
	var cur := MapProps.factor(s.pose).x
	var p0 := s.crosshair + Vector2(200, 0)
	s.press(p0)
	s.motion(s.crosshair + Vector2(200.0 * want / cur, 0))
	s.release(s.crosshair + Vector2(200.0 * want / cur, 0))


func run() -> void:
	MapLoupe.remember_zoom(3)
	test_steps()
	test_offset()
	test_size()
	test_two()
	test_refine()
	test_restore_and_records()
	test_loupe()
	await test_host()
	print("fitsession_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d FAILED" % failures])


# ================================================================ A

func test_steps() -> void:
	var rec := MapFit.make("square", Vector2(80, 80), Vector2(23, 31))
	var pose := pose_for(rec)
	var s := session_for("square", pose)
	check(s.active() and s.step == MapFitSession.OFFSET, "A starts in OFFSET")
	var b := s.picture_bounds()
	near(s.crosshair, MapGeo.lattice_node(b.get_center(), s.grid), 0.0001, "A crosshair = lattice node nearest the visible centre")
	var s2 := session_for("square", pose, {"view_rect": Rect2(1300, 950, 400, 300)})
	near(s2.crosshair, MapGeo.lattice_node(b.intersection(Rect2(1300, 950, 400, 300)).get_center(), s2.grid), 0.0001, "A crosshair uses the VISIBLE part")
	check(MapFitSession.why_not(grid_of("none")) != "", "A no grid → refused")
	check(not MapFitSession.new().begin({"kind": "image", "id": "x"}, pose, NAT, grid_of("none")), "A begin refuses a gridless map")
	check(not s.can_back() and s.can_next(), "A OFFSET: no back, next")
	align_offset(s, rec)
	check(s.next() and s.step == MapFitSession.SIZE, "A next → SIZE")
	near(s.xform() * s.anchor_local, s.crosshair, 0.0001, "A anchor_local = the picture point under the crosshair")
	var at_size: Dictionary = s.pose.duplicate(true)
	size_uniform_x(s, rec)
	var after_size: Dictionary = s.pose.duplicate(true)
	check(s.next() and s.step == MapFitSession.REFINE, "A next → REFINE")
	check(not s.can_next() and not s.next(), "A REFINE is the last step")
	check(s.handle_map().is_finite(), "A REFINE starts with a handle")
	s.refine_pair(s.anchor_local + Vector2(240, 160), s.crosshair + Vector2(300, 190))
	check(s.back() and s.step == MapFitSession.SIZE, "A back → SIZE")
	check(s.pose == after_size, "A back drops REFINE's changes (pose as SIZE was left)")
	check(s.back() and s.step == MapFitSession.OFFSET, "A back → OFFSET")
	check(var_to_str(s.pose) == var_to_str(at_size), "A back drops SIZE's changes")
	check(s.go_to(MapFitSession.REFINE) and s.step == MapFitSession.REFINE, "A go_to(REFINE) walks forward")
	check(s.go_to(MapFitSession.OFFSET) and s.step == MapFitSession.OFFSET, "A go_to(OFFSET) walks back")
	# ⌘Z: last gesture first, then the previous step
	s.next()
	size_uniform_x(s, rec)
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = KEY_Z
	ev.meta_pressed = true
	check(s.key(ev) and s.step == MapFitSession.SIZE and var_to_str(s.pose) == var_to_str(at_size), "A ⌘Z undoes the size drag (still SIZE)")
	check(s.key(ev) and s.step == MapFitSession.OFFSET, "A ⌘Z again → back to OFFSET")
	# Enter = next, Esc = cancel
	var en := InputEventKey.new()
	en.pressed = true
	en.keycode = KEY_ENTER
	check(s.key(en) and s.step == MapFitSession.SIZE, "A Enter = next")
	var fin: Array = []
	s.finished.connect(func(ok: bool) -> void: fin.append(ok))
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	check(s.key(esc) and fin == [false] and not s.active(), "A Esc = cancel")
	check(var_to_str(s.pose) == var_to_str(pose), "A cancel restores the start pose")
	var s3 := session_for("square", pose)
	var f3: Array = []
	s3.finished.connect(func(ok: bool) -> void: f3.append(ok))
	s3.done()
	check(f3 == [true] and s3.ended == "done", "A done → finished(true)")
	check(not s3.result()["changed"], "A result: unchanged pose → changed false")


# ================================================================ B

func test_offset() -> void:
	var rec := MapFit.make("square", Vector2(80, 80), Vector2(23, 31))
	var pose := pose_for(rec)
	var s := session_for("square", pose)
	var applied: Array = []
	s.apply_pose = func(p: Dictionary) -> void: applied.append(p.duplicate(true))
	var p0 := Store.v2(s.pose["pos"])
	var l := align_offset(s, rec)
	near(s.xform() * l, s.crosshair, 0.0001, "B drag puts the picture node under the crosshair")
	check(applied.size() >= 1, "B live preview through apply_pose")
	# fine
	var q0 := Store.v2(s.pose["pos"])
	s.press(Vector2(500, 500), {"cmd": true})
	s.motion(Vector2(600, 500), {"cmd": true})
	near(Store.v2(s.pose["pos"]), q0 + Vector2(100 * MapFitSession.FINE_GAIN, 0), 0.0001, "B ⌘ = fine gain 0.2")
	s.release(Vector2(600, 500), {"cmd": true})
	# re-anchor without a jump
	var r0 := Store.v2(s.pose["pos"])
	s.press(Vector2(0, 0))
	s.motion(Vector2(100, 0))
	near(Store.v2(s.pose["pos"]), r0 + Vector2(100, 0), 0.0001, "B normal drag")
	s.motion(Vector2(100, 0), {"cmd": true})
	near(Store.v2(s.pose["pos"]), r0 + Vector2(100, 0), 0.0001, "B ⌘ pressed mid-drag: no jump")
	s.motion(Vector2(150, 0), {"cmd": true})
	near(Store.v2(s.pose["pos"]), r0 + Vector2(110, 0), 0.0001, "B … then fine from there")
	s.motion(Vector2(150, 0))
	near(Store.v2(s.pose["pos"]), r0 + Vector2(110, 0), 0.0001, "B ⌘ released mid-drag: no jump")
	s.motion(Vector2(170, 0))
	near(Store.v2(s.pose["pos"]), r0 + Vector2(130, 0), 0.0001, "B … then normal again")
	s.release(Vector2(170, 0))
	# arrows: 1 screen px (px = 0.5 map px per screen px), ⇧ = 10
	s.px = 0.5
	var n0 := Store.v2(s.pose["pos"])
	var hist := s.history_size()
	s.nudge(Vector2i(1, 0))
	near(Store.v2(s.pose["pos"]), n0 + Vector2(0.5, 0), 0.0001, "B → nudges 1 screen px")
	s.nudge(Vector2i(0, -1), true)
	near(Store.v2(s.pose["pos"]), n0 + Vector2(0.5, -5), 0.0001, "B ⇧↑ nudges 10 screen px")
	check(s.history_size() == hist + 1, "B consecutive nudges = one undo entry")
	s.step_back()
	near(Store.v2(s.pose["pos"]), n0, 0.0001, "B ⌘Z undoes the nudges")
	# arrows through key()
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_LEFT
	k.shift_pressed = true
	check(s.key(k), "B ⇧← consumed")
	near(Store.v2(s.pose["pos"]), n0 + Vector2(-5, 0), 0.0001, "B ⇧← = 10 screen px")
	# double-click moves the crosshair to another node
	s.press(Vector2(1433, 1180), {}, true)
	near(s.crosshair, MapGeo.lattice_node(Vector2(1433, 1180), s.grid), 0.0001, "B double-click moves the crosshair (snapped)")
	check(p0 != Store.v2(s.pose["pos"]), "B picture moved")


# ================================================================ C

func test_size() -> void:
	var rec := MapFit.make("square", Vector2(80, 80), Vector2(23, 31))
	var s := session_for("square", pose_for(rec))
	align_offset(s, rec)
	s.next()
	var f0 := MapProps.factor(s.pose)
	s.press(s.crosshair + Vector2(200, 0))
	s.motion(s.crosshair + Vector2(300, 0))
	near(MapProps.factor(s.pose), f0 * 1.5, 0.00001, "C uniform drag: radius 2 → 3 cells = ×1.5 both axes")
	near(s.xform() * s.anchor_local, s.crosshair, 0.0001, "C the anchor stays on the crosshair")
	s.motion(s.crosshair + Vector2(300, 0), {"cmd": true})
	near(MapProps.factor(s.pose), f0 * 1.5, 0.00001, "C ⌘ toggled mid-drag: no jump")
	s.motion(s.crosshair + Vector2(400, 0), {"cmd": true})
	near(MapProps.factor(s.pose).x, f0.x * 1.5 * (300.0 + 20.0) / 300.0, 0.00001, "C fine scaling after the re-anchor (gain 0.2)")
	s.release(s.crosshair + Vector2(400, 0), {"cmd": true})
	s.step_back()
	near(MapProps.factor(s.pose), f0, 0.00001, "C ⌘Z undoes the drag")
	# a press near the crosshair uses at least half a cell as the lever (no explosion)
	s.press(s.crosshair + Vector2(3, 0))
	s.motion(s.crosshair + Vector2(53, 0))
	near(MapProps.factor(s.pose).x, f0.x * 2.0, 0.00001, "C short lever = half a cell")
	s.release(s.crosshair + Vector2(53, 0))
	s.step_back()
	# exact size
	size_uniform_x(s, rec)
	near(MapProps.factor(s.pose).x, 1.25, 0.00001, "C picture cell = scene cell")
	near(MapFit.ppc(s.result()["record"]), Vector2(80, 80), 0.001, "C result record ppc")
	# aspect lock off: per map axis
	s.set_aspect_lock(false)
	var f1 := MapProps.factor(s.pose)
	s.press(s.crosshair + Vector2(200, 100))
	s.motion(s.crosshair + Vector2(300, 100))
	near(MapProps.factor(s.pose), Vector2(f1.x * 1.5, f1.y), 0.00001, "C aspect off: a sideways drag scales X only")
	s.release(s.crosshair + Vector2(300, 100))
	check(not s.result()["aspect_lock"], "C aspect_lock false is reported")
	# 90°: a sideways drag changes the PICTURE's y
	var s90 := session_for("square", pose_for(rec, 90.0))
	align_offset(s90, rec)
	s90.next()
	s90.set_aspect_lock(false)
	var g0 := MapProps.factor(s90.pose)
	s90.press(s90.crosshair + Vector2(200, 100))
	s90.motion(s90.crosshair + Vector2(300, 100))
	near(MapProps.factor(s90.pose), Vector2(g0.x, g0.y * 1.5), 0.00001, "C 90°: sideways drag scales the picture's Y")
	near(s90.xform() * s90.anchor_local, s90.crosshair, 0.0001, "C 90°: anchor fixed")
	s90.release(s90.crosshair + Vector2(300, 100))
	# pinch
	var s2 := session_for("square", pose_for(rec))
	s2.next()
	var h0 := MapProps.factor(s2.pose)
	var hist := s2.history_size()
	s2.magnify(1.1)
	near(MapProps.factor(s2.pose), h0 * 1.1, 0.00001, "C pinch ×1.1")
	s2.magnify(1.1, {"cmd": true})
	near(MapProps.factor(s2.pose), h0 * 1.1 * 1.02, 0.00001, "C ⌘ pinch = fine (×1.02)")
	check(s2.history_size() == hist + 1, "C one pinch gesture = one undo entry")
	var mg := InputEventMagnifyGesture.new()
	mg.factor = 1.0
	check(s2.input(mg, Vector2.ZERO), "C pinch consumed in SIZE")
	var s3 := session_for("square", pose_for(rec))
	check(not s3.input(mg, Vector2.ZERO), "C pinch NOT consumed in OFFSET (it zooms the view)")
	# nudge in SIZE: the far side moves 1 screen px
	s2.px = 1.0
	var n0 := MapProps.factor(s2.pose)
	s2.nudge(Vector2i(1, 0))
	near(MapProps.factor(s2.pose), n0 * (1.0 + 1.0 / G), 0.0000001, "C → grows the cell by 1 screen px")
	s2.nudge(Vector2i(0, 1))
	near(MapProps.factor(s2.pose), n0 * (1.0 + 1.0 / G) * (1.0 - 1.0 / G), 0.0000001, "C ↓ shrinks it")


# ================================================================ D

func test_two() -> void:
	var rec := MapFit.make("square", Vector2(80, 80), Vector2(23, 31))
	var pose := pose_for(rec)
	var s := session_for("square", pose)
	s.next()
	check(s.two_ok(), "D square: two crossings available")
	s.set_two_mode(true)
	check(s.two_mode, "D two mode on (SIZE)")
	s.two_cols = 3
	s.two_rows = 2
	var la := Vector2(23, 31) + Vector2(3, 4) * 80.0
	var lb := la + Vector2(3, 2) * 80.0
	var a := s.xform() * la
	var b := s.xform() * lb
	var ref := pose.duplicate(true)
	MapAlign.apply_image(ref, NAT, a, b, 3, 2, s.grid)
	s.press(a)
	s.release(b)
	check(not s.two_mode, "D drag A → B finishes the quick fit")
	var astar := MapGeo.lattice_node(a, s.grid)
	near(s.xform() * la, astar, 0.0001, "D crossing A on the nearest scene node")
	near(s.xform() * lb, astar + Vector2(300, 200), 0.0001, "D crossing B 3 × 2 cells away")
	near(MapProps.factor(s.pose), Vector2(1.25, 1.25), 0.00001, "D uniform factor 1.25")
	near(s.crosshair, astar, 0.0001, "D crosshair → A*")
	near(s.anchor_local, la, 0.0001, "D anchor = A")
	near(Store.v2(s.pose["pos"]), Store.v2(ref["pos"]), 0.001, "D same pos as the wave-10 MapAlign solve")
	near(float(s.pose["scale"]), float(ref["scale"]), 0.000001, "D same scale as MapAlign")
	near(float(s.pose["rotation"]), float(ref["rotation"]), 0.000001, "D same rotation as MapAlign")
	s.step_back()
	check(s.step == MapFitSession.SIZE and var_to_str(s.pose) == var_to_str(pose), "D ⌘Z undoes the quick fit")
	# click A, then click B
	s.set_two_mode(true)
	s.two_cols = 3
	s.two_rows = 2
	s.press(a)
	s.release(a)
	check(s.two_mode and s.two_a.is_finite(), "D click A keeps the mode")
	s.press(b)
	near(s.xform() * lb, astar + Vector2(300, 200), 0.0001, "D click-click = the same fit")
	# free rotation: B marked 5° off the grid direction (a picture drawn askew)
	var s2 := session_for("square", pose_for(rec))
	s2.next()
	s2.set_two_mode(true)
	s2.two_cols = 3
	s2.two_rows = 2
	s2.two_free = true
	var a2 := s2.xform() * la
	var v := (Vector2(3, 2) * 80.0 * MapProps.factor(s2.pose).x).rotated(deg_to_rad(5.0))
	var lb2 := s2.xform().affine_inverse() * (a2 + v)
	s2.press(a2)
	s2.release(a2 + v)
	near(float(s2.pose["rotation"]), -5.0, 0.0001, "D free rotation keeps the exact angle")
	near(s2.xform() * lb2, MapGeo.lattice_node(a2, s2.grid) + Vector2(300, 200), 0.001, "D free rotation: B exactly 3 × 2 cells away")
	check(not s2.refine_ok() and s2.why_no_refine() == MapFit.WHY_ROTATED, "D after a free angle: Refine disabled with the reason")
	check(s2.result()["record"].is_empty(), "D free angle: no record")
	check(not s2.can_next(), "D free angle: no Next")
	var s3 := session_for("square", pose_for(rec))
	s3.next()
	s3.set_two_mode(true)
	s3.two_cols = 3
	s3.two_rows = 2
	s3.press(a2)
	s3.release(a2 + v)
	near(float(s3.pose["rotation"]), 0.0, 0.0001, "D without free rotation the angle is squared")
	# iso: A on a node, rotation kept
	var irec := MapFit.make("iso", Vector2(120, 138.564), Vector2(11, 7))
	var si := session_for("iso", pose_for(irec))
	si.next()
	check(si.two_ok(), "D iso: two crossings available")
	si.set_two_mode(true)
	si.two_cols = 2
	si.two_rows = 1
	var unit := {"type": "iso", "px": 1.0, "offset": [0.0, 0.0]}
	var ia := Vector2(11, 7) + MapGeo.iso_from_ab(Vector2(4, 2), unit) * Vector2(120, 138.564)
	var ib := ia + Vector2(2 * 120.0, 1 * 0.5 * 138.564)
	var ma := si.xform() * ia
	si.press(ma)
	si.release(si.xform() * ib)
	near(si.xform() * ia, MapGeo.lattice_node(ma, si.grid), 0.0001, "D iso: A on a diamond vertex")
	near(float(si.pose["rotation"]), 0.0, 0.0001, "D iso: rotation squared")
	near((si.xform() * ib - si.xform() * ia).length(), Vector2(200, 50).length(), 0.001, "D iso: |A→B| = 2 × 1 diamonds")
	# hex: refused
	var sh := session_for("hex_h", pose_for(MapFit.make("hex_h", Vector2(80, 92), Vector2(5, 9))))
	sh.next()
	check(not sh.two_ok() and sh.why_no_two() == MapFitSession.WHY_TWO_HEX, "D hex: two crossings refused with the reason")
	sh.set_two_mode(true)
	check(not sh.two_mode, "D hex: mode stays off")
	check(not MapFitSession.solve_two(pose.duplicate(true), NAT, a, b, 3, 2, grid_of("hex_v")), "D solve_two refuses hex")
	check(not MapFitSession.solve_two(pose.duplicate(true), NAT, a, a, 3, 2, grid_of("square")), "D solve_two refuses A = B")


# ================================================================ E

## A full session (OFFSET aligned, SIZE x-matched uniformly) then a pull of the true picture node at `lattice_v`
## (picture px from the anchor node) onto its scene node: returns the session.
func refine_case(scene_t: String, rec_true: Dictionary, rot: float, flip: bool, lattice_v: Vector2, scene_v: Vector2) -> MapFitSession:
	var s := session_for(scene_t, pose_for(rec_true, rot, flip))
	align_offset(s, rec_true)
	s.next()
	size_uniform_x(s, rec_true)
	s.next()
	# the pull: the picture point under the handle node goes where it must so the true node lands on the scene node
	var node_l := s.anchor_local + lattice_v
	var target := s.crosshair + scene_v
	s.refine_pair(node_l, target)
	return s


func test_refine() -> void:
	var rec := MapFit.make("square", Vector2(80, 92), Vector2(23, 31))
	for rot: float in [0.0, 90.0, 180.0, 270.0]:
		for flip: bool in [false, true]:
			var lv := Vector2(3 * 80.0, 2 * 92.0)
			var q := MapProps.quarter(rot)
			# the scene vector of that picture vector at this pose: 3 × 2 cells in the picture's axes, turned / mirrored
			var basis := Transform2D(deg_to_rad(rot), Vector2(-1.0 if flip else 1.0, 1.0), 0.0, Vector2.ZERO)
			var sv := basis.basis_xform(Vector2(3 * G, 2 * G))
			var s := refine_case("square", rec, rot, flip, lv, sv)
			var tag := "E square %d°%s" % [int(rot), " flipped" if flip else ""]
			near(s.xform() * (s.anchor_local + lv), s.crosshair + sv, 0.001, tag + ": pulled node on its scene node")
			near(s.xform() * s.anchor_local, s.crosshair, 0.0001, tag + ": anchor fixed")
			near(MapProps.factor(s.pose), Vector2(G / 80.0, G / 92.0), 0.00001, tag + ": factor per PICTURE axis (swap at 90° / 270°)")
			check(not s.aspect_lock, tag + ": aspect lock off")
			var r: Dictionary = s.result()["record"]
			near(MapFit.ppc(r), Vector2(80, 92), 0.001, tag + ": record ppc")
			near(MapFit.offset_distance(MapFit.offset(r), MapFit.offset(rec), MapFit.ppc(rec), "square"), 0.0, 0.01, tag + ": record offset")
			check(q == s.quarter(), tag + ": rotation kept")
	# iso: a true-isometric picture (diamond height = 0.577 width)
	var irec := MapFit.make("iso", Vector2(120, 138.564), Vector2(11, 7))
	var iv := Vector2(2 * 120.0, 2 * 0.5 * 138.564)
	var si := refine_case("iso", irec, 0.0, false, iv, Vector2(2 * G, 2 * 0.5 * G))
	near(MapFit.ppc(si.result()["record"]), Vector2(120, 138.564), 0.01, "E iso: record ppc (diamond width, height / ISO_H)")
	near(MapFit.offset_distance(MapFit.offset(si.result()["record"]), MapFit.offset(irec), MapFit.ppc(irec), "iso"), 0.0, 0.02, "E iso: record offset")
	check(si.result()["record"]["grid_type"] == "iso", "E iso: type")
	# iso at 90°: axis_k (½, 2)
	var si90 := session_for("iso", pose_for(irec, 90.0))
	align_offset(si90, irec)
	si90.next()
	size_uniform_x(si90, irec)
	si90.next()
	var b90 := Transform2D(deg_to_rad(90.0), Vector2.ZERO)
	# picture vector along its own x by 2 diamond widths = along map y; on a 2:1 map lattice that is 2 × (½ cell) … the
	# scene node it belongs to: the picture's diamonds map onto the map's, so picture (2w, 0) ↦ map (0, 2·½·G)·…
	var lv90 := Vector2(2 * 120.0, 2 * 0.5 * 138.564)
	var mv90 := b90.basis_xform(lv90 * MapFit.factor_for(irec, G, 1))
	si90.refine_pair(si90.anchor_local + lv90, si90.crosshair + mv90)
	near(MapFit.ppc(si90.result()["record"]), Vector2(120, 138.564), 0.01, "E iso 90°: record ppc")
	near(si90.xform() * (si90.anchor_local + lv90), MapGeo.lattice_node(si90.xform() * (si90.anchor_local + lv90), si90.grid), 0.01, "E iso 90°: pulled node on a scene node")
	# hex rows / columns
	for t: String in ["hex_h", "hex_v"]:
		var hrec := MapFit.make(t, Vector2(80, 92), Vector2(5, 9))
		var unit := {"type": t, "px": 1.0, "offset": [0.0, 0.0]}
		var dv := MapGeo.cell_center(Vector2i(3, 2), unit) - MapGeo.cell_center(Vector2i(0, 0), unit)
		var sh := refine_case(t, hrec, 0.0, false, dv * Vector2(80, 92), dv * G)
		near(MapFit.ppc(sh.result()["record"]), Vector2(80, 92), 0.01, "E %s: record ppc" % t)
		near(MapFit.offset_distance(MapFit.offset(sh.result()["record"]), MapFit.offset(hrec), MapFit.ppc(hrec), t), 0.0, 0.02, "E %s: record offset" % t)
	# handles: nodes, ≥ 2 cells from the anchor, every type
	for t: String in ["square", "hex_h", "hex_v", "iso"]:
		var r2 := MapFit.make(t, Vector2(80, 80), Vector2(5, 9))
		var s := session_for(t, pose_for(r2))
		align_offset(s, r2)
		s.next()
		s.next()
		for p: Vector2 in [s.crosshair + Vector2(10, 5), s.crosshair + Vector2(260, -170), s.crosshair + Vector2(-410, 333)]:
			s.motion(p)
			var h := s.handle_map()
			check(h.is_finite(), "E %s: a handle near %s" % [t, str(p)])
			near(h, MapGeo.lattice_node(h, s.grid), 0.0001, "E %s: the handle is a lattice node" % t)
			check(h.distance_to(s.crosshair) >= MapFitSession.MIN_HANDLE_CELLS * G * 0.999, "E %s: handle ≥ 2 cells from the anchor (%.1f)" % [t, h.distance_to(s.crosshair)])
		# a real pull drag: press on the handle, drag; the loupe looks at the handle
		var h0 := s.handle_map()
		var pl := s.xform().affine_inverse() * h0
		s.press(h0)
		s.motion(h0 + Vector2(10, -6))
		near(s.xform() * pl, h0 + Vector2(10, -6), 0.001, "E %s: the pulled point follows the pointer" % t)
		check(not s.aspect_lock, "E %s: a pull decouples X / Y" % t)
		near(s.loupe_focus(), h0, 0.0001, "E %s: loupe on the handle" % t)
		s.release(h0 + Vector2(10, -6))
	# uniform only (objects / scene items)
	var su := session_for("square", pose_for(rec), {"uniform_only": true})
	su.next()
	check(not su.refine_ok() and su.why_no_refine() == MapFitSession.WHY_UNIFORM, "E uniform_only: Refine disabled with the reason")
	check(not su.can_next() and not su.next(), "E uniform_only: no Next from SIZE")
	su.set_aspect_lock(false)
	check(su.aspect_lock, "E uniform_only: aspect lock stays on")
	var fu := MapProps.factor(su.pose)
	su.press(su.crosshair + Vector2(200, 100))
	su.motion(su.crosshair + Vector2(300, 100))
	near(MapProps.factor(su.pose).y / MapProps.factor(su.pose).x, fu.y / fu.x, 0.000001, "E uniform_only: a sideways drag scales uniformly")
	su.release(su.crosshair + Vector2(300, 100))
	# object pose round trip
	var obj := {"pos": [500.0, 400.0], "scale": 1.7, "rotation": 90.0, "flip_h": true}
	var op := MapFitSession.object_pose(obj, Vector2(200, 100), Vector2(400, 200))
	var back := {}
	MapFitSession.apply_object_pose(back, op, Vector2(200, 100), Vector2(400, 200))
	near(Store.v2(back["pos"]), Vector2(500, 400), 0.0001, "E object pose: centre round trip")
	near(float(back["scale"]), 1.7, 0.000001, "E object pose: scale round trip")
	near(MapFit.xform(op, Vector2(400, 200)) * Vector2(200, 100), Vector2(500, 400), 0.0001, "E object pose: picture middle = object centre")


# ================================================================ F

func test_restore_and_records() -> void:
	for t: String in ["square", "hex_h", "hex_v", "iso"]:
		var rec := MapFit.make(t, Vector2(80, 80), Vector2(17.5, 26.25))
		var pose := pose_for(rec)
		var s := session_for(t, pose)
		var applied: Array = []
		s.apply_pose = func(p: Dictionary) -> void: applied.append(p.duplicate(true))
		align_offset(s, rec)
		s.next()
		size_uniform_x(s, rec)
		var res := s.result()
		var r: Dictionary = res["record"]
		check(r.get("grid_type", "") == t, "F %s: record type" % t)
		near(MapFit.ppc(r), Vector2(80, 80), 0.001, "F %s: record ppc" % t)
		near(MapFit.offset_distance(MapFit.offset(r), MapFit.offset(rec), MapFit.ppc(rec), t), 0.0, 0.01, "F %s: record offset = the picture's anchor" % t)
		check(res["changed"], "F %s: changed" % t)
		# place() with that record reproduces the session pose's lattice
		var p2 := pose.duplicate(true)
		MapFit.place(p2, NAT, r, s.grid, s.crosshair)
		near(MapFit.xform(p2, NAT) * s.anchor_local, s.crosshair, 0.01, "F %s: MapFit.place with the result record = the same fit" % t)
		s.next()
		s.cancel()
		check(var_to_str(s.pose) == var_to_str(pose), "F %s: cancel → the start pose" % t)
		check(var_to_str(applied[applied.size() - 1]) == var_to_str(pose), "F %s: cancel applies the start pose live" % t)


# ================================================================ G

func test_loupe() -> void:
	var host := Rect2(0, 0, 1000, 800)
	near(MapLoupe.place(Vector2(100, 500), Vector2(200, 200), host, 20), Vector2(120, 280), 0.001, "G loupe right of and above the anchor")
	near(MapLoupe.place(Vector2(900, 500), Vector2(200, 200), host, 20), Vector2(680, 280), 0.001, "G flipped left at the right edge")
	near(MapLoupe.place(Vector2(100, 100), Vector2(200, 200), host, 20), Vector2(120, 120), 0.001, "G flipped below at the top edge")
	near(MapLoupe.place(Vector2(950, 60), Vector2(200, 200), host, 20), Vector2(730, 80), 0.001, "G top-right corner: left + below")
	near(MapLoupe.place(Vector2(500, 790), Vector2(200, 200), Rect2(0, 0, 1000, 800), 20), Vector2(520, 570), 0.001, "G bottom: above")
	near(MapLoupe.place(Vector2(100, 700), Vector2(200, 200), Rect2(0, 600, 1000, 300), 20), Vector2(120, 700), 0.001, "G below a top band, clamped to its bottom")
	var p := MapLoupe.place(Vector2(50, 50), Vector2(200, 200), Rect2(0, 0, 150, 150), 20)
	near(p, Vector2(0, 0), 0.001, "G host smaller than the loupe: its corner")
	for a: Vector2 in [Vector2(10, 10), Vector2(990, 10), Vector2(10, 790), Vector2(990, 790), Vector2(500, 400)]:
		var r := Rect2(MapLoupe.place(a, Vector2(200, 200), host, 20), Vector2(200, 200))
		check(host.encloses(r), "G inside the host for %s" % str(a))
		check(not r.grow(-1).has_point(a), "G never covers its anchor %s" % str(a))
	# zoom memory
	check(MapLoupe.clamp_zoom(1) == 2 and MapLoupe.clamp_zoom(9) == 4, "G zoom clamped to 2 … 4")
	MapLoupe.remember_zoom(4)
	check(MapLoupe.remembered_zoom() == 4, "G zoom remembered")
	var rec := MapFit.make("square", Vector2(80, 80), Vector2(23, 31))
	var s := session_for("square", pose_for(rec))
	check(s.loupe_zoom == 4, "G a new session starts with the remembered zoom")
	var wh := InputEventMouseButton.new()
	wh.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wh.pressed = true
	wh.alt_pressed = true
	check(s.input(wh, Vector2.ZERO) and s.loupe_zoom == 3, "G ⌥+wheel down = 3×")
	check(MapLoupe.remembered_zoom() == 3, "G … remembered")
	wh.button_index = MOUSE_BUTTON_WHEEL_UP
	s.input(wh, Vector2.ZERO)
	s.input(wh, Vector2.ZERO)
	check(s.loupe_zoom == 4, "G ⌥+wheel up stops at 4×")
	var plain := InputEventMouseButton.new()
	plain.button_index = MOUSE_BUTTON_WHEEL_UP
	plain.pressed = true
	check(not s.input(plain, Vector2.ZERO), "G a plain wheel is not consumed (the view zooms)")
	s.set_loupe_zoom(2)
	check(MapLoupe.remembered_zoom() == 2, "G chip zoom remembered")
	MapLoupe.remember_zoom(3)


# ================================================================ H

func test_host() -> void:
	var h: Control = load("res://tests/fitsession_host.gd").new()
	h.set_anchors_preset(Control.PRESET_TOP_LEFT)
	h.size = Vector2(1400, 900)
	add_child(h)
	h.setup_map("square", {"ppc": Vector2(80, 92), "anchor": Vector2(23, 31)})
	await frames(4)
	h.frame_picture()
	await frames(2)
	var view: MapView = h.view
	var img_id := str(h.img["id"])
	var before: Dictionary = view.find_item("image", img_id).duplicate(true)
	var s: MapFitSession = h.start()
	check(s != null and h.host != null, "H session + host started")
	var host: MapFitHost = h.host
	await frames(2)
	check(view.is_grid_helper_on(), "H helper grid on")
	check(host.gizmo.get_parent() == view.tool_overlay, "H gizmo under the tool overlay")
	check(view.tool_overlay.visibility_layer == MapView.LAYER_TOOL, "H tool overlay on LAYER_TOOL")
	check((MapView.PLAYER_MASK & MapView.LAYER_TOOL) == 0 and (MapView.LOUPE_MASK & MapView.LAYER_TOOL) == 0, "H tool layer is not in the TV / loupe masks")
	check(host.loupe.get_viewport_node().canvas_cull_mask == MapView.LOUPE_MASK, "H loupe uses the loupe mask")
	check(host.loupe.get_viewport_node().world_2d == view.get_map_world(), "H loupe shares the map world")
	check(host.loupe.shown, "H loupe shown (crosshair on screen)")
	near(host.loupe.focus, s.crosshair, 0.0001, "H loupe looks at the crosshair")
	near(host.loupe.camera_zoom(), view.get_zoom() * s.loupe_zoom, 0.0001, "H loupe zoom = view zoom × k")
	check(host.bar.chip(0).button_pressed and host.bar.button("back").disabled, "H bar: step 1, Back disabled")
	# input first through the view's gui_input
	var p0 := view.map_to_screen(s.crosshair + Vector2(30, 30))
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = p0
	view.gui_input.emit(mb)
	var mm := InputEventMouseMotion.new()
	mm.position = p0 + Vector2(20, 10)
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	view.gui_input.emit(mm)
	var mu := InputEventMouseButton.new()
	mu.button_index = MOUSE_BUTTON_LEFT
	mu.pressed = false
	mu.position = p0 + Vector2(20, 10)
	view.gui_input.emit(mu)
	var live: Dictionary = view.find_item("image", img_id)
	near(Store.v2(live["pos"]), Store.v2(before["pos"]) + Vector2(20, 10) * view.get_px_size(), 0.001, "H a drag on the view moves the map image live")
	# bar buttons drive the session
	host.bar.next_pressed.emit()
	check(s.step == MapFitSession.SIZE and host.bar.chip(1).button_pressed, "H Next → SIZE, chip 2")
	host.bar.loupe_zoom_chosen.emit(2)
	check(s.loupe_zoom == 2 and host.loupe.zoom_k == 2, "H loupe chip → zoom 2×")
	host.bar.show_grid_toggled.emit(false)
	check(not view.is_grid_helper_on(), "H Show grid off → helper off")
	host.bar.show_grid_toggled.emit(true)
	check(view.is_grid_helper_on(), "H … and on again")
	host.bar.grid_type_chosen.emit("iso")
	check(s.scene_type() == "iso" and str(view.get_grid()["type"]) == "iso", "H grid type chooser (test host switches the scene grid)")
	near(s.crosshair, MapGeo.lattice_node(s.crosshair, s.grid), 0.0001, "H crosshair re-snapped to the iso lattice")
	host.bar.grid_type_chosen.emit("square")
	# fitsession-fix: a grid-type change starts again at OFFSET (the SIZE pivot must be a node of the new grid)
	check(s.step == MapFitSession.OFFSET, "H a grid-type change in SIZE returns to OFFSET")
	host.bar.next_pressed.emit()
	host.bar.two_crossings_toggled.emit(true)
	check(s.two_mode, "H Two crossings toggled on")
	host.bar.two_crossings_toggled.emit(false)
	# Esc through handle_key restores and removes everything
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	check(host.handle_key(esc), "H Esc consumed")
	await frames(2)
	var after: Dictionary = view.find_item("image", img_id)
	near(Store.v2(after["pos"]), Store.v2(before["pos"]), 0.0001, "H Esc restores the image pos")
	near(MapProps.factor(after), MapProps.factor(before), 0.000001, "H Esc restores the image size")
	check(h.results.size() == 1 and h.results[0][0] == false, "H finished(false) once")
	check(not view.is_grid_helper_on(), "H helper grid off after the session")
	check(view.tool_overlay.get_child_count() == 0 or not is_instance_valid(host), "H gizmo removed")
	# a second session: Done reports the record
	var s2: MapFitSession = h.start()
	s2.next()
	s2.done()
	await frames(2)
	check(h.results.size() == 2 and h.results[1][0] == true and not (h.results[1][1]["record"] as Dictionary).is_empty(), "H Done → finished(true) with a record")
	# uniform_only: the bar shows Refine disabled with the reason
	var s3: MapFitSession = h.start({"uniform_only": true})
	s3.next()
	await frames(1)
	check(h.host.bar.chip(2).disabled and h.host.bar.chip(2).tooltip_text != "", "H uniform_only: chip 3 disabled with a reason")
	check(not h.host.bar.button("next").visible, "H uniform_only: no Next in SIZE")
	s3.cancel()
	await frames(2)
	# the bar fits the minimum window in EN and DE
	for lang: String in ["en", "de"]:
		TranslationServer.set_locale(lang)
		var bar := MapFitBar.new()
		add_child(bar)
		bar.set_options([{"id": "lib", "label": "Also save on the picture", "value": false}])
		bar.show_bar(true)
		bar.fit_width(UI.s(700))
		await frames(2)
		var mw := bar.get_combined_minimum_size().x
		check(mw <= UI.s(700), "H bar (%s) fits a 700 px map area: min width %d" % [lang, int(mw)])
		bar.queue_free()
	TranslationServer.set_locale("en")
	h.queue_free()
	await frames(2)
