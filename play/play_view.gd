class_name PlayView
extends Control
## View "play": the GM control surface of a live scene.
## Top bar: scene switcher + player display controls. Left: map tool strip. Centre: the live MapView
## owned by Play (GM sees everything, fog as a translucent tint) with the fog / light option bar.
## Globe / W: the world map takes the place of the battle map (PlayWorldMap).
## Right dock (folds in / out): Initiative · Scene · Handouts · Sound · Tokens · TV.

const DOCK_W := 400.0
## [stable key (node name), icon, English title, English tooltip] — title + tooltip are translated
## where they are displayed (_build / _on_tab_changed).
const TABS: Array = [
	["initiative", "swords", "Fight##tab", "Order, damage, conditions, triggers"],
	["scene", "scroll", "Scene", "Scene description and notes"],
	["handouts", "image", "Handouts", "Show handouts on the player display"],
	["sound", "music", "Sound", "Music, ambience and map sounds"],
	["tokens", "users", "Tokens", "Tokens on the map"],
	["tv", "tv", "TV", "Player display: screen, calibration, view, mood"],
	["weather", "cloud-rain", "Weather", "Weather on the map: kind, wind, snow, fronts, openings, sound"],
	# playint (wave 7): session log (journal/) + quick generators (gen/)
	["log", "notebook-pen", "Log##tab", "Running session log: events, your notes, summary for next time"],
	["gen", "wand-sparkles", "Generators", "Names, NPCs, loot, rumours and taverns in two clicks"],
	# wiki stage 4: pages of the scene, search, what the players know (cards over the map, ⌘K)
	["wiki", "book", "Wiki", "Pages of this scene and of the world: open them as cards, set what the players know (⌘K searches)"],
	# filled by the extension at the dock "room.light" (_fill_light); hidden without one
	["light", "lamp", "Light##tab", "Lights in the room: mood, effects, brightness"],
]

var tools: PlayTools

var _built := false
var desk: PlayDesk
var _main: Control
# top bar
var _title: Label
var _kind: Label
var _scene_opt: OptionButton
var _prev: Button
var _next: Button
var _tv_open: Button
var _tv_states: HBoxContainer                # pause / blackout / freeze, while they are on (click: off)
# option bar
var _bar: Control
var _fog_on: Button
var _fog_mode: OptionButton
var _los: Button
var _dark: HSlider
var _env: OptionButton
var _tool_opts: HBoxContainer
var _brush: HSlider
var _brush_label: Label
var _hide: Button
var _shape: OptionButton
var _walk_form: OptionButton        # walk tool: how a group walks, how fast figures walk
var _walk_speed: HSlider
var _walk_label: Label
var _walk_steps: Button             # …and the sound of their steps (PlayStepsMenu)
var _walls: Button
var _tv_rect: Button
var _reveal_all: Button
var _reset_fog: Button
var _fog_help: Button
var _legend: PlayFogLegend
var _menu: PlayActionMenu
var _ask_ids := PackedStringArray()     # whom the walk tool's open question is about
var _asks: Array = []                   # questions that wait for another menu to close: [[stair id, token ids]]
var _ask_timer := false
var _cards: WikiCardHost                     # wiki stage 4: floating wiki cards over the map
var _discovery: PlayDiscoveryBar             # wiki stage 4: "Should the players know …?"
var _top_row: HBoxContainer
var _top_panel: Control
var _rot_accum := 0.0
# playint (wave 7): calendar widget + dice in the top bar, time of day in the option bar, weather offers
var _calendar: CalendarWidget
var _dice_btn: Button
var _light_quick: HBoxContainer              # the button of the lights in the room (extension)
var _menu_btn: Button
var _daylight: Button
var _sky_label: Label
var _bar_flow: HFlowContainer
var _bar_right: Control
var _grid_note: Button   # playgap: "Grid estimated" for picture maps
# map area
var _map_host: Control
var _nomap: Control
var _nomap_title: Label
var _nomap_text: RichTextLabel
var _nomap_sub: Label
var _hint: Label
var _hint_close: Button
var _hint_off := false             # the current tool hint was closed for good (play_hints_off)
var _tool_buttons: Dictionary = {}
var _strip: Control
var _dock: AppTabPages
var _dock_grip: DockResizer
var _dock_fold: Collapsible
var _dock_toggle: Button
var _space_down := false
var _space_panned := false
var _view_sized := false
const SETTLE_MS := 1500
var _dock_auto_folded := false           # the outliner folded the side panel away (small window): give it back on close
var _settle_until := 0                   # ticks (ms) until the start view follows the map's final size
var _settle_view := {}                   # {center, zoom} of a restored view; empty = whole map
# layersplay (wave 9): the GM's outliner (left of the map) + picture drops onto the map
var _outline: PlayOutlinerPanel
var _outline_fold: Collapsible
var _outline_btn: Button
var _world: PlayWorldMap               # world map over the middle (W)
var _world_btn: Button
var _nomap_world: Button
var _import_pending: Dictionary = {}   # assets-fix: request id -> {pos, rows, char_mode}
# scene editor P7: the quick bar at the bottom centre of the map (grid = this scene's grid switch, snap / animation =
# view settings play_qb_*), the flow's banners above it (PlayFlowOverlay)
var _quickbar: QuickBar
var _flow_overlay: PlayFlowOverlay
var _turns: PlayTurnStrip              # round, current figure, next ones, "Next": over the map while a fight runs
## The open "Start a fight" window (P8: one at a time) and the figures triggers let appear while it is open (they join
## the fight once it starts).
var _combat_dlg: ConfirmationDialog
var _combat_extra := PackedStringArray()
var _tv_sync_queued := false
var _sync_queued := false


func _ready() -> void:
	_build()
	Play.state_changed.connect(_sync)
	Play.scene_changed.connect(_on_scene_changed)
	Play.tv_changed.connect(_queue_sync_tv)
	Play.presentation.changed.connect(_queue_sync_tv)
	Play.selection_changed.connect(func(_id: String) -> void: _update_hint())
	Play.selection_set_changed.connect(_update_hint)   # multiselect
	Play.tokens_changed.connect(_update_hint)
	Play.initiative_changed.connect(_on_initiative_changed)
	Campaigns.changed.connect(func(_k: String, _i: String) -> void: _queue_sync())
	visibility_changed.connect(_on_visibility)
	resized.connect(_apply_compact)
	Play.handout_shown.connect(func(_h: Dictionary) -> void: _sync_world())
	Play.handout_cleared.connect(_sync_world)
	_on_scene_changed()
	_on_visibility()


## Once per frame: an autosave writes several characters at a time.
func _queue_sync() -> void:
	if _sync_queued or not is_visible_in_tree():
		return
	_sync_queued = true
	(func() -> void:
		_sync_queued = false
		if is_visible_in_tree():
			_sync()).call_deferred()


## "Start a fight" (not during a fight): the side panel's fight tab with who takes part; `preselect` = figures that are
## ticked (a trigger let them appear). A campaign without the combat module has no such tab: the window of package 4
## opens instead (and is returned).
func open_combat_start(preselect: PackedStringArray = PackedStringArray()) -> ConfirmationDialog:
	if not Play.is_running() or Play.initiative.in_combat():
		return null
	if _dock.is_page_hidden("initiative"):
		return _open_combat_window(preselect)
	_show_dock()
	open({"tab": "initiative"})
	(_dock.page("initiative").get_child(0) as PlayInitiativePanel).prepare(preselect)
	return null


## The side panel folds out (a fight is prepared there).
func _show_dock() -> void:
	if _dock_fold.is_expanded():
		return
	_dock_auto_folded = false
	_dock_fold.expanded = true
	App.set_setting("play_dock_hidden", false)
	if outliner_open() and narrow_window():
		_outline_fold.expanded = false
		_outline_btn.set_pressed_no_signal(false)
	_apply_compact()


## package 4: the window "Start a fight". P8: one window at a time (an open one is brought to the front).
func _open_combat_window(preselect: PackedStringArray) -> ConfirmationDialog:
	if not Play.is_running() or Play.initiative.in_combat():
		return null
	if combat_start_open():
		_combat_dlg.grab_focus()
		return _combat_dlg
	var rows := CombatStart.candidates()
	if not preselect.is_empty():
		# scene editor P7: figures a trigger let appear are ticked (they may not be "in sight" of the party yet)
		var keep: Array = []
		for r: Dictionary in rows.get("more", []):
			if preselect.has(str(r.get("token_id", ""))):
				r["checked"] = true
				(rows["enemies"] as Array).append(r)
			else:
				keep.append(r)
		rows["more"] = keep
		for r: Dictionary in rows.get("enemies", []):
			if preselect.has(str(r.get("token_id", ""))):
				r["checked"] = true
	_combat_extra = PackedStringArray()
	_combat_dlg = CombatStartDialog.open_rows(self, rows, func() -> void:
		Play.flow.join_combat(_combat_extra)   # figures that appeared while the window was open
		_combat_extra = PackedStringArray()
		open({"tab": "initiative"}))
	return _combat_dlg


## Is a "Start a fight" window open?
func combat_start_open() -> bool:
	return _combat_dlg != null and is_instance_valid(_combat_dlg) and _combat_dlg.visible and not _combat_dlg.is_queued_for_deletion()


## scene editor P7: a trigger starts a fight ("Start combat" / a group that starts combat when it appears). P8: while a
## "Start a fight" window is open no second one opens — the new figures join the fight it starts.
func _on_combat_requested(_ids: PackedStringArray) -> void:
	if not _built or not Play.is_running() or not is_visible_in_tree():
		return   # the play view is not shown: the request waits (Play.flow.pending_combat, _on_visibility)
	var ids := Play.flow.take_combat_request()
	if Play.initiative.in_combat():
		return
	if combat_start_open():
		for id in ids:
			if not _combat_extra.has(id):
				_combat_extra.append(id)
		return
	open_combat_start(ids)


func open(args: Dictionary) -> void:
	Play.presentation.enable()
	if args.has("tray_item"):
		desk._context_from_campaigns()
		desk.cid = args.tray_campaign
		desk.sid = args.tray_session
		desk.show_home()
		desk.use_tray.call_deferred(args.tray_item, false, "", true)
		return
	if args.has("private_scene"):
		desk.open_scene.call_deferred(Campaigns.find_scene(args.private_scene))
		return
	if args.has("preview"):
		desk.preview(Campaigns.find_scene(str(args.preview)))
		return
	if args.is_empty() or args.has("overview"):
		desk.show_home()
		return
	if Play.is_running():
		desk.show_table()
	# {tab = "<TABS id>"} (e.g. the settings link to the TV tab) selects that dock tab
	var tab := str(args.get("tab", ""))
	for ti in TABS.size():
		if str(TABS[ti][0]) == tab:
			if _dock != null and _dock.is_page_hidden(tab):
				break                 # its module is switched off for this campaign
			App.set_setting("play_dock_tab", tab)
			if _dock != null:
				_dock.select(tab)
	if bool(args.get("world", false)):
		set_world(true)
	var id := str(args.get("scene_id", ""))
	if not str(args.get("stamp_id", "")).is_empty():
		desk.use_tray.call_deferred(args.stamp_id, false, id)
	if not id.is_empty() and id != str(Play.active_scene().get("id", "")):
		var sc: Dictionary = Campaigns.find_scene(id)
		if not sc.is_empty():
			Play.start_scene(sc)
			return
	_on_visibility()
	_sync()


func _enter_tree() -> void:
	if tools != null:
		_wire_play_callables(true)
		_wire_map_drop(true)


func _exit_tree() -> void:
	Play.set_view_visible(false)
	_wire_play_callables(false)
	_wire_map_drop(false)


## playgap-fix: Play's hooks into this view's tools (live reload waits for a drag; save targets) — bound methods of
## PlayTools, set while the view is in the tree and cleared when it leaves (only if they are still ours).
func _wire_play_callables(on: bool) -> void:
	if tools == null or not is_instance_valid(tools):
		return
	var busy := Callable(tools, "is_busy")
	var moves := Callable(self, "_picture_moves")
	var targets := Callable(tools, "save_targets")
	var align := Callable(self, "start_align")   # interact (wave 10)
	if on:
		Play.interaction_busy = busy
		Play.picture_moves = moves
		Play.save_target_source = targets
		Play.align_starter = align
		return
	if Play.interaction_busy == busy:
		Play.interaction_busy = Callable()
	if Play.picture_moves == moves:
		Play.picture_moves = Callable()
	if Play.save_target_source == targets:
		Play.save_target_source = Callable()
	if Play.align_starter == align:
		Play.align_starter = Callable()


## The player display asks this for every frame (Play.picture_moves): does something move on the live map right now that
## tells nobody? A running interaction (PlayTools.is_busy) does while a mouse button is held (a token, rotation, marker
## or item drag, a fog stroke: they step nodes or paint without a signal) and while a figure walks by itself. It does
## not while the tool only waits for the GM's next click: an open fog polygon is the GM's alone until it is closed, and
## that is told (Play.fog_edited). Rendering the players' picture in every frame for it cost each frame of the GM a
## whole picture (35 ms instead of 16.7 at 6880 x 2880).
func _picture_moves() -> bool:
	if tools == null or not is_instance_valid(tools) or not tools.is_busy():
		return false
	return Input.get_mouse_button_mask() != 0 or (tools.walk != null and tools.walk.is_walking())

# ================================================================ build

func _build() -> void:
	if _built:
		return
	_built = true
	# ---- running
	_dock = AppTabPages.new()
	_dock.fixed_width = true              # one width for every tab: the map never shifts sideways
	_dock.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var log_panel := SessionLogPanel.new()   # playint: follows the live session
	log_panel.setup({"list_height": 140})
	var panels: Array = [PlayInitiativePanel.new(), PlayScenePanel.new(), PlayHandoutsPanel.new(), PlaySoundPanel.new(), PlayTokensPanel.new(), PlayTvPanel.new(), PlayWeatherPanel.new(), log_panel, PlayGenPanel.new(), PlayWikiPanel.new(), Control.new()]
	for i in panels.size():
		var m := UI.margin(panels[i], 12)
		m.name = str(TABS[i][0])
		var title := I18n.t(str(TABS[i][2]))
		_dock.add_page(str(TABS[i][0]), title, str(TABS[i][1]), m, "%s – %s" % [title, tr(str(TABS[i][3]))])
	_dock.set_page_hidden("light", true)
	_dock.select(saved_dock_tab())
	_dock.page_changed.connect(_on_tab_changed)

	_map_host = Control.new()
	_map_host.clip_contents = true
	_map_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map_host.resized.connect(_on_map_resized)
	_map_host.resized.connect(_apply_compact)
	_map_host.resized.connect(_on_hint_room)
	_build_nomap()
	# package 2: one calm line in the design's colours; the full text is the tooltip; a tool hint can be closed for good
	_hint = UI.label("", "Small")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE      # clicks go through to the map (the full text is the tool's tooltip)
	_hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	_hint.clip_text = true
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cols := hint_colors()
	_hint.add_theme_color_override("font_color", cols[0])
	_hint_close = UI.icon_button("x", tr("Hide this hint for good"), _close_hint, 14)
	var hint_panel := PanelContainer.new()
	hint_panel.add_theme_stylebox_override("panel", AppTheme.sb(cols[1], 6, Color.TRANSPARENT, 0, 10, 4))
	hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_close.mouse_filter = Control.MOUSE_FILTER_STOP   # only × takes a click
	var hint_row := UI.hbox([_hint, _hint_close], 6)
	hint_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_panel.add_child(hint_row)
	hint_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hint_panel.offset_left = UI.s(10)
	hint_panel.offset_bottom = -UI.s(10)
	hint_panel.offset_top = -UI.s(10)
	hint_panel.z_index = 5
	_map_host.add_child(hint_panel)
	_hint.set_meta("panel", hint_panel)

	_strip = _build_strip()
	_bar = _build_option_bar()
	var center := UI.vbox([_bar, _line(false), _map_host], 0)
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the dock (with its separator line) folds in / out horizontally
	_dock_grip = DockResizer.new().setup(_dock, "play_dock_w", DOCK_W)
	var dock_box := UI.hbox([_dock_grip, _dock], 0)
	dock_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dock_fold = UI.collapsible(dock_box, not bool(App.get_setting("play_dock_hidden", false)), false)
	_dock_fold.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# layersplay (wave 9): the outliner pane between the tool strip and the map (part of the layout: it narrows the map
	# instead of covering it, so the TV frame stays visible)
	_outline = PlayOutlinerPanel.new()
	_outline.on_close = func() -> void: set_outliner_open(false)
	var outline_box := UI.hbox([_outline, _line(true)], 0)
	outline_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_outline_fold = UI.collapsible(outline_box, bool(App.get_setting("play_outliner_open", false)), false)
	_outline_fold.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := UI.hbox([_strip, _line(true), _outline_fold, center, _dock_fold], 0)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_main = UI.vbox([_build_top_bar(), _line(false), body], 0)
	ExtDocks.bus().changed.connect(_on_dock_changed)
	_fill_light()
	desk = PlayDesk.new()
	desk.setup(_main)
	add_child(UI.full_rect(desk))
	desk.table_visible.connect(_on_table_visible)

	tools = PlayTools.new()
	desk.tools = tools
	tools.name = "Tools"
	add_child(tools)
	tools.setup(Play.get_view(), Play.get_view())
	Play.tv_view_changed.connect(tools.redraw)   # the dashed frame of the players' view follows their camera (not only the status)
	_wire_map_drop(true)   # layersplay: library pictures dragged onto the map
	Play.items.selection_changed.connect(_update_hint)
	Library.import_finished.connect(_on_import_finished)
	# playgap (wave 8): a live reload of the map (editor saved it) waits while a drag / stroke runs; save links roll for
	# the tokens in the measuring template (else the selected token). playgap-fix: bound methods, wired / cleared with
	# the view (_wire_play_callables) — no lambdas kept beyond the view's life
	_wire_play_callables(true)
	Play.map_reloaded.connect(func() -> void:
		_menu.close()
		tools.redraw()
		_sync())
	tools.tool_changed.connect(_on_tool_changed)
	tools.walk.hint_changed.connect(_update_hint)
	App.setting_changed.connect(_on_steps_setting)
	_on_steps_setting(PlaySteps.SET_ON)
	tools.walk.asked.connect(_ask_stairs)
	tools.walk.passages.avoid = _hint.get_meta("panel") as Control
	Play.get_view().token_moved.connect(_on_ask_moved)
	Play.tokens_changed.connect(_on_ask_changed)
	tools.hint_changed.connect(func(_t: String) -> void: _update_hint())
	Play.map_picture_changed.connect(_sync_grid_note)   # fitplay-fix: an alignment of the picture hides the grid note
	tools.show_tv_rect = bool(App.get_setting("play_show_tv_rect", true))
	Play.get_view().view_changed.connect(func() -> void:
		if _space_down:
			_space_panned = true)
	_on_tool_changed(tools.tool)
	# action popover (in-window, next to the clicked item) + fog legend
	_menu = PlayActionMenu.new()
	_menu.name = "ActionMenu"
	_map_host.add_child(_menu)
	_menu.setup(Play.get_view())
	_menu.encounter_here = func(pos: Vector2) -> void: open_random_encounter(pos)
	_menu.paste_here = func(pos: Vector2) -> void: paste_here(pos)   # linking
	_menu.on_ui_action = _on_ui_action
	_menu.closed.connect(_ask_waiting)
	tools.item_menu_requested.connect(func(kind: String, id: String, map_pos: Vector2, screen: Vector2) -> void: _menu.open_item(kind, id, map_pos, screen))
	tools.map_menu_requested.connect(func(map_pos: Vector2, screen: Vector2) -> void: _menu.open_map(map_pos, screen))
	tools.map_pressed.connect(_menu.close)
	# levels (wave 7): a token put down on stairs offers "Go up / down" (its action menu); a level switch
	# or a token leaving the level closes the menu
	Play.get_view().token_on_stairs.connect(func(tid: String, _sid: String) -> void:
		if not tools.walk.is_walking(tid):       # a walking figure only passes over it; on arrival: _ask_stairs
			_offer_stairs.call_deferred(tid))
	Play.get_view().level_changed.connect(func(_l: String) -> void: _menu.close())
	Play.get_view().token_level_changed.connect(func(_t: String, _a: String, _b: String) -> void: _menu.close())
	_legend = PlayFogLegend.new()
	_legend.name = "FogLegend"
	add_child(_legend)
	_build_spawn_bar()
	_wire_fit()   # fitplay (wave 11): "Align map …"
	_build_gm_weather()
	_build_save_card()
	_build_quickbar()
	_turns = PlayTurnStrip.new().setup(_map_host)
	_turns.placed.connect(_place_top)
	_turns.next_pressed.connect(func() -> void:
		Play.initiative.next_turn()
		_focus_current())
	_turns.prev_pressed.connect(func() -> void:
		Play.initiative.prev_turn()
		_focus_current())
	_turns.figure_pressed.connect(func(id: String) -> void:
		var c := Play.initiative.find(id)
		if not c.is_empty():
			PlayInitiativePanel.focus_token(c, true))
	DiceStage.map_area = dice_area
	_flow_overlay = PlayFlowOverlay.new().setup(_map_host)
	# P8: the banner stack stands above the tool hint (bottom left) instead of covering it
	var hint_box := _hint.get_meta("panel") as Control
	_flow_overlay.avoid = hint_box
	hint_box.visibility_changed.connect(_flow_overlay.relayout)
	Play.flow.combat_requested.connect(_on_combat_requested)
	_world = PlayWorldMap.new()            # last: over everything that belongs to the battle map
	_world.z_index = 16
	_map_host.add_child(UI.full_rect(_world))
	# wiki stage 4: floating cards and the discovery questions – over the battle map and the world map
	_cards = WikiCardHost.new()
	_cards.name = "WikiCards"
	_cards.z_index = 17
	_map_host.add_child(UI.full_rect(_cards))
	_discovery = PlayDiscoveryBar.new()
	_discovery.name = "Discovery"
	_discovery.z_index = 17
	_discovery.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_discovery.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_discovery.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_discovery.offset_right = -UI.s(12)
	_discovery.offset_bottom = -UI.s(12)
	_map_host.add_child(_discovery)
	Play.saves_rolled.connect(show_save_result)
	Play.sky.changed.connect(_sync_sky)
	Play.sky.offer.connect(func(_o: Dictionary) -> void: _sync_weather_dot())
	Play.sky.changed.connect(_sync_weather_dot)
	Play.weather.slow_changed.connect(func(slow: bool) -> void:      # the tab offers the economy mode
		if slow and not Play.weather.economy():
			_dock.tabs.set_badge("weather", "", "dot")
		else:
			_dock.tabs.set_badge("weather"))


func _line(vertical: bool) -> ColorRect:
	var l := ColorRect.new()
	l.color = AppTheme.BORDER
	var w := maxf(1.0, UI.scale * 0.5)
	if vertical:
		l.custom_minimum_size.x = w
	else:
		l.custom_minimum_size.y = w
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _toggle_btn(text: String, icon: String, tip: String, fn: Callable) -> Button:
	var b := UI.button(text, icon, Callable(), "", tip)
	b.toggle_mode = true
	b.toggled.connect(fn)
	return b


func _build_top_bar() -> Control:
	_kind = UI.label("", "Small")
	_kind.clip_text = true
	_kind.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title = UI.label("", "H3")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # the GM's own name
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.custom_minimum_size.x = UI.s(120)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var titles := UI.vbox([_title, _kind], 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_stretch_ratio = 1.0
	_prev = UI.icon_button("chevron-left", tr("Previous scene of the session"), func() -> void: _switch(-1))
	_next = UI.icon_button("chevron-right", tr("Next scene of the session"), func() -> void: _switch(1))
	_scene_opt = OptionButton.new()
	_scene_opt.focus_mode = Control.FOCUS_NONE
	_scene_opt.clip_text = true
	_scene_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_scene_opt.fit_to_longest_item = false
	_scene_opt.custom_minimum_size.x = UI.s(150)
	_scene_opt.tooltip_text = tr("Switch to another scene of the session (the current scene's state is saved)")
	_scene_opt.item_selected.connect(_on_scene_selected)

	# the player display: ONE button that opens its window (PlayTvMenu) and tells the state (the icon's colour + a word);
	# what covers the players' picture also shows as a small icon beside it (a click ends it)
	_tv_open = UI.button(tr("Player display"), "cast", func() -> void: PlayTvMenu.open(_tv_open), "", tr("Player display: open / close, pause, black, freeze, codes for the phones, screen, view, rotation, calibration"))
	_tv_open.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tv_states = UI.hbox([], 2)
	var tv_split := UI.hbox([_tv_open], 1)
	var menu := UI.icon_button("ellipsis-vertical", tr("Scene: reset, end …"), _scene_menu)
	_menu_btn = menu
	# playint (wave 7): in-game date / time / weather of the campaign (click: calendar dialog) + dice tray
	_calendar = CalendarWidget.new()
	_calendar.open_requested.connect(open_calendar)
	_dice_btn = UI.icon_button("dices", tr("Dice tray (⌘⇧D): roll for the GM only or publicly – public rolls appear on the player display"), func() -> void: DiceTray.toggle())
	_world_btn = UI.icon_button("globe", "", func() -> void: set_world(not world_open()))
	_world_btn.theme_type_variation = "Tool"
	_world_btn.toggle_mode = true
	_dock_toggle = UI.icon_button("panel-right", tr("Show / hide the side panel"), func() -> void:
		_dock_auto_folded = false
		_dock_fold.expanded = not _dock_fold.is_expanded()
		App.set_setting("play_dock_hidden", not _dock_fold.is_expanded())
		if _dock_fold.is_expanded() and outliner_open() and narrow_window():   # layersplay: one side pane on small windows
			_outline_fold.expanded = false
			_outline_btn.set_pressed_no_signal(false)
		_apply_compact())
	_light_quick = UI.hbox([], 0)
	_light_quick.name = "RoomLight"
	var row := UI.hbox([
		UI.icon_rect("circle-play", 20, AppTheme.ACCENT), titles,
		_prev, _scene_opt, _next, _world_btn, _calendar, UI.sep(true),
		tv_split, _tv_states, UI.sep(true), _light_quick, _dice_btn, menu, _dock_toggle,
	], 6)
	for c in row.get_children():
		(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_row = row
	var p := UI.panel(UI.margin(row, 0, 12, 7), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	p.clip_contents = true
	_top_panel = p
	return p


func _build_option_bar() -> Control:
	_fog_on = _toggle_btn(tr("Fog"), "cloud-fog", tr("Turn fog of war on / off for the players"), func(on: bool) -> void: Play.set_fog_enabled(on))
	_fog_mode = UI.option([[tr("Manual"), "manual"], [tr("Vision"), "vision"], [I18n.t("Both##fog"), "both"]], "both", func(v: Variant) -> void: Play.set_fog_mode(str(v)))
	_fog_mode.fit_to_longest_item = false
	_fog_mode.clip_text = true
	_fog_mode.custom_minimum_size.x = UI.s(92)
	_fog_mode.tooltip_text = tr("Manual: only you reveal · Vision: tokens / the party marker reveal what they see · Both: vision plus manual reveal") + "\n" + tr("The players see three states: black = never seen, dimmed = explored, clear = in sight now.")
	_fog_help = UI.icon_button("circle-help", tr("What the players see: the three fog states"), func() -> void: _legend.open_below(_fog_help), 16)
	_los = _toggle_btn(tr("Line of sight"), "eye", tr("Walls block the party's vision (off: the party sees through walls)"), func(on: bool) -> void: Play.set_los(on))
	_reveal_all = UI.button(tr("Reveal all"), "sun", func() -> void:
		Play.fog_reveal_all()
		App.toast(tr("The whole map is revealed."), "success"), "", tr("Mark the whole map as explored"))
	_reset_fog = UI.button(tr("Reset fog"), "rotate-ccw", func() -> void:
		UI.confirm(self, tr("Reset fog?"), tr("Everything explored is hidden again. What the party currently sees stays visible."), func() -> void: Play.fog_reset(), tr("Reset")), "", tr("Hide everything explored again"))
	_dark = UI.slider(0.0, 1.0, 0.05, 0.0, func(v: float) -> void: Play.set_darkness(v))
	_dark.custom_minimum_size.x = UI.s(90)
	_dark.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_dark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dark.tooltip_text = tr("Scene darkness (0 = daylight, 1 = only light sources glow)")
	var presets: Array = [[tr("Light …"), ""]]
	for key: String in Play.ENV_PRESETS:
		presets.append([tr(str(Play.ENV_PRESETS[key][0])), key])
	_env = UI.option(presets, "", func(v: Variant) -> void:
		if not str(v).is_empty():
			Play.apply_env_preset(str(v))
		_env.select(0)
		_sync())
	_env.fit_to_longest_item = false
	_env.clip_text = true
	_env.custom_minimum_size.x = UI.s(96)
	_env.tooltip_text = tr("Day / dusk / night / darkness")
	# playint (wave 7): this level follows the campaign's time of day (and shows its weather on the TV)
	_daylight = _toggle_btn(tr("Time of day"), "sunrise", tr("Light follows the in-game time of the campaign calendar"), func(on: bool) -> void: Play.sky.set_daylight(on))
	_sky_label = UI.label("", "Small")
	_sky_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED

	# tool specific options
	_brush = UI.slider(0.25, 8.0, 0.25, 1.5, func(v: float) -> void:
		tools.set_brush_cells(v)
		_brush_label.text = tr("%s cells") % PlayCalibration.fmt(v, 2))
	_brush.custom_minimum_size.x = UI.s(90)
	_brush.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_brush.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_brush.tooltip_text = tr("Brush size (radius in cells)")
	_brush_label = UI.label("", "Small")
	_hide = _toggle_btn(I18n.t("Hide##fog"), "eye-off", tr("Hide instead of reveal with the fog tool (or hold Shift)"), func(on: bool) -> void:
		tools.fog_hide = on
		tools.redraw())
	_shape = UI.option(PlayPanel.localized(PlayTools.MEASURE_SHAPES), "line", func(v: Variant) -> void:
		tools.measure_shape = str(v)
		tools.redraw())
	_shape.tooltip_text = tr("Measuring template: line, circle (radius), cone, cube")
	_walls = _toggle_btn(tr("Walls block"), "brick-wall", tr("Tokens cannot be dragged through walls (otherwise you only get a warning)"), func(on: bool) -> void:
		Play.check_walls = on
		App.set_setting("play_check_walls", on))
	_walls.set_pressed_no_signal(Play.check_walls)
	_tv_rect = _toggle_btn(tr("TV frame"), "tv", tr("Show the players' view as a frame on the map (drag its edge to move the players' view)"), func(on: bool) -> void:
		tools.show_tv_rect = on
		App.set_setting("play_show_tv_rect", on)
		tools.redraw())
	_tv_rect.set_pressed_no_signal(bool(App.get_setting("play_show_tv_rect", true)))
	var fit := UI.icon_button("maximize", tr("Show the whole map"), func() -> void: Play.get_view().fit())
	var party := UI.icon_button("crosshair", tr("Center on the party"), func() -> void:
		var c: Vector2 = Play._party_center()
		if c != Vector2.INF:
			Play.get_view().center_on(c))
	_walk_form = UI.option(PlayPanel.localized(PlayWalk.FORMATIONS), str(App.get_setting(PlayWalk.SET_FORMATION, "spread")), func(v: Variant) -> void: tools.walk.set_formation(str(v)))
	_walk_form.tooltip_text = tr("How several figures walk: spread out around the target, keep their formation, one behind the other or two abreast")
	_walk_speed = UI.slider(PlayWalk.SPEED_MIN, PlayWalk.SPEED_MAX, 0.5, clampf(float(App.get_setting(PlayWalk.SET_SPEED, 5.0)), PlayWalk.SPEED_MIN, PlayWalk.SPEED_MAX), func(v: float) -> void:
		tools.walk.set_speed(v)
		_sync_walk_speed())
	_walk_speed.custom_minimum_size.x = UI.s(90)
	_walk_speed.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_walk_speed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_walk_form.fit_to_longest_item = false
	_walk_label = UI.label("", "Small")
	_sync_walk_speed()
	_walk_steps = UI.icon_button("volume-2", tr("Sound of the footsteps"), func() -> void: PlayStepsMenu.open(_walk_steps, tools.walk.steps))
	_walk_steps.name = "WalkSteps"
	_tool_opts = UI.hbox([_brush, _brush_label, _hide, _shape, _walls, _walk_form, _walk_speed, _walk_label, _walk_steps], 6)
	# left: groups wrap into a second row instead of hiding behind an invisible scroll (review
	# finding 1); right: TV frame / centre / fit stay pinned and always visible
	var groups: Array[Control] = [
		PlayLevels.build_bar(),   # levels (wave 7): level picker + follow the party (multi-level maps only)
		UI.hbox([_fog_on, _fog_mode, _fog_help, _los, _reveal_all, _reset_fog], 6),
		UI.hbox([UI.icon_rect("moon", 16, AppTheme.MUTED), _dark, _env, _daylight, _sky_label], 6),
		_tool_opts,
	]
	# playgap (wave 8, mapgap request): a picture map whose grid is only estimated says so (the TV scale uses it).
	# It is a group of the wrapping flow (not of the pinned right part): its text never widens the bar past the window.
	_grid_note = UI.button("", "triangle-alert", func() -> void: _explain_grid(), "", "")
	_grid_note.flat = true
	_grid_note.add_theme_color_override("font_color", AppTheme.WARNING)
	_grid_note.add_theme_color_override("icon_normal_color", AppTheme.WARNING)
	_grid_note.visible = false
	groups.append(_grid_note)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UI.s(14))
	flow.add_theme_constant_override("v_separation", UI.s(4))
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for g in groups:
		for c in g.get_children():
			if c is Control:
				(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flow.add_child(g)
	_bar_flow = flow
	var right := UI.hbox([_tv_rect, party, fit], 6)
	_bar_right = right
	right.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var row := UI.hbox([flow, right], 10)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	p.add_child(UI.margin(row, 0, 10, 5))
	return p


func _build_strip() -> Control:
	var group := ButtonGroup.new()
	var v := UI.vbox([], 3)                  # all tools fit the smallest window (MIN_H in app/main.gd)
	for id: String in PlayTools.ORDER:
		var def: Array = PlayTools.TOOLS[id]
		var b := UI.tool_button(str(def[1]), "%s (%s)\n%s" % [PlayTools.tool_label(id), def[2], PlayTools.tool_hint(id)], group)
		b.pressed.connect(func() -> void: tools.set_tool(id))
		_tool_buttons[id] = b
		v.add_child(b)
		if id in ["door", "room", "measure"]:
			v.add_child(UI.sep())
	# layersplay (wave 9): outliner pane toggle
	v.add_child(UI.sep())
	_outline_btn = UI.tool_button("layers", "%s (O)\n%s" % [tr("Outliner"), tr("Layers and everything on them: show / hide for the players, lock, attach, search")])
	_outline_btn.button_pressed = bool(App.get_setting("play_outliner_open", false))
	_outline_btn.toggled.connect(func(on: bool) -> void: set_outliner_open(on))
	v.add_child(_outline_btn)
	var keys := UI.icon_button("circle-help", "%s (?)" % tr("Keyboard shortcuts"), func() -> void: PlayShortcuts.open(self), 20)
	v.add_child(keys)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 6, 6))
	p.add_child(v)
	return p


func _build_nomap() -> void:
	_nomap_title = UI.h2("")
	_nomap_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_nomap_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_nomap_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_nomap_text = RichTextLabel.new()
	_nomap_text.bbcode_enabled = true
	_nomap_text.fit_content = true
	_nomap_text.scroll_active = false
	_nomap_text.selection_enabled = true
	_nomap_text.custom_minimum_size.x = UI.s(520)
	AppLinks.wire(_nomap_text, self)
	var sub := UI.muted(nomap_hint(), true)
	_nomap_sub = sub
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.custom_minimum_size.x = UI.s(520)
	var ic := UI.icon_rect("drama", 44, AppTheme.FAINT)
	_nomap_world = UI.button(tr("Open the world map (W)"), "globe", func() -> void: set_world(true))
	_nomap_world.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var col := UI.vbox([ic, _nomap_title, sub, _nomap_world, UI.sep(), _nomap_text], 12)
	col.custom_minimum_size.x = UI.s(520)
	var cc := CenterContainer.new()
	cc.add_child(col)
	var sc := UI.scroll(UI.margin(cc, 24))
	(sc.get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	(sc.get_child(0) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	_nomap = UI.full_rect(sc)
	_map_host.add_child(_nomap)

# ================================================================ sync

func _on_table_visible(_on: bool) -> void:
	_on_visibility()
	_sync_gm_weather()


func _on_visibility() -> void:
	var on := is_visible_in_tree() and _main.visible
	Play.set_view_visible(on and Play.has_map())
	if on and _built and Play.has_map():
		_claim()
		_apply_initial_view.call_deferred()
	if on and _built and not Play.flow.pending_combat.is_empty():
		_on_combat_requested.call_deferred(Play.flow.pending_combat)   # scene editor P7: a fight a trigger asked for meanwhile
	if not on and tools != null:
		tools.cancel()


func _claim() -> void:
	var v := Play.claim_view(_map_host)
	_map_host.move_child(v, 0)
	v.visible = true
	if not v.resized.is_connected(_on_view_settling):
		v.resized.connect(_on_view_settling)


func _on_map_resized() -> void:
	if not _view_sized and _map_host.size.x > 64.0 and Play.has_map() and is_visible_in_tree():
		_apply_initial_view.call_deferred()


func _apply_initial_view() -> void:
	if _view_sized or not Play.has_map() or _map_host.size.x <= 64.0:
		return
	_view_sized = true
	var v := Play.get_view()
	var restored := not Play._gm_view.is_empty()
	if not restored:
		v.fit(false)
	else:
		Play.apply_gm_view()
	# the side panel and the top bar settle right after the start: until then the view follows the map's final size
	_settle_until = Time.get_ticks_msec() + SETTLE_MS
	_settle_view = {} if not restored else {"center": v.get_center(), "zoom": v.get_zoom()}


## While the play view settles after a scene start, keep the start view: the whole map, or the saved view (never
## smaller than the whole map).
func _on_view_settling() -> void:
	if not _view_sized or Time.get_ticks_msec() > _settle_until or not Play.has_map():
		return
	var v := Play.get_view()
	if v == null or v.size.x <= 64.0:
		return
	if _settle_view.is_empty():
		v.fit(false)
	else:
		v.set_view(_settle_view["center"], maxf(float(_settle_view["zoom"]), v.fit_zoom()))


func _on_scene_changed() -> void:
	_view_sized = false
	var running := Play.is_running()
	if not running:
		desk.show_home()
		Play.claim_view(null)
		Play.set_view_visible(false)
		_sync_gm_weather()   # playgap: no weather over the start page
		return
	desk.show_table()
	var has_map := Play.has_map()
	_nomap.visible = not has_map
	# a journey without a map of its own takes place on the world map; every other scene begins on its own map
	var cid := str(Play.active_scene().get("campaign_id", ""))
	_nomap_world.visible = PlayWorldMap.available(cid) and not Atlas.maps(cid).is_empty()
	if not has_map and _nomap_world.visible and str(Play.active_scene().get("kind", "")) == "travel":
		_world.open(cid)
	else:
		_world.close()
	_apply_world()
	if has_map:
		if is_visible_in_tree():
			_claim()
			_apply_initial_view.call_deferred()
		Play.get_view().visible = true
	else:
		Play.claim_view(null)
		var sc := Play.active_scene()
		_nomap_title.text = str(sc.get("title", tr("Scene")))
		var md := str(sc.get("description", ""))
		_nomap_text.text = TermLinker.markdown_bb(md, {"place": "scenes"}) if not md.is_empty() else "[color=#9aa1b0][i]%s[/i][/color]" % tr("No description yet.")
	Play.set_view_visible(is_visible_in_tree() and has_map)
	_sync()


## The world map instead of the battle map (globe, W).
func set_world(on: bool) -> void:
	var cid := str(Play.active_scene().get("campaign_id", ""))
	if not _built or not Play.is_running() or on == world_open():
		return
	if on:
		_menu.close()
		tools.cancel()
		_world.open(cid)
	else:
		_world.close()
	_apply_world()


func world_open() -> bool:
	return _world != null and _world.visible


func world_map() -> PlayWorldMap:
	return _world


## Tools of the battle map make no sense over the world map.
func _apply_world() -> void:
	var battle := Play.has_map() and not world_open()
	_strip.visible = battle
	_bar.visible = battle
	if _quickbar != null:
		_quickbar.visible = battle
	_outline_fold.set_expanded(battle and bool(App.get_setting("play_outliner_open", false)), false)   # layersplay
	(_hint.get_meta("panel") as Control).visible = battle and not _hint_off
	_sync_world()


func _sync_world() -> void:
	if not _built:
		return
	var tv := PlayWorldMap.on_tv()
	_world_btn.visible = PlayWorldMap.available(str(Play.active_scene().get("campaign_id", "")))
	_world_btn.set_pressed_no_signal(world_open())
	_world_btn.icon = UI.icon("globe", 18, AppTheme.ACCENT if tv else Color.WHITE)
	_world_btn.tooltip_text = "%s\n%s" % [tr("Back to the battle map (W)") if world_open() else tr("World map: travel, places, veil (W)"),
		tr("The players see the world map – ⇧W shows them the battle map again.") if tv else tr("⇧W shows it to the players.")]


func _sync() -> void:
	if not _built or not Play.is_running():
		return
	var sc := Play.active_scene()
	_title.text = str(sc.get("title", tr("Scene")))
	_title.tooltip_text = _title.text
	var camp := str(Play.active_campaign().get("name", ""))
	var session: Dictionary = Campaigns.get_session(str(sc.get("campaign_id", "")), str(sc.get("session_id", "")))
	var bits := PackedStringArray()
	if not camp.is_empty():
		bits.append(camp)
	if not session.is_empty():
		var st := str(session.get("title", ""))
		bits.append(st if not st.is_empty() else tr("Session %d") % Store.i(session.get("number", 1), 1))
	# a scene of kind "other" is simply labelled "Scene" here
	var kind := str(sc.get("kind", ""))
	bits.append(tr("Scene") if kind == "other" else PlayPanel.scene_kind_label(kind))
	_kind.text = " · ".join(bits)
	# scene switcher
	var list := Play.session_scenes()
	var current := -1
	_scene_opt.clear()
	var ids: Array = []
	for i in list.size():
		_scene_opt.add_item("%d. %s" % [i + 1, str(list[i].get("title", tr("Scene")))])
		ids.append(str(list[i]["id"]))
		if list[i]["id"] == sc.get("id", ""):
			current = i
			_scene_opt.select(i)
	_scene_opt.set_meta("ids", ids)
	_scene_opt.disabled = list.size() < 2
	_prev.disabled = current <= 0
	_next.disabled = current < 0 or current + 1 >= list.size()
	var neighbours := PackedStringArray()
	if not _next.disabled:
		neighbours.append(str(list[current + 1].get("map_id", "")))
	if not _prev.disabled:
		neighbours.append(str(list[current - 1].get("map_id", "")))
	Library.prepare_maps(neighbours)
	# fog / light
	if Play.has_map():
		var fog: Dictionary = Play.active_map().get("fog", {})
		_fog_on.set_pressed_no_signal(bool(fog.get("enabled", true)))
		UI.option_select(_fog_mode, str(fog.get("mode", "both")))
		_fog_mode.disabled = not bool(fog.get("enabled", true))
		_los.set_pressed_no_signal(Play.los)
		_dark.set_value_no_signal(Play.darkness())
	_sync_grid_note()
	_sync_quickbar()
	_calendar.set_campaign(str(sc.get("campaign_id", "")))
	_apply_modules(str(sc.get("campaign_id", "")))
	_sync_sky()
	_sync_tv()
	_sync_world()
	_update_hint()


## The top bar and the option bar never clip (review finding 1): texts of the top bar buttons drop
## step by step (tooltips keep the names) until the row fits the actual width — in every language;
## the option bar wraps and its text buttons become icons on narrow windows.
var compact_runs := 0   # tests: layout passes must settle (no resize feedback loop)


func _apply_compact() -> void:
	if not _built or _top_row == null:
		return
	compact_runs += 1
	var avail := size.x - UI.s(24)
	var open := Play.is_player_window_open()
	# levels: 0 all texts · 1 calendar without date · 2 "+10 min" / "+1 h" into the calendar menu · 3–4 narrower
	# scene picker · 5 (last) no text on the player display button
	_tv_open.text = "%s · %s" % [tr("Player display"), str(PlayTvMenu.state().get("text", ""))]
	_scene_opt.custom_minimum_size.x = UI.s(150)
	_calendar.compact = false
	_calendar.quick = true
	_calendar_fit()
	var level := 0
	while _top_row.get_combined_minimum_size().x > avail and level < 5:
		level += 1
		match level:
			1:
				_calendar.compact = true
				_calendar_fit()
			2: _calendar.quick = false
			3: _scene_opt.custom_minimum_size.x = UI.s(100)
			4: _scene_opt.custom_minimum_size.x = UI.s(84)
			5: _tv_open.text = ""
	if _nomap_sub != null:
		_nomap_sub.text = nomap_hint()
	# layersplay: on a narrow window the outliner pane and the dock share the room — only one of them stays open
	if outliner_open() and _dock_fold.is_expanded() and narrow_window():
		_outline_fold.set_expanded(false, false)
		_outline_btn.set_pressed_no_signal(false)
	# option bar: text buttons become icons when the groups would not fit in one row next to the
	# pinned right group (otherwise the flow wraps into a second row — never clipped)
	var texts := {_los: tr("Line of sight"), _reveal_all: tr("Reveal all"), _reset_fog: tr("Reset fog"), _tv_rect: tr("TV frame"), _walls: tr("Walls block"), _hide: I18n.t("Hide##fog"), _daylight: tr("Time of day")}
	for b: Button in texts:
		b.text = texts[b]
	# walk tool: in a small window its options stay in the row of the light (the slider's value is in its tooltip too)
	var tight := narrow_window()
	_walk_label.visible = _walk_speed.visible and not tight
	_walk_speed.custom_minimum_size.x = UI.s(50 if tight else 90)
	_walk_form.clip_text = tight
	_walk_form.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if tight else TextServer.OVERRUN_NO_TRIMMING
	_walk_form.custom_minimum_size.x = UI.s(114) if tight else 0.0
	var host_w := _map_host.size.x if _map_host != null and _map_host.size.x > 0.0 else size.x - UI.s(_dock_grip.current_width() + 60)
	var need := _bar_right.get_combined_minimum_size().x + UI.s(40)
	for g in _bar_flow.get_children():
		if (g as Control).visible:
			need += (g as Control).get_combined_minimum_size().x + UI.s(14)
	if need > host_w:
		for b: Button in texts:
			b.text = ""


# the button shows whether steps are heard; they are also set in "Grounds & footsteps"
func _on_steps_setting(key: String) -> void:
	if key.begins_with("play_steps_") and is_instance_valid(_walk_steps) and tools != null:
		_walk_steps.icon = UI.icon(PlayStepsMenu.icon_name(tools.walk.steps), 18)


func _sync_walk_speed() -> void:
	_walk_label.text = tr("%s cells/s") % PlayCalibration.fmt(_walk_speed.value, 1)
	_walk_speed.tooltip_text = tr("How fast the figures move over the map (only the look, not the rules)") + "\n" + _walk_label.text


## Several changes of the player display in one frame (opening it tells more than once): the bar follows once.
func _queue_sync_tv() -> void:
	if _tv_sync_queued:
		return
	_tv_sync_queued = true
	(func() -> void:
		_tv_sync_queued = false
		_sync_tv()).call_deferred()


func _sync_tv() -> void:
	if not _built:
		return
	var state_col: Color = PlayTvMenu.state().get("color", AppTheme.MUTED)
	for c: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		_tv_open.add_theme_color_override(c, state_col)
	UI.clear(_tv_states)
	for st: Array in [["ready", "hourglass", tr("Pause screen is on – click to start"), func() -> void: Play.set_ready_screen(false)],
			["blackout", "eclipse", tr("The player display is black – click to show the picture (B)"), func() -> void: Play.set_blackout(false, str(Play.tv["blackout_text"]))],
			["freeze", "snowflake", tr("The players' picture is frozen – click to go live (F)"), func() -> void: Play.set_freeze(false)],
			["qr", "scan", tr("The players see the codes for their phones – click to hide them"), func() -> void: Play.set_qr_screen(false)]]:
		if Play.tv_qr if st[0] == "qr" else bool(Play.tv[st[0]]):
			var b := UI.icon_button(str(st[1]), str(st[2]), st[3], 16)
			b.modulate = Color(1.0, 0.75, 0.45) if st[0] != "freeze" else Color(0.6, 0.85, 1.0)
			_tv_states.add_child(b)
	_apply_compact()


func _on_tool_changed(id: String) -> void:
	if Play.view != null and Play.view.pan_mode:
		Play.view.set_pan_mode(false)   # choosing a tool ends the quick bar's pan mode
	_sync_quickbar()
	for key: String in _tool_buttons:
		(_tool_buttons[key] as Button).set_pressed_no_signal(key == id)
	var fog_tool := id in ["fog_brush", "fog_rect", "fog_poly"]
	_brush.visible = id == "fog_brush"
	_brush_label.visible = id == "fog_brush"
	_brush.set_value_no_signal(tools.brush_cells)
	_brush_label.text = tr("%s cells") % PlayCalibration.fmt(tools.brush_cells, 2)
	_hide.visible = fog_tool
	_shape.visible = id == "measure"
	_walls.visible = id == "select"
	for c: Control in [_walk_form, _walk_speed, _walk_label, _walk_steps]:
		c.visible = id == "walk"
	_apply_compact()
	_update_hint()


func _update_hint() -> void:
	if tools == null or _hint == null:
		return
	var text := PlayTools.tool_hint(tools.tool)
	var hp := _hint.get_meta("panel") as Control
	if hp != null:
		hp.modulate.a = 1.0
	_set_hint_off(false)
	_hint_close.visible = false         # state hints (placing, aligning, a selection) stay while the state lasts
	if tools.is_placing():
		_hint.text = tools.placement_hint()
		_fit_hint()
		return
	if tools.fit_running():
		# fitplay (wave 11): the step hint is in the bar — here only a short note that the TV is frozen meanwhile (M7);
		# without a player display the panel steps aside (the loupe may need the space)
		_hint.text = tr("The player display stays frozen until you finish aligning.")
		if hp != null and not Play.is_player_window_open():
			hp.modulate.a = 0.0
		_fit_hint()
		return
	if tools.tool == "walk" and not tools.walk.hint().is_empty():
		_hint.text = tools.walk.hint()
		if not _hint_fits(_hint.text):
			_hint.text = tools.walk.hint(true)
		_fit_hint()
		return
	if tools.tool == "select" and Play.selection_size() >= 2 and not Play.selected_tokens.is_empty():
		# wave 12 (multiselect, N8): several tokens / a mixed selection
		var nt := Play.selected_tokens.size()
		var np := Play.items.selected.size()
		var what := (tr("%d tokens") % nt if nt != 1 else tr("1 token")) + ((" + " + (tr("%d pictures") % np if np != 1 else tr("1 picture"))) if np > 0 else "")
		_hint.text = tr("%s selected  —  Drag: move all · click: group menu · ⇧click: add / remove · Arrow keys: 1 cell · H: hide / show · ⌫: remove · ⌘D: duplicate · Esc: deselect") % what
		_fit_hint()
		return
	if tools.tool == "select" and Play.items.selected.size() >= 1:   # layersplay: scene items
		var names := PackedStringArray()
		for rid in Play.items.selected:
			names.append(PlayItems.title(Play.items.find(rid)))
		text = tr("%s  —  Drag: move · round handle: rotate · corner handles: resize (past the middle: mirror) · ⇧click: add · Arrow keys: 1 cell · H: hide / show · ⌫: delete · ⌘Z: undo") % ", ".join(names)
		if Array(Play.items.selected).all(func(rid: String) -> bool: return Play.items.is_item_locked("runtime", rid)):
			text = tr("%s  —  locked: it does not move · unlock it in its menu or in the outliner · H: hide / show · ⌫: delete") % ", ".join(names)
		_hint.text = text
		_fit_hint()
		return
	if tools.tool == "select" and not Play.selected_token.is_empty():
		var t := Play.find_token(Play.selected_token)
		if not t.is_empty():
			var bits := PackedStringArray([str(t.get("name", "Token"))])
			if Store.i(t.get("hp_max", 0)) > 0:
				bits.append(tr("HP %d/%d") % [Store.i(t.get("hp", 0)), Store.i(t.get("hp_max", 0))])
			if bool(t.get("hidden", false)):
				bits.append(tr("hidden"))
			text = tr("%s  —  Click: actions · Arrow keys: move 1 cell · corner handles: size · Shift+wheel: rotate · H: hide / show · Esc: deselect") % " · ".join(bits)
			_hint.text = text
			_fit_hint()
			return
	# the plain hint of the tool: can be closed for good
	_hint_close.visible = true
	_set_hint_off(hint_dismissed(tools.tool))
	_hint.text = text
	_fit_hint()


## Colours of the hint line: [text, ground] from the design (readable on the map).
static func hint_colors() -> Array:
	var ground := Color(AppTheme.SURFACE, 0.94)
	return [AppTheme.readable_on(AppTheme.SURFACE), ground]


func hint_dismissed(tool_id: String) -> bool:
	return (App.get_setting("play_hints_off", []) as Array).has(tool_id)


func _close_hint() -> void:
	if tools == null:
		return
	var off: Array = (App.get_setting("play_hints_off", []) as Array).duplicate()
	if not off.has(tools.tool):
		off.append(tools.tool)
		App.set_setting("play_hints_off", off)
	_set_hint_off(true)


func _set_hint_off(on: bool) -> void:
	_hint_off = on
	var hp := _hint.get_meta("panel") as Control
	if hp != null:
		hp.visible = not on and Play.has_map() and not world_open()


# another width of the map: some hints have a short form
func _on_hint_room() -> void:
	if tools != null and tools.tool == "walk":
		_update_hint()
	else:
		_fit_hint()


func _hint_width(text: String) -> float:
	var font := _hint.get_theme_font("font")
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _hint.get_theme_font_size("font_size")).x + 2.0 if font != null else 0.0


func _hint_room() -> float:
	return maxf(UI.s(120), _map_host.size.x - UI.s(40)) - UI.s(30) if _map_host != null and _map_host.size.x > 0.0 else INF


func _hint_fits(text: String) -> bool:
	return _hint_width(text) <= _hint_room()


## The hint wraps inside the map area instead of running out of it (narrow windows, German).
func _fit_hint() -> void:
	if _hint == null or _map_host == null:
		return
	_hint.custom_minimum_size.x = minf(_hint_width(_hint.text), _hint_room())
	_hint.tooltip_text = _hint.text
	var panel := _hint.get_meta("panel") as Control
	if panel != null:
		_place_hint_panel.call_deferred(panel)


func _place_hint_panel(panel: Control) -> void:
	# anchored bottom-left, grows upwards with the wrapped text
	var m := panel.get_combined_minimum_size()
	# scene editor P7: a hint that would reach under the quick bar stands above it
	var lift := 0.0
	if _quickbar != null and _quickbar.visible and _map_host != null:
		var qb_left := (_map_host.size.x - _quickbar.get_combined_minimum_size().x) * 0.5
		if UI.s(10) + m.x > qb_left - UI.s(6):
			lift = Store.f(_map_host.get_meta(LibActionBanner.RESERVE_META, 0.0))
	panel.offset_left = UI.s(10)
	panel.offset_right = UI.s(10) + m.x
	panel.offset_bottom = -UI.s(10) - lift
	panel.offset_top = -UI.s(10) - lift - m.y
	if _flow_overlay != null:
		_flow_overlay.relayout()   # P8: the banner stack stays above the hint


## The part of the map without the turn strip, the quick bar and the hint (window coordinates): dice of an extension roll
## here (DiceStage). Empty when the battle map is not to be seen.
func dice_area() -> Rect2:
	if not is_inside_tree() or not is_visible_in_tree() or not _built or not Play.has_map() or world_open():
		return Rect2()
	var r := _map_host.get_global_rect()
	var top := _turns.reserved()
	var bottom := Store.f(_map_host.get_meta(LibActionBanner.RESERVE_META, 0.0))
	var hint := _hint.get_meta("panel") as Control
	if hint != null and hint.visible:
		bottom = maxf(bottom, r.size.y - hint.position.y)
	r.position.y += top
	r.size.y -= top + bottom
	return r


## What stands at the top of the map keeps below the turn strip.
func _place_top() -> void:
	var top := UI.s(10) + _turns.reserved()
	for p: Control in [_spawn_bar, _save_card]:
		var h := p.offset_bottom - p.offset_top
		p.offset_top = top
		p.offset_bottom = top + h
	_nomap.offset_top = _turns.reserved()


## The strip with round and turns over the map (tests / drivers).
func turn_strip() -> PlayTurnStrip:
	return _turns


func _on_initiative_changed() -> void:
	# follow the current turn: select its token so the GM sees who is up
	_update_hint()


## Dock tabs and the calendar of modules the campaign switched off (CampaignSettings) are hidden.
const MODULE_TABS := {"initiative": "combat", "handouts": "handouts", "sound": "audio", "log": "log", "gen": "generators"}

func _apply_modules(cid: String) -> void:
	var cal_on := CampaignSettings.module_on(cid, "calendar")
	if _calendar.visible != cal_on:
		_calendar.visible = cal_on
		_apply_compact()
	for i in TABS.size():
		var key := str(TABS[i][0])
		if MODULE_TABS.has(key):
			# a hidden current tab gives way to the first visible one
			_dock.set_page_hidden(key, not CampaignSettings.module_on(cid, str(MODULE_TABS[key])))


## The saved side panel tab (a key; an old saved index is read as the tab at that place).
func saved_dock_tab() -> String:
	var v: Variant = App.get_setting("play_dock_tab", "")
	var key := str(v)
	if v is int or v is float or key.is_valid_int():
		var old := TABS.filter(func(t: Array) -> bool: return t[0] != "weather")     # younger than the saved indices
		key = str(old[clampi(int(v), 0, old.size() - 1)][0])
		App.set_setting("play_dock_tab", key)
	for t: Array in TABS:
		if str(t[0]) == key:
			return key
	return str(TABS[0][0])


func _on_dock_changed(dock: String) -> void:
	if dock == "room.light":
		_fill_light()


## The tab and the top bar button of the lights in the room, while an extension offers them.
func _fill_light() -> void:
	var o := ExtDocks.at("room.light")
	UI.clear(_light_quick)
	_light_quick.visible = o != null
	var m := UI.margin(o.call("panel") as Control if o != null else Control.new(), 12)
	m.name = "light"
	_dock.replace_page("light", m)
	_dock.set_page_hidden("light", o == null)
	if o != null:
		_light_quick.add_child(o.call("quick") as Control)
		if saved_dock_tab() == "light":
			_dock.select("light")


func _on_tab_changed(key: String) -> void:
	App.set_setting("play_dock_tab", key)


func _on_scene_selected(i: int) -> void:
	var ids: Array = _scene_opt.get_meta("ids", [])
	if i < 0 or i >= ids.size() or ids[i] == str(Play.active_scene().get("id", "")):
		return
	var sc: Dictionary = Campaigns.find_scene(str(ids[i]))
	if not sc.is_empty():
		desk.open_scene(sc)


func _switch(delta: int) -> void:
	var sc := Play.neighbour_scene(delta)
	if not sc.is_empty():
		desk.open_scene(sc)


func _scene_menu() -> void:
	var sc := Play.active_scene()
	UI.context_menu(self, _overflow_items() + [
		[tr("Open scene in campaign"), "scroll", func() -> void: App.navigate("campaigns", {"campaign_id": sc.get("campaign_id", ""), "session_id": sc.get("session_id", ""), "scene_id": sc.get("id", "")})],
		# scene editor (package P3): play keeps running; the TV holds its picture while the scene is edited
		[tr("Edit scene"), "film", func() -> void: edit_scene()],
		[tr("Open map in editor"), "map", func() -> void:
			if str(sc.get("map_id", "")).is_empty():
				App.toast(tr("This scene has no map."), "info")
			else:
				App.navigate("map_editor", {"map_id": sc["map_id"]})],
		[tr("Save now"), "save", func() -> void:
			Play.save_now()
			App.toast(tr("Scene state saved."), "success")],
		null,
		[tr("Random encounter …"), "dices", func() -> void: open_random_encounter()],
		[tr("Hide trace images") if Play.show_traces() else tr("Show trace images"), "image", func() -> void:
			Play.set_show_traces(not Play.show_traces())
			if not Play.has_traces():
				App.toast(tr("This map has no trace images."), "info")],
		null,
		# scene (wave 12, N4): play changes become part of the scene (its overlay) — Reset / duplicates keep them
		[tr("Keep in this scene …"), "bookmark", func() -> void: PlaySceneKeep.confirm(self)],
		[tr("Reset scene …"), "rotate-ccw", func() -> void:
			UI.confirm(self, tr("Reset scene?"), tr("Token positions, doors, lights, initiative and the explored fog of this scene will be lost. The map is reloaded from the library."), func() -> void: Play.reset_scene(), tr("Reset"))],
		[tr("End scene"), "circle-stop", func() -> void:
			Play.stop()
			App.toast(tr("Scene ended – its state is saved. The session log pauses until you play on."), "info")],
		[tr("End session …"), "flag", func() -> void: confirm_end_session()],
	])


## "Edit scene" (scene menu): the running scene in the scene editor — play keeps running, the TV holds its picture while
## the editor shows the scene (SceneEditorView: Play.set_tv_hold("scene_edit")); its saves reload the scene live.
func edit_scene() -> void:
	var sc := Play.active_scene()
	if str(sc.get("map_id", "")).is_empty():
		App.toast(tr("This scene has no map."), "info")
		return
	Play.save_now()
	App.navigate("scene_editor", {"scene_id": str(sc.get("id", ""))})


## playgap (wave 8): "End session …" — Play stops, the session log writes "Session ended", the session can be
## marked completed, and the summary for next time opens. "End scene" only pauses the log (same game night).
func confirm_end_session() -> AcceptDialog:
	if not Play.is_running():
		return null
	var box := end_session_content()
	return UI.dialog(self, tr("End session?"), box, func() -> void:
		var mark: CheckBox = box.get_meta("mark")
		var summary: CheckBox = box.get_meta("summary")
		end_session(mark.button_pressed, summary.button_pressed), tr("End session"), 480)


## Content of the "End session?" dialog (public: screenshots show it inside the view).
func end_session_content() -> Control:
	var sc := Play.active_scene()
	var session: Dictionary = Campaigns.get_session(str(sc.get("campaign_id", "")), str(sc.get("session_id", "")))
	var text := UI.muted(tr("Play stops, the scene state is saved and the session log writes “Session ended”. “End scene” only pauses the log until you play on (same game night)."), true)
	var mark := UI.check(tr("Also mark the session as completed"), str(session.get("status", "")) != "done")
	mark.visible = not session.is_empty() and str(session.get("status", "")) != "done"
	var summary := UI.check(tr("Open the summary for next time"), true)
	var box := UI.vbox([text, mark, summary], 10)
	box.custom_minimum_size.x = UI.s(440)
	box.set_meta("mark", mark)
	box.set_meta("summary", summary)
	return box


## End the running session (see confirm_end_session). Returns true if the log / session was ended.
func end_session(mark_completed: bool = true, open_summary: bool = true) -> bool:
	var sc := Play.active_scene()
	var cid := str(sc.get("campaign_id", ""))
	var sid := str(sc.get("session_id", ""))
	var ended := Play.end_session(mark_completed)
	App.toast(tr("Session ended – the summary waits for you.") if ended and open_summary else (tr("Session ended.") if ended else tr("Scene ended – its state is saved. The session log pauses until you play on.")), "success" if ended else "info")
	if ended and open_summary and not sid.is_empty() and not Campaigns.get_session(cid, sid).is_empty() and is_inside_tree():
		var ed := SessionSummaryEditor.new()
		ed.setup(cid, sid, 380)
		ed.custom_minimum_size = UI.sv(680, 460)
		UI.dialog(self, tr("Summary – %s") % CampaignOps.session_label(Campaigns.get_session(cid, sid)), ed, Callable(), tr("Close"), 720, 560)
	return ended


# ================================================================ keyboard

func _typing() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	return f is LineEdit or f is TextEdit


## ⌘K: wiki pages of the running world and compendium entries of the campaign's rule system, opened as cards.
func open_wiki_search() -> PlayWikiQuick:
	return PlayWikiQuick.open_for(self)


## The layer of the floating wiki cards (tests, other panels).
func wiki_cards() -> WikiCardHost:
	return _cards


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var e := event as InputEventKey
	if not _main.visible or not Play.is_running():
		if e != null and e.pressed and not e.echo and e.keycode == KEY_B and not _typing() and not e.get_modifiers_mask():
			Play.set_blackout(not bool(Play.tv.blackout), str(Play.tv.blackout_text))
			accept_event()
		return
	if e == null or e.echo and not e.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		return
	if e.pressed and UI.is_cmd_key(e, KEY_K, false, false, false):   # wiki merge: ⌘K searches everything; entries open as cards
		WikiQuick.toggle(self, self)
		accept_event()
		return
	if e.keycode == KEY_W and e.pressed and not e.echo and not _typing() and not e.meta_pressed and not e.ctrl_pressed and not e.alt_pressed \
			and PlayWorldMap.available(str(Play.active_scene().get("campaign_id", ""))):
		if e.shift_pressed:
			_world.toggle_tv(str(Play.active_scene()["campaign_id"]))
		else:
			set_world(not world_open())
		accept_event()
		return
	if world_open() and not (e.keycode in [KEY_B, KEY_F] and not e.meta_pressed and not e.ctrl_pressed):
		# over the world map the keys of the battle map rest (B and F are for the player display)
		if e.keycode == KEY_ESCAPE and e.pressed and not _typing():
			set_world(false)
			accept_event()
		return
	if not _typing() and e.pressed and _item_shortcut(e):   # layersplay: ⌘Z / ⌘⇧Z / ⌘D for scene items
		accept_event()
		return
	if _typing() or e.meta_pressed or e.ctrl_pressed or e.alt_pressed:
		return
	if e.pressed and e.unicode == 63:          # "?": every shortcut of Play
		PlayShortcuts.open(self)
		accept_event()
		return
	if e.keycode == KEY_SPACE:
		# Space + drag pans the map → the turn only advances on a clean tap
		if e.pressed and not e.echo:
			_space_down = true
			_space_panned = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		elif not e.pressed and _space_down:
			_space_down = false
			if not _space_panned and not Play.initiative.is_empty():
				Play.initiative.next_turn()
				_focus_current()
		accept_event()
		return
	if not e.pressed:
		return
	match e.keycode:
		KEY_I:
			if not e.shift_pressed:
				open_combat_start()      # package 4: "Start a fight"
		KEY_B:
			Play.set_blackout(not bool(Play.tv["blackout"]), str(Play.tv["blackout_text"]))
		KEY_F:
			if not Play.is_player_window_open():
				App.toast(tr("The player display is not open."), "info")
			else:
				Play.set_freeze(not bool(Play.tv["freeze"]))
		KEY_O:
			set_outliner_open(not outliner_open())   # layersplay
		KEY_G:
			# fitplay (wave 11, M10): ⇧G = "Show grid" for this scene (undoable; the map file and any alignment stay);
			# G alone stays the fog polygon tool
			if not e.shift_pressed:
				_tool_key(e)
				return
			if Play.has_map():
				Play.items.toggle_grid()
				_sync_quickbar()
				App.toast(tr("Grid shown – this scene only (⌘Z undoes).") if Play.items.grid_shown() else tr("Grid hidden – this scene only (⌘Z undoes)."), "info")
		KEY_1:
			# scene editor P7: ⇧1 = "Fit the whole map" (the quick bar's button)
			if not e.shift_pressed:
				return
			if Play.has_map():
				Play.get_view().fit()
		KEY_H:
			if Play.selection_size() >= 2 and not Play.selected_tokens.is_empty():
				# wave 12 (multiselect): the whole selection hides (or, all hidden, shows) — one undo step
				Play.items.set_entries_hidden(Play.selection_entries(), not PlayActionMenu.all_hidden(Play.selection_entries()))
				_update_hint()
			elif not Play.items.selected.is_empty():   # layersplay: scene items hidden from / shown to the players
				var all_gm := true
				for rid in Play.items.selected:
					all_gm = all_gm and bool(Play.items.find(rid).get("gm_only", false))
				for rid in Play.items.selected.duplicate():
					Play.items.set_gm(rid, not all_gm)
				_update_hint()
			elif not Play.selected_token.is_empty():
				var t := Play.find_token(Play.selected_token)
				Play.set_token_hidden(Play.selected_token, not bool(t.get("hidden", false)))
				_update_hint()
		KEY_ESCAPE:
			if Play.view != null and Play.view.pan_mode:
				set_pan_mode(false)
			elif tools.tool == "walk" and not tools.is_placing() and tools.walk.stop():
				pass
			elif tools.cancel() or tools.walk.stop():   # another tool: what is being drawn there comes first
				pass
			else:
				if Play.selection_size() > 0:   # wave 12 (multiselect): Esc clears the whole selection at once
					Play.clear_selection()
				elif tools.tool != "select":
					tools.set_tool("select")
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN:
			if (Play.selected_token.is_empty() and Play.items.selected.is_empty()) or not Play.has_map():
				return
			var d := Vector2i.ZERO
			match e.keycode:
				KEY_LEFT: d.x = -1
				KEY_RIGHT: d.x = 1
				KEY_UP: d.y = -1
				KEY_DOWN: d.y = 1
			# interact (D17): exactly one cell (hex grids: the neighbouring hex, iso: a neighbouring diamond — wave 11); locked items / layers stay with a toast;
			# several selected pictures = one undo step
			Play.items.nudge(d)
			tools.redraw()
		KEY_DELETE, KEY_BACKSPACE:
			if Play.selection_size() >= 2 and not Play.selected_tokens.is_empty():   # wave 12 (multiselect): one confirm
				confirm_remove_selection()
				accept_event()
				return
			if not Play.items.selected.is_empty():   # layersplay: no confirmation — ⌘Z brings them back
				var n := Play.items.selected.size()
				Play.items.delete(Array(Play.items.selected))
				App.toast(tr("%d picture(s) removed – ⌘Z brings them back.") % n, "info")
				accept_event()
				return
			if Play.selected_token.is_empty():
				return
			var id := Play.selected_token
			var name := str(Play.find_token(id).get("name", "Token"))
			UI.confirm(self, tr("Remove token?"), tr("“%s” will be removed from the map.") % name, func() -> void: Play.remove_token(id), tr("Remove"))
		_:
			_tool_key(e)
			return
	accept_event()


## A tool letter (V, S, D, N, R, G, A, P, M, L, K) without modifiers selects the tool.
func _tool_key(e: InputEventKey) -> void:
	if e.shift_pressed or not Play.has_map():
		return
	for id: String in PlayTools.ORDER:
		if int(PlayTools.TOOLS[id][3]) == e.keycode:
			tools.set_tool(id)
			accept_event()
			return


## After a turn change: select the token of the combatant whose turn it is.
func _focus_current() -> void:
	var cur: Dictionary = Play.initiative.current()
	if cur.is_empty() or str(cur["token_id"]).is_empty():
		return
	Play.set_selected(str(cur["token_id"]))

# ================================================================ action menu, rotation, random encounters

## The action menu (PlayActionMenu) of the view — tests / drivers.
func action_menu() -> PlayActionMenu:
	return _menu


func fog_legend() -> PlayFogLegend:
	return _legend


## `ui` actions of the action menu: map notes open as a read-only text window.
func _on_ui_action(kind: String, id: String, _action: String) -> void:
	if kind == "stair":
		# levels (wave 7): "Show <level>" of a stair
		var tgt := MapLevels.stair_target(Play.active_map(), Play.get_view().find_item("stair", id))
		if not tgt.is_empty():
			PlayLevels.show(str(tgt["level"]))
		return
	if kind != "note":
		return
	var n := Play.get_view().find_item("note", id)
	var md := str(n.get("text", ""))
	var linked := str(n.get("note_id", ""))
	if not linked.is_empty():
		var body := str(Notes.get_note(linked).get("body", ""))
		if not body.is_empty():
			md = (md + "\n\n---\n\n" if not md.is_empty() else "") + body
	PlayPanel.show_stat_block(self, str(n.get("title", tr("Note"))), md if not md.is_empty() else tr("*This note is empty.*"), "notes")


## levels (wave 7): open the action menu of a token that was put down on stairs ("Go up / down to …").
func _offer_stairs(token_id: String) -> void:
	var v := Play.get_view()
	var t := v.find_item("token", token_id)
	if t.is_empty() or not is_visible_in_tree() or _menu == null:
		return
	var pos := Store.v2(t.get("pos"))
	_menu.open_item("token", token_id, pos, v.map_to_screen(pos))


## Walk tool: figures arrived at a passage – one short question for all of them. A menu the GM has open is not replaced: the
## question comes a moment after it closed (a click on the passage is an answer meanwhile).
func _ask_stairs(stair_id: String, ids: PackedStringArray) -> void:
	if _menu != null and _menu.is_open():
		_asks.append([stair_id, ids])
		return
	var v := Play.get_view()
	var s := v.find_item("stair", stair_id)
	var tgt := MapLevels.stair_target(Play.active_map(), s)
	if tgt.is_empty() or ids.is_empty() or _menu == null:
		return
	var dir := MapLevels.direction(Play.active_map(), PlayLevels.active(), str(tgt["level"]))
	var text := I18n.t("Go up to %s" if dir > 0 else ("Go down to %s" if dir < 0 else "Go to %s")) % MapLevels.level_name(Play.active_map(), str(tgt["level"]))
	var place := str(s.get("name", ""))
	if place.is_empty():
		place = MapLevels.stair_kind_label(str(s.get("kind", "stairs")))
	var who := str(Play.find_token(ids[0]).get("name", "")) if ids.size() == 1 else tr("%d figures") % ids.size()
	var pos := Store.v2(s.get("pos"))
	_menu.open_ask(pos, v.map_to_screen(pos), who, place, MapLevels.stair_kind_icon(str(s.get("kind", "stairs"))), [
		[text, "arrow-up" if dir > 0 else ("arrow-down" if dir < 0 else "layers"), func() -> void: tools.walk.change_level(stair_id, _still_at(stair_id, ids)), ""],
		[tr("Stay here"), "x", func() -> void: pass, ""]])
	_ask_ids = ids


func _still_at(stair_id: String, ids: PackedStringArray) -> PackedStringArray:
	return PackedStringArray(Array(ids).filter(func(id: String) -> bool: return not tools.walk.is_walking(id) and tools.walk.stands_at(stair_id, PackedStringArray([id]))))


# a menu closed: the questions that waited for it (later, so that the click that closed it can open something else)
func _ask_waiting() -> void:
	if _asks.is_empty() or _ask_timer:
		return
	_ask_timer = true
	await get_tree().create_timer(0.25).timeout
	_ask_timer = false
	if not is_inside_tree() or _menu == null:
		return
	while not _asks.is_empty() and not _menu.is_open():
		var a: Array = _asks.pop_front()
		var ids := _still_at(str(a[0]), a[1])
		if not ids.is_empty():
			_ask_stairs(str(a[0]), ids)


# a figure the open question is about moved away or is gone: the question closes
func _on_ask_moved(id: String, _from: Vector2, _to: Vector2) -> void:
	if _menu != null and _menu.kind == "ask" and _ask_ids.has(id):
		_menu.close()


func _on_ask_changed() -> void:
	if _menu != null and _menu.kind == "ask" and Array(_ask_ids).any(func(id: String) -> bool: return Play.find_token(id).is_empty()):
		_menu.close()


## Shift + mouse wheel (or Shift + trackpad scroll) over the map rotates the token under the cursor
## (or the selected one) in 15° steps — before the MapView zooms.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not Play.has_map() or tools == null or world_open():
		return
	var v: MapView = Play.get_view()
	if v == null or not v.is_visible_in_tree():
		return
	if tools.fit_running():   # fitplay (wave 11): the alignment takes the keys first; ⇧+wheel does not rotate tokens
		if event is InputEventKey and _fit_key(event as InputEventKey):
			get_viewport().set_input_as_handled()
		return
	var steps := 0.0
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed or not mb.shift_pressed or not (mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]):
			return
		steps = 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1.0
	elif event is InputEventPanGesture:
		var pg := event as InputEventPanGesture
		if not pg.shift_pressed:
			return
		_rot_accum += pg.delta.y
		if absf(_rot_accum) < 1.0:
			if _token_for_rotation(v) != "":
				get_viewport().set_input_as_handled()
			return
		steps = signf(_rot_accum)
		_rot_accum = 0.0
	else:
		return
	var tid := _token_for_rotation(v)
	if tid.is_empty():
		return
	tools.rotate_by_steps(tid, steps)
	get_viewport().set_input_as_handled()


## fitplay (wave 11): keys while "Align map …" runs — the session's own (⌘Z step back, ⇧⌘Z / ⌘Y ignored, Esc cancel,
## Enter next / done, arrows nudge) and every other map key off (tool letters, H, ⌫, ⌘D / ⌘C / ⌘X / ⌘V, ⇧G, Space …);
## only B (blackout) and F (the GM's own Freeze) keep working. Not while typing in a field. True = consumed.
func _fit_key(e: InputEventKey) -> bool:
	if _typing():
		return false
	if tools.fit.handle_key(e):
		return true
	if not e.pressed:
		return e.keycode != KEY_SPACE   # Space release: no initiative turn (a pan with Space + drag still works)
	if not (e.meta_pressed or e.ctrl_pressed or e.alt_pressed or e.shift_pressed) and e.keycode in [KEY_B, KEY_F]:
		return false
	return true


func _token_for_rotation(v: MapView) -> String:
	if not v.get_global_rect().has_point(v.get_global_mouse_position()):
		return ""
	var tid := v.token_at(v.screen_to_map(v.get_local_mouse_position()))
	return tid if not tid.is_empty() else Play.selected_token


var _spawn_bar: PanelContainer
var _spawn_text: Label
var _spawn_hidden: CheckBox
var _spawn_init: CheckBox
var _pending: Array = []


## "Random encounter": EncounterDialog (enemies/) with the campaign's party; the result is placed on
## the map (`at`, or the GM chooses: near the party / click on the map / initiative only).
func open_random_encounter(at: Vector2 = Vector2.INF) -> void:
	if not Play.is_running():
		return
	var sc := Play.active_scene()
	var opts := {"campaign_id": str(sc.get("campaign_id", "")), "scene_id": str(sc.get("id", ""))}
	EncounterDialog.open(self, opts, func(entries: Array) -> void: encounter_ready(entries, at))


## Result of the generator → spawn (with a position) or ask where (spawn bar above the map).
func encounter_ready(entries: Array, at: Vector2 = Vector2.INF) -> void:
	if entries.is_empty():
		return
	if not Play.has_map():
		var n := Play.spawn_encounter(entries, Vector2.INF, true)
		App.toast(tr("%d enemies added to the initiative.") % n, "success")
		return
	_pending = entries.duplicate(true)
	if at != Vector2.INF:
		spawn_pending(at)
		return
	var count := 0
	var names := PackedStringArray()
	for e in _pending:
		count += maxi(1, Store.i((e as Dictionary).get("count", 1), 1))
		names.append("%d× %s" % [maxi(1, Store.i(e.get("count", 1), 1)), str(e.get("name", ""))])
	_spawn_text.text = tr("Random encounter: %s") % ", ".join(names)
	_spawn_text.tooltip_text = _spawn_text.text
	_spawn_bar.visible = true


## Spawn the pending random encounter at `pos` (Vector2.INF = near the party marker / party).
func spawn_pending(pos: Vector2 = Vector2.INF) -> int:
	if _pending.is_empty():
		return 0
	var entries := _pending
	_pending = []
	_spawn_bar.visible = false
	var n := Play.spawn_encounter(entries, pos, _spawn_init.button_pressed, _spawn_hidden.button_pressed)
	App.toast((tr("%d enemies placed hidden – reveal them with H or the action menu.") if _spawn_hidden.button_pressed else tr("%d enemies placed.")) % n, "success")
	return n


func _build_spawn_bar() -> void:
	_spawn_text = UI.label("", "")
	_spawn_text.clip_text = true
	_spawn_text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_spawn_text.custom_minimum_size.x = UI.s(160)
	_spawn_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_spawn_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_spawn_hidden = UI.check(tr("Hidden"), true)
	_spawn_hidden.tooltip_text = tr("Place the enemies hidden from the players (reveal them later)")
	_spawn_init = UI.check(tr("Initiative"), true)
	_spawn_init.tooltip_text = tr("Add the enemies to the initiative (rolled)")
	var near := UI.button(tr("Near the party"), "users-round", func() -> void: spawn_pending(), "Primary", tr("Place them around the party marker (or the party)"))
	var click := UI.button(tr("Click on the map"), "mouse-pointer-2", func() -> void:
		_spawn_bar.visible = false
		tools.begin_place(func(pos: Vector2) -> void: spawn_pending(pos), tr("Click on the map where the encounter appears · Esc: cancel")), "", tr("Choose the spot with the next click"))
	var cancel := UI.icon_button("x", tr("Discard the encounter"), func() -> void:
		_pending = []
		_spawn_bar.visible = false)
	var flow := UI.flow([_spawn_hidden, _spawn_init, near, click], 6)
	flow.alignment = FlowContainer.ALIGNMENT_END
	var box := UI.vbox([UI.hbox([UI.icon_rect("dices", 18, AppTheme.ACCENT), _spawn_text, cancel], 8), flow], 6)
	_spawn_bar = PanelContainer.new()
	_spawn_bar.add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.ACCENT, 1.0, 12.0, 8.0))
	_spawn_bar.add_child(box)
	_spawn_bar.visible = false
	_spawn_bar.z_index = 15
	_spawn_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_spawn_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_spawn_bar.offset_top = UI.s(10)
	_spawn_bar.custom_minimum_size.x = UI.s(560)
	_map_host.add_child(_spawn_bar)

# ================================================================ wave 11 (fitplay): "Align map …"

## wave 11 (fitplay): the 3-step alignment (PlayFit, tools.fit) shows its own step bar + loupe over the map (MapFitHost,
## children of the map host — GM window only). While it runs the menu closes, the hint follows the step and the bars at
## the map's edges (weather offer, save card) fade out of its way.
func _wire_fit() -> void:
	tools.fit_ui = _map_host
	tools.fit_changed.connect(_on_fit_changed)


func _on_fit_changed(on: bool) -> void:
	if on and _menu != null:
		_menu.close()
	_turns.blocked = on            # the step bar of the alignment stands there
	for c: Control in [_save_card]:
		if c == null:
			continue
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP
		if c.is_inside_tree():
			c.create_tween().tween_property(c, "modulate:a", 0.0 if on else 1.0, 0.15)
		else:
			c.modulate.a = 0.0 if on else 1.0
	_update_hint()


## The step bar of a running alignment (tests / screenshot drivers; null when none runs).
func align_bar() -> Control:
	return tools.fit.host.bar if tools != null and tools.fit_running() else null


## Start "Align map …" on a scene item / map object / map image (menus call it through Play.start_align).
func start_align(kind: String, id: String) -> bool:
	if _menu != null:
		_menu.close()
	return tools.begin_align(kind, id)


## "Align map …" of the map menu: the map picture under `map_pos` (topmost, locked ones included: a map image, a map
## object or a scene item on the Maps layer — PlayFit.target_at), else the shown level's background picture. False
## (+ toast) without a picture.
func align_map_at(map_pos: Vector2 = Vector2.INF) -> bool:
	var t := PlayFit.target_at(map_pos)
	if t.is_empty():
		App.toast(tr("This map has no picture to align."), "info")
		return false
	return start_align(str(t["kind"]), str(t["id"]))


# ================================================================ playint (wave 7): calendar, time of day, weather offers

## The calendar widget sizes its info button one frame late (deferred minimum_size_changed): apply it now,
## so the top bar's compaction measures the real width in the same pass.
func _calendar_fit() -> void:
	var info: Variant = _calendar.get("_info")
	if info is Control and (info as Control).get_child_count() > 0:
		(info as Control).custom_minimum_size = ((info as Control).get_child(0) as Control).get_combined_minimum_size()


## Top bar buttons that did not fit (narrow window): entries at the top of the ⋮ menu.
## Former overflow of the top bar: the player display has its own menu now (PlayTvMenu).
func _overflow_items() -> Array:
	return []


## The campaign calendar (CalendarPanel) in a window — without leaving the running game.
func open_calendar(campaign_id: String = "") -> AcceptDialog:
	var cid := campaign_id if not campaign_id.is_empty() else str(Play.active_scene().get("campaign_id", ""))
	if cid.is_empty():
		return null
	var p := CalendarPanel.new()
	p.setup(cid)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(p, 4)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sc := UI.scroll(m)
	sc.custom_minimum_size = UI.sv(760, 520)
	return UI.dialog(self, I18n.t("Calendar & weather"), sc, Callable(), I18n.t("Close"), 800, 600)


## Option bar: "Time of day" toggle + phase / time of the shown level; darkness slider = the level's minimum
## while the time of day applies.
func _sync_sky() -> void:
	if not _built or _daylight == null or not Play.is_running():
		return
	var sky := Play.sky
	var has_cal := not sky.light_info().is_empty()
	_daylight.set_pressed_no_signal(sky.daylight_on())
	_daylight.disabled = not has_cal or not sky.level_outdoor()
	var tip := tr("Light follows the in-game time of the campaign calendar")
	if not sky.level_outdoor():
		tip += "\n" + tr("This level is indoors (map editor: level properties) – time of day and weather do not apply.")
	elif sky.follows_daylight():
		tip += "\n" + tr("The darkness slider sets this level's minimum darkness (a dark forest stays dark at noon). Weather appears on the player display.")
	_daylight.tooltip_text = tip
	var info := sky.light_info()
	_sky_label.visible = sky.follows_daylight()
	_sky_label.text = "%s · %s" % [info.get("label", ""), info.get("time", "")] if not info.is_empty() else ""
	if Play.has_map():
		_dark.set_value_no_signal(sky.base_darkness() if sky.follows_daylight() else Play.darkness())
		_dark.tooltip_text = tr("Minimum darkness of this level (the time of day sets the light)") if sky.follows_daylight() else tr("Scene darkness (0 = daylight, 1 = only light sources glow)")
	_sync_weather_dot()
	_sync_gm_weather()


# ---------------------------------------------------------------- playgap (wave 8): calendar weather on the GM's map

## Light WeatherFx over the GM's own map (only where the map weather does not own the scene; old setting, off by default). Follows the campaign weather while
## the level the GM looks at is outdoors with time of day; it never takes input. Animates (continuous redraw) only while
## it is visible and has effects — WeatherFx releases App.set_continuous itself when hidden.
var gm_weather: WeatherFx
const GM_WEATHER_STRENGTH := 0.45


func _build_gm_weather() -> void:
	gm_weather = WeatherFx.new()
	gm_weather.name = "GmWeather"
	gm_weather.strength = GM_WEATHER_STRENGTH
	gm_weather.z_index = 3
	gm_weather.visible = false
	gm_weather.frozen = not bool(App.get_setting("play_qb_anim", true))
	_map_host.add_child(gm_weather)
	gm_weather.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _sync_gm_weather() -> void:
	if gm_weather == null:
		return
	var on := _main.visible and Play.is_running() and Play.has_map() and Play.sky.weather_on_gm() and not Play.weather.owns()
	var cid := Play.sky.campaign_id if on else ""
	if gm_weather.campaign_id != cid:
		gm_weather.follow(cid)
	gm_weather.visible = on


## A weather offer (matching sounds for the calendar weather) waits in the Sound tab: a dot marks the tab (package 2:
## nothing covers the map).
func _sync_weather_dot() -> void:
	if _dock == null:
		return
	var on := Play.is_running() and not Play.sky.current_offer.is_empty()
	_dock.tabs.set_badge("sound", "", "dot") if on else _dock.tabs.set_badge("sound")


## playgap (wave 8): picture / video maps whose grid is only estimated or unsure show a warning in the option bar.
func _sync_grid_note() -> void:
	if _grid_note == null:
		return
	var st := Play.map_grid_status()
	var state := str(st.get("state", ""))
	# fitplay-fix: once this scene fitted the picture onto its grid ("Align map …", an override of the picture), the
	# estimate no longer matters — the note goes (it comes back with an undo)
	var show := state in ["check", "estimated", "unknown"] and not PlayFit.scene_aligned_picture()
	_grid_note.visible = show
	if not show:
		return
	_grid_note.text = tr("Grid: %s") % I18n.t(MapProps.grid_source_label(state))
	_grid_note.tooltip_text = "%s\n\n%s" % [_grid_note.text, grid_note_text()]


## Explanation of the picture map's grid state (tooltip / dialog).
func grid_note_text() -> String:
	var st := Play.map_grid_status()
	var state := str(st.get("state", ""))
	var lines := PackedStringArray()
	if state == "unknown":
		lines.append(tr("The picture's cell size is unknown: the grid is hidden and the player display cannot be scaled 1:1."))
	else:
		lines.append(tr("The picture's cell size is only estimated (%d px per cell): the grid is hidden and the 1:1 scale of the player display may be off.") % int(round(Store.f(st.get("px", 0.0)))))
	var note := MapProps.grid_note_text(str(st.get("note", "")))
	if not note.is_empty():
		lines.append(I18n.t(note))
	# fitplay (wave 11): the grid tool's picture calibration is gone (M11) — "Align map …" fits it, here or in the library
	lines.append(tr("Fit it with “Align map …”: here for this scene (optionally also saved on the picture), or in the library for every map and scene that uses the picture."))
	return "\n".join(lines)


## The grid note's dialog: what is unsure + "Align map …" (this scene; the picture background) and "Open in the library".
func _explain_grid() -> AcceptDialog:
	var sc := Play.active_scene()
	var item_id := str(sc.get("map_id", ""))
	var text := UI.muted(grid_note_text(), true)
	text.custom_minimum_size.x = UI.s(420)
	var box := UI.vbox([text], 10)
	var holder := {"d": null}
	var lib := UI.button(tr("Open in the library"), "library", func() -> void:
		var d0: Variant = holder["d"]
		if d0 is Window and is_instance_valid(d0):
			(d0 as Window).hide()
			(d0 as Window).queue_free()
		App.navigate("library", {"item_id": item_id}), "Flat")
	lib.name = "OpenInLibrary"
	box.add_child(UI.hbox([lib], 0))
	var d := UI.dialog(self, tr("Grid of this picture"), box, func() -> void: align_map_at(), tr("Align map …"), 460)
	holder["d"] = d
	return d


# ================================================================ playgap (wave 8): saving throws of targeted tokens

var _save_card: PanelContainer
var _save_box: VBoxContainer
var _save_res: Dictionary = {}


func _build_save_card() -> void:
	_save_box = UI.vbox([], 6)
	_save_card = PanelContainer.new()
	_save_card.name = "SaveCard"
	_save_card.add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.ACCENT, 1.0, 12.0, 8.0))
	_save_card.add_child(_save_box)
	_save_card.visible = false
	_save_card.z_index = 14
	_save_card.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_save_card.offset_left = UI.s(10)
	_save_card.offset_top = UI.s(10)
	_save_card.custom_minimum_size.x = UI.s(360)
	_map_host.add_child(_save_card)


## The save result card (tests / drivers).
func save_card() -> Control:
	return _save_card


## Result of PlaySaves.roll(): per token d20 + bonus = total, success / failure, damage; "Apply damage" once.
func show_save_result(res: Dictionary) -> void:
	if _save_card == null or not bool(res.get("ok", false)):
		return
	_save_res = res
	UI.clear(_save_box)
	var ab := str(res.get("ability", ""))
	var abn := I18n.t(str(SaveBonus.ABILITY_NAMES.get(ab, "Saving throw")))
	var payload: Dictionary = res.get("payload", {})
	var title := UI.label(tr("%s save · DC %d") % [abn, int(res.get("dc", 10))], "H3")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var close := UI.icon_button("x", tr("Close"), func() -> void: _hide_save_card())
	_save_box.add_child(UI.hbox([UI.icon_rect("shield", 18, AppTheme.ACCENT), title, close], 8))
	var sub := PackedStringArray()
	if not str(payload.get("l", "")).is_empty():
		sub.append(str(payload["l"]))
	var dmg_total := int(res.get("damage_total", -1))
	if dmg_total >= 0:
		var d: Dictionary = res.get("damage", {})
		var dtxt := tr("Damage %d") % dmg_total
		if not str(d.get("formula", "")).is_empty():
			dtxt += " (%s)" % str(d["formula"])
		sub.append(dtxt)
		if bool(payload.get("h", false)):
			sub.append(tr("half on a success"))
	if not sub.is_empty():
		var s := UI.muted(" · ".join(sub), true)
		s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_save_box.add_child(s)
	var rows := UI.vbox([], 4)
	for e: Variant in res.get("saves", []):
		if e is Dictionary:
			rows.add_child(_save_row(e))
	if (res.get("saves", []) as Array).size() <= 6:
		_save_box.add_child(rows)   # short lists need no scroll area (a guessed height left a gap under the rows)
	else:
		var sc := UI.scroll(rows)
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.custom_minimum_size.y = UI.s(240)
		_save_box.add_child(sc)
	var any_damage := false
	for e: Variant in res.get("saves", []):
		if e is Dictionary and int((e as Dictionary).get("damage", -1)) > 0:
			any_damage = true
	var row := UI.flow([], 6)
	row.alignment = FlowContainer.ALIGNMENT_END
	var again := UI.button(tr("Roll again"), "rotate-ccw", func() -> void:
		var r2 := PlaySaves.roll(res.get("payload", {}), res.get("token_ids", PackedStringArray()))
		if bool(r2.get("ok", false)):
			show_save_result(r2), "", tr("Roll the same save again for the same tokens"))
	row.add_child(again)
	if any_damage:
		var apply := UI.button(tr("Damage applied") if bool(res.get("applied", false)) else tr("Apply damage"), "heart", Callable(), "Primary", tr("Subtract each token's damage from its hit points (once)"))
		# (connected afterwards: a lambda captures a local's value at creation, `apply` would still be null inside)
		apply.pressed.connect(func() -> void:
			var n := PlaySaves.apply_damage(_save_res)
			apply.text = tr("Damage applied")
			apply.disabled = true
			App.toast(tr("Damage applied to %d tokens.") % n if n != 1 else tr("Damage applied to 1 token."), "success"))
		apply.disabled = bool(res.get("applied", false))
		row.add_child(apply)
	_save_box.add_child(row)
	if not _save_card.visible:
		_save_card.visible = true
		_save_card.modulate.a = 0.0
		var tw := _save_card.create_tween()
		tw.tween_property(_save_card, "modulate:a", 1.0, 0.2)


func _save_row(e: Dictionary) -> Control:
	var ok := bool(e.get("success", false))
	var auto := bool(e.get("auto_fail", false))
	var icon := UI.icon_rect("circle-check" if ok else "circle-x", 16, AppTheme.SUCCESS if ok else AppTheme.DANGER)
	var name := str(e.get("name", ""))
	var tid := PlaySaves.token_of(e)
	if bool(Play.find_token_any(tid).get("hidden", false)):
		name += " " + tr("(hidden)")
	var nl := UI.label(name, "")
	nl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	nl.clip_text = true
	nl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nl.custom_minimum_size.x = UI.s(90)
	var roll_txt := tr("fails") if auto else "%d %s %d = %d" % [int(e.get("roll", 0)), "+" if int(e.get("bonus", 0)) >= 0 else "−", absi(int(e.get("bonus", 0))), int(e.get("total", 0))]
	var rl := UI.label(roll_txt, "Small")
	rl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rl.add_theme_color_override("font_color", AppTheme.SUCCESS if ok else AppTheme.DANGER)
	var dmg := int(e.get("damage", -1))
	var dl := UI.label("" if dmg < 0 else (tr("no damage") if dmg == 0 else tr("−%d HP") % dmg), "Small")
	dl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	dl.custom_minimum_size.x = UI.s(64)
	dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var h := UI.hbox([icon, nl, rl, dl], 8)
	h.tooltip_text = "%s · %s" % [str(e.get("name", "")), tr("success") if ok else tr("failure")]
	return h


func _hide_save_card() -> void:
	if _save_card == null or not _save_card.visible:
		return
	var tw := _save_card.create_tween()
	tw.tween_property(_save_card, "modulate:a", 0.0, 0.15)
	tw.tween_callback(func() -> void: _save_card.visible = false)

# ================================================================ layersplay (wave 9): outliner + pictures on the map

func outliner_open() -> bool:
	return _outline_fold != null and _outline_fold.is_expanded()


## Fold the outliner pane in / out (animated; remembered in the setting play_outliner_open).
func set_outliner_open(on: bool) -> void:
	if _outline_fold == null:
		return
	App.set_setting("play_outliner_open", on)
	if _outline_btn != null:
		_outline_btn.set_pressed_no_signal(on)
	if on and Play.has_map() and _dock_fold.is_expanded() and narrow_window():
		_dock_fold.expanded = false   # small window: the outliner takes the dock's room (the dock setting stays)
		_dock_auto_folded = true
	elif not on and _dock_auto_folded:
		_dock_auto_folded = false     # closing the outliner gives the side panel its room back
		if not _dock_fold.is_expanded() and not bool(App.get_setting("play_dock_hidden", false)):
			_dock_fold.expanded = true
	_outline_fold.expanded = on and Play.has_map()
	_apply_compact.call_deferred()


## Text of a scene without a map: where initiative, handouts and sound are — the side panel if it shows, else how
## to show it.
func nomap_hint() -> String:
	if _dock_fold == null or _dock_fold.is_expanded():
		return tr("Scene without a map. Initiative, handouts and sound are ready in the side panel on the right; the player display shows the scene title and handouts.")
	return tr("Scene without a map. Initiative, handouts and sound are in the side panel – show it with the button at the top right; the player display shows the scene title and handouts.")


## Too narrow for the map between the outliner pane and the dock (logical px of the window).
func narrow_window() -> bool:
	if not is_inside_tree():
		return false        # integrate (wave 9): _sync_tv can run while the view leaves the tree (app exit)
	return (get_viewport_rect().size.x - DiceTray.reserved()) / maxf(0.01, UI.scale) < 1360.0


## The outliner pane (tests / drivers).
func outliner_panel() -> PlayOutlinerPanel:
	return _outline


## Library pictures dragged onto the live map (the MapView outlives this view: wired / cleared with it).
func _wire_map_drop(on: bool) -> void:
	var v := Play.get_view()
	if v == null:
		return
	if on:
		v.set_drag_forwarding(Callable(), _can_drop_on_map, _drop_on_map)
	else:
		v.set_drag_forwarding(Callable(), Callable(), Callable())


func _can_drop_on_map(_pos: Vector2, data: Variant) -> bool:
	if WikiDrop.play_accepts(data):          # wiki merge: entries and creatures from the wiki list / ⌘K
		return true
	if not Play.has_map() or not (data is Dictionary) or str((data as Dictionary).get("type", "")) != "library_item":
		return false
	for id: Variant in (data as Dictionary).get("ids", [(data as Dictionary).get("id", "")]):
		if MapAssets.kind(str(id)) in ["image", "composite"]:
			return true
	return false


func _drop_on_map(pos: Vector2, data: Variant) -> void:
	var v := Play.get_view()
	var p := v.screen_to_map(pos)
	if WikiDrop.play_accepts(data):
		WikiDrop.play_drop(data, p)
		tools.redraw()
		v.grab_focus()
		return
	var ids: Array = (data as Dictionary).get("ids", [])
	if ids.is_empty():
		ids = [(data as Dictionary).get("id", "")]
	# wave 10 (assets, D5): every drop asks for the layer on the wheel (⇧ = the remembered layer, no wheel); an image
	# on Characters asks "Token / Picture" (D1). The wave-9 ⌥ chooser is gone (⌥ is the duplicate modifier now).
	ask_drop_layer(ids, p, v.get_global_transform_with_canvas() * pos, Input.is_key_pressed(KEY_SHIFT))
	v.grab_focus()


## Open the layer wheel for library ids dropped at map_pos (window_pos = where the wheel appears) and place them on the
## chosen layer. shift = ⇧ held: no wheel, the remembered layer / Token-Picture choice. Returns the wheel (null = none).
func ask_drop_layer(ids: Array, map_pos: Vector2, window_pos: Vector2, shift: bool) -> LayerWheel:
	if not LibDrop.has_pictures(ids):
		drop_assets(ids, map_pos)
		return null
	return LibDrop.choose(self, window_pos, "play", {"shift": shift, "ask_char": LibDrop.has_images(ids)}, func(frame: String, char_mode: String) -> void:
		Play.items.set_active_frame(frame)
		drop_assets(ids, map_pos, frame, char_mode)
		var v := Play.get_view()
		if v != null:
			v.grab_focus())


## Place library items on the map (fixed layer "" = the drop layer of the outliner; char_mode "token" | "picture" for
## images on Characters, wave 10 D1). Returns the placed entries.
func drop_assets(ids: Array, map_pos: Vector2, frame: String = "", char_mode: String = "") -> Array[Dictionary]:
	var f := frame if not frame.is_empty() else Play.items.active_frame()
	var placed := Play.items.place_many(ids, map_pos, f, char_mode)
	if placed.is_empty():
		App.toast(tr("Only pictures and assets can be placed on the map."), "info")
	elif placed.size() == 1 and str(placed[0]["kind"]) == "token":
		App.toast(tr("New token on “%s” – ⌘Z undoes.") % MapLayers.label("character"), "success")
	elif f == "map" and placed.size() >= 1 and bool(Play.items.find(str(placed[0]["id"])).get("locked", false)):
		App.toast(tr("Placed on “%s” and locked, so it does not slip – unlock it in its menu. ⌘Z undoes.") % MapLayers.label(f), "success")
	else:
		App.toast(tr("Placed on “%s” – ⌘Z undoes.") % MapLayers.label(f), "success")
	tools.redraw()
	return placed


## Files dropped from Finder onto the play view (wave 10, D5 / D7): ONE picture → the layer wheel at the mouse, then it
## is imported (its "WxH" / "<n>dpi" read for the chosen layer, D6) and placed; a FOLDER or several files → the import
## preview (a layer per file, shared defaults), then imported and placed in a grid around the drop point.
func handle_files_dropped(files: PackedStringArray) -> bool:
	if not _main.visible or not Play.has_map():
		return false
	var has_dir := Array(files).any(func(f: String) -> bool: return DirAccess.dir_exists_absolute(f))
	if not has_dir and not Array(files).any(func(f: String) -> bool: return LibDrop.is_picture_file(f)):
		return false
	var v := Play.get_view()
	var over := v.is_visible_in_tree() and v.get_global_rect().has_point(v.get_global_mouse_position())
	var at := v.get_mouse_map_pos() if over else v.get_center()
	var win_pos := v.get_global_mouse_position() if over else v.get_global_rect().get_center()
	# assets-fix: folders are walked ONCE, on a worker (ARCHITECTURE §3); the preview gets that result
	LibDrop.collect_async(files, func(col: Dictionary) -> void: _files_collected(files, col, at, win_pos))
	return true


func _files_collected(files: PackedStringArray, col: Dictionary, at: Vector2, win_pos: Vector2) -> void:
	if not Play.has_map() or not is_inside_tree():
		return
	var pics: PackedStringArray = col["files"]
	if pics.is_empty():
		App.toast(tr("No pictures in what you dropped."), "info")
		return
	if int(col["folders"]) > 0 or pics.size() > 1:
		_preview_import(files, at, int(col["folders"]) > 0 and pics.size() > LibDrop.FOLDER_ASK, col)
		return
	var path := pics[0]
	if VideoTools.is_video(path):
		App.toast(tr("Video maps belong in the map editor (Maps layer of the map). In Play, drop pictures."), "info")
		return
	LibDrop.shift_state(true, func(shift: bool) -> void:
		LibDrop.choose(self, win_pos, "play", {"shift": shift, "ask_char": true}, func(frame: String, char_mode: String) -> void:
			Play.items.set_active_frame(frame)
			_start_import(PackedStringArray([path]), {"defaults": {"frame": frame}, "only": {path: true}}, [{"path": path, "frame": frame}], at, char_mode)))


func _preview_import(files: PackedStringArray, at: Vector2, ask: bool, col: Dictionary = {}) -> void:
	var open := func() -> void:
		LibImportPanel.open_dialog(self, files, {"place": true, "view_key": "play", "collected": col if not col.is_empty() else null}, func(res: Dictionary) -> void:
			if bool(res.get("place", false)):
				_start_import(res["paths"], res["opts"], res["rows"], at, str(res.get("char_mode", "")))
			else:
				var o: Dictionary = (res["opts"] as Dictionary).duplicate()
				Library.import_paths(res["paths"], o))
	if ask:
		UI.confirm(self, tr("Import a big folder?"), tr("This folder holds more than %d pictures. Show them all in the import preview?") % LibDrop.FOLDER_ASK, open, tr("Show all"))
	else:
		open.call()


## Import files with options and place the rows ({path, frame}) when the import is done (matched by request id).
func _start_import(paths: PackedStringArray, opts: Dictionary, rows: Array, at: Vector2, char_mode: String) -> void:
	var rid := Store.new_id()
	var o := opts.duplicate(true)
	o["request_id"] = rid
	o["errors_only"] = true
	# assets-fix: one pending placement PER request (a second drop before the first import finishes no longer loses it)
	_import_pending[rid] = {"pos": at, "rows": rows, "char_mode": char_mode}
	App.toast(tr("Importing %d picture(s) into the library …") % maxi(1, rows.size()))
	Library.import_paths(paths, o)


func _on_import_finished(result: Dictionary) -> void:
	var rid := str(result.get("request_id", ""))
	if not _import_pending.has(rid):
		return
	var pend: Dictionary = _import_pending[rid]
	_import_pending.erase(rid)
	if not Play.has_map():
		return
	place_import_rows(result, pend["rows"], pend["pos"], str(pend.get("char_mode", "")))


## Imports started by Finder drops whose pictures are not placed yet (tests).
func pending_imports() -> int:
	return _import_pending.size()


## Place imported pictures on their layers: rows [{path, frame}] matched through the import result's path_ids, laid out
## in a grid around `at` (one call per layer, one placement per picture). Returns the placed entries.
func place_import_rows(result: Dictionary, rows: Array, at: Vector2, char_mode: String) -> Array[Dictionary]:
	var by_frame := {}
	var order: Array = []
	var pids: Dictionary = result.get("path_ids", {})
	for r: Dictionary in rows:
		var id := str(pids.get(str(r["path"]), ""))
		if id.is_empty():
			continue
		var f := str(r.get("frame", "prop"))
		if not by_frame.has(f):
			by_frame[f] = []
			order.append(f)
		if not (by_frame[f] as Array).has(id):
			(by_frame[f] as Array).append(id)
	var all: Array[Dictionary] = []
	var n := 0
	Play.items.begin_batch()   # assets-fix: one import = ONE undo step, every layer included
	for f: String in order:
		var ids: Array = by_frame[f]
		var spot := at + Vector2(0, Play.get_view().get_cell_px() * 2.0 * n)
		all.append_array(drop_assets(ids, spot, f, char_mode))
		n += ceili(sqrt(float(ids.size())))
	Play.items.end_batch(not all.is_empty())
	return all


## ⌘Z / ⌘⇧Z (undo / redo of scene-item edits) and ⌘D (duplicate the selected scene items). Returns true if handled.
func _item_shortcut(e: InputEventKey) -> bool:
	if not Play.has_map():
		return false
	if UI.is_cmd_key(e, KEY_Z, true):
		if not Play.items.redo():
			App.toast(tr("Nothing to redo."), "info")
		tools.redraw()
		return true
	if UI.is_cmd_key(e, KEY_Z):
		if not Play.items.undo():
			App.toast(tr("Nothing to undo on the map (pictures placed during play)."), "info")
		tools.redraw()
		return true
	# linking (spec 5): ⌘D duplicates, ⌘C / ⌘X / ⌘V copy, cut and paste — scene pictures AND tokens (PCs excepted)
	if UI.is_duplicate_key(e) and not selection_entries().is_empty():
		Play.items.duplicate_entries(selection_entries())
		tools.redraw()
		return true
	if UI.is_cmd_key(e, KEY_C) and not selection_entries().is_empty():
		Play.items.copy_entries(selection_entries())
		return true
	if UI.is_cmd_key(e, KEY_X) and not selection_entries().is_empty():
		Play.items.cut_entries(selection_entries())
		tools.redraw()
		return true
	if UI.is_cmd_key(e, KEY_V) or UI.is_cmd_key(e, KEY_V, true):
		paste_here(paste_point(), e.shift_pressed)
		return true
	return false


## linking: the selection as entries ({kind runtime | token, id}). wave 12 (multiselect): pictures AND tokens
## (Play.selection_entries).
func selection_entries() -> Array:
	return Play.selection_entries()


## wave 12 (multiselect): ⌫ — remove the whole selection after ONE confirmation (PlayActionMenu.confirm_remove).
func confirm_remove_selection() -> void:
	PlayActionMenu.confirm_remove(self, Play.selection_entries(), tools.redraw)


## Where ⌘V pastes: the pointer over the map, else the map's view centre.
func paste_point() -> Vector2:
	var v := Play.get_view()
	var over := v.is_visible_in_tree() and v.get_global_rect().has_point(v.get_global_mouse_position())
	return v.get_mouse_map_pos() if over else v.get_center()


## linking: paste at a map position — a picture on the system clipboard is imported (layer wheel, D5; ⇧ / ⌘⇧V = the
## remembered layer), otherwise the copied map items (MapClipboard) land there.
func paste_here(at: Vector2, shift: bool = false) -> void:
	if not Play.has_map():
		return
	var img := MapClipboard.os_image()
	if img != null:
		paste_image(img, at, shift)
		return
	if not MapClipboard.has_items():
		App.toast(tr("Nothing to paste – copy pictures or tokens first (⌘C)."), "info")
		return
	Play.items.paste_at(at)
	tools.redraw()


## A picture from the clipboard: saved as a PNG in the cache, then placed like a dropped file (layer wheel / ⇧).
func paste_image(img: Image, at: Vector2, shift: bool) -> void:
	var v := Play.get_view()
	var win_pos := v.get_global_rect().get_center() if not v.get_global_rect().has_point(v.get_global_mouse_position()) else v.get_global_mouse_position()
	# linking-fix (§3): the PNG is encoded on a worker; the layer wheel opens when it is saved
	MapClipboard.save_png_async(img, _pasted_png.bind(at, shift, win_pos))


func _pasted_png(path: String, at: Vector2, shift: bool, win_pos: Vector2) -> void:
	if path.is_empty():
		App.toast(tr("The picture on the clipboard could not be saved."), "error")
		return
	if not Play.has_map():
		return
	LibDrop.choose(self, win_pos, "play", {"shift": shift, "ask_char": true}, func(frame: String, char_mode: String) -> void:
		Play.items.set_active_frame(frame)
		_start_import(PackedStringArray([path]), {"defaults": {"frame": frame}, "only": {path: true}}, [{"path": path, "frame": frame}], at, char_mode))

# ================================================================ scene editor P7: quick bar

## The quick bar (QuickBar) at the bottom centre of the map: Grid = this scene's grid switch (Play.items, like ⇧G — the
## map file stays as it is), Snap = token / picture drags snap to the grid (setting play_qb_snap), Animation = the map's
## animations run (setting play_qb_anim, view only) │ Select (V) · Pan (hold Space) · Fit the whole map (⇧1).
func _build_quickbar() -> void:
	_quickbar = QuickBar.new().setup({
		"grid": func(on: bool) -> void: set_scene_grid(on),
		"snap": func(on: bool) -> void: set_snap(on),
		"anim": func(on: bool) -> void: set_animations(on),
		"select": func() -> void: quick_select(),
		"pan": func() -> void: set_pan_mode(true),
		"fit": func() -> void:
			if Play.has_map():
				Play.get_view().fit(),
	})
	_quickbar.z_index = 6
	_quickbar.attach(_map_host)
	Play.get_view().set_animations_enabled(bool(App.get_setting("play_qb_anim", true)))
	# Settings → Graphics & performance switches "play_qb_anim" too: the map, the weather and the button follow
	GfxSettings.follow_animations(self, "play_qb_anim", animations_on, set_animations)
	Play.items.changed.connect(_sync_quickbar)   # ⌘Z of a grid switch …
	_sync_quickbar()


## The quick bar (tests / drivers).
func quick_bar() -> QuickBar:
	return _quickbar


## The flow's banner stack on the map (tests / drivers).
func flow_overlay() -> PlayFlowOverlay:
	return _flow_overlay


func set_scene_grid(on: bool) -> void:
	if Play.has_map() and Play.items.grid_shown() != on:
		Play.items.set_grid_switches({"visible": on})
	_sync_quickbar()


func set_snap(on: bool) -> void:
	if tools != null:
		tools.snap_on = on
	if bool(App.get_setting("play_qb_snap", true)) != on:
		App.set_setting("play_qb_snap", on)
	_sync_quickbar()


## Are the map's animations on (the quick bar's Animation button)? A plain method on purpose: GfxSettings keeps it in a
## static list, and a lambda kept there makes the process abort when it ends.
func animations_on() -> bool:
	return Play.get_view().animations_enabled


func set_animations(on: bool) -> void:
	Play.get_view().set_animations_enabled(on)
	if Play.tv_level != null and Play.tv_level.is_active():
		Play.tv_level.view.set_animations_enabled(on)   # review fix C: the TV's level view during a GM peek
	if gm_weather != null:
		gm_weather.frozen = not on
	Play.weather.refresh()
	if bool(App.get_setting("play_qb_anim", true)) != on:
		App.set_setting("play_qb_anim", on)
	_sync_quickbar()


## Pan mode: a plain left drag pans the map (the tools get no presses) until a tool is chosen / Esc.
func set_pan_mode(on: bool) -> void:
	if on and tools != null:
		tools.cancel()
	Play.get_view().set_pan_mode(on)
	_sync_quickbar()


func quick_select() -> void:
	Play.get_view().set_pan_mode(false)
	if tools != null:
		tools.set_tool("select")
	_sync_quickbar()


func _sync_quickbar() -> void:
	if _quickbar == null or tools == null:
		return
	var v := Play.get_view()
	var mode := "pan" if v.pan_mode else ("select" if tools.tool == "select" else "")
	_quickbar.set_state({"grid": Play.items.grid_shown() if Play.has_map() else true, "snap": tools.snap_on,
		"anim": v.animations_enabled, "mode": mode})
