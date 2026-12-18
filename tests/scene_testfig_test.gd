extends Node
## Test figure of the scene editor (package P6, tool "testfig", user decision 9) — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_testfig_test.gd
## A  entering the tool: the transient figure stands in the middle of the view (id TRANSIENT_PREFIX, kind pc, vision on);
##    the VIEW's fog shows vision while the document's fog settings stay; no history step, dirty flag unchanged; panel
## B  click / drag / arrow keys move it — still no history, no dirty flag, never selected (⌘A), locked for other tools
## C  readouts: light level (bright / dim / dark: lamp, torch, darkness), figures in sight, sounds it hears (muffled
##    through a wall), areas it stands in and the triggers that would fire ("Try it" → the test run)
## D  saving while it stands there (⌘S, save_sync, autosave path) leaves the overlay BYTE-identical; a real edit next to
##    it is saved without it; undo / redo of a real edit leave it alone
## E  leaving the tool: the figure is gone (every level), fog settings / player view / listening restored, no history
## F  multi-level map: switching the level takes the figure along, never into a stored level
## G  switching scenes and freeing the editor (PREDELETE) clean up: nothing transient written anywhere

var failures := 0
var checks := 0
var ed: SceneEditorView
const FIG := SceneEditorView.TRANSIENT_PREFIX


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


func _key(code: Key) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	return k


func _md5(dir: String) -> String:
	var p := MapOverlay.path(dir)
	return FileAccess.get_md5(p) if FileAccess.file_exists(p) else ""


func _transient_anywhere(doc: Dictionary) -> int:
	var n := 0
	var lids := MapLevels.ids(doc)
	if lids.is_empty():
		lids.append(MapLevels.active_id(doc))
	for lid in lids:
		for t: Variant in MapLevels.data_of(doc, lid).get("tokens", []):
			if t is Dictionary and str((t as Dictionary).get("id", "")).begins_with(FIG):
				n += 1
	return n


func _panel_has(node_name: String) -> bool:
	return ed.panel.find_child(node_name, true, false) != null


func _widest(n: Node, depth: int = 0) -> String:
	var best: Control = null
	for ch in n.get_children():
		if ch is Control and (ch as Control).visible and (best == null or (ch as Control).get_combined_minimum_size().x > best.get_combined_minimum_size().x):
			best = ch
	if best == null or depth > 14:
		return "·"
	var txt := ""
	if best is Label or best is Button:
		txt = " “%s”" % str(best.get("text")).left(40)
	return "%s(%s %d%s) > %s" % [best.name, best.get_class(), int(best.get_combined_minimum_size().x), txt, _widest(best, depth + 1)]


## The panel of the active tool fits its 368 px in English and German.
func _fits(label: String) -> void:
	var lang := I18n.language
	for lg: String in ["en", "de"]:
		I18n.setup(lg)
		ed.rebuild_options()
		await frames(2)
		var w := ed.panel.get_combined_minimum_size().x
		check(w <= UI.s(SceneEditorView.PANEL_MIN_W) + 1.0, "%s: the panel fits the smallest width (P8) in %s (%d: %s)" % [label, lg, int(w), _widest(ed.panel)])
	I18n.setup(lang)
	ed.rebuild_options()
	await frames(1)


func _tf() -> EdTool:
	return ed.get_tool("testfig")


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	# ---- fixture: a night map with a wall between two halves, a lamp, a mill sound, an area; a second level
	var doc := Model.map("Mill", 2400, 1600)
	doc["environment"]["darkness"] = 0.8
	doc["environment"]["global_light"] = false
	doc["fog"]["enabled"] = false
	doc["fog"]["mode"] = "manual"
	var wall := Model.wall()
	wall["id"] = "w_mid"
	wall["points"] = [[1200.0, 0.0], [1200.0, 1600.0]]
	doc["walls"] = [wall]
	var lamp := Model.light()
	lamp["id"] = "lamp"
	lamp["name"] = "Mill lamp"
	lamp["pos"] = [400.0, 400.0]
	lamp["bright"] = 2.0
	lamp["dim"] = 4.0
	doc["lights"] = [lamp]
	var snd := Model.sound("")
	snd["id"] = "mill"
	snd["name"] = "Mill wheel"
	snd["pos"] = [1400.0, 800.0]
	snd["radius"] = 8.0
	snd["volume"] = 1.0
	doc["sounds"] = [snd]
	var mid := str(Library.create_item("map", "Mill", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("Curse")
	var se := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Night at the mill")
	sc["map_id"] = mid
	var area := Model.region("Yard")
	area["id"] = "a_yard"
	area["points"] = [[100.0, 900.0], [700.0, 900.0], [700.0, 1400.0], [100.0, 1400.0]]
	var trig := SceneFlow.new_trigger("Dogs bark", "enter_area")
	(trig["when"] as Array)[0]["area_id"] = "a_yard"
	trig["then"] = [SceneFlow.new_effect("gm_note")]
	(trig["then"] as Array)[0]["text"] = "The dogs bark."
	trig["mode"] = "auto"
	sc["triggers"] = [trig]
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var sdir := Campaigns.scene_dir(sc)
	var sc2 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Morning at the mill")
	sc2["map_id"] = mid
	Campaigns.save_scene(sc2)
	var sid2 := str(sc2["id"])
	var sdir2 := Campaigns.scene_dir(sc2)

	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.has_map() and ed.scene.active(), "fixture: the scene is open")
	# the scene's own content: a guard (seen by the figure), the area
	var guard := Model.token("Guard")
	guard["id"] = "t_guard"
	guard["kind"] = "monster"
	guard["pos"] = [500.0, 500.0]
	ed.add_items("Add", [{"kind": "token", "item": guard}, {"kind": "region", "item": area}], false)
	ed.save_now(true)
	await frames(1)
	var md5_0 := _md5(sdir)
	check(not md5_0.is_empty(), "fixture: the overlay is written")
	var scene_md5 := FileAccess.get_md5(sdir.path_join("scene.json"))
	var v0 := ed.hist.ur.get_version()
	check(not ed.dirty and not ed.fog_dirty, "fixture: saved")

	# ---------------------------------------------------------------- A enter the tool
	ed.handle_key(_key(KEY_X))
	await frames(2)
	eq(ed.tool.id, "testfig", "(A) X = test figure")
	var fig := ed.view.find_item("token", FIG)
	check(not fig.is_empty(), "(A) the figure stands on the map")
	eq(str(fig.get("kind", "")), "pc", "(A) it is a player character figure (a vision source)")
	check(bool((fig.get("vision", {}) as Dictionary).get("enabled", false)), "(A) its vision is on")
	check(Store.v2(fig["pos"]).distance_to(ed.view.get_center()) <= ed.view.get_cell_px(), "(A) in the middle of the view")
	check(ed.view.fog.enabled and ed.view.fog.uses_vision(), "(A) the view's fog shows vision")
	check(not bool(ed.doc["fog"]["enabled"]) and str(ed.doc["fog"]["mode"]) == "manual", "(A) the document's fog settings are untouched")
	eq(ed.hist.ur.get_version(), v0, "(A) no history step")
	check(not ed.dirty and not ed.fog_dirty, "(A) the dirty flag is unchanged")
	for n: String in ["Figure", "Readouts", "TriggersHere", "VisionRange", "Darkvision", "CarriedLight", "FigureSize", "PlayerView",
			"Listen", "LightLevel", "VisibleFigures", "Audible", "AreasHere", "StartTestRun"]:
		check(_panel_has(n), "(A) panel: %s" % n)
	check(str(ed.hint_chip()["title"]) == I18n.t("Test figure"), "(A) hint chip")
	_tf().call("set_option", "light", "custom")
	await frames(1)
	check(_panel_has("LightBright") and _panel_has("LightDim"), "(A) a custom light shows bright / dim")
	await _fits("(A) test figure")
	_tf().call("set_option", "light", "none")
	eq(ed.hist.ur.get_version(), v0, "(A) settings are no history step")

	# ---------------------------------------------------------------- B move it
	var tf := _tf()
	ed.snap_on = false
	tf.on_press(Vector2(300, 300), {})
	tf.on_release(Vector2(300, 300), {})
	eq(Store.v2(ed.view.find_item("token", FIG)["pos"]), Vector2(300, 300), "(B) a click puts it there")
	tf.on_press(Vector2(305, 300), {})
	tf.on_move(Vector2(355, 340), {})
	tf.on_move(Vector2(405, 380), {})
	tf.on_release(Vector2(405, 380), {})
	eq(Store.v2(ed.view.find_item("token", FIG)["pos"]), Vector2(400, 380), "(B) dragging moves it (keeps the grab offset)")
	check(ed.handle_key(_key(KEY_RIGHT)), "(B) arrow key used")
	eq(Store.v2(ed.view.find_item("token", FIG)["pos"]), Vector2(400 + ed.view.get_cell_px(), 380), "(B) → moves one cell")
	ed.snap_on = true
	tf.on_press(Vector2(720, 330), {})
	var snapped := Store.v2(ed.view.find_item("token", FIG)["pos"])
	eq(snapped, ed.view.snap_center(Vector2(720, 330), 1.0), "(B) with snapping it lands on a cell centre")
	eq(ed.hist.ur.get_version(), v0, "(B) moving is no history step")
	check(not ed.dirty, "(B) moving leaves the dirty flag alone")
	ed.select_all()
	check(not ed.sel.any(func(s: Dictionary) -> bool: return str(s["id"]).begins_with(FIG)), "(B) ⌘A never selects the figure")
	ed.select([{"kind": "token", "id": FIG}])
	check(ed.sel.is_empty(), "(B) select() refuses it")
	check(ed.is_locked("token", ed.view.find_item("token", FIG)), "(B) locked for the other tools")
	ed.clear_selection()

	# ---------------------------------------------------------------- C readouts
	tf.call("move_to", Vector2(420, 420))   # next to the lamp (bright radius 2 cells)
	await frames(2)
	var r: Dictionary = tf.call("readouts")
	eq(str((r["light"] as Dictionary)["level"]), "bright", "(C) bright next to the lamp")
	tf.call("move_to", Vector2(400, 400 + ed.view.get_cell_px() * 3.0))
	r = tf.call("readouts")
	eq(str((r["light"] as Dictionary)["level"]), "dim", "(C) dim at 3 cells")
	tf.call("move_to", Vector2(1000, 1300))
	r = tf.call("readouts")
	eq(str((r["light"] as Dictionary)["level"]), "dark", "(C) dark far away at night")
	tf.call("set_option", "light", "torch")
	await frames(1)
	r = tf.call("readouts")
	eq(str((r["light"] as Dictionary)["level"]), "bright", "(C) a torch lights its own place")
	tf.call("set_option", "light", "none")
	# the lamp shines through no wall: on the other side of the wall it is dark
	tf.call("move_to", Vector2(1300, 400))
	r = tf.call("readouts")
	eq(str((r["light"] as Dictionary)["level"]), "dark", "(C) the wall keeps the lamp's light away")
	# sight: the guard (west of the wall) seen from near the lamp, not from east of the wall
	tf.call("move_to", Vector2(450, 600))
	ed.view.flush_updates()
	await frames(2)
	r = tf.call("readouts")
	check((r["visible"] as Array).any(func(v: Dictionary) -> bool: return str(v["id"]) == "t_guard"), "(C) it sees the guard in the lamp light (%s)" % str(r["visible"]))
	check(not (r["visible"] as Array).any(func(v: Dictionary) -> bool: return str(v["id"]).begins_with(FIG)), "(C) never itself")
	tf.call("move_to", Vector2(1500, 600))
	ed.view.flush_updates()
	await frames(2)
	r = tf.call("readouts")
	check(not (r["visible"] as Array).any(func(v: Dictionary) -> bool: return str(v["id"]) == "t_guard"), "(C) behind the wall it does not")
	# sound: near the mill loud, through the wall muffled, far away nothing
	r = tf.call("readouts")
	var mill: Array = (r["audible"] as Array).filter(func(a: Dictionary) -> bool: return str(a["id"]) == "mill")
	check(mill.size() == 1 and int(mill[0]["percent"]) > 30 and not bool(mill[0]["muffled"]), "(C) it hears the mill wheel (%s)" % str(r["audible"]))
	tf.call("move_to", Vector2(1100, 800))
	r = tf.call("readouts")
	mill = (r["audible"] as Array).filter(func(a: Dictionary) -> bool: return str(a["id"]) == "mill")
	check(mill.size() == 1 and bool(mill[0]["muffled"]), "(C) through the wall muffled")
	tf.call("move_to", Vector2(200, 200))
	r = tf.call("readouts")
	check((r["audible"] as Array).is_empty(), "(C) far away it hears nothing")
	# areas + triggers
	tf.call("move_to", Vector2(400, 1100))
	await frames(2)
	r = tf.call("readouts")
	eq((r["areas"] as Array).map(func(a: Dictionary) -> String: return str(a["id"])), ["a_yard"], "(C) it stands in the yard")
	eq((r["triggers"] as Array).map(func(t: Dictionary) -> String: return str(t["id"])), [str(trig["id"])], "(C) 'Dogs bark' would fire")
	check(_panel_has("TryTrigger_" + str(trig["id"])), "(C) 'Try it' for it")
	var ll: Control = ed.panel.find_child("LightLevel", true, false)
	check(ll != null and str(ll.get_meta("level", "")) == "dark", "(C) the panel shows the light level")
	var ar: Control = ed.panel.find_child("AreasHere", true, false)
	check(ar != null and int(ar.get_meta("count", 0)) == 1, "(C) the panel shows the area")
	eq(ed.hist.ur.get_version(), v0, "(C) still no history step")
	check(not ed.dirty, "(C) still not dirty")

	# ---------------------------------------------------------------- D saving while it stands there
	ed.save_now(true)
	await frames(1)
	eq(_md5(sdir), md5_0, "(D) ⌘S with the figure: the overlay is byte-identical")
	ed.save_sync()
	eq(_md5(sdir), md5_0, "(D) save_sync: byte-identical")
	check(ed.scene.write(), "(D) the scene writes")
	eq(_md5(sdir), md5_0, "(D) scene.write (the autosave path): byte-identical")
	check(not JSON.stringify(ed.scene.current()).contains(FIG), "(D) the current overlay never names it")
	eq(FileAccess.get_md5(sdir.path_join("scene.json")), scene_md5, "(D) scene.json untouched")
	# a real edit next to it: saved without the figure; undo / redo leave the figure alone
	var torch := Model.light()
	torch["id"] = "l_scene"
	torch["pos"] = [900.0, 900.0]
	ed.add_items("Add light", [{"kind": "light", "item": torch}], false)
	check(ed.dirty, "(D) a real edit makes the scene unsaved")
	ed.save_now(true)
	await frames(1)
	var ovs := FileAccess.get_file_as_string(MapOverlay.path(sdir))
	check(ovs.contains("l_scene") and not ovs.contains(FIG), "(D) the real edit is saved, the figure not")
	ed.undo()
	check(ed.find("light", "l_scene").is_empty() and not ed.view.find_item("token", FIG).is_empty(), "(D) undo takes the light, the figure stays")
	ed.redo()
	check(not ed.find("light", "l_scene").is_empty() and not ed.view.find_item("token", FIG).is_empty(), "(D) redo")
	ed.undo()
	ed.save_now(true)
	await frames(1)
	eq(_md5(sdir), md5_0, "(D) after undo + save the overlay is as at the start")
	var v1 := ed.hist.ur.get_version()

	# gate P6: hiding the editor silences the view; showing it again lets the figure listen again
	check(ed.view.audio_active, "(D) the figure listens")
	ed.visible = false
	await frames(1)
	check(not ed.view.audio_active, "(D) hidden: silent")
	ed.visible = true
	await frames(2)
	check(ed.view.audio_active, "(D) shown again: the figure listens again")

	# ---------------------------------------------------------------- E leave the tool
	var revealed_before := ed.view.fog.is_revealed(Vector2(400, 1100))
	tf.call("set_player_view", true)
	check(ed.view.is_player_preview(), "(E) the tool's player view")
	ed.handle_key(_key(KEY_ESCAPE))
	await frames(1)
	eq(ed.tool.id, "select", "(E) Esc leaves the tool")
	eq(_transient_anywhere(ed.doc), 0, "(E) the figure is gone")
	check(ed.view.get_token_node(FIG) == null, "(E) … also from the view")
	check(not ed.view.fog.enabled, "(E) the view's fog settings are the document's again")
	check(not ed.view.is_player_preview(), "(E) the player view it started ended")
	check(not ed.view.audio_active, "(E) no more listening")
	eq(ed.view.fog.is_revealed(Vector2(400, 1100)), revealed_before, "(E) the prep fog is as it was")
	eq(ed.hist.ur.get_version(), v1, "(E) leaving is no history step")
	check(not ed.dirty and not ed.fog_dirty, "(E) still saved")
	ed.save_now(true)
	await frames(1)
	eq(_md5(sdir), md5_0, "(E) saved again: byte-identical")
	# back into the tool: the figure stands where it stood
	ed.set_tool("testfig")
	eq(Store.v2(ed.view.find_item("token", FIG)["pos"]), Vector2(400, 1100), "(E) back in the tool it stands where it stood")
	eq(_transient_anywhere(ed.doc), 1, "(E) exactly one figure")
	ed.set_tool("select")

	# ---------------------------------------------------------------- F levels
	var d2 := Library.load_doc(mid)
	MapLevels.migrate(d2)
	var cellar := MapLevels.add(d2, "Cellar")
	Library.save_doc(mid, d2)
	ed.open({"scene_id": sid})   # the map file changed: reopened
	await frames(2)
	check(MapLevels.ids(ed.doc).size() == 2, "(F) the map has two levels now")
	var md5_f := _md5(sdir)
	ed.set_tool("testfig")
	ed.levels.switch_level(str(cellar["id"]))
	await frames(1)
	eq(MapLevels.active_id(ed.doc), str(cellar["id"]), "(F) the cellar is shown")
	check(not ed.view.find_item("token", FIG).is_empty(), "(F) the figure came along")
	eq(_transient_anywhere(ed.doc), 1, "(F) … and stands nowhere else (no stored level holds it)")
	check(ed.view.fog.enabled, "(F) the cellar's fog shows vision too")
	ed.save_now(true)
	await frames(1)
	check(not FileAccess.get_file_as_string(MapOverlay.path(sdir)).contains(FIG), "(F) saving on another level: not written")
	ed.set_tool("select")
	eq(_transient_anywhere(ed.doc), 0, "(F) leaving: gone from every level")
	ed.levels.switch_level(MapLevels.ids(ed.doc)[0])
	await frames(1)
	eq(_transient_anywhere(ed.doc), 0, "(F) back on the first level: none")
	md5_f = _md5(sdir)

	# ---------------------------------------------------------------- G switching scenes, freeing the editor
	ed.set_tool("testfig")
	check(not ed.view.find_item("token", FIG).is_empty(), "(G) the figure stands")
	ed.open({"scene_id": sid2})
	await frames(2)
	check(ed.scene.scene_id() == sid2, "(G) the other scene is open")
	eq(_transient_anywhere(ed.doc), 0, "(G) no figure in the other scene")
	check(ed.tool.id != "testfig", "(G) the tool was left")
	check(not ed.view.fog.enabled, "(G) the other scene's fog settings")
	eq(_md5(sdir), md5_f, "(G) the first scene's overlay is unchanged")
	check(not FileAccess.file_exists(MapOverlay.path(sdir2)) or not FileAccess.get_file_as_string(MapOverlay.path(sdir2)).contains(FIG), "(G) nothing transient in the second scene")
	ed.set_tool("testfig")
	tf.call("move_to", Vector2(600, 600))
	ed.mark_dirty()   # pretend an edit is pending: PREDELETE writes the overlay
	ed.queue_free()
	await frames(3)
	check(not FileAccess.file_exists(MapOverlay.path(sdir2)) or not FileAccess.get_file_as_string(MapOverlay.path(sdir2)).contains(FIG), "(G) freeing the editor with the figure standing: not written")
	eq(_md5(sdir), md5_f, "(G) the first scene untouched")
	eq(FileAccess.get_md5(sdir.path_join("scene.json")), scene_md5, "(G) its scene.json untouched")

	print("scene_testfig_test: %d checks, %d failures" % [checks, failures])
