extends Node
## Reviewer (seven): drive the rich-text editor inside the notes view with synthetic key events.
var failures := 0
var view: Node
var md: MarkdownEditor
var rich: RichEditor

func _f(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout

func key(code: int, uni: int = 0, cmd := false, shift := false, alt := false) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.unicode = uni
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	e.alt_pressed = alt
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)

func type(s: String) -> void:
	for i in s.length():
		var c := s.unicode_at(i)
		if c == 10:
			key(KEY_ENTER)
		else:
			key(0, c)

func note(m: String) -> void:
	print("RV: " + m)

func check(ok: bool, m: String) -> void:
	note(("ok   " if ok else "FAIL ") + m)

func disk(n: Dictionary) -> String:
	return FileAccess.get_file_as_string(str(Notes.get_note(str(n["id"]))["path"]))

func run() -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _f(5)
	App.navigate("notes")
	await _f(10)
	view = RvSeven.find_script(main, "notes_view.gd")[0]
	md = view.get("_md")
	rich = md.get_rich_editor()
	check(md.get_view() == "rich", "default view is rich: " + md.get_view())

	# ---- T1 typing across autosave cycles
	var n := Notes.create_note("", "Typing", {"body": ""})
	await _f(5)
	view.call("_select", str(n["id"]))
	await _f(5)
	md.focus_editor()
	await _f(2)
	check(rich.has_focus(), "rich editor has focus")
	type("Hello")
	key(0, 32)
	await _wait(1.2)    # debounce 0.4 + save + refresh
	type("world")
	await _wait(1.2)
	type(", again ")
	await _wait(1.2)
	type("x")
	await _wait(1.0)
	check(md.text.strip_edges() == "Hello world, again x", "typing across autosaves: '%s'" % md.text)
	note("T1 caret=%s disk=%s" % [str(rich.document.caret), disk(n).c_escape()])
	check(rich.has_focus(), "focus kept after autosaves")

	# ---- T2 formatting: shortcuts + toolbar + lists + tasks + undo/redo
	key(KEY_ENTER)
	type("# Title\n")
	type("- one\ntwo\n\n")
	type("[] task\n\n")
	type("1. first\nsecond\n\n")
	type("bold")
	key(KEY_LEFT, 0, false, true, true)   # select word
	key(KEY_B, 0, true)
	key(KEY_RIGHT)
	key(KEY_B, 0, true)
	type(" plain ")
	key(KEY_I, 0, true)
	type("it")
	key(KEY_I, 0, true)
	type(" **auto** and ~~gone~~ `c` [[Typing]] ")
	key(KEY_ENTER)
	type("> quote\n\n")
	await _wait(1.0)
	note("T2 markdown:\n" + md.text)
	var before_undo := md.text
	for i in 5:
		key(KEY_Z, 0, true)
	var undone := md.text
	for i in 5:
		key(KEY_Z, 0, true, true)
	check(md.text == before_undo and undone != before_undo, "undo x5 / redo x5 restores text")
	# toolbar
	var fb: Dictionary = md.get("_format_buttons")
	type("heading via toolbar")
	(fb["h2"] as Button).pressed.emit()
	key(KEY_ENTER)
	type("linked")
	key(KEY_LEFT, 0, false, true, true)
	(fb["bold"] as Button).pressed.emit()
	key(KEY_RIGHT)
	key(KEY_ENTER)
	(fb["table"] as Button).pressed.emit()
	await _f(3)
	note("T2b markdown after toolbar:\n" + md.text)
	# emoji + umlauts
	key(KEY_DOWN, 0, true)
	key(KEY_ENTER, 0, true)
	type("Bär é 🐉 ß")
	check(md.text.contains("Bär é 🐉 ß"), "umlaut/accent/emoji typed")
	# paste
	DisplayServer.clipboard_set("pasted **bold**\n\n- item A\n- item B\n")
	key(KEY_ENTER)
	key(KEY_V, 0, true)
	await _f(2)
	note("T2c clipboard readback: '%s'" % DisplayServer.clipboard_get().c_escape())
	# ---- T3 switch views mid edit (dirty)
	type("ZZ")
	var before := md.text
	(md.get("_view_buttons")["markdown"] as Button).pressed.emit()
	await _f(3)
	check(md.get_view() == "markdown" and md.text == before, "switch to markdown keeps text")
	check((md.get("_edit") as CodeEdit).has_focus(), "focus moves to source editor")
	type("MD")
	(md.get("_view_buttons")["rich"] as Button).pressed.emit()
	await _f(3)
	check(md.get_view() == "rich" and md.text.contains("MD"), "switch back keeps text typed in markdown view")
	note("T3 caret after switch back=%s blocks=%d" % [str(rich.document.caret), rich.document.blocks.size()])
	await _wait(1.0)
	var d := disk(n)
	check(d.contains("ZZ") and d.contains("MD"), "disk has both edits")
	note("T3 disk:\n" + d)

	# ---- T4 external edit -> reload
	var path := str(Notes.get_note(str(n["id"]))["path"])
	var raw := FileAccess.get_file_as_string(path)
	await _wait(1.1)
	Store.write_text(path, raw + "\nEXTERNAL LINE\n")
	Notes.rescan() if Notes.has_method("rescan") else null
	get_tree().root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _wait(2.5)
	check(md.text.contains("EXTERNAL LINE"), "external edit reloaded into the editor")

	# ---- T5 data safety: complex doc, edit elsewhere
	var complex := "---\nfoo: bar\n---\n\n# Head\n\nPara with <span style=\"x\">html</span> and footnote[^1] and ![img](a.png) inline.\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n<div align=\"center\">\n  <b>raw</b>\n</div>\n\n[^1]: The note.\n\n[ref]: https://example.org  \"T\"\n\n* star item\n* second\n\n    indented code\n\nSetext\n======\n\nLast paragraph.\n"
	var n2 := Notes.create_note("", "Complex", {"body": complex})
	await _f(5)
	view.call("_select", str(n2["id"]))
	await _f(5)
	md.focus_editor()
	check(md.text == complex, "complex doc loads byte-identical")
	key(KEY_DOWN, 0, true)
	type(" EDIT")
	await _wait(1.0)
	var out := md.text
	var expect := complex.replace("Last paragraph.", "Last paragraph. EDIT")
	check(out == expect, "edit at the end keeps all other blocks byte-identical")
	if out != expect:
		note("T5 got:\n" + out.c_escape() + "\nexpected:\n" + expect.c_escape())
	# edit inside the first paragraph (contains inline html, footnote, image)
	view.call("_select", str(n["id"]))
	await _f(3)
	view.call("_select", str(n2["id"]))
	await _f(3)
	md.focus_editor()
	for i in rich.document.blocks.size():
		if rich.document.blocks[i].text.begins_with("Para with"):
			rich.document.set_caret(Vector2i(i, 0), false)
	type("X")
	await _wait(1.0)
	var expect2 := expect.replace("Para with", "XPara with")
	check(md.text == expect2, "edit in a paragraph with inline html/footnote/image keeps them")
	if md.text != expect2:
		note("T5b got:\n" + md.text.c_escape())
	note("T5 disk body tail: " + disk(n2).right(200).c_escape())
