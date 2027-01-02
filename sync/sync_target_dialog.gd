class_name SyncTargetDialog
extends VBoxContainer
## Add / edit wizard for a sync target: step 1 picks the provider (new targets only), step 2 is the
## provider-specific form with a connection test.

const LOCATION_KEYS := ["path", "data_source_id", "notebook", "mode", "folder", "port", "url", "user", "repo", "branch", "dir"]

var _dialog: AcceptDialog
var _target: Dictionary = {}             # existing target when editing
var _provider := ""
var _picker: Control
var _form: VBoxContainer
var _name: LineEdit
var _campaign: OptionButton
var _fields: Dictionary = {}             # config key -> Control
var _hint: VBoxContainer
var _test_label: Label
var _test_btn: Button
var _name_touched := false
var _presets: VBoxContainer
var _tls_cert := ""                      # WebDAV: PEM of a certificate the user trusts (self-signed server)
var _cert_box: VBoxContainer
var _cert_fold: Control                  # WebDAV: "Self-signed certificate" fold
var _help_fold: Control                  # WebDAV: "Where do I find the address?" fold
var _scroll: ScrollContainer             # holds _form: caps the dialog height (see MAX_H)
var _resize_due := false                 # a window resize is scheduled after a fold animation

## Highest dialog content (logical px) at the minimum window (1100×680): with the title bar, the button row and the
## margins the dialog stays inside the window. A longer form (German, open folds) scrolls; a taller window allows more.
const MAX_H := 575.0


## target = {} adds a new target; otherwise edits the given one. provider preselects step 2.
static func open(owner: Node, target: Dictionary = {}, provider: String = "") -> AcceptDialog:
	if str(target.get("provider", provider)) == "obsidian":
		return ObsidianSetup.open(owner, target)             # Obsidian has its own setup
	var content := SyncTargetDialog.new()
	content._target = target.duplicate(true)
	content._dialog = UI.dialog(owner, I18n.t("Edit sync target") if not target.is_empty() else I18n.t("Add sync target"), content, content._on_ok, I18n.t("Save"), 660, 0)
	content._start(str(target.get("provider", provider)))
	return content._dialog


## Height cap for the dialog content (px): MAX_H at the minimum window, more when the app window is taller.
func max_height() -> float:
	var host_h := 0.0
	var w := _dialog.get_parent() as Window if _dialog != null and is_instance_valid(_dialog) else null
	if w != null:
		host_h = float(w.size.y)
	return maxf(UI.s(MAX_H), host_h - UI.s(140))


## The form scrolls when the whole content would be higher than max_height(); head, test row and the keychain line
## stay visible.
func _fit_scroll() -> void:
	if _scroll == null or not is_instance_valid(_scroll) or _form == null or not is_instance_valid(_form):
		return
	var form_h := _form.get_combined_minimum_size().y
	var others := get_combined_minimum_size().y - _scroll.get_combined_minimum_size().y
	_scroll.custom_minimum_size.y = clampf(form_h, 0.0, maxf(UI.s(160), max_height() - others))
	# the native window follows the content once a fold animation has settled (it would not shrink by itself)
	if not _resize_due and _dialog != null and is_instance_valid(_dialog) and is_inside_tree():
		_resize_due = true
		get_tree().create_timer(0.3).timeout.connect(func() -> void:
			_resize_due = false
			if is_instance_valid(_dialog):
				_dialog.reset_size())


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size.x = UI.s(620)


func _start(provider: String) -> void:
	if provider.is_empty():
		_show_picker()
	else:
		_show_form(provider)

# ================================================================ step 1: provider

func _show_picker() -> void:
	UI.clear(self)
	_provider = ""
	_fields.clear()
	_set_ok(false)
	_picker = UI.vbox([UI.muted(tr("What should your notes be synced with?"), true)], 8)
	for p in NotesSync.PROVIDERS:
		_picker.add_child(_provider_card(NotesSync.provider_title(str(p["id"])), str(p["icon"]) if str(p["id"]) != "obsidian" else "@obsidian", NotesSync.provider_text(str(p["id"])), bool(p["limited"]), _show_form.bind(str(p["id"]))))
	add_child(_picker)
	_fit()


func _provider_card(title: String, icon_name: String, text: String, limited: bool, action: Callable) -> Control:
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size.y = UI.s(66)
	b.pressed.connect(action)
	var head := UI.hbox([UI.h3(title)], 8)
	if limited:
		var badge := UI.label(tr("limited"), "Small")
		badge.add_theme_color_override("font_color", AppTheme.WARNING)
		head.add_child(badge)
	var desc := UI.paragraph(text, "Small")
	var pic: Control = ObsidianLogo.rect(26) if icon_name == "@obsidian" else UI.icon_rect(icon_name, 24, AppTheme.ACCENT if icon_name != "circle-x" else AppTheme.FAINT)
	pic.custom_minimum_size.x = UI.s(24)
	var row := UI.hbox([pic, UI.vbox([head, desc], 2), UI.icon_rect("chevron-right", 16, AppTheme.FAINT)], 14)
	(row.get_child(1) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(row, 0, 12, 8)
	for c: Control in [row, m, head, desc]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(m))
	# integrate (wave 7): a Button ignores its children's size — grow with a description that wraps to 3+ lines
	m.minimum_size_changed.connect(func() -> void:
		b.custom_minimum_size.y = maxf(UI.s(66), m.get_combined_minimum_size().y))
	var p := UI.panel(b, "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 0, 0))
	return p


# ================================================================ step 2: form

func _show_form(provider: String) -> void:
	if provider == "obsidian":
		# its own setup dialog takes over; this one closes
		var host: Node = _dialog.get_parent() if _dialog != null and is_instance_valid(_dialog) else null
		if _dialog != null and is_instance_valid(_dialog):
			_dialog.hide()
			_dialog.queue_free()
		if host != null:
			ObsidianSetup.open(host)
		return
	UI.clear(self)
	_provider = provider
	_fields.clear()
	var info := NotesSync.provider_info(provider)
	var cfg: Dictionary = _target.get("config", {})
	var editing := not _target.is_empty()

	var head := UI.hbox([UI.icon_rect(str(info.get("icon", "cloud")), 22, AppTheme.ACCENT), UI.h2(NotesSync.provider_title(provider))], 10)
	if info.get("limited", false):
		var badge := UI.label(tr("limited"), "Small")
		badge.add_theme_color_override("font_color", AppTheme.WARNING)
		head.add_child(badge)
	head.add_child(UI.spacer())
	if not editing:
		head.add_child(UI.button(tr("Other provider"), "arrow-left", _show_picker, "Flat"))
	add_child(head)
	add_child(UI.muted(NotesSync.provider_text(provider), true))
	var folder_text := NotesSync.folder_info(provider)
	if not folder_text.is_empty():
		var fl := UI.muted(folder_text, true)
		fl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fi := UI.icon_rect("folder", 15, AppTheme.MUTED)
		fi.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		add_child(UI.hbox([fi, fl], 8))

	_form = UI.vbox([], 8)
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.add_child(_form)
	SoftEdge.on(_scroll)
	add_child(_scroll)
	_form.minimum_size_changed.connect(_fit_scroll)
	if not minimum_size_changed.is_connected(_fit_scroll):
		minimum_size_changed.connect(_fit_scroll)
	_name = UI.line_edit(tr("Target name"), str(_target.get("name", "")), func(_t: String) -> void:
		_name_touched = true
		_validate())
	_name_touched = editing
	_form.add_child(UI.form_row(tr("Name"), _name, 130))
	match provider:
		"folder":
			_build_folder(cfg)
		"webdav":
			_build_webdav(cfg)
		"github":
			_build_github(cfg)
		"notion":
			_build_notion(cfg)
		"joplin":
			_build_joplin(cfg)
		"legendkeeper":
			_build_legendkeeper(cfg)

	var camps: Array = [[tr("All notes"), ""]]
	for c in Campaigns.list_campaigns():
		camps.append([tr("Only campaign “%s”") % c["name"], c["id"]])
	_campaign = UI.option(camps, str(_target.get("campaign", "")))
	_campaign.tooltip_text = tr("Which notes are sent to this target. Notes that are already synced stay synced.")
	_form.add_child(UI.form_row(tr("Scope"), _campaign, 130))

	_test_label = UI.paragraph("", "Small")
	_test_btn = UI.button(tr("Test connection"), "activity", _test)
	_test_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_child(UI.hbox([_test_btn, _test_label], 10))
	if SyncSecrets.uses_secrets(provider):
		add_child(UI.muted(SyncSecrets.storage_text(), true))
	if not _name_touched:
		_name.text = _default_name()
	_validate()
	_fit()


func _secret(key: String, value: String, placeholder: String) -> LineEdit:
	var e := UI.line_edit(placeholder, value, func(_t: String) -> void: _validate())
	e.secret = true
	_fields[key] = e
	return e


func _text(key: String, value: String, placeholder: String) -> LineEdit:
	var e := UI.line_edit(placeholder, value, func(_t: String) -> void: _validate())
	_fields[key] = e
	return e


func _path_row(key: String, value: String, placeholder: String, on_change: Callable) -> Control:
	var e := UI.line_edit(placeholder, value, func(_t: String) -> void: on_change.call())
	_fields[key] = e
	var pick := UI.button(tr("Choose …"), "folder-open", func() -> void:
		UI.pick_file(self, func(dir: String) -> void:
			e.text = dir
			on_change.call(), "dir", [], tr("Choose folder")))
	return UI.hbox([e, pick])


func _build_folder(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Folder"), _path_row("path", str(cfg.get("path", "")), tr("/path/to/folder"), _on_path_changed), 130))
	var found := NotesSync.suggested_folders()
	if _target.is_empty():
		_presets = UI.vbox([], 4)
		if found.is_empty():
			_presets.add_child(UI.muted(tr("No cloud folder found on this computer (iCloud Drive, Dropbox, Google Drive, OneDrive, Box, Syncthing, Nextcloud). Choose any folder that is synced to your phone."), true))
		for s in found:
			_presets.add_child(_preset_row(s))
		_form.add_child(UI.form_row(tr("Found on this computer"), _presets, 130))
	_hint = UI.vbox([], 6)
	_form.add_child(_hint)
	_form.add_child(UI.muted(tr("Folder layout: <Campaign>/Sessions/S03 - Title/Scenes/…, <Campaign>/Notes/…, <Campaign>/Inbox/ and a general Inbox folder. New Markdown files you drop there on the go land in the inbox."), true))
	_on_path_changed.call_deferred()


## One detected cloud folder: name, suggested path, the mobile-app hint; a click selects it and runs the
## write / read check right away.
func _preset_row(s: Dictionary) -> Control:
	var path := str(s["path"])
	var name := UI.label(str(s["label"]), "Small")
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.add_theme_color_override("font_color", AppTheme.TEXT)
	var hint := UI.label(CloudFolders.hint(str(s["kind"])), "Small")
	hint.add_theme_color_override("font_color", AppTheme.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.custom_minimum_size.x = UI.s(300)
	var texts := UI.vbox([name, hint], 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ic := UI.icon_rect(CloudFolders.icon(str(s["kind"])), 18, AppTheme.ACCENT)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var row := UI.hbox([ic, texts], 10)
	# a container (not a Button with a full-rect child) so that the wrapped hint gets its real height
	var card := PanelContainer.new()
	var normal := AppTheme.sb(Color(1, 1, 1, 0.0), 6, Color.TRANSPARENT, 0, 8, 5)
	var hover := AppTheme.sb(Color(1, 1, 1, 0.06), 6, Color.TRANSPARENT, 0, 8, 5)
	card.add_theme_stylebox_override("panel", normal)
	card.add_child(row)
	card.tooltip_text = path
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for c: Control in [row, texts, name, hint, ic]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.mouse_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", hover))
	card.mouse_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", normal))
	card.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			(_fields["path"] as LineEdit).text = path
			_on_path_changed()
			if _problem().is_empty():
				_test())
	return card


func _on_path_changed() -> void:
	_validate()
	if _hint == null or not is_instance_valid(_hint) or not _fields.has("path"):
		return
	UI.clear(_hint)
	var path := (_fields["path"] as LineEdit).text.strip_edges()
	if not _name_touched:
		_name.text = _default_name()
	if path.is_empty():
		return
	var exists := DirAccess.dir_exists_absolute(path)
	if exists and DirAccess.dir_exists_absolute(path.path_join(".obsidian")):
		var note := UI.paragraph(tr("This is an entire Obsidian vault: every Markdown file in it would become a note in Table Imp. A dedicated sub-folder in the vault is recommended."), "Small")
		note.add_theme_color_override("font_color", AppTheme.WARNING)
		_hint.add_child(note)
		var sub := UI.button(tr("Use sub-folder “Table Imp”"), "folder-plus", func() -> void:
			(_fields["path"] as LineEdit).text = path.path_join("Table Imp")
			_on_path_changed())
		sub.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_hint.add_child(sub)
	elif NotesSync.in_obsidian_vault(path):
		_hint.add_child(_info_line("circle-check", AppTheme.SUCCESS, tr("Inside an Obsidian vault – “Open in Obsidian” takes you straight to a note there.")))
	if not exists:
		if DirAccess.dir_exists_absolute(path.get_base_dir()):
			_hint.add_child(_info_line("info", AppTheme.INFO, tr("The folder is created when you save.")))
		else:
			_hint.add_child(_info_line("triangle-alert", AppTheme.WARNING, tr("The parent folder does not exist (drive not connected?).")))
	if path.contains("/Library/CloudStorage/GoogleDrive"):
		_hint.add_child(_info_line("info", AppTheme.INFO, tr("Google Drive: mark the folder as “Available offline” so that all files can be read.")))
	_fit()


func _info_line(icon_name: String, color: Color, text: String) -> Control:
	var ic := UI.icon_rect(icon_name, 15, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.hbox([ic, UI.paragraph(text, "Small")], 8)


func _build_notion(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Integration token"), _secret("token", str(cfg.get("token", "")), "ntn_… / secret_…"), 130))
	_form.add_child(UI.form_row(tr("Database"), _text("data_source_id", str(cfg.get("data_source_id", "")), tr("Link or ID of the database / data source")), 130))
	_form.add_child(UI.muted(tr("How to set it up:\n1. Create an internal integration at notion.so/profile/integrations and copy its token. Under Capabilities also turn on “Read user information without email addresses” – otherwise mentioned people appear as “@user” here (in Notion they stay mentions).\n2. In Notion, open a database for your notes → ··· → Connections → add the integration.\n3. Paste the database link here and test the connection.\n\nEach note becomes a page of the database. Notion reformats some Markdown; very large pages or unsupported blocks are skipped rather than damaged. Notion has no superscript / subscript: a <sup> / <sub> typed in Notion arrives here as superscript / subscript (typed in Table Imp it stays text). Recommended: one database per campaign (scope)."), true))


func _build_joplin(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Token"), _secret("token", str(cfg.get("token", "")), tr("Web Clipper token")), 130))
	_form.add_child(UI.form_row(tr("Notebook"), _text("notebook", str(cfg.get("notebook", JoplinProvider.DEFAULT_NOTEBOOK)), JoplinProvider.DEFAULT_NOTEBOOK), 130))
	_form.add_child(UI.muted(tr("Joplin has to be running on this computer. In Joplin, enable the service under Settings → Web Clipper and copy the token from the advanced options. The notebook is created if needed; Joplin itself syncs with your devices on the go."), true))


func _build_legendkeeper(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Project"), _text("project", str(cfg.get("project", "")), tr("Link or ID of the LegendKeeper project")), 130))
	_form.add_child(UI.form_row(tr("API key"), _secret("token", str(cfg.get("token", "")), tr("Project API key")), 130))
	var maps := UI.check(tr("Send world maps with their places as pins"), bool(cfg.get("maps", true)), func(_on: bool) -> void: _validate())
	maps.tooltip_text = tr("Each world map of the campaign's world (or of all worlds) becomes a map page in LegendKeeper; every place is a pin that leads to its page. Pins set, moved or deleted there change the places here.")
	_fields["maps"] = maps
	_form.add_child(UI.form_row("", maps, 130))
	_form.add_child(UI.muted(tr("How to set it up:\n1. The project owner needs a paid LegendKeeper plan (a trial does not count).\n2. In LegendKeeper open the project → Project settings → Developers → API keys and create a key with the role Admin. Copy it, it is shown only once.\n3. Paste the key and the link of the project here and test the connection.\n\nEvery note becomes a page; folders become pages with sub-pages. Wiki fields and relations appear in the page's field bar, the Table Imp details in a hidden field only admins see. GM boxes become secret blocks. Content LegendKeeper has and Markdown has not (embeds, meters, layouts …) is kept as a placeholder and never lost. Recommended: one project per campaign (scope)."), true))


func _build_webdav(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Server address"), _text("url", str(cfg.get("url", "")), "https://cloud.example.com/remote.php/dav/files/NAME/Table Imp"), 130))
	_form.add_child(UI.form_row(tr("User name"), _text("user", str(cfg.get("user", "")), tr("Login name")), 130))
	_form.add_child(UI.form_row(tr("Password"), _secret("token", str(cfg.get("token", "")), tr("App password recommended")), 130))
	_tls_cert = str(cfg.get("tls_cert", ""))
	_cert_box = UI.vbox([], 6)
	# accordion: opening the certificate fold closes the help and vice versa, so the form fits the minimum window
	_cert_fold = UI.fold(tr("Self-signed certificate"), _cert_box, not _tls_cert.strip_edges().is_empty(), func(open: bool) -> void:
		if open:
			_set_fold(_help_fold, false)
		_fit())
	_form.add_child(_cert_fold)
	_fill_cert_box()
	# the long help folds away (collapsed when editing a working target) so the form fits the minimum window
	var help := UI.muted(tr("The address of a folder on the server (it is created if missing). Nextcloud / ownCloud: Files → Settings (bottom left) shows the WebDAV address; add a folder name, e.g. “…/files/NAME/Table Imp”. Synology: enable WebDAV Server, address https://NAS:5006/<shared folder>. Koofr: https://app.koofr.net/dav/Koofr. Use an app password (Nextcloud: Settings → Security), not your main password.\n\nThe test writes, reads and deletes a small hidden file. Only https is allowed, except for servers in your home network."), true)
	_help_fold = UI.fold(tr("Where do I find the address?"), help, _target.is_empty() and _tls_cert.strip_edges().is_empty(), func(open: bool) -> void:
		if open and _tls_cert.strip_edges().is_empty():
			_set_fold(_cert_fold, false)
		_fit())
	_form.add_child(_help_fold)


## Opens / closes a UI.fold section (animated) as if its header was clicked.
func _set_fold(fold: Control, open: bool) -> void:
	if fold == null or not is_instance_valid(fold) or not fold.has_meta("collapsible"):
		return
	var c: Variant = fold.get_meta("collapsible")
	if c == null or bool(c.is_expanded()) == open:
		return
	c.expanded = open
	if fold.has_meta("header"):
		(fold.get_meta("header") as Button).icon = UI.icon("chevron-down" if open else "chevron-right", 16, AppTheme.MUTED)


## WebDAV: the certificate the user trusts for a server with a self-signed certificate (NAS in the home network).
## It is the only trust anchor for this target; the server name is still checked. Certificates are public: stored
## in the target configuration, not in the keychain.
func _fill_cert_box() -> void:
	if _cert_box == null or not is_instance_valid(_cert_box):
		return
	UI.clear(_cert_box)
	var info := WebDavProvider.cert_info(_tls_cert)
	if _tls_cert.strip_edges().is_empty():
		_cert_box.add_child(UI.paragraph(tr("For a server with a self-signed certificate (e.g. a NAS): choose its certificate file (.pem / .crt). Only this certificate is then trusted for this target; the server name is still checked."), "Small"))
	elif info.is_empty():
		_cert_box.add_child(_info_line("triangle-alert", AppTheme.WARNING, tr("The chosen file is not a readable certificate (PEM format expected).")))
	else:
		var line := _info_line("shield", AppTheme.SUCCESS, tr("Trusted certificate: %s") % (info.substr(0, 8 + 3 * 10 - 1) + " …"))
		line.tooltip_text = info
		_cert_box.add_child(line)
	var pick := UI.button(tr("Choose certificate …"), "file", func() -> void:
		UI.pick_file(self, func(path: String) -> void:
			_tls_cert = FileAccess.get_file_as_string(path)
			_fill_cert_box()
			_validate(), "open", ["*.pem, *.crt, *.cer ; " + tr("Certificates")], tr("Choose certificate")))
	var row := UI.hbox([pick], 8)
	if not _tls_cert.strip_edges().is_empty():
		row.add_child(UI.button(tr("Remove"), "x", func() -> void:
			_tls_cert = ""
			_fill_cert_box()
			_validate(), "Flat"))
	_cert_box.add_child(row)
	_fit()


func _build_github(cfg: Dictionary) -> void:
	_form.add_child(UI.form_row(tr("Repository"), _text("repo", str(cfg.get("repo", "")), tr("owner/name or link")), 130))
	_form.add_child(UI.form_row(tr("Branch"), _text("branch", str(cfg.get("branch", "")), tr("empty = default branch")), 130))
	_form.add_child(UI.form_row(tr("Folder in the repository"), _text("dir", str(cfg.get("dir", "")), tr("empty = whole repository")), 130))
	_form.add_child(UI.form_row(tr("Access token"), _secret("token", str(cfg.get("token", "")), "github_pat_…"), 130))
	if str(cfg.get("token", "")).is_empty() and GitHubAccount.connected():
		_offer_account.call_deferred()
	_form.add_child(UI.muted(tr("How to set it up:\n1. Create a PRIVATE repository for your notes on github.com.\n2. Settings → Developer settings → Fine-grained tokens → Generate: “Only select repositories” = that repository, permission “Contents: Read and write”.\n3. Paste the token and the repository here and test the connection.\n\nEach sync run becomes one commit. On the go, edit the Markdown files on github.com / github.dev or with Working Copy (iOS) or GitJournal."), true))


## The app is connected to GitHub (Settings → Developer): ask whether that token should be used here too.
func _offer_account() -> void:
	if not is_inside_tree() or not _fields.has("token"):
		return
	var kind := tr("A classic token only reaches public repositories, so it does not work for a private notes repository.") if GitHubAccount.kind() == "classic" \
		else tr("A fine-grained token works when it may write to the notes repository.")
	UI.confirm(self, tr("Use the GitHub connection?"), tr("Table Imp is connected to GitHub as %s. Use that token for the notes too?") % ("@" + GitHubAccount.login()) + "\n\n" + kind,
		func() -> void:
			if _fields.has("token") and is_instance_valid(_fields["token"]):
				(_fields["token"] as LineEdit).text = GitHubAccount.token()
				_validate(), tr("Use it"))


# ================================================================ data

func _default_name() -> String:
	match _provider:
		"folder":
			var path := (_fields["path"] as LineEdit).text.strip_edges() if _fields.has("path") else ""
			if path.contains("iCloud~md~obsidian") or (not path.is_empty() and NotesSync.in_obsidian_vault(path)):
				return "Obsidian"
			if path.contains("com~apple~CloudDocs"):
				return "iCloud Drive"
			if path.contains("Dropbox"):
				return "Dropbox"
			if path.contains("GoogleDrive"):
				return "Google Drive"
			if path.contains("OneDrive"):
				return "OneDrive"
			for s in NotesSync.suggested_folders():
				if not path.is_empty() and path.begins_with(str(s["root"])):
					return str(s["label"]).get_slice(":", 0)
			return path.get_file() if not path.is_empty() else tr("Folder")
		"webdav":
			var url := (_fields["url"] as LineEdit).text.strip_edges() if _fields.has("url") else ""
			var u := WebDavClient.parse_url(url)
			if u["ok"]:
				if str(u["host"]).contains("koofr"):
					return "Koofr"
				if str(u["path"]).contains("/remote.php/"):
					return "Nextcloud"
				return str(u["host"])
		"github":
			var repo := GitHubProvider.normalize_repo((_fields["repo"] as LineEdit).text if _fields.has("repo") else "")
			if not repo.is_empty():
				return "GitHub " + repo.get_slice("/", 1)
	return NotesSync.provider_title(_provider)


func _config() -> Dictionary:
	var cfg: Dictionary = (_target.get("config", {}) as Dictionary).duplicate(true)
	for key in _fields:
		var c: Control = _fields[key]
		if c is LineEdit:
			cfg[key] = (c as LineEdit).text.strip_edges()
		elif c is OptionButton:
			cfg[key] = UI.option_value(c)
		elif c is BaseButton:
			cfg[key] = (c as BaseButton).button_pressed
	if _provider == "webdav":
		NotesSync.clean_webdav_config(cfg, true)       # "user:password@" never stays in the stored address
		if _tls_cert.strip_edges().is_empty():
			cfg.erase("tls_cert")
		else:
			cfg["tls_cert"] = _tls_cert.strip_edges() + "\n"
	return cfg


func _problem() -> String:
	if _provider.is_empty():
		return tr("Choose a provider.")
	var cfg := _config()
	if _name.text.strip_edges().is_empty():
		return tr("Please enter a name.")
	match _provider:
		"folder":
			if str(cfg.get("path", "")).is_empty():
				return tr("Please choose a folder.")
			if not str(cfg["path"]).is_absolute_path():
				return tr("Please enter a full path.")
			if str(cfg["path"]).begins_with(App.workspace):
				return tr("The sync folder must not be inside the Table Imp workspace.")
		"notion":
			if str(cfg.get("token", "")).is_empty() or str(cfg.get("data_source_id", "")).is_empty():
				return tr("Token and database are required.")
		"joplin":
			if str(cfg.get("token", "")).is_empty():
				return tr("The Web Clipper token is required.")
		"webdav":
			if str(cfg.get("url", "")).is_empty() or str(cfg.get("user", "")).is_empty() or str(cfg.get("token", "")).is_empty():
				return tr("Address, user name and password are required.")
			var p := WebDavProvider.new(cfg).config_problem()
			if not p.is_empty():
				return p
		"legendkeeper":
			if LegendKeeperProvider.project_id(str(cfg.get("project", ""))).is_empty():
				return tr("Please enter the link or the ID of the LegendKeeper project.")
			if str(cfg.get("token", "")).is_empty():
				return tr("Please enter the API key.")
		"github":
			if GitHubProvider.normalize_repo(str(cfg.get("repo", ""))).is_empty():
				return tr("Please enter the repository as owner/name.")
			if str(cfg.get("token", "")).is_empty():
				return tr("Please enter the access token.")
	return ""


func _validate() -> void:
	if _name == null or not is_instance_valid(_name):
		return
	if not _name_touched and (_provider == "webdav" or _provider == "github"):
		_name.text = _default_name()             # follows the address / repository until the user names it
	var problem := _problem()
	_set_ok(problem.is_empty())
	if _test_btn != null and is_instance_valid(_test_btn):
		_test_btn.disabled = not problem.is_empty()
		if not problem.is_empty():
			_set_test(problem, AppTheme.MUTED)
		elif _test_label.get_meta("validation", false):
			_set_test("", AppTheme.MUTED)
		_test_label.set_meta("validation", not problem.is_empty())


func _set_test(text: String, color: Color) -> void:
	_test_label.text = text
	_test_label.add_theme_color_override("font_color", color)


func _set_ok(on: bool) -> void:
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.get_ok_button().disabled = not on


func _fit() -> void:
	_fit_scroll()
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.reset_size.call_deferred()


func _test() -> void:
	var provider := _provider
	var cfg := _config()
	if provider == "folder" and not DirAccess.dir_exists_absolute(str(cfg.get("path", ""))) and not DirAccess.dir_exists_absolute(str(cfg.get("path", "")).get_base_dir()):
		_set_test(tr("The parent folder does not exist."), AppTheme.DANGER)
		return
	_test_btn.disabled = true
	_set_test(tr("Testing connection …"), AppTheme.MUTED)
	if provider == "folder":
		Store.ensure_dir(str(cfg["path"]))
	var res: Dictionary = await NotesSync.test_config(provider, cfg)
	if not is_instance_valid(self) or not is_inside_tree() or _provider != provider:
		return
	_test_btn.disabled = false
	_test_label.set_meta("validation", false)
	if provider == "folder":
		_on_path_changed()                           # the folder exists now – refresh the hints
		_test_label.set_meta("validation", false)
	if res.get("ok", false):
		_set_test(str(res.get("info", tr("Connection OK."))), AppTheme.SUCCESS)
		var resolved: Dictionary = res.get("resolved", {})
		for key in resolved:
			if _fields.has(key) and _fields[key] is LineEdit:
				(_fields[key] as LineEdit).text = str(resolved[key])
	else:
		_set_test(str(res.get("error", tr("Failed."))), AppTheme.DANGER)


func _on_ok() -> void:
	if not _problem().is_empty():
		App.toast(_problem(), "warning")
		return
	var cfg := _config()
	if _provider == "notion":
		cfg["data_source_id"] = NotionProvider.normalize_id(str(cfg.get("data_source_id", "")))
	if _provider == "github":
		cfg["repo"] = GitHubProvider.normalize_repo(str(cfg.get("repo", "")))
	if _provider == "folder" and DirAccess.dir_exists_absolute(str(cfg["path"]).get_base_dir()):
		Store.ensure_dir(str(cfg["path"]))
	var tag := str(_target.get("tag", ""))
	var campaign := str(UI.option_value(_campaign))
	if _target.is_empty():
		NotesSync.add_target(_provider, _name.text, cfg, {"campaign": campaign, "tag": tag})
		App.toast(tr("Sync target created. “Sync now” starts the first sync."), "success")
		return
	var old_cfg: Dictionary = _target.get("config", {})
	var moved := false
	for key in LOCATION_KEYS:
		if str(old_cfg.get(key, "")) != str(cfg.get(key, "")):
			moved = true
	_target["name"] = _name.text.strip_edges()
	_target["config"] = cfg
	_target["campaign"] = campaign
	_target["tag"] = tag
	if moved:
		# another place: forget the old pairing; the next sync matches notes again (by dmc_id / content)
		Store.remove_recursive(NotesSync.state_dir(str(_target["id"])))
		_target["last_sync"] = ""
		_target["last_result"] = {}
	NotesSync.save_target(_target)
	App.toast(tr("Sync target saved."), "success")
