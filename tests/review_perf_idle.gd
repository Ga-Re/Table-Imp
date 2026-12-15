extends Node
## Reviewer driver: idle survey of every view (frames drawn / continuous keys / processing nodes / timers).

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _scan(n: Node, procs: Array, timers: Array) -> void:
	if n != self and n.get_script() != null and (n.is_processing() or n.is_physics_processing()):
		if n.has_method("_process") or n.has_method("_physics_process"):
			procs.append("%s[%s vis=%s]" % [n.name, str((n.get_script() as Script).resource_path).get_file(), str(n.is_visible_in_tree()) if n is CanvasItem else "-"])
	if n is Timer and not (n as Timer).is_stopped():
		timers.append("%s/%s wait=%.2f oneshot=%s" % [n.get_parent().name, n.name, (n as Timer).wait_time, (n as Timer).one_shot])
	for c in n.get_children(true):
		_scan(c, procs, timers)


func measure(label: String, sec: float = 3.0) -> void:
	var f0 := Engine.get_frames_drawn()
	var p0 := Engine.get_process_frames()
	await _wait(sec)
	var procs: Array = []
	var timers: Array = []
	_scan(get_tree().root, procs, timers)
	print("IDLE %-28s drawn=%4d iter=%4d lowproc=%s keys=%s nodes=%d orphans=%d procs=%s timers=%s" % [
		label, Engine.get_frames_drawn() - f0, Engine.get_process_frames() - p0, OS.low_processor_usage_mode,
		str(App._continuous.keys()), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), str(procs), str(timers)])


func run() -> void:
	await Library.wait_idle()
	await _wait(2.0)
	# control: prove frames are counted when continuous
	App.set_continuous("review_ctl", true)
	await measure("CONTROL continuous", 1.0)
	App.set_continuous("review_ctl", false)
	for v in ["dashboard", "campaigns", "play", "map_editor", "asset_editor", "library", "people", "notes", "compendium", "market", "settings", "dashboard"]:
		App.navigate(v, {})
		await _wait(1.5)
		await measure(v)
