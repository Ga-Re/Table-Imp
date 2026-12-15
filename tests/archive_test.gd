extends Node
## 7z and RAR archives (library/lib_archive.gd): reading, import, rules, marketplace, hostile and broken files.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/archive_test.gd

const FX := "res://tests/fixtures/archives/"

var failures := 0
var _tmp := ""
var _base := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func wait_for(cond: Callable, seconds: float = 15.0) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return bool(cond.call())


func png(w: int, h: int, c: Color) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(c)
	return img.save_png_to_buffer()


func pack_files(r: float) -> Dictionary:
	return {"Pack/Maps/Höhle.png": png(700, 490, Color(r, 0.1, 0.6)), "Pack/Textures/grass.png": png(256, 256, Color(r, 0.2, 0.6)), "Pack/Tokens/Orc.png": png(128, 128, Color(r, 0.4, 0.6))}


## 7z made with the system's bsdtar.
func make_7z(name: String, files: Dictionary, link: String = "") -> String:
	var src := _tmp.path_join("src-" + name)
	for f: String in files:
		Store.write_bytes(src.path_join(f), files[f])
	if not link.is_empty():
		OS.execute("/bin/ln", ["-s", link, src.path_join("Pack/outside")])
	var out := _tmp.path_join(name)
	OS.execute("/usr/bin/env", ["LC_ALL=en_US.UTF-8", "/usr/bin/tar", "--format", "7zip", "-cf", out, "-C", src, "Pack"])
	return out


func crc32(b: PackedByteArray) -> int:
	var c := 0xffffffff
	for x in b:
		c ^= x
		for _i in 8:
			c = (c >> 1) ^ (0xedb88320 if c & 1 else 0)
	return c ^ 0xffffffff


func vint(v: int) -> PackedByteArray:
	var out := PackedByteArray()
	while v >= 0x80:
		out.append((v & 0x7f) | 0x80)
		v >>= 7
	out.append(v)
	return out


func u32(v: int) -> PackedByteArray:
	var b := PackedByteArray([0, 0, 0, 0])
	b.encode_u32(0, v)
	return b


func rar_block(body: PackedByteArray, data: PackedByteArray = PackedByteArray()) -> PackedByteArray:
	var h := vint(body.size()) + body
	return u32(crc32(h)) + h + data


## RAR 5 with stored (not compressed) files.
func make_rar(name: String, files: Dictionary) -> String:
	var b := PackedByteArray([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00]) + rar_block(PackedByteArray([1, 0, 0]))
	for f: String in files:
		var data: PackedByteArray = files[f]
		var n := f.to_utf8_buffer()
		b += rar_block(vint(2) + vint(2) + vint(data.size()) + vint(4) + vint(data.size()) + vint(0x1a4) + u32(crc32(data)) + vint(0) + vint(1) + vint(n.size()) + n, data)
	b += rar_block(PackedByteArray([5, 0, 0]))
	var out := _tmp.path_join(name)
	Store.write_bytes(out, b)
	return out


func run() -> void:
	get_window().size = Vector2i(1200, 800)
	_tmp = App.cache_dir("archive_test")
	_base = App.cache_dir("import_tmp")
	await Library.wait_idle()
	check(not LibArchive.programs().is_empty(), "this computer can unpack 7z and RAR")
	test_read()
	test_errors()
	test_links()
	await test_import()
	await test_market()
	print("archive_test: %d failure(s)" % failures)


func test_read() -> void:
	for p: String in [make_7z("read.7z", pack_files(0.05)), make_rar("read.rar", pack_files(0.05))]:
		check(not LibArchive.is_ready(p, _base), "%s: not unpacked yet" % p.get_file())
		var a := LibArchive.open(p, _base)
		eq(a.error, "", "%s: opens" % p.get_file())
		var names := Array(a.get_files())
		names.sort()
		eq(names, ["Pack/Maps/Höhle.png", "Pack/Textures/grass.png", "Pack/Tokens/Orc.png"], "%s: names with umlauts" % p.get_file())
		eq(a.read_file("Pack/Tokens/Orc.png"), pack_files(0.05)["Pack/Tokens/Orc.png"], "%s: content" % p.get_file())
		eq(int(a.sizes()["Pack/Tokens/Orc.png"]), a.read_file("Pack/Tokens/Orc.png").size(), "%s: sizes" % p.get_file())
		a.close()
		check(LibArchive.is_ready(p, _base), "%s: stays for the import" % p.get_file())
		a = LibArchive.open(p, _base)
		a.close(true)
		check(not LibArchive.is_ready(p, _base) and not DirAccess.dir_exists_absolute(LibArchive.folder_for(p, _base)), "%s: scratch folder removed" % p.get_file())
	var solid := LibArchive.open(ProjectSettings.globalize_path(FX + "test_read_format_rar5_solid.rar"), _base)
	eq([solid.error, solid.get_files().size()], ["", 7], "a compressed, solid RAR 5")
	solid.close(true)
	var old := LibArchive.open(ProjectSettings.globalize_path(FX + "test_read_format_rar.rar"), _base)
	var names4 := Array(old.get_files())
	names4.sort()
	eq([old.error, names4], ["", ["test.txt", "testdir/test.txt"]], "RAR 4, its link is left out")
	old.close(true)


func test_errors() -> void:
	for e: Array in [["test_read_format_rar_encryption_header.rar", "password"], ["test_read_format_7zip_encryption.7z", "password"], ["test_read_format_rar_multivolume.part0001.rar", "several parts"], ["test_read_format_rar5_multiarchive.part01.rar", "several parts"]]:
		if str(e[1]) == "several parts" and LibArchive.programs().any(func(p: Array) -> bool: return p[0] == "7z"):
			continue                         # 7-Zip can do it
		var a := LibArchive.open(ProjectSettings.globalize_path(FX + e[0]), _base)
		check(a.error.contains(e[1]), "%s: says why (%s)" % [e[0], a.error])
	var junk := _tmp.path_join("junk.rar")
	Store.write_text(junk, "this is not an archive")
	check(not LibArchive.open(junk, _base).error.is_empty(), "junk is refused")
	var whole := FileAccess.get_file_as_bytes(make_7z("whole.7z", pack_files(0.07)))
	Store.write_bytes(_tmp.path_join("half.7z"), whole.slice(0, whole.size() / 2))
	check(not LibArchive.open(_tmp.path_join("half.7z"), _base).error.is_empty(), "half a file is refused")
	check(not LibArchive.open(_tmp.path_join("missing.7z"), _base).error.is_empty(), "missing file")
	var big := {}
	var noise := PackedByteArray()
	noise.resize(60 * 1024 * 1024)
	for i in range(0, noise.size() - 8, 8):
		noise.encode_s64(i, i * 2654435761 ^ (i << 21))
	big["Pack/big.bin"] = noise
	var stopped := LibArchive.open(make_7z("stop.7z", big), _base, func() -> bool: return true)
	eq(stopped.error, "cancelled", "can be cancelled")
	eq(DirAccess.get_directories_at(_base.path_join("unpacked")).size() - DirAccess.get_files_at(_base.path_join("unpacked")).size(), 0, "nothing unfinished is left behind")


## A link in an archive never leads out of the scratch folder, not even when it is deleted.
func test_links() -> void:
	var outside := _tmp.path_join("outside")
	Store.write_text(outside.path_join("diary.txt"), "precious")
	Store.write_text(outside.path_join("sub/more.txt"), "precious")
	var a := LibArchive.open(make_7z("link.7z", pack_files(0.09), ProjectSettings.globalize_path(outside)), _base)
	check(a.error.is_empty() and Array(a.get_files()).all(func(n: String) -> bool: return not n.contains("outside")), "links are not read (%s)" % str(a.get_files()))
	a.close(true)
	# Store.remove_recursive itself
	var dir := _tmp.path_join("with-link")
	Store.write_text(dir.path_join(".hidden"), "x")
	OS.execute("/bin/ln", ["-s", ProjectSettings.globalize_path(outside), dir.path_join("l")])
	Store.remove_recursive(dir)
	check(not DirAccess.dir_exists_absolute(dir), "remove_recursive: folder with a link and a hidden file is gone")
	eq([FileAccess.get_file_as_string(outside.path_join("diary.txt")), FileAccess.file_exists(outside.path_join("sub/more.txt"))], ["precious", true], "what a link pointed to is untouched")


func _named(name: String, col: String) -> Dictionary:
	for it in Library.query({"text": name}):
		if str(it["name"]).to_lower() == name and (it["source"] as Dictionary).has("via") and (str(it["collection"]) == col or col.is_empty()):
			return it
	return {}


func test_import() -> void:
	Library.import_paths([make_7z("one.7z", pack_files(0.15)), make_rar("two.rar", pack_files(0.25))], {"silent": true, "unpack": [{"files": "Textures/*", "as": "terrain"}, {"files": "Tokens/*", "as": "skip"}]})
	await Library.wait_idle()
	var r := Library.last_import_result()
	eq((r["errors"] as Array if r["errors"] is Array else Array(r["errors"])), [], "import: no errors")
	eq(Library.query({"text": "grass"}).filter(func(i: Dictionary) -> bool: return (i["source"] as Dictionary).has("via")).map(func(i: Dictionary) -> Array: return [i["category"], i["source"]["via"]]), [["terrain", "7z"], ["terrain", "rar"]], "import: rules work for both")
	eq(Library.query({"text": "Höhle"}).size(), 2, "import: maps")
	check(_named("orc", "").is_empty(), "import: left out")
	eq(DirAccess.get_directories_at(_base.path_join("unpacked")).size(), 0, "import: tidied up")
	# an archive inside an archive
	var inner := FileAccess.get_file_as_bytes(make_rar("inner.rar", {"Deep.png": png(90, 90, Color(0.35, 0.8, 0.1))}))
	Library.import_paths([make_7z("nested.7z", {"Pack/inner.rar": inner})], {"silent": true})
	await Library.wait_idle()
	check(not _named("deep", "").is_empty(), "import: RAR inside 7z")
	check(LibImport.is_importable("/x/a.rar") and LibImport.is_importable("/x/a.7z"), "drop and file dialog accept both")


func test_market() -> void:
	Downloads.autostart = false
	Downloads.ask_unpack = true
	MarketSources.save_all([MarketSources.normalize({"id": "artist", "name": "Artist", "type": "rss", "url": "https://x.org/feed"})])
	var asked: Array = []
	var note := func(j: Dictionary) -> void: asked.append(j["id"])
	Downloads.review_requested.connect(note)
	var pkg := MarketPkg.make("artist", "p1")
	pkg["title"] = "Pack"
	var add := func(id: String, path: String) -> Dictionary:
		var job: Dictionary = Downloads._normalize_job({"id": id, "url": "https://x.org/" + path.get_file(), "filename": path.get_file(), "dest": path, "state": "verifying", "title": path.get_file(), "package": pkg, "auto_import": true})
		Downloads._jobs.append(job)
		Downloads._index_add(job)
		return job
	var a: Dictionary = add.call("a1", make_rar("shop.rar", pack_files(0.45)))
	Downloads._complete(a)
	eq([a["state"], a["info"]], ["importing", "unpacking …"], "market: unpacked in the background")
	check(await wait_for(func() -> bool: return a["state"] == "review"), "market: then the question (%s %s)" % [a["state"], a["error"]])
	eq(asked, ["a1"], "market: asked once")
	eq((LibUnpack.analyze(str(a["dest"]))["groups"] as Array).map(func(g: Dictionary) -> Array: return [g["folder"], g["as"]]), [["Maps", "map"], ["Textures", "texture"], ["Tokens", "token"]], "market: suggestions from the pictures")
	Downloads.finish_review("a1", [{"files": "Maps/*", "as": "map", "grid_px": 70}, {"files": "Tokens/*", "as": "skip"}], true)
	eq(a["state"], "done", "market: imported after the answer")
	await Library.wait_idle()
	var b: Dictionary = add.call("b1", make_7z("shop2.7z", pack_files(0.55)))
	Downloads._complete(b)
	check(await wait_for(func() -> bool: return b["state"] == "done"), "market: the remembered rules fit a 7z too (%s)" % b["state"])
	await Library.wait_idle()
	eq(Library.query({"text": "Höhle"}).filter(func(i: Dictionary) -> bool: return Store.f((i["meta"] as Dictionary).get("grid_px", 0)) == 70.0).size(), 4, "market: maps with the grid (and the two guessed ones)")
	var c: Dictionary = add.call("c1", ProjectSettings.globalize_path(FX + "test_read_format_7zip_encryption.7z"))
	Downloads._complete(c)
	check(await wait_for(func() -> bool: return c["state"] == "failed") and str(c["error"]).contains("password"), "market: a failure says why")
	Downloads.retry("c1")
	check(str(c["state"]) == "importing", "market: “Try again” unpacks again instead of downloading")
	await wait_for(func() -> bool: return c["state"] == "failed")
	Downloads.review_requested.disconnect(note)
	Downloads.ask_unpack = false
