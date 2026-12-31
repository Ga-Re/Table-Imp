class_name SeScenePanel
extends PlayPanel
## Panel "Scene" of the scene editor: the description and the notes of the scene, to read and to write while the map is
## open. The description belongs to the scene record (undo, saved with the scene); a note is saved at once.

var ed: SceneEditorView
var _title: Label
var _desc: MarkdownEditor
var _list: VBoxContainer
var _quick: TextEdit
var _sid := ""
var _unfolded := {}
var _own := false                        # this panel is writing a note itself


func _init(p_ed: SceneEditorView) -> void:
	super()
	ed = p_ed


func setup() -> void:
	_title = UI.h3("")
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_desc = _editor(220, tr("What the players see, hear and smell, and what only you know …"))
	_desc.name = "Description"
	_desc.term_place = "scenes"
	_desc.text_changed.connect(func(t: String) -> void:
		if _sid == ed.scene.scene_id():
			ed.edit_record_quiet(tr("Change description"), func(r: Dictionary) -> void: r["description"] = t, "description"))
	_list = UI.vbox([], 4)
	_quick = UI.text_edit("", tr("Quick note about the scene …"), 64)
	var save := UI.button(tr("Save note"), "notebook-pen", _save_quick)
	save.size_flags_horizontal = Control.SIZE_SHRINK_END
	add_child(UI.scroll(UI.vbox([_title, UI.label(tr("DESCRIPTION"), "Small"), _desc, UI.sep(), _list, _quick, save], 8)))
	ed.record_changed.connect(_on_record)
	Notes.changed.connect(func(_id: String) -> void:
		if not _own:
			invalidate())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			flush())


## Typed text goes into the record now (before the scene is written).
func flush() -> void:
	if _desc != null:
		_desc.flush()


func _editor(height: float, hint: String) -> MarkdownEditor:
	var e := MarkdownEditor.new()
	e.compact = true
	e.placeholder = hint
	e.custom_minimum_size.y = UI.s(height)
	return e


func _on_record() -> void:
	if ed.scene.scene_id() != _sid:
		invalidate()
	elif _desc != null:
		_desc.text = str(ed.record_value("description", ""))


func rebuild() -> void:
	_sid = ed.scene.scene_id()
	var sc: Dictionary = Campaigns.find_scene(_sid)
	_title.text = str(sc.get("title", tr("Scene")))
	_desc.text = str(ed.record_value("description", ""))
	UI.clear(_list)
	var texts: Array = ed.record_value("handouts", []).map(func(h: Dictionary) -> String: return str(h.get("note_id", "")))
	var notes := Notes.notes_for_scene(_sid).filter(func(n: Dictionary) -> bool: return not texts.has(str(n["id"])))   # those have a panel of their own
	_list.add_child(UI.label(tr("NOTES (%d)") % notes.size(), "Small"))
	for n: Dictionary in notes:
		_list.add_child(_note_row(n))


## A note folds open into its editor.
func _note_row(n: Dictionary) -> Control:
	var id := str(n["id"])
	var holder := UI.vbox([], 0)
	var fold := UI.collapsible(holder, false)
	var head := UI.button(str(n.get("title", tr("Note"))), "chevron-right", Callable(), "Flat")
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.clip_text = true
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var show := func(on: bool, moving: bool) -> void:
		if on and holder.get_child_count() == 0:
			var note := Notes.get_note(id)
			var e := _editor(180, "")
			e.set_note(note)
			e.text = str(note.get("body", ""))
			e.text_changed.connect(func(t: String) -> void:
				note["body"] = t
				_own = true
				Notes.save_note(note)
				_own = false)
			holder.add_child(e)
		if on:
			_unfolded[id] = true
		else:
			_unfolded.erase(id)
		fold.set_expanded(on, moving)
		head.icon = UI.icon("chevron-down" if on else "chevron-right", 16)
	head.pressed.connect(func() -> void: show.call(not fold.is_expanded(), true))
	if _unfolded.has(id):
		show.call(true, false)
	var open := UI.icon_button("external-link", tr("Open in the wiki"), func() -> void: App.navigate("notes", {"note_id": id}), 15)
	return UI.vbox([UI.hbox([head, open], 2), fold], 4)


func _save_quick() -> void:
	var text := _quick.text.strip_edges()
	var sc: Dictionary = Campaigns.find_scene(_sid)
	if text.is_empty() or sc.is_empty():
		return
	var first := text.split("\n")[0].strip_edges()
	if first.length() > 48:
		first = first.left(48) + "…"
	Notes.create_note(str(sc["campaign_id"]), first, {"type": "note", "session": str(sc["session_id"]), "scene": _sid, "body": text})
	_quick.text = ""
	App.toast(tr("Note saved."), "success")
