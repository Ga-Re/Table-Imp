class_name SyncPanel
extends VBoxContainer
## "Sync" panel: sync targets (status, enable, sync now, edit), open conflicts, sync log
## and the auto-sync switches. Shown as a dialog through SyncPanel.open(owner).

## Width it asks for (logical px): the dialog needs it for its first frame, a page that has its own width sets it lower.
var min_w := 720.0:
	set(v):
		min_w = v
		_intro.custom_minimum_size.x = UI.s(v)
		_tabs.custom_minimum_size.x = UI.s(v)
## Only the colours of the design, no drawn frames (settings window). Set it before the panel is shown.
var plain := false
var _intro: Label
var _tabs: AppTabPages
var _target_box: VBoxContainer
var _sync_all: Button
var _add_btn: Button
var _status: Label
var _conflict_box: VBoxContainer
var _log_view: TextEdit


## Open the panel as a dialog. tab: "targets" | "conflicts" | "log"
static func open(owner: Node, tab: String = "") -> AcceptDialog:
	var panel := SyncPanel.new()
	var d := UI.dialog(owner, I18n.t("Sync##dialog title"), panel, Callable(), I18n.t("Close"), 780, 600)
	# not exclusive: the panel opens further dialogs (target editor, conflicts, confirmations) and
	# a window can only have one exclusive child at a time
	d.exclusive = false
	if tab == "conflicts" or (tab.is_empty() and not NotesSync.conflicts().is_empty()):
		panel._tabs.select("conflicts")
	elif tab == "log":
		panel._tabs.select("log")
	return d


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var intro := UI.muted(tr("Edit your notes on the go – in Obsidian, any Markdown app on your phone, Nextcloud, GitHub, Notion or Joplin – and sync them here. Changed notes travel in both directions; conflicting changes are never lost. Notes you drop into an “Inbox” folder on the go appear in the Notes inbox."), true)
	_intro = intro
	intro.custom_minimum_size.x = UI.s(min_w)   # wraps at the dialog width from the first frame (else the dialog opens huge)
	add_child(intro)
	_tabs = AppTabPages.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.custom_minimum_size = UI.sv(min_w, 430)
	add_child(_tabs)

	# ---- targets
	_status = UI.muted("")
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sync_all = UI.primary(tr("Sync all"), "refresh-cw", func() -> void: NotesSync.sync_now())
	var add := UI.button(tr("Add target"), "plus", func() -> void: SyncTargetDialog.open(self))
	_add_btn = add
	_target_box = UI.vbox([], 8)
	var auto_start := UI.toggle(tr("Sync when the app starts"), bool(App.get_setting(NotesSync.SETTING_ON_START, false)),
		func(on: bool) -> void: App.set_setting(NotesSync.SETTING_ON_START, on))
	var auto_focus := UI.toggle(tr("Sync when I return to the app"), bool(App.get_setting(NotesSync.SETTING_ON_FOCUS, false)),
		func(on: bool) -> void: App.set_setting(NotesSync.SETTING_ON_FOCUS, on))
	auto_focus.tooltip_text = tr("At most every two minutes, in the background.")
	style_switch(auto_start)
	style_switch(auto_focus)
	var targets_tab := UI.margin(UI.vbox([UI.hbox([_status, add, _sync_all]), UI.scroll(_target_box), UI.sep(), UI.flow([auto_start, auto_focus], 24)], 10), 10)
	_tabs.add_page("targets", tr("Targets"), "target", targets_tab)

	# ---- conflicts
	_conflict_box = UI.vbox([], 8)
	var conflicts_tab := UI.margin(UI.scroll(_conflict_box), 10)
	_tabs.add_page("conflicts", tr("Conflicts"), "triangle-alert", conflicts_tab)

	# ---- log
	_log_view = TextEdit.new()
	_log_view.editable = false
	_log_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_view.placeholder_text = tr("Nothing has been synced yet.")
	var clear := UI.button(tr("Clear log"), "trash-2", func() -> void: NotesSync.clear_log(), "Flat")
	clear.size_flags_horizontal = Control.SIZE_SHRINK_END
	var log_tab := UI.margin(UI.vbox([_log_view, clear], 6), 10)
	_tabs.add_page("log", tr("Log"), "history", log_tab)


func _ready() -> void:
	if plain:
		_intro.visible = false                  # the settings page says it behind its "?"
	NotesSync.targets_changed.connect(_refresh)
	NotesSync.conflicts_changed.connect(_refresh_conflicts)
	NotesSync.sync_started.connect(_refresh)
	NotesSync.sync_finished.connect(func(_r: Dictionary) -> void: _refresh())
	_refresh()
	_refresh_conflicts()


func _refresh() -> void:
	var busy := NotesSync.is_syncing()
	var list := NotesSync.targets()
	_sync_all.disabled = busy or NotesSync.enabled_count() == 0
	_sync_all.text = tr("Syncing …") if busy else tr("Sync all")
	_sync_all.visible = not list.is_empty()
	_add_btn.visible = not list.is_empty()          # the empty state has its own button
	_status.text = tr("Sync in progress …") if busy else ((tr("%d target set up") if list.size() == 1 else tr("%d targets set up")) % list.size() if not list.is_empty() else "")
	UI.clear(_target_box)
	if list.is_empty():
		var empty := UI.empty_state("cloud", tr("No sync target yet"), tr("The easiest way: a folder in iCloud Drive, Dropbox, Google Drive, OneDrive or an Obsidian vault – found automatically. Your notes live there as readable Markdown files, sorted by campaign, session and scene."), tr("Add target"), func() -> void: SyncTargetDialog.open(self))
		empty.custom_minimum_size.y = UI.s(280)
		_target_box.add_child(empty)
	for t in list:
		_target_box.add_child((AppDesign.plainly(_target_card.bind(t, busy)) if plain else _target_card(t, busy)) as Control)
	var text := "\n".join(NotesSync.log_lines())
	if _log_view.text != text:
		_log_view.text = text
		_log_view.scroll_vertical = float(_log_view.get_line_count())


func _target_card(t: Dictionary, busy: bool) -> Control:
	var info := NotesSync.provider_info(str(t["provider"]))
	var id := str(t["id"])
	if info.get("retired", false):
		return _retired_card(t, info, busy)
	var title_row := UI.hbox([UI.h3(str(t["name"]))], 8)
	var where := UI.muted("%s · %s%s" % [NotesSync.provider_title(str(t["provider"])), describe_location(t), describe_scope(t)])
	where.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	where.tooltip_text = where.text
	var res: Dictionary = t.get("last_result", {})
	var status := UI.label(tr("Never synced"), "Small")
	if not str(t.get("last_sync", "")).is_empty():
		status.text = "%s · %s" % [fmt_stamp(str(t["last_sync"])), res.get("summary", "")]
		if res.get("guard", false):
			status.text = "%s · %s" % [fmt_stamp(str(t["last_sync"])), tr("Safety stop – nothing was changed")]
			status.add_theme_color_override("font_color", AppTheme.WARNING)
		elif not res.get("ok", true):
			status.add_theme_color_override("font_color", AppTheme.DANGER)
		elif int(res.get("warnings", 0)) > 0:
			status.text += " · " + (tr("%d notice in the log") if int(res["warnings"]) == 1 else tr("%d notices in the log")) % int(res["warnings"])
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var texts := UI.vbox([title_row, where, status], 3)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var enabled := UI.toggle("", bool(t["enabled"]), func(on: bool) -> void: NotesSync.set_enabled(id, on))
	enabled.tooltip_text = tr("Include in “Sync all” and automatic sync")
	style_switch(enabled)
	var now := UI.button(tr("Sync now"), "refresh-cw", func() -> void: NotesSync.sync_now(id))
	now.disabled = busy
	var edit := UI.icon_button("pencil", tr("Edit"), func() -> void: SyncTargetDialog.open(self, NotesSync.get_target(id)))
	var remove := UI.icon_button("trash-2", tr("Remove target"), func() -> void:
		UI.confirm(self, tr("Remove sync target"), tr("“%s” will no longer be synced. The notes are kept on both sides.") % t["name"],
			func() -> void: NotesSync.remove_target(id), tr("Remove")))
	edit.disabled = busy
	remove.disabled = busy
	var icon := NotesSync.provider_icon(str(t["provider"]), 24, AppTheme.ACCENT if t["enabled"] else AppTheme.FAINT, not bool(t["enabled"]))
	icon.custom_minimum_size.x = UI.s(34)
	var row := UI.hbox([icon, texts, enabled, now], 8)
	var dir := str((t.get("config", {}) as Dictionary).get("path", ""))
	if not dir.is_empty() and (t["provider"] == "folder" or t["provider"] == "obsidian"):
		var show := UI.icon_button("folder-open", tr("Show folder in Finder"), func() -> void:
			if DirAccess.dir_exists_absolute(dir):
				UI.reveal(dir)
			else:
				App.toast(tr("Folder not reachable: %s") % dir, "warning"))
		show.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(show)
	row.add_child(edit)
	row.add_child(remove)
	for c: Control in [enabled, now, edit, remove]:
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var box := UI.vbox([row], 8)
	# notices of the provider for this target (e.g. Notion may not read user names), said once
	for n in res.get("notices", []):
		var note := UI.paragraph(str(n), "Small")
		note.add_theme_color_override("font_color", AppTheme.WARNING)
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ic := UI.icon_rect("info", 14, AppTheme.WARNING)
		ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		box.add_child(UI.hbox([ic, note], 6))
	var pics: Array = res.get("img_problems", [])
	if not pics.is_empty():
		box.add_child(picture_problems(pics))
	if t["provider"] == "folder" and not dir.is_empty() and NotesSync.in_obsidian_vault(dir):
		# a cloud-folder target inside a vault: offer the Obsidian setup (same folder, the sync state stays)
		var offer := UI.paragraph(tr("This folder lies in an Obsidian vault. As an Obsidian target its wiki pages look like in Table Imp and you get templates for new pages."), "Small")
		offer.add_theme_color_override("font_color", AppTheme.MUTED)
		offer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var convert := UI.button(tr("Set up as Obsidian target"), "book-open", func() -> void: ObsidianSetup.open(self, NotesSync.get_target(id)))
		convert.disabled = busy
		convert.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(UI.hbox([offer, convert], 10))
	if res.get("guard", false):
		# the summary of a guarded run is the engine's safety-stop message
		var detail := str(res.get("summary", ""))
		if detail.is_empty():
			detail = tr("Safety stop: a suspicious number of notes is missing on one side. Nothing was deleted. Check the folder or service.")
		var warn := UI.paragraph("%s %s" % [detail, tr("Only if the notes really should be deleted:")], "Small")
		warn.add_theme_color_override("font_color", AppTheme.WARNING)
		var force := UI.button(tr("Sync anyway"), "triangle-alert", func() -> void:
			UI.confirm(self, tr("Apply deletions?"), tr("The missing notes are moved to the trash on the other side."), func() -> void: NotesSync.sync_forced(id), I18n.t("Sync##verb")), "Danger")
		force.disabled = busy
		force.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(UI.hbox([warn, force], 10))
	var p := UI.panel(box, "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 12, 10))
	return p


## Pictures a target could not take or deliver (syncimg): a fold "N pictures not synced" listing note, picture and
## reason. The texts of those notes were synced anyway.
static func picture_problems(pics: Array) -> Control:
	var lines := UI.vbox([], 4)
	for p: Dictionary in pics:
		var name := UI.label("%s · %s" % [str(p.get("title", "")), str(p.get("name", ""))], "Small")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var why := UI.paragraph(str(p.get("error", "")), "Small")
		why.add_theme_color_override("font_color", AppTheme.MUTED)
		why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ic := UI.icon_rect("image", 14, AppTheme.WARNING)
		ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var col := UI.vbox([name, why], 1)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lines.add_child(UI.hbox([ic, col], 6))
	var hint := UI.paragraph(I18n.t("The text of these notes was synced; the pictures follow once the cause is fixed (smaller picture, other plan, server space)."), "Small")
	hint.add_theme_color_override("font_color", AppTheme.FAINT)
	lines.add_child(hint)
	var title := (I18n.t("%d picture not synced") if pics.size() == 1 else I18n.t("%d pictures not synced")) % pics.size()
	var f := UI.fold(title, lines, false)
	var head: Button = f.get_meta("header")
	head.add_theme_color_override("font_color", AppTheme.WARNING)
	head.add_theme_color_override("font_hover_color", AppTheme.WARNING)
	return f


## A target of a provider that is no longer offered (Apple Notes): switched off, explained, removable.
func _retired_card(t: Dictionary, info: Dictionary, busy: bool) -> Control:
	var id := str(t["id"])
	var badge := UI.label(tr("no longer offered"), "Small")
	badge.add_theme_color_override("font_color", AppTheme.WARNING)
	var name := UI.h3(str(t["name"]))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var text := UI.paragraph(I18n.t(str(info.get("text", ""))), "Small")
	text.add_theme_color_override("font_color", AppTheme.MUTED)
	var texts := UI.vbox([UI.hbox([name, badge], 8), text], 3)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var remove := UI.button(tr("Remove target"), "trash-2", func() -> void:
		UI.confirm(self, tr("Remove sync target"), tr("“%s” will no longer be synced. The notes are kept on both sides.") % t["name"],
			func() -> void: NotesSync.remove_target(id), tr("Remove")))
	remove.disabled = busy
	remove.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var icon := UI.icon_rect(str(info.get("icon", "file-text")), 24, AppTheme.FAINT)
	icon.custom_minimum_size.x = UI.s(34)
	icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var p := UI.panel(UI.hbox([icon, texts, remove], 8), "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 12, 10))
	return p


## Local ISO timestamp ("2026-12-07T21:13:05") -> "Today 21:13" / "Yesterday 21:13" / "2026-12-07 21:13"
## (German: "07.12.2026 21:13").
static func fmt_stamp(iso: String) -> String:
	if iso.length() < 16:
		return iso
	var day := iso.substr(0, 10)
	var time := iso.substr(11, 5)
	var today := Time.get_date_string_from_system()
	if day == today:
		return I18n.t("Today %s") % time
	var now := Time.get_unix_time_from_datetime_string(today)
	if day == Time.get_date_string_from_unix_time(int(now) - 86400):
		return I18n.t("Yesterday %s") % time
	# the translated pattern decides the order of year, month and day
	var date := I18n.t("{y}-{m}-{d}").format({"y": day.substr(0, 4), "m": day.substr(5, 2), "d": day.substr(8, 2)})
	return "%s %s" % [date, time]


## The switch look comes from the theme (AppTheme._checks, checkbox wave 12); only the pointer cursor is set.
static func style_switch(b: BaseButton) -> void:
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## Human-readable place a target syncs with.
static func describe_location(t: Dictionary) -> String:
	var cfg: Dictionary = t.get("config", {})
	match str(t.get("provider", "")):
		"folder", "obsidian":
			return shorten_path(str(cfg.get("path", "")))
		"notion":
			var ds := str(cfg.get("data_source_id", ""))
			return I18n.t("database …%s") % ds.right(6) if not ds.is_empty() else I18n.t("no database")
		"joplin":
			return I18n.t("notebook “%s”") % str(cfg.get("notebook", JoplinProvider.DEFAULT_NOTEBOOK))
		"webdav":
			var u := WebDavClient.parse_url(str(cfg.get("url", "")))
			if not u["ok"]:
				return I18n.t("no server")
			return "%s%s" % [u["host"], str(u["path"]).uri_file_decode().trim_suffix("/")]
		"github":
			var repo := GitHubProvider.normalize_repo(str(cfg.get("repo", "")))
			var where := repo if str(cfg.get("dir", "")).is_empty() else repo + "/" + str(cfg["dir"])
			return where if str(cfg.get("branch", "")).is_empty() else "%s @ %s" % [where, cfg["branch"]]
	return ""


static func describe_scope(t: Dictionary) -> String:
	var out := ""
	var cid := str(t.get("campaign", ""))
	if not cid.is_empty():
		out += " · " + I18n.t("only “%s”") % str(Campaigns.get_campaign(cid).get("name", I18n.t("deleted campaign")))
	if not str(t.get("tag", "")).is_empty():
		out += " · " + I18n.t("only #%s") % t["tag"]
	return out


static func shorten_path(path: String) -> String:
	var home := Platform.home()
	var p := path
	if not home.is_empty() and p.begins_with(home):
		p = "~" + p.substr(home.length())
	p = p.replace("~/Library/Mobile Documents/iCloud~md~obsidian/Documents", "Obsidian (iCloud)")
	p = p.replace("~/Library/Mobile Documents/com~apple~CloudDocs", "iCloud Drive")
	p = p.replace("~/Library/CloudStorage/", "")
	p = p.replace("~/iCloudDrive/iCloud~md~obsidian", "Obsidian (iCloud)").replace("~/iCloudDrive", "iCloud Drive")
	return p if not p.is_empty() else I18n.t("no folder")


func _refresh_conflicts() -> void:
	var list := NotesSync.conflicts()
	_tabs.tabs.set_badge("conflicts", str(list.size()) if not list.is_empty() else "")
	UI.clear(_conflict_box)
	if list.is_empty():
		var empty := UI.empty_state("circle-check", tr("No conflicts"), tr("When a note was changed differently here and on the go and cannot be merged automatically, it shows up here."))
		empty.custom_minimum_size.y = UI.s(280)
		_conflict_box.add_child(empty)
		return
	for c in list:
		var tid := str(c["target_id"])
		var nid := str(c["note_id"])
		var texts := UI.vbox([UI.h3(str(c["title"])), UI.muted(tr("%s · detected %s") % [c["target_name"], fmt_stamp(str(c["detected"]))])], 2)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var solve := UI.primary(tr("Resolve …"), "", func() -> void: SyncConflictDialog.open(self, tid, nid))
		solve.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var p := UI.panel(UI.hbox([UI.icon_rect("triangle-alert", 22, AppTheme.WARNING), texts, solve], 10), "Card")
		p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 12, 10))
		_conflict_box.add_child(p)
