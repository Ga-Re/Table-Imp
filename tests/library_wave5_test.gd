extends Node
## Wave 5 regression tests of library/ and video/: SVG crash guard, path traversal on delete,
## duplicated map masks, URL scheme check, drawn-map thumbnails, bestiary meta + query filters,
## texture mipmap flag, kind badges, tracked VideoPlayback pool tasks.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_wave5_test.gd
## WAVE5_THUMB_OUT=<dir> also writes the rendered map thumbnail as PNG for a visual check.

var failures := 0
var _tmp := ""

const GOOD_SVG := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"><path d=\"M12 2v20\"/><circle cx=\"12\" cy=\"12\" r=\"10\"/></svg>"


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func run() -> void:
	_tmp = App.cache_dir("library_wave5_src")
	await Library.wait_idle()
	_test_svg_guard()
	_test_traversal()
	_test_urls()
	_test_map_duplicate()
	await _test_map_thumbnail()
	_test_creatures()
	_test_mipmaps()
	await _test_badges()
	_test_video_tasks()
	print("library wave5 tests finished, failures: ", failures)

# ---------------------------------------------------------------- F1 SVG

func _write(name: String, text: String) -> String:
	var p := _tmp.path_join(name)
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	return p


func _test_svg_guard() -> void:
	check(LibImport.svg_is_sane(GOOD_SVG.to_utf8_buffer()), "valid svg accepted")
	var good := LibImport.load_image(_write("good.svg", GOOD_SVG))
	check(good != null and good.get_width() == 24, "valid svg decodes")
	# every truncation of the file (the crash class of the review: cut inside a tag, also with
	# "</svg>" appended) must be rejected or decode safely — a crash ends this test run
	var accepted := 0
	for cut in range(0, GOOD_SVG.length()):
		for suffix in ["", "</svg>", "\"/></svg>"]:
			var s: String = GOOD_SVG.substr(0, cut) + suffix
			if LibImport.svg_is_sane(s.to_utf8_buffer()):
				if suffix == "":
					accepted += 1             # a raw truncation never ends with </svg>
				LibImport.load_image(_write("cut.svg", s))       # completed variants are valid: must decode without a crash
	eq(accepted, 0, "every raw truncation is rejected")
	for bad: String in [
		"<svg xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M12 2v2",
		"<svg xmlns=\"http://www.w3.org/2000/svg\"><circle cx=</svg>",
		"<svg xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M1 1</svg>",
		"<svg xmlns=\"http://www.w3.org/2000/svg\"><!-- unterminated",
		"<svg width=\"100000\" height=\"10\" xmlns=\"http://www.w3.org/2000/svg\"></svg>",
		"<html><svg></svg></html>",
		"",
	]:
		check(not LibImport.svg_is_sane(bad.to_utf8_buffer()), "malformed svg rejected: " + bad.left(50))
		check(LibImport.load_image(_write("bad.svg", bad)) == null, "malformed svg -> null image: " + bad.left(50))
	var with_doctype := "<?xml version=\"1.0\"?>\n<!DOCTYPE svg PUBLIC \"-//W3C//DTD SVG 1.1//EN\" \"http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd\" [\n<!ENTITY ns \"x\">\n]>\n<!-- a > b < c -->\n" + GOOD_SVG
	check(LibImport.svg_is_sane(with_doctype.to_utf8_buffer()), "prolog, DOCTYPE subset and comments accepted")
	var big := PackedByteArray()
	big.resize(LibImport.SVG_MAX_BYTES + 1)
	check(not LibImport.svg_is_sane(big), "oversized svg rejected")
	# through the importer: a broken svg is an error, not a crash
	var item := Library.import_file(_write("broken.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M12 2v2"))
	check(item.is_empty(), "broken svg not imported")

# ---------------------------------------------------------------- F2 traversal

func _test_traversal() -> void:
	var victim := App.ws("victim-outside-library")
	Store.ensure_dir(victim)
	Store.write_text(victim.path_join("keep.txt"), "x")
	var path := _tmp.path_join("evil.zip")
	var zp := ZIPPacker.new()
	zp.open(path)
	zp.start_file("dmc_package.json")
	zp.write_file(JSON.stringify({"name": "Evil", "items": {"a.png": {"meta": {"wall_end": "../../../victim-outside-library", "bundle": "../..", "poster": "../../x", "ppc": 128}}}}).to_utf8_buffer())
	zp.close_file()
	zp.start_file("a.png")
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.ORANGE)
	zp.write_file(img.save_png_to_buffer())
	zp.close_file()
	zp.close()
	var it := Library.import_file(path)
	check(not it.is_empty(), "evil zip imported")
	if not it.is_empty():
		var meta: Dictionary = it["meta"]
		check(not meta.has("wall_end") and not meta.has("bundle") and not meta.has("poster"), "internal meta keys from a manifest are dropped: " + str(meta.keys()))
		eq(Store.f(meta.get("ppc", 0)), 128.0, "harmless manifest meta is kept")
		# also if the index itself was tampered with (synced collection.json)
		meta["wall_end"] = "../../../victim-outside-library"
		meta["bundle"] = "../../../victim-outside-library"
		Library.delete_item(str(it["id"]))
	check(DirAccess.dir_exists_absolute(victim) and FileAccess.file_exists(victim.path_join("keep.txt")), "delete never leaves the collection")

# ---------------------------------------------------------------- F4 URLs

func _test_urls() -> void:
	for ok: String in ["https://example.com", "http://example.com/a?b=c#d", "HTTPS://Example.com/x"]:
		check(LibImport.is_web_url(ok), "web url accepted: " + ok)
	for bad: String in ["file:///Applications/Calculator.app", "javascript:alert(1)", "smb://server/share", "https://",
			" https://example.com", "https://exa mple.com", "https:///etc/passwd", "ftp://x", "obsidian://open", "https://a\\b", "/etc/passwd"]:
		check(not LibImport.is_web_url(bad), "non-web url refused: " + bad)
	check(not Library.open_url("file:///etc/passwd"), "open_url refuses file://")

# ---------------------------------------------------------------- F3 duplicated maps

func _test_map_duplicate() -> void:
	var a := Library.create_item("map", "Dup source")
	var aid := str(a["id"])
	var doc := Library.load_doc(aid)
	var base := Library.doc_path(aid).get_basename()
	var mask := Image.create_empty(8, 8, false, Image.FORMAT_L8)
	mask.fill(Color.WHITE)
	mask.save_png(base + ".cave.png")
	var splat := Image.create_empty(8, 16, false, Image.FORMAT_RGB8)
	splat.save_png(base + ".terrain.png")
	doc["cave"]["enabled"] = true
	doc["cave"]["file"] = MapMaskLayer.relative_path(base + ".cave.png")
	doc["terrain"]["enabled"] = true
	doc["terrain"]["file"] = MapMaskLayer.relative_path(base + ".terrain.png")
	Library.save_doc(aid, doc)
	var b := Library.duplicate_item(aid)
	var bid := str(b["id"])
	var bdoc := Library.load_doc(bid)
	var bbase := Library.doc_path(bid).get_basename()
	for key: String in ["cave", "terrain"]:
		var f := str(bdoc[key]["file"])
		check(f != str(doc[key]["file"]), "copy has its own %s file" % key)
		check(FileAccess.file_exists(MapMaskLayer.resolve_path(f)) and MapMaskLayer.resolve_path(f) == bbase + "." + key + ".png", "copied %s mask exists next to the copy" % key)
	# a legacy copy that still shares the original's mask keeps it alive
	var c := Library.create_item("map", "Legacy copy", {"doc": doc.duplicate(true)})
	Library.delete_item(aid)
	check(FileAccess.file_exists(base + ".cave.png"), "mask still used by another map is kept")
	Library.delete_item(str(c["id"]))
	check(not FileAccess.file_exists(base + ".cave.png") and not FileAccess.file_exists(base + ".terrain.png"), "masks are removed with the last map using them")
	Library.delete_item(bid)
	check(not FileAccess.file_exists(bbase + ".cave.png"), "copy's masks removed with the copy")

# ---------------------------------------------------------------- F5 drawn map thumbnails

func _test_map_thumbnail() -> void:
	var m := Library.create_item("map", "Drawn map")
	var id := str(m["id"])
	var doc := Library.load_doc(id)
	doc["size"] = [2000, 1000]
	doc["environment"]["background"] = "#101114"
	var shape := Model.pattern_shape("", "rect")
	shape["points"] = [[200, 200], [1000, 800]]
	shape["builtin"] = "planks"
	shape["tint"] = "#ff0000"
	doc["shapes"].append(shape)
	var water := Model.water_shape("ellipse")
	water["points"] = [[1300, 200], [1900, 800]]
	doc["waters"].append(water)
	var path := Model.path()
	path["points"] = [[0, 950], [2000, 950]]
	doc["paths"].append(path)
	var wall := Model.wall()
	wall["points"] = [[200, 200], [1000, 200], [1000, 800], [200, 800]]
	wall["closed"] = true
	doc["walls"].append(wall)
	# direct render
	var ctx := LibMapThumb.prepare(Library, doc)
	var t0 := Time.get_ticks_msec()
	var img := LibMapThumb.render(ctx)
	var ms := Time.get_ticks_msec() - t0
	check(img != null and img.get_width() == 512 and img.get_height() == 256, "thumbnail keeps the map aspect")
	if img != null:
		var k := 512.0 / 2000.0
		var inside := img.get_pixel(int(600 * k), int(500 * k))
		check(inside.r > 0.25 and inside.r > inside.g * 1.5, "red-tinted floor shape drawn: " + str(inside))
		var lake := img.get_pixel(int(1600 * k), int(500 * k))
		check(lake.b > lake.r, "water drawn bluish: " + str(lake))
		var bg := img.get_pixel(int(1150 * k), int(100 * k))
		check(bg.r < 0.15 and bg.g < 0.15, "background colour outside content: " + str(bg))
		var out_dir := OS.get_environment("WAVE5_THUMB_OUT")
		if not out_dir.is_empty():
			DirAccess.make_dir_recursive_absolute(out_dir)
			img.save_png(out_dir.path_join("map_thumb.png"))
	print("map thumbnail render: %d ms" % ms)
	# through the library: save -> render on a worker -> thumb file + changed key
	Library.save_doc(id, doc)
	Library.refresh_map_thumbnail(id)
	var waited := 0
	while Library.map_thumbnail_path(id).is_empty() and waited < 300:
		await get_tree().process_frame
		waited += 1
	var tp := Library.map_thumbnail_path(id)
	check(not tp.is_empty() and FileAccess.file_exists(tp), "map thumbnail file written: " + tp)
	eq(str(Library.get_item(id)["meta"].get("thumb_src", "")), "auto", "auto-rendered thumbnail marked")
	var got := {"tex": null, "done": false}
	Library.request_thumbnail(id, func(t: Texture2D) -> void:
		got["tex"] = t
		got["done"] = true, 256)
	waited = 0
	while not got["done"] and waited < 300:
		await get_tree().process_frame
		waited += 1
	check(got["tex"] != null and got["tex"] != Library.kind_icon(Library.get_item(id)), "drawn map has a real thumbnail, not the kind icon")
	# a handed-over exact thumbnail wins and survives the pending auto render of the same save
	var exact := Image.create_empty(300, 150, false, Image.FORMAT_RGBA8)
	exact.fill(Color.GREEN)
	Library.save_doc(id, doc)                     # queues an auto render (debounced)
	check(Library.set_map_thumbnail(id, exact), "set_map_thumbnail accepted")
	waited = 0
	while str(Library.get_item(id)["meta"].get("thumb_src", "")) != "editor" and waited < 300:
		await get_tree().process_frame
		waited += 1
	await get_tree().create_timer(2.0).timeout
	eq(str(Library.get_item(id)["meta"].get("thumb_src", "")), "editor", "exact thumbnail not overwritten by the auto render")
	var on_disk := Image.load_from_file(Library.map_thumbnail_path(id))
	check(on_disk != null and on_disk.get_pixel(10, 10).g > 0.8, "exact thumbnail on disk")
	# duplicate gets its own thumbnail file; delete removes it
	var dup := Library.duplicate_item(id)
	var dp := Library.map_thumbnail_path(str(dup["id"]))
	check(not dp.is_empty() and dp != Library.map_thumbnail_path(id), "duplicate has its own thumbnail file")
	Library.delete_item(id)
	check(not FileAccess.file_exists(tp), "thumbnail removed with the map")
	Library.delete_item(str(dup["id"]))
	check(not Library.set_map_thumbnail("nope", exact), "set_map_thumbnail rejects unknown ids")

# ---------------------------------------------------------------- bestiary

func _creature(name: String, fields: Dictionary) -> String:
	var doc := Model.creature(name)
	doc.merge(fields, true)
	return str(Library.create_item("creature", name, {"doc": doc})["id"])


func _test_creatures() -> void:
	eq(Library.cr_value("1/8"), 0.125, "cr 1/8")
	eq(Library.cr_value("1/2"), 0.5, "cr 1/2")
	eq(Library.cr_value("12"), 12.0, "cr 12")
	eq(Library.cr_value(""), -1.0, "cr unknown")
	eq(Library.cr_text(0.25), "1/4", "cr text")
	var gob := _creature("W5 Goblin", {"cr": "1/4", "xp": 0, "type": "humanoid (goblinoid)", "size": "Small", "environments": ["Forest", "hill"], "token_asset": "starter-token-monster-rot"})
	var ogre := _creature("W5 Ogre", {"cr": "2", "xp": 450, "type": "giant", "size": "Large", "environments": ["hill", "mountain"]})
	var drag := _creature("W5 Dragon", {"cr": "17", "type": "dragon", "size": "Huge", "environments": ["mountain"], "actions": [{"name": "Tail", "desc": "", "kind": "legendary"}], "portrait_asset": "p1"})
	var meta: Dictionary = Library.get_item(gob)["meta"]
	eq(int(meta.get("xp", 0)), 50, "xp derived from CR when 0")
	eq(meta.get("environments"), ["forest", "hill"], "environment keys normalised")
	eq(str(meta.get("size", "")), "Small", "size in meta")
	eq(str(Library.get_item(drag)["meta"].get("thumb_asset", "")), "p1", "portrait is the thumbnail without token")
	var ids := func(f: Dictionary) -> Array:
		var base := {"kind": "creature", "text": "w5"}
		base.merge(f, true)
		return Array(Library.query_ids(base))
	eq((ids.call({"environment": "hill"}) as Array).size(), 2, "environment filter")
	eq(ids.call({"environment": ["forest", "mountain"]}).size(), 3, "environment filter, any of")
	eq(ids.call({"creature_type": "humanoid"}), [gob], "type filter matches 'humanoid (goblinoid)'")
	eq(ids.call({"creature_type": "goblinoid"}), [gob], "subtype filter")
	eq(ids.call({"size": "large"}), [ogre], "size filter (case-insensitive)")
	eq(ids.call({"cr_min": "1/2", "cr_max": 5}), [ogre], "cr range")
	eq(ids.call({"cr": ["1/4", "17"]}).size(), 2, "cr list")
	eq(ids.call({"xp_min": 100, "xp_max": 1000}), [ogre], "xp range")
	eq(ids.call({"has_token": true}), [gob], "has token")
	eq(ids.call({"legendary": true}), [drag], "legendary")
	eq(ids.call({"sort": "cr"}), [gob, ogre, drag], "sort by cr")
	check(Library.query_ids({"kind": "image", "environment": "hill"}).is_empty(), "bestiary filters never match other kinds")
	eq(Library.query_ids({"text": "goblinoid"}).size(), 1, "creature type is searchable")
	var md := LibCreatureEditor.statblock_markdown(Library.load_doc(drag))
	check(md.begins_with("## W5 Dragon") and md.contains("Legendary actions") and md.contains("| STR"), "stat block markdown")
	for id: String in [gob, ogre, drag]:
		Library.delete_item(id)

# ---------------------------------------------------------------- perf P3

func _test_mipmaps() -> void:
	var ids := Library.query_ids({"kind": "image", "collection": "starter", "limit": 1})
	if ids.is_empty():
		check(false, "starter image available")
		return
	var tex := Library.get_texture(ids[0])
	check(tex != null, "texture loaded")
	check(Library.texture_has_mipmaps(ids[0]), "library textures report their mip chain")
	check(not Library.texture_has_mipmaps("unknown"), "unknown id -> false")

# ---------------------------------------------------------------- kind badges

func _test_badges() -> void:
	var ab := AssetBrowser.new()
	ab.size = Vector2(900, 600)
	add_child(ab)
	ab.filter = {"collection": "starter", "kind": ["image", "composite", "light"]}
	ab.icon_size = 128
	ab.refresh()
	await get_tree().process_frame
	var kinds := {}
	var ids := ab.listed_ids()
	for i in ids.size():
		kinds[str(Library.get_item(ids[i])["kind"])] = ab.kind_badge_at(i)
	eq(kinds.get("image", "?"), "", "no badge on plain images")
	eq(kinds.get("composite", "?"), "composite", "badge on composite assets")
	eq(kinds.get("light", "?"), "light", "badge on light presets")
	ab.show_kind_badges = false
	eq(ab.kind_badge_at(0 if ids.is_empty() else ids.size() - 1), "", "badges can be switched off")
	ab.queue_free()

# ---------------------------------------------------------------- perf P3/P4 video

func _test_video_tasks() -> void:
	eq(VideoPlayback.pending_tasks(), 0, "no untracked / unjoined VideoPlayback pool tasks")
	var src := FileAccess.get_file_as_string("res://video/video_playback.gd")
	check(not src.contains("WorkerThreadPool.add_task(func"), "no lambda pool tasks in VideoPlayback")
