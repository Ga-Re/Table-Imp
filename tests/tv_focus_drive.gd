extends Node
## Visual driver: the player display stays when the GM clicks into another app (macOS). Opens it on the second display,
## brings the Finder to the front and lists this app's windows with the tool WINS (prints "onscreen" of each).
## MONITOR=1 fills the GM's screen with the control picture as well, OLD=1 shows the fault as it was up to 0.1.3.
##   WINS=<tool> MODE=exclusive tools/shot.sh dashboard <out.png> 5 '{}' res://tests/tv_focus_drive.gd


func run() -> void:
	App.set_setting("setup_done", true)
	if DisplayServer.get_screen_count() < 2:
		print("ERROR: needs a second display")
		return
	App.set_setting("play_window_mode", OS.get_environment("MODE"))
	var old: Window = null
	if OS.get_environment("OLD") == "1":      # the way up to 0.1.3: borderless, shown first, fullscreen afterwards
		old = Window.new()
		old.visible = false
		old.borderless = true
		old.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		old.position = DisplayServer.screen_get_position(Play.chosen_screen())
		old.size = DisplayServer.screen_get_size(Play.chosen_screen())
		add_child(old)
		old.show()
		old.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
	else:
		Play.open_player_window()
	if OS.get_environment("MONITOR") == "1":
		PlayMonitor.set_where(DisplayServer.window_get_current_screen())
		PlayMonitor.open()
	await get_tree().create_timer(2.5).timeout
	OS.execute("/usr/bin/osascript", ["-e", "tell application \"System Events\" to set frontmost of (first process whose unix id is %d) to true" % OS.get_process_id()])
	await get_tree().create_timer(1.5).timeout
	_list("in front")
	OS.execute("/usr/bin/open", ["-a", "Finder"])
	await get_tree().create_timer(2.0).timeout
	_list("behind")
	if old != null:
		old.queue_free()
		await get_tree().create_timer(1.5).timeout
		return
	print("SIZE ", Play.window.size, " screen ", DisplayServer.screen_get_size(Play.chosen_screen()), " mode ", Play.window.mode)
	Play.close_player_window()
	PlayMonitor.close()
	await get_tree().create_timer(1.5).timeout


func _list(what: String) -> void:
	var out: Array = []
	var front: Array = []
	OS.execute("/bin/sh", ["-c", "lsappinfo info -only pid,name $(lsappinfo front)"], front)
	print("FRONT ", String(front[0]).replace("\n", " "), " own pid ", OS.get_process_id())
	OS.execute(OS.get_environment("WINS"), [str(OS.get_process_id())], out)
	print("STATE ", what, "\n", out[0])
