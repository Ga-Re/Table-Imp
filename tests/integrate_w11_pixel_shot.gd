extends Node
## Windowed PIXEL test of the wave-11 integration — "Align map …" on a PICTURE SCENE (a library picture aligned at
## import, wrapped by Play with its record) of a hex or iso picture, with the real player display (preview window):
##   IWP_TYPE=hex_h|iso IWP_OUT=/tmp/dmc-shots-w11-integrate/pix/ \
##   tools/shot.sh play /tmp/dmc-shots-w11-integrate/pix/last.png 3 '{}' res://tests/integrate_w11_pixel_shot.gd
## The session's gizmo is recoloured MAGENTA and its helper grid RED. Checks on the whole TV WINDOW image:
##  * the picture scene shows the picture's own grid type (wrapped from the import record);
##  * M7: while aligning the TV window is frozen (no GM Freeze flag), its pixels never change during OFFSET / SIZE /
##    REFINE drags, no magenta / red on it; the GM view has gizmo + helper, the loupe the helper but never the gizmo;
##  * Done: the TV is live again and shows the aligned picture, nothing of the tool anywhere, the library record and the
##    map (= the picture item) unchanged (only this scene, M5);
##  * M10: "Grid on TV" off changes the TV but not the GM view; back on restores the TV exactly; the scene override
##    (the alignment) is untouched by the switches.
## Results: <OUT><type>_pixel.txt.

const MAGENTA := Color(1, 0, 1, 1)
const RED := Color(1, 0, 0, 1)
var OUT := "/tmp/dmc-shots-w11-integrate/pix/"
var TYPE := "iso"
var lines := PackedStringArray()
var fails := 0


func run() -> void:
	if not OS.get_environment("IWP_OUT").is_empty():
		OUT = OS.get_environment("IWP_OUT")
	if not OS.get_environment("IWP_TYPE").is_empty():
		TYPE = OS.get_environment("IWP_TYPE")
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var ppc := Vector2(120, 66) if TYPE == "iso" else Vector2(88, 96)
	var anchor := Vector2(9, 27)
	var hs: GDScript = load("res://tests/fitsession_host.gd")
	var pic: Image = hs.call("make_picture", TYPE, ppc, anchor, Vector2i(1500, 1100), false)
	var path := App.ws("iwp-%s.png" % TYPE)
	pic.save_png(path)
	# the import of the preview with the row's alignment (LibImportPanel per_path align → the picture's record)
	var res: Array = [{}]
	Library.import_finished.connect(func(r: Dictionary) -> void: res[0] = r, CONNECT_ONE_SHOT)
	Library.import_paths(PackedStringArray([path]), {"category": "map_image", "per_path": {path: {"align": MapFit.make(TYPE, ppc, anchor, false)}}})
	for i in 600:
		if not (res[0] as Dictionary).is_empty():
			break
		await frames(1)
	await Library.wait_idle()
	var pid := str(((res[0] as Dictionary).get("path_ids", {}) as Dictionary).get(path, ""))
	_expect(MapFit.has_align(Library.get_item(pid)), "the import stored the record (%s)" % TYPE)
	var meta0 := JSON.stringify(Library.get_item(pid).get("meta", {}))
	var c := Campaigns.create_campaign("Pixel IW11")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Picture scene")
	sc["map_id"] = pid
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(10)
	var pv: Control = _find(get_tree().root, "align_bar")
	if pv == null:
		_expect(false, "play view found")
		_finish()
		return
	var tools: PlayTools = pv.get("tools")
	Play.set_fog_enabled(false)   # a picture scene starts with fog: the TV would be black
	Play.open_player_preview(Vector2i(1000, 700))
	await frames(6)
	Play.set_tv_mode("fit")
	await frames(6)
	if Play.window == null:
		_expect(false, "player window opened")
		_finish()
		return
	var v := Play.get_view()
	var bg := "picture-" + pid
	_expect(MapGeo.grid_type(v.get_grid()) == TYPE, "the picture scene has the picture's %s grid (%s)" % [TYPE, MapGeo.grid_type(v.get_grid())])
	v.camera.fit_rect(v.get_map_rect())
	var tv0 := await grab_tv("0_tv_before")
	for i in 10:
		await frames(10)
		var again := await grab_tv("0_tv_before")
		var d := _diff(tv0, again)
		tv0 = again
		if d == 0:
			break
	# ---------------------------------------------------------------- the session
	_expect(bool(Play.start_align("image", bg)) and tools.fit_running(), "Align map … starts on the picture scene's picture")
	var host := tools.fit.host
	host.gizmo_color = MAGENTA
	host.helper_color = RED
	host.call("_apply_helper")
	host.gizmo.queue_redraw()
	var sess := tools.fit.session
	await frames(6)
	_expect(Play.window.is_frozen() and not bool(Play.tv["freeze"]), "M7 the TV window is frozen, the GM's Freeze flag untouched")
	var tv1 := await grab_tv("1_tv_start")
	_expect(_diff(tv0, tv1) == 0, "starting changes no TV pixel (%d differ)" % _diff(tv0, tv1))
	sess.press(sess.crosshair + Vector2(10, 10))
	sess.motion(sess.crosshair + Vector2(60, 40))
	sess.release(sess.crosshair + Vector2(60, 40))
	await frames(4)
	await _checks("1_offset", host, tv0)
	sess.next()
	sess.magnify(1.06)
	await frames(4)
	await _checks("2_size", host, tv0)
	sess.next()
	sess.motion(sess.crosshair + Vector2(320, 210))
	var h := sess.handle_map()
	sess.press(h)
	sess.motion(h + Vector2(4, -9))
	await frames(4)
	await _checks("3_refine", host, tv0)
	sess.release(h + Vector2(4, -9))
	tools.fit.done()
	await frames(10)
	_expect(not Play.window.is_frozen() and not Play.is_tv_held(), "Done: the TV is live again")
	var tv4 := await grab_tv("4_tv_done")
	_expect(_diff(tv0, tv4) > 100, "Done: the TV shows the aligned picture (%d px changed)" % _diff(tv0, tv4))
	_expect(_count(tv4, _is_magenta) == 0 and _count(tv4, _is_red) == 0, "Done: nothing of the tool on the TV")
	var gm4 := await grab_gm("4_gm_done")
	_expect(_count(gm4, _is_magenta) == 0 and _count(gm4, _is_red) == 0, "Done: the GM view is clean (magenta %d, red %d)" % [_count(gm4, _is_magenta), _count(gm4, _is_red)])
	_expect(not Play.items.map_override(bg).is_empty(), "M5: the alignment is a scene override")
	_expect(JSON.stringify(Library.get_item(pid).get("meta", {})) == meta0, "M5: the library picture (record) is unchanged")
	# ---------------------------------------------------------------- M10 grid switches
	var over := var_to_str(Play.items.map_override(bg))
	var gm5 := await grab_gm("5_gm_grid_on")
	Play.items.toggle_grid_tv()
	await frames(6)
	var tv6 := await grab_tv("6_tv_grid_off")
	var gm6 := await grab_gm("6_gm_grid_still_on")
	_expect(_diff(tv4, tv6) > 50, "Grid on TV off: the TV loses the grid (%d px changed)" % _diff(tv4, tv6))
	_expect(_diff(gm5, gm6) == 0, "…the GM view keeps it (%d px changed)" % _diff(gm5, gm6))
	Play.items.toggle_grid_tv()
	await frames(6)
	var tv7 := await grab_tv("7_tv_grid_back")
	_expect(_diff(tv4, tv7) == 0, "Grid on TV back: the TV exactly as before (%d differ)" % _diff(tv4, tv7))
	_expect(var_to_str(Play.items.map_override(bg)) == over and JSON.stringify(Library.get_item(pid).get("meta", {})) == meta0, "the switches never touch the alignment")
	Play.close_player_window()
	_finish()
	Play.stop()


func _checks(tag: String, host: MapFitHost, tv0: Image) -> void:
	var tv := await grab_tv(tag + "_tv")
	var gm := await grab_gm(tag + "_gm")
	var lp := await grab_loupe(tag + "_loupe", host)
	_expect(_diff(tv0, tv) == 0, "%s: the TV is frozen (%d differ)" % [tag, _diff(tv0, tv)])
	_expect(_count(tv, _is_magenta) == 0 and _count(tv, _is_red) == 0, "%s: no gizmo / helper on the TV (magenta %d, red %d)" % [tag, _count(tv, _is_magenta), _count(tv, _is_red)])
	_expect(_count(gm, _is_magenta) > 20 and _count(gm, _is_red) > 200, "%s: gizmo + helper grid on the GM view (magenta %d, red %d)" % [tag, _count(gm, _is_magenta), _count(gm, _is_red)])
	_expect(host.loupe.shown and _count(lp, _is_magenta) == 0, "%s: loupe shown, no gizmo in it (magenta %d)" % [tag, _count(lp, _is_magenta)])


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for ch in n.get_children():
		var r := _find(ch, method)
		if r != null:
			return r
	return null


func _finish() -> void:
	var f := FileAccess.open(OUT + TYPE + "_pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures) -> %s%s_pixel.txt" % ["FAILED" if fails > 0 else "OK", fails, OUT, TYPE])
	if fails > 0:
		push_error("TEST FAIL: %d pixel checks failed, see %s%s_pixel.txt" % [fails, OUT, TYPE])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func grab_tv(tag: String) -> Image:
	await frames(4)
	OS.low_processor_usage_mode = false
	Play.get_view().queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.window.get_texture().get_image()
	img.save_png(OUT + TYPE + "_" + tag + ".png")
	return img


func grab_gm(tag: String) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.get_view().get_map_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + TYPE + "_" + tag + ".png")
	return img


func grab_loupe(tag: String, host: MapFitHost) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := host.loupe.get_viewport_node().get_texture().get_image()
	if img != null:
		img.save_png(OUT + TYPE + "_" + tag + ".png")
	return img


static func _is_red(c: Color) -> bool:
	return c.r > 0.75 and c.g < 0.3 and c.b < 0.3


static func _is_magenta(c: Color) -> bool:
	return c.r > 0.75 and c.b > 0.75 and c.g < 0.35


func _count(img: Image, f: Callable) -> int:
	if img == null:
		return -1
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			if f.call(img.get_pixel(x, y)):
				n += 1
	return n


func _diff(a: Image, b: Image) -> int:
	if a == null or b == null or a.get_size() != b.get_size():
		return -1
	var n := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) > 0.02:
				n += 1
	return n


func _expect(cond: bool, msg: String) -> void:
	var line := "%s: %s" % ["ok" if cond else "FAIL", msg]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
