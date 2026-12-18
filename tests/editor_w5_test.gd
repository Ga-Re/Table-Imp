extends Node
## Map editor — wave 5 (headless): review findings (shared-wall doors, deleted / switched maps,
## save on quit, localized numbers), doors on the grid, room merge / subtract (room + building tool),
## token rotation, the action menu, outline fold animation and the top bar at the minimum window.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/editor_w5_test.gd

var failures := 0
var ed: MapEditorView
const M := {}
const SHIFT := {"shift": true}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) in [TYPE_FLOAT, TYPE_INT] and typeof(b) in [TYPE_FLOAT, TYPE_INT]:
		ok(is_equal_approx(float(a), float(b)), "%s (got %s, expected %s)" % [msg, str(a), str(b)])
	else:
		ok(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func near(a: Vector2, b: Vector2, msg: String, tol: float = 0.6) -> void:
	ok(a.distance_to(b) <= tol, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func fresh(w: int = 3000, h: int = 2000) -> void:
	ed.load_doc(Model.map("W5", w, h))
	ed.view.set_view(Vector2(w, h) * 0.5, 1.0)
	ed.view.flush_updates()


func wall(points: Array, closed: bool = false) -> String:
	var w := Model.wall("solid")
	w["points"] = points
	w["closed"] = closed
	ed.add_items("w", [{"kind": "wall", "item": w}], false)
	return str(w["id"])


func doors() -> Array:
	return ed.arr("wall").filter(func(w: Dictionary) -> bool: return int(w.get("door", 0)) != Model.DOOR_NONE)


func key(code: Key, shift: bool = false) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	k.shift_pressed = shift
	return k


func run() -> void:
	await Library.wait_idle()
	test_num()
	test_door_snap_pure()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	fresh()
	await get_tree().process_frame
	test_shared_wall_door()
	test_door_tool_snapping()
	test_align_door()
	test_room_merge()
	test_room_subtract()
	test_building_merge()
	test_token_rotation()
	test_action_menu()
	await test_outline_fold()
	test_topbar_fit()
	await test_quit_saves_paint()
	await test_deleted_while_hidden()
	await test_workspace_switch()


# ---------------------------------------------------------------- finding 5

func test_num() -> void:
	var lang := I18n.language
	I18n.language = "de"
	eq(EdOps.num(1.5, 0.05), "1,5", "German decimal comma")
	eq(EdOps.num(5.0, 0.01), "5", "no trailing .0")
	eq(EdOps.num(0.6, 0.05), "0,6", "density")
	eq(EdOps.num(42.0, 0.01), "42", "whole cells")
	eq(EdOps.num(2.25, 0.25), "2,25", "quarter step")
	I18n.language = "en"
	eq(EdOps.num(1.5, 0.05), "1.5", "English decimal point")
	eq(EdOps.num(2.0, 0.1), "2", "English whole")
	I18n.language = lang

# ---------------------------------------------------------------- doors on the grid (pure)

func test_door_snap_pure() -> void:
	var g := {"type": "square", "px": 100.0, "offset": [0, 0]}
	var s := EdDoors.snap(Vector2(230, 500), Vector2(390, 500), g, 1.0)
	near(s["a"], Vector2(200, 500), "whole cells: start on a grid vertex")
	near(s["b"], Vector2(400, 500), "whole cells: end on a grid vertex")
	eq(float(s["cells"]), 2.0, "2 cells wide")
	var h := EdDoors.snap(Vector2(230, 500), Vector2(390, 500), g, 0.5)
	near(h["a"], Vector2(250, 500), "half cells: start on a cell edge midpoint")
	near(h["b"], Vector2(400, 500), "half cells: end")
	eq(float(h["cells"]), 1.5, "1.5 cells wide")
	var v := EdDoors.snap(Vector2(1100, 610), Vector2(1100, 640), g, 1.0, 1.0)
	eq(float(v["cells"]), 1.0, "click on a vertical wall: min 1 cell")
	ok(is_equal_approx((v["a"] as Vector2).x, 1100.0) and is_equal_approx(fposmod((v["a"] as Vector2).y, 100.0), 0.0), "vertical door on a vertex")
	# opening on a wall that is not aligned with the grid: width snapped, stays on the wall
	var wp := pv([[0, 0], [1000, 400]])
	var o := EdDoors.opening_on_wall(wp, false, Vector2(500, 200), Vector2(500, 200), g, {"width": 1.0, "step": 1.0})
	ok(not o.is_empty(), "opening on a slanted wall")
	eq(snappedf((o["a"] as Vector2).distance_to(o["b"]), 0.1), 100.0, "slanted wall: width = 1 cell")
	ok(MapGeo.dist_to_polyline(o["a"], wp) < 1.0 and MapGeo.dist_to_polyline(o["b"], wp) < 1.0, "slanted wall: both ends on the wall")
	# near the end of a segment the snapped door is shifted back onto it
	var o2 := EdDoors.opening_on_wall(pv([[0, 300], [300, 300]]), false, Vector2(290, 300), Vector2(290, 300), g, {"width": 1.0})
	near(o2["a"], Vector2(200, 300), "door near the corner shifted onto the segment (a)")
	near(o2["b"], Vector2(300, 300), "door near the corner shifted onto the segment (b)")
	# rooms: chaining wall pieces + doors into a loop
	var loop := EdRooms.chain([pv([[0, 0], [100, 0], [100, 100]]), pv([[0, 100], [0, 0]]), pv([[100, 100], [0, 100]])])
	eq(loop.size(), 4, "chain: three pieces form a 4-corner loop")
	eq(EdRooms.chain([pv([[0, 0], [100, 0]]), pv([[200, 0], [300, 0]])]).size(), 0, "chain: open pieces are no loop")

# ---------------------------------------------------------------- finding 1

func test_shared_wall_door() -> void:
	fresh()
	ed.set_tool("room")
	var r: EdTool = ed.tool
	r.set("merge", false)
	r.set("with_region", false)
	var w1: String = r.call("create_room", EdOps.room_points("rect", Vector2(500, 400), Vector2(1100, 800)))
	var w2: String = r.call("create_room", EdOps.room_points("rect", Vector2(1100, 300), Vector2(1800, 1000)))
	r.set("merge", true)
	r.set("with_region", true)
	ok(not w1.is_empty() and not w2.is_empty(), "two rooms sharing the edge x = 1100")
	ed.set_tool("door")
	var d: EdTool = ed.tool
	var before := JSON.stringify(ed.doc)
	var did: String = d.call("cut", w1, Vector2(1100, 610), Vector2(1100, 610))
	ok(not did.is_empty(), "door cut into the shared wall")
	var dp := EdOps.pts(ed.find("wall", did))
	near(dp[0], Vector2(1100, 600), "door snapped to the grid (a)")
	near(dp[1], Vector2(1100, 700), "door snapped to the grid (b)")
	var mid := Vector2(1100, 650)
	for w: Dictionary in ed.arr("wall"):
		if str(w["id"]) != did:
			var wpts := EdOps.pts(w)
			ok(MapGeo.dist_to_polyline(mid, wpts, bool(w.get("closed", false))) > 1.0, "no wall runs through the door (%s)" % str(w["id"]))
	ed.view.set_door_state(did, Model.DOOR_OPEN)
	ed.view.flush_updates()
	ok(ed.view.has_line_of_sight(Vector2(900, 650), Vector2(1400, 650)), "open door in the shared wall opens the line of sight (review finding 1)")
	ed.view.set_door_state(did, Model.DOOR_CLOSED)
	ed.view.flush_updates()
	ok(not ed.view.has_line_of_sight(Vector2(900, 650), Vector2(1400, 650)), "closed door blocks")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "one undo step restores both walls")
	ed.redo()
	eq(doors().size(), 1, "redo brings the door back")


func test_door_tool_snapping() -> void:
	fresh()
	var wid := wall([[0, 1500], [1000, 1500]])
	ed.set_tool("door")
	var d: EdTool = ed.tool
	var id1: String = d.call("cut", wid, Vector2(230, 1500), Vector2(390, 1500))
	eq(EdOps.pts(ed.find("wall", id1)), pv([[200, 1500], [400, 1500]]), "drag 230-390 snaps to 2 whole cells")
	ed.undo()
	d.set("snap_step", 0.5)
	var id2: String = d.call("cut", wid, Vector2(230, 1500), Vector2(390, 1500))
	eq(EdOps.pts(ed.find("wall", id2)), pv([[250, 1500], [400, 1500]]), "half cells: 1.5 cells from an edge midpoint")
	ed.undo()
	d.set("snap_step", 1.0)
	var id3: String = d.call("cut", wid, Vector2(230, 1500), Vector2(390, 1500), SHIFT)
	eq(EdOps.pts(ed.find("wall", id3)), pv([[230, 1500], [390, 1500]]), "⇧ places the door freely")
	ed.undo()
	d.set("snap_doors", false)
	var id4: String = d.call("cut", wid, Vector2(230, 1500), Vector2(390, 1500))
	eq(EdOps.pts(ed.find("wall", id4)), pv([[230, 1500], [390, 1500]]), "snapping option off")
	d.set("snap_doors", true)
	ed.undo()
	# the gesture: press / move / release on the wall, preview is snapped
	d.on_press(Vector2(230, 1502), M)
	d.on_move(Vector2(390, 1499), M)
	var prev: Dictionary = d.get("_snapped")
	ok(bool(prev.get("snapped", false)), "the preview shows the snapped opening")
	d.on_release(Vector2(390, 1499), M)
	eq(doors().size(), 1, "gesture cut a door")
	eq(EdOps.pts(doors()[0]), pv([[200, 1500], [400, 1500]]), "gesture door on the grid")
	# a window click: default width, snapped
	d.set("preset", "window")
	var piece := ""
	for w: Dictionary in ed.arr("wall"):
		if int(w.get("door", 0)) == Model.DOOR_NONE and MapGeo.dist_to_polyline(Vector2(760, 1500), EdOps.pts(w)) < 1.0:
			piece = str(w["id"])
	var win: String = d.call("cut", piece, Vector2(760, 1500), Vector2(760, 1500))
	eq(EdOps.pts(ed.find("wall", win)), pv([[700, 1500], [800, 1500]]), "window click snapped to one cell")
	eq(str(ed.find("wall", win)["preset"]), "window", "window preset")
	d.set("preset", "door")


func test_align_door() -> void:
	fresh()
	var wid := wall([[0, 1800], [1000, 1800]])
	ed.set_tool("door")
	var d: EdTool = ed.tool
	var did: String = d.call("cut", wid, Vector2(230, 1800), Vector2(390, 1800), SHIFT)
	eq(EdOps.pts(ed.find("wall", did)), pv([[230, 1800], [390, 1800]]), "free door before aligning")
	var before := JSON.stringify(ed.doc)
	ok(ed.align_door_to_grid(did), "align to grid")
	eq(EdOps.pts(ed.find("wall", did)), pv([[200, 1800], [400, 1800]]), "door aligned")
	var ends: Array = []
	for w: Dictionary in ed.arr("wall"):
		if str(w["id"]) != did:
			var p := EdOps.pts(w)
			ends.append(p[0].x)
			ends.append(p[p.size() - 1].x)
	ends.sort()
	eq(ends, [0.0, 200.0, 400.0, 1000.0], "wall pieces follow the door ends")
	ok(not ed.align_door_to_grid(did), "aligned door: nothing to do")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "align is one undo step")
	var free_id: String = d.call("add_free", Vector2(205, 1200), Vector2(290, 1200))
	ok(ed.align_door_to_grid(free_id), "free-standing door aligns")
	eq(EdOps.pts(ed.find("wall", free_id)), pv([[200, 1200], [300, 1200]]), "free-standing door on the grid")

# ---------------------------------------------------------------- room merge (room tool)

func test_room_merge() -> void:
	fresh()
	ed.set_tool("room")
	var r: EdTool = ed.tool
	var a: String = r.call("create_room", EdOps.room_points("rect", Vector2(200, 200), Vector2(600, 600)))
	ok(not a.is_empty(), "room A")
	eq(EdRooms.rooms(ed.doc).size(), 1, "one wall room")
	var before := JSON.stringify(ed.doc)
	# live preview while dragging B over A
	r.on_press(Vector2(500, 400), M)
	r.on_move(Vector2(900, 800), M)
	var prev: Dictionary = r.get("_preview")
	eq(int(prev.get("count", 0)), 1, "preview: merges with 1 room")
	eq((prev["outlines"] as Array).size(), 1, "preview: one merged outline")
	eq((prev["outlines"][0] as PackedVector2Array).size(), 8, "preview: merged outline has 8 corners")
	r.on_release(Vector2(900, 800), M)
	var rooms := EdRooms.rooms(ed.doc)
	eq(rooms.size(), 1, "B merged into A: one room")
	eq((rooms[0]["outline"] as PackedVector2Array).size(), 8, "merged outline (8 corners)")
	eq(ed.arr("wall").size(), 1, "one wall loop, interior walls gone")
	eq(ed.arr("region").size(), 1, "one region")
	ok(bool(ed.arr("wall")[0]["closed"]), "merged wall is closed")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "merge is one undo step")
	ed.redo()
	# doors on the outline stay, interior doors go
	fresh()
	ed.set_tool("room")
	r = ed.tool
	var c: String = r.call("create_room", EdOps.room_points("rect", Vector2(200, 900), Vector2(600, 1300)))
	ed.set_tool("door")
	var d: EdTool = ed.tool
	var outer_door: String = d.call("cut", c, Vector2(400, 1300), Vector2(400, 1300))
	var piece := ""
	for w: Dictionary in ed.arr("wall"):
		if int(w.get("door", 0)) == Model.DOOR_NONE:
			piece = str(w["id"])
	var inner_door: String = d.call("cut", piece, Vector2(600, 1100), Vector2(600, 1100))
	ok(not outer_door.is_empty() and not inner_door.is_empty(), "two doors in room C")
	ed.set_tool("room")
	r = ed.tool
	r.call("create_room", EdOps.room_points("rect", Vector2(600, 900), Vector2(1000, 1300)))
	rooms = EdRooms.rooms(ed.doc)
	eq(rooms.size(), 1, "D merged with C (shared edge)")
	ok(not ed.find("wall", outer_door).is_empty(), "the door on the outline keeps its id")
	ok(ed.find("wall", inner_door).is_empty(), "the door on the removed interior wall is gone")
	var odp := EdOps.pts(ed.find("wall", outer_door))
	var omid := (odp[0] + odp[odp.size() - 1]) * 0.5
	for w: Dictionary in ed.arr("wall"):
		if str(w["id"]) != outer_door:
			ok(MapGeo.dist_to_polyline(Vector2(600, 1100), EdOps.pts(w), bool(w.get("closed", false))) > 1.0, "no interior wall at x = 600")
			ok(MapGeo.dist_to_polyline(omid, EdOps.pts(w), bool(w.get("closed", false))) > 1.0, "the new wall is open at the kept door")
	eq(str(ed.find("wall", outer_door).get("group", "")), str(rooms[0]["group"]), "kept door belongs to the merged room")
	# merge off: overlapping room stays separate
	r.set("merge", false)
	r.call("create_room", EdOps.room_points("rect", Vector2(1500, 200), Vector2(1900, 600)))
	r.call("create_room", EdOps.room_points("rect", Vector2(1700, 400), Vector2(2100, 800)))
	r.set("merge", true)
	eq(EdRooms.rooms(ed.doc).size(), 3, "merge option off keeps rooms separate")


func test_room_subtract() -> void:
	fresh()
	ed.set_tool("room")
	var r: EdTool = ed.tool
	r.call("create_room", EdOps.room_points("rect", Vector2(100, 100), Vector2(700, 700)))
	var before := JSON.stringify(ed.doc)
	# ⌥ drag carves; preview shows the remaining outline
	r.on_press(Vector2(400, 0), {"alt": true})
	r.on_move(Vector2(800, 800), {"alt": true})
	var prev: Dictionary = r.get("_preview")
	eq(int(prev.get("count", 0)), 1, "subtract preview: 1 room")
	r.on_release(Vector2(800, 800), {"alt": true})
	var rooms := EdRooms.rooms(ed.doc)
	eq(rooms.size(), 1, "carved room remains one room")
	var b := Rect2(Vector2.ZERO, Vector2.ZERO)
	var o: PackedVector2Array = rooms[0]["outline"]
	b = Rect2(o[0], Vector2.ZERO)
	for q in o:
		b = b.expand(q)
	eq(b, Rect2(100, 100, 300, 600), "carved outline = left part")
	eq(ed.arr("region").size(), 1, "region follows the carve")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "carve is one undo step")
	# carve through the middle: two rooms
	ok(not str(r.call("create_room", EdOps.room_points("rect", Vector2(300, 0), Vector2(500, 800)), true)).is_empty(), "carve splits")
	eq(EdRooms.rooms(ed.doc).size(), 2, "split into two rooms")
	eq(ed.arr("region").size(), 2, "two regions")
	ed.undo()
	# carve inside: a pillar ring
	r.call("create_room", EdOps.room_points("rect", Vector2(300, 300), Vector2(500, 500)), true)
	eq(EdRooms.rooms(ed.doc).size(), 1, "inner carve keeps one room")
	eq(ed.arr("wall").size(), 2, "outer wall + pillar ring")
	ed.undo()
	eq(str(r.call("create_room", EdOps.room_points("rect", Vector2(2000, 1500), Vector2(2200, 1700)), true)), "", "carving empty space does nothing")

# ---------------------------------------------------------------- building tool merge / subtract

func test_building_merge() -> void:
	fresh()
	ed.set_tool("building")
	var t: EdTool = ed.tool
	t.call("add_shape", "rect", pv([[100, 100], [500, 500]]))
	eq(MapBuild.rooms(ed.doc).size(), 1, "building 1")
	var before := JSON.stringify(ed.doc)
	t.call("add_shape", "rect", pv([[400, 100], [800, 500]]))
	var rooms := MapBuild.rooms(ed.doc)
	eq(rooms.size(), 1, "overlapping building merged")
	eq((rooms[0]["outline"] as PackedVector2Array).size(), 4, "merged floor is one rectangle")
	eq(ed.arr("shape").size(), 1, "one floor")
	eq(ed.arr("wall").size(), 1, "one vision wall")
	ok(ed.sel.size() >= 2, "merged building is selected")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "building merge is one undo step")
	ed.redo()
	# live preview of the gesture
	t.on_press(Vector2(700, 300), M)
	t.on_move(Vector2(1100, 700), M)
	var prev: Dictionary = t.get("_preview")
	eq(int(prev.get("count", 0)), 1, "building preview: merges with 1")
	t.cancel()
	eq(MapBuild.rooms(ed.doc).size(), 1, "cancel leaves the building alone")
	# subtract through the middle
	t.call("add_shape", "rect", pv([[300, 0], [500, 600]]), {"subtract": true})
	eq(MapBuild.rooms(ed.doc).size(), 2, "carved into two buildings")
	eq(ed.arr("shape").size(), 2, "two floors")

# ---------------------------------------------------------------- token rotation

func test_token_rotation() -> void:
	fresh()
	var tk := Model.token("Scout")
	tk["pos"] = [550.0, 550.0]
	ed.add_items("t", [{"kind": "token", "item": tk}])
	var id := str(tk["id"])
	var before := JSON.stringify(ed.doc)
	ed.rotate_tokens(ed.selected_tokens(), 90.0, false)
	eq(Store.f(ed.find("token", id)["rotation"]), 90.0, "rotate 90°")
	eq(ed.view.get_token_node(id).get_rotation_deg(), 90.0, "token node follows")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "rotation is one undo step")
	ed.set_tool("select")
	var s: EdTool = ed.tool
	ok(s.on_key(key(KEY_R), {}), "R turns the selected token")
	eq(Store.f(ed.find("token", id)["rotation"]), 90.0, "R = +90°")
	ok(s.on_key(key(KEY_R, true), SHIFT), "⇧R turns back")
	eq(Store.f(ed.find("token", id)["rotation"]), 0.0, "⇧R = -90°")
	ok(s.on_wheel(1, SHIFT), "⇧ + wheel turns")
	ok(s.on_wheel(1, SHIFT), "⇧ + wheel turns again")
	eq(Store.f(ed.find("token", id)["rotation"]), 30.0, "two wheel notches = 30°")
	ok(not s.on_wheel(1, {"alt": true}), "⌥ wheel does not turn tokens")
	ed.undo()
	eq(Store.f(ed.find("token", id)["rotation"]), 0.0, "a wheel spin is one undo step")
	# rotation handle drag
	var rot := EdTokenRotate.new(ed)
	var hp := rot.handle_pos(ed.find("token", id))
	ok(hp.y < 550.0, "handle above the token at 0°")
	s.on_press(hp, M)
	eq(str(s.get("_mode")), "token_rot", "press on the handle starts turning")
	s.on_move(Vector2(900, 548), M)
	s.on_release(Vector2(900, 548), M)
	eq(Store.f(ed.find("token", id)["rotation"]), 90.0, "handle drag to the right = 90° (snapped)")
	ed.undo()
	eq(Store.f(ed.find("token", id)["rotation"]), 0.0, "handle drag is one undo step")
	# inspector field writes the same value
	ed.edit("r", [{"kind": "token", "id": id}], func(d: Dictionary) -> void: d["rotation"] = 45.0)
	ed.view.flush_updates()
	eq(ed.view.get_token_node(id).get_rotation_deg(), 45.0, "inspector rotation reaches the token")

# ---------------------------------------------------------------- action menu

static func torch_doc() -> Dictionary:
	var c := Model.composite("Torch")
	c["components"] = [Model.component("sprite"), Model.component("light"), Model.component("particles")]
	return c


func find_entry(entries: Array, text: String) -> Dictionary:
	for e: Dictionary in entries:
		if str(e.get("text", "")) == text:
			return e
	return {}


func texts(entries: Array) -> Array:
	return entries.map(func(e: Dictionary) -> String: return str(e.get("text", "-")))


func test_action_menu() -> void:
	fresh()
	MapAssets.register_composite("w5e-torch", torch_doc())
	var o := Model.map_object("w5e-torch")
	o["pos"] = [550.0, 550.0]
	ed.add_items("o", [{"kind": "object", "item": o}], false)
	ed.clear_selection()
	ed.view.flush_updates()
	var entries := ed.context_entries(Vector2(550, 550))
	var ext := find_entry(entries, "Extinguish")
	ok(not ext.is_empty(), "torch menu offers Extinguish: %s" % str(texts(entries)))
	ok(bool(entries[0].get("disabled", false)) and str(entries[0]["text"]).contains("start state"), "title line names the start state")
	ok(ed.is_selected("object", str(o["id"])), "right click selects the item")
	ok(not find_entry(entries, "Edit …").is_empty() and not find_entry(entries, "Delete  ⌫").is_empty(), "editor entries present")
	var before := JSON.stringify(ed.doc)
	(ext["call"] as Callable).call()
	var sw: Dictionary = ed.find("object", str(o["id"])).get("switches", {})
	eq(bool(sw.get("light", true)), false, "the torch starts extinguished (document)")
	ok(not ed.view.get_object_switch(str(o["id"]), "light"), "engine shows it extinguished")
	ok(not find_entry(ed.context_entries(Vector2(550, 550)), "Relight").is_empty(), "menu now offers Relight")
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "action is one undo step")
	ed.view.flush_updates()
	ok(ed.view.get_object_switch(str(o["id"]), "light"), "undo relights the torch")
	# door
	var wid := wall([[1000, 1000], [1600, 1000]])
	ed.set_tool("door")
	var did: String = ed.tool.call("cut", wid, Vector2(1300, 1000), Vector2(1300, 1000))
	ed.set_tool("select")
	ed.view.flush_updates()
	var de := ed.context_entries(Vector2(1350, 1000))
	ok(not find_entry(de, "Open door").is_empty(), "door menu: Open door %s" % str(texts(de)))
	ok(not find_entry(de, "Align to grid").is_empty(), "door menu: Align to grid")
	(find_entry(de, "Open door")["call"] as Callable).call()
	eq(int(ed.find("wall", did)["door_state"]), Model.DOOR_OPEN, "door starts open")
	ed.undo()
	eq(int(ed.find("wall", did)["door_state"]), Model.DOOR_CLOSED, "undo closes it")
	# token
	var tk := Model.token("Goblin")
	tk["pos"] = [2050.0, 550.0]
	ed.add_items("t", [{"kind": "token", "item": tk}], false)
	ed.view.flush_updates()
	var te := ed.context_entries(Vector2(2050, 550))
	ok(not find_entry(te, "Rotate 90° right").is_empty(), "token menu: rotate %s" % str(texts(te)))
	(find_entry(te, "Rotate 90° right")["call"] as Callable).call()
	eq(Store.f(ed.find("token", str(tk["id"]))["rotation"]), 90.0, "token start facing 90°")
	(find_entry(ed.context_entries(Vector2(2050, 550)), "Hide from players")["call"] as Callable).call()
	ok(bool(ed.find("token", str(tk["id"]))["hidden"]), "token starts hidden")
	# light
	var li := Model.light()
	li["pos"] = [2500.0, 1500.0]
	ed.add_items("l", [{"kind": "light", "item": li}], false)
	ed.view.flush_updates()
	var le := ed.context_entries(Vector2(2500, 1500))
	(find_entry(le, "Turn light off")["call"] as Callable).call()
	ok(not bool(ed.find("light", str(li["id"]))["enabled"]), "light starts off")
	# sound: on / off only (nothing plays in the editor)
	var so := Model.sound()
	so["pos"] = [2500.0, 300.0]
	ed.add_items("s", [{"kind": "sound", "item": so}], false)
	ed.view.flush_updates()
	var se := ed.context_entries(Vector2(2500, 300))
	ok(find_entry(se, "Play once").is_empty(), "no Play once in the editor")
	(find_entry(se, "Turn sound off")["call"] as Callable).call()
	ok(not bool(ed.find("sound", str(so["id"]))["enabled"]), "sound starts off")
	# region
	var rg := EdOps.make_region(pv([[100, 1400], [600, 1400], [600, 1900], [100, 1900]]), "Hall")
	ed.add_items("r", [{"kind": "region", "item": rg}], false)
	ed.view.flush_updates()
	var re := ed.context_entries(Vector2(350, 1650))
	(find_entry(re, "Revealed at the start")["call"] as Callable).call()
	ok(bool(ed.find("region", str(rg["id"]))["revealed"]), "region revealed at the start")
	# empty map area
	var me := ed.context_entries(Vector2(2900, 1900))
	ok(not find_entry(me, "Fit map").is_empty(), "empty area: map menu %s" % str(texts(me)))
	ok(ed.sel.is_empty(), "right click on empty space clears the selection")

# ---------------------------------------------------------------- outline fold (campaign finding 3)

func test_outline_fold() -> void:
	fresh()
	ed.set_tool("building")
	for i in 4:
		ed.tool.call("add_shape", "rect", pv([[100 + i * 500, 1500], [400 + i * 500, 1800]]))
	ed.set_tool("select")
	ed.show_dock_tab("layers")
	await get_tree().process_frame
	# layersedit (wave 9): the outliner (MapOutliner) replaced EdOutline; its sections fold the same animated way
	var outline: MapOutliner = null
	for n in ed.find_children("*", "", true, false):
		if n is MapOutliner:
			outline = n
	ok(outline != null, "outline found")
	if outline == null:
		return
	outline.rebuild()
	var sec: TreeItem = null
	var stack: Array = outline.tree.get_root().get_children()
	while not stack.is_empty() and sec == null:
		var s: TreeItem = stack.pop_front()
		if s.get_child_count() >= 2 and not s.collapsed and s.get_child(0).get_child_count() == 0:
			sec = s
		stack.append_array(s.get_children())
	ok(sec != null, "an open section with rows")
	if sec == null:
		return
	sec.collapsed = true                 # user clicks the fold arrow
	ok(not sec.collapsed and outline.is_folding(), "folding animates (rows still there)")
	await get_tree().create_timer(0.4).timeout
	ok(sec.collapsed and not outline.is_folding(), "folded after the animation")
	sec.collapsed = false
	var rows := sec.get_children()
	ok(outline.is_folding() and not rows[rows.size() - 1].visible, "unfolding reveals the rows one after another")
	await get_tree().create_timer(0.4).timeout
	ok(rows.all(func(r: TreeItem) -> bool: return r.visible), "all rows visible after unfolding")

# ---------------------------------------------------------------- top bar at the minimum window

func test_topbar_fit() -> void:
	var avail := (1100.0 - 216.0 - 1.0) * UI.scale     # content area at the minimum window, sidebar open
	var w := ed.fit_topbar(avail)
	ok(w <= avail, "top bar fits the minimum window (%d <= %d)" % [int(w), int(avail)])
	var narrow := 640.0 * UI.scale
	ok(ed.fit_topbar(narrow) <= narrow, "top bar fits even 640 px")
	# scene-editor package P1: zoom / grid / snap / fit moved to the quick bar; the overflow menu takes the save state, the
	# new-scene button and the map settings
	ok(ed.get("_more_btn").visible and not ed.get("_save_lbl").visible and not ed.get("_new_scene_btn").visible, "overflow menu takes the save state and the new-scene button when narrow")
	ed.fit_topbar(avail)
	ok(ed.get("_new_scene_btn").visible and ed.get("_props_btn").visible, "minimum window: the scene buttons and the map settings stay on the bar")
	# the rail: labelled at a wide window, an icon strip at the minimum window (canvas room)
	ok(not ed.sync_rail_layout(1600.0 * UI.scale), "wide window: the labelled rail")
	ok(ed.sync_rail_layout(avail), "minimum window: the rail is an icon strip")
	var editor: Control = ed.get("_editor")
	ok(editor.get_combined_minimum_size().x <= avail, "whole editor fits the minimum width (%d)" % int(editor.get_combined_minimum_size().x))
	ok(editor.get_combined_minimum_size().y <= 680.0 * UI.scale, "editor fits the minimum height (%d)" % int(editor.get_combined_minimum_size().y))
	ed.fit_topbar(3000.0)
	ok(not ed.get("_more_btn").visible, "wide window: no overflow")

# ---------------------------------------------------------------- findings 2, 3, 4 (library maps)

func test_quit_saves_paint() -> void:
	var id := ed.create_map("Quit test", 20, 15, 100.0)
	ok(ed.has_map() and ed.map_id == id, "library map open")
	ed.doc["terrain"]["enabled"] = true
	ed.view.update_terrain()
	ok(ed.view.terrain.is_configured(), "terrain configured")
	ed.view.terrain.paint(Vector2(300, 300), 1, 2.0)
	ed.mark_paint_dirty("terrain")
	ed._notification(NOTIFICATION_WM_CLOSE_REQUEST)
	ok(not ed.dirty and not bool(ed.paint_dirty["terrain"]), "quit wrote everything (review finding 3)")
	ok(FileAccess.file_exists(ed.painted_path("terrain")), "terrain PNG written synchronously on quit")
	ok(not str((Library.load_doc(id).get("terrain", {}) as Dictionary).get("file", "")).is_empty(), "saved document points at the PNG")
	await get_tree().process_frame


func test_deleted_while_hidden() -> void:
	var id := ed.create_map("Hidden delete", 20, 15, 100.0)
	await ed.save_now(true)
	ed.visible = false
	await get_tree().process_frame
	Library.delete_item(id)
	await get_tree().process_frame
	await get_tree().process_frame
	ok(not ed.has_map() or ed.map_id != id, "map deleted while the editor was hidden is closed (review finding 2)")
	ed.visible = true
	await get_tree().process_frame
	ok(not ed.has_map(), "editor shows the start screen")
	# reopening a stale editor through open() re-checks too
	var id2 := ed.create_map("Hidden delete 2", 20, 15, 100.0)
	await ed.save_now(true)
	ed.visible = false
	Library.delete_item(id2)
	ed.visible = true
	ed.open({})
	ok(not ed.has_map(), "open() closes a map that no longer exists")
	await ed.save_now(true)
	ok(not Library.has_item(id2), "nothing re-created")


func test_workspace_switch() -> void:
	var id := ed.create_map("Switch test", 20, 15, 100.0)
	var old_file := Library.doc_path(id)
	ed.set_tool("wall")
	ed.tool.call("add_point", Vector2(0, 0))
	ed.tool.call("add_point", Vector2(700, 0))
	ed.tool.call("finish")
	ok(ed.dirty, "unsaved edit before the switch")
	var nws := OS.get_temp_dir().path_join("dmc-ed-w5-ws-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(nws)
	App.set_workspace(nws)
	await get_tree().process_frame
	await Library.wait_idle()
	ok(not ed.has_map(), "editor closed the old workspace's map (review finding 4)")
	ok(not Library.has_item(id), "the map is not in the new workspace")
	var old: Variant = Store.read_json(old_file)
	ok(old is Dictionary and ((old as Dictionary).get("walls", []) as Array).size() == 1, "the unsaved edit went into the OLD workspace file")
	ed.save_now(true)
	ok(not Library.has_item(id), "saving afterwards writes nothing into the new workspace")
