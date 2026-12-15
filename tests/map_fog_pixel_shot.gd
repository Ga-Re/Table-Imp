extends Node
## Windowed PIXEL regression test of the wave-5 fog / TV findings (needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w5-map/pixel.png 5 '{}' res://tests/map_fog_pixel_shot.gd
## Samples the texture of a real player viewport (cull mask 1|4, opaque fog). Failures are printed
## as "ERROR: TEST FAIL …" (push_error, so shot.sh shows them); every result line goes to
## /tmp/dmc-shots-w5-map/pixel.txt. Cases: tv-fog blockers 1 + 2, findings 4, 5, 7.

const OUT := "/tmp/dmc-shots-w5-map/"
const FLOOR := "w5-pixel-floor"
const MON := Color8(0, 255, 255)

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
	await case_same_size_switch()
	await case_return_to_scene()
	await case_token_light()
	await case_roof()
	await case_darkvision()
	var f := FileAccess.open(OUT + "pixel.txt", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures) -> %spixel.txt" % ["FAILED" if fails > 0 else "OK", fails, OUT])
	if fails > 0:
		push_error("TEST FAIL: %d pixel checks failed, see %spixel.txt" % [fails, OUT])


static func doc_for(w: int, h: int) -> Dictionary:
	var d := Model.map("Pixel", w, h)
	var im := Model.map_image(FLOOR)
	im["scale"] = float(w) / 64.0
	d["images"].append(im)
	d["grid"]["visible"] = false
	_wall(d, "solid", [[1000, 0], [1000, 550]], "w_top")
	_wall(d, "solid", [[1000, 650], [1000, h]], "w_bot")
	_wall(d, "door", [[1000, 550], [1000, 650]], "door")
	_tok(d, "pc", "pc", [500, 600], "#ffffff")
	_tok(d, "mon", "monster", [1500, 300], "#00ffff")
	return d


static func _wall(d: Dictionary, preset: String, pts: Array, id: String) -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = pts
	w["id"] = id
	d["walls"].append(w)
	return w


static func _tok(d: Dictionary, id: String, kind: String, pos: Array, color: String) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = pos
	t["color"] = color
	d["tokens"].append(t)
	return t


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
	# integrate (wave 9, layersedit-fix request): in low-processor mode an idle app draws no frame, so
	# frame_post_draw could wait forever — ask for one redraw first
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


## Brightest pixel within `r` map px of p (token discs carry dark initials in the middle).
func brightest(img: Image, p: Vector2, r: float) -> Color:
	var best := Color.BLACK
	var y := -r
	while y <= r:
		var x := -r
		while x <= r:
			var c := px(img, p + Vector2(x, y))
			if c.get_luminance() > best.get_luminance():
				best = c
			x += 4.0
		y += 4.0
	return best


static func dark(c: Color) -> bool:
	return c.r8 <= 3 and c.g8 <= 3 and c.b8 <= 3


# blocker 1: explored + manual fog of map A must not leak into a never-played same-size map B
func case_same_size_switch() -> void:
	var a := doc_for(2000, 1200)
	await show(a)
	view.set_door_state("door", Model.DOOR_OPEN)
	view.move_token("pc", Vector2(1500, 800))
	await frames(4)
	view.fog_reveal_rect(Rect2(1300, 150, 400, 300))
	var ia := await grab("b1_a")
	expect(not dark(px(ia, Vector2(1500, 300))), "map A: right room seen", px(ia, Vector2(1500, 300)))
	var b := doc_for(2000, 1200)
	await show(b)
	var ib := await grab("b1_b")
	expect(dark(px(ib, Vector2(1500, 900))), "map B (never played): right room unexplored", px(ib, Vector2(1500, 900)))
	expect(dark(px(ib, Vector2(1500, 300))), "map B: no monster in A's old manual reveal", px(ib, Vector2(1500, 300)))
	expect(view.fog.revealed_fraction() == 0.0, "map B: revealed fraction 0")
	# reset of the live scene clears too
	view.fog_reset()
	var ir := await grab("b1_reset")
	expect(dark(px(ir, Vector2(1500, 900))), "after fog_reset: right room unexplored", px(ir, Vector2(1500, 900)))


# blocker 2: returning to a played scene must not burn the previous map's vision into its mask
func case_return_to_scene() -> void:
	var b := doc_for(2600, 1400)
	b["tokens"][0]["pos"] = [300, 300]
	var box := _wall(b, "solid", [[150, 150], [450, 150], [450, 450], [150, 450]], "box")
	box["closed"] = true
	await show(b)
	await frames(4)
	if view.fog.is_pending():
		await view.fog.flushed
	await frames(2)
	var path := OUT + "b2_fog.png"
	expect(view.fog_save(path), "scene B fog saved")
	# async autosave (perf P5): same PNG, encoded on a worker
	var holder := {"ok": null}
	var apath := OUT + "b2_fog_async.png"
	expect(view.fog_save(apath, true, func(ok: bool) -> void: holder["ok"] = ok), "async fog save started")
	for i in 120:
		if holder["ok"] != null:
			break
		await get_tree().process_frame
	var ai := Image.load_from_file(apath) if holder["ok"] == true else null
	var si := Image.load_from_file(path)
	expect(ai != null and ai.get_size() == si.get_size() and ai.get_data() == si.get_data(), "async fog save = sync fog save")
	var a := doc_for(2000, 1200)
	a["walls"].clear()
	await show(a)
	await frames(4)
	# back to B: set_map + load the mask synchronously (what Play does)
	view.set_map(b)
	view.fog_load(path)
	var img := await grab("b2_back")
	expect(dark(px(img, Vector2(1525, 625))), "scene B after A: outside B's box still unexplored", px(img, Vector2(1525, 625)))
	expect(not dark(px(img, Vector2(220, 380))), "scene B: own box visible", px(img, Vector2(220, 380)))


# finding 4: the light of an unseen monster must not glow in explored areas
func case_token_light() -> void:
	var d := doc_for(2000, 1200)
	d["tokens"][1]["light"] = {"bright": 2.0, "dim": 3.0, "color": "#ffffff"}
	d["tokens"][1]["pos"] = [1500, 900]
	d["environment"]["darkness"] = 0.6
	await show(d)
	view.set_door_state("door", Model.DOOR_OPEN)
	view.move_token("pc", Vector2(1300, 600))
	await frames(6)
	view.move_token("pc", Vector2(500, 600))
	view.set_door_state("door", Model.DOOR_CLOSED)
	var img := await grab("f4_light")
	var near := px(img, Vector2(1500, 1080))
	var far := px(img, Vector2(1900, 150))
	expect(absi(near.g8 - far.g8) <= 4, "explored room: no glow around the unseen monster's light (near %d vs far %d)" % [near.g8, far.g8], near)


# finding 7: a monster under a roof the players see is not drawn on top of the roof
func case_roof() -> void:
	var d := doc_for(2000, 1200)
	d["walls"].clear()
	var roof := Model.roof("", "rect")
	roof["points"] = [[1100, 100], [1900, 1100]]
	d["roofs"].append(roof)
	d["tokens"][1]["pos"] = [1500, 600]
	await show(d)
	var img := await grab("f7_roof")
	var c := px(img, Vector2(1500, 600))
	expect(not (c.b8 > 200 and c.g8 > 200 and c.r8 < 80), "monster under the roof not drawn on the TV", c)


# finding 5: darkvision area is lit on the TV, the party token is not black
func case_darkvision() -> void:
	var d := doc_for(2000, 1200)
	d["environment"]["darkness"] = 1.0
	d["environment"]["global_light"] = false
	d["tokens"][0]["vision"]["darkvision"] = 4.0
	await show(d)
	var img := await grab("f5_darkvision")
	var c := px(img, Vector2(700, 600))
	expect(c.g8 >= 20, "darkvision area is not black", c)
	var t := brightest(img, Vector2(500, 600), 30.0)
	expect(t.get_luminance() > 0.5, "party token (white disc) readable in darkness", t)
	var out := px(img, Vector2(800, 1100))
	expect(c.g8 > out.g8 + 10, "outside darkvision darker than inside", out)
