extends Node
## Wave 7 calendar (F6): date arithmetic (Gregorian vs. the system clock, custom calendars, leap rules),
## weather determinism / persistence / climate plausibility, light phases, events + reminders, session stamps,
## map environment, UI smoke (panel, widget, WeatherFx), German catalog.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/calendar_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	test_gregorian()
	test_custom_calendars()
	test_minutes_and_text()
	test_weather()
	test_light()
	await test_campaign_calendar()
	await test_ui()
	test_i18n()
	print("calendar tests done, failures: ", failures)


func test_gregorian() -> void:
	var g := CalendarDef.template("gregorian")
	check(CalendarDef.is_leap(g, 2000) and CalendarDef.is_leap(g, 2024), "2000 / 2024 are leap years")
	check(not CalendarDef.is_leap(g, 1900) and not CalendarDef.is_leap(g, 2023), "1900 / 2023 are not")
	eq(CalendarDef.year_length(g, 2024), 366, "leap year length")
	eq(CalendarDef.month_length(g, 2024, 2), 29, "February in a leap year")
	eq(CalendarDef.month_length(g, 2023, 2), 28, "February otherwise")
	# compare with the system calendar (unix epoch) over many dates
	var epoch := CalendarDef.day_of(g, 1970, 1, 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var bad := 0
	for i in 400:
		var days := rng.randi_range(-200000, 200000)
		var dd := Time.get_datetime_dict_from_unix_time(days * 86400)
		var d := CalendarDef.date_of(g, epoch + days)
		if int(d["year"]) != int(dd["year"]) or int(d["month"]) != int(dd["month"]) or int(d["day"]) != int(dd["day"]):
			bad += 1
			if bad < 4:
				print("  mismatch ", d, " vs ", dd)
		if CalendarDef.day_of(g, int(dd["year"]), int(dd["month"]), int(dd["day"])) != epoch + days:
			bad += 1
		# Time weekday: 0 = Sunday; ours: 0 = Monday
		if CalendarDef.weekday(g, epoch + days) != posmod(int(dd["weekday"]) - 1, 7):
			bad += 1
	eq(bad, 0, "Gregorian template matches the system calendar (dates + weekdays)")
	eq(CalendarDef.weekday_name(g, CalendarDef.day_of(g, 2026, 12, 10)), "Thursday", "10 Dec 2026 is a Thursday")
	# moon: full moon around 2026-12-24 (real: 24 Dec 2026 01:28 UTC)
	var ph := CalendarDef.moon_phase(g["moons"][0], float(CalendarDef.day_of(g, 2026, 12, 24)) + 0.06)
	check(absf(ph - 0.5) < 0.04, "moon phase aligned with the real lunation (got %.3f)" % ph)
	eq(CalendarDef.MOON_PHASES[CalendarDef.moon_phase_index(ph)], "Full moon", "full moon name")


func test_custom_calendars() -> void:
	for key: String in CalendarDef.TEMPLATES:
		var def := CalendarDef.sanitize(CalendarDef.template(key))
		var ok := true
		for y in range(-60, 260):
			if CalendarDef.year_start(def, y + 1) - CalendarDef.year_start(def, y) != CalendarDef.year_length(def, y):
				ok = false
		check(ok, "%s: year_start consistent with year_length" % key)
		var bad := 0
		for abs_day in range(-3000, 3000, 7):
			var d := CalendarDef.date_of(def, abs_day)
			if CalendarDef.day_of(def, int(d["year"]), int(d["month"]), int(d["day"])) != abs_day:
				bad += 1
			if int(d["day"]) < 1 or int(d["day"]) > CalendarDef.month_length(def, int(d["year"]), int(d["month"])):
				bad += 1
		eq(bad, 0, "%s: round trip day ↔ date" % key)
	var f := CalendarDef.template("festival")
	eq(CalendarDef.year_length(f, 3), 365, "festival calendar: 12×30 + 5")
	eq(CalendarDef.year_length(f, 4), 366, "festival calendar: leap festival day every 4 years")
	eq((f["weekdays"] as Array).size(), 6, "festival calendar: 6-day week")
	eq(CalendarDef.weekday(f, 6), 0, "6-day week wraps")
	var l := CalendarDef.template("lunar")
	eq(CalendarDef.year_length(l, 1), 365, "13 × 28 + year day")
	# user-defined: odd leap rule every 3, except every 9, unless every 27; 3 months, 5-day week
	var c := CalendarDef.sanitize({"template": "custom", "months": [CalendarDef.month("A", 10, 1, "winter"), CalendarDef.month("B", 0, 2, "summer"), CalendarDef.month("C", 7, 0, "autumn")],
		"weekdays": ["1", "2", "3", "4", "5"], "epoch_weekday": 2, "leap": {"every": 3, "except_every": 9, "unless_every": 27}, "moons": []})
	check(CalendarDef.is_leap(c, 3) and not CalendarDef.is_leap(c, 9) and CalendarDef.is_leap(c, 27) and not CalendarDef.is_leap(c, 4), "custom leap rule")
	eq(CalendarDef.year_length(c, 3), 20, "custom leap year: 17 + 3")
	eq(CalendarDef.month_length(c, 4, 2), 0, "zero-day month outside leap years")
	var ok2 := true
	for y in range(-30, 120):
		if CalendarDef.year_start(c, y + 1) - CalendarDef.year_start(c, y) != CalendarDef.year_length(c, y):
			ok2 = false
	check(ok2, "custom: year_start consistent with leap rule incl. negative years")
	var d0 := CalendarDef.date_of(c, CalendarDef.day_of(c, 3, 2, 1))
	check(int(d0["month"]) == 2 and int(d0["day"]) == 1, "leap-only month exists in leap years")
	var d1 := CalendarDef.date_of(c, CalendarDef.day_of(c, 4, 1, 10) + 1)
	check(int(d1["month"]) == 3 and int(d1["day"]) == 1, "leap-only month skipped otherwise")
	eq(CalendarDef.weekday(c, 0), 2, "epoch weekday")
	# repair of broken data
	var broken := CalendarDef.sanitize({"months": [], "weekdays": [], "leap": "x", "moons": [{"name": "M", "period": 0}]})
	check((broken["months"] as Array).size() == 12 and (broken["weekdays"] as Array).size() == 7, "sanitize restores months / weekdays")
	check(float(broken["moons"][0]["period"]) >= 0.5, "sanitize clamps moon period")


func test_minutes_and_text() -> void:
	var g := CalendarDef.template("gregorian")
	var t := CalendarDef.to_minute(g, 1000, 3, 10, 8, 30)
	var s := CalendarDef.split(g, t)
	check(int(s["year"]) == 1000 and int(s["month"]) == 3 and int(s["day"]) == 10 and int(s["hour"]) == 8 and int(s["minute"]) == 30, "split ↔ to_minute")
	eq(CalendarDef.time_text(t), "08:30", "time text")
	eq(CalendarDef.split(g, t + 16 * 60)["day"], 11, "advancing past midnight rolls the day")
	var neg := CalendarDef.split(g, -1)
	check(int(neg["year"]) == 0 and int(neg["hour"]) == 23 and int(neg["minute"]) == 59, "minute -1 = year 0, 23:59")
	check(CalendarDef.date_text(g, t).contains("March") and CalendarDef.date_text(g, t).contains("1000"), "date text")
	eq(CalendarDef.duration_text(60 * 26 + 5), "1 day 2 h 5 min", "duration text")
	var era := g.duplicate(true)
	era["era"] = "AE"
	check(CalendarDef.date_text(era, t).ends_with("1000 AE"), "era suffix")


func _ctx(seed: int, climate: String, season: String, overrides: Dictionary = {}) -> Dictionary:
	return {"seed": seed, "climate": climate, "overrides": overrides, "season_of_step": func(_s: int) -> String: return season}


func test_weather() -> void:
	var a := _ctx(1234, "temperate", "spring")
	var seq1: Array = []
	var seq2: Array = []
	for n in range(1000, 1300):
		seq1.append(CalendarWeather.raw_state(a, n))
	# reverse order, fresh context: must be identical (pure function of seed + step)
	var b := _ctx(1234, "temperate", "spring")
	for n in range(1299, 999, -1):
		seq2.push_front(CalendarWeather.raw_state(b, n))
	eq(seq1, seq2, "weather is a deterministic function of (seed, step)")
	var c := _ctx(99, "temperate", "spring")
	var diff := 0
	for i in seq1.size():
		if CalendarWeather.raw_state(c, 1000 + i) != seq1[i]:
			diff += 1
	check(diff > 30, "another seed gives other weather (%d differences)" % diff)
	# persistence: the state usually stays for a while
	var changes := 0
	for i in range(1, seq1.size()):
		if seq1[i] != seq1[i - 1]:
			changes += 1
	check(changes < seq1.size() * 0.55 and changes > 5, "weather persists but evolves (%d changes in %d steps)" % [changes, seq1.size()])
	# full weather incl. temperature determinism
	var w1 := CalendarWeather.at(a, 1000 * 240 + 17)
	var w2 := CalendarWeather.at(_ctx(1234, "temperate", "spring"), 1000 * 240 + 17)
	eq(w1, w2, "weather dict deterministic")
	# climates are plausible
	var desert := _count(_ctx(5, "desert", "summer"), "temp")
	check(float(desert["clear"]) > 0.5, "desert summer mostly clear (%.2f)" % float(desert["clear"]))
	check(float(desert["_temp"]) > 25.0, "desert summer is hot (%.1f °C)" % float(desert["_temp"]))
	var arctic := _count(_ctx(5, "arctic", "winter"), "temp")
	check(float(arctic.get("rain", 0.0)) == 0.0 and float(arctic.get("snow", 0.0)) > 0.1, "arctic winter: snow, never rain")
	check(float(arctic["_temp"]) < -10.0, "arctic winter is cold")
	var tropic := _count(_ctx(5, "tropical", "summer"), "temp")
	check(float(tropic.get("snow", 0.0)) == 0.0, "no snow in the tropics")
	check(float(tropic.get("rain", 0.0)) + float(tropic.get("storm", 0.0)) > 0.25, "tropical wet season is rainy")
	# overrides act as fronts
	var o := _ctx(1234, "temperate", "summer", {"1100": {"state": "storm", "intensity": 0.9}})
	eq(CalendarWeather.raw_state(o, 1100), "storm", "override sets the state at its step")
	var hot_snow := CalendarWeather.at(_ctx(3, "desert", "summer", {"10": {"state": "snow", "intensity": 0.8}}), 10 * 240 + 60)
	check(hot_snow["state"] == "snow" and float(hot_snow["temp"]) <= 0.5, "GM snow stays snow even in the desert: %s" % str(hot_snow))
	check(CalendarWeather.raw_state(o, 1099) == CalendarWeather.raw_state(_ctx(1234, "temperate", "summer"), 1099), "override does not change the past")
	# mappings
	var fx := CalendarWeather.fx_state({"state": "storm", "intensity": 1.0, "wind": 0.9, "temp": 12.0})
	check(float(fx["rain"]) > 0.7 and bool(fx["lightning"]) and float(fx["wind"]) > 0.5, "storm → rain + lightning + wind")
	check(CalendarWeather.fx_ids({"state": "snow", "intensity": 0.5, "wind": 0.1}).has("snow"), "snow → snow effect")
	check(CalendarWeather.fx_ids({"state": "clear", "intensity": 0.0, "wind": 0.1}).is_empty(), "clear → no effect")
	check(CalendarWeather.sound_tags({"state": "storm"}).has("thunder"), "storm suggests thunder sounds")
	check(CalendarWeather.sound_tags({"state": "clear"}, true).has("night"), "clear night suggests night sounds")
	eq(CalendarWeather.temp_text(20.0, "F"), "68 °F", "Fahrenheit")


func _count(ctx: Dictionary, _k: String) -> Dictionary:
	var out := {}
	var temp := 0.0
	var n := 600
	for i in n:
		var w := CalendarWeather.at(ctx, (5000 + i) * 240 + 120)
		out[w["state"]] = float(out.get(w["state"], 0.0)) + 1.0 / n
		temp += float(w["temp"]) / n
	out["_temp"] = temp
	return out


func test_light() -> void:
	var noon := CampaignCalendar.compute_light(720, 360, 1080)
	check(noon["phase"] == "day" and is_equal_approx(float(noon["intensity"]), 1.0) and float(noon["darkness"]) == 0.0, "noon = full day")
	var night := CampaignCalendar.compute_light(120, 360, 1080)
	check(night["phase"] == "night" and float(night["intensity"]) < 0.3 and float(night["darkness"]) > 0.6, "2 am = night")
	var moonlit := CampaignCalendar.compute_light(120, 360, 1080, 1.0)
	check(float(moonlit["intensity"]) > float(night["intensity"]), "full moon brightens the night")
	eq(CampaignCalendar.compute_light(360, 360, 1080)["phase"], "dawn", "sunrise = dawn")
	eq(CampaignCalendar.compute_light(1080, 360, 1080)["phase"], "dusk", "sunset = dusk")
	var dawn := CampaignCalendar.compute_light(360, 360, 1080)
	check(float(dawn["intensity"]) > float(night["intensity"]) and float(dawn["intensity"]) < 1.0, "dawn is in between")
	check((dawn["ambient"] as Color).r > (dawn["ambient"] as Color).b, "dawn light is warm")
	var storm := CampaignCalendar.compute_light(720, 360, 1080, 0.0, 0.7)
	check(float(storm["intensity"]) < 0.8, "a storm darkens the day")
	# monotonic through the morning
	var prev := -1.0
	var mono := true
	for m in range(240, 480, 5):
		var i := float(CampaignCalendar.compute_light(m, 360, 1080)["intensity"])
		if i + 0.0001 < prev:
			mono = false
		prev = i
	check(mono, "light rises monotonically through dawn")


func test_campaign_calendar() -> void:
	var c := Campaigns.create_campaign("Calendar test")
	var cid := str(c["id"])
	CampaignCalendar.reload_from_disk()
	var st := CampaignCalendar.get_state(cid)
	check(not st.is_empty() and int(st["now"]) > 0, "new calendar state")
	var start := CampaignCalendar.now(cid)
	var def := CampaignCalendar.defn(cid)
	eq(CalendarDef.season_of(def, CalendarDef.day_of_minute(start)), "spring", "a new calendar starts in spring")
	eq(CalendarDef.time_text(start), "08:00", "… at 08:00")
	var moves: Array = []
	var on_move := func(id: String, from: int, to: int, reason: String) -> void: moves.append([id, from, to, reason])
	CampaignCalendar.bus().time_advanced.connect(on_move)
	CampaignCalendar.long_rest(cid)
	eq(CampaignCalendar.now(cid), start + 480, "long rest = 8 h")
	CampaignCalendar.short_rest(cid)
	eq(CampaignCalendar.now(cid), start + 540, "short rest = 1 h")
	check(moves.size() == 2 and moves[0][3] == "long_rest", "time_advanced signal with reason")
	check(CampaignCalendar.now_text(cid).ends_with("17:00"), "now_text: %s" % CampaignCalendar.now_text(cid))
	eq(CampaignCalendar.campaign_day(cid), 1, "still day 1")
	CampaignCalendar.travel(cid, 3 * 1440)
	eq(CampaignCalendar.campaign_day(cid), 4, "travel 3 days → day 4")
	# persistence
	check(FileAccess.file_exists(CampaignCalendar.path(cid)), "calendar.json written")
	var saved_now := CampaignCalendar.now(cid)
	CampaignCalendar.reload_from_disk()
	eq(CampaignCalendar.now(cid), saved_now, "reloaded from disk")
	# events + reminders
	var t := CampaignCalendar.now(cid)
	var ev := CampaignCalendar.new_event(t + 30, "Ambush")
	ev["all_day"] = false
	CampaignCalendar.add_event(cid, ev)
	var yearly := CampaignCalendar.new_event(t, "Festival")
	yearly["repeat"] = "yearly"
	yearly["remind"] = false
	CampaignCalendar.add_event(cid, yearly)
	var heard: Array = []
	var on_rem := func(_id: String, e: Dictionary) -> void: heard.append(e["title"])
	CampaignCalendar.bus().reminder.connect(on_rem)
	var fired := CampaignCalendar.advance(cid, 20)
	check(fired.is_empty(), "no reminder before the event")
	fired = CampaignCalendar.advance(cid, 20)
	check(fired.size() == 1 and str(fired[0]["title"]) == "Ambush" and heard == ["Ambush"], "reminder fired when passing the event")
	var today := CalendarDef.day_of_minute(t)
	eq(CampaignCalendar.events_on_day(cid, today).size(), 2, "two events today")
	var next_year := today + CalendarDef.year_length(def, int(CalendarDef.date_of(def, today)["year"]))
	var occ := CampaignCalendar.events_on_day(cid, next_year)
	check(occ.size() == 1 and str(occ[0]["title"]) == "Festival", "yearly event repeats next year")
	check(CampaignCalendar.events_on_day(cid, today - 365).is_empty(), "yearly event not before its first year")
	CampaignCalendar.delete_event(cid, str(ev["id"]))
	eq(CampaignCalendar.events_on_day(cid, today).size(), 1, "event deleted")
	# switching the calendar keeps the date
	var before := CalendarDef.split(CampaignCalendar.defn(cid), CampaignCalendar.now(cid))
	CampaignCalendar.set_definition(cid, CalendarDef.template("festival"))
	var after := CalendarDef.split(CampaignCalendar.defn(cid), CampaignCalendar.now(cid))
	check(int(after["year"]) == int(before["year"]) and int(after["month"]) == int(before["month"]) and int(after["day"]) == int(before["day"]) and int(after["hour"]) == int(before["hour"]), "template switch keeps Y/M/D/h")
	eq((CampaignCalendar.defn(cid)["weekdays"] as Array).size(), 6, "new definition active")
	# weather + overrides
	var w := CampaignCalendar.weather_state(cid)
	check(CalendarWeather.STATES.has(str(w["state"])) and str(w["temp_text"]).ends_with("°C"), "weather_state: %s" % str(w))
	eq(CampaignCalendar.weather_state(cid), w, "weather_state stable")
	CampaignCalendar.set_weather(cid, "storm", 1.0)
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "storm" if float(w["temp"]) > -1.0 else "storm", "GM override")
	check(CampaignCalendar.fx_ids(cid).has("lightning"), "storm → lightning effect")
	check(CampaignCalendar.ambience_tags(cid).has("thunder"), "storm → thunder tag")
	CampaignCalendar.clear_weather_override(cid)
	eq(CampaignCalendar.weather_state(cid), w, "override removed")
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	check(CampaignCalendar.fx_ids(cid).is_empty() and str(CampaignCalendar.weather_state(cid)["state"]) == "clear", "weather off → no effects")
	CampaignCalendar.set_option(cid, "weather_enabled", true)
	# light + map environment
	var d := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, d * 1440 + 2 * 60)
	var l := CampaignCalendar.light_state(cid)
	eq(l["phase"], "night", "2 am in game = night")
	var env := {"background": "#101114", "ambient": "#ffffff", "darkness": 0.0, "global_light": true}
	eq(CampaignCalendar.map_environment(env, cid)["darkness"], 0.0, "unflagged maps are unchanged")
	env[CampaignCalendar.MAP_FLAG] = true
	check(float(CampaignCalendar.map_environment(env, cid)["darkness"]) > 0.5, "daylight map gets night darkness")
	check(CampaignCalendar.uses_daylight({"environment": env}), "uses_daylight")
	CampaignCalendar.set_now(cid, d * 1440 + 12 * 60)
	check(float(CampaignCalendar.light_state(cid)["intensity"]) > 0.6, "noon is bright")
	# day length follows the season (temperate)
	var g := CalendarDef.template("gregorian")
	CampaignCalendar.set_definition(cid, g)
	var jun := CampaignCalendar.sun_times(cid, CalendarDef.day_of(CampaignCalendar.defn(cid), 5, 6, 21))
	var dec := CampaignCalendar.sun_times(cid, CalendarDef.day_of(CampaignCalendar.defn(cid), 5, 12, 21))
	check(float(jun["day_length"]) > 15.0 and float(dec["day_length"]) < 9.0, "long June days, short December days (%.1f / %.1f)" % [jun["day_length"], dec["day_length"]])
	# session stamps (automatic on status change + API)
	var s := Campaigns.create_session(cid, "One")
	s["status"] = "running"
	Campaigns.save_session(s)
	var stamps: Dictionary = CampaignCalendar.session_stamps(cid).get(str(s["id"]), {})
	eq(int(stamps.get("start", -1)), CampaignCalendar.now(cid), "session start stamped automatically")
	CampaignCalendar.advance(cid, 180)
	s["status"] = "done"
	Campaigns.save_session(s)
	stamps = CampaignCalendar.session_stamps(cid).get(str(s["id"]), {})
	eq(int(stamps.get("end", -1)), CampaignCalendar.now(cid), "session end stamped automatically")
	eq(CampaignCalendar.sessions_on_day(cid, CalendarDef.day_of_minute(CampaignCalendar.now(cid))).size(), 2, "stamps listed on the day")
	var stamp := CampaignCalendar.stamp(cid)
	check(str(stamp["text"]) == CampaignCalendar.now_text(cid) and int(stamp["day"]) >= 1, "stamp()")
	CampaignCalendar.bus().time_advanced.disconnect(on_move)
	CampaignCalendar.bus().reminder.disconnect(on_rem)
	await frames(1)


func test_ui() -> void:
	var c := Campaigns.create_campaign("UI calendar")
	var cid := str(c["id"])
	var host := Control.new()
	host.size = Vector2(1100, 1600)
	get_tree().root.add_child(host)
	var card := CalendarPanel.card(cid)
	host.add_child(card)
	await frames(3)
	var panel: CalendarPanel = card.find_children("*", "CalendarPanel", true, false)[0]
	check(panel._grid.get_child_count() >= 28, "month grid filled (%d cells)" % panel._grid.get_child_count())
	var t0 := CampaignCalendar.now(cid)
	# press "+1 h"
	var pressed := false
	for b in panel.find_children("*", "Button", true, false):
		if (b as Button).text == "+1 h":
			(b as Button).pressed.emit()
			pressed = true
			break
	check(pressed, "+1 h button exists")
	eq(CampaignCalendar.now(cid), t0 + 60, "+1 h advances the clock")
	await frames(2)
	var today_cells := 0
	for b in panel._grid.get_children():
		if b is Button:
			today_cells += 1
	check(today_cells >= 28, "cells rebuilt")
	panel._shift_month(1)
	panel._shift_month(-1)
	# select a later day and make it current
	var cells: Array = panel._grid.get_children().filter(func(x: Node) -> bool: return x is Button)
	(cells[cells.size() - 1] as Button).pressed.emit()
	await frames(1)
	check(panel._sel_day > CalendarDef.day_of_minute(CampaignCalendar.now(cid)) or cells.size() == 1, "selected a later day")
	# setup edit (debounced) keeps working
	panel._edit_def(func(d: Dictionary) -> void: d["era"] = "AE")
	panel._flush_def()
	eq(str(CampaignCalendar.defn(cid)["era"]), "AE", "setup edit applied")
	panel._structural(func(d: Dictionary) -> void: (d["moons"] as Array).append(CalendarDef.moon("Second", 11.0)))
	eq((CampaignCalendar.defn(cid)["moons"] as Array).size(), 2, "moon added")
	# widget
	var w := CalendarWidget.new()
	host.add_child(w)
	w.set_campaign(cid)
	await frames(1)
	check(w._time.text == CalendarDef.time_text(CampaignCalendar.now(cid)), "widget shows the time")
	w._buttons[0].pressed.emit()
	await frames(2)
	eq(w._time.text, CalendarDef.time_text(CampaignCalendar.now(cid)), "widget follows advances")
	check(w._info.tooltip_text.contains(tr("Day %d of the campaign") % CampaignCalendar.campaign_day(cid)), "widget tooltip")
	# WeatherFx: active only with effects, never continuous while idle
	var fx := WeatherFx.new()
	host.add_child(fx)
	fx.set_effects({})
	await frames(1)
	check(not fx._rect.visible and not fx.is_animating(), "WeatherFx idle without effects")
	fx.set_effects({"rain": 0.8, "lightning": true})
	await frames(1)
	check(fx.visible and fx.is_animating(), "WeatherFx animates with rain")
	fx.visible = false
	await frames(1)
	check(not fx.is_animating(), "hidden WeatherFx stops processing")
	CampaignCalendar.set_weather(cid, "snow", 0.8)
	fx.visible = true
	fx.follow(cid)
	await frames(1)
	var e := fx.effects()
	check(float(e["snow"]) > 0.0 or float(e["rain"]) > 0.0, "WeatherFx follows the campaign weather: %s" % str(e))
	fx.follow("")
	await frames(1)
	check(not fx.is_animating(), "unfollow stops the effect")
	host.queue_free()
	await frames(2)


func test_i18n() -> void:
	var de: Dictionary = (load("res://calendar/i18n_de.gd") as GDScript).get("DATA")
	for k in ["Calendar & weather", "Long rest (8 h)", "Fog##weather", "{wd}, {d} {m} {y}", "Day %d of the campaign"]:
		check(de.has(k), "German catalog has '%s'" % k)
	for k: String in de:
		if de.has(str(de[k])) and str(de[k]) != k:
			check(false, "German value '%s' is itself a key" % de[k])
