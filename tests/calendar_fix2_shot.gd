extends Node
## Visual driver for calendar-fix round 2 (ARCHITECTURE §6b), minimum window 1100x680:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-calendar-fix2/en_ tools/shot.sh campaigns /tmp/dmc-shots-w7-calendar-fix2/en_last.png 5 '{}' res://tests/calendar_fix2_shot.gd
## Shots: a = grid + day details after fog set at 15:55 (forecast: earlier blocks keep their weather, the current block
##        shows the fog), b = weather fold after the GM front evolved (picker = live weather), c = setup with the
##        month-removal confirmation text (shown inline: native dialogs are not in screenshots), d = after removing March.
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w7-calendar-fix2/"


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
	var c := Campaigns.create_campaign("Fix2 shots")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_option(cid, "weather_seed", 4242)
	var g := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 3, 15, 15, 55), "set", true)
	CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 3, 20, 12, 0), "Market day"))
	CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 4, 2, 12, 0), "Council"))
	CampaignCalendar.set_weather(cid, "fog", 0.8)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var found := get_tree().root.find_children("*", "CalendarPanel", true, false)
	if found.is_empty():
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	var panel := found[0] as CalendarPanel
	await scroll_into_view(panel._grid)
	await snap("a_forecast_after_fog")
	var folds := panel.get_children().filter(func(x: Node) -> bool: return x is VBoxContainer and x.has_meta("collapsible"))
	(folds[0].get_meta("header") as Button).pressed.emit()
	for i in 40:
		var ov := CampaignCalendar.active_weather_override(cid)
		if ov.is_empty() or not bool(ov["forced"]):
			break
		CampaignCalendar.advance(cid, 240)
	await frames(20)
	await scroll_into_view(folds[0])
	await snap("b_weather_pick")
	(folds[0].get_meta("header") as Button).pressed.emit()
	(folds[1].get_meta("header") as Button).pressed.emit()
	await frames(20)
	# the confirmation text of "Remove month" for March (inline, the real one is a native dialog)
	var conf := UI.label(panel.remove_month_text(2))
	conf.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	conf.add_theme_color_override("font_color", AppTheme.ACCENT)
	panel._setup_box.add_child(conf)
	panel._setup_box.move_child(conf, 2)
	await frames(6)
	await scroll_into_view(conf)
	await snap("c_remove_confirm")
	panel._remove_month(2)
	await frames(10)
	await scroll_into_view(panel)
	await snap("d_after_remove")
