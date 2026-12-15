class_name CalendarSun
extends RefCounted
## Sun model of a campaign calendar (wave 8, calgap): sunrise, sunset, twilight and the sun's height for any minute,
## for any calendar (custom month and year lengths included). Pure static functions on plain dictionaries.
##
## Settings (calendar.json `sun`, see defaults()):
##   mode          "climate"  = latitude from the campaign climate (CLIMATE_LATITUDE; temperate = 50°),
##                 "latitude" = the latitude below,
##                 "table"    = sunrise / sunset per month by hand (`table`), smoothly interpolated between months
##   latitude      degrees, -90..90 (north or south: the months' seasons already say when summer is)
##   noon_offset   minutes the solar noon is shifted from 12:00 (time zones, "local time" of the world)
##   equation_of_time  true = solar noon also drifts over the year like on Earth (±16 min)
##   twilight      minutes from the first light to sunrise at the equinox; 0 = natural civil twilight (sun 6° below)
##   tilt          axial tilt in degrees (Earth 23.44; 0 = no seasons in the day length)
##   solstice_day  day of the year (1-based) with the longest day; 0 = automatic from the summer months
##   table         per month {sunrise, sunset (minutes of day), polar: "" | "day" (sun never sets) | "night" (never rises),
##                 twilight (optional, minutes; used while the twilight setting is 0 = natural; "Fill from latitude"
##                 writes the latitude's value), twilight_from / twilight_to (optional, minutes of day, -1 = none):
##                 polar night = first / last light around noon (none = dark all day); midnight sun = the hours around
##                 midnight in which the low sun dims the light (from before until after midnight; none = bright)}
##
## Latitude modes compute the sun's declination from the year fraction (cosine around the solstice day) and its
## altitude with the standard spherical formula; daylight is a ramp over the sun's altitude around the horizon, so
## polar day, polar night (with or without twilight at noon) and white nights come out by themselves. sample() uses
## the exact fraction of the year at that minute, so nothing steps at midnight (calgap-fix C5).
## The table mode ramps daylight over time around sunrise / sunset (twilight minutes, auto = row value or
## TABLE_TWILIGHT). Each month is a point {noon, length, twilight}; polar months get a "virtual" length (< 0 for polar
## night, > 1440 for midnight sun) so that the curve reaches them continuously, and the minute-exact interpolation
## between the points never jumps (calgap-fix C1, C6).

const MODES := ["climate", "latitude", "table"]
const MODE_LABELS := {"climate": "From the climate", "latitude": "Latitude", "table": "Table per month"}
const CLIMATE_LATITUDE := {"temperate": 50.0, "arctic": 68.0, "desert": 30.0, "tropical": 12.0, "coastal": 46.0, "mountain": 46.0}
## Apparent sunrise / sunset altitude (refraction + sun radius).
const HORIZON := -0.833
## Natural (civil) twilight ends when the sun is 6° below the horizon: half-width of the daylight ramp in degrees.
const CIVIL_HALF := 5.167
const EARTH_TILT := 23.44
const TABLE_TWILIGHT := 40
const POLAR := ["", "day", "night"]
## Largest twilight ramp of a table row (minutes).
const MAX_ROW_TWILIGHT := 720
## Seasonal lag: the longest day lies this fraction of a year before the middle of the summer months (Earth: summer
## Jun–Aug is centred on 16 July, the solstice is 21 June → 25.5 days of 365).
const SEASON_LAG := 25.5 / 365.0
## Days a polar row's point moves in from a boundary it shares with a DIFFERENT polar row (each side), so the two
## meet over a whole day (calgap-fix R2-2).
const POLAR_BLEND := 0.5

## Memo of pure, repeated computations (summer peak per calendar, table points per year): key -> value. Only a cache.
static var _memo: Dictionary = {}


static func _memo_get(key: String) -> Variant:
	return _memo.get(key)


static func _memo_put(key: String, value: Variant) -> void:
	if _memo.size() > 512:
		_memo.clear()
	_memo[key] = value


## Drop the memo (tests, measurements).
static func clear_memo() -> void:
	_memo.clear()


static func defaults() -> Dictionary:
	return {"mode": "climate", "latitude": 50.0, "noon_offset": 0, "equation_of_time": false, "twilight": 0,
		"tilt": EARTH_TILT, "solstice_day": 0, "table": []}


## Repairs settings loaded from disk (in place) and returns them.
static func sanitize(sun: Variant) -> Dictionary:
	var s: Dictionary = sun if sun is Dictionary else {}
	Model.fill(s, defaults())
	if not MODES.has(str(s["mode"])):
		s["mode"] = "climate"
	s["latitude"] = clampf(Store.f(s["latitude"], 50.0), -90.0, 90.0)
	s["noon_offset"] = clampi(Store.i(s["noon_offset"]), -720, 720)
	s["equation_of_time"] = bool(s["equation_of_time"])
	s["twilight"] = clampi(Store.i(s["twilight"]), 0, 360)
	s["tilt"] = clampf(Store.f(s["tilt"], EARTH_TILT), 0.0, 90.0)
	s["solstice_day"] = clampi(Store.i(s["solstice_day"]), 0, 100000)
	var rows: Array = []
	if s["table"] is Array:
		for r: Variant in s["table"]:
			rows.append(sanitize_row(r) if r is Dictionary else null)  # null = month follows the latitude model
	s["table"] = rows
	return s


static func sanitize_row(r: Variant) -> Dictionary:
	var d: Dictionary = (r as Dictionary).duplicate() if r is Dictionary else {}
	Model.fill(d, {"sunrise": 360, "sunset": 1080, "polar": ""})
	d["sunrise"] = clampi(Store.i(d["sunrise"], 360), 0, 1439)
	d["sunset"] = clampi(Store.i(d["sunset"], 1080), 0, 1439)
	if not POLAR.has(str(d["polar"])):
		d["polar"] = ""
	# optional keys (calgap-fix): only kept when present, so old rows stay byte-identical
	if d.has("twilight"):
		d["twilight"] = clampi(Store.i(d["twilight"]), 0, MAX_ROW_TWILIGHT)
	for k: String in ["twilight_from", "twilight_to"]:
		if d.has(k):
			d[k] = clampi(Store.i(d[k], -1), -1, 1439)
	if d.has("twilight_from") != d.has("twilight_to") or int(d.get("twilight_from", -1)) < 0 or int(d.get("twilight_to", -1)) < 0:
		d.erase("twilight_from")  # a window needs both ends
		d.erase("twilight_to")
	return d


## Latitude in degrees used by the latitude modes.
static func latitude(sun: Dictionary, climate: String) -> float:
	if str(sun.get("mode", "climate")) == "climate":
		return float(CLIMATE_LATITUDE.get(climate, 50.0))
	return clampf(Store.f(sun.get("latitude", 50.0), 50.0), -90.0, 90.0)


## Year fraction (0..1) of the longest day: solstice_day, else from the summer months (CampaignCalendar.summer_peak).
static func peak_fraction(def: Dictionary, sun: Dictionary, year: int) -> float:
	var sd := Store.i(sun.get("solstice_day", 0))
	if sd > 0:
		var ylen := float(maxi(1, CalendarDef.year_length(def, year)))
		return fposmod((float(mini(sd, int(ylen))) - 0.5) / ylen, 1.0)
	return CampaignCalendar.summer_peak(def)


## Year fraction (0..1) of an absolute day + its date; frac = fraction of the day (0.5 = the day's middle, the
## reported day values; sample() passes minute / 1440 so the sun moves on smoothly through midnight).
static func _year_pos(def: Dictionary, abs_day: int, frac: float = 0.5) -> Dictionary:
	var d := CalendarDef.date_of(def, abs_day)
	var ylen := float(maxi(1, CalendarDef.year_length(def, int(d["year"]))))
	d["ylen"] = ylen
	d["f"] = (float(d["day_of_year"]) + clampf(frac, 0.0, 1.0)) / ylen
	return d


## Solar declination (degrees) of an absolute day (at fraction frac of it): tilt · cos(2π (f − f_solstice)).
static func declination(def: Dictionary, sun: Dictionary, abs_day: int, frac: float = 0.5) -> float:
	var d := _year_pos(def, abs_day, frac)
	return Store.f(sun.get("tilt", EARTH_TILT), EARTH_TILT) * cos(TAU * (float(d["f"]) - peak_fraction(def, sun, int(d["year"]))))


## Earth's equation of time in minutes (sundial ahead of the clock), mapped onto this calendar's year by the
## distance to the solstice day (so it works for any year length).
static func equation_of_time(def: Dictionary, sun: Dictionary, abs_day: int, frac: float = 0.5) -> float:
	var d := _year_pos(def, abs_day, frac)
	var rel := fposmod(float(d["f"]) - peak_fraction(def, sun, int(d["year"])), 1.0)
	var n := 172.0 + rel * 365.2422
	var b := TAU * (n - 81.0) / 365.0
	return 9.87 * sin(2.0 * b) - 7.53 * cos(b) - 1.5 * sin(b)


## Minute of day (may lie outside 0..1439 for big offsets) of the solar noon of an absolute day.
static func noon_minute(def: Dictionary, sun: Dictionary, abs_day: int, frac: float = 0.5) -> float:
	var n := 720.0 + float(Store.i(sun.get("noon_offset", 0)))
	if bool(sun.get("equation_of_time", false)):
		n -= equation_of_time(def, sun, abs_day, frac)
	return n


## How much of the dusk colour (0 = dawn colour, 1 = dusk colour) the light has at `minutes_from_noon`: dawn before
## noon, dusk after it, blended over ±60 min around solar noon and solar midnight, so a white night or a polar-night
## twilight never swaps colours in one minute (calgap-fix C5).
static func dusk_weight(minutes_from_noon: float) -> float:
	var dm := _wrap(minutes_from_noon)
	if absf(dm) <= 60.0:
		return 0.5 + dm / 120.0
	if dm >= 660.0:
		return 1.0 - (dm - 660.0) / 120.0
	if dm <= -660.0:
		return (-660.0 - dm) / 120.0
	return 1.0 if dm > 0.0 else 0.0


## Half-width (degrees of altitude) of the daylight ramp around the horizon. twilight minutes are measured at the
## equinox (vertical speed of the sun at the horizon = 0.25°/min · cos φ); 0 = natural civil twilight.
static func ramp_half(sun: Dictionary, lat: float) -> float:
	var tw := Store.i(sun.get("twilight", 0))
	if tw <= 0:
		return CIVIL_HALF
	return maxf(0.25, float(tw) * 0.25 * cos(deg_to_rad(minf(absf(lat), 89.0))))


## Hour angle (degrees, 0..180) at which the sun has altitude `alt` on a day with declination `dec`;
## -1 = never that low (above all day), 181 = never that high (below all day).
static func hour_angle(lat: float, dec: float, alt: float) -> float:
	var phi := deg_to_rad(clampf(absf(lat), 0.0, 89.99))
	var de := deg_to_rad(dec)
	var c := (sin(deg_to_rad(alt)) - sin(phi) * sin(de)) / (cos(phi) * cos(de))
	if c <= -1.0:
		return -1.0
	if c >= 1.0:
		return 181.0
	return rad_to_deg(acos(c))


## Sun altitude (degrees) for latitude, declination and the minutes from solar noon.
static func altitude(lat: float, dec: float, minutes_from_noon: float) -> float:
	var phi := deg_to_rad(clampf(absf(lat), 0.0, 90.0))
	var de := deg_to_rad(dec)
	var w := deg_to_rad(minutes_from_noon * 0.25)
	return rad_to_deg(asin(clampf(sin(phi) * sin(de) + cos(phi) * cos(de) * cos(w), -1.0, 1.0)))


## Day summary of an absolute day:
## {mode, sunrise, sunset (minutes of day 0..1439, -1 in polar day / night), noon (minute of day), day_length (hours),
##  polar: "" | "day" | "night", dawn, dusk (first / last light minute of day, -1 = none: polar night without
##  twilight, or a white night whose sky never gets fully dark), twilight (minutes from first light to sunrise,
##  0 when there is none), white_night (bool), latitude, declination}.
static func day(def: Dictionary, sun: Dictionary, climate: String, abs_day: int) -> Dictionary:
	if str(sun.get("mode", "climate")) == "table":
		return _table_day(def, sun, climate, abs_day)
	var lat := latitude(sun, climate)
	var dec := declination(def, sun, abs_day)
	var noon := noon_minute(def, sun, abs_day)
	var w0 := hour_angle(lat, dec, HORIZON)
	var wt := hour_angle(lat, dec, HORIZON - ramp_half(sun, lat))
	var out := {"mode": str(sun.get("mode", "climate")), "noon": posmod(roundi(noon), 1440), "latitude": lat, "declination": snappedf(dec, 0.01),
		"polar": "", "white_night": false, "twilight": 0}
	if w0 < 0.0:
		out["polar"] = "day"
		out["day_length"] = 24.0
		out["sunrise"] = -1
		out["sunset"] = -1
	elif w0 > 180.0:
		out["polar"] = "night"
		out["day_length"] = 0.0
		out["sunrise"] = -1
		out["sunset"] = -1
	else:
		out["day_length"] = w0 * 2.0 / 15.0
		out["sunrise"] = posmod(roundi(noon - w0 * 4.0), 1440)
		out["sunset"] = posmod(roundi(noon + w0 * 4.0), 1440)
	if wt < 0.0:
		out["white_night"] = out["polar"] != "day"
		out["dawn"] = -1
		out["dusk"] = -1
	elif wt > 180.0:
		out["dawn"] = -1
		out["dusk"] = -1
	else:
		out["dawn"] = posmod(roundi(noon - wt * 4.0), 1440)
		out["dusk"] = posmod(roundi(noon + wt * 4.0), 1440)
		# minutes from first light to sunrise; in a polar night: the whole twilight around noon
		out["twilight"] = roundi((wt - w0) * 4.0) if w0 <= 180.0 else roundi(wt * 8.0)
	return out


## Sun at absolute minute t: {daylight 0..1, phase dawn|day|dusk|night, sun_up (above the horizon), altitude (degrees;
## estimated in table mode), minutes_from_noon}. Uses the exact fraction of the year at that minute (no steps at
## midnight, calgap-fix C1 / C5).
static func sample(def: Dictionary, sun: Dictionary, climate: String, t: int) -> Dictionary:
	var abs_day := CalendarDef.day_of_minute(t)
	var m := float(CalendarDef.minute_of_day(t))
	var frac := m / 1440.0
	if str(sun.get("mode", "climate")) == "table":
		var td := _table_curve(def, sun, climate, abs_day, frac)
		var dm := _wrap(m - float(td["noon"]))
		var half := float(td["length"]) * 0.5
		var daylight := _table_daylight(half, float(td["twilight"]), dm)
		# a rough altitude for display: 0 at sunrise, ~0.2°/min around it
		return {"daylight": daylight, "phase": _phase(daylight, dm), "sun_up": absf(dm) < half,
			"altitude": snappedf(clampf((half - absf(dm)) * 0.2, -18.0, 60.0), 0.1), "minutes_from_noon": dm}
	var lat := latitude(sun, climate)
	var dec := declination(def, sun, abs_day, frac)
	var noon := noon_minute(def, sun, abs_day, frac)
	var dmm := _wrap(m - noon)
	var h := altitude(lat, dec, dmm)
	var half_deg := ramp_half(sun, lat)
	var dl := clampf((h - (HORIZON - half_deg)) / (2.0 * half_deg), 0.0, 1.0)
	return {"daylight": dl, "phase": _phase(dl, dmm), "sun_up": h > HORIZON, "altitude": snappedf(h, 0.01), "minutes_from_noon": dmm}


## Table-mode daylight: a linear ramp of ±tw minutes around sunrise / sunset of a day with `half` minutes of sun on
## each side of noon (half < 0: polar night, the ramp may still reach above 0 at noon; half > 720: midnight sun).
static func _table_daylight(half: float, tw: float, dm: float) -> float:
	var t := maxf(1.0, tw)
	return clampf(0.5 + (half - absf(dm)) / (2.0 * t), 0.0, 1.0)


static func _phase(daylight: float, dm: float) -> String:
	if daylight <= 0.0005:
		return "night"
	if daylight >= 0.9995:
		return "day"
	return "dawn" if dm <= 0.0 else "dusk"  # the peak of a polar-night twilight (solar noon) still counts as dawn


## Minutes in [-720, 720).
static func _wrap(x: float) -> float:
	return fposmod(x + 720.0, 1440.0) - 720.0

# ================================================================ table mode

## Twilight ramp (minutes) of the table mode when nothing else says: the setting, else TABLE_TWILIGHT.
static func _base_twilight(sun: Dictionary) -> float:
	var tw := Store.i(sun.get("twilight", 0))
	return float(tw) if tw > 0 else float(TABLE_TWILIGHT)


## Twilight of a row: the setting when set (> 0), else the row's own natural value (written by "Fill from latitude"),
## else TABLE_TWILIGHT.
static func _row_twilight(row: Dictionary, sun: Dictionary) -> float:
	var tw := Store.i(sun.get("twilight", 0))
	if tw > 0:
		return float(tw)
	var rt := Store.i(row.get("twilight", 0))
	return float(rt) if rt > 0 else float(TABLE_TWILIGHT)


## {noon (minute of day), length (minutes of sun; "virtual" outside 0..1440 for polar rows), twilight, polar} of a
## table row. Polar night: length = D − 2·tw (D = twilight window around noon; none → −2·tw = dark all day), so the
## ramp reaches exactly the window. Midnight sun: length = 1440 + 2·tw − E (E = dim window around midnight; none →
## 1440 + 2·tw = full light all night).
static func _row_curve(row: Dictionary, sun: Dictionary) -> Dictionary:
	var offset_noon := 720.0 + float(Store.i(sun.get("noon_offset", 0)))  # the sun circles around the solar noon
	var has_win := int(row.get("twilight_from", -1)) >= 0 and int(row.get("twilight_to", -1)) >= 0
	var a := float(Store.i(row.get("twilight_from", -1)))
	var win := fposmod(float(Store.i(row.get("twilight_to", -1))) - a, 1440.0) if has_win else 0.0
	var own := Store.i(sun.get("twilight", 0)) <= 0 and Store.i(row.get("twilight", 0)) > 0
	match str(row.get("polar", "")):
		"night":
			if win <= 0.0:
				var twn := _row_twilight(row, sun)
				return {"noon": offset_noon, "length": -2.0 * twn, "twilight": twn, "polar": true}
			# a window without its own twilight: the light at noon reaches about a quarter of daylight
			var tw := float(Store.i(row["twilight"])) if own else maxf(_base_twilight(sun), win)
			tw = clampf(maxf(tw, win * 0.5 + 0.5), 1.0, float(MAX_ROW_TWILIGHT))
			return {"noon": a + win * 0.5, "length": minf(win - 2.0 * tw, -1.0), "twilight": tw, "polar": true}
		"day":
			if win <= 0.0:
				var twd := _row_twilight(row, sun)
				return {"noon": offset_noon, "length": 1440.0 + 2.0 * twd, "twilight": twd, "polar": true}
			# a dim window without its own twilight: at midnight the light drops to about three quarters
			var twe := float(Store.i(row["twilight"])) if own else maxf(_base_twilight(sun), win)
			twe = clampf(maxf(twe, win * 0.5 + 0.5), 1.0, float(MAX_ROW_TWILIGHT))
			return {"noon": a + win * 0.5 + 720.0, "length": maxf(1440.0 + 2.0 * twe - win, 1441.0), "twilight": twe, "polar": true}
	var sr := float(Store.i(row.get("sunrise", 360)))
	var ss := float(Store.i(row.get("sunset", 1080)))
	if ss < sr:
		ss += 1440.0  # sets after midnight
	return {"noon": (sr + ss) * 0.5, "length": ss - sr, "twilight": _row_twilight(row, sun), "polar": false}


## Table row of month i: the GM's row, or (no row) what "Fill from latitude" would write for it.
static func _month_row(def: Dictionary, sun: Dictionary, climate: String, year: int, i: int) -> Dictionary:
	var rows: Array = sun.get("table", [])
	if i < rows.size() and rows[i] is Dictionary:
		return rows[i]
	return _latitude_row(def, sun, climate, year, i)


## Month points of a year in table mode (memoised): {points: [[day position in the year, curve]], ylen}. A polar row
## holds its WHOLE month (two points at its first and last day); other rows sit at the month's middle.
## Two neighbouring polar rows with different curves (night ↔ midnight sun, other twilight windows) meet over a whole
## day: their points move POLAR_BLEND days in from the shared boundary, so the light changes gently through that day
## instead of within half an hour around midnight (calgap-fix R2-2). Next to a normal month the polar point stays at
## the month's very edge (the curve towards the neighbour's middle is long enough).
static func _year_points(def: Dictionary, sun: Dictionary, climate: String, year: int) -> Dictionary:
	var key := "tp|%d|%d|%s|%d" % [def.hash(), sun.hash(), climate, year]
	var hit: Variant = _memo_get(key)
	if hit is Dictionary:
		return hit
	var pts: Array = []
	var pos := 0
	for i in (def["months"] as Array).size():
		var n := CalendarDef.month_length(def, year, i + 1)
		if n > 0:
			var c := _row_curve(_month_row(def, sun, climate, year, i), sun)
			if bool(c.get("polar", false)):
				var lim := float(n) * 0.5
				var in_a := minf(POLAR_BLEND, lim) if _polar_differs(c, _neighbour_curve(def, sun, climate, year, i, -1)) else 0.01
				var in_b := minf(POLAR_BLEND, lim) if _polar_differs(c, _neighbour_curve(def, sun, climate, year, i, 1)) else 0.01
				pts.append([float(pos) + minf(in_a, lim), c])
				pts.append([float(pos + n) - minf(in_b, lim), c])
			else:
				pts.append([float(pos) + float(n) * 0.5, c])
		pos += n
	var out := {"points": pts, "ylen": float(maxi(1, CalendarDef.year_length(def, year)))}
	_memo_put(key, out)
	return out


## Curve of the nearest month with days before (dir −1) or after (dir +1) month i of `year` — across the year
## boundary; {} when the calendar has no other month with days.
static func _neighbour_curve(def: Dictionary, sun: Dictionary, climate: String, year: int, i: int, dir: int) -> Dictionary:
	var count := (def["months"] as Array).size()
	var y := year
	var j := i
	for _step in count * 2:
		j += dir
		if j < 0:
			j = count - 1
			y -= 1
		elif j >= count:
			j = 0
			y += 1
		if y < 1:
			y = 1  # before year 1 the curve wraps into year 1 itself (as _table_curve does)
		if y == year and j == i:
			return {}
		if CalendarDef.month_length(def, y, j + 1) > 0:
			return _row_curve(_month_row(def, sun, climate, y, j), sun)
	return {}


## Is the neighbour curve `b` a polar row that differs from the polar row `a`?
static func _polar_differs(a: Dictionary, b: Dictionary) -> bool:
	if not bool(b.get("polar", false)):
		return false
	for k: String in ["noon", "length", "twilight"]:
		if not is_equal_approx(float(a[k]), float(b[k])):
			return true
	return false


## Interpolated {noon, length, twilight} of an absolute day at fraction frac of it (0.5 = the day's middle) between
## the month points — across the year boundary with the neighbouring years' points, so it is continuous everywhere.
static func _table_curve(def: Dictionary, sun: Dictionary, climate: String, abs_day: int, frac: float = 0.5) -> Dictionary:
	var d := CalendarDef.date_of(def, abs_day)
	var year := int(d["year"])
	var cur := _year_points(def, sun, climate, year)
	var pts: Array = cur["points"]
	if pts.is_empty():
		return {"noon": 720.0, "length": 720.0, "twilight": _base_twilight(sun)}
	var x := float(d["day_of_year"]) + clampf(frac, 0.0, 1.0)
	var a: Array
	var b: Array
	var xa := 0.0
	var xb := 0.0
	if x < float(pts[0][0]):
		var prev := _year_points(def, sun, climate, year - 1) if year > 1 else cur
		var pp: Array = prev["points"] if not (prev["points"] as Array).is_empty() else pts
		a = pp[pp.size() - 1]
		xa = float(a[0]) - float(prev["ylen"])
		b = pts[0]
		xb = float(b[0])
	elif x >= float(pts[pts.size() - 1][0]):
		var nxt := _year_points(def, sun, climate, year + 1)
		var np: Array = nxt["points"] if not (nxt["points"] as Array).is_empty() else pts
		a = pts[pts.size() - 1]
		xa = float(a[0])
		b = np[0]
		xb = float(b[0]) + float(cur["ylen"])
	else:
		for j in range(1, pts.size()):
			if float(pts[j][0]) > x:
				a = pts[j - 1]
				b = pts[j]
				break
		xa = float(a[0])
		xb = float(b[0])
	var k := clampf((x - xa) / maxf(0.001, xb - xa), 0.0, 1.0)
	var ca: Dictionary = a[1]
	var cb: Dictionary = b[1]
	var na := float(ca["noon"])
	var nb := na + _wrap(float(cb["noon"]) - na)
	return {"noon": lerpf(na, nb, k), "length": lerpf(float(ca["length"]), float(cb["length"]), k),
		"twilight": lerpf(float(ca["twilight"]), float(cb["twilight"]), k)}


static func _table_day(def: Dictionary, sun: Dictionary, climate: String, abs_day: int) -> Dictionary:
	var c := _table_curve(def, sun, climate, abs_day)
	var noon := float(c["noon"])
	var length := float(c["length"])
	var tw := float(c["twilight"])
	var out := {"mode": "table", "noon": posmod(roundi(noon), 1440), "day_length": clampf(length, 0.0, 1440.0) / 60.0, "polar": "",
		"white_night": false, "latitude": 0.0, "declination": 0.0, "twilight": roundi(tw)}
	if length >= 1440.0:
		out["polar"] = "day"
		out["sunrise"] = -1
		out["sunset"] = -1
		out["dawn"] = -1
		out["dusk"] = -1
		out["twilight"] = 0
		out["day_length"] = 24.0
	elif length <= 0.0:
		out["polar"] = "night"
		out["sunrise"] = -1
		out["sunset"] = -1
		var reach := length * 0.5 + tw  # minutes of twilight on each side of noon
		if reach >= 1.0:
			out["dawn"] = posmod(roundi(noon - reach), 1440)
			out["dusk"] = posmod(roundi(noon + reach), 1440)
			out["twilight"] = roundi(reach * 2.0)
		else:
			out["dawn"] = -1
			out["dusk"] = -1
			out["twilight"] = 0
	else:
		out["sunrise"] = posmod(roundi(noon - length * 0.5), 1440)
		out["sunset"] = posmod(roundi(noon + length * 0.5), 1440)
		if length + 2.0 * tw >= 1440.0:
			out["white_night"] = true
			out["dawn"] = -1
			out["dusk"] = -1
		else:
			out["dawn"] = posmod(roundi(noon - length * 0.5 - tw), 1440)
			out["dusk"] = posmod(roundi(noon + length * 0.5 + tw), 1440)
	return out


## Daylight of the latitude model at a minute from solar noon of an absolute day.
static func _lat_daylight(def: Dictionary, lsun: Dictionary, climate: String, abs_day: int, minutes_from_noon: float) -> float:
	var lat := latitude(lsun, climate)
	var h := altitude(lat, declination(def, lsun, abs_day), minutes_from_noon)
	var half_deg := ramp_half(lsun, lat)
	return clampf((h - (HORIZON - half_deg)) / (2.0 * half_deg), 0.0, 1.0)


## The row "Fill from latitude" writes for month i (0-based) of `year`: the latitude model at the month's middle —
## sunrise, sunset and its natural twilight; polar months with their twilight around noon (polar night) or the dim
## hours around midnight (midnight sun), so the table gives the same light as the latitude (calgap-fix C6).
static func _latitude_row(def: Dictionary, sun: Dictionary, climate: String, year: int, i: int) -> Dictionary:
	var lsun := sun.duplicate()
	if str(lsun.get("mode", "")) == "table":
		lsun["mode"] = "latitude"
	var ys := CalendarDef.year_start(def, year)
	var pos := 0
	for j in i:
		pos += CalendarDef.month_length(def, year, j + 1)
	var n := maxi(1, CalendarDef.month_length(def, year, i + 1))
	var mid := ys + pos + n / 2
	var d := day(def, lsun, climate, mid)
	var noon := float(noon_minute(def, lsun, mid))
	var row := {"sunrise": maxi(0, int(d["sunrise"])), "sunset": maxi(0, int(d["sunset"])), "polar": str(d["polar"])}
	match str(d["polar"]):
		"night":
			row["sunrise"] = 360
			row["sunset"] = 1080
			var peak := _lat_daylight(def, lsun, climate, mid, 0.0)
			if int(d["dawn"]) >= 0 and peak > 0.001:
				var win := fposmod(float(d["dusk"]) - float(d["dawn"]), 1440.0)
				row["twilight_from"] = int(d["dawn"])
				row["twilight_to"] = int(d["dusk"])
				row["twilight"] = clampi(roundi(win / (4.0 * peak)), maxi(1, ceili(win * 0.5 + 0.5)), MAX_ROW_TWILIGHT)
		"day":
			row["sunrise"] = 360
			row["sunset"] = 1080
			var low := _lat_daylight(def, lsun, climate, mid, 720.0)
			var lat := latitude(lsun, climate)
			var w1 := hour_angle(lat, declination(def, lsun, mid), HORIZON + ramp_half(lsun, lat))
			if low < 0.999 and w1 > 0.0 and w1 < 180.0:
				var win := 1440.0 - w1 * 8.0
				row["twilight_from"] = posmod(roundi(noon + w1 * 4.0), 1440)
				row["twilight_to"] = posmod(roundi(noon - w1 * 4.0), 1440)
				row["twilight"] = clampi(roundi(win / (4.0 * (1.0 - low))), maxi(1, ceili(win * 0.5 + 0.5)), MAX_ROW_TWILIGHT)
		_:
			var tw := int(d["twilight"])
			if bool(d["white_night"]):
				# the sky stays light at midnight: the ramp that gives the model's light at solar midnight
				var half := float(d["day_length"]) * 30.0
				var low := _lat_daylight(def, lsun, climate, mid, 720.0)
				tw = roundi((720.0 - half) / maxf(0.02, 1.0 - 2.0 * low))
			if tw > 0:
				row["twilight"] = clampi(tw, 1, MAX_ROW_TWILIGHT)
	return row


## Table rows for every month computed from the latitude model (month middles of `year`) — "Fill from latitude".
static func table_from_latitude(def: Dictionary, sun: Dictionary, climate: String, year: int) -> Array:
	var rows: Array = []
	for i in (def["months"] as Array).size():
		rows.append(_latitude_row(def, sun, climate, year, i))
	return rows


## Table rows after a calendar edit: plan = CampaignCalendar month plan (per old month [new month, mode]); rows of
## removed months are dropped, new months get no row (they follow the latitude model until set).
static func remap_table(table: Array, plan: Array, new_count: int) -> Array:
	if table.is_empty():
		return []
	var out: Array = []
	out.resize(new_count)
	for i in mini(table.size(), plan.size()):
		var p: Array = plan[i]
		if int(p[1]) != 0:
			continue  # removed month
		var m := int(p[0]) - 1
		if m >= 0 and m < new_count and out[m] == null:
			out[m] = table[i]
	# trailing rows without a month are dropped; holes become latitude-model rows on the next read (null → skipped)
	var last := -1
	for i in out.size():
		if out[i] != null:
			last = i
	out.resize(last + 1)
	return out


## Minute of day from "HH:MM", "H:MM", "HHMM" or "H" (24-hour clock); -1 when it does not parse.
static func parse_time(text: String) -> int:
	var t := text.strip_edges().replace(".", ":")
	if t.is_empty():
		return -1
	var h := -1
	var m := 0
	if t.contains(":"):
		var p := t.split(":")
		if p.size() != 2 or not p[0].is_valid_int() or not p[1].is_valid_int() or p[1].length() != 2:
			return -1
		h = p[0].to_int()
		m = p[1].to_int()
	elif t.is_valid_int() and t.length() <= 2:
		h = t.to_int()
	elif t.is_valid_int() and t.length() <= 4:
		h = t.substr(0, t.length() - 2).to_int()
		m = t.substr(t.length() - 2).to_int()
	if h < 0 or h > 23 or m < 0 or m > 59:
		return -1
	return h * 60 + m


## Human text of a minute-of-day value or the polar state (UI).
static func time_or_dash(m: int) -> String:
	return "—" if m < 0 else CalendarDef.time_text(m)
