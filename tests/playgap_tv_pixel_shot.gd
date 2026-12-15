extends Node
## Windowed PIXEL test of wave 8 playgap (needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w8-playgap/pixel/last.png 3 '{}' res://tests/playgap_tv_pixel_shot.gd
## A real running scene + the real player display (preview window). Samples the player window:
##  A no peek: the party's room is visible on the TV, the unexplored room is dark
##  B GM peek at the upper floor: the TV keeps showing the party's floor LIVE (not frozen, still visible), and the
##    GM's reveal on the upper floor never reaches the TV (no fog leak); an orc coming down the stairs appears on the TV
##  C peek over: the party's floor again, still no leak
##  D blackout + a public dice roll: the whole TV stays black (the roll is not drawn above the blackout)
## Failures are printed as "TEST FAIL …"; every result line goes to <OUT>pixel.txt.

const FLOOR := "w8-playgap-floor"
var OUT := "/tmp/dmc-shots-w8-playgap/pixel/"
var lines := PackedStringArray()
var fails := 0


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
	img.fill(Color8(40, 150, 70))
	MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(img))
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var doc := _doc()
	var up := str(MapLevels.list(doc)[1]["id"])
	var c := Campaigns.create_campaign("Pixel")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel tower", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Tower")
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
	# ---- A
	var a := await grab("a_no_peek")
	_expect(not dark(px(a, Vector2(400, 600))), "A: the party's room is visible on the TV", px(a, Vector2(400, 600)))
	_expect(dark(px(a, Vector2(1500, 900))), "A: the room behind the wall is unexplored (dark)", px(a, Vector2(1500, 900)))
	var orc_before := px(a, Vector2(400, 850))
	# ---- B
	PlayLevels.show(up)
	await frames(4)
	v.fog_reveal_rect(Rect2(1300, 750, 400, 300))   # the GM reveals a room on the upper floor
	_expect(PlayLevels.is_peeking() and v.get_level() == up, "B: the GM looks at the upper floor")
	_expect(not Play.window.is_frozen(), "B: the TV is not frozen")
	var b := await grab("b_peek")
	_expect(not dark(px(b, Vector2(400, 600))), "B: the TV still shows the party's room (live)", px(b, Vector2(400, 600)))
	_expect(dark(px(b, Vector2(1500, 900))), "B: NO leak of the GM's reveal on the upper floor", px(b, Vector2(1500, 900)))
	_expect(_same_green(px(b, Vector2(300, 300)), px(a, Vector2(300, 300))), "B: the TV shows the ground floor's picture", px(b, Vector2(300, 300)))
	v.move_token_to_level("orc1", MapLevels.FIRST_ID)   # the orc comes down the stairs into the party's room
	var b2 := await grab("b2_orc_arrives")
	var orc_after := px(b2, Vector2(400, 850))
	_expect(_diff(orc_before, orc_after) > 0.15, "B: the orc arriving on the party's floor appears on the TV live (%.2f)" % _diff(orc_before, orc_after), orc_after)
	await snap_gm("b3_gm_view")
	# ---- C
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(4)
	var cimg := await grab("c_back")
	_expect(not PlayLevels.is_peeking(), "C: peek over")
	_expect(dark(px(cimg, Vector2(1500, 900))), "C: back on the ground floor: the upper floor's reveal is not here", px(cimg, Vector2(1500, 900)))
	_expect(not dark(px(cimg, Vector2(400, 600))), "C: the party's room visible", px(cimg, Vector2(400, 600)))
	# ---- D blackout + dice
	Play.set_blackout(true)
	await frames(2)
	DiceTray.roll("1d20+5", {"visibility": "public", "open": false, "label": "Attack", "who": "Aria"})
	await frames(20)
	var d := await grab_window("d_blackout_dice")
	var lit := 0
	for y in range(0, d.get_height(), maxi(1, d.get_height() / 24)):
		for x in range(0, d.get_width(), maxi(1, d.get_width() / 40)):
			if not dark(d.get_pixel(x, y)):
				lit += 1
	_expect(lit == 0, "D: blackout + public roll: the whole TV stays black (%d lit samples)" % lit)
	Play.set_blackout(false)
	await frames(2)
	DiceTray.roll("1d20+5", {"visibility": "public", "open": false, "label": "Attack", "who": "Aria"})
	await frames(30)
	var e := await grab_window("e_dice_no_blackout")
	var lit2 := 0
	for y in range(0, e.get_height(), maxi(1, e.get_height() / 24)):
		for x in range(0, e.get_width(), maxi(1, e.get_width() / 40)):
			if not dark(e.get_pixel(x, y)):
				lit2 += 1
	_expect(lit2 > 20, "E: without the blackout the TV shows the map and the roll (%d lit samples)" % lit2)
	_finish()


func _finish() -> void:
	var f := FileAccess.open(OUT + "pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures) -> %spixel.txt" % ["FAILED" if fails > 0 else "OK", fails, OUT])
	if fails > 0:
		push_error("TEST FAIL: %d pixel checks failed, see %spixel.txt" % [fails, OUT])


## Ground floor: floor picture, wall at x = 1000, a PC in the left room. Upper floor: floor picture, an orc standing
## above the party's room (x 400, y 850).
func _doc() -> Dictionary:
	var d := Model.map("Pixel", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	d["images"].append(im)
	d["grid"]["visible"] = false
	var w := Model.wall("solid")
	w["points"] = [[1000, 0], [1000, 1200]]
	d["walls"].append(w)
	var t := Model.token("Aria")
	t["id"] = "pc1"
	t["kind"] = "pc"
	t["pos"] = [500, 500]
	d["tokens"].append(t)
	MapLevels.migrate(d)
	var l2 := MapLevels.add(d, "Upper floor")
	var data := MapLevels.data_of(d, str(l2["id"]))
	var im2 := Model.map_image(FLOOR)
	im2["scale"] = 2000.0 / 64.0
	(data["images"] as Array).append(im2)
	data["grid"]["visible"] = false
	var orc := Model.token("Orc")
	orc["id"] = "orc1"
	orc["kind"] = "monster"
	orc["color"] = "#d03030"
	orc["pos"] = [400, 850]
	orc["size"] = 2.0
	(data["tokens"] as Array).append(orc)
	return d


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func grab(tag: String) -> Image:
	await frames(6)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.window.player_viewport().get_texture().get_image()
	img.save_png(OUT + tag + "_tv.png")
	return img


func grab_window(tag: String) -> Image:
	await frames(4)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := Play.window.get_texture().get_image()
	img.save_png(OUT + tag + "_window.png")
	return img


func snap_gm(tag: String) -> void:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + ".png")


func px(img: Image, p: Vector2) -> Color:
	var q := Vector2i(Play.window.cam.map_to_screen(p).round())
	q = q.clamp(Vector2i.ZERO, Vector2i(img.get_width() - 1, img.get_height() - 1))
	return img.get_pixelv(q)


static func dark(c: Color) -> bool:
	return c.r8 <= 6 and c.g8 <= 6 and c.b8 <= 6


static func _same_green(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.12 and absf(a.g - b.g) < 0.12 and absf(a.b - b.b) < 0.12 and a.g > a.r


static func _diff(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
