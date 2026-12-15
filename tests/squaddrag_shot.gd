extends Node
## squaddrag-fix (wave 12): WINDOWED check of a squad drag (tweens run here, headless tests never tween).
## Six NPCs in two rows of three form a squad, the top row is selected (click + ⇧clicks), the first token is dragged one
## cell right and one row down through the real PlayTools input path, then the selection is moved by an arrow key.
## Prints "SQ FAIL …" for every broken expectation and "SQ RESULT ok|n failure(s)"; screenshots go to SQ_OUT
## (default /tmp/dmc-shots-squaddrag/):
##   tools/shot.sh dashboard /tmp/dmc-shots-squaddrag/last.png 2 '{}' res://tests/squaddrag_shot.gd
## Expected: right after the release every follower NODE stands at its document position (no snap-back, no second
## slide); every gizmo draw puts the dashed rings on the tokens (no empty ghost rings); after an arrow-key slide the last
## gizmo draw shows the rings at the moved tokens.

var OUT := "/tmp/dmc-shots-squaddrag/"
var _ids: Array = []
var _cell := 100.0
var _tools: PlayTools
var _last_rings: Dictionary = {}
var _draw_n := 0
var _fails := 0


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func fail(msg: String) -> void:
	_fails += 1
	print("SQ FAIL " + msg)


func snap(name: String) -> void:
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join(name + ".png"))
		print("SQ shot ", OUT.path_join(name + ".png"))


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func _btn(pos: Vector2, pressed: bool, shift: bool = false) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.shift_pressed = shift
	mb.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	mb.position = Play.get_view().map_to_screen(pos)
	_tools._on_map_input(mb, pos)


func _doc(id: String) -> Vector2:
	return Store.v2(Play.find_token(id).get("pos"))


func _node(id: String) -> Node2D:
	return Play.get_view().get_token_node(id)


func _on_gizmo_draw() -> void:
	_draw_n += 1
	_last_rings = _tools.selection_rings()


## Every token node at its document position (tag = when).
func _check_nodes(tag: String) -> void:
	for id: String in _ids:
		if _node(id).position.distance_to(_doc(id)) > 0.6:
			fail("%s: %s node %s != doc %s" % [tag, id, str(_node(id).position), str(_doc(id))])


## The rings of the last gizmo draw sit on the selected tokens' documents.
func _check_rings(tag: String) -> void:
	if _last_rings.size() != Play.selected_tokens.size():
		fail("%s: %d rings for %d selected" % [tag, _last_rings.size(), Play.selected_tokens.size()])
	for id: String in _last_rings:
		if (_last_rings[id] as Vector2).distance_to(_doc(id)) > 0.6:
			fail("%s: ring of %s drawn at %s, token at %s" % [tag, id, str(_last_rings[id]), str(_doc(id))])


func run() -> void:
	if not OS.get_environment("SQ_OUT").is_empty():
		OUT = OS.get_environment("SQ_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	App.set_language("en")
	get_window().mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var seed: GDScript = load("res://tests/play_seed.gd")
	var data: Dictionary = seed.call("seed_all")
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	var pv: Control = _find(get_tree().root, "align_bar")
	if pv == null:
		fail("play view not found")
		return
	var v := Play.get_view()
	_cell = v.get_cell_px()
	_tools = pv.get("tools")
	_tools.set_tool("select")
	Play.check_walls = false
	var first: Dictionary = Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("kind", "")) != "marker")[0]
	var anchor := MapGeo.snap_center(Store.v2(first.get("pos")) + Vector2(_cell * 3, 0), v.get_grid(), 1.0)
	for row in 2:
		for col in 3:
			var t := Model.token("NSC %d" % (row * 3 + col + 1))
			t["kind"] = "npc"
			t["disposition"] = "neutral"
			t["pos"] = Store.arr(anchor + Vector2(col, row) * _cell)
			Play.add_token(t)
			_ids.append(str(t["id"]))
	v.fog_reveal_all()
	v.fit_rect(Rect2(anchor, Vector2.ZERO).grow(_cell * 4), false)
	await frames(6)
	Play.items.make_squad(_ids.map(func(id: String) -> Dictionary: return {"kind": "token", "id": id}))
	var p0 := _doc(_ids[0])
	_btn(p0, true)
	_btn(p0, false)
	var menu: Variant = pv.call("action_menu")
	if menu != null:
		menu.call("close")
	for i in [1, 2]:
		var p := _doc(_ids[i])
		_btn(p, true, true)
		_btn(p, false, true)
	_tools.get("_gizmo").draw.connect(_on_gizmo_draw)
	await frames(4)
	print("SQ selection=%d squad followers=%d" % [Play.selected_tokens.size(), Play.items.selection_followers("token", _ids[0]).size()])
	# ---- drag T0 one cell right + one row down
	var start := {}
	for id: String in _ids:
		start[id] = _doc(id)
	var delta := Vector2(_cell, _cell)
	var target := p0 + delta
	_btn(p0, true)
	for k in range(1, 9):
		var at := p0.lerp(target, k / 8.0)
		var mm := InputEventMouseMotion.new()
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		mm.position = v.map_to_screen(at)
		_tools._on_map_input(mm, at)
	await frames(2)
	for id: String in _ids:
		if _node(id).position.distance_to((start[id] as Vector2) + delta) > 0.6:
			fail("dragging: %s node %s, expected %s" % [id, str(_node(id).position), str((start[id] as Vector2) + delta)])
	for id: String in _last_rings:
		if (_last_rings[id] as Vector2).distance_to(_node(id).position) > 0.6:
			fail("dragging: ring of %s at %s, token node at %s" % [id, str(_last_rings[id]), str(_node(id).position)])
	await snap("1_dragging")
	# ---- release
	_btn(target, false)
	_check_nodes("release (same call)")
	await frames(1)
	_check_rings("first draw after release")
	await snap("2_release_f1")
	await frames(20)
	_check_nodes("settled")
	_check_rings("settled")
	await snap("3_settled")
	for id: String in _ids:
		if _doc(id).distance_to((start[id] as Vector2) + delta) > 0.6:
			fail("drop: %s at %s" % [id, str(_doc(id))])
	# ---- arrow key: the selection (+ squad) slides one cell right; the rings must arrive with the tokens
	Play.items.nudge(Vector2i(1, 0))
	_tools.redraw()
	await frames(1)
	await snap("4_nudge_sliding")
	await get_tree().create_timer(0.5).timeout
	await frames(2)
	_check_nodes("after nudge")
	_check_rings("after nudge (last gizmo draw)")
	await snap("5_after_nudge")
	print("SQ draws=%d" % _draw_n)
	print("SQ RESULT %s" % ("ok" if _fails == 0 else "%d failure(s)" % _fails))
	Play.stop()
	await frames(4)
