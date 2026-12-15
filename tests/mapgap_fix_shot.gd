extends Node
## Visual driver for the wave-8 review fixes (KEY mapgap-fix):
##   tools/shot.sh map_editor /tmp/dmc-shots-w8-mapgap-fix/en/bricks.png 40 '{"s": "bricks", "min": true}' res://tests/mapgap_fix_shot.gd
## Scenarios ("s"):
##   bricks   gridless brick floor "Old cellar floor" as background of an empty map: no grid detected/applied,
##            Map tab says "estimated" + "a floor pattern (bricks …), not a grid" (reviewer: 60 px "detected")
##   tiles    gridless tile floor: "please check" + "may be floor tiles rather than a drawn grid"
##   stretch  1400² picture with a 140 px grid stretched to 1750 × 1120, box calibration over 5 × 3 cells running:
##            the preview lies on the picture's lines, label "… px per cell · picture 140 px"
##   wrapped  the doc Play builds for a scene whose map is a detected picture (Play.map_doc_for) shown by MapView:
##            grid on the picture's lines (offset 30/40, not 0/0)
##   ppc      detected 100 px picture (crossing 30/40), "50" typed into Image px / cell: Grid crossing row 30/40
## "min": true → minimum window 1100 × 680. German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.

const M := {}
const Gen := preload("res://tests/mapgap_fix_detect_test.gd")
const Pics := preload("res://tests/mapgap_detect_test.gd")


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
	for i in 300:
		if not Library.is_detecting_grid(id) and not Library.needs_grid_detection(id):
			break
		await get_tree().process_frame


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "bricks"))
	if bool(args.get("min", false)):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(8)
	await Library.wait_idle()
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
	var gen: Node = Gen.new()
	gen.set("rng", RandomNumberGenerator.new())
	(gen.get("rng") as RandomNumberGenerator).seed = 42
	match scenario:
		"bricks", "tiles":
			var img: Image = gen.call("bricks", 2400, 1800, 120, 60, 4) if scenario == "bricks" else gen.call("tiles", 2400, 1800, 64, 3)
			var it := _import(img, scenario + ".png", "Old cellar floor" if scenario == "bricks" else "Tiled hall floor")
			await _wait_detect(str(it.get("id", "")))
			p.set_background(str(it.get("id", "")))
			await _wait_detect(str(it.get("id", "")))
			await _frames(4)
			ed.view.fit()
			p.reveal("background")
			print("status: %s" % str(MapProps.grid_status(Library.get_item(str(it.get("id", ""))))))
		"stretch":
			var img2 := Pics.make(1400, 1400, 140.0, Vector2(37, 11), {"texture": true, "alpha": 0.6, "thick": 3, "seed": 4})
			var it2 := _import(img2, "stretch.png", "Square hall")
			ed.load_doc(Model.map("Stretched", 1750, 1120))
			await _frames(2)
			p.set_background(str(it2.get("id", "")))
			await _wait_detect(str(it2.get("id", "")))
			ed.doc["size"] = [1750.0, 1120.0]
			ed.view.update_size()
			p.set_fit("stretch")
			await _frames(4)
			ed.view.fit()
			p.reveal("grid")
			await _frames(2)
			ed.align_background()   # wave 11 (fiteditor, M11): "Align map …" replaced the box calibration
			if ed.fit.question != null:
				ed.fit.confirm_question()
			p.reveal("grid")
		"wrapped":
			var img3 := Pics.make(1500, 1100, 100.0, Vector2(30, 40), {"texture": true, "alpha": 0.6, "thick": 3, "seed": 4})
			var it3 := _import(img3, "ruins.png", "Ruins")
			await _wait_detect(str(it3.get("id", "")))
			var doc := Play.map_doc_for(str(it3.get("id", "")))
			print("wrapped before: %s" % str(doc["grid"]))
			ed.load_doc(doc)
			await _frames(4)
			print("wrapped shown: %s" % str(ed.view.get_grid()))
			ed.view.fit()
			p.reveal("grid")
		"ppc":
			var img4 := Pics.make(1500, 1100, 100.0, Vector2(30, 40), {"texture": true, "alpha": 0.6, "thick": 3, "seed": 4})
			var it4 := _import(img4, "ruins.png", "Ruins")
			ed.load_doc(Model.map("Ruins", 1000, 800))
			await _frames(2)
			p.set_background(str(it4.get("id", "")))
			await _wait_detect(str(it4.get("id", "")))
			await _frames(2)
			var e: LineEdit = p.get("_ppc_edit")
			e.text = "50"
			e.text_submitted.emit("50")
			await _frames(2)
			ed.view.fit()
			p.reveal("background")
	gen.free()
	ed.view.queue_redraw()
	await _frames(30)
