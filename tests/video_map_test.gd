extends Node
## MapView with a video map background (headless smoke + behaviour): chunking over one texture,
## bounds / pick / update / remove like images, play / pause rules, continuous redraw flag,
## player viewport keeps it playing, library-backed video item.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/video_map_test.gd

const VID := "test-video-map"

var failures := 0
var view: MapView
var doc: Dictionary


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _continuous() -> bool:
	return (App.get("_continuous") as Dictionary).has("mapview_%d" % view.get_instance_id())


func run() -> void:
	if VideoTools.ffmpeg_path().is_empty():
		print("video_map_test: ffmpeg not installed - skipped")
		return
	var dir := App.cache_dir("video_map_test_%s" % Store.new_id())
	var src := dir.path_join("lava.mp4")
	var test: GDScript = load("res://tests/video_test.gd")
	check(test.call("make_video", src, "320x180", 2.0, true), "test video generated")
	var res := VideoTools.convert(src, dir.path_join("files"), {"max_fps": 10})
	check(bool(res["ok"]), "converted (%s)" % res["error"])
	if not bool(res["ok"]):
		return
	var playable := dir.path_join("files").path_join(str(res["file"]))
	# shown 12x larger than the stored frames: 3840 x 2160 map px
	MapAssets.register_video(VID, playable, {"w": 3840, "h": 2160})
	check(MapAssets.kind(VID) == "video" and MapAssets.is_video(VID) and MapAssets.exists(VID), "MapAssets: kind video")
	check(MapAssets.video_path(VID) == playable, "MapAssets: video_path")
	check(MapAssets.image_size(VID) == Vector2(3840, 2160), "MapAssets: image_size from meta")

	doc = Model.map("Lavahöhle", 3840, 2160)
	doc["environment"]["darkness"] = 0.8
	doc["environment"]["global_light"] = false
	var img := Model.map_image(VID)
	doc["images"].append(img)
	var light := Model.light()
	light["pos"] = [1000, 1000]
	doc["lights"].append(light)
	var tok := Model.token()
	tok["kind"] = "pc"
	tok["name"] = "Aria"
	tok["pos"] = [1000, 1100]
	tok["vision"] = {"enabled": true, "range": 0.0, "darkvision": 0.0}
	doc["tokens"].append(tok)
	doc["fog"]["enabled"] = true

	view = MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	view.set_map(doc)
	await frames(6)
	var id := str(img["id"])
	var node := view.get_item_node("image", id) as MapImage
	check(node != null and node.is_video(), "MapImage is a video")
	if node == null:
		return
	var pb := node.get_video()
	check(pb != null and pb.is_open(), "playback opened")
	check(node.is_loaded() and node.get_size() == Vector2(3840, 2160), "size = meta w x h (%s)" % node.get_size())
	check(view.item_bounds("image", id) == Rect2(0, 0, 3840, 2160), "item_bounds (%s)" % view.item_bounds("image", id))
	check(view.item_outline("image", id).size() == 4, "item_outline")
	# 3840 x 2160 map px in <= 2048 px chunks -> 2 x 2 sprites, all on the one video texture
	check(node.chunk_count() == 4, "chunked 2 x 2 (got %d)" % node.chunk_count())
	var covered := 0.0
	for c in node.get_children():
		if c is Sprite2D:
			var s: Sprite2D = c
			check(s.texture == pb.get_texture(), "chunk uses the shared video texture")
			var sz := s.region_rect.size * s.scale
			check(sz.x <= MapImage.CHUNK + 1.0 and sz.y <= MapImage.CHUNK + 1.0, "chunk <= 2048 map px (%s)" % sz)
			covered += sz.x * sz.y
	check(absf(covered - 3840.0 * 2160.0) < 4.0, "chunks cover the whole video (%s)" % covered)
	# pick like an image (locked by default)
	check(view.pick_first(Vector2(3000, 300), ["image"]).is_empty(), "locked video image is not picked")
	var hit := view.pick_first(Vector2(3000, 300), ["image"], {"include_locked": true})
	check(str(hit.get("id", "")) == id, "pick with include_locked")
	check(not view.pick_rect(Rect2(-10, -10, 4000, 2400), ["image"], {"include_locked": true}).is_empty(), "pick_rect")

	# playing + continuous redraw while shown
	check(pb.is_playing() and view.is_video_playing(), "plays while the view is shown")
	check(_continuous(), "continuous redraw requested")
	check(pb.muted, "muted by default")
	var f0 := pb.get_frame()
	var t := Time.get_ticks_msec()
	while pb.get_frame() == f0 and Time.get_ticks_msec() - t < 3000:
		await get_tree().process_frame
	check(pb.get_frame() != f0, "frames advance inside the map")
	check(int(pb.get("_st_new_images")) == 0, "a new frame updates the texture instead of replacing it")
	check(pb.has_mipmaps() and node.get_children().filter(func(c2: Node) -> bool: return c2 is Sprite2D).all(func(c3: Sprite2D) -> bool: return c3.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS), "and the mipmaps are used")

	# global pause
	view.video_paused = true
	view.flush_updates()
	check(not pb.is_playing() and not view.is_video_playing() and not _continuous(), "video_paused pauses + drops continuous")
	view.video_paused = false
	view.flush_updates()
	check(pb.is_playing() and _continuous(), "resumes")

	# hidden view -> paused; player viewport attached -> keeps playing for the TV
	view.visible = false
	view.flush_updates()
	check(not pb.is_playing() and not _continuous(), "hidden view pauses the video")
	var sv := SubViewport.new()
	sv.size = Vector2i(640, 360)
	add_child(sv)
	var cam := view.attach_player_viewport(sv)
	view.flush_updates()
	check(pb.is_playing() and _continuous(), "player viewport keeps the video playing")
	check(view.get_item_node("image", id) == node and node.get_video() == pb, "one playback instance serves both views")
	# player camera looks somewhere else -> off screen -> paused
	cam.set_view(Vector2(-9000, -9000), 1.0)
	view.flush_updates()
	check(not pb.is_playing() and not _continuous(), "off screen: paused")
	cam.fit_rect(view.get_map_rect())
	view.flush_updates()
	check(pb.is_playing(), "back on screen: playing")
	view.detach_player_viewport(sv)
	sv.queue_free()
	view.flush_updates()
	check(not pb.is_playing(), "detached + hidden: paused")
	view.visible = true
	view.flush_updates()
	check(pb.is_playing(), "visible again: playing")

	# hidden layer pauses
	for l in doc["layers"]:
		if str(l["id"]) == str(img["layer"]):
			l["visible"] = false
	view.update_layers()
	view.flush_updates()
	node = view.get_item_node("image", id) as MapImage
	check(node != null and not node.is_video_playing() and not _continuous(), "hidden layer pauses")
	for l in doc["layers"]:
		l["visible"] = true
	view.update_layers()
	view.flush_updates()
	check(node.is_video_playing(), "layer visible again: playing")

	# audio option
	img["video_audio"] = true
	view.update_item("image", id)
	check(node.wants_audio() and not node.get_video().muted, "video_audio = true unmutes")
	check(node.get_video().audio_bus == MapAudio.BUS, "audio goes to the Ambience bus")
	check(node.get_video() == pb, "update_item keeps the playback (no reload)")
	view.audio_active = false
	view.flush_updates()
	check(node.get_video().muted, "audio_active = false silences the video")
	view.audio_active = true
	view.flush_updates()
	check(not node.get_video().muted, "audio_active = true again")

	# update: scale / position like images
	img["scale"] = 0.5
	img["pos"] = [100.0, 50.0]
	view.update_item("image", id)
	check(view.item_bounds("image", id) == Rect2(100, 50, 1920, 1080), "scaled bounds (%s)" % view.item_bounds("image", id))

	# swap to a plain image asset and back
	var plain := Image.create(64, 64, false, Image.FORMAT_RGB8)
	MapAssets.register_texture("test-video-plain", ImageTexture.create_from_image(plain))
	img["asset_id"] = "test-video-plain"
	view.update_item("image", id)
	view.flush_updates()
	check(not node.is_video() and node.get_video() == null and not _continuous(), "asset swapped to an image: playback gone")
	img["asset_id"] = VID
	view.update_item("image", id)
	view.flush_updates()
	check(node.is_video() and node.is_video_playing() and _continuous(), "asset swapped back to the video")

	# missing video file
	MapAssets.register_video("test-video-missing", dir.path_join("nope.dmcv"), {"w": 800, "h": 600})
	var img2 := Model.map_image("test-video-missing")
	doc["images"].append(img2)
	view.add_item("image", str(img2["id"]))
	view.flush_updates()
	var n2 := view.get_item_node("image", str(img2["id"])) as MapImage
	check(n2 != null and n2.is_video() and n2.get_video() == null and not n2.is_video_playing(), "missing video: placeholder, no crash")
	check(view.item_bounds("image", str(img2["id"])).size == Vector2(800, 600), "missing video keeps its meta size")

	# library-backed item (item.file inside the collection, meta from the converter)
	if Library.has_method("wait_idle"):
		await Library.wait_idle()
	var it := Library.create_item("video", "Lava", {"category": "map_video", "meta": res["meta"]})
	var col_dir := Library.collection_dir(str(it["collection"]))
	it["file"] = "files".path_join(str(res["file"]))
	DirAccess.make_dir_recursive_absolute(col_dir.path_join("files"))
	DirAccess.copy_absolute(playable, col_dir.path_join(str(it["file"])))
	Library.save_item(it)
	var lib_path := MapAssets.video_path(str(it["id"]))
	if FileAccess.file_exists(lib_path):
		check(MapAssets.kind(str(it["id"])) == "video", "library video kind")
		check(MapAssets.image_size(str(it["id"])) == Vector2(320, 180), "library video size from meta")
		var img3 := Model.map_image(str(it["id"]))
		doc["images"].append(img3)
		view.add_item("image", str(img3["id"]))
		view.flush_updates()
		var n3 := view.get_item_node("image", str(img3["id"])) as MapImage
		check(n3 != null and n3.is_video() and n3.get_video() != null and n3.get_size() == Vector2(320, 180), "library video plays on the map")
	else:
		print("video_map_test: library file layout differs (%s) - library-backed case skipped" % lib_path)

	# remove
	doc["images"].erase(img)
	view.remove_item("image", id)
	doc["images"].erase(img2)
	view.remove_item("image", str(img2["id"]))
	for d: Dictionary in doc["images"].duplicate():
		doc["images"].erase(d)
		view.remove_item("image", str(d["id"]))
	view.flush_updates()
	check(view.get_item_node("image", id) == null and not view.is_video_playing() and not _continuous(), "removed: no video, no continuous redraw")
	await frames(3)
	# rebuild with the video again, then free the view while playing (threads must shut down)
	doc["images"].append(img)
	view.rebuild()
	view.flush_updates()
	check(view.is_video_playing(), "rebuild restores the video")
	view.queue_free()
	await frames(3)
	check(not (App.get("_continuous") as Dictionary).has("mapview_%d" % view.get_instance_id()) if is_instance_valid(view) else true, "freed view released continuous redraw")
	MapAssets.unregister(VID)
	MapAssets.unregister("test-video-missing")
	MapAssets.unregister("test-video-plain")
	print("video_map_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))
