extends "res://tests/journal_shot.gd"
## Visual driver for the journal fixes (wave 7 journal-fix). Same seed as journal_shot.gd plus dice rolls
## through DiceHub. Run with the campaigns view:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-journal-fix/en- tools/shot.sh campaigns /tmp/dmc-shots-w7-journal-fix/en-x.png 10 '{}' res://tests/journal_fix_shot.gd
## Saves: 1 live session log with automatically logged dice rolls, 2 finished session summary (one-line
## meta header), 3 Play-dock sized panel while logging is paused.


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	var cid := str(d["c"]["id"])
	var sid2 := str(d["s2"]["id"])
	if ResourceLoader.exists("res://dice/dice_hub.gd"):
		var hub: Object = (load("res://dice/dice_hub.gd") as GDScript).call("get_hub")
		hub.call("record", {"ok": true, "notation": "1d20+4", "label": "Scimitar", "total": 24, "who": "Sahuagin", "crit": true, "visibility": "gm"})
		hub.call("record", {"ok": true, "notation": "2d20kh1+5", "total": 18, "mode": "adv", "who": "Mira", "visibility": "public"})
	SessionLog.flush()
	await frames(6)
	view.select_session(cid, sid2)
	await frames(20)
	show_card("SessionLogPanel")
	await snap("1_live_log_dice", 14)
	view.select_session(cid, str(d["s1"]["id"]))
	await frames(20)
	show_card("SessionSummaryEditor")
	await snap("2_done_summary_meta", 20)
	SessionLog.pause()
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
	await snap("3_dock_panel_paused", 20)
