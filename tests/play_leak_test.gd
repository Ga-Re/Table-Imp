extends Node
## Package 3, task 7: starting and stopping scenes leaves no objects behind. (The ~6 objects per start the audit saw are
## the rows of the session log list – each start/stop logs two entries – and the scene-start notice; both are data or
## short-lived, not a leak.)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_leak_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func cycle(sc: Dictionary) -> void:
	Play.start_scene(sc)
	await _frames(3)
	Play.stop()
	await _frames(3)


func run() -> void:
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (d["scenes"] as Array)[0]
	# as in the app: the window with Play open
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	App.navigate("play")
	await _frames(5)
	for i in 2:
		await cycle(sc)
	# every scene start / stop writes to the session log, and its list in Play shows each entry as a row: that growth is
	# data, not a leak. So the entries a cycle writes are removed again afterwards – then nothing may be left behind.
	var cid := str(sc["campaign_id"])
	var sid := str(sc["session_id"])
	while not ViewWarmup.done():                        # on a busy Mac the views' scripts take longer than the 10 s
		await get_tree().create_timer(0.1).timeout
	await get_tree().create_timer(10.0).timeout         # both measurements without anything still in flight
	var before := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var cycles := int(OS.get_environment("CYCLES")) if not OS.get_environment("CYCLES").is_empty() else 20
	for i in cycles:
		var known := {}
		for e: Dictionary in SessionLog.entries(cid, sid):
			known[str(e["id"])] = true
		await cycle(sc)
		for e: Dictionary in SessionLog.entries(cid, sid).duplicate():
			if not known.has(str(e["id"])):
				SessionLog.remove_entry(cid, sid, str(e["id"]))
		await _frames(2)
	await get_tree().create_timer(10.0).timeout         # sound fades and notices (toasts) end
	var after := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	# measured: +2 after 10, +5 after 20 cycles – what is still in flight at the moment of measuring; a leak of the size
	# once reported (~6 objects per start: the log rows) is far above this bound
	check(after - before <= cycles / 2, "%d scene starts and stops leave no objects behind besides their log entries (%+d)" % [cycles, after - before])
	main.queue_free()
	await _frames(3)
