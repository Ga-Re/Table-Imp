extends Node
## Visual driver for dicegap-fix round 2 (wave 8) at the minimum window (1100×680): the tray hint of a division of a
## single exploding die ("(1d20!>=13)/2" — exact average, no "not computed") and the real SessionLogPanel with the
## crit / fumble words of cs / cf ranges ("critical, natural 19", "fumble, natural 3", d12 "critical, natural 11").
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-dicegap-fix/r2-en/ tools/shot.sh dashboard /tmp/dmc-shots-w8-dicegap-fix/r2-en/last.png 4 '{}' res://tests/dicegapfix_r2_shot.gd
## (German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.)

var OUT := "/tmp/dmc-shots-w8-dicegap-fix/r2/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func _seed_for(f: String, face: int, first_die := false) -> int:
	for s in 6000:
		var r := DiceEngine.roll(f, {"seed": s})
		if first_die:
			if int(r["terms"][0]["dice"][0]["raw"]) == face:
				return s
		elif int(r.get("crit_raw", -1)) == face:
			return s
	return 0


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	App.set_setting("dice_visibility", "gm")
	DiceTray.hub().clear()
	App.navigate("dashboard", {})
	await frames(10)
	var tray := DiceTray.instance()
	if tray == null:
		print("DRIVER FAIL: no tray")
		return
	var camp := Campaigns.create_campaign("Ember Road")
	var sess := Campaigns.create_session(str(camp["id"]), "Session 4")
	SessionLog.start(str(camp["id"]), str(sess["id"]))
	await frames(4)
	DiceTray.roll("1d20cf<=3", {"seed": _seed_for("1d20cf<=3", 1), "open": false, "visibility": "public", "label": "Stealth", "who": "Aria"})
	DiceTray.roll("1d20cs>=18+4", {"seed": _seed_for("1d20cs>=18+4", 18), "open": false, "visibility": "gm", "label": "Bite", "who": "Ash Drake"})
	DiceTray.roll("1d12cs>=11", {"seed": _seed_for("1d12cs>=11", 11), "open": false, "visibility": "public", "label": "Greataxe", "who": "Grom"})
	DiceTray.roll("1d20cf<=3+5", {"seed": _seed_for("1d20cf<=3+5", 3), "open": false, "visibility": "public", "label": "Athletics", "who": "Grom"})
	DiceTray.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 20), "open": false, "visibility": "public", "label": "Rapier", "who": "Aria"})
	DiceTray.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 19), "open": false, "visibility": "public", "label": "Rapier", "who": "Aria", "kind": "attack"})
	# 1: the hint of a division of one exploding die
	tray.open_tray(false)
	var f: LineEdit = tray.get("_formula")
	f.text = "(1d20!>=13)/2"
	f.text_changed.emit(f.text)
	await snap("r2_1_tray_hint_exploding_div", 30)
	tray.close_tray()
	await frames(20)
	# 2: the real session-log panel of that session (temporarily placed over the dashboard)
	var host := PanelContainer.new()
	host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 10, AppTheme.BORDER, 1, 14, 14))
	host.position = UI.sv(240, 60)
	host.size = UI.sv(620, 560)
	var p := SessionLogPanel.new()
	p.setup({"campaign_id": str(camp["id"]), "session_id": str(sess["id"]), "show_recap": false, "list_height": 300})
	host.add_child(p)
	get_tree().root.add_child(host)
	await snap("r2_2_session_log_crit_words", 30)
	host.queue_free()
	SessionLog.stop()
