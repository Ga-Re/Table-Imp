extends Node
## gen/ UI: Generators view (tabs, generate, lock + re-roll, names, open args), roll tables panel
## (edit → save → roll), GenQuickPopup, views registry entry.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	var def := Views.get_def("generators")
	check(str(def.get("script", "")) == "res://gen/gen_view.gd" and UI.has_icon(str(def.get("icon", ""))), "views registry entry")
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	v.size = Vector2(1100, 680)
	add_child(v)
	await get_tree().process_frame
	for tab: String in ["npc", "tavern", "rumour", "treasure", "shop"]:
		v.call("open", {"tab": tab})
		await get_tree().process_frame
		var r: Dictionary = v.call("result_of", tab)
		check(not r.is_empty(), "tab %s generates on first show" % tab)
	var npc: Dictionary = v.call("result_of", "npc")
	GenEngine.set_locked(npc, "name", true)
	var name := GenEngine.field_text(npc, "name")
	var card: GenCard = v.get("_cards")["npc"]
	card.lock_changed.emit("secret", true)
	card.reroll_field.emit("quirk")
	var after: Dictionary = v.call("result_of", "npc")
	check(GenEngine.field_text(after, "name") == name, "locked name kept after field re-roll")
	check(bool(GenEngine.get_field(after, "secret").get("locked", false)), "lock via card signal")
	v.call("_npc_with_name", "Testa Namesake")
	check(GenEngine.field_text(v.call("result_of", "npc"), "name") == "Testa Namesake", "build NPC around a name")
	v.call("open", {"tab": "names"})
	await get_tree().process_frame
	var flow: HFlowContainer = v.get("_nm_flow")
	check(flow.get_child_count() >= 12, "names shown: %d" % flow.get_child_count())
	# roll tables panel
	v.call("open", {"tab": "tables"})
	await get_tree().process_frame
	var panel: GenTablesPanel = v.get("_tables")
	panel.call("_new_table")
	await get_tree().process_frame
	var te: TextEdit = panel.get("_text")
	check(te != null, "editor shown for a new table")
	te.text = "1-2 | Fog\n3 | Rain for [[1d4]] hours"
	panel.call("_save_now")
	var cur: Dictionary = panel.get("_cur")
	var saved := GenTables.get_table(str(cur["id"]))
	check((saved.get("rows", []) as Array).size() == 2 and GenTables.die_size(saved) == 3, "edited rows saved")
	panel.call("_roll")
	var res: Dictionary = panel.get("_result")
	check(GenEngine.field_text(res, "result") == "Fog" or GenEngine.field_text(res, "result").begins_with("Rain for "), "panel roll: " + GenEngine.field_text(res, "result"))
	v.queue_free()
	await get_tree().process_frame
	# quick popup
	var q := GenQuickPopup.new()
	add_child(q)
	await get_tree().process_frame
	var got := []
	q.result_ready.connect(func(r: Dictionary) -> void: got.append(r))
	for k: String in ["name", "npc", "loot", "rumour", "tavern", "hook"]:
		q.generate(k)
	check(got.size() == 6, "quick popup emits results: %d" % got.size())
	check((got[0]["fields"] as Array).size() == 2, "quick name = name + species")
	q.call("_roll_table")
	check(got.size() == 7 and str(got[6].get("kind", "")) == "table", "quick popup rolls a table")
	q.queue_free()
	for t in GenTables.list():
		GenTables.delete(str(t["id"]))
	print("gen_view_test: %d failures" % failures)
