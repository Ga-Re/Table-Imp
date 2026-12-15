extends Node
## Video benchmark (not part of the regular test run). Needs DMC_VIDEO_BENCH=<folder with src_*.mp4>.
##   headless (convert + raw decode cost):
##     DMC_VIDEO_BENCH=/dir tools/godot.sh -s res://tools/test.gd -- res://tests/video_bench.gd
##   windowed (real playback: upload cost, skipped frames, frame times), after the headless run:
##     DMC_VIDEO_BENCH=/dir tools/shot.sh dashboard /tmp/dmc-shots-video/bench.png 5 '{}' res://tests/video_bench.gd

var failures := 0


func run() -> void:
	var dir := OS.get_environment("DMC_VIDEO_BENCH")
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		print("video_bench: set DMC_VIDEO_BENCH to a folder with src_*.mp4 - skipped")
		return
	var out := dir.path_join("out")
	if App.is_headless():
		_convert_all(dir, out)
	else:
		await _play_all(out)


func _convert_all(dir: String, out: String) -> void:
	for f in DirAccess.get_files_at(dir):
		if not f.begins_with("src_") or not VideoTools.is_video(f):
			continue
		for cfg: Array in [[1920, 0.8], [2560, 0.8], [3840, 0.8], [2560, 0.6]]:
			var max_w: int = cfg[0]
			var info := VideoTools.probe(dir.path_join(f))
			if int(info["w"]) < max_w and max_w != 1920:
				continue
			var dest := out.path_join("%s_w%d_q%d" % [f.get_basename(), max_w, int(cfg[1] * 100)])
			if DirAccess.dir_exists_absolute(dest) and not DirAccess.get_files_at(dest).is_empty():
				continue
			var t := Time.get_ticks_msec()
			var res := VideoTools.convert(dir.path_join(f), dest, {"max_width": max_w, "quality": cfg[1]})
			var ms := Time.get_ticks_msec() - t
			if not bool(res["ok"]):
				print("BENCH convert FAILED %s: %s" % [f, res["error"]])
				continue
			var meta: Dictionary = res["meta"]
			var path := dest.path_join(str(res["file"]))
			var bytes := FileAccess.open(path, FileAccess.READ).get_length()
			# raw single-thread decode cost
			var vi := VideoTools.read_info(path)
			var offs: PackedInt64Array = vi["offsets"]
			var fa := FileAccess.open(path, FileAccess.READ)
			var n := mini(30, int(vi["frames"]))
			var t0 := Time.get_ticks_usec()
			var img := Image.new()
			for i in n:
				fa.seek(offs[i])
				img.load_jpg_from_buffer(fa.get_buffer(offs[i + 1] - offs[i]))
			var dec := (Time.get_ticks_usec() - t0) / 1000.0 / n
			t0 = Time.get_ticks_usec()
			for i in 5:
				var c: Image = img.duplicate()
				c.generate_mipmaps()
			var mip := (Time.get_ticks_usec() - t0) / 1000.0 / 5.0
			print("BENCH convert %s -> %dx%d q%.1f: %.1f s for %.1f s video, %.1f MB (%.0f kB/frame, %.1f MB/s) | decode %.2f ms/frame, mipmaps +%.2f ms" % [
				f, meta["frame_w"], meta["frame_h"], cfg[1], ms / 1000.0, meta["duration"], bytes / 1048576.0,
				bytes / 1024.0 / float(meta["frames"]), bytes / 1048576.0 / float(meta["duration"]), dec, mip])


func _play_all(out: String) -> void:
	var host := TextureRect.new()
	host.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	host.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(host)
	var only := OS.get_environment("DMC_VIDEO_BENCH_ONLY")
	var paths: PackedStringArray = []
	var dirs := DirAccess.get_directories_at(out)
	dirs.sort()
	for d in dirs:
		if not only.is_empty() and not d.contains(only):
			continue
		for f in DirAccess.get_files_at(out.path_join(d)):
			if VideoTools.is_playable(f):
				paths.append(out.path_join(d).path_join(f))
	for path in paths:
		for variant: Array in [[true, true], [false, true], [false, false]]:
			var pb := VideoPlayback.new()
			pb.mipmaps = variant[0]
			pb.upload_rgba = variant[1]
			add_child(pb)
			if not pb.open(path):
				print("BENCH play FAILED " + path)
				continue
			host.texture = pb.get_texture()
			pb.play()
			for i in 12:
				await get_tree().process_frame
			pb.get_stats(true)
			var worst := 0.0
			var total := 0.0
			var frames := 0
			var last := Time.get_ticks_usec()
			var t_end := last + 1300000
			while Time.get_ticks_usec() < t_end:
				await get_tree().process_frame
				var now := Time.get_ticks_usec()
				var dt := (now - last) / 1000.0
				last = now
				worst = maxf(worst, dt)
				total += dt
				frames += 1
			var st := pb.get_stats()
			print("BENCH play %s mip=%s rgba=%s %dx%d @%.0f fps: app %.1f fps (worst frame %.1f ms) | shown %d, skipped %d, decode %.2f ms/frame/thread, upload %.2f ms" % [
				path.get_base_dir().get_file(), variant[0], variant[1], pb.get_video_size().x, pb.get_video_size().y, pb.get_fps(),
				frames * 1000.0 / total, worst, st["shown"], st["skipped"], st["decode_ms"], st["upload_ms"]])
			pb.queue_free()
			await get_tree().process_frame
	host.queue_free()
