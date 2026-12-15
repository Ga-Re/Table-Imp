extends Node
## Windowed PIXEL test of the wave-10 integration (D12 across the steps — nothing hidden reaches the TV, the GM sees it
## semi-transparent):
##   IW_PIX_OUT=/tmp/dmc-shots-w10-integrate/pix/ tools/shot.sh dashboard /tmp/dmc-shots-w10-integrate/pix/last.png 3 '{}' res://tests/integrate_w10_pixel_shot.gd
## A real running scene + the real player display (preview window); samples the player viewport and the GM view:
##  A a library picture whose DEFAULTS say "not visible" (step assets), placed in Play: not on the TV, GM half opacity
##  B a torch attached (step linking, "visible" inherited) to a hidden scene picture: not on the TV
##  C a duplicate (⌥drag / ⌘D path) of a hidden picture: not on the TV
##  D a hidden object pasted from the editor clipboard (MapClipboard): not on the TV
##  E a map image hidden in the MAP FILE (editor "hidden"): not on the TV, GM half opacity
##  F a map-file object hidden for this scene and then REPLACED (step interact): still not on the TV
##  G control: a visible placed picture is on the TV; A shown again appears on the TV; the map file is never written
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "iw-pix-floor"
const GRAY := Color8(120, 120, 120)
var OUT := OS.get_environment("IW_PIX_OUT") if not OS.get_environment("IW_PIX_OUT").is_empty() else "/tmp/dmc-shots-w10-integrate/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func _lib(name: String, col: Color) -> String:
	var dir := App.cache_dir("iw_pix")
	DirAccess.make_dir_recursive_absolute(dir)
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var p := dir.path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"silent": true}).get("id", ""))


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, GRAY)
	_art("iw-red", 256, 256, Color8(240, 0, 0))
	_art("iw-green", 256, 256, Color8(0, 220, 0))
	_art("iw-blue", 256, 256, Color8(0, 0, 255))
	_art("iw-yellow", 256, 256, Color8(240, 220, 0))
	_art("iw-white", 256, 256, Color8(250, 250, 250))
	var magenta := _lib("IW ghost", Color8(230, 0, 230))
	LibDefaults.save(magenta, {"visible": false})
	var doc := Model.map("Pixel IW", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	var himg := Model.map_image("iw-yellow")      # E: hidden in the map file
	himg["id"] = "iw-img"
	himg["pos"] = [1000, 650]
	himg["gm_only"] = true
	doc["images"].append(himg)
	var mo := Model.map_object("iw-white")        # F: hidden for the scene, then replaced
	mo["id"] = "iw-mo"
	mo["pos"] = [1650, 250]
	mo["layer"] = "objects"
	mo["scale"] = 2.0
	doc["objects"].append(mo)
	var pc := Model.token("Party")
	pc["id"] = "iw-pc"
	pc["kind"] = "marker"
	pc["pos"] = [1850, 1150]
	doc["tokens"].append(pc)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	var c := Campaigns.create_campaign("Pixel IW")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel IW", {"doc": doc})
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
	# A: hidden by the asset's defaults
	var pa := Vector2(250, 250)
	var ea := Play.items.place(magenta, pa, "prop")
	Play.items.set_scale(str(ea["id"]), 2.0)
	_expect(bool(Play.items.find(str(ea["id"])).get("gm_only", false)), "A placed hidden from the asset defaults")
	# B: a hidden parent with an attached torch (new link: inherits "visible")
	var pb := Vector2(650, 250)
	var parent := Play.items.place("iw-blue", pb, "prop")
	Play.items.set_scale(str(parent["id"]), 2.0)
	var pt := Vector2(650, 450)
	var torch := Play.items.place("iw-green", pt, "attachment")
	Play.items.attach("runtime", str(torch["id"]), "runtime", str(parent["id"]))
	Play.items.set_gm(str(parent["id"]), true)
	pt = Store.v2(Play.items.find(str(torch["id"])).get("pos"))
	# C: duplicate of a hidden picture
	var hidden_red := Play.items.place("iw-red", Vector2(250, 750), "prop")
	Play.items.set_scale(str(hidden_red["id"]), 2.0)
	Play.items.set_gm(str(hidden_red["id"]), true)
	var dup := Play.items.duplicate_entries([{"kind": "runtime", "id": str(hidden_red["id"])}], Vector2(400, 0))
	var pc2 := Store.v2(Play.items.find(str(dup[0]["id"])).get("pos")) if dup.size() == 1 else Vector2(650, 750)
	_expect(dup.size() == 1, "C duplicated")
	# D: hidden object from the editor clipboard
	var clip := Model.map_object("iw-white")
	clip["id"] = "iw-clip"
	clip["pos"] = [100.0, 100.0]
	clip["scale"] = 2.0
	clip["gm_only"] = true
	MapClipboard.put([{"kind": "object", "item": clip}], "editor", 100.0)
	var pasted := Play.items.paste_at(Vector2(1250, 250))
	var pd := Store.v2(Play.items.find(str(pasted[0]["id"])).get("pos")) if pasted.size() == 1 else Vector2(1250, 250)
	_expect(pasted.size() == 1, "D pasted")
	# F: map object hidden for the scene, then replaced (red)
	Play.set_object_hidden("iw-mo", true)
	Play.items.replace_asset("object", "iw-mo", "iw-red", LibReplace.KEEP_SCALE)
	# G: control
	var shown := Play.items.place("iw-green", Vector2(1250, 1050), "prop")
	Play.items.set_scale(str(shown["id"]), 2.0)
	var pg := Store.v2(Play.items.find(str(shown["id"])).get("pos"))
	await frames(6)
	var tv := await grab("a_tv")
	var gm := await grab_gm("a_gm")
	pa = Store.v2(Play.items.find(str(ea["id"])).get("pos"))
	pb = Store.v2(Play.items.find(str(parent["id"])).get("pos"))
	_expect(_is(px(tv, pa), GRAY), "A hidden-by-default picture is not on the TV", px(tv, pa))
	_expect(_is(gpx(gm, pa), Color8(175, 60, 175), 0.12), "A the GM sees it semi-transparent", gpx(gm, pa))
	_expect(_is(px(tv, pb), GRAY), "B the hidden parent is not on the TV", px(tv, pb))
	_expect(_is(px(tv, pt), GRAY), "B its attached torch is not on the TV", px(tv, pt))
	_expect(_is(px(tv, pc2), GRAY), "C the duplicate of a hidden picture is not on the TV", px(tv, pc2))
	_expect(_is(px(tv, pd), GRAY), "D the hidden object pasted from the editor is not on the TV", px(tv, pd))
	var pe := Vector2(1128, 778)
	_expect(_is(px(tv, pe), GRAY), "E a map image hidden in the map file is not on the TV", px(tv, pe))
	_expect(_is(gpx(gm, pe), Color8(180, 170, 60), 0.12), "E the GM sees it semi-transparent", gpx(gm, pe))
	var pf := Vector2(1650, 250)
	_expect(_is(px(tv, pf), GRAY), "F a hidden map object stays hidden after Replace image", px(tv, pf))
	_expect(_is(gpx(gm, pf), Color8(180, 60, 60), 0.12), "F the GM sees the replaced picture semi-transparent", gpx(gm, pf))
	_expect(_is(px(tv, pg), Color8(0, 220, 0)), "G control: a visible picture is on the TV", px(tv, pg))
	# shown again
	Play.items.set_gm(str(ea["id"]), false)
	Play.items.set_gm(str(parent["id"]), false)
	await frames(4)
	var tv2 := await grab("b_tv")
	_expect(_is(px(tv2, pa), Color8(230, 0, 230)), "G A shown again is on the TV", px(tv2, pa))
	_expect(_is(px(tv2, pt), Color8(0, 220, 0)), "G the torch comes back with its parent", px(tv2, pt))
	_expect(FileAccess.get_sha256(Library.doc_path(str(item["id"]))) == hash0, "the map file was never written")
	Play.close_player_window()
	_finish()
	MapClipboard.clear()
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
