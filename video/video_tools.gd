class_name VideoTools
extends RefCounted
## Video support for animated maps (mp4 / webm / mov / mkv / avi / ogv).
##
## Godot itself only plays Ogg Theora (and Homebrew's ffmpeg ships without a Theora encoder), so
## every video is converted ONCE on import with the user's ffmpeg into the app's own playable
## format and cached inside the library collection:
##
##   <name>.dmcv   Motion-JPEG frame stream (constant frame rate, capped size) + frame index
##   <name>.mp3    optional audio track (or .ogg, depending on the installed ffmpeg), same folder
##
## .dmcv layout (little endian):
##   [JPEG frame 0][JPEG frame 1] ... [JPEG frame N-1]
##   index   (N + 1) x u64   byte offset of every frame, last entry = end of the last frame
##   meta    UTF-8 JSON      {w, h, frame_w, frame_h, fps, frames, duration, has_audio, audio_file, ...}
##   footer  28 bytes        u64 index_offset, u32 frame_count, u32 meta_len, u32 version, "DMCVIDEO"
## The file starts with a plain JPEG, so the poster needs no ffmpeg; playback (VideoPlayback) reads
## single frames by offset and never loads the whole file.
##
## Library contract: a video is a library item of kind "video" (category "map_video"),
##   item.file  = the converted, playable file inside the collection (as returned by convert())
##   item.meta  = {w, h, fps, duration, frames, has_audio, audio_file, original_name, frame_w, frame_h}
##                w / h = size of the ORIGINAL video (map space), frame_w / frame_h = stored frames
## Playback: VideoPlayback (video/video_playback.gd).
##
## Videos can also become ANIMATED PICTURES (tokens, condition effects): convert_anim() writes the app's canonical
## animated WebP (AnimWebP) from ffmpeg's raw RGBA frames – no .dmcv, no ffmpeg needed later (packages carry the
## WebP). VP8 / VP9 alpha needs ffmpeg's libvpx decoders before -i; without them the transparency is lost
## (result alpha_lost = true).

const EXTENSIONS := ["mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]

## Extension of the playable container produced by convert().
const PLAYABLE_EXT := "dmcv"
## App setting with a user chosen ffmpeg binary (checked first).
const SETTING_KEY := "ffmpeg_path"
const MAGIC := "DMCVIDEO"
const VERSION := 1
const FOOTER_SIZE := 28

## Defaults measured on Apple Silicon (see video/README.md): a noisy worst-case 1440p30 stream
## decodes in ~15-20 ms per frame on each of the two decoder threads (budget 66 ms) and uploads in
## < 1 ms on the main thread, so the map keeps 60 fps. 4K frames (~40 ms decode, 50 MB/s on disk)
## leave no headroom, hence the 2560 px cap.
const DEFAULT_MAX_WIDTH := 2560
const DEFAULT_MAX_FPS := 30.0
const DEFAULT_QUALITY := 0.8

## English source text; shown translated through install_hint().
const ERR_NO_FFMPEG := "ffmpeg was not found. Video maps need ffmpeg for conversion – please install it (Terminal: “brew install ffmpeg”) or set its path in the settings."
const ERR_CANCELLED := "Conversion cancelled."     # English source text, translated where it is returned

## Tests / tools: set to a path to force a binary, to "" to simulate a missing ffmpeg, null = auto.
static var forced_path: Variant = null

static var _mutex := Mutex.new()
static var _found := ""
static var _found_checked := false
static var _found_setting := ""
static var _encoders: Dictionary = {}       # ffmpeg path -> encoder list text
static var _decoders: Dictionary = {}       # ffmpeg path -> decoder list text
static var _cancelled: Dictionary = {}      # src path -> true


static func is_video(path: String) -> bool:
	return EXTENSIONS.has(path.get_extension().to_lower())


## True for a file produced by convert().
static func is_playable(path: String) -> bool:
	return path.get_extension().to_lower() == PLAYABLE_EXT

# ================================================================ ffmpeg discovery

## Absolute path of a usable ffmpeg binary, "" if none was found (UI then explains how to install it).
## Order: App setting "ffmpeg_path", /opt/homebrew/bin, /usr/local/bin, /opt/local/bin, PATH; on Windows PATH, then where winget,
## Scoop and Chocolatey put it (a running app does not learn of a PATH that has changed).
static func ffmpeg_path() -> String:
	if forced_path != null:
		return str(forced_path)
	var setting := _setting_path()
	_mutex.lock()
	if _found_checked and setting == _found_setting and (_found.is_empty() or FileAccess.file_exists(_found)):
		var cached := _found
		_mutex.unlock()
		return cached
	_mutex.unlock()
	var exe := "ffmpeg.exe" if OS.get_name() == "Windows" else "ffmpeg"
	var cands: Array[String] = []
	if not setting.is_empty():
		cands.append(setting)
		cands.append(setting.path_join(exe))        # a folder was chosen
	if OS.get_name() != "Windows":
		for d: String in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]:
			cands.append(d.path_join(exe))
	var sep := ";" if OS.get_name() == "Windows" else ":"
	for d in OS.get_environment("PATH").split(sep, false):
		cands.append(d.replace("\\", "/").path_join(exe) if OS.get_name() == "Windows" else d.path_join(exe))
	if OS.get_name() == "Windows":
		cands.append_array(windows_places(Platform.env_dir("LOCALAPPDATA"), Platform.home(), Platform.env_dir("ProgramData")))
	var found := ""
	for c in cands:
		if FileAccess.file_exists(c) and not DirAccess.dir_exists_absolute(c):
			found = c
			break
	_mutex.lock()
	_found = found
	_found_setting = setting
	_found_checked = true
	_mutex.unlock()
	return found


static func windows_places(local: String, home: String, program_data: String) -> Array[String]:
	var out: Array[String] = [local.path_join("Microsoft/WinGet/Links/ffmpeg.exe"), home.path_join("scoop/shims/ffmpeg.exe"), program_data.path_join("chocolatey/bin/ffmpeg.exe")]
	var packages := local.path_join("Microsoft/WinGet/Packages")
	if DirAccess.dir_exists_absolute(packages):
		for d in DirAccess.get_directories_at(packages):
			if d.contains("FFmpeg"):
				out.append(packages.path_join(d).path_join("bin/ffmpeg.exe"))
				for sub in DirAccess.get_directories_at(packages.path_join(d)):
					out.append(packages.path_join(d).path_join(sub).path_join("bin/ffmpeg.exe"))
	return out


static func has_ffmpeg() -> bool:
	return not ffmpeg_path().is_empty()


## Explanation for the UI when ffmpeg is missing (in the active language).
static func install_hint() -> String:
	return T(ERR_NO_FFMPEG)


static var _tr_lang := ""
static var _tr_map: Dictionary = {}
static var _tr_mutex := Mutex.new()


## Thread-safe I18n.t() (probe / convert run on worker threads): looks the English source string up
## in the video catalog of the active language without touching the TranslationServer.
static func T(text: String) -> String:
	var lang := I18n.language
	_tr_mutex.lock()
	if _tr_lang != lang:
		# every translation of the language (language package + source catalogs), read once per language
		_tr_map = I18n.catalog(lang) if lang != I18n.DEFAULT or not Platform.mac_keys() else {}
		_tr_lang = lang
	var out := str(_tr_map.get(text, text))
	_tr_mutex.unlock()
	if out == text:
		var i := text.find("##")
		if i >= 0:
			return text.substr(0, i)
	return out


## Forget the cached discovery result (after the user installed ffmpeg or changed the setting).
static func refresh() -> void:
	_mutex.lock()
	_found_checked = false
	_encoders.clear()
	_decoders.clear()
	_mutex.unlock()


static func _setting_path() -> String:
	# plain dictionary read: safe from worker threads
	return str(App.settings.get(SETTING_KEY, "")).strip_edges()


static func _ffprobe_path(ffmpeg: String) -> String:
	var p := ffmpeg.get_base_dir().path_join("ffprobe.exe" if OS.get_name() == "Windows" else "ffprobe")
	return p if FileAccess.file_exists(p) else ""


## BLOCKING (first call per binary). True if the ffmpeg build has the given encoder.
static func has_encoder(name: String, ffmpeg: String = "") -> bool:
	if ffmpeg.is_empty():
		ffmpeg = ffmpeg_path()
	if ffmpeg.is_empty():
		return false
	_mutex.lock()
	var known: bool = _encoders.has(ffmpeg)
	var text := str(_encoders.get(ffmpeg, ""))
	_mutex.unlock()
	if not known:
		var out: Array = []
		OS.execute(ffmpeg, ["-hide_banner", "-encoders"], out, true)
		text = "\n".join(PackedStringArray(out))
		_mutex.lock()
		_encoders[ffmpeg] = text
		_mutex.unlock()
	for line in text.split("\n"):
		var parts := line.strip_edges().split(" ", false)
		if parts.size() >= 2 and parts[1] == name:
			return true
	return false

## BLOCKING (first call per binary). True if the ffmpeg build has the given decoder (e.g. "libvpx-vp9").
static func has_decoder(name: String, ffmpeg: String = "") -> bool:
	if ffmpeg.is_empty():
		ffmpeg = ffmpeg_path()
	if ffmpeg.is_empty():
		return false
	_mutex.lock()
	var known: bool = _decoders.has(ffmpeg)
	var text := str(_decoders.get(ffmpeg, ""))
	_mutex.unlock()
	if not known:
		var out: Array = []
		OS.execute(ffmpeg, ["-hide_banner", "-decoders"], out, true)
		text = "\n".join(PackedStringArray(out))
		_mutex.lock()
		_decoders[ffmpeg] = text
		_mutex.unlock()
	for line in text.split("\n"):
		var parts := line.strip_edges().split(" ", false)
		if parts.size() >= 2 and parts[1] == name:
			return true
	return false

# ================================================================ probing

## BLOCKING. {ok, error, w, h, fps, duration, has_audio} of a source video (display size, i.e.
## rotation applied). Uses ffprobe when it sits next to ffmpeg, otherwise parses `ffmpeg -i`.
static func probe(src: String) -> Dictionary:
	var ffmpeg := ffmpeg_path()
	if ffmpeg.is_empty():
		return _probe_result(false, install_hint())
	if not FileAccess.file_exists(src):
		return _probe_result(false, T("File not found: %s") % src.get_file())
	var res := {}
	var ffprobe := _ffprobe_path(ffmpeg)
	if not ffprobe.is_empty():
		var out: Array = []
		var code := OS.execute(ffprobe, ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", src], out, false)
		if code == 0 and not out.is_empty():
			res = parse_ffprobe_json(str(out[0]))
	if not bool(res.get("ok", false)):
		var out2: Array = []
		OS.execute(ffmpeg, ["-hide_banner", "-nostdin", "-i", src], out2, true)
		res = parse_ffmpeg_info("\n".join(PackedStringArray(out2)))
	if not bool(res.get("ok", false)):
		res["error"] = T("“%s” contains no readable video.") % src.get_file()
	return res


static func _probe_result(ok: bool, error: String = "") -> Dictionary:
	return {"ok": ok, "error": error, "w": 0, "h": 0, "fps": 0.0, "duration": 0.0, "has_audio": false, "codec": "", "alpha": false}


## Pixel formats with an alpha channel (ffmpeg names).
static func pix_fmt_has_alpha(fmt: String) -> bool:
	var f := fmt.to_lower()
	return f.begins_with("yuva") or f.begins_with("gbrap") or f.begins_with("ya") or f in ["rgba", "bgra", "argb", "abgr", "rgba64le", "rgba64be", "bgra64le", "bgra64be", "pal8"]


static func _ratio(s: String) -> float:
	var parts := s.split("/")
	if parts.size() == 2:
		var d := parts[1].to_float()
		return parts[0].to_float() / d if d > 0.0 else 0.0
	return s.to_float()


## Pure: parse `ffprobe -print_format json -show_format -show_streams` output.
static func parse_ffprobe_json(text: String) -> Dictionary:
	var res := _probe_result(false)
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return res
	var data: Dictionary = json.data
	var streams: Variant = (data as Dictionary).get("streams", [])
	if not (streams is Array):
		return res
	var dur := 0.0
	var fmt: Variant = (data as Dictionary).get("format", {})
	if fmt is Dictionary:
		dur = str((fmt as Dictionary).get("duration", "0")).to_float()
	var have_video := false
	for s: Variant in streams:
		if not (s is Dictionary):
			continue
		var st: Dictionary = s
		var type := str(st.get("codec_type", ""))
		if type == "audio":
			res["has_audio"] = true
		elif type == "video" and not have_video:
			var disp: Variant = st.get("disposition", {})
			if disp is Dictionary and int((disp as Dictionary).get("attached_pic", 0)) == 1:
				continue        # cover art, not a video track
			var w := int(st.get("width", 0))
			var h := int(st.get("height", 0))
			if w <= 0 or h <= 0:
				continue
			have_video = true
			var rot := 0
			var tags: Variant = st.get("tags", {})
			if tags is Dictionary and (tags as Dictionary).has("rotate"):
				rot = int(str((tags as Dictionary)["rotate"]).to_float())
			var side: Variant = st.get("side_data_list", [])
			if side is Array:
				for sd: Variant in side:
					if sd is Dictionary and (sd as Dictionary).has("rotation"):
						rot = int(str((sd as Dictionary)["rotation"]).to_float())
			if absi(rot) % 180 == 90:
				var t := w
				w = h
				h = t
			res["w"] = w
			res["h"] = h
			res["codec"] = str(st.get("codec_name", ""))
			# VP8 / VP9 keep alpha in a side stream: only the tag tells (the JSON key is lower case)
			var alpha_tag := tags is Dictionary and (str((tags as Dictionary).get("alpha_mode", (tags as Dictionary).get("ALPHA_MODE", ""))) == "1")
			res["alpha"] = alpha_tag or pix_fmt_has_alpha(str(st.get("pix_fmt", "")))
			var fps := _ratio(str(st.get("avg_frame_rate", "0")))
			if fps <= 0.0 or fps > 240.0:
				fps = _ratio(str(st.get("r_frame_rate", "0")))
			res["fps"] = fps if fps > 0.0 and fps <= 240.0 else 0.0
			var sdur := str(st.get("duration", "0")).to_float()
			if sdur > 0.0:
				dur = sdur if dur <= 0.0 else minf(dur, sdur) if sdur > dur * 0.5 else dur
	res["duration"] = dur
	res["ok"] = have_video
	return res


## Pure: parse the banner `ffmpeg -i file` prints on stderr.
static func parse_ffmpeg_info(text: String) -> Dictionary:
	var res := _probe_result(false)
	var re_dur := RegEx.create_from_string("Duration:\\s*(\\d+):(\\d+):(\\d+(?:\\.\\d+)?)")
	var m := re_dur.search(text)
	if m != null:
		res["duration"] = m.get_string(1).to_float() * 3600.0 + m.get_string(2).to_float() * 60.0 + m.get_string(3).to_float()
	var re_size := RegEx.create_from_string("[ ,](\\d{2,5})x(\\d{2,5})[ ,\\[\\n]")
	var re_fps := RegEx.create_from_string("(\\d+(?:\\.\\d+)?)\\s*fps")
	var re_tbr := RegEx.create_from_string("[ ,](\\d+(?:\\.\\d+)?) tbr")
	var re_rot := RegEx.create_from_string("rotation of (-?\\d+(?:\\.\\d+)?) degrees")
	var have_video := false
	var lines := text.split("\n")
	for i in lines.size():
		var line := lines[i]
		if not line.contains("Stream #"):
			if have_video and int(res["w"]) > 0:
				var r := re_rot.search(line)
				if r != null and absi(int(r.get_string(1).to_float())) % 180 == 90 and not res.has("_rot"):
					res["_rot"] = true
					var t: int = res["w"]
					res["w"] = res["h"]
					res["h"] = t
			continue
		if line.contains("Audio:"):
			res["has_audio"] = true
		elif line.contains("Video:") and not have_video and not line.contains("attached pic"):
			var sm := re_size.search(line + "\n")
			if sm == null:
				continue
			have_video = true
			res["w"] = sm.get_string(1).to_int()
			res["h"] = sm.get_string(2).to_int()
			var cm := RegEx.create_from_string("Video:\\s*([a-z0-9_]+)").search(line)
			if cm != null:
				res["codec"] = cm.get_string(1)
			res["alpha"] = line.contains("yuva") or line.contains("rgba") or line.contains("argb") or line.contains("bgra")
			var fm := re_fps.search(line)
			if fm == null:
				fm = re_tbr.search(line)
			if fm != null:
				var fps := fm.get_string(1).to_float()
				res["fps"] = fps if fps <= 240.0 else 0.0
	res.erase("_rot")
	res["ok"] = have_video
	return res

# ================================================================ conversion

## Ask a running convert(src, ...) to stop (thread-safe). It returns {ok = false, cancelled = true}.
static func cancel(src: String) -> void:
	_mutex.lock()
	_cancelled[src] = true
	_mutex.unlock()


static func _is_cancelled(src: String, opts: Dictionary) -> bool:
	_mutex.lock()
	var c: bool = _cancelled.has(src)
	_mutex.unlock()
	if c:
		return true
	var cb: Variant = opts.get("cancel")
	if cb is Callable and (cb as Callable).is_valid():
		return bool((cb as Callable).call())
	return false


## Frame size the converter stores for a source of w x h (longest side capped, even numbers).
static func target_size(w: int, h: int, max_side: int) -> Vector2i:
	if w <= 0 or h <= 0:
		return Vector2i.ZERO
	var k := minf(1.0, float(max_side) / float(maxi(w, h)))
	var tw := maxi(2, int(round(w * k / 2.0)) * 2)
	var th := maxi(2, int(round(h * k / 2.0)) * 2)
	return Vector2i(tw, th)


## 0..1 -> mjpeg -q:v (2 = best ... 12 = small).
static func jpeg_q(quality: float) -> int:
	return clampi(int(round(lerpf(12.0, 2.0, clampf(quality, 0.0, 1.0)))), 2, 31)


static func _fail(error: String, cancelled: bool = false) -> Dictionary:
	return {"ok": false, "error": error, "file": "", "meta": {}, "cancelled": cancelled}


static func _report(progress: Callable, f: float) -> void:
	if progress.is_valid():
		progress.call(clampf(f, 0.0, 1.0))


static func _unique_base(dest_dir: String, base: String) -> String:
	var name := base
	var n := 2
	while FileAccess.file_exists(dest_dir.path_join(name + "." + PLAYABLE_EXT)):
		name = "%s-%d" % [base, n]
		n += 1
	return name


## BLOCKING — call on a worker thread. Converts `src` into the playable format inside `dest_dir`.
## opts: max_width (longest side, default 2560), max_fps (default 30), quality (0..1, default 0.8),
##       audio (default true: keep the audio track as a separate file), cancel (Callable -> bool,
##       polled about twice per second; see also VideoTools.cancel(src))
## progress: optional Callable(fraction: float) called from the worker thread.
## Returns {ok: bool, error: String, file: String (file NAME inside dest_dir), meta: Dictionary,
##          cancelled: bool}
static func convert(src: String, dest_dir: String, opts: Dictionary = {}, progress: Callable = Callable()) -> Dictionary:
	_mutex.lock()
	_cancelled.erase(src)
	_mutex.unlock()
	var ffmpeg := ffmpeg_path()
	if ffmpeg.is_empty():
		return _fail(install_hint())
	if not FileAccess.file_exists(src):
		return _fail(T("File not found: %s") % src.get_file())
	if DirAccess.make_dir_recursive_absolute(dest_dir) != OK and not DirAccess.dir_exists_absolute(dest_dir):
		return _fail(T("The destination folder cannot be created: %s") % dest_dir)
	_report(progress, 0.0)
	var info := probe(src)
	if not bool(info.get("ok", false)):
		return _fail(str(info.get("error", T("The video cannot be read."))))
	var max_side := maxi(64, int(opts.get("max_width", DEFAULT_MAX_WIDTH)))
	var max_fps := clampf(float(opts.get("max_fps", DEFAULT_MAX_FPS)), 1.0, 60.0)
	var q := jpeg_q(float(opts.get("quality", DEFAULT_QUALITY)))
	var src_fps := float(info["fps"])
	var fps := max_fps if src_fps <= 0.0 else minf(src_fps, max_fps)
	fps = snappedf(fps, 0.001)
	var size := target_size(int(info["w"]), int(info["h"]), max_side)
	var duration := float(info["duration"])

	var slug := Store.slugify(src.get_file().get_basename())
	if slug.is_empty():
		slug = "video"
	var base := _unique_base(dest_dir, slug)
	var tmp := dest_dir.path_join(".%s.%s.part" % [base, Store.new_id()])
	var want_audio := bool(opts.get("audio", true)) and bool(info["has_audio"])
	var audio_ext := ""
	var audio_args: PackedStringArray = []
	if want_audio:
		if has_encoder("libmp3lame", ffmpeg):
			audio_ext = "mp3"
			audio_args = ["-c:a", "libmp3lame", "-q:a", "4"]
		elif has_encoder("libvorbis", ffmpeg):
			audio_ext = "ogg"
			audio_args = ["-c:a", "libvorbis", "-q:a", "4"]
		elif has_encoder("vorbis", ffmpeg):
			audio_ext = "ogg"
			audio_args = ["-c:a", "vorbis", "-strict", "-2", "-ac", "2", "-b:a", "128k"]
		else:
			want_audio = false
	var audio_tmp := "%s.audio.%s" % [tmp, audio_ext] if want_audio else ""

	var args: PackedStringArray = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-nostats",
		"-progress", "pipe:1", "-i", src,
		"-map", "0:v:0", "-an", "-sn", "-dn",
		"-vf", "fps=%s,scale=%d:%d:flags=bicubic,format=yuvj420p" % [str(fps), size.x, size.y],
		"-c:v", "mjpeg", "-q:v", str(q), "-f", "mjpeg", tmp]
	if want_audio:
		args.append_array(["-map", "0:a:0", "-vn", "-sn", "-dn", "-ar", "44100"])
		args.append_array(audio_args)
		args.append_array(["-f", "mp3" if audio_ext == "mp3" else "ogg", audio_tmp])

	var run := _run_ffmpeg(ffmpeg, args, src, opts, duration, progress)
	if not bool(run["ok"]):
		_remove(tmp)
		_remove(audio_tmp)
		if bool(run["cancelled"]):
			return _fail(T(ERR_CANCELLED), true)
		var detail := str(run["error"]).strip_edges()
		if detail.length() > 300:
			detail = detail.substr(detail.length() - 300)
		if detail.is_empty():
			return _fail(T("ffmpeg could not convert “%s”.") % src.get_file())
		return _fail(T("ffmpeg could not convert “%s”: %s") % [src.get_file(), detail])

	_report(progress, 0.95)
	var offsets := index_mjpeg(tmp)
	var frames := offsets.size() - 1
	if frames < 1:
		_remove(tmp)
		_remove(audio_tmp)
		return _fail(T("“%s” contains no video frames.") % src.get_file())
	var first := _read_range(tmp, offsets[0], offsets[1])
	var img := Image.new()
	if img.load_jpg_from_buffer(first) != OK or img.is_empty():
		_remove(tmp)
		_remove(audio_tmp)
		return _fail(T("The converted video cannot be read."))
	var audio_file := ""
	if want_audio and FileAccess.file_exists(audio_tmp) and _file_size(audio_tmp) > 256:
		audio_file = "%s.%s" % [base, audio_ext]
		if Store.move(audio_tmp, dest_dir.path_join(audio_file)) != OK:
			audio_file = ""
	_remove(audio_tmp)
	var meta := {
		"w": int(info["w"]), "h": int(info["h"]),
		"frame_w": img.get_width(), "frame_h": img.get_height(),
		"fps": fps, "frames": frames, "duration": float(frames) / fps,
		"has_audio": not audio_file.is_empty(), "audio_file": audio_file,
		"original_name": src.get_file(),
	}
	if not write_trailer(tmp, offsets, meta):
		_remove(tmp)
		if not audio_file.is_empty():
			_remove(dest_dir.path_join(audio_file))
		return _fail(T("The video file cannot be written."))
	var file := "%s.%s" % [base, PLAYABLE_EXT]
	if Store.move(tmp, dest_dir.path_join(file)) != OK:
		_remove(tmp)
		if not audio_file.is_empty():
			_remove(dest_dir.path_join(audio_file))
		return _fail(T("The video file cannot be saved: %s") % dest_dir)
	_report(progress, 1.0)
	return {"ok": true, "error": "", "file": file, "meta": meta, "cancelled": false}


## Animated pictures from videos: longest side, frames, frame rate and WebP quality of convert_anim().
const ANIM_MAX_SIDE := 512
const ANIM_MAX_FRAMES := 240
const ANIM_MAX_FPS := 24.0
const ANIM_MIN_FPS := 8.0
const ANIM_QUALITY := 0.88
## Raw RGBA frames of a running convert_anim (up to ~250 MB) live in the app's cache, never in the library.
const ANIM_TMP_SUBDIR := "video_tmp"
const ANIM_TMP_STALE_SEC := 15 * 60     # older raw files are left over from a crash (an export writes continuously)


## Frame size of an animated picture made from a w x h video (longest side capped; any size, rawvideo needs no even
## numbers).
static func anim_size(w: int, h: int, max_side: int = ANIM_MAX_SIDE) -> Vector2i:
	if w <= 0 or h <= 0:
		return Vector2i.ZERO
	var k := minf(1.0, float(max_side) / float(maxi(w, h)))
	return Vector2i(maxi(1, roundi(w * k)), maxi(1, roundi(h * k)))


## Frame rate for an animated picture: the source's (at most max_fps), lowered for long clips so that max_frames
## cover them, never below ANIM_MIN_FPS (longer clips are cut at max_frames).
static func anim_fps(src_fps: float, duration: float, max_fps: float = ANIM_MAX_FPS, max_frames: int = ANIM_MAX_FRAMES) -> float:
	var fps := max_fps if src_fps <= 0.0 else minf(src_fps, max_fps)
	if duration > 0.0 and fps * duration > max_frames:
		fps = maxf(ANIM_MIN_FPS, float(max_frames) / duration)
	return snappedf(fps, 0.001)


## The ffmpeg decoder to name BEFORE -i so a VP8 / VP9 video keeps its alpha ("" = the default decoder is fine).
static func alpha_decoder(info: Dictionary) -> String:
	if not bool(info.get("alpha", false)):
		return ""
	match str(info.get("codec", "")):
		"vp9":
			return "libvpx-vp9"
		"vp8":
			return "libvpx"
	return ""


## BLOCKING — call on a worker thread. Converts the video `src` into an ANIMATED PICTURE: the app's canonical animated
## WebP (AnimWebP, lossy frames with lossless alpha) written to the absolute path `dest`.
## ffmpeg writes raw RGBA frames into a temporary file (stdout carries the progress); the app encodes them.
## opts: max_side (default 512), max_fps (24), max_frames (240), quality (0..1, 0.88), cancel (Callable -> bool),
## tmp_dir (folder of the raw frames; default anim_tmp_dir()).
## progress: Callable(fraction) from the worker. Returns {ok, error, cancelled, file: dest file name, alpha_lost
## (VP8 / VP9 alpha that this ffmpeg cannot decode: no libvpx), meta: {frames, w, h, duration, loops, fps, has_alpha}}.
static func convert_anim(src: String, dest: String, opts: Dictionary = {}, progress: Callable = Callable()) -> Dictionary:
	_mutex.lock()
	_cancelled.erase(src)
	_mutex.unlock()
	var ffmpeg := ffmpeg_path()
	if ffmpeg.is_empty():
		return _fail(install_hint())
	if not FileAccess.file_exists(src):
		return _fail(T("File not found: %s") % src.get_file())
	if DirAccess.make_dir_recursive_absolute(dest.get_base_dir()) != OK and not DirAccess.dir_exists_absolute(dest.get_base_dir()):
		return _fail(T("The destination folder cannot be created: %s") % dest.get_base_dir())
	_report(progress, 0.0)
	var info := probe(src)
	if not bool(info.get("ok", false)):
		return _fail(str(info.get("error", T("The video cannot be read."))))
	var max_frames := clampi(int(opts.get("max_frames", ANIM_MAX_FRAMES)), 1, ANIM_MAX_FRAMES)
	var fps := anim_fps(float(info["fps"]), float(info["duration"]), clampf(float(opts.get("max_fps", ANIM_MAX_FPS)), 1.0, 60.0), max_frames)
	var size := anim_size(int(info["w"]), int(info["h"]), clampi(int(opts.get("max_side", ANIM_MAX_SIDE)), 16, ANIM_MAX_SIDE))
	var quality := clampf(float(opts.get("quality", ANIM_QUALITY)), 0.1, 1.0)
	var dec := alpha_decoder(info)
	var alpha_lost := false
	if not dec.is_empty() and not has_decoder(dec, ffmpeg):
		dec = ""
		alpha_lost = true
	var tmp_dir := str(opts.get("tmp_dir", ""))
	if tmp_dir.is_empty():
		tmp_dir = anim_tmp_dir()
	if DirAccess.make_dir_recursive_absolute(tmp_dir) != OK and not DirAccess.dir_exists_absolute(tmp_dir):
		return _fail(T("The destination folder cannot be created: %s") % tmp_dir)
	var raw := tmp_dir.path_join("%s.%s.rgba" % [Store.safe_filename(dest.get_file().get_basename()), Store.new_id()])
	var args: PackedStringArray = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]
	if not dec.is_empty():
		args.append_array(["-c:v", dec])          # before -i: the decoder of the INPUT (keeps VP8 / VP9 alpha)
	args.append_array(["-i", src, "-map", "0:v:0", "-an", "-sn", "-dn",
		"-vf", "fps=%s,scale=%d:%d:flags=lanczos,format=rgba" % [str(fps), size.x, size.y],
		"-frames:v", str(max_frames), "-f", "rawvideo", "-pix_fmt", "rgba", raw])
	var duration := minf(float(info["duration"]), max_frames / fps) if float(info["duration"]) > 0.0 else 0.0
	var run := _run_ffmpeg(ffmpeg, args, src, opts, duration, progress)
	if not bool(run["ok"]):
		_remove(raw)
		if bool(run["cancelled"]):
			return _fail(T(ERR_CANCELLED), true)
		var detail := str(run["error"]).strip_edges()
		if detail.length() > 300:
			detail = detail.substr(detail.length() - 300)
		if detail.is_empty():
			return _fail(T("ffmpeg could not convert “%s”.") % src.get_file())
		return _fail(T("ffmpeg could not convert “%s”: %s") % [src.get_file(), detail])
	_report(progress, 0.95)
	var f := FileAccess.open(raw, FileAccess.READ)
	var frame_len := size.x * size.y * 4
	var count := int(f.get_length() / frame_len) if f != null and frame_len > 0 else 0
	if count < 1:
		if f != null:
			f.close()
		_remove(raw)
		return _fail(T("“%s” contains no video frames.") % src.get_file())
	# alpha: from the source's format, else from the frames themselves (HEVC with alpha says yuv420p)
	var has_alpha := bool(info.get("alpha", false)) and not alpha_lost
	var ms := roundi(1000.0 / fps)
	var wr := AnimWebP.Writer.new(size.x, size.y, 0, true, quality)
	for i in count:
		if i % 8 == 0 and _is_cancelled(src, opts):
			f.close()
			_remove(raw)
			return _fail(T(ERR_CANCELLED), true)
		var img := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, f.get_buffer(frame_len))
		if not has_alpha and i < 3 and img.detect_alpha() != Image.ALPHA_NONE:
			has_alpha = true
		if not has_alpha:
			img.convert(Image.FORMAT_RGB8)        # smaller: no ALPH chunk
		if not wr.add(img, ms):
			break
		_report(progress, 0.95 + 0.05 * float(i + 1) / float(count))
	f.close()
	_remove(raw)
	var data := wr.finish()
	if data.is_empty() or not AnimBuild.write_atomic(dest, data):
		return _fail(T("The video file cannot be written."))
	_report(progress, 1.0)
	return {"ok": true, "error": "", "cancelled": false, "file": dest.get_file(), "alpha_lost": alpha_lost,
		"meta": {"frames": wr.frames, "w": size.x, "h": size.y, "duration": snappedf(wr.duration_ms / 1000.0, 0.001),
			"loops": 0, "fps": fps, "has_alpha": has_alpha}}


## Folder of convert_anim's raw frames: <workspace>/cache/video_tmp.
static func anim_tmp_dir() -> String:
	return App.cache_dir(ANIM_TMP_SUBDIR)


## Remove raw frame files a crashed conversion left behind (only files older than max_age_sec, so a conversion that
## runs in another app instance on the same workspace keeps its file). Returns how many were removed. Main thread.
static func clean_anim_tmp(dir: String = "", max_age_sec: int = ANIM_TMP_STALE_SEC) -> int:
	if dir.is_empty():
		if App.workspace.is_empty():
			return 0
		dir = App.workspace.path_join("cache").path_join(ANIM_TMP_SUBDIR)
	if not DirAccess.dir_exists_absolute(dir):
		return 0
	var now := int(Time.get_unix_time_from_system())
	var n := 0
	for f: String in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() != "rgba":
			continue
		var p := dir.path_join(f)
		if now - int(FileAccess.get_modified_time(p)) >= max_age_sec and DirAccess.remove_absolute(p) == OK:
			n += 1
	return n


static func _remove(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else 0


static func _read_range(path: String, from: int, to: int) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or to <= from:
		return PackedByteArray()
	f.seek(from)
	return f.get_buffer(to - from)


## Runs ffmpeg with `-progress pipe:1`, reports progress, supports cancelling.
static func _run_ffmpeg(ffmpeg: String, args: PackedStringArray, src: String, opts: Dictionary, duration: float, progress: Callable) -> Dictionary:
	var proc := OS.execute_with_pipe(ffmpeg, args, false)
	if proc.is_empty():
		return {"ok": false, "cancelled": false, "error": T("ffmpeg could not be started.")}
	var pid := int(proc["pid"])
	var stdio: FileAccess = proc["stdio"]
	var stderr: FileAccess = proc["stderr"]
	var pending := ""
	var err_text := ""
	var cancelled := false
	var ended := false
	while true:
		var running := OS.is_process_running(pid)
		var chunk := _drain(stdio)
		err_text += _drain(stderr)
		if not chunk.is_empty():
			pending += chunk
			var nl := pending.rfind("\n")
			if nl >= 0:
				for line in pending.substr(0, nl).split("\n", false):
					var kv := line.strip_edges().split("=")
					if kv.size() != 2:
						continue
					if (kv[0] == "out_time_us" or kv[0] == "out_time_ms") and duration > 0.0 and kv[1].is_valid_int():
						_report(progress, 0.95 * minf(1.0, kv[1].to_float() / 1000000.0 / duration))
					elif kv[0] == "progress" and kv[1] == "end":
						ended = true
				pending = pending.substr(nl + 1)
		if not running:
			break
		if _is_cancelled(src, opts):
			cancelled = true
			OS.kill(pid)
			break
		if chunk.is_empty():
			OS.delay_msec(40)
	if cancelled:
		OS.delay_msec(60)       # OS.kill reaps the process; give the file system a moment
		return {"ok": false, "cancelled": true, "error": ""}
	err_text += _drain(stderr)
	var code := OS.get_process_exit_code(pid)
	if code != 0 or (not ended and not err_text.strip_edges().is_empty() and code != 0):
		return {"ok": false, "cancelled": false, "error": err_text}
	return {"ok": true, "cancelled": false, "error": ""}


## Non-blocking read of everything currently waiting in a pipe.
static func _drain(pipe: FileAccess) -> String:
	if pipe == null:
		return ""
	var out := PackedByteArray()
	while true:
		var buf := pipe.get_buffer(4096)
		out.append_array(buf)
		if buf.size() < 4096:
			break
	return out.get_string_from_utf8()

# ================================================================ container

## BLOCKING. Scans a raw MJPEG stream (concatenated JPEG files) and returns the byte offset of every
## frame plus the end offset of the last one (empty array if no frame was found). Chunked: memory
## stays bounded for multi-GB files.
static func index_mjpeg(path: String) -> PackedInt64Array:
	var offsets := PackedInt64Array()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return offsets
	var total := f.get_length()
	const CHUNK := 4 * 1024 * 1024
	var buf := PackedByteArray()
	var base := 0            # file offset of buf[0]
	var pos := 0             # absolute scan position
	var in_scan := false     # inside the entropy coded data of the current frame
	var in_frame := false
	var last_end := 0
	while pos < total:
		var buf_end := base + buf.size()
		if pos + 4 > buf_end and buf_end < total:
			# refill so that the buffer starts at pos
			if pos < buf_end:
				buf = buf.slice(pos - base)
			else:
				buf = PackedByteArray()
			base = pos
			f.seek(base + buf.size())
			buf.append_array(f.get_buffer(mini(CHUNK, total - base - buf.size())))
			buf_end = base + buf.size()
		var avail := buf_end - pos
		if avail < 2:
			break
		var i := pos - base
		if in_scan:
			var j := buf.find(0xFF, i)
			if j < 0:
				pos = buf_end
				continue
			if j + 1 >= buf.size():
				if buf_end >= total:
					break
				pos = base + j          # refill keeps the 0xFF
				continue
			var b := buf[j + 1]
			if b == 0x00 or (b >= 0xD0 and b <= 0xD7):
				pos = base + j + 2
			elif b == 0xFF:
				pos = base + j + 1
			elif b == 0xD9:
				pos = base + j + 2
				last_end = pos
				in_scan = false
				in_frame = false
			else:
				pos = base + j          # another marker segment (e.g. tables between scans)
				in_scan = false
			continue
		if buf[i] != 0xFF:
			# garbage between frames: resync on the next marker
			var k := buf.find(0xFF, i)
			pos = base + k if k >= 0 else buf_end
			continue
		var marker := buf[i + 1]
		if marker == 0xD8:
			if not in_frame:
				offsets.append(pos)
				in_frame = true
			pos += 2
		elif marker == 0xD9:
			pos += 2
			last_end = pos
			in_frame = false
		elif marker == 0xFF:
			pos += 1
		elif marker == 0x00 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7):
			pos += 2
		else:
			if avail < 4:
				break
			var seg_len := (buf[i + 2] << 8) | buf[i + 3]
			pos += 2 + maxi(2, seg_len)
			if marker == 0xDA and in_frame:
				in_scan = true
	if in_frame and not offsets.is_empty():
		offsets.remove_at(offsets.size() - 1)       # truncated last frame
	if offsets.is_empty():
		return offsets
	offsets.append(last_end)
	return offsets


## Appends index + meta + footer to a raw MJPEG file, turning it into a .dmcv container.
static func write_trailer(path: String, offsets: PackedInt64Array, meta: Dictionary) -> bool:
	if offsets.size() < 2:
		return false
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		return false
	var index_offset := offsets[offsets.size() - 1]
	f.seek(index_offset)
	f.store_buffer(offsets.to_byte_array())
	var json := JSON.stringify(meta).to_utf8_buffer()
	f.store_buffer(json)
	f.store_64(index_offset)
	f.store_32(offsets.size() - 1)
	f.store_32(json.size())
	f.store_32(VERSION)
	f.store_buffer(MAGIC.to_ascii_buffer())
	var ok := f.get_error() == OK
	f.close()
	return ok


## BLOCKING (small). Reads the trailer of a .dmcv file.
## Returns {ok, error, path, frames, fps, duration, frame_w, frame_h, w, h, offsets: PackedInt64Array
## (frames + 1 entries), meta: Dictionary, audio_path: String (absolute, "" if none)}
static func read_info(playable_path: String) -> Dictionary:
	var res := {"ok": false, "error": "", "path": playable_path, "frames": 0, "fps": 0.0, "duration": 0.0,
		"frame_w": 0, "frame_h": 0, "w": 0, "h": 0, "offsets": PackedInt64Array(), "meta": {}, "audio_path": ""}
	var f := FileAccess.open(playable_path, FileAccess.READ)
	if f == null:
		res["error"] = T("Video file not found: %s") % playable_path.get_file()
		return res
	var total := f.get_length()
	if total < FOOTER_SIZE + 16:
		res["error"] = T("The video file is damaged: %s") % playable_path.get_file()
		return res
	f.seek(total - FOOTER_SIZE)
	var index_offset := f.get_64()
	var frames := f.get_32()
	var meta_len := f.get_32()
	var version := f.get_32()
	var magic := f.get_buffer(8).get_string_from_ascii()
	var index_bytes := (frames + 1) * 8
	if magic != MAGIC or version < 1 or frames < 1 or index_offset < 2 \
			or index_offset + index_bytes + meta_len + FOOTER_SIZE != total:
		res["error"] = T("Not a playable video (please import it again): %s") % playable_path.get_file()
		return res
	f.seek(index_offset)
	var offsets := f.get_buffer(index_bytes).to_int64_array()
	var parsed: Variant = JSON.parse_string(f.get_buffer(meta_len).get_string_from_utf8())
	var meta: Dictionary = parsed if parsed is Dictionary else {}
	if offsets.size() != frames + 1 or offsets[frames] != index_offset:
		res["error"] = T("The video file is damaged: %s") % playable_path.get_file()
		return res
	for i in frames:
		if offsets[i + 1] <= offsets[i] or offsets[i] < 0:
			res["error"] = T("The video file is damaged: %s") % playable_path.get_file()
			return res
	var fps := float(meta.get("fps", 0.0))
	if fps <= 0.0:
		fps = DEFAULT_MAX_FPS
	res["ok"] = true
	res["frames"] = frames
	res["fps"] = fps
	res["duration"] = float(frames) / fps
	res["frame_w"] = int(meta.get("frame_w", 0))
	res["frame_h"] = int(meta.get("frame_h", 0))
	res["w"] = int(meta.get("w", res["frame_w"]))
	res["h"] = int(meta.get("h", res["frame_h"]))
	res["offsets"] = offsets
	res["meta"] = meta
	var audio := str(meta.get("audio_file", ""))
	if not audio.is_empty():
		var ap := playable_path.get_base_dir().path_join(audio)
		if FileAccess.file_exists(ap):
			res["audio_path"] = ap
	return res


## BLOCKING. Decodes frame `index` of a .dmcv file (null on failure). For single frames only —
## playback uses VideoPlayback.
static func frame(playable_path: String, index: int) -> Image:
	var info := read_info(playable_path)
	if not bool(info["ok"]):
		return null
	var offsets: PackedInt64Array = info["offsets"]
	index = clampi(index, 0, int(info["frames"]) - 1)
	var img := Image.new()
	if img.load_jpg_from_buffer(_read_range(playable_path, offsets[index], offsets[index + 1])) != OK or img.is_empty():
		return null
	return img


## BLOCKING. First frame of a converted file (for thumbnails). null on failure.
static func poster(playable_path: String) -> Image:
	return frame(playable_path, 0)


## Files that belong to a converted video (the container + its audio sidecar) — for delete / move.
static func companion_files(playable_path: String) -> PackedStringArray:
	var out: PackedStringArray = [playable_path]
	var info := read_info(playable_path)
	if not str(info["audio_path"]).is_empty():
		out.append(str(info["audio_path"]))
	return out
