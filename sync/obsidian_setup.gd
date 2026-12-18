class_name ObsidianSetup
extends VBoxContainer
## Setting up an Obsidian target, one decision per page: the vault, what is synced, what is set up there, a last look
## at what changes in the vault – then it is done and the first sync is one click away.
## A cloud-folder target that lies in a vault gets the same pages (to make it an Obsidian target; its sync state
## stays): the vault is fixed, so the first page is left out.
## An existing Obsidian target opens as settings instead: its areas on the left, the choices of one on the right.

const VAULT := 0
const SCOPE := 1
const EXTRAS := 2
const REVIEW := 3
const DONE := 4
const BODY_H := 330.0

var _dialog: AcceptDialog
var _target: Dictionary = {}             # existing target ({} = new)
var _fixed := false                      # the vault is given (existing target)
var _edit := false                       # settings of an existing Obsidian target (areas left, choices right)
var _rail: VBoxContainer
var _vault := ""                         # the vault folder
var _path := ""                          # the notes folder (the vault itself for a new vault)
var _new_vault := false
var _campaign := ""
var _name := ""
var _name_touched := false
var _snippet := true
var _templates := true
var _npc := true
var _step := VAULT
var _saved_id := ""                      # the target, once it is set up

var _title: Label
var _sub: Label
var _body: VBoxContainer
var _dots: HBoxContainer
var _back: Button
var _next: Button
var _cancel: Button


## target = {} sets up a new target; an Obsidian target is changed; a folder target is converted.
static func open(owner: Node, target: Dictionary = {}) -> AcceptDialog:
	var content := ObsidianSetup.new()
	content._target = target.duplicate(true)
	var editing := str(target.get("provider", "")) == "obsidian"
	content._edit = editing
	var d := UI.dialog(owner, I18n.t("Edit Obsidian target") if editing else I18n.t("Set up Obsidian"), content, Callable(), I18n.t("OK"), 780 if editing else 640, 0)
	d.get_ok_button().hide()                 # the pages have their own buttons
	content._dialog = d
	content._build()
	return d


func _init() -> void:
	add_theme_constant_override("separation", UI.s(14))
	custom_minimum_size.x = UI.s(600)


func _build() -> void:
	var cfg: Dictionary = _target.get("config", {})
	_fixed = not _target.is_empty()
	if _fixed:
		_path = str(cfg.get("path", "")).trim_suffix("/")
		_vault = str(cfg.get("vault", ""))
		if _vault.is_empty():
			_vault = ObsidianVault.vault_of(_path)
		_campaign = str(_target.get("campaign", ""))
		_snippet = bool(cfg.get("snippet", true))
		_templates = bool(cfg.get("templates", true))
		_npc = bool(cfg.get("npc", true))
		if str(_target.get("provider", "")) == "obsidian":
			_name = str(_target.get("name", ""))
			_name_touched = true
	if _edit:
		_build_edit()
		return
	# ---- head: logo, the question of the page, a line below it
	var logo := ObsidianLogo.rect(52)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_title = UI.h2("")
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sub = UI.muted("", true)
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(UI.vbox([logo, _title, _sub], 6))
	# ---- the page
	_body = UI.vbox([], 8)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scroll := UI.scroll(_body)
	scroll.custom_minimum_size.y = UI.s(BODY_H)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	# ---- progress and buttons
	_dots = UI.hbox([], 8)
	_dots.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(_dots)
	_cancel = UI.button(tr("Cancel"), "", _close, "Flat")
	_back = UI.button(tr("Back"), "arrow-left", func() -> void: _go(_step - 1))
	_next = UI.primary(tr("Next"), "", _on_next)
	add_child(UI.hbox([_cancel, UI.spacer(), _back, _next], 8))
	_go(SCOPE if _fixed else VAULT)


## Settings of an existing target: the areas on the left, the page of the chosen one on the right, Save below.
func _build_edit() -> void:
	custom_minimum_size.x = UI.s(740)
	var logo := ObsidianLogo.rect(30)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_rail = UI.vbox([], 4)
	var left := UI.vbox([UI.margin(logo, 0, 10, 4), _rail], 8)
	left.custom_minimum_size.x = UI.s(190)
	_title = UI.h2("")
	_sub = UI.muted("", true)
	_body = UI.vbox([], 8)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scroll := UI.scroll(_body)
	scroll.custom_minimum_size.y = UI.s(BODY_H + 40)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var right := UI.vbox([UI.vbox([_title, _sub], 4), scroll], 12)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([left, UI.sep(true), right], 16))
	_cancel = UI.button(tr("Cancel"), "", _close, "Flat")
	_next = UI.primary(tr("Save"), "", _apply)
	add_child(UI.hbox([UI.spacer(), _cancel, _next], 8))
	_go(VAULT)


func _first() -> int:
	return SCOPE if _fixed and not _edit else VAULT


func _close() -> void:
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.hide()
		_dialog.queue_free()


# ================================================================ pages

func _go(step: int) -> void:
	_step = clampi(step, _first(), REVIEW if _edit else DONE)
	UI.clear(_body)
	match _step if not _edit else -1 - _step:
		-1 - VAULT:
			_head(tr("Target"), tr("Where this target syncs to. To use another vault, set up a new target."))
			_page_target()
		-1 - SCOPE:
			_head(tr("Scope"), tr("Notes that are already synced stay synced when you narrow this."))
			_page_scope()
		-1 - EXTRAS:
			_head(I18n.t("Setup##obsidian"), tr("What Table Imp keeps set up in the vault. Switched off, it is taken away again."))
			_page_extras()
		-1 - REVIEW:
			_head(tr("Changes in the vault"), tr("What “Save” does in the vault with the choices as they are now."))
			_page_review()
		VAULT:
			_head(tr("Where is your vault?"), tr("Table Imp puts its notes into a folder of their own there. Everything else in the vault stays as it is."))
			_page_vault()
		SCOPE:
			_head(tr("What should be synced?"), tr("Notes and wiki pages travel in both directions. You can change this later."))
			_page_scope()
		EXTRAS:
			_head(tr("What should be set up in Obsidian?"), tr("Everything can be switched off again here at any time."))
			_page_extras()
		REVIEW:
			_head(tr("Ready to set up"), tr("A last look. Nothing has been changed yet."))
			_page_review()
		DONE:
			_head(tr("Obsidian is set up"), tr("The first sync sends your notes and pages into the vault."))
			_page_done()
	_update_bar()
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.reset_size.call_deferred()


func _head(title: String, sub: String) -> void:
	_title.text = title
	_sub.text = sub


func _update_bar() -> void:
	if _edit:
		UI.clear(_rail)
		for a: Array in [[VAULT, tr("Target"), "book-open"], [SCOPE, tr("Scope"), "globe"], [EXTRAS, I18n.t("Setup##obsidian"), "palette"], [REVIEW, tr("Changes in the vault"), "file-text"]]:
			var i := int(a[0])
			var b := UI.button(str(a[1]), str(a[2]), func() -> void: _go(i), "" if i == _step else "Flat")
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_rail.add_child(b)
		var problem := _problem(REVIEW)
		_next.disabled = not problem.is_empty()
		_next.tooltip_text = problem
		return
	UI.clear(_dots)
	for i in range(_first(), DONE):
		var dot := UI.icon_rect("circle-dot" if i == _step else "circle", 10 if i != _step else 12,
			AppTheme.ACCENT if i <= _step or _step == DONE else AppTheme.FAINT)
		_dots.add_child(dot)
	_dots.visible = _step != DONE
	_cancel.visible = _step != DONE
	_back.visible = _step > _first() and _step != DONE
	_next.visible = _step != DONE
	_next.text = tr("Set up") if _step == REVIEW and not _editing() else (tr("Save") if _step == REVIEW else tr("Next"))
	_next.disabled = not _problem(_step).is_empty()
	_next.tooltip_text = _problem(_step)


func _editing() -> bool:
	return str(_target.get("provider", "")) == "obsidian"


func _on_next() -> void:
	if not _problem(_step).is_empty():
		return
	if _step == REVIEW:
		_apply()
	else:
		_go(_step + 1)


## A big choice: icon, title, a line below, the mark on the right. Click chooses it.
func _card(icon: Control, title: String, text: String, chosen: bool, on_click: Callable, mark: Control = null) -> PanelContainer:
	var name := UI.label(title)
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var texts := UI.vbox([name], 2)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not text.is_empty():
		var sub := UI.paragraph(text, "Small")
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sub.add_theme_color_override("font_color", AppTheme.MUTED)
		texts.add_child(sub)
	icon.custom_minimum_size.x = UI.s(28)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if mark == null:
		mark = UI.icon_rect("circle-check" if chosen else "circle", 18, AppTheme.ACCENT if chosen else AppTheme.FAINT)
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := UI.hbox([icon, texts, mark], 12)
	var card := PanelContainer.new()
	var normal := AppTheme.frame(AppTheme.SURFACE2.lerp(AppTheme.ACCENT, 0.26) if chosen else AppTheme.SURFACE2, 10, AppTheme.ACCENT if chosen else AppTheme.BORDER, 2 if chosen else 1, 14, 11)
	var hover := AppTheme.frame(AppTheme.SURFACE2.lerp(AppTheme.ACCENT, 0.32 if chosen else 0.06), 10, AppTheme.ACCENT if chosen else AppTheme.MUTED, 2 if chosen else 1, 14, 11)
	card.add_theme_stylebox_override("panel", normal)
	card.add_child(row)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for c: Control in [row, texts, name, icon]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Node in texts.get_children():
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not (mark is BaseButton):
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.mouse_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", hover))
	card.mouse_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", normal))
	card.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			on_click.call())
	return card


# ---------------------------------------------------------------- settings: the target

func _page_target() -> void:
	var edit := UI.line_edit(tr("Target name"), _shown_name(), func(t: String) -> void:
		_name = t
		_name_touched = true
		_update_bar())
	var grid := UI.vbox([], 8)
	grid.add_child(UI.form_row(tr("Name"), edit, 130))
	grid.add_child(_fact(tr("Vault"), SyncPanel.shorten_path(_vault)))
	grid.add_child(_fact(tr("Notes folder"), tr("the whole vault") if _path == _vault else _path.substr(_vault.length() + 1)))
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 16, 12))
	box.add_child(grid)
	_body.add_child(box)
	var show := UI.button(tr("Show folder in Finder"), "folder-open", func() -> void:
		if DirAccess.dir_exists_absolute(_path):
			OS.shell_show_in_file_manager(_path)
		else:
			App.toast(tr("Folder not reachable: %s") % _path, "warning"))
	show.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_body.add_child(show)
	if not DirAccess.dir_exists_absolute(_vault.path_join(".obsidian")):
		_body.add_child(_note("triangle-alert", AppTheme.WARNING, tr("The vault's settings folder (.obsidian) is missing – is the drive connected?")))


# ---------------------------------------------------------------- 1 vault

func _page_vault() -> void:
	var found := ObsidianVault.vaults()
	var listed := false
	for v: Dictionary in found:
		var p := str(v["path"])
		var here := p == _vault and not _new_vault
		listed = listed or here
		_body.add_child(_card(ObsidianLogo.rect(22), str(v["name"]), SyncPanel.shorten_path(p), here, func() -> void: _choose(p)))
	if not _vault.is_empty() and not listed:
		_body.add_child(_card(ObsidianLogo.rect(22), _vault.get_file() + ("  ·  " + tr("new vault") if _new_vault else ""),
			SyncPanel.shorten_path(_vault), true, func() -> void: pass))
	_body.add_child(_card(UI.icon_rect("folder-open", 20, AppTheme.MUTED), tr("Choose another vault …"), tr("A vault somewhere else on this Mac, or a folder inside one."), false, func() -> void:
		UI.pick_file(self, func(dir: String) -> void: _choose(dir), "dir", [], tr("Choose the vault folder")),
		UI.icon_rect("chevron-right", 16, AppTheme.FAINT)))
	_body.add_child(_card(UI.icon_rect("folder-plus", 20, AppTheme.MUTED), tr("Create a new vault …"), tr("A vault only for your campaigns, set up ready to use."), false, func() -> void:
		UI.pick_file(self, func(dir: String) -> void:
			UI.prompt(self, tr("New vault"), tr("Name of the vault"), "Table Imp", func(vname: String) -> void:
				_vault = dir.trim_suffix("/").path_join(SyncLayout.clean(vname))
				_path = _vault
				_new_vault = true
				_go(VAULT)), "dir", [], tr("Where should the new vault be created?")),
		UI.icon_rect("chevron-right", 16, AppTheme.FAINT)))
	if not _path.is_empty():
		var where := UI.muted(tr("The whole vault is used for Table Imp.") if _path == _vault else tr("Notes folder in the vault: %s") % _path.substr(_vault.length() + 1), true)
		where.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_body.add_child(where)
	var problem := _problem(VAULT)
	if not _vault.is_empty() and not problem.is_empty():
		_body.add_child(_note("triangle-alert", AppTheme.WARNING, problem))


## A folder was chosen: a vault -> its "Table Imp" folder; a folder inside a vault -> that folder; no vault yet ->
## it becomes one.
func _choose(dir: String) -> void:
	var d := dir.trim_suffix("/")
	var vault := ObsidianVault.vault_of(d)
	_new_vault = vault.is_empty()
	if vault.is_empty():
		_vault = d
		_path = d
	elif vault == d:
		_vault = d
		_path = d.path_join(CloudFolders.SUBFOLDER)
	else:
		_vault = vault
		_path = d
	_go(VAULT)


# ---------------------------------------------------------------- 2 scope

func _page_scope() -> void:
	_body.add_child(_card(UI.icon_rect("globe", 20, AppTheme.ACCENT), tr("Everything"), tr("All notes and the wiki of every world."), _campaign.is_empty(), func() -> void:
		_campaign = ""
		_go(SCOPE)))
	for c in Campaigns.list_campaigns():
		var cid := str(c["id"])
		var world := str(Wiki.get_world(str(c.get("world_id", ""))).get("name", ""))
		_body.add_child(_card(UI.icon_rect("users", 20, AppTheme.ACCENT), tr("Only “%s”") % c["name"],
			tr("The notes of this campaign and the wiki of its world “%s”.") % world if not world.is_empty() else tr("The notes of this campaign and the wiki of its world."),
			_campaign == cid, func() -> void:
				_campaign = cid
				_go(SCOPE)))
	if _edit:
		return                                   # the name is on the target's page
	var edit := UI.line_edit(tr("Target name"), _shown_name(), func(t: String) -> void:
		_name = t
		_name_touched = true
		_update_bar())
	_body.add_child(UI.spacer(4))
	_body.add_child(UI.form_row(tr("Name of the target"), edit, 150))


func _shown_name() -> String:
	if _name_touched:
		return _name
	return "Obsidian" if _vault.is_empty() else "Obsidian · %s" % _vault.get_file()


# ---------------------------------------------------------------- 3 what is set up

func _page_extras() -> void:
	_body.add_child(_switch_card("palette", tr("Pages that look like the wiki"),
		tr("Info box on the right, the gold box for the GM, stat blocks – in the colours of your Obsidian theme. Only Table Imp pages are styled."),
		_snippet, func(on: bool) -> void: _snippet = on))
	_body.add_child(_switch_card("file-text", tr("Templates for new pages"),
		tr("A new note from the template “NPC”, “Place” or “Quest” becomes exactly that in Table Imp at the next sync."),
		_templates, func(on: bool) -> void: _templates = on))
	_body.add_child(_switch_card("user", tr("NPCs with portrait, stat block and actions"),
		tr("To read and to change on the go: another portrait, another monster, the list of actions. A copied NPC page becomes a new NPC."),
		_npc, func(on: bool) -> void: _npc = on))


func _switch_card(icon_name: String, title: String, text: String, on: bool, set_value: Callable) -> Control:
	var sw := UI.toggle("", on, func(v: bool) -> void:
		set_value.call(v)
		_go(EXTRAS))
	SyncPanel.style_switch(sw)
	return _card(UI.icon_rect(icon_name, 20, AppTheme.ACCENT if on else AppTheme.FAINT), title, text, on, func() -> void:
		set_value.call(not on)
		_go(EXTRAS), sw)


# ---------------------------------------------------------------- 4 a last look

func _page_review() -> void:
	var scope := tr("Everything") if _campaign.is_empty() else tr("Only “%s”") % str(Campaigns.get_campaign(_campaign).get("name", ""))
	var extras := PackedStringArray()
	if _snippet:
		extras.append(tr("Look"))
	if _templates:
		extras.append(tr("Templates"))
	if _npc:
		extras.append(tr("NPC extras"))
	var grid := UI.vbox([], 6)
	grid.add_child(_fact(tr("Vault"), SyncPanel.shorten_path(_vault) + ("  ·  " + tr("new vault") if _new_vault else "")))
	grid.add_child(_fact(tr("Notes folder"), tr("the whole vault") if _path == _vault else _path.substr(_vault.length() + 1)))
	grid.add_child(_fact(tr("Synced"), scope))
	grid.add_child(_fact(tr("Set up"), ", ".join(extras) if not extras.is_empty() else tr("nothing extra")))
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 16, 12))
	box.add_child(grid)
	_body.add_child(box)
	# what changes in the vault, folded away
	var steps := ObsidianVault.plan(_setup(), _was())
	var files := UI.vbox([], 4)
	var notes_rel := _path.substr(_vault.length() + 1) + "/" if _path != _vault else ""
	files.add_child(_file_row(notes_rel if not notes_rel.is_empty() else "/", tr("Your notes as Markdown files, sorted by campaign, session and scene; the wiki of each world in its folder.")))
	for step: Dictionary in steps:
		files.add_child(_file_row(str(step["file"]), str(step["text"])))
	if _npc or _snippet:
		files.add_child(_file_row("%s%s/%s/" % [notes_rel, ObsidianProvider.SYS_DIR, ObsidianProvider.PICTURES], tr("Portraits and page pictures the info boxes show.")))
	var count := files.get_child_count()
	_body.add_child(UI.fold((tr("Details: %d change in the vault") if count == 1 else tr("Details: %d changes in the vault")) % count, files, false, func(_open: bool) -> void:
		if _dialog != null and is_instance_valid(_dialog):
			_dialog.reset_size.call_deferred()))
	_body.add_child(_note("shield", AppTheme.SUCCESS, tr("Settings files of the vault are copied to .obsidian/%s before they are changed. Nothing else in the vault is touched.") % ObsidianVault.BACKUP_DIR))
	if ObsidianVault.is_running():
		_body.add_child(_note("triangle-alert", AppTheme.WARNING, tr("Obsidian is running: close it before you set this up, or reload the vault afterwards (Command palette → “Reload app without saving”) – otherwise it may write its old settings back.")))


func _fact(label: String, value: String) -> Control:
	var l := UI.muted(label)
	l.custom_minimum_size.x = UI.s(130)
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var v := UI.label(value)
	v.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([l, v], 10)


func _file_row(file: String, text: String) -> Control:
	var f := UI.label(file, "Small")
	f.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	f.add_theme_color_override("font_color", AppTheme.TEXT)
	f.custom_minimum_size.x = UI.s(230)
	f.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	f.clip_text = true
	f.tooltip_text = file
	f.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var t := UI.paragraph(text, "Small")
	t.add_theme_color_override("font_color", AppTheme.MUTED)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([f, t], 10)


func _note(icon_name: String, color: Color, text: String) -> Control:
	var ic := UI.icon_rect(icon_name, 15, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var l := UI.paragraph(text, "Small")
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([ic, l], 8)


# ---------------------------------------------------------------- 5 done

func _page_done() -> void:
	var ok := UI.icon_rect("circle-check", 44, AppTheme.SUCCESS)
	ok.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_body.add_child(UI.spacer(8))
	_body.add_child(ok)
	var steps := UI.vbox([], 8)
	if _new_vault:
		steps.add_child(_note("book-open", AppTheme.ACCENT, tr("Open the new vault in Obsidian with “Open folder as vault”.")))
	elif ObsidianVault.is_running():
		steps.add_child(_note("refresh-cw", AppTheme.WARNING, tr("Obsidian is running: reload the vault so that it takes the new settings (Command palette → “Reload app without saving”).")))
	if _templates:
		steps.add_child(_note("file-text", AppTheme.ACCENT, tr("New page in Obsidian: create a note, then “Insert template” and pick its kind.")))
	if _npc:
		steps.add_child(_note("user", AppTheme.ACCENT, tr("NPCs: change “statblock” and “portrait” in the properties and the list under “Actions” – the next sync brings it here.")))
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 16, 12))
	box.add_child(steps)
	if steps.get_child_count() > 0:
		_body.add_child(box)
	var id := _saved_id
	var sync := UI.primary(tr("Sync now"), "refresh-cw", func() -> void:
		NotesSync.sync_now(id)
		_close())
	var show := UI.button(tr("Show folder in Finder"), "folder-open", func() -> void: OS.shell_show_in_file_manager(_path if DirAccess.dir_exists_absolute(_path) else _vault))
	var done := UI.button(tr("Done"), "", _close, "Flat")
	var row := UI.hbox([done, show, sync], 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_body.add_child(UI.spacer(4))
	_body.add_child(row)


# ================================================================ state

func _setup() -> Dictionary:
	var cfg: Dictionary = (_target.get("config", {}) as Dictionary).duplicate(true)
	cfg["path"] = _path
	cfg["vault"] = _vault
	cfg["snippet"] = _snippet
	cfg["templates"] = _templates
	cfg["npc"] = _npc
	return cfg


func _was() -> Dictionary:
	return _target.get("config", {}) if _editing() else {}


## What keeps the page `step` from going on ("" = nothing).
func _problem(step: int) -> String:
	if step == VAULT or step == REVIEW:
		if _vault.is_empty() or _path.is_empty():
			return tr("Choose a vault.")
		if not _vault.is_absolute_path():
			return tr("Please enter a full path.")
		if _path.begins_with(App.workspace) or _vault.begins_with(App.workspace):
			return tr("The sync folder must not be inside the Table Imp workspace.")
		if not DirAccess.dir_exists_absolute(_vault) and not DirAccess.dir_exists_absolute(_vault.get_base_dir()):
			return tr("The parent folder does not exist (drive not connected?).")
		for t in NotesSync.targets():
			if str(t["id"]) != str(_target.get("id", "")) and str((t["config"] as Dictionary).get("path", "")).trim_suffix("/") == _path:
				return tr("“%s” already syncs with this folder.") % t["name"]
	if step == SCOPE or step == REVIEW:
		if _shown_name().strip_edges().is_empty():
			return tr("Please enter a name.")
	return ""


# ================================================================ doing it

func _apply() -> void:
	Store.ensure_dir(_vault)
	Store.ensure_dir(_path)
	var res := ObsidianVault.apply(_setup(), _was(), ObsidianVault.worlds_for(_campaign))
	if not res.get("ok", false):
		App.toast(str(res.get("error", tr("Failed."))), "error")
		return
	var cfg: Dictionary = res["setup"]
	if _target.is_empty():
		_target = NotesSync.add_target("obsidian", _shown_name(), cfg, {"campaign": _campaign})
	else:
		_target["provider"] = "obsidian"
		_target["name"] = _shown_name().strip_edges()
		_target["config"] = cfg
		_target["campaign"] = _campaign
		NotesSync.save_target(_target)
	_saved_id = str(_target.get("id", ""))
	if _edit:
		App.toast(tr("Sync target saved."), "success")
		_close()
		return
	_fixed = true
	_go(DONE)
