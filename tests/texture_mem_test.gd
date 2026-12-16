extends Node
## Package 3, task 6: map pictures do not pile up in memory. Limit 384 MB (soft: a map on screen never loses its
## pictures), and pictures nobody shows any more are let go when Play stops or the map editor is left / switches maps;
## the map open in the editor stays.   tools/godot.sh -s res://tools/test.gd -- res://tests/texture_mem_test.gd

var failures := 0
var _imgs: Array[String] = []
var _maps: Array[String] = []
const PX := 2048
const ONE := int(PX * PX * 4 * 1.34)     # bytes the cache counts for one such picture


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_bytes(at_least: int, sec: float = 10.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if Library.texture_cache_bytes() >= at_least:
			return true
		await get_tree().process_frame
	return Library.texture_cache_bytes() >= at_least


func run() -> void:
	await Library.wait_idle()
	App.set_setting("library_texture_budget_mb", null)
	check(Library.texture_budget_mb() == 384, "default limit 384 MB (%d)" % Library.texture_budget_mb())
	App.set_setting("library_texture_budget_mb", 2048)
	check(Library.texture_budget_mb() == 2048, "a saved limit stays")
	App.set_setting("library_texture_budget_mb", null)
	for i in 4:
		var img := Image.create(PX, PX, false, Image.FORMAT_RGB8)
		img.fill(Color.from_hsv(i / 4.0, 0.6, 0.7))
		var p := App.cache_dir("texmem").path_join("bild%d.png" % i)
		img.save_png(p)
		var id := str(Library.import_file(p).get("id", ""))
		_imgs.append(id)
		var doc := Model.map("Karte %d" % i, PX, PX)
		var mi := Model.map_image(id)
		mi["background"] = true
		doc["images"] = [mi]
		_maps.append(str(Library.create_item("map", "Karte %d" % i, {"doc": doc})["id"]))
	await Library.wait_idle()
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var base := Library.texture_cache_bytes()
	for i in 4:
		App.navigate("map_editor", {"map_id": _maps[i]})
		check(await _wait_bytes(base + ONE / 2), "map %d shows its picture" % i)
		await _frames(5)
	# leave the editor: only the pictures of the map still open there stay
	App.navigate("dashboard")
	await _frames(6)
	var held := Library.texture_cache_bytes() - base
	check(held >= ONE * 0.9 and held <= ONE * 1.1, "after leaving the editor only its open map's picture is held (%.0f MB, one picture %.0f MB)" % [held / 1048576.0, ONE / 1048576.0])
	check(Library.is_texture_cached(_imgs[3]), "the editor's open map keeps its picture")
	for i in 3:
		check(not Library.is_texture_cached(_imgs[i]), "picture of map %d is let go" % i)
	# a scene with another map: when it stops, its picture goes too
	var c := Campaigns.create_campaign("Speicher")
	var se := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Szene")
	sc["map_id"] = _maps[0]
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	App.navigate("play")
	check(await _wait_bytes(base + ONE + ONE / 2), "the scene shows its picture")
	Play.stop()
	App.navigate("dashboard")
	await _frames(6)
	check(not Library.is_texture_cached(_imgs[0]), "after the scene stops its picture is let go")
	check(Library.is_texture_cached(_imgs[3]), "the editor's map still keeps its picture")
	# soft limit: a map on screen never loses its picture, even over the limit
	App.navigate("map_editor", {"map_id": _maps[3]})
	await _frames(5)
	var shown: Texture2D = Library.get_texture(_imgs[3])
	App.set_setting("library_texture_budget_mb", 1)
	Library.get_texture(_imgs[1])            # another picture over the limit
	check(Library.is_texture_cached(_imgs[3]) and Library.get_texture(_imgs[3]) == shown, "over the limit the open map keeps the same picture (no second copy)")
	App.set_setting("library_texture_budget_mb", null)
	main.queue_free()
	await _frames(3)
