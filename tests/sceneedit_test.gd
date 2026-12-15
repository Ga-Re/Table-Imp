extends Node
## wave 12 (KEY overlay): the map editor's SCENE MODE (EdScene) through the real MapEditorView — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sceneedit_test.gd
## A  open a scene (App.navigate args {scene_id}) → scene mode: map_id "", caption "Scene: X · on map: Y", id-less map
##    items stamped ONCE (the only map file write), no overlay written by just opening
## B  edits: add a wall, move a map object, delete a map light, paint terrain → save_now writes map_overlay.json, the
##    map file's hash and its terrain PNG are unchanged, the painted mask lives in the scene folder (copy on the
##    first stroke — an unpainted save copies nothing)
## C  undo / redo are the normal editor steps; the overlay follows them
## D  origin badges (map / scene / changed), "Back to the map's version" for a changed and a removed map item (one undo
##    step each, the removed item comes back at its place), the outliner's "Removed in this scene" rows, inspector rows
## E  N3: add / duplicate / delete / reorder levels and the map size / name are locked in a scene (with the reason)
## F  reopen reproduces the scene; another scene of the same map and the map file itself are unchanged
## G  N2: a later edit of the map file reaches the scene except fields the scene changed; a change of a map item that was
##    deleted from the map file is dropped and listed ONCE (banner), the next open does not list it again
## H  the other save paths: save_sync (quit), autosave, freeing the editor — all write the overlay, never the map file
## I  levels: an edit on another level lands in that level's overlay entry; switching levels is no change
## J  N5: a picture scene gets ONE map file first (no map uses the picture → created at once), the scene switches to it
##    (its state.json follows), then the scene editor opens on it
## K  the scene page's buttons (EdScene.scene_map_buttons): "Edit for this scene" + "Edit the map itself (affects N
##    scenes)"; "Edit the map itself" from scene mode switches to the map file
## L  old scenes: a scene without overlay opens the map file unchanged and writes nothing
## overlay-fix (review findings):
## E2 N3 holes closed: "Fit map to image" (image tool / inspector, greyed with the reason), the grid's "Scale content"
##    (refused, its checkbox greyed) and the image tool's first picture on an empty map never change the map size
## M  a scene MOVED to another session while open: later saves (overlay + painted mask) land in its new folder, the old
##    folder is not re-created, a reopen reproduces everything
## N  a scene DELETED while open: the editor leaves scene mode (signal) / refuses the save (no signal) — the folder is
##    never re-created
## O  the scene's map is SWITCHED (A → B): A's changes never show on B (editor + compose), they are parked and come
##    back when the scene uses A again

var failures := 0
var checks := 0
var ed: MapEditorView
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func _wall(x: float, id: String) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 100.0], [x, 900.0]]
	return w


func _md5(mid: String) -> String:
	return FileAccess.get_md5(Library.doc_path(mid))


func _has(kind: String, id: String) -> bool:
	return not ed.find(kind, id).is_empty()


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	_tmp = App.cache_dir("sceneedit_src")
	Store.ensure_dir(_tmp)
	# the map file: two levels, walls, two lights, an object, an id-less picture (old map)
	var doc := Model.map("Camp", 2000, 1500)
	doc["walls"] = [_wall(300, "w1"), _wall(600, "w2")]
	var l1 := Model.light()
	l1["id"] = "l1"
	l1["pos"] = [500.0, 500.0]
	var l2 := Model.light()
	l2["id"] = "l2"
	l2["pos"] = [900.0, 500.0]
	doc["lights"] = [l1, l2]
	var o1 := Model.map_object("tent")
	o1["id"] = "o1"
	o1["pos"] = [700.0, 700.0]
	var o2 := Model.map_object("barrel")
	o2["id"] = "o2"
	o2["pos"] = [1100.0, 700.0]
	doc["objects"] = [o1, o2]
	var img := Model.map_image("")
	img.erase("id")
	doc["images"] = [img]
	var up := MapLevels.add(doc, "Tower")
	up["id"] = "tower"
	(up["data"] as Dictionary)["walls"] = [_wall(1500, "tw1")]
	var item := Library.create_item("map", "Camp", {"doc": doc})
	var mid := str(item["id"])
	# base mode once: a painted terrain in the map file
	ed = MapEditorView.new()
	add_child(ed)
	await frames(3)
	check(ed.open_map(mid), "fixture: map opens")
	ed.set_tool("terrain")
	ed.tool.set("slot", 1)
	ed.tool.call("set_intensity", 1.0)
	ed.tool.call("paint_stroke", pv([[400, 400], [800, 400]]))
	ed.save_now(true)
	var base_png := ed.painted_path("terrain")
	check(FileAccess.file_exists(base_png), "fixture: the map file's terrain PNG")
	ed.close_map()
	# campaign / session / two scenes on the map
	var c := Campaigns.create_campaign("Raid")
	var se := Campaigns.create_session(str(c["id"]), "Night")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp after the raid")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sc2 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp before the raid")
	sc2["map_id"] = mid
	Campaigns.save_scene(sc2)
	var sid := str(sc["id"])
	var sdir := Campaigns.scene_dir(sc)

	# ---------------------------------------------------------------- A
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.scene.active() and ed.scene.scene_id() == sid, "(A) scene mode through the view args")
	eq(ed.map_id, "", "(A) map_id is empty in scene mode (no library write path)")
	check(ed.scene.caption().contains("Camp after the raid") and ed.scene.caption().contains("Camp"), "(A) caption")
	var cap: Label = ed.find_child("SceneCaption", true, false)
	check(cap != null and cap.visible and cap.text == ed.scene.caption(), "(A) the top bar shows the caption")
	var base_btn: Button = ed.find_child("EditBase", true, false)
	check(base_btn != null and base_btn.visible, "(A) 'Edit the map itself' in the top bar")
	var raw: Dictionary = Store.read_json(Library.doc_path(mid), {})
	check((raw["images"] as Array).all(func(i: Dictionary) -> bool: return not str(i.get("id", "")).is_empty()), "(A) the id-less picture got an id in the map file")
	var h0 := _md5(mid)
	var png0 := FileAccess.get_md5(base_png)
	check(not FileAccess.file_exists(MapOverlay.path(sdir)), "(A) just opening writes no overlay")
	ed.save_now(true)
	check(not FileAccess.file_exists(MapOverlay.path(sdir)), "(A) saving without changes writes no overlay")
	ed.close_map()
	ed.open_scene(sid)
	eq(_md5(mid), h0, "(A) opening again stamps nothing")

	# ---------------------------------------------------------------- B
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1700, "w_scene")}])
	ed.edit("Move", [{"kind": "object", "id": "o1"}], func(it: Dictionary) -> void: it["pos"] = [750.0, 760.0])
	ed.remove_items("Delete", [{"kind": "light", "id": "l1"}])
	ed.save_now(true)
	check(not FileAccess.file_exists(sdir.path_join("map_terrain.png")), "(B) no stroke → the terrain is not copied")
	ed.set_tool("terrain")
	ed.tool.set("slot", 2)
	ed.tool.call("set_intensity", 1.0)
	ed.tool.call("paint_stroke", pv([[1200, 1200], [1600, 1200]]))
	ed.set_tool("select")
	ed.save_now(true)
	check(FileAccess.file_exists(MapOverlay.path(sdir)), "(B) map_overlay.json written")
	eq(_md5(mid), h0, "(B) the map file is unchanged (hash)")
	eq(FileAccess.get_md5(base_png), png0, "(B) the map's terrain PNG is unchanged")
	check(ed.painted_path("terrain").begins_with(sdir), "(B) the painted path is in the scene folder")
	check(FileAccess.file_exists(sdir.path_join("map_terrain.png")), "(B) the scene's terrain PNG exists")
	var ov := MapOverlay.load_file(sdir)
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get("main", {})
	eq(((lv.get("add", {}) as Dictionary).get("walls", []) as Array).size(), 1, "(B) overlay: one wall added")
	check(((lv.get("change", {}) as Dictionary).get("objects", {}) as Dictionary).has("o1"), "(B) overlay: o1 changed")
	eq((lv.get("remove", {}) as Dictionary).get("lights", []), ["l1"], "(B) overlay: l1 removed")
	eq(ov.get("rasters", {}), {"terrain:main": "map_terrain.png"}, "(B) overlay: the scene's terrain raster")
	eq(str(ov.get("base_id", "")), mid, "(B) overlay: base_id")
	eq(str(ov.get("base_sig", "")), h0, "(B) overlay: base_sig = the map file's MD5")

	# ---------------------------------------------------------------- C
	var v0 := ed.hist.ur.get_version()
	ed.undo()   # the stroke
	ed.undo()   # the light deletion
	check(_has("light", "l1"), "(C) undo brings the light back")
	check(not ((ed.scene.current().get("levels", {}) as Dictionary).get("main", {}) as Dictionary).has("remove"), "(C) the overlay follows the undo")
	ed.redo()
	check(not _has("light", "l1"), "(C) redo removes it again")
	ed.redo()
	eq(ed.hist.ur.get_version(), v0, "(C) undo / redo back to the same version")
	eq(ed.view.terrain.dominant_at(Vector2(1400, 1200)), 2, "(C) redo restores the stroke")

	# ---------------------------------------------------------------- D
	eq(ed.scene.origin("wall", "w_scene"), "scene", "(D) origin scene")
	eq(ed.scene.origin("object", "o1"), "changed", "(D) origin changed")
	eq(ed.scene.origin("wall", "w1"), "map", "(D) origin map")
	var src: EdOutlinerSource = (ed.get("_layers") as EdLayers).source
	var tree := src.tree()
	var removed_frame := _find(tree, "frame:scene_removed")
	check(not removed_frame.is_empty() and (removed_frame["children"] as Array).size() == 1, "(D) outliner: 'Removed in this scene' lists l1")
	var wnode := _find(tree, "wall:w_scene")
	check(wnode.is_empty() or str(wnode.get("origin", "")) == "scene", "(D) outliner: a scene wall row (when walls are listed) is marked new")
	var onode := _find(tree, "object:o1")
	check(not onode.is_empty() and str(onode.get("origin", "")) == "changed" and str(onode["label"]).contains(I18n.t(EdScene.ORIGIN_SHORT["changed"])), "(D) outliner badge on the changed object")
	ed.select([{"kind": "object", "id": "o1"}])
	var insp := EdInspector.new()
	insp.setup(ed)
	add_child(insp)
	await frames(1)
	insp.rebuild()
	check(insp.find_child("SceneOrigin", true, false) != null and insp.find_child("BackToMap", true, false) != null, "(D) inspector: origin row with 'Back to the map's version'")
	var vb := ed.hist.ur.get_version()
	check(ed.scene.restore("object", "o1"), "(D) restore the changed object")
	eq(ed.scene.origin("object", "o1"), "map", "(D) o1 is the map's version again")
	eq(ed.hist.ur.get_version(), vb + 1, "(D) one undo step")
	ed.undo()
	eq(ed.scene.origin("object", "o1"), "changed", "(D) undo → changed again")
	src.activate((removed_frame["children"] as Array)[0])   # double click on the removed row
	check(_has("light", "l1"), "(D) the removed light is back")
	eq(str((ed.arr("light")[0] as Dictionary)["id"]), "l1", "(D) at its place in the map's order")
	ed.undo()
	check(not _has("light", "l1"), "(D) undo removes it again")
	ed.clear_selection()
	insp.rebuild()
	check(insp.find_child("SceneCard", true, false) != null, "(D) inspector without selection: the scene card")
	insp.queue_free()

	# ---------------------------------------------------------------- E
	var n_levels := MapLevels.list(ed.doc).size()
	eq(ed.levels.add_level("X"), "", "(E) add level refused")
	eq(ed.levels.duplicate_level(), "", "(E) duplicate level refused")
	check(not ed.levels.delete_level("tower"), "(E) delete level refused")
	check(not ed.levels.move_level("tower", -1), "(E) reorder refused")
	eq(MapLevels.list(ed.doc).size(), n_levels, "(E) the level structure is unchanged")
	check(not ed.scene.lock_reason("levels").is_empty() and not ed.scene.lock_reason("size").is_empty(), "(E) reasons")
	var size0: Variant = (ed.doc["size"] as Array).duplicate()
	EdDialogs.apply_map_properties(ed, {"size": Vector2(4000, 4000), "name": "Renamed", "background": "#223344"})
	eq(ed.doc["size"], size0, "(E) the size is kept")
	eq(str(ed.doc["name"]), "Camp", "(E) the name is kept")
	eq(str(ed.doc["environment"]["background"]), "#223344", "(E) the background colour is a scene change")
	check(not ed.map_panel.size_from_background(), "(E) 'Map size from image' refused")
	var sec := ed.levels.build_section()
	add_child(sec)
	ed.levels._fill_section()
	check(sec.find_child("LevelsLocked", true, false) != null, "(E) the Levels section says why")
	sec.queue_free()
	ed.save_now(true)
	eq(_md5(mid), h0, "(E) still no map file write")
	# E2 (overlay-fix): the three size holes of the review
	var pic_e := Library.import_file(_png("fit-pic", 640, 480), {"category": "map_image"})
	await Library.wait_idle()
	var fit_img := Model.map_image(str(pic_e["id"]))
	fit_img["id"] = "fit_img"
	fit_img["pos"] = [300.0, 200.0]
	ed.add_items("Add map image", [{"kind": "image", "item": fit_img}])
	var w1_pts: Variant = (ed.find("wall", "w1")["points"] as Array).duplicate(true)
	var vfit := ed.hist.ur.get_version()
	(ed.get_tool("image") as EdTool).call("fit_map_to_image", "fit_img")
	eq(ed.doc["size"], size0, "(E2) 'Fit map to image' keeps the map size in a scene")
	eq(ed.find("image", "fit_img")["pos"], [300.0, 200.0], "(E2) 'Fit map to image' moves nothing")
	eq(ed.find("wall", "w1")["points"], w1_pts, "(E2) … not the walls either")
	eq(ed.hist.ur.get_version(), vfit, "(E2) no undo step")
	ed.select([{"kind": "image", "id": "fit_img"}])
	var insp2 := EdInspector.new()
	insp2.setup(ed)
	add_child(insp2)
	await frames(1)
	insp2.rebuild()
	var fb: Button = insp2.find_child("FitMapToImage", true, false)
	check(fb != null and fb.disabled and fb.tooltip_text == ed.scene.lock_reason("size"), "(E2) inspector: 'Fit map to image' greyed with the reason")
	insp2.queue_free()
	ed.set_tool("image")
	var fb2: Button = ed.find_child("FitMapToImage", true, false)
	check(fb2 != null and fb2.disabled, "(E2) image tool: 'Fit map to image' greyed")
	ed.set_tool("grid")
	var rs: CheckBox = ed.find_child("RescaleContent", true, false)
	check(rs != null and rs.disabled and not rs.button_pressed and rs.tooltip_text == ed.scene.lock_reason("size"), "(E2) grid: 'Scale content' greyed with the reason")
	var px0 := Store.f(ed.doc["grid"]["px"])
	(ed.tool as EdTool).call("set_cell_px", px0 * 0.5, true)
	eq(ed.doc["size"], size0, "(E2) 'Scale content' keeps the map size")
	eq(ed.find("wall", "w1")["points"], w1_pts, "(E2) 'Scale content' scales nothing")
	eq(Store.f(ed.doc["grid"]["px"]), px0, "(E2) the refused rescale changes no cell size")
	(ed.tool as EdTool).call("set_cell_px", px0 * 0.5, false)
	eq(Store.f(ed.doc["grid"]["px"]), px0 * 0.5, "(E2) the cell size alone is a scene change")
	eq(ed.doc["size"], size0, "(E2) … and keeps the size")
	ed.undo()
	ed.set_tool("select")
	ed.clear_selection()
	ed.remove_items("Remove map image", [{"kind": "image", "id": "fit_img"}])
	ed.save_now(true)
	eq(_md5(mid), h0, "(E2) still no map file write")

	# ---------------------------------------------------------------- I
	var n_before := ed.arr("wall").size()
	ed.levels.switch_level("tower")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1800, "tw_scene")}])
	ed.levels.switch_level("main")
	eq(ed.arr("wall").size(), n_before, "(I) back on main")
	ed.save_now(true)
	ov = MapOverlay.load_file(sdir)
	var tlv: Dictionary = (ov.get("levels", {}) as Dictionary).get("tower", {})
	eq(((tlv.get("add", {}) as Dictionary).get("walls", []) as Array).size(), 1, "(I) the tower's overlay entry has the wall")
	ed.levels.switch_level("tower")
	ed.save_now(true)
	check(MapOverlay.same(MapOverlay.load_file(sdir).get("levels"), ov.get("levels")), "(I) switching the level is no change")
	ed.levels.switch_level("main")

	# ---------------------------------------------------------------- F
	ed.close_map()
	check(ed.open_scene(sid), "(F) reopen")
	check(_has("wall", "w_scene") and not _has("light", "l1"), "(F) wall + removal reproduced")
	eq(ed.find("object", "o1")["pos"], [750.0, 760.0], "(F) moved object reproduced")
	ed.view.flush_updates()
	eq(ed.view.terrain.dominant_at(Vector2(1400, 1200)), 2, "(F) the scene's painting reproduced")
	eq(ed.view.terrain.dominant_at(Vector2(600, 400)), 1, "(F) the map's painting under it")
	eq(str(ed.doc["environment"]["background"]), "#223344", "(F) section change reproduced")
	ed.close_map()
	check(ed.open_scene(str(sc2["id"])), "(F/L) the other scene opens")
	check(not _has("wall", "w_scene") and _has("light", "l1"), "(F/L) the other scene shows the map file")
	ed.save_now(true)
	check(not FileAccess.file_exists(MapOverlay.path(Campaigns.scene_dir(sc2))), "(L) a scene without changes writes no overlay")
	ed.close_map()
	check(ed.open_map(mid), "(F) the map file opens")
	check(not _has("wall", "w_scene") and _has("light", "l1") and str(ed.doc["environment"]["background"]) != "#223344", "(F) the map file itself is unchanged")

	# ---------------------------------------------------------------- G
	# the map file is edited: w2 moved (scene did not touch it), o1 moved (scene did), o2 deleted after the scene changed it
	ed.close_map()
	ed.open_scene(sid)
	ed.edit("Move", [{"kind": "object", "id": "o2"}], func(it: Dictionary) -> void: it["rotation"] = 30.0)
	ed.save_now(true)
	ed.close_map()
	ed.open_map(mid)
	ed.edit("Move", [{"kind": "wall", "id": "w2"}], func(it: Dictionary) -> void: it["points"] = [[650.0, 100.0], [650.0, 900.0]])
	ed.edit("Move", [{"kind": "object", "id": "o1"}], func(it: Dictionary) -> void: it["pos"] = [10.0, 10.0])
	ed.remove_items("Delete", [{"kind": "object", "id": "o2"}])
	ed.save_now(true)
	var h1 := _md5(mid)
	ed.close_map()
	ed.open_scene(sid)
	eq(ed.find("wall", "w2")["points"], [[650.0, 100.0], [650.0, 900.0]], "(G) the map's edit reaches the scene")
	eq(ed.find("object", "o1")["pos"], [750.0, 760.0], "(G) the scene's own field wins")
	var ob: Control = ed.find_child("OrphanBanner", true, false)
	check(ed.scene.orphans.size() == 0 and ob != null and ob.visible, "(G) the dropped change is listed in the banner")
	check(ob != null and str((ed.get("_orphan_lbl") as Label).text).contains("1"), "(G) banner names the count")
	check(not ((MapOverlay.load_file(sdir).get("levels", {}) as Dictionary).get("main", {}).get("change", {}) as Dictionary).has("o2"), "(G) the orphan is dropped from the overlay")
	eq(_md5(mid), h1, "(G) still no map file write")
	ed.close_map()
	ed.open_scene(sid)
	check(not (ed.find_child("OrphanBanner", true, false) as Control).visible, "(G) listed once: not again on the next open")

	# ---------------------------------------------------------------- H
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1900, "w_quit")}])
	ed.save_sync()
	check(((MapOverlay.load_file(sdir)["levels"] as Dictionary)["main"]["add"]["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "w_quit"), "(H) save_sync writes the overlay")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1950, "w_auto")}])
	(ed.get("_autosave") as Timer).timeout.emit()
	await frames(1)
	check(((MapOverlay.load_file(sdir)["levels"] as Dictionary)["main"]["add"]["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "w_auto"), "(H) autosave writes the overlay")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1960, "w_free")}])
	ed.notification(Control.NOTIFICATION_WM_CLOSE_REQUEST)
	check(((MapOverlay.load_file(sdir)["levels"] as Dictionary)["main"]["add"]["walls"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "w_free"), "(H) the quit save writes the overlay")
	eq(_md5(mid), h1, "(H) no map file write on any save path")

	# ---------------------------------------------------------------- K
	var pending := ed.scene.scenes_using(mid).size()
	eq(pending, 2, "(K) two scenes use the map")
	ed.scene.edit_base()   # headless: no question
	check(not ed.scene.active() and ed.map_id == mid, "(K) 'Edit the map itself' switches to the map file")
	var btns := EdScene.scene_map_buttons(self, sc)
	add_child(btns)
	var own: Button = btns.find_child("EditForScene", true, false)
	var bb: Button = btns.find_child("EditBase", true, false)
	check(own != null and bb != null and bb.text.contains("2"), "(K) scene page buttons (%s)" % (bb.text if bb != null else ""))
	btns.queue_free()

	# ---------------------------------------------------------------- J
	ed.close_map()
	var pic := Library.import_file(_png("raid-camp", 800, 600), {"category": "map_image"})
	var sc3 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Picture scene")
	sc3["map_id"] = str(pic["id"])
	Campaigns.save_scene(sc3)
	Store.write_json(Campaigns.scene_dir(sc3).path_join("state.json"), {"map_id": str(pic["id"]), "map": {"tokens": []}, "picture_hold": {"x": 1}}, false)
	var maps0 := Library.query_ids({"kind": "map"}).size()
	ed.open_scene(str(sc3["id"]))
	await frames(2)
	var sc3b := Campaigns.find_scene(str(sc3["id"]))
	var nmid := str(sc3b.get("map_id", ""))
	eq(str(Library.get_item(nmid).get("kind", "")), "map", "(J) the scene now uses a map FILE")
	eq(Library.query_ids({"kind": "map"}).size(), maps0 + 1, "(J) exactly one map file created")
	check(ed.scene.active() and ed.scene.base_id == nmid, "(J) the scene editor opened on it")
	var st3: Dictionary = Store.read_json(Campaigns.scene_dir(sc3).path_join("state.json"), {})
	eq(str(st3.get("map_id", "")), nmid, "(J) the saved play state follows the new map")
	check(not st3.has("picture_hold"), "(J) the picture hold is dropped")
	eq(str(MapProps.background(ed.doc).get("asset_id", "")), str(pic["id"]), "(J) the picture is the map's background")
	ed.close_map()

	# ---------------------------------------------------------------- E2 (first picture on an empty map)
	var empty_item := Library.create_item("map", "Empty", {"doc": Model.map("Empty", 3000, 2000)})
	var sc_e := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Empty scene")
	sc_e["map_id"] = str(empty_item["id"])
	Campaigns.save_scene(sc_e)
	check(ed.open_scene(str(sc_e["id"])), "(E2) empty map scene opens")
	ed.set_tool("image")
	ed.tool.call("accept_asset", Library.get_item(str(pic["id"])))
	var first_id := str(ed.tool.call("place_at", Vector2(100, 100)))
	eq(ed.doc["size"], [3000.0, 2000.0], "(E2) the image tool's first picture keeps the map size in a scene")
	check(not first_id.is_empty() and _has("image", first_id), "(E2) … and is placed")
	ed.set_tool("select")
	ed.close_map()

	# ---------------------------------------------------------------- M (moved while open)
	var se2 := Campaigns.create_session(str(c["id"]), "Next night")
	var sc_m := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Movable")
	sc_m["map_id"] = mid
	Campaigns.save_scene(sc_m)
	check(ed.open_scene(str(sc_m["id"])), "(M) open")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1710, "m_a")}])
	ed.set_tool("terrain")
	ed.tool.set("slot", 2)
	ed.tool.call("set_intensity", 1.0)
	ed.tool.call("paint_stroke", pv([[1200, 300], [1600, 300]]))
	ed.set_tool("select")
	ed.save_now(true)
	var old_dir := Campaigns.scene_dir(sc_m)
	check(FileAccess.file_exists(old_dir.path_join("map_terrain.png")), "(M) painted before the move")
	Campaigns.move_scene(Campaigns.find_scene(str(sc_m["id"])), str(se2["id"]))
	var new_dir := Campaigns.scene_dir(Campaigns.find_scene(str(sc_m["id"])))
	check(ed.scene.active(), "(M) still in scene mode after the move")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1720, "m_b")}])
	ed.set_tool("terrain")
	ed.tool.call("paint_stroke", pv([[1200, 1000], [1600, 1000]]))
	ed.set_tool("select")
	ed.save_now(true)
	var mov := JSON.stringify(MapOverlay.load_file(new_dir))
	check(mov.contains("m_a") and mov.contains("m_b"), "(M) both edits are in the NEW folder's overlay")
	check(not DirAccess.dir_exists_absolute(old_dir), "(M) the old folder is not re-created")
	check(ed.painted_path("terrain").begins_with(new_dir), "(M) the painted mask is saved in the new folder")
	eq((MapOverlay.load_file(new_dir).get("rasters", {}) as Dictionary).get("terrain:main", ""), "map_terrain.png", "(M) the raster is the new folder's (no stale file patch)")
	var msec: Dictionary = ((MapOverlay.load_file(new_dir).get("sections", {}) as Dictionary).get("main", {}) as Dictionary).get("terrain", {})
	check(not msec.has("file"), "(M) no file patch into the old folder (%s)" % str(msec))
	eq(_md5(mid), h1, "(M) no map file write")
	ed.close_map()
	check(ed.open_scene(str(sc_m["id"])), "(M) reopen")
	check(_has("wall", "m_a") and _has("wall", "m_b"), "(M) both walls reproduced")
	ed.view.flush_updates()
	eq(ed.view.terrain.dominant_at(Vector2(1400, 300)), 2, "(M) the stroke before the move reproduced")
	eq(ed.view.terrain.dominant_at(Vector2(1400, 1000)), 2, "(M) the stroke after the move reproduced")
	ed.close_map()

	# ---------------------------------------------------------------- N (deleted while open)
	var sc_d := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Doomed")
	sc_d["map_id"] = mid
	Campaigns.save_scene(sc_d)
	var ddir := Campaigns.scene_dir(sc_d)
	check(ed.open_scene(str(sc_d["id"])), "(N) open")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1730, "d_a")}])
	Campaigns.delete_scene(Campaigns.find_scene(str(sc_d["id"])))
	check(not ed.scene.active() and not ed.has_map(), "(N) the editor left the deleted scene")
	ed.save_now(true)
	ed.save_sync()
	check(not DirAccess.dir_exists_absolute(ddir), "(N) its folder is not re-created")
	# without the signal (e.g. a path that does not tell the editor): the save refuses
	var sc_d2 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Doomed 2")
	sc_d2["map_id"] = mid
	Campaigns.save_scene(sc_d2)
	var ddir2 := Campaigns.scene_dir(sc_d2)
	check(ed.open_scene(str(sc_d2["id"])), "(N) open the second")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1740, "d_b")}])
	Campaigns.set_block_signals(true)
	Campaigns.delete_scene(Campaigns.find_scene(str(sc_d2["id"])))
	Campaigns.set_block_signals(false)
	check(not ed.scene.write(), "(N) EdScene.write refuses")
	eq(ed.scene.painted_base("terrain"), "", "(N) no painted path")
	eq(ed.scene.fog_path(), "", "(N) no fog path")
	ed.save_now(true)
	check(not DirAccess.dir_exists_absolute(ddir2), "(N) the save does not re-create the folder")
	check(not ed.scene.active(), "(N) … and leaves scene mode")
	eq(_md5(mid), h1, "(N) no map file write")

	# ---------------------------------------------------------------- O (the scene's map is switched)
	var ma := Model.map("A", 1600, 1200)
	ma["walls"] = [_wall(100, "a_w")]
	var mid_a := str(Library.create_item("map", "Map A", {"doc": ma})["id"])
	var mid_b := str(Library.create_item("map", "Map B", {"doc": Model.map("B", 1600, 1200)})["id"])
	var sc_s := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Switcher")
	sc_s["map_id"] = mid_a
	Campaigns.save_scene(sc_s)
	var s_dir := Campaigns.scene_dir(sc_s)
	check(ed.open_scene(str(sc_s["id"])), "(O) open on A")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(400, "only_on_a")}])
	EdDialogs.apply_map_properties(ed, {"background": "#ff0000"})
	ed.set_tool("terrain")
	ed.tool.set("slot", 1)
	ed.tool.call("set_intensity", 1.0)
	ed.tool.call("paint_stroke", pv([[200, 200], [600, 200]]))
	ed.set_tool("select")
	ed.save_now(true)
	ed.close_map()
	var bg_b := str(Model.map("B")["environment"]["background"])
	var sc_s2 := Campaigns.find_scene(str(sc_s["id"]))
	sc_s2["map_id"] = mid_b
	Campaigns.save_scene(sc_s2)
	var c_b := MapOverlay.compose(Library.load_doc(mid_b), s_dir, mid_b)
	eq((c_b["doc"] as Dictionary)["walls"], [], "(O) compose (Play's entry point): A's wall not on B")
	check(ed.open_scene(str(sc_s["id"])), "(O) open on B")
	check(not _has("wall", "only_on_a"), "(O) A's scene wall does not appear on B")
	eq(str(ed.doc["environment"]["background"]), bg_b, "(O) A's background does not appear on B")
	ed.view.flush_updates()
	check(ed.view.terrain.dominant_at(Vector2(400, 200)) != 1, "(O) A's painting does not appear on B")
	check(FileAccess.file_exists(MapOverlay.path(MapOverlay.park_dir(s_dir, mid_a))), "(O) A's changes are parked")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(500, "only_on_b")}])
	ed.save_now(true)
	eq(MapOverlay.base_of(s_dir), mid_b, "(O) the scene folder's overlay is B's now")
	ed.close_map()
	sc_s2["map_id"] = mid_a
	Campaigns.save_scene(sc_s2)
	check(ed.open_scene(str(sc_s["id"])), "(O) back on A")
	check(_has("wall", "only_on_a") and not _has("wall", "only_on_b"), "(O) A's changes are back, B's are not")
	eq(str(ed.doc["environment"]["background"]), "#ff0000", "(O) A's background is back")
	ed.view.flush_updates()
	eq(ed.view.terrain.dominant_at(Vector2(400, 200)), 1, "(O) A's painting is back")
	ed.close_map()
	ed.queue_free()
	await frames(2)
	print("sceneedit_test: %d checks, %d failures" % [checks, failures])


func _png(name: String, w: int, h: int) -> String:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(Color(0.3, 0.35, 0.25))
	var p := _tmp.path_join(name + ".png")
	im.save_png(p)
	return p


func _all(nodes: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for n: Variant in nodes:
		if n is Dictionary:
			out.append(n)
			out.append_array(_all((n as Dictionary).get("children", [])))
	return out


func _find(nodes: Array, key: String) -> Dictionary:
	for n in _all(nodes):
		if str(n.get("key", "")) == key:
			return n
	return {}
