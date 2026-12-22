class_name MapSound
extends Node2D
## Positional sound emitter for a Model.sound() dictionary (map sounds and composite "sound"
## components). The emitter never listens by itself: its owner (MapView, MapComposite preview)
## calls apply(listeners, sound_segments) whenever listeners, walls or the sound change.
##
## Volume = data.volume * falloff(distance of the best listener) * occlusion.
## Trigger modes: "proximity" plays while a listener is inside the radius, "always" plays
## map-wide at data.volume, "manual" plays at data.volume while trigger(true) is active.
## Nothing is ever played in headless mode.

const FADE := 0.45
const MUFFLE_GAIN := 0.4

var data: Dictionary = {}
var cell_px := 100.0
## Extra radius multiplier (object scale for composite sounds).
var radius_scale := 1.0
## iso-fix: MapGeo.ground_basis of the map grid (set by MapView): the radius is a ground radius (floor distance on iso).
var ground := Transform2D.IDENTITY

var _player: AudioStreamPlayer
var _tween: Tween
var _fade_goal := -1.0        # where the running / last fade of _player ends (-1 = none yet)
var _gain := 0.0
var _muffled := false
var _manual_on := false
var _stream_id := ""
var _entered := false
var _stream: AudioStream
var _loading := ""
var _failed := ""
var _switched_off := false
var _once: AudioStreamPlayer
var _once_pending := false


func setup(d: Dictionary, p_cell_px: float) -> void:
	data = d
	cell_px = p_cell_px
	if str(d.get("asset_id", "")) != _stream_id:
		stop_now()
		_stream = null
		_failed = ""
		_stream_id = str(d.get("asset_id", ""))


func get_radius_px() -> float:
	var k := absf(global_scale.x) if is_inside_tree() else 1.0
	return maxf(0.0, Store.f(data.get("radius", 6.0))) * cell_px * radius_scale * k


func current_gain() -> float:
	return _gain


func is_muffled() -> bool:
	return _muffled


func is_playing() -> bool:
	return (_player != null and _player.playing and _gain > 0.001) or (_once != null and _once.playing)


## Composite switch: a switched-off emitter is silent (e.g. an extinguished campfire).
func set_switched_off(on: bool) -> void:
	_switched_off = on
	if on:
		_set_target(0.0, false)


func is_switched_off() -> bool:
	return _switched_off


## Play the stream ONCE from the start at the emitter's volume, independent of listeners and
## trigger mode (action menu "Play once"). No-op in headless mode. Returns false without a stream id.
func play_once() -> bool:
	if _stream_id.is_empty():
		return false
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return true
	if _stream == null:
		_once_pending = true
		if _loading != _stream_id and _failed != _stream_id:
			_loading = _stream_id
			MapAssets.request_audio(_stream_id, self, &"_on_stream")
		return true
	MapAudio.ensure_buses()
	if _once == null:
		_once = AudioStreamPlayer.new()
		add_child(_once)
	_once.stream = _stream
	_once.bus = MapAudio.output_bus()
	_once.volume_linear = clampf(Store.f(data.get("volume", 1.0), 1.0), 0.0, 1.0)
	_once.play()
	return true


## Pure volume computation (testable, no audio):
## returns {gain: float 0..1, muffled: bool} for an emitter at `pos`.
## iso-fix: `basis` = MapGeo.ground_basis of the grid — the radius is a ground radius, distances are floor distances.
static func gain_for(d: Dictionary, pos: Vector2, radius_px: float, listeners: PackedVector2Array, segments: Array, basis: Transform2D = Transform2D.IDENTITY) -> Dictionary:
	var volume := clampf(Store.f(d.get("volume", 1.0), 1.0), 0.0, 1.0)
	if not bool(d.get("enabled", true)) or volume <= 0.0:
		return {"gain": 0.0, "muffled": false}
	var trigger := str(d.get("trigger", "proximity"))
	if trigger != "proximity":
		return {"gain": volume, "muffled": false}
	var best := 0.0
	var best_muffled := false
	var inv := basis.affine_inverse()
	for l in listeners:
		var dist := l.distance_to(pos) if basis == Transform2D.IDENTITY else inv.basis_xform(l - pos).length()
		if dist > radius_px or radius_px <= 0.0:
			continue
		var g := 1.0
		if bool(d.get("easing", true)):
			var x := 1.0 - dist / radius_px
			g = x * x * (3.0 - 2.0 * x)
			g = 0.08 + 0.92 * g if x > 0.0 else 0.0
		if g <= best:
			continue                  # walls only make it quieter: another listener hears it better anyway
		var muffled := false
		if bool(d.get("walls", true)) and not segments.is_empty():
			var crossings := MapGeo.count_crossings(pos, l, segments)
			if crossings >= 1.0:
				muffled = true
				g *= pow(MUFFLE_GAIN, minf(crossings, 3.0))
		if g > best:
			best = g
			best_muffled = muffled
	return {"gain": best * volume, "muffled": best_muffled}


## Recompute and apply the volume. `active` = false silences the emitter (view hidden, sound off).
func apply(listeners: PackedVector2Array, segments: Array, active: bool = true) -> void:
	var res := {"gain": 0.0, "muffled": false}
	if active and is_visible_in_tree() and not _switched_off:
		if str(data.get("trigger", "proximity")) == "manual" and not _manual_on:
			pass
		else:
			res = gain_for(data, global_position, get_radius_px(), listeners, segments, ground)
	_set_target(float(res["gain"]), bool(res["muffled"]))


## Manual trigger (trigger mode "manual"): start / stop.
func trigger(on: bool) -> void:
	_manual_on = on
	if not on:
		_set_target(0.0, false)
	elif bool(data.get("enabled", true)) and not _switched_off:
		_set_target(clampf(Store.f(data.get("volume", 1.0), 1.0), 0.0, 1.0), false)


func is_triggered() -> bool:
	return _manual_on


func stop_now() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	if _player != null:
		_player.stop()
		_player.queue_free()
		_player = null
	_gain = 0.0
	_fade_goal = -1.0
	_entered = false


func _set_target(gain: float, muffled: bool) -> void:
	_gain = gain
	_muffled = muffled
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return
	if gain <= 0.001:
		_entered = false
		if _player != null and _player.playing:
			_fade_to(0.0, true)
		return
	if _player == null:
		if _stream == null:
			# decode off the main thread; _on_stream() re-applies the current target
			if _loading != _stream_id and _failed != _stream_id and not _stream_id.is_empty():
				_loading = _stream_id
				MapAssets.request_audio(_stream_id, self, &"_on_stream")
			return
		MapAudio.ensure_buses()
		_player = AudioStreamPlayer.new()
		_player.stream = _stream
		_player.volume_linear = 0.0
		_player.finished.connect(_on_finished)
		add_child(_player)
	var looped := bool(data.get("loop", true))
	var s := _player.stream
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = looped
	elif s is AudioStreamMP3:
		(s as AudioStreamMP3).loop = looped
	_player.bus = MapAudio.BUS_MUFFLED if muffled else MapAudio.output_bus()
	if not _player.playing and (looped or not _entered):
		_player.play()
	_entered = true
	_fade_to(gain, false)


func _on_stream(stream: AudioStream, id: String) -> void:
	if _loading == id:
		_loading = ""
	if id != _stream_id:
		return
	if stream == null:
		_failed = id
		return
	_stream = stream
	if _gain > 0.001:
		_set_target(_gain, _muffled)
	if _once_pending:
		_once_pending = false
		play_once()


func _fade_to(v: float, stop_after: bool) -> void:
	if is_equal_approx(v, _fade_goal):
		return                    # on its way or there already
	_fade_goal = v
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_player, "volume_linear", v, FADE)
	if stop_after:
		_tween.tween_callback(_player.stop)


func _on_finished() -> void:
	# fallback loop for stream types without a loop flag (e.g. WAV without loop points)
	if _player != null and bool(data.get("loop", true)) and _gain > 0.001:
		_player.play()


func _exit_tree() -> void:
	stop_now()
	if _once != null:
		_once.stop()
