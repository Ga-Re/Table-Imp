extends Node
## Wave-8 integration screenshot tour (docs/reports/wave8-integrate.md). One part per run (shot.sh kills after 60 s):
##   INT_PART=editor|play|views INT_SIZE=max|min INT_OUT=/tmp/dmc-shots-w8-integrate/en/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w8-integrate/en/last.png 2 '{}' res://tests/integrate_w8_tour.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.
##  editor: Map tab with a 70 px picture "from the file" rotated by 30° (the lead's "0.0 px" field, grid crossing,
##          rotation field) · grid section with the hex button on a recognised hex picture
##  play:   GM peek with the "TV: <level>" chip + the TV picture · saving-throw card · blackout + public roll on the TV ·
##          TV tab (GM weather + remote "phones without the player display") · end-session dialog · grid note
##  views:  notes editor with the linked-NPC banner · character sheet with death saves / save proficiencies /
##          exhaustion · people NPCs tab · calendar "Sun & daylight" · journal HP settings · map-from-picture toast

const M := {}
const Pics := preload("res://tests/mapgap_detect_test.gd")
var OUT := "/tmp/dmc-shots-w8-integrate/"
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

func _editor() -> void:
	var helper: Node = (load("res://tests/mapgap_shot.gd") as GDScript).new()
	add_child(helper)
	App.navigate("map_editor", {})
	await frames(10)
	var ed: MapEditorView = find_class(get_tree().root, "MapEditorView")
	if ed == null:
		print("SCRIPT ERROR: no map editor")
		return
	var item := Library.create_item("map", "Crypt", {"doc": Model.map("Crypt", 3200, 2400)})
	ed.open_map(str(item["id"]))
	await frames(6)
	ed.show_map_properties()
	await frames(4)
	var p := ed.map_panel
	# the lead's case: a 70 px picture "from the file" — the field shows "70 px · from the file", never 0.0
	var pic: Dictionary = helper.call("_picture", "Crypt 20x14", 1400, 980, 70.0, Vector2.ZERO, "crypt_20x14.png")
	p.set_background(str(pic.get("id", "")))
	p.set_bg("offset", [0.0, 0.0])
	p.set_bg("rotation", 30.0)
	ed.doc["grid"]["px"] = 70.0
	ed.view.update_grid()
	await frames(4)
	ed.view.fit()
	p.reveal("background")
	await snap("editor_1_ppc_rotation", 30)
	# hex picture recognised → "Use hex grid" in the grid section
	var hp: Dictionary = helper.call("_hex_picture", 1600, 1100, 90.0)
	var hid := str(hp.get("id", ""))
	Library.request_grid_detection(hid)
	for i in 300:
		if not Library.is_detecting_grid(hid) and not Library.needs_grid_detection(hid):
			break
		await get_tree().process_frame
	var it2 := Library.create_item("map", "Overland", {"doc": Model.map("Overland", 1600, 1100)})
	ed.open_map(str(it2["id"]))
	await frames(6)
	ed.show_map_properties()
	p = ed.map_panel
	p.set_background(hid)
	await frames(6)
	ed.view.fit()
	p.reveal("grid")
	await snap("editor_2_hex_offer", 30)

# ================================================================ play

func _play() -> void:
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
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
	var pv: Control = find_script(get_tree().root, "play/play_view.gd")
	if pv == null:
		print("SCRIPT ERROR: no play view")
		return
	var view: MapView = Play.get_view()
	Play.place_party(Vector2(540, 1000))
	await frames(4)
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
	Play.set_tv_mode("fit")
	# 1 GM peek: the TV keeps the party's level live
	PlayLevels.show(str(cellar["id"]))
	await frames(10)
	view.fit(false)
	await snap("play_1_peek_chip")
	await snap_tv("play_1b_tv_party_level")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(6)
	# 2 saving throws with real bonuses
	var pcs := PackedStringArray()
	for t in Play.tokens():
		if str((t as Dictionary).get("kind", "")) == "pc":
			pcs.append(str(t["id"]))
	Play.save_target_source = func() -> PackedStringArray: return pcs
	PlaySaves.handle_meta(DiceText.meta_for({"k": "save", "dc": 15, "ab": "dex", "l": I18n.t("Fire breath"), "w": "Drache", "d": ["8d6"], "h": true}))
	await snap("play_2_save_card")
	pv.call("_hide_save_card")
	Play.save_target_source = Callable()
	# 3 blackout over a public roll
	Play.set_blackout(true)
	await frames(4)
	DiceTray.roll("1d20+5", {"visibility": "public", "open": false, "label": I18n.t("Attack"), "who": "Thalia"})
	await frames(20)
	await snap_tv("play_3_tv_blackout_with_roll")
	Play.set_blackout(false)
	await frames(10)
	# 4 TV tab: GM weather + remote section with "phones without the player display"
	Play.sky.set_weather_gm(true)
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	Remote.set_phones_without_tv(true)
	var dock: TabContainer = pv.get("_dock")
	for i in dock.get_tab_count():
		if str(dock.get_tab_control(i).name) == "tv":
			dock.current_tab = i
	await frames(10)
	var no_tv: Control = null
	for l in dock.get_current_tab_control().find_children("*", "Button", true, false):
		if (l as Button).text == tr("Phones also without the player display"):
			no_tv = l
	if no_tv != null:
		await scroll_into_view(no_tv)
	await snap("play_4_tv_tab_remote", 20)
	Remote.set_phones_without_tv(false)
	Remote.stop()
	Play.sky.set_weather_gm(false)
	# 5 end-session dialog content
	var box: Control = pv.call("end_session_content")
	mount(box, 480, 0)
	await snap("play_5_end_session")
	unmount()
	# 6 estimated picture map: grid note
	var item := Library.create_item("image", "Cave", {})
	item["meta"] = {"w": 2000, "h": 1400, "grid_px": 100.0, "grid_guess": true}
	Library.save_item(item)
	var s7 := Campaigns.create_scene(cid, str(session["id"]), I18n.t("Cave"))
	s7["map_id"] = str(item["id"])
	Campaigns.save_scene(s7)
	Play.start_scene(Campaigns.find_scene(str(s7["id"])))
	await frames(20)
	await snap("play_6_grid_note")
	Play.close_player_window()

# ================================================================ views

func _views() -> void:
	var de := I18n.language == "de"
	var c := Campaigns.create_campaign("Die Glocken von Aschenfurt" if de else "The Bells of Ashford")  # i18n-ok
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "Session 1")
	# 1 notes: a scene note that belongs to an NPC entity → banner "Open NPC"
	var npc := NpcStore.create_from_result(GenEngine.npc({"species": "dwarf", "gender": "f", "occupation_tag": "tavern"}, 4711), cid)
	var note := NpcStore.create_note(str(npc["id"]), {"campaign": cid})
	App.navigate("notes", {"note_id": str(note.get("id", ""))})
	await snap("views_1_note_npc_banner", 24)
	# 2 character sheet at 0 HP: death saves (+ save proficiencies / exhaustion above)
	var ch := Model.character("Thalia")
	ch["class_name"] = "Rogue"
	ch["level"] = 3
	ch["hp"] = 0
	ch["hp_max"] = 24
	ch["conditions"] = ["Exhaustion 2"]
	ch["death_saves"] = {"success": 1, "fail": 2}
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	App.navigate("people", {"character_id": str(ch["id"])})
	await frames(16)
	var sheet := find_script(get_tree().root, "people/character_sheet.gd")
	if sheet != null:
		var box: Control = sheet.get("_death_box")
		if box != null:
			await frames(4)
			(sheet as ScrollContainer).scroll_vertical = maxi(0, int(box.global_position.y - (sheet as Control).global_position.y + (sheet as ScrollContainer).scroll_vertical - UI.s(260)))
	await snap("views_2_sheet_death_saves", 16)
	# 3 people → NPCs
	App.navigate("people", {"npc_id": str(npc["id"])})
	await snap("views_3_npcs", 16)
	# 4 calendar card: "Sun & daylight"
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 52.0})
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var cal := find_class(get_tree().root, "CalendarPanel") as Control
	if cal != null:
		var folds := cal.get_children().filter(func(x: Node) -> bool: return x is VBoxContainer and x.has_meta("collapsible"))
		if folds.size() > 1:
			((folds[1] as Node).get_meta("header") as Button).pressed.emit()
			await frames(24)
			await scroll_into_view(folds[1])
	await snap("views_4_calendar_sun", 16)
	# 5 journal: HP events settings (dialog content) + the map-from-picture toast
	var hp := JournalHpSettings.new()
	if hp.has_method("setup"):
		hp.call("setup", cid)
	mount(hp, 560, 0)
	var est := Library.create_item("image", "Cave estimate", {"category": "map_image", "meta": {"w": 2000, "h": 1400, "grid_px": 83.0, "grid_source": "estimated", "grid_guess": true}})
	CampaignOps.create_map_from_asset(est)
	App.toast(tr("Map “%s” created from the image. Set up grid and walls in the map editor.") % "Cave estimate" + " " + tr("The cell size is only estimated, so the grid stays hidden until you calibrate it."), "success")
	await snap("views_5_hp_settings_toast", 16)
	unmount()
