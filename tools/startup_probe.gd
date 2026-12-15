extends SceneTree
## Bare startup probe (foundation, wave 8): lets the engine load and _ready() every autoload, waits a few
## frames and quits — no view, no test code. Used by tools/log_check.sh to prove a clean startup log.
##   tools/godot.sh -s res://tools/startup_probe.gd


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	for i in 5:
		await process_frame
	print("STARTUP PROBE OK: %d autoloads" % root.get_child_count())
	quit(0)
