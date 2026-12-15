extends Node
## Video maps in the library: import through VideoTools (worker thread), item of kind "video",
## queries, describe(), detail pane, "New map from video", graceful failure.
## Works against the VideoTools stub (conversion fails -> clear message) and the real implementation
## (needs ffmpeg to create the sample clip; skipped otherwise).

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	_tmp = App.cache_dir("video_test")
	await _test_failure()
	_test_manual_item()
	await _test_view()
	await _test_real_import()
	Library.flush()
	print("library_video_test: %d failure(s)" % failures)


func _find_ffmpeg() -> String:
	var p := VideoTools.ffmpeg_path()
	if not p.is_empty():
		return p
	for c in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]:
		if FileAccess.file_exists(c):
			return c
	return ""


# A broken file must end in a clear message, no item, no leftovers — also from a folder and a zip.
func _test_failure() -> void:
	var dir := _tmp.path_join("Kaputt")
	Store.write_bytes(dir.path_join("Sumpf/nebel_20x15.mp4"), PackedByteArray([0, 0, 0, 24, 102, 116, 121, 112]))
	var zip_path := _tmp.path_join("paket.zip")
	var zp := ZIPPacker.new()
	check(zp.open(zip_path) == OK, "zip created")
	zp.start_file("clips/lava.webm")
	zp.write_file(PackedByteArray([26, 69, 223, 163, 1, 2, 3, 4]))
	zp.close_file()
	zp.close()
	check(LibImport.is_importable(dir.path_join("Sumpf/nebel_20x15.mp4")), "videos are importable")
	check(LibImport.kind_for_ext("MOV") == "video", "kind_for_ext(video)")
	var seen := {"n": 0, "failed": 0}
	var on_progress := func(_name: String, fraction: float) -> void:
		seen["n"] += 1
		if fraction < 0.0:
			seen["failed"] += 1
	Library.video_progress.connect(on_progress)
	Library.import_paths(PackedStringArray([dir, zip_path]), {"silent": true})
	await Library.wait_idle()
	Library.video_progress.disconnect(on_progress)
	var res := Library.last_import_result()
	eq(int(res["imported"]), 0, "broken videos are not imported")
	eq((res["errors"] as PackedStringArray).size(), 2, "one message per broken video")
	for e in res["errors"]:
		check(str(e).contains("the video cannot be converted"), "error message: " + str(e))
	if VideoTools.ffmpeg_path().is_empty():
		check(str(res["errors"][0]).contains("ffmpeg"), "message explains that ffmpeg is needed")
	check(int(seen["n"]) >= 2 and int(seen["failed"]) == 2, "video_progress reports start and failure")
	check(Library.query_ids({"kind": "video"}).is_empty(), "no video item after failures")
	for p in Store.walk(Library.collection_dir("local")):
		check(not p.contains("-video"), "no leftover video folder: " + p)
	# the same content can be tried again (hash was released)
	Library.import_paths(PackedStringArray([dir]), {"silent": true})
	await Library.wait_idle()
	eq(int(Library.last_import_result()["duplicates"]), 0, "failed import is not remembered as duplicate")


func _make_item() -> Dictionary:
	var it := Library.create_item("video", "Lavahöhle animiert", {
		"category": "map_video", "tags": ["Höhle", "Lava"],
		"meta": {"w": 1920, "h": 1080, "fps": 30.0, "duration": 12.5, "frames": 375, "has_audio": false, "original_name": "lava_cave_32x18.mp4", "grid_px": 60.0},
	})
	return it


# Items of kind "video" behave like every other kind in the index.
func _test_manual_item() -> void:
	var it := _make_item()
	var id := str(it["id"])
	check(Library.query_ids({"kind": "video"}).has(id), "query kind video")
	check(Library.query_ids({"kind": ["image", "video"], "text": "lava"}).has(id), "query kind [image, video]")
	check(Library.query_ids({"category": "map_video"}).has(id), "query category map_video")
	check(Library.query_ids({"text": Library.category_label("map_video").to_lower()}).has(id), "category label is searchable")
	var d := Library.describe(it)
	check(d.contains(Library.category_label("map_video")) and d.contains("1920 × 1080 px") and d.contains("0:13") and d.contains("30"), "describe(): " + d)
	eq(Library.kind_icon_name(it), "film", "film icon")
	check(Library.kind_icon(it) != null, "placeholder tile")
	eq(int(Library.kind_counts().get("video", 0)), 1, "kind_counts")
	var got := {"n": 0}
	Library.request_thumbnail(id, func(tex: Texture2D) -> void:
		got["n"] += 1
		check(tex != null, "thumbnail falls back to the film icon"))
	eq(int(got["n"]), 1, "thumbnail callback without poster is immediate")
	check(Library.get_texture(id) == null, "no texture without poster")
	# poster on disk -> thumbnails and get_texture() use it
	var img := Image.create(64, 36, false, Image.FORMAT_RGB8)
	img.fill(Color(0.8, 0.3, 0.1))
	var rel := "files/lava-video/poster.webp"
	var abs_path := Library.collection_dir("local").path_join(rel)
	Store.ensure_dir(abs_path.get_base_dir())
	img.save_webp(abs_path)
	it["meta"]["poster"] = rel
	it["meta"]["bundle"] = "files/lava-video"
	it["file"] = "files/lava-video/lava.ogv"
	Store.write_bytes(Library.collection_dir("local").path_join(str(it["file"])), PackedByteArray([1, 2, 3]))
	Library.save_item(it)
	var tex := Library.get_texture(id)
	check(tex != null and tex.get_width() == 64, "get_texture(video) = poster")
	check(not Library.thumb_cache_path(id).is_empty(), "poster goes through the thumbnail cache")
	# a map that uses the video as background gets the poster as thumbnail
	var doc := Model.map("Lavahöhle", 1920, 1080)
	doc["images"].append(Model.map_image(id))
	var map_item := Library.create_item("map", "Lavahöhle", {"doc": doc})
	eq(str(map_item["meta"].get("thumb_asset", "")), id, "map thumb_asset = video")
	# duplicate shares the files; deleting the last user removes the whole bundle
	var copy := Library.duplicate_item(id)
	Library.delete_item(id)
	check(FileAccess.file_exists(abs_path), "bundle kept while a duplicate uses it")
	Library.delete_item(str(copy["id"]))
	check(not DirAccess.dir_exists_absolute(abs_path.get_base_dir()), "bundle folder removed with the last item")
	Library.delete_item(str(map_item["id"]))


# Library view: rail entry, detail pane, preview toggle (degrades with the stub), map from video.
func _test_view() -> void:
	var it := _make_item()
	var id := str(it["id"])
	var view: Control = (load("res://library/library_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	add_child(view)
	await get_tree().process_frame
	view.call("open", {"kind": "video", "item_id": id})
	for i in 4:
		await get_tree().process_frame
	var browser: AssetBrowser = view.get("_browser")
	eq(browser.listed_ids().size(), 1, "rail 'Videos' lists the video")
	check(Library.matches(id, {"any": [{"kind": "map"}, {"kind": "video"}]}), "video also counts as map background")
	var detail: LibDetail = view.get("_detail")
	eq(detail.shown_ids().size(), 1, "detail pane shows the video")
	var texts := _texts(detail)
	check(texts.contains("1920 × 1080 px") and texts.contains("fps") and texts.contains("lava_cave_32x18.mp4"), "detail lists resolution / fps / original")
	check(texts.contains("New map from video"), "action 'New map from video'")
	detail.toggle_video()                   # no file: must not crash, nothing keeps redrawing
	check(not detail.is_video_playing(), "preview without file does not play")
	check(OS.low_processor_usage_mode or not App.is_headless(), "no continuous redraw left behind")
	# map from video (dialog -> confirm)
	var before := Library.query_ids({"kind": "map"}).size()
	view.call("_map_from_image", id)
	await get_tree().process_frame
	var dlg: ConfirmationDialog = null
	for c in get_window().get_children():
		if c is ConfirmationDialog and str((c as ConfirmationDialog).title) == "New map from video":
			dlg = c
	check(dlg != null, "dialog 'New map from video' opened")
	if dlg != null:
		dlg.confirmed.emit()
		dlg.hide()
		await get_tree().process_frame
		var maps := Library.query({"kind": "map", "sort": "newest"})
		eq(maps.size(), before + 1, "map created")
		if maps.size() > 0:
			var doc := Library.load_doc(str(maps[0]["id"]))
			eq(Store.v2(doc["size"]), Vector2(1920, 1080), "map sized like the video")
			eq(str(doc["images"][0]["asset_id"]), id, "map_image references the video")
			eq(Store.f(doc["grid"]["px"]), 60.0, "grid from the video's grid_px")
			eq(str(Library.get_item(id)["category"]), "map_video", "video keeps its category")
			Library.delete_item(str(maps[0]["id"]))
	# AssetBrowser / picker filter
	var palette := AssetBrowser.new()
	palette.filter = {"kind": ["image", "video"], "category": ["map_image", "map_video"]}
	palette.size = Vector2(600, 400)
	add_child(palette)
	for i in 12:
		await get_tree().process_frame
	check(palette.listed_ids().has(id), "AssetBrowser lists videos for kind [image, video]")
	palette.queue_free()
	view.queue_free()
	Library.delete_item(id)
	await get_tree().process_frame


func _texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	elif node is Button:
		out += (node as Button).text + "\n"
	for c in node.get_children():
		out += _texts(c)
	return out


# Real conversion (only once the video module is implemented and ffmpeg exists).
func _test_real_import() -> void:
	var ffmpeg := _find_ffmpeg()
	if ffmpeg.is_empty():
		print("library_video_test: ffmpeg not found - real import skipped")
		return
	var src := _tmp.path_join("Taverne animiert 16x9.mp4")
	var out: Array = []
	OS.execute(ffmpeg, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=1:size=320x180:rate=10", "-pix_fmt", "yuv420p", src], out, true)
	if not FileAccess.file_exists(src):
		print("library_video_test: sample clip could not be created - real import skipped")
		return
	Library.import_paths(PackedStringArray([src]), {"silent": true, "tags": ["Taverne"]})
	await Library.wait_idle()
	var res := Library.last_import_result()
	if int(res["imported"]) == 0:
		check((res["errors"] as PackedStringArray).size() == 1, "failed conversion reports exactly one error")
		print("library_video_test: VideoTools.convert not available yet (%s)" % str(res["errors"]))
		return
	var it := Library.get_item(str(res["primary_id"]))
	eq(str(it.get("kind", "")), "video", "kind video")
	eq(str(it.get("category", "")), "map_video", "category map_video")
	eq(str(it.get("name", "")), "Taverne animiert 16x9", "name from file")
	check((it["tags"] as Array).has("Taverne"), "opts.tags applied")
	var path := Library.file_path(str(it["id"]))
	check(FileAccess.file_exists(path), "playable file inside the collection: " + path)
	check(path.begins_with(Library.collection_dir("local").path_join("files")), "under files/")
	var meta: Dictionary = it["meta"]
	check(Store.i(meta.get("w", 0)) > 0 and Store.i(meta.get("h", 0)) > 0, "meta has the size")
	check(not str(meta.get("hash", "")).is_empty() and not str(meta.get("bundle", "")).is_empty(), "hash + bundle stored")
	if Store.i(meta.get("w", 0)) == 320:
		eq(Store.f(meta.get("grid_px", 0.0)), 20.0, "grid from 16x9 in the name")
	if meta.has("poster"):
		check(Library.get_texture(str(it["id"])) != null, "poster texture")
	# again -> duplicate
	Library.import_paths(PackedStringArray([src]), {"silent": true})
	await Library.wait_idle()
	eq(int(Library.last_import_result()["duplicates"]), 1, "second import is a duplicate")
	var bundle := Library.collection_dir("local").path_join(str(meta["bundle"]))
	Library.delete_item(str(it["id"]))
	check(not DirAccess.dir_exists_absolute(bundle), "delete removes the video folder")
