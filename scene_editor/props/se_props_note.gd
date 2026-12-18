class_name SePropsNote
extends SePropsBase
## A note pin of the scene selected: title, icon, text, linked note (EdForms.note) + open / create the linked note.
## Only the GM sees note pins.


func build() -> void:
	var f := form()
	add_child(f)
	EdForms.note(f)
	var note_tool := ed.get_tool("note")
	var nid := id
	actions(self, [
		UI.button(I18n.t("Open linked note"), "notebook-pen", func() -> void: note_tool.call("open_linked_note", nid)),
		UI.button(I18n.t("Create as note"), "file-plus", func() -> void: note_tool.call("create_linked_note", nid)),
		remove_button(),
	])
