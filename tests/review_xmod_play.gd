extends Node
## Reviewer (xmod) scenario: cross-module behaviour play <-> campaign <-> library/editor.
var failures := 0


func note(msg: String) -> void:
	print("XMOD: " + msg)


func _map(name: String, tokens: Array) -> Dictionary:
	var doc := Model.map(name, 2000, 1000)
	for tn in tokens:
		var t := Model.token(str(tn))
		t["kind"] = "monster"
		t["pos"] = [500.0, 500.0]
		(doc["tokens"] as Array).append(t)
	return Library.create_item("map", name, {"doc": doc})


func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("C")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Scene")
	var map_a := _map("A", ["GoblinA"])
	var map_b := _map("B", ["OrcB1", "OrcB2"])
	sc["map_id"] = map_a["id"]
	Campaigns.save_scene(sc)

	# ---- T1: prep after a first (test) start is ignored
	Play.start_scene(sc)
	Play.save_now()
	Play.stop()
	var doc := Library.load_doc(map_a["id"])
	var extra := Model.token("AddedInEditor")
	extra["kind"] = "monster"
	(doc["tokens"] as Array).append(extra)
	var door := Model.wall("door")
	door["points"] = [[100, 100], [200, 100]]
	(doc["walls"] as Array).append(door)
	Library.save_doc(map_a["id"], doc)
	Play.start_scene(sc)
	var names: Array = []
	for t in Play.tokens():
		names.append(t["name"])
	note("T1 tokens after editing the map and restarting the scene: %s (map doc has GoblinA + AddedInEditor)" % str(names))
	note("T1 walls in live map: %d" % (Play.active_map()["walls"] as Array).size())

	# ---- T2: change the map of the running scene (campaign view mutates the cached doc + save_scene)
	sc["map_id"] = map_b["id"]
	Campaigns.save_scene(sc)
	names = []
	for t in Play.tokens():
		names.append(t["name"])
	note("T2 live tokens right after scene.map_id := B while running: %s" % str(names))
	Play.save_now()
	var st: Dictionary = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	var st_names: Array = []
	for t in st.get("map", {}).get("tokens", []):
		st_names.append(t["name"])
	note("T2 state.json map_id == B: %s, tokens stored: %s" % [str(st.get("map_id", "")) == str(map_b["id"]), str(st_names)])
	Play.stop()
	Play.start_scene(sc)
	names = []
	for t in Play.tokens():
		names.append(t["name"])
	note("T2 tokens after restart on map B: %s (map B has OrcB1, OrcB2)" % str(names))
	Play.stop()

	# ---- T3: delete the session of the running scene
	Play.start_scene(sc)
	Campaigns.delete_session(c["id"], s["id"])
	note("T3 after deleting the running scene's session: Play.is_running=%s" % Play.is_running())
	Play.mark_dirty()
	Play.save_now()
	note("T3 zombie scene dir recreated: %s" % DirAccess.dir_exists_absolute(Campaigns.scene_dir(sc)))
	Play.stop()
