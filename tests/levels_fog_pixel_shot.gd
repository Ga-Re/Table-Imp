extends Node
## Windowed PIXEL test of per-level fog / vision / light isolation (wave 7, KEY levels; needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w7-levels/pixel.png 5 '{}' res://tests/levels_fog_pixel_shot.gd
## Samples a real player viewport (cull mask 1|4, opaque fog) like tests/map_fog_pixel_shot.gd. Failures are
## printed as "ERROR: TEST FAIL …"; every result line goes to /tmp/dmc-shots-w7-levels/pixel.txt.

const OUT := "/tmp/dmc-shots-w7-levels/"
const FLOOR := "w7-levels-floor"

var view: MapView
var pvp: SubViewport
var cam: MapCamera
var lines := PackedStringArray()
var fails := 0


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
	img.fill(Color8(40, 150, 70))
	MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(img))
	view = MapView.new()
	view.position = Vector2(20, 20)
	view.size = Vector2(800, 500)
	get_tree().root.add_child(view)
	pvp = SubViewport.new()
	pvp.size = Vector2i(1000, 600)
	pvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	get_tree().root.add_child(pvp)
	await case_fog_isolation()
	await case_lights_per_level()
	await case_fog_files()
	var f := FileAccess.open(OUT + "pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures) -> %spixel.txt" % ["FAILED" if fails > 0 else "OK", fails, OUT])
	if fails > 0:
		push_error("TEST FAIL: %d pixel checks failed, see %spixel.txt" % [fails, OUT])


## Two levels on the same floor picture: level 1 ("main") has a wall at x = 1000 and a PC in the left room,
## level 2 has no tokens. Returns the doc (level 1 active).
static func doc_two() -> Dictionary:
	var d := Model.map("Pixel", 2000, 1200)
	var im := Model.map_image(FLOOR)
	im["scale"] = 2000.0 / 64.0
	d["images"].append(im)
	d["grid"]["visible"] = false
	var w := Model.wall("solid")
	w["points"] = [[1000, 0], [1000, 1200]]
	d["walls"].append(w)
	var t := Model.token("pc")
	t["id"] = "pc"
	t["kind"] = "pc"
	t["pos"] = [500, 600]
	d["tokens"].append(t)
	MapLevels.migrate(d)
	var l2 := MapLevels.add(d, "Oben")
	var data := MapLevels.data_of(d, str(l2["id"]))
	var im2 := Model.map_image(FLOOR)
	im2["scale"] = 2000.0 / 64.0
	(data["images"] as Array).append(im2)
	data["grid"]["visible"] = false
	return d


func show(d: Dictionary) -> void:
	view.set_map(d)
	if cam == null:
		cam = view.attach_player_viewport(pvp)
	cam.fit_rect(view.get_map_rect())
	await frames(4)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func grab(tag: String) -> Image:
	await frames(6)
	OS.low_processor_usage_mode = false   # the app may switch it back on; a grab needs a drawn frame
	view.queue_redraw()
	await RenderingServer.frame_post_draw
	var img := pvp.get_texture().get_image()
	img.save_png(OUT + tag + "_player.png")
	return img


func px(img: Image, p: Vector2) -> Color:
	var q := Vector2i(cam.map_to_screen(p).round())
	q = q.clamp(Vector2i.ZERO, Vector2i(img.get_width() - 1, img.get_height() - 1))
	return img.get_pixelv(q)


func expect(cond: bool, msg: String, c: Color = Color.BLACK) -> void:
	var line := "%s: %s (px %d,%d,%d)" % ["ok" if cond else "FAIL", msg, c.r8, c.g8, c.b8]
	lines.append(line)
	if not cond:
		fails += 1
		push_error("TEST FAIL: " + line)
	_progress()


func _mark(t: String) -> void:
	lines.append("-- " + t)
	_progress()


func _progress() -> void:
	var f := FileAccess.open(OUT + "pixel_progress.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()


static func dark(c: Color) -> bool:
	return c.r8 <= 3 and c.g8 <= 3 and c.b8 <= 3


# explored / manual fog and vision of level 1 never show on level 2 (and come back on level 1)
func case_fog_isolation() -> void:
	var d := doc_two()
	var up := str(MapLevels.list(d)[1]["id"])
	await show(d)
	view.fog_reveal_rect(Rect2(1300, 150, 400, 300))
	var i1 := await grab("iso_l1")
	expect(not dark(px(i1, Vector2(400, 600))), "level 1: the PC's room is visible", px(i1, Vector2(400, 600)))
	expect(not dark(px(i1, Vector2(1500, 300))), "level 1: manual reveal visible", px(i1, Vector2(1500, 300)))
	expect(dark(px(i1, Vector2(1500, 900))), "level 1: behind the wall unexplored", px(i1, Vector2(1500, 900)))
	view.set_level(up)
	var i2 := await grab("iso_l2")
	expect(dark(px(i2, Vector2(400, 600))), "level 2: NO leak of level 1's vision", px(i2, Vector2(400, 600)))
	expect(dark(px(i2, Vector2(1500, 300))), "level 2: NO leak of level 1's manual reveal", px(i2, Vector2(1500, 300)))
	expect(dark(px(i2, Vector2(1500, 900))), "level 2: unexplored", px(i2, Vector2(1500, 900)))
	view.fog_reveal_rect(Rect2(200, 800, 300, 300))
	var i2b := await grab("iso_l2_reveal")
	expect(not dark(px(i2b, Vector2(350, 950))), "level 2: its own reveal", px(i2b, Vector2(350, 950)))
	view.set_level(MapLevels.FIRST_ID)
	var i3 := await grab("iso_l1_back")
	expect(not dark(px(i3, Vector2(1500, 300))), "back on level 1: its manual reveal is restored", px(i3, Vector2(1500, 300)))
	expect(not dark(px(i3, Vector2(400, 600))), "back on level 1: vision again", px(i3, Vector2(400, 600)))
	expect(dark(px(i3, Vector2(1500, 900))), "back on level 1: still unexplored behind the wall (no leak from level 2)", px(i3, Vector2(1500, 900)))
	# the reveal of level 2 at (350, 950) lies in level 1's vision area; check a spot outside it instead
	view.move_token("pc", Vector2(1500, 600))
	await frames(4)
	view.move_token("pc", Vector2(1500, 1000))
	var i4 := await grab("iso_l1_moved")
	expect(not dark(px(i4, Vector2(1500, 900))), "level 1: the PC explores the right room", px(i4, Vector2(1500, 900)))
	view.set_level(up)
	var i5 := await grab("iso_l2_again")
	expect(dark(px(i5, Vector2(1500, 900))), "level 2 again: the right room stays unexplored", px(i5, Vector2(1500, 900)))
	expect(not dark(px(i5, Vector2(350, 950))), "level 2 again: its reveal kept", px(i5, Vector2(350, 950)))


# a light on level 1 lights nothing on level 2
func case_lights_per_level() -> void:
	var d := doc_two()
	var up := str(MapLevels.list(d)[1]["id"])
	d["fog"]["enabled"] = false
	d["environment"]["darkness"] = 0.95
	d["environment"]["global_light"] = true
	MapLevels.data_of(d, up)["environment"]["darkness"] = 0.95
	var l := Model.light()
	l["pos"] = [1500, 600]
	l["bright"] = 3.0
	l["dim"] = 4.0
	l["color"] = "#ffffff"
	d["lights"].append(l)
	await show(d)
	var a := await grab("light_l1")
	var lit := px(a, Vector2(1500, 600))
	expect(lit.get_luminance() > 0.3, "level 1: its light shines", lit)
	view.set_level(up)
	var b := await grab("light_l2")
	var unlit := px(b, Vector2(1500, 600))
	expect(unlit.get_luminance() < 0.15, "level 2: level 1's light does not shine here", unlit)


# fog files per level: fog.png (level 1) + fog.<level id>.png, loaded back per level
func case_fog_files() -> void:
	var d := doc_two()
	var up := str(MapLevels.list(d)[1]["id"])
	await show(d)
	view.fog_reveal_rect(Rect2(1300, 150, 400, 300))
	await frames(3)
	view.set_level(up)
	view.fog_reveal_rect(Rect2(1300, 750, 400, 300))
	await frames(4)
	if view.fog.is_pending():
		await view.fog.flushed
	await frames(2)
	var path := OUT + "fog.png"
	for p in [path, MapLevels.level_file(path, up)]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	expect(view.fog_save(path), "multi-level fog saved")
	expect(FileAccess.file_exists(path) and FileAccess.file_exists(MapLevels.level_file(path, up)), "one file per level (%s)" % MapLevels.level_file(path, up).get_file())
	# load into a fresh session: level 2 shown (saved), level 1 on switch
	var d2 := doc_two()
	MapLevels.list(d2)[1]["id"] = up
	MapLevels.switch(d2, up)
	await show(d2)
	view.fog_load(path)
	var i1 := await grab("files_l2")
	expect(not dark(px(i1, Vector2(1500, 900))), "loaded level 2: its reveal", px(i1, Vector2(1500, 900)))
	expect(dark(px(i1, Vector2(1500, 300))), "loaded level 2: not level 1's reveal", px(i1, Vector2(1500, 300)))
	view.set_level(MapLevels.FIRST_ID)
	var i2 := await grab("files_l1")
	expect(not dark(px(i2, Vector2(1500, 300))), "level 1 from its file: its reveal", px(i2, Vector2(1500, 300)))
	expect(dark(px(i2, Vector2(1500, 900))), "level 1 from its file: not level 2's reveal", px(i2, Vector2(1500, 900)))
