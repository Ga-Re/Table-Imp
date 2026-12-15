class_name CampaignDateField
extends HBoxContainer
## Date input: validated text field ("2026-12-24" or "24.12.2026", empty = no date) plus a
## calendar popup. Value is an ISO date string ("" = none).

signal date_changed(iso: String)

## English source strings, translated at display.
const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

var _iso := ""
var _edit: LineEdit
var _popup: PopupPanel
var _month_label: Label
var _grid: GridContainer
var _shown_year := 2026
var _shown_month := 1


func _init() -> void:
	add_theme_constant_override("separation", UI.s(4))
	_edit = UI.line_edit(tr("YYYY-MM-DD"))
	_edit.custom_minimum_size.x = UI.s(120)
	_edit.tooltip_text = tr("Date, e.g. 2026-12-24 — leave empty for “no date yet”")
	_edit.text_changed.connect(_on_text_changed)
	_edit.text_submitted.connect(func(_t: String) -> void: _commit_text())
	_edit.focus_exited.connect(_commit_text)
	add_child(_edit)
	add_child(UI.icon_button("calendar", tr("Calendar"), _open_popup, 16))


func get_date() -> String:
	return _iso


## Sets the value without emitting date_changed. Keeps the text while the user is typing.
func set_date(iso: String) -> void:
	_iso = CampaignOps.parse_date(iso)
	if not _edit.has_focus():
		_edit.text = CampaignOps.format_date(_iso)
		_mark(true)


func has_text_focus() -> bool:
	return _edit.has_focus()


func _mark(valid: bool) -> void:
	if valid:
		_edit.remove_theme_color_override("font_color")
	else:
		_edit.add_theme_color_override("font_color", AppTheme.DANGER)


func _on_text_changed(text: String) -> void:
	var ok := CampaignOps.is_valid_date_input(text)
	_mark(ok)
	if ok:
		_apply(CampaignOps.parse_date(text))


func _commit_text() -> void:
	if CampaignOps.is_valid_date_input(_edit.text):
		_apply(CampaignOps.parse_date(_edit.text))
	elif is_inside_tree():
		App.toast(tr("Invalid date – please enter it as YYYY-MM-DD."), "warning")
	if not _edit.has_focus():
		_edit.text = CampaignOps.format_date(_iso)
		_mark(true)


func _apply(iso: String) -> void:
	if iso == _iso:
		return
	_iso = iso
	date_changed.emit(_iso)

# ---------------------------------------------------------------- calendar popup

func _open_popup() -> void:
	if _popup == null:
		_build_popup()
	var base := _iso if not _iso.is_empty() else Store.today()
	_shown_year = base.substr(0, 4).to_int()
	_shown_month = base.substr(5, 2).to_int()
	_fill_month()
	var pos := Vector2i(get_screen_position()) + Vector2i(0, int(size.y) + UI.s(4))
	_popup.popup(Rect2i(pos, Vector2i.ZERO))


func _build_popup() -> void:
	_popup = PopupPanel.new()
	_month_label = UI.label("", "H3")
	_month_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_month_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([
		UI.icon_button("chevron-left", tr("Previous month"), _step_month.bind(-1), 16),
		_month_label,
		UI.icon_button("chevron-right", tr("Next month"), _step_month.bind(1), 16),
	], 4)
	_grid = UI.grid(7)
	_grid.add_theme_constant_override("h_separation", UI.s(2))
	_grid.add_theme_constant_override("v_separation", UI.s(2))
	var foot := UI.hbox([
		UI.button(tr("Today"), "", _pick.bind(Store.today()), "Flat"),
		UI.spacer(),
		UI.button(tr("No date"), "", _pick.bind(""), "Flat"),
	])
	_popup.add_child(UI.vbox([head, _grid, foot], 6))
	add_child(_popup)


func _step_month(delta: int) -> void:
	_shown_month += delta
	if _shown_month < 1:
		_shown_month = 12
		_shown_year -= 1
	elif _shown_month > 12:
		_shown_month = 1
		_shown_year += 1
	_fill_month()


func _fill_month() -> void:
	_month_label.text = "%s %d" % [tr(MONTHS[_shown_month - 1]), _shown_year]
	UI.clear(_grid)
	for wd: int in [1, 2, 3, 4, 5, 6, 0]:               # Monday first
		var l := UI.label(tr(CampaignOps.WEEKDAYS[wd]), "Small")
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.custom_minimum_size = UI.sv(34, 20)
		_grid.add_child(l)
	var first := "%04d-%02d-01" % [_shown_year, _shown_month]
	var weekday := int(Time.get_datetime_dict_from_datetime_string(first, true).get("weekday", 1))   # 0 = Sunday
	var lead := (weekday + 6) % 7
	for n in lead:
		_grid.add_child(UI.min_size(Control.new(), 34, 28))
	var today := Store.today()
	var day := 1
	while not CampaignOps.parse_date("%04d-%02d-%02d" % [_shown_year, _shown_month, day]).is_empty():
		var iso := "%04d-%02d-%02d" % [_shown_year, _shown_month, day]
		var b := UI.button(str(day), "", _pick.bind(iso), "Primary" if iso == _iso else "Flat")
		b.custom_minimum_size = UI.sv(34, 28)
		if iso == today and iso != _iso:
			b.add_theme_color_override("font_color", AppTheme.ACCENT)
		_grid.add_child(b)
		day += 1
	_popup.reset_size()


func _pick(iso: String) -> void:
	_popup.hide()
	_edit.text = CampaignOps.format_date(iso)
	_mark(true)
	_apply(iso)
