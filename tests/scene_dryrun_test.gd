extends Node
## Test run ("Probelauf") of the scene editor (package P6: SeDryRun, tool "testrun", SeRunOverlay) — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_dryrun_test.gd
## A  "Test run" in the top bar: the run starts — party figures on the start points, vision on, banner on the canvas,
##    "scene starts" fires (read-aloud card), the panel (figures, events, by hand, triggers, log, footer); no history
## B  a figure dragged into an area: the "With confirmation" trigger asks like play (who enters which area – trigger?);
##    "Trigger" runs its effects (trap card + damage roll, door opens, area revealed); "Never" silences it
## C  by hand: group appears (hidden figures shown) + light off + read-aloud; combat starts with the group, round
##    stepper → "round 3" fires; time of day "Night" darkens the map and switches a map sound source on; combat ends
## D  while it runs: undo / edits / record edits / selection / drops are refused; nothing becomes a history step
## E  ending it: the document is exactly as before (doors, lights, hidden figures, revealed area, environment, no
##    figures), the view's fog settings back, no overlay, no history step, the dirty flag as it was
## F  saving while it runs (⌘S, save_sync, PREDELETE path) writes the scene as it was at the start (+ the real edit made
##    before), never the simulation; afterwards the real edit is still undoable
## G  "Test in the test run" (flow) and "Try it" (test figure) start it and run the trigger at once
## H  hiding the editor, switching scenes and freeing the editor end it cleanly
## I  (gate) at the smallest window (1099 × 680) the banner with “End” and the question fit the canvas (EN / DE)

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


func _transient(doc: Dictionary) -> int:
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


func _log_has(text: String) -> bool:
	return ed.dry_run.entries.any(func(e: Dictionary) -> bool: return str(e["text"]).contains(text) or str(e["sub"]).contains(text))


func _overlay() -> SeRunOverlay:
	return ed.dry_run.overlay


func _cards_text() -> String:
	var out := ""
	if _overlay() == null:
		return out
	for c in _overlay().cards():
		var t: Label = c.find_child("CardTitle", true, false)
		var b: Label = c.find_child("CardText", true, false)
		out += (t.text if t else "") + "|" + (b.text if b else "") + "\n"
	return out


func _wall(x: float, id: String, door: int = 0) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 100.0], [x, 700.0]]
	w["door"] = door
	return w


func _trigger(name: String, when: String, mode: String, then: Array, cond: Dictionary = {}) -> Dictionary:
	var t := SceneFlow.new_trigger(name, when)
	t["mode"] = mode
	(t["when"] as Array)[0].merge(cond, true)
	t["then"] = then
	return t


func _fx(type: String, extra: Dictionary = {}) -> Dictionary:
	var fx := SceneFlow.new_effect(type)
	fx.merge(extra, true)
	return fx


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


## Drag a run figure with the run tool from its place to `to`.
func _drag(id: String, to: Vector2) -> void:
	var tool := ed.get_tool("testrun")
	var from := Store.v2(ed.view.find_item("token", id)["pos"])
	tool.on_press(from, {})
	tool.on_move(from.lerp(to, 0.5), {"alt": true})
	tool.on_move(to, {"alt": true})
	tool.on_release(to, {"alt": true})


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	# ---- fixture: a bridge map (door, lamp, mill sound switched off), a campaign with two characters, a scene with
	# start points, a hidden reinforcement group and six triggers
	var doc := Model.map("Bridge", 2400, 1600)
	doc["walls"] = [_wall(900, "w_door", Model.DOOR_DOOR)]
	var lamp := Model.light()
	lamp["id"] = "lamp"
	lamp["name"] = "Bridge lantern"
	lamp["pos"] = [600.0, 400.0]
	doc["lights"] = [lamp]
	var snd := Model.sound("")
	snd["id"] = "mill"
	snd["name"] = "Mill"
	snd["pos"] = [1800.0, 400.0]
	snd["enabled"] = false
	doc["sounds"] = [snd]
	var mid := str(Library.create_item("map", "Bridge", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("Curse")
	var cid := str(c["id"])
	var chars: Array = []
	for nm: String in ["Brom", "Lysa"]:
		var ch := Model.character(nm)
		ch["darkvision"] = 12.0
		Campaigns.save_character(ch)
		chars.append(str(ch["id"]))
	c = Campaigns.get_campaign(cid)
	c["character_ids"] = chars.duplicate()
	Campaigns.save_campaign(c)
	var se := Campaigns.create_session(cid, "Session 4")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "Ambush at the bridge")
	sc["map_id"] = mid
	sc["start_points"] = [Model.start_point(Vector2(300, 450), ""), Model.start_point(Vector2(300, 550), "")]
	var g := Model.scene_group("Reinforcement", "enemies")
	g["id"] = "g_rein"
	g["visible"] = false
	g["combat_on_appear"] = true
	sc["groups"] = [g]
	var t_planks := _trigger("Rotten planks", "enter_area", "confirm",
		[_fx("trap", {"save": "dex", "dc": 12, "damage": "2d6", "damage_type": "bludgeoning"}), _fx("door", {"door_id": "w_door", "state": 1}),
		_fx("reveal_area", {"area_id": "a_mid"})], {"area_id": "a_mid"})
	var t_horn := _trigger("Horn", "manual", "manual",
		[_fx("group_appears", {"group_id": "g_rein"}), _fx("light", {"light_id": "lamp", "on": false}), _fx("read_aloud", {"text": "A horn sounds."})])
	var t_r3 := _trigger("Round three", "round", "auto", [_fx("gm_note", {"text": "More come."}), _fx("music", {"sound_id": "snd_x"})], {"round": 3})
	var t_night := _trigger("Night falls", "time", "auto", [_fx("sound", {"sound_id": "", "map_sound_id": "mill"})], {"phase": "night"})
	var t_start := _trigger("Welcome", "scene_start", "auto", [_fx("read_aloud", {"text": "Fog over the river."})])
	var t_end := _trigger("After the fight", "combat_end", "auto", [_fx("door", {"door_id": "w_door", "state": 0})])
	sc["triggers"] = [t_planks, t_horn, t_r3, t_night, t_start, t_end]
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var sdir := Campaigns.scene_dir(sc)
	var sc2 := Campaigns.create_scene(cid, str(se["id"]), "After the bridge")
	sc2["map_id"] = mid
	Campaigns.save_scene(sc2)
	var sid2 := str(sc2["id"])

	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.has_map() and ed.scene.active(), "fixture: the scene is open")
	var area := Model.region("Bridge middle")
	area["id"] = "a_mid"
	area["points"] = [[1000.0, 300.0], [1300.0, 300.0], [1300.0, 600.0], [1000.0, 600.0]]
	var adds: Array = [{"kind": "region", "item": area}]
	for i in 2:
		var tk := Model.token("Bandit %d" % (i + 1))
		tk["id"] = "t_r%d" % (i + 1)
		tk["kind"] = "monster"
		tk["hidden"] = true
		tk["group_id"] = "g_rein"
		tk["pos"] = [1600.0 + i * 100.0, 900.0]
		adds.append({"kind": "token", "item": tk})
	ed.add_items("Add", adds, false)
	ed.save_now(true)
	await frames(1)
	var md5_0 := _md5(sdir)
	var ov_0 := MapOverlay.load_file(sdir)
	var json_0 := FileAccess.get_md5(sdir.path_join("scene.json"))
	var before := ed.doc.duplicate(true)
	var v0 := ed.hist.ur.get_version()
	check(not ed.dirty and not ed.fog_dirty, "fixture: saved")

	# ---------------------------------------------------------------- A start
	var btn: Button = ed.find_child("TestRun", true, false)
	check(btn != null and not btn.disabled and btn.visible, "(A) 'Test run' is enabled")
	btn.button_pressed = true
	btn.pressed.emit()
	await frames(2)
	check(ed.is_test_running(), "(A) the test run runs")
	eq(ed.tool.id, "testrun", "(A) its tool is active")
	check(btn.button_pressed, "(A) the top bar button shows it")
	var run := ed.dry_run
	eq(run.figures.size(), 2, "(A) two party figures")
	var f1 := ed.view.find_item("token", run.figures[0])
	eq(str(f1.get("name", "")), "Brom", "(A) Brom on ★1")
	eq(Store.v2(f1["pos"]), Vector2(300, 450), "(A) … at the star")
	eq(str(ed.view.find_item("token", run.figures[1]).get("name", "")), "Lysa", "(A) Lysa on ★2")
	check(ed.view.fog.enabled and ed.view.fog.uses_vision(), "(A) vision on")
	var banner: Control = ed.map_host.find_child("RunBanner", true, false)
	check(banner != null and ed.map_host.find_child("EndTestRun", true, false) != null, "(A) the banner on the canvas")
	check(_cards_text().contains("Fog over the river."), "(A) 'scene starts' fired: read-aloud card (%s)" % _cards_text())
	check(_log_has(I18n.tf("“%s” fires", ["Welcome"])), "(A) the log tells it")
	for n: String in ["RunFigures", "RunEvents", "RoundStepper", "RoundInc", "CombatStart", "CombatEnd", "Phase", "RunManual",
			"Run_" + str(t_horn["id"]), "RunTriggers", "Force_" + str(t_planks["id"]), "RunLog", "RestartRun", "EndRun"]:
		check(_panel_has(n), "(A) panel: %s" % n)
	await _fits("(A) test run")
	eq(ed.hist.ur.get_version(), v0, "(A) no history step")
	check(not ed.dirty, "(A) not dirty")

	# ---------------------------------------------------------------- B area entered → confirm
	_drag(run.figures[0], Vector2(1150, 450))
	await frames(1)
	eq(Store.v2(ed.view.find_item("token", run.figures[0])["pos"]), Vector2(1150, 450), "(B) Brom stands on the bridge")
	check(_log_has(I18n.t("%s enters “%s”") % ["Brom", "Bridge middle"]), "(B) the log: Brom enters the area")
	var q := _overlay().current_question()
	check(not q.is_empty(), "(B) the trigger asks")
	eq(str(q.get("title", "")), I18n.tf("%s enters “%s” – trigger “%s”?", ["Brom", "Bridge middle", "Rotten planks"]), "(B) question text")
	check(str(q.get("detail", "")).contains("12"), "(B) detail line: the trap's DC (%s)" % str(q.get("detail", "")))
	check(ed.map_host.find_child("AskNever", true, false) != null and ed.map_host.find_child("AskLater", true, false) != null, "(B) Never / Later / Trigger")
	eq(run.trigger_state(t_planks), "asked", "(B) state: asks")
	_overlay().press_answer("yes")
	await frames(1)
	eq(ed.view.get_door_state("w_door"), Model.DOOR_OPEN, "(B) the door opened")
	check(bool(ed.view.find_item("region", "a_mid").get("revealed", false)), "(B) the area is revealed")
	check(_cards_text().contains(I18n.tf("Trap: %s saving throw DC %d", [SceneFlow.save_label("dex"), 12])), "(B) the trap card")
	var trap_card: PanelContainer = _overlay().cards()[0]
	var roll: Button = trap_card.find_child("CardAction_0", true, false)
	check(roll != null, "(B) 'Roll damage'")
	if roll != null:
		roll.pressed.emit()
		var res: Label = trap_card.find_child("CardResult", true, false)
		check(res != null and res.visible and res.text.contains(":"), "(B) the damage is rolled")
	eq(run.trigger_state(t_planks), "used", "(B) used up (once)")
	_drag(run.figures[1], Vector2(1100, 500))
	check(_overlay().current_question().is_empty(), "(B) once: Lysa does not trigger it again")
	run.restart()
	await frames(1)
	check(run.running and _transient(ed.doc) == 2, "(B) start over: two figures again")
	eq(ed.view.get_door_state("w_door"), Model.DOOR_CLOSED, "(B) start over: door closed again")
	check(not bool(ed.view.find_item("region", "a_mid").get("revealed", false)), "(B) start over: area hidden again")
	_drag(run.figures[0], Vector2(1150, 450))
	_overlay().press_answer("never")
	eq(run.trigger_state(t_planks), "never", "(B) 'Never in this scene'")
	eq(ed.view.get_door_state("w_door"), Model.DOOR_CLOSED, "(B) … nothing happened")
	_drag(run.figures[1], Vector2(1100, 500))
	check(_overlay().current_question().is_empty(), "(B) … and it never asks again")

	# ---------------------------------------------------------------- C by hand, rounds, time, combat end
	run.run_manual(str(t_horn["id"]))
	await frames(1)
	check(not bool(ed.view.find_item("token", "t_r1").get("hidden", true)) and not bool(ed.view.find_item("token", "t_r2").get("hidden", true)), "(C) the reinforcement appears")
	check(not bool(ed.view.find_item("light", "lamp").get("enabled", true)), "(C) the lantern goes out")
	check(_cards_text().contains("A horn sounds."), "(C) read-aloud card")
	check(run.in_combat and run.round_no == 1, "(C) the group starts combat (round 1)")
	var inc: Button = ed.panel.find_child("RoundInc", true, false)
	inc.pressed.emit()
	run.next_round()
	eq(run.round_no, 3, "(C) round 3")
	check(_cards_text().contains("More come."), "(C) 'round three' fired (GM note card)")
	eq(run.trigger_state(t_r3), "used", "(C) round trigger used")
	run.set_phase("night")
	check(Store.f(ed.doc["environment"]["darkness"]) >= 0.7, "(C) night darkens the map")
	check(bool(ed.view.find_item("sound", "mill").get("enabled", false)), "(C) the mill sound source switched on")
	run.set_combat(false)
	check(not run.in_combat and run.round_no == 0, "(C) combat ends")
	eq(run.trigger_state(t_end), "used", "(C) 'after the fight' fired")
	var fv := run.force(str(t_r3["id"]))
	check(fv and _log_has(I18n.tf("Tried: “%s”", ["Round three"])), "(C) 'Now' runs a used trigger anyway")
	await frames(2)
	check(_panel_has("RunTrigger_" + str(t_planks["id"])) and str(ed.panel.find_child("RunTrigger_" + str(t_planks["id"]), true, false).get_meta("state")) == "never", "(C) the panel shows the states")
	check(_panel_has("Log_0"), "(C) the panel shows the log")
	await _fits("(C) test run with a long log")

	# ---------------------------------------------------------------- D refused while running
	var vr := ed.hist.ur.get_version()
	ed.undo()
	ed.redo()
	var l2 := Model.light()
	l2["id"] = "l_no"
	ed.add_items("Add", [{"kind": "light", "item": l2}], false)
	check(ed.find("light", "l_no").is_empty(), "(D) no edit while running")
	ed.edit_record("x", func(r: Dictionary) -> void: r["combat_music"] = "zzz")
	check(str(ed.record_value("combat_music")) != "zzz", "(D) no record edit while running")
	ed.select_all()
	check(ed.sel.is_empty(), "(D) nothing is selected while running")
	check(not ed.call("_can_drop_on_map", Vector2(10, 10), {"type": "library_item", "id": "x"}), "(D) no drops")
	eq(ed.hist.ur.get_version(), vr, "(D) no history step")
	eq(vr, v0, "(D) the whole run made no history step")
	check(not ed.dirty, "(D) not dirty")

	# ---------------------------------------------------------------- E end: everything as before
	ed.handle_key(_key(KEY_ESCAPE))
	await frames(2)
	check(not ed.is_test_running(), "(E) Esc ends the test run")
	eq(ed.tool.id, "select", "(E) back to Select")
	check(not btn.button_pressed, "(E) the button is released")
	eq(_transient(ed.doc), 0, "(E) no figures left")
	check(MapOverlay.same(ed.doc, before), "(E) the document is exactly as before")
	eq(ed.view.get_door_state("w_door"), Model.DOOR_CLOSED, "(E) door closed (view)")
	check(bool(ed.view.find_item("light", "lamp").get("enabled", false)), "(E) lantern on")
	check(bool(ed.view.find_item("token", "t_r1").get("hidden", false)), "(E) reinforcement hidden again")
	check(ed.view.get_token_node("t_r1") != null and ed.view.get_token_node("t_r1").is_hidden(), "(E) … also in the view")
	check(not bool(ed.view.find_item("region", "a_mid").get("revealed", true)), "(E) area hidden again")
	check(Store.f(ed.doc["environment"]["darkness"]) < 0.01, "(E) daylight again")
	check(ed.view.fog.enabled == bool(ed.doc["fog"].get("enabled", true)), "(E) the view's fog settings are the document's")
	check(ed.map_host.find_child("RunOverlay", true, false) == null, "(E) the banner is gone")
	eq(ed.hist.ur.get_version(), v0, "(E) no history step")
	check(not ed.dirty and not ed.fog_dirty, "(E) the dirty flag as before")
	eq(_md5(sdir), md5_0, "(E) the overlay was never written differently")
	eq(FileAccess.get_md5(sdir.path_join("scene.json")), json_0, "(E) scene.json untouched")

	# ---------------------------------------------------------------- F saving while it runs
	var real := Model.light()
	real["id"] = "l_real"
	real["pos"] = [700.0, 1200.0]
	ed.add_items("Add light", [{"kind": "light", "item": real}], false)
	check(ed.dirty, "(F) a real edit is pending")
	var v1 := ed.hist.ur.get_version()
	var before_f := ed.doc.duplicate(true)
	check(ed.start_test_run(), "(F) start")
	ed.dry_run.run_manual(str(t_horn["id"]))
	_drag(ed.dry_run.figures[0], Vector2(1150, 450))
	ed.dry_run.overlay.press_answer("yes")
	ed.save_now(true)
	await frames(1)
	var ov := MapOverlay.load_file(sdir)
	var ovs := JSON.stringify(ov)
	check(ovs.contains("l_real"), "(F) the real edit is saved")
	check(not ovs.contains(FIG), "(F) no run figure is saved")
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).values()[0] if not (ov.get("levels", {}) as Dictionary).is_empty() else {}
	var ch: Dictionary = lv.get("change", {})
	check(not (ch.get("walls", {}) as Dictionary).has("w_door") and not (ch.get("lights", {}) as Dictionary).has("lamp"), "(F) the simulated door / lantern are not saved")
	var toks: Array = ((lv.get("add", {}) as Dictionary).get("tokens", []) as Array)
	check(toks.all(func(t: Dictionary) -> bool: return bool(t.get("hidden", false))), "(F) the reinforcement is saved hidden")
	var regs: Array = ((lv.get("add", {}) as Dictionary).get("regions", []) as Array)
	check(regs.all(func(r: Dictionary) -> bool: return not bool(r.get("revealed", false))), "(F) the area is saved unrevealed")
	var md5_f := _md5(sdir)
	ed.save_sync()
	eq(_md5(sdir), md5_f, "(F) save_sync writes the same")
	ed.stop_test_run()
	await frames(1)
	check(MapOverlay.same(ed.doc, before_f), "(F) after the run the document is as before it")
	eq(ed.hist.ur.get_version(), v1, "(F) no history step")
	ed.undo()
	check(ed.find("light", "l_real").is_empty(), "(F) the real edit is still undoable")
	ed.save_now(true)
	await frames(1)
	eq(_md5(sdir), md5_0, "(F) undone + saved: as at the start")

	# ---------------------------------------------------------------- G flow 'Test in the test run', test figure 'Try it'
	ed.set_tool("flow")
	var ft := ed.get_tool("flow")
	ft.call("pick_trigger", str(t_horn["id"]), true)
	await frames(2)
	var tb: Button = ed.panel.find_child("TestTrigger", true, false)
	check(tb != null and not tb.disabled, "(G) the flow's 'Test in the test run' is enabled")
	if tb != null:
		tb.pressed.emit()
	await frames(1)
	check(ed.is_test_running(), "(G) it starts the test run")
	check(_log_has(I18n.tf("Tried: “%s”", ["Horn"])) and not bool(ed.view.find_item("token", "t_r1").get("hidden", true)), "(G) … and runs the trigger")
	ed.stop_test_run()
	await frames(1)
	check(MapOverlay.same(ed.doc, before), "(G) ended: as before")
	ed.set_tool("testfig")
	var tf := ed.get_tool("testfig")
	tf.call("move_to", Vector2(1150, 500))
	await frames(2)
	var tryb: Button = ed.panel.find_child("TryTrigger_" + str(t_planks["id"]), true, false)
	check(tryb != null, "(G) the test figure offers 'Try it'")
	if tryb != null:
		tryb.pressed.emit()
	await frames(1)
	check(ed.is_test_running(), "(G) 'Try it' starts the test run")
	check(ed.dry_run.figures.has(SeDryRun.FIG_PREFIX + "test"), "(G) the test figure joins the run")
	eq(Store.v2(ed.view.find_item("token", SeDryRun.FIG_PREFIX + "test")["pos"]), Vector2(1150, 500), "(G) … where it stood")
	eq(str(ed.dry_run.call("_run_twin", {"id": FIG, "name": "x"}).get("id", "")), SeDryRun.FIG_PREFIX + "test", "(G) P8: 'Try it' names the run's own figure (its id in the run)")
	eq(ed.view.get_door_state("w_door"), Model.DOOR_OPEN, "(G) the trigger ran without asking")
	check(ed.view.find_item("token", FIG).is_empty(), "(G) the tool's own figure left with the tool")

	# ---------------------------------------------------------------- H hide, switch scene, free
	ed.visible = false
	await frames(1)
	check(not ed.is_test_running(), "(H) hiding the editor ends the run")
	check(MapOverlay.same(ed.doc, before), "(H) … everything as before")
	ed.visible = true
	await frames(1)
	# P8: quitting (close request) or leaving the workspace during the run ends it first (start fog marked unsaved
	# again and written by the save that follows)
	check(ed.start_test_run(), "(H) P8: a run for the quit check")
	ed.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(not ed.is_test_running(), "(H) P8: the close request ends the run")
	check(MapOverlay.same(ed.doc, before), "(H) P8: … everything as before")
	check(ed.start_test_run(), "(H) P8: a run for the workspace check")
	ed.call("_on_workspace_leaving")
	check(not ed.is_test_running(), "(H) P8: leaving the workspace ends the run")
	# ---------------------------------------------------------------- I smallest window (gate P6): banner + question fit
	var old_size := ed.size
	ed.size = Vector2(1100 - 56 - 1, 680)
	check(not ed.is_test_running(), "(I) no run left over")
	for lg: String in ["de", "en"]:
		I18n.setup(lg)
		ed.start_test_run()
		ed.dry_run.overlay.ask(t_planks, {"name": "Brom"}, {"areas": {"a_mid": "Bridge middle"}}, Callable(), Callable(), Callable())
		await frames(4)
		var hr := Rect2(Vector2.ZERO, ed.map_host.size)
		var bl := ed.map_host.find_child("RunBanner", true, false)
		check(bl != null and str((bl.find_children("*", "Label", true, false)[0] as Label).text) == I18n.t("Test run: triggers are tested without players – nothing is saved"), "(I) %s: banner text" % lg)
		for n: String in ["RunBanner", "EndTestRun", "RunAsk", "AskYes"]:
			var ctl: Control = ed.map_host.find_child(n, true, false)
			var r := Rect2(ctl.global_position - ed.map_host.global_position, ctl.size) if ctl != null else Rect2()
			check(ctl != null and hr.encloses(r), "(I) %s: %s inside the canvas %s at the smallest window" % [lg, n, str(r)])
		ed.stop_test_run()
		await frames(1)
	I18n.setup("en")
	ed.size = old_size
	await frames(1)
	check(MapOverlay.same(ed.doc, before), "(I) everything as before")

	ed.start_test_run()
	ed.dry_run.run_manual(str(t_horn["id"]))
	ed.open({"scene_id": sid2})
	await frames(2)
	check(not ed.is_test_running() and ed.scene.scene_id() == sid2, "(H) switching scenes ends it")
	eq(_transient(ed.doc), 0, "(H) nothing of it in the other scene")
	eq(_md5(sdir), md5_0, "(H) the first scene's overlay unchanged")
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.start_test_run(), "(H) start again")
	ed.dry_run.run_manual(str(t_horn["id"]))
	ed.mark_dirty()   # PREDELETE writes the overlay
	ed.queue_free()
	await frames(3)
	# (the scene was reopened from disk in between: JSON numbers come back as floats, so compare the content)
	check(MapOverlay.same(MapOverlay.load_file(sdir), ov_0), "(H) freeing the editor during the run writes the scene as it was")
	check(not FileAccess.get_file_as_string(MapOverlay.path(sdir)).contains(FIG), "(H) … without a run figure")
	eq(FileAccess.get_md5(sdir.path_join("scene.json")), json_0, "(H) scene.json untouched")
	print("scene_dryrun_test: %d checks, %d failures" % [checks, failures])
