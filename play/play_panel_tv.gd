class_name PlayTvPanel
extends PlayPanel
## Panel "Player display" (31 Dec 2026: the tabs "TV" and "Players' picture" in one): on top the very picture the
## players see with its state and the switches, below everything that is set for it, in sections that fold. The quick
## things are in the menu of the button beside the scene tabs too (PlayTvButton, PlayTvMenu); the parts are shared.

const FOLDS := "play_tv_folds"           # setting: {section: open}
const OPEN_FIRST := ["view", "screen"]

var _body: VBoxContainer
var _built := false
var _picture: PlayMonitor.Picture
var _dot: PlayTvMenu.Dot
var _state: Label
var _hint: Label
var _go: Button
var _open_btn: Button
var _now: VBoxContainer                  # what changes with every state: switches, changes at once
var _pause: VBoxContainer
var _monitor: VBoxContainer
var _status: Label
var _calib: Label
var _mode: OptionButton
var _zoom: HSlider
var _zoom_row: Collapsible
var _rot: HBoxContainer
var _embers: HSlider
var _res: OptionButton
var _res_hint: Label


func setup() -> void:
	Play.state_changed.connect(invalidate)
	Play.tv_changed.connect(invalidate)
	Play.scene_changed.connect(invalidate)
	Play.presentation.changed.connect(invalidate)
	_body = UI.vbox([], 10)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.scroll(_body))


func rebuild() -> void:
	if not _built:
		_built = true
		_build()
	_sync()


func _build() -> void:
	_picture = PlayMonitor.Picture.new()
	_picture.name = "Picture"
	_picture.resized.connect(_fit_picture)
	_dot = PlayTvMenu.Dot.new()
	_dot.custom_minimum_size = UI.sv(12, 12)
	_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_state = PlayPanel.title_label("")
	_state.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_state.theme_type_variation = "Bold"
	_hint = UI.muted("", true)
	_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_go = UI.primary("", "cast", func() -> void: Play.presentation.publish())
	_go.name = "Present"
	_go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_open_btn = UI.button("", "cast", PlayTvMenu.toggle_window)
	_open_btn.name = "Toggle"
	_now = UI.vbox([], 10)
	_body.add_child(_picture)
	_body.add_child(UI.vbox([UI.hbox([_dot, _state], 8), _hint], 2))
	_body.add_child(UI.flow([_go, _open_btn], 6))
	_body.add_child(_now)
	_fold("view", tr("What the players see"), _build_view())
	_fold("screen", tr("Screen and size"), _build_screen())
	_fold("over", tr("On top of the picture"), _build_overlays())
	_pause = UI.vbox([], 8)
	_fold("pause", tr("Pause and black"), UI.vbox([_pause, _black_text()], 10))
	_monitor = UI.vbox([], 8)
	_fold("monitor", tr("Control picture for you"), _monitor)
	# tablet remote + player phones (owned by remote/)
	_fold("phones", tr("Phones and tablet"), RemotePanel.new())


func _fold(key: String, title: String, content: Control) -> void:
	var saved: Dictionary = App.get_setting(FOLDS, {})
	var f := UI.fold(title, UI.margin(content, 0, 4, 6), bool(saved.get(key, key in OPEN_FIRST)), func(open: bool) -> void:
		var all: Dictionary = (App.get_setting(FOLDS, {}) as Dictionary).duplicate()
		all[key] = open
		App.set_setting(FOLDS, all))
	f.name = "Fold_" + key
	_body.add_child(UI.sep())
	_body.add_child(f)


## The picture is as wide as the panel and as high as the display's shape asks for.
func _fit_picture() -> void:
	if Play.window == null:
		_picture.custom_minimum_size.y = UI.s(72)
		return
	var l := _picture._seen(Play.window)
	var shape := l.y / maxf(1.0, l.x)
	_picture.custom_minimum_size.y = roundf(clampf(_picture.size.x * shape, UI.s(110), UI.s(420)))


func _wide(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


func _build_view() -> Control:
	var box := UI.vbox([], 8)
	_mode = UI.option(PlayPanel.localized(Play.TV_MODES), Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v)))
	_mode.clip_text = true
	box.add_child(UI.form_row(I18n.t("View##tv"), _wide(_mode), 96))
	_zoom = UI.slider(-3.0, 1.5, 0.01, 0.0, func(v: float) -> void: Play.set_tv_zoom(pow(2.0, v)))
	# only the free mode has a zoom: the row folds in / out when the mode changes
	_zoom_row = UI.collapsible(UI.form_row(tr("Zoom (free)"), _wide(_zoom), 96), str(Play.tv["mode"]) == "free")
	box.add_child(_zoom_row)
	_rot = PlayTvMenu.rotation_row()
	box.add_child(UI.form_row(I18n.t("Rotation##display"), _rot, 96))
	box.add_child(UI.flow([
		UI.button(tr("Center the TV on my view"), "send", func() -> void: Play.send_tv_view(Play.get_view().get_center()), "", tr("Pan the players' view to the center of the GM map")),
		UI.button(tr("To the party"), "users", func() -> void:
			var c: Vector2 = Play._party_center()
			if c != Vector2.INF:
				Play.send_tv_view(c), "", tr("Center the players' view on the party")),
	], 6))
	box.add_child(_toggle(tr("Smooth panning"), "smooth", tr("The view glides to the new position instead of jumping")))
	box.add_child(_toggle(tr("Pan to pings"), "ping_pan", tr("If a ping lies outside the TV view, the view pans there")))
	return box


func _build_screen() -> Control:
	var box := UI.vbox([], 8)
	var screens: Array = []
	for s in Play.screens():
		screens.append([s["label"], s["index"]])
	var screen := UI.option(screens, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)))
	screen.clip_text = true
	screen.fit_to_longest_item = false      # long display names end in "…" (full name as tooltip of the item)
	screen.tooltip_text = tr("Screen the player display opens on")
	box.add_child(UI.form_row(I18n.t("Screen##display"), _wide(screen), 96))
	var wmode := UI.option(PlayPanel.localized(Play.WINDOW_MODES), Play.window_mode(), func(v: Variant) -> void: Play.set_window_mode(str(v)))
	wmode.clip_text = true
	wmode.fit_to_longest_item = false
	box.add_child(UI.form_row(tr("Window##display"), _wide(wmode), 96))
	_res = PlayTvMenu.resolution_option()
	_res_hint = UI.muted("", true)
	_res_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(UI.form_row(I18n.t("Resolution##display"), _wide(UI.vbox([_res, _res_hint], 3)), 96))
	_status = UI.muted("", true)
	box.add_child(_status)
	_calib = UI.muted("", true)
	box.add_child(UI.vbox([UI.label(tr("Real size")), _calib], 2))
	box.add_child(UI.flow([
		UI.button(tr("Calibrate …"), "ruler", func() -> void: PlayCalibrationDialog.open(self), "", tr("Set the TV size and cell size so that one cell measures e.g. exactly 1 inch")),
		UI.button(tr("Preview"), "monitor", func() -> void:
			if Play.is_player_window_open():
				Play.close_player_window()
			Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))), "", tr("Player display as a normal window on this screen (for testing / a single monitor)")),
	], 6))
	return box


func _build_overlays() -> Control:
	var box := UI.vbox([
		_toggle(tr("Initiative strip"), "show_initiative", tr("Turn order with names and the current turn; monster HP stays hidden")),
		_toggle(tr("Scene title"), "show_banner", tr("The scene's title as a banner at the top")),
	], 8)
	_embers = UI.slider(0, 1, 0.05, 0.0, func(v: float) -> void: Play.set_fx("embers", v))
	box.add_child(UI.form_row(PlayFx.label("embers"), _wide(_embers), 96))
	box.add_child(UI.flow([UI.button(tr("Weather …"), "cloud-rain", func() -> void:
		var v := play_view()
		if v != null:
			v.call("open", {"tab": "weather"}), "", tr("Rain, snow, mist, lightning and wind have their own tab"))], 6))
	return box


func _black_text() -> Control:
	return UI.vbox([UI.label(tr("Text on the black screen")), UI.line_edit(tr("Blackout text (optional)"), str(Play.tv["blackout_text"]), func(t: String) -> void:
		Play.tv["blackout_text"] = t
		if Play.tv["blackout"]:
			Play.set_blackout(true, t))], 3)


func _toggle(text: String, key: String, tip: String) -> CheckButton:
	var t := UI.toggle(text, bool(Play.tv[key]), func(on: bool) -> void: Play.set_tv_option(key, on))
	t.tooltip_text = tip
	t.set_meta("tv_key", key)
	return t


func _sync() -> void:
	var open := Play.is_player_window_open()
	var st := PlayTvMenu.state()
	_dot.color = st["color"]
	_state.text = PlayTvButton.seen(str(Play.active_scene().get("id", "")))
	_hint.text = PlayTvMenu.HINTS_T(st["key"])
	var step := PlayTvMenu.next_step(true)
	_go.visible = not step.is_empty()
	_go.text = step
	_go.disabled = Play.presentation.pending
	_open_btn.text = tr("Close player display") if open else tr("Open player display")
	_open_btn.icon = UI.icon("x" if open else "cast", 16)
	_fit_picture()
	_picture.queue_redraw()
	UI.clear(_now)
	_now.add_child(PlayTvMenu.play_row())
	_now.add_child(PlayBreak.Row.new())
	_now.add_child(PlayTvMenu.live_row())
	_now.add_child(PlayTvMenu.codes_row())
	UI.clear(_pause)
	_pause.add_child(PlayTvMenu.pause_picture_row(self))
	UI.clear(_monitor)
	_monitor.add_child(PlayTvMenu.monitor_row())
	_monitor.add_child(PlayTvMenu.monitor_place())
	var l := Play.tv_logical_size()
	if open:
		_status.text = (tr("Open · %d × %d px · preview window") if Play.is_preview_window() else tr("Open · %d × %d px")) % [int(l.x), int(l.y)]
	elif Play.screen_count() < 2:
		_status.text = tr("Only one screen detected. Connect the TV or use the preview.")
	else:
		_status.text = tr("Closed. The dashed frame on the map shows the planned TV view.")
	UI.option_select(_res, PlayTvMenu.resolution_value())
	_res_hint.text = PlayTvMenu.resolution_hint()
	var p := Play.profile()
	var txt := PlayCalibration.describe(p, float(Play.screen_size().x))
	if PlayCalibration.is_calibrated(p) and Play.has_map():
		txt = tr("%s\nMap: %d px/cell → zoom %s") % [txt, int(Play.get_view().get_cell_px()), PlayCalibration.fmt(Play.physical_zoom(), 3)]
	elif not PlayCalibration.is_calibrated(p):
		txt = tr("%s – until then “Physical 1:1” assumes a 43″ TV.") % txt
	_calib.text = txt
	UI.option_select(_mode, Play.tv["mode"])
	_zoom_row.expanded = str(Play.tv["mode"]) == "free"
	_zoom.set_value_no_signal(log(maxf(0.01, Store.f(Play.tv["zoom"], 0.5))) / log(2.0))
	for b: Button in _rot.get_children():
		b.set_pressed_no_signal(int(b.get("deg")) == Store.i(Play.tv["rotation"]))
		b.queue_redraw()
	_embers.set_value_no_signal(float(Play.fx.get("embers", 0.0)))
	for c: Node in _body.find_children("*", "CheckButton", true, false):
		if c.has_meta("tv_key"):
			(c as CheckButton).set_pressed_no_signal(bool(Play.tv[str(c.get_meta("tv_key"))]))
