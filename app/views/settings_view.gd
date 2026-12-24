extends Control
## Global settings: the sections stand below each other at the left, the chosen one is shown at the right. General (language, interface size, workspace + backup) · Appearance (designs with preview,
## accent, ornament, own designs) · Start screen (shown at start, where its tiles sit, view per tab, background) · Table (player display, calibration, players' view, calendar weather) · Graphics & performance (profiles and single values for the main view and
## the player display, GfxSettings) · Devices (phones and
## tablet) · Notes & sync · Content (compendium and marketplace sources, packages, linked terms, character sheets, video maps) ·
## About (version, licences incl. the installed rules packages).
## open(args): {tab = "general" | "appearance" | "start" | "table" | "graphics" | "devices" | "notes" | "content" | "accounts" | "about"}.

const TABS := [["general", "General##settings", "settings"], ["appearance", "Appearance##settings", "palette"], ["start", "Start screen", "house"], ["table", "Table##settings", "tv"],
	["graphics", "Graphics & performance", "activity"], ["devices", "Devices", "cast"], ["notes", "Notes & sync", "refresh-cw"], ["content", "Content##settings", "library"], ["accounts", "Accounts", "key"], ["about", "About", "info"]]
## Width of the list of sections (logical px): room for the longest name, "Graphics & performance".
const NAV_W := 236.0
const SETTING_TAB := "settings_tab"
## App setting: tools for making own designs and publishing packages on GitHub (Accounts tab, "Own designs",
## "My packages" in the marketplace, "Publish on GitHub"). Off: hidden only – nothing is deleted or disconnected.
const DEVELOPER_MODE := "developer_mode"
## Tabs shown only in developer mode.
const DEV_TABS := ["accounts"]
## Appearance: height of the design list, width of the preview, smallest width of the two cards below (logical px).
const LIST_H := 150.0
const PREVIEW_W := 330.0
## Graphics & performance: width of the labels left of the choices (logical px).
const GFX_LABEL_W := 190.0

var _ws_label: Label
var _ff_label: Label
var _ff_state: Label
var _ff_reset: Button
var _backup_btn: Button
var _backup_state: Label
var _design_stamp := 0
var _tabs: AppTabPages                   # the pages; its own tab strip is hidden, _nav takes its place
var _nav: Dictionary = {}                # tab key -> Button in the list at the left
var _nav_group := ButtonGroup.new()
var _picked_look := ""
var _big: TextureRect
var _big_name: Label
var _apply_btn: Button
var _undo_btn: Button
var _pending_note: Label
var _look_opts: VBoxContainer           # colour, ornament and icons of the picked design
var _pend_accent := ""                   # picked but not in use yet: accent of the picked design ("" = its own colours)
var _pend_orn := "full"
var _pend_icons := ""
var _want_preview := ""                  # key of the preview asked for last
var _tiles: Dictionary = {}              # look id -> PanelContainer (a row of the design list)
var _own_btn: Button
var _packages_link: Control              # Content: the link to "My packages" (developer mode)
var _bodies: Dictionary = {}             # tab key -> its VBoxContainer
var _licenses_rt: RichTextLabel          # About: the licence notes (rebuilt when compendium packages change)
var _gfx: Array = []                     # Graphics & performance: a dictionary per row, see _gfx_row
var _gfx_queued := false


func _ready() -> void:
	var head := UI.header(tr("Settings"), [], tr("Version %s") % App.VERSION)
	_tabs = AppTabPages.new()
	_tabs.plain = true                  # the cards stand on the window ground, as in the other views
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.tabs.visible = false
	var list := UI.vbox([], 4)
	for t: Array in TABS:
		_build_tab(str(t[0]), I18n.t(str(t[1])), str(t[2]))
		list.add_child(_nav_button(str(t[0]), I18n.t(str(t[1])), str(t[2])))
	var side := UI.scroll(list)               # a low window: the list scrolls by itself
	side.name = "SettingsNav"
	side.follow_focus = true
	side.size_flags_horizontal = Control.SIZE_FILL
	side.custom_minimum_size.x = UI.s(NAV_W)
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([side, UI.sep(true), _tabs], 16)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.full_rect(UI.margin(UI.vbox([head, row], 14), AppDesign.view_margin(28))))
	_tabs.page_changed.connect(_mark_nav)
	_apply_developer_mode()
	App.setting_changed.connect(_on_setting_changed)
	_show_tab(str(App.get_setting(SETTING_TAB, "general")))
	_tabs.page_changed.connect(func(key: String) -> void:
		App.set_setting(SETTING_TAB, key)
		if key == "appearance":
			_load_previews())
	App.workspace_changed.connect(func() -> void: _ws_label.text = App.workspace)
	if _tabs.current_key() == "appearance":
		_load_previews.call_deferred()


func open(args: Dictionary) -> void:
	if args.has("tab"):
		_show_tab(str(args["tab"]))


## An entry of the list at the left: opens its page.
func _nav_button(key: String, title: String, icon_name: String) -> Button:
	var b := Button.new()
	b.name = "Nav_" + key
	b.theme_type_variation = "Nav"
	b.text = title
	b.icon = UI.icon(icon_name, 18)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.tooltip_text = title
	b.toggle_mode = true
	b.button_group = _nav_group
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(func() -> void: _tabs.select(key))
	_nav[key] = b
	return b


func _mark_nav(key: String) -> void:
	if _nav.has(key):
		(_nav[key] as Button).set_pressed_no_signal(true)
		for k: String in _nav:
			if k != key:
				(_nav[k] as Button).set_pressed_no_signal(false)


## A tab that is hidden (developer mode off) or unknown opens the first tab instead.
func _show_tab(key: String) -> void:
	if not _tabs.keys().has(key) or _tabs.is_page_hidden(key):
		key = str(TABS[0][0])
	_tabs.select(key)
	_mark_nav(_tabs.current_key())


## true while the developer settings are on (Settings → About).
static func developer_mode() -> bool:
	return bool(App.get_setting(DEVELOPER_MODE, false))


func _on_setting_changed(key: String) -> void:
	if key == DEVELOPER_MODE:
		_apply_developer_mode()


## Show or hide what only developers need (hiding the current tab opens the first one).
func _apply_developer_mode() -> void:
	var on := developer_mode()
	for k: String in DEV_TABS:
		_tabs.set_page_hidden(k, not on)
		(_nav[k] as Button).visible = on
	if is_instance_valid(_own_btn):
		_own_btn.visible = on
	if is_instance_valid(_packages_link):
		_packages_link.visible = on


func _build_tab(key: String, title: String, icon_name: String) -> void:
	var body := UI.vbox([], 18)
	_bodies[key] = body
	match key:
		"general":
			_general(body)
		"appearance":
			_appearance(body)
		"start":
			_start(body)
		"table":
			_table(body)
		"graphics":
			_graphics(body)
		"devices":
			_intro(body, "cast", tr("Players follow the game on their phones (their character, handouts, turn order, dice, world maps, “What we know”); you can run the game from a tablet. Everything stays in your local network: no account, no cloud."))
			body.add_child(UI.panel(UI.margin(RemotePanel.new(), 12), "Card"))
		"notes":
			_intro(body, "refresh-cw", tr("Your notes and wiki pages are Markdown files. A sync target keeps a copy elsewhere – a cloud folder you can edit on your phone, a WebDAV server, a GitHub repository, Notion or Joplin – and brings changes back."))
			var sync := SyncPanel.new()
			sync.min_w = 480.0                     # a small window has less room beside the list
			body.add_child(UI.panel(UI.margin(sync, 12), "Card"))
		"content":
			_content(body)
		"accounts":
			_accounts(body)
		"about":
			_about(body)
	_tabs.add_page(key, title, icon_name, UI.scroll(UI.margin(body, 0, 6, 16)))


## A short explanation at the top of a tab.
func _intro(body: VBoxContainer, icon_name: String, text: String) -> void:
	var ic := UI.icon_rect(icon_name, 28, AppTheme.ACCENT)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var l := UI.paragraph(text)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(UI.hbox([ic, l], 14))

# ---------------------------------------------------------------- general

func _general(body: VBoxContainer) -> void:
	var lang_opt := UI.option(I18n.languages(), App.language(), func(v: Variant) -> void: App.set_language(str(v)))
	var scale_opt := UI.option([[tr("Automatic (100 %)"), 1.0], [tr("Smaller (85 %)"), 0.85], [tr("Larger (115 %)"), 1.15], [tr("Large (130 %)"), 1.3], [tr("Very large (150 %)"), 1.5]],
		float(App.get_setting("ui_scale", 1.0)), func(v: Variant) -> void:
			App.set_setting("ui_scale", v)
			App.toast(tr("The new interface size applies after a restart.")))
	body.add_child(UI.card(tr("Language"), UI.vbox([
		UI.form_row(tr("Language"), UI.hbox([lang_opt, UI.button(tr("More languages …"), "globe", func() -> void:
			LanguageDialog.open(self, func() -> void:
				if is_instance_valid(lang_opt):
					UI.option_set_items(lang_opt, I18n.languages(), App.language())))], 8), 160),
		UI.muted(tr("English is built in; other languages are language packages. Rule content from external sources stays in its original language."), true),
		UI.form_row(tr("Interface size"), scale_opt, 160),
	], 10), [], "globe"))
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
			UI.button(tr("Show in Finder"), "external-link", func() -> void: UI.reveal(App.workspace)),
			UI.button(tr("Change folder …"), "folder-open", _change_workspace),
			_backup_btn,
		], 8),
		UI.muted(tr("Backup: copying the whole folder (e.g. with Time Machine) is a complete backup. “Back up now” writes a ZIP archive of the folder without the cache. Damaged data files are never overwritten silently: a copy named “….corrupt-<date>” is kept next to them."), true),
		_backup_state,
	], 10), [], "folder"))

# ---------------------------------------------------------------- appearance

func _appearance(body: VBoxContainer) -> void:
	_intro(body, "palette", tr("A design changes colours, frames, buttons and ornaments of the whole app and of handouts on the player display. Choose design, colour, ornament and icons – the preview shows them at once, “Apply” switches the app."))
	# left: the designs as a compact list (small picture, name, a check at the one in use), below it colour, ornament and
	# icons of the picked design
	var list := UI.vbox([], 2)
	for c: Array in AppLooks.choices():
		list.add_child(_tile(str(c[1]), str(c[0])))
	var list_scroll := UI.scroll(list)
	list_scroll.custom_minimum_size.y = UI.s(LIST_H)
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var more_btn := UI.button(tr("More designs …"), "download", func() -> void: PackDialog.open(self, "look", _refresh_appearance), "", tr("Designs from the Table Imp repository: install, update, remove"))
	_own_btn = UI.button(tr("Own designs"), "folder-open", Callable(), "", tr("Make, change, add and pass on designs"))
	_own_btn.pressed.connect(_design_menu)
	_own_btn.visible = developer_mode()
	_look_opts = UI.vbox([], 8)
	_look_opts.name = "LookOptions"
	var left := UI.vbox([UI.panel(UI.margin(list_scroll, 4), "Inset"), UI.flow([more_btn, _own_btn], 8), UI.sep(), _look_opts], 8)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.custom_minimum_size.x = UI.s(220)
	# right: the picked design with the choices on the left, its name, and the one button that puts all of it to use
	_big = TextureRect.new()
	_big.custom_minimum_size = UI.sv(PREVIEW_W, PREVIEW_W * DesignPreview.H / DesignPreview.W)
	_big.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_big.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_big_name = UI.label("", "Bold")
	_big_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_big_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_big_name.clip_text = true
	_big_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_btn = UI.primary(tr("Apply##look"), "check", _apply_look)
	_undo_btn = UI.button(tr("Discard##look"), "undo-2", func() -> void: _pick(AppLooks.current), "Flat", tr("Back to what is in use"))
	_pending_note = UI.muted("", true)
	_pending_note.custom_minimum_size.x = UI.s(PREVIEW_W)
	var right := UI.vbox([UI.panel(_big, "Inset"), UI.hbox([_big_name, _undo_btn, _apply_btn], 8), _pending_note], 8)
	right.size_flags_horizontal = Control.SIZE_SHRINK_END
	right.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	body.add_child(UI.card(tr("Appearance##settings"), _beside_or_above(left, right), [], "palette"))
	_design_stamp = DesignFolder.stamp(AppLooks.current)
	_pick(AppLooks.current)


## The design list with the preview at its right, or below the preview where the page is too narrow for both.
func _beside_or_above(left: Control, right: Control) -> Control:
	var box := BoxContainer.new()
	box.add_theme_constant_override("separation", UI.s(16))
	box.add_child(left)
	box.add_child(right)
	var fit := func() -> void:
		# 70: the frame of the card and the scroll bar
		var need := left.get_combined_minimum_size().x + right.get_combined_minimum_size().x + UI.s(16 + 70)
		var narrow := _tabs.size.x > 0.0 and _tabs.size.x < need
		if box.vertical != narrow:
			box.vertical = narrow
			box.move_child(right, 0 if narrow else 1)
			right.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if narrow else Control.SIZE_SHRINK_END
	_tabs.resized.connect(fit)
	left.minimum_size_changed.connect(fit)
	fit.call()
	return box


## Colour, ornament and icons of the picked design (below the design list). Nothing here changes the app: the choices
## go into the preview, “Apply” puts them to use.
func _fill_look_options() -> void:
	UI.clear(_look_opts)
	var w := 120
	if LookChoice.tintable(_picked_look):
		_look_opts.add_child(UI.form_row(tr("Accent colour"), _accent_row(), w))
	else:
		var fixed := UI.muted(tr("This design has its own fixed colours."))
		fixed.clip_text = true
		fixed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_look_opts.add_child(UI.form_row(tr("Accent colour"), fixed, w))
	var orn_opt := UI.option(AppDesign.LEVELS.map(func(l: Array) -> Array: return [tr(str(l[0])), l[1]]), _pend_orn, func(v: Variant) -> void:
		_pend_orn = str(v)
		_show_pending())
	orn_opt.name = "Ornament"
	orn_opt.tooltip_text = tr("The map editor and Play never use more than “Subtle”, so that the map keeps its room")
	orn_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_look_opts.add_child(UI.form_row(tr("Ornament"), orn_opt, w))
	var own := I18n.t("As the design (its own icons)") if LookChoice.has_icons(_picked_look) else I18n.t("As the design")
	var items: Array = [[own, ""], [tr("Built-in icons"), IconPacks.PLAIN]]
	for p: Dictionary in IconPacks.installed():
		items.append([str(p["name"]), str(p["id"])])
	var icon_opt := UI.option(items, _pend_icons, func(v: Variant) -> void:
		_pend_icons = str(v)
		_show_pending())
	icon_opt.name = "Icons"
	icon_opt.clip_text = true
	icon_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var more := UI.button(tr("More icon sets …"), "download", func() -> void: PackDialog.open(self, "icons", _refresh_appearance))
	_look_opts.add_child(UI.form_row(tr("Icons"), UI.hbox([icon_opt, more], 8), w))
	_look_opts.add_child(UI.muted(tr("The accent colour belongs to the design. Ornament: how much of the frames is drawn, also on handouts and waiting screens of the player display. An icon set changes the icons of the whole app."), true))
	if _picked_look == AppLooks.current:
		for t: Array in AppLooks.troubles():
			var l := UI.muted("%s: %s" % [t[0], t[1]], true)
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.add_theme_color_override("font_color", AppTheme.WARNING)
			_look_opts.add_child(l)


## The accent colour saved for a design ("" = the design's own colours).
func _saved_accent(look: String) -> String:
	var all: Variant = App.settings.get("accents", {})
	var v := str((all as Dictionary).get(look, "")) if all is Dictionary else ""
	return v if Color.html_is_valid(v) and LookChoice.tintable(look) else ""


## Is something picked that is not in use yet?
func _has_pending() -> bool:
	return _picked_look != AppLooks.current or _pend_accent != _saved_accent(_picked_look) \
		or _pend_orn != AppDesign.level or _pend_icons != IconPacks.chosen()


## The preview and the buttons follow the choices.
func _show_pending() -> void:
	var pending := _has_pending()
	_apply_btn.disabled = not pending
	_apply_btn.text = tr("Apply##look") if pending else tr("In use")
	_undo_btn.visible = pending
	_pending_note.text = tr("Preview only – “Apply” puts it to use.") if pending else ""
	_pending_note.visible = pending
	if not is_inside_tree():
		return
	var look := _picked_look
	var opts := {"accent": _pend_accent, "ornament": _pend_orn, "icons": _pend_icons}
	var want := DesignPreview.key_of(look, opts)
	_want_preview = want
	DesignPreview.request(self, look, func(t: Texture2D) -> void:
		if is_instance_valid(_big) and _want_preview == want:
			_big.texture = t, opts)


## “Apply”: design, colour, ornament and icons go into use together.
func _apply_look() -> void:
	if _picked_look.is_empty() or not _has_pending():
		return
	LookChoice.choose_all(self, _picked_look, _pend_accent if LookChoice.tintable(_picked_look) else null, _pend_orn, _pend_icons)


## The start screen (app/views/dashboard_view.gd): when it is shown, how it shows its tiles (StartViews), and what it shows
## behind a campaign without a world map.
func _start(body: VBoxContainer) -> void:
	body.add_child(UI.card(tr("Start screen"), UI.vbox([
		UI.check(tr("Show the start screen at every start of the app"), bool(App.get_setting("start_screen", true)),
			func(on: bool) -> void: App.set_setting("start_screen", on)),
	], 10), [], "house"))
	body.add_child(_start_tiles_card())
	body.add_child(_start_card())


## Where the tiles sit (three small pictures to choose from), the view of each tab, groups and the tilt.
func _start_tiles_card() -> Control:
	var places := UI.flow([], 12)
	places.name = "StartPlaces"
	var group := ButtonGroup.new()
	for p: Array in [["half", tr("Lower half"), tr("Small tiles and lists take the lower half, the title area gets smaller.")],
			["strip", tr("One strip"), tr("The title area stays large; small tiles and lists scroll in a strip as high as one row of large tiles.")],
			["side", tr("Column at the right"), tr("The title area stays at the left, all views stand in a high column at the right. A narrow window uses the lower half.")]]:
		places.add_child(_start_place_button(str(p[0]), str(p[1]), str(p[2]), group))
	var rows := UI.vbox([], 8)
	var opts := {}
	for t: Array in [["c", tr("Campaigns")], ["w", tr("Worlds")], ["p", tr("Players")]]:
		var tab := str(t[0])
		var o := UI.option(StartViews.VIEWS.map(func(v: Array) -> Array: return [I18n.t(str(v[1])), v[0]]), StartViews.view_of(tab),
			func(v: Variant) -> void: StartViews.set_view(tab, str(v)))
		opts[tab] = o
		rows.add_child(UI.form_row(str(t[1]), o, 200))
	var grouped := UI.check(tr("Group campaigns by world"), StartViews.grouped(), func(on: bool) -> void: App.set_setting("start_group", on))
	# the start screen changes these too (its icons right of the tabs)
	places.visibility_changed.connect(func() -> void:
		for tab: String in opts:
			UI.option_select(opts[tab], StartViews.view_of(tab))
		grouped.set_pressed_no_signal(StartViews.grouped()))
	return UI.card(tr("Tiles and lists"), UI.vbox([
		UI.label(tr("Position on the start screen"), "Bold"), places,
		UI.label(tr("View of each tab"), "Bold"), rows,
		grouped,
		UI.check(tr("Tiles tilt towards the pointer"), bool(App.get_setting("start_tilt", true)),
			func(on: bool) -> void: App.set_setting("start_tilt", on)),
	], 10), [], "layout-grid")


## A small drawing of the start screen with the tiles in this place, its name and what it means.
func _start_place_button(place: String, title: String, text: String, group: ButtonGroup) -> Button:
	var b := Button.new()
	b.name = "Place_" + place
	b.toggle_mode = true
	b.button_group = group
	b.button_pressed = StartViews.place() == place
	b.custom_minimum_size = UI.sv(250, 252)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var pic := Control.new()
	pic.custom_minimum_size = UI.sv(222, 126)
	pic.draw.connect(func() -> void:
		var u := pic.size / Vector2(100, 57)
		var box := func(x: float, y: float, w: float, h: float, c: Color) -> void: pic.draw_rect(Rect2(Vector2(x, y) * u, Vector2(w, h) * u), c)
		var soft := Color(AppTheme.TEXT, 0.22)
		var tile := AppTheme.ACCENT if b.button_pressed else Color(AppTheme.TEXT, 0.5)
		box.call(0, 0, 100, 57, AppTheme.BG.darkened(0.3))
		var big := place != "half"
		box.call(5, 8, 34 if big else 26, 6 if big else 4, Color(AppTheme.TEXT, 0.7))
		box.call(5, 17 if big else 14, 40, 2, soft)
		if big:
			box.call(5, 21, 36, 2, soft)
		box.call(5, 26 if big else 18, 14, 5, Color(AppTheme.ACCENT, 0.7))
		# the tiles: [x, y, width, number of rows]
		var t: Array = {"half": [5, 28, 90, 5], "strip": [5, 38, 90, 3], "side": [56, 8, 39, 8]}[place]
		for i in int(t[3]):
			box.call(t[0], t[1] + i * 5.4, t[2], 4, tile))
	b.toggled.connect(func(on: bool) -> void:
		pic.queue_redraw()
		if on and StartViews.place() != place:
			App.set_setting("start_place", place))
	var t := UI.label(title, "Bold")
	var sub := UI.muted(text, true)
	sub.add_theme_font_size_override("font_size", UI.s(12))
	var v := UI.vbox([pic, t, sub], 6)
	var pad := UI.margin(v, 12)
	for c: Control in [pic, t, sub, v, pad]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(pad))
	return b


func _start_card() -> Control:
	var pic_name := UI.muted("", true)
	var show_pic := func() -> void:
		var it := Library.get_item(str(App.get_setting("start_image", "")))
		pic_name.text = str(it.get("name", "")) if not it.is_empty() else tr("No picture chosen yet")
	show_pic.call()
	var chosen := func(item: Dictionary) -> void:
		App.set_setting("start_image", str(item["id"]))
		if is_instance_valid(pic_name):
			show_pic.call()
	var pick := UI.button(tr("Choose picture …"), "image", func() -> void:
		AssetPicker.pick(self, {"kind": "image"}, chosen, tr("Picture for the start screen")))
	AssetPicker.drop_on(pick, {"kind": "image"}, chosen)
	var pic_row := UI.hbox([pick, pic_name], 10)
	pic_row.visible = str(App.get_setting("start_fallback", "cover")) == "image"
	var fallback := UI.option([[tr("Cover picture of the campaign, blurred"), "cover"], [tr("Background of the design"), "design"],
		[tr("Own picture, blurred"), "image"]], str(App.get_setting("start_fallback", "cover")), func(v: Variant) -> void:
			App.set_setting("start_fallback", str(v))
			pic_row.visible = str(v) == "image")
	return UI.card(I18n.t("Background##start"), UI.vbox([
		UI.check(tr("Moving background (the view wanders over the world map)"), bool(App.get_setting("start_motion", true)),
			func(on: bool) -> void: App.set_setting("start_motion", on)),
		UI.form_row(tr("Without a world map"), fallback, 200),
		pic_row,
		UI.muted(tr("Behind a campaign the start screen shows its world map and wanders from place to place over it. A campaign whose world has no world map with a picture shows what you choose here."), true),
	], 10), [], "image")


## Icons: as the design draws them, the built-in ones, or an icon set; a row of samples in the current style.
## One row of the design list: a small picture, the name and a check at the design in use. Click = show it on the right.
func _tile(look: String, name: String) -> Control:
	var pic := TextureRect.new()
	pic.custom_minimum_size = UI.sv(40.0, 40.0 * DesignPreview.H / DesignPreview.W)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pic.name = "Pic"
	var l := UI.label(name)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mark := UI.icon_rect("check", 16, AppTheme.ACCENT)
	mark.visible = look == AppLooks.current
	mark.tooltip_text = tr("In use")
	var p := UI.panel(UI.hbox([pic, l, mark], 8), "")
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	p.tooltip_text = name
	p.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_pick(look))
	_tiles[look] = p
	return p


## Show a design in the preview (without switching to it). Colour, ornament and icons start as they are saved.
func _pick(look: String) -> void:
	_picked_look = look
	_pend_accent = _saved_accent(look)
	_pend_orn = AppDesign.level
	_pend_icons = IconPacks.chosen()
	for id: String in _tiles:
		var on := id == look
		(_tiles[id] as PanelContainer).add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3 if on else Color(AppTheme.SURFACE3, 0.0), 6,
			AppTheme.ACCENT if on else Color.TRANSPARENT, 1 if on else 0, 6, 3))
	var name := look
	for c: Array in AppLooks.choices():
		if str(c[1]) == look:
			name = str(c[0])
	_big_name.text = name
	_big_name.tooltip_text = name
	_fill_look_options()
	_show_pending()


## Design or icon packages were installed or removed: the Appearance tab is built again.
func _refresh_appearance() -> void:
	if not is_inside_tree() or not _bodies.has("appearance"):
		return
	var body: VBoxContainer = _bodies["appearance"]
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	_tiles.clear()
	_appearance(body)
	_load_previews()


## The pictures of all designs (drawn once, then cached).
func _load_previews() -> void:
	for look: String in _tiles:
		var pic := (_tiles[look] as Node).find_child("Pic", true, false) as TextureRect
		DesignPreview.request(self, look, func(t: Texture2D) -> void:
			if is_instance_valid(pic):
				pic.texture = t)
	_show_pending()

# ---------------------------------------------------------------- table (player display)

func _table(body: VBoxContainer) -> void:
	_intro(body, "tv", tr("The player display is a second window on the TV lying on the table. Players see the map with fog of war, while you keep everything on your screen. Here you set up the screen, the size of a grid cell on the TV and what the players see by default."))
	var screens: Array = []
	for s in Play.screens():
		screens.append([s["label"], s["index"]])
	var screen := UI.option(screens, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)))
	screen.clip_text = true
	var wmode := UI.option(PlayPanel.localized(Play.WINDOW_MODES), Play.window_mode(), func(v: Variant) -> void: Play.set_window_mode(str(v)))
	var preview := UI.button(tr("Preview"), "monitor", func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))), "", tr("Player display as a normal window on this screen (for testing / a single monitor)"))
	body.add_child(UI.card(tr("Screen"), UI.vbox([
		UI.form_row(tr("TV screen"), screen, 160),
		UI.form_row(tr("Window"), wmode, 160),
		UI.muted(tr("Connect the TV as a second screen. Play opens the player display there; “Preview” shows it as a window on this screen."), true),
		UI.hbox([preview], 8),
	], 10), [], "monitor"))
	var p := Play.profile()
	var ctext := PlayCalibration.describe(p, float(Play.screen_size().x))
	if not PlayCalibration.is_calibrated(p):
		ctext = tr("%s – until then “Physical 1:1” assumes a 43″ TV.") % ctext
	var calib := UI.muted(ctext, true)
	calib.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	body.add_child(UI.card(tr("Physical size"), UI.vbox([
		UI.muted(tr("So that one grid cell on the TV is as big as a miniature's base (e.g. 1 inch), tell the app the size of your TV once. A test square to measure helps."), true),
		calib,
		UI.flow([UI.button(tr("Calibrate …"), "ruler", func() -> void: PlayCalibrationDialog.open(self), "", tr("Set the TV size and cell size so that one cell measures e.g. exactly 1 inch"))], 8),
	], 10), [], "ruler"))
	var view := UI.vbox([], 8)
	view.add_child(UI.form_row(tr("View"), UI.option(PlayPanel.localized(Play.TV_MODES), Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v))), 160))
	for t: Array in [["smooth", "Smooth panning", "The view glides to the new position instead of jumping"], ["ping_pan", "Pan to pings", "If a ping lies outside the TV view, the view pans there"],
			["show_initiative", "Initiative strip", "Turn order with names and the current turn; monster HP stays hidden"], ["show_banner", "Scene title", "The scene's title as a banner at the top"]]:
		var key := str(t[0])
		var tg := UI.toggle(tr(str(t[1])), bool(Play.tv.get(key, false)), func(on: bool) -> void: Play.set_tv_option(key, on))
		tg.tooltip_text = tr(str(t[2]))
		view.add_child(tg)
	view.add_child(UI.muted(tr("These are the defaults; during a game the TV tab in Play changes them on the fly."), true))
	body.add_child(UI.card(tr("Players' view"), view, [], "eye"))
	var weather := PlayWeatherPanel.device_rows()
	weather.add_child(UI.muted(tr("These switches belong to this computer. Kind, wind, snow and everything else of a scene are in the “Weather” tab in Play."), true))
	# the economy switch is also on the "Graphics & performance" page (and in Play): show what is in force
	weather.visibility_changed.connect(func() -> void: PlayWeatherPanel.sync_device(weather))
	body.add_child(UI.card(tr("Weather"), weather, [], "cloud-rain"))

# ---------------------------------------------------------------- graphics & performance

## Graphics & performance (GfxSettings, gfx/README.md): a profile and its single values, once for the main view and once
## for the player display, and below them what cannot differ between the two. Every row is built from GfxSettings.DEFS
## and filled again by _gfx_sync: several values have a second place (the display menu and the weather tab in Play, the
## Animation button of the quick bars), and both places always show the same.
func _graphics(body: VBoxContainer) -> void:
	_intro(body, "activity", tr("How sharp and how smooth the map is drawn, set separately for your own view and for the player display. A profile sets all values of a view at once; change a single value and the profile reads “Custom”."))
	body.add_child(_gfx_card(GfxSettings.MAIN, tr("Main view"), "map", tr("Your map in the map editor, in the scene editor and in Play.")))
	body.add_child(_gfx_card(GfxSettings.TV, tr("Player display"), "tv", tr("The map your players see on the TV.")))
	body.add_child(_gfx_card(GfxSettings.APP, I18n.t("Behaviour##graphics"), "sliders-horizontal", tr("These count for both views.")))
	GfxSettings.bus().changed.connect(_gfx_sync_later)
	Play.tv_changed.connect(_gfx_sync_later)         # another display was chosen: its own resolution
	body.visibility_changed.connect(_gfx_sync_later)
	_gfx_sync()


## One card of the page: the profile (where the view has profiles), the choices, then the switches.
func _gfx_card(view: String, title: String, icon_name: String, about: String) -> Control:
	var box := UI.vbox([UI.muted(about, true)], 12)
	if GfxSettings.TABLES.has(view):
		var e := {"view": view, "id": "profile"}
		var o := UI.option(GfxSettings.profiles(view), GfxSettings.profile(view), func(v: Variant) -> void: GfxSettings.set_profile(view, str(v)))
		box.add_child(_gfx_part(e, o, UI.form_row(I18n.t("Profile##graphics"), _gfx_option(o), GFX_LABEL_W)))
	var switches := false
	for id: String in GfxSettings.ids(view):
		var e := {"view": view, "id": id}
		if GfxSettings.is_switch(view, id):
			if not switches:
				box.add_child(UI.sep())
			switches = true
			var t := UI.toggle(GfxSettings.label(view, id), GfxSettings.flag(view, id), func(on: bool) -> void: GfxSettings.set_value(view, id, on))
			t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			box.add_child(_gfx_part(e, t, t))
		else:
			var o := UI.option(GfxSettings.choices(view, id), GfxSettings.choice_of(view, id), func(v: Variant) -> void: GfxSettings.set_value(view, id, v))
			box.add_child(_gfx_part(e, o, UI.form_row(GfxSettings.label(view, id), _gfx_option(o), GFX_LABEL_W)))
	return UI.card(title, box, [], icon_name)


## A row with its sentence below, folded away while the value changes nothing (GfxSettings.shown).
func _gfx_part(e: Dictionary, control: Control, row: Control) -> Control:
	var hint := UI.muted("", true)
	hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	control.name = "Gfx_%s_%s" % [e["view"], e["id"]]
	hint.name = "GfxHint_%s_%s" % [e["view"], e["id"]]
	var fold := UI.collapsible(UI.vbox([row, hint], 4), true)
	fold.name = "GfxRow_%s_%s" % [e["view"], e["id"]]
	e.merge({"control": control, "hint": hint, "fold": fold})
	_gfx.append(e)
	return fold


## A long choice ends in "…" instead of widening the page.
func _gfx_option(o: OptionButton) -> OptionButton:
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.clip_text = true
	o.fit_to_longest_item = false
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return o


## Something changed, maybe several things in a row: fill the rows once, and only while the page is shown (it is filled
## when it is shown again).
func _gfx_sync_later() -> void:
	if _gfx_queued or not (_bodies["graphics"] as Control).is_visible_in_tree():
		return
	_gfx_queued = true
	_gfx_sync.call_deferred()


## Every row shows what is in force now (no signal is sent, nothing is written).
func _gfx_sync() -> void:
	_gfx_queued = false
	for e: Dictionary in _gfx:
		var view := str(e["view"])
		var id := str(e["id"])
		var hint: Label = e["hint"]
		if id == "profile":
			var o: OptionButton = e["control"]
			var p := GfxSettings.profile(view)
			UI.option_set_items(o, GfxSettings.profiles(view), p)
			o.set_item_disabled(o.item_count - 1, true)      # "Custom" is what the values read as, not a choice
			hint.text = GfxSettings.profile_hint(view, p)
			continue
		var fold: Collapsible = e["fold"]
		var shown := GfxSettings.shown(view, id)
		if fold.expanded != shown:
			fold.set_expanded(shown, (_bodies["graphics"] as Control).is_visible_in_tree())
		if e["control"] is OptionButton:
			UI.option_set_items(e["control"], GfxSettings.choices(view, id), GfxSettings.choice_of(view, id))
		else:
			(e["control"] as BaseButton).set_pressed_no_signal(GfxSettings.flag(view, id))
		hint.text = GfxSettings.hint(view, id)
		hint.visible = not hint.text.is_empty()

# ---------------------------------------------------------------- content

func _content(body: VBoxContainer) -> void:
	_intro(body, "library", tr("Where rules, assets and packages come from: compendium sources load rules text, marketplace sources offer maps, tokens and sounds, packages bring monsters, NPCs, worlds and adventures."))
	_packages_link = _link_row("package", tr("My packages"), tr("Build, import and update packages (.timp)"),
		_view_title("market"), func() -> void: App.navigate("market", {"tab": "packages"}))
	_packages_link.visible = developer_mode()
	body.add_child(UI.card(tr("Sources"), UI.vbox([
		_link_row("book-open", tr("Compendium sources"), tr("Which rule sources are loaded (e.g. SRD 5.2.1) and their update"),
			_view_title("compendium"), func() -> void: App.navigate("compendium", {"tab": "sources"})),
		_link_row("store", tr("Marketplace sources"), tr("Asset shops and feeds, downloads folder and logins"),
			_view_title("market"), func() -> void: App.navigate("market", {"tab": "sources"})),
		_packages_link,
	], 10), [], "library"))
	body.add_child(UI.card(I18n.t("Grounds & footsteps"), UI.vbox([
		_link_row("footprints", I18n.t("How steps sound"), I18n.t("Stone, grass, wood …: sounds, volume and own grounds. Player characters are heard when they walk with the walk tool in Play."),
			I18n.t("Edit …##grounds"), func() -> void: LibGroundsPanel.open_dialog(self)),
	], 10), [], "footprints"))
	body.add_child(_terms_card())
	body.add_child(SheetSettingsCard.build())      # character sheets: views per place, rules packages, templates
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
	], 10), [], "film"))
	_update_ffmpeg()

## Linked terms: rules, conditions, spells, monsters, items, damage types and weapon masteries of the compendium in texts
## (TermLinker) – everywhere, and separately in notes, wiki pages and scene texts.
func _terms_card() -> Control:
	var notes := UI.toggle(tr("… also in notes, wiki and scenes"), bool(App.get_setting(TermLinker.SETTING_NOTES, true)),
		func(on: bool) -> void: App.set_setting(TermLinker.SETTING_NOTES, on))
	notes.name = "TermLinksNotes"
	notes.disabled = not bool(App.get_setting(TermLinker.SETTING, true))
	var all := UI.toggle(tr("Link terms in texts"), bool(App.get_setting(TermLinker.SETTING, true)), func(on: bool) -> void:
		App.set_setting(TermLinker.SETTING, on)
		notes.disabled = not on)
	all.name = "TermLinks"
	return UI.card(tr("Linked terms"), UI.vbox([
		UI.muted(tr("Rules, conditions, spells, monsters, items, damage types and weapon masteries of your compendium sources are marked in texts (compendium, Play, character sheets). Point at one for a short explanation; “Pin” keeps it open, “Open” shows the entry."), true),
		all,
		notes,
		UI.muted(tr("Texts already open show the change when they are shown again."), true),
	], 8), [], "link")

# ---------------------------------------------------------------- accounts

func _accounts(body: VBoxContainer) -> void:
	_intro(body, "key", tr("Connections to services. With GitHub you publish your packages in a public repository of your own, so that others can add it to their marketplace."))
	var box := UI.vbox([], 10)
	body.add_child(UI.card("GitHub", box, [], "cloud-upload"))
	_github_card(box)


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
				UI.confirm(self, tr("Disconnect GitHub"), tr("Remove the token from this Mac? Published packages stay on GitHub. You can delete the token on GitHub too."), func() -> void:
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


func _confirm_text(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(420)
	return l


func _token_way(num: String, title: String, text: String, button: String, url: String) -> Control:
	var n := UI.label(num, "H2")
	n.custom_minimum_size.x = UI.s(22)
	n.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var col := UI.vbox([UI.label(title, "Bold"), UI.muted(text, true)], 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := UI.button(button, "external-link", func() -> void: OS.shell_open(url))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.panel(UI.margin(UI.hbox([n, col, b], 12), 10), "Card")

# ---------------------------------------------------------------- about

func _about(body: VBoxContainer) -> void:
	var logo := AppIcon.rect(48)
	var title := UI.h1("Table Imp")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	body.add_child(UI.hbox([logo, UI.vbox([title, UI.muted(tr("Version %s") % App.VERSION)], 2)], 14))
	body.add_child(UI.flow([
		UI.button(tr("Project page"), "external-link", func() -> void: OS.shell_open("https://github.com/Ga-Re/Table-Imp")),
		UI.button(tr("Report a problem"), "external-link", func() -> void: OS.shell_open("https://github.com/Ga-Re/Table-Imp/issues")),
	], 8))
	body.add_child(_updates_card())
	body.add_child(_developer_card())
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.selection_enabled = true
	rt.meta_clicked.connect(func(meta: Variant) -> void: OS.shell_open(str(meta)))
	_licenses_rt = rt
	_refresh_licenses()
	# an installed, updated or removed compendium package changes the notes (its attribution); the view lives all run
	if not Compendium.changed.is_connected(_refresh_licenses):
		Compendium.changed.connect(_refresh_licenses)
	if not RuleSets.bus().changed.is_connected(_refresh_licenses):
		RuleSets.bus().changed.connect(_refresh_licenses)
	body.add_child(UI.panel(UI.margin(rt, 12), "Card"))


## Updates: look at start, test versions, "Check now"; a found update opens its changes.
func _updates_card() -> Control:
	var status := UI.muted("", true)
	var show := UI.primary(tr("Show changes and install …"), "download", func() -> void: UpdateDialog.open(self, AppUpdate.found))
	var refresh := func() -> void:
		show.visible = not AppUpdate.found.is_empty()
		if not AppUpdate.found.is_empty():
			status.text = tr("Version %s is available.") % str(AppUpdate.found["version"])
	var check := UI.button(tr("Check now"), "refresh-cw")
	check.pressed.connect(func() -> void:
		check.disabled = true
		status.remove_theme_color_override("font_color")
		status.text = tr("Looking for a new version …")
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
			status.text = I18n.t(str(r["error"]))
			status.add_theme_color_override("font_color", AppTheme.DANGER)
		elif (r["update"] as Dictionary).is_empty():
			status.text = tr("Table Imp is up to date (version %s).") % App.VERSION
		refresh.call())
	refresh.call()
	return UI.card(tr("Updates"), UI.vbox([
		UI.muted(tr("New versions come from the project page on GitHub. Before installing you see what changed; a running game is saved first."), true),
		UI.toggle(tr("Look for updates when the app starts (at most once a day)"), bool(App.get_setting(AppUpdate.SETTING_AUTO, true)),
			func(on: bool) -> void: App.set_setting(AppUpdate.SETTING_AUTO, on)),
		UI.toggle(tr("Offer test versions too (pre-releases, may have errors)"), bool(App.get_setting(AppUpdate.SETTING_PRE, false)),
			func(on: bool) -> void:
				App.set_setting(AppUpdate.SETTING_PRE, on)
				AppUpdate.found = {}
				status.text = ""
				refresh.call()),
		UI.hbox([check, show], 8),
		status,
	], 10), [], "download")


## Developer settings: one switch that shows the tools for own designs and for publishing packages on GitHub.
func _developer_card() -> Control:
	return UI.card(tr("Developer settings"), UI.vbox([
		UI.toggle(tr("Show developer settings"), developer_mode(), func(on: bool) -> void:
			App.set_setting(DEVELOPER_MODE, on)
			SlowLog.sync(get_tree().current_scene if get_tree().current_scene != null else get_tree().root)),
		UI.muted(tr("Shows the tools for making your own designs and for publishing packages on GitHub: the Accounts tab, “Own designs”, “My packages” in the marketplace."), true),
		UI.muted(tr("It also notes reactions that take longer than 0.15 seconds in a file on this computer (no texts, no titles)."), true),
		UI.button(tr("Show the log of slow reactions"), "folder-open", func() -> void:
			if FileAccess.file_exists(SlowLog.path()):
				UI.reveal(SlowLog.path())
			else:
				App.toast(tr("No slow reactions noted yet."))),
	], 8), [], "wrench")

# ---------------------------------------------------------------- designs

## Round colour buttons: the offered accents and one of the user's own.
func _accent_row() -> Control:
	var look := _picked_look
	var row := UI.flow([], 8)
	row.name = "Accent"
	var listed := false
	var dots: Array[Button] = []
	for a: Array in AppLooks.ACCENTS:
		var hex := str(a[1])
		listed = listed or hex == _pend_accent
		var own := str(((LookChoice.doc_of(look).get("colors", {}) as Dictionary)).get("accent", "")) if hex.is_empty() else ""
		var b := Button.new()
		b.theme_type_variation = "Flat"
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = UI.sv(30, 30)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = I18n.t(str(a[0]))
		b.set_meta("accent", hex)
		var col := Color.html(hex) if not hex.is_empty() else (Color.html(own) if Color.html_is_valid(own) else AppTheme.MUTED)
		b.draw.connect(func() -> void:
			var c := b.size * 0.5
			if hex == _pend_accent:
				b.draw_circle(c, UI.s(14), AppTheme.TEXT, false, UI.s(2), true)
			b.draw_circle(c, UI.s(10), col, true, -1.0, true))
		dots.append(b)
		row.add_child(b)
	var pick := UI.color_button(_pend_accent if not _pend_accent.is_empty() else "#c6d3db")
	pick.tooltip_text = tr("Any other colour")
	pick.custom_minimum_size = UI.sv(56, 30)
	var own_note := UI.muted(tr("own colour"))
	own_note.visible = not listed
	var chosen := func(hex: String) -> void:
		_pend_accent = hex
		own_note.visible = not AppLooks.ACCENTS.any(func(a: Array) -> bool: return str(a[1]) == hex)
		for d: Button in dots:
			d.queue_redraw()
		_show_pending()
	for d: Button in dots:
		d.pressed.connect(chosen.bind(str(d.get_meta("accent"))))
	# only when the picker closes: one preview for the colour that was settled on
	pick.popup_closed.connect(func() -> void:
		var hex := "#" + pick.color.to_html(false)
		if hex != (_pend_accent if not _pend_accent.is_empty() else "#c6d3db"):
			chosen.call(hex))
	row.add_child(pick)
	row.add_child(own_note)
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


## Worker thread: zips every file of the workspace except cache/ and temp files. Quitting stops it; an older backup of
## that name stays until the new one is complete (SafeZip).
static func _zip_workspace(src: String, target: String, view: Object) -> void:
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
		_backup_state.text = tr("Backup failed: %s") % error_string(err)
		App.toast(_backup_state.text, "error")
		return
	if not skipped.is_empty():
		var names := ", ".join(skipped.slice(0, 5)) + (" …" if skipped.size() > 5 else "")
		_backup_state.text = tr("Backup saved, but incomplete: %s (%d files). %d files could not be read: %s") % [target, count, skipped.size(), names]
		App.toast(tr("The backup is incomplete: %d files could not be read.") % skipped.size(), "warning")
		return
	_backup_state.text = tr("Backup saved: %s (%d files)") % [target, count]
	App.toast(tr("Backup saved."), "success")
