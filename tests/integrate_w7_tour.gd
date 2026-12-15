extends Node
## Wave-7 integration screenshot tour (docs/reports/wave7-integrate.md). One part per run (shot.sh kills after 60 s):
##   INT_PART=editor|play|views INT_SIZE=max|min INT_OUT=/tmp/dmc-shots-w7-integrate/en/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w7-integrate/en/last.png 2 '{}' res://tests/integrate_w7_tour.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.
##  editor: Map tab (general incl. time of day, background, grid) · two-click calibration · TV + map sounds ·
##          levels (level bar + Levels fold) on a three-level map
##  play:   calendar widget + level picker + time of day · mixer map sounds · dice tray + public roll on the TV ·
##          session log · weather on the TV + calendar weather section · remote section · QR codes (dialog content)
##  views:  generators view · campaign calendar card · cleaned Notion note · sync target dialog (WebDAV) + panel

const M := {}
var OUT := "/tmp/dmc-shots-w7-integrate/"
var SIZE := "max"
var _overlay: Control


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func snap(name: String, wait_frames: int = 10) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("INT shot ", name, " ", img.get_size())


func snap_tv(name: String) -> void:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	if Play.window == null:
		print("INT shot TV: no window")
		return
	var img := Play.window.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("INT shot ", name, " ", img.get_size())


func find_script(node: Node, suffix: String) -> Node:
	if node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with(suffix):
		return node
	for c in node.get_children():
		var r := find_script(c, suffix)
		if r != null:
			return r
	return null


func find_class(node: Node, cls: String) -> Node:
	if node.get_script() != null and (node.get_script() as Script).get_global_name() == cls:
		return node
	for c in node.get_children():
		var r := find_class(c, cls)
		if r != null:
			return r
	return null


func scroll_into_view(c: Control) -> void:
	var p := c.get_parent()
	while p != null and not (p is ScrollContainer):
		p = p.get_parent()
	if p is ScrollContainer:
		var sc := p as ScrollContainer
		await frames(2)
		sc.scroll_vertical = int(c.global_position.y - sc.global_position.y + sc.scroll_vertical - UI.s(8))


## Mount a dialog's content over the window like UI.dialog shows it (native dialogs are not in screenshots).
func mount(content: Control, w: float, h: float) -> void:
	unmount()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 8), "")
	panel.custom_minimum_size = UI.sv(w, h)
	center.add_child(panel)
	get_tree().root.add_child(dim)
	_overlay = dim


func unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


func run() -> void:
	if not OS.get_environment("INT_OUT").is_empty():
		OUT = OS.get_environment("INT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("INT_SIZE").is_empty():
		SIZE = OS.get_environment("INT_SIZE")
	var part := OS.get_environment("INT_PART")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(10)
	await Library.wait_idle()
	MapTextures.synchronous = true
	match part:
		"editor":
			await _editor()
		"play":
			await _play()
		_:
			await _views()
	print("INT tour part %s done" % part)

# ================================================================ editor

func _levels_doc() -> Dictionary:
	var ls: Node = (load("res://tests/levels_shot.gd") as GDScript).new()
	var doc: Dictionary = ls.call("_map")
	ls.free()
	return doc


func _editor() -> void:
	var mp: Node = (load("res://tests/mapprops_shot.gd") as GDScript).new()
	add_child(mp)
	var pic: Dictionary = mp.call("_map_picture")
	var snd_ids: Array[String] = []
	for n: Array in [["Tavern crowd", "ambience"], ["Fireplace crackle", "ambience"], ["Floorboard creak", "sfx"]]:
		snd_ids.append(str(Library.create_item("sound", str(n[0]), {"category": str(n[1])})["id"]))
	App.navigate("map_editor", {})
	await frames(10)
	var ed: MapEditorView = find_class(get_tree().root, "MapEditorView")
	if ed == null:
		print("SCRIPT ERROR: no map editor")
		return
	var item := Library.create_item("map", "Tavern", {"doc": Model.map("Tavern", 3000, 2000)})
	ed.open_map(str(item["id"]))
	await frames(6)
	ed.show_map_properties()
	await frames(4)
	var p := ed.map_panel
	p.set_background(str(pic.get("id", "")))
	var sid := p.add_sound(snd_ids[0])
	p.add_sound(snd_ids[1])
	p.add_sound(snd_ids[2])
	p.set_sound(sid, "volume", 0.55)
	ed.edit_section("t", "environment", func() -> void: ed.doc["environment"]["daylight"] = true)
	await frames(4)
	p.reveal("general")
	ed.view.fit()
	await frames(20)
	await snap("editor_1_map_tab")
	ed.align_background()   # wave 11 (fiteditor, M11): "Align map …" replaced the grid calibration
	if ed.fit.question != null:
		ed.fit.confirm_question()
	p.reveal("background")
	ed.view.queue_redraw()
	await snap("editor_2_calibration", 20)
	ed.fit.cancel()
	ed.set_tool("select")
	for key: String in ["general", "background", "grid"]:
		var f: VBoxContainer = p._sections[key]
		if (f.get_meta("collapsible") as Collapsible).is_expanded():
			(f.get_meta("header") as Button).pressed.emit()
	await frames(30)
	await snap("editor_3_tv_sounds", 10)
	# three-level map: level bar + Levels fold, tower with the level below shown
	var doc := _levels_doc()
	var it2 := Library.create_item("map", str(doc["name"]), {"doc": doc})
	ed.open_map(str(it2["id"]))
	await frames(6)
	var tower := str(MapLevels.list(ed.doc)[2]["id"])
	ed.levels.switch_level(tower)
	ed.view.show_level_below = true
	ed.show_dock_tab("layers")
	await frames(4)
	ed.view.fit()
	await snap("editor_4_levels", 40)

# ================================================================ play

func _play() -> void:
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var cid := str(d["campaign"]["id"])
	var doc: Dictionary = Library.load_doc(str(d["map_id"])).duplicate(true)
	var m := Model.token("Party")
	m["kind"] = "marker"
	m["color"] = "#e0a84a"
	m["pos"] = [650, 650]
	doc["tokens"].append(m)
	doc["environment"]["daylight"] = true
	doc["environment"]["darkness"] = 0.0
	# real starter sounds (stable ids) as map sounds; tagged placeholders only feed the weather offer
	for n: Array in [[I18n.t("Rain##weather") + " (loop)", ["rain"]], ["Thunder", ["thunder", "storm"]]]:
		Library.create_item("sound", str(n[0]), {"category": "ambience", "tags": n[1]})
	doc["map_sounds"] = [Model.map_sound_entry("starter-snd-feuer")]
	MapLevels.migrate(doc)
	MapLevels.find(doc, MapLevels.FIRST_ID)["name"] = I18n.t("Ground floor")
	var cel := MapLevels.duplicate_level(doc, MapLevels.FIRST_ID, I18n.t("Cellar"))
	MapLevels.move(doc, str(cel["id"]), -1)
	cel["outdoor"] = false
	cel["elevation"] = -10.0
	var cd := MapLevels.data_of(doc, str(cel["id"]))
	cd["map_sounds"] = [Model.map_sound_entry("starter-snd-tropfen")]
	cd["environment"]["darkness"] = 0.7
	MapLevels.add_stair_pair(doc, MapLevels.FIRST_ID, Vector2(500, 500), str(cel["id"]), Vector2(500, 500), "trapdoor")
	Library.save_doc(str(d["map_id"]), doc)
	var session: Dictionary = d["session"]
	session["status"] = "running"
	Campaigns.save_session(session)
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 13 * 60 + 10)
	CampaignCalendar.set_weather(cid, "cloudy", 0.4)
	Play.start_scene(d["scenes"][0])
	await frames(20)
	var pv: Control = find_script(get_tree().root, "play/play_view.gd")
	if pv == null:
		print("SCRIPT ERROR: no play view")
		return
	Play.get_view().fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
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
	CampaignCalendar.short_rest(cid)
	DiceTray.roll("1d20+5", {"visibility": "gm", "open": false, "label": I18n.t("Stealth"), "who": "Goblin 1"})
	await snap("play_1_calendar_levels", 14)
	var dock: TabContainer = pv.get("_dock")
	# mixer: map sounds of the shown level
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "sound":
			dock.current_tab = i
	await frames(8)
	await frames(6)
	for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
		(sc as ScrollContainer).scroll_vertical = 100000
	await snap("play_2_mixer_map_sounds", 14)
	# dice tray + public roll on the TV
	DiceTray.roll("2d6+3", {"visibility": "public", "open": false, "label": I18n.t("Damage"), "who": "Goblin 1"})
	DiceTray.toggle()
	await wait(1.6)
	await snap("play_3_dice_tray", 4)
	await snap_tv("play_3b_tv_dice")
	DiceTray.toggle()
	if Play.window != null:
		Play.window.clear_dice()
	# session log
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "log":
			dock.current_tab = i
	await snap("play_4_session_log", 14)
	# storm: weather on the TV + calendar weather section of the TV tab
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + 19 * 60 + 40)
	CampaignCalendar.set_weather(cid, "storm", 0.85)
	await wait(1.0)
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "tv":
			dock.current_tab = i
	await frames(6)
	var weather_box: Control = null
	for l in dock.get_current_tab_control().find_children("*", "Label", true, false):
		if (l as Label).text == tr("CALENDAR WEATHER"):
			weather_box = l
	if weather_box != null:
		await scroll_into_view(weather_box)
	await snap("play_5_weather", 12)
	await snap_tv("play_5b_tv_storm")
	Play.sky.dismiss_offer()
	# remote section (bound to loopback for the screenshot) + the QR dialog content
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	await frames(10)
	for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
		(sc as ScrollContainer).scroll_vertical = 100000
	await snap("play_6_remote_section", 14)
	var qv := RemoteQrView.new()
	mount(qv, 760, 560)
	await snap("play_7_qr_codes", 14)
	unmount()
	Remote.stop()
	# levels in play: the GM switches to the cellar (indoors: own light, its map sound)
	PlayLevels.show(str(cel["id"]), true)
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "log":
			dock.current_tab = i
	await snap("play_8_cellar_level", 20)
	Play.close_player_window()

# ================================================================ views

func _views() -> void:
	# generators
	App.navigate("generators", {"tab": "npc"})
	await snap("views_1_generators", 20)
	App.navigate("generators", {"tab": "treasure"})
	await snap("views_1b_treasure", 20)
	# campaign calendar card
	var c := Campaigns.create_campaign("The Sunken Crown")
	var cid := str(c["id"])
	Campaigns.create_session(cid, "Session 1")
	CampaignCalendar.get_state(cid)
	var def := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(def, 1000, 3, 14, 19, 40))
	CampaignCalendar.set_option(cid, "weather_seed", 4242)
	var ev := CampaignCalendar.new_event(CampaignCalendar.now(cid) + 1440 * 2, "Market day in Eastford")
	CampaignCalendar.add_event(cid, ev)
	CampaignCalendar.set_weather(cid, "rain", 0.7)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var cal := find_class(get_tree().root, "CalendarPanel") as Control
	if cal != null:
		await scroll_into_view(cal)
	await snap("views_2_calendar_card", 14)
	# Notion note with HTML tags → "Clean up formatting"
	var damaged: Dictionary = Notes.create_note("", "Unbenannt", {"body": "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd\n\nAus Notion: <i>kursiv</i>, <u>unterstrichen</u>, <mark>markiert</mark>, <s>gestrichen</s>, <code>W20 + 5</code><br>neue Zeile"})
	await frames(6)
	NotesOps.clean_formatting([damaged["id"]])
	await frames(6)
	App.navigate("notes", {"note_id": damaged["id"]})
	await snap("views_3_cleaned_notion_note", 20)
	# sync targets: picker and WebDAV form (dialog content mounted over the window)
	var w := SyncTargetDialog.new()
	mount(w, 660, 0)
	w.call("_start", "")
	await snap("views_4_sync_targets", 12)
	w = SyncTargetDialog.new()
	mount(w, 660, 0)
	w.call("_start", "webdav")
	((w.get("_fields") as Dictionary)["url"] as LineEdit).text = "https://cloud.example.com/remote.php/dav/files/gm/Table Imp"
	((w.get("_fields") as Dictionary)["user"] as LineEdit).text = "gm"
	w.call("_validate")
	await snap("views_5_sync_webdav", 12)
	unmount()
