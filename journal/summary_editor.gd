class_name SessionSummaryEditor
extends VBoxContainer
## Editable end-of-session summary of one session log: generate from the log, edit (Markdown),
## save as note (type "session", notes folder "Sessions" → synced like every note), export.
## The draft is kept in the log file (SessionLog.set_summary) so edits survive restarts. Once a note
## is saved, edits made in the note (Notes view, sync on the go) are taken into the editor; when the
## note AND the text here changed, a bar asks which one to keep and "Update note" asks before it
## overwrites the note (#13).
##
##   var ed := SessionSummaryEditor.new()
##   ed.setup(campaign_id, session_id, 260)      # editor min height in logical px

var campaign_id := ""
var session_id := ""

var _editor: MarkdownEditor
var _info: Label
var _save_btn: Button
var _open_btn: Button
var _gm_check: CheckBox
var _conflict: Collapsible
var _conflict_label: Label
var _saving := false


func setup(p_campaign_id: String, p_session_id: String, min_height: float = 260.0) -> void:
	campaign_id = p_campaign_id
	session_id = p_session_id
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info = UI.muted("", true)
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gm_check = UI.check(tr("Include GM-only entries"), true)
	_gm_check.tooltip_text = tr("Used when the summary is generated from the log (also by “Save as note” with an empty text).")
	var regen := UI.button(tr("Generate from log"), "sparkles", _regenerate, "", tr("Write the summary again from the session log (replaces the text below)."))
	_save_btn = UI.primary(tr("Save as note"), "save", _save_note)
	_open_btn = UI.icon_button("external-link", tr("Open the summary note"), _open_note)
	var export_btn := UI.icon_button("download", tr("Export summary as Markdown …"), _export)
	var bar := UI.flow([regen, _gm_check], 8)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for b: Control in [export_btn, _open_btn, _save_btn]:
		b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_child(UI.hbox([bar, export_btn, _open_btn, _save_btn], 8))
	_editor = MarkdownEditor.new()
	_editor.custom_minimum_size.y = UI.s(min_height)
	_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor.placeholder = tr("Generate the summary from the log or write it yourself.")
	var state := SessionLog.refresh_summary(campaign_id, session_id)   # takes over edits made in the note
	_editor.text = SessionLog.get_summary(campaign_id, session_id)
	_editor.text_changed.connect(func(t: String) -> void: SessionLog.set_summary(campaign_id, session_id, t))
	_build_conflict_bar()
	add_child(_conflict)
	add_child(_editor)
	add_child(_info)
	_refresh_info()
	_show_conflict(state == "conflict", false)
	Notes.changed.connect(_on_note_changed)


func _build_conflict_bar() -> void:
	_conflict_label = UI.paragraph(tr("The note was changed outside this editor (Notes view or sync), and so was this text. Load the note, or keep this text – “Update note” then replaces the note."))
	_conflict_label.add_theme_color_override("font_color", AppTheme.WARNING)
	var load_btn := UI.button(tr("Load note"), "download", _load_note, "", tr("Replace the text here with the text of the note"))
	var keep_btn := UI.button(tr("Keep this text"), "check", func() -> void: _show_conflict(false), "Flat")
	var row := UI.hbox([UI.icon_rect("triangle-alert", 18, AppTheme.WARNING), _conflict_label, load_btn, keep_btn], 8)
	_conflict_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for b: Control in [load_btn, keep_btn]:
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_conflict = UI.collapsible(UI.panel(UI.margin(row, 8), "Inset"), false)


func _show_conflict(on: bool, animate: bool = true) -> void:
	if _conflict != null:
		_conflict.set_expanded(on, animate)


## True while the bar "note and text both changed" is shown.
func has_conflict() -> bool:
	return _conflict != null and _conflict.expanded


## The summary note changed (Notes view, sync pull, …) while this editor is open.
func _on_note_changed(note_id: String) -> void:
	if _saving or _editor == null or note_id.is_empty():
		return
	if str(SessionLog.get_log(campaign_id, session_id).get("summary_note_id", "")) != note_id:
		return
	_editor.flush()   # pending typing → draft (text_changed), so it counts as a draft edit
	match SessionLog.refresh_summary(campaign_id, session_id):
		"note":
			_editor.load_text(SessionLog.get_summary(campaign_id, session_id))
			_show_conflict(false)
		"conflict":
			_show_conflict(true)
		"same":
			_show_conflict(false)
	_refresh_info()


func _load_note() -> void:
	if SessionLog.load_summary_from_note(campaign_id, session_id):
		_editor.load_text(SessionLog.get_summary(campaign_id, session_id))
	_show_conflict(false)
	_refresh_info()


## Current text of the editor.
func get_text() -> String:
	return _editor.text if _editor != null else ""


func _regenerate() -> void:
	var gen := func() -> void:
		var md := SessionLog.generate_summary(campaign_id, session_id, _gm_check.button_pressed)
		_editor.load_text(md)
		_refresh_info()
	if _editor.text.strip_edges().is_empty():
		gen.call()
	else:
		UI.confirm(self, tr("Generate summary"), tr("Replace the current summary text with a new one generated from the log?"), gen, tr("Replace"))


func _save_note() -> void:
	# pending typing → draft. Not set_summary(_editor.text): the rich view re-serialises Markdown, which
	# would look like a draft edit and turn a plain note edit into a conflict
	_editor.flush()
	match SessionLog.summary_state(campaign_id, session_id):
		"conflict":
			_show_conflict(true)
			UI.confirm(self, tr("Replace the note's changes?"),
				tr("The summary note was changed outside this editor (Notes view or sync). Replace those changes with the text here?"),
				func() -> void: _do_save(true), tr("Replace"))
			return
		"note":
			# only the note changed: take its text over instead of writing the old text back
			_load_note()
			App.toast(tr("The note had newer changes – they are now in the editor."), "info")
			return
	_do_save(false)


func _do_save(overwrite: bool) -> void:
	var had := not SessionLog.summary_note(campaign_id, session_id).is_empty()
	_saving = true
	var n := SessionLog.save_summary_note(campaign_id, session_id, _gm_check.button_pressed, overwrite)
	_saving = false
	if n.is_empty():
		App.toast(tr("The summary could not be saved."), "error")
		return
	if _editor.text != SessionLog.get_summary(campaign_id, session_id):
		_editor.load_text(SessionLog.get_summary(campaign_id, session_id))
	_show_conflict(false)
	App.toast(tr("Summary note updated.") if had else tr("Summary saved as note in the folder “Sessions”."), "success")
	_refresh_info()


func _open_note() -> void:
	var n := SessionLog.summary_note(campaign_id, session_id)
	if not n.is_empty():
		App.navigate("wiki", {"page_id": n["id"]})


func _export() -> void:
	_editor.flush()
	var md := _editor.text
	if md.strip_edges().is_empty():
		md = SessionLog.generate_summary(campaign_id, session_id, _gm_check.button_pressed)
	var s := Campaigns.get_session(campaign_id, session_id)
	UI.pick_file(self, func(path: String) -> void:
		var p := path if path.get_extension().to_lower() == "md" else path + ".md"
		if Store.write_text(p, md, false):
			App.toast(tr("Exported to %s") % p.get_file(), "success")
		else:
			App.toast(tr("Could not write %s") % p, "error"),
		"save", ["*.md;Markdown"], tr("Export summary"), JournalSummary.export_name(s, "summary"))


func _refresh_info() -> void:
	var n := SessionLog.summary_note(campaign_id, session_id)
	# integrate (wave 9, notesimg request): once the summary is a note, pictures can be inserted and resolve from it
	var cur := _editor.get_note()
	if str(cur.get("id", "")) != str(n.get("id", "")) or str(cur.get("path", "")) != str(n.get("path", "")):
		_editor.set_note(n)
	_open_btn.visible = not n.is_empty()
	_save_btn.text = tr("Update note") if not n.is_empty() else tr("Save as note")
	if n.is_empty():
		_info.text = tr("Saved as a session note in the folder “Sessions” — it syncs like every other note.")
	else:
		_info.text = tr("Saved as note “%s”. Saving again updates it.") % str(n.get("title", ""))
