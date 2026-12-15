class_name AudioBuses
extends RefCounted
## Mixer buses of the live session, created in code (idempotent, headless-safe):
##
##   Master  <-  Music      (playlist deck, crossfade)
##           <-  Ambience   (any number of simultaneous ambience layers)
##           <-  Effects    (soundboard one-shots and loops)
##           <-  Map        (positional map emitters, played by map/ — see map_bus())
##
## Volumes are linear 0..1 (converted to dB here); mute is a separate flag so the slider keeps its value.

const MASTER := &"Master"
const MUSIC := &"Music"
const AMBIENCE := &"Ambience"
const EFFECTS := &"Effects"
const MAP := &"Map"
## [bus, English label, icon] in mixer order (labels are translated at display).
const STRIPS: Array = [
	[MUSIC, "Music", "music"],
	[AMBIENCE, "Ambience", "audio-lines"],
	[EFFECTS, "Effects", "zap"],
	[MAP, "Map", "map"],
	[MASTER, "Master", "volume-2"],
]
const DEFAULT_VOLUME := 0.8


## Create the mixer buses if missing (all send to Master).
static func ensure() -> void:
	for b: StringName in [MUSIC, AMBIENCE, EFFECTS, MAP]:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, MASTER)


## Bus the map engine plays its emitters on. The wave-5 contract is "Map"; an older map engine that still
## uses its own bus name (MapAudio.BUS) is followed so the Map strip always controls the real emitters,
## unless that name is one of the mixer's own buses (then the dedicated "Map" bus is used).
static func map_bus() -> StringName:
	var b := StringName(str(MapAudio.BUS))
	if b in [MASTER, MUSIC, AMBIENCE, EFFECTS]:
		return MAP
	return b


## Real bus behind a strip key (the Map strip follows map_bus()).
static func resolve(bus: StringName) -> StringName:
	return map_bus() if bus == MAP else bus


static func label(bus: StringName) -> String:
	for s: Array in STRIPS:
		if s[0] == bus:
			return I18n.t(str(s[1]))
	return str(bus)


static func icon_name(bus: StringName) -> String:
	for s: Array in STRIPS:
		if s[0] == bus:
			return str(s[2])
	return "volume-2"


## Apply a linear volume + mute flag to a bus (no-op if the bus does not exist yet).
static func apply(bus: StringName, volume: float, muted: bool) -> void:
	var i := AudioServer.get_bus_index(resolve(bus))
	if i < 0:
		return
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(clampf(volume, 0.0, 1.0), 0.0001)))
	AudioServer.set_bus_mute(i, muted or volume <= 0.0001)


## Current output level of a bus, 0..1 (max of both channels; 0 when silent or missing). Cheap.
static func peak(bus: StringName) -> float:
	var i := AudioServer.get_bus_index(resolve(bus))
	if i < 0 or AudioServer.get_bus_channels(i) < 1:
		return 0.0
	var db := maxf(AudioServer.get_bus_peak_volume_left_db(i, 0), AudioServer.get_bus_peak_volume_right_db(i, 0))
	if db <= -60.0:
		return 0.0
	return clampf(db_to_linear(db), 0.0, 1.0)


## Linear gain -> dB for players (0 maps to -80 dB).
static func gain_db(v: float) -> float:
	return linear_to_db(maxf(v, 0.0001))
