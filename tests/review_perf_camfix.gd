extends Node
## Reviewer driver: prove the MapCamera (Camera2D internal processing) is what defeats low-processor mode.

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func drawn(sec: float = 2.0) -> int:
	var f0 := Engine.get_frames_drawn()
	await _wait(sec)
	return Engine.get_frames_drawn() - f0


func _cams(n: Node, out: Array) -> void:
	if n is Camera2D:
		out.append(n)
	for c in n.get_children(true):
		_cams(c, out)


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var v: String = a[1] if a.size() > 1 else "asset_editor"
	await Library.wait_idle()
	await _wait(1.5)
	print("CAMFIX baseline: ", await drawn())
	App.navigate(v, {})
	await _wait(3.0)
	print("CAMFIX on ", v, ": ", await drawn())
	App.navigate("dashboard", {})
	await _wait(1.0)
	print("CAMFIX left ", v, ": ", await drawn())
	var cams: Array = []
	_cams(get_tree().root, cams)
	for c: Camera2D in cams:
		print("CAMFIX camera ", get_tree().root.get_path_to(c), " internal_processing=", c.is_processing_internal(), " phys_internal=", c.is_physics_processing_internal(), " cb=", c.process_callback, " smoothing=", c.position_smoothing_enabled, " current=", c.is_current(), " interp=", c.is_physics_interpolated_and_enabled())
		c.set_process_internal(false)
	print("CAMFIX after set_process_internal(false) on %d cameras: %d" % [cams.size(), await drawn()])
	App.navigate(v, {})
	await _wait(2.0)
	print("CAMFIX back on ", v, " with fix: ", await drawn())
