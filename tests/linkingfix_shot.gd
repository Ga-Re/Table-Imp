extends Node
## Visual driver (wave 10, KEY linking-fix): the refused auto-attach feedback (warning outline + "Release: not
## attached – …") in Play and in the editor, the Play outliner (pointer row: ping tool), the editor token tool dragging
## a rider off its horse (D15 feedback through the shared move + status hint).
##   LF_SIZE=max|min LF_OUT=/tmp/dmc-shots-w10-linking-fix/en/ LF_PART=a|b \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-linking-fix/en/last.png 2 '{}' res://tests/linkingfix_shot.gd
## Shots: <size>_1_play_refused, <size>_2_play_outliner, <size>_3_editor_refused, <size>_4_editor_token_tool.

var OUT := "/tmp/dmc-shots-w10-linking-fix/en/"
var SIZE := "max"


func _want(part: String) -> bool:
	var p := OS.get_environment("LF_PART")
	return p.is_empty() or p == part


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 12) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("LF shot ", name, " ", img.get_size())


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func _hide_toasts(n: Node) -> void:
	if n is PanelContainer and n.get_parent() != null and str(n.get_parent().name).to_lower().contains("toast"):
		(n as CanvasItem).visible = false
		return
	for c in n.get_children():
		_hide_toasts(c)


func _pic(dir: String, name: String, w: int, h: int, col: Color, category: String) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col.darkened(0.45))
	img.fill_rect(Rect2i(8, 8, w - 16, h - 16), col)
	img.save_png(dir.path_join(name + ".png"))
	return str(Library.import_file(dir.path_join(name + ".png"), {"category": category}).get("id", ""))


func _mb(pressed: bool, x: float) -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.position = Vector2(x, 100)
	return mb


func _mm(x: float) -> InputEventMouseMotion:
	var mm := InputEventMouseMotion.new()
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.position = Vector2(x, 100)
	return mm


func run() -> void:
	if not OS.get_environment("LF_OUT").is_empty():
		OUT = OS.get_environment("LF_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("LF_SIZE").is_empty():
		SIZE = OS.get_environment("LF_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var dir := App.cache_dir("lf_shot")
	var horse := _pic(dir, "Horse", 512, 256, Color("#8a5a2b"), "object")
	var face := _pic(dir, "Knight", 256, 256, Color("#6c8cd5"), "token")
	if _want("a"):
		var seed: GDScript = load("res://tests/play_seed.gd")
		var data: Dictionary = seed.call("seed_all")
		Play.start_scene((data["scenes"] as Array)[0])
		await frames(12)
		var pv: Control = _find(get_tree().root, "align_bar")
		if pv == null:
			print("ERROR: play view not found")
			return
		var v := Play.get_view()
		var cell := v.get_cell_px()
		var toks: Array = Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("kind", "")) in ["npc", "monster"])
		var gob: Dictionary = toks[0] if not toks.is_empty() else Play.tokens()[0]
		var gid := str(gob["id"])
		var gp := Store.v2(gob.get("pos"))
		# the horse hangs on the goblin and lies under it: putting the goblin down there would close a ring
		var he := Play.items.place(horse, gp, "mount")
		Play.items.attach("runtime", str(he["id"]), "token", gid)
		v.fog_reveal_all()
		v.fit_rect(Rect2(gp - Vector2(cell * 6, cell * 4), Vector2(cell * 12, cell * 8)), false)
		await frames(4)
		var tools: PlayTools = pv.get("tools")
		tools.set_tool("select")
		tools._on_map_input(_mb(true, 100), gp)
		tools._on_map_input(_mm(200), gp + Vector2(cell * 0.6, 0))
		tools._on_map_input(_mm(260), gp + Vector2(cell, 0))
		tools.set("_hover", gp + Vector2(cell, 0))
		tools.redraw()
		_hide_toasts(get_tree().root)
		await snap("1_play_refused", 20)
		tools.cancel()
		# 2: the outliner (pointer row: ping tool)
		pv.call("set_outliner_open", true)
		await frames(20)
		_hide_toasts(get_tree().root)
		await snap("2_play_outliner", 30)
		Play.stop()
		await frames(4)
	if _want("b"):
		App.navigate("map_editor", {})
		await frames(10)
		var ed := _find(get_tree().root, "show_map_properties") as MapEditorView
		if ed == null:
			print("ERROR: editor not found")
			return
		var demo: GDScript = load("res://map/demo/map_demo.gd")
		var doc: Dictionary = demo.call("build_doc")
		var item := Library.create_item("map", "Linking fix demo", {"doc": doc})
		ed.open_map(str(item["id"]))
		await frames(12)
		var c := ed.view.get_center()
		var cell2 := ed.view.get_cell_px()
		var ho := Model.map_object(horse)
		ho["pos"] = [c.x - cell2 * 3, c.y]
		ho["frame"] = "mount"
		ed.fix_layer(ho, "object")
		var kn := Model.map_object(face)
		kn["pos"] = [c.x - cell2 * 3, c.y]
		kn["frame"] = "character"
		ed.fix_layer(kn, "object")
		var h2 := Model.map_object(horse)
		h2["pos"] = [c.x + cell2 * 3, c.y]
		h2["frame"] = "mount"
		ed.fix_layer(h2, "object")
		var rider := Model.token("Rider")
		rider["pos"] = [c.x + cell2 * 3, c.y]
		rider["kind"] = "npc"
		ed.add_items("", [{"kind": "object", "item": ho}, {"kind": "object", "item": kn}, {"kind": "object", "item": h2}, {"kind": "token", "item": rider}], false)
		ed.view.flush_updates()
		ed._layers.attach_items([{"kind": "object", "id": str(ho["id"])}], "object", str(kn["id"]))
		ed._layers.attach_items([{"kind": "token", "id": str(rider["id"])}], "object", str(h2["id"]), MapAttach.RIDE)
		ed.view.fit_rect(Rect2(c - Vector2(cell2 * 7, cell2 * 3), Vector2(cell2 * 14, cell2 * 6)), false)
		ed.set_tool("select")
		await frames(6)
		# 3: the knight picture moved a little on the horse that hangs on it: refused
		var ts: EdTool = ed.tool
		ed.clear_selection()
		var kp := Store.v2(kn["pos"])
		ts.on_press(kp, {})
		ts.on_move(kp + Vector2(cell2 * 0.4, 0), {})
		ts.on_move(kp + Vector2(cell2 * 0.6, 0), {})
		ed.mouse_map = kp + Vector2(cell2 * 0.6, 0)
		ed.refresh_hint()
		ed.redraw()
		_hide_toasts(get_tree().root)
		await snap("3_editor_refused", 16)
		ts.cancel()
		# 4: the token tool drags the rider off its horse
		ed.set_tool("token")
		await frames(4)
		var tt: EdTool = ed.tool
		var rp := Store.v2(rider["pos"])
		tt.on_press(rp, {})
		tt.on_move(rp + Vector2(0, cell2 * 1.5), {})
		tt.on_move(rp + Vector2(0, cell2 * 2.5), {})
		ed.mouse_map = rp + Vector2(0, cell2 * 2.5)
		ed.refresh_hint()
		ed.redraw()
		_hide_toasts(get_tree().root)
		await snap("4_editor_token_tool", 16)
		tt.cancel()
