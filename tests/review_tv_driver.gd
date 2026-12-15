extends Node
## Reviewer driver (TV display + fog lens). tools/shot.sh play <out.png> 5 '{"case":"basic"}' res://tests/review_tv_driver.gd
## Builds its own bright test map so leaks are measurable by pixel value.

const OUT := "/tmp/dmc-review-tv/"
const FLOOR := "review-tv-floor"

var view: MapView
var d: Dictionary
var args: Dictionary = {}


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func floor_image(w: int, h: int) -> Image:
	# 50 px checker of two saturated mid-bright colours
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(150, 40, 110))
	var y := 0
	while y < h:
		var x := (y / 50 % 2) * 50
		while x < w:
			img.fill_rect(Rect2i(x, y, 50, 50), Color8(40, 150, 70))
			x += 100
		y += 50
	return img


static func build_doc(w: int = 2000, h: int = 1200) -> Dictionary:
	if not MapAssets.exists(FLOOR):
		MapAssets.register_texture(FLOOR, ImageTexture.create_from_image(floor_image(2000, 1200)))
	var doc := Model.map("Review map", w, h)
	var img := Model.map_image(FLOOR)
	doc["images"].append(img)
	doc["grid"]["visible"] = false
	_wall(doc, "solid", [[1000, 0], [1000, 550]], "w_top")
	_wall(doc, "solid", [[1000, 650], [1000, 1200]], "w_bot")
	_wall(doc, "door", [[1000, 550], [1000, 650]], "door")
	_wall(doc, "secret", [[400, 0], [400, 100]], "secret")
	_token(doc, "pc", "Hero", "pc", [500, 600], "#ffffff")
	_token(doc, "mon", "Monster", "monster", [1500, 300], "#00ffff")
	var hid := _token(doc, "hid", "Hidden", "npc", [300, 300], "#ffff00")
	hid["hidden"] = true
	var torch := _token(doc, "torchmon", "Torchmon", "monster", [1500, 900], "#0000ff")
	torch["light"] = {"bright": 2.0, "dim": 3.0, "color": "#ffffff"}
	var note := Model.map_note("Secret note")
	note["pos"] = [300, 900]
	doc["notes"].append(note)
	var region := Model.region("Right room")
	region["points"] = [[1000, 0], [2000, 0], [2000, 1200], [1000, 1200]]
	region["id"] = "r_right"
	doc["regions"].append(region)
	var text := Model.drawing("rect")
	text["points"] = [[600, 200], [800, 300]]
	text["fill"] = "#ffffffff"
	text["gm_only"] = true
	doc["drawings"].append(text)
	var l := Model.light()
	l["pos"] = [700, 900]
	l["id"] = "lamp"
	doc["lights"].append(l)
	return doc


static func _wall(doc: Dictionary, preset: String, pts: Array, id: String) -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = pts
	w["id"] = id
	doc["walls"].append(w)
	return w


static func _token(doc: Dictionary, id: String, name: String, kind: String, pos: Array, color: String) -> Dictionary:
	var t := Model.token(name)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = pos
	t["color"] = color
	t["hp"] = 5
	t["hp_max"] = 10
	doc["tokens"].append(t)
	return t


func seed_data(doc: Dictionary, n_scenes: int = 2) -> Dictionary:
	var c := Campaigns.create_campaign("Review")
	var session := Campaigns.create_session(str(c["id"]), "S1")
	var item: Dictionary = Library.create_item("map", "Review map", {"doc": doc})
	var scenes: Array = []
	for i in n_scenes:
		var s := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Scene %d" % i)
		s["map_id"] = str(item["id"])
		Campaigns.save_scene(s)
		scenes.append(s)
	return {"campaign": c, "session": session, "scenes": scenes, "map_id": str(item["id"])}


## map position -> pixel in the (unrotated) player window texture
func pp(p: Vector2) -> Vector2i:
	var w := Play.window
	var s := Vector2(w.size)
	return Vector2i(((p - w.get_center()) * w.get_zoom() + s * 0.5).round())


func shot(tag: String) -> Image:
	await _frames(12)
	await RenderingServer.frame_post_draw
	var img: Image = Play.window.get_texture().get_image()
	img.save_png(OUT + tag + "_player.png")
	var gm := get_tree().root.get_texture().get_image()
	gm.save_png(OUT + tag + "_gm.png")
	return img


func px(img: Image, p: Vector2) -> String:
	var q := pp(p)
	if q.x < 0 or q.y < 0 or q.x >= img.get_width() or q.y >= img.get_height():
		return "oob"
	var c := img.get_pixelv(q)
	return "(%d,%d,%d)" % [c.r8, c.g8, c.b8]


func report(tag: String, img: Image, pts: Dictionary) -> void:
	var parts := PackedStringArray()
	for k: String in pts:
		parts.append("%s=%s" % [k, px(img, pts[k])])
	print("RV %s: %s" % [tag, "  ".join(parts)])


## max channel value over a map rect in the player image
func maxv(img: Image, r: Rect2) -> int:
	var a := pp(r.position)
	var b := pp(r.end)
	var m := 0
	for y in range(maxi(0, a.y), mini(img.get_height(), b.y)):
		for x in range(maxi(0, a.x), mini(img.get_width(), b.x)):
			var c := img.get_pixel(x, y)
			m = maxi(m, maxi(c.r8, maxi(c.g8, c.b8)))
	return m


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	args = raw if raw is Dictionary else {}
	DirAccess.make_dir_recursive_absolute(OUT)
	await Library.wait_idle()
	var c := str(args.get("case", "basic"))
	print("RV case ", c)
	await call("case_" + c)
	print("RV done ", c)


func start(doc: Dictionary, n_scenes: int = 2) -> void:
	d = seed_data(doc, n_scenes)
	Play.start_scene(d["scenes"][0])
	await _frames(10)
	view = Play.get_view()
	Play.open_player_preview(Vector2i(1280, 720))
	Play.set_tv_option("smooth", false)
	Play.set_tv_mode("fit")
	await _frames(10)


const PTS := {
	"left_floor": Vector2(125, 625), "right_floor": Vector2(1725, 625), "outside": Vector2(-20, 600),
	"hidden_tok": Vector2(315, 315), "mon": Vector2(1515, 315), "torchmon": Vector2(1515, 915), "torch_glow": Vector2(1580, 980),
	"door_icon": Vector2(1000, 600), "gm_rect": Vector2(700, 250), "note": Vector2(300, 900), "lamp_icon": Vector2(700, 900),
	"secret": Vector2(400, 50), "pc": Vector2(515, 615), "edge_r": Vector2(1010, 300), "edge_r2": Vector2(1024, 300),
}


func case_basic() -> void:
	await start(build_doc())
	var img := await shot("b1_start")
	report("1 start (right unexplored)", img, PTS)
	print("RV 1 max over right half: ", maxv(img, Rect2(1012, 0, 988, 1200)), "  max over left margin outside map: ", maxv(img, Rect2(-60, 0, 58, 1200)))
	# select + tools: selection outline / TV rect must not leak
	Play.set_selected("pc")
	# open the door
	Play.toggle_door("door")
	img = await shot("b2_door_open")
	report("2 door open", img, PTS)
	# walk in
	view.move_token("pc", Vector2(1300, 600))
	img = await shot("b3_inside")
	report("3 pc inside right", img, PTS)
	# walk back, close door -> right is explored, not visible
	view.move_token("pc", Vector2(500, 600))
	await _frames(4)
	Play.toggle_door("door")
	img = await shot("b4_explored")
	report("4 right explored-not-visible", img, PTS)
	var before := img
	# GM moves the torch monster inside the unseen room
	view.move_token("torchmon", Vector2(1500, 500))
	img = await shot("b5_torch_moved")
	report("5 torchmon moved to (1500,500)", img, PTS)
	var pts2 := {"old_glow": Vector2(1580, 980), "new_glow": Vector2(1580, 580), "new_glow2": Vector2(1420, 440)}
	report("5 before", before, pts2)
	report("5 after ", img, pts2)
	# fog reset
	Play.fog_reset()
	img = await shot("b6_reset")
	report("6 after fog reset", img, PTS)
	print("RV 6 max over right half: ", maxv(img, Rect2(1012, 0, 988, 1200)))
	# manual reveal of a rect in the right room: monster inside appears
	view.fog_reveal_rect(Rect2(1400, 200, 300, 300))
	Play.mark_fog_dirty()
	img = await shot("b7_manual")
	report("7 manual reveal (1400,200,300,300)", img, PTS)
	report("7 inside/outside", img, {"in": Vector2(1425, 225), "in_edge": Vector2(1404, 350), "out_edge": Vector2(1390, 350), "out8": Vector2(1392, 350), "out": Vector2(1375, 350)})
	# save state for restart test
	Play.save_now()
	print("RV fog.png exists: ", FileAccess.file_exists(Play.fog_path()), " ", Play.fog_path())


## scene switch: explored fog of scene 0 must not appear in scene 1 (same map item, first start)
func case_switch() -> void:
	await start(build_doc())
	Play.toggle_door("door")
	view.move_token("pc", Vector2(1300, 600))
	await _frames(6)
	view.fog_reveal_rect(Rect2(1400, 800, 400, 300))
	var img := await shot("s1_scene0")
	report("scene0 explored", img, PTS)
	print("RV scene0 revealed_fraction ", view.fog.revealed_fraction())
	Play.switch_scene(d["scenes"][1])
	await _frames(10)
	Play.set_tv_mode("fit")
	img = await shot("s2_scene1")
	report("scene1 FIRST START (expect right_floor/mon/torchmon black)", img, PTS)
	print("RV scene1 max over right half: ", maxv(img, Rect2(1012, 0, 988, 1200)), " revealed_fraction ", view.fog.revealed_fraction())
	print("RV scene1 token mon player_visible=", view.get_token_node("mon").player_visible, " torchmon=", view.get_token_node("torchmon").player_visible)
	# reset scene
	Play.switch_scene(d["scenes"][0])
	await _frames(10)
	Play.set_tv_mode("fit")
	img = await shot("s3_back")
	report("back in scene0 (expect explored restored)", img, PTS)
	Play.reset_scene()
	await _frames(10)
	Play.set_tv_mode("fit")
	img = await shot("s4_reset_scene")
	report("scene0 after reset_scene (expect right black)", img, PTS)
	print("RV reset_scene max over right half: ", maxv(img, Rect2(1012, 0, 988, 1200)), " revealed_fraction ", view.fog.revealed_fraction())
	# stop + start other
	Play.stop()
	await _frames(5)
	Play.start_scene(d["scenes"][0])
	await _frames(10)
	Play.set_tv_mode("fit")
	img = await shot("s5_restart")
	report("scene0 after stop/start", img, PTS)
