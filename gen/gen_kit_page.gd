class_name GenKitPage
extends VBoxContainer
## The tab of an own generator: the page that rolls it, or its editor (GenKitPanel) in the same place.

signal switched                              # between rolling and editing
signal open_generator(id: String)            # a copy was made
signal open_list(id: String)

var gen := ""
var page: GenPage
var panel: GenKitPanel


func setup(p_page: GenPage) -> void:
	page = p_page
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(page)
	var d := GenKit.get_def(gen)
	if d["from"] == "own":
		var e := UI.button(I18n.t("Edit generator"), "pencil", edit, "Flat", I18n.t("Its rows, their lists and dice, what it is saved as"))
		e.name = "EditGenerator"
		page.put_below(e)
	else:
		page.put_below(UI.muted(I18n.t("From the package “%s”.") % str(d["pack"]), true))
		page.put_below(UI.button(I18n.t("Copy and change …"), "copy", copy, "Flat", I18n.t("The one of the package stays as it is and is updated with it")))


func copy() -> void:
	var c := GenKit.duplicate_def(gen)
	if not c.is_empty():
		open_generator.emit(str(c["id"]))


func editing() -> bool:
	return panel != null and panel.visible


func edit() -> void:
	if GenKit.get_def(gen).get("from", "") != "own":
		return
	if panel == null:
		panel = GenKitPanel.new()
		panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		panel.done.connect(func() -> void:
			show_page()
			page.generate())
		panel.open_list.connect(func(id: String) -> void: open_list.emit(id))
		panel.copied.connect(func(id: String) -> void: open_generator.emit(id))
		add_child(panel)
	panel.show_def(gen)
	panel.visible = true
	page.visible = false
	switched.emit()


func show_page() -> GenPage:
	if editing():
		panel.save_now()
		panel.visible = false
		page.visible = true
		switched.emit()
	return page


## Called when the tab opens.
func wake() -> void:
	page.wake()
