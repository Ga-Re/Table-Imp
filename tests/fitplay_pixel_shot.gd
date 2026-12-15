extends Node
## Windowed PIXEL test of wave 11 fitplay — "Align map …" in Play is GM-only and the TV is frozen meanwhile (M7):
##   FP_PIX_OUT=/tmp/dmc-shots-w11-fitplay/pix/ tools/shot.sh play /tmp/dmc-shots-w11-fitplay/pix/last.png 3 '{}' res://tests/fitplay_pixel_shot.gd
## The REAL play view (its PlayTools / PlayFit, entry Play.start_align) + the real player display (preview window); the
## session's gizmo is recoloured MAGENTA, its helper grid RED, the map grid is GREEN. Checks on the whole TV WINDOW image
## (what the players see, incl. the freeze picture):
##  * A  during the session the TV window is frozen (Play.window.is_frozen) without the GM's Freeze flag; its pixels do not
##       change while the picture is dragged / scaled / pulled (players never see the map jump); no magenta / red on it;
##       the GM view has gizmo + helper grid, the loupe the helper grid but never the gizmo;
##  * Done: the TV is live again and shows the aligned picture; nothing of the tool on the TV or the GM view; the map
##       file was never written;
##  * B  the GM's own Freeze before the session: frozen during and after (Cancel), exactly the GM's picture; Freeze off →
##       live again;
##  * C  grid switches: "Grid on TV" off → no grid on the TV, the GM keeps it; "Show grid" off → no grid anywhere.
## Results: <OUT>pixel.txt.

const MAGENTA := Color(1, 0, 1, 1)
const RED := Color(1, 0, 0, 1)
var OUT := OS.get_environment("FP_PIX_OUT") if not OS.get_environment("FP_PIX_OUT").is_empty() else "/tmp/dmc-shots-w11-fitplay/pix/"
var lines := PackedStringArray()
var fails := 0


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var hs: GDScript = load("res://tests/fitsession_host.gd")
	var pic: Image = hs.call("make_picture", "square", Vector2(80, 92), Vector2(23, 31), Vector2i(1600, 1200), false)
	var path := App.ws("fp-pix.png")
	pic.save_png(path)
	var item_pic := Library.import_file(path, {"category": "map_image"})
	var doc := Model.map("Pixel FP", 2000, 1400)
	var im := Model.map_image(str(item_pic["id"]))
	im["id"] = "bg"
	im["background"] = true
	MapFit.set_factor(im, Vector2(1.1, 1.1))
	im["pos"] = [40.0, 40.0]
	doc["images"].append(im)
	doc["grid"]["visible"] = true
	doc["grid"]["px"] = 100.0
	doc["grid"]["color"] = "#00ff00"
	doc["grid"]["opacity"] = 1.0
	doc["grid"]["line_width"] = 4.0
	doc["fog"]["enabled"] = false
	var pc := Model.token("Party")
	pc["kind"] = "marker"
	pc["pos"] = [1950, 1350]
	doc["tokens"].append(pc)
	var c := Campaigns.create_campaign("Pixel FP")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel FP", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Pix")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(10)
	var pv: Control = _find(get_tree().root, "align_bar")
	if pv == null:
		_expect(false, "play view found")
		_finish()
		return
	var tools: PlayTools = pv.get("tools")
	Play.open_player_preview(Vector2i(1000, 700))
	await frames(6)
	Play.set_tv_mode("fit")
	await frames(6)
	if Play.window == null:
		_expect(false, "player window opened")
		_finish()
		return
	var v := Play.get_view()
	v.camera.fit_rect(v.get_map_rect())
	var hash0 := FileAccess.get_sha256(Library.doc_path(str(item["id"])))
	var tv0 := await grab_tv("0_tv_before")
	for i in 10:
		await frames(10)
		var again := await grab_tv("0_tv_before")
		var d := _diff(tv0, again)
		tv0 = again
		if d == 0:
			break
	_expect(_count(tv0, _is_green) > 200, "the map grid is on the TV before (green px %d)" % _count(tv0, _is_green))
	# ---------------------------------------------------------------- A  the session
	_expect(bool(Play.start_align("image", "bg")) and tools.fit_running(), "A Align map … starts through Play.start_align (%s; image node %s)" % [str(tools.fit.preflight("image", "bg")), str(v.get_item_node("image", "bg"))])
	var host := tools.fit.host
	host.gizmo_color = MAGENTA
	host.helper_color = RED
	host.call("_apply_helper")
	host.gizmo.queue_redraw()
	var sess := tools.fit.session
	await frames(6)
	_expect(Play.window.is_frozen() and not bool(Play.tv["freeze"]), "A the TV window is frozen, the GM's Freeze flag untouched")
	var tv1 := await grab_tv("1_tv_start")
	_expect(_diff(tv0, tv1) == 0, "A starting changes no TV pixel (%d differ)" % _diff(tv0, tv1))
	# OFFSET drag: the GM's picture moves, the TV not
	sess.press(sess.crosshair + Vector2(10, 10))
	sess.motion(sess.crosshair + Vector2(70, 50))
	sess.release(sess.crosshair + Vector2(70, 50))
	await frames(4)
	await _checks("1_offset", host, tv0)
	sess.next()
	sess.magnify(1.08)
	await frames(4)
	await _checks("2_size", host, tv0)
	sess.next()
	sess.motion(sess.crosshair + Vector2(300, 220))
	var h := sess.handle_map()
	sess.press(h)
	sess.motion(h + Vector2(5, -8))
	await frames(4)
	await _checks("3_refine", host, tv0)
	sess.release(h + Vector2(5, -8))
	tools.fit.done()
	await frames(10)
	_expect(not Play.window.is_frozen() and not Play.is_tv_held(), "A Done: the TV is live again")
	var tv4 := await grab_tv("4_tv_done")
	_expect(_diff(tv0, tv4) > 100, "A Done: the TV shows the aligned picture (%d px changed)" % _diff(tv0, tv4))
	_expect(_count(tv4, _is_magenta) == 0 and _count(tv4, _is_red) == 0, "A Done: nothing of the tool on the TV")
	var gm4 := await grab_gm("4_gm_done")
	_expect(_count(gm4, _is_magenta) == 0 and _count(gm4, _is_red) == 0, "A Done: the GM view is clean again (magenta %d, red %d)" % [_count(gm4, _is_magenta), _count(gm4, _is_red)])
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "A the map file was never written")
	# ---------------------------------------------------------------- B  the GM's own Freeze before the session
	Play.set_freeze(true)
	await frames(6)
	var tvf := await grab_tv("5_tv_gm_freeze")
	_expect(bool(Play.start_align("image", "bg")), "B a session while the GM's Freeze is on")
	sess = tools.fit.session
	sess.press(sess.crosshair)
	sess.motion(sess.crosshair + Vector2(-90, 30))
	sess.release(sess.crosshair + Vector2(-90, 30))
	await frames(4)
	var tvg := await grab_tv("6_tv_gm_freeze_drag")
	_expect(_diff(tvf, tvg) == 0, "B frozen on the GM's picture while aligning (%d differ)" % _diff(tvf, tvg))
	tools.fit.cancel()
	await frames(6)
	_expect(Play.window.is_frozen() and bool(Play.tv["freeze"]), "B after Cancel the GM's Freeze is still on")
	var tvh := await grab_tv("7_tv_gm_freeze_after")
	_expect(_diff(tvf, tvh) == 0, "B exactly the GM's frozen picture (%d differ)" % _diff(tvf, tvh))
	Play.set_freeze(false)
	await frames(6)
	_expect(not Play.window.is_frozen(), "B Freeze off → live")
	# ---------------------------------------------------------------- C  grid switches
	Play.items.toggle_grid_tv()
	await frames(6)
	var tvc := await grab_tv("8_tv_grid_off")
	var gmc := await grab_gm("8_gm_grid_on")
	_expect(_count(tvc, _is_green) == 0, "C Grid on TV off: no grid on the TV (green px %d)" % _count(tvc, _is_green))
	_expect(_count(gmc, _is_green) > 200, "C … the GM keeps it (green px %d)" % _count(gmc, _is_green))
	Play.items.toggle_grid_tv()
	Play.items.toggle_grid()
	await frames(6)
	var tvd := await grab_tv("9_tv_hidden")
	var gmd := await grab_gm("9_gm_hidden")
	_expect(_count(tvd, _is_green) == 0 and _count(gmd, _is_green) == 0, "C Show grid off: no grid anywhere (TV %d, GM %d)" % [_count(tvd, _is_green), _count(gmd, _is_green)])
	Play.items.toggle_grid()
	await frames(6)
	var tve := await grab_tv("10_tv_back")
	_expect(_count(tve, _is_green) > 200, "C back on (green px %d)" % _count(tve, _is_green))
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "C the map file is still unchanged")
	Play.close_player_window()
	_finish()
	Play.stop()


func _checks(tag: String, host: MapFitHost, tv0: Image) -> void:
	var tv := await grab_tv(tag + "_tv")
	var gm := await grab_gm(tag + "_gm")
	var lp := await grab_loupe(tag + "_loupe", host)
	_expect(_diff(tv0, tv) == 0, "%s: the TV is frozen on the picture before the session (%d differ)" % [tag, _diff(tv0, tv)])
	_expect(_count(tv, _is_magenta) == 0, "%s: no gizmo on the TV (magenta px %d)" % [tag, _count(tv, _is_magenta)])
	_expect(_count(tv, _is_red) == 0, "%s: no helper grid on the TV (red px %d)" % [tag, _count(tv, _is_red)])
	_expect(_count(gm, _is_magenta) > 20, "%s: gizmo on the GM view (magenta px %d)" % [tag, _count(gm, _is_magenta)])
	_expect(_count(gm, _is_red) > 200, "%s: helper grid on the GM view (red px %d)" % [tag, _count(gm, _is_red)])
	_expect(host.loupe.shown, "%s: loupe shown" % tag)
	_expect(_count(lp, _is_magenta) == 0, "%s: no gizmo in the loupe (magenta px %d)" % [tag, _count(lp, _is_magenta)])


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for ch in n.get_children():
		var r := _find(ch, method)
		if r != null:
			return r
	return null


func _finish() -> void:
	var f := FileAccess.open(OUT + "pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures) -> %spixel.txt" % ["FAILED" if fails > 0 else "OK", fails, OUT])
	if fails > 0:
		push_error("TEST FAIL: %d pixel checks failed, see %spixel.txt" % [fails, OUT])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## The whole player window (what the players see: the map viewport or the freeze picture over it).
func grab_tv(tag: String) -> Image:
	await frames(4)
	OS.low_processor_usage_mode = false
	Play.get_view().queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.window.get_texture().get_image()
	img.save_png(OUT + tag + ".png")
	return img


func grab_gm(tag: String) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.get_view().get_map_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + ".png")
	return img


func grab_loupe(tag: String, host: MapFitHost) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := host.loupe.get_viewport_node().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + ".png")
	return img


static func _is_red(c: Color) -> bool:
	return c.r > 0.75 and c.g < 0.3 and c.b < 0.3


static func _is_magenta(c: Color) -> bool:
	return c.r > 0.75 and c.b > 0.75 and c.g < 0.35


static func _is_green(c: Color) -> bool:
	return c.g > 0.7 and c.r < 0.35 and c.b < 0.35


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
