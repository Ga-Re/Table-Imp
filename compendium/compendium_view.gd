extends Control
## View "compendium": browse the cached rules compendium (spells, monsters, species, classes ...)
## of all attached sources, with type tabs, quick filters and dedicated detail renderers, plus the
## source manager (installed sources, translation packs, preset gallery, custom sources).
## Navigation args: {entry_id} | {query, type} | {tab = "sources"}.

const Render := preload("res://compendium/compendium_render.gd")
const Norm := preload("res://compendium/compendium_normalize.gd")
const TrDialog := preload("res://compendium/comp_tr_dialog.gd")

const MAX_ROWS := 6000
const RECOMMENDED := "open5e-srd-2024"
const CR_STEPS := [["0", 0.0], ["1/8", 0.125], ["1/4", 0.25], ["1/2", 0.5], ["1", 1.0], ["2", 2.0], ["3", 3.0], ["4", 4.0],
	["5", 5.0], ["6", 6.0], ["7", 7.0], ["8", 8.0], ["9", 9.0], ["10", 10.0], ["11", 11.0], ["12", 12.0], ["13", 13.0],
	["14", 14.0], ["15", 15.0], ["16", 16.0], ["17", 17.0], ["18", 18.0], ["19", 19.0], ["20", 20.0], ["21", 21.0],
	["22", 22.0], ["23", 23.0], ["24", 24.0], ["25", 25.0], ["26", 26.0], ["27", 27.0], ["28", 28.0], ["29", 29.0], ["30", 30.0]]
## Shorter pill captions so the type row fits one line at the default window width.
## English catalog keys, translated at display (I18n.t).
const TYPE_SHORT := {"magic_item": "Magic items##short", "item": "Equipment"}
const SIZE_RANK := {"tiny": 1, "small": 2, "medium": 3, "large": 4, "huge": 5, "gargantuan": 6}
## Unmatched entries listed in a pack card at most.
const UNMATCHED_LIMIT := 400
const LABEL_W := 150                 # label column of the custom source form
## Languages of source content: [English name (catalog key), code]. Other codes show upper-case.
const CONTENT_LANGUAGES := [["English", "en"], ["German", "de"], ["French", "fr"], ["Spanish", "es"], ["Italian", "it"],
	["Portuguese", "pt"], ["Dutch", "nl"], ["Polish", "pl"], ["Russian", "ru"], ["Japanese", "ja"], ["Chinese", "zh"]]

# ---- state
var _mode := "browse"                 # "browse" | "sources"
var _system := ""
var _source := ""
var _type := ""                       # "" = all types
var _query := ""
var _fav_only := false
var _sort_num := false
var _filters: Dictionary = {}         # type -> {key: value}
var _selected_id := ""
var _entry: Dictionary = {}
var _tab_types: Array[String] = []
var _building := false
var _list_dirty := true
var _struct_dirty := true
var _sources_dirty := true
var _pending_args: Dictionary = {}
var _lib_items: Dictionary = {}       # entry id -> library item id created in this session
var _src_widgets: Dictionary = {}     # source id -> {bar: ProgressBar, label: Label}
var _tr_offers: Array[Dictionary] = []  # official translation packs of the repository (for "Update" on installed cards)
var _tr_offers_asked := false         # the repository was asked (or is being asked); reset when it could not be read
var _show_original: Dictionary = {}   # entry id -> true: show the untranslated text (session only)
var _entry_sig := ""                 # translation state the shown entry was built with (see _entry_signature)

# ---- nodes
var _tabs: AppTabs
var _first_run: Control
var _not_loaded: Control
var _not_loaded_box: VBoxContainer
var _browse: Control
var _sources_panel: Control
var _sources_box: VBoxContainer
var _system_opt_box: HBoxContainer
var _search: LineEdit
var _fav_chip: Button
var _type_row: HFlowContainer
var _type_buttons: Dictionary = {}      # type -> Button (Chip)
var _fonts: Dictionary = {}             # RichTextLabel font overrides (see _rich_fonts)
var _filter_row: HFlowContainer
var _tree: Tree
var _count_label: Label
var _list_empty: Control
var _list_empty_box: VBoxContainer
var _detail_empty: Control
var _detail: VBoxContainer
var _title: Label
var _subtitle: Label
var _fav_btn: Button
var _actions: HFlowContainer
var _text: RichTextLabel
var _detail_scroll: ScrollContainer
var _stat_head: VBoxContainer          # monster value tiles + ability row (real controls)
var _attribution: Label
var _tr_line: Label                   # translated entry: "Translation: <pack> (<licence>)", never cut off
var _tr_attribution: Label            # translated entry: the pack's attribution (two lines, whole text in the tooltip)
var _sync_bar: PanelContainer
var _sync_fold: Collapsible            # animated wrapper of the sync bar
var _filter_fold: Collapsible          # animated wrapper of the quick filter row
var _sync_label: Label
var _sync_progress: ProgressBar
var _search_timer: Timer
var _star: Texture2D
var _star_off: Texture2D


func _ready() -> void:
	_star = UI.icon("star", 14, AppTheme.ACCENT)
	_star_off = UI.icon("star", 16, AppTheme.MUTED)
	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = 0.18
	_search_timer.timeout.connect(_apply_search)
	add_child(_search_timer)

	_tabs = AppTabs.new()
	_tabs.add_tab("browse", tr("Compendium"), "book-open")
	_tabs.add_tab("sources", tr("Sources"), "database")
	_tabs.tab_selected.connect(func(key: String) -> void:
		if key != _mode:
			_toggle_sources())
	var header := UI.header(tr("Compendium"), [], tr("Rulebooks from external, freely licensed sources – loaded once, available offline"))

	_first_run = _build_first_run()
	_not_loaded_box = UI.vbox([], 10)
	_not_loaded_box.alignment = BoxContainer.ALIGNMENT_CENTER
	var nl_center := CenterContainer.new()
	nl_center.add_child(_not_loaded_box)
	_not_loaded = UI.expand(nl_center)
	_browse = _build_browse()
	_sources_panel = _build_sources_panel()
	_sync_bar = _build_sync_bar()
	_sync_fold = UI.collapsible(_sync_bar, false)

	var page := UI.vbox([header, _tabs, _first_run, _not_loaded, _browse, _sources_panel, _sync_fold], 12)
	add_child(UI.full_rect(UI.margin(page, AppDesign.view_margin(20))))

	Compendium.changed.connect(_on_compendium_changed)
	Compendium.sync_progress.connect(_on_sync_progress)
	Compendium.sync_finished.connect(_on_sync_finished)
	App.setting_changed.connect(func(key: String) -> void:
		if key == "campaigns_selection":       # distances of a translated entry follow the campaign's units
			_refresh_if_needed.call_deferred())
	visibility_changed.connect(_refresh_if_needed)
	_refresh_if_needed()


func open(args: Dictionary) -> void:
	_pending_args = args.duplicate()
	if str(args.get("tab", "")) == "sources":
		_mode = "sources"
		_sources_dirty = true
	elif args.has("entry_id") or args.has("query") or args.has("type"):
		_mode = "browse"
	_struct_dirty = true
	_refresh_if_needed.call_deferred()


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not (event is InputEventKey) or not event.pressed:
		return
	var e := event as InputEventKey
	if (e.meta_pressed or e.ctrl_pressed) and e.keycode == KEY_F and _browse.visible:
		_search.grab_focus()
		_search.select_all()
		accept_event()

# ================================================================ refresh plumbing

func _on_compendium_changed() -> void:
	# a translation pack was switched / added / updated / removed: show the selected entry again
	_drop_stale_entry()
	_struct_dirty = true
	_list_dirty = true
	_sources_dirty = true
	_refresh_if_needed.call_deferred()


func _refresh_if_needed() -> void:
	if not is_visible_in_tree():
		return
	_update_mode()
	if _browse.visible and _drop_stale_entry() and not _list_dirty and not _struct_dirty:
		_show_entry(_selected_id)          # e.g. another campaign (units) while the view was hidden
	if _sources_panel.visible and _sources_dirty:
		_sources_dirty = false
		_rebuild_sources()
	if _browse.visible:
		if _struct_dirty:
			_struct_dirty = false
			_rebuild_selectors()
			_list_dirty = true
		if not _pending_args.is_empty():
			_apply_args()
		if _list_dirty:
			_list_dirty = false
			_refresh_list()
	_update_sync_bar()


func _update_mode() -> void:
	var has_sources := not Compendium.sources().is_empty()
	var has_rows := Compendium.count() > 0
	var show_sources := _mode == "sources"
	_sources_panel.visible = show_sources
	_first_run.visible = not show_sources and not has_sources
	_not_loaded.visible = not show_sources and has_sources and not has_rows
	_browse.visible = not show_sources and has_rows
	_tabs.select(_mode)
	if _not_loaded.visible:
		_rebuild_not_loaded()


func _toggle_sources() -> void:
	_mode = "browse" if _mode == "sources" else "sources"
	_sources_dirty = true
	_struct_dirty = true
	_refresh_if_needed()


func _apply_args() -> void:
	var args := _pending_args
	_pending_args = {}
	if args.has("entry_id"):
		var row := Compendium.get_row(str(args["entry_id"]))
		if row.is_empty():
			App.toast(tr("This entry is not (or no longer) in the compendium."), "warning")
			return
		_system = ""
		_source = ""
		_query = ""
		_fav_only = false
		_search.text = ""
		_fav_chip.set_pressed_no_signal(false)
		_set_type(str(row["type"]))
		_rebuild_selectors()
		_selected_id = str(row["id"])
		_list_dirty = true
		_show_entry(_selected_id)
		return
	if args.has("type"):
		_set_type(str(args["type"]))
	if args.has("query"):
		_query = str(args["query"])
		_search.text = _query
	_list_dirty = true

# ================================================================ first run / not loaded states

func _build_first_run() -> Control:
	var v := UI.vbox([], 12)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(UI.icon_rect("book-open", 48, AppTheme.FAINT))
	var t := UI.h2(tr("Your compendium is still empty"))
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var text := UI.label(tr("Table Imp does not ship any rules text itself. Spells, monsters, species, classes and rules come from external, freely licensed sources that you connect here – for 5E as well as for other systems. The content is downloaded once, stored in your workspace and is then available without an internet connection."), "Muted")
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size.x = UI.s(520)
	v.add_child(text)
	var rec := UI.primary(tr("Add and load SRD 5.2"), "cloud-download", func() -> void: _add_preset(RECOMMENDED))
	rec.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(rec)
	var note := UI.label(tr("Recommended · 5E (2024) compatible · about 1,800 entries · CC-BY-4.0 license · English content"), "Small")
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(note)
	var more := UI.button(tr("Browse other sources"), "database", _toggle_sources, "Flat")
	more.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(more)
	var c := CenterContainer.new()
	c.add_child(v)
	return UI.expand(c)


func _rebuild_not_loaded() -> void:
	UI.clear(_not_loaded_box)
	var syncing := Compendium.is_syncing()
	var pending: Array[Dictionary] = []
	var disabled := 0
	for s in Compendium.sources():
		if not bool(s["enabled"]):
			disabled += 1
		elif not bool(s["installed"]):
			pending.append(s)
	_not_loaded_box.add_child(UI.icon_rect("cloud-download" if not syncing else "hourglass", 44, AppTheme.FAINT))
	var title := tr("Loading content …") if syncing else (tr("Sources are not loaded yet") if not pending.is_empty() else tr("All sources are disabled"))
	var t := UI.h2(title)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_not_loaded_box.add_child(t)
	var msg := tr("This takes a moment the first time. After that everything is available offline.")
	if not syncing:
		msg = tr("Download the content of your sources once – after that it is available offline.") if not pending.is_empty() \
			else tr("Enable at least one source in the source manager.")
	var m := UI.label(msg, "Muted")
	m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	m.custom_minimum_size.x = UI.s(420)
	_not_loaded_box.add_child(m)
	for s in pending:
		if not str(s["error"]).is_empty() and not syncing:
			var err := UI.label("%s: %s" % [s["name"], s["error"]], "Small")
			err.add_theme_color_override("font_color", AppTheme.DANGER)
			err.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			err.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			err.custom_minimum_size.x = UI.s(420)
			_not_loaded_box.add_child(err)
	if not syncing and not pending.is_empty():
		var b := UI.primary(tr("Load now"), "cloud-download", func() -> void:
			for s in pending:
				_sync(str(s["id"])))
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_not_loaded_box.add_child(b)
	var more := UI.button(tr("Manage sources"), "database", _toggle_sources, "Flat")
	more.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_not_loaded_box.add_child(more)

# ================================================================ browse UI

func _build_browse() -> Control:
	_system_opt_box = UI.hbox([], 8)
	_search = UI.search_box(tr("Search … (⌘F)"), func(_t: String) -> void: _search_timer.start())
	_search.text_submitted.connect(func(_t: String) -> void:
		_search_timer.stop()
		_apply_search())
	_search.gui_input.connect(_on_search_key)
	_fav_chip = UI.chip(tr("Favorites"), false, func(on: bool) -> void:
		_fav_only = on
		_refresh_list())
	_fav_chip.icon = _star
	var toolbar := UI.hbox([_system_opt_box, _search, _fav_chip], 8)

	# type selector: wrapping pills instead of a TabBar (12 types with counts never fit one row)
	_type_row = UI.flow([], 6)

	_filter_row = UI.flow([], 8)
	_filter_fold = UI.collapsible(_filter_row, false)

	_tree = Tree.new()
	_tree.columns = 2
	_tree.hide_root = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.allow_rmb_select = true
	_tree.column_titles_visible = false
	_tree.set_column_expand(0, true)
	_tree.set_column_expand(1, true)
	_tree.set_column_expand_ratio(0, 4)
	_tree.set_column_expand_ratio(1, 5)
	_tree.add_theme_constant_override("item_margin", UI.s(2))
	_tree.set_column_clip_content(0, true)
	_tree.set_column_clip_content(1, true)
	_tree.set_column_custom_minimum_width(0, UI.s(150))
	_tree.item_selected.connect(_on_tree_selected)
	_tree.item_mouse_selected.connect(_on_tree_mouse)
	UI.expand(_tree)
	_count_label = UI.label("", "Small")
	_list_empty_box = UI.vbox([], 8)
	_list_empty_box.alignment = BoxContainer.ALIGNMENT_CENTER
	var le_center := CenterContainer.new()
	le_center.add_child(_list_empty_box)
	_list_empty = UI.expand(le_center)
	_list_empty.visible = false
	var left := UI.vbox([_tree, _list_empty, _count_label], 6)
	left.custom_minimum_size.x = UI.s(320)

	# detail pane
	_detail_empty = UI.empty_state("book-open", tr("Select an entry"), tr("Pick an entry on the left to see its details, stat block and actions."))
	_title = UI.h1("")
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED    # entry names are rule content
	_fav_btn = UI.icon_button("star", tr("Add to favorites"), _toggle_favorite, 18)
	_subtitle = UI.muted("")
	_actions = UI.flow([], 8)
	_text = _rich()
	_text.selection_enabled = true
	_text.context_menu_enabled = true
	_text.fit_content = true
	_text.scroll_active = false
	_stat_head = UI.vbox([], 6)
	_stat_head.visible = false
	_detail_scroll = UI.scroll(UI.margin(UI.vbox([_stat_head, _text], 10), 0, 0, 2))
	(_detail_scroll.get_child(0) as MarginContainer).add_theme_constant_override("margin_right", UI.s(12))
	_attribution = UI.label("", "Small")
	_attribution.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_attribution.max_lines_visible = 2
	_attribution.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_attribution.mouse_filter = Control.MOUSE_FILTER_STOP
	_attribution.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# the translation pack's licence asks for its attribution next to its text: its own lines, so the (long) source
	# attribution can never push it out of sight
	_tr_line = UI.label("", "Small")
	_tr_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tr_line.mouse_filter = Control.MOUSE_FILTER_STOP
	_tr_line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tr_attribution = UI.label("", "Small")
	_tr_attribution.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tr_attribution.max_lines_visible = 2
	_tr_attribution.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_tr_attribution.mouse_filter = Control.MOUSE_FILTER_STOP
	_tr_attribution.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var foot := UI.vbox([_tr_line, _tr_attribution, _attribution], 2)
	_detail = UI.vbox([UI.hbox([_title, _fav_btn]), _subtitle, _actions, UI.sep(), _detail_scroll, foot], 8)
	_detail.visible = false
	UI.expand(_detail)
	var right_stack := UI.vbox([_detail_empty, _detail], 0)
	var right := UI.panel(right_stack, "Card")
	right.custom_minimum_size.x = UI.s(360)
	UI.expand(right)

	var split := UI.hsplit(left, right, 480)
	return UI.expand(UI.vbox([toolbar, _type_row, _filter_fold, split], 8))


func _rich() -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.focus_mode = Control.FOCUS_CLICK
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.meta_clicked.connect(_on_meta_clicked)
	var fonts := _rich_fonts()
	for key: String in fonts:
		r.add_theme_font_override(key, fonts[key])
	return r


## Bold / italic faces for rich text. The theme's SystemFont weight and italic flags are not honoured
## by the system font lookup on macOS (everything renders regular), so the stat block hierarchy
## would be lost; synthesize the faces from the default font instead.
func _rich_fonts() -> Dictionary:
	if _fonts.is_empty():
		var base := ThemeDB.get_project_theme().default_font if ThemeDB.get_project_theme() != null else null
		if base == null:
			base = get_theme_default_font()
		var slant := Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO)
		var bold := FontVariation.new()
		bold.base_font = base
		bold.variation_embolden = 0.55
		var italic := FontVariation.new()
		italic.base_font = base
		italic.variation_transform = slant
		var bold_italic := FontVariation.new()
		bold_italic.base_font = base
		bold_italic.variation_embolden = 0.55
		bold_italic.variation_transform = slant
		_fonts = {"bold_font": bold, "italics_font": italic, "bold_italics_font": bold_italic}
	return _fonts


func _on_meta_clicked(meta: Variant) -> void:
	var url := str(meta)
	if DiceTray.handle_meta(meta):   # dice (wave 7): stat-block roll links
		return
	if url.begins_with("http://") or url.begins_with("https://"):
		OS.shell_open(url)
	elif url.begins_with("note:"):
		App.navigate("notes", {"query": url.substr(5)})


## Keyboard flow from the search box: Down jumps into the result list, Escape clears the search.
func _on_search_key(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed:
		return
	if e.keycode == KEY_DOWN and _tree.visible and _tree.get_root() != null and _tree.get_root().get_first_child() != null:
		_search_timer.stop()
		_apply_search()
		var it := _tree.get_selected() if _tree.get_selected() != null else _tree.get_root().get_first_child()
		_tree.grab_focus()
		it.select(0)
		_tree.scroll_to_item(it)
		_search.accept_event()
	elif e.keycode == KEY_ESCAPE and not _search.text.is_empty():
		_search.text = ""
		_search_timer.stop()
		_apply_search()
		_search.accept_event()


func _scope() -> Dictionary:
	var o := {}
	if not _system.is_empty():
		o["system"] = _system
	if not _source.is_empty():
		o["source"] = _source
	return o


## System / source selectors and type tabs (rebuilt when sources or cached data change).
func _rebuild_selectors() -> void:
	_building = true
	UI.clear(_system_opt_box)
	var systems := Compendium.systems()
	var sys_keys := {}
	var sys_items: Array = [[tr("All systems"), ""]]
	for s in systems:
		if int(s["count"]) > 0:
			sys_items.append([str(s["label"]), str(s["key"])])
			sys_keys[str(s["key"])] = true
	if not sys_keys.has(_system):
		_system = ""
	var src_items: Array = [[tr("All sources"), ""]]
	var src_ok := false
	for s in Compendium.sources():
		if not bool(s["enabled"]) or not bool(s["installed"]):
			continue
		if not _system.is_empty() and str(s["system"]) != _system:
			continue
		src_items.append([str(s["name"]), str(s["id"])])
		if str(s["id"]) == _source:
			src_ok = true
	if not src_ok:
		_source = ""
	if sys_items.size() > 2:
		var so := UI.option(sys_items, _system, func(v: Variant) -> void:
			_system = str(v)
			_source = ""
			_struct_dirty = true
			_refresh_if_needed())
		so.tooltip_text = tr("Rules system")
		so.custom_minimum_size.x = UI.s(190)
		_system_opt_box.add_child(so)
	elif sys_items.size() == 2:
		var badge := UI.label(str(sys_items[1][0]), "Accent")
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_system_opt_box.add_child(badge)
	if src_items.size() > 2:
		var sro := UI.option(src_items, _source, func(v: Variant) -> void:
			_source = str(v)
			_struct_dirty = true
			_refresh_if_needed())
		sro.tooltip_text = tr("Source")
		sro.custom_minimum_size.x = UI.s(190)
		sro.clip_text = true
		_system_opt_box.add_child(sro)

	# type tabs with counts
	var counts := Compendium.type_counts(_scope())
	var types: Array[String] = [""]
	for t: String in Compendium.TYPES:
		types.append(t)
	for t: String in counts:
		if not types.has(t):
			types.append(t)
	_tab_types = types
	var total := 0
	for t: String in counts:
		total += int(counts[t])
	if not _type.is_empty() and int(counts.get(_type, 0)) == 0:
		_type = ""
	UI.clear(_type_row)
	_type_buttons.clear()
	for t in types:
		var n := total if t.is_empty() else int(counts.get(t, 0))
		if n == 0 and not t.is_empty():
			continue
		var full := tr("All") if t.is_empty() else Compendium.type_label(t, true)
		var chip := UI.chip("%s  %d" % [I18n.t(str(TYPE_SHORT[t])) if TYPE_SHORT.has(t) else full, n], t == _type,
			func(_on: bool) -> void: _select_type(t))
		chip.tooltip_text = (tr("%s: %d entry") if n == 1 else tr("%s: %d entries")) % [full, n]
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_type_row.add_child(chip)
		_type_buttons[t] = chip
	_building = false
	_rebuild_filters()


func _sync_type_buttons() -> void:
	for t: String in _type_buttons:
		(_type_buttons[t] as Button).set_pressed_no_signal(t == _type)


func _set_type(type: String) -> void:
	_type = type if _type_buttons.has(type) or _type_buttons.is_empty() else ""
	_sync_type_buttons()
	_rebuild_filters()


## Type pill clicked (also used by drivers/tests): switch the list to one type ("" = all).
func _select_type(type: String) -> void:
	if _building:
		return
	_set_type(type)
	_refresh_list()


func _f(key: String, default: Variant = "") -> Variant:
	return (_filters.get(_type, {}) as Dictionary).get(key, default)


func _set_f(key: String, value: Variant) -> void:
	if not _filters.has(_type):
		_filters[_type] = {}
	(_filters[_type] as Dictionary)[key] = value
	_refresh_list()


## Option button over the distinct values of a facet tag ("school:", "type:" ...).
## `rank` (value -> order) sorts by a natural order (rarity, size) instead of alphabetically.
func _facet_option(all_label: String, prefix: String, key: String, labeler: Callable = Callable(), numeric: bool = false, rank: Dictionary = {}) -> OptionButton:
	var values := Array(Compendium.tag_values(prefix, [_type], _scope()))
	if numeric:
		values.sort_custom(func(a: String, b: String) -> bool: return a.to_float() < b.to_float())
	elif not rank.is_empty():
		values.sort_custom(func(a: String, b: String) -> bool:
			var ra := int(rank.get(a, 99))
			var rb := int(rank.get(b, 99))
			return ra < rb if ra != rb else a < b)
	var items: Array = [[all_label, ""]]
	for v: String in values:
		items.append([str(labeler.call(v)) if labeler.is_valid() else Norm.cap(v), v])
	if not values.has(str(_f(key))):
		(_filters.get(_type, {}) as Dictionary).erase(key)
	var o := UI.option(items, str(_f(key)), func(v: Variant) -> void: _set_f(key, str(v)))
	o.visible = values.size() > 1 or not str(_f(key)).is_empty()
	return o


func _filter_chip(text: String, key: String) -> Button:
	return UI.chip(text, bool(_f(key, false)), func(on: bool) -> void: _set_f(key, on))


func _rebuild_filters() -> void:
	var nodes: Array = []
	var sort_label := ""
	match _type:
		"spell":
			nodes.append(_facet_option(tr("All levels"), "level:", "level", func(v: String) -> String:
				return tr("Cantrip") if v == "0" else I18n.t("Level %s##spell") % v, true))
			nodes.append(_facet_option(tr("All schools"), "school:", "school", func(v: String) -> String: return Norm.cap(Norm.school_label(v))))
			nodes.append(_facet_option(tr("All classes"), "class:", "class"))
			nodes.append(_facet_option(tr("All traditions"), "tradition:", "tradition"))
			if not Compendium.search("", ["spell"], 1, _with_tags(["concentration"])).is_empty():
				nodes.append(_filter_chip(tr("Concentration"), "concentration"))
			if not Compendium.search("", ["spell"], 1, _with_tags(["ritual"])).is_empty():
				nodes.append(_filter_chip(tr("Ritual"), "ritual"))
			sort_label = tr("Sort by level")
		"monster":
			var lo_items: Array = [[tr("CR from …"), -1.0]]
			var hi_items: Array = [[tr("CR up to …"), -1.0]]
			for c: Array in CR_STEPS:
				lo_items.append([tr("from CR %s") % c[0], c[1]])
				hi_items.append([tr("up to CR %s") % c[0], c[1]])
			nodes.append(UI.option(lo_items, float(_f("cr_min", -1.0)), func(v: Variant) -> void: _set_f("cr_min", float(v))))
			nodes.append(UI.option(hi_items, float(_f("cr_max", -1.0)), func(v: Variant) -> void: _set_f("cr_max", float(v))))
			nodes.append(_facet_option(tr("All types"), "type:", "type", func(v: String) -> String: return Norm.creature_type_label(v)))
			nodes.append(_facet_option(tr("All sizes"), "size:", "size", func(v: String) -> String: return Norm.cap(Norm.size_label(v)), false, SIZE_RANK))
			sort_label = tr("Sort by CR")
		"magic_item":
			nodes.append(_facet_option(tr("All rarities"), "rarity:", "rarity", func(v: String) -> String: return Norm.rarity_label(v), false, Norm.RARITY_RANK))
			nodes.append(_facet_option(tr("All categories"), "category:", "category", func(v: String) -> String: return Norm.cap(Norm.item_category_label(v))))
			if not Compendium.search("", ["magic_item"], 1, _with_tags(["attunement"])).is_empty():
				nodes.append(_filter_chip(tr("Attunement"), "attunement"))
			sort_label = tr("Sort by rarity")
		"item":
			nodes.append(_facet_option(tr("All categories"), "category:", "category", func(v: String) -> String: return Norm.cap(Norm.item_category_label(v))))
		"feat":
			nodes.append(_facet_option(tr("All categories"), "feat:", "feat", func(v: String) -> String: return Norm.feat_category_label(v)))
		"subclass":
			nodes.append(_facet_option(tr("All classes"), "class:", "class"))
		"rule":
			nodes.append(_facet_option(tr("All chapters"), "ruleset:", "ruleset"))
	var any := not sort_label.is_empty()
	for n: Control in nodes:
		any = any or n.visible
	if not any:
		# nothing to filter for this type: fold the row away (its old content fades out with it)
		for n: Control in nodes:
			n.free()
		_filter_fold.expanded = false
		return
	UI.clear(_filter_row)
	for n: Control in nodes:
		_filter_row.add_child(n)
	if not sort_label.is_empty():
		_filter_row.add_child(UI.chip(sort_label, _sort_num, func(on: bool) -> void:
			_sort_num = on
			_refresh_list()))
	_filter_row.add_child(UI.button(tr("Reset filters"), "x", func() -> void:
		_filters.erase(_type)
		_sort_num = false
		_rebuild_filters()
		_refresh_list(), "Flat"))
	_filter_fold.expanded = true


func _with_tags(tags: Array) -> Dictionary:
	var o := _scope()
	o["tags"] = tags
	return o


func _search_opts() -> Dictionary:
	var o := _scope()
	var tags: Array = []
	for facet: String in ["level", "school", "class", "tradition", "type", "size", "rarity", "category", "feat", "ruleset"]:
		var v := str(_f(facet))
		if not v.is_empty():
			tags.append("%s:%s" % [facet, v])
	for flag: String in ["concentration", "ritual", "attunement"]:
		if bool(_f(flag, false)):
			tags.append(flag)
	if not tags.is_empty():
		o["tags"] = tags
	if _type == "monster":
		if float(_f("cr_min", -1.0)) >= 0.0:
			o["num_min"] = float(_f("cr_min", -1.0))
		if float(_f("cr_max", -1.0)) >= 0.0:
			o["num_max"] = float(_f("cr_max", -1.0))
	if _fav_only:
		o["favorites"] = true
	if _sort_num and _type in ["spell", "monster", "magic_item"]:
		o["sort"] = "num"
	return o


func _apply_search() -> void:
	var q := _search.text.strip_edges()
	if q == _query:
		return
	_query = q
	_refresh_list()


func _refresh_list() -> void:
	if not _browse.visible:
		_list_dirty = true
		return
	var types: Array = [] if _type.is_empty() else [_type]
	var rows := Compendium.search(_query, types, 0, _search_opts())
	var total := rows.size()
	_tree.clear()
	var root := _tree.create_item()
	var show_type := _type.is_empty()
	var selected: TreeItem = null
	var n := mini(total, MAX_ROWS)
	for i in n:
		var row := rows[i]
		var it := _tree.create_item(root)
		var id := str(row["id"])
		it.set_text(0, str(row["name"]))
		it.set_metadata(0, id)
		if Compendium.is_favorite(id):
			it.set_icon(0, _star)
		var summary := str(row["summary"])
		if show_type:
			summary = Compendium.type_label(str(row["type"])) + (" · " + summary if not summary.is_empty() else "")
		it.set_text(1, summary)
		it.set_custom_color(1, AppTheme.MUTED)
		var en := str(row.get("name_en", row["name"]))
		it.set_tooltip_text(0, str(row["name"]) if en == str(row["name"]) else "%s\n%s" % [row["name"], en])
		it.set_tooltip_text(1, summary)
		if id == _selected_id:
			selected = it
	if selected != null:
		_building = true
		selected.select(0)
		_building = false
		_tree.scroll_to_item.call_deferred(selected, true)
	var label := (tr("%d entry") if total == 1 else tr("%d entries")) % total
	if total > n:
		label = tr("%d entries · showing the first %d – narrow them down with search or filters") % [total, n]
	elif total == 0:
		if _query.is_empty():
			label = tr("No matches among your favorites") if _fav_only else tr("No matches")
		else:
			label = (tr("No matches for “%s” among your favorites") if _fav_only else tr("No matches for “%s”")) % _query
	_count_label.text = label
	_tree.visible = total > 0
	_list_empty.visible = total == 0
	if total == 0:
		_rebuild_list_empty()
	# keep the detail pane in sync with the cache (entry may have been re-normalized or removed)
	if not _selected_id.is_empty():
		if Compendium.get_row(_selected_id).is_empty():
			_show_entry("")
		elif _entry.is_empty():
			_show_entry(_selected_id)


## Empty list: say why and offer the way out (clear search / favorites / quick filters).
func _rebuild_list_empty() -> void:
	UI.clear(_list_empty_box)
	var has_filters := not (_filters.get(_type, {}) as Dictionary).is_empty()
	_list_empty_box.add_child(UI.icon_rect("star" if _fav_only and _query.is_empty() and not has_filters else "search", 36, AppTheme.FAINT))
	var title := UI.h3(tr("No favorites yet") if _fav_only and _query.is_empty() and not has_filters else tr("No matches"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_list_empty_box.add_child(title)
	var hint := tr("Mark entries with the star to find them here quickly.")
	if not _query.is_empty():
		hint = (tr("Nothing found for “%s”.") % _query) if _type.is_empty() else tr("Nothing found for “%s” in %s.") % [_query, Compendium.type_label(_type, true)]
		if _fav_only:
			hint += " " + tr("Only favorites are searched.")
	elif has_filters:
		hint = tr("No entry matches this combination of filters.")
	var m := UI.label(hint, "Muted")
	m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	m.custom_minimum_size.x = UI.s(260)
	_list_empty_box.add_child(m)
	if not _query.is_empty() or has_filters or _fav_only:
		var b := UI.button(tr("Reset search and filters"), "x", _reset_search)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_list_empty_box.add_child(b)


func _reset_search() -> void:
	_query = ""
	_search.text = ""
	_fav_only = false
	_fav_chip.set_pressed_no_signal(false)
	_filters.erase(_type)
	_sort_num = false
	_rebuild_filters()
	_refresh_list()


func _on_tree_selected() -> void:
	if _building:
		return
	var it := _tree.get_selected()
	if it != null:
		_show_entry(str(it.get_metadata(0)))


func _on_tree_mouse(_pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_RIGHT:
		return
	var it := _tree.get_selected()
	if it == null:
		return
	var id := str(it.get_metadata(0))
	var fav := Compendium.is_favorite(id)
	var items: Array = [
		[tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: _set_favorite(id, not fav)],
		[tr("Copy as Markdown"), "copy", func() -> void: _copy_markdown(id)],
	]
	var row := Compendium.get_row(id)
	if str(row.get("type", "")) == "monster":
		items.append(null)
		items.append([tr("Add to library as enemy"), "skull", func() -> void: _add_to_library(id)])
	UI.context_menu(self, items)

# ================================================================ detail pane

## What the shown entry depends on besides its id: translated or not, original text or not, which pack in
## which version, and the campaign whose units the distances use.
func _entry_signature(id: String) -> String:
	if id.is_empty():
		return ""
	var stamp := Compendium.translation_stamp(id)
	if stamp.is_empty() or _show_original.has(id):
		return "-" if stamp.is_empty() else "original"
	return "%s|%s" % [stamp, CompTranslations.current_campaign()]


## Forget the shown entry when its translation state changed (the list refresh shows it again). True if dropped.
func _drop_stale_entry() -> bool:
	if _selected_id.is_empty() or _entry.is_empty() or _entry_signature(_selected_id) == _entry_sig:
		return false
	_entry = {}
	return true


func _show_entry(id: String) -> void:
	_selected_id = id
	_entry = Compendium.get_entry(id, {"original": _show_original.has(id)}) if not id.is_empty() else {}
	_entry_sig = _entry_signature(id)
	var has := not _entry.is_empty()
	_detail.visible = has
	_detail_empty.visible = not has
	if not has:
		return
	var src := Compendium.get_source(str(_entry.get("source", "")))
	var type := str(_entry.get("type", ""))
	_title.text = str(_entry.get("name", ""))
	_title.tooltip_text = _title.text
	_subtitle.text = Render.subtitle(_entry, Compendium.type_label(type), src)
	if not str(src.get("system", "")).is_empty():
		_subtitle.text += " · " + Compendium.system_label(str(src["system"]))
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_update_fav_button()
	UI.clear(_actions)
	if type == "monster":
		if not _lib_items.has(id):
			var known := Compendium.library_item_for(id)
			if not known.is_empty():
				_lib_items[id] = known
		var lib := get_node_or_null("/root/Library")
		if _lib_items.has(id) and lib != null and bool(lib.call("has_item", str(_lib_items[id]))):
			_actions.add_child(UI.button(tr("Open in library"), "library", func() -> void: App.navigate("library", {"kind": "creature", "item_id": _lib_items[id]})))
		else:
			_lib_items.erase(id)
			_actions.add_child(UI.primary(tr("Add to library as enemy"), "skull", func() -> void: _add_to_library(id)))
		if enemies_available():
			# enemiestab (wave 9): the bestiary is the people view's Enemies tab
			_actions.add_child(UI.button(tr("Open in Enemies"), "swords", func() -> void: App.navigate("people", {"tab": "enemies", "entry_id": id}), "",
				tr("Show this monster in the bestiary (Players & characters → Enemies)")))
	_actions.add_child(UI.button(tr("Copy"), "copy", func() -> void: _copy_markdown(id), "", tr("Copy the entry to the clipboard as Markdown")))
	var url := str(_entry.get("url", ""))
	if url.begins_with("http"):
		_actions.add_child(UI.button(tr("Source"), "external-link", func() -> void: OS.shell_open(url), "", tr("Open the entry at its source: %s") % url))
	var translated := Compendium.is_translated(id)
	if translated:
		var orig := _show_original.has(id)
		var b := UI.button(language_name(_tr_language(id)) if orig else tr("Original"), "globe", func() -> void: _toggle_original(id), "",
			tr("Show the translation") if orig else tr("Show the text of the source (English)"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_actions.add_child(b)
	_build_stat_head()
	_text.text = Render.bbcode(_entry, src, false)
	_detail_scroll.scroll_vertical = 0
	var attr := str(src.get("attribution", ""))
	var lic := str(src.get("license", _entry.get("license", "")))
	_attribution.text = ("%s · %s" % [lic, attr]) if not attr.is_empty() else lic
	_attribution.tooltip_text = attr
	_attribution.visible = not _attribution.text.is_empty()
	# translated entry: pack + licence always in full, the pack's attribution below it (the whole text in the tooltip)
	var trd := Render.tr_of(_entry)
	var tl := Render.translation_line(_entry)
	var ta := str(trd.get("attribution", "")).strip_edges()
	var tip := tl + ("\n\n" + ta if not ta.is_empty() else "")
	if not str(trd.get("license_url", "")).is_empty():
		tip += "\n" + str(trd["license_url"])
	_tr_line.text = tl
	_tr_line.tooltip_text = tip
	_tr_line.visible = not tl.is_empty()
	_tr_attribution.text = ta.replace("\n", " ")
	_tr_attribution.tooltip_text = tip
	_tr_attribution.visible = not tl.is_empty() and not ta.is_empty()


## Language of the pack that translates an entry ("" if none).
func _tr_language(id: String) -> String:
	var row := Compendium.get_row(id)
	var hit := CompTranslations.lookup(str(row.get("system", "")), str(row.get("type", "")), str(row.get("name_en", "")))
	for h in CompTranslations.packs():
		if str(h["id"]) == str(hit.get("pack", "")):
			return str(h["language"])
	return ""


## Detail pane: switch between the translation and the source text of an entry (session only).
func _toggle_original(id: String) -> void:
	if _show_original.has(id):
		_show_original.erase(id)
	else:
		_show_original[id] = true
	if id == _selected_id:
		_show_entry(id)


## Monster head as controls: kind line, value tiles (AC, HP, initiative, CR) and the ability row.
func _build_stat_head() -> void:
	UI.clear(_stat_head)
	_stat_head.visible = str(_entry.get("type", "")) == "monster"
	if not _stat_head.visible:
		return
	var d: Dictionary = _entry.get("data", {}) if _entry.get("data") is Dictionary else {}
	var mh := Render.monster_head(d, _entry)
	if not str(mh["kind_line"]).is_empty():
		var kind := UI.label(str(mh["kind_line"]), "Muted")
		kind.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # may be a translation pack's type line (rules text)
		kind.add_theme_font_override("font", _rich_fonts()["italics_font"])
		kind.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_stat_head.add_child(kind)
	var tiles := UI.hbox([], 6)
	for t: Dictionary in mh["tiles"]:
		var value := UI.label(str(t["value"]), "H2")
		value.add_theme_font_override("font", _rich_fonts()["bold_font"])
		var cap := _tile_label(str(t["caption"]).to_upper(), "Small")
		cap.set_meta("full", str(t["caption"]).to_upper())
		cap.set_meta("short", str(t.get("short", t["caption"])).to_upper())
		cap.tooltip_text = str(t["caption"])
		var box := UI.vbox([cap, _center(value)], 0)
		if not str(t["detail"]).is_empty():
			box.add_child(_tile_label(str(t["detail"]), "Small"))
		var tile_pc := _tile(box, AppTheme.SURFACE3)
		if t["key"] == "init":   # dice (wave 7): click rolls initiative
			DiceTray.make_clickable(tile_pc, {"k": "init", "b": Store.i(d.get("init_bonus", 0)), "w": str(_entry.get("name", ""))}, tr("Roll initiative"))
		tiles.add_child(tile_pc)
	_stat_head.add_child(tiles)
	tiles.resized.connect(_fit_tile_captions.bind(tiles))
	_fit_tile_captions(tiles)
	var abilities: Array = mh["abilities"]
	if abilities.is_empty():
		return
	var row := UI.hbox([], 6)
	for a: Dictionary in abilities:
		var name := UI.label(str(a["label"]), "Small")
		name.add_theme_color_override("font_color", AppTheme.ACCENT)
		name.add_theme_font_override("font", _rich_fonts()["bold_font"])
		var score := UI.label("%d" % int(a["score"]), "H3")
		var mod := UI.label("(%s)" % Norm.signed(int(a["mod"])), "Muted")
		var line := UI.hbox([score, mod], 4)
		line.alignment = BoxContainer.ALIGNMENT_CENTER
		var box := UI.vbox([_center(name), line], 0)
		if bool(mh["with_saves"]):
			var save := UI.label(I18n.t("Save %s##throw") % Norm.signed(int(a["save"])), "Small")
			if bool(a["proficient"]):
				save.add_theme_color_override("font_color", AppTheme.TEXT)
				save.add_theme_font_override("font", _rich_fonts()["bold_font"])
				save.tooltip_text = tr("Proficient saving throw")
				save.mouse_filter = Control.MOUSE_FILTER_STOP
			box.add_child(_center(save))
		var ab_pc := _tile(box, AppTheme.SURFACE)
		# dice (wave 7): click rolls the ability check
		DiceTray.make_clickable(ab_pc, {"k": "check", "b": int(a["mod"]), "ab": Norm.ABILITIES[row.get_child_count()], "w": str(_entry.get("name", ""))})
		row.add_child(ab_pc)
	_stat_head.add_child(row)


## Narrow detail pane: switch the tile captions to their short forms instead of cutting them off.
func _fit_tile_captions(tiles: Control) -> void:
	var narrow := tiles.size.x > 0.0 and tiles.size.x < float(UI.s(128) * maxi(1, tiles.get_child_count()))
	for l in tiles.find_children("*", "Label", true, false):
		if l.has_meta("full"):
			var want := str(l.get_meta("short" if narrow else "full"))
			if (l as Label).text != want:
				(l as Label).text = want


func _center(l: Label) -> Label:
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


## Centered small label that may shrink (ellipsis + tooltip) so tiles never force the pane wider.
func _tile_label(text: String, variation: String) -> Label:
	var l := _center(UI.label(text, variation))
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.tooltip_text = text
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	return l


func _tile(content: Control, bg: Color) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(bg, 6, Color.TRANSPARENT, 0, 8, 6))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(content)
	return p


func _update_fav_button() -> void:
	var fav := Compendium.is_favorite(_selected_id)
	_fav_btn.icon = UI.icon("star", 18, AppTheme.ACCENT) if fav else _star_off
	_fav_btn.tooltip_text = tr("Remove from favorites") if fav else tr("Add to favorites")


func _toggle_favorite() -> void:
	if not _selected_id.is_empty():
		_set_favorite(_selected_id, not Compendium.is_favorite(_selected_id))


func _set_favorite(id: String, on: bool) -> void:
	Compendium.set_favorite(id, on)
	if id == _selected_id:
		_update_fav_button()
	if _fav_only:
		_refresh_list()
		return
	var it := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while it != null:
		if str(it.get_metadata(0)) == id:
			it.set_icon(0, _star if on else null)
			break
		it = it.get_next()


## Markdown of the entry as shown (translation or original); a translated entry ends with the pack's attribution.
func _copy_markdown(id: String) -> void:
	var e := Compendium.get_entry(id, {"original": _show_original.has(id)})
	if e.is_empty():
		return
	DisplayServer.clipboard_set(Render.markdown(e, Compendium.get_source(str(e.get("source", ""))), true))
	App.toast(tr("Copied “%s” as Markdown.") % e["name"], "success")


## True when the Enemies area (enemies/, wave 5) is part of this build.
static func enemies_available() -> bool:
	return ResourceLoader.exists("res://enemies/bestiary_panel.gd")   # enemiestab (wave 9): the bestiary panel (people → Enemies)


func _add_to_library(id: String) -> void:
	var e := Compendium.get_entry(id)
	if e.is_empty():
		return
	var lib := get_node_or_null("/root/Library")
	if lib == null or not lib.has_method("create_item"):
		App.toast(tr("The library is not available."), "error")
		return
	var item: Variant = Compendium.add_to_library(id)
	if item is Dictionary and not (item as Dictionary).is_empty():
		_lib_items[id] = str((item as Dictionary).get("id", ""))
		App.toast(tr("“%s” is now in the library as an enemy.") % e["name"], "success")
		if id == _selected_id:
			_show_entry(id)
	else:
		App.toast(tr("“%s” could not be added to the library.") % e["name"], "error")

# ================================================================ sync bar

func _build_sync_bar() -> PanelContainer:
	_sync_label = UI.label("", "Muted")
	_sync_label.clip_text = true
	_sync_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sync_progress = ProgressBar.new()
	_sync_progress.min_value = 0.0
	_sync_progress.max_value = 1.0
	_sync_progress.show_percentage = false
	_sync_progress.custom_minimum_size = UI.sv(220, 8)
	_sync_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var cancel := UI.button(tr("Cancel"), "x", func() -> void: Compendium.cancel_sync(), "Flat")
	var p := UI.panel(UI.hbox([UI.icon_rect("cloud-download", 16, AppTheme.ACCENT), _sync_label, _sync_progress, cancel], 10), "Toolbar")
	return p


func _syncing_ids() -> Array[String]:
	var out: Array[String] = []
	for s in Compendium.sources():
		if bool(s["syncing"]):
			out.append(str(s["id"]))
	return out


func _update_sync_bar() -> void:
	var ids := _syncing_ids()
	_sync_fold.expanded = not ids.is_empty()
	if ids.is_empty():
		return
	var shown := false
	for id in ids:
		var info := Compendium.sync_status(id)
		if not info.is_empty() and float(info.get("fraction", 0.0)) > 0.0 or ids.size() == 1:
			_set_sync_bar(id, info)
			shown = true
			break
	if not shown:
		_set_sync_bar(ids[0], Compendium.sync_status(ids[0]))


func _set_sync_bar(id: String, info: Dictionary) -> void:
	var name := str(Compendium.get_source(id).get("name", id))
	_sync_label.text = "%s – %s" % [name, str(info.get("text", tr("loading …")))]
	_sync_progress.value = float(info.get("fraction", 0.0))


func _on_sync_progress(source_id: String, info: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	_sync_fold.expanded = true
	_set_sync_bar(source_id, info)
	var w: Variant = _src_widgets.get(source_id)
	if w is Dictionary and is_instance_valid(w["bar"]):
		(w["bar"] as ProgressBar).value = float(info.get("fraction", 0.0))
		(w["label"] as Label).text = str(info.get("text", ""))


func _on_sync_finished(source_id: String, ok: bool, message: String) -> void:
	var name := str(Compendium.get_source(source_id).get("name", source_id))
	var result := Compendium.last_sync_result(source_id)
	if ok:
		App.toast("%s: %s" % [name, message], "warning" if bool(result.get("partial", false)) else "success")
	elif not bool(result.get("cancelled", false)):
		App.toast("%s: %s" % [name, message], "error")
	else:
		App.toast(tr("%s: update cancelled.") % name, "info")

# ================================================================ sync / license flow

## Start a sync; OGL sources ask for an explicit acknowledgment first.
func _sync(id: String, force: bool = false) -> void:
	if Compendium.is_syncing(id):
		return
	if Compendium.needs_license_ack(id):
		var src := Compendium.get_source(id)
		_license_dialog(src, func() -> void:
			Compendium.acknowledge_license(id)
			Compendium.sync(id, {"force": force}), tr("Got it – load content"))
		return
	Compendium.sync(id, {"force": force})


func _license_content(manifest: Dictionary) -> Control:
	var r := _rich()
	r.fit_content = true
	r.selection_enabled = true
	r.custom_minimum_size.x = UI.s(520)
	r.text = Markdown.to_bbcode("## %s\n\n%s" % [tr(str(manifest.get("name", ""))), Compendium.license_notice(manifest)])
	var sc := UI.scroll(r)
	sc.custom_minimum_size = UI.sv(540, 300)
	return sc


func _license_dialog(manifest: Dictionary, on_ok: Callable = Callable(), ok_text: String = "OK") -> void:
	var sc := _license_content(manifest)
	if on_ok.is_valid():
		UI.dialog(self, tr("License notice"), sc, on_ok, ok_text, 580, 380)
	else:
		UI.dialog(self, tr("License and attribution"), sc, Callable(), tr("Close"), 580, 380)


func _add_preset(preset_id: String) -> void:
	var r := Compendium.add_preset(preset_id)
	if not bool(r["ok"]):
		App.toast(str(r["error"]), "error")
		return
	_sync(str(r["id"]))

# ================================================================ source manager

func _build_sources_panel() -> Control:
	_sources_box = UI.vbox([], 14)
	var p := UI.scroll(UI.margin(_sources_box, 0, 4, 4))
	p.visible = false
	return p


func _badge(text: String, color: Color = AppTheme.MUTED) -> Control:
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", color)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(AppTheme.SURFACE3, 10, Color.TRANSPARENT, 0, 8, 2))
	p.add_child(l)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return p


## Language of a source's content (manifest "language", e.g. "en"), shown by name.
func _language_badge(manifest: Dictionary) -> Control:
	var code := str(manifest.get("language", "en"))
	var b := _badge(language_name(code))
	b.tooltip_text = tr("Language of the content")
	return b


## Name of a language code in the interface language ("en" -> "English", "de-AT" -> "German"); unknown codes upper-case ("EO").
static func language_name(code: String) -> String:
	var c := code.strip_edges().to_lower().get_slice("-", 0).get_slice("_", 0)
	if c.is_empty():
		c = "en"                          # manifests without "language" are English (the presets' default)
	for l: Array in CONTENT_LANGUAGES:
		if str(l[1]) == c:
			return I18n.t(str(l[0]))
	return c.to_upper()


## User data / rule content in a Label: never run it through the translation catalog.
func _plain(c: Control) -> Control:
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return c


func _wrap_label(text: String, variation: String = "Muted") -> Label:
	var l := UI.label(text, variation)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _license_color(manifest: Dictionary) -> Color:
	return AppTheme.WARNING if Compendium.is_ogl(manifest) else AppTheme.SUCCESS


func _date_text(unix: int) -> String:
	if unix <= 0:
		return ""
	var d := Time.get_datetime_dict_from_unix_time(unix + int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	if I18n.language == "de":
		return "%02d.%02d.%04d %02d:%02d" % [d["day"], d["month"], d["year"], d["hour"], d["minute"]]
	return "%04d-%02d-%02d %02d:%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"]]


func _counts_text(counts: Dictionary) -> String:
	var parts := PackedStringArray()
	var keys: Array = Compendium.TYPES.duplicate()
	for k: Variant in counts:
		if not keys.has(k):
			keys.append(k)
	for k: Variant in keys:
		var n := int(counts.get(k, 0))
		if n > 0:
			parts.append("%d %s" % [n, Compendium.type_label(str(k), n != 1)])
	return " · ".join(parts)


func _rebuild_sources() -> void:
	UI.clear(_sources_box)
	_src_widgets.clear()
	var installed := Compendium.sources()
	var all_btn := UI.button(tr("Update all"), "refresh-cw", func() -> void:
		for s in Compendium.sources():
			if bool(s["enabled"]):
				_sync(str(s["id"])))
	all_btn.visible = not installed.is_empty()
	_sources_box.add_child(UI.hbox([UI.h2(tr("Installed sources")), UI.spacer(), all_btn,
		UI.button(tr("Manifest folder"), "folder-open", func() -> void: OS.shell_open(App.ws("compendium", "sources")), "Flat",
			tr("Sources are plain JSON manifests in your workspace and can be edited by hand.")),
		UI.button(tr("Reload"), "rotate-cw", func() -> void:
			Compendium.reload()
			App.toast(tr("Sources reloaded."), "info"), "Flat", tr("Read manifests and cache from disk again")),
	]))
	if installed.is_empty():
		_sources_box.add_child(UI.panel(_wrap_label(tr("No source installed yet. Pick a preset below – “SRD 5.2 (Open5e)” is recommended for 5E (2024).")), "Inset"))
	for s in installed:
		_sources_box.add_child(_source_card(s))
	_build_translations()

	_sources_box.add_child(UI.hbox([UI.h2(tr("Add a source")), UI.spacer(),
		UI.button(tr("Custom source …"), "plus", func() -> void: _custom_dialog({}))]))
	_sources_box.add_child(_wrap_label(tr("Presets only describe where the content lives. Nothing is downloaded until you click, and then directly from that source; it is stored in your workspace only.")))
	for p in Compendium.presets():
		_sources_box.add_child(_preset_card(p))
	_sources_box.add_child(_wrap_label(tr("German: the sources above are English. For SRD 5.2 sources (2024) there is the official German translation pack: “Translations” → “More translations …”. For other sources you can install your own translation pack as a JSON file (“Choose file …”)."), "Small"))


func _source_card(s: Dictionary) -> Control:
	var id := str(s["id"])
	var syncing := bool(s["syncing"])
	# title + badges wrap, so a long source name never forces the page wider than the window
	var title_flow := UI.flow([_plain(UI.h3(str(s["name"]))), _badge(Compendium.system_label(str(s["system"])), AppTheme.ACCENT), _badge(str(s["license"]) if not str(s["license"]).is_empty() else tr("License unknown"), _license_color(s)),
		_language_badge(s)], 8)
	title_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([title_flow], 8)
	var enable := UI.toggle(I18n.t("Enabled##source"), bool(s["enabled"]), func(on: bool) -> void: Compendium.set_source_enabled(id, on))
	enable.tooltip_text = tr("Disabled sources stay in the cache but do not show up in search and lists.")
	enable.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(enable)
	var v := UI.vbox([head], 6)
	var desc := Compendium.source_description(s)
	if not desc.is_empty():
		v.add_child(_wrap_label(desc))
	# status
	var status := ""
	var color := AppTheme.MUTED
	if syncing:
		status = str((s["progress"] as Dictionary).get("text", tr("Loading …")))
	elif bool(s["installed"]):
		status = (tr("%d entry · last updated %s") if int(s["count"]) == 1 else tr("%d entries · last updated %s")) % [int(s["count"]), _date_text(int(s["fetched_at"]))]
		if bool(s["stale"]):
			status += " · " + tr("update recommended")
			color = AppTheme.WARNING
	elif bool(s["needs_ack"]):
		status = tr("Not loaded yet – the license notice must be confirmed first")
		color = AppTheme.WARNING
	else:
		status = tr("Not loaded yet")
	var st := _wrap_label(status, "Small")
	st.add_theme_color_override("font_color", color)
	v.add_child(st)
	if syncing:
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.show_percentage = false
		bar.custom_minimum_size.y = UI.s(8)
		bar.value = float((s["progress"] as Dictionary).get("fraction", 0.0))
		v.add_child(bar)
		_src_widgets[id] = {"bar": bar, "label": st}
	elif bool(s["installed"]):
		var ct := _counts_text(s["counts"])
		if not ct.is_empty():
			v.add_child(_wrap_label(ct, "Small"))
	if not syncing and not str(s["error"]).is_empty():
		var err := _wrap_label(tr("Error: %s") % str(s["error"]), "Small")
		err.add_theme_color_override("font_color", AppTheme.DANGER)
		v.add_child(err)
	# actions
	var row := UI.hbox([], 8)
	if syncing:
		row.add_child(UI.button(tr("Cancel"), "x", func() -> void: Compendium.cancel_sync(id)))
	else:
		var b := UI.primary(tr("Load"), "cloud-download", func() -> void: _sync(id)) if not bool(s["installed"]) \
			else UI.button(tr("Update"), "refresh-cw", func() -> void: _sync(id, true), "", tr("Download the content from the source again"))
		row.add_child(b)
		if bool(s["installed"]):
			row.add_child(UI.button(tr("Rebuild"), "wand-sparkles", func() -> void: _renormalize(id), "Flat",
				tr("Recreate the entries from the stored raw data (no download), e.g. after changing the manifest")))
	row.add_child(UI.button(tr("License"), "info", func() -> void: _license_dialog(s), "Flat"))
	if not str(s.get("homepage", "")).is_empty():
		row.add_child(UI.button(tr("Website"), "external-link", func() -> void: UI.open_link(str(s["homepage"])), "Flat", str(s["homepage"])))
	row.add_child(UI.spacer())
	row.add_child(UI.button(tr("Remove"), "trash-2", func() -> void:
		UI.confirm(self, tr("Remove source?"), tr("“%s” and all of its loaded entries will be deleted from the workspace. Enemies already added to the library are kept.") % s["name"],
			func() -> void: Compendium.remove_source(id), tr("Remove")), "Flat"))
	v.add_child(row)
	return UI.panel(v, "Card")


# ---------------------------------------------------------------- translation packs

func _build_translations() -> void:
	_sources_box.add_child(UI.hbox([UI.h2(tr("Translations")), UI.spacer(),
		UI.primary(tr("More translations …"), "globe", _open_translation_dialog),
		UI.button(tr("Choose file …"), "file-text", _pick_translation_file, "", tr("Install your own translation pack (JSON file in the pack format)")),
		UI.button(tr("Folder"), "folder-open", func() -> void:
			Store.ensure_dir(CompTranslations.dir())
			OS.shell_open(CompTranslations.dir()), "Flat", tr("Translation packs are JSON files in your workspace."))]))
	_sources_box.add_child(_wrap_label(tr("A translation pack lays German names and texts over the English entries; numbers and values stay those of the English source. Install the official pack under “More translations …” or your own pack file; packs are stored in your workspace.")))
	if not CompTranslations.enabled():
		var off := _wrap_label(tr("Translations are switched off (Settings → Content). The entries are shown in English."), "Small")
		off.add_theme_color_override("font_color", AppTheme.WARNING)
		_sources_box.add_child(off)
	var packs := Compendium.translations()
	for h in packs:
		_sources_box.add_child(_translation_card(h))
	if packs.is_empty():
		_sources_box.add_child(UI.panel(_wrap_label(tr("No translation installed yet. Use “More translations …” to install one.")), "Inset"))
	for f: String in CompTranslations.load_errors():
		var err := _wrap_label(tr("“%s” could not be read: %s") % [f, I18n.t(str(CompTranslations.load_errors()[f]))], "Small")
		err.add_theme_color_override("font_color", AppTheme.DANGER)
		_sources_box.add_child(_plain(err))
	_ask_tr_offers(packs)


## Installed official packs: ask the repository whether a newer version is offered (the card shows "Update").
## Asked once per view life when the index could be read; after a failure (offline) the next rebuild asks again.
func _ask_tr_offers(packs: Array[Dictionary]) -> void:
	if _tr_offers_asked or not packs.any(func(h: Dictionary) -> bool: return str(h.get("provider", "")) == "official"):
		return
	_tr_offers_asked = true
	var offers: Array[Dictionary] = await Compendium.official_translations()
	if not OfficialPacks.is_loaded():
		_tr_offers_asked = false
	_set_tr_offers(offers)


## New offers of the repository (from _ask_tr_offers or the "More translations …" dialog): rebuild the cards.
func _set_tr_offers(offers: Array[Dictionary]) -> void:
	if offers.is_empty():
		return
	_tr_offers = offers
	_tr_offers_asked = true
	if is_inside_tree():
		_sources_dirty = true
		_refresh_if_needed()


## The repository's offer of a pack id ({} if none / not asked).
func _tr_offer(id: String) -> Dictionary:
	for o in _tr_offers:
		if str(o.get("id", "")) == id:
			return o
	return {}


## Card of an installed pack: name, language, systems, licence, version, counts, the full attribution (links
## clickable, text selectable), unmatched entries, the missing-source hint, Update / Website / License / Remove.
func _translation_card(h: Dictionary) -> Control:
	var id := str(h["id"])
	var provider := str(h.get("provider", "file"))
	var systems: Array = h.get("systems", [])
	var title_flow := UI.flow([_plain(UI.h3(str(h.get("name", id)))), _badge(language_name(str(h.get("language", "de"))))], 8)
	for sys: Variant in systems:
		title_flow.add_child(_badge(Compendium.system_label(str(sys)), AppTheme.ACCENT))
	if not str(h.get("license", "")).is_empty():
		title_flow.add_child(_plain(_badge(str(h["license"]), AppTheme.SUCCESS)))
	if provider == "official":
		title_flow.add_child(_badge(tr("Official"), AppTheme.INFO))
	title_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([title_flow], 8)
	var enable := UI.toggle(I18n.t("Enabled##source"), bool(h["enabled"]), func(on: bool) -> void:
		var e := Compendium.set_translation_enabled(id, on)
		if not e.is_empty():
			App.toast(e, "error"))
	enable.tooltip_text = tr("Switched off, the entries are shown in English again.")
	enable.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(enable)
	var v := UI.vbox([head], 6)
	var status := tr("Version %s") % str(h["version"]) if not str(h.get("version", "")).is_empty() else tr("Updated %s") % _iso_date(str(h.get("updated", "")))
	var ct := _counts_text(h.get("counts", {}))
	v.add_child(_wrap_label(status + (" · " + ct if not ct.is_empty() else ""), "Small"))
	if not bool(h.get("has_source", Compendium.has_source_for(systems, bool(h.get("srd_only", false))))):
		v.add_child(_missing_source_hint(systems, bool(h.get("srd_only", false))))
	else:
		var un := Compendium.translation_unmatched(id)
		if not un.is_empty():
			var lines := PackedStringArray()
			for u: Dictionary in un.slice(0, UNMATCHED_LIMIT):
				lines.append("%s: %s → %s" % [Compendium.type_label(str(u["type"])), u["en"], u["name"]])
			if un.size() > UNMATCHED_LIMIT:
				lines.append("…")
			var list := _plain(_wrap_label("\n".join(lines), "Small"))
			v.add_child(UI.fold(tr("%d without an English counterpart") % un.size(), list, false))
	var attribution := str(h.get("attribution", "")).strip_edges()
	if not attribution.is_empty():
		# the whole attribution, readable and selectable, its web addresses clickable (licence requirement)
		var at := _rich()
		at.fit_content = true
		at.scroll_active = false
		at.selection_enabled = true
		at.context_menu_enabled = true
		at.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		at.add_theme_font_size_override("normal_font_size", UI.s(12))
		at.text = "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), Render.linked_bb(attribution)]
		var cap := UI.label(tr("Attribution"), "Small")
		v.add_child(UI.vbox([cap, at], 2))
	var row := UI.hbox([], 8)
	var offer := _tr_offer(id)
	if provider == "official" and not offer.is_empty() and OfficialPacks.is_newer(str(offer.get("version", "")), str(h.get("version", ""))):
		row.add_child(UI.primary(tr("Update to %s") % str(offer["version"]), "download", func() -> void: _install_offer(offer)))
	elif provider != "official":
		row.add_child(UI.button(tr("Update"), "refresh-cw", _pick_translation_file, "", tr("Replace the pack with a newer file")))
	if not str(h.get("homepage", "")).is_empty():
		row.add_child(UI.button(tr("Website"), "external-link", func() -> void: UI.open_link(str(h["homepage"])), "Flat", str(h["homepage"])))
	row.add_child(UI.button(tr("License"), "info", func() -> void: _license_dialog(h), "Flat"))
	row.add_child(UI.spacer())
	row.add_child(UI.button(tr("Remove"), "trash-2", func() -> void:
		UI.confirm(self, tr("Remove translation?"), tr("“%s” will be deleted from the workspace. The entries are shown in English again.") % h["name"],
			func() -> void:
				var e := Compendium.remove_translation(id)
				if not e.is_empty():
					App.toast(e, "error"), tr("Remove")), "Flat"))
	v.add_child(row)
	return UI.panel(v, "Card")


## "For this translation you need a source with SRD 5.2 (2024)." plus a button that adds (or loads) the matching
## shipped SRD preset.
func _missing_source_hint(systems: Array, srd_only: bool = false) -> Control:
	var need := PackedStringArray()
	var preset := ""
	for sys: Variant in systems:
		need.append(TrDialog.system_short(str(sys)))
		if preset.is_empty():
			preset = Compendium.preset_for_system(str(sys))
	var hint := _wrap_label(tr("For this translation you need a source with %s.") % " / ".join(need), "Small")
	hint.add_theme_color_override("font_color", AppTheme.WARNING)
	var box := UI.vbox([hint], 4)
	var off := Compendium.disabled_source_for(systems, srd_only)
	if not off.is_empty():
		# the source is there but switched off: translations only work on enabled sources
		var on := UI.button(tr("Switch on “%s”") % str(Compendium.get_source(off).get("name", off)), "power", func() -> void:
			Compendium.set_source_enabled(off, true))
		on.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		on.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(on)
	elif not preset.is_empty():
		var installed := not Compendium.get_source(preset).is_empty()
		var label := tr("Load “%s”") if installed else tr("Add “%s”")
		var pname := ""
		for p in Compendium.presets():
			if str(p["id"]) == preset:
				pname = tr(str(p.get("name", preset)))
		var b := UI.button(label % pname, "cloud-download", func() -> void:
			if installed:
				_sync(preset)
			else:
				_add_preset(preset))
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		box.add_child(b)
	return box


## Local ISO time ("2026-12-17T10:30:00", Store.now_iso) in the style of _date_text.
func _iso_date(iso: String) -> String:
	if iso.length() < 16 or iso[4] != "-" or iso[10] != "T":
		return iso
	if I18n.language == "de":
		return "%s.%s.%s %s" % [iso.substr(8, 2), iso.substr(5, 2), iso.substr(0, 4), iso.substr(11, 5)]
	return "%s %s" % [iso.substr(0, 10), iso.substr(11, 5)]


## "More translations …": the packs of the app's repository (and "Choose file …").
func _open_translation_dialog() -> void:
	var box: Control = TrDialog.new()
	box.set("on_pick_file", _pick_translation_file)
	box.connect("offers_loaded", _set_tr_offers)     # installed cards learn of updates the dialog found
	UI.dialog(self, tr("Translations"), box, Callable(), tr("Close"), 720, 560)
	box.call_deferred("load_offers")


## Update an installed official pack from its card.
func _install_offer(offer: Dictionary) -> void:
	App.toast(tr("Downloading “%s” …") % str(offer.get("title", offer.get("id", ""))), "info")
	var r: Dictionary = await Compendium.install_official_translation(offer)
	if bool(r["ok"]):
		App.toast(tr("Translation “%s” installed.") % str(CompTranslations.get_pack(str(r["id"])).get("name", r["id"])), "success")
	else:
		App.toast(str(r["error"]), "error")


## "Choose file …": pick an own pack file and install it. owner: the node whose window hosts the file picker, the
## replace question and the error (the "More translations …" dialog passes itself: a window can have only one
## exclusive child, so these must not open on the main window while that dialog is up). null = this view.
func _pick_translation_file(owner: Node = null) -> void:
	var host: Node = owner if owner != null and is_instance_valid(owner) else self
	UI.pick_file(host, func(path: String) -> void: _install_picked(path, host),
		"open", ["*.json;" + tr("JSON files")], tr("Choose a translation pack"))


## A picked pack file: ask before it replaces an installed pack of the same id, then install it.
func _install_picked(path: String, host: Node = null) -> void:
	var h: Node = host if host != null and is_instance_valid(host) else self
	var data: Variant = CompTranslations.read_file(path)
	var id := str((data as Dictionary).get("id", "")).to_lower() if data is Dictionary else ""
	if not id.is_empty() and not CompTranslations.get_pack(id).is_empty():
		UI.confirm(h, tr("Replace translation?"), tr("A translation pack with the id “%s” is installed already. Replace it with this file?") % id,
			func() -> void: _import_translation(path, h), tr("Replace"))
		return
	_import_translation(path, h)


## Install an own pack file; a broken file says what is wrong with it (in a window of host).
func _import_translation(path: String, host: Node = null) -> void:
	var r := Compendium.import_translation(path)
	if bool(r["ok"]):
		App.toast(tr("Translation “%s” installed.") % str(CompTranslations.get_pack(str(r["id"])).get("name", r["id"])), "success")
	else:
		var h: Node = host if host != null and is_instance_valid(host) else self
		UI.alert(h, tr("Choose a translation pack"), tr("“%s” could not be read: %s") % [path.get_file(), str(r["error"])])


func _renormalize(id: String) -> void:
	var ok: bool = await Compendium.renormalize(id)
	App.toast(tr("Entries rebuilt.") if ok else tr("Rebuilding failed – please use “Update” instead."), "success" if ok else "error")


func _preset_card(p: Dictionary) -> Control:
	var id := str(p["id"])
	var title_flow := UI.flow([UI.h3(tr(str(p["name"])))], 8)
	title_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if bool(p.get("recommended", false)):
		title_flow.add_child(_badge(tr("Recommended"), AppTheme.SUCCESS))
	if bool(p.get("experimental", false)):
		title_flow.add_child(_badge(tr("Experimental"), AppTheme.WARNING))
	title_flow.add_child(_badge(Compendium.system_label(str(p.get("system", ""))), AppTheme.ACCENT))
	title_flow.add_child(_badge(str(p.get("license", "")), _license_color(p)))
	title_flow.add_child(_language_badge(p))
	var head := UI.hbox([title_flow], 8)
	var add_btn: Button
	if bool(p["installed"]):
		add_btn = UI.button(tr("Installed"), "check", Callable(), "Flat")
		add_btn.disabled = true
		add_btn.mouse_default_cursor_shape = Control.CURSOR_ARROW
	else:
		add_btn = UI.button(tr("Add and load"), "plus", func() -> void: _add_preset(id), "Primary" if bool(p.get("recommended", false)) else "")
	add_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(add_btn)
	var v := UI.vbox([head], 6)
	var desc := Compendium.source_description(p)
	if not desc.is_empty():
		v.add_child(_wrap_label(desc))
	if Compendium.is_ogl(p):
		var warn := _wrap_label(tr("Contains Open Game Content (OGL 1.0a): before the first download the license notice is shown and must be confirmed."), "Small")
		warn.add_theme_color_override("font_color", AppTheme.WARNING)
		v.add_child(warn)
	if not str(p.get("attribution", "")).is_empty():
		var attr := _wrap_label(tr("Attribution: %s") % str(p["attribution"]), "Small")
		attr.max_lines_visible = 3
		attr.tooltip_text = str(p["attribution"])
		v.add_child(attr)
	var links := UI.hbox([UI.button(tr("License and attribution"), "info", func() -> void: _license_dialog(p), "Flat")], 8)
	if not str(p.get("homepage", "")).is_empty():
		links.add_child(UI.button(tr("Website"), "external-link", func() -> void: UI.open_link(str(p["homepage"])), "Flat", str(p["homepage"])))
	v.add_child(links)
	return UI.panel(v, "Card")

# ---------------------------------------------------------------- custom source dialog

func _custom_dialog(prev: Dictionary) -> void:
	var holder := {}
	var form := _custom_form(prev, holder)
	var values: Callable = holder["values"]
	UI.dialog(self, tr("Add a custom source"), form, func() -> void:
		var vals: Dictionary = values.call()
		var m := _custom_manifest(vals)
		var err := Compendium.validate_manifest(m)
		if err.is_empty() and Compendium.get_source(Store.slugify(str(m.get("name", "")), 40)).size() > 0:
			err = tr("A source with this name already exists.")
		if not err.is_empty():
			App.toast(err, "error")
			_custom_dialog.call_deferred(vals)
			return
		var r := Compendium.add_source(m)
		if not bool(r["ok"]):
			App.toast(str(r["error"]), "error")
			_custom_dialog.call_deferred(vals)
			return
		_sync(str(r["id"])), tr("Add and load"), 640)
	(holder["focus"] as Control).grab_focus.call_deferred()


## Form of the custom source dialog. `holder` receives {values: Callable -> Dictionary, focus: Control}.
func _custom_form(prev: Dictionary, holder: Dictionary) -> Control:
	var name_e := UI.line_edit(tr("e.g. House rules"), str(prev.get("name", "")))
	var type_o := UI.option([[tr("Open5e API (v2, paged)"), "open5e_v2"], [tr("JSON file or URL (one list)"), "json_file"], [tr("JSON index (one file per entry)"), "json_index"]], str(prev.get("type", "json_file")))
	var url_e := UI.line_edit(tr("https://… or file path"), str(prev.get("url", "")))
	var pick := UI.button(tr("File …"), "folder-open", func() -> void:
		UI.pick_file(self, func(p: String) -> void: url_e.text = p, "open", ["*.json;" + tr("JSON files")], tr("Choose a JSON file")))
	var url_row := UI.hbox([url_e, pick], 6)
	var doc_e := UI.line_edit(tr("e.g. srd-2024, tob2, vom (separate several with commas)"), str(prev.get("doc", "")))
	var type_items: Array = []
	for t: String in Compendium.TYPES:
		type_items.append([Compendium.type_label(t, true), t])
	var entry_o := UI.option(type_items, str(prev.get("entry_type", "monster")))
	var preset_o := UI.option([[tr("Automatic (common field names)"), "generic"], ["5e-bits / dnd5eapi", "5e_bits"], ["Open5e v2", "open5e_v2"], ["Foundry PF2E", "pf2e_foundry"]], str(prev.get("map_preset", "generic")))
	var root_e := UI.line_edit(tr("optional, e.g. data.items"), str(prev.get("root_path", "")))
	var entry_url_e := UI.line_edit("https://…/{path}", str(prev.get("entry_url", "")))
	var system_e := UI.line_edit(tr("e.g. dnd5e-2024, pf2e, my-system"), str(prev.get("system", "dnd5e-2024")))
	var lang_items: Array = []
	for l: Array in CONTENT_LANGUAGES:
		lang_items.append([tr(str(l[0])), l[1]])
	var prev_lang := str(prev.get("language", "en"))
	if not CONTENT_LANGUAGES.any(func(l: Array) -> bool: return str(l[1]) == prev_lang):
		lang_items.append([language_name(prev_lang), prev_lang])
	var lang_o := UI.option(lang_items, prev_lang)
	var license_e := UI.line_edit(tr("e.g. CC-BY-4.0, OGL-1.0a, private"), str(prev.get("license", "")))
	var attr_e := UI.text_edit(str(prev.get("attribution", "")), tr("Notices the license requires (attribution, copyright notice)"), 54)
	var result := _wrap_label("", "Small")
	var rows := {
		"url": UI.form_row(tr("URL / file"), url_row, LABEL_W),
		"doc": UI.form_row(tr("Document keys"), doc_e, LABEL_W),
		"entry": UI.form_row(tr("Content type"), entry_o, LABEL_W),
		"preset": UI.form_row(tr("Field mapping"), preset_o, LABEL_W),
		"root": UI.form_row(tr("Path to the list"), root_e, LABEL_W),
		"entry_url": UI.form_row(tr("Entry URL"), entry_url_e, LABEL_W),
	}
	var values := func() -> Dictionary:
		return {
			"name": name_e.text.strip_edges(), "type": str(UI.option_value(type_o)), "url": url_e.text.strip_edges(),
			"doc": doc_e.text.strip_edges(), "entry_type": str(UI.option_value(entry_o)), "map_preset": str(UI.option_value(preset_o)),
			"root_path": root_e.text.strip_edges(), "entry_url": entry_url_e.text.strip_edges(),
			"system": system_e.text.strip_edges(), "language": str(UI.option_value(lang_o)), "license": license_e.text.strip_edges(),
			"attribution": attr_e.text.strip_edges(),
		}
	var hint := _wrap_label("", "Small")
	var update_rows := func(_i: int = 0) -> void:
		var t := str(UI.option_value(type_o))
		(rows["doc"] as Control).visible = t == "open5e_v2"
		(rows["entry"] as Control).visible = t != "open5e_v2"
		(rows["preset"] as Control).visible = t != "open5e_v2"
		(rows["root"] as Control).visible = t == "json_file"
		(rows["entry_url"] as Control).visible = t == "json_index"
		pick.visible = t == "json_file"
		match t:
			"open5e_v2":
				url_e.placeholder_text = tr("https://api.open5e.com/v2 (empty = default)")
				hint.text = tr("Loads all content types of an Open5e document. The document keys are listed at api.open5e.com/v2/documents/.")
			"json_file":
				url_e.placeholder_text = tr("https://…/data.json or file path")
				hint.text = tr("A JSON file with a list of entries of one kind (local or online). Commonly named fields (name, desc, level …) are detected automatically; details can be set in the manifest via “map”.")
			"json_index":
				url_e.placeholder_text = tr("URL of the index (e.g. GitHub Trees API)")
				hint.text = tr("An index lists the files (field “tree[].path”); every file is one entry. In the entry URL, {path} stands for the path from the index.")
	type_o.item_selected.connect(update_rows)
	var test_btn := UI.button(tr("Test fetch"), "wifi-off", Callable(), "", tr("Loads a small sample without installing the source"))
	test_btn.icon = UI.icon("activity", 16)
	test_btn.pressed.connect(func() -> void:
		var m := _custom_manifest(values.call())
		test_btn.disabled = true
		result.remove_theme_color_override("font_color")
		result.text = tr("Testing …")
		var r: Dictionary = await Compendium.test_source(m)
		if not is_instance_valid(result):
			return
		test_btn.disabled = false
		if bool(r["ok"]):
			var names := PackedStringArray()
			for smp: Dictionary in r["samples"]:
				names.append("%s (%s)" % [smp["name"], smp["summary"]] if not str(smp["summary"]).is_empty() else str(smp["name"]))
			result.add_theme_color_override("font_color", AppTheme.SUCCESS)
			result.text = tr("Works – examples: %s") % "; ".join(names.slice(0, 4))
		else:
			result.add_theme_color_override("font_color", AppTheme.DANGER)
			result.text = tr("Failed: %s") % str(r["error"]))
	var form := UI.vbox([
		UI.form_row(tr("Name"), name_e, LABEL_W),
		UI.form_row(tr("Source type"), type_o, LABEL_W),
		hint,
		rows["url"], rows["doc"], rows["entry"], rows["preset"], rows["root"], rows["entry_url"],
		UI.form_row(tr("System key"), system_e, LABEL_W),
		UI.form_row(tr("Content language"), lang_o, LABEL_W),
		UI.form_row(tr("License"), license_e, LABEL_W),
		UI.form_row(tr("Attribution"), attr_e, LABEL_W),
		UI.hbox([test_btn, result], 10),
	], 8)
	form.custom_minimum_size.x = UI.s(600)
	update_rows.call()
	holder["values"] = values
	holder["focus"] = name_e
	return form


## Dialog contents for visual checks (tests/compendium_shot_main.gd mounts them into the view,
## because native dialog windows do not appear in screenshots).
func _shot_dialog_content(key: String) -> Control:
	match key:
		"license":
			return _license_content(Compendium.get_source(RECOMMENDED) if not Compendium.get_source(RECOMMENDED).is_empty() else Compendium.presets()[0])
		"license_ogl":
			for p in Compendium.presets():
				if Compendium.is_ogl(p):
					return _license_content(p)
	return _custom_form({"name": "Ashford house rules", "type": "json_file", "url": "/Users/gm/Roleplaying/house-rules.json", "license": "private"}, {})


## Manifest from the custom source form values.
func _custom_manifest(v: Dictionary) -> Dictionary:
	var type := str(v.get("type", "json_file"))
	var m := {
		"name": str(v.get("name", "")), "system": str(v.get("system", "")) if not str(v.get("system", "")).is_empty() else "custom",
		"language": str(v.get("language", "en")) if not str(v.get("language", "")).is_empty() else "en", "license": str(v.get("license", "")), "attribution": str(v.get("attribution", "")),
		"type": type, "rate_limit_rps": 4, "refresh_days": 30,
	}
	var url := str(v.get("url", ""))
	match type:
		"open5e_v2":
			m["base_url"] = url if not url.is_empty() else "https://api.open5e.com/v2"
			var doc := str(v.get("doc", "")).replace(" ", "")
			var params := {"limit": "500"}
			if not doc.is_empty():
				params["document__key__in"] = doc
			m["params"] = params
		"json_file":
			m["map_preset"] = str(v.get("map_preset", "generic"))
			var col := {"type": str(v.get("entry_type", "rule")), "url": url}
			if not str(v.get("root_path", "")).is_empty():
				col["root_path"] = str(v["root_path"])
			m["collections"] = [col]
		"json_index":
			m["map_preset"] = str(v.get("map_preset", "generic"))
			m["collections"] = [{"type": str(v.get("entry_type", "rule")), "index_url": url, "entry_url": str(v.get("entry_url", ""))}]
	return m
