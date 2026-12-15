extends Node
## Wave-10 integration screenshot tour (docs/reports/wave10-integrate.md), D19 layer wheel first. One part per run:
##   IW_PART=a|b IW_SIZE=max|min IW_OUT=/tmp/dmc-shots-w10-integrate/en/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w10-integrate/en/last.png 2 '{}' res://tests/integrate_w10_tour.gd
## German: DMC_WORKSPACE=<fresh dir with settings.json {"language":"de"}>.
##  a (Play):   1_play_wheel (wheel over a dark map, remembered "Props" focused with its pill) · 2_play_wheel_char
##              (Token / Picture follow-up) · 3_play_combined (an import placed with its defaults: a hidden-by-default
##              picture dimmed, a locked stone, a crate + torch selected with its handles, a rider on a horse, a squad,
##              a map object hidden for this scene; outliner open)
##  b (editor): 4_editor_wheel_light (the wheel over a LIGHT map background, Characters focused) · 5_editor_outliner
##              (the editor outliner with the same kind of content, the hidden picture dimmed)

var OUT := "/tmp/dmc-shots-w10-integrate/en/"
var SIZE := "max"


func _want(part: String) -> bool:
	var p := OS.get_environment("IW_PART")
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
		print("IW shot ", name, " ", img.get_size())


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


## A simple picture: filled box with a darker border (w × h px), saved and imported with a name.
func _pic(dir: String, name: String, w: int, h: int, col: Color, opts: Dictionary = {}) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col.darkened(0.45))
	img.fill_rect(Rect2i(8, 8, w - 16, h - 16), col)
	img.save_png(dir.path_join(name + ".png"))
	return str(Library.import_file(dir.path_join(name + ".png"), opts).get("id", ""))


func run() -> void:
	if not OS.get_environment("IW_OUT").is_empty():
		OUT = OS.get_environment("IW_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("IW_SIZE").is_empty():
		SIZE = OS.get_environment("IW_SIZE")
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
	var dir := App.cache_dir("iw_tour")
	DirAccess.make_dir_recursive_absolute(dir)
	var horse := _pic(dir, "Horse 2x1", 512, 256, Color("#8a5a2b"))
	var torch := _pic(dir, "Torch 150dpi", 150, 150, Color("#f2c14e"))
	var knight := _pic(dir, "Knight 1x1", 256, 256, Color("#6c8cd5"))
	var crate := _pic(dir, "Crate 1x1", 256, 256, Color("#b07a3e"))
	var stone := _pic(dir, "Standing stone", 256, 256, Color("#8d8f94"))
	var ghost := _pic(dir, "Ghost 1x1", 256, 256, Color("#c9a0e8"))
	LibDefaults.save(stone, {"locked": true, "label_mode": "filename"})
	LibDefaults.save(ghost, {"visible": false, "label_mode": "custom", "custom_label": "Ghost (hidden)"})
	if _want("a"):
		App.set_setting(LibDrop.frame_setting("play"), "prop")
		var seed: GDScript = load("res://tests/play_seed.gd")
		var data: Dictionary = seed.call("seed_all")
		Play.start_scene((data["scenes"] as Array)[0])
		await frames(12)
		var pv: Control = _find(get_tree().root, "align_bar")
		if pv == null:
			print("ERROR: play view not found")
			return
		var v := Play.get_view()
		v.fog_reveal_all()
		var cell := v.get_cell_px()
		var ap := Store.v2(Play.active_map().get("size", [1600, 1000])) * 0.5
		v.fit_rect(Rect2(ap - Vector2(cell * 7, cell * 4), Vector2(cell * 14, cell * 8)), false)
		await frames(6)
		_hide_toasts(get_tree().root)
		# 1 + 2: the wheel at the middle of the map view
		var mid := v.get_global_rect().get_center()
		pv.call("ask_drop_layer", [knight], ap, mid, false)
		await snap("1_play_wheel", 20)
		var w := LayerWheel.current()
		if w != null:
			w.choose("character")
			await snap("2_play_wheel_char", 20)
			w.cancel()
		await frames(10)
		# 3: everything together
		var placed: Array = Play.items.place_many([crate, stone, ghost], ap + Vector2(cell * 3, -cell * 1.5), "prop")
		var he := Play.items.place(horse, ap + Vector2(-cell * 4, cell * 1.5), "mount")
		var hp := Store.v2(Play.items.find(str(he["id"])).get("pos"))
		Play.items.place(knight, hp, "character", LibDrop.CHAR_PICTURE)   # auto-attach: rides the horse
		var cid := ""
		for e: Dictionary in placed:
			if str(Play.items.find(str(e["id"])).get("asset_id", "")) == crate:
				cid = str(e["id"])
		if not cid.is_empty():
			var cp := Store.v2(Play.items.find(cid).get("pos"))
			var te := Play.items.place(torch, cp + Vector2(cell * 0.3, -cell * 0.3), "attachment")
			Play.items.attach("runtime", str(te["id"]), "runtime", cid)
			Play.items.make_squad([{"kind": "runtime", "id": cid}, {"kind": "runtime", "id": str(he["id"])}])
			Play.items.select([cid])
		pv.call("set_outliner_open", true)
		await frames(20)
		_hide_toasts(get_tree().root)
		pv.get("tools").call("redraw")
		await snap("3_play_combined", 30)
		Play.stop()
		await frames(4)
	if _want("b"):
		App.set_setting(LibDrop.frame_setting("editor"), "character")
		App.navigate("map_editor", {})
		await frames(10)
		var ed := _find(get_tree().root, "show_map_properties") as MapEditorView
		if ed == null:
			print("ERROR: editor not found")
			return
		var light := _pic(dir, "Parchment floor", 1500, 1000, Color("#efe6d2"), {"category": "map_image"})
		ed.create_map("Light map", 15, 10, 100.0, Library.get_item(light))
		await frames(12)
		var c := ed.view.get_center()
		var cell2 := ed.view.get_cell_px()
		ed.view.fit_rect(Rect2(c - Vector2(cell2 * 6, cell2 * 3.5), Vector2(cell2 * 12, cell2 * 7)), false)
		await frames(6)
		_hide_toasts(get_tree().root)
		var mid2 := ed.view.get_global_rect().get_center()
		ed.ask_drop_layer([knight], c, mid2, false)
		await snap("4_editor_wheel_light", 20)
		var w2 := LayerWheel.current()
		if w2 != null:
			w2.cancel()
		await frames(10)
		var pl: Array = ed.assets.place([crate, stone, ghost], c + Vector2(cell2 * 2, -cell2), "prop")
		var hl: Array = ed.assets.place([horse], c + Vector2(-cell2 * 3, cell2 * 1.5), "mount")
		ed.view.flush_updates()
		ed.assets.place([knight], Store.v2(ed.find("object", str(hl[0]["id"]))["pos"]), "character", LibDrop.CHAR_PICTURE)
		var tl: Array = ed.assets.place([torch], c + Vector2(cell2 * 2.3, -cell2 * 1.3), "attachment")
		ed._layers.attach_items([{"kind": "object", "id": str(tl[0]["id"])}], "object", str(pl[0]["id"]))
		ed.links.set_squad([{"kind": "object", "id": str(pl[0]["id"])}, {"kind": "object", "id": str(hl[0]["id"])}], I18n.t("Squad") + " 1")
		ed.view.flush_updates()
		ed.set_tool("select")
		ed.select([{"kind": "object", "id": str(pl[0]["id"])}])
		ed.show_dock_tab("layers")
		await frames(10)
		_hide_toasts(get_tree().root)
		await snap("5_editor_outliner", 24)
