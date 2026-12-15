extends Node
## Visual driver for the calendar-fix run (ARCHITECTURE §6b), minimum window 1100x680:
##   DMC_WD=20 DMC_SHOT_OUT=/tmp/dmc-shots-w7-calendar-fix/en20_ tools/shot.sh campaigns /tmp/dmc-shots-w7-calendar-fix/last.png 5 '{}' res://tests/calendar_fix_shot.gd
## Shots: a = calendar card (now row + month grid with DMC_WD weekdays), a2 = grid + day details,
##        b = weather fold with a GM override that has evolved ("Back to generated"), c = setup summary after an edit.
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w7-calendar-fix/"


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


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Fix shots")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	var def := CampaignCalendar.defn(cid).duplicate(true)
	var nwd := int(OS.get_environment("DMC_WD")) if OS.has_environment("DMC_WD") else 7
	if nwd != 7:
		var wd: Array = []
		for i in nwd:
			wd.append("Weekday %d" % (i + 1))
		def["weekdays"] = wd
		def["months"][0]["name"] = "Month of the very long name"
		def["months"][0]["days"] = 40
		def["template"] = "custom"
		CampaignCalendar.set_definition(cid, def)
	CampaignCalendar.set_option(cid, "weather_seed", 4242)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(CampaignCalendar.defn(cid), 1000, 1, 14, 9, 40), "set", true)
	var s1 := Campaigns.create_session(cid, "Session 1")
	CampaignCalendar.mark_session(cid, str(s1["id"]), "start")
	var ev := CampaignCalendar.new_event(CampaignCalendar.now(cid) + 1440 * 2, "Market day")
	CampaignCalendar.add_event(cid, ev)
	CampaignCalendar.set_weather(cid, "storm", 0.9)
	CampaignCalendar.advance(cid, 6 * 60)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var found := get_tree().root.find_children("*", "CalendarPanel", true, false)
	if found.is_empty():
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	var panel := found[0] as CalendarPanel
	await scroll_into_view(panel)
	await snap("a_cal_wd%d" % nwd)
	await scroll_into_view(panel._grid)
	await snap("a2_grid_wd%d" % nwd)
	var folds := panel.get_children().filter(func(x: Node) -> bool: return x is VBoxContainer and x.has_meta("collapsible"))
	(folds[0].get_meta("header") as Button).pressed.emit()
	await frames(20)
	await scroll_into_view(folds[0])
	await snap("b_weather")
	# advance until the GM front has evolved (badge "Evolved from your setting", "Back to generated" still offered)
	for i in 40:
		var ov := CampaignCalendar.active_weather_override(cid)
		if ov.is_empty() or not bool(ov["forced"]):
			break
		CampaignCalendar.advance(cid, 240)
	if not CampaignCalendar.active_weather_override(cid).is_empty():
		await frames(4)
		await scroll_into_view(folds[0])
		await snap("b2_weather_evolved")
	(folds[0].get_meta("header") as Button).pressed.emit()
	(folds[1].get_meta("header") as Button).pressed.emit()
	await frames(20)
	panel._edit_def(func(d: Dictionary) -> void: d["months"][1]["days"] = 50)
	panel._flush_def()
	await frames(6)
	await scroll_into_view(folds[1])
	await snap("c_setup")
