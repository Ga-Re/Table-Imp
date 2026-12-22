class_name VideoPlayback
extends Node
## Plays a converted library video (see VideoTools, .dmcv) into a texture that any Sprite2D /
## TextureRect can show. Add it to the tree, call open(), use get_texture(), then play().
##
## How it works: decoder threads read single JPEG frames by offset and decode them a few frames
## ahead of the playhead into a small ring buffer; the main thread only uploads the due frame
## (ImageTexture.update). The playhead follows the wall clock: when decoding is late, frames are
## skipped instead of slowing down, so video (and its audio) never drift. Looping is seamless (the
## decoders simply continue with frame 0). Memory: at most AHEAD decoded frames + the texture.
##
## The node does not request continuous redraw by itself unless `manage_redraw` is true — in
## low-processor mode the owner (MapView) calls App.set_continuous while the video is on screen.

signal finished
## A new frame was uploaded (index inside the video).
signal frame_changed(index: int)

## Decoded frames kept ahead of the playhead.
const AHEAD := 4
const DECODERS := 2
## Videos up to this frame rate may play while the app draws at its reduced rate (App.AMBIENT_FPS).
const AMBIENT_FPS := 30.0

var loop := true
var volume := 1.0: set = set_volume
var muted := true: set = set_muted
## Audio bus of the optional audio track.
var audio_bus: StringName = &"Master"
## Generate mipmaps for every frame on the decoder threads (clean when zoomed out; ~+15 % decode
## cost). Set before open().
var mipmaps := true
## Convert frames to RGBA8 on the decoder threads (GPUs have no 24 bit RGB format; otherwise the
## renderer converts on the main thread during upload). Set before open().
var upload_rgba := true
## true: the node itself keeps the app redrawing while it plays (standalone previews).
var manage_redraw := false

var _info: Dictionary = {}
var _path := ""
var _frames := 0
var _fps := 30.0
var _size := Vector2i.ZERO
var _tex: ImageTexture
var _tex_mips := false        # its image carries mipmaps (ImageTexture.has_mipmaps() always answers false)
var _playing := false
var _clock_us := 0            # playhead, monotonic while looping (virtual frame = clock * fps)
var _last_tick := 0
var _shown := -1              # virtual frame currently in the texture
var _loops := 0

var _mutex := Mutex.new()
var _sem := Semaphore.new()
var _threads: Array[Thread] = []
var _quit := false
var _gen := 0                 # bumped on open / seek: decoders drop work of older generations
var _want := 0                # virtual frame the playhead is at
var _next := 0                # next virtual frame to hand to a decoder
var _ready_frames: Dictionary = {}   # virtual frame -> Image
var _t_offsets := PackedInt64Array() # copies used by the decoder threads (guarded by _mutex)
var _t_path := ""
var _t_frames := 0
var _t_loop := true
var _t_mipmaps := true
var _t_rgba := true

var _audio: AudioStreamPlayer
var _audio_stream: AudioStream
var _audio_loading := false
var _audio_task := -1                  # WorkerThreadPool id of the audio sidecar load (-1 = none)
var _audio_failed := false

var _st_decoded := 0
var _st_decode_us := 0
var _st_shown := 0
var _st_skipped := 0
var _st_upload_us := 0
var _st_new_images := 0       # uploads that had to replace the texture's image instead of updating it (tests)


func _init() -> void:
	set_process(false)

# ================================================================ public API

## Absolute path of the playable file. Returns false if it cannot be opened.
func open(playable_path: String) -> bool:
	close()
	var info := VideoTools.read_info(playable_path)
	if not bool(info["ok"]):
		return false
	var offsets: PackedInt64Array = info["offsets"]
	var img := Image.new()
	var f := FileAccess.open(playable_path, FileAccess.READ)
	if f == null:
		return false
	f.seek(offsets[0])
	if img.load_jpg_from_buffer(f.get_buffer(offsets[1] - offsets[0])) != OK or img.is_empty():
		return false
	_prepare(img, mipmaps, upload_rgba)
	_info = info
	_path = playable_path
	_frames = int(info["frames"])
	_fps = float(info["fps"])
	_size = img.get_size()
	if _tex == null:
		_tex = ImageTexture.create_from_image(img)
	else:
		_tex.set_image(img)
	_tex_mips = img.has_mipmaps()
	_shown = 0
	_clock_us = 0
	_loops = 0
	_mutex.lock()
	_gen += 1
	_t_offsets = offsets
	_t_path = playable_path
	_t_frames = _frames
	_t_loop = loop
	_t_mipmaps = mipmaps
	_t_rgba = upload_rgba
	_want = 0
	_next = 1
	_ready_frames.clear()
	_mutex.unlock()
	return true


## Stops playback and releases the file, threads and audio (the texture object stays valid).
func close() -> void:
	_set_playing(false)
	_stop_threads()
	_drop_audio()
	_info = {}
	_path = ""
	_frames = 0
	_shown = -1
	_clock_us = 0
	_audio_failed = false
	_mutex.lock()
	_gen += 1
	_t_offsets = PackedInt64Array()
	_t_path = ""
	_t_frames = 0
	_ready_frames.clear()
	_mutex.unlock()


func is_open() -> bool:
	return _frames > 0


## Texture that is updated while playing (stable object; null before open()).
func get_texture() -> Texture2D:
	return _tex


## The texture carries mipmaps (choose a mipmap filter for it).
func has_mipmaps() -> bool:
	return _tex_mips


## Size of the stored frames (= texture size).
func get_video_size() -> Vector2i:
	return _size


## Size of the original video (what a map shows it at), frame size if unknown.
func get_display_size() -> Vector2i:
	var w := int(_info.get("w", 0))
	var h := int(_info.get("h", 0))
	return Vector2i(w, h) if w > 0 and h > 0 else _size


func get_info() -> Dictionary:
	return _info


func get_frame_count() -> int:
	return _frames


func get_fps() -> float:
	return _fps


func get_duration() -> float:
	return float(_frames) / _fps if _frames > 0 else 0.0


## Index of the frame currently shown (0 .. frames - 1, -1 if nothing is open).
func get_frame() -> int:
	if _frames <= 0 or _shown < 0:
		return -1
	return _shown % _frames


## Completed loops since open() / stop() / seek().
func get_loop_count() -> int:
	return _loops


## Playhead in seconds inside the video.
func get_position() -> float:
	if _frames <= 0:
		return 0.0
	var dur_us := _duration_us()
	return float(_clock_us % dur_us if loop else mini(_clock_us, dur_us)) / 1000000.0


func has_audio() -> bool:
	return not str(_info.get("audio_path", "")).is_empty()


func play() -> void:
	if _frames <= 0 or _playing:
		return
	if not loop and _clock_us >= _duration_us():
		_reset_clock(0)
	_set_playing(true)


func pause() -> void:
	_set_playing(false)


## Pause and rewind to the first frame.
func stop() -> void:
	_set_playing(false)
	if _frames > 0:
		_reset_clock(0)
		_show_now(0)


func is_playing() -> bool:
	return _playing


## Jump to a position (seconds). Shows that frame immediately when paused.
func seek(seconds: float) -> void:
	if _frames <= 0:
		return
	var us := int(maxf(0.0, seconds) * 1000000.0)
	var dur_us := _duration_us()
	us = us % dur_us if loop else mini(us, dur_us - 1)
	_reset_clock(us)
	if not _playing:
		_show_now(_vframe())
	else:
		_sync_audio(true)


## Advance the playhead by `seconds` as if that much time had passed (the normal per-frame step;
## public for tests and for owners that drive the clock themselves with set_process(false)).
func advance(seconds: float) -> void:
	if _frames <= 0 or not _playing:
		return
	_step(int(seconds * 1000000.0))


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	if _audio != null:
		_audio.volume_linear = volume


func set_muted(on: bool) -> void:
	muted = on
	_sync_audio(false)


## Counters since the last reset: {decoded, decode_ms (avg per frame, one thread), shown, skipped,
## upload_ms (avg per shown frame), buffered}.
func get_stats(reset: bool = false) -> Dictionary:
	_mutex.lock()
	var decoded := _st_decoded
	var decode_us := _st_decode_us
	var buffered := _ready_frames.size()
	if reset:
		_st_decoded = 0
		_st_decode_us = 0
	_mutex.unlock()
	var res := {
		"decoded": decoded, "decode_ms": (decode_us / 1000.0 / decoded) if decoded > 0 else 0.0,
		"shown": _st_shown, "skipped": _st_skipped,
		"upload_ms": (_st_upload_us / 1000.0 / _st_shown) if _st_shown > 0 else 0.0,
		"buffered": buffered,
	}
	if reset:
		_st_shown = 0
		_st_skipped = 0
		_st_upload_us = 0
	return res

## Bring a decoded frame into the upload format (runs on decoder threads).
static func _prepare(img: Image, with_mipmaps: bool, rgba: bool) -> void:
	if rgba and img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if with_mipmaps and not img.has_mipmaps():
		img.generate_mipmaps()

# ================================================================ clock

func _duration_us() -> int:
	return maxi(1, int(round(float(_frames) * 1000000.0 / _fps)))


func _vframe() -> int:
	return int(floor(float(_clock_us) * _fps / 1000000.0 + 0.0001))


func _reset_clock(us: int) -> void:
	_clock_us = us
	_loops = 0
	_shown = -1
	var vf := _vframe()
	_mutex.lock()
	_gen += 1
	_want = vf
	_next = vf
	_t_loop = loop
	_ready_frames.clear()
	_mutex.unlock()
	_wake()


func _set_playing(on: bool) -> void:
	if on == _playing:
		return
	_playing = on
	if on:
		_last_tick = Time.get_ticks_usec()
		_start_threads()
		_mutex.lock()
		_t_loop = loop
		_mutex.unlock()
		_wake()
	set_process(on and is_inside_tree())
	_sync_audio(true)
	_update_redraw()


func _update_redraw() -> void:
	if not manage_redraw:
		return
	var tree := Engine.get_main_loop() as SceneTree
	var app := tree.root.get_node_or_null("App") if tree != null else null
	if app != null:
		app.call("set_continuous", "video_%d" % get_instance_id(), _playing and is_inside_tree(), _fps <= AMBIENT_FPS + 0.5)


func _enter_tree() -> void:
	if _playing:
		_last_tick = Time.get_ticks_usec()
		set_process(true)
		_start_threads()
		_sync_audio(true)
		_update_redraw()


func _exit_tree() -> void:
	set_process(false)
	_stop_threads()
	if _audio != null:
		_audio.stream_paused = true
	_update_redraw.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_stop_threads()
		_wait_audio_task()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var dt := now - _last_tick
	_last_tick = now
	_step(dt)


func _step(dt_us: int) -> void:
	if not _playing or _frames <= 0:
		return
	_clock_us += maxi(0, dt_us)
	var dur_us := _duration_us()
	var ended := false
	if not loop and _clock_us >= dur_us:
		_clock_us = dur_us
		ended = true
	var vf := _vframe()
	if not loop:
		vf = mini(vf, _frames - 1)
	if vf != _shown:
		var img: Image = null
		var best := -1
		_mutex.lock()
		_want = vf
		_t_loop = loop
		for k: int in _ready_frames.keys():
			if k <= vf:
				if k > best:
					best = k
			# frames at or before the playhead are consumed (shown or dropped)
		if best >= 0:
			img = _ready_frames[best]
		for k: int in _ready_frames.keys():
			if k <= vf:
				_ready_frames.erase(k)
		_mutex.unlock()
		_wake()
		if img != null and best > _shown:
			_upload(img, best)
	if loop:
		var l := _clock_us / dur_us
		if l != _loops:
			_loops = l
			_sync_audio(true)
	if ended and (_shown >= _frames - 1 or _frames == 1):
		_set_playing(false)
		finished.emit()


func _upload(img: Image, vf: int) -> void:
	if _shown >= 0 and vf > _shown + 1:
		_st_skipped += vf - _shown - 1
	var t := Time.get_ticks_usec()
	if img.get_size() == _size and img.get_format() == _tex.get_format() and img.has_mipmaps() == _tex_mips:
		_tex.update(img)
	else:
		_tex.set_image(img)
		_tex_mips = img.has_mipmaps()
		_size = img.get_size()
		_st_new_images += 1
	_st_upload_us += Time.get_ticks_usec() - t
	_st_shown += 1
	_shown = vf
	frame_changed.emit(vf % _frames)


## Decode and show one frame synchronously (paused seeking / stop).
func _show_now(vf: int) -> void:
	if _frames <= 0 or _tex == null:
		return
	var offsets: PackedInt64Array = _info["offsets"]
	var idx := vf % _frames
	var f := FileAccess.open(_path, FileAccess.READ)
	if f == null:
		return
	f.seek(offsets[idx])
	var img := Image.new()
	if img.load_jpg_from_buffer(f.get_buffer(offsets[idx + 1] - offsets[idx])) != OK or img.is_empty():
		return
	_prepare(img, mipmaps, upload_rgba)
	_shown = -1
	_upload(img, vf)
	_st_shown -= 1

# ================================================================ decoder threads

func _start_threads() -> void:
	if not _threads.is_empty() or _frames <= 0 or not is_inside_tree():
		return
	_mutex.lock()
	_quit = false
	_mutex.unlock()
	for i in DECODERS:
		var t := Thread.new()
		t.start(_decode_loop)
		_threads.append(t)


func _stop_threads() -> void:
	if _threads.is_empty():
		return
	_mutex.lock()
	_quit = true
	_mutex.unlock()
	for i in _threads.size() * 2:
		_sem.post()
	for t in _threads:
		t.wait_to_finish()
	_threads.clear()
	_mutex.lock()
	_ready_frames.clear()
	_next = _want
	_mutex.unlock()


func _wake() -> void:
	for i in _threads.size():
		_sem.post()


func _decode_loop() -> void:
	var file: FileAccess = null
	var file_path := ""
	while true:
		_mutex.lock()
		if _quit:
			_mutex.unlock()
			return
		if _next < _want:
			_next = _want          # late: skip ahead instead of decoding frames nobody will see
		var idle := _t_frames <= 0 or _next - _want >= AHEAD or (not _t_loop and _next >= _t_frames)
		if idle:
			_mutex.unlock()
			_sem.wait()
			continue
		var vf := _next
		_next += 1
		var gen := _gen
		var idx := vf % _t_frames
		var from := _t_offsets[idx]
		var to := _t_offsets[idx + 1]
		var path := _t_path
		var with_mips := _t_mipmaps
		var rgba := _t_rgba
		_mutex.unlock()

		var t0 := Time.get_ticks_usec()
		if file == null or file_path != path:
			file = FileAccess.open(path, FileAccess.READ)
			file_path = path
		var img: Image = null
		if file != null:
			file.seek(from)
			var bytes := file.get_buffer(to - from)
			img = Image.new()
			if img.load_jpg_from_buffer(bytes) != OK or img.is_empty():
				img = null
			else:
				_prepare(img, with_mips, rgba)
		var dt := Time.get_ticks_usec() - t0

		_mutex.lock()
		if gen == _gen and img != null:
			_ready_frames[vf] = img
			_st_decoded += 1
			_st_decode_us += dt
		_mutex.unlock()

# ================================================================ audio

func _drop_audio() -> void:
	if _audio != null:
		_audio.stop()
		_audio.queue_free()
		_audio = null
	_audio_stream = null


func _sync_audio(resync: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var want := _playing and not muted and has_audio() and is_inside_tree() and not _audio_failed
	if not want:
		if _audio != null and _audio.playing:
			_audio.stop()
		return
	if _audio_stream == null:
		if not _audio_loading:
			_audio_loading = true
			var path := str(_info["audio_path"])
			_audio_task = _spawn_tracked(_load_audio_task.bind(path, get_instance_id()), "VideoPlayback audio")
		return
	if _audio == null:
		_audio = AudioStreamPlayer.new()
		_audio.stream = _audio_stream
		add_child(_audio)
	_audio.bus = audio_bus if AudioServer.get_bus_index(audio_bus) >= 0 else &"Master"
	_audio.volume_linear = volume
	_audio.stream_paused = false
	var pos := get_position()
	var len_s := _audio_stream.get_length()
	if len_s > 0.0 and pos >= len_s:
		_audio.stop()           # audio track is shorter than the video: silent until the next loop
		return
	if not _audio.playing:
		_audio.play(pos)
	elif resync and absf(_audio.get_playback_position() - pos) > 0.12:
		_audio.seek(pos)


## Worker: decode the audio sidecar. Static + bound arguments (no lambda): an un-waited lambda task
## crashed the engine on quit (review-perf P4) and kept its captures alive (P3).
static func _load_audio_task(path: String, oid: int) -> void:
	var stream: AudioStream = null
	if path.get_extension().to_lower() == "mp3":
		stream = AudioStreamMP3.load_from_file(path)
	else:
		stream = AudioStreamOggVorbis.load_from_file(path)
	_deliver_audio.call_deferred(oid, stream, path)


static func _deliver_audio(oid: int, stream: AudioStream, path: String) -> void:
	_reap_tasks(false)
	var me := instance_from_id(oid) as VideoPlayback
	if me != null:
		me._on_audio_loaded(stream, path)


## Every pool task of this class is tracked and joined (finished ones opportunistically, all of
## them when a player is freed) — never fire-and-forget.
static var _pool_tasks: Array[int] = []

static func _spawn_tracked(action: Callable, description: String) -> int:
	_reap_tasks(false)
	var t := WorkerThreadPool.add_task(action, false, description)
	_pool_tasks.append(t)
	return t


static func _reap_tasks(wait: bool) -> void:
	var keep: Array[int] = []
	for t in _pool_tasks:
		if wait or WorkerThreadPool.is_task_completed(t):
			WorkerThreadPool.wait_for_task_completion(t)
		else:
			keep.append(t)
	_pool_tasks = keep


## Number of tracked pool tasks not joined yet (tests).
static func pending_tasks() -> int:
	return _pool_tasks.size()


func _wait_audio_task() -> void:
	if _audio_task >= 0 and _pool_tasks.has(_audio_task):
		WorkerThreadPool.wait_for_task_completion(_audio_task)
		_pool_tasks.erase(_audio_task)
	_audio_task = -1


func _on_audio_loaded(stream: AudioStream, path: String) -> void:
	_audio_loading = false
	_audio_task = -1
	if path != str(_info.get("audio_path", "")):
		return
	if stream == null:
		_audio_failed = true
		return
	_audio_stream = stream
	_sync_audio(true)
