extends Node
## Visual driver for wave 8 calgap-fix (ARCHITECTURE §6b), minimum window 1100x680:
##   DMC_SHOT_SET=f DMC_SHOT_OUT=/tmp/dmc-shots-w8-calgap-fix/en_ tools/shot.sh campaigns /tmp/dmc-shots-w8-calgap-fix/en_last.png 5 '{}' res://tests/calgap_fix_shot.gd
## Sets: f = table per month at 70° filled from the latitude (polar months with their twilight) + now row in polar night,
##       g = damaged calendar.json: note on the campaign page, then "started anew" note + widget warning tooltip,
##       h = Play: two-level map in the rain — widget with the TV icon outdoors; manual mode in the cellar → offer
##           "Rain – not heard on this level" with "Stop old weather sounds".
##       a = R2-1: arctic campaign, climate mode → "Table per month" keeps 68° and the midnight sun,
##       k = R2-3: 30-day week wraps into two rows (4 months × 90 days).
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w8-calgap-fix/"
var SET: String = OS.get_environment("DMC_SHOT_SET") if OS.has_environment("DMC_SHOT_SET") else "f"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func scroll_into_view(c: Control) -> void:
	var p := c.get_parent()
	while p != null and not (p is ScrollContainer and (p as ScrollContainer).vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED):
		p = p.get_parent()
	if p is ScrollContainer:
		var sc := p as ScrollContainer
		await frames(2)
		sc.scroll_vertical = int(c.global_position.y - sc.global_position.y + sc.scroll_vertical - UI.s(8))


func fold_open(panel: CalendarPanel, i: int) -> VBoxContainer:
	var folds := panel.get_children().filter(func(x: Node) -> bool: return x is VBoxContainer and x.has_meta("collapsible"))
	var f: VBoxContainer = folds[i]
	(f.get_meta("header") as Button).pressed.emit()
	await frames(24)
	return f


func _panel() -> CalendarPanel:
	var found := get_tree().root.find_children("*", "CalendarPanel", true, false)
	return found[0] as CalendarPanel if not found.is_empty() else null


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	match SET:
		"f":
			await _set_f()
		"g":
			await _set_g()
		"h":
			await _set_h()
		"a":
			await _set_a()
		"k":
			await _set_k()


## R2-1: arctic campaign on 21 June 00:30 — climate mode, then "Table per month": the latitude field shows 68°, the
## now row keeps the midnight sun.
func _set_a() -> void:
	var c := Campaigns.create_campaign("Arctic switch")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_option(cid, "climate", "arctic")
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 6, 21, 0, 30), "set", true)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var panel := _panel()
	if panel == null:
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	var f := await fold_open(panel, 1)
	await scroll_into_view(panel)
	await snap("a1_climate_mode")
	panel.apply_sun({"mode": "table"})
	await frames(6)
	await scroll_into_view(panel)
	await snap("a2_table_keeps_68")
	await scroll_into_view(f)
	await snap("a3_table_fields_68")


## R2-3: 4 months × 90 days with a 30-day week — the week wraps into two rows, nothing scrolls sideways.
func _set_k() -> void:
	var c := Campaigns.create_campaign("Long week")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	var d := CampaignCalendar.defn(cid).duplicate(true)
	var months: Array = []
	for i in 4:
		months.append(CalendarDef.month("Month %d" % (i + 1), 90, 0, ["spring", "summer", "autumn", "winter"][i]))
	d["months"] = months
	var wd: Array = []
	for i in 30:
		wd.append("D%d" % (i + 1))
	d["weekdays"] = wd
	CampaignCalendar.set_definition(cid, d)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var panel := _panel()
	if panel == null:
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	await scroll_into_view(panel._wrap_hint)
	await snap("k1_long_week_grid")
	await scroll_into_view(panel._grid)
	var sc: ScrollContainer = panel._grid_scroll
	print("K grid scroll h-bar visible: ", sc.get_h_scroll_bar().visible, " grid min ", panel._grid.get_combined_minimum_size().x, " scroll w ", sc.size.x)
	await snap("k2_long_week_grid_lower")


func _set_f() -> void:
	var c := Campaigns.create_campaign("Polar table")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_option(cid, "weather_enabled", false)
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 12, 21, 12, 0), "set", true)
	CampaignCalendar.set_sun(cid, {"mode": "table", "latitude": 70.0})
	CampaignCalendar.set_sun(cid, {"table": CalendarSun.table_from_latitude(g, CampaignCalendar.sun_settings(cid), "temperate", 1000)})
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var panel := _panel()
	if panel == null:
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	await scroll_into_view(panel)
	await snap("f_now_polar_twilight")
	var f := await fold_open(panel, 1)
	await scroll_into_view(f)
	await snap("f2_table_polar")
	await scroll_into_view(panel._sun_preview)
	await snap("f3_table_end")


func _set_g() -> void:
	var c := Campaigns.create_campaign("Damaged file")
	var cid := str(c["id"])
	var fa := FileAccess.open(CampaignCalendar.path(cid), FileAccess.WRITE)
	fa.store_string("{ \"now\": 1234, oops")
	fa.close()
	CampaignCalendar.reload_from_disk()
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var panel := _panel()
	if panel == null:
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	# the widget with its warning icon + tooltip text inline (tooltips are popups)
	var w := CalendarWidget.new()
	var tip := UI.label(CalendarWidget.tooltip_text_for(cid))
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.add_theme_color_override("font_color", AppTheme.INFO)
	var box := UI.vbox([w, tip], 4)
	panel.add_child(box)
	panel.move_child(box, 1)
	w.set_campaign(cid)
	await scroll_into_view(panel)
	await snap("g_damaged_note")
	box.queue_free()
	CampaignCalendar.advance(cid, 60)
	await frames(6)
	await scroll_into_view(panel)
	await snap("g2_started_anew")


func _set_h() -> void:
	var rain := Library.create_item("sound", "Rain on the roof", {"category": "ambience", "tags": ["rain"]})
	var doc := Model.map("Farmstead", 1400, 900)
	doc["environment"]["daylight"] = true
	MapLevels.migrate(doc)
	MapLevels.add(doc, "Cellar", {"outdoor": false})
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	var cellar := str((doc["levels"] as Array)[1]["id"])
	var c := Campaigns.create_campaign("Rainy farm")
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "Session 1")
	s["status"] = "running"
	Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "Farmstead", {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Farmstead")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 4, 12, 14, 0), "set", true)
	CampaignCalendar.set_weather(cid, "rain", 0.8, -1)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	Play.start_scene(sc)
	await frames(6)
	Play.sky.add_sound(str(rain["id"]))
	Play.sky.dismiss_offer()
	App.navigate("play", {})
	await frames(20)
	await snap("h_play_outdoor_tv")
	PlayLevels.show(cellar)
	await frames(10)
	await snap("h2_play_cellar_offer")
	# the widget tooltip in the cellar, inline
	print("TOOLTIP ", CalendarWidget.tooltip_text_for(cid).replace("\n", " | "))
	Play.stop()
	await frames(4)
