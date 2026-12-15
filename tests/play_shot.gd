extends Node
## Visual driver for the play view (tools/shot.sh play <out.png> 40 '<json>' res://tests/play_shot.gd).
## JSON args (4th shot.sh argument): {"player_out": "/tmp/x.png", "variant": "gm"|"nomap"|"handout"|"calib"|"weather",
## "tab": 0..5, "rotation": 0|90|180|270}. Seeds a campaign whose scene map is the engine's demo
## dungeon, starts the scene, plays a few moves and (optionally) captures the player window.


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var variant := str(args.get("variant", "gm"))
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	# the play view is already built when this driver runs: switch its dock tab directly
	var dock := _find_dock(get_tree().root)
	if dock != null:
		dock.current_tab = clampi(int(args.get("tab", 0)), 0, dock.get_tab_count() - 1)
	if variant == "nomap":
		Play.start_scene(d["scenes"][1])
		Play.add_party_to_initiative()
		await _frames(10)
		return
	Play.start_scene(d["scenes"][0])
	await _frames(20)
	var view: MapView = Play.get_view()
	# the party walks: one PC through the open door into the southern corridor
	var pcs: Array = []
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			pcs.append(t)
	if pcs.size() > 0:
		for p: Vector2 in [Vector2(750, 850), Vector2(750, 1050), Vector2(750, 1250)]:
			view.move_token(str(pcs[0]["id"]), p)
			await _frames(8)
		view.move_token(str(pcs[0]["id"]), Vector2(750, 950))
		await _frames(8)
	# manual reveal of a corner of the crystal hall
	view.fog_reveal_rect(Rect2(1900, 350, 450, 350))
	Play.mark_fog_dirty()
	# combat: party + encounter, two turns in, some damage and a condition
	Play.add_party_to_initiative()
	for e in Play.active_scene()["encounter"]:
		Play.spawn_entry(e, true, true, Vector2(2100, 800) if str(e["name"]) == "Oger" else Vector2(900, 1500), str(e["name"]) != "Oger")
	Play.initiative.start()
	Play.initiative.next_turn()
	var cs := Play.initiative.combatants
	if cs.size() > 2:
		Play.initiative.damage(str(cs[2]["id"]), 9)
		Play.initiative.toggle_condition(str(cs[2]["id"]), "Poisoned")
		Play.set_selected(str(cs[1]["token_id"]))
	Play.set_tv_option("show_initiative", true)
	Play.set_tv_option("show_banner", true)
	Play.set_tv_rotation(int(args.get("rotation", 0)))
	Play.send_tv_view(Vector2(800, 800), false)
	await _frames(10)
	view.fit(false)
	var out := str(args.get("player_out", ""))
	if not out.is_empty():
		Play.open_player_preview(Vector2i(1280, 720))
		await _frames(6)
		match variant:
			"handout":
				Play.show_handout(Play.active_scene()["handouts"][0])
			"calib":
				Play.set_calibration_screen(true)
			"weather":
				Play.set_fx("rain", 0.8)
				Play.set_fx("fog", 0.5)
				Play.apply_env_preset("night")
			"ready":
				Play.set_ready_screen(true)
			"fit":
				Play.set_tv_mode("fit")
			"ping":
				Play.ping(Vector2(750, 700))
		await _frames(25)
		await RenderingServer.frame_post_draw
		var img: Image = Play.window.get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(out)
			print("PLAYER SHOT saved %s (%dx%d)" % [out, img.get_width(), img.get_height()])
		else:
			print("PLAYER SHOT failed: empty image")


func _find_dock(node: Node) -> TabContainer:
	if node is TabContainer and node.has_node("initiative") and node.has_node("tv"):
		return node as TabContainer
	for c in node.get_children():
		var found := _find_dock(c)
		if found != null:
			return found
	return null
