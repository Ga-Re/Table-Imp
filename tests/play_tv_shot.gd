extends "res://tests/atlas_land_shot.gd"
## Visual driver (player display: the one button, its window, pause picture, the players' codes):
##   C1_OUT=<dir> C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/play_tv_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("atlas_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var pic := world_picture()
	await Library.wait_idle()
	Play.start_scene(sc)
	await get_tree().create_timer(0.8).timeout
	var pv: Node = get_tree().root.find_children("*", "PlayWorldMap", true, false)[0].get_parent().get_parent()
	while not pv.has_method("set_world"):
		pv = pv.get_parent()
	Play.set_blackout(false, "")
	Play.set_ready_screen(false)
	var menu := PlayTvMenu.open(pv.get("_tv_open"))
	await snap("1_closed", menu)
	await snap("1b_topbar_closed")
	menu.hide()
	Play.open_player_preview(Vector2i(1280, 720))
	await get_tree().create_timer(0.5).timeout
	Remote.set_enabled(true)
	await get_tree().create_timer(1.5).timeout
	print("remote: ", Remote.is_running(), " starting ", Remote.is_starting(), " codes: ", Play.player_codes().size(), " camp ", RemoteApi.running_campaign_id())
	Play.set_ready_image(pic)
	Play.set_ready_screen(true)
	menu = PlayTvMenu.open(pv.get("_tv_open"))
	await snap("2_open_paused", menu)
	await snap("3_tv_pause_picture", Play.window)
	menu.hide()
	Play.set_ready_screen(false)
	Play.set_tv_rotation(90)
	Play.set_qr_screen(true)
	await snap("4_tv_codes_rot90", Play.window)
	Play.set_tv_rotation(0)
	await snap("5_tv_codes", Play.window)
	menu = PlayTvMenu.open(pv.get("_tv_open"))
	await snap("6_open_codes", menu)
	menu.hide()
	await snap("7_topbar_codes")
	Play.set_qr_screen(false)
	Play.set_tv_rotation(90)
	PlayMonitor.open()
	await get_tree().create_timer(0.4).timeout
	await snap("8_monitor_upright", PlayMonitor.window())
	PlayMonitor.set_upright(false)
	Play.set_ready_screen(true)
	await snap("9_monitor_as_display_paused", PlayMonitor.window())
	PlayMonitor.set_upright(true)
	await snap("9b_monitor_upright_paused", PlayMonitor.window())
	Play.set_ready_screen(false)
	await snap("9c_tv_live", Play.window)
	menu = PlayTvMenu.open(pv.get("_tv_open"))
	await snap("10_menu_monitor", menu)
	menu.hide()
	PlayMonitor.close()
	Play.set_tv_rotation(0)
	Play.set_qr_screen(false)
	Play.set_ready_image("")
	Remote.set_enabled(false)
	Play.close_player_window()
	Play.stop()
	App.set_continuous("atlas_shot", false)
