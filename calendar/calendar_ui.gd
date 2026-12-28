class_name CalendarUi
extends RefCounted
## Shared UI pieces of the calendar: icons, date/time fields and the dialogs (set date, travel, event).


## Icon texture for a moon phase index (full moon = filled disc).
static func moon_icon(idx: int, size: float = 16.0, color: Color = AppTheme.MUTED) -> Texture2D:
	var name: String = CalendarDef.MOON_ICONS[posmod(idx, 8)]
	if name == "full":
		return UI.disc_texture(UI.s(size * 0.8), color)
	return UI.icon(name, size, color)


static func moon_rect(idx: int, size: float = 16.0, color: Color = AppTheme.MUTED) -> TextureRect:
	var r := TextureRect.new()
	r.texture = moon_icon(idx, size, color)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.custom_minimum_size = UI.sv(size, size)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## Year / month / day (+ hour / minute) inputs for a calendar. Returns {control, value: Callable() -> int}.
static func date_fields(def: Dictionary, t: int, with_time: bool = true) -> Dictionary:
	if CalendarDef.is_counter(def):
		return _counter_fields(t, with_time)
	var d := CalendarDef.split(def, t)
	var months: Array = []
	for i in (def["months"] as Array).size():
		months.append([CalendarDef.month_name(def, i + 1), i + 1])
	var year := UI.spin(-99999, 99999, 1, int(d["year"]))
	var month := UI.option(months, int(d["month"]))
	month.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var day := UI.spin(1, maxi(1, CalendarDef.month_length(def, int(d["year"]), int(d["month"]))), 1, int(d["day"]))
	var clamp_day := func(_v: Variant = null) -> void:
		var n := CalendarDef.month_length(def, int(year.value), int(UI.option_value(month)))
		day.max_value = maxi(1, n)
	year.value_changed.connect(clamp_day)
	month.item_selected.connect(clamp_day)
	var hour := UI.spin(0, 23, 1, int(d["hour"]))
	var minute := UI.spin(0, 59, 1, int(d["minute"]))
	var rows: Array = [
		UI.form_row(I18n.t("Year"), year, 90),
		UI.form_row(I18n.t("Month"), month, 90),
		UI.form_row(I18n.t("Day"), day, 90),
	]
	if not CalendarDef.eras(def).is_empty():     # the running year, and what people call it
		var said := UI.muted("= " + CalendarDef.year_text(def, int(d["year"])))
		said.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		year.value_changed.connect(func(v: float) -> void: said.text = "= " + CalendarDef.year_text(def, int(v)))
		rows.insert(1, UI.form_row("", said, 90))
	if with_time:
		rows.append(UI.form_row(I18n.t("Time"), UI.hbox([hour, UI.label(":"), minute], 6), 90))
	var value := func() -> int:
		return CalendarDef.to_minute(def, int(year.value), int(UI.option_value(month)), int(day.value),
			int(hour.value) if with_time else 0, int(minute.value) if with_time else 0)
	return {"control": UI.vbox(rows, 8), "value": value, "hour": hour, "minute": minute}


## date_fields() of a day counter: only the number of the day (and the time).
static func _counter_fields(t: int, with_time: bool) -> Dictionary:
	var day := UI.spin(-99999, 999999, 1, CalendarDef.day_of_minute(t) + 1)
	var m := CalendarDef.minute_of_day(t)
	var hour := UI.spin(0, 23, 1, m / CalendarDef.MIN_PER_HOUR)
	var minute := UI.spin(0, 59, 1, m % CalendarDef.MIN_PER_HOUR)
	var rows: Array = [UI.form_row(I18n.t("Day"), day, 90)]
	if with_time:
		rows.append(UI.form_row(I18n.t("Time"), UI.hbox([hour, UI.label(":"), minute], 6), 90))
	var value := func() -> int:
		return (int(day.value) - 1) * CalendarDef.MIN_PER_DAY + ((int(hour.value) * CalendarDef.MIN_PER_HOUR + int(minute.value)) if with_time else 0)
	return {"control": UI.vbox(rows, 8), "value": value, "hour": hour, "minute": minute}


## Dialog: set the current date and time.
static func set_date_dialog(owner: Node, cid: String) -> void:
	var def := CampaignCalendar.defn(cid)
	var f := date_fields(def, CampaignCalendar.now(cid), true)
	var hint := UI.muted(I18n.t("Reminders are not triggered when you set the date directly."), true)
	# checked by default only while the calendar is untouched; an unchecked box always keeps the start
	var restart := UI.check(I18n.t("The campaign starts on this day (day 1)"), CampaignCalendar.is_fresh(cid))
	var box := UI.vbox([f["control"], restart, hint], 12)
	UI.dialog(owner, I18n.t("Set date & time"), UI.margin(box, 4), func() -> void:
		CampaignCalendar.set_now(cid, (f["value"] as Callable).call(), "set", restart.button_pressed), I18n.t("Set##date"), 380)


## Dialog: travel for days / hours / minutes.
static func travel_dialog(owner: Node, cid: String) -> void:
	var days := UI.spin(0, 365, 1, 1)
	var hours := UI.spin(0, 23, 1, 0)
	var mins := UI.spin(0, 55, 5, 0)
	var info := UI.muted("", true)
	var upd := func(_v: float = 0.0) -> void:
		var total := int(days.value) * 1440 + int(hours.value) * 60 + int(mins.value)
		info.text = I18n.t("Arrival: %s") % CalendarDef.datetime_text(CampaignCalendar.defn(cid), CampaignCalendar.now(cid) + total)
	for sp: SpinBox in [days, hours, mins]:
		sp.value_changed.connect(upd)
	upd.call()
	var box := UI.vbox([
		UI.form_row(I18n.t("Days"), days, 90),
		UI.form_row(I18n.t("Hours"), hours, 90),
		UI.form_row(I18n.t("Minutes"), mins, 90),
		info,
	], 8)
	UI.dialog(owner, I18n.t("Travel"), UI.margin(box, 4), func() -> void:
		var total := int(days.value) * 1440 + int(hours.value) * 60 + int(mins.value)
		if total > 0:
			CampaignCalendar.travel(cid, total), I18n.t("Travel"), 380)


## Dialog: create (ev = {} → new on abs_day) or edit an event.
static func event_dialog(owner: Node, cid: String, ev: Dictionary, abs_day: int) -> void:
	var def := CampaignCalendar.defn(cid)
	var is_new := ev.is_empty()
	var e: Dictionary = CampaignCalendar.new_event(abs_day * CalendarDef.MIN_PER_DAY + 12 * 60) if is_new else ev.duplicate(true)
	var title := UI.line_edit(I18n.t("What happens?"), str(e["title"]))
	var f := date_fields(def, int(Store.f(e["minute"])), true)
	var all_day := UI.check(I18n.t("All day"), bool(e["all_day"]))
	var time_box: Array = [f["hour"], f["minute"]]
	var sync_time := func(on: bool) -> void:
		for sp: SpinBox in time_box:
			sp.editable = not on
	all_day.toggled.connect(sync_time)
	sync_time.call(bool(e["all_day"]))
	var repeat := UI.option([[I18n.t("Once"), "none"], [I18n.t("Every year"), "yearly"]], str(e["repeat"]))
	var remind := UI.check(I18n.t("Remind me when the time passes"), bool(e["remind"]))
	var note := UI.text_edit(str(e["note"]), I18n.t("Notes (optional)"), 90)
	var box := UI.vbox([
		UI.form_row(I18n.t("Title"), title, 90),
		f["control"],
		UI.hbox([UI.min_size(Control.new(), 90), all_day]),
		UI.form_row(I18n.t("Repeat"), repeat, 90),
		UI.hbox([UI.min_size(Control.new(), 90), remind]),
		note,
	], 8)
	box.custom_minimum_size.x = UI.s(420)
	var d := UI.dialog(owner, I18n.t("New event") if is_new else I18n.t("Edit event"), UI.margin(box, 4), func() -> void:
		e["title"] = title.text.strip_edges() if not title.text.strip_edges().is_empty() else I18n.t("Event")
		e["minute"] = (f["value"] as Callable).call()
		e["all_day"] = all_day.button_pressed
		e["repeat"] = str(UI.option_value(repeat))
		e["remind"] = remind.button_pressed
		e["note"] = note.text
		if is_new:
			CampaignCalendar.add_event(cid, e)
		else:
			CampaignCalendar.update_event(cid, e), I18n.t("Save"), 460)
	d.register_text_enter(title)
	title.grab_focus.call_deferred()


## Reason → translated label ("Long rest" …).
static func reason_label(reason: String) -> String:
	return I18n.t(str(CampaignCalendar.REASON_LABELS.get(reason, reason)))
