extends Node
## Windowed PIXEL test of wave 11 fitsession — everything of the "Align map …" tool is GM-only:
##   FS_PIX_OUT=/tmp/dmc-shots-w11-fitsession/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w11-fitsession/pix/last.png 3 '{}' res://tests/fitsession_pixel_shot.gd
## A real running Play scene + the real player display (preview window) + MapFitHost on Play's live MapView, gizmo in
## MAGENTA, helper grid in RED. For OFFSET, SIZE (+ Two crossings marks) and REFINE (a pull in progress):
##  * the TV shows no magenta (crosshair / cell / handle) and no red (helper grid);
##  * the GM view shows both;
##  * the loupe's viewport shows the helper grid as a hairline but never the gizmo; its camera = view zoom × k at the focus;
##  * starting the session changes no TV pixel (before any drag); after Cancel the GM view is clean again.
## Bar and loupe are Controls of the GM window (never part of the TV window's image). Results: <OUT>pixel.txt.

const PIC := "fs-pix-pic"
const MAGENTA := Color(1, 0, 1, 1)
const RED := Color(1, 0, 0, 1)
var OUT := OS.get_environment("FS_PIX_OUT") if not OS.get_environment("FS_PIX_OUT").is_empty() else "/tmp/dmc-shots-w11-fitsession/pix/"
var lines := PackedStringArray()
var fails := 0


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	var hs: GDScript = load("res://tests/fitsession_host.gd")
	var pic: Image = hs.call("make_picture", "square", Vector2(80, 92), Vector2(23, 31), Vector2i(1600, 1200), false)
	MapAssets.register_texture(PIC, ImageTexture.create_from_image(pic))
	var doc := Model.map("Pixel FS", 2000, 1400)
	var im := Model.map_image(PIC)
	MapFit.set_factor(im, Vector2(1.16, 1.16))
	im["pos"] = [80.0, 60.0]
	doc["images"].append(im)
	doc["grid"]["visible"] = true
	doc["grid"]["px"] = 100.0
	doc["fog"]["enabled"] = false
	var pc := Model.token("Party")
	pc["kind"] = "marker"
	pc["pos"] = [1950, 1350]
	doc["tokens"].append(pc)
	var c := Campaigns.create_campaign("Pixel FS")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel FS", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Pix")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(10)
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
	await frames(3)
	var ui: Control = v.get_parent() as Control if v.get_parent() is Control else v
	var img_d: Dictionary = Play.active_map()["images"][0]
	# the TV framing settles a few frames after the window opened: wait until two grabs agree
	var tv0 := await grab("0_tv_before")
	for i in 10:
		await frames(10)
		var again := await grab("0_tv_before")
		var d := _diff(tv0, again)
		tv0 = again
		if d == 0:
			break
	# --- start
	var sess := MapFitSession.new()
	sess.begin({"kind": "image", "id": str(img_d["id"])}, img_d, Vector2(1600, 1200), v.get_grid(),
		{"view_rect": v.get_view_rect(), "px": v.get_px_size(), "loupe_zoom": 3})
	var host := MapFitHost.open(v, sess, ui, {"color": MAGENTA, "helper_color": RED})
	await frames(6)
	var tv1 := await grab("1_tv_offset")
	_expect(_diff(tv0, tv1) == 0, "starting the session changes no TV pixel (%d differ)" % _diff(tv0, tv1))
	await _step_checks("1_offset", host)
	# --- SIZE with Two crossings marks
	sess.next()
	sess.set_two_mode(true)
	sess.press(sess.crosshair + Vector2(-140, 60))
	sess.release(sess.crosshair + Vector2(-140, 60))
	sess.motion(sess.crosshair + Vector2(160, 160))
	await frames(4)
	await _step_checks("2_size_two", host)
	sess.set_two_mode(false)
	# --- REFINE with a pull in progress
	sess.next()
	sess.motion(sess.crosshair + Vector2(300, 220))
	var h := sess.handle_map()
	sess.press(h)
	sess.motion(h + Vector2(4, -7))
	await frames(4)
	await _step_checks("3_refine", host)
	near_cam(host, sess)
	sess.release(h + Vector2(4, -7))
	# --- cancel: clean again, the map file never written
	var hash0 := FileAccess.get_sha256(Library.doc_path(str(item["id"])))
	sess.cancel()
	await frames(6)
	var gm := await grab_gm("4_gm_after")
	_expect(_count(gm, _is_magenta) == 0, "after Cancel: no gizmo on the GM view (%d)" % _count(gm, _is_magenta))
	_expect(_count(gm, _is_red) == 0, "after Cancel: no helper grid on the GM view (%d)" % _count(gm, _is_red))
	var tv2 := await grab("4_tv_after")
	_expect(_diff(tv0, tv2) == 0, "after Cancel the TV is exactly as before (%d differ)" % _diff(tv0, tv2))
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "the map file was never written")
	Play.close_player_window()
	_finish()
	Play.stop()


func _step_checks(tag: String, host: MapFitHost) -> void:
	var tv := await grab(tag + "_tv")
	var gm := await grab_gm(tag + "_gm")
	var lp := await grab_loupe(tag + "_loupe", host)
	_expect(_count(tv, _is_magenta) == 0, "%s: no gizmo on the TV (magenta px %d)" % [tag, _count(tv, _is_magenta)])
	_expect(_count(tv, _is_red) == 0, "%s: no helper grid on the TV (red px %d)" % [tag, _count(tv, _is_red)])
	_expect(_count(gm, _is_magenta) > 20, "%s: gizmo on the GM view (magenta px %d)" % [tag, _count(gm, _is_magenta)])
	_expect(_count(gm, _is_red) > 200, "%s: helper grid on the GM view (red px %d)" % [tag, _count(gm, _is_red)])
	_expect(host.loupe.shown, "%s: loupe shown" % tag)
	_expect(_count(lp, _is_magenta) == 0, "%s: the gizmo is not in the loupe (magenta px %d)" % [tag, _count(lp, _is_magenta)])
	_expect(_count(lp, _is_red) > 20, "%s: helper grid in the loupe (red px %d)" % [tag, _count(lp, _is_red)])
	_expect(_max_run(lp, _is_red) <= 5, "%s: hairline in the loupe (widest red run %d px)" % [tag, _max_run(lp, _is_red)])


func near_cam(host: MapFitHost, sess: MapFitSession) -> void:
	var l := host.loupe
	var cam: MapCamera = l.get_viewport_node().get_child(0)
	_expect(cam.get_center().distance_to(sess.loupe_focus()) < 0.01, "the loupe camera looks at the focus (the handle)")
	_expect(absf(cam.get_zoom_factor() - Play.get_view().get_zoom() * sess.loupe_zoom) < 0.0001, "loupe zoom = view zoom × %d" % sess.loupe_zoom)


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


func grab(tag: String) -> Image:
	await frames(4)
	OS.low_processor_usage_mode = false
	Play.get_view().queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.window.player_viewport().get_texture().get_image()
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


## widest horizontal run of matching pixels over several rows (vertical lines → the line thickness)
func _max_run(img: Image, f: Callable) -> int:
	var best := 0
	for y in range(img.get_height() / 4, img.get_height() * 3 / 4, 7):
		var run := 0
		for x in img.get_width():
			if f.call(img.get_pixel(x, y)):
				run += 1
			else:
				if run < img.get_width() / 3:   # a horizontal line along the row is not a thickness
					best = maxi(best, run)
				run = 0
	return best


func _expect(cond: bool, msg: String) -> void:
	var line := "%s: %s" % ["ok" if cond else "FAIL", msg]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
