extends Node
## Visual driver for the wave-7 play integration (KEY playint). Saves several PNGs per run:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-playint/en/ DMC_SHOT_SET=min \
##     tools/shot.sh play /tmp/dmc-shots-w7-playint/en/last.png 4 '{}' res://tests/playint_shot.gd
## DMC_SHOT_SET: max = 1470×891, min = minimum window 1100×680.
## Shots: play view (calendar widget, time of day), session log tab, generators tab, weather offer bar,
## player display (TV) with a public dice roll and with the calendar weather (rain / storm).

var OUT := "/tmp/dmc-shots-w7-playint/"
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


func snap_tv(name: String) -> void:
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
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "min"
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	if which == "min":
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.size = Vector2i(UI.s(1470), UI.s(891))
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var cid := str(d["campaign"]["id"])
	var doc: Dictionary = Library.load_doc(str(d["map_id"])).duplicate(true)
	var m := Model.token("Party")
	m["kind"] = "marker"
	m["color"] = "#e0a84a"
	m["pos"] = [650, 650]
	doc["tokens"].append(m)
	doc["environment"]["daylight"] = true     # an "outdoor" map: time of day + weather
	doc["environment"]["darkness"] = 0.0
	Library.save_doc(str(d["map_id"]), doc)
	# a matching sound for the weather offer
	Library.create_item("sound", I18n.t("Rain##weather") + " (loop)", {"category": "ambience", "tags": ["rain"]})
	Library.create_item("sound", "Thunder", {"category": "ambience", "tags": ["thunder", "storm"]})
	var session: Dictionary = d["session"]
	session["status"] = "running"
	Campaigns.save_session(session)
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 13 * 60 + 10)
	CampaignCalendar.set_weather(cid, "cloudy", 0.4)
	Play.start_scene(d["scenes"][0])
	await frames(20)
	pv = find_view(get_tree().root)
	if pv == null:
		print("DRIVER FAIL: no play view")
		return
	var view: MapView = Play.get_view()
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
	# some events for the log: door, combat, a roll
	for w in Play.active_map()["walls"]:
		if int(w.get("door", 0)) == Model.DOOR_DOOR:
			Play.toggle_door(str(w["id"]))
			break
	Play.add_party_to_initiative(true)
	var e := Model.encounter_entry("Goblin")
	e["count"] = 2
	e["hp"] = 7
	Play.spawn_encounter([e], Vector2(1300, 600), true, false)
	Play.initiative.next_turn()
	var gob := {}
	for c in Play.initiative.combatants:
		if str(c["kind"]) == "monster":
			gob = c
			break
	if not gob.is_empty():
		Play.initiative.damage(str(gob["id"]), 9)
	DiceTray.roll("1d20+5", {"visibility": "gm", "open": false, "label": I18n.t("Stealth"), "who": "Goblin 1"})
	await snap(which + "_1_play_calendar")
	await snap_tv(which + "_1b_tv_day")
	# session log tab
	var dock: TabContainer = pv.get("_dock")
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "log":
			dock.current_tab = i
	await snap(which + "_2_session_log", 14)
	# generators tab with an NPC
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "gen":
			dock.current_tab = i
	await frames(4)
	var q: Variant = pv.find_children("*", "GenQuickPopup", true, false)
	if q is Array and not (q as Array).is_empty():
		((q as Array)[0] as GenQuickPopup).generate("npc")
	await snap(which + "_3_generators", 10)
	# a public roll → the player display
	DiceTray.roll("2d6+3", {"visibility": "public", "open": false, "label": I18n.t("Damage"), "who": "Goblin 1"})
	await wait(1.6)
	await snap(which + "_4_dice_gm", 2)
	await snap_tv(which + "_5_tv_dice")
	if Play.window != null:
		Play.window.clear_dice()
	# the weather turns: storm on the TV + the offer of matching sounds above the map
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 19 * 60 + 40)
	CampaignCalendar.set_weather(cid, "storm", 0.85)
	await wait(1.0)
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "tv":
			dock.current_tab = i
	await frames(4)
	for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
		(sc as ScrollContainer).scroll_vertical = 100000
	await snap(which + "_6_weather_offer", 12)
	await snap_tv(which + "_7_tv_storm")
	CampaignCalendar.set_weather(cid, "snow", 0.7)
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 23 * 60)
	await wait(1.0)
	await snap_tv(which + "_8_tv_snow_night")
	await snap(which + "_9_night", 6)
