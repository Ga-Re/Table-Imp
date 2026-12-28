class_name CalendarDef
extends RefCounted
## Date arithmetic on a calendar definition (plain Dictionary, stored in the campaign's calendar.json).
##
## Time is ONE integer: minutes since year 1, month 1, day 1, 00:00 (negative = earlier). Days have 24 hours of
## 60 minutes. A definition:
##   {template, months: [{name, days, leap_days, season}], weekdays: [names], epoch_weekday,
##    leap: {every, except_every, unless_every}, era, moons: [{name, period, offset}]}
## leap: a year y is a leap year when every > 0 and y % every == 0, except when except_every > 0 and
## y % except_every == 0, unless unless_every > 0 and y % unless_every == 0 (Gregorian: 4 / 100 / 400).
## In a leap year every month gains its leap_days. epoch_weekday = weekday index of year 1, day 1.
## Optional keys: counter (true = days are only counted: "Day 12"; months are invisible), week_restarts (every month
## starts with the first weekday, weekday names are left out of dates), date_format ("{d}", "{m}", "{y}", "{wd}").
## A month of a single day (a feast day) is written without the day number: "Midsummer 12".
## season of a month: "winter" | "spring" | "summer" | "autumn" (drives weather and day length).
##   eras: [{name, from (year), page}], before: years are counted anew from each era ("412 after the Fall", eras()); the
##   years before the first one count backwards. The stored date and the date fields keep the running year.
##   clock: "" = 24 hours | "12" | "names" | "both", watches: [{name, from (hour)}] = names of times of day ("third bell").
##   A moon can have a color (hex).
## Templates are generic / own content (no setting material): Gregorian-like, "Twelve months + festival",
## "Thirteen moons", a day counter and four seasons. Calendars of settings are FILES of the user (CalendarFiles).

const MIN_PER_DAY := 1440
const MIN_PER_HOUR := 60
const SEASONS := ["winter", "spring", "summer", "autumn"]
## English labels, translated at display (I18n.t).
const SEASON_LABELS := {"winter": "Winter", "spring": "Spring", "summer": "Summer", "autumn": "Autumn"}
const TEMPLATES := ["days", "gregorian", "seasons", "festival", "lunar"]
const TEMPLATE_LABELS := {"days": "Simple day counter (day 1, day 2 …)", "seasons": "Four seasons of 90 days (own)", "gregorian": "Gregorian-like (12 months, 7-day week)", "festival": "Twelve months + festival week (own)",
	"lunar": "Thirteen moons of 28 days (own)", "custom": "Custom"}
const MOON_PHASES := ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent"]
## Icon per phase; "full" = a filled disc (see CalendarUi.moon_icon).
const MOON_ICONS := ["circle", "moon", "eclipse", "eclipse", "full", "eclipse", "eclipse", "moon"]

# ================================================================ templates

## A fresh calendar definition. Month / weekday names are created in the active language (user data afterwards).
static func template(key: String) -> Dictionary:
	match key:
		"days":
			var months: Array = []
			for i in 12:
				months.append(month(I18n.t("Month %d") % (i + 1), 30, 0, SEASONS[(i / 3 + 1) % 4]))
			return {"template": "days", "counter": true, "week_restarts": true, "months": months, "weekdays": _numbers(10),
				"epoch_weekday": 0, "leap": {"every": 0, "except_every": 0, "unless_every": 0}, "era": "",
				"moons": [moon(I18n.t("Moon"), 30.0, 0.0)]}
		"seasons":
			var months: Array = []
			for i in 4:
				var s: String = SEASONS[(i + 1) % 4]
				months.append(month(I18n.t(SEASON_LABELS[s]), 90, 0, s))
			return {"template": "seasons", "week_restarts": true, "date_format": I18n.t("Day {d} of {m}, year {y}"), "months": months,
				"weekdays": _numbers(10), "epoch_weekday": 0, "leap": {"every": 0, "except_every": 0, "unless_every": 0}, "era": "",
				"moons": [moon(I18n.t("Moon"), 30.0, 0.0)]}
		"festival":
			var names := ["Frostmonth", "Thawmonth", "Rainmonth", "Bloommonth", "Seedmonth", "Sunmonth",
				"Heatmonth", "Harvestmonth", "Vinemonth", "Fogmonth", "Galemonth", "Darkmonth"]
			var seasons := ["winter", "winter", "spring", "spring", "spring", "summer", "summer", "summer", "autumn", "autumn", "autumn", "winter"]
			var months: Array = []
			for i in names.size():
				months.append(month(I18n.t(names[i]), 30, 0, seasons[i]))
			months.append(month(I18n.t("Festival Week"), 5, 1, "winter"))
			return {"template": "festival", "months": months,
				"weekdays": [I18n.t("Dawnday"), I18n.t("Earthday"), I18n.t("Waterday"), I18n.t("Windday"), I18n.t("Fireday"), I18n.t("Starday")],
				"epoch_weekday": 0, "leap": {"every": 4, "except_every": 0, "unless_every": 0}, "era": "",
				"moons": [moon(I18n.t("Moon"), 30.0, 0.0)]}
		"lunar":
			var months: Array = []
			for i in 13:
				months.append(month(I18n.t("Moon %d") % (i + 1), 28, 0, SEASONS[int(floor(float(i) * 4.0 / 13.0 + 0.5)) % 4]))
			months.append(month(I18n.t("Year Day"), 1, 1, "winter"))
			return {"template": "lunar", "months": months,
				"weekdays": [I18n.t("First Day"), I18n.t("Second Day"), I18n.t("Third Day"), I18n.t("Fourth Day"), I18n.t("Fifth Day"), I18n.t("Sixth Day"), I18n.t("Rest Day")],
				"epoch_weekday": 0, "leap": {"every": 4, "except_every": 100, "unless_every": 400}, "era": "",
				"moons": [moon(I18n.t("Moon"), 28.0, 0.0)]}
		_:
			var names := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
			var days := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
			var seasons := ["winter", "winter", "spring", "spring", "spring", "summer", "summer", "summer", "autumn", "autumn", "autumn", "winter"]
			var months: Array = []
			for i in 12:
				months.append(month(I18n.t(names[i]), days[i], 1 if i == 1 else 0, seasons[i]))
			# proleptic Gregorian: 0001-01-01 is a Monday; the moon is aligned to the new moon of 2000-01-06 18:14 UTC
			var def := {"template": "gregorian", "months": months,
				"weekdays": [I18n.t("Monday"), I18n.t("Tuesday"), I18n.t("Wednesday"), I18n.t("Thursday"), I18n.t("Friday"), I18n.t("Saturday"), I18n.t("Sunday")],
				"epoch_weekday": 0, "leap": {"every": 4, "except_every": 100, "unless_every": 400}, "era": "", "moons": []}
			var nm := float(day_of(def, 2000, 1, 6)) + (18.0 * 60.0 + 14.0) / float(MIN_PER_DAY)
			def["moons"] = [moon(I18n.t("Moon"), 29.530589, -nm)]
			return def


static func _numbers(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(str(i + 1))
	return out


## Months typed as text, one per line or separated by commas / semicolons: "Frostmoon 30, Thawmoon 28". A number at
## the end is the length (default 30). The seasons are spread over the year, starting in winter; a month named like a
## season gets that season. [] when nothing usable was typed.
static func parse_months(text: String) -> Array:
	var rows: Array = []
	for p in text.replace("\n", ",").replace(";", ",").split(",", false):
		var t := p.strip_edges()
		if t.is_empty():
			continue
		var days := 30
		var last := t.get_slice(" ", t.get_slice_count(" ") - 1)
		if last.is_valid_int() and t != last:
			days = clampi(int(last), 1, 1000)
			t = t.left(t.length() - last.length()).strip_edges()
		rows.append([t, days])
	var out: Array = []
	for i in rows.size():
		var season: String = SEASONS[int(floor(float(i) * 4.0 / float(rows.size()) + 0.5)) % 4] if rows.size() != 4 else SEASONS[i]
		for s: String in SEASONS:
			if str(rows[i][0]).to_lower() in [s, I18n.t(SEASON_LABELS[s]).to_lower()]:
				season = s
		out.append(month(str(rows[i][0]), int(rows[i][1]), 0, season))
	return out


static func is_counter(def: Dictionary) -> bool:
	return bool(def.get("counter", false))


## First moment of a fresh campaign: first spring month of year 1, day 1, 08:00.
static func default_start(def: Dictionary) -> int:
	var m := 1
	var months: Array = def["months"]
	for i in months.size():
		if str(months[i]["season"]) == "spring" and month_length(def, 1, i + 1) > 0:
			m = i + 1
			break
	return to_minute(def, 1, m, 1, 8, 0)


static func month(name: String, days: int, leap_days: int = 0, season: String = "spring") -> Dictionary:
	return {"name": name, "days": days, "leap_days": leap_days, "season": season}


## period in days; offset shifts the cycle (phase = (day + offset) / period, 0 = new moon).
static func moon(name: String, period: float, offset: float = 0.0) -> Dictionary:
	return {"name": name, "period": period, "offset": offset}


## Repairs a definition loaded from disk (missing keys, zero-length months, empty week).
static func sanitize(def: Dictionary) -> Dictionary:
	var base := template(str(def.get("template", "gregorian")) if TEMPLATES.has(str(def.get("template", ""))) else "gregorian")
	Model.fill(def, base)
	var months: Array = []
	if def["months"] is Array:
		for m in def["months"]:
			if m is Dictionary:
				var mm: Dictionary = m
				Model.fill(mm, month("", 30, 0, "spring"))
				mm["days"] = clampi(Store.i(mm["days"], 30), 0, 1000)
				mm["leap_days"] = clampi(Store.i(mm["leap_days"]), 0, 100)
				if not SEASONS.has(str(mm["season"])):
					mm["season"] = "spring"
				months.append(mm)
	if months.is_empty() or _base_len(months) <= 0:
		months = (base["months"] as Array).duplicate(true)
	def["months"] = months
	var wd: Array = []
	if def["weekdays"] is Array:
		for w in def["weekdays"]:
			if not str(w).strip_edges().is_empty():
				wd.append(str(w).strip_edges())
	if wd.is_empty():
		wd = (base["weekdays"] as Array).duplicate()
	def["weekdays"] = wd
	def["epoch_weekday"] = posmod(Store.i(def["epoch_weekday"]), wd.size())
	var leap: Dictionary = def["leap"] if def["leap"] is Dictionary else {}
	Model.fill(leap, {"every": 0, "except_every": 0, "unless_every": 0})
	for k in ["every", "except_every", "unless_every"]:
		leap[k] = maxi(0, Store.i(leap[k]))
	def["leap"] = leap
	var moons: Array = []
	if def["moons"] is Array:
		for m in def["moons"]:
			if m is Dictionary:
				var mm: Dictionary = Model.fill(m, moon("", 28.0, 0.0))
				mm["period"] = maxf(0.5, Store.f(mm["period"], 28.0))
				mm["offset"] = Store.f(mm["offset"])
				moons.append(mm)
	def["moons"] = moons
	def["era"] = str(def["era"])
	return def

# ================================================================ years

static func _base_len(months: Array) -> int:
	var n := 0
	for m: Dictionary in months:
		n += Store.i(m["days"])
	return n


static func _leap_extra(def: Dictionary) -> int:
	var n := 0
	for m: Dictionary in def["months"]:
		n += Store.i(m.get("leap_days", 0))
	return n


static func is_leap(def: Dictionary, year: int) -> bool:
	var l: Dictionary = def["leap"]
	var every := Store.i(l.get("every", 0))
	if every <= 0 or _leap_extra(def) == 0 or posmod(year, every) != 0:
		return false
	var ex := Store.i(l.get("except_every", 0))
	if ex > 0 and posmod(year, ex) == 0:
		var un := Store.i(l.get("unless_every", 0))
		return un > 0 and posmod(year, un) == 0
	return true


static func year_length(def: Dictionary, year: int) -> int:
	return _base_len(def["months"]) + (_leap_extra(def) if is_leap(def, year) else 0)


static func month_length(def: Dictionary, year: int, month_no: int) -> int:
	var months: Array = def["months"]
	if month_no < 1 or month_no > months.size():
		return 0
	var m: Dictionary = months[month_no - 1]
	return Store.i(m["days"]) + (Store.i(m.get("leap_days", 0)) if is_leap(def, year) else 0)


## Number of multiples of k in [1, n] (floor semantics for n < 0 too).
static func _multiples(n: int, k: int) -> int:
	return floori(float(n) / float(k)) if k > 0 else 0


## Leap years in [1, y - 1] (negative for y < 1).
static func _leaps_before(def: Dictionary, year: int) -> int:
	if _leap_extra(def) == 0:
		return 0
	var l: Dictionary = def["leap"]
	var every := Store.i(l.get("every", 0))
	if every <= 0:
		return 0
	var ex := Store.i(l.get("except_every", 0))
	var un := Store.i(l.get("unless_every", 0))
	var n := year - 1
	var c := _multiples(n, every)
	if ex > 0:
		# years divisible by lcm(every, ex) are excepted, those also divisible by lcm(.., un) re-included
		var lcm_ex := _lcm(every, ex)
		c -= _multiples(n, lcm_ex)
		if un > 0:
			c += _multiples(n, _lcm(lcm_ex, un))
	return c


static func _lcm(a: int, b: int) -> int:
	var x := a
	var y := b
	while y != 0:
		var t := y
		y = x % y
		x = t
	return a / x * b


## Absolute day number (0 = year 1, month 1, day 1) of the first day of `year`.
static func year_start(def: Dictionary, year: int) -> int:
	return (year - 1) * _base_len(def["months"]) + _leaps_before(def, year) * _leap_extra(def)


## Absolute day number of a date. month_no / day are 1-based; out-of-range days roll over.
static func day_of(def: Dictionary, year: int, month_no: int, day: int) -> int:
	var d := year_start(def, year)
	var months: Array = def["months"]
	month_no = clampi(month_no, 1, maxi(1, months.size()))
	for i in range(1, month_no):
		d += month_length(def, year, i)
	return d + day - 1


## {year, month (1-based), day (1-based), day_of_year (0-based), weekday (index)} of an absolute day.
static func date_of(def: Dictionary, abs_day: int) -> Dictionary:
	var avg := float(_base_len(def["months"]))
	if _leap_extra(def) > 0 and Store.i((def["leap"] as Dictionary).get("every", 0)) > 0:
		avg += float(_leap_extra(def)) / float(Store.i(def["leap"]["every"]))
	var year := floori(float(abs_day) / maxf(1.0, avg)) + 1
	while year_start(def, year) > abs_day:
		year -= 1
	while year_start(def, year + 1) <= abs_day:
		year += 1
	var doy := abs_day - year_start(def, year)
	var rest := doy
	var months: Array = def["months"]
	var m := 1
	while m < months.size() and rest >= month_length(def, year, m):
		rest -= month_length(def, year, m)
		m += 1
	var wd := posmod(rest, maxi(1, (def["weekdays"] as Array).size())) if bool(def.get("week_restarts", false)) else weekday(def, abs_day)
	return {"year": year, "month": m, "day": rest + 1, "day_of_year": doy, "weekday": wd}


static func weekday(def: Dictionary, abs_day: int) -> int:
	if bool(def.get("week_restarts", false)):
		return int(date_of(def, abs_day)["weekday"])
	var n := (def["weekdays"] as Array).size()
	return posmod(abs_day + Store.i(def.get("epoch_weekday", 0)), maxi(1, n))


static func weekday_name(def: Dictionary, abs_day: int) -> String:
	var wd: Array = def["weekdays"]
	return str(wd[weekday(def, abs_day)]) if not wd.is_empty() else ""


## Short, still distinguishable weekday names of at most max_chars characters (month-view headers of long weeks):
## the longest prefix that fits if unique, else prefix + trailing number ("Weekday 10" → "W10"), else the position number.
static func weekday_abbrevs(names: Array, max_chars: int) -> Array:
	max_chars = maxi(1, max_chars)
	var clean: Array = []
	var fits := true
	for n: Variant in names:
		var s := str(n).strip_edges()
		clean.append(s)
		if s.length() > max_chars:
			fits = false
	if fits:
		return clean
	# longest prefix that fits (shorter prefixes can only collide more)
	var out: Array = []
	for s: String in clean:
		out.append(s.left(max_chars).strip_edges())
	if _unique(out):
		return out
	var re := RegEx.create_from_string("(\\d+)\\s*$")
	var parts: Array = []
	var dmax := 0
	for s: String in clean:
		var m := re.search(s)
		var digits := m.get_string(1) if m != null else ""
		var head := s.substr(0, s.length() - (m.get_string(0).length() if m != null else 0)).strip_edges()
		parts.append([head, digits])
		dmax = maxi(dmax, digits.length())
	var out2: Array = []
	for p: Array in parts:
		out2.append(str(p[0]).left(maxi(1, max_chars - dmax)) + str(p[1]))
	if _unique(out2):
		return out2
	var out3: Array = []
	for i in clean.size():
		out3.append(str(i + 1))
	return out3


static func _unique(arr: Array) -> bool:
	var seen := {}
	for s: Variant in arr:
		var k := str(s).to_lower()
		if k.is_empty() or seen.has(k):
			return false
		seen[k] = true
	return true


static func month_name(def: Dictionary, month_no: int) -> String:
	var months: Array = def["months"]
	return str(months[month_no - 1]["name"]) if month_no >= 1 and month_no <= months.size() else ""


static func season_of(def: Dictionary, abs_day: int) -> String:
	var d := date_of(def, abs_day)
	return str(def["months"][int(d["month"]) - 1]["season"])

# ================================================================ minutes

static func to_minute(def: Dictionary, year: int, month_no: int, day: int, hour: int = 0, minute: int = 0) -> int:
	return day_of(def, year, month_no, day) * MIN_PER_DAY + hour * MIN_PER_HOUR + minute


static func day_of_minute(t: int) -> int:
	return floori(float(t) / float(MIN_PER_DAY))


static func minute_of_day(t: int) -> int:
	return posmod(t, MIN_PER_DAY)


## Full breakdown of an absolute minute: date_of() + hour, minute.
static func split(def: Dictionary, t: int) -> Dictionary:
	var d := date_of(def, day_of_minute(t))
	var mod := minute_of_day(t)
	d["hour"] = mod / MIN_PER_HOUR
	d["minute"] = mod % MIN_PER_HOUR
	return d

# ================================================================ moons

## Phase of a moon on an absolute day (fractional days allowed): 0..1, 0 = new, 0.5 = full.
static func moon_phase(m: Dictionary, abs_day: float) -> float:
	var period := maxf(0.5, Store.f(m.get("period", 28.0), 28.0))
	return fposmod((abs_day + Store.f(m.get("offset", 0.0))) / period, 1.0)


## Index into MOON_PHASES (8 named phases).
static func moon_phase_index(phase: float) -> int:
	return int(floor(fposmod(phase, 1.0) * 8.0 + 0.5)) % 8


## Lit fraction 0..1.
static func moon_illumination(phase: float) -> float:
	return (1.0 - cos(TAU * phase)) * 0.5

# ================================================================ formatting

static func year_text(def: Dictionary, year: int) -> String:
	var list := eras(def)
	if not list.is_empty():
		for i in range(list.size() - 1, -1, -1):
			if year >= int(list[i]["from"]):
				return "%d %s" % [year - int(list[i]["from"]) + 1, list[i]["name"]]
		var before := str(def.get("before", "")).strip_edges()
		return "%d %s" % [int(list[0]["from"]) - year, before] if not before.is_empty() else str(year)
	var era := str(def.get("era", "")).strip_edges()
	return str(year) if era.is_empty() else "%d %s" % [year, era]


## The named eras in the order of time: [{name, from, page}].
static func eras(def: Dictionary) -> Array:
	var out: Array = []
	for e: Variant in (def["eras"] if def.get("eras") is Array else []):
		if e is Dictionary and not str((e as Dictionary).get("name", "")).strip_edges().is_empty():
			out.append({"name": str(e["name"]).strip_edges(), "from": Store.i(e.get("from", 1), 1), "page": str(e.get("page", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["from"]) < int(b["from"]))
	return out


## The name of the time of day ("" = none).
static func watch_text(def: Dictionary, t: int) -> String:
	var list: Array = (def["watches"] if def.get("watches") is Array else []).filter(func(w: Variant) -> bool:
		return w is Dictionary and not str((w as Dictionary).get("name", "")).strip_edges().is_empty())
	if list.is_empty():
		return ""
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.f(a.get("from")) < Store.f(b.get("from")))
	var hour := float(minute_of_day(t)) / 60.0
	var out := str(list[-1]["name"])         # before the first one the last of yesterday still counts
	for w: Dictionary in list:
		if Store.f(w.get("from")) <= hour + 0.0001:
			out = str(w["name"])
	return out.strip_edges()


## "08:30", or as the calendar writes times (def.clock).
static func time_text(t: int, def: Dictionary = {}) -> String:
	var mod := minute_of_day(t)
	var hours := "%02d:%02d" % [mod / MIN_PER_HOUR, mod % MIN_PER_HOUR]
	match str(def.get("clock", "")):
		"12":
			var h := (mod / MIN_PER_HOUR) % 12
			return "%d:%02d %s" % [12 if h == 0 else h, mod % MIN_PER_HOUR, I18n.t("am##clock") if mod < 720 else I18n.t("pm##clock")]
		"names":
			var name := watch_text(def, t)
			return name if not name.is_empty() else hours
		"both":
			var name := watch_text(def, t)
			return "%s (%s)" % [hours, name] if not name.is_empty() else hours
	return hours


## "Thursday, 10 March 1000" (German: "Donnerstag, 10. März 1000").
static func date_text(def: Dictionary, t: int) -> String:
	if is_counter(def):
		return _count_text(t)
	var d := split(def, t)
	if _is_feast(def, d):
		return month_title(def, int(d["year"]), int(d["month"]))
	var pattern := str(def.get("date_format", "")).strip_edges()
	if pattern.is_empty():
		pattern = I18n.t("{d} {m} {y}") if bool(def.get("week_restarts", false)) else I18n.t("{wd}, {d} {m} {y}")
	return pattern.format({"wd": weekday_name(def, day_of_minute(t)), "d": d["day"],
		"m": month_name(def, int(d["month"])), "y": year_text(def, int(d["year"]))})


## "10 Mar 1000" — Gregorian month names shortened to 3 letters, other calendars keep their names.
static func short_date_text(def: Dictionary, t: int) -> String:
	if is_counter(def):
		return _count_text(t)
	var d := split(def, t)
	if _is_feast(def, d):
		return month_title(def, int(d["year"]), int(d["month"]))
	var m := month_name(def, int(d["month"]))
	if str(def.get("template", "")) == "gregorian" and m.length() > 4:
		m = m.substr(0, 3)
	return I18n.t("{d} {m} {y}").format({"d": d["day"], "m": m, "y": year_text(def, int(d["year"]))})


## "Day 12" of a day counter (day 1 = the first day of the calendar).
static func _count_text(t: int) -> String:
	return I18n.t("Day %d") % (day_of_minute(t) + 1)


static func _is_feast(def: Dictionary, d: Dictionary) -> bool:
	return month_length(def, int(d["year"]), int(d["month"])) == 1


## "Thursday, 10 March 1000, 08:30"
static func datetime_text(def: Dictionary, t: int) -> String:
	return "%s, %s" % [date_text(def, t), time_text(t, def)]


## "March 1000"
static func month_title(def: Dictionary, year: int, month_no: int) -> String:
	if is_counter(def):
		var first := day_of(def, year, month_no, 1) + 1
		return I18n.t("Days %d – %d") % [first, first + month_length(def, year, month_no) - 1]
	return "%s %s" % [month_name(def, month_no), year_text(def, year)]


## Human duration: "2 days 3 h 15 min".
static func duration_text(minutes: int) -> String:
	var neg := minutes < 0
	minutes = absi(minutes)
	var parts: Array = []
	var d := minutes / MIN_PER_DAY
	var h := (minutes % MIN_PER_DAY) / MIN_PER_HOUR
	var m := minutes % MIN_PER_HOUR
	if d > 0:
		parts.append((I18n.t("%d day") if d == 1 else I18n.t("%d days")) % d)
	if h > 0:
		parts.append(I18n.t("%d h") % h)
	if m > 0 or parts.is_empty():
		parts.append(I18n.t("%d min") % m)
	return ("−" if neg else "") + " ".join(parts)
