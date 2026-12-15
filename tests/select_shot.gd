extends Node
## Visual driver for the AutoCAD-style box selection (wave 6):
##   DMC_SEL_SHOT=window|crossing|add|room|room_cross|hidden tools/shot.sh map_editor /tmp/dmc-shots-w6-select/<name>.png 40 '{}' res://tests/select_shot.gd
## Builds two rooms, a road, tokens, torches, candles and a light, then stops in the middle of a
## box drag (window: left → right, crossing: right → left, add: ⇧ window over an existing selection)
## so the live highlight is visible.

const M := {}

var ed: MapEditorView


func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _build() -> void:
	ed.set_tool("room")
	ed.tool.call("create_room", EdOps.room_points("rect", Vector2(200, 200), Vector2(800, 700)))
	ed.tool.call("create_room", EdOps.room_points("rect", Vector2(1100, 200), Vector2(1600, 700)))
	var items: Array = []
	var p := Model.path("starter-path-dirt-road")
	p["points"] = [[100.0, 900.0], [700.0, 860.0], [1300.0, 940.0], [1800.0, 880.0]]
	items.append({"kind": "path", "item": p})
	var torch := "starter-asset-fackel" if Library.has_item("starter-asset-fackel") else ""
	var candle := "starter-asset-kerze" if Library.has_item("starter-asset-kerze") else ""
	var spots := [[350, 330, 0.0, torch], [650, 330, 30.0, candle], [500, 560, 45.0, candle], [1250, 330, 0.0, torch], [1450, 560, 20.0, candle], [790, 450, 0.0, torch]]
	for s: Array in spots:
		var o := Model.map_object(str(s[3]))
		o["pos"] = [float(s[0]), float(s[1])]
		o["rotation"] = float(s[2])
		items.append({"kind": "object", "item": o})
	for t: Array in [["Ayla", 420, 450, "pc"], ["Brom", 560, 420, "pc"], ["Goblin", 1350, 450, "npc"], ["Wolf", 1000, 600, "npc"]]:
		var tk := Model.token(str(t[0]))
		tk["pos"] = [float(t[1]), float(t[2])]
		tk["kind"] = str(t[3])
		items.append({"kind": "token", "item": tk})
	var l := Model.light()
	l["pos"] = [950.0, 300.0]
	items.append({"kind": "light", "item": l})
	var n := Model.map_note(I18n.t("Note"))
	n["pos"] = [1500.0, 800.0]
	items.append({"kind": "note", "item": n})
	ed.add_items("seed", items, false)
	ed.clear_selection()


func run() -> void:
	var scenario := OS.get_environment("DMC_SEL_SHOT")
	if scenario.is_empty():
		scenario = "window"
	await Library.wait_idle()
	ed = _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Keep", {"doc": Model.map("Keep", 2000, 1100)})
	ed.open_map(str(item["id"]))
	await _frames(8)
	_build()
	ed.view.fit_rect(Rect2(100, 120, 1700, 900), false)
	await _frames(4)
	ed.set_tool("select")
	match scenario:
		"window":
			ed.tool.on_press(Vector2(150, 260), M)
			ed.tool.on_move(Vector2(700, 600), M)
			ed.tool.on_move(Vector2(1050, 760), M)
		"crossing":
			ed.tool.on_press(Vector2(1050, 760), M)
			ed.tool.on_move(Vector2(700, 600), M)
			ed.tool.on_move(Vector2(470, 380), M)
		"add":
			var toks: Array = ed.arr("token")
			ed.select([{"kind": "token", "id": str(toks[2]["id"])}, {"kind": "token", "id": str(toks[3]["id"])}])
			var sh := {"shift": true}
			ed.tool.on_press(Vector2(150, 260), sh)
			ed.tool.on_move(Vector2(1050, 760), sh)
		"room":
			# wave 6 fix: a window that starts on the empty floor INSIDE a room (no move of the room)
			ed.tool.on_press(Vector2(260, 260), M)
			ed.tool.on_move(Vector2(500, 450), M)
			ed.tool.on_move(Vector2(760, 640), M)
		"room_cross":
			# crossing from inside the right room towards the left: touches its walls and region
			ed.tool.on_press(Vector2(1560, 650), M)
			ed.tool.on_move(Vector2(1300, 500), M)
			ed.tool.on_move(Vector2(1200, 380), M)
		"hidden":
			# walls, lights and regions overlays switched off: the crossing box skips them
			for g in ["walls", "lights", "regions"]:
				ed.view.set_gizmo_visible(g, false)
			ed.tool.on_press(Vector2(1050, 760), M)
			ed.tool.on_move(Vector2(700, 600), M)
			ed.tool.on_move(Vector2(470, 280), M)
	ed.refresh_hint()
	await _frames(10)
	ed.redraw()
