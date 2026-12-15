extends Node
## Windowed PIXEL test of wave 8 playgap-fix (needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w8-playgap-fix/pixel/last.png 3 '{}' res://tests/playgap_fix_pixel_shot.gd
## Real running scene + the real player display (preview window); ground floor green, upper floor red, a wall at
## x = 1000 on the ground floor, the PC at (500, 500).
##  F (finding 6) "Follow GM view" chosen during a GM peek, the GM pans far away on the upper floor: the TV keeps the
##    party in the picture (PC position green and on screen), no red.
##  L (finding 3) LOS off → peek → LOS on: behind the party's wall the TV is clear while LOS is off and dimmed again
##    (explored, not visible) once LOS is back on — the wall blocks sight on the TV level again.
## Every result line goes to <OUT>pixel.txt; failures print "TEST FAIL".

const GREEN := "w8-playgap-fix-green"
const RED := "w8-playgap-fix-red"
var OUT := "/tmp/dmc-shots-w8-playgap-fix/pixel/"
var lines := PackedStringArray()
var fails := 0
var failures := 0


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	for pair in [[GREEN, Color8(40, 150, 70)], [RED, Color8(190, 40, 40)]]:
		var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
		img.fill(pair[1])
		MapAssets.register_texture(pair[0], ImageTexture.create_from_image(img))
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var doc := _doc()
	var up := str(MapLevels.list(doc)[1]["id"])
	var c := Campaigns.create_campaign("Pixel fix")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Pixel fix tower", {"doc": doc})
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
	# ---- F: follow during a peek
	PlayLevels.show(up)
	await frames(4)
	_expect(PlayLevels.is_peeking(), "F peeking")
	Play.set_tv_mode("follow")
	v.set_view(Vector2(1700, 1050), 2.5)
	await frames(6)
	var f := await grab("f_follow_peek")
	var q := _screen(Vector2(300, 300))
	_expect(_on_screen(f, q), "F the party's area is still in the TV picture (%s)" % str(q))
	_expect(_green(px(f, Vector2(300, 300))), "F ground floor green at the party, not the GM's peek position", px(f, Vector2(300, 300)))
	_expect(not _red(px(f, Vector2(1700, 1050))), "F no red (upper floor) on the TV", px(f, Vector2(1700, 1050)))
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(4)
	_expect(not Play.is_follow_held(), "F peek over: following the GM again")
	Play.set_tv_mode("fit")
	await frames(4)
	# ---- L: LOS off → peek → LOS on
	var before := await grab("l0_los_on")
	var behind := Vector2(1500, 500)
	var party := Vector2(500, 300)
	_expect(dark(px(before, behind)), "L0 LOS on: behind the wall unexplored (dark)", px(before, behind))
	Play.set_los(false)
	await frames(8)
	var off := await grab("l1_los_off")
	var lum_party := _lum(px(off, party))
	_expect(_lum(px(off, behind)) > lum_party * 0.8, "L1 LOS off: behind the wall visible like the party's side", px(off, behind))
	PlayLevels.show(up)
	await frames(4)
	_expect(PlayLevels.is_peeking(), "L2 peeking")
	Play.set_los(true)
	await frames(8)
	var on := await grab("l2_los_back_on_peek")
	_expect(_lum(px(on, behind)) < _lum(px(on, party)) * 0.8, "L2 LOS back on during the peek: behind the wall dimmed again on the TV (explored, not visible)", px(on, behind))
	_expect(_green(px(on, party)), "L2 the party's side stays visible", px(on, party))
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(6)
	var back := await grab("l3_after_peek")
	_expect(_lum(px(back, behind)) < _lum(px(back, party)) * 0.8, "L3 after the peek the wall still blocks sight", px(back, behind))
	Play.close_player_window()
	Play.stop()
	await frames(4)
	_finish()
	OS.low_processor_usage_mode = false   # (App may have switched it back on: shot.gd waits for one more drawn frame)


func _doc() -> Dictionary:
	var d := Model.map("Pixel fix", 2000, 1200)
	var im := Model.map_image(GREEN)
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
	var im2 := Model.map_image(RED)
	im2["scale"] = 2000.0 / 64.0
	(data["images"] as Array).append(im2)
	data["grid"]["visible"] = false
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


func _screen(p: Vector2) -> Vector2i:
	return Vector2i(Play.window.cam.map_to_screen(p).round())


func _on_screen(img: Image, q: Vector2i) -> bool:
	return q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height()


func px(img: Image, p: Vector2) -> Color:
	var q := _screen(p).clamp(Vector2i.ZERO, Vector2i(img.get_width() - 1, img.get_height() - 1))
	return img.get_pixelv(q)


static func dark(c: Color) -> bool:
	return c.r8 <= 6 and c.g8 <= 6 and c.b8 <= 6


static func _lum(c: Color) -> float:
	return c.r * 0.3 + c.g * 0.59 + c.b * 0.11


static func _green(c: Color) -> bool:
	return c.g > c.r + 0.05 and c.g > 0.05


static func _red(c: Color) -> bool:
	return c.r > c.g + 0.15


func _expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	print("PIXEL ", line)
	if not cond:
		fails += 1
		failures += 1
		print("TEST FAIL: " + msg)


func _finish() -> void:
	var f := FileAccess.open(OUT + "pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures)" % ["FAILED" if fails > 0 else "OK", fails])
