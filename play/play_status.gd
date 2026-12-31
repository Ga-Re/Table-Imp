class_name PlayStatus
extends StatusBar
## The status bar of Play: what the running game says about itself. The hint comes from PlayView (_update_hint).

const TICK := 5.0                            # the clock and the length of the session are read this often

var _pv: PlayView
var _tick := Timer.new()


func setup_play(pv: PlayView) -> PlayStatus:
	_pv = pv
	setup("play", [
		{"id": "grid", "title": tr("Warning about an estimated grid"), "icon": "triangle-alert", "rank": 0, "action": pv.explain_grid},
		{"id": "turn", "title": tr("What to think of in this turn"), "icon": "bell", "rank": 0, "action": pv.workspace().reveal.bind("initiative")},
		{"id": "break", "title": tr("Break that is left"), "icon": "timer", "rank": 0, "sample": tr("Break %s") % "88:88", "action": pv.workspace().reveal.bind("tv")},
		{"id": "round", "title": tr("Round of the fight"), "icon": "swords", "rank": 3, "off": true,
			"action": pv.workspace().reveal.bind("initiative")},
		{"id": "selection", "title": tr("What is selected"), "icon": "mouse-pointer-2", "rank": 2, "tip": tr("Show it in the middle of the map"), "action": _to_selection},
		{"id": "music", "title": tr("Music that plays"), "icon": "music", "rank": 5, "action": pv.workspace().reveal.bind("sound")},
		{"id": "roll", "title": tr("Last roll"), "icon": "dices", "rank": 3, "action": DiceTray.toggle},
		{"id": "phones", "title": tr("Connected phones"), "icon": "users", "rank": 5, "action": func() -> void: RemotePanel.open_qr_dialog(self)},
		{"id": "played", "title": tr("Length of the session"), "icon": "timer", "rank": 4, "tip": tr("So long you have played in this session"),
			"action": pv.workspace().reveal.bind("log")},
		{"id": "clock", "title": tr("Time of day (real)"), "icon": "clock", "rank": 6},
		{"id": "cell", "title": tr("Cell under the pointer"), "rank": 7, "sample": tr("Cell %d, %d") % [888, 888]},
		{"id": "zoom", "title": tr("Zoom"), "icon": "zoom-in", "rank": 1,
			"node": StatusBar.zoom_box(func(factor: float) -> void: Play.get_view().zoom_at(Play.get_view().size * 0.5, factor),
				func() -> void: Play.get_view().fit(), tr("Fit the whole map (⇧1)"))},
	])
	set_state("ok", tr("Saved"), tr("Play saves every change by itself after a moment."))
	_tick.wait_time = TICK
	_tick.autostart = true
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	return self


func _ready() -> void:
	Play.selection_changed.connect(_on_selection.unbind(1))
	Play.selection_set_changed.connect(_on_selection)
	Play.tokens_changed.connect(_on_selection)
	Play.items.selection_changed.connect(_on_selection)
	Play.initiative_changed.connect(_on_round)
	Campaigns.changed.connect(func(kind: String, _id: String) -> void:
		if kind == "character":
			_on_round())
	Play.audio.changed.connect(_on_music)
	Play.recess.changed.connect(_on_break)
	Remote.clients_changed.connect(_on_phones)
	Remote.status_changed.connect(_on_phones)
	DiceTray.hub().rolled.connect(_on_roll)
	SessionLog.live_changed.connect(_on_tick)
	Play.get_view().view_changed.connect(_on_zoom)
	Play.get_view().map_input.connect(_on_pointer)
	refresh()


func refresh() -> void:
	_on_selection()
	_on_round()
	_on_music()
	_on_break()
	_on_phones()
	_on_tick()
	_on_zoom()
	if not DiceTray.hub().history.is_empty():
		_on_roll(DiceTray.hub().history[-1])


## "Mira · HP 26/26", "3 figures", "2 pictures".
static func selection_text() -> String:
	if not Play.has_map():
		return ""
	var tokens := Play.selected_tokens.size()
	var pictures := Play.items.selected.size()
	if tokens + pictures == 0:
		return ""
	if tokens + pictures == 1:
		if pictures == 1:
			return PlayItems.title(Play.items.find(str(Play.items.selected[0])))
		var t := Play.find_token(str(Play.selected_tokens[0]))
		if t.is_empty():
			return ""
		var bits := PackedStringArray([str(t.get("name", "Token"))])
		if Store.i(t.get("hp_max", 0)) > 0:
			bits.append(I18n.t("HP %d/%d") % [Store.i(t.get("hp", 0)), Store.i(t.get("hp_max", 0))])
		if bool(t.get("hidden", false)):
			bits.append(I18n.t("hidden"))
		return " · ".join(bits)
	var parts := PackedStringArray()
	if tokens > 0:
		parts.append(I18n.t("%d tokens") % tokens if tokens != 1 else I18n.t("1 token"))
	if pictures > 0:
		parts.append(I18n.t("%d pictures") % pictures if pictures != 1 else I18n.t("1 picture"))
	return " + ".join(parts)


func _on_selection() -> void:
	put("selection", selection_text())


func _to_selection() -> void:
	var at: Variant = null
	if not Play.selected_tokens.is_empty():
		at = Play.find_token(str(Play.selected_tokens[0])).get("pos")
	elif not Play.items.selected.is_empty():
		at = Play.items.find(str(Play.items.selected[0])).get("pos")
	if at != null:
		Play.get_view().center_on(Store.v2(at))


func _on_round() -> void:
	var fight := Play.is_running() and Play.initiative.in_combat()
	put("round", tr("Round %d") % Play.initiative.round_no if fight else "")
	var note := PlayTurnFollow.note_of(Play.initiative.current() if fight else {})
	put("turn", note["text"], {"tip": note["tip"], "color": AppTheme.WARNING if note["urgent"] else AppTheme.TEXT, "icon": "bell"})


func _on_break() -> void:
	var b := Play.recess
	put("break", "" if not b.running() else (tr("Break %s") % PlayBreak.clock(b.left()) if b.left() > 0 else tr("Break is over")),
		{"color": AppTheme.WARNING if b.left() <= 60 else AppTheme.TEXT})


func _on_music() -> void:
	var m := Play.audio.music
	put("music", str(Library.get_item(m.current()).get("name", "")) if not m.current().is_empty() else "",
		{"icon": "pause" if m.is_paused() else "music"})


func _on_phones() -> void:
	put("phones", str(Remote.clients().size()) if Remote.is_running() else "")


func _on_roll(res: Dictionary) -> void:
	if bool(res.get("ok", false)):
		var what := str(res.get("label", "")) if not str(res.get("label", "")).is_empty() else str(res.get("notation", ""))
		put("roll", str(res.get("total", "")), {"tip": "%s: %s" % [what, res.get("breakdown", "")] if not what.is_empty() else tr("Last roll")})


func _on_tick() -> void:
	put("clock", Time.get_time_string_from_system().left(5))
	var live := SessionLog.live()
	var mins := JournalStore.played_minutes(SessionLog.get_log(live.campaign_id, live.session_id)) if not live.is_empty() else 0
	put("played", tr("%d:%02d h") % [mins / 60, mins % 60] if not live.is_empty() else "")


func _on_zoom() -> void:
	set_zoom(roundi(Play.get_view().get_zoom() * 100.0))


func _on_pointer(event: InputEvent, at: Vector2) -> void:
	if event is InputEventMouseMotion and wants("cell"):
		var c := MapGeo.cell_of(at, Play.get_view().get_grid())
		put("cell", tr("Cell %d, %d") % [c.x, c.y])
