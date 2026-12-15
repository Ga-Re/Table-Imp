extends Node
## Reviewer driver: for each view given as argument: frames drawn per second while on it (settled)
## and after leaving it again (dashboard). Finds views that break low-processor idling.

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func drawn(sec: float = 2.0) -> String:
	var f0 := Engine.get_frames_drawn()
	var p0 := Engine.get_process_frames()
	await _wait(sec)
	return "%d drawn / %d iterations in %.0fs" % [Engine.get_frames_drawn() - f0, Engine.get_process_frames() - p0, sec]


func run() -> void:
	var a := OS.get_cmdline_user_args()
	await Library.wait_idle()
	await _wait(1.5)
	print("TAINT baseline dashboard: ", await drawn())
	for i in range(1, a.size()):
		var v: String = a[i]
		App.navigate(v, {"new": true} if v.ends_with("_editor") and OS.get_environment("RV_NEW") == "1" else {})
		await _wait(3.0)
		print("TAINT on %-13s: %s keys=%s" % [v, await drawn(), str(App._continuous.keys())])
		App.navigate("dashboard", {})
		await _wait(1.5)
		print("TAINT left %-11s: %s keys=%s nodes=%d" % [v, await drawn(), str(App._continuous.keys()), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
