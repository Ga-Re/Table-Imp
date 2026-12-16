extends Node
## Package 1, task 4: a running scene saves when the workspace is switched (token moves since the last autosave kept).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_workspace_switch_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	var h: Node = (load("res://tests/play_wave5_test.gd") as GDScript).new()
	var a: Dictionary = h._setup(true)
	h.free()
	var sc: Dictionary = a["scene"]
	Play.start_scene(sc)
	var pc := ""
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			pc = str(t["id"])
	check(not pc.is_empty(), "a character token in the scene")
	Play.get_view().move_token(pc, Vector2(550, 750))
	var home := App.workspace
	App.set_workspace(home + "-other")           # a real switch: away and back
	await Library.wait_idle()
	check(not Play.is_running(), "the scene stopped with the workspace switch")
	check(not DirAccess.dir_exists_absolute((home + "-other").path_join("campaigns").path_join(str(sc["campaign_id"]))), "nothing of the scene was written into the other folder")
	App.set_workspace(home)
	await Library.wait_idle()
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	var moved := false
	for t in Play.tokens():
		if str(t["id"]) == pc:
			var pos: Array = t.get("pos", [0, 0])
			moved = Vector2(float(pos[0]), float(pos[1])).distance_to(Vector2(550, 750)) < 1.0
	check(moved, "the token move was saved before the switch")
	Play.stop()
	_remove_tree(home + "-other")
	check(not DirAccess.dir_exists_absolute(home + "-other"), "the test's second folder is cleaned up")


## Only the folder this test made next to its own temporary workspace.
func _remove_tree(p: String) -> void:
	if not p.ends_with("-other") or not (p.begins_with("/tmp/") or p.begins_with("/private/tmp/") or p.contains("dmc-ws")):
		return
	for d in DirAccess.get_directories_at(p):
		_remove_tree_inner(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


func _remove_tree_inner(p: String) -> void:
	for d in DirAccess.get_directories_at(p):
		_remove_tree_inner(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)
