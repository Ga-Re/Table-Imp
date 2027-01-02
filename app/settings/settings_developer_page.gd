class_name SettingsDeveloperPage
extends SettingsPage
## Developer (only with the switch on the page About): own designs, packages and the GitHub account to publish them, and
## the log of slow reactions.

var _design_stamp := 0


func build() -> void:
	_design_stamp = DesignFolder.stamp(AppLooks.current)
	var own := UI.button(tr("Own designs"), "folder-open")
	own.name = "OwnDesigns"
	own.pressed.connect(_design_menu)
	add_child(SettingsKit.section(tr("Make your own"), [
		SettingsKit.buttons(tr("Designs"), tr("Make, change, add and pass on designs"), [own]),
		link(tr("My packages"), tr("Build, import and update packages (.timp)"), "market", {"tab": "packages"}),
	]))
	var box := UI.vbox([], 12)
	box.name = "GitHub"
	add_child(SettingsKit.panel("GitHub", box, tr("Connections to services. With GitHub you publish your packages in a public repository of your own, so that others can add it to their marketplace.")))
	_github_card(box)
	add_child(SettingsKit.section(tr("Diagnosis"), [
		SettingsKit.buttons(tr("Slow reactions"), tr("Reactions that take longer than 0.15 seconds are noted in a file."), [UI.button(tr("Show log"), "folder-open", func() -> void:
			if FileAccess.file_exists(SlowLog.path()):
				UI.reveal(SlowLog.path())
			else:
				App.toast(tr("No slow reactions noted yet.")))]),
	]))


func _github_card(box: VBoxContainer) -> void:
	UI.clear(box)
	if GitHubAccount.connected():
		var who := UI.label(tr("Connected as %s") % ("@" + GitHubAccount.login()), "Bold")
		who.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var kind := tr("Classic token (public_repo)") if GitHubAccount.kind() == "classic" else tr("Fine-grained token")
		box.add_child(UI.hbox([UI.icon_rect("check", 18, AppTheme.SUCCESS), who, UI.muted("· " + kind)], 8))
		box.add_child(UI.muted(SyncSecrets.storage_text(), true))
		box.add_child(UI.flow([
			UI.button(tr("My packages …"), "package", func() -> void: App.navigate("market", {"tab": "packages"})),
			UI.button(tr("Open GitHub"), "external-link", func() -> void: OS.shell_open("https://github.com/" + GitHubAccount.login())),
			UI.button(tr("Disconnect"), "x", func() -> void:
				UI.confirm(self, tr("Disconnect GitHub"), tr("Remove the token from this computer? Published packages stay on GitHub. You can delete the token on GitHub too."), func() -> void:
					GitHubAccount.disconnect_account()
					_github_card(box), tr("Disconnect"))),
		], 8))
		return
	box.add_child(UI.muted(tr("Table Imp needs a personal access token from GitHub. Choose one of the two kinds, make it on GitHub (the link opens the form), copy it and paste it here. Table Imp only uses public repositories."), true))
	box.add_child(_token_way("1", tr("Classic token – simple"), tr("The form is filled in already (right “public_repo”). The token may write to all your public repositories."),
		tr("Make a classic token …"), GitHubAccount.CLASSIC_URL))
	box.add_child(_token_way("2", tr("Fine-grained token – only chosen repositories"), tr("Choose the repositories, then “Contents: Read and write” and “Administration: Read and write” (to make a repository and mark it for Table Imp). To make new repositories from the app, allow “All repositories”."),
		tr("Make a fine-grained token …"), GitHubAccount.FINE_URL))
	var field := UI.line_edit(tr("Paste the token here (ghp_… or github_pat_…)"))
	field.secret = true
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var status := UI.muted("", true)
	var go := UI.primary(I18n.t("Connect##github"), "link")
	go.pressed.connect(func() -> void:
		go.disabled = true
		status.remove_theme_color_override("font_color")
		status.text = tr("Checking the token …")
		var r: Dictionary = await GitHubAccount.connect_token(field.text)
		if not is_instance_valid(box):
			return
		if bool(r["ok"]):
			App.toast(tr("GitHub is connected (%s).") % ("@" + str(r["login"])), "success")
			_github_card(box)
			return
		go.disabled = false
		status.text = I18n.t(str(r["error"]))
		status.add_theme_color_override("font_color", AppTheme.DANGER))
	field.text_submitted.connect(func(_t: String) -> void: go.pressed.emit())
	box.add_child(UI.hbox([field, go], 8))
	box.add_child(status)
	box.add_child(UI.muted(SyncSecrets.storage_text(), true))


func _token_way(num: String, title: String, text: String, button: String, url: String) -> Control:
	var n := UI.label(num, "H2")
	n.custom_minimum_size.x = UI.s(22)
	n.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var b := UI.button(button, "external-link", func() -> void: OS.shell_open(url))
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var col := UI.vbox([UI.label(title, "Bold"), UI.muted(text, true), b], 6)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([n, col], 12)


# ---------------------------------------------------------------- designs

func _design_menu() -> void:
	var own := not DesignFolder.path_of(AppLooks.current).is_empty()
	var items: Array = [
		[tr("New template from the current design …"), "plus", _new_design],
		[tr("Add design …"), "folder-open", _add_design],
		[tr("Open designs folder"), "external-link", func() -> void:
			Store.ensure_dir(AppLooks.dir())
			OS.shell_open(DesignFolder.path_of(AppLooks.current) if own else AppLooks.dir())],
	]
	if own:
		items.append_array([null,
			[I18n.t("Reload##design"), "refresh-cw", func() -> void: AppLooks.choose(AppLooks.current)],
			[tr("Save as ZIP …"), "archive", _pack_design]])
	UI.context_menu(self, items)


func _new_design() -> void:
	UI.prompt(self, tr("New design"), tr("Name of your design. You get a folder with all pictures, the colours and a guide."), tr("My design"), func(name: String) -> void:
		var r := DesignFolder.create(name.strip_edges() if not name.strip_edges().is_empty() else tr("My design"))
		if r.has("error"):
			App.toast(str(r["error"]), "error")
			return
		AppLooks.choose(str(r["id"]))
		App.toast(tr("“%s” is ready. Change the files in its folder, the app takes over the changes.") % r["name"], "success")
		OS.shell_open(DesignFolder.path_of(str(r["id"]))))


func _add_design() -> void:
	UI.pick_file(self, func(path: String) -> void:
		var r := AppLooks.install(path)
		if r.has("error"):
			App.toast(str(r["error"]), "error")
		else:
			AppLooks.choose(str(r["id"])), "open", ["*.zip,*.json;" + tr("Designs")], tr("Add design"))


func _pack_design() -> void:
	var look := AppLooks.current
	UI.pick_file(self, func(path: String) -> void:
		if path.get_extension().to_lower() != "zip":
			path += ".zip"
		var err := DesignFolder.pack(look, path)
		App.toast(err if not err.is_empty() else tr("Design saved: %s") % path.get_file(), "error" if not err.is_empty() else "success"), "save", ["*.zip;ZIP"], tr("Save design"), look.get_slice(":", 1) + ".zip")



## Back from a drawing program: show what was changed in the folder of the current design.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and is_visible_in_tree() and _design_stamp != 0 and DesignFolder.stamp(AppLooks.current) != _design_stamp:
		AppLooks.choose(AppLooks.current)
