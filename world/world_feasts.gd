class_name WorldFeasts
extends RefCounted
## Festivals of a world (WorldPrefs "feasts".list): they stand in the calendars of all its campaigns.
##   {id, title, note, rule, month, day, every, first, days, weekday, nth, moon, phase, where, page, god, sky, remind}
## rule "year": month / day, in every `every`-th year counted from year `first`, `days` long
##      "week": a weekday (index), every `every`-th week, or with nth > 0 the nth one of each month
##      "moon": moon (index) is new (phase 0) or full (4), every `every`-th time
## where = wiki pages of regions and towns ([] = the whole world): everybody sees it with its place, but only a party
## that is there gets the reminder. sky: "blood" | "dark" | "sun" = what the light does on that day or night.

const EMPTY := {"title": "", "note": "", "rule": "year", "month": 1, "day": 1, "every": 1, "first": 1, "days": 1, "weekday": 0,
	"nth": 0, "moon": 0, "phase": 4, "where": [], "page": "", "god": "", "sky": "", "remind": true}
const SKIES := {"": "As usual##sky", "blood": "Blood moon", "dark": "Moonless night", "sun": "Eclipse of the sun at noon"}


static func list(wid: String) -> Array:
	if wid.is_empty():
		return []
	return (WorldPrefs.sec(wid, "feasts")["list"] as Array).filter(func(f: Variant) -> bool: return f is Dictionary)


static func fill(f: Dictionary) -> Dictionary:
	return Model.fill(f, EMPTY.duplicate(true))


static func occurs(def: Dictionary, f: Dictionary, abs_day: int) -> bool:
	var every := maxi(1, Store.i(f.get("every", 1), 1))
	match str(f.get("rule", "year")):
		"week":
			var n := maxi(1, (def["weekdays"] as Array).size())
			if CalendarDef.weekday(def, abs_day) != posmod(Store.i(f.get("weekday", 0)), n):
				return false
			var nth := Store.i(f.get("nth", 0))
			if nth > 0:
				return (int(CalendarDef.date_of(def, abs_day)["day"]) - 1) / n == nth - 1
			return posmod(floori(float(abs_day + Store.i(def.get("epoch_weekday", 0))) / float(n)), every) == 0
		"moon":
			var moons: Array = def["moons"]
			var i := Store.i(f.get("moon", 0))
			if i < 0 or i >= moons.size() or CampaignCalendar._moon_event(moons[i], abs_day) != Store.i(f.get("phase", 4), 4):
				return false
			var m: Dictionary = moons[i]
			return every == 1 or posmod(roundi((float(abs_day) + 0.5 + Store.f(m.get("offset", 0.0))) / Store.f(m["period"], 28.0)
				- (0.5 if Store.i(f.get("phase", 4), 4) == 4 else 0.0)), every) == 0
	if CalendarDef.is_counter(def):
		return false
	# yearly: a long one may have begun in the year before
	var y := int(CalendarDef.date_of(def, abs_day)["year"])
	for year in [y, y - 1]:
		if posmod(year - Store.i(f.get("first", 1), 1), every) == 0:
			var start := start_of(def, f, year)
			if start != -INF and abs_day >= int(start) and abs_day < int(start) + maxi(1, Store.i(f.get("days", 1), 1)):
				return true
	return false


## First day of a yearly festival in a year (-INF = the month does not exist then).
static func start_of(def: Dictionary, f: Dictionary, year: int) -> float:
	var m := Store.i(f.get("month", 1), 1)
	var length := CalendarDef.month_length(def, year, m)
	return float(CalendarDef.day_of(def, year, m, clampi(Store.i(f.get("day", 1), 1), 1, length))) if length > 0 else -INF


## The festivals of a day in the form of calendar events, `feast` = the festival, `place` = "in Hommlet" or "".
static func on_day(cid: String, def: Dictionary, abs_day: int) -> Array:
	var out: Array = []
	var wid := WorldPrefs.world_for(cid)
	for f: Dictionary in list(wid):
		if not occurs(def, f, abs_day):
			continue
		out.append({"id": "feast:" + str(f.get("id", "")), "feast": f, "title": str(f.get("title", "")), "note": str(f.get("note", "")),
			"place": place_text(f), "all_day": true, "repeat": "yearly", "at": abs_day * CalendarDef.MIN_PER_DAY,
			"remind": bool(f.get("remind", true)) and concerns(cid, f) and not (Store.i(f.get("days", 1), 1) > 1 and occurs(def, f, abs_day - 1))})
	return out


## Is the party of a campaign where the festival is held?
static func concerns(cid: String, f: Dictionary) -> bool:
	var where := places(f)
	if where.is_empty():
		return true
	for pid in WorldLocal.here(cid):
		if where.has(pid):
			return true
	return false


static func places(f: Dictionary) -> Array:
	return (f.get("where", []) as Array).filter(func(p: Variant) -> bool: return Notes.has_note(str(p))) if f.get("where") is Array else []


static func place_text(f: Dictionary) -> String:
	return ", ".join(PackedStringArray(places(f).map(func(p: Variant) -> String: return WorldLocal.title(str(p)))))


## "every 3rd market day", "14 May, every 7 years, 3 days".
static func rule_text(def: Dictionary, f: Dictionary) -> String:
	var every := maxi(1, Store.i(f.get("every", 1), 1))
	match str(f.get("rule", "year")):
		"week":
			var days: Array = def["weekdays"]
			var name := str(days[posmod(Store.i(f.get("weekday", 0)), days.size())])
			if Store.i(f.get("nth", 0)) > 0:
				return I18n.t("%s no. %d of every month") % [name, Store.i(f["nth"])]
			return I18n.t("Every %s") % name if every == 1 else I18n.t("%s, every %d weeks") % [name, every]
		"moon":
			var moons: Array = def["moons"]
			var i := Store.i(f.get("moon", 0))
			var moon := str(moons[i]["name"]) if i >= 0 and i < moons.size() else "?"
			var what := "%s: %s" % [moon, I18n.t(CalendarDef.MOON_PHASES[Store.i(f.get("phase", 4), 4)])]
			return what if every == 1 else I18n.t("%s, every %d times") % [what, every]
	var out := I18n.t("{d} {m} {y}").format({"d": Store.i(f.get("day", 1), 1), "m": CalendarDef.month_name(def, Store.i(f.get("month", 1), 1)), "y": ""}).strip_edges()
	if every > 1:
		out += ", " + I18n.t("every %d years") % every
	if Store.i(f.get("days", 1), 1) > 1:
		out += ", " + I18n.t("%d days") % Store.i(f["days"])
	return out


## The next day it is held from abs_day on (-1 = not in the next years).
static func next_day(def: Dictionary, f: Dictionary, abs_day: int) -> int:
	if str(f.get("rule", "year")) == "year":
		if CalendarDef.is_counter(def):
			return -1
		var y := int(CalendarDef.date_of(def, abs_day)["year"])
		for year in range(y, y + maxi(1, Store.i(f.get("every", 1), 1)) * 2 + 1):
			if posmod(year - Store.i(f.get("first", 1), 1), maxi(1, Store.i(f.get("every", 1), 1))) == 0:
				var s := start_of(def, f, year)
				if s != -INF and int(s) >= abs_day:
					return int(s)
		return -1
	for d in range(abs_day, abs_day + 1200):
		if occurs(def, f, d):
			return d
	return -1


## What the sky does at a minute ("" = nothing special). A night counts to the day it began on.
static func sky(cid: String, def: Dictionary, t: int) -> String:
	var wid := WorldPrefs.world_for(cid)
	for f: Dictionary in list(wid):
		var s := str(f.get("sky", ""))
		if s.is_empty() or not concerns(cid, f):
			continue
		if occurs(def, f, CalendarDef.day_of_minute(t if s == "sun" else t - 720)):
			return s
	return ""


## Changes the light of a moment (CampaignCalendar.light_state) for a special sky and the colour of the moons.
static func paint(cid: String, def: Dictionary, t: int, out: Dictionary) -> void:
	var night := 1.0 - float(out["daylight"])
	for m: Dictionary in def["moons"]:
		var hex := str(m.get("color", ""))
		if night > 0.0 and Color.html_is_valid(hex):
			var lit := CalendarDef.moon_illumination(CalendarDef.moon_phase(m, float(t) / float(CalendarDef.MIN_PER_DAY)))
			out["ambient"] = (out["ambient"] as Color).lerp(Color(hex), 0.3 * lit * night)
	match sky(cid, def, t):
		"blood":
			out["ambient"] = (out["ambient"] as Color).lerp(Color("#e0452e"), 0.6 * night)
		"dark":
			_dim(out, lerpf(1.0, 0.45, night))
		"sun":
			var k := clampf(1.5 - absf(float(CalendarDef.minute_of_day(t)) - 720.0) / 40.0, 0.0, 1.0)
			out["ambient"] = (out["ambient"] as Color).lerp(Color("#5a6a9a"), 0.7 * k)
			_dim(out, lerpf(1.0, 0.3, k))


static func _dim(out: Dictionary, by: float) -> void:
	var i := clampf(float(out["intensity"]) * by, 0.05, 1.0)
	out["intensity"] = snappedf(i, 0.001)
	out["darkness"] = snappedf(clampf(1.0 - i, 0.0, 0.9), 0.001)


static func save(wid: String, f: Dictionary) -> void:
	if WorldPrefs.refuse(wid):
		return
	var l: Array = WorldPrefs.sec(wid, "feasts")["list"]
	if str(f.get("id", "")).is_empty():
		f["id"] = Store.new_id()
	WorldEntries.write_feast(wid, f)
	for i in l.size():
		if l[i] is Dictionary and str((l[i] as Dictionary).get("id", "")) == str(f["id"]):
			l[i] = f
			_saved(wid)
			return
	l.append(f)
	_saved(wid)


static func remove(wid: String, id: String) -> void:
	if WorldPrefs.refuse(wid):
		return
	var s := WorldPrefs.sec(wid, "feasts")
	s["list"] = (s["list"] as Array).filter(func(f: Variant) -> bool: return f is Dictionary and str((f as Dictionary).get("id", "")) != id)
	_saved(wid)


static func _saved(wid: String) -> void:
	Wiki.save_world(Wiki.get_world(wid))
	for c: Dictionary in Wiki.campaigns_of(wid):
		CampaignCalendar.bus().changed.emit(str(c["id"]))


## The festival a wiki page stands for ({} = none); the stored one, not a copy.
static func of_page(wid: String, page_id: String) -> Dictionary:
	for f: Dictionary in list(wid):
		if not page_id.is_empty() and str(f.get("page", "")) == page_id:
			return f
	return {}


static func edit(owner: Node, wid: String, was: Dictionary, done: Callable = Callable()) -> void:
	if WorldPrefs.refuse(wid):
		return
	var f := fill(was.duplicate(true))
	var def := CampaignCalendar.defn(CampaignCalendar.for_world(wid))
	var box := UI.vbox([], 10)
	box.name = "FeastForm"
	var row := func(title: String, c: Control, hint: String = "") -> void:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.tooltip_text = hint
		box.add_child(UI.form_row(title, c, 130))
	var title := UI.line_edit(I18n.t("e.g. Harvest festival"), str(f["title"]), func(t: String) -> void: f["title"] = t)
	title.name = "FeastTitle"
	row.call(I18n.t("Name"), title)
	var rules: Array = [[I18n.t("On a date of the year"), "year"], [I18n.t("On a weekday"), "week"]]
	if CalendarDef.is_counter(def):
		rules.remove_at(0)
		if str(f["rule"]) == "year":
			f["rule"] = "week"
	if not (def["moons"] as Array).is_empty():
		rules.append([I18n.t("With a moon"), "moon"])
	var when := UI.vbox([], 8)
	var refs := {}
	refs["fill"] = func() -> void:
		UI.clear(when)
		var spin := func(key: String, low: int, high: int, text: String) -> Control:
			var s := UI.spin(low, high, 1, Store.i(f[key]), func(v: float) -> void: f[key] = int(v))
			s.name = "Feast_" + key
			return UI.hbox([UI.muted(text), s], 6)
		match str(f["rule"]):
			"week":
				var days: Array = []
				for i in (def["weekdays"] as Array).size():
					days.append([str(def["weekdays"][i]), i])
				var day := UI.option(days, Store.i(f["weekday"]), func(v: Variant) -> void: f["weekday"] = int(v))
				day.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				var nths: Array = [[I18n.t("counted in weeks"), 0]]
				for i in range(1, 6):
					nths.append([I18n.t("no. %d of every month") % i, i])
				when.add_child(UI.flow([day, UI.option(nths, Store.i(f["nth"]), func(v: Variant) -> void:
					f["nth"] = int(v)
					(refs["fill"] as Callable).call_deferred())], 6))
				if Store.i(f["nth"]) == 0:
					when.add_child(spin.call("every", 1, 1000, I18n.t("Every … weeks")))
			"moon":
				var moons: Array = []
				for i in (def["moons"] as Array).size():
					moons.append([str(def["moons"][i]["name"]), i])
				var moon := UI.option(moons, Store.i(f["moon"]), func(v: Variant) -> void: f["moon"] = int(v))
				moon.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				when.add_child(UI.flow([moon, UI.option([[I18n.t("Full moon"), 4], [I18n.t("New moon"), 0]], Store.i(f["phase"]), func(v: Variant) -> void: f["phase"] = int(v))], 6))
				when.add_child(spin.call("every", 1, 1000, I18n.t("Every … times")))
			_:
				var months: Array = []
				for i in (def["months"] as Array).size():
					months.append([CalendarDef.month_name(def, i + 1), i + 1])
				var month := UI.option(months, Store.i(f["month"]), func(v: Variant) -> void: f["month"] = int(v))
				month.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				when.add_child(UI.flow([spin.call("day", 1, 1000, I18n.t("Day")), month, spin.call("days", 1, 1000, I18n.t("Lasts days"))], 8))
				when.add_child(UI.flow([spin.call("every", 1, 10000, I18n.t("Every … years")), spin.call("first", -99999, 99999, I18n.t("counted from the year"))], 8))
	(refs["fill"] as Callable).call()
	var rule := UI.option(rules, str(f["rule"]), func(v: Variant) -> void:
		f["rule"] = str(v)
		(refs["fill"] as Callable).call_deferred())
	rule.name = "FeastRule"
	row.call(I18n.t("When"), UI.vbox([rule, when], 8))
	var ctx := WikiSource.Ctx.new(wid)
	var where := WikiSelect.new().setup(ctx, WikiTplStd._sel("where", "Where##festival", [WikiTplStd._wiki("location,region")], {"multi": true}),
		places(f).map(func(p: Variant) -> String: return "wiki/" + str(p)))
	where.name = "FeastWhere"
	where.changed.connect(func(r: Array) -> void: f["where"] = r.filter(_is_page).map(_page))
	row.call(I18n.t("Where##festival"), where, I18n.t("Regions and towns that hold it. Empty = the whole world. A reminder comes only when the party is there."))
	var god := WikiSelect.new().setup(ctx, WikiTplStd._sel("god", "Deity", [WikiTplStd._wiki("deity")]), ["wiki/" + str(f["god"])] if Notes.has_note(str(f["god"])) else [])
	god.changed.connect(func(r: Array) -> void:
		var ids := r.filter(_is_page).map(_page)
		f["god"] = str(ids[0]) if not ids.is_empty() else "")
	row.call(I18n.t("Deity"), god, I18n.t("In whose honour it is held"))
	var skies: Array = []
	for k: String in SKIES:
		skies.append([I18n.t(SKIES[k]), k])
	row.call(I18n.t("Sky##festival"), UI.option(skies, str(f["sky"]), func(v: Variant) -> void: f["sky"] = str(v)), I18n.t("Changes the light of maps that follow the time of day."))
	var note := UI.text_edit(str(f["note"]), I18n.t("What happens then?"), 80, func(t: String) -> void: f["note"] = t)
	row.call(I18n.t("Note"), note)
	box.add_child(UI.check(I18n.t("Remind me when the day comes"), bool(f["remind"]), func(on: bool) -> void: f["remind"] = on))
	UI.dialog(owner, I18n.t("Festival"), box, func() -> void:
		if str(f["title"]).strip_edges().is_empty():
			f["title"] = I18n.t("Festival")
		save(wid, f)
		if done.is_valid():
			done.call(), I18n.t("Save"), 560)


static func _is_page(r: Variant) -> bool:
	return str(r).begins_with("wiki/")


static func _page(r: Variant) -> String:
	return str(r).substr(5)
