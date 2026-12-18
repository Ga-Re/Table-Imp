extends SeTool
## Test run ("Probelauf", package P6) — no rail row: the top bar's "Test run" (SceneEditorView.start_test_run), the
## flow's "Test in the test run" and the test figure's "Try it" switch to it; choosing any other tool, Esc, another
## scene or hiding the editor ends the run (SeDryRun.stop: everything back, nothing saved, no undo step).
##
## Map: drag a figure of the run (party on the start points, the test figure) — dropping it fires "area entered" as in
## play; a click on a door opens / closes it. Areas are outlined, the ones with triggers carry their lightning badge.
## Panel: figures (show), events (round − / +, combat starts / ends, time of day), triggers by hand, every trigger's
## state with "Now" (run it whatever its state), the event log; footer "Start over" · "End test run".

var _drag_id := ""
var _drag_pos := Vector2.ZERO
var _queued := false


func run() -> SeDryRun:
	return se().dry_run


func panel_info() -> String:
	return I18n.t("Nothing is saved: move the figures, step through the rounds and watch what the triggers do.")


func panel_head() -> Dictionary:
	var r := run()
	var badge := I18n.tf("Round %d", [r.round_no]) if r.in_combat else ""
	return {"icon": "circle-play", "title": I18n.t("Test run"), "info": panel_info(), "badge": badge, "badge_color": COL_ENEMY}


func hint() -> String:
	return I18n.t("Test run – drag the figures, step through the rounds · nothing is saved · Esc: end")


func chip() -> Dictionary:
	return {"title": I18n.t("Test run"), "color": COL_TRIGGER,
		"text": I18n.t("Drag the figures – triggers react as in play · click a door: open / close · Esc: end")}


func panel_follows_doc() -> bool:
	return false


func refresh_panel() -> void:
	_queue()


func activate() -> void:
	if not run().changed.is_connected(_queue):
		run().changed.connect(_queue)
	run().start()


func deactivate() -> void:
	cancel()
	if run().changed.is_connected(_queue):
		run().changed.disconnect(_queue)
	run().stop()


func cancel_gesture() -> bool:
	return cancel()


func cancel() -> bool:
	if _drag_id.is_empty():
		return false
	view.end_token_drag(_drag_id, false)
	_drag_id = ""
	redraw()
	return true


func _queue() -> void:
	if _queued:
		return
	_queued = true
	(func() -> void:
		_queued = false
		if ed.tool == self and run().running:
			ed.rebuild_options()
			ed.refresh_hint()
		redraw()).call_deferred()

# ================================================================ map

func _figure_at(p: Vector2) -> String:
	var id := view.token_at(p)
	return id if run().figures.has(id) else ""


func on_press(p: Vector2, _m: Dictionary) -> void:
	var id := _figure_at(p)
	if not id.is_empty() and view.begin_token_drag(id):
		_drag_id = id
		_drag_pos = p
		return
	var door := view.door_at(p)
	if not door.is_empty():
		var before := view.get_door_state(door)
		var after := view.toggle_door(door)
		if after != before:
			run().add_log("door-open", I18n.t("Door opened") if after == Model.DOOR_OPEN else I18n.t("Door closed"),
				str(view.find_item("wall", door).get("name", "")), COL_STATE, "door")
		else:
			run().add_log("lock", I18n.t("The door is locked."), "", AppTheme.MUTED, "door")


func on_move(p: Vector2, m: Dictionary) -> void:
	if _drag_id.is_empty():
		return
	_drag_pos = view.drag_token(_drag_id, p, ed.snap_on and not mod(m, "alt"))
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _drag_id.is_empty():
		return
	var id := _drag_id
	_drag_id = ""
	view.end_token_drag(id, true)   # move_token → token_moved → areas entered (SeDryRun)
	redraw()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	return true   # no context menu while testing


func draw(ci: MapDrawNode) -> void:
	if not run().running:
		return
	for r: Variant in doc().get("regions", []):
		if r is Dictionary:
			SeFlowCanvas.draw_area(self, ci, r, false)
	SeFlowCanvas.draw_badges(self, ci, rec().get("triggers", []) if rec().get("triggers") is Array else [])
	for id in run().figures:
		var t := view.find_item("token", id)
		if t.is_empty():
			continue
		var at := _drag_pos if id == _drag_id else Store.v2(t.get("pos", [0, 0]))
		ci.draw_arc(at, cell() * maxf(0.5, Store.f(t.get("size", 1.0), 1.0) * 0.5) + 3.0 * px(), 0.0, TAU, 40,
			Color(COL_TRIGGER, 0.9), 2.0 * px(), true)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	var r := run()
	if not r.running:
		note(box, I18n.t("The test run has ended."))
		return
	var names := SceneFlow.names_from(rec(), doc())
	_figures(box)
	_events(box)
	_manual(box)
	_triggers(box, names)
	_log(box)
	var restart := UI.button(I18n.t("Start over"), "rotate-ccw", func() -> void: r.restart(), "Flat",
		I18n.t("Everything back to the start of the scene and a new test run"))
	restart.name = "RestartRun"
	var end := UI.button(I18n.t("End test run"), "circle-stop", func() -> void: se().stop_test_run(), "",
		I18n.t("Ends the test run – everything is as before"))
	end.name = "EndRun"
	end.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	se().panel.set_footer(UI.flow([restart, end], 8))   # (wraps in the smallest window)


func _figures(box: VBoxContainer) -> void:
	var r := run()
	var s := section(box, I18n.t("Figures"), str(r.figures.size()))
	s.name = "RunFigures"
	for id in r.figures:
		var t := r.figure(id)
		if t.is_empty():
			continue
		var p := Store.v2(t.get("pos", [0, 0]))
		var areas := SeSight.areas_here(doc(), p).map(func(a: Dictionary) -> String: return str(a["name"]))
		var sub := I18n.tf("in “%s”", [", ".join(PackedStringArray(areas))]) if not areas.is_empty() else ""
		var show := UI.button(I18n.t("Show##map"), "", func() -> void: view.center_on(p), "Flat")
		var rw := row(s, "person-standing", str(t.get("name", "")), sub, [show], COL_PC)
		rw.name = "Fig_" + id
	note(s, I18n.t("Drag a figure into an area – its triggers react when you let go."))


func _events(box: VBoxContainer) -> void:
	var r := run()
	var s := section(box, I18n.t("Events"))
	s.name = "RunEvents"
	var dec := UI.icon_button("minus", I18n.t("Round back (fires nothing)"), func() -> void: r.set_round(r.round_no - 1), 16)
	dec.name = "RoundDec"
	dec.disabled = r.round_no <= 1
	var lbl := UI.label(I18n.tf("Round %d", [r.round_no]) if r.round_no > 0 else I18n.t("No combat"), "")
	lbl.name = "RoundLabel"
	lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var inc := UI.icon_button("plus", I18n.t("Next round"), func() -> void: r.next_round(), 16)
	inc.name = "RoundInc"
	var stepper := UI.panel(UI.margin(UI.hbox([dec, lbl, inc], 6), 0, 6, 3), "Inset")
	stepper.name = "RoundStepper"
	s.add_child(stepper)
	var cs := UI.button(I18n.t("Combat starts##button"), "swords", func() -> void: r.set_combat(true), "Flat")
	cs.name = "CombatStart"
	cs.disabled = r.in_combat
	var ce := UI.button(I18n.t("Combat ends##button"), "flag", func() -> void: r.set_combat(false), "Flat")
	ce.name = "CombatEnd"
	ce.disabled = not r.in_combat
	s.add_child(UI.flow([cs, ce], 6))
	var items: Array = []
	for p: String in SceneFlow.PHASES:
		items.append([SceneFlow.phase_label(p), p])
	var seg := segmented(items, r.phase, func(v: Variant) -> void: r.set_phase(str(v)), "Phase")
	seg.tooltip_text = I18n.t("Time of day: the map's light changes and “Time of day” triggers fire")
	s.add_child(seg)


func _manual(box: VBoxContainer) -> void:
	var r := run()
	var list: Array = r.runner.manual_triggers() if r.runner != null else []
	var s := section(box, I18n.t("By hand"), str(list.size()))
	s.name = "RunManual"
	if list.is_empty():
		note(s, I18n.t("No trigger waits for its button."))
		return
	for t: Dictionary in list:
		var id := str(t.get("id", ""))
		var b := UI.button(I18n.t("Trigger##verb"), "hand", func() -> void: r.run_manual(id), "Flat")
		b.name = "Run_" + id
		var due := r.runner.due.has(id)
		var rw := row(s, "hand", str(t.get("name", "")), I18n.t("ready – its condition happened") if due else SceneFlow.describe_when(t),
			[b], COL_TRIGGER)
		rw.name = "Manual_" + id


func _triggers(box: VBoxContainer, names: Dictionary) -> void:
	var r := run()
	var list: Array = r.runner.triggers if r.runner != null else []
	var s := section(box, I18n.t("Triggers"), str(list.size()))
	s.name = "RunTriggers"
	if list.is_empty():
		note(s, I18n.t("This scene has no triggers yet – the flow (A) adds them."))
		return
	for t: Dictionary in list:
		var id := str(t.get("id", ""))
		var st := r.trigger_state(t)
		var now := UI.button(I18n.t("Now##trigger"), "zap", func() -> void: r.force(id), "Flat", I18n.t("Runs it now, whatever its conditions and state"))
		now.name = "Force_" + id
		var sub := "%s · %s" % [_state_label(st), SceneFlow.describe_when(t, names)]
		var rw := row(s, "zap", str(t.get("name", "")), sub, [now], COL_TRIGGER if st in ["ready", "due", "asked"] else AppTheme.FAINT)
		rw.name = "RunTrigger_" + id
		rw.set_meta("state", st)


static func _state_label(st: String) -> String:
	match st:
		"fired":
			return I18n.t("fired")
		"used":
			return I18n.t("used up")
		"never":
			return I18n.t("never in this scene")
		"off":
			return I18n.t("switched off")
		"due":
			return I18n.t("ready by hand")
		"asked":
			return I18n.t("asks")
	return I18n.t("ready")


func _log(box: VBoxContainer) -> void:
	var r := run()
	var s := section(box, I18n.t("Log"), str(r.entries.size()))
	s.name = "RunLog"
	var n := 0
	for i in range(r.entries.size() - 1, -1, -1):
		var e: Dictionary = r.entries[i]
		var rw := row(s, str(e.get("icon", "circle-dot")), str(e.get("text", "")), str(e.get("sub", "")), [], e.get("color", AppTheme.MUTED))
		rw.name = "Log_%d" % n
		rw.tooltip_text = str(e.get("text", "")) + ("\n" + str(e["sub"]) if not str(e.get("sub", "")).is_empty() else "")
		n += 1
