extends Node
## Library module tests: storage, queries, importers (png/wav/folder/zip/dungeondraft_pack/uvtt),
## thumbnail cache, starter content.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_test.gd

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


func near(a: float, b: float, msg: String, eps: float = 0.02) -> void:
	if absf(a - b) > eps:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	_tmp = App.cache_dir("library_test_src")
	await Library.wait_idle()
	check(Library.is_loaded(), "library loaded")
	_test_starter()
	_test_storage()
	_test_query()
	_test_guessing()
	_test_polish()
	_test_import_files()
	await _test_import_folder_async()
	_test_zip()
	_test_pack()
	_test_uvtt()
	await _test_thumbnails()
	await _test_reload()
	_test_i18n()
	print("library tests finished, failures: ", failures)

# ---------------------------------------------------------------- i18n

# The tests run in English (source language). Switch to German once, check representative entries of
# library/i18n_de.gd and video/i18n_de.gd through every translation path, and switch back.
func _test_i18n() -> void:
	eq(I18n.language, "en", "tests run in English")
	eq(Library.kind_label("map"), "Map", "English kind label")
	I18n.setup("de")
	eq(I18n.t("Delete collection …"), "Sammlung löschen …", "de: I18n.t (library catalog)")
	eq(tr("New map from video"), "Neue Karte aus Video", "de: tr()")
	eq(LibImport.T("Torch"), "Fackel", "de: thread-safe LibImport.T")
	eq(LibImport.T("Tiny##creature size"), "Winzig", "de: context suffix translated")
	eq(I18n.t("Dim##library light"), "Gedämpft", "de: context keeps the library wording apart from other modules")
	eq(str(LibStarter.localized_names().get("Wood planks", "")), "Holzdielen", "de: starter names come from the library catalog")
	eq(Library.kind_label("map"), "Karte", "de: kind label translated at display")
	eq(Library.category_label("terrain"), "Gelände", "de: category label translated at display")
	eq(LibDetail._num(23.976), "23,98", "de: decimal comma")
	eq(LibDetail.format_date("2026-12-07T21:20:04"), "07.12.2026, 21:20", "de: date pattern")
	eq(str(LibStarter.localized_names().get("Grass", "")), "Gras", "de: starter names are generated in the active language")
	eq(VideoTools.T("Conversion cancelled."), "Umwandlung abgebrochen.", "de: video catalog")
	check(VideoTools.install_hint().begins_with("ffmpeg wurde nicht gefunden"), "de: ffmpeg hint")
	# ids / kinds / categories never change with the language
	check(Library.has_item("starter-asset-fackel") and Library.has_item("starter-terrain-grass"), "starter ids are language-neutral")
	I18n.setup("en")
	eq(LibImport.T("Torch"), "Torch", "back to English (worker-thread table)")
	eq(I18n.t("Tiny##creature size"), "Tiny", "context suffix stripped in English")
	eq(I18n.t("Tags##library"), "Tags", "context suffix stripped in English (2)")
	eq(LibDetail._num(23.976), "23.98", "back to English")

# ---------------------------------------------------------------- fixtures

func _png(path: String, w: int, h: int, color: Color, seed_px: int = 0) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	img.set_pixel(seed_px % w, 0, Color(0.1, 0.9, 0.3))       # make content unique
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func _png_bytes(w: int, h: int, color: Color) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img.save_png_to_buffer()


func _token_png(path: String, px: int) -> String:
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	var r := px * 0.5
	for y in px:
		for x in px:
			if Vector2(x + 0.5 - r, y + 0.5 - r).length() < r - 1.0:
				img.set_pixel(x, y, Color(0.7, 0.2, 0.2))
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func _wav_bytes(seconds: float, freq: float = 440.0) -> PackedByteArray:
	var rate := 8000
	var n := int(seconds * rate)
	var out := PackedByteArray()
	out.resize(44 + n * 2)
	out.encode_u32(0, 0x46464952)
	out.encode_u32(4, 36 + n * 2)
	out.encode_u32(8, 0x45564157)
	out.encode_u32(12, 0x20746d66)
	out.encode_u32(16, 16)
	out.encode_u16(20, 1)
	out.encode_u16(22, 1)
	out.encode_u32(24, rate)
	out.encode_u32(28, rate * 2)
	out.encode_u16(32, 2)
	out.encode_u16(34, 16)
	out.encode_u32(36, 0x61746164)
	out.encode_u32(40, n * 2)
	for i in n:
		out.encode_s16(44 + i * 2, int(sin(TAU * freq * i / rate) * 12000.0))
	return out


func _wav(path: String, seconds: float, freq: float = 440.0) -> String:
	Store.write_bytes(path, _wav_bytes(seconds, freq))
	return path

# ---------------------------------------------------------------- starter

func _test_starter() -> void:
	var cols := Library.collections()
	var has_starter := false
	for c in cols:
		if c["id"] == "starter":
			has_starter = true
			check(int(c["count"]) >= 20, "starter collection has content (%d)" % int(c["count"]))
	check(has_starter, "starter collection exists")
	var lights := Library.query({"kind": "light", "collection": "starter"})
	eq(lights.size(), 6, "six starter light presets")
	var names := []
	for l in lights:
		names.append(l["name"])
	for n in ["Torch", "Candle", "Lantern", "Campfire", "Magical light", "Moonlight"]:
		check(names.has(n), "light preset " + n)
	var ldoc := Library.load_doc("starter-light-fackel")
	near(Store.f(ldoc.get("bright", 0)), 4.0, "torch bright")
	near(Store.f(ldoc.get("dim", 0)), 8.0, "torch dim")
	eq(str(ldoc.get("anim", {}).get("type", "")), "torch", "torch anim")

	var torch := Library.get_item("starter-asset-fackel")
	check(not torch.is_empty(), "composite Fackel exists")
	eq(str(torch.get("kind", "")), "composite", "Fackel is composite")
	var doc := Library.load_doc("starter-asset-fackel")
	var types := {}
	for c in doc.get("components", []):
		types[c["type"]] = c
	for t in ["sprite", "light", "sound", "particles"]:
		check(types.has(t), "Fackel has component " + t)
	if types.has("sprite"):
		var sid := str(types["sprite"]["sprite"]["asset_id"])
		check(Library.has_item(sid), "Fackel sprite references an existing image")
		check(FileAccess.file_exists(Library.file_path(sid)), "Fackel sprite file on disk")
		eq(Store.i(Library.get_item(sid)["meta"].get("w", 0)), 256, "torch image is 256 px")
	if types.has("sound"):
		var snd := str(types["sound"]["sound"]["asset_id"])
		check(Library.has_item(snd), "Fackel sound references an existing sound")
		eq(str(types["sound"]["sound"]["trigger"]), "proximity", "Fackel sound is proximity triggered")
		var stream := Library.get_audio(snd)
		check(stream != null, "starter fire wav loads")
		if stream != null:
			near(stream.get_length(), 6.0, "fire loop length", 0.1)
	eq(Library.query({"kind": "image", "category": "token", "collection": "starter"}).size(), 8, "eight starter tokens")
	eq(Library.query({"kind": "sound", "collection": "starter"}).size(), 3, "three starter sounds")
	eq(Library.query({"kind": "image", "category": "texture", "collection": "starter"}).size(), 2, "two starter textures")
	var state: Variant = Store.read_json(App.ws("library", "library.json"), {})
	check(state is Dictionary and Store.i(state.get("starter_version", 0)) == Library.STARTER_VERSION, "starter marker written")
	# ---- wave 3: seamless terrain / path / pattern / roof textures with tiling meta
	eq(Library.query({"category": "terrain", "collection": "starter"}).size(), 10, "ten starter terrains")
	eq(Library.query({"category": "path", "collection": "starter"}).size(), 6, "six starter paths")
	eq(Library.query({"category": "pattern", "collection": "starter"}).size(), 5, "five starter patterns")
	eq(Library.query({"category": "roof", "collection": "starter"}).size(), 2, "two starter roofs")
	for spec: Dictionary in LibTextures.SPECS:
		var tid := "starter-" + str(spec["id"])
		var tit := Library.get_item(tid)
		check(not tit.is_empty(), "starter texture " + tid)
		if tit.is_empty():
			continue
		check(FileAccess.file_exists(Library.file_path(tid)), tid + " file on disk")
		near(Store.f(tit["meta"].get("tile_cells", 0)), float(spec["tile_cells"]), tid + " tile_cells")
		check(Store.f(tit["meta"].get("ppc", 0)) > 0.0, tid + " ppc")
		if str(spec["category"]) == "path":
			near(Store.f(tit["meta"].get("path_width_cells", 0)), float(spec["path_width_cells"]), tid + " path width")
			eq(str(tit["meta"].get("tileable", "")), "x", tid + " tiles along x")
		else:
			eq(str(tit["meta"].get("tileable", "")), "xy", tid + " tiles both ways")
	var river := Library.get_item("starter-path-river")
	if not river.is_empty():
		near(Store.f(river["meta"]["ppc"]), 128.0, "river: 256 px high strip is 2 cells wide", 0.5)
		check(Library.describe(river).contains(Library.category_label("path")), "describe() uses the category label")
	eq(Library.category_label("terrain"), I18n.t("Terrain"), "category_label translates")
	eq(Library.category_label("nope"), "nope", "unknown category label falls back to the key")

# ---------------------------------------------------------------- storage

func _test_storage() -> void:
	var before := Library.item_count()
	var cdoc := Model.creature("Testgoblin")
	cdoc["cr"] = "1/4"
	cdoc["hp"] = 7
	var it := Library.create_item("creature", "Testgoblin", {"tags": ["Goblin", "grün"], "doc": cdoc})
	eq(Library.item_count(), before + 1, "create_item adds an item")
	eq(str(it["collection"]), "local", "default collection is local")
	eq(str(it["meta"].get("cr", "")), "1/4", "creature meta mirrors doc")
	var doc := Library.load_doc(it["id"])
	eq(Store.i(doc.get("hp", 0)), 7, "doc round trip")
	doc["hp"] = 9
	Library.save_doc(it["id"], doc)
	eq(Store.i(Library.load_doc(it["id"]).get("hp", 0)), 9, "save_doc persists")
	eq(Store.i(Library.get_item(it["id"])["meta"].get("hp", 0)), 9, "save_doc updates meta")

	it["name"] = "Goblin Boss"
	it["tags"] = ["Goblin", "Boss", "  boss_2 "]
	Library.save_item(it)
	eq(str(Library.get_item(it["id"])["name"]), "Goblin Boss", "save_item renames")
	check(Library.all_tags().has("Boss"), "tag index updated")
	check(not Library.all_tags().has("grün"), "removed tag dropped from index")
	check(Library.get_item(it["id"])["tags"].has("boss 2"), "tags are normalised")

	Library.flush()
	var path := App.ws("library", "collections", "local", "collection.json")
	var disk: Variant = Store.read_json(path)
	check(disk is Dictionary and disk.get("items") is Array, "collection.json written")
	var found := false
	if disk is Dictionary:
		for d in disk.get("items", []):
			if d["id"] == it["id"]:
				found = d["name"] == "Goblin Boss"
	check(found, "item persisted in collection.json")
	check(not FileAccess.file_exists(path + ".tmp"), "atomic save leaves no tmp file")

	var copy := Library.duplicate_item(it["id"])
	check(not copy.is_empty() and copy["id"] != it["id"], "duplicate_item")
	eq(Store.i(Library.load_doc(copy["id"]).get("hp", 0)), 9, "duplicate copies the doc")
	Library.delete_item(copy["id"])
	check(not Library.has_item(copy["id"]), "delete_item")
	check(not FileAccess.file_exists(App.ws("library", "collections", "local", "docs", str(copy["id"]) + ".json")), "delete removes doc file")

	for kind in ["map", "composite", "light"]:
		var x := Library.create_item(kind, "Neu " + kind)
		check(not Library.load_doc(x["id"]).is_empty(), "default doc for " + kind)
		Library.delete_item(x["id"])
	Library.set_favorite(it["id"], true)
	eq(Library.query({"favorite": true, "kind": "creature"}).size(), 1, "favorite filter")
	Library.delete_item(it["id"])

# ---------------------------------------------------------------- query

func _test_query() -> void:
	var col := Library.create_collection("Abfragetest")
	var cid := str(col["id"])
	var ids := []
	for i in 30:
		var tags := ["qt"]
		if i % 2 == 0:
			tags.append("gerade")
		if i % 3 == 0:
			tags.append("drei")
		var it := Library.create_item("creature" if i < 20 else "light", "Eintrag %d" % i, {"collection": cid, "tags": tags})
		ids.append(it["id"])
	eq(Library.query({"collection": cid}).size(), 30, "collection filter")
	eq(Library.query({"collection": cid, "kind": "light"}).size(), 10, "kind filter")
	eq(Library.query({"collection": cid, "kind": ["light", "creature"]}).size(), 30, "kind array filter")
	eq(Library.query({"tags": ["qt", "gerade"]}).size(), 15, "tag AND filter")
	eq(Library.query({"tags": ["gerade", "drei"]}).size(), 5, "two tags")
	eq(Library.query({"collection": cid, "text": "eintrag 1"}).size(), 12, "text filter (1, 10..19, 21)")
	eq(Library.query({"collection": cid, "text": "DREI eintrag"}).size(), 10, "text matches tags, all words")
	eq(Library.query({"collection": cid, "limit": 7}).size(), 7, "limit")
	var sorted := Library.query({"collection": cid})
	eq(str(sorted[2]["name"]), "Eintrag 2", "natural name sort")
	eq(str(sorted[10]["name"]), "Eintrag 10", "natural name sort (10)")
	var counts := Library.tag_counts({"collection": cid})
	eq(int(counts.get("gerade", 0)), 15, "tag_counts")
	eq(int(counts.get("qt", 0)), 30, "tag_counts all")
	check(Library.all_tags("light").has("qt"), "all_tags(kind)")
	eq(int(Library.kind_counts().get("light", 0)), 16, "kind_counts (10 + 6 starter)")
	Library.add_tags(ids.slice(0, 3), ["Batch"])
	eq(Library.query({"tags": ["Batch"]}).size(), 3, "add_tags")
	Library.remove_tags(ids, ["Batch"])
	eq(Library.query({"tags": ["Batch"]}).size(), 0, "remove_tags")
	eq(Library.query_ids({"collection": cid, "untagged": true}).size(), 0, "untagged filter")
	Library.delete_collection(cid)
	eq(Library.query({"tags": ["qt"]}).size(), 0, "delete_collection removes items")
	check(not DirAccess.dir_exists_absolute(Library.collection_dir(cid)), "collection folder removed")

# ---------------------------------------------------------------- guessing

func _test_guessing() -> void:
	var g := LibImport.guess_image("Dungeon_30x40.jpg", [], 2100, 2800)
	eq(str(g["category"]), "map_image", "30x40 => map image")
	near(Store.f(g["meta"].get("grid_px", 0)), 70.0, "grid px from 30x40")
	g = LibImport.guess_image("forest [22x17] 140ppi.png", [], 3080, 2380)
	near(Store.f(g["meta"].get("grid_px", 0)), 140.0, "grid px from ppi")
	eq(str(LibImport.guess_image("orc_token.png", [], 512, 512)["category"]), "token", "_token => token")
	eq(str(LibImport.guess_image("chair.png", [], 256, 256)["category"]), "object", "small => object")
	eq(str(LibImport.guess_image("whatever.jpg", [], 4000, 3000)["category"]), "map_image", "big => map image")
	eq(str(LibImport.guess_image("stone seamless.png", [], 512, 512)["category"]), "texture", "seamless => texture")
	eq(str(LibImport.guess_image("grass01.png", ["Pack", "Terrain"], 1024, 1024)["category"]), "terrain", "folder Terrain => terrain")
	eq(str(LibImport.guess_image("a.png", ["Paths"], 512, 128)["category"]), "path", "folder Paths => path")
	eq(str(LibImport.guess_image("b.png", ["Terrain", "Roofs"], 512, 512)["category"]), "roof", "innermost folder wins")
	eq(str(LibImport.guess_image("oak_planks.png", [], 512, 512)["category"]), "pattern", "name planks on a square tile => pattern")
	eq(str(LibImport.guess_image("cobble road.png", [], 1024, 256)["category"]), "path", "name road on a strip => path")
	eq(str(LibImport.guess_image("fence post.png", [], 200, 240)["category"]), "object", "fence object stays an object")
	eq(str(LibImport.guess_image("river crossing.jpg", [], 4000, 3000)["category"]), "map_image", "big river image stays a map")
	eq(LibImport.grid_from_name("cave 25x25 100px"), {"cols": 25, "rows": 25, "px": 100}, "grid_from_name")
	eq(LibImport.guess_sound("door_slam.wav", [], 1.2), "sfx", "short => sfx")
	eq(LibImport.guess_sound("Tavern Music.ogg", [], 200.0), "music", "music by name")
	eq(LibImport.guess_sound("forest night.ogg", [], 90.0), "ambience", "ambience by name")
	eq(LibImport.guess_sound("unknown.ogg", [], 400.0), "music", "long => music")
	eq(LibImport.safe_rel("../../etc/passwd"), "", "safe_rel rejects traversal")
	eq(LibImport.safe_rel("a/./b//c.png"), "a/b/c.png", "safe_rel normalises")
	var parsed: Variant = LibImport.parse_json_lenient("{ // c\n \"a\": [1, 2,], /* x */ \"b\": \"//no\", }")
	check(parsed is Dictionary and parsed.get("b") == "//no" and (parsed["a"] as Array).size() == 2, "lenient json")

# ---------------------------------------------------------------- single files

func _test_import_files() -> void:
	var map_png := _png(_tmp.path_join("single/Keller_20x15.png"), 1400, 1050, Color(0.3, 0.3, 0.35), 1)
	var it := Library.import_file(map_png)
	check(not it.is_empty(), "png import returns item")
	if it.is_empty():
		return
	eq(str(it["kind"]), "image", "png => image")
	eq(str(it["category"]), "map_image", "20x15 name => map_image")
	near(Store.f(it["meta"].get("grid_px", 0)), 70.0, "grid 70 px detected")
	eq(Store.i(it["meta"].get("w", 0)), 1400, "width in meta")
	eq(str(it["name"]), "Keller 20x15", "pretty name")
	check(FileAccess.file_exists(Library.file_path(it["id"])), "payload copied into the library")
	check(Library.file_path(it["id"]).begins_with(Library.collection_dir("local").path_join("files")), "payload under files/")
	check(str(it["source"].get("origin", "")).ends_with("Keller_20x15.png"), "provenance origin")
	check(not str(it["meta"].get("hash", "")).is_empty(), "content hash stored")

	var again := Library.import_file(map_png)
	eq(str(again.get("id", "")), str(it["id"]), "duplicate returns existing item")
	eq(int(Library.last_import_result().get("duplicates", 0)), 1, "duplicate counted")
	eq(int(Library.last_import_result().get("imported", -1)), 0, "duplicate not imported")

	var tok := Library.import_file(_token_png(_tmp.path_join("single/held.png"), 256))
	eq(str(tok.get("category", "")), "token", "round transparent art => token")
	var obj := Library.import_file(_png(_tmp.path_join("single/tisch.png"), 256, 128, Color(0.5, 0.3, 0.1), 2), {"tags": ["Möbel"]})
	eq(str(obj.get("category", "")), "object", "small image => object")
	check(obj.get("tags", []).has("Möbel"), "opts.tags applied")
	near(Store.f(obj.get("meta", {}).get("ppc", 0)), 256.0, "object ppc")

	var snd := Library.import_file(_wav(_tmp.path_join("single/klick.wav"), 0.5))
	eq(str(snd.get("kind", "")), "sound", "wav => sound")
	eq(str(snd.get("category", "")), "sfx", "short wav => sfx")
	near(Store.f(snd.get("meta", {}).get("duration", 0)), 0.5, "wav duration", 0.05)
	check(Library.get_audio(str(snd.get("id", ""))) != null, "get_audio(wav)")
	var amb := Library.import_file(_wav(_tmp.path_join("single/wind_loop.wav"), 14.0, 220.0))
	eq(str(amb.get("category", "")), "ambience", "loop wav => ambience")

	var vid := _tmp.path_join("single/film.mp4")
	Store.write_bytes(vid, PackedByteArray([0, 0, 0, 1]))
	check(Library.import_file(vid).is_empty(), "broken video is not imported")
	var res := Library.last_import_result()
	check(res["errors"].size() == 1 and str(res["errors"][0]).contains("the video cannot be converted"), "clear message for a video that cannot be converted")
	check(Library.query_ids({"kind": "video"}).is_empty(), "failed video leaves no item")
	check(Array(Store.walk(Library.collection_dir("local").path_join("files"))).filter(func(p: String) -> bool: return p.contains("film")).is_empty(), "failed video leaves no files")
	check(Library.import_file(_tmp.path_join("single/nope.png")).is_empty(), "missing file handled")

	if not App.is_headless() or true:
		var tex := Library.get_texture(it["id"])
		check(tex != null, "get_texture")
		if tex != null:
			eq(tex.get_width(), 1400, "texture width")
			check(is_same(tex, Library.get_texture(it["id"])), "texture cache hit")
			check(Library.texture_cache_bytes() > 0, "texture cache accounting")
		near(Library.texture_scale(it["id"]), 1.0, "texture_scale")
	Library.delete_item(it["id"])
	check(not FileAccess.file_exists(Library.file_path(it["id"])) , "delete removes payload")
	check(Library.get_texture(it["id"]) == null, "texture dropped on delete")

# ---------------------------------------------------------------- folder (async)

func _test_import_folder_async() -> void:
	var dir := _tmp.path_join("Mein Pack")
	_png(dir.path_join("Wald/Bäume/eiche.png"), 200, 200, Color(0.1, 0.5, 0.1), 3)
	_png(dir.path_join("Wald/busch.png"), 100, 100, Color(0.2, 0.6, 0.1), 4)
	_wav(dir.path_join("Sounds/rain_loop.wav"), 1.0, 300.0)
	Store.write_text(dir.path_join("readme.txt"), "hello")
	var progress := [0]
	var on_p := func(_d: int, _t: int, _l: String) -> void: progress[0] += 1
	Library.import_progress.connect(on_p)
	Library.import_paths(PackedStringArray([dir]), {"silent": true})
	check(Library.is_busy(), "import job queued")
	await Library.wait_idle()
	Library.import_progress.disconnect(on_p)
	var res := Library.last_import_result()
	eq(int(res.get("imported", 0)), 3, "folder: 3 files imported")
	check(progress[0] > 0, "progress signal emitted")
	var oak := Library.query({"text": "eiche"})
	eq(oak.size(), 1, "folder item found")
	if oak.size() == 1:
		check(oak[0]["tags"].has("Wald") and oak[0]["tags"].has("Bäume"), "subfolders become tags")
		check(str(oak[0]["file"]).contains("Mein Pack/Wald/Bäume"), "folder structure kept under files/")
	var rain := Library.query({"text": "rain", "kind": "sound"})      # "rain" also matches the category word "terrain"
	check(rain.size() == 1 and rain[0]["category"] == "ambience" and rain[0]["tags"].has("Sounds"), "folder sound")

# ---------------------------------------------------------------- zip

func _test_zip() -> void:
	var path := _tmp.path_join("Testpaket.zip")
	var zp := ZIPPacker.new()
	eq(zp.open(path), OK, "zip create")
	var files := {
		"Pack/dmc_package.json": JSON.stringify({
			"name": "Höhlenpaket", "author": "Tester", "license": "CC BY 4.0", "tags": ["Höhle"],
			"items": {"Objekte/stein.png": {"name": "Großer Stein", "category": "object", "tags": ["Fels"]}},
		}).to_utf8_buffer(),
		"Pack/Objekte/stein.png": _png_bytes(64, 64, Color(0.4, 0.4, 0.4)),
		"Pack/Objekte/Pilze/pilz.png": _png_bytes(32, 48, Color(0.8, 0.2, 0.2)),
		"Pack/Audio/tropfen.wav": _wav_bytes(0.4, 900.0),
		"Pack/../../evil.png": _png_bytes(8, 8, Color.RED),
		"Pack/__MACOSX/._stein.png": PackedByteArray([1, 2, 3]),
		"Pack/liesmich.txt": "x".to_utf8_buffer(),
	}
	for name: String in files:
		zp.start_file(name)
		zp.write_file(files[name])
		zp.close_file()
	zp.close()
	var first := Library.import_file(path)
	var res := Library.last_import_result()
	eq(int(res.get("imported", 0)), 3, "zip: 3 entries imported")
	check(not first.is_empty(), "zip import returns an item")
	eq((res.get("collections", []) as Array).size(), 1, "zip with manifest creates a collection")
	if (res.get("collections", []) as Array).is_empty():
		return
	var cid := str(res["collections"][0])
	var cname := ""
	for c in Library.collections():
		if c["id"] == cid:
			cname = str(c["name"])
			eq(str(c["source"].get("license", "")), "CC BY 4.0", "collection license from manifest")
	eq(cname, "Höhlenpaket", "collection named by manifest")
	var stone := Library.query({"collection": cid, "text": "stein"})
	check(stone.size() == 1 and stone[0]["name"] == "Großer Stein", "manifest item override (name)")
	if stone.size() == 1:
		check(stone[0]["tags"].has("Fels") and stone[0]["tags"].has("Höhle") and stone[0]["tags"].has("Objekte"), "manifest + folder tags")
		eq(str(stone[0]["source"].get("author", "")), "Tester", "provenance author")
	var mush := Library.query({"collection": cid, "text": "pilz"})
	check(mush.size() == 1 and mush[0]["tags"].has("Pilze"), "nested zip folders => tags")
	eq(Library.query({"collection": cid, "kind": "sound"}).size(), 1, "zip sound")
	check(not FileAccess.file_exists(App.ws("library", "evil.png")) and not FileAccess.file_exists(App.ws("library", "collections", "evil.png")), "zip path traversal blocked")
	eq(Library.query({"text": "evil"}).size(), 0, "traversal entry not imported")
	var blocked := false
	for e in res["errors"]:
		if str(e).contains("unsafe path"):
			blocked = true
	check(blocked, "traversal entry reported")
	for id in Library.query_ids({"collection": cid}):
		check(Library.file_path(id).begins_with(Library.collection_dir(cid)), "zip payload inside collection dir")

# ---------------------------------------------------------------- dungeondraft pack

## Build a Godot 3 "GDPC" v1 pack: header (magic, version, 3x engine version, 16 reserved u32),
## file count, index entries (path len, path padded to 4, offset u64, size u64, md5), file data.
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


func _test_pack() -> void:
	var pid := "AbCd1234"
	var pre := "res://packs/%s/" % pid
	var files := {
		"res://packs/%s.json" % pid: JSON.stringify({"name": "Test Dungeon Pack", "id": pid, "version": "2", "author": "Kartenmacher", "allow_3rd_party_mapping_software_to_read": true}).to_utf8_buffer(),
		pre + "textures/objects/Furniture/chair.png": _png_bytes(128, 128, Color(0.5, 0.3, 0.2)),
		pre + "textures/objects/bed.png": _png_bytes(256, 512, Color(0.6, 0.6, 0.8)),
		pre + "textures/portals/door.png": _png_bytes(256, 64, Color(0.4, 0.2, 0.1)),
		pre + "textures/walls/stone.png": _png_bytes(512, 64, Color(0.5, 0.5, 0.5)),
		pre + "textures/walls/stone_end.png": _png_bytes(64, 64, Color(0.45, 0.45, 0.45)),
		pre + "textures/lights/soft.png": _png_bytes(64, 64, Color(1, 1, 1, 0.5)),
		pre + "textures/terrain/grass.png": _png_bytes(256, 256, Color(0.2, 0.6, 0.2)),
		pre + "textures/patterns/colorable/tiles.png": _png_bytes(128, 128, Color(0.9, 0.9, 0.9)),
		pre + "textures/paths/road.png": _png_bytes(512, 128, Color(0.5, 0.4, 0.3)),
		pre + "textures/roofs/Slate/shingles.png": _png_bytes(256, 256, Color(0.3, 0.3, 0.4)),
		pre + "textures/tilesets/simple/dungeon.png": _png_bytes(512, 256, Color(0.35, 0.3, 0.3)),
		pre + "data/default.dungeondraft_tags": JSON.stringify({
			"tags": {"Seating": ["textures/objects/Furniture/chair.png"], "Bedroom": ["textures/objects/bed.png", "textures/objects/Furniture/chair.png"]},
			"sets": {"Interior": ["Seating", "Bedroom"]},
		}).to_utf8_buffer(),
		pre + "data/walls/stone.dungeondraft_wall": JSON.stringify({"path": "textures/walls/stone.png", "color": "7f7f7f"}).to_utf8_buffer(),
	}
	var path := _tmp.path_join("test.dungeondraft_pack")
	_build_pack(path, files)

	var index := LibImport.read_pack_index(path)
	check(index["ok"], "pack index parsed: " + str(index["error"]))
	eq((index["files"] as Array).size(), files.size(), "pack index file count")

	Library.import_file(path)
	var res := Library.last_import_result()
	eq(int(res.get("imported", 0)), 10, "pack: 10 textures imported (wall end is attached, not an item)")
	eq((res.get("collections", []) as Array).size(), 1, "pack creates its own collection")
	if (res.get("collections", []) as Array).is_empty():
		return
	var cid := str(res["collections"][0])
	check(cid.begins_with("dd-"), "pack collection id")
	var by_name := {}
	for it in Library.query({"collection": cid}):
		by_name[it["name"]] = it
	for n in ["chair", "bed", "door", "stone", "soft", "grass", "tiles", "road", "dungeon"]:
		check(by_name.has(n), "pack item " + n)
	if by_name.size() < 7:
		return
	eq(str(by_name["chair"]["category"]), "object", "objects => object")
	eq(str(by_name["door"]["category"]), "portal", "portals => portal")
	eq(str(by_name["stone"]["category"]), "wall", "walls => wall")
	eq(str(by_name["soft"]["category"]), "light_texture", "lights => light_texture")
	eq(str(by_name["grass"]["category"]), "terrain", "terrain => terrain")
	near(Store.f(by_name["grass"]["meta"].get("tile_cells", 0)), 1.0, "terrain tile_cells from 256 px")
	eq(str(by_name["grass"]["meta"].get("tileable", "")), "xy", "terrain tiles both ways")
	eq(str(by_name["road"]["category"]), "path", "paths => path")
	near(Store.f(by_name["road"]["meta"].get("path_width_cells", 0)), 0.5, "path width from 128 px height")
	near(Store.f(by_name["road"]["meta"].get("tile_cells", 0)), 2.0, "path tile length from 512 px")
	eq(str(by_name["road"]["meta"].get("tileable", "")), "x", "paths tile horizontally")
	eq(str(by_name["dungeon"]["category"]), "pattern", "tilesets => pattern")
	eq(str(by_name["dungeon"]["meta"].get("dd_tileset", "")), "simple", "tileset type kept")
	var roofs := Library.query({"collection": cid, "category": "roof"})
	eq(roofs.size(), 1, "roofs => roof")
	if roofs.size() == 1:
		eq(str(roofs[0]["meta"].get("roof_part", "")), "shingles", "roof part from file name")
		eq(str(roofs[0]["meta"].get("roof_set", "")), "Slate", "roof set from folder")
	eq(str(by_name["tiles"]["category"]), "pattern", "patterns => pattern")
	check(by_name["tiles"]["meta"].get("colorable", false) == true, "colorable pattern flagged")
	var ct: Array = by_name["chair"]["tags"]
	check(ct.has("Seating") and ct.has("Bedroom") and ct.has("Furniture"), "tags from tag file + subfolder: " + str(ct))
	check(by_name["bed"]["tags"].has("Bedroom") and not by_name["bed"]["tags"].has("Seating"), "tag mapping per file")
	check(by_name["grass"]["tags"].has("Terrain"), "folder tag")
	var wall_end := str(by_name["stone"]["meta"].get("wall_end", ""))
	check(not wall_end.is_empty() and FileAccess.file_exists(Library.collection_dir(cid).path_join(wall_end)), "wall end cap extracted")
	eq(str(by_name["stone"]["meta"].get("color", "")), "#7f7f7f", "wall colour from data file")
	eq(str(by_name["chair"]["source"].get("author", "")), "Kartenmacher", "pack provenance")
	eq(str(by_name["chair"]["source"].get("via", "")), "dungeondraft_pack", "pack provenance via")
	var img := Image.load_from_file(Library.file_path(by_name["bed"]["id"]))
	check(img != null and img.get_size() == Vector2i(256, 512), "extracted texture decodes")

	# locked pack is refused politely
	var locked := {
		"res://packs/Lock0001.json": JSON.stringify({"name": "Gesperrt", "id": "Lock0001", "allow_3rd_party_mapping_software_to_read": false}).to_utf8_buffer(),
		"res://packs/Lock0001/textures/objects/x.png": _png_bytes(16, 16, Color.BLUE),
	}
	var lpath := _tmp.path_join("locked.dungeondraft_pack")
	_build_pack(lpath, locked)
	var n := Library.item_count()
	check(Library.import_file(lpath).is_empty(), "locked pack not imported")
	eq(Library.item_count(), n, "locked pack adds nothing")
	var lres := Library.last_import_result()
	check(lres["errors"].size() == 1 and str(lres["errors"][0]).contains("for Dungeondraft only"), "locked pack message")
	eq((lres.get("collections", []) as Array).size(), 0, "locked pack creates no collection")

	Store.write_bytes(_tmp.path_join("junk.dungeondraft_pack"), "not a pack at all, just text that is long enough to pass the size check ..........................".to_utf8_buffer())
	check(Library.import_file(_tmp.path_join("junk.dungeondraft_pack")).is_empty(), "junk pack rejected")

# ---------------------------------------------------------------- uvtt

func _test_uvtt() -> void:
	var ppg := 50
	var data := {
		"format": 0.3,
		"resolution": {"map_origin": {"x": 1, "y": 2}, "map_size": {"x": 8, "y": 6}, "pixels_per_grid": ppg},
		"line_of_sight": [
			[{"x": 1, "y": 2}, {"x": 9, "y": 2}, {"x": 9, "y": 8}],
			[{"x": 3.5, "y": 4}, {"x": 3.5, "y": 6}],
		],
		"objects_line_of_sight": [
			[{"x": 5, "y": 5}, {"x": 6, "y": 5}, {"x": 6, "y": 6}, {"x": 5, "y": 6}, {"x": 5, "y": 5}],
		],
		"portals": [
			{"position": {"x": 4, "y": 2}, "bounds": [{"x": 3.5, "y": 2}, {"x": 4.5, "y": 2}], "rotation": 0, "closed": true, "freestanding": false},
			{"position": {"x": 9, "y": 5}, "bounds": [{"x": 9, "y": 4.5}, {"x": 9, "y": 5.5}], "rotation": 1.57, "closed": false, "freestanding": false},
		],
		"environment": {"baked_lighting": false, "ambient_light": "ff404040"},
		"lights": [
			{"position": {"x": 3, "y": 4}, "range": 6, "intensity": 1.5, "color": "ffff8800", "shadows": true},
			{"position": {"x": 7, "y": 7}, "range": 2, "intensity": 0.5, "color": "ff0000ff", "shadows": false},
		],
		"image": Marshalls.raw_to_base64(_png_bytes(8 * ppg, 6 * ppg, Color(0.25, 0.22, 0.2))),
	}
	var path := _tmp.path_join("Gruft der Schatten.dd2vtt")
	Store.write_text(path, JSON.stringify(data))
	var item := Library.import_file(path, {"tags": ["VTT"]})
	check(not item.is_empty(), "uvtt import returns item")
	if item.is_empty():
		return
	eq(str(item["kind"]), "map", "uvtt returns the map item")
	eq(str(item["name"]), "Gruft der Schatten", "map name")
	check(item["tags"].has("VTT"), "uvtt tags")
	eq(int(Library.last_import_result().get("imported", 0)), 2, "uvtt creates image + map")
	var doc := Library.load_doc(item["id"])
	eq(Store.v2(doc["size"]), Vector2(400, 300), "map size px")
	near(Store.f(doc["grid"]["px"]), 50.0, "grid px")
	eq((doc["images"] as Array).size(), 1, "one map image")
	var img_item := Library.get_item(str(doc["images"][0]["asset_id"]))
	check(not img_item.is_empty() and img_item["kind"] == "image" and img_item["category"] == "map_image", "embedded image extracted as map_image")
	if not img_item.is_empty():
		eq(Store.i(img_item["meta"].get("w", 0)), 400, "image width")
		near(Store.f(img_item["meta"].get("grid_px", 0)), 50.0, "image grid px")
		check(FileAccess.file_exists(Library.file_path(img_item["id"])), "image payload on disk")
	eq(str(item["meta"].get("thumb_asset", "")), str(img_item.get("id", "x")), "map thumbnail asset")

	var walls: Array = doc["walls"]
	eq(walls.size(), 5, "2 walls + 1 object outline + 2 portals")
	if walls.size() == 5:
		# origin (1,2) is subtracted, then * 50
		eq(Store.points(walls[0]["points"]), PackedVector2Array([Vector2(0, 0), Vector2(400, 0), Vector2(400, 300)]), "wall 1 points px")
		eq(Store.points(walls[1]["points"]), PackedVector2Array([Vector2(125, 100), Vector2(125, 200)]), "wall 2 points px")
		eq(Store.i(walls[0]["door"]), Model.DOOR_NONE, "plain wall is no door")
		eq(Store.i(walls[0]["sight"]), Model.SENSE_NORMAL, "wall blocks sight")
		eq((walls[2]["points"] as Array).size(), 4, "closed outline drops repeated end point")
		check(walls[2]["closed"] == true, "object outline closed")
		eq(Store.i(walls[3]["door"]), Model.DOOR_DOOR, "portal => door")
		eq(Store.i(walls[3]["door_state"]), Model.DOOR_CLOSED, "closed portal")
		eq(Store.points(walls[3]["points"]), PackedVector2Array([Vector2(125, 0), Vector2(175, 0)]), "door bounds px")
		eq(Store.i(walls[4]["door_state"]), Model.DOOR_OPEN, "open portal")
		eq(Store.points(walls[4]["points"]), PackedVector2Array([Vector2(400, 125), Vector2(400, 175)]), "door 2 bounds px")
	var lights: Array = doc["lights"]
	eq(lights.size(), 2, "two lights")
	if lights.size() == 2:
		eq(Store.v2(lights[0]["pos"]), Vector2(100, 100), "light position px")
		near(Store.f(lights[0]["dim"]), 6.0, "light range => dim (cells)")
		near(Store.f(lights[0]["bright"]), 3.0, "bright = half range")
		eq(str(lights[0]["color"]), "#ff8800", "light colour (AARRGGBB)")
		near(Store.f(lights[0]["intensity"]), 1.5, "light intensity")
		check(lights[0]["shadows"] == true and lights[1]["shadows"] == false, "light shadows flag")
		check(lights[0]["enabled"] == true, "lights enabled when not baked")
		eq(str(lights[1]["color"]), "#0000ff", "light 2 colour")
	near(Store.f(doc["environment"]["darkness"]), 0.75, "ambient light => darkness")
	eq(str(doc["environment"]["ambient"]), "#ffffff", "neutral ambient tint")
	eq(Store.i(item["meta"].get("walls", 0)), 5, "map meta wall count")

	# pure conversion: baked lighting disables lights
	data.erase("image")
	data["environment"]["baked_lighting"] = true
	var baked := LibImport.uvtt_to_map(data, "x")
	check(baked["lights"][0]["enabled"] == false, "baked lighting => lights disabled")
	near(Store.f(baked["environment"]["darkness"]), 0.0, "baked lighting => no darkness")
	eq(Store.v2(baked["size"]), Vector2(400, 300), "size from map_size when there is no image")

	var again := Library.import_file(path)
	eq(str(again.get("id", "")), str(item["id"]), "uvtt duplicate detected")
	Store.write_text(_tmp.path_join("kaputt.uvtt"), "{\"nope\": 1}")
	check(Library.import_file(_tmp.path_join("kaputt.uvtt")).is_empty(), "invalid uvtt rejected")

# ---------------------------------------------------------------- thumbnails

func _test_thumbnails() -> void:
	eq(Library.thumb_bucket(64), 128, "bucket 128")
	eq(Library.thumb_bucket(200), 256, "bucket 256")
	eq(Library.thumb_bucket(4000), 512, "bucket clamps")
	var it := Library.import_file(_png(_tmp.path_join("thumb/Breit.png"), 1000, 500, Color(0.2, 0.4, 0.8), 9))
	check(not it.is_empty(), "thumb source imported")
	if it.is_empty():
		return
	var cache := Library.thumb_cache_path(it["id"], 128)
	check(cache.begins_with(App.cache_dir("thumbs")) and cache.ends_with(".webp"), "thumb cache path")
	check(not FileAccess.file_exists(cache), "no thumb before first request")
	# pure Image path (no GPU): build + cache, then read back from the cache
	var img: Image = Library.make_thumbnail_image(Library.file_path(it["id"]), cache, 128)
	check(img != null and img.get_width() == 128 and img.get_height() == 64, "thumbnail fits bucket, keeps aspect")
	check(FileAccess.file_exists(cache), "thumbnail written to disk cache")
	var mtime := FileAccess.get_modified_time(cache)
	var img2: Image = Library.make_thumbnail_image("/nonexistent/source.png", cache, 128)
	check(img2 != null and img2.get_width() == 128, "second call served from disk cache")
	eq(FileAccess.get_modified_time(cache), mtime, "cache not rewritten")
	check(Library.thumb_cache_path(it["id"], 256) != cache, "bucket specific cache files")
	# one decode of the source fills the bigger buckets too; smaller ones are derived from a cached bigger one
	var big := Library.import_file(_png(_tmp.path_join("thumb/Riesig.png"), 2000, 1000, Color(0.6, 0.3, 0.1), 11))
	var c128 := Library.thumb_cache_path(big["id"], 128)
	var c256 := Library.thumb_cache_path(big["id"], 256)
	var c512 := Library.thumb_cache_path(big["id"], 512)
	var t256: Image = Library.make_thumbnail_image(Library.file_path(big["id"]), c256, 256)
	check(t256 != null and t256.get_width() == 256 and t256.get_height() == 128, "256 thumbnail")
	check(FileAccess.file_exists(c256) and FileAccess.file_exists(c512), "decoding once also caches the bigger bucket")
	check(not FileAccess.file_exists(c128), "smaller buckets are made on demand")
	var t128: Image = Library.make_thumbnail_image("/nonexistent/source.png", c128, 128)
	check(t128 != null and t128.get_width() == 128 and FileAccess.file_exists(c128), "smaller bucket derived from a cached bigger one")
	var t512: Image = Library.make_thumbnail_image("/nonexistent/source.png", c512, 512)
	check(t512 != null and t512.get_width() == 512 and t512.get_height() == 256, "bigger bucket served from the sibling cache file")
	check(Library.make_thumbnail_image("/nonexistent/source.png", App.cache_dir("thumbs").path_join("zz/none_512.webp"), 512) == null, "missing source -> null")
	eq(Library.thumb_cache_path("starter-light-fackel", 128), "", "no cache path for non-image items")

	# async API: callbacks always arrive (texture may be a dummy in headless mode)
	var got := {"n": 0, "tex": null, "light": 0, "map": 0, "missing": 0}
	Library.request_thumbnail(it["id"], func(t: Texture2D) -> void:
		got["n"] += 1
		got["tex"] = t, 256)
	Library.request_thumbnail(it["id"], func(_t: Texture2D) -> void: got["n"] += 1, 256)
	Library.request_thumbnail("starter-light-fackel", func(t: Texture2D) -> void: got["light"] += 1 if t != null else 0)
	Library.request_thumbnail("starter-asset-fackel", func(_t: Texture2D) -> void: got["map"] += 1)
	Library.request_thumbnail("does-not-exist", func(t: Texture2D) -> void: got["missing"] += 1 if t == null else 0)
	var guard := 0
	while (got["n"] < 2 or got["map"] < 1) and guard < 600:
		await get_tree().process_frame
		guard += 1
	eq(got["n"], 2, "both thumbnail callbacks fired (shared request)")
	eq(got["light"], 1, "light preset thumbnail")
	eq(got["map"], 1, "composite thumbnail via sprite asset")
	eq(got["missing"], 1, "unknown id => null")
	check(FileAccess.file_exists(Library.thumb_cache_path(it["id"], 256)), "async thumbnail cached on disk")
	if not App.is_headless():
		check(got["tex"] is Texture2D and (got["tex"] as Texture2D).get_width() == 256, "thumbnail texture size")

	var tex_cb := {"n": 0}
	Library.request_texture(it["id"], func(_t: Texture2D) -> void: tex_cb["n"] += 1)
	Library.request_texture(it["id"], func(_t: Texture2D) -> void: tex_cb["n"] += 1)
	guard = 0
	while tex_cb["n"] < 2 and guard < 600:
		await get_tree().process_frame
		guard += 1
	eq(tex_cb["n"], 2, "request_texture de-duplicates and calls back")
	var aud := {"n": 0}
	Library.request_audio("starter-snd-wind", func(s: AudioStream) -> void: aud["n"] += 1 if s != null else 0)
	guard = 0
	while aud["n"] < 1 and guard < 600:
		await get_tree().process_frame
		guard += 1
	eq(aud["n"], 1, "request_audio")

	# a failed thumbnail (file not readable at that moment) is not failed for good: it is retried
	var flaky := Library.import_file(_png(_tmp.path_join("thumb/Wackelig.png"), 900, 900, Color(0.7, 0.7, 0.2), 13))
	var fpath := Library.file_path(flaky["id"])
	DirAccess.rename_absolute(fpath, fpath + ".away")
	var fr := {"n": 0, "tex": null}
	var on_flaky := func(t: Texture2D) -> void:
		fr["n"] += 1
		fr["tex"] = t
	Library.request_thumbnail(flaky["id"], on_flaky, 256)
	guard = 0
	while fr["n"] < 1 and guard < 600:
		await get_tree().process_frame
		guard += 1
	var failed: Dictionary = Library.get("_thumb_failed")
	var fkey := str(Library.call("_thumb_key", Library.get_item(flaky["id"]), 256))
	check(fr["n"] == 1 and failed.has(fkey), "unreadable source: placeholder answer, failure remembered")
	DirAccess.rename_absolute(fpath + ".away", fpath)
	Library.request_thumbnail(flaky["id"], on_flaky, 256)
	eq(fr["n"], 2, "inside the retry delay the placeholder is answered at once")
	check(fr["tex"] == Library.kind_icon(Library.get_item(flaky["id"])), "placeholder tile while failed")
	failed[fkey][1] = Time.get_ticks_msec() - 60000         # the retry delay has passed
	Library.request_thumbnail(flaky["id"], on_flaky, 256)
	guard = 0
	while fr["n"] < 3 and guard < 600:
		await get_tree().process_frame
		guard += 1
	check(fr["n"] == 3 and not failed.has(fkey) and fr["tex"] != Library.kind_icon(Library.get_item(flaky["id"])), "retry after the delay delivers the thumbnail")

# ---------------------------------------------------------------- reload from disk

func _test_reload() -> void:
	var count := Library.item_count()
	var tags := Library.all_tags().size()
	Library.flush()
	Library.call("_reload")
	check(not Library.is_loaded(), "reload starts asynchronously")
	await Library.wait_idle()
	eq(Library.item_count(), count, "all items survive a reload from disk")
	eq(Library.all_tags().size(), tags, "tags survive a reload")
	check(Library.has_item("starter-asset-fackel"), "starter still there, not regenerated twice")
	eq(Library.query({"kind": "light", "collection": "starter"}).size(), 6, "no duplicate starter content")
	# big index: thousands of items stay fast
	var col := str(Library.create_collection("Masse")["id"])
	var t0 := Time.get_ticks_msec()
	for i in 5000:
		Library.create_item("handout", "Massenobjekt %d" % i, {"collection": col, "tags": ["masse", "g%d" % (i % 10)]})
	var t1 := Time.get_ticks_msec()
	var ids := Library.query_ids({"tags": ["g3"], "text": "massenobjekt"})
	var t2 := Time.get_ticks_msec()
	eq(ids.size(), 500, "query in 5000 items")
	check(t2 - t1 < 400, "query stays fast (%d ms)" % (t2 - t1))
	check(t1 - t0 < 6000, "bulk create stays fast (%d ms)" % (t1 - t0))
	Library.flush()
	Library.delete_collection(col)


# ---------------------------------------------------------------- visual QA regressions

func _test_polish() -> void:
	# a square object with a transparent padding is NOT a token; round art is
	var square := Image.create(192, 192, false, Image.FORMAT_RGBA8)
	square.fill_rect(Rect2i(10, 10, 172, 172), Color(0.4, 0.3, 0.2, 1.0))
	check(not LibImport.looks_like_token(square), "padded square object is not a token")
	var disc := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			if Vector2(x - 127.5, y - 127.5).length() <= 124.0:
				disc.set_pixel(x, y, Color(0.7, 0.2, 0.2, 1.0))
	check(LibImport.looks_like_token(disc), "round art is a token")
	# German collation: umlauts sort with their base letter
	var a := Library.create_item("light", "Öllampe QA")
	var b := Library.create_item("light", "Ork-Fackel QA")
	var c := Library.create_item("light", "Zwergenlaterne QA")
	var ids := Array(Library.query_ids({"kind": "light", "text": "qa"}))
	eq(ids, [a["id"], b["id"], c["id"]], "umlaut names sort next to their base letter")
	Library.delete_items([a["id"], b["id"], c["id"]])
	eq(LibDetail._num(32.0), "32", "whole numbers without decimals")
	eq(LibDetail._num(23.976), "23.98", "decimal point (English)")
	eq(LibDetail.format_date("2026-12-07T21:20:04"), "2026-12-07, 21:20", "ISO-like date (English)")
	# compact list layout below the threshold, grid above
	var br := AssetBrowser.new()
	add_child(br)
	br.icon_size = 48.0
	check(br.is_compact() and br.list.icon_mode == ItemList.ICON_MODE_LEFT and br.list.max_text_lines == 1, "small thumbnails -> compact list")
	br.icon_size = 104.0
	br.size = Vector2(UI.s(900), UI.s(700))        # (a list too low for a two-line tile shows one line)
	for i in 4:
		await get_tree().process_frame
	check(not br.is_compact() and br.list.icon_mode == ItemList.ICON_MODE_TOP and br.list.max_text_lines == 2, "normal thumbnails -> grid")
	check(br.list.fixed_column_width >= UI.s(AssetBrowser.MIN_COLUMN), "grid column has room for captions")
	br.queue_free()
