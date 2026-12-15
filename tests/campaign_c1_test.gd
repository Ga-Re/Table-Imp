extends Node
## Campaigns rebuild, stage C1: tabs of the campaign / session page, wizard, calendars (day counter, seasons, own,
## files), modules.   tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_c1_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	for c in Campaigns.list_campaigns():
		Campaigns.delete_campaign(str(c["id"]))
	test_counter()
	test_seasons_and_own()
	test_files()
	test_switch()
	test_old_campaign_and_copy()
	await test_wizard()
	await test_pages()
	await test_play_modules()
	print("campaign_c1_test: %d failure(s)" % failures)

# ================================================================ calendars

func test_counter() -> void:
	var d := CalendarDef.template("days")
	eq(CalendarDef.datetime_text(d, CalendarDef.default_start(d)), "Day 1, 08:00", "counter: start")
	eq(CalendarDef.short_date_text(d, 400 * 1440), "Day 401", "counter: runs on over the hidden year")
	eq(CalendarDef.month_title(d, 1, 2), "Days 31 – 60", "counter: title of a page")
	eq(CalendarDef.season_of(d, 0), "spring", "counter: starts in spring")
	var clean := CalendarDef.sanitize(JSON.parse_string(JSON.stringify(d)))
	check(CalendarDef.is_counter(clean), "counter: survives saving")
	var f := CalendarUi.date_fields(d, 5 * 1440 + 90)
	eq((f["value"] as Callable).call(), 5 * 1440 + 90, "counter: day field gives the same moment back")
	(f["control"] as Control).free()


func test_seasons_and_own() -> void:
	var s := CalendarDef.template("seasons")
	eq(CalendarDef.date_text(s, 0), "Day 1 of Spring, year 1", "seasons: first day of spring")
	eq(CalendarDef.date_text(s, 359 * 1440), "Day 90 of Winter, year 1", "seasons: last day")
	var o := CampaignWizard.own_definition("Frost 31; Thaw\nBloom 28", "A, B ,C", "AE")
	eq((o["months"] as Array).map(func(m: Dictionary) -> Array: return [m["name"], int(m["days"])]), [["Frost", 31], ["Thaw", 30], ["Bloom", 28]], "own: months")
	eq([o["weekdays"], o["era"]], [["A", "B", "C"], "AE"], "own: week and era")
	eq(CampaignWizard.own_definition(" ,\n", "A", ""), {}, "own: no month → not usable")
	eq(CalendarDef.parse_months("Summer 10, Winter 10").map(func(m: Dictionary) -> String: return m["season"]), ["summer", "winter"], "own: month named like a season")
	# round trip of every day over leap years with weeks that restart
	var h: Dictionary = CalendarFiles.read("res://tests/fixtures/calendars/sample_calendar.json")["def"]
	for day in range(-800, 1600):
		var d := CalendarDef.date_of(h, day)
		if CalendarDef.day_of(h, int(d["year"]), int(d["month"]), int(d["day"])) != day or int(d["weekday"]) != (int(d["day"]) - 1) % 10:
			check(false, "week_restarts: day %d" % day)
			break


func test_files() -> void:
	var r := CalendarFiles.read("res://tests/fixtures/calendars/sample_calendar.json")
	check(not r.has("error"), "file: readable (%s)" % str(r.get("error", "")))
	var def: Dictionary = r["def"]
	eq(CalendarDef.datetime_text(def, int(r["start"])), "1 Frostmoon 1492 AV, 08:00", "file: proposed start")
	eq([CalendarDef.year_length(def, 1491), CalendarDef.year_length(def, 1492)], [365, 366], "file: leap year")
	eq(CalendarDef.date_text(def, CalendarDef.to_minute(def, 1492, 11, 1)), "Fairday 1492 AV", "file: feast day without a number")
	var moon: Dictionary = def["moons"][0]
	check(absf(CalendarDef.moon_phase(moon, CalendarDef.day_of(def, 1372, 1, 1)) - 0.5) < 0.001, "file: full moon at the start of 1372")
	I18n.setup("de")
	eq(str(CalendarFiles.read("res://tests/fixtures/calendars/sample_calendar.json")["def"]["months"][17]["name"]), "Dunkelmond", "file: names in the language of the app")
	I18n.setup("en")
	var imported := CalendarFiles.import_file("res://tests/fixtures/calendars/sample_calendar.json")
	check(imported.has("id"), "file: import")
	check(CalendarFiles.choices().any(func(c: Array) -> bool: return c[1] == "file:" + str(imported["id"])), "file: can be chosen afterwards")
	# broken files are refused with a text
	var tmp := App.cache_dir("c1_test")
	for bad: Array in [["a.json", "{"], ["b.json", "{\"x\": 1}"], ["c.json", "{\"dmc_calendar\": 1, \"calendar\": {\"months\": []}}"], ["d.json", "{\"dmc_calendar\": 9, \"calendar\": {\"months\": [{\"days\": 3}]}}"],
			["e.json", "{\"dmc_calendar\": 1, \"calendar\": {\"months\": [1, {\"name\": \"X\", \"days\": \"12\"}], \"weekdays\": 5, \"leap\": 1, \"moons\": \"no\"}}"]]:
		Store.write_text(tmp.path_join(bad[0]), bad[1])
		var res := CalendarFiles.read(tmp.path_join(bad[0]))
		if bad[0] == "e.json":
			check(not res.has("error") and (res["def"]["months"] as Array).size() == 1, "file: odd values are repaired (%s)" % str(res.get("error", "")))
		else:
			check(not str(res.get("error", "")).is_empty(), "file: %s is refused" % bad[0])
	check(CalendarFiles.read(tmp.path_join("missing.json")).has("error"), "file: missing")


func test_switch() -> void:
	var c := Campaigns.create_campaign("Switch")
	var cid := str(c["id"])
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(CampaignCalendar.defn(cid), 1000, 3, 10, 8, 30), "set", true)
	CampaignCalendar.advance(cid, 3 * 1440)
	CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CampaignCalendar.now(cid) + 1440, "Fair"))
	CampaignCalendar.set_weather(cid, "rain", 0.5)
	CampaignCalendar.switch_calendar(cid, CalendarDef.template("days"))
	eq(CampaignCalendar.now_text(cid), "Day 4, 08:30", "switch to the counter: days since the start, not day 365000")
	eq(int((CampaignCalendar.events(cid)[0]["minute"])), 4 * 1440 + 510, "switch: events move along")
	eq(str(CampaignCalendar.weather_state(cid)["state"]), "rain", "switch: weather set by hand stays")
	CampaignCalendar.switch_calendar(cid, CalendarDef.template("gregorian"))
	eq(CampaignCalendar.campaign_day(cid), 4, "switch back: still day 4 of the campaign")
	check(CampaignCalendar.now_text(cid).contains("4 March 1,"), "switch back: from the first spring day (%s)" % CampaignCalendar.now_text(cid))
	CampaignCalendar.switch_calendar(cid, CalendarDef.template("festival"))
	check(CampaignCalendar.now_text(cid).contains("4 Rainmonth 1,"), "switch between calendars with months keeps the date (%s)" % CampaignCalendar.now_text(cid))
	var fresh := str(Campaigns.create_campaign("Fresh")["id"])
	var r := CalendarFiles.read("res://tests/fixtures/calendars/sample_calendar.json")
	CampaignCalendar.switch_calendar(fresh, r["def"], r["start"])
	eq(CampaignCalendar.now_text(fresh), "1 Frostmoon 1492 AV, 08:00", "switch: a fresh campaign takes the start of the file")


## Campaigns saved before the rebuild have neither pitch nor settings.
func test_old_campaign_and_copy() -> void:
	var c := Campaigns.create_campaign("Old")
	var cid := str(c["id"])
	c.erase("pitch")
	c.erase("settings")
	Campaigns.save_campaign(c)
	Campaigns.reload()
	c = Campaigns.get_campaign(cid)
	eq([c["pitch"], c["settings"]], ["", {"modules": {}}], "old campaign: gets the defaults")
	for m: Array in CampaignSettings.MODULES:
		check(CampaignSettings.module_on(cid, str(m[0])), "old campaign: %s is on" % m[0])
	CampaignCalendar.switch_calendar(cid, CalendarDef.template("days"))
	CampaignSettings.set_module(c, "audio", false)
	Campaigns.save_campaign(c)
	var copy := str(CampaignOps.duplicate_campaign(c)["id"])
	eq(CampaignCalendar.now_text(copy), "Day 1, 08:00", "copy: keeps the calendar")
	check(not CampaignSettings.module_on(copy, "audio"), "copy: keeps the modules")
	CampaignCalendar.advance(copy, 1440)
	eq(CampaignCalendar.now_text(cid), "Day 1, 08:00", "copy: has a calendar of its own")

# ================================================================ wizard

func test_wizard() -> void:
	var result: Array = []
	var w := CampaignWizard.open(self, func(o: Dictionary) -> void: result.append(o))
	await frames()
	check(w._next.disabled and w._create.disabled, "wizard: nothing without a name")
	w.go(2)
	eq(w.step(), 0, "wizard: later steps need the name")
	w._name.text = "  Crown "
	w._name.text_changed.emit(w._name.text)
	w._pitch.text = "A lost crown."
	check(not w._create.disabled, "wizard: can be created after the first step")
	w.go(1)
	UI.option_select(w._cal, CampaignWizard.OWN)
	w._calendar_changed()
	w._own_months.text = ""
	w._calendar_changed()
	check(w._create.disabled and not w._hint.text.is_empty(), "wizard: own calendar without months blocks with a reason")
	w._own_months.text = "Frost 20"
	w._own_months.text_changed.emit()
	w._own_timer.start()
	w.create()
	eq(result, [], "wizard: still blocked, the typed text is read first") if w._def.is_empty() else eq(result.size(), 1, "wizard: creates with the text typed just now")
	eq(str(result[0]["name"]), "Crown", "wizard: trimmed name")
	eq(str(result[0]["calendar"]["def"]["months"][0]["name"]), "Frost", "wizard: own month")
	await frames()
	check(not is_instance_valid(w), "wizard: closed")
	# full result
	w = CampaignWizard.open(self, func(o: Dictionary) -> void: result.append(o))
	await frames()
	w._name.text = "Days"
	w._name.text_changed.emit("Days")
	w.go(1)
	UI.option_select(w._cal, "days")
	w._calendar_changed()
	eq(w._start_text.text, "Day 1, 08:00", "wizard: shows the start")
	w.go(2)
	for k: String in ["audio", "weather"]:
		(w.find_child("Module_" + k, true, false) as CheckBox).button_pressed = false
	w.create()
	var c := CampaignOps.create_campaign(str(result[1]["name"]), result[1])
	var cid := str(c["id"])
	eq(CampaignCalendar.now_text(cid), "Day 1, 08:00", "wizard → campaign: calendar")
	eq(["audio", "weather", "calendar", "combat"].map(func(k: String) -> bool: return CampaignSettings.module_on(cid, k)), [false, false, true, true], "wizard → campaign: modules")
	Campaigns.reload()
	CampaignCalendar.reload_from_disk()
	eq(["audio", "weather"].map(func(k: String) -> bool: return CampaignSettings.module_on(cid, k)), [false, false], "wizard → campaign: saved on disk")

# ================================================================ pages

func test_pages() -> void:
	var view := CampaignView.new()
	view.size = Vector2(1200, 760)
	add_child(view)
	await frames()
	var c := view.create_campaign("Pages")
	var cid := str(c["id"])
	var p := view.detail_panel() as CampaignDetailPanel
	eq(p._tab_keys, ["overview", "sessions", "atlas", "party", "calendar", "notes", "settings"] as Array[String], "campaign: tabs, settings on the right")
	eq(p.current_tab_key(), "overview", "campaign: opens on the overview")
	p.show_tab("settings")
	(p.find_child("Module_notes", true, false) as CheckBox).button_pressed = false
	check(p._tabs.is_tab_hidden(p._tab_keys.find("notes")), "campaign: module off hides the tab")
	check(not p.show_tab("notes"), "campaign: a hidden tab cannot be opened")
	await frames()
	var disk: Dictionary = Store.read_json(Campaigns.campaign_dir(cid).path_join("campaign.json"), {})
	eq(disk["settings"]["modules"], {"notes": false}, "campaign: saved")
	(p.find_child("Module_calendar", true, false) as CheckBox).button_pressed = false
	check((p.find_child("Module_weather", true, false) as CheckBox).disabled, "campaign: no weather without a calendar")
	(p.find_child("Module_calendar", true, false) as CheckBox).button_pressed = true
	# narrow window: no tab disappears behind scroll arrows, the current one keeps its title
	view.size.x = 900
	await frames(4)
	var bar := p._tabs.get_tab_bar()
	check(not bar.get_offset_buttons_visible() and p._tabs.get_tab_title(p._tabs.current_tab) == "Settings" and p._tabs.get_tab_title(0) == "", "tabs: icons only when narrow")
	p.show_tab("overview")
	await frames()
	eq([p._tabs.get_tab_title(0), p._tabs.get_tab_title(6), p._tabs.get_tab_tooltip(6)], ["Overview", "", "Settings"], "tabs: the title moves with the current tab")
	view.size.x = 1400
	await frames(4)
	eq(p._tabs.get_tab_title(6), "Settings", "tabs: all titles when there is room")
	var s := view.new_session(cid)
	await frames()
	var sp := view.detail_panel() as SessionDetailPanel
	eq(sp._tab_keys, ["overview", "scenes", "prep", "recap", "notes"] as Array[String], "session: tabs")
	check(sp._tabs.is_tab_hidden(4), "session: the notes tab follows the module")
	sp.show_tab("prep")
	var s2 := view.new_session(cid)
	await frames()
	eq((view.detail_panel() as SessionDetailPanel).current_tab_key(), "prep", "session: the next session opens on the same tab")
	view.open({"campaign_id": cid, "tab": "calendar"})
	await frames()
	eq(view.detail_panel().current_tab_key(), "calendar", "open(): goes to a tab")
	view.create_scene(cid, str(s["id"]), "Cave")
	await frames()
	var sc := view.detail_panel() as SceneDetailPanel
	check(sc._tabs.is_tab_hidden(SceneDetailPanel.TAB_NOTES) and not sc._tabs.is_tab_hidden(SceneDetailPanel.TAB_MUSIC), "scene: tabs follow the modules")
	check(not s2.is_empty(), "second session exists")
	view.queue_free()
	await frames()


func test_play_modules() -> void:
	var c := Campaigns.create_campaign("Play")
	var cid := str(c["id"])
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Hall")
	var pv: Control = load("res://play/play_view.gd").new()
	pv.size = Vector2(1200, 760)
	add_child(pv)
	Play.start_scene(sc)
	await frames(5)
	var dock: TabContainer = pv.get("_dock")
	dock.current_tab = 3
	var music := AudioServer.get_bus_index(AudioBuses.MUSIC)
	check(not AudioServer.is_bus_mute(music), "play: music can be heard")
	for k: String in ["combat", "audio", "log", "calendar"]:
		CampaignSettings.set_module(c, k, false)
	Campaigns.save_campaign(c)
	await frames(5)
	eq(range(dock.get_tab_count()).filter(func(i: int) -> bool: return dock.is_tab_hidden(i)), [0, 3, 6], "play: tabs of switched-off modules are hidden")
	eq(dock.current_tab, 1, "play: the hidden tab gives way to “Scene”")
	check(not (pv.get("_calendar") as Control).visible, "play: no calendar in the top bar")
	check(AudioServer.is_bus_mute(music) and not AudioServer.is_bus_mute(0), "play: the scene is silent")
	pv.call("open", {"tab": "sound"})
	eq(dock.current_tab, 1, "play: a link to a hidden tab is ignored")
	for k: String in ["combat", "audio", "log", "calendar"]:
		CampaignSettings.set_module(c, k, true)
	Campaigns.save_campaign(c)
	await frames(5)
	eq(range(dock.get_tab_count()).filter(func(i: int) -> bool: return dock.is_tab_hidden(i)), [], "play: everything is back")
	check((pv.get("_calendar") as Control).visible and not AudioServer.is_bus_mute(music), "play: calendar and sound are back")
	CampaignSettings.set_module(c, "audio", false)
	Campaigns.save_campaign(c)
	await frames(2)
	Play.stop()
	await frames(2)
	check(not AudioServer.is_bus_mute(music), "play: the next campaign is not silent")
	pv.queue_free()
	await frames()
