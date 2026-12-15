extends Node
## playgap-fix (finding 1): builds the Play view with a running scene, rolls the save-target hook, then lets the
## process quit. Run by tests/playgap_fix_exit.sh, which checks the EXIT CODE (a lambda kept in a static var of play/
## aborted every such process at exit: libc++abi "recursive_mutex lock failed", rc 134).

var failures := 0


func run() -> void:
	await Library.wait_idle()
	var doc := Model.map("Exit", 1200, 800)
	var t := Model.token("Aria")
	t["kind"] = "pc"
	t["pos"] = [300, 300]
	doc["tokens"].append(t)
	var c := Campaigns.create_campaign("Exit probe")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "Exit", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Exit")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	var host := Control.new()
	host.size = Vector2(1100, 680)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	for i in 6:
		await get_tree().process_frame
	if not Play.save_target_source.is_valid():
		failures += 1
		print("TEST FAIL: the play view did not wire the save targets")
	PlaySaves.target_tokens()
	print("exit probe: view built, quitting")
