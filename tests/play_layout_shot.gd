extends "res://tests/atlas_land_shot.gd"
## Package 1, task 7 (windowed driver): map zoom when a scene starts, the side panel after the outliner, the player
## display button at the smallest window, the no-map text. Writes PASS / FAIL lines to C1_OUT/play_layout.txt.
##   C1_OUT=<dir> tools/shot.sh play <dir>/end.png 5 '{}' res://tests/play_layout_shot.gd

var _lines := PackedStringArray()


func line(ok: bool, text: String) -> void:
	_lines.append(("PASS " if ok else "FAIL ") + text)


func size_to(w: int, h: int) -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(w), UI.s(h))
	await get_tree().create_timer(0.8).timeout


## Zoom of the GM map relative to "whole map" (1.0 = the whole map fills the view).
func zoom_ratio() -> float:
	var v: MapView = Play.get_view()
	var z0 := v.get_zoom()
	var c0 := v.get_center()
	v.fit(false)
	var z1 := v.get_zoom()
	v.set_view(c0, z0)
	return z0 / maxf(0.0001, z1)


func play_view() -> Node:
	return get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.has_method("set_outliner_open") and n.has_method("open_calendar"))[0]


func run() -> void:
	App.set_continuous("play_layout", true)
	await size_to(1440, 900)
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = d["scenes"][0]
	App.navigate("play")
	# 1. a fresh scene starts with the whole map in view, at two window sizes
	for wh: Vector2i in [Vector2i(1440, 900), Vector2i(1800, 1080)]:
		await size_to(wh.x, wh.y)
		Play.start_scene(sc)
		await get_tree().create_timer(1.2).timeout
		var r := zoom_ratio()
		line(absf(r - 1.0) < 0.08, "fresh start %dx%d: map zoom %.2f × whole map" % [wh.x, wh.y, r])
		await snap("zoom_%dx%d" % [wh.x, wh.y])
		Play.stop()
		await get_tree().create_timer(0.4).timeout
	# 2. saved small, restarted large: never smaller than the whole map
	await size_to(1100, 680)
	Play.start_scene(sc)
	await get_tree().create_timer(1.2).timeout
	Play.stop()
	await size_to(1800, 1080)
	Play.start_scene(sc)
	await get_tree().create_timer(1.2).timeout
	var r2 := zoom_ratio()
	line(r2 >= 0.97, "saved at 1100x680, restarted at 1800x1080: map zoom %.2f × whole map" % r2)
	await snap("zoom_restored_1800x1080")
	# 3. smallest window: outliner open + close gives the side panel back
	await size_to(1100, 680)
	var pv := play_view()
	var dock_fold: Variant = pv.get("_dock_fold")
	if not dock_fold.call("is_expanded"):
		(pv.get("_dock_toggle") as Button).pressed.emit()
		await get_tree().create_timer(0.3).timeout
	pv.call("set_outliner_open", true)
	await get_tree().create_timer(0.4).timeout
	var folded: bool = not dock_fold.call("is_expanded")
	pv.call("set_outliner_open", false)
	await get_tree().create_timer(0.4).timeout
	line(folded and bool(dock_fold.call("is_expanded")), "1100x680: outliner took the side panel's room (%s) and gave it back on close (%s)" % [folded, dock_fold.call("is_expanded")])
	# 4. smallest window, player display open: the button keeps its text
	Play.open_player_preview(Vector2i(1280, 720))
	await get_tree().create_timer(1.0).timeout
	var tv_text := (pv.get("_tv_open") as Button).text
	line(not tv_text.is_empty(), "1100x680 with the player display open: TV button text “%s”" % tv_text)
	await snap("tv_1100x680")
	Play.close_player_window()
	await get_tree().create_timer(0.4).timeout
	# 5. scene without a map, side panel hidden: the text does not point to a panel on the right that is not there
	(pv.get("_dock_toggle") as Button).pressed.emit()
	await get_tree().create_timer(0.3).timeout
	Play.start_scene(d["scenes"][1])
	await get_tree().create_timer(0.8).timeout
	var on_right := tr("Scene without a map. Initiative, handouts and sound are ready in the side panel on the right; the player display shows the scene title and handouts.")
	var shown := ""
	for l in (pv.get("_nomap") as Node).find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree() and (l as Label).text.to_lower().contains("handouts"):
			shown = (l as Label).text
	line(not bool(dock_fold.call("is_expanded")) and not shown.is_empty() and shown != on_right, "no-map scene, side panel hidden: text “%s”" % shown)
	await snap("nomap_dock_hidden")
	(pv.get("_dock_toggle") as Button).pressed.emit()
	await get_tree().create_timer(0.3).timeout
	var f := FileAccess.open(out.path_join("play_layout.txt"), FileAccess.WRITE)
	f.store_string("\n".join(_lines) + "\n")
	f.close()
	App.set_continuous("play_layout", false)
