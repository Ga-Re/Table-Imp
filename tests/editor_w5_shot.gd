extends Node
## Visual driver for the wave-5 map editor features:
##   DMC_ED_SHOT=<scenario> tools/shot.sh map_editor /tmp/dmc-shots-w5-editor/<scenario>.png 40 '{}' res://tests/editor_w5_shot.gd
## Scenarios: merge (room tool drag over a room: merged outline preview) | subtract (⌥ drag: carve
## preview) | bmerge (building tool merge preview) | door (door tool hover: snapped opening +
## a door being dragged) | rotate (token rotation handle mid-drag) | menu (action menu content of a
## torch + a token + a door, mounted as panels because native popups are not captured) |
## min (the editor at the minimum window size 1100 × 680)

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


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func _torch_id() -> String:
	if Library.has_item("starter-asset-fackel"):
		return "starter-asset-fackel"
	var c := Model.composite("Torch")
	c["components"] = [Model.component("light"), Model.component("particles")]
	MapAssets.register_composite("w5-shot-torch", c)
	return "w5-shot-torch"


func _build() -> void:
	# two rooms (room tool), one building, a door, a token, a torch
	ed.set_tool("room")
	ed.tool.call("create_room", EdOps.room_points("rect", Vector2(200, 200), Vector2(700, 600)))
	ed.set_tool("building")
	ed.tool.call("add_shape", "rect", pv([[1000, 200], [1500, 700]]))
	ed.set_tool("door")
	var w := ""
	for r in EdRooms.rooms(ed.doc):
		w = str(r["walls"][0])
	if not w.is_empty():
		ed.tool.call("cut", w, Vector2(450, 600), Vector2(450, 600))
	var tk := Model.token("Scout")
	tk["pos"] = [450.0, 400.0]
	tk["kind"] = "pc"
	tk["color"] = "#5b9dff"
	ed.add_items("t", [{"kind": "token", "item": tk}], false)
	var o := Model.map_object(_torch_id())
	o["pos"] = [1250.0, 450.0]
	ed.add_items("o", [{"kind": "object", "item": o}], false)
	ed.clear_selection()
	ed.view.flush_updates()


func _menu_panel(entries: Array, title: String) -> Control:
	var box := UI.vbox([], 2)
	box.add_child(UI.label(title, "Small"))
	for e: Dictionary in entries:
		if bool(e.get("sep", false)):
			box.add_child(UI.sep())
			continue
		var row := UI.hbox([], 8)
		var check := UI.label("✓" if bool(e.get("checked", false)) else " ")
		check.custom_minimum_size.x = UI.s(12)
		row.add_child(check)
		if not str(e.get("icon", "")).is_empty():
			row.add_child(UI.icon_rect(str(e["icon"]), 16, AppTheme.MUTED if bool(e.get("disabled", false)) else AppTheme.TEXT))
		var l := UI.label(str(e["text"]), "Muted" if bool(e.get("disabled", false)) else "")
		row.add_child(l)
		box.add_child(row)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1.0, 10, 8))
	p.add_child(box)
	p.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return p


func run() -> void:
	var scenario := OS.get_environment("DMC_ED_SHOT")
	if scenario.is_empty():
		scenario = "merge"
	await Library.wait_idle()
	ed = _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	if scenario == "min":
		get_window().size = Vector2i((Vector2(1100, 680) * UI.scale).round())
		await _frames(6)
	var item := Library.create_item("map", "Keep", {"doc": Model.map("Keep", 2000, 1200)})
	ed.open_map(str(item["id"]))
	await _frames(8)
	_build()
	ed.view.fit_rect(Rect2(100, 100, 1500, 800), false)
	await _frames(4)
	match scenario:
		"merge":
			ed.set_tool("room")
			ed.tool.on_move(Vector2(500, 400), M)
			ed.tool.on_press(Vector2(500, 400), M)
			ed.tool.on_move(Vector2(800, 800), M)
		"subtract":
			ed.set_tool("room")
			var alt := {"alt": true}
			ed.tool.on_move(Vector2(500, 100), alt)
			ed.tool.on_press(Vector2(500, 100), alt)
			ed.tool.on_move(Vector2(800, 400), alt)
		"bmerge":
			ed.set_tool("building")
			ed.tool.on_move(Vector2(1300, 500), M)
			ed.tool.on_press(Vector2(1300, 500), M)
			ed.tool.on_move(Vector2(1700, 900), M)
		"door":
			ed.set_tool("door")
			ed.tool.on_move(Vector2(1000, 330), M)
			ed.tool.on_move(Vector2(1003, 335), M)
			# a second opening being dragged on the room's top wall
			ed.tool.on_press(Vector2(230, 200), M)
			ed.tool.on_move(Vector2(390, 202), M)
		"rotate":
			ed.set_tool("select")
			var tid := str(ed.arr("token")[0]["id"])
			ed.select([{"kind": "token", "id": tid}])
			var rot := EdTokenRotate.new(ed)
			var hp := rot.handle_pos(ed.find("token", tid))
			ed.tool.on_press(hp, M)
			ed.tool.on_move(Vector2(650, 250), M)
		"menu":
			ed.set_tool("select")
			var torch := ed.context_entries(Vector2(1250, 450))
			var token := ed.context_entries(Vector2(450, 400))
			var door := ed.context_entries(Vector2(450, 600))
			var row := UI.hbox([_menu_panel(torch, "Torch"), _menu_panel(token, "Token"), _menu_panel(door, "Door")], 12)
			row.position = UI.sv(80, 90)
			ed.add_child(row)
		"min":
			ed.set_tool("building")
	await _frames(10)
	ed.redraw()
