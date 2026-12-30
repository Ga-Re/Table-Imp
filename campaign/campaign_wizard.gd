class_name CampaignWizard
extends VBoxContainer
## "New campaign" step by step: basics → time & calendar → units & currency → house rules → modules. Only the name is required; every later step can
## be skipped with "Create now", and everything can be changed afterwards in the settings tab of the campaign.
##   CampaignWizard.open(owner, func(opts: Dictionary) -> void: …)   # opts: CampaignOps.create_campaign + "name"

const STEPS := ["Basics", "Time & calendar", "Units & currency", "House rules", "Modules"]
const OWN := "own"                       # picker value "Own calendar": months typed by hand

var on_create: Callable
var _dialog: Window
var _step := 0
var _pages: Array[Control] = []
var _step_btns: Array[Button] = []
var _back: Button
var _next: Button
var _create: Button
var _hint: Label
var _scroll: ScrollContainer

var _name: LineEdit
var _system: OptionButton
var _pitch: TextEdit
var _cover := ""
var _cover_box: VBoxContainer
var _world := ""
var _world_row: HBoxContainer

var _cal: OptionButton
var _cal_info: Label
var _own_box: VBoxContainer
var _own_months: TextEdit
var _own_week: LineEdit
var _own_era: LineEdit
var _start_box: VBoxContainer
var _start_value: Callable
var _start_text: Label
var _climate: OptionButton
var _def: Dictionary = {}                # definition of the chosen calendar ({} = the own one is not usable yet)
var _own_timer: Timer
var _modules: Dictionary = {}            # key -> bool
var _units: Dictionary = {}              # campaign.settings sections edited by the forms
var _currency: Dictionary = {}
var _rules: Dictionary = {}
var _rules_box: VBoxContainer
var _modules_box: VBoxContainer
var _start_from := ""                    # world whose start values are in _rules and _modules
var _world_id := ""                      # the world the campaign plays in ("" = a new one named after the campaign)
var _world_opt: OptionButton
var _world_only: Array[Control] = []     # controls for a NEW world (calendar, units, currency come from an existing one)
var _world_info: Array[Label] = []
## "Take over from" (world area, December 2026): another campaign of the chosen world gives its group, house rules
## and current date. copy: {party, rules, date} -> bool.
var _copy_row: Control
var _copy_opt: OptionButton
var _copy := {"party": true, "rules": true, "date": false}


## world_id: the world proposed in the first step ("" = a new world named after the campaign).
static func open(owner: Node, cb: Callable, world_id: String = "") -> CampaignWizard:
	var w := CampaignWizard.new()
	w.on_create = cb
	w._world_id = world_id if not Wiki.get_world(world_id).is_empty() else ""
	w._build()
	var d := UI.dialog(owner, I18n.t("New campaign"), w, Callable(), I18n.t("Cancel"), 760, 600)
	d.get_ok_button().get_parent().visible = false      # the wizard has its own buttons
	w._dialog = d
	w._name.grab_focus.call_deferred()
	return w


func _build() -> void:
	add_theme_constant_override("separation", UI.s(14))
	var head := UI.hbox([], 4)
	for i in STEPS.size():
		var idx := i
		var b := UI.button("%d · %s" % [i + 1, tr(str(STEPS[i]))], "", func() -> void: go(idx), "Flat")
		_step_btns.append(b)
		head.add_child(b)
		if i < STEPS.size() - 1:
			var arrow := UI.icon_rect("chevron-right", 14, AppTheme.FAINT)
			arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			head.add_child(arrow)
	add_child(head)
	add_child(UI.sep())
	_pages = [_page_basics(), _page_time(), _page_units(), _page_rules(), _page_modules()]
	var stack := UI.vbox(_pages, 0)
	_scroll = UI.scroll(UI.margin(stack, 0, 4, 4))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = UI.sv(720, 440)
	add_child(_scroll)
	add_child(UI.sep())
	_hint = UI.muted("")
	_hint.clip_text = true
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_back = UI.button(tr("Back"), "chevron-left", func() -> void: go(_step - 1))
	_next = UI.primary(tr("Next"), "", func() -> void: go(_step + 1))
	_create = UI.button(tr("Create now"), "check", create)
	add_child(UI.hbox([UI.button(tr("Cancel"), "", _close, "Flat"), _hint, _back, _create, _next], 8))
	_own_timer = Timer.new()
	_own_timer.one_shot = true
	_own_timer.wait_time = 0.4
	_own_timer.timeout.connect(_calendar_changed)
	add_child(_own_timer)
	_apply_world()
	go(0)

# ================================================================ steps

func go(step: int) -> void:
	if step > 0 and not _has_name():
		step = 0
		_name.grab_focus()
	_step = clampi(step, 0, STEPS.size() - 1)
	for i in _pages.size():
		_pages[i].visible = i == _step
		_step_btns[i].add_theme_color_override("font_color", AppTheme.ACCENT if i == _step else (AppTheme.TEXT if i < _step else AppTheme.MUTED))
	_scroll.scroll_vertical = 0
	_refresh_buttons()


func step() -> int:
	return _step


func _has_name() -> bool:
	return not _name.text.strip_edges().is_empty()


func _refresh_buttons() -> void:
	var last := _step == STEPS.size() - 1
	var ok := _has_name() and not _def.is_empty()
	_back.visible = _step > 0
	_next.visible = not last
	_next.disabled = not _has_name()
	_create.disabled = not ok
	_create.text = tr("Create campaign") if last else tr("Create now")
	_create.theme_type_variation = "Primary" if last else ""
	_create.tooltip_text = "" if last else tr("Skip the remaining steps – everything can be changed later")
	for i in range(1, _step_btns.size()):
		_step_btns[i].disabled = not _has_name()
	if not _has_name():
		_hint.text = tr("The campaign needs a name.")
	elif _def.is_empty():
		_hint.text = tr("Your own calendar needs at least one month.")
	else:
		_hint.text = ""


func _page_basics() -> Control:
	_name = UI.line_edit(tr("e.g. “The Lost Crown”"), "", func(_t: String) -> void: _refresh_buttons())
	_name.text_submitted.connect(func(_t: String) -> void:
		if _has_name():
			go(1))
	_system = UI.option(CampaignOps.localized(CampaignOps.SYSTEMS), "dnd5e-2024")
	_pitch = UI.text_edit("", tr("What is it about? One or two sentences."), 96)
	_pitch.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_cover_box = UI.vbox([], 6)
	AssetPicker.drop_on(_cover_box, {"kind": "image"}, _set_cover)
	_fill_cover()
	var worlds: Array = [[tr("New world (named after the campaign)"), ""]]
	for w: Dictionary in Wiki.worlds():
		worlds.append([str(w["name"]), str(w["id"])])
	_world_opt = UI.option(worlds, _world_id, func(v: Variant) -> void:
		_world_id = str(v)
		_apply_world())
	_world_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var form := UI.vbox([
		UI.form_row(tr("Name"), _name, 96),
		UI.form_row(tr("World"), _world_opt, 96),
		UI.form_row(tr("Rule system"), _system, 96),
		UI.form_row(tr("Pitch"), _pitch, 96),
	], 10)
	_copy_opt = UI.option([], null)
	_copy_opt.name = "CopyFrom"
	_copy_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var checks := UI.hbox([], 12)
	for k: Array in [["party", tr("Group")], ["rules", tr("House rules")], ["date", tr("Start date")]]:
		var key := str(k[0])
		var cb := UI.check(str(k[1]), bool(_copy[key]), func(on: bool) -> void: _copy[key] = on)
		cb.name = "Copy_" + key
		checks.add_child(cb)
	_copy_row = UI.form_row(tr("Take over from"), UI.vbox([_copy_opt, checks], 6), 96)
	_copy_row.name = "CopyRow"
	form.add_child(_copy_row)
	_fill_copy()
	_world_row = UI.hbox([], 8)
	AssetPicker.drop_on(_world_row, {"kind": "map"}, _set_world)
	_fill_world()
	form.add_child(UI.form_row(tr("World map"), _world_row, 96))
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([_cover_box, form], 18)


func _fill_world() -> void:
	UI.clear(_world_row)
	if not _world.is_empty():
		_world_row.add_child(CampaignUi.thumb(_world, 92, 58, "map"))
	_world_row.add_child(UI.button(tr("Choose …") if _world.is_empty() else tr("Change"), "globe", func() -> void:
		AssetPicker.pick_map(self, _set_world, tr("Choose world map")), "", tr("A picture or a map file. Places and scenes can be marked on it later.")))
	if not _world.is_empty():
		_world_row.add_child(UI.icon_button("x", tr("No world map"), _set_world.bind({}), 15))


func _set_world(item: Dictionary) -> void:
	_world = str(item.get("id", ""))
	_fill_world.call_deferred()


func _fill_cover() -> void:
	UI.clear(_cover_box)
	_cover_box.add_child(CampaignUi.thumb(_cover, 176, 110, "image"))
	var row := UI.hbox([UI.button(tr("Choose cover image") if _cover.is_empty() else tr("Change"), "image-plus", func() -> void:
		AssetPicker.pick(self, {"kind": "image"}, _set_cover, tr("Choose cover image")), "Flat"),
		UI.icon_button("mountain", tr("Theme pictures"), func() -> void: ThemePictures.choose(self, _set_cover), 15)], 2)
	if not _cover.is_empty():
		row.add_child(UI.icon_button("x", tr("Remove cover image"), _set_cover.bind({}), 15))
	_cover_box.add_child(row)


func _set_cover(item: Dictionary) -> void:
	_cover = str(item.get("id", ""))
	_fill_cover.call_deferred()


func _page_time() -> Control:
	_cal = UI.option(_calendar_items(), "gregorian", func(_v: Variant) -> void: _calendar_changed())
	_cal.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var import := UI.button(tr("Import calendar file …"), "folder-open", func() -> void:
		CalendarFiles.import_dialog(self, _calendar_imported), "Flat", tr("Add a calendar you got as a file"))
	_cal_info = UI.muted("", true)
	var later := func(_t: String = "") -> void: _own_timer.start()
	var seasons := PackedStringArray()
	for season: String in ["spring", "summer", "autumn", "winter"]:
		seasons.append("%s 90" % I18n.t(CalendarDef.SEASON_LABELS[season]))
	_own_months = UI.text_edit("\n".join(seasons), "", 110)
	_own_months.text_changed.connect(later)
	_own_week = UI.line_edit(tr("Comma-separated names"), ", ".join(PackedStringArray(CalendarDef.template("lunar")["weekdays"])), later)
	_own_era = UI.line_edit(tr("e.g. “AE”"), "", later)
	for c: Control in [_own_months, _own_week, _own_era]:
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_own_box = UI.vbox([
		UI.form_row(tr("Months"), _own_months, 90),
		UI.hbox([UI.min_size(Control.new(), 90), UI.expand(UI.muted(tr("One per line with its length in days. Leap years, moons and seasons can be set later in the calendar tab."), true), true, false)]),
		UI.form_row(tr("Weekdays"), _own_week, 90),
		UI.form_row(tr("Year suffix"), _own_era, 90),
	], 8)
	_start_box = UI.vbox([], 8)
	_start_text = UI.label("")
	_start_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var climates: Array = []
	for c: String in CalendarWeather.CLIMATES:
		climates.append([CalendarWeather.climate_label(c), c])
	_climate = UI.option(climates, "temperate")
	var cal_row := UI.form_row(tr("Calendar"), UI.flow([_cal, import], 6), 90)
	var climate_row := UI.form_row(tr("Climate"), _climate, 90)
	_world_only.append_array([cal_row, climate_row])
	var info := UI.muted("", true)
	_world_info.append(info)
	return UI.vbox([
		info, cal_row,
		_cal_info, _own_box,
		UI.section(tr("The campaign starts on"), UI.vbox([_start_box, _start_text], 8)),
		climate_row,
	], 12)


func _calendar_items() -> Array:
	return CalendarFiles.choices() + [[tr("Own calendar …"), OWN]]


func _calendar_imported(key: String) -> void:
	UI.option_set_items(_cal, _calendar_items(), key)
	_calendar_changed()


func _calendar_changed() -> void:
	_own_timer.stop()
	var key := str(UI.option_value(_cal))
	var wc: Variant = Wiki.get_world(_world_id).get("calendar", {})
	var world_def: Dictionary = wc["def"] if wc is Dictionary and (wc as Dictionary).get("def") is Dictionary else {}
	if not _world_id.is_empty() and world_def.is_empty():
		world_def = CalendarDef.template("gregorian")
	_own_box.visible = key == OWN and world_def.is_empty()
	var start: Variant = null
	_cal_info.text = ""
	if not world_def.is_empty():
		_def = CalendarDef.sanitize(world_def.duplicate(true))
	elif key == OWN:
		_def = own_definition(_own_months.text, _own_week.text, _own_era.text)
	else:
		var r := CalendarFiles.definition(key)
		_def = r.get("def", {})
		start = r.get("start")
		_cal_info.text = str(r.get("error", ""))
		if CalendarDef.is_counter(_def):
			_cal_info.text = tr("No months and years: the app only counts the days of the campaign.")
	_cal_info.visible = not _cal_info.text.is_empty()
	UI.clear(_start_box)
	_start_value = Callable()
	_start_text.text = ""
	if not _def.is_empty():
		var f := CalendarUi.date_fields(_def, CalendarDef.default_start(_def) if start == null else int(start))
		_start_value = f["value"]
		_start_box.add_child(f["control"])
		for c in (f["control"] as Control).find_children("*", "", true, false):
			if c is SpinBox:
				(c as SpinBox).value_changed.connect(func(_v: float) -> void: _show_start())
			elif c is OptionButton:
				(c as OptionButton).item_selected.connect(func(_i: int) -> void: _show_start())
		_show_start()
	_refresh_buttons()


func _show_start() -> void:
	_start_text.text = CalendarDef.datetime_text(_def, int(_start_value.call())) if _start_value.is_valid() else ""


## Definition typed by hand ({} = no month).
static func own_definition(months: String, weekdays: String, era: String) -> Dictionary:
	var list := CalendarDef.parse_months(months)
	if list.is_empty():
		return {}
	var week: Array = []
	for p in weekdays.split(",", false):
		if not p.strip_edges().is_empty():
			week.append(p.strip_edges())
	if week.is_empty():
		week = ["1", "2", "3", "4", "5", "6", "7"]
	return CalendarDef.sanitize({"template": "custom", "months": list, "weekdays": week, "epoch_weekday": 0, "era": era.strip_edges(),
		"leap": {"every": 0, "except_every": 0, "unless_every": 0}, "moons": [CalendarDef.moon(I18n.t("Moon"), 29.5, 0.0)]})


func _page_units() -> Control:
	var forms := UI.vbox([UI.section(tr("Units of length"), CampaignUnits.form(_units, func() -> void: pass)), UI.sep(),
		UI.section(tr("Currency"), CampaignMoney.form(_currency, func() -> void: pass))], 14)
	_world_only.append(forms)
	var info := UI.muted("", true)
	_world_info.append(info)
	return UI.vbox([info, forms], 14)


## An existing world brings its calendar, units of length and currency: those steps only show what it uses.
## The campaigns of the chosen world to take over from (the row is hidden without any).
func _fill_copy() -> void:
	var camps := Wiki.campaigns_of(_world_id)
	var items: Array = [[tr("Nothing"), ""]]
	for c: Dictionary in camps:
		items.append([str(c["name"]), str(c["id"])])
	var cur := WorldContext.campaign_id(_world_id) if not _world_id.is_empty() else ""
	UI.option_set_items(_copy_opt, items, cur)
	_copy_row.visible = not camps.is_empty()


func _apply_world() -> void:
	if _copy_row != null:
		_fill_copy()
	var w := Wiki.get_world(_world_id)
	for c: Control in _world_only:
		c.visible = w.is_empty()
	for l: Label in _world_info:
		l.text = tr("These settings come from the world “%s” and apply to all its campaigns.") % str(w.get("name", ""))
		l.visible = not w.is_empty()
	_take_start()
	_calendar_changed()


## A world can give its new campaigns house rules and areas (WorldPrefs "start").
func _take_start() -> void:
	var s := WorldPrefs.sec(_world_id, "start")
	var from := _world_id if bool(s["on"]) else ""
	if from == _start_from or _rules_box == null:
		return
	_start_from = from
	_rules = (s["rules"] as Dictionary).duplicate(true) if not from.is_empty() else {}
	_modules = (s["modules"] as Dictionary).duplicate() if not from.is_empty() else {}
	for box: Array in [[_rules_box, _rules_form()], [_modules_box, _modules_form()]]:
		UI.clear(box[0])
		(box[0] as Control).add_child(box[1])


func _page_rules() -> Control:
	_rules_box = UI.vbox([_rules_form()], 0)
	return _rules_box


func _rules_form() -> Control:
	return CampaignRules.form(_rules, func() -> void: pass)


func _page_modules() -> Control:
	_modules_box = UI.vbox([_modules_form()], 0)
	return _modules_box


func _modules_form() -> Control:
	var form := CampaignSettings.modules_form(
		func(key: String) -> bool: return bool(_modules.get(key, true)),
		func(key: String, on: bool) -> void: _modules[key] = on)
	return UI.vbox([UI.muted(tr("Hide what this campaign does not need. Nothing is deleted – switch a module on again and everything is back."), true), form["control"]], 14)

# ================================================================ result

## What the campaign will be created with.
func options() -> Dictionary:
	return {"name": _name.text.strip_edges(), "system": str(UI.option_value(_system)), "pitch": _pitch.text.strip_edges(),
		"cover_asset": _cover, "world_map": _world, "modules": _modules.duplicate(), "world_id": _world_id,
		"units": _units.duplicate(true), "currency": _currency.duplicate(true), "rules": _rules.duplicate(true),
		"calendar": {"def": _def, "start": int(_start_value.call()) if _start_value.is_valid() else 0, "climate": str(UI.option_value(_climate))},
		"copy_from": str(UI.option_value(_copy_opt)) if _copy_row.visible else "", "copy": _copy.duplicate()}


func create() -> void:
	if not _own_timer.is_stopped():
		_calendar_changed()               # text typed just now counts
	if not _has_name() or _def.is_empty():
		return
	var opts := options()
	_close()
	on_create.call(opts)


func _close() -> void:
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.hide()
		_dialog.queue_free()
		_dialog = null
