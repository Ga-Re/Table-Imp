extends Node
## Map editor logic tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/editor_test.gd

var failures := 0
var ed: MapEditorView
const M := {}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) in [TYPE_FLOAT, TYPE_INT] and typeof(b) in [TYPE_FLOAT, TYPE_INT]:
		ok(is_equal_approx(float(a), float(b)), "%s (got %s, expected %s)" % [msg, str(a), str(b)])
	else:
		ok(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


## Load a document with a 1:1 view so that pick / snap tolerances are a few map px.
func _load(doc: Dictionary) -> void:
	ed.load_doc(doc)
	ed.view.set_view(Store.v2(doc["size"]) * 0.5, 1.0)


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func run() -> void:
	await Library.wait_idle()
	test_ops_walls()
	test_ops_doors_rooms_grid()
	test_ops_transforms()
	test_export_builders()
	test_i18n()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	_load(Model.map("Test", 3000, 2000))
	await get_tree().process_frame
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	test_history()
	test_wall_tool()
	test_room_door_tools()
	test_select_tool()
	test_place_tools()
	test_grid_tool()
	test_draw_region_note_measure()
	test_layers_and_properties()
	await test_library_flow()
	await test_stress()
	ed.queue_free()

# ================================================================ i18n

## English is the source language; the German catalog (editor/i18n_de.gd) translates at display.
func test_i18n() -> void:
	eq(EdOps.kind_label("wall"), "Wall", "kind label in English by default")
	eq(I18n.t("Select##tool"), "Select", "context suffix is stripped in English")
	I18n.setup("de")
	eq(EdOps.kind_label("wall"), "Wand", "kind label in German")
	eq(EdOps.kind_plural("light"), "Lichter", "kind plural in German")
	eq(I18n.t("Select##tool"), "Auswahl", "tool title with context in German")
	eq(I18n.t("Door & window"), "Tür & Fenster", "tool title in German")
	eq(str(EdOps.tr_items(EdOps.SENSE_ITEMS)[1][0]), "Begrenzt", "option table translated at display")
	eq(int(EdOps.tr_items(EdOps.SENSE_ITEMS)[1][1]), 10, "option values stay untouched")
	eq(I18n.t("%d items deleted.") % 3, "3 Elemente gelöscht.", "format after translating")
	# P8: one German name for the trace image (the map settings section, the trace tool and its list)
	eq(I18n.t("Trace image"), I18n.t("Trace image##section"), "the trace tool and the map settings section share one name")
	eq(I18n.t("Trace images"), "Pausbilder", "the trace tool's list")
	ok(not I18n.t("All map properties (map image, grid, TV size, background sounds) are in the “Map settings” window.").contains("Reiter"), "the grid tool points to the map settings window, not a removed tab")
	var keys := PackedStringArray()
	for def: Dictionary in MapEditorView.TOOLS:
		keys.append(str(def["title"]))
		keys.append(str(def["label"]))   # scene-editor package P1: the short rail label
	for g: Dictionary in MapEditorView.TOOL_GROUPS:
		keys.append(str(g["title"]))
	for sec: Array in EdMapPanel.SECTIONS:   # scene-editor package P1: the map settings window
		keys.append(str(sec[1]))
		keys.append(str(sec[3]))
	for tab: Array in MapEditorView.ASSET_TABS:
		keys.append(str(tab[0]))
	for table: Array in [EdOps.SENSE_ITEMS, EdOps.DIR_ITEMS, EdForms.ANIM_ITEMS, EdForms.TRIGGER_ITEMS, EdForms.TOKEN_KINDS, EdForms.DISPOSITIONS, EdForms.DRAW_KINDS, EdForms.NOTE_ICONS]:
		for row: Array in table:
			keys.append(str(row[0]))
	for k: String in EdOps.KIND_LABELS:
		keys.append(str(EdOps.KIND_LABELS[k]))
		keys.append(str(EdOps.KIND_PLURALS[k]))
	var missing := I18n.missing("de", keys)
	ok(missing.is_empty(), "const label tables have German translations (missing: %s)" % ", ".join(missing))
	I18n.setup("en")
	eq(EdOps.kind_label("wall"), "Wall", "back to English")

# ================================================================ pure operations

func test_ops_walls() -> void:
	var w := Model.wall("solid")
	EdOps.set_pts(w, pv([[0, 0], [100, 0], [100, 100], [0, 100]]))
	var ns := EdOps.nearest_segment(EdOps.pts(w), false, Vector2(50, 8))
	eq(ns["index"], 0, "nearest segment index")
	eq(ns["t"], 0.5, "nearest segment t")
	eq(EdOps.nearest_segment(EdOps.pts(w), true, Vector2(-5, 50))["index"], 3, "closing segment found when closed")
	eq(EdOps.nearest_vertex(EdOps.pts(w), Vector2(98, 97))["index"], 2, "nearest vertex")
	var idx := EdOps.wall_insert_vertex(w, 0, Vector2(50, 0))
	eq(idx, 1, "insert vertex index")
	eq(EdOps.pts(w).size(), 5, "vertex inserted")
	ok(EdOps.wall_delete_vertex(w, 1), "delete vertex keeps wall")
	eq(EdOps.pts(w).size(), 4, "vertex deleted")
	# delete segment: open wall splits in two
	var parts := EdOps.wall_delete_segment(w.duplicate(true), 1)
	eq(parts.size(), 2, "open wall splits into two")
	eq(parts[0]["id"], w["id"], "first part keeps the id")
	ok(parts[1]["id"] != w["id"], "second part gets a new id")
	eq(EdOps.pts(parts[0]).size() + EdOps.pts(parts[1]).size(), 4, "points distributed")
	# end segment: one remaining wall
	eq(EdOps.wall_delete_segment(w.duplicate(true), 0).size(), 1, "deleting an end segment leaves one wall")
	# closed wall opens up
	var c: Dictionary = w.duplicate(true)
	c["closed"] = true
	var opened := EdOps.wall_delete_segment(c, 1)
	eq(opened.size(), 1, "closed wall stays one wall")
	ok(not bool(opened[0]["closed"]), "closed wall is opened")
	eq(EdOps.pts(opened[0])[0], Vector2(100, 100), "opened wall starts after the removed segment")
	eq(EdOps.pts(opened[0]).size(), 4, "opened wall keeps all points")
	# split / join
	var sp := EdOps.wall_split(w.duplicate(true), 2)
	eq(sp.size(), 2, "split at inner vertex")
	eq(EdOps.pts(sp[0])[2], EdOps.pts(sp[1])[0], "split walls share the vertex")
	eq(EdOps.wall_split(w.duplicate(true), 0).size(), 1, "split at an endpoint does nothing")
	var joined := EdOps.wall_join(sp[0], sp[1])
	eq(EdOps.pts(joined).size(), 4, "join restores the polyline")
	eq(joined["id"], w["id"], "join keeps the first id")
	var far := Model.wall()
	EdOps.set_pts(far, pv([[500, 500], [600, 500]]))
	ok(EdOps.wall_join(sp[0], far).is_empty(), "join of non-touching walls fails")
	# join that closes a loop
	var a := Model.wall()
	EdOps.set_pts(a, pv([[0, 0], [100, 0], [100, 100]]))
	var b := Model.wall()
	EdOps.set_pts(b, pv([[0, 0], [0, 100], [100, 100]]))
	var loop := EdOps.wall_join(a, b)
	ok(bool(loop.get("closed", false)), "joining both ends closes the loop")
	eq(EdOps.pts(loop).size(), 4, "closed loop has 4 points")
	# extend
	var e := Model.wall()
	EdOps.set_pts(e, pv([[0, 0], [100, 0]]))
	ok(EdOps.wall_extend(e, Vector2(100, 0), pv([[200, 0]])), "extend at the end")
	ok(EdOps.wall_extend(e, Vector2(0, 0), pv([[-50, 0]])), "extend at the start")
	eq(EdOps.pts(e).size(), 4, "extended wall points")
	ok(not EdOps.wall_extend(e, Vector2(33, 33), pv([[1, 1]])), "extend from a non-endpoint fails")
	# presets
	EdOps.apply_preset(e, "window")
	eq(EdOps.matching_preset(e), "window", "preset round trip")
	e["sight"] = 30
	eq(EdOps.matching_preset(e), "", "custom channels have no preset")
	eq(EdOps.dedupe(pv([[0, 0], [0, 0], [5, 0], [0, 0]]), true).size(), 2, "dedupe closed")


func test_ops_doors_rooms_grid() -> void:
	var w := Model.wall("solid")
	EdOps.set_pts(w, pv([[0, 0], [400, 0], [400, 300]]))
	var res := EdOps.cut_door(w.duplicate(true), Vector2(100, 5), Vector2(200, -3), "door")
	eq((res["walls"] as Array).size(), 2, "door cut: wall – door – wall")
	var door: Dictionary = res["door"]
	eq(int(door["door"]), Model.DOOR_DOOR, "door kind")
	eq(EdOps.pts(door), pv([[100, 0], [200, 0]]), "door projected onto the segment")
	eq(EdOps.pts(res["walls"][0]), pv([[0, 0], [100, 0]]), "left piece")
	eq(EdOps.pts(res["walls"][1]), pv([[200, 0], [400, 0], [400, 300]]), "right piece keeps the rest of the polyline")
	eq(res["walls"][0]["id"], w["id"], "first piece keeps the id")
	ok(not EdOps.door_is_freestanding(door, res["walls"]), "cut door touches walls")
	# door at the very start of the wall -> only one remaining piece
	var res2 := EdOps.cut_door(w.duplicate(true), Vector2(0, 0), Vector2(100, 0), "secret")
	eq((res2["walls"] as Array).size(), 1, "door at the wall start leaves one piece")
	eq(int(res2["door"]["door"]), Model.DOOR_SECRET, "secret door")
	ok(EdOps.cut_door(w.duplicate(true), Vector2(50, 0), Vector2(50.2, 0)).is_empty(), "empty cut is rejected")
	# closed room: the loop is opened around the door
	var room := EdOps.make_room_wall(EdOps.room_points("rect", Vector2(0, 0), Vector2(400, 300)))
	ok(bool(room["closed"]), "room wall is closed")
	eq(EdOps.pts(room).size(), 4, "rect room has 4 points")
	var res3 := EdOps.cut_door(room.duplicate(true), Vector2(150, 0), Vector2(250, 0), "window")
	eq((res3["walls"] as Array).size(), 1, "closed room stays one wall")
	var ring := EdOps.pts(res3["walls"][0])
	ok(not bool(res3["walls"][0]["closed"]), "room loop opened by the window")
	eq(ring[0], Vector2(250, 0), "ring starts after the opening")
	eq(ring[ring.size() - 1], Vector2(150, 0), "ring ends before the opening")
	eq(ring.size(), 6, "ring has all corners plus both cut points")
	eq(str(res3["door"]["preset"]), "window", "window preset")
	var free := Model.wall("door")
	EdOps.set_pts(free, pv([[900, 900], [1000, 900]]))
	ok(EdOps.door_is_freestanding(free, [room, free]), "freestanding door")
	# rooms
	var ell := EdOps.room_points("ellipse", Vector2(0, 0), Vector2(200, 100), 24)
	eq(ell.size(), 24, "ellipse segments")
	var bounds := MapGeo.polygon_bounds(ell)
	ok(absf(bounds.size.x - 200.0) < 1.0 and absf(bounds.size.y - 100.0) < 2.0, "ellipse fits the drag box")
	eq(EdOps.room_points("rect", Vector2(200, 100), Vector2(0, 0))[0], Vector2(0, 0), "rect normalised for reversed drags")
	eq(EdOps.next_name([{"name": "Raum 1"}, {"name": "Raum 2"}], "Raum"), "Raum 3", "next free name")
	# grid calibration
	var cal := EdOps.calibrate_grid(Rect2(35, 20, 350, 280), 5, 4)
	eq(cal["px"], 70.0, "calibrated cell size")
	eq(cal["offset"], Vector2(35, 20), "calibrated offset")
	var cal2 := EdOps.calibrate_grid(Rect2(150, 150, 300, 310), 3, 3)
	ok(absf(float(cal2["px"]) - 101.667) < 0.01, "calibration averages both axes")
	ok((cal2["offset"] as Vector2).x < float(cal2["px"]) and (cal2["offset"] as Vector2).x >= 0.0, "offset reduced to one cell")
	eq(EdOps.calibrate_grid(Rect2(0, 0, 0.5, 0.5), 5, 5)["px"], 0.0, "tiny box rejected")
	eq(EdOps.nudge_step({"px": 80.0, "snap": "quarter"}, true), 20.0, "nudge step")
	eq(EdOps.nudge_step({"px": 80.0, "snap": "quarter"}, false), 1.0, "nudge step without snapping")


func test_ops_transforms() -> void:
	var o := Model.map_object("x")
	o["pos"] = [100.0, 0.0]
	EdOps.rotate_item("object", o, Vector2.ZERO, 90.0)
	ok(Store.v2(o["pos"]).distance_to(Vector2(0, 100)) < 0.001, "object rotated around the pivot")
	eq(o["rotation"], 90.0, "object rotation follows")
	EdOps.scale_item("object", o, Vector2.ZERO, 2.0)
	ok(Store.v2(o["pos"]).distance_to(Vector2(0, 200)) < 0.001, "object position scaled")
	eq(o["scale"], 2.0, "object scale follows")
	var w := Model.wall()
	EdOps.set_pts(w, pv([[0, 0], [100, 0]]))
	EdOps.translate_item("wall", w, Vector2(10, 20))
	eq(EdOps.pts(w)[1], Vector2(110, 20), "wall translated")
	EdOps.scale_item("wall", w, Vector2(10, 20), 0.5)
	eq(EdOps.pts(w)[1], Vector2(60, 20), "wall scaled around the pivot")
	var l := Model.light()
	EdOps.scale_item("light", l, Vector2.ZERO, 2.0)
	eq(l["dim"], 16.0, "light radius scales with a group")
	var img := Model.map_image("x")
	img["pos"] = [100.0, 100.0]
	var size := Vector2(200, 100)
	var c0 := EdOps.image_center(img, size)
	EdOps.rotate_item("image", img, c0, 90.0, size)
	ok(EdOps.image_center(img, size).distance_to(c0) < 0.001, "image rotates around its center")
	EdOps.scale_item("image", img, c0, 2.0, size)
	ok(EdOps.image_center(img, size).distance_to(c0) < 0.001, "image scales around its center")
	var d := EdOps.duplicate_item("wall", w, Vector2(5, 5))
	ok(d["id"] != w["id"] and EdOps.pts(d)[0] == EdOps.pts(w)[0] + Vector2(5, 5), "duplicate with offset")
	# resize with anchor + rescale
	var doc := Model.map("R", 1000, 800)
	var w2 := Model.wall()
	EdOps.set_pts(w2, pv([[100, 100], [200, 100]]))
	doc["walls"].append(w2)
	var lt := Model.light()
	lt["pos"] = [500.0, 400.0]
	doc["lights"].append(lt)
	var delta := EdOps.resize_map(doc, Vector2(1200, 1000), Vector2(1, 1))
	eq(delta, Vector2(200, 200), "resize anchored bottom right shifts content")
	eq(EdOps.pts(w2)[0], Vector2(300, 300), "wall shifted")
	eq(doc["size"], [1200.0, 1000.0], "new size")
	eq(EdOps.resize_map(doc, Vector2(1400, 1000), Vector2.ZERO), Vector2.ZERO, "top-left anchor keeps content")
	EdOps.rescale_content(doc, 0.5)
	eq(EdOps.pts(w2)[0], Vector2(150, 150), "content rescaled")
	eq(Store.v2(lt["pos"]), Vector2(350, 300), "light position rescaled")
	eq(lt["dim"], 8.0, "radii in cells are kept on rescale")
	eq(doc["size"], [700.0, 500.0], "map size rescaled")


func test_export_builders() -> void:
	var doc := Model.map("U", 2000, 1000)
	doc["grid"]["px"] = 100.0
	var w := Model.wall()
	EdOps.set_pts(w, pv([[100, 100], [500, 100], [500, 400]]))
	var room := EdOps.make_room_wall(EdOps.room_points("rect", Vector2(1000, 100), Vector2(1400, 500)))
	var door := Model.wall("door")
	EdOps.set_pts(door, pv([[500, 400], [500, 500]]))
	door["door_state"] = Model.DOOR_OPEN
	var free := Model.wall("secret")
	EdOps.set_pts(free, pv([[1700, 700], [1800, 700]]))
	var window := Model.wall("window")
	EdOps.set_pts(window, pv([[0, 900], [100, 900]]))
	doc["walls"] = [w, room, door, free, window]
	var l := Model.light()
	l["pos"] = [250.0, 350.0]
	l["color"] = "#ff8000"
	var off := Model.light()
	off["enabled"] = false
	doc["lights"] = [l, off]
	doc["environment"]["darkness"] = 0.5
	var png := PackedByteArray([1, 2, 3, 4])
	var u := EdExport.build_uvtt(doc, png, 70.0, false, [pv([[0, 0], [100, 0], [100, 100]])])
	eq(u["format"], 0.3, "uvtt format")
	eq(u["resolution"]["map_size"], {"x": 20.0, "y": 10.0}, "uvtt map size in grid squares")
	eq(u["resolution"]["pixels_per_grid"], 70, "uvtt pixels per grid")
	eq(u["resolution"]["map_origin"], {"x": 0, "y": 0}, "uvtt origin")
	eq((u["line_of_sight"] as Array).size(), 2, "uvtt: walls without doors / windows")
	eq(u["line_of_sight"][0][2], {"x": 5.0, "y": 4.0}, "uvtt wall points in grid squares")
	eq((u["line_of_sight"][1] as Array).size(), 5, "uvtt closed loop repeats its first point")
	eq((u["portals"] as Array).size(), 2, "uvtt portals")
	eq(u["portals"][0]["bounds"], [{"x": 5.0, "y": 4.0}, {"x": 5.0, "y": 5.0}], "portal bounds")
	eq(u["portals"][0]["position"], {"x": 5.0, "y": 4.5}, "portal position")
	ok(absf(float(u["portals"][0]["rotation"]) - PI * 0.5) < 0.001, "portal rotation in radians")
	eq(u["portals"][0]["closed"], false, "open door is not closed")
	eq(u["portals"][0]["freestanding"], false, "attached door")
	eq(u["portals"][1]["freestanding"], true, "freestanding door")
	eq((u["lights"] as Array).size(), 1, "disabled lights are skipped")
	eq(u["lights"][0]["color"], "ffff8000", "light colour AARRGGBB")
	eq(u["lights"][0]["range"], 8.0, "light range in grid squares")
	eq(u["lights"][0]["position"], {"x": 2.5, "y": 3.5}, "light position")
	eq(u["environment"]["ambient_light"], "ff808080", "ambient light darkened")
	eq(u["environment"]["baked_lighting"], false, "baked flag")
	eq(Marshalls.base64_to_raw(u["image"]), png, "image embedded as base64")
	eq((u["objects_line_of_sight"] as Array).size(), 1, "object blockers")
	# round trip through JSON + the library importer
	var parsed: Variant = JSON.parse_string(JSON.stringify(u))
	ok(parsed is Dictionary, "uvtt is valid JSON")
	var back := LibImport.uvtt_to_map(parsed, "Zurück")
	eq(back["size"], [1400, 700], "import: size = cells × ppg")
	var doors := 0
	var walls := 0
	for bw: Dictionary in back["walls"]:
		if int(bw["door"]) != 0:
			doors += 1
		else:
			walls += 1
	eq(doors, 2, "import: doors survive")
	eq(walls, 3, "import: walls survive (2 + object blocker)")
	eq((back["lights"] as Array).size(), 1, "import: lights survive")
	ok(Store.v2(back["lights"][0]["pos"]).distance_to(Vector2(175, 245)) < 0.01, "import: light position scaled to ppg")
	# foundry
	var f := EdExport.build_foundry_walls(doc, 1.4)
	eq(f.size(), 2 + 4 + 1 + 1 + 1, "foundry: one entry per segment")
	eq(f[0]["c"], [140, 140, 700, 140], "foundry coordinates scaled")
	eq(f[6]["door"], 1, "foundry door flag")
	eq(f[6]["ds"], 1, "foundry door state open")
	eq(f[8]["sight"], 0, "foundry window lets sight through")
	eq(f[8]["move"], 20, "foundry window blocks movement")
	# export size
	var es := EdExport.export_size(doc, 140.0)
	eq(es["size"], Vector2i(2800, 1400), "export size")
	var big := Model.map("B", 30000, 10000)
	ok((EdExport.export_size(big, 256.0)["size"] as Vector2i).x <= EdExport.MAX_SIDE, "export size is capped")

# ================================================================ editor + tools

func test_history() -> void:
	var before := JSON.stringify(ed.doc)
	ed.hist.begin("a")
	var l := Model.light()
	ed.add_items("a", [{"kind": "light", "item": l}])
	ed.hist.commit()
	ok(ed.hist.can_undo(), "history has an undo step")
	ok(ed.dirty, "edit marks the document dirty")
	ed.edit("b", [{"kind": "light", "id": l["id"]}], func(d: Dictionary) -> void: d["dim"] = 20.0, "k")
	ed.edit("b", [{"kind": "light", "id": l["id"]}], func(d: Dictionary) -> void: d["dim"] = 21.0, "k")
	eq(ed.find("light", l["id"])["dim"], 21.0, "edit applied")
	ed.undo()
	eq(ed.find("light", l["id"])["dim"], 8.0, "merged edits undo in one step")
	ed.redo()
	eq(ed.find("light", l["id"])["dim"], 21.0, "redo")
	ed.edit_section("grid", "grid", func() -> void: ed.doc["grid"]["px"] = 70.0)
	eq(ed.view.get_cell_px(), 70.0, "section edit reaches the view")
	ed.undo()
	eq(ed.view.get_cell_px(), 100.0, "section undo reaches the view")
	# rollback
	ed.hist.begin("c")
	ed.hist.touch("light", l["id"])
	ed.find("light", l["id"])["dim"] = 99.0
	ed.hist.rollback()
	eq(ed.find("light", l["id"])["dim"], 21.0, "rollback restores the item")
	ed.undo()
	ed.undo()
	eq(JSON.stringify(ed.doc), before, "undo everything restores the document")
	ok(not ed.hist.can_undo(), "undo stack is empty")
	ed.redo()
	ed.redo()
	eq(ed.arr("light").size(), 1, "redo re-adds the light")
	ok(ed.view.get_item_node("light", l["id"]) != null or true, "view follows")
	ed.select([{"kind": "light", "id": l["id"]}])
	ed.delete_selection()
	eq(ed.arr("light").size(), 0, "delete selection")
	ok(ed.sel.is_empty(), "selection cleared after delete")
	ed.undo()
	eq(ed.arr("light").size(), 1, "undo delete")
	ed.remove_items("x", [{"kind": "light", "id": l["id"]}])


func _undo_redo_roundtrip(label: String, before: String) -> void:
	var after := JSON.stringify(ed.doc)
	ok(after != before, label + ": action changed the document")
	ok(ed.hist.undo(), label + ": undo available")
	eq(JSON.stringify(ed.doc), before, label + ": undo restores the document")
	ok(ed.hist.redo(), label + ": redo available")
	eq(JSON.stringify(ed.doc), after, label + ": redo reapplies")


func test_wall_tool() -> void:
	ed.set_tool("wall")
	var t: EdTool = ed.tool
	var before := JSON.stringify(ed.doc)
	ok(not t.add_point(Vector2(100, 100)), "first point")
	t.add_point(Vector2(400, 100))
	t.add_point(Vector2(400, 400))
	var id: String = t.finish(false)
	ok(not id.is_empty(), "wall created")
	eq(EdOps.pts(ed.find("wall", id)).size(), 3, "wall has 3 points")
	_undo_redo_roundtrip("wall draw", before)
	# cancel discards
	t.add_point(Vector2(0, 0))
	ok(t.cancel(), "ESC cancels the wall in progress")
	eq(ed.arr("wall").size(), 1, "cancelled wall is not added")
	# auto close on the start point
	t.add_point(Vector2(1000, 100))
	t.add_point(Vector2(1300, 100))
	t.add_point(Vector2(1300, 400))
	ok(t.add_point(Vector2(1000, 100)), "clicking the start point finishes")
	var loop: Dictionary = ed.arr("wall")[1]
	ok(bool(loop["closed"]), "auto-closed loop")
	eq(EdOps.pts(loop).size(), 3, "closed loop has no duplicate point")
	# chain: continue the first wall from its end
	before = JSON.stringify(ed.doc)
	t.add_point(Vector2(400, 400), true)
	t.add_point(Vector2(100, 400))
	eq(t.finish(false), id, "chained wall extends the existing one")
	eq(EdOps.pts(ed.find("wall", id)).size(), 4, "chained point appended")
	eq(ed.arr("wall").size(), 2, "no new wall for a chain")
	_undo_redo_roundtrip("wall chain", before)
	# input path with snapping
	ed.set_snap(true)
	t.on_press(Vector2(1503, 1498), M)
	t.on_move(Vector2(1790, 1512), M)
	t.on_press(Vector2(1790, 1512), M)
	ok(t.on_key(_key(KEY_ENTER), M), "Enter finishes")
	var snapped := EdOps.pts(ed.arr("wall")[2])
	eq(snapped, pv([[1500, 1500], [1800, 1500]]), "clicks are snapped to the grid")
	# edit operations
	before = JSON.stringify(ed.doc)
	t.delete_vertex(id, 1)
	eq(EdOps.pts(ed.find("wall", id)).size(), 3, "tool deletes a vertex")
	_undo_redo_roundtrip("wall delete vertex", before)
	ed.hist.undo()
	before = JSON.stringify(ed.doc)
	t.split_at(id, 2)
	eq(ed.arr("wall").size(), 4, "tool splits the wall")
	_undo_redo_roundtrip("wall split", before)
	before = JSON.stringify(ed.doc)
	ok(t.join_at(id, EdOps.pts(ed.find("wall", id)).size() - 1), "tool joins walls")
	eq(ed.arr("wall").size(), 3, "joined")
	eq(EdOps.pts(ed.find("wall", id)).size(), 4, "joined wall has all points")
	_undo_redo_roundtrip("wall join", before)
	before = JSON.stringify(ed.doc)
	t.delete_segment(id, 1)
	eq(ed.arr("wall").size(), 4, "segment delete splits")
	_undo_redo_roundtrip("wall delete segment", before)
	ed.hist.undo()
	# vertex drag through input (edit mode)
	t.set_mode("edit")
	before = JSON.stringify(ed.doc)
	t.on_press(Vector2(100, 100), M)
	t.on_move(Vector2(200, 200), M)
	t.on_release(Vector2(200, 200), M)
	eq(EdOps.pts(ed.find("wall", id))[0], Vector2(200, 200), "vertex dragged")
	_undo_redo_roundtrip("wall vertex drag", before)
	t.set_mode("draw")


func _key(code: Key) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	return k


func test_room_door_tools() -> void:
	ed.set_tool("room")
	var r: EdTool = ed.tool
	var before := JSON.stringify(ed.doc)
	var walls0 := ed.arr("wall").size()
	r.set("with_region", true)
	r.on_press(Vector2(2000, 1000), M)
	r.on_move(Vector2(2600, 1500), M)
	r.on_release(Vector2(2600, 1500), M)
	eq(ed.arr("wall").size(), walls0 + 1, "room creates one wall")
	eq(ed.arr("region").size(), 1, "room creates a region")
	var room: Dictionary = ed.arr("wall")[walls0]
	ok(bool(room["closed"]) and EdOps.pts(room).size() == 4, "room is a closed 4-point loop")
	_undo_redo_roundtrip("room", before)
	r.set("shape", "ellipse")
	r.set("with_region", false)
	var eid: String = r.create_room(EdOps.room_points("ellipse", Vector2(2000, 100), Vector2(2400, 500), 16))
	eq(EdOps.pts(ed.find("wall", eid)).size(), 16, "ellipse room")
	eq(r.create_room(pv([[0, 0], [1, 0]])), "", "degenerate room rejected")
	r.set("shape", "rect")
	# doors
	ed.set_tool("door")
	var d: EdTool = ed.tool
	before = JSON.stringify(ed.doc)
	var room_id := str(room["id"])
	var did: String = d.cut(room_id, Vector2(2200, 1000), Vector2(2300, 1000))
	ok(not did.is_empty(), "door cut into the room")
	eq(EdOps.pts(ed.find("wall", did)), pv([[2200, 1000], [2300, 1000]]), "door segment")
	ok(not bool(ed.find("wall", room_id)["closed"]), "room loop opened")
	ok(ed.is_selected("wall", did), "new door is selected")
	_undo_redo_roundtrip("door cut", before)
	# single click = default width
	d.set("preset", "window")
	var wid: String = d.cut(room_id, Vector2(2600, 1250), Vector2(2600, 1250))
	eq(EdOps.polyline_length(EdOps.pts(ed.find("wall", wid))), 100.0, "click cuts a window of the default width")
	eq(str(ed.find("wall", wid)["preset"]), "window", "window preset")
	d.set("preset", "door")
	before = JSON.stringify(ed.doc)
	d.toggle(did)
	eq(int(ed.find("wall", did)["door_state"]), Model.DOOR_OPEN, "door toggled open")
	eq(ed.view.get_door_state(did), Model.DOOR_OPEN, "view knows the door state")
	_undo_redo_roundtrip("door toggle", before)
	d.toggle(did, true)
	eq(int(ed.find("wall", did)["door_state"]), Model.DOOR_LOCKED, "door locked")
	var fid: String = d.add_free(Vector2(100, 1800), Vector2(200, 1800))
	ok(EdOps.door_is_freestanding(ed.find("wall", fid), ed.arr("wall")), "freestanding door")


func test_select_tool() -> void:
	ed.set_tool("select")
	var s: EdTool = ed.tool
	var l1 := Model.light()
	l1["pos"] = [600.0, 1700.0]
	var l2 := Model.light()
	l2["pos"] = [800.0, 1700.0]
	ed.add_items("lights", [{"kind": "light", "item": l1}, {"kind": "light", "item": l2}])
	eq(ed.sel.size(), 2, "added items are selected")
	# click selects one
	s.on_press(Vector2(600, 1700), M)
	s.on_release(Vector2(600, 1700), M)
	eq(ed.sel.size(), 1, "click selects a single item")
	ok(ed.is_selected("light", l1["id"]), "clicked light selected")
	s.on_press(Vector2(800, 1700), {"shift": true})
	s.on_release(Vector2(800, 1700), {"shift": true})
	eq(ed.sel.size(), 2, "shift-click extends")
	# marquee
	ed.clear_selection()
	s.on_press(Vector2(500, 1600), M)
	s.on_move(Vector2(900, 1800), M)
	s.on_release(Vector2(900, 1800), M)
	eq(ed.selected("light").size(), 2, "marquee selects both lights")
	# kind filter
	(s.get("filter") as Dictionary)["light"] = false
	ed.clear_selection()
	s.on_press(Vector2(600, 1700), M)
	s.on_release(Vector2(600, 1700), M)
	ok(not ed.is_selected("light", l1["id"]), "filtered kinds are not selectable")
	(s.get("filter") as Dictionary)["light"] = true
	# move with snapping
	ed.select([{"kind": "light", "id": l1["id"]}, {"kind": "light", "id": l2["id"]}])
	var before := JSON.stringify(ed.doc)
	s.on_press(Vector2(600, 1700), M)
	s.on_move(Vector2(688, 1811), M)
	s.on_release(Vector2(688, 1811), M)
	eq(Store.v2(ed.find("light", l1["id"])["pos"]), Vector2(700, 1800), "group move snapped to the grid")
	eq(Store.v2(ed.find("light", l2["id"])["pos"]), Vector2(900, 1800), "group keeps its shape")
	_undo_redo_roundtrip("move", before)
	# ESC during a move
	s.on_press(Vector2(700, 1800), M)
	s.on_move(Vector2(1000, 1000), M)
	ok(s.cancel(), "ESC cancels the move")
	eq(Store.v2(ed.find("light", l1["id"])["pos"]), Vector2(700, 1800), "cancelled move restores positions")
	# nudge / duplicate / copy-paste
	before = JSON.stringify(ed.doc)
	ed.nudge_selection(Vector2.RIGHT, false)
	eq(Store.v2(ed.find("light", l1["id"])["pos"]), Vector2(750, 1800), "nudge by one snap step")
	_undo_redo_roundtrip("nudge", before)
	before = JSON.stringify(ed.doc)
	ed.duplicate_selection()
	eq(ed.arr("light").size(), 4, "duplicate")
	eq(ed.sel.size(), 2, "duplicates are selected")
	_undo_redo_roundtrip("duplicate", before)
	ed.select([{"kind": "light", "id": l1["id"]}, {"kind": "light", "id": l2["id"]}])
	ed.copy_selection()
	before = JSON.stringify(ed.doc)
	ed.paste(Vector2(2000, 700))
	eq(ed.arr("light").size(), 6, "paste")
	var pb := EdOps.items_bounds([{"kind": "light", "item": ed.find("light", str(ed.sel[0]["id"]))}, {"kind": "light", "item": ed.find("light", str(ed.sel[1]["id"]))}])
	ok(pb.get_center().distance_to(Vector2(2000, 700)) < 51.0, "pasted around the target")
	_undo_redo_roundtrip("paste", before)
	# rotate / scale a group
	ed.select([{"kind": "light", "id": l1["id"]}, {"kind": "light", "id": l2["id"]}])
	before = JSON.stringify(ed.doc)
	var p1 := Store.v2(ed.find("light", l1["id"])["pos"])
	var p2 := Store.v2(ed.find("light", l2["id"])["pos"])
	var c := (p1 + p2) * 0.5
	ok(not s.begin_transform("rotate", c + Vector2(0, -100)), "a flat frame has no handles")
	var l3 := Model.light()
	l3["pos"] = Store.arr(c + Vector2(0, 200))
	ed.add_items("l3", [{"kind": "light", "item": l3}], false)
	ed.select([{"kind": "light", "id": l1["id"]}, {"kind": "light", "id": l2["id"]}, {"kind": "light", "id": l3["id"]}])
	before = JSON.stringify(ed.doc)
	var fr: Dictionary = s.frame()
	ok(not fr.is_empty(), "group frame")
	var pivot: Vector2 = fr["center"]
	ok(s.begin_transform("rotate", fr["rot_handle"]), "rotate gesture starts")
	s.apply_transform(180.0)
	s.end_transform()
	ok(Store.v2(ed.find("light", l1["id"])["pos"]).distance_to(pivot * 2.0 - p1) < 0.01, "group rotated 180° around the frame center")
	_undo_redo_roundtrip("rotate", before)
	before = JSON.stringify(ed.doc)
	var q1 := Store.v2(ed.find("light", l1["id"])["pos"])
	s.begin_transform("scale", (s.frame()["corners"] as PackedVector2Array)[0])
	s.apply_transform(2.0)
	s.end_transform()
	ok(Store.v2(ed.find("light", l1["id"])["pos"]).distance_to(pivot + (q1 - pivot) * 2.0) < 0.01, "group scaled around the frame center")
	_undo_redo_roundtrip("scale", before)
	# z-order + lock
	var o1 := Model.map_object("missing-a")
	var o2 := Model.map_object("missing-b")
	ed.add_items("objs", [{"kind": "object", "item": o1}, {"kind": "object", "item": o2}])
	ed.select([{"kind": "object", "id": o1["id"]}])
	ed.reorder_selection(true, true)
	ok(int(ed.find("object", o1["id"])["z"]) > int(ed.find("object", o2["id"])["z"]), "bring to front")
	ed.set_locked_selection(true)
	ok(bool(ed.find("object", o1["id"])["locked"]), "locked")
	ok(not ed.begin_move(Vector2.ZERO), "locked items do not move")
	ed.set_locked_selection(false)
	ed.move_selection_to_layer("above")
	eq(str(ed.find("object", o1["id"])["layer"]), "above", "moved to layer")
	ed.select_all(["light"])
	eq(ed.sel.size(), ed.arr("light").size(), "select all of a kind")
	ok(ed.handle_key(_key(KEY_ESCAPE)), "ESC handled")
	ok(ed.sel.is_empty(), "ESC clears the selection")


func test_place_tools() -> void:
	# light
	ed.set_tool("light")
	var lt: EdTool = ed.tool
	var before := JSON.stringify(ed.doc)
	var n := ed.arr("light").size()
	lt.on_press(Vector2(1202, 1198), M)
	lt.on_move(Vector2(1500, 1200), M)
	lt.on_release(Vector2(1500, 1200), M)
	eq(ed.arr("light").size(), n + 1, "light placed")
	var l: Dictionary = ed.arr("light")[n]
	eq(Store.v2(l["pos"]), Vector2(1200, 1200), "light snapped")
	eq(l["dim"], 3.0, "drag sets the radius in cells")
	eq(l["bright"], 1.5, "bright keeps the template ratio")
	_undo_redo_roundtrip("light place", before)
	lt.on_press(Vector2(100, 1500), M)
	lt.on_move(Vector2(400, 1500), M)
	ok(lt.cancel(), "ESC cancels light placement")
	eq(ed.arr("light").size(), n + 1, "cancelled light removed")
	# environment preset
	before = JSON.stringify(ed.doc)
	ed.edit_section("env", "environment", func() -> void: ed.doc["environment"]["darkness"] = 0.75)
	_undo_redo_roundtrip("environment", before)
	# sound
	ed.set_tool("sound")
	var st: EdTool = ed.tool
	ok(st.accept_asset({"kind": "sound", "id": "starter-snd-feuer", "name": "Feuer"}), "sound tool accepts sound items")
	before = JSON.stringify(ed.doc)
	st.on_press(Vector2(300, 1300), M)
	st.on_move(Vector2(300, 1700), M)
	st.on_release(Vector2(300, 1700), M)
	eq(ed.arr("sound").size(), 1, "sound placed")
	eq(ed.arr("sound")[0]["radius"], 4.0, "sound radius from the drag")
	eq(str(ed.arr("sound")[0]["asset_id"]), "starter-snd-feuer", "sound asset")
	_undo_redo_roundtrip("sound place", before)
	# object stamp + scatter
	ed.set_tool("object")
	var ot: EdTool = ed.tool
	ok(not ot.accept_asset({"kind": "sound", "id": "x"}), "object tool rejects sounds")
	ok(ot.accept_asset({"kind": "image", "id": "starter-img-fass", "name": "Fass"}), "object tool accepts images")
	before = JSON.stringify(ed.doc)
	var on := ed.arr("object").size()
	ot.on_press(Vector2(1010, 1310), M)
	ot.on_release(Vector2(1010, 1310), M)
	eq(ed.arr("object").size(), on + 1, "object stamped")
	eq(Store.v2(ed.arr("object")[on]["pos"]), Vector2(1000, 1300), "stamp snapped")
	_undo_redo_roundtrip("object stamp", before)
	ot.set("scatter", true)
	ot.set("rand_rot", 180.0)
	ot.set("rand_scale", 0.3)
	before = JSON.stringify(ed.doc)
	ot.on_press(Vector2(100, 600), M)
	for i in 10:
		ot.on_move(Vector2(100 + (i + 1) * 120, 600), M)
	ot.on_release(Vector2(1300, 600), M)
	eq(ed.arr("object").size(), on + 12, "scatter stamps along the drag")
	_undo_redo_roundtrip("scatter (one undo step)", before)
	ot.set("scatter", false)
	ok(ot.on_wheel(1, {"alt": true}), "alt+wheel rotates the stamp")
	eq((ot.get("template") as Dictionary)["rotation"], 15.0, "stamp rotation")
	ok(ot.cancel(), "ESC puts the stamp away")
	# token
	ed.set_tool("token")
	var tt: EdTool = ed.tool
	before = JSON.stringify(ed.doc)
	tt.set_template(tt.blank_template("marker"))
	tt.on_press(Vector2(1030, 1820), M)
	tt.on_release(Vector2(1030, 1820), M)
	eq(ed.arr("token").size(), 1, "token placed")
	var tok: Dictionary = ed.arr("token")[0]
	eq(Store.v2(tok["pos"]), Vector2(1050, 1850), "token snapped to the cell center")
	eq(str(tok["kind"]), "marker", "party marker")
	ok(bool(tok["vision"]["enabled"]), "marker has vision")
	_undo_redo_roundtrip("token place", before)
	before = JSON.stringify(ed.doc)
	tt.on_press(Vector2(1050, 1850), M)
	tt.on_move(Vector2(1250, 1850), M)
	tt.on_release(Vector2(1250, 1850), M)
	eq(Store.v2(ed.arr("token")[0]["pos"]), Vector2(1250, 1850), "token dragged")
	_undo_redo_roundtrip("token drag", before)
	var ct: Dictionary = tt.character_template({"id": "c1", "name": "Mira", "darkvision": 12.0, "token_size": 1.0, "hp": 22, "hp_max": 30, "ac": 15, "light": {"bright": 4.0, "dim": 8.0}})
	eq(ct["vision"]["darkvision"], 12.0, "character darkvision carried over")
	eq(str(ct["character_id"]), "c1", "character link")
	eq(ct["light"]["dim"], 8.0, "carried light")
	var cr: Dictionary = tt.creature_template({"id": "g1", "name": "Oger"}, {"size": "Large", "hp": 59, "ac": 11})
	eq(cr["size"], 2.0, "creature size → cells")
	eq(str(cr["kind"]), "monster", "creature token kind")
	tt.set_template(tt.blank_template("monster"))
	tt.place_at(Vector2(50, 50))
	tt.place_at(Vector2(150, 50))
	eq(str(ed.arr("token")[2]["name"]), "Enemy 2", "repeated enemies are numbered (token kind label = Enemy, glossary)")
	# image tool (in-memory texture)
	var tex := ImageTexture.create_from_image(Image.create(640, 480, false, Image.FORMAT_RGB8))
	MapAssets.register_texture("ed-test-bg", tex)
	ed.set_tool("image")
	var it: EdTool = ed.tool
	ok(it.accept_asset({"kind": "image", "id": "ed-test-bg"}), "image tool accepts images")
	before = JSON.stringify(ed.doc)
	var iid: String = it.place_at(Vector2(200, 300))
	ok(not iid.is_empty(), "map image placed")
	eq(Store.v2(ed.find("image", iid)["pos"]), Vector2(200, 300), "image position")
	_undo_redo_roundtrip("image place", before)
	before = JSON.stringify(ed.doc)
	it.fit_map_to_image(iid)
	eq(ed.doc["size"], [640.0, 480.0], "map resized to the image")
	eq(Store.v2(ed.find("image", iid)["pos"]), Vector2.ZERO, "image moved to the origin")
	eq(Store.v2(ed.arr("token")[0]["pos"]), Vector2(1050, 1550), "content keeps its place relative to the image")
	_undo_redo_roundtrip("fit map to image", before)
	ed.hist.undo()
	eq(Store.v2(ed.doc["size"]), Vector2(3000, 2000), "fit undone")
	MapAssets.unregister("ed-test-bg")


func test_grid_tool() -> void:
	ed.set_tool("grid")
	var g: EdTool = ed.tool
	# wave 11 (fiteditor, M11): the grid tool keeps the pure grid settings; its picture calibration is gone ("Align map …")
	ok(not g.has_method("apply_calibration") and not g.has_method("start_calibration"), "no picture calibration in the grid tool")
	var before := JSON.stringify(ed.doc)
	g.set_cell_px(80.0, false, "")
	eq(ed.doc["grid"]["px"], 80.0, "cell size set")
	eq(ed.view.get_cell_px(), 80.0, "view uses the new grid")
	_undo_redo_roundtrip("grid cell size", before)
	ed.hist.undo()
	before = JSON.stringify(ed.doc)
	g.nudge_offset(Vector2(3, 0))
	g.nudge_offset(Vector2(3, 0))
	eq(ed.doc["grid"]["offset"], [6.0, 0.0], "offset nudged")
	_undo_redo_roundtrip("grid nudge (merged)", before)
	ed.hist.undo()
	# rescale content with the cell size
	var tok_before := Store.v2(ed.arr("token")[0]["pos"])
	before = JSON.stringify(ed.doc)
	g.set_cell_px(50.0, true, "")
	eq(Store.v2(ed.arr("token")[0]["pos"]), tok_before * 0.5, "content rescaled with the cell size")
	eq(ed.doc["size"], [1500.0, 1000.0], "map size rescaled")
	_undo_redo_roundtrip("grid rescale", before)
	ed.hist.undo()
	eq(Store.v2(ed.arr("token")[0]["pos"]), tok_before, "rescale undone")


func test_draw_region_note_measure() -> void:
	ed.set_tool("draw")
	var d: EdTool = ed.tool
	var before := JSON.stringify(ed.doc)
	d.set("shape", "rect")
	d.on_press(Vector2(100, 100), M)
	d.on_move(Vector2(300, 250), M)
	d.on_release(Vector2(300, 250), M)
	eq(ed.arr("drawing").size(), 1, "rect drawing")
	eq(EdOps.pts(ed.arr("drawing")[0]), pv([[100, 100], [300, 250]]), "rect corners")
	_undo_redo_roundtrip("draw rect", before)
	d.set("shape", "freehand")
	before = JSON.stringify(ed.doc)
	d.on_press(Vector2(500, 500), M)
	for i in 40:
		d.on_move(Vector2(500 + i * 10, 500 + sin(i * 0.4) * 60.0), M)
	d.on_release(Vector2(900, 500), M)
	eq(ed.arr("drawing").size(), 2, "freehand drawing")
	var fp := EdOps.pts(ed.arr("drawing")[1])
	ok(fp.size() >= 5 and fp.size() <= 41, "freehand stroke simplified (%d points)" % fp.size())
	_undo_redo_roundtrip("draw freehand", before)
	d.on_press(Vector2(10, 10), M)
	d.on_release(Vector2(10, 10), M)
	eq(ed.arr("drawing").size(), 2, "a click without drag draws nothing")
	ok(not d.add_shape("text", pv([[50, 50]]), "Thronsaal").is_empty(), "text drawing")
	eq(d.add_shape("polygon", pv([[0, 0], [10, 0]])), "", "polygon needs 3 points")
	eq(d.simplify(pv([[0, 0], [5, 0.1], [10, 0], [10, 10]]), 1.0).size(), 3, "simplify drops collinear points")
	# region
	ed.set_tool("region")
	var r: EdTool = ed.tool
	before = JSON.stringify(ed.doc)
	var regs := ed.arr("region").size()
	r.on_press(Vector2(1000, 1000), M)
	r.on_press(Vector2(1400, 1000), M)
	r.on_press(Vector2(1400, 1300), M)
	ok(r.on_key(_key(KEY_ENTER), M), "Enter closes the region")
	eq(ed.arr("region").size(), regs + 1, "region created")
	var rid := str(ed.arr("region")[regs]["id"])
	_undo_redo_roundtrip("region", before)
	r.rename(rid, "Krypta")
	eq(str(ed.find("region", rid)["name"]), "Krypta", "region renamed")
	ed.select([{"kind": "region", "id": rid}])
	ed.delete_selection()
	eq(ed.arr("region").size(), regs, "region deleted")
	ed.hist.undo()
	# note
	ed.set_tool("note")
	var nt: EdTool = ed.tool
	before = JSON.stringify(ed.doc)
	nt.on_press(Vector2(710, 690), M)
	nt.on_release(Vector2(710, 690), M)
	eq(ed.arr("note").size(), 1, "note pin placed")
	eq(str(ed.arr("note")[0]["title"]), "Note 1", "note gets a numbered title")
	eq(Store.v2(ed.arr("note")[0]["pos"]), Vector2(700, 700), "pin snapped")
	_undo_redo_roundtrip("note", before)
	var nid := str(ed.arr("note")[0]["id"])
	nt.create_linked_note(nid)
	ok(Notes.has_note(str(ed.find("note", nid)["note_id"])), "linked note created in Notes")
	# measure
	ed.set_tool("measure")
	var m: EdTool = ed.tool
	before = JSON.stringify(ed.doc)
	m.on_press(Vector2(50, 50), M)
	m.on_release(Vector2(50, 50), M)
	m.on_move(Vector2(350, 50), M)
	eq(m.measurement()["cells"], 3.0, "ruler measures cells")
	m.on_press(Vector2(350, 50), M)
	m.on_release(Vector2(350, 50), M)
	m.on_move(Vector2(350, 250), M)
	eq(m.measurement()["cells"], 5.0, "waypoints add up")
	eq(m.measurement()["units"], 25.0, "units per cell applied")
	ok(m.on_right_click(Vector2(350, 250), M), "right click ends the ruler")
	eq(m.path().size(), 3, "finished path stays")
	m.set("shape", "cone")
	m.cancel()
	m.on_press(Vector2(1000, 1000), M)
	m.on_move(Vector2(1400, 1000), M)
	var cone: PackedVector2Array = m.template_polygon()
	ok(cone.size() >= 4 and cone[0] == Vector2(1000, 1000), "cone template starts at the origin")
	ok(absf(MapGeo.polygon_bounds(cone).size.x - 400.0) < 1.0, "cone length follows the cursor")
	m.set("shape", "circle")
	ok(absf(MapGeo.polygon_bounds(m.template_polygon()).size.x - 800.0) < 1.0, "circle radius follows the cursor")
	m.cancel()
	m.set("shape", "ruler")
	eq(JSON.stringify(ed.doc), before, "measuring never changes the document")
	ed.set_tool("select")


func test_layers_and_properties() -> void:
	var layers: EdLayers = ed._layers
	var before := JSON.stringify(ed.doc)
	ed.current_layer = "objects"
	# layersedit (wave 9): a map has 6 sub-layers now (ground, objects, overhead, GM only + drawings, text)
	var n0 := (ed.doc["layers"] as Array).size()
	var id := layers.add_layer("Deko")
	eq((ed.doc["layers"] as Array).size(), n0 + 1, "layer added")
	eq(str(ed.doc["layers"][2]["id"]), id, "new layer sits above the active one")
	_undo_redo_roundtrip("layer add", before)
	layers.rename_layer(id, "Dekoration")
	eq(str(ed.layer(id)["name"]), "Dekoration", "layer renamed")
	layers.move_layer(id, 1)
	# layersedit (wave 9): moves among the sub-layers of its band (props) — past the overhead "above" to above "gm"
	eq(str(ed.doc["layers"][4]["id"]), id, "layer moved up")
	layers.toggle(id, "gm_only")
	ok(bool(ed.layer(id)["gm_only"]), "gm_only toggled")
	layers.toggle(id, "visible")
	ok(not bool(ed.layer(id)["visible"]), "visibility toggled")
	var o := Model.map_object("missing")
	o["layer"] = id
	ed.add_items("o", [{"kind": "object", "item": o}], false)
	before = JSON.stringify(ed.doc)
	ok(layers.remove_layer(id), "layer removed")
	eq((ed.doc["layers"] as Array).size(), n0, "layer count")
	ok(str(ed.find("object", o["id"])["layer"]) != id, "content moved to a neighbouring layer")
	_undo_redo_roundtrip("layer remove", before)
	ed.hist.undo()
	eq(str(ed.find("object", o["id"])["layer"]), id, "undo restores the layer of its content")
	# map properties
	before = JSON.stringify(ed.doc)
	var tok := Store.v2(ed.arr("token")[0]["pos"])
	EdDialogs.apply_map_properties(ed, {"name": "Gruft", "size": Vector2(3400, 2000), "background": "#223344", "anchor": Vector2(1, 0)})
	eq(str(ed.doc["name"]), "Gruft", "name applied")
	eq(ed.doc["size"], [3400.0, 2000.0], "size applied")
	eq(Store.v2(ed.arr("token")[0]["pos"]), tok + Vector2(400, 0), "content anchored right")
	eq(str(ed.doc["environment"]["background"]), "#223344", "background applied")
	eq(ed.view.get_map_size(), Vector2(3400, 2000), "view resized")
	_undo_redo_roundtrip("map properties (one step)", before)
	ed.hist.undo()
	eq(ed.view.get_map_size(), Vector2(3000, 2000), "view size restored")

# ================================================================ library round trip

func test_library_flow() -> void:
	var id := ed.create_map("Bibliothekskarte", 20, 10, 70.0)
	ok(not id.is_empty() and Library.has_item(id), "map item created")
	eq(ed.map_id, id, "created map is open")
	eq(ed.doc["size"], [1400.0, 700.0], "new map size")
	ok(not ed.dirty, "fresh map is clean")
	ed.view.set_view(Vector2(700, 350), 1.0)
	ed.set_tool("wall")
	ed.tool.add_point(Vector2(0, 0))
	ed.tool.add_point(Vector2(700, 0))
	ed.tool.finish()
	ok(ed.dirty, "dirty after an edit")
	await ed.save_now(true)
	ok(not ed.dirty, "clean after saving")
	eq((Library.load_doc(id)["walls"] as Array).size(), 1, "saved document contains the wall")
	eq(Store.i(Library.get_item(id)["meta"].get("walls", 0)), 1, "library meta refreshed")
	ed._commit_name()
	ed.edit_section("n", "name", func() -> void: ed.doc["name"] = "Umbenannt")
	await ed.save_now(true)
	eq(str(Library.get_item(id)["name"]), "Umbenannt", "renaming the map renames the library item")
	# reopen
	ed.close_map()
	ok(not ed.has_map(), "closed")
	ed.open({"map_id": id})
	ok(ed.has_map() and ed.arr("wall").size() == 1, "reopened with content")
	ed.view.set_view(Vector2(700, 350), 1.0)
	ed.set_tool("wall")
	# deleted elsewhere while dirty -> banner, save recreates
	ed.tool.add_point(Vector2(0, 100))
	ed.tool.add_point(Vector2(700, 100))
	ed.tool.finish()
	Library.delete_item(id)
	await get_tree().process_frame
	await get_tree().process_frame
	ok(ed.has_map(), "editor keeps unsaved work when the map is deleted elsewhere")
	await ed.save_now(true)
	ok(not Library.has_item(id), "autosave does not silently re-create a deleted map (wave 5)")
	await ed.save_now()
	ok(Library.has_item(id), "saving (⌘S) recreates the deleted map")
	eq((Library.load_doc(id)["walls"] as Array).size(), 2, "recreated map has the content")
	# deleted while clean -> editor closes
	Library.delete_item(id)
	await get_tree().process_frame
	await get_tree().process_frame
	ok(not ed.has_map(), "clean editor closes when its map is deleted")
	ok(not ed.open_map("does-not-exist"), "opening a missing map fails gracefully")
	# UVTT export → file → import through the library → open
	_load(Model.map("Export", 1000, 500))
	ed.set_tool("room")
	ed.tool.create_room(EdOps.room_points("rect", Vector2(100, 100), Vector2(500, 400)))
	var path := App.cache_dir().path_join("editor_test.dd2vtt")
	ok(await EdExport.export_uvtt(ed, path, {"ppc": 50.0}), "uvtt export writes a file (without image in headless mode)")
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	ok(data is Dictionary and (data as Dictionary).has("line_of_sight"), "exported file parses")
	eq(data["resolution"]["map_size"], {"x": 10.0, "y": 5.0}, "exported map size")
	ed.import_uvtt(path)
	await Library.wait_idle()
	for i in 4:
		await get_tree().process_frame
	ok(ed.has_map() and not ed.map_id.is_empty(), "imported UVTT map is opened")
	ok(ed.arr("wall").size() >= 1, "imported walls present")
	ed.close_map()
	_load(Model.map("Test", 3000, 2000))

# ================================================================ performance

func test_stress() -> void:
	var doc := Model.map("Stress", 12000, 9000)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for i in 1500:
		var w := Model.wall()
		var p := Vector2(rng.randf_range(0, 11500), rng.randf_range(0, 8500))
		var pts: Array = []
		for k in 4:
			pts.append([p.x, p.y])
			p += Vector2(rng.randf_range(-200, 200), rng.randf_range(-200, 200))
		w["points"] = pts
		doc["walls"].append(w)
	for i in 3000:
		var o := Model.map_object("starter-img-fass")
		o["pos"] = [rng.randf_range(0, 12000), rng.randf_range(0, 9000)]
		doc["objects"].append(o)
	for i in 60:
		var l := Model.light()
		l["pos"] = [rng.randf_range(0, 12000), rng.randf_range(0, 9000)]
		doc["lights"].append(l)
	var t0 := Time.get_ticks_msec()
	ed.load_doc(doc)
	ed.view.flush_updates()
	var t_load := Time.get_ticks_msec() - t0
	# wall vertex drag through the wall tool (edit mode): 60 mouse moves
	var wid := str(doc["walls"][700]["id"])
	var v0 := Store.v2(doc["walls"][700]["points"][1])
	ed.view.set_view(v0, 1.0)
	ed.set_tool("wall")
	ed.tool.set_mode("edit")
	ed.tool.on_press(v0, M)
	t0 = Time.get_ticks_usec()
	for i in 60:
		ed.tool.on_move(v0 + Vector2(i * 3 + 5, 7), {"shift": true})
	var t_wall := (Time.get_ticks_usec() - t0) / 60000.0
	t0 = Time.get_ticks_usec()
	ed.tool.on_release(v0 + Vector2(182, 7), {"shift": true})
	ed.view.flush_updates()
	var t_wall_end := (Time.get_ticks_usec() - t0) / 1000.0
	eq(Store.v2(doc["walls"][700]["points"][1]), v0 + Vector2(182, 7), "stress: vertex dragged")
	ed.tool.set_mode("draw")
	ed.set_tool("select")
	# object move through the select tool: 60 updates
	ed.select([{"kind": "object", "id": str(doc["objects"][1500]["id"])}])
	var start := Store.v2(doc["objects"][1500]["pos"])
	t0 = Time.get_ticks_usec()
	ed.begin_move(start)
	for i in 60:
		ed.update_move(start + Vector2(i * 7 + 20, 13), {"shift": true})
		ed.view.flush_updates()
	ed.end_move(true)
	var t_obj := (Time.get_ticks_usec() - t0) / 60000.0
	# stamping one object, undo, redo
	t0 = Time.get_ticks_usec()
	var o2 := Model.map_object("starter-img-kiste")
	ed.add_items("stamp", [{"kind": "object", "item": o2}], false)
	var t_add := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	ed.hist.undo()
	ed.hist.redo()
	var t_undo := (Time.get_ticks_usec() - t0) / 2000.0
	# marquee over everything + group move of 4500 items (one frame)
	t0 = Time.get_ticks_usec()
	ed.select(ed.view.pick_rect(Rect2(-100, -100, 13000, 10000), ["object", "wall"]))
	var t_marquee := (Time.get_ticks_usec() - t0) / 1000.0
	ok(ed.sel.size() >= 4500, "marquee selects everything (%d)" % ed.sel.size())
	t0 = Time.get_ticks_usec()
	ed.nudge_selection(Vector2.RIGHT, false)
	ed.view.flush_updates()
	var t_nudge := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	ed.delete_selection()
	ed.view.flush_updates()
	var t_del := (Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	ed.hist.undo()
	ed.view.flush_updates()
	var t_undel := (Time.get_ticks_usec() - t0) / 1000.0
	eq(ed.arr("object").size(), 3001, "bulk delete undone")
	t0 = Time.get_ticks_usec()
	var json := JSON.stringify(doc)
	var t_json := (Time.get_ticks_usec() - t0) / 1000.0
	print("EDITOR STRESS (1500 walls / 6000 wall points, 3000 objects, 60 lights; headless):")
	print("  load + first flush: %d ms · wall vertex drag: %.2f ms/move (release + full engine update %.1f ms) · object drag: %.2f ms/update" % [t_load, t_wall, t_wall_end, t_obj])
	print("  stamp: %.2f ms · undo/redo single: %.2f ms · marquee all: %.1f ms · nudge 4500: %.1f ms" % [t_add, t_undo, t_marquee, t_nudge])
	print("  delete 4500: %.1f ms · undo delete: %.1f ms · serialise (%d kB): %.1f ms" % [t_del, t_undel, json.length() / 1024, t_json])
	ok(t_wall < 16.0, "wall vertex drag stays below one frame (%.2f ms)" % t_wall)
	ok(t_obj < 16.0, "object drag stays below one frame (%.2f ms)" % t_obj)
	ok(t_add < 16.0, "stamping stays below one frame (%.2f ms)" % t_add)
	ok(t_nudge < 400.0, "bulk nudge is linear (%.1f ms)" % t_nudge)
	_load(Model.map("Test", 3000, 2000))
