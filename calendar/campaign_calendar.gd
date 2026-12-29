class_name CampaignCalendar
extends RefCounted
## Campaign calendar engine (wave 7, F6): in-game date + time per campaign, calendar definition, events and
## reminders, session stamps, weather (CalendarWeather) and the time-of-day light model.
##
## Storage: campaigns/<cid>/calendar.json (owned by calendar/, the campaign document is not touched):
##   {version, now (abs minute), start (abs minute = "day 1 of the campaign"), def (CalendarDef definition),
##    climate, temp_unit "C"|"F", weather_enabled, weather_seed, weather_overrides {step: {state, intensity, start, hold?, variant?}},
##    events [{id, title, note, minute, all_day, repeat "none"|"yearly", remind}], session_stamps {sid: {start, end}},
##    sun (CalendarSun settings: mode, latitude, noon_offset, equation_of_time, twilight, tilt, solstice_day, table)}
## Time = integer minutes since year 1, month 1, day 1, 00:00 (CalendarDef).
##
## Reading never creates the file (calgap, wave 8): read_state() gives the real calendar or a virtual one (first
## spring day 08:00, weather seed from the campaign id), peek_state() only the real one ({} otherwise). Every change
## goes through get_state(), which writes the calendar on first use — from exactly the virtual state shown before.
##
## Everything is static and headless-safe; listen to CampaignCalendar.bus() for changes (changed, time_advanced,
## reminder, and for live re-evaluation weather_changed, phase_changed, ambience_changed).
## Maps opt into the daylight model with the map flag `environment.daylight` (bool, MAP_FLAG).

const VERSION := 1
const SHORT_REST := 60
const LONG_REST := 480
const TWILIGHT := 50.0
## Map document flag: map["environment"]["daylight"] == true → the map follows light_state().
const MAP_FLAG := "daylight"
const PHASES := ["dawn", "day", "dusk", "night"]
const PHASE_LABELS := {"dawn": "Dawn", "day": "Day", "dusk": "Dusk", "night": "Night"}
const PHASE_ICONS := {"dawn": "sunrise", "day": "sun", "dusk": "sunrise", "night": "moon"}
const REASON_LABELS := {"advance": "Time passed", "short_rest": "Short rest", "long_rest": "Long rest", "travel": "Travel", "set": "Date set"}

const NIGHT_AMBIENT := Color(0.30, 0.36, 0.62)
const DAWN_AMBIENT := Color(1.0, 0.58, 0.38)
const DUSK_AMBIENT := Color(1.0, 0.45, 0.25)
## Between these amounts of daylight the sky keeps the full colour of dawn / dusk.
const GLOW := Vector2(0.42, 0.6)
const OVERCAST_AMBIENT := Color(0.74, 0.78, 0.86)


const META := "dmc_calendar_bus"


## Signals: changed(campaign_id), time_advanced(campaign_id, from_minute, to_minute, reason),
## reminder(campaign_id, event). See CalendarBus.
static func bus() -> CalendarBus:
	if Engine.has_meta(META):
		var o: Variant = Engine.get_meta(META)
		if is_instance_valid(o):
			return o
	var b := CalendarBus.new()
	b.name = "CalendarBus"
	var link := CalendarPlayLink.new()  # calgap-fix C3: live weather sounds in Play (passive while nothing runs)
	link.name = "PlayLink"
	b.add_child(link)
	Engine.set_meta(META, b)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.root.add_child.call_deferred(b)
		if tree.root.has_node("Campaigns"):
			Campaigns.changed.connect(b.on_campaigns_changed)
			App.workspace_changed.connect(b.on_workspace_changed)
			Atlas.bus().changed.connect(func(cid: String) -> void: _on_atlas.call_deferred(cid))
			App.language_changed.connect(b.on_language_changed)  # calgap-fix C7: virtual states are language-bound
			_snapshot_sessions()
	return b

# ================================================================ state

static func path(cid: String) -> String:
	return App.ws("campaigns", cid, "calendar.json")


static func default_state() -> Dictionary:
	var def := CalendarDef.template("gregorian")
	return {"version": VERSION, "now": 0, "start": 0, "def": def, "climate": "temperate", "temp_unit": "C",
		"weather_enabled": true, "weather_seed": 0, "weather_overrides": {}, "events": [], "session_stamps": {},
		"sun": CalendarSun.defaults()}


## Fresh state: first spring month, day 1, 08:00. seed < 0 = random weather seed.
static func new_state(template_key: String = "gregorian", seed: int = -1) -> Dictionary:
	var st := default_state()
	st["def"] = CalendarDef.template(template_key)
	var def: Dictionary = st["def"]
	st["now"] = CalendarDef.default_start(def)
	st["start"] = st["now"]
	st["weather_seed"] = (randi() & 0x7FFFFFFF) if seed < 0 else (seed & 0x7FFFFFFF)
	return st


## Weather seed of a campaign that has no calendar yet: derived from its id, so the weather shown before the first
## change is the same in every app start and stays the same once the calendar is created.
static func seed_for(cid: String) -> int:
	return cid.hash() & 0x7FFFFFFF


## Loads the campaign's calendar file into the cache. {} when there is none (never creates one).
static func _load(cid: String) -> Dictionary:
	var cache := bus().cache
	if cache.has(cid):
		return cache[cid]
	var p := path(cid)
	var broken := bus().broken
	if not FileAccess.file_exists(p):
		broken.erase(cid)
		return {}
	var mtime := FileAccess.get_modified_time(p)
	if broken.has(cid) and int((broken[cid] as Dictionary).get("mtime", -1)) == mtime:
		return {}  # known damaged and unchanged on disk: no re-read, no warning per call (calgap-fix C4)
	var raw: Variant = Store.read_json(p)
	if not (raw is Dictionary):
		_mark_broken(cid, mtime)
		return {}
	broken.erase(cid)
	var st: Dictionary = raw
	Model.fill(st, default_state())
	st["def"] = CalendarDef.sanitize(st["def"] if st["def"] is Dictionary else {})
	st["now"] = int(Store.f(st["now"]))
	st["start"] = int(Store.f(st["start"]))
	st["weather_seed"] = int(Store.f(st["weather_seed"]))
	if not (st["events"] is Array):
		st["events"] = []
	if not (st["weather_overrides"] is Dictionary):
		st["weather_overrides"] = {}
	if not (st["session_stamps"] is Dictionary):
		st["session_stamps"] = {}
	if not CalendarWeather.CLIMATES.has(str(st["climate"])):
		st["climate"] = "temperate"
	st["sun"] = CalendarSun.sanitize(st["sun"])
	overlay_world(cid, st)
	cache[cid] = st
	bus().virtual.erase(cid)
	bus().bump(cid)  # a (re)loaded state invalidates setup edit anchors
	_take_snapshot(cid)
	return st


## calgap-fix C4: remember that the campaign's calendar.json cannot be read. Its content is safe when the foundation
## kept a copy (Store.corrupt_backup), when this function could keep one (valid JSON that is not a calendar), or when
## the file is empty. Only then may the first change replace the file.
static func _mark_broken(cid: String, mtime: int) -> void:
	var p := path(cid)
	var backup := ""
	var safe := false
	if Store.read_failed(p):
		backup = Store.corrupt_backup(p)
		safe = not backup.is_empty() and FileAccess.file_exists(backup)
	else:
		var txt := FileAccess.get_file_as_string(p)
		if txt.strip_edges().is_empty():
			safe = true
		else:
			backup = "%s.corrupt-%s" % [p, Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-")]
			safe = Store.write_text(backup, txt, false)
			if not safe:
				backup = ""
	bus().broken[cid] = {"backup": backup, "safe": safe, "mtime": mtime}


## Problem with the campaign's calendar file, for the UI: {} = none;
## {state: "damaged", backup (file name, "" = none), safe (bool: the first change starts a new calendar file; false =
##  changes stay in memory only)} while calendar.json cannot be read;
## {state: "recovered", backup} after a damaged file was replaced by a new calendar (until dismiss_file_problem()).
static func file_problem(cid: String) -> Dictionary:
	if cid.is_empty():
		return {}
	var st := _load(cid)
	if not st.is_empty():
		var rec := str(st.get("recovered_from", ""))
		return {} if rec.is_empty() else {"state": "recovered", "backup": rec}
	var b: Dictionary = bus().broken.get(cid, {})
	if b.is_empty():
		return {}
	return {"state": "damaged", "backup": str(b.get("backup", "")).get_file(), "safe": bool(b.get("safe", false))}


## Hide the "calendar file was damaged and started anew" note.
static func dismiss_file_problem(cid: String) -> void:
	var st := peek_state(cid)
	if st.has("recovered_from"):
		st.erase("recovered_from")
		save(cid)


## Read the damaged calendar file again (e.g. after it was repaired by hand). True when it is readable now.
static func retry_load(cid: String) -> bool:
	bus().broken.erase(cid)
	var ok := not _load(cid).is_empty()
	if ok:
		bus().changed.emit(cid)
	return ok


## The campaign's calendar if it exists (cached or on disk), else {} — read-only use, never creates a file.
static func peek_state(cid: String) -> Dictionary:
	if cid.is_empty():
		return {}
	return _load(cid)


## State for READING (displays, Play, light, weather): the real calendar when it exists, otherwise a virtual one
## (the state a new calendar would get: first spring day 08:00, weather seed from the campaign id). The virtual state
## is never written; the first change (get_state) turns exactly it into the real calendar. {} for an empty id.
static func read_state(cid: String) -> Dictionary:
	if cid.is_empty():
		return {}
	var st := _load(cid)
	if not st.is_empty():
		return st
	var virt := bus().virtual
	if not virt.has(cid):
		virt[cid] = new_state("gregorian", seed_for(cid))
		if overlay_world(cid, virt[cid]):
			virt[cid]["now"] = CalendarDef.default_start(virt[cid]["def"])
			virt[cid]["start"] = virt[cid]["now"]
		_take_snapshot(cid)
	return virt[cid]


## The campaign's calendar state FOR CHANGING it (cached, shared — call save() after mutating): creates and writes
## the calendar on first use (from the virtual state shown so far). {} for an empty id.
static func get_state(cid: String) -> Dictionary:
	if cid.is_empty():
		return {}
	var st := _load(cid)
	if not st.is_empty():
		return st
	var broken: Dictionary = bus().broken.get(cid, {})
	if not broken.is_empty() and not bool(broken.get("safe", false)):
		# unreadable file without a copy: work on the virtual state in memory, never overwrite the user's file
		return read_state(cid)
	st = read_state(cid)
	if not broken.is_empty():
		# calgap-fix C4: the damaged file's content is kept in its backup → the calendar shown so far becomes the new
		# file, so the GM's changes are saved; the page says so until the note is dismissed
		st["recovered_from"] = str(broken.get("backup", "")).get_file()
		bus().broken.erase(cid)
	bus().virtual.erase(cid)
	bus().cache[cid] = st
	# persist at once: the weather seed must not change between app starts
	if DirAccess.dir_exists_absolute(App.ws("campaigns", cid)):
		Store.write_json(path(cid), st)
	bus().bump(cid)
	_stamp_running_sessions(cid)
	return st


## A calendar created while a session of the campaign is already running: that session starts at the calendar's
## current time (the automatic stamps only exist for campaigns that have a calendar).
static func _stamp_running_sessions(cid: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or not tree.root.has_node("Campaigns"):
		return
	var st: Dictionary = bus().cache.get(cid, {})
	if st.is_empty():
		return
	var stamps: Dictionary = st["session_stamps"]
	for s in Campaigns.list_sessions(cid):
		var sid := str(s.get("id", ""))
		if str(s.get("status", "")) == "running" and not sid.is_empty() and not stamps.has(sid):
			stamps[sid] = {"start": int(st["now"])}
	if not stamps.is_empty() and DirAccess.dir_exists_absolute(App.ws("campaigns", cid)):
		Store.write_json(path(cid), st)


## True when the campaign has a real calendar (cached or on disk) — a virtual one (read_state) does not count.
static func has_calendar(cid: String) -> bool:
	return not cid.is_empty() and (bus().cache.has(cid) or FileAccess.file_exists(path(cid)))


## -> false when the file could not be written (Store tells the GM and tries again; the change stays in memory).
static func save(cid: String, notify: bool = true) -> bool:
	if cid.is_empty():
		return false
	if not bus().cache.has(cid):
		if notify and bus().virtual.has(cid) and bus().broken.has(cid):
			# damaged file that cannot be replaced safely: the change lives in memory only (the page says so)
			bus().bump(cid)
			bus().changed.emit(cid)
			_emit_live_changes(cid)
		return false
	var ok := false
	if DirAccess.dir_exists_absolute(App.ws("campaigns", cid)):
		ok = Store.write_json(path(cid), bus().cache[cid])
	_share(cid)
	bus().bump(cid)
	if notify:
		bus().changed.emit(cid)
		_emit_live_changes(cid)
	return ok


# ---------------------------------------------------------------- the world's calendar (December 2026)
# Months, weekdays, holidays (def), climate, temperature unit and sun belong to the WORLD (world.calendar): every
# campaign of a world uses them; the date, events, weather and session stamps stay with the campaign.

const WORLD_KEYS := ["def", "climate", "temp_unit", "sun"]
static var _sharing := false


## The parts of a campaign's calendar that belong to its world ({} = the campaign has no calendar yet).
static func world_part(cid: String) -> Dictionary:
	var st := peek_state(cid)
	var out := {}
	if not st.is_empty():
		for k: String in WORLD_KEYS:
			out[k] = st[k].duplicate(true) if (st[k] is Dictionary or st[k] is Array) else st[k]
	return out


static func _world_of(cid: String) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or not tree.root.has_node("Campaigns"):
		return {}
	if Atlas.is_world(cid):                  # a world without a campaign (world settings)
		return Wiki.get_world(Atlas.world_of(cid))
	var c := Campaigns.get_campaign(cid)
	return Wiki.get_world(str(c.get("world_id", ""))) if not c.is_empty() else {}


## The `cid` for changing the calendar of a world: its current campaign, or – while it has none – the world itself
## (Atlas.world_key(): read from the world, saved into it, no file of its own).
static func for_world(wid: String) -> String:
	var cid := WorldContext.campaign_id(wid)
	if not cid.is_empty():
		return cid
	var key := Atlas.world_key(wid)
	bus().cache.erase(key)
	bus().virtual.erase(key)
	return key


## Takes the world's calendar parts into `st` (no remapping: they agree unless edited outside). True if it had some.
static func overlay_world(cid: String, st: Dictionary) -> bool:
	var wc: Variant = _world_of(cid).get("calendar", {})
	if not (wc is Dictionary) or not (wc as Dictionary).has("def"):
		return false
	st["def"] = CalendarDef.sanitize((wc["def"] as Dictionary).duplicate(true)) if wc["def"] is Dictionary else st["def"]
	if CalendarWeather.CLIMATES.has(str(wc.get("climate", ""))):
		st["climate"] = str(wc["climate"])
	if str(wc.get("temp_unit", "")) in ["C", "F"]:
		st["temp_unit"] = str(wc["temp_unit"])
	if wc.get("sun") is Dictionary:
		st["sun"] = CalendarSun.sanitize((wc["sun"] as Dictionary).duplicate(true))
	return true


## After a campaign's calendar changed: the world gets its parts and the other campaigns of the world follow
## (their dates keep year / month / day, set_definition).
static func _share(cid: String) -> void:
	if _sharing:
		return
	var w := _world_of(cid)
	var st: Dictionary = bus().cache.get(cid, {})
	if w.is_empty() or st.is_empty():
		return
	var part := world_part(cid)
	if str(part) == str(w.get("calendar", {})):
		return
	w["calendar"] = part
	Wiki.save_world(w)
	_sharing = true
	for c: Dictionary in Wiki.campaigns_of(str(w["id"])):
		var other := str(c["id"])
		if other == cid or not has_calendar(other):
			if other != cid:
				bus().virtual.erase(other)          # read_state builds it again from the world
			continue
		var ost := get_state(other)
		if str(ost.get("def")) != str(part["def"]):
			set_definition(other, part["def"])
		for k: String in ["climate", "temp_unit", "sun"]:
			ost[k] = part[k].duplicate(true) if part[k] is Dictionary else part[k]
		save(other)
	_sharing = false


## The campaign joined another world: its calendar takes the world's parts (or gives them, if the world has none).
static func adopt_world(cid: String) -> void:
	var wc: Variant = _world_of(cid).get("calendar", {})
	if not (wc is Dictionary) or not (wc as Dictionary).has("def"):
		if has_calendar(cid):
			_share(cid)
		return
	bus().virtual.erase(cid)
	if not has_calendar(cid):
		return
	_sharing = true
	var st := get_state(cid)
	if str(st["def"]) != str(wc["def"]):
		set_definition(cid, wc["def"])
	overlay_world(cid, st)
	save(cid)
	_sharing = false


## What Play & co. react to live (weather, time of day, ambience): {weather: {state, enabled, intensity, label, icon},
## phase, sounds: [tags]} of the current minute.
static func live_snapshot(cid: String) -> Dictionary:
	var w := weather_state(cid)
	var l := light_state(cid)
	return {"weather": {"state": str(w.get("state", "")), "variant": str(w.get("variant", "")), "enabled": bool(w.get("enabled", true)), "intensity": float(w.get("intensity", 0.0)),
		"label": str(w.get("label", "")), "icon": str(w.get("icon", ""))},
		"phase": str(l.get("phase", "day")), "sounds": (w.get("sounds", []) as Array).duplicate()}


static func _take_snapshot(cid: String) -> void:
	bus().snap[cid] = live_snapshot(cid)


## Compare the live snapshot with the last one and emit weather_changed / phase_changed / ambience_changed.
static func _emit_live_changes(cid: String) -> void:
	var before: Dictionary = bus().snap.get(cid, {})
	var now_s := live_snapshot(cid)
	bus().snap[cid] = now_s
	if before.is_empty():
		return
	var wb: Dictionary = before["weather"]
	var wn: Dictionary = now_s["weather"]
	if str(wb["state"]) != str(wn["state"]) or str(wb.get("variant", "")) != str(wn["variant"]) or bool(wb["enabled"]) != bool(wn["enabled"]):
		bus().weather_changed.emit(cid, wb, wn)
	if str(before["phase"]) != str(now_s["phase"]):
		bus().phase_changed.emit(cid, str(before["phase"]), str(now_s["phase"]))
	if str(before["sounds"]) != str(now_s["sounds"]):
		bus().ambience_changed.emit(cid, now_s["sounds"])


## Replace the whole state (e.g. import / tests).
static func set_state(cid: String, st: Dictionary) -> void:
	bus().cache[cid] = st
	save(cid)


static func defn(cid: String) -> Dictionary:
	var st := read_state(cid)
	return st["def"] if not st.is_empty() else CalendarDef.template("gregorian")


## Drop cached states (after files changed on disk). Call THIS one from other scripts: `CampaignCalendar.reload()`
## resolves to the class's Script resource (GDScript.reload()) in Godot 4.7, not to the static function below, so it
## never cleared the cache (found in wave 8, calgap).
static func reload_from_disk() -> void:
	_drop_cache()


## Kept for compatibility; only reachable from inside this class (see reload_from_disk()).
static func reload() -> void:
	_drop_cache()


static func _drop_cache() -> void:
	bus().cache.clear()
	bus().sun_memo.clear()
	bus().revs.clear()
	bus().virtual.clear()
	bus().snap.clear()
	bus().broken.clear()
	CalendarSun.clear_memo()


## In-memory revision of the campaign's cached calendar state (changes with every save / reload).
static func revision(cid: String) -> int:
	return int(bus().revs.get(cid, 0))

# ================================================================ time

static func now(cid: String) -> int:
	var st := read_state(cid)
	return int(st.get("now", 0))


## Move the clock to an absolute minute. Reminders are only fired for forward moves by advance().
## restart: true = this is the first day of the campaign (campaign_day() counts from it); false = keep the start
## as it is; null (default) = decide automatically: the start moves along only while the calendar is untouched
## (now == start, i.e. a fresh campaign whose date is being set up).
static func set_now(cid: String, t: int, reason: String = "set", restart: Variant = null) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	var from := int(st["now"])
	var move_start := bool(restart) if restart != null else is_fresh(cid)
	if move_start:
		st["start"] = t
	st["now"] = t
	save(cid)
	if from != t:
		bus().time_advanced.emit(cid, from, t, reason)


## Advance by `minutes` (negative = rewind, no reminders). Returns the reminder events that were passed.
static func advance(cid: String, minutes: int, reason: String = "advance") -> Array:
	var st := get_state(cid)
	if st.is_empty() or minutes == 0:
		return []
	var from := int(st["now"])
	var to := from + minutes
	st["now"] = to
	var fired: Array = []
	if minutes > 0:
		for occ in events_between(cid, from, to):
			var ev: Dictionary = occ
			if bool(ev.get("remind", true)):
				fired.append(ev)
	save(cid)
	bus().time_advanced.emit(cid, from, to, reason)
	for ev: Dictionary in fired:
		bus().reminder.emit(cid, ev)
		App.toast(I18n.t("Reminder: %s") % (str(ev.get("title", "")) + (" (%s)" % ev["place"] if not str(ev.get("place", "")).is_empty() else "")), "info")
	return fired


## The party has moved, or a region got another climate: from now on the weather is the one of the place (`zones`
## [{t, climate}] in the campaign's calendar; what was before keeps its weather).
static func moved(cid: String) -> void:
	if cid.is_empty() or Atlas.is_world(cid):
		return
	var zones: Array = read_state(cid).get("zones", [])
	var last := str((zones[-1] as Dictionary).get("climate", "")) if not zones.is_empty() else ""
	var want := str(WorldLocal.value(cid, "climate", ""))
	if want == last:
		return
	var st := get_state(cid)
	var t := int(st["now"])
	zones = (st.get("zones", []) as Array).filter(func(z: Variant) -> bool: return z is Dictionary and int(Store.f((z as Dictionary).get("t"))) < t)
	zones.append({"t": t, "climate": want})
	st["zones"] = zones.slice(-200)
	save(cid)


static func _on_atlas(cid: String) -> void:
	for c: Dictionary in Campaigns.list_campaigns():
		var id := str(c["id"])
		if (cid.is_empty() or cid == id or Atlas.is_world(cid)) and has_calendar(id):
			moved(id)


## The climate where the party was at a minute (null = now), else the one of the world.
static func climate_at(cid: String, t: Variant = null) -> String:
	var st := read_state(cid)
	return CalendarWeather.climate_in(st.get("zones", []), int(st.get("now", 0)) if t == null else int(t), str(st.get("climate", "temperate")))


static func short_rest(cid: String) -> Array:
	return advance(cid, CampaignRules.rest_minutes(cid, false), "short_rest")


static func long_rest(cid: String) -> Array:
	return advance(cid, CampaignRules.rest_minutes(cid, true), "long_rest")


static func travel(cid: String, minutes: int) -> Array:
	return advance(cid, maxi(0, minutes), "travel")


## True while the clock still stands on the campaign start (nothing advanced yet): setting the date then also
## moves the start (set_now with restart = null).
static func is_fresh(cid: String) -> bool:
	var st := read_state(cid)
	return not st.is_empty() and int(st["now"]) == int(st["start"])


## Day number of the campaign (1 = start day; 0 or negative = before the campaign started — show
## campaign_day_text() instead of the raw number).
static func campaign_day(cid: String, t: Variant = null) -> int:
	var st := read_state(cid)
	if st.is_empty():
		return 1
	var tt := int(st["now"]) if t == null else int(t)
	return CalendarDef.day_of_minute(tt) - CalendarDef.day_of_minute(int(st["start"])) + 1


## "Day 3 of the campaign", or "Before the campaign" for days before the start day (never "Day 0" / "Day -4").
static func campaign_day_text(cid: String, t: Variant = null) -> String:
	var n := campaign_day(cid, t)
	return I18n.t("Day %d of the campaign") % n if n >= 1 else I18n.t("Before the campaign")


## "Thursday, 10 March 1000, 08:30" — for logs and session stamps.
static func now_text(cid: String) -> String:
	if cid.is_empty():
		return ""
	return CalendarDef.datetime_text(defn(cid), now(cid))


static func date_text(cid: String, t: int) -> String:
	return CalendarDef.date_text(defn(cid), t)


## Snapshot for logs: {minute, text, date, time, day (campaign day, < 1 before the start), day_text ("Day 3 of the
## campaign" / "Before the campaign"), weather (label), temp, phase}.
static func stamp(cid: String) -> Dictionary:
	var t := now(cid)
	var def := defn(cid)
	var w := weather_state(cid)
	var l := light_state(cid)
	return {"minute": t, "text": CalendarDef.datetime_text(def, t), "date": CalendarDef.date_text(def, t), "time": CalendarDef.time_text(t, def),
		"day": campaign_day(cid, t), "day_text": campaign_day_text(cid, t), "weather": str(w.get("label", "")), "temp": str(w.get("temp_text", "")), "phase": str(l["phase"])}

# ================================================================ calendar settings

## Switch the calendar definition, keeping year / month / day / time where possible — for the clock, the campaign
## start, events, session stamps and the GM weather overrides (everything stored as absolute minutes).
## month_map: for each month of the old definition (the anchor's, when an anchor is given) its 1-based month in
##   `def`, 0 = removed (dates in a removed month move to day 1 of the next kept month at the same time of day, or to
##   the last day of the previous one when it was the last month). [] = by month number (template switches).
##   Use removal_map() / insertion_map() for the setup's add / remove buttons.
## anchor: from definition_anchor(), for a setup edit session. While nothing but these set_definition calls changed
##   the calendar since, every date is remapped from the anchor's values, so shortening a month and lengthening it
##   again gives every clamped date back. A stale anchor (the clock / events / anything else changed) is re-taken
##   from the current state first. The anchor is updated in place.
static func set_definition(cid: String, def: Dictionary, month_map: Array = [], anchor: Dictionary = {}) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	def = CalendarDef.sanitize(def)
	var old: Dictionary = st["def"]
	var mm := month_map
	if mm.is_empty():
		mm = infer_month_map(old, def)
	month_map = mm
	var use_anchor := anchor.has("rev") or anchor.has("take")
	if use_anchor:
		if int(anchor.get("rev", -1)) != revision(cid) or str(anchor.get("cid", "")) != cid:
			_take_anchor(cid, anchor)
		else:
			_restore_anchor(st, anchor)
		old = anchor["def"]
		mm = compose_month_maps(anchor["month_map"], month_map, (st["def"]["months"] as Array).size(), (def["months"] as Array).size())
	var plan := _month_plan(old, def, mm)
	for key in ["now", "start"]:
		st[key] = _remap(old, def, plan, int(st[key]))
	# events keep their calendar date too
	for ev: Dictionary in st["events"]:
		ev["minute"] = _remap(old, def, plan, int(Store.f(ev.get("minute", 0))))
	# session stamps
	var stamps: Dictionary = st["session_stamps"]
	for sid: Variant in stamps:
		var sv: Variant = stamps[sid]
		if not (sv is Dictionary):
			continue
		for which in ["start", "end"]:
			if (sv as Dictionary).has(which):
				sv[which] = _remap(old, def, plan, int(Store.f(sv[which])))
	# GM weather overrides: key = step of the moment they were set → same calendar date/time in the new calendar
	var ovs: Dictionary = st["weather_overrides"]
	var remapped := {}
	var keys: Array = []
	for k: Variant in ovs:
		if str(k).is_valid_int() and ovs[k] is Dictionary:
			keys.append(int(str(k)))
	keys.sort()  # later overrides win when two land in the same step
	for k: int in keys:
		var ov: Dictionary = (ovs[str(k)] as Dictionary).duplicate()
		var t := _remap(old, def, plan, CalendarWeather.override_start(ov, k))
		ov["start"] = t
		remapped[str(CalendarWeather.step_of(t))] = ov
	st["weather_overrides"] = remapped
	# calgap: the hand-set sun table follows its months (removed months drop their row)
	var sun := sun_settings(cid)
	if (sun.get("table", []) as Array).size() > 0:
		sun["table"] = CalendarSun.remap_table(sun["table"], plan, (def["months"] as Array).size())
	st["def"] = def
	if use_anchor:
		anchor["month_map"] = _norm_map(mm, (old["months"] as Array).size(), (def["months"] as Array).size())
	save(cid)
	if use_anchor:
		anchor["rev"] = revision(cid)


## Choose another calendar (a template or a calendar file). Between two calendars with months every date keeps its
## year / month / day (set_definition). From or to a day counter that makes no sense (year 1000 would become day
## 359 971): there the number of days since the campaign start is kept. start (minute in the new calendar, or null):
## the first day a calendar file proposes; used while the campaign has not moved yet, and as the new first day after
## a counter.
static func switch_calendar(cid: String, def: Dictionary, start: Variant = null) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	def = CalendarDef.sanitize(def.duplicate(true))
	var counter := CalendarDef.is_counter(def) or CalendarDef.is_counter(st["def"])
	if not counter and (start == null or not is_fresh(cid)):
		set_definition(cid, def)
		return
	var first := 0 if CalendarDef.is_counter(def) else (CalendarDef.default_start(def) if start == null else int(start))
	_shift_days(st, CalendarDef.day_of_minute(first) - CalendarDef.day_of_minute(int(st["start"])))
	if st.get("sun") is Dictionary:
		st["sun"]["table"] = []          # hand-set sun times belong to the months of the old calendar
	st["def"] = def
	save(cid)


static func _shift_days(st: Dictionary, days: int) -> void:
	var delta := days * CalendarDef.MIN_PER_DAY
	for key in ["now", "start"]:
		st[key] = int(st[key]) + delta
	for ev: Dictionary in st["events"]:
		ev["minute"] = int(Store.f(ev.get("minute", 0))) + delta
	for sv: Variant in (st["session_stamps"] as Dictionary).values():
		if sv is Dictionary:
			for which in ["start", "end"]:
				if (sv as Dictionary).has(which):
					sv[which] = int(Store.f(sv[which])) + delta
	var moved := {}
	for k: Variant in st["weather_overrides"]:
		var ov: Variant = st["weather_overrides"][k]
		if str(k).is_valid_int() and ov is Dictionary:
			var t := CalendarWeather.override_start(ov, int(str(k))) + delta
			ov["start"] = t
			moved[str(CalendarWeather.step_of(t))] = ov
	st["weather_overrides"] = moved


## True when "Day 12" (a counter that starts on day 1) already says what campaign_day_text() would repeat.
static func counts_days(cid: String) -> bool:
	var st := read_state(cid)
	return not st.is_empty() and CalendarDef.is_counter(st["def"]) and CalendarDef.day_of_minute(int(st["start"])) == 0


## Absolute minute t of calendar `old` → the same year / month / day / time in calendar `def` (day clamped to the
## month). month_map: see set_definition ([] = same month number, clamped to the number of months).
static func remap_minute(old: Dictionary, def: Dictionary, t: int, month_map: Array = []) -> int:
	return _remap(old, def, _month_plan(old, def, month_map), t)


## Month map guessed from the month names when months were only removed or only added (names unique, order kept):
## e.g. a definition without "March" maps April → 3. [] (= by month number) otherwise, e.g. for template switches or
## when the month count is unchanged (renames).
static func infer_month_map(old: Dictionary, def: Dictionary) -> Array:
	var a: Array = []
	var b: Array = []
	for m: Dictionary in old["months"]:
		a.append(str(m["name"]))
	for m: Dictionary in def["months"]:
		b.append(str(m["name"]))
	if a.size() == b.size() or not _unique_names(a) or not _unique_names(b):
		return []
	var small := b if b.size() < a.size() else a
	var big := a if b.size() < a.size() else b
	# the smaller list must be a subsequence of the bigger one
	var pos: Array = []
	var j := 0
	for name: String in small:
		while j < big.size() and big[j] != name:
			j += 1
		if j >= big.size():
			return []
		pos.append(j)
		j += 1
	var out: Array = []
	if b.size() < a.size():
		# removal: old month i → its 1-based index in the new list, 0 when gone
		for i in a.size():
			var k := pos.find(i)
			out.append(k + 1 if k >= 0 else 0)
	else:
		for i in a.size():
			out.append(int(pos[i]) + 1)
	return out


static func _unique_names(names: Array) -> bool:
	var seen := {}
	for n: String in names:
		if seen.has(n):
			return false
		seen[n] = true
	return true


## month_map for removing month `index` (0-based) from a definition with `count` months.
static func removal_map(count: int, index: int) -> Array:
	var out: Array = []
	for i in count:
		out.append(0 if i == index else (i + 1 if i < index else i))
	return out


## month_map for inserting a new month at `index` (0-based; index == count appends).
static func insertion_map(count: int, index: int) -> Array:
	var out: Array = []
	for i in count:
		out.append(i + 1 if i < index else i + 2)
	return out


## Chain two month maps: a (anchor months → current months) then b (current → new). Result: anchor → new.
static func compose_month_maps(a: Array, b: Array, cur_count: int, new_count: int) -> Array:
	var nb := _norm_map(b, cur_count, new_count)
	var out: Array = []
	for x: Variant in a:
		var m := int(x)
		out.append(0 if m <= 0 or m > nb.size() else int(nb[m - 1]))
	return out


## A month map with one entry per old month, values 0 (removed) or 1..new_count. [] = by number, clamped.
static func _norm_map(map: Array, old_count: int, new_count: int) -> Array:
	var out: Array = []
	for i in old_count:
		var m := (i + 1) if i >= map.size() else int(map[i])
		out.append(0 if m <= 0 else mini(m, new_count))
	return out


## Per old month: [new month, mode] — mode 0 = same day (clamped), 1 = day 1 (removed month → next kept month),
## 2 = last day (removed last month → previous kept month).
static func _month_plan(old: Dictionary, def: Dictionary, month_map: Array) -> Array:
	var n_old := (old["months"] as Array).size()
	var n_new := maxi(1, (def["months"] as Array).size())
	var map := _norm_map(month_map, n_old, n_new)
	var plan: Array = []
	for i in n_old:
		var m := int(map[i])
		if m > 0:
			plan.append([m, 0])
			continue
		var found: Array = []
		for j in range(i + 1, n_old):
			if int(map[j]) > 0:
				found = [int(map[j]), 1]
				break
		if found.is_empty():
			for j in range(i - 1, -1, -1):
				if int(map[j]) > 0:
					found = [int(map[j]), 2]
					break
		plan.append(found if not found.is_empty() else [mini(i + 1, n_new), 0])
	return plan


static func _remap(old: Dictionary, def: Dictionary, plan: Array, t: int) -> int:
	var d := CalendarDef.split(old, t)
	var y := int(d["year"])
	var mi := clampi(int(d["month"]), 1, maxi(1, plan.size())) - 1
	var m := 1
	var mode := 0
	if mi < plan.size():
		m = int(plan[mi][0])
		mode = int(plan[mi][1])
	m = clampi(m, 1, maxi(1, (def["months"] as Array).size()))
	var mlen := maxi(1, CalendarDef.month_length(def, y, m))
	var day := 1 if mode == 1 else (mlen if mode == 2 else clampi(int(d["day"]), 1, mlen))
	return CalendarDef.to_minute(def, y, m, day, int(d["hour"]), int(d["minute"]))


## Anchor for a calendar-setup edit session: pass the same dictionary to every set_definition() of the session.
## It holds the definition and every dated value from its start (see set_definition).
static func definition_anchor(cid: String) -> Dictionary:
	var a := {"take": true}
	if not get_state(cid).is_empty():
		_take_anchor(cid, a)
	return a


static func _take_anchor(cid: String, a: Dictionary) -> void:
	var st := get_state(cid)
	a.clear()
	a["cid"] = cid
	a["def"] = (st["def"] as Dictionary).duplicate(true)
	a["now"] = int(st["now"])
	a["start"] = int(st["start"])
	var evs := {}
	for ev: Dictionary in st["events"]:
		evs[str(ev.get("id", ""))] = int(Store.f(ev.get("minute", 0)))
	a["events"] = evs
	a["stamps"] = (st["session_stamps"] as Dictionary).duplicate(true)
	a["overrides"] = (st["weather_overrides"] as Dictionary).duplicate(true)
	a["sun_table"] = (sun_settings(cid).get("table", []) as Array).duplicate(true)
	a["month_map"] = _norm_map([], (st["def"]["months"] as Array).size(), (st["def"]["months"] as Array).size())
	a["rev"] = revision(cid)


## Put the anchor's dated values back (only called while nothing else changed the state since the anchor).
static func _restore_anchor(st: Dictionary, a: Dictionary) -> void:
	st["now"] = int(a["now"])
	st["start"] = int(a["start"])
	var evs: Dictionary = a["events"]
	for ev: Dictionary in st["events"]:
		var id := str(ev.get("id", ""))
		if evs.has(id):
			ev["minute"] = int(evs[id])
	st["session_stamps"] = (a["stamps"] as Dictionary).duplicate(true)
	st["weather_overrides"] = (a["overrides"] as Dictionary).duplicate(true)
	if a.has("sun_table") and st.get("sun") is Dictionary:
		st["sun"]["table"] = (a["sun_table"] as Array).duplicate(true)


static func set_option(cid: String, key: String, value: Variant) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	st[key] = value
	save(cid)

# ================================================================ events

static func new_event(t: int, title: String = "") -> Dictionary:
	return {"id": Store.new_id(), "title": title, "note": "", "minute": t, "all_day": true, "repeat": "none", "remind": true}


static func events(cid: String) -> Array:
	var st := read_state(cid)
	return st.get("events", [])


static func add_event(cid: String, ev: Dictionary) -> Dictionary:
	var st := get_state(cid)
	if st.is_empty():
		return {}
	Model.fill(ev, new_event(int(Store.f(ev.get("minute", 0)))))
	(st["events"] as Array).append(ev)
	save(cid)
	return ev


static func update_event(cid: String, ev: Dictionary) -> void:
	var list: Array = get_state(cid).get("events", [])
	for i in list.size():
		if str(list[i].get("id", "")) == str(ev.get("id", "")):
			list[i] = ev
			save(cid)
			return
	add_event(cid, ev)


static func delete_event(cid: String, id: String) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	st["events"] = (st["events"] as Array).filter(func(e: Variant) -> bool: return str((e as Dictionary).get("id", "")) != id)
	save(cid)


## Does `ev` occur on the absolute day? (repeat "yearly": same month + day in every later year)
static func _occurs(def: Dictionary, ev: Dictionary, abs_day: int) -> bool:
	var t := int(Store.f(ev.get("minute", 0)))
	var ev_day := CalendarDef.day_of_minute(t)
	if ev_day == abs_day:
		return true
	if str(ev.get("repeat", "none")) != "yearly" or abs_day < ev_day:
		return false
	var a := CalendarDef.date_of(def, ev_day)
	var b := CalendarDef.date_of(def, abs_day)
	return int(a["month"]) == int(b["month"]) and int(a["day"]) == int(b["day"])


## Events on an absolute day, each a copy with `at` = minute of that occurrence, sorted by time.
static func events_on_day(cid: String, abs_day: int) -> Array:
	var def := defn(cid)
	var out: Array = []
	for ev: Dictionary in events(cid):
		if _occurs(def, ev, abs_day):
			var occ := ev.duplicate()
			var mod := 0 if bool(ev.get("all_day", true)) else CalendarDef.minute_of_day(int(Store.f(ev.get("minute", 0))))
			occ["at"] = abs_day * CalendarDef.MIN_PER_DAY + mod
			out.append(occ)
	out.append_array(WorldFeasts.on_day(cid, def, abs_day))
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["at"]) < int(y["at"]))
	return out


## Event occurrences with from < at <= to (scans at most ~2 years of days for yearly events).
static func events_between(cid: String, from: int, to: int) -> Array:
	var out: Array = []
	if to <= from or (events(cid).is_empty() and WorldFeasts.list(WorldPrefs.world_for(cid)).is_empty()):
		return out
	var d0 := CalendarDef.day_of_minute(from)
	var d1 := CalendarDef.day_of_minute(to)
	if d1 - d0 > 800:
		# very long jump: one-off events only
		for ev: Dictionary in events(cid):
			var t := int(Store.f(ev.get("minute", 0)))
			if bool(ev.get("all_day", true)):
				t = CalendarDef.day_of_minute(t) * CalendarDef.MIN_PER_DAY
			if t > from and t <= to:
				var occ := ev.duplicate()
				occ["at"] = t
				out.append(occ)
		return out
	for d in range(d0, d1 + 1):
		for occ: Dictionary in events_on_day(cid, d):
			if int(occ["at"]) > from and int(occ["at"]) <= to:
				out.append(occ)
	return out


## Map abs day -> number of events in [first_day, last_day] (for month views).
static func event_counts(cid: String, first_day: int, last_day: int) -> Dictionary:
	var out := {}
	if events(cid).is_empty() and WorldFeasts.list(WorldPrefs.world_for(cid)).is_empty():
		return out
	for d in range(first_day, last_day + 1):
		var n := events_on_day(cid, d).size()
		if n > 0:
			out[d] = n
	return out

# ================================================================ sessions

## Record the in-game time at which a real-world session started / ended. which: "start" | "end".
static func mark_session(cid: String, sid: String, which: String, t: Variant = null) -> void:
	var st := get_state(cid)
	if st.is_empty() or sid.is_empty():
		return
	var stamps: Dictionary = st["session_stamps"]
	var s: Dictionary = stamps.get(sid, {})
	s[which] = int(st["now"]) if t == null else int(t)
	stamps[sid] = s
	save(cid)


## {sid: {start?, end?}} (abs minutes).
static func session_stamps(cid: String) -> Dictionary:
	var st := read_state(cid)
	return st.get("session_stamps", {})


## [{session_id, which, minute}] of stamps on an absolute day.
static func sessions_on_day(cid: String, abs_day: int) -> Array:
	var out: Array = []
	var stamps := session_stamps(cid)
	for sid: String in stamps:
		var s: Dictionary = stamps[sid]
		for which in ["start", "end"]:
			if s.has(which) and CalendarDef.day_of_minute(int(Store.f(s[which]))) == abs_day:
				out.append({"session_id": sid, "which": which, "minute": int(Store.f(s[which]))})
	return out


static func _snapshot_sessions() -> void:
	for c in Campaigns.list_campaigns():
		for s in Campaigns.list_sessions(str(c["id"])):
			bus().status[str(s["id"])] = str(s["status"])


## Automatic stamps: a session switching to "running" gets a start stamp, to "done" an end stamp.
static func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind != "session" or id.is_empty():
		return
	for c in Campaigns.list_campaigns():
		var cid := str(c["id"])
		var s := Campaigns.get_session(cid, id)
		if s.is_empty():
			continue
		var status := str(s["status"])
		var before := str(bus().status.get(id, "planned"))
		bus().status[id] = status
		if status == before or not has_calendar(cid):
			return
		var stamps: Dictionary = session_stamps(cid).get(id, {})
		if status == "running" and not stamps.has("start"):
			mark_session(cid, id, "start")
		elif status == "done" and not stamps.has("end"):
			mark_session(cid, id, "end")
		return

# ================================================================ weather

## Context for CalendarWeather (seed, climate, overrides, season per step via this campaign's calendar).
static func weather_ctx(cid: String) -> Dictionary:
	var st := read_state(cid)
	var def := defn(cid)
	var memo := {}
	var season_of_step := func(step: int) -> String:
		var day := CalendarDef.day_of_minute(step * CalendarWeather.STEP_MIN)
		if not memo.has(day):
			memo[day] = CalendarDef.season_of(def, day)
		return memo[day]
	return {"seed": int(st.get("weather_seed", 0)), "climate": str(st.get("climate", "temperate")), "zones": st.get("zones", []),
		"overrides": st.get("weather_overrides", {}), "season_of_step": season_of_step}


## Weather at minute t (default: now) + display keys: label, icon, temp_text, wind_text, fx (TV effect ids),
## sounds (library tags), enabled. With weather switched off: state "clear", enabled false.
static func weather_state(cid: String, t: Variant = null) -> Dictionary:
	var st := read_state(cid)
	if st.is_empty():
		return {}
	var tt := int(st["now"]) if t == null else int(t)
	var w := CalendarWeather.at(weather_ctx(cid), tt)
	var enabled := bool(st.get("weather_enabled", true))
	if not enabled:
		w["state"] = "clear"
		w["intensity"] = 0.0
		w["wind"] = 0.1
		w["override"] = ""
		w["forced"] = false
		w.erase("variant")
	var night := _is_night(cid, tt)
	w["enabled"] = enabled
	w["label"] = CalendarWeather.label(str(w["state"]))
	w["icon"] = CalendarWeather.icon(str(w["state"]), night)
	var kind := WeatherKinds.shown_kind(w)
	if w.has("variant") or (kind == "blizzard" and w["state"] == "storm"):
		w["label"] = WeatherKinds.label(kind)
		w["icon"] = WeatherKinds.icon(kind)
	w["temp_text"] = CalendarWeather.temp_text(float(w["temp"]), str(st.get("temp_unit", "C")))
	w["wind_text"] = CalendarWeather.wind_label(float(w["wind"]))
	w["fx"] = CalendarWeather.fx_ids(w) if enabled else []
	w["sounds"] = CalendarWeather.sound_tags(w, night)
	return w


## Weather for each 4-hour block of an absolute day: [{hour, …weather_state}].
static func day_forecast(cid: String, abs_day: int) -> Array:
	var out: Array = []
	for h in range(0, 24, 4):
		var w := weather_state(cid, abs_day * CalendarDef.MIN_PER_DAY + h * 60 + 120)
		w["hour"] = h
		out.append(w)
	return out


## Representative weather of a day (noon block) for month views.
static func day_weather(cid: String, abs_day: int) -> Dictionary:
	return weather_state(cid, abs_day * CalendarDef.MIN_PER_DAY + 12 * 60)


## GM sets the weather from now on: it holds `hold` minutes (at least CalendarWeather.HOLD_MIN = 4 h; 1440 = a day;
## -1 = until the GM sets other weather or goes back to the generated weather), keeps the GM's type and intensity
## while it lasts and then evolves naturally. variant: a special form of the state (WeatherKinds.TO_CALENDAR), "" = none.
static func set_weather(cid: String, state: String, intensity: float = 0.6, hold: int = CalendarWeather.HOLD_MIN, variant: String = "") -> void:
	var st := get_state(cid)
	if st.is_empty() or not CalendarWeather.STATES.has(state):
		return
	var t := int(st["now"])
	var step := CalendarWeather.step_of(t)
	var ov := {"state": state, "intensity": clampf(intensity, 0.0, 1.0), "start": t}
	if hold != CalendarWeather.HOLD_MIN:
		ov["hold"] = -1 if hold < 0 else maxi(CalendarWeather.HOLD_MIN, hold)
	if not variant.is_empty():
		ov["variant"] = variant
	(st["weather_overrides"] as Dictionary)[str(step)] = ov
	st["weather_enabled"] = true
	save(cid)


## A kind of the map weather (WeatherKinds.KINDS) at its full strength.
static func set_kind(cid: String, kind: String, hold: int = CalendarWeather.HOLD_MIN) -> void:
	var to: Array = WeatherKinds.TO_CALENDAR.get(kind, [])
	if not to.is_empty():
		set_weather(cid, to[0], 1.0, hold, to[1])


## New random weather front starting now (drawn from the climate, not the current state).
static func reroll_weather(cid: String) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	var t := int(st["now"])
	var ctx := weather_ctx(cid)
	var season := str((ctx["season_of_step"] as Callable).call(CalendarWeather.step_of(t)))
	var cur := str(weather_state(cid)["state"])
	var w: Array = (CalendarWeather.season_data(climate_at(cid), season)["w"] as Array).duplicate()
	var idx := CalendarWeather.STATES.find(cur)
	if idx >= 0:
		w[idx] = float(w[idx]) * 0.15
	var state := CalendarWeather._pick(CalendarWeather.STATES, w, randf())
	set_weather(cid, state, randf_range(0.3, 1.0))


## The GM override that drives the weather at minute t (default now): {step: String, state, intensity, start,
## forced: bool (its state still unchanged)} or {} when the weather is generated (no override since the last front).
static func active_weather_override(cid: String, t: Variant = null) -> Dictionary:
	var st := read_state(cid)
	if st.is_empty() or not bool(st.get("weather_enabled", true)):
		return {}
	var tt := int(st["now"]) if t == null else int(t)
	var ch := CalendarWeather.chain_at(weather_ctx(cid), tt)
	if not bool(ch["has_override"]):
		return {}
	var key := str(ch["override_step"])
	var out: Dictionary = (st["weather_overrides"] as Dictionary).get(key, {}).duplicate()
	out["step"] = key
	out["forced"] = bool(ch["forced"])
	return out


## Back to the generated weather: removes every GM override that drives the current weather (also one set in an
## earlier step that has evolved since, and an earlier one that would take over again once the later one is gone).
static func clear_weather_override(cid: String) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	var ovs: Dictionary = st["weather_overrides"]
	var act := active_weather_override(cid)
	if act.is_empty():
		ovs.erase(str(CalendarWeather.step_of(int(st["now"]))))
	var guard := 0
	while not act.is_empty() and guard < 256:
		ovs.erase(str(act["step"]))
		guard += 1
		act = active_weather_override(cid)
	save(cid)


## Effect strengths for WeatherFx.set_effects() (PlayFx-compatible keys rain/snow/fog/lightning + clouds/wind).
static func fx_state(cid: String) -> Dictionary:
	var w := weather_state(cid)
	if w.is_empty() or not bool(w.get("enabled", true)):
		return CalendarWeather.fx_state({})
	return CalendarWeather.fx_state(w)


## TV effect ids of the current weather: subset of rain, snow, fog, lightning, wind, clouds.
static func fx_ids(cid: String) -> Array:
	return weather_state(cid).get("fx", [])


## Library sound tags that fit the current weather (night-aware).
static func ambience_tags(cid: String) -> Array:
	return weather_state(cid).get("sounds", [])


## Library sound items matching the weather tags (by tag or by name), best first.
static func suggest_ambience(cid: String, limit: int = 12) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tags := ambience_tags(cid)
	if tags.is_empty() or not Library.is_loaded():
		return out
	var seen := {}
	for tag: String in tags:
		for it in Library.query({"kind": "sound", "any": [{"tags": [tag]}, {"text": tag}], "limit": limit}):
			if not seen.has(it["id"]):
				seen[it["id"]] = true
				out.append(it)
			if out.size() >= limit:
				return out
	return out

# ================================================================ light

## Sun of an absolute day (CalendarSun.day with this campaign's sun settings, calendar and climate):
## {sunrise, sunset (minutes of day; -1 in polar day / night), noon, day_length (hours), polar "" | "day" | "night",
##  dawn, dusk (first / last light, -1 = none), twilight (minutes), white_night, mode, latitude, declination}.
static func sun_times(cid: String, abs_day: int) -> Dictionary:
	var st := read_state(cid)
	return CalendarSun.day(defn(cid), sun_settings(cid), CalendarWeather.climate_in(st.get("zones", []), abs_day * CalendarDef.MIN_PER_DAY + 720, str(st.get("climate", "temperate"))), abs_day)


## The campaign's sun settings (CalendarSun; a copy is NOT made — use set_sun() to change them).
static func sun_settings(cid: String) -> Dictionary:
	var st := read_state(cid)
	if st.is_empty():
		return CalendarSun.defaults()
	if not (st.get("sun") is Dictionary):
		st["sun"] = CalendarSun.defaults()
	return st["sun"]


## Change sun settings: patch keys of CalendarSun.defaults() (mode, latitude, noon_offset, equation_of_time, twilight,
## tilt, solstice_day, table). Sanitised, saved, signals emitted.
static func set_sun(cid: String, patch: Dictionary) -> void:
	var st := get_state(cid)
	if st.is_empty():
		return
	var sun: Dictionary = (st.get("sun", {}) as Dictionary).duplicate(true) if st.get("sun") is Dictionary else {}
	var was_climate := str(sun.get("mode", "climate")) == "climate"
	for k: Variant in patch:
		sun[k] = patch[k]
	# calgap-fix R2-1: leaving "From the climate" keeps the latitude the GM saw there (arctic 68°, …) instead of the
	# stored default, so the sky does not change when only the model changes
	if was_climate and str(sun.get("mode", "climate")) != "climate" and not patch.has("latitude"):
		sun["latitude"] = CalendarSun.latitude({"mode": "climate"}, str(st.get("climate", "temperate")))
	st["sun"] = CalendarSun.sanitize(sun)
	save(cid)


## Text for a sun day in UIs: "Sunrise 05:12 · Sunset 21:40" / "Midnight sun – the sun does not set" /
## "Polar night – the sun does not rise".
static func sun_text(sun: Dictionary) -> String:
	match str(sun.get("polar", "")):
		"day":
			return I18n.t("Midnight sun – the sun does not set")
		"night":
			return I18n.t("Polar night – the sun does not rise")
	return "%s %s · %s %s" % [I18n.t("Sunrise"), CalendarDef.time_text(int(sun["sunrise"])), I18n.t("Sunset"), CalendarDef.time_text(int(sun["sunset"]))]


## Longer day text for day details: day length, twilight / white night.
static func sun_detail_text(sun: Dictionary) -> String:
	var parts: Array = []
	var len_min := roundi(float(sun.get("day_length", 0.0)) * 60.0)
	if str(sun.get("polar", "")) == "":
		parts.append(I18n.t("Day length %s") % CalendarDef.duration_text(len_min))
	if bool(sun.get("white_night", false)):
		parts.append(I18n.t("White night – it never gets fully dark"))
	elif int(sun.get("dawn", -1)) >= 0:
		if str(sun.get("polar", "")) == "night":
			parts.append(I18n.t("Twilight %s – %s") % [CalendarDef.time_text(int(sun["dawn"])), CalendarDef.time_text(int(sun["dusk"]))])
		else:
			parts.append(I18n.t("First light %s · Last light %s") % [CalendarDef.time_text(int(sun["dawn"])), CalendarDef.time_text(int(sun["dusk"]))])
	elif str(sun.get("polar", "")) == "night":
		parts.append(I18n.t("No daylight at all"))
	return " · ".join(parts)


## Longest / shortest day and polar day counts of a year of the campaign's calendar (sun settings, climate):
## {longest_day, longest_minutes, shortest_day, shortest_minutes (abs days / minutes of daylight),
##  polar_day_days, polar_night_days}. Years over 400 days are sampled; memoised per settings.
static func year_sun_extremes(cid: String, year: int) -> Dictionary:
	var def := defn(cid)
	var sun := sun_settings(cid)
	var climate := str(read_state(cid).get("climate", "temperate"))
	var key := "%d|%d|%d|%s" % [year, sun.hash(), def.hash(), climate]
	var memo := bus().sun_memo
	if memo.has(key):
		return memo[key]
	var ys := CalendarDef.year_start(def, year)
	var ylen := maxi(1, CalendarDef.year_length(def, year))
	var stride := maxi(1, ylen / 400)
	var out := {"longest_day": ys, "longest_minutes": -1, "shortest_day": ys, "shortest_minutes": 100000, "polar_day_days": 0, "polar_night_days": 0}
	var best := -1.0
	var least := 1.0e9
	var i := 0
	while i < ylen:
		var d := CalendarSun.day(def, sun, climate, ys + i)
		var mins := float(d["day_length"]) * 60.0  # compared unrounded: near a solstice days differ by seconds only
		if mins > best + 0.0001:
			best = mins
			out["longest_minutes"] = roundi(mins)
			out["longest_day"] = ys + i
		if mins < least - 0.0001:
			least = mins
			out["shortest_minutes"] = roundi(mins)
			out["shortest_day"] = ys + i
		match str(d["polar"]):
			"day":
				out["polar_day_days"] = int(out["polar_day_days"]) + stride
			"night":
				out["polar_night_days"] = int(out["polar_night_days"]) + stride
		i += stride
	out["polar_day_days"] = mini(int(out["polar_day_days"]), ylen)
	out["polar_night_days"] = mini(int(out["polar_night_days"]), ylen)
	if memo.size() > 64:
		memo.clear()
	memo[key] = out
	return out


## Fraction of the year (0..1) of the longest day from the summer months: their middle (circular mean) minus the
## seasonal lag (CalendarSun.SEASON_LAG: Gregorian Jun–Aug → 21 June); 0.5 without summer months. Memoised per
## calendar definition (calgap-fix C2: it ran for every month of every sampled day).
static func summer_peak(def: Dictionary) -> float:
	var key := "sp|%d" % def.hash()
	var hit: Variant = CalendarSun._memo_get(key)
	if hit is float:
		return hit
	var v := _summer_peak(def)
	CalendarSun._memo_put(key, v)
	return v


static func _summer_peak(def: Dictionary) -> float:
	var total := 0
	for m: Dictionary in def["months"]:
		total += Store.i(m["days"])
	if total <= 0:
		return 0.5
	var sx := 0.0
	var sy := 0.0
	var pos := 0
	for m: Dictionary in def["months"]:
		var n := Store.i(m["days"])
		if str(m["season"]) == "summer":
			for i in n:
				var a := TAU * (float(pos + i) + 0.5) / float(total)
				sx += cos(a)
				sy += sin(a)
		pos += n
	if is_zero_approx(sx) and is_zero_approx(sy):
		return 0.5
	# the longest day lies before the middle of the summer months (temperature lags behind the sun by about 3.5 weeks
	# on Earth: summer Jun–Aug is centred on 16 July, the solstice is 21 June) — calgap-fix C8 (was 23 June)
	return fposmod(atan2(sy, sx) / TAU - CalendarSun.SEASON_LAG, 1.0)


static func moons_at(cid: String, t: Variant = null) -> Array:
	var def := defn(cid)
	var tt := now(cid) if t == null else int(t)
	var out: Array = []
	for m: Dictionary in def["moons"]:
		var ph := CalendarDef.moon_phase(m, float(tt) / float(CalendarDef.MIN_PER_DAY))
		var idx := CalendarDef.moon_phase_index(ph)
		out.append({"name": str(m["name"]), "phase": ph, "index": idx, "label": I18n.t(CalendarDef.MOON_PHASES[idx]),
			"illumination": CalendarDef.moon_illumination(ph), "color": str(m.get("color", ""))})
	return out


## 0 = new moon, 4 = full moon if that phase is closest to exact on this day (first moon), else -1.
static func moon_event_on_day(cid: String, abs_day: int) -> int:
	var def := defn(cid)
	if (def["moons"] as Array).is_empty():
		return -1
	return _moon_event(def["moons"][0], abs_day)


## New / full moon events of ALL moons on an absolute day: [{moon (index), name, event: 0 new | 4 full}].
static func moon_events_on_day(cid: String, abs_day: int) -> Array:
	var def := defn(cid)
	var out: Array = []
	var moons: Array = def["moons"]
	for i in moons.size():
		var ev := _moon_event(moons[i], abs_day)
		if ev >= 0:
			out.append({"moon": i, "name": str(moons[i]["name"]), "event": ev, "color": str(moons[i].get("color", ""))})
	return out


static func _moon_event(m: Dictionary, abs_day: int) -> int:
	var dist := func(d: int, target: float) -> float:
		var ph := CalendarDef.moon_phase(m, float(d) + 0.5)
		var x := absf(ph - target)
		return minf(x, 1.0 - x)
	for target in [0.0, 0.5]:
		var here: float = dist.call(abs_day, target)
		if here < 0.5 / maxf(1.0, Store.f(m["period"], 28.0)) + 0.0001 and here <= dist.call(abs_day - 1, target) and here < dist.call(abs_day + 1, target):
			return 0 if target == 0.0 else 4
	return -1


static func _is_night(cid: String, t: int) -> bool:
	var st := read_state(cid)
	return not bool(CalendarSun.sample(defn(cid), sun_settings(cid), climate_at(cid, t), t)["sun_up"])


static func phase_label(phase: String) -> String:
	return I18n.t(str(PHASE_LABELS.get(phase, phase)))


## Time-of-day light for maps flagged environment.daylight:
## {phase: dawn|day|dusk|night, ambient: Color, intensity 0..1, darkness 0..1 (= map environment darkness),
##  daylight 0..1 (smooth over the sun's altitude), sunrise, sunset (minutes of day, -1 in polar day / night),
##  noon, polar, altitude (degrees), moon_illumination}. weather = false: without the clouds and the rain.
static func light_state(cid: String, t: Variant = null, weather: bool = true) -> Dictionary:
	var st := read_state(cid)
	if st.is_empty():
		return {"phase": "day", "ambient": Color.WHITE, "intensity": 1.0, "darkness": 0.0, "daylight": 1.0, "sunrise": 360, "sunset": 1080,
			"noon": 720, "polar": "", "altitude": 45.0, "moon_illumination": 0.0}
	var tt := int(st["now"]) if t == null else int(t)
	var def := defn(cid)
	var climate := climate_at(cid, tt)
	var sun := sun_settings(cid)
	var smp := CalendarSun.sample(def, sun, climate, tt)
	var day := CalendarSun.day(def, sun, climate, CalendarDef.day_of_minute(tt))
	var moon := 0.0
	for m: Dictionary in moons_at(cid, tt):
		moon = maxf(moon, float(m["illumination"]))
	var w := weather_state(cid, tt)
	var out := light_from_daylight(float(smp["daylight"]), str(smp["phase"]), moon, CalendarWeather.light_factor(w) if weather else 1.0,
		CalendarSun.dusk_weight(float(smp["minutes_from_noon"])))
	out["sunrise"] = int(day["sunrise"])
	out["sunset"] = int(day["sunset"])
	out["noon"] = int(day["noon"])
	out["polar"] = str(day["polar"])
	out["altitude"] = float(smp["altitude"])
	WorldFeasts.paint(cid, def, tt, out)
	return out


## Pure light model (testable, fixed sunrise / sunset, sun model of wave 7): minute of day, sunrise / sunset minutes,
## moon illumination 0..1, weather factor, twilight half-width in minutes (dawn = sunrise ± twilight).
static func compute_light(m: int, sunrise: int, sunset: int, moon: float = 0.0, weather_factor: float = 1.0, twilight: float = TWILIGHT) -> Dictionary:
	var tw := maxf(1.0, twilight)
	var fm := float(m)
	var up := clampf((fm - (sunrise - tw)) / (2.0 * tw), 0.0, 1.0)
	var down := clampf(((sunset + tw) - fm) / (2.0 * tw), 0.0, 1.0)
	var daylight := minf(up, down)
	var phase := "night"
	if daylight >= 0.9995:
		phase = "day"
	elif daylight > 0.0005:
		phase = "dawn" if fm < (sunrise + sunset) * 0.5 else "dusk"
	var out := light_from_daylight(daylight, phase, moon, weather_factor)
	out["sunrise"] = sunrise
	out["sunset"] = sunset
	return out


## Light for a daylight amount (0 night … 1 full day) and phase: night → red dawn / dusk colour (GLOW) → white
## day, moonlight brightens the night, clouds / rain / fog dim and grey the daylight. dusk = share of the dusk colour
## (0..1, CalendarSun.dusk_weight; < 0 = from the phase), so the colour never swaps at solar midnight / noon.
static func light_from_daylight(daylight: float, phase: String, moon: float = 0.0, weather_factor: float = 1.0, dusk: float = -1.0) -> Dictionary:
	var x := clampf(daylight, 0.0, 1.0)
	var night := [NIGHT_AMBIENT, 0.2 + 0.16 * moon]
	var dw := clampf(dusk, 0.0, 1.0) if dusk >= 0.0 else (1.0 if phase == "dusk" else 0.0)
	var mid := _mix_light([DAWN_AMBIENT, 0.68], [DUSK_AMBIENT, 0.64], dw)
	var day := [Color.WHITE, 1.0]
	var pair: Array = _mix_light(night, mid, x / GLOW.x) if x < GLOW.x else _mix_light(mid, day, (x - GLOW.y) / (1.0 - GLOW.y))
	var ambient: Color = pair[0]
	var intensity: float = pair[1]
	var wf := clampf(weather_factor, 0.3, 1.0)
	intensity *= lerpf(1.0 - (1.0 - wf) * 0.4, wf, x)
	ambient = ambient.lerp(OVERCAST_AMBIENT, clampf((1.0 - wf) * 1.6 * x, 0.0, 0.6))
	ambient.a = 1.0
	intensity = clampf(intensity, 0.05, 1.0)
	return {"phase": phase, "ambient": ambient, "intensity": snappedf(intensity, 0.001), "darkness": snappedf(clampf(1.0 - intensity, 0.0, 0.9), 0.001),
		"daylight": snappedf(x, 0.001), "moon_illumination": snappedf(moon, 0.001)}


static func _mix_light(a: Array, b: Array, x: float) -> Array:
	x = clampf(x, 0.0, 1.0)
	return [(a[0] as Color).lerp(b[0], x), lerpf(float(a[1]), float(b[1]), x)]


## calgap: does the weather reach the party on this map? true for no map at all (theatre of the mind) and for a map
## whose ACTIVE level is open to the sky (levels[i].outdoor, default true; maps without levels count as outdoor) and
## follows the time of day (environment.daylight of the active level = the map's top-level environment).
## Play re-evaluates its weather sounds / TV weather with it on MapView.level_changed and on bus().weather_changed /
## ambience_changed instead of deciding once at scene start.
static func weather_reaches(map_doc: Dictionary) -> bool:
	if map_doc.is_empty():
		return true
	if not uses_daylight(map_doc):
		return false
	var levels: Variant = map_doc.get("levels", [])
	if not (levels is Array) or (levels as Array).is_empty():
		return true
	var active := str(map_doc.get("active_level", ""))
	for lv: Variant in levels:
		if lv is Dictionary and str((lv as Dictionary).get("id", "")) == active:
			return bool((lv as Dictionary).get("outdoor", true))
	return true  # like MapLevels.find(): an unknown active level counts as outdoor


## True when a map document opted into the daylight model (map.environment.daylight).
static func uses_daylight(map_doc: Dictionary) -> bool:
	var env: Variant = map_doc.get("environment", {})
	return env is Dictionary and bool((env as Dictionary).get(MAP_FLAG, false))


## Copy of a map environment with ambient + darkness from the campaign's light_state() when the map is flagged
## daylight (otherwise unchanged). The map's own darkness acts as a minimum (a dark forest stays dark at noon).
## weather = false: the map weather darkens the picture itself.
static func map_environment(env: Dictionary, cid: String, t: Variant = null, weather: bool = true) -> Dictionary:
	var out := env.duplicate(true)
	if not bool(env.get(MAP_FLAG, false)) or cid.is_empty():
		return out
	var l := light_state(cid, t, weather)
	out["ambient"] = Store.color_str(l["ambient"])
	out["darkness"] = maxf(Store.f(env.get("darkness", 0.0)), float(l["darkness"]))
	return out
