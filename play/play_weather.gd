class_name PlayWeather
extends Node
## The map weather of the running scene (weather/, demo "Frostklamm"). Child of the `Play` autoload (`Play.weather`) and
## the only place that decides about it: one WeatherClock for every view, masks from the prepared map, frames, saving.
##
## SOURCE  "off" | "scene" (only this scene) | "calendar" (kind, wind, temperature and hour follow the campaign calendar).
##   A new scene starts with the weather of its scene.json (WeatherStart, set in the scene editor); without one it follows
##   the calendar if its map has zones and the campaign uses weather. A saved scene never changes by itself, only the old effect sliders (rain, snow, mist, lightning) become the matching weather of the scene.
##   `decided`: somebody chose a source, also "off". Until then such a scene keeps the calendar's old screen effect.
## HOUR    the clock time. By hand it counts for this scene only: sun, shadows and, on levels that follow the time of day,
##   the brightness (PlaySky asks light_minute()). The brightness always belongs to PlaySky.
## RULES   two switches, off at first, saved with the scene: heavy weather shortens the figures' sight (MapView.sight_scale);
##   deep snow and frozen puddles are shown as difficult ground (a hint in the tab and at the walk tool's way).
## VIEWS   GM with a strength of his own (setting, 60 %), players 100 %. Nothing is drawn behind a frozen or covered TV, on
##   a map picture hidden from the players, or where no sky and no opening is. The old effects of the same view stop
##   (covers()): PlayFx keeps its embers, the calendar's WeatherFx is off.
## MASKS   every level of the live document (pictures, roofs, openings that lie above each other) goes to a worker; the
##   shown levels first, the others afterwards, so that a change of level is instant. Old masks stay until new are there.
## FRAMES  30 a second only while something falls or blows; 15 / 10 while clouds drift or snow melts; none at rest. With
##   "Animations" off the picture stands: a new weather, snow cover and wetness still arrive once a second.
## PRINTS  only where the players see the figure at that moment: never behind a frozen or covered picture or on a level they
##   are not on. They are not saved.
## GROUND  the first time a scene follows the calendar its ground gets what the days before left there (_past), so that two
##   scenes at the same time look alike; snow cover and wetness set by hand stay.
##
## Panel: source / set_source, play_kind, follow_kind, get_value / set_value / auto_value (VALUES), flash, pause, fronts,
## mists, openings, device settings. Signals: changed, openings_changed, slow_changed.

## Source, kind or a value changed (not the running time).
signal changed
signal openings_changed
## The picture stays slow with weather: offer "economy" (never switched by itself).
signal slow_changed(slow: bool)

const SOURCES: Array[String] = ["off", "scene", "calendar"]
const KEY := "play_weather"
const SET_GM := "play_weather_gm_strength"
const SET_ECONOMY := "play_weather_economy"
const SET_GENTLE := "play_weather_gentle"
const SET_SOUND := "play_weather_sound"
const SET_VOLUME := "play_weather_volume"
const GM_STRENGTH := 0.6
## Everything a slider of the panel sets (ranges: WeatherKinds.RANGES); wind and cloud are channels, the rest state.
const VALUES: Array[String] = ["power", "wind", "cloud", "direction", "hour", "temperature", "pack", "snow_depth", "wetness", "mist_density",
	"front_seconds", "front_hold", "cloud_speed", "cloud_change", "cloud_scale", "cloud_opacity", "shadow_strength", "shaft_frequency", "window_light"]
## Values that can go back to automatic.
const AUTOMATIC: Array[String] = ["wind", "cloud", "direction", "hour", "temperature"]
const CHANNELS: Array[String] = ["wind", "cloud"]
const CLIMATE: Array[String] = ["snow_depth", "front_seconds", "front_hold"]
const ECONOMY_FPS := 20
## Economy: the players' map is drawn with this share of its width and height while weather moves over it.
const ECONOMY_SCALE := 0.65
const LOOK_PX := 512
## Levels beyond this many are only prepared when they are shown.
const AHEAD := 6
const SAVE_EVERY := 180.0
## A calendar change of more than this many minutes is a jump: no front crosses the map.
const FRONT_MINUTES := 240
## The rules look every second whether the sight has changed.
const RULES_EVERY := 1.0
## Loudness of the weather under a roof.
const INSIDE := 0.25
## So long the picture has to be slower than this many frames a second.
const SLOW_SECONDS := 5.0
const SLOW_FPS := 27.0

var clock := WeatherClock.new(1)
var source := "off"
var decided := false
var audio := WeatherAudio.new()
## {opening id: open} and {opening id: "ceiling" | "floor"} the GM set; ids are unique in the map.
var opened := {}
var roles := {}
var slow := false

var _own_hour := false
var _hour := WeatherClock.DEFAULT_HOUR   # clock time by hand
var _own_direction := false
var _minute := -1                  # calendar minute the ground is at (-1 = not yet)
var _past := false                 # the ground has its past: from the days before in the calendar, or set by hand
var _applied := false              # the views have what covers() said last
var _following := ""               # calendar weather that was applied last
var _way := "now"                  # how a click or a trigger brings the calendar's new weather (WeatherStart.WAYS)
var _views: Array[MapView] = []    # views with weather nodes
var _tracks := {}
var _acc := 0.0
var _rest := Timer.new()
var _rest_at := 0
var _settle := 0
var _unsaved := 0.0
var _rules_wait := 0.0
var _sight_sig := ""
var _slow_for := 0.0
# masks
var _serial := 0                   # grows with every scene: results for an older one are dropped
var _busy := false
var _again := false
var _queued := false
var _bases := {}                   # level id -> {sig, base}
var _results := {}                 # level id -> {sig, fit, masks}
var _zones := {}                   # picture id -> {rev, stamp, mask, ground}
var _looks := {}                   # source file -> Image, small


func _ready() -> void:
	name = "Weather"
	audio.name = "Audio"
	add_child(audio)
	_rest.wait_time = 1.0
	_rest.timeout.connect(_on_rest)
	add_child(_rest)
	clock.kind_changed.connect(func(_k: String) -> void:
		_dirty()
		changed.emit())
	audio.bind(clock)
	CampaignCalendar.bus().changed.connect(_on_calendar)
	Library.item_changed.connect(_on_item_changed)
	App.workspace_changed.connect(func() -> void:
		_zones.clear()
		_looks.clear())
	clock.gentle = is_gentle()
	audio.volume = volume()
	audio.enabled = has_sound()
	set_process(false)


func _exit_tree() -> void:
	App.set_continuous(KEY, false)


func _play() -> Node:
	return get_parent()


## Play created its MapView.
func bind_view(view: MapView) -> void:
	view.token_moved.connect(_on_token_moved.bind(view))
	view.rebuilt.connect(refresh)
	view.level_changed.connect(func(_id: String) -> void: refresh())
	view.roof_changed.connect(func(_id: String, _h: bool) -> void: refresh_masks())
	view.object_state_changed.connect(func(kind: String, _id: String) -> void:
		if kind in ["image", "roof", "water"]:
			refresh_masks())
	# after a change of language or design Play has a new view, but the same level of the TV
	var tv: PlayTvLevel = _play().get("tv_level")
	if not tv.changed.is_connected(refresh):
		tv.changed.connect(refresh)
	_views.assign(_views.filter(func(v: Variant) -> bool: return is_instance_valid(v)))


## The players' display opened: it stops and starts the weather with its picture.
func bind_window(w: PlayWindow) -> void:
	w.cover_changed.connect(refresh)
	refresh()

# ================================================================ state

func has_map() -> bool:
	return bool(_play().call("has_map"))


## The scene has map weather (it may still be invisible here, e.g. in a cave without an opening).
func is_on() -> bool:
	return source == "scene" or (source == "calendar" and _calendar_ok())


## Weather of this scene replaces the old effects of a view: PlayFx rain / snow / mist and the calendar's WeatherFx.
func covers() -> bool:
	return is_on() and has_map()


## Nothing else shows weather on this map: it has map weather, or the GM switched it off here.
func owns() -> bool:
	return has_map() and (is_on() or decided)


## The level the players are on lies under the open sky, or something falls in through an opening there.
func reaches_players() -> bool:
	if not covers():
		return false
	return not _dry(PlayLevels.tv_level())


## No weather gets to the shown level: no open sky and no open hole. The zones of its pictures decide; the level's
## "outdoor" counts only until the masks are there.
func is_dry() -> bool:
	return _dry(MapLevels.active_id(_live().get_map())) if has_map() else true


func _dry(lid: String) -> bool:
	if _results.has(lid):
		return not bool(_results[lid]["open"])
	return not bool(MapLevels.find(_play().call("active_map"), lid).get("outdoor", true))


## The map weather makes the sounds of rain, wind and thunder itself.
func sounds_itself() -> bool:
	return covers() and audio.enabled and audio.has_sounds()


## Something of the weather is on a screen now.
func is_seen() -> bool:
	return _views.any(func(v: Variant) -> bool: return is_instance_valid(v) and v.weather != null and v.weather.is_seen())


func campaign_id() -> String:
	return str((_play().call("active_scene") as Dictionary).get("campaign_id", ""))


## The calendar can give the weather (else the panel only offers "only this scene").
func _calendar_ok() -> bool:
	var cid := campaign_id()
	return not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() and CampaignSettings.module_on(cid, "weather")


func calendar_available() -> bool:
	return _calendar_ok()


func set_source(s: String) -> void:
	if not SOURCES.has(s) or (s == source and decided) or (s == "calendar" and not _calendar_ok()):
		return
	source = s
	decided = true
	_drop_old_fx()
	_following = ""
	if s == "calendar":
		_follow(true)
	_changed_all()


## A trigger of the scene brings a kind. here: only this scene, else the calendar changes too. Without a map: the old
## screen effects.
func change(kind: String, way: String = "now", here: bool = false) -> void:
	if not WeatherKinds.PRESETS.has(kind):
		return
	if not has_map():
		if not here and _calendar_ok():
			CampaignCalendar.set_kind(campaign_id(), kind)
		var fx := WeatherKinds.screen_fx(kind)
		for k: String in fx:
			_play().call("set_fx", k, fx[k])
	elif here:
		play_kind(kind, way)
	else:
		follow_kind(kind, CalendarWeather.HOLD_MIN, way)


## "Only this scene": the weather is set here and no longer follows the calendar. way: WeatherStart.WAYS.
func play_kind(kind: String, way: String = "now") -> void:
	if not WeatherKinds.PRESETS.has(kind):
		return
	var was := source
	source = "scene"
	decided = true
	_drop_old_fx()
	clock.frozen = false
	clock.set_kind(kind, _seconds(way), way == "front" and not _still())
	if was != "scene":
		_changed_all()
	else:
		_touched()


## A click on a kind that also changes the campaign calendar; the scene follows it from now on. hold: see
## CalendarWeather.HOLDS. Without a calendar: only this scene.
func follow_kind(kind: String, hold: int = CalendarWeather.HOLD_MIN, way: String = "now") -> void:
	if not WeatherKinds.PRESETS.has(kind):
		return
	if not _calendar_ok():
		play_kind(kind, way)
		return
	var was := source
	source = "calendar"
	decided = true
	_drop_old_fx()
	clock.frozen = false
	clock.climate.stop_front()
	if clock.power < 0.01:         # as WeatherClock.set_kind(): who picks a kind wants to see it
		clock.set_power(1.0)
	_following = "click"           # a click shows at once, no front crosses the map
	_way = way
	CampaignCalendar.set_kind(campaign_id(), kind, hold)
	_way = "now"
	if was != "calendar":
		_changed_all()


# the rain, snow, mist and lightning of the old sliders end with the first choice made here
func _drop_old_fx() -> void:
	var fx: Dictionary = _play().get("fx")
	if has_map() and not WeatherKinds.from_fx(fx).is_empty():
		_clear_fx(fx)
		_play().call("set_fx", "lightning", false)


static func _clear_fx(fx: Dictionary) -> void:
	for k: String in ["rain", "snow", "fog"]:
		fx[k] = 0.0
	fx["lightning"] = false


## The kind that is shown.
func kind() -> String:
	return clock.kind


## Seconds of a change: at once while the animations are off.
func _seconds(way: String = "now") -> float:
	return 0.0 if _still() else (WeatherStart.SLOW_SECONDS if way == "slow" else WeatherClock.KIND_SECONDS)


func get_value(key: String) -> float:
	var c := clock.climate
	match key:
		"wind", "cloud": return float(clock.target[key])
		"direction": return clock.direction_target
		"hour": return _hour if _own_hour else _calendar_hour()
		"temperature": return c.temperature
		"pack": return c.pack
		"wetness": return c.wetness
		"mist_density": return c.density
	return float(c.get(key)) if CLIMATE.has(key) else float(clock.get(key))


func set_value(key: String, v: float) -> void:
	if not VALUES.has(key) or not is_finite(v):
		return
	_put(key, v)
	if key == "hour":
		_light()
	_touched()


func _put(key: String, v: float) -> void:
	var c := clock.climate
	match key:
		"wind", "cloud": clock.set_override(key, v)
		"power": clock.set_power(v)
		"direction":
			_own_direction = true
			clock.set_direction(v)
		"hour":
			_own_hour = true
			_hour = WeatherKinds.num(v, _hour, 0.0, 23.9999)
			_apply_hour()
		"temperature": c.set_temp(v)
		"pack":
			_past = true
			c.set_pack(v, clock.direction_target)
		"wetness":
			_past = true
			c.set_wetness(v)
		"mist_density": c.density = WeatherKinds.in_range(key, v)
		_: (c if CLIMATE.has(key) else clock).set(key, WeatherKinds.in_range(key, v))


func is_auto(key: String) -> bool:
	match key:
		"wind", "cloud": return not clock.overrides.has(key)
		"direction": return not _own_direction
		"hour": return not _own_hour
		"temperature": return not clock.climate.manual
	return true


## Values that do not follow the kind or the calendar, in the order of AUTOMATIC.
func by_hand() -> Array[String]:
	return AUTOMATIC.filter(func(k: String) -> bool: return not is_auto(k))


func auto_all() -> void:
	for k in by_hand():
		auto_value(k)


## Back to automatic (AUTOMATIC).
func auto_value(key: String) -> void:
	match key:
		"wind", "cloud":
			clock.clear_override(key, float(WeatherKinds.from_calendar(_calendar_weather())["channels"][key]) if source == "calendar" and _calendar_ok() else NAN)
		"direction":
			_own_direction = false
			_apply_direction()
		"hour":
			_own_hour = false
			_apply_hour()
			_light()
		"temperature": clock.climate.auto_temp()
	_touched()


# the brightness follows the hour
func _light() -> void:
	var sky: PlaySky = _play().get("sky")
	sky.apply_light()
	sky.changed.emit()


## Minute of the calendar the light of this scene belongs to; null = now.
func light_minute() -> Variant:
	if not _own_hour or not covers() or not _has_calendar():
		return null
	return CalendarDef.day_of_minute(CampaignCalendar.now(campaign_id())) * CalendarDef.MIN_PER_DAY + int(_hour * 60.0)


## Bare, dry ground again.
func clear_ground() -> void:
	_past = true
	clock.climate.clear_ground()
	_touched()


func clear_tracks() -> void:
	for v in _views:
		v.weather.layer.clear_tracks()
	_wake(true)


## A flash of lightning now.
func flash() -> void:
	clock.frozen = false
	clock.trigger()
	_wake(true)


func set_paused(on: bool) -> void:
	clock.frozen = on
	_touched()


func is_paused() -> bool:
	return clock.frozen


## Fronts that follow each other by themselves. They belong to the scene, not to the calendar.
func set_fronts(on: bool) -> void:
	if on:
		var was := source
		source = "scene"
		decided = true
		_drop_old_fx()
		clock.frozen = false
		clock.climate.start_front(clock)
		if was != "scene":
			_changed_all()
			return
	else:
		clock.climate.stop_front()
	_touched()


func fronts_on() -> bool:
	return clock.climate.auto_front


## Drifting mist at a place of the shown level. radius in cells, style: WeatherClimate.MIST_STYLES.
func add_mist(map_pos: Vector2, radius_cells: float = 2.9, style: String = "haze") -> void:
	var view := _live()
	clock.climate.add_source(MapLevels.active_id(view.get_map()), map_pos / _unit(view), radius_cells * WeatherKinds.CELL, WeatherClimate.MIST_STYLES.find(style))
	_mist_changed()


func clear_mists() -> void:
	clock.climate.clear_sources(MapLevels.active_id(_live().get_map()))
	_mist_changed()


func mist_count() -> int:
	return clock.climate.source_count(MapLevels.active_id(_live().get_map())) if has_map() else 0


## [{pos: map px, radius: cells, style}] of the shown level, in the order they were placed.
func mists() -> Array:
	if not has_map():
		return []
	var view := _live()
	return (clock.climate.sources.get(MapLevels.active_id(view.get_map()), []) as Array).map(func(s: Dictionary) -> Dictionary:
		return {"pos": s["pos"] * _unit(view), "radius": s["radius"] / WeatherKinds.CELL, "style": WeatherClimate.MIST_STYLES[s["style"]]})


## Changes one of them; what = {pos?, radius?, style?} as in mists().
func change_mist(index: int, what: Dictionary) -> void:
	var view := _live()
	var list: Array = clock.climate.sources.get(MapLevels.active_id(view.get_map()), [])
	if index < 0 or index >= list.size():
		return
	var s: Dictionary = list[index]
	if what.has("pos"):
		s["pos"] = (what["pos"] as Vector2) / _unit(view)
	if what.has("radius"):
		s["radius"] = WeatherKinds.in_range("mist_radius", float(what["radius"]) * WeatherKinds.CELL)
	if what.has("style"):
		s["style"] = maxi(0, WeatherClimate.MIST_STYLES.find(what["style"]))
	clock.climate.sources_revision += 1
	_mist_changed()


func remove_mist(index: int) -> void:
	clock.climate.remove_source(MapLevels.active_id(_live().get_map()), index)
	_mist_changed()


func _mist_changed() -> void:
	for v in _views:
		v.weather.layer.refresh()
	_touched()


## {source, kind, label, icon, temperature, wind, hour, paused, seen, slow, ready (masks are there)}
func status() -> Dictionary:
	var lid := MapLevels.active_id(_live().get_map()) if has_map() else ""
	return {"source": source, "kind": clock.kind, "label": WeatherKinds.label(clock.kind), "icon": WeatherKinds.icon(clock.kind),
		"temperature": clock.climate.temperature, "wind": float(clock.current["wind"]) , "hour": clock.hour, "paused": clock.frozen,
		"seen": is_seen(), "slow": slow, "ready": _results.has(lid)}

## The shown level is open to the sky / one of its pictures has zones ("Prepare map").
func level_open() -> bool:
	return has_map() and _level_open()


func has_zones() -> bool:
	return has_map() and _has_zones()

# ================================================================ rules

## Any of the two rules.
func rules_on() -> bool:
	return clock.climate.rules


## Both at once.
func set_rules(on: bool) -> void:
	clock.climate.rules = on
	_check_sight(true)
	_touched()


## which: "sight" | "ground".
func rule_on(which: String) -> bool:
	return clock.climate.rule_ground if which == "ground" else clock.climate.rule_sight


func set_rule(which: String, on: bool) -> void:
	if which == "ground":
		clock.climate.rule_ground = on
	else:
		clock.climate.rule_sight = on
		_check_sight(true)
	_touched()


## Share of the sight that is left at a place, 1 = all of it; in steps, so that the sight is not computed all the time.
func sight_at(view: MapView, map_pos: Vector2) -> float:
	var e := _exposure(view, map_pos)
	return snappedf(clock.climate.sight_at(clock, MapLevels.active_id(view.get_map()), map_pos / _unit(view), maxf(e.r, e.g), e.g > e.r), 0.05)


## Deep snow or a frozen puddle: half speed (only a hint, nobody is held back).
func is_hard_ground(view: MapView, map_pos: Vector2) -> bool:
	if view.weather == null or not covers() or not rule_on("ground"):
		return false
	var e := _exposure(view, map_pos)
	return e.a > 0.5 and clock.climate.movement_at(view.weather.layer.on_puddle(map_pos), maxf(e.r, e.g)) < 1.0


## Does a way (map px) lead over difficult ground? For the hint of the walk tool.
func is_hard_way(view: MapView, points: PackedVector2Array) -> bool:
	if view.weather == null or not covers() or not rule_on("ground"):
		return false
	var step := view.get_cell_px() * 0.5
	for i in points.size():
		var from := points[maxi(0, i - 1)]
		for k in range(1, maxi(1, ceili(from.distance_to(points[i]) / step)) + 1):
			if is_hard_ground(view, from.lerp(points[i], minf(1.0, k * step / maxf(0.001, from.distance_to(points[i]))))):
				return true
	return false


## What the rules do to the party on the shown level: [{name, sight, hard}].
func rule_rows() -> Array:
	var out := []
	if not covers() or not rules_on():
		return out
	var v := _live()
	for t: Variant in v.get_map().get("tokens", []):
		if t is Dictionary and str(t.get("kind", "")) == "pc" and not bool(t.get("hidden", false)):
			var at := Store.v2(t.get("pos", [0, 0]))
			out.append({"name": str(t.get("name", "")), "sight": sight_at(v, at), "hard": is_hard_ground(v, at)})
	return out


# the maps compute the sight again when the weather changed it for one of their figures
func _check_sight(now: bool = false) -> void:
	var on := covers() and rule_on("sight")
	var sig := ""
	for v in _views:
		if not is_instance_valid(v):
			continue
		v.sight_scale = sight_at if on else Callable()
		if on:
			for t: Variant in v.get_map().get("tokens", []):
				if t is Dictionary and str(t.get("kind", "")) == "pc":
					sig += "%.2f|" % sight_at(v, Store.v2(t.get("pos", [0, 0])))
	if now or sig != _sight_sig:
		_sight_sig = sig
		for v in _views:
			if is_instance_valid(v):
				v.update_sight()

# ================================================================ openings of the shown level

## [{id, role, auto_role, open, rect, area, center, sky}] of the shown level.
func openings() -> Array:
	var r: Dictionary = _results.get(MapLevels.active_id(_live().get_map()), {}) if has_map() else {}
	return r["masks"]["openings"] if not r.is_empty() else []


func set_opening(id: String, open: bool) -> void:
	if open:
		opened.erase(id)
	else:
		opened[id] = false
	_openings_touched()


## "ceiling" | "floor" | "" = guessed again.
func set_opening_role(id: String, role: String) -> void:
	if role in ["ceiling", "floor"]:
		roles[id] = role
	else:
		roles.erase(id)
	_openings_touched()


func _openings_touched() -> void:
	refresh_masks()
	_dirty()
	openings_changed.emit()

# ================================================================ settings of this device

func gm_strength() -> float:
	return clampf(Store.f(App.get_setting(SET_GM, GM_STRENGTH), GM_STRENGTH), 0.0, 1.0)


func set_gm_strength(v: float) -> void:
	App.set_setting(SET_GM, clampf(v, 0.0, 1.0))
	refresh()


func economy() -> bool:
	return bool(App.get_setting(SET_ECONOMY, false))


func set_economy(on: bool) -> void:
	App.set_setting(SET_ECONOMY, on)
	_set_slow(false)
	refresh()


func is_gentle() -> bool:
	return bool(App.get_setting(SET_GENTLE, true))


func set_gentle(on: bool) -> void:
	App.set_setting(SET_GENTLE, on)
	clock.gentle = on


func has_sound() -> bool:
	return bool(App.get_setting(SET_SOUND, false))


func set_sound(on: bool) -> void:
	App.set_setting(SET_SOUND, on)
	audio.enabled = on
	_wake()
	(_play().get("sky") as PlaySky).recheck_time_of_day()     # library sounds of the same weather step aside


func volume() -> float:
	return clampf(Store.f(App.get_setting(SET_VOLUME, 0.65), 0.65), 0.0, 1.0)


func set_volume(v: float) -> void:
	App.set_setting(SET_VOLUME, clampf(v, 0.0, 1.0))
	audio.volume = clampf(v, 0.0, 1.0)

# ================================================================ asked by others

## State of the old screen effects without what the map weather shows itself.
func old_fx(fx: Dictionary) -> Dictionary:
	if not covers():
		return fx
	var out := fx.duplicate()
	for k: String in ["rain", "snow", "fog"]:
		out[k] = 0.0
	out["lightning"] = false
	return out


## 0 sheltered … 1 open sky or under an open opening, at a place of the level `view` shows.
func exposure_at(view: MapView, map_pos: Vector2) -> float:
	var e := _exposure(view, map_pos)
	return maxf(e.r, e.g)


func _exposure(view: MapView, map_pos: Vector2) -> Color:
	var r: Dictionary = _results.get(MapLevels.active_id(view.get_map()), {})
	var size := view.get_map_size()
	if r.is_empty() or not Rect2(Vector2.ZERO, size).has_point(map_pos):
		return Color(0, 0, 0, 0)
	var img: Image = r["masks"]["exposure"]
	return img.get_pixelv(Vector2i(map_pos / size * Vector2(img.get_size())).min(img.get_size() - Vector2i.ONE))


## GroundMap.weather_ground: the ground as somebody walks on it.
func weather_ground(view: MapView, map_pos: Vector2, key: String) -> String:
	if not covers() or clock.climate.pack < 0.35 or key == "water":
		return key
	var e := _exposure(view, map_pos)
	return "snow" if maxf(e.r, e.g) > 0.5 and e.b > 0.5 else key

# ================================================================ calendar

func _on_calendar(cid: String) -> void:
	if not has_map() or cid != campaign_id():
		return
	_follow(false)
	if _applied != covers():       # covers() reads the calendar itself: compare with what the views have
		_changed_all()
	else:
		changed.emit()


func _calendar_weather() -> Dictionary:
	return CampaignCalendar.weather_state(campaign_id())


# The time of the calendar moved or its weather changed. fresh: it is taken over without showing the way there.
func _follow(fresh: bool) -> void:
	var cid := campaign_id()
	if source == "off" or cid.is_empty() or Campaigns.get_campaign(cid).is_empty() or not CampaignSettings.module_on(cid, "calendar"):
		return
	var now := CampaignCalendar.now(cid)
	var passed := now - _minute if _minute >= 0 else 0
	var follows := source == "calendar" and _calendar_ok()
	if follows and not _past:
		clock.derive_ground(_segments(now - WeatherKinds.MAX_DAYS * 1440, now))
		_past = true
	elif passed > 0 and is_on():
		clock.advance_hours(passed / 60.0, _segments(_minute, now) if follows else [])
	_minute = now
	_apply_hour()
	if follows:
		var w := _calendar_weather()
		var key := "%s|%s|%s" % [w.get("state"), w.get("variant", ""), w.get("override", "")]
		var front := not fresh and not _still() and (_way == "front" or (_following not in ["", "click"] and key != _following and passed > 0 and passed <= FRONT_MINUTES))
		_following = key
		clock.apply_calendar(w, NAN, front, 0.0 if fresh else _seconds(_way))
		_apply_direction()
	_dirty()
	_wake(true)


func _segments(from: int, to: int) -> Array:
	var cid := campaign_id()
	var ctx := CampaignCalendar.weather_ctx(cid)
	return WeatherKinds.calendar_segments(func(t: int) -> Dictionary: return CalendarWeather.at(ctx, t), from, to, int(ctx["seed"]),
		func(t: int) -> float: return WeatherKinds.sun_hour(posmod(t, 1440), CampaignCalendar.sun_times(cid, CalendarDef.day_of_minute(t))))


func _apply_direction() -> void:
	if source != "calendar" or _own_direction or not _calendar_ok():
		return
	var ctx := CampaignCalendar.weather_ctx(campaign_id())
	clock.set_direction(WeatherKinds.wind_direction(int(ctx["seed"]), CalendarWeather.step_of(CampaignCalendar.now(campaign_id()))))


func _has_calendar() -> bool:
	var cid := campaign_id()
	return not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() and CampaignSettings.module_on(cid, "calendar")


func _calendar_hour() -> float:
	return posmod(CampaignCalendar.now(campaign_id()), 1440) / 60.0 if _has_calendar() else WeatherClock.DEFAULT_HOUR


# the sun of the picture stands where the calendar's sun stands at that time of day
func _apply_hour() -> void:
	var h := _hour if _own_hour else _calendar_hour()
	if _has_calendar():
		h = WeatherKinds.sun_hour(h * 60.0, CampaignCalendar.sun_times(campaign_id(), CalendarDef.day_of_minute(CampaignCalendar.now(campaign_id()))))
	clock.hour = h

# ================================================================ scene, saving

## state.json "weather".
func export_state() -> Dictionary:
	if source == "off" and opened.is_empty() and roles.is_empty() and _minute < 0:
		return {"v": 1, "source": "off", "decided": decided}
	return {"v": 1, "source": source, "decided": decided, "minute": _minute, "past": _past, "own_hour": _own_hour, "hour": _hour, "own_direction": _own_direction,
		"openings": opened.duplicate(), "roles": roles.duplicate(), "clock": clock.to_dict()}


## A scene was loaded. saved: its "weather" (null = a state from before the map weather), fx: the old effects of the
## scene; what the weather takes over is switched off in it. first: the scene starts for the first time, was reset or got
## another map; what was saved then belongs to something else.
func load_state(saved: Variant, fx: Dictionary, first: bool) -> void:
	_reset()
	var scene: Dictionary = _play().call("active_scene")
	var start := WeatherStart.clean(scene.get("weather"))
	if not has_map():
		if first and str(scene.get("map_id", "")).is_empty() and WeatherStart.source_of(start) == "scene":
			fx.merge(WeatherKinds.screen_fx(start["kind"], start.get("power", 1.0)), true)
		return
	if first:
		_start_new(start)
	elif saved is Dictionary:
		_read(saved)
	else:
		_take_over(fx)
	refresh()
	changed.emit()


## No scene any more.
func unload() -> void:
	_reset()
	refresh()


func _reset() -> void:
	_serial += 1
	source = "off"
	decided = false
	_hour = WeatherClock.DEFAULT_HOUR
	_sight_sig = ""
	opened = {}
	roles = {}
	_own_hour = false
	_own_direction = false
	_minute = -1
	_past = false
	_following = ""
	_results.clear()
	_bases.clear()
	_tracks.clear()
	for v in _views:
		if is_instance_valid(v) and v.weather != null:
			v.weather.set_masks("", {})
			v.weather.layer.clear_tracks()
	clock.frozen = false
	clock.from_dict({})
	clock.set_seed(randi())
	_unsaved = 0.0
	_set_slow(false)
	_again = false


func _read(d: Dictionary) -> void:
	var s := str(d.get("source", "off"))
	source = s if SOURCES.has(s) else "off"
	decided = source != "off" or (d.get("decided") is bool and d["decided"])
	_own_hour = d.get("own_hour") is bool and d["own_hour"]
	_own_direction = d.get("own_direction") is bool and d["own_direction"]
	_minute = Store.i(d.get("minute", -1))
	_past = d["past"] if d.get("past") is bool else source == "calendar" and _minute >= 0
	# openings are "<picture>:<x>_<y>": those of a deleted level or picture go
	var doc: Dictionary = _play().call("active_map")
	var pictures := {}
	for lid in MapLevels.ids(doc):
		for img: Variant in MapLevels.data_of(doc, lid).get("images", []):
			if img is Dictionary:
				pictures[str(img.get("id", ""))] = true
	if d.get("openings") is Dictionary:
		for id: Variant in d["openings"]:
			if d["openings"][id] is bool and not d["openings"][id] and pictures.has(str(id).get_slice(":", 0)):
				opened[str(id)] = false
	if d.get("roles") is Dictionary:
		for id: Variant in d["roles"]:
			if str(d["roles"][id]) in ["ceiling", "floor"] and pictures.has(str(id).get_slice(":", 0)):
				roles[str(id)] = str(d["roles"][id])
	clock.from_dict(d.get("clock"))
	_hour = WeatherKinds.num(d.get("hour"), clock.hour, 0.0, 23.9999)
	_apply_hour()
	clock.climate.keep_levels(MapLevels.ids(doc))
	_follow(true)


# The first start, start = WeatherStart. Automatic: a map with zones under the open sky follows the calendar.
func _start_new(start: Dictionary) -> void:
	var from := WeatherStart.source_of(start)
	if from == "off":
		decided = true
		return
	if from == "auto" and not (_level_open() and _has_zones()):
		return
	if from == "scene":
		source = "scene"
		clock.set_kind(start["kind"], 0.0)
		clock.climate.temperature = clock.climate.goal_temp(clock.kind)
	elif _calendar_ok():
		source = "calendar"
	else:
		return
	decided = true
	_apply_hour()
	_follow(true)
	for key in WeatherStart.VALUES:
		if start.has(key):
			_put(key, start[key])
	clock.direction = clock.direction_target
	var levels := MapLevels.ids(_play().call("active_map"))
	for m: Dictionary in start.get("mists", []):
		if levels.has(m["level"]):
			clock.climate.add_source(m["level"], Store.v2(m["pos"]) / _unit(_live()), m["radius"] * WeatherKinds.CELL, WeatherClimate.MIST_STYLES.find(m["style"]))
	for id: String in start.get("closed", []):
		opened[id] = false


# A saved scene from before the map weather: its rain, snow, mist or lightning goes on as map weather.
func _take_over(fx: Dictionary) -> void:
	var w := WeatherKinds.from_fx(fx)
	if w.is_empty() or not (_level_open() or _has_zones()):
		return
	source = "scene"
	decided = true
	clock.set_kind(w["kind"], 0.0)
	clock.set_power(w["power"])
	_apply_hour()
	_clear_fx(fx)


func _level_open() -> bool:
	var m: Dictionary = _play().call("active_map")
	return bool(MapLevels.find(m, MapLevels.active_id(m)).get("outdoor", true))


func _has_zones() -> bool:
	for img: Variant in (_play().call("active_map") as Dictionary).get("images", []):
		if img is Dictionary and _zones_of(str(img.get("asset_id", "")))["mask"] != null:
			return true
	return false


## Levels were deleted in the editor.
func drop_levels() -> void:
	var ids := MapLevels.ids(_play().call("active_map"))
	clock.climate.keep_levels(ids)
	for lid: String in _results.keys():
		if not ids.has(lid):
			_results.erase(lid)
			_bases.erase(lid)
	refresh()


func _dirty() -> void:
	if source != "off" or decided or _minute >= 0 or not opened.is_empty() or not roles.is_empty():
		_play().call("mark_dirty")


# a value was set by hand
func _touched() -> void:
	_dirty()
	_wake(true)
	changed.emit()


# the weather began, ended or changed its source: the old effects and the light of the calendar follow
func _changed_all() -> void:
	refresh()
	_play().call("weather_changed")
	_touched()

# ================================================================ views

func _live() -> MapView:
	return _play().call("get_view")


static func _unit(view: MapView) -> float:
	return maxf(0.001, view.get_cell_px()) / WeatherKinds.CELL


## Everything the views need: nodes, strength, masks. Cheap when nothing changed.
func refresh() -> void:
	var p := _play()
	if p.get("view") == null:
		return
	var on := covers()
	_applied = on
	var now: Array[MapView] = [_live()]
	var tv: PlayTvLevel = p.get("tv_level")
	if tv != null and tv.is_active():
		now.append(tv.view)
	for v in _views:
		if is_instance_valid(v) and not (on and now.has(v)):
			v.set_weather_on(false)
			if v.sight_scale.is_valid():
				v.sight_scale = Callable()
				v.update_sight()
	_views.clear()
	GroundMap.weather_ground = weather_ground if on else Callable()
	if not on:
		_rest.stop()
		set_process(false)
		App.set_continuous(KEY, false)
		audio.stop()
		_fit_scale()
		return
	var win: Variant = p.get("window")
	var tv_on := PlaySky.weather_tv_enabled()
	var window_on: bool = win is PlayWindow and is_instance_valid(win) and _players_watch()
	for v in now:
		if v.weather == null:
			v.set_weather_on(true)
			v.weather.changed.connect(_wake)
		_views.append(v)
		var w := v.weather
		var lid := MapLevels.active_id(v.get_map())
		w.layer.set_quality({"economy": economy()})
		w.set_shown("gm", gm_strength() > 0.0, gm_strength())
		w.set_shown("players", tv_on and (window_on or v.is_player_preview()))
		if w.layer.clock != clock or w.layer.level_id != lid:
			w.layer.track_store = _tracks
			w.layer.set_state(clock, lid)
		_give(v)
	_check_sight()
	refresh_masks()
	_wake(true)


# the masks of the shown level, the older ones until the new are ready
func _give(v: MapView) -> void:
	var w := v.weather
	var lid := MapLevels.active_id(v.get_map())
	var r: Dictionary = _results.get(lid, {})
	if r.is_empty() or r["fit"] != [v.get_map_size(), v.get_cell_px()]:
		if not w.masks_of.is_empty():
			w.set_masks("", {})
		return
	if w.masks_of == lid and w.get_meta("sig", "") == r["sig"]:
		return
	w.set_masks(lid, r["masks"])
	w.set_meta("sig", r["sig"])
	if v == _players_view():
		clock.world = w.layer.world
		clock.strike_points = _strikes(r["masks"]["exposure"], w.layer.world)


func _players_view() -> MapView:
	return _views[_views.size() - 1]


# places a bolt may hit: open ground of the level the players are on
static func _strikes(img: Image, world: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var size := Vector2(img.get_size())
	for y in 24:
		for x in 32:
			var at := Vector2((x + 0.5) / 32.0, (y + 0.5) / 24.0)
			var c := img.get_pixelv(Vector2i(at * size))
			if c.r > 0.9 and c.a > 0.5:
				out.append(at * world)
	return out


# the players' picture runs, or there is none yet: what happens behind a frozen or covered one must not show afterwards
func _players_watch() -> bool:
	var win: Variant = _play().get("window")
	return not (win is PlayWindow and is_instance_valid(win)) or not ((win as PlayWindow).is_frozen() or (win as PlayWindow).is_covered())


func _on_token_moved(id: String, from: Vector2, to: Vector2, view: MapView) -> void:
	if view.weather == null or view.weather.layer.clock == null or view != _players_view() or not _players_watch():
		return
	var layer := view.weather.layer
	if clock.climate.pack <= 0.03 and clock.climate.wetness <= 0.015:
		return
	var t := view.get_token_node(id)
	if t == null or not view.is_token_visible_to_players(id) or view.is_frame_gm("character"):
		return
	if str(t.data.get("attach_kind", "")) == "ride" and not str(t.data.get("attached_to", "")).is_empty():
		return
	var size := maxf(0.1, Store.f(t.data.get("size", 1.0), 1.0))
	if str(t.data.get("kind", "pc")) in ["pc", "marker"] or not view.fog.enabled:
		layer.token_step(id, from, to, size)
	else:
		# prints outside the players' sight would tell them where the figure went
		var n := clampi(ceili(from.distance_to(to) / view.get_cell_px() * 2.0), 1, 200)
		var at := from
		var seen := view.is_position_visible_to_players(from)
		for i in n:
			var next := from.lerp(to, float(i + 1) / n)
			var there := view.is_position_visible_to_players(next)
			if seen and there:
				layer.token_step(id, at, next, size)
			at = next
			seen = there
	_wake(true)

# ================================================================ masks

func _on_item_changed(id: String) -> void:
	if _zones.has(id):
		_zones.erase(id)
		refresh_masks()


## Pictures, roofs, openings or the sky of a level may have changed. Asks once per frame and works only after a change.
func refresh_masks() -> void:
	if _queued or not covers():
		return
	_queued = true
	(func() -> void:
		_queued = false
		_make_masks()).call_deferred()


func _make_masks() -> void:
	if not covers():
		return
	if _busy:
		_again = true
		return
	var stack := _gather()
	var shown := PackedStringArray()
	for v in _views:
		shown.append(MapLevels.active_id(v.get_map()))
	var first := []
	var later := []
	var ids: PackedStringArray = stack["ids"]
	for i in ids.size():
		if (_results.get(ids[i], {}) as Dictionary).get("sig") != stack["sig"]:
			(first if shown.has(ids[i]) else later).append(i)
	if first.is_empty() and ids.size() <= AHEAD:
		first = later.slice(0, 1)
	if first.is_empty():
		return
	_busy = true
	stack["only"] = first
	stack["serial"] = _serial
	if App.is_headless() and OS.get_environment("DMC_WEATHER_WORKER").is_empty():
		_work(stack, get_instance_id())
	else:
		MapTasks.spawn(_work.bind(stack, get_instance_id()), "weather masks")


func _zones_of(id: String) -> Dictionary:
	var item := Library.get_item(id)
	var rev := "%s|%s" % [(item.get("meta", {}) as Dictionary).get("prep", {}), (item.get("meta", {}) as Dictionary).get("hash", "")]
	var have: Dictionary = _zones.get(id, {})
	if have.get("rev") == rev:
		return have
	have = {"rev": rev, "mask": null, "ground": {}}
	if not item.is_empty() and MapPrep.has_prep(item):
		have["mask"] = MapPrep.load_mask(id)
		if MapPrep.has_ground(item):
			var g := MapPrep.load_ground(id)
			have["ground"] = {"mask": g.get("mask"), "water": GroundKinds.number_in(g.get("table", []), "water") if str(g).contains("water") else 0,
				"base": str(g.get("base", "")) == "water"}
	# a picture that was cleared and prepared again counts its revisions from the start: the content decides
	var g_mask: Variant = have["ground"].get("mask")
	have["stamp"] = "%s|%s|%s" % [rev, hash((have["mask"] as Image).get_data()) if have["mask"] != null else 0, hash((g_mask as Image).get_data()) if g_mask is Image else 0]
	_zones[id] = have
	return have


# what the worker needs of every level of the live document, bottom → top. Everything in it is a copy or never written to.
func _gather() -> Dictionary:
	var view := _live()
	var doc := view.get_map()
	var size := view.get_map_size()
	var cell := view.get_cell_px()
	var levels := []
	var ids := MapLevels.ids(doc)
	var signs := []
	var ranks := MapLayers.rank_map(doc.get("layers", []))
	var closed := {}            # sub-layers the players do not see
	for l: Variant in doc.get("layers", []):
		if l is Dictionary and (not bool(l.get("visible", true)) or bool(l.get("gm_only", false)) or not MapLayers.frame_visible(doc, MapLayers.layer_frame(l))
				or view.is_frame_gm(MapLayers.layer_frame(l))):
			closed[str(l.get("id", ""))] = true
	for lid in ids:
		var data := MapLevels.data_of(doc, lid)
		var level := {"outdoor": bool(MapLevels.find(doc, lid).get("outdoor", true)), "openings_open": opened.duplicate(), "roles": roles.duplicate()}
		var pics := []
		var marks := []
		var images: Array = (data.get("images", []) as Array).duplicate()
		for i in images.size():
			images[i] = [float(ranks.get(str((images[i] as Dictionary).get("layer", "ground")), 0.0)) * 1000.0 + i, images[i]]
		images.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		for ranked: Array in images:
			var img: Dictionary = ranked[1]
			if _off(img, data, closed, "ground"):
				continue
			var id := str(img.get("asset_id", ""))
			var item := Library.get_item(id)
			var natural := MapPrep.orig_size(item)
			if item.is_empty() or natural.x <= 0.0:
				continue
			var z := _zones_of(id)
			var pic := {"id": str(img.get("id", "")), "mask": z["mask"], "ground": z["ground"], "xform": MapFit.xform(img, natural), "size": natural}
			var src := Library.thumb_cache_path(id, LOOK_PX)
			if not src.is_empty():
				pic["look_file"] = src
				pic["look_src"] = Library._thumb_src(item)
				pic["look_blend"] = Library._blend_snapshot(item)
				pic["look"] = _looks.get(src)
			pics.append(pic)
			marks.append([pic["id"], id, z["stamp"], pic["xform"], src])
		level["pictures"] = pics
		var waters := []
		for w: Variant in data.get("waters", []):
			if w is Dictionary and not _off(w, data, closed, "ground"):
				waters.append_array(MapItems.polygons("water", w, cell))
		level["waters"] = waters
		var base_sig := str(hash([size, cell, marks, waters]))
		if (_bases.get(lid, {}) as Dictionary).get("sig") == base_sig:
			level["base"] = _bases[lid]["base"]
		level["base_sig"] = base_sig
		var roofs := []
		for r: Variant in data.get("roofs", []):
			if not r is Dictionary or _off(r, data, {}, "above"):
				continue
			var layer_shut := closed.has(str(r.get("layer", "above")))
			roofs.append({"points": MapItems.polygon("roof", r, cell), "visible": not layer_shut and not _roof_hidden(lid, r)})
		level["roofs"] = roofs
		signs.append([lid, level["outdoor"], base_sig, roofs])
		levels.append(level)
	return {"size": size, "cell": cell, "ids": ids, "levels": levels, "sig": str(hash([signs, opened, roles]))}


func _off(d: Dictionary, data: Dictionary, closed: Dictionary, fallback: String) -> bool:
	return bool(d.get("gm_only", false)) or closed.has(str(d.get("layer", fallback))) or MapLayers.group_hidden(data, str(d.get("group", "")))


func _roof_hidden(level_id: String, r: Dictionary) -> bool:
	for v in _views:
		if MapLevels.active_id(v.get_map()) == level_id:
			return v.is_roof_hidden(str(r.get("id", "")))
	return bool(r.get("hidden", false)) or bool(r.get("gm_only", false))


# worker
static func _work(stack: Dictionary, owner_id: int) -> void:
	var looks := {}
	for i: int in stack["only"]:
		for pic: Dictionary in stack["levels"][i]["pictures"]:
			if pic.has("look_file") and pic["look"] == null:
				if not looks.has(pic["look_file"]):
					looks[pic["look_file"]] = _small_picture(pic)
				pic["look"] = looks[pic["look_file"]]
			_mark_water(pic)
	stack["looks"] = looks
	stack["results"] = WeatherMask.build_stack(stack["size"], stack["cell"], stack["levels"], stack["only"])
	for i: int in stack["results"]:
		stack["results"][i]["open"] = WeatherMask.openness(stack["results"][i]["exposure"])[0]
	_done.bind(stack, owner_id).call_deferred()


static func _small_picture(pic: Dictionary) -> Image:
	var img: Image
	if FileAccess.file_exists(pic["look_file"]):
		img = Image.load_from_file(pic["look_file"])
	if img == null or img.is_empty():
		img = Library.make_thumbnail_image(pic["look_src"], pic["look_file"], LOOK_PX, false, pic["look_blend"])
	if img != null and img.is_compressed():
		img.decompress()
	return img


# the ground "water" of the prepared picture as a mask of its own
static func _mark_water(pic: Dictionary) -> void:
	var g: Dictionary = pic.get("ground", {})
	if g.is_empty() or (int(g["water"]) == 0 and not bool(g["base"])):
		return
	var m: Image = g["mask"]
	if m == null:
		var all := Image.create_empty(1, 1, false, Image.FORMAT_L8)
		all.fill(Color.WHITE)
		pic["water"] = all
		return
	var one := m.duplicate() as Image
	one.clear_mipmaps()
	one.convert(Image.FORMAT_R8)
	var d := one.get_data()
	for i in d.size():
		var v := d[i]
		d[i] = 255 if (v == int(g["water"]) and v > 0) or (v == 0 and bool(g["base"])) else 0
	pic["water"] = Image.create_from_data(one.get_width(), one.get_height(), false, Image.FORMAT_L8, d)


static func _done(stack: Dictionary, owner_id: int) -> void:
	var me := instance_from_id(owner_id) as PlayWeather
	if me != null and is_instance_valid(me) and not me.is_queued_for_deletion():
		me._masks_ready(stack)


func _masks_ready(stack: Dictionary) -> void:
	_busy = false
	_looks.merge(stack["looks"], true)
	while _looks.size() > 8:
		_looks.erase(_looks.keys()[0])
	if stack["serial"] == _serial and covers():
		var reached := reaches_players()
		for i: int in stack["results"]:
			var lid: String = stack["ids"][i]
			var m: Dictionary = stack["results"][i]
			_bases[lid] = {"sig": stack["levels"][i]["base_sig"], "base": m["base"]}
			m.erase("base")
			_results[lid] = {"sig": stack["sig"], "fit": [stack["size"], stack["cell"]], "masks": m, "open": m["open"]}
		for v in _views:
			_give(v)
		_check_sight()
		_wake(true)
		openings_changed.emit()
		if reached != reaches_players():
			var sky: PlaySky = _play().get("sky")      # heard or not, and what the calendar's widget says
			sky.recheck_heard()
			sky.changed.emit()
	# newer changes, or the levels nobody looks at
	_again = false
	refresh_masks()

# ================================================================ frames

func _still() -> bool:
	return not _live().animations_enabled


# Something changed: look what the weather needs now. show: bring a standing picture up to date.
func _wake(show: bool = true) -> void:
	if show:
		_settle = 4
	if covers() and not is_processing():
		_acc = 0.0
		_rest.stop()
		set_process(true)


func _process(delta: float) -> void:
	_acc += delta
	var still := _still()
	var fps := 0
	for v in _views:
		if is_instance_valid(v) and v.weather != null:
			fps = maxi(fps, v.weather.layer.wanted_fps())
	if still:
		fps = 0
	var eco := economy()
	if eco:
		fps = mini(fps, ECONOMY_FPS)
	App.set_continuous(KEY, fps >= 30, true)
	var sound := audio.enabled and not still
	if sound:
		_listen(delta)
		audio.tick(delta)
	if fps == 0 and _settle == 0 and not sound:
		_go_to_rest()
		return
	if fps > 0 and _acc < 0.9 / fps:
		return
	if fps == 0 and _settle == 0:
		if _acc >= 0.1:            # only heard
			clock.run(_acc, true)
			_count(_acc)
			_acc = 0.0
		return
	if not still:
		clock.run(_acc, fps > 0 or sound)
		_count(_acc)
	_watch_pace(_acc, fps)
	_draw(0.0 if still else _acc)
	_acc = 0.0
	_settle = maxi(0, _settle - 1)


# economy: the players' map in fewer pixels while weather moves over it. A resting picture is sharp again, a frozen or
# covered one stays as it is.
func _fit_scale() -> void:
	var win: Variant = _play().get("window")
	if not (win is PlayWindow and is_instance_valid(win)):
		return
	var w: PlayWindow = win
	if w.is_frozen() or w.is_covered():
		return
	var low := economy() and covers() and not _views.is_empty() and not _still() and _players_view().weather.layer.moves_for("players")
	w.set_render_scale(ECONOMY_SCALE if low else 1.0)


# the layers take the state of the clock into the picture
func _draw(dt: float) -> void:
	_fit_scale()
	for v in _views:
		if is_instance_valid(v) and v.weather != null:
			v.weather.layer.step(dt)
	var w: Variant = _play().get("window")
	if w is PlayWindow and is_instance_valid(w):
		(w as PlayWindow).world_changed()


func _go_to_rest() -> void:
	_fit_scale()
	set_process(false)
	App.set_continuous(KEY, false)
	_acc = 0.0
	_rest_at = Time.get_ticks_msec()
	if _rest.is_stopped():
		_rest.start()


# once a second while the picture stands or nobody sees it: the weather goes on
func _on_rest() -> void:
	if not covers():
		_rest.stop()
		return
	var now := Time.get_ticks_msec()
	var passed := (now - _rest_at) / 1000.0
	_rest_at = now
	_count(passed)
	if _still():
		if clock.advance_still(passed) and is_seen():
			_draw(0.0)
		return
	clock.run(passed, false)
	if _views.any(func(v: Variant) -> bool: return is_instance_valid(v) and v.weather != null and v.weather.layer.wanted_fps() > 0):
		_wake()


# running weather is saved now and then, not on every frame
func _count(seconds: float) -> void:
	_unsaved += seconds
	_rules_wait += seconds
	if _rules_wait >= RULES_EVERY:
		_rules_wait = 0.0
		if rule_on("sight"):
			_check_sight()
	if _unsaved >= SAVE_EVERY:
		_unsaved = 0.0
		if not clock.frozen:
			_dirty()


## Loudness of the place the players are at: out in the open, under a roof, or deep below where nothing is heard.
## It changes within a second, not at once, when the figures go in or out.
func _listen(delta: float) -> void:
	var v := _players_view()
	var sum := 0.0
	var n := 0
	for t: Variant in v.get_map().get("tokens", []):
		if t is Dictionary and str(t.get("kind", "")) in ["pc", "marker"] and not bool(t.get("hidden", false)):
			sum += exposure_at(v, Store.v2(t.get("pos", [0, 0])))
			n += 1
	var open := v.weather.layer.is_open()
	var goal := lerpf(INSIDE if open else 0.0, 1.0, sum / n) if n > 0 else (1.0 if open else 0.0)
	audio.exposure = move_toward(audio.exposure, goal, delta * 1.2)


func _watch_pace(passed: float, fps: int) -> void:
	if fps < 30 or passed > 0.5:
		_slow_for = 0.0
		return
	_slow_for = _slow_for + passed if passed > 1.0 / SLOW_FPS else maxf(0.0, _slow_for - passed)
	if _slow_for >= SLOW_SECONDS:
		_set_slow(true)


func _set_slow(on: bool) -> void:
	_slow_for = 0.0
	if slow != on:
		slow = on
		slow_changed.emit(on)
