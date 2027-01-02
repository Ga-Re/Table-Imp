class_name SettingsStoragePage
extends SettingsPage
## Storage & backup: the workspace folder, a ZIP backup of it, and ffmpeg for animated maps.

var _folder: Control
var _backup_btn: Button
var _backup_row: Control
var _ff_row: Control
var _ff_reset: Button
var _backup_text := ""


func build() -> void:
	_folder = SettingsKit.buttons(I18n.t("Folder##workspace"), App.workspace, [
		UI.button(tr("Show in Finder"), "external-link", func() -> void: UI.reveal(App.workspace)),
		UI.button(tr("Change folder …"), "folder-open", _change_workspace)],
		tr("All campaigns, maps, assets and notes are stored as ordinary files (JSON, Markdown, images, audio) in this folder. You can place it in iCloud Drive, Dropbox or similar, or include it in your backups."))
	_folder.name = "Workspace"
	_backup_btn = UI.button(tr("Back up now …"), "archive", _backup)
	_backup_row = SettingsKit.buttons(tr("Backup"), _backup_text if not _backup_text.is_empty() else tr("Writes the whole folder into a ZIP file."), [_backup_btn],
		tr("Backup: copying the whole folder (e.g. with Time Machine) is a complete backup. “Back up now” writes a ZIP archive of the folder without the cache. Damaged data files are never overwritten silently: a copy named “….corrupt-<date>” is kept next to them."))
	add_child(SettingsKit.section(tr("Workspace folder"), [_folder, _backup_row]))
	_ff_reset = UI.button(tr("Detect automatically"), "rotate-ccw", func() -> void:
		App.set_setting(VideoTools.SETTING_KEY, "")
		VideoTools.refresh()
		_update_ffmpeg())
	_ff_row = SettingsKit.wide("ffmpeg", "", UI.flow([
		UI.button(tr("Choose ffmpeg …"), "folder-open", _choose_ffmpeg), _ff_reset,
		UI.button(tr("Check again"), "refresh-cw", func() -> void:
			VideoTools.refresh()
			_update_ffmpeg())], 8),
		tr("Animated maps (MP4, WebM, MOV …) are converted once with ffmpeg when they are imported. ffmpeg is optional and not part of Table Imp; install it with a command in the Terminal (“winget install Gyan.FFmpeg”) or choose an existing ffmpeg program here.") if Platform.windows() else
		tr("Animated maps (MP4, WebM, MOV …) are converted once with ffmpeg when they are imported. ffmpeg is optional and not part of Table Imp; on a Mac install it with Homebrew (Terminal: “brew install ffmpeg”) or choose an existing ffmpeg program here."))
	add_child(SettingsKit.section(tr("Video maps"), [_ff_row]))
	_update_ffmpeg()
	if not App.workspace_changed.is_connected(_show_folder):
		App.workspace_changed.connect(_show_folder)


func _show_folder() -> void:
	SettingsKit.set_hint(_folder, App.workspace)


## A running sync writes into the open workspace: the folder stays until it is done.
func _workspace_busy() -> bool:
	if NotesSync.is_syncing():
		App.toast(tr("A sync is running. Please change the workspace folder when it is finished."), "warning")
		return true
	return false


func _change_workspace() -> void:
	if _workspace_busy():
		return
	UI.pick_file(self, func(path: String) -> void:
		if not Store.probe_writable(path):
			App.toast(tr("This folder is not writable. Please choose another location."), "error")
			return
		if _workspace_busy():              # one may have started while the dialog was open
			return
		App.set_workspace(path)
		App.toast(tr("Workspace folder changed."), "success"), "dir", [], tr("Choose workspace folder"))

# ---------------------------------------------------------------- ffmpeg

func _update_ffmpeg() -> void:
	var setting := str(App.get_setting(VideoTools.SETTING_KEY, "")).strip_edges()
	var found := VideoTools.ffmpeg_path()
	var hint: Label = _ff_row.get_meta("hint")
	_ff_reset.visible = not setting.is_empty()
	if found.is_empty():
		SettingsKit.set_hint(_ff_row, tr("ffmpeg not found") + ". " + ((tr("The chosen path does not contain ffmpeg: %s") % setting) if not setting.is_empty() \
			else tr("Video maps cannot be imported until ffmpeg is installed or chosen.")))
		hint.add_theme_color_override("font_color", AppTheme.WARNING)
	else:
		SettingsKit.set_hint(_ff_row, "%s · %s" % [found, tr("Chosen by you.") if not setting.is_empty() and (found == setting or found.get_base_dir() == setting) \
			else tr("Found automatically.")])
		hint.remove_theme_color_override("font_color")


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
	_say_backup(tr("Creating backup …"))
	Store.spawn(zip_workspace.bind(src, target, self), "workspace backup")


## Worker thread: zips every file of the workspace except cache/ and temp files. Quitting stops it; an older backup of
## that name stays until the new one is complete (SafeZip).
static func zip_workspace(src: String, target: String, view: Object) -> void:
	var zip := SafeZip.new()
	zip.stop_on_quit = true
	if zip.open(target) == OK:
		var cache := src.path_join("cache") + "/"
		for f in Store.walk(src):
			if f.begins_with(cache) or f.ends_with(".tmp"):
				continue
			zip.add_file(f.trim_prefix(src).trim_prefix("/"), f)
			if zip.error != OK:
				break
	var err := zip.finish()
	if is_instance_valid(view):
		view.call_deferred("_backup_done", target, err, zip.count, zip.skipped)


func _backup_done(target: String, err: int, count: int, skipped: PackedStringArray = PackedStringArray()) -> void:
	_backup_btn.disabled = false
	if err != OK:
		_say_backup(tr("Backup failed: %s") % error_string(err))
		App.toast(_backup_text, "error")
		return
	if not skipped.is_empty():
		var names := ", ".join(skipped.slice(0, 5)) + (" …" if skipped.size() > 5 else "")
		_say_backup(tr("Backup saved, but incomplete: %s (%d files). %d files could not be read: %s") % [target, count, skipped.size(), names])
		App.toast(tr("The backup is incomplete: %d files could not be read.") % skipped.size(), "warning")
		return
	_say_backup(tr("Backup saved: %s (%d files)") % [target, count])
	App.toast(tr("Backup saved."), "success")


func _say_backup(text: String) -> void:
	_backup_text = text
	SettingsKit.set_hint(_backup_row, text)
