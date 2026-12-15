extends Node
## Visual driver (wave 10, KEY interact): align mode, the replace dialog, flip by handle, a locked selection with its
## menu, hidden items dimmed in the GM view + map rows in the Play outliner, and the editor's align options.
##   IA_SIZE=max|min IA_OUT=/tmp/dmc-shots-w10-interact/en/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-interact/en/last.png 2 '{}' res://tests/interact_shot.gd
## Shots: <size>_1_align, <size>_2_replace (dialog content in an overlay, ARCHITECTURE §6b), <size>_3_flip (a corner handle
## dragged past the middle), <size>_4_locked (double-click on a locked picture: selected + its menu with Unlock),
## <size>_5_hidden (hidden items semi-transparent, outliner with the map's rows), <size>_6_editor (editor align options).

var OUT := "/tmp/dmc-shots-w10-interact/en/"
var SIZE := "max"


## IA_PART = a (shots 1–3) | b (4–5) | c (6) | "" (all): the 60 s limit of shot.sh is too short for every shot at the
## minimum window size.
func _want(n: int) -> bool:
	match OS.get_environment("IA_PART"):
		"a":
			return n <= 3
		"b":
			return n in [4, 5]
		"c":
			return n == 6
	return true


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 12) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	# a window macOS considers covered stops drawing (frame_post_draw never comes): force one draw instead of waiting
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("IA shot ", name, " ", img.get_size())


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func _png(path: String, w: int, h: int, body: Color, edge: Color, grid_px: int = 0) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(body)
	for y in h:
		for x in w:
			if x < 6 or y < 6 or x >= w - 6 or y >= h - 6:
				img.set_pixel(x, y, edge)
			elif grid_px > 0 and (x % grid_px < 2 or y % grid_px < 2):
				img.set_pixel(x, y, edge)
	img.save_png(path)


func _overlay(content: Control, w: float, h: float) -> PanelContainer:
	var p := UI.panel(UI.margin(content, 14), "Card")
	p.custom_minimum_size = UI.sv(w, h)
	get_tree().root.add_child(p)
	await frames(2)
	var ws := Vector2(get_window().size)
	p.size = Vector2(minf(UI.s(w), ws.x - UI.s(20)), minf(maxf(UI.s(h), p.get_combined_minimum_size().y), ws.y - UI.s(20)))
	p.position = (ws - p.size) * 0.5
	return p


func run() -> void:
	if not OS.get_environment("IA_OUT").is_empty():
		OUT = OS.get_environment("IA_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("IA_SIZE").is_empty():
		SIZE = OS.get_environment("IA_SIZE")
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
	var seed: GDScript = load("res://tests/play_seed.gd")
	var data: Dictionary = seed.call("seed_all")
	var dir := App.cache_dir("ia_shot")
	_png(dir.path_join("Crate.png"), 256, 256, Color("#e8a050"), Color("#6a3d12"))
	_png(dir.path_join("Barrel.png"), 256, 256, Color("#d9c27a"), Color("#5c4a10"))
	_png(dir.path_join("Tile 4x4.png"), 280, 280, Color("#d8dde6"), Color("#30343c"), 70)
	var crate := str(Library.import_file(dir.path_join("Crate.png"), {"category": "object"}).get("id", ""))
	var barrel := str(Library.import_file(dir.path_join("Barrel.png"), {"category": "object"}).get("id", ""))
	var tile := str(Library.import_file(dir.path_join("Tile 4x4.png"), {"category": "object"}).get("id", ""))
	Play.start_scene((data["scenes"] as Array)[0])
	await frames(12)
	var pv: Control = _find(get_tree().root, "align_bar")
	if pv == null:
		print("ERROR: play view not found")
		return
	var tools: PlayTools = pv.get("tools")
	var v := Play.get_view()
	var cell := v.get_cell_px()
	var first: Dictionary = Play.tokens()[0] if not Play.tokens().is_empty() else {}
	var ap := Store.v2(first.get("pos", [600, 600]))
	var e_tile := Play.items.place(tile, ap + Vector2(cell * 2.5, cell * -3), "prop")
	var e_crate := Play.items.place(crate, ap + Vector2(cell * -2, cell * -2), "prop")
	var e_barrel := Play.items.place(barrel, ap + Vector2(cell * -0.5, cell * -4), "prop")
	Play.items.set_scale(str(e_tile["id"]), 1.25)
	Play.items.rotate_item(str(e_tile["id"]), 4.0, true)
	v.fog_reveal_all()
	v.fit_rect(Rect2(ap - Vector2(cell * 5, cell * 6), Vector2(cell * 11, cell * 8)), false)
	Play.items.clear_selection()
	await frames(6)
	if _want(1):
		# 1: align on the tile — wave 11 (fitplay): "Align map …", SIZE step, Two crossings: first crossing marked, the
		# cursor over the second
		pv.call("start_align", "runtime", str(e_tile["id"]))
		var tn := v.get_item_node("runtime", str(e_tile["id"])) as MapObject
		var cs := tn.get_corners()
		var a: Vector2 = cs[0] + (cs[2] - cs[0]) * 0.25
		if tools.fit_running():
			var fs := tools.fit.session
			fs.next()
			fs.set_two_mode(true)
			fs.press(a)
			fs.release(a)
			fs.motion(cs[0] + (cs[2] - cs[0]) * 0.5)
		tools.redraw()
		await snap("1_align", 16)
		tools.cancel()
		# 2: the replace dialog's content
		var content := LibReplace.build_content({"name": "Crate", "cells": Vector2(1, 1), "scale": 1.0}, func(_s: String, _m: String) -> void: pass)
		var ov := await _overlay(content, 480, 200)
		await snap("2_replace")
		ov.queue_free()
		await frames(2)
		# 3: a corner handle dragged past the middle (flip preview)
		Play.items.select([str(e_crate["id"])])
		await frames(2)
		var h := tools.item_tools.handles()
		var c2: Vector2 = (h["corners"] as PackedVector2Array)[2]
		var ctr: Vector2 = h["center"]
		tools.item_tools.press_handle(c2)
		var mp := Vector2(2.0 * ctr.x - c2.x, c2.y) + Vector2(-cell * 0.3, cell * 0.3)
		tools.item_tools.motion(mp, false, false)
		tools.set("_hover", mp)
		tools.redraw()
		await snap("3_flip", 14)
		tools.item_tools.release(mp)
		await frames(2)
	if _want(4):
		# 4: a locked picture selected with a double-click: selected (lock badge) + its menu with Unlock
		Play.items.set_locked(str(e_barrel["id"]), true)
		Play.items.clear_selection()
		var bp := Store.v2(Play.items.find(str(e_barrel["id"])).get("pos"))
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = true
		mb.double_click = true
		mb.position = v.map_to_screen(bp)
		tools.call("_on_map_input", mb, bp)
		await snap("4_locked", 16)
		var menu: PlayActionMenu = pv.call("action_menu")
		if menu != null:
			menu.close()
		Play.items.clear_selection()
		# 5: hidden items semi-transparent for the GM + the outliner with the map's rows (eye / lock for this scene)
		Play.items.set_gm(str(e_crate["id"]), true)
		Play.items.set_frame_players("mount", false)
		var mo: Array = Play.active_map().get("objects", [])
		if not mo.is_empty():
			Play.set_object_hidden(str((mo[0] as Dictionary).get("id", "")), true)
		pv.call("set_outliner_open", true)
		await snap("5_hidden", 24)
		pv.call("set_outliner_open", false)
	Play.stop()
	await frames(4)
	if _want(6):
		# 6: map editor — align options of a map object
		App.navigate("map_editor", {})
		await frames(10)
		var ed := _find(get_tree().root, "show_map_properties") as MapEditorView
		if ed == null:
			print("ERROR: editor not found")
			return
		var demo: GDScript = load("res://map/demo/map_demo.gd")
		var doc: Dictionary = demo.call("build_doc")
		var item := Library.create_item("map", "Interact demo", {"doc": doc})
		ed.open_map(str(item["id"]))
		await frames(12)
		var placed: Array = ed.assets.place([tile], ed.view.get_center(), "prop")
		if not placed.is_empty():
			# wave 11 (fiteditor): "Align map …" (the 3-step tool) replaced the wave-10 gesture
			ed.begin_align(str(placed[0]["kind"]), str(placed[0]["id"]))
			if ed.fit.question != null:
				ed.fit.confirm_question()
			if ed.fit.running():
				var c0 := ed.fit.session.crosshair
				ed.fit.session.press(c0)
				ed.fit.session.motion(c0 + Vector2(12, 7))
				ed.refresh_hint()
				ed.redraw()
		await snap("6_editor", 20)
