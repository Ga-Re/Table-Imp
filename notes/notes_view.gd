extends Control
## Notes view (view id "notes"): folder tree + smart filters | note list (4 display modes) | editor.
##
## open(args): {note_id} selects a note; {campaign_id[, folder, session_id, scene_id]} sets the
##             scope / filters; {new = true[, campaign_id, folder, session_id, scene_id, title]}
##             creates a note right away.
## Folders are real sub-directories of a notes root (Notes.list_folders): one tree per scope
## ("General notes" and every campaign). Notes are moved by drag & drop onto a folder.
## Edits are saved automatically (debounced). Bodies are indexed on a worker thread for full-text
## search, snippets, card previews and backlinks. Display mode, sorting, card size, folded tree rows
## and pane widths are remembered per workspace (App setting "notes_view").

const SAVE_DELAY := 0.6
const SEARCH_DELAY := 0.25
const PREFS_DELAY := 0.5
const SIDEBAR_W := 228.0
const SIDEBAR_MIN_W := 180.0           # the sidebar's width can be dragged between these (remembered)
const SIDEBAR_MAX_W := 480.0
const FLY_MAX_W := 420.0               # "fit to the longest name" never gets wider than this
const FLY_OPEN_DELAY := 0.3            # pointer resting on the folder bar before the folders slide in
const FLY_CLOSE_DELAY := 0.5           # pointer away before they slide out again
const SIDEBAR_AUTO_HIDE_W := 980.0     # below this view width the sidebar slides in only when needed
const TAGS_COLLAPSED := 12             # tag chips shown in the sidebar before "show all"
const SETTINGS_KEY := "notes_view"
const SPLIT_DEFAULT := {"list": 320.0, "compact": 290.0, "cards": 470.0, "table": 590.0}
## [mode, icon, English tooltip]
const MODE_DEFS := [["list", "layers", "List with preview"], ["compact", "list", "Compact list"],
	["cards", "layout-grid", "Cards"], ["table", "table", "Table"]]
## [English label, sort key]
const SORTS := [["Modified", "mtime"], ["Title", "title"], ["Type", "type"]]

var _filter := {"view": "all", "campaign": "*", "folder": "", "type": "", "session": "", "scene": "", "tags": [], "search": ""}
var _sort := "mtime"
var _sort_asc := false
var _mode := "list"
var _prefs: Dictionary = {}
var _current: Dictionary = {}            # full note being edited ({} = none)
var _dirty := false
var _loading := false
var _own_save := false
var _refresh_queued := false
var _bodies: Dictionary = {}             # id -> {mtime, body, snippet?, preview?}
var _indexing := false
var _index_task := -1
var _index_again := false
var _rows_cache: Array[Dictionary] = []
var _folders_cache: Dictionary = {}      # campaign id -> PackedStringArray (folders on disk)
var _folder_counts: Dictionary = {}      # "<cid>|<folder>" -> notes inside (recursive)
var _scope_names: Dictionary = {}        # campaign id -> display name
var _total_notes := 0

var _subtitle: Label
var _sync_btn: Button
var _targets_btn: Button
var _search: LineEdit
var _tree: NotesTree
var _f_type: OptionButton
var _f_session: OptionButton
var _f_scene: OptionButton
var _f_tags: HFlowContainer
var _f_tags_section: Control
var _f_tags_more: Button
var _f_links: Collapsible
var _tags_expanded := false
## SIDEBAR (search, folder tree, filters) – pinned: docked left of the list, its width dragged at the handle; not pinned
## (or the view is narrow): a narrow bar of symbols, the sidebar slides in OVER the list while the pointer rests on the bar.
var _sidebar: Control                    # the sidebar panel: in _dock_box (pinned) or in _fly (not pinned)
var _filter_pane: Collapsible            # pinned sidebar + width handle (folds horizontally)
var _dock_box: HBoxContainer
var _side_handle: SideHandle
var _rail_pane: Collapsible              # the narrow bar of symbols (not pinned)
var _rail_btns: Dictionary = {}          # "all" | "inbox" | "folder" -> Button
var _rail_badge: Label
var _fly: Control                        # holds the sidebar above the list while it is slid in
var _fly_open := false
var _fly_tween: Tween
var _side_tween: Tween
var _hover_t := 0.0
var _leave_t := 0.0
var _narrow := false
var _filter_toggle: Button               # pin: on = docked, off = slides in
var _filter_user_set := false            # the user pinned / unpinned: a narrow window no longer overrides it
var _crumbs: HBoxContainer
var _crumb_scroll: ScrollContainer
var _mode_buttons: Dictionary = {}
var _count_label: Label
var _sort_opt: OptionButton
var _dir_btn: Button
var _card_fold: Collapsible
var _card_slider: HSlider
var _split: HSplitContainer
var _split_tween: Tween
var _list: NotesList
var _list_empty: Control
var _empty_title: Label
var _empty_text: Label
var _empty_new: Button
var _empty_reset: Button
var _editor_box: VBoxContainer
var _empty_box: Control
var _title_edit: LineEdit
var _type_opt: OptionButton
var _obsidian_btn: Button
var _details_btn: Button
var _details: Collapsible
var _e_campaign: OptionButton
var _e_session: OptionButton
var _e_scene: OptionButton
var _visible_check: CheckBox
var _tag_flow: HFlowContainer
var _tag_input: LineEdit
var _tag_sugg: TagSuggest                # suggestions under the tag field of the editor
var _f_tag_input: LineEdit               # tag filter: type a tag (with suggestions) instead of looking for its chip
var _tag_counts: Dictionary = {}         # lower-case tag -> notes, in the current scope (filter suggestions)
var _banner_inbox: Collapsible
var _auto_selecting := false
var _banner_conflict: Collapsible
var _md: MarkdownEditor
var _links_row: Control             # campaign / session / scene of the note (not for wiki pages: they belong to a world)
var _wiki: WikiPagePanel             # wiki (stage 1): fields and relations of a wiki page
var _backlinks_box: Collapsible
var _banner_npc: Collapsible       # integrate (wave 8)
var _banner_npc_label: Label
var _backlinks_flow: HFlowContainer
var _status: Label
var _save_timer: Timer
var _search_timer: Timer
var _prefs_timer: Timer

# ================================================================ build

func _ready() -> void:
	_save_timer = _timer(SAVE_DELAY, _save_now)
	_search_timer = _timer(SEARCH_DELAY, _apply_search)
	_prefs_timer = _timer(PREFS_DELAY, _write_prefs)
	_load_prefs()

	_subtitle = UI.muted("")
	_sync_btn = UI.button(tr("Sync"), "refresh-cw", func() -> void: NotesSync.sync_now(), "", tr("Sync all active targets now"))
	_targets_btn = UI.button(tr("Sync targets"), "cloud", func() -> void: SyncPanel.open(self), "", tr("Sync targets, conflicts and log"))
	var more := UI.icon_button("ellipsis", tr("More actions"), _header_menu)
	var folder_btn := UI.button(tr("New folder"), "folder-plus", func() -> void: _new_folder(), "", tr("New folder in the selected folder (Cmd+Shift+N)"))
	var wiki_btn := UI.button(tr("New wiki page"), "book-open", func() -> void: _new_wiki_page_menu(), "", tr("A place, NPC, quest … of a world, with fields and connections"))
	var new_btn := UI.primary(tr("New note"), "plus", func() -> void: _new_note())
	new_btn.tooltip_text = tr("New note in the selected folder (Cmd+N)")
	var header := UI.header_with(UI.header_titles(tr("Notes"), _subtitle), [_sync_btn, _targets_btn, more, folder_btn, wiki_btn, new_btn])

	# The sidebar has a fixed width (folds away); list | editor is a draggable split whose offset
	# is remembered per display mode.
	_sidebar = _build_sidebar()
	_side_handle = SideHandle.new()
	_side_handle.tooltip_text = tr("Drag to change the width – double-click: as wide as the longest name")
	_side_handle.dragged.connect(func(dx: float) -> void: _set_side_w(_side_w() + dx / maxf(1.0, UI.scale), false))
	_side_handle.released.connect(_save_prefs_soon)
	_side_handle.fit_requested.connect(func() -> void: _set_side_w(minf(_fit_px() / maxf(1.0, UI.scale), FLY_MAX_W), true))
	_dock_box = UI.hbox([_sidebar, _side_handle], 0)
	_filter_pane = UI.collapsible(_dock_box, true, false)
	_rail_pane = UI.collapsible(_build_rail(), false, false)
	_split = UI.hsplit(_build_list(), _build_editor(), _split_for(_mode))
	_split.dragged.connect(func(offset: int) -> void:
		_split_prefs()[_mode] = float(offset) / maxf(1.0, UI.scale)
		_save_prefs_soon())
	var body := UI.hbox([_filter_pane, _rail_pane, _split], 6)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.full_rect(UI.margin(UI.vbox([header, body], 14), AppDesign.view_margin(20))))
	_fly = Control.new()                         # last child: above the list and the editor
	_fly.visible = false
	_fly.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fly)
	_tree.set_label_mode(str(App.get_setting("notes_folder_names", "middle")))
	App.setting_changed.connect(_on_setting_changed)

	Notes.changed.connect(_on_notes_changed)
	Notes.folders_changed.connect(_on_folders_changed)
	Campaigns.changed.connect(_on_campaigns_changed)
	NotesSync.sync_started.connect(_on_sync_started)
	NotesSync.sync_finished.connect(_on_sync_finished)
	NotesSync.targets_changed.connect(_update_sync_ui)
	NotesSync.conflicts_changed.connect(_on_conflicts_changed)
	if NotesSync.has_signal("inbox_changed"):
		NotesSync.inbox_changed.connect(_queue_refresh)
	visibility_changed.connect(_on_visibility)
	resized.connect(_auto_layout)
	_apply_mode(false)
	_auto_layout()
	_apply_dock(false)
	_fill_filter_options()
	_update_sync_ui()
	_show_editor(false)
	_update_breadcrumb()
	_queue_refresh()


func _timer(wait: float, on_timeout: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = wait
	t.timeout.connect(on_timeout)
	add_child(t)
	return t


func _build_sidebar() -> Control:
	_search = UI.search_box(tr("Search …"), func(_t: String) -> void: _search_timer.start())
	_search.tooltip_text = tr("Searches titles, tags and text (Cmd+F)")
	_tree = NotesTree.new()
	_tree.custom_minimum_size.y = UI.s(150)
	_tree.selected.connect(_on_tree_selected)
	_tree.context_requested.connect(_tree_menu)
	_tree.toggled.connect(func(_k: String, _on: bool) -> void: _save_prefs_soon())
	_tree.notes_dropped.connect(_on_notes_dropped)
	_tree.folder_dropped.connect(_on_folder_dropped)
	_tree.rename_requested.connect(_rename_folder)
	_tree.delete_requested.connect(_delete_folder)
	_tree.set_collapsed_keys(_prefs.get("collapsed", []) as Array)

	_f_type = _opt(func(v: Variant) -> void:
		_filter["type"] = str(v)
		_refresh_list())
	_f_session = _opt(func(v: Variant) -> void:
		_filter["session"] = str(v)
		_filter["scene"] = ""
		_fill_filter_options()
		_refresh_list())
	_f_scene = _opt(func(v: Variant) -> void:
		_filter["scene"] = str(v)
		_refresh_list())
	_f_tags = UI.flow([], 5)
	_f_tags_more = UI.button("", "", func() -> void:
		_tags_expanded = not _tags_expanded
		_f_tags.set_meta("sig", "")
		_refresh_list(), "Flat")
	_f_tags_more.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_f_tags_more.add_theme_font_size_override("font_size", UI.s(12))
	_f_tags_more.add_theme_color_override("font_color", AppTheme.MUTED)
	_f_tag_input = UI.line_edit(tr("Filter by tag …"))
	_f_tag_input.right_icon = UI.icon("tag", 14, AppTheme.MUTED)
	_f_tag_input.text_submitted.connect(func(t: String) -> void: _filter_tags_from(t))
	TagSuggest.attach(_f_tag_input, "notes", func() -> Dictionary: return _tag_counts.duplicate(),
		func(t: String) -> void: _filter_tags_from(t), func() -> Array: return (_filter["tags"] as Array).duplicate())
	_f_tags_section = UI.section(tr("Tags"), UI.vbox([_f_tag_input, _f_tags, _f_tags_more], 4))
	# session / scene only exist inside a campaign: folded away otherwise
	_f_links = UI.collapsible(UI.vbox([UI.section(tr("Session"), _f_session), UI.section(tr("Scene"), _f_scene)], 10), false)
	var reset := UI.button(tr("Reset filters"), "rotate-ccw", _reset_filters, "Flat")
	reset.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var filters := UI.vbox([UI.section(tr("Type"), _f_type), _f_links, _f_tags_section, reset], 10)
	var filters_inner := UI.margin(filters, 0)
	filters_inner.add_theme_constant_override("margin_right", UI.s(8))      # clear of the scroll bar
	filters_inner.add_theme_constant_override("margin_left", UI.s(4))
	var filter_scroll := UI.scroll(filters_inner)
	filter_scroll.custom_minimum_size.y = UI.s(236)
	filter_scroll.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var fold := UI.fold(tr("Filters"), filter_scroll, bool(_prefs.get("filters", false)), func(on: bool) -> void:
		_prefs["filters"] = on
		_save_prefs_soon())

	# pin / unpin at the bottom of the panel – the same place as on the narrow bar
	_filter_toggle = UI.tool_button("panel-left", "")
	_filter_toggle.icon = UI.icon("panel-left", 16)
	_filter_toggle.button_pressed = true
	_filter_toggle.pressed.connect(func() -> void: _set_pinned(_filter_toggle.button_pressed))
	_update_pin_tip()
	var box := UI.vbox([_search, _tree, UI.sep(), fold, UI.hbox([_filter_toggle], 0)], 8)
	var p := UI.panel(box, "Card")
	p.custom_minimum_size.x = UI.s(_side_w())
	return p


func _update_pin_tip() -> void:
	_filter_toggle.tooltip_text = tr("Folders are pinned – click: they slide in only when you point at the narrow bar") if _filter_toggle.button_pressed \
		else tr("Pin the folders (they stay open next to the list)")


## The narrow bar shown instead of the sidebar while it is not pinned: search, all notes, inbox, the current folder, pin.
func _build_rail() -> Control:
	var col := UI.vbox([], 4)
	var search := _rail_button("search", tr("Search …"), func() -> void: _open_fly(true), false)
	var all := _rail_button("file-text", tr("All notes"), func() -> void: _select_key("all"), true)
	var inbox := _rail_button("inbox", tr("Inbox"), func() -> void: _select_key("inbox"), true)
	var holder := Control.new()                  # the inbox symbol with the count of new notes on it
	holder.custom_minimum_size = inbox.get_combined_minimum_size()
	holder.add_child(UI.full_rect(inbox))
	_rail_badge = UI.label("", "Small")
	_rail_badge.add_theme_color_override("font_color", AppTheme.ACCENT)
	_rail_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_rail_badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_rail_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(_rail_badge)
	var folder := _rail_button("folder", tr("Folders"), func() -> void: _open_fly(), false)
	_rail_btns = {"all": all, "inbox": inbox, "folder": folder}
	var pin := _rail_button("panel-left", tr("Pin the folders (they stay open next to the list)"), func() -> void: _set_pinned(true), false)
	for c: Control in [search, all, holder, folder, UI.spacer(), pin]:
		col.add_child(c)
	var p := UI.panel(col, "Card")
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return p


func _rail_button(icon_name: String, tip: String, on_press: Callable, toggle: bool) -> Button:
	var b := UI.tool_button(icon_name, tip)
	b.icon = UI.icon(icon_name, 18)
	b.toggle_mode = toggle
	b.pressed.connect(on_press)
	return b


func _build_list() -> Control:
	_crumbs = UI.hbox([], 0)
	_crumb_scroll = ScrollContainer.new()
	_crumb_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_crumb_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_crumb_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumb_scroll.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_crumb_scroll.add_child(_crumbs)
	var modes := UI.hbox([], 1)
	var group := ButtonGroup.new()
	for def: Array in MODE_DEFS:
		var b := UI.tool_button(str(def[1]), tr(str(def[2])), group)
		b.icon = UI.icon(str(def[1]), 16)
		b.pressed.connect(_set_mode.bind(str(def[0])))
		_mode_buttons[def[0]] = b
		modes.add_child(b)
	var row1 := UI.hbox([_crumb_scroll], 6)

	_count_label = UI.muted("")
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_card_slider = UI.slider(NotesList.CARD_MIN, NotesList.CARD_MAX, 10.0, float(_prefs.get("card", 210.0)), func(v: float) -> void:
		_list.set_card_size(v)
		_prefs["card"] = v
		_save_prefs_soon())
	_card_slider.tooltip_text = tr("Card size")
	_card_slider.custom_minimum_size.x = UI.s(90)
	_card_slider.size_flags_horizontal = Control.SIZE_SHRINK_END
	_card_fold = UI.collapsible(UI.hbox([UI.icon_rect("layout-grid", 13, AppTheme.FAINT), _card_slider], 4), false, false)
	_card_fold.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sorts: Array = []
	for s: Array in SORTS:
		sorts.append([tr(str(s[0])), s[1]])
	_sort_opt = _opt(func(v: Variant) -> void: _set_sort(str(v), str(v) != "mtime"))
	_sort_opt.size_flags_horizontal = Control.SIZE_SHRINK_END
	_sort_opt.custom_minimum_size.x = UI.s(128)     # "Geändert" / "Changed" in full
	_sort_opt.tooltip_text = tr("Sort by")
	_sort_opt.set_meta("base", sorts)
	_dir_btn = UI.icon_button("arrow-down", tr("Ascending / descending"), func() -> void: _set_sort(_sort, not _sort_asc), 15)
	_count_label.add_theme_font_size_override("font_size", UI.s(12))
	_sort_opt.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var row2 := UI.hbox([_sort_opt, _dir_btn, UI.spacer(), _card_fold, modes], 6)

	_list = NotesList.new()
	_list.snippet_provider = _snippet
	_list.preview_provider = _preview
	_list.set_card_size(float(_prefs.get("card", 210.0)))
	_list.selected.connect(func(id: String) -> void: _select(id, false))
	_list.activated.connect(func(_id: String) -> void: _md.focus_editor())
	_list.context_requested.connect(_row_menu)
	_list.delete_requested.connect(func(_id: String) -> void: _delete_notes(_list.get_selection()))
	_list.selection_changed.connect(func(_ids: Array) -> void: _update_count())
	_list.sort_requested.connect(func(column: String) -> void:
		_set_sort(column, not _sort_asc if column == _sort else column != "mtime"))
	# compact empty state (UI.empty_state is wider than this pane)
	_empty_title = UI.h3(tr("No notes"))
	_empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_text = UI.paragraph("", "Muted")
	_empty_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_new = UI.primary(tr("New note"), "plus", func() -> void: _new_note())
	_empty_new.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_empty_reset = UI.button(tr("Reset filters"), "rotate-ccw", _reset_filters)
	_empty_reset.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var empty_box := UI.vbox([UI.icon_rect("notebook-pen", 36, AppTheme.FAINT), _empty_title, _empty_text, _empty_new, _empty_reset], 10)
	empty_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_list_empty = UI.margin(empty_box, 20)
	var stack := Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.clip_contents = true
	stack.add_child(UI.full_rect(_list))
	stack.add_child(UI.full_rect(_list_empty))
	var box := UI.vbox([UI.margin(UI.vbox([row1, row2], 2), 0, 10, 2), stack, UI.margin(_count_label, 0, 14, 0)], 4)
	var p := UI.panel(box, "Card")
	p.add_theme_stylebox_override("panel", AppTheme.card(0, 12 if AppDesign.rich() else 6))
	p.custom_minimum_size.x = UI.s(250)
	return p


func _build_editor() -> Control:
	_title_edit = UI.line_edit(tr("Title"), "", func(_t: String) -> void: _mark_dirty())
	_title_edit.add_theme_font_size_override("font_size", UI.s(19))
	_title_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title_edit.text_submitted.connect(func(_t: String) -> void: _md.focus_editor())
	var type_items: Array = []
	for t: String in Notes.TYPES:
		type_items.append([Notes.type_label(t), t])
	_type_opt = _opt(func(v: Variant) -> void:
		_current["type"] = str(v)
		_update_banners()
		_mark_dirty())
	_fill(_type_opt, type_items, "note")
	_type_opt.tooltip_text = tr("Note type")
	_type_opt.size_flags_horizontal = Control.SIZE_SHRINK_END
	_type_opt.custom_minimum_size.x = UI.s(120)
	_obsidian_btn = UI.icon_button("external-link", tr("Open in Obsidian"), func() -> void: _open_in_obsidian(str(_current.get("id", ""))))
	_details_btn = UI.tool_button("sliders-horizontal", tr("Show / hide links and tags"))
	_details_btn.icon = UI.icon("sliders-horizontal", 16)
	_details_btn.button_pressed = bool(_prefs.get("details", true))
	_details_btn.pressed.connect(func() -> void:
		_details.expanded = _details_btn.button_pressed
		_prefs["details"] = _details_btn.button_pressed
		_save_prefs_soon())
	var menu_btn := UI.icon_button("ellipsis-vertical", tr("Actions"), func() -> void: _row_menu(str(_current.get("id", ""))))
	var row1 := UI.hbox([_title_edit, _type_opt, _details_btn, _obsidian_btn, menu_btn])

	_banner_inbox = UI.collapsible(_banner("inbox", AppTheme.INFO, tr("This note is in the inbox."), tr("Assign …"),
		func() -> void: _assign_dialog(str(_current.get("id", "")))), false)
	_banner_conflict = UI.collapsible(_banner("triangle-alert", AppTheme.WARNING, tr("This note was changed differently here and in a sync target."), tr("Resolve conflict …"),
		func() -> void: _resolve_conflict(str(_current.get("id", "")))), false)

	_e_campaign = _opt(func(v: Variant) -> void:
		_current["campaign"] = str(v)
		_current["session"] = ""
		_current["scene"] = ""
		_fill_editor_links()
		_mark_dirty())
	_e_session = _opt(func(v: Variant) -> void:
		_current["session"] = str(v)
		_current["scene"] = ""
		_fill_editor_links()
		_mark_dirty())
	_e_scene = _opt(func(v: Variant) -> void:
		_current["scene"] = str(v)
		_mark_dirty())
	_e_campaign.tooltip_text = tr("Campaign")
	_e_session.tooltip_text = tr("Linked session")
	_e_scene.tooltip_text = tr("Linked scene")
	_visible_check = UI.check(tr("Visible to players"), false, func(on: bool) -> void:
		if _loading:
			return
		_current["player_visible"] = on
		_md.get_note()["player_visible"] = on        # notesimg: "Show on TV" asks only for GM-only notes
		_mark_dirty())
	_visible_check.tooltip_text = tr("May be shown as a handout on the player display")
	# the default check icons are tiny and nearly invisible on the dark theme
	_visible_check.add_theme_icon_override("checked", UI.icon("eye", 16, AppTheme.ACCENT))
	_visible_check.add_theme_icon_override("unchecked", UI.icon("eye-off", 16, AppTheme.FAINT))
	_visible_check.add_theme_color_override("font_color", AppTheme.MUTED)
	_visible_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_e_campaign.size_flags_stretch_ratio = 1.4
	for o: OptionButton in [_e_campaign, _e_session, _e_scene]:
		o.custom_minimum_size.x = UI.s(84)
	var row2 := UI.hbox([UI.icon_rect("link", 15, AppTheme.MUTED), _e_campaign, _e_session, _e_scene])
	_links_row = row2

	_tag_flow = UI.flow([], 5)
	_tag_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tag_input = UI.line_edit(tr("Add tag …"))
	_tag_input.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_tag_input.custom_minimum_size.x = UI.s(140)
	_tag_input.text_submitted.connect(func(t: String) -> void: _add_tags(t, true))
	_tag_input.focus_exited.connect(func() -> void:
		if _tag_sugg == null or not _tag_sugg.pointer_over():     # a click on a suggestion takes that one instead
			_add_tags(_tag_input.text, false))
	_tag_sugg = TagSuggest.attach(_tag_input, "notes", _all_note_tags, func(t: String) -> void: _add_tags(t, true),
		func() -> Array: return (_current.get("tags", []) as Array).duplicate() if not _current.is_empty() else [])
	_tag_flow.add_child(_tag_input)
	var tag_icon := UI.icon_rect("tags", 15, AppTheme.MUTED)
	tag_icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	tag_icon.custom_minimum_size.y = UI.s(26)
	_visible_check.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var row3 := UI.hbox([tag_icon, _tag_flow, _visible_check])
	_details = UI.collapsible(UI.vbox([row2, row3], 8), bool(_prefs.get("details", true)))

	# The shared editor brings its own toolbar and modes (Markdown / rich text); this view only
	# feeds it text and gives it all remaining room.
	_md = MarkdownEditor.new()
	_md.term_place = "notes"
	_md.text_changed.connect(_on_body_changed)
	_md.link_clicked.connect(_on_link)
	var hint := tr("Write here …\n[[Title]] links another note, - [ ] adds a task.")
	if _md.has_method("set_placeholder"):
		_md.call("set_placeholder", hint)
	elif "placeholder_text" in _md:
		_md.set("placeholder_text", hint)
	else:
		var code: Variant = _md.get("_edit")
		if code is TextEdit:
			(code as TextEdit).placeholder_text = hint

	_backlinks_flow = UI.flow([], 5)
	_backlinks_box = UI.collapsible(UI.vbox([UI.label(tr("Links to this note").to_upper(), "Small"), _backlinks_flow], 4), false)
	_status = UI.label("", "Small")
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED

	# integrate (wave 8, gengap request): a note linked to an NPC entity (frontmatter dmc_npc) names it and opens it
	_banner_npc = UI.collapsible(_banner("user", AppTheme.ACCENT, "", tr("Open NPC"), func() -> void:
		var nid := _linked_npc_id()
		if not nid.is_empty():
			App.navigate("people", {"npc_id": nid})), false)
	var npc_labels := _banner_npc.find_children("*", "Label", true, false)
	_banner_npc_label = npc_labels[0] as Label if not npc_labels.is_empty() else null
	if _banner_npc_label != null:
		_banner_npc_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # NPC name = user data
	_wiki = WikiPagePanel.new()
	_wiki.edited.connect(func() -> void:
		_dirty = true
		_save_timer.start())
	_wiki.open_page.connect(func(id: String) -> void: open({"note_id": id}))
	_wiki.insert_text.connect(_append_text)
	_editor_box = UI.vbox([row1, _banner_inbox, _banner_conflict, _banner_npc, _details, _wiki, _md, _backlinks_box, _status], 8)
	_editor_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_box = UI.empty_state("notebook-pen", tr("No note selected"), tr("Pick a note on the left or create one with Cmd+N. [[Title]] links notes to each other."))
	var p := UI.panel(UI.vbox([_editor_box, _empty_box]), "Card")
	p.custom_minimum_size.x = UI.s(380)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


## NPC entity linked to the open note (frontmatter `dmc_npc`, people/NpcStore), "" if none or deleted.
func _linked_npc_id() -> String:
	if _current.is_empty():
		return ""
	var extra: Dictionary = _current.get("extra", {}) if _current.get("extra") is Dictionary else {}
	return str(extra.get("dmc_npc", ""))


func _banner(icon_name: String, color: Color, text: String, action_text: String, action: Callable) -> Control:
	var l := UI.paragraph(text)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b := UI.button(action_text, "", action)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var p := UI.panel(UI.hbox([UI.icon_rect(icon_name, 18, color), l, b], 10), "")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2.blend(Color(color, 0.12)), 8, Color(color, 0.45), 1, 12, 8))
	return p


func _opt(handler: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.clip_text = true
	o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS   # integrate (wave 7): "Keine Sess…" instead of a cut letter
	o.fit_to_longest_item = false
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.custom_minimum_size.x = UI.s(110)
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # items are translated here or are user data
	o.item_selected.connect(func(_i: int) -> void:
		if not _loading:
			handler.call(UI.option_value(o)))
	return o


func _fill(o: OptionButton, items: Array, selected: Variant) -> void:
	o.clear()
	var values: Array = []
	for it: Array in items:
		o.add_item(str(it[0]))
		values.append(it[1])
	o.set_meta("values", values)
	var idx := values.find(selected)
	if not values.is_empty():
		o.select(idx if idx >= 0 else 0)

# ================================================================ preferences (per workspace)

func _load_prefs() -> void:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	_prefs = {}
	if all is Dictionary and (all as Dictionary).get(App.workspace) is Dictionary:
		_prefs = (all[App.workspace] as Dictionary).duplicate(true)
	_mode = str(_prefs.get("mode", "list"))
	if not NotesList.MODES.has(_mode):
		_mode = "list"
	_sort = str(_prefs.get("sort", "mtime"))
	if not ["mtime", "title", "type", "folder", "tags"].has(_sort):
		_sort = "mtime"
	_sort_asc = bool(_prefs.get("asc", _sort != "mtime"))


func _save_prefs_soon() -> void:
	if _prefs_timer != null and is_inside_tree():
		_prefs_timer.start()


func _write_prefs() -> void:
	_prefs["mode"] = _mode
	_prefs["sort"] = _sort
	_prefs["asc"] = _sort_asc
	if _tree != null:
		_prefs["collapsed"] = _tree.collapsed_keys()
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var store: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	store[App.workspace] = _prefs.duplicate(true)
	App.set_setting(SETTINGS_KEY, store)


func _split_prefs() -> Dictionary:
	if not (_prefs.get("split") is Dictionary):
		_prefs["split"] = {}
	return _prefs["split"]


## Width of the list pane (unscaled px) for a display mode.
func _split_for(mode: String) -> float:
	return float(_split_prefs().get(mode, SPLIT_DEFAULT.get(mode, 320.0)))

# ================================================================ display mode / sorting

func _set_mode(mode: String) -> void:
	if mode == _mode or not NotesList.MODES.has(mode):
		return
	_mode = mode
	_apply_mode(true)
	_save_prefs_soon()


func _apply_mode(animate: bool) -> void:
	_list.set_mode(_mode)
	for m: String in _mode_buttons:
		(_mode_buttons[m] as Button).set_pressed_no_signal(m == _mode)
	_card_fold.expanded = _mode == "cards"
	_update_sort_ui()
	# every mode has its own list width; glide there
	var target := UI.s(_split_for(_mode))
	if _split_tween != null and _split_tween.is_valid():
		_split_tween.kill()
	if animate and is_visible_in_tree() and DisplayServer.get_name() != "headless":
		_split_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_split_tween.tween_property(_split, "split_offset", target, 0.2)
	else:
		_split.split_offset = target


func _set_sort(column: String, ascending: bool) -> void:
	_sort = column
	_sort_asc = ascending
	_update_sort_ui()
	_save_prefs_soon()
	_refresh_list()


func _update_sort_ui() -> void:
	_loading = true
	var items: Array = (_sort_opt.get_meta("base", []) as Array).duplicate()
	# sorting by a table-only column: show it in the dropdown as well
	if _sort == "folder":
		items.append([tr("Folder"), "folder"])
	elif _sort == "tags":
		items.append([tr("Tags"), "tags"])
	_fill(_sort_opt, items, _sort)
	_loading = false
	_dir_btn.icon = UI.icon("arrow-up" if _sort_asc else "arrow-down", 15)
	_dir_btn.tooltip_text = tr("Ascending") if _sort_asc else tr("Descending")
	_list.sort_column = _sort
	_list.sort_ascending = _sort_asc
	_list.queue_redraw()

# ================================================================ sidebar visibility

## A view too narrow for three panes: the sidebar slides in only when needed (unless the user pinned / unpinned it).
func _auto_layout() -> void:
	if _filter_pane == null:
		return
	var narrow := size.x > 0.0 and size.x < UI.s(SIDEBAR_AUTO_HIDE_W)
	if narrow != _narrow:
		_narrow = narrow
		_apply_dock(true)
	elif _fly_open:
		_layout_fly()


## Pinned: the sidebar sits next to the list. Not pinned: the narrow bar, the sidebar slides in over the list.
func _docked() -> bool:
	return bool(_prefs.get("pinned", true)) and (not _narrow or _filter_user_set)


func _set_pinned(on: bool) -> void:
	_filter_user_set = true
	_prefs["pinned"] = on
	_save_prefs_soon()
	_apply_dock(true)


func _apply_dock(animate: bool) -> void:
	var dock := _docked()
	_filter_toggle.set_pressed_no_signal(dock)
	_update_pin_tip()
	set_process(not dock)
	if dock:
		_close_fly(false)
		_put_sidebar(true)
		_filter_pane.set_expanded(true, animate)
		_rail_pane.set_expanded(false, animate)
	else:
		_filter_pane.set_expanded(false, animate)
		_rail_pane.set_expanded(true, animate)
		if animate and is_visible_in_tree() and DisplayServer.get_name() != "headless":
			await get_tree().create_timer(Collapsible.DURATION + 0.02).timeout     # fold first, then move the panel
			if _docked():
				return
		_put_sidebar(false)
	_update_rail()


## Move the sidebar panel into the dock (pinned) or into the slide-in layer.
func _put_sidebar(dock: bool) -> void:
	var target: Node = _dock_box if dock else _fly
	if _sidebar.get_parent() == target:
		return
	_sidebar.reparent(target, false)
	if dock:
		_dock_box.move_child(_sidebar, 0)
	else:
		_sidebar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## Cmd+F: the search field, sliding the sidebar in if it is not pinned.
func _show_search() -> void:
	if _docked():
		_search.grab_focus()
		_search.select_all()
	else:
		_open_fly(true)


func _side_w() -> float:
	return clampf(float(_prefs.get("side_w", SIDEBAR_W)), SIDEBAR_MIN_W, SIDEBAR_MAX_W)


func _set_side_w(w: float, animate: bool) -> void:
	var v := clampf(w, SIDEBAR_MIN_W, SIDEBAR_MAX_W)
	_prefs["side_w"] = v
	if _side_tween != null and _side_tween.is_valid():
		_side_tween.kill()
	if animate and is_visible_in_tree() and DisplayServer.get_name() != "headless":
		_side_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_side_tween.tween_property(_sidebar, "custom_minimum_size:x", float(UI.s(v)), 0.18)
	else:
		_sidebar.custom_minimum_size.x = UI.s(v)
	if animate:
		_save_prefs_soon()


## Width (pixels) of the sidebar that shows every folder name in full: the tree's need plus the panel around it.
func _fit_px() -> float:
	var pad := _sidebar.size.x - _tree.size.x if _tree.size.x > 0.0 and _sidebar.size.x > _tree.size.x else float(UI.s(28))
	return _tree.ideal_width() + pad


## Width of the slid-in sidebar (Settings → Notes & sync): fit to the longest name, or the pinned width.
func _fly_width() -> float:
	var pinned := float(UI.s(_side_w()))
	if str(App.get_setting("notes_flyout_width", "fit")) == "docked":
		return pinned
	return clampf(_fit_px(), pinned, float(UI.s(FLY_MAX_W)))


func _layout_fly() -> void:
	var r := _rail_pane.get_global_rect()
	var origin := get_global_rect().position
	_fly.size = Vector2(_fly_width(), r.size.y)
	_fly.position = Vector2(r.end.x - origin.x + UI.s(6), r.position.y - origin.y)


func _open_fly(focus_search: bool = false) -> void:
	if _docked():
		if focus_search:
			_show_search()
		return
	_hover_t = 0.0
	_leave_t = 0.0
	if not _fly_open:
		_fly_open = true
		_put_sidebar(false)
		_layout_fly()
		var x := _fly.position.x
		_fly.visible = true
		if _fly_tween != null and _fly_tween.is_valid():
			_fly_tween.kill()
		if is_visible_in_tree() and DisplayServer.get_name() != "headless":
			_fly.modulate.a = 0.0
			_fly.position.x = x - UI.s(14)
			_fly_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_fly_tween.tween_property(_fly, "modulate:a", 1.0, 0.16)
			_fly_tween.tween_property(_fly, "position:x", x, 0.16)
		else:
			_fly.modulate.a = 1.0
	if focus_search:
		_search.grab_focus()
		_search.select_all()


func _close_fly(animate: bool = true) -> void:
	if not _fly_open:
		return
	_fly_open = false
	_hover_t = 0.0
	_leave_t = 0.0
	if _fly_tween != null and _fly_tween.is_valid():
		_fly_tween.kill()
	if _search.has_focus():
		_search.release_focus()
	if animate and is_visible_in_tree() and DisplayServer.get_name() != "headless":
		_fly_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_fly_tween.tween_property(_fly, "modulate:a", 0.0, 0.12)
		_fly_tween.tween_property(_fly, "position:x", _fly.position.x - UI.s(14), 0.12)
		_fly_tween.chain().tween_callback(func() -> void:
			if not _fly_open:
				_fly.visible = false)
	else:
		_fly.visible = false


## Not pinned: slide in after the pointer rested on the bar, slide out after it left bar and sidebar. Kept open while
## typing a search, dragging notes onto a folder or while a menu / list of the sidebar is open.
func _process(delta: float) -> void:
	if _docked() or not is_visible_in_tree():
		return
	var m := get_global_mouse_position()
	var on_rail := _rail_pane.visible and _rail_pane.get_global_rect().has_point(m)
	if not _fly_open:
		_hover_t = _hover_t + delta if on_rail else 0.0
		if _hover_t >= FLY_OPEN_DELAY:
			_open_fly()
		return
	var keep := on_rail or _fly.get_global_rect().grow(UI.s(4)).has_point(m) or _search.has_focus() \
		or get_viewport().gui_is_dragging() or _popup_open()
	_leave_t = 0.0 if keep else _leave_t + delta
	if _leave_t >= FLY_CLOSE_DELAY:
		_close_fly()


## A menu, list or dialog of the view is open (the pointer is over it, not over the sidebar).
func _popup_open() -> bool:
	for c in get_children():
		if c is Window and (c as Window).visible:
			return true
	for o: OptionButton in [_f_type, _f_session, _f_scene]:
		if o != null and o.get_popup().visible:
			return true
	return false


## The symbols of the narrow bar follow the selection; the inbox shows its new notes.
func _update_rail() -> void:
	if _rail_btns.is_empty():
		return
	var key := _filter_key()
	(_rail_btns["all"] as Button).set_pressed_no_signal(key == "all")
	(_rail_btns["inbox"] as Button).set_pressed_no_signal(key == "inbox")
	var fresh := NotesSync.inbox_new_count() if NotesSync.has_method("inbox_new_count") else 0
	_rail_badge.text = str(fresh) if fresh > 0 else ""
	var folder := _rail_btns["folder"] as Button
	var label := str(_tree.get_node_data(key).get("label", "")) if _tree.has_node_key(key) else ""
	folder.tooltip_text = tr("Folders") + ("\n" + label if not label.is_empty() and key != "all" and key != "inbox" else "")
	folder.icon = UI.icon("folder-open" if key.begins_with("f:") or key.begins_with("s:") else "folder", 18)


func _select_key(key: String) -> void:
	if not _tree.has_node_key(key):
		return
	_tree.set_selected(key, true)
	_on_tree_selected(key)


func _on_setting_changed(key: String) -> void:
	match key:
		"notes_folder_names":
			_tree.set_label_mode(str(App.get_setting("notes_folder_names", "middle")))
		"notes_flyout_width":
			if _fly_open:
				_layout_fly()

# ================================================================ navigation

func open(args: Dictionary) -> void:
	var note_id := str(args.get("note_id", ""))
	if args.has("campaign_id") or args.has("session_id") or args.has("scene_id") or args.has("folder"):
		_flush()
		_filter["view"] = "all"
		_filter["campaign"] = str(args.get("campaign_id", "*"))
		_filter["folder"] = Notes.clean_folder(str(args.get("folder", ""))) if str(_filter["campaign"]) != "*" else ""
		_filter["session"] = str(args.get("session_id", ""))
		_filter["scene"] = str(args.get("scene_id", ""))
		_filter["type"] = ""
		_filter["tags"] = []
		_filter["search"] = ""
		_search.text = ""
		_fill_filter_options()
		_refresh_list()
		_sync_tree_selection()
	if bool(args.get("new", false)):
		_new_note({"campaign": str(args.get("campaign_id", "")), "session": str(args.get("session_id", "")),
			"scene": str(args.get("scene_id", "")), "title": str(args.get("title", "")), "folder": str(args.get("folder", ""))})
	elif not note_id.is_empty() and Notes.has_note(note_id):
		_refresh_list()
		if _list.index_of(note_id) < 0:
			_reset_filters()
		_select(note_id)
	elif args.has("query"):
		open_query(str(args.get("query", "")), str(args.get("campaign_id", "")))
	# {panel = "sync"} (settings link): open the sync targets panel
	if str(args.get("panel", "")) == "sync":
		SyncPanel.open(self)


## Wiki-link target from another view ([[Title]], [[Title|shown]], [[Title#part]]): opens the note
## with that title (preferring `prefer_campaign`); without a match the text goes into the search
## field so the user sees related notes. Never creates a note. Returns the opened note id or "".
func open_query(query: String, prefer_campaign: String = "") -> String:
	var target := NotesOps.link_title(query)
	if target.is_empty():
		return ""
	_flush()
	var id := NotesOps.find_by_title(target, prefer_campaign)
	if not id.is_empty():
		_refresh_list()
		if _list.index_of(id) < 0:
			_reset_filters()
		_select(id)
		return id
	_reset_filters()
	_search.text = target
	_search_timer.stop()
	_apply_search()
	App.toast(tr("No note titled “%s” – showing search results.") % target)
	return ""


func _input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo or not is_visible_in_tree():
		return
	if e.keycode == KEY_ESCAPE and _fly_open:
		_close_fly()
		get_viewport().set_input_as_handled()
		return
	if not (e.meta_pressed or e.ctrl_pressed) or e.alt_pressed:
		return
	if e.keycode == KEY_N:
		if e.shift_pressed:
			_new_folder()
		else:
			_new_note()
		get_viewport().set_input_as_handled()
	elif e.keycode == KEY_F and not e.shift_pressed:
		_show_search()
		get_viewport().set_input_as_handled()


func _on_visibility() -> void:
	if is_visible_in_tree():
		_queue_refresh()
	else:
		_flush()


func _exit_tree() -> void:
	_flush()
	if _prefs_timer != null and not _prefs_timer.is_stopped():
		_prefs_timer.stop()
		_write_prefs()
	if _index_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_index_task)
		_index_task = -1

# ================================================================ folder tree

static func scope_key(campaign_id: String) -> String:
	return "s:" + campaign_id


static func folder_key(campaign_id: String, folder: String) -> String:
	return "f:%s:%s" % [campaign_id, folder]


## Tree row key -> {kind: "all"|"inbox"|"scope"|"folder"|"", campaign, folder}
static func key_parts(key: String) -> Dictionary:
	if key == "all" or key == "inbox":
		return {"kind": key, "campaign": "*", "folder": ""}
	if key.begins_with("s:"):
		return {"kind": "scope", "campaign": key.substr(2), "folder": ""}
	if key.begins_with("f:"):
		var rest := key.substr(2)
		var i := rest.find(":")
		if i >= 0:
			return {"kind": "folder", "campaign": rest.substr(0, i), "folder": rest.substr(i + 1)}
	return {"kind": "", "campaign": "*", "folder": ""}


static func _parent_folder(folder: String) -> String:
	var i := folder.rfind("/")
	return folder.substr(0, i) if i >= 0 else ""


func _scope_label(campaign_id: String) -> String:
	if campaign_id.is_empty():
		return tr("General notes")
	return str(_scope_names.get(campaign_id, tr("(deleted campaign)")))


## Folders of a notes root: what is on disk (cached) plus every folder a note sits in.
func _folders_of(campaign_id: String, extra: Dictionary) -> PackedStringArray:
	if not _folders_cache.has(campaign_id):
		_folders_cache[campaign_id] = Notes.list_folders(campaign_id)
	var have := {}
	for f: String in _folders_cache[campaign_id]:
		have[f] = true
	for f: String in extra:
		var p := f
		while not p.is_empty() and not have.has(p):
			have[p] = true
			p = _parent_folder(p)
	var out := PackedStringArray(have.keys())
	var list: Array = Array(out)
	# "/" sorts before everything else, so parents come directly before their children
	list.sort_custom(func(a: String, b: String) -> bool:
		return a.replace("/", "\u0001").naturalnocasecmp_to(b.replace("/", "\u0001")) < 0)
	return PackedStringArray(list)


func _rebuild_tree(all: Array[Dictionary]) -> void:
	var counts := {}
	var used := {}                           # cid -> {folder: true}
	var inbox := 0
	for e in all:
		var cid := str(e["campaign"])
		if str(e["type"]) == "inbox":
			inbox += 1
		counts[cid + "|"] = int(counts.get(cid + "|", 0)) + 1
		var f := str(e.get("folder", ""))
		if not f.is_empty():
			if not used.has(cid):
				used[cid] = {}
			used[cid][f] = true
		while not f.is_empty():
			counts[cid + "|" + f] = int(counts.get(cid + "|" + f, 0)) + 1
			f = _parent_folder(f)
	_folder_counts = counts
	_scope_names.clear()
	var scopes: Array = [""]
	for c in Campaigns.list_campaigns():
		_scope_names[str(c["id"])] = str(c["name"])
		scopes.append(str(c["id"]))
	for key: String in counts:
		var cid := key.get_slice("|", 0)
		if not scopes.has(cid):
			scopes.append(cid)                   # notes of a campaign that no longer exists
	var nodes: Array[Dictionary] = [
		{"key": "all", "parent": "", "depth": 0, "label": tr("All notes"), "icon": "file-text", "count": all.size(), "kind": "all"},
		{"key": "inbox", "parent": "", "depth": 0, "label": tr("Inbox"), "icon": "inbox", "count": inbox, "kind": "inbox",
			"badge": NotesSync.inbox_new_count() if NotesSync.has_method("inbox_new_count") else 0},
		{"key": "h:folders", "parent": "", "depth": 0, "label": tr("Folders"), "header": true, "kind": "header"},
	]
	for cid: String in scopes:
		var skey := scope_key(cid)
		nodes.append({"key": skey, "parent": "", "depth": 0, "label": _scope_label(cid), "icon": "notebook-pen" if cid.is_empty() else "flag",
			"count": int(counts.get(cid + "|", 0)), "kind": "scope", "droppable": true})
		for f in _folders_of(cid, used.get(cid, {})):
			var parent := _parent_folder(f)
			nodes.append({"key": folder_key(cid, f), "parent": skey if parent.is_empty() else folder_key(cid, parent), "depth": f.count("/") + 1,
				"label": f.get_file(), "icon": "folder", "count": int(counts.get(cid + "|" + f, 0)), "kind": "folder", "droppable": true, "draggable": true})
	_tree.set_nodes(nodes)
	# the selected folder may be gone (deleted / renamed elsewhere): fall back to its scope
	if str(_filter["campaign"]) != "*" and not _tree.has_node_key(_filter_key()):
		_filter["folder"] = ""
		if not _tree.has_node_key(_filter_key()):
			_filter["campaign"] = "*"
	if _tree.get_selected() != _filter_key():
		_tree.set_selected(_filter_key(), false)


## The tree row that corresponds to the current filter.
func _filter_key() -> String:
	if str(_filter["view"]) == "inbox":
		return "inbox"
	var cid := str(_filter["campaign"])
	if cid == "*":
		return "all"
	var folder := str(_filter["folder"])
	return scope_key(cid) if folder.is_empty() else folder_key(cid, folder)


func _sync_tree_selection() -> void:
	_tree.set_selected(_filter_key(), true)
	_update_breadcrumb()


func _on_tree_selected(key: String) -> void:
	var p := key_parts(key)
	if str(p["kind"]).is_empty():
		return
	_flush()
	var old_campaign := str(_filter["campaign"])
	_filter["view"] = "inbox" if p["kind"] == "inbox" else "all"
	_filter["campaign"] = str(p["campaign"])
	_filter["folder"] = str(p["folder"])
	if old_campaign != str(_filter["campaign"]):
		_filter["session"] = ""
		_filter["scene"] = ""
		_filter["tags"] = []
	_fill_filter_options()
	_refresh_list()
	_update_breadcrumb()
	# chosen with the mouse in the slid-in sidebar: it slides out again (arrow keys keep it open)
	if _fly_open and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		get_tree().create_timer(0.15).timeout.connect(func() -> void:
			if not _docked():
				_close_fly())


func _on_folders_changed(campaign_id: String) -> void:
	_folders_cache.erase(campaign_id)
	_queue_refresh()


## Clickable path of the current selection: scope › folder › sub-folder.
func _update_breadcrumb() -> void:
	_update_rail()
	UI.clear(_crumbs)
	var parts: Array = []                    # [label, tree key]
	var p := key_parts(_filter_key())
	match str(p["kind"]):
		"all":
			parts.append([tr("All notes"), "all"])
		"inbox":
			parts.append([tr("Inbox"), "inbox"])
		_:
			var cid := str(p["campaign"])
			parts.append([_scope_label(cid), scope_key(cid)])
			var path := ""
			for seg in str(p["folder"]).split("/", false):
				path = seg if path.is_empty() else path + "/" + seg
				parts.append([seg, folder_key(cid, path)])
	for i in parts.size():
		if i > 0:
			var sep := UI.icon_rect("chevron-right", 12, AppTheme.FAINT)
			sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			_crumbs.add_child(sep)
		var key := str(parts[i][1])
		var last := i == parts.size() - 1
		var b := UI.button(_short(str(parts[i][0]), 26), "", func() -> void:
			if _tree.get_selected() != key:
				_tree.set_selected(key, true)
				_on_tree_selected(key), "Flat")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.add_theme_font_size_override("font_size", UI.s(13))
		b.add_theme_color_override("font_color", AppTheme.TEXT if last else AppTheme.MUTED)
		b.tooltip_text = str(parts[i][0])
		if i == 0:
			b.icon = UI.icon("folder-open" if parts.size() == 1 else "folder", 14, AppTheme.ACCENT if last else AppTheme.MUTED)
		_crumbs.add_child(b)
	# keep the deepest folder visible when the path is longer than the pane
	_crumb_tail(6)


func _crumb_tail(tries: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_instance_valid(_crumb_scroll):
		_crumb_scroll.scroll_horizontal = 100000
		if tries > 1:
			_crumb_tail(tries - 1)

# ================================================================ folder actions

## Scope + folder new things are created in: the selection, or the general notes root.
func _target_place() -> Dictionary:
	var cid := str(_filter["campaign"])
	if cid == "*" or str(_filter["view"]) == "inbox":
		return {"campaign": "", "folder": ""}
	return {"campaign": cid, "folder": str(_filter["folder"])}


func _new_folder(key: String = "") -> void:
	var place := _target_place()
	if not key.is_empty():
		var p := key_parts(key)
		if p["kind"] == "scope" or p["kind"] == "folder":
			place = {"campaign": str(p["campaign"]), "folder": str(p["folder"])}
	var cid := str(place["campaign"])
	var parent := str(place["folder"])
	var where := _scope_label(cid) if parent.is_empty() else parent.get_file()
	UI.prompt(self, tr("New folder"), tr("Name of the new folder in “%s”") % where, tr("New folder"), func(text: String) -> void:          # i18n-ok
		_create_folder(cid, parent, text))


func _create_folder(campaign_id: String, parent: String, folder_name: String) -> String:
	var typed := folder_name.replace("/", " ").replace("\\", " ").strip_edges()
	var clean := "" if typed.is_empty() or typed.begins_with(".") else Notes.clean_folder(typed)
	if clean.is_empty():
		App.toast(tr("That is not a usable folder name."), "warning")
		return ""
	var path := clean if parent.is_empty() else parent + "/" + clean
	if DirAccess.dir_exists_absolute(Notes.folder_path(campaign_id, path)):
		App.toast(tr("A folder with that name already exists there."), "warning")
		return ""
	var made := Notes.create_folder(campaign_id, path)
	if made.is_empty():
		return ""
	_flush()
	_folders_cache.erase(campaign_id)
	_filter["view"] = "all"
	_filter["campaign"] = campaign_id
	_filter["folder"] = made
	_fill_filter_options()
	_refresh_list()
	_sync_tree_selection()
	return made


func _rename_folder(key: String) -> void:
	var p := key_parts(key)
	if p["kind"] != "folder":
		return
	var cid := str(p["campaign"])
	var folder := str(p["folder"])
	UI.prompt(self, tr("Rename folder"), tr("New name"), folder.get_file(), func(text: String) -> void:
		_apply_rename(cid, folder, text))


func _apply_rename(campaign_id: String, folder: String, new_name: String) -> void:
	var typed := new_name.replace("/", " ").replace("\\", " ").strip_edges()
	var clean := "" if typed.is_empty() or typed.begins_with(".") else Notes.clean_folder(typed)
	if clean.is_empty() or clean == folder.get_file():
		return
	_flush()
	var parent := _parent_folder(folder)
	var target := clean if parent.is_empty() else parent + "/" + clean
	var res := NotesOps.rename_folder(campaign_id, folder, target)          # notesgap: also case-only renames
	if res.is_empty():
		App.toast(tr("A folder with that name already exists there."), "warning")
		return
	_folder_moved(campaign_id, folder, campaign_id, res)


## Keep selection and folded rows pointing at a folder that got a new path.
func _folder_moved(from_campaign: String, from: String, to_campaign: String, to: String) -> void:
	_folders_cache.erase(from_campaign)
	_folders_cache.erase(to_campaign)
	var collapsed: Array = []
	for k: String in _tree.collapsed_keys():
		var p := key_parts(k)
		if p["kind"] == "folder" and str(p["campaign"]) == from_campaign and (str(p["folder"]) == from or str(p["folder"]).begins_with(from + "/")):
			collapsed.append(folder_key(to_campaign, to + str(p["folder"]).substr(from.length())))
		else:
			collapsed.append(k)
	_tree.set_collapsed_keys(collapsed)
	var cur := str(_filter["folder"])
	if str(_filter["campaign"]) == from_campaign and (cur == from or cur.begins_with(from + "/")):
		_filter["campaign"] = to_campaign
		_filter["folder"] = to + cur.substr(from.length())
	_refresh_list()
	_sync_tree_selection()
	_sync_editor_with_disk()
	_save_prefs_soon()


func _delete_folder(key: String) -> void:
	var p := key_parts(key)
	if p["kind"] != "folder":
		return
	var cid := str(p["campaign"])
	var folder := str(p["folder"])
	var count := int(_folder_counts.get(cid + "|" + folder, 0))
	if count == 0:
		UI.confirm(self, tr("Delete folder"), tr("The empty folder “%s” will be deleted.") % folder.get_file(), func() -> void:
			_apply_delete_folder(cid, folder, false), tr("Delete"))
		return
	var parent := _parent_folder(folder)
	var parent_label := _scope_label(cid) if parent.is_empty() else parent.get_file()
	var group := ButtonGroup.new()
	var keep := UI.check(tr("Move the notes to “%s”") % parent_label, true)
	keep.button_group = group
	var drop := UI.check(tr("Delete the notes too (they go to the trash)"), false)
	drop.button_group = group
	var text := (tr("“%s” contains 1 note. What should happen to it?") % folder.get_file()) if count == 1 \
		else tr("“%s” contains %d notes (sub-folders included). What should happen to them?") % [folder.get_file(), count]
	UI.dialog(self, tr("Delete folder"), UI.vbox([UI.paragraph(text), keep, drop], 10), func() -> void:
		_apply_delete_folder(cid, folder, drop.button_pressed), tr("Delete folder"), 460)


func _apply_delete_folder(campaign_id: String, folder: String, delete_notes: bool) -> void:
	_flush()
	if delete_notes and not _current.is_empty() and str(_current.get("campaign", "")) == campaign_id:
		var cf := str(_current.get("folder", ""))
		if cf == folder or cf.begins_with(folder + "/"):
			_close_editor()
	var count := int(_folder_counts.get(campaign_id + "|" + folder, 0))
	Notes.delete_folder(campaign_id, folder, delete_notes)
	_folders_cache.erase(campaign_id)
	var cur := str(_filter["folder"])
	if str(_filter["campaign"]) == campaign_id and (cur == folder or cur.begins_with(folder + "/")):
		_filter["folder"] = _parent_folder(folder)
	_refresh_list()
	_sync_tree_selection()
	_sync_editor_with_disk()
	if count == 0:
		App.toast(tr("Folder deleted."))
	elif delete_notes:
		App.toast(tr("Folder and %d notes moved to the trash.") % count)
	else:
		App.toast(tr("Folder deleted, %d notes kept.") % count)


func _on_notes_dropped(ids: Array, key: String) -> void:
	var p := key_parts(key)
	if p["kind"] != "scope" and p["kind"] != "folder":
		return
	_move_notes(ids, str(p["campaign"]), str(p["folder"]))


func _move_notes(ids: Array, campaign_id: String, folder: String) -> void:
	_flush()
	var moved := NotesOps.move_notes(ids, campaign_id, folder)
	_refresh_list()
	_sync_editor_with_disk()
	var where := _scope_label(campaign_id) if folder.is_empty() else folder.get_file()
	if moved == 0:
		App.toast(tr("Nothing to move — the notes are already there."))
	elif moved == 1:
		App.toast(tr("1 note moved to “%s”.") % where, "success")
	else:
		App.toast(tr("%d notes moved to “%s”.") % [moved, where], "success")


func _on_folder_dropped(from_key: String, to_key: String) -> void:
	var a := key_parts(from_key)
	var b := key_parts(to_key)
	if a["kind"] != "folder" or (b["kind"] != "scope" and b["kind"] != "folder"):
		return
	_move_folder(str(a["campaign"]), str(a["folder"]), str(b["campaign"]), str(b["folder"]))


func _move_folder(campaign_id: String, folder: String, to_campaign: String, to_parent: String) -> void:
	_flush()
	var res := NotesOps.move_folder(campaign_id, folder, to_campaign, to_parent)
	if res.is_empty():
		App.toast(tr("A folder with that name already exists there."), "warning")
		return
	if not to_parent.is_empty():
		_tree.set_expanded(folder_key(to_campaign, to_parent), true, false)
	_tree.set_expanded(scope_key(to_campaign), true, false)
	_folder_moved(campaign_id, folder, to_campaign, res)
	App.toast(tr("Folder “%s” moved.") % folder.get_file(), "success")


func _tree_menu(key: String) -> void:
	var p := key_parts(key)
	var cid := str(p["campaign"])
	var folder := str(p["folder"])
	var items: Array = []
	match str(p["kind"]):
		"folder", "scope":
			items.append([tr("New note here"), "plus", func() -> void: _new_note()])
			items.append([tr("New folder here …"), "folder-plus", func() -> void: _new_folder(key)])
			if p["kind"] == "folder":
				items.append(null)
				items.append([tr("Rename …"), "pencil", func() -> void: _rename_folder(key)])
				if folder.contains("/"):
					items.append([tr("Move to the top level"), "arrow-up", func() -> void: _move_folder(cid, folder, cid, "")])
			items.append(null)
			items.append([tr("Show in Finder"), "folder-open", func() -> void:
				OS.shell_show_in_file_manager(Notes.folder_path(cid, folder))])
			if p["kind"] == "folder":
				items.append(null)
				items.append([tr("Delete folder …"), "trash-2", func() -> void: _delete_folder(key)])
		"all", "inbox":
			items.append([tr("New note"), "plus", func() -> void: _new_note()])
			items.append([tr("New folder …"), "folder-plus", func() -> void: _new_folder()])
		_:
			return
	UI.context_menu(self, items)


## Dialog: choose a folder (of any scope) for the given notes.
func _move_dialog(ids: Array) -> void:
	if ids.is_empty():
		return
	var places: Array = []                   # [label, [campaign, folder]]
	var selected: Variant = null
	var first: Dictionary = Notes.get_note(str(ids[0])) if ids.size() == 1 else {}
	var scopes: Array = [""]
	for c in Campaigns.list_campaigns():
		scopes.append(str(c["id"]))
	for cid: String in scopes:
		var root: Array = [cid, ""]
		places.append([_scope_label(cid), root])
		if not first.is_empty() and str(first["campaign"]) == cid and str(first.get("folder", "")).is_empty():
			selected = root
		for f in _folders_of(cid, {}):
			var value: Array = [cid, f]
			places.append(["    ".repeat(f.count("/") + 1) + f.get_file(), value])
			if not first.is_empty() and str(first["campaign"]) == cid and str(first.get("folder", "")) == f:
				selected = value
	var o := OptionButton.new()
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_fill(o, places, selected)
	var text := (tr("Move “%s” to:") % first["title"]) if ids.size() == 1 and not first.is_empty() else tr("Move %d notes to:") % ids.size()
	var hint := UI.muted(tr("Moving to another campaign also changes the campaign of the notes. Tip: you can drag notes onto a folder."), true)
	UI.dialog(self, tr("Move to folder"), UI.vbox([UI.paragraph(text), o, hint], 10), func() -> void:
		var v: Variant = UI.option_value(o)
		if v is Array:
			_move_notes(ids, str(v[0]), str(v[1])), tr("Move"), 440)

# ================================================================ filters / list

func _fill_filter_options() -> void:
	_loading = true
	var cid := str(_filter["campaign"])
	if cid != "*" and cid != "" and Campaigns.get_campaign(cid).is_empty() and not _folder_counts.has(cid + "|"):
		cid = "*"
		_filter["campaign"] = "*"
		_filter["folder"] = ""
	var types: Array = [[tr("All types"), ""]]
	for t: String in Notes.TYPES:
		types.append([Notes.type_label(t), t])
	_fill(_f_type, types, _filter["type"])
	var has_campaign := cid != "*" and cid != ""
	var sessions: Array = [[tr("All sessions"), ""]]
	if has_campaign:
		for s in Campaigns.list_sessions(cid):
			sessions.append([_session_label(s), s["id"]])
	_fill(_f_session, sessions, _filter["session"])
	_f_session.disabled = sessions.size() <= 1
	if str(UI.option_value(_f_session)) != str(_filter["session"]):
		_filter["session"] = ""
	var scenes: Array = [[tr("All scenes"), ""]]
	if has_campaign and not str(_filter["session"]).is_empty():
		for sc in Campaigns.list_scenes(cid, str(_filter["session"])):
			scenes.append([str(sc["title"]), sc["id"]])
	_fill(_f_scene, scenes, _filter["scene"])
	_f_scene.disabled = scenes.size() <= 1
	if str(UI.option_value(_f_scene)) != str(_filter["scene"]):
		_filter["scene"] = ""
	_f_links.expanded = has_campaign and sessions.size() > 1
	_loading = false


static func _session_label(s: Dictionary) -> String:
	var title := str(s.get("title", ""))
	return "S%02d – %s" % [Store.i(s.get("number", 0)), title] if not title.is_empty() else "Session %d" % Store.i(s.get("number", 0))


func _reset_filters() -> void:
	_filter = {"view": "all", "campaign": "*", "folder": "", "type": "", "session": "", "scene": "", "tags": [], "search": ""}
	_search.text = ""
	_fill_filter_options()
	_refresh_list()
	_sync_tree_selection()


func _filters_active() -> bool:
	return str(_filter["campaign"]) != "*" or not str(_filter["type"]).is_empty() or not str(_filter["session"]).is_empty() \
		or not str(_filter["scene"]).is_empty() or not (_filter["tags"] as Array).is_empty() or not str(_filter["search"]).is_empty() \
		or str(_filter["view"]) != "all"


func _apply_search() -> void:
	_filter["search"] = _search.text.strip_edges()
	_refresh_list()


func _queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_do_refresh.call_deferred()


func _do_refresh() -> void:
	_refresh_queued = false
	if not is_visible_in_tree():
		return
	_reindex()
	_refresh_list()
	_update_breadcrumb()
	_sync_editor_with_disk()
	if _current.is_empty() and _list.row_count() > 0 and _list.get_selected().is_empty():
		_auto_selecting = true                   # an automatic pick does not count as "seen" for new inbox notes
		_select(str(_first_row_id()), false)
		_auto_selecting = false


func _first_row_id() -> String:
	return str(_rows_cache[0]["id"]) if not _rows_cache.is_empty() else ""


func _matches(e: Dictionary, tokens: PackedStringArray) -> bool:
	if _filter["view"] == "inbox" and str(e["type"]) != "inbox":
		return false
	var cid := str(_filter["campaign"])
	if cid != "*" and str(e["campaign"]) != cid:
		return false
	var folder := str(_filter["folder"])
	if not folder.is_empty():
		var f := str(e.get("folder", ""))
		if f != folder and not f.begins_with(folder + "/"):
			return false
	if not str(_filter["type"]).is_empty() and str(e["type"]) != str(_filter["type"]):
		return false
	if not str(_filter["session"]).is_empty() and str(e["session"]) != str(_filter["session"]):
		return false
	if not str(_filter["scene"]).is_empty() and str(e["scene"]) != str(_filter["scene"]):
		return false
	var tags: Array = e.get("tags", [])
	for want in _filter["tags"]:
		var hit := false
		for t in tags:
			if str(t).to_lower() == str(want):
				hit = true
				break
		if not hit:
			return false
	if tokens.is_empty():
		return true
	var body := str((_bodies.get(e["id"], {}) as Dictionary).get("body", ""))
	for tok in tokens:
		if str(e["title"]).containsn(tok) or body.containsn(tok):
			continue
		var in_tag := false
		for t in tags:
			if str(t).containsn(tok.trim_prefix("#")):
				in_tag = true
				break
		if not in_tag:
			return false
	return true


func _refresh_list() -> void:
	var all := Notes.list_notes()                # sorted by title
	_rebuild_tree(all)
	var tokens := str(_filter["search"]).split(" ", false)
	var rows: Array[Dictionary] = []
	var tag_counts := {}
	var cid := str(_filter["campaign"])
	var folder := str(_filter["folder"])
	var show_scope := cid == "*"
	for e in all:
		var ecid := str(e["campaign"])
		var ef := str(e.get("folder", ""))
		if (cid == "*" or ecid == cid) and (folder.is_empty() or ef == folder or ef.begins_with(folder + "/")):
			for t in e.get("tags", []):
				var key := str(t).to_lower()
				if not key.is_empty():
					tag_counts[key] = int(tag_counts.get(key, 0)) + 1
		if _matches(e, tokens):
			var where := ef.replace("/", " › ")
			if show_scope:
				where = _scope_label(ecid) if where.is_empty() else _scope_label(ecid) + " › " + where
			rows.append({"id": e["id"], "title": e["title"], "type": e["type"], "mtime": int(e.get("mtime", 0)),
				"time": NotesOps.fmt_time(int(e.get("mtime", 0))), "tags": e.get("tags", []), "folder": ef, "folder_label": where,
				"flag": "conflict" if NotesSync.has_conflict(str(e["id"])) else ("new" if _is_new(str(e["id"])) else "")})
			if Wiki.is_page(e):
				var bd := Wiki.badge(e)
				rows.back()["badge"] = bd[0]
				rows.back()["icon"] = bd[1]
	_sort_rows(rows)
	var nested := Wiki.nest_rows(rows)             # places inside a region right below it, indented
	if not is_same(nested, rows):
		rows.clear()
		rows.assign(nested)
	_rows_cache = rows
	_list.set_rows(rows)
	if _list.get_selected() != str(_current.get("id", "")) or _list.get_selection().is_empty():
		_list.set_selected(str(_current.get("id", "")), false)
	_list_empty.visible = rows.is_empty()
	if rows.is_empty():
		var filtered := not all.is_empty()
		var inbox_view := str(_filter["view"]) == "inbox"
		var in_folder := not folder.is_empty() and tokens.is_empty() and str(_filter["type"]).is_empty() and (_filter["tags"] as Array).is_empty()
		if inbox_view:
			_empty_title.text = tr("Inbox is empty")
			_empty_text.text = tr("Notes you drop into the inbox folder of a sync target on the go land here.")
		elif in_folder:
			_empty_title.text = tr("Empty folder")
			_empty_text.text = tr("Create a note here or drag notes onto the folder.")
		elif filtered:
			_empty_title.text = tr("No matches")
			_empty_text.text = tr("No note matches the search and filters.")
		else:
			_empty_title.text = tr("No notes yet")
			_empty_text.text = tr("Keep ideas, NPCs, places and session prep as Markdown.")
		_empty_reset.visible = filtered and _filters_active() and not in_folder
		_empty_new.visible = not _empty_reset.visible
	_list.visible = not rows.is_empty()
	_total_notes = all.size()
	_update_count()
	_update_subtitle(all.size())
	_rebuild_tag_filter(tag_counts)


## Sort rows (given in title order) by the active column; ties keep the title order.
func _sort_rows(rows: Array[Dictionary]) -> void:
	if _sort == "title":
		if not _sort_asc:
			rows.reverse()
		return
	for i in rows.size():
		var r := rows[i]
		r["_i"] = i
		match _sort:
			"type":
				r["_k"] = Notes.type_label(str(r["type"])).to_lower()
			"folder":
				r["_k"] = "" if str(r["folder"]).is_empty() else str(r["folder_label"]).to_lower()
			"tags":
				r["_k"] = " ".join(PackedStringArray(r["tags"] as Array)).to_lower()
			_:
				r["_k"] = int(r["mtime"])
	var asc := _sort_asc
	var empty_last := _sort == "tags" or _sort == "folder"
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ka: Variant = a["_k"]
		var kb: Variant = b["_k"]
		if ka == kb:
			return a["_i"] < b["_i"]
		if empty_last and ka is String and ((ka as String).is_empty() or (kb as String).is_empty()):
			return (kb as String).is_empty()
		return ka < kb if asc else ka > kb)


func _update_count() -> void:
	var total := _total_notes
	var n := _rows_cache.size()
	var picked := _list.get_selection().size()
	if picked > 1:
		_count_label.text = tr("%d of %d selected") % [picked, n]
	elif n == total:
		_count_label.text = _n_notes(n)
	else:
		_count_label.text = tr("%d of %d") % [n, total]


func _n_notes(n: int) -> String:
	return tr("1 note") if n == 1 else tr("%d notes") % n


## Typed into the tag filter: every named tag that exists in the scope becomes an active filter.
func _filter_tags_from(text: String) -> void:
	var tags: Array = _filter["tags"]
	var changed := false
	for part in text.split(",", false):
		var key := part.strip_edges().trim_prefix("#").strip_edges().to_lower()
		if not key.is_empty() and _tag_counts.has(key) and not tags.has(key):
			tags.append(key)
			changed = true
	_f_tag_input.text = ""
	if changed:
		_refresh_list()


func _rebuild_tag_filter(counts: Dictionary) -> void:
	_tag_counts = counts.duplicate()
	var active: Array = _filter["tags"]
	for t in active:
		if not counts.has(t):
			counts[t] = 0
	var keys: Array = counts.keys()
	keys.sort_custom(func(a: String, b: String) -> bool:
		return counts[a] > counts[b] if counts[a] != counts[b] else a < b)
	var total := keys.size()
	if not _tags_expanded and total > TAGS_COLLAPSED:
		# collapsed: the most used tags, but never hide an active one
		var top: Array = keys.slice(0, TAGS_COLLAPSED)
		for t in active:
			if not top.has(t):
				top.append(t)
		keys = top
	elif keys.size() > 60:
		keys.resize(60)
	_f_tags_more.visible = total > TAGS_COLLAPSED
	_f_tags_more.text = tr("Show fewer") if _tags_expanded else tr("Show all %d tags") % total
	var sig := ",".join(PackedStringArray(keys)) + "|" + ",".join(PackedStringArray(active))
	if _f_tags.get_meta("sig", "") == sig:
		return
	_f_tags.set_meta("sig", sig)
	UI.clear(_f_tags)
	for t: String in keys:
		var chip := UI.chip("#" + _short(t, 20), active.has(t), func(on: bool) -> void:
			var tags: Array = _filter["tags"]
			if on and not tags.has(t):
				tags.append(t)
			elif not on:
				tags.erase(t)
			_refresh_list())
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chip.tooltip_text = "#%s · %s" % [t, _n_notes(int(counts[t]))]
		_f_tags.add_child(_pill(chip))
	_f_tags_section.visible = not keys.is_empty()


static func _short(text: String, max_len: int) -> String:
	return text if text.length() <= max_len else text.substr(0, max_len - 1) + "…"


## The theme's Chip background equals the Card surface, so chips would be invisible on the panes of
## this view: give them a visible pill.
static func _pill(b: Button) -> Button:
	b.add_theme_stylebox_override("normal", AppTheme.pill(AppTheme.SURFACE3, 12, Color.TRANSPARENT, 0, 10, 2))
	b.add_theme_stylebox_override("hover", AppTheme.pill(AppTheme.SURFACE3.lightened(0.1), 12, Color.TRANSPARENT, 0, 10, 2))
	b.add_theme_color_override("font_hover_color", AppTheme.TEXT)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


func _update_subtitle(total: int) -> void:
	var text := _n_notes(total)
	var last := ""
	for t in NotesSync.targets():
		if t["enabled"] and str(t.get("last_sync", "")) > last:
			last = str(t["last_sync"])
	if NotesSync.is_syncing():
		text += " · " + tr("syncing …")
	elif not last.is_empty():
		text += " · " + tr("last synced %s") % NotesOps.fmt_time(int(Time.get_unix_time_from_datetime_string(last)) - int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	_subtitle.text = text

# ================================================================ body index (search, snippets, previews, backlinks)

func _reindex() -> void:
	if _indexing:
		_index_again = true
		return
	var jobs: Array = []
	var alive := {}
	for e in Notes.list_notes():
		alive[e["id"]] = true
		var have: Dictionary = _bodies.get(e["id"], {})
		if have.is_empty() or int(have.get("mtime", -1)) != int(e.get("mtime", 0)):
			jobs.append([e["id"], e["path"], int(e.get("mtime", 0))])
	for id in _bodies.keys():
		if not alive.has(id):
			_bodies.erase(id)
	if jobs.is_empty():
		return
	if jobs.size() <= 12:
		_index_done(_read_bodies(jobs), false)
		return
	_indexing = true
	_index_task = WorkerThreadPool.add_task(func() -> void:
		_index_done.call_deferred(_read_bodies(jobs), true))


static func _read_bodies(jobs: Array) -> Dictionary:
	var out := {}
	for j: Array in jobs:
		var fa := FileAccess.open(str(j[1]), FileAccess.READ)
		if fa == null:
			continue
		var text := fa.get_as_text()
		fa.close()
		out[j[0]] = {"mtime": j[2], "body": str(Frontmatter.parse(text)["body"])}
	return out


func _index_done(result: Dictionary, threaded: bool) -> void:
	for id in result:
		_bodies[id] = result[id]
		_list.invalidate(str(id))
	if not threaded:
		return
	if _index_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_index_task)
		_index_task = -1
	_indexing = false
	if _index_again:
		_index_again = false
		_reindex()
	if not str(_filter["search"]).is_empty():
		_refresh_list()
	_update_backlinks()


## One-line preview for list rows (made lazily for visible rows, then cached).
func _snippet(id: String) -> String:
	var have: Dictionary = _bodies.get(id, {})
	if have.is_empty():
		return ""
	if not have.has("snippet"):
		have["snippet"] = _make_snippet(str(have["body"]))
	return have["snippet"]


## First lines for cards (lazy + cached like _snippet).
func _preview(id: String) -> String:
	var have: Dictionary = _bodies.get(id, {})
	if have.is_empty():
		return ""
	if not have.has("preview"):
		have["preview"] = _make_snippet(str(have["body"]), 420, "\n")
	return have["preview"]


## Preview of a note body: first lines of real content, without Markdown markers.
## (Markdown.summary keeps list dashes and skips tables, which reads badly in the list.)
static func _make_snippet(body: String, max_len: int = 110, joiner: String = " · ") -> String:
	var parts := PackedStringArray()
	var length := 0
	var in_code := false
	for line in body.split("\n"):
		var st := line.strip_edges()
		if st.begins_with("```"):
			in_code = not in_code
			continue
		if st.is_empty() or st.begins_with("---") or st.begins_with("#") or (st.begins_with("|") and st.replace("|", "").replace("-", "").replace(":", "").strip_edges().is_empty()):
			continue
		if st.begins_with("|"):
			var cells := PackedStringArray()
			for c in st.split("|", false):
				if not c.strip_edges().is_empty():
					cells.append(c.strip_edges())
			st = " · ".join(cells)
		while st.begins_with(">"):
			st = st.substr(1).strip_edges()
		if st.begins_with("[!"):                 # callout title ("[!gm] Only for you"): only its text counts
			continue
		for marker in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "- ", "* ", "+ "]:
			if st.begins_with(marker):
				st = st.substr(marker.length())
				break
		st = Markdown.plain_inline(st).strip_edges()
		if st.is_empty():
			continue
		parts.append(st)
		length += st.length() + 3
		if length >= max_len:
			break
	var out := joiner.join(parts) if not in_code or not parts.is_empty() else ""
	return out if out.length() <= max_len else out.substr(0, max_len - 1) + "…"


func _update_backlinks() -> void:
	UI.clear(_backlinks_flow)
	var title := str(_current.get("title", ""))
	var found := 0
	if not _current.is_empty() and not title.strip_edges().is_empty():
		for e in Notes.list_notes():
			if e["id"] == _current["id"]:
				continue
			if NotesOps.links_to(str((_bodies.get(e["id"], {}) as Dictionary).get("body", "")), title):
				var id := str(e["id"])
				var b := UI.button(_short(str(e["title"]), 40), "link", func() -> void: _select(id), "Chip", tr("Open note “%s”") % e["title"])
				b.icon = UI.icon("link", 13, AppTheme.MUTED)
				b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				_backlinks_flow.add_child(_pill(b))
				found += 1
				if found >= 30:
					break
	_backlinks_box.expanded = found > 0

# ================================================================ editor

func _show_editor(on: bool) -> void:
	var was := _editor_box.visible
	_editor_box.visible = on
	_empty_box.visible = not on
	if on and not was and is_visible_in_tree() and DisplayServer.get_name() != "headless":
		_editor_box.modulate.a = 0.0
		create_tween().tween_property(_editor_box, "modulate:a", 1.0, 0.15)


## A note that arrived in the inbox through a sync and was not opened yet.
func _is_new(id: String) -> bool:
	return NotesSync.has_method("is_inbox_new") and NotesSync.is_inbox_new(id)


func _close_editor() -> void:
	_current = {}
	_dirty = false
	_save_timer.stop()
	_show_editor(false)


func _select(id: String, scroll: bool = true) -> void:
	if id == str(_current.get("id", "")) and not id.is_empty():
		if _list.get_selection().size() <= 1:
			_list.set_selected(id, scroll)
		return
	_flush()
	var n: Dictionary = Notes.get_note(id)
	if n.is_empty():
		_close_editor()
		_list.set_selected("", false)
		return
	_load(n)
	if _list.get_selection().size() <= 1 or not _list.get_selection().has(id):
		_list.set_selected(id, scroll)


func _load(n: Dictionary) -> void:
	_loading = true
	_current = n
	_dirty = false
	_save_timer.stop()
	_title_edit.text = str(n["title"])
	if (Notes.TYPES as Array).has(str(n["type"])):
		UI.option_select(_type_opt, str(n["type"]))
	_visible_check.set_pressed_no_signal(bool(n.get("player_visible", false)))
	# relative image / attachment links resolve next to the note file; pictures go to its attachment folder
	_md.set_note(n)
	if _md.has_method("load_text"):
		_md.call("load_text", str(n["body"]))     # fresh document: no undo into the previous note
	else:
		_md.text = str(n["body"])
		var code: Variant = _md.get("_edit")
		if code is TextEdit:
			(code as TextEdit).clear_undo_history()
	_loading = false
	_bodies[n["id"]] = {"mtime": int(n.get("mtime", 0)), "body": str(n["body"])}
	if not _auto_selecting and _is_new(str(n["id"])):
		NotesSync.mark_inbox_seen.call_deferred(str(n["id"]))
	_fill_editor_links()
	_rebuild_tags()
	_update_banners()
	_update_backlinks()
	_update_status()
	_wiki.show_note(_current)
	_links_row.visible = not _wiki.visible
	_visible_check.visible = not _wiki.visible       # wiki pages: what the players know is set per campaign
	_show_editor(true)


func _fill_editor_links() -> void:
	if _current.is_empty():
		return
	_loading = true
	var cid := str(_current.get("campaign", ""))
	var camps: Array = [[I18n.t("No campaign##note assignment"), ""]]
	for c in Campaigns.list_campaigns():
		camps.append([str(c["name"]), c["id"]])
	if not cid.is_empty() and Campaigns.get_campaign(cid).is_empty():
		camps.append([tr("(deleted campaign)"), cid])
	_fill(_e_campaign, camps, cid)
	var sessions: Array = [[tr("No session"), ""]]
	if not cid.is_empty():
		for s in Campaigns.list_sessions(cid):
			sessions.append([_session_label(s), s["id"]])
	var sid := str(_current.get("session", ""))
	_fill(_e_session, sessions, sid)
	_e_session.disabled = sessions.size() <= 1
	var scenes: Array = [[tr("No scene"), ""]]
	if not cid.is_empty() and not sid.is_empty():
		for sc in Campaigns.list_scenes(cid, sid):
			scenes.append([str(sc["title"]), sc["id"]])
	_fill(_e_scene, scenes, str(_current.get("scene", "")))
	_e_scene.disabled = scenes.size() <= 1
	_loading = false


func _rebuild_tags() -> void:
	if _tag_input.get_parent() != null:
		_tag_input.get_parent().remove_child(_tag_input)
	UI.clear(_tag_flow)
	for t in _current.get("tags", []):
		var tag := str(t)
		var b := UI.button(_short(tag, 28) + "  ×", "", func() -> void:
			(_current["tags"] as Array).erase(t)
			_rebuild_tags()
			_mark_dirty(), "Chip", tr("Remove tag “%s”") % tag)
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_tag_flow.add_child(_pill(b))
	_tag_flow.add_child(_tag_input)


func _add_tags(text: String, refocus: bool) -> void:
	if _current.is_empty() or text.strip_edges().is_empty():
		return
	_tag_input.text = ""
	var tags: Array = _current["tags"]
	var added := false
	var used: Array = []
	for part in text.split(",", false):
		var tag := part.strip_edges().trim_prefix("#").strip_edges()
		if tag.is_empty():
			continue
		var exists := false
		for t in tags:
			if str(t).to_lower() == tag.to_lower():
				exists = true
		if not exists:
			tag = _known_spelling(tag)
			tags.append(tag)
			used.append(tag)
			added = true
	if added:
		TagSuggest.remember("notes", used)
		_rebuild_tags()
		_mark_dirty()
		if refocus:
			_tag_input.grab_focus.call_deferred()


## Every tag of the notes with the number of notes using it (first spelling wins).
func _all_note_tags() -> Dictionary:
	var out := {}
	var spelled := {}
	for e in Notes.list_notes():
		for t in e.get("tags", []):
			var tag := str(t).strip_edges()
			if tag.is_empty():
				continue
			var low := tag.to_lower()
			if not spelled.has(low):
				spelled[low] = tag
			out[spelled[low]] = int(out.get(spelled[low], 0)) + 1
	return out


## A new tag takes the spelling it already has on other notes ("Taverne", not "taverne").
func _known_spelling(tag: String) -> String:
	for t: String in _all_note_tags():
		if t.to_lower() == tag.to_lower():
			return t
	return tag


func _update_banners() -> void:
	_banner_inbox.expanded = not _current.is_empty() and str(_current.get("type", "")) == "inbox"
	var npc := NpcStore.get_npc(_linked_npc_id()) if not Wiki.is_page(_current) else {}   # a page has "Open NPC" in its wiki part
	if not npc.is_empty() and _banner_npc_label != null:
		var role := str(npc.get("occupation", "")).strip_edges()
		_banner_npc_label.text = tr("This note belongs to the NPC “%s”.") % str(npc.get("name", "")) + ("" if role.is_empty() else " (" + role + ")")
	_banner_npc.expanded = not npc.is_empty()
	_banner_conflict.expanded = not _current.is_empty() and NotesSync.has_conflict(str(_current.get("id", "")))
	_obsidian_btn.visible = NotesSync.has_folder_target()


func _update_status(saved: bool = false) -> void:
	if _current.is_empty():
		_status.text = ""
		return
	var rel := str(_current.get("path", "")).trim_prefix(App.workspace).trim_prefix("/")
	_status.text = "%s · %s" % [tr("Saved") if saved else tr("Modified %s") % NotesOps.fmt_time(int(_current.get("mtime", 0))), rel]
	_status.tooltip_text = str(_current.get("path", ""))


func _mark_dirty() -> void:
	if _loading or _current.is_empty():
		return
	_dirty = true
	_status.text = tr("Unsaved changes …")
	_save_timer.start()


func _on_body_changed(text: String) -> void:
	if _loading or _current.is_empty() or text == str(_current.get("body", "")):
		return
	_dirty = true
	_save_now()


## Write pending edits of the open note to disk immediately.
func _flush() -> void:
	if _current.is_empty():
		return
	_md.flush()
	if _dirty or _md.text != str(_current.get("body", "")):
		_save_now()


func _save_now() -> void:
	_save_timer.stop()
	if _current.is_empty():
		return
	_dirty = false
	if not Notes.has_note(str(_current["id"])) and not FileAccess.file_exists(str(_current.get("path", ""))):
		return                                   # deleted meanwhile – do not resurrect it
	if not FileAccess.file_exists(str(_current.get("path", ""))):
		# the file was moved into another folder since it was loaded: follow it instead of writing a copy
		var disk: Dictionary = Notes.get_note(str(_current["id"]))
		if not disk.is_empty():
			_current["path"] = disk["path"]
			_current["folder"] = disk.get("folder", "")
	var title := _title_edit.text.strip_edges()
	var old_title := str(_current["title"])
	_current["title"] = title if not title.is_empty() else I18n.t("Untitled##note")
	_current["body"] = _md.text
	var sent_body := str(_current["body"])
	_own_save = true
	var moved := NotesOps.save(_current)
	_own_save = false
	if moved:
		# notesimg: another notes root — pictures were copied along and the links re-pointed
		_md.set_note(_current)
		if str(_current["body"]) != sent_body:
			_loading = true
			_md.load_text(str(_current["body"]))
			_loading = false
	_bodies[_current["id"]] = {"mtime": int(_current.get("mtime", 0)), "body": str(_current["body"])}
	_update_status(true)
	_refresh_list()
	_list.invalidate(str(_current["id"]))
	if old_title != str(_current["title"]):
		_update_backlinks()


## Reload the open note if its file changed outside the editor (sync, moves, other views).
func _sync_editor_with_disk() -> void:
	if _current.is_empty():
		return
	var id := str(_current["id"])
	if not Notes.has_note(id):
		_close_editor()
		return
	if _dirty or _md.text != str(_current.get("body", "")):
		return                                   # the user's unsaved edits win
	var n: Dictionary = Notes.get_note(id)
	if n.is_empty():
		return
	var same := true
	for k in ["title", "type", "campaign", "session", "scene", "tags", "player_visible", "body", "extra"]:
		if n.get(k) != _current.get(k):
			same = false
			break
	if same:
		# only its place or time stamp changed: keep the editor (caret, undo) as it is
		_current["mtime"] = n.get("mtime", 0)
		if str(n.get("path", "")) != str(_current.get("path", "")):
			_current["path"] = n.get("path", "")
			_current["folder"] = n.get("folder", "")
			_md.set_note(_current)
			_update_status()
		_update_banners()
		return
	_load(n)


func _on_notes_changed(_id: String) -> void:
	if _own_save:
		return
	if _id.is_empty():
		_folders_cache.clear()                   # rescan: folders may have been made outside the app
	_queue_refresh()


func _on_campaigns_changed(kind: String, _id: String) -> void:
	if kind == "player" or kind == "character" or not is_visible_in_tree():
		return
	_fill_filter_options()
	_fill_editor_links()
	_queue_refresh()

# ================================================================ note actions

## Text at the end of the open note (wiki: a section only for the GM), caret in the editor.
func _append_text(text: String) -> void:
	if _current.is_empty():
		return
	_md.flush()
	var body := _md.text.rstrip("\n ")
	_md.load_text((body + "\n" if not body.is_empty() else "") + text.lstrip("\n"))
	_dirty = true
	_save_now()
	_md.focus_editor()


## The world a new wiki page goes into: of the open page, the campaign filter or the campaign in use.
func _wiki_world() -> Dictionary:
	if not _current.is_empty() and Wiki.is_page(_current):
		return Wiki.get_world(Wiki.world_id_of(_current))
	for cid: String in [str(_filter["campaign"]), str(_current.get("campaign", "")), AppLinks.context_campaign()]:
		if not cid.is_empty() and cid != "*" and not Campaigns.get_campaign(cid).is_empty():
			return Wiki.world_of(cid)
	var all := Wiki.worlds()
	return all[0] if not all.is_empty() else Wiki.create_world(tr("My world"))


func _new_wiki_page_menu() -> void:
	var w := _wiki_world()
	var items: Array = []
	for k: Array in Wiki.kinds(str(w["id"])):
		var key := str(k[0])
		items.append([Wiki.kind_label(str(w["id"]), key), str(k[2]), func() -> void: _new_wiki_page(str(w["id"]), key)])
	UI.context_menu(self, items)


func _new_wiki_page(wid: String, kind_key: String) -> void:
	UI.prompt(self, tr("New %s") % Wiki.kind_label(wid, kind_key), tr("Name"), "", func(title: String) -> void:
		_flush()
		var n := Wiki.new_page(wid, kind_key, title)
		if not n.is_empty():
			open({"note_id": str(n["id"])})
			_title_edit.grab_focus.call_deferred())


func _new_note(opts: Dictionary = {}) -> void:
	_flush()
	var campaign := str(opts.get("campaign", ""))
	var session := str(opts.get("session", ""))
	var scene := str(opts.get("scene", ""))
	var folder := Notes.clean_folder(str(opts.get("folder", "")))
	if not opts.has("campaign"):
		var fc := str(_filter["campaign"])
		if fc != "*":
			campaign = fc
			session = str(_filter["session"])
			scene = str(_filter["scene"])
			folder = str(_filter["folder"])
		elif not _current.is_empty():
			campaign = str(_current.get("campaign", ""))
	var type := str(_filter["type"]) if not str(_filter["type"]).is_empty() else "note"
	if _filter["view"] == "inbox":
		type = "inbox"
	elif type == "note" and not scene.is_empty():
		type = "scene"
	elif type == "note" and not session.is_empty():
		type = "session"
	var title := str(opts.get("title", ""))
	if title.is_empty():
		title = tr("New note")
	var tags: Array = (_filter["tags"] as Array).duplicate()
	_own_save = true
	var n := Notes.create_note(campaign, title, {"type": type, "session": session, "scene": scene, "tags": tags, "folder": folder})
	_own_save = false
	if not str(_filter["search"]).is_empty():
		_search.text = ""
		_filter["search"] = ""
	_refresh_list()
	_select(str(n["id"]))
	_title_edit.grab_focus()
	_title_edit.select_all()


func _delete(id: String) -> void:
	_delete_notes([id])


func _delete_notes(ids: Array) -> void:
	if ids.is_empty():
		return
	var text := (tr("“%s” will be moved to the trash.") % _title_of(str(ids[0]))) if ids.size() == 1 else tr("%d notes will be moved to the trash.") % ids.size()
	UI.confirm(self, tr("Delete note") if ids.size() == 1 else tr("Delete notes"), text, func() -> void:
		for id_v in ids:
			var id := str(id_v)
			if str(_current.get("id", "")) == id:
				_close_editor()
			Notes.delete_note(id)
		App.toast(tr("Note deleted.") if ids.size() == 1 else tr("%d notes deleted.") % ids.size()), tr("Delete"))


func _title_of(id: String) -> String:
	if str(_current.get("id", "")) == id:
		return str(_current["title"])
	for r in _rows_cache:
		if r["id"] == id:
			return str(r["title"])
	return ""


func _path_of(id: String) -> String:
	if str(_current.get("id", "")) == id:
		return str(_current.get("path", ""))
	for e in Notes.list_notes():
		if e["id"] == id:
			return str(e["path"])
	return ""


func _row_menu(id: String) -> void:
	if id.is_empty():
		return
	var picked := _list.get_selection()
	if picked.size() > 1 and picked.has(id):
		UI.context_menu(self, [
			[tr("Move %d notes to a folder …") % picked.size(), "folder", func() -> void: _move_dialog(picked)],
			[tr("Export as Markdown …"), "upload", func() -> void: _export(picked)],
			[tr("Clean up formatting …"), "wand-sparkles", func() -> void: _clean_formatting(picked)],
			null,
			[tr("Delete %d notes") % picked.size(), "trash-2", func() -> void: _delete_notes(picked)],
		])
		return
	var items: Array = []
	var is_inbox := false
	for e in Notes.list_notes():
		if e["id"] == id:
			is_inbox = str(e["type"]) == "inbox"
	if str(_current.get("id", "")) == id:
		is_inbox = str(_current.get("type", "")) == "inbox"
	items.append([tr("Move to folder …"), "folder", func() -> void: _move_dialog([id])])
	items.append([tr("Assign …") if is_inbox else tr("Assign to campaign / session …"), "inbox", func() -> void: _assign_dialog(id)])
	items.append([tr("Duplicate"), "copy", func() -> void:
		_flush()
		var copy := NotesOps.duplicate_note(id)
		if not copy.is_empty():
			_select(str(copy["id"]))])
	items.append(null)
	if NotesSync.has_folder_target():
		items.append([tr("Open in Obsidian"), "external-link", func() -> void: _open_in_obsidian(id)])
	items.append([tr("Show in Finder"), "folder-open", func() -> void:
		_flush()
		var p := _path_of(id)
		if not p.is_empty():
			OS.shell_show_in_file_manager(p)])
	items.append([tr("Export as Markdown …"), "upload", func() -> void: _export([id])])
	items.append([tr("Clean up formatting …"), "wand-sparkles", func() -> void: _clean_formatting([id])])
	if NotesSync.has_conflict(id):
		items.append([tr("Resolve sync conflict …"), "triangle-alert", func() -> void: _resolve_conflict(id)])
	items.append(null)
	items.append([tr("Delete"), "trash-2", func() -> void: _delete(id)])
	UI.context_menu(self, items)


func _header_menu() -> void:
	UI.context_menu(self, [
		[tr("Export the listed notes as Markdown …"), "upload", func() -> void:
			var ids: Array = []
			for r in _rows_cache:
				ids.append(r["id"])
			_export(ids)],
		[tr("Clean up formatting of the listed notes …"), "wand-sparkles", func() -> void:
			var ids: Array = []
			for r in _rows_cache:
				ids.append(r["id"])
			_clean_formatting(ids)],
		[tr("Clean up unused pictures …"), "image", func() -> void: clean_up_pictures(str(_target_place()["campaign"]))],
		[tr("Show the notes folder in Finder"), "folder-open", func() -> void:
			var place := _target_place()
			OS.shell_show_in_file_manager(Notes.folder_path(str(place["campaign"]), str(place["folder"])))],
		null,
		[tr("Re-read notes from disk"), "refresh-cw", func() -> void:
			_flush()
			Notes.rescan()
			App.toast(tr("Notes re-read."))],
	])


# ================================================================ pictures (notesimg, wave 9)

## Pictures dropped from Finder onto the open note's editor are inserted there (anything else: library import).
func handle_files_dropped(files: PackedStringArray) -> bool:
	if _current.is_empty() or not _editor_box.is_visible_in_tree():
		return false
	var pos := get_global_mouse_position()
	if not _editor_box.get_global_rect().has_point(pos):
		return false
	return _md.drop_files(files, pos)


## "Clean up unused pictures": lists the files of the attachment folder of a notes root that no note uses (all
## notes of all roots are checked, on a worker thread) and moves them to the trash after confirmation.
func clean_up_pictures(campaign_id: String) -> void:
	_flush()
	var input := Notes.unused_scan_input(campaign_id)
	var wr: WeakRef = weakref(self)
	Store.spawn(func() -> void:
		var unused := Notes.find_unused_attachments(input)
		var me: Object = wr.get_ref()
		if me != null:
			me.call_deferred("_confirm_clean_up", campaign_id, unused), "unused pictures")


func _confirm_clean_up(campaign_id: String, unused: PackedStringArray) -> void:
	if unused.is_empty():
		App.toast(tr("No unused pictures in “%s”.") % _scope_label(campaign_id))
		return
	var list := ItemList.new()
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	list.custom_minimum_size = UI.sv(440, 220)
	list.select_mode = ItemList.SELECT_MULTI
	var total := 0
	for p in unused:
		var fa := FileAccess.open(p, FileAccess.READ)
		var size := fa.get_length() if fa != null else 0
		total += size
		list.add_item("%s   (%s)" % [p.get_file(), String.humanize_size(size)], UI.icon("image", 16, AppTheme.MUTED))
		list.set_item_tooltip(list.item_count - 1, p)
	var text := (tr("1 picture in the attachment folder of “%s” is not used by any note.") % _scope_label(campaign_id)) if unused.size() == 1 \
		else tr("%d pictures in the attachment folder of “%s” are not used by any note.") % [unused.size(), _scope_label(campaign_id)]
	var where := (tr("It goes to the trash (%s); notes are not changed.") if unused.size() == 1 else tr("They go to the trash (%s); notes are not changed.")) % String.humanize_size(total)
	list.custom_minimum_size.y = clampf(unused.size() * UI.s(28) + UI.s(10), UI.s(44), UI.s(220))
	var info := UI.paragraph(text + " " + where)
	info.custom_minimum_size.x = UI.s(440)
	var dlg := UI.dialog(self, tr("Clean up unused pictures"), UI.vbox([info, list], 10), func() -> void:
		var n := Notes.trash_attachments(unused)
		App.toast((tr("1 picture moved to the trash.") if n == 1 else tr("%d pictures moved to the trash.") % n), "success"), tr("Move to trash"), 480)
	dlg.get_ok_button().theme_type_variation = "Danger"


func _export(ids: Array) -> void:
	if ids.is_empty():
		App.toast(tr("No notes to export."), "warning")
		return
	_flush()
	UI.pick_file(self, func(dir: String) -> void:
		var r := NotesOps.export_markdown(ids, dir)          # notesimg: pictures come along (attachments/)
		var text := tr("%d Markdown file(s) exported.") % int(r["notes"])
		if int(r["images"]) > 0:
			text += " " + (tr("1 picture copied.") if int(r["images"]) == 1 else tr("%d pictures copied.") % int(r["images"]))
		App.toast(text, "success"),
		"dir", [], tr("Choose export folder"))


## "Clean up formatting": literal HTML tags (<b>, <i>, <br> …, e.g. from an older Notion sync) become Markdown,
## a duplicated first heading / placeholder title is repaired. Code is never touched; a backup copy is kept.
func _clean_formatting(ids: Array) -> void:
	if ids.is_empty():
		return
	_flush()
	var todo := NotesOps.formatting_candidates(ids)
	if todo.is_empty():
		App.toast(tr("The formatting is already clean.") if ids.size() == 1 else tr("The formatting of all %d notes is already clean.") % ids.size())
		return
	var text := (tr("Literal formatting tags such as <b> or <br> in “%s” become normal formatting; a heading that repeats the title is removed. Code stays untouched. A backup copy is kept in notes/.backup.") % _title_of(str(todo[0]))) if todo.size() == 1 \
		else tr("%d notes contain literal formatting tags such as <b> or <br> (or a heading that repeats the title). They become normal formatting; code stays untouched. Backup copies are kept in notes/.backup.") % todo.size()
	UI.confirm(self, tr("Clean up formatting"), text, func() -> void:
		var res := NotesOps.clean_formatting(todo)
		_queue_refresh()
		if int(res["changed"]) > 0:
			App.toast((tr("Formatting cleaned up in %d note.") if int(res["changed"]) == 1 else tr("Formatting cleaned up in %d notes.")) % int(res["changed"]), "success")
		else:
			App.toast(tr("Nothing was changed."), "warning"), tr("Clean up"))


func _open_in_obsidian(id: String) -> void:
	if id.is_empty():
		return
	var path := NotesSync.remote_file_path(id)
	if path.is_empty() or not FileAccess.file_exists(path):
		App.toast(tr("This note is not in a sync folder yet. Sync first."), "warning")
		return
	if not NotesSync.in_obsidian_vault(path):
		App.toast(tr("The sync folder is not an Obsidian vault – showing the file in Finder."))
		OS.shell_show_in_file_manager(path)
		return
	OS.shell_open(NotesSync.obsidian_uri(path))


func _assign_dialog(id: String) -> void:
	if id.is_empty():
		return
	_flush()
	var n: Dictionary = Notes.get_note(id)
	if n.is_empty():
		return
	var sel := {"campaign": str(n["campaign"]), "session": str(n["session"]), "scene": str(n["scene"]),
		"type": "note" if str(n["type"]) == "inbox" else str(n["type"])}
	if str(sel["campaign"]).is_empty() and str(_filter["campaign"]) != "*":
		sel["campaign"] = str(_filter["campaign"])
	var o_camp := OptionButton.new()
	var o_sess := OptionButton.new()
	var o_scene := OptionButton.new()
	var o_type := OptionButton.new()
	for o: OptionButton in [o_camp, o_sess, o_scene, o_type]:
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var fill := func() -> void:
		var camps: Array = [[tr("No campaign (general note)"), ""]]
		for c in Campaigns.list_campaigns():
			camps.append([str(c["name"]), c["id"]])
		_fill(o_camp, camps, sel["campaign"])
		var sessions: Array = [[tr("No session"), ""]]
		if not str(sel["campaign"]).is_empty():
			for s in Campaigns.list_sessions(str(sel["campaign"])):
				sessions.append([_session_label(s), s["id"]])
		_fill(o_sess, sessions, sel["session"])
		o_sess.disabled = sessions.size() <= 1
		var scenes: Array = [[tr("No scene"), ""]]
		if not str(sel["session"]).is_empty():
			for sc in Campaigns.list_scenes(str(sel["campaign"]), str(sel["session"])):
				scenes.append([str(sc["title"]), sc["id"]])
		_fill(o_scene, scenes, sel["scene"])
		o_scene.disabled = scenes.size() <= 1
	var types: Array = []
	for t: String in Notes.TYPES:
		if t != "inbox":
			types.append([Notes.type_label(t), t])
	_fill(o_type, types, sel["type"])
	fill.call()
	o_camp.item_selected.connect(func(_i: int) -> void:
		sel["campaign"] = str(UI.option_value(o_camp))
		sel["session"] = ""
		sel["scene"] = ""
		fill.call())
	o_sess.item_selected.connect(func(_i: int) -> void:
		sel["session"] = str(UI.option_value(o_sess))
		sel["scene"] = ""
		if not str(sel["session"]).is_empty() and str(UI.option_value(o_type)) == "note":
			UI.option_select(o_type, "session")
		fill.call())
	o_scene.item_selected.connect(func(_i: int) -> void:
		sel["scene"] = str(UI.option_value(o_scene))
		if not str(sel["scene"]).is_empty() and str(UI.option_value(o_type)) in ["note", "session"]:
			UI.option_select(o_type, "scene"))
	var content := UI.vbox([
		UI.muted(tr("Assign “%s” to a campaign, session or scene. The file moves into the notes folder of the campaign.") % n["title"], true),
		UI.form_row(tr("Campaign"), o_camp), UI.form_row(tr("Session"), o_sess), UI.form_row(tr("Scene"), o_scene), UI.form_row(tr("Type"), o_type),
	], 10)
	UI.dialog(self, tr("Assign note"), content, func() -> void:
		_apply_assign(id, str(sel["campaign"]), str(sel["session"]), str(sel["scene"]), str(UI.option_value(o_type))), tr("Assign"), 460)


func _apply_assign(id: String, campaign: String, session: String, scene: String, type: String) -> void:
	_flush()
	var was_current := str(_current.get("id", "")) == id
	_own_save = true
	var n := NotesOps.assign(id, campaign, session, scene, type)
	_own_save = false
	if n.is_empty():
		return
	if was_current:
		_load(n)
	_refresh_list()
	App.toast(tr("Note assigned: %s") % _scope_label(campaign), "success")


func _on_link(meta: String) -> void:
	if meta.begins_with(NotionMd.USER_LINK):
		# notesgap-fix: the lossless form of a Notion person mention ([@Name](notion-user:<id>)) has nothing to open
		App.toast(tr("A person mentioned in Notion – the sync keeps it as the same mention there."), "info")
		return
	if not meta.begins_with("note:"):
		if meta.contains("://") or meta.to_lower().begins_with("mailto:"):
			UI.open_link(meta)
		return
	var target := NotesOps.link_title(meta.substr(5))
	if target.is_empty():
		return
	_flush()
	var campaign := str(_current.get("campaign", ""))
	var id := NotesOps.find_by_title(target, campaign)
	if id.is_empty():
		_own_save = true
		var n := Notes.create_note(campaign, target, {"folder": str(_current.get("folder", ""))})
		_own_save = false
		id = str(n["id"])
		_refresh_list()
		App.toast(tr("Note “%s” created.") % target)
	if _list.index_of(id) < 0:
		_reset_filters()
	_select(id)


func _resolve_conflict(note_id: String) -> void:
	for c in NotesSync.conflicts():
		if c["note_id"] == note_id:
			_flush()
			SyncConflictDialog.open(self, str(c["target_id"]), note_id)
			return
	App.toast(tr("There is no open conflict for this note."))

# ================================================================ sync feedback

func _on_sync_started() -> void:
	_flush()
	_update_sync_ui()


func _on_sync_finished(_result: Dictionary) -> void:
	_update_sync_ui()
	_queue_refresh()


func _on_conflicts_changed() -> void:
	_update_sync_ui()
	if is_visible_in_tree():
		_refresh_list()
		_update_banners()


func _update_sync_ui() -> void:
	var busy := NotesSync.is_syncing()
	_sync_btn.disabled = busy
	_sync_btn.text = tr("Syncing …") if busy else tr("Sync")
	_sync_btn.visible = not NotesSync.targets().is_empty()
	var conflicts := NotesSync.conflicts().size()
	if conflicts > 0:
		_targets_btn.text = tr("1 conflict") if conflicts == 1 else tr("%d conflicts") % conflicts
		_targets_btn.icon = UI.icon("triangle-alert", 16, AppTheme.WARNING)
	else:
		_targets_btn.text = tr("Sync targets")
		_targets_btn.icon = UI.icon("cloud", 16)
	_update_subtitle(Notes.list_notes().size())
	if not _current.is_empty():
		_update_banners()


## The handle on the right edge of the pinned sidebar: drag = width, double-click = as wide as the longest name.
class SideHandle:
	extends Control
	signal dragged(dx: float)
	signal released
	signal fit_requested
	var _down := false
	var _over := false

	func _init() -> void:
		custom_minimum_size.x = UI.s(6)
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_HSIZE
		mouse_entered.connect(func() -> void:
			_over = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_over = false
			queue_redraw())

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				_down = false
				fit_requested.emit()
			elif mb.pressed:
				_down = true
			elif _down:
				_down = false
				released.emit()
			queue_redraw()
			accept_event()
		elif event is InputEventMouseMotion and _down:
			dragged.emit((event as InputEventMouseMotion).relative.x)
			accept_event()

	func _draw() -> void:
		if _over or _down:
			var x := size.x * 0.5
			draw_line(Vector2(x, UI.s(8)), Vector2(x, size.y - UI.s(8)), Color(AppTheme.ACCENT, 0.7 if _down else 0.45), maxf(1.0, UI.s(2)))
