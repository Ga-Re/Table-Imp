extends Node
## Visual driver (wave 10, KEY interact-fix): the Play align bar after "Align" was started a second time, the editor's
## token corner handles (resize past the centre = flip, size label), the select hint for a token and the building
## tool's note (⌥click = single part).
##   IF_SIZE=max|min IF_OUT=/tmp/dmc-shots-w10-interact-fix/en/ IF_PART=a|b \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-interact-fix/en/last.png 2 '{}' res://tests/interact_fix_shot.gd
## Shots: <size>_1_align_again, <size>_2_token_size, <size>_3_building.

var OUT := "/tmp/dmc-shots-w10-interact-fix/en/"
var SIZE := "max"


func _want(part: String) -> bool:
	var p := OS.get_environment("IF_PART")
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
		print("IF shot ", name, " ", img.get_size())


func _find(n: Node, method: String) -> Node:
	if n.has_method(method):
		return n
	for c in n.get_children():
		var r := _find(c, method)
		if r != null:
			return r
	return null


func run() -> void:
	if not OS.get_environment("IF_OUT").is_empty():
		OUT = OS.get_environment("IF_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("IF_SIZE").is_empty():
		SIZE = OS.get_environment("IF_SIZE")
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
	if _want("a"):
		var seed: GDScript = load("res://tests/play_seed.gd")
		var data: Dictionary = seed.call("seed_all")
		var dir := App.cache_dir("if_shot")
		var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
		img.fill(Color("#e8a050"))
		img.save_png(dir.path_join("Crate.png"))
		var crate := str(Library.import_file(dir.path_join("Crate.png"), {"category": "object"}).get("id", ""))
		Play.start_scene((data["scenes"] as Array)[0])
		await frames(12)
		var pv: Control = _find(get_tree().root, "align_bar")
		if pv == null:
			print("ERROR: play view not found")
			return
		var v := Play.get_view()
		var cell := v.get_cell_px()
		var first: Dictionary = Play.tokens()[0] if not Play.tokens().is_empty() else {}
		var ap := Store.v2(first.get("pos", [600, 600]))
		var e1 := Play.items.place(crate, ap + Vector2(cell * -2, cell * -2), "prop")
		var e2 := Play.items.place(crate, ap + Vector2(cell * 2, cell * -2), "prop")
		v.fog_reveal_all()
		v.fit_rect(Rect2(ap - Vector2(cell * 5, cell * 6), Vector2(cell * 11, cell * 8)), false)
		await frames(4)
		# 1: align started on one item, then on another while the first still runs: the bar must stay
		pv.call("start_align", "runtime", str(e1["id"]))
		await frames(20)
		pv.call("start_align", "runtime", str(e2["id"]))
		await snap("1_align_again", 50)
		(pv.get("tools") as PlayTools).cancel()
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
		var item := Library.create_item("map", "Interact fix demo", {"doc": doc})
		ed.open_map(str(item["id"]))
		await frames(12)
		var c := ed.view.get_center()
		var tk := Model.token("Ogre")
		tk["pos"] = [c.x, c.y]
		tk["kind"] = "monster"
		tk["color"] = "#c04040"
		ed.add_items("token", [{"kind": "token", "item": tk}], false)
		ed.view.flush_updates()
		var cell2 := ed.view.get_cell_px()
		ed.view.fit_rect(Rect2(c - Vector2(cell2 * 5, cell2 * 3), Vector2(cell2 * 10, cell2 * 6)), false)
		ed.set_tool("select")
		ed.select([{"kind": "token", "id": str(tk["id"])}])
		await frames(4)
		# 2: a corner dragged past the centre and outwards: 1.5 cells, flipped
		var ts: EdTool = ed.tool
		var hs: EdTokenSize = ts.get("_tsize")
		var cs := hs.corners(ed.find("token", str(tk["id"])))
		ts.on_press(cs[2], {})
		var mp := c + Vector2(-cell2 * 0.75, cell2 * 0.75)
		ts.on_move(mp, {})
		ed.refresh_hint()
		ed.redraw()
		await snap("2_token_size", 16)
		ts.cancel()
		ed.refresh_hint()
		# 3: the building tool's options (⌥click = single part) + its hint
		ed.set_tool("building")
		ed.show_dock_tab("tool")
		await frames(4)
		var note := _note(get_tree().root)
		if note != null:
			var sc := note.get_parent()
			while sc != null and not (sc is ScrollContainer):
				sc = sc.get_parent()
			if sc != null:
				await frames(3)
				var scv := sc as ScrollContainer
				scv.scroll_vertical = int(scv.get_v_scroll_bar().max_value)
		_hide_toasts(get_tree().root)   # the "no party marker" toast would cover the end of the dock
		await snap("3_building", 16)


func _hide_toasts(n: Node) -> void:
	if (n is Label or n is RichTextLabel) and (str(n.get("text")).contains("party marker") or str(n.get("text")).contains("Gruppenmarker")):
		var p := n.get_parent()
		while p != null and not (p is PanelContainer):
			p = p.get_parent()
		if p != null:
			(p as CanvasItem).visible = false
		return
	for c in n.get_children():
		_hide_toasts(c)


## The building tool's group note (EN or DE).
func _note(n: Node) -> Control:
	if n is Label or n is RichTextLabel:
		var t := str(n.get("text"))
		if t.contains("⌥") and (t.contains("single part") or t.contains("einzelnes Teil")) and t.contains("Door"):
			return n
		if t.contains("⌥Klick ein einzelnes Teil"):
			return n
	for c in n.get_children():
		var r := _note(c)
		if r != null:
			return r
	return null
