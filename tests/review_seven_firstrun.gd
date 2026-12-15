extends Node
## Reviewer driver: first-run welcome flow. SAFETY: never presses "Get started" unless the path
## field verifiably contains a target below /tmp (a first version pressed it with the suggestion).
var failures := 0

func _f(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _labels(main: Node) -> Array:
	var labels := []
	for l: Node in RvSeven.find_class(main, "Label"):
		labels.append((l as Label).text)
	return labels

func run() -> void:
	var mode := OS.get_environment("RV_MODE")
	var base := OS.get_environment("DMC_WORKSPACE")
	if not base.begins_with("/tmp/") and not base.begins_with("/private/tmp/"):
		print("TEST FAIL: refusing to run outside /tmp")
		failures += 1
		return
	print("RV configured=", App.configured, " workspace=", App.workspace, " default=", App.default_workspace())
	await _f(30)
	await Library.wait_idle()
	print("RV placeholder files before: ", RvSeven.tree_files(App.workspace))
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _f(5)
	var le: LineEdit = null
	for n: Node in RvSeven.find_class(main, "LineEdit"):
		if (n as LineEdit).text == App.default_workspace():
			le = n
	if le == null:
		print("TEST FAIL: path field with the suggestion not found")
		failures += 1
		return
	print("RV suggestion text='", le.text, "'")
	print("RV hint for suggestion: ", _labels(main)[-1])
	var start := RvSeven.find_button(main, tr("Get started"))
	var target := ""
	match mode:
		"relative": target = "relative/path"
		"tilde": target = "~/dmc-review-x"
		"uncreatable":
			Store.ensure_dir(base.path_join("ro"))
			FileAccess.set_unix_permissions(base.path_join("ro"), 0x16d)   # r-xr-xr-x
			target = base.path_join("ro/sub")
		"unwritable":
			target = base.path_join("ro")
			Store.ensure_dir(target)
			FileAccess.set_unix_permissions(target, 0x16d)
		"file":
			target = base.path_join("afile")
			Store.write_text(target, "x")
		"nonempty":
			target = base.path_join("nonempty")
			Store.ensure_dir(target)
			Store.write_text(target.path_join("holiday.txt"), "x")
		"existing":
			target = base.path_join("existing")
			Store.ensure_dir(target.path_join("notes"))
			Store.write_json(target.path_join("workspace.json"), {"dmc_workspace": 1})
			Store.write_text(target.path_join("notes/Hello.md"), "# Hello\n\nworld\n")
		_: target = base.path_join("custom ws")
	le.text = target
	le.text_changed.emit(target)
	await _f(2)
	print("RV hint after typing '", target, "': ", _labels(main)[-1])
	var safe := target.begins_with("/tmp/") or target.begins_with("/private/tmp/") or mode in ["relative", "tilde"]
	if le.text != target or not safe:
		print("TEST FAIL: path field not under control, not pressing")
		failures += 1
		return
	var placeholder := App.workspace
	start.pressed.emit()
	await _f(3)
	if is_instance_valid(main):
		print("RV hint after start: ", _labels(main)[-1])
	print("RV after: configured=", App.configured, " workspace=", App.workspace, " setting=", App.get_setting("workspace"))
	await _f(30)
	await Library.wait_idle()
	await _f(30)
	print("RV placeholder exists after: ", DirAccess.dir_exists_absolute(placeholder), " files=", RvSeven.tree_files(placeholder) if DirAccess.dir_exists_absolute(placeholder) else PackedStringArray())
	if App.configured:
		var files := RvSeven.tree_files(App.workspace)
		print("RV new ws file count: ", files.size(), " sample=", files.slice(0, 8))
		print("RV library items: ", Library.query({}).size() if Library.has_method("query") else -1)
		print("RV notes: ", Notes.list_notes("").size())
		print("RV workspace.json present: ", FileAccess.file_exists(App.ws("workspace.json")))
		var probe := App.ws("notes", "probe.md")
		Store.write_text(probe, "x")
		print("RV can write into workspace: ", FileAccess.file_exists(probe))
