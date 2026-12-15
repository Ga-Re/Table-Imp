extends Node
## Screenshot driver for wave 12 N10 (real tables in the rich editor) inside the notes view.
##   TB_LANG=en|de TB_SIZE=max|min tools/shot.sh notes /tmp/dmc-shots-w12-table/last.png 3 '{}' res://tests/table_shot.gd
## Shots: /tmp/dmc-shots-w12-table/<lang>_<size>_<n>_<name>.png (TB_OUT=<dir> to change the folder)

var OUT := "/tmp/dmc-shots-w12-table/"
var tag := ""

const BODY := """Notes for the night at the ferry.

| Creature | Count | Notes | HP |
| :-- | :-: | --- | --: |
| **Fog bandit** | 4 | *hides* in the reeds, see [[Bandit camp]] | 11 |
| Ferryman `NPC` | 1 | ~~asleep~~ awake<br>knows the password | 9 |
| Giant eel | 1 | pipe \\| in the text | 22 |

After the table.

| a | b | c | d | e | f | g | h | i |
|---|---|---|---|---|---|---|---|---|
| a longer cell that has to wrap | 2 | 3 | 4 | 5 | 6 | 7 | 8 | averyveryverylongwordwithoutanyspace |

| Path | Use |
| --- | --- |
| `C:\\` | drive |
| `\\\\srv\\share` | network share |
## Heading right after
- list item right after
"""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String, wait: int = 12) -> void:
	await _frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("TB shot ", name, " ", img.get_size())


func _find_rich(n: Node) -> RichEditor:
	if n is RichEditor and (n as Control).is_visible_in_tree():
		return n
	for c in n.get_children():
		var r := _find_rich(c)
		if r != null:
			return r
	return null


func _cell(ed: RichEditor, bi: int, c: int, r: int, off: int) -> Vector2i:
	return Vector2i(bi, ed.document.table_cell_range(bi, c, r).x + off)


func run() -> void:
	if not OS.get_environment("TB_OUT").is_empty():
		OUT = OS.get_environment("TB_OUT").trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(OUT)
	var lang := OS.get_environment("TB_LANG") if not OS.get_environment("TB_LANG").is_empty() else "en"
	var size := OS.get_environment("TB_SIZE") if not OS.get_environment("TB_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(8)
	OS.low_processor_usage_mode = false
	get_tree().root.gui_embed_subwindows = true
	var c: Dictionary = Campaigns.create_campaign("Ashford")
	var n: Dictionary = Notes.create_note(c["id"], "Ferry encounter", {})
	n["body"] = BODY
	Notes.save_note(n)
	App.navigate("notes", {"note_id": n["id"]})
	await _frames(30)
	var ed := _find_rich(get_tree().root)
	if ed == null:
		print("TEST FAIL: no rich editor")
		return
	ed.grab_focus()
	# 1: caret inside a formatted cell ("Fog ba|ndit", bold), the active cell outlined
	ed.document.set_caret(_cell(ed, 1, 0, 1, 6))
	await _shot("1_grid_caret", 20)
	# 2: typing formatted text in a cell (autoformat) + a cell rectangle selected elsewhere
	ed.document.set_caret(_cell(ed, 1, 2, 2, ed.document.table_cell_range(1, 2, 2).y - ed.document.table_cell_range(1, 2, 2).x))
	for ch in " *quick*":
		var e := InputEventKey.new()
		e.pressed = true
		e.unicode = ch.unicode_at(0)
		ed.call("_gui_input", e)
	await _shot("2_typed_italic")
	ed.document.select(_cell(ed, 1, 1, 1, 0), Vector2i(1, ed.document.table_cell_range(1, 2, 3).y))
	await _shot("3_cell_selection")
	# 4: the context menu of a cell (embedded so the shot sees it)
	ed.document.set_caret(_cell(ed, 1, 1, 2, 0))
	var m := ed.build_table_menu(_cell(ed, 1, 1, 2, 0))
	get_tree().root.add_child(m)
	var r: Rect2 = ed.call("_caret_rect", ed.document.caret)
	m.position = Vector2i(ed.get_global_rect().position + r.position + Vector2(UI.s(20), UI.s(10)))
	m.popup()
	await _shot("4_context_menu")
	m.queue_free()
	await _frames(2)
	# 5: the wide table (wraps, long word breaks)
	ed.document.set_caret(_cell(ed, 3, 8, 1, 3))
	ed.scroll_to_caret()
	await _shot("5_wide_table")
	# 8 (table-fix): a code span ending in a backslash keeps its row; the heading / list right after the table stay
	# outside it, also after typing in a cell
	ed.document.set_caret(_cell(ed, 4, 1, 1, 5))
	ed.document.insert_text(" C")
	ed.scroll_to_caret()
	print("TB md after fix edit:\n", ed.document.get_markdown().substr(ed.document.get_markdown().find("| Path")))
	await _shot("8_review_fixes")
	# 6: Edit as Markdown
	ed.document.table_to_markdown(1)
	ed.document.set_caret(Vector2i(1, 10))
	ed.scroll_to_caret()
	await _shot("6_edit_markdown")
	ed.document.set_caret(Vector2i(0, 0))
	await _frames(3)
	# 7: a new table from the toolbar (first header cell selected)
	ed.document.set_caret(Vector2i(2, ed.document.blocks[2].length()))
	ed.apply("table")
	await _shot("7_new_table")
	get_tree().root.gui_embed_subwindows = false
	print("TB driver done")
