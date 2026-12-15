extends Node
## Regression tests for the reviewer findings on the wave-6 box selection (docs/reports/wave6-select-fix.md):
##   1 a box can start inside a room / on a floor area (press on an unselected area = pending box)
##   2 the box follows the cursor when the view pans or zooms during the drag
##   3 items whose overlay is switched off are neither boxed nor clicked
##   4 big maps: no index rebuild on zoom, cached + warmed index, cheap per-frame updates
##   5 crossing uses the real band of thick lines (no square-cornered over-selection)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/select_fix_test.gd

var failures := 0
var ed: MapEditorView
var s: EdTool
const M := {}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	ok(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	test_band_geometry()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	await _fresh_map()
	test_room_press()
	test_floor_areas()
	await test_pan_zoom_follow()
	test_gizmos()
	test_band_in_editor()
	await test_big_map()
	ed.queue_free()


func _fresh_map() -> void:
	ed.load_doc(Model.map("Fix", 3000, 2000))
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await get_tree().process_frame
	ed.set_tool("select")
	s = ed.tool


func _keys(list: Array) -> Array:
	var out: Array = []
	for e: Dictionary in list:
		out.append(str(e["kind"]) + ":" + str(e["id"]))
	out.sort()
	return out


func _add(kind: String, d: Dictionary) -> String:
	ed.add_items("t", [{"kind": kind, "item": d}], false)
	return str(d["id"])


func _obj(x: float, y: float) -> String:
	var o := Model.map_object()
	o["pos"] = [x, y]
	return _add("object", o)


func _drag(a: Vector2, b: Vector2, m: Dictionary = M) -> Array:
	s.on_press(a, m)
	s.on_move((a + b) * 0.5, m)
	s.on_move(b, m)
	var preview: Array = s.call("box_preview")
	s.on_release(b, m)
	return preview

# ================================================================ 5 geometry

func test_band_geometry() -> void:
	var line := PackedVector2Array([Vector2(100, 1600), Vector2(900, 1600)])
	# reviewer's case: box 55 px from the end of a band of half-width 50
	ok(not MapHit.touches(MapHit.POLYLINE, line, 50.0, Rect2(938, 1640, 60, 60)), "box past the round end of a thick line is not touched")
	ok(MapHit.touches(MapHit.POLYLINE, line, 50.0, Rect2(930, 1620, 60, 60)), "box within the half-width of the end touches (dist 36)")
	ok(MapHit.touches(MapHit.POLYLINE, line, 50.0, Rect2(400, 1645, 50, 50)), "box overlapping the band beside the line touches")
	ok(not MapHit.touches(MapHit.POLYLINE, line, 50.0, Rect2(400, 1651, 50, 50)), "box just outside the band beside the line")
	# corner of a ring: the band is rounded, a box diagonal to the corner misses
	var ring := PackedVector2Array([Vector2(0, 0), Vector2(400, 0), Vector2(400, 400), Vector2(0, 400)])
	ok(not MapHit.touches(MapHit.RING, ring, 20.0, Rect2(416, 416, 30, 30)), "box diagonally off a thick ring corner (dist 22.6) is not touched")
	ok(MapHit.touches(MapHit.RING, ring, 20.0, Rect2(412, 412, 30, 30)), "box diagonally at a thick ring corner (dist 17) touches")
	# filled polygon with a stroke: inside always, band outside the edges, not the square corner
	ok(MapHit.touches(MapHit.POLYGON, ring, 10.0, Rect2(100, 100, 10, 10)), "box inside a stroked polygon")
	ok(MapHit.touches(MapHit.POLYGON, ring, 10.0, Rect2(405, 100, 10, 10)), "box on the stroke outside the edge")
	ok(not MapHit.touches(MapHit.POLYGON, ring, 10.0, Rect2(408, 408, 10, 10)), "box in the square corner of the grown bounds misses")
	# zero pad keeps the plain tests
	ok(MapHit.touches(MapHit.POLYLINE, line, 0.0, Rect2(400, 1590, 10, 20)), "thin line through a box")
	ok(not MapHit.touches(MapHit.POLYLINE, line, 0.0, Rect2(400, 1601, 10, 20)), "thin line beside a box")
	eq(MapHit.seg_rect_dist_sq(Vector2(0, 0), Vector2(100, 0), Rect2(50, -10, 10, 20)), 0.0, "segment through the rect: distance 0")
	ok(is_equal_approx(MapHit.seg_rect_dist_sq(Vector2(0, 0), Vector2(100, 0), Rect2(150, 30, 10, 10)), 50.0 * 50.0 + 30.0 * 30.0), "segment end to rect corner distance")
	ok(is_equal_approx(MapHit.seg_rect_dist_sq(Vector2(0, 0), Vector2(100, 0), Rect2(40, 20, 10, 10)), 400.0), "rect corner to segment distance")

# ================================================================ 1 box inside a room

func test_room_press() -> void:
	ed.set_tool("room")
	ed.tool.call("create_room", EdOps.room_points("rect", Vector2(200, 200), Vector2(1200, 1000)))
	ed.set_tool("select")
	s = ed.tool
	var o1 := _obj(400, 400)
	var o2 := _obj(600, 450)
	var o3 := _obj(800, 700)
	ed.view.flush_updates()
	eq(ed.arr("region").size(), 1, "room has a region")
	var reg: Dictionary = ed.arr("region")[0]
	var rid := str(reg["id"])
	var before := str(reg["points"])
	ed.clear_selection()
	var hits := ed.view.pick(Vector2(300, 300), s.call("pick_kinds"), {})
	eq(_keys(hits), ["region:" + rid], "empty floor inside the room picks only the region")
	# window from inside the room: a box, not a move
	s.on_press(Vector2(300, 300), M)
	eq(str(s.get("_mode")), "marquee", "press on the unselected room floor starts a box")
	eq(ed.sel.size(), 0, "nothing selected on press")
	var pv := _drag(Vector2(300, 300), Vector2(900, 800))
	eq(_keys(ed.sel), _keys([{"kind": "object", "id": o1}, {"kind": "object", "id": o2}, {"kind": "object", "id": o3}]), "window inside the room selects the 3 objects")
	eq(_keys(ed.sel), _keys(pv), "committed = preview")
	eq(str(reg["points"]), before, "the room did not move")
	# crossing from inside the room touches the room's wall and region too
	_drag(Vector2(1150, 300), Vector2(950, 1050))      # reaches the bottom wall at y 1000
	ok(ed.is_selected("region", rid), "crossing from inside touches the region")
	ok(ed.is_selected("wall", str(ed.arr("wall")[0]["id"])), "crossing from inside touches the room wall")
	# a click without dragging still selects the area (with its group: region + walls)
	ed.clear_selection()
	s.on_press(Vector2(300, 300), M)
	s.on_move(Vector2(301, 301), M)        # below the click threshold
	s.on_release(Vector2(301, 301), M)
	ok(ed.is_selected("region", rid), "click on the floor selects the room region")
	ok(ed.is_selected("wall", str(ed.arr("wall")[0]["id"])), "… with its grouped wall")
	eq(str(reg["points"]), before, "a click moves nothing")
	# dragging the now selected area moves it (old behaviour), undo restores
	s.on_press(Vector2(300, 300), M)
	eq(str(s.get("_mode")), "move", "press on a selected area starts a move")
	s.on_move(Vector2(500, 300), M)
	s.on_release(Vector2(500, 300), M)
	ok(str(reg["points"]) != before, "dragging the selected room moves it")
	ed.undo()
	reg = ed.find("region", rid)
	eq(str(reg["points"]), before, "undo puts the room back")
	# press on an object inside the room still grabs the object
	ed.clear_selection()
	s.on_press(Vector2(400, 400), M)
	eq(str(s.get("_mode")), "move", "press on an object in the room moves it")
	ok(ed.is_selected("object", o1), "… and selects it")
	s.cancel()
	# ⇧click on the floor adds the area, ESC during a pending box keeps the selection
	ed.select([{"kind": "object", "id": o2}])
	s.on_press(Vector2(300, 300), {"shift": true})
	s.on_release(Vector2(300, 300), {"shift": true})
	ok(ed.is_selected("object", o2) and ed.is_selected("region", rid), "⇧click on the floor adds the room")
	ed.select([{"kind": "object", "id": o2}])
	s.on_press(Vector2(300, 300), M)
	s.on_move(Vector2(700, 700), M)
	ok(s.cancel(), "ESC cancels the box")
	eq(_keys(ed.sel), ["object:" + o2], "ESC keeps the selection")
	# double click on the floor: first click selects, the second opens the inspector without moving
	ed.clear_selection()
	s.on_press(Vector2(300, 300), M)
	s.on_release(Vector2(300, 300), M)
	s.on_press(Vector2(300, 300), {"double": true})
	s.on_release(Vector2(300, 300), {"double": true})
	ok(ed.is_selected("region", rid), "double click keeps the room selected")
	eq(str(ed.find("region", rid)["points"]), before, "double click moves nothing")


func test_floor_areas() -> void:
	# a floor shape, a path and water count as background too; a locked map image with ⌥
	var sh := Model.pattern_shape("", "polygon")
	sh["points"] = [[1500.0, 200.0], [2400.0, 200.0], [2400.0, 900.0], [1500.0, 900.0]]
	var sid := _add("shape", sh)
	var o4 := _obj(1700, 400)
	ed.view.flush_updates()
	ed.clear_selection()
	ok(not ed.view.pick(Vector2(1600, 300), s.call("pick_kinds"), {}).is_empty(), "the floor shape is under the press point")
	_drag(Vector2(1600, 300), Vector2(1800, 500))
	eq(_keys(ed.sel), ["object:" + o4], "window started on a floor shape selects the object on it")
	s.on_press(Vector2(1600, 300), M)
	s.on_release(Vector2(1600, 300), M)
	ok(ed.is_selected("shape", sid), "click on the floor shape selects it")
	ok(Array(s.get("AREA_KINDS")).has("path") and Array(s.get("AREA_KINDS")).has("water") and Array(s.get("AREA_KINDS")).has("image"), "paths, water and map images are floor areas")
	ok(not Array(s.get("AREA_KINDS")).has("object") and not Array(s.get("AREA_KINDS")).has("token"), "objects and tokens are not")

# ================================================================ 2 pan / zoom during the drag

func test_pan_zoom_follow() -> void:
	ed.clear_selection()
	var a := Vector2(2900, 1950)
	s.on_press(a, M)
	s.on_move(Vector2(2500, 1500), M)
	ok(bool(s.get("_box_live")), "box is live")
	ed.view.pan_by(Vector2(-400, 0))
	await get_tree().process_frame
	var cur := ed.view.screen_to_map(ed.view.get_local_mouse_position())
	var r: Rect2 = s.get("_box_rect")
	eq(r, Rect2(a, Vector2.ZERO).expand(cur), "after a pan the box ends at the cursor's new map position")
	var z0 := ed.view.get_zoom()
	ed.view.set_view(ed.view.get_center(), z0 * 0.8)
	await get_tree().process_frame
	cur = ed.view.screen_to_map(ed.view.get_local_mouse_position())
	r = s.get("_box_rect")
	eq(r, Rect2(a, Vector2.ZERO).expand(cur), "after a zoom the box ends at the cursor's new map position")
	var pv: Array = s.call("box_preview")
	s.on_release(cur, M)
	eq(_keys(ed.sel), _keys(pv), "release commits what the box showed after the pan / zoom")
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await get_tree().process_frame

# ================================================================ 3 hidden overlays

func test_gizmos() -> void:
	var l := Model.light()
	l["pos"] = [2700.0, 1500.0]
	var lid := _add("light", l)
	var so := Model.sound()
	so["pos"] = [2750.0, 1550.0]
	var soid := _add("sound", so)
	var n := Model.map_note("N")
	n["pos"] = [2800.0, 1600.0]
	var nid := _add("note", n)
	var w := Model.wall()
	w["points"] = [[2500.0, 1400.0], [2900.0, 1400.0]]
	var wid := _add("wall", w)
	var door := Model.wall("door")
	door["points"] = [[2500.0, 1700.0], [2600.0, 1700.0]]
	var did := _add("wall", door)
	var rg := Model.region("R2")
	rg["points"] = [[2550.0, 1450.0], [2650.0, 1450.0], [2650.0, 1550.0], [2550.0, 1550.0]]
	var rgid := _add("region", rg)
	ed.view.flush_updates()
	var box_a := Vector2(2950, 1350)
	var box_b := Vector2(2450, 1750)
	_drag(box_a, box_b)
	for e: Array in [["light", lid], ["sound", soid], ["note", nid], ["wall", wid], ["wall", did], ["region", rgid]]:
		ok(ed.is_selected(e[0], e[1]), "visible %s is boxed" % e[0])
	for g in ["walls", "lights", "sounds", "notes", "regions"]:
		ed.view.set_gizmo_visible(g, false)
	_drag(box_a, box_b)
	for e: Array in [["light", lid], ["sound", soid], ["note", nid], ["wall", wid], ["region", rgid]]:
		ok(not ed.is_selected(e[0], e[1]), "%s with its overlay off is not boxed" % e[0])
	ok(ed.is_selected("wall", did), "a door stays selectable while its door badge is shown")
	ed.view.set_gizmo_visible("doors", false)
	_drag(box_a, box_b)
	ok(not ed.is_selected("wall", did), "a door with walls and doors overlays off is not boxed")
	# clicks follow the same rule: a press on the hidden light starts a box instead
	ed.clear_selection()
	s.on_press(Vector2(2700, 1500), M)
	eq(str(s.get("_mode")), "marquee", "press on a hidden light does not grab it")
	s.on_release(Vector2(2700, 1500), M)
	ok(not ed.is_selected("light", lid), "a click does not select a hidden light")
	for g in ["walls", "doors", "lights", "sounds", "notes", "regions"]:
		ed.view.set_gizmo_visible(g, true)
	s.on_press(Vector2(2700, 1500), M)
	s.on_release(Vector2(2700, 1500), M)
	ok(ed.is_selected("light", lid), "with the overlay back on the light is clicked again")

# ================================================================ 5 in the editor

func test_band_in_editor() -> void:
	var p := Model.path()
	p["points"] = [[100.0, 1600.0], [900.0, 1600.0]]
	p["width"] = 1.0              # 100 px band
	var pid := _add("path", p)
	ed.view.flush_updates()
	var b := EdSelectBox.new()
	b.build(ed, ["path"], false, 1.0)
	var hw := (ed.view.get_item_node("path", pid) as MapPath).get_width_px() * 0.5
	eq(hw, 50.0, "path half width")
	eq(b.hits(Rect2(938, 1640, 60, 60), true).size(), 0, "reviewer's box past the path end is not crossing it")
	eq(b.hits(Rect2(920, 1610, 60, 60), true).size(), 1, "box within reach of the path end crosses it")

# ================================================================ 4 big map

func test_big_map() -> void:
	var d := Model.map("Big", 20000, 15000)
	for i in 2000:
		var w := Model.wall()
		var x := float(i % 50) * 390.0 + 50.0
		var y := float(i / 50) * 370.0 + 50.0
		w["points"] = [[x, y], [x + 300.0, y], [x + 300.0, y + 200.0], [x + 60.0, y + 300.0]]
		(d["walls"] as Array).append(w)
	for i in 10000:
		var o := Model.map_object()
		o["pos"] = [float(i % 100) * 195.0 + 80.0, float(i / 100) * 145.0 + 80.0]
		o["rotation"] = float(i % 7) * 13.0
		(d["objects"] as Array).append(o)
	for i in 300:
		var l := Model.light()
		l["pos"] = [float(i % 20) * 990.0 + 40.0, float(i / 20) * 990.0 + 40.0]
		(d["lights"] as Array).append(l)
	ed.load_doc(d)
	ed.view.set_view(Vector2(10000, 7500), 0.08)
	ed.view.flush_updates()
	await get_tree().process_frame
	ed.set_tool("select")
	s = ed.tool
	var n_items := 12300
	# first drag builds the index
	ed.clear_selection()
	var b0 := int(s.get("builds"))
	var a := Vector2(20600, 15600)
	s.on_press(a, M)
	var t0 := Time.get_ticks_usec()
	s.on_move(a.lerp(Vector2(-500, -500), 0.1), M)
	var t_first := (Time.get_ticks_usec() - t0) / 1000.0
	eq(int(s.get("builds")), b0 + 1, "first drag builds the index once")
	# zoom during the drag: no rebuild, icons follow the new radius
	t0 = Time.get_ticks_usec()
	for k in 10:
		ed.view.set_view(Vector2(10000, 7500), 0.08 + k * 0.004)
		s.on_move(Vector2(16000 + k, 3000), M)
	var t_zoom := (Time.get_ticks_usec() - t0) / 10000.0
	eq(int(s.get("builds")), b0 + 1, "zooming during the drag does not rebuild the index")
	ok(t_zoom < 15.0, "update while zooming stays below a frame (%.1f ms)" % t_zoom)
	# whole map crossing: per-frame update without building the combined selection
	var times: Array = []
	for k in 20:
		t0 = Time.get_ticks_usec()
		s.on_move(Vector2(-500 - k, -500), M)
		times.append((Time.get_ticks_usec() - t0) / 1000.0)
	times.sort()
	eq((s.call("box_hits") as Array).size(), n_items, "crossing over the whole map hits every item")
	ok(float(times[10]) < 12.0, "whole-map update median %.1f ms" % float(times[10]))
	var pv: Array = s.call("box_preview")
	t0 = Time.get_ticks_usec()
	s.on_release(Vector2(-519, -500), M)
	var t_commit := (Time.get_ticks_usec() - t0) / 1000.0
	eq(ed.sel.size(), n_items, "commit selects every item")
	eq(_keys(ed.sel), _keys(pv), "big map: committed = preview")
	# a second drag without changes reuses the index (zoom in: icon picks stay small)
	ed.view.set_view(Vector2(2000, 1500), 1.0)
	ed.clear_selection()
	_drag(Vector2(180, 150), Vector2(2000, 1500))      # (180, 150) is empty floor between objects
	eq(int(s.get("builds")), b0 + 1, "an unchanged map reuses the index")
	var sel_before := ed.sel.size()
	ok(sel_before > 0, "small window selects something")
	# an edit invalidates it: lock one object through the editor, the next drag rebuilds
	var oid := str(ed.arr("object")[0]["id"])
	ed.edit("Lock", [{"kind": "object", "id": oid}], func(it: Dictionary) -> void: it["locked"] = true)
	ok(not bool(s.call("index_fresh")), "an edit marks the index stale")
	_drag(Vector2(0, 0), Vector2(400, 400))
	eq(int(s.get("builds")), b0 + 2, "the drag after an edit rebuilds")
	ok(not ed.is_selected("object", oid), "the locked object is not boxed after the rebuild")
	ed.undo()
	_drag(Vector2(0, 0), Vector2(400, 400))
	ok(ed.is_selected("object", oid), "after undo the object is boxed again")
	eq(int(s.get("builds")), b0 + 3, "undo rebuilds")
	# overlay toggle and filter chip invalidate through the signature
	ed.view.set_gizmo_visible("lights", false)
	ok(not bool(s.call("index_fresh")), "an overlay toggle marks the index stale")
	ed.view.set_gizmo_visible("lights", true)
	(s.get("filter") as Dictionary)["wall"] = false
	ok(not bool(s.call("index_fresh")), "a filter chip marks the index stale")
	(s.get("filter") as Dictionary)["wall"] = true
	# warm-up: after an edit the index is rebuilt in idle time, the next drag does not pay for it
	var o := ed.find("object", oid)
	ed.edit("Move", [{"kind": "object", "id": oid}], func(it: Dictionary) -> void: it["pos"] = [5000.0, 5000.0])
	ok(not bool(s.call("index_fresh")), "stale after the move")
	var deadline := Time.get_ticks_msec() + 3000
	while not bool(s.call("index_fresh")) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	ok(bool(s.call("index_fresh")), "the index is warmed up in idle time")
	var b_warm := int(s.get("builds"))
	_drag(Vector2(4900, 4900), Vector2(5100, 5100))
	eq(int(s.get("builds")), b_warm, "the drag after the warm-up builds nothing")
	ok(ed.is_selected("object", oid), "warm index knows the moved object (%s)" % str(o.get("pos")))
	print("  SELECT FIX big map (%d items): first live frame incl. build %.1f ms · zoom update %.2f ms · whole-map update median %.2f ms · commit %.1f ms" % [n_items, t_first, t_zoom, float(times[10]), t_commit])
