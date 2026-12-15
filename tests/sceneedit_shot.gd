extends Node
## Visual driver (wave 12, KEY overlay): the map editor in SCENE MODE (N1 / N2 / N3) in the real app window.
##   SE_LANG=en|de SE_SIZE=max|min SE_OUT=/tmp/dmc-shots-w12-overlay/ \
##   tools/shot.sh map_editor /tmp/dmc-shots-w12-overlay/last.png 3 '{}' res://tests/sceneedit_shot.gd
## Shots <OUT><lang>_<size>_<n>_<what>.png:
##   1_card (top bar "Scene: X · on map: Y" + "Edit the map itself", inspector scene card: counts, changed sections,
##   removed map items with restore buttons), 2_outliner (origin badges + "Removed in this scene" + the locked Levels
##   section), 3_item (a changed map item: origin badge + "Back to the map's version"), 4_orphans (the banner after the map
##   file dropped an item the scene changed), 5_scene_page (the scene's Map tab: "Edit for this scene" + "Edit the map
##   itself (affects 2 scenes)")

var OUT := "/tmp/dmc-shots-w12-overlay/"
var tag := ""
var _tmp := ""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	OS.low_processor_usage_mode = false
	for n in get_tree().root.get_children():
		if n is CanvasItem:
			(n as CanvasItem).queue_redraw()
	# integrate (wave 12): a windowed (minimum size) window that macOS does not show on screen gets no frame_post_draw —
	# draw it ourselves (as scenecomp_shot does)
	RenderingServer.force_draw(false)
	RenderingServer.force_draw(false)
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("SHOT ", OUT + tag + "_" + name + ".png")


func _find_view(path: String) -> Node:
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var sc: Variant = n.get_script()
		if sc is Script and (sc as Script).resource_path == path:
			return n
		stack.append_array(n.get_children())
	return null


func _wall(a: Vector2, b: Vector2, id: String) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [Store.arr(a), Store.arr(b)]
	return w


func run() -> void:
	OUT = OS.get_environment("SE_OUT") if not OS.get_environment("SE_OUT").is_empty() else OUT
	DirAccess.make_dir_recursive_absolute(OUT)
	_tmp = App.cache_dir("sceneedit_shot")
	Store.ensure_dir(_tmp)
	var lang := OS.get_environment("SE_LANG") if not OS.get_environment("SE_LANG").is_empty() else "en"
	var size := OS.get_environment("SE_SIZE") if not OS.get_environment("SE_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(10)
	await Library.wait_idle()
	OS.low_processor_usage_mode = false
	# seed: a camp picture wrapped into a map file with walls, lights, tents; two scenes on it
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(70, 70), Vector2.ZERO, Vector2i(1400, 980), false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 8:
		im.fill_rect(Rect2i(rng.randi_range(0, 1100), rng.randi_range(0, 700), rng.randi_range(120, 300), rng.randi_range(100, 240)), Color.from_hsv(rng.randf() * 0.2 + 0.05, 0.4, 0.5))
	var pp := _tmp.path_join("Bandit camp.png")
	im.save_png(pp)
	var pic := Library.import_file(pp, {"category": "map_image"})
	var map_item := CampaignOps.create_map_from_asset(Library.get_item(str(pic["id"])), "Bandit camp")
	var mid := str(map_item["id"])
	var d := Library.load_doc(mid)
	d["walls"] = [_wall(Vector2(140, 140), Vector2(700, 140), "w1"), _wall(Vector2(700, 140), Vector2(700, 560), "w2"), _wall(Vector2(140, 560), Vector2(700, 560), "w3")]
	var names := ["Big tent", "Supply tent", "Campfire"]
	var objs: Array = []
	for i in 3:
		var o := Model.map_object("")
		o["id"] = "o%d" % i
		o["name"] = names[i]
		o["pos"] = [280.0 + i * 160.0, 350.0]
		objs.append(o)
	d["objects"] = objs
	var lights: Array = []
	for i in 2:
		var l := Model.light()
		l["id"] = "l%d" % i
		l["name"] = ["Campfire light", "Lantern"][i]
		l["pos"] = [420.0 + i * 300.0, 360.0]
		lights.append(l)
	d["lights"] = lights
	var tw := MapLevels.add(d, "Watch tower")
	tw["id"] = "tower"
	Library.save_doc(mid, d)
	var c := Campaigns.create_campaign("Bandits of the pass")
	var se := Campaigns.create_session(str(c["id"]), "The raid")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp after the raid" if lang == "en" else "Lager nach dem Überfall")   # i18n-ok
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sc2 := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp before the raid" if lang == "en" else "Lager vor dem Überfall")   # i18n-ok
	sc2["map_id"] = mid
	Campaigns.save_scene(sc2)
	App.navigate("map_editor", {"scene_id": str(sc["id"])})
	await _frames(20)
	var ed := _find_view("res://editor/map_editor_view.gd") as MapEditorView
	if ed == null or not ed.scene.active():
		print("SHOT FAIL: no scene mode")
		return
	# the scene's changes: a palisade wall, the big tent moved, the lantern and the supply tent gone, darker
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(Vector2(140, 700), Vector2(900, 700), "w_scene")}])
	ed.edit("Move", [{"kind": "object", "id": "o0"}], func(it: Dictionary) -> void:
		it["pos"] = [300.0, 470.0]
		it["rotation"] = 25.0)
	ed.remove_items("Delete", [{"kind": "light", "id": "l1"}, {"kind": "object", "id": "o1"}])
	ed.edit_section("Change darkness", "environment", func() -> void: ed.doc["environment"]["darkness"] = 0.4)
	ed.save_now(true)
	ed.clear_selection()
	ed.show_dock_tab("inspector")
	ed.view.fit(false)
	await _frames(10)
	await _shot("1_card")
	# 2: outliner with badges + the removed frame unfolded; Levels section (locked) open
	ed.show_dock_tab("layers")
	var layers: EdLayers = ed.get("_layers")
	layers.outline.set("_collapsed", {"frame:scene_removed": false, "frame:prop": false})
	layers.rebuild()
	await _frames(5)
	layers.outline.call("_restore_scroll", "removed:light:l1")
	await _frames(5)
	await _shot("2_outliner")
	# 3: a changed map item selected
	ed.select([{"kind": "object", "id": "o0"}])
	ed.show_dock_tab("inspector")
	await _frames(10)
	await _shot("3_item")
	# overlay-fix (N3): the map picture selected — "Fit map to image" greyed; the grid tool — "Scale content" greyed
	if not ed.arr("image").is_empty():
		ed.select([{"kind": "image", "id": str((ed.arr("image")[0] as Dictionary)["id"])}])
		ed.show_dock_tab("inspector")
		await _frames(10)
		await _shot("6_fit_locked")
	ed.clear_selection()
	ed.set_tool("grid")
	ed.show_dock_tab("tool")
	await _frames(10)
	await _shot("7_grid_locked")
	ed.set_tool("select")
	# 4: the map file drops the moved tent → the banner lists it once on the next open
	ed.close_map()
	var d2 := Library.load_doc(mid)
	(d2["objects"] as Array).assign((d2["objects"] as Array).filter(func(o: Dictionary) -> bool: return str(o["id"]) != "o0"))
	Library.save_doc(mid, d2)
	ed.open_scene(str(sc["id"]))
	ed.show_dock_tab("inspector")
	await _frames(10)
	await _shot("4_orphans")
	# 5: the scene page's Map tab
	ed.save_now(true)
	App.navigate("campaigns", {"campaign_id": str(c["id"]), "session_id": str(se["id"]), "scene_id": str(sc["id"])})
	await _frames(20)
	var sd := _find_view("res://campaign/scene_detail.gd")
	if sd != null and sd.has_method("_go_tab"):
		sd.call("_go_tab", 1)
	await _frames(15)
	await _shot("5_scene_page")
