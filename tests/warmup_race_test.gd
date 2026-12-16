extends Node
## Package 3 review: the window starts warming up the heavy views and the GM opens Play and the map editor at once, while
## their scripts are still being loaded on worker threads. Both views open, without errors or waiting forever.
## Its own file: it needs a fresh process in which nothing has loaded those scripts yet.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/warmup_race_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	check(not ResourceLoader.has_cached("res://play/play_view.gd"), "fresh process: the play view is not loaded yet")
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	# main starts warming up two frames after it is ready; open the views right then
	var waited := 0
	while ViewWarmup.requests() < ViewWarmup.PATHS.size() and waited < 20:      # the start view alone asks for one
		await get_tree().process_frame
		waited += 1
	check(ViewWarmup.requests() > 0, "the window started warming up (%d frames)" % waited)
	check(not ViewWarmup.done(), "warming up is still running when the views are opened")
	var t0 := Time.get_ticks_msec()
	App.navigate("play")
	await _frames(1)
	App.navigate("map_editor")
	await _frames(1)
	App.navigate("campaigns")
	await _frames(1)
	App.navigate("play")
	await _frames(3)
	var ms := Time.get_ticks_msec() - t0
	var views: Dictionary = main.get("_views")
	for id: String in ["play", "map_editor", "campaigns"]:
		var v: Node = views.get(id)
		check(v != null and is_instance_valid(v), "%s opened while warming up" % id)
	check(ms < 10000, "opening during warm-up does not hang (%d ms)" % ms)
	var until := Time.get_ticks_msec() + 30000
	while not ViewWarmup.done() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	check(ViewWarmup.done(), "warming up still finishes")
	main.queue_free()
	await _frames(3)
