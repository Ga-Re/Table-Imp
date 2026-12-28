class_name PkgPublishDialog
extends VBoxContainer
## "Publish on GitHub": a package you built goes into one of your public repositories (or a new one) as a release, and
## the repository's package list (index.json) is updated. Others add the repository as a marketplace source.

const SETTING_REPO := "publish_repo"
const NEW := "__new__"

var path := ""
var _dlg: AcceptDialog
var _repo: OptionButton
var _name: LineEdit
var _desc: LineEdit
var _new_box: Control
var _status: Label
var _busy := false
var _done := false


## Publish the package built at `path` (needs the GitHub connection; otherwise Settings → Developer is offered).
static func open(owner: Node, file: String) -> void:
	if not GitHubAccount.connected():
		UI.confirm(owner, I18n.t("Publish on GitHub"), I18n.t("Connect GitHub first: in Settings → Developer you paste a token once."), func() -> void:
			App.navigate("settings", {"tab": "developer"}), I18n.t("Open settings"))
		return
	if not FileAccess.file_exists(file):
		UI.alert(owner, I18n.t("Publish on GitHub"), I18n.t("The package file is no longer there. Build the package again."))
		return
	var box := PkgPublishDialog.new()
	box.path = file
	box._build()
	var d := AcceptDialog.new()
	box._dlg = d
	d.title = I18n.t("Publish on GitHub")
	d.min_size = Vector2i(UI.s(600), UI.s(420))
	d.dialog_hide_on_ok = false
	d.ok_button_text = I18n.t("Publish")
	d.add_cancel_button(I18n.t("Cancel"))
	d.add_child(box)
	d.confirmed.connect(func() -> void:
		if box._done:
			d.queue_free()
		else:
			box._publish())
	d.canceled.connect(func() -> void:
		if not box._busy:
			d.queue_free())
	d.close_requested.connect(func() -> void:
		if box._busy:
			d.popup_centered.call_deferred()            # it stays open until the upload is done
		else:
			d.queue_free())
	UI._host(owner).add_child(d)
	d.popup_centered()
	box._load_repos()


func _build() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size = UI.sv(560, 0)
	var pack := DmcPack.open_pack(path)
	var m: Dictionary = pack.get("manifest", {}) if bool(pack.get("ok", false)) else {}
	var title := UI.label("%s %s" % [str(m.get("title", path.get_file())), str(m.get("version", ""))], "H2")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(title)
	var lic := PkgPublish.licence_of(m)
	add_child(_wrap(tr("Licence: %s · %s") % [lic if not lic.is_empty() else tr("All rights reserved"), String.humanize_size(_size_of(path))]))
	if lic.is_empty():
		var w := _wrap(tr("The package has no licence: others may download it, but not use or share it freely. Choose a licence when you build the package."))
		w.add_theme_color_override("font_color", AppTheme.WARNING)
		add_child(w)
	_repo = OptionButton.new()
	_repo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_repo.add_item(tr("Loading your repositories …"))
	_repo.disabled = true
	_repo.item_selected.connect(func(_i: int) -> void: _new_box.visible = _choice() == NEW)
	add_child(UI.form_row(tr("Repository"), _repo, 120))
	_name = UI.line_edit("", PkgPublish.DEFAULT_REPO)
	_desc = UI.line_edit("", tr("Packages for Table Imp"))
	_new_box = UI.vbox([UI.form_row(tr("Name"), _name, 120), UI.form_row(tr("Description"), _desc, 120)], 8)
	_new_box.visible = false
	add_child(_new_box)
	add_child(_wrap(tr("Everything in the package becomes public. Publish only what you may share: your own work, SRD content, or content whose licence allows it.")))
	_status = _wrap("")
	add_child(_status)


static func _size_of(file: String) -> int:
	var fa := FileAccess.open(file, FileAccess.READ)
	return fa.get_length() if fa != null else 0


func _wrap(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(540)
	return l


func _load_repos() -> void:
	var list: Array = await GitHubAccount.repositories()
	if not is_instance_valid(_repo):
		return
	_repo.clear()
	var last := str(App.get_setting(SETTING_REPO, ""))
	var items: Array = [[tr("New repository …"), NEW]]
	for r: String in list:
		if r.to_lower() != PkgPublish.OFFICIAL_REPO:
			items.append([r, r])
	if not last.is_empty() and not list.has(last) and last.to_lower() != PkgPublish.OFFICIAL_REPO:
		items.append([last, last])
	# without an earlier choice a new repository: never somebody's code project just because it was pushed last
	UI.option_set_items(_repo, items, last if not last.is_empty() else NEW)
	_repo.disabled = false
	_new_box.visible = _choice() == NEW


func _choice() -> String:
	return str(UI.option_value(_repo)) if _repo.item_count > 0 and not _repo.disabled else ""


func _publish() -> void:
	if _busy:
		return
	var choice := _choice()
	if choice.is_empty():
		return
	var target := {"create": _name.text.strip_edges(), "description": _desc.text.strip_edges()} if choice == NEW else {"repo": choice}
	if choice == NEW and _name.text.strip_edges().is_empty():
		_status.text = tr("Give the new repository a name.")
		return
	_busy = true
	_dlg.get_ok_button().disabled = true
	_dlg.get_cancel_button().disabled = true
	_status.remove_theme_color_override("font_color")
	var r: Dictionary = await PkgPublish.publish(path, target, func(t: String) -> void:
		if is_instance_valid(_status):
			_status.text = I18n.t(t))
	_busy = false
	if not is_instance_valid(_status):
		return
	_dlg.get_ok_button().disabled = false
	_dlg.get_cancel_button().disabled = false
	if not bool(r["ok"]):
		_status.text = I18n.t(str(r["error"]))
		_status.add_theme_color_override("font_color", AppTheme.DANGER)
		var made := str(r.get("repo", ""))
		if choice == NEW and not made.is_empty():
			# the new repository exists now: a second try goes into it
			var items: Array = []
			var values: Array = _repo.get_meta("values", [])
			for i in _repo.item_count:
				items.append([_repo.get_item_text(i), values[i] if i < values.size() else ""])
			if not values.has(made):
				items.append([made, made])
			UI.option_set_items(_repo, items, made)
			_new_box.visible = false
		return
	App.set_setting(SETTING_REPO, str(r["repo"]))
	_done = true
	_dlg.ok_button_text = I18n.t("Close")
	_dlg.get_cancel_button().visible = false
	var lines := PackedStringArray([tr("Published. Others add the repository “%s” as a marketplace source (Marketplace → Sources → Add source → GitHub repository).") % str(r["repo"])])
	for w: String in r["warnings"]:
		lines.append(I18n.t(w))
	_status.text = "\n".join(lines)
	_status.add_theme_color_override("font_color", AppTheme.SUCCESS)
	add_child(UI.flow([
		UI.button(tr("Open the release"), "external-link", func() -> void: OS.shell_open(str(r["release_url"]))),
		UI.button(tr("Copy the repository link"), "copy", func() -> void:
			DisplayServer.clipboard_set(str(r["repo_url"]))
			App.toast(tr("Link copied."), "success")),
	], 8))
