extends Node
## Reviewer driver (performance lens): frame-time distribution while scrolling the library grid.

var _gaps: PackedFloat32Array = []
var _last := 0
var _scroll: Callable = Callable()


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_gaps.append((now - _last) / 1000.0)
	_last = now
	if _scroll.is_valid():
		_scroll.call()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func report(label: String) -> void:
	var g := Array(_gaps)
	g.sort()
	var n := g.size()
	if n == 0:
		print("SCROLL ", label, " no frames")
		return
	var slow := 0
	for v: float in g:
		if v > 33.4:
			slow += 1
	print("SCROLL %-40s frames=%4d median=%6.1f ms p95=%6.1f ms max=%6.1f ms  frames>33ms=%d" % [label, n, g[n / 2], g[int(n * 0.95)], g[n - 1], slow])


func phase(label: String, br: AssetBrowser, sec: float, px_per_frame: float) -> void:
	await _wait(1.5)
	_gaps.clear(); _last = 0
	var bar := br.list.get_v_scroll_bar()
	_scroll = func() -> void: bar.value += px_per_frame
	await _wait(sec)
	_scroll = Callable()
	report("%s rows=%d" % [label, br.list.item_count])


func run() -> void:
	await Library.wait_idle()
	App.set_continuous("review_scroll", true)
	App.navigate("library", {})
	await _wait(3.0)
	var lv: Node = get_tree().root.get_node("Main").get("_views")["library"]
	var br: AssetBrowser = lv.get("_browser")
	_gaps.clear(); _last = 0
	await _wait(2.0)
	report("static (no scroll) rows=%d" % br.list.item_count)
	await phase("scroll 20 px/frame, all", br, 5.0, 20.0)
	await phase("scroll 20 px/frame, same area again", br, 3.0, -20.0)
	br.set_tags(["oak"])
	await phase("scroll 20 px/frame, tag oak", br, 4.0, 20.0)
	br.set_text("torch 1")
	await phase("scroll 20 px/frame, oak+'torch 1'", br, 4.0, 20.0)
	br.set_tags([]); br.set_text("")
	br.set_view_mode("list")
	await phase("LIST mode scroll 20 px/frame, all", br, 4.0, 20.0)
	App.set_continuous("review_scroll", false)
