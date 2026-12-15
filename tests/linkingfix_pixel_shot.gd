extends Node
## Windowed PIXEL test of wave 10 linking-fix (D12 — copies of GM-only-layer items never reach the TV):
##   LF_PIX_OUT=/tmp/dmc-shots-w10-linking-fix/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w10-linking-fix/pix/last.png 3 '{}' res://tests/linkingfix_pixel_shot.gd
## A real running scene + the real player display (preview window); samples the player viewport and the GM view:
##  0 control: the map object on the GM-only sub-layer "gm" is not on the TV
##  1 Play copy + paste of that object: not on the TV, the GM sees it dimmed
##  2 an editor copy of a "GM only" sub-layer object (MapEditorView.copy_selection marks) pasted in Play: not on the TV
##  3 a raw editor clipboard entry (no marks, sub-layer "gm" of this map) pasted in Play: not on the TV
##  4 Play "Duplicate as a scene picture" of the GM-layer object: not on the TV
##  5 control: a copy of a normal map object IS on the TV at full colour
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "lf-pix-floor"
const GRAY := Color8(120, 120, 120)
const BLUE := Color8(0, 0, 255)
var OUT := "/tmp/dmc-shots-w10-linking-fix/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func run() -> void:
	if not OS.get_environment("LF_PIX_OUT").is_empty():
		OUT = OS.get_environment("LF_PIX_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, GRAY)
	_art("lf-blue", 256, 256, BLUE)
	var doc := Model.map("Pixel LF", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	var gm_obj := Model.map_object("lf-blue")
	gm_obj["id"] = "lf-gm"
	gm_obj["pos"] = [650, 250]
	gm_obj["layer"] = "gm"
	doc["objects"].append(gm_obj)
	var plain := Model.map_object("lf-blue")
	plain["id"] = "lf-plain"
	plain["pos"] = [1650, 250]
	plain["layer"] = "objects"
	doc["objects"].append(plain)
	var pc := Model.token("Party")
	pc["id"] = "lf-pc"
	pc["kind"] = "marker"
	pc["pos"] = [1850, 1050]
	doc["tokens"].append(pc)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	var c := Campaigns.create_campaign("Pixel LF")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel LF", {"doc": doc})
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
	var v := Play.get_view()
	var spots := {}
	# 1) Play copy + paste of the GM-only sub-layer object
	MapClipboard.clear()
	Play.items.copy_entries([{"kind": "object", "id": "lf-gm"}])
	spots["1 Play copy+paste"] = _pos(Play.items.paste_at(Vector2(350, 750)))
	# 2) editor copy (copy_selection marks the entry)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(800, 600)
	await frames(2)
	ed.create_map("Pixel LF editor", 20, 12, 100.0)
	await frames(2)
	var eo := Model.map_object("lf-blue")
	eo["id"] = "lf-ed"
	eo["pos"] = [450, 450]
	eo["layer"] = "gm"
	ed.add_items("", [{"kind": "object", "item": eo}], false)
	ed.select([{"kind": "object", "id": "lf-ed"}])
	ed.copy_selection()
	ed.queue_free()
	spots["2 editor copy pasted in Play"] = _pos(Play.items.paste_at(Vector2(850, 750)))
	# 3) raw editor entry without marks
	var raw := Model.map_object("lf-blue")
	raw["pos"] = [100, 100]
	raw["layer"] = "gm"
	raw["clip_frame"] = "prop"
	MapClipboard.put([{"kind": "object", "item": raw}], "editor", v.get_cell_px())
	spots["3 raw editor entry pasted in Play"] = _pos(Play.items.paste_at(Vector2(1350, 750)))
	# 4) Play duplicate of the GM-only object
	spots["4 Play duplicate"] = _pos(Play.items.duplicate_entries([{"kind": "object", "id": "lf-gm"}]))
	# 5) control: copy of a plain object
	MapClipboard.clear()
	Play.items.copy_entries([{"kind": "object", "id": "lf-plain"}])
	var ctrl := _pos(Play.items.paste_at(Vector2(1650, 1000)))
	await frames(6)
	var tv := await grab("lf_tv")
	var gm := await grab_gm("lf_gm")
	_expect(_is(px(tv, Vector2(650, 250)), GRAY), "0 control: the GM-only sub-layer original is not on the TV", px(tv, Vector2(650, 250)))
	for k: String in spots:
		var p: Vector2 = spots[k]
		_expect(p != Vector2.INF, "%s: something was pasted" % k)
		if p == Vector2.INF:
			continue
		_expect(_is(px(tv, p), GRAY), "%s: not on the TV" % k, px(tv, p))
		var g := gpx(gm, p)
		_expect(g.b > 0.25 and g.b < 0.95 and not _is(g, BLUE), "%s: the GM sees it dimmed" % k, g)
	_expect(ctrl != Vector2.INF and _is(px(tv, ctrl), BLUE), "5 control: a copy of a normal object is on the TV", px(tv, ctrl))
	lines.append("spots %s, control %s" % [str(spots), ctrl])
	Play.close_player_window()
	_finish()
	Play.stop()


func _pos(made: Array) -> Vector2:
	if made.is_empty():
		return Vector2.INF
	return Store.v2(Play.items.find(str((made[0] as Dictionary)["id"])).get("pos"))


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
