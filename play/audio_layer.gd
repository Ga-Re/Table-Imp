class_name AudioLayer
extends Node
## One ambience layer of the mixer (rain, tavern, fire …): a looping sound on the "Ambience" bus with its own
## volume and fade in / out — or, in random mode, a one-shot repeated every interval_min..interval_max seconds
## (thunder, distant howls). `doc` is the scene's layer dictionary (Model.ambience_layer()), edited in place.
## Headless: the state (active, next trigger) is tracked, nothing is played.

signal changed
## Random mode: the sound was triggered (also emitted headless, for tests).
signal triggered

const MIN_INTERVAL := 2.0

var doc: Dictionary = {}
## Layer fade in / out in seconds (PlayAudio sets it from its setting).
var fade_time := 2.0

var _player: AudioStreamPlayer
var _timer: Timer
var _fade := 0.0                 # 0..1 envelope
var _tween: Tween
var _token := 0
var _active := false             # should sound (enabled and started)
var _stream: AudioStream


func _init(layer_doc: Dictionary = {}) -> void:
	doc = layer_doc
	_player = AudioStreamPlayer.new()
	_player.bus = AudioBuses.AMBIENCE
	_player.volume_db = -80.0
	_player.finished.connect(_on_finished)
	add_child(_player)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_on_timer)
	add_child(_timer)


func asset_id() -> String:
	return str(doc.get("asset_id", ""))


func volume() -> float:
	return clampf(Store.f(doc.get("volume", 0.8), 0.8), 0.0, 1.0)


func is_random() -> bool:
	return bool(doc.get("random", false))


## Interval of the random mode [min, max] in seconds (sanitised).
func interval() -> Vector2:
	var a := maxf(MIN_INTERVAL, Store.f(doc.get("interval_min", 20.0), 20.0))
	var b := maxf(a, Store.f(doc.get("interval_max", 60.0), 60.0))
	return Vector2(a, b)


## True while the layer is switched on (sounding or waiting for its next random trigger).
func is_active() -> bool:
	return _active


## Seconds until the next random trigger (0 if not waiting).
func time_to_next() -> float:
	return _timer.time_left if _active and is_random() and not _timer.is_stopped() else 0.0


## Start (fade in) the layer. fade < 0 = fade_time.
func start(fade: float = -1.0) -> void:
	if asset_id().is_empty():
		return
	var was := _active
	_active = true
	if is_random():
		_fade = 1.0
		_apply()
		if not was or _timer.is_stopped():
			_schedule()
		changed.emit()
		return
	changed.emit()
	if App.is_headless():
		_fade = 1.0
		return
	if _stream != null:
		_play_loop(fade)
		return
	_token += 1
	var token := _token
	Library.request_audio(asset_id(), func(stream: Variant) -> void:
		if not is_instance_valid(self) or token != _token or not _active:
			return
		if not (stream is AudioStream):
			_active = false
			changed.emit()
			App.toast(I18n.t("The sound could not be loaded."), "warning")
			return
		_stream = stream
		_play_loop(fade))


## Fade out and stop. fade < 0 = fade_time.
func stop(fade: float = -1.0) -> void:
	_active = false
	_token += 1
	_timer.stop()
	changed.emit()
	if App.is_headless() or not _player.playing:
		_kill_tween()
		_fade = 0.0
		_player.stop()
		return
	_fade_to(0.0, fade_time if fade < 0.0 else fade, true)


## Volume changed in doc (or set here) → apply to the player immediately.
func set_volume(v: float) -> void:
	doc["volume"] = clampf(v, 0.0, 1.0)
	_apply()


## Switch random mode / interval; a running layer continues in the new mode.
func set_random(on: bool, min_s: float = -1.0, max_s: float = -1.0) -> void:
	doc["random"] = on
	if min_s >= 0.0:
		doc["interval_min"] = maxf(MIN_INTERVAL, min_s)
	if max_s >= 0.0:
		doc["interval_max"] = maxf(Store.f(doc["interval_min"]), max_s)
	if _active:
		_timer.stop()
		_kill_tween()
		_player.stop()
		_active = false
		start(0.3)
	else:
		changed.emit()


## Random mode: play the sound now (also used by the "play now" button).
func trigger_now() -> void:
	triggered.emit()
	if App.is_headless():
		return
	if _stream != null:
		_play_once()
		return
	_token += 1
	var token := _token
	Library.request_audio(asset_id(), func(stream: Variant) -> void:
		if not is_instance_valid(self) or token != _token or not (stream is AudioStream):
			return
		_stream = stream
		_play_once())


# ---------------------------------------------------------------- internals

func _schedule() -> void:
	var iv := interval()
	_timer.start(randf_range(iv.x, iv.y))


func _on_timer() -> void:
	if not _active or not is_random():
		return
	trigger_now()
	_schedule()


func _play_loop(fade: float) -> void:
	_player.stream = _stream
	if not _player.playing:
		_fade = 0.0
		_apply()
		_player.play()
	_fade_to(1.0, fade_time if fade < 0.0 else fade, false)


func _play_once() -> void:
	_kill_tween()
	_fade = 1.0
	_player.stream = _stream
	_apply()
	_player.play()


func _on_finished() -> void:
	# loops restart at their end; random one-shots wait for the next timer
	if _active and not is_random():
		_player.play()


func _fade_to(target: float, seconds: float, stop_after: bool) -> void:
	_kill_tween()
	if seconds <= 0.01 or not is_inside_tree():
		_set_fade(target)
		if stop_after:
			_player.stop()
		return
	_tween = create_tween()
	_tween.tween_method(_set_fade, _fade, target, seconds)
	if stop_after:
		_tween.tween_callback(_player.stop)


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func _set_fade(v: float) -> void:
	_fade = v
	_apply()


func _apply() -> void:
	_player.volume_db = AudioBuses.gain_db(volume() * _fade)
