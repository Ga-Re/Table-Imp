extends "res://tests/atlas_land_shot.gd"
## Visual driver: the notice bar ("could not be read" + Restore backup).
##   C1_OUT=<dir> C1_SIZE=1100x680 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/notice_shot.gd


func run() -> void:
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(1.0).timeout
	App.notice("broken:players", I18n.t("The player list could not be read; it is not saved until you decide."), I18n.t("Restore backup"), func() -> void: pass)
	await get_tree().create_timer(0.8).timeout
	await snap("notice")
