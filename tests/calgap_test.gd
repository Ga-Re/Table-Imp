extends Node
## Wave 8 calgap: regression tests for the closed calendar gaps (docs/reports/wave8-calgap.md).
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/calgap_test.gd

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, tol: float, msg: String) -> void:
	check(absf(a - b) <= tol, "%s (got %.3f, expected %.3f ± %.3f)" % [msg, a, b, tol])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	test_latitude_solstices_equinoxes()
	test_extreme_latitudes()
	test_noon_offset_equation_of_time()
	test_twilight()
	test_custom_calendar()
	test_table_mode()
	test_light_smooth_phases()
	test_campaign_sun_api()
	test_peek_and_virtual_state()
	test_live_signals()
	test_weather_reaches()
	test_weather_hold()
	test_all_moons()
	test_parse_extremes_reload()
	test_performance()
	await test_panel_ui()
	await test_panel_sun_edits()
	print("calgap tests done: %d checks, failures: %d" % [checks, failures])


func _greg() -> Dictionary:
	return CalendarDef.template("gregorian")


func _sun(patch: Dictionary = {}) -> Dictionary:
	var s := CalendarSun.defaults()
	s["mode"] = "latitude"
	for k: Variant in patch:
		s[k] = patch[k]
	return CalendarSun.sanitize(s)


func _day(def: Dictionary, y: int, m: int, d: int) -> int:
	return CalendarDef.day_of(def, y, m, d)


# ---------------------------------------------------------------- latitude model

func test_latitude_solstices_equinoxes() -> void:
	var g := _greg()
	var s50 := _sun({"latitude": 50.0, "solstice_day": 172})
	var jun := CalendarSun.day(g, s50, "temperate", _day(g, 2001, 6, 21))
	var dec := CalendarSun.day(g, s50, "temperate", _day(g, 2001, 12, 21))
	var mar := CalendarSun.day(g, s50, "temperate", _day(g, 2001, 3, 20))
	var sep := CalendarSun.day(g, s50, "temperate", _day(g, 2001, 9, 22))
	# real values at 50° N (standard refraction): 16 h 22 min / 8 h 04 min / ~12 h 10 min
	near(float(jun["day_length"]), 16.37, 0.15, "50° N summer solstice day length")
	near(float(dec["day_length"]), 8.07, 0.15, "50° N winter solstice day length")
	near(float(mar["day_length"]), 12.15, 0.25, "50° N March equinox day length")
	near(float(sep["day_length"]), 12.15, 0.25, "50° N September equinox day length")
	# local solar time (no summer time, solar noon 12:00): 16 h 22 min of day → about 03:49 – 20:11
	near(float(jun["sunrise"]), 229.0, 6.0, "June sunrise ≈ 03:49 solar time")
	near(float(jun["sunset"]), 1211.0, 6.0, "June sunset ≈ 20:11 solar time")
	near(float(int(jun["sunrise"]) + int(jun["sunset"])) / 2.0, 720.0, 1.0, "solar noon at 12:00 by default")
	# defaults: climate mode, temperate = 50° N, solstice from the summer months (≈ 21–25 June)
	var dflt := CalendarSun.sanitize({})
	eq_s(str(dflt["mode"]), "climate", "default mode = from the climate")
	near(CalendarSun.latitude(dflt, "temperate"), 50.0, 0.001, "temperate climate = 50°")
	var best := 0
	var best_len := 0.0
	var y0 := CalendarDef.year_start(g, 2001)
	for i in 365:
		var l := float(CalendarSun.day(g, dflt, "temperate", y0 + i)["day_length"])
		if l > best_len:
			best_len = l
			best = i
	check(best >= 169 and best <= 177, "automatic longest day around 21 June (day of year %d)" % best)
	near(best_len, 16.37, 0.15, "automatic longest day ≈ 16.4 h")
	# equator: ~12 h all year
	var s0 := _sun({"latitude": 0.0})
	near(float(CalendarSun.day(g, s0, "", _day(g, 2001, 6, 21))["day_length"]), 12.1, 0.1, "equator in June")
	near(float(CalendarSun.day(g, s0, "", _day(g, 2001, 12, 21))["day_length"]), 12.1, 0.1, "equator in December")
	# southern latitude: same shape (the months' seasons say when summer is)
	var sm := _sun({"latitude": -50.0, "solstice_day": 172})
	near(float(CalendarSun.day(g, sm, "", _day(g, 2001, 6, 21))["day_length"]), float(jun["day_length"]), 0.01, "−50° = 50° on the calendar's summer")
	# tilt 0: no seasons in the day length
	var flat := _sun({"latitude": 50.0, "tilt": 0.0})
	near(float(CalendarSun.day(g, flat, "", _day(g, 2001, 6, 21))["day_length"]), float(CalendarSun.day(g, flat, "", _day(g, 2001, 12, 21))["day_length"]), 0.01, "tilt 0: equal day lengths")


func eq_s(a: String, b: String, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, a, b])


func test_extreme_latitudes() -> void:
	var g := _greg()
	var s70 := _sun({"latitude": 70.0, "solstice_day": 172})
	var jun := CalendarSun.day(g, s70, "", _day(g, 2001, 6, 21))
	var dec := CalendarSun.day(g, s70, "", _day(g, 2001, 12, 21))
	eq_s(str(jun["polar"]), "day", "70° N June = midnight sun")
	eq_s(str(dec["polar"]), "night", "70° N December = polar night")
	check(int(jun["sunrise"]) == -1 and int(dec["sunset"]) == -1, "polar days have no sunrise / sunset")
	check(int(dec["dawn"]) >= 0 and int(dec["dawn"]) < 720 and int(dec["dusk"]) > 720, "70° N polar night still has twilight around noon (%d – %d)" % [dec["dawn"], dec["dusk"]])
	var noon_dec := CalendarSun.sample(g, s70, "", _day(g, 2001, 12, 21) * 1440 + 720)
	check(float(noon_dec["daylight"]) > 0.1 and float(noon_dec["daylight"]) < 0.6 and not bool(noon_dec["sun_up"]), "polar-night noon is twilight, not day (%.2f)" % noon_dec["daylight"])
	var midnight_jun := CalendarSun.sample(g, s70, "", _day(g, 2001, 6, 21) * 1440)
	check(bool(midnight_jun["sun_up"]) and float(midnight_jun["daylight"]) > 0.5, "midnight sun at 00:00 is up")
	var s85 := _sun({"latitude": 85.0, "solstice_day": 172})
	var deep := CalendarSun.day(g, s85, "", _day(g, 2001, 12, 21))
	check(str(deep["polar"]) == "night" and int(deep["dawn"]) == -1, "85° N December: no light at all")
	check(float(CalendarSun.sample(g, s85, "", _day(g, 2001, 12, 21) * 1440 + 720)["daylight"]) == 0.0, "85° N December noon is night")
	var s62 := _sun({"latitude": 62.0, "solstice_day": 172})
	var wn := CalendarSun.day(g, s62, "", _day(g, 2001, 6, 21))
	check(bool(wn["white_night"]) and str(wn["polar"]) == "", "62° N June: white night, the sun sets")
	check(float(CalendarSun.sample(g, s62, "", _day(g, 2001, 6, 21) * 1440 + 30)["daylight"]) > 0.0, "62° N June 00:30 is not fully dark")
	var s90 := _sun({"latitude": 90.0, "solstice_day": 172})
	eq_s(str(CalendarSun.day(g, s90, "", _day(g, 2001, 6, 21))["polar"]), "day", "pole in June")
	eq_s(str(CalendarSun.day(g, s90, "", _day(g, 2001, 12, 21))["polar"]), "night", "pole in December")
	# arctic climate default (68°): polar night in deep winter, light all night in summer
	var arc := CalendarSun.sanitize({})
	eq_s(str(CalendarSun.day(g, arc, "arctic", _day(g, 2001, 12, 21))["polar"]), "night", "arctic climate: polar night at the winter solstice")
	# the light model runs through polar days without errors and stays in range
	for h in range(0, 24):
		var sm := CalendarSun.sample(g, s70, "", _day(g, 2001, 12, 21) * 1440 + h * 60)
		check(float(sm["daylight"]) >= 0.0 and float(sm["daylight"]) <= 1.0, "daylight in range")


func test_noon_offset_equation_of_time() -> void:
	var g := _greg()
	var base := CalendarSun.day(g, _sun({"latitude": 50.0}), "", _day(g, 2001, 4, 10))
	var off := CalendarSun.day(g, _sun({"latitude": 50.0, "noon_offset": 75}), "", _day(g, 2001, 4, 10))
	check(int(off["sunrise"]) - int(base["sunrise"]) == 75 and int(off["sunset"]) - int(base["sunset"]) == 75, "noon offset shifts sunrise and sunset")
	check(int(off["noon"]) == 795, "solar noon 13:15 with +75 min")
	var eot := _sun({"latitude": 50.0, "equation_of_time": true, "solstice_day": 172})
	near(float(CalendarSun.day(g, eot, "", _day(g, 2001, 11, 3))["noon"]), 720.0 - 16.4, 1.5, "equation of time: early November noon ≈ 11:44")
	near(float(CalendarSun.day(g, eot, "", _day(g, 2001, 2, 11))["noon"]), 720.0 + 14.2, 1.5, "equation of time: mid February noon ≈ 12:14")
	# offset that pushes sunset past midnight wraps around
	var late := CalendarSun.day(g, _sun({"latitude": 50.0, "noon_offset": 600, "solstice_day": 172}), "", _day(g, 2001, 6, 21))
	check(int(late["sunset"]) >= 0 and int(late["sunset"]) < 1440, "sunset wraps into the day")


func test_twilight() -> void:
	var g := _greg()
	var d := _day(g, 2001, 3, 21)
	var auto := CalendarSun.day(g, _sun({"latitude": 50.0, "solstice_day": 172}), "", d)
	near(float(auto["twilight"]), 35.0, 6.0, "civil twilight at 50° N equinox ≈ 35 min")
	var set60 := CalendarSun.day(g, _sun({"latitude": 50.0, "twilight": 60, "solstice_day": 172}), "", d)
	near(float(set60["twilight"]), 60.0, 4.0, "twilight setting = minutes at the equinox")
	near(float(int(set60["sunrise"]) - int(set60["dawn"])), 60.0, 4.0, "first light 60 min before sunrise")
	var summer := CalendarSun.day(g, _sun({"latitude": 50.0, "solstice_day": 172}), "", _day(g, 2001, 6, 21))
	check(int(summer["twilight"]) > int(auto["twilight"]), "twilight is longer in summer at 50° N")


func test_custom_calendar() -> void:
	# 10 months × 40 days, leap rule off, longest day set on day 100
	var months: Array = []
	for i in 10:
		months.append(CalendarDef.month("M%d" % (i + 1), 40, 0, ["winter", "spring", "summer", "summer", "autumn", "autumn", "winter", "winter", "spring", "spring"][i]))
	var def := CalendarDef.sanitize({"template": "custom", "months": months, "weekdays": ["A", "B", "C", "D", "E"], "leap": {"every": 0}})
	check(CalendarDef.year_length(def, 3) == 400, "custom year has 400 days")
	var s := _sun({"latitude": 50.0, "solstice_day": 100})
	var ys := CalendarDef.year_start(def, 3)
	var lens: Array = []
	for i in 400:
		lens.append(float(CalendarSun.day(def, s, "", ys + i)["day_length"]))
	var imax := lens.find(lens.max())
	var imin := lens.find(lens.min())
	check(absi(imax - 99) <= 1, "custom calendar: longest day on day 100 (%d)" % (imax + 1))
	check(absi(imin - 299) <= 1, "custom calendar: shortest day half a year later (%d)" % (imin + 1))
	near(float(lens[199]), 12.15, 0.3, "custom calendar: equinox a quarter year after the solstice")
	var mono := true
	for i in range(imin, 399):
		if float(lens[i + 1]) + 0.0001 < float(lens[i]):
			mono = false
	check(mono, "custom calendar: days lengthen from the shortest day on")
	# automatic solstice: from the summer months (months 3–4 = days 80–159 → peak around day 100)
	var auto := CalendarSun.sanitize({"mode": "latitude", "latitude": 50.0})
	var amax := 0
	var aml := 0.0
	for i in 400:
		var l := float(CalendarSun.day(def, auto, "", ys + i)["day_length"])
		if l > aml:
			aml = l
			amax = i
	check(amax >= 85 and amax <= 115, "custom calendar: automatic longest day inside the summer months (day %d)" % (amax + 1))
	# a 600-day year with leap days stays smooth across the year boundary
	var long_def := CalendarDef.sanitize({"template": "custom", "months": [CalendarDef.month("A", 300, 1, "summer"), CalendarDef.month("B", 300, 0, "winter")],
		"weekdays": ["x"], "leap": {"every": 2}})
	var ls := CalendarDef.year_start(long_def, 4)
	var a := float(CalendarSun.day(long_def, auto, "", ls - 1)["day_length"])
	var b := float(CalendarSun.day(long_def, auto, "", ls)["day_length"])
	check(absf(a - b) < 0.1, "no jump in day length at the new year (%.3f / %.3f)" % [a, b])


func test_table_mode() -> void:
	var g := _greg()
	var rows: Array = []
	for i in 12:
		rows.append({"sunrise": 360 + i * 5, "sunset": 1080 - i * 5, "polar": ""})
	rows[5] = {"sunrise": 0, "sunset": 0, "polar": "day"}
	rows[11] = {"sunrise": 0, "sunset": 0, "polar": "night"}
	var s := CalendarSun.sanitize({"mode": "table", "table": rows})
	# middle of March (31 days, mid = day 16 → 15.5 + 0.5): exactly the row
	var mar := CalendarSun.day(g, s, "", _day(g, 2001, 3, 16))
	near(float(mar["sunrise"]), 370.0, 2.0, "table: mid-month = the row's sunrise")
	near(float(mar["sunset"]), 1070.0, 2.0, "table: mid-month = the row's sunset")
	# between March and April: interpolated
	var x := CalendarSun.day(g, s, "", _day(g, 2001, 3, 31))
	check(int(x["sunrise"]) > 370 and int(x["sunrise"]) < 375, "table: interpolated between months (%d)" % x["sunrise"])
	eq_s(str(CalendarSun.day(g, s, "", _day(g, 2001, 6, 15))["polar"]), "day", "table: polar day row")
	eq_s(str(CalendarSun.day(g, s, "", _day(g, 2001, 12, 16))["polar"]), "night", "table: polar night row")
	check(float(CalendarSun.sample(g, s, "", _day(g, 2001, 12, 16) * 1440 + 720)["daylight"]) == 0.0, "table: polar night is dark at noon")
	check(float(CalendarSun.sample(g, s, "", _day(g, 2001, 6, 15) * 1440)["daylight"]) == 1.0, "table: polar day is bright at midnight")
	# twilight ramp around the table sunrise
	var t0 := _day(g, 2001, 3, 16) * 1440
	var at_rise := CalendarSun.sample(g, s, "", t0 + 370)
	near(float(at_rise["daylight"]), 0.5, 0.05, "table: daylight 0.5 at sunrise")
	eq_s(str(at_rise["phase"]), "dawn", "table: sunrise = dawn")
	# rows missing → latitude model for that month
	var part := CalendarSun.sanitize({"mode": "table", "latitude": 50.0, "table": [{"sunrise": 400, "sunset": 1000}]})
	near(float(CalendarSun.day(g, part, "", _day(g, 2001, 6, 15))["day_length"]), 16.3, 0.3, "table: months without a row follow the latitude")
	# fill from latitude gives 12 rows with June long days
	var filled := CalendarSun.table_from_latitude(g, _sun({"latitude": 50.0}), "", 2001)
	check(filled.size() == 12 and int(filled[5]["sunset"]) - int(filled[5]["sunrise"]) > 950, "fill from latitude")
	# remap after removing March: April's row moves up, March's row is gone
	var plan := [[1, 0], [2, 0], [3, 1], [3, 0], [4, 0], [5, 0], [6, 0], [7, 0], [8, 0], [9, 0], [10, 0], [11, 0]]
	var rm := CalendarSun.remap_table(rows, plan, 11)
	check(rm.size() == 11 and int(rm[2]["sunrise"]) == 375, "table rows follow their months after a removal")


func test_light_smooth_phases() -> void:
	var g := _greg()
	var s := _sun({"latitude": 50.0, "solstice_day": 172})
	var d0 := _day(g, 2001, 3, 21) * 1440
	var prev := -1.0
	var max_jump := 0.0
	var seq: Array = []
	for m in range(0, 1440, 2):
		var smp := CalendarSun.sample(g, s, "", d0 + m)
		var l := CampaignCalendar.light_from_daylight(float(smp["daylight"]), str(smp["phase"]))
		if prev >= 0.0:
			max_jump = maxf(max_jump, absf(float(l["intensity"]) - prev))
		prev = float(l["intensity"])
		if seq.is_empty() or seq[-1] != str(smp["phase"]):
			seq.append(str(smp["phase"]))
	# at the equinox the sun climbs ~0.16°/min at 50° N; the 10.3° light ramp (civil twilight) takes ~65 min,
	# so ≤ ~1.6 % light per minute is the natural, jump-free rate
	check(max_jump < 0.04, "light changes smoothly (max step per 2 min %.3f)" % max_jump)
	check(seq == ["night", "dawn", "day", "dusk", "night"], "phases night → dawn → day → dusk → night: %s" % str(seq))
	# compute_light keeps the wave-7 behaviour (fixed sunrise / sunset)
	var noon := CampaignCalendar.compute_light(720, 360, 1080)
	check(str(noon["phase"]) == "day" and float(noon["darkness"]) == 0.0, "compute_light noon")
	check(str(CampaignCalendar.compute_light(360, 360, 1080)["phase"]) == "dawn" and str(CampaignCalendar.compute_light(1080, 360, 1080)["phase"]) == "dusk", "compute_light dawn / dusk")
	check(str(CampaignCalendar.compute_light(120, 360, 1080)["phase"]) == "night", "compute_light night")
	# a very short day (shorter than two twilights) never reaches full day and stays continuous
	var short := CampaignCalendar.compute_light(720, 700, 740, 0.0, 1.0, 50.0)
	check(str(short["phase"]) != "day" and float(short["intensity"]) < 1.0, "short day: twilight only")


func _campaign(name: String) -> String:
	return str(Campaigns.create_campaign(name)["id"])


func test_campaign_sun_api() -> void:
	var cid := _campaign("Sun API")
	CampaignCalendar.get_state(cid)
	var g := CampaignCalendar.defn(cid)
	var jun_day := _day(g, 1, 6, 21)
	var st := CampaignCalendar.sun_times(cid, jun_day)
	near(float(st["day_length"]), 16.3, 0.3, "campaign default: temperate 50° N")
	CampaignCalendar.set_option(cid, "climate", "tropical")
	check(float(CampaignCalendar.sun_times(cid, jun_day)["day_length"]) < 13.0, "tropical climate → short summer days")
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 75.0})
	eq_s(str(CampaignCalendar.sun_times(cid, jun_day)["polar"]), "day", "set_sun latitude 75 → midnight sun")
	CampaignCalendar.set_now(cid, jun_day * 1440, "set", false)
	var l := CampaignCalendar.light_state(cid)
	check(str(l["polar"]) == "day" and str(l["phase"]) != "night", "light_state at midnight in a polar day: %s" % l["phase"])
	check(not CampaignCalendar._is_night(cid, jun_day * 1440), "weather icons: no night in a polar day")
	CampaignCalendar.set_sun(cid, {"latitude": 50.0, "noon_offset": 60})
	CampaignCalendar.set_now(cid, jun_day * 1440 + 13 * 60, "set", false)
	near(float(CampaignCalendar.light_state(cid)["noon"]), 780.0, 1.0, "light_state reports solar noon 13:00")
	# texts
	check(CampaignCalendar.sun_text({"polar": "day"}).contains("does not set"), "midnight sun text")
	check(CampaignCalendar.sun_text(CampaignCalendar.sun_times(cid, jun_day)).contains("Sunrise"), "sunrise text")
	check(CampaignCalendar.sun_detail_text(CampaignCalendar.sun_times(cid, jun_day)).contains("Day length"), "day length text")
	# persistence of sun settings
	var before := CampaignCalendar.sun_settings(cid).duplicate(true)
	CampaignCalendar.reload_from_disk()
	check(CampaignCalendar.sun_settings(cid) == before, "sun settings saved in calendar.json")
	# removing a month moves the table rows with it (set_definition)
	CampaignCalendar.set_sun(cid, {"mode": "table", "table": CalendarSun.table_from_latitude(CampaignCalendar.defn(cid), CampaignCalendar.sun_settings(cid), "temperate", 1)})
	var d := CampaignCalendar.defn(cid).duplicate(true)
	var apr_row: Dictionary = CampaignCalendar.sun_settings(cid)["table"][3]
	(d["months"] as Array).remove_at(2)
	CampaignCalendar.set_definition(cid, d, CampaignCalendar.removal_map(12, 2))
	var tb: Array = CampaignCalendar.sun_settings(cid)["table"]
	check(tb.size() == 11 and tb[2] == apr_row, "table row of April moves with April when March is removed")
	# old calendar files without "sun" get the defaults
	var raw: Dictionary = Store.read_json(CampaignCalendar.path(cid))
	raw.erase("sun")
	Store.write_json(CampaignCalendar.path(cid), raw)
	var w := Wiki.get_world(str(Campaigns.get_campaign(cid).get("world_id", "")))   # December 2026: the sun is the world's
	if not w.is_empty() and w.get("calendar") is Dictionary:
		(w["calendar"] as Dictionary).erase("sun")
		Wiki.save_world(w)
	CampaignCalendar.reload_from_disk()
	eq_s(str(CampaignCalendar.sun_settings(cid)["mode"]), "climate", "old file → default sun settings")


func test_peek_and_virtual_state() -> void:
	var cid := _campaign("No calendar yet")
	var p := CampaignCalendar.path(cid)
	check(CampaignCalendar.peek_state(cid).is_empty(), "peek_state: {} without a calendar")
	# every read-only API works without creating the file
	var w1 := CampaignCalendar.weather_state(cid)
	CampaignCalendar.light_state(cid)
	CampaignCalendar.now_text(cid)
	CampaignCalendar.day_forecast(cid, CalendarDef.day_of_minute(CampaignCalendar.now(cid)))
	CampaignCalendar.sun_times(cid, 100)
	CalendarWidget.tooltip_text_for(cid)
	CampaignCalendar.events(cid)
	CampaignCalendar.stamp(cid)
	check(not FileAccess.file_exists(p), "reading never writes calendar.json")
	check(not CampaignCalendar.has_calendar(cid), "has_calendar stays false while only read")
	check(CampaignCalendar.peek_state(cid).is_empty(), "peek_state still {}")
	eq_s(CalendarDef.time_text(CampaignCalendar.now(cid)), "08:00", "virtual calendar starts at 08:00")
	# same virtual weather after a restart (seed from the id)
	CampaignCalendar.reload_from_disk()
	var w2 := CampaignCalendar.weather_state(cid)
	check(str(w1["state"]) == str(w2["state"]) and is_equal_approx(float(w1["temp"]), float(w2["temp"])), "virtual weather is stable across restarts")
	var ws := []
	for i in 30:
		ws.append(str(CampaignCalendar.weather_state(cid, CampaignCalendar.now(cid) + i * 240)["state"]))
	# a running session when the calendar is created gets its start stamp
	var s := Campaigns.create_session(cid, "Live")
	s["status"] = "running"
	Campaigns.save_session(s)
	check(not FileAccess.file_exists(p), "a session start does not create a calendar")
	var t0 := CampaignCalendar.now(cid)
	CampaignCalendar.advance(cid, 60)
	check(FileAccess.file_exists(p), "the first change creates calendar.json")
	check(CampaignCalendar.has_calendar(cid) and not CampaignCalendar.peek_state(cid).is_empty(), "has_calendar / peek_state after the first change")
	var ws2 := []
	for i in 30:
		ws2.append(str(CampaignCalendar.weather_state(cid, t0 + i * 240)["state"]))
	check(ws == ws2, "creating the calendar keeps the weather that was shown")
	var stamps: Dictionary = CampaignCalendar.session_stamps(cid).get(str(s["id"]), {})
	check(int(stamps.get("start", -1)) == t0, "running session stamped at the calendar's start time")
	# the panel / widget build without creating a calendar
	var cid2 := _campaign("Display only")
	var panel := CalendarPanel.new()
	panel.setup(cid2)
	add_child(panel)
	var wd := CalendarWidget.new()
	add_child(wd)
	wd.set_campaign(cid2)
	check(not FileAccess.file_exists(CampaignCalendar.path(cid2)), "campaign page card + Play widget do not create the calendar")
	check(CalendarWidget.tooltip_text_for(cid2).contains("first change"), "widget tooltip says the calendar starts with the first change")
	panel.queue_free()
	wd.queue_free()
	# unreadable file: its content is never lost. calgap-fix C4 changed the expectation (the old one encoded the gap:
	# the GM's changes were silently dropped): the foundation keeps a copy, the first change starts a new file.
	var cid3 := _campaign("Broken calendar")
	var f := FileAccess.open(CampaignCalendar.path(cid3), FileAccess.WRITE)
	f.store_string("{ not json")
	f.close()
	CampaignCalendar.reload_from_disk()
	CampaignCalendar.weather_state(cid3)
	var backup := Store.corrupt_backup(CampaignCalendar.path(cid3))
	check(not backup.is_empty() and FileAccess.get_file_as_string(backup).begins_with("{ not json"), "a broken calendar file is kept as a backup copy")
	CampaignCalendar.advance(cid3, 10)
	check(FileAccess.get_file_as_string(backup).begins_with("{ not json"), "the backup copy survives the first change")


func test_live_signals() -> void:
	var cid := _campaign("Signals")
	CampaignCalendar.get_state(cid)
	var log := {"w": [], "p": [], "a": []}
	var bus := CampaignCalendar.bus()
	var on_w := func(id: String, before: Dictionary, now_d: Dictionary) -> void: log["w"].append([id, str(before["state"]), str(now_d["state"])])
	var on_p := func(id: String, before: String, now_p: String) -> void: log["p"].append([id, before, now_p])
	var on_a := func(id: String, tags: Array) -> void: log["a"].append([id, tags])
	bus.weather_changed.connect(on_w)
	bus.phase_changed.connect(on_p)
	bus.ambience_changed.connect(on_a)
	var def := CampaignCalendar.defn(cid)
	var d := _day(def, 1, 6, 21)
	CampaignCalendar.set_now(cid, d * 1440 + 12 * 60, "set", false)
	CampaignCalendar.set_weather(cid, "clear", 0.5, -1)
	(log["w"] as Array).clear()
	(log["p"] as Array).clear()
	(log["a"] as Array).clear()
	CampaignCalendar.set_weather(cid, "fog", 0.7, -1)
	check((log["w"] as Array).size() == 1 and log["w"][0][2] == "fog", "weather_changed on a GM weather change: %s" % str(log["w"]))
	CampaignCalendar.set_weather(cid, "clear", 0.5, -1)
	(log["w"] as Array).clear()
	(log["a"] as Array).clear()
	CampaignCalendar.advance(cid, 10 * 60)  # 22:00 at 50° N in June: night
	check((log["p"] as Array).size() == 1 and log["p"][0][2] == "night", "phase_changed day → night: %s" % str(log["p"]))
	check((log["a"] as Array).size() == 1 and (log["a"][0][1] as Array).has("night"), "ambience_changed: clear night sounds: %s" % str(log["a"]))
	check((log["w"] as Array).is_empty(), "no weather_changed when only the time of day changes")
	(log["p"] as Array).clear()
	CampaignCalendar.advance(cid, 10)
	check((log["p"] as Array).is_empty(), "no phase_changed for +10 min inside the night")
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	check((log["w"] as Array).size() == 1, "weather_changed when the weather is switched off")
	bus.weather_changed.disconnect(on_w)
	bus.phase_changed.disconnect(on_p)
	bus.ambience_changed.disconnect(on_a)


func test_weather_reaches() -> void:
	check(CampaignCalendar.weather_reaches({}), "no map: the weather is heard")
	var m := {"environment": {"daylight": true}, "levels": [{"id": "main", "outdoor": true}, {"id": "cellar", "outdoor": false}], "active_level": "main"}
	check(CampaignCalendar.weather_reaches(m), "outdoor level with time of day")
	m["active_level"] = "cellar"
	check(not CampaignCalendar.weather_reaches(m), "indoor level: not heard")
	m["active_level"] = "main"
	m["environment"]["daylight"] = false
	check(not CampaignCalendar.weather_reaches(m), "map without time of day: not heard")
	check(CampaignCalendar.weather_reaches({"environment": {"daylight": true}}), "old map without levels counts as outdoor")


func test_weather_hold() -> void:
	var held_day := 0
	var held_forever := 0
	var n := 120
	for seed in n:
		var cid := _campaign("Hold %d" % seed)
		var st := CampaignCalendar.new_state("gregorian", 1000 + seed)
		CampaignCalendar.set_state(cid, st)
		CampaignCalendar.set_option(cid, "climate", "desert")
		CampaignCalendar.set_weather(cid, "fog", 0.8, 1440)
		var t := CampaignCalendar.now(cid)
		if str(CampaignCalendar.weather_state(cid, t + 23 * 60)["state"]) == "fog":
			held_day += 1
		CampaignCalendar.set_weather(cid, "storm", 0.8, -1)
		if str(CampaignCalendar.weather_state(cid, t + 40 * 1440)["state"]) == "storm":
			held_forever += 1
		if seed == 0:
			check(not CampaignCalendar.active_weather_override(cid, t + 40 * 1440).is_empty(), "an endless hold still drives the weather")
			CampaignCalendar.advance(cid, 40 * 1440)
			CampaignCalendar.clear_weather_override(cid)
			check(CampaignCalendar.active_weather_override(cid).is_empty(), "back to generated ends an endless hold")
	check(held_day == n, "fog held for a day in the desert (%d/%d)" % [held_day, n])
	check(held_forever == n, "storm 'until I change it' still there 40 days later (%d/%d)" % [held_forever, n])
	# the default 4 h hold is unchanged (no "hold" key written)
	var cid2 := _campaign("Hold default")
	CampaignCalendar.get_state(cid2)
	CampaignCalendar.set_weather(cid2, "rain", 0.5)
	var ovs: Dictionary = CampaignCalendar.get_state(cid2)["weather_overrides"]
	check(not (ovs.values()[0] as Dictionary).has("hold"), "default hold writes no extra key (old files unchanged)")
	# speed: endless hold far in the future is not slower than a normal month view
	var t0 := Time.get_ticks_usec()
	for i in 42:
		CampaignCalendar.day_weather(cid2, CalendarDef.day_of_minute(CampaignCalendar.now(cid2)) + 400 + i)
	check(Time.get_ticks_usec() - t0 < 400000, "42 day cells far ahead in < 0.4 s")


func test_all_moons() -> void:
	var cid := _campaign("Moons")
	CampaignCalendar.get_state(cid)
	var d := CampaignCalendar.defn(cid).duplicate(true)
	d["moons"] = [CalendarDef.moon("Big", 30.0, 0.0), CalendarDef.moon("Small", 10.0, 0.0)]
	CampaignCalendar.set_definition(cid, d)
	var found_small := 0
	var found_both := false
	for day in range(0, 60):
		var evs := CampaignCalendar.moon_events_on_day(cid, day)
		for e: Dictionary in evs:
			if int(e["moon"]) == 1:
				found_small += 1
		if evs.size() == 2:
			found_both = true
	check(found_small >= 10 and found_small <= 13, "second moon's new + full moons are found (%d in 60 days)" % found_small)
	check(found_both, "a day with events of both moons")
	check(CampaignCalendar.moon_event_on_day(cid, 0) == 0, "first moon API unchanged")


func test_parse_extremes_reload() -> void:
	check(CalendarSun.parse_time("05:12") == 312 and CalendarSun.parse_time("5:07") == 307 and CalendarSun.parse_time("2130") == 1290, "parse_time formats")
	check(CalendarSun.parse_time("7") == 420 and CalendarSun.parse_time("21.45") == 1305, "parse_time hour only / dot")
	check(CalendarSun.parse_time("24:00") == -1 and CalendarSun.parse_time("5:7") == -1 and CalendarSun.parse_time("abc") == -1 and CalendarSun.parse_time("") == -1, "parse_time rejects bad input")
	var cid := _campaign("Extremes")
	CampaignCalendar.get_state(cid)
	var def := CampaignCalendar.defn(cid)
	var ex := CampaignCalendar.year_sun_extremes(cid, 1)
	var lo := CalendarDef.date_of(def, int(ex["longest_day"]))
	var sh := CalendarDef.date_of(def, int(ex["shortest_day"]))
	check(int(lo["month"]) == 6 and absi(int(lo["day"]) - 22) <= 4, "longest day in late June: %s" % str(lo))
	check(int(sh["month"]) == 12 and absi(int(sh["day"]) - 22) <= 4, "shortest day in late December: %s" % str(sh))
	check(int(ex["polar_day_days"]) == 0 and int(ex["polar_night_days"]) == 0, "no polar days at 50°")
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 78.0})
	var ex2 := CampaignCalendar.year_sun_extremes(cid, 1)
	check(int(ex2["polar_day_days"]) > 100 and int(ex2["polar_night_days"]) > 90, "78°: long polar day and night (%d / %d)" % [ex2["polar_day_days"], ex2["polar_night_days"]])
	# a table row with midnight sun holds for the whole month (1st to last day)
	var rows: Array = []
	for i in 12:
		rows.append({"sunrise": 300, "sunset": 1140, "polar": ""})
	rows[5] = {"sunrise": 0, "sunset": 0, "polar": "day"}
	CampaignCalendar.set_sun(cid, {"mode": "table", "table": rows})
	var all_june := true
	for d in range(1, 31):
		if str(CampaignCalendar.sun_times(cid, _day(def, 1, 6, d))["polar"]) != "day":
			all_june = false
	check(all_june, "table: midnight sun on every day of June")
	check(str(CampaignCalendar.sun_times(cid, _day(def, 1, 7, 16))["polar"]) == "" and str(CampaignCalendar.sun_times(cid, _day(def, 1, 5, 16))["polar"]) == "", "table: May / July middles rise and set")
	var jul5 := CampaignCalendar.sun_times(cid, _day(def, 1, 7, 5))
	check(float(jul5["day_length"]) > 14.0 and float(jul5["day_length"]) < 24.0, "table: early July between midnight sun and the July row (%.1f h)" % jul5["day_length"])
	# reload_from_disk really re-reads the file (CampaignCalendar.reload() from outside is GDScript.reload())
	var raw: Dictionary = Store.read_json(CampaignCalendar.path(cid))
	raw["climate"] = "desert"
	Store.write_json(CampaignCalendar.path(cid), raw)
	var w := Wiki.get_world(str(Campaigns.get_campaign(cid).get("world_id", "")))   # December 2026: the climate is the world's
	if not w.is_empty() and w.get("calendar") is Dictionary:
		(w["calendar"] as Dictionary)["climate"] = "desert"
		Wiki.save_world(w)
	CampaignCalendar.reload_from_disk()
	eq_s(str(CampaignCalendar.read_state(cid)["climate"]), "desert", "reload_from_disk re-reads calendar.json")


func test_performance() -> void:
	var cid := _campaign("Perf")
	CampaignCalendar.get_state(cid)
	var t0 := Time.get_ticks_usec()
	for i in 500:
		CampaignCalendar.light_state(cid, CampaignCalendar.now(cid) + i * 37)
	var us := Time.get_ticks_usec() - t0
	check(us < 1500000, "500 × light_state < 1.5 s (%d ms)" % (us / 1000))
	t0 = Time.get_ticks_usec()
	CampaignCalendar.year_sun_extremes(cid, 1)
	var first := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	CampaignCalendar.year_sun_extremes(cid, 1)
	var memo := Time.get_ticks_usec() - t0
	check(memo < 2000 and first < 400000, "year scan %d ms, memoised %d µs" % [first / 1000, memo])


func test_panel_sun_edits() -> void:
	var cid := _campaign("Panel sun edits")
	CampaignCalendar.get_state(cid)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	panel.apply_sun({"mode": "latitude"})
	await frames(2)
	panel._edit_sun({"latitude": 60.0})
	panel._edit_sun({"noon_offset": 30})
	check(int(CampaignCalendar.sun_settings(cid)["noon_offset"]) == 0, "sun field edits are debounced")
	panel._flush_sun()
	check(is_equal_approx(float(CampaignCalendar.sun_settings(cid)["latitude"]), 60.0) and int(CampaignCalendar.sun_settings(cid)["noon_offset"]) == 30, "debounced sun edits saved on flush")
	panel.apply_sun({"mode": "table"})
	await frames(2)
	panel._edit_sun_row(2, "sunrise", "06:1")
	panel._flush_sun()
	check((CampaignCalendar.sun_settings(cid)["table"] as Array).is_empty(), "a half-typed time is not saved")
	panel._edit_sun_row(2, "sunrise", "06:10")
	panel._edit_sun_row(2, "sunset", "18:20")
	panel._edit_sun_row(11, "polar", "night")
	panel._flush_sun()
	var tb: Array = CampaignCalendar.sun_settings(cid)["table"]
	check(tb.size() == 12 and int(tb[2]["sunrise"]) == 370 and int(tb[2]["sunset"]) == 1100, "table row typed: %s" % str(tb[2] if tb.size() > 2 else null))
	check(tb[11] is Dictionary and str(tb[11]["polar"]) == "night" and tb[0] == null, "polar row set; untouched months stay on the latitude")
	check(panel.sun_preview_text().contains("Polar night on"), "preview counts polar night days: " + panel.sun_preview_text())
	# a change made elsewhere (Play calendar dialog, API) rebuilds the sun section
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 33.0})
	await frames(3)
	check(panel._sun_built == str(CampaignCalendar.sun_settings(cid)), "sun section follows outside changes")
	var lat_spin_found := false
	for sp in panel._sun_box.find_children("*", "SpinBox", true, false):
		if is_equal_approx((sp as SpinBox).value, 33.0):
			lat_spin_found = true
	check(lat_spin_found, "rebuilt latitude field shows 33°")
	# the weather hold picker reaches set_weather
	UI.option_select(panel._hold_pick, -1)
	CampaignCalendar.set_weather(cid, "fog", 0.5, int(UI.option_value(panel._hold_pick)))
	var ov := CampaignCalendar.active_weather_override(cid)
	check(CalendarWeather.override_hold(ov) == -1, "hold picker value 'until I change it' stored")
	await frames(2)
	var badge_found := false
	for l in panel.find_children("*", "Label", true, false):
		if (l as Label).text == "Set by hand · until you change it":
			badge_found = true
	check(badge_found, "badge says the weather stays until changed")
	panel.queue_free()
	await frames(1)


func test_panel_ui() -> void:
	var cid := _campaign("Panel sun")
	CampaignCalendar.get_state(cid)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	# sun section
	check(str(panel.call("sun_preview_text")).contains("Sunrise") or str(panel.call("sun_preview_text")).contains("sun"), "sun preview text: " + str(panel.call("sun_preview_text")))
	panel.call("apply_sun", {"mode": "latitude", "latitude": 72.0})
	await frames(2)
	var def := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, _day(def, 1, 6, 21) * 1440 + 600, "set", false)
	await frames(2)
	check(str(panel.call("now_sub_text")).contains("does not set"), "now row says midnight sun: " + str(panel.call("now_sub_text")))
	# template picker shows "Custom" right after a field edit
	panel._edit_def(func(dd: Dictionary) -> void: dd["era"] = "AE")
	check(str(panel.call("template_pick_value")) == "custom", "template picker switches to Custom on an edit")
	panel._flush_def()
	# clearer removal text
	var txt := panel.remove_month_text(5)
	check(txt.contains("cannot be undone") and txt.contains("June"), "removal confirmation is explicit: " + txt)
	panel.queue_free()
	await frames(1)
