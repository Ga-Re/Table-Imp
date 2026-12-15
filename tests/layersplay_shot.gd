extends Node
## Visual driver (wave 9, KEY layersplay): Play with the GM's outliner, pictures placed during play, a torch on a token,
## a rider on a mount.
##   LP_SIZE=max|min LP_OUT=/tmp/dmc-shots-w9-layersplay/en/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w9-layersplay/en/last.png 2 '{}' res://tests/layersplay_shot.gd
## Shots: <size>_1_outliner (pane open: a crate dropped as prop + selected with its handles, a torch on a PC, a PC riding
## a horse), <size>_2_library (library section of the pane open), <size>_3_item_menu (action popover of the crate),
## <size>_4_search (outliner search), <size>_5_tv (the player display: the GM-only banner is not there).

var OUT := "/tmp/dmc-shots-w9-layersplay/en/"
var SIZE := "max"


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 14) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("LP shot ", name, " ", img.get_size())


func _find_play(n: Node) -> Control:
	if n.has_method("outliner_panel") and n.has_method("drop_assets"):
		return n
	for c in n.get_children():
		var r := _find_play(c)
		if r != null:
			return r
	return null


## A small picture file (procedural, own content) imported into the library like a Finder drop.
func _png(path: String, w: int, h: int, body: Color, edge: Color, round_shape: bool) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(w, h) * 0.5
	for y in h:
		for x in w:
			var d := (Vector2(x, y) - c) / c
			var inside := d.length() <= 1.0 if round_shape else (absf(d.x) <= 0.92 and absf(d.y) <= 0.92)
			if inside:
				var rim := (d.length() > 0.86) if round_shape else (absf(d.x) > 0.8 or absf(d.y) > 0.8)
				img.set_pixel(x, y, edge if rim else body.lerp(edge, 0.25 * absf(sin(float(x) * 0.25))))
	img.save_png(path)


func run() -> void:
	if not OS.get_environment("LP_OUT").is_empty():
		OUT = OS.get_environment("LP_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("LP_SIZE").is_empty():
		SIZE = OS.get_environment("LP_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	App.set_setting("play_outliner_open", true)
	var seed: GDScript = load("res://tests/play_seed.gd")
	var data: Dictionary = seed.call("seed_all")
	# pictures dropped from Finder: imported into the library first
	var dir := App.cache_dir("lp_shot")
	var files := PackedStringArray()
	for spec: Array in [["Crate", 256, 256, Color("#8a5a2b"), Color("#4a2d12"), false], ["Horse", 512, 512, Color("#9b6b3d"), Color("#3b2410"), true],
			["Banner", 256, 256, Color("#b03030"), Color("#ffd36b"), false], ["Torch", 128, 128, Color("#ffb040"), Color("#7a3a00"), true]]:
		var p := dir.path_join("%s.png" % spec[0])
		_png(p, spec[1], spec[2], spec[3], spec[4], spec[5])
		files.append(p)
	var holder := {"r": {}}
	Library.import_finished.connect(func(r: Dictionary) -> void: holder["r"] = r, CONNECT_ONE_SHOT)
	Library.import_paths(files, {"silent": true})
	for i in 300:
		if not (holder["r"] as Dictionary).is_empty():
			break
		await frames(1)
	await Library.wait_idle()
	var ids := {}
	for id: Variant in Library.query_ids({"kind": "image"}):
		ids[str(Library.get_item(str(id)).get("name", ""))] = str(id)
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	var pv := _find_play(get_tree().root)
	if pv == null:
		print("ERROR: play view not found")
		return
	pv.call("set_outliner_open", true)
	await frames(6)
	var pcs: Array = Play.tokens().filter(func(t: Variant) -> bool: return str((t as Dictionary).get("kind", "")) == "pc")
	if pcs.size() < 2:
		# the demo map has no party marker: place the party in the first room (next to the first token)
		var first: Dictionary = Play.tokens()[0] if not Play.tokens().is_empty() else {}
		Play.place_party(Play.get_view().snap_center(Store.v2(first.get("pos", [400, 400])) + Vector2(Play.get_view().get_cell_px() * 2, 0)))
		await frames(4)
		pcs = Play.tokens().filter(func(t: Variant) -> bool: return str((t as Dictionary).get("kind", "")) == "pc")
	if pcs.size() < 2:
		print("ERROR: no PCs placed")
		return
	var a: Dictionary = pcs[0]
	var b: Dictionary = pcs[1]
	var cell := Play.get_view().get_cell_px()
	var ap := Store.v2(a.get("pos"))
	# a torch on the first PC, the second PC on a horse, a crate as prop, a GM-only banner
	var torch := Play.items.place(str(ids.get("Torch", "")), ap + Vector2(cell * 0.3, -cell * 0.3), "attachment")
	var horse := Play.items.place(str(ids.get("Horse", "")), Store.v2(b.get("pos")) + Vector2(cell * 2, 0), "mount")
	if not horse.is_empty():
		var hp := Store.v2(Play.items.find(str(horse["id"])).get("pos"))
		Play.get_view().move_token(str(b["id"]), hp)
		Play.items.after_token_drop(str(b["id"]))
	var banner := Play.items.place(str(ids.get("Banner", "")), ap + Vector2(-cell * 3, cell * 2), "prop")
	if not banner.is_empty():
		Play.items.set_gm(str(banner["id"]), true)
	var crate := Play.items.place(str(ids.get("Crate", "")), ap + Vector2(cell * 2, cell * 2), "prop")
	Play.get_view().fit_rect(Rect2(ap - Vector2(cell * 6, cell * 4), Vector2(cell * 12, cell * 9)), false)
	print("LP placed torch=%s horse=%s banner=%s crate=%s" % [torch, horse, banner, crate])
	var panel: PlayOutlinerPanel = pv.call("outliner_panel")
	panel.outliner.rebuild()
	await snap("1_outliner")
	# library section of the pane
	var head: Button = panel.library_section().get_meta("header")
	head.pressed.emit()
	await snap("2_library")
	head.pressed.emit()
	await frames(6)
	# action popover of the crate
	if not crate.is_empty():
		var cp := Store.v2(Play.items.find(str(crate["id"])).get("pos"))
		var menu: PlayActionMenu = pv.call("action_menu")
		menu.open_item("runtime", str(crate["id"]), cp, Play.get_view().map_to_screen(cp))
		await snap("3_item_menu")
		menu.close()
	# search
	panel.outliner.set_filter(str(Library.get_item(str(ids.get("Horse", ""))).get("name", "Horse")).left(3))
	await snap("4_search")
	panel.outliner.set_filter("")
	# the player display: the GM-only banner is not on it
	Play.open_player_preview(Vector2i(900, 540))
	await frames(8)
	Play.set_tv_mode("follow")
	await frames(10)
	if Play.window != null:
		OS.low_processor_usage_mode = false
		await RenderingServer.frame_post_draw
		var img := Play.window.player_viewport().get_texture().get_image()
		if img != null:
			img.save_png(OUT + SIZE + "_5_tv.png")
	Play.close_player_window()
	await frames(4)
