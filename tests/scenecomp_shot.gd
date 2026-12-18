extends Node
## Visual driver (wave 12, KEY scene): the scene side of a scene's map in the real app window.
##   SC_LANG=en|de SC_SIZE=max|min SC_OUT=/tmp/dmc-shots-w12-scene/ \
##   tools/shot.sh campaigns /tmp/dmc-shots-w12-scene/last.png 3 '{}' res://tests/scenecomp_shot.gd
## Shots <OUT><lang>_<size>_<n>_<what>.png:
##   1_map_tab   scene page Map tab: "Map file: X · shared by N scenes · M scene changes", the orphan banner (N2, the map
##               file dropped an item the scene changed), "Set up scene" / "Edit the map ↗" / "Fork …"
##   2_fork      the fork dialog's content (native dialogs are not in screenshots: shown inside the page)
##   3_keep      Play: the "Keep in this scene?" question's content over the running scene
##   4_after     the scene page after the fork: its own map file, no scene changes
##   5_library   library map detail with "Used by N scenes"

var OUT := "/tmp/dmc-shots-w12-scene/"
var tag := ""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	OS.low_processor_usage_mode = false
	for n in get_tree().root.get_children():
		if n is CanvasItem:
			(n as CanvasItem).queue_redraw()
	# a windowed (minimum size) window that macOS does not show on screen gets no frame_post_draw: draw it ourselves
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


## A dialog's content shown inside `host` (centered card) — native dialogs do not appear in screenshots.
func _show_card(host: Control, content: Control) -> Control:
	var p := UI.panel(UI.margin(content, 18), "Card")
	p.name = "ShotCard"
	var cc := CenterContainer.new()
	cc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cc.add_child(p)
	host.add_child(cc)
	return cc


func run() -> void:
	OUT = OS.get_environment("SC_OUT") if not OS.get_environment("SC_OUT").is_empty() else OUT
	DirAccess.make_dir_recursive_absolute(OUT)
	var lang := OS.get_environment("SC_LANG") if not OS.get_environment("SC_LANG").is_empty() else "en"
	var size := OS.get_environment("SC_SIZE") if not OS.get_environment("SC_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
		win.move_to_center()
		win.move_to_foreground()   # a window behind other windows is not drawn on macOS (no frame_post_draw)
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(10)
	await Library.wait_idle()
	OS.low_processor_usage_mode = false
	var tmp := App.cache_dir("scenecomp_shot")
	Store.ensure_dir(tmp)
	# a camp picture wrapped into a map file (walls, tents, lights); three scenes on it
	var host: GDScript = load("res://tests/fitsession_host.gd")
	var im: Image = host.call("make_picture", "square", Vector2(70, 70), Vector2.ZERO, Vector2i(1400, 980), false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 8:
		im.fill_rect(Rect2i(rng.randi_range(0, 1100), rng.randi_range(0, 700), rng.randi_range(120, 300), rng.randi_range(100, 240)), Color.from_hsv(rng.randf() * 0.2 + 0.05, 0.4, 0.5))
	var pp := tmp.path_join("Bandit camp.png")
	im.save_png(pp)
	var pic := Library.import_file(pp, {"category": "map_image"})
	var map_item := CampaignOps.create_map_from_asset(Library.get_item(str(pic["id"])), "Bandit camp")
	var mid := str(map_item["id"])
	var d := Library.load_doc(mid)
	d["walls"] = [_wall(Vector2(140, 140), Vector2(700, 140), "w1"), _wall(Vector2(700, 140), Vector2(700, 560), "w2")]
	var objs: Array = []
	for i in 3:
		var o := Model.map_object("")
		o["id"] = "o%d" % i
		o["name"] = ["Big tent", "Supply tent", "Campfire"][i]
		o["pos"] = [280.0 + i * 160.0, 350.0]
		objs.append(o)
	d["objects"] = objs
	Library.save_doc(mid, d)
	var c := Campaigns.create_campaign("Bandits of the pass")
	var se := Campaigns.create_session(str(c["id"]), "The raid")
	var titles := ["Camp after the raid", "Camp before the raid", "Night watch"] if lang == "en" else ["Lager nach dem Überfall", "Lager vor dem Überfall", "Nachtwache"]   # i18n-ok
	var scs: Array = []
	for t: String in titles:
		var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), t)
		sc["map_id"] = mid
		Campaigns.save_scene(sc)
		scs.append(sc)
	var sa: Dictionary = scs[0]
	# scene A's own setup (as the scene editor writes it, states-only rule SceneRules): a bandit and a lantern of its
	# own, the campfire's switch state changed, darker
	var sdir := Campaigns.scene_dir(sa)
	var cc := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var cd: Dictionary = cc["doc"]
	var bandit := Model.token("Bandit")
	bandit["kind"] = "monster"
	bandit["disposition"] = "hostile"
	bandit["pos"] = [420.0, 600.0]
	(cd["tokens"] as Array).append(bandit)
	var lamp := Model.light()
	lamp["pos"] = [560.0, 600.0]
	(cd["lights"] as Array).append(lamp)
	for o: Dictionary in cd["objects"]:
		if str(o["id"]) == "o2":
			o["switches"] = {"fire": false}
	(cd["environment"] as Dictionary)["darkness"] = 0.4
	MapOverlay.save_file(sdir, SceneRules.allowed(cc["base"], cd, {"scene_dir": sdir, "base_id": mid})["overlay"])
	# the map file later drops the campfire the scene had turned → listed once on the scene page (N2)
	var d2 := Library.load_doc(mid)
	(d2["objects"] as Array).assign((d2["objects"] as Array).filter(func(o: Dictionary) -> bool: return str(o["id"]) != "o2"))
	Library.save_doc(mid, d2)
	# 1: the scene page's Map tab
	App.navigate("campaigns", {"campaign_id": str(c["id"]), "session_id": str(se["id"]), "scene_id": str(sa["id"])})
	await _frames(20)
	var sd := _find_view("res://campaign/scene_detail.gd")
	if sd == null:
		print("SHOT FAIL: no scene page")
		return
	sd.call("_go_tab", 1)
	for i in 60:
		if sd.find_child("OrphanBanner", true, false) != null:
			break
		await _frames(1)
	await _frames(10)
	await _shot("1_map_tab")
	# 2: the fork dialog's content
	var card := _show_card(sd as Control, SceneMapOps.fork_content(Campaigns.find_scene(str(sa["id"]))))
	await _frames(5)
	await _shot("2_fork")
	card.queue_free()
	await _frames(2)
	# 3: Play — pictures placed, a map object hidden for this scene, the grid switched → "Keep in this scene?"
	var tex := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	tex.fill(Color8(180, 120, 60))
	MapAssets.register_texture("scs-crate", ImageTexture.create_from_image(tex))
	Play.start_scene(Campaigns.find_scene(str(sa["id"])))
	await _frames(20)
	Play.items.place("scs-crate", Vector2(560, 420), "prop")
	Play.items.place("scs-crate", Vector2(640, 420), "prop")
	Play.items.set_map_override("object", "o0", {"gm_only": true})
	Play.items.toggle_grid()
	await _frames(5)
	var pv := _find_view("res://play/play_view.gd") as Control
	if pv != null:
		_show_card(pv, PlaySceneKeep.confirm_content(PlaySceneKeep.summary()))
		await _frames(5)
		await _shot("3_keep")
	PlaySceneKeep.keep()
	Play.stop()
	# 4: fork → the scene page afterwards
	SceneMapOps.fork(Campaigns.find_scene(str(sa["id"])), SceneMapOps.fork_name(Campaigns.find_scene(str(sa["id"]))))
	App.navigate("campaigns", {"campaign_id": str(c["id"]), "session_id": str(se["id"]), "scene_id": str(sa["id"])})
	await _frames(20)
	sd = _find_view("res://campaign/scene_detail.gd")
	if sd != null:
		sd.call("_go_tab", 1)
		await _frames(10)
		await _shot("4_after")
	# 5: the library's map detail: "Used by N scenes"
	App.navigate("library", {"kind": "map", "item_id": mid})
	await _frames(25)
	await _shot("5_library")
