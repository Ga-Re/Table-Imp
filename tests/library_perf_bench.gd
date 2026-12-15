extends Node
## Performance driver (windowed, not a pass / fail test): how long the library takes to open and how evenly it scrolls
## with a LARGE library. Frame times come from real frames, so run it through tools/shot.sh:
##   DMC_WORKSPACE=<workspace with a big library> tools/shot.sh dashboard /tmp/out.png 2 '{}' res://tests/library_perf_bench.gd
## Prints "PERF …" lines (and writes them to LIB_PERF_OUT when set).

var _gaps: PackedFloat32Array = []
var _last := 0
var _scroll := Callable()
var _lines := PackedStringArray()


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_gaps.append((now - _last) / 1000.0)
	_last = now
	if _scroll.is_valid():
		_scroll.call()


func say(t: String) -> void:
	_lines.append("PERF " + t)
	print("PERF " + t)


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func report(label: String) -> void:
	var g := Array(_gaps)
	g.sort()
	if g.is_empty():
		return
	var slow := g.filter(func(v: float) -> bool: return v > 25.0).size()
	say("%-34s frames=%4d median=%6.1f p95=%6.1f max=%7.1f ms  >25ms=%d" % [label, g.size(), g[g.size() / 2], g[int(g.size() * 0.95)], g[-1], slow])


func phase(label: String, bar: ScrollBar, sec: float, step: float) -> void:
	_gaps.clear()
	_last = 0
	_scroll = func() -> void: bar.value += step
	await _wait(sec)
	_scroll = Callable()
	report(label)
	await _wait(0.6)


func run() -> void:
	App.set_continuous("library_perf", true)
	await Library.wait_idle()
	await _wait(0.5)
	say("items=%d" % Library.item_count())
	_gaps.clear()
	_last = 0
	var t := Time.get_ticks_usec()
	App.navigate("library", {})
	say("navigate (first open)  %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	await _wait(2.0)
	report("after first open")
	var view: Control = (get_tree().root.get_node("Main").get("_views") as Dictionary)["library"]
	var br: AssetBrowser = view.get("_browser")
	var bar: ScrollBar = br.list.get_v_scroll_bar()
	await phase("scroll 25 px/frame, cold", bar, 4.0, 25.0)
	await phase("scroll back, cached", bar, 3.0, -25.0)
	await phase("fling 400 px/frame", bar, 3.0, 400.0)
	for probe: Array in [["browser _fill", br, "_fill"], ["view _refresh_rail", view, "_refresh_rail"], ["view _refresh_tags", view, "_refresh_tags"]]:
		t = Time.get_ticks_usec()
		(probe[1] as Object).call(str(probe[2]))
		say("%-22s %.1f ms" % [probe[0], (Time.get_ticks_usec() - t) / 1000.0])
		await _wait(0.3)
	for kind: String in ["image", "surface", "map_image", "all"]:
		t = Time.get_ticks_usec()
		App.navigate("library", {"kind": kind})
		br.call("_fill_now")
		say("rail %-17s %.1f ms  (%d)" % [kind, (Time.get_ticks_usec() - t) / 1000.0, br.listed_ids().size()])
		await _wait(0.3)
	t = Time.get_ticks_usec()
	br.set_text("oak 12")
	br.call("_fill_now")
	say("search                 %.1f ms  (%d)" % [(Time.get_ticks_usec() - t) / 1000.0, br.listed_ids().size()])
	br.set_text("")
	# a star: saved in the background while scrolling goes on
	var big := ""
	for c: Dictionary in Library.collections():
		if int(c["count"]) > 1000:
			big = Library.query_ids({"collection": c["id"]})[0]
	if not big.is_empty():
		Library.set_favorite(big, not bool(Library.get_item(big)["favorite"]))
		t = Time.get_ticks_usec()
		await phase("scroll during a save", bar, 5.0, 25.0)
		while not (Library.get("_save_job") as Dictionary).is_empty():
			await get_tree().process_frame
		say("save finished after     %.1f s at most" % ((Time.get_ticks_usec() - t) / 1000000.0))
	br.view_mode = "list"
	await _wait(0.5)
	await phase("list mode 25 px/frame", bar, 2.0, 25.0)
	await _wait(0.5)
	br.list.select(br.list.visible_rows().x + 3)
	await _wait(0.2)
	var img_path := OS.get_environment("LIB_PERF_OUT")
	if not img_path.is_empty():
		get_viewport().get_texture().get_image().save_png(img_path.get_basename() + "_list.png")
	br.view_mode = "grid"
	App.navigate("dashboard", {})
	await _wait(0.5)
	_gaps.clear()
	_last = 0
	App.navigate("library", {})
	await _wait(1.0)
	report("open again")
	App.set_continuous("library_perf", false)
	var out := OS.get_environment("LIB_PERF_OUT")
	if not out.is_empty():
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string("\n".join(_lines) + "\n")
