extends Node
## Visual driver (wave 10, KEY linking): Play popover with the constraint chips of an attached torch, a squad in the
## Play outliner, the D15 drop feedback in Play ("Release: rides …"), the editor inspector section "Attachment & squad"
## and the editor drop feedback.
##   LK_SIZE=max|min LK_OUT=/tmp/dmc-shots-w10-linking/en/ LK_PART=a|b \
##   tools/shot.sh dashboard /tmp/dmc-shots-w10-linking/en/last.png 2 '{}' res://tests/linking_shot.gd
## Shots: <size>_1_play_constraints, <size>_2_play_squad, <size>_3_play_feedback, <size>_4_editor_section,
## <size>_5_editor_feedback.

var OUT := "/tmp/dmc-shots-w10-linking/en/"
var SIZE := "max"


func _want(part: String) -> bool:
	var p := OS.get_environment("LK_PART")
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
		print("LK shot ", name, " ", img.get_size())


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
	if (n is Label or n is RichTextLabel) and (str(n.get("text")).contains("party marker") or str(n.get("text")).contains("Gruppenmarker")):
		var p := n.get_parent()
		while p != null and not (p is PanelContainer):
			p = p.get_parent()
		if p != null:
			(p as CanvasItem).visible = false
		return
	for c in n.get_children():
		_hide_toasts(c)


## A simple picture: filled box with a darker border (w × h px), saved and imported with a name.
func _pic(dir: String, name: String, w: int, h: int, col: Color, category: String) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col.darkened(0.45))
	img.fill_rect(Rect2i(8, 8, w - 16, h - 16), col)
	img.save_png(dir.path_join(name + ".png"))
	return str(Library.import_file(dir.path_join(name + ".png"), {"category": category}).get("id", ""))


func run() -> void:
	if not OS.get_environment("LK_OUT").is_empty():
		OUT = OS.get_environment("LK_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("LK_SIZE").is_empty():
		SIZE = OS.get_environment("LK_SIZE")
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
	var dir := App.cache_dir("lk_shot")
	var horse := _pic(dir, "Horse", 512, 256, Color("#8a5a2b"), "object")
	var torch := _pic(dir, "Torch", 128, 128, Color("#f2c14e"), "object")
	var rider := _pic(dir, "Knight", 256, 256, Color("#6c8cd5"), "token")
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
		var toks: Array = Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("kind", "")) != "pc" and str(t.get("kind", "")) != "marker")
		var first: Dictionary = Play.tokens()[0]
		var ap := Store.v2(first.get("pos", [600, 600]))
		var gob: Dictionary = toks[0] if not toks.is_empty() else first
		var gp := Store.v2(gob.get("pos"))
		var te := Play.items.place(torch, gp + Vector2(cell * 0.35, -cell * 0.3), "attachment")
		var he := Play.items.place(horse, ap + Vector2(cell * 3, cell * 2), "mount")
		var ke := Play.items.place(rider, ap + Vector2(-cell * 3, cell * 2), "character", LibDrop.CHAR_PICTURE)
		Play.items.set_squad([{"kind": "token", "id": str(gob["id"])}, {"kind": "runtime", "id": str(he["id"])}], I18n.t("Squad") + " 1")
		if toks.size() > 1:
			Play.items.set_squad([{"kind": "token", "id": str((toks[1] as Dictionary)["id"])}], I18n.t("Squad") + " 1")
		v.fog_reveal_all()
		var focus := Rect2(ap - Vector2(cell * 6, cell * 4), Vector2(cell * 12, cell * 8)).merge(Rect2(gp - Vector2(cell, cell), Vector2(cell * 2, cell * 2)))
		v.fit_rect(focus, false)
		await frames(4)
		_hide_toasts(get_tree().root)
		# 1: the torch's popover with the constraint chips folded open
		var menu: PlayActionMenu = pv.call("action_menu")
		menu.set("_link_open", true)
		var tpos := Store.v2(Play.items.find(str(te["id"])).get("pos"))
		menu.open_item("runtime", str(te["id"]), tpos, v.map_to_screen(tpos))
		await snap("1_play_constraints", 30)
		menu.close()
		# 2: the outliner with the squad rows
		pv.call("set_outliner_open", true)
		await frames(20)
		_hide_toasts(get_tree().root)
		await snap("2_play_squad", 30)
		# 3: the knight picture dragged over the horse: outline + "Release: rides …"
		var tools: PlayTools = pv.get("tools")
		var it := tools.item_tools
		var kp := Store.v2(Play.items.find(str(ke["id"])).get("pos"))
		var hp := Store.v2(Play.items.find(str(he["id"])).get("pos"))
		it.press_item(str(ke["id"]), kp)
		it.motion(kp + (hp - kp) * 0.5, true, false)
		it.motion(hp, true, false)
		tools.set("_hover", hp)
		tools.redraw()
		_hide_toasts(get_tree().root)
		await snap("3_play_feedback", 20)
		it.cancel()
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
		var item := Library.create_item("map", "Linking demo", {"doc": doc})
		ed.open_map(str(item["id"]))
		await frames(12)
		var c := ed.view.get_center()
		var cell2 := ed.view.get_cell_px()
		var tk := Model.token("Ogre")
		tk["pos"] = [c.x, c.y]
		tk["kind"] = "monster"
		tk["color"] = "#c04040"
		ed.add_items("token", [{"kind": "token", "item": tk}], false)
		var to := Model.map_object(torch)
		to["pos"] = [c.x + cell2 * 0.35, c.y - cell2 * 0.3]
		to["frame"] = "attachment"
		ed.fix_layer(to, "object")
		var ho := Model.map_object(horse)
		ho["pos"] = [c.x + cell2 * 3, c.y + cell2 * 1.5]
		ho["frame"] = "mount"
		ed.fix_layer(ho, "object")
		var kn := Model.map_object(rider)
		kn["pos"] = [c.x - cell2 * 3, c.y + cell2 * 1.5]
		kn["frame"] = "character"
		ed.fix_layer(kn, "object")
		ed.add_items("", [{"kind": "object", "item": to}, {"kind": "object", "item": ho}, {"kind": "object", "item": kn}], false)
		ed.view.flush_updates()
		ed._layers.attach_items([{"kind": "object", "id": str(to["id"])}], "token", str(tk["id"]))
		ed.links.set_squad([{"kind": "token", "id": str(tk["id"])}, {"kind": "object", "id": str(ho["id"])}], I18n.t("Squad") + " 1")
		ed.links.toggle_inherit("object", str(to["id"]), "scale", false)
		ed.view.fit_rect(Rect2(c - Vector2(cell2 * 6, cell2 * 3), Vector2(cell2 * 12, cell2 * 6)), false)
		ed.set_tool("select")
		ed.select([{"kind": "object", "id": str(to["id"])}])
		ed.show_dock_tab("inspector")
		await frames(6)
		# scroll the inspector to the section
		var sec := _section(get_tree().root)
		if sec != null:
			var sc := sec.get_parent()
			while sc != null and not (sc is ScrollContainer):
				sc = sc.get_parent()
			if sc != null:
				await frames(3)
				var scv := sc as ScrollContainer
				scv.scroll_vertical = int(scv.get_v_scroll_bar().max_value)
		_hide_toasts(get_tree().root)
		await snap("4_editor_section", 20)
		# 5: the knight dragged onto the horse
		var ts: EdTool = ed.tool
		ed.clear_selection()
		var kp2 := Store.v2(kn["pos"])
		var hp2 := Store.v2(ho["pos"])
		ts.on_press(kp2, {})
		ts.on_move(kp2 + (hp2 - kp2) * 0.5, {})
		ts.on_move(hp2, {})
		ed.mouse_map = hp2
		ed.refresh_hint()
		ed.redraw()
		_hide_toasts(get_tree().root)
		await snap("5_editor_feedback", 16)
		ts.cancel()


## The inspector fold "Attachment & squad" (EN or DE).
func _section(n: Node) -> Control:
	if n is Button and (str(n.get("text")).contains("Attachment & squad") or str(n.get("text")).contains("Anhang & Trupp")):
		return n
	for c in n.get_children():
		var r := _section(c)
		if r != null:
			return r
	return null
