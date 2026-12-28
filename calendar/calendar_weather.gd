class_name CalendarWeather
extends RefCounted
## Weather generator: climate preset × season, persistent weather that evolves in 4-hour steps (Markov chain).
##
## The weather is a PURE FUNCTION of (seed, step): step n = floor(minute / 240). Every step either starts a new
## weather front ("regeneration": drawn from the climate's seasonal distribution, probability REGEN, forced every
## FORCE_EVERY steps) or follows the Markov row of the previous state (stay or move to a plausible neighbour).
## chain(n) scans back to the latest front (or GM override) and walks forward — so the forecast for any day is
## deterministic, consistent with the hours before it, and needs no stored history. GM overrides
## ({step: {state, intensity, start}}) act as fronts with a fixed state that holds at least HOLD_MIN minutes from the
## moment it was set; while the chain stays in that state the GM's type (snow stays snow) and intensity apply.
##
## A weather dictionary: {state, intensity 0..1, temp (°C), wind 0..1, step, season, climate,
##   override (step key of the GM override driving the chain, "" = generated), forced (GM state still unchanged)}
## and, only while the GM's state lasts and has one, variant ("heat", "hail", "blizzard", "sandstorm": WeatherKinds).

const STEP_MIN := 240
const REGEN := 0.12
const FORCE_EVERY := 48
## A GM override holds its state at least this long from the moment it was set (then it evolves naturally).
const HOLD_MIN := 240
## calgap: hold choices for a GM override (minutes; -1 = until the GM changes or clears it).
const HOLDS := [240, 1440, -1]
const HOLD_LABELS := {240: "For 4 hours", 1440: "For a day", -1: "Until I change it"}
const HOLD_FOREVER := 0x3FFFFFFFFFFFFFFF
const STATES := ["clear", "cloudy", "rain", "storm", "snow", "fog", "wind"]
## English labels, translated at display (label()).
const LABELS := {"clear": "Clear##weather", "cloudy": "Cloudy##weather", "rain": "Rain##weather", "storm": "Storm##weather",
	"snow": "Snow##weather", "fog": "Fog##weather", "wind": "Windy##weather"}
const ICONS := {"clear": "sun", "cloudy": "cloud", "rain": "cloud-rain", "storm": "cloud-lightning", "snow": "snowflake",
	"fog": "cloud-fog", "wind": "wind"}
const NIGHT_ICONS := {"clear": "moon"}
const STAY := {"clear": 0.85, "cloudy": 0.7, "rain": 0.62, "storm": 0.45, "snow": 0.7, "fog": 0.55, "wind": 0.6}
const NEIGHBOURS := {
	"clear": ["cloudy", "wind", "fog"],
	"cloudy": ["clear", "rain", "snow", "wind", "fog", "storm"],
	"rain": ["cloudy", "storm", "fog"],
	"storm": ["rain", "wind", "cloudy"],
	"snow": ["cloudy", "clear", "wind"],
	"fog": ["clear", "cloudy", "rain"],
	"wind": ["clear", "cloudy", "storm", "rain"],
}
const CLIMATES := ["temperate", "arctic", "desert", "tropical", "coastal", "mountain"]
const CLIMATE_LABELS := {"temperate": "Temperate", "arctic": "Arctic", "desert": "Desert", "tropical": "Tropical",
	"coastal": "Coastal", "mountain": "Mountain"}
## Per climate: day-length amplitude in hours (±) and per season: weights [clear, cloudy, rain, storm, snow, fog, wind],
## mean temperature °C, day-to-day spread °C, day/night swing °C.
const CLIMATE_DATA := {
	"temperate": {"daylen": 4.0, "seasons": {
		"winter": {"w": [3.0, 4.0, 2.0, 0.4, 2.5, 1.5, 1.5], "t": 2.0, "spread": 5.0, "swing": 5.0},
		"spring": {"w": [4.0, 3.5, 3.0, 0.7, 0.3, 1.2, 1.5], "t": 11.0, "spread": 5.0, "swing": 8.0},
		"summer": {"w": [6.0, 3.0, 2.0, 1.2, 0.0, 0.5, 1.0], "t": 21.0, "spread": 5.0, "swing": 10.0},
		"autumn": {"w": [3.0, 4.0, 3.0, 0.8, 0.3, 2.0, 2.0], "t": 11.0, "spread": 5.0, "swing": 7.0}}},
	"arctic": {"daylen": 9.0, "seasons": {
		"winter": {"w": [3.0, 3.0, 0.0, 0.4, 4.0, 1.0, 3.0], "t": -25.0, "spread": 8.0, "swing": 3.0},
		"spring": {"w": [3.0, 3.0, 0.3, 0.3, 3.0, 1.0, 2.5], "t": -10.0, "spread": 6.0, "swing": 6.0},
		"summer": {"w": [4.0, 4.0, 2.0, 0.3, 1.0, 2.0, 2.0], "t": 5.0, "spread": 4.0, "swing": 5.0},
		"autumn": {"w": [3.0, 4.0, 0.6, 0.4, 3.0, 1.5, 3.0], "t": -8.0, "spread": 6.0, "swing": 4.0}}},
	"desert": {"daylen": 2.5, "seasons": {
		"winter": {"w": [8.0, 2.0, 0.4, 0.2, 0.05, 0.3, 2.0], "t": 14.0, "spread": 5.0, "swing": 16.0},
		"spring": {"w": [8.0, 1.5, 0.2, 0.3, 0.0, 0.1, 2.5], "t": 25.0, "spread": 5.0, "swing": 17.0},
		"summer": {"w": [9.0, 1.0, 0.1, 0.4, 0.0, 0.0, 2.0], "t": 35.0, "spread": 4.0, "swing": 17.0},
		"autumn": {"w": [8.0, 1.5, 0.3, 0.3, 0.0, 0.1, 2.0], "t": 25.0, "spread": 5.0, "swing": 16.0}}},
	"tropical": {"daylen": 0.8, "seasons": {
		"winter": {"w": [6.0, 3.0, 1.5, 0.5, 0.0, 1.0, 1.0], "t": 26.0, "spread": 2.0, "swing": 8.0},
		"spring": {"w": [4.0, 4.0, 3.0, 1.5, 0.0, 1.0, 1.0], "t": 28.0, "spread": 2.0, "swing": 8.0},
		"summer": {"w": [2.0, 4.0, 5.0, 3.0, 0.0, 0.8, 1.0], "t": 28.0, "spread": 2.0, "swing": 6.0},
		"autumn": {"w": [3.0, 4.0, 4.0, 2.0, 0.0, 1.0, 1.0], "t": 27.0, "spread": 2.0, "swing": 7.0}}},
	"coastal": {"daylen": 3.5, "seasons": {
		"winter": {"w": [2.0, 4.0, 3.0, 1.5, 0.8, 2.0, 3.0], "t": 6.0, "spread": 4.0, "swing": 4.0},
		"spring": {"w": [3.0, 4.0, 3.0, 1.0, 0.1, 3.0, 2.5], "t": 11.0, "spread": 4.0, "swing": 5.0},
		"summer": {"w": [5.0, 3.0, 1.5, 1.0, 0.0, 2.0, 2.0], "t": 19.0, "spread": 3.0, "swing": 6.0},
		"autumn": {"w": [3.0, 4.0, 3.5, 1.5, 0.1, 2.5, 3.0], "t": 13.0, "spread": 4.0, "swing": 5.0}}},
	"mountain": {"daylen": 3.5, "seasons": {
		"winter": {"w": [3.0, 3.0, 0.5, 0.7, 4.0, 1.5, 3.0], "t": -6.0, "spread": 6.0, "swing": 7.0},
		"spring": {"w": [3.0, 3.0, 2.0, 1.0, 2.0, 2.0, 2.5], "t": 4.0, "spread": 6.0, "swing": 9.0},
		"summer": {"w": [5.0, 3.0, 2.5, 2.0, 0.3, 1.5, 2.0], "t": 13.0, "spread": 6.0, "swing": 11.0},
		"autumn": {"w": [3.0, 4.0, 2.0, 1.0, 2.0, 2.0, 3.0], "t": 3.0, "spread": 6.0, "swing": 8.0}}},
}
## Suggested ambience: library sound tags / name words per state (English, stable — the library is searched by them).
const SOUND_TAGS := {
	"clear": ["birds", "nature", "forest"],
	"cloudy": ["wind", "nature"],
	"rain": ["rain"],
	"storm": ["storm", "thunder", "rain", "wind"],
	"snow": ["wind", "snow", "winter"],
	"fog": ["fog", "mist", "wind"],
	"wind": ["wind", "gust"],
}
const NIGHT_SOUND_TAGS := {"clear": ["night", "crickets", "owl"], "cloudy": ["night", "wind"]}

# ================================================================ randomness

static func _mix(a: int) -> int:
	a = a & 0xFFFFFFFF
	a = ((a ^ (a >> 16)) * 0x45d9f3b) & 0xFFFFFFFF
	a = ((a ^ (a >> 16)) * 0x45d9f3b) & 0xFFFFFFFF
	return a ^ (a >> 16)


## Deterministic uniform float in [0, 1) for (seed, n, k).
static func rnd(seed: int, n: int, k: int) -> float:
	var h := _mix(_mix(_mix(seed) ^ (n & 0xFFFFFFFF)) ^ ((k * 0x9E3779B9) & 0xFFFFFFFF))
	h = _mix(h ^ ((n >> 32) & 0xFFFFFFFF))
	return float(h) / 4294967296.0

# ================================================================ climate

static func label(state: String) -> String:
	return I18n.t(str(LABELS.get(state, state)))


static func icon(state: String, night: bool = false) -> String:
	if night and NIGHT_ICONS.has(state):
		return NIGHT_ICONS[state]
	return ICONS.get(state, "cloud")


static func climate_label(climate: String) -> String:
	return I18n.t(str(CLIMATE_LABELS.get(climate, climate)))


static func season_data(climate: String, season: String) -> Dictionary:
	var c: Dictionary = CLIMATE_DATA.get(climate, CLIMATE_DATA["temperate"])
	return c["seasons"].get(season, c["seasons"]["spring"])


static func day_length_amplitude(climate: String) -> float:
	return float((CLIMATE_DATA.get(climate, CLIMATE_DATA["temperate"]) as Dictionary)["daylen"])


## Weights of the states for a step (season + hour of day: fog likes nights and mornings).
static func _weights(climate: String, season: String, hour: int) -> Array:
	var w: Array = (season_data(climate, season)["w"] as Array).duplicate()
	var fog_i := STATES.find("fog")
	if hour < 4 or hour >= 20 or (hour >= 4 and hour < 8):
		w[fog_i] = float(w[fog_i]) * 1.8
	elif hour >= 12 and hour < 18:
		w[fog_i] = float(w[fog_i]) * 0.5
	return w


static func _pick(states: Array, weights: Array, u: float) -> String:
	var total := 0.0
	for w in weights:
		total += maxf(0.0, float(w))
	if total <= 0.0:
		return "clear"
	var x := u * total
	for i in states.size():
		x -= maxf(0.0, float(weights[i]))
		if x < 0.0:
			return states[i]
	return states[states.size() - 1]

# ================================================================ chain

## ctx: {seed, climate, season_of_step: Callable(step) -> String,
##       overrides: {step(String) -> {state, intensity, start (abs minute the GM set it; default = step start)}}}
## Raw Markov state at step n (before temperature turns rain into snow).
static func raw_state(ctx: Dictionary, n: int) -> String:
	return str(chain(ctx, n)["state"])


## Latest GM override step <= n, or null. Sorted step list cached in ctx (overrides are sparse).
static func latest_override_step(ctx: Dictionary, n: int) -> Variant:
	var overrides: Dictionary = ctx.get("overrides", {})
	if overrides.is_empty():
		return null
	var steps: Array
	if ctx.has("_ov_steps") and int(ctx.get("_ov_n", -1)) == overrides.size():
		steps = ctx["_ov_steps"]
	else:
		steps = []
		for k: Variant in overrides:
			if str(k).is_valid_int():
				steps.append(int(str(k)))
		steps.sort()
		ctx["_ov_steps"] = steps
		ctx["_ov_n"] = overrides.size()
	var i := steps.bsearch(n, false)  # first index with steps[i] > n
	if i <= 0:
		return null
	return int(steps[i - 1])


## Absolute minute at which an override took effect (old files without "start": its step start).
static func override_start(ov: Dictionary, step: int) -> int:
	var s := int(Store.f(ov.get("start", step * STEP_MIN)))
	return clampi(s, step * STEP_MIN, step * STEP_MIN + STEP_MIN - 1)


## Last step held by an override set at `start` minute in step k: the state does not change before start + hold
## (minutes, default HOLD_MIN; hold < 0 = until the GM changes it — HOLD_FOREVER).
static func hold_end_step(k: int, start: int, hold: int = HOLD_MIN) -> int:
	if hold < 0:
		return HOLD_FOREVER
	return maxi(k, step_of(start + maxi(HOLD_MIN, hold) - 1))


## Hold of an override in minutes (calgap: {hold} = 240 default, 1440 = a day, -1 = until changed).
static func override_hold(ov: Dictionary) -> int:
	var h := int(Store.f(ov.get("hold", HOLD_MIN)))
	return -1 if h < 0 else maxi(HOLD_MIN, h)


## Markov chain at step n with its origin:
## {state, override_step (int, -1 = none — use has_override), has_override, forced}.
## has_override: the chain since the latest front was started by a GM override (it still "drives" the weather).
## forced: … and the state has not changed since that override (the GM's precipitation type and intensity apply).
## A GM override holds its state for at least HOLD_MIN minutes from the moment it was set (whole steps), natural
## fronts inside that hold are ignored.
static func chain(ctx: Dictionary, n: int) -> Dictionary:
	var seed := int(ctx.get("seed", 0))
	var overrides: Dictionary = ctx.get("overrides", {})
	var k: Variant = latest_override_step(ctx, n)
	var hold_end := -2147483648
	if k != null:
		var ovk: Dictionary = overrides[str(k)]
		hold_end = hold_end_step(int(k), override_start(ovk, int(k)), override_hold(ovk))
	var start := n
	var state := ""
	var from_override := false
	# scan back to the latest front / override (bounded by the forced front every FORCE_EVERY steps)
	while true:
		if k != null and start == int(k):
			state = str((overrides[str(k)] as Dictionary).get("state", "clear"))
			from_override = true
			break
		var held := k != null and start > int(k) and start <= hold_end
		if held:
			start = int(k)  # inside the hold nothing new starts: jump straight to the override
			continue
		if not held and (rnd(seed, start, 0) < REGEN or posmod(start, FORCE_EVERY) == 0):
			state = _pick(STATES, _weights(_climate(ctx, start), _season(ctx, start), _hour(start)), rnd(seed, start, 1))
			break
		start -= 1
	var forced := from_override
	var first := start + 1
	if from_override and hold_end >= first:
		first = mini(n + 1, hold_end + 1) if hold_end < HOLD_FOREVER else n + 1  # held steps keep the state
	for i in range(first, n + 1):
		var next := _step(ctx, seed, i, state)
		if next != state:
			forced = false
		state = next
	return {"state": state, "has_override": from_override, "override_step": int(k) if from_override else -1, "forced": forced}


## chain() for the absolute minute t: a GM override set later in t's own step does not apply to the minutes before
## it was set (the weather the party already had stays as it was).
static func chain_at(ctx: Dictionary, t: int) -> Dictionary:
	var n := step_of(t)
	var k: Variant = latest_override_step(ctx, n)
	if k != null and int(k) == n:
		var ovs: Dictionary = ctx.get("overrides", {})
		var ov: Variant = ovs.get(str(n))
		if ov is Dictionary and t < override_start(ov, n):
			var o2 := ovs.duplicate()
			o2.erase(str(n))
			var c2 := ctx.duplicate()
			c2["overrides"] = o2
			c2.erase("_ov_steps")
			c2.erase("_ov_n")
			return chain(c2, n)
	return chain(ctx, n)


static func _step(ctx: Dictionary, seed: int, i: int, prev: String) -> String:
	if rnd(seed, i, 2) < float(STAY.get(prev, 0.6)):
		return prev
	var w := _weights(_climate(ctx, i), _season(ctx, i), _hour(i))
	var nb: Array = NEIGHBOURS.get(prev, STATES)
	var nw: Array = []
	for s: String in nb:
		nw.append(w[STATES.find(s)])
	var total := 0.0
	for x in nw:
		total += float(x)
	if total <= 0.0:
		return _pick(STATES, w, rnd(seed, i, 3))
	return _pick(nb, nw, rnd(seed, i, 3))


static func _season(ctx: Dictionary, step: int) -> String:
	var f: Callable = ctx.get("season_of_step", Callable())
	return str(f.call(step)) if f.is_valid() else "spring"


## The climate of the zone (CampaignCalendar.moved) that holds at a minute.
static func climate_in(zones: Variant, t: int, fallback: String) -> String:
	if zones is Array:
		for i in range((zones as Array).size() - 1, -1, -1):
			if int(Store.f(zones[i].get("t"))) <= t:
				var c := str(zones[i].get("climate", ""))
				return c if CLIMATES.has(c) else fallback
	return fallback


static func _climate(ctx: Dictionary, step: int) -> String:
	return climate_in(ctx.get("zones"), step * STEP_MIN + STEP_MIN - 1, str(ctx["climate"]))


static func _hour(step: int) -> int:
	return posmod(step * STEP_MIN, 1440) / 60


static func step_of(t: int) -> int:
	return floori(float(t) / float(STEP_MIN))

# ================================================================ full weather at a minute

## Smooth day-to-day temperature noise in [-1, 1] (value noise over days).
static func _day_noise(seed: int, day_f: float) -> float:
	var d0 := floori(day_f)
	var f := day_f - float(d0)
	f = f * f * (3.0 - 2.0 * f)
	var a := rnd(seed ^ 0x5bd1e995, d0, 7) * 2.0 - 1.0
	var b := rnd(seed ^ 0x5bd1e995, d0 + 1, 7) * 2.0 - 1.0
	return lerpf(a, b, f)


## Complete weather at absolute minute t.
static func at(ctx: Dictionary, t: int) -> Dictionary:
	var seed := int(ctx.get("seed", 0))
	var climate := climate_in(ctx.get("zones"), t, str(ctx.get("climate", "temperate")))
	var n := step_of(t)
	var season := _season(ctx, n)
	var sd := season_data(climate, season)
	var ch := chain_at(ctx, t)
	var state := str(ch["state"])
	var hour_f := float(posmod(t, 1440)) / 60.0
	var swing := float(sd["swing"])
	match state:
		"clear":
			swing *= 1.2
		"cloudy", "fog":
			swing *= 0.6
		"rain", "storm", "snow":
			swing *= 0.4
	var temp := float(sd["t"]) + _day_noise(seed, float(t) / 1440.0) * float(sd["spread"]) + swing * 0.5 * sin(TAU * (hour_f - 9.0) / 24.0)
	match state:
		"rain":
			temp -= 2.0
		"storm":
			temp -= 3.0
		"fog":
			temp -= 1.0
	var forced := bool(ch["forced"])
	var override: Dictionary = {}
	if forced:
		override = (ctx.get("overrides", {}) as Dictionary).get(str(ch["override_step"]), {})
	# precipitation type follows the temperature (while the GM's state lasts it keeps its type, the temperature
	# adapts instead)
	if not forced and state == "rain" and temp <= -1.0:
		state = "snow"
	elif not forced and state == "snow" and temp >= 3.0:
		state = "rain"
	if state == "snow":
		temp = minf(temp, 0.5 if forced else 1.0)
	elif forced and state in ["rain", "storm"]:      # a cold storm would be a blizzard, not what the GM chose
		temp = maxf(temp, 1.0)
	var variant := str(override.get("variant", ""))
	match variant:
		"heat":
			temp = maxf(temp, 30.0)
		"blizzard":
			temp = minf(temp, -8.0)
		"sandstorm":
			temp = maxf(temp, 22.0)
	var u := rnd(seed, n, 4)
	var intensity := 0.0
	match state:
		"clear":
			intensity = 0.0
		"storm":
			intensity = 0.75 + 0.25 * u
		_:
			intensity = 0.3 + 0.7 * u
	if forced and override.has("intensity"):
		intensity = clampf(Store.f(override["intensity"], intensity), 0.0, 1.0)
	var wind := 0.1 + 0.35 * rnd(seed, n, 5)
	match state:
		"wind":
			wind = 0.55 + 0.4 * intensity
		"storm":
			wind = 0.7 + 0.3 * intensity
		"fog":
			wind = 0.05
		"rain", "snow":
			wind = 0.2 + 0.4 * rnd(seed, n, 5)
	var out := {"state": state, "intensity": snappedf(intensity, 0.01), "temp": snappedf(temp, 0.1), "wind": snappedf(clampf(wind, 0.0, 1.0), 0.01),
		"step": n, "season": season, "climate": climate,
		"override": str(ch["override_step"]) if bool(ch["has_override"]) else "", "forced": forced}
	if not variant.is_empty():
		out["variant"] = variant
	return out

# ================================================================ mappings

## Library sound tags / words that fit the weather (for ambience suggestions).
static func sound_tags(weather: Dictionary, night: bool = false) -> Array:
	var s := str(weather.get("state", "clear"))
	if night and NIGHT_SOUND_TAGS.has(s):
		return (NIGHT_SOUND_TAGS[s] as Array).duplicate()
	return (SOUND_TAGS.get(s, []) as Array).duplicate()


## TV effect ids for the weather: subset of ["rain", "snow", "fog", "lightning", "wind", "clouds"].
static func fx_ids(weather: Dictionary) -> Array:
	var out: Array = []
	var fx := fx_state(weather)
	for k in ["rain", "snow", "fog", "clouds", "wind"]:
		if float(fx[k]) > 0.0:
			out.append(k)
	if bool(fx["lightning"]):
		out.append("lightning")
	return out


## Effect strengths for WeatherFx.set_effects() / PlayFx-compatible keys (rain, snow, fog 0..1, lightning bool;
## PlayFx ignores the extra "clouds" and "wind").
static func fx_state(weather: Dictionary) -> Dictionary:
	var s := str(weather.get("state", "clear"))
	var i := Store.f(weather.get("intensity", 0.0))
	var w := Store.f(weather.get("wind", 0.0))
	var fx := {"rain": 0.0, "snow": 0.0, "fog": 0.0, "embers": 0.0, "clouds": 0.0, "wind": 0.0, "lightning": false}
	match s:
		"cloudy":
			fx["clouds"] = 0.4 + 0.5 * i
		"rain":
			fx["rain"] = 0.35 + 0.6 * i
			fx["clouds"] = 0.6
		"storm":
			fx["rain"] = 0.8 + 0.2 * i
			fx["clouds"] = 0.9
			fx["lightning"] = true
			if Store.f(weather.get("temp", 10.0)) <= -1.0:
				fx["rain"] = 0.0
				fx["snow"] = 1.0
		"snow":
			fx["snow"] = 0.35 + 0.6 * i
			fx["clouds"] = 0.5
		"fog":
			fx["fog"] = 0.45 + 0.55 * i
		"wind":
			fx["clouds"] = 0.3
	if w >= 0.45:
		fx["wind"] = clampf((w - 0.3) / 0.7, 0.0, 1.0)
	for k in ["rain", "snow", "fog", "clouds", "wind"]:
		fx[k] = snappedf(float(fx[k]), 0.01)
	return fx


## Light dimming factor of the weather (1 = none).
static func light_factor(weather: Dictionary) -> float:
	var i := Store.f(weather.get("intensity", 0.0))
	match str(weather.get("state", "clear")):
		"cloudy":
			return 1.0 - 0.12 * i
		"rain", "snow":
			return 0.85 - 0.08 * i
		"storm":
			return 0.7
		"fog":
			return 0.85
	return 1.0


static func wind_label(w: float) -> String:
	if w < 0.2:
		return I18n.t("Calm")
	if w < 0.45:
		return I18n.t("Breeze")
	if w < 0.75:
		return I18n.t("Strong wind")
	return I18n.t("Gale")


## "12 °C" or "54 °F".
static func temp_text(celsius: float, unit: String = "C") -> String:
	if unit == "F":
		return "%d °F" % int(round(celsius * 9.0 / 5.0 + 32.0))
	return "%d °C" % int(round(celsius))
