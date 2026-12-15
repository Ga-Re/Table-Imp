extends Node
## Visual driver for the wave-5 play features (ARCHITECTURE §6b). Saves several PNGs per run:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w5-play/en/ DMC_SHOT_SET=max \
##     tools/shot.sh play /tmp/dmc-shots-w5-play/en/last.png 4 '{}' res://tests/play_w5_shot.gd
## DMC_SHOT_SET: max = maximised window 1470×891 (side dock open), min = minimum window 1100×680.
## Shots: top bar + option bar, action popover on a token / torch / door, fog legend, random
## encounter panel (mounted in the window), player window texture after the actions.

var OUT := "/tmp/dmc-shots-w5-play/"
var pv: Control


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func find_view(node: Node) -> Control:
	if node is Control and node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with("play/play_view.gd"):
		return node
	for c in node.get_children():
		var r := find_view(c)
		if r != null:
			return r
	return null


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "max"
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	if which == "min":
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.size = Vector2i(UI.s(1470), UI.s(891))
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	# a party marker in room A → the party is placed around it on the first start
	var doc: Dictionary = Library.load_doc(str(d["map_id"])).duplicate(true)
	var m := Model.token("Party")
	m["kind"] = "marker"
	m["color"] = "#e0a84a"
	m["pos"] = [650, 650]
	doc["tokens"].append(m)
	Library.save_doc(str(d["map_id"]), doc)
	Play.start_scene(d["scenes"][0])
	await frames(20)
	pv = find_view(get_tree().root)
	if pv == null:
		print("DRIVER FAIL: no play view")
		return
	var view: MapView = Play.get_view()
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await snap(which + "_1_bars")
	var tools: PlayTools = pv.get("tools")
	var menu: PlayActionMenu = pv.call("action_menu")
	var pc := ""
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			pc = str(t["id"])
			break
	# token action popover (conditions folded open), after a rotation and some damage
	var ppos := Store.v2(Play.find_token(pc)["pos"])
	Play.set_selected(pc)
	Play.run_item_action("token", pc, "rotate", {"deg": 45.0})
	Play.token_add_hp(pc, -4)
	Play.token_toggle_condition(pc, "Prone")
	tools.item_menu_requested.emit("token", pc, ppos, view.map_to_screen(ppos))
	await frames(4)
	menu.set("_cond_open", true)
	menu.call("_do_refresh")
	await snap(which + "_2_token_menu", 14)
	# torch in room A: extinguish through the menu
	var torch := ""
	for o in Play.active_map()["objects"]:
		if Store.v2(o["pos"]).distance_to(Vector2(350, 350)) < 5.0:
			torch = str(o["id"])
	tools.item_menu_requested.emit("object", torch, Vector2(350, 350), view.map_to_screen(Vector2(350, 350)))
	await snap(which + "_3_torch_menu", 8)
	Play.run_item_action("object", torch, "switch_off:light")
	# door menu (east door of room A)
	var door := ""
	for w in Play.active_map()["walls"]:
		if int(w.get("door", 0)) == Model.DOOR_DOOR and Store.v2(w["points"][0]).distance_to(Vector2(1200, 600)) < 2.0:
			door = str(w["id"])
	Play.run_item_action("wall", door, "open")
	tools.item_menu_requested.emit("wall", door, Vector2(1200, 650), view.map_to_screen(Vector2(1200, 650)))
	await snap(which + "_4_door_menu", 8)
	menu.close()
	# fog legend
	var legend: PlayFogLegend = pv.call("fog_legend")
	legend.open_below(pv.get("_fog_help"))
	await snap(which + "_5_fog_legend", 8)
	legend.close()
	# random encounter generator panel, mounted inside the window for the screenshot (the dialog is a native window)
	var panel := EncounterPanel.new()
	panel.show_scene_actions = false
	var sc := Play.active_scene()
	panel.setup({"campaign_id": str(sc["campaign_id"]), "scene_id": str(sc["id"])})
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 10.0, AppTheme.BORDER, 1.0, 12.0, 12.0))
	card.add_child(panel)
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.offset_left = UI.s(60)
	card.offset_right = -UI.s(60)
	card.offset_top = UI.s(40)
	card.offset_bottom = -UI.s(40)
	pv.add_child(card)
	panel.generate()
	await snap(which + "_6_encounter_panel", 12)
	var entries := panel.entries()
	card.queue_free()
	await frames(2)
	if entries.is_empty():
		var e := Model.encounter_entry("Goblin")
		e["count"] = 3
		entries = [e]
	pv.call("encounter_ready", entries)
	await snap(which + "_7_spawn_bar", 8)
	pv.call("spawn_pending")
	Play.set_tv_option("show_initiative", true)
	Play.send_tv_view(Vector2(800, 700), false)
	await snap(which + "_8_after", 10)
	await frames(10)
	await RenderingServer.frame_post_draw
	if Play.window != null:
		var img: Image = Play.window.get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(OUT + which + "_9_player.png")
			print("PLAYER SHOT saved")
