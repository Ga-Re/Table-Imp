class_name PlayPause
extends Node
## Picture and sound of the pause screen, child of the Play autoload (Play.pause, 31 Dec 2026). The picture is chosen before
## the pause begins (it is loaded by then), another one for the next pause when this one is over. While the players see it
## its sound is heard, and music, ambience and map sounds are quieter (PausePics "music"). Which pictures there are and what
## belongs to them: PausePics; how it is drawn: PausePainter.

signal changed

const SEEN := 24
const COME := 2.5                        # s until the sound is there
const GO := 1.2

var _picture := ""
var _chosen := false
var _world := ""                         # the world it was chosen for
var _seen: Array[String] = []            # keys of the last ones, newest last
var _on := false
var _sound := ""                         # what is heard now
var _player := AudioStreamPlayer.new()
var _tween: Tween
var _trying := ""                        # listened to in the dialog


func _ready() -> void:
	PausePics.migrate()
	_player.bus = AudioBuses.MASTER
	add_child(_player)
	Play.tv_changed.connect(_follow)
	Play.audio.changed.connect(_level)
	PausePics.hub().changed.connect(_on_pics)
	ArtPacks.hub().changed.connect(_on_pics)
	App.workspace_changed.connect(func() -> void:
		_chosen = false
		_on_pics())


## The picture of this pause, or of the next one while there is none ("" = the design's backdrop).
func picture() -> String:
	var world := Conditions.active_world
	if not _chosen or (not _on and world != _world) or (not _picture.is_empty() and not Library.has_item(_picture)):
		_picture = PausePics.draw("", _seen)
		_world = world
		_chosen = true
	return _picture


## Another picture, now or for the next pause.
func shuffle() -> void:
	show_picture(PausePics.another("", _seen + [PausePics.key_of(picture())]))


## This one, now or for the next pause; the choice stays as it is.
func show_picture(id: String) -> void:
	if id == _picture and _chosen:
		return
	if _on:
		_remember()
	_picture = id
	_world = Conditions.active_world
	_chosen = true
	_update()


func _remember() -> void:
	if not _picture.is_empty():
		_seen.erase(PausePics.key_of(_picture))
		_seen.append(PausePics.key_of(_picture))
		if _seen.size() > SEEN:
			_seen.pop_front()


## The choice or the look was changed.
func _on_pics() -> void:
	var p := PausePics.pick()
	var ok := false
	match str(p["mode"]):
		"none": ok = _picture.is_empty()
		"fixed": ok = _picture == str(p["picture"]) or (not Library.has_item(str(p["picture"])) and not _picture.is_empty())
		_: ok = PausePics.pictures().any(func(e: Dictionary) -> bool: return e["id"] == _picture and bool(e["on"]))
	if not ok:
		_chosen = false
	_update()


func _update() -> void:
	Play._push_overlays()
	_sound_now()
	changed.emit()
	Play.tv_changed.emit()


func _follow() -> void:
	var on := bool(Play.tv["ready"])
	if on != _on:
		_on = on
		if not on:
			_remember()
			_chosen = false
			Play._push_overlays()            # the next picture is loaded while the players look at the map
			changed.emit()
	_sound_now()

# ================================================================ sound

## Is a sound of the pause heard (or would be, in a run without a window)?
func sound() -> String:
	return _sound


func _wanted() -> String:
	if not _trying.is_empty():
		return _trying
	var seen := _on and Play.is_player_window_open() and not bool(Play.tv["blackout"])
	return PausePics.sound_of(picture()) if seen and bool(PausePics.value("sound")) else ""


func _sound_now() -> void:
	var quiet := _on and Play.is_player_window_open() and bool(PausePics.value("sound"))
	Play.audio.set_duck(float(PausePics.value("music")) if quiet or not _trying.is_empty() else 1.0)
	var want := _wanted()
	if want == _sound:
		_level()
		return
	_sound = want
	if _tween != null:
		_tween.kill()
	if App.is_headless():
		return
	_tween = create_tween()
	if _player.playing:
		_tween.tween_property(_player, "volume_linear", 0.0, GO)
		_tween.tween_callback(_player.stop)
	if want.is_empty():
		return
	_tween.tween_callback(func() -> void:
		_player.stream = PausePics.stream(want)
		_player.volume_linear = 0.0
		if _player.stream != null:
			_player.play())
	_tween.tween_method(func(f: float) -> void: _player.volume_linear = f * loudness(), 0.0, 1.0, COME)


## Follows the slider and the mixer: ambience that is muted there is not heard here.
func loudness() -> float:
	var a := AudioBuses.AMBIENCE
	return 0.0 if Play.audio.is_bus_muted(a) else float(PausePics.value("volume")) * Play.audio.bus_volume(a)


func _level() -> void:
	if _player.playing and (_tween == null or not _tween.is_running()):
		_player.volume_linear = loudness()


## The choice lets the GM hear a sound without a pause ("" = quiet again).
func listen(s: String) -> void:
	_trying = s
	_sound_now()


func listening() -> String:
	return _trying
