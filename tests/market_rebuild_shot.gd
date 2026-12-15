extends Node
## Visual driver (marketplace rebuild): C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/market_rebuild_shot.gd

var out := OS.get_environment("C1_OUT")


func snap(name: String, vp: Viewport = null) -> void:
	await get_tree().create_timer(0.7).timeout
	await RenderingServer.frame_post_draw
	(vp if vp != null else get_viewport()).get_texture().get_image().save_png(out.path_join(name + ".png"))


func pic(name: String, w: int, h: int, hue: float) -> String:
	var n := FastNoiseLite.new()
	n.seed = int(hue * 1000.0)
	n.frequency = 0.02
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			img.set_pixel(x, y, Color.from_hsv(hue + n.get_noise_2d(x, y) * 0.08, 0.5, 0.45 + n.get_noise_2d(x * 2, y * 2) * 0.35))
	var p := App.cache_dir("market_rebuild").path_join(name + ".png")
	img.save_png(p)
	return p


func run() -> void:
	App.set_language(OS.get_environment("TT_LANG") if not OS.get_environment("TT_LANG").is_empty() else "en")
	App.set_continuous("market_shot", true)
	MarketListing.offline = true
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var entries: Array = []
	for e: Array in [["Waldwege – 6 Karten", "map", "forest"], ["Höhle der Spinnen", "map", "cave"], ["Hafenviertel", "map", "city"], ["Verschneiter Pass", "map", "snow"], ["Steinböden", "texture", "dungeon"], ["Möbel für Tavernen", "object", "interior"],
			["Orks und Goblins", "token", ""], ["Alte Briefe & Siegel", "handout", ""], ["Runde Token-Rahmen", "frame", ""], ["Fertige Schänke", "room", "interior"], ["Farbschema Nachtblau", "theme", ""]]:
		entries.append({"title": e[0], "type": e[1], "biome": e[2], "image": pic(Store.slugify(e[0]), 320, 200, randf()), "author": "Mara Beispiel", "license": "CC BY 4.0", "price": 0, "description": "Beispielpaket.", "download": "https://example.org/%s.zip" % Store.slugify(e[0])})
	var shop := MarketSources.normalize({"id": "shop", "name": "Maras Kartenwerkstatt", "type": "entries", "homepage": "https://example.org", "entries": entries})
	var list: Array = [shop]
	for id: String in ["fa-gallery", "freesound", "czepeku", "tabletop-audio"]:
		list.append(MarketSources.find(MarketSources.defaults(), id))
	list.append(MarketSources.normalize({"id": "gal", "name": "Bilderhaus", "type": "entries", "gallery": true, "entries": entries.slice(0, 4), "description": "Eine zweite Galerie."}))
	MarketSources.save_all(list)
	var rec := MarketRepo.parse_address("beispiel/dnd-karten/tree/main/packs")
	rec["updated"] = int(Time.get_unix_time_from_system()) - 3600
	rec["files"] = {"a.json": "1", "b.json": "2", "c.json": "3"}
	MarketRepo.write(rec, {str(rec["id"]) + "--entries": {"dmc_source": 1, "name": "beispiel/dnd-karten", "entries": [{"title": "Wüstentempel", "type": "map", "link": "https://example.org/t", "biome": "desert"}]}})
	MarketSources.save_repo(rec)
	Store.write_text(MarketSources.dir().path_join("kaputt.json"), "{\n \"name\": \"x\",\n")
	App.navigate("market", {})
	await get_tree().create_timer(0.6).timeout
	await snap("m1_all")
	var view: Control = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("market_view.gd"))[0]
	view.call("_select_category", "designs")
	await snap("m2_designs")
	view.call("_select_category", "galleries")
	await snap("m3_galleries")
	view.call("_on_card_chosen", (view.get("_cards") as Dictionary)["gal:gallery"].get("pkg"))
	await snap("m4_gallery_open")
	view.call("_select_category", "maps")
	view.call("_select_package", (view.get("_cards") as Dictionary).values()[0].get("pkg"))
	await snap("m5_detail")
	view.call("_select_package", {})
	view.call("open", {"tab": "sources"})
	await snap("m6_sources")
	var form := MarketSourceDialog.new()
	form.set("_src", MarketSources.find(MarketSources.load_all(), "shop"))
	var z := ZIPPacker.new()
	var zip := App.cache_dir("market_rebuild").path_join("p.zip")
	z.open(zip)
	for f: Array in [["Pack/Maps Day/road.png", 700, 490], ["Pack/Maps Night/road.png", 701, 490], ["Pack/Textures/grass.png", 256, 256], ["Pack/Tokens/Orc.png", 128, 128], ["Pack/Extra/logo.png", 64, 40]]:
		z.start_file(f[0])
		z.write_file(FileAccess.get_file_as_bytes(pic("z%d" % f[1], f[1], f[2], randf())))
		z.close_file()
	z.close()
	var d := MarketUnpackDialog.open(view, "Waldwege – 6 Karten", LibUnpack.analyze(zip), "Maras Kartenwerkstatt", func(_r: Array, _k: bool) -> void: pass)
	await snap("m7_unpack", d)
	d.hide()
	d.queue_free()
	await get_tree().create_timer(0.2).timeout
	MarketSourceDialog.open(view, shop, false, func(_s: Dictionary, _k: String) -> void: pass)
	var dlg: Window = get_tree().root.find_children("*", "MarketSourceDialog", true, false)[0].get_window()
	await snap("m8_dialog", dlg)
	var sc: ScrollContainer = dlg.find_children("*", "ScrollContainer", true, false)[0]
	sc.scroll_vertical = 500
	await snap("m8_dialog2", dlg)
	for dd in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		dd.queue_free()
	AppLooks.choose("arcane")
	await get_tree().create_timer(0.6).timeout
	App.navigate("settings", {})
	await snap("m9_look")
