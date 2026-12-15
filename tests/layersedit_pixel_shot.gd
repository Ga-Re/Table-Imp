extends Node
## Windowed PIXEL test of the fixed layer frame (wave 9, KEY layersedit; needs a renderer):
##   tools/shot.sh dashboard /tmp/dmc-shots-w9-layersedit/pix/frame.png 5 '{}' res://tests/layersedit_pixel_shot.gd
## Samples a real player viewport (cull mask 1|4) of a MapView: an overhead roof covers a character token, the
## opacity of a sub-layer and of a fixed layer reach the TV, a hidden fixed layer disappears, a GM-only sub-layer
## is invisible to the players. Results in /tmp/dmc-shots-w9-layersedit/pix/frame.txt ("ERROR: TEST FAIL …" on failure).

const OUT := "/tmp/dmc-shots-w9-layersedit/pix/"

var view: MapView
var pvp: SubViewport
var lines: PackedStringArray = []
var fails := 0


func _ok(cond: bool, msg: String) -> void:
	lines.append(("ok: " if cond else "FAIL: ") + msg)
	if not cond:
		fails += 1
		push_error("TEST FAIL " + msg)


func _px(p: Vector2) -> Color:
	var img := pvp.get_texture().get_image()
	if img == null:
		return Color(-1, -1, -1)
	var sp := pvp.get_camera_2d().get_canvas_transform() * p
	return img.get_pixelv(Vector2i(clampi(int(sp.x), 0, img.get_width() - 1), clampi(int(sp.y), 0, img.get_height() - 1)))


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	OS.low_processor_usage_mode = false
	MapTextures.synchronous = true
	var doc := Model.map("Pixel", 1000, 600)
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	doc["environment"]["background"] = "#000000"
	var tok := Model.token("Red")
	tok["color"] = "#ff0000"
	tok["pos"] = [200.0, 300.0]
	tok["size"] = 1.0
	tok["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	(doc["tokens"] as Array).append(tok)
	var roof := Model.roof()
	roof["style"] = "flat"
	roof["auto_hide"] = false
	roof["shadow"] = 0.0
	roof["points"] = [[100.0, 200.0], [300.0, 400.0]]
	(doc["roofs"] as Array).append(roof)
	var rect := Model.drawing("rect")
	rect["points"] = [[500.0, 200.0], [700.0, 400.0]]
	rect["fill"] = "#ffffffff"
	rect["stroke"] = "#ffffff"
	(doc["drawings"] as Array).append(rect)
	var gm_rect := Model.drawing("rect")
	gm_rect["points"] = [[800.0, 200.0], [950.0, 400.0]]
	gm_rect["fill"] = "#ffffffff"
	gm_rect["layer"] = "gmdraw"
	(doc["layers"] as Array).append(Model.sublayer("gmdraw", "GM drawings", "drawing", {"gm_only": true}))
	(doc["drawings"] as Array).append(gm_rect)
	view = MapView.new()
	view.size = Vector2(1000, 600)
	add_child(view)
	view.set_map(doc)
	pvp = SubViewport.new()
	pvp.size = Vector2i(1000, 600)
	pvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(pvp)
	var cam := view.attach_player_viewport(pvp)
	cam.set_view(Vector2(500, 300), 1.0)
	await _frames(8)
	var under := _px(Vector2(222, 318))
	_ok(under.r < 0.9 or under.g > 0.2, "overhead roof covers the character token on the TV (px %s)" % under)
	roof["layer"] = "objects"
	view.update_layers()
	view.update_item("roof", str(roof["id"]))
	await _frames(4)
	var open := _px(Vector2(222, 318))
	_ok(open.r > 0.8 and open.g < 0.3, "roof on a normal Props sub-layer: the token is above it (px %s)" % open)
	var full := _px(Vector2(600, 300))
	_ok(full.r > 0.9, "white drawing at 100 %% (px %s)" % full)
	MapLayers.find_layer(doc["layers"], "drawings")["opacity"] = 0.5
	view.update_layers()
	await _frames(4)
	var half := _px(Vector2(600, 300))
	_ok(half.r > 0.35 and half.r < 0.65, "sub-layer opacity 50 %% on the TV (px %s)" % half)
	MapLayers.find_layer(doc["layers"], "drawings")["opacity"] = 1.0
	MapLayers.set_frame_setting(doc, "drawing", "opacity", 0.25)
	view.update_layers()
	await _frames(4)
	var quarter := _px(Vector2(600, 300))
	_ok(quarter.r > 0.12 and quarter.r < 0.38, "fixed-layer opacity 25 %% on the TV (px %s)" % quarter)
	MapLayers.set_frame_setting(doc, "drawing", "visible", false)
	view.update_layers()
	await _frames(4)
	_ok(_px(Vector2(600, 300)).r < 0.05, "hidden fixed layer: nothing on the TV")
	MapLayers.set_frame_setting(doc, "drawing", "visible", true)
	MapLayers.set_frame_setting(doc, "drawing", "opacity", 1.0)
	view.update_layers()
	await _frames(4)
	_ok(_px(Vector2(875, 300)).r < 0.05, "GM-only sub-layer invisible on the TV")
	lines.append("OK (0 failures)" if fails == 0 else "%d failure(s)" % fails)
	var f := FileAccess.open(OUT + "frame.txt", FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines) + "\n")
	print("\n".join(lines))
