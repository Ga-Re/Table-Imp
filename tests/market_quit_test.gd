extends Node
## Package 2 (December 2026): quitting, pausing and switching the workspace while the marketplace works.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_quit_test.gd

const TIMEOUT := 5000                    # of the silent server; everything here has to be much faster

var failures := 0
var _silent := TCPServer.new()           # takes connections, never answers


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func wait_for(cond: Callable, seconds: float = 6.0) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return bool(cond.call())


class DataTransport:
	extends RefCounted
	var body: PackedByteArray

	func _init(b: PackedByteArray) -> void:
		body = b

	func request(_url: String, _headers: PackedStringArray) -> Dictionary:
		return {"ok": true, "error": "", "code": 200, "headers": {"content-length": str(body.size()), "content-disposition": "attachment; filename=\"real name.bin\""}}

	func read() -> Dictionary:
		return {"data": body, "done": true, "error": ""}

	func close() -> void:
		pass


func run() -> void:
	check(_silent.listen(0, "127.0.0.1") == OK, "test server")
	var before: Callable = Downloads.transport_factory
	Downloads.transport_factory = _slow_transport
	await _silent_server()
	await _silent_preview()
	_unpacker()
	await _finished_meanwhile()
	Downloads.transport_factory = before
	_silent.stop()
	print("market_quit_test: %d failure(s)" % failures)


func _slow_transport() -> Variant:
	var t := MarketHttpTransport.new()
	t.idle_timeout_ms = TIMEOUT
	return t


func _url(name: String) -> String:
	return "http://127.0.0.1:%d/%s" % [_silent.get_local_port(), name]


func _silent_server() -> void:
	var id: String = Downloads.enqueue(_url("a.bin"))
	check(await wait_for(func() -> bool: return Downloads._running.has(id)), "the download runs")
	await get_tree().create_timer(0.4).timeout
	var t := Time.get_ticks_msec()
	Downloads._stop_all_threads()
	check(Time.get_ticks_msec() - t < 1000, "quitting does not wait for a silent server (%d ms)" % (Time.get_ticks_msec() - t))
	check(Downloads.get_job(id)["state"] == "queued", "the download goes on at the next start")
	Downloads._pump()
	await get_tree().create_timer(0.4).timeout
	Downloads.pause(id)
	check(await wait_for(func() -> bool: return Downloads.get_job(id)["state"] == "paused", 1.0), "pause works while waiting (%s)" % Downloads.get_job(id)["state"])
	Downloads.resume(id)
	await get_tree().create_timer(0.4).timeout
	Downloads.cancel(id)
	check(await wait_for(func() -> bool: return Downloads.get_job(id)["state"] == "canceled", 1.0), "cancel works while waiting (%s)" % Downloads.get_job(id)["state"])


func _silent_preview() -> void:
	var offline: bool = MarketListing.offline
	MarketListing.offline = false
	var p := MarketAudioPreview.new()
	p.make_transport = _slow_transport
	add_child(p)
	p.play(_url("song.mp3"))
	check(p.state == "loading", "the preview loads (%s %s)" % [p.state, p.error])
	await get_tree().create_timer(0.4).timeout
	var t := Time.get_ticks_msec()
	remove_child(p)
	check(Time.get_ticks_msec() - t < 1000, "leaving a loading preview does not wait (%d ms)" % (Time.get_ticks_msec() - t))
	p.queue_free()
	MarketListing.offline = offline


## The unpacking program is replaced by a thread that only ends when it is told to.
func _unpacker() -> void:
	var ctl: Variant = Downloads._Control.new()
	var th := Thread.new()
	var until := Time.get_ticks_msec() + TIMEOUT
	Downloads._unpackers["u1"] = {"thread": th, "ctl": ctl}
	th.start(func() -> void:
		while str(ctl.stop_reason()).is_empty() and Time.get_ticks_msec() < until:
			OS.delay_msec(10))
	var t := Time.get_ticks_msec()
	Downloads._stop_all_threads()
	check(Time.get_ticks_msec() - t < 1000, "switching the workspace stops the unpacking (%d ms)" % (Time.get_ticks_msec() - t))
	check(Downloads._unpackers.is_empty(), "no unpacker left")


## The worker finishes while the main thread is busy closing: its message never arrives.
func _finished_meanwhile() -> void:
	var data := "finished at the last moment".to_utf8_buffer()
	var asked := [0]
	Downloads.transport_factory = func() -> Variant:
		asked[0] += 1
		return DataTransport.new(data)
	var id: String = Downloads.enqueue("https://files.example/last.bin")
	Downloads._pump()
	var dest := str(Downloads.get_job(id)["dest"])
	check(Downloads._running.has(id), "the download runs")
	var until := Time.get_ticks_msec() + 5000
	while not FileAccess.file_exists(dest) and Time.get_ticks_msec() < until:
		OS.delay_msec(5)
	OS.delay_msec(100)                   # no frame in between
	Downloads._stop_all_threads()
	Downloads._save_now()
	Downloads._load()                    # the next start
	var job: Dictionary = Downloads.get_job(id)
	check(job["state"] == "queued" and str(job["dest"]).get_file() == "real name.bin", "the finished file is known (%s, %s)" % [job["state"], job["dest"]])
	Downloads._pump()
	check(await wait_for(func() -> bool: return Downloads.get_job(id)["state"] == "done"), "the job is completed (%s)" % Downloads.get_job(id)["state"])
	check(asked[0] == 1, "the file is not loaded again (%d requests)" % asked[0])
	check(FileAccess.get_file_as_bytes(str(Downloads.get_job(id)["dest"])) == data, "its content")
	check(not Downloads.get_job(id).has("fetched"), "the mark is gone")
