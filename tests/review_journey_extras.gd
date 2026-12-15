extends Node
## Reviewer test (journey lens), headless: cross-module edge cases around Play / Campaigns / Library / App.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/review_journey_extras.gd
var fails := 0
var main: Node


func ok(cond: bool, msg: String) -> void:
	print(("RJ ok   : " if cond else "RJ FAIL : ") + msg)
	if not cond:
		fails += 1


func info(msg: String) -> void:
	print("RJ info : " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func view_of(id: String) -> Control:
	return (main.get("_views") as Dictionary).get(id)


func _make_map(name: String) -> Dictionary:
	var doc := Model.map(name, 2000, 1400)
	var room := Model.wall("solid")
	room["points"] = [[200, 200], [1000, 200], [1000, 900], [200, 900]]
	room["closed"] = true
	(doc["walls"] as Array).append(room)
	var door := Model.wall("door")
	door["points"] = [[1000, 500], [1000, 600]]
	(doc["walls"] as Array).append(door)
	var m := Model.token("Party")
	m["kind"] = "marker"
	m["pos"] = [550, 550]
	(doc["tokens"] as Array).append(m)
	return Library.create_item("map", name, {"doc": doc})


func run() -> void:
	info("Library.is_loaded() when the first script runs after boot: %s" % str(Library.is_loaded()))
	main = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await Library.wait_idle()
	await frames(6)
	var ws_a := App.workspace

	# ---------------- seed through the autoload APIs (UI paths are covered by review_journey_drive.gd)
	var camp := Campaigns.create_campaign("Edge")
	var cid := str(camp["id"])
	var s1 := Campaigns.create_session(cid, "One")
	var s2 := Campaigns.create_session(cid, "Two")
	var a := Campaigns.create_scene(cid, str(s1["id"]), "A")
	var b := Campaigns.create_scene(cid, str(s1["id"]), "B")
	var ch1 := Model.character("Thalia")
	var ch2 := Model.character("Borin")
	Campaigns.save_character(ch1)
	Campaigns.save_character(ch2)
	camp["character_ids"] = [ch1["id"], ch2["id"]]
	Campaigns.save_campaign(camp)
	var map_item := _make_map("EdgeMap")
	var map_id := str(map_item["id"])
	a["map_id"] = map_id
	a["encounter"] = [Model.encounter_entry("Rat")]
	Campaigns.save_scene(a)
	b["map_id"] = map_id
	Campaigns.save_scene(b)

	# ---------------- T1 dashboard "Play" while scene B is the active one
	App.navigate("campaigns", {"scene_id": b["id"]})
	await frames(6)
	var cv: Control = view_of("campaigns")
	cv.call("start_scene", b)
	await frames(6)
	ok(Play.is_running() and str(Play.active_scene()["id"]) == str(b["id"]), "T1 scene B started from the campaign view")
	Play.stop()
	info("T1 statuses after playing B: A=%s B=%s session=%s" % [a["status"], b["status"], s1["status"]])
	App.navigate("dashboard")
	await frames(8)
	var dash: Control = view_of("dashboard")
	var play_btn: Button = null
	for n: Node in dash.find_children("*", "Button", true, false):
		if (n as Button).text == "Play" and (n as Button).is_visible_in_tree():
			play_btn = n
	ok(play_btn != null, "T1 dashboard shows a Play button for the running session")
	if play_btn != null:
		play_btn.pressed.emit()
		await frames(6)
		ok(str(Play.active_scene().get("id", "")) == str(b["id"]), "T1 dashboard Play resumes the ACTIVE scene B (started: “%s”)" % str(Play.active_scene().get("title", "")))
		info("T1 statuses after dashboard Play: A=%s B=%s" % [a["status"], b["status"]])
	Play.stop()
	b["status"] = "planned"
	a["status"] = "planned"
	Campaigns.save_scene(a)
	Campaigns.save_scene(b)

	# ---------------- T2 play A, build state, move the scene to another session, resume
	cv.call("start_scene", a)
	await frames(6)
	var pcs: Array = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("kind", "")) == "pc")
	ok(pcs.size() == 2, "T2 PCs auto-placed (%d)" % pcs.size())
	Play.add_party_to_initiative()
	for e in a["encounter"]:
		Play.spawn_entry(e, true, true)
	Play.get_view().move_token(str(pcs[0]["id"]), Vector2(350, 850))
	Play.initiative.next_turn()
	var st_a := Play.export_state()
	Play.stop()
	var dir_old := Campaigns.scene_dir(a)
	ok(FileAccess.file_exists(dir_old.path_join("state.json")), "T2 state.json saved on stop")
	# duplicate: by design without runtime state
	var copy: Dictionary = cv.call("duplicate_item", cv.call("meta_for", "scene", a))
	ok(not copy.is_empty() and not FileAccess.file_exists(Campaigns.scene_dir(copy).path_join("state.json")), "T2 duplicate has no state.json (fresh start)")
	ok(str(copy["map_id"]) == map_id and (copy["encounter"] as Array).size() == 1, "T2 duplicate keeps map + encounter")
	# move while NOT running
	ok(cv.call("move_scene_to", a, str(s2["id"])), "T2 scene moved to session Two")
	var dir_new := Campaigns.scene_dir(a)
	ok(dir_new != dir_old and FileAccess.file_exists(dir_new.path_join("state.json")) and not DirAccess.dir_exists_absolute(dir_old), "T2 state.json moved with the scene folder")
	cv.call("start_scene", a)
	await frames(6)
	var st_b := Play.export_state()
	ok(JSON.stringify(st_b["initiative"]) == JSON.stringify(st_a["initiative"]) and (st_b["map"]["tokens"] as Array).size() == (st_a["map"]["tokens"] as Array).size(), "T2 moved scene resumes with tokens + initiative")
	# move WHILE running
	ok(cv.call("move_scene_to", a, str(s1["id"])), "T2 scene moved back while it is being played")
	await frames(4)
	ok(Play.is_running() and str(Play.active_scene().get("id", "")) == str(a["id"]), "T2 Play keeps running after the move")
	Play.mark_dirty()
	Play.save_now()
	ok(FileAccess.file_exists(Campaigns.scene_dir(a).path_join("state.json")) and not DirAccess.dir_exists_absolute(dir_new), "T2 running scene saves into the new folder; old folder not resurrected (old exists: %s)" % str(DirAccess.dir_exists_absolute(dir_new)))

	# ---------------- T3 character deleted while in initiative / on the map
	var n_comb := Play.initiative.combatants.size()
	Campaigns.delete_character(str(ch2["id"]))
	await frames(6)
	var ghost := Play.initiative.find_by_character(str(ch2["id"]))
	var ghost_tok: Array = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("character_id", "")) == str(ch2["id"]))
	info("T3 after deleting Borin: combatants %d → %d, ghost combatant=%s, ghost token on map=%d" % [n_comb, Play.initiative.combatants.size(), str(not ghost.is_empty()), ghost_tok.size()])
	if not ghost.is_empty():
		Play.initiative.damage(str(ghost["id"]), 3)
	Play.initiative.next_turn()
	Play.initiative.next_turn()
	Play.initiative.next_turn()
	App.navigate("play")
	await frames(8)
	ok(true, "T3 no crash damaging / cycling turns with a deleted character")
	Play.add_party_to_initiative()
	ok(Play.initiative.combatants.size() == n_comb, "T3 re-adding the party does not duplicate (%d)" % Play.initiative.combatants.size())
	Play.stop()

	# ---------------- T4 map deleted in the library
	var before: Dictionary = Store.read_json(Campaigns.scene_dir(a).path_join("state.json"), {})
	ok(before.has("map") and (before["map"]["tokens"] as Array).size() >= 3, "T4 state.json has the token state before the map is deleted")
	var map_doc_backup := Library.load_doc(map_id).duplicate(true)
	App.navigate("campaigns", {"scene_id": a["id"]})
	await frames(6)
	Library.delete_item(map_id)
	await frames(8)
	var sp: Control = cv.call("detail_panel")
	var labels := PackedStringArray()
	for l: Node in sp.find_children("*", "Label", true, false):
		labels.append((l as Label).text)
	ok("Map not found" in labels, "T4 scene detail shows “Map not found” after the map was deleted")
	cv.call("start_scene", a)
	await frames(6)
	ok(Play.is_running() and not Play.has_map(), "T4 scene starts without map (narrative mode)")
	info("T4 initiative kept: %d combatants" % Play.initiative.combatants.size())
	Play.stop()
	var after: Dictionary = Store.read_json(Campaigns.scene_dir(a).path_join("state.json"), {})
	ok(after.has("map"), "T4 starting + stopping a scene whose map is missing keeps the saved token/door state (state.json keys now: %s)" % str(after.keys()))
	# the map comes back with the same id (editor: “Saving creates it again”, or restored from the trash)
	Library.create_item("map", "EdgeMap", {"id": map_id, "doc": map_doc_backup})
	cv.call("start_scene", a)
	await frames(6)
	var pcs2: Array = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("kind", "")) == "pc")
	info("T4 after the map is back: tokens=%d (pcs %d), pc0 pos=%s (was moved to (350, 850))" % [Play.tokens().size(), pcs2.size(), str(pcs2[0]["pos"]) if not pcs2.is_empty() else "-"])
	Play.stop()

	# ---------------- T5 Library index not loaded yet (app start / workspace switch) when a scene is started
	Library.call("_reload")
	ok(not Library.is_loaded(), "T5 library index loads asynchronously")
	var pre: Dictionary = Store.read_json(Campaigns.scene_dir(a).path_join("state.json"), {})
	Play.start_scene(a)
	var had_map := Play.has_map()
	info("T5 scene started while the library index is loading → has_map=%s" % str(had_map))
	await Library.wait_idle()
	await frames(4)
	info("T5 after the index finished loading: has_map=%s (scene map exists: %s)" % [str(Play.has_map()), str(Library.has_item(map_id))])
	ok(Play.has_map(), "T5 a scene started during library loading gets its map once the library is ready")
	Play.stop()
	var post: Dictionary = Store.read_json(Campaigns.scene_dir(a).path_join("state.json"), {})
	ok(post.has("map") == pre.has("map"), "T5 saved token state survives that start/stop (map key before=%s after=%s)" % [str(pre.has("map")), str(post.has("map"))])

	# ---------------- T6 workspace switch at runtime
	App.navigate("campaigns", {"scene_id": a["id"]})
	await frames(6)
	App.navigate("map_editor", {"map_id": map_id})
	await frames(6)
	var ed: MapEditorView = view_of("map_editor")
	ok(ed.has_map() and ed.map_id == map_id, "T6 editor has the map of workspace A open")
	var note := Notes.create_note(cid, "Lore A", {"body": "secret of A"})
	App.navigate("notes", {"note_id": note["id"]})
	await frames(6)
	App.navigate("people", {"character_id": ch1["id"]})
	await frames(6)
	cv.call("start_scene", a)
	await frames(6)
	ok(Play.is_running(), "T6 a scene is running before the switch")
	App.navigate("settings")
	await frames(4)
	var ws_b := ws_a.get_base_dir().path_join(ws_a.get_file() + "-B")
	Store.remove_recursive(ws_b)
	App.set_workspace(ws_b)
	await frames(4)
	await Library.wait_idle()
	await frames(10)
	ok(App.workspace == ws_b, "T6 workspace switched")
	ok(Campaigns.list_campaigns().is_empty() and Campaigns.list_characters().is_empty(), "T6 Campaigns reloaded (empty)")
	ok(Notes.list_notes().is_empty(), "T6 Notes reloaded (empty)")
	ok(not Library.has_item(map_id), "T6 Library reloaded (map of A gone)")
	ok(not Play.is_running(), "T6 Play stopped")
	info("T6 initiative after switch: %d combatants (stale from workspace A if > 0)" % Play.initiative.combatants.size())
	info("T6 Library items in B: %d (starter content generated: %s)" % [Library.all_items().size(), str(Library.has_item("starter-asset-fackel"))])
	for id: String in ["campaigns", "map_editor", "notes", "people", "play", "dashboard", "library"]:
		App.navigate(id)
		await frames(8)
	info("T6 campaign view selection after switch: %s" % str(cv.call("selection")))
	ok((cv.call("selection") as Dictionary).is_empty(), "T6 campaign view shows no stale selection")
	info("T6 editor after switch: has_map=%s map_id=%s (exists in B: %s)" % [str(ed.has_map()), ed.map_id, str(Library.has_item(ed.map_id))])
	ok(not ed.has_map(), "T6 map editor closed the map of the old workspace")
	if ed.has_map():
		# the DM keeps drawing: where does it go?
		App.navigate("map_editor")
		await frames(4)
		ed.set_tool("wall")
		ed.tool.add_point(Vector2(0, 0))
		ed.tool.add_point(Vector2(300, 0))
		ed.tool.finish()
		await ed.save_now(true)
		info("T6 after editing the stale map: Library(B).has_item=%s  doc path=%s" % [str(Library.has_item(map_id)), Library.doc_path(map_id)])
	var pv: Control = view_of("people")
	info("T6 people view char id after switch: “%s”" % str(pv.get("_char_id")))
	var nv: Control = view_of("notes")
	App.navigate("notes")
	await frames(6)
	if nv.has_method("flush"):
		nv.call("flush")
	var leaked := PackedStringArray()
	for p in Store.walk(ws_b):
		if p.contains("/cache/") or p.contains("/library/collections/starter") or p.contains("/library/files/"):
			continue
		leaked.append(p.trim_prefix(ws_b))
	info("T6 files in workspace B after touring the views:\n    " + "\n    ".join(leaked))
	# and back: A must be intact
	App.set_workspace(ws_a)
	await Library.wait_idle()
	await frames(10)
	ok(Campaigns.list_campaigns().size() == 1 and Library.has_item(map_id) and not Notes.get_note(str(note["id"])).is_empty(), "T6 switching back to A restores campaigns, library and notes")
	App.navigate("campaigns")
	await frames(8)
	info("T6 campaign view selection after switching back: %s" % str(cv.call("selection")))
	print("RJ DONE fails=%d" % fails)
	main.queue_free()
