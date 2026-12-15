extends Node
## Reviewer (xmod): malformed files at the import boundary must fail politely.
var failures := 0

func _w(name: String, bytes: PackedByteArray) -> String:
	var p := App.cache_dir("xmod-fuzz").path_join(name)
	var fa := FileAccess.open(p, FileAccess.WRITE)
	fa.store_buffer(bytes)
	fa.close()
	return p

func run() -> void:
	await Library.wait_idle()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var junk := PackedByteArray()
	for i in 5000:
		junk.append(rng.randi() % 256)
	# a real zip to truncate
	var zp := App.cache_dir("xmod-fuzz").path_join("good.zip")
	var zw := ZIPPacker.new()
	zw.open(zp)
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	zw.start_file("a/b.png"); zw.write_file(img.save_png_to_buffer()); zw.close_file()
	zw.start_file("../../evil.png"); zw.write_file(img.save_png_to_buffer()); zw.close_file()
	zw.start_file("/abs/evil2.png"); zw.write_file(img.save_png_to_buffer()); zw.close_file()
	zw.start_file("dmc_package.json"); zw.write_file("{\"name\": 5, \"tags\": \"x\", \"items\": [1,2], \"id\": \"../..\"}".to_utf8_buffer()); zw.close_file()
	zw.close()
	var good := FileAccess.get_file_as_bytes(zp)
	var pck := PackedByteArray([0x47, 0x44, 0x50, 0x43, 1, 0, 0, 0])
	pck.append_array(junk)
	var png := img.save_png_to_buffer()
	var files := {
		"empty.zip": PackedByteArray(), "junk.zip": junk, "trunc.zip": good.slice(0, good.size() / 2), "traversal.zip": good,
		"junk.dungeondraft_pack": junk, "hdr.dungeondraft_pack": pck, "empty.dungeondraft_pack": PackedByteArray(),
		"junk.png": junk, "trunc.png": png.slice(0, png.size() / 2), "empty.png": PackedByteArray(), "junk.jpg": junk, "junk.webp": junk,
		"junk.mp3": junk, "junk.ogg": junk, "junk.wav": junk, "empty.ogg": PackedByteArray(),
		"junk.dd2vtt": junk, "types.dd2vtt": "{\"resolution\": \"big\", \"line_of_sight\": 5, \"portals\": [1, {\"bounds\": \"x\"}], \"lights\": {\"a\": 1}, \"image\": 123, \"environment\": []}".to_utf8_buffer(),
		"types2.uvtt": "{\"resolution\": {\"map_size\": {\"x\": \"a\", \"y\": -5}, \"pixels_per_grid\": 0, \"map_origin\": 7}, \"line_of_sight\": [[1,2],[{\"x\":\"q\"},{\"y\":null}]], \"image\": \"!!!notbase64\"}".to_utf8_buffer(),
		"junk.mp4": junk, "junk.webm": junk, "empty.mp4": PackedByteArray(),
	}
	var before := Library.item_count()
	for name: String in files:
		var p := _w(name, files[name])
		var item: Dictionary = Library.import_file(p, {})
		var res: Dictionary = Library.last_import_result()
		print("XMOD: %-26s -> item=%s errors=%s" % [name, "yes" if not item.is_empty() else "no", str(res.get("errors", [])).left(150)])
	Library.flush()
	print("XMOD: items added by all malformed files: %d" % (Library.item_count() - before))
	var ws_parent := App.workspace.get_base_dir()
	print("XMOD: zip-slip files outside the collection: %s" % str([FileAccess.file_exists(App.ws("library/collections/evil.png")), FileAccess.file_exists(App.ws("library/evil.png")), FileAccess.file_exists(ws_parent.path_join("evil.png")), FileAccess.file_exists("/abs/evil2.png")]))
