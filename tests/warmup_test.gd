extends Node
## Package 3, task 5: after the first frame the app quietly loads the code of the heavy views, so opening them later does
## not wait for it.   tools/godot.sh -s res://tools/test.gd -- res://tests/warmup_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	for id: String in ["play", "map_editor", "campaigns", "market", "notes"]:
		check(ViewWarmup.PATHS.has(str(Views.get_def(id)["script"])), "%s is warmed up" % id)
	# opening a view while warming up is still running: it opens, without errors
	ViewWarmup.start()
	ViewWarmup.start()                      # a second start asks for nothing twice
	check(ViewWarmup.requests() == ViewWarmup.all_paths().size(), "every script requested once (%d of %d)" % [ViewWarmup.requests(), ViewWarmup.all_paths().size()])
	var direct := ViewWarmup.script_for(str(Views.get_def("notes")["script"]))
	check(direct != null and direct.can_instantiate(), "a script asked for during warming up is there")
	# no long stall while warming up
	var worst := 0.0
	var last := Time.get_ticks_usec()
	var until := Time.get_ticks_msec() + 30000
	while not ViewWarmup.done() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	check(ViewWarmup.done(), "warming up finishes")
	# P8: every background load is claimed (an unclaimed loader token stays alive until exit = one leak per script)
	check(ViewWarmup.pending() == 0, "every background load is claimed (%d left)" % ViewWarmup.pending())
	check(worst <= 150.0, "no frame longer than 150 ms while warming up (%.0f ms)" % worst)
	# the map editor builds itself from ~40 scripts of its folders: they are warmed up too
	var tools := Array(ViewWarmup.all_paths()).filter(func(p: String) -> bool: return p.begins_with("res://editor/tools/"))
	check(tools.size() >= 10, "the editor's tool scripts are in the warm-up list (%d)" % tools.size())
	for p: String in tools:
		check(ResourceLoader.has_cached(p), "%s is loaded" % p.get_file())
	for path in ViewWarmup.PATHS:
		var t0 := Time.get_ticks_usec()
		var sc := ViewWarmup.script_for(path)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		check(sc != null and sc.can_instantiate(), "%s is ready" % path.get_file())
		check(ms <= 20.0, "%s comes at once (%.1f ms)" % [path.get_file(), ms])
	# the window uses it: a view created through main is the warmed script
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	App.navigate("play")
	await _frames(5)
	var v: Node = main.get("_views")["play"]
	check(v != null and v.get_script() == ViewWarmup.script_for("res://play/play_view.gd"), "the play view is built from the warmed script")
	main.queue_free()
	await _frames(2)
