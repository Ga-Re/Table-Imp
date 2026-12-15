extends Node
## Visual + pixel driver (wave 11, KEY iso): an isometric map with tokens in Play (GM + TV) and in the map editor.
##   ISO_PART=play|editor ISO_LANG=en|de ISO_SIZE=max|min ISO_OUT=/tmp/dmc-shots-w11-iso/ \
##   tools/shot.sh play /tmp/dmc-shots-w11-iso/last.png 3 '{}' res://tests/iso_shot.gd          (part play)
##   tools/shot.sh map_editor /tmp/dmc-shots-w11-iso/last.png 3 '{}' res://tests/iso_shot.gd    (part editor)
## The map: a 2:1 iso picture (diamonds 100 px wide, light parchment) as the locked background, the map's iso grid
## (GREEN, opacity 1) exactly on the picture's diamonds, tokens Aria (size 1, diamond centre), Ogre (size 2, vertex),
## Goblin (size 1).
## Play (<OUT><lang>_<size>_play_*.png + tv_*.png): a circle template (yellow ellipse) and a token drag (the iso footprint
##   outline) — PIXEL checks on the real player window: the green iso grid and the tokens are on the TV, the template /
##   footprint (GM-only overlay) never; the GM view has both. The template's ellipse is half as high as wide.
## Editor (<OUT><lang>_<size>_editor_*.png): grid tool (Isometric, "diamonds" info, the iso note), measure tool circle
##   template (ellipse on the floor), door tool (the reason why doors do not snap).
## Results: <OUT><lang>_<size>_<part>_pixel.txt

const YELLOW := Color("#ffd166")
var OUT := "/tmp/dmc-shots-w11-iso/"
var H: GDScript = load("res://tests/fitsession_host.gd")
var _lang := "en"
var _size := "max"
var _part := "play"
var lines := PackedStringArray()
var _tv_white0 := 0
var fails := 0


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find_method(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find_method(c, method)
		if r != null:
			return r
	return null


func _find_class(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find_class(c, cls)
		if r != null:
			return r
	return null


func _expect(ok: bool, msg: String) -> void:
	lines.append(("ok   " if ok else "FAIL ") + msg)
	if not ok:
		fails += 1
		print("PIXEL FAIL: " + msg)


func _snap(name: String, settle: int = 20) -> void:
	await _frames(settle)
	OS.low_processor_usage_mode = false
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		var p := OUT.path_join("%s_%s_%s.png" % [_lang, _size, name])
		img.save_png(p)
		print("ISO shot ", p)


func _picture() -> Dictionary:
	var im: Image = H.call("make_picture", "iso", Vector2(100, 100), Vector2(0, 0), Vector2i(2000, 1400), false)
	var path := App.ws("iso-keep.png")
	im.save_png(path)
	return Library.import_file(path, {"category": "map_image", "name": "Iso keep"})


func _doc(pic_id: String) -> Dictionary:
	var doc := Model.map("Iso keep", 2000, 1400)
	doc["fog"]["enabled"] = false
	doc["grid"]["type"] = "iso"
	doc["grid"]["px"] = 100.0
	doc["grid"]["offset"] = [0.0, 0.0]
	doc["grid"]["visible"] = true
	doc["grid"]["color"] = "#00ff00"
	doc["grid"]["opacity"] = 1.0
	doc["grid"]["line_width"] = 3.0
	var im := Model.map_image(pic_id)
	im["id"] = "bg"
	im["background"] = true
	im["pos"] = [0.0, 0.0]
	doc["images"].append(im)
	var g: Dictionary = doc["grid"]
	for t: Array in [["Aria", "pc1", 1.0, MapGeo.cell_center(Vector2i(12, 3), g)], ["Ogre", "ogre", 2.0, MapGeo.iso_from_ab(Vector2(16, 6), g)],
			["Goblin", "gob", 1.0, MapGeo.cell_center(Vector2i(10, 7), g)]]:
		var tk := Model.token(str(t[0]))
		tk["id"] = str(t[1])
		tk["size"] = float(t[2])
		tk["pos"] = Store.arr(t[3])
		tk["color"] = "#c0392b" if str(t[1]) == "ogre" else "#2a6fdb"
		doc["tokens"].append(tk)
	return doc


func run() -> void:
	if not OS.get_environment("ISO_OUT").is_empty():
		OUT = OS.get_environment("ISO_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_lang = OS.get_environment("ISO_LANG") if not OS.get_environment("ISO_LANG").is_empty() else "en"
	_size = OS.get_environment("ISO_SIZE") if not OS.get_environment("ISO_SIZE").is_empty() else "max"
	_part = OS.get_environment("ISO_PART") if not OS.get_environment("ISO_PART").is_empty() else "play"
	App.set_language(_lang)
	var win := get_window()
	if _size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var pic := _picture()
	if _part == "editor":
		await _editor(str(pic["id"]))
	else:
		await _play(str(pic["id"]))
	var f := FileAccess.open(OUT.path_join("%s_%s_%s_pixel.txt" % [_lang, _size, _part]), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n%s (%d failures)\n" % ["FAILED" if fails > 0 else "OK", fails])
	f.close()
	print("PIXEL %s (%d failures)" % ["FAILED" if fails > 0 else "OK", fails])

# ---------------------------------------------------------------- Play

func _play(pic_id: String) -> void:
	var item := Library.create_item("map", "Iso keep", {"doc": _doc(pic_id)})
	var c := Campaigns.create_campaign("Iso shots")
	var s := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Keep")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await _frames(12)
	var pv: Control = _find_method(get_tree().root, "align_bar")
	if pv == null:
		_expect(false, "play view found")
		return
	var tools: PlayTools = pv.get("tools")
	var v := Play.get_view()
	Play.open_player_preview(Vector2i(800, 560))
	await _frames(6)
	Play.set_tv_mode("fit")
	await _frames(6)
	get_window().grab_focus()
	v.set_view(Vector2(520, 420), 1.1 if _size == "max" else 0.8)
	var g := v.get_grid()
	# the template: a 2-cell circle on the floor around Aria (an ellipse), the ruler line to the right
	var a := MapGeo.cell_center(Vector2i(12, 3), g)
	tools.set_tool("measure")
	tools.measure_shape = "circle"
	tools.set_template("circle", a, a + Vector2(141.42, 0))
	var el := tools.template_polygon()
	var bb := Rect2(el[0], Vector2.ZERO)
	for q in el:
		bb = bb.expand(q)
	_expect(absf(bb.size.y * 2.0 - bb.size.x) < 2.0, "the circle template is a 2:1 ellipse (%s)" % str(bb.size))
	await _frames(6)
	var tv := await _grab_tv("tv_template")
	var gm := await _grab_gm("gm_template")
	_expect(_count(tv, _is_green) > 300, "TV: the green iso grid is shown (%d px)" % _count(tv, _is_green))
	_expect(_count(gm, _is_green) > 300, "GM: the green iso grid is shown (%d px)" % _count(gm, _is_green))
	_expect(_count(tv, _is_yellow) == 0, "TV: no template pixels (%d)" % _count(tv, _is_yellow))
	_expect(_count(gm, _is_yellow) > 100, "GM: the template is drawn (%d)" % _count(gm, _is_yellow))
	_expect(_count(tv, _is_token_blue) > 50, "TV: the tokens are shown (%d blue px)" % _count(tv, _is_token_blue))
	_tv_white0 = _count(tv, _is_white)
	await _snap("play_1_template", 10)
	# a token drag: the iso footprint outline of the size-2 ogre (GM overlay only)
	tools.set_template("line", a, a)
	tools.set("_m_on", false)
	tools.set_tool("select")
	var to := MapGeo.iso_from_ab(Vector2(14, 9), g)
	v.begin_token_drag("ogre")
	var dp := v.drag_token("ogre", to + Vector2(12, -5))
	tools.set("_press_token", "ogre")
	tools.set("_drag_start", MapGeo.iso_from_ab(Vector2(16, 6), g))
	tools.set("_drag_pos", dp)
	tools.set("_dragging", true)
	tools.redraw()
	await _frames(6)
	var gm2 := await _grab_gm("gm_drag")
	var tv2 := await _grab_tv("tv_drag")
	var fp := MapGeo.footprint_polygon(dp, g, 2.0)
	_expect(fp.size() == 4 and dp.distance_to(to) < 0.01, "the ogre snaps onto a diamond vertex, footprint = 2 × 2 diamonds")
	check_edges(gm2, tv2, v, fp)
	await _snap("play_2_drag", 10)
	tools.set("_dragging", false)
	v.end_token_drag("ogre", false)
	tools.redraw()
	await _light_and_brush(tools, v, g)
	Play.close_player_window()
	await _frames(4)


## iso-fix: a light in darkness is a floor circle (a 2:1 ellipse) on the TV and the GM view, a wall casts its shadow;
## the fog brush ring is the floor ellipse (GM only).
func _light_and_brush(tools: PlayTools, v: MapView, g: Dictionary) -> void:
	var md := v.get_map()
	md["environment"]["darkness"] = 0.92
	v.update_environment()
	var lc := MapGeo.cell_center(Vector2i(18, 10), g)   # (400, 725): on the map, clear of the tokens
	var ld := Model.light()
	ld["id"] = "isofix-light"
	ld["pos"] = Store.arr(lc)
	ld["bright"] = 2.0
	ld["dim"] = 3.0
	ld["color"] = "#ffffff"
	ld["shadows"] = true
	md["lights"].append(ld)
	v.add_item("light", "isofix-light")
	var wl := Model.wall("solid")
	wl["id"] = "isofix-wall"
	wl["points"] = [[lc.x - 110.0, lc.y - 90.0], [lc.x - 110.0, lc.y + 90.0]]
	md["walls"].append(wl)
	v.add_item("wall", "isofix-wall")
	v.set_view(lc, 1.1 if _size == "max" else 0.8)
	await _frames(8)
	var tv := await _grab_tv("tv_light")
	await _grab_gm("gm_light")
	var rect := Play.window.cam.get_view_rect()
	var to_tv := func(p: Vector2) -> Vector2i:
		return Vector2i((p - rect.position) / rect.size * Vector2(tv.get_size()))
	var lum := func(p: Vector2) -> float:
		var q: Vector2i = to_tv.call(p)
		if not Rect2i(Vector2i.ZERO, tv.get_size()).has_point(q):
			return -1.0
		return tv.get_pixelv(q).get_luminance()
	var base: float = lum.call(lc + Vector2(0, 260))
	var ext := Vector2.ZERO
	for d in range(0, 400, 2):
		if float(lum.call(lc + Vector2(d, 0))) > base + 0.06:
			ext.x = d
		if float(lum.call(lc + Vector2(0, d))) > base + 0.06:   # down: no token in the way
			ext.y = d
	_expect(ext.y > 20.0 and absf(ext.x / ext.y - 2.0) < 0.35, "TV: the light is a 2:1 floor ellipse (lit %s px across × %s px down; dim radius 3 cells → 212 × 106)" % [ext.x, ext.y])
	_expect(float(lum.call(lc + Vector2(-170, 0))) < float(lum.call(lc + Vector2(-80, 0))) - 0.05, "TV: the wall west of the light casts a shadow")
	await _snap("play_3_light", 10)
	tools.set_tool("fog_brush")
	tools.set("_hover", lc + Vector2(300, 60))
	tools.redraw()
	await _snap("play_4_brush", 10)
	tools.set_tool("select")


func _grab_tv(tag: String) -> Image:
	await _frames(4)
	OS.low_processor_usage_mode = false
	Play.get_view().queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.window.get_texture().get_image()
	img.save_png(OUT.path_join("%s_%s_%s.png" % [_lang, _size, tag]))
	return img


func _grab_gm(tag: String) -> Image:
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := Play.get_view().get_map_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join("%s_%s_%s.png" % [_lang, _size, tag]))
	return img


static func _is_green(c: Color) -> bool:
	return c.g > 0.75 and c.r < 0.35 and c.b < 0.35


static func _is_yellow(c: Color) -> bool:
	return absf(c.r - YELLOW.r) < 0.08 and absf(c.g - YELLOW.g) < 0.1 and absf(c.b - YELLOW.b) < 0.12


static func _is_token_blue(c: Color) -> bool:
	return c.b > 0.7 and c.r < 0.3 and c.g > 0.3 and c.g < 0.55


static func _is_white(c: Color) -> bool:
	return c.r > 0.93 and c.g > 0.93 and c.b > 0.93


func _count(img: Image, f: Callable) -> int:
	if img == null:
		return -1
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			if f.call(img.get_pixel(x, y)):
				n += 1
	return n


## The footprint outline: points along the polygon's edges (map → GM viewport px) must be white (± 2 px) on the GM view,
## and the same map points on the TV (its camera: Play.window) never.
func check_edges(gm: Image, tv: Image, v: MapView, poly: PackedVector2Array) -> void:
	var k := Vector2(gm.get_size()) / v.get_map_viewport().get_visible_rect().size
	var hit := 0
	var n := 0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		for t in range(1, 10):
			var sp := v.map_to_screen(a.lerp(b, t / 10.0)) * k
			n += 1
			if _white_near(gm, Vector2i(sp), 2):
				hit += 1
	_expect(hit >= n * 0.6, "GM: the footprint outline lies on the 2 × 2 diamond block above the token (%d / %d edge points white)" % [hit, n])
	var tv_white := _count(tv, _is_white)
	_expect(tv_white >= 0 and tv_white <= _tv_white0 + 10, "TV: no footprint outline (white px %d, before the drag %d)" % [tv_white, _tv_white0])


func _white_near(img: Image, p: Vector2i, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var q := p + Vector2i(dx, dy)
			if Rect2i(Vector2i.ZERO, img.get_size()).has_point(q) and _is_white(img.get_pixelv(q)):
				return true
	return false


## Pixels matching f inside the screen bounding box of a map polygon (GM viewport image).
func _count_in(img: Image, f: Callable, v: MapView, poly: PackedVector2Array) -> int:
	if img == null or poly.is_empty():
		return -1
	var r := Rect2(v.map_to_screen(poly[0]), Vector2.ZERO)
	for p in poly:
		r = r.expand(v.map_to_screen(p))
	var k := Vector2(img.get_size()) / v.get_map_viewport().get_visible_rect().size
	var ri := Rect2i(Vector2i(r.position * k) - Vector2i(6, 6), Vector2i(r.size * k) + Vector2i(12, 12)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var n := 0
	for y in range(ri.position.y, ri.end.y):
		for x in range(ri.position.x, ri.end.x):
			if f.call(img.get_pixel(x, y)):
				n += 1
	return n

# ---------------------------------------------------------------- editor

func _editor(pic_id: String) -> void:
	var ed: MapEditorView = _find_class(get_tree().root, "MapEditorView")
	if ed == null:
		_expect(false, "editor view found")
		return
	ed.load_doc(_doc(pic_id))
	await _frames(8)
	ed.view.set_view(Vector2(520, 420), 1.1 if _size == "max" else 0.8)
	ed.set_tool("grid")
	await _snap("editor_1_gridtool", 24)
	ed.set_tool("measure")
	var mt := ed.tool
	mt.set("shape", "circle")
	ed.rebuild_options()
	var g: Dictionary = ed.doc["grid"]
	var c0 := MapGeo.cell_center(Vector2i(12, 3), g)
	mt.set("_pts", PackedVector2Array([c0]))
	mt.set("_cur", c0 + Vector2(212.13, 0))
	mt.call("_update_result")
	mt.call("redraw")
	var el: PackedVector2Array = mt.call("template_polygon")
	var bb := Rect2(el[0], Vector2.ZERO)
	for q in el:
		bb = bb.expand(q)
	_expect(absf(bb.size.y * 2.0 - bb.size.x) < 2.0, "editor: the circle template is a 2:1 ellipse (%s)" % str(bb.size))
	await _snap("editor_2_measure", 16)
	ed.set_tool("door")
	await _snap("editor_3_door", 16)
	# iso-fix: a building rectangle follows the diamonds
	ed.set_tool("building")
	var bid: String = ed.tool.call("add_shape", "rect", PackedVector2Array([MapGeo.iso_from_ab(Vector2(4, 4), g), MapGeo.iso_from_ab(Vector2(8, 7), g)]))
	var on := true
	for wl in ed.doc["walls"]:
		for p in EdOps.pts(wl):
			on = on and MapGeo.lattice_node(p, g).distance_to(p) < 0.05
	_expect(not bid.is_empty() and on, "editor: the building's walls lie on diamond vertices")
	ed.clear_selection()
	await _snap("editor_4_building", 16)
