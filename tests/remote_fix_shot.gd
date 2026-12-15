extends Node
## Visual driver for wave-7 remote-fix. Two sets (each run stays well inside shot.sh's 60 s):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-remote-fix/en/ DMC_SHOT_SET=app \
##     tools/shot.sh play /tmp/dmc-shots-w7-remote-fix/en/last.png 2 '{}' res://tests/remote_fix_shot.gd
## app: QR dialog content without a running scene (campaign picker, one campaign's codes), the TV-tab remote
##      section (new hint) and the QR dialog with a running scene ("Campaign: …").
## web: (headless Microsoft Edge against the app on 127.0.0.1) party picker while nothing runs, the player
##      handout with the player display open, the same during a blackout (nothing reaches the phone).

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
var OUT := "/tmp/dmc-shots-w7-remote-fix/en/"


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
		"--user-data-dir=/tmp/dmc-edge-remote-fix-shot", "--hide-scrollbars", "--force-device-scale-factor=2",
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


func qr_overlay() -> PanelContainer:
	var overlay := PanelContainer.new()
	overlay.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 0))
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	var qv := RemoteQrView.new()
	for side in ["left", "top", "right", "bottom"]:
		qv.add_theme_constant_override("margin_" + side, UI.s(16))
	overlay.add_child(qv)
	get_tree().root.add_child(overlay)
	return overlay


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "app"
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	# a second table with its own character (must never show up for the first one)
	var other := Campaigns.create_campaign("Zz Other table")
	var zed := Model.character("Zed GroupB")
	Campaigns.save_character(zed)
	(other["character_ids"] as Array).append(zed["id"])
	Campaigns.save_campaign(other)
	var scene: Dictionary = (d["scenes"] as Array)[0]
	Play.stop()
	await frames(6)
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	await frames(10)
	var base := Remote.base_url()
	if which == "app":
		var ov := qr_overlay()
		await snap("1_qr_no_scene_campaign_picker", 14)
		ov.queue_free()
		Play.start_scene(Campaigns.find_scene(str(scene["id"])))
		await frames(20)
		var pv := find_view(get_tree().root)
		var dock: TabContainer = pv.get("_dock") if pv != null else null
		if dock != null:
			for i in dock.get_tab_count():
				if str(dock.get_tab_control(i).name) == "tv":
					dock.current_tab = i
			await frames(8)
			for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
				(sc as ScrollContainer).scroll_vertical = 100000
		await snap("2_tv_tab_remote_hint", 20)
		ov = qr_overlay()
		await snap("3_qr_running_campaign", 14)
		ov.queue_free()
	else:
		await web("party_picker_no_scene_phone", base + "#k=" + Remote.auth.party, 500, 1000)
		Play.start_scene(Campaigns.find_scene(str(scene["id"])))
		await frames(20)
		Play.open_player_preview(Vector2i(480, 270))
		await frames(10)
		Play.show_handout((scene.get("handouts", []) as Array)[0])
		await frames(6)
		var ck := "#k=" + Remote.character_link(str((d["characters"] as Array)[0]["id"])).get_slice("#k=", 1)
		await web("player_handout_tv_open_phone", base + ck + "&t=handout", 500, 1000)
		Play.set_blackout(true)
		await frames(6)
		await web("player_handout_blackout_phone", base + ck + "&t=handout", 500, 1000)
		Play.set_blackout(false)
		Play.close_player_window()
	Remote.stop()
