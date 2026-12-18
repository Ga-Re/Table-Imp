extends Node
## The SCENE EDITOR's overlay plumbing (EdScene in SceneEditorView, package P3; wave 12 built it as the map editor's
## scene mode) — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sceneedit_test.gd
## Package P3 ported this test from MapEditorView's scene mode to SceneEditorView and the STATES-ONLY rule (SceneRules):
## a scene adds its own figures / assets / areas / note pins and changes map items only as states. Assertions that
## edited the map's structure in a scene (adding walls, moving / deleting map items, painting terrain, "Fit map to image",
## the grid's "Scale content", the outliner's "Removed in this scene") now check that those edits are REFUSED or not
## saved; see the package note P3.md for the list.
## A  open a scene (args {scene_id}) → map_id "", top bar: breadcrumb + map chip + "Edit the map ↗"; id-less map items are
##    stamped ONCE (the only map file write); no overlay is written by just opening; the map editor redirects {scene_id}
## B  edits: a scene light added, a map light switched off (state), a map object moved (reverted: fixed), a map light
##    deleted (refused), a wall added (refused) → the overlay holds only add.lights + the light's `enabled`; the map file
##    and its terrain PNG are unchanged; no raster
## C  undo / redo are the normal editor steps; the overlay follows them
## D  origin (map / scene / changed), "Back to the map's version" (restore, one undo step), "Like in the map"
##    (reset_item_state), the state card of the Select panel for a map item
## E  N3: levels / size / name locked; document sections other than environment / fog refused (grid, terrain)
## F  reopen reproduces the scene; another scene of the same map and the map file itself are unchanged
## G  N2: a later edit of the map file reaches the scene except state fields the scene changed; a change of a map item
##    deleted from the map file is dropped and listed ONCE (banner)
## H  the other save paths: save_sync (quit), autosave, the close request — all write the overlay, never the map file
## I  levels: an addition on another level lands in that level's overlay entry; switching levels is no change
## J  N5: a picture scene gets ONE map file first, the scene switches to it, then the scene editor opens on it
## K  the scene page's buttons (EdScene.scene_map_buttons): "Set up scene" + "Edit the map ↗" (N scenes in its tooltip);
##    "Edit the map ↗" from the scene editor saves and navigates to the map editor on the map file
## L  old scenes: a scene without overlay opens the map file unchanged and writes nothing
## M  a scene MOVED to another session while open: later saves land in its new folder, the old one is not re-created
## N  a scene DELETED while open: the editor leaves it / refuses the save — the folder is never re-created
## O  the scene's map is SWITCHED (A → B): A's changes never show on B, they are parked and come back with A
## P  a legacy overlay (structure changes of the wave-12 scene mode): opened as it is, the next save keeps only what the
##    states-only rule allows (and says so once)

var failures := 0
var checks := 0
var ed: SceneEditorView
var _tmp := ""
var _navs: Array = []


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


func _light(id: String, x: float) -> Dictionary:
	var l := Model.light()
	l["id"] = id
	l["pos"] = [x, 300.0]
	return l


func _md5(mid: String) -> String:
	return FileAccess.get_md5(Library.doc_path(mid))


func _has(kind: String, id: String) -> bool:
	return not ed.find(kind, id).is_empty()


func _lv(sdir: String, lid: String = "main") -> Dictionary:
	return (MapOverlay.load_file(sdir).get("levels", {}) as Dictionary).get(lid, {})


func _on_nav(id: String, args: Dictionary) -> void:
	_navs.append([id, args])


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	App.navigate_requested.connect(_on_nav)
	_tmp = App.cache_dir("sceneedit_src")
	Store.ensure_dir(_tmp)
	# the map file: two levels, walls (one a door), two lights, objects, an id-less picture (old map)
	var doc := Model.map("Camp", 2000, 1500)
	var door := _wall(600, "w2")
	door["door"] = Model.DOOR_DOOR
	doc["walls"] = [_wall(300, "w1"), door]
	doc["lights"] = [_light("l1", 500.0), _light("l2", 900.0)]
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
	# the map editor paints a terrain into the map file (a scene never paints)
	var med := MapEditorView.new()
	add_child(med)
	await frames(3)
	check(med.open_map(mid), "fixture: map opens in the map editor")
	med.set_tool("terrain")
	med.tool.set("slot", 1)
	med.tool.call("set_intensity", 1.0)
	med.tool.call("paint_stroke", pv([[400, 400], [800, 400]]))
	med.save_now(true)
	var base_png := med.painted_path("terrain")
	check(FileAccess.file_exists(base_png), "fixture: the map file's terrain PNG")
	med.close_map()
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
	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)

	# ---------------------------------------------------------------- A
	_navs.clear()
	med.open({"scene_id": sid})
	check(_navs.size() == 1 and str(_navs[0][0]) == "scene_editor" and str((_navs[0][1] as Dictionary).get("scene_id", "")) == sid, "(A) the map editor redirects {scene_id} to the scene editor (%s)" % str(_navs))
	check(not med.scene.active() and not med.open_scene(sid), "(A) the map editor never enters a scene itself")
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.scene.active() and ed.scene.scene_id() == sid, "(A) the scene editor has the scene through the view args")
	eq(ed.map_id, "", "(A) map_id is empty (no library write path)")
	var crumb: Label = ed.find_child("Breadcrumb", true, false)
	check(crumb != null and crumb.text.contains("Camp after the raid") and crumb.text.contains("Raid"), "(A) breadcrumb campaign › session › scene")
	var chip: Label = ed.find_child("MapChipLabel", true, false)
	check(chip != null and chip.text.contains("Camp"), "(A) the map chip names the map")
	var edit_map: Button = ed.find_child("EditMap", true, false)
	check(edit_map != null and edit_map.visible, "(A) 'Edit the map ↗' in the top bar")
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
	var sl := _light("l_scene", 1300.0)
	ed.add_items("Add light", [{"kind": "light", "item": sl}])
	check(_has("light", "l_scene"), "(B) a scene light is added")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(1700, "w_scene")}])
	check(not _has("wall", "w_scene"), "(B) a wall is refused (the map's structure)")
	check(ed.set_item_state("light", "l1", "enabled", false), "(B) the map light is switched off for the start")
	ed.edit("Move", [{"kind": "object", "id": "o1"}], func(it: Dictionary) -> void: it["pos"] = [750.0, 760.0])
	eq(ed.find("object", "o1")["pos"], [700.0, 700.0], "(B) moving a map object is reverted (fixed)")
	ed.remove_items("Delete", [{"kind": "light", "id": "l2"}])
	check(_has("light", "l2"), "(B) deleting a map light is refused")
	ed.select([{"kind": "object", "id": "o1"}])
	check(not ed.begin_move(Vector2(700, 700)), "(B) the select tool cannot drag a map item")
	ed.clear_selection()
	ed.save_now(true)
	check(FileAccess.file_exists(MapOverlay.path(sdir)), "(B) map_overlay.json written")
	eq(_md5(mid), h0, "(B) the map file is unchanged (hash)")
	eq(FileAccess.get_md5(base_png), png0, "(B) the map's terrain PNG is unchanged")
	check(not FileAccess.file_exists(sdir.path_join("map_terrain.png")), "(B) no painted mask in the scene folder")
	var ov := MapOverlay.load_file(sdir)
	var lv := _lv(sdir)
	eq(((lv.get("add", {}) as Dictionary).get("lights", []) as Array).size(), 1, "(B) overlay: one light added")
	check(not (lv.get("add", {}) as Dictionary).has("walls"), "(B) overlay: no walls")
	eq(((lv.get("change", {}) as Dictionary).get("lights", {}) as Dictionary).get("l1", {}), {"enabled": false}, "(B) overlay: only l1's state")
	check(not (lv.get("change", {}) as Dictionary).has("objects"), "(B) overlay: the map object is not changed")
	check(not lv.has("remove"), "(B) overlay: nothing removed")
	check(not ov.has("rasters"), "(B) overlay: no rasters")
	check(SceneRules.is_clean(ov), "(B) the overlay obeys SceneRules")
	eq(str(ov.get("base_id", "")), mid, "(B) overlay: base_id")
	eq(str(ov.get("base_sig", "")), h0, "(B) overlay: base_sig = the map file's MD5")

	# ---------------------------------------------------------------- C
	var v0 := ed.hist.ur.get_version()
	ed.undo()   # the light state
	check(bool(ed.find("light", "l1").get("enabled", true)), "(C) undo switches the light on again")
	check(not ((ed.scene.current().get("levels", {}) as Dictionary).get("main", {}) as Dictionary).has("change"), "(C) the overlay follows the undo")
	ed.undo()   # the scene light
	check(not _has("light", "l_scene"), "(C) undo removes the scene light")
	ed.redo()
	ed.redo()
	eq(ed.hist.ur.get_version(), v0, "(C) undo / redo back to the same version")
	check(_has("light", "l_scene") and not bool(ed.find("light", "l1").get("enabled", true)), "(C) redo restores both")

	# ---------------------------------------------------------------- D
	eq(ed.scene.origin("light", "l_scene"), "scene", "(D) origin scene")
	eq(ed.scene.origin("light", "l1"), "changed", "(D) origin changed")
	eq(ed.scene.origin("wall", "w1"), "map", "(D) origin map")
	ed.set_tool("select")
	ed.select([{"kind": "light", "id": "l1"}])
	await frames(2)
	check(ed.panel.find_child("FromMapBadge", true, false) != null, "(D) the Select panel shows the state card of a map light")
	var like: Button = ed.panel.find_child("LikeInMap", true, false)
	check(like != null and not like.disabled, "(D) 'Like in the map' is offered for a changed map item")
	var vb := ed.hist.ur.get_version()
	check(ed.scene.restore("light", "l1"), "(D) restore the changed light")
	eq(ed.scene.origin("light", "l1"), "map", "(D) l1 is the map's version again")
	eq(ed.hist.ur.get_version(), vb + 1, "(D) one undo step")
	ed.undo()
	eq(ed.scene.origin("light", "l1"), "changed", "(D) undo → changed again")
	check(ed.reset_item_state("light", "l1"), "(D) 'Like in the map' resets the state")
	eq(ed.scene.origin("light", "l1"), "map", "(D) … to the map's")
	ed.undo()
	eq(ed.scene.origin("light", "l1"), "changed", "(D) undo → changed again")
	ed.clear_selection()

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
	eq(str(ed.doc["environment"]["background"]), "#223344", "(E) the background colour is a scene change (environment)")
	var px0 := Store.f(ed.doc["grid"]["px"])
	ed.edit_section("Grid", "grid", func() -> void: ed.doc["grid"]["px"] = px0 * 0.5)
	eq(Store.f(ed.doc["grid"]["px"]), px0, "(E) the grid belongs to the map (refused)")
	var env_v := ed.hist.ur.get_version()
	ed.edit_section("Darkness", "environment", func() -> void: ed.doc["environment"]["darkness"] = 0.6)
	eq(ed.hist.ur.get_version(), env_v + 1, "(E) the environment is a scene change (one step)")
	ed.save_now(true)
	eq(_md5(mid), h0, "(E) still no map file write")
	var sec: Dictionary = ((MapOverlay.load_file(sdir).get("sections", {}) as Dictionary).get("main", {}) as Dictionary)
	check(sec.has("environment") and not sec.has("grid"), "(E) the overlay has the environment, never the grid (%s)" % str(sec.keys()))

	# ---------------------------------------------------------------- I
	var n_before := ed.arr("light").size()
	ed.levels.switch_level("tower")
	ed.add_items("Add light", [{"kind": "light", "item": _light("tl_scene", 200.0)}])
	ed.levels.switch_level("main")
	eq(ed.arr("light").size(), n_before, "(I) back on main")
	ed.save_now(true)
	var tlv := _lv(sdir, "tower")
	eq(((tlv.get("add", {}) as Dictionary).get("lights", []) as Array).size(), 1, "(I) the tower's overlay entry has the light")
	var levels_before: Variant = MapOverlay.load_file(sdir).get("levels")
	ed.levels.switch_level("tower")
	ed.save_now(true)
	check(MapOverlay.same(MapOverlay.load_file(sdir).get("levels"), levels_before), "(I) switching the level is no change")
	ed.levels.switch_level("main")

	# ---------------------------------------------------------------- F
	ed.close_map()
	check(ed.open_scene(sid), "(F) reopen")
	check(_has("light", "l_scene") and not bool(ed.find("light", "l1").get("enabled", true)), "(F) scene light + state reproduced")
	eq(str(ed.doc["environment"]["background"]), "#223344", "(F) section change reproduced")
	ed.view.flush_updates()
	eq(ed.view.terrain.dominant_at(Vector2(600, 400)), 1, "(F) the map's painting under it")
	ed.close_map()
	check(ed.open_scene(str(sc2["id"])), "(F/L) the other scene opens")
	check(not _has("light", "l_scene") and bool(ed.find("light", "l1").get("enabled", true)), "(F/L) the other scene shows the map file")
	ed.save_now(true)
	check(not FileAccess.file_exists(MapOverlay.path(Campaigns.scene_dir(sc2))), "(L) a scene without changes writes no overlay")
	ed.close_map()
	check(med.open_map(mid), "(F) the map file opens in the map editor")
	check(med.find("light", "l_scene").is_empty() and bool(med.find("light", "l1").get("enabled", true)) and str(med.doc["environment"]["background"]) != "#223344", "(F) the map file itself is unchanged")

	# ---------------------------------------------------------------- G
	# the map file is edited: w1 moved (scene did not touch it), l1 off→ dim changed (scene changed only its state),
	# l2 deleted after the scene changed its state
	med.close_map()
	ed.open_scene(sid)
	ed.set_item_state("light", "l2", "enabled", false)
	ed.save_now(true)
	ed.close_map()
	med.open_map(mid)
	med.edit("Move", [{"kind": "wall", "id": "w1"}], func(it: Dictionary) -> void: it["points"] = [[350.0, 100.0], [350.0, 900.0]])
	med.edit("Dim", [{"kind": "light", "id": "l1"}], func(it: Dictionary) -> void: it["dim"] = 9.0)
	med.remove_items("Delete", [{"kind": "light", "id": "l2"}])
	med.save_now(true)
	var h1 := _md5(mid)
	med.close_map()
	ed.open_scene(sid)
	eq(ed.find("wall", "w1")["points"], [[350.0, 100.0], [350.0, 900.0]], "(G) the map's edit reaches the scene")
	eq(Store.f(ed.find("light", "l1").get("dim", 0)), 9.0, "(G) the map's light radius reaches the scene")
	check(not bool(ed.find("light", "l1").get("enabled", true)), "(G) the scene's own state wins")
	var ob: Control = ed.find_child("OrphanBanner", true, false)
	check(ed.scene.orphans.size() == 0 and ob != null and ob.visible, "(G) the dropped change is listed in the banner")
	check(not (_lv(sdir).get("change", {}) as Dictionary).get("lights", {}).has("l2"), "(G) the orphan is dropped from the overlay")
	eq(_md5(mid), h1, "(G) still no map file write")
	ed.close_map()
	ed.open_scene(sid)
	check(not (ed.find_child("OrphanBanner", true, false) as Control).visible, "(G) listed once: not again on the next open")

	# ---------------------------------------------------------------- H
	ed.add_items("Add light", [{"kind": "light", "item": _light("l_quit", 1400.0)}])
	ed.save_sync()
	check(((_lv(sdir)["add"] as Dictionary)["lights"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "l_quit"), "(H) save_sync writes the overlay")
	ed.add_items("Add light", [{"kind": "light", "item": _light("l_auto", 1450.0)}])
	(ed.get("_autosave") as Timer).timeout.emit()
	await frames(1)
	check(((_lv(sdir)["add"] as Dictionary)["lights"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "l_auto"), "(H) autosave writes the overlay")
	ed.add_items("Add light", [{"kind": "light", "item": _light("l_free", 1500.0)}])
	ed.notification(Control.NOTIFICATION_WM_CLOSE_REQUEST)
	check(((_lv(sdir)["add"] as Dictionary)["lights"] as Array).any(func(w: Dictionary) -> bool: return str(w["id"]) == "l_free"), "(H) the quit save writes the overlay")
	eq(_md5(mid), h1, "(H) no map file write on any save path")

	# ---------------------------------------------------------------- K
	eq(EdScene.scenes_using(mid).size(), 2, "(K) two scenes use the map")
	_navs.clear()
	ed.edit_map()   # headless: no question
	check(_navs.size() == 1 and str(_navs[0][0]) == "map_editor" and str((_navs[0][1] as Dictionary).get("map_id", "")) == mid, "(K) 'Edit the map ↗' opens the map editor on the map file (%s)" % str(_navs))
	check(ed.scene.active(), "(K) … and the scene stays open in the scene editor")
	var btns := EdScene.scene_map_buttons(self, sc)
	add_child(btns)
	var own: Button = btns.find_child("SetUpScene", true, false)
	var bb: Button = btns.find_child("EditBase", true, false)
	check(own != null and bb != null and bb.tooltip_text.contains("2"), "(K) scene page buttons (%s)" % (bb.tooltip_text if bb != null else ""))
	_navs.clear()
	own.pressed.emit()
	check(_navs.size() == 1 and str(_navs[0][0]) == "scene_editor", "(K) 'Set up scene' opens the scene editor")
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

	# ---------------------------------------------------------------- M (moved while open)
	var se2 := Campaigns.create_session(str(c["id"]), "Next night")
	var sc_m := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Movable")
	sc_m["map_id"] = mid
	Campaigns.save_scene(sc_m)
	check(ed.open_scene(str(sc_m["id"])), "(M) open")
	ed.add_items("Add light", [{"kind": "light", "item": _light("m_a", 1710.0)}])
	ed.save_now(true)
	var old_dir := Campaigns.scene_dir(sc_m)
	Campaigns.move_scene(Campaigns.find_scene(str(sc_m["id"])), str(se2["id"]))
	var new_dir := Campaigns.scene_dir(Campaigns.find_scene(str(sc_m["id"])))
	check(ed.scene.active(), "(M) still open after the move")
	ed.add_items("Add light", [{"kind": "light", "item": _light("m_b", 1720.0)}])
	ed.save_now(true)
	var mov := JSON.stringify(MapOverlay.load_file(new_dir))
	check(mov.contains("m_a") and mov.contains("m_b"), "(M) both edits are in the NEW folder's overlay")
	check(not DirAccess.dir_exists_absolute(old_dir), "(M) the old folder is not re-created")
	eq(_md5(mid), h1, "(M) no map file write")
	ed.close_map()
	check(ed.open_scene(str(sc_m["id"])), "(M) reopen")
	check(_has("light", "m_a") and _has("light", "m_b"), "(M) both lights reproduced")
	ed.close_map()

	# ---------------------------------------------------------------- N (deleted while open)
	var sc_d := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Doomed")
	sc_d["map_id"] = mid
	Campaigns.save_scene(sc_d)
	var ddir := Campaigns.scene_dir(sc_d)
	check(ed.open_scene(str(sc_d["id"])), "(N) open")
	ed.add_items("Add light", [{"kind": "light", "item": _light("d_a", 1730.0)}])
	Campaigns.delete_scene(Campaigns.find_scene(str(sc_d["id"])))
	check(not ed.scene.active() and not ed.has_map(), "(N) the editor left the deleted scene")
	ed.save_now(true)
	ed.save_sync()
	check(not DirAccess.dir_exists_absolute(ddir), "(N) its folder is not re-created")
	var sc_d2 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Doomed 2")
	sc_d2["map_id"] = mid
	Campaigns.save_scene(sc_d2)
	var ddir2 := Campaigns.scene_dir(sc_d2)
	check(ed.open_scene(str(sc_d2["id"])), "(N) open the second")
	ed.add_items("Add light", [{"kind": "light", "item": _light("d_b", 1740.0)}])
	Campaigns.set_block_signals(true)
	Campaigns.delete_scene(Campaigns.find_scene(str(sc_d2["id"])))
	Campaigns.set_block_signals(false)
	check(not ed.scene.write(), "(N) EdScene.write refuses")
	eq(ed.scene.fog_path(), "", "(N) no fog path")
	ed.save_now(true)
	check(not DirAccess.dir_exists_absolute(ddir2), "(N) the save does not re-create the folder")
	check(not ed.scene.active(), "(N) … and leaves the scene")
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
	ed.add_items("Add light", [{"kind": "light", "item": _light("only_on_a", 400.0)}])
	EdDialogs.apply_map_properties(ed, {"background": "#ff0000"})
	ed.save_now(true)
	ed.close_map()
	var bg_b := str(Model.map("B")["environment"]["background"])
	var sc_s2 := Campaigns.find_scene(str(sc_s["id"]))
	sc_s2["map_id"] = mid_b
	Campaigns.save_scene(sc_s2)
	var c_b := MapOverlay.compose(Library.load_doc(mid_b), s_dir, mid_b)
	eq((c_b["doc"] as Dictionary)["lights"], [], "(O) compose (Play's entry point): A's light not on B")
	check(ed.open_scene(str(sc_s["id"])), "(O) open on B")
	check(not _has("light", "only_on_a"), "(O) A's scene light does not appear on B")
	eq(str(ed.doc["environment"]["background"]), bg_b, "(O) A's background does not appear on B")
	check(FileAccess.file_exists(MapOverlay.path(MapOverlay.park_dir(s_dir, mid_a))), "(O) A's changes are parked")
	ed.add_items("Add light", [{"kind": "light", "item": _light("only_on_b", 500.0)}])
	ed.save_now(true)
	eq(MapOverlay.base_of(s_dir), mid_b, "(O) the scene folder's overlay is B's now")
	ed.close_map()
	sc_s2["map_id"] = mid_a
	Campaigns.save_scene(sc_s2)
	check(ed.open_scene(str(sc_s["id"])), "(O) back on A")
	check(_has("light", "only_on_a") and not _has("light", "only_on_b"), "(O) A's changes are back, B's are not")
	eq(str(ed.doc["environment"]["background"]), "#ff0000", "(O) A's background is back")
	ed.close_map()

	# ---------------------------------------------------------------- P (legacy overlay of the wave-12 scene mode)
	var sc_p := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Legacy")
	sc_p["map_id"] = mid
	Campaigns.save_scene(sc_p)
	var pdir := Campaigns.scene_dir(sc_p)
	var legacy := MapOverlay.diff(MapOverlay.normalize(Library.load_doc(mid)), _legacy_doc(mid), {"scene_dir": pdir, "base_id": mid, "base_sig": h1})
	MapOverlay.save_file(pdir, legacy)
	check(not SceneRules.is_clean(MapOverlay.load_file(pdir)), "(P) fixture: the legacy overlay holds structure changes")
	check(ed.open_scene(str(sc_p["id"])), "(P) the legacy scene opens")
	ed.add_items("Add light", [{"kind": "light", "item": _light("p_light", 800.0)}])
	ed.save_now(true)
	var pov := MapOverlay.load_file(pdir)
	check(SceneRules.is_clean(pov), "(P) the first save keeps only what a scene may change")
	check(JSON.stringify(pov).contains("p_light") and not JSON.stringify(pov).contains("legacy_wall"), "(P) the scene light stays, the legacy wall goes")
	check(int((ed.scene as SeSceneState).last_dropped.get("total", 0)) > 0, "(P) the dropped count is known (said once)")
	eq(_md5(mid), h1, "(P) no map file write")
	ed.close_map()
	ed.queue_free()
	med.queue_free()
	await frames(2)
	print("sceneedit_test: %d checks, %d failures" % [checks, failures])


## The map composed + a wall and a moved object (what the wave-12 scene mode could save).
func _legacy_doc(mid: String) -> Dictionary:
	var d := MapOverlay.normalize(Library.load_doc(mid)).duplicate(true)
	(d["walls"] as Array).append(_wall(1800, "legacy_wall"))
	for o: Dictionary in d["objects"]:
		if str(o["id"]) == "o1":
			o["pos"] = [10.0, 20.0]
	return d


func _png(name: String, w: int, h: int) -> String:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(Color(0.3, 0.35, 0.25))
	var p := _tmp.path_join(name + ".png")
	im.save_png(p)
	return p
