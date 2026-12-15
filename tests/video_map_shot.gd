extends Node
## Visual driver: a map with a generated animated test video as background plus a light, a wall,
## a PC token with vision and fog of war. Saves several frames some time apart:
##   tools/shot.sh dashboard /tmp/dmc-shots-video/map_c.png 20 '{}' res://tests/video_map_shot.gd
## -> /tmp/dmc-shots-video/map_a.png, map_b.png (GM view, ~0.7 s apart), map_player.png (player
##    preview: opaque fog) and the map_c.png written by shot.sh.

const VID := "shot-video-map"
const OUT := "/tmp/dmc-shots-video"

var failures := 0


func _shot(name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT.path_join(name))
	return img


func run() -> void:
	if VideoTools.ffmpeg_path().is_empty():
		print("video_map_shot: " + VideoTools.install_hint())
		return
	DirAccess.make_dir_recursive_absolute(OUT)
	var dir := App.cache_dir("video_map_shot_%s" % Store.new_id())
	var src := dir.path_join("animated.mp4")
	var out: Array = []
	OS.execute(VideoTools.ffmpeg_path(), ["-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
		"testsrc2=size=1280x720:rate=30", "-t", "3", "-pix_fmt", "yuv420p", src], out, true)
	var res := VideoTools.convert(src, dir.path_join("files"))
	if not bool(res["ok"]):
		print("video_map_shot: convert failed: ", res["error"])
		return
	# shown 3x larger than the stored frames -> 3840 x 2160 map px, 2 x 2 chunks of one texture
	MapAssets.register_video(VID, dir.path_join("files").path_join(str(res["file"])), {"w": 3840, "h": 2160})

	var doc := Model.map("Video-Test", 3840, 2160)
	doc["grid"]["px"] = 128.0
	doc["environment"]["darkness"] = 0.85
	doc["environment"]["global_light"] = false
	doc["images"].append(Model.map_image(VID))
	var torch := Model.light()
	torch["pos"] = [1300, 1000]
	torch["bright"] = 4.0
	torch["dim"] = 8.0
	torch["color"] = "#ffb060"
	doc["lights"].append(torch)
	var far := Model.light()
	far["pos"] = [3000, 600]
	far["bright"] = 3.0
	far["dim"] = 6.0
	far["color"] = "#60a0ff"
	doc["lights"].append(far)
	var wall := Model.wall()
	wall["points"] = [[1900, 300], [1900, 1700]]
	doc["walls"].append(wall)
	var tok := Model.token()
	tok["kind"] = "pc"
	tok["name"] = "Aria"
	tok["pos"] = [1100, 1200]
	tok["vision"] = {"enabled": true, "range": 0.0, "darkvision": 0.0}
	doc["tokens"].append(tok)
	doc["fog"]["enabled"] = true

	var view := MapView.new()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(view)
	view.set_map(doc)
	for i in 30:
		await get_tree().process_frame
	view.camera.fit_rect(view.get_map_rect())
	for i in 20:
		await get_tree().process_frame
	var node := view.get_item_node("image", str(doc["images"][0]["id"])) as MapImage
	var pb := node.get_video()
	var f_a := pb.get_frame()
	var a := await _shot("map_a.png")
	await get_tree().create_timer(0.7).timeout
	var f_b := pb.get_frame()
	var b := await _shot("map_b.png")
	var diff := 0
	for y in range(0, a.get_height(), 8):
		for x in range(0, a.get_width(), 8):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.06:
				diff += 1
	var st := pb.get_stats()
	print("VIDEO SHOT frames %d -> %d, changed samples %d, chunks %d, continuous %s, fps %.0f, stats %s" % [
		f_a, f_b, diff, node.chunk_count(), not OS.low_processor_usage_mode, Engine.get_frames_per_second(), str(st)])
	view.set_player_preview(true)
	for i in 12:
		await get_tree().process_frame
	await _shot("map_player.png")
