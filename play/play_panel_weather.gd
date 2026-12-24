class_name PlayWeatherPanel
extends PlayPanel
## Dock tab "Weather": the map weather of the running scene. Everything goes through Play.weather (PlayWeather).
## Top: what is shown and why it may not be seen, pause, flash · where the weather comes from · kind · strength, wind,
## clouds, hour · folds: ground, fronts, openings, drifting mist, rules, clouds and light, display and sound.
## The controls are built once and only brought up to date (_sync), so a slider is never replaced while it is dragged.
## device_rows() are the switches of this computer; Settings → Table shows the same.

## [degrees (clockwise from "to the right"), icon, English label]
const DIRECTIONS: Array = [[270.0, "arrow-up", "up##wind"], [315.0, "arrow-up-right", "up and to the right##wind"], [0.0, "arrow-right", "to the right##wind"],
	[45.0, "arrow-down-right", "down and to the right##wind"], [90.0, "arrow-down", "down##wind"], [135.0, "arrow-down-left", "down and to the left##wind"],
	[180.0, "arrow-left", "to the left##wind"], [225.0, "arrow-up-left", "up and to the left##wind"]]
const SOURCES: Array = [["calendar", "Follows the calendar", "Kind, wind, temperature and time of day come from the campaign calendar. A click on a kind changes the calendar too."],
	["scene", "Only this scene", "The weather is set here and saved with the scene. The calendar stays as it is."],
	["off", "Off##weather", "No weather on this map"]]
const LOOK: Array[String] = ["cloud_opacity", "cloud_speed", "cloud_change", "cloud_scale", "shadow_strength", "shaft_frequency", "window_light"]
## Scenes without a map: kinds that have an old screen effect of their own (WeatherKinds.screen_fx).
const SCREEN: Array[String] = ["sun", "rain", "thunderstorm", "snow", "fog"]
const MIST_COLORS := {"haze": Color("#b8d8e0"), "bog": Color("#7fd99a"), "magic": Color("#c08cff")}
const SET_HOLD := "play_weather_hold"
## Names of the values that can be set by hand, for the line at the top.
const BY_HAND := {"wind": "Wind##speed", "cloud": "Clouds", "direction": "Wind direction", "hour": "Time of day", "temperature": "Temperature"}

static var _open_folds := {}

var _body: VBoxContainer
var _on_map: VBoxContainer
var _no_map: VBoxContainer
var _icon: TextureRect
var _title: Label
var _line: Label
var _why: Label
var _prepare: Button
var _calendar_on: Button
var _by_hand: Control
var _by_hand_text: Label
var _slow: Control
var _pause: Button
var _flash: Button
var _sources := {}
var _kinds := {}
var _kind_hint: Label
var _cal_row: Collapsible
var _back: Button
var _settings: Collapsible
var _rows := {}                 # value key -> {slider, value, auto, tag}
var _dirs := {}
var _dir_text: Label
var _dir_auto: Array = []
var _daylight: CheckButton
var _hour_hint: Label
var _ground: Label
var _fronts: CheckButton
var _front_next: Label
var _openings: VBoxContainer
var _openings_sig := ""
var _style := "haze"
var _radius := 2.9
var _radius_text: Label
var _mists: Label
var _rules := {}                # "sight" | "ground" -> CheckButton
var _party: Label
var _device: VBoxContainer
var _screen_kinds := {}
var _screen_power: HSlider
var _drag := ""                 # value key whose slider is held
var _tick: Timer


func setup() -> void:
	var w := Play.weather
	w.changed.connect(invalidate)
	w.openings_changed.connect(invalidate)
	w.slow_changed.connect(func(_s: bool) -> void: invalidate())
	Play.scene_changed.connect(invalidate)
	Play.state_changed.connect(invalidate)
	Play.tv_changed.connect(invalidate)
	Play.sky.changed.connect(invalidate)
	_body = UI.vbox([], 8)
	add_child(UI.scroll(_body))
	# temperature, snow, wetness and the next front move by themselves
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(_live_values)
	add_child(_tick)
	visibility_changed.connect(_run_tick)
	visibility_changed.connect(_show_marks)
	_show_marks.call_deferred()      # the tab was open at the start: the tools are built after the panels
	tree_exiting.connect(func() -> void: _marks_on(false))


func _run_tick() -> void:
	if is_visible_in_tree() and Play.weather.covers():
		if _tick.is_stopped():
			_tick.start()
	else:
		_tick.stop()


# the openings and mists on the GM's map belong to this tab
func _show_marks() -> void:
	_marks_on(is_visible_in_tree())


func _marks_on(on: bool) -> void:
	var v := play_view()
	var t: Variant = v.get("tools") if v != null and is_instance_valid(v) else null
	if t is PlayTools and is_instance_valid(t) and (t as PlayTools).marks != null and is_instance_valid((t as PlayTools).marks):
		(t as PlayTools).marks.shown = on


func _mark_hot(key: String, on: bool) -> void:
	var v := play_view()
	if v == null:
		return
	var m := (v.get("tools") as PlayTools).marks
	if on:
		m.hovered = key
	elif m.hovered == key:
		m.hovered = ""


func rebuild() -> void:
	if _on_map == null:
		_build()
	_sync()

# ================================================================ build

func _build() -> void:
	_on_map = UI.vbox([], 8)
	_no_map = UI.vbox([], 8)
	_body.add_child(_on_map)
	_body.add_child(_no_map)
	_build_no_map()
	_build_status()
	_build_source()
	_build_kinds()
	var box := UI.vbox([], 8)
	_settings = UI.collapsible(box, false)
	_on_map.add_child(_settings)
	box.add_child(UI.sep())
	box.add_child(_slider("power", tr("Strength"), tr("How heavy it rains, snows or blows; more than 100 % is a real tempest")))
	box.add_child(_slider("wind", I18n.t("Wind##speed"), tr("Slants rain and snow, drives the clouds and piles up the snow")))
	box.add_child(_direction_row())
	box.add_child(_slider("cloud", tr("Clouds"), tr("How much of the sky is covered: shadows of clouds drift over the map")))
	box.add_child(_slider("hour", tr("Time of day"), tr("Where the sun stands: direction and length of the shadows. By hand it counts for this scene only, the calendar keeps its time.")))
	_daylight = UI.toggle(tr("Brightness follows the time of day"), false, func(on: bool) -> void: Play.sky.set_daylight(on))
	_hour_hint = _small("")
	box.add_child(UI.vbox([_daylight, _hour_hint], 2))
	box.add_child(UI.sep())
	box.add_child(_fold("ground", tr("Ground & temperature"), _ground_box()))
	box.add_child(_fold("fronts", tr("Weather fronts"), _front_box()))
	_openings = UI.vbox([], 8)
	box.add_child(_fold("openings", tr("Openings"), _openings))
	box.add_child(_fold("mist", tr("Mist at single places"), _mist_box()))
	box.add_child(_fold("rules", I18n.t("Rules##weather"), _rules_box()))
	box.add_child(_fold("look", tr("Clouds & light"), _look_box()))
	_device = device_rows()
	_device.add_child(UI.flow([UI.button(tr("Matching sounds …"), "music", _offer_sounds, "", tr("Offer library sounds that fit the current weather"))], 6))
	_on_map.add_child(_fold("device", tr("Display & sound"), _device))


func _small(text: String) -> Label:
	var l := UI.muted(text, true)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _fold(key: String, title: String, content: Control) -> Control:
	var f := UI.fold(title, UI.margin(content, 0, 6, 4), bool(_open_folds.get(key, false)), func(on: bool) -> void:
		_open_folds[key] = on
		if on:
			_show_fold.call_deferred(key))
	f.name = "Fold_" + key
	return f


# an opened section scrolls into view, its title at the top at most
func _show_fold(key: String) -> void:
	var f := _on_map.find_child("Fold_" + key, true, false) as Control
	await get_tree().create_timer(0.25).timeout
	if not is_instance_valid(f) or not f.is_visible_in_tree():
		return
	var sc := get_child(0) as ScrollContainer
	var below := f.get_global_rect().end.y - sc.get_global_rect().end.y
	if below > 0.0:
		var by := minf(below, f.global_position.y - sc.global_position.y)
		sc.create_tween().tween_property(sc, "scroll_vertical", sc.scroll_vertical + int(by), 0.15)


func _build_status() -> void:
	_icon = UI.icon_rect("cloud", 26, AppTheme.ACCENT)
	_title = UI.label("", "H3")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_line = _small("")
	_pause = UI.icon_button("pause", "", func() -> void: Play.weather.set_paused(not Play.weather.is_paused()))
	_flash = UI.icon_button("zap", tr("Flash!") + "\n" + tr("One flash of lightning with thunder"), func() -> void: Play.flash_lightning())
	_on_map.add_child(UI.hbox([_icon, UI.expand(UI.vbox([_title, _line], 0), true, false), _pause, _flash], 8))
	_why = _small("")
	_why.add_theme_color_override("font_color", AppTheme.WARNING)
	_prepare = UI.button(tr("Prepare map …"), "wand-sparkles", _prepare_map, "", tr("Mark what lies outside and inside, so that rooms stay dry"))
	_calendar_on = UI.button(tr("Switch on weather in the calendar"), "cloud-rain", func() -> void:
		CampaignCalendar.set_option(Play.weather.campaign_id(), "weather_enabled", true), "", tr("The campaign's weather goes on, and this scene follows it again"))
	_on_map.add_child(_why)
	_on_map.add_child(UI.flow([_prepare, _calendar_on], 6))
	_by_hand_text = _small("")
	_by_hand_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var all := UI.button(tr("All automatic"), "rotate-ccw", func() -> void: Play.weather.auto_all(), "", tr("These values follow the kind or the calendar again"))
	all.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_by_hand = UI.hbox([UI.expand(_by_hand_text, true, false), all], 8)
	_on_map.add_child(_by_hand)
	_slow = UI.panel(UI.margin(UI.vbox([
		_small(tr("The picture runs slowly with this weather. The economy mode draws the player display a little coarser while weather moves.")),
		UI.flow([UI.button(tr("Switch on economy mode"), "check", func() -> void: Play.weather.set_economy(true), "Primary")], 6),
	], 6), 2))
	_on_map.add_child(_slow)


func _build_source() -> void:
	_on_map.add_child(UI.label(tr("WHERE THE WEATHER COMES FROM"), "Small"))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	for s: Array in SOURCES:
		var b := UI.chip(I18n.t(str(s[1])))
		b.button_group = group
		b.tooltip_text = tr(str(s[2]))
		b.pressed.connect(func() -> void: Play.weather.set_source(str(s[0])))
		_sources[s[0]] = b
		flow.add_child(b)
	_on_map.add_child(flow)


func _build_kinds() -> void:
	_on_map.add_child(UI.label(tr("KIND"), "Small"))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	for k: String in WeatherKinds.KINDS:
		var b := _kind_chip(k, group)
		b.pressed.connect(func() -> void: _pick(k))
		_kinds[k] = b
		flow.add_child(b)
	_on_map.add_child(flow)
	_kind_hint = _small("")
	_on_map.add_child(_kind_hint)
	var holds: Array = []
	for h: int in CalendarWeather.HOLDS:
		holds.append([I18n.t(CalendarWeather.HOLD_LABELS[h]), h])
	var hold := UI.option(holds, _hold(), func(v: Variant) -> void: App.set_setting(SET_HOLD, int(v)))
	hold.tooltip_text = tr("How long the weather you set stays before it changes on its own again")
	_back = UI.button(tr("Back to generated"), "rotate-ccw", func() -> void: CampaignCalendar.clear_weather_override(Play.weather.campaign_id()))
	_cal_row = UI.collapsible(UI.vbox([
		UI.form_row(tr("Holds"), hold, 70),
		UI.flow([
			UI.button(tr("New weather"), "shuffle", func() -> void: CampaignCalendar.reroll_weather(Play.weather.campaign_id()), "", tr("Start a new random weather front now")),
			_back,
			UI.button(tr("Calendar …"), "calendar", _open_calendar, "", tr("Date, time of day, weather and climate of the campaign")),
		], 6),
	], 6), false)
	_on_map.add_child(_cal_row)


static func _kind_chip(k: String, group: ButtonGroup) -> Button:
	var b := UI.chip(WeatherKinds.label(k))
	b.button_group = group
	b.icon = UI.icon(WeatherKinds.icon(k), 16)
	return b


func _hold() -> int:
	var h := Store.i(App.get_setting(SET_HOLD, CalendarWeather.HOLD_MIN))
	return h if CalendarWeather.HOLDS.has(h) else CalendarWeather.HOLD_MIN


# title · automatic / back button · value, and the slider below it: fits the narrowest panel in every language
func _slider(key: String, title: String, tip: String = "") -> Control:
	var r: Array = WeatherKinds.RANGES[key]
	var sl := UI.slider(r[0], r[1], r[2], r[3], func(v: float) -> void:
		Play.weather.set_value(key, v)
		_value_text(key, v))
	if key == "front_hold":
		sl.exp_edit = true
	sl.scrollable = false             # the wheel scrolls the tab
	sl.drag_started.connect(func() -> void: _drag = key)
	sl.drag_ended.connect(func(_c: bool) -> void: _drag = "")
	sl.tooltip_text = tip
	sl.name = "Value_" + key
	var value := UI.label("")
	value.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var row := {"slider": sl, "value": value}
	var head := UI.hbox([PlayPanel.title_label(title)], 6)
	if PlayWeather.AUTOMATIC.has(key):
		var auto := _auto(key)
		row["tag"] = auto[0]
		row["auto"] = auto[1]
		head.add_child(auto[0])
		head.add_child(auto[1])
	head.add_child(value)
	_rows[key] = row
	return UI.vbox([head, sl], 2)


func _auto(key: String) -> Array:
	var tag := UI.label(I18n.t("automatic##weather"), "Muted")
	var b := UI.icon_button("rotate-ccw", tr("Back to automatic"), func() -> void: Play.weather.auto_value(key), 14)
	return [tag, b]


func _direction_row() -> Control:
	_dir_text = UI.label("")
	_dir_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_dir_auto = _auto("direction")
	# always one row: in the narrowest panel the buttons get smaller
	var flow := UI.grid(DIRECTIONS.size())
	flow.add_theme_constant_override("h_separation", UI.s(2))
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var group := ButtonGroup.new()
	for d: Array in DIRECTIONS:
		var b := UI.tool_button(str(d[1]), tr("The wind blows %s on the map") % I18n.t(str(d[2])), group)
		b.expand_icon = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.add_theme_constant_override("icon_max_width", UI.s(20))
		b.custom_minimum_size = UI.sv(24, 32)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void: Play.weather.set_value("direction", d[0]))
		_dirs[d[0]] = b
		flow.add_child(b)
	return UI.vbox([UI.hbox([PlayPanel.title_label(tr("Wind direction")), _dir_auto[0], _dir_auto[1], _dir_text], 6), flow], 2)


func _ground_box() -> Control:
	_ground = _small("")
	return UI.vbox([
		_slider("temperature", tr("Temperature"), tr("Below 0 °C snow stays and puddles freeze, above it melts")),
		_slider("pack", tr("Snow cover"), tr("Grows while it snows and melts in the warmth; set it here to have it at once")),
		_slider("snow_depth", tr("Snow hides paths and trees"), tr("Only while snow lies. Low: paths, trees and rocks show through. High: everything on the ground is white.")),
		_slider("wetness", tr("Wet ground"), tr("Puddles; they freeze in the cold")),
		_ground,
		UI.flow([
			UI.button(tr("Dry and bare"), "sun", func() -> void: Play.weather.clear_ground(), "", tr("Takes snow, ice and puddles away")),
			UI.button(tr("Remove tracks"), "footprints", func() -> void: Play.weather.clear_tracks(), "", tr("Footprints in snow and on wet ground")),
		], 6),
	], 8)


func _front_box() -> Control:
	_fronts = UI.toggle(tr("Weather changes by itself"), false, func(on: bool) -> void: Play.weather.set_fronts(on))
	_front_next = _small("")
	return UI.vbox([
		_small(tr("Fronts cross the map one after the other: rain, thunderstorm, snow, blizzard, mist, sun. They count for this scene only.")),
		_fronts,
		_front_next,
		_slider("front_seconds", tr("A front crosses in"), tr("Also when the calendar brings new weather")),
		_slider("front_hold", tr("Pause in between")),
	], 8)


func _mist_box() -> Control:
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	for s: String in WeatherClimate.MIST_STYLES:
		var b := UI.chip(I18n.t(str(WeatherClimate.MIST_LABELS[s])), s == _style)
		b.button_group = group
		b.pressed.connect(func() -> void: _style = s)
		flow.add_child(b)
	var r: Array = WeatherKinds.RANGES["mist_radius"]
	_radius_text = UI.label("")
	_radius_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var show := func() -> void: _radius_text.text = tr("%s cells") % _number(_radius)
	var radius := UI.slider(ceilf(r[0] / WeatherKinds.CELL * 10.0) / 10.0, snappedf(r[1] / WeatherKinds.CELL, 0.1), 0.1, _radius, func(v: float) -> void:
		_radius = v
		show.call())
	radius.scrollable = false
	show.call()
	_mists = _small("")
	return UI.vbox([
		_small(tr("Clouds of mist at places of this level, in any weather, also inside. On your map: drag one to move it, click it to change or remove it.")),
		flow,
		UI.vbox([UI.hbox([PlayPanel.title_label(tr("Radius")), _radius_text], 6), radius], 2),
		_slider("mist_density", tr("Density"), tr("For all clouds of mist")),
		UI.flow([
			UI.button(tr("Place on the map##mist"), "map-pin", _place_mist, "Primary"),
			UI.button(tr("Remove all"), "trash-2", func() -> void: Play.weather.clear_mists()),
		], 6),
		_mists,
	], 8)


func _rules_box() -> Control:
	_rules["sight"] = UI.toggle(tr("Weather shortens the sight"), false, func(on: bool) -> void: Play.weather.set_rule("sight", on))
	_rules["ground"] = UI.toggle(tr("Show difficult ground"), false, func(on: bool) -> void: Play.weather.set_rule("ground", on))
	_party = _small("")
	return UI.vbox([
		_rules["sight"],
		_small(tr("Mist, blizzards and rain shorten how far the figures see in the fog of war, outside and in a cloud of mist.")),
		_rules["ground"],
		_small(tr("Deep snow and frozen puddles: a hint for you here and at the way of the tool “Walk”. Nobody is held back.")),
		_party,
	], 6)


func _look_box() -> Control:
	return UI.vbox([
		_slider("cloud_opacity", tr("Visible clouds"), tr("How clearly the clouds themselves are seen, not only their shadows")),
		_slider("cloud_speed", tr("Speed of the clouds")),
		_slider("cloud_change", tr("Clouds change")),
		_slider("cloud_scale", tr("Size of the clouds")),
		_slider("shadow_strength", tr("Shadows"), tr("Strength of the shadows of houses, rocks and clouds")),
		_slider("shaft_frequency", tr("Rays of sunlight"), tr("How often rays break through the clouds")),
		_slider("window_light", tr("Light through windows"), tr("Sun and daylight that fall into rooms through windows and open doors; the patch on the floor moves with the time of day")),
		UI.flow([UI.button(tr("Back to standard"), "rotate-ccw", func() -> void:
			for k in LOOK:
				Play.weather.set_value(k, WeatherKinds.range_default(k)))], 6),
	], 8)

# ================================================================ this computer

## The switches that belong to this computer, not to a scene (also in Settings → Table).
static func device_rows() -> VBoxContainer:
	var w := Play.weather
	var box := UI.vbox([], 8)
	var tv := UI.toggle(I18n.t("Weather on the player display"), false, func(on: bool) -> void: Play.sky.set_weather_tv(on))
	var gm := _percent_row(I18n.t("Weather on my map"), I18n.t("How strongly you see it yourself; the players always see all of it. 0 % = not at all."), w.set_gm_strength)
	var eco := UI.toggle(I18n.t("Economy mode"), false, func(on: bool) -> void: w.set_economy(on))
	eco.tooltip_text = I18n.t("Draws the player display a little coarser and with fewer pictures a second while weather moves: for slower computers and large TVs")
	var gentle := UI.toggle(I18n.t("Soft flashes of lightning"), false, func(on: bool) -> void: w.set_gentle(on))
	gentle.tooltip_text = I18n.t("Recommended: bright flashes can be unpleasant, for some people even dangerous")
	var sound := UI.toggle(I18n.t("Sound of the weather"), false, func(on: bool) -> void: w.set_sound(on))
	sound.tooltip_text = I18n.t("Wind, rain, hail and thunder of the weather on the map, quieter under a roof")
	var volume := _percent_row(I18n.t("Volume of the weather"), "", w.set_volume)
	var auto := UI.toggle(I18n.t("Automatic weather sounds"), false, func(on: bool) -> void: Play.sky.set_auto_sounds(on))
	auto.tooltip_text = I18n.t("Off: when the weather changes you are offered matching library sounds. On: they are added to the mixer (and old weather sounds faded out) by themselves.")
	box.set_meta("parts", {"tv": tv, "gm": gm, "eco": eco, "gentle": gentle, "sound": sound, "volume": volume, "auto": auto})
	for c: Control in [tv, gm, eco, gentle, sound, volume, auto]:
		box.add_child(c)
	sync_device(box)
	return box


static func sync_device(box: Control) -> void:
	var w := Play.weather
	var p: Dictionary = box.get_meta("parts")
	(p["tv"] as BaseButton).set_pressed_no_signal(PlaySky.weather_tv_enabled())
	(p["eco"] as BaseButton).set_pressed_no_signal(w.economy())
	(p["gentle"] as BaseButton).set_pressed_no_signal(w.is_gentle())
	(p["sound"] as BaseButton).set_pressed_no_signal(w.has_sound())
	(p["auto"] as BaseButton).set_pressed_no_signal(PlaySky.auto_sounds())
	for row: Array in [[p["gm"], w.gm_strength()], [p["volume"], w.volume()]]:
		var sl: HSlider = (row[0] as Control).get_meta("slider")
		sl.set_value_no_signal(row[1])
		((row[0] as Control).get_meta("value") as Label).text = "%d %%" % roundi(row[1] * 100.0)
	((p["volume"] as Control).get_meta("slider") as HSlider).editable = w.has_sound()


static func _percent_row(title: String, tip: String, set_value: Callable) -> Control:
	var value := UI.label("")
	value.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sl := UI.slider(0.0, 1.0, 0.01, 0.0, func(v: float) -> void:
		value.text = "%d %%" % roundi(v * 100.0)
		set_value.call(v))
	sl.tooltip_text = tip
	sl.scrollable = false
	var v := UI.vbox([UI.hbox([PlayPanel.title_label(title), value], 6), sl], 2)
	v.set_meta("slider", sl)
	v.set_meta("value", value)
	return v

# ================================================================ scenes without a map

func _build_no_map() -> void:
	_no_map.add_child(_small(tr("This scene has no map. Rain, snow and mist lie over the whole player display here; the full weather needs a map.")))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	for k: String in SCREEN:
		var b := _kind_chip(k, group)
		b.pressed.connect(_screen_effect)
		_screen_kinds[k] = b
		flow.add_child(b)
	_no_map.add_child(flow)
	_screen_power = UI.slider(0.1, 1.0, 0.05, 1.0, func(_v: float) -> void: _screen_effect())
	_screen_power.scrollable = false
	_no_map.add_child(UI.vbox([UI.label(tr("Strength")), _screen_power], 2))
	_no_map.add_child(UI.flow([
		UI.button(tr("Flash!"), "zap", func() -> void: Play.flash_lightning()),
		UI.button(tr("Calendar …"), "calendar", _open_calendar, "", tr("Date, time of day, weather and climate of the campaign")),
		UI.button(tr("Matching sounds …"), "music", _offer_sounds, "", tr("Offer library sounds that fit the current weather")),
	], 6))


func _screen_effect() -> void:
	for k: String in _screen_kinds:
		if (_screen_kinds[k] as Button).button_pressed:
			var fx := WeatherKinds.screen_fx(k, _screen_power.value)
			for key: String in fx:
				Play.set_fx(key, fx[key])


func _sync_no_map() -> void:
	var now := WeatherKinds.from_fx(Play.fx)
	for k: String in _screen_kinds:
		(_screen_kinds[k] as Button).set_pressed_no_signal(k == str(now.get("kind", "sun")))

# ================================================================ actions

func _pick(kind: String) -> void:
	var w := Play.weather
	if w.source == "scene" and w.is_on():
		w.play_kind(kind)
	else:
		w.follow_kind(kind, _hold())


func _open_calendar() -> void:
	var v := play_view()
	if v != null:
		v.call("open_calendar", Play.sky.campaign_id)


func _offer_sounds() -> void:
	if Play.sky.offer_now().is_empty():
		App.toast(tr("No matching sounds in the library."), "info")
	else:
		App.toast(tr("Matching sounds are offered in the Sound tab."), "info")


func _prepare_map() -> void:
	for img: Variant in Play.active_map().get("images", []):
		if img is Dictionary and LibPrepareDialog.can_prepare(Library.get_item(str(img.get("asset_id", "")))):
			LibPrepareDialog.open_item(self, str(img["asset_id"]))
			return
	App.toast(tr("This map has no picture that can be prepared."), "info")


func _place_mist() -> void:
	var v := play_view()
	if v == null:
		return
	(v.get("tools") as PlayTools).begin_place(func(pos: Vector2) -> void: Play.weather.add_mist(pos, _radius, _style),
		tr("Click the place for the mist · Esc: cancel"), _radius, MIST_COLORS[_style])

# ================================================================ up to date

func _sync() -> void:
	_run_tick()
	var w := Play.weather
	var map := w.has_map()
	_on_map.visible = map
	_no_map.visible = not map
	if not map:
		_sync_no_map()
		return
	var on := w.covers()
	for s: String in _sources:
		(_sources[s] as Button).set_pressed_no_signal((on or w.decided) and s == w.source)
	var cal: Button = _sources["calendar"]
	cal.disabled = not w.calendar_available() and w.source != "calendar"      # the chosen source stays visible as chosen
	cal.tooltip_text = tr(str(SOURCES[0][2])) if not cal.disabled else _no_calendar()
	for k: String in _kinds:
		(_kinds[k] as Button).set_pressed_no_signal(on and k == w.kind())
	_kind_hint.text = tr("A click changes only this scene.") if (on and w.source == "scene") or not w.calendar_available() \
		else tr("A click also changes the weather in the campaign calendar.")
	_cal_row.expanded = on and w.source == "calendar"
	if _cal_row.is_expanded():
		_back.visible = not CampaignCalendar.active_weather_override(w.campaign_id()).is_empty()
	_settings.expanded = on
	_pause.icon = UI.icon("play" if w.is_paused() else "pause", 18)
	_pause.tooltip_text = tr("Let the weather go on") if w.is_paused() else tr("Stop the weather: the picture stands still")
	_pause.visible = on
	_flash.visible = on
	_slow.visible = on and w.slow and not w.economy()
	sync_device(_device)
	_sync_why()
	_by_hand.visible = on and not w.by_hand().is_empty()
	_by_hand_text.text = tr("By hand: %s") % ", ".join(w.by_hand().map(func(k: String) -> String: return I18n.t(str(BY_HAND[k]))))
	if not on:
		_icon.texture = UI.icon("cloud", 26, AppTheme.MUTED)
		_title.text = I18n.t("No weather##map")
		_line.text = ""
		_line.visible = false
		return
	_line.visible = true
	_icon.texture = UI.icon(WeatherKinds.icon(w.kind()), 26, AppTheme.ACCENT)
	_title.text = WeatherKinds.label(w.kind())
	for key: String in _rows:
		if key != _drag:
			(_rows[key]["slider"] as HSlider).set_value_no_signal(w.get_value(key))
		_value_text(key, w.get_value(key))
		if _rows[key].has("auto"):
			_show_auto([_rows[key]["tag"], _rows[key]["auto"]], w.is_auto(key))
	_show_auto(_dir_auto, w.is_auto("direction"))
	var near: float = DIRECTIONS[0][0]
	for d: Array in DIRECTIONS:
		if absf(angle_difference(deg_to_rad(w.get_value("direction")), deg_to_rad(d[0]))) < absf(angle_difference(deg_to_rad(w.get_value("direction")), deg_to_rad(near))):
			near = d[0]
	for d: Array in DIRECTIONS:
		(_dirs[d[0]] as Button).set_pressed_no_signal(d[0] == near)
		if d[0] == near:
			_dir_text.text = I18n.t(str(d[2]))
	_daylight.set_pressed_no_signal(Play.sky.daylight_on() and Play.sky.level_outdoor())
	_daylight.disabled = Play.sky.light_info().is_empty() or not Play.sky.level_outdoor()
	if not _daylight.disabled:
		_hour_hint.text = "" if w.is_auto("hour") or _daylight.button_pressed \
			else tr("Only the shadows move. To make it dark or bright too, switch on “%s”.") % tr("Brightness follows the time of day")
	else:
		_hour_hint.text = (tr("This level is indoors: its brightness stays as you set it above the map.") if not Play.sky.level_outdoor()
		else tr("Without a campaign calendar the brightness stays as you set it above the map."))
	_hour_hint.visible = not _hour_hint.text.is_empty()
	_fronts.set_pressed_no_signal(w.fronts_on())
	for k: String in _rules:
		(_rules[k] as CheckButton).set_pressed_no_signal(w.rule_on(k))
	_mists.text = tr("%d of %d on this level. One more takes the place of the oldest.") % [w.mist_count(), WeatherClimate.MAX_SOURCES]
	_sync_openings()
	_live_values()


static func _show_auto(parts: Array, auto: bool) -> void:
	(parts[0] as Control).visible = auto
	(parts[1] as Control).visible = not auto


# why the weather is not (or not as wished) in the picture
func _sync_why() -> void:
	var w := Play.weather
	var text := ""
	var prepare := false
	var calendar_on := false
	if not w.covers():
		if w.source == "calendar":
			text = _no_calendar()
			calendar_on = CampaignSettings.module_on(w.campaign_id(), "calendar")
		elif w.decided:
			pass
		elif not WeatherKinds.from_fx(Play.fx).is_empty():
			text = tr("Rain, snow or mist from an earlier version lies over the whole picture. Your first choice here replaces it.")
		elif Play.sky.weather_on_tv():
			text = tr("The calendar weather lies over the whole picture here, rooms included. “Follows the calendar” brings the new weather: wet outside, dry inside.")
	elif not PlaySky.weather_tv_enabled():
		text = tr("The players do not see it: “Weather on the player display” is off (below, in “Display & sound”).")
	elif w.level_open() and not w.has_zones():
		text = tr("This map does not know yet what lies inside: the weather covers everything.")
		prepare = true
	elif w.is_dry():
		text = tr("No open sky on this level: it stays dry here.")
	elif not Play.get_view().animations_enabled:
		text = tr("Animations are switched off: the picture stands still.")
	_why.text = text
	_why.visible = not text.is_empty()
	_prepare.visible = prepare
	_calendar_on.visible = calendar_on
	_prepare.get_parent_control().visible = prepare or calendar_on


# why the calendar gives no weather
func _no_calendar() -> String:
	var w := Play.weather
	return tr("Weather is switched off in the campaign calendar.") if CampaignSettings.module_on(w.campaign_id(), "calendar") \
		else tr("The calendar is switched off in this campaign.")


## Values that move by themselves: once a second while the tab is open.
func _live_values() -> void:
	var w := Play.weather
	if _on_map == null or not w.covers():
		_run_tick()
		return
	for key: String in ["temperature", "pack", "wetness"]:
		if key != _drag:
			(_rows[key]["slider"] as HSlider).set_value_no_signal(w.get_value(key))
			_value_text(key, w.get_value(key))
	_line.text = " · ".join([_text("temperature", w.get_value("temperature")), _text("wind", w.get_value("wind")), _text("hour", w.get_value("hour"))]
		+ ([I18n.t("paused##weather")] if w.is_paused() else []))
	var c := w.clock.climate
	var ground := PackedStringArray()
	if c.pack > 0.03:
		ground.append(I18n.t("snow##ground"))
	if c.ice > 0.3 and c.wetness > 0.03:
		ground.append(tr("frozen puddles"))
	elif c.wetness > 0.03:
		ground.append(tr("puddles"))
	_ground.text = tr("On the ground now: %s") % (", ".join(ground) if not ground.is_empty() else I18n.t("nothing##ground"))
	_front_next.visible = w.fronts_on()
	if w.fronts_on():
		_front_next.text = tr("Next front in %s") % _seconds(c.timer)
	_party.visible = w.rules_on()
	if w.rules_on():
		var lines := PackedStringArray()
		for r: Dictionary in w.rule_rows():
			var parts := PackedStringArray()
			if w.rule_on("sight"):
				parts.append(tr("sees %d %%") % roundi(r["sight"] * 100.0))
			if w.rule_on("ground"):
				parts.append(tr("difficult ground") if r["hard"] else tr("easy ground"))
			lines.append("%s: %s" % [r["name"], " · ".join(parts)])
		_party.text = "\n".join(lines) if not lines.is_empty() else tr("No player characters on this level.")


func _value_text(key: String, v: float) -> void:
	var l: Label = _rows[key]["value"]
	var t := _text(key, v)
	if l.text != t:
		l.text = t


func _text(key: String, v: float) -> String:
	match key:
		"wind": return "%d km/h" % roundi(v)
		"hour": return CalendarDef.time_text(roundi(v * 60.0))
		"temperature":
			return CalendarWeather.temp_text(v, str(CampaignCalendar.read_state(Play.weather.campaign_id()).get("temp_unit", "C")))
		"front_seconds", "front_hold": return _seconds(v)
	return "%d %%" % roundi(v * 100.0)


static func _seconds(v: float) -> String:
	return I18n.t("%d s##seconds") % ceili(v) if v < 90.0 else I18n.t("%d min##minutes") % roundi(v / 60.0)


static func _number(v: float) -> String:
	var t := "%.1f" % v
	return t.replace(".", ",") if I18n.language == "de" else t


func _sync_openings() -> void:
	var w := Play.weather
	var list := w.openings()
	var sig := str(list.map(func(o: Dictionary) -> Array: return [o["id"], o["role"], o["open"], float(o["sky"]) > 0.0]) + [w.roles])
	if sig == _openings_sig and _openings.get_child_count() > 0:
		return
	_openings_sig = sig
	UI.clear(_openings)
	if list.is_empty():
		_openings.add_child(_small(tr("No openings on this level. Mark holes in a roof or in the ground as “Breakthrough” with “Prepare map”; rain, snow and light then fall through them.")))
		return
	_openings.add_child(_small(tr("Rain, snow and light fall through an open hole. They reach deeper levels only where the holes lie above each other. You see them as pills on your map: click one to open or close it.")))
	for i in list.size():
		var o: Dictionary = list[i]
		var id := str(o["id"])
		var on := UI.toggle(tr("Opening %d") % (i + 1), bool(o["open"]), func(v: bool) -> void: w.set_opening(id, v))
		var role := UI.option([[tr("Detected: hole above") if o["auto_role"] == "ceiling" else tr("Detected: hole in the floor"), ""], [tr("Hole above"), "ceiling"], [tr("Hole in the floor"), "floor"]],
			str(w.roles.get(id, "")), func(v: Variant) -> void: w.set_opening_role(id, str(v)))
		role.clip_text = true
		role.fit_to_longest_item = false
		role.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var center := o["center"] as Vector2
		var rows := UI.vbox([UI.hbox([UI.expand(on, true, false), UI.icon_button("crosshair", tr("Show on my map"), func() -> void: Play.get_view().center_on(center))], 6), role], 4)
		if bool(o["open"]) and str(o["role"]) == "ceiling" and float(o["sky"]) <= 0.0:
			rows.add_child(_small(tr("Nothing falls in: the level above is closed here.")))
		rows.mouse_filter = Control.MOUSE_FILTER_PASS
		rows.mouse_entered.connect(_mark_hot.bind("opening:%d" % i, true))
		rows.mouse_exited.connect(_mark_hot.bind("opening:%d" % i, false))
		_openings.add_child(rows)
