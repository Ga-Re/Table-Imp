extends Node
## Visual driver: C1_OUT=<dir> tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/lists_shot.gd
## Start lists of the map and asset editor, "New asset", the collapsed sidebar and the enlarged tooltips.

var out := OS.get_environment("C1_OUT")


func snap(name: String, win: Window = null) -> void:
	await RenderingServer.frame_post_draw
	(win if win != null else get_window()).get_texture().get_image().save_png(out.path_join(name + ".png"))


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


## Hover a point of a control and save the tooltip that appears.
func tip(c: Control, at: Vector2, name: String) -> void:
	var t0 := Time.get_ticks_usec()
	var made: Variant = c.call("_make_custom_tooltip", "x") if c.has_method("_make_custom_tooltip") else null
	if made is Node:
		(made as Node).free()
	Store.write_text(out.path_join(name + ".txt"), "%.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	c.get_window().warp_mouse(c.get_global_transform_with_canvas() * at)
	for i in 4:
		var m := InputEventMouseMotion.new()
		m.position = c.get_global_transform_with_canvas() * (at + Vector2(i, 0))
		m.global_position = m.position
		m.relative = Vector2(1, 0)
		c.get_viewport().push_input(m)
		await get_tree().process_frame
	await wait(1.6)
	for w: Node in get_tree().root.find_children("*", "PopupPanel", true, false):
		if (w as Window).visible:
			await snap(name, w)


func run() -> void:
	AudioServer.set_bus_mute(0, true)
	App.set_continuous("design_shot", true)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Schatten über Grauenfels")
	var s := Campaigns.create_session(str(c["id"]), "Ankunft")
	for i in 7:
		var d := Model.map(["Alter Stollen", "Hafen", "Marktplatz", "Taverne", "Waldlichtung", "Burghof", "Krypta"][i], 3000, 2000)
		for k in i:
			var w := Model.wall() if i % 2 == 1 else {}
			if not w.is_empty():
				w["points"] = [[300 + k * 200, 300], [300 + k * 200, 1200]]
				(d["walls"] as Array).append(w)
		var it := Library.create_item("map", str(d["name"]), {"doc": d})
		if i < 3:
			var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), str(d["name"]))
			sc["map_id"] = str(it["id"])
			Campaigns.save_scene(sc)
	App.navigate("map_editor")
	await wait(1.5)
	await snap("maps")
	var ed := get_tree().root.find_children("*", "MapEditorView", true, false)[0]
	var start: EdStart = ed.get("_start")
	UI.option_select(start.filters._camp_opt, str(c["id"]))
	start.filters._camp_opt.item_selected.emit(start.filters._camp_opt.selected)
	await wait(0.6)
	await snap("maps_campaign")
	await tip(start.browser.list, Vector2(90, 90), "tip_map")
	(ed as MapEditorView).open_map(start.browser.listed_ids()[0])
	(ed as MapEditorView).show_dock_tab("assets")
	await wait(1.0)
	await snap("dock")
	App.navigate("asset_editor")
	await wait(1.0)
	await snap("assets")
	var a: AssetStartScreen = get_tree().root.find_children("*", "AssetStartScreen", true, false)[0]
	await tip(a.list, Vector2(60, 60), "tip_asset")
	var dlg := a.ask_new()
	await wait(0.6)
	await snap("new_asset", dlg)
	dlg.queue_free()
	App.navigate("library", {"kind": "image"})
	await wait(1.0)
	var b: AssetBrowser = get_tree().root.find_children("*", "LibraryView", true, false)[0].get("_browser") if not get_tree().root.find_children("*", "LibraryView", true, false).is_empty() else null
	for x: Node in get_tree().root.find_children("*", "AssetBrowser", true, false):
		if (x as AssetBrowser).is_visible_in_tree():
			b = x
	await tip(b.list, Vector2(60, 60), "tip_image")
	for n: Node in get_tree().root.get_children():
		if n.has_method("_toggle_sidebar"):
			n.call("_toggle_sidebar")
	await wait(0.6)
	await tip(b.list, Vector2(60, 60), "tip_image")
	await snap("sidebar")
