extends Node
## Visual check of the wave 3 map content (driver for tools/shot.sh):
##   DMC_MAP_SHOT=gm|player|dark|zoom|zoom2|cave tools/shot.sh dashboard /tmp/dmc-shots-mapengine/gm.png 30 '{}' res://tests/map_shot_decor.gd
## Builds a sample map that contains every new element (terrain, water, lava, paths, pattern shapes,
## building, roofs, cave, labels, trace image, scatter) and shows it full-window.

var view: MapView
var doc: Dictionary


static func build_doc() -> Dictionary:
	var d := Model.map("Wave 3 sample", 3600, 2400)
	d["fog"]["enabled"] = false
	d["grid"]["opacity"] = 0.12
	d["terrain"]["enabled"] = true
	d["terrain"]["slots"] = [Model.terrain_slot("dirt"), Model.terrain_slot("stone"), Model.terrain_slot("sand"), Model.terrain_slot("mud"), Model.terrain_slot("snow")]
	d["cave"]["enabled"] = true

	# water: lake (smoothed polygon), river (brush stroke), lava pool
	var lake := Model.water_shape("polygon")
	lake["points"] = [[2300, 250], [2900, 200], [3350, 500], [3250, 900], [2700, 1000], [2250, 700]]
	lake["smooth"] = 1.0
	d["waters"].append(lake)
	var river := Model.water_shape("stroke")
	river["points"] = [[2600, 950], [2500, 1300], [2750, 1650], [2600, 2050], [2700, 2400]]
	river["width"] = 1.6
	river["shore"] = 0.4
	d["waters"].append(river)
	var lava := Model.water_shape("ellipse", "lava")
	lava["points"] = [[300, 1900], [700, 2200]]
	lava["shore"] = 0.35
	lava["depth"] = 0.8
	d["waters"].append(lava)

	# plaza (ellipse pattern with outline) and a brick polygon
	var plaza := Model.pattern_shape("", "ellipse")
	plaza["builtin"] = "cobblestone"
	plaza["points"] = [[1250, 1050], [1950, 1550]]
	plaza["outline_width"] = 0.08
	d["shapes"].append(plaza)
	var yard := Model.pattern_shape("", "polygon")
	yard["builtin"] = "bricks"
	yard["points"] = [[200, 1250], [700, 1200], [800, 1600], [450, 1750], [150, 1550]]
	yard["tex_rotation"] = 20.0
	yard["outline_width"] = 0.06
	d["shapes"].append(yard)

	# roads: dirt road (curved, faded ends), cobbled loop around the plaza, hedge that blocks sight
	var road := Model.path()
	road["points"] = [[0, 1000], [500, 900], [1000, 1150], [1300, 1300]]
	road["fade_end"] = 1.0
	road["smooth"] = 1.0
	d["paths"].append(road)
	var road2 := Model.path()
	road2["points"] = [[1900, 1350], [2300, 1500], [2550, 1500], [3000, 1300], [3600, 1450]]
	road2["smooth"] = 1.0
	road2["z"] = 3
	d["paths"].append(road2)
	var ring := Model.path()
	ring["builtin"] = "gravel_path"
	ring["points"] = [[1150, 1300], [1600, 950], [2050, 1300], [1600, 1650]]
	ring["closed"] = true
	ring["smooth"] = 1.0
	ring["width"] = 0.8
	d["paths"].append(ring)
	var hedge := Model.path()
	hedge["builtin"] = "hedge"
	hedge["points"] = [[900, 1750], [1300, 1850], [1900, 1800], [2200, 1950]]
	hedge["wall_preset"] = "terrain"
	hedge["layer"] = "objects"
	d["paths"].append(hedge)

	# buildings: floor + visible wall + vision wall, with different roofs
	for e in MapBuild.building(PackedVector2Array([Vector2(300, 250), Vector2(900, 650)]), {"floor": {"builtin": "wood_planks"}}):
		(d[MapView.ALL_ARRAYS[e["kind"]]] as Array).append(e["data"])
	for e in MapBuild.building(PackedVector2Array([Vector2(1150, 200), Vector2(1650, 700)]), {"floor": {"builtin": "stone_tiles"}, "wall": {"builtin": "wood_wall"}}):
		(d[MapView.ALL_ARRAYS[e["kind"]]] as Array).append(e["data"])
	for e in MapBuild.building(PackedVector2Array([Vector2(1750, 250), Vector2(2150, 550)]), {"floor": {"builtin": "marble"}, "rotation": 12.0}):
		(d[MapView.ALL_ARRAYS[e["kind"]]] as Array).append(e["data"])
	var r1 := Model.roof()                                   # hidden by the GM: ghost for the GM
	r1["points"] = [[270, 220], [930, 680]]
	r1["hidden"] = true
	d["roofs"].append(r1)
	var r2 := Model.roof()                                   # hip roof, slate
	r2["builtin"] = "roof_slate"
	r2["style"] = "hip"
	r2["points"] = [[1120, 170], [1680, 730]]
	d["roofs"].append(r2)
	var r3 := Model.roof()                                   # gable, thatch, rotated
	r3["builtin"] = "roof_thatch"
	r3["points"] = [[1720, 220], [2180, 580]]
	r3["rotation"] = 12.0
	d["roofs"].append(r3)
	var r4 := Model.roof()                                   # small gable, shingles
	r4["points"] = [[950, 1900], [1250, 2300]]
	d["roofs"].append(r4)

	# labels
	var title := Model.text_label("Rivertown")
	title["pos"] = [1600, 860]
	title["font_size"] = 1.1
	d["labels"].append(title)
	var l2 := Model.text_label("Mirror Lake")
	l2["pos"] = [2800, 600]
	l2["font_size"] = 0.55
	l2["color"] = "#d9f2f7"
	l2["rotation"] = -12.0
	d["labels"].append(l2)
	var l3 := Model.text_label("GM: trapdoor\nunder the rug")
	l3["pos"] = [600, 450]
	l3["font"] = "sans"
	l3["font_size"] = 0.32
	l3["color"] = "#ffd27a"
	l3["gm_only"] = true
	d["labels"].append(l3)

	# trace image (GM only)
	var tr := Model.trace_image("shot-trace")
	tr["pos"] = [2950, 1650]
	tr["scale"] = 1.0
	tr["opacity"] = 0.45
	d["traces"].append(tr)

	# light + player token
	var light := Model.light()
	light["pos"] = [1600, 1300]
	light["bright"] = 4.0
	light["dim"] = 8.0
	d["lights"].append(light)
	var light2 := Model.light()
	light2["pos"] = [1300, 2050]
	light2["color"] = "#9fd0ff"
	d["lights"].append(light2)
	var pc := Model.token("Aria")
	pc["pos"] = [1450, 1250]
	d["tokens"].append(pc)
	return d


static func _bush() -> Texture2D:
	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	for y in 128:
		for x in 128:
			var p := Vector2(x - 64, y - 64)
			var r := p.length() / 60.0
			var wob := 0.85 + 0.15 * sin(p.angle() * 7.0)
			if r < wob:
				var shade := 0.55 + 0.45 * (1.0 - r) + 0.12 * sin(x * 0.7) * sin(y * 0.9)
				img.set_pixel(x, y, Color(0.13 * shade, 0.42 * shade, 0.14 * shade, 1.0))
	return ImageTexture.create_from_image(img)


static func _trace() -> Texture2D:
	var img := Image.create(500, 400, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.95, 0.92, 0.82))
	for i in 10:
		img.fill_rect(Rect2i(i * 50, 0, 3, 400), Color(0.2, 0.3, 0.6))
	for i in 8:
		img.fill_rect(Rect2i(0, i * 50, 500, 3), Color(0.2, 0.3, 0.6))
	img.fill_rect(Rect2i(100, 100, 300, 12), Color(0.1, 0.1, 0.1))
	img.fill_rect(Rect2i(100, 100, 12, 200), Color(0.1, 0.1, 0.1))
	img.fill_rect(Rect2i(100, 288, 300, 12), Color(0.1, 0.1, 0.1))
	img.fill_rect(Rect2i(388, 100, 12, 200), Color(0.1, 0.1, 0.1))
	return ImageTexture.create_from_image(img)


## Paint terrain and dig the cave (needs the view: both live in view.terrain / view.cave).
static func paint(v: MapView) -> void:
	var t := v.terrain
	# dirt around the town, stone in the north-east, sand around the lake, mud at the river, snow patch
	t.paint_stroke(Vector2(200, 800), Vector2(1300, 1200), 1, 2.2, 0.8, 1.0, true)
	t.paint_stroke(Vector2(1300, 1200), Vector2(2100, 1500), 1, 2.6, 0.8, 1.0)
	t.fill_polygon(PackedVector2Array([Vector2(150, 150), Vector2(2300, 120), Vector2(2250, 800), Vector2(200, 780)]), 1, 0.8)
	for p: Vector2 in [Vector2(2300, 250), Vector2(2900, 200), Vector2(3350, 500), Vector2(3250, 900), Vector2(2700, 1000), Vector2(2250, 700)]:
		t.paint(p, 3, 2.6, 0.9, 0.9)
	t.paint_stroke(Vector2(2600, 1000), Vector2(2520, 1320), 4, 1.6, 0.8, 0.9, true)
	t.paint_stroke(Vector2(2520, 1320), Vector2(2750, 1650), 4, 1.6, 0.8, 0.9)
	t.paint_stroke(Vector2(2750, 1650), Vector2(2620, 2400), 4, 1.6, 0.8, 0.9)
	t.paint_stroke(Vector2(3000, 1900), Vector2(3500, 2200), 5, 2.0, 0.7, 1.0, true)
	t.paint_stroke(Vector2(150, 1800), Vector2(900, 2300), 2, 2.8, 0.7, 1.0, true)
	t.paint_stroke(Vector2(1400, 1900), Vector2(2300, 2300), 2, 2.4, 0.7, 0.9, true)
	var c := v.cave
	c.dig_stroke(Vector2(1500, 2050), Vector2(1900, 2150), 1.3)
	c.dig_stroke(Vector2(1900, 2150), Vector2(2250, 2000), 1.0)
	c.dig(Vector2(1350, 2100), 1.9)
	c.dig_stroke(Vector2(1350, 2100), Vector2(1250, 2400), 0.8)
	c.dig(Vector2(1420, 2120), 0.45, 0.2, false)
	v.refresh_cave_walls()


func run() -> void:
	OS.low_processor_usage_mode = false
	var mode := OS.get_environment("DMC_MAP_SHOT")
	var dbg := OS.get_environment("DMC_MAP_DBG")
	if dbg.contains("sync"):
		MapTextures.synchronous = true
	if not dbg.contains("noreg"):
		MapAssets.register_texture("shot-bush", _bush())
		MapAssets.register_texture("shot-trace", _trace())
	doc = build_doc()
	doc["objects"].append_array(MapBuild.scatter(Vector2(3150, 1900), 3.2, ["shot-bush"], 100.0, {"count": 26, "spacing": 0.9, "seed": 4, "scale_min": 0.35, "scale_max": 0.7, "tints": ["#ffffff", "#d8f0c0", "#c0d8a0"]}))
	for arr in ["paths", "shapes", "waters", "roofs", "labels", "traces", "objects", "lights", "walls", "tokens"]:
		if dbg.contains("no_" + arr) or (dbg.contains("only_") and not dbg.contains("only_" + arr)):
			doc[arr] = []
	if dbg.contains("noterrain"):
		doc["terrain"]["enabled"] = false
	if dbg.contains("nocave"):
		doc["cave"]["enabled"] = false
	if mode == "dark":
		doc["environment"]["darkness"] = 0.85
	var holder := ColorRect.new()
	holder.color = Color("#101114")
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(holder)
	view = MapView.new()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.add_child(view)
	view.set_map(doc)
	for i in 4:
		await get_tree().process_frame
	if not dbg.contains("nopaint"):
		paint(view)
	for i in 3:
		await get_tree().process_frame
	match mode:
		"player":
			view.set_player_preview(true)
		"zoom":
			view.set_view(Vector2(1500, 1150), 1.6 * UI.s(1) / 2.0 * 2.0)
		"zoom2":
			view.set_view(Vector2(2600, 900), 1.6 * UI.s(1) / 2.0 * 2.0)
		"cave":
			view.set_view(Vector2(1650, 2080), 2.2 * UI.s(1) / 2.0 * 2.0)
		"roofs":
			view.gm_roof_alpha = 0.45
			view.set_view(Vector2(1250, 450), 1.5 * UI.s(1) / 2.0 * 2.0)
	var guard := 120
	while MapTextures.is_pending() and guard > 0:
		guard -= 1
		await get_tree().process_frame
	print("map_shot_decor: mode=%s derived walls=%d water animating=%s" % [mode, view.derived_walls().size(), view.is_water_animating()])
