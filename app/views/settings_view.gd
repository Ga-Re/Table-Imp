extends Control
## Global settings: workspace folder + backup, language, UI scale, video maps (ffmpeg), pointers to the
## module settings that live in their own views, licenses.

var _ws_label: Label
var _ff_label: Label
var _ff_state: Label
var _ff_reset: Button
var _backup_btn: Button
var _backup_state: Label
var _design_stamp := 0


func _ready() -> void:
	var body := UI.vbox([], 18)
	add_child(UI.full_rect(UI.scroll(UI.margin(body, AppDesign.view_margin(28)))))
	body.add_child(UI.header(tr("Settings"), [], tr("Version %s") % App.VERSION))

	# ---- workspace + backup
	_ws_label = UI.label(App.workspace)
	_ws_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_ws_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ws_label.clip_text = true
	_ws_label.custom_minimum_size.x = UI.s(120)
	_ws_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ws_row := UI.hbox([UI.icon_rect("folder", 18, AppTheme.ACCENT), _ws_label])
	_backup_btn = UI.button(tr("Back up now …"), "archive", _backup)
	_backup_state = UI.muted("", true)
	_backup_state.visible = false
	body.add_child(UI.card(tr("Workspace folder"), UI.vbox([
		UI.muted(tr("All campaigns, maps, assets and notes are stored as ordinary files (JSON, Markdown, images, audio) in this folder. You can place it in iCloud Drive, Dropbox or similar, or include it in your backups."), true),
		ws_row,
		UI.flow([
			UI.button(tr("Show in Finder"), "external-link", func() -> void: OS.shell_show_in_file_manager(App.workspace)),
			UI.button(tr("Change folder …"), "folder-open", _change_workspace),
			_backup_btn,
		], 8),
		UI.muted(tr("Backup: copying the whole folder (e.g. with Time Machine) is a complete backup. “Back up now” writes a ZIP archive of the folder without the cache. Damaged data files are never overwritten silently: a copy named “….corrupt-<date>” is kept next to them."), true),
		_backup_state,
	], 10)))

	# ---- language & appearance
	var lang_opt := UI.option(I18n.LANGUAGES, App.language(), func(v: Variant) -> void: App.set_language(str(v)))
	var scale_opt := UI.option([[tr("Automatic (100 %)"), 1.0], [tr("Smaller (85 %)"), 0.85], [tr("Larger (115 %)"), 1.15], [tr("Large (130 %)"), 1.3], [tr("Very large (150 %)"), 1.5]],
		float(App.get_setting("ui_scale", 1.0)), func(v: Variant) -> void:
			App.set_setting("ui_scale", v)
			App.toast(tr("The new interface size applies after a restart.")))
	var look_opt := UI.option(AppLooks.choices(), AppLooks.current, func(v: Variant) -> void: AppLooks.choose(str(v)))
	var own_btn := UI.button(tr("Own designs"), "palette", Callable(), "Flat", tr("Make, change, add and pass on designs"))
	own_btn.pressed.connect(_design_menu)
	var orn_opt := UI.option(AppDesign.LEVELS.map(func(l: Array) -> Array: return [tr(str(l[0])), l[1]]), AppDesign.level, func(v: Variant) -> void: AppLooks.choose_ornament(str(v)))
	orn_opt.disabled = AppDesign.parts.is_empty()
	orn_opt.tooltip_text = tr("The map editor and Play never use more than “Subtle”, so that the map keeps its room")
	var design_row := UI.form_row(I18n.t("Design##look"), UI.flow([look_opt, own_btn], 6), 160)
	design_row.get_child(0).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED      # "Design" has another meaning (and translation) in the editor
	var look_rows := UI.vbox([design_row], 10)
	if AppLooks.tintable:
		look_rows.add_child(UI.form_row(tr("Accent colour"), _accent_row(), 160))
	for t: Array in AppLooks.troubles():
		var l := UI.muted("%s: %s" % [t[0], t[1]], true)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.add_theme_color_override("font_color", AppTheme.WARNING)
		look_rows.add_child(l)
	body.add_child(UI.card(tr("Language & appearance"), UI.vbox([
		UI.form_row(tr("Language"), lang_opt, 160),
		UI.muted(tr("English is the original language of the program; other languages are translations. Rule content from external sources stays in its original language."), true),
		UI.form_row(tr("Interface size"), scale_opt, 160),
		look_rows,
		UI.form_row(tr("Ornament"), orn_opt, 160),
		UI.muted(tr("Also changes handouts and waiting screens on the player display."), true),
	], 10)))
	_design_stamp = DesignFolder.stamp(AppLooks.current)

	# ---- video maps (ffmpeg)
	_ff_label = UI.label("")
	_ff_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_ff_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ff_label.clip_text = true
	_ff_label.custom_minimum_size.x = UI.s(120)
	_ff_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ff_state = UI.muted("", true)
	_ff_reset = UI.button(tr("Detect automatically"), "rotate-ccw", func() -> void:
		App.set_setting(VideoTools.SETTING_KEY, "")
		VideoTools.refresh()
		_update_ffmpeg())
	body.add_child(UI.card(tr("Video maps"), UI.vbox([
		UI.muted(tr("Animated maps (MP4, WebM, MOV …) are converted once with ffmpeg when they are imported. ffmpeg is optional and not part of Table Imp; on a Mac install it with Homebrew (Terminal: “brew install ffmpeg”) or choose an existing ffmpeg program here."), true),
		UI.hbox([UI.icon_rect("film", 18, AppTheme.ACCENT), _ff_label]),
		_ff_state,
		UI.flow([
			UI.button(tr("Choose ffmpeg …"), "folder-open", _choose_ffmpeg),
			_ff_reset,
			UI.button(tr("Check again"), "refresh-cw", func() -> void:
				VideoTools.refresh()
				_update_ffmpeg()),
		], 8),
	], 10)))
	_update_ffmpeg()

	# ---- module settings that live in their views
	body.add_child(UI.card(tr("More settings"), UI.vbox([
		UI.muted(tr("These settings live where you use them:"), true),
		_link_row("refresh-cw", tr("Notes sync"), tr("Sync targets (Obsidian vault folder, Notion …) and sync now"),
			_view_title("notes"), func() -> void: App.navigate("notes", {"panel": "sync"})),
		_link_row("tv", tr("Player display (TV)"), tr("Screen, calibration of the grid to your TV, view and weather"),
			_view_title("play"), func() -> void: App.navigate("play", {"tab": "tv"})),
		_link_row("book-open", tr("Compendium sources"), tr("Which rule sources are loaded (e.g. SRD 5.2.1) and their update"),
			_view_title("compendium"), func() -> void: App.navigate("compendium", {"tab": "sources"})),
		_link_row("store", tr("Marketplace sources"), tr("Asset shops and feeds, downloads folder and logins"),
			_view_title("market"), func() -> void: App.navigate("market", {"tab": "sources"})),
	], 10)))

	# ---- licenses
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.selection_enabled = true
	rt.text = Markdown.to_bbcode(_licenses())
	rt.meta_clicked.connect(func(meta: Variant) -> void: OS.shell_open(str(meta)))
	body.add_child(UI.panel(rt, "Card"))
	App.workspace_changed.connect(func() -> void: _ws_label.text = App.workspace)


# ---------------------------------------------------------------- designs

## Round colour buttons: the offered accents and one of the user's own.
func _accent_row() -> Control:
	var now := AppLooks.accent_of(AppLooks.current)
	var row := UI.flow([], 8)
	var listed := false
	for a: Array in AppLooks.ACCENTS:
		var hex := str(a[1])
		listed = listed or hex == now
		var own := str((AppLooks._builtin_doc(AppLooks._builtin("standard"))["colors"] as Dictionary)["accent"]) if hex.is_empty() and AppLooks.current == "standard" else ""
		var b := Button.new()
		b.theme_type_variation = "Flat"
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = UI.sv(30, 30)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = I18n.t(str(a[0]))
		b.set_meta("accent", hex)
		var col := Color.html(hex) if not hex.is_empty() else (Color.html(own) if not own.is_empty() else AppTheme.MUTED)
		var on := hex == now
		b.draw.connect(func() -> void:
			var c := b.size * 0.5
			if on:
				b.draw_circle(c, UI.s(14), AppTheme.TEXT, false, UI.s(2), true)
			b.draw_circle(c, UI.s(10), col, true, -1.0, true))
		b.pressed.connect(func() -> void: AppLooks.choose_accent(hex))
		row.add_child(b)
	var pick := UI.color_button(now if not now.is_empty() else "#c6d3db")
	pick.tooltip_text = tr("Any other colour")
	pick.custom_minimum_size = UI.sv(56, 30)
	# only when the picker closes: the window is built anew for the new colour
	pick.popup_closed.connect(func() -> void:
		var hex := "#" + pick.color.to_html(false)
		if hex != (now if not now.is_empty() else "#c6d3db"):
			AppLooks.choose_accent(hex))
	row.add_child(pick)
	if not listed:
		row.add_child(UI.muted(tr("own colour")))
	return row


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


## Translated sidebar title of a view (button text of the links: the user recognises the sidebar entry).
static func _view_title(id: String) -> String:
	return I18n.t(str(Views.get_def(id).get("title", id)))


func _link_row(icon_name: String, title: String, text: String, action: String, cb: Callable) -> Control:
	var info := UI.vbox([UI.label(title), UI.muted(text, true)], 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := UI.button(action, "arrow-right", cb)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ic := UI.icon_rect(icon_name, 18, AppTheme.ACCENT)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.hbox([ic, info, b], 12)


func _licenses() -> String:
	return "\n\n".join([
		"## " + tr("Licenses & credits"),
		tr("**Icons:** [Lucide](https://lucide.dev) – ISC License."),
		tr("**Engine:** [Godot Engine](https://godotengine.org) – MIT License."),
		tr("**Rule content** is not shipped with the app; it is loaded from external sources that you enable in the compendium. For the 5E sources (SRD 5.2.1):"),
		"> This work includes material from the System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of the Coast LLC, available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.",
		tr("Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast."),
		tr("Assets, maps and sounds from the marketplace are subject to the licenses of their creators; the origin is stored with every library entry."),
	])


func _change_workspace() -> void:
	UI.pick_file(self, func(path: String) -> void:
		if not Store.probe_writable(path):
			App.toast(tr("This folder is not writable. Please choose another location."), "error")
			return
		App.set_workspace(path)
		App.toast(tr("Workspace folder changed."), "success"), "dir", [], tr("Choose workspace folder"))

# ---------------------------------------------------------------- ffmpeg

func _update_ffmpeg() -> void:
	var setting := str(App.get_setting(VideoTools.SETTING_KEY, "")).strip_edges()
	var found := VideoTools.ffmpeg_path()
	_ff_reset.visible = not setting.is_empty()
	if found.is_empty():
		_ff_label.text = tr("ffmpeg not found")
		_ff_label.add_theme_color_override("font_color", AppTheme.WARNING)
		_ff_state.text = (tr("The chosen path does not contain ffmpeg: %s") % setting) if not setting.is_empty() \
			else tr("Video maps cannot be imported until ffmpeg is installed or chosen.")
	else:
		_ff_label.text = found
		_ff_label.remove_theme_color_override("font_color")
		_ff_state.text = tr("Chosen by you.") if not setting.is_empty() and (found == setting or found.get_base_dir() == setting) \
			else tr("Found automatically.")


func _choose_ffmpeg() -> void:
	UI.pick_file(self, func(path: String) -> void:
		App.set_setting(VideoTools.SETTING_KEY, path)
		VideoTools.refresh()
		_update_ffmpeg()
		if VideoTools.ffmpeg_path().is_empty():
			App.toast(tr("No ffmpeg program found at this location."), "warning")
		else:
			App.toast(tr("ffmpeg is ready for video maps."), "success"), "open", [], tr("Choose the ffmpeg program"))

# ---------------------------------------------------------------- backup

func _backup() -> void:
	var name := "Table Imp backup %s.zip" % Time.get_datetime_string_from_system(false, true).replace(":", "-")
	UI.pick_file(self, func(path: String) -> void:
		if path.get_extension().to_lower() != "zip":
			path += ".zip"
		_start_backup(path), "save", ["*.zip;ZIP"], tr("Save backup"), name)


func _start_backup(target: String) -> void:
	var src := App.workspace
	if target.begins_with(src.path_join("")):
		App.toast(tr("Please save the backup outside the workspace folder."), "warning")
		return
	_backup_btn.disabled = true
	_backup_state.visible = true
	_backup_state.text = tr("Creating backup …")
	Store.spawn(_zip_workspace.bind(src, target, self), "workspace backup")


## Worker thread: zips every file of the workspace except cache/ and temp files.
static func _zip_workspace(src: String, target: String, view: Object) -> void:
	var files := Store.walk(src)
	var zip := ZIPPacker.new()
	var err := zip.open(target)
	var count := 0
	if err == OK:
		var cache := src.path_join("cache") + "/"
		for f in files:
			if f.begins_with(cache) or f.ends_with(".tmp"):
				continue
			var fa := FileAccess.open(f, FileAccess.READ)
			if fa == null:
				continue
			err = zip.start_file(f.trim_prefix(src).trim_prefix("/"))
			if err != OK:
				break
			while fa.get_position() < fa.get_length():
				zip.write_file(fa.get_buffer(4 * 1024 * 1024))
			fa.close()
			zip.close_file()
			count += 1
		zip.close()
	if is_instance_valid(view):
		view.call_deferred("_backup_done", target, err, count)


func _backup_done(target: String, err: int, count: int) -> void:
	_backup_btn.disabled = false
	if err != OK:
		_backup_state.text = tr("Backup failed: %s") % error_string(err)
		App.toast(_backup_state.text, "error")
		return
	_backup_state.text = tr("Backup saved: %s (%d files)") % [target, count]
	App.toast(tr("Backup saved."), "success")
