extends SceneTree
## Reviewer (performance lens) runner: boots the real main scene WITHOUT touching low-processor
## mode, then runs a driver (extends Node, func run()).  Args: <driver.gd> [extra...]
## NOTE: -s scripts compile before autoloads exist: no autoload/class_name references here.

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var t0 := Time.get_ticks_msec()
	if not (a.size() > 1 and a[1] == "nomain"):
		var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
		root.add_child(main)
		print("PERF main instantiated+added in %d ms (since runner start; engine uptime %d ms)" % [Time.get_ticks_msec() - t0, Time.get_ticks_msec()])
	for i in 5:
		await process_frame
	var drv: Node = (load(a[0]) as GDScript).new()
	drv.name = "PerfDriver"
	root.add_child(drv)
	await drv.call("run")
	print("PERF DONE")
	quit(0)
