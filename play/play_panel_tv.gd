class_name PlayTvPanel
extends PlayPanel
## Dock tab "TV": player display — screen picker, window mode, calibration, view mode, rotation,
## overlays (initiative strip, scene banner), blackout text and weather FX.

var _body: VBoxContainer
var _built := false
var _status: Label
var _calib: Label
var _open_btn: Button
var _mode: OptionButton
var _zoom: HSlider
var _zoom_row: Collapsible
var _rot_buttons: Dictionary = {}
var _fx_sliders: Dictionary = {}
var _lightning: CheckButton
# playint (wave 7): calendar weather
var _sky_status: Label
var _sky_tv: CheckButton
var _sky_auto: CheckButton
var _sky_gm: CheckButton  # playgap (wave 8)


func setup() -> void:
	Play.state_changed.connect(invalidate)
	Play.tv_changed.connect(invalidate)
	Play.scene_changed.connect(invalidate)
	Play.sky.changed.connect(invalidate)
	_body = UI.vbox([], 8)
	add_child(UI.scroll(_body))


func rebuild() -> void:
	if not _built:
		_built = true
		_build()
	_sync()


func _build() -> void:
	# ---- display
	_body.add_child(UI.label(tr("DISPLAY"), "Small"))
	var screens: Array = []
	for s in Play.screens():
		screens.append([s["label"], s["index"]])
	var screen := UI.option(screens, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)))
	screen.clip_text = true
	screen.fit_to_longest_item = false      # long display names end in "…" (full name as tooltip of the item)
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	screen.tooltip_text = tr("Screen the player display opens on")
	_body.add_child(screen)
	var wmode := UI.option(PlayPanel.localized(Play.WINDOW_MODES), Play.window_mode(), func(v: Variant) -> void: Play.set_window_mode(str(v)))
	wmode.clip_text = true
	wmode.fit_to_longest_item = false
	wmode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(wmode)
	_open_btn = UI.button(tr("Open player display"), "cast", func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		else:
			Play.open_player_window(), "Primary")
	var preview := UI.button(tr("Preview"), "monitor", func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))), "", tr("Player display as a normal window on this screen (for testing / a single monitor)"))
	_body.add_child(UI.hbox([UI.expand(_open_btn, true, false), preview], 6))
	_status = UI.muted("", true)
	_body.add_child(_status)
	# ---- calibration
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("PHYSICAL SIZE"), "Small"))
	_calib = UI.muted("", true)
	_body.add_child(_calib)
	_body.add_child(UI.button(tr("Calibrate …"), "ruler", func() -> void: PlayCalibrationDialog.open(self), "", tr("Set the TV size and cell size so that one cell measures e.g. exactly 1 inch")))
	# ---- view
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("PLAYERS' VIEW"), "Small"))
	_mode = UI.option(PlayPanel.localized(Play.TV_MODES), Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v)))
	_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_mode)
	_zoom = UI.slider(-3.0, 1.5, 0.01, 0.0, func(v: float) -> void: Play.set_tv_zoom(pow(2.0, v)))
	# only the free mode has a zoom: the row folds in / out when the mode changes
	_zoom_row = UI.collapsible(UI.form_row(tr("Zoom (free)"), _zoom, 110), str(Play.tv["mode"]) == "free")
	_body.add_child(_zoom_row)
	var group := ButtonGroup.new()
	var rot_row := UI.hbox([], 4)
	for deg: int in [0, 90, 180, 270]:
		var b := UI.chip("%d°" % deg, false)
		b.button_group = group
		b.tooltip_text = tr("Rotate the display (for players on another side of the table)")
		b.pressed.connect(func() -> void: Play.set_tv_rotation(deg))
		_rot_buttons[deg] = b
		rot_row.add_child(b)
	_body.add_child(UI.form_row(I18n.t("Rotation##display"), rot_row, 110))
	_body.add_child(UI.flow([
		UI.button(tr("Center the TV on my view"), "send", func() -> void: Play.send_tv_view(Play.get_view().get_center()), "", tr("Pan the players' view to the center of the GM map")),
		UI.button(tr("To the party"), "users", func() -> void:
			var c: Vector2 = Play._party_center()
			if c != Vector2.INF:
				Play.send_tv_view(c), "", tr("Center the players' view on the party")),
	], 6))
	_body.add_child(_toggle(tr("Smooth panning"), "smooth", tr("The view glides to the new position instead of jumping")))
	_body.add_child(_toggle(tr("Pan to pings"), "ping_pan", tr("If a ping lies outside the TV view, the view pans there")))
	# ---- overlays
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("OVERLAYS"), "Small"))
	_body.add_child(_toggle(tr("Initiative strip"), "show_initiative", tr("Turn order with names and the current turn; monster HP stays hidden")))
	_body.add_child(_toggle(tr("Scene title"), "show_banner", tr("The scene's title as a banner at the top")))
	var black := UI.line_edit(tr("Blackout text (optional)"), str(Play.tv["blackout_text"]), func(t: String) -> void:
		Play.tv["blackout_text"] = t
		if Play.tv["blackout"]:
			Play.set_blackout(true, t))
	_body.add_child(black)
	# ---- weather
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("WEATHER & MOOD"), "Small"))
	for key: String in PlayFx.KEYS:
		var sl := UI.slider(0, 1, 0.05, 0.0, func(v: float) -> void: Play.set_fx(key, v))
		_fx_sliders[key] = sl
		_body.add_child(UI.hbox([UI.icon_rect(PlayFx.ICONS[key], 16, AppTheme.MUTED), UI.min_size(UI.label(PlayFx.label(key)), 110), sl], 8))
	_lightning = UI.toggle(PlayFx.label("lightning"), false, func(on: bool) -> void: Play.set_fx("lightning", on))
	_body.add_child(UI.hbox([_lightning, UI.spacer(), UI.button(tr("Flash!"), "zap", func() -> void: Play.flash_lightning())], 6))
	_body.add_child(UI.button(tr("Weather off"), "sun", func() -> void:
		for key: String in PlayFx.KEYS:
			Play.set_fx(key, 0.0)
		Play.set_fx("lightning", false)))
	# ---- calendar weather (playint, wave 7)
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("CALENDAR WEATHER"), "Small"))
	_sky_status = UI.muted("", true)
	_sky_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_body.add_child(_sky_status)
	_sky_tv = UI.toggle(tr("Show it on the player display"), PlaySky.weather_tv_enabled(), func(on: bool) -> void: Play.sky.set_weather_tv(on))
	_sky_tv.tooltip_text = tr("Rain, snow, fog, clouds and lightning of the campaign calendar over outdoor levels with “Time of day” on")
	_body.add_child(_sky_tv)
	# playgap (wave 8): the weather over the GM's own map too (off by default: it animates on your screen)
	_sky_gm = UI.toggle(tr("Also on my map"), PlaySky.weather_gm_enabled(), func(on: bool) -> void: Play.sky.set_weather_gm(on))
	_sky_gm.tooltip_text = tr("Draw the calendar weather lightly over your own map too, on outdoor levels with “Time of day” on")
	_body.add_child(_sky_gm)
	_sky_auto = UI.toggle(tr("Automatic weather sounds"), PlaySky.auto_sounds(), func(on: bool) -> void: Play.sky.set_auto_sounds(on))
	_sky_auto.tooltip_text = tr("Off: when the weather changes you are offered matching library sounds. On: they are added to the mixer (and old weather sounds faded out) by themselves.")
	_body.add_child(_sky_auto)
	_body.add_child(UI.flow([
		UI.button(tr("Matching sounds …"), "music", func() -> void:
			if Play.sky.offer_now().is_empty():
				var tags := ", ".join(PackedStringArray(CampaignCalendar.ambience_tags(Play.sky.campaign_id))) if not Play.sky.campaign_id.is_empty() else ""
				App.toast((tr("No matching sounds in the library (search words: %s).") % tags) if not tags.is_empty() else tr("No matching sounds in the library."), "info"), "", tr("Offer library sounds that fit the current weather")),
		UI.button(tr("Calendar …"), "calendar", func() -> void:
			var v := play_view()
			if v != null:
				v.call("open_calendar", Play.sky.campaign_id), "", tr("Date, time of day, weather and climate of the campaign")),
	], 6))
	# ---- remote (wave 7): tablet remote + player phones (section owned by remote/, RemotePanel)
	_body.add_child(UI.sep())
	_body.add_child(RemotePanel.new())


func _toggle(text: String, key: String, tip: String) -> CheckButton:
	var t := UI.toggle(text, bool(Play.tv[key]), func(on: bool) -> void: Play.set_tv_option(key, on))
	t.tooltip_text = tip
	t.set_meta("tv_key", key)
	return t


func _sync() -> void:
	var open := Play.is_player_window_open()
	_open_btn.text = tr("Close player display") if open else tr("Open player display")
	_open_btn.theme_type_variation = "" if open else "Primary"
	var l := Play.tv_logical_size()
	if open:
		_status.text = (tr("Open · %d × %d px · preview window") if Play.is_preview_window() else tr("Open · %d × %d px")) % [int(l.x), int(l.y)]
	elif Play.screen_count() < 2:
		_status.text = tr("Only one screen detected. Connect the TV or use the preview.")
	else:
		_status.text = tr("Closed. The dashed frame on the map shows the planned TV view.")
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
	for deg: int in _rot_buttons:
		(_rot_buttons[deg] as Button).set_pressed_no_signal(deg == Store.i(Play.tv["rotation"]))
	for key: String in _fx_sliders:
		(_fx_sliders[key] as HSlider).set_value_no_signal(float(Play.fx.get(key, 0.0)))
	_lightning.set_pressed_no_signal(bool(Play.fx.get("lightning", false)))
	_sync_sky()
	for c in _body.get_children():
		if c is CheckButton and c.has_meta("tv_key"):
			(c as CheckButton).set_pressed_no_signal(bool(Play.tv[str(c.get_meta("tv_key"))]))


## Calendar weather status (playint, wave 7).
func _sync_sky() -> void:
	var sky := Play.sky
	_sky_tv.set_pressed_no_signal(PlaySky.weather_tv_enabled())
	_sky_auto.set_pressed_no_signal(PlaySky.auto_sounds())
	_sky_gm.set_pressed_no_signal(PlaySky.weather_gm_enabled())
	var w := sky.weather()
	if w.is_empty():
		_sky_status.text = tr("No campaign calendar for this scene.")
		return
	var line := "%s · %s · %s" % [str(w.get("label", "")), str(w.get("temp_text", "")), str(w.get("wind_text", ""))]
	if not bool(w.get("enabled", true)):
		line = tr("Weather is switched off in the campaign calendar.")
	elif not Play.has_map():
		line += "\n" + tr("Scene without a map: no weather on the player display.")
	elif not sky.level_outdoor():
		line += "\n" + tr("This level is indoors: no weather on the player display.")
	elif not sky.daylight_on():
		line += "\n" + tr("Switch on “Time of day” above the map to show it on this level.")
	elif sky.weather_on_tv():
		line += "\n" + tr("Shown on the player display.")
	_sky_status.text = line
