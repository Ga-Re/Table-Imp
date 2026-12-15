extends Node
## Visual driver: the Play dock tab "Tokens" with a selection of three —
##   TT_LANG=de tools/shot.sh dashboard /tmp/out.png 20 '{}' res://tests/play_tokens_tab_shot.gd


func run() -> void:
	App.set_language(OS.get_environment("TT_LANG") if not OS.get_environment("TT_LANG").is_empty() else "en")
	App.set_continuous("tokens_tab_shot", true)
	await get_tree().create_timer(0.5).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene((data["scenes"] as Array)[0])
	App.navigate("play", {})
	await get_tree().create_timer(0.8).timeout
	var panel: PlayTokensPanel = get_tree().root.find_children("*", "PlayTokensPanel", true, false)[0]
	(panel.get_parent().get_parent() as TabContainer).current_tab = 4
	var at := Play.get_view().get_center()
	for i in 6:
		var t := Model.token("NSC")
		t["kind"] = "npc"
		t["pos"] = Store.arr(at + Vector2(100 * (i % 3), 100 * (i / 3)))
		Play.add_token(t)
	await get_tree().create_timer(0.4).timeout
	var ids: PackedStringArray = panel.get("_order")
	for i in 3:
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = true
		mb.meta_pressed = i > 0
		panel.call("_on_row_input", mb, ids[ids.size() - 1 - i * 2])
	await get_tree().create_timer(0.5).timeout
