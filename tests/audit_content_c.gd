extends "res://tests/audit_content_base.gd"
## UI audit part C: detail states (character sheet, NPC, enemy stat block, library item, wiki edit + graph) and the
## main dialogs reachable from the content views. AUDIT_ONLY=detail|dlg limits the run.


func press(view_id: String, text: String) -> bool:
	var v := find_view(view_id)
	if v == null:
		return false
	for n: Node in v.find_children("*", "BaseButton", true, false):
		var b := n as BaseButton
		if b.is_visible_in_tree() and ((b is Button and (b as Button).text.strip_edges() == text) or b.tooltip_text == text):
			b.pressed.emit()
			return true
	report.append("press: not found %s / %s" % [view_id, text])
	return false


func snap_dialog(name: String) -> void:
	await get_tree().create_timer(1.0).timeout
	var wins: Array = get_tree().root.find_children("*", "Window", true, false).filter(func(w: Node) -> bool: return (w as Window).visible and not (w is PopupMenu))
	if wins.is_empty():
		report.append("dialog %s: none open" % name)
		await shot(name)
		return
	var w: Window = wins.back()
	report.append("dialog %s: %s size %s" % [name, w.title, str(w.size)])
	await shot(name, w, w)
	w.hide()
	w.queue_free()
	await get_tree().create_timer(0.3).timeout


func run() -> void:
	await setup_window()
	await Library.wait_idle()
	var ids := {}
	for l: String in FileAccess.get_file_as_string(out.path_join("ids.txt")).split("\n", false):
		ids[l.get_slice("=", 0)] = l.get_slice("=", 1)
	var only := OS.get_environment("AUDIT_ONLY")
	if only.is_empty() or only.contains("detail"):
		var chars := Campaigns.list_characters()
		await go("people", {"character_id": str(chars[0]["id"])}, 1.5)
		await shot("c_character")
		var npc := ""
		for d: Dictionary in NpcStore.list():
			if str(d["name"]) == "Henrike Dornbusch":
				npc = str(d["id"])
		await go("people", {"npc_id": npc}, 1.5)
		await shot("c_npc")
		var cr := Library.query_ids({"kind": "creature"})
		await go("people", {"tab": "enemies", "item_id": str(cr[0])}, 1.5)
		await shot("c_enemy")
		var maps := Library.query_ids({"kind": "map"})
		await go("library", {"item_id": str(maps[0])}, 1.5)
		await shot("c_library_item")
		await go("wiki", {"page_id": str(ids.get("mara", "")), "edit": true}, 1.5)
		await shot("c_wiki_edit")
		var wv := find_view("wiki")
		wv.call("set_graph", true)
		await get_tree().create_timer(2.5).timeout
		await shot("c_wiki_graph")
		wv.call("set_graph", false)
	if only.is_empty() or only.contains("dlg"):
		await go("wiki", {"world_id": str(ids.get("wid", ""))}, 1.2)
		if press("wiki", "Neue Seite"):
			await snap_dialog("d_wiki_new_page")
		await go("notes", {}, 1.2)
		if press("notes", "Sync-Ziele"):
			await snap_dialog("d_notes_sync")
		await go("notes", {}, 0.6)
		if press("notes", "Neue Wiki-Seite"):
			await snap_dialog("d_notes_new_wiki")
		await go("generators", {"tab": "npc"}, 1.0)
		if press("generators", "Als NSC speichern"):
			await snap_dialog("d_gen_save_npc")
		await go("people", {"tab": "npcs"}, 1.0)
		if press("people", "Umwandeln …"):
			await snap_dialog("d_npc_convert")
	finish()
