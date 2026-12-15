class_name UpdateDialog
extends VBoxContainer
## "Update available": what changed since this version (the release notes), then "Install and restart" — download,
## check, copy, save the running game, restart. Where the app cannot replace itself (source project, disk image,
## folder not writable) the project page is offered instead.

var update: Dictionary = {}
var _dlg: AcceptDialog
var _notes: RichTextLabel
var _bar: ProgressBar
var _status: Label
var _cancel := {}
var _busy := false
var _staging := false


static func open(owner: Node, info: Dictionary) -> void:
	var box := UpdateDialog.new()
	box.update = info
	box._build()
	var d := AcceptDialog.new()
	box._dlg = d
	d.title = I18n.t("Update available")
	d.min_size = Vector2i(UI.s(640), UI.s(520))
	d.dialog_hide_on_ok = false
	d.add_child(box)
	var blocked := AppUpdate.can_install()
	d.ok_button_text = I18n.t("Install and restart") if blocked.is_empty() else I18n.t("Open download page")
	d.add_button(I18n.t("Skip this version"), false, "skip")
	d.add_cancel_button(I18n.t("Later"))
	d.confirmed.connect(func() -> void:
		if blocked.is_empty():
			box._install()
		else:
			OS.shell_open(str(info.get("page", AppUpdate.RELEASES_PAGE)))
			d.queue_free())
	d.custom_action.connect(func(action: StringName) -> void:
		if action == &"skip" and not box._busy:
			App.set_setting(AppUpdate.SETTING_SKIP, str(info["version"]))
			d.queue_free())
	# the download can be stopped; while the new version is being copied next to the app, the dialog stays
	var close := func() -> void:
		if box._staging:
			d.popup_centered.call_deferred()
			return
		box._cancel["stop"] = true
		d.queue_free()
	d.canceled.connect(close)
	d.close_requested.connect(close)
	UI._host(owner).add_child(d)
	d.popup_centered()


func _build() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size = UI.sv(600, 420)
	var head := UI.h2("Table Imp %s" % str(update["version"]))
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sub := tr("You have version %s.") % App.VERSION
	if bool(update.get("prerelease", false)):
		sub += " " + tr("This is a test version.")
	add_child(UI.vbox([head, UI.muted(sub)], 2))
	_notes = RichTextLabel.new()
	_notes.bbcode_enabled = true
	_notes.selection_enabled = true
	_notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_notes.custom_minimum_size.y = UI.s(240)
	_notes.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var notes := str(update.get("notes", "")).strip_edges()
	_notes.text = Markdown.to_bbcode(notes) if not notes.is_empty() else tr("No description of the changes.")
	_notes.meta_clicked.connect(func(meta: Variant) -> void:
		if str(meta).begins_with("https://"):
			OS.shell_open(str(meta)))
	add_child(UI.panel(UI.margin(_notes, 12), "Card"))
	var blocked := AppUpdate.can_install()
	var hint := tr("The update is downloaded and checked, a running game is saved, and the app restarts in the new version.") if blocked.is_empty() else I18n.t(blocked)
	_status = UI.muted(hint, true)
	_status.custom_minimum_size.x = UI.s(580)
	add_child(_status)
	_bar = ProgressBar.new()
	_bar.visible = false
	_bar.show_percentage = false
	_bar.custom_minimum_size.y = UI.s(8)
	add_child(_bar)


func _install() -> void:
	if _busy:
		return
	_busy = true
	_dlg.get_ok_button().disabled = true
	_bar.visible = true
	_status.text = tr("Downloading …")
	var r: Dictionary = await AppUpdate.download(update, func(done: int, total: int) -> void:
		if total > 0:
			_bar.value = 100.0 * done / total
			_status.text = tr("Downloading … %s of %s") % [String.humanize_size(done), String.humanize_size(total)], _cancel)
	if not is_inside_tree():
		return
	if not bool(r["ok"]):
		_fail(str(r["error"]))
		return
	_bar.value = 100.0
	_status.text = tr("Preparing the new version …")
	_staging = true
	_dlg.get_cancel_button().disabled = true
	var s: Dictionary = await AppUpdate.stage(str(r["path"]), AppUpdate.bundle_path())
	DirAccess.remove_absolute(str(r["path"]))
	if not is_inside_tree():
		return
	if not bool(s["ok"]):
		_fail(str(s["error"]))
		return
	_status.text = tr("Restarting …")
	await get_tree().create_timer(0.3).timeout
	AppUpdate.finish(str(s["staged"]), str(update["version"]))


func _fail(err: String) -> void:
	_busy = false
	_staging = false
	_dlg.get_cancel_button().disabled = false
	_bar.visible = false
	if err == "cancelled":
		return
	_status.text = I18n.t(err)
	_status.add_theme_color_override("font_color", AppTheme.DANGER)
	_dlg.get_ok_button().disabled = false
