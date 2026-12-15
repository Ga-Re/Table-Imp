extends Node
## Reviewer driver (performance lens): which part of the frame AFTER a PC token move is slow
## (script/idle vs. rendering), with fog on/off. Windowed. Stress map of review_perf_map.gd.

var _t_proc := 0
var _t_pre := 0
var _log: Array = []

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


var _t_sig := 0
var _t_post := 0

func _on_sig() -> void:
	_t_sig = Time.get_ticks_usec()


func _on_pre() -> void:
	_t_pre = Time.get_ticks_usec()


func _on_post() -> void:
	var now := Time.get_ticks_usec()
	_log.append("post>sig=%.1f sig>proc=%.1f proc>pre=%.1f render=%.1f" % [(_t_sig - _t_post) / 1000.0, (_t_proc - _t_sig) / 1000.0, (_t_pre - _t_proc) / 1000.0, (now - _t_pre) / 1000.0])
	_t_post = now


func _process(_d: float) -> void:
	_t_proc = Time.get_ticks_usec()


func frames(label: String, n: int = 4) -> void:
	_log.clear()
	for i in n:
		await get_tree().process_frame
	await get_tree().process_frame
	print("PROF2 %-20s\n      %s" % [label, "\n      ".join(_log)])


func run() -> void:
	await Library.wait_idle()
	process_priority = -1000
	get_tree().process_frame.connect(_on_sig)
	RenderingServer.frame_pre_draw.connect(_on_pre)
	RenderingServer.frame_post_draw.connect(_on_post)
	var gen: Node = (load("res://tests/review_perf_map.gd") as GDScript).new()
	var doc: Dictionary = gen.call("build_doc", [""], "", [], int(OS.get_environment("RV_OBJECTS")) if OS.has_environment("RV_OBJECTS") else 4000, false)
	gen.free()
	var item := Library.create_item("map", "Prof map", {"doc": doc})
	var camp := Campaigns.create_campaign("Perf")
	var sess := Campaigns.create_session(str(camp["id"]), "S1")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Stress scene")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	App.set_continuous("review_prof", true)
	App.navigate("play", {})
	await _wait(0.5)
	Play.start_scene(sc)
	await _wait(2.5)
	var pv := Play.get_view()
	var pc: Dictionary = pv.get_map()["tokens"][0]
	var pid := str(pc["id"])
	var pos := [Store.v2(pc["pos"])]
	await frames("idle baseline")
	for round_i in 3:
		if round_i == 1:
			print("PROF2 --- fog disabled")
			pv.set_fog_enabled(false)
			await _wait(0.5)
		if round_i == 2:
			print("PROF2 --- fog enabled, gizmos hidden")
			pv.set_fog_enabled(true)
			pv.set_gizmos_visible(false)
			await _wait(0.5)
		for k in 2:
			pos[0] += Vector2(40, 0)
			var t0 := Time.get_ticks_usec()
			pv.move_token(pid, pos[0])
			pv.flush_updates()
			print("PROF2 move+flush %.1f ms dirty_after=%d fog_pending=%s polys=%d verts=%s" % [(Time.get_ticks_usec() - t0) / 1000.0, pv.get("_dirty"), pv.fog.is_pending(), pv.get_visible_polygons().size(), str(pv.get_visible_polygons().map(func(p: PackedVector2Array) -> int: return p.size()))])
			await frames("frames after move")
	# cost of pieces
	var polys := pv.get_visible_polygons()
	var t1 := Time.get_ticks_usec()
	for p in polys:
		Geometry2D.triangulate_polygon(p)
	print("PROF2 triangulate all %d polys: %.1f ms" % [polys.size(), (Time.get_ticks_usec() - t1) / 1000.0])
	Play.stop()
	App.set_continuous("review_prof", false)
