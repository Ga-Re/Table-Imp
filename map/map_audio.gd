class_name MapAudio
extends RefCounted
## Audio buses of the map engine (wave 5 mixer contract, docs/ARCHITECTURE.md §6f):
##   "Map"        -> Master  all map emitters (positional sounds, composite sounds, one-shots,
##                           video map audio). Owned by the session mixer (play/AudioBuses); if it
##                           does not exist yet, ensure_buses() creates it with a send to Master,
##                           which sounds exactly like playing on Master until the mixer adopts it.
##   "MapMuffled" -> Map     low-pass filtered: sounds heard through walls.
## Volume / mute of the Map bus belong to the mixer strip; set_volume() / set_muted() below are
## kept for callers without a mixer and act on the same bus.

const BUS := &"Map"
const BUS_MUFFLED := &"MapMuffled"
const MASTER := &"Master"

static var _volume := 1.0
static var _muted := false


## Bus the emitters play on: "Map" if it exists, else "Master".
static func output_bus() -> StringName:
	return BUS if AudioServer.get_bus_index(BUS) >= 0 else MASTER


static func ensure_buses() -> void:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, BUS)
		AudioServer.set_bus_send(i, MASTER)
		_apply()
	var j := AudioServer.get_bus_index(BUS_MUFFLED)
	if j < 0:
		AudioServer.add_bus()
		j = AudioServer.bus_count - 1
		AudioServer.set_bus_name(j, BUS_MUFFLED)
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 650.0
		lp.resonance = 0.6
		AudioServer.add_bus_effect(j, lp)
	if AudioServer.get_bus_send(j) != output_bus():
		AudioServer.set_bus_send(j, output_bus())


## Global map volume 0..1 (acts on the Map bus, i.e. the same as the mixer's Map strip).
static func set_volume(v: float) -> void:
	_volume = clampf(v, 0.0, 1.0)
	_apply()


static func get_volume() -> float:
	return _volume


static func set_muted(on: bool) -> void:
	_muted = on
	_apply()


static func is_muted() -> bool:
	return _muted


static func _apply() -> void:
	var i := AudioServer.get_bus_index(BUS)
	if i < 0:
		return
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(_volume, 0.0001)))
	AudioServer.set_bus_mute(i, _muted or _volume <= 0.0001)
