extends Node
## Windowed PIXEL test of wave 11 fitcore — the alignment helper grid and the tool layer are GM-only:
##   FC_PIX_OUT=/tmp/dmc-shots-w11-fitcore/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w11-fitcore/pix/last.png 3 '{}' res://tests/fitcore_pixel_shot.gd
## A real running scene + the real player display (preview window) + a LOUPE-mask viewport (MapView.LOUPE_MASK, 3×):
##  A helper grid (red) + a tool-layer gizmo (magenta cross): on the GM view; NEVER on the TV; the gizmo never in the loupe
##  B the helper grid in the loupe is a hairline (its lines are not 3× thick); with in_loupe = false it is not in the loupe
##  C square / hex_h / hex_v / iso helper lines are drawn where MapGeo says (line pixel red, cell centre not)
##  D the map grid keeps showing on the TV while the helper is on; Play's grid override (tv_visible off) removes it from
##    the TV only; doc.grid is never written; the map file is never written
## Every result line goes to <OUT>pixel.txt; failures are printed as "TEST FAIL …".

const FLOOR := "fc-pix-floor"
const GRAY := Color8(120, 120, 120)
const RED := Color(1, 0, 0, 1)
var OUT := OS.get_environment("FC_PIX_OUT") if not OS.get_environment("FC_PIX_OUT").is_empty() else "/tmp/dmc-shots-w11-fitcore/pix/"
var lines := PackedStringArray()
var fails := 0
var _loupe: SubViewport
var _lcam: MapCamera


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	var fimg := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	fimg.fill(GRAY)
	MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(fimg))
	var doc := Model.map("Pixel FC", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["stretch"] = [1.0, 1200.0 / 2000.0]
	doc["images"].append(im)
	doc["grid"]["visible"] = false
	doc["grid"]["px"] = 100.0
	doc["fog"]["enabled"] = false
	var pc := Model.token("Party")
	pc["kind"] = "marker"
	pc["pos"] = [1950, 1150]
	doc["tokens"].append(pc)
	var c := Campaigns.create_campaign("Pixel FC")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel FC", {"doc": doc})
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
	var hash0 := FileAccess.get_sha256(Library.doc_path(str(item["id"])))
	var v := Play.get_view()
	v.camera.fit_rect(v.get_map_rect())
	# the loupe-mask viewport: same world, LOUPE_MASK, 3× the GM zoom around (550, 450)
	_loupe = SubViewport.new()
	_loupe.size = Vector2i(300, 300)
	_loupe.disable_3d = true
	_loupe.world_2d = v.get_map_world()
	_loupe.canvas_cull_mask = MapView.LOUPE_MASK
	_loupe.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_loupe)
	_lcam = MapCamera.new()
	_loupe.add_child(_lcam)
	_lcam.make_current()
	await frames(2)
	_lcam.set_view(Vector2(550, 450), v.camera.get_zoom_factor() * 3.0)
	# A: helper grid (red, square) + a tool gizmo (magenta cross over (950, 650))
	var gz := MapDrawNode.new()
	gz.material = MapView.unshaded_material()
	gz.draw_fn = func(ci: CanvasItem) -> void:
		ci.draw_line(Vector2(850, 650), Vector2(1050, 650), Color(1, 0, 1), 16.0)
		ci.draw_line(Vector2(950, 550), Vector2(950, 750), Color(1, 0, 1), 16.0)
	v.tool_overlay.add_child(gz)
	gz.queue_redraw()
	v.set_grid_helper(true, {"color": RED, "width_px": 2.0})
	await frames(4)
	var tv := await grab("a_tv")
	var gm := await grab_gm("a_gm")
	var lp := await grab_loupe("a_loupe")
	_expect(_count(tv, _is_red) == 0, "A helper grid is not on the TV (red px %d)" % _count(tv, _is_red))
	_expect(_count(tv, _is_magenta) == 0, "A tool gizmo is not on the TV (magenta px %d)" % _count(tv, _is_magenta))
	_expect(_count(gm, _is_red) > 500, "A helper grid is on the GM view (red px %d)" % _count(gm, _is_red))
	_expect(_is(gpx(gm, Vector2(950, 650)), Color(1, 0, 1), 0.2), "A tool gizmo is on the GM view", gpx(gm, Vector2(950, 650)))
	_expect(_count(lp, _is_magenta) == 0, "A tool gizmo is not in the loupe-mask viewport (magenta px %d)" % _count(lp, _is_magenta))
	_expect(_count(lp, _is_red) > 50, "B helper grid is in the loupe (red px %d)" % _count(lp, _is_red))
	var run := _max_run(lp, _is_red)
	_expect(run <= 5, "B hairline in the loupe: widest red run %d px at 3×" % run)
	v.set_grid_helper(true, {"color": RED, "width_px": 2.0, "in_loupe": false})
	await frames(3)
	var lp2 := await grab_loupe("b_loupe_tool")
	var gm2 := await grab_gm("b_gm_tool")
	_expect(_count(lp2, _is_red) == 0, "B helper on the tool layer: not in the loupe (red px %d)" % _count(lp2, _is_red))
	_expect(_count(gm2, _is_red) > 500, "B helper on the tool layer: still on the GM view (red px %d)" % _count(gm2, _is_red))
	# C: every grid type draws its lines where MapGeo says
	for t: String in ["square", "hex_h", "hex_v", "iso"]:
		var g: Dictionary = Play.active_map()["grid"]
		g["type"] = t
		g["offset"] = [200.0, 200.0]
		v.update_grid()
		v.set_grid_helper(true, {"color": RED, "width_px": 3.0})
		await frames(3)
		var gi := await grab_gm("c_gm_" + t)
		var cell := MapGeo.cell_of(Vector2(640, 520), g)
		var cc := MapGeo.cell_center(cell, g)
		var poly := MapGeo.cell_polygon(cell, g)
		var edge := (poly[0] + poly[1]) * 0.5
		_expect(_near_red(gi, edge), "C %s: a helper line on the cell edge %s" % [t, str(edge)], gpx(gi, edge))
		_expect(not _is_red(gpx(gi, cc)), "C %s: no line at the cell centre %s" % [t, str(cc)], gpx(gi, cc))
		var tvi := await grab("c_tv_" + t)
		_expect(_count(tvi, _is_red) == 0, "C %s: nothing of it on the TV" % t)
	# D: the map grid (black) stays on the TV while the helper is on; the override takes it off the TV only
	var g2: Dictionary = Play.active_map()["grid"]
	g2["type"] = "square"
	g2["offset"] = [0.0, 0.0]
	g2["visible"] = true
	g2["opacity"] = 0.9
	g2["line_width"] = 8.0
	v.update_grid()
	var before: Dictionary = g2.duplicate(true)
	await frames(3)
	var tvd := await grab("d_tv_grid")
	var gmd := await grab_gm("d_gm_grid")
	var on_line := Vector2(1300, 450)
	_expect(_dark(px(tvd, on_line)), "D the map grid still shows on the TV while the helper is on", px(tvd, on_line))
	_expect(not _dark(gpx(gmd, on_line)), "D the GM view does not draw it a second time (helper instead)", gpx(gmd, on_line))
	v.set_grid_override({"tv_visible": false})
	await frames(3)
	var tve := await grab("d_tv_override")
	_expect(not _dark(px(tve, on_line)), "D grid override 'not on the TV': gone from the TV", px(tve, on_line))
	v.set_grid_helper(false)
	await frames(3)
	var gme := await grab_gm("d_gm_override")
	_expect(_dark(gpx(gme, on_line)), "D … but the GM still sees the map grid", gpx(gme, on_line))
	_expect(g2 == before, "D doc.grid never written by helper / override")
	v.set_grid_override({})
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "the map file was never written")
	gz.queue_free()
	Play.close_player_window()
	_finish()
	Play.stop()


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


func grab_loupe(tag: String) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := _loupe.get_texture().get_image()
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
	var sp := Play.get_view().camera.get_canvas_transform() * p
	return img.get_pixelv(Vector2i(clampi(int(sp.x), 0, img.get_width() - 1), clampi(int(sp.y), 0, img.get_height() - 1)))


func _near_red(img: Image, p: Vector2) -> bool:
	var sp := Play.get_view().camera.get_canvas_transform() * p
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var q := Vector2i(clampi(int(sp.x) + dx, 0, img.get_width() - 1), clampi(int(sp.y) + dy, 0, img.get_height() - 1))
			if _is_red(img.get_pixelv(q)):
				return true
	return false


static func _is_red(c: Color) -> bool:
	return c.r > 0.75 and c.g < 0.35 and c.b < 0.35


static func _is_magenta(c: Color) -> bool:
	return c.r > 0.75 and c.b > 0.75 and c.g < 0.35


static func _dark(c: Color) -> bool:
	return c.r < 0.3 and c.g < 0.3 and c.b < 0.3


func _count(img: Image, f: Callable) -> int:
	if img == null:
		return -1
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			if f.call(img.get_pixel(x, y)):
				n += 1
	return n


## widest run of matching pixels along the loupe's middle row (a cell-centre row: it crosses only VERTICAL lines, so
## a run = the line thickness)
func _max_run(img: Image, f: Callable) -> int:
	var best := 0
	var y := img.get_height() / 2
	var run := 0
	for x in img.get_width():
		if f.call(img.get_pixel(x, y)):
			run += 1
			best = maxi(best, run)
		else:
			run = 0
	return best


static func _is(a: Color, b: Color, tol: float = 0.18) -> bool:
	return absf(a.r - b.r) < tol and absf(a.g - b.g) < tol and absf(a.b - b.b) < tol


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
