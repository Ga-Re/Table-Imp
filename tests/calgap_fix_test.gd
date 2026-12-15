extends Node
## Wave 8 calgap-fix: regression tests for the review findings C1–C8 (docs/reports/fix-input/w8-calgap.md,
## report docs/reports/wave8-calgap-fix.md).
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/calgap_fix_test.gd

var failures := 0
var checks := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	test_c1_table_midnight_continuity()
	test_c5_latitude_midnight_continuity()
	test_c5_colour_blend()
	test_c6_fill_keeps_polar_twilight()
	test_c6_typed_polar_windows()
	test_c8_default_solstice()
	test_c2_performance()
	await test_c2_panel_preview_only_when_open()
	await test_c4_damaged_file()
	test_c7_language_switch()
	await test_c6_panel_polar_fields()
	await test_c3_play_link()
	# round 2 (R2-1 – R2-3)
	await test_r2_1_mode_keeps_climate_latitude()
	test_r2_2_adjacent_polar_rows()
	await test_r2_3_long_week_wraps()
	print("calgap-fix tests done: %d checks, failures: %d" % [checks, failures])


func _greg() -> Dictionary:
	return CalendarDef.template("gregorian")


func _sun(patch: Dictionary = {}) -> Dictionary:
	var s := CalendarSun.defaults()
	for k: Variant in patch:
		s[k] = patch[k]
	return CalendarSun.sanitize(s)


func _day(def: Dictionary, y: int, m: int, d: int) -> int:
	return CalendarDef.day_of(def, y, m, d)


func _campaign(name: String) -> String:
	_n += 1
	return str(Campaigns.create_campaign("%s %d" % [name, _n])["id"])


## Largest change of daylight / light intensity / ambient colour from 23:59 to 00:00 over a whole year
## (and the day where it happens).
func _midnight_steps(def: Dictionary, sun: Dictionary, climate: String, year: int) -> Dictionary:
	var ys := CalendarDef.year_start(def, year)
	var ylen := CalendarDef.year_length(def, year)
	var out := {"daylight": 0.0, "intensity": 0.0, "ambient": 0.0, "day": -1}
	for i in range(1, ylen + 1):
		var t := (ys + i) * CalendarDef.MIN_PER_DAY
		var a := CalendarSun.sample(def, sun, climate, t - 1)
		var b := CalendarSun.sample(def, sun, climate, t)
		var la := CampaignCalendar.light_from_daylight(float(a["daylight"]), str(a["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(a["minutes_from_noon"])))
		var lb := CampaignCalendar.light_from_daylight(float(b["daylight"]), str(b["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(b["minutes_from_noon"])))
		var dd := absf(float(a["daylight"]) - float(b["daylight"]))
		var di := absf(float(la["intensity"]) - float(lb["intensity"]))
		var ca: Color = la["ambient"]
		var cb: Color = lb["ambient"]
		var dc := maxf(maxf(absf(ca.r - cb.r), absf(ca.g - cb.g)), absf(ca.b - cb.b))
		if dd > float(out["daylight"]):
			out["daylight"] = dd
			out["day"] = ys + i
		out["intensity"] = maxf(float(out["intensity"]), di)
		out["ambient"] = maxf(float(out["ambient"]), dc)
	return out


## Largest daylight change between two neighbouring minutes over `days` days from abs_day.
func _max_minute_step(def: Dictionary, sun: Dictionary, climate: String, abs_day: int, days: int) -> float:
	var worst := 0.0
	var prev := float(CalendarSun.sample(def, sun, climate, abs_day * 1440)["daylight"])
	for m in range(1, days * 1440):
		var v := float(CalendarSun.sample(def, sun, climate, abs_day * 1440 + m)["daylight"])
		worst = maxf(worst, absf(v - prev))
		prev = v
	return worst

# ---------------------------------------------------------------- C1

func test_c1_table_midnight_continuity() -> void:
	var g := _greg()
	# 50° table with June = midnight sun (the reviewer's case: 1 July jumped 1.000 → 0.401)
	var base := _sun({"mode": "latitude", "latitude": 50.0})
	var rows := CalendarSun.table_from_latitude(g, base, "temperate", 2001)
	rows[5] = {"sunrise": 360, "sunset": 1080, "polar": "day"}
	var t50 := _sun({"mode": "table", "latitude": 50.0, "table": rows})
	var s := _midnight_steps(g, t50, "temperate", 2001)
	check(float(s["daylight"]) < 0.03, "C1: 50° table + midnight-sun June: midnight step %.3f < 0.03 (day %d)" % [s["daylight"], s["day"]])
	check(float(s["intensity"]) < 0.03, "C1: 50° table: intensity step at midnight %.3f < 0.03" % s["intensity"])
	check(_max_minute_step(g, t50, "temperate", _day(g, 2001, 6, 28), 5) < 0.03, "C1: no jump in any minute around the end of the midnight-sun month")
	# 68° table filled from the latitude (June + July midnight sun; reviewer: 1 August 1.000 → 0.421)
	var b68 := _sun({"mode": "latitude", "latitude": 68.0})
	var t68 := _sun({"mode": "table", "latitude": 68.0, "table": CalendarSun.table_from_latitude(g, b68, "", 2001)})
	var s68 := _midnight_steps(g, t68, "", 2001)
	check(float(s68["daylight"]) < 0.03 and float(s68["intensity"]) < 0.03, "C1: 68° filled table: midnight steps %.3f / %.3f < 0.03 (day %d)" % [s68["daylight"], s68["intensity"], s68["day"]])
	check(_max_minute_step(g, t68, "", _day(g, 2001, 7, 29), 5) < 0.03, "C1: 68° filled table: smooth around 1 August")
	# polar night row next to normal months + the year boundary (New Year inside the polar month)
	var rows2: Array = []
	for i in 12:
		rows2.append({"sunrise": 420, "sunset": 1020, "polar": ""})
	rows2[11] = {"sunrise": 360, "sunset": 1080, "polar": "night"}
	rows2[0] = {"sunrise": 360, "sunset": 1080, "polar": "night"}
	var tn := _sun({"mode": "table", "table": rows2})
	var sn := _midnight_steps(g, tn, "", 2001)
	check(float(sn["daylight"]) < 0.03, "C1: polar-night table: midnight step %.3f (day %d)" % [sn["daylight"], sn["day"]])
	check(_max_minute_step(g, tn, "", _day(g, 2001, 12, 30), 3) < 0.03, "C1: smooth across New Year")
	check(_max_minute_step(g, tn, "", _day(g, 2001, 2, 1), 2) < 0.03, "C1: smooth where the polar night ends")
	# the polar rows still hold their whole month
	check(str(CalendarSun.day(g, tn, "", _day(g, 2001, 12, 1))["polar"]) == "night" and str(CalendarSun.day(g, tn, "", _day(g, 2001, 1, 31))["polar"]) == "night", "C1: polar night holds from the 1st to the last day")
	check(float(CalendarSun.sample(g, t50, "", _day(g, 2001, 6, 30) * 1440 + 1439)["daylight"]) >= 0.999, "C1: midnight sun still bright on the last evening of June")

# ---------------------------------------------------------------- C5

func test_c5_latitude_midnight_continuity() -> void:
	var g := _greg()
	var cases := [
		["arctic default (68°)", _sun({}), "arctic"],
		["68° solar noon +300", _sun({"mode": "latitude", "latitude": 68.0, "noon_offset": 300}), ""],
		["50° tilt 60", _sun({"mode": "latitude", "latitude": 50.0, "tilt": 60.0}), ""],
		["68° equation of time", _sun({"mode": "latitude", "latitude": 68.0, "equation_of_time": true}), ""],
	]
	for c: Array in cases:
		var s := _midnight_steps(g, c[1], str(c[2]), 2001)
		check(float(s["daylight"]) < 0.01 and float(s["intensity"]) < 0.016, "C5: %s: midnight steps daylight %.4f / intensity %.4f (day %d)" % [c[0], s["daylight"], s["intensity"], s["day"]])
	# the worst case of the reviewer: 10 August at 68° — now as smooth as any other minute
	var arc := _sun({})
	check(_max_minute_step(g, arc, "arctic", _day(g, 2001, 8, 9), 3) < 0.02, "C5: 68° around 10 August: every minute < 2 %")
	# the year boundary in a custom leap calendar
	var d := CalendarDef.sanitize({"months": [{"name": "A", "days": 40, "leap_days": 1, "season": "winter"}, {"name": "B", "days": 40, "season": "summer"}],
		"weekdays": ["X", "Y", "Z"], "leap": {"every": 4}})
	var sl := _sun({"mode": "latitude", "latitude": 60.0})
	var worst := 0.0
	for y in range(1, 9):
		var t := CalendarDef.year_start(d, y + 1) * 1440
		worst = maxf(worst, absf(float(CalendarSun.sample(d, sl, "", t - 1)["daylight"]) - float(CalendarSun.sample(d, sl, "", t)["daylight"])))
	check(worst < 0.03, "C5: no step at New Year in a leap calendar (%.4f)" % worst)


func test_c5_colour_blend() -> void:
	var g := _greg()
	# white night at 62° on 21 June: dusk → dawn colour swap at solar midnight (reviewer: G 0.430 → 0.464)
	var s62 := _sun({"mode": "latitude", "latitude": 62.0})
	var t := _day(g, 2001, 6, 22) * 1440
	var a := CalendarSun.sample(g, s62, "", t - 1)
	var b := CalendarSun.sample(g, s62, "", t)
	var la := CampaignCalendar.light_from_daylight(float(a["daylight"]), str(a["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(a["minutes_from_noon"])))
	var lb := CampaignCalendar.light_from_daylight(float(b["daylight"]), str(b["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(b["minutes_from_noon"])))
	var ca: Color = la["ambient"]
	var cb: Color = lb["ambient"]
	check(absf(ca.g - cb.g) < 0.005 and absf(float(la["intensity"]) - float(lb["intensity"])) < 0.005, "C5: white night: no colour swap at solar midnight (G %.3f → %.3f)" % [ca.g, cb.g])
	check(is_equal_approx(CalendarSun.dusk_weight(-300.0), 0.0) and is_equal_approx(CalendarSun.dusk_weight(300.0), 1.0), "C5: dawn colour in the morning, dusk colour in the evening")
	check(is_equal_approx(CalendarSun.dusk_weight(720.0), 0.5) and is_equal_approx(CalendarSun.dusk_weight(-720.0), 0.5) and is_equal_approx(CalendarSun.dusk_weight(0.0), 0.5), "C5: blended at solar midnight and noon")
	# light_state uses the blend (ambient at 23:59 / 00:00 of a white night in a campaign)
	var cid := _campaign("White night")
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 62.0})
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	var def := CampaignCalendar.defn(cid)
	var tt := _day(def, 1, 6, 22) * 1440
	var l1: Color = CampaignCalendar.light_state(cid, tt - 1)["ambient"]
	var l2: Color = CampaignCalendar.light_state(cid, tt)["ambient"]
	check(absf(l1.g - l2.g) < 0.01 and absf(l1.r - l2.r) < 0.01, "C5: light_state ambient continuous at midnight (%s → %s)" % [l1, l2])

# ---------------------------------------------------------------- C6

func test_c6_fill_keeps_polar_twilight() -> void:
	var g := _greg()
	for lat: float in [70.0, 68.0]:
		var ls := _sun({"mode": "latitude", "latitude": lat})
		var ts := _sun({"mode": "table", "latitude": lat, "table": CalendarSun.table_from_latitude(g, ls, "", 2001)})
		# polar night, 21 December 12:00 (reviewer: latitude "Dawn · Twilight 10:39 – 14:46", table "Night · No daylight")
		var dec := _day(g, 2001, 12, 21)
		var lmid := CalendarSun.sample(g, ls, "", dec * 1440 + 720)
		var tmid := CalendarSun.sample(g, ts, "", dec * 1440 + 720)
		check(absf(float(lmid["daylight"]) - float(tmid["daylight"])) < 0.1 and float(tmid["daylight"]) > 0.05, "C6 %d°: filled table keeps the noon twilight of the polar night (latitude %.2f, table %.2f)" % [lat, lmid["daylight"], tmid["daylight"]])
		var ld := CalendarSun.day(g, ls, "", dec)
		var td := CalendarSun.day(g, ts, "", dec)
		if lat == 70.0:
			check(str(td["polar"]) == "night" and int(td["dawn"]) >= 0 and absi(int(td["dawn"]) - int(ld["dawn"])) <= 30 and absi(int(td["dusk"]) - int(ld["dusk"])) <= 30,
				"C6 70°: table polar night has twilight %s – %s (latitude %s – %s)" % [td["dawn"], td["dusk"], ld["dawn"], ld["dusk"]])
			check(CampaignCalendar.sun_detail_text(td).contains("Twilight"), "C6: the day text names the twilight, not 'No daylight at all'")
		# midnight sun: the dim midnight (reviewer: 31 July 23:59 rose 0.26–0.46 → 1.00)
		var jun := _day(g, 2001, 6, 15)
		var lnight := float(CalendarSun.sample(g, ls, "", jun * 1440)["daylight"])
		var tnight := float(CalendarSun.sample(g, ts, "", jun * 1440)["daylight"])
		check(absf(lnight - tnight) < 0.12, "C6 %d°: midnight light under the midnight sun: latitude %.2f, table %.2f" % [lat, lnight, tnight])
		# every hour of the year close to the latitude model
		var worst := 0.0
		var ys := CalendarDef.year_start(g, 2001)
		for dd in range(0, 365, 3):
			for h in range(0, 24, 2):
				var tt := (ys + dd) * 1440 + h * 60
				worst = maxf(worst, absf(float(CalendarSun.sample(g, ls, "", tt)["daylight"]) - float(CalendarSun.sample(g, ts, "", tt)["daylight"])))
		check(worst < 0.5, "C6 %d°: filled table follows the latitude (largest gap %.2f)" % [lat, worst])
	# old polar rows (no twilight keys) keep their meaning: dark all day / bright all night
	var old_night := CalendarSun.sanitize_row({"sunrise": 360, "sunset": 1080, "polar": "night"})
	check(not old_night.has("twilight_from") and not old_night.has("twilight"), "C6: old rows get no new keys")


func test_c6_typed_polar_windows() -> void:
	var g := _greg()
	var rows: Array = []
	for i in 12:
		rows.append({"sunrise": 480, "sunset": 960, "polar": ""})
	rows[11] = {"sunrise": 360, "sunset": 1080, "polar": "night", "twilight_from": 630, "twilight_to": 870}
	rows[5] = {"sunrise": 360, "sunset": 1080, "polar": "day", "twilight_from": 1350, "twilight_to": 90}
	var ts := _sun({"mode": "table", "table": rows})
	var dec := CalendarSun.day(g, ts, "", _day(g, 2001, 12, 15))
	check(str(dec["polar"]) == "night" and absi(int(dec["dawn"]) - 630) <= 2 and absi(int(dec["dusk"]) - 870) <= 2, "C6: typed polar-night twilight 10:30 – 14:30 (%s – %s)" % [dec["dawn"], dec["dusk"]])
	var noon := float(CalendarSun.sample(g, ts, "", _day(g, 2001, 12, 15) * 1440 + 750)["daylight"])
	check(noon > 0.1 and noon < 0.5, "C6: polar-night noon is twilight, not day (%.2f)" % noon)
	check(float(CalendarSun.sample(g, ts, "", _day(g, 2001, 12, 15) * 1440 + 480)["daylight"]) == 0.0, "C6: dark outside the twilight window")
	var j := _day(g, 2001, 6, 15)
	check(str(CalendarSun.day(g, ts, "", j)["polar"]) == "day", "C6: midnight sun with a dim window is still midnight sun")
	var mid := float(CalendarSun.sample(g, ts, "", j * 1440)["daylight"])
	check(mid > 0.5 and mid < 0.95, "C6: dimmer at midnight (%.2f)" % mid)
	check(float(CalendarSun.sample(g, ts, "", j * 1440 + 720)["daylight"]) == 1.0 and float(CalendarSun.sample(g, ts, "", j * 1440 + 1290)["daylight"]) == 1.0, "C6: full light outside the dim window")
	# sanitize drops a half window
	var half := CalendarSun.sanitize_row({"polar": "night", "twilight_from": 600})
	check(not half.has("twilight_from") and not half.has("twilight_to"), "C6: a window needs both ends")

# ---------------------------------------------------------------- C8

func test_c8_default_solstice() -> void:
	var g := _greg()
	var s := _sun({"mode": "latitude", "latitude": 50.0})  # solstice_day 0 = automatic, as the GM gets it
	var best := -1
	var best_len := -1.0
	var worst := -1
	var worst_len := 100.0
	var ys := _day(g, 2001, 1, 1)
	for i in 365:
		var l := float(CalendarSun.day(g, s, "", ys + i)["day_length"])
		if l > best_len:
			best_len = l
			best = i
		if l < worst_len:
			worst_len = l
			worst = i
	var bd := CalendarDef.date_of(g, ys + best)
	var wd := CalendarDef.date_of(g, ys + worst)
	check(int(bd["month"]) == 6 and absi(int(bd["day"]) - 21) <= 1, "C8: automatic longest day ≈ 21 June (got %d/%d)" % [bd["day"], bd["month"]])
	check(int(wd["month"]) == 12 and absi(int(wd["day"]) - 21) <= 1, "C8: automatic shortest day ≈ 21 December (got %d/%d)" % [wd["day"], wd["month"]])
	# equinoxes: the declination changes sign around 20–22 March and 20–23 September (a pure cosine year cannot
	# hit both of Earth's unequal halves exactly)
	var spring := -1
	var autumn := -1
	for i in range(1, 365):
		var d0 := CalendarSun.declination(g, s, ys + i - 1)
		var d1 := CalendarSun.declination(g, s, ys + i)
		if d0 < 0.0 and d1 >= 0.0:
			spring = i
		if d0 > 0.0 and d1 <= 0.0:
			autumn = i
	var sd := CalendarDef.date_of(g, ys + spring)
	var ad := CalendarDef.date_of(g, ys + autumn)
	check(int(sd["month"]) == 3 and int(sd["day"]) >= 20 and int(sd["day"]) <= 22, "C8: spring equinox %d/%d" % [sd["day"], sd["month"]])
	check(int(ad["month"]) == 9 and int(ad["day"]) >= 20 and int(ad["day"]) <= 23, "C8: autumn equinox %d/%d" % [ad["day"], ad["month"]])
	var mar20 := float(CalendarSun.day(g, s, "", _day(g, 2001, 3, 20))["day_length"])
	check(mar20 > 11.95 and mar20 < 12.25, "C8: 20 March has about 12 h (%.2f h)" % mar20)
	# a campaign with default settings (temperate climate) shows it in the preview
	var cid := _campaign("Default solstice")
	CampaignCalendar.get_state(cid)
	var ext := CampaignCalendar.year_sun_extremes(cid, 1)
	var ld := CalendarDef.date_of(CampaignCalendar.defn(cid), int(ext["longest_day"]))
	check(int(ld["month"]) == 6 and absi(int(ld["day"]) - 21) <= 1, "C8: campaign preview: longest day ≈ 21 June (%d/%d)" % [ld["day"], ld["month"]])

# ---------------------------------------------------------------- C2

func test_c2_performance() -> void:
	# Gregorian calendar, "Table per month" with an empty table (state right after switching modes)
	var cid := _campaign("Perf table")
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_sun(cid, {"mode": "table", "table": []})
	CalendarSun.clear_memo()
	CampaignCalendar.bus().sun_memo.clear()
	var t0 := Time.get_ticks_usec()
	CampaignCalendar.year_sun_extremes(cid, 1)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 80.0, "C2: year scan, empty table: %.1f ms < 80 (was 343)" % ms)
	# a sun edit (new settings → new memo key) + scan again
	t0 = Time.get_ticks_usec()
	CampaignCalendar.set_sun(cid, {"latitude": 55.0})
	CampaignCalendar.year_sun_extremes(cid, 1)
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 120.0, "C2: sun edit + year scan: %.1f ms < 120 (was 694)" % ms)
	# long calendar: 20 months × 30 days
	var cid2 := _campaign("Perf long")
	CampaignCalendar.get_state(cid2)
	var d := CampaignCalendar.defn(cid2).duplicate(true)
	var months: Array = []
	for i in 20:
		months.append(CalendarDef.month("M%d" % i, 30, 0, CalendarDef.SEASONS[(i / 5) % 4]))
	d["months"] = months
	CampaignCalendar.set_definition(cid2, d)
	CampaignCalendar.set_sun(cid2, {"mode": "table", "table": []})
	CalendarSun.clear_memo()
	t0 = Time.get_ticks_usec()
	CampaignCalendar.year_sun_extremes(cid2, 1)
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 150.0, "C2: 600-day year scan in table mode: %.1f ms < 150 (was 2070)" % ms)
	t0 = Time.get_ticks_usec()
	for i in 50:
		CampaignCalendar.light_state(cid2, CampaignCalendar.now(cid2) + i * 61)
	ms = (Time.get_ticks_usec() - t0) / 1000.0 / 50.0
	check(ms < 2.0, "C2: light_state in table mode %.2f ms per call < 2 (was 10)" % ms)
	# summer_peak is memoised per calendar definition
	var g := _greg()
	t0 = Time.get_ticks_usec()
	for i in 1000:
		CampaignCalendar.summer_peak(g)
	check(Time.get_ticks_usec() - t0 < 50000, "C2: 1000 × summer_peak < 50 ms (memoised)")


func test_c2_panel_preview_only_when_open() -> void:
	var cid := _campaign("Panel perf")
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_sun(cid, {"mode": "table", "table": []})
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	check(panel._sun_preview != null and panel._sun_preview.text.is_empty(), "C2: closed fold → no year scan for the preview")
	CalendarSun.clear_memo()
	CampaignCalendar.bus().sun_memo.clear()
	var t0 := Time.get_ticks_usec()
	panel._refresh()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 60.0, "C2: panel refresh (fold closed, cold memo) %.1f ms < 60 (was 91)" % ms)
	panel._on_sun_fold(true)
	check(panel._sun_preview.text.contains("Longest day"), "C2: opening the fold computes the preview: " + panel._sun_preview.text)
	t0 = Time.get_ticks_usec()
	panel.apply_sun({"latitude": 58.0})
	await frames(2)
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 250.0, "C2: sun edit + rebuild + preview in table mode %.1f ms < 250 (was 694)" % ms)
	panel.queue_free()
	await frames(1)

# ---------------------------------------------------------------- C4

func test_c4_damaged_file() -> void:
	var cid := _campaign("Damaged")
	var p := CampaignCalendar.path(cid)
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string("{ \"now\": 12, broken")
	f.close()
	CampaignCalendar.reload_from_disk()
	CampaignCalendar.weather_state(cid)
	var prob := CampaignCalendar.file_problem(cid)
	check(str(prob.get("state", "")) == "damaged" and bool(prob.get("safe", false)) and not str(prob.get("backup", "")).is_empty(), "C4: damaged file reported with its backup: %s" % str(prob))
	check(CampaignCalendar.bus().broken.has(cid), "C4: the failure is remembered per campaign")
	# no re-read per call: 200 reads take no parse time (the reviewer saw 274 warnings + 3× slower cells)
	var t0 := Time.get_ticks_usec()
	for i in 200:
		CampaignCalendar.read_state(cid)
	check(Time.get_ticks_usec() - t0 < 20000, "C4: 200 reads of a damaged calendar < 20 ms (no re-parse)")
	check(CalendarWidget.file_problem_text(cid).contains(str(prob["backup"])), "C4: widget / panel note names the backup")
	check(CalendarWidget.tooltip_text_for(cid).contains("damaged"), "C4: widget tooltip warns")
	# the panel shows the note
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	check(panel._problem_box.visible and panel._problem_box.get_child_count() == 1, "C4: panel shows the damaged-file note")
	# the first change becomes the new calendar file (the old content is in the backup)
	var before := CampaignCalendar.now(cid)
	var bpath := Store.corrupt_backup(p)
	CampaignCalendar.advance(cid, 600)
	var raw: Variant = Store.read_json(p)
	check(raw is Dictionary and int((raw as Dictionary).get("now", 0)) == before + 600, "C4: the GM's change is saved")
	check(raw is Dictionary and str((raw as Dictionary).get("recovered_from", "")) == str(prob["backup"]), "C4: the new file remembers the backup name")
	check(FileAccess.get_file_as_string(bpath).contains("broken"), "C4: backup still has the damaged content")
	CampaignCalendar.reload_from_disk()
	check(CampaignCalendar.now(cid) == before + 600, "C4: the change survives a restart")
	check(str(CampaignCalendar.file_problem(cid).get("state", "")) == "recovered", "C4: 'started anew' note after the restart")
	await frames(2)
	CampaignCalendar.dismiss_file_problem(cid)
	check(CampaignCalendar.file_problem(cid).is_empty(), "C4: note dismissed")
	panel.queue_free()
	await frames(1)
	# no copy possible: changes stay in memory, the file is never touched, the UI says so
	var cid2 := _campaign("Damaged no copy")
	var p2 := CampaignCalendar.path(cid2)
	f = FileAccess.open(p2, FileAccess.WRITE)
	f.store_string("{ nope")
	f.close()
	CampaignCalendar.reload_from_disk()
	CampaignCalendar.read_state(cid2)
	var b: Dictionary = CampaignCalendar.bus().broken[cid2]
	b["safe"] = false  # as if the backup could not be written (read-only disk)
	var seen := {"n": 0}
	var on_changed := func(id: String) -> void:
		if id == cid2:
			seen["n"] = int(seen["n"]) + 1
	CampaignCalendar.bus().changed.connect(on_changed)
	var n0 := CampaignCalendar.now(cid2)
	CampaignCalendar.advance(cid2, 60)
	CampaignCalendar.bus().changed.disconnect(on_changed)
	check(FileAccess.get_file_as_string(p2) == "{ nope", "C4: without a copy the damaged file is never overwritten")
	check(CampaignCalendar.now(cid2) == n0 + 60 and int(seen["n"]) >= 1, "C4: the change shows (in memory) and the page refreshes")
	check(CalendarWidget.file_problem_text(cid2).contains("NOT saved"), "C4: the note says changes are not saved")
	# repaired by hand → "Try again" reads it
	Store.write_json(p2, CampaignCalendar.new_state("gregorian", 7))
	check(CampaignCalendar.retry_load(cid2) and CampaignCalendar.file_problem(cid2).is_empty(), "C4: Try again reads the repaired file")

# ---------------------------------------------------------------- C7

func test_c7_language_switch() -> void:
	check(App.language_changed.is_connected(CampaignCalendar.bus().on_language_changed), "C7: the bus listens to App.language_changed")
	var lang := I18n.language
	I18n.setup("en")
	var cid := _campaign("Language")
	var v := CampaignCalendar.read_state(cid)
	check(str(v["def"]["months"][2]["name"]) == "March", "C7: virtual state built in English")
	I18n.setup("de")
	CampaignCalendar.bus().on_language_changed()  # what App.set_language emits
	CampaignCalendar.advance(cid, 10)
	var raw: Dictionary = Store.read_json(CampaignCalendar.path(cid))
	check(str(raw["def"]["months"][2]["name"]) == I18n.t("March") and I18n.t("March") != "March", "C7: calendar created after the switch has German month names (%s)" % raw["def"]["months"][2]["name"])
	I18n.setup(lang)
	# a real calendar is user data: it keeps its names
	CampaignCalendar.bus().on_language_changed()
	check(str(CampaignCalendar.defn(cid)["months"][2]["name"]) == str(raw["def"]["months"][2]["name"]), "C7: a saved calendar is not renamed by a later switch")

# ---------------------------------------------------------------- C6 panel

func _time_fields(panel: CalendarPanel) -> Array:
	var out: Array = []
	for e in panel._sun_box.find_children("*", "LineEdit", true, false):
		if is_equal_approx((e as LineEdit).custom_minimum_size.x, float(UI.s(76))):
			out.append(e)
	return out


func test_c6_panel_polar_fields() -> void:
	var cid := _campaign("Panel polar")
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_sun(cid, {"mode": "table", "latitude": 70.0})
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	# December follows the latitude (70°: polar night) → its time fields are the twilight window (placeholders)
	var edits := _time_fields(panel)
	check(edits.size() == 24, "C6 panel: two time fields per month (%d)" % edits.size())
	var dec_from: LineEdit = edits[22]
	check(dec_from.tooltip_text.contains("Polar night") and dec_from.placeholder_text.contains(":"), "C6 panel: polar-night row shows the twilight (placeholder %s)" % dec_from.placeholder_text)
	# March set to polar night by hand (the latitude has no polar night there): dark all day until a window is typed
	panel._edit_sun_row(2, "polar", "night")
	await frames(2)
	var row: Dictionary = CampaignCalendar.sun_settings(cid)["table"][2]
	check(str(row["polar"]) == "night" and not row.has("twilight_from"), "C6 panel: March polar night without twilight (%s)" % str(row))
	edits = _time_fields(panel)
	check((edits[4] as LineEdit).tooltip_text.contains("Polar night"), "C6 panel: March's fields now edit the twilight")
	# typing a twilight start fills the other end around noon
	panel._edit_sun_row(2, "twilight_from", "10:00", [edits[4], edits[5]])
	panel._flush_sun()
	row = CampaignCalendar.sun_settings(cid)["table"][2]
	check(int(row.get("twilight_from", -1)) == 600 and int(row.get("twilight_to", -1)) == 840, "C6 panel: typed twilight 10:00 → window until 14:00 (%s)" % str(row))
	check((edits[5] as LineEdit).text == "14:00", "C6 panel: the other field shows 14:00")
	# clearing the time: dark all day
	panel._edit_sun_row(2, "twilight_to", "")
	panel._flush_sun()
	row = CampaignCalendar.sun_settings(cid)["table"][2]
	check(not row.has("twilight_from"), "C6 panel: empty twilight → dark all day")
	# switching June (latitude: midnight sun) to midnight sun by hand takes the latitude's dim hours
	panel._edit_sun_row(5, "polar", "")
	await frames(2)
	panel._edit_sun_row(5, "polar", "day")
	await frames(2)
	var row5: Variant = CampaignCalendar.sun_settings(cid)["table"][5]
	check(row5 is Dictionary and str(row5["polar"]) == "day", "C6 panel: June set to midnight sun (%s)" % str(row5))
	var edits2 := _time_fields(panel)
	check(edits2.size() == 24 and (edits2[10] as LineEdit).tooltip_text.contains("Midnight sun"), "C6 panel: June's fields edit the dim hours around midnight")
	panel.queue_free()
	await frames(1)

# ---------------------------------------------------------------- C3

func _map_two_levels() -> Dictionary:
	var doc := Model.map("Link map", 1600, 1000)
	doc["environment"]["daylight"] = true
	MapLevels.migrate(doc)
	MapLevels.add(doc, "Cellar", {"outdoor": false})  # environment copied: time of day on, but no sky
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	return doc


func _layer_active(asset_id: String) -> bool:
	var i := Play.audio.find_layer(asset_id)
	return i >= 0 and Play.audio.layer(i).is_active()


func test_c3_play_link() -> void:
	await Library.wait_idle()
	var auto_was := PlaySky.auto_sounds()
	var follow_was := PlayLevels.follow()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	var link := CampaignCalendar.bus().play_link()
	check(link != null, "C3: the calendar bus has its Play link")
	check(link != null and not link.play_handles_live(), "C3: play/ has no own live handler yet → the link is active")
	var rain := Library.create_item("sound", "Link rain", {"category": "ambience", "tags": ["rain"]})
	var crickets := Library.create_item("sound", "Link crickets", {"category": "ambience", "tags": ["crickets", "night"]})
	var birds := Library.create_item("sound", "Link birdsong", {"category": "ambience", "tags": ["birds", "day"]})
	var doc := _map_two_levels()
	var cellar := str((doc["levels"] as Array)[1]["id"])
	var c := Campaigns.create_campaign("Link campaign")
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "S")
	s["status"] = "running"
	Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "Link map", {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Farm")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * 1440 + 12 * 60)
	CampaignCalendar.set_weather(cid, "rain", 0.8, -1)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, true)
	Play.start_scene(sc)
	await frames(4)
	check(_layer_active(str(rain["id"])), "C3 auto: rain plays outdoors at scene start (PlaySky)")
	check(CalendarWidget.tv_state(cid) == "on", "C3: widget knows the rain is on the TV")
	# down into the cellar: the weather is not heard there → the rain fades out
	PlayLevels.show(cellar)
	await frames(4)
	check(not _layer_active(str(rain["id"])), "C3 auto: indoor level → rain stops")
	check(CalendarWidget.tv_state(cid) == "indoors", "C3: widget: not on the TV indoors")
	check(CalendarWidget.tooltip_text_for(cid).contains("Not on the TV"), "C3: tooltip says why")
	# back up: rain again
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(4)
	check(_layer_active(str(rain["id"])), "C3 auto: back outdoors → rain plays again")
	# day → night with the same weather: night sounds come in (the weather key did not change)
	CampaignCalendar.set_weather(cid, "clear", 0.0, -1)
	await frames(3)
	var day_birds := _layer_active(str(birds["id"]))
	CampaignCalendar.set_now(cid, day * 1440 + 23 * 60)
	await frames(4)
	check(_layer_active(str(crickets["id"])), "C3 auto: night → night sounds added (crickets)")
	check(not day_birds or not _layer_active(str(birds["id"])), "C3 auto: day sounds that do not fit the night stop")
	# manual mode: indoors → "stop" offered, nothing removed by itself
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	CampaignCalendar.set_now(cid, (day + 1) * 1440 + 12 * 60)
	CampaignCalendar.set_weather(cid, "rain", 0.8, -1)
	await frames(3)
	Play.sky.offer_now()
	Play.sky.accept_offer()
	await frames(2)
	check(_layer_active(str(rain["id"])), "C3 manual: the GM added the rain")
	PlayLevels.show(cellar)
	await frames(4)
	check(_layer_active(str(rain["id"])), "C3 manual: indoors the rain is not removed by itself")
	check((Play.sky.current_offer.get("stale", []) as Array).has(str(rain["id"])), "C3 manual: indoors 'stop the weather sounds' is offered (%s)" % str(Play.sky.current_offer))
	Play.sky.accept_offer()
	await frames(2)
	check(not _layer_active(str(rain["id"])), "C3 manual: accepting stops the rain")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(4)
	var ids: Array = []
	for it in Play.sky.current_offer.get("items", []):
		ids.append(str((it as Dictionary).get("id", "")))
	check(ids.has(str(rain["id"])), "C3 manual: back outdoors the rain is offered again (%s)" % str(ids))
	Play.stop()
	await frames(2)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, auto_was)
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)

# ---------------------------------------------------------------- round 2: R2-1

## Leaving "From the climate" keeps the climate's latitude (arctic 68°): the midnight sun on 21 June stays.
func test_r2_1_mode_keeps_climate_latitude() -> void:
	var cid := _campaign("Arctic switch")
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_option(cid, "climate", "arctic")
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	var def := CampaignCalendar.defn(cid)
	var y := int(CalendarDef.split(def, CampaignCalendar.now(cid))["year"])
	var t := CalendarDef.to_minute(def, y, 6, 21, 0, 30)
	CampaignCalendar.set_now(cid, t)
	var jun := CalendarDef.day_of_minute(t)
	var dl_climate := float(CampaignCalendar.light_state(cid, t)["daylight"])
	check(str(CampaignCalendar.sun_times(cid, jun)["polar"]) == "day" and dl_climate > 0.5, "R2-1: arctic climate mode: midnight sun at 00:30 (%.2f)" % dl_climate)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	add_child(panel)
	await frames(2)
	# the reviewer's path: the mode picker → "Table per month" (table still empty)
	panel.apply_sun({"mode": "table"})
	await frames(2)
	var sun := CampaignCalendar.sun_settings(cid)
	check(is_equal_approx(float(sun["latitude"]), 68.0), "R2-1: table mode starts at the climate's 68° (%.1f)" % float(sun["latitude"]))
	var dl_table := float(CampaignCalendar.light_state(cid, t)["daylight"])
	check(str(CampaignCalendar.sun_times(cid, jun)["polar"]) == "day" and dl_table > 0.5, "R2-1: table mode keeps the midnight sun (daylight %.2f; reviewer: 0.00)" % dl_table)
	var spins := panel._sun_box.find_children("*", "SpinBox", true, false).filter(func(s: Node) -> bool: return (s as SpinBox).suffix == "°" and is_equal_approx((s as SpinBox).max_value, 90.0) and is_equal_approx((s as SpinBox).min_value, -90.0))
	check(spins.size() == 1 and is_equal_approx((spins[0] as SpinBox).value, 68.0), "R2-1: the latitude field shows 68°")
	# the table's placeholders / "Fill from latitude" give the 68° times: June is midnight sun
	var model := CalendarSun.table_from_latitude(def, sun, "arctic", y)
	check(str(model[5]["polar"]) == "day", "R2-1: Fill from latitude writes June as midnight sun")
	# → "Latitude": the same value, identical light to the climate model
	panel.apply_sun({"mode": "latitude"})
	await frames(2)
	check(is_equal_approx(float(CampaignCalendar.sun_settings(cid)["latitude"]), 68.0), "R2-1: latitude mode keeps 68°")
	var dl_lat := float(CampaignCalendar.light_state(cid, t)["daylight"])
	check(absf(dl_lat - dl_climate) < 0.001, "R2-1: latitude mode gives the climate mode's light (%.3f / %.3f)" % [dl_lat, dl_climate])
	panel.queue_free()
	await frames(1)
	# API level: straight to latitude, and a latitude given with the switch wins
	var cid2 := _campaign("Desert switch")
	CampaignCalendar.get_state(cid2)
	CampaignCalendar.set_option(cid2, "climate", "desert")
	CampaignCalendar.set_sun(cid2, {"mode": "latitude"})
	check(is_equal_approx(float(CampaignCalendar.sun_settings(cid2)["latitude"]), 30.0), "R2-1: desert → latitude mode at 30°")
	CampaignCalendar.set_sun(cid2, {"mode": "climate"})
	CampaignCalendar.set_sun(cid2, {"mode": "table", "latitude": 41.5})
	check(is_equal_approx(float(CampaignCalendar.sun_settings(cid2)["latitude"]), 41.5), "R2-1: an explicit latitude in the same patch wins")
	CampaignCalendar.set_sun(cid2, {"latitude": 44.0})
	CampaignCalendar.set_sun(cid2, {"mode": "latitude"})
	check(is_equal_approx(float(CampaignCalendar.sun_settings(cid2)["latitude"]), 44.0), "R2-1: table → latitude keeps the GM's own latitude")

# ---------------------------------------------------------------- round 2: R2-2

## Largest change per minute of daylight and light intensity (with the colour blend) from `t0 - span` to `t0 + span`.
func _minute_light_steps(def: Dictionary, sun: Dictionary, t0: int, span: int) -> Dictionary:
	var out := {"daylight": 0.0, "intensity": 0.0, "at": t0}
	var prev := {}
	for t in range(t0 - span, t0 + span + 1):
		var s := CalendarSun.sample(def, sun, "temperate", t)
		var l := CampaignCalendar.light_from_daylight(float(s["daylight"]), str(s["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(s["minutes_from_noon"])))
		var cur := {"daylight": float(s["daylight"]), "intensity": float(l["intensity"])}
		if not prev.is_empty():
			out["daylight"] = maxf(float(out["daylight"]), absf(cur["daylight"] - prev["daylight"]))
			var di := absf(cur["intensity"] - prev["intensity"])
			if di > float(out["intensity"]):
				out["intensity"] = di
				out["at"] = t
		prev = cur
	return out


## Two neighbouring polar table rows with different curves meet over a day, not within ~30 min after midnight.
func test_r2_2_adjacent_polar_rows() -> void:
	var g := _greg()
	var s68 := _sun({"mode": "latitude", "latitude": 68.0})
	var fill := CalendarSun.table_from_latitude(g, s68, "temperate", 2001)
	var typed := (fill as Array).duplicate(true)
	typed[5] = {"sunrise": 360, "sunset": 1080, "polar": "day"}  # GM: June midnight sun, times empty = bright all night
	var fantasy: Array = [{"polar": "day"}, null, null, null, null, null, null, null, null, null, null, {"polar": "night"}]
	var odd: Array = [{"sunrise": 600, "sunset": 600}, {"sunrise": 0, "sunset": 1439}, {"polar": "night", "twilight_from": 1380, "twilight_to": 60},
		{"polar": "day", "twilight_from": 600, "twilight_to": 840}, {"sunrise": 420, "sunset": 1020, "twilight": 720}]
	var alt: Array = []
	for i in 12:
		alt.append({"polar": "day" if i % 2 == 0 else "night"})
	var cases := [
		# [name, def, sun, year, month of the boundary (its 1st day 00:00)]
		["68° fill, June typed midnight sun → July (reviewer 0.041/min)", g, _sun({"mode": "table", "latitude": 68.0, "table": typed}), 2001, 7],
		["Dec polar night → Jan midnight sun across New Year (reviewer 0.294/min)", g, _sun({"mode": "table", "table": fantasy}), 2002, 1],
		["May dim window 23–01 → June bright all night", g, _sun({"mode": "table", "table": [null, null, null, null, {"polar": "day", "twilight_from": 1380, "twilight_to": 60}, {"polar": "day"}]}), 2001, 6],
		["May dim window 21–03 → June window 23:30–00:30", g, _sun({"mode": "table", "table": [null, null, null, null, {"polar": "day", "twilight_from": 1260, "twilight_to": 180}, {"polar": "day", "twilight_from": 1410, "twilight_to": 30}]}), 2001, 6],
		["March polar-night window → April midnight-sun window, twilight 360 (reviewer 0.061/min)", g, _sun({"mode": "table", "twilight": 360, "table": odd}), 2001, 4],
		["alternating midnight sun / polar night: 1 Feb", g, _sun({"mode": "table", "table": alt}), 2001, 2],
		["alternating midnight sun / polar night: 1 Aug", g, _sun({"mode": "table", "table": alt}), 2001, 8],
	]
	for c: Array in cases:
		var def: Dictionary = c[1]
		var t0 := CalendarDef.to_minute(def, int(c[3]), int(c[4]), 1, 0, 0)
		var st := _minute_light_steps(def, c[2], t0, 1440)
		check(float(st["intensity"]) < 0.03 and float(st["daylight"]) < 0.03, "R2-2: %s: every minute ±1 day: Δintensity %.3f, Δdaylight %.3f < 0.03 (at %s)" % [c[0], st["intensity"], st["daylight"], CalendarDef.time_text(int(st["at"]))])
	# the 0-day leap month (3 days every 3rd year) set to midnight sun right after a polar-night month (reviewer 0.443/min)
	var cz := CalendarDef.sanitize({"months": [CalendarDef.month("W", 30, 0, "winter"), CalendarDef.month("Zero", 0, 3, "spring"), CalendarDef.month("S", 30, 0, "summer"),
		CalendarDef.month("F", 31, 0, "autumn")], "weekdays": ["a", "b", "c"], "leap": {"every": 3}})
	var tz := _sun({"mode": "table", "table": [{"polar": "night"}, {"polar": "day"}, {"polar": "day"}, null]})
	var worst := 0.0
	var ys := CalendarDef.year_start(cz, 3)
	var prev := -1.0
	for t in range(ys * 1440, (ys + CalendarDef.year_length(cz, 3)) * 1440 + 1440):
		var s := CalendarSun.sample(cz, tz, "temperate", t)
		var l := CampaignCalendar.light_from_daylight(float(s["daylight"]), str(s["phase"]), 0.0, 1.0, CalendarSun.dusk_weight(float(s["minutes_from_noon"])))
		if prev >= 0.0:
			worst = maxf(worst, absf(float(l["intensity"]) - prev))
		prev = float(l["intensity"])
	check(worst < 0.03, "R2-2: 0-day leap month (midnight sun) after a polar night: every minute of leap year 3: Δintensity %.3f < 0.03" % worst)
	# the polar rows still hold every DAY of their month (day summaries), also next to another polar row
	var fs := _sun({"mode": "table", "table": fantasy})
	check(str(CalendarSun.day(g, fs, "", _day(g, 2001, 12, 31))["polar"]) == "night" and str(CalendarSun.day(g, fs, "", _day(g, 2002, 1, 1))["polar"]) == "day",
		"R2-2: 31 December is still polar night, 1 January midnight sun")
	check(float(CalendarSun.sample(g, fs, "", _day(g, 2001, 12, 31) * 1440 + 720)["daylight"]) <= 0.001 and float(CalendarSun.sample(g, fs, "", _day(g, 2002, 1, 1) * 1440 + 720)["daylight"]) >= 0.999,
		"R2-2: noon of the last / first day is fully polar")
	# two equal polar rows next to each other stay one flat stretch (no blend needed)
	var same := _sun({"mode": "table", "table": [null, null, null, null, {"polar": "day"}, {"polar": "day"}]})
	check(float(CalendarSun.sample(g, same, "", _day(g, 2001, 5, 31) * 1440 + 1439)["daylight"]) >= 0.999 and float(CalendarSun.sample(g, same, "", _day(g, 2001, 6, 1) * 1440)["daylight"]) >= 0.999,
		"R2-2: equal polar rows stay bright through their shared midnight")

# ---------------------------------------------------------------- round 2: R2-3

## A week too long for one row wraps over several rows: nothing scrolls sideways at the minimum window, every day and
## weekday stays reachable, and a hint explains the layout.
func test_r2_3_long_week_wraps() -> void:
	check(CalendarPanel.row_columns(7) == 7 and CalendarPanel.row_columns(20) == 20 and CalendarPanel.row_columns(21) == 21, "R2-3: weeks up to 21 days stay one row")
	check(CalendarPanel.row_columns(22) == 11 and CalendarPanel.row_columns(30) == 15 and CalendarPanel.row_columns(50) == 17 and CalendarPanel.row_columns(100) == 20, "R2-3: long weeks split evenly (22→11, 30→15, 50→17, 100→20)")
	for cols in [22, 30, 45, 64, 100]:
		var per := CalendarPanel.row_columns(cols)
		check(float(per) * (CalendarPanel.cell_width(per) + 4.0) - 4.0 <= CalendarPanel.GRID_MAX_W + 0.5, "R2-3: a %d-day week's row fits %.0f px" % [cols, CalendarPanel.GRID_MAX_W])
	var cid := _campaign("Long week")
	CampaignCalendar.get_state(cid)
	var d := CampaignCalendar.defn(cid).duplicate(true)
	var months: Array = []
	for i in 4:
		months.append(CalendarDef.month("Month%d" % (i + 1), 90, 0, ["spring", "summer", "autumn", "winter"][i]))
	d["months"] = months
	var wd: Array = []
	for i in 30:
		wd.append("D%d" % (i + 1))
	d["weekdays"] = wd
	CampaignCalendar.set_definition(cid, d)
	var host := Control.new()
	add_child(host)
	var panel := CalendarPanel.new()
	panel.setup(cid)
	host.add_child(panel)
	panel.size.x = UI.s(600)
	await frames(4)
	check(panel._grid.columns == 15 and panel._weekday_row.columns == 15, "R2-3: 30-day week → 15 columns (%d)" % panel._grid.columns)
	check(panel._weekday_row.get_child_count() == 30, "R2-3: all 30 weekday headers exist")
	var cells: Array = panel._grid.get_children().filter(func(x: Node) -> bool: return x is Button)
	check(cells.size() == 90, "R2-3: all 90 days of the month are cells (%d)" % cells.size())
	var gw := panel._grid.get_combined_minimum_size().x
	check(gw <= UI.s(CalendarPanel.GRID_MAX_W) + 1.0, "R2-3: grid min width %.0f fits %.0f (no sideways scrolling)" % [gw, UI.s(CalendarPanel.GRID_MAX_W)])
	check(panel.get_combined_minimum_size().x <= UI.s(600), "R2-3: panel min width %.0f fits 600 logical px" % panel.get_combined_minimum_size().x)
	check(panel._wrap_hint.visible and panel._wrap_hint.text.contains("30") and panel._wrap_hint.text.contains("2"), "R2-3: hint explains the wrapped week: %s" % panel._wrap_hint.text)
	# day 16 is weekday 16 → the first cell of the second row of its week (the column of header 16)
	var first := CalendarDef.day_of(CampaignCalendar.defn(cid), panel._view_year, panel._view_month, 1)
	var lead := CalendarDef.weekday(CampaignCalendar.defn(cid), first)
	var idx := -1
	var k := 0
	for ch in panel._grid.get_children():
		if ch is Button and ch == cells[0]:
			idx = k
			break
		k += 1
	check(idx >= 0 and idx % 15 == lead % 15, "R2-3: the 1st lies in the column of its weekday (%d / lead %d)" % [idx, lead])
	# a 7-day week keeps the classic single row without the hint
	var d7 := CampaignCalendar.defn(cid).duplicate(true)
	d7["weekdays"] = ["A", "B", "C", "D", "E", "F", "G"]
	CampaignCalendar.set_definition(cid, d7)
	await frames(3)
	check(panel._grid.columns == 7 and not panel._wrap_hint.visible, "R2-3: 7-day week: one row, no hint")
	host.queue_free()
	await frames(2)
