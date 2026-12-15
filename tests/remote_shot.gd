extends Node
## Visual driver for the wave-7 remote (KEY remote). Saves several PNGs per run:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-remote/en/ DMC_SHOT_SET=gm \
##     tools/shot.sh play /tmp/dmc-shots-w7-remote/en/last.png 2 '{}' res://tests/remote_shot.gd
## DMC_SHOT_SET: gm = TV tab section + QR codes (window 1100×680) + GM web app pages; player = player web pages.
## The web pages are rendered by a headless Microsoft Edge (if installed; temporary profile, loopback only)
## against the running app — the server binds 127.0.0.1 here, so no macOS firewall prompt appears.

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
var OUT := "/tmp/dmc-shots-w7-remote/en/"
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


func web(name: String, url: String, w: int, h: int) -> void:
	if not FileAccess.file_exists(EDGE):
		print("SNAP web skipped (no Edge)")
		return
	var path := OUT + "web_" + name + ".png"
	DirAccess.remove_absolute(path)
	var pid := OS.create_process(EDGE, ["--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
		"--disable-sync", "--disable-background-networking", "--disable-component-update", "--disable-extensions",
		"--user-data-dir=/tmp/dmc-edge-remote-shot", "--hide-scrollbars", "--force-device-scale-factor=2",
		"--window-size=%d,%d" % [w, h], "--virtual-time-budget=4000", "--screenshot=" + path, url])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 12000:
		await frames(2)
		if FileAccess.file_exists(path) and FileAccess.get_file_as_bytes(path).size() > 0:
			break
	await frames(10)
	if OS.is_process_running(pid):
		OS.kill(pid)
	print("SNAP web ", name, " ", FileAccess.file_exists(path))


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "gm"
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var chars: Array = d["characters"]
	# a portrait for the first character (procedural image imported into the library)
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			var dx := (x - 128) / 128.0
			var dy := (y - 110) / 128.0
			var face := dx * dx + dy * dy < 0.28
			img.set_pixel(x, y, Color(0.85, 0.66, 0.5) if face else Color(0.25 + y / 900.0, 0.32, 0.55 + x / 1200.0))
	var pp := App.cache_dir("remote_shot").path_join("thalia.png")
	img.save_png(pp)
	var pit: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	var pid := str(pit.get("id", ""))
	if pid.is_empty():
		for it in Library.query({"kind": ["image"]}):
			if str(it["name"]).to_lower().contains("thalia"):
				pid = str(it["id"])
	var thalia: Dictionary = Campaigns.get_character(str(chars[0]["id"]))
	thalia["portrait_asset"] = pid
	thalia["species"] = "Elf"
	thalia["class_name"] = "Ranger"
	thalia["conditions"] = ["Poisoned"]
	thalia["abilities"] = {"str": 12, "dex": 18, "con": 14, "int": 10, "wis": 15, "cha": 8}
	thalia["speed"] = 35
	thalia["passive_perception"] = 14
	Campaigns.save_character(thalia)
	# sounds for the mixer
	for n: String in ["Tavern crowd", "Crackling fire", "Rain on the roof"]:
		Library.create_item("sound", n, {"category": "ambience"})
	var pads: Array = []
	for n: String in ["Door slam", "Wolf howl", "Thunder", "Sword clash", "Dragon roar"]:
		pads.append(Library.create_item("sound", n, {"category": "sfx"}))
	var scene: Dictionary = (d["scenes"] as Array)[0]
	var amb: Array = []
	for it in Library.query({"kind": ["sound"]}):
		if str(it.get("category", "")) == "ambience":
			amb.append({"asset_id": str(it["id"]), "volume": 0.7, "enabled": amb.is_empty()})
	scene["ambience"] = amb
	scene["soundboard"] = pads.map(func(p: Dictionary) -> String: return str(p["id"]))
	Campaigns.save_scene(scene)
	Play.start_scene(Campaigns.find_scene(str(scene["id"])))
	await frames(20)
	pv = find_view(get_tree().root)
	# initiative: party + encounter, one hidden enemy, combat running
	Play.add_party_to_initiative(true)
	for e in scene.get("encounter", []):
		Play.initiative.add_encounter_entry(e, true)
	var hid := PlayInitiative.combatant("Cult spy", "npc")
	hid["hidden"] = true
	hid["hp"] = 9
	hid["hp_max"] = 9
	Play.initiative.add(hid)
	Play.initiative.next_turn()
	Play.initiative.damage(str(Play.initiative.combatants[1]["id"]), 4)
	Play.set_tv_option("show_initiative", true)
	Play.set_tv_option("show_banner", false)
	SessionLog.add("loot", "Loot: 40 gold pieces and a silver key", {"auto": false})
	Remote.auth.load_tokens()
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	await frames(10)
	var base := Remote.base_url()
	if which == "gm":
		# ---- TV tab: remote section at the bottom
		var dock: TabContainer = pv.get("_dock") if pv != null else null
		if dock != null:
			for i in dock.get_tab_count():
				if str(dock.get_tab_control(i).name) == "tv":
					dock.current_tab = i
			await frames(8)
			for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
				(sc as ScrollContainer).scroll_vertical = 100000
		await snap("1_tv_tab_remote", 20)
		# ---- QR dialog content, shown in the window (native dialogs are separate OS windows)
		var overlay := PanelContainer.new()
		overlay.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 0))
		overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		var qv := RemoteQrView.new()
		qv.add_theme_constant_override("margin_left", UI.s(16))
		qv.add_theme_constant_override("margin_top", UI.s(16))
		qv.add_theme_constant_override("margin_right", UI.s(16))
		qv.add_theme_constant_override("margin_bottom", UI.s(16))
		overlay.add_child(qv)
		get_tree().root.add_child(overlay)
		await snap("2_qr_codes", 12)
		for b in qv.find_children("*", "Button", true, false):
			if (b as Button).text == tr("Show GM code"):
				(b as Button).pressed.emit()
		await snap("3_qr_codes_gm_revealed", 30)
		overlay.queue_free()
		# ---- GM web app (iPad portrait 820×1180, phone 390×844)
		var gk := "#k=" + Remote.auth.gm
		await web("gm_initiative_ipad", base + gk + "&t=init", 820, 1180)
		await web("gm_map_ipad", base + gk + "&t=map", 820, 1180)
		await web("gm_sound_ipad", base + gk + "&t=sound", 820, 1180)
		await web("gm_scene_phone", base + gk + "&t=scene", 500, 1000)
		await web("gm_log_phone", base + gk + "&t=log", 500, 1000)
	else:
		# remote-fix: phones get handouts / the turn order only while the player display is open
		Play.open_player_preview(Vector2i(480, 270))
		await frames(10)
		Play.show_handout((scene.get("handouts", []) as Array)[0])
		await frames(4)
		var ck := "#k=" + Remote.character_link(str(chars[0]["id"])).get_slice("#k=", 1)
		await web("player_character_phone", base + ck + "&t=char", 500, 1000)
		await web("player_handout_phone", base + ck + "&t=handout", 500, 1000)
		await web("player_initiative_phone", base + ck + "&t=init", 500, 1000)
		await web("player_dice_phone", base + ck + "&t=dice", 500, 1000)
		await web("party_picker_phone", base + "#k=" + Remote.auth.party, 500, 1000)
		await web("invalid_link_phone", base + "#k=AAAAAAAAAAAAAAAAAAAAAA", 500, 1000)
		Play.close_player_window()
	Remote.stop()
