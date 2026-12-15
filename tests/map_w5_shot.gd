extends Node
## Visual check of the wave-5 engine features (GM view):
##   tools/shot.sh dashboard /tmp/dmc-shots-w5-map/features.png 20 '{}' res://tests/map_w5_shot.gd
## Merged rooms with a door cut into the shared wall, a rotated token with art
## (name / bars upright), a burning and an extinguished torch (implicit "Light" switch) in darkness.

func run() -> void:
	MapTextures.synchronous = true
	var arrow := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	arrow.fill(Color(0, 0, 0, 0))
	for y in 128:
		for x in 128:
			var d := Vector2(x - 64, y - 64)
			if d.length() < 60:
				arrow.set_pixel(x, y, Color8(70, 90, 160))
			if absf(x - 64) < (y - 10) * 0.45 and y > 10 and y < 70:
				arrow.set_pixel(x, y, Color8(250, 220, 90))
	MapAssets.register_texture("w5-arrow", ImageTexture.create_from_image(arrow))
	var torch := Model.composite("Torch")
	var li := Model.component("light")
	li["light"]["bright"] = 2.0
	li["light"]["dim"] = 4.0
	var pa := Model.component("particles")
	torch["components"] = [li, pa]
	MapAssets.register_composite("w5-shot-torch", torch)
	var doc := Model.map("Features", 2400, 1400)
	doc["environment"]["darkness"] = 0.55
	var view := MapView.new()
	view.size = get_viewport().get_visible_rect().size
	get_tree().root.add_child(view)
	view.set_map(doc)
	var cell := view.get_cell_px()
	for t in MapBuild.apply_edit(doc, MapBuild.add_room(doc, PackedVector2Array([Vector2(300, 300), Vector2(1100, 1000)]), cell, {"floor": {"builtin": "wood_planks"}})):
		view.update_item(t["kind"], t["id"])
	for t in MapBuild.apply_edit(doc, MapBuild.add_room(doc, PackedVector2Array([Vector2(1100, 500), Vector2(1800, 1200)]), cell, {"floor": {"builtin": "stone_tiles"}})):
		view.update_item(t["kind"], t["id"])
	var room: Dictionary = MapBuild.rooms(doc, cell)[0]
	var d := MapGeo.snap_door(Vector2(1800, 760), Vector2(1800, 900), view.get_grid())
	var e := MapBuild.insert_door_into_wall(doc, str(room["walls"][0]), d["a"], d["b"])
	for t in MapBuild.apply_edit(doc, e):
		view.update_item(t["kind"], t["id"])
	view.set_door_state(str(e["door"]["id"]), Model.DOOR_OPEN)
	for i in 2:
		var o := Model.map_object("w5-shot-torch")
		o["id"] = "torch%d" % i
		o["pos"] = [500 + i * 900, 400 + i * 300]
		doc["objects"].append(o)
		view.add_item("object", o["id"])
	view.run_action("object", "torch1", "switch_off:light")
	var tok := Model.token("Scout")
	tok["id"] = "scout"
	tok["asset_id"] = "w5-arrow"
	tok["pos"] = [750, 650]
	tok["hp"] = 7
	tok["hp_max"] = 10
	tok["conditions"] = ["Prone"]
	tok["light"] = {"bright": 1.0, "dim": 2.0, "angle": 90.0, "rotation": -90.0}
	doc["tokens"].append(tok)
	view.add_token(tok)
	view.set_token_rotation("scout", 45.0)
	var g := Model.token("Goblin")
	g["kind"] = "monster"
	g["pos"] = [1450, 850]
	g["disposition"] = "hostile"
	doc["tokens"].append(g)
	view.add_token(g)
	view.rotate_token(str(g["id"]), 90.0, false)
	view.fit(false)
	for i in 30:
		await get_tree().process_frame
	# translated action texts (EN / DE run) -> actions_<lang>.txt
	var lines := PackedStringArray()
	for q: Array in [["object", "torch0"], ["object", "torch1"], ["token", "scout"], ["wall", str(e["door"]["id"])]]:
		var texts: Array = view.get_actions(q[0], q[1]).map(func(a: Dictionary) -> String: return a["text"])
		lines.append("%s %s: %s" % [q[0], q[1], ", ".join(PackedStringArray(texts))])
	lines.append("rooms: %d walls: %d" % [MapBuild.rooms(doc, cell).size(), doc["walls"].size()])
	var f := FileAccess.open("/tmp/dmc-shots-w5-map/actions_%s.txt" % TranslationServer.get_locale(), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
