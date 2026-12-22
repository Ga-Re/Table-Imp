extends Node
## Marketplace rebuild M2–M4: categories, galleries, sources tab, unpack rules and the question after a download.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_unpack_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func wait_for(cond: Callable, seconds: float = 6.0) -> bool:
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


func make_zip(name: String, files: Dictionary) -> String:
	var p := _tmp.path_join(name)
	var z := ZIPPacker.new()
	z.open(p)
	for f: String in files:
		z.start_file(f)
		z.write_file(files[f] if files[f] is PackedByteArray else str(files[f]).to_utf8_buffer())
		z.close_file()
	z.close()
	return p


func pack_zip(name: String, seed_c: float) -> String:
	return make_zip(name, {"Pack/Maps/road.png": png(700, 490, Color(seed_c, 0.1, 0.1)), "Pack/Textures/grass.png": png(256, 256, Color(seed_c, 0.2, 0.1)),
		"Pack/Extra/readme.txt": "hi", "Pack/Extra/shot.png": png(64, 40, Color(seed_c, 0.3, 0.1)), "Pack/Tokens/Orc.png": png(128, 128, Color(seed_c, 0.4, 0.1))})


func run() -> void:
	MarketListing.offline = true
	get_window().size = Vector2i(1400, 900)
	_tmp = App.cache_dir("market_unpack_test")
	await Library.wait_idle()
	test_rules()
	await test_import()
	await test_review()
	await test_view()
	Downloads.ask_unpack = false
	print("market_unpack_test: %d failure(s)" % failures)


func test_rules() -> void:
	for a: Array in [["maps/*.jpg", "maps/a.jpg", true], ["maps/*", "Maps/night/a.webp", true], ["Maps/", "maps/a.png", true], ["*_token*", "x/orc_token_1.png", true],
			["maps/*", "old maps/a.jpg", false], ["maps/*", "Pack/maps/a.jpg", true], ["*.ogg", "a.mp3", false], ["", "a", false]]:
		eq(LibUnpack.matches(a[0], a[1]), a[2], "pattern %s ~ %s" % [a[0], a[1]])
	var rules := [{"files": "a/*", "as": "asset"}, {"files": "a/b/*", "as": "token"}, {"files": "m/*", "as": "maps", "grid_px": 140, "tags": ["night"]}, {"files": "*.txt", "as": "nonsense"}, 5, {"files": "x/*", "as": "skip"}, {"files": "s/*", "as": "sound"}]
	eq(LibUnpack.over_for(rules, "a/b/c.png"), {"category": "object"}, "the first rule wins")
	eq(LibUnpack.over_for(rules, "m/c.png"), {"category": "map_image", "tags": ["night"], "meta": {"grid_px": 140.0, "grid_source": "file"}}, "map with its grid")
	eq(LibUnpack.over_for(rules, "x/c.png"), {"skip": true}, "left out")
	eq(LibUnpack.over_for(rules, "s/c.ogg"), {"category": "sfx"}, "sound")
	eq(LibUnpack.over_for(rules, "a/c.ogg"), {}, "a picture rule says nothing about a sound")
	eq(LibUnpack.over_for(rules, "c.txt"), {}, "unknown target = no rule")
	var an := LibUnpack.analyze(pack_zip("an.zip", 0.9))
	eq((an["groups"] as Array).map(func(g: Dictionary) -> Array: return [g["folder"], g["files"], g["as"]]), [["Extra", 1, "object"], ["Maps", 1, "map"], ["Textures", 1, "texture"], ["Tokens", 1, "token"]], "analysis: folders with suggestions")
	check(LibUnpack.covers([{"files": "Maps/*", "as": "map"}], an) and not LibUnpack.covers([{"files": "Karten/*", "as": "map"}], an), "do the rules fit")
	eq(bool(LibUnpack.analyze(make_zip("known.zip", {"dmc_package.json": "{}", "a.png": png(8, 8, Color.RED)}))["known"]), true, "a package of the app needs no question")
	check(not str(LibUnpack.analyze(_tmp.path_join("nothing.zip"))["error"]).is_empty(), "not an archive")


func _item(name: String) -> Dictionary:
	for it in Library.query({"text": name}):
		if str(it["name"]).to_lower().begins_with(name.to_lower()):
			return it
	return {}


func test_import() -> void:
	Library.import_paths([pack_zip("one.zip", 0.11)], {"silent": true, "unpack": [{"files": "Extra/*", "as": "skip"}, {"files": "Maps/*", "as": "map", "grid_px": 70}, {"files": "Textures/*", "as": "terrain"}, {"files": "Tokens/*", "as": "prefab"}]})
	await Library.wait_idle()
	eq([_item("road").get("category"), Store.f((_item("road").get("meta", {}) as Dictionary).get("grid_px", 0))], ["map_image", 70.0], "import: map with the given grid")
	eq(_item("grass").get("category"), "terrain", "import: terrain")
	eq([_item("orc").get("category"), (_item("orc").get("tags", []) as Array).has("Room")], ["object", true], "import: room")
	check(_item("shot").is_empty(), "import: left out")


func _job(id: String, zip: String, pkg: Dictionary) -> Dictionary:
	var job: Dictionary = Downloads._normalize_job({"id": id, "url": "https://x.org/" + zip.get_file(), "filename": zip.get_file(), "dest": zip, "state": "verifying", "title": zip.get_file(), "package": pkg, "auto_import": true})
	Downloads._jobs.append(job)
	Downloads._index_add(job)
	return job


func test_review() -> void:
	Downloads.autostart = false
	Downloads.ask_unpack = true
	var src := MarketSources.normalize({"id": "artist", "name": "Artist", "type": "rss", "url": "https://x.org/feed"})
	MarketSources.save_all([src])
	var asked: Array = []
	var note := func(j: Dictionary) -> void: asked.append(j["id"])
	Downloads.review_requested.connect(note)
	var pkg := MarketPkg.make("artist", "p1")
	pkg["title"] = "Roads"
	pkg["biome"] = ["forest"]
	var a := _job("ja", pack_zip("two.zip", 0.21), pkg)
	var b := _job("jb", pack_zip("three.zip", 0.31), pkg)
	var other := _job("jc", make_zip("other.zip", {"Musik/x.png": png(50, 50, Color(0.4, 0.4, 0.9)), "Rest/y.png": png(51, 50, Color(0.4, 0.5, 0.9))}), pkg)
	for j: Dictionary in [a, b, other]:
		Downloads._complete(j)
	check(a["state"] == "importing" and asked.is_empty(), "archives are looked into on a thread")
	await wait_for(func() -> bool: return asked.size() == 3)
	asked.sort()
	eq([a["state"], b["state"], other["state"], asked], ["review", "review", "review", ["ja", "jb", "jc"]], "no rules: the user is asked")
	eq(int(Downloads.summarize([a])["active"]), 1, "waiting counts as not finished")
	Downloads.finish_review("ja", [{"files": "Maps/*", "as": "map"}, {"files": "Extra/*", "as": "skip"}], true)
	eq([a["state"], b["state"], other["state"]], ["done", "done", "review"], "answer: also used for the archive with the same folders")
	await Library.wait_idle()
	var roads := Library.query({"text": "road"}).filter(func(i: Dictionary) -> bool: return (i.get("tags", []) as Array).has("Forest"))
	eq(roads.size(), 2, "both imported, with the biome as a tag")
	eq(MarketSources.find(MarketSources.load_all(), "artist")["unpack"], [{"files": "Maps/*", "as": "map"}, {"files": "Extra/*", "as": "skip"}], "the answer is in the source's file")
	var d := _job("jd", pack_zip("four.zip", 0.41), pkg)
	Downloads._complete(d)
	await wait_for(func() -> bool: return d["state"] != "importing")
	eq(d["state"], "done", "the next archive of the source needs no question")
	Downloads.finish_review("jc", [], false)
	eq(other["state"], "done", "without rules the app guesses")
	var own := pkg.duplicate(true)
	own["unpack"] = [{"files": "Tokens/*", "as": "token"}]
	var e := _job("je", pack_zip("five.zip", 0.51), own)
	Downloads._complete(e)
	await wait_for(func() -> bool: return e["state"] != "importing")
	eq(e["state"], "done", "rules of the package itself")
	await Library.wait_idle()
	Downloads.review_requested.disconnect(note)
	Downloads.ask_unpack = false


func test_view() -> void:
	var entries := [{"title": "Forest road", "type": "map", "download": "https://x.org/a.zip"}, {"title": "Orc tokens", "type": "token", "download": "https://x.org/b.zip"},
		{"title": "Letter", "type": "handout", "link": "https://x.org/c"}, {"title": "Tavern room", "type": "room", "link": "https://x.org/d"}, {"title": "Cave grounds", "type": "texture", "link": "https://x.org/e"}]
	var shop := MarketSources.normalize({"id": "shop", "name": "Shop", "type": "entries", "entries": entries})
	var gal := MarketSources.normalize({"id": "gal", "name": "Picture house", "type": "entries", "gallery": true, "entries": [{"title": "One", "type": "map", "link": "https://x.org/1"}, {"title": "Two", "type": "map", "link": "https://x.org/2"}]})
	MarketSources.save_all([shop])
	var view: Control = (load("res://market/market_view.gd") as GDScript).new()
	view.size = Vector2(1300, 820)
	get_tree().root.add_child(view)
	var cards := func() -> Array: return (view.get("_cards") as Dictionary).keys()
	check(await wait_for(func() -> bool: return cards.call().size() == 5), "view: everything (%s)" % str(cards.call()))
	check(not (view.get("_cat_rows") as Dictionary).has("galleries"), "view: no galleries without a gallery source")
	view.call("_select_category", "maps")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	eq(cards.call(), ["shop:forest-road"], "category: maps")
	view.call("_select_category", "designs")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	eq(cards.call(), ["shop:letter", "shop:tavern-room"], "category: designs")
	check((view.get("_sub_chips") as Control).visible and (view.get("_sub_chips") as Control).get_child_count() == 4, "category: designs has sub-filters")
	(view.get("_type_filter") as Dictionary)["prefab"] = true
	view.call("_filters_changed")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	eq(cards.call(), ["shop:tavern-room"], "designs: only rooms")
	view.call("_select_category", "")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	view.set("_biome", "cave")
	view.call("_filters_changed")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	eq(cards.call(), ["shop:cave-grounds"], "biome filter")
	view.set("_biome", "")
	view.call("_select_category", "audio")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	check((view.get("_empty_holder") as Control).visible, "an empty category says so")
	# a gallery source adds the category
	MarketSources.save_all([shop, gal])
	view.call("_reload_sources")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	check((view.get("_cat_rows") as Dictionary).has("galleries"), "galleries: the category appears")
	view.call("_select_category", "")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	await wait_for(func() -> bool: return cards.call().size() == 5)
	eq(cards.call().size(), 5, "galleries: not mixed into the other packages")
	view.call("_select_category", "galleries")
	await get_tree().process_frame      # the grid is rebuilt once per frame
	eq(cards.call(), ["gal:gallery"], "galleries: one tile each")
	view.call("_on_card_chosen", (view.get("_cards") as Dictionary)["gal:gallery"].get("pkg"))
	check(await wait_for(func() -> bool: return cards.call().size() == 2), "gallery: its catalogue (%s)" % str(cards.call()))
	check((view.get("_back_btn") as Control).visible, "gallery: way back")
	view.call("_on_card_multi", (view.get("_cards") as Dictionary)["gal:one"].get("pkg"), false)
	view.call("_on_card_multi", (view.get("_cards") as Dictionary)["gal:two"].get("pkg"), false)
	eq((view.get("_multi") as Array).size(), 2, "gallery: several at once")
	(view.get("_back_btn") as Button).pressed.emit()
	await get_tree().process_frame
	eq(cards.call(), ["gal:gallery"], "gallery: back to the tiles")
	view.call("_set_enabled", "gal", false)
	await get_tree().process_frame      # the grid is rebuilt once per frame
	check(not (view.get("_cat_rows") as Dictionary).has("galleries") and str(view.get("_category")) == "", "galleries: switched off = gone")
	# sources tab
	view.call("open", {"tab": "sources"})
	var page: MarketSourcesPage = view.get("_sources_page")
	check(page.is_visible_in_tree() and (view.get("_rows") as Dictionary).has("shop"), "sources tab")
	var f := _tmp.path_join("new.json")
	Store.write_json(f, {"name": "Dropped", "entries": [{"title": "X", "link": "https://x.org/x"}]})
	check(bool(view.call("handle_files_dropped", PackedStringArray([f]))), "a source file can be dropped")
	check((view.get("_rows") as Dictionary).size() == 4, "and is in the list (%s)" % str((view.get("_rows") as Dictionary).keys()))
	view.queue_free()
	await get_tree().process_frame
