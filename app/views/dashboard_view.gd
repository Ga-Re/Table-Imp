extends Control
## Start screen (view id "dashboard", sidebar entry "Start"). Shown over the whole window at every start of the app (the
## shell hides the sidebar while it is open, app/main.gd), and from the sidebar.
##
## Big title area on the left: the campaign (or world) the pointer is on, else the last played campaign: world, rules,
## status, title, what happened so far, session / level / date, next session, "Continue", "Prepare session", wiki,
## party. Behind it the world map of that campaign with the tour of StartMap (the view wanders from place to place, a
## campaign flies to where its party is); without a world map the fallback of the setting "start_fallback" (cover picture
## of the campaign | the design's background | an own picture). Below: tabs "Campaigns | Worlds | Players" with the tiles
## (StartCard), a world filter, the finished campaigns on demand, package import, "New campaign" / "New world" /
## "New player". Players are global (they play in campaigns of any world): a player tile opens the player window
## (PlayerWindow); pointing at it shows the player's last played campaign in the title area.
## open() args: {tab = "campaigns" | "worlds" | "players"}, {tab = "players", player_id} also opens that player's window.
## Settings → Start screen: start_screen (shown at start), start_motion, start_fallback, start_image, and how the tiles are
## shown (StartViews): each tab as large tiles, small tiles, list or posters (the icons right of the tabs), sorted, pinned
## ones first, campaigns by world, and where they sit (start_place): "half" small tiles and lists take the lower half and
## the title area is the smaller one · "strip" they scroll in the room of one row of large tiles · "side" every view stands
## in a column at the right (from SIDE_FROM on; a narrower window uses "half").
## The tiles sit in a StartRow: switching the tabs swaps them with a fade, the search and the world filter fade the
## tiles that do not match out and the others move up. The guided setup (StartSetup) opens over the screen at the very
## first start and from the empty start screen; afterwards its list "Next steps" stays next to the title area.

## Campaign status -> English source label (translated at display).
const STATUS_LABELS := {"active": "Active", "paused": "Paused", "finished": "Finished"}
const HERO_W := 680.0
## App.set_continuous key while something moves on the start screen.
const CONT_KEY := "start_screen"
## Seconds the pointer may be away from the tiles before the title area goes back to the last campaign.
const AWAY := 0.35
## open() args "tab" -> tab key.
const TABS := {"campaigns": "c", "worlds": "w", "players": "p"}
## When the title area does not fit above the tabs and the tiles, the start screen is laid out tighter, one step at a
## time until it fits (_check_fit), so that even the smallest window (1100 × 680) shows the title area, the tabs and the
## tiles at once:  0 as always · 1 less room around the greeting and above the tabs · 2 a smaller title area (title,
## buttons, the party beside the session, the recap in COMPACT_LINES lines) · 3 lower tile pictures (COMPACT_PIC_H).
## A window where it fits keeps the layout as it is. Below COMPACT_H (logical px) step 3 at once.
const TIGHTEST := 3
const COMPACT_H := 720.0
## Room per step (logical px): margin above and below the screen, above and below the greeting, above the tabs, above
## and below the tiles (below: room for the glow under a lifted tile).
const SPACING := [[26, 40, 14, 36, 10, 30], [20, 20, 10, 18, 10, 22], [16, 6, 6, 10, 8, 14], [16, 6, 6, 10, 8, 14]]
const COMPACT_PIC_H := 104.0
## Lines of the recap (or description) in the tighter layout; the whole text is in its tooltip.
const COMPACT_LINES := 3
## Side margins of the screen (logical px).
const SIDE := 56.0
## Tiles in the lower half ("half"): their share of the screen's height.
const HALF := 0.46
## Tiles in a column at the right ("side"): its width (share of the screen, at most) and the window width it needs.
const COLUMN := 0.40
const COLUMN_MAX := 660.0
const SIDE_FROM := 1180.0
## Below this width (logical px) "Import …" beside the tabs shows only its icon.
const LINKS_FROM := 1280.0

var _map: StartMap
var _hero_host: Control
var _heroes: Array[VBoxContainer] = []
var _front := 0
var _hero_key := ""
var _greeting: Label
var _tab_row: HBoxContainer
var _chips: HFlowContainer              # the world filter: wraps onto a second line when the row is narrow
var _links: HBoxContainer
var _cards_box: StartRow
var _main: Control
var _next_box: VBoxContainer
var _setup: StartSetup
static var _setup_offered := false      # opened by itself once per run of the app at most
var _cards_scroll: ScrollContainer
var _search: LineEdit
var _tab := "c"                       # "c" campaigns | "w" worlds | "p" players
var _world_filter := ""               # campaigns tab: "" = every world
var _finished := false                # campaigns tab: finished ones too
var _camps: Array = []                # StartData.campaign() of every campaign shown (finished only with _finished)
var _worlds: Array = []
var _players: Array = []              # StartData.player() of every player
var _tours: Dictionary = {}           # world id -> StartData.tour() (built when first needed)
var _soft_queued := false
var _cards: Array = []                # StartCard of the tab (may hold freed ones while StartRow swaps)
var _hover := ""                      # key of the tile the pointer is on ("c:<id>" | "w:<id>" | "p:<id>")
var _away := 0.0
var _dirty := true
var _refresh_queued := false
var _blurred: Dictionary = {}         # picture id -> blurred texture
var _want_pic := ""                   # the picture asked for last (an older one that arrives late is not shown)
# layout for the size of the screen (_fit_layout)
var _upper: ScrollContainer           # greeting and title area: scrolls by itself when the window is too low for it
var _greet_box: MarginContainer
var _next_wrap: MarginContainer       # "Next steps" below the greeting's height (beside it in a low window)
var _gap: Control
var _cards_pad: MarginContainer
var _level := 0                      # how tight the layout is (0 … TIGHTEST, see COMPACT_H)
var _compact := false                 # _level >= 2: the smaller title area
var _need: Array[float] = [0.0, 0.0, 0.0]   # height (px) step i needed when it last did not fit (0 = unknown)
var _need_for := ""                   # what the screen showed when _need was measured (_fit_content; other = unknown)
var _list_key := ""                   # what "Next steps" shows ("" = nothing; _fill_next)
var _settle := 0                      # frames until _check_fit looks again (the layout settles after a change)
var _hero_w := HERO_W                 # logical width of the title area (narrower when "Next steps" needs the room)
var _laid := ""                       # the layout built last ("" = none yet)
var _fit_queued := false
var _view := "large"                  # how the tiles built last are shown (StartViews.VIEWS)
var _grouped := false                 # and whether they have headings
var _place := "half"                  # where they sit (StartViews.PLACES; as laid out)
var _body: BoxContainer               # title area and _panel: one above the other, or side by side
var _upper_box: BoxContainer          # title area and "Next steps"
var _panel: PanelContainer            # tabs and tiles
var _bar: HBoxContainer               # the line of the tabs
var _bar2: HBoxContainer              # filters and links, on a line of their own in the column at the right
var _view_box: HBoxContainer          # the views and the order
var _head: StartLine.Head
var _v_scrim: TextureRect
var _hero_build: Callable             # builds what the title area shows now (built again when the layout changes)


func _ready() -> void:
	clip_contents = true          # the wandering map stays inside the design's window frame
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	add_child(UI.full_rect(bg))
	var pattern := AppDesign.backdrop()
	if pattern != null:
		add_child(UI.full_rect(pattern))
	_map = StartMap.new()
	_map.motion = bool(App.get_setting("start_motion", true))
	add_child(UI.full_rect(_map))
	add_child(UI.full_rect(_scrim(true)))
	_v_scrim = _scrim(false)
	add_child(UI.full_rect(_v_scrim))
	_build()
	Campaigns.changed.connect(func(_k: String, _id: String) -> void: _mark_dirty())
	Wiki.bus().changed.connect(func(_wid: String) -> void: _mark_dirty())
	App.setting_changed.connect(_on_setting)
	ArtPacks.hub().changed.connect(_mark_dirty)
	# at app start the Library still reads its index: pictures asked for before that come back empty, so the tiles and
	# the background are built again once it is there
	if not Library.is_loaded():
		Library.loaded.connect(_mark_dirty, CONNECT_ONE_SHOT)
	resized.connect(_fit_soon)
	_fit_layout()
	visibility_changed.connect(_on_visibility)
	_on_visibility()


## {tab = "campaigns" | "worlds" | "players"} shows that tab; {tab = "players", player_id} also opens the player's window.
func open(args: Dictionary) -> void:
	var t := str(TABS.get(str(args.get("tab", "")), ""))
	if not t.is_empty() and t != _tab:
		_tab = t
		_hover = ""
		_world_filter = ""
	_dirty = true
	_refresh_if_needed()
	var pid := str(args.get("player_id", ""))
	if not pid.is_empty():
		open_player(pid)


## Something changed: built again once at the end of this frame, however many changes come together.
func _mark_dirty() -> void:
	_dirty = true
	_refresh_soon()


func _refresh_soon() -> void:
	if not _refresh_queued:
		_refresh_queued = true
		(func() -> void:
			_refresh_queued = false
			_refresh_if_needed()).call_deferred()


## App start: the tiles and the map behind them are there (StartWindow waits for it).
func is_first_picture_ready() -> bool:
	if _dirty or not Library.is_loaded() or _map.is_waiting():
		return false
	_map.finish_fade()
	return true


func _on_visibility() -> void:
	set_process(is_visible_in_tree())
	_settle = 3
	if is_visible_in_tree():
		_refresh_soon()                   # open() follows at once and builds it: not twice
	else:
		App.set_continuous(CONT_KEY, false)


func _exit_tree() -> void:
	App.set_continuous(CONT_KEY, false)


func _on_setting(key: String) -> void:
	if key == "start_motion":
		_map.motion = bool(App.get_setting("start_motion", true))
		_cards_box.motion = _map.motion
	if key in StartViews.KEYS:
		if is_visible_in_tree() and not _dirty:
			_rebuild_header()
			_cards_box.replace(_build_cards)
		else:
			_dirty = true
	if key == "setup_checklist":
		_fill_next()
	if key in ["start_motion", "start_fallback", "start_image"]:
		_hero_key = ""
		_show_default()

# ================================================================ layout

## Dark gradients over the map: from the left (title area) and towards the bottom (tiles).
func _scrim(horizontal: bool) -> TextureRect:
	var dark := AppTheme.ground(0.45)
	var g := Gradient.new()
	var stops: Array = [[0.0, 0.94], [0.38, 0.72], [0.75, 0.16], [1.0, 0.34]] if horizontal else [[0.0, 0.55], [0.18, 0.0], [0.5, 0.0], [0.84, 0.96], [1.0, 0.98]]
	g.offsets = PackedFloat32Array(stops.map(func(s: Array) -> float: return s[0]))
	g.colors = PackedColorArray(stops.map(func(s: Array) -> Color: return Color(dark, s[1])))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 256 if horizontal else 4
	t.height = 4 if horizontal else 256
	t.fill_to = Vector2(1, 0) if horizontal else Vector2(0, 1)
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _build() -> void:
	var col := UI.vbox([], 0)
	_main = UI.margin(col, 0, SIDE, 26)
	add_child(UI.full_rect(_main))

	# ---- top bar
	var name_l := UI.label("Table Imp", "H2")
	name_l.uppercase = true
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_search = UI.search_box(tr("Search campaigns, worlds and players …"), func(_t: String) -> void: _apply_filter())
	_search.custom_minimum_size.x = UI.s(280)
	_search.size_flags_horizontal = Control.SIZE_SHRINK_END
	var to_app := UI.button(tr("To the app"), "arrow-right", _to_app, "", tr("The app with its sidebar, where you left it"))
	to_app.mouse_entered.connect(func() -> void: ViewWarmup.raise(str(App.get_setting("last_app_view", "campaigns"))))
	var help := UI.icon_button("circle-help", tr("What this view can do, page by page (?)"), Intro.toggle.bind("dashboard"))
	help.name = "StartIntro"
	col.add_child(UI.hbox([AppIcon.rect(28), name_l, UI.spacer(), _search,
		_nav_button("book-open", tr("Compendium"), "compendium"),
		_nav_button("library", tr("Library"), "library"),
		_nav_button("store", tr("Marketplace"), "market"),
		_nav_button("settings", tr("Settings"), "settings"),
		help, to_app], 10))

	# ---- greeting and title area. It takes the room the tabs and the tiles leave; in a window too low for it, it
	# scrolls by itself, so the tiles below always stay in view (and never move while the pointer is on them).
	_greeting = UI.label("", "Muted")
	_greeting.add_theme_font_size_override("font_size", UI.s(15))
	_greet_box = UI.margin(_greeting, 0, 0, 0)
	_hero_host = Control.new()
	_hero_host.custom_minimum_size.x = UI.s(HERO_W)
	_hero_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in 2:
		var h := UI.vbox([], 0)
		h.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		h.visible = false
		h.minimum_size_changed.connect(_fit_hero)
		_hero_host.add_child(h)
		_heroes.append(h)
	_next_box = UI.vbox([], 0)
	_next_wrap = UI.margin(_next_box, 0)
	_next_wrap.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_upper_box = BoxContainer.new()
	_upper_box.add_theme_constant_override("separation", 0)
	for c: Control in [UI.vbox([_greet_box, _hero_host], 0), UI.spacer(), _next_wrap]:
		_upper_box.add_child(c)
	_upper = UI.scroll(_upper_box)
	_upper.follow_focus = true
	_body = BoxContainer.new()
	_body.vertical = true
	_body.add_theme_constant_override("separation", 0)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_body)
	_body.add_child(_upper)
	_gap = Control.new()
	_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_gap)
	_panel = PanelContainer.new()
	var low := UI.vbox([], 0)
	_panel.add_child(low)
	_body.add_child(_panel)

	# ---- tabs, filters, links
	_tab_row = UI.hbox([], 22)
	_chips = UI.flow([], 6)
	_chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_links = UI.hbox([], 4)
	_view_box = UI.hbox([], 2)
	_bar = UI.hbox([_tab_row, _chips, _links, _view_box], 18)
	_bar2 = UI.hbox([], 18)
	_bar2.visible = false
	low.add_child(_bar)
	low.add_child(_bar2)
	_head = StartLine.Head.new()
	_head.visible = false
	_head.picked.connect(func(key: String) -> void: StartViews.pick_sort(_tab, key))
	low.add_child(_head)

	# ---- tiles (one row that scrolls sideways when there are more than fit, or rows that scroll down: _apply_view)
	_cards_box = StartRow.new()
	_cards_box.motion = bool(App.get_setting("start_motion", true))
	_cards_pad = MarginContainer.new()
	_cards_pad.add_theme_constant_override("margin_left", UI.s(4))
	_cards_pad.add_theme_constant_override("margin_right", UI.s(4))
	_cards_pad.add_child(_cards_box)
	_cards_scroll = ScrollContainer.new()
	_cards_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_cards_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_cards_scroll.follow_focus = true
	_cards_scroll.add_child(_cards_pad)
	_cards_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	low.add_child(_cards_scroll)
	# rows fade as any other list; tiles are pictures of their own and cannot be masked twice: each fades itself
	SoftEdge.on(_cards_scroll)
	for bar: ScrollBar in [_cards_scroll.get_v_scroll_bar(), _cards_scroll.get_h_scroll_bar()]:
		bar.value_changed.connect(func(_v: float) -> void: _soft_tiles())
		bar.changed.connect(_soft_tiles_soon)
	_head.row = _cards_box
	_cards_box.resized.connect(func() -> void: _head._place.call_deferred())


func _soft_tiles_soon() -> void:
	if not _soft_queued:
		_soft_queued = true
		_soft_tiles.call_deferred()


func _soft_tiles() -> void:
	_soft_queued = false
	if not is_inside_tree() or _view == "list":
		return
	var by := SoftEdge.strength(_cards_scroll)
	var down := _cards_scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	var from := _cards_scroll.global_position
	for c: Variant in _cards:
		if is_instance_valid(c) and c is StartCard and not (c is StartLine):
			var at := from - (c as StartCard).global_position
			var near := at.y if down else at.x
			(c as StartCard).soft_edge(Vector2(near, by.x), Vector2(near + (_cards_scroll.size.y if down else _cards_scroll.size.x), by.y), UI.s(SoftEdge.HEIGHT), down)


## A button that opens a view (pointing at it loads the code of the view first, when that is not done yet).
func _nav_button(icon_name: String, text: String, view_id: String) -> Button:
	var b := UI.icon_button(icon_name, text, func() -> void: App.navigate(view_id))
	b.mouse_entered.connect(ViewWarmup.raise.bind(view_id))
	return b


func _fit_soon() -> void:
	if not _fit_queued:
		_fit_queued = true
		_fit_layout.call_deferred()


## Lays the screen out for its size: tighter where the normal layout does not fit (COMPACT_H, _check_fit), and the
## title area narrower where "Next steps" beside it would not fit otherwise. In a window big enough nothing changes.
## want: this step (from _check_fit); -1 = the step for the size.
func _fit_layout(want: int = -1) -> void:
	_fit_queued = false
	if _main == null:
		return
	var logical := size / maxf(UI.scale, 0.01)
	_place = StartViews.place()
	if _place == "side" and logical.x > 0.0 and logical.x < SIDE_FROM:
		_place = "half"
	var rows := _place == "side" or _view in ["small", "list"]         # the tiles scroll down, not sideways
	var half := _place == "half" and rows
	var base := 2 if half else 0                                       # the lower half needs the smaller title area
	var level := _level if want < 0 else want
	if want < 0 and _need_for != _fit_content():
		# other content (another campaign shown, "Next steps" shown or hidden): what a step needed is unknown again, so
		# the layout starts from the roomiest one again and _check_fit tightens it as far as the new content needs
		_need = [0.0, 0.0, 0.0]
		_need_for = _fit_content()
	if logical.y > 0.0 and logical.y < COMPACT_H:
		level = TIGHTEST
	elif want < 0:
		while level > base and size.y >= _need[level - 1]:
			level -= 1                    # as high as the step before needed: try it again (_check_fit)
	level = maxi(level, base)
	var side := 0.0
	if _place == "side":
		side = minf(logical.x * COLUMN, COLUMN_MAX) + 40.0
	elif _next_box.get_child_count() > 0:
		side = _next_box.get_combined_minimum_size().x / UI.scale + 24.0
	var hero_w := HERO_W if logical.x <= 0.0 else clampf(logical.x - 2.0 * SIDE - side, 320.0, HERO_W)
	_fit_links()
	var key := "%d|%d|%s|%s|%s|%d" % [level, roundi(hero_w), _place, _view, _grouped, roundi(logical.y) if half else 0]
	if _place == "side":
		key += "|%d" % roundi(side)
	if key == _laid:
		return
	var new_tiles := not _laid.is_empty() and (level >= TIGHTEST) != (_level >= TIGHTEST)
	var new_list := not _laid.is_empty() and (level >= 2) != _compact
	_laid = key
	_level = level
	_compact = level >= 2
	var sp: Array = SPACING[level]
	_settle = 3
	_hero_w = hero_w
	_hero_host.custom_minimum_size.x = UI.s(hero_w)
	# the place the map shows stays right of the title area (only a narrow window moves it from StartMap.FOCUS)
	_map.focus = StartMap.FOCUS
	if _place == "side" and logical.x > 0.0:
		_map.focus.x = clampf((logical.x - SIDE - side - 50.0) / logical.x, 0.35, StartMap.FOCUS.x)
	elif logical.x > 0.0:
		_map.focus.x = clampf((SIDE + hero_w + 30.0) / logical.x, StartMap.FOCUS.x, 0.85)
	_map.queue_redraw()
	for m: String in ["margin_top", "margin_bottom"]:
		_main.add_theme_constant_override(m, UI.s(sp[0]))
	_greet_box.add_theme_constant_override("margin_top", UI.s(sp[1]))
	_greet_box.add_theme_constant_override("margin_bottom", UI.s(sp[2]))
	_gap.custom_minimum_size.y = UI.s(sp[3])
	# "Next steps" starts level with the title (the smaller title area: level with the greeting, for the room)
	_next_wrap.add_theme_constant_override("margin_top", UI.s(24) if _place == "side" else UI.s(8) if _compact else roundi(_greet_box.get_combined_minimum_size().y))
	_cards_pad.add_theme_constant_override("margin_top", UI.s(sp[4]))
	_cards_pad.add_theme_constant_override("margin_bottom", UI.s(sp[5]))
	var row_h: float = _pic_h() + StartCard.BODY_H + StartCard.LIFT + sp[4] + sp[5] + 12
	if not rows and _grouped:
		row_h += StartRow.HEAD_H
	elif half:
		row_h = maxf(row_h, logical.y * HALF)
	if _head.visible:
		row_h -= StartLine.Head.H
	_apply_place(rows, side - 40.0)
	_cards_scroll.custom_minimum_size.y = 0 if _place == "side" else UI.s(row_h)
	_body.queue_sort.call_deferred()      # the column titles came or went in the same frame: share out the height again
	if new_tiles:
		_rebuild_cards()
	if new_list:
		_fill_next()
	_rebuild_hero()


## "Import …" with its text where there is room for it.
func _fit_links() -> void:
	for b: Node in _links.get_children():
		if b.has_meta("full"):
			var full := _place == "side" or size.x <= 0.0 or size.x >= UI.s(LINKS_FROM)
			(b as Button).text = str(b.get_meta("full")) if full else ""


## The tiles below the title area, or in a column right of it (`width`, logical px), and which way they scroll.
func _apply_place(rows: bool, width: float) -> void:
	var side := _place == "side"
	_body.vertical = not side
	_upper_box.vertical = side                 # "Next steps" below the title area, which is narrower now
	_gap.custom_minimum_size.x = UI.s(40) if side else 0
	(_body.get_parent() as BoxContainer).add_theme_constant_override("separation", UI.s(14) if side else 0)
	_panel.custom_minimum_size.x = UI.s(width) if side else 0
	var sb: StyleBox = StyleBoxEmpty.new()
	if side:                                   # readable over the map
		var f := StyleBoxFlat.new()
		f.bg_color = Color(AppTheme.ground(0.45), 0.78)
		f.set_corner_radius_all(UI.s(12))
		f.content_margin_left = UI.s(18)
		f.content_margin_right = UI.s(14)
		f.content_margin_top = UI.s(8)
		f.content_margin_bottom = UI.s(8)
		sb = f
	_panel.add_theme_stylebox_override("panel", sb)
	for c: Control in [_chips, _links]:        # in the column the tabs and the views fill the first line
		var to := _bar2 if side else _bar
		if c.get_parent() != to:
			c.reparent(to, false)
	_bar.move_child(_view_box, -1)
	_bar2.visible = side and (_chips.get_child_count() > 0 or _links.get_child_count() > 0)
	_view_box.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END if side else Control.SIZE_FILL
	_cards_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL if side else Control.SIZE_FILL
	_cards_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE if rows else ScrollContainer.SCROLL_MODE_DISABLED
	_cards_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if rows else ScrollContainer.SCROLL_MODE_AUTO
	_cards_box.mode = "list" if _view == "list" else "flow" if rows else "line"
	_cards_box.gap = Vector2(0, 6) if _view == "list" else Vector2(14, 10) if _view == "small" else Vector2(20, 14)
	_cards_box.arrange()
	# dark behind the tiles, from where they begin
	var g := (_v_scrim.texture as GradientTexture2D).gradient
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.3, 0.54, 1.0] if _place == "half" and rows else [0.0, 0.18, 0.5, 0.84, 1.0])
	_head._place.call_deferred()


## A layout whose title area does not fit above the tabs and the tiles (it would scroll) becomes one step tighter.
## Looked at only while no tile is pointed at (tiles never change under the pointer) and one title area is shown; a
## taller title area of a tile pointed at scrolls instead.
func _check_fit() -> void:
	if _level >= TIGHTEST or _main == null or not _main.visible or not _hover.is_empty() or _fit_queued:
		return
	if _settle > 0:
		_settle -= 1
		return
	if _heroes.filter(func(h: VBoxContainer) -> bool: return h.visible).size() != 1:
		return
	var over := (_upper.get_child(0) as Control).get_combined_minimum_size().y - _upper.size.y
	if over > 1.0:
		if _need_for != _fit_content():
			_need = [0.0, 0.0, 0.0]
			_need_for = _fit_content()
		_need[_level] = size.y + over
		_fit_layout(_level + 1)


## What decides how high the title area is (whatever the layout): the title area shown while no tile is pointed at and
## the list "Next steps". _need belongs to it.
func _fit_content() -> String:
	return "%s|%s|%s|%s|%s" % [_default_key(), _list_key, _place, _view, _grouped]


## Where the map draws no pins (StartMap.avoid), in the tighter layout or a narrow window only (where the screen is full
## of them): the title area (as far as it is in view), "Next steps", the top bar, the tabs and the tiles (as far as
## there are tiles). A window big enough for the normal layout keeps every pin, as always. While the guided setup is
## open, at every size: what the setup shows (StartSetup.content_rects).
func _update_avoid() -> void:
	var rs: Array[Rect2] = []
	if _setup != null and is_instance_valid(_setup) and _setup.is_visible_in_tree():
		# the guided setup over the map: no pin under its bar, columns and preview, at every size
		for r: Rect2 in _setup.content_rects():
			rs.append(Rect2(r.position - _map.global_position, r.size))
	elif _main.visible and (_level > 0 or _hero_w < HERO_W or _place == "side"):
		var o := _map.global_position
		var upper := _upper.get_global_rect()
		for c: Control in [_hero_host.get_parent() as Control, _next_box]:
			var r := c.get_global_rect().intersection(upper)
			if c.is_visible_in_tree() and r.has_area():
				rs.append(Rect2(r.position - o, r.size))
		var parts: Array[Rect2] = [(_search.get_parent() as Control).get_global_rect(), _tab_row.get_global_rect(),
			_links.get_global_rect(), _view_box.get_global_rect(), _tiles_rect().intersection(_cards_scroll.get_global_rect())]
		if _place == "side":
			parts.append(_panel.get_global_rect())
		for c: Node in _chips.get_children():
			if c is Control and (c as Control).visible:
				parts.append((c as Control).get_global_rect())
		for r: Rect2 in parts:
			if r.has_area():
				rs.append(Rect2(r.position - o, r.size))
	if rs != _map.avoid:
		_map.avoid = rs
		_map.queue_redraw()


## Where the tiles are (a single row: only as far as there are tiles).
func _tiles_rect() -> Rect2:
	var r := _cards_pad.get_global_rect()
	if _cards_box.mode == "line":
		r.size.x = minf(r.size.x, _cards_box.custom_minimum_size.x + UI.s(8))
	return r


## Picture height of the tiles in the layout now.
func _pic_h() -> float:
	return COMPACT_PIC_H if _level >= TIGHTEST else StartCard.PIC_H


# ================================================================ data

func _refresh_if_needed() -> void:
	if not _dirty or not is_visible_in_tree():
		return
	_dirty = false
	_camps = StartData.campaigns(_finished)
	_worlds = StartData.worlds().filter(func(w: Dictionary) -> bool: return not WorldPrefs.archived(str(w["id"])))
	_camps = _camps.filter(func(c: Dictionary) -> bool: return not WorldPrefs.archived(str(Campaigns.get_campaign(str(c["id"])).get("world_id", ""))))
	_players = StartData.players()
	_tours.clear()
	_greeting.text = _greeting_text()
	_rebuild_header()
	_rebuild_cards()
	_fill_next()
	_hero_key = ""
	_show_default()
	_settle = 3
	if not _setup_offered and _setup == null and StartSetup.should_open():
		_setup_offered = true
		open_setup.call_deferred()


func _greeting_text() -> String:
	if _camps.is_empty() and _worlds.is_empty() and StartData.finished_count() == 0:
		return "%s %s" % [tr("Welcome, Dungeon Master."), tr("Where does your first journey begin?")]
	var h := int(Time.get_time_dict_from_system()["hour"])
	var hello := tr("Still awake, Dungeon Master?") if h < 5 else tr("Good morning, Dungeon Master.") if h < 11 \
		else tr("Welcome back, Dungeon Master.") if h < 18 else tr("Good evening, Dungeon Master.")
	return "%s %s" % [hello, tr("Where does the journey go today?")]


func _tour(wid: String) -> Dictionary:
	if not _tours.has(wid):
		_tours[wid] = StartData.tour(wid)
	return _tours[wid]


func _camp(cid: String) -> Dictionary:
	for c: Dictionary in _camps:
		if str(c["id"]) == cid:
			return c
	return {}


func _world(wid: String) -> Dictionary:
	for w: Dictionary in _worlds:
		if str(w["id"]) == wid:
			return w
	return {}


## The campaign the title area shows when the pointer is on no tile: the one last continued or opened here, else the
## first tile (the most recently played).
func _default_campaign() -> Dictionary:
	var c := _camp(str(App.get_setting("start_campaign", "")))
	if not c.is_empty() and str(c["status"]) != "finished":
		return c
	return _camps[0] if not _camps.is_empty() else {}


func _visible_camps() -> Array:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	return _camps.filter(func(c: Dictionary) -> bool:
		return (_world_filter.is_empty() or str(c["world_id"]) == _world_filter) \
			and (q.is_empty() or str(c["name"]).to_lower().contains(q) or str(c["world_name"]).to_lower().contains(q)))


## Players whose name, campaigns, worlds or characters match the search.
func _visible_players() -> Array:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	return _players.filter(func(p: Dictionary) -> bool:
		if q.is_empty() or str(p["name"]).to_lower().contains(q) or str(p["campaign_text"]).to_lower().contains(q):
			return true
		return (p["characters"] as Array).any(func(n: String) -> bool: return n.to_lower().contains(q)))


func _player(pid: String) -> Dictionary:
	for p: Dictionary in _players:
		if str(p["id"]) == pid:
			return p
	return {}


func _visible_worlds() -> Array:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	return _worlds.filter(func(w: Dictionary) -> bool:
		return q.is_empty() or str(w["name"]).to_lower().contains(q) \
			or (w["campaign_names"] as Array).any(func(n: String) -> bool: return n.to_lower().contains(q)))

# ================================================================ tabs and tiles

func _rebuild_header() -> void:
	UI.clear(_tab_row)
	UI.clear(_chips)
	UI.clear(_links)
	for t: Array in [["c", tr("Campaigns")], ["w", tr("Worlds")], ["p", tr("Players")]]:
		_tab_row.add_child(_tab_button(str(t[0]), str(t[1])))
	if _tab == "c":
		var worlds_of_camps := {}
		for c: Dictionary in _camps:
			if not str(c["world_id"]).is_empty():
				worlds_of_camps[str(c["world_id"])] = str(c["world_name"])
		if worlds_of_camps.size() > 1:
			_chips.add_child(UI.chip(tr("All"), _world_filter.is_empty(), func(_on: bool) -> void: _set_filter("")))
			for wid: String in worlds_of_camps:
				var ch := UI.chip(str(worlds_of_camps[wid]), _world_filter == wid, func(_on: bool) -> void: _set_filter(wid))
				ch.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				_chips.add_child(ch)
		_links.add_child(UI.button(tr("Import adventure …"), "package", _import_package, "Flat", tr("An adventure or a campaign as a package (.timp)")))
		var n := StartData.finished_count()
		if n > 0:
			_links.add_child(UI.chip(tr("Finished (%d)") % n, _finished, func(on: bool) -> void:
				_finished = on
				_mark_dirty()))
	elif _tab == "w":
		_links.add_child(UI.button(tr("Import world …"), "package", _import_package, "Flat", tr("A world as a package (.timp): wiki, world maps, calendar")))
	if _links.get_child_count() > 0:
		var import := _links.get_child(0) as Button
		import.set_meta("full", import.text)
		import.tooltip_text = "%s\n%s" % [import.text, import.tooltip_text]
		_fit_links()
	_bar2.visible = _place == "side" and (_chips.get_child_count() > 0 or _links.get_child_count() > 0)
	# ---- how the tiles are shown
	UI.clear(_view_box)
	var now := StartViews.view_of(_tab)
	var group := ButtonGroup.new()
	for v: Array in StartViews.VIEWS:
		var b := UI.tool_button(str(v[2]), I18n.t(str(v[1])), group)
		b.button_pressed = str(v[0]) == now
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(func() -> void:
			if StartViews.view_of(_tab) != str(v[0]):
				StartViews.set_view(_tab, str(v[0])))
		_view_box.add_child(b)
	var order := UI.icon_button("sliders-horizontal", tr("Order and groups"), func() -> void: UI.context_menu(self, order_items()))
	order.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_view_box.add_child(order)


## The menu "Order and groups" (UI.context_menu items).
func order_items() -> Array:
	var s := StartViews.sort_of(_tab)
	var out: Array = [[tr("Usual order"), "", func() -> void: StartViews.set_sort(_tab, "", false), {"checked": str(s["key"]).is_empty(), "radio": true}]]
	for c: Dictionary in StartViews.COLUMNS[_tab]:
		var key := str(c["key"])
		out.append([I18n.t(str(c["label"])), "", func() -> void:
			if str(StartViews.sort_of(_tab)["key"]) != key:
				StartViews.pick_sort(_tab, key), {"checked": str(s["key"]) == key, "radio": true}])
	out.append(null)
	out.append([tr("Reverse the order"), "", func() -> void: StartViews.set_sort(_tab, str(s["key"]), not bool(s["desc"])),
		{"checked": bool(s["desc"]), "disabled": str(s["key"]).is_empty()}])
	if _tab == "c":
		out.append([tr("Group by world"), "", func() -> void: App.set_setting("start_group", not StartViews.grouped()), {"checked": StartViews.grouped()}])
	return out


func _tab_button(key: String, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var on := key == _tab
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.TRANSPARENT
	sb.border_color = AppTheme.ACCENT if on else Color.TRANSPARENT
	sb.border_width_bottom = UI.s(2)
	sb.content_margin_left = UI.s(2)
	sb.content_margin_right = UI.s(2)
	sb.content_margin_top = UI.s(8)
	sb.content_margin_bottom = UI.s(8)
	for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_font_size_override("font_size", UI.s(16))
	var f := AppDesign.heading_font(get_theme_default_font())
	if f != null:
		b.add_theme_font_override("font", f)
	for c: String in ["font_color", "font_focus_color"]:
		b.add_theme_color_override(c, AppTheme.TEXT if on else AppTheme.MUTED)
	b.add_theme_color_override("font_hover_color", AppTheme.TEXT)
	b.pressed.connect(func() -> void:
		if _tab == key:
			return
		_tab = key
		_hover = ""
		_rebuild_header()
		_cards_box.replace(_build_cards)
		_hero_key = ""
		_show_default())
	return b


func _set_filter(wid: String) -> void:
	_world_filter = wid
	_rebuild_header()
	_apply_filter()


## Every tile of the tab at once (no animation; data changed). The search and the world filter only hide tiles.
func _rebuild_cards() -> void:
	_cards_box.clear()
	_build_cards()


func _build_cards() -> void:
	_cards.clear()
	_view = StartViews.view_of(_tab)
	SoftEdge.set_plain(_cards_scroll, _view != "list")
	var shown := _matching()
	var pinned := StartViews.favs()
	var sort := StartViews.sort_of(_tab)
	var list := StartViews.sorted(_camps if _tab == "c" else _players if _tab == "p" else _worlds, _tab, str(sort["key"]), bool(sort["desc"]), pinned)
	var groups: Array = [{"title": "", "entries": list}]
	_grouped = _tab == "c" and StartViews.grouped() and not list.is_empty()
	if _grouped:
		groups = StartViews.by_world(list, pinned)
	_head.visible = _view == "list" and not list.is_empty()
	if _head.visible:
		_head.show_columns(StartViews.COLUMNS[_tab], ACTIONS[_tab], sort)
	for g: Dictionary in groups:
		if _grouped:
			_cards_box.add_heading(str(g["title"]))
		for e: Dictionary in g["entries"]:
			var t := _campaign_tile(e) if _tab == "c" else _player_tile(e) if _tab == "p" else _world_tile(e)
			var card := _add_card(_tab + ":" + str(e["id"]), t, shown, pinned)
			_tile_picture(card, str(t.get("picture", "")), str(t.get("map", "")), str(t.get("style", "")))
	_cards_box.add_tile(_none_tile(), "none", shown.has("none"))
	if _tab == "c":
		_cards_box.add_tile(_new_tile(tr("New campaign"), tr("World, rules, group – step by step"), _new_campaign), "new")
	elif _tab == "p":
		_cards_box.add_tile(_new_tile(tr("New player"), tr("Name, contact, characters – for campaigns in every world"), new_player), "new")
	else:
		_cards_box.add_tile(_new_tile(tr("New world"), tr("Start empty, or import one from a package"), _new_world), "new")
	_fit_soon()                           # the room for this view


## Quick actions per tab (the list keeps the room for them).
const ACTIONS := {"c": 3, "w": 2, "p": 0}


## One tile (or row) of the view. t: title, lines, short, color, chips, action, icon, open, actions, cells, initial.
func _add_card(key: String, t: Dictionary, shown: Dictionary, pinned: Array) -> StartCard:
	var card := StartCard.new()
	if _view == "list":
		var row := StartLine.new()
		row.columns = StartViews.COLUMNS[_tab]
		row.cells = t["cells"]
		card = row
	else:
		card.style = _view
		card.tilting = bool(App.get_setting("start_motion", true)) and bool(App.get_setting("start_tilt", true))
	card.pic_h = _pic_h()
	card.short = str(t["short"])
	card.actions = t["actions"]
	card.can_pin = true
	card.pinned = pinned.has(key)
	card.setup(key, str(t["title"]), str(t["line1"]), str(t["line2"]), t["color"], t["chips"], str(t["action"]), str(t["icon"]))
	if t.has("initial"):
		card.set_initial(str(t["initial"]))
	card.hovered.connect(_on_hover.bind(key))
	card.activated.connect(t["open"])
	card.pin_toggled.connect(StartViews.toggle_fav.bind(key))
	_cards_box.add_tile(card, key, shown.has(key))
	card.item_rect_changed.connect(_soft_tiles_soon)
	_cards.append(card)
	return card


func _campaign_tile(c: Dictionary) -> Dictionary:
	var cid := str(c["id"])
	var status := str(c["status"])
	var chips: Array = [[str(c["status_label"]), _status_color(status)]]
	if cid == str(_default_campaign().get("id", "")):
		chips.append([tr("Last played"), c["color"]])
	var world := str(c["world_name"]) if not str(c["world_name"]).is_empty() else tr("No world")
	var next: Dictionary = c["next_session"]
	var date := str(next.get("date", ""))
	return {
		"title": str(c["name"]), "line1": "%s · %s" % [world, c["system"]],
		"line2": "%s · %s" % [tr("Session %d") % int(c["session_number"]), c["played_text"]],
		"short": str(c["played_text"]) if status == "active" else str(c["status_label"]),
		"color": c["color"], "chips": chips, "action": tr("Open"), "icon": "arrow-right", "open": _open_campaign.bind(cid),
		"actions": [["play", tr("Continue playing"), _continue.bind(cid)], ["square-pen", tr("Prepare session"), _prepare.bind(cid)],
			["book", tr("Wiki of %s") % world, _open_wiki.bind(cid)]],
		"cells": {"world": world, "session": str(int(c["session_number"])), "played": str(c["played_text"]),
			"next": tr("Session in progress") if str(next.get("status", "")) == "running" else CampaignOps.format_date(date, true) if not date.is_empty() else "–",
			"status": [str(c["status_label"]), _status_color(status)]},
		"picture": str(c["cover"]), "map": str(_tour(str(c["world_id"])).get("asset_id", "")), "style": ThemePictures.of(cid),
	}


func _player_tile(p: Dictionary) -> Dictionary:
	var active := bool(p["active"])
	var names: Array = p["characters"]
	var status: Array = [tr("Active") if active else tr("Inactive"), AppTheme.SUCCESS if active else AppTheme.MUTED]
	return {
		"title": str(p["name"]), "line1": str(p["campaign_text"]) if not str(p["campaign_text"]).is_empty() else tr("No campaign yet"),
		"line2": tr("Plays %s") % ", ".join(names) if not names.is_empty() else tr("No character yet"),
		"short": str(status[0]) if not active else ", ".join(names) if not names.is_empty() else tr("No character yet"),
		"color": p["color"], "chips": [status], "action": tr("Edit player"), "icon": "pencil", "open": open_player.bind(str(p["id"])),
		"actions": [], "initial": str(p["initial"]),
		"cells": {"campaigns": str(p["campaign_text"]) if not str(p["campaign_text"]).is_empty() else "–",
			"characters": ", ".join(names) if not names.is_empty() else "–", "status": status},
		"picture": str(p["picture"]),
	}


func _world_tile(w: Dictionary) -> Dictionary:
	var wid := str(w["id"])
	var names: Array = w["campaign_names"]
	return {
		"title": str(w["name"]), "line1": tr("%d campaigns · %d pages · %d places") % [names.size(), int(w["pages"]), int(w["places"])],
		"line2": " · ".join(names) if not names.is_empty() else tr("No campaign yet"),
		"short": " · ".join(names) if not names.is_empty() else tr("No campaign yet"),
		"color": w["color"], "chips": [], "action": tr("Edit world"), "icon": "pencil", "open": _edit_world.bind(wid),
		"actions": [["book", tr("Open wiki"), func() -> void: App.navigate("wiki", {"world_id": wid})],
			["plus", tr("New campaign in %s") % w["name"], _new_campaign.bind(wid)]],
		"cells": {"campaigns": " · ".join(names) if not names.is_empty() else "–", "pages": str(int(w["pages"])), "places": str(int(w["places"]))},
		"map": str(_tour(wid).get("asset_id", "")), "style": ArtPacks.find("app", "world", wid),
	}


## Keys of the tiles the search and the world filter let through ("none" = the hint that nothing matches).
func _matching() -> Dictionary:
	var out := {"new": true}
	var list: Array = _visible_camps().map(func(c: Dictionary) -> String: return "c:" + str(c["id"])) if _tab == "c" \
		else _visible_players().map(func(p: Dictionary) -> String: return "p:" + str(p["id"])) if _tab == "p" \
		else _visible_worlds().map(func(w: Dictionary) -> String: return "w:" + str(w["id"]))
	for k: String in list:
		out[k] = true
	if list.is_empty() and not _search.text.strip_edges().is_empty():
		out["none"] = true
	return out


## The search or the world filter changed: tiles that do not match fade out, the others move up.
func _apply_filter() -> void:
	var shown := _matching()
	for c: Node in _cards_box.find_children("NoMatch", "", true, false):
		(c as Label).text = _none_text()
	_cards_box.filter(func(key: String) -> bool: return shown.has(key))


func _none_tile() -> Control:
	var l := UI.label(_none_text(), "Muted")
	l.name = "NoMatch"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size = _tile_size()
	return l


## Size of the tiles that are no StartCard ("New …", "Nothing matches"), px.
func _tile_size() -> Vector2:
	match _view:
		"list":
			return Vector2(0, UI.s(StartLine.ROW_H))
		"small":
			return Vector2(UI.s(StartCard.SMALL_W), UI.s(StartCard.SMALL_PIC_H + StartCard.SMALL_BODY_H + StartCard.SMALL_LIFT))
		"poster":
			var h := _pic_h() + StartCard.BODY_H
			return Vector2(UI.s(roundf(h * StartCard.POSTER)), UI.s(h + StartCard.LIFT))
	return Vector2(UI.s(StartCard.W), UI.s(_pic_h() + StartCard.BODY_H + StartCard.LIFT))


func _none_text() -> String:
	var q := _search.text.strip_edges() if _search != null else ""
	return tr("Nothing matches “%s”.") % q


func _status_color(status: String) -> Color:
	return AppTheme.SUCCESS if status == "active" else AppTheme.WARNING if status == "paused" else AppTheme.MUTED


## The picture of a tile: the cover, else the world map, else the one of the picture style (small thumbnails, never the full pictures).
func _tile_picture(card: StartCard, cover: String, map_asset: String, style := "") -> void:
	var id := cover if not cover.is_empty() else map_asset if not map_asset.is_empty() else style
	if id.is_empty():
		return
	var ref: WeakRef = weakref(card)
	Library.request_thumbnail(id, func(tex: Variant) -> void:
		var c: Variant = ref.get_ref()
		if c != null and tex is Texture2D:
			(c as StartCard).set_picture(tex), 512)


func _new_tile(title: String, text: String, action: Callable) -> Control:
	var b := Button.new()
	var box := _tile_size()
	var lift := 0.0 if _view == "list" else StartCard.SMALL_LIFT if _view == "small" else StartCard.LIFT
	b.custom_minimum_size = Vector2(box.x * (0.85 if _view == "large" else 1.0), box.y - UI.s(lift))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = title
	for st: Array in [["normal", 0.3, 0.45], ["focus", 0.3, 0.45], ["hover", 0.85, 0.6], ["pressed", 0.85, 0.7], ["hover_pressed", 0.85, 0.7]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(AppTheme.ground(0.4), float(st[2]))
		sb.border_color = Color(AppTheme.ACCENT if float(st[1]) > 0.5 else AppTheme.TEXT, float(st[1]))
		sb.set_border_width_all(maxi(1, UI.s(1)))
		sb.set_corner_radius_all(UI.s(StartCard.RADIUS))
		b.add_theme_stylebox_override(str(st[0]), sb)
	StartLook.button(b, false, AppTheme.ACCENT)      # the design's frame, where it draws buttons
	var plus := UI.icon_rect("plus", 22, AppTheme.ACCENT)
	var t := UI.label(title, "H3")
	t.uppercase = AppDesign.upper()
	var sub := UI.label(text, "Small")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for l: Label in [t, sub]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if _view in ["small", "list"]:
		t.add_theme_font_size_override("font_size", UI.s(14))
		b.tooltip_text = "%s\n%s" % [title, text]
		sub.visible = false
	var v: BoxContainer = UI.hbox([plus, t, sub], 10) if _view == "list" else UI.vbox([plus, t, sub], 10)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	for c: Control in [v, plus, t, sub]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad := UI.margin(v, 4 if _view in ["small", "list"] else 14)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(pad))
	b.pressed.connect(action)
	var m := MarginContainer.new()
	for side: String in ["left", "right", "bottom"]:      # the theme's margins would shift it against the tiles
		m.add_theme_constant_override("margin_" + side, 0)
	m.add_theme_constant_override("margin_top", UI.s(lift))
	m.add_child(b)
	return m

# ================================================================ hover: title area and map

func _on_hover(key: String) -> void:
	_hover = key
	_away = 0.0
	ViewWarmup.raise("world" if key.begins_with("w:") else "campaigns")
	_show(key)


func _show_default() -> void:
	if not is_inside_tree():
		return
	var key := _default_key()
	if key.begins_with("welcome:"):
		_show_hero(key, _hero_welcome)
		_fallback({})
	else:
		_show(key)


## What the title area shows while no tile is pointed at: "c:<campaign id>" (the players tab keeps showing the
## campaign), "w:<world id>" (worlds tab) or "welcome:<tab>".
func _default_key() -> String:
	if _tab == "c" or _tab == "p":
		var c := _default_campaign()
		return "welcome:" + _tab if c.is_empty() else "c:" + str(c["id"])
	var wid := str(_default_campaign().get("world_id", ""))
	if _world(wid).is_empty() and not _worlds.is_empty():
		wid = str(_worlds[0]["id"])
	return "welcome:" + _tab if _world(wid).is_empty() else "w:" + wid


func _show(key: String) -> void:
	var id := key.substr(2)
	if key.begins_with("p:"):
		# a player: the campaign they played last (the campaign tiles are in that order)
		var mine: Array = (_player(id).get("campaigns", []) as Array).map(func(c: Dictionary) -> String: return str(c["id"]))
		for c: Dictionary in _camps:
			if mine.has(str(c["id"])):
				_show("c:" + str(c["id"]))
				return
		_show_default()
		return
	if key.begins_with("c:"):
		var c := _camp(id)
		if c.is_empty():
			return
		_show_hero(key, _hero_campaign.bind(c))
		# the campaign's own choice (campaign settings) comes before the world map
		var bg := str(c.get("bg", "auto"))
		if bg == "design":
			_map.show_none()
			return
		if bg in ["cover", "image"]:
			_show_picture(str(c["cover"]) if bg == "cover" else str(c.get("bg_asset", "")), bool(c.get("bg_blur", true)))
			return
		var t := _tour(str(c["world_id"]))
		if t.is_empty():
			if bg == "map":
				_map.show_none()
			else:
				_fallback(c)
			return
		var focus: Variant = null
		for p: Dictionary in t["pins"]:
			if str(p["cid"]) == id:
				focus = p["pos"]
		_map.show_tour(t, focus, [id])
	else:
		var w := _world(id)
		if w.is_empty():
			return
		_show_hero(key, _hero_world.bind(w))
		var t := _tour(id)
		if t.is_empty():
			_fallback({})
			return
		var pins: Array = t["pins"]
		_map.show_tour(t, pins[0]["pos"] if not pins.is_empty() else null, pins.map(func(p: Dictionary) -> String: return str(p["cid"])))


## Without a world map: what the setting says (cover picture of the campaign, own picture or the design's background).
func _fallback(c: Dictionary) -> void:
	var mode := str(App.get_setting("start_fallback", "cover"))
	var id := ""
	if mode == "cover":
		id = str(c.get("cover", ""))
		if id.is_empty():
			id = ArtPacks.find("app", "start")
	elif mode == "image":
		id = str(App.get_setting("start_image", ""))
	_show_picture(id, true)


## A Library picture as the background: blurred (a mood only) or sharp (the picture itself, drifting slowly). Nothing
## to show: the design's background.
func _show_picture(id: String, blur: bool) -> void:
	if id.is_empty() or Library.get_item(id).is_empty():
		_map.show_none()
		return
	if blur and _blurred.has(id):
		_map.show_picture(id, _blurred[id])
		return
	_map.show_none()
	_want_pic = id + (":blur" if blur else ":sharp")
	var want := _want_pic
	if blur:
		Library.request_thumbnail(id, func(tex: Variant) -> void:
			if not is_instance_valid(self) or not (tex is Texture2D):
				return
			_blurred[id] = StartMap.blurred(tex)
			if _want_pic == want:
				_map.show_picture(id, _blurred[id]), 256)
	else:
		Library.request_texture(id, func(tex: Variant) -> void:
			if is_instance_valid(self) and tex is Texture2D and _want_pic == want:
				_map.show_picture(id + ":sharp", tex), StartMap.map_side(get_window().current_screen))


func _show_hero(key: String, build: Callable) -> void:
	if key == _hero_key:
		return
	_hero_key = key
	_hero_build = build
	var old := _heroes[_front]
	_front = 1 - _front
	var hero := _heroes[_front]
	UI.clear(hero)
	hero.add_child(build.call())
	_fit_hero_content(hero)
	hero.visible = true
	var motion := bool(App.get_setting("start_motion", true))
	var tw := hero.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	hero.modulate.a = 0.0 if motion else 1.0
	hero.position.y = UI.s(14) if motion else 0.0
	tw.tween_property(hero, "modulate:a", 1.0, 0.55)
	tw.tween_property(hero, "position:y", 0.0, 0.7)
	if old.visible:
		var out := old.create_tween()
		out.tween_property(old, "modulate:a", 0.0, 0.3 if motion else 0.0)
		out.tween_callback(func() -> void:
			if old != _heroes[_front]:
				old.visible = false
				_fit_hero())                  # the title area is as high as the one shown now
	_fit_hero.call_deferred()


## What the title area shows, built again in place (no fade) for a new layout.
func _rebuild_hero() -> void:
	if not _hero_build.is_valid() or _hero_key.is_empty():
		return
	var hero := _heroes[_front]
	UI.clear(hero)
	hero.add_child(_hero_build.call())
	_fit_hero_content(hero)
	_fit_hero.call_deferred()


## A low window (in the tree, so the sizes are the real ones): the title on one line (its font down to 28 px; a longer
## one still wraps) and a row of buttons that would wrap uses the short form of a button ("Wiki" for "Wiki of …").
func _fit_hero_content(hero: Control) -> void:
	if not _compact:
		return
	var room := float(UI.s(_hero_w))
	for n in hero.find_children("*", "Label", true, false):
		var l := n as Label
		if not l.has_meta("title"):
			continue
		var font := l.get_theme_font("font")
		var fs := l.get_theme_font_size("font_size")
		var w := font.get_string_size(l.text.to_upper() if l.uppercase else l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if w > room:
			l.add_theme_font_size_override("font_size", maxi(UI.s(28), floori(fs * room / w)))
	for n in hero.find_children("*", "HFlowContainer", true, false):
		var f := n as HFlowContainer
		var need := -float(f.get_theme_constant("h_separation"))
		for c in f.get_children():
			need += (c as Control).get_combined_minimum_size().x + f.get_theme_constant("h_separation")
		if need <= room:
			continue
		for c in f.get_children():
			if c is Button and c.has_meta("short"):
				(c as Button).tooltip_text = (c as Button).text
				(c as Button).text = str(c.get_meta("short"))


func _fit_hero() -> void:
	var h := 0.0
	for v: VBoxContainer in _heroes:
		if v.visible:
			h = maxf(h, v.get_combined_minimum_size().y)
	_hero_host.custom_minimum_size.y = h


func _process(delta: float) -> void:
	_check_fit()
	_update_avoid()
	# back to the last campaign when the pointer has left the tiles (and no tile has the keyboard focus)
	if not _hover.is_empty():
		var over := _cards_scroll.get_global_rect().intersection(get_global_rect()).has_point(get_global_mouse_position())
		var focus := get_viewport().gui_get_focus_owner()
		if over or (focus != null and _cards_box.is_ancestor_of(focus)):
			_away = 0.0
		else:
			_away += delta
			if _away > AWAY:
				_hover = ""
				_show_default()
	var moving := _map.is_moving() or _cards_box.is_animating() or _cards.any(func(c: Variant) -> bool: return is_instance_valid(c) and (c as StartCard).is_animating())
	App.set_continuous(CONT_KEY, moving)

# ================================================================ title area contents

func _eyebrow(text: String, color: Color, icon_name: String = "globe") -> Control:
	color = AppTheme.ink(color)
	var l := UI.label(text, "Small")
	l.uppercase = true
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", UI.s(13))
	return UI.hbox([UI.icon_rect(icon_name, 15, color), l], 8)


func _title(text: String) -> Label:
	var l := UI.h1(text)
	l.set_meta("title", true)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", UI.s(36 if _compact else 52))
	l.add_theme_color_override("font_shadow_color", Color(AppTheme.ground(0.6), 0.6) if AppTheme.is_light() else Color(0, 0, 0, 0.45))
	l.add_theme_constant_override("shadow_offset_y", UI.s(2))
	l.add_theme_constant_override("shadow_outline_size", UI.s(8))
	return l


func _text(text: String, color: Color = AppTheme.TEXT) -> Label:
	var l := UI.paragraph(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", UI.s(16))
	l.add_theme_color_override("font_color", color)
	l.custom_minimum_size.x = UI.s(_hero_w - 80)
	if _compact:                          # a low window: a few lines, the whole text in the tooltip
		l.max_lines_visible = COMPACT_LINES
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = text
		l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


func _meta(parts: Array) -> Control:
	var row := UI.flow([], 22)
	for p: Variant in parts:
		if p is Control:
			row.add_child(p)
		elif not str(p).is_empty():
			var l := UI.label(str(p))
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.12))
			row.add_child(l)
	return row


## The shorter text a button takes in the smaller title area when its row would wrap (_fit_hero_content).
func _short(b: Button, text: String) -> Button:
	b.set_meta("short", text)
	return b


func _big(b: Button) -> Button:
	b.custom_minimum_size.y = UI.s(40 if _compact else 44)
	b.add_theme_font_size_override("font_size", UI.s(15))
	return b


func _hero_campaign(c: Dictionary) -> Control:
	var cid := str(c["id"])
	var world := str(c["world_name"]) if not str(c["world_name"]).is_empty() else tr("No world")
	var recap := str(c["recap"])
	var text := ("%s %s" % [tr("What happened so far:"), recap]) if bool(c["recap_is_session"]) else recap
	var next_l := UI.label(str(c["next_text"]))
	next_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var next_row := UI.hbox([UI.icon_rect("calendar", 15, AppTheme.MUTED), next_l], 8)
	var play := _big(UI.primary(tr("Continue playing"), "play", _continue.bind(cid)))
	play.mouse_entered.connect(ViewWarmup.raise.bind("play"))
	var buttons := UI.flow([
		play,
		_big(UI.button(tr("Prepare session"), "square-pen", _prepare.bind(cid))),
		_short(_big(UI.button(tr("Wiki of %s") % world, "book", _open_wiki.bind(cid))), tr("Wiki")),
	], 12)
	var meta: Array = [tr("Session %d") % int(c["session_number"]), tr("Level %d") % int(c["level"]) if int(c["level"]) > 0 else "",
		str(c["date"]), next_row]
	if not (c["party"] as Array).is_empty():
		var party := UI.hbox([], -UI.s(8))
		var names: Array = []
		for p: Dictionary in c["party"]:
			party.add_child(_disc(str(p["initial"]), p["color"], str(p["name"])))
			names.append(str(p["name"]))
		party.tooltip_text = ", ".join(names)
		if _compact:                      # a low window: the party next to the session, the buttons stay in one row
			meta.append(party)
		else:
			buttons.add_child(UI.margin(party, 0, 8, 6))
	var v := UI.vbox([
		_eyebrow("%s · %s · %s" % [world, c["system"], c["status_label"]], c["color"]),
		_title(str(c["name"])),
	], _hero_sep())
	if not text.is_empty():
		v.add_child(_text(text, AppTheme.TEXT.darkened(0.08)))
	v.add_child(_meta(meta))
	v.add_child(UI.margin(buttons, 0, 0, 4))
	return v


## Room between the lines of the title area.
func _hero_sep() -> float:
	return 8.0 if _compact else 14.0


func _hero_world(w: Dictionary) -> Control:
	var wid := str(w["id"])
	var recent: Array = w["recent"]
	var v := UI.vbox([
		_eyebrow(tr("World · today is %s") % w["date"] if not str(w["date"]).is_empty() else tr("World"), w["color"]),
		_title(str(w["name"])),
	], _hero_sep())
	if not str(w["description"]).is_empty():
		v.add_child(_text(str(w["description"]), AppTheme.TEXT.darkened(0.08)))
	v.add_child(_meta([tr("%d pages") % int(w["pages"]), tr("%d places") % int(w["places"]), tr("%d NPCs") % int(w["npcs"]),
		tr("%d open quests") % int(w["quests"])]))
	if not recent.is_empty():
		var r := UI.label(tr("Recently changed: %s") % ", ".join(recent), "Muted")
		r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		v.add_child(r)
	v.add_child(UI.margin(UI.flow([
		_big(UI.primary(tr("Edit world"), "pencil", _edit_world.bind(wid))),
		_short(_big(UI.button(tr("New campaign in %s") % w["name"], "plus", _new_campaign.bind(wid))), tr("New campaign")),
		_big(UI.button(tr("Open wiki"), "book", func() -> void: App.navigate("wiki", {"world_id": wid}))),
	], 12), 0, 0, 4))
	return v


func _hero_welcome() -> Control:
	if _tab == "w":
		return UI.vbox([
			_eyebrow(tr("Welcome"), AppTheme.ACCENT, "sparkles"),
			_title(tr("Your first world")),
			_text(tr("A world holds the wiki, the world maps and the calendar; your campaigns are played in it. Start with a world and add its campaigns later."), AppTheme.TEXT.darkened(0.08)),
			UI.margin(UI.flow([
				_setup_button(),
				_big(UI.button(tr("Create world"), "plus", _new_world)),
				_big(UI.button(tr("Import world …"), "package", _import_package)),
			], 12), 0, 0, 4),
		], _hero_sep())
	return UI.vbox([
		_eyebrow(tr("Welcome"), AppTheme.ACCENT, "sparkles"),
		_title(tr("Your first campaign")),
		_text(tr("A campaign holds your sessions and scenes, its world the wiki, the world maps and the calendar. Start with a campaign: its world is made with it."), AppTheme.TEXT.darkened(0.08)),
		UI.margin(UI.flow([
			_setup_button(),
			_big(UI.button(tr("Create campaign"), "plus", _new_campaign)),
			_big(UI.button(tr("Import adventure …"), "package", _import_package)),
		], 12), 0, 0, 4),
	], _hero_sep())


func _setup_button() -> Button:
	var draft := StartSetup.has_draft()
	var b := _big(UI.primary(tr("Continue setup") if draft else tr("Guided setup"), "sparkles", open_setup))
	b.tooltip_text = tr("World, rules, first campaign and group – step by step")
	return b


func _disc(initial: String, color: Color, tip: String) -> Label:
	var l := UI.label(initial, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size = UI.sv(36, 36)
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.add_theme_color_override("font_color", StartLook.on(color))
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(UI.s(18))
	sb.border_color = AppTheme.ground(0.4)
	sb.set_border_width_all(UI.s(2))
	l.add_theme_stylebox_override("normal", sb)
	return l

# ================================================================ guided setup

## The guided setup over the start screen (the tiles and the title area fade out meanwhile).
func open_setup() -> void:
	if _setup != null and is_instance_valid(_setup):
		return
	_setup = StartSetup.new()
	_setup.name = "StartSetup"
	_setup.backdrop = _map
	_setup.closed.connect(_on_setup_closed)
	add_child(UI.full_rect(_setup))
	_fade(_main, false)


func setup() -> StartSetup:
	return _setup


func _on_setup_closed(_cid: String) -> void:
	if _setup != null and is_instance_valid(_setup):
		_setup.queue_free()
	_setup = null
	_fade(_main, true)
	_dirty = true
	_refresh_if_needed()


func _fade(c: Control, on: bool) -> void:
	if not bool(App.get_setting("start_motion", true)) or not is_inside_tree():
		c.visible = on
		c.modulate.a = 1.0
		return
	c.visible = true
	if on:
		c.modulate.a = 0.0
	var tw := c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "modulate:a", 1.0 if on else 0.0, 0.3)
	if not on:
		tw.tween_callback(func() -> void: c.visible = false)


## The list "Next steps" of the campaign made by the guided setup, next to the title area until all is done or hidden.
func _fill_next() -> void:
	if _next_box == null:
		return
	UI.clear(_next_box)
	_fit_soon()                           # the title area takes the room the list leaves
	_list_key = ""
	var d: Variant = App.get_setting("setup_checklist", {})
	if not (d is Dictionary) or bool((d as Dictionary).get("hidden", false)):
		return
	var cid := str((d as Dictionary).get("cid", ""))
	var items := StartData.checklist(cid)
	if items.is_empty() or items.all(func(t: Dictionary) -> bool: return bool(t["done"])):
		return
	_list_key = cid + ":" + "".join(items.map(func(t: Dictionary) -> String: return "1" if bool(t["done"]) else "0"))
	var list := StartSetup.checklist_panel(cid, func(id: String) -> void: StartSetup.run_step(cid, id),
		func() -> void: App.set_setting("setup_checklist", {"cid": cid, "hidden": true}), _compact)
	list.custom_minimum_size.x = UI.s(380)
	_next_box.add_child(list)

# ================================================================ actions

func _remember(cid: String) -> void:
	App.set_setting("start_campaign", cid)


func _open_campaign(cid: String) -> void:
	_remember(cid)
	App.navigate("campaigns", {"campaign_id": cid})


## Play the scene the campaign stopped at (DashboardView.resume_scene); without scenes the campaign page opens.
func _continue(cid: String) -> void:
	_remember(cid)
	var s := StartData.resume_session(cid)
	if s.is_empty():
		App.toast(tr("This campaign has no scenes yet."), "warning")
		App.navigate("campaigns", {"campaign_id": cid})
		return
	CampaignOps.start_scene(resume_scene(s, Campaigns.list_scenes(cid, str(s["id"]))))


func _prepare(cid: String) -> void:
	_remember(cid)
	var c := _camp(cid)
	var s: Dictionary = c.get("next_session", {})
	if s.is_empty():
		App.navigate("campaigns", {"campaign_id": cid})
	else:
		App.navigate("campaigns", {"campaign_id": cid, "session_id": str(s["id"])})


func _open_wiki(cid: String) -> void:
	_remember(cid)
	App.navigate("wiki", {"campaign_id": cid})


## The window of a player (PlayerWindow) over the start screen.
func open_player(pid: String) -> Window:
	return PlayerWindow.open(self, pid)


## A new player (the player window opens on it).
func new_player() -> Window:
	return PlayerWindow.open(self, "")


## The settings of the world in their window, over the start screen.
func _edit_world(wid: String) -> void:
	App.navigate("world", {"world_id": wid, "tab": "settings", "group": "general"})


func _new_campaign(world_id: String = "") -> void:
	CampaignWizard.open(self, func(opts: Dictionary) -> void:
		var c := CampaignOps.create_campaign(str(opts["name"]), opts)
		_remember(str(c["id"]))
		App.navigate("campaigns", {"campaign_id": c["id"]}), world_id)


func _new_world() -> void:
	UI.prompt(self, tr("New world"), tr("Name of the world"), "", func(name: String) -> void:
		if name.strip_edges().is_empty():
			return
		var w := Wiki.create_world(name.strip_edges())
		App.navigate("world", {"world_id": str(w["id"])}))


func _import_package() -> void:
	UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open",
		["*.%s;%s" % [DmcPack.EXT, tr("Table Imp package")]], tr("Import package"))


## Into the app with its sidebar: the view used last before the start screen.
func _to_app() -> void:
	var v := str(App.get_setting("last_app_view", "campaigns"))
	App.navigate(v if not Views.get_def(v).is_empty() and not v in ["dashboard", "settings"] else "campaigns")


## Scene "Continue" resumes in a session: the scene Play is running in this session, else the scene marked active, else
## the first scene not done yet, else the last scene.
static func resume_scene(session: Dictionary, scenes: Array) -> Dictionary:
	if scenes.is_empty():
		return {}
	var running: Dictionary = Play.active_scene() if Play.is_running() else {}
	for sc: Dictionary in scenes:
		if not running.is_empty() and str(sc.get("id", "")) == str(running.get("id", "")):
			return sc
	for sc: Dictionary in scenes:
		if str(sc.get("status", "")) == "active":
			return sc
	var first := CampaignOps.first_unplayed_scene(session)
	if not first.is_empty():
		for sc: Dictionary in scenes:
			if str(sc.get("id", "")) == str(first["id"]):
				return sc
		return first
	return scenes[scenes.size() - 1]
