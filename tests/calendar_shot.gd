extends Node
## Visual driver for the calendar (ARCHITECTURE §6b). One windowed run saves several PNGs:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-calendar/en_ tools/shot.sh campaigns /tmp/dmc-shots-w7-calendar/last.png 10 '{}' res://tests/calendar_shot.gd
## Shots: a = campaign page scrolled to the calendar card (min window), b = weather section + preview,
##        c = calendar setup (festival template), d = Play-style top bar with CalendarWidget + WeatherFx over a map.
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w7-calendar/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func _find(node: Node, cls: String) -> Node:
	var found := node.find_children("*", cls, true, false)
	return found[0] if not found.is_empty() else null


func scroll_into_view(c: Control) -> void:
	var p := c.get_parent()
	while p != null and not (p is ScrollContainer):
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
	var c := Campaigns.create_campaign("The Sunken Crown")
	var cid := str(c["id"])
	var s1 := Campaigns.create_session(cid, "Session 1")
	CampaignCalendar.get_state(cid)
	var def := CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(def, 1000, 3, 14, 19, 40))
	CampaignCalendar.set_option(cid, "weather_seed", 4242)
	var t := CampaignCalendar.now(cid)
	var ev := CampaignCalendar.new_event(t + 1440 * 2, "Market day in Eastford")
	ev["note"] = "The smuggler waits behind the fish stalls."
	CampaignCalendar.add_event(cid, ev)
	var ev2 := CampaignCalendar.new_event(t + 90, "Ritual at the old mill")
	ev2["all_day"] = false
	CampaignCalendar.add_event(cid, ev2)
	var ev3 := CampaignCalendar.new_event(CalendarDef.to_minute(def, 1000, 3, 21, 0, 0), "Spring festival")
	ev3["repeat"] = "yearly"
	CampaignCalendar.add_event(cid, ev3)
	CampaignCalendar.mark_session(cid, str(s1["id"]), "start", t - 120)
	CampaignCalendar.set_weather(cid, "rain", 0.7)
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var panel := _find(get_tree().root, "CalendarPanel") as CalendarPanel
	if panel == null:
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	var which := OS.get_environment("DMC_SHOT_SET")
	var folds := panel.get_children().filter(func(x: Node) -> bool: return x is VBoxContainer and x.has_meta("collapsible"))
	if which != "c":
		await scroll_into_view(panel)
		await snap("a_calendar")
		# day details further down
		var day_box: Control = panel._day_box
		await scroll_into_view(day_box)
		await snap("a2_day")
	if which != "c" and folds.size() >= 2:
		(folds[0].get_meta("header") as Button).pressed.emit()
		await frames(20)
		var prev: CheckButton = null
		for b in folds[0].find_children("*", "CheckButton", true, false):
			if (b as CheckButton).text == tr("Preview TV effect"):
				prev = b
		if prev != null:
			prev.button_pressed = true
		await frames(20)
		await scroll_into_view(folds[0])
		await snap("b_weather", 20)
		return
	if folds.size() >= 2:
		# calendar setup with the festival template
		CampaignCalendar.set_definition(cid, CalendarDef.template("festival"))
		panel._fill_setup()
		(folds[1].get_meta("header") as Button).pressed.emit()
		await frames(20)
		await scroll_into_view(folds[1])
		await snap("c_setup")
		await scroll_into_view(panel)
		await snap("c2_festival_month")
	# Play-style top bar: CalendarWidget + WeatherFx over a map-coloured area
	CampaignCalendar.set_definition(cid, CalendarDef.template("gregorian"))
	CampaignCalendar.set_weather(cid, "storm", 1.0)
	var overlay := Control.new()
	get_tree().root.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color("#46553c")
	overlay.add_child(UI.full_rect(bg))
	var fx := WeatherFx.new()
	overlay.add_child(UI.full_rect(fx))
	fx.follow(cid)
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 0, 10, 6))
	var w := CalendarWidget.new()
	bar.add_child(UI.hbox([UI.button(tr("Back"), "arrow-left", Callable(), "Flat"), UI.spacer(), w], 8))
	overlay.add_child(bar)
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	w.set_campaign(cid)
	await snap("d_widget_storm", 30)
	CampaignCalendar.set_now(cid, CampaignCalendar.now(cid) + 6 * 60)
	CampaignCalendar.set_weather(cid, "snow", 0.9)
	await snap("d2_widget_snow_night", 30)
	overlay.queue_free()
	await frames(4)
