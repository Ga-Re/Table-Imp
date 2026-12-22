extends SheetWidget
## The character's notes (design 4.4 "notes"): Markdown editor with the term links of the rules for the place "sheet"
## (MarkdownEditor.term_place), as before. Table state (flat key `notes`); previews show it read-only.

const H := preload("res://sheets/stats/stat_kit.gd")

var editor: MarkdownEditor


func _build() -> void:
	editor = MarkdownEditor.new()
	editor.name = "Notes"
	editor.term_place = "sheet"
	editor.custom_minimum_size.y = UI.s(240 if place != "play" else 160)
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var text := str(session.doc.get("notes", ""))
	editor.text = text
	editor.set_mode("edit" if text.is_empty() and editable() else "split")
	if not editable():
		editor.set_editable(false)
	editor.text_changed.connect(func(t: String) -> void:
		if session != null and not session.is_closed() and t != str(session.doc.get("notes", "")):
			H.report(session.set_value("notes", t)))
	add_child(editor)


func wants(_keys: Array) -> bool:
	return true


func refresh() -> void:
	if session == null or editor == null:
		return
	var t := str(session.doc.get("notes", ""))
	if editor.text != t:
		editor.text = t


func _exit_tree() -> void:
	if editor != null and is_instance_valid(editor):
		editor.flush()
