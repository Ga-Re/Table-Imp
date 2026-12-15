extends "res://tests/review_tv_cases2.gd"
## Reviewer driver part 3 (TV + fog): stale vision polygons across scenes with DIFFERENT map sizes,
## frame-by-frame capture right after scene switch / window open (flash of unfogged map?).
## run: /tmp/dmc-review-tv/run3.sh <case>


func grab() -> Image:
	await RenderingServer.frame_post_draw
	return Play.window.get_texture().get_image()


func maxall(img: Image) -> int:
	var m := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			m = maxi(m, maxi(c.r8, maxi(c.g8, c.b8)))
	return m


## count of pixels brighter than thr inside a map rect
func bright(img: Image, r: Rect2, thr: int = 12) -> int:
	var a := pp(r.position)
	var b := pp(r.end)
	var n := 0
	for y in range(maxi(0, a.y), mini(img.get_height(), b.y)):
		for x in range(maxi(0, a.x), mini(img.get_width(), b.x)):
			var c := img.get_pixel(x, y)
			if maxi(c.r8, maxi(c.g8, c.b8)) > thr:
				n += 1
	return n


static func doc_b() -> Dictionary:
	# 2600x1400, PC boxed into a small closed room in the top-left corner (0..300)
	var doc := Model.map("Review map B", 2600, 1400)
	if not MapAssets.exists(FLOOR):
		MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(floor_image(2000, 1200)))
	var img := Model.map_image(FLOOR)
	doc["images"].append(img)
	doc["grid"]["visible"] = false
	_wall(doc, "solid", [[300, 0], [300, 300]], "b1")
	_wall(doc, "solid", [[0, 300], [300, 300]], "b2")
	_token(doc, "pcb", "Hero", "pc", [150, 150], "#ffffff")
	_token(doc, "monb", "Monster", "monster", [1500, 900], "#00ffff")
	return doc


## A (2000x1200, PC sees whole left+right room) -> B (2600x1400, saved state, PC boxed in a corner)
func case_stale() -> void:
	var c := Campaigns.create_campaign("Review")
	var session := Campaigns.create_session(str(c["id"]), "S1")
	var doc_a := build_doc()
	(doc_a["walls"] as Array).clear()
	var ia: Dictionary = Library.create_item("map", "Map A", {"doc": doc_a})
	var ib: Dictionary = Library.create_item("map", "Map B", {"doc": doc_b()})
	var sa := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Scene A")
	sa["map_id"] = str(ia["id"])
	Campaigns.save_scene(sa)
	var sb := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Scene B")
	sb["map_id"] = str(ib["id"])
	Campaigns.save_scene(sb)
	# 1. play B once (first start), so that it has a saved state
	Play.start_scene(sb)
	await _frames(10)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.set_tv_mode("fit")
	var img := await shot("st1_b_first")
	print("RV B first: in_room=", px(img, Vector2(125, 125)), " far=", px(img, Vector2(1525, 625)), " bright px outside room=", bright(img, Rect2(320, 0, 2280, 1400)) + bright(img, Rect2(0, 320, 2600, 1080)))
	Play.save_now()
	# 2. play A: no walls -> PC sees the whole 2000x1200 map
	Play.switch_scene(sa)
	await _frames(10)
	Play.set_tv_mode("fit")
	img = await shot("st2_a")
	print("RV A: far=", px(img, Vector2(1725, 625)))
	# 3. back to B (saved state + fog.png): nothing outside the corner room may be explored
	Play.switch_scene(sb)
	Play.set_tv_mode("fit")
	var worst := 0
	for i in 8:
		var f := await grab()
		var n := bright(f, Rect2(320, 0, 2280, 1400)) + bright(f, Rect2(0, 320, 2600, 1080))
		print("RV   frame %d after switch: bright px outside room=%d  far=%s" % [i, n, px(f, Vector2(1525, 625))])
		worst = maxi(worst, n)
	Play.set_tv_mode("fit")
	img = await shot("st3_b_again")
	var n2 := bright(img, Rect2(320, 0, 2280, 1400)) + bright(img, Rect2(0, 320, 2600, 1080))
	print("RV B again (settled): in_room=", px(img, Vector2(125, 125)), " far(1525,625)=", px(img, Vector2(1525, 625)), " mon(1515,915)=", px(img, Vector2(1515, 915)), " bright px outside room=", n2)
	Play.save_now()
	await _frames(4)
	var saved := Image.load_from_file(Play.fog_path())
	if saved != null:
		var q := saved.get_pixel(int(1525 * saved.get_width() / 2600.0), int(625 * saved.get_height() / 1400.0))
		print("RV saved fog.png of B at (1525,625): R=", q.r8, " G=", q.g8, "  size=", saved.get_size())
	# 4. Reset fog in B
	Play.fog_reset()
	img = await shot("st4_b_reset")
	print("RV B after 'Reset fog': bright px outside room=", bright(img, Rect2(320, 0, 2280, 1400)) + bright(img, Rect2(0, 320, 2600, 1080)))


## frame-by-frame after opening the window mid-scene and after first start of a scene
func case_flash() -> void:
	d = seed_data(build_doc(), 2)
	Play.start_scene(d["scenes"][0])
	await _frames(10)
	view = Play.get_view()
	Play.set_tv_option("smooth", false)
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_mode("fit")
	for i in 6:
		var f := await grab()
		print("RV open frame %d: size=%s bright right half=%d  hidden_tok=%s mon=%s" % [i, f.get_size(), bright(f, Rect2(1030, 0, 970, 1200)), px(f, PTS["hidden_tok"]), px(f, PTS["mon"])])
	# fog disabled -> enabled
	Play.set_fog_enabled(false) if Play.has_method("set_fog_enabled") else view.set_fog_enabled(false)
	await _frames(6)
	var g := await grab()
	print("RV fog off: bright right half=", bright(g, Rect2(1030, 0, 970, 1200)), " hidden_tok=", px(g, PTS["hidden_tok"]), " note=", px(g, PTS["note"]), " gm_rect=", px(g, PTS["gm_rect"]))
	g.save_png(OUT + "fl_fog_off_player.png")
	Play.set_fog_enabled(true) if Play.has_method("set_fog_enabled") else view.set_fog_enabled(true)
	for i in 4:
		var f := await grab()
		print("RV fog on frame %d: bright right half=%d" % [i, bright(f, Rect2(1030, 0, 970, 1200))])
	# blackout off / unfreeze
	Play.window.set_blackout(true)
	await _frames(4)
	Play.window.set_blackout(false)
	for i in 3:
		var f := await grab()
		print("RV blackout off frame %d: bright right half=%d" % [i, bright(f, Rect2(1030, 0, 970, 1200))])
	# stop: what does the TV show?
	Play.stop()
	for i in 4:
		var f := await grab()
		print("RV after stop frame %d: max=%d" % [i, maxall(f)])
	Play.start_scene(d["scenes"][1])
	Play.set_tv_mode("fit")
	for i in 6:
		var f := await grab()
		print("RV start scene1 frame %d: bright right half=%d mon=%s" % [i, bright(f, Rect2(1030, 0, 970, 1200)), px(f, PTS["mon"])])


## first start of a scene whose map only has monster tokens (placed in the editor) + a campaign with characters
func case_autoplace() -> void:
	var doc := build_doc()
	var toks: Array = doc["tokens"]
	var keep: Array = []
	for t: Dictionary in toks:
		if str(t["id"]) in ["mon", "torchmon"]:
			keep.append(t)
	doc["tokens"] = keep
	d = seed_data(doc, 1)
	var camp: Dictionary = d["campaign"]
	var ids: Array = []
	for nm in ["Aria", "Borin", "Cyra"]:
		var ch := Model.character(nm)
		Campaigns.save_character(ch)
		ids.append(ch["id"])
	camp["character_ids"] = ids
	Campaigns.save_campaign(camp)
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.start_scene(d["scenes"][0])
	view = Play.get_view()
	Play.set_tv_mode("fit")
	var f := await grab()
	print("RV autoplace frame0: bright right half=", bright(f, Rect2(1030, 0, 970, 1200)), " mon=", px(f, PTS["mon"]))
	var img := await shot("ap1")
	for t: Dictionary in Play.tokens():
		print("RV   token ", t["name"], " kind=", t["kind"], " pos=", t["pos"])
	print("RV autoplace settled: bright right half=", bright(img, Rect2(1030, 0, 970, 1200)), " bright left half=", bright(img, Rect2(0, 0, 970, 1200)), " mon=", px(img, PTS["mon"]), " mon player_visible=", view.get_token_node("mon").player_visible, " tv ready=", Play.tv["ready"])


## a monster inside a roofed building, PC outside looking in through the open door
func case_roof() -> void:
	var doc := build_doc()
	(doc["lights"] as Array).clear()
	var r := Model.roof()
	r["id"] = "roof1"
	r["style"] = "flat"
	r["points"] = [[1000, 0], [2000, 1200]]
	doc["roofs"].append(r)
	# monster straight behind the door, in the PC's line of sight
	(doc["tokens"][1] as Dictionary)["pos"] = [1500, 600]
	await start(doc, 1)
	Play.toggle_door("door")
	var img := await shot("rf1_outside")
	print("RV roof: is_roof_hidden=", view.is_roof_hidden("roof1"), " mon player_visible=", view.get_token_node("mon").player_visible)
	print("RV roof: monster px(1515,615)=", px(img, Vector2(1515, 615)), " roof next to it (1425,625)=", px(img, Vector2(1425, 625)), " (1575,575)=", px(img, Vector2(1575, 575)), " left floor=", px(img, Vector2(125, 625)))
	view.move_token("mon", Vector2(1700, 600))
	var img2 := await shot("rf2_moved")
	print("RV roof: after GM moved monster to (1700,600): old=", px(img2, Vector2(1515, 615)), " new(1715,615)=", px(img2, Vector2(1715, 615)), " diff ", diff(img, img2))
