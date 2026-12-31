extends SettingsFrame
## The content of the settings window (app/settings/settings_window.gd): groups of pages at the left with a search field,
## the chosen page at the right with a picture at its head. The pages are in app/settings/ (SettingsPage), the building
## blocks in SettingsKit, the pictures in SettingsArt.
## open(args): {tab = a page of PAGES, or an earlier name (OLD_TABS)}.
##
## Only the colours of the design are used, no drawn frames (AppDesign.plainly).

## Page keys below their group, in the order of the list.
const GROUPS := [["App", ["general", "appearance", "art", "start", "keys"]], ["At the table", ["tv", "play", "weather", "devices"]],
	["Content##settings", ["rules", "sheets", "notes", "extensions"]], ["System", ["storage", "graphics", "about", "developer"]]]
## key: [title, icon, one line about it]
const PAGES := {
	"general": ["General##settings", "settings", "Language and what happens at the start"],
	"appearance": ["Appearance##settings", "palette", "Design, light or dark, colour, icons and size"],
	"art": ["Picture styles", "image", "Pictures for the compendium, wiki, tokens and campaigns"],
	"start": ["Start screen", "house", "Tiles, lists and background"],
	"keys": ["Keys##settings", "keyboard", "Every key can be assigned freely"],
	"tv": ["Player display", "tv", "The screen on the table"],
	"play": ["Running the game", "swords", "Habits for every session"],
	"weather": ["Weather & sound", "cloud-rain", "Weather, lightning, volume and steps"],
	"devices": ["Phones & tablet", "cast", "Players on the phone, the GM on the tablet"],
	"rules": ["Rules & sources", "book-open", "Where rules and assets come from"],
	"sheets": ["Character sheets", "file-text", "View, rules helper, printing and templates"],
	"notes": ["Notes & sync", "refresh-cw", "Notes in folders and services"],
	"extensions": ["Extensions", "puzzle", "Additional functions"],
	"storage": ["Storage & backup", "archive", "Workspace folder, backup and video maps"],
	"graphics": ["Graphics & performance", "activity", "How sharp and smooth maps are"],
	"about": ["About & updates", "info", "Version, updates and licences"],
	"developer": ["Developer", "wrench", "Own designs, packages and GitHub"],
}
## The longer explanation behind the "?" of a page.
const HELP := {
	"keys": "Click a key and press the one you want instead. If it is taken in the same view, you decide which action keeps it. The same key may do different things in different views. Esc, Enter, Delete, the arrow keys and the digits have a fixed meaning.",
	"tv": "The player display is a second window on the TV lying on the table. Players see the map with fog of war, while you keep everything on your screen. Here you set up the screen, the size of a grid cell on the TV and what the players see by default.",
	"play": "These values hold for all sessions. What you change during a game – visible dice, snapping, traces, walls, the section on the TV – stays in Play.",
	"devices": "Players follow the game on their phones (their character, handouts, turn order, dice, world maps, “What we know”); you can run the game from a tablet. Everything stays in your local network: no account, no cloud.",
	"notes": "Your notes and wiki pages are Markdown files. A sync target keeps a copy elsewhere – a cloud folder you can edit on your phone, a WebDAV server, a GitHub repository, Notion or Joplin – and brings changes back.",
	"extensions": "Extensions are packages with functions that not everybody needs, such as 3D dice. Choose a package to install it, switch it on and set it up. Extensions belong to this computer, not to the workspace. Table Imp accepts only packages signed by its author and checks them before every start.",
	"graphics": "How sharp and how smooth the map is drawn, set separately for your own view and for the player display. A profile sets all values of a view at once; change a single value and the profile reads “Custom”.",
}
## Page names of earlier versions (links, the saved page).
const OLD_TABS := {"table": "tv", "content": "rules", "accounts": "developer"}
## Pages shown only in developer mode.
const DEV_PAGES := ["developer"]
## Height of the picture at the head, room at the sides (logical px).
const HEAD_H := 176.0
const PAD := 28.0
const SETTING_TAB := "settings_tab"
## App setting: tools for making own designs and publishing packages on GitHub (page Developer, "My packages" in the
## marketplace, "Publish on GitHub"). Off: hidden only – nothing is deleted or disconnected.
const DEVELOPER_MODE := "developer_mode"


func _init() -> void:
	super()
	groups = GROUPS
	pages = PAGES
	helps = HELP


func _ready() -> void:
	AppDesign.plainly(_build)
	_apply_developer_mode()
	App.setting_changed.connect(_on_setting_changed)
	App.toast_requested.connect(_on_toast)
	_show_tab(str(App.get_setting(SETTING_TAB, "general")))
	_tabs.page_changed.connect(_on_page)
	visibility_changed.connect(_wake)
	_wake.call_deferred()


func open(args: Dictionary) -> void:
	if args.has("tab"):
		_search.text = ""
		_find("")
		_show_tab(str(args["tab"]))
	_wake()


## The page that is shown (kept when the window is built anew).
func current() -> String:
	return _tabs.current_key()


## true while the developer settings are on (page About).
static func developer_mode() -> bool:
	return bool(App.get_setting(DEVELOPER_MODE, false))

# ---------------------------------------------------------------- the frame

func _build() -> void:
	var bg := Panel.new()
	bg.add_theme_stylebox_override("panel", SettingsKit.box(SettingsKit.ground(), 0))
	add_child(UI.full_rect(bg))
	_make_tabs()
	add_child(UI.full_rect(UI.hbox([_make_side(), _side_line(), _tabs], 0)))
	for g: Array in GROUPS:
		for key: String in g[1]:
			_add_page(key)
	_make_toasts()


func _make_body(key: String) -> Control:
	match key:
		"general": return SettingsGeneralPage.new()
		"appearance": return SettingsLookPage.new()
		"art": return ArtPage.new()
		"start": return SettingsStartPage.new()
		"keys": return SettingsKeysPage.new()
		"tv": return SettingsTvPage.new()
		"play": return SettingsPlayPage.new()
		"weather": return SettingsWeatherPage.new()
		"rules": return SettingsRulesPage.new()
		"sheets": return SheetSettingsCard.new()
		"extensions": return ExtPage.new()
		"storage": return SettingsStoragePage.new()
		"graphics": return SettingsGraphicsPage.new()
		"about": return SettingsAboutPage.new()
		"developer": return SettingsDeveloperPage.new()
		"devices":
			return SettingsKit.panel(I18n.t("Connection##settings"), RemotePanel.new())
	var sync := SyncPanel.new()
	sync.min_w = 480.0
	sync.plain = true
	return SettingsKit.panel(I18n.t("Sync##settings"), sync, tr("Edit your notes on the go – in Obsidian, any Markdown app on your phone, Nextcloud, GitHub, Notion or Joplin – and sync them here. Changed notes travel in both directions; conflicting changes are never lost. Notes you drop into an “Inbox” folder on the go appear in the Notes inbox."))


## A page: the picture with title and one line, below it the content over the whole width.
func _add_page(key: String) -> void:
	var body := _make_body(key)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bodies[key] = body
	if body is SettingsLookPage:
		_add_look_page(body as SettingsLookPage)
		return
	var banner := SettingsArt.Banner.new()
	banner.name = "Banner"
	banner.painter = SettingsArt.head(key, str(PAGES[key][1]))
	banner.anchor_left = 0.34
	banner.anchor_right = 1.0
	banner.anchor_bottom = 1.0
	var title := UI.label(_title(key), "H1")
	title.add_theme_font_size_override("font_size", UI.s(26))
	var about := UI.label(I18n.t(str(PAGES[key][2])) if key != "about" else tr("Version %s") % App.VERSION, "Muted")
	for l: Label in [title, about]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var texts := UI.vbox([title, about], 2)
	texts.size_flags_vertical = Control.SIZE_SHRINK_END
	var more: Collapsible = null
	if HELP.has(key):
		more = SettingsKit._help_fold(I18n.t(str(HELP[key])))
		texts.remove_child(about)
		texts.add_child(UI.hbox([about, SettingsKit._help_button(more)], 6))
	var head := MarginContainer.new()
	head.custom_minimum_size.y = UI.s(HEAD_H)
	for m: Array in [["left", PAD + 4], ["right", PAD], ["top", 12], ["bottom", 22]]:
		head.add_theme_constant_override("margin_" + str(m[0]), UI.s(m[1]))
	head.add_child(texts)
	var top := Control.new()                       # the picture lies behind the title over the whole width
	top.custom_minimum_size.y = UI.s(HEAD_H)
	top.add_child(banner)
	top.add_child(UI.full_rect(head))
	var column := UI.vbox([], 18)
	if more != null:
		column.add_child(more)
	column.add_child(body)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", 0)
	pad.add_theme_constant_override("margin_bottom", UI.s(PAD + 6))
	pad.add_child(column)
	var scroll := UI.scroll(UI.vbox([top, pad], 0))
	scroll.name = "Page_" + key
	scroll.follow_focus = true
	pad.add_theme_constant_override("margin_left", UI.s(PAD))
	pad.add_theme_constant_override("margin_right", UI.s(PAD))
	_scrolls[key] = scroll
	var page := UI.vbox([scroll], 0)
	if body is SettingsStartPage:
		(body as SettingsStartPage).place_changed.connect(banner.queue_redraw)
	_tabs.add_page(key, _title(key), str(PAGES[key][1]), page)


## Appearance fills the page without scrolling as a whole: the preview stays in sight beside the list of designs.
func _add_look_page(body: SettingsLookPage) -> void:
	var key := "appearance"
	var title := UI.label(_title(key), "H1")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.add_theme_font_size_override("font_size", UI.s(26))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.mode_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var column := UI.vbox([UI.margin(UI.hbox([title, body.mode_box], 12), 0, 4, 0), body], 14)
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var pad := MarginContainer.new()
	pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for m: Array in [["left", PAD], ["right", PAD], ["top", 20], ["bottom", 12]]:
		pad.add_theme_constant_override("margin_" + str(m[0]), UI.s(m[1]))
	pad.add_child(column)
	var page := UI.vbox([pad, body.bar], 0)
	body.built.connect(func() -> void: _scrolls[key] = body.details)
	_tabs.add_page(key, _title(key), str(PAGES[key][1]), page)

# ---------------------------------------------------------------- pages

## A page that is hidden (developer mode off) or unknown opens the first one instead.
func _show_tab(key: String) -> void:
	key = str(OLD_TABS.get(key, key))
	if not _tabs.keys().has(key) or _tabs.is_page_hidden(key):
		key = "general"
	_tabs.select(key)
	_mark_nav(_tabs.current_key())


func _on_page(key: String) -> void:
	_mark_nav(key)
	App.set_setting(SETTING_TAB, key)
	_wake()


## The pictures of the designs are only made while they are seen.
func _wake() -> void:
	if is_visible_in_tree() and _tabs.current_key() == "appearance":
		(_bodies["appearance"] as SettingsLookPage).load_previews.call_deferred()


func _on_setting_changed(key: String) -> void:
	if key == DEVELOPER_MODE:
		_apply_developer_mode()


## Show or hide what only developers need (hiding the current page opens the first one).
func _apply_developer_mode() -> void:
	for k: String in DEV_PAGES:
		_tabs.set_page_hidden(k, not developer_mode())
		(_nav[k] as Button).visible = developer_mode()
	_mark_nav(_tabs.current_key())
