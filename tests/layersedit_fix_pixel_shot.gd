extends Node
## Windowed PIXEL test of the layersedit review fixes (KEY layersedit-fix; needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w9-layersedit-fix/pix/last.png 5 '{}' res://tests/layersedit_fix_pixel_shot.gd
## Samples the real player viewport (cull mask 1|4) and the GM viewport of a MapView:
##   F1  a hidden monster's attached marker token, torch object and runtime marker are not on the TV (the GM sees them)
##   F7  a label under a closed roof is not on the TV (the GM sees it); with above_roofs it is
##   F8  eye / opacity of a fixed layer reach a hidden token on the GM view
## Results in /tmp/dmc-shots-w9-layersedit-fix/pix/pix.txt ("FAIL: …" lines, push_error "TEST FAIL" on failure).

const OUT := "/tmp/dmc-shots-w9-layersedit-fix/pix/"

var view: MapView
var pvp: SubViewport
var pcam: Camera2D
var lines: PackedStringArray = []
var fails := 0


func _ok(cond: bool, msg: String) -> void:
	lines.append(("ok: " if cond else "FAIL: ") + msg)
	if not cond:
		fails += 1
		push_error("TEST FAIL " + msg)


func _px(vp: SubViewport, cam: Camera2D, p: Vector2) -> Color:
	var img := vp.get_texture().get_image()
	if img == null:
		return Color(-1, -1, -1)
	var sp := cam.get_canvas_transform() * p
	return img.get_pixelv(Vector2i(clampi(int(sp.x), 0, img.get_width() - 1), clampi(int(sp.y), 0, img.get_height() - 1)))


func _tv(p: Vector2) -> Color:
	return _px(pvp, pcam, p)


func _gm(p: Vector2) -> Color:
	return _px(view.get_map_viewport(), view.camera, p)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _no_vision(t: Dictionary) -> void:
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	OS.low_processor_usage_mode = false
	MapTextures.synchronous = true
	var doc := Model.map("Pix", 1200, 600)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	doc["environment"]["background"] = "#000000"
	var mon := Model.token("Ghoul")
	mon["kind"] = "monster"
	mon["color"] = "#00ff00"
	mon["hidden"] = true
	mon["pos"] = [300.0, 300.0]
	_no_vision(mon)
	var mark := Model.token("Mark")
	mark["kind"] = "npc"
	mark["color"] = "#ff0000"
	mark["frame"] = "attachment"
	mark["size"] = 0.5
	mark["pos"] = [300.0, 180.0]
	_no_vision(mark)
	(doc["tokens"] as Array).append_array([mon, mark])
	# the marker token checks F1 (a token without an image draws a solid disc), the white labels F7
	var roof := Model.roof()
	roof["style"] = "flat"
	roof["auto_hide"] = true
	roof["shadow"] = 0.0
	roof["color"] = "#202020"
	roof["points"] = [[700.0, 150.0], [1100.0, 450.0]]
	(doc["roofs"] as Array).append(roof)
	var under := Model.text_label("XXXX")
	under["pos"] = [800.0, 300.0]
	under["font_size"] = 1.2
	under["color"] = "#ffffff"
	under["outline"] = 0.0
	var on_roof := Model.text_label("XXXX")
	on_roof["pos"] = [1000.0, 300.0]
	on_roof["font_size"] = 1.2
	on_roof["color"] = "#ffffff"
	on_roof["outline"] = 0.0
	on_roof["above_roofs"] = true
	(doc["labels"] as Array).append_array([under, on_roof])
	view = MapView.new()
	view.size = Vector2(1200, 600)
	add_child(view)
	view.set_map(doc)
	pvp = SubViewport.new()
	pvp.size = Vector2i(1200, 600)
	pvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(pvp)
	pcam = view.attach_player_viewport(pvp)
	pcam.set_view(Vector2(600, 300), 1.0)
	view.camera.set_view(Vector2(600, 300), 1.0)
	view.attach_item("token", str(mark["id"]), "token", str(mon["id"]))
	await _frames(10)
	var img := pvp.get_texture().get_image()
	if img != null:
		img.save_png(OUT + "tv.png")
	var gimg := view.get_map_viewport().get_texture().get_image()
	if gimg != null:
		gimg.save_png(OUT + "gm.png")
	var tv_mark := _tv(Vector2(300, 180))
	var gm_mark := _gm(Vector2(300, 180))
	_ok(tv_mark.r < 0.3, "F1 marker token attached to the hidden monster is not on the TV (px %s)" % tv_mark)
	_ok(gm_mark.r > 0.5, "F1 the GM sees the attached marker (px %s)" % gm_mark)
	# the label glyph pixels: scan a small box for white
	_ok(_max_white(true, Rect2(760, 280, 80, 40)) < 0.5, "F7 label under the closed roof is not on the TV")
	_ok(_max_white(false, Rect2(760, 280, 80, 40)) > 0.8, "F7 the GM sees the label under the roof")
	_ok(_max_white(true, Rect2(960, 280, 80, 40)) > 0.8, "F7 label with above_roofs readable on the TV")
	# revealed monster -> marker on the TV
	mon["hidden"] = false
	view.update_token(str(mon["id"]))
	await _frames(5)
	_ok(_tv(Vector2(300, 180)).r > 0.5, "F1 revealed parent: the marker is on the TV (px %s)" % _tv(Vector2(300, 180)))
	# F8: hidden monster + eye / opacity of Characters on the GM view
	mon["hidden"] = true
	view.update_token(str(mon["id"]))
	await _frames(4)
	var g0 := _gm(Vector2(300, 300))
	MapLayers.set_frame_setting(doc, "character", "visible", false)
	view.update_layer_flags()
	await _frames(4)
	var g1 := _gm(Vector2(300, 300))
	MapLayers.set_frame_setting(doc, "character", "visible", true)
	MapLayers.set_frame_setting(doc, "character", "opacity", 0.3)
	view.update_layer_flags()
	await _frames(4)
	var g2 := _gm(Vector2(300, 300))
	_ok(g0.g > 0.2 and g1.g < 0.05, "F8 eye of Characters hides the hidden monster on the GM view (%s -> %s)" % [g0, g1])
	_ok(g2.g > 0.02 and g2.g < g0.g * 0.6, "F8 opacity of Characters dims the hidden monster on the GM view (%s -> %s)" % [g0, g2])
	lines.append("OK (0 failures)" if fails == 0 else "%d failure(s)" % fails)
	var f := FileAccess.open(OUT + "pix.txt", FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines) + "\n")
	print("\n".join(lines))


## Whitest pixel (largest min(r, g, b)) in a map-space box on the TV (tv = true) or the GM view.
func _max_white(tv: bool, r: Rect2) -> float:
	var vp: SubViewport = pvp if tv else view.get_map_viewport()
	var cam: Camera2D = pcam if tv else view.camera
	var img := vp.get_texture().get_image()
	if img == null:
		return -1.0
	var best := 0.0
	var y := r.position.y
	while y < r.end.y:
		var x := r.position.x
		while x < r.end.x:
			var sp := cam.get_canvas_transform() * Vector2(x, y)
			var px := Vector2i(clampi(int(sp.x), 0, img.get_width() - 1), clampi(int(sp.y), 0, img.get_height() - 1))
			var c := img.get_pixelv(px)
			best = maxf(best, minf(c.r, minf(c.g, c.b)))
			x += 2.0
		y += 2.0
	return best
