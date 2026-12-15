class_name AudioMusic
extends Node
## Music deck of the mixer: a playlist (queue of library sound ids) on the "Music" bus with crossfade between
## tracks (also at a track's natural end), shuffle, repeat (off / all / one), next / previous, pause.
## Headless: the deck state (current track, history, paused) is tracked, nothing is played.

signal changed
## The queue ran out (repeat off) — the deck stopped by itself.
signal finished

const REPEAT_MODES: Array[String] = ["all", "one", "off"]
## English labels per repeat mode (translated at display).
const REPEAT_LABELS := {"all": "Repeat playlist", "one": "Repeat track", "off": "No repeat"}
const HISTORY := 50

## Crossfade in seconds (PlayAudio keeps it in sync with its setting).
var crossfade := 1.5
var shuffle := false
var repeat := "all"

var _queue: Array[String] = []
var _current := ""
var _paused := false
var _history: Array[String] = []
var _players: Array[AudioStreamPlayer] = []
var _fade: Array[float] = [0.0, 0.0]
var _tweens: Array = [null, null]
var _active := 0
var _token := 0
var _advanced := false           # the early crossfade into the next track already started
var _poll: Timer


func _init() -> void:
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.bus = AudioBuses.MUSIC
		p.volume_db = -80.0
		p.finished.connect(_on_player_finished.bind(i))
		add_child(p)
		_players.append(p)
	_poll = Timer.new()
	_poll.wait_time = 0.25
	_poll.timeout.connect(_on_poll)
	add_child(_poll)

# ---------------------------------------------------------------- queries

func current() -> String:
	return _current


func is_playing() -> bool:
	return not _current.is_empty() and not _paused


func is_paused() -> bool:
	return not _current.is_empty() and _paused


func queue() -> Array[String]:
	return _queue.duplicate()


## Playback position of the current track in seconds (0 headless / silent).
func position() -> float:
	var p := _players[_active]
	return p.get_playback_position() if p.playing or p.stream_paused else 0.0


## Length of the current track in seconds (0 if unknown).
func length() -> float:
	var p := _players[_active]
	return p.stream.get_length() if p.stream != null and not _current.is_empty() else 0.0

# ---------------------------------------------------------------- control

## Replace the queue (scene playlist). The current track keeps playing.
func set_queue(ids: Array) -> void:
	var q: Array[String] = []
	for id in ids:
		if not str(id).is_empty() and not q.has(str(id)):
			q.append(str(id))
	if q == _queue:
		return
	_queue = q
	changed.emit()


## Play a track now (crossfading from the current one). Ids outside the queue play ad hoc.
func play(id: String, at: float = 0.0) -> void:
	if id.is_empty():
		return
	if id == _current and not _paused and at <= 0.0:
		return
	if id == _current and _paused and at <= 0.0:
		set_paused(false)
		return
	if not _current.is_empty() and _current != id:
		_history.append(_current)
		if _history.size() > HISTORY:
			_history.pop_front()
	_current = id
	_paused = false
	_advanced = false
	_token += 1
	changed.emit()
	if App.is_headless():
		return
	var token := _token
	Library.request_audio(id, func(stream: Variant) -> void:
		if not is_instance_valid(self) or token != _token:
			return
		if not (stream is AudioStream):
			App.toast(I18n.t("The sound could not be loaded."), "warning")
			if _current == id:
				_current = ""
				changed.emit()
			return
		_start(stream, at))


## Next track (shuffle: a random other one). Returns the id now playing ("" = stopped).
func next() -> String:
	var n := _pick_next(true)
	if n.is_empty():
		stop()
	elif n != _current:
		play(n)
	else:
		_restart()
	return _current


## Previous track; restarts the current one if it played for more than 3 s.
func prev() -> String:
	if not _current.is_empty() and position() > 3.0:
		_restart()
		return _current
	var p := ""
	if shuffle and not _history.is_empty():
		p = _history.pop_back()
	elif not _queue.is_empty():
		var i := _queue.find(_current)
		p = _queue[posmod(i - 1, _queue.size())] if i >= 0 else _queue[_queue.size() - 1]
	if p.is_empty():
		_restart()
		return _current
	var keep := _history.duplicate()
	play(p)
	if shuffle:
		_history = keep   # going back must not push onto the history again
	return _current


func stop(fade: float = -1.0) -> void:
	if _current.is_empty():
		return
	_current = ""
	_paused = false
	_token += 1
	_poll.stop()
	changed.emit()
	for i in 2:
		_fade_to(i, 0.0, crossfade if fade < 0.0 else fade, true)


func set_paused(on: bool) -> void:
	if _current.is_empty() or on == _paused:
		return
	_paused = on
	for p in _players:
		p.stream_paused = on
	changed.emit()


func set_shuffle(on: bool) -> void:
	shuffle = on
	changed.emit()


func set_repeat(mode: String) -> void:
	repeat = mode if mode in REPEAT_MODES else "all"
	changed.emit()


## Cycle all → one → off → all.
func cycle_repeat() -> String:
	set_repeat(REPEAT_MODES[(REPEAT_MODES.find(repeat) + 1) % REPEAT_MODES.size()])
	return repeat


## The current track ended (called by the players; tests call it directly in headless mode).
func track_ended() -> void:
	if _current.is_empty():
		return
	if repeat == "one":
		_restart()
		return
	var n := _pick_next(false)
	if n.is_empty():
		stop(0.0)
		finished.emit()
	elif n == _current:
		_restart()
	else:
		play(n)

# ---------------------------------------------------------------- internals

## Next id after the current one: shuffle = random other entry; at the end of the queue → first entry
## with repeat "all" (or when `manual`), "" with repeat "off".
func _pick_next(manual: bool) -> String:
	if _queue.is_empty():
		return _current if repeat != "off" or manual else ""
	if shuffle and _queue.size() > 1:
		var pool: Array[String] = []
		var recent := _history.slice(maxi(0, _history.size() - _queue.size() / 2))
		for id in _queue:
			if id != _current and not recent.has(id):
				pool.append(id)
		if pool.is_empty():
			for id in _queue:
				if id != _current:
					pool.append(id)
		return pool[randi() % pool.size()]
	var i := _queue.find(_current)
	if i + 1 < _queue.size():
		return _queue[i + 1]
	return _queue[0] if repeat == "all" or manual else ""


func _restart() -> void:
	_advanced = false
	_paused = false
	if App.is_headless():
		changed.emit()
		return
	var p := _players[_active]
	p.stream_paused = false
	p.play(0.0)
	changed.emit()


func _start(stream: AudioStream, at: float) -> void:
	var old := _active
	var now := 1 - old
	_active = now
	var p := _players[now]
	p.stream = stream
	p.stream_paused = false
	_fade[now] = 0.0
	_apply(now)
	p.play(maxf(0.0, at))
	_fade_to(now, 1.0, crossfade if _players[old].playing else minf(crossfade, 0.3), false)
	_fade_to(old, 0.0, crossfade, true)
	_poll.start()


## Start the crossfade into the next track `crossfade` seconds before the current one ends.
func _on_poll() -> void:
	if _current.is_empty():
		_poll.stop()
		return
	if _paused or _advanced or repeat == "one" or crossfade < 0.2:
		return
	var p := _players[_active]
	if not p.playing or p.stream == null:
		return
	var total := p.stream.get_length()
	if total <= crossfade * 2.0 + 1.0:
		return
	if total - p.get_playback_position() <= crossfade:
		var n := _pick_next(false)
		if n.is_empty() or n == _current:
			return   # end of the queue / same track: handled when the player finishes
		_advanced = true
		play(n)


func _on_player_finished(index: int) -> void:
	if index != _active or _paused:
		return
	if _advanced and repeat != "one":
		return
	track_ended()


func _apply(i: int) -> void:
	_players[i].volume_db = AudioBuses.gain_db(_fade[i])


func _fade_to(i: int, target: float, seconds: float, stop_after: bool) -> void:
	var p := _players[i]
	var old: Variant = _tweens[i]
	if old is Tween and (old as Tween).is_valid():
		(old as Tween).kill()
	_tweens[i] = null
	if stop_after and not p.playing:
		_fade[i] = 0.0
		return
	if seconds <= 0.01 or not is_inside_tree():
		_set_fade(target, i)
		if stop_after:
			p.stop()
		return
	var tw := create_tween()
	_tweens[i] = tw
	tw.tween_method(_set_fade.bind(i), _fade[i], target, seconds)
	if stop_after:
		tw.tween_callback(p.stop)


func _set_fade(v: float, i: int) -> void:
	_fade[i] = v
	_apply(i)
