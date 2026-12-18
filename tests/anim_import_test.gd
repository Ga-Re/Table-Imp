extends Node
## Token art A1: importing animated pictures. GIF / APNG / animated WebP through the background import (canonical file
## written on the import worker), a GIF inside a ZIP, a broken GIF, the import panel's video choice, the video decision
## and – when ffmpeg is installed – a video "as animated picture" (alpha kept with libvpx), not merged with a video map
## of the same file.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/anim_import_test.gd

const AT := preload("res://tests/anim_test.gd")

var failures := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _wait(cond: Callable, sec: float = 60.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


## Background import (import_paths) of `paths` with opts; -> the import_finished result.
func _import(paths: PackedStringArray, opts: Dictionary = {}) -> Dictionary:
	var box: Array = []
	var on_done := func(r: Dictionary) -> void: box.append(r)
	Library.import_finished.connect(on_done)
	var o := opts.duplicate()
	o["silent"] = true
	Library.import_paths(paths, o)
	await _wait(func() -> bool: return not box.is_empty(), 120.0)
	Library.import_finished.disconnect(on_done)
	await Library.wait_idle()
	return box[0] if not box.is_empty() else {}


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("animimport")
	Store.ensure_dir(_dir)
	await _test_pictures()
	await _test_zip_and_broken()
	_test_decision_and_panel()
	_test_video_helpers()
	await _test_video()
	print("anim_import_test: %d failures" % failures)


func _gif(name: String, n: int) -> String:
	var frames: Array = []
	for i in n:
		var idx := PackedByteArray()
		idx.resize(16 * 12)
		idx.fill(i % 3 + 1)
		frames.append({"x": 0, "y": 0, "w": 16, "h": 12, "idx": idx, "cs": 10})
	var p := _dir.path_join(name)
	Store.write_bytes(p, AT.gif_bytes(16, 12, AT.PAL, frames))
	return p


func _test_pictures() -> void:
	var gif := _gif("walk.gif", 4)
	var apng := _dir.path_join("pulse.png")
	Store.write_bytes(apng, AT.apng_bytes(8, 8, [{"img": AT.solid(8, 8, Color.RED)}, {"img": AT.solid(4, 4, Color.BLUE), "x": 2, "y": 2, "blend": 1}]))
	# an animated WebP with sub-rectangles (not canonical): converted
	var parts := [AT.solid(10, 8, Color.RED), AT.solid(10, 8, Color.GREEN)]
	var webp := _dir.path_join("flame.webp")
	var data := AnimWebP.encode(parts, PackedFloat32Array([0.1, 0.1]))
	# make it non-canonical: clear the "do not blend" flag of the second frame (still full canvas)
	var ix := AnimWebP.index(data)
	var f1: Dictionary = ix["frames"][1]
	data[int(f1["from"]) - 1] = 0x00
	check(not AnimWebP.is_canonical(AnimWebP.index(data)), "fixture: blending frame")
	Store.write_bytes(webp, data)
	var r := await _import(PackedStringArray([gif, apng, webp]), {"category": "effect"})
	check(int(r.get("imported", 0)) == 3 and (r.get("errors", []) as Array).is_empty(), "three animated pictures imported: %s" % str(r))
	var ids: Dictionary = r.get("path_ids", {})
	for p: String in [gif, apng, webp]:
		var it := Library.get_item(str(ids.get(p, "")))
		check(not it.is_empty() and str(it["kind"]) == "image" and str(it["category"]) == "effect", "%s: an effect picture" % p.get_file())
		if it.is_empty():
			continue
		var an: Variant = (it["meta"] as Dictionary).get("anim")
		check(an is Dictionary and int((an as Dictionary).get("frames", 0)) == 2 or (an is Dictionary and int((an as Dictionary).get("frames", 0)) == 4), "%s: meta.anim %s" % [p.get_file(), str(an)])
		check(not Library._anim_path(it).is_empty() and str((an as Dictionary).get("file", "")) != str(it["file"]), "%s: canonical file written by the import worker" % p.get_file())
		check(Library.is_animated(str(it["id"])), "%s: animated" % p.get_file())
		var thumbs: Array = []
		Library.request_thumbnail(str(it["id"]), func(t: Texture2D) -> void: thumbs.append(t), 128)
		await _wait(func() -> bool: return not thumbs.is_empty(), 20.0)
		check(not thumbs.is_empty() and thumbs[0] != null and thumbs[0] != Library.kind_icon(it), "%s: a real thumbnail, not the kind icon" % p.get_file())
	var gi := Library.get_item(str(ids.get(gif, "")))
	check(str((gi["meta"]["anim"] as Dictionary).get("source", "")) == "gif" and int(gi["meta"].get("w", 0)) == 16, "GIF facts kept")
	# the same GIF again: a duplicate
	var r2 := await _import(PackedStringArray([gif]))
	check(int(r2.get("duplicates", 0)) == 1 and int(r2.get("imported", 0)) == 0, "the same GIF is a duplicate")


func _test_zip_and_broken() -> void:
	var zp := _dir.path_join("pack.zip")
	var zip := ZIPPacker.new()
	zip.open(zp)
	zip.start_file("effects/spark.gif")
	zip.write_file(FileAccess.get_file_as_bytes(_gif("spark.gif", 3)))
	zip.close_file()
	zip.close()
	var r := await _import(PackedStringArray([zp]))
	var found := ""
	for id: Variant in r.get("item_ids", []):
		var it := Library.get_item(str(id))
		if str(it.get("file", "")).ends_with("spark.gif"):
			found = str(id)
	check(not found.is_empty(), "a GIF inside a ZIP is imported (no longer rejected): %s" % str(r))
	if not found.is_empty():
		check(Library.is_animated(found) and not Library._anim_path(Library.get_item(found)).is_empty(), "the ZIP's GIF is animated with its canonical file")
	var bad := _dir.path_join("broken.gif")
	Store.write_bytes(bad, "GIF89a".to_ascii_buffer())
	var rb := await _import(PackedStringArray([bad]))
	var errs: Array = Array(rb.get("errors", PackedStringArray()))
	check(int(rb.get("imported", 0)) == 0 and errs.size() == 1, "a broken GIF is refused: %s" % str(rb))
	var text := str(errs[0]) if not errs.is_empty() else ""
	check(text.contains("broken.gif") and not text.to_lower().contains("not supported"), "with a read error, not 'not supported': " + text)


func _test_decision_and_panel() -> void:
	var ctx := LibImport.Ctx.new()
	ctx.opts = {}
	check(not LibImport.video_as_anim(ctx, "/x/a.mp4", {}), "a video is a video map by default")
	ctx.opts = {"category": "token"}
	check(LibImport.video_as_anim(ctx, "/x/a.mp4", {}), "a token category asks for an animated picture")
	ctx.opts = {"category": "effect", "video_as": "map"}
	check(not LibImport.video_as_anim(ctx, "/x/a.mp4", {}), "video_as wins over the category")
	ctx.opts = {"per_path": {"/x/a.mp4": {"video_as": "anim"}}}
	check(LibImport.video_as_anim(ctx, "/x/a.mp4", {}) and not LibImport.video_as_anim(ctx, "/x/b.mp4", {}), "per file choice")
	# the import panel: one choice for every video, per video through its layer
	var vid := _dir.path_join("clip.mp4")
	Store.write_bytes(vid, PackedByteArray([0, 0, 0, 0]))
	var pic := _dir.path_join("walk.gif")
	var panel := LibImportPanel.new()
	panel.setup(PackedStringArray([vid, pic]))
	check(str(panel.row_info(vid).get("video_as", "")) == "map", "a video starts as a video map")
	var res := panel.result()
	check(str(res["opts"]["per_path"][vid].get("video_as", "")) == "map" and not (res["opts"]["per_path"][pic] as Dictionary).has("video_as"), "result: video_as for videos only")
	panel.set_videos_as("anim")
	check(str(panel.row_info(vid).get("video_as", "")) == "anim" and str(panel.row_info(vid).get("frame", "")) == "character", "As animated picture: on the Characters layer")
	check(str(panel.row_info(vid).get("size", "")) != "" and not bool(panel.row_info(vid).get("align_button", true)), "an animated picture has no align button")
	res = panel.result()
	check(str(res["opts"]["per_path"][vid].get("video_as", "")) == "anim", "result carries video_as anim")
	panel.set_frame(vid, "map")
	check(str(panel.row_info(vid).get("video_as", "")) == "map", "back on the Maps layer: a video map")
	# review fix A: the shared "Videos" choice follows the layers
	check(str(UI.option_value(panel._videos)) == "map", "Videos choice follows a row back on the Maps layer")
	panel._set_all_frames("character")
	check(str(panel.row_info(vid).get("video_as", "")) == "anim" and str(UI.option_value(panel._videos)) == "anim", "Layer for all (Characters): the Videos choice shows animated picture")
	panel._set_all_frames("")
	check(str(panel.row_info(vid).get("video_as", "")) == "map" and str(UI.option_value(panel._videos)) == "map", "Layer for all (detected): the Videos choice back to video map")
	panel._set_all_frames("map")
	check(str(UI.option_value(panel._videos)) == "map", "Layer for all (Maps): video map")
	panel.free()


func _test_video_helpers() -> void:
	var js := JSON.stringify({"streams": [{"codec_type": "video", "codec_name": "vp9", "width": 64, "height": 48, "pix_fmt": "yuv420p", "avg_frame_rate": "10/1", "tags": {"alpha_mode": "1"}}], "format": {"duration": "1.0"}})
	var p := VideoTools.parse_ffprobe_json(js)
	check(str(p["codec"]) == "vp9" and bool(p["alpha"]), "ffprobe: codec and VP9 alpha tag")
	check(VideoTools.alpha_decoder(p) == "libvpx-vp9", "VP9 alpha needs libvpx-vp9 before -i")
	var p2 := VideoTools.parse_ffprobe_json(JSON.stringify({"streams": [{"codec_type": "video", "codec_name": "prores", "width": 64, "height": 48, "pix_fmt": "yuva444p10le", "avg_frame_rate": "25/1"}]}))
	check(bool(p2["alpha"]) and VideoTools.alpha_decoder(p2) == "", "ProRes 4444: alpha, native decoder")
	var p3 := VideoTools.parse_ffprobe_json(JSON.stringify({"streams": [{"codec_type": "video", "codec_name": "h264", "width": 64, "height": 48, "pix_fmt": "yuv420p", "avg_frame_rate": "25/1"}]}))
	check(not bool(p3["alpha"]) and VideoTools.alpha_decoder(p3) == "", "h264: no alpha")
	check(VideoTools.anim_size(1920, 1080) == Vector2i(512, 288) and VideoTools.anim_size(100, 50) == Vector2i(100, 50), "anim_size")
	check(is_equal_approx(VideoTools.anim_fps(30.0, 2.0), 24.0) and is_equal_approx(VideoTools.anim_fps(30.0, 20.0), 12.0) and is_equal_approx(VideoTools.anim_fps(30.0, 100.0), 8.0), "anim_fps: <= 24, long clips slower, >= 8")
	var banner := "  Stream #0:0: Video: vp9 (Profile 0), yuva420p(tv), 64x48, SAR 1:1 DAR 4:3, 10 fps, 10 tbr, 1k tbn (default)\n"
	var b := VideoTools.parse_ffmpeg_info(banner)
	check(str(b["codec"]) == "vp9" and bool(b["alpha"]), "ffmpeg banner: codec and alpha")


func _ffmpeg(args: PackedStringArray) -> bool:
	var out: Array = []
	return OS.execute(VideoTools.ffmpeg_path(), args, out, true) == 0


func _test_video() -> void:
	if not VideoTools.has_ffmpeg():
		print("anim_import_test: ffmpeg missing – video part skipped")
		return
	var src := ""
	var alpha := false
	if VideoTools.has_encoder("libvpx-vp9"):
		# transparent canvas with a red square: VP9 with alpha (yuva420p, alpha_mode=1)
		src = _dir.path_join("glow.webm")
		alpha = _ffmpeg(PackedStringArray(["-hide_banner", "-loglevel", "error", "-y",
			"-f", "lavfi", "-i", "color=c=black@0.0:s=64x48:r=10:d=1,format=rgba",
			"-f", "lavfi", "-i", "color=c=red:s=16x16:r=10:d=1",
			"-filter_complex", "[0][1]overlay=24:16:format=auto,format=yuva420p",
			"-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p", "-auto-alt-ref", "0", src]))
	if not alpha:
		src = _dir.path_join("clip.mov")
		if not _ffmpeg(PackedStringArray(["-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=10", "-t", "1", "-pix_fmt", "yuv420p", src])):
			print("anim_import_test: no test video could be made – video part skipped")
			return
	var r := await _import(PackedStringArray([src]), {"video_as": "anim"})
	var id := str((r.get("path_ids", {}) as Dictionary).get(src, ""))
	var it := Library.get_item(id)
	check(not it.is_empty() and str(it["kind"]) == "image" and str(it["category"]) == "effect", "video as animated picture: an effect image (%s)" % str(r))
	if it.is_empty():
		return
	var meta: Dictionary = it["meta"]
	var an: Dictionary = meta.get("anim", {}) if meta.get("anim") is Dictionary else {}
	check(str(an.get("source", "")) == "video" and int(an.get("frames", 0)) >= 9 and int(an.get("frames", 0)) <= 11, "meta.anim from the video: %s" % str(an))
	check(str(it["file"]).ends_with(".webp") and str(an.get("file", "")) == str(it["file"]), "the item's file IS the canonical animated WebP")
	check(str(meta.get("hash", "")).ends_with(":anim"), "own dedupe hash")
	var bytes := FileAccess.get_file_as_bytes(Library.file_path(id))
	var ix := AnimWebP.index(bytes)
	check(AnimWebP.is_canonical(ix) and int(ix["w"]) == 64 and int(ix["h"]) == 48, "a canonical WebP at the video size")
	var f0 := AnimWebP.frame_image(bytes, ix["frames"][0]) if bool(ix["ok"]) else null
	if alpha and f0 != null:
		var lost := VideoTools.alpha_decoder(VideoTools.probe(src)) != "" and not VideoTools.has_decoder("libvpx-vp9")
		if lost:
			check(Library.blend_of(id) == {"mode": "screen"} and not (r.get("errors", []) as Array).is_empty(), "no libvpx: warning and blend screen")
		else:
			check(f0.get_pixel(2, 2).a < 0.1, "VP9 alpha kept: the background is transparent (%s)" % str(f0.get_pixel(2, 2)))
			check(f0.get_pixel(32, 24).a > 0.9 and f0.get_pixel(32, 24).r > 0.7, "the red square is opaque (%s)" % str(f0.get_pixel(32, 24)))
	elif f0 != null:
		check(f0.get_pixel(5, 5).a > 0.99, "a video without alpha gives opaque frames")
	# the same file as a video map: its own item (not merged); as an animated picture again: a duplicate
	var rm := await _import(PackedStringArray([src]))
	var mid := str((rm.get("path_ids", {}) as Dictionary).get(src, ""))
	check(not mid.is_empty() and mid != id and str(Library.get_item(mid).get("kind", "")) == "video", "the same file as a video map is a separate item (%s)" % str(rm))
	var ra := await _import(PackedStringArray([src]), {"category": "token"})
	check(int(ra.get("duplicates", 0)) == 1 and str((ra.get("path_ids", {}) as Dictionary).get(src, "")) == id, "as animated picture again: the first one (duplicate)")
	var rr := await _import(PackedStringArray([src]))
	check(int(rr.get("duplicates", 0)) == 1 and str((rr.get("path_ids", {}) as Dictionary).get(src, "")) == mid, "as video map again: the video map (duplicate)")
	# review fix A: own thumbnail cache entry; no raw frames left in the collection or the cache
	check(Library.thumb_cache_path(id) != Library.thumb_cache_path(mid), "video map and animated picture of the same file: separate thumbnails (%s / %s)" % [Library.thumb_cache_path(id), Library.thumb_cache_path(mid)])
	var col_files := Library._root.path_join(str(it["collection"])).path_join(str(it["file"]).get_base_dir())
	var raws: Array = []
	for f: String in DirAccess.get_files_at(col_files):
		if f.ends_with(".rgba"):
			raws.append(f)
	for f: String in DirAccess.get_files_at(VideoTools.anim_tmp_dir()):
		if f.ends_with(".rgba"):
			raws.append(f)
	check(raws.is_empty(), "no raw video frames left behind: %s" % str(raws))
	# the animation plays from the library
	var got: Array = []
	Library.request_anim(id, 384, func(f: AnimFrames) -> void: got.append(f))
	check(await _wait(func() -> bool: return not got.is_empty(), 20.0) and got[0] != null and (got[0] as AnimFrames).frame_count() >= 9, "request_anim of a video-made picture")
