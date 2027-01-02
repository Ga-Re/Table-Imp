extends Control
## Application shell: sidebar navigation, lazily created views, toasts, global file drop.

const SIDEBAR_W := 216.0
const SIDEBAR_W_COLLAPSED := 56.0
## Below this logical window width the sidebar collapses automatically (animated) so the views get
## the room they need; it expands again (if the user had it expanded) when the window grows.
const AUTO_COLLAPSE_W := 1300.0
## Smallest supported window (logical px). Views must fit it with the sidebar collapsed.
const MIN_W := 1100
const MIN_H := 680
## Global overlay controls (full-rect, above the views, below the toasts). Modules append their script.
const OVERLAYS := ["res://dice/dice_tray.gd"]
## The start screen (app/views/dashboard_view.gd): shown over the whole window, without the sidebar.
const START_VIEW := "dashboard"
## App.set_continuous key while the sidebar animates.
const SIDEBAR_ANIM_KEY := "sidebar_anim"
## While animating, the title next to the logo and the texts of the entries show only from this sidebar width on
## (logical px); below it they would be clipped to nothing anyway.
const SIDEBAR_TEXT_MIN_W := 80.0

## Views that take ~50-100 ms to make: made in a quiet moment after the start.
const PREBUILT: PackedStringArray = ["campaigns", "play", "settings", "generators"]

var _views: Dictionary = {}              # id -> Control
var _nav_buttons: Dictionary = {}        # id -> Button
var _nav_subs: Dictionary = {}           # id -> Label: the small second line under "World", "Campaign" and "Wiki"
var _nav_sub_on: Dictionary = {}         # id -> bool: its entry is laid out with / without the second line
var _current := ""
var _nav_now := ""                       # the entry of the sidebar that belongs to it
var _content: Control
var _overlays: Array[Control] = []
var _toasts: VBoxContainer
var _notices: VBoxContainer
var _sidebar: PanelContainer
var _sidebar_line: ColorRect             # the line between sidebar and views (hidden with the sidebar on the start screen)
var _title_label: Label
var _collapse_btn: Button
var _help_btn: Button
var _brand: BoxContainer
var _brand_margin: MarginContainer
var _collapsed := false                  # user preference (persisted)
var _narrow := false                     # window narrower than AUTO_COLLAPSE_W
var _narrow_override := false            # user expanded the sidebar while the window is narrow
var _dl_badge: Label
var _sidebar_tween: Tween
var _pattern: Control                    # pattern of the design behind the view (null = none)
var _frame: Control                      # window frame of the design around the view (null = none)
## Sidebar badges (view id -> text), see set_nav_badge(). Static: survives the rebuild on a language switch.
static var _badge_texts: Dictionary = {}
## True once the shell has been built in this app process. Static: survives the scene reload that a design, language
## or first-start switch makes, so only the very first build maximizes the window.
static var _window_opened := false
## What the open view showed when the shell was taken down for a design, language or light / dark switch: {id, args}.
static var _resume: Dictionary = {}
var _window_save_timer: Timer
var _display_scale := 1.0
var _nav_badges: Dictionary = {}         # view id -> Label


func _enter_tree() -> void:
	_apply_scale()


func _apply_scale() -> void:
	# A fresh shell bakes the whole scale into the theme, including any previous live adjustment.
	if not App.is_headless():
		var screen := DisplayServer.window_get_current_screen()
		_display_scale = fitting_scale(DisplayServer.screen_get_scale(screen), DisplayServer.screen_get_usable_rect(screen).size)
	get_window().content_scale_factor = 1.0
	UI.scale = _effective_scale(float(App.get_setting("ui_scale", 1.0)))
	get_tree().root.theme = AppTheme.build()


## The scale of the display, smaller when the smallest window would not fit (Windows at 200 % on a Full HD screen).
static func fitting_scale(scale: float, room: Vector2i) -> float:
	return minf(scale, maxf(1.0, minf(float(room.x) / MIN_W, float(room.y) / MIN_H)))


func _effective_scale(factor: float) -> float:
	return clampf(_display_scale * factor, 0.5, 4.0)


func _update_min_size(target: float) -> void:
	var win := get_window()
	var minimum := Vector2i(roundi(MIN_W * target), roundi(MIN_H * target))
	# At large scales the preferred minimum can exceed a laptop's usable screen.
	if not App.is_headless():
		var frame := win.get_size_with_decorations() - win.size
		minimum = minimum.min(DisplayServer.screen_get_usable_rect(win.current_screen).size - frame)
	win.min_size = minimum


func _on_setting_changed(key: String) -> void:
	if key == "ui_scale":
		_on_interface_scale(float(App.get_setting("ui_scale", 1.0)))


func _on_interface_scale(factor: float) -> void:
	# Controls were built in UI.scale units. Apply only the difference to the main window's
	# canvas so the existing views (including unsaved edits) and the player window stay alive.
	var target := _effective_scale(factor)
	get_window().content_scale_factor = target / UI.scale
	_update_min_size(target)


func _ready() -> void:
	var win := get_window()
	var again := _window_opened                      # built anew (design, language): the view stays the same
	win.title = "Table Imp"
	_update_min_size(UI.scale)
	var starting := StartWindow.active() and take_window_start(false)
	if starting:
		modulate.a = StartWindow.UNSEEN          # only the icon is seen until the first view is complete
		await StartWindow.prepare(win)
		_apply_scale()                           # it may stand on another screen now
		_update_min_size(UI.scale)
	elif take_window_start(App.is_headless()):
		# the window as the user left it last time (WindowState); nothing usable saved → maximized.
		# integrate (wave 7): deferred — maximizing inside _ready made the engine add a child to the busy root
		# ("Parent node is busy setting up children" in the exported app's log)
		if not WindowState.restore(win):
			win.set_deferred("mode", Window.MODE_MAXIMIZED)
	if not App.is_headless():
		win.files_dropped.connect(_on_files_dropped)
	if not App.configured:
		_build_welcome()
		if starting:
			await StartWindow.ready_to_show(self)
			StartWindow.reveal(win, self)
		return
	if not starting:
		_warm_up_later()
	SlowLog.sync(self)                           # developer mode: notes slow reactions in a file
	GfxSettings.start()                          # Settings → Graphics & performance: the values in force
	_collapsed = bool(App.get_setting("sidebar_collapsed", false))
	WikiMigrate.run()                            # worlds above campaigns (December 2026), once, with a backup
	App.workspace_changed.connect(_on_workspace_changed)
	StartChecks.migrate_data()                   # scene editor: map tokens / areas → the scenes (December 2026), once, with a backup
	_build()
	App.navigate_requested.connect(_on_navigate)
	App.toast_requested.connect(_on_toast)
	App.offer_requested.connect(_on_toast)
	App.ask_requested.connect(_on_ask)
	App.setting_changed.connect(_on_setting_changed)
	KeyMap.watch(get_tree())                     # tooltips name the keys the user has assigned
	SettingsWindow.after_rebuild()
	WorldWindow.after_rebuild()
	Extensions.after_rebuild()
	Downloads.job_added.connect(func(_j: Dictionary) -> void: _update_download_badge())
	Downloads.job_finished.connect(func(_j: Dictionary) -> void: _update_download_badge())
	get_viewport().size_changed.connect(_on_window_resized)
	_on_window_resized(false)
	_on_navigate(last_view() if again else first_view(), _resume.get("args", {}) if again and str(_resume.get("id", "")) == last_view() else {})
	_resume = {}
	AppLooks.watch_system()
	if starting:
		ViewWarmup.start()                       # while the icon is shown: a click on a tile right after it waits less
		await StartWindow.ready_to_show(_views.get(_current))
		await StartWindow.reveal(win, self)
		_warm_up_later()
	if not App.is_headless():
		Extensions.start_all.call_deferred()
	StartChecks.run.call_deferred()          # once per app start: missing language/design, updates
	Intro.offer(_current)


## The shell is about to be built anew (AppLooks.choose): nothing unsaved is lost, and the open view comes back with what
## it showed. The system may ask for it at any moment (light / dark), so this must not rely on the user having finished.
func before_rebuild() -> void:
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null:
		focused.release_focus()                      # a text being typed is taken over
	for id: String in _views:
		var v: Control = _views[id]
		for method: String in ["_on_workspace_leaving", "save_sync"]:
			if v.has_method(method):
				v.call(method)
				break
	var asset: Control = _views.get("asset_editor")
	if asset != null and asset.has_method("save"):
		asset.call("save")
	_resume = {"id": _current, "args": _shown_in(_current)}


## Navigation args that open again what a view shows now ({} = the view remembers it itself, or has nothing open).
func _shown_in(id: String) -> Dictionary:
	var v: Variant = _views.get(id)
	if v == null:
		return {}
	var args := {}
	match id:
		"wiki": args = {"page_id": v.get("_page_id")}
		"map_editor": args = {"map_id": v.get("map_id")}
		"asset_editor": args = {"asset_id": v.get("_item_id")}
		"compendium": args = {"entry_id": v.get("_selected_id")}
		"scene_editor": args = {"scene_id": v.get("scene").scene_id()} if v.get("scene") != null else {}
		"world": args = {"tab": v.call("current_tab")}
	return {} if args.is_empty() or args.values()[0] == null or str(args.values()[0]).is_empty() else args


## A method, not a lambda: the connection ends with this shell (a design or language switch builds a new one).
func _on_workspace_changed() -> void:
	WikiMigrate.run()


## The view the app opens with: the start screen (Settings → Start screen), else the view used last.
static func first_view() -> String:
	if bool(App.get_setting("start_screen", true)):
		return START_VIEW
	return last_view()


## The view used last. (The settings were a view until December 2026.)
static func last_view() -> String:
	var id := str(App.get_setting("last_view", START_VIEW))
	return START_VIEW if id == "settings" else id


## Whether this build of the shell maximizes the window: only the first one in the app process (cold start, the splash
## stays centred). A rebuild (design, language, first-start setup) keeps window mode, size and position exactly as the
## user left them. Marks the shell as built either way.
static func take_window_start(headless: bool) -> bool:
	var first := not _window_opened
	_window_opened = true
	return first and not headless


## Remember the window a moment after it was resized (WindowState; also saved when the app closes).
func _save_window_soon() -> void:
	if App.is_headless() or not is_inside_tree():
		return
	if _window_save_timer == null:
		_window_save_timer = Timer.new()
		_window_save_timer.one_shot = true
		_window_save_timer.wait_time = 1.0
		_window_save_timer.timeout.connect(func() -> void: WindowState.save(get_window()))
		add_child(_window_save_timer)
	_window_save_timer.start()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	add_child(UI.full_rect(bg))
	_pattern = AppDesign.backdrop()
	if _pattern != null:
		add_child(UI.full_rect(_pattern))

	var root := UI.hbox([], 0)
	add_child(UI.full_rect(root))

	# ---- sidebar
	var side := UI.vbox([], 2)
	var brand := UI.hbox([AppIcon.rect(24)], 10)
	_title_label = UI.label("Table Imp", "H3")
	# clipped and filling the row: no minimum width, so the sidebar can animate below the width of the title
	_title_label.clip_text = true
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand.add_child(_title_label)
	_brand = brand
	_brand_margin = UI.margin(brand, 0, 8, 10)
	side.add_child(_brand_margin)

	var group := ButtonGroup.new()
	var last_group := 0
	var bottom: Array[Button] = []
	for def in Views.LIST:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		var title := I18n.t(def["title"])
		b.text = title
		b.icon = UI.icon(def["icon"], 18)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = title
		b.set_meta("title", title)
		b.pressed.connect(App.navigate.bind(def["id"], {}))
		_nav_buttons[def["id"]] = b
		if int(def["group"]) == 9:
			bottom.append(b)
			continue
		if int(def["group"]) != last_group:
			last_group = int(def["group"])
			side.add_child(UI.sep())
		side.add_child(b)
	side.add_child(UI.spacer())

	# downloads indicator (jumps to the marketplace downloads tab)
	_dl_badge = UI.label("", "Small")
	_dl_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_dl_badge.clip_text = true                  # like the title: never wider than the animated sidebar
	_dl_badge.visible = false
	side.add_child(_dl_badge)
	_help_btn = UI.button(tr("Introduction"), "circle-help", func() -> void: Intro.toggle(_current), "Nav", tr("What this view can do, page by page (?)"))
	_help_btn.name = "NavIntro"
	_help_btn.icon = UI.icon("circle-help", 18)
	_help_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_help_btn.clip_text = true
	side.add_child(_help_btn)
	for b in bottom:
		side.add_child(b)
	_collapse_btn = UI.icon_button("panel-left", tr("Collapse / expand sidebar"), _toggle_sidebar, 18)
	_collapse_btn.theme_type_variation = "Nav"         # same inner margins as the entries above it: one column of icons
	_collapse_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	side.add_child(_collapse_btn)

	_sidebar = UI.panel(side, "Sidebar")
	root.add_child(_sidebar)
	_sidebar_line = ColorRect.new()
	_sidebar_line.color = AppTheme.BORDER
	_sidebar_line.custom_minimum_size.x = maxf(1.0, UI.scale * 0.5)
	root.add_child(_sidebar_line)

	# ---- content
	_content = Control.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.clip_contents = true
	root.add_child(_content)
	_frame = AppDesign.window_frame()
	if _frame != null:
		_content.add_child(UI.full_rect(_frame))

	# ---- global overlays (generic hook, wave 7): tools above every view that bring their own
	# shortcut and click-through root (mouse_filter IGNORE), e.g. the dice tray (⌘⇧D).
	for path: String in OVERLAYS:
		if ResourceLoader.exists(path):
			var ov: Variant = (load(path) as GDScript).new()
			if ov is Control:
				_overlays.append(ov)
				ov.z_index = 120                 # above the panels that lie over a map (EdWorkspace)
				add_child(UI.full_rect(ov))

	# ---- toasts
	_toasts = UI.vbox([], 8)
	_toasts.alignment = BoxContainer.ALIGNMENT_END
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_toasts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toasts.offset_right = -UI.s(18)
	_toasts.offset_bottom = -UI.s(18)
	_toasts.z_index = 210                        # above everything, also the quick search (WikiQuick)
	add_child(_toasts)
	# notices that stay until they are dealt with (e.g. an index file that could not be read), top centre
	_notices = UI.vbox([], 8)
	_notices.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_notices.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_notices.offset_top = UI.s(14)
	_notices.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notices.z_index = 210
	add_child(_notices)
	_show_notices()
	App.language_changed.connect(_show_notices)     # notices given as Callables read in the new language
	App.notice_requested.connect(_on_notice)
	App.notice_cleared.connect(_on_notice_cleared)
	_sidebar.clip_contents = true
	_build_nav_subtitles()
	_apply_sidebar(false)


func _toggle_sidebar() -> void:
	if _narrow and not _collapsed:
		# narrow window: the toggle only overrides the automatic collapse for now
		_narrow_override = not _narrow_override
	else:
		_collapsed = not _collapsed
		_narrow_override = _narrow and not _collapsed
		App.set_setting("sidebar_collapsed", _collapsed)
	_apply_sidebar(true)


## Effective state: collapsed by the user, or automatically because the window is narrow.
func is_sidebar_collapsed() -> bool:
	return _collapsed or (_narrow and not _narrow_override)


func _on_window_resized(animate: bool = true) -> void:
	if not App.is_headless():
		WindowState.use_kept_frame(get_window())
	_save_window_soon()
	if _sidebar == null:
		return
	var logical_w := float(get_viewport_rect().size.x) / maxf(UI.scale, 0.01)
	var narrow := logical_w < AUTO_COLLAPSE_W
	if narrow == _narrow:
		return
	var was := is_sidebar_collapsed()
	_narrow = narrow
	if not narrow:
		_narrow_override = false
	if is_sidebar_collapsed() != was:
		_apply_sidebar(animate)


func _apply_sidebar(animate: bool) -> void:
	var collapsed := is_sidebar_collapsed()
	var target := float(UI.s(SIDEBAR_W_COLLAPSED if collapsed else SIDEBAR_W))
	if _sidebar_tween != null and _sidebar_tween.is_valid():
		_sidebar_tween.kill()
	if not animate or App.is_headless():
		App.set_continuous(SIDEBAR_ANIM_KEY, false)
		_sidebar.custom_minimum_size.x = target
		_sidebar_labels(not collapsed)
		return
	# Labels are shown while the bar is wide enough: on expand first, on collapse at the end (the layout of the
	# entries: icons left or centred). In between _set_sidebar_width keeps them from holding the bar wider.
	if not collapsed:
		_sidebar_labels(true)
	_set_sidebar_width(_sidebar.custom_minimum_size.x)
	# Low-processor mode adds a sleep after every frame: steady frames only while the app draws continuously.
	App.set_continuous(SIDEBAR_ANIM_KEY, true)
	_sidebar_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_sidebar_tween.tween_method(_set_sidebar_width, _sidebar.custom_minimum_size.x, target, 0.2)
	if collapsed:
		_sidebar_tween.tween_callback(_sidebar_labels.bind(false))
	_sidebar_tween.tween_callback(App.set_continuous.bind(SIDEBAR_ANIM_KEY, false))


## One animation step. Even clipped, the title row (logo, gap, title) and an entry with text (icon, gap, text) are
## wider than the collapsed bar: the bar stopped there and jumped at the end. So below SIDEBAR_TEXT_MIN_W the title
## is hidden and the entries lose their text (the icons stay where they are).
func _set_sidebar_width(w: float) -> void:
	_sidebar.custom_minimum_size.x = w
	var show := w >= UI.s(SIDEBAR_TEXT_MIN_W)
	_title_label.visible = show
	for id in _nav_buttons:
		var b: Button = _nav_buttons[id]
		var text := str(b.get_meta("title")) if show else ""
		if b.text != text:
			b.text = text
	_help_btn.text = tr("Introduction") if show else ""
	_show_nav_subtitles(show)


func _exit_tree() -> void:
	ViewWarmup.cancel_owner(self)
	for d in UI.open_dialogs():                  # they hang on the window: one of this shell would block those of the next one
		if d.get_parent() == get_tree().root:
			d.hide()
			d.queue_free()
	# freed mid-animation (shell rebuilt for a language or design switch): don't leave the app drawing continuously
	if _sidebar_tween != null and _sidebar_tween.is_valid():
		_sidebar_tween.kill()
		App.set_continuous(SIDEBAR_ANIM_KEY, false)


func _sidebar_labels(show: bool) -> void:
	_title_label.visible = show
	for id in _nav_buttons:
		var b: Button = _nav_buttons[id]
		b.text = str(b.get_meta("title")) if show else ""
		b.clip_text = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if show else HORIZONTAL_ALIGNMENT_CENTER
	_show_nav_subtitles(show)
	_help_btn.text = tr("Introduction") if show else ""
	_help_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if show else HORIZONTAL_ALIGNMENT_CENTER
	_collapse_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if show else HORIZONTAL_ALIGNMENT_CENTER
	_brand.alignment = BoxContainer.ALIGNMENT_BEGIN if show else BoxContainer.ALIGNMENT_CENTER
	_brand_margin.add_theme_constant_override("margin_left", UI.s(8) if show else 0)
	_brand_margin.add_theme_constant_override("margin_right", UI.s(8) if show else 0)
	_update_download_badge()
	for id in _badge_texts:
		_apply_nav_badge(str(id))

# ---------------------------------------------------------------- sidebar subtitles

## Views whose sidebar entry names what they show (world area, December 2026): the current world, the current
## campaign, the wiki of the current world.
const NAV_SUBTITLE_VIEWS := ["world", "campaigns", "wiki"]
const NAV_SUBTITLE_H := 13.0
const NAV_STATES := ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]


func _build_nav_subtitles() -> void:
	for id: String in NAV_SUBTITLE_VIEWS:
		var b: Button = _nav_buttons.get(id)
		if b == null:
			continue
		var l := Label.new()
		l.name = "Subtitle"
		l.theme_type_variation = "Small"
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.add_theme_color_override("font_color", AppTheme.MUTED)
		l.add_theme_font_size_override("font_size", UI.s(11))
		b.add_child(l)
		_nav_subs[id] = l
	WorldContext.bus().changed.connect(_refresh_nav_subtitles)
	Wiki.bus().changed.connect(func(_w: String) -> void: _refresh_nav_subtitles())
	Campaigns.changed.connect(func(_k: String, _id: String) -> void: _refresh_nav_subtitles())
	_refresh_nav_subtitles()


func _refresh_nav_subtitles() -> void:
	if _nav_subs.is_empty():
		return
	var world := str(WorldContext.world().get("name", ""))
	var texts := {"world": world, "campaigns": str(WorldContext.campaign().get("name", "")), "wiki": world}
	for id: String in _nav_subs:
		var l: Label = _nav_subs[id]
		l.text = str(texts.get(id, ""))
		var b: Button = _nav_buttons[id]
		b.tooltip_text = str(b.get_meta("title")) + ("\n" + l.text if not l.text.is_empty() else "")
	_show_nav_subtitles(not is_sidebar_collapsed() or _sidebar.custom_minimum_size.x >= UI.s(SIDEBAR_TEXT_MIN_W))


## Expanded: the entry is taller, its title moves up and the subtitle sits under it, in line with the title text.
## Collapsed (or no subtitle): the entry is as tall as the others again.
func _show_nav_subtitles(show: bool) -> void:
	for id: String in _nav_subs:
		var l: Label = _nav_subs[id]
		var b: Button = _nav_buttons[id]
		var on := show and not l.text.is_empty()
		if _nav_sub_on.get(id) == on:
			continue                             # nothing to lay out again (called on every step of the animation)
		_nav_sub_on[id] = on
		l.visible = on
		for st: String in NAV_STATES:
			b.remove_theme_stylebox_override(st)
		if not on:
			continue
		var base := b.get_theme_stylebox("normal")
		for st: String in NAV_STATES:
			var sb := b.get_theme_stylebox(st).duplicate() as StyleBox
			sb.content_margin_bottom = sb.content_margin_bottom + UI.s(NAV_SUBTITLE_H)
			b.add_theme_stylebox_override(st, sb)
		var left: float = base.content_margin_left + (b.icon.get_width() if b.icon != null else 0.0) + b.get_theme_constant("h_separation")
		l.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		l.offset_left = left
		l.offset_right = -base.content_margin_right
		l.offset_bottom = -base.content_margin_bottom + UI.s(2)
		l.offset_top = l.offset_bottom - UI.s(NAV_SUBTITLE_H + 2)

# ---------------------------------------------------------------- first start

## The path typed on the welcome page: kept while the page is built anew for another language or design.
static var _welcome_path := ""


## Shown instead of the shell until a workspace folder is confirmed (App.configured == false): language, workspace
## folder, rules package for the character sheets (FirstRules) and design on one page.
func _build_welcome() -> void:
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	add_child(UI.full_rect(bg))

	var suggestion := App.default_workspace()
	var path_edit := UI.line_edit("", _welcome_path if not _welcome_path.is_empty() else suggestion)
	path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hint := UI.muted("", true)
	var update_hint := func(_t: String = "") -> void:
		var p := path_edit.text.strip_edges()
		hint.remove_theme_color_override("font_color")
		if p.is_empty() or not p.is_absolute_path():
			hint.text = tr("Please enter a complete folder path.")
		elif DirAccess.dir_exists_absolute(p) and not _dir_writable(p):
			hint.text = tr("This folder is not writable. Please choose another location.")
			hint.add_theme_color_override("font_color", AppTheme.DANGER)
		elif FileAccess.file_exists(p.path_join("workspace.json")):
			hint.text = tr("An existing Table Imp workspace was found in this folder. It will be opened as it is.")
		elif DirAccess.dir_exists_absolute(p) and not (DirAccess.get_files_at(p).is_empty() and DirAccess.get_directories_at(p).is_empty()):
			hint.text = tr("This folder already contains files. Table Imp will add its own sub-folders next to them.")
		elif DirAccess.dir_exists_absolute(p):
			hint.text = tr("This folder exists and is empty. Table Imp will set up its workspace in it.")
		else:
			hint.text = tr("The folder will be created.")
	path_edit.text_changed.connect(update_hint)
	path_edit.text_changed.connect(func(t: String) -> void: _welcome_path = t)
	update_hint.call()

	var choose := UI.button(tr("Choose folder …"), "folder-open", func() -> void:
		UI.pick_file(self, func(p: String) -> void:
			path_edit.text = p
			_welcome_path = p
			update_hint.call(), "dir", [], tr("Choose workspace folder")))
	var reset := UI.icon_button("rotate-ccw", tr("Use the suggested folder"), func() -> void:
		path_edit.text = suggestion
		update_hint.call())

	var lang := UI.option(I18n.languages(), App.language(), func(v: Variant) -> void: App.set_language(str(v)))

	var start := UI.primary(tr("Get started"), "arrow-right", func() -> void:
		var p := path_edit.text.strip_edges()
		if p.is_empty() or not p.is_absolute_path():
			hint.text = tr("Please enter a complete folder path.")
			return
		var existed := DirAccess.dir_exists_absolute(p)
		Store.ensure_dir(p)
		if not DirAccess.dir_exists_absolute(p):
			hint.text = tr("This folder could not be created. Please choose another location.")
			hint.add_theme_color_override("font_color", AppTheme.DANGER)
			return
		if not App.complete_setup(p):
			hint.text = tr("This folder is not writable. Please choose another location.")
			hint.add_theme_color_override("font_color", AppTheme.DANGER)
			if not existed:
				DirAccess.remove_absolute(p)
			return
		FirstRules.remember(FirstRules.chosen)       # installed by StartChecks once the window is built
		get_tree().reload_current_scene.call_deferred())

	var card := UI.panel(UI.margin(UI.vbox([
		UI.hbox([AppIcon.rect(40), UI.h1(tr("Welcome to Table Imp"))], 14),
		UI.muted(tr("Your tool for running in-person games: campaigns, maps, assets, notes and a player display with fog of war."), true),
		UI.sep(),
		UI.form_row(tr("Language"), UI.hbox([lang, UI.button(tr("More languages …"), "globe", func() -> void:
			LanguageDialog.open(self, func() -> void:
				if is_instance_valid(lang):
					UI.option_set_items(lang, I18n.languages(), App.language())))], 8), 110),
		UI.sep(),
		UI.h3(tr("Where should your workspace folder be?")),
		UI.muted(tr("All campaigns, maps, assets and notes are stored there as ordinary files (JSON, Markdown, images, audio). You can place the folder in iCloud Drive, Dropbox or similar, and change it later in the settings."), true),
		UI.hbox([UI.icon_rect("folder", 18, AppTheme.ACCENT), path_edit, reset, choose]),
		hint,
		UI.sep(),
		FirstRules.section(),
		UI.hbox([UI.spacer(), start]),
		UI.sep(),
		UI.h3(I18n.t("Design##look")),
		_welcome_designs(),
		UI.muted(tr("You can change the design and the accent colour later in the settings."), true),
	], 14), 14), "Card")
	card.custom_minimum_size.x = UI.s(760)
	# folder and "Get started" first; the page scrolls when the window is smaller than the card (13" laptops)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(UI.margin(card, 0, 16, 16))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.add_child(center)
	add_child(UI.full_rect(scroll))

## Small pictures of the built-in designs; a click switches to it (the page is built anew in it).
func _welcome_designs() -> Control:
	var row := UI.flow([], 10)
	for c: Array in AppLooks.choices():
		var look := str(c[1])
		if look.begins_with("file:") or look.begins_with("folder:"):
			continue
		var pic := TextureRect.new()
		pic.custom_minimum_size = UI.sv(128, 78)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		var l := UI.label(str(c[0]), "Small")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var on := look == AppLooks.current
		var tile := UI.panel(UI.margin(UI.vbox([pic, l], 4), 4), "")
		tile.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3 if on else AppTheme.SURFACE2, 8, AppTheme.ACCENT if on else AppTheme.BORDER, 2 if on else 1, 4, 4))
		tile.mouse_filter = Control.MOUSE_FILTER_STOP
		tile.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		tile.gui_input.connect(func(e: InputEvent) -> void:
			var mb := e as InputEventMouseButton
			if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and look != AppLooks.current:
				LookChoice.choose_look(self, look))
		row.add_child(tile)
		DesignPreview.request(self, look, func(t: Texture2D) -> void:
			if is_instance_valid(pic):
				pic.texture = t)
	var more := UI.button(tr("More designs …"), "download", func() -> void: PackDialog.open(self, "look"))
	more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(more)
	return row


func _on_notice(id: String, text: String, action_text: String, action: Callable) -> void:
	_on_notice_cleared(id)
	var l := UI.label(text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(420)
	var row := UI.hbox([UI.icon_rect("triangle-alert", 20, AppTheme.WARNING), l], 10)
	if not action_text.is_empty() and action.is_valid():
		row.add_child(UI.primary(action_text, "history", func() -> void: action.call()))
	row.add_child(UI.icon_button("x", tr("Hide"), func() -> void: App.clear_notice(id), 16))
	var p := PanelContainer.new()
	p.name = "notice_" + id.validate_node_name()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.WARNING, 1.5, 14.0, 10.0))
	p.add_child(row)
	_notices.add_child(p)


func _show_notices() -> void:
	for id: String in App.notices:
		var t := App.notice_texts(id)
		_on_notice(id, str(t[0]), str(t[1]), App.notices[id][2])


func _on_notice_cleared(id: String) -> void:
	var old := _notices.get_node_or_null("notice_" + id.validate_node_name()) if _notices != null else null
	if old != null:
		_notices.remove_child(old)
		old.queue_free()


## Write probe for the welcome hint (only for existing folders; never creates one).
static func _dir_writable(p: String) -> bool:
	return DirAccess.dir_exists_absolute(p) and Store.probe_writable(p)

# ---------------------------------------------------------------- navigation

func _on_navigate(view_id: String, args: Dictionary) -> void:
	if Views.is_route(view_id):      # retired ids (enemies, notes, people) forward before a view is made
		# enemiestab-fix (wave 9): without args (saved last_view "enemies") the retired view's last tab decides
		var r := Views.resolve(view_id, Views.legacy_args(view_id, args))
		view_id = str(r["view"])
		args = r["args"]
	var def := Views.get_def(view_id)
	if def.is_empty():
		push_warning("Unknown view: " + view_id)
		def = Views.get_def("dashboard")
		view_id = "dashboard"
	if view_id == "settings":                       # a window of its own: the view stays as it is
		if _current.is_empty():
			_on_navigate(START_VIEW, {})             # an old settings file names it as the view used last
		_mark_nav()
		SettingsWindow.open(args)
		return
	if view_id == "world" and str(args.get("tab", "")) == "settings":
		if _current.is_empty():
			_on_navigate(START_VIEW, {})
		WorldWindow.open(args)
		return
	SlowLog.mark("open view " + view_id)
	if not _views.has(view_id):
		_views[view_id] = _create_view(def)
	for id in _views:
		(_views[id] as Control).visible = id == view_id
	var full := view_id == START_VIEW               # the start screen fills the window: no sidebar (the design's frame stays)
	_sidebar.visible = not full
	_sidebar_line.visible = not full
	for c: Control in [_frame, _pattern]:
		if c != null:
			c.visible = not AppDesign.CALM_VIEWS.has(view_id)      # the map needs the room
	if _current in ["play", "map_editor", "scene_editor"] and view_id != _current:
		Library.drop_unused_textures_soon()     # package 3: pictures no open map shows are let go
	_current = view_id
	for ov in _overlays:
		if ov.has_method("view_changed"):
			ov.call("view_changed", view_id)
	var nav := str(def.get("nav", view_id))   # a hidden view shows its parent's sidebar button pressed (scene editor)
	if args.has("play_desk"):
		nav = "play"
	_nav_now = nav
	_mark_nav()
	App.set_setting("last_view", view_id)
	if not full and not Views.is_route(view_id):
		App.set_setting("last_app_view", view_id)          # "To the app" on the start screen goes back there
	var view: Control = _views[view_id]
	if view.has_method("open"):
		SlowLog.mark("fill it")
		view.call("open", args)
	if is_node_ready():                             # not when the shell is built anew for a design picked there
		SettingsWindow.step_back()
		WorldWindow.step_back()
		Intro.offer(view_id)                        # the first time: what this view can do
	SlowLog.mark("view open")


## The entry of the open view is the pressed one.
func _mark_nav() -> void:
	for id: String in _nav_buttons:
		(_nav_buttons[id] as Button).set_pressed_no_signal(id == _nav_now)


## package 3: after the first frame is drawn, the code of the heavy views is loaded in the background.
func _warm_up_later() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if is_inside_tree():
		ViewWarmup.start()
		ViewWarmup.when_idle(_warm_link_words)     # the first "/" in a text
		ViewWarmup.when_idle(_warm_term_index)     # the first text with linked terms
		if not App.is_headless():
			for id: String in PREBUILT:
				ViewWarmup.when_idle(_prebuild.bind(id))


func _warm_link_words() -> void:
	LinkWords.all(WorldContext.world_id())


func _warm_term_index() -> void:
	TermIndex.shared()


## Makes a view that was not opened yet, hidden (one per quiet moment, see ViewWarmup.when_idle): opening it then only
## has to show it.
func _prebuild(id: String) -> void:
	if _views.has(id) or not App.configured:
		return
	if id == "settings":
		SettingsWindow.prepare()
		return
	_views[id] = _create_view(Views.get_def(id), false)


## Keys, clicks and the wheel, and (performance package 5) what a hand does without them: a drag (the pointer moves with
## a button held) and trackpad gestures. Warm-up work waits a second after the last of these (ViewWarmup.when_idle).
func _input(event: InputEvent) -> void:
	if event is InputEventKey or event is InputEventMouseButton or event is InputEventGesture \
			or (event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask != 0):
		ViewWarmup.note_input()


func _create_view(def: Dictionary, shown: bool = true) -> Control:
	var view: Control = null
	var path: String = def["script"]
	if ResourceLoader.exists(path):
		SlowLog.mark("load its code")
		var script: Variant = ViewWarmup.script_for(path)      # package 3: warmed up in the background
		SlowLog.mark("build it")
		if script is GDScript and (script as GDScript).can_instantiate():
			var inst: Variant = (script as GDScript).new()
			if inst is Control:
				view = inst
			else:
				push_error("View %s does not extend Control" % path)
		else:
			push_error("View script failed to load: " + path)
	if view == null:
		view = (load("res://app/views/placeholder_view.gd") as GDScript).new()
		view.set("title", I18n.t(def["title"]))
	view.name = str(def["id"]).to_pascal_case()
	if AppDesign.CALM_VIEWS.has(str(def["id"])):
		view.theme = AppDesign.calm_theme()      # null = the app's theme
	view.visible = shown
	_content.add_child(view)
	# the frame has its own margin around the view: nothing scrolls over or under it
	var bare := _frame == null or AppDesign.CALM_VIEWS.has(str(def["id"]))
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 0 if bare else AppDesign.gutter())
	return view


func _unhandled_key_input(event: InputEvent) -> void:
	if not App.configured:
		return
	var e := KeyMap.read("", event)
	if e != null and e.pressed and not e.echo and e.unicode == 63 and not UI.cmd_pressed(e):      # "?": the introduction of this view
		Intro.toggle(_current)
		accept_event()
		return
	if e == null or not e.pressed or e.echo or not UI.cmd_pressed(e) or e.shift_pressed or e.alt_pressed:
		return
	if e.keycode == KEY_K:                      # wiki merge: ⌘K searches everything, in every view
		WikiQuick.toggle(self, _views.get("play") if _current == "play" else null)
		accept_event()
		return
	var idx := e.keycode - KEY_1
	if idx >= 0 and idx < 9 and idx < Views.LIST.size():
		App.navigate(Views.LIST[idx]["id"])
		accept_event()
	elif UI.is_cmd_key(e, KEY_COMMA):
		App.navigate("settings")
		accept_event()

# ---------------------------------------------------------------- toasts / drops / badges

func _on_ask(text: String, yes: String, no: String, answer: Callable) -> void:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(300)
	var box := UI.vbox([l], 8)
	var p := UI.panel(box, "Toast")
	p.set_meta("ask", true)
	p.size_flags_horizontal = Control.SIZE_SHRINK_END
	var done := func(said: bool) -> void:
		p.queue_free()
		answer.call(said)
	var b := UI.primary(yes, "check", done.bind(true))
	b.name = "AskYes"
	var n := UI.button(no, "x", done.bind(false))
	n.name = "AskNo"
	box.add_child(UI.hbox([b, n], 8))
	_add_card(p)


## Cards stand above the status bar of the view.
func _add_card(p: Control) -> void:
	_toasts.offset_bottom = -UI.s(18) - StatusBar.height()
	_toasts.add_child(p)


## Short messages stand in the status bar of the view (StatusBar.take); errors, several lines and messages while a dialog
## is open are cards at the bottom right.
func _on_toast(text: String, kind: String, action_text := "", action := Callable()) -> void:
	text = KeyMap.fit(_current, text)
	StatusBar.note(text, kind)
	var bar := StatusBar.front()
	if bar != null and get_last_exclusive_window() == get_window() and bar.take(text, kind, action_text, action):
		return
	var colors := {"info": AppTheme.INFO, "success": AppTheme.SUCCESS, "warning": AppTheme.WARNING, "error": AppTheme.DANGER}
	var icons := {"info": "info", "success": "circle-check", "warning": "triangle-alert", "error": "circle-alert"}
	var l := UI.label(text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(280)
	var row := UI.hbox([UI.icon_rect(icons.get(kind, "info"), 18, colors.get(kind, AppTheme.INFO)), l], 10)
	var p := UI.panel(row, "Toast")
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_END
	if action.is_valid():
		row.add_child(UI.button(action_text, "", func() -> void:
			p.hide()
			action.call()))
	_add_card(p)
	while _toasts.get_child_count() > 5:
		var plain := _toasts.get_children().filter(func(c: Node) -> bool: return not c.has_meta("ask"))
		if plain.size() < 2:
			break
		var old: Node = plain[0]
		_toasts.remove_child(old)
		old.queue_free()
	# a long message (a report of several lines) stays longer: one more second per 60 characters
	var life := (6.0 if kind == "error" or action.is_valid() else 3.5) + floorf(maxf(text.length() - 120, 0) / 60.0)
	var tw := p.create_tween()
	p.modulate.a = 0.0
	tw.tween_property(p, "modulate:a", 1.0, 0.15)
	tw.tween_interval(life)
	tw.tween_property(p, "modulate:a", 0.0, 0.3)
	tw.tween_callback(p.queue_free)


func _on_files_dropped(files: PackedStringArray) -> void:
	if not App.configured:
		return
	files = Platform.paths(files)
	# wiki stage 6: a package (.timp) opens its import preview, wherever it is dropped
	var packs := Array(files).filter(func(f: String) -> bool: return f.get_extension().to_lower() == DmcPack.EXT)
	if not packs.is_empty():
		for f: String in packs:
			PkgImportDialog.open(self, f)
		files = PackedStringArray(Array(files).filter(func(f: String) -> bool: return f.get_extension().to_lower() != DmcPack.EXT))
		if files.is_empty():
			return
	if FileDrop.take(get_window(), files):        # a picture field, a note … under the pointer
		return
	# Views may claim drops by implementing `handle_files_dropped(files) -> bool`.
	var view: Control = _views.get(_current)
	if view != null and view.has_method("handle_files_dropped") and view.call("handle_files_dropped", files):
		return
	Library.import_paths(files, {})
	App.toast(tr("Importing %d file(s) into the library …") % files.size())


func _update_download_badge() -> void:
	if _dl_badge == null:
		return
	var n: int = Downloads.active_count()
	_dl_badge.visible = n > 0
	_dl_badge.text = ("↓ %d" % n) if is_sidebar_collapsed() else (tr("%d download(s) active") % n)


# ---------------------------------------------------------------- sidebar badges (public)

## Show a small badge (e.g. a count) on the sidebar entry of `view_id`; "" removes it. Any module may call
## this through `get_tree().current_scene` (check has_method first: the welcome screen has no sidebar).
## The text is kept across the shell rebuild of a language switch.
func set_nav_badge(view_id: String, text: String) -> void:
	if text.is_empty():
		_badge_texts.erase(view_id)
	else:
		_badge_texts[view_id] = text
	_apply_nav_badge(view_id)


func get_nav_badge(view_id: String) -> String:
	return str(_badge_texts.get(view_id, ""))


func _apply_nav_badge(view_id: String) -> void:
	var b: Button = _nav_buttons.get(view_id)
	if b == null:
		return
	var text := str(_badge_texts.get(view_id, ""))
	var badge: Label = _nav_badges.get(view_id)
	if text.is_empty():
		if badge != null:
			badge.queue_free()
			_nav_badges.erase(view_id)
		return
	if badge == null:
		badge = Label.new()
		badge.theme_type_variation = "Small"
		badge.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		b.add_child(badge)
		_nav_badges[view_id] = badge
	badge.text = text
	var collapsed := is_sidebar_collapsed()
	badge.add_theme_color_override("font_color", AppTheme.readable_on(AppTheme.ACCENT))
	badge.add_theme_stylebox_override("normal", AppTheme.sb(AppTheme.ACCENT, 9, Color.TRANSPARENT, 0, 3 if collapsed else 6, 0))
	badge.custom_minimum_size = UI.sv(14, 14) if collapsed else UI.sv(18, 18)
	if collapsed:
		badge.add_theme_font_size_override("font_size", UI.s(10))
	else:
		badge.remove_theme_font_size_override("font_size")
	# expanded: right edge, vertically centred; collapsed: small, on the top-right corner of the button, beside the icon
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT if collapsed else Control.PRESET_CENTER_RIGHT)
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	badge.grow_vertical = Control.GROW_DIRECTION_END if collapsed else Control.GROW_DIRECTION_BOTH
	badge.offset_right = UI.s(4) if collapsed else -UI.s(8)
	badge.offset_left = badge.offset_right
	badge.offset_top = -UI.s(4) if collapsed else 0.0
	badge.offset_bottom = badge.offset_top
	badge.reset_size()
