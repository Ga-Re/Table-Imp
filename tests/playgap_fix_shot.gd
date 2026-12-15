extends Node
## Visual driver for wave 8 playgap-fix (EN, or DE with a German workspace), minimum window 1100×680:
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-playgap-fix/en/ tools/shot.sh dashboard /tmp/dmc-shots-w8-playgap-fix/en/last.png 3 '{}' res://tests/playgap_fix_shot.gd
## 1 GM peek with TV mode "Follow GM view": the "TV: <level>" chip; its tooltip (a native popup, not in screenshots) is
##   copied into a label on the view to check the wording.
## 2 the editor deleted the level the GM was looking at: the play view is back on the party's level with every token,
##   "Map updated".

var OUT := "/tmp/dmc-shots-w8-playgap-fix/en/"
var pv: Control


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await get_tree().create_timer(0.35).timeout
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func find_view(node: Node) -> Control:
	if node is Control and node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with("play/play_view.gd"):
		return node
	for c in node.get_children():
		var r := find_view(c)
		if r != null:
			return r
	return null


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var map_id := str(d["map_id"])
	var doc: Dictionary = Library.load_doc(map_id).duplicate(true)
	MapLevels.migrate(doc)
	MapLevels.find(doc, MapLevels.FIRST_ID)["name"] = I18n.t("Ground floor")
	var cellar := MapLevels.add(doc, I18n.t("Cellar"))
	cellar["outdoor"] = false
	var cd := MapLevels.data_of(doc, str(cellar["id"]))
	(cd["images"] as Array).assign((doc["images"] as Array).duplicate(true))
	(cd["walls"] as Array).assign((doc["walls"] as Array).duplicate(true))
	var rat := Model.token(I18n.t("Rat"))
	rat["id"] = "fix-rat"
	rat["kind"] = "monster"
	rat["pos"] = [700, 700]
	(cd["tokens"] as Array).append(rat)
	Library.save_doc(map_id, doc)
	Play.start_scene(d["scenes"][0])
	await frames(20)
	pv = find_view(get_tree().root)
	if pv == null:
		print("DRIVER FAIL: no play view")
		return
	var view: MapView = Play.get_view()
	Play.place_party(Vector2(540, 1000))
	await frames(4)
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
	# ---- 1 peek + follow: the chip and its tooltip
	PlayLevels.show(str(cellar["id"]))
	await frames(6)
	Play.set_tv_mode("follow")
	view.set_view(Vector2(1400, 400), 1.6)
	await frames(6)
	var chip: Control = pv.find_child("TvLevel", true, false)
	var tip := UI.label(chip.tooltip_text if chip != null else "(no chip)", "Small")
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 6, AppTheme.BORDER, 1, 8, 6))
	panel.add_child(tip)
	panel.custom_minimum_size.x = UI.s(380)
	panel.position = Vector2(UI.s(380), UI.s(110))
	pv.add_child(panel)
	await snap("1_peek_follow_chip_tooltip")
	panel.queue_free()
	print("TV center held: ", Play.tv_center(), " GM center: ", view.get_center(), " held=", Play.is_follow_held())
	# ---- 2 the editor deletes the cellar while the GM looks at it
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	MapLevels.migrate(lib)
	if MapLevels.active_id(lib) == str(cellar["id"]):
		MapLevels.switch(lib, MapLevels.FIRST_ID)
	var keep: Array = []
	for l in lib["levels"]:
		if str(l["id"]) != str(cellar["id"]):
			keep.append(l)
	lib["levels"] = keep
	Library.save_doc(map_id, lib)
	await get_tree().create_timer(1.0).timeout
	await frames(6)
	view.fit(false)
	await snap("2_level_deleted_party_kept")
	print("after delete: level=", PlayLevels.active(), " tokens=", Play.tokens().size(), " reloads=", Play.live_reloads)
	Play.set_tv_mode("fit")
	Play.close_player_window()
	OS.low_processor_usage_mode = false
