extends Node
## Visual driver for the wave-6 terrain brush (soft, gradual airbrush):
##   DMC_TERRAIN_SHOT=organic|smooth tools/shot.sh map_editor /tmp/dmc-shots-w6-terrain/<name>.png 90 '{}' res://tests/terrain_shot.gd
## Paints with the real tool (simulate_stroke): top row = one pass at 10 %, 30 %, two passes at 30 %,
## 100 %; below a held snow patch, a dirt path with sand blending in; the terrain tool stays active
## (options dock + brush cursor with its falloff ring).
## DMC_TERRAIN_SHOT=speed|speed-smooth (wave 6 fix): rows = the same 14-cell drag at 30 % in 0.08 s,
## 0.4 s, 2 s and 5 s; right column = holding still 0.1 s, 0.5 s, 1 s, 3 s.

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


func run() -> void:
	var scenario := OS.get_environment("DMC_TERRAIN_SHOT")
	await Library.wait_idle()
	ed = _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", "Meadow", {"doc": Model.map("Meadow", 2400, 1500)})
	ed.open_map(str(item["id"]))
	await _frames(8)
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	t.call("ensure_enabled")
	t.call("set_slot_texture", 0, {"asset_id": "", "builtin": "grass"})
	while (t.call("slots") as Array).size() < 3:
		t.call("add_slot")
	t.call("set_slot_texture", 1, {"asset_id": "", "builtin": "dirt"})
	t.call("set_slot_texture", 2, {"asset_id": "", "builtin": "sand"})
	t.call("set_slot_texture", 3, {"asset_id": "", "builtin": "snow"})
	if scenario == "smooth" or scenario == "speed-smooth":
		t.call("set_smooth_blending", true)
	t.set("softness", 0.7)
	if scenario.begins_with("speed"):
		await _speed(t)
		return
	t.call("set_size", 1.6)
	t.set("slot", 1)
	# top row: build-up per pass
	var y := 250.0
	var xs := [150.0, 700.0, 1250.0, 1800.0]
	var setups := [[0.1, 1], [0.3, 1], [0.3, 2], [1.0, 1]]
	for i in 4:
		t.call("set_intensity", float(setups[i][0]))
		for k in int(setups[i][1]):
			t.call("simulate_stroke", PackedVector2Array([Vector2(xs[i], y), Vector2(xs[i] + 450.0, y)]), 0.35, 60.0)
	# a dirt path, sand blending into it, a held snow patch
	t.call("set_intensity", 0.3)
	t.call("set_size", 2.2)
	t.call("simulate_stroke", PackedVector2Array([Vector2(150, 900), Vector2(700, 800), Vector2(1200, 950), Vector2(1700, 850), Vector2(2250, 950)]), 1.2, 60.0)
	t.call("simulate_stroke", PackedVector2Array([Vector2(300, 1300), Vector2(900, 1150), Vector2(1400, 1300)]), 0.8, 60.0)
	t.set("slot", 2)
	t.call("set_size", 3.0)
	t.call("simulate_stroke", PackedVector2Array([Vector2(900, 1250), Vector2(1300, 1100), Vector2(1600, 1250)]), 1.5, 60.0)
	t.set("slot", 3)
	t.call("set_size", 2.5)
	t.call("simulate_stroke", PackedVector2Array([Vector2(1950, 1250)]), 1.6, 60.0)
	t.set("slot", 1)
	t.call("set_intensity", 0.3)
	t.call("set_size", 2.0)
	ed.rebuild_options()
	var zoom := OS.get_environment("DMC_TERRAIN_ZOOM")
	ed.view.set_view(Vector2(1200, 760) if zoom.is_empty() else Vector2(1250, 650), 0.42 if zoom.is_empty() else float(zoom))
	await _frames(4)
	ed.tool.on_move(Vector2(1550, 600), M)
	ed.redraw()
	await _frames(30)


func _speed(t: EdTool) -> void:
	t.set("slot", 1)
	t.call("set_size", 2.0)
	t.call("set_intensity", 0.3)
	var durs := [0.08, 0.4, 2.0, 5.0]
	for i in 4:
		var y := 200.0 + i * 300.0
		t.call("simulate_stroke", PackedVector2Array([Vector2(300, y), Vector2(1700, y)]), float(durs[i]), 60.0)
	var holds := [0.1, 0.5, 1.0, 3.0]
	for i in 4:
		t.call("simulate_stroke", PackedVector2Array([Vector2(2050, 200.0 + i * 300.0)]), float(holds[i]), 60.0)
	ed.rebuild_options()
	ed.view.set_view(Vector2(1200, 650), 0.62)
	await _frames(4)
	ed.tool.on_move(Vector2(2050, 1450), M)
	ed.redraw()
	await _frames(30)
