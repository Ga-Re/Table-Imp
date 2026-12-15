extends Node
## Wave 7 calendar-fix: regression tests for the review findings (docs/reports/wave7-calendar-fix.md).
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/calendar_fix_test.gd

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
	test_definition_remaps_stamps_and_overrides()
	test_override_holds()
	test_restart_flag()
	test_back_to_generated()
	test_campaign_day_text()
	test_weekday_abbrevs()
	await test_panel_summary_and_long_weeks()
	await test_weather_fx_hidden_window()
	test_i18n()
	print("calendar fix tests done, failures: ", failures)


func _campaign(name: String) -> String:
	var c := Campaigns.create_campaign(name)
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	return cid


func _ctx(seed: int, climate: String, season: String, overrides := {}) -> Dictionary:
	return {"seed": seed, "climate": climate, "overrides": overrides, "season_of_step": func(_s: int) -> String: return season}


## Finding 1: set_definition keeps session stamps and GM weather overrides on their calendar date.
func test_definition_remaps_stamps_and_overrides() -> void:
	var cid := _campaign("Fix remap")
	var def := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(def, 1000, 5, 13, 14, 0), "set", true)
	CampaignCalendar.mark_session(cid, "s1", "start")
	CampaignCalendar.set_weather(cid, "fog", 0.9)
	var day_before := CalendarDef.split(def, CampaignCalendar.now(cid))
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "fog", "fog set by the GM")
	var d2 := def.duplicate(true)
	d2["months"][0]["days"] = 32
	CampaignCalendar.set_definition(cid, d2)
	var nd := CampaignCalendar.defn(cid)
	var now_t := CampaignCalendar.now(cid)
	var a := CalendarDef.split(nd, now_t)
	check(int(a["year"]) == 1000 and int(a["month"]) == 5 and int(a["day"]) == 13 and int(a["hour"]) == 14, "now keeps 13 May 1000 14:00: %s" % str(a))
	var stamp_t := int(CampaignCalendar.session_stamps(cid)["s1"]["start"])
	eq(stamp_t, now_t, "session stamp remapped to the same date and time")
	eq(CampaignCalendar.sessions_on_day(cid, CalendarDef.day_of_minute(now_t)).size(), 1, "session marker stays on today")
	var w := CampaignCalendar.weather_state(cid)
	check(str(w["state"]) == "fog" and bool(w["forced"]), "GM fog survives the definition change: %s" % str(w))
	check(not CampaignCalendar.active_weather_override(cid).is_empty(), "override still active (badge stays)")
	# a template switch too
	CampaignCalendar.set_definition(cid, CalendarDef.template("festival"))
	now_t = CampaignCalendar.now(cid)
	eq(int(CampaignCalendar.session_stamps(cid)["s1"]["start"]), now_t, "stamp follows a template switch")
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "fog", "fog follows a template switch")
	# stamps of a session end are remapped as well; stamps are not shifted when the day is unchanged
	CampaignCalendar.mark_session(cid, "s1", "end", now_t + 120)
	CampaignCalendar.set_definition(cid, CalendarDef.template("gregorian"))
	var s: Dictionary = CampaignCalendar.session_stamps(cid)["s1"]
	eq(int(s["end"]) - int(s["start"]), 120, "start/end distance kept")
	var day_after := CalendarDef.split(CampaignCalendar.defn(cid), int(s["start"]))
	check(int(day_after["month"]) == int(day_before["month"]) and int(day_after["day"]) == int(day_before["day"]), "stamp back on 13 May")


## Finding 2: a GM override holds at least 4 h from the moment it was set and keeps its type while it lasts.
func test_override_holds() -> void:
	# desert snow: 4 h later still the GM's front → never "rain" at desert temperature
	var rain_after := 0
	var snow_after := 0
	var hot_snow := 0
	for seed in 200:
		var set_t := 1000 * 240 + 60  # set 1 h into a step
		var ov := {str(1000): {"state": "snow", "intensity": 0.8, "start": set_t}}
		var c := _ctx(seed, "desert", "summer", ov)
		for dt in [0, 10, 179, 239]:
			var w := CalendarWeather.at(c, set_t + dt)
			if str(w["state"]) != "snow":
				check(false, "seed %d: GM snow lasts 4 h (+%d min: %s)" % [seed, dt, w["state"]])
		var w4 := CalendarWeather.at(c, set_t + 240)
		if str(w4["state"]) == "rain":
			rain_after += 1
		if str(w4["state"]) == "snow":
			snow_after += 1
			if float(w4["temp"]) > 0.5:
				hot_snow += 1
	eq(rain_after, 0, "desert GM snow never turns into rain while the chain stays in it")
	eq(hot_snow, 0, "GM snow keeps its temperature clamp")
	check(snow_after > 0, "the GM front can last beyond 4 h (%d of 200)" % snow_after)
	# arctic GM rain stays rain (not snow at -26 °C)
	var bad := 0
	for seed in 100:
		var set_t := 2000 * 240
		var c := _ctx(seed, "arctic", "winter", {str(2000): {"state": "rain", "intensity": 0.6, "start": set_t}})
		for dt in [0, 240, 480]:
			var w := CalendarWeather.at(c, set_t + dt)
			var ch := CalendarWeather.chain(c, CalendarWeather.step_of(set_t + dt))
			if bool(ch["forced"]) and (str(w["state"]) != "rain" or float(w["temp"]) < 1.0):
				bad += 1
	eq(bad, 0, "arctic GM rain stays rain at >= 1 °C while forced")
	# temperate fog set at 15:55 must not change 10 minutes later (step boundary at 16:00)
	var changed := 0
	for seed in 200:
		var step := 3000 * 6 + 3  # 12:00..16:00 block
		var set_t := step * 240 + 235
		var c := _ctx(seed, "temperate", "autumn", {str(step): {"state": "fog", "intensity": 0.7, "start": set_t}})
		if str(CalendarWeather.at(c, set_t + 10)["state"]) != "fog" or str(CalendarWeather.at(c, set_t + 239)["state"]) != "fog":
			changed += 1
	eq(changed, 0, "fog set at 15:55 holds for 4 h")
	# old files (no start) still behave: override from the step start, past unchanged
	var o := _ctx(1234, "temperate", "summer", {"1100": {"state": "storm", "intensity": 0.9}})
	eq(CalendarWeather.raw_state(o, 1100), "storm", "legacy override sets its step")
	eq(CalendarWeather.raw_state(o, 1099), CalendarWeather.raw_state(_ctx(1234, "temperate", "summer"), 1099), "override does not change the past")
	# once the chain leaves the GM state the normal rules apply again (not forced any more)
	var left := 0
	for seed in 60:
		var c := _ctx(seed, "desert", "summer", {"10": {"state": "snow", "intensity": 0.8, "start": 2400}})
		for n in range(12, 40):
			var ch := CalendarWeather.chain(c, n)
			if str(ch["state"]) != "snow":
				check(not bool(ch["forced"]), "forced ends when the state changed")
				left += 1
				break
	check(left > 50, "the GM front evolves naturally afterwards (%d of 60)" % left)
	# campaign level: snow in the desert, +4 h is still snow or a natural successor, never desert "rain" from GM snow
	var cid := _campaign("Fix hold")
	CampaignCalendar.set_option(cid, "climate", "desert")
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(CampaignCalendar.defn(cid), 1000, 7, 10, 13, 0), "set", true)
	CampaignCalendar.set_weather(cid, "snow", 0.8)
	CampaignCalendar.advance(cid, 10)
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "snow", "GM snow +10 min")
	CampaignCalendar.advance(cid, 200)
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "snow", "GM snow +3.5 h")


## Finding 3: an explicit restart = false keeps the start; "Make current day" (restart = null) moves it only while fresh.
func test_restart_flag() -> void:
	var cid := _campaign("Fix restart")
	var t0 := CampaignCalendar.now(cid)
	check(CampaignCalendar.is_fresh(cid), "new calendar is fresh")
	CampaignCalendar.set_now(cid, t0 + 5 * 1440, "set", false)
	eq(CampaignCalendar.campaign_day(cid), 6, "unchecked box on day 1 keeps the start")
	CampaignCalendar.set_now(cid, t0, "set", true)
	eq(CampaignCalendar.campaign_day(cid), 1, "checked box restarts")
	check(CampaignCalendar.is_fresh(cid), "fresh again after restart at now")
	# fresh calendar: setting the date (auto) moves the start along — no "Day 364891"
	CampaignCalendar.set_now(cid, t0 + 400 * 1440, "set")
	eq(CampaignCalendar.campaign_day(cid), 1, "fresh calendar: start follows the first date set")
	# once time has passed, "Make current day" keeps the start
	CampaignCalendar.advance(cid, 60)
	var now_t := CampaignCalendar.now(cid)
	CampaignCalendar.set_now(cid, now_t + 10 * 1440, "set")
	eq(CampaignCalendar.campaign_day(cid), 11, "'Make current day' 10 days later = day 11")
	CampaignCalendar.set_now(cid, now_t, "set")
	eq(CampaignCalendar.campaign_day(cid), 1, "back again: day 1, start unchanged")


## Finding 5: "Back to generated" finds the override that still drives the weather, also after its step.
func test_back_to_generated() -> void:
	var cid := _campaign("Fix back")
	CampaignCalendar.set_option(cid, "weather_seed", 77)
	var t0 := CampaignCalendar.now(cid)
	var generated := CampaignCalendar.weather_state(cid, t0 + 240)
	CampaignCalendar.set_weather(cid, "storm", 0.9)
	var ov := CampaignCalendar.active_weather_override(cid)
	check(not ov.is_empty() and bool(ov["forced"]) and str(ov["state"]) == "storm", "active override right after setting: %s" % str(ov))
	CampaignCalendar.advance(cid, 240)
	var later := CampaignCalendar.active_weather_override(cid)
	check(not later.is_empty(), "override still drives the weather 4 h later")
	var n_before := (CampaignCalendar.get_state(cid)["weather_overrides"] as Dictionary).size()
	CampaignCalendar.clear_weather_override(cid)
	eq((CampaignCalendar.get_state(cid)["weather_overrides"] as Dictionary).size(), n_before - 1, "clear removes the driving override")
	check(CampaignCalendar.active_weather_override(cid).is_empty(), "no override drives the weather any more")
	eq(CampaignCalendar.weather_state(cid), generated, "back to the generated weather")
	# without any override, clear is a harmless no-op
	CampaignCalendar.clear_weather_override(cid)
	eq(CampaignCalendar.weather_state(cid), generated, "second clear changes nothing")


## Finding 8: no "Day 0" / negative days in the UI text.
func test_campaign_day_text() -> void:
	var cid := _campaign("Fix day text")
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(CampaignCalendar.defn(cid), 1000, 3, 1, 0, 30), "set", true)
	eq(CampaignCalendar.campaign_day_text(cid), I18n.t("Day %d of the campaign") % 1, "day 1 text")
	CampaignCalendar.advance(cid, -60)
	eq(CampaignCalendar.campaign_day(cid), 0, "raw number before the start")
	eq(CampaignCalendar.campaign_day_text(cid), I18n.t("Before the campaign"), "no 'Day 0' text")
	check(not CampaignCalendar.campaign_day_text(cid, CampaignCalendar.now(cid) - 40 * 1440).contains("-"), "no negative day text")
	eq(str(CampaignCalendar.stamp(cid)["day_text"]), I18n.t("Before the campaign"), "stamp carries the text")
	check(not CalendarWidget.tooltip_text_for(cid).contains("Day 0"), "widget tooltip without Day 0")


## Finding 6 (part): weekday header abbreviations stay distinguishable.
func test_weekday_abbrevs() -> void:
	var g := ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
	eq(CalendarDef.weekday_abbrevs(g, 12), g, "names that fit stay")
	var short := CalendarDef.weekday_abbrevs(g, 3)
	eq(short, ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], "3-letter names")
	var ten: Array = []
	for i in 10:
		ten.append("Weekday %d" % (i + 1))
	var t := CalendarDef.weekday_abbrevs(ten, 4)
	eq(t[0], "We1", "Weekday 1 → We1")
	eq(t[9], "We10", "Weekday 10 → We10")
	var seen := {}
	for x: String in t:
		check(x.length() <= 4 and not seen.has(x), "abbrev '%s' short and unique" % x)
		seen[x] = true
	eq(CalendarDef.weekday_abbrevs(["Aaa", "Aab", "Aac"], 1), ["1", "2", "3"], "fallback to numbers")


## Findings 6 + 7: the month grid of long weeks fits the page; the setup summary follows debounced edits.
func test_panel_summary_and_long_weeks() -> void:
	var cid := _campaign("Fix panel")
	var def := CampaignCalendar.defn(cid).duplicate(true)
	var host := Control.new()
	host.size = Vector2(UI.s(640), 1600)
	get_tree().root.add_child(host)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	host.add_child(panel)
	panel.size.x = UI.s(640)
	await frames(3)
	var y := int(CalendarDef.split(def, CampaignCalendar.now(cid))["year"])
	check(panel._summary.text.contains(str(CalendarDef.year_length(def, y))), "summary shows the year length: %s" % panel._summary.text)
	panel._edit_def(func(d: Dictionary) -> void: d["months"][0]["days"] = 50)
	panel._flush_def()
	await frames(3)
	var len_now := CalendarDef.year_length(CampaignCalendar.defn(cid), y)
	check(len_now != CalendarDef.year_length(def, y), "January edit changes the year length")
	check(panel._summary.text.contains(str(len_now)), "summary follows the debounced edit (%d): %s" % [len_now, panel._summary.text])
	# 20-day week: the page does not get wider than the host
	var wd: Array = []
	for i in 20:
		wd.append("Weekday%d" % (i + 1))
	var d2 := CampaignCalendar.defn(cid).duplicate(true)
	d2["weekdays"] = wd
	CampaignCalendar.set_definition(cid, d2)
	await frames(4)
	eq(panel._grid.columns, 20, "20 columns")
	check(panel.get_combined_minimum_size().x <= UI.s(640), "panel min width %.0f fits 640 logical px" % panel.get_combined_minimum_size().x)
	check(panel._grid_scroll.get_combined_minimum_size().y >= panel._grid.get_combined_minimum_size().y, "grid scroll is as tall as the grid")
	var head: Label = panel._weekday_row.get_child(9)
	check(not head.text.contains("…") and head.text.length() <= 4, "10th weekday header abbreviated: '%s'" % head.text)
	check(CalendarPanel.cell_width(7) >= 44.0 and CalendarPanel.cell_width(20) >= CalendarPanel.MIN_CELL_W, "cell widths")
	host.queue_free()
	await frames(2)


## Finding 4 (calendar side): WeatherFx hosted in a (player) Window stops animating while that Window is hidden.
func test_weather_fx_hidden_window() -> void:
	var win := Window.new()
	win.size = Vector2i(320, 200)
	get_tree().root.add_child(win)
	var fx := WeatherFx.new()
	win.add_child(fx)
	fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(2)
	fx.set_effects({"rain": 0.8})
	await frames(1)
	check(fx.is_animating(), "WeatherFx animates in a visible window")
	win.hide()
	await frames(2)
	check(not fx.is_animating(), "WeatherFx stops while its window is hidden")
	win.show()
	await frames(2)
	check(fx.is_animating(), "WeatherFx resumes when the window is shown again")
	win.queue_free()
	await frames(2)


func test_i18n() -> void:
	# schema: the daylight map flag is part of Model.map().environment (default off)
	var env: Dictionary = Model.map()["environment"]
	check(env.has(CampaignCalendar.MAP_FLAG) and not bool(env[CampaignCalendar.MAP_FLAG]), "Model.map().environment.daylight defaults to false")
	check(not CampaignCalendar.uses_daylight(Model.map()), "new maps do not follow the calendar")
	var de: Dictionary = (load("res://calendar/i18n_de.gd") as GDScript).get("DATA")
	for k in ["Before the campaign", "Evolved from your setting", "Set at %s", "Session"]:
		check(de.has(k), "German catalog has '%s'" % k)
	for k: String in de:
		if de.has(str(de[k])) and str(de[k]) != k:
			check(false, "German value '%s' is itself a key" % de[k])
