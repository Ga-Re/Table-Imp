class_name SettingsAboutPage
extends SettingsPage
## About: version and updates, links to the project, the developer switch and the licences (also those of the installed
## compendium and rules packages).

var _licenses_rt: RichTextLabel
var _status: Label
var _show_found: Callable


func build() -> void:
	_updates()
	add_child(SettingsKit.section(tr("Project"), [
		SettingsKit.buttons(tr("Project page"), tr("News, manual and older versions."), [UI.button(tr("Open"), "external-link", func() -> void: OS.shell_open("https://github.com/Ga-Re/Table-Imp"))]),
		SettingsKit.buttons(tr("Report a problem"), "", [UI.button(tr("Open"), "external-link", func() -> void: OS.shell_open("https://github.com/Ga-Re/Table-Imp/issues"))]),
		live_toggle(tr("Show developer settings"), tr("Own designs, publishing packages, GitHub account."), func() -> bool: return bool(App.get_setting("developer_mode", false)),
			func(on: bool) -> void:
				App.set_setting("developer_mode", on)
				SlowLog.sync(get_tree().current_scene if get_tree().current_scene != null else get_tree().root),
			tr("Adds the page “Developer” here and “My packages” in the marketplace.") + " " + tr("It also notes reactions that take longer than 0.15 seconds in a file on this computer (no texts, no titles).")),
	]))
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.selection_enabled = true
	rt.meta_clicked.connect(func(meta: Variant) -> void: OS.shell_open(str(meta)))
	_licenses_rt = rt
	_refresh_licenses()
	# an installed, updated or removed compendium package changes the notes (its attribution); the page lives all run
	if not Compendium.changed.is_connected(_refresh_licenses):
		Compendium.changed.connect(_refresh_licenses)
	if not RuleSets.bus().changed.is_connected(_refresh_licenses):
		RuleSets.bus().changed.connect(_refresh_licenses)
	add_child(SettingsKit.panel(tr("Licenses & credits"), rt))


## Look for updates, test versions; a found update opens its changes. (The look at the start is on the page General.)
func _updates() -> void:
	var status := UI.muted("", true)
	status.visible = false
	var say := func(text: String) -> void:
		status.text = text
		status.visible = not text.is_empty()
	var show := UI.primary(tr("Show changes and install …"), "download", func() -> void: UpdateDialog.open(self, AppUpdate.found))
	var refresh := func() -> void:
		show.visible = not AppUpdate.found.is_empty()
		if not AppUpdate.found.is_empty():
			say.call(tr("Version %s is available.") % str(AppUpdate.found["version"]))
	var check := UI.button(tr("Check now"), "refresh-cw")
	check.pressed.connect(func() -> void:
		check.disabled = true
		status.remove_theme_color_override("font_color")
		say.call(tr("Looking for a new version …"))
		var r: Dictionary = await AppUpdate.check()
		if not is_instance_valid(check):
			return
		if bool(r.get("limited", false)) and GitHubAccount.connected():
			# GitHub's limit for requests without an account: ask before the connection is used for it
			var yes := [false]
			var asked := UI.dialog(self, tr("Use the GitHub connection?"), _confirm_text(tr("GitHub allows no more requests without an account right now. Ask through your GitHub connection (%s) instead?") % ("@" + GitHubAccount.login())),
				func() -> void: yes[0] = true, tr("Use it"), 460)
			await asked.tree_exited
			if yes[0] and is_instance_valid(check):
				r = await AppUpdate.check(true)
			if not is_instance_valid(check):
				return
		check.disabled = false
		if not bool(r["ok"]):
			say.call(I18n.t(str(r["error"])))
			status.add_theme_color_override("font_color", AppTheme.DANGER)
		elif (r["update"] as Dictionary).is_empty():
			say.call(tr("Table Imp is up to date (version %s).") % App.VERSION)
		refresh.call())
	refresh.call()
	var row := SettingsKit.wide(tr("Version %s") % App.VERSION, "", UI.vbox([UI.flow([check, show], 8), status], 8),
		tr("New versions come from the project page on GitHub. Before installing you see what changed; a running game is saved first."))
	add_child(SettingsKit.section(tr("Updates"), [row,
		setting_toggle(tr("Offer test versions too"), tr("They come out earlier and may have errors."), AppUpdate.SETTING_PRE, false)]))
	_live.append(refresh)
	_status = status
	_show_found = refresh
	if not App.setting_changed.is_connected(_on_test_versions):
		App.setting_changed.connect(_on_test_versions)


## Another kind of versions: what was found before no longer counts.
func _on_test_versions(key: String) -> void:
	if key == AppUpdate.SETTING_PRE:
		AppUpdate.found = {}
		_status.text = ""
		_status.visible = false
		_show_found.call()


func _confirm_text(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(420)
	return l


func _licenses() -> String:
	return "\n\n".join([
		tr("**Icons:** [Lucide](https://lucide.dev) – ISC License."),
		tr("**Sounds:** the footsteps on grass and leaves and the background sounds are from the [Nature Sounds Pack](https://opengameart.org/content/nature-sounds-pack) by Antoinemax – [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Changed: trimmed, evened in loudness, made to loop, partly converted to mono."),
		tr("**Engine:** [Godot Engine](https://godotengine.org) – MIT License."),
		tr("**Rule content** is not shipped with the app; it is loaded from external sources that you enable in the compendium. For the 5E sources (SRD 5.2.1):"),
		"> This work includes material from the System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of the Coast LLC, available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.",
		tr("Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast."),
		tr("Assets, maps and sounds from the marketplace are subject to the licenses of their creators; the origin is stored with every library entry."),
		Compendium.about_text(),     # one paragraph per installed compendium package (its full attribution)
		RuleSets.about_text(),       # one paragraph per installed rules package (licence + attribution)
	]).strip_edges()


func _refresh_licenses() -> void:
	if _licenses_rt != null and is_instance_valid(_licenses_rt):
		_licenses_rt.text = Markdown.to_bbcode(_licenses())
