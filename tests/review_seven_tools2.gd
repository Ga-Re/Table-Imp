extends "res://tests/review_seven_tools.gd"
## Reviewer (seven), part 2: 100x100 map performance, GM-only decor on the player display, copy/paste
## between maps, UVTT export.

func frame_ms(n: int, fn: Callable) -> Array:
	# calls fn(i) then awaits one frame; returns [avg ms, max ms] per iteration (work + frame)
	var worst := 0.0
	var total := 0.0
	for i in n:
		var t := Time.get_ticks_usec()
		fn.call(i)
		await get_tree().process_frame
		var d := (Time.get_ticks_usec() - t) / 1000.0
		worst = maxf(worst, d)
		total += d
	return [total / n, worst]

func push_motion(p: Vector2, held: bool) -> void:
	var e := InputEventMouseMotion.new()
	e.position = spos(p)
	e.global_position = e.position
	if held:
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(e)

func run() -> void:
	App.set_continuous("rv_seven", true)
	await Library.wait_idle()
	await _f(10)
	ed = RvSeven.find_script(get_tree().root, "map_editor_view.gd")[0]
	var big_png := OUT + "trace_src.png"
	var im := Image.create(800, 600, false, Image.FORMAT_RGBA8)
	im.fill(Color(1, 0, 1))
	im.save_png(big_png)
	var trace_item := Library.import_file(big_png, {})
	await Library.wait_idle()
	note("trace source item: kind=%s id=%s" % [trace_item.get("kind"), trace_item.get("id")])
	ed.create_map("RV big", 100, 100, 70.0)
	await _f(20)
	view = ed.view
	view.fit(false)
	await _f(5)
	var base: Array = await frame_ms(30, func(_i: int) -> void: pass)
	note("100x100 map idle frame: avg %.1f ms max %.1f ms" % base)
	# --- terrain painting, real drag
	ed.set_tool("terrain")
	await _f(3)
	ed.tool.set("size", 3.0)
	var a := Vector2(500, 500)
	var b := Vector2(6500, 6000)
	await mmove(a)
	var t0 := Time.get_ticks_msec()
	mbtn(a, true)
	await _f(1)
	note("terrain first press (enable + first dab): %d ms" % (Time.get_ticks_msec() - t0))
	var r: Array = await frame_ms(60, func(i: int) -> void: push_motion(a.lerp(b, (i + 1) / 60.0), true))
	t0 = Time.get_ticks_msec()
	mbtn(b, false)
	await _f(1)
	note("terrain stroke size 3 cells, 60 moves of ~120 px: avg %.1f ms max %.1f ms per move+frame; release (undo commit) %d ms" % [r[0], r[1], Time.get_ticks_msec() - t0])
	ed.tool.set("size", 12.0)
	await mmove(Vector2(6500, 500))
	mbtn(Vector2(6500, 500), true)
	r = await frame_ms(40, func(i: int) -> void: push_motion(Vector2(6500, 500).lerp(Vector2(500, 6500), (i + 1) / 40.0), true))
	t0 = Time.get_ticks_msec()
	mbtn(Vector2(500, 6500), false)
	await _f(1)
	note("terrain stroke size 12 cells: avg %.1f ms max %.1f ms; release %d ms" % [r[0], r[1], Time.get_ticks_msec() - t0])
	t0 = Time.get_ticks_msec()
	await key(KEY_Z, true)
	note("terrain undo: %d ms" % (Time.get_ticks_msec() - t0))
	# --- cave
	ed.set_tool("cave")
	await _f(3)
	ed.tool.set("size", 4.0)
	await mmove(Vector2(1000, 6000))
	mbtn(Vector2(1000, 6000), true)
	r = await frame_ms(40, func(i: int) -> void: push_motion(Vector2(1000, 6000).lerp(Vector2(6000, 6500), (i + 1) / 40.0), true))
	t0 = Time.get_ticks_msec()
	mbtn(Vector2(6000, 6500), false)
	await _f(2)
	note("cave stroke size 4: avg %.1f ms max %.1f ms; release (contour walls) %d ms; derived walls %d" % [r[0], r[1], Time.get_ticks_msec() - t0, view.derived_walls().size()])
	# --- path with many points, then drag a node
	ed.set_tool("path")
	await _f(3)
	var pts := PackedVector2Array()
	for i in 60:
		pts.append(Vector2(300 + i * 105, 3500 + sin(i * 0.5) * 600))
	await mmove(pts[0])
	t0 = Time.get_ticks_msec()
	var worst := 0.0
	for i in pts.size():
		var t := Time.get_ticks_usec()
		await mmove(pts[i])
		mbtn(pts[i], true, {"double": i == pts.size() - 1})
		mbtn(pts[i], false)
		await _f(1)
		worst = maxf(worst, (Time.get_ticks_usec() - t) / 1000.0)
	note("path: 60 clicked points in %d ms (worst click %.1f ms incl. 2 frames), paths=%d points=%d" % [Time.get_ticks_msec() - t0, worst, (ed.doc["paths"] as Array).size(), ((ed.doc["paths"] as Array)[0]["points"] as Array).size() if not (ed.doc["paths"] as Array).is_empty() else 0])
	if not (ed.doc["paths"] as Array).is_empty():
		var n30 := pts[30]
		await mmove(n30)
		mbtn(n30, true)
		r = await frame_ms(40, func(i: int) -> void: push_motion(n30 + Vector2(0, -15.0 * (i + 1)), true))
		mbtn(n30 + Vector2(0, -600), false)
		await _f(1)
		var p30: Array = ((ed.doc["paths"] as Array)[0]["points"] as Array)[30]
		note("path node drag: avg %.1f ms max %.1f ms per move+frame; node 30 now %s (was %s)" % [r[0], r[1], str(p30), str(n30)])
	await key(KEY_ESCAPE)
	await shot("tools2_big_editor")

	# --- GM-only decor: trace + gm-only label + public label
	ed.set_tool("trace")
	await _f(2)
	var okt: bool = ed.tool.accept_asset(Library.get_item(str(trace_item["id"])))
	await _f(5)
	note("trace accept_asset=%s traces=%d %s" % [okt, (ed.doc["traces"] as Array).size(), str(ed.doc["traces"]).left(200)])
	ed.set_tool("text")
	var l1: String = ed.tool.call("add_label", Vector2(2000, 1500), "PUBLIC")
	var l2: String = ed.tool.call("add_label", Vector2(5000, 1500), "GMSECRET")
	ed.edit("gm", [{"kind": "label", "id": l2}], func(d: Dictionary) -> void:
		d["gm_only"] = true
		d["font_size"] = 4.0)
	ed.edit("big", [{"kind": "label", "id": l1}], func(d: Dictionary) -> void: d["font_size"] = 4.0)
	ed.set_tool("select")
	ed.clear_selection()
	await shot("tools2_gm_decor_editor")
	# --- UVTT export
	var out := OUT + "rv_export.dd2vtt"
	t0 = Time.get_ticks_msec()
	var okx: bool = await EdExport.export_uvtt(ed, out, {"ppc": 35.0, "lighting": false, "grid": false})
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(out))
	if j is Dictionary:
		var png: PackedByteArray = Marshalls.base64_to_raw(str(j.get("image", "")))
		FileAccess.open(OUT + "rv_export.png", FileAccess.WRITE).store_buffer(png)
		note("uvtt export ok=%s %d ms keys=%s los=%d portals=%d image=%d bytes resolution=%s" % [okx, Time.get_ticks_msec() - t0, str(j.keys()), (j.get("line_of_sight", []) as Array).size(), (j.get("portals", []) as Array).size(), png.size(), str(j.get("resolution"))])
	else:
		note("FAIL uvtt export unreadable ok=%s" % okx)
	# --- copy / paste into another map
	ed.select_all()
	var nsel := ed.sel.size()
	await mmove(Vector2(3500, 3500))
	await key(KEY_C, true)
	ed.save_now(true)
	await _f(5)
	var first_id := ed.map_id
	ed.close_map()
	await _f(5)
	ed.create_map("RV second", 100, 100, 70.0)
	await _f(15)
	view = ed.view
	view.fit(false)
	await _f(3)
	await mmove(Vector2(3500, 3500))
	var c0 := counts()
	await key(KEY_V, true)
	await _f(5)
	note("copy %d selected -> paste into new map: %s" % [nsel, diff(c0, counts())])
	await shot("tools2_pasted")
	ed.close_map()
	await _f(5)
	# --- player display
	var c := Campaigns.create_campaign("RV")
	var s := Campaigns.create_session(str(c["id"]))
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "RV scene")
	sc["map_id"] = first_id
	Campaigns.save_scene(sc)
	App.navigate("play", {"scene_id": sc["id"]})
	await _f(10)
	Play.start_scene(sc)
	await _f(30)
	Play.fog_reveal_all()
	Play.get_view().fit(false)
	await _f(20)
	await shot("tools2_play_gm")
	Play.open_player_preview(Vector2i(1400, 1400))
	await _f(20)
	Play.call("set_tv_mode", "fit") if Play.has_method("set_tv_mode") else null
	await _f(40)
	if Play.window != null:
		await RenderingServer.frame_post_draw
		var pim := (Play.window as Window).get_texture().get_image()
		pim.save_png(OUT + "tools2_player.png")
		var magenta := 0
		for y in range(0, pim.get_height(), 4):
			for x in range(0, pim.get_width(), 4):
				var px := pim.get_pixel(x, y)
				if px.r > 0.6 and px.b > 0.6 and px.g < 0.45:
					magenta += 1
		note("player texture %s: magenta-ish (trace) samples = %d" % [pim.get_size(), magenta])
	Play.close_player_window()
	Play.stop()
	await _f(5)
