class_name AudioMapSound
extends AudioLayer
## One background sound of the MAP (wave 7, Model.map_sound_entry()): plays while the map is shown in Play,
## on the mixer's "Map" bus (AudioBuses.map_bus()), with the entry's own fade in / out, loop or play-once, and the
## random-interval mode of AudioLayer. `doc` is the map document's entry (read only here); the GM's live mixer
## state (volume, mute) is kept separately in `live` and persisted in the play state file, so the library map is
## never written from Play.

## {volume: float (0..1, replaces the map's value while set), muted: bool}
var live: Dictionary = {}


func _init(entry: Dictionary = {}) -> void:
	super._init(entry)
	_player.bus = AudioBuses.map_bus()


func entry_id() -> String:
	return str(doc.get("id", ""))


## Volume of the map entry (what the editor set).
func base_volume() -> float:
	return clampf(Store.f(doc.get("volume", 0.8), 0.8), 0.0, 1.0)


## Effective volume: the live mixer value if the GM moved it, else the map's; 0 while muted.
func volume() -> float:
	if bool(live.get("muted", false)):
		return 0.0
	return clampf(Store.f(live.get("volume", base_volume()), base_volume()), 0.0, 1.0)


## Volume shown on the mixer slider (ignores mute).
func mixer_volume() -> float:
	return clampf(Store.f(live.get("volume", base_volume()), base_volume()), 0.0, 1.0)


func is_muted() -> bool:
	return bool(live.get("muted", false))


func is_loop() -> bool:
	return bool(doc.get("loop", true))


func fade_in() -> float:
	return clampf(Store.f(doc.get("fade_in", 2.0), 2.0), 0.0, 30.0)


func fade_out() -> float:
	return clampf(Store.f(doc.get("fade_out", 2.0), 2.0), 0.0, 30.0)


## Live mixer volume (does not touch the map document).
func set_volume(v: float) -> void:
	live["volume"] = clampf(v, 0.0, 1.0)
	_apply()


func set_muted(on: bool) -> void:
	live["muted"] = on
	_apply()
	changed.emit()


## Start with the entry's fade in.
func start_map(fade: float = -1.0) -> void:
	start(fade_in() if fade < 0.0 else fade)


## Stop with the entry's fade out.
func stop_map(fade: float = -1.0) -> void:
	stop(fade_out() if fade < 0.0 else fade)


## A non-looping (play once) entry stays "active" after its end, so a map switch back and forth does not
## replay it; only a fresh start plays it again.
func _on_finished() -> void:
	if _active and not is_random() and is_loop():
		_player.play()
