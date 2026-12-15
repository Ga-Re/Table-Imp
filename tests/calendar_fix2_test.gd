extends Node
## Wave 7 calendar-fix round 2: regression tests for review findings R2-1 … R2-5 (docs/reports/wave7-calendar-fix.md).
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/calendar_fix2_test.gd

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
	test_month_maps()
	test_remove_month_keeps_dates()
	test_back_to_generated_two_overrides()
	test_override_not_retroactive()
	test_anchor_restores_clamped_dates()
	await test_panel_remove_month_and_anchor()
	await test_panel_weather_pick_follows()
	print("calendar fix2 tests done, failures: ", failures)


func _campaign(name: String, seed: int = 4242) -> String:
	var c := Campaigns.create_campaign(name)
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	var st := CampaignCalendar.new_state()
	st["weather_seed"] = seed
	CampaignCalendar.set_state(cid, st)
	return cid


func _reset(cid: String, seed: int) -> void:
	var st := CampaignCalendar.new_state()
	st["weather_seed"] = seed
	CampaignCalendar.set_state(cid, st)


## [month, day, hour, minute] of minute t in the campaign's calendar.
func _mdhm(cid: String, t: int) -> Array:
	var d := CalendarDef.split(CampaignCalendar.defn(cid), t)
	return [int(d["year"]), int(d["month"]), int(d["day"]), int(d["hour"]), int(d["minute"])]


func _ev(cid: String, id: String) -> int:
	for ev: Dictionary in CampaignCalendar.events(cid):
		if str(ev["id"]) == id:
			return int(ev["minute"])
	return -1


func test_month_maps() -> void:
	eq(CampaignCalendar.removal_map(5, 2), [1, 2, 0, 3, 4], "removal map")
	eq(CampaignCalendar.insertion_map(3, 1), [1, 3, 4], "insertion map")
	eq(CampaignCalendar.insertion_map(3, 3), [1, 2, 3], "append map")
	# anchor months → current (March removed) → new (current month 2 removed = April of the anchor)
	eq(CampaignCalendar.compose_month_maps([1, 2, 0, 3, 4], CampaignCalendar.removal_map(4, 2), 4, 3), [1, 2, 0, 0, 3], "composed maps")
	eq(CampaignCalendar.compose_month_maps([1, 2, 3], [], 3, 2), [1, 2, 2], "[] = by number, clamped")
	# set_definition without a map infers it from the month names (only removals / only insertions)
	var greg := CalendarDef.template("gregorian")
	var no_mar := greg.duplicate(true)
	(no_mar["months"] as Array).remove_at(2)
	eq(CampaignCalendar.infer_month_map(greg, no_mar), CampaignCalendar.removal_map(12, 2), "inferred removal")
	var ins := greg.duplicate(true)
	(ins["months"] as Array).insert(5, CalendarDef.month("Midsummer", 5))
	eq(CampaignCalendar.infer_month_map(greg, ins), CampaignCalendar.insertion_map(12, 5), "inferred insertion")
	eq(CampaignCalendar.infer_month_map(greg, CalendarDef.template("festival")), [], "template switch: by number")
	var renamed := greg.duplicate(true)
	renamed["months"][2]["name"] = "Marz"
	eq(CampaignCalendar.infer_month_map(greg, renamed), [], "rename: by number")


## R2-1: deleting a month keeps every date in the other months on its month; dates inside go to the next month's 1st.
func test_remove_month_keeps_dates() -> void:
	var cid := _campaign("R2-1")
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 5, 10, 9, 0), "set", true)
	var ev := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 8, 20, 12, 0), "Harvest fair"))
	var ev_jan := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 1, 31, 0, 0), "Jan"))
	var ev_mar := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 3, 31, 18, 30), "In March"))
	CampaignCalendar.mark_session(cid, "s1", "start")
	CampaignCalendar.set_weather(cid, "fog", 0.8)
	var d := g.duplicate(true)
	d["template"] = "custom"
	(d["months"] as Array).remove_at(2)
	CampaignCalendar.set_definition(cid, d, CampaignCalendar.removal_map(12, 2))
	var nd := CampaignCalendar.defn(cid)
	eq(str(CalendarDef.month_name(nd, 3)), "April", "month 3 is April now")
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 4, 10, 9, 0], "now stays on 10 May (month 4 now)")
	eq(CalendarDef.datetime_text(nd, CampaignCalendar.now(cid)).contains("May"), true, "now text says May")
	eq(_mdhm(cid, _ev(cid, str(ev["id"]))), [1000, 7, 20, 12, 0], "event stays on 20 August")
	check(CalendarDef.date_text(nd, _ev(cid, str(ev["id"]))).contains("August"), "event text says August")
	eq(_mdhm(cid, _ev(cid, str(ev_jan["id"]))), [1000, 1, 31, 0, 0], "January event unchanged")
	eq(_mdhm(cid, _ev(cid, str(ev_mar["id"]))), [1000, 3, 1, 18, 30], "event in the removed March → 1 April, same time")
	eq(int(CampaignCalendar.session_stamps(cid)["s1"]["start"]), CampaignCalendar.now(cid), "session stamp stays on today")
	eq(CampaignCalendar.campaign_day(cid), 1, "campaign day unchanged")
	var w := CampaignCalendar.weather_state(cid)
	check(str(w["state"]) == "fog" and bool(w["forced"]), "GM fog stays on today: %s" % str(w))
	# the clock inside the removed month: 31 March → 1 April (not 30 April)
	_reset(cid, 7)
	g = CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 3, 31, 10, 0), "set", true)
	d = g.duplicate(true)
	(d["months"] as Array).remove_at(2)
	CampaignCalendar.set_definition(cid, d, CampaignCalendar.removal_map(12, 2))
	check(CampaignCalendar.now_text(cid).contains("1 April 1000"), "31 March → 1 April: %s" % CampaignCalendar.now_text(cid))
	# removing the last month: its dates go to the last day of the previous month
	_reset(cid, 7)
	g = CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 12, 15, 10, 0), "set", true)
	d = g.duplicate(true)
	(d["months"] as Array).remove_at(11)
	CampaignCalendar.set_definition(cid, d, CampaignCalendar.removal_map(12, 11))
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 11, 30, 10, 0], "15 December → 30 November when December is removed")
	# template switch without a map still keeps the month number (documented)
	CampaignCalendar.set_definition(cid, CalendarDef.template("gregorian"))
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 11, 30, 10, 0], "template switch keeps month number")
	# remap_minute with a map
	var greg := CalendarDef.template("gregorian")
	var no_feb := greg.duplicate(true)
	(no_feb["months"] as Array).remove_at(1)
	var t := CampaignCalendar.remap_minute(greg, no_feb, CalendarDef.to_minute(greg, 5, 6, 1, 0, 0), CampaignCalendar.removal_map(12, 1))
	check(CalendarDef.date_text(no_feb, t).contains("1 June 5"), "remap_minute with a map: %s" % CalendarDef.date_text(no_feb, t))


## R2-2: two overrides in consecutive steps, then "Back to generated" → the generated weather, not the older override.
func test_back_to_generated_two_overrides() -> void:
	var cid := _campaign("R2-2")
	var bad := 0
	for seed in range(1, 121):
		_reset(cid, seed)
		var g := CampaignCalendar.defn(cid)
		var t0 := CalendarDef.to_minute(g, 1000, 5, 10, 15, 55)
		CampaignCalendar.set_now(cid, t0, "set", true)
		var gen := CampaignCalendar.weather_state(cid, t0 + 10)
		CampaignCalendar.set_weather(cid, "fog", 0.7)
		CampaignCalendar.advance(cid, 10)
		CampaignCalendar.set_weather(cid, "rain", 0.7)
		CampaignCalendar.clear_weather_override(cid)
		var w := CampaignCalendar.weather_state(cid)
		if not CampaignCalendar.active_weather_override(cid).is_empty() or w != gen:
			bad += 1
			if bad <= 3:
				print("  seed %d: %s vs generated %s" % [seed, str(w), str(gen)])
	eq(bad, 0, "Back to generated after two overrides in consecutive steps gives the generated weather")
	# an earlier override that no longer drives the weather is kept (history)
	_reset(cid, 5)
	CampaignCalendar.set_weather(cid, "storm", 0.9)
	var key := str(CalendarWeather.step_of(CampaignCalendar.now(cid)))
	var guard := 0
	while not CampaignCalendar.active_weather_override(cid).is_empty() and guard < 200:
		CampaignCalendar.advance(cid, 240)
		guard += 1
	check(guard < 200, "the storm front ends at some point")
	CampaignCalendar.set_weather(cid, "fog", 0.5)
	CampaignCalendar.clear_weather_override(cid)
	check((CampaignCalendar.get_state(cid)["weather_overrides"] as Dictionary).has(key), "old override that no longer drives the weather stays")


## R2-3: an override set late in a step does not change the weather of the minutes before it was set.
func test_override_not_retroactive() -> void:
	var cid := _campaign("R2-3")
	var changed := 0
	var not_storm := 0
	var noon_changed := 0
	for seed in range(1, 201):
		_reset(cid, seed)
		var g := CampaignCalendar.defn(cid)
		var t1 := CalendarDef.to_minute(g, 1000, 5, 10, 15, 55)
		CampaignCalendar.set_now(cid, t1, "set", true)
		var before := CampaignCalendar.weather_state(cid, t1 - 200)
		var noon_before := CampaignCalendar.day_weather(cid, CalendarDef.day_of_minute(t1))
		CampaignCalendar.set_weather(cid, "storm", 0.9)
		if CampaignCalendar.weather_state(cid, t1 - 200) != before:
			changed += 1
		if CampaignCalendar.day_weather(cid, CalendarDef.day_of_minute(t1)) != noon_before:
			noon_changed += 1
		if str(CampaignCalendar.weather_state(cid)["state"]) != "storm" or str(CampaignCalendar.weather_state(cid, t1 + 100)["state"]) != "storm":
			not_storm += 1
		if not CampaignCalendar.active_weather_override(cid, t1 - 1).is_empty() and seed < 5:
			check(false, "seed %d: no override is active one minute before it was set" % seed)
	eq(changed, 0, "weather at 12:35 unchanged by a storm set at 15:55")
	eq(noon_changed, 0, "month grid (noon) unchanged by a storm set at 15:55")
	eq(not_storm, 0, "storm from 15:55 on")
	# pure function level
	var ctx := {"seed": 9, "climate": "temperate", "season_of_step": func(_s: int) -> String: return "spring", "overrides": {}}
	var n := 5000
	var gen := CalendarWeather.at(ctx, n * 240 + 30)
	ctx["overrides"] = {str(n): {"state": "snow", "intensity": 0.5, "start": n * 240 + 120}}
	eq(CalendarWeather.at(ctx, n * 240 + 30), gen, "at() before the start = generated")
	eq(str(CalendarWeather.at(ctx, n * 240 + 120)["state"]), "snow", "at() from the start = GM state")
	eq(str(CalendarWeather.chain_at(ctx, n * 240 + 119)["has_override"]), "false", "chain_at before the start has no override")


## R2-4: shrinking and restoring a month in one setup session gives every date back.
func test_anchor_restores_clamped_dates() -> void:
	var cid := _campaign("R2-4")
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 1, 25, 9, 0), "set", true)
	var ev := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 1, 28, 12, 0), "Deadline"))
	var ev_aug := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 8, 20, 12, 0), "Fair"))
	CampaignCalendar.mark_session(cid, "s1", "start")
	CampaignCalendar.set_weather(cid, "fog", 0.6)
	var anchor := CampaignCalendar.definition_anchor(cid)
	var d := CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 20
	CampaignCalendar.set_definition(cid, d, [], anchor)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 20, 9, 0], "clamped while January has 20 days")
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 26
	CampaignCalendar.set_definition(cid, d, [], anchor)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 25, 9, 0], "26 days: now back on 25 January")
	eq(_mdhm(cid, _ev(cid, str(ev["id"]))), [1000, 1, 26, 12, 0], "event clamped to 26 from its anchored 28")
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 31
	CampaignCalendar.set_definition(cid, d, [], anchor)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 25, 9, 0], "31 → 20 → 31: now back on 25 January")
	eq(_mdhm(cid, _ev(cid, str(ev["id"]))), [1000, 1, 28, 12, 0], "event back on 28 January")
	eq(_mdhm(cid, int(CampaignCalendar.session_stamps(cid)["s1"]["start"])), [1000, 1, 25, 9, 0], "stamp back")
	eq(CampaignCalendar.campaign_day(cid), 1, "campaign day 1")
	var w := CampaignCalendar.weather_state(cid)
	check(str(w["state"]) == "fog" and bool(w["forced"]), "GM fog back on 25 January: %s" % str(w))
	# shrink, remove March, restore: composed month maps
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 20
	CampaignCalendar.set_definition(cid, d, [], anchor)
	d = CampaignCalendar.defn(cid).duplicate(true)
	(d["months"] as Array).remove_at(2)
	CampaignCalendar.set_definition(cid, d, CampaignCalendar.removal_map(12, 2), anchor)
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 31
	CampaignCalendar.set_definition(cid, d, [], anchor)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 25, 9, 0], "after shrink + remove March + restore: 25 January")
	check(CalendarDef.date_text(CampaignCalendar.defn(cid), _ev(cid, str(ev_aug["id"]))).contains("20 August"), "August event still 20 August")
	# a stale anchor (time moved in between) is re-taken: no jump back to old values
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 20
	CampaignCalendar.set_definition(cid, d, [], anchor)
	CampaignCalendar.advance(cid, 60)
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 31
	CampaignCalendar.set_definition(cid, d, [], anchor)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 20, 10, 0], "time advanced in between: anchor re-taken, the advance is kept")
	# without an anchor the old one-shot semantics stay (API callers outside the setup)
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 10
	CampaignCalendar.set_definition(cid, d)
	d = CampaignCalendar.defn(cid).duplicate(true)
	d["months"][0]["days"] = 31
	CampaignCalendar.set_definition(cid, d)
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 10, 10, 0], "no anchor: one-shot clamp")


func _panel(cid: String) -> Array:
	var host := Control.new()
	host.size = Vector2(UI.s(720), 1600)
	get_tree().root.add_child(host)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	host.add_child(panel)
	panel.size.x = UI.s(720)
	return [host, panel]


## R2-1 + R2-4 through the panel: trash button path, spin-box edits with pauses, fold close ends the session.
func test_panel_remove_month_and_anchor() -> void:
	var cid := _campaign("R2 panel")
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 1, 25, 9, 0), "set", true)
	var ev := CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 3, 12, 12, 0), "In March"))
	var hp := _panel(cid)
	var host: Control = hp[0]
	var panel: CalendarPanel = hp[1]
	await frames(3)
	eq(CalendarPanel.dated_in_month(cid, 3), 1, "one dated entry in March")
	var txt := panel.remove_month_text(2)
	check(txt.contains("March") and txt.contains("April") and txt.contains("1 "), "confirmation names March, April and the count: %s" % txt)
	check(not panel.remove_month_text(4).contains("April"), "May without dated entries: no move sentence")
	# spin box down with a pause (flush), up again
	panel._edit_def(func(d: Dictionary) -> void: d["months"][0]["days"] = 20)
	panel._flush_def()
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 20, 9, 0], "panel: clamped to 20")
	panel._edit_def(func(d: Dictionary) -> void: d["months"][0]["days"] = 31)
	panel._flush_def()
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 25, 9, 0], "panel: restored to 25 January")
	# remove March through the panel (the trash button's confirmed action)
	panel._remove_month(2)
	await frames(3)
	eq(_mdhm(cid, _ev(cid, str(ev["id"]))), [1000, 3, 1, 12, 0], "panel: March event → 1 April")
	eq(_mdhm(cid, CampaignCalendar.now(cid)), [1000, 1, 25, 9, 0], "panel: now unchanged by removing March")
	eq((CampaignCalendar.defn(cid)["months"] as Array).size(), 11, "11 months")
	# add month: appended, dates unchanged
	var before := _mdhm(cid, CampaignCalendar.now(cid))
	panel._structural(func(d: Dictionary) -> void: (d["months"] as Array).append(CalendarDef.month("Extra", 30)), CampaignCalendar.insertion_map(11, 11))
	eq(_mdhm(cid, CampaignCalendar.now(cid)), before, "add month keeps the date of now")
	eq(_mdhm(cid, _ev(cid, str(ev["id"]))), [1000, 3, 1, 12, 0], "add month keeps the event date")
	# closing the setup fold ends the session
	check(not panel._anchor.is_empty(), "edit session active")
	panel._on_setup_fold(false)
	check(panel._anchor.is_empty(), "fold closed: edit session ended")
	host.queue_free()
	await frames(2)


## R2-5: the "Weather now" picker follows the live weather.
func test_panel_weather_pick_follows() -> void:
	var cid := _campaign("R2-5", 31)
	var hp := _panel(cid)
	var host: Control = hp[0]
	var panel: CalendarPanel = hp[1]
	await frames(3)
	eq(str(UI.option_value(panel._weather_pick)), str(CampaignCalendar.weather_state(cid)["state"]), "picker = weather at build")
	CampaignCalendar.set_weather(cid, "storm", 0.9)
	await frames(2)
	eq(str(UI.option_value(panel._weather_pick)), "storm", "picker follows a set weather")
	CampaignCalendar.clear_weather_override(cid)
	await frames(2)
	eq(str(UI.option_value(panel._weather_pick)), str(CampaignCalendar.weather_state(cid)["state"]), "picker follows back-to-generated")
	# the weather evolves while time passes: picker matches every time
	var mism := 0
	for i in 30:
		CampaignCalendar.advance(cid, 240)
		await frames(1)
		if str(UI.option_value(panel._weather_pick)) != str(CampaignCalendar.weather_state(cid)["state"]):
			mism += 1
	eq(mism, 0, "picker matches the evolving weather")
	host.queue_free()
	await frames(2)
