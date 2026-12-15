extends Node
## Visual driver (wave 9, KEY layersplay-fix): the Characters layer hidden from the players in Play.
##   LP_SIZE=max|min LP_OUT=/tmp/dmc-shots-w9-layersplay-fix/en/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w9-layersplay-fix/en/last.png 2 '{}' res://tests/layersplay_fix_shot.gd
## Shots: <size>_1_chars_hidden (outliner: Characters eye off; a torch hangs on a monster), <size>_2_tv (the player
## display: neither the monster nor its torch), <size>_3_toast (live reload drops a picture of a deleted level: toast).

var OUT := "/tmp/dmc-shots-w9-layersplay-fix/en/"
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
		print("LPF shot ", name, " ", img.get_size())


func _find_play(n: Node) -> Control:
	if n.has_method("outliner_panel") and n.has_method("drop_assets"):
		return n
	for c in n.get_children():
		var r := _find_play(c)
		if r != null:
			return r
	return null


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
	# a torch picture (own procedural art) imported like a Finder drop
	var p := App.cache_dir("lpf_shot").path_join("Torch.png")
	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in 128:
		for x in 128:
			var d := Vector2(x - 64, y - 64).length()
			if d < 60:
				img.set_pixel(x, y, Color("#7a3a00") if d > 52 else Color("#ffb040"))
	img.save_png(p)
	var holder := {"r": {}}
	Library.import_finished.connect(func(r: Dictionary) -> void: holder["r"] = r, CONNECT_ONE_SHOT)
	Library.import_paths(PackedStringArray([p]), {"silent": true})
	for i in 300:
		if not (holder["r"] as Dictionary).is_empty():
			break
		await frames(1)
	await Library.wait_idle()
	var torch_id := ""
	for id: Variant in Library.query_ids({"kind": "image"}):
		if str(Library.get_item(str(id)).get("name", "")) == "Torch":
			torch_id = str(id)
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	var pv := _find_play(get_tree().root)
	if pv == null:
		print("ERROR: play view not found")
		return
	pv.call("set_outliner_open", true)
	await frames(6)
	var mon: Dictionary = {}
	for t: Variant in Play.tokens():
		if str((t as Dictionary).get("kind", "")) != "pc" and not bool((t as Dictionary).get("hidden", false)):
			mon = t
			break
	if mon.is_empty():
		print("ERROR: no visible monster / NPC token")
		return
	var v := Play.get_view()
	var cell := v.get_cell_px()
	var mp := Store.v2(mon.get("pos"))
	Play.set_token_hidden(str(mon["id"]), false)
	var torch := Play.items.place(torch_id, mp + Vector2(cell * 0.25, -cell * 0.25), "attachment")
	print("LPF torch=%s on %s" % [torch, MapAttach.parent_id(Play.items.find(str(torch.get("id", ""))))])
	v.fit_rect(Rect2(mp - Vector2(cell * 6, cell * 4), Vector2(cell * 12, cell * 8)), false)
	Play.items.set_frame_players("character", false)
	var panel: PlayOutlinerPanel = pv.call("outliner_panel")
	panel.outliner.rebuild()
	await snap("1_chars_hidden")
	Play.open_player_preview(Vector2i(900, 540))
	await frames(8)
	Play.set_tv_mode("follow")
	await frames(10)
	if Play.window != null:
		OS.low_processor_usage_mode = false
		await RenderingServer.frame_post_draw
		var tv := Play.window.player_viewport().get_texture().get_image()
		if tv != null:
			tv.save_png(OUT + SIZE + "_2_tv.png")
	Play.close_player_window()
	await frames(4)
	# a picture whose level the editor deleted: the live reload hook drops it with a toast
	var dead := PlayItems.normalize(Model.map_object(torch_id))
	dead["level"] = "deleted-level"
	Play.items.list.append(dead)
	Play.items.after_reload()
	await snap("3_toast", 6)
