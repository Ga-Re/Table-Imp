class_name WeatherClock
extends RefCounted
## The running weather of a scene: channel blending, wind and gusts, cloud drift, lightning, and the climate below.
## One clock feeds every WeatherLayer (GM and TV, also on two levels), so all of them show the same weather.
## It knows no nodes, calendar or map. The same seed and the same steps give the same weather, bolts included.
##
##   clock.set_kind("rain")                       a click of the GM (0.7 s blend, ends the fronts)
##   clock.apply_calendar(weather, dir, true)     calendar change, true = as a front crossing the map
##   clock.run(delta, live)                       the owner calls it all the time, see there
##   clock.advance_hours(8.0, segments)           "+8 h": ground and temperature as they are afterwards
##   clock.to_dict() / from_dict(data)            state.json; from_dict takes anything
##
## Angles are degrees clockwise from east (the direction the wind blows TO), lengths are weather pixels.

signal kind_changed(kind: String)
## distance_m: for the delay of the thunder. Distant glow has neither bolt nor thunder.
signal lightning(position: Vector2, distant: bool, distance_m: float)

const VERSION := 1
const MAX_STEP := 0.15
## Pace of a clock nobody watches, and the longest gap advance_idle() makes up for.
const IDLE_SECONDS := 1.0
const IDLE_MAX := 7200.0
const IDLE_STEPS := 2000
## Mist below this is not drawn (ground.gdshader).
const MIST_SEEN := 0.34
enum Pace {REST, GROUND, SLOW, FULL}
const KIND_SECONDS := 0.7
## Longest bolt, so that it does not cross a huge map from its upper edge.
const BOLT_HEIGHT := 1100.0
const DEFAULT_HOUR := 14.0

var climate := WeatherClimate.new()
var kind := WeatherKinds.DEFAULT_KIND
## Channel values now and at the end of the blend, before `power`.
var current := {}
var target := {}
## Values the GM holds against kind changes ("back to automatic" = clear_override).
var overrides := {}
var power := 1.0
var hour := DEFAULT_HOUR
var direction := 20.0
var direction_target := 20.0
## Pause button: time stands still, settings still apply.
var frozen := false
## Damped flashes, a device setting (not saved here).
var gentle := true
## Size of the shown level in weather pixels, for the place of the bolts.
var world := Vector2(2048, 1325)
## Possible places of a strike (open sky); empty = anywhere on the level.
var strike_points := PackedVector2Array()

# results of the last step
var clock := 0.0
var storm := 0.0
var gust := 1.0
var drift := Vector2.ZERO
var snow_velocity := Vector2.ZERO
var snow_travel := Vector2.ZERO
var flash := 0.0
var bolts: Array[PackedVector2Array] = []
var bolt_age := 10.0
var bolt_distant := false
var strike := Vector2.ZERO

# clouds and light shafts
var cloud_speed := 1.0
var cloud_change := 1.0
var cloud_scale := 1.0
var cloud_opacity := 0.0
var shadow_strength := 0.78
var shaft_frequency := 0.36
## Sun and daylight through windows and open doors, 0 = none.
var window_light := 0.8
var cloud_offset := Vector2.ZERO
var cloud_age := 0.0
## Grows with every new shaft: the layer then looks for a new gap in the clouds.
var shaft_cycle := 0
var shaft_phase := 0.0

var _seed := 0
var _rng := RandomNumberGenerator.new()
var _from := {}
var _transition := 0.0
var _duration := 0.0
var _next_bolt := 2.3
var _next_glow := 4.7
var _idle := 0.0


func _init(rng_seed: int = 18773) -> void:
	set_seed(rng_seed)
	blend_to(kind, WeatherKinds.preset(kind), 0.0)


func set_seed(v: int) -> void:
	_seed = v
	_rng.seed = v

# ================================================================ setting the weather

## The GM picks a kind. Ends the fronts and gives the temperature back to the kind. front: it crosses the map with the wind.
func set_kind(id: String, seconds: float = KIND_SECONDS, front: bool = false) -> void:
	if not WeatherKinds.PRESETS.has(id):
		return
	climate.stop_front()
	climate.temp_target = NAN
	if power < 0.01:
		power = 1.0
	if front:
		climate.cross(self, id, WeatherKinds.preset(id))
	else:
		blend_to(id, WeatherKinds.preset(id), seconds)


## Weather of the calendar (see WeatherKinds.from_calendar); harmless when nothing changed. front: it crosses the map with the wind.
func apply_calendar(weather: Dictionary, wind_direction: float = NAN, front: bool = false, seconds: float = KIND_SECONDS) -> void:
	var w := WeatherKinds.from_calendar(weather)
	var wanted: Dictionary = (w["channels"] as Dictionary).merged(overrides, true)
	var same: bool = w["kind"] == kind and not climate.auto_front and wanted.keys().all(func(k: String) -> bool:
		return is_equal_approx(wanted[k], target[k]))
	climate.temp_target = w["temperature"]
	if same:
		pass  # only the temperature moved within the calendar step
	elif front:
		climate.stop_front()
		climate.cross(self, w["kind"], w["channels"])
	else:
		climate.stop_front()
		blend_to(w["kind"], w["channels"], seconds)
	if is_finite(wind_direction):
		set_direction(wind_direction)


## Blend from the values of this moment; overrides stay on top.
func blend_to(id: String, channels: Dictionary, seconds: float) -> void:
	var new_kind := id != kind
	kind = id
	_from = current.duplicate()
	target = WeatherKinds.channels(channels, WeatherKinds.preset(id))
	target.merge(overrides, true)
	_transition = 0.0
	_duration = 0.0 if frozen or _from.is_empty() else maxf(0.0, seconds)
	if _duration <= 0.0:
		current = target.duplicate()
	_next_bolt = 2.3
	_next_glow = 4.7
	if new_kind:
		kind_changed.emit(kind)


## Sets one channel (or "wind") at once, until the next kind.
func set_channel(key: String, value: float) -> void:
	if not target.has(key):
		return
	var v := WeatherKinds.num(value, target[key], 0.0, WeatherKinds.channel_max(key))
	current[key] = v
	target[key] = v
	_from[key] = v
	if climate.advancing:
		climate.first[key] = v
		climate.destination[key] = v


## Like set_channel, and kept when the kind changes.
func set_override(key: String, value: float) -> void:
	if target.has(key):
		set_channel(key, value)
		overrides[key] = target[key]


## Back to automatic. automatic: the value without the override (default: the kind's).
func clear_override(key: String, automatic: float = NAN) -> void:
	if overrides.erase(key):
		set_channel(key, automatic if is_finite(automatic) else float(WeatherKinds.preset(kind)[key]))


func set_power(v: float) -> void:
	power = WeatherKinds.in_range("power", v, power)


func set_direction(deg: float) -> void:
	if not is_finite(deg):
		return
	direction_target = fposmod(deg, 360.0)
	if frozen:
		direction = direction_target


func rotate_wind(deg: float = 45.0) -> void:
	set_direction(direction_target + deg)

# ================================================================ reading

## Channel with the live strength, 0..1.
func level(key: String) -> float:
	return clampf(float(current[key]) * power, 0.0, 1.0)


## Strength for a precipitation field ("snow", "hail", "rain"): while a front crosses, the larger of both sides.
func fall_amount(key: String) -> float:
	if not climate.advancing:
		return level(key)
	return clampf(maxf(climate.first[key], climate.destination[key]) * power, 0.0, 1.0)


## Shares of fall_amount() before and behind the front.
func fall_shares(key: String) -> Vector2:
	if not climate.advancing:
		return Vector2.ONE
	return Vector2(climate.first[key], climate.destination[key]) * power / maxf(0.001, fall_amount(key))


func wind_axis() -> Vector2:
	return Vector2.from_angle(deg_to_rad(direction))


## Sum for _ground() and the rules.
func env() -> Dictionary:
	return _env(current, storm, hour, direction)


func _env(ch: Dictionary, storm_now: float, at_hour: float, deg: float) -> Dictionary:
	var out := {"wind": float(ch["wind"]), "storm": storm_now, "hour": at_hour, "direction": deg}
	for k: String in ["sun", "hot", "rain", "snow", "mist"]:
		out[k] = clampf(float(ch[k]) * power, 0.0, 1.0)
	return out


func _storm_of(ch: Dictionary) -> float:
	return smoothstep(36.0, 97.0, float(ch["wind"])) * clampf(float(ch["snow"]) * power, 0.0, 1.0)


## How strongly a shaft of light shows now, 0..1.
func shaft_envelope() -> float:
	var half := 0.5 * clampf(shaft_frequency, 0.0, 1.0)
	if half <= 0.0:
		return 0.0
	return (1.0 - smoothstep(0.42 * half, half, absf(shaft_phase))) * smoothstep(0.0, 0.04, half)


## Does the picture change by itself? False: no frames needed until a setting changes (or next_event_in() is over).
func is_moving() -> bool:
	if frozen:
		return false
	if _transition < _duration or climate.advancing or bolt_age < 1.65 or absf(wrapf(direction_target - direction, -180.0, 180.0)) > 0.01:
		return true
	for k: String in ["rain", "snow", "hail", "dust", "sand", "hot", "storm", "glow"]:
		if level(k) > 0.005:
			return true
	return level("mist") > MIST_SEEN or (level("cloud") > 0.025 and float(current["wind"]) * cloud_speed + cloud_change > 0.0)


## Snow, water, ice or temperature are on their way somewhere (asks the state, so it is right after every setter too).
func ground_moves() -> bool:
	return not frozen and climate.would_change(self)


## How many pictures the weather is worth: SLOW = only clouds, mist and motes of dust drift in a light wind.
func pace() -> Pace:
	if not is_moving():
		return Pace.GROUND if ground_moves() else Pace.REST
	if _transition < _duration or climate.advancing or bolt_age < 1.65 or absf(wrapf(direction_target - direction, -180.0, 180.0)) > 0.01:
		return Pace.FULL
	for k: String in ["rain", "snow", "hail", "sand", "hot", "storm"]:
		if level(k) > 0.005:
			return Pace.FULL
	return Pace.SLOW if float(current["wind"]) * maxf(1.0, cloud_speed) <= 30.0 else Pace.FULL


## Seconds until the next automatic front, INF without.
func next_event_in() -> float:
	return climate.timer if climate.auto_front and not frozen else INF

# ================================================================ time

## The one hook of the owner (one owner per clock, never a layer): call it with the time that passed, always, whether the
## weather is seen or not. live: a layer needs frames or the sound is on → every step counts; otherwise the time is
## collected and made up for once a second, so storms, snow and fronts go on while nobody looks.
func run(delta: float, live: bool) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	_idle += delta
	if live and _idle <= MAX_STEP:
		advance(_idle)
		_idle = 0.0
	elif live or _idle >= IDLE_SECONDS:
		advance_idle(_idle)
		_idle = 0.0


func advance(delta: float) -> void:
	_advance(clampf(delta, 0.0, MAX_STEP) if is_finite(delta) else 0.0)


func _advance(delta: float) -> void:
	var dt := 0.0 if frozen else delta
	clock += dt
	_blend_step(dt)
	_wind_step(dt)
	climate.tick(self, env(), dt)
	_lightning_step(dt)


func _blend_step(dt: float) -> void:
	if _transition >= _duration:
		return
	_transition += dt
	var x := smoothstep(0.0, _duration, _transition)
	for k: String in target:
		current[k] = target[k] if _transition >= _duration else lerpf(_from[k], target[k], x)


## For a picture without animations: blends, fronts, temperature and the ground go on, nothing drifts, falls or flashes.
## False: the picture is as it was.
func advance_still(delta: float) -> bool:
	var dt := clampf(delta, 0.0, IDLE_MAX) if is_finite(delta) and not frozen else 0.0
	if dt <= 0.0:
		return false
	var moves := _transition < _duration or climate.advancing or bolt_age < 1.65 or direction != direction_target or climate.would_change(self)
	var auto := climate.auto_front
	_blend_step(dt)
	direction = direction_target
	storm = _storm_of(current)
	climate.tick(self, env(), dt)
	bolt_age += dt
	flash = 0.0
	bolts.clear()
	return moves or auto


## Time that passed without frames, up to IDLE_MAX; five minutes and more in coarser steps.
func advance_idle(seconds: float) -> void:
	var left := clampf(seconds, 0.0, IDLE_MAX) if is_finite(seconds) else 0.0
	var step := maxf(MAX_STEP, left / IDLE_STEPS)
	while left > 0.0:
		_advance(minf(left, step))
		left -= step


func _wind_step(dt: float) -> void:
	var turn := wrapf(direction_target - direction, -180.0, 180.0)
	direction = fposmod(direction + clampf(turn, -dt * 86.0, dt * 86.0), 360.0)
	var a := wind_axis()
	var speed := float(current["wind"])
	var f := smoothstep(25.0, 100.0, speed)
	storm = _storm_of(current)
	gust = 1.0 + f * (0.205 * sin(clock * 1.76) + 0.146 * sin(clock * 3.43 + 1.6) + 0.087 * sin(clock * 0.747 + 0.32))
	snow_velocity = a.rotated(f * 0.085 * sin(clock * 2.7)) * speed * (1.6 + 8.9 * f) * gust
	snow_travel += snow_velocity * dt
	var travel := a * speed * dt
	drift += travel
	var cloud_travel := travel * cloud_speed * 0.00193
	cloud_offset += cloud_travel
	cloud_age += dt * cloud_change
	var length := lerpf(0.38, 0.57, CalendarWeather.rnd(_seed, shaft_cycle, 31))
	shaft_phase += minf(maxf(cloud_travel.length(), 0.011 * dt * cloud_change) / length, dt * 0.1)
	if shaft_phase >= 0.5:
		shaft_phase -= 1.0
		shaft_cycle += 1


func _lightning_step(dt: float) -> void:
	bolt_age += dt
	_next_bolt -= dt * level("storm")
	_next_glow -= dt * level("glow")
	if _next_bolt <= 0.0 and bolt_age > 1.8:
		trigger()
		_next_bolt = _rng.randf_range(4.0, 9.0)
	if _next_glow <= 0.0 and bolt_age > 1.8:
		trigger(true)
		_next_glow = _rng.randf_range(3.0, 7.0)
	flash = exp(-bolt_age * (3.25 if bolt_distant else 5.6)) * (0.71 if bolt_distant else 1.0) * (0.08 if gentle else 1.0)
	if bolt_age >= 1.55:
		bolts.clear()


## A flash now (the GM's button: also set frozen = false). point: where, default a random place.
func trigger(distant: bool = false, point: Vector2 = Vector2(-1, -1), distance_m: float = -1.0) -> void:
	bolt_distant = distant
	bolt_age = 0.0
	strike = point
	if point.x < 0.0:
		if strike_points.is_empty():
			strike = world * Vector2(_rng.randf_range(0.22, 0.80), _rng.randf_range(0.38, 0.82))
		else:
			strike = strike_points[_rng.randi_range(0, strike_points.size() - 1)]
	bolts.clear()
	var meters := 0.0
	if not distant:
		var top := Vector2(strike.x + _rng.randf_range(-220.0, 220.0), maxf(-10.0, strike.y - BOLT_HEIGHT))
		var path := _branch(top, strike, 5)
		bolts.append(path)
		for j in 5:
			var a := path[_rng.randi_range(1, 23)]
			bolts.append(_branch(a, a + Vector2(_rng.randf_range(-160.0, 160.0), _rng.randf_range(70.0, 201.0)), 4))
		meters = distance_m if distance_m >= 0.0 else _rng.randf_range(115.0, 690.0)
	lightning.emit(strike, distant, meters)


func _branch(a: Vector2, b: Vector2, depth: int) -> PackedVector2Array:
	var pts := PackedVector2Array([a, b])
	for j in depth:
		for i in range(pts.size() - 1, 0, -1):
			var side := (pts[i] - pts[i - 1]).orthogonal()
			pts.insert(i, (pts[i] + pts[i - 1]) * 0.5 + side * _rng.randf_range(-0.24, 0.24))
	return pts


## A jump of the campaign time. Ground and temperature get their state after `hours`, nothing is played.
## segments: the weather on the way (WeatherKinds.calendar_segments: {hours, channels, temperature, direction, hour}),
## [] = the current weather lasts. Afterwards call apply_calendar() for the weather at the new time.
## A running front is finished; the automatic sequence only starts its waiting time again.
func advance_hours(hours: float, segments: Array = []) -> void:
	if not is_finite(hours) or hours <= 0.0:
		return
	_finish_blend()
	if segments.is_empty():
		var h := minf(hours, WeatherKinds.MAX_DAYS * 24.0)
		if not climate.manual:
			climate.temperature = climate.goal_temp(kind)
		climate.step_hours(_env(target, _storm_of(target), hour + hours - h, direction_target), h)
	else:
		_run_segments(segments)
	hour = fposmod(hour + hours, 24.0)


## Start of a scene: ground as the weather of the days before left it.
func derive_ground(segments: Array) -> void:
	climate.clear_ground()
	_finish_blend()
	_run_segments(segments)


func _run_segments(segments: Array) -> void:
	for s: Variant in segments:
		if not s is Dictionary:
			continue
		var ch := WeatherKinds.channels(s.get("channels"), target)
		ch.merge(overrides, true)
		if not climate.manual:
			climate.temperature = WeatherKinds.num(s.get("temperature"), climate.temperature, WeatherKinds.TEMP_MIN, WeatherKinds.TEMP_MAX)
		climate.step_hours(_env(ch, _storm_of(ch), WeatherKinds.num(s.get("hour"), hour, 0.0, 24.0),
			WeatherKinds.num(s.get("direction"), direction_target, -360.0, 720.0)), WeatherKinds.num(s.get("hours"), 0.0, 0.0, WeatherKinds.MAX_DAYS * 24.0))


func _finish_blend() -> void:
	current = target.duplicate()
	_transition = _duration
	direction = direction_target
	storm = _storm_of(current)
	bolts.clear()
	bolt_age = 10.0
	flash = 0.0
	climate.end_crossing()
	if climate.auto_front:
		climate.timer = climate.front_hold

# ================================================================ save

## Not saved: particles, bolts, tracks, pause and the device settings (gentle, volume).
func to_dict() -> Dictionary:
	var out := {"v": VERSION, "seed": _seed, "rng": str(_rng.state), "kind": kind, "power": power, "hour": hour, "heading": direction_target,
		"channels": target.duplicate(), "overrides": overrides.duplicate(), "bolt_in": [_next_bolt, _next_glow],
		"clouds": {"speed": cloud_speed, "change": cloud_change, "scale": cloud_scale, "seen": cloud_opacity, "shadow": shadow_strength,
			"shafts": shaft_frequency, "windows": window_light, "offset": [cloud_offset.x, cloud_offset.y], "age": cloud_age, "cycle": shaft_cycle, "phase": shaft_phase},
		"climate": climate.to_dict()}
	if _transition < _duration:
		out["blend"] = {"from": _from.duplicate(), "at": _transition, "seconds": _duration, "direction": direction}
	return out


## Replaces the whole state. Broken or missing values become defaults, saves of the tech demo are converted.
## False: nothing usable was there, the clock now shows the default weather.
func from_dict(data: Variant) -> bool:
	var d: Dictionary = data if data is Dictionary else {}
	if not d.has("v") and d.has("preset"):
		d = _from_demo(d)
	var ok := WeatherKinds.PRESETS.has(str(d.get("kind", "")))
	set_seed(int(WeatherKinds.num(d.get("seed"), _seed, -9e15, 9e15)))
	if str(d.get("rng", "")).is_valid_int():
		_rng.state = str(d["rng"]).to_int()
	var old_kind := kind
	kind = str(d["kind"]) if ok else WeatherKinds.DEFAULT_KIND
	power = WeatherKinds.in_range("power", d.get("power"))
	hour = WeatherKinds.num(d.get("hour"), DEFAULT_HOUR, 0.0, 23.9999)
	direction_target = fposmod(WeatherKinds.num(d.get("heading"), 20.0, -36000.0, 36000.0), 360.0)
	direction = direction_target
	overrides = {}
	if d.get("overrides") is Dictionary:
		for k: String in WeatherKinds.preset(kind):
			var x := WeatherKinds.num(d["overrides"].get(k), -1.0, -1.0, WeatherKinds.channel_max(k))
			if x >= 0.0:
				overrides[k] = x
	target = WeatherKinds.channels(d.get("channels"), WeatherKinds.preset(kind))
	target.merge(overrides, true)
	current = target.duplicate()
	_from = target.duplicate()
	_transition = 0.0
	_duration = 0.0
	climate.from_dict(d.get("climate"), target)
	if d.get("blend") is Dictionary:
		_read_blend(d["blend"])
	else:
		climate.end_crossing()
	var next: Array = d["bolt_in"] if d.get("bolt_in") is Array and (d["bolt_in"] as Array).size() == 2 else [2.3, 4.7]
	_next_bolt = WeatherKinds.num(next[0], 2.3, 0.0, 9.0)
	_next_glow = WeatherKinds.num(next[1], 4.7, 0.0, 9.0)
	_read_clouds(d["clouds"] if d.get("clouds") is Dictionary else {})
	bolts.clear()
	bolt_age = 10.0
	flash = 0.0
	storm = _storm_of(current)
	if kind != old_kind:
		kind_changed.emit(kind)
	return ok


func _read_blend(b: Dictionary) -> void:
	var seconds := WeatherKinds.num(b.get("seconds"), 0.0, 0.0, 60.0)
	var at := WeatherKinds.num(b.get("at"), seconds, 0.0, seconds)
	if at >= seconds:
		climate.end_crossing()
		return
	_from = WeatherKinds.channels(b.get("from"), target)
	_duration = seconds
	_transition = at
	direction = fposmod(WeatherKinds.num(b.get("direction"), direction_target, -36000.0, 36000.0), 360.0)
	var x := smoothstep(0.0, _duration, _transition)
	for k: String in target:
		current[k] = lerpf(_from[k], target[k], x)


func _read_clouds(c: Dictionary) -> void:
	cloud_speed = WeatherKinds.in_range("cloud_speed", c.get("speed"))
	cloud_change = WeatherKinds.in_range("cloud_change", c.get("change"))
	cloud_scale = WeatherKinds.in_range("cloud_scale", c.get("scale"))
	# "opacity" (up to 0.1.5): 0.1 was what every scene got by itself, not a choice of the GM
	var old: Variant = c.get("opacity")
	cloud_opacity = WeatherKinds.in_range("cloud_opacity", c.get("seen", null if old is float and is_equal_approx(old, 0.1) else old))
	shadow_strength = WeatherKinds.in_range("shadow_strength", c.get("shadow"))
	shaft_frequency = WeatherKinds.in_range("shaft_frequency", c.get("shafts"))
	window_light = WeatherKinds.in_range("window_light", c.get("windows"))
	var o: Array = c["offset"] if c.get("offset") is Array and (c["offset"] as Array).size() == 2 else [0.0, 0.0]
	cloud_offset = Vector2(WeatherKinds.num(o[0], 0.0, -1e6, 1e6), WeatherKinds.num(o[1], 0.0, -1e6, 1e6))
	cloud_age = WeatherKinds.num(c.get("age"), 0.0, 0.0, 1e7)
	shaft_cycle = int(WeatherKinds.num(c.get("cycle"), 0.0, 0.0, 1e9))
	shaft_phase = WeatherKinds.num(c.get("phase"), 0.0, -0.5, 0.5)


## Save file of the tech demo in today's form.
static func _from_demo(d: Dictionary) -> Dictionary:
	var c: Dictionary = (d["climate"] as Dictionary).duplicate() if d.get("climate") is Dictionary else {}
	c["wet"] = d.get("saturation")
	c["front"] = {"auto": c.get("fronts"), "stage": c.get("stage")}
	if c.get("sources") is Array:
		var by_floor := {}
		for i in (c["sources"] as Array).size():
			by_floor[str(i)] = c["sources"][i]
		c["sources"] = by_floor
	var clouds: Dictionary = (d["solar"] as Dictionary).duplicate() if d.get("solar") is Dictionary else {}
	clouds["change"] = clouds.get("evolution")
	clouds["shafts"] = clouds.get("shaft_frequency")
	return {"kind": WeatherKinds.DEMO_NAMES.get(str(d["preset"]), ""), "power": d.get("power"), "hour": d.get("hour"),
		"heading": d.get("heading"), "channels": d.get("mix"), "clouds": clouds, "climate": c}
