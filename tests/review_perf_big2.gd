extends Node
## Reviewer driver (performance lens), big workspace (DMC_WORKSPACE = seeded 20k items / 300 notes):
## map editor asset dock + AssetPicker with 20k items, typing latency in a 40 KB note. Windowed.

var _max_gap := 0
var _last := 0

func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_max_gap = maxi(_max_gap, now - _last)
	_last = now


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func step(label: String, c: Callable, sec: float = 2.0) -> void:
	await get_tree().process_frame
	_max_gap = 0
	_last = Time.get_ticks_usec()
	var t0 := Time.get_ticks_usec()
	c.call()
	var call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	await _wait(sec)
	print("BIG2 %-52s call=%8.1f ms  longest_stall=%8.1f ms  static=%.0f MB nodes=%d" % [label, call_ms, _max_gap / 1000.0, OS.get_static_memory_usage() / 1048576.0, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])


func _find_script(n: Node, file: String) -> Node:
	if n.get_script() != null and str((n.get_script() as Script).resource_path).get_file() == file and n is Control and (n as Control).is_visible_in_tree():
		return n
	for c in n.get_children(true):
		var r := _find_script(c, file)
		if r != null:
			return r
	return null


func key(code: int, uni: int) -> void:
	for pressed: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.unicode = uni if pressed else 0
		e.pressed = pressed
		Input.parse_input_event(e)


func run() -> void:
	await Library.wait_idle()
	print("BIG2 items=", Library.item_count(), " notes=", Notes.list_notes().size())
	App.set_continuous("review_big2", true)
	await step("navigate map_editor new (first)", func() -> void: App.navigate("map_editor", {"new": true}), 3.0)
	var ed: Node = get_tree().root.get_node("Main").get("_views")["map_editor"]
	var doc := Model.map("Big2", 3000, 2000)
	var id := str(Library.create_item("map", "Big2", {"doc": doc})["id"])
	await step("open_map (empty map, 20k library)", func() -> void: ed.call("open_map", id), 3.0)
	await step("show Assets dock tab", func() -> void: ed.call("show_dock_tab", "Assets") if ed.has_method("show_dock_tab") else null, 2.0)
	var assets: AssetBrowser = ed.get("_assets")
	if assets != null:
		print("BIG2 editor asset dock rows=", assets.list.item_count, " visible=", assets.is_visible_in_tree())
		await step("asset dock search 'torch'", func() -> void: assets.set_text("torch"), 1.5)
		await step("asset dock clear search", func() -> void: assets.set_text(""), 1.5)
		await step("asset dock filter -> all images", func() -> void: assets.filter = {"kind": "image"}, 2.0)
		print("BIG2 editor asset dock rows=", assets.list.item_count)
	await step("set_tool object", func() -> void: ed.call("set_tool", "object"), 1.5)
	await step("set_tool scatter", func() -> void: ed.call("set_tool", "scatter"), 1.5)
	await step("set_tool terrain", func() -> void: ed.call("set_tool", "terrain"), 1.5)
	await step("AssetPicker.pick(kind image) open", func() -> void: AssetPicker.pick(ed, {"kind": "image"}, func(_it: Dictionary) -> void: pass), 3.0)
	for c in get_tree().root.get_children():
		if c is ConfirmationDialog:
			(c as ConfirmationDialog).hide(); c.queue_free()
	await step("Library.create_item (1 map) + autosave window", func() -> void: Library.create_item("map", "x", {"doc": Model.map("x")}), 4.0)
	# ---- notes typing
	var body := ""
	for i in 400:
		body += "## Heading %d\n\nSome **bold** text with a [link](https://example.org) and `code`, plus a longer sentence to fill the paragraph number %d.\n\n- item one\n- item two\n\n" % [i, i]
	var note := Notes.create_note("", "Typing note", {"body": body})
	print("BIG2 note body bytes=", body.length())
	await step("navigate notes + open 60 KB note", func() -> void: App.navigate("notes", {"note_id": str(note["id"])}), 3.0)
	var re := _find_script(get_tree().root, "rich_editor.gd")
	print("BIG2 rich editor found=", re != null)
	if re != null:
		(re as Control).grab_focus()
		await _wait(0.5)
		var worst := 0.0
		var sum := 0.0
		for i in 30:
			await get_tree().process_frame
			var t0 := Time.get_ticks_usec()
			key(KEY_A + (i % 26), 97 + (i % 26))
			await get_tree().process_frame
			await get_tree().process_frame
			var t := (Time.get_ticks_usec() - t0) / 1000.0
			worst = maxf(worst, t)
			sum += t
		print("BIG2 typing 30 chars in rich mode: avg %.1f ms / key (2 frames incl.), worst %.1f ms" % [sum / 30.0, worst])
		await step("idle 3 s after typing (debounced save + index)", func() -> void: pass, 3.0)
		var saved: Dictionary = Notes.get_note(str(note["id"]))
		print("BIG2 note saved with typed text: ", str(saved.get("body", "")).length() != body.length())
	App.set_continuous("review_big2", false)
