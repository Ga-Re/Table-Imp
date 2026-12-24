class_name WeatherStart
extends RefCounted
## The weather a scene starts with (scene.json "weather", set in the scene editor) and the ways a trigger changes it.
## Static and without side effects. Play reads it at the first start and after "Reset scene" only (PlayWeather._start_new).
##
##   {}                      automatic: a prepared map under the open sky follows the calendar, everything else has no weather
##   {source: "off"}
##   {source: "calendar", …VALUES}
##   {source: "scene", kind, …VALUES}    only this scene
## A value that is missing is automatic (power: 100 %). With a source also
##   mists  = [{level, pos: [x, y] map px, radius in cells, style}]   mist at single places
##   closed = [opening ids]                                          openings that are shut, all others are open

const SOURCES: Array[String] = ["auto", "calendar", "scene", "off"]
## Keys and ranges as in WeatherKinds.RANGES.
const VALUES: Array[String] = ["power", "wind", "direction", "hour", "temperature", "pack", "wetness", "cloud"]
const DEFAULT_KIND := "rain"

## How a trigger brings its weather.
const WAYS: Array[String] = ["now", "slow", "front"]
const WAY_LABELS := {"now": "at once##weather", "slow": "slowly##weather", "front": "as a front##weather"}
const SLOW_SECONDS := 20.0


static func source_of(data: Variant) -> String:
	var s := str((data as Dictionary).get("source", "")) if data is Dictionary else ""
	return s if SOURCES.has(s) else "auto"


## Usable start weather out of untrusted data; {} = automatic.
static func clean(data: Variant) -> Dictionary:
	var s := source_of(data)
	if s == "auto":
		return {}
	var d: Dictionary = data
	var out := {"source": s}
	if s == "off":
		return out
	if s == "scene":
		var k := str(d.get("kind", ""))
		out["kind"] = k if WeatherKinds.PRESETS.has(k) else DEFAULT_KIND
	for key in VALUES:
		if d.get(key) is float or d.get(key) is int:
			out[key] = WeatherKinds.in_range(key, d[key])
	var mists := _mists(d.get("mists"))
	if not mists.is_empty():
		out["mists"] = mists
	var closed: Array = []
	if d.get("closed") is Array:
		for id: Variant in d["closed"]:
			if id is String and (id as String).contains(":") and not closed.has(id):
				closed.append(id)
	if not closed.is_empty():
		out["closed"] = closed
	return out


static func _mists(data: Variant) -> Array:
	var out: Array = []
	var per_level := {}
	for m: Variant in data if data is Array else []:
		if not m is Dictionary or not m.get("pos") is Array or (m["pos"] as Array).size() != 2:
			continue
		var pos := Store.v2(m["pos"])
		var level := str(m.get("level", ""))
		var n := int(per_level.get(level, 0))
		if not pos.is_finite() or n >= WeatherClimate.MAX_SOURCES:
			continue
		per_level[level] = n + 1
		var style := str(m.get("style", ""))
		out.append({"level": level, "pos": [pos.x, pos.y], "style": style if WeatherClimate.MIST_STYLES.has(style) else WeatherClimate.MIST_STYLES[0],
			"radius": WeatherKinds.in_range("mist_radius", WeatherKinds.num(m.get("radius"), 2.9, 0.0, 1000.0) * WeatherKinds.CELL) / WeatherKinds.CELL})
	return out


## In a few words: "Automatic", "Rain", "Follows the calendar" …
static func text(data: Variant) -> String:
	match source_of(data):
		"off": return I18n.t("No weather##map")
		"calendar": return I18n.t("Follows the calendar")
		"scene": return WeatherKinds.label(str(clean(data)["kind"]))
	return I18n.t("Automatic##weather")


static func way_label(way: String) -> String:
	return I18n.t(str(WAY_LABELS.get(way, WAY_LABELS["now"])))
