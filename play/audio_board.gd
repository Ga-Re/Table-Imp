class_name AudioBoard
extends Node
## Soundboard engine of the mixer: on-demand sounds on the "Effects" bus. A pad either fires a one-shot
## (voice pool, oldest voice is stolen) or toggles a loop. The mode per sound is a global setting
## (audio_pad_modes {asset_id: "oneshot" | "loop"}); default: sfx category / short sounds = one-shot, else loop.
## Headless: triggers and loop states are tracked, nothing is played.

signal changed
## A pad fired (one-shot started or loop toggled) — the panel flashes the pad.
signal fired(asset_id: String)

const VOICES := 8
const MODE_SETTING := "audio_pad_modes"

var _voices: Array[AudioStreamPlayer] = []
var _voice_ids: Array[String] = []
var _voice_age: Array[int] = []
var _age := 0
var _loops: Dictionary = {}      # asset_id -> AudioStreamPlayer (or null headless / while loading)
var _tweens: Dictionary = {}     # asset_id -> Tween (fading loops)
## Count of one-shots fired since start (tests, headless).
var oneshots_fired := 0


func _init() -> void:
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = AudioBuses.EFFECTS
		add_child(p)
		_voices.append(p)
		_voice_ids.append("")
		_voice_age.append(0)

# ---------------------------------------------------------------- modes

## "oneshot" | "loop" for a library sound.
static func pad_mode(asset_id: String) -> String:
	var modes: Variant = App.get_setting(MODE_SETTING, {})
	if modes is Dictionary and (modes as Dictionary).has(asset_id):
		var m := str(modes[asset_id])
		if m == "loop" or m == "oneshot":
			return m
	return "oneshot" if PlayAudio.channel_for(Library.get_item(asset_id)) == "sfx" else "loop"


static func set_pad_mode(asset_id: String, mode: String) -> void:
	var modes: Dictionary = {}
	var raw: Variant = App.get_setting(MODE_SETTING, {})
	if raw is Dictionary:
		modes = (raw as Dictionary).duplicate()
	modes[asset_id] = "loop" if mode == "loop" else "oneshot"
	App.set_setting(MODE_SETTING, modes)

# ---------------------------------------------------------------- queries

func is_loop_on(asset_id: String) -> bool:
	return _loops.has(asset_id)


func active_loops() -> Array[String]:
	var out: Array[String] = []
	for id: String in _loops:
		out.append(id)
	return out


## True while a one-shot of this sound is audible.
func is_sounding(asset_id: String) -> bool:
	for i in VOICES:
		if _voice_ids[i] == asset_id and _voices[i].playing:
			return true
	return false


func is_anything_playing() -> bool:
	if not _loops.is_empty():
		return true
	for p in _voices:
		if p.playing:
			return true
	return false

# ---------------------------------------------------------------- control

## Pad pressed: one-shot or loop toggle depending on the sound's mode.
func trigger(asset_id: String) -> void:
	if asset_id.is_empty():
		return
	if pad_mode(asset_id) == "loop":
		set_loop(asset_id, not is_loop_on(asset_id))
	else:
		play_oneshot(asset_id)


func play_oneshot(asset_id: String) -> void:
	oneshots_fired += 1
	fired.emit(asset_id)
	if App.is_headless():
		return
	Library.request_audio(asset_id, func(stream: Variant) -> void:
		if not is_instance_valid(self):
			return
		if not (stream is AudioStream):
			App.toast(I18n.t("The sound could not be loaded."), "warning")
			return
		var v := _free_voice()
		_age += 1
		_voice_age[v] = _age
		_voice_ids[v] = asset_id
		_voices[v].stream = stream
		_voices[v].volume_db = 0.0
		_voices[v].play()
		changed.emit())


func set_loop(asset_id: String, on: bool, fade: float = 0.3) -> void:
	if on == is_loop_on(asset_id):
		return
	if not on:
		var p: Variant = _loops[asset_id]
		_loops.erase(asset_id)
		if p is AudioStreamPlayer:
			_fade_out(asset_id, p, fade)
		changed.emit()
		fired.emit(asset_id)
		return
	_loops[asset_id] = null
	changed.emit()
	fired.emit(asset_id)
	if App.is_headless():
		return
	Library.request_audio(asset_id, func(stream: Variant) -> void:
		if not is_instance_valid(self) or not _loops.has(asset_id) or _loops[asset_id] != null:
			return
		if not (stream is AudioStream):
			_loops.erase(asset_id)
			changed.emit()
			App.toast(I18n.t("The sound could not be loaded."), "warning")
			return
		var p := AudioStreamPlayer.new()
		p.bus = AudioBuses.EFFECTS
		p.stream = stream
		add_child(p)
		p.finished.connect(func() -> void:
			if _loops.get(asset_id) == p:
				p.play())
		_loops[asset_id] = p
		p.volume_db = -80.0
		p.play()
		var tw := create_tween()
		tw.tween_property(p, "volume_db", 0.0, maxf(0.05, fade)).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		_tweens[asset_id] = tw)


## Stop every one-shot and loop (fade in seconds; 0 = cut).
func stop_all(fade: float = 0.3) -> void:
	for id: String in _loops.keys():
		set_loop(id, false, fade)
	for p in _voices:
		if p.playing:
			if fade <= 0.01 or not is_inside_tree():
				p.stop()
			else:
				var tw := create_tween()
				tw.tween_property(p, "volume_db", -60.0, fade)
				tw.tween_callback(p.stop)
	changed.emit()

# ---------------------------------------------------------------- internals

func _free_voice() -> int:
	var oldest := 0
	for i in VOICES:
		if not _voices[i].playing:
			return i
		if _voice_age[i] < _voice_age[oldest]:
			oldest = i
	return oldest


func _fade_out(asset_id: String, p: AudioStreamPlayer, fade: float) -> void:
	var old: Variant = _tweens.get(asset_id)
	if old is Tween and (old as Tween).is_valid():
		(old as Tween).kill()
	_tweens.erase(asset_id)
	if fade <= 0.01 or not is_inside_tree():
		p.queue_free()
		return
	var tw := create_tween()
	tw.tween_property(p, "volume_db", -60.0, fade)
	tw.tween_callback(p.queue_free)
