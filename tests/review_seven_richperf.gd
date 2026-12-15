extends "res://tests/review_seven_rich.gd"
## Windowed (tools/shot.sh): 5,000-line note, ms per keystroke, frames drawn while idle with focus.
func run() -> void:
	var main: Node = null
	for c in get_tree().root.get_children():
		if c.scene_file_path == "res://app/main.tscn":
			main = c
	App.navigate("notes")
	await _f(10)
	view = RvSeven.find_script(main, "notes_view.gd")[0]
	md = view.get("_md")
	rich = md.get_rich_editor()
	var lines := PackedStringArray()
	for i in 5000:
		if i % 50 == 0:
			lines.append("## Section %d\n" % i)
		elif i % 7 == 0:
			lines.append("- item %d with **bold** and *italic* text" % i)
		else:
			lines.append("Line %d: the quick brown fox jumps over the lazy dog, again and again and again.\n" % i)
	var body := "\n".join(lines)
	var n := Notes.create_note("", "Big", {"body": body})
	await _f(5)
	var t0 := Time.get_ticks_msec()
	view.call("_select", str(n["id"]))
	await _f(2)
	note("PERF open big note: %d ms, blocks=%d" % [Time.get_ticks_msec() - t0, rich.document.blocks.size()])
	md.focus_editor()
	await _wait(2.0)
	# typing at the start, middle, end
	for where in ["start", "middle", "end"]:
		var bi := 0 if where == "start" else (rich.document.blocks.size() / 2 if where == "middle" else rich.document.blocks.size() - 1)
		rich.document.set_caret(Vector2i(bi, 0), false)
		rich.scroll_to_caret()
		await _f(3)
		var worst := 0.0
		var total := 0.0
		var worst_frame := 0.0
		for i in 30:
			var a := Time.get_ticks_usec()
			key(0, 97 + i % 26)
			var b := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			var c := Time.get_ticks_usec()
			worst = maxf(worst, (b - a) / 1000.0)
			worst_frame = maxf(worst_frame, (c - a) / 1000.0)
			total += (b - a) / 1000.0
		note("PERF typing at %s: avg %.2f ms/key (handler), worst %.2f ms, worst key->frame drawn %.1f ms" % [where, total / 30.0, worst, worst_frame])
		# during the autosave
		var a2 := Time.get_ticks_usec()
		md.flush()
		note("PERF flush/save at %s: %.1f ms" % [where, (Time.get_ticks_usec() - a2) / 1000.0])
		await _f(3)
	# Enter + backspace (block count changes)
	var a3 := Time.get_ticks_usec()
	key(KEY_ENTER)
	var b3 := Time.get_ticks_usec()
	key(KEY_BACKSPACE)
	note("PERF enter %.2f ms, backspace %.2f ms" % [(b3 - a3) / 1000.0, (Time.get_ticks_usec() - b3) / 1000.0])
	md.flush()
	await _wait(1.5)
	# idle redraws with focus
	OS.low_processor_usage_mode = true
	await _wait(1.0)
	var f0 := Engine.get_frames_drawn()
	var p0 := Engine.get_process_frames()
	await _wait(4.0)
	note("IDLE with focus: frames drawn in 4 s = %d (process frames %d) processing=%s" % [Engine.get_frames_drawn() - f0, Engine.get_process_frames() - p0, str(rich.is_processing())])
	rich.release_focus()
	await _wait(1.0)
	f0 = Engine.get_frames_drawn()
	await _wait(4.0)
	note("IDLE without focus: frames drawn in 4 s = %d" % (Engine.get_frames_drawn() - f0))
	OS.low_processor_usage_mode = false
	# switch to markdown view with the big doc
	var a4 := Time.get_ticks_msec()
	md.set_view("markdown")
	await _f(2)
	var b4 := Time.get_ticks_msec()
	md.set_view("rich")
	await _f(2)
	note("PERF switch to markdown %d ms, back to rich %d ms" % [b4 - a4, Time.get_ticks_msec() - b4])
	check(md.text.length() > body.length(), "text survived")
