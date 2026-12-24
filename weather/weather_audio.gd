class_name WeatherAudio
extends Node
## Sound of the map weather on the Ambience bus: wind, rain and hail loops that follow a WeatherClock, and thunder
## with the delay of its distance. Works without any sound file: a missing sound stays silent.
## The owner calls tick() while the weather runs; `enabled` and `volume` are device settings.
##
## FILES in FOLDER, taken when the sound is first switched on: wind, rain, hail, thunder as .ogg, .wav or .mp3. Several
## variants of a sound carry a number: thunder0, thunder1, thunder 2 …, also rain0, rain_1 (MAX_VARIANTS). A loop picks one at
## every start, every thunder another one.

const FOLDER := "res://assets/sounds/weather"
const MAX_VARIANTS := 16

const LOOPS: Array[String] = ["wind", "rain", "hail"]
const THUNDER := "thunder"
const GAINS := {"wind": 0.31, "rain": 0.42, "hail": 0.39}
const SPEED_OF_SOUND := 343.0
const VOICES := 4
const MAX_PENDING := 8

var enabled := false:
	set(v):
		enabled = v
		if not v:
			stop()
		elif not has_sounds():
			load_folder()
var volume := 0.65
## 0 sheltered .. 1 open sky, where the party is.
var exposure := 1.0

var _streams := {}                 # sound -> Array[AudioStream], one per variant
var _loops := {}
var _voices: Array[AudioStreamPlayer] = []
var _strength: Array[float] = []
var _pending: Array = []
var _cursor := 0
var _last := -1                    # the variant of the last thunder
var _clock: WeatherClock
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	AudioBuses.ensure()
	for id in LOOPS:
		_loops[id] = _player()
	for i in VOICES:
		_voices.append(_player())
		_strength.append(0.0)


func _player() -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = AudioBuses.AMBIENCE
	add_child(p)
	return p


## The variants of a sound (one of LOOPS or THUNDER); [] removes it.
func set_streams(id: String, streams: Array) -> void:
	if not (LOOPS.has(id) or id == THUNDER):
		return
	var list: Array[AudioStream] = []
	for s: AudioStream in streams:
		if s != null:
			list.append(_looped(s) if LOOPS.has(id) else s)
	if list.is_empty():
		_streams.erase(id)
	else:
		_streams[id] = list
	if _loops.has(id):
		(_loops[id] as AudioStreamPlayer).stop()
		(_loops[id] as AudioStreamPlayer).stream = null if list.is_empty() else list[0]


# a copy: the library may use the same sound without a loop
static func _looped(stream: AudioStream) -> AudioStream:
	var s: AudioStream = stream.duplicate()
	if s is AudioStreamOggVorbis or s is AudioStreamMP3:
		s.set("loop", true)
	elif s is AudioStreamWAV and (s as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_DISABLED:
		var wav := s as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = roundi(wav.get_length() * wav.mix_rate)
	return s


## Takes the sounds of a folder (see FILES above; "" = the one of the app). Returns how many files it found.
func load_folder(dir: String = "") -> int:
	var n := 0
	var by_name := {}                  # name without extension -> path (.ogg before .wav before .mp3)
	for ext in AppAssets.AUDIO:
		for path in AppAssets.files(AppAssets.at("sounds/weather") if dir.is_empty() else dir, [ext]):
			var stem := path.get_file().get_basename()
			if not by_name.has(stem):
				by_name[stem] = path
	var stems: Array = by_name.keys()
	stems.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	for id: String in LOOPS + [THUNDER]:
		var list := []
		for stem: String in stems:
			var number := stem.trim_prefix(id).lstrip(" _-")
			if stem.begins_with(id) and (number.is_empty() or number.is_valid_int()) and list.size() < MAX_VARIANTS:
				var s := AppAssets.audio(by_name[stem])
				if s != null:
					list.append(s)
		if not list.is_empty():
			set_streams(id, list)
			n += list.size()
	return n


func has_sounds() -> bool:
	return not _streams.is_empty()


## Follow the bolts of a clock (null = none).
func bind(clock: WeatherClock) -> void:
	if _clock != null and _clock.lightning.is_connected(_on_lightning):
		_clock.lightning.disconnect(_on_lightning)
	_clock = clock
	_pending.clear()
	if _clock != null:
		_clock.lightning.connect(_on_lightning)


func _on_lightning(_position: Vector2, distant: bool, distance_m: float) -> void:
	if not distant:
		thunder(distance_m)


func thunder(meters: float) -> void:
	if enabled and _pending.size() < MAX_PENDING:
		_pending.append({"in": meters / SPEED_OF_SOUND, "gain": 0.7 / (1.0 + meters / 1350.0)})


## Linear loudness of a loop now.
func loudness(id: String) -> float:
	if _clock == null or not enabled:
		return 0.0
	var x := _clock.level(id) if id != "wind" else float(_clock.current["wind"]) * 0.01 * lerpf(1.0, _clock.gust, _clock.storm)
	return volume * float(GAINS[id]) * x * exposure


func tick(dt: float) -> void:
	if not enabled or _clock == null:
		return
	var paused := _clock.frozen
	for id in LOOPS:
		var p: AudioStreamPlayer = _loops[id]
		var v := loudness(id)
		if v < 0.002 or p.stream == null:
			if p.playing:
				p.stop()
			continue
		p.volume_db = AudioBuses.gain_db(v)
		if not p.playing and not paused and p.is_inside_tree():
			p.stream = (_streams[id] as Array).pick_random()
			p.play()
		p.stream_paused = paused
	for i in VOICES:
		_voices[i].stream_paused = paused
		if _voices[i].playing:
			_voices[i].volume_db = _thunder_db(i)
	if paused:
		return
	for i in range(_pending.size() - 1, -1, -1):
		_pending[i]["in"] -= dt
		if float(_pending[i]["in"]) <= 0.0:
			_rumble(float(_pending[i]["gain"]))
			_pending.remove_at(i)


func _rumble(gain: float) -> void:
	var have: Array = _streams.get(THUNDER, [])
	if have.is_empty() or not is_inside_tree():
		return
	var i := _cursor % VOICES
	_strength[i] = gain
	var pick := _rng.randi() % have.size()
	if pick == _last and have.size() > 1:
		pick = (pick + 1) % have.size()
	_last = pick
	_voices[i].stream = have[pick]
	_voices[i].volume_db = _thunder_db(i)
	_voices[i].pitch_scale = _rng.randf_range(0.83, 1.06)
	_voices[i].play()
	_cursor += 1


func _thunder_db(i: int) -> float:
	return AudioBuses.gain_db(volume * _strength[i] * sqrt(exposure))


func stop() -> void:
	_pending.clear()
	for id: String in _loops:
		(_loops[id] as AudioStreamPlayer).stop()
	for v in _voices:
		v.stop()
