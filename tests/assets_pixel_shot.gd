extends Node
## Windowed PIXEL test of wave 10 assets (needs a renderer):
##   AS_PIX_OUT=/tmp/dmc-shots-w10-assets/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w10-assets/pix/last.png 3 '{}' res://tests/assets_pixel_shot.gd
## A real running scene + the real player display (preview window); samples the player viewport and the GM view:
##  A a map picture hidden from the players (map_image.gm_only): not on the TV, the GM sees it
##  B the canvas label of a VISIBLE picture is on the TV (dark pill under it)
##  C the canvas label of a HIDDEN picture is not on the TV (the GM sees it)
##  D a mirrored map picture (flip_h) is mirrored on the TV and keeps its place
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "as-pix-floor"
var OUT := OS.get_environment("AS_PIX_OUT") if not OS.get_environment("AS_PIX_OUT").is_empty() else "/tmp/dmc-shots-w10-assets/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, Color8(120, 120, 120))
	_art("as-red", 256, 256, Color8(240, 0, 0))
	_art("as-green", 256, 256, Color8(0, 220, 0))
	_art("as-blue", 256, 256, Color8(0, 0, 255))
	var half := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	half.fill(Color8(240, 0, 0))
	half.fill_rect(Rect2i(128, 0, 128, 128), Color8(0, 0, 255))
	MapAssets.register_texture("as-half", ImageTexture.create_from_image(half))
	var doc := Model.map("Pixel AS", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	var hid := Model.map_image("as-red")     # A
	hid["id"] = "hid-img"
	hid["pos"] = [200, 200]
	hid["layer"] = "ground"
	hid["gm_only"] = true
	doc["images"].append(hid)
	var fl := Model.map_image("as-half")     # D
	fl["id"] = "flip-img"
	fl["pos"] = [1400, 200]
	fl["flip_h"] = true
	doc["images"].append(fl)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	var c := Campaigns.create_campaign("Pixel AS")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel AS", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Pix")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(10)
	Play.open_player_preview(Vector2i(1000, 600))
	await frames(6)
	Play.set_tv_mode("fit")
	await frames(6)
	if Play.window == null:
		_expect(false, "player window opened")
		_finish()
		return
	# B / C: labelled props placed during play
	var vis := Play.items.place("as-green", Vector2(800, 800), "prop")
	var gone := Play.items.place("as-blue", Vector2(1300, 800), "prop")
	Play.items.set_label(str(vis["id"]), "VISIBLE LABEL")
	Play.items.set_label(str(gone["id"]), "SECRET LABEL")
	Play.items.set_gm(str(gone["id"]), true)
	await frames(4)
	var tv := await grab("a_tv")
	var gm := await grab_gm("a_gm")
	# A
	var pa := Vector2(328, 328)
	_expect(not _is(px(tv, pa), Color8(240, 0, 0)) and _is(px(tv, pa), Color8(120, 120, 120)), "A hidden map picture is not on the TV", px(tv, pa))
	_expect(_is(gpx(gm, pa), Color8(240, 0, 0), 0.25), "A the GM sees the hidden map picture", gpx(gm, pa))
	# B / C: the label pill sits below the item's bounds (dark background, white text)
	var vb := Play.get_view().item_bounds("runtime", str(vis["id"]))
	var gb := Play.get_view().item_bounds("runtime", str(gone["id"]))
	var cell := Play.get_view().get_cell_px()
	_expect(_has_dark(tv, Vector2(vb.get_center().x, vb.end.y + cell * 0.06), cell, false), "B the label of a visible picture is on the TV")
	_expect(not _has_dark(tv, Vector2(gb.get_center().x, gb.end.y + cell * 0.06), cell, false), "C the label of a hidden picture is NOT on the TV")
	_expect(_has_dark(gm, Vector2(gb.get_center().x, gb.end.y + cell * 0.06), cell, true), "C the GM sees the hidden picture's label")
	_expect(_is(px(tv, gb.get_center()), Color8(120, 120, 120)), "C the hidden picture itself is not on the TV", px(tv, gb.get_center()))
	# D: mirrored -> the left half shows blue, the right half red; the picture stays at x 1400..1656
	var left := Vector2(1400 + 60, 264)
	var right := Vector2(1400 + 196, 264)
	_expect(_is(px(tv, left), Color8(0, 0, 255), 0.25), "D mirrored map picture: left half blue on the TV", px(tv, left))
	_expect(_is(px(tv, right), Color8(240, 0, 0), 0.25), "D mirrored map picture: right half red on the TV", px(tv, right))
	_expect(_is(px(tv, Vector2(1380, 264)), Color8(120, 120, 120)), "D it keeps its place (floor left of it)", px(tv, Vector2(1380, 264)))
	Play.close_player_window()
	_finish()
	Play.stop()


## Any clearly dark pixel (the label pill) in a small area below the anchor?
func _has_dark(img: Image, anchor: Vector2, cell: float, gm_view: bool) -> bool:
	if img == null:
		return false
	for dy in range(1, 9):
		for dx in range(-6, 7):
			var p := anchor + Vector2(dx * cell * 0.04, dy * cell * 0.04)
			var col := gpx(img, p) if gm_view else px(img, p)
			if col.r8 < 70 and col.g8 < 70 and col.b8 < 70:
				return true
	return false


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
	await frames(6)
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
	var img := Play.get_view().get_map_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + ".png")
	return img


func px(img: Image, p: Vector2) -> Color:
	var q := Vector2i(Play.window.cam.map_to_screen(p).round())
	q = q.clamp(Vector2i.ZERO, Vector2i(img.get_width() - 1, img.get_height() - 1))
	return img.get_pixelv(q)


func gpx(img: Image, p: Vector2) -> Color:
	if img == null:
		return Color(-1, -1, -1)
	var v := Play.get_view()
	var sp := v.camera.get_canvas_transform() * p
	return img.get_pixelv(Vector2i(clampi(int(sp.x), 0, img.get_width() - 1), clampi(int(sp.y), 0, img.get_height() - 1)))


static func _is(a: Color, b: Color, tol: float = 0.18) -> bool:
	return absf(a.r - b.r) < tol and absf(a.g - b.g) < tol and absf(a.b - b.b) < tol


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
