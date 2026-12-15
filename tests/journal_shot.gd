extends Node
## Visual driver for the session log (journal/). Run with the campaigns view:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-journal/en- tools/shot.sh campaigns /tmp/dmc-shots-w7-journal/en-x.png 10 '{}' res://tests/journal_shot.gd
## Saves: 1 live session detail (log card), 2 finished session (summary editor), 3 panel in a
## 340 px dock (Play tab size) with "Previously on …", 4 summary editor dialog content.
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w7-journal/"

var view: CampaignView


func _find_view(node: Node) -> CampaignView:
	if node is CampaignView:
		return node
	for c in node.get_children():
		var v := _find_view(c)
		if v != null:
			return v
	return null


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func _stamp(e: Dictionary, hhmm: String, game: String = "") -> void:
	if e.is_empty():
		return
	e["time"] = "2026-12-04T%s:00" % hhmm
	e["unix"] = Time.get_unix_time_from_datetime_string(e["time"])
	e["game_time"] = game


func seed_data() -> Dictionary:
	var c := Campaigns.create_campaign("The Drowned Coast")
	var cid := str(c["id"])
	var s1 := Campaigns.create_session(cid, "The Sunken Tower")
	s1["date"] = "2026-12-04"
	Campaigns.save_session(s1)
	var s2 := Campaigns.create_session(cid, "Lighthouse of Teeth")
	var sid1 := str(s1["id"])
	SessionLog.start(cid, sid1)
	var rows := [
		["19:04", "scene", I18n.t("Scene: %s") % "Harbour Gate", false, "Day 12, morning"],
		["19:12", "npc", I18n.t("Met %s") % "Old Berta, the ferrywoman", false, "Day 12, morning"],
		["19:30", "decision", I18n.t("Decision: %s") % "Row out at night instead of waiting for the tide", false, "Day 12, noon"],
		["19:41", "door", I18n.t("Door opened: %s") % "Flooded cellar", false, "Day 12, night"],
		["19:47", "encounter", I18n.t("Encounter rolled: %s") % "3 Sahuagin", false, "Day 12, night"],
		["19:55", "dice", "Mira: 1d20+5 = 22", false, ""],
		["20:03", "enemy_defeated", I18n.t("%s defeated") % "Sahuagin", false, "Day 12, night"],
		["20:05", "enemy_defeated", I18n.t("%s defeated") % "Sahuagin", false, "Day 12, night"],
		["20:20", "loot", I18n.t("Loot: %s") % "40 gp and a barnacled silver key", false, "Day 12, night"],
		["20:31", "quest", I18n.t("Quest: %s") % "The key fits the lighthouse vault", true, "Day 12, night"],
		["20:44", "rule", I18n.t("Rule: %s") % "Swimming in armour = disadvantage on Athletics", false, ""],
	]
	for r: Array in rows:
		var e := SessionLog.add(str(r[1]), str(r[2]), {"gm_only": r[3], "auto": str(r[1]) in ["scene", "door", "encounter", "dice", "enemy_defeated"]})
		_stamp(e, str(r[0]), str(r[4]))
	_stamp(SessionLog.entries(cid, sid1)[0], "19:02")
	var runs: Array = SessionLog.get_log(cid, sid1)["runs"]
	runs[0]["start"] = "2026-12-04T19:02:00"
	CampaignOps.finish_session(s1)
	var ents: Array = SessionLog.entries(cid, sid1)
	_stamp(ents[-1], "22:41")
	runs[0]["end"] = "2026-12-04T22:41:00"
	var md := SessionLog.generate_summary(cid, sid1)
	md = md.replace("## %s\n- " % I18n.t("Notes for next time"), "## %s\n- %s" % [I18n.t("Notes for next time"),
		"Berta owes the party a favour" if I18n.language == "en" else "Berta schuldet der Gruppe einen Gefallen"])
	SessionLog.set_summary(cid, sid1, md)
	SessionLog.save_summary_note(cid, sid1)
	# session 2 is running live
	CampaignOps.start_session(s2)
	SessionLog.add("note", "Berta rows them out past the reef" if I18n.language == "en" else "Berta rudert sie am Riff vorbei", {"auto": false})
	SessionLog.add("weather", I18n.t("Weather: %s") % ("fog bank rolling in" if I18n.language == "en" else "Nebelbank zieht auf"))
	SessionLog.flush()
	return {"c": c, "s1": s1, "s2": s2}


func show_card(panel_class: String) -> void:
	var det := view.detail_panel()
	for n in det.find_children("*", panel_class, true, false):
		var sc := det.find_children("*", "ScrollContainer", true, false)
		for s in sc:
			if (s as ScrollContainer).is_ancestor_of(n):
				(s as ScrollContainer).ensure_control_visible(n as Control)
				return


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	await frames(6)
	var cid := str(d["c"]["id"])
	view.select_session(cid, str(d["s2"]["id"]))
	await frames(20)
	show_card("SessionLogPanel")
	await snap("1_live_session_log", 14)
	view.select_session(cid, str(d["s1"]["id"]))
	await frames(20)
	show_card("SessionSummaryEditor")
	await snap("2_done_session_summary", 20)
	# Play-dock sized panel (live) on top of the view
	var host := PanelContainer.new()
	host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 1, 0, 0))
	host.anchor_left = 1.0
	host.anchor_right = 1.0
	host.anchor_bottom = 1.0
	host.offset_left = -UI.s(340)
	var p := SessionLogPanel.new()
	p.setup()
	host.add_child(UI.margin(p, 10))
	get_tree().root.add_child(host)
	await snap("3_dock_panel_live", 20)
	host.queue_free()
	var host2 := PanelContainer.new()
	host2.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 0, AppTheme.BORDER, 1, 0, 0))
	host2.position = UI.sv(190, 60)
	host2.size = UI.sv(720, 560)
	var ed := SessionSummaryEditor.new()
	ed.setup(cid, str(d["s1"]["id"]), 380)
	host2.add_child(UI.margin(ed, 14))
	get_tree().root.add_child(host2)
	await snap("4_summary_dialog_content", 24)
