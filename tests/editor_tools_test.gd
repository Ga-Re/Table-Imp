extends Node
## Map editor — wave 3 tools (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/editor_tools_test.gd
## Every new tool is driven through simulated input (on_press / on_move / on_release / keys) or
## its public methods; undo / redo must restore the document exactly.

var failures := 0
var ed: MapEditorView
const M := {}
const SHIFT := {"shift": true}
const CMD := {"cmd": true}
const ALT := {"alt": true}
const DBL := {"double": true}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) in [TYPE_FLOAT, TYPE_INT] and typeof(b) in [TYPE_FLOAT, TYPE_INT]:
		ok(is_equal_approx(float(a), float(b)), "%s (got %s, expected %s)" % [msg, str(a), str(b)])
	else:
		ok(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func _load(doc: Dictionary) -> void:
	ed.load_doc(doc)
	ed.view.set_view(Store.v2(doc["size"]) * 0.5, 1.0)


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func click(p: Vector2, m: Dictionary = M) -> void:
	ed.tool.on_move(p, m)
	ed.tool.on_press(p, m)
	ed.tool.on_release(p, m)


func drag(a: Vector2, b: Vector2, m: Dictionary = M, steps: int = 4) -> void:
	ed.tool.on_move(a, m)
	ed.tool.on_press(a, m)
	for i in range(1, steps + 1):
		ed.tool.on_move(a.lerp(b, float(i) / float(steps)), m)
	ed.tool.on_release(b, m)


func key(code: Key, m: Dictionary = M) -> bool:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.shift_pressed = bool(m.get("shift", false))
	e.meta_pressed = bool(m.get("cmd", false))
	return ed.handle_key(e)


## Undo must give `before` back, redo `after` — exactly.
func undo_redo(before: Dictionary, what: String) -> void:
	var after: Dictionary = ed.doc.duplicate(true)
	var sel: Array = ed.sel.duplicate(true)
	ed.undo()
	ok(ed.doc == before, what + ": undo restores the document exactly")
	ed.redo()
	ok(ed.doc == after, what + ": redo restores the document exactly")
	if ed.sel.is_empty() and not sel.is_empty():
		ed.select(sel)               # undoing a creation drops the selection; tests go on with it


func snap_doc() -> Dictionary:
	return ed.doc.duplicate(true)


func run() -> void:
	await Library.wait_idle()
	MapTextures.synchronous = true
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	_load(Model.map("Tools", 3000, 2000))
	await get_tree().process_frame
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	test_palette_groups()
	test_texture_palette()
	test_path_tool()
	test_floor_tool()
	test_building_tool()
	test_roof_tool()
	test_water_tool()
	test_text_tool()
	test_selection_ops()
	test_prefab_tool()
	test_trace_tool()
	test_scatter_tool()
	test_terrain_tool()
	test_cave_tool()
	test_outline_inspector_export()
	await test_save_reload()
	test_perf_big_map()
	ed.queue_free()

# ================================================================ palette / pickers

## scene-editor package P1: the labelled rail (EdRail) in the order of the approved preview; token, region, fog, image,
## trace and grid left the rail AND their letter keys (still loaded: set_tool and the map settings window reach them).
const OFF_RAIL := ["token", "region", "fog", "image", "trace", "grid"]


func test_palette_groups() -> void:
	var keys := {}
	for def in MapEditorView.TOOLS:
		var tid: String = def["id"]
		ok(ed.tools.has(tid), "tool script loaded: " + tid)
		if tid in OFF_RAIL:
			ok(ed.tool_group(tid).is_empty() and not ed._tool_buttons.has(tid), "off the rail: " + tid)
			eq(int(def["key"]), KEY_NONE, "no letter key any more: " + tid)
		else:
			ok(tid == "select" or not ed.tool_group(tid).is_empty(), "tool is in a palette category: " + tid)
			ok(ed._tool_buttons.has(tid), "palette button exists: " + tid)
		if int(def["key"]) != KEY_NONE:
			ok(not keys.has(def["key"]), "shortcut is unique: %s (%s)" % [tid, OS.get_keycode_string(def["key"])])
			keys[def["key"]] = tid
		ok(UI.has_icon(str(def["icon"])), "tool icon exists: " + str(def["icon"]))
	for g in MapEditorView.TOOL_GROUPS:
		ok(UI.has_icon(str(g["icon"])), "category icon exists: " + str(g["icon"]))
	# the rail order of the approved preview "Main"
	var order: Array = []
	for g in MapEditorView.TOOL_GROUPS:
		order.append([str(g["id"]), g["tools"]])
	eq(str(order), str([["terrain", ["terrain", "water", "cave", "path"]], ["build", ["building", "room", "floor", "wall", "door", "roof", "stairs"]],
		["furnish", ["object", "scatter", "prefab"]], ["light", ["light", "sound"]], ["annotate", ["text", "draw", "note", "measure"]]]), "rail sections and order")
	for tid: String in ["path", "floor", "terrain", "water", "building", "roof", "cave", "scatter", "text", "prefab", "trace"]:
		ed.set_tool(tid)
		eq(ed.tool.id, tid, "set_tool " + tid)
		var gid := ed.tool_group(tid)
		if not gid.is_empty():
			for k: String in ed._group_folds:
				eq((ed._group_folds[k] as Collapsible).is_expanded(), k == gid, "only the category of %s is unfolded (%s)" % [tid, k])
		else:
			ok(not ed._tool_buttons.values().any(func(b: Button) -> bool: return b.button_pressed), "an off-rail tool presses no rail row: " + tid)
		ok(ed._opt_box.get_child_count() > 0, "tool options built: " + tid)
		ok(not ed.tool.hint().is_empty(), "tool has a hint: " + tid)
	ok(key(KEY_A), "shortcut A handled")
	eq(ed.tool.id, "path", "A = path tool")
	key(KEY_E)
	eq(ed.tool.id, "floor", "E = floor tool")
	key(KEY_Y)
	eq(ed.tool.id, "terrain", "Y = terrain brush")
	for k: Key in [KEY_T, KEY_N, KEY_F, KEY_I, KEY_Z]:
		ed.set_tool("select")
		key(k)
		eq(ed.tool.id, "select", "the retired letter %s chooses no tool" % OS.get_keycode_string(k))
	ed.set_tool("terrain")
	key(KEY_G)
	eq(ed.tool.id, "terrain", "G chooses no tool")
	ed.open_tool_group("build")
	eq(ed.tool_group(ed.tool.id), "build", "category header activates its last tool")
	ed.set_tool("select")


func test_texture_palette() -> void:
	var got := []
	var pal := EdTexturePalette.create(["path", "wall"], ["path", "wall"], {"builtin": "cobble_road"}, func(src: Dictionary) -> void: got.append(src))
	add_child(pal)
	ok(pal.count() >= MapTextures.keys("path").size() + MapTextures.keys("wall").size(), "palette lists the built-in path + wall textures (%d)" % pal.count())
	var found := -1
	for i in pal.count():
		if str(pal.source_at(i).get("builtin", "")) == "hedge":
			found = i
	ok(found >= 0, "hedge is in the path palette")
	pal.pick_index(found)
	eq(got.size(), 1, "picked emitted once")
	eq(str(got[0].get("builtin", "")), "hedge", "picked source")
	EdTexturePalette.remember("unit_test", {"asset_id": "", "builtin": "hedge"})
	eq(str(EdTexturePalette.recall("unit_test", {"builtin": "dirt_road"})["builtin"]), "hedge", "last used texture is remembered per tool")
	eq(str(EdTexturePalette.recall("unit_test_none", {"builtin": "dirt_road"})["builtin"]), "dirt_road", "fallback without memory")
	pal.queue_free()
	for cat: String in ["terrain", "pattern", "roof"]:
		for k in MapTextures.keys(cat):
			ok(not EdTexturePalette.source_name({"builtin": k}).is_empty(), "name of built-in " + k)

# ================================================================ path

func test_path_tool() -> void:
	ed.set_tool("path")
	var t: EdShapeTool = ed.tool
	var before := snap_doc()
	click(Vector2(200, 200))
	ok(t.is_drawing(), "first click starts a path")
	click(Vector2(600, 200))
	click(Vector2(600, 600))
	ed.tool.on_move(Vector2(900, 650), M)
	eq(ed.arr("path").size(), 1, "live preview item is in the document while drawing")
	eq(MapItems.points(ed.arr("path")[0]).size(), 4, "preview has the hover point")
	ok(key(KEY_ENTER), "Enter finishes the path")
	ok(not t.is_drawing(), "path finished")
	eq(ed.arr("path").size(), 1, "one path created")
	var p: Dictionary = ed.arr("path")[0]
	eq(MapItems.points(p).size(), 3, "path has the three clicked points")
	eq(MapItems.points(p)[2], Vector2(600, 600), "points are snapped to the grid")
	ok(ed.is_selected("path", str(p["id"])), "new path is selected")
	ok(ed.view.get_item_node("path", str(p["id"])) != null, "path node exists in the view")
	undo_redo(before, "path")
	# node editing
	p = ed.arr("path")[0]
	var b2 := snap_doc()
	drag(Vector2(600, 200), Vector2(800, 100))
	eq(MapItems.points(ed.arr("path")[0])[1], Vector2(800, 100), "dragging a handle moves the node")
	undo_redo(b2, "move path node")
	b2 = snap_doc()
	var idx := t.insert_node(Vector2(400, 150))
	ok(idx > 0, "insert node")
	eq(MapItems.points(ed.arr("path")[0]).size(), 4, "node inserted")
	undo_redo(b2, "insert path node")
	b2 = snap_doc()
	ok(t.delete_node(idx), "delete node")
	eq(MapItems.points(ed.arr("path")[0]).size(), 3, "node deleted")
	undo_redo(b2, "delete path node")
	ed.undo()
	# options form edits the selected path, with undo, and updates the template
	b2 = snap_doc()
	t._form.setter.call("width", 2.5)
	eq(ed.arr("path")[0]["width"], 2.5, "form edits the selected path")
	eq(t.template["width"], 2.5, "form updates the template for new paths")
	undo_redo(b2, "path width")
	t._form.setter.call("__merge", {"asset_id": "", "builtin": "hedge"})
	eq(str(ed.arr("path")[0]["builtin"]), "hedge", "texture pick changes the selected path")
	eq(str(EdTexturePalette.recall("path", {})["builtin"]), "hedge", "path tool remembers its texture")
	# optional wall generation
	b2 = snap_doc()
	var wid := str(t.call("make_wall"))
	ok(not wid.is_empty(), "wall created along the path")
	ok(EdOps.pts(ed.find("wall", wid)).size() >= 3, "wall follows the curve")
	undo_redo(b2, "wall along path")
	ed.undo()
	# closing the loop by clicking the first point, ⌫ removes the last point, ESC cancels
	ed.clear_selection()
	b2 = snap_doc()
	click(Vector2(1000, 1000))
	click(Vector2(1400, 1000))
	click(Vector2(1400, 1400))
	click(Vector2(1000, 1400))
	click(Vector2(1200, 1600))
	ok(key(KEY_BACKSPACE), "backspace handled while drawing")
	click(Vector2(1000, 1000))
	ok(not t.is_drawing(), "click on the first point finishes")
	eq(ed.arr("path").size(), 2, "second path created")
	var loop: Dictionary = ed.arr("path")[1]
	ok(bool(loop["closed"]), "path is closed")
	eq(MapItems.points(loop).size(), 4, "closed path has 4 points (last one removed)")
	undo_redo(b2, "closed path")
	ed.clear_selection()
	b2 = snap_doc()
	var steps := ed.hist.ur.get_version()
	click(Vector2(2000, 300))
	click(Vector2(2200, 300))
	ok(key(KEY_ESCAPE), "ESC handled")
	ok(not t.is_drawing(), "ESC cancels the path")
	ok(ed.doc == b2, "cancelled path leaves the document untouched")
	eq(ed.hist.ur.get_version(), steps, "cancelled path creates no undo step")
	# ⌘Z while drawing takes back the last point only
	click(Vector2(2000, 300))
	click(Vector2(2200, 300))
	click(Vector2(2400, 500))
	ed.undo()
	ok(t.is_drawing(), "⌘Z while drawing keeps the gesture")
	eq(t._pts.size(), 2, "⌘Z removed the last point")
	ed.tool.on_right_click(Vector2(2300, 300), M)
	eq(ed.arr("path").size(), 3, "right click finishes")
	# freehand: press + drag
	ed.clear_selection()
	ed.tool.on_move(Vector2(300, 1500), SHIFT)
	ed.tool.on_press(Vector2(300, 1500), SHIFT)
	for i in 30:
		ed.tool.on_move(Vector2(300 + i * 20, 1500 + sin(i * 0.4) * 60.0), SHIFT)
	ed.tool.on_release(Vector2(880, 1500), SHIFT)
	ok(t.is_drawing(), "freehand stroke keeps the path open for more points")
	ok(t._pts.size() >= 4 and t._pts.size() < 30, "freehand stroke is simplified (%d points)" % t._pts.size())
	key(KEY_ENTER)
	eq(ed.arr("path").size(), 4, "freehand path created")
	# blocking path = derived wall
	var hedge: Dictionary = ed.arr("path")[3]
	ed.edit("block", [{"kind": "path", "id": str(hedge["id"])}], func(d: Dictionary) -> void: d["wall_preset"] = "solid")
	ed.view.flush_updates()
	ok(ed.view.derived_walls().size() >= 1, "blocking path produces a runtime wall")
	ok(EdExport.doc_with_derived(ed)["walls"].size() > ed.arr("wall").size(), "export contains the derived walls")
	eq(ed.arr("wall").size(), (ed.doc["walls"] as Array).size(), "doc.walls itself is not modified by the export")
	# public add_shape
	var pid := t.add_shape("path", pv([[100, 1800], [500, 1800]]))
	ok(not pid.is_empty(), "add_shape path")
	eq(t.add_shape("path", pv([[100, 1800]])), "", "degenerate path is refused")
	# leaving the tool keeps a complete path
	ed.clear_selection()
	var n := ed.arr("path").size()
	click(Vector2(2500, 1500))
	click(Vector2(2700, 1500))
	ed.set_tool("select")
	eq(ed.arr("path").size(), n + 1, "switching the tool finishes a complete path")

# ================================================================ floor / pattern shapes

func test_floor_tool() -> void:
	ed.set_tool("floor")
	var t: EdShapeTool = ed.tool
	ed.clear_selection()
	t.shape = "rect"
	var before := snap_doc()
	drag(Vector2(200, 800), Vector2(600, 1100))
	eq(ed.arr("shape").size(), 1, "rect floor created")
	var s: Dictionary = ed.arr("shape")[0]
	eq(str(s["kind"]), "rect", "kind rect")
	eq(MapItems.box(s), Rect2(200, 800, 400, 300), "rect box")
	undo_redo(before, "floor rect")
	# resize by a corner handle (opposite corner stays)
	var b2 := snap_doc()
	drag(Vector2(600, 1100), Vector2(700, 1200))
	eq(MapItems.box(ed.arr("shape")[0]), Rect2(200, 800, 500, 400), "corner handle resizes the rect")
	undo_redo(b2, "floor resize")
	# convert to polygon, then node editing works
	b2 = snap_doc()
	ok(t.to_polygon(), "convert to polygon")
	eq(str(ed.arr("shape")[0]["kind"]), "polygon", "is polygon now")
	eq(MapItems.points(ed.arr("shape")[0]).size(), 4, "4 corners")
	undo_redo(b2, "to polygon")
	ok(t.move_node(0, Vector2(150, 750)), "move polygon node")
	eq(MapItems.points(ed.arr("shape")[0])[0], Vector2(150, 750), "node moved")
	# a tiny drag creates nothing
	ed.clear_selection()
	var n := ed.arr("shape").size()
	var hc := ed.hist.ur.get_version()
	drag(Vector2(1000, 300), Vector2(1000, 300))
	eq(ed.arr("shape").size(), n, "degenerate rect is discarded")
	eq(ed.hist.ur.get_version(), hc, "no undo step for a discarded rect")
	# polygon mode
	t.shape = "polygon"
	b2 = snap_doc()
	click(Vector2(1000, 300))
	click(Vector2(1400, 300))
	click(Vector2(1400, 600))
	click(Vector2(1000, 600), DBL)
	ok(not t.is_drawing(), "double click finishes the polygon")
	eq(ed.arr("shape").size(), n + 1, "polygon floor created")
	eq(MapItems.points(ed.arr("shape")[n]).size(), 4, "polygon has 4 corners")
	undo_redo(b2, "floor polygon")
	# two clicks + Enter: not enough corners -> discarded
	ed.clear_selection()
	click(Vector2(1800, 300))
	click(Vector2(1900, 300))
	key(KEY_ENTER)
	eq(ed.arr("shape").size(), n + 1, "polygon with two corners is discarded")
	ok(not t.is_drawing(), "gesture ended")
	# ellipse
	t.shape = "ellipse"
	drag(Vector2(1800, 800), Vector2(2200, 1000))
	eq(str(ed.arr("shape")[n + 1]["kind"]), "ellipse", "ellipse created")
	# texture / rotation / tint / outline through the form
	t._form.setter.call("tex_rotation", 45.0)
	t._form.setter.call("tint", "#ffcc99")
	t._form.setter.call("outline_width", 0.1)
	t._form.setter.call("__merge", {"asset_id": "", "builtin": "wood_planks"})
	var e: Dictionary = ed.arr("shape")[n + 1]
	eq(e["tex_rotation"], 45.0, "texture rotation")
	eq(str(e["tint"]), "#ffcc99", "tint")
	eq(e["outline_width"], 0.1, "outline")
	eq(str(e["builtin"]), "wood_planks", "pattern texture")
	eq(str(t.template["builtin"]), "wood_planks", "template follows")
	# shift disables snapping
	ed.clear_selection()
	t.shape = "rect"
	drag(Vector2(2413, 317), Vector2(2687, 533), SHIFT)
	eq(MapItems.box(ed.arr("shape")[n + 2]).position, Vector2(2413, 317), "⇧ disables snapping")
	ed.set_tool("select")

# ================================================================ building

func test_building_tool() -> void:
	ed.set_tool("building")
	var t: EdShapeTool = ed.tool
	ed.clear_selection()
	var before := snap_doc()
	var counts := [ed.arr("shape").size(), ed.arr("path").size(), ed.arr("wall").size()]
	drag(Vector2(200, 1300), Vector2(700, 1700))
	eq(ed.arr("shape").size(), counts[0] + 1, "building floor")
	eq(ed.arr("path").size(), counts[1] + 1, "building wall art")
	eq(ed.arr("wall").size(), counts[2] + 1, "building vision wall")
	var fl: Dictionary = ed.arr("shape")[counts[0]]
	var wa: Dictionary = ed.arr("path")[counts[1]]
	var vw: Dictionary = ed.arr("wall")[counts[2]]
	ok(not str(fl["group"]).is_empty(), "parts are grouped")
	eq(str(wa["group"]), str(fl["group"]), "wall art shares the group")
	eq(str(vw["group"]), str(fl["group"]), "vision wall shares the group")
	ok(bool(wa["closed"]) and bool(vw["closed"]), "walls are closed")
	eq(ed.sel.size(), 3, "the whole building is selected")
	undo_redo(before, "building")
	# one undo step removes all three
	ed.undo()
	eq(ed.arr("shape").size(), counts[0], "undo removes the floor")
	eq(ed.arr("wall").size(), counts[2], "undo removes the wall")
	ed.redo()
	# door at a click
	t.set("mode", "door")
	var b2 := snap_doc()
	var did := str(t.call("add_door", Vector2(450, 1300)))
	ok(not did.is_empty(), "door cut into the building wall")
	ok(int(ed.find("wall", did)["door"]) != Model.DOOR_NONE, "it is a door")
	eq(str(ed.find("wall", did).get("group", "")), str(fl["group"]), "the door belongs to the building group")
	ok(ed.arr("wall").size() >= counts[2] + 2, "wall was split")
	undo_redo(b2, "building door")
	eq(str(t.call("add_door", Vector2(2900, 100))), "", "no door away from walls")
	t.set("mode", "draw")
	# polygon building without floor
	t.set("with_floor", false)
	t.shape = "polygon"
	ed.clear_selection()
	var ns := ed.arr("shape").size()
	click(Vector2(1000, 1300))
	click(Vector2(1400, 1300))
	click(Vector2(1400, 1700))
	click(Vector2(1000, 1700))
	key(KEY_ENTER)
	eq(ed.arr("shape").size(), ns, "no floor when switched off (preview removed)")
	eq(ed.arr("path").size(), counts[1] + 2, "polygon building wall art")
	t.set("with_floor", true)
	t.shape = "rect"
	# select tool: a click selects the group, ⌥click one part (interact, wave 10, D10: was ⌘click — ⌘click now selects
	# locked items like a double-click, in the editor and in Play)
	ed.set_tool("select")
	ed.clear_selection()
	ed.tool.on_press(Vector2(640, 1325), M)       # clear of the hedge path of the path test
	ed.tool.on_release(Vector2(640, 1325), M)
	ok(ed.sel.size() >= 3, "click selects the whole building (%d)" % ed.sel.size())
	ed.clear_selection()
	ed.tool.on_press(Vector2(450, 1500), ALT)
	ed.tool.on_release(Vector2(450, 1500), ALT)
	eq(ed.sel.size(), 1, "⌥click selects a single part")
	# moving the group moves all parts
	ed.select(ed.group_members("shape", str(fl["id"])))
	var w0 := EdOps.pts(ed.arr("wall")[counts[2]])[0]
	ok(ed.begin_move(Vector2(450, 1500)), "begin move")
	ed.update_move(Vector2(650, 1500), M)
	ed.end_move(true)
	eq(MapItems.box(ed.find("shape", str(fl["id"]))).position, Vector2(400, 1300), "floor moved")
	eq(EdOps.pts(ed.arr("wall")[counts[2]])[0], w0 + Vector2(200, 0), "vision wall moved with it")
	ed.undo()

# ================================================================ roof

func test_roof_tool() -> void:
	ed.set_tool("roof")
	var t: EdShapeTool = ed.tool
	ed.clear_selection()
	var before := snap_doc()
	drag(Vector2(150, 1250), Vector2(750, 1750))
	eq(ed.arr("roof").size(), 1, "roof created")
	var r: Dictionary = ed.arr("roof")[0]
	eq(str(r["style"]), "gable", "rect roof is a gable roof")
	eq(str(r["layer"]), "above", "roofs go to the overhead layer")
	undo_redo(before, "roof")
	t._form.setter.call("style", "hip")
	eq(str(ed.arr("roof")[0]["style"]), "hip", "style edit")
	t.shape = "polygon"
	ed.clear_selection()
	click(Vector2(1000, 1250))
	click(Vector2(1450, 1250))
	click(Vector2(1450, 1750))
	key(KEY_ENTER)
	eq(str(ed.arr("roof")[1]["style"]), "flat", "polygon roofs are flat")
	t.shape = "rect"
	ed.select([{"kind": "shape", "id": str(ed.arr("shape")[0]["id"])}])
	var rid := str(t.call("roof_selection", 0.5))
	ok(not rid.is_empty(), "roof over the selection")
	var fb := ed.view.item_bounds("shape", str(ed.arr("shape")[0]["id"]))
	ok(MapItems.box(ed.find("roof", rid)).encloses(fb), "roof covers the floor with an overhang")
	ed.view.gm_roof_alpha = 1.0
	ed.set_tool("select")

# ================================================================ water

func test_water_tool() -> void:
	ed.set_tool("water")
	var t: EdShapeTool = ed.tool
	ed.clear_selection()
	t.shape = "stroke"
	t.call("set_preset", "lava")
	var before := snap_doc()
	ed.tool.on_move(Vector2(2000, 1200), M)
	ed.tool.on_press(Vector2(2000, 1200), M)
	for i in 40:
		ed.tool.on_move(Vector2(2000 + i * 15, 1200 + sin(i * 0.3) * 80.0), M)
	ed.tool.on_release(Vector2(2600, 1200), M)
	eq(ed.arr("water").size(), 1, "water stroke created")
	var w: Dictionary = ed.arr("water")[0]
	eq(str(w["kind"]), "stroke", "kind stroke")
	eq(str(w["preset"]), "lava", "preset lava")
	eq(str(w["deep"]), str(Model.WATER_PRESETS["lava"]["deep"]), "lava colours")
	ok(MapItems.points(w).size() >= 3 and MapItems.points(w).size() < 40, "stroke simplified (%d)" % MapItems.points(w).size())
	undo_redo(before, "water stroke")
	var b2 := snap_doc()
	t.call("set_preset", "water")
	eq(str(ed.arr("water")[0]["preset"]), "water", "preset applies to the selection")
	undo_redo(b2, "water preset")
	ed.clear_selection()
	ok(key(KEY_BRACKETRIGHT), "] widens the brush")
	ok(float(t.template["width"]) > 2.0, "brush width changed")
	t.shape = "ellipse"
	drag(Vector2(2200, 1500), Vector2(2700, 1800))
	eq(str(ed.arr("water")[1]["kind"]), "ellipse", "lake ellipse")
	t.shape = "polygon"
	ed.clear_selection()
	click(Vector2(1700, 1500))
	click(Vector2(2000, 1500))
	click(Vector2(1900, 1800))
	key(KEY_ENTER)
	eq(str(ed.arr("water")[2]["kind"]), "polygon", "water polygon")
	t.shape = "stroke"
	ed.set_tool("select")

# ================================================================ text

func test_text_tool() -> void:
	ed.set_tool("text")
	ed.clear_selection()
	var before := snap_doc()
	click(Vector2(1500, 200))
	eq(ed.arr("label").size(), 1, "label placed")
	var l: Dictionary = ed.arr("label")[0]
	eq(Store.v2(l["pos"]), Vector2(1500, 200), "label position")
	ok(ed.is_selected("label", str(l["id"])), "label selected")
	undo_redo(before, "text label")
	var b2 := snap_doc()
	ed.tool._text.text = "Old Mill"
	ed.tool._text.text_changed.emit()
	eq(str(ed.arr("label")[0]["text"]), "Old Mill", "typing edits the label")
	undo_redo(b2, "edit text")
	ed.tool._form.setter.call("font_size", 1.2)
	eq(ed.arr("label")[0]["font_size"], 1.2, "font size")
	# click on the label selects and drags it
	ed.clear_selection()
	drag(Vector2(1500, 200), Vector2(1700, 300))
	eq(ed.arr("label").size(), 1, "clicking a label does not create another")
	eq(Store.v2(ed.arr("label")[0]["pos"]), Vector2(1700, 300), "label dragged")
	var id2 := str(ed.tool.call("add_label", Vector2(2500, 150), "Crypt"))
	eq(str(ed.find("label", id2)["text"]), "Crypt", "add_label")
	ed.set_tool("select")

# ================================================================ selection operations on the new kinds

func test_selection_ops() -> void:
	ed.set_tool("select")
	var sel: EdTool = ed.tool
	ed.clear_selection()
	var path_id := str(ed.arr("path")[0]["id"])
	var water_id := str(ed.arr("water")[1]["id"])
	var roof_id := str(ed.arr("roof")[1]["id"])
	var label_id := str(ed.arr("label")[0]["id"])
	# click picks a label
	var lp := Store.v2(ed.find("label", label_id)["pos"])
	sel.on_press(lp, M)
	sel.on_release(lp, M)
	ok(ed.is_selected("label", label_id), "select tool picks a text label")
	# marquee picks water
	ed.clear_selection()
	sel.on_press(Vector2(2150, 1450), M)
	sel.on_move(Vector2(2750, 1850), M)
	sel.on_release(Vector2(2750, 1850), M)
	ok(ed.is_selected("water", water_id), "marquee selects a water area")
	# move
	var entries := [{"kind": "path", "id": path_id}, {"kind": "water", "id": water_id}, {"kind": "roof", "id": roof_id}, {"kind": "label", "id": label_id}]
	ed.select(entries)
	eq(ed.sel.size(), 4, "mixed selection of new kinds")
	var before := snap_doc()
	var p0 := MapItems.points(ed.find("path", path_id))[0]
	ok(ed.begin_move(Vector2(500, 500)), "begin move")
	ed.update_move(Vector2(600, 650), M)
	ok(ed.end_move(true), "move committed")
	eq(MapItems.points(ed.find("path", path_id))[0], p0 + Vector2(100, 150), "path moved")
	eq(Store.v2(ed.find("label", label_id)["pos"]), lp + Vector2(100, 150), "label moved")
	undo_redo(before, "move new kinds")
	ed.undo()
	# nudge
	before = snap_doc()
	ed.nudge_selection(Vector2.RIGHT, false)
	eq(MapItems.points(ed.find("path", path_id))[0], p0 + Vector2(50, 0), "arrow nudge")
	undo_redo(before, "nudge")
	ed.undo()
	# rotate / scale through the select tool's transform
	before = snap_doc()
	ok(sel.call("begin_transform", "rotate", Vector2(0, 0)), "rotate gesture")
	sel.call("apply_transform", 90.0)
	sel.call("end_transform")
	ok(MapItems.points(ed.find("path", path_id))[0] != p0, "path rotated")
	eq(ed.find("label", label_id)["rotation"], 90.0, "label rotation follows")
	undo_redo(before, "rotate new kinds")
	ed.undo()
	before = snap_doc()
	var wbox := MapItems.box(ed.find("water", water_id)).size
	ok(sel.call("begin_transform", "scale", Vector2(0, 0)), "scale gesture")
	sel.call("apply_transform", 2.0)
	sel.call("end_transform")
	ok(MapItems.box(ed.find("water", water_id)).size.is_equal_approx(wbox * 2.0), "water scaled")
	undo_redo(before, "scale new kinds")
	ed.undo()
	# duplicate
	before = snap_doc()
	var np := ed.arr("path").size()
	ed.duplicate_selection()
	eq(ed.arr("path").size(), np + 1, "path duplicated")
	eq(ed.sel.size(), 4, "copies are selected")
	ok(str(ed.sel[0]["id"]) != path_id, "copies have new ids")
	undo_redo(before, "duplicate new kinds")
	ed.undo()
	# copy / paste
	ed.select(entries)
	ed.copy_selection()
	before = snap_doc()
	ed.paste(Vector2(1500, 1000))
	eq(ed.arr("label").size(), 3, "label pasted")
	eq(ed.arr("roof").size(), 4, "roof pasted")
	undo_redo(before, "paste new kinds")
	ed.undo()
	# z order
	ed.select([{"kind": "path", "id": path_id}])
	before = snap_doc()
	ed.reorder_selection(true, true)
	ok(int(ed.find("path", path_id)["z"]) > 0, "bring to front raises z")
	undo_redo(before, "z order")
	ed.undo()
	# lock: locked items are neither picked nor moved
	ed.select([{"kind": "label", "id": label_id}])
	ed.set_locked_selection(true)
	ok(bool(ed.find("label", label_id)["locked"]), "label locked")
	ed.clear_selection()
	sel.on_press(lp, M)
	sel.on_release(lp, M)
	ok(not ed.is_selected("label", label_id), "locked label is not picked")
	ed.select([{"kind": "label", "id": label_id}])
	ed.set_locked_selection(false)
	# layer: move to another layer, hide / lock the layer
	ed.select([{"kind": "path", "id": path_id}, {"kind": "label", "id": label_id}])
	before = snap_doc()
	ed.move_selection_to_layer("gm")
	eq(str(ed.find("path", path_id)["layer"]), "gm", "path moved to the GM layer")
	# layersedit (wave 9): labels live on the fixed layer "Text" — a Props sub-layer does not take them
	eq(str(ed.find("label", label_id)["layer"]), "text", "label stays on its text sub-layer")
	undo_redo(before, "layer of new kinds")
	ed._layers.toggle("gm", "locked")
	ok(ed.is_locked("path", ed.find("path", path_id)), "layer lock applies to paths")
	ed.clear_selection()
	ed.select_all()
	ok(not ed.is_selected("path", path_id), "select all skips locked layers")
	ok(ed.is_selected("water", water_id), "select all includes water")
	ed._layers.toggle("gm", "locked")
	ed.undo()
	ed.undo()
	ed.undo()
	# group / ungroup
	ed.select([{"kind": "label", "id": label_id}, {"kind": "water", "id": water_id}])
	ed.group_selection(true)
	eq(ed.group_members("label", label_id).size(), 2, "grouped")
	ed.clear_selection()
	sel.on_press(Store.v2(ed.find("label", label_id)["pos"]), M)
	sel.on_release(Store.v2(ed.find("label", label_id)["pos"]), M)
	eq(ed.sel.size(), 2, "click selects the group")
	ed.group_selection(false)
	eq(ed.group_members("label", label_id).size(), 0, "ungrouped")
	# delete
	ed.select(entries)
	before = snap_doc()
	ed.delete_selection()
	ok(ed.find("path", path_id).is_empty() and ed.find("water", water_id).is_empty() and ed.find("roof", roof_id).is_empty() and ed.find("label", label_id).is_empty(), "deleted")
	ok(ed.view.get_item_node("path", path_id) == null, "path node removed from the view")
	undo_redo(before, "delete new kinds")
	ed.undo()
	ok(ed.view.get_item_node("path", path_id) != null, "undo brings the node back")
	ed.clear_selection()

# ================================================================ prefabs

func test_prefab_tool() -> void:
	ed.set_tool("prefab")
	var t: EdTool = ed.tool
	ed.clear_selection()
	eq(str(t.call("save_selection", "Nothing")), "", "no prefab without a selection")
	var fl: Dictionary = ed.arr("shape")[0]
	var grouped := ""
	for sh: Dictionary in ed.arr("shape"):
		if not str(sh.get("group", "")).is_empty():
			grouped = str(sh["id"])
			break
	var members := ed.group_members("shape", grouped)
	ok(members.size() >= 3, "building group found (%d)" % members.size())
	ed.select(members)
	var pid := str(t.call("save_selection", "Guard room"))
	ok(not pid.is_empty(), "prefab saved")
	var found := false
	for e in MapPrefab.list():
		if str(e["id"]) == pid:
			found = true
			eq(str(e["name"]), "Guard room", "prefab name")
			eq(int(e["count"]), members.size(), "prefab item count")
	ok(found, "prefab is listed")
	eq(str(t.get("current")), pid, "saved prefab becomes the stamp")
	var before := snap_doc()
	var counts := [ed.arr("shape").size(), ed.arr("path").size(), ed.arr("wall").size()]
	click(Vector2(2300, 500))
	eq(ed.arr("shape").size(), counts[0] + 1, "stamp adds the floor")
	eq(ed.arr("path").size(), counts[1] + 1, "stamp adds the wall art")
	ok(ed.arr("wall").size() > counts[2], "stamp adds the walls")
	var st: Dictionary = ed.arr("shape")[counts[0]]
	ok(MapItems.bounds("shape", st).get_center().distance_to(Vector2(2300, 500)) < 120.0, "stamp lands at the click")
	ok(str(st["group"]) != str(ed.find("shape", str(members[0]["id"])).get("group", "x")), "stamp gets its own group")
	undo_redo(before, "prefab stamp")
	ed.undo()
	ok(key(KEY_R), "R rotates the stamp")
	eq(float(t.get("rotation")), 90.0, "stamp rotation")
	var made: Array = t.call("stamp", pid, Vector2(2300, 500), 90.0)
	eq(made.size(), members.size(), "stamp() returns the new entries")
	ed.undo()
	t.call("rename", pid, "Barracks")
	eq(str(MapPrefab.load_prefab(pid)["name"]), "Barracks", "prefab renamed")
	ok(key(KEY_ESCAPE), "ESC puts the stamp away")
	eq(str(t.get("current")), "", "no stamp")
	t.call("delete", pid)
	ok(MapPrefab.load_prefab(pid).is_empty(), "prefab deleted")
	ok(not fl.is_empty(), "document untouched by prefab storage")
	ed.set_tool("select")

# ================================================================ trace image

func _image_item() -> String:
	var ids := Library.query_ids({"kind": "image"})
	if not ids.is_empty():
		return ids[0]
	var img := Image.create(64, 48, false, Image.FORMAT_RGBA8)
	img.fill(Color.CORAL)
	var path := App.cache_dir().path_join("trace_test.png")
	img.save_png(path)
	return str(Library.import_file(path).get("id", ""))


func test_trace_tool() -> void:
	ed.set_tool("trace")
	var t: EdTool = ed.tool
	var asset := _image_item()
	ok(not asset.is_empty(), "an image item exists for the trace test")
	var before := snap_doc()
	var tid := str(t.call("add_trace", asset))
	ok(not tid.is_empty(), "trace image added")
	eq(ed.arr("trace").size(), 1, "one trace image")
	var tr_item: Dictionary = ed.arr("trace")[0]
	ok(ed.is_selected("trace", tid), "trace selected")
	ok(float(tr_item["opacity"]) < 1.0, "trace is semi-transparent")
	undo_redo(before, "trace image")
	var poly := MapItems.polygon("trace", ed.arr("trace")[0], 100.0)
	ok(MapGeo.polygon_bounds(poly).size.x <= 3001.0 and MapGeo.polygon_bounds(poly).size.y <= 2001.0, "trace is fitted into the map")
	var b2 := snap_doc()
	t._form.setter.call("opacity", 0.3)
	eq(ed.arr("trace")[0]["opacity"], 0.3, "opacity edit")
	undo_redo(b2, "trace opacity")
	# select tool does not pick trace images by default
	ed.set_tool("select")
	ed.clear_selection()
	var c := MapGeo.polygon_bounds(poly).get_center()
	ed.tool.on_press(Vector2(2950, 1950), M)
	ed.tool.on_release(Vector2(2950, 1950), M)
	ok(not ed.is_selected("trace", tid), "select tool ignores trace images")
	ed.set_tool("trace")
	ed.clear_selection()
	b2 = snap_doc()
	var pos0 := Store.v2(ed.arr("trace")[0]["pos"])
	drag(c, c + Vector2(100, 50), SHIFT)
	if ed.is_selected("trace", tid):
		eq(Store.v2(ed.arr("trace")[0]["pos"]), pos0 + Vector2(100, 50), "trace dragged")
		undo_redo(b2, "trace move")
	else:
		ok(App.is_headless(), "trace picking needs the loaded texture (skipped headless)")
	ed.select([{"kind": "trace", "id": tid}])
	ed.delete_selection()
	eq(ed.arr("trace").size(), 0, "trace deleted")
	ed.undo()
	eq(ed.arr("trace").size(), 1, "trace restored")
	ed.set_tool("select")

# ================================================================ scatter

func test_scatter_tool() -> void:
	ed.set_tool("scatter")
	var t: EdTool = ed.tool
	(t.get("assets") as Array).clear()
	var ids := Library.query_ids({"kind": "image", "category": "object"})
	var a := ids[0] if not ids.is_empty() else _image_item()
	t.call("add_asset", a)
	eq((t.get("assets") as Array).size(), 1, "asset set has one entry")
	t.set("size", 2.0)
	t.set("density", 1.0)
	var before := snap_doc()
	var n0 := ed.arr("object").size()
	var hc := ed.hist.ur.get_version()
	var made := int(t.call("stroke", pv([[400, 400], [900, 400], [900, 800]]), false, 42))
	ok(made > 8, "scatter stroke creates objects (%d)" % made)
	eq(ed.arr("object").size(), n0 + made, "objects are in the document")
	eq(ed.hist.ur.get_version(), hc + 1, "a stroke is one undo step")
	var o: Dictionary = ed.arr("object")[n0]
	eq(str(o["asset_id"]), a, "object uses the set asset")
	var min_d := INF
	for i in range(n0, ed.arr("object").size()):
		for j in range(i + 1, ed.arr("object").size()):
			min_d = minf(min_d, Store.v2(ed.arr("object")[i]["pos"]).distance_to(Store.v2(ed.arr("object")[j]["pos"])))
	ok(min_d >= float(t.get("spacing")) * 100.0 - 1.0, "spacing is kept across dabs (%s)" % str(min_d))
	undo_redo(before, "scatter stroke")
	# interactive stroke + erase with alt
	drag(Vector2(1500, 400), Vector2(1900, 400), M, 8)
	ok(ed.arr("object").size() > n0 + made, "dragging scatters")
	var b2 := snap_doc()
	var removed := int(t.call("stroke", pv([[400, 400], [900, 400], [900, 800]]), true))
	ok(removed >= made - 2, "erase stroke removes the scattered objects (%d of %d)" % [removed, made])
	undo_redo(b2, "scatter erase")
	ok(key(KEY_BRACKETRIGHT), "] grows the brush")
	ok(float(t.get("size")) > 2.0, "brush size changed")
	ed.set_tool("select")

# ================================================================ terrain

func _img(layer: MapMaskLayer) -> PackedByteArray:
	return layer.get_image().get_data()


func test_terrain_tool() -> void:
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	ok(not bool(ed.doc["terrain"]["enabled"]), "terrain starts disabled")
	t.set("slot", 1)
	t.set("size", 1.5)
	var hc := ed.hist.ur.get_version()
	ok(bool(t.call("paint_stroke", pv([[500, 500], [900, 500], [900, 900]]))), "stroke painted")
	ok(bool(ed.doc["terrain"]["enabled"]), "first stroke enables the terrain")
	ok(ed.view.terrain.is_configured(), "terrain layer configured")
	eq(ed.view.terrain.dominant_at(Vector2(700, 500)), 1, "slot 1 painted along the stroke")
	eq(ed.view.terrain.dominant_at(Vector2(2500, 1500)), 0, "elsewhere still the base")
	eq(ed.hist.ur.get_version(), hc + 2, "enable + stroke = two undo steps")
	ok(bool(ed.paint_dirty["terrain"]), "painted layer is marked for saving")
	var after := _img(ed.view.terrain)
	ed.undo()
	eq(ed.view.terrain.dominant_at(Vector2(700, 500)), 0, "undo removes the stroke")
	var blank := _img(ed.view.terrain)
	ed.redo()
	ok(_img(ed.view.terrain) == after, "redo restores the stroke exactly")
	# interactive stroke with another slot = ONE undo step, exact undo
	ok(key(KEY_2), "2 selects slot 2")
	eq(int(t.get("slot")), 2, "slot 2")
	hc = ed.hist.ur.get_version()
	var b2 := _img(ed.view.terrain)
	t.call("set_intensity", 1.0)        # airbrush: a frameless scripted drag is a 0 s swipe; 100 % paints at once
	drag(Vector2(600, 1200), Vector2(1400, 1300), M, 12)
	eq(ed.hist.ur.get_version(), hc + 1, "a dragged stroke is one undo step")
	eq(ed.view.terrain.dominant_at(Vector2(1000, 1250)), 2, "slot 2 painted")
	var a2 := _img(ed.view.terrain)
	ed.undo()
	ok(_img(ed.view.terrain) == b2, "undo restores the splat exactly")
	ed.redo()
	ok(_img(ed.view.terrain) == a2, "redo restores the splat exactly")
	# ESC during a stroke discards it
	ed.tool.on_press(Vector2(2000, 300), M)
	ed.tool.on_move(Vector2(2300, 300), M)
	ok(key(KEY_ESCAPE), "ESC during the stroke")
	ed.tool.on_release(Vector2(2300, 300), M)
	ok(_img(ed.view.terrain) == a2, "cancelled stroke leaves no paint")
	eq(ed.hist.ur.get_version(), hc + 1, "cancelled stroke leaves no undo step")
	# erase = base
	t.set("mode", "erase")
	drag(Vector2(600, 500), Vector2(800, 500), M, 6)
	eq(ed.view.terrain.dominant_at(Vector2(700, 500)), 0, "eraser paints the base texture")
	ed.undo()
	eq(ed.view.terrain.dominant_at(Vector2(700, 500)), 1, "undo of the eraser")
	t.set("mode", "paint")
	t.call("set_intensity", 0.3)
	# alt-click = pick slot
	ed.tool.on_press(Vector2(700, 500), {"alt": true})
	eq(int(t.get("slot")), 1, "⌥click picks the slot under the cursor")
	# flood fill inside a closed wall
	var w := Model.wall("solid")
	EdOps.set_pts(w, pv([[2000, 200], [2600, 200], [2600, 800], [2000, 800]]))
	w["closed"] = true
	ed.add_items("wall", [{"kind": "wall", "item": w}], false)
	ed.view.flush_updates()
	var b3 := _img(ed.view.terrain)
	t.set("mode", "fill")
	t.set("slot", 3)
	hc = ed.hist.ur.get_version()
	click(Vector2(2300, 500))
	eq(ed.view.terrain.dominant_at(Vector2(2300, 500)), 3, "flood fill inside the room")
	eq(ed.view.terrain.dominant_at(Vector2(2500, 700)), 3, "the room is filled")
	eq(ed.view.terrain.dominant_at(Vector2(1500, 1700)), 0, "fill stops at the walls")
	eq(ed.hist.ur.get_version(), hc + 1, "fill is one undo step")
	ed.undo()
	ok(_img(ed.view.terrain) == b3, "undo of the fill is exact")
	t.set("mode", "paint")
	# slot textures: change, add, limits
	var d0 := snap_doc()
	t.call("set_slot_texture", 1, {"asset_id": "", "builtin": "snow"})
	eq(str(ed.doc["terrain"]["slots"][0]["builtin"]), "snow", "slot texture changed")
	undo_redo(d0, "terrain slot texture")
	var ns := (ed.doc["terrain"]["slots"] as Array).size()
	var added := int(t.call("add_slot"))
	eq(added, ns + 1, "slot added")
	while (ed.doc["terrain"]["slots"] as Array).size() < Model.TERRAIN_SLOTS:
		t.call("add_slot")
	eq(int(t.call("add_slot")), 0, "no more than %d slots" % Model.TERRAIN_SLOTS)
	# whole map + polygon fill
	t.call("fill_polygon", pv([[100, 1500], [500, 1500], [500, 1900], [100, 1900]]), 2)
	eq(ed.view.terrain.dominant_at(Vector2(300, 1700)), 2, "polygon fill")
	ed.undo()
	eq(ed.view.terrain.dominant_at(Vector2(300, 1700)), 0, "undo polygon fill")
	t.call("fill_all", 1)
	eq(ed.view.terrain.dominant_at(Vector2(2800, 1800)), 1, "fill whole map")
	ed.undo()
	eq(ed.view.terrain.dominant_at(Vector2(2800, 1800)), 0, "undo fill whole map")
	ok(blank.size() > 0, "blank snapshot taken")
	ed.set_tool("select")

# ================================================================ cave

func test_cave_tool() -> void:
	ed.set_tool("cave")
	var t: EdTool = ed.tool
	t.set("size", 1.5)
	var hc := ed.hist.ur.get_version()
	ok(bool(t.call("stroke", pv([[400, 1000], [900, 1000], [900, 1300]]), true)), "cave carved")
	ok(bool(ed.doc["cave"]["enabled"]), "cave enabled by the first stroke")
	ok(ed.view.cave.is_open(Vector2(650, 1000)), "carved area is open")
	ok(not ed.view.cave.is_open(Vector2(2500, 300)), "rock elsewhere")
	eq(ed.hist.ur.get_version(), hc + 2, "enable + stroke")
	var walls := ed.view.derived_walls().filter(func(w: Dictionary) -> bool: return str(w.get("id", "")).begins_with("cave"))
	ok(walls.size() >= 1, "vision walls regenerated from the contour (%d)" % walls.size())
	var after := _img(ed.view.cave)
	ed.undo()
	ok(not ed.view.cave.is_open(Vector2(650, 1000)), "undo fills the cave again")
	ed.redo()
	ok(_img(ed.view.cave) == after, "redo restores the mask exactly")
	# interactive: fill (subtract) with the brush, alt inverts
	t.set("mode", "fill")
	drag(Vector2(600, 1000), Vector2(700, 1000), M, 4)
	ok(not ed.view.cave.is_open(Vector2(650, 1000)), "fill mode closes the cave")
	ed.undo()
	ok(ed.view.cave.is_open(Vector2(650, 1000)), "undo of the fill")
	drag(Vector2(1500, 1000), Vector2(1700, 1000), {"alt": true}, 4)
	ok(ed.view.cave.is_open(Vector2(1600, 1000)), "⌥ inverts the brush (carves in fill mode)")
	t.set("mode", "dig")
	ok(bool(t.call("dig_polygon", pv([[2000, 1000], [2400, 1000], [2400, 1300], [2000, 1300]]), true)), "polygon carved")
	ok(ed.view.cave.is_open(Vector2(2200, 1150)), "polygon is open")
	# bake to walls
	var before := snap_doc()
	var nw := ed.arr("wall").size()
	var baked := int(t.call("bake_walls"))
	ok(baked >= 1, "walls baked (%d)" % baked)
	eq(ed.arr("wall").size(), nw + baked, "baked walls are in doc.walls")
	ok(not bool(ed.doc["cave"]["walls"]), "automatic walls switched off after baking")
	undo_redo(before, "bake cave walls")
	ed.undo()
	ok(bool(ed.doc["cave"]["walls"]), "undo re-enables the automatic walls")
	# settings as undoable section edits
	var d0 := snap_doc()
	ed.edit_section("cave", "cave", func() -> void: ed.doc["cave"]["solid"] = true)
	undo_redo(d0, "cave settings")
	ed.undo()
	t.call("reset")
	ok(not ed.view.cave.is_open(Vector2(2200, 1150)), "reset closes everything")
	ed.undo()
	ok(ed.view.cave.is_open(Vector2(2200, 1150)), "undo of the reset")
	ed.set_tool("select")

# ================================================================ panels / export

func test_outline_inspector_export() -> void:
	ed.show_dock_tab("layers")
	var o: MapOutliner = ed._layers.outline   # layersedit (wave 9): the outliner replaced EdOutline
	o.rebuild()
	var n := 0
	for kind: String in ["path", "shape", "water", "roof", "label", "trace"]:
		for it: Variant in ed.arr(kind):
			ok(o._rows.has(kind + ":" + str(it["id"])), "outliner lists %s %s" % [kind, str(it["id"])])
			n += 1
	ok(n > 8, "outliner has rows for the new kinds (%d)" % n)
	var counts: Dictionary = ed._layers._counts()
	ok(int(counts.get("ground", 0)) >= ed.arr("shape").size(), "layer counts include floor shapes")
	ok(not EdOutlinerSource.item_title("path", ed.arr("path")[0]).is_empty(), "outliner title")
	# inspector builds a form for every new kind
	ed.show_dock_tab("inspector")
	for kind: String in ["path", "shape", "water", "roof", "label", "trace"]:
		if ed.arr(kind).is_empty():
			continue
		ed.select([{"kind": kind, "id": str(ed.arr(kind)[0]["id"])}])
		ed._inspector.rebuild()
		ok(ed._inspector._form != null and ed._inspector._form.get_child_count() > 1, "inspector form for " + kind)
	var wid := str(ed.arr("water")[0]["id"])
	ed.select([{"kind": "water", "id": wid}])
	ed._inspector.rebuild()
	var before := snap_doc()
	ed._inspector._form.setter.call("shore", 1.25)
	eq(ed.find("water", wid)["shore"], 1.25, "inspector edits water")
	undo_redo(before, "inspector edit")
	ed.select([{"kind": "path", "id": str(ed.arr("path")[0]["id"])}, {"kind": "path", "id": str(ed.arr("path")[1]["id"])}])
	ed._inspector.rebuild()
	ed._inspector._form.setter.call("opacity", 0.5)
	eq(ed.arr("path")[1]["opacity"], 0.5, "multi edit of paths")
	ed.undo()
	ed.clear_selection()
	# exports contain cave + blocking path walls
	var uv := EdExport.build_uvtt(EdExport.doc_with_derived(ed))
	var base := EdExport.build_uvtt(ed.doc)
	ok((uv["line_of_sight"] as Array).size() > (base["line_of_sight"] as Array).size(), "UVTT export contains the derived walls")
	ok(EdExport.build_foundry_walls(EdExport.doc_with_derived(ed)).size() > EdExport.build_foundry_walls(ed.doc).size(), "Foundry export contains the derived walls")
	ed.show_dock_tab("tool")

# ================================================================ persistence of the painted layers

func test_save_reload() -> void:
	var id := ed.create_map("Painted", 20, 15, 100.0)
	ok(not id.is_empty(), "library map created")
	await get_tree().process_frame
	ed.set_tool("terrain")
	ed.tool.set("slot", 1)
	ed.tool.call("paint_stroke", pv([[500, 500], [900, 500]]))
	ed.set_tool("cave")
	ed.tool.call("stroke", pv([[1200, 900], [1500, 900]]), true)
	ed.set_tool("path")
	ed.tool.call("add_shape", "path", pv([[100, 100], [600, 300], [900, 100]]))
	ed.save_now(true)
	var tp := ed.painted_path("terrain")
	var cp := ed.painted_path("cave")
	ok(FileAccess.file_exists(tp), "terrain PNG written next to the map document")
	ok(FileAccess.file_exists(cp), "cave PNG written next to the map document")
	ok(not str(ed.doc["terrain"]["file"]).is_empty(), "doc.terrain.file set")
	ok(not bool(ed.paint_dirty["terrain"]), "painted layers are clean after saving")
	ed.close_map()
	ok(ed.open_map(id), "map reopened")
	await get_tree().process_frame
	ed.view.flush_updates()
	ok(ed.view.terrain.is_configured(), "terrain restored")
	eq(ed.view.terrain.dominant_at(Vector2(700, 500)), 1, "painted terrain survives save + reload")
	ok(ed.view.cave.is_open(Vector2(1350, 900)), "carved cave survives save + reload")
	eq(ed.arr("path").size(), 1, "path survives save + reload")
	ed.close_map()
	_load(Model.map("After", 3000, 2000))

# ================================================================ performance on a big map

func test_perf_big_map() -> void:
	_load(Model.map("Big", 20000, 20000))        # 200 × 200 cells
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	t.set("slot", 1)
	t.set("size", 3.0)
	t.call("set_intensity", 1.0)        # 100 %: one frameless drag paints at once (airbrush)
	t.call("ensure_enabled")
	var pts := PackedVector2Array()
	for i in 200:
		pts.append(Vector2(3000 + i * 60, 9000 + sin(i * 0.2) * 1500.0))
	var t0 := Time.get_ticks_usec()
	ed.tool.on_press(pts[0], M)
	for i in range(1, pts.size()):
		ed.tool.on_move(pts[i], M)
	var move_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	ed.tool.on_release(pts[pts.size() - 1], M)
	var commit_ms := (Time.get_ticks_usec() - t1) / 1000.0
	var t2 := Time.get_ticks_usec()
	ed.undo()
	var undo_ms := (Time.get_ticks_usec() - t2) / 1000.0
	print("PERF terrain 200x200 cells: 200 brush moves (r = 3 cells) %.1f ms (%.2f ms / move) · commit %.1f ms · undo %.1f ms" % [move_ms, move_ms / 200.0, commit_ms, undo_ms])
	ok(move_ms / 200.0 < 4.0, "a brush move stays far below a frame (%.2f ms)" % (move_ms / 200.0))
	ok(commit_ms < 400.0, "stroke commit is fast (%.1f ms)" % commit_ms)
	eq(ed.view.terrain.dominant_at(pts[100]), 0, "undo on the big map")
	ed.redo()
	eq(ed.view.terrain.dominant_at(pts[100]), 1, "redo on the big map")
	# many paths + shapes: selection stays fast
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in 300:
		var p := Model.path()
		var a := Vector2(rng.randf_range(0, 19000), rng.randf_range(0, 19000))
		p["points"] = [[a.x, a.y], [a.x + 300, a.y + 100], [a.x + 500, a.y + 400]]
		ed.doc["paths"].append(p)
		var s := Model.pattern_shape()
		s["points"] = [[a.x, a.y], [a.x + 400, a.y + 300]]
		ed.doc["shapes"].append(s)
	var t3 := Time.get_ticks_usec()
	ed.view.rebuild()
	ed.view.flush_updates()
	var build_ms := (Time.get_ticks_usec() - t3) / 1000.0
	var t4 := Time.get_ticks_usec()
	ed.select_all(["path", "shape"])
	var sel_ms := (Time.get_ticks_usec() - t4) / 1000.0
	eq(ed.sel.size(), 600, "600 items selected")
	var t5 := Time.get_ticks_usec()
	ed.nudge_selection(Vector2.RIGHT, false)
	ed.view.flush_updates()
	var nudge_ms := (Time.get_ticks_usec() - t5) / 1000.0
	print("PERF 300 paths + 300 floors: build %.1f ms · select all %.1f ms · nudge %.1f ms" % [build_ms, sel_ms, nudge_ms])
	ok(nudge_ms < 1500.0, "nudging 600 drawn items is acceptable (%.1f ms)" % nudge_ms)
	ed.clear_selection()
	ed.set_tool("select")
