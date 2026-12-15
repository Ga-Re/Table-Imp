extends Node
## Visual driver (wave 12, KEY multiselect): Play with a multi-selection — rings on several tokens + a picture, a box
## drag in progress, the group menu.
##   PM_LANG=en|de PM_SIZE=max|min PM_OUT=/tmp/dmc-shots-w12-multiselect/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w12-multiselect/last.png 2 '{}' res://tests/playmulti_shot.gd
## Shots: <lang>_<size>_1_rings, <lang>_<size>_2_box, <lang>_<size>_3_menu, <lang>_<size>_4_layer (multiselect-fix #4:
## "To layer" → Props with map tokens — the picture moved, the tokens stay selected, the toast says why).

var OUT := "/tmp/dmc-shots-w12-multiselect/"
var _lang := "en"
var _size := "max"


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 12) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	RenderingServer.force_draw(false)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		var p := OUT.path_join("%s_%s_%s.png" % [_lang, _size, name])
		img.save_png(p)
		print("PM shot ", p, " ", img.get_size())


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


func run() -> void:
	if not OS.get_environment("PM_OUT").is_empty():
		OUT = OS.get_environment("PM_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	_lang = OS.get_environment("PM_LANG") if not OS.get_environment("PM_LANG").is_empty() else "en"
	_size = OS.get_environment("PM_SIZE") if not OS.get_environment("PM_SIZE").is_empty() else "max"
	App.set_language(_lang)
	var win := get_window()
	if _size == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var dir := App.cache_dir("pm_shot")
	var crate := _pic(dir, "Crate", 256, 256, Color("#b08850"), "object")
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
	var toks: Array = Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("kind", "")) != "marker")
	if toks.size() < 3:
		print("ERROR: the seed has fewer than three tokens")
		return
	var a := Store.v2((toks[0] as Dictionary).get("pos"))
	var ce := Play.items.place(crate, a + Vector2(cell * 2, cell * 1), "prop")
	var ents: Array = [{"kind": "runtime", "id": str(ce["id"])}]
	for i in mini(3, toks.size()):
		ents.append({"kind": "token", "id": str((toks[i] as Dictionary)["id"])})
	v.fog_reveal_all()
	var focus := Rect2(a, Vector2.ZERO)
	for e: Dictionary in ents:
		focus = focus.merge(v.item_bounds(str(e["kind"]), str(e["id"])))
	v.fit_rect(focus.grow(cell * 3), false)
	await frames(4)
	var tools: PlayTools = pv.get("tools")
	tools.set_tool("select")
	# 1: rings on three tokens + the picture (selected through the real ⇧click path)
	Play.set_selection([ents[1]])
	for e: Dictionary in ents.slice(2) + [ents[0]]:
		var p := v.item_bounds(str(e["kind"]), str(e["id"])).get_center()
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = true
		mb.shift_pressed = true
		mb.position = v.map_to_screen(p)
		tools._on_map_input(mb, p)
		var up := mb.duplicate() as InputEventMouseButton
		up.pressed = false
		tools._on_map_input(up, p)
	_hide_toasts(get_tree().root)
	await snap("1_rings", 20)
	# 2: a box drag in progress (⇧ adds) over part of the group
	var b0 := focus.position - Vector2(cell * 0.5, cell * 0.5)
	var b1 := focus.get_center() + Vector2(cell * 0.6, cell * 0.4)
	Play.clear_selection()
	var pr := InputEventMouseButton.new()
	pr.button_index = MOUSE_BUTTON_LEFT
	pr.pressed = true
	pr.shift_pressed = true
	pr.position = v.map_to_screen(b0)
	tools._on_map_input(pr, b0)
	var mm := InputEventMouseMotion.new()
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.shift_pressed = true
	mm.position = v.map_to_screen(b1)
	tools._on_map_input(mm, b1)
	tools.set("_hover", b1)
	_hide_toasts(get_tree().root)
	await snap("2_box", 20)
	tools.cancel()
	# 3: the group menu (conditions folded open)
	Play.set_selection(ents)
	var menu: PlayActionMenu = pv.call("action_menu")
	menu.set("_cond_open", true)
	var at := v.item_bounds("token", str(ents[1]["id"])).get_center()
	menu.open_item("multi", "", at, v.map_to_screen(at))
	_hide_toasts(get_tree().root)
	await snap("3_menu", 30)
	menu.close()
	# 4: multiselect-fix #4 — the group's "To layer" → Props: the picture moves, the map tokens stay selected + a toast
	await frames(2)
	PlayActionMenu.group_to_layer(Play.selection_entries(), "prop")
	menu.set("_cond_open", false)
	menu.set("_layer_open", true)
	menu.open_item("multi", "", at, v.map_to_screen(at))
	await snap("4_layer", 30)
	menu.close()
	Play.stop()
	await frames(4)
