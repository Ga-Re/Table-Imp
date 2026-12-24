class_name SeDryRun
extends RefCounted
## The test run ("Probelauf", package P6) of the scene editor: the scene's triggers react as in play, without players,
## on the editor's own MapView — and NOTHING of it is kept.
##
##   ed.dry_run.start() -> bool      snapshot of the document + the explored fog, party figures on the start points
##                                   (the campaign's characters in party order; the test figure joins when it was
##                                   placed), vision on (SeFogGuard), SceneFlowRunner with THIS object as its host,
##                                   "scene starts" fired
##   ed.dry_run.stop()               the document back to the snapshot in place (only what differs is refreshed in the
##                                   view), the fog of every visited level back, no history entry, the dirty flag as it was
##
## While it runs the editor refuses edits / undo (SceneEditorView), every save writes the SNAPSHOT (doc_to_save()) and
## the prep fog is not written (skipped writes are marked unsaved again after the stop). Events: figures moved on the
## map (areas entered, through MapView.token_moved), round stepper, combat starts / ends, time of day, manual triggers,
## "Try it" (force). Effects are simulated: doors, lights, sound sources, groups appearing (their figures unhidden),
## areas revealed (fog) change the shown map; read-aloud texts, handouts, traps and GM notes show as cards on the
## canvas (SeRunOverlay), music and sounds as toasts; a "With confirmation" trigger asks with the confirm bar of play.
## Everything lands in the event log (`entries`, newest last).

signal changed   # state / log changed (the panel refreshes)

const LOG_MAX := 80
## Id prefix of the run's figures (transient: never saved, see SceneEditorView.TRANSIENT_PREFIX).
const FIG_PREFIX := SceneEditorView.TRANSIENT_PREFIX + "_run_"
## Time of day → the environment the map gets in the run (EdOps.env_presets ids).
const PHASE_ENV := {"dawn": "dusk", "day": "day", "dusk": "dusk", "night": "night"}

var ed: SceneEditorView
var runner: SceneFlowRunner
var running := false
var round_no := 0
var in_combat := false
var phase := ""
## the event log: [{icon, text, sub, color, kind, round}] newest last
var entries: Array[Dictionary] = []
## ids of the run's figures (transient tokens)
var figures: Array[String] = []
var overlay: SeRunOverlay

var _doc: Dictionary = {}       # the editor's document the run belongs to (is_same)
var _snap: Dictionary = {}      # deep copy of the document at the start
var _level := ""                # the level shown at the start
var _guard: SeFogGuard
var _fog_skipped := false
var _names: Dictionary = {}


func _init(p_ed: SceneEditorView) -> void:
	ed = p_ed


## The document as it was when the run started ({} = not running) — what every save writes meanwhile.
func snapshot() -> Dictionary:
	return _snap if running else {}


## A prep fog write was skipped while running: it is marked unsaved again after the stop.
func skip_fog_write() -> void:
	_fog_skipped = true

# ================================================================ start / stop

func start() -> bool:
	if running:
		return true
	if ed.doc.is_empty() or not ed.scene.active():
		return false
	ed.hist.finish_held()
	if ed.hist.is_open():
		ed.hist.commit()
	ed.end_move(false)
	if not ed.sel.is_empty():
		ed.clear_selection()
	_doc = ed.doc
	_snap = ed.doc.duplicate(true)
	_level = MapLevels.active_id(ed.doc)
	running = true
	round_no = 0
	in_combat = false
	phase = ""
	entries.clear()
	figures.clear()
	_fog_skipped = false
	_guard = SeFogGuard.new(ed)
	_guard.start()
	var trig := SceneFlow.normalize_all((ed.record().get("triggers", []) as Array).duplicate(true) if ed.record().get("triggers") is Array else [])
	runner = SceneFlowRunner.new(self, trig, {})
	runner.state_changed.connect(_emit_changed)
	runner.trigger_ran.connect(_on_trigger_ran)
	_names = SceneFlow.names_from(ed.record(), ed.doc)
	ed.view.token_moved.connect(_on_token_moved)
	overlay = SeRunOverlay.new()
	overlay.setup(self)
	ed.map_host.add_child(overlay)
	_place_figures()
	add_log("circle-play", I18n.t("Test run started – nothing is saved"),
		I18n.t("Move the figures on the map – the triggers react as in play."), SeTool.COL_TRIGGER, "start")
	_report(runner.handle({"type": "scene_start"}))
	changed.emit()
	return true


## End the run: everything as it was (no history entry, dirty flag untouched).
func stop() -> void:
	if not running:
		return
	running = false
	var same := not ed.doc.is_empty() and is_same(ed.doc, _doc) and is_instance_valid(ed.view)
	_disconnect()
	if same:
		if MapLevels.active_id(ed.doc) != _level and MapLevels.has(ed.doc, _level) and ed.levels != null:
			ed.levels.switch_level(_level)
		restore_doc(ed, _snap)
		if not ed.sel.is_empty():
			ed.clear_selection()
	_guard.stop(same)
	_snap = {}
	_doc = {}
	figures.clear()
	if same and _fog_skipped:
		ed.mark_fog_dirty()
	_fog_skipped = false
	if same:
		ed.redraw()
	changed.emit()


## The editor goes away (PREDELETE): the runner and the canvas overlay are let go without touching the view (the
## document dies with it). The snapshot stays: a save of this same PREDELETE (MapEditorView writes the overlay) still
## writes the scene as it was before the run, whichever _notification runs first.
func abort() -> void:
	if not running:
		return
	_disconnect()
	if _guard != null:
		_guard.stop(false)


func _disconnect() -> void:
	if is_instance_valid(ed.view) and ed.view.token_moved.is_connected(_on_token_moved):
		ed.view.token_moved.disconnect(_on_token_moved)
	if runner != null:
		if runner.state_changed.is_connected(_emit_changed):
			runner.state_changed.disconnect(_emit_changed)
		if runner.trigger_ran.is_connected(_on_trigger_ran):
			runner.trigger_ran.disconnect(_on_trigger_ran)
		runner.host = null   # (breaks the runner ↔ host reference cycle)
		runner = null
	if overlay != null and is_instance_valid(overlay):
		overlay.queue_free()
	overlay = null


## Put `doc` back to `snap` IN PLACE (the editor, its history and the view keep their references): arrays per kind —
## unchanged items keep their dictionaries, changed / added / removed ones are refreshed in the view —, then the other
## keys (environment, fog settings, stored levels …). Returns the number of refreshed items.
static func restore_doc(p_ed: MapEditorView, snap: Dictionary) -> int:
	var doc := p_ed.doc
	var view := p_ed.view
	if doc.is_empty() or snap.is_empty():
		return 0
	var touched: Array = []
	var array_keys := {}
	for kind: String in MapView.ALL_ARRAYS:
		var key: String = MapView.ALL_ARRAYS[kind]
		array_keys[key] = true
		if not snap.has(key) and not doc.has(key):
			continue
		var cur: Array = doc.get(key, []) if doc.get(key) is Array else []
		var old: Array = snap.get(key, []) if snap.get(key) is Array else []
		if MapOverlay.same(cur, old):
			continue
		var by_id := {}
		for it: Variant in cur:
			if it is Dictionary:
				by_id[str((it as Dictionary).get("id", ""))] = it
		var out: Array = []
		var seen := {}
		for it: Variant in old:
			var id := str((it as Dictionary).get("id", "")) if it is Dictionary else ""
			seen[id] = true
			var c: Variant = by_id.get(id)
			if c != null and MapOverlay.same(c, it):
				out.append(c)
			else:
				out.append(it)
				touched.append([kind, id])
		for id: String in by_id:
			if not seen.has(id):
				touched.append([kind, id])
		if doc.get(key) is Array:
			(doc[key] as Array).assign(out)
		else:
			doc[key] = out
	var sections: Array[String] = []
	for key: Variant in snap.keys():
		if array_keys.has(str(key)):
			continue
		if not doc.has(key) or not MapOverlay.same(doc[key], snap[key]):
			doc[key] = snap[key]
			sections.append(str(key))
	for key: Variant in doc.keys():
		if not snap.has(key):
			doc.erase(key)
			sections.append(str(key))
	var known: Array[String] = ["environment", "fog", "levels"]
	if touched.size() > EdHistory.BULK or sections.any(func(k: String) -> bool: return not known.has(k)):
		view.rebuild()
	else:
		for e: Array in touched:
			view.update_item(str(e[0]), str(e[1]))
		if sections.has("environment"):
			view.update_environment()
		if sections.has("fog"):
			view.update_fog_settings()
	p_ed.set("_find_idx", {})
	return touched.size()

# ================================================================ figures

func _place_figures() -> void:
	var doc := ed.doc
	var lv := MapLevels.active_id(doc)
	var first := ed.figures.first_level()
	var sp: Array = ed.figures.start_points()
	var order: Array = ed.record().get("party_order", []) if ed.record().get("party_order") is Array else []
	var party := SceneFigures.party(ed.figures.campaign_id(), order)
	for i in sp.size():
		if not (sp[i] is Dictionary) or not SceneFigures.on_level(sp[i], lv, first):
			continue
		var t: Dictionary
		if i < party.size():
			t = Play.token_from_character(party[i])
		else:
			t = Model.token(I18n.tf("Figure %d", [i + 1]))
		t["id"] = FIG_PREFIX + str(i + 1)
		t["kind"] = "pc"
		t["hidden"] = false
		t["pos"] = Store.arr(Store.v2((sp[i] as Dictionary).get("pos", [0, 0])))
		(t.get_or_add("vision", {}) as Dictionary)["enabled"] = true
		add_figure(t)
	var tf := ed.get_tool("testfig")
	var test: Dictionary = tf.call("run_figure") if tf != null and tf.has_method("run_figure") else {}
	if not test.is_empty():
		test["id"] = FIG_PREFIX + "test"
		add_figure(test)
	if figures.is_empty():
		var one := SeSight.figure_token({"id": FIG_PREFIX + "test", "pos": ed.view.snap_center(ed.view.get_center(), 1.0)})
		add_figure(one)


## Put a figure (token dictionary with a FIG_PREFIX id) on the shown level.
func add_figure(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	if not id.begins_with(SceneEditorView.TRANSIENT_PREFIX) or figures.has(id):
		return
	ed.view.add_token(t)
	figures.append(id)


## The token dictionary of a run figure ({} = gone).
func figure(id: String) -> Dictionary:
	return ed.view.find_item("token", id) if running else {}


## The token an event of "the party" stands for (the first figure; {} = none).
func lead_token() -> Dictionary:
	for id in figures:
		var t := figure(id)
		if not t.is_empty():
			return _token_ref(t)
	return {}


## The run's own figure for a token from outside the run: the test figure of the tool (id TRANSIENT_PREFIX) stands in
## the run as FIG_PREFIX + "test" — "Try it" of the test figure then names the run's figure (its id, as it stands now).
func _run_twin(token: Dictionary) -> Dictionary:
	var tid := str(token.get("id", ""))
	if figures.has(tid) or not tid.begins_with(SceneEditorView.TRANSIENT_PREFIX):
		return token
	var twin := figure(FIG_PREFIX + "test")
	return twin if not twin.is_empty() else token


func _token_ref(t: Dictionary) -> Dictionary:
	return {"id": str(t.get("id", "")), "kind": str(t.get("kind", "pc")), "name": str(t.get("name", ""))}


## Move a run figure (the map tool calls it on drop; MapView.token_moved → areas entered).
func move_figure(id: String, p: Vector2) -> void:
	if running and figures.has(id):
		ed.view.move_token(id, p)

# ================================================================ events

func _on_token_moved(id: String, from: Vector2, to: Vector2) -> void:
	if not running or runner == null:
		return
	var t := ed.view.find_item("token", id)
	if t.is_empty():
		return
	for aid in SceneFlow.areas_entered(ed.doc, MapLevels.active_id(ed.doc), from, to):
		var ev := {"type": "enter_area", "area_id": aid, "token": _token_ref(t)}
		var text := SceneFlow.describe_event(ev, _names)
		add_log("footprints", text, "", SeTool.COL_AREA, "event")
		_report(runner.handle(ev), true)


## Round counter: a higher round fires "round reached" (also when the counter jumps).
func set_round(n: int) -> void:
	if not running:
		return
	n = maxi(0, n)
	var from := round_no
	if n == from:
		return
	round_no = n
	if n > from:
		var ev := {"type": "round", "round": n, "from": from}
		add_log("repeat", SceneFlow.describe_event(ev, _names), "", SeTool.COL_TRIGGER, "event")
		_report(runner.handle(ev), true)
	changed.emit()


func next_round() -> void:
	if not in_combat:
		set_combat(true)
		return
	set_round(round_no + 1)


func set_combat(on: bool) -> void:
	if not running or on == in_combat:
		return
	in_combat = on
	var ev := {"type": "combat_start" if on else "combat_end"}
	add_log("swords" if on else "flag", SceneFlow.describe_event(ev, _names), "", SeTool.COL_ENEMY, "event")
	_report(runner.handle(ev), true)
	if on and round_no < 1:
		set_round(1)
	elif not on:
		round_no = 0
	changed.emit()


## Time of day: the map's light follows (darkness of the matching environment preset), "time" triggers fire.
func set_phase(p: String) -> void:
	if not running or not SceneFlow.PHASES.has(p):
		return
	phase = p
	var want := str(PHASE_ENV.get(p, "day"))
	for pr: Dictionary in EdOps.env_presets():
		if str(pr["id"]) == want:
			var env: Dictionary = ed.doc.get_or_add("environment", {})
			for k: String in ["darkness", "ambient", "global_light"]:
				env[k] = pr[k]
			ed.view.update_environment()
	var ev := {"type": "time", "phase": p}
	add_log(str(SceneFlow.PHASE_ICONS.get(p, "sun")), SceneFlow.describe_event(ev, _names), "", SeTool.COL_STATE, "event")
	_report(runner.handle(ev), true)
	changed.emit()


## The button of a manual trigger (runs it whatever its mode).
func run_manual(trigger_id: String) -> void:
	if not running:
		return
	_report(runner.handle({"type": "manual", "trigger_id": trigger_id, "token": lead_token()}))
	changed.emit()


## Run a trigger now whatever its state ("Test in the test run", "Try it"). token {} = the first figure.
func force(trigger_id: String, token: Dictionary = {}) -> bool:
	if not running:
		return false
	var t := SceneFlow.find(runner.triggers, trigger_id)
	if t.is_empty():
		return false
	var tok := _token_ref(_run_twin(token)) if not token.is_empty() else lead_token()
	add_log("zap", I18n.tf("Tried: “%s”", [str(t.get("name", ""))]), I18n.t("Run by hand, whatever its conditions"), SeTool.COL_TRIGGER, "force")
	runner.run_trigger(t, tok, true)
	changed.emit()
	return true


## The GM's answer to a confirm question ("yes" | "later" | "never").
func answer(trigger_id: String, choice: String) -> void:
	if not running:
		return
	var t := SceneFlow.find(runner.triggers, trigger_id)
	var n := str(t.get("name", ""))
	match choice:
		"later":
			add_log("clock", I18n.tf("“%s”: later", [n]), I18n.t("The next time it asks again."), AppTheme.MUTED, "answer")
		"never":
			add_log("circle-x", I18n.tf("“%s”: never in this scene", [n]), "", AppTheme.MUTED, "answer")
	runner.answer(trigger_id, choice)
	changed.emit()


## Start over: everything back, then a fresh run.
func restart() -> void:
	if not running:
		return
	stop()
	start()


## The state of a trigger in this run: "ready" | "fired" | "used" | "never" | "off" | "due" | "asked".
func trigger_state(t: Dictionary) -> String:
	if runner == null:
		return "ready"
	var id := str(t.get("id", ""))
	if not bool(t.get("enabled", true)):
		return "off"
	if runner.never.has(id):
		return "never"
	if runner.pending.has(id):
		return "asked"
	if runner.due.has(id):
		return "due"
	if int(runner.fired.get(id, 0)) > 0:
		return "used" if bool(t.get("once", true)) else "fired"
	return "ready"


## What an event did; mark_last: an event that no trigger reacts to says so in its own log line.
func _report(results: Array, mark_last: bool = false) -> void:
	if results.is_empty() and mark_last and running and not entries.is_empty() and runner != null and not runner.busy():
		var last: Dictionary = entries.back()
		if str(last.get("sub", "")).is_empty():
			last["sub"] = I18n.t("No trigger reacts.")
	for r: Dictionary in results:
		if str(r.get("status", "")) == "pending":
			var t := SceneFlow.find(runner.triggers, str(r.get("trigger_id", ""))) if runner != null else {}
			add_log("circle-help", I18n.tf("“%s” is still asking", [str(t.get("name", ""))]), "", AppTheme.MUTED, "asked")
	changed.emit()


func _on_trigger_ran(t: Dictionary, results: Array) -> void:
	var failed := results.filter(func(r: Dictionary) -> bool: return not bool(r.get("ok", false))).size()
	var sub := SceneFlow.describe_then(t, _names).replace("\n", " · ")
	if failed > 0:
		sub += " · " + I18n.tf("%d effects could not be simulated", [failed])
	add_log("zap", I18n.tf("“%s” fires", [str(t.get("name", ""))]), sub, SeTool.COL_TRIGGER, "ran")


func _emit_changed() -> void:
	changed.emit()


func add_log(icon: String, text: String, sub: String = "", color: Color = Color(), kind: String = "") -> void:
	entries.append({"icon": icon, "text": text, "sub": sub, "color": color if color.a > 0.0 else AppTheme.MUTED, "kind": kind,
		"round": round_no})
	while entries.size() > LOG_MAX:
		entries.pop_front()
	changed.emit()

# ================================================================ host of the SceneFlowRunner (simulated effects)

func flow_read_aloud(text: String, t: Dictionary) -> void:
	_card("scroll", I18n.t("Read-aloud text"), text, str(t.get("name", "")))


func flow_handout(handout_id: String) -> void:
	var title := str((_names.get("handouts", {}) as Dictionary).get(handout_id, I18n.t("Handout")))
	var body := ""
	var fl := ed.get_tool("flow")
	if fl != null and "ops" in fl and fl.get("ops") != null:
		var note: Dictionary = (fl.get("ops") as SeFlowEdit).handout_note(handout_id)
		body = str(note.get("body", "")).strip_edges()
	_card("image", I18n.tf("Handout “%s”", [title]), body if not body.is_empty() else I18n.t("(no text)"),
		I18n.t("In play it is shown to the players."))


func flow_music(sound_id: String) -> void:
	var n := str((_names.get("sounds", {}) as Dictionary).get(sound_id, I18n.t("Music")))
	App.toast(I18n.tf("♪ Music “%s” would start", [n]), "info")


func flow_sound(sound_id: String) -> void:
	var n := str((_names.get("sounds", {}) as Dictionary).get(sound_id, I18n.t("Sound##noun")))
	App.toast(I18n.tf("♪ Sound “%s” would play", [n]), "info")


func flow_weather(kind: String, _way: String, _only_scene: bool) -> void:
	App.toast(I18n.tf("The weather would change to “%s”", [WeatherKinds.label(kind)]), "info")


func flow_map_sound(map_sound_id: String) -> void:
	var s := ed.view.find_item("sound", map_sound_id)
	if s.is_empty():
		add_log("volume-2", I18n.t("The sound source lies on another level – not shown here."), "", AppTheme.MUTED, "fx")
		return
	s["enabled"] = true
	ed.view.update_item("sound", map_sound_id)


func flow_light(light_id: String, on: bool) -> void:
	if ed.view.find_item("light", light_id).is_empty():
		add_log("lightbulb", I18n.t("The light lies on another level – not shown here."), "", AppTheme.MUTED, "fx")
		return
	ed.view.set_light_enabled(light_id, on)


func flow_door(door_id: String, state: int) -> void:
	if ed.view.find_item("wall", door_id).is_empty():
		add_log("door-open", I18n.t("The door lies on another level – not shown here."), "", AppTheme.MUTED, "fx")
		return
	ed.view.set_door_state(door_id, state)


func flow_trap(fx: Dictionary, t: Dictionary, token: Dictionary) -> void:
	var d := SceneFlow.describe_effect(fx, _names)
	var lines := PackedStringArray()
	var who := str(token.get("name", ""))
	if not who.is_empty():
		lines.append(I18n.tf("Hits %s", [who]))
	if not str(d.get("sub", "")).is_empty():
		lines.append(str(d["sub"]))
	if not str(d.get("detect", "")).is_empty():
		lines.append(str(d["detect"]))
	var dmg := str(fx.get("damage", "")).strip_edges()
	var actions: Array = []
	if not dmg.is_empty() and SceneFlow.is_dice(dmg):
		actions.append([I18n.t("Roll damage"), "dices", func() -> String:
			var r := DiceEngine.roll(dmg)
			var total := int(r.get("total", 0))
			add_log("dices", I18n.tf("Trap damage: %d", [total]), str(r.get("breakdown", "")), SeTool.COL_ENEMY, "roll")
			if bool(fx.get("half", true)):
				return I18n.tf("Damage: %d (half: %d)", [total, floori(total * 0.5)])
			return I18n.tf("Damage: %d", [total])])
	_card("triangle-alert", str(d.get("label", I18n.t("Trap"))), "\n".join(lines), str(t.get("name", "")), actions)


func flow_group_appears(group_id: String) -> void:
	var g := SceneFigures.group(ed.record(), group_id)
	var n := 0
	var lids := MapLevels.ids(ed.doc)
	if lids.is_empty():
		lids.append(MapLevels.active_id(ed.doc))
	for lid in lids:
		var shown := lid == MapLevels.active_id(ed.doc)
		for tk: Variant in MapLevels.data_of(ed.doc, lid).get("tokens", []):
			if tk is Dictionary and str((tk as Dictionary).get("group_id", "")) == group_id and bool((tk as Dictionary).get("hidden", false)):
				(tk as Dictionary)["hidden"] = false
				n += 1
				if shown:
					ed.view.update_token(str((tk as Dictionary).get("id", "")))
	add_log("users", I18n.tf("%d figures appear", [n]) if n != 1 else I18n.t("1 figure appears"), str(g.get("name", "")), SeTool.COL_ENEMY, "fx")
	if not g.is_empty() and bool(g.get("combat_on_appear", false)):
		set_combat(true)


func flow_start_combat(_t: Dictionary) -> void:
	set_combat(true)


func flow_reveal_area(area_id: String) -> void:
	if ed.view.find_item("region", area_id).is_empty():
		add_log("eye", I18n.t("The area lies on another level – not shown here."), "", AppTheme.MUTED, "fx")
		return
	ed.view.fog_reveal_region(area_id, true)


func flow_gm_note(text: String) -> void:
	_card("notebook-pen", I18n.t("Note for the GM"), text, "")


func flow_confirm(t: Dictionary, token: Dictionary, _on_yes: Callable, _on_later: Callable, _on_never: Callable) -> void:
	var id := str(t.get("id", ""))
	add_log("circle-help", I18n.tf("“%s” asks first", [str(t.get("name", ""))]), I18n.t("Answer in the question on the map."), SeTool.COL_TRIGGER, "asked")
	if overlay != null:
		overlay.ask(t, token, _names, func() -> void: answer(id, "yes"), func() -> void: answer(id, "later"), func() -> void: answer(id, "never"))
	# (the runner's own on_yes / on_later / on_never are reached through answer(), which also logs)


func flow_due(t: Dictionary, _token: Dictionary) -> void:
	add_log("hand", I18n.tf("“%s” is ready – run it by hand", [str(t.get("name", ""))]), "", SeTool.COL_TRIGGER, "due")


func _card(icon: String, title: String, text: String, sub: String = "", actions: Array = []) -> void:
	if overlay != null:
		overlay.card(icon, title, text, sub, actions)
