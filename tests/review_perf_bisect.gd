extends Node
## Reviewer driver: find what keeps the renderer drawing after a view was visited.
## args (after driver path): <view_id>

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func drawn(sec: float = 1.0) -> int:
	var f0 := Engine.get_frames_drawn()
	await _wait(sec)
	return Engine.get_frames_drawn() - f0


func _dump(n: Node, depth: int) -> void:
	var info := ""
	if n is SubViewport:
		info += " SUBVP mode=%d size=%s" % [(n as SubViewport).render_target_update_mode, str((n as SubViewport).size)]
	if n is CanvasItem and (n as CanvasItem).material is ShaderMaterial:
		var sh := ((n as CanvasItem).material as ShaderMaterial).shader
		info += " SHADER time=%s vis=%s" % [str(sh != null and sh.code.contains("TIME")), str((n as CanvasItem).is_visible_in_tree())]
	if n is Window and n != get_tree().root:
		info += " WINDOW vis=%s" % str((n as Window).visible)
	if n is AnimationPlayer or n is VideoStreamPlayer or n is GPUParticles2D or n is CPUParticles2D or n is AnimatedSprite2D:
		info += " ANIM " + n.get_class()
	if n.is_processing() and n.get_script() != null and n.has_method("_process"):
		info += " PROCESS"
	if n is Timer and not (n as Timer).is_stopped():
		info += " TIMER %.2f" % (n as Timer).wait_time
	if info != "":
		print("NODE ", get_tree().root.get_path_to(n), info)
	for c in n.get_children(true):
		_dump(c, depth + 1)


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var view_id: String = a[1] if a.size() > 1 else "play"
	await Library.wait_idle()
	await _wait(1.5)
	print("BISECT baseline dashboard drawn/1s=", await drawn())
	App.navigate(view_id, {})
	await _wait(2.0)
	print("BISECT on ", view_id, " drawn/1s=", await drawn())
	App.navigate("dashboard", {})
	await _wait(1.5)
	print("BISECT back on dashboard drawn/1s=", await drawn(), " keys=", App._continuous.keys())
	_dump(get_tree().root, 0)
	var main: Node = get_tree().root.get_child(get_tree().root.get_child_count() - 2)
	var view: Node = null
	for c in get_tree().root.get_children():
		var f := c.find_child(view_id.to_pascal_case(), true, false)
		if f != null:
			view = f
	if a.size() > 2:
		view = get_tree().root.get_node_or_null(a[2])
	if view == null:
		print("BISECT view node not found")
		return
	await _bisect(view, 0)


func _bisect(node: Node, depth: int) -> void:
	# detach each child in turn; the one whose removal stops drawing is the culprit branch
	for c in node.get_children(true):
		var idx := c.get_index(true)
		var internal := idx >= node.get_child_count()  # rough
		node.remove_child(c)
		var d: int = await drawn(0.6)
		node.add_child(c, false, Node.INTERNAL_MODE_DISABLED)
		node.move_child(c, mini(idx, node.get_child_count() - 1))
		await _wait(0.3)
		if d < 5:
			print("BISECT depth=%d culprit branch: %s (%s) script=%s -> drawn %d" % [depth, c.name, c.get_class(), str(c.get_script().resource_path if c.get_script() != null else ""), d])
			await _bisect(c, depth + 1)
			return
	print("BISECT depth=%d: no single child of %s stops drawing (leaf or multiple)" % [depth, node.name])
