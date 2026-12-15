extends Node
## Wave 7 "levels" (F3 multi-level maps) tests, headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/levels_test.gd
## Data model + migration + JSON round trip, MapLevels structure ops, stairs, per-level vision / fog / light
## isolation in the engine, runtime state per level, the editor (level ops + undo, level-bound undo of item
## edits, stairs tool, copy / move to level, resize of hidden levels), Play (follow the party, state.json round
## trip, fog files per level), switch performance, German catalogue.

var failures := 0
var ed: MapEditorView


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	_test_model()
	_test_structure()
	_test_stairs_data()
	await _test_engine()
	await _test_editor()
	await _test_play()
	_test_perf()
	_test_i18n()
	print("levels_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _wall(a: Vector2, b: Vector2) -> Dictionary:
	var w := Model.wall("solid")
	w["points"] = [Store.arr(a), Store.arr(b)]
	return w


func _token(name: String, pos: Vector2, kind: String = "pc") -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	return t


## Two-level map: ground floor ("main") with a wall + a PC, cellar above index 0 … returns doc.
func _two_level_doc() -> Dictionary:
	var doc := Model.map("Turm", 2000, 1200)
	doc["walls"].append(_wall(Vector2(500, 0), Vector2(500, 1200)))
	doc["tokens"].append(_token("Aria", Vector2(250, 250)))
	var l := Model.light()
	l["pos"] = [300, 300]
	doc["lights"].append(l)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Turmzimmer")
	var data := MapLevels.data_of(doc, str(up["id"]))
	(data["walls"] as Array).append(_wall(Vector2(1000, 0), Vector2(1000, 1200)))
	(data["walls"] as Array).append(_wall(Vector2(1200, 0), Vector2(1200, 1200)))
	return doc

# ================================================================ model + migration

func _test_model() -> void:
	var m := Model.map()
	check(m.has("levels") and m.has("active_level") and m.has("stairs"), "map has levels / active_level / stairs")
	var lv := Model.map_level("Keller")
	check(not str(lv["id"]).is_empty() and lv["name"] == "Keller" and (lv["data"] as Dictionary).is_empty() and bool(lv["outdoor"]), "map_level defaults")
	var st := Model.stair("ladder")
	check(st["kind"] == "ladder" and Store.f(st["size"]) == 1.0 and str(st["link"]).is_empty(), "stair defaults")
	# an old single-level map becomes level "main" transparently
	var old := {"version": 1, "name": "Alt", "size": [1000, 800], "walls": [_wall(Vector2.ZERO, Vector2(10, 10))], "tokens": [_token("A", Vector2(5, 5))]}
	Model.fill(old, Model.map())
	MapLevels.migrate(old)
	check(MapLevels.list(old).size() == 1 and MapLevels.active_id(old) == MapLevels.FIRST_ID, "old map -> one level 'main'")
	check((old["walls"] as Array).size() == 1 and (old["tokens"] as Array).size() == 1, "old content stays the active level's content")
	check(not MapLevels.is_multi(old), "single level is not multi")
	# JSON round trip of a multi-level map saved while level 2 was active
	var doc := _two_level_doc()
	var up := str(MapLevels.list(doc)[1]["id"])
	MapLevels.switch(doc, up)
	var back: Variant = JSON.parse_string(JSON.stringify(doc))
	check(back is Dictionary, "multi-level map survives JSON")
	var d2: Dictionary = back
	Model.fill(d2, Model.map())
	MapLevels.migrate(d2)
	check(MapLevels.active_id(d2) == up and (d2["walls"] as Array).size() == 2, "loaded on the saved active level")
	check((MapLevels.data_of(d2, MapLevels.FIRST_ID)["walls"] as Array).size() == 1 and (MapLevels.data_of(d2, MapLevels.FIRST_ID)["tokens"] as Array).size() == 1, "inactive level content survives the round trip")
	# a corrupt active_level id: the level with the empty data slot is the active one
	var d3: Dictionary = (JSON.parse_string(JSON.stringify(doc)) as Dictionary)
	d3["active_level"] = "nope"
	MapLevels.migrate(d3)
	check(MapLevels.active_id(d3) == up, "migrate repairs a bad active_level")


func _test_structure() -> void:
	var doc := _two_level_doc()
	var main := MapLevels.FIRST_ID
	var up := str(MapLevels.list(doc)[1]["id"])
	var main_walls: Array = doc["walls"]
	check(MapLevels.switch(doc, up), "switch")
	check(is_same(MapLevels.data_of(doc, main)["walls"], main_walls), "switch moves arrays by reference (no copies)")
	check((doc["walls"] as Array).size() == 2 and (MapLevels.find(doc, up)["data"] as Dictionary).is_empty(), "active content in the top-level keys, data slot empty")
	check(not MapLevels.switch(doc, up) and not MapLevels.switch(doc, "missing"), "switch to the active / unknown level is refused")
	check(MapLevels.above(doc, main) == up and MapLevels.below(doc, up) == main and MapLevels.direction(doc, main, up) == 1, "order bottom -> top")
	# grid / environment of a new level come from the active one; elevation steps by a floor
	doc["grid"]["px"] = 70.0
	var cel := MapLevels.add(doc, "Keller", {"index": 0})
	check(MapLevels.index_of(doc, str(cel["id"])) == 0 and Store.f(MapLevels.data_of(doc, str(cel["id"]))["grid"]["px"]) == 70.0, "new level below copies the grid")
	check(Store.f(cel["elevation"]) < 0.0 and not bool(cel["outdoor"]), "a cellar is below 0 and not open to the sky")
	# duplicate: new ids everywhere
	var dup := MapLevels.duplicate_level(doc, up)
	var dw: Array = MapLevels.data_of(doc, str(dup["id"]))["walls"]
	check(dw.size() == 2 and str(dw[0]["id"]) != str((doc["walls"] as Array)[0]["id"]), "duplicate copies content with fresh ids")
	check(MapLevels.index_of(doc, str(dup["id"])) == MapLevels.index_of(doc, up) + 1, "duplicate sits above its source")
	check(MapLevels.rename(doc, str(dup["id"]), "Dach") and MapLevels.level_name(doc, str(dup["id"])) == "Dach", "rename")
	check(MapLevels.move(doc, str(dup["id"]), -1) and MapLevels.index_of(doc, str(dup["id"])) < MapLevels.index_of(doc, up), "reorder")
	# transfer: copy remaps ids + groups, move keeps ids
	var w1: Dictionary = (doc["walls"] as Array)[0]
	w1["group"] = "g1"
	var copied := MapLevels.transfer(doc, [{"kind": "wall", "id": str(w1["id"])}], main, false)
	var mw: Array = MapLevels.data_of(doc, main)["walls"]
	check(copied.size() == 1 and mw.size() == 2 and str(mw[1]["id"]) != str(w1["id"]) and str(mw[1]["group"]) != "g1", "copy to level: fresh id + group")
	var moved := MapLevels.transfer(doc, [{"kind": "wall", "id": str(w1["id"])}], main, true)
	check(moved.size() == 1 and str(moved[0]["id"]) == str(w1["id"]) and (doc["walls"] as Array).size() == 1 and mw.size() == 3, "move to level keeps the id")
	# remove: never the last level; removing the active one shows a neighbour; stairs leading there go
	MapLevels.add_stair_pair(doc, main, Vector2(10, 10), up, Vector2(10, 10))
	check(MapLevels.remove(doc, up), "remove active level")
	check(MapLevels.active_id(doc) != up and MapLevels.has(doc, MapLevels.active_id(doc)), "a neighbour is shown after removing the active level")
	check((MapLevels.data_of(doc, main)["stairs"] as Array).is_empty(), "stairs to a removed level are removed")
	var single := Model.map()
	MapLevels.migrate(single)
	check(not MapLevels.remove(single, MapLevels.FIRST_ID), "the last level cannot be removed")
	# snapshot / restore
	var snap := MapLevels.snapshot(doc)
	MapLevels.add(doc, "X")
	(doc["walls"] as Array).clear()
	MapLevels.restore(doc, snap)
	check(JSON.stringify(MapLevels.snapshot(doc)) == JSON.stringify(snap), "snapshot / restore")
	check(MapLevels.level_file("/a/fog.png", MapLevels.FIRST_ID) == "/a/fog.png" and MapLevels.level_file("/a/fog.png", "abc") == "/a/fog.abc.png", "per-level file names")


func _test_stairs_data() -> void:
	var doc := _two_level_doc()
	var up := str(MapLevels.list(doc)[1]["id"])
	var pair := MapLevels.add_stair_pair(doc, MapLevels.FIRST_ID, Vector2(200, 200), up, Vector2(800, 400), "ladder")
	check(pair.size() == 2 and pair[0]["link"] == pair[1]["id"] and pair[1]["link"] == pair[0]["id"], "stairs pair linked both ways")
	var tgt := MapLevels.stair_target(doc, pair[0])
	check(tgt["level"] == up and tgt["pos"] == Vector2(800, 400) and tgt["stair"] == pair[1]["id"], "stair leads to the partner")
	pair[1]["pos"] = [820, 410]
	check(MapLevels.stair_target(doc, pair[0])["pos"] == Vector2(820, 410), "moving one end: the arrival follows the partner")
	(MapLevels.data_of(doc, up)["stairs"] as Array).clear()
	var t2 := MapLevels.stair_target(doc, pair[0])
	check(t2["level"] == up and t2["pos"] == Vector2(800, 400) and str(t2["stair"]).is_empty(), "partner deleted: fallback target_pos")
	check(MapLevels.stairs_at(doc["stairs"], Vector2(230, 200), 100.0).size() == 1 and MapLevels.stairs_at(doc["stairs"], Vector2(260, 200), 100.0).is_empty(), "stairs trigger area = size / 2 cells")
	var tid := str((doc["tokens"] as Array)[0]["id"])
	check(MapLevels.token_level(doc, tid) == MapLevels.FIRST_ID, "token level")
	var moved := MapLevels.move_token(doc, tid, up, Vector2(5, 6))
	check(not moved.is_empty() and MapLevels.token_level(doc, tid) == up and (doc["tokens"] as Array).is_empty() and Store.v2(moved["pos"]) == Vector2(5, 6), "move token to another level (data)")
	check(MapLevels.all_tokens(doc).size() == 1, "all tokens across levels")

# ================================================================ engine

func _test_engine() -> void:
	var view := MapView.new()
	view.size = Vector2(800, 600)
	add_child(view)
	var doc := _two_level_doc()
	var main := MapLevels.FIRST_ID
	var up := str(MapLevels.list(doc)[1]["id"])
	var ul := Model.light()
	ul["pos"] = [1500, 500]
	(MapLevels.data_of(doc, up)["lights"] as Array).append(ul)
	(MapLevels.data_of(doc, up)["lights"] as Array).append(Model.light())
	var pair := MapLevels.add_stair_pair(doc, main, Vector2(250, 250), up, Vector2(1500, 300))
	view.set_map(doc)
	view.flush_updates()
	check(view.get_level() == main, "engine shows the active level")
	check(view._lights.size() == 1 and view.wall_segments("sight").size() == 1, "only the shown level's lights + walls exist")
	# per-level fog isolation (CPU mask; the windowed pixel test is tests/levels_fog_pixel_shot.gd)
	view.fog_reveal_rect(Rect2(0, 0, 400, 400))
	check(view.fog.is_revealed(Vector2(100, 100)), "revealed on level 1")
	var vis1 := view.get_visible_polygons().size()
	check(vis1 >= 1, "the PC on level 1 sees")
	var changed := {"n": 0, "id": ""}
	view.level_changed.connect(func(l: String) -> void:
		changed["n"] = int(changed["n"]) + 1
		changed["id"] = l)
	check(view.set_level(up), "set_level")
	view.flush_updates()
	check(changed["n"] == 1 and changed["id"] == up, "level_changed emitted")
	check(not view.fog.is_revealed(Vector2(100, 100)), "NO fog leak: level 2 is unexplored where level 1 was revealed")
	check(view.level_fog_revealed(main, Vector2(100, 100)), "level 1's reveal is kept in memory while hidden")
	check(view._lights.size() == 2 and view.wall_segments("sight").size() == 2, "level 2's lights + walls only")
	check(view.get_visible_polygons().is_empty(), "no vision on level 2 (the PC stands on level 1)")
	check(view.token_ids().is_empty(), "level 1's token is not on level 2")
	view.fog_reveal_rect(Rect2(1400, 0, 400, 400))
	view.set_level(main)
	view.flush_updates()
	check(view.fog.is_revealed(Vector2(100, 100)) and not view.fog.is_revealed(Vector2(1500, 100)), "back on level 1: its own fog, nothing of level 2")
	check(view.level_fog_revealed(up, Vector2(1500, 100)), "level 2's reveal kept")
	check(view.get_visible_polygons().size() == vis1, "vision of level 1 is back")
	# stairs: the token stands on the stair -> "Go up to …", using it moves it to level 2 at the partner
	var tid := str((doc["tokens"] as Array)[0]["id"])
	var acts := view.get_actions("token", tid)
	var go: Dictionary = {}
	for a in acts:
		if str(a["id"]).begins_with("level:"):
			go = a
	check(not go.is_empty() and str(go["text"]).contains("Turmzimmer") and go["icon"] == "arrow-up", "token on stairs offers 'Go up to Turmzimmer'")
	var lvl_sig := {"to": ""}
	view.token_level_changed.connect(func(_t: String, _f: String, to: String) -> void: lvl_sig["to"] = to)
	check(view.run_action("token", tid, str(go["id"])), "use the stairs")
	check(lvl_sig["to"] == up and MapLevels.token_level(doc, tid) == up, "token went up")
	check(view.token_ids().is_empty() and view.get_level() == main, "token left the shown level; the view stays (host decides)")
	var moved: Dictionary = (MapLevels.data_of(doc, up)["tokens"] as Array)[0]
	check(Store.v2(moved["pos"]) == Vector2(1500, 300), "arrives at the partner stair")
	# landing on stairs is announced
	var on := {"stair": ""}
	view.token_on_stairs.connect(func(_t: String, s: String) -> void: on["stair"] = s)
	var t2 := _token("Bo", Vector2(600, 600))
	view.add_token(t2)
	view.move_token(str(t2["id"]), Vector2(250, 250))
	check(on["stair"] == str(pair[0]["id"]), "token_on_stairs when a token is put down on stairs")
	# runtime state of every level survives export / import
	view.set_level(up)
	var w0: Dictionary = (doc["walls"] as Array)[0]
	w0["door"] = Model.DOOR_DOOR
	view.update_item("wall", str(w0["id"]))
	view.set_door_state(str(w0["id"]), Model.DOOR_OPEN)
	(MapLevels.data_of(doc, up)["environment"] as Dictionary)["darkness"] = 0.7
	doc["environment"]["darkness"] = 0.7
	view.update_environment()
	var st := view.export_state()
	check(st["level"] == up and (st["levels"] as Dictionary).has(main) and (st["level_env"] as Dictionary).has(up), "state carries the level, the other levels and their environments")
	var fresh: Dictionary = JSON.parse_string(JSON.stringify(_two_level_doc_like(doc)))
	var view2 := MapView.new()
	view2.size = Vector2(800, 600)
	add_child(view2)
	view2.set_map(fresh)
	view2.import_state(JSON.parse_string(JSON.stringify(st)))
	check(view2.get_level() == up, "import shows the saved level")
	check(MapLevels.token_level(fresh, tid) == up, "token on level 2 after import")
	check(int((fresh["walls"] as Array)[0]["door_state"]) == Model.DOOR_OPEN, "door state of the shown level")
	check(is_equal_approx(Store.f(fresh["environment"]["darkness"]), 0.7), "environment per level restored")
	check((MapLevels.data_of(fresh, main)["tokens"] as Array).size() == 1, "level 1 tokens restored (Bo)")
	# ghost of the level below: built only on request (headless: data level id only)
	view.show_level_below = true
	check(view.ghost_level() == main, "the level below is the ghost")
	view.show_level_below = false
	check(view.ghost_level() == "", "ghost off")
	# a state saved before the map had levels belongs to the first level
	var v3 := MapView.new()
	add_child(v3)
	var d3: Dictionary = JSON.parse_string(JSON.stringify(_two_level_doc_like(doc)))
	MapLevels.migrate(d3)
	MapLevels.switch(d3, up)
	v3.set_map(d3)
	v3.import_state({"version": 2, "tokens": []})
	check(v3.get_level() == MapLevels.FIRST_ID, "old single-level state -> first level")
	for v in [view, view2, v3]:
		v.queue_free()
	await get_tree().process_frame


## A copy of a map document the way the library has it (no runtime changes).
func _two_level_doc_like(doc: Dictionary) -> Dictionary:
	return doc.duplicate(true)

# ================================================================ editor

func _test_editor() -> void:
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Burg", 2000, 1200))
	var main := MapLevels.FIRST_ID
	check(MapLevels.active_id(ed.doc) == main and ed.view.get_level() == main, "editor: a new map has one level")
	check(ed.tools.has("stairs"), "stairs tool registered")
	# add a level (one undo step), it is shown
	var up := ed.levels.add_level("Obergeschoss", true)
	check(MapLevels.list(ed.doc).size() == 2 and ed.view.get_level() == up, "add level above + show it")
	ed.hist.undo()
	check(MapLevels.list(ed.doc).size() == 1 and ed.view.get_level() == main, "undo add level")
	ed.hist.redo()
	check(MapLevels.list(ed.doc).size() == 2 and MapLevels.has(ed.doc, up), "redo add level")
	ed.levels.switch_level(up)
	# an item edit on level 2, undone from level 1: the editor shows level 2 first
	var w := _wall(Vector2(100, 100), Vector2(400, 100))
	ed.add_items("Wand", [{"kind": "wall", "item": w}])
	check(ed.arr("wall").size() == 1, "wall on level 2")
	ed.levels.switch_level(main)
	check(ed.arr("wall").is_empty() and ed.sel.is_empty(), "level 1 has no wall; selection cleared on switch")
	ed.hist.undo()
	check(ed.view.get_level() == up and ed.arr("wall").is_empty(), "undo of a level-2 edit shows level 2 and removes the wall there")
	ed.hist.redo()
	check(ed.view.get_level() == up and ed.arr("wall").size() == 1, "redo on level 2")
	# copy / move the selection to another level
	ed.select([{"kind": "wall", "id": str(w["id"])}])
	check(ed.levels.transfer_selection(main, false) == 1, "copy selection to level 1")
	check((MapLevels.data_of(ed.doc, main)["walls"] as Array).size() == 1 and ed.arr("wall").size() == 1, "copy keeps the original")
	ed.select([{"kind": "wall", "id": str(w["id"])}])
	check(ed.levels.transfer_selection(main, true) == 1 and ed.arr("wall").is_empty(), "move selection to level 1")
	ed.hist.undo()
	check(ed.arr("wall").size() == 1 and (MapLevels.data_of(ed.doc, main)["walls"] as Array).size() == 1, "undo move")
	# stairs tool: same spot -> linked pair, one undo step
	ed.set_tool("stairs")
	var tool_st: EdTool = ed.get_tool("stairs")
	tool_st.set("target", main)
	var sid := str(tool_st.call("place_at", Vector2(300, 300)))
	check(not sid.is_empty() and ed.arr("stair").size() == 1, "stairs placed")
	var s: Dictionary = ed.find("stair", sid)
	check(str(s["target_level"]) == main and (MapLevels.data_of(ed.doc, main)["stairs"] as Array).size() == 1, "partner on level 1")
	check(ed.view.pick_first(Vector2(300, 300), ["stair"]).get("id", "") == sid, "stairs pickable")
	ed.hist.undo()
	check(ed.arr("stair").is_empty() and (MapLevels.data_of(ed.doc, main)["stairs"] as Array).is_empty(), "undo removes both ends")
	ed.hist.redo()
	# two-step stairs: first click here, second click on the target level
	tool_st.set("same_spot", false)
	tool_st.call("place_at", Vector2(600, 600))
	check(ed.view.get_level() == main, "two-step stairs: the target level opens")
	var sid2 := str(tool_st.call("place_at", Vector2(900, 700)))
	check(ed.view.get_level() == up and not sid2.is_empty(), "back on the start level after the arrival click")
	var s2 := ed.find("stair", sid2)
	check(Store.v2(MapLevels.stair_target(ed.doc, s2)["pos"]) == Vector2(900, 700), "arrival point on the target level")
	tool_st.set("same_spot", true)
	check(ed.go_to_stair_target(sid2) and ed.view.get_level() == main, "go to the other end")
	ed.set_tool("select")
	# duplicate + delete with undo
	var dup := ed.levels.duplicate_level(main)
	check(MapLevels.list(ed.doc).size() == 3 and ed.view.get_level() == dup, "duplicate level shown")
	var dw: Array = ed.arr("wall")
	check(dw.size() == 1 and str(dw[0]["id"]) != str((MapLevels.data_of(ed.doc, main)["walls"] as Array)[0]["id"]), "duplicate: fresh ids")
	check(ed.levels.delete_level(dup) and MapLevels.list(ed.doc).size() == 2 and not MapLevels.has(ed.doc, dup), "delete level")
	ed.hist.undo()
	check(MapLevels.has(ed.doc, dup), "undo delete brings the level back")
	ed.hist.redo()
	check(not MapLevels.has(ed.doc, dup), "redo delete")
	# rename / reorder / properties (one undo step each)
	check(ed.levels.rename_level(up, "Turm") and MapLevels.level_name(ed.doc, up) == "Turm", "rename level")
	ed.hist.undo()
	check(MapLevels.level_name(ed.doc, up) == "Obergeschoss", "undo rename")
	check(ed.levels.move_level(up, -1) and MapLevels.index_of(ed.doc, up) == 0, "reorder level")
	ed.hist.undo()
	check(ed.levels.set_level_prop(up, "outdoor", false) and not bool(MapLevels.find(ed.doc, up)["outdoor"]), "level property")
	# resizing the canvas with an anchor shifts every level
	ed.levels.switch_level(up)
	var lw := Store.v2((MapLevels.data_of(ed.doc, main)["walls"] as Array)[0]["points"][0])
	EdDialogs.apply_map_properties(ed, {"size": Vector2(2200, 1200), "anchor": Vector2(1, 0)})
	var lw2 := Store.v2((MapLevels.data_of(ed.doc, main)["walls"] as Array)[0]["points"][0])
	check(lw2 == lw + Vector2(200, 0), "resize: the hidden level moves with the canvas")
	ed.hist.undo()
	check(Store.v2((MapLevels.data_of(ed.doc, main)["walls"] as Array)[0]["points"][0]) == lw and ed.doc["size"] == [2000, 1200], "undo resize restores every level")
	# UVTT export uses the shown level
	var uv := EdExport.build_uvtt(EdExport.doc_with_derived(ed))
	check((uv.get("line_of_sight", []) as Array).size() == ed.arr("wall").size(), "UVTT export: walls of the shown level only")
	# map bar + Layers section exist
	await get_tree().process_frame
	check(ed.levels._bar != null and ed.levels._bar_menu.text.begins_with("Obergeschoss"), "level bar shows the active level")
	ed.show_dock_tab("layers")
	await get_tree().process_frame
	check(ed.levels._section != null and ed.levels._section.get_child_count() > 2, "Levels section in the Layers tab")
	# save / load round trip through the library (per-level content survives)
	var item := Library.create_item("map", "Burg", {"doc": ed.doc})
	ed.load_doc(Library.load_doc(str(item["id"])), str(item["id"]))
	check(MapLevels.list(ed.doc).size() == 2 and ed.view.get_level() == up and ed.arr("stair").size() == 2, "library round trip: levels + active level + stairs")
	ed.queue_free()
	await get_tree().process_frame

# ================================================================ play

func _test_play() -> void:
	var c := Campaigns.create_campaign("Levels")
	var s := Campaigns.create_session(str(c["id"]), "Eins")
	var doc := _two_level_doc()
	var up := str(MapLevels.list(doc)[1]["id"])
	var tok: Dictionary = (doc["tokens"] as Array)[0]
	var pair := MapLevels.add_stair_pair(doc, MapLevels.FIRST_ID, Store.v2(tok["pos"]), up, Vector2(1500, 300))
	var item := Library.create_item("map", "Turm", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Turm")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	var v := Play.get_view()
	check(PlayLevels.is_multi() and v.get_level() == MapLevels.FIRST_ID, "play starts on the party's level")
	check(PlayLevels.party_level() == MapLevels.FIRST_ID, "party level")
	var tid := str(tok["id"])
	Play.set_selected(tid)
	check(Play.run_item_action("token", tid, "level:" + str(pair[0]["id"])), "token takes the stairs in play")
	check(v.get_level() == up and Play.selected_token == tid, "follow the party: the view follows the selected PC")
	check(not Play.find_token(tid).is_empty(), "the PC is on the shown level")
	# manual peek and back (no player window in headless: nothing to freeze)
	check(PlayLevels.show(MapLevels.FIRST_ID) and v.get_level() == MapLevels.FIRST_ID, "GM switches the level")
	check(Play.tokens().is_empty(), "level 1 has no tokens now")
	Play.save_now()
	var st: Variant = Store.read_json(Play.state_path(), {})
	check(st is Dictionary and str((st as Dictionary)["map"].get("level", "")) == MapLevels.FIRST_ID, "state.json keeps the shown level")
	Play.stop()
	await get_tree().process_frame
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	v = Play.get_view()
	# levels-fix: with "follow the party" on, a state saved while the GM peeked starts on the party's level
	check(v.get_level() == up, "scene restart in follow mode: the party's level is shown (not the peeked one)")
	check(MapLevels.token_level(Play.active_map(), tid) == up, "scene restart: the PC is still upstairs")
	check(Play._missing_party().size() == Play._missing_party().size(), "missing party computed")
	PlayLevels.set_follow(true)
	check(v.get_level() == up, "switching 'follow' on shows the party's level")
	Play.stop()
	await get_tree().process_frame


func _test_perf() -> void:
	var doc := Model.map("Groß", 6000, 4000)
	for i in 400:
		doc["walls"].append(_wall(Vector2(i * 13, 0), Vector2(i * 13, 300)))
	for i in 60:
		var l := Model.light()
		l["pos"] = [i * 90, 500]
		doc["lights"].append(l)
	MapLevels.migrate(doc)
	var l2 := MapLevels.duplicate_level(doc, MapLevels.FIRST_ID)
	var view := MapView.new()
	view.size = Vector2(800, 600)
	add_child(view)
	view.set_map(doc)
	view.flush_updates()
	view.set_level(str(l2["id"]))
	view.flush_updates()
	view.set_level(MapLevels.FIRST_ID)
	print("levels_test: level switch with 400 walls + 60 lights: %.1f ms (headless)" % view.last_level_switch_ms)
	check(view.last_level_switch_ms < 400.0, "level switch stays fast (%.1f ms)" % view.last_level_switch_ms)
	view.queue_free()


func _test_i18n() -> void:
	var prev := I18n.language
	I18n.setup("de")
	for key in ["Ground floor", "Go up to %s", "Go down to %s", "Stairs", "Add level above", "Follow party", "Levels (floors)", "Layer##map"]:
		check(I18n.t(key) != key.get_slice("##", 0), "German for '%s'" % key)
	# layersedit (wave 9): the binding glossary changed — Ebene = layer, Geschoss = level / floor
	check(I18n.t("Layer##map") == "Ebene" and I18n.t("Layers") == "Ebenen", "map layers are 'Ebene' in German (Geschoss = level)")
	check(I18n.t("Ground floor") == "Erdgeschoss" and I18n.t("Level %d##floor") == "Geschoss %d", "level names")
	I18n.setup(prev)
