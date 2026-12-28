class_name CalendarPanel
extends VBoxContainer
## Full calendar of a campaign: current date/time + weather, advance controls, month view, day details with
## events and session stamps, weather & climate settings with a live TV-effect preview, calendar setup
## (templates, months, weekdays, leap rule, moons). Embedded in the campaign page (campaign/campaign_detail.gd).
##
##   var p := CalendarPanel.new(); parent.add_child(p); p.setup(campaign_id)

const CELL_H := 56.0
## Total width (logical px) the month grid aims for; long weeks get narrower cells down to MIN_CELL_W.
const GRID_W := 540.0
const MIN_CELL_W := 24.0
## Widest grid (logical px) that still fits the calendar card at the minimum window, also inside a design frame;
## longer weeks wrap (R2-3). Cells grow to fill wider cards.
const GRID_MAX_W := 560.0

var campaign_id := ""

var _view_year := 1
var _view_month := 1
var _sel_day := 0
var _last_now_day := 0

var _now_box: HBoxContainer
var _month_title: Label
var _weekday_row: GridContainer
var _grid: GridContainer
var _day_box: VBoxContainer
var _weather_live: VBoxContainer
var _setup_box: VBoxContainer
var _setup_fold: VBoxContainer
var _summary: Label
var _grid_scroll: ScrollContainer
var _wrap_hint: Label
var _preview_holder: Control
var _preview: WeatherFx
var _pending := false
var _stale := false                      # the calendar changed while the panel was hidden
var _pending_def: Dictionary = {}
var _def_timer: Timer
## Setup edit session (CampaignCalendar.definition_anchor): from the first setup edit until the "Calendar setup" fold
## closes, a template is applied or the page is left. Every flush remaps dates from it, so a month shortened and
## lengthened again gives every clamped date back.
var _anchor: Dictionary = {}
var _weather_pick: OptionButton
var _hold_pick: OptionButton
var _tpl_pick: OptionButton
## Sun settings (calgap): fold content, debounced patch, live preview line.
var _sun_box: VBoxContainer
var _sun_preview: Label
var _sun_pending: Dictionary = {}
var _sun_timer: Timer
## Sun settings the section was built from (rebuilt when they change elsewhere, e.g. in the Play calendar dialog).
var _sun_built := ""
## The "Sun & daylight" fold is open: only then the year scan of the preview runs (calgap-fix C2).
var _sun_open := false
var only_setup := false
## Note about a damaged calendar file (calgap-fix C4).
var _problem_box: VBoxContainer


## Card for the campaign page: "Calendar & weather" around a CalendarPanel of the campaign.
static func card(cid: String) -> Control:
	var p := CalendarPanel.new()
	p.setup(cid)
	return CampaignUi.card(I18n.t("Calendar & weather"), p, [], "sun")


## Only what belongs to the world – calendar setup, sun and daylight – unfolded, for the world settings.
## cid: a campaign of the world, or Atlas.world_key() of a world without one.
static func world_setup(cid: String) -> CalendarPanel:
	var p := CalendarPanel.new()
	p.only_setup = true
	p.setup(cid)
	return p


func setup(cid: String) -> void:
	campaign_id = cid
	add_theme_constant_override("separation", UI.s(12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_def_timer = Timer.new()
	_def_timer.one_shot = true
	_def_timer.wait_time = 0.5
	_def_timer.timeout.connect(_flush_def)
	add_child(_def_timer)
	var t := CampaignCalendar.now(cid)
	_jump_to_day(CalendarDef.day_of_minute(t))
	_last_now_day = CalendarDef.day_of_minute(t)
	_build()
	CampaignCalendar.bus().changed.connect(_on_changed)
	visibility_changed.connect(_on_shown)


func _exit_tree() -> void:
	_flush_def()
	_flush_sun()
	_anchor = {}
	if CampaignCalendar.bus().changed.is_connected(_on_changed):
		CampaignCalendar.bus().changed.disconnect(_on_changed)


func _enter_tree() -> void:
	if not campaign_id.is_empty() and is_node_ready() and not CampaignCalendar.bus().changed.is_connected(_on_changed):
		CampaignCalendar.bus().changed.connect(_on_changed)
		_refresh()

# ================================================================ build

func _build() -> void:
	_problem_box = UI.vbox([], 6)
	add_child(_problem_box)
	if only_setup:
		add_theme_constant_override("separation", UI.s(26))
		_setup_box = UI.vbox([], 10)
		add_child(SettingsKit.panel(tr("Calendar setup"), _setup_box))
		_sun_open = true
		add_child(SettingsKit.panel(tr("Sun & daylight"), _sun_section()))
		_fill_setup()
		_refresh()
		return
	_now_box = UI.hbox([], 12)
	add_child(_now_box)
	add_child(_advance_row())
	add_child(_month_section())
	_day_box = UI.vbox([], 8)
	var day_panel := PanelContainer.new()
	day_panel.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 14, 12))
	day_panel.add_child(_day_box)
	add_child(day_panel)
	_weather_live = UI.vbox([], 8)
	add_child(UI.fold(tr("Weather & climate"), _weather_section(), false))
	add_child(UI.fold(tr("Sun & daylight"), _sun_section(), false, _on_sun_fold))
	_setup_box = UI.vbox([], 10)
	_setup_fold = UI.fold(tr("Calendar setup"), _setup_box, false, _on_setup_fold)
	add_child(_setup_fold)
	_fill_setup()
	_refresh()


## Unfolds "Calendar setup" and scrolls to it (settings tab of the campaign page).
func open_setup() -> void:
	if not (_setup_fold.get_meta("collapsible") as Collapsible).is_expanded():
		(_setup_fold.get_meta("header") as Button).pressed.emit()
	await get_tree().create_timer(0.25).timeout       # the fold animates open
	var sc: Node = get_parent()
	while sc != null and not (sc is ScrollContainer):
		sc = sc.get_parent()
	if sc != null and is_instance_valid(_setup_fold):
		(sc as ScrollContainer).scroll_vertical += int(_setup_fold.global_position.y - (sc as ScrollContainer).global_position.y)


func _advance_row() -> Control:
	var cid := campaign_id
	var row := UI.flow([
		UI.button(tr("+10 min"), "clock", func() -> void: CampaignCalendar.advance(cid, 10), "", tr("Advance 10 minutes")),
		UI.button(tr("+1 h"), "clock", func() -> void: CampaignCalendar.advance(cid, 60), "", tr("Advance 1 hour")),
		UI.button(CampaignRules.rest_label(cid, false), "hourglass", func() -> void: CampaignCalendar.short_rest(cid)),
		UI.button(CampaignRules.rest_label(cid, true), "tent", func() -> void: CampaignCalendar.long_rest(cid)),
		UI.button(tr("+1 day"), "sunrise", func() -> void: CampaignCalendar.advance(cid, CalendarDef.MIN_PER_DAY), "", tr("Advance 1 day")),
		UI.button(tr("Travel …"), "footprints", func() -> void: CalendarUi.travel_dialog(self, cid)),
		UI.button(tr("Set date & time …"), "calendar", func() -> void: CalendarUi.set_date_dialog(self, cid), "Flat"),
		UI.icon_button("undo-2", tr("Back 1 hour"), func() -> void: CampaignCalendar.advance(cid, -60), 16),
	], 6)
	return row


func _month_section() -> Control:
	_month_title = UI.h3("")
	_month_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_month_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_month_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var nav := UI.hbox([
		UI.icon_button("chevron-left", tr("Previous month"), func() -> void: _shift_month(-1)),
		_month_title,
		UI.icon_button("chevron-right", tr("Next month"), func() -> void: _shift_month(1)),
		UI.button(I18n.t("Today##calendar"), "circle-dot", _go_today, "Flat", tr("Show the current in-game day")),
	], 6)
	_weekday_row = GridContainer.new()
	_weekday_row.add_theme_constant_override("h_separation", UI.s(4))
	_weekday_row.resized.connect(_update_headers)
	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", UI.s(4))
	_grid.add_theme_constant_override("v_separation", UI.s(4))
	# very long weeks: the grid scrolls sideways instead of widening the page (vertical size = content)
	_grid_scroll = ScrollContainer.new()
	_grid_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_grid_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var inner := UI.vbox([_weekday_row, _grid], 6)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_scroll.add_child(inner)
	SoftEdge.on(_grid_scroll)
	# explains a week that wraps over several rows (R2-3); empty and hidden for weeks that fit one row
	_wrap_hint = UI.muted("", true)
	_wrap_hint.visible = false
	return UI.vbox([nav, _wrap_hint, _grid_scroll], 6)


func _weather_section() -> Control:
	var cid := campaign_id
	var st := CampaignCalendar.read_state(cid)  # reading never creates the calendar (calgap)
	var climates: Array = []
	for c: String in CalendarWeather.CLIMATES:
		climates.append([CalendarWeather.climate_label(c), c])
	var climate := UI.option(climates, str(st["climate"]), func(v: Variant) -> void: CampaignCalendar.set_option(cid, "climate", str(v)))
	var unit := UI.option([[tr("Celsius (°C)"), "C"], [tr("Fahrenheit (°F)"), "F"]], str(st["temp_unit"]), func(v: Variant) -> void: CampaignCalendar.set_option(cid, "temp_unit", str(v)))
	var enabled := UI.toggle(tr("Generate weather"), bool(st["weather_enabled"]), func(on: bool) -> void: CampaignCalendar.set_option(cid, "weather_enabled", on))
	var states: Array = []
	for s: String in CalendarWeather.STATES:
		states.append([CalendarWeather.label(s), s])
		for kind: String in WeatherKinds.KINDS:       # special forms: heat, hail, blizzard, sandstorm
			var to: Array = WeatherKinds.TO_CALENDAR[kind]
			if to[0] == s and to[1] != "":
				states.append([WeatherKinds.label(kind), "%s|%s" % to])
	var pick := UI.option(states, _pick_value(CampaignCalendar.weather_state(cid)))
	_weather_pick = pick  # follows the live weather (_sync_weather_pick)
	var strength := UI.slider(0.1, 1.0, 0.05, 0.6)
	strength.custom_minimum_size.x = UI.s(110)
	strength.tooltip_text = tr("Intensity")
	# how long a hand-set weather holds before it evolves again (calgap)
	var holds: Array = []
	for h: int in CalendarWeather.HOLDS:
		holds.append([I18n.t(CalendarWeather.HOLD_LABELS[h]), h])
	_hold_pick = UI.option(holds, CalendarWeather.HOLD_MIN)
	_hold_pick.tooltip_text = tr("How long the weather you set stays before it changes on its own again")
	var set_btn := UI.button(I18n.t("Set##weather"), "check", func() -> void:
		var v := str(UI.option_value(pick))
		CampaignCalendar.set_weather(cid, v.get_slice("|", 0), strength.value, int(UI.option_value(_hold_pick)), v.get_slice("|", 1) if v.contains("|") else ""))
	var reroll := UI.button(tr("New weather"), "shuffle", func() -> void: CampaignCalendar.reroll_weather(cid), "", tr("Start a new random weather front now"))
	var preview := UI.toggle(tr("Preview TV effect"), false, _toggle_preview)
	_preview_holder = Control.new()
	_preview_holder.custom_minimum_size = UI.sv(0, 0)
	_preview_holder.visible = false
	_preview_holder.clip_contents = true
	var bg := ColorRect.new()
	bg.color = Color("#3d4a35")
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_holder.add_child(UI.full_rect(bg))
	var hint := UI.muted(tr("The weather evolves on its own as time passes (in 4-hour steps), following the climate and the season of the month. Weather you set by hand holds for the chosen time (changes happen at the next 4-hour step), then evolves naturally — or stays until you change it."), true)
	return UI.vbox([
		UI.form_row(tr("Climate"), climate, 110),
		UI.form_row(tr("Temperature"), unit, 110),
		UI.hbox([UI.min_size(Control.new(), 110), enabled]),
		UI.form_row(tr("Weather now"), UI.hbox([pick, strength, set_btn, reroll], 6), 110),
		UI.form_row(tr("Holds"), UI.hbox([_hold_pick], 6), 110),
		hint,
		_weather_live,
		preview,
		_preview_holder,
	], 8)

# ================================================================ refresh

func _on_changed(cid: String) -> void:
	if cid != campaign_id or _pending:
		return
	_pending = true
	(func() -> void:
		_pending = false
		if is_visible_in_tree():
			_refresh()
		else:
			_stale = is_inside_tree()).call_deferred()      # a hidden tab catches up when it is shown


func _on_shown() -> void:
	if _stale and is_visible_in_tree():
		_refresh()


func _refresh() -> void:
	if campaign_id.is_empty():
		return
	_stale = false
	var now_day := CalendarDef.day_of_minute(CampaignCalendar.now(campaign_id))
	if now_day != _last_now_day:
		# follow the clock when the user was looking at "today"
		if _sel_day == _last_now_day:
			_jump_to_day(now_day)
		_last_now_day = now_day
	var def := CampaignCalendar.defn(campaign_id)
	_view_month = clampi(_view_month, 1, (def["months"] as Array).size())
	_fill_problem()
	if only_setup:
		_problem_box.visible = _problem_box.get_child_count() > 0
		_update_summary()
		_update_sun_preview()
		_sync_sun_section()
		return
	_fill_now()
	_fill_grid()
	_fill_day()
	_fill_weather_live()
	_update_summary()
	_update_sun_preview()
	_sync_sun_section()


func _jump_to_day(abs_day: int) -> void:
	var d := CalendarDef.date_of(CampaignCalendar.defn(campaign_id), abs_day)
	_view_year = int(d["year"])
	_view_month = int(d["month"])
	_sel_day = abs_day


func _go_today() -> void:
	_jump_to_day(CalendarDef.day_of_minute(CampaignCalendar.now(campaign_id)))
	_refresh()


func _shift_month(dir: int) -> void:
	var n := (CampaignCalendar.defn(campaign_id)["months"] as Array).size()
	for _i in n + 1:                      # a leap day "month" has no days in normal years: skip it
		_view_month += dir
		if _view_month < 1:
			_view_month = n
			_view_year -= 1
		elif _view_month > n:
			_view_month = 1
			_view_year += 1
		if CalendarDef.month_length(CampaignCalendar.defn(campaign_id), _view_year, _view_month) > 0:
			break
	_refresh()


func _fill_now() -> void:
	UI.clear(_now_box)
	var cid := campaign_id
	var def := CampaignCalendar.defn(cid)
	var t := CampaignCalendar.now(cid)
	var l := CampaignCalendar.light_state(cid)
	var w := CampaignCalendar.weather_state(cid)
	var phase := str(l["phase"])
	_now_box.add_child(UI.icon_rect(str(CampaignCalendar.PHASE_ICONS[phase]), 30, AppTheme.INFO if phase == "night" else AppTheme.ACCENT))
	var title := UI.h2(CalendarDef.datetime_text(def, t))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var sub := UI.muted(now_sub_text(), true)
	var titles := UI.vbox([title, sub], 2)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_now_box.add_child(titles)
	if bool(w.get("enabled", true)):
		var wl := UI.vbox([UI.label(str(w["label"])), UI.muted("%s · %s" % [w["temp_text"], w["wind_text"]])], 0)
		var wbox := UI.hbox([UI.icon_rect(str(w["icon"]), 28, AppTheme.TEXT), wl], 8)
		wbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		wbox.tooltip_text = CalendarWidget.tooltip_text_for(cid)
		wbox.mouse_filter = Control.MOUSE_FILTER_PASS
		_now_box.add_child(wbox)


## calgap-fix C4: a damaged calendar file is never silent — warning with the backup name and what happens to changes.
func _fill_problem() -> void:
	UI.clear(_problem_box)
	var cid := campaign_id
	var text := CalendarWidget.file_problem_text(cid)
	_problem_box.visible = not text.is_empty()
	if text.is_empty():
		return
	var p := CampaignCalendar.file_problem(cid)
	var damaged := str(p.get("state", "")) == "damaged"
	var msg := UI.label(text)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	msg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var btn: Button
	if damaged:
		btn = UI.button(tr("Try again"), "refresh-cw", func() -> void:
			if not CampaignCalendar.retry_load(cid):
				App.toast(tr("The calendar file still cannot be read."), "error")
			_refresh(), "", tr("Read calendar.json again, e.g. after repairing it"))
	else:
		btn = UI.button(I18n.t("OK##calendar-note"), "check", func() -> void: CampaignCalendar.dismiss_file_problem(cid), "Flat", tr("Hide this note"))
	var row := UI.hbox([UI.icon_rect("triangle-alert", 20, AppTheme.WARNING), msg, btn], 10)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.WARNING if damaged else AppTheme.BORDER, 1, 12, 8))
	panel.add_child(row)
	_problem_box.add_child(panel)


## Second line of the now row: campaign day · phase · sunrise / sunset (or midnight sun / polar night) of today.
func now_sub_text() -> String:
	var cid := campaign_id
	var l := CampaignCalendar.light_state(cid)
	var sun := CampaignCalendar.sun_times(cid, CalendarDef.day_of_minute(CampaignCalendar.now(cid)))
	var parts: Array = [CampaignCalendar.campaign_day_text(cid), CampaignCalendar.phase_label(str(l["phase"])), CampaignCalendar.sun_text(sun)]
	if CampaignCalendar.counts_days(cid):
		parts.remove_at(0)
	if not CampaignCalendar.has_calendar(cid):
		parts.append(tr("Calendar starts with the first change"))
	return " · ".join(parts)


func _fill_grid() -> void:
	var cid := campaign_id
	var def := CampaignCalendar.defn(cid)
	_month_title.text = CalendarDef.month_title(def, _view_year, _view_month)
	var cols := maxi(1, (def["weekdays"] as Array).size())
	# calgap-fix R2-3: a week too long for one row of the card wraps over several rows (the weekday headers wrap the
	# same way, so every column keeps its weekday); nothing scrolls sideways at the minimum window
	var per_row := row_columns(cols)
	var segs := ceili(float(cols) / float(per_row))
	var cell_w := cell_width(per_row)
	UI.clear(_weekday_row)
	UI.clear(_grid)
	_weekday_row.columns = per_row
	_grid.columns = per_row
	_wrap_hint.text = tr("A week has %d days here, so each week takes %d rows. The weekday names above wrap the same way.") % [cols, segs] if segs > 1 else ""
	_wrap_hint.visible = segs > 1
	for i in cols:
		var name := str(def["weekdays"][i])
		var l := UI.label(name, "Small")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.custom_minimum_size.x = UI.s(cell_w)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		l.tooltip_text = name
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		_weekday_row.add_child(l)
	_update_headers()
	var first := CalendarDef.day_of(def, _view_year, _view_month, 1)
	var n := CalendarDef.month_length(def, _view_year, _view_month)
	var lead := CalendarDef.weekday(def, first)
	var now_day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	var counts := CampaignCalendar.event_counts(cid, first, first + n - 1)
	var base := first if CalendarDef.is_counter(def) else 0      # a day counter shows its running number
	_weekday_row.visible = not CalendarDef.is_counter(def)
	var weeks := ceili(float(lead + n) / float(cols))
	for wk in weeks:
		if segs > 1 and wk > 0:
			for k in per_row:  # a thin gap row between two wrapped weeks
				_grid.add_child(_filler(0.0, 2.0))
		for p in segs * per_row:
			var s := wk * cols + p
			if p >= cols:
				if wk < weeks - 1:
					_grid.add_child(_filler(cell_w, 0.0))  # pads the last row of a wrapped week
				continue
			if s < lead:
				_grid.add_child(_filler(cell_w, CELL_H))
			elif s - lead < n:
				var i := s - lead
				_grid.add_child(_cell(first + i, base + i + 1, cell_w, now_day, int(counts.get(first + i, 0))))


func _filler(w: float, h: float) -> Control:
	var blank := Control.new()
	blank.custom_minimum_size = UI.sv(w, h)
	blank.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return blank


## Weekday headers: full names when they fit the actual column width, else the longest still distinguishable
## abbreviation that fits (CalendarDef.weekday_abbrevs); the full name stays in the tooltip.
func _update_headers() -> void:
	var names: Array = CampaignCalendar.defn(campaign_id)["weekdays"]
	var cols := names.size()
	if cols == 0 or _weekday_row.get_child_count() != cols:
		return
	var per_row := maxi(1, _weekday_row.columns)  # long weeks wrap (R2-3): the width of one of the row's columns
	var sep := float(UI.s(4))
	var w := (_weekday_row.size.x - sep * float(per_row - 1)) / float(per_row)
	if w <= 1.0:
		w = UI.s(cell_width(per_row))
	w -= UI.s(4)
	var l0 := _weekday_row.get_child(0) as Label
	var font := l0.get_theme_font("font")
	var fs := l0.get_theme_font_size("font_size")
	var fits := func(arr: Array) -> bool:
		if font == null:
			return true
		for x: Variant in arr:
			if font.get_string_size(str(x), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w:
				return false
		return true
	var shown: Array = names
	if not fits.call(names):
		var longest := 1
		for x: Variant in names:
			longest = maxi(longest, str(x).length())
		for n in range(longest - 1, 0, -1):
			shown = CalendarDef.weekday_abbrevs(names, n)
			if fits.call(shown):
				break
	for i in cols:
		var l := _weekday_row.get_child(i) as Label
		if l.text != str(shown[i]):
			l.text = str(shown[i])


## Columns of one grid row for a week of `cols` days: the whole week while it fits GRID_MAX_W at MIN_CELL_W, else the
## week wraps into the fewest rows that fit, split evenly (30 days → 2 rows of 15; calgap-fix R2-3).
static func row_columns(cols: int) -> int:
	cols = maxi(1, cols)
	var fit := maxi(1, floori((GRID_MAX_W + 4.0) / (MIN_CELL_W + 4.0)))
	if cols <= fit:
		return cols
	var rows := ceili(float(cols) / float(fit))
	return ceili(float(cols) / float(rows))


## Minimum cell width (logical px) for a week of `cols` days: ≤ 7 days roomy, long weeks shrink down to MIN_CELL_W.
static func cell_width(cols: int) -> float:
	cols = maxi(1, cols)
	if cols <= 7:
		return clampf(504.0 / float(cols), 44.0, 96.0)
	return maxf(MIN_CELL_W, (GRID_W - 4.0 * float(cols - 1)) / float(cols))


static func _moon_color(m: Dictionary, usual: Color) -> Color:
	var hex := str(m.get("color", ""))
	return Color(hex) if Color.html_is_valid(hex) else usual


func _cell(abs_day: int, day_no: int, cell_w: float, now_day: int, events_n: int) -> Button:
	var cid := campaign_id
	var narrow := cell_w < 44.0  # no room for the temperature / moon marker
	var tiny := cell_w < 32.0  # only the day number and one marker
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = UI.sv(cell_w, CELL_H)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var selected := abs_day == _sel_day
	var today := abs_day == now_day
	var bg := AppTheme.SURFACE3 if selected else AppTheme.SURFACE2
	var border := AppTheme.ACCENT if today else (AppTheme.MUTED if selected else AppTheme.BORDER)
	var bw := 2.0 if today or selected else 1.0
	b.add_theme_stylebox_override("normal", AppTheme.cell(bg, 6, border, bw, 0, 0))
	b.add_theme_stylebox_override("hover", AppTheme.cell(AppTheme.SURFACE3, 6, border if today or selected else AppTheme.MUTED, bw, 0, 0))
	b.add_theme_stylebox_override("pressed", AppTheme.cell(AppTheme.SURFACE3, 6, AppTheme.ACCENT, 2, 0, 0))
	var num := UI.label(str(day_no), "Small" if tiny else ("Accent" if today else ""))
	if tiny and today:
		num.add_theme_color_override("font_color", AppTheme.ACCENT)
	var top := UI.hbox([num, UI.spacer()], 3 if not narrow else 1)
	if events_n > 0:
		var dot := TextureRect.new()
		dot.texture = UI.disc_texture(UI.s(7), AppTheme.ACCENT)
		dot.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		dot.tooltip_text = tr("%d events") % events_n if events_n != 1 else tr("1 event")
		top.add_child(dot)
	var has_session := not CampaignCalendar.sessions_on_day(cid, abs_day).is_empty()
	if has_session and not tiny:
		top.add_child(UI.icon_rect("play", 11, AppTheme.INFO))
	# new / full moon of EVERY moon (calgap): up to two markers in the cell, all of them in the tooltip
	var moon_evs := CampaignCalendar.moon_events_on_day(cid, abs_day)
	var moon_lines: Array = []
	for me: Dictionary in moon_evs:
		moon_lines.append("%s: %s" % [me["name"], I18n.t(CalendarDef.MOON_PHASES[int(me["event"])])])
	if not narrow:
		for k in mini(moon_evs.size(), 2):
			var mr := CalendarUi.moon_rect(int(moon_evs[k]["event"]), 12, _moon_color(moon_evs[k], AppTheme.TEXT if k == 0 else AppTheme.INFO))
			mr.tooltip_text = str(moon_lines[k])
			top.add_child(mr)
	var content := UI.vbox([top], 2)
	var w := CampaignCalendar.day_weather(cid, abs_day)
	if bool(w.get("enabled", true)):
		var deg := float(w["temp"])
		if str(CampaignCalendar.read_state(cid).get("temp_unit", "C")) == "F":
			deg = deg * 1.8 + 32.0
		var wrow := UI.hbox([UI.icon_rect(str(w["icon"]), 15 if not tiny else 13, AppTheme.MUTED)], 4)
		if not narrow:
			wrow.add_child(UI.label("%d°" % int(round(deg)), "Small"))
		content.add_child(wrow)
	var tip := "%s\n%s · %s" % [CalendarDef.date_text(CampaignCalendar.defn(cid), abs_day * CalendarDef.MIN_PER_DAY), w.get("label", ""), w.get("temp_text", "")]
	if not moon_lines.is_empty():
		tip += "\n" + "\n".join(moon_lines)
	if narrow:
		if events_n > 0:
			tip += "\n" + (tr("%d events") % events_n if events_n != 1 else tr("1 event"))
		if has_session:
			tip += "\n" + tr("Session")
	b.tooltip_text = tip
	var m := UI.margin(content, 0, 7 if not narrow else (4 if not tiny else 2), 5)
	for c in m.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(m))
	b.pressed.connect(func() -> void:
		_sel_day = abs_day
		_refresh())
	return b


func _fill_day() -> void:
	UI.clear(_day_box)
	var cid := campaign_id
	var def := CampaignCalendar.defn(cid)
	var day := _sel_day
	var now_t := CampaignCalendar.now(cid)
	var is_today := day == CalendarDef.day_of_minute(now_t)
	var title := UI.h3(CalendarDef.date_text(def, day * CalendarDef.MIN_PER_DAY))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([title], 8)
	if is_today:
		head.add_child(CampaignUi.badge(tr("Current day"), AppTheme.ACCENT))
	else:
		head.add_child(UI.button(tr("Make current day"), "calendar", func() -> void:
			CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + CalendarDef.minute_of_day(now_t), "set"), "Flat",
			tr("Jump to this day (keeps the time of day)")))
	head.add_child(UI.button(tr("Add event"), "plus", func() -> void: CalendarUi.event_dialog(self, cid, {}, day)))
	_day_box.add_child(head)
	var sun := CampaignCalendar.sun_times(cid, day)
	var info: Array = [CampaignCalendar.campaign_day_text(cid, day * CalendarDef.MIN_PER_DAY),
		CalendarDef.SEASON_LABELS.get(CalendarDef.season_of(def, day), "") ,
		CampaignCalendar.sun_text(sun)]
	info[1] = I18n.t(str(info[1]))
	if CampaignCalendar.counts_days(cid):
		info.remove_at(0)
	var info_row := UI.flow([UI.muted(" · ".join(info))], 10)
	var sun_more := CampaignCalendar.sun_detail_text(sun)
	if not sun_more.is_empty():
		var sl := UI.muted(sun_more)
		sl.tooltip_text = tr("Solar noon %s") % CalendarDef.time_text(int(sun["noon"]))
		sl.mouse_filter = Control.MOUSE_FILTER_PASS
		info_row.add_child(sl)
	for m: Dictionary in CampaignCalendar.moons_at(cid, day * CalendarDef.MIN_PER_DAY + 1320):
		var ml := UI.muted("%s: %s" % [m["name"], m["label"]])
		ml.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		info_row.add_child(UI.hbox([CalendarUi.moon_rect(int(m["index"]), 14, _moon_color(m, AppTheme.MUTED)), ml], 4))
	_day_box.add_child(info_row)
	# weather forecast in 4-hour blocks
	var st := CampaignCalendar.read_state(cid)
	if bool(st.get("weather_enabled", true)):
		var fc := UI.hbox([], 6)
		for fw: Dictionary in CampaignCalendar.day_forecast(cid, day):
			var w := fw
			if is_today and CalendarWeather.step_of(now_t) == int(fw["step"]):
				# the highlighted block of today shows the weather now (matches the now row, also right after a GM
				# override set late in the block)
				w = CampaignCalendar.weather_state(cid)
				w["hour"] = fw["hour"]
			var block := UI.vbox([
				UI.label("%02d:00" % int(w["hour"]), "Small"),
				UI.icon_rect(str(w["icon"]), 18, AppTheme.TEXT),
				UI.label(str(w["temp_text"]), "Small"),
			], 2)
			for c in block.get_children():
				if c is Label:
					(c as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var p := PanelContainer.new()
			var cur := is_today and CalendarWeather.step_of(now_t) == int(w["step"])
			p.add_theme_stylebox_override("panel", AppTheme.cell(AppTheme.SURFACE3 if cur else AppTheme.SURFACE, 6, AppTheme.ACCENT if cur else AppTheme.BORDER, 1, 8, 6))
			p.tooltip_text = "%s · %s · %s" % [w["label"], w["temp_text"], w["wind_text"]]
			p.add_child(block)
			p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			fc.add_child(p)
		_day_box.add_child(fc)
	# session stamps
	for s: Dictionary in CampaignCalendar.sessions_on_day(cid, day):
		var sess := Campaigns.get_session(cid, str(s["session_id"]))
		var name := str(sess.get("title", tr("Deleted session")))
		var text := (tr("%s started at %s") if s["which"] == "start" else tr("%s ended at %s")) % [name, CalendarDef.time_text(int(s["minute"]), def)]
		var l := UI.label(text)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_day_box.add_child(UI.hbox([UI.icon_rect("play" if s["which"] == "start" else "circle-stop", 14, AppTheme.INFO), l], 6))
	# events
	var evs := CampaignCalendar.events_on_day(cid, day)
	if evs.is_empty():
		_day_box.add_child(UI.muted(tr("No events on this day. Add festivals, deadlines, appointments or reminders — you get a reminder when the time passes."), true))
	for ev: Dictionary in evs:
		_day_box.add_child(_event_row(ev, day))


func _event_row(ev: Dictionary, day: int) -> Control:
	var cid := campaign_id
	var when := tr("All day") if bool(ev.get("all_day", true)) else CalendarDef.time_text(int(ev["at"]), CampaignCalendar.defn(cid))
	var title := UI.label(str(ev.get("title", "")))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.clip_text = true
	if ev.get("feast") is Dictionary:
		return _feast_row(ev, title)
	var icon := "bell" if bool(ev.get("remind", true)) else "flag"
	if str(ev.get("repeat", "none")) == "yearly":
		icon = "repeat"
	var w := UI.label(when, "Muted")
	w.custom_minimum_size.x = UI.s(64)
	var row := UI.hbox([UI.icon_rect(icon, 14, AppTheme.ACCENT), w, title,
		UI.icon_button("pencil", tr("Edit event"), func() -> void: CalendarUi.event_dialog(self, cid, _original(str(ev["id"])), day), 15),
		UI.icon_button("trash-2", tr("Delete event"), func() -> void:
			UI.confirm(self, tr("Delete event"), tr("Delete “%s”?") % str(ev.get("title", "")), func() -> void: CampaignCalendar.delete_event(cid, str(ev["id"])), tr("Delete")), 15),
	], 6)
	var note := str(ev.get("note", "")).strip_edges()
	if note.is_empty():
		return row
	var nl := UI.muted(note, true)
	nl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	nl.max_lines_visible = 3
	return UI.vbox([row, UI.margin(nl, 0, 92, 0)], 2)


## A festival of the world: changed in the settings of the world.
func _feast_row(ev: Dictionary, title: Label) -> Control:
	var wid := WorldPrefs.world_for(campaign_id)
	var f: Dictionary = ev["feast"]
	if not str(ev["place"]).is_empty():
		title.text += " – " + str(ev["place"])
	title.tooltip_text = title.text
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := UI.hbox([UI.icon_rect("sparkles", 14, AppTheme.ACCENT), UI.min_size(UI.label(tr("Festival"), "Muted"), 64), title,
		UI.icon_button("book-open", tr("Page in the wiki"), func() -> void: WorldEntries.open_feast(wid, f), 15),
		UI.icon_button("pencil", tr("Edit festival of the world"), func() -> void: WorldFeasts.edit(self, wid, f), 15)], 6)
	row.name = "FeastRow"
	var note := str(f.get("note", "")).strip_edges()
	if note.is_empty():
		return row
	var nl := UI.muted(note, true)
	nl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	nl.max_lines_visible = 3
	return UI.vbox([row, UI.margin(nl, 0, 92, 0)], 2)


func _original(id: String) -> Dictionary:
	for ev: Dictionary in CampaignCalendar.events(campaign_id):
		if str(ev.get("id", "")) == id:
			return ev
	return {}


func _fill_weather_live() -> void:
	UI.clear(_weather_live)
	var cid := campaign_id
	var w := CampaignCalendar.weather_state(cid)
	_sync_weather_pick(_pick_value(w))
	if not bool(w.get("enabled", true)):
		_weather_live.add_child(UI.muted(tr("Weather generation is off — maps and the TV show no weather."), true))
		_update_preview()
		return
	var row := UI.hbox([UI.icon_rect(str(w["icon"]), 18, AppTheme.TEXT), UI.label("%s · %s · %s" % [w["label"], w["temp_text"], w["wind_text"]])], 8)
	# the GM override that still drives the weather (set now, or set earlier and evolving since)
	var ov := CampaignCalendar.active_weather_override(cid)
	if not ov.is_empty():
		var badge_text := tr("Set by hand") if bool(ov["forced"]) else tr("Evolved from your setting")
		if bool(ov["forced"]) and CalendarWeather.override_hold(ov) < 0:
			badge_text = tr("Set by hand · until you change it")
		var badge := CampaignUi.badge(badge_text, AppTheme.INFO)
		badge.tooltip_text = tr("Set at %s") % CalendarDef.datetime_text(CampaignCalendar.defn(cid), CalendarWeather.override_start(ov, int(str(ov["step"]))))
		row.add_child(badge)
		row.add_child(UI.button(tr("Back to generated"), "rotate-ccw", func() -> void: CampaignCalendar.clear_weather_override(cid), "Flat"))
	_weather_live.add_child(row)
	var fx: Array = w.get("fx", [])
	var fx_names: Array = []
	for k: String in fx:
		fx_names.append(_fx_label(k))
	_weather_live.add_child(UI.form_row(tr("TV effects"), UI.label(", ".join(fx_names) if not fx_names.is_empty() else tr("None")), 110))
	var tags: Array = w.get("sounds", [])
	var sounds := CampaignCalendar.suggest_ambience(cid, 6)
	var names: Array = []
	for it in sounds:
		names.append(str(it["name"]))
	var sound_text := ", ".join(names) if not names.is_empty() else tr("No matching sounds in your library (searched for: %s).") % ", ".join(tags)
	var sl := UI.label(sound_text, "" if not names.is_empty() else "Muted")
	sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_weather_live.add_child(UI.form_row(tr("Ambience"), sl, 110))
	_update_preview()


## Entry of the picker "Weather now": the state, or "state|variant".
static func _pick_value(w: Dictionary) -> String:
	var v := str(w.get("variant", ""))
	return str(w.get("state", "clear")) + ("|" + v if not v.is_empty() else "")


## The "Weather now" picker shows the current weather (not the one from when the panel was built), unless the GM is
## choosing in it right now.
func _sync_weather_pick(state: String) -> void:
	if _weather_pick == null or not is_instance_valid(_weather_pick):
		return
	if _weather_pick.has_focus() or _weather_pick.get_popup().visible:
		return
	UI.option_select(_weather_pick, state)


static func _fx_label(k: String) -> String:
	match k:
		"rain":
			return I18n.t("Rain##weather")
		"snow":
			return I18n.t("Snow##weather")
		"fog":
			return I18n.t("Fog##weather")
		"lightning":
			return I18n.t("Lightning")
		"wind":
			return I18n.t("Wind gusts")
		"clouds":
			return I18n.t("Cloud shadows")
	return k

# ================================================================ preview

func _toggle_preview(on: bool) -> void:
	if on and _preview == null:
		_preview = WeatherFx.new()
		_preview_holder.add_child(UI.full_rect(_preview))
	if _preview != null:
		_preview.follow(campaign_id if on else "")
	UI.slide(_preview_holder, on, 200, "y")
	if not on and _preview != null:
		_preview.set_effects({})


func _update_preview() -> void:
	if _preview != null and not _preview.campaign_id.is_empty():
		_preview.set_effects(CampaignCalendar.fx_state(campaign_id))

# ================================================================ sun & daylight (calgap)

func _sun_section() -> Control:
	_sun_box = UI.vbox([], 8)
	_sun_timer = Timer.new()
	_sun_timer.one_shot = true
	_sun_timer.wait_time = 0.4
	_sun_timer.timeout.connect(_flush_sun)
	add_child(_sun_timer)
	_fill_sun()
	return _sun_box


func _on_sun_fold(expanded: bool) -> void:
	_sun_open = expanded
	if not expanded:
		_flush_sun()
	else:
		_update_sun_preview()


## Builds the sun settings (rebuilt after a mode switch / table fill; number fields are debounced, not rebuilt).
func _fill_sun() -> void:
	if _sun_box == null:
		return
	UI.clear(_sun_box)
	var cid := campaign_id
	_sun_built = str(CampaignCalendar.sun_settings(cid))
	var sun: Dictionary = CampaignCalendar.sun_settings(cid).duplicate(true)
	var mode := str(sun.get("mode", "climate"))
	var climate := str(CampaignCalendar.read_state(cid).get("climate", "temperate"))
	var lat_climate := float(CalendarSun.CLIMATE_LATITUDE.get(climate, 50.0))
	var modes: Array = []
	for m: String in CalendarSun.MODES:
		var lbl := I18n.t(CalendarSun.MODE_LABELS[m])
		if m == "climate":
			lbl = tr("From the climate (%s: %s)") % [CalendarWeather.climate_label(climate), _lat_text(lat_climate)]
		modes.append([lbl, m])
	var mode_pick := UI.option(modes, mode, func(v: Variant) -> void: apply_sun({"mode": str(v)}))
	_sun_box.add_child(UI.form_row(tr("Sun model"), mode_pick, 130))
	if mode == "climate":
		_sun_box.add_child(UI.muted(tr("Sunrise and sunset follow the latitude of the climate. Choose “Latitude” for your own value, or “Table per month” to type the times yourself."), true))
	else:
		var lat := UI.spin(-90.0, 90.0, 0.1, float(sun["latitude"]), func(v: float) -> void: _edit_sun({"latitude": v}), "°")
		lat.tooltip_text = tr("Distance from the equator. North or south makes no difference here: the seasons of the months say when it is summer.")
		var lat_row := UI.hbox([lat, _hint(tr("0° = equator · 50° = central Europe · above 66.6° midnight sun and polar night"))], 8)
		_sun_box.add_child(UI.form_row(tr("Latitude"), lat_row, 130))
		if mode == "table":
			_sun_box.add_child(UI.hbox([UI.min_size(Control.new(), 130), _hint(tr("Months without a row follow this latitude."))], 8))
	# solar noon
	var noon := UI.spin(-720, 720, 5, float(sun["noon_offset"]), func(v: float) -> void: _edit_sun({"noon_offset": int(v)}), " " + tr("min"))
	noon.tooltip_text = tr("Shifts sunrise, solar noon and sunset, e.g. +60 for a world that keeps “summer time” or lies in the west of its time zone.")
	_sun_box.add_child(UI.form_row(tr("Solar noon"), UI.hbox([noon, _hint(tr("minutes after 12:00"))], 8), 130))
	var eot := UI.check(tr("Solar noon drifts over the year like on Earth (up to ±16 min)"), bool(sun["equation_of_time"]), func(on: bool) -> void: apply_sun({"equation_of_time": on}))
	_sun_box.add_child(UI.hbox([UI.min_size(Control.new(), 130), eot]))
	# twilight
	var tw := UI.spin(0, 360, 5, float(sun["twilight"]), func(v: float) -> void: _edit_sun({"twilight": int(v)}), " " + tr("min"))
	tw.tooltip_text = tr("Minutes from the first light to sunrise (and from sunset to dark) at the equinox. 0 = natural twilight, which is longer in summer and far from the equator.")
	_sun_box.add_child(UI.form_row(tr("Twilight"), UI.hbox([tw, _hint(tr("0 = natural"))], 8), 130))
	if mode != "table":
		var tilt := UI.spin(0.0, 90.0, 0.01, float(sun["tilt"]), func(v: float) -> void: _edit_sun({"tilt": v}), "°")
		tilt.tooltip_text = tr("How strongly day length changes with the seasons. Earth: 23.44°. 0° = the same day length all year.")
		_sun_box.add_child(UI.form_row(tr("Axial tilt"), UI.hbox([tilt, _hint(tr("Earth: 23.44°"))], 8), 130))
	var def := CampaignCalendar.defn(cid)
	var year := int(CalendarDef.split(def, CampaignCalendar.now(cid))["year"])
	var sol := UI.spin(0, CalendarDef.year_length(def, year), 1, float(sun["solstice_day"]), func(v: float) -> void: _edit_sun({"solstice_day": int(v)}))
	sol.tooltip_text = tr("Day of the year with the longest day. 0 = automatic: shortly before the middle of the summer months.")
	_sun_box.add_child(UI.form_row(tr("Longest day"), UI.hbox([sol, _hint(tr("day of the year · 0 = automatic"))], 8), 130))
	if mode == "table":
		_sun_box.add_child(_sun_table(sun, def, climate, year))
	_sun_preview = UI.muted("", true)
	_sun_preview.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_sun_box.add_child(_sun_preview)
	_sun_box.add_child(UI.muted(tr("Maps that follow the time of day get dawn, daylight, dusk and night from this. A day always has 24 hours."), true))
	_update_sun_preview()


## Table per month: sunrise, sunset and polar state; empty rows follow the latitude.
func _sun_table(sun: Dictionary, def: Dictionary, climate: String, year: int) -> Control:
	var cid := campaign_id
	var box := UI.vbox([], 4)
	var rows: Array = (sun.get("table", []) as Array).duplicate(true)
	var n := (def["months"] as Array).size()
	rows.resize(maxi(rows.size(), n))
	var model := CalendarSun.table_from_latitude(def, sun, climate, year)  # placeholders: what the latitude gives
	var polar_items := [[tr("Rises and sets"), ""], [tr("Midnight sun"), "day"], [tr("Polar night"), "night"]]
	var heads: Array = []
	for pair: Array in [[tr("Month"), 130], [I18n.t("Sunrise##table"), 76], [I18n.t("Sunset##table"), 76], [I18n.t("Sun##sky"), 0]]:
		var hl := UI.label(str(pair[0]), "Small")
		if int(pair[1]) > 0:
			hl.custom_minimum_size.x = UI.s(int(pair[1]))
			hl.size_flags_horizontal = Control.SIZE_FILL
			hl.clip_text = true
			hl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		heads.append(hl)
	box.add_child(UI.hbox(heads, 6))
	for i in n:
		var idx := i
		var row: Variant = rows[i]
		var has := row is Dictionary
		var mrow: Dictionary = model[i] if i < model.size() else {"sunrise": 360, "sunset": 1080, "polar": ""}
		var name := UI.label(CalendarDef.month_name(def, i + 1))
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.custom_minimum_size.x = UI.s(130)
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name.clip_text = true
		# calgap-fix C6: in a polar month the two times are its twilight (polar night: first / last light around noon;
		# midnight sun: the dim hours around midnight); a normal month has sunrise / sunset
		var shown: Dictionary = row if has else mrow
		var pol := str(shown["polar"])
		var keys := ["sunrise", "sunset"] if pol == "" else ["twilight_from", "twilight_to"]
		var tip := tr("Time as HH:MM. Empty = from the latitude (shown in grey).")
		if pol == "night":
			tip = tr("Polar night: first and last light around noon (twilight). Empty = dark all day.")
		elif pol == "day":
			tip = tr("Midnight sun: from when until when the low sun dims the light around midnight. Empty = bright all night.")
		var model_same := str(mrow["polar"]) == pol
		var edits: Array = []
		for k: String in keys:
			var key := k
			var ph := CalendarSun.time_or_dash(int(mrow.get(key, -1))) if model_same else "—"
			var val := ""
			if has and int(row.get(key, -1)) >= 0:
				val = CalendarDef.time_text(int(row[key]))
			var e := UI.line_edit(ph, val, func(t: String) -> void: _edit_sun_row(idx, key, t, edits))
			e.custom_minimum_size.x = UI.s(76)
			e.size_flags_horizontal = Control.SIZE_FILL
			e.tooltip_text = tip
			if pol != "":
				# twilight times, not sunrise / sunset: shown in blue (explained below the table)
				e.add_theme_color_override("font_color", AppTheme.INFO)
				e.add_theme_color_override("font_placeholder_color", Color(AppTheme.INFO, 0.55))
			edits.append(e)
		var rise: LineEdit = edits[0]
		var sset: LineEdit = edits[1]
		var polar := UI.option(polar_items, pol, func(v: Variant) -> void: _edit_sun_row(idx, "polar", str(v)))
		box.add_child(UI.hbox([name, rise, sset, polar], 6))
	box.add_child(UI.flow([
		UI.button(tr("Fill from latitude"), "sunrise", func() -> void:
			var cur: Dictionary = CampaignCalendar.sun_settings(cid)
			apply_sun({"table": CalendarSun.table_from_latitude(CampaignCalendar.defn(cid), cur, climate, year)}), "Flat",
			tr("Write the times the latitude gives into every month, as a start for your own values")),
		UI.button(tr("Clear table"), "eraser", func() -> void: apply_sun({"table": []}), "Flat", tr("All months follow the latitude again")),
	], 6))
	box.add_child(UI.muted(tr("The times apply to the middle of each month; the days in between change smoothly. Midnight sun and polar night hold for the whole month. In those months the two times (blue) are the twilight: around noon in a polar night (empty = dark all day), around midnight under the midnight sun (empty = bright all night)."), true))
	return box


## Debounced change of a sun setting (number fields keep their focus).
func _edit_sun(patch: Dictionary) -> void:
	for k: Variant in patch:
		_sun_pending[k] = patch[k]
	if _sun_timer != null:
		_sun_timer.start()


## A table cell changed: HH:MM text for sunrise / sunset, "" | "day" | "night" for polar. Invalid times are ignored
## until they parse; an empty time on a row that only had that time clears the row.
func _edit_sun_row(idx: int, key: String, value: String, fields: Array = []) -> void:
	var sun := CampaignCalendar.sun_settings(campaign_id)
	var rows: Array = (_sun_pending.get("table", sun.get("table", [])) as Array).duplicate(true)
	var def := CampaignCalendar.defn(campaign_id)
	rows.resize(maxi(rows.size(), (def["months"] as Array).size()))
	var row: Dictionary = (rows[idx] as Dictionary).duplicate() if rows[idx] is Dictionary else {}
	if row.is_empty():
		var climate := str(CampaignCalendar.read_state(campaign_id).get("climate", "temperate"))
		var year := int(CalendarDef.split(def, CampaignCalendar.now(campaign_id))["year"])
		var model := CalendarSun.table_from_latitude(def, sun, climate, year)
		row = (model[idx] as Dictionary).duplicate() if idx < model.size() else CalendarSun.sanitize_row({})
	if key == "polar":
		if str(row.get("polar", "")) == value:
			return
		row["polar"] = value
		row.erase("twilight_from")
		row.erase("twilight_to")
		row.erase("twilight")
		# a polar state the latitude also gives: start from its twilight
		var mrow := _model_row(idx)
		if value != "" and str(mrow.get("polar", "")) == value:
			for k: String in ["twilight_from", "twilight_to", "twilight"]:
				if mrow.has(k):
					row[k] = mrow[k]
		elif value == "" and str(mrow.get("polar", "")) == "":
			for k: String in ["sunrise", "sunset", "twilight"]:
				if mrow.has(k):
					row[k] = mrow[k]
		rows[idx] = row
		apply_sun({"table": rows})  # the two time fields change their meaning: rebuild
		return
	var m := CalendarSun.parse_time(value)
	if key.begins_with("twilight_") and value.strip_edges().is_empty():
		m = -1  # polar month without twilight: dark all day / bright all night
	elif m < 0:
		return
	if key.begins_with("twilight_"):
		var other := "twilight_to" if key == "twilight_from" else "twilight_from"
		if m < 0:
			row.erase("twilight_from")
			row.erase("twilight_to")
		else:
			row[key] = m
			if int(row.get(other, -1)) < 0:
				# the first time of a new window: the other end mirrors it around noon (night) / midnight (day)
				var centre := 720 if str(row.get("polar", "")) == "night" else 0
				row[other] = posmod(2 * centre - m, 1440)
				if fields.size() == 2:
					var peer: LineEdit = fields[1] if key == "twilight_from" else fields[0]
					if is_instance_valid(peer) and peer.text.strip_edges().is_empty():
						peer.text = CalendarDef.time_text(int(row[other]))
		row.erase("twilight")  # typed by hand: the light follows the window (no model ramp)
	else:
		row[key] = m
	rows[idx] = row
	_edit_sun({"table": rows})


## The latitude model's row for month idx (placeholders, starting values).
func _model_row(idx: int) -> Dictionary:
	var def := CampaignCalendar.defn(campaign_id)
	var climate := str(CampaignCalendar.read_state(campaign_id).get("climate", "temperate"))
	var year := int(CalendarDef.split(def, CampaignCalendar.now(campaign_id))["year"])
	var model := CalendarSun.table_from_latitude(def, CampaignCalendar.sun_settings(campaign_id), climate, year)
	return model[idx] if idx < model.size() else CalendarSun.sanitize_row({})


func _flush_sun() -> void:
	if _sun_pending.is_empty() or campaign_id.is_empty():
		return
	var p := _sun_pending
	_sun_pending = {}
	if _sun_timer != null:
		_sun_timer.stop()
	CampaignCalendar.set_sun(campaign_id, p)
	_sun_built = str(CampaignCalendar.sun_settings(campaign_id))  # own edit: the inputs already show it


## Apply sun settings at once and rebuild the section (mode switch, table fill / clear, checkbox).
func apply_sun(patch: Dictionary) -> void:
	for k: Variant in patch:
		_sun_pending[k] = patch[k]
	_flush_sun()
	_fill_sun.call_deferred()


## Rebuild the sun section when its settings were changed outside it — never while the GM types in it.
func _sync_sun_section() -> void:
	if _sun_box == null or not _sun_pending.is_empty():
		return
	if str(CampaignCalendar.sun_settings(campaign_id)) == _sun_built:
		return
	var vp := get_viewport()
	var focus := vp.gui_get_focus_owner() if vp != null else null
	if focus != null and _sun_box.is_ancestor_of(focus):
		return
	_fill_sun()


## The preview (with its year scan) is only computed while the fold is open (calgap-fix C2).
func _update_sun_preview() -> void:
	if _sun_open and _sun_preview != null and is_instance_valid(_sun_preview):
		_sun_preview.text = sun_preview_text()


## "Today: Sunrise 05:12 · Sunset 21:40 · Day length … / Longest day: 21 June (16 h 22 min) · Shortest day: …"
func sun_preview_text() -> String:
	var cid := campaign_id
	var def := CampaignCalendar.defn(cid)
	var today := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	var sun_today := CampaignCalendar.sun_times(cid, today)
	var line1 := tr("Today: %s") % CampaignCalendar.sun_text(sun_today)
	var more := CampaignCalendar.sun_detail_text(sun_today)
	if not more.is_empty():
		line1 += " · " + more
	var ext := CampaignCalendar.year_sun_extremes(cid, int(CalendarDef.date_of(def, today)["year"]))
	var parts: Array = []
	if int(ext["polar_day_days"]) > 0:
		parts.append(tr("Midnight sun on %d days of the year") % int(ext["polar_day_days"]))
	else:
		parts.append(tr("Longest day: %s (%s)") % [_day_month(def, int(ext["longest_day"])), CalendarDef.duration_text(int(ext["longest_minutes"]))])
	if int(ext["polar_night_days"]) > 0:
		parts.append(tr("Polar night on %d days of the year") % int(ext["polar_night_days"]))
	else:
		parts.append(tr("Shortest day: %s (%s)") % [_day_month(def, int(ext["shortest_day"])), CalendarDef.duration_text(int(ext["shortest_minutes"]))])
	return line1 + "\n" + " · ".join(parts)


## A muted hint next to a field that wraps instead of widening the page.
static func _hint(text: String) -> Label:
	var l := UI.muted(text, true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func _day_month(def: Dictionary, abs_day: int) -> String:
	var d := CalendarDef.date_of(def, abs_day)
	return I18n.t("{d} {m}").format({"d": d["day"], "m": CalendarDef.month_name(def, int(d["month"]))})


static func _lat_text(lat: float) -> String:
	var a := absf(lat)
	return ("%d°" % roundi(a)) if is_equal_approx(a, roundf(a)) else ("%.1f°" % a)

# ================================================================ calendar setup

func _fill_setup() -> void:
	UI.clear(_setup_box)
	var cid := campaign_id
	var def := CampaignCalendar.defn(cid)
	var templates := CalendarFiles.choices()
	var current := str(def.get("template", "gregorian"))
	if not templates.any(func(p: Array) -> bool: return p[1] == current):
		current = "custom"
		templates.append([I18n.t(CalendarDef.TEMPLATE_LABELS["custom"]), "custom"])
	var tpl := UI.option(templates, current)
	_tpl_pick = tpl
	var apply := UI.button(tr("Apply template"), "layout-grid", func() -> void:
		var key := str(UI.option_value(tpl))
		if key == "custom":
			return
		var found := CalendarFiles.definition(key)
		if found.has("error"):
			App.toast(str(found["error"]), "error")
			return
		UI.confirm(self, tr("Apply template"), tr("Replace months, weekdays, leap rule and moons with the template? The current date (year, month, day) is kept."), func() -> void:
			_pending_def = {}
			_anchor = {}
			for k: String in ["eras", "before", "clock", "watches"]:    # the template says nothing about them
				if CampaignCalendar.defn(cid).has(k) and not (found["def"] as Dictionary).has(k):
					found["def"][k] = CampaignCalendar.defn(cid)[k]
			CampaignCalendar.switch_calendar(cid, found["def"], found.get("start"))
			_go_today()
			_fill_setup.call_deferred(), tr("Apply")))
	var files := UI.icon_button("ellipsis", tr("Calendar files"), func() -> void: UI.context_menu(self, [
		[tr("Import calendar file …"), "folder-open", func() -> void: CalendarFiles.import_dialog(self, func(_id: String) -> void: _fill_setup.call_deferred())],
		[tr("Save as calendar file …"), "save", func() -> void:
			_flush_def()
			CalendarFiles.save_dialog(self, cid, func(_id: String) -> void: _fill_setup.call_deferred())],
		[tr("Show the calendar folder"), "folder", func() -> void: OS.shell_open(CalendarFiles.dir())],
	]))
	_setup_box.add_child(UI.form_row(tr("Template"), UI.flow([tpl, apply, files], 6), 110))
	_summary = UI.muted("", true)
	_setup_box.add_child(_summary)
	_update_summary()
	if CalendarDef.is_counter(def):
		_setup_clock(def)
		return                           # nothing else to set up: no months, weekdays or years
	var era := UI.line_edit(tr("e.g. “AE”"), str(def.get("era", "")), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["era"] = t))
	_setup_box.add_child(UI.form_row(tr("Year suffix"), era, 110))
	var fmt := UI.line_edit(CalendarDef.date_text(def, CampaignCalendar.now(cid)), str(def.get("date_format", "")), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["date_format"] = t.strip_edges()))
	fmt.tooltip_text = tr("How dates are written. {d} = day, {m} = month, {y} = year, {wd} = weekday. Empty = the usual form.")
	fmt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_setup_box.add_child(UI.form_row(tr("Date text"), fmt, 110))
	# months
	var months_box := UI.vbox([], 4)
	var seasons: Array = []
	for s: String in CalendarDef.SEASONS:
		seasons.append([I18n.t(CalendarDef.SEASON_LABELS[s]), s])
	var head := UI.hbox([UI.min_size(UI.label(tr("Name"), "Small"), 160), UI.min_size(UI.label(tr("Days"), "Small"), 86), UI.min_size(UI.label(tr("+ in leap years"), "Small"), 86), UI.label(tr("Season"), "Small")], 6)
	months_box.add_child(head)
	for i in (def["months"] as Array).size():
		var m: Dictionary = def["months"][i]
		var idx := i
		var name := UI.line_edit(tr("Month name"), str(m["name"]), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["months"][idx]["name"] = t))
		name.custom_minimum_size.x = UI.s(160)
		name.size_flags_horizontal = Control.SIZE_FILL
		var days := UI.spin(0 if Store.i(m["days"]) == 0 else 1, 1000, 1, Store.i(m["days"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["months"][idx]["days"] = int(v)))
		days.custom_minimum_size.x = UI.s(86)
		var leap := UI.spin(0, 100, 1, Store.i(m["leap_days"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["months"][idx]["leap_days"] = int(v)))
		leap.custom_minimum_size.x = UI.s(86)
		var season := UI.option(seasons, str(m["season"]), func(v: Variant) -> void: _edit_def(func(d: Dictionary) -> void: d["months"][idx]["season"] = str(v)))
		var del := UI.icon_button("trash-2", tr("Remove month"), func() -> void: _confirm_remove_month(idx), 15)
		del.disabled = (def["months"] as Array).size() <= 1
		months_box.add_child(UI.hbox([name, days, leap, season, del], 6))
	var n_months := (def["months"] as Array).size()
	months_box.add_child(UI.hbox([UI.button(tr("Add month"), "plus", func() -> void:
		_structural(func(d: Dictionary) -> void: (d["months"] as Array).append(CalendarDef.month(I18n.t("Month %d") % ((d["months"] as Array).size() + 1), 30, 0, "spring")),
			CampaignCalendar.insertion_map(n_months, n_months)), "Flat")]))
	_setup_box.add_child(UI.section(tr("Months"), months_box))
	# week
	var wd := UI.line_edit(tr("Comma-separated names"), ", ".join(def["weekdays"]), func(t: String) -> void:
		var names: Array = []
		for p in t.split(",", false):
			if not p.strip_edges().is_empty():
				names.append(p.strip_edges())
		if not names.is_empty():
			_edit_def(func(d: Dictionary) -> void: d["weekdays"] = names))
	wd.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var first_pairs: Array = []
	for i in (def["weekdays"] as Array).size():
		first_pairs.append([str(def["weekdays"][i]), i])
	var first := UI.option(first_pairs, Store.i(def["epoch_weekday"]), func(v: Variant) -> void: _edit_def(func(d: Dictionary) -> void: d["epoch_weekday"] = int(v)))
	first.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_setup_box.add_child(UI.section(tr("Week"), UI.vbox([
		UI.form_row(tr("Weekdays"), wd, 110),
		UI.form_row(tr("Year 1 starts on"), first, 110),
		UI.check(tr("Every month starts with the first weekday"), bool(def.get("week_restarts", false)), func(on: bool) -> void: _edit_def(func(d: Dictionary) -> void: d["week_restarts"] = on)),
	], 6)))
	# leap rule
	var leap_rule: Dictionary = def["leap"]
	var every := UI.spin(0, 1000, 1, Store.i(leap_rule["every"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["leap"]["every"] = int(v)))
	var ex := UI.spin(0, 10000, 1, Store.i(leap_rule["except_every"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["leap"]["except_every"] = int(v)))
	var un := UI.spin(0, 100000, 1, Store.i(leap_rule["unless_every"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["leap"]["unless_every"] = int(v)))
	_setup_box.add_child(UI.section(tr("Leap years"), UI.vbox([
		UI.flow([UI.label(I18n.t("Every##leap")), every, UI.label(tr("years, except every")), ex, UI.label(tr("years, unless every")), un, UI.label(I18n.t("years##leap"))], 6),
		UI.muted(tr("0 = never. Gregorian: 4 / 100 / 400. In a leap year every month gets its “+ in leap years” days."), true),
	], 6)))
	# moons
	var moons_box := UI.vbox([], 4)
	for i in (def["moons"] as Array).size():
		var mo: Dictionary = def["moons"][i]
		var idx := i
		var mname := UI.line_edit(tr("Moon name"), str(mo["name"]), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["moons"][idx]["name"] = t))
		mname.custom_minimum_size.x = UI.s(160)
		mname.size_flags_horizontal = Control.SIZE_FILL
		var period := UI.spin(0.5, 1000.0, 0.01, Store.f(mo["period"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["moons"][idx]["period"] = v))
		period.suffix = tr("days")
		period.custom_minimum_size.x = UI.s(120)
		var offset := UI.spin(-100000.0, 100000.0, 0.1, Store.f(mo["offset"]), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["moons"][idx]["offset"] = v))
		offset.tooltip_text = tr("Shifts the cycle: days added before computing the phase")
		offset.custom_minimum_size.x = UI.s(120)
		var paint := UI.color_button(str(mo.get("color", "")) if not str(mo.get("color", "")).is_empty() else "#e8ecf5", func(hex: String) -> void: _edit_def(func(d: Dictionary) -> void: d["moons"][idx]["color"] = hex))
		paint.tooltip_text = tr("Colour of the moon: in the calendar and a little in the light of the night")
		moons_box.add_child(UI.hbox([mname, period, offset, paint,
			UI.icon_button("trash-2", tr("Remove moon"), func() -> void: _structural(func(d: Dictionary) -> void: (d["moons"] as Array).remove_at(idx)), 15)], 6))
	if (def["moons"] as Array).is_empty():
		moons_box.add_child(UI.muted(tr("No moons.")))
	moons_box.add_child(UI.hbox([UI.button(tr("Add moon"), "moon", func() -> void:
		_structural(func(d: Dictionary) -> void: (d["moons"] as Array).append(CalendarDef.moon(I18n.t("Moon"), 28.0, 0.0))), "Flat")]))
	_setup_box.add_child(UI.section(tr("Moons"), moons_box))
	_setup_eras(def)
	_setup_clock(def)


## Named eras: the years count anew from each of them.
func _setup_eras(def: Dictionary) -> void:
	var box := UI.vbox([], 4)
	box.name = "Eras"
	var list: Array = def["eras"] if def.get("eras") is Array else []
	for i in list.size():
		var e: Dictionary = list[i]
		var name_ := UI.line_edit(tr("e.g. after the Fall"), str(e.get("name", "")), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["eras"][i]["name"] = t))
		name_.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var from := UI.spin(-99999, 99999, 1, Store.i(e.get("from", 1), 1), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["eras"][i]["from"] = int(v)))
		box.add_child(UI.hbox([name_, UI.label(tr("begins in year")), from,
			UI.icon_button("trash-2", tr("Remove era"), func() -> void:
				_flush_def()
				var page := str(CampaignCalendar.defn(campaign_id)["eras"][i].get("page", ""))
				_structural(func(d: Dictionary) -> void: (d["eras"] as Array).remove_at(i))
				WorldEntries.drop_era(WorldPrefs.world_for(campaign_id), page), 15)], 6))
	if not list.is_empty():
		var before := UI.line_edit(tr("e.g. before the Fall"), str(def.get("before", "")), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["before"] = t))
		before.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(tr("Years before the first era"), before, 180))
	var more := UI.button(tr("Add era"), "plus", func() -> void:
		var y := int(CalendarDef.split(def, CampaignCalendar.now(campaign_id))["year"])
		_structural(func(d: Dictionary) -> void:
			var l: Array = d["eras"] if d.get("eras") is Array else []
			l.append({"name": tr("Era %d") % (l.size() + 1), "from": 1 if l.is_empty() else y})
			d["eras"] = l), "Flat")
	more.name = "AddEra"
	box.add_child(UI.hbox([more]))
	box.add_child(UI.muted(tr("The years count anew from every era: year 1412 becomes “412 after the Fall”. Where you type a date, the running year stays. Every era has its entry in the wiki."), true))
	_setup_box.add_child(UI.section(tr("Eras"), box))


## How the time of day is written, and names for it.
func _setup_clock(def: Dictionary) -> void:
	var box := UI.vbox([], 4)
	box.name = "Clock"
	var mode := UI.option([[tr("24 hours (14:30)"), ""], [tr("12 hours (2:30 pm)"), "12"], [tr("Names of the times of day"), "names"], [tr("Time and name"), "both"]],
		str(def.get("clock", "")), func(v: Variant) -> void: _structural(func(d: Dictionary) -> void:
			d["clock"] = str(v)
			if str(v) in ["names", "both"] and not d.get("watches") is Array:
				d["watches"] = [[tr("Dawn##watch"), 5], [tr("Morning##watch"), 8], [tr("Noon##watch"), 12], [tr("Afternoon##watch"), 14], [tr("Evening##watch"), 18],
					[tr("Night##watch"), 22]].map(func(w: Array) -> Dictionary: return {"name": w[0], "from": w[1]})))
	mode.name = "ClockMode"
	box.add_child(UI.form_row(tr("Time of day"), mode, 110))
	if str(def.get("clock", "")) in ["names", "both"]:
		var list: Array = def["watches"] if def.get("watches") is Array else []
		for i in list.size():
			var name_ := UI.line_edit(tr("e.g. third bell"), str(list[i].get("name", "")), func(t: String) -> void: _edit_def(func(d: Dictionary) -> void: d["watches"][i]["name"] = t))
			name_.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name_.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			var from := UI.spin(0, 23.5, 0.5, Store.f(list[i].get("from")), func(v: float) -> void: _edit_def(func(d: Dictionary) -> void: d["watches"][i]["from"] = v))
			from.suffix = tr("o’clock")
			box.add_child(UI.hbox([name_, UI.label(tr("from##watch")), from,
				UI.icon_button("trash-2", tr("Remove"), func() -> void: _structural(func(d: Dictionary) -> void: (d["watches"] as Array).remove_at(i)), 15)], 6))
		box.add_child(UI.hbox([UI.button(tr("Add time of day"), "plus", func() -> void: _structural(func(d: Dictionary) -> void:
			var l: Array = d["watches"] if d.get("watches") is Array else []
			l.append({"name": "", "from": 0})
			d["watches"] = l), "Flat")]))
	_setup_box.add_child(UI.section(tr("Clock"), box))


## "12 months · 7 days per week · this year has 365 days." — refreshed on every change (also after debounced edits,
## without rebuilding the setup inputs that may have focus).
func _update_summary() -> void:
	if _summary == null or not is_instance_valid(_summary):
		return
	var def := CampaignCalendar.defn(campaign_id)
	if CalendarDef.is_counter(def):
		_summary.text = tr("The days are simply counted. Seasons and weather follow a hidden year of 360 days that begins in spring.")
		return
	var y := int(CalendarDef.split(def, CampaignCalendar.now(campaign_id))["year"])
	_summary.text = tr("%d months · %d days per week · this year has %d days.") % [(def["months"] as Array).size(), (def["weekdays"] as Array).size(), CalendarDef.year_length(def, y)]


## Debounced edit of a text / number field of the definition (keeps focus; applied after 0.5 s).
func _edit_def(fn: Callable) -> void:
	_begin_anchor()
	if _pending_def.is_empty():
		_pending_def = CampaignCalendar.defn(campaign_id).duplicate(true)
		_pending_def["template"] = "custom"
	fn.call(_pending_def)
	_def_timer.start()
	_show_custom_template()


## The template picker shows "Custom" as soon as a field of the definition is edited (not only after a rebuild).
func _show_custom_template() -> void:
	if _tpl_pick == null or not is_instance_valid(_tpl_pick) or str(UI.option_value(_tpl_pick)) == "custom":
		return
	var items := CalendarFiles.choices()
	items.append([I18n.t(CalendarDef.TEMPLATE_LABELS["custom"]), "custom"])
	UI.option_set_items(_tpl_pick, items, "custom")


## Value shown in the template picker ("custom" after an edit).
func template_pick_value() -> String:
	return str(UI.option_value(_tpl_pick)) if _tpl_pick != null and is_instance_valid(_tpl_pick) else ""


func _flush_def() -> void:
	if _pending_def.is_empty() or campaign_id.is_empty():
		return
	var d := _pending_def
	_pending_def = {}
	if _def_timer != null:
		_def_timer.stop()
	_begin_anchor()
	WorldEntries.write_eras(WorldPrefs.world_for(campaign_id), d)
	CampaignCalendar.set_definition(campaign_id, d, [], _anchor)


## Add / remove rows: applied at once, setup rebuilt. month_map: CampaignCalendar.removal_map / insertion_map when
## months are removed / inserted ([] = months unchanged).
func _structural(fn: Callable, month_map: Array = []) -> void:
	_flush_def()
	_begin_anchor()
	var d := CampaignCalendar.defn(campaign_id).duplicate(true)
	d["template"] = "custom"
	fn.call(d)
	WorldEntries.write_eras(WorldPrefs.world_for(campaign_id), d)
	CampaignCalendar.set_definition(campaign_id, d, month_map, _anchor)
	_fill_setup.call_deferred()


func _begin_anchor() -> void:
	if _anchor.is_empty() and not campaign_id.is_empty():
		_anchor = CampaignCalendar.definition_anchor(campaign_id)


## Closing the "Calendar setup" fold ends the edit session (later edits start from the dates as they are then).
func _on_setup_fold(expanded: bool) -> void:
	if not expanded:
		_flush_def()
		_anchor = {}


## Remove month `idx` (0-based): later months keep their dates (the clock, the campaign start, events, session stamps
## and weather settings stay on their day); dates inside the removed month move to day 1 of the next month.
func _remove_month(idx: int) -> void:
	var n := (CampaignCalendar.defn(campaign_id)["months"] as Array).size()
	if idx < 0 or idx >= n or n <= 1:
		return
	_structural(func(d: Dictionary) -> void: (d["months"] as Array).remove_at(idx), CampaignCalendar.removal_map(n, idx))


## Text of the confirmation before month `idx` (0-based) is removed: names where its dated entries go.
func remove_month_text(idx: int) -> String:
	var def := CampaignCalendar.defn(campaign_id)
	var months: Array = def["months"]
	var text := tr("Remove the month “%s”?") % CalendarDef.month_name(def, idx + 1)
	var dated := dated_in_month(campaign_id, idx + 1)
	if dated > 0:
		var where := ""
		if idx + 1 < months.size():
			where = tr("day 1 of %s") % CalendarDef.month_name(def, idx + 2)
		else:
			where = tr("the last day of %s") % CalendarDef.month_name(def, idx)
		text += "\n" + (tr("%d dated entries (current day, campaign start, events, sessions, weather) lie in this month. They move to %s.") % [dated, where])
		text += "\n" + tr("They are merged there for good: they all end up on that one day and keep their time of day, and adding the month again does not move them back.")
	else:
		text += "\n" + tr("Nothing is dated in this month.")
	text += "\n" + tr("Dates in the other months stay on their day.")
	return text + "\n" + tr("This cannot be undone.")


func _confirm_remove_month(idx: int) -> void:
	_flush_def()
	var n := (CampaignCalendar.defn(campaign_id)["months"] as Array).size()
	if idx < 0 or idx >= n or n <= 1:
		return
	UI.confirm(self, tr("Remove month"), remove_month_text(idx), func() -> void: _remove_month(idx), tr("Remove"))


## Number of dated entries (clock, campaign start, events, session stamps, GM weather settings) in month `month_no`.
static func dated_in_month(cid: String, month_no: int) -> int:
	if Atlas.is_world(cid):
		return 0
	var st := CampaignCalendar.read_state(cid)
	if st.is_empty():
		return 0
	var def: Dictionary = st["def"]
	var ts: Array = [int(st["now"]), int(st["start"])]
	for ev: Dictionary in st["events"]:
		ts.append(int(Store.f(ev.get("minute", 0))))
	var stamps: Dictionary = st["session_stamps"]
	for sid: Variant in stamps:
		var sv: Variant = stamps[sid]
		if sv is Dictionary:
			for which in ["start", "end"]:
				if (sv as Dictionary).has(which):
					ts.append(int(Store.f(sv[which])))
	var ovs: Dictionary = st["weather_overrides"]
	for k: Variant in ovs:
		var ov: Variant = ovs[k]
		if ov is Dictionary and str(k).is_valid_int():
			ts.append(CalendarWeather.override_start(ov, int(str(k))))
	var n := 0
	for t: int in ts:
		if int(CalendarDef.split(def, t)["month"]) == month_no:
			n += 1
	return n
