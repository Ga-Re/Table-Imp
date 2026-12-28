class_name CalendarWidget
extends HBoxContainer
## Compact calendar control for a top bar (Play view): weather icon + temperature, time of day + date,
## quick advance buttons and a menu (rests, travel, +1 day, set date, open the calendar).
##
##   var w := CalendarWidget.new(); bar.add_child(w); w.set_campaign(campaign_id)
## Updates itself on CampaignCalendar.bus().changed; costs nothing while idle.

signal open_requested(campaign_id: String)

var campaign_id := ""
## Hide the date text (very narrow bars).
var compact := false: set = set_compact
## false: the quick "+10 min" / "+1 h" buttons step aside into the menu (narrow top bars).
var quick := true: set = set_quick

var _weather_icon: TextureRect
var _temp: Label
var _phase_icon: TextureRect
var _time: Label
var _date: Label
var _warn: TextureRect
var _tv: TextureRect
var _info: Control
var _buttons: Array[Button] = []
var _pending := false
var _walk_frame := 0


func _init() -> void:
	add_theme_constant_override("separation", UI.s(4))
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _ready() -> void:
	_weather_icon = UI.icon_rect("sun", 18, AppTheme.TEXT)
	_temp = UI.label("", "Muted")
	_phase_icon = UI.icon_rect("sun", 16, AppTheme.ACCENT)
	_time = UI.label("")
	_time.add_theme_font_size_override("font_size", UI.s(15))
	_date = UI.label("", "Muted")
	_date.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# calgap-fix C4: the calendar file is damaged (details in the tooltip and on the campaign page)
	_warn = UI.icon_rect("triangle-alert", 16, AppTheme.WARNING)
	_warn.visible = false
	# whole info block is one flat button → opens the calendar
	# calgap-fix C3: the weather is drawn on the TV right now (details in the tooltip)
	_tv = UI.icon_rect("tv", 14, AppTheme.MUTED)
	_tv.visible = false
	var info_row := UI.hbox([_warn, _weather_icon, _temp, _tv, UI.sep(true), _phase_icon, _time, _date], 6)
	var info := Button.new()
	info.theme_type_variation = "Flat"
	info.focus_mode = Control.FOCUS_NONE
	info.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	info.pressed.connect(_open)
	for c in info_row.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := UI.margin(info_row, 0, 8, 2)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(UI.full_rect(m))
	info.resized.connect(func() -> void: info.custom_minimum_size = m.get_combined_minimum_size())
	m.minimum_size_changed.connect(func() -> void: info.custom_minimum_size = m.get_combined_minimum_size())
	_info = info
	add_child(info)
	_buttons.append(UI.button(tr("+10 min"), "", func() -> void: _advance(10), "Flat", tr("Advance 10 minutes")))
	_buttons.append(UI.button(tr("+1 h"), "", func() -> void: _advance(60), "Flat", tr("Advance 1 hour")))
	_buttons.append(UI.icon_button("tent", tr("Rest, travel, date …"), _menu, 17))
	for b in _buttons:
		add_child(b)
	CampaignCalendar.bus().changed.connect(_on_changed)
	Atlas.bus().walking.connect(_on_walking)
	_connect_sky(true)
	set_compact(compact)
	set_quick(quick)
	set_process(false)
	refresh()


## A journey on a map: the shown clock counts up to the arrival while the party walks (AtlasWalk.shown_time).
func _on_walking(cid: String) -> void:
	if cid == campaign_id or cid.is_empty():
		set_process(true)
		refresh()


func _process(_delta: float) -> void:
	_walk_frame += 1
	if _walk_frame % 4 == 0 or AtlasWalk.minutes_left(campaign_id) == 0:
		refresh()
	if AtlasWalk.minutes_left(campaign_id) == 0:
		set_process(false)


## Level switches / the TV weather switch in Play change where the weather is shown (TV icon, tooltip).
func _connect_sky(on: bool) -> void:
	var play := get_tree().root.get_node_or_null("Play") if is_inside_tree() else null
	var sky: Variant = play.get("sky") if play != null else null
	if not (sky is PlaySky):
		return
	var cb := Callable(self, "_on_sky_changed")
	if on and not (sky as PlaySky).changed.is_connected(cb):
		(sky as PlaySky).changed.connect(cb)
	elif not on and (sky as PlaySky).changed.is_connected(cb):
		(sky as PlaySky).changed.disconnect(cb)


func _on_sky_changed() -> void:
	_on_changed(campaign_id)


func _exit_tree() -> void:
	if CampaignCalendar.bus().changed.is_connected(_on_changed):
		CampaignCalendar.bus().changed.disconnect(_on_changed)
	if Atlas.bus().walking.is_connected(_on_walking):
		Atlas.bus().walking.disconnect(_on_walking)
	_connect_sky(false)


func _enter_tree() -> void:
	if is_node_ready() and not CampaignCalendar.bus().changed.is_connected(_on_changed):
		CampaignCalendar.bus().changed.connect(_on_changed)
		Atlas.bus().walking.connect(_on_walking)
		_connect_sky(true)
		refresh()


func set_campaign(cid: String) -> void:
	campaign_id = cid
	if is_node_ready():
		refresh()


func set_compact(v: bool) -> void:
	compact = v
	if _date != null:
		_date.visible = not v


func set_quick(v: bool) -> void:
	quick = v
	for i in mini(2, _buttons.size()):
		(_buttons[i] as Control).visible = v


func _on_changed(cid: String) -> void:
	if cid != campaign_id or _pending:
		return
	_pending = true
	(func() -> void:
		_pending = false
		refresh()).call_deferred()


func refresh() -> void:
	if not is_node_ready():
		return
	var has := not campaign_id.is_empty() and not Campaigns.get_campaign(campaign_id).is_empty()
	for b in _buttons:
		b.disabled = not has
	_info.mouse_filter = Control.MOUSE_FILTER_STOP if has else Control.MOUSE_FILTER_IGNORE
	_warn.visible = has and str(CampaignCalendar.file_problem(campaign_id).get("state", "")) == "damaged"
	if not has:
		_weather_icon.visible = false
		_temp.text = ""
		_phase_icon.visible = false
		_time.text = "--:--"
		_date.text = I18n.t("No campaign##calendar")
		_info.tooltip_text = ""
		return
	var def := CampaignCalendar.defn(campaign_id)
	var t := AtlasWalk.shown_time(campaign_id)
	var walking := t != CampaignCalendar.now(campaign_id)
	var w := CampaignCalendar.weather_state(campaign_id, t if walking else null)
	var l := CampaignCalendar.light_state(campaign_id, t if walking else null)
	var weather_on := bool(w.get("enabled", true))
	_weather_icon.visible = weather_on
	_weather_icon.texture = UI.icon(str(w["icon"]), 18, AppTheme.TEXT)
	_temp.text = str(w["temp_text"]) if weather_on else ""
	_temp.visible = weather_on
	_tv.visible = weather_on and tv_state(campaign_id) == "on"
	_phase_icon.visible = true
	_phase_icon.texture = UI.icon(str(CampaignCalendar.PHASE_ICONS.get(l["phase"], "sun")), 16, AppTheme.ACCENT if l["phase"] != "night" else AppTheme.INFO)
	_time.text = CalendarDef.time_text(t, def)
	_date.text = CalendarDef.short_date_text(def, t)
	if not walking:
		_info.tooltip_text = tooltip_text_for(campaign_id)


## Multi-line summary (also used as tooltip): date, phase, sun, moon, weather.
static func tooltip_text_for(cid: String) -> String:
	var def := CampaignCalendar.defn(cid)
	var t := CampaignCalendar.now(cid)
	var w := CampaignCalendar.weather_state(cid)
	var l := CampaignCalendar.light_state(cid)
	var sun := CampaignCalendar.sun_times(cid, CalendarDef.day_of_minute(t))
	var lines: Array = [CalendarDef.datetime_text(def, t),
		CampaignCalendar.campaign_day_text(cid),
		"%s · %s" % [CampaignCalendar.phase_label(str(l["phase"])), CampaignCalendar.sun_text(sun)]]
	var more := CampaignCalendar.sun_detail_text(sun)
	if not more.is_empty():
		lines.append(more)
	if bool(w.get("enabled", true)):
		lines.append("%s · %s · %s" % [w["label"], w["temp_text"], w["wind_text"]])
		var tv := tv_text(cid)
		if not tv.is_empty():
			lines.append(tv)
	for m: Dictionary in CampaignCalendar.moons_at(cid):
		lines.append("%s: %s" % [m["name"], m["label"]])
	var problem := file_problem_text(cid)
	if not problem.is_empty():
		lines.append(problem)
	elif not CampaignCalendar.has_calendar(cid):
		# calgap: displays never create the calendar file; it is written with the first change
		lines.append(I18n.t("Not saved yet: the calendar starts with the first change (time, weather, event)."))
	return "\n".join(lines)


## calgap-fix C3: where the campaign's weather is shown while its scene runs in Play: "on" (drawn on the TV),
## "indoors" (the shown level does not get the weather: indoor or without time of day), "off" (TV weather switched
## off), "scene" / "none" (map weather: the scene has weather of its own / none), "" (nothing of this campaign runs / no player window logic available).
static func tv_state(cid: String) -> String:
	var tree := Engine.get_main_loop() as SceneTree
	var play: Node = tree.root.get_node_or_null("Play") if tree != null else null
	if play == null or not bool(play.call("is_running")):
		return ""
	var sky: Variant = play.get("sky")
	if not (sky is PlaySky) or (sky as PlaySky).campaign_id != cid:
		return ""
	if not PlaySky.weather_tv_enabled():
		return "off"
	var mw: PlayWeather = play.get("weather")
	if mw.owns():
		if mw.source != "calendar":
			return "scene" if mw.source == "scene" else "none"
		return "on" if mw.reaches_players() else "roofed"
	if (sky as PlaySky).weather_on_tv():
		return "on"
	return "indoors"


static func tv_text(cid: String) -> String:
	match tv_state(cid):
		"on":
			return I18n.t("The players see this weather on the TV.")
		"indoors":
			return I18n.t("Not on the TV: the shown level is indoors or does not follow the time of day.")
		"off":
			return I18n.t("Weather on the TV is switched off (Play → Weather).")
		"roofed":
			return I18n.t("Not on the TV: the shown level has no open sky.")
		"scene":
			return I18n.t("The running scene has its own weather (Play → Weather).")
		"none":
			return I18n.t("The running scene shows no weather (Play → Weather).")
	return ""


## calgap-fix C4: what the GM must know about a damaged calendar file ("" = nothing). Shared with CalendarPanel.
static func file_problem_text(cid: String) -> String:
	var p := CampaignCalendar.file_problem(cid)
	var backup := str(p.get("backup", ""))
	match str(p.get("state", "")):
		"damaged":
			if not bool(p.get("safe", false)):
				return I18n.t("The calendar file is damaged and no copy of it could be made. Changes are NOT saved, so the file stays as it is. Repair or remove calendar.json, then choose “Try again”.")
			if backup.is_empty():
				return I18n.t("The calendar file is empty or damaged. A fresh calendar is shown; your first change starts a new calendar file.")
			return I18n.t("The calendar file is damaged and cannot be read. A copy is kept as “%s”. A fresh calendar is shown; your first change replaces the damaged file.") % backup
		"recovered":
			if backup.is_empty():
				return I18n.t("The calendar file was empty or damaged and has been started anew.")
			return I18n.t("The calendar file was damaged and has been started anew. The damaged file is kept as “%s”.") % backup
	return ""


func _advance(minutes: int, reason: String = "advance") -> void:
	if campaign_id.is_empty():
		return
	CampaignCalendar.advance(campaign_id, minutes, reason)


func _menu() -> void:
	if campaign_id.is_empty():
		return
	UI.context_menu(self, menu_items())


## Weather kinds for the campaign (radio marks: the weather now), new random weather, and in Play a flash and the tab.
func weather_items() -> Array:
	var cid := campaign_id
	var w := CampaignCalendar.weather_state(cid)
	var now := WeatherKinds.shown_kind(w) if bool(w.get("enabled", true)) else ""
	if str(w.get("state", "")) == "wind" and now == "clouds":
		now = ""                  # "Windy" is none of the kinds
	var items: Array = []
	for kind: String in WeatherKinds.KINDS:
		items.append([WeatherKinds.label(kind), WeatherKinds.icon(kind), func() -> void: _set_kind(kind), {"checked": kind == now, "radio": true}])
	items.append(null)
	items.append([tr("New weather"), "shuffle", func() -> void: CampaignCalendar.reroll_weather(cid)])
	if not tv_state(cid).is_empty():
		var play := get_tree().root.get_node("Play")
		if bool(play.call("has_map")):
			items.append([tr("Flash!"), "zap", func() -> void: play.call("flash_lightning")])
		items.append([tr("All weather settings …"), "sliders-horizontal", func() -> void: App.navigate("play", {"tab": "weather"})])
	return items


func _set_kind(kind: String) -> void:
	CampaignCalendar.set_kind(campaign_id, kind)
	if tv_state(campaign_id) in ["scene", "none"]:
		App.toast(tr("Changed in the calendar. The running scene does not follow it (Play → Weather)."), "info")


## Entries of the rest / date menu; the quick advance buttons come first while they are hidden.
func menu_items() -> Array:
	var cid := campaign_id
	var items: Array = []
	if not quick:
		items.append([tr("+10 min"), "clock", func() -> void: _advance(10)])
		items.append([tr("+1 h"), "clock", func() -> void: _advance(60)])
		items.append(null)
	var weather: Array = [[tr("Weather"), "cloud-rain", weather_items()]] if CampaignSettings.module_on(cid, "weather") else []
	return items + [
		[CampaignRules.rest_label(cid, false), "hourglass", func() -> void: CampaignCalendar.short_rest(cid)],
		[CampaignRules.rest_label(cid, true), "tent", func() -> void: CampaignCalendar.long_rest(cid)],
		[tr("Travel …"), "footprints", func() -> void: CalendarUi.travel_dialog(self, cid)],
		[tr("+1 day"), "sunrise", func() -> void: CampaignCalendar.advance(cid, CalendarDef.MIN_PER_DAY)],
		null,
		[tr("Set date & time …"), "calendar", func() -> void: CalendarUi.set_date_dialog(self, cid)],
	] + weather + [
		[tr("Open calendar"), "external-link", _open],
	]


func _open() -> void:
	if campaign_id.is_empty():
		return
	open_requested.emit(campaign_id)
	if open_requested.get_connections().is_empty():
		App.navigate("campaigns", {"campaign_id": campaign_id, "tab": "calendar"})
