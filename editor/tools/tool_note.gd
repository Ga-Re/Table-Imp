extends EdTool
## Notiz-Pin (K): GM-only map notes (title, text, icon, optional link to a note in "Notizen").
## Click places a pin and selects it; click on a pin selects / moves it.

var template: Dictionary = {}
var _moving := false
var _form: EdForm
var _head: Label
var _extra: HFlowContainer
var _extra_fold: Collapsible


func _init_tool() -> void:
	template = Model.map_note("")
	template.erase("id")
	template.erase("pos")


func hint() -> String:
	return I18n.t("Click to place a note pin (visible to the GM only) · click a pin to select / move it · double click: inspector · Del deletes")


## Place a pin (public for tests). Returns its id.
func place_at(p: Vector2) -> String:
	var n := Model.map_note(str(template.get("title", "")))
	for k: String in template:
		n[k] = template[k]
	if str(n["title"]).strip_edges().is_empty():
		n["title"] = EdOps.next_name(ed.arr("note"), I18n.t("Note"), "title")
	n["pos"] = Store.arr(p)
	ed.add_items(I18n.t("Place note pin"), [{"kind": "note", "item": n}])
	return str(n["id"])


## What was dragged onto the map as a pin: a page of the wiki is linked, the result of a generator is written down.
## {} = nothing for a pin.
static func content_of(data: Variant) -> Dictionary:
	var page := Notes.get_note(DragData.wiki_id(data))
	if not page.is_empty():
		return {"title": str(page.get("title", "")), "note_id": str(page["id"])}
	match DragData.type_of(data):
		"dmc_gen":
			return {"title": str(data["result"].get("title", "")), "text": GenEngine.to_markdown(data["result"], false)}
		"dmc_handout":
			var h: Dictionary = data["handout"]
			return {"title": str(h.get("title", "")), "note_id": str(h.get("note_id", "")), "text": str(h.get("caption", ""))}
	return {}


func place_content(p: Vector2, content: Dictionary) -> void:
	var n := Model.map_note(str(content["title"]))
	n.merge(content, true)
	n["icon"] = str(template.get("icon", n["icon"]))
	n["pos"] = Store.arr(p)
	ed.set_tool("note")
	ed.add_items(I18n.t("Place note pin"), [{"kind": "note", "item": n}])


func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["note"])
	if not hit.is_empty():
		ed.select([hit])
		if mod(m, "double"):
			ed.focus_inspector()
			return
		_moving = ed.begin_move(p)
		return
	var keep := template.duplicate(true)
	# a new pin starts empty: title / text are per pin, only the icon carries over
	template["title"] = ""
	template["text"] = ""
	template["note_id"] = ""
	place_at(ed.snap(p, m))
	template = keep
	template["title"] = ""
	template["text"] = ""
	template["note_id"] = ""


func on_move(p: Vector2, m: Dictionary) -> void:
	if _moving:
		ed.update_move(p, m)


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


func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		var cur := ed.single("note")
		_head.text = (I18n.t("Selected pin") if not cur.is_empty() else I18n.t("New pin")).to_upper()
		_extra_fold.expanded = not cur.is_empty()


## Create a note in the notes module from the pin and link it.
func create_linked_note(pin_id: String) -> void:
	var pin := ed.find("note", pin_id)
	if pin.is_empty():
		return
	var n := Notes.create_note("", str(pin.get("title", I18n.t("Map note"))), {"type": "location", "body": str(pin.get("text", ""))})
	if n.is_empty():
		App.toast(I18n.t("The note could not be created."), "error")
		return
	ed.edit(I18n.t("Link note"), [{"kind": "note", "id": pin_id}], func(d: Dictionary) -> void: d["note_id"] = str(n.get("id", "")))
	ed.rebuild_options.call_deferred()
	App.toast(I18n.t("Note “%s” created and linked.") % str(n.get("title", "")), "success")


func open_linked_note(pin_id: String) -> void:
	var nid := str(ed.find("note", pin_id).get("note_id", ""))
	if nid.is_empty() or not Notes.has_note(nid):
		App.toast(I18n.t("No note is linked to this pin."))
		return
	App.navigate("notes", {"note_id": nid})


func build_options(box: VBoxContainer) -> void:
	_form = bound_form("note", template, I18n.t("Change note"))
	_head = _form.title(I18n.t("New pin"))
	EdForms.note(_form)
	box.add_child(_form)
	_extra = UI.flow([
		UI.button(I18n.t("Open linked note"), "notebook-pen", func() -> void: open_linked_note(str(ed.single("note").get("id", "")))),
		UI.button(I18n.t("Create as note"), "file-plus", func() -> void: create_linked_note(str(ed.single("note").get("id", ""))), "", I18n.t("Creates a note in “Notes” from the title and text and links it")),
		UI.button(I18n.t("Delete"), "trash-2", func() -> void: ed.delete_selection()),
	], 6)
	_extra_fold = UI.collapsible(_extra, not ed.single("note").is_empty())
	box.add_child(_extra_fold)
	opt_note(box, I18n.t("Note pins are only visible in the GM view – never on the player display."))
	_refresh()
