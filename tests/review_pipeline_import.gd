extends Node
## Reviewer driver (pipeline lens): library imports of real-looking material (headless).
const IN := "/tmp/dmc-review-pipeline/in/"
var failures := 0


func note(msg: String) -> void:
	print("R: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _png(w: int, h: int, c: Color, alpha_border: bool = false) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	if alpha_border:
		for x in w:
			for y in h:
				if Vector2(x - w / 2.0, y - h / 2.0).length() > w * 0.45:
					img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img.save_png_to_buffer()


func _save(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _build_pack(path: String, files: Dictionary) -> void:
	var names: Array = files.keys()
	var index_size := 0
	var padded: Array = []
	for n: String in names:
		var raw := n.to_utf8_buffer()
		while raw.size() % 4 != 0:
			raw.append(0)
		padded.append(raw)
		index_size += 4 + raw.size() + 8 + 8 + 16
	var data_start := 4 + 4 + 12 + 64 + 4 + index_size
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_32(0x43504447)
	fa.store_32(1)
	fa.store_32(3); fa.store_32(4); fa.store_32(2)
	for i in 16:
		fa.store_32(0)
	fa.store_32(names.size())
	var ofs := data_start
	for i in names.size():
		var bytes: PackedByteArray = files[names[i]]
		fa.store_32((padded[i] as PackedByteArray).size())
		fa.store_buffer(padded[i])
		fa.store_64(ofs)
		fa.store_64(bytes.size())
		fa.store_buffer(LibImport.md5_bytes(bytes))
		ofs += bytes.size()
	for n in names:
		fa.store_buffer(files[n])
	fa.close()


func _import(paths: Array, opts: Dictionary = {}) -> Dictionary:
	Library.import_paths(PackedStringArray(paths), opts)
	await frames(2)
	await Library.wait_idle()
	await frames(2)
	var r := Library.last_import_result()
	note("  result: imported=%s duplicates=%s unsupported=%s errors=%s collections=%s" % [str(r.get("imported")), str(r.get("duplicates")), str(r.get("unsupported")), str(r.get("errors")), str(r.get("collections"))])
	return r


func _list(ids: Array) -> void:
	for id: Variant in ids:
		var it := Library.get_item(str(id))
		note("    %s | kind=%s cat=%s tags=%s file=%s meta=%s" % [it.get("name"), it.get("kind"), it.get("category"), str(it.get("tags")), str(it.get("file")).get_file(), str(it.get("meta")).left(160)])


func run() -> void:
	await Library.wait_idle()
	# ---------- folder with nested images
	var fd := IN + "Dungeon Pack/"
	_save(fd + "Maps/Crypt 20x15.png", _png(1400, 1050, Color(0.3, 0.3, 0.35)))
	_save(fd + "Tokens/Monsters/goblin.png", _png(256, 256, Color(0.2, 0.6, 0.2), true))
	_save(fd + "Objects/Furniture/Tables/round table.png", _png(300, 300, Color(0.5, 0.3, 0.1), true))
	_save(fd + "Terrain/grass.png", _png(512, 512, Color(0.2, 0.5, 0.2)))
	_save(fd + "Paths/dirt road.png", _png(512, 128, Color(0.5, 0.4, 0.2)))
	_save(fd + "notes.txt", "hello".to_utf8_buffer())
	_save(fd + "anim.gif", "GIF89a".to_utf8_buffer())
	DirAccess.copy_absolute(IN + "fire.wav", fd + "Sounds/campfire loop.wav") if DirAccess.make_dir_recursive_absolute(fd + "Sounds") == OK else null
	note("FOLDER import")
	var r := await _import([fd.trim_suffix("/")])
	_list(r.get("item_ids", []))
	note("FOLDER re-import (duplicates expected)")
	await _import([fd.trim_suffix("/")])

	# ---------- zip
	var zp := ZIPPacker.new()
	zp.open(IN + "Cave Kit.zip")
	var zfiles := {
		"Cave Kit/Objects/stalagmite.png": _png(200, 200, Color(0.4, 0.4, 0.4), true),
		"Cave Kit/Objects/Mushrooms/glowcap.png": _png(128, 128, Color(0.2, 0.8, 0.8), true),
		"Cave Kit/Maps/Cavern 30x20 70px.jpg": Image.create(2100, 1400, false, Image.FORMAT_RGB8).save_jpg_to_buffer(),
		"Cave Kit/Audio/drip.wav": FileAccess.get_file_as_bytes(IN + "fire.wav"),
		"Cave Kit/readme.txt": "x".to_utf8_buffer(),
	}
	for n: String in zfiles:
		zp.start_file(n)
		zp.write_file(zfiles[n])
		zp.close_file()
	zp.close()
	note("ZIP import")
	r = await _import([IN + "Cave Kit.zip"])
	_list(r.get("item_ids", []))

	# ---------- dungeondraft pack
	var pack_json := JSON.stringify({"name": "Review Pack", "id": "RvW12345", "version": "1.2", "author": "Jane Mapper", "allow_3rd_party_mapping_software_to_read": true, "custom_color_overrides": {"enabled": false}})
	var tags_json := JSON.stringify({"tags": {"Furniture": ["textures/objects/chair.png"], "Colorable": ["textures/objects/colorable/banner.png"]}, "sets": {}})
	var pfiles := {
		"res://packs/RvW12345.json": pack_json.to_utf8_buffer(),
		"res://packs/RvW12345/data/default.dungeondraft_tags": tags_json.to_utf8_buffer(),
		"res://packs/RvW12345/textures/objects/chair.png": _png(256, 256, Color(0.6, 0.4, 0.2), true),
		"res://packs/RvW12345/textures/objects/colorable/banner.png": _png(256, 512, Color(1, 0, 0), true),
		"res://packs/RvW12345/textures/terrain/moss.png": _png(512, 512, Color(0.2, 0.4, 0.2)),
		"res://packs/RvW12345/textures/paths/trail.png": _png(512, 128, Color(0.5, 0.4, 0.3)),
		"res://packs/RvW12345/textures/walls/stone.png": _png(512, 64, Color(0.5, 0.5, 0.5)),
		"res://packs/RvW12345/textures/walls/stone_end.png": _png(64, 64, Color(0.5, 0.5, 0.5)),
		"res://packs/RvW12345/textures/portals/door.png": _png(256, 64, Color(0.4, 0.2, 0.1)),
		"res://packs/RvW12345/textures/lights/soft.png": _png(256, 256, Color(1, 1, 1), true),
		"res://packs/RvW12345/textures/roofs/slate/tiles.png": _png(512, 512, Color(0.3, 0.3, 0.4)),
		"res://packs/RvW12345/textures/roofs/slate/ridge.png": _png(512, 64, Color(0.3, 0.3, 0.4)),
	}
	_build_pack(IN + "Review Pack.dungeondraft_pack", pfiles)
	note("DUNGEONDRAFT PACK import")
	r = await _import([IN + "Review Pack.dungeondraft_pack"])
	_list(r.get("item_ids", []))
	for c in Library.collections():
		if str(c["id"]).begins_with("dd-"):
			note("  collection %s name=%s source=%s" % [c["id"], c["name"], str(c["source"])])

	# ---------- dd2vtt 12x8 cells @ 100 ppg; image has a room drawn so alignment can be judged
	var ppg := 100
	var img := Image.create(12 * ppg, 8 * ppg, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.08, 0.08, 0.1))
	img.fill_rect(Rect2i(2 * ppg, 2 * ppg, 6 * ppg, 4 * ppg), Color(0.55, 0.5, 0.42))   # room floor cells (2,2)-(8,6)
	img.fill_rect(Rect2i(8 * ppg, 3 * ppg, 3 * ppg, 1 * ppg), Color(0.45, 0.42, 0.38)) # corridor east, cells (8,3)-(11,4)
	for gx in 13:
		img.fill_rect(Rect2i(gx * ppg, 0, 2, 8 * ppg), Color(0, 0, 0, 1))
	for gy in 9:
		img.fill_rect(Rect2i(0, gy * ppg, 12 * ppg, 2), Color(0, 0, 0, 1))
	var uv := {
		"format": 0.3, "software": "Dungeondraft", "creator": "Reviewer",
		"resolution": {"map_origin": {"x": 0, "y": 0}, "map_size": {"x": 12, "y": 8}, "pixels_per_grid": ppg},
		"line_of_sight": [
			[{"x": 8, "y": 3}, {"x": 8, "y": 2}, {"x": 2, "y": 2}, {"x": 2, "y": 6}, {"x": 8, "y": 6}, {"x": 8, "y": 4}],
			[{"x": 8, "y": 3}, {"x": 11, "y": 3}], [{"x": 8, "y": 4}, {"x": 11, "y": 4}],
		],
		"objects_line_of_sight": [[{"x": 4, "y": 3.5}, {"x": 5, "y": 3.5}, {"x": 5, "y": 4.5}, {"x": 4, "y": 4.5}, {"x": 4, "y": 3.5}]],
		"portals": [
			{"position": {"x": 8, "y": 3.5}, "bounds": [{"x": 8, "y": 3}, {"x": 8, "y": 4}], "rotation": 1.5708, "closed": true, "freestanding": false},
			{"position": {"x": 11, "y": 3.5}, "bounds": [{"x": 11, "y": 3}, {"x": 11, "y": 4}], "rotation": 1.5708, "closed": false, "freestanding": false},
		],
		"environment": {"baked_lighting": false, "ambient_light": "ff333333"},
		"lights": [
			{"position": {"x": 3, "y": 3}, "range": 4, "intensity": 1.0, "color": "ffffaa55", "shadows": true},
			{"position": {"x": 10, "y": 3.5}, "range": 2, "intensity": 0.8, "color": "ff88aaff", "shadows": true},
		],
		"image": Marshalls.raw_to_base64(img.save_png_to_buffer()),
	}
	Store.write_text(IN + "Old Crypt.dd2vtt", JSON.stringify(uv))
	note("DD2VTT import")
	r = await _import([IN + "Old Crypt.dd2vtt"])
	_list(r.get("item_ids", []))
	var map_id := str(r.get("primary_id", ""))
	var doc := Library.load_doc(map_id)
	note("  uvtt map: size=%s grid=%s walls=%d lights=%d env=%s" % [str(doc.get("size")), str(doc["grid"].get("px")), (doc["walls"] as Array).size(), (doc["lights"] as Array).size(), str(doc.get("environment"))])
	for w: Dictionary in doc["walls"]:
		note("    wall door=%s state=%s closed=%s pts=%s" % [str(w["door"]), str(w["door_state"]), str(w["closed"]), str(w["points"])])
	for l: Dictionary in doc["lights"]:
		note("    light pos=%s bright=%s dim=%s color=%s intensity=%s enabled=%s" % [str(l["pos"]), str(l["bright"]), str(l["dim"]), str(l["color"]), str(l.get("intensity")), str(l["enabled"])])
	note("    image entry: %s" % str(doc["images"][0]))

	# ---------- video
	note("VIDEO import (ffmpeg present: %s, path=%s)" % [str(VideoTools.has_ffmpeg()), VideoTools.ffmpeg_path()])
	var t0 := Time.get_ticks_msec()
	r = await _import([IN + "cave 16x9.mp4"])
	note("  took %d ms" % (Time.get_ticks_msec() - t0))
	_list(r.get("item_ids", []))
	# ---------- video without ffmpeg
	DirAccess.copy_absolute(IN + "cave 16x9.mp4", IN + "second clip.mp4")
	var f := FileAccess.open(IN + "second clip.mp4", FileAccess.READ_WRITE)
	f.seek_end()
	f.store_8(0)   # different hash
	f.close()
	VideoTools.forced_path = ""
	VideoTools.refresh()
	note("VIDEO import with ffmpeg missing (has_ffmpeg=%s)" % str(VideoTools.has_ffmpeg()))
	var before := Library.item_count()
	r = await _import([IN + "second clip.mp4"])
	note("  items before=%d after=%d; leftover dirs: %s" % [before, Library.item_count(), str(DirAccess.get_directories_at(Library.collection_dir("local").path_join("files")))])
	VideoTools.forced_path = null
	Library.flush()
	note("WORKSPACE " + App.workspace)
