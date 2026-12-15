extends Node
## Reviewer test (journey lens), headless: deleting things that Play / the editor still reference.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/review_journey_more.gd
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
	var m := Model.token("Party")
	m["kind"] = "marker"
	m["pos"] = [550, 550]
	(doc["tokens"] as Array).append(m)
	return Library.create_item("map", name, {"doc": doc})


func _tree(root: String) -> String:
	var out := PackedStringArray()
	for p in Store.walk(root):
		out.append(p.trim_prefix(root))
	return "\n    ".join(out)


func run() -> void:
	main = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await Library.wait_idle()
	await frames(6)
	var map_id := str(_make_map("M")["id"])
	var ch := Model.character("Thalia")
	Campaigns.save_character(ch)

	# ---------- M1 session deleted while one of its scenes is being played
	var camp := Campaigns.create_campaign("Del")
	var cid := str(camp["id"])
	camp["character_ids"] = [ch["id"]]
	Campaigns.save_campaign(camp)
	var s1 := Campaigns.create_session(cid, "One")
	var a := Campaigns.create_scene(cid, str(s1["id"]), "A")
	a["map_id"] = map_id
	Campaigns.save_scene(a)
	Play.start_scene(a)
	await frames(6)
	ok(Play.is_running(), "M1 scene A running")
	var sdir := Campaigns.session_dir(cid, str(s1["id"]))
	CampaignOps.delete_session(s1)
	await frames(6)
	info("M1 after deleting the session: Play.is_running=%s active scene=“%s” find_scene empty=%s" % [str(Play.is_running()), str(Play.active_scene().get("title", "")), str(Campaigns.find_scene(str(a["id"])).is_empty())])
	ok(not Play.is_running(), "M1 Play stops when the session of the running scene is deleted")
	if Play.is_running():
		Play.get_view().move_token(str(Play.tokens()[0]["id"]), Vector2(700, 700))
		Play.mark_dirty()
		Play.stop()
	await frames(4)
	ok(not DirAccess.dir_exists_absolute(sdir), "M1 deleted session folder stays deleted (exists: %s)" % str(DirAccess.dir_exists_absolute(sdir)))
	if DirAccess.dir_exists_absolute(sdir):
		info("M1 resurrected files:\n    " + _tree(sdir))
	Campaigns.reload()
	info("M1 after reload: sessions=%d" % Campaigns.list_sessions(cid).size())

	# ---------- M2 campaign deleted while playing
	var s2 := Campaigns.create_session(cid, "Two")
	var b := Campaigns.create_scene(cid, str(s2["id"]), "B")
	b["map_id"] = map_id
	Campaigns.save_scene(b)
	Play.start_scene(b)
	await frames(6)
	var cdir := Campaigns.campaign_dir(cid)
	CampaignOps.delete_campaign(camp)
	await frames(6)
	ok(not Play.is_running(), "M2 Play stops when the campaign of the running scene is deleted (running=%s)" % str(Play.is_running()))
	if Play.is_running():
		Play.add_party_to_initiative()
		Play.stop()
	ok(not DirAccess.dir_exists_absolute(cdir), "M2 deleted campaign folder stays deleted")
	if DirAccess.dir_exists_absolute(cdir):
		info("M2 resurrected files:\n    " + _tree(cdir))
	Campaigns.reload()
	info("M2 after reload: campaigns=%d" % Campaigns.list_campaigns().size())

	# ---------- M3 map deleted in the library while it is open in the (hidden) map editor
	App.navigate("map_editor", {"map_id": map_id})
	await frames(8)
	var ed: MapEditorView = view_of("map_editor")
	ok(ed.has_map(), "M3 map open in the editor")
	App.navigate("library")
	await frames(6)
	Library.delete_item(map_id)
	await frames(6)
	ok(not Library.has_item(map_id), "M3 map deleted in the library")
	App.navigate("map_editor")
	await frames(8)
	var banner: Control = ed.get("_banner")
	info("M3 back in the editor: has_map=%s banner visible=%s dirty=%s" % [str(ed.has_map()), str(banner.visible), str(ed.dirty)])
	ok(not ed.has_map() or banner.visible, "M3 editor closes the deleted map or warns about it when shown again")
	if ed.has_map():
		ed.set_tool("wall")
		ed.tool.add_point(Vector2(0, 0))
		ed.tool.add_point(Vector2(300, 0))
		ed.tool.finish()
		await get_tree().create_timer(2.6).timeout
		await frames(4)
		ok(not Library.has_item(map_id), "M3 the deleted map is not silently re-created by autosave (in library again: %s)" % str(Library.has_item(map_id)))

	# ---------- M5 scene switch + M6 unsaved play state at workspace switch
	var camp2 := Campaigns.create_campaign("Sw")
	var c2 := str(camp2["id"])
	camp2["character_ids"] = [ch["id"]]
	Campaigns.save_campaign(camp2)
	var t1 := Campaigns.create_session(c2, "S")
	var map2 := str(_make_map("M2")["id"])
	var x := Campaigns.create_scene(c2, str(t1["id"]), "X")
	var y := Campaigns.create_scene(c2, str(t1["id"]), "Y")
	x["map_id"] = map2
	y["map_id"] = map2
	Campaigns.save_scene(x)
	Campaigns.save_scene(y)
	Play.start_scene(x)
	await frames(6)
	var pc: Dictionary = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("kind", "")) == "pc")[0]
	Play.get_view().move_token(str(pc["id"]), Vector2(1234, 987))
	Play.switch_scene(y)
	await frames(6)
	var stx: Dictionary = Store.read_json(Campaigns.scene_dir(x).path_join("state.json"), {})
	var found := false
	for t in stx.get("map", {}).get("tokens", []):
		if Store.v2(t["pos"]).distance_to(Vector2(1234, 987)) < 80:
			found = true
	ok(found, "M5 switching scenes saves the state of the scene left behind")
	var pcy: Dictionary = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("kind", "")) == "pc")[0]
	Play.get_view().move_token(str(pcy["id"]), Vector2(1500, 300))
	Play.mark_dirty()
	var ydir := Campaigns.scene_dir(y)
	var ws_a := App.workspace
	var ws_b := ws_a + "-B"
	Store.remove_recursive(ws_b)
	App.set_workspace(ws_b)
	await Library.wait_idle()
	await get_tree().create_timer(2.0).timeout
	var sty: Dictionary = Store.read_json(ydir.path_join("state.json"), {})
	found = false
	for t in sty.get("map", {}).get("tokens", []):
		if Store.v2(t["pos"]).distance_to(Vector2(1500, 300)) < 80:
			found = true
	ok(found, "M6 the running scene's latest state is saved before the workspace is switched")
	info("M6 workspace B content: \n    " + _tree(ws_b).replace("\n", "\n").substr(0, 600))
	print("RJ DONE fails=%d" % fails)
	main.queue_free()
