extends Node
## Visual driver for the wave-8 review round 2 (KEY mapgap-fix):
##   tools/shot.sh map_editor /tmp/dmc-shots-w8-mapgap-fix/r2/en/corridor.png 40 '{"s": "corridor", "min": true}' res://tests/mapgap_fix2_shot.gd
## Scenarios ("s"):
##   corridor  4200 × 420 picture, 140 px grid through 37/11, as background of an empty map: the map grid lies on the
##             picture's lines, Grid crossing 37 / 11 (reviewer: 37 / 0, 11 px off)
##   bond      ⅓ running bond floor, no grid: "estimated" + the neutral pattern note, no grid applied
##   hex       pointy-top hex picture: "estimated" + "shows a hex grid (pointy-top rows)", button "Use hex grid"
##   hexapply  the same after "Use hex grid": the map's hex grid lies on the picture's hexes
##   librow    (view "library") detail of a video map without a poster frame: empty field "unknown", no endless
##             "detecting the grid …" but "No poster frame to analyse yet – enter the cell size of the video."
## "min": true → minimum window 1100 × 680. German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.

const Gen := preload("res://tests/mapgap_fix_detect_test.gd")
const R2 := preload("res://tests/mapgap_fix2_test.gd")


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _import(img: Image, file: String, name: String) -> Dictionary:
	var path := App.ws(file)
	img.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": name})


func _wait_detect(id: String) -> void:
	for i in 400:
		if not Library.is_detecting_grid(id) and not Library.needs_grid_detection(id):
			break
		await get_tree().process_frame


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "corridor"))
	if bool(args.get("min", false)):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(8)
	await Library.wait_idle()
	var r2: Node = R2.new()
	var gen: Node = Gen.new()
	gen.set("rng", RandomNumberGenerator.new())
	(gen.get("rng") as RandomNumberGenerator).seed = 42
	r2.set("g", gen)
	if scenario == "librow":
		var vid := Library.create_item("video", "Swamp (video map)", {"category": "map_video", "meta": {"w": 1920, "h": 1080, "duration": 12.0}}) \
			if str(args.get("kind", "video")) == "video" else Library.create_item("image", "Old map", {"category": str(args.get("cat", "map_image")), "meta": {"w": 2000, "h": 1500}})
		App.navigate("library", {"item_id": str(vid["id"])})
		await _frames(30)
		print("librow problem: %s" % Library.grid_detection_problem(str(vid["id"])))
		# the idle app draws nothing more (low-processor mode) → shot.gd's frame_post_draw would never come
		App.set_continuous("mapgap_fix2_shot", true)
		r2.free()
		gen.free()
		return
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Cellar", {"doc": Model.map("Cellar", 1000, 800)})
	ed.open_map(str(item["id"]))
	await _frames(6)
	ed.show_map_properties()
	await _frames(4)
	var p := ed.map_panel
	var img: Image
	var name := ""
	match scenario:
		"corridor":
			img = gen.call("grid_over", r2.call("_base", 4200, 420), 140.0, Vector2(37, 11), 3, Color(0, 0, 0, 0.6))
			name = "Corridor"
		"bond":
			img = r2.call("bond", 2400, 1800, 120, 40, 40, 4)
			name = "Cellar bricks"
		_:
			img = r2.call("hexpic", 2000, 1500, "hex_h", 100.0, Vector2(23, 31))
			name = "Hex island"
	var it := _import(img, scenario + ".png", name)
	var aid := str(it.get("id", ""))
	await _wait_detect(aid)
	p.set_background(aid)
	await _wait_detect(aid)
	await _frames(4)
	if scenario == "hexapply":
		p.use_hex_grid()
		await _frames(2)
	p.rebuild()
	await _frames(2)
	if scenario == "corridor":
		ed.view.fit_rect(Rect2(0, 0, 900, 420), false, 10.0)    # the left end: lines and map grid visible
	else:
		ed.view.fit(false)
	p.reveal("background")
	print("status: %s grid: %s" % [str(MapProps.grid_status(Library.get_item(aid))), str(ed.doc["grid"])])
	r2.free()
	gen.free()
	ed.view.queue_redraw()
	await _frames(30)
