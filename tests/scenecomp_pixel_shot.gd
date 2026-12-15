extends Node
## Windowed PIXEL test of wave 12 (KEY scene): a scene's OWN changes (overlay on the map file) on the TV.
##   SCP_OUT=/tmp/dmc-shots-w12-scene/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w12-scene/pix/last.png 3 '{}' res://tests/scenecomp_pixel_shot.gd
## One map file, two scenes. Scene B has no changes (control), scene A builds on it: removes the blue map object, adds a
## red object, adds a GM-only yellow object, adds a white light and a wall. Sampled on the player window + the GM view:
##  A  scene B (control): the map file's blue object is on the TV, nothing of scene A
##  B  scene A: the removed blue object is NOT on the TV, the added red one IS, the GM-only yellow one is NOT (the GM sees it
##     semi-transparent), the untouched green map object is
##  C  scene A in darkness: the scene's light lights the floor on the TV; the scene's wall keeps its far side dark
##  D  the map file was never written
## Failures: "TEST FAIL …"; every line goes to <OUT>pixel.txt.

const FLOOR := "scp-floor"
const GRAY := Color8(120, 120, 120)
var OUT := OS.get_environment("SCP_OUT") if not OS.get_environment("SCP_OUT").is_empty() else "/tmp/dmc-shots-w12-scene/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func _obj(asset: String, id: String, pos: Vector2) -> Dictionary:
	var o := Model.map_object(asset)
	o["id"] = id
	o["pos"] = Store.arr(pos)
	o["layer"] = "objects"
	o["scale"] = 2.0
	return o


func _find(doc: Dictionary, key: String, id: String) -> Dictionary:
	for it: Variant in doc.get(key, []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
			return it
	return {}


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, GRAY)
	_art("scp-blue", 256, 256, Color8(0, 0, 255))
	_art("scp-green", 256, 256, Color8(0, 220, 0))
	_art("scp-red", 256, 256, Color8(240, 0, 0))
	_art("scp-yellow", 256, 256, Color8(240, 220, 0))
	var doc := Model.map("Pixel scene", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	doc["objects"] = [_obj("scp-blue", "pb", Vector2(300, 300)), _obj("scp-green", "pg", Vector2(700, 300))]
	var pc := Model.token("Party")
	pc["id"] = "scp-pc"
	pc["kind"] = "marker"
	pc["pos"] = [1850, 1150]
	doc["tokens"].append(pc)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	var c := Campaigns.create_campaign("Pixel scene")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel scene", {"doc": doc})
	var mid := str(item["id"])
	var sa := Campaigns.create_scene(str(c["id"]), str(s["id"]), "With changes")
	sa["map_id"] = mid
	Campaigns.save_scene(sa)
	var sb := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Map as it is")
	sb["map_id"] = mid
	Campaigns.save_scene(sb)
	# scene A's overlay (as the scene editor writes it)
	var sdir := Campaigns.scene_dir(sa)
	var cc := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var d: Dictionary = cc["doc"]
	(d["objects"] as Array).assign((d["objects"] as Array).filter(func(o: Dictionary) -> bool: return str(o["id"]) != "pb"))
	(d["objects"] as Array).append(_obj("scp-red", "pr", Vector2(1100, 300)))
	var gm := _obj("scp-yellow", "py", Vector2(1500, 300))
	gm["gm_only"] = true
	(d["objects"] as Array).append(gm)
	var l := Model.light()
	l["id"] = "lx"
	l["pos"] = [1000.0, 850.0]
	l["bright"] = 3.0
	l["dim"] = 4.0
	l["color"] = "#ffffff"
	(d["lights"] as Array).append(l)
	var w := Model.wall()
	w["id"] = "wx"
	w["points"] = [[1250.0, 550.0], [1250.0, 1150.0]]
	(d["walls"] as Array).append(w)
	MapOverlay.save_file(sdir, MapOverlay.diff(cc["base"], d, {"scene_dir": sdir, "base_id": mid}))
	var hash0 := FileAccess.get_sha256(Library.doc_path(mid))
	# A: scene B (control)
	Play.start_scene(Campaigns.find_scene(str(sb["id"])))
	await frames(10)
	Play.open_player_preview(Vector2i(1000, 600))
	await frames(6)
	Play.set_tv_mode("fit")
	await frames(6)
	if Play.window == null:
		_expect(false, "player window opened")
		_finish()
		return
	var tv0 := await grab("a_tv_scene_b")
	_expect(_is(px(tv0, Vector2(300, 300)), Color8(0, 0, 255)), "A control: the map file's blue object is on the TV", px(tv0, Vector2(300, 300)))
	_expect(_is(px(tv0, Vector2(1100, 300)), GRAY), "A control: scene A's red object is not in scene B", px(tv0, Vector2(1100, 300)))
	# B: scene A
	Play.start_scene(Campaigns.find_scene(str(sa["id"])))
	await frames(10)
	Play.set_tv_mode("fit")
	await frames(6)
	var tv := await grab("b_tv_scene_a")
	var gmi := await grab_gm("b_gm_scene_a")
	_expect(_is(px(tv, Vector2(300, 300)), GRAY), "B the object the scene removed is not on the TV", px(tv, Vector2(300, 300)))
	_expect(_is(px(tv, Vector2(700, 300)), Color8(0, 220, 0)), "B the untouched map object is on the TV", px(tv, Vector2(700, 300)))
	_expect(_is(px(tv, Vector2(1100, 300)), Color8(240, 0, 0)), "B the object the scene added is on the TV", px(tv, Vector2(1100, 300)))
	_expect(_is(px(tv, Vector2(1500, 300)), GRAY), "B the scene's GM-only object is not on the TV", px(tv, Vector2(1500, 300)))
	_expect(_is(gpx(gmi, Vector2(1500, 300)), Color8(180, 170, 60), 0.12), "B the GM sees the GM-only object semi-transparent", gpx(gmi, Vector2(1500, 300)))
	_expect(_is(gpx(gmi, Vector2(1100, 300)), Color8(240, 0, 0)), "B the GM sees the added object", gpx(gmi, Vector2(1100, 300)))
	# C: darkness — only the scene's light lights the floor; the scene's wall keeps its far side dark
	Play.set_darkness(1.0)
	Play.set_global_light(false)
	await frames(6)
	var tv2 := await grab("c_tv_dark")
	var lit := px(tv2, Vector2(650, 850))      # 350 px left of the light, nothing in between
	var behind := px(tv2, Vector2(1350, 850))  # 350 px right of the light, behind the scene's wall
	var far := px(tv2, Vector2(300, 300))      # far from the light
	_expect(lit.get_luminance() > behind.get_luminance() + 0.12, "C the scene's light lights the floor on the TV (lit %.2f vs behind the wall %.2f)" % [lit.get_luminance(), behind.get_luminance()], lit)
	_expect(behind.get_luminance() < 0.12, "C the scene's wall keeps its far side dark on the TV", behind)
	_expect(far.get_luminance() < 0.12, "C darkness elsewhere", far)
	_expect(FileAccess.get_sha256(Library.doc_path(mid)) == hash0, "D the map file was never written")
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


func _expect(cond: bool, msg: String, col: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, col.r8, col.g8, col.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
