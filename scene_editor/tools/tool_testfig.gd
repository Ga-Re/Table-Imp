extends SeTool
## Test figure (X, user decision 9) — a figure the GM puts into the scene to see what a character there would see, which
## light falls on it, what it hears and which triggers would fire. It is NEVER saved and never an undo step:
##
##   * a transient pc token (id SceneEditorView.TRANSIENT_PREFIX) on the shown level, put into the document with the
##     view's own token API (no history, no dirty flag); SeSceneState strips it from every save, so even an autosave
##     while it stands there writes the overlay as without it
##   * while the tool is active the VIEW's fog shows vision (SeFogGuard: the document's fog settings stay untouched);
##     leaving the tool takes the figure out (every level), restores the explored fog of every level it looked at and
##     the fog settings, ends the player view if the tool turned it on and stops listening
##   * leaving = choosing another tool, Esc, another scene, closing / freeing the editor (load_doc → deactivate)
##
## Map: click = put the figure there, drag = move it (vision, light and sound follow live), arrow keys = one cell,
## ⌥ = no snapping. Panel: the figure (vision range, darkvision, carried light, size, player view, listen), "From its
## place" (light level, figures it sees, sounds it hears, areas it stands in) and "Triggers here" with "Try it" (runs
## the trigger in the test run, SceneEditorView.test_trigger).

const FIG_ID := SceneEditorView.TRANSIENT_PREFIX

## Settings of the figure (kept while the editor lives, also across scenes).
const READOUT_MS := 100

var vision_range := 0.0
var darkvision := 0.0
var light := "none"
var bright := 4.0
var dim := 8.0
var size := 1.0
var listen := true
## Where it stands (map px; INF = not placed yet: it appears in the middle of the view).
var pos := Vector2.INF

var _doc: Dictionary = {}          # the document the figure was put into (is_same)
var _scene := ""                   # its scene (the position is forgotten in another scene)
var _guard: SeFogGuard
var _drag := false
var _drag_off := Vector2.ZERO
var _preview_by_tool := false
var _readout_box: VBoxContainer
var _triggers_box: VBoxContainer
var _readouts_queued := false
var _readouts_later := false
var _readouts_at := -1000000      # ticks (ms) of the last readout


func _init_tool() -> void:
	_guard = SeFogGuard.new(ed)


func panel_info() -> String:
	return I18n.t("Place a figure to test sight, light, fog, sounds and triggers. It is never saved.")


func hint() -> String:
	return I18n.t("Test figure – sight, light, sounds and triggers from its place · never saved · Esc: done")


func chip() -> Dictionary:
	return {"title": I18n.t("Test figure"), "color": Color(SeSight.FIGURE_COLOR),
		"text": I18n.t("Click: put the figure there · drag: move it · arrow keys: one cell · never saved")}


## The panel keeps its fields (spin boxes); readouts are refreshed in place.
func panel_follows_doc() -> bool:
	return false


func refresh_panel() -> void:
	_queue_readouts()

# ================================================================ life cycle

func activate() -> void:
	if doc().is_empty():
		return
	if _scene != se().scene.scene_id():
		pos = Vector2.INF
	_scene = se().scene.scene_id()
	_guard.start()
	_put()
	_sync_audio()


func deactivate() -> void:
	cancel()
	cleanup()


## Take the figure out (every level), restore fog and view settings. Safe to call twice and after the document was
## replaced (then only the bookkeeping is reset).
func cleanup() -> void:
	var same := not _doc.is_empty() and is_same(ed.doc, _doc) and is_instance_valid(view)
	if same:
		_remove_everywhere()
		if _preview_by_tool and view.is_player_preview():
			ed.set_player_preview(false)
		view.clear_listener()
		view.set_audio_active(false)
	_preview_by_tool = false
	_guard.stop(same)
	_doc = {}
	_readout_box = null
	_triggers_box = null
	redraw()


func on_doc_changed() -> void:
	# a level switch / an undo that rebuilt the view: the figure stays on the shown level
	if _doc.is_empty() or not is_same(ed.doc, _doc):
		return
	if view.find_item("token", FIG_ID).is_empty():
		_remove_everywhere()
		_put()
	_queue_readouts()


func cancel() -> bool:
	if _drag:
		_drag = false
		redraw()
		return true
	return false

# ================================================================ the figure

## The figure's token in the document ({} = not placed).
func figure() -> Dictionary:
	return view.find_item("token", FIG_ID) if not doc().is_empty() else {}


func _settings() -> Dictionary:
	return {"id": FIG_ID, "name": I18n.t("Test figure"), "pos": pos, "vision_range": vision_range, "darkvision": darkvision,
		"light": light, "bright": bright, "dim": dim, "size": size}


func _put() -> void:
	if doc().is_empty():
		return
	if pos == Vector2.INF or not Rect2(Vector2.ZERO, view.get_map_size()).has_point(pos):
		pos = _snap_to(view.get_center(), {})
	_doc = ed.doc
	var t := figure()
	var d := SeSight.figure_token(_settings())
	if t.is_empty():
		view.add_token(d)
	else:
		for k: String in d:
			t[k] = d[k]
		view.update_token(FIG_ID)
	_sync_audio()
	_queue_readouts()
	redraw()


## The figure everywhere out of the document (the shown level and every stored level).
func _remove_everywhere() -> void:
	if not view.find_item("token", FIG_ID).is_empty():
		view.remove_token(FIG_ID)
	for lid in MapLevels.ids(ed.doc):
		if lid == MapLevels.active_id(ed.doc):
			continue
		var data := MapLevels.data_of(ed.doc, lid)
		var list: Variant = data.get("tokens")
		if list is Array:
			for i in range((list as Array).size() - 1, -1, -1):
				var it: Variant = (list as Array)[i]
				if it is Dictionary and str((it as Dictionary).get("id", "")).begins_with(SceneEditorView.TRANSIENT_PREFIX):
					(list as Array).remove_at(i)


## Move the figure (no history; vision, light and sound follow).
func move_to(p: Vector2, gesture: bool = false) -> void:
	pos = p
	if ed.tool != self or doc().is_empty():
		return   # (not on the map now: it stands there when the tool is chosen next)
	if figure().is_empty():
		_put()
	view.move_token(FIG_ID, p)
	_sync_audio()
	_queue_readouts(gesture)
	redraw()


## Change a setting of the figure (vision_range, darkvision, light, bright, dim, size, listen).
func set_option(key: String, value: Variant) -> void:
	set(key, value)
	if key == "listen":
		_sync_audio()
		return
	if not figure().is_empty():
		_put()
	if key == "light" and is_instance_valid(_readout_box):
		ed.rebuild_options()   # the custom light fields come / go


## The figure as the test run takes it over ({} = not placed in this scene).
func run_figure() -> Dictionary:
	if pos == Vector2.INF or _scene != se().scene.scene_id():
		return {}
	return SeSight.figure_token(_settings())


## Player view (the TV's fog) on / off — the tool's own switch; leaving the tool ends a player view it started.
func set_player_view(on: bool) -> void:
	_preview_by_tool = on
	ed.set_player_preview(on)
	redraw()


func _sync_audio() -> void:
	if figure().is_empty():
		return
	view.set_audio_active(listen and ed.is_visible_in_tree())
	if listen:
		view.set_listener(pos)
	else:
		view.clear_listener()


func _snap_to(p: Vector2, m: Dictionary) -> Vector2:
	if not ed.snap_on or mod(m, "alt"):
		return p
	return view.snap_center(p, size)

# ================================================================ map input

func _hit(p: Vector2) -> bool:
	var t := figure()
	if t.is_empty():
		return false
	return Store.v2(t.get("pos", [0, 0])).distance_to(p) <= cell() * maxf(0.5, size * 0.5) + 4.0 * px()


func on_press(p: Vector2, m: Dictionary) -> void:
	if _hit(p):
		_drag = true
		_drag_off = Store.v2(figure().get("pos", [0, 0])) - p
		return
	move_to(_snap_to(p, m))


func on_move(p: Vector2, m: Dictionary) -> void:
	if not _drag:
		return
	# ⇧ (as everywhere while dragging) or ⌥: no snapping
	var q := p + _drag_off if mod(m, "alt") or mod(m, "shift") or not ed.snap_on else _snap_to(p, m)
	if q.distance_to(pos) > 0.5:
		move_to(q, true)


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _drag:
		_drag = false
		_queue_readouts()
		redraw()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	return true   # no context menu: the figure is no map item


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if mod(m, "cmd") or figure().is_empty():
		return false
	var dir := Vector2.ZERO
	match e.keycode:
		KEY_LEFT:
			dir = Vector2.LEFT
		KEY_RIGHT:
			dir = Vector2.RIGHT
		KEY_UP:
			dir = Vector2.UP
		KEY_DOWN:
			dir = Vector2.DOWN
	if dir == Vector2.ZERO:
		return false
	move_to(pos + dir * cell(), e.is_echo())
	return true


func draw(ci: MapDrawNode) -> void:
	var t := figure()
	if t.is_empty():
		return
	var col := Color(SeSight.FIGURE_COLOR)
	var p := Store.v2(t.get("pos", [0, 0]))
	for poly in view.vision.polygons_of(FIG_ID):
		if poly.size() >= 3:
			var closed := poly.duplicate()
			closed.append(poly[0])
			ci.draw_polyline(closed, Color(col, 0.7), 1.5 * px(), true)
	ci.draw_arc(p, cell() * maxf(0.5, size * 0.5) + 3.0 * px(), 0.0, TAU, 40, Color(col, 0.95), 2.0 * px(), true)
	draw_label(ci, p, I18n.t("Test figure"), col.lightened(0.35))

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	_build_figure(box)
	var r := section(box, I18n.t("From its place"))
	r.name = "Readouts"
	_readout_box = UI.vbox([], 6)
	_readout_box.name = "ReadoutRows"
	r.add_child(_readout_box)
	var t := section(box, I18n.t("Triggers here"))
	t.name = "TriggersHere"
	_triggers_box = UI.vbox([], 6)
	_triggers_box.name = "TriggerRows"
	t.add_child(_triggers_box)
	var run := UI.button(I18n.t("Start the test run"), "circle-play", func() -> void: se().start_test_run(), "Flat",
		I18n.t("Tests the triggers of this scene without players – nothing is saved"))
	run.name = "StartTestRun"
	box.add_child(run)
	note(box, I18n.t("The test figure is never saved – leaving the tool takes it away and puts the fog back."))
	_fill_readouts()


func _build_figure(box: VBoxContainer) -> void:
	var f := section(box, I18n.t("Figure"))
	f.name = "Figure"
	var vr := UI.spin(0.0, 200.0, 1.0, vision_range, func(v: float) -> void: set_option("vision_range", v), I18n.t(" cells"))
	vr.name = "VisionRange"
	vr.tooltip_text = I18n.t("0 = unlimited (as far as walls and light allow)")
	f.add_child(UI.form_row(I18n.t("Vision range"), vr, UI.s(110)))
	var dv := UI.spin(0.0, 60.0, 1.0, darkvision, func(v: float) -> void: set_option("darkvision", v), I18n.t(" cells"))
	dv.name = "Darkvision"
	dv.tooltip_text = I18n.t("12 cells = 60 ft")
	f.add_child(UI.form_row(I18n.t("Darkvision"), dv, UI.s(110)))
	var items: Array = []
	for k: String in SeSight.CARRIED_ORDER:
		items.append([SeSight.carried_label(k), k])
	var lo := UI.option(items, light, func(v: Variant) -> void: set_option("light", str(v)))
	lo.name = "CarriedLight"
	lo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.add_child(UI.form_row(I18n.t("Carried light"), lo, UI.s(110)))
	if light == "custom":
		var b := UI.spin(0.0, 60.0, 1.0, bright, func(v: float) -> void: set_option("bright", v), I18n.t(" cells"))
		b.name = "LightBright"
		f.add_child(UI.form_row(I18n.t("Bright##light"), b, UI.s(110)))
		var d := UI.spin(0.0, 120.0, 1.0, dim, func(v: float) -> void: set_option("dim", v), I18n.t(" cells"))
		d.name = "LightDim"
		f.add_child(UI.form_row(I18n.t("Dim##light"), d, UI.s(110)))
	var sizes: Array = []
	for s: Array in SeSight.SIZES:
		sizes.append([I18n.t(str(s[1])), float(s[0])])
	var so := UI.option(sizes, size, func(v: Variant) -> void: set_option("size", float(v)))
	so.name = "FigureSize"
	so.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.add_child(UI.form_row(I18n.t("Size"), so, UI.s(110)))
	var pv := UI.toggle(I18n.t("Player view"), view.is_player_preview(), func(on: bool) -> void: set_player_view(on))
	pv.name = "PlayerView"
	pv.tooltip_text = I18n.t("Shows the map as the players see it on the TV (⇧P)")
	f.add_child(pv)
	var ls := UI.toggle(I18n.t("Listen here"), listen, func(on: bool) -> void: set_option("listen", on))
	ls.name = "Listen"
	ls.tooltip_text = I18n.t("Plays the sound sources as the figure hears them")
	f.add_child(ls)
	var centre := UI.button(I18n.t("To the middle of the view"), "crosshair", func() -> void: move_to(_snap_to(view.get_center(), {})), "Flat")
	centre.name = "FigureToCentre"
	var show := UI.button(I18n.t("Show##map"), "target", func() -> void: view.center_on(pos), "Flat")
	show.name = "ShowFigure"
	f.add_child(UI.flow([centre, show], 6))
	SeTool.narrow_options(f)


## Once per frame; while the figure is dragged or an arrow key is held, at most every READOUT_MS (the last place is always
## read: the release asks again, the timer ends the pause).
func _queue_readouts(gesture: bool = false) -> void:
	if _readouts_queued:
		return
	if gesture:
		var left := READOUT_MS - (Time.get_ticks_msec() - _readouts_at)
		if left > 0:
			if not _readouts_later and ed.is_inside_tree():
				_readouts_later = true
				ed.get_tree().create_timer(left / 1000.0).timeout.connect(func() -> void:
					_readouts_later = false
					_queue_readouts())
			return
	_readouts_queued = true
	(func() -> void:
		_readouts_queued = false
		_fill_readouts()).call_deferred()


## The readouts of the figure's place now (tests call this directly).
func readouts() -> Dictionary:
	var t := figure()
	if t.is_empty():
		return {}
	var p := Store.v2(t.get("pos", [0, 0]))
	var areas := SeSight.areas_here(doc(), p)
	var ids: Array = areas.map(func(a: Dictionary) -> String: return str(a["id"]))
	return {
		"light": SeSight.light_at(view, doc(), p),
		"visible": SeSight.visible_tokens(view, doc(), FIG_ID),
		"busy": SeSight.vision_busy(view),
		"audible": SeSight.audible(view, doc(), p),
		"areas": areas,
		"triggers": SeSight.triggers_here(rec().get("triggers", []) if rec().get("triggers") is Array else [], ids, t),
	}


func _fill_readouts() -> void:
	if not is_instance_valid(_readout_box) or not is_instance_valid(_triggers_box) or ed.tool != self:
		return
	_readouts_at = Time.get_ticks_msec()
	UI.clear(_readout_box)
	UI.clear(_triggers_box)
	var r := readouts()
	if r.is_empty():
		note(_readout_box, I18n.t("Click on the map to put the figure there."))
		return
	# light
	var lt: Dictionary = r["light"]
	var lvl := str(lt.get("level", "dark"))
	var src := str(lt.get("source", ""))
	var sub := src if not src.is_empty() else (I18n.t("No light reaches it") if lvl == "dark" else "")
	if lvl == "dark" and darkvision > 0.0:
		sub = I18n.tf("Darkvision: sees %d cells as in dim light", [int(darkvision)])
	var lr := row(_readout_box, str(SeSight.LEVEL_ICONS.get(lvl, "sun")), SeSight.level_label(lvl), sub, [], COL_STATE)
	lr.name = "LightLevel"
	lr.set_meta("level", lvl)
	# figures in sight
	var vis: Array = r["visible"]
	var names := PackedStringArray()
	for v: Dictionary in vis:
		names.append(str(v["name"]) + (" (" + I18n.t("hidden") + ")" if bool(v.get("hidden", false)) else ""))
	var vt := I18n.t("Sees no figure") if vis.is_empty() else (I18n.t("Sees 1 figure") if vis.size() == 1 else I18n.tf("Sees %d figures", [vis.size()]))
	if bool(r.get("busy", false)):
		vt = I18n.t("Sight is being computed …")
		# in the next frame: a deferred call would run in the same one again and again, and the sight never gets ready
		if ed.is_inside_tree() and not ed.get_tree().process_frame.is_connected(_queue_readouts):
			ed.get_tree().process_frame.connect(_queue_readouts, CONNECT_ONE_SHOT)
	var vr := row(_readout_box, "eye", vt, ", ".join(names), [], COL_PC)
	vr.name = "VisibleFigures"
	vr.set_meta("count", vis.size())
	# sounds
	var aud: Array = r["audible"]
	if aud.is_empty():
		var ar0 := row(_readout_box, "volume-x", I18n.t("Hears nothing"), "", [], COL_TRIGGER)
		ar0.name = "Audible"
		ar0.set_meta("count", 0)
	else:
		var bits := PackedStringArray()
		for a: Dictionary in aud.slice(0, 4):
			bits.append("%s %d %%%s" % [str(a["name"]), int(a["percent"]), (" · " + I18n.t("muffled")) if bool(a["muffled"]) else ""])
		var at := I18n.t("Hears 1 sound") if aud.size() == 1 else I18n.tf("Hears %d sounds", [aud.size()])
		var ar := row(_readout_box, "volume-2", at, " · ".join(bits), [], COL_TRIGGER)
		ar.name = "Audible"
		ar.set_meta("count", aud.size())
		ar.tooltip_text = "\n".join(bits)
	# areas
	var areas: Array = r["areas"]
	var an := PackedStringArray()
	for a: Dictionary in areas:
		an.append(str(a["name"]))
	var art := I18n.t("Stands in no area") if areas.is_empty() else (I18n.tf("Stands in “%s”", [an[0]]) if areas.size() == 1 else I18n.tf("Stands in %d areas", [areas.size()]))
	var arr := row(_readout_box, "pentagon", art, ", ".join(an) if areas.size() > 1 else "", [], COL_AREA)
	arr.name = "AreasHere"
	arr.set_meta("count", areas.size())
	# triggers
	var trig: Array = r["triggers"]
	if trig.is_empty():
		note(_triggers_box, I18n.t("No trigger reacts here. Triggers with “Area entered” fire when a figure steps into their area."))
		return
	var names_map := SceneFlow.names_from(rec(), doc())
	for t: Dictionary in trig:
		var id := str(t.get("id", ""))
		var tok := figure().duplicate(true)
		var tb := UI.button(I18n.t("Try it"), "zap", func() -> void: se().test_trigger(id, tok), "Flat",
			I18n.t("Runs this trigger in the test run – nothing is saved"))
		tb.name = "TryTrigger_" + id
		var sub_t := SceneFlow.mode_label(str(t.get("mode", "auto")))
		var then_text := SceneFlow.describe_then(t, names_map).replace("\n", " · ")
		if not then_text.is_empty():
			sub_t += " · " + then_text
		var tr_row := row(_triggers_box, "zap", str(t.get("name", "")), sub_t, [tb], COL_TRIGGER)
		tr_row.name = "Here_" + id
