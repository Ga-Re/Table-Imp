extends Node
## Windowed PIXEL test of wave 10 interact (D12 / D2 — nothing hidden reaches the TV; the GM sees it semi-transparent):
##   IA_PIX_OUT=/tmp/dmc-shots-w10-interact/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w10-interact/pix/last.png 3 '{}' res://tests/interact_pixel_shot.gd
## A real running scene + the real player display (preview window); samples the player viewport and the GM view:
##  A a map-file object hidden FOR THIS SCENE (override): not on the TV; the GM sees it at half opacity
##  B a picture placed during play, hidden: not on the TV; GM half opacity
##  C a visible picture on a fixed layer hidden for this scene (Props): not on the TV; GM half opacity (layer dimmed)
##  D a map object on a GM-only map sub-layer: not on the TV; GM half opacity
##  E a map image hidden for this scene (override): not on the TV; GM half opacity
##  F a hidden token: not on the TV
##  G control: a shown picture is on the TV at full colour, and B shown again appears on the TV
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "ia-pix-floor"
const GRAY := Color8(120, 120, 120)
var OUT := OS.get_environment("IA_PIX_OUT") if not OS.get_environment("IA_PIX_OUT").is_empty() else "/tmp/dmc-shots-w10-interact/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, GRAY)
	_art("ia-red", 256, 256, Color8(240, 0, 0))
	_art("ia-green", 256, 256, Color8(0, 220, 0))
	_art("ia-blue", 256, 256, Color8(0, 0, 255))
	_art("ia-yellow", 256, 256, Color8(240, 220, 0))
	_art("ia-white", 256, 256, Color8(250, 250, 250))
	var doc := Model.map("Pixel IA", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	var mo := Model.map_object("ia-red")       # A
	mo["id"] = "ia-mo"
	mo["pos"] = [250, 250]
	mo["layer"] = "objects"
	mo["scale"] = 2.0
	doc["objects"].append(mo)
	var gm_obj := Model.map_object("ia-blue")  # D
	gm_obj["id"] = "ia-gm"
	gm_obj["pos"] = [650, 250]
	gm_obj["scale"] = 2.0
	gm_obj["layer"] = "gm"
	doc["objects"].append(gm_obj)
	var mimg := Model.map_image("ia-yellow")    # E
	mimg["id"] = "ia-img"
	mimg["pos"] = [1000, 150]
	mimg["layer"] = "ground"
	mimg["locked"] = true
	doc["images"].append(mimg)
	var tk := Model.token("Ghost")              # F
	tk["id"] = "ia-ghost"
	tk["kind"] = "monster"
	tk["pos"] = [1650, 250]
	tk["color"] = "#ff00ff"
	tk["size"] = 2.0
	doc["tokens"].append(tk)
	var pc := Model.token("Party")
	pc["id"] = "ia-pc"
	pc["kind"] = "marker"
	pc["pos"] = [1850, 1050]
	doc["tokens"].append(pc)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	for l: Variant in doc["layers"]:
		if l is Dictionary and str((l as Dictionary).get("id", "")) == "gm":
			(l as Dictionary)["gm_only"] = true
	var c := Campaigns.create_campaign("Pixel IA")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel IA", {"doc": doc})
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
	# A: map object hidden for this scene
	Play.set_object_hidden("ia-mo", true)
	# B: a scene item hidden
	var hb := Play.items.place("ia-green", Vector2(250, 750), "prop")
	Play.items.set_scale(str(hb["id"]), 2.0)
	Play.items.set_gm(str(hb["id"]), true)
	# C: a visible picture on a hidden fixed layer (Mounts)
	var hc := Play.items.place("ia-white", Vector2(650, 750), "mount")
	Play.items.set_scale(str(hc["id"]), 2.0)
	Play.items.set_frame_players("mount", false)
	# E: map image hidden for this scene
	Play.items.set_map_override("image", "ia-img", {"gm_only": true})
	# F: hidden token
	Play.set_token_hidden("ia-ghost", true)
	# G: a shown control picture
	var shown := Play.items.place("ia-red", Vector2(1250, 750), "prop")
	Play.items.set_scale(str(shown["id"]), 2.0)
	await frames(6)
	var tv := await grab("a_tv")
	var gm := await grab_gm("a_gm")
	var pa := Vector2(250, 250)
	_expect(_is(px(tv, pa), GRAY), "A hidden map object (scene override) is not on the TV", px(tv, pa))
	_expect(_is(gpx(gm, pa), Color8(180, 60, 60), 0.12), "A the GM sees it semi-transparent", gpx(gm, pa))
	var pb := Vector2(250, 750)
	_expect(_is(px(tv, pb), GRAY), "B hidden picture is not on the TV", px(tv, pb))
	_expect(_is(gpx(gm, pb), Color8(60, 170, 60), 0.12), "B the GM sees it semi-transparent", gpx(gm, pb))
	var pcp := Vector2(650, 750)
	_expect(_is(px(tv, pcp), GRAY), "C picture on a hidden layer is not on the TV", px(tv, pcp))
	_expect(_is(gpx(gm, pcp), Color8(185, 185, 185), 0.12), "C the GM sees the hidden layer semi-transparent", gpx(gm, pcp))
	var pd := Vector2(650, 250)
	_expect(_is(px(tv, pd), GRAY), "D object on a GM-only sub-layer is not on the TV", px(tv, pd))
	_expect(_is(gpx(gm, pd), Color8(60, 60, 188), 0.12), "D the GM sees the GM-only sub-layer semi-transparent", gpx(gm, pd))
	var pe := Vector2(1128, 278)
	_expect(_is(px(tv, pe), GRAY), "E map image hidden for this scene is not on the TV", px(tv, pe))
	_expect(_is(gpx(gm, pe), Color8(180, 170, 60), 0.12), "E the GM sees it semi-transparent", gpx(gm, pe))
	var pf := Vector2(1650, 250)
	_expect(_is(px(tv, pf), GRAY), "F hidden token is not on the TV", px(tv, pf))
	var pg := Vector2(1250, 750)
	_expect(_is(px(tv, pg), Color8(240, 0, 0)), "G control: a shown picture is on the TV", px(tv, pg))
	_expect(_is(gpx(gm, pg), Color8(240, 0, 0)), "G control: the GM sees it at full colour", gpx(gm, pg))
	# shown again
	Play.items.set_gm(str(hb["id"]), false)
	Play.items.set_frame_players("mount", true)
	Play.set_object_hidden("ia-mo", false)
	await frames(4)
	var tv2 := await grab("b_tv")
	var gm2 := await grab_gm("b_gm")
	_expect(_is(px(tv2, pb), Color8(0, 220, 0)), "G B shown again is on the TV", px(tv2, pb))
	_expect(_is(px(tv2, pcp), Color8(250, 250, 250)), "G the Mounts layer shown again is on the TV", px(tv2, pcp))
	_expect(_is(px(tv2, pa), Color8(240, 0, 0)), "G the map object shown again is on the TV", px(tv2, pa))
	_expect(_is(gpx(gm2, pcp), Color8(250, 250, 250)), "G and opaque for the GM again", gpx(gm2, pcp))
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "the map file was never written")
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


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
