class_name AtlasWalk
extends RefCounted
## The journey as the maps show it: the party walks the way, the trail grows, the veil lifts, the day counter runs.
## Only a picture – the campaign already holds the result (Atlas.journey), so nothing is lost when it is cut short.
## The clock too: the calendar is already at the arrival, shown_time() counts from the departure up to it (CalendarWidget).
## Every AtlasCanvas that shows the map calls tick() while is_walking().

const REST := 1.6                        # seconds the party stands at the end before the counter goes

static var _run: Dictionary = {}         # {cid, map_id, points, at (length up to each point), t0, seconds, days, hours, veil, done,
##                                         before (way of the days before), label, end (texts instead of the day counter),
##                                         minutes (time the journey takes on the calendar, 0 = none), who (AtlasStroll: "" = the party)}


static func start(cid: String, m: Dictionary, points: PackedVector2Array, days: float, hours: float, opts: Dictionary = {}) -> void:
	finish()
	var lengths := PackedFloat32Array([0.0])
	var tall := 1.0 / Atlas.aspect(m)
	for i in range(1, points.size()):
		var d := points[i] - points[i - 1]
		lengths.append(lengths[i - 1] + Vector2(d.x, d.y * tall).length())
	var veil := AtlasVeil.follows_party(m)
	if veil:
		AtlasVeil.keep_ahead(cid, m, points, AtlasVeil.sight(m))
	_run = {"cid": cid, "map_id": str(m["id"]), "points": points.duplicate(), "at": lengths, "t0": Time.get_ticks_msec(),
		"seconds": clampf(2.5 + 1.3 * days, 3.5, 14.0) if days > 0.0 else 4.0, "days": days, "hours": hours, "veil": veil, "done": 0.0,
		"before": opts.get("before", PackedVector2Array()), "label": str(opts.get("label", "")), "end": str(opts.get("end", "")),
		"minutes": maxi(0, int(opts.get("minutes", 0))), "who": str(opts.get("who", ""))}
	Atlas.bus().walking.emit(cid)


static func is_walking(cid: String, map_id: String = "") -> bool:
	return not _run.is_empty() and str(_run["cid"]) == cid and (map_id.is_empty() or str(_run["map_id"]) == map_id) and _elapsed() < float(_run["seconds"]) + REST


## Is it this one (AtlasStroll: "" = the party, else a group) that walks right now?
static func walks(cid: String, map_id: String, who: String) -> bool:
	return is_walking(cid, map_id) and str(_run["who"]) == who and progress() < 1.0


static func _elapsed() -> float:
	return (Time.get_ticks_msec() - int(_run["t0"])) / 1000.0


## Minutes of the journey that the shown clock has not reached yet (0 = none / not walking).
static func minutes_left(cid: String) -> int:
	if _run.is_empty() or str(_run["cid"]) != cid or int(_run.get("minutes", 0)) <= 0:
		return 0
	return roundi(float(_run["minutes"]) * (1.0 - progress()))


## The time to show for the campaign: during a walk from the departure up to the arrival, else the calendar's now.
static func shown_time(cid: String) -> int:
	return CampaignCalendar.now(cid) - minutes_left(cid)


## 0..1 of the way.
static func progress() -> float:
	return clampf(_elapsed() / float(_run["seconds"]), 0.0, 1.0) if not _run.is_empty() else 1.0


## The way up to `f` (0..1), its last point is where the party stands.
static func way_until(f: float) -> PackedVector2Array:
	var points: PackedVector2Array = _run["points"]
	var lengths: PackedFloat32Array = _run["at"]
	var want := f * lengths[lengths.size() - 1]
	var out := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		if lengths[i] >= want:
			var step := lengths[i] - lengths[i - 1]
			out.append(points[i - 1].lerp(points[i], (want - lengths[i - 1]) / step if step > 0.0 else 1.0))
			return out
		out.append(points[i])
	return out


## What the party still has to walk in this animation, from where it stands.
static func rest() -> PackedVector2Array:
	var done := way_until(progress())
	return PackedVector2Array([done[done.size() - 1]]) + (_run["points"] as PackedVector2Array).slice(done.size() - 1)


static func position() -> Vector2:
	var w := way_until(progress())
	return w[w.size() - 1]


## The trail up to the party, with the days before.
static func trail() -> PackedVector2Array:
	var before: PackedVector2Array = _run["before"]
	return before + way_until(progress()).slice(0 if before.is_empty() else 1)


## "Day 2 of 4", for a short way its hours, "" = the map has no scale.
static func counter() -> String:
	if not _run.is_empty() and not str(_run["label"]).is_empty():
		return str(_run["label"] if progress() < 1.0 else _run["end"])
	if _run.is_empty() or float(_run["days"]) <= 0.0:
		return ""
	var days := float(_run["days"])
	var all := maxi(1, ceili(days - 0.001))
	if progress() >= 1.0:
		return I18n.t("Arrived after %s hours") % Atlas.num(float(_run["hours"])) if days < 1.0 else (I18n.t("Arrived after one day") if all == 1 else I18n.t("Arrived after %d days") % all)
	if days < 1.0:
		return I18n.t("On the road: %s of %s hours") % [Atlas.num(float(_run["hours"]) * progress()), Atlas.num(float(_run["hours"]))]
	return I18n.t("Day %d of %d##journey") % [mini(all, floori(progress() * days) + 1), all]


static func tick() -> void:
	if _run.is_empty():
		return
	var f := progress()
	if bool(_run["veil"]) and f > float(_run["done"]):
		var m := Atlas.get_map(str(_run["cid"]), str(_run["map_id"]))
		if not m.is_empty():
			var a := way_until(float(_run["done"]))
			var b := way_until(f)
			AtlasVeil.way(str(_run["cid"]), m, PackedVector2Array([a[a.size() - 1]]) + b.slice(a.size() - 1), AtlasVeil.sight(m))
	_run["done"] = f
	if _elapsed() >= float(_run["seconds"]) + REST:
		finish()


## To the end of the journey at once.
static func finish() -> void:
	if _run.is_empty():
		return
	var cid := str(_run["cid"])
	if bool(_run["veil"]):
		AtlasVeil.settle(cid, str(_run["map_id"]))
	_run = {}
	Atlas.bus().walking.emit(cid)


static func stop(cid: String) -> void:
	if not _run.is_empty() and str(_run["cid"]) == cid:
		finish()
