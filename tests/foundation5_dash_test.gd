extends Node
## Wave 5: the dashboard's "Play" resumes the active scene of the running session (finding 2).
var failures := 0


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	var dash: GDScript = load("res://app/views/dashboard_view.gd")
	var c := Campaigns.create_campaign("Resume")
	var s := Campaigns.create_session(str(c["id"]))
	var a := Campaigns.create_scene(str(c["id"]), str(s["id"]), "A")
	var b := Campaigns.create_scene(str(c["id"]), str(s["id"]), "B")
	var cc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "C")
	var scenes := Campaigns.list_scenes(str(c["id"]), str(s["id"]))
	# nothing played yet -> first scene
	_check(str(dash.call("resume_scene", s, scenes).get("id", "")) == str(a["id"]), "fresh session starts with A")
	# A done, B active (stopped) -> B, not A
	a["status"] = "done"
	Campaigns.save_scene(a)
	b["status"] = "active"
	Campaigns.save_scene(b)
	s["status"] = "running"
	Campaigns.save_session(s)
	scenes = Campaigns.list_scenes(str(c["id"]), str(s["id"]))
	_check(str(dash.call("resume_scene", s, scenes).get("id", "")) == str(b["id"]), "active scene B resumed")
	# no active scene, A done -> first unplayed (B)
	b["status"] = "planned"
	Campaigns.save_scene(b)
	scenes = Campaigns.list_scenes(str(c["id"]), str(s["id"]))
	_check(str(dash.call("resume_scene", s, scenes).get("id", "")) == str(b["id"]), "first unplayed scene")
	# all done -> last scene
	for sc in scenes:
		sc["status"] = "done"
		Campaigns.save_scene(sc)
	scenes = Campaigns.list_scenes(str(c["id"]), str(s["id"]))
	_check(str(dash.call("resume_scene", s, scenes).get("id", "")) == str(cc["id"]), "all done -> last scene")
	_check((dash.call("resume_scene", s, []) as Dictionary).is_empty(), "no scenes -> {}")
