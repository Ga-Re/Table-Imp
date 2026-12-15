extends Node
## Visual driver for wave 8 playgap. Saves several PNGs per run (EN, or DE with a German workspace):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-playgap/en/ tools/shot.sh dashboard /tmp/dmc-shots-w8-playgap/en/last.png 3 '{}' res://tests/playgap_shot.gd
## Minimum window 1100×680. Shots: GM peek with the live TV (+ TV picture), saving throws for targeted tokens,
## blackout with a dice roll (+ TV picture), "End session?" dialog content, calendar weather on the GM map + TV tab,
## "Map updated" after the editor saved, grid note of an estimated picture map.

var OUT := "/tmp/dmc-shots-w8-playgap/en/"
var pv: Control


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await get_tree().create_timer(0.35).timeout   # fades (cards, bars) are 0.2 s
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func snap_tv(name: String) -> void:
	await frames(4)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	if Play.window == null:
		print("SNAP TV: no window")
		return
	var img := Play.window.get_texture().get_image()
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


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var cid := str(d["campaign"]["id"])
	var map_id := str(d["map_id"])
	var doc: Dictionary = Library.load_doc(map_id).duplicate(true)
	doc["environment"]["daylight"] = true
	doc["environment"]["darkness"] = 0.0
	MapLevels.migrate(doc)
	MapLevels.find(doc, MapLevels.FIRST_ID)["name"] = I18n.t("Ground floor")
	MapLevels.find(doc, MapLevels.FIRST_ID)["outdoor"] = true
	var cellar := MapLevels.add(doc, I18n.t("Cellar"))
	cellar["outdoor"] = false
	var cd := MapLevels.data_of(doc, str(cellar["id"]))
	(cd["images"] as Array).assign((doc["images"] as Array).duplicate(true))
	(cd["walls"] as Array).assign((doc["walls"] as Array).duplicate(true))
	Library.save_doc(map_id, doc)
	var session: Dictionary = d["session"]
	session["status"] = "running"
	Campaigns.save_session(session)
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 13 * 60 + 10)
	CampaignCalendar.set_weather(cid, "rain", 0.7)
	Play.start_scene(d["scenes"][0])
	await frames(20)
	pv = find_view(get_tree().root)
	if pv == null:
		print("DRIVER FAIL: no play view")
		return
	var view: MapView = Play.get_view()
	Play.place_party(Vector2(540, 1000))   # the party in the lower room (the seed map has no party marker)
	await frames(4)
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
	Play.set_tv_mode("fit")
	# ---- 1 GM peek: the TV keeps the party's level live
	PlayLevels.show(str(cellar["id"]))
	await frames(10)
	view.fit(false)
	await snap("1_gm_peek_live_tv")
	await snap_tv("1b_tv_party_level")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(6)
	# ---- 2 saving throws for the targeted tokens
	var pcs := PackedStringArray()
	for t in Play.tokens():
		if str((t as Dictionary).get("kind", "")) == "pc":
			pcs.append(str(t["id"]))
	for t in Play.tokens():
		if str((t as Dictionary).get("kind", "")) == "monster" and not bool(t.get("hidden", false)) and pcs.size() < 5:
			pcs.append(str(t["id"]))
	Play.save_target_source = func() -> PackedStringArray: return pcs
	var payload := {"k": "save", "dc": 15, "ab": "dex", "l": I18n.t("Fire breath"), "w": "Drache", "d": ["8d6"], "h": true}
	PlaySaves.handle_meta(DiceText.meta_for(payload))
	await snap("2_save_results")
	var card: Control = pv.call("save_card")
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text == tr("Apply damage"):
			(b as Button).pressed.emit()
	await snap("2b_save_damage_applied")
	pv.call("_hide_save_card")
	Play.save_target_source = Callable()
	# ---- 3 blackout + dice roll
	Play.set_blackout(true)
	await frames(4)
	DiceTray.roll("1d20+5", {"visibility": "public", "open": false, "label": I18n.t("Attack"), "who": "Thalia"})
	await frames(20)
	await snap_tv("3_tv_blackout_with_roll")
	await snap("3b_gm_blackout_with_roll")
	Play.set_blackout(false)
	await frames(30)
	await snap_tv("3c_tv_after_blackout")
	# ---- 4 GM weather + TV tab
	Play.sky.set_weather_gm(true)
	var dock: TabContainer = pv.get("_dock")
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "tv":
			dock.current_tab = i
	await frames(10)
	var tvp := dock.get_current_tab_control()
	var sc := tvp.find_children("*", "ScrollContainer", true, false)
	if not sc.is_empty():
		await frames(4)
		(sc[0] as ScrollContainer).scroll_vertical = 100000
	await snap("4_gm_weather_tv_tab", 20)
	Play.sky.set_weather_gm(false)
	# ---- 5 "Map updated"
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	var w := Model.wall("solid")
	w["points"] = [[200, 200], [600, 200]]
	(MapLevels.data_of(lib, MapLevels.FIRST_ID)["walls"] as Array).append(w)
	Library.save_doc(map_id, lib)
	await wait(1.0)
	await snap("5_map_updated_toast", 2)
	# ---- 6 End session dialog content (native dialogs are not in the screenshot)
	var box: Control = pv.call("end_session_content")
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 16.0, 12.0))
	panel.add_child(box)
	panel.custom_minimum_size.x = UI.s(480)
	panel.position = Vector2(UI.s(260), UI.s(160))
	panel.z_index = 50
	pv.add_child(panel)
	await snap("6_end_session_dialog")
	panel.queue_free()
	# ---- 7 estimated picture map: grid note
	var item := Library.create_item("image", "Höhle", {})
	item["meta"] = {"w": 2000, "h": 1400, "grid_px": 100.0, "grid_guess": true}
	Library.save_item(item)
	var s7 := Campaigns.create_scene(cid, str(session["id"]), I18n.t("Cave"))
	s7["map_id"] = str(item["id"])
	Campaigns.save_scene(s7)
	Play.start_scene(Campaigns.find_scene(str(s7["id"])))
	await frames(20)
	await snap("7_grid_note_estimated")
