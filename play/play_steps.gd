class_name PlaySteps
extends Node
## The sound of steps while figures walk with the walk tool ("Laufen"): the ground under them decides (GroundMap,
## GroundKinds). Knows nothing about ways or the tool: it is told "figure id went from a to b". Dragging a figure, arrow
## keys and changing the level make no steps, because nobody tells it.
##
## HOOK (PlayWalk): `steps` = a child, steps.setup(view)
##   walk_to() after the orders are made   steps.begin()                 reads the ground masks
##   _move_all() per figure and frame      steps.moved(id, from, to)     from = the node's place before, to = the new one;
##                                                                      real and in-between steps alike
##   _advance() when nobody walks any more steps.rest()                  (also abort())
##
## WHO    player characters and the party marker, also the mount or boat that carries one; with `others` also NPCs and enemies the players see right now. Never hidden
##        figures (they would give themselves away).
## WHEN   a step per 1 / GroundKinds.steps cells, never more often than every STEP_GAP ms per figure. A group shares VOICES
##        players and leaves GROUP_GAP ms between two sounds. Of those whose step is due the one heard longest ago comes first;
##        who does not get his turn within half a step is left out and goes on at another moment of the stride.
## SOUND  a random variant, not the same twice in a row, slightly other pitch and volume; big figures and mounts are lower.
##        The ground is looked up at every step, so it changes with the first step on it. Snow without sounds: the ground below.
## QUIET  switched off, volume 0, map sounds off (view.audio_active, also while the GM looks at another level), player display
##        paused / black / frozen, the "Map" bus muted (AudioBuses). quiet_reason() names it for the panels.
## Nothing is loaded before the first step on a ground; forget() lets go of everything.

## A step is heard (tests, a level meter): the ref of the sound (GroundKinds), linear volume and pitch.
signal stepped(id: String, ground: String, ref: String, volume: float, pitch: float)

const SET_ON := "play_steps_on"
const SET_VOLUME := "play_steps_volume"
const SET_OTHERS := "play_steps_others"
const VOICES := 3
const STEP_GAP := 170
const GROUP_GAP := 75
## A voice that plays longer than this may be taken for the next step (long sounds from the Library).
const VOICE_MIN := 450
## Who asked for a step within this time (ms) still waits for it.
const WAITS := 60
const MAX_SOUNDS := 48

var enabled := true
var volume := 0.7
var others := false
var view: MapView
## Clock in ms (tests set it); < 0 = the real one.
var clock_ms := -1
## Everything but the playing itself (headless runs; tests set it to false: the dummy driver plays).
var dry := App.is_headless()

var _figs: Dictionary = {}               # token id -> {left: cells to the next step, last: ms, ref: last sound, heard: ms, asked: ms}
var _voices: Array[AudioStreamPlayer] = []
var _started := PackedInt64Array()
var _last := -100000
var _streams: Dictionary = {}            # ref -> AudioStream (null = cannot be read)
var _waiting: Dictionary = {}            # ref -> what to do when it is read (Callable() = nothing)
var _rng := RandomNumberGenerator.new()
var _tries := 0


## p_view may be null: then only try_ground() is of use (settings panels).
func setup(p_view: MapView = null) -> PlaySteps:
	view = p_view
	name = "Steps"
	enabled = bool(App.get_setting(SET_ON, true))
	volume = clampf(Store.f(App.get_setting(SET_VOLUME, 0.7), 0.7), 0.0, 1.0)
	others = bool(App.get_setting(SET_OTHERS, false))
	if not App.setting_changed.is_connected(_on_setting):
		App.setting_changed.connect(_on_setting)
	return self


# changed in the walk tool, in "Grounds & footsteps" or in the settings: it counts everywhere at once
func _on_setting(key: String) -> void:
	match key:
		SET_ON:
			enabled = bool(App.get_setting(SET_ON, true))
			if not enabled:
				hush()
		SET_VOLUME:
			volume = clampf(Store.f(App.get_setting(SET_VOLUME, 0.7), 0.7), 0.0, 1.0)
		SET_OTHERS:
			others = bool(App.get_setting(SET_OTHERS, false))


func set_enabled(on: bool) -> void:
	enabled = on
	App.set_setting(SET_ON, on)
	if not on:
		hush()


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	App.set_setting(SET_VOLUME, volume)


func set_others(on: bool) -> void:
	others = on
	App.set_setting(SET_OTHERS, on)


## Why no step is heard at all; "" = steps can be heard. "off" | "volume" | "map_sounds" | "display" | "muted"
func quiet_reason() -> String:
	if not enabled:
		return "off"
	if volume <= 0.001:
		return "volume"
	if view == null or not view.audio_active:
		return "map_sounds"
	for k: String in ["ready", "blackout", "freeze"]:
		if bool(Play.tv.get(k, false)):
			return "display"
	var bus := AudioServer.get_bus_index(MapAudio.output_bus())
	return "muted" if bus >= 0 and AudioServer.is_bus_mute(bus) else ""

# ================================================================ walking

## Somebody starts to walk: what the first step needs is read now.
func begin() -> void:
	if quiet_reason().is_empty():
		GroundMap.warm_up(view)


## Figure `id` went from a to b (map px) by walking.
func moved(id: String, a: Vector2, b: Vector2) -> void:
	if view == null:
		return
	var cells := MapGeo.ground_dist(a, b, view.get_grid()) / maxf(1.0, view.get_cell_px())
	if cells <= 0.0:
		return
	var f: Dictionary = _figs.get(id, {})
	if f.is_empty():
		f = {"left": _rng.randf_range(0.15, 0.6) / GroundKinds.DEFAULT_STEPS, "last": -100000, "ref": "", "heard": -100000, "asked": -100000}   # a group does not start in step
		_figs[id] = f
	f["left"] = float(f["left"]) - cells
	if float(f["left"]) > 0.0 or _now() - int(f["last"]) < STEP_GAP:
		return
	var key := ""
	var stride := 1.0 / GroundKinds.DEFAULT_STEPS
	if quiet_reason().is_empty() and is_heard(Play.find_token(id)):
		key = GroundMap.sounding(GroundMap.info(view, b))
		var g := GroundKinds.get_ground(key)
		if not g.is_empty():
			stride = 1.0 / float(g["steps"])
			if GroundKinds.has_sounds(key):
				f["asked"] = _now()
				if not _has_turn(f):
					if float(f["left"]) <= -0.5 * stride:     # too late: left out, and not in the same bad moment again
						f["left"] = stride * _rng.randf_range(0.3, 1.0)
					return
	f["last"] = _now()
	f["left"] = stride * _rng.randf_range(0.93, 1.07)
	if not key.is_empty():
		_step(id, key, f)


# may this figure step now: is a voice free, and is nobody waiting who was heard longer ago?
func _has_turn(f: Dictionary) -> bool:
	if _now() - _last < GROUP_GAP or _free_voice() < 0:
		return false
	for o: Dictionary in _figs.values():
		if int(o["heard"]) < int(f["heard"]) and _now() - int(o["asked"]) < WAITS and _now() - int(o["last"]) >= STEP_GAP:
			return false
	return true


## Nobody walks any more. Steps that sound end by themselves.
func rest() -> void:
	_figs.clear()


## Are the steps of this figure heard?
func is_heard(t: Dictionary) -> bool:
	if t.is_empty() or bool(t.get("hidden", false)) or bool(view.layer_gm_parts("token", t)["band"]):
		return false
	if _is_party(t):
		return true
	var id := str(t.get("id", ""))
	for r: Dictionary in Play.tokens():          # who rides is carried: only the mount walks
		if not id.is_empty() and str(r.get("attached_to", "")) == id and _is_party(r) and not bool(r.get("hidden", false)) and not bool(view.layer_gm_parts("token", r)["band"]):
			return true
	return others and view.token_seen_by_players(str(t.get("id", "")))


static func _is_party(t: Dictionary) -> bool:
	return str(t.get("kind", "pc")) in ["pc", "marker"]


## Bigger = lower: 1 cell 1.0, 2 cells 0.88, 4 cells 0.78. Who rides steps like his mount.
static func pitch_for(size: float) -> float:
	return clampf(pow(maxf(size, 1.0), -0.18), 0.7, 1.0)


func _size_of(t: Dictionary) -> float:
	var s := Store.f(t.get("size", 1.0), 1.0)
	var on := str(t.get("attached_to", ""))
	return s if on.is_empty() else maxf(s, Store.f(Play.find_token(on).get("size", 1.0), 1.0))


func _step(id: String, key: String, f: Dictionary) -> void:
	var g := GroundKinds.get_ground(key)
	var ref := pick(GroundKinds.sounds_of(key), str(f["ref"]))
	if ref.is_empty():
		return
	f["ref"] = ref
	var v := float(g["volume"]) * volume * _rng.randf_range(0.8, 1.0)
	if _figs.size() > 1:
		v *= maxf(0.6, 1.0 - 0.1 * (_figs.size() - 1))
	var pitch := pitch_for(_size_of(Play.find_token(id))) * _rng.randf_range(0.94, 1.06)
	if _play(ref, v, pitch, MapAudio.output_bus()):
		_last = _now()
		f["heard"] = _now()
		stepped.emit(id, key, ref, v, pitch)


## A random one of the sounds, not the last one again (unless it is the only one).
func pick(refs: PackedStringArray, last: String) -> String:
	var list := refs.duplicate()
	if list.size() > 1:
		var i := list.find(last)
		if i >= 0:
			list.remove_at(i)
	return "" if list.is_empty() else list[_rng.randi_range(0, list.size() - 1)]

# ================================================================ playing

## "Listen" in the panels: some steps on this ground, whatever is switched off (on Master, so a muted map does not hide
## them). ref: only this sound. false = it has no sounds yet.
func try_ground(key: String, count: int = 4, ref: String = "") -> bool:
	var refs := GroundKinds.sounds_of(key) if ref.is_empty() else PackedStringArray([ref])
	if refs.is_empty():
		return false
	var v := float(GroundKinds.get_ground(key).get("volume", GroundKinds.DEFAULT_VOLUME)) * maxf(volume, 0.3)
	_try(refs, v, count if ref.is_empty() else 1)
	return true


func _try(refs: PackedStringArray, v: float, count: int) -> void:
	_tries += 1
	var mine := _tries
	var last := ""
	for i in count:
		if mine != _tries or not is_inside_tree():
			return
		last = pick(refs, last)
		_play(last, v * _rng.randf_range(0.85, 1.0), _rng.randf_range(0.94, 1.06) if count > 1 else 1.0, AudioBuses.MASTER, true)
		if i < count - 1:
			await get_tree().create_timer(0.36).timeout


# false = no voice free, or the sound is not there yet (wait: play it as soon as it is)
func _play(ref: String, v: float, pitch: float, bus: StringName, wait: bool = false) -> bool:
	if not _streams.has(ref):
		_request(ref)
		if wait and _waiting.has(ref):
			_waiting[ref] = _play.bind(ref, v, pitch, bus)
	var s: AudioStream = _streams.get(ref)
	if s == null:
		return false
	var n := _free_voice()
	if n < 0:
		return false
	_started[n] = _now()
	if dry or not is_inside_tree():
		return true
	MapAudio.ensure_buses()
	var p := _voices[n]
	p.stream = s
	p.bus = bus
	p.volume_db = AudioBuses.gain_db(v)
	p.pitch_scale = pitch
	p.play()
	return true


func _free_voice() -> int:
	if _voices.size() < VOICES and (_voices.is_empty() or _busy(_voices.size() - 1)):
		var p := AudioStreamPlayer.new()
		add_child(p)
		_voices.append(p)
		_started.append(-100000)
		return _voices.size() - 1
	var best := -1
	for i in _voices.size():
		if not _busy(i):
			return i
		if _now() - _started[i] >= VOICE_MIN and (best < 0 or _started[i] < _started[best]):
			best = i
	return best


func _busy(i: int) -> bool:
	return _voices[i].playing or (dry and _now() - _started[i] < VOICE_MIN)


func _request(ref: String) -> void:
	if _waiting.has(ref):
		return
	if _streams.size() >= MAX_SOUNDS:
		_streams.clear()
	_waiting[ref] = Callable()
	var me: WeakRef = weakref(self)
	GroundKinds.load_sound(ref, func(s: Variant) -> void:
		var o: PlaySteps = me.get_ref()
		if o == null or not o._waiting.has(ref):
			return
		var then: Callable = o._waiting[ref]
		o._waiting.erase(ref)
		o._streams[ref] = s as AudioStream
		if then.is_valid():
			then.call())


## Everything stops at once.
func hush() -> void:
	_tries += 1
	for p in _voices:
		p.stop()


## Let go of all sounds that were read (another workspace, the scene ended).
func forget() -> void:
	hush()
	_streams.clear()
	_waiting.clear()
	_figs.clear()


func _now() -> int:
	return clock_ms if clock_ms >= 0 else Time.get_ticks_msec()


func _exit_tree() -> void:
	forget()
