class_name WeatherKinds
extends RefCounted
## Weather kinds of the map weather: channels, presets, ranges, and the pure mapping from the campaign calendar.
##
## A kind is a set of channel values 0..1 plus "wind" in km/h. The calendar keeps its seven states
## (CalendarWeather.STATES); heat, hail, blizzard and sandstorm are a `variant` of one of them.
## Labels are English, translated at display (label()). Everything here is static and free of side effects.

const KEYS: Array[String] = ["sun", "rays", "cloud", "rain", "snow", "hail", "mist", "dust", "hot", "sand", "storm", "glow"]
const WIND := "wind"
const DEFAULT_KIND := "sun"
## UI order.
const KINDS: Array[String] = ["sun", "clouds", "rain", "thunderstorm", "hail", "snow", "fog", "heat", "blizzard", "sandstorm"]
## Values in the order of KEYS, wind last.
const PRESETS := {
	"sun": [1.0, 0.72, 0.40, 0.0, 0.0, 0.0, 0.04, 0.47, 0.0, 0.0, 0.0, 0.0, 12.0],
	"clouds": [0.65, 0.71, 0.72, 0.0, 0.0, 0.0, 0.17, 0.13, 0.0, 0.0, 0.0, 0.0, 25.0],
	"rain": [0.09, 0.02, 0.84, 0.83, 0.0, 0.0, 0.20, 0.0, 0.0, 0.0, 0.0, 0.0, 27.0],
	"thunderstorm": [0.0, 0.0, 1.0, 0.96, 0.0, 0.0, 0.24, 0.0, 0.0, 0.0, 0.95, 0.76, 51.0],
	"hail": [0.07, 0.07, 0.87, 0.28, 0.0, 1.0, 0.12, 0.0, 0.0, 0.0, 0.25, 0.25, 38.0],
	"snow": [0.21, 0.1, 0.56, 0.0, 0.94, 0.0, 0.26, 0.0, 0.0, 0.0, 0.0, 0.0, 17.0],
	"fog": [0.1, 0.19, 0.53, 0.0, 0.0, 0.0, 0.97, 0.1, 0.0, 0.0, 0.0, 0.0, 6.0],
	"heat": [1.0, 0.47, 0.05, 0.0, 0.0, 0.0, 0.05, 0.42, 1.0, 0.13, 0.0, 0.0, 9.0],
	"blizzard": [0.045, 0.0, 0.93, 0.0, 1.0, 0.0, 0.31, 0.0, 0.0, 0.0, 0.0, 0.0, 100.0],
	"sandstorm": [0.31, 0.08, 0.54, 0.0, 0.0, 0.0, 0.32, 1.0, 0.21, 1.0, 0.0, 0.0, 77.0],
}
## °C the automatic temperature moves to.
const TEMPS := {"sun": 8.0, "clouds": 4.0, "rain": 5.0, "thunderstorm": 7.0, "hail": 1.0, "snow": -4.0, "fog": 2.0,
	"heat": 32.0, "blizzard": -12.0, "sandstorm": 27.0}
const LABELS := {"sun": "Sun##weather", "clouds": "Clouds##weather", "rain": "Rain##weather", "thunderstorm": "Thunderstorm##weather",
	"hail": "Hail##weather", "snow": "Snow##weather", "fog": "Drifting mist##weather", "heat": "Heat##weather",
	"blizzard": "Blizzard##weather", "sandstorm": "Sandstorm##weather"}
## Icons that exist today; hail, blizzard, heat and sandstorm should get their own.
const ICONS := {"sun": "sun", "clouds": "cloud", "rain": "cloud-rain", "thunderstorm": "cloud-lightning", "hail": "cloud-hail",
	"snow": "snowflake", "fog": "cloud-fog", "heat": "thermometer-sun", "blizzard": "cloud-snow", "sandstorm": "wind"}
## Order of the automatic fronts.
const SEQUENCE: Array[String] = ["rain", "thunderstorm", "snow", "blizzard", "fog", "sun"]

## Slider ranges: [min, max, step, default]. Lengths are weather pixels, CELL of them per grid cell.
const CELL := 60.0
const RANGES := {
	"power": [0.0, 1.4, 0.01, 1.0],
	"wind": [0.0, 100.0, 1.0, 12.0],
	"cloud": [0.0, 1.0, 0.01, 0.4],
	"direction": [0.0, 360.0, 45.0, 20.0],
	"hour": [0.0, 23.75, 0.25, 14.0],
	"temperature": [-24.0, 38.0, 1.0, -4.0],
	"pack": [0.0, 1.0, 0.01, 0.0],
	"snow_depth": [0.0, 1.0, 0.01, 0.4],
	"wetness": [0.0, 1.0, 0.01, 0.0],
	"mist_radius": [65.0, 415.0, 5.0, 174.0],
	"mist_density": [0.0, 1.0, 0.01, 0.79],
	"front_seconds": [2.0, 60.0, 1.0, 9.0],
	"front_hold": [5.0, 3600.0, 5.0, 10.0],
	"cloud_speed": [0.0, 3.0, 0.05, 1.0],
	"cloud_change": [0.0, 3.0, 0.05, 1.0],
	"cloud_scale": [0.45, 2.0, 0.05, 1.0],
	"cloud_opacity": [0.0, 1.0, 0.01, 0.0],         # the clouds themselves: only their shadows unless the GM wants them
	"shadow_strength": [0.0, 1.0, 0.01, 0.78],
	"shaft_frequency": [0.0, 1.0, 0.01, 0.36],
	"window_light": [0.0, 1.0, 0.01, 0.8],
	"volume": [0.0, 1.0, 0.01, 0.65],
}
## Stored temperatures may leave the slider: an arctic winter goes below -24 °C.
const TEMP_MIN := -60.0
const TEMP_MAX := 60.0

## Calendar state and variant <-> kind. The calendar state "wind" has no kind of its own: clouds with strong wind.
const TO_CALENDAR := {"sun": ["clear", ""], "clouds": ["cloudy", ""], "rain": ["rain", ""], "thunderstorm": ["storm", ""],
	"hail": ["storm", "hail"], "snow": ["snow", ""], "fog": ["fog", ""], "heat": ["clear", "heat"],
	"blizzard": ["snow", "blizzard"], "sandstorm": ["wind", "sandstorm"]}
const FROM_STATE := {"clear": "sun", "cloudy": "clouds", "rain": "rain", "storm": "thunderstorm", "snow": "snow", "fog": "fog", "wind": "clouds"}
## Calm neighbour a weak form of the kind is mixed with.
const MILD := {"sun": "sun", "clouds": "sun", "rain": "clouds", "thunderstorm": "clouds", "hail": "clouds", "snow": "clouds",
	"fog": "clouds", "heat": "sun", "blizzard": "snow", "sandstorm": "sun"}
## Kinds of the tech demo, for its save files.
const DEMO_NAMES := {"Sonne": "sun", "Wolken": "clouds", "Regen": "rain", "Gewitter": "thunderstorm", "Hagel": "hail",
	"Schnee": "snow", "Nebel": "fog", "Hitze": "heat", "Schneesturm": "blizzard", "Sandsturm": "sandstorm"}


static func label(kind: String) -> String:
	return I18n.t(str(LABELS.get(kind, kind)))


static func icon(kind: String) -> String:
	return str(ICONS.get(kind, "cloud"))


## {channel: value, …, wind: km/h} of a kind.
static func preset(kind: String) -> Dictionary:
	var row: Array = PRESETS.get(kind, PRESETS[DEFAULT_KIND])
	var out := {}
	for i in KEYS.size():
		out[KEYS[i]] = float(row[i])
	out[WIND] = float(row[KEYS.size()])
	return out


static func channel_max(key: String) -> float:
	return 100.0 if key == WIND else 1.0


static func range_default(key: String) -> float:
	return float(RANGES[key][3])


## Value clamped to its slider range; anything that is no finite number gives `fallback` (default: the range's).
static func in_range(key: String, v: Variant, fallback: float = NAN) -> float:
	var r: Array = RANGES[key]
	return num(v, float(r[3]) if is_nan(fallback) else fallback, float(r[0]), float(r[1]))


## Finite number out of untrusted data.
static func num(v: Variant, fallback: float, lo: float, hi: float) -> float:
	var x := Store.f(v, fallback)
	return clampf(x if is_finite(x) else fallback, lo, hi)


## Complete channel set out of untrusted data; missing or broken values come from `base`.
static func channels(data: Variant, base: Dictionary) -> Dictionary:
	var out := base.duplicate()
	if data is Dictionary:
		for k: String in out:
			out[k] = num((data as Dictionary).get(k), float(out[k]), 0.0, channel_max(k))
	return out


static func mix(a: Dictionary, b: Dictionary, x: float) -> Dictionary:
	var out := {}
	for k: String in b:
		out[k] = lerpf(float(a.get(k, 0.0)), float(b[k]), x)
	return out

# ================================================================ calendar

static func kind_of(state: String, variant: String = "") -> String:
	for kind: String in KINDS:
		var pair: Array = TO_CALENDAR[kind]
		if pair[0] == state and pair[1] == variant and (variant != "" or state != "wind"):
			return kind
	return str(FROM_STATE.get(state, DEFAULT_KIND))


## The kind a calendar weather is shown as, with one name everywhere: a storm in the cold is a blizzard with lightning.
static func shown_kind(weather: Dictionary) -> String:
	var kind := kind_of(str(weather.get("state", "clear")), str(weather.get("variant", "")))
	return "blizzard" if kind == "thunderstorm" and num(weather.get("temp"), 10.0, TEMP_MIN, TEMP_MAX) <= -1.0 else kind


## Calendar wind 0..1 to km/h. Curved: a calendar storm (0.93-1) is about 50 km/h; only the storm variants go higher.
static func wind_kmh(w: float, kind: String = "") -> float:
	var x := clampf(w, 0.0, 1.0)
	match kind:
		"blizzard":
			return lerpf(70.0, 100.0, x)
		"sandstorm":
			return lerpf(60.0, 85.0, x)
	return 5.0 + 47.0 * pow(x, 1.5)


## Map weather for a calendar weather ({state, intensity, temp, wind} of CalendarWeather.at, optional variant):
## {kind, channels, temperature}. The intensity is worked into the channels, so WeatherClock.power stays free as the
## GM's live multiplier. A storm in the cold is a blizzard with lightning, as in CalendarWeather.fx_state().
static func from_calendar(weather: Dictionary) -> Dictionary:
	var state := str(weather.get("state", "clear"))
	var variant := str(weather.get("variant", ""))
	var plain := kind_of(state, variant)
	var kind := shown_kind(weather)
	var i := num(weather.get("intensity"), 0.0, 0.0, 1.0)
	var temp := num(weather.get("temp"), float(TEMPS[kind]), TEMP_MIN, TEMP_MAX)
	var cold_storm := plain != kind
	var ch := mix(preset(MILD[kind]), preset(kind), 0.45 + 0.55 * i)
	if cold_storm:
		ch["storm"] = 0.95
		ch["glow"] = 0.76
	ch[WIND] = wind_kmh(num(weather.get("wind"), 0.2, 0.0, 1.0), kind)
	return {"kind": kind, "channels": ch, "temperature": temp}


## Wind direction (degrees, clockwise from east) of a calendar step: slow drift around the world's main wind.
static func wind_direction(seed: int, step: int) -> float:
	var base := CalendarWeather.rnd(seed, 0, 21) * 360.0
	var s := float(step) / 6.0
	var n := floori(s)
	var f := smoothstep(0.0, 1.0, s - float(n))
	var turn := lerpf(CalendarWeather.rnd(seed, n, 22), CalendarWeather.rnd(seed, n + 1, 22), f) * 2.0 - 1.0
	return fposmod(base + turn * 110.0, 360.0)


## Hour of the effect's sun (rises at 6, highest at 12, sets at 18) for a minute of day and CalendarSun.day().
static func sun_hour(minute: float, day: Dictionary) -> float:
	var noon := num(day.get("noon"), 720.0, 0.0, 1440.0)
	var d := wrapf(minute - noon, -720.0, 720.0)
	var x := absf(d)
	var side := -1.0 if d < 0.0 else 1.0
	match str(day.get("polar", "")):
		"day":
			return 12.0 + d / 720.0 * 5.5
		"night":
			return fposmod(12.0 + side * (6.0 + x / 120.0), 24.0)
	var half := clampf(fposmod(num(day.get("sunset"), 1080.0, -1.0, 1440.0) - noon, 1440.0), 1.0, 719.0)
	var h := 6.0 * x / half if x <= half else 6.0 + 6.0 * (x - half) / (720.0 - half)
	return fposmod(12.0 + side * h, 24.0)


## The calendar weather between two absolute minutes as segments for WeatherClock.advance_hours().
##   weather_at(minute) -> calendar weather · hour_at(minute) -> sun hour (optional: clock time)
## Only the last MAX_DAYS count: snow, ice and water have forgotten everything before.
const MAX_DAYS := 30
static func calendar_segments(weather_at: Callable, from_min: int, to_min: int, seed: int = 0, hour_at: Callable = Callable()) -> Array:
	var out: Array = []
	var t := maxi(from_min, to_min - MAX_DAYS * 1440)
	while t < to_min:
		var step := CalendarWeather.step_of(t)
		var end := mini(to_min, (step + 1) * CalendarWeather.STEP_MIN)
		var seg := from_calendar(weather_at.call(t))
		seg["hours"] = float(end - t) / 60.0
		seg["direction"] = wind_direction(seed, step)
		seg["hour"] = float(hour_at.call(t)) if hour_at.is_valid() else float(posmod(t, 1440)) / 60.0
		out.append(seg)
		t = end
	return out


## Nearest kind for the old effect sliders of a scene (rain, snow, fog 0..1, lightning): {kind, power} or {}.
static func from_fx(fx: Dictionary) -> Dictionary:
	var best := ""
	var v := 0.0
	for k: String in ["rain", "snow", "fog"]:
		var x := num(fx.get(k), 0.0, 0.0, 1.0)
		if x > v:
			best = k
			v = x
	var lightning: Variant = fx.get("lightning", false)
	if lightning is bool and lightning:
		return {"kind": "thunderstorm", "power": maxf(0.4, v)}
	return {} if best == "" else {"kind": best, "power": maxf(0.2, v)}


## A kind as the old screen effects, for scenes without a map: {rain, snow, fog, lightning}.
const SCREEN := {"rain": {"rain": 0.8}, "thunderstorm": {"rain": 1.0, "lightning": true}, "hail": {"rain": 0.6}, "snow": {"snow": 0.8},
	"fog": {"fog": 0.9}, "blizzard": {"snow": 1.0, "fog": 0.4}, "sandstorm": {"fog": 0.6}}
static func screen_fx(kind: String, power: float = 1.0) -> Dictionary:
	var fx: Dictionary = SCREEN.get(kind, {})
	var out := {"lightning": bool(fx.get("lightning", false))}
	for k: String in ["rain", "snow", "fog"]:
		out[k] = clampf(float(fx.get(k, 0.0)) * power, 0.0, 1.0)
	return out
