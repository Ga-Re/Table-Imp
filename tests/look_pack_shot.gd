extends "res://tests/atlas_land_shot.gd"
## Visual driver: Appearance → icons card, "More designs", "More icon sets", the question design icons vs. icon set.
## The offer is the local official-packages/index.json (with its pictures), not the repository.
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/look_pack_shot.gd


func run() -> void:
	App.set_continuous("look_pack_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	var local := ProjectSettings.globalize_path("res://official-packages")
	var index: Dictionary = Store.read_json(local.path_join("index.json"), {})
	OfficialPacks._entries = (index.get("entries", []) as Array).duplicate(true)
	OfficialPacks._loaded = true
	for e: Dictionary in OfficialPacks._entries:
		var img := str(e.get("image", ""))
		if not img.is_empty():
			Store.write_bytes(OfficialPacks.cache_dir().path_join("pic-%s-%s" % [Store.safe_filename(str(e.get("version", ""))), img.get_file()]), FileAccess.get_file_as_bytes(local.path_join(img.get_file())))
	IconPacks.install_file(local.path_join("icons-phosphor-duotone.timp"))
	await get_tree().create_timer(0.6).timeout
	App.navigate("settings", {"tab": "appearance"})
	await get_tree().create_timer(5.0).timeout
	for sc: Node in get_tree().root.find_children("*", "ScrollContainer", true, false):
		if (sc as Control).is_visible_in_tree() and (sc as ScrollContainer).get_v_scroll_bar().max_value > 600:
			(sc as ScrollContainer).scroll_vertical = 100000
	await get_tree().create_timer(0.6).timeout
	await snap("p1_icons_card")
	PackDialog.open(get_tree().root, "look")
	await get_tree().create_timer(2.0).timeout
	await snap("p2_designs", _dialog())
	_dialog().queue_free()
	await get_tree().process_frame
	PackDialog.open(get_tree().root, "icons")
	await get_tree().create_timer(2.0).timeout
	await snap("p3_icons", _dialog())
	_dialog().queue_free()
	await get_tree().process_frame
	LookChoice.choose_icons(get_tree().root, "phosphor-duotone")
	await get_tree().create_timer(0.8).timeout
	await snap("p4_question", _dialog())


func _dialog() -> Window:
	var d := get_tree().root.find_children("*", "AcceptDialog", true, false)
	return d.back() as Window if not d.is_empty() else null
