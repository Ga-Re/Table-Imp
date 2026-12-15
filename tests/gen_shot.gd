extends Node
## Screenshot driver for the Generators view (tools/shot.sh generators <png> 40 '{"tab":"…"}' res://tests/gen_shot.gd).
## GEN_MIN=1 → minimum window (1100 × 680 logical). GEN_TAB=<tab> selects the tab after seeding.
## GEN_TAB=quick → shows the GenQuickPopup content embedded in the view (native dialogs are not captured).


func run() -> void:
	if OS.get_environment("GEN_MIN") == "1":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		for i in 10:
			await get_tree().process_frame
	if Campaigns.list_campaigns().is_empty():
		var c := Campaigns.create_campaign("Shadows of the North")
		var s := Campaigns.create_session(c["id"], "Session 1")
		Campaigns.create_scene(c["id"], s["id"], "The crossroads inn")
	var tab := OS.get_environment("GEN_TAB")
	if tab == "tables" or tab == "quick":
		if GenTables.list().is_empty():
			GenTables.create_example()
	await get_tree().process_frame
	var view: Control = null
	for n in get_tree().root.find_children("*", "Control", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path == "res://gen/gen_view.gd":
			view = n
	if view == null:
		print("gen_shot: view not found")
		return
	if tab == "quick":
		var q := GenQuickPopup.new()
		q.custom_minimum_size = UI.sv(380, 360)
		var panel := UI.panel(q, "Card")
		panel.position = UI.sv(380, 140)
		view.add_child(panel)
		await get_tree().process_frame
		q.generate("npc")
		return
	if not tab.is_empty():
		view.call("open", {"tab": tab})
	await get_tree().process_frame
	if tab == "npc" or tab.is_empty():
		var r: Dictionary = view.call("result_of", "npc")
		GenEngine.set_locked(r, "name", true)
		(view.get("_cards")["npc"] as GenCard).show_result(r)
	if tab == "treasure":
		(view.get("_st") as Dictionary)["tr_mode"] = "hoard"
		(view.get("_st") as Dictionary)["tr_tier"] = "t2"
		view.call("_generate", "treasure")
	if tab == "tables":
		var panel: GenTablesPanel = view.get("_tables")
		panel.refresh()
		await get_tree().process_frame
		for i in 2:
			await get_tree().process_frame
		panel.call("_roll")
