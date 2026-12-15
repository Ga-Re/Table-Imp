extends "res://tests/journal_shot.gd"
## Visual driver for wave 8 journalgap (HP events, pause / resume / end lifecycle). Same seed as journal_shot.gd.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-journalgap/en- tools/shot.sh campaigns /tmp/dmc-shots-w8-journalgap/en-x.png 10 '{}' res://tests/journalgap_shot.gd
## Saves: 1 Play-dock panel (340 px) live with HP events, 2 the same panel after Play left the scene (soft pause,
## End session button), 3 HP events settings (dialog content, 500 px), 4 "End session?" dialog content,
## 5 the session page after "End session": summary unfolded.


func _host(w: float, h: float, pos: Vector2 = Vector2(-1, -1)) -> PanelContainer:
	var host := PanelContainer.new()
	host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 0, AppTheme.BORDER, 1, 0, 0))
	if pos.x < 0:
		host.anchor_left = 1.0
		host.anchor_right = 1.0
		host.anchor_bottom = 1.0
		host.offset_left = -UI.s(w)
	else:
		host.position = UI.sv(pos.x, pos.y)
		host.size = UI.sv(w, h)
	get_tree().root.add_child(host)
	return host


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	var cid := str(d["c"]["id"])
	var sid2 := str(d["s2"]["id"])
	SessionLog.start(cid, sid2)
	SessionLog._clock_skew = 0.0
	var mira := {"id": "t-mira", "name": "Mira", "side": "party"}
	var brom := {"id": "t-brom", "name": "Brom", "side": "party"}
	var sahuagin := {"id": "t-sah", "name": "Sahuagin", "side": "enemy"}
	SessionLog.hp_event(sahuagin, 22, 9, 22)
	SessionLog._clock_skew += 40.0
	SessionLog.hp_event(mira, 27, 12, 27)
	SessionLog._clock_skew += 40.0
	SessionLog.hp_event(mira, 12, 5, 27)
	SessionLog._clock_skew += 40.0
	SessionLog.hp_event(brom, 9, 0, 31)
	SessionLog._clock_skew += 40.0
	SessionLog.hp_event(brom, 0, 8, 31)
	SessionLog._clock_skew = 0.0
	SessionLog.flush()
	await frames(6)
	view.select_session(cid, sid2)
	await frames(12)
	var host := _host(340, 0)
	var p := SessionLogPanel.new()
	p.setup()
	host.add_child(UI.margin(p, 10))
	await snap("1_dock_hp_events", 20)
	SessionLog.pause("play")   # what Play does when it leaves the scene
	await snap("2_dock_paused_by_play", 12)
	host.queue_free()
	var host3 := _host(500, 470, Vector2(300, 90))
	var hp := JournalHpSettings.new()
	hp.setup(cid)
	host3.add_child(UI.margin(UI.vbox([UI.h3(tr("HP events – %s") % str(d["c"]["name"])), hp], 12), 16))
	await snap("3_hp_settings", 16)
	host3.queue_free()
	var host4 := _host(460, 200, Vector2(320, 200))
	var p4 := SessionLogPanel.new()
	p4.setup({"campaign_id": cid, "session_id": sid2})
	p4.visible = false
	host4.add_child(p4)
	await frames(2)
	var content := p4.end_dialog_content()
	host4.add_child(UI.margin(UI.vbox([UI.h3(tr("End session?")), content], 12), 16))
	await snap("4_end_dialog", 14)
	host4.queue_free()
	await frames(4)
	# session page: End session → the summary unfolds
	var panels := view.detail_panel().find_children("*", "SessionLogPanel", true, false)
	if not panels.is_empty():
		(panels[0] as SessionLogPanel).end_session(false, true)
	await frames(16)
	show_card("SessionSummaryEditor")
	await snap("5_page_after_end", 20)
