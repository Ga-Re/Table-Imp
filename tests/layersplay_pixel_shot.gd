extends Node
## Windowed PIXEL test of wave 9 layersplay (needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w9-layersplay/pix/last.png 3 '{}' res://tests/layersplay_pixel_shot.gd
## A real running scene + the real player display (preview window). Samples the player viewport and the GM view:
##  A a prop placed during play is on the TV; a GM-only prop is not (the GM sees it)
##  B the fixed layer "Props" hidden from the players: nothing of it on the TV, the GM still sees it
##  C a torch attached to a hidden goblin is not on the TV (the GM sees it); revealed -> on the TV
##  D layer order on the TV: a rider token above its mount item, a torch (attachment) above the token
##  E a GM-only sub-layer for this scene: its map picture is not on the TV
##  G/H/I (layersplay-fix) a hidden Characters layer takes the goblin's torch off the TV; a hidden Mounts layer takes
##        an NPC rider and its torch (a PC rider stays); lights of a hidden layer (lamp on Props, a monster's carried light) stop lighting the TV
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "lp-pix-floor"
var OUT := OS.get_environment("LP_PIX_OUT") if not OS.get_environment("LP_PIX_OUT").is_empty() else "/tmp/dmc-shots-w9-layersplay/pix/"
var lines := PackedStringArray()
var fails := 0


func _art(id: String, w: int, h: int, col: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	MapAssets.register_texture(id, ImageTexture.create_from_image(img))


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	_art(FLOOR, 64, 64, Color8(60, 60, 60))
	_art("lp-green", 256, 256, Color8(0, 230, 0))
	_art("lp-red", 256, 256, Color8(240, 0, 0))
	_art("lp-torch", 96, 96, Color8(255, 240, 0))
	_art("lp-mount", 512, 512, Color8(230, 0, 230))
	_art("lp-blue", 256, 256, Color8(0, 0, 255))
	var doc := Model.map("Pixel", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	var pc := Model.token("Aria")
	pc["id"] = "pc1"
	pc["kind"] = "pc"
	pc["color"] = "#00e0ff"
	pc["pos"] = [1450, 350]
	doc["tokens"].append(pc)
	var gob := Model.token("Goblin")
	gob["id"] = "gob1"
	gob["kind"] = "monster"
	gob["color"] = "#406040"
	gob["hidden"] = true
	gob["pos"] = [1250, 850]
	gob["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	doc["tokens"].append(gob)
	var npc := Model.token("Squire")   # layersplay-fix (H)
	npc["id"] = "npc1"
	npc["kind"] = "npc"
	npc["color"] = "#ff8000"
	npc["pos"] = [550, 850]
	npc["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	doc["tokens"].append(npc)
	var c := Campaigns.create_campaign("Pixel LP")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel LP", {"doc": doc})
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
	# ---- A
	var green := Play.items.place("lp-green", Vector2(350, 350), "prop")
	var red := Play.items.place("lp-red", Vector2(750, 350), "prop")
	Play.items.set_gm(str(red["id"]), true)
	var a := await grab("a_props")
	var g := await grab_gm("a_props_gm")
	_expect(_is(px(a, Vector2(350, 350)), Color8(0, 230, 0)), "A: the prop placed during play is on the TV", px(a, Vector2(350, 350)))
	_expect(not _is(px(a, Vector2(750, 350)), Color8(240, 0, 0)), "A: the GM-only prop is NOT on the TV", px(a, Vector2(750, 350)))
	_expect(_is(gpx(g, Vector2(750, 350)), Color8(240, 0, 0), 0.25), "A: the GM sees the GM-only prop", gpx(g, Vector2(750, 350)))
	# ---- B
	Play.items.set_frame_players("prop", false)
	var b := await grab("b_props_hidden")
	var gb := await grab_gm("b_props_hidden_gm")
	_expect(not _is(px(b, Vector2(350, 350)), Color8(0, 230, 0)), "B: Props hidden from the players: the prop is gone from the TV", px(b, Vector2(350, 350)))
	_expect(_is(gpx(gb, Vector2(350, 350)), Color8(0, 230, 0), 0.25), "B: the GM still sees it", gpx(gb, Vector2(350, 350)))
	Play.items.set_frame_players("prop", true)
	# ---- C
	var torch := Play.items.place("lp-torch", Vector2(1250, 850), "attachment")
	_expect(MapAttach.parent_id(Play.items.find(str(torch["id"]))) == "gob1", "C: torch attached to the hidden goblin")
	var cimg := await grab("c_torch_hidden")
	var gc := await grab_gm("c_torch_hidden_gm")
	_expect(not _is(px(cimg, Vector2(1250, 850)), Color8(255, 240, 0)), "C: the hidden goblin's torch is NOT on the TV", px(cimg, Vector2(1250, 850)))
	# (the hidden goblin is drawn dimmed above it for the GM: a yellowish mix, never the floor)
	var gcol := gpx(gc, Vector2(1250, 850))
	_expect(gcol.r > 0.45 and gcol.g > 0.45 and gcol.b < gcol.g - 0.15, "C: the GM sees the torch", gcol)
	Play.set_token_hidden("gob1", false)
	var c2 := await grab("c2_torch_revealed")
	_expect(_is(px(c2, Vector2(1250, 850)), Color8(255, 240, 0)), "C: revealed goblin: the torch is on the TV", px(c2, Vector2(1250, 850)))
	# ---- D: rider on a mount, torch on the rider
	var mount := Play.items.place("lp-mount", Vector2(1450, 350), "mount")
	Play.items.attach("token", "pc1", "runtime", str(mount["id"]), true)
	var t2 := Play.items.place("lp-torch", Vector2(1450, 350), "attachment")
	_expect(MapAttach.parent_id(Play.items.find(str(t2["id"]))) == "pc1", "D: torch on the rider")
	var m0 := Store.v2(Play.items.find(str(mount["id"])).get("pos"))
	Play.items.move_item(str(mount["id"]), m0 + Vector2(0, 300))
	var rider := Store.v2(Play.find_token("pc1").get("pos"))
	var tp := Store.v2(Play.items.find(str(t2["id"])).get("pos"))
	_expect(rider.distance_to(Vector2(1450, 650)) < 1.0 and tp.distance_to(rider) < 1.0, "D: rider and torch moved with the mount (%s, %s)" % [rider, tp])
	var d := await grab("d_rider_mount")
	_expect(_is(px(d, tp), Color8(255, 240, 0)), "D: the torch (attachment) lies above the rider", px(d, tp))
	_expect(_is(px(d, rider + Vector2(30, 30)), Color(0.0, 0.88, 1.0), 0.3), "D: the rider token lies above its mount", px(d, rider + Vector2(30, 30)))
	var mc := Store.v2(Play.items.find(str(mount["id"])).get("pos"))
	var free_corner := mc + (mc - rider).normalized() * 70.0
	_expect(_is(px(d, free_corner), Color8(230, 0, 230)), "D: the mount around the rider", px(d, free_corner))
	# ---- E: a map sub-layer hidden from the players for this scene (the floor picture is on "ground")
	Play.items.set_layer_players("ground", false)
	var e := await grab("e_ground_hidden")
	var ge := await grab_gm("e_ground_hidden_gm")
	_expect(not _is(px(e, Vector2(150, 1000)), Color8(60, 60, 60), 0.05), "E: the hidden map sub-layer is not on the TV", px(e, Vector2(150, 1000)))
	_expect(not dark(gpx(ge, Vector2(150, 1000))), "E: the GM still sees the floor", gpx(ge, Vector2(150, 1000)))
	Play.items.set_layer_players("ground", true)
	await grab("f_final")
	# ---- G (layersplay-fix): Characters hidden from the players: the goblin's torch (Attachments layer) leaves the TV
	Play.items.set_frame_players("character", false)
	var gi := await grab("g_chars_hidden")
	_expect(not _is(px(gi, Vector2(1250, 850)), Color8(255, 240, 0)), "G: Characters hidden: the goblin's torch is NOT on the TV", px(gi, Vector2(1250, 850)))
	Play.items.set_frame_players("character", true)
	var g2 := await grab("g2_chars_shown")
	_expect(_is(px(g2, Vector2(1250, 850)), Color8(255, 240, 0)), "G: Characters shown again: the torch is back on the TV", px(g2, Vector2(1250, 850)))
	# ---- H (layersplay-fix): Mounts hidden: an NPC rider and its torch leave the TV with the horse; a PC rider stays
	#      (the players always see their own characters and what they carry — the layersedit-fix rule)
	var horse2 := Play.items.place("lp-mount", Vector2(550, 850), "mount")
	Play.items.attach("token", "npc1", "runtime", str(horse2["id"]), true)
	var np := Store.v2(Play.find_token("npc1").get("pos"))
	var t3 := Play.items.place("lp-torch", np + Vector2(-20, -20), "attachment")
	_expect(MapAttach.parent_id(Play.items.find(str(t3["id"]))) == "npc1", "H: torch on the NPC rider")
	var t3p := Store.v2(Play.items.find(str(t3["id"])).get("pos"))
	var h0 := await grab("h0_mounts_shown")
	_expect(_is(px(h0, np + Vector2(25, 25)), Color8(255, 128, 0), 0.25), "H: the NPC rider is on the TV", px(h0, np + Vector2(25, 25)))
	Play.items.set_frame_players("mount", false)
	var hi := await grab("h_mounts_hidden")
	_expect(not _is(px(hi, t3p), Color8(255, 240, 0)), "H: Mounts hidden: the NPC rider's torch is NOT on the TV", px(hi, t3p))
	_expect(not _is(px(hi, np + Vector2(25, 25)), Color8(255, 128, 0), 0.25), "H: ... nor the NPC rider", px(hi, np + Vector2(25, 25)))
	_expect(not _is(px(hi, free_corner), Color8(230, 0, 230)), "H: ... nor the PC's horse", px(hi, free_corner))
	_expect(_is(px(hi, rider + Vector2(30, 30)), Color(0.0, 0.88, 1.0), 0.3) and _is(px(hi, tp), Color8(255, 240, 0)), "H: the PC rider and its torch stay on the TV", px(hi, rider + Vector2(30, 30)))
	Play.items.set_frame_players("mount", true)
	var h2 := await grab("h2_mounts_shown")
	_expect(_is(px(h2, t3p), Color8(255, 240, 0)), "H: Mounts shown again: the NPC rider's torch is back", px(h2, t3p))
	# ---- I (layersplay-fix): lights of a hidden fixed layer do not light the TV (a dark map)
	await _lights_part()
	Play.close_player_window()
	_finish()


## I: a lamp (composite with a light) placed on Props and a monster carrying a light, on a dark map.
func _lights_part() -> void:
	_art("lp-pix-floor2", 64, 64, Color8(160, 160, 160))
	var cdoc := Model.composite("LP pixel lamp")
	cdoc["components"] = [Model.component("light")]
	var citem := Library.create_item("composite", "LP pixel lamp", {"doc": cdoc})
	var doc := Model.map("Pixel dark", 2000, 1200)
	var im := Model.map_image("lp-pix-floor2")
	im["scale"] = 2000.0 / 64.0
	im["pos"] = [0, 0]
	doc["images"].append(im)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	doc["environment"]["darkness"] = 0.95
	doc["environment"]["global_light"] = false
	var mon := Model.token("Ogre")
	mon["id"] = "ogre1"
	mon["kind"] = "monster"
	mon["pos"] = [500, 600]
	mon["light"] = {"bright": 3.0, "dim": 6.0}
	mon["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	doc["tokens"].append(mon)
	var c := Campaigns.create_campaign("Pixel LP dark")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel LP dark", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "PixDark")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(10)
	Play.set_tv_mode("fit")
	await frames(6)
	var lamp := Play.items.place(str(citem["id"]), Vector2(1500, 600), "prop")
	await frames(10)
	var lp := Store.v2(Play.items.find(str(lamp.get("id", ""))).get("pos"))
	var far := Vector2(1000, 150)
	var i0 := await grab("i_lights_shown")
	var ref := lum(px(i0, far))
	_expect(lum(px(i0, lp + Vector2(110, 0))) > ref + 0.2, "I: the lamp on Props lights the TV floor", px(i0, lp + Vector2(110, 0)))
	_expect(lum(px(i0, Vector2(610, 600))) > ref + 0.2, "I: the ogre's light lights the TV floor", px(i0, Vector2(610, 600)))
	Play.items.set_frame_players("prop", false)
	var i1 := await grab("i_props_hidden")
	_expect(lum(px(i1, lp + Vector2(110, 0))) < ref + 0.05, "I: Props hidden: the lamp no longer lights the TV", px(i1, lp + Vector2(110, 0)))
	_expect(lum(px(i1, Vector2(610, 600))) > ref + 0.2, "I: ... the ogre's light still does", px(i1, Vector2(610, 600)))
	Play.items.set_frame_players("character", false)
	var i2 := await grab("i_chars_hidden")
	_expect(lum(px(i2, Vector2(610, 600))) < ref + 0.05, "I: Characters hidden: the ogre's light no longer lights the TV", px(i2, Vector2(610, 600)))
	Play.items.set_frame_players("prop", true)
	Play.items.set_frame_players("character", true)
	var i3 := await grab("i_lights_back")
	_expect(lum(px(i3, lp + Vector2(110, 0))) > ref + 0.2 and lum(px(i3, Vector2(610, 600))) > ref + 0.2, "I: shown again: both light the TV", px(i3, lp + Vector2(110, 0)))


static func lum(c: Color) -> float:
	return c.r * 0.3 + c.g * 0.59 + c.b * 0.11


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
	img.save_png(OUT + tag + "_tv.png")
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


static func dark(c: Color) -> bool:
	return c.r8 <= 12 and c.g8 <= 12 and c.b8 <= 12


static func _is(a: Color, b: Color, tol: float = 0.18) -> bool:
	return absf(a.r - b.r) < tol and absf(a.g - b.g) < tol and absf(a.b - b.b) < tol


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
