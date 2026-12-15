class_name SyncConflictDialog
extends VBoxContainer
## Conflict resolution: both versions side by side (changed lines highlighted) with
## "Keep mine" / "Use theirs" / "Keep both".

var _dialog: AcceptDialog
var _target_id := ""
var _note_id := ""


## Returns null (and toasts) when the conflict no longer exists.
static func open(owner: Node, target_id: String, note_id: String) -> AcceptDialog:
	var texts := NotesSync.conflict_texts(target_id, note_id)
	if texts.is_empty():
		App.toast(I18n.t("This conflict no longer exists."))
		return null
	var target := NotesSync.get_target(target_id)
	var note: Dictionary = Notes.get_note(note_id)
	var content := SyncConflictDialog.new()
	content._target_id = target_id
	content._note_id = note_id
	content._build(str(note.get("title", "")), str(target.get("name", "")), str(texts["mine"]), str(texts["theirs"]))
	content._dialog = UI.dialog(owner, I18n.t("Resolve conflict"), content, Callable(), I18n.t("Decide later"), 980, 640)
	return content._dialog


func _build(title: String, target_name: String, mine: String, theirs: String) -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.h2(title))
	add_child(UI.muted(tr("This note was changed differently in Table Imp and in “%s”. Differing lines are highlighted. Both versions stay untouched until you decide.") % target_name, true))
	# Identical frontmatter (ids, type, tags) is noise: compare the note texts only then.
	var pm := Frontmatter.parse(mine)
	var pt := Frontmatter.parse(theirs)
	if pm["meta"] == pt["meta"]:
		mine = str(pm["body"])
		theirs = str(pt["body"])
	else:
		var hint := UI.label(tr("The properties in the file header (title, type, tags …) differ as well."), "Small")
		hint.add_theme_color_override("font_color", AppTheme.WARNING)
		add_child(hint)
	var flags := SyncDiff3.changed_lines(mine, theirs)
	var left := _side(tr("My version (Table Imp)"), mine, flags["a"], AppTheme.INFO)
	var right := _side(tr("Version in “%s”") % target_name, theirs, flags["b"], AppTheme.WARNING)
	# two equal columns, so both texts wrap alike and are easy to compare
	var cols := UI.hbox([left, right], 12)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.custom_minimum_size = UI.sv(940, 420)
	add_child(cols)
	var keep_mine := UI.button(tr("Keep mine"), "arrow-right", _choose.bind("mine"), "", tr("My version overwrites the one in the sync target"))
	var keep_theirs := UI.button(tr("Use theirs"), "arrow-left", _choose.bind("theirs"), "", tr("The version from the sync target replaces mine"))
	var keep_both := UI.primary(tr("Keep both"), "copy", _choose.bind("both"))
	keep_both.tooltip_text = tr("My version stays; the other one is added as an extra note “… (conflict)”")
	add_child(UI.hbox([UI.spacer(), keep_mine, keep_theirs, keep_both], 10))


func _side(caption: String, text: String, changed: PackedByteArray, color: Color) -> Control:
	var view := TextEdit.new()
	view.editable = false
	view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.custom_minimum_size = UI.sv(300, 300)
	view.text = text
	var count := 0
	for i in mini(changed.size(), view.get_line_count()):
		if changed[i] == 1:
			view.set_line_background_color(i, Color(color, 0.18))
			count += 1
	var cap := UI.label(caption, "H3")
	cap.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap.tooltip_text = caption
	var dot := ColorRect.new()
	dot.color = Color(color, 0.6)
	dot.custom_minimum_size = UI.sv(10, 10)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var head := UI.hbox([dot, cap, UI.label((tr("%d differing line") if count == 1 else tr("%d differing lines")) % count, "Small")])
	var box := UI.vbox([head, view], 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return box


func _choose(choice: String) -> void:
	var labels := {"mine": tr("Your version is kept."), "theirs": tr("The other version is used."), "both": tr("Both versions are kept as separate notes.")}
	NotesSync.resolve_conflict(_target_id, _note_id, choice)
	App.toast(str(labels.get(choice, "")), "success")
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.hide()
		_dialog.queue_free()
