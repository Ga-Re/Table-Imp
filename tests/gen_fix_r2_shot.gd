extends Node
## Screenshot driver for the gen review round-2 fixes
## (tools/shot.sh generators <png> 40 '{}' res://tests/gen_fix_r2_shot.gd), minimum window (1100 × 680 logical).
## GEN_TAB = tables | quick | treasure:
##   tables    rows "5.000 …", "12:30 …", "2.5 …" keep their numbers in the editor and in the rolled result
##   quick     the Play quick panel (embedded at the right): a table created AFTER the panel was built is
##             listed, and Re-roll after a table roll shows a new table roll
##   treasure  the "Magic items" picker with compendium sources (one scan, cached)


func run() -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	for i in 10:
		await get_tree().process_frame
	if Campaigns.list_campaigns().is_empty():
		Campaigns.create_campaign("Shadows of the North")
	var tab := OS.get_environment("GEN_TAB")
	await get_tree().process_frame
	var view: Control = null
	for n in get_tree().root.find_children("*", "Control", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path == "res://gen/gen_view.gd":
			view = n
	if view == null:
		print("gen_fix_r2_shot: view not found")
		return
	match tab:
		"tables":
			view.call("open", {"tab": "tables"})
			await get_tree().process_frame
			var panel: GenTablesPanel = view.get("_tables")
			panel.call("_new_table")
			for i in 3:
				await get_tree().process_frame
			var te: TextEdit = panel.get("_text")
			te.text = "# " + I18n.t("Road events") + "\n5.000 GM in einer Truhe\n12:30 – the bells ring\n2.5 gp toll at the bridge\n4. Fog"
			panel.call("_save_now")
			panel.show_result(GenTables.roll_result(panel.get("_cur"), {"count": 6}, 7))
		"quick":
			view.call("open", {"tab": "npc"})
			await get_tree().process_frame
			GenTables.create("Weather", [{"weight": 1, "text": "Rain"}])
			var q := GenQuickPopup.new()
			var host := PanelContainer.new()
			host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 8, Color(AppTheme.ACCENT, 0.5), 1, 10, 10))
			host.custom_minimum_size = UI.sv(340, 400)
			host.size = host.custom_minimum_size
			host.position = view.size - host.custom_minimum_size - UI.sv(16, 16)
			host.add_child(q)
			view.add_child(host)
			await get_tree().process_frame
			# made in Generators while the Play panel already existed
			GenTables.create("Tavern brawl (made later)", [{"weight": 1, "text": "[[1d4]] chairs break"}, {"weight": 1, "text": "The bard keeps playing"}])
			q.setup({"tier": "t2"})
			var tb: OptionButton = q.get("_table")
			for i in tb.item_count:
				if tb.get_item_text(i).begins_with("Tavern brawl"):
					tb.select(i)
			q.generate("name")
			q.call("_roll_table")
			await get_tree().process_frame
			for c in q.find_children("*", "Button", true, false):
				if (c as Button).tooltip_text == I18n.t("Re-roll"):
					(c as Button).pressed.emit()
					break
		"treasure":
			var comp: Node = get_tree().root.get_node_or_null("Compendium")
			if comp != null:
				var man: Dictionary = comp.get("_manifests")
				var rows: Array[Dictionary] = comp.get("_rows")
				var names: PackedStringArray = comp.get("_names")
				man["shotsrc"] = {"id": "shotsrc", "name": "Homebrew 5E items", "system": "dnd5e-2024", "license": "CC-BY-4.0",
					"attribution": "Own content", "enabled": true}
				for k in 30:
					rows.append({"id": "shotsrc:mi:%d" % k, "source": "shotsrc", "system": "dnd5e-2024", "type": "magic_item",
						"name": "Lantern of Calm %d" % k, "summary": "", "tags": ["category:wondrous"], "num": float((k % 5) + 1),
						"license": "CC-BY-4.0", "_b": 0})
					names.append("lantern of calm %d" % k)
				comp.set("_rows", rows)
				comp.set("_names", names)
			var st: Dictionary = view.get("_st")
			st["tr_mode"] = "hoard"
			st["tr_tier"] = "t2"
			view.call("open", {"tab": "treasure"})
			await get_tree().process_frame
			view.call("_update_treasure_form")
			view.call("_generate", "treasure")
	for i in 5:
		await get_tree().process_frame
