extends Node
## AutoCAD-style box selection of the map editor (wave 6): window (left → right, completely
## inside) vs crossing (right → left, touches), live preview, modifiers, layers / locks, speed.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/select_box_test.gd

var failures := 0
var ed: MapEditorView
var s: EdTool
const M := {}
var ids := {}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	ok(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	test_geometry()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Select", 3000, 2000))
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await get_tree().process_frame
	ed.set_tool("select")
	s = ed.tool
	_populate()
	test_kinds()
	test_layers_and_locks()
	test_tool_drag()
	test_modifiers()
	test_speed()
	ed.queue_free()

# ================================================================ pure geometry

func test_geometry() -> void:
	var r := Rect2(100, 100, 100, 100)
	ok(MapHit.seg_touches_rect(Vector2(50, 150), Vector2(250, 150), r), "segment through the box without an end inside")
	ok(not MapHit.seg_touches_rect(Vector2(50, 50), Vector2(250, 60), r), "segment above the box")
	ok(MapHit.seg_touches_rect(Vector2(50, 100), Vector2(250, 100), r), "segment on the border touches")
	ok(MapHit.seg_touches_rect(Vector2(0, 260), Vector2(260, 0), r), "diagonal through the box")
	ok(not MapHit.seg_touches_rect(Vector2(0, 150), Vector2(90, 0), r), "diagonal passing the corner outside")
	ok(MapHit.seg_touches_rect(Vector2(150, 0), Vector2(150, 300), r), "vertical segment through")
	var tri := PackedVector2Array([Vector2(0, 0), Vector2(1000, 0), Vector2(0, 1000)])
	ok(MapHit.polygon_touches_rect(tri, r), "box inside a polygon touches it")
	ok(not MapHit.inside(MapHit.POLYGON, tri, 0.0, r), "polygon around the box is not inside it")
	ok(not MapHit.polygon_touches_rect(PackedVector2Array([Vector2(600, 600), Vector2(700, 600), Vector2(650, 700)]), r), "far polygon")
	ok(MapHit.circle_touches_rect(Vector2(90, 90), 15.0, Rect2(100, 100, 50, 50)), "circle reaching over the corner (dist 14.1)")
	ok(not MapHit.circle_touches_rect(Vector2(90, 90), 14.0, Rect2(100, 100, 50, 50)), "circle stopping short of the corner")
	ok(not MapHit.circle_touches_rect(Vector2(80, 80), 20.0, Rect2(100, 100, 50, 50)), "circle near the corner but not touching (AABB overlaps)")
	ok(MapHit.inside(MapHit.CIRCLE, PackedVector2Array([Vector2(150, 150)]), 50.0, r), "circle exactly filling the box is inside")
	ok(not MapHit.inside(MapHit.CIRCLE, PackedVector2Array([Vector2(150, 150)]), 51.0, r), "circle sticking out")
	# modes
	eq(EdSelectBox.mode_of({}), "replace", "no modifier replaces")
	eq(EdSelectBox.mode_of({"shift": true}), "add", "⇧ adds")
	eq(EdSelectBox.mode_of({"cmd": true}), "toggle", "⌘ toggles")
	eq(EdSelectBox.mode_of({"shift": true, "cmd": true}), "remove", "⇧⌘ removes")
	ok(EdSelectBox.is_crossing(Vector2(100, 0), Vector2(50, 300)), "right → left is crossing")
	ok(not EdSelectBox.is_crossing(Vector2(100, 300), Vector2(150, 0)), "left → right is window (vertical direction irrelevant)")
	var a := {"kind": "wall", "id": "a"}
	var b := {"kind": "wall", "id": "b"}
	var c := {"kind": "light", "id": "c"}
	eq(_keys(EdSelectBox.combine([a, b], [b, c], "add")), ["light:c", "wall:a", "wall:b"], "combine add")
	eq(_keys(EdSelectBox.combine([a, b], [b, c], "toggle")), ["light:c", "wall:a"], "combine toggle")
	eq(_keys(EdSelectBox.combine([a, b], [b, c], "remove")), ["wall:a"], "combine remove")
	eq(_keys(EdSelectBox.combine([a, b], [c], "replace")), ["light:c"], "combine replace")

# ================================================================ scene

func _add(kind: String, d: Dictionary, key: String) -> void:
	ids[key] = str(d["id"])
	ed.add_items("t", [{"kind": kind, "item": d}], false)


func _populate() -> void:
	var w := Model.wall()
	w["points"] = [[100.0, 100.0], [900.0, 100.0]]
	_add("wall", w, "wall")
	var door := Model.wall("door")
	door["points"] = [[100.0, 300.0], [200.0, 300.0]]
	_add("wall", door, "door")
	var o := Model.map_object()
	o["pos"] = [500.0, 500.0]
	o["rotation"] = 45.0          # placeholder 100 × 100 → diamond, half diagonal 70.7
	_add("object", o, "obj")
	var t := Model.token("T")
	t["pos"] = [1500.0, 500.0]    # radius 50
	_add("token", t, "token")
	var l := Model.light()
	l["pos"] = [2000.0, 500.0]    # bright radius 4 cells = 400 px, icon radius 11
	_add("light", l, "light")
	var so := Model.sound()
	so["pos"] = [2400.0, 500.0]
	_add("sound", so, "sound")
	var n := Model.map_note("N")
	n["pos"] = [2700.0, 500.0]
	_add("note", n, "note")
	var r := Model.region("R")
	r["points"] = [[1000.0, 1000.0], [1400.0, 1000.0], [1400.0, 1400.0], [1000.0, 1400.0]]
	_add("region", r, "region")
	var p := Model.path()
	p["points"] = [[100.0, 1600.0], [900.0, 1600.0]]
	p["width"] = 1.0              # 100 px band
	_add("path", p, "path")
	var dr := Model.drawing("line")
	dr["points"] = [[1600.0, 1600.0], [2000.0, 1800.0]]
	dr["stroke_width"] = 4.0
	_add("drawing", dr, "line")
	var rect := Model.drawing("rect")
	rect["points"] = [[2200.0, 1500.0], [2600.0, 1900.0]]     # unfilled: only the outline counts
	_add("drawing", rect, "rect")
	var roof := Model.roof()
	roof["points"] = [[2200.0, 1000.0], [2600.0, 1300.0]]
	_add("roof", roof, "roof")
	var lab := Model.text_label("Hello")
	lab["pos"] = [1700.0, 1100.0]
	_add("label", lab, "label")
	ed.view.flush_updates()


func _hits(r: Rect2, crossing: bool, kinds: Array = [], alt: bool = false) -> Array:
	var b := EdSelectBox.new()
	b.build(ed, kinds if not kinds.is_empty() else s.call("pick_kinds", false), alt, UI.s(11) * ed.view.get_px_size())
	var out: Array = []
	for h: Dictionary in b.hits(r, crossing):
		out.append(h["id"])
	return out


func _has(r: Rect2, crossing: bool, key: String, alt: bool = false) -> bool:
	return _hits(r, crossing, [], alt).has(ids[key])


func _rc(x0: float, y0: float, x1: float, y1: float) -> Rect2:
	return Rect2(Vector2(x0, y0), Vector2.ZERO).expand(Vector2(x1, y1))


func test_kinds() -> void:
	# walls: a box over the middle of a wall (no vertex inside) — crossing yes, window no
	ok(_has(_rc(400, 50, 600, 150), true, "wall"), "crossing box over the middle of a wall selects it")
	ok(not _has(_rc(400, 50, 600, 150), false, "wall"), "window box over part of a wall does not")
	ok(_has(_rc(50, 50, 950, 150), false, "wall"), "window enclosing the whole wall selects it")
	ok(not _has(_rc(400, 110, 600, 200), true, "wall"), "crossing box below the wall misses it")
	# doors are walls (segment)
	ok(_has(_rc(140, 280, 160, 320), true, "door"), "crossing over a door")
	ok(not _has(_rc(140, 280, 160, 320), false, "door"), "window over half a door")
	# rotated object (diamond): AABB 429.3 … 570.7
	ok(_has(_rc(440, 440, 560, 560), true, "obj"), "crossing box inside the rotated object")
	ok(not _has(_rc(440, 440, 560, 560), false, "obj"), "window box inside the object does not select it")
	ok(not _has(_rc(560, 560, 600, 600), true, "obj"), "crossing box in the AABB corner of a rotated object misses it")
	ok(_has(_rc(420, 420, 580, 580), false, "obj"), "window around the rotated object")
	ok(not _has(_rc(440, 420, 580, 580), false, "obj"), "window cutting the object's left tip")
	# token circle r = 50
	ok(not _has(_rc(1540, 540, 1600, 600), true, "token"), "crossing in the token's AABB corner misses the circle")
	ok(_has(_rc(1530, 480, 1600, 520), true, "token"), "crossing over the token's edge")
	ok(_has(_rc(1440, 440, 1560, 560), false, "token"), "window around the token")
	ok(not _has(_rc(1460, 440, 1560, 560), false, "token"), "window cutting the token")
	# light: icon bounds, not the light radius
	ok(_has(_rc(1980, 480, 2020, 520), false, "light"), "window around the light icon")
	ok(_has(_rc(2005, 505, 2100, 600), true, "light"), "crossing over the light icon")
	ok(not _has(_rc(2015, 515, 2100, 600), true, "light"), "crossing inside the light radius but off the icon misses")
	ok(_has(_rc(2380, 480, 2420, 520), false, "sound"), "window around the sound icon")
	ok(_has(_rc(2690, 490, 2800, 600), true, "note"), "crossing over the note icon")
	# region polygon
	ok(_has(_rc(1100, 1100, 1200, 1200), true, "region"), "crossing box inside a region selects it")
	ok(not _has(_rc(1100, 1100, 1200, 1200), false, "region"), "window box inside a region does not")
	ok(_has(_rc(990, 990, 1410, 1410), false, "region"), "window around the region")
	# path: centre line + half width (50 px)
	ok(_has(_rc(400, 1630, 500, 1700), true, "path"), "crossing over the path band (off the centre line)")
	ok(not _has(_rc(400, 1660, 500, 1700), true, "path"), "crossing next to the path band")
	ok(_has(_rc(0, 1500, 1000, 1700), false, "path"), "window around the path band")
	ok(not _has(_rc(80, 1560, 920, 1640), false, "path"), "window around the centre line only")
	# drawn line
	ok(_has(_rc(1750, 1650, 1850, 1720), true, "line"), "crossing over a drawn line")
	ok(not _has(_rc(1600, 1700, 1700, 1800), true, "line"), "crossing beside a drawn line")
	ok(_has(_rc(1590, 1590, 2010, 1810), false, "line"), "window around a drawn line")
	# unfilled drawn rect: inside it there is nothing to touch
	ok(not _has(_rc(2300, 1600, 2500, 1800), true, "rect"), "crossing inside an unfilled rectangle misses it")
	ok(_has(_rc(2300, 1450, 2500, 1550), true, "rect"), "crossing over its outline")
	# roof polygon + label frame
	ok(_has(_rc(2300, 1100, 2400, 1200), true, "roof"), "crossing inside a roof")
	ok(_has(_rc(2190, 990, 2610, 1310), false, "roof"), "window around a roof")
	ok(not _has(_rc(2190, 990, 2500, 1310), false, "roof"), "window over part of a roof")
	ok(_has(_rc(1690, 1090, 1710, 1110), true, "label"), "crossing inside a text label")
	ok(_has(_rc(1400, 900, 2000, 1300), false, "label"), "window around a text label")
	# whole map
	var all := _hits(_rc(-10, -10, 3010, 2010), false)
	eq(all.size(), ids.size(), "window over the whole map selects every item")


func test_layers_and_locks() -> void:
	var lay := ed.layer("objects")
	var big := _rc(380, 380, 620, 620)
	lay["visible"] = false
	ok(not _has(big, false, "obj") and not _has(big, true, "obj"), "items on hidden layers are never box-selected")
	ok(not _has(big, false, "obj", true), "… not even with ⌥")
	lay["visible"] = true
	lay["locked"] = true
	ok(not _has(big, false, "obj"), "items on locked layers are skipped")
	ok(_has(big, false, "obj", true), "… unless ⌥ is held (as ⌥click)")
	lay["locked"] = false
	var o := ed.find("object", ids["obj"])
	o["locked"] = true
	ok(not _has(big, true, "obj"), "locked object skipped")
	ok(_has(big, true, "obj", true), "locked object with ⌥")
	o["locked"] = false
	# kind filter of the tool
	var f: Dictionary = s.get("filter")
	f["object"] = false
	ok(not _has(big, false, "obj"), "filtered kinds are not box-selected")
	f["object"] = true


# ---------------------------------------------------------------- the tool

func _keys(list: Array) -> Array:
	var out: Array = []
	for e: Dictionary in list:
		out.append(str(e["kind"]) + ":" + str(e["id"]))
	out.sort()
	return out


func _drag(a: Vector2, b: Vector2, m: Dictionary = M) -> Array:
	s.on_press(a, m)
	s.on_move((a + b) * 0.5, m)
	s.on_move(b, m)
	var preview: Array = s.call("box_preview")
	s.on_release(b, m)
	return preview


func test_tool_drag() -> void:
	ed.clear_selection()
	# window: left → right
	s.on_press(Vector2(380, 50), M)
	s.on_move(Vector2(620, 620), M)
	ok(not bool(s.call("box_is_crossing")), "left → right drag is a window")
	var hits: Array = s.call("box_hits")
	ok(_keys(hits).has("object:" + ids["obj"]), "live highlight while dragging (object inside)")
	ok(not _keys(hits).has("wall:" + ids["wall"]), "window does not highlight the crossed wall")
	ok(ed.sel.is_empty(), "the selection only changes on release")
	ok(bool(s.call("hides_selection")), "replacing drag hides the old selection")
	var preview: Array = s.call("box_preview")
	s.on_release(Vector2(620, 620), M)
	eq(_keys(ed.sel), _keys(preview), "release commits the previewed set (window)")
	# crossing: right → left over the same area
	ed.clear_selection()
	s.on_press(Vector2(620, 50), M)
	s.on_move(Vector2(380, 620), M)
	ok(bool(s.call("box_is_crossing")), "right → left drag is crossing")
	preview = s.call("box_preview")
	ok(_keys(preview).has("wall:" + ids["wall"]), "crossing previews the touched wall")
	s.on_release(Vector2(380, 620), M)
	eq(_keys(ed.sel), _keys(preview), "release commits the previewed set (crossing)")
	ok(ed.is_selected("wall", ids["wall"]) and ed.is_selected("object", ids["obj"]), "crossing selected wall + object")
	# preview follows the box (shrinking it drops items again)
	ed.clear_selection()
	s.on_press(Vector2(620, 50), M)
	s.on_move(Vector2(380, 620), M)
	s.on_move(Vector2(600, 400), M)
	ok(not _keys(s.call("box_hits")).has("object:" + ids["obj"]), "shrinking the box drops the object from the preview")
	s.on_release(Vector2(600, 400), M)
	ok(not ed.is_selected("object", ids["obj"]), "… and from the result")
	# ESC cancels and keeps the old selection
	ed.select([{"kind": "light", "id": ids["light"]}])
	s.on_press(Vector2(620, 50), M)
	s.on_move(Vector2(380, 620), M)
	ok(s.cancel(), "ESC cancels the box")
	s.on_release(Vector2(380, 620), M)
	eq(_keys(ed.sel), ["light:" + ids["light"]], "cancelled box keeps the selection")
	# a tiny drag is a click: on empty space it clears (no modifier) …
	s.on_press(Vector2(1200, 700), M)
	s.on_move(Vector2(1202, 701), M)
	ok(s.call("box_hits").is_empty(), "no preview below the click threshold")
	s.on_release(Vector2(1202, 701), M)
	ok(ed.sel.is_empty(), "tiny drag on empty space = click = clear")
	# … and keeps it with ⇧
	ed.select([{"kind": "light", "id": ids["light"]}])
	s.on_press(Vector2(1200, 700), {"shift": true})
	s.on_release(Vector2(1201, 700), {"shift": true})
	eq(ed.sel.size(), 1, "⇧click on empty space keeps the selection")
	# hint in the status bar while dragging
	s.on_press(Vector2(1200, 700), M)
	s.on_move(Vector2(1300, 800), M)
	ok(s.hint().contains("crossing") and s.hint().contains("⇧⌘"), "status hint explains window / crossing and modifiers")
	s.cancel()


func test_modifiers() -> void:
	var W := {"kind": "wall", "id": ids["wall"]}
	var O := {"kind": "object", "id": ids["obj"]}
	var T := {"kind": "token", "id": ids["token"]}
	# ⇧ adds (window around the token)
	ed.select([W])
	var pv := _drag(Vector2(1430, 430), Vector2(1570, 570), {"shift": true})
	eq(_keys(ed.sel), _keys([W, T]), "⇧ box adds")
	eq(_keys(ed.sel), _keys(pv), "⇧: committed = preview")
	# ⌘ toggles: crossing over wall + object → wall leaves, object joins
	pv = _drag(Vector2(620, 50), Vector2(380, 620), {"cmd": true})
	eq(_keys(ed.sel), _keys([O, T]), "⌘ box toggles")
	eq(_keys(ed.sel), _keys(pv), "⌘: committed = preview")
	# ⇧⌘ removes
	pv = _drag(Vector2(1430, 430), Vector2(1570, 570), {"shift": true, "cmd": true})
	eq(_keys(ed.sel), _keys([O]), "⇧⌘ box removes")
	eq(_keys(ed.sel), _keys(pv), "⇧⌘: committed = preview")
	ok(not bool(s.call("hides_selection")), "nothing hidden after release")
	# modifier changes during the drag: the last state counts, preview follows
	ed.select([W])
	s.on_press(Vector2(1430, 430), M)
	s.on_move(Vector2(1570, 570), M)
	eq(_keys(s.call("box_preview")), _keys([T]), "plain drag previews a replacement")
	s.on_move(Vector2(1570, 570), {"shift": true})
	eq(_keys(s.call("box_preview")), _keys([W, T]), "pressing ⇧ mid-drag switches the preview to add")
	s.on_release(Vector2(1570, 570), {"shift": true})
	eq(_keys(ed.sel), _keys([W, T]), "… and commits it")
	# ⌥ includes locked items
	var o := ed.find("object", ids["obj"])
	o["locked"] = true
	_drag(Vector2(380, 380), Vector2(620, 620))
	ok(not ed.is_selected("object", ids["obj"]), "locked object not box-selected")
	_drag(Vector2(380, 380), Vector2(620, 620), {"alt": true})
	ok(ed.is_selected("object", ids["obj"]), "⌥ box selects the locked object")
	o["locked"] = false


func test_speed() -> void:
	# 1500 walls + 3000 objects + 300 lights, like the editor stress test
	var d := Model.map("Big", 12000, 9000)
	for i in 1500:
		var w := Model.wall()
		var x := float(i % 50) * 230.0 + 50.0
		var y := float(i / 50) * 290.0 + 50.0
		w["points"] = [[x, y], [x + 200.0, y], [x + 200.0, y + 120.0], [x + 60.0, y + 200.0]]
		(d["walls"] as Array).append(w)
	for i in 3000:
		var o := Model.map_object()
		o["pos"] = [float(i % 60) * 195.0 + 80.0, float(i / 60) * 175.0 + 80.0]
		o["rotation"] = float(i % 7) * 13.0
		(d["objects"] as Array).append(o)
	for i in 300:
		var l := Model.light()
		l["pos"] = [float(i % 20) * 590.0 + 40.0, float(i / 20) * 590.0 + 40.0]
		(d["lights"] as Array).append(l)
	ed.load_doc(d)
	ed.view.set_view(Vector2(6000, 4500), 0.25)
	ed.view.flush_updates()
	var b := EdSelectBox.new()
	var t0 := Time.get_ticks_usec()
	b.build(ed, s.call("pick_kinds", false), false, UI.s(11) * ed.view.get_px_size())
	var t_build := (Time.get_ticks_usec() - t0) / 1000.0
	eq(b.size(), 4800, "index holds every item")
	t0 = Time.get_ticks_usec()
	var n_small := 0
	for k in 60:      # a box growing over 60 frames, crossing
		n_small = b.query(Rect2(Vector2(3000 - k * 20, 3000 - k * 15), Vector2(k * 40 + 10, k * 30 + 10)), true).size()
	var t_small := (Time.get_ticks_usec() - t0) / 1000.0 / 60.0
	t0 = Time.get_ticks_usec()
	var n_all := b.query(Rect2(-100, -100, 12200, 9200), false).size()
	var t_all := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	var n_cross := b.query(Rect2(2000, 2000, 6000, 4000), true).size()
	var t_cross := (Time.get_ticks_usec() - t0) / 1000.0
	eq(n_all, 4800, "window over the whole big map")
	ok(n_small > 0 and n_cross > n_small, "queries find items")
	ok(t_small < 4.0, "growing box query stays far below a frame (%.2f ms)" % t_small)
	ok(t_all < 40.0, "whole-map window query (%.1f ms)" % t_all)
	print("  SELECT BOX (4800 items): build %.1f ms · growing box %.2f ms/frame · whole map %.1f ms · half map crossing %.1f ms (%d hits)" % [t_build, t_small, t_all, t_cross, n_cross])
	# live drag through the tool on the big map: the same numbers end to end
	ed.clear_selection()
	t0 = Time.get_ticks_usec()
	s.on_press(Vector2(8000, 100), M)
	for k in 30:
		s.on_move(Vector2(8000 - k * 200, 100 + k * 150), M)
	var t_drag := (Time.get_ticks_usec() - t0) / 1000.0
	var pv: Array = s.call("box_preview")
	s.on_release(Vector2(8000 - 29 * 200, 100 + 29 * 150), M)
	eq(_keys(ed.sel), _keys(pv), "big map: committed = preview")
	print("  SELECT BOX tool drag on the big map: 30 updates incl. index build %.1f ms (%d selected)" % [t_drag, ed.sel.size()])
