extends Node
## Video module tests: probing parsers, MJPEG indexer, container, conversion with the real ffmpeg
## (skipped with a notice when ffmpeg is not installed), playback stepping, error paths.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/video_test.gd

var failures := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	_dir = App.cache_dir("video_test_%s" % Store.new_id())
	_test_parsers()
	_test_helpers()
	_test_indexer_and_container()
	_test_missing_ffmpeg()
	if VideoTools.ffmpeg_path().is_empty():
		print("video_test: ffmpeg not installed - conversion tests skipped")
	else:
		await _test_convert_and_play()
		_test_cancel()
		_test_bad_source()
	print("video_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


static func make_video(path: String, size: String = "320x180", seconds: float = 2.0, audio: bool = true, rate: int = 25) -> bool:
	var args: PackedStringArray = ["-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=%s:rate=%d" % [size, rate]]
	if audio:
		args.append_array(["-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100"])
	args.append_array(["-t", str(seconds), "-pix_fmt", "yuv420p"])
	if path.get_extension() == "webm":
		args.append_array(["-c:v", "libvpx", "-b:v", "600k"])
		if audio:
			args.append_array(["-c:a", "libopus"])
	args.append(path)
	var out: Array = []
	return OS.execute(VideoTools.ffmpeg_path(), args, out, true) == 0 and FileAccess.file_exists(path)


func _test_parsers() -> void:
	var banner := """Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'forest loop.mp4':
  Metadata:
    major_brand     : isom
  Duration: 00:01:02.50, start: 0.000000, bitrate: 14210 kb/s
  Stream #0:0[0x1](und): Video: h264 (High) (avc1 / 0x31637661), yuv420p(tv, bt709, progressive), 3840x2160 [SAR 1:1 DAR 16:9], 14000 kb/s, 29.97 fps, 29.97 tbr, 30k tbn (default)
  Stream #0:1[0x2](und): Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo, fltp, 192 kb/s (default)
At least one output file must be specified"""
	var r := VideoTools.parse_ffmpeg_info(banner)
	check(bool(r["ok"]), "banner: ok")
	check(int(r["w"]) == 3840 and int(r["h"]) == 2160, "banner: size %sx%s" % [r["w"], r["h"]])
	check(is_equal_approx(float(r["fps"]), 29.97), "banner: fps %s" % r["fps"])
	check(is_equal_approx(float(r["duration"]), 62.5), "banner: duration %s" % r["duration"])
	check(bool(r["has_audio"]), "banner: audio")
	var webm := """Input #0, matroska,webm, from 'cave.webm':
  Duration: 00:00:10.01, start: 0.000000, bitrate: 900 kb/s
  Stream #0:0: Video: vp9 (Profile 0), yuv420p(tv), 1920x1080, SAR 1:1 DAR 16:9, 1k tbr, 1k tbn (default)"""
	r = VideoTools.parse_ffmpeg_info(webm)
	check(bool(r["ok"]) and int(r["w"]) == 1920 and int(r["h"]) == 1080, "webm banner: size")
	check(float(r["fps"]) == 0.0, "webm banner: bogus 1k tbr is ignored (%s)" % r["fps"])
	check(not bool(r["has_audio"]), "webm banner: no audio")
	r = VideoTools.parse_ffmpeg_info("song.mp3: Invalid data found\n  Stream #0:0: Audio: mp3, 44100 Hz")
	check(not bool(r["ok"]), "banner: audio only is not a video")

	var js := JSON.stringify({"streams": [
		{"codec_type": "audio", "sample_rate": "48000"},
		{"codec_type": "video", "width": 1080, "height": 1920, "avg_frame_rate": "30000/1001", "r_frame_rate": "30/1",
			"duration": "12.5", "side_data_list": [{"side_data_type": "Display Matrix", "rotation": -90}]},
	], "format": {"duration": "12.6"}})
	r = VideoTools.parse_ffprobe_json(js)
	check(bool(r["ok"]), "ffprobe: ok")
	check(int(r["w"]) == 1920 and int(r["h"]) == 1080, "ffprobe: rotation swaps size (%sx%s)" % [r["w"], r["h"]])
	check(absf(float(r["fps"]) - 29.97) < 0.01, "ffprobe: fps %s" % r["fps"])
	check(absf(float(r["duration"]) - 12.5) < 0.2, "ffprobe: duration %s" % r["duration"])
	check(bool(r["has_audio"]), "ffprobe: audio")
	r = VideoTools.parse_ffprobe_json(JSON.stringify({"streams": [{"codec_type": "video", "width": 640, "height": 360, "avg_frame_rate": "0/0", "r_frame_rate": "25/1"}], "format": {"duration": "3.0"}}))
	check(bool(r["ok"]) and is_equal_approx(float(r["fps"]), 25.0) and is_equal_approx(float(r["duration"]), 3.0), "ffprobe: r_frame_rate + format duration fallback")
	check(not bool(VideoTools.parse_ffprobe_json("not json")["ok"]), "ffprobe: garbage")
	check(not bool(VideoTools.parse_ffprobe_json(JSON.stringify({"streams": [{"codec_type": "video", "width": 600, "height": 600, "disposition": {"attached_pic": 1}}]}))["ok"]), "ffprobe: cover art is not a video")


func _test_helpers() -> void:
	check(VideoTools.is_video("/a/b/Map.MP4") and VideoTools.is_video("x.webm") and not VideoTools.is_video("x.png"), "is_video")
	check(VideoTools.is_playable("a.dmcv") and not VideoTools.is_playable("a.mp4"), "is_playable")
	check(VideoTools.target_size(3840, 2160, 2560) == Vector2i(2560, 1440), "target_size 4K")
	check(VideoTools.target_size(1280, 720, 2560) == Vector2i(1280, 720), "target_size never upscales")
	check(VideoTools.target_size(1081, 1921, 1920) == Vector2i(1080, 1920), "target_size portrait, even")
	check(VideoTools.jpeg_q(1.0) == 2 and VideoTools.jpeg_q(0.0) == 12 and VideoTools.jpeg_q(0.8) == 4, "jpeg_q")


func _jpeg(color: Color, w: int = 32, h: int = 24) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(color)
	for x in w:
		img.set_pixel(x, (x * 7) % h, Color(1.0 - color.r, x / float(w), 0.5))
	return img.save_jpg_to_buffer(0.9)


func _test_indexer_and_container() -> void:
	# a synthetic MJPEG stream made of Godot-encoded JPEGs (+ junk in between) needs no ffmpeg
	var frames: Array[PackedByteArray] = [_jpeg(Color.RED), _jpeg(Color.GREEN, 48, 16), _jpeg(Color.BLUE), _jpeg(Color.YELLOW)]
	var path := _dir.path_join("synthetic.dmcv")
	var f := FileAccess.open(path, FileAccess.WRITE)
	var expect: Array[int] = []
	for i in frames.size():
		expect.append(f.get_position())
		f.store_buffer(frames[i])
		if i == 1:
			f.store_buffer(PackedByteArray([0, 1, 2, 3]))      # junk between frames is tolerated
	var raw_end := f.get_position()
	f.close()
	var offsets := VideoTools.index_mjpeg(path)
	check(offsets.size() == 5, "indexer: 4 frames + end (got %d)" % offsets.size())
	if offsets.size() == 5:
		for i in 4:
			check(offsets[i] == expect[i], "indexer: offset %d = %d (expected %d)" % [i, offsets[i], expect[i]])
		check(offsets[4] == raw_end, "indexer: end offset")
	check(VideoTools.index_mjpeg(_dir.path_join("nope.bin")).is_empty(), "indexer: missing file")
	# truncated last frame is dropped
	var cut := _dir.path_join("cut.mjpeg")
	f = FileAccess.open(cut, FileAccess.WRITE)
	f.store_buffer(frames[0])
	f.store_buffer(frames[1].slice(0, frames[1].size() - 10))
	f.close()
	check(VideoTools.index_mjpeg(cut).size() == 2, "indexer: truncated frame dropped")

	check(not bool(VideoTools.read_info(path)["ok"]), "container: raw mjpeg without trailer is rejected")
	check(VideoTools.write_trailer(path, offsets, {"w": 64, "h": 48, "frame_w": 32, "frame_h": 24, "fps": 10.0, "frames": 4}), "container: write trailer")
	var info := VideoTools.read_info(path)
	check(bool(info["ok"]), "container: read_info ok (%s)" % info["error"])
	check(int(info["frames"]) == 4 and is_equal_approx(float(info["fps"]), 10.0), "container: frames / fps")
	check(is_equal_approx(float(info["duration"]), 0.4), "container: duration")
	check(int(info["w"]) == 64 and int(info["frame_w"]) == 32, "container: sizes")
	check((info["offsets"] as PackedInt64Array) == offsets, "container: offsets round trip")
	var poster := VideoTools.poster(path)
	check(poster != null and poster.get_size() == Vector2i(32, 24), "poster: first frame")
	if poster != null:
		check(poster.get_pixel(16, 20).r > 0.8 and poster.get_pixel(16, 20).g < 0.3, "poster: is the red frame")
	var third := VideoTools.frame(path, 2)
	check(third != null and third.get_pixel(16, 20).b > 0.8, "frame(2) is the blue frame")
	check(VideoTools.poster(_dir.path_join("nope.dmcv")) == null, "poster: missing file -> null")
	check(VideoTools.companion_files(path).size() == 1, "companion_files without audio")
	# corrupt footer
	var bad := _dir.path_join("bad.dmcv")
	var bytes := FileAccess.get_file_as_bytes(path)
	bytes[bytes.size() - 3] = 0x58
	f = FileAccess.open(bad, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	check(not bool(VideoTools.read_info(bad)["ok"]), "container: bad magic rejected")
	var pb := VideoPlayback.new()
	add_child(pb)
	check(not pb.open(bad), "playback: open() of a broken file is false")
	check(pb.get_texture() == null and not pb.is_open(), "playback: nothing open")
	pb.play()
	check(not pb.is_playing(), "playback: play() without video does nothing")
	# the synthetic container plays too (frame 1 has another size -> texture follows)
	check(pb.open(path), "playback: open synthetic")
	check(pb.get_video_size() == Vector2i(32, 24) and pb.get_display_size() == Vector2i(64, 48), "playback: sizes")
	pb.seek(0.25)
	check(pb.get_frame() == 2, "playback: paused seek shows frame 2 (got %d)" % pb.get_frame())
	pb.queue_free()


func _test_missing_ffmpeg() -> void:
	VideoTools.forced_path = ""
	check(VideoTools.ffmpeg_path() == "" and not VideoTools.has_ffmpeg(), "missing ffmpeg: path empty")
	var res := VideoTools.convert(_dir.path_join("whatever.mp4"), _dir.path_join("out"))
	check(not bool(res["ok"]), "missing ffmpeg: convert fails")
	check(str(res["error"]).contains("ffmpeg") and str(res["error"]).contains("brew install ffmpeg"), "missing ffmpeg: install hint (%s)" % res["error"])
	check(str(res["file"]).is_empty() and (res["meta"] as Dictionary).is_empty(), "missing ffmpeg: empty result")
	check(not bool(VideoTools.probe("x.mp4")["ok"]), "missing ffmpeg: probe fails")
	check(VideoTools.install_hint() == res["error"], "install_hint")
	VideoTools.forced_path = null
	# the setting override is honoured first, a wrong one falls back to auto discovery
	var auto := VideoTools.ffmpeg_path()
	App.set_setting(VideoTools.SETTING_KEY, "/definitely/not/here/ffmpeg")
	check(VideoTools.ffmpeg_path() == auto, "wrong setting falls back to discovery")
	if not auto.is_empty():
		App.set_setting(VideoTools.SETTING_KEY, auto.get_base_dir())
		check(VideoTools.ffmpeg_path() == auto, "setting may name the folder")
	App.set_setting(VideoTools.SETTING_KEY, "")
	VideoTools.refresh()


func _wait_frames(pb: VideoPlayback, cond: Callable, max_ms: int = 4000) -> void:
	var t := Time.get_ticks_msec()
	while not cond.call() and Time.get_ticks_msec() - t < max_ms:
		await get_tree().process_frame


func _test_convert_and_play() -> void:
	var src := _dir.path_join("Test Loop (30x20).mp4")
	check(make_video(src), "ffmpeg generated the test video")
	var info := VideoTools.probe(src)
	check(bool(info["ok"]) and int(info["w"]) == 320 and int(info["h"]) == 180, "probe: size")
	check(is_equal_approx(float(info["fps"]), 25.0) and absf(float(info["duration"]) - 2.0) < 0.15, "probe: fps/duration (%s, %s)" % [info["fps"], info["duration"]])
	check(bool(info["has_audio"]), "probe: audio")

	# conversion runs on a worker thread; progress arrives from that thread
	var dest := _dir.path_join("lib/files")
	var holder := {"res": {}, "done": false, "progress": [] as Array[float]}
	var m := Mutex.new()
	var task := WorkerThreadPool.add_task(func() -> void:
		var r := VideoTools.convert(src, dest, {"max_width": 160, "max_fps": 10}, func(p: float) -> void:
			m.lock()
			(holder["progress"] as Array).append(p)
			m.unlock())
		m.lock()
		holder["res"] = r
		holder["done"] = true
		m.unlock())
	var frames_waited := 0
	while true:
		m.lock()
		var done: bool = holder["done"]
		m.unlock()
		if done:
			break
		frames_waited += 1
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	var res: Dictionary = holder["res"]
	check(bool(res["ok"]), "convert ok (%s)" % res["error"])
	if not bool(res["ok"]):
		return
	check(frames_waited > 0, "convert did not block the main thread")
	var prog: Array = holder["progress"]
	check(prog.size() >= 2 and is_equal_approx(prog[prog.size() - 1], 1.0), "progress reaches 1.0 (%s)" % str(prog))
	var mono := true
	for i in range(1, prog.size()):
		if prog[i] < prog[i - 1] - 0.0001:
			mono = false
	check(mono, "progress is monotonic")
	var file := str(res["file"])
	check(file == "test-loop-30x20.dmcv" or file.ends_with(".dmcv"), "file name inside dest (%s)" % file)
	check(not file.contains("/") and FileAccess.file_exists(dest.path_join(file)), "file exists in dest_dir")
	var meta: Dictionary = res["meta"]
	check(int(meta["w"]) == 320 and int(meta["h"]) == 180, "meta: original size")
	check(int(meta["frame_w"]) == 160 and int(meta["frame_h"]) == 90, "meta: capped frame size")
	check(is_equal_approx(float(meta["fps"]), 10.0), "meta: capped fps")
	check(absi(int(meta["frames"]) - 20) <= 1, "meta: frames (%s)" % meta["frames"])
	check(absf(float(meta["duration"]) - 2.0) < 0.15, "meta: duration")
	check(str(meta["original_name"]) == "Test Loop (30x20).mp4", "meta: original_name")
	check(bool(meta["has_audio"]) and FileAccess.file_exists(dest.path_join(str(meta["audio_file"]))), "meta: audio extracted (%s)" % meta["audio_file"])
	for leftover in DirAccess.get_files_at(dest):
		check(not leftover.contains(".part"), "no temp files left (%s)" % leftover)
	var playable := dest.path_join(file)
	check(VideoTools.companion_files(playable).size() == 2, "companion_files with audio")
	var poster := VideoTools.poster(playable)
	check(poster != null and poster.get_size() == Vector2i(160, 90), "poster of the converted file")
	# converting the same source again never overwrites
	var res2 := VideoTools.convert(src, dest, {"max_width": 160, "max_fps": 10, "audio": false})
	check(bool(res2["ok"]) and str(res2["file"]) != file, "second conversion gets a unique name (%s)" % res2["file"])
	check(not bool((res2["meta"] as Dictionary)["has_audio"]), "audio = false skips the audio track")
	# webm source
	var wsrc := _dir.path_join("cave.webm")
	if VideoTools.has_encoder("libvpx") and make_video(wsrc, "200x120", 1.0, false, 20):
		var wres := VideoTools.convert(wsrc, dest)
		check(bool(wres["ok"]), "webm converts (%s)" % wres["error"])
		if bool(wres["ok"]):
			var wm: Dictionary = wres["meta"]
			check(int(wm["frame_w"]) == 200 and int(wm["frames"]) >= 18 and int(wm["frames"]) <= 21, "webm meta (%s)" % str(wm))

	# ---------------- playback
	var pb := VideoPlayback.new()
	add_child(pb)
	check(pb.open(playable), "playback: open")
	var tex := pb.get_texture()
	check(tex != null and pb.get_video_size() == Vector2i(160, 90), "playback: texture + size")
	check(pb.get_display_size() == Vector2i(320, 180), "playback: display size = original")
	check(pb.get_frame_count() == int(meta["frames"]) and is_equal_approx(pb.get_fps(), 10.0), "playback: frames/fps")
	check(pb.get_frame() == 0 and not pb.is_playing(), "playback: starts paused on frame 0")
	check(pb.has_audio(), "playback: has_audio")
	if tex != null and not App.is_headless():
		check(Vector2i(tex.get_size()) == Vector2i(160, 90), "playback: texture size")
	# deterministic stepping: drive the clock by hand
	pb.play()
	pb.set_process(false)
	check(pb.is_playing(), "playback: playing")
	pb.advance(0.35)                                   # playhead at frame 3
	await _wait_frames(pb, func() -> bool:
		pb.advance(0.0)
		return pb.get_frame() == 3)
	check(pb.get_frame() == 3, "playback: frame index advances to 3 (got %d)" % pb.get_frame())
	check(absf(pb.get_position() - 0.35) < 0.001, "playback: position")
	pb.advance(0.1)
	await _wait_frames(pb, func() -> bool:
		pb.advance(0.0)
		return pb.get_frame() == 4)
	check(pb.get_frame() == 4, "playback: next frame (got %d)" % pb.get_frame())
	check(pb.get_texture() == tex, "playback: texture object is stable")
	# big jump (late): frames are skipped, the playhead never drifts
	pb.advance(1.2)                                    # 1.65 s -> frame 16
	await _wait_frames(pb, func() -> bool:
		pb.advance(0.0)
		return pb.get_frame() == 16)
	check(pb.get_frame() == 16, "playback: skips to frame 16 (got %d)" % pb.get_frame())
	check(int(pb.get_stats()["skipped"]) >= 10, "playback: skipped frames are counted")
	# loop: 1.65 + 0.6 = 2.25 s -> loop 1, frame 2
	pb.advance(0.6)
	await _wait_frames(pb, func() -> bool:
		pb.advance(0.0)
		return pb.get_frame() == 2)
	check(pb.get_frame() == 2 and pb.get_loop_count() == 1, "playback: loops seamlessly (frame %d, loops %d)" % [pb.get_frame(), pb.get_loop_count()])
	check(absf(pb.get_position() - 0.25) < 0.01, "playback: position wraps (%s)" % pb.get_position())
	check(int(pb.get_stats()["buffered"]) <= VideoPlayback.AHEAD, "playback: buffer bounded")
	# pause freezes
	pb.pause()
	var fr := pb.get_frame()
	pb.advance(0.5)
	check(not pb.is_playing() and pb.get_frame() == fr, "playback: pause freezes")
	pb.seek(1.0)
	check(pb.get_frame() == 10, "playback: seek while paused (got %d)" % pb.get_frame())
	pb.stop()
	check(pb.get_frame() == 0 and pb.get_position() == 0.0, "playback: stop rewinds")
	# real-time run through _process
	pb.set_process(true)
	pb.play()
	await _wait_frames(pb, func() -> bool: return pb.get_frame() >= 3, 3000)
	check(pb.get_frame() >= 3, "playback: real-time playback advances (frame %d)" % pb.get_frame())
	# not looping: ends on the last frame and emits finished
	pb.stop()
	pb.loop = false
	var fin := {"n": 0}
	pb.finished.connect(func() -> void: fin["n"] += 1)
	pb.play()
	pb.set_process(false)
	pb.advance(5.0)
	await _wait_frames(pb, func() -> bool:
		pb.advance(0.0)
		return fin["n"] > 0)
	check(fin["n"] == 1 and not pb.is_playing(), "playback: finished emitted once (%d)" % fin["n"])
	check(pb.get_frame() == pb.get_frame_count() - 1, "playback: holds the last frame (%d)" % pb.get_frame())
	# leaving the tree stops the decoder threads, re-entering resumes
	pb.loop = true
	pb.play()
	remove_child(pb)
	add_child(pb)
	check(pb.is_playing(), "playback: survives re-parenting")
	pb.close()
	check(not pb.is_open() and not pb.is_playing() and pb.get_texture() == tex, "playback: close keeps the texture object")
	pb.queue_free()


func _test_cancel() -> void:
	var src := _dir.path_join("long.mp4")
	if not make_video(src, "640x360", 20.0, false):
		check(false, "could not generate the long test video")
		return
	var dest := _dir.path_join("cancel")
	var calls := {"n": 0}
	var t := Time.get_ticks_msec()
	var res := VideoTools.convert(src, dest, {"cancel": func() -> bool:
		calls["n"] += 1
		return true})
	check(not bool(res["ok"]) and bool(res.get("cancelled", false)), "cancel: reported (%s)" % str(res))
	check(calls["n"] >= 1, "cancel: callable polled")
	check(str(res["error"]) == VideoTools.ERR_CANCELLED, "cancel: message")
	check(DirAccess.get_files_at(dest).is_empty(), "cancel: no files left (%s)" % str(DirAccess.get_files_at(dest)))
	print("video_test: cancel took %d ms" % (Time.get_ticks_msec() - t))


func _test_bad_source() -> void:
	var src := _dir.path_join("broken.mp4")
	var f := FileAccess.open(src, FileAccess.WRITE)
	f.store_string("this is not a video at all")
	f.close()
	var dest := _dir.path_join("bad")
	var res := VideoTools.convert(src, dest)
	check(not bool(res["ok"]) and not str(res["error"]).is_empty(), "bad source: error (%s)" % res["error"])
	check(not bool(res.get("cancelled", false)), "bad source: not a cancel")
	check(DirAccess.get_files_at(dest).is_empty(), "bad source: nothing written")
	res = VideoTools.convert(_dir.path_join("missing.mp4"), dest)
	check(not bool(res["ok"]) and str(res["error"]).contains("not found"), "missing source: error")
