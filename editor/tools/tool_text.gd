extends EdTool
## Text (J): labels on the map — place names, room numbers, titles. The size is measured in grid
## cells, so text scales with the map; serif / sans / mono fonts, colour, outline, rotation and
## alignment. Click places a label and puts the cursor into the text field; clicking an existing
## label selects it (drag moves it). Labels can be visible to the GM only.

var template: Dictionary = {}
var _form: EdForm
var _text: TextEdit
var _head: Label
var _moving := false
var _cur := Vector2.ZERO


func _init_tool() -> void:
	template = Model.text_label()
	for k in ["id", "pos", "text", "group"]:
		template.erase(k)


func hint() -> String:
	if not ed.single("label").is_empty():
		return I18n.t("Type in the text field on the right · drag the label to move it · click elsewhere for a new label")
	return I18n.t("Click to place a text label · click an existing label to edit it · ⇧ without snapping")


## Add a label at a map position. Returns its id.
func add_label(p: Vector2, text: String) -> String:
	var d := Model.text_label(text)
	for k: String in template:
		d[k] = template[k]
	ed.fix_layer(d, "label")
	d["pos"] = Store.arr(p)
	ed.add_items(I18n.t("Place text"), [{"kind": "label", "item": d}])
	return str(d["id"])


func place_at(p: Vector2) -> String:
	return add_label(p, I18n.t("Text"))


func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["label"])
	if not hit.is_empty():
		ed.select([hit])
		if mod(m, "double"):
			_focus_text()
		else:
			_moving = ed.begin_move(p)
		return
	if not ed.sel.is_empty():
		ed.clear_selection()
	add_label(ed.snap(p, m), I18n.t("Text"))
	_focus_text.call_deferred()


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m)
	if _moving:
		ed.update_move(p, m)
	else:
		redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	return false


func _focus_text() -> void:
	if _text != null and is_instance_valid(_text) and _text.is_inside_tree() and not App.is_headless():
		ed.show_dock_tab("tool")
		_text.grab_focus()
		_text.select_all()


func draw(ci: MapDrawNode) -> void:
	if ed.single("label").is_empty() and not _moving:
		draw_handle(ci, _cur, Color(AppTheme.ACCENT, 0.9), 3.0)


func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	var it := ed.single("label")
	if _head != null and is_instance_valid(_head):
		_head.text = (I18n.t("Settings for new items") if it.is_empty() else I18n.t("Selected: %s") % EdOps.kind_label("label")).to_upper()
	if _text != null and is_instance_valid(_text):
		_text.editable = not it.is_empty()
		_text.placeholder_text = I18n.t("Text on the map") if not it.is_empty() else I18n.t("Click on the map to place a label")
		var t := str(it.get("text", ""))
		if not _text.has_focus() and _text.text != t:
			_text.text = t
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func build_options(box: VBoxContainer) -> void:
	_head = UI.label("", "Small")
	box.add_child(_head)
	_text = UI.text_edit("", "", 72.0, func(t: String) -> void:
		var it := ed.single("label")
		if not it.is_empty() and str(it.get("text", "")) != t:
			ed.edit(I18n.t("Edit text"), [{"kind": "label", "id": str(it["id"])}], func(d: Dictionary) -> void: d["text"] = t, "label:text"))
	_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(_text)
	_form = bound_form("label", template, I18n.t("Change %s") % EdOps.kind_inline("label"))
	EdForms.label(_form, ed.layer_items(["label"]), false, false)
	box.add_child(_form)
	box.add_child(UI.flow([
		UI.button(I18n.t("Duplicate"), "copy", ed.duplicate_selection, "", "⌘D"),
		UI.button(I18n.t("Delete"), "trash-2", ed.delete_selection, "", "⌫"),
	], 6))
	opt_note(box, I18n.t("The size is measured in grid cells. For quick GM scribbles there is also the text mode of the draw tool."))
	_refresh()
