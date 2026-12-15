extends Node
## Measurement driver: collapses and expands the sidebar on a few views and records, per process frame during the
## animation, the frame time, the process time (incl. layout) and the visible sidebar width. Runs in the app's real
## redraw policy (low-processor mode unless something animates). Writes <C1_OUT>/sidebar_anim.txt.
##   DMC_WORKSPACE=<ws with settings.json> C1_OUT=<dir> tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/sidebar_anim_shot.gd

var _out := PackedStringArray()


func _main() -> Node:
	for n: Node in get_tree().root.get_children():
		if n.has_method("is_sidebar_collapsed"):
			return n
	return null


func run() -> void:
	await get_tree().create_timer(1.0).timeout
	var main := _main()
	if main == null:
		push_error("sidebar_anim_shot: no main shell")
		return
	_seed()
	var vp_w := get_viewport().get_visible_rect().size.x
	_out.append("window %dx%d  ui_scale %.2f  sidebar_collapsed=%s" % [vp_w, get_viewport().get_visible_rect().size.y,
			UI.scale, str(main.call("is_sidebar_collapsed"))])
	await _pass(main, "VSYNC ON, app redraw policy (as in the app)", false)
	# without vsync the frame time is the real cost of a frame (layout + drawing): shows whether layout is heavy
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _pass(main, "VSYNC OFF, continuous (dt = real cost of a frame)", true)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	var out := OS.get_environment("C1_OUT")
	if out.is_empty():
		out = "user://"
	var f := FileAccess.open(out.path_join("sidebar_anim.txt"), FileAccess.WRITE)
	f.store_string("\n".join(_out) + "\n")
	f.close()
	OS.low_processor_usage_mode = false


## A world with pages, a campaign and library items, so wiki, dashboard and library are not empty.
func _seed() -> void:
	var w := Wiki.create_world("Grauenfels")
	for i in 24:
		Wiki.create_page(str(w["id"]), "place" if i % 2 == 0 else "npc", "Seite %d" % i,
				"Ein längerer Text über diese Seite, damit Zeilen umbrechen müssen. ".repeat(6))
	Campaigns.create_campaign("Der Fluch", str(w["id"]))
	for i in 40:
		Library.create_item("creature", "Kreatur %d" % i, {"tags": ["wald", "nacht"]})


func _pass(main: Node, title: String, raw: bool) -> void:
	_out.append("")
	_out.append("== " + title)
	var totals := {}
	for v: Array in [["dashboard", {}], ["settings", {"tab": "general"}], ["wiki", {}], ["library", {}]]:
		App.navigate(v[0], v[1])
		OS.low_processor_usage_mode = false
		await get_tree().create_timer(2.0).timeout
		for dir: String in ["collapse", "expand"]:
			App.set_continuous("sidebar_anim_drv", raw)     # false: back to the app's own policy
			await get_tree().create_timer(0.5).timeout
			var r: Dictionary = await _measure(main, str(v[0]) + " " + dir)
			for k: String in ["frames", "drawn", "ms"]:
				totals[k] = float(totals.get(k, 0.0)) + float(r[k])
			for k: String in ["max_ms", "jump"]:
				totals[k] = maxf(float(totals.get(k, 0.0)), float(r[k]))
	App.set_continuous("sidebar_anim_drv", false)
	_out.append("TOTAL over 8 animations: frames %d  drawn %d  avg_frame %.1f ms  worst_frame %.1f ms  worst_width_step %.1f px" % [
			int(totals.get("frames", 0)), int(totals.get("drawn", 0)), float(totals.get("ms", 0.0)) / maxf(1.0, float(totals.get("frames", 1))),
			float(totals.get("max_ms", 0.0)), float(totals.get("jump", 0.0))])


func _measure(main: Node, label: String) -> Dictionary:
	var sb: Control = main.get("_sidebar")
	var w0 := sb.size.x
	var drawn0 := Engine.get_frames_drawn()
	var t0 := Time.get_ticks_usec()
	main.call("_toggle_sidebar")
	var dts := PackedFloat32Array()
	var procs := PackedFloat32Array()
	var widths := PackedFloat32Array()
	var last := t0
	while true:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		dts.append((now - last) / 1000.0)
		last = now
		procs.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		widths.append(sb.size.x)
		var tw: Tween = main.get("_sidebar_tween")
		if tw == null or not tw.is_valid() or not tw.is_running():
			break
		if now - t0 > 2000000:
			break
	# one more frame so the end state is laid out and drawn
	await get_tree().process_frame
	var t_end := Time.get_ticks_usec()
	widths.append(sb.size.x)
	var drawn := Engine.get_frames_drawn() - drawn0
	var mx := 0.0
	var sum := 0.0
	for d in dts:
		mx = maxf(mx, d)
		sum += d
	var pmx := 0.0
	for p in procs:
		pmx = maxf(pmx, p)
	var jump := 0.0
	var prev := w0
	for w in widths:
		jump = maxf(jump, absf(w - prev))
		prev = w
	_out.append("%-20s frames %3d  drawn %3d  total %6.1f ms  avg %5.1f ms  max %5.1f ms  max_process %5.1f ms  max_width_step %5.1f px" % [
			label, dts.size(), drawn, (t_end - t0) / 1000.0, sum / maxf(1, dts.size()), mx, pmx, jump])
	var dl := PackedStringArray()
	for d in dts:
		dl.append("%.1f" % d)
	var wl := PackedStringArray()
	for w in widths:
		wl.append("%d" % int(w))
	_out.append("    dt: " + " ".join(dl))
	_out.append("    w:  %d -> " % int(w0) + " ".join(wl))
	return {"frames": dts.size(), "drawn": drawn, "ms": sum, "max_ms": mx, "jump": maxf(0.0, jump)}
