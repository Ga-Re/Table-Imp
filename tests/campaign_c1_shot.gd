extends Node
## Visual driver (campaigns stage C1): wizard steps, campaign tabs, session tabs → <C1_OUT>/*.png
##   C1_OUT=/tmp/c1 TT_LANG=de C1_SIZE=1280x800 tools/shot.sh dashboard /tmp/c1/end.png 5 '{}' res://tests/campaign_c1_shot.gd

var out := OS.get_environment("C1_OUT")


func snap(name: String, vp: Viewport = null) -> void:
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	(vp if vp != null else get_viewport()).get_texture().get_image().save_png(out.path_join(name + ".png"))


func run() -> void:
	App.set_language(OS.get_environment("TT_LANG") if not OS.get_environment("TT_LANG").is_empty() else "en")
	App.set_continuous("c1_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var imgs := Library.query({"kind": "image"})
	App.navigate("campaigns", {})
	await get_tree().create_timer(0.5).timeout
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	CalendarFiles.import_file(ProjectSettings.globalize_path("res://tests/fixtures/calendars/sample_calendar.json"))
	view.new_campaign()
	var w: CampaignWizard = get_tree().root.find_children("*", "CampaignWizard", true, false)[0]
	w._name.text = "Die verlorene Krone"
	w._name.text_changed.emit(w._name.text)
	w._pitch.text = "Eine gestohlene Krone, drei verfeindete Häuser und ein Winter, der nicht enden will."
	if not imgs.is_empty():
		w._set_cover(imgs[0])
	await snap("w1", w.get_window())
	w.go(1)
	for c: Array in w._calendar_items():
		if str(c[1]).begins_with("file:"):
			UI.option_select(w._cal, c[1])
	w._calendar_changed()
	await snap("w2_file_calendar", w.get_window())
	UI.option_select(w._cal, CampaignWizard.OWN)
	w._calendar_changed()
	await snap("w2_own", w.get_window())
	UI.option_select(w._cal, "days")
	w._calendar_changed()
	await snap("w2_days", w.get_window())
	w.go(2)
	await snap("w3", w.get_window())
	for c: Array in w._calendar_items():
		if str(c[1]).begins_with("file:"):
			UI.option_select(w._cal, c[1])
	w._calendar_changed()
	w.create()
	await get_tree().create_timer(0.3).timeout
	var cid := str(view.selection()["campaign_id"])
	for i in 3:
		CampaignOps.create_session(cid, "", "2026-12-%d" % (14 + i * 7))
	await get_tree().create_timer(0.3).timeout
	var p := view.detail_panel()
	for k: String in ["overview", "sessions", "party", "calendar", "notes", "settings"]:
		p.show_tab(k)
		await snap("c_" + k)
	p.show_tab("calendar")
	(p.find_children("*", "CalendarPanel", true, false)[0] as CalendarPanel).open_setup()
	await get_tree().create_timer(0.5).timeout
	await snap("c_calendar_setup")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	view.open({"campaign_id": sc["campaign_id"], "session_id": sc["session_id"]})
	await get_tree().create_timer(0.3).timeout
	for k: String in ["overview", "scenes", "prep", "recap", "notes"]:
		view.detail_panel().show_tab(k)
		await snap("s_" + k)
	CampaignCalendar.switch_calendar(str(sc["campaign_id"]), CalendarDef.template("days"))
	view.open({"campaign_id": sc["campaign_id"], "tab": "calendar"})
	await snap("c_days")
