extends Node
## Visual driver for wave 8 calgap (ARCHITECTURE §6b), minimum window 1100x680:
##   DMC_SHOT_SET=a DMC_SHOT_OUT=/tmp/dmc-shots-w8-calgap/en_ tools/shot.sh campaigns /tmp/dmc-shots-w8-calgap/en_last.png 5 '{}' res://tests/calgap_shot.gd
## Sets: a = now row + month grid with two moons + day details (sun), b = "Sun & daylight" at 70° N (midnight sun),
##       c = table per month (filled, polar night in December), d = weather hold "until I change it" + badge,
##       e = month-removal confirmation text (inline; native dialogs are not in screenshots) + widget tooltip text.
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w8-calgap/"
var SET: String = OS.get_environment("DMC_SHOT_SET") if OS.has_environment("DMC_SHOT_SET") else "a"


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


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Sun shots")
	var cid := str(c["id"])
	CampaignCalendar.get_state(cid)
	CampaignCalendar.set_option(cid, "weather_seed", 777)
	var g := CampaignCalendar.defn(cid).duplicate(true)
	g["moons"] = [CalendarDef.moon("Selene", 29.530588, 0.0), CalendarDef.moon("Vex", 11.0, 3.0)]
	CampaignCalendar.set_definition(cid, g)
	g = CampaignCalendar.defn(cid)
	CampaignCalendar.set_now(cid, CalendarDef.to_minute(g, 1000, 6, 21, 21, 40), "set", true)
	CampaignCalendar.add_event(cid, CampaignCalendar.new_event(CalendarDef.to_minute(g, 1000, 6, 24, 12, 0), "Midsummer fair"))
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(12)
	var found := get_tree().root.find_children("*", "CalendarPanel", true, false)
	if found.is_empty():
		print("SCRIPT ERROR: no CalendarPanel found")
		return
	var panel := found[0] as CalendarPanel
	match SET:
		"a":
			await scroll_into_view(panel)
			await snap("a_now_grid")
			await scroll_into_view(panel._day_box)
			await snap("a2_day_details")
		"b":
			CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 70.0})
			var f := await fold_open(panel, 1)
			await scroll_into_view(panel)
			await snap("b_now_midnight_sun")
			await scroll_into_view(f)
			await snap("b2_sun_latitude")
		"c":
			CampaignCalendar.set_sun(cid, {"mode": "table"})
			panel.apply_sun({"table": CalendarSun.table_from_latitude(CampaignCalendar.defn(cid), CampaignCalendar.sun_settings(cid), "temperate", 1000)})
			await frames(4)
			var rows: Array = (CampaignCalendar.sun_settings(cid)["table"] as Array).duplicate(true)
			rows[11] = {"sunrise": 360, "sunset": 1080, "polar": "night"}
			panel.apply_sun({"table": rows})
			var f := await fold_open(panel, 1)
			await scroll_into_view(f)
			await snap("c_sun_table")
			await scroll_into_view(panel._sun_preview)
			await snap("c2_sun_table_end")
		"d":
			var f := await fold_open(panel, 0)
			UI.option_select(panel._hold_pick, -1)
			CampaignCalendar.set_weather(cid, "storm", 0.8, -1)
			CampaignCalendar.advance(cid, 3 * 1440)
			await frames(10)
			await scroll_into_view(f)
			await snap("d_weather_hold")
		"e":
			var f := await fold_open(panel, 2)
			var conf := UI.label(panel.remove_month_text(5))
			conf.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			conf.add_theme_color_override("font_color", AppTheme.ACCENT)
			panel._setup_box.add_child(conf)
			panel._setup_box.move_child(conf, 2)
			panel._edit_def(func(d: Dictionary) -> void: d["era"] = "AE")
			# the widget's tooltip text, shown inline (tooltips are popups)
			var w := CalendarWidget.new()
			var tip := UI.label(CalendarWidget.tooltip_text_for(cid))
			tip.add_theme_color_override("font_color", AppTheme.INFO)
			var box := UI.vbox([w, tip], 4)
			panel._setup_box.add_child(box)
			panel._setup_box.move_child(box, 3)
			w.set_campaign(cid)
			await frames(6)
			await scroll_into_view(f)
			await snap("e_setup_custom_remove_widget")
