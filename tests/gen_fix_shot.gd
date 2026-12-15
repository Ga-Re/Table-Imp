extends Node
## Screenshot driver for the wave-7 gen fixes (tools/shot.sh generators <png> 40 '{}' res://tests/gen_fix_shot.gd).
## GEN_MIN=1 → minimum window (1100 × 680 logical). GEN_TAB = shop | treasure | npc | tables:
##   shop     magic shop (no empty Stock row) + shared "Magic items" source option
##   treasure hoard with the own value steps + magic source info
##   npc      locked name → the Species re-roll button is disabled (dependency)
##   tables   comma lines stay rows + a reference mesh roll that stops with the budget warning


func run() -> void:
	if OS.get_environment("GEN_MIN") == "1":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		for i in 10:
			await get_tree().process_frame
	if Campaigns.list_campaigns().is_empty():
		Campaigns.create_campaign("Shadows of the North")
	var tab := OS.get_environment("GEN_TAB")
	if tab == "tables":
		var refs := ""
		for i in 7:
			refs += "[[table:Mesh %d]] " % i
		for i in 7:
			GenTables.create("Mesh %d" % i, [{"weight": 1, "text": "m%d %s" % [i, refs]}])
	await get_tree().process_frame
	var view: Control = null
	for n in get_tree().root.find_children("*", "Control", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path == "res://gen/gen_view.gd":
			view = n
	if view == null:
		print("gen_fix_shot: view not found")
		return
	var st: Dictionary = view.get("_st")
	# options before the tab is built so the form shows them
	st["shop_kind"] = "magic"
	st["shop_settle"] = "city"
	st["tr_mode"] = "hoard"
	st["tr_tier"] = "t3"
	match tab:
		"shop":
			st["shop_kind"] = "magic"
			st["shop_settle"] = "city"
			view.call("open", {"tab": "shop"})
			await get_tree().process_frame
			view.call("_generate", "shop")
		"treasure":
			st["tr_mode"] = "hoard"
			st["tr_tier"] = "t3"
			view.call("open", {"tab": "treasure"})
			await get_tree().process_frame
			view.call("_update_treasure_form")
			view.call("_generate", "treasure")
		"npc":
			view.call("open", {"tab": "npc"})
			await get_tree().process_frame
			var r: Dictionary = view.call("result_of", "npc")
			GenEngine.set_locked(r, "name", true)
			(view.get("_cards")["npc"] as GenCard).show_result(r)
		"tables":
			view.call("open", {"tab": "tables"})
			await get_tree().process_frame
			var panel: GenTablesPanel = view.get("_tables")
			panel.call("_new_table")
			for i in 3:
				await get_tree().process_frame
			var te: TextEdit = panel.get("_text")
			te.text = "A merchant, lost on the road\nTwo wolves, hungry\n#1 suspect: the miller\nThick fog [[table:Mesh 0]]"
			panel.call("_save_now")
			panel.show_result(GenTables.roll_result(panel.get("_cur"), {"face": 4}))
