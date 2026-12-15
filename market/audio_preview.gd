class_name MarketAudioPreview
extends Node
## Audio preview for marketplace packages: streams a remote audio file into
## <workspace>/cache/market/preview/<hash>.<ext> on a worker thread (MarketDlEngine, resumable)
## and plays it. MP3 playback starts as soon as the first few hundred kB arrived and continues
## seamlessly while the rest downloads; OGG / WAV start when the file is complete.
##
##   preview.toggle(url)      start / stop
##   preview.state            "idle" | "loading" | "playing" | "error"
##   preview.url, preview.error, preview.fraction (download progress 0..1, -1 unknown)
##   preview.browser_only     true after the host refused the app (bot / hotlink protection such as
##                            Cloudflare): the view then offers "Listen in browser" instead (the host
##                            is remembered by Downloads.note_browser_host, never worked around)

signal changed

const START_BYTES := 393216
const MAX_CACHE_BYTES := 400 * 1024 * 1024
const POLL_SECONDS := 0.3

var state := "idle"
var url := ""
var error := ""
var fraction := -1.0
var browser_only := false
## HTTP transport factory, called on the worker thread (tests replace it with a fake).
var make_transport: Callable = func() -> Variant: return MarketHttpTransport.new()

var _player: AudioStreamPlayer
var _timer: Timer
var _runs: Dictionary = {}        # token -> {thread, ctl, dest}
var _token := 0
var _cur_token := -1
var _dest := ""
var _loaded_bytes := 0            # size of the data the current stream was built from
var _complete := false
var _pos := 0.0
var _pending := ""


class _Ctl:
	extends RefCounted
	var _mutex := Mutex.new()
	var _stop := ""
	var _bytes := 0
	var _total := -1

	func stop(reason: String) -> void:
		_mutex.lock()
		_stop = reason
		_mutex.unlock()

	func stop_reason() -> String:
		_mutex.lock()
		var s := _stop
		_mutex.unlock()
		return s

	func progress(bytes: int, total: int) -> void:
		_mutex.lock()
		_bytes = bytes
		_total = total
		_mutex.unlock()

	func snapshot() -> Vector2i:
		_mutex.lock()
		var v := Vector2i(_bytes, _total)
		_mutex.unlock()
		return v


var _prune_task := -1


func _ready() -> void:
	_player = AudioStreamPlayer.new()
	add_child(_player)
	_timer = Timer.new()
	_timer.wait_time = POLL_SECONDS
	_timer.timeout.connect(_poll)
	add_child(_timer)
	_prune_task = WorkerThreadPool.add_task(_prune.bind(cache_dir()), false, "Market preview prune")


func _exit_tree() -> void:
	if _prune_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_prune_task)
		_prune_task = -1
	for t in _runs:
		(_runs[t]["ctl"] as _Ctl).stop("pause")
	for t in _runs:
		(_runs[t]["thread"] as Thread).wait_to_finish()
	_runs.clear()


static func cache_dir() -> String:
	return App.cache_dir("market/preview")


static func cache_path(audio_url: String) -> String:
	var ext := MarketDlProto.filename_from_url(audio_url).get_extension().to_lower()
	if not (ext in MarketPkg.AUDIO_EXTS):
		ext = "mp3"
	return cache_dir().path_join(audio_url.sha1_text() + "." + ext)


static func can_play(audio_url: String) -> bool:
	var ext := MarketDlProto.filename_from_url(audio_url).get_extension().to_lower()
	return not audio_url.is_empty() and (ext in ["mp3", "ogg", "wav"] or ext.is_empty())


func is_active(audio_url: String) -> bool:
	return url == audio_url and (state == "loading" or state == "playing")


func toggle(audio_url: String) -> void:
	if is_active(audio_url):
		stop()
	else:
		play(audio_url)


func play(audio_url: String) -> void:
	stop()
	if audio_url.is_empty():
		return
	url = audio_url
	error = ""
	browser_only = false
	fraction = -1.0
	_dest = cache_path(audio_url)
	_loaded_bytes = 0
	_complete = false
	_pos = 0.0
	if FileAccess.file_exists(_dest):
		_complete = true
		fraction = 1.0
		if _load_stream(_dest):
			_set_state("playing")
			_timer.start()
		return
	if MarketListing.offline:
		_fail(tr("Offline – preview not available."))
		return
	if Downloads.is_browser_only_url(audio_url):
		# the host refused the app before: do not knock again, the view offers the browser
		browser_only = true
		_fail(I18n.t("This website only allows listening in a browser."))
		return
	for t in _runs:
		if _runs[t]["dest"] == _dest:
			# the previous transfer of the same file is still winding down
			_pending = audio_url
			_set_state("loading")
			return
	_start_download()


func stop() -> void:
	_pending = ""
	if _cur_token >= 0 and _runs.has(_cur_token):
		(_runs[_cur_token]["ctl"] as _Ctl).stop("pause")
	_cur_token = -1
	if _player != null:
		_player.stop()
		_player.stream = null
	if _timer != null:
		_timer.stop()
	if state != "idle":
		url = ""
		_set_state("idle")


func _start_download() -> void:
	_token += 1
	var ctl := _Ctl.new()
	var thread := Thread.new()
	_runs[_token] = {"thread": thread, "ctl": ctl, "dest": _dest}
	_cur_token = _token
	var env := {
		"make_transport": make_transport,
		"stop": ctl.stop_reason, "progress": ctl.progress, "max_attempts": 3,
	}
	thread.start(_thread_main.bind(_token, {"url": url, "dest": _dest, "sha256": "", "headers": []}, env))
	_set_state("loading")
	_timer.start()


func _thread_main(token: int, spec: Dictionary, env: Dictionary) -> void:
	var result := MarketDlEngine.run(spec, env)
	_thread_done.call_deferred(token, result)


func _thread_done(token: int, result: Dictionary) -> void:
	if not _runs.has(token):
		return
	(_runs[token]["thread"] as Thread).wait_to_finish()
	_runs.erase(token)
	if token != _cur_token:
		if not _pending.is_empty():
			var p := _pending
			_pending = ""
			if p == url and state == "loading":
				_start_download()
		return
	_cur_token = -1
	if str(result.get("state", "")) == "done":
		_complete = true
		fraction = 1.0
		var resume_at := _pos if _player.playing else (_pos if _loaded_bytes > 0 else 0.0)
		if _player.playing:
			resume_at = _player.get_playback_position()
		if _load_stream(_dest, resume_at):
			_set_state("playing")
	elif str(result.get("state", "")) == "failed":
		_player.stop()
		if bool(result.get("browser_only", false)):
			browser_only = true
			Downloads.note_browser_host(url)
			_fail(I18n.t("This website only allows listening in a browser."))
			return
		_fail(str(result.get("error", I18n.t("The preview could not be loaded."))))


func _poll() -> void:
	if state == "idle" or state == "error":
		_timer.stop()
		return
	if _player.playing:
		_pos = _player.get_playback_position()
	if _complete:
		if not _player.playing:
			stop()               # finished
		return
	if _cur_token < 0 or not _runs.has(_cur_token):
		return
	var snap: Vector2i = (_runs[_cur_token]["ctl"] as _Ctl).snapshot()
	var f := float(snap.x) / float(snap.y) if snap.y > 0 else -1.0
	if absf(f - fraction) > 0.01:
		fraction = f
		changed.emit()
	# progressive MP3: (re)build the stream from what is on disk when playback ran dry
	if _dest.get_extension() != "mp3" or _player.playing:
		return
	var grown := snap.x - _loaded_bytes
	if (_loaded_bytes == 0 and snap.x >= START_BYTES) or (_loaded_bytes > 0 and grown >= START_BYTES / 2):
		if _load_stream(MarketDlEngine.part_path(_dest), _pos):
			_set_state("playing")


func _load_stream(path: String, from: float = 0.0) -> bool:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		_fail(tr("The preview file cannot be read."))
		return false
	var stream: AudioStream = null
	match _dest.get_extension():
		"ogg":
			stream = AudioStreamOggVorbis.load_from_buffer(bytes)
		"wav":
			stream = AudioStreamWAV.load_from_buffer(bytes)
		_:
			var mp3 := AudioStreamMP3.new()
			mp3.data = bytes
			stream = mp3
	if stream == null:
		_fail(tr("This audio format is not supported."))
		return false
	_loaded_bytes = bytes.size()
	_player.stream = stream
	_player.play(maxf(0.0, from))
	return true


func _fail(msg: String) -> void:
	error = msg
	_cur_token = -1
	if _timer != null:
		_timer.stop()
	_set_state("error")


func _set_state(s: String) -> void:
	state = s
	changed.emit()


## Keep the preview cache below MAX_CACHE_BYTES (oldest files go first). Worker thread.
static func _prune(dir: String) -> void:
	var entries: Array = []
	var total := 0
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		var size := MarketFolderWatch.file_size(p)
		total += maxi(0, size)
		entries.append([FileAccess.get_modified_time(p), p, size])
	if total <= MAX_CACHE_BYTES:
		return
	entries.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	for e: Array in entries:
		if total <= MAX_CACHE_BYTES:
			break
		DirAccess.remove_absolute(str(e[1]))
		total -= maxi(0, int(e[2]))
