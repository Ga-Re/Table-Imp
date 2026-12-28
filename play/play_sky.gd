class_name PlaySky
extends Node
## Calendar → Play (wave 7, KEY playint, F6). Child of the `Play` autoload (`Play.sky`).
##
## * Time of day: a level whose environment has `daylight` on (map editor flag `environment.daylight`, or the
##   "Time of day" toggle in Play's option bar) and that is open to the sky (`levels[i].outdoor`, default true)
##   takes its ambient colour + darkness from the campaign calendar (CampaignCalendar.map_environment). The GM's
##   own darkness of that level is kept in `environment.base_darkness` / `base_ambient` (minimum darkness: a dark
##   forest stays dark at noon) — so the computed values never ratchet up when the state is saved and loaded.
## * Weather on the TV: the player window's WeatherFx follows the campaign weather while the shown level is
##   outdoor and the setting "play_weather_tv" is on (default on). Indoors / theatre of the mind: nothing runs.
## * Weather changes are logged (session log, kind "weather") and the matching library sounds are OFFERED
##   (signal `offer`, play view bar + TV tab) — added to the mixer only on a click, or automatically when the GM
##   switched on "Automatic weather sounds" (setting "play_auto_weather_sounds", default off). Layers added for
##   the weather carry `weather: true` in their scene ambience doc, so automatic mode can fade them out again.
## * playint-fix: weather sounds belong to the WEATHER, not to a scene. Every scene start re-checks them
##   (prepare_scene() before the mixer binds the scene, _scene_start_check() after): the weather sounds playing in
##   the previous scene that still fit are carried into the new scene (same node, no restart) where the weather is
##   heard; weather layers saved in the scene that no longer fit are stripped before they start (automatic mode) or
##   offered as "Stop old weather sounds" (otherwise); automatic mode adds the missing matching sounds, otherwise the
##   offer appears (once per weather: a dismissed offer stays dismissed until the weather changes).
## * playgap (wave 8): LIVE re-evaluation. PlaySky handles the calendar's live signals itself (bus().weather_changed,
##   ambience_changed, phase_changed — so calgap's CalendarPlayLink steps aside) and re-checks whether the weather is
##   HEARD whenever the party's level changes (MapView.level_changed, the TV's own level of a GM peek,
##   "Time of day" switched): day ↔ night swaps the fitting sounds (automatic) or offers them; a level where the weather
##   is not heard fades its sounds out (automatic) or offers "Stop weather sounds"; back outdoors they return / are
##   offered. "Heard" and the TV weather follow the level the PLAYERS are on (PlayLevels.tv_level(): during a GM peek
##   the party's level), the calendar light is applied to that level too.
## Everything is event driven (calendar bus / level / scene signals): idle costs nothing.

const SET_WEATHER_TV := "play_weather_tv"
const SET_AUTO_SOUNDS := "play_auto_weather_sounds"
## playgap (wave 8, calgap request): the calendar weather also over the GM's own map (default off: it animates).
const SET_WEATHER_GM := "play_weather_gm"
const MAX_SUGGEST := 4
## What the map weather lets sound itself (WeatherAudio): no library sounds on top of it.
const OWN_SOUNDS: Array[String] = ["rain", "storm", "thunder", "wind", "gust", "hail"]

## Weather / time-of-day state changed (UI refresh).
signal changed
## The weather changed and matching sounds can be added: {label, icon, items: Array[Dictionary] (library items),
## stale: Array[String] (asset ids of weather layers that no longer fit)}. Not emitted in automatic mode.
signal offer(info: Dictionary)

var campaign_id := ""
## The current offer ({} = none): see `offer`.
var current_offer: Dictionary = {}

var _weather_key := ""
var _bus_connected := false
# playint-fix: weather sounds across scenes
var _accepted: Dictionary = {}   # asset id -> layer doc (volume, random …) of the weather sounds playing for the weather
var _accepted_cid := ""
var _prev_heard := false         # the scene that is ending had its weather sounds where they are heard
var _scene_check := false        # prepare_scene() ran: bind() checks the weather sounds of the new scene
var _doc_changed := false        # prepare_scene() changed the scene's ambience (saved once the mixer has the scene)
var _dismissed_key := ""         # weather key of the offer the GM dismissed (not offered again at a scene start)
# playgap (wave 8): live re-evaluation
var _heard_state := -1           # -1 unknown, 0 / 1: the weather was (not) heard on the players' level
var _weather_batch := false      # weather_changed arrived: the ambience_changed of the same change is PlaySky's own
var _heard_queued := false


func _play() -> Node:
	return get_parent()


func _calendar_ok() -> bool:
	return not campaign_id.is_empty() and not Campaigns.get_campaign(campaign_id).is_empty() and CampaignSettings.module_on(campaign_id, "calendar")

# ================================================================ binding

## Play.scene_changed: follow the campaign of the running scene (or nothing).
func bind() -> void:
	var p := _play()
	var cid := ""
	if p != null and bool(p.call("is_running")):
		cid = str((p.call("active_scene") as Dictionary).get("campaign_id", ""))
	if cid != campaign_id:
		campaign_id = cid
		current_offer = {}
		_weather_key = _key_now()
	if not _bus_connected and not campaign_id.is_empty():
		var bus := CampaignCalendar.bus()
		bus.changed.connect(_on_calendar_changed)
		# playgap (wave 8): Play handles the live signals itself (CalendarPlayLink.play_handles_live() → it steps aside)
		bus.weather_changed.connect(_on_weather_live)
		bus.ambience_changed.connect(_on_ambience_live)
		bus.phase_changed.connect(_on_phase_live)
		_bus_connected = true
	var tvl: Variant = p.get("tv_level") if p != null else null
	if tvl is PlayTvLevel and not (tvl as PlayTvLevel).changed.is_connected(_on_tv_level_changed):
		(tvl as PlayTvLevel).changed.connect(_on_tv_level_changed)
	apply_light()
	push_window()
	if _scene_check:
		_scene_check = false
		if not campaign_id.is_empty():
			_scene_start_check()
	_heard_state = heard_now()   # the scene start decided the sounds; from now on changes are re-checked live
	changed.emit()


## playint-fix: Play._load_scene, right before the mixer binds `sc` (weather sounds belong to the weather, not to
## a scene): remembers the weather sounds of the scene that ends, carries the fitting ones into `sc` (where the
## weather is heard) and strips weather layers that no longer fit (automatic mode) — before anything starts.
func prepare_scene(sc: Dictionary) -> void:
	var cid := str(sc.get("campaign_id", ""))
	if cid != campaign_id:
		campaign_id = cid
		current_offer = {}
		_weather_key = _key_now()
	if not cid.is_empty() and cid != _accepted_cid:
		_accepted.clear()
		_accepted_cid = cid
		_dismissed_key = ""
	_scene_check = true
	_doc_changed = false
	if not _calendar_ok():
		return
	PlayAudio._normalise(sc)
	var tags := _tags()
	var a := _audio()
	# 1. the weather sounds of the scene that ends. When the weather was heard there, that set is what the GM wants
	#    now (a weather sound removed there stays removed, also where an earlier scene saved it)
	var known := a != null and a.has_scene() and _prev_heard
	if a != null and a.has_scene():
		var prev := {}
		for l in a.layers():
			if bool(l.doc.get("weather", false)):
				prev[l.asset_id()] = l.doc.duplicate()
		if known:
			_accepted = prev
		else:
			_accepted.merge(prev, true)
	var heard := _heard()
	var auto := auto_sounds() and heard
	var amb: Array = sc["ambience"]
	var present := {}
	for i in range(amb.size() - 1, -1, -1):
		var d: Dictionary = amb[i]
		var id := str(d.get("asset_id", ""))
		if not bool(d.get("weather", false)):
			present[id] = true
			continue
		if _fits(id, tags):
			if known and not _accepted.has(id):
				amb.remove_at(i)   # removed by the GM in the scene before
				_doc_changed = true
				continue
			if not _accepted.has(id):
				_accepted[id] = d.duplicate()
		elif auto:
			amb.remove_at(i)   # an earlier weather's sound: it does not even start
			_doc_changed = true
			continue
		present[id] = true
	# 2. the weather goes on: its sounds go on in the new scene (shared node in the mixer, no restart)
	if heard:
		for id: String in _accepted:
			if present.has(id) or not _fits(id, tags) or not Library.has_item(id):
				continue
			var d := Model.ambience_layer(id)
			var old: Dictionary = _accepted[id]
			for k in ["volume", "enabled", "random", "interval_min", "interval_max"]:
				if old.has(k):
					d[k] = old[k]
			d["weather"] = true
			amb.append(d)
			present[id] = true
			_doc_changed = true
	_prev_heard = heard


## The weather is heard where the party is: an outdoor level with time of day, or a scene without a map. playgap: the
## level the PLAYERS are on (during a GM peek the TV's level, not the level the GM looks at).
func _heard() -> bool:
	var p := _play()
	if p != null and _map_weather():
		var w: PlayWeather = p.get("weather")       # weather of this scene alone is not the calendar's
		return w.source == "calendar" and w.reaches_players()
	return p != null and (not bool(p.call("has_map")) or tv_follows_daylight())


## 1 / 0: the weather is (not) heard by the players right now; -1: nothing runs / no calendar.
func heard_now() -> int:
	var p := _play()
	if p == null or not bool(p.call("is_running")) or not _calendar_ok():
		return -1
	return 1 if _heard() else 0


## Sound tags of the current weather ([] without a calendar or with the weather switched off: nothing fits).
func _tags() -> Array:
	var w := weather()
	if w.is_empty() or not bool(w.get("enabled", true)):
		return []
	var tags: Array = w.get("sounds", []) if w.get("sounds") is Array else []
	if _play() != null and _play().get("weather") is PlayWeather and (_play().get("weather") as PlayWeather).sounds_itself():
		tags = tags.filter(func(t: Variant) -> bool: return not OWN_SOUNDS.has(str(t)))
	return tags


## A library sound fits the weather (by tag or by name, like CampaignCalendar.suggest_ambience).
static func _fits(asset_id: String, tags: Array) -> bool:
	var item: Dictionary = Library.get_item(asset_id)
	for tag in tags:
		if (item.get("tags", []) as Array).has(tag) or str(item.get("name", "")).to_lower().contains(str(tag).to_lower()):
			return true
	return false


## After the mixer bound a new scene: automatic mode completes the weather sounds; otherwise the matching sounds
## (where the weather is heard, unless something fitting already plays or the GM dismissed this weather's offer)
## and the weather layers that no longer fit are offered.
func _scene_start_check() -> void:
	var p := _play()
	var a := _audio()
	if p == null or a == null or not bool(p.call("is_running")) or not _calendar_ok():
		return
	if _doc_changed:
		_doc_changed = false
		a.mark_scene_dirty()
	var items := suggestions()
	var stale := stale_layers(items)
	var heard := _heard()
	if auto_sounds() and heard:
		if not items.is_empty() or not stale.is_empty():
			apply_weather_sounds(items, stale)
		current_offer = {}
		return
	var tags := _tags()
	var fitting_plays := false
	for l in a.layers():
		if l.is_active() and _fits(l.asset_id(), tags):
			fitting_plays = true
	if not heard or fitting_plays or _weather_key == _dismissed_key:
		items = []
	if items.is_empty() and stale.is_empty():
		current_offer = {}
		return
	var w := weather()
	current_offer = {"label": str(w.get("label", "")), "icon": str(w.get("icon", "cloud-rain")), "items": items, "stale": stale}
	offer.emit(current_offer)


## The live map's shown level changed (Play connects MapView.level_changed).
func on_level_changed(_level_id: String) -> void:
	apply_light()
	push_window()
	_recheck_heard_deferred()   # playgap: the players' level may be indoors now (or outdoors again)
	changed.emit()


## playgap: the TV got / lost its own level (GM peek): the weather on the TV and "heard" follow the players' level.
func _on_tv_level_changed() -> void:
	apply_light()
	push_window()
	_recheck_heard_deferred()
	changed.emit()


func _on_calendar_changed(cid: String) -> void:
	if cid != campaign_id or campaign_id.is_empty():
		return
	apply_light()
	push_window()
	var key := _key_now()
	if key != _weather_key:
		_weather_key = key
		_weather_changed()
	changed.emit()


func _key_now() -> String:
	if not _calendar_ok():
		return ""
	var w := CampaignCalendar.weather_state(campaign_id)
	return "%s|%s%s" % [str(w.get("state", "")), str(w.get("enabled", true)), "|" + str(w["variant"]) if w.has("variant") else ""]

# ================================================================ time of day

func _env() -> Dictionary:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return {}
	var m: Dictionary = p.call("active_map")
	if not (m.get("environment") is Dictionary):
		m["environment"] = Model.map()["environment"]
	return m["environment"]


## The shown level is open to the sky (MapLevels `outdoor`, default true; single-level maps: true).
func level_outdoor() -> bool:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return false
	var m: Dictionary = p.call("active_map")
	return bool(MapLevels.find(m, MapLevels.active_id(m)).get("outdoor", true))


## Time of day is switched on for the shown level (environment.daylight).
func daylight_on() -> bool:
	return bool(_env().get(CampaignCalendar.MAP_FLAG, false))


## The shown level follows the calendar's time of day right now.
func follows_daylight() -> bool:
	return daylight_on() and level_outdoor() and _calendar_ok()


## playgap: id of the level the players see (PlayLevels.tv_level(): the party's level during a GM peek).
func _tv_level_id() -> String:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return ""
	return PlayLevels.tv_level()


## Environment dictionary of the players' level (the shown level's unless the GM peeks at another one).
func _tv_env() -> Dictionary:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return {}
	var m: Dictionary = p.call("active_map")
	var lid := _tv_level_id()
	if lid.is_empty() or lid == MapLevels.active_id(m):
		return _env()
	var data := MapLevels.data_of(m, lid)
	if not (data.get("environment") is Dictionary):
		data["environment"] = Model.map()["environment"]
	return data["environment"]


## The level the players see follows the calendar's time of day (same rule as follows_daylight()).
func tv_follows_daylight() -> bool:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return false
	var m: Dictionary = p.call("active_map")
	var lid := _tv_level_id()
	if lid.is_empty() or lid == MapLevels.active_id(m):
		return follows_daylight()
	return bool(_tv_env().get(CampaignCalendar.MAP_FLAG, false)) and bool(MapLevels.find(m, lid).get("outdoor", true)) and _calendar_ok()


## Switch "time of day" for the shown level (live map only; saved with the scene state).
func set_daylight(on: bool) -> void:
	var env := _env()
	if env.is_empty() or on == daylight_on():
		return
	if on:
		env["base_darkness"] = Store.f(env.get("darkness", 0.0))
		env["base_ambient"] = str(env.get("ambient", "#ffffff"))
		env[CampaignCalendar.MAP_FLAG] = true
		apply_light()
	else:
		env[CampaignCalendar.MAP_FLAG] = false
		_restore_base(env)
		_update_view()
	push_window()
	_dirty()
	_recheck_heard_deferred()   # playgap: the weather may (not) be heard on this level now
	changed.emit()


func _restore_base(env: Dictionary) -> void:
	if env.has("base_darkness"):
		env["darkness"] = Store.f(env["base_darkness"])
	if env.has("base_ambient"):
		env["ambient"] = str(env["base_ambient"])
	env.erase("base_darkness")
	env.erase("base_ambient")


## The GM's own darkness of the shown level (the minimum while the time of day applies).
func base_darkness() -> float:
	var env := _env()
	return Store.f(env.get("base_darkness", env.get("darkness", 0.0)))


## Darkness slider while the time of day applies: sets the minimum and recomputes.
func set_base_darkness(v: float) -> void:
	var env := _env()
	if env.is_empty():
		return
	env["base_darkness"] = clampf(v, 0.0, 1.0)
	apply_light(true)


## A light preset (Day / Dusk / Night / Darkness) replaces the time of day of the shown level.
func clear_daylight_for_preset() -> void:
	var env := _env()
	if env.is_empty() or not daylight_on():
		return
	env[CampaignCalendar.MAP_FLAG] = false
	env.erase("base_darkness")
	env.erase("base_ambient")
	changed.emit()


## Apply the calendar light to the shown level (no-op unless it follows the time of day) — and (playgap) to the level
## the TV shows during a GM peek, so the party's picture changes with the time of day too.
func apply_light(force: bool = false) -> void:
	var env := _env()
	if env.is_empty():
		return
	if _apply_env(env, follows_daylight(), daylight_on(), force):
		_update_view()
		_dirty()
	var p := _play()
	var tvl: Variant = p.get("tv_level") if p != null else null
	if tvl is PlayTvLevel and (tvl as PlayTvLevel).is_active():
		var tenv := _tv_env()
		if not is_same(tenv, env) and _apply_env(tenv, tv_follows_daylight(), bool(tenv.get(CampaignCalendar.MAP_FLAG, false)), force):
			(tvl as PlayTvLevel).environment_changed()
			_dirty()


## Calendar light into one level's environment. Returns true when it changed.
func _apply_env(env: Dictionary, follows: bool, daylight: bool, force: bool) -> bool:
	if not follows:
		# switched on but indoors / no calendar: keep (or put back) the GM's own values
		if env.has("base_darkness") and not daylight:
			_restore_base(env)
			return true
		return false
	if not env.has("base_darkness"):
		env["base_darkness"] = Store.f(env.get("darkness", 0.0))
	if not env.has("base_ambient"):
		env["base_ambient"] = str(env.get("ambient", "#ffffff"))
	var src := {CampaignCalendar.MAP_FLAG: true, "darkness": Store.f(env["base_darkness"]), "ambient": str(env["base_ambient"])}
	# the map weather darkens the picture itself, and may have an hour of its own
	var out := CampaignCalendar.map_environment(src, campaign_id, _light_minute(), not _map_weather())
	var dark := snappedf(Store.f(out.get("darkness", 0.0)), 0.001)
	var amb := str(out.get("ambient", "#ffffff"))
	if not force and is_equal_approx(Store.f(env.get("darkness", 0.0)), dark) and str(env.get("ambient", "")) == amb:
		return false
	env["darkness"] = dark
	env["ambient"] = amb
	return true


func _update_view() -> void:
	var p := _play()
	if p != null and bool(p.call("has_map")):
		(p.call("get_view") as MapView).update_environment()


func _dirty() -> void:
	var p := _play()
	if p != null:
		p.call("mark_dirty")


func _light_minute() -> Variant:
	var w: Variant = _play().get("weather") if _play() != null else null
	return (w as PlayWeather).light_minute() if w is PlayWeather else null


## Phase + time text for the option bar ({} without a calendar).
func light_info() -> Dictionary:
	if not _calendar_ok():
		return {}
	var t: Variant = _light_minute()
	var l := CampaignCalendar.light_state(campaign_id, t)
	return {"phase": str(l["phase"]), "label": CampaignCalendar.phase_label(str(l["phase"])), "darkness": float(l["darkness"]),
		"time": CalendarDef.time_text(CampaignCalendar.now(campaign_id) if t == null else int(t), CampaignCalendar.defn(campaign_id))}

# ================================================================ weather on the TV

static func weather_tv_enabled() -> bool:
	return bool(App.get_setting(SET_WEATHER_TV, true))


func set_weather_tv(on: bool) -> void:
	App.set_setting(SET_WEATHER_TV, on)
	push_window()
	var mw: Variant = _play().get("weather") if _play() != null else null
	if mw is PlayWeather:
		(mw as PlayWeather).refresh()
	changed.emit()


## The TV shows the calendar weather right now (setting on, the players' level is outdoors with time of day, weather
## on). playgap: during a GM peek the TV's own level decides, not the level the GM looks at.
func weather_on_tv() -> bool:
	if not weather_tv_enabled() or not tv_follows_daylight():
		return false
	return bool(CampaignCalendar.weather_state(campaign_id).get("enabled", true))


static func weather_gm_enabled() -> bool:
	return bool(App.get_setting(SET_WEATHER_GM, false))


func set_weather_gm(on: bool) -> void:
	App.set_setting(SET_WEATHER_GM, on)
	changed.emit()


## The GM's map shows the calendar weather right now (setting on, the GM's level outdoors with time of day, weather on).
func weather_on_gm() -> bool:
	if not weather_gm_enabled() or not follows_daylight():
		return false
	return bool(CampaignCalendar.weather_state(campaign_id).get("enabled", true))


## Current weather of the campaign ({} without a campaign).
func weather() -> Dictionary:
	return CampaignCalendar.weather_state(campaign_id) if _calendar_ok() else {}


## The running scene shows the weather on the map itself, or has it switched off: no weather effect lies over it.
func _map_weather() -> bool:
	var p := _play()
	var w: Variant = p.get("weather") if p != null else null
	return w is PlayWeather and (w as PlayWeather).owns()


## Hand the weather to the player window (its WeatherFx follows the campaign or stops).
func push_window() -> void:
	var p := _play()
	var w: Variant = p.get("window") if p != null else null
	if w is PlayWindow and is_instance_valid(w):
		(w as PlayWindow).set_weather(campaign_id if weather_on_tv() and not _map_weather() else "")

# ================================================================ weather log + sounds

func _weather_changed() -> void:
	var w := weather()
	if w.is_empty():
		return
	var journal: Variant = _play().get("journal") if _play() != null else null
	if journal is PlayJournal and bool(w.get("enabled", true)):
		(journal as PlayJournal).event("weather", [str(w.get("label", ""))])
	var p := _play()
	if p == null or not bool(p.call("is_running")):
		return
	var items := suggestions()
	var stale := stale_layers(items)
	# automatic only where the weather is heard: outdoor levels with time of day, or scenes without a map;
	# indoors the GM gets the offer instead
	if auto_sounds() and _heard():
		apply_weather_sounds(items, stale)
		current_offer = {}
		return
	if items.is_empty() and stale.is_empty():
		current_offer = {}
		changed.emit()
		return
	current_offer = {"label": str(w.get("label", "")), "icon": str(w.get("icon", "cloud-rain")), "items": items, "stale": stale}
	offer.emit(current_offer)


static func auto_sounds() -> bool:
	return bool(App.get_setting(SET_AUTO_SOUNDS, false))

# ================================================================ live re-evaluation (playgap, wave 8)

## bus().weather_changed: a new weather is handled by _on_calendar_changed (log + offer / automatic sounds); the
## ambience_changed of the same change must not be handled twice.
func _on_weather_live(cid: String, _before: Dictionary, _now: Dictionary) -> void:
	if cid != campaign_id or campaign_id.is_empty():
		return
	_weather_batch = true
	(func() -> void: _weather_batch = false).call_deferred()


## bus().ambience_changed without a weather change (day ↔ night: birds → crickets): the fitting sounds change.
func _on_ambience_live(cid: String, _tags: Array) -> void:
	if cid != campaign_id or campaign_id.is_empty() or _weather_batch:
		return
	recheck_time_of_day()


## bus().phase_changed: the option bar's phase label and the TV light follow (apply_light ran on `changed` already).
func _on_phase_live(cid: String, _before: String, _now: String) -> void:
	if cid != campaign_id or campaign_id.is_empty():
		return
	changed.emit()


## Day ↔ night changed the fitting sounds: swap them (automatic) or offer them (manual) where the weather is heard.
func recheck_time_of_day() -> void:
	var p := _play()
	if p == null or not bool(p.call("is_running")) or heard_now() != 1:
		return
	var items := suggestions()
	var stale := stale_layers(items)
	if items.is_empty() and stale.is_empty():
		return
	if auto_sounds():
		apply_weather_sounds(items, stale)
	else:
		offer_now()


func _recheck_heard_deferred() -> void:
	if _heard_queued:
		return
	_heard_queued = true
	(func() -> void:
		_heard_queued = false
		recheck_heard()).call_deferred()


## The players' level changed (stairs, the GM switched levels with the party, "Time of day" switched): the weather
## sounds follow whether the weather is heard THERE. A GM peek changes nothing (the players stay where they are).
func recheck_heard() -> void:
	var h := heard_now()
	var was := _heard_state
	_heard_state = h
	if h < 0 or was < 0 or h == was:
		return
	var w := weather()
	if h == 1:
		# back where the weather is heard: its sounds again
		var items := suggestions()
		var stale := stale_layers(items)
		if items.is_empty() and stale.is_empty():
			return
		if auto_sounds():
			apply_weather_sounds(items, stale)
		else:
			offer_now()
		return
	# not heard here (indoors / no time of day): the weather sounds stop (automatic) or are offered to stop
	var ids := weather_layers()
	if ids.is_empty():
		return
	if auto_sounds():
		remove_sounds(ids)
		return
	current_offer = {"label": I18n.t("%s – not heard on this level") % str(w.get("label", "")), "icon": str(w.get("icon", "cloud-rain")),
		"items": [], "stale": ids, "not_heard": true}
	offer.emit(current_offer)
	changed.emit()


## Asset ids of the switched-on ambience layers added for the weather (doc `enabled`: the GM's intention).
func weather_layers() -> Array:
	var out: Array = []
	var a := _audio()
	if a == null:
		return out
	for l: AudioLayer in a.layers():
		if bool(l.doc.get("weather", false)) and bool(l.doc.get("enabled", true)):
			out.append(l.asset_id())
	return out


func set_auto_sounds(on: bool) -> void:
	App.set_setting(SET_AUTO_SOUNDS, on)
	if on and not current_offer.is_empty():
		apply_weather_sounds(current_offer.get("items", []), current_offer.get("stale", []))
		current_offer = {}
	changed.emit()


func _audio() -> PlayAudio:
	var p := _play()
	var a: Variant = p.get("audio") if p != null else null
	return a if a is PlayAudio else null


## Library sounds matching the current weather (night-aware), without those already playing as a layer.
func suggestions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var w := weather()
	if w.is_empty() or not bool(w.get("enabled", true)):
		return out
	var a := _audio()
	var own: bool = _play().get("weather") is PlayWeather and (_play().get("weather") as PlayWeather).sounds_itself()
	var tags := _tags()
	for it in CampaignCalendar.suggest_ambience(campaign_id, MAX_SUGGEST * 2):
		if own and not _fits(str(it["id"]), tags):
			continue
		if a != null and a.find_layer(str(it["id"])) >= 0:
			continue
		out.append(it)
		if out.size() >= MAX_SUGGEST:
			break
	return out


## Asset ids of layers added for an earlier weather that do not match the current one.
func stale_layers(fitting: Array = []) -> Array[String]:
	var out: Array[String] = []
	var a := _audio()
	if a == null:
		return out
	var keep := {}
	for it in fitting:
		keep[str((it as Dictionary).get("id", ""))] = true
	var tags := _tags()
	for l in a.layers():
		if not bool(l.doc.get("weather", false)) or keep.has(l.asset_id()):
			continue
		if not _fits(l.asset_id(), tags):
			out.append(l.asset_id())
	return out


## Add one suggested sound as an ambience layer (marked as weather sound). Returns the layer index.
func add_sound(asset_id: String) -> int:
	var a := _audio()
	if a == null or asset_id.is_empty():
		return -1
	var i := a.find_layer(asset_id)
	if i < 0:
		i = a.add_layer(asset_id, true)
	if i >= 0:
		a.layer(i).doc["weather"] = true
		if not a.layer(i).is_active():
			a.set_layer_enabled(i, true)
		_accepted[asset_id] = a.layer(i).doc.duplicate()   # playint-fix: goes on in the next scene while it fits
		_accepted_cid = campaign_id
	_drop_from_offer(asset_id)
	return i


## Fade out + remove weather layers (asset ids).
func remove_sounds(ids: Array) -> void:
	var a := _audio()
	if a == null:
		return
	for id in ids:
		var i := a.find_layer(str(id))
		if i >= 0 and bool(a.layer(i).doc.get("weather", false)):
			a.remove_layer(i)
		_accepted.erase(str(id))
	if not current_offer.is_empty():
		current_offer["stale"] = []
		_check_offer()


## "Add all" of an offer / automatic mode: stale weather layers out, matching sounds in.
func apply_weather_sounds(items: Array, stale: Array) -> void:
	remove_sounds(stale)
	for it in items:
		add_sound(str((it as Dictionary).get("id", "")))
	current_offer = {}
	changed.emit()


func accept_offer() -> void:
	if current_offer.is_empty():
		return
	apply_weather_sounds(current_offer.get("items", []), current_offer.get("stale", []))


func dismiss_offer() -> void:
	current_offer = {}
	_dismissed_key = _weather_key   # playint-fix: a scene start does not offer the same weather again
	changed.emit()


func _drop_from_offer(asset_id: String) -> void:
	if current_offer.is_empty():
		return
	var items: Array = current_offer.get("items", [])
	for it in items.duplicate():
		if str((it as Dictionary).get("id", "")) == asset_id:
			items.erase(it)
	_check_offer()


func _check_offer() -> void:
	if (current_offer.get("items", []) as Array).is_empty() and (current_offer.get("stale", []) as Array).is_empty():
		current_offer = {}
	changed.emit()


## Offer the matching sounds now (TV tab "Matching sounds …"): returns the offer ({} if nothing fits).
func offer_now() -> Dictionary:
	var items := suggestions()
	var stale := stale_layers(items)
	var w := weather()
	if items.is_empty() and stale.is_empty():
		current_offer = {}
	else:
		current_offer = {"label": str(w.get("label", "")), "icon": str(w.get("icon", "cloud-rain")), "items": items, "stale": stale}
		offer.emit(current_offer)
	changed.emit()
	return current_offer
