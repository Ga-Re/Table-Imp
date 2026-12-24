class_name WeatherClimate
extends RefCounted
## Slow side of the map weather: temperature, water, ice and snow on the ground, fronts and drifting mist sources.
## Owned and driven by WeatherClock. Two paces share one set of rules (_ground): seconds while the picture runs
## (snow cover in about a minute, as in the tech demo) and hours for jumps of the campaign time.

const MAX_SOURCES := 6
const MIST_STYLES: Array[String] = ["haze", "bog", "magic"]
const MIST_LABELS := {"haze": "Haze##mist", "bog": "Bog##mist", "magic": "Magic##mist"}
## How many seconds of the picture's pace one hour of campaign time is worth, per process.
const HOUR_RATES := {"snow": 9.0, "melt": 2.0, "wet": 20.0, "dry": 15.0, "ice": 10.0}
const PICTURE_RATES := {"snow": 1.0, "melt": 1.0, "wet": 1.0, "dry": 1.0, "ice": 1.0}
const HOUR_STEP := 0.25

var temperature := -4.0
## The GM holds the temperature; false = it follows the kind or `temp_target`.
var manual := false
## Temperature given by the calendar; NAN = the kind's own.
var temp_target := NAN
var pack := 0.0
## How much a full snow cover hides of the painted map: 0 = everything strong stays visible, 1 = all white (tech demo).
var snow_depth := WeatherKinds.range_default("snow_depth")
var banks := Vector2.ZERO
var ice := 0.0
var wetness := 0.0
var rule_sight := false
var rule_ground := false
## Both together: set = both, get = any of them.
var rules: bool:
	get:
		return rule_sight or rule_ground
	set(on):
		rule_sight = on
		rule_ground = on

# fronts
var auto_front := false
var front_seconds := 9.0
var front_hold := 10.0
var timer := 0.0
var stage := 0
var advancing := false
## 0..1 while a front crosses the map, else -1.
var edge := -1.0
var axis := Vector2.RIGHT
var first := {}
var destination := {}

# drifting mist: level id -> [{pos: Vector2, radius, style}] in weather pixels (WeatherKinds.CELL per grid cell)
var sources := {}
var density := 0.79
## Grows with every change of `sources`.
var sources_revision := 0


## GM slider. The calendar and saved values may go further than the slider.
func set_temp(v: float) -> void:
	manual = true
	temperature = WeatherKinds.in_range("temperature", v, temperature)


func auto_temp() -> void:
	manual = false


func goal_temp(kind: String) -> float:
	return float(WeatherKinds.TEMPS.get(kind, 5.0)) if is_nan(temp_target) else temp_target


func set_pack(v: float, direction_deg: float) -> void:
	pack = WeatherKinds.in_range("pack", v, pack)
	banks = Vector2.from_angle(deg_to_rad(direction_deg)) if pack > 0.0 else Vector2.ZERO


func set_wetness(v: float) -> void:
	wetness = WeatherKinds.in_range("wetness", v, wetness)
	if wetness < 0.025:
		ice = 0.0


## Bare, dry ground.
func clear_ground() -> void:
	pack = 0.0
	banks = Vector2.ZERO
	ice = 0.0
	wetness = 0.0

# ================================================================ fronts

func stop_front() -> void:
	auto_front = false
	advancing = false
	edge = -1.0
	timer = 0.0


## Automatic sequence, first front now.
func start_front(w: WeatherClock) -> void:
	auto_front = true
	_next_front(w)


func _next_front(w: WeatherClock) -> void:
	if WeatherKinds.SEQUENCE[stage] == w.kind:
		stage = (stage + 1) % WeatherKinds.SEQUENCE.size()
	var kind := WeatherKinds.SEQUENCE[stage]
	temp_target = NAN
	cross(w, kind, WeatherKinds.preset(kind))
	stage = (stage + 1) % WeatherKinds.SEQUENCE.size()
	timer = front_seconds + front_hold


## One front from the current weather to `channels`, travelling with the wind.
func cross(w: WeatherClock, kind: String, channels: Dictionary) -> void:
	axis = Vector2.from_angle(deg_to_rad(w.direction))
	first = w.current.duplicate()
	w.blend_to(kind, channels, front_seconds)
	destination = w.target.duplicate()
	advancing = not w.frozen
	edge = 0.0 if advancing else -1.0


func _front_step(w: WeatherClock, dt: float) -> void:
	if dt <= 0.0:
		return
	if auto_front:
		timer -= dt
		if timer <= 0.0:
			_next_front(w)
	if advancing:
		edge = minf(1.0, edge + dt / front_seconds)
		if edge >= 1.0:
			end_crossing()


func end_crossing() -> void:
	advancing = false
	edge = -1.0


## For the shaders: travel axis and progress (-1 = no front).
func front_vector() -> Vector3:
	return Vector3(axis.x, axis.y, edge)


## Cloud before / after, snow before / after the front.
func front_mix() -> Vector4:
	if not advancing:
		return Vector4.ZERO
	return Vector4(first["cloud"], destination["cloud"], first["snow"], destination["snow"])

# ================================================================ ground

## One frame of the picture. `env` is WeatherClock.env() for this frame.
func tick(w: WeatherClock, env: Dictionary, dt: float) -> void:
	_front_step(w, dt)
	if not manual:
		temperature = move_toward(temperature, goal_temp(w.kind), dt * 3.1)
	_ground(env, dt, PICTURE_RATES)


## Would the next step change anything here?
func would_change(w: WeatherClock) -> bool:
	if not manual and not is_equal_approx(temperature, goal_temp(w.kind)):
		return true
	var was := [pack, wetness, ice]
	var was_banks := banks
	_ground(w.env(), WeatherClock.MAX_STEP, PICTURE_RATES)
	var out := was != [pack, wetness, ice]
	pack = was[0]
	wetness = was[1]
	ice = was[2]
	banks = was_banks
	return out


## Hours of steady weather at once. env as in tick(), `hour` moves on by itself.
func step_hours(env: Dictionary, hours: float) -> void:
	var left := hours
	var e := env.duplicate()
	while left > 0.0001:
		var h := minf(left, HOUR_STEP)
		_ground(e, h, HOUR_RATES)
		e["hour"] = fposmod(float(e["hour"]) + h, 24.0)
		left -= h


func _ground(env: Dictionary, dt: float, rate: Dictionary) -> void:
	var rain: float = env["rain"]
	var snow: float = env["snow"]
	var day := smoothstep(0.0, 0.45, sin((float(env["hour"]) - 6.0) * PI / 12.0))
	var drying: float = 0.0025 + day * (0.003 + float(env["sun"]) * 0.0125 + float(env["hot"]) * 0.078) + 0.000033 * float(env["wind"])
	var cold := 1.0 - smoothstep(-2.0, 2.0, temperature)
	var melt := clampf(temperature * 0.0037, 0.0, 0.078) + rain * 0.021
	var before := pack
	var add: float = snow * cold * dt * 0.019 * float(rate["snow"])
	pack = clampf(pack + add - melt * dt * float(rate["melt"]), 0.0, 1.0)
	if add > 0.0:
		var share: float = add / maxf(before + add, 0.01) + float(env["storm"]) * dt * float(rate["snow"]) * 0.08
		banks = banks.lerp(Vector2.from_angle(deg_to_rad(float(env["direction"]))), clampf(share, 0.0, 1.0))
	if pack <= 0.0:
		banks = Vector2.ZERO
	if wetness < 0.025:
		ice = 0.0
	else:
		var goal := 1.0 if temperature < -0.8 else (0.0 if temperature > 0.8 else ice)
		ice = move_toward(ice, goal, dt * float(rate["ice"]) * (0.154 if temperature < 0.0 else 0.237))
	wetness = clampf(wetness + maxf(0.0, before - pack) * 0.72 + dt * (float(rate["wet"]) * 0.184 * rain
		- float(rate["dry"]) * drying * (1.0 - ice)), 0.0, 1.0)

# ================================================================ drifting mist

## Adds a source on a level; the seventh replaces the oldest. style: index of MIST_STYLES.
func add_source(level_id: String, pos: Vector2, radius: float = 174.0, style: int = 0) -> void:
	if not pos.is_finite():
		return
	var list: Array = sources.get_or_add(level_id, [])
	if list.size() >= MAX_SOURCES:
		list.pop_front()
	list.append({"pos": pos, "radius": WeatherKinds.in_range("mist_radius", radius), "style": clampi(style, 0, MIST_STYLES.size() - 1)})
	sources_revision += 1


func remove_source(level_id: String, index: int) -> void:
	var list: Array = sources.get(level_id, [])
	if index >= 0 and index < list.size():
		list.remove_at(index)
		sources_revision += 1


func clear_sources(level_id: String) -> void:
	if sources.erase(level_id):
		sources_revision += 1


## Drops the sources of levels that no longer exist.
func keep_levels(ids: Array) -> void:
	for id: String in sources.keys():
		if not ids.has(id):
			clear_sources(id)


func source_count(level_id: String) -> int:
	return (sources.get(level_id, []) as Array).size()


## Always MAX_SOURCES entries for the shader: x, y, radius, style.
func source_marks(level_id: String) -> PackedVector4Array:
	var out := PackedVector4Array()
	for s: Dictionary in sources.get(level_id, []):
		out.append(Vector4(s["pos"].x, s["pos"].y, s["radius"], s["style"]))
	out.resize(MAX_SOURCES)
	return out

# ================================================================ rules (pure)

## Sight 0.25..1 at a spot. exposure: 0 sheltered .. 1 open sky; indoors: the spot is under a roof or underground.
## env: {storm, mist, rain, snow} as in WeatherClock.env().
static func sight_factor(env: Dictionary, exposure: float, indoors: bool = false) -> float:
	var sky := clampf(exposure, 0.0, 1.0) * (0.24 if indoors else 1.0)
	return clampf(1.0 - sky * (0.78 * float(env["storm"]) + 0.68 * float(env["mist"]) + 0.37 * float(env["rain"])
		+ 0.12 * float(env["snow"])), 0.25, 1.0)


## Sight inside one mist source.
static func mist_factor(distance: float, radius: float, mist_density: float) -> float:
	return 1.0 - 0.63 * clampf(mist_density, 0.0, 1.0) * (1.0 - smoothstep(0.24 * radius, radius, distance))


## Speed: half on deep snow and on frozen puddles. Only for spots under the open sky.
static func movement_factor(snow_pack: float, ice_amount: float, on_puddle: bool, exposure: float = 1.0) -> float:
	if exposure < 0.5:
		return 1.0
	return 0.5 if snow_pack > 0.73 or (on_puddle and ice_amount > 0.55) else 1.0


## Sight at a spot of a level with all its mist sources (pos in weather pixels); 1 while the rules are off.
func sight_at(w: WeatherClock, level_id: String, pos: Vector2, exposure: float, indoors: bool = false) -> float:
	if not rule_sight:
		return 1.0
	var out := sight_factor(w.env(), exposure, indoors)
	for s: Dictionary in sources.get(level_id, []):
		out = minf(out, mist_factor(pos.distance_to(s["pos"]), s["radius"], density))
	return out


func movement_at(on_puddle: bool, exposure: float) -> float:
	return movement_factor(pack, ice, on_puddle, exposure) if rule_ground else 1.0

# ================================================================ save

func to_dict() -> Dictionary:
	var src := {}
	for id: String in sources:
		var rows: Array = []
		for s: Dictionary in sources[id]:
			rows.append([s["pos"].x, s["pos"].y, s["radius"], s["style"]])
		if not rows.is_empty():
			src[id] = rows
	var front := {"auto": auto_front, "seconds": front_seconds, "hold": front_hold, "timer": timer, "stage": stage}
	if advancing:
		front.merge({"edge": edge, "axis": [axis.x, axis.y], "first": first.duplicate(), "destination": destination.duplicate()})
	return {"temp": temperature, "manual": manual, "goal": null if is_nan(temp_target) else temp_target, "pack": pack, "depth": snow_depth,
		"bank": [banks.x, banks.y], "ice": ice, "wet": wetness, "rule_sight": rule_sight, "rule_ground": rule_ground, "density": density, "sources": src, "front": front}


## Replaces everything; broken values become defaults. base: channel set for a front with gaps.
func from_dict(data: Variant, base: Dictionary) -> void:
	var d: Dictionary = data if data is Dictionary else {}
	temperature = WeatherKinds.num(d.get("temp"), -4.0, WeatherKinds.TEMP_MIN, WeatherKinds.TEMP_MAX)
	manual = _flag(d.get("manual"))
	var goal := WeatherKinds.num(d.get("goal"), 999.0, -1000.0, 1000.0)
	temp_target = NAN if goal > 998.0 else clampf(goal, WeatherKinds.TEMP_MIN, WeatherKinds.TEMP_MAX)
	pack = WeatherKinds.in_range("pack", d.get("pack"))
	snow_depth = WeatherKinds.in_range("snow_depth", d.get("depth"))
	banks = _vec(d.get("bank")).limit_length() if pack > 0.0 else Vector2.ZERO
	ice = WeatherKinds.num(d.get("ice"), 0.0, 0.0, 1.0)
	wetness = WeatherKinds.in_range("wetness", d.get("wet"))
	rules = _flag(d.get("rules"))           # tech demo: one switch for both
	if d.has("rule_sight") or d.has("rule_ground"):
		rule_sight = _flag(d.get("rule_sight"))
		rule_ground = _flag(d.get("rule_ground"))
	density = WeatherKinds.in_range("mist_density", d.get("density"))
	_read_sources(d.get("sources"))
	stop_front()
	var f: Dictionary = d["front"] if d.get("front") is Dictionary else {}
	front_seconds = WeatherKinds.in_range("front_seconds", f.get("seconds"))
	front_hold = WeatherKinds.in_range("front_hold", f.get("hold"))
	stage = int(WeatherKinds.num(f.get("stage"), 0.0, 0.0, WeatherKinds.SEQUENCE.size() - 1))
	auto_front = _flag(f.get("auto"))
	timer = WeatherKinds.num(f.get("timer"), front_hold, 0.0, front_seconds + front_hold) if auto_front else 0.0
	var e := WeatherKinds.num(f.get("edge"), -1.0, -1.0, 1.0)
	var a := _vec(f.get("axis"))
	if e >= 0.0 and e < 1.0 and a.length() > 0.01 and f.get("first") is Dictionary and f.get("destination") is Dictionary:
		advancing = true
		edge = e
		axis = a.normalized()
		first = WeatherKinds.channels(f["first"], base)
		destination = WeatherKinds.channels(f["destination"], base)


func _read_sources(data: Variant) -> void:
	sources = {}
	sources_revision += 1
	if not data is Dictionary:
		return
	for id: Variant in data:
		if not data[id] is Array:
			continue
		for row: Variant in data[id]:
			if row is Array and (row as Array).size() == 4 and source_count(str(id)) < MAX_SOURCES:
				var p := Vector2(WeatherKinds.num(row[0], NAN, -1e6, 1e6), WeatherKinds.num(row[1], NAN, -1e6, 1e6))
				add_source(str(id), p, WeatherKinds.in_range("mist_radius", row[2]), int(WeatherKinds.num(row[3], 0.0, 0.0, 2.0)))


static func _flag(v: Variant) -> bool:
	return v is bool and v


static func _vec(v: Variant) -> Vector2:
	if v is Array and (v as Array).size() == 2:
		return Vector2(WeatherKinds.num(v[0], 0.0, -1.0, 1.0), WeatherKinds.num(v[1], 0.0, -1.0, 1.0))
	return Vector2.ZERO
