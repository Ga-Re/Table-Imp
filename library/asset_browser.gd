class_name AssetBrowser
extends VBoxContainer
## Reusable library browser: search box, tag filter, sort, favorites, size slider and a virtual thumbnail grid
## (LibGrid: only the visible rows exist, so 100,000+ entries scroll like 100; thumbnails are requested for them only).
## Used by the library view, the AssetPicker dialog and — as an asset palette — by the map editor
## and the asset editor.
##
##   var b := AssetBrowser.new()
##   b.filter = {"kind": "image", "category": ["object", "token"]}     # same keys as Library.query()
##   b.item_activated.connect(func(item: Dictionary) -> void: place(item))
##   add_child(b)
##
## Dragging an entry out of the grid yields {"type": "library_item", "id": String, "ids": Array, "kind": String}.
## See library/README.md.

## Selection moved to exactly one item (single click / keyboard).
signal item_selected(item: Dictionary)
## Double click / Enter on an item.
signal item_activated(item: Dictionary)
## Any change of the selection (also multi-select and "nothing selected").
signal selection_changed(ids: PackedStringArray)
## Right click on an item (it is selected first).
signal context_requested(item: Dictionary)
## The user changed search text / tags / favorites / sort inside the widget.
signal filter_changed
## Grid / list mode changed ("grid" | "list").
signal view_mode_changed(mode: String)
## The base filter changed, or the folders it can offer (pickers show the folder tree beside the list).
signal folders_offered

## [patterns, English label] — use import_filters() for the translated native-dialog filter list.
const IMPORT_FILTERS := [
	["*.png,*.apng,*.jpg,*.jpeg,*.webp,*.gif,*.svg,*.bmp,*.tga", "Images"],
	["*.ogg,*.mp3,*.wav", "Audio##files"],
	["*.mp4,*.m4v,*.mov,*.webm,*.mkv,*.avi,*.ogv", "Videos"],
	["*.zip,*.7z,*.rar,*.dungeondraft_pack", "Packages"],
	["*.dd2vtt,*.uvtt,*.df2vtt", "Universal VTT maps"],
]
const SORTS := [["Name", "name"], ["Newest first", "newest"], ["Last modified", "updated"], ["By kind", "kind"]]

## Base filter set by the embedding code (same keys as Library.query()). The user's own search
## text, tags, favorites toggle and sort order are applied on top of it.
var filter: Dictionary = {}: set = set_filter
## Allow selecting several items (Shift / Cmd click).
var multi_select := false: set = set_multi_select
## Thumbnail edge length in logical px (48 … 256). The grid never shows icons larger than its own
## viewport: the size actually used is effective_icon_px() (see _fit_px()).
var icon_size := 96.0: set = set_icon_size
## "grid" (thumbnails, size slider) or "list" (one row per item: name, kind, category, size).
var group_variants := false
var expanded_groups := {}
var recent_order := false
## The strip of the entries used last above a long list (LibRecentStrip).
var show_recent := true
var view_mode := "grid": set = set_view_mode
## Small kind badge (asset, light, sound, map, creature, video, handout; wave 12: map picture) on grid tiles and — wave 12,
## KEY library — as a smaller corner badge on the icons of the compact list.
var show_kind_badges: bool = true:
	set(v):
		show_kind_badges = v
		if list != null:
			list.queue_redraw()
## Show the grid / list toggle in the toolbar.
var show_view_toggle := true: set = set_show_view_toggle
## Show the search / sort / size row.
var show_toolbar := true: set = set_show_toolbar
## Show the "Tags" dropdown in the toolbar (the library view has its own tag rail instead).
var show_tags := true: set = set_show_tags
## Show an "Importieren …" button that imports files straight into the library.
var show_import := false: set = set_show_import
## Options handed to Library.import_paths() by the import button (collection, tags, category …).
var import_opts: Dictionary = {}
## Own folders (Library.folders): "button" = a drop-down below the toolbar while there are folders for what the list shows,
## "off" = none (the library view and the picker show the tree themselves and use set_folder()).
var folder_mode := "button": set = set_folder_mode
## The grid itself (for gui_input hooks, focus …).
var list: LibGrid

var _search: LineEdit
var _tag_btn: MenuButton
var _sort_opt: OptionButton
var _fav_btn: Button
var _size_slider: HSlider
var _mode_btn: Button
var _list_head: Control
var _head_labels: Array[Label] = []
var _px := 0                           # icon edge in real px currently applied to the list
var _bucket := 0                       # thumbnail bucket the visible rows were requested for
var _fit_pending := false
var _import_btn: Button
var _toolbar: HBoxContainer
var _recent: LibRecentStrip
var _dragged := ""                     # entry being dragged out of the list
var _status: Label
var _overlay: Label
var _search_timer: Timer
var _refresh_timer: Timer

var _text := ""
var _folder := ""                      # own folder: "" = all, a folder id, LibFolders.NONE = in no folder
var _folder_btn: LibFolderButton
var _tags: Array = []
var _fav_only := false
var _sort := "name"
var _ids := PackedStringArray()
var _index_of: Dictionary = {}         # id -> row, built on first use after a fill (_row_of)
var _thumbed: Dictionary = {}          # row -> true (thumbnail requested / set)
var _gen := 0
var _dirty := true
var _visible_pending := false
var _sel_pending := false
var _last_sel := PackedStringArray()
var _select_after_fill := ""
var _await_import := false
var _tag_menu_tags: Array = []
var _filter_key := ""
const COMPACT_BELOW := 64.0            # icon_size below this -> compact list layout
const NARROW_BELOW := 330.0            # widget narrower than this (logical px): size slider hidden
const MIN_COLUMN := 112.0              # grid columns never get narrower: captions need the room
const COMPACT_COLUMN := 190.0          # column width (logical px) of the compact list
const MIN_ICON := 48.0                 # smallest icon the fit may shrink to (logical px)
const LIST_ICON := 26.0                # thumbnail edge in list mode (logical px)
## List mode columns right of the name: [English title, width in logical px]. Dropped from the
## right while the name column would get narrower than LIST_NAME_MIN.
const LIST_COLUMNS := [["Kind", 96.0], ["Category", 124.0], ["Size", 132.0]]
const LIST_NAME_MIN := 150.0


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	_search = UI.search_box(tr("Search …"), _on_search_text)
	_search.custom_minimum_size.x = UI.s(84)
	_tag_btn = MenuButton.new()
	_tag_btn.text = I18n.t("Tags##library")
	_tag_btn.icon = UI.icon("tags", 16)
	_tag_btn.flat = false
	_tag_btn.focus_mode = Control.FOCUS_NONE
	_tag_btn.tooltip_text = tr("Filter by tags")
	_tag_btn.about_to_popup.connect(_build_tag_menu)
	_tag_btn.get_popup().hide_on_checkable_item_selection = false
	_tag_btn.get_popup().index_pressed.connect(_on_tag_menu)
	var sorts: Array = []
	for so: Array in SORTS:
		sorts.append([tr(str(so[0])), so[1]])
	_sort_opt = UI.option(sorts, _sort, _on_sort)
	_sort_opt.tooltip_text = tr("Sort order")
	# shares the row with the search box instead of insisting on its longest entry (narrow palettes)
	_sort_opt.fit_to_longest_item = false
	_sort_opt.clip_text = true
	_sort_opt.custom_minimum_size.x = UI.s(112)
	_sort_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sort_opt.size_flags_stretch_ratio = 0.45
	_fav_btn = UI.button("", "star", Callable(), "", tr("Show favorites only"))
	_fav_btn.toggle_mode = true
	_fav_btn.toggled.connect(_on_fav)
	_mode_btn = UI.button("", "list", Callable(), "", tr("Switch between thumbnail grid and detail list"))
	_mode_btn.toggle_mode = true
	_mode_btn.toggled.connect(func(on: bool) -> void: set_view_mode("list" if on else "grid"))
	_size_slider = UI.slider(48, 256, 8, icon_size, _on_size)
	_size_slider.custom_minimum_size.x = UI.s(72)
	_size_slider.size_flags_horizontal = Control.SIZE_SHRINK_END
	_size_slider.tooltip_text = tr("Thumbnail size")
	_import_btn = UI.button(tr("Import …"), "download", _on_import_pressed, "", tr("Import files into the library"))
	_import_btn.visible = false
	_toolbar = UI.hbox([_search, _tag_btn, _sort_opt, _fav_btn, _mode_btn, _size_slider, _import_btn], 6)
	add_child(_toolbar)
	_folder_btn = LibFolderButton.new()
	_folder_btn.picked.connect(func(folder: String) -> void:
		set_folder(folder)
		filter_changed.emit()
		_fill_now())
	add_child(_folder_btn)

	# column titles of the list mode (folded away in grid mode)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 0)
	var name_title := UI.label(tr("Name"), "Small")
	name_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_title.clip_text = true
	head.add_child(name_title)
	for col: Array in LIST_COLUMNS:
		var l := UI.label(tr(str(col[0])), "Small")
		l.custom_minimum_size.x = UI.s(float(col[1]))
		l.clip_text = true
		head.add_child(l)
		_head_labels.append(l)
	_recent = LibRecentStrip.new().setup(self)
	add_child(_recent)
	_list_head = UI.collapsible(UI.margin(head, 0, 8, 0), false)
	add_child(_list_head)

	list = LibGrid.new()
	list.text_provider = func(i: int) -> String:
		var id := _ids[i]
		if group_variants and view_mode == "grid":
			var g := Library.organizer.group(id)
			if not g.is_empty():
				if not expanded_groups.has(g.id):
					return g.name
				for m: Dictionary in g.items:
					if m.id == id:
						return g.name + " · " + m.name
		return _title(Library.get_item(id))
	list.icon_provider = func(i: int) -> Texture2D: return Library.kind_icon(Library.get_item(_ids[i]))
	list.tooltip_provider = func(i: int) -> String:
		var it := Library.get_item(_ids[i])
		if it.is_empty():
			return ""
		return "%s\n%s" % [str(it["name"]), Library.describe(it)] + ("\n" + prep_text(it) if not prep_state(it).is_empty() else "")
	list.tooltip_maker = func(i: int, text: String) -> Control: return LibHover.card(text, [_ids[i], list.get_item_icon(i)]) if App.get_setting("library_hover", true) else null
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.custom_minimum_size = UI.sv(160, 120)
	list.item_selected.connect(func(_i: int) -> void: _queue_selection())
	list.multi_selected.connect(func(_i: int, _s: bool) -> void: _queue_selection())
	list.empty_clicked.connect(func(_p: Vector2, _b: int) -> void:
		list.deselect_all()
		_queue_selection())
	list.item_activated.connect(_on_activated)
	list.item_clicked.connect(_on_item_clicked)
	list.drawn.connect(_queue_visible)
	list.drawn.connect(_draw_list_columns)
	list.drawn.connect(_draw_kind_badges)
	list.drawn.connect(_draw_groups)
	list.badge_pressed = _toggle_group
	list.resized.connect(_queue_visible)
	list.resized.connect(_queue_fit)
	resized.connect(_fit_toolbar)
	list.set_drag_forwarding(_drag_from_list, Callable(), Callable())
	add_child(SoftEdge.wrap(list))
	_apply_icon_size()

	_overlay = UI.label("", "Muted")
	_overlay.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_overlay.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(UI.full_rect(_overlay))

	_status = UI.label("", "Small")
	add_child(_status)

	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = 0.22
	_search_timer.timeout.connect(_apply_search)
	add_child(_search_timer)
	_refresh_timer = Timer.new()
	_refresh_timer.one_shot = true
	_refresh_timer.wait_time = 0.12
	_refresh_timer.timeout.connect(_refresh_if_visible)
	add_child(_refresh_timer)


func _ready() -> void:
	list.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _queue_visible())
	Library.changed.connect(refresh)
	Library.loaded.connect(refresh)
	Library.item_changed.connect(_on_item_changed)
	Library.import_finished.connect(_on_import_finished)
	Library.folders.changed.connect(_on_folders_changed)
	visibility_changed.connect(_refresh_if_visible)
	_sync_folder()
	_refresh_if_visible()

# ================================================================ public API

func set_filter(f: Dictionary) -> void:
	filter = f.duplicate(true)
	_sync_folder()
	refresh()


## Show only an own folder with its sub-folders ("" = all, LibFolders.NONE = entries in no folder), on top of `filter`.
func set_folder(folder: String) -> void:
	_folder = folder
	_sync_folder()
	refresh()


func get_folder() -> String:
	return _folder


func set_folder_mode(mode: String) -> void:
	folder_mode = mode
	_sync_folder()


## A folder that is gone, or of another kind of entries than the list shows now, is left.
func _sync_folder() -> void:
	_folder = LibFolderButton.usable(filter, _folder)
	if _folder_btn == null:
		return
	if folder_mode == "button":
		_folder_btn.show_for(filter, _folder)
	else:
		_folder_btn.visible = false
	folders_offered.emit()


func _on_folders_changed() -> void:
	var used := not _folder.is_empty() or filter.has("folder")
	_sync_folder()
	if used:
		refresh()


## Tags the user filters by (all must match), in addition to `filter`.
func set_tags(tags: Array) -> void:
	_tags = tags.duplicate()
	_update_tag_button()
	refresh()


func get_tags() -> Array:
	return _tags.duplicate()


func set_text(text: String) -> void:
	_text = text.strip_edges()
	if _search.text != text:
		_search.text = text
	refresh()


func get_text() -> String:
	return _text


func set_favorites_only(on: bool) -> void:
	_fav_only = on
	_fav_btn.set_pressed_no_signal(on)
	refresh()


func is_favorites_only() -> bool:
	return _fav_only


## Sort order: "name" | "newest" | "updated" | "kind".
func set_sort(sort: String) -> void:
	_sort = sort
	UI.option_select(_sort_opt, sort)
	refresh()


func get_sort() -> String:
	return _sort


## Remember size, sort order and grid / list of this list under a settings key. defaults: {size, sort, mode}
func recall(key: String, defaults: Dictionary = {}) -> void:
	var saved: Variant = App.get_setting(key, {})
	var look := defaults.duplicate()
	if saved is Dictionary:
		look.merge(saved, true)
	set_icon_size(Store.f(look.get("size", icon_size), icon_size))
	set_sort(str(look.get("sort", _sort)))
	set_view_mode(str(look.get("mode", view_mode)))
	var keep := func(_x: Variant = null) -> void:
		var now := {"size": icon_size, "sort": _sort, "mode": view_mode}
		if App.get_setting(key, {}) != now:
			App.set_setting(key, now)
	filter_changed.connect(keep)
	view_mode_changed.connect(keep)
	_size_slider.drag_ended.connect(keep)


## The filter actually shown: base `filter` + search text + tags + favorites + sort.
func effective_filter() -> Dictionary:
	var f := filter.duplicate(true)
	if not _text.is_empty():
		f["text"] = (str(f.get("text", "")) + " " + _text).strip_edges()
	if not _tags.is_empty():
		var tags: Array = []
		var base: Variant = f.get("tags", [])
		if base is Array or base is PackedStringArray:
			tags.append_array(Array(base))
		for t in _tags:
			if not tags.has(t):
				tags.append(t)
		f["tags"] = tags
	if _fav_only:
		f["favorite"] = true
	if not _folder.is_empty():
		f["folder"] = _folder
	if not f.has("sort"):
		f["sort"] = _sort
	return f


func selected_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for i in list.get_selected_items():
		if i < _ids.size():
			out.append(_ids[i])
	return out


## The single selected item ({} if none or several are selected).
func selected_item() -> Dictionary:
	var sel := list.get_selected_items()
	if sel.size() != 1 or sel[0] >= _ids.size():
		return {}
	return Library.get_item(_ids[sel[0]])


## Select an item by id (if it is in the current list) and scroll to it. Returns false if it is not listed.
func select_id(id: String) -> bool:
	if _dirty and is_visible_in_tree():
		_fill()
	var idx := _row_of(id)
	if idx < 0:
		_select_after_fill = id
		return false
	list.deselect_all()
	list.select(idx, true)
	list.ensure_current_is_visible()
	_queue_selection()
	return true


## Selects an entry of the strip "recently used"; one that is folded away in the list (a variant) is reported all the same.
func show_entry(id: String) -> void:
	if not select_id(id):
		_select_after_fill = ""
		var it := Library.get_item(id)
		if not it.is_empty():
			item_selected.emit(it)


## Is something searched or filtered by the user?
func is_narrowed() -> bool:
	return not _text.is_empty() or not _tags.is_empty() or _fav_only


func clear_selection() -> void:
	list.deselect_all()
	_queue_selection()


## Ids currently listed (sorted as shown).
func listed_ids() -> PackedStringArray:
	return _ids


## Rebuild the list (debounced; happens automatically when the library or the filter changes).
func refresh() -> void:
	_dirty = true
	if _refresh_timer != null and _refresh_timer.is_inside_tree() and is_visible_in_tree():
		_refresh_timer.start()


func set_multi_select(on: bool) -> void:
	multi_select = on
	if list != null:
		list.select_mode = ItemList.SELECT_MULTI if on else ItemList.SELECT_SINGLE


func set_icon_size(px: float) -> void:
	icon_size = clampf(px, 48.0, 256.0)
	if list != null:
		_size_slider.set_value_no_signal(icon_size)
		_apply_icon_size()


## "grid" or "list". The list shows one row per item with kind, category and size columns.
func set_view_mode(mode: String) -> void:
	mode = "list" if mode == "list" else "grid"
	if mode == view_mode and (_mode_btn == null or _mode_btn.button_pressed == (mode == "list")):
		return
	view_mode = mode
	if list == null:
		return
	_mode_btn.set_pressed_no_signal(mode == "list")
	_mode_btn.icon = UI.icon("layout-grid" if mode == "list" else "list", 16)
	(_list_head as Collapsible).expanded = mode == "list"
	_fit_toolbar()
	_apply_icon_size()
	if group_variants and is_inside_tree():
		refresh()
	view_mode_changed.emit(mode)


func set_show_view_toggle(on: bool) -> void:
	show_view_toggle = on
	if _mode_btn != null:
		_mode_btn.visible = on


## True while the thumbnails are so small that the grid is shown as a compact list.
func is_compact() -> bool:
	return view_mode == "grid" and icon_size < COMPACT_BELOW


## Icon edge length (real px) the list uses right now: `icon_size` scaled for HiDPI and limited
## to what fits into the list viewport.
func effective_icon_px() -> int:
	return _px


## Largest icon_size (logical px) that still fits into the list right now.
func max_fitting_icon_size() -> float:
	return floorf(float(_fit_px(UI.s(256.0))) / maxf(UI.scale, 0.01))


func set_show_toolbar(on: bool) -> void:
	show_toolbar = on
	if _toolbar != null:
		_toolbar.visible = on


func set_show_tags(on: bool) -> void:
	show_tags = on
	if _tag_btn != null:
		_tag_btn.visible = on


## The tag button, taken out of the toolbar: the caller puts it somewhere else.
func take_tag_button() -> Button:
	_toolbar.remove_child(_tag_btn)
	_tag_btn.visible = true
	return _tag_btn


func set_show_import(on: bool) -> void:
	show_import = on
	if _import_btn != null:
		_import_btn.visible = on


## Open the native file dialog and import the chosen files (same as the import button).
func import_dialog() -> void:
	UI.pick_file(self, import_files, "open_many", import_filters(), tr("Import files"))


## Import these files; the first one is selected when they are there.
func import_files(paths: PackedStringArray) -> void:
	_await_import = true
	var opts := import_opts.duplicate(true)
	# what is imported while a folder is open and fits its category lands in it
	if Library.folders.has_folder(_folder) and not LibFolderOps.has_archive(paths):
		opts.merge(LibFolderOps.import_opts(_folder))
	Library.import_paths(paths, opts)


## File dialog filters ("*.png,*.jpg;Images" …) in the active language.
static func import_filters() -> PackedStringArray:
	var out := PackedStringArray()
	for f: Array in IMPORT_FILTERS:
		out.append("%s;%s" % [f[0], I18n.t(str(f[1]))])
	return out


func focus_search() -> void:
	_search.grab_focus()
	_search.select_all()

# ================================================================ filter widgets

## Narrow embeddings (window at minimum size, editor palettes): the size slider gives way first.
func _fit_toolbar() -> void:
	if _size_slider != null:
		_size_slider.visible = size.x >= float(UI.s(NARROW_BELOW))
		_size_slider.editable = view_mode == "grid"
		_size_slider.modulate.a = 1.0 if view_mode == "grid" else 0.35


func _on_search_text(_t: String) -> void:
	_search_timer.start()


func _apply_search() -> void:
	var t := _search.text.strip_edges()
	if t == _text:
		return
	_text = t
	filter_changed.emit()
	_fill_now()


func _on_sort(value: Variant) -> void:
	_sort = str(value)
	filter_changed.emit()
	_fill_now()


func _on_fav(on: bool) -> void:
	_fav_only = on
	filter_changed.emit()
	_fill_now()


func _on_size(v: float) -> void:
	icon_size = v
	_apply_icon_size()


## Limit an icon edge (real px) to the list viewport: an icon larger than the list itself (short
## palettes in the editors, narrow docks) would only show a clipped sliver of each image — or
## nothing at all for art with transparent margins.
func _fit_px(px: int) -> int:
	if list == null or list.size.x <= 1.0 or list.size.y <= 1.0:
		return px
	var sb := list.get_theme_stylebox("panel", LibGrid.THEME)
	var pad := Vector2.ZERO
	if sb != null:
		pad = Vector2(sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT), sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM))
	var font := list.get_theme_font("font", LibGrid.THEME)
	var line := font.get_height(list.get_theme_font_size("font_size", LibGrid.THEME)) if font != null else float(UI.s(18))
	var bar := list.get_v_scroll_bar().get_combined_minimum_size().x
	var max_w := list.size.x - pad.x - bar - UI.s(14)
	var max_h := list.size.y - pad.y - line - UI.s(12)       # icon + one caption line stay visible
	return clampi(mini(px, int(minf(max_w, max_h))), mini(px, UI.s(MIN_ICON)), px)


## Caption lines of a grid tile: two, or one in a list too low to show such a tile whole.
func _caption_lines(px: int) -> int:
	var font := list.get_theme_font("font", LibGrid.THEME)
	if font == null or list.size.y <= 1.0:
		return 2
	var line := font.get_height(list.get_theme_font_size("font_size", LibGrid.THEME))
	return 2 if px + line * 2.0 + UI.s(26) <= list.size.y else 1


func _queue_fit() -> void:
	if _fit_pending or not is_inside_tree():
		return
	_fit_pending = true
	_refit.call_deferred()


## The list was resized: icon size and list columns follow.
func _refit() -> void:
	_fit_pending = false
	if list == null:
		return
	if view_mode == "list":
		var w := _list_name_width()
		if w != list.fixed_column_width:
			list.fixed_column_width = w
		_layout_list_head()
		list.queue_redraw()
	elif not is_compact() and (_fit_px(UI.s(icon_size)) != _px or _caption_lines(_px) != list.max_text_lines):
		_apply_icon_size()
	_fit_slider()


## The slider only offers sizes that fit (no dead travel at its right end).
func _fit_slider() -> void:
	if _size_slider == null:
		return
	var fit := maxf(COMPACT_BELOW, floorf(max_fitting_icon_size() / 8.0) * 8.0)
	var top := clampf(fit, COMPACT_BELOW, 256.0)
	if not is_equal_approx(_size_slider.max_value, top):
		_size_slider.set_block_signals(true)
		_size_slider.max_value = top
		_size_slider.set_block_signals(false)
	_size_slider.set_value_no_signal(minf(icon_size, top))


func _apply_icon_size() -> void:
	var list_mode := view_mode == "list"
	var compact := is_compact()
	var px := UI.s(LIST_ICON) if list_mode else UI.s(icon_size)
	if not list_mode and not compact:
		px = _fit_px(px)
	_px = px
	list.fixed_icon_size = Vector2i(px, px)
	# Below COMPACT_BELOW the grid becomes a dense multi-column list (icon left, one caption line):
	# captions under tiny icons would be broken in the middle of words.
	list.icon_mode = ItemList.ICON_MODE_LEFT if (compact or list_mode) else ItemList.ICON_MODE_TOP
	list.max_text_lines = 1 if (compact or list_mode) else _caption_lines(px)
	list.max_columns = 1 if list_mode else 0
	if list_mode:
		list.fixed_column_width = _list_name_width()
		_layout_list_head()
	else:
		list.fixed_column_width = UI.s(COMPACT_COLUMN) if compact else maxi(px + UI.s(14), UI.s(MIN_COLUMN))
	var bucket := Library.thumb_bucket(px)
	if bucket != _bucket:
		_bucket = bucket
		_thumbed.clear()                # sharper / smaller thumbnails: ask again for the visible rows
	_fit_slider()
	_queue_visible()


# ---- list mode columns

## Columns (index into LIST_COLUMNS) that fit next to a name column of at least LIST_NAME_MIN.
func _list_column_count() -> int:
	var room := list.size.x / maxf(UI.scale, 0.01) - LIST_NAME_MIN - LIST_ICON - 40.0
	var n := 0
	for col: Array in LIST_COLUMNS:
		room -= float(col[1])
		if room < 0.0:
			break
		n += 1
	return n


func _list_columns_width() -> int:
	var w := 0
	for i in _list_column_count():
		w += UI.s(float(LIST_COLUMNS[i][1]))
	return w


## Width left for the caption: the grid trims the text to fixed_column_width, a single-column list still selects /
## highlights the full row.
func _list_name_width() -> int:
	var bar := list.get_v_scroll_bar().get_combined_minimum_size().x
	return maxi(UI.s(80), int(list.size.x - bar) - _list_columns_width() - _px - UI.s(34))


func _layout_list_head() -> void:
	var n := _list_column_count()
	for i in _head_labels.size():
		_head_labels[i].visible = i < n


## Text of the list columns for one item: kind, category, size.
static func list_cells(it: Dictionary) -> PackedStringArray:
	var kind := str(it.get("kind", ""))
	var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
	var size_text := ""
	match kind:
		"sound":
			if Store.f(meta.get("duration", 0.0)) > 0.0:
				size_text = Library.format_duration(Store.f(meta["duration"]))
		"light":
			size_text = I18n.t("%s / %s cells") % [str(snappedf(Store.f(meta.get("bright", 0)), 0.1)), str(snappedf(Store.f(meta.get("dim", 0)), 0.1))]
		"creature":
			if not str(meta.get("cr", "")).is_empty():
				size_text = I18n.t("CR %s") % str(meta["cr"])
		"composite":
			var comps: Variant = meta.get("components", {})
			var n := 0
			if comps is Dictionary:
				for k: Variant in comps:
					n += Store.i(comps[k])
			size_text = I18n.t("1 component") if n == 1 else I18n.t("%d components") % n
		_:
			if Store.i(meta.get("w", 0)) > 0:
				size_text = "%d × %d px" % [Store.i(meta["w"]), Store.i(meta.get("h", 0))]
	return PackedStringArray([Library.kind_label(kind), Library.category_label(str(it.get("category", ""))), size_text])


## Draws the kind / category / size cells of the visible rows on top of the grid (connected
## to list.drawn): one widget keeps selection, drag & drop, keyboard and lazy thumbnails.
func _draw_list_columns() -> void:
	if view_mode != "list" or _ids.is_empty() or list.item_count != _ids.size():
		return
	var cols := _list_column_count()
	if cols <= 0:
		return
	var font := list.get_theme_font("font", LibGrid.THEME)
	if font == null:
		return
	var fs := list.get_theme_font_size("font_size", LibGrid.THEME)
	var color := AppTheme.MUTED
	var scroll := list.get_v_scroll_bar().value
	var right := list.size.x - UI.s(8)                  # same right edge as the column titles
	var x0 := right - _list_columns_width()
	var r := visible_range()
	for idx in range(r.x, r.y + 1):
		var rect := list.get_item_rect(idx)
		var y := rect.position.y - scroll
		if y + rect.size.y < 0.0 or y > list.size.y:
			continue
		var cells := list_cells(Library.get_item(_ids[idx]))
		var x := x0
		var base := y + (rect.size.y - font.get_height(fs)) * 0.5 + font.get_ascent(fs)
		for c in cols:
			var w := float(UI.s(float(LIST_COLUMNS[c][1])))
			list.draw_string(font, Vector2(x, base), cells[c], HORIZONTAL_ALIGNMENT_LEFT, w - UI.s(10), fs, color)
			x += w


## Grid mode: a small kind badge in the top-left corner of every visible tile that is not a plain
## image, so "Torch" the image, the light preset and the composite asset are told apart at a glance.
## wave 12 (KEY library, N6): map FILES (map, green) and map PICTURES (grid, teal) always carry distinct badges — a map
## made from a picture shows the picture's thumbnail and name — also in the compact list (a smaller badge on the icon's
## lower right corner). Drawn on top of the grid (no extra nodes); off in the list mode (it has a Kind column).
## Prepare map: a prepared picture carries a second, small state badge in the other corner (prep_state).
func _draw_kind_badges() -> void:
	if not show_kind_badges or view_mode != "grid" or _ids.is_empty() or list.item_count != _ids.size():
		return
	var compact := is_compact()
	if not compact and _px < UI.s(56):
		return
	var scroll := list.get_v_scroll_bar().value
	var bs := float(UI.s(20))
	var glyph := 13.0
	if compact:
		bs = minf(float(UI.s(15)), float(_px) * 0.6)
		glyph = 10.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.065, 0.08, 0.82)
	sb.set_corner_radius_all(UI.s(5) if not compact else UI.s(4))
	var hsep := float(list.get_theme_constant("h_separation", LibGrid.THEME))
	var vsep := list.get_theme_constant("v_separation", LibGrid.THEME)
	var margin := list.get_theme_constant("icon_margin", LibGrid.THEME)
	var font := list.get_theme_font("font", LibGrid.THEME)
	var fsize := UI.s(11)
	var r := visible_range()
	for idx in range(r.x, r.y + 1):
		var it := Library.get_item(_ids[idx])
		var badge := badge_of(it)
		if badge.is_empty():
			continue
		var rect := list.get_item_rect(idx, false)   # (expand = true widens the last column)
		var y := rect.position.y - scroll
		if y + rect.size.y < 0.0 or y > list.size.y:
			continue
		var box: Rect2
		if compact:
			# icon on the left of the row, vertically centred; the badge sits on its lower right corner
			var icon_pos := Vector2(rect.position.x + hsep * 0.5, y + floorf((rect.size.y - float(_px)) * 0.5))
			var pic_c := LibGrid.fit_in(list.get_item_icon(idx), Rect2(icon_pos, Vector2(float(_px), float(_px))))
			var over := float(UI.s(2))
			box = Rect2(pic_c.end - Vector2(bs, bs) + Vector2(over, over), Vector2(bs, bs))
		else:
			# on the thumbnail's own top-left corner (ItemList ICON_MODE_TOP: v_separation / 2 + icon_margin, the
			# picture fitted into the px square keeping its aspect) — not on the empty band above a wide picture
			var inset := float(UI.s(4))
			var area := Rect2(Vector2(rect.position.x + floorf((rect.size.x - float(_px)) * 0.5),
				y + float(maxi(vsep, 0) / 2 + margin)), Vector2(float(_px), float(_px)))
			var pic := LibGrid.fit_in(list.get_item_icon(idx), area)
			var label := badge_label(badge)
			var tw := 0.0
			var taken := 2.0 * inset + (bs + inset if not prep_state(it).is_empty() else 0.0)
			if not label.is_empty() and font != null:
				tw = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x + float(UI.s(5))
				if bs + tw > pic.size.x - taken:
					tw = 0.0                # small tiles: the icon alone
			box = Rect2(pic.position + Vector2(inset, inset), Vector2(bs + tw, bs))
		var state := prep_state(it)
		if not state.is_empty():
			var area2 := LibGrid.fit_in(list.get_item_icon(idx), Rect2(
				Vector2(rect.position.x + hsep * 0.5, y + floorf((rect.size.y - float(_px)) * 0.5)) if compact
				else Vector2(rect.position.x + floorf((rect.size.x - float(_px)) * 0.5), y + float(maxi(vsep, 0) / 2 + margin)),
				Vector2(float(_px), float(_px))))
			var pbox := prep_badge_rect(box, area2, bs, compact)
			list.draw_style_box(sb, pbox)
			var pc := prep_color(state)
			if pc.get_luminance() < 0.45:
				pc = pc.lerp(Color.WHITE, 0.45)      # light designs have dark signal colours; the badge plate is always dark
			var ptex := UI.icon(prep_icon(state), glyph, pc)
			if ptex != null:
				list.draw_texture(ptex, (pbox.position + (pbox.size - Vector2(ptex.get_size())) * 0.5).round())
		list.draw_style_box(sb, box)
		var tex := UI.icon(badge_icon(badge, it), glyph, badge_color(badge, it))
		if tex != null:
			var ts := Vector2(tex.get_size())
			list.draw_texture(tex, (box.position + (Vector2(bs, bs) - ts) * 0.5).round())
		if not compact and box.size.x > bs + 1.0 and font != null:
			var base := box.position.y + (bs - font.get_height(fsize)) * 0.5 + font.get_ascent(fsize)
			list.draw_string(font, Vector2(box.position.x + bs - float(UI.s(2)), base).round(), badge_label(badge),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, badge_color(badge, it).lerp(Color.WHITE, 0.35))


## wave 12 (KEY library, N6): grid tiles of map files, map pictures and video maps name what they are next to the badge
## icon (dropped on tiles too small for it).
static func badge_label(badge: String) -> String:
	match badge:
		"map": return I18n.t("Map file")
		"map_picture": return I18n.t("Map picture")
		"video": return I18n.t("Video map")
	return ""


## wave 12 (KEY library, N6): the badge an item carries ("" = none: plain images): "map" (map file), "map_picture"
## (Library.is_map_picture images), otherwise the item's kind (video, light, sound, composite, creature, handout).
static func badge_of(it: Dictionary) -> String:
	var kind := str(it.get("kind", ""))
	if kind.is_empty():
		return ""
	if kind == "image":
		return "map_picture" if Library.is_map_picture(it) else ""
	return kind


## Lucide icon of a badge.
static func badge_icon(badge: String, it: Dictionary) -> String:
	return "grid-3x3" if badge == "map_picture" else Library.kind_icon_name(it)


## Signature colour of a badge (map pictures: teal, distinct from the green map files).
static func badge_color(badge: String, it: Dictionary) -> Color:
	match badge:
		"map_picture": return Color("#62c1b5")
		"light": return Color("#f2c75c")
	return Library.kind_color(it)


# ---- prepare map: what was prepared on a map picture (MapPrep; from the metadata, no file is read)

## "" (nothing prepared) | "check" (zones still marked unsure) | "ready" (its grid or ground is set, or it has zones / walls).
static func prep_state(it: Dictionary) -> String:
	if not MapPrep.has_prep(it):
		return "ready" if str(it.get("kind", "")) in ["image", "video"] and (MapFit.has_align(it) or MapPrep.has_ground(it)) else ""
	return "check" if Store.i((it["meta"]["prep"] as Dictionary).get("unsure", 0)) > 0 else "ready"


static func prep_icon(state: String) -> String:
	match state:
		"check": return "triangle-alert"
		"ready": return "circle-check"
	return "circle"


static func prep_color(state: String) -> Color:
	match state:
		"check": return AppTheme.WARNING
		"ready": return AppTheme.SUCCESS
	return AppTheme.MUTED


## "Not prepared yet" / "Prepared · grid set, ground set" / "3 areas to check · 24 walls, 2 doors" (translated).
## `sep` stands between the state and the counts.
static func prep_text(it: Dictionary, sep: String = " · ") -> String:
	var state := prep_state(it)
	if state.is_empty():
		return I18n.t("Not prepared yet")
	var n := MapPrep.wall_count(it)
	var parts := PackedStringArray()
	if MapFit.has_align(it):
		parts.append(I18n.t("grid set"))
	if MapPrep.has_ground(it):
		parts.append(I18n.t("ground set"))
	for row: Array in [["walls", "1 wall", "%d walls"], ["doors", "1 door", "%d doors"], ["windows", "1 window", "%d windows"]]:
		var c := int(n[row[0]])
		if c > 0:
			parts.append(I18n.t(row[1]) if c == 1 else I18n.t(row[2]) % c)
	var head := I18n.t("Prepared")
	if state == "check":
		var u := Store.i((it["meta"]["prep"] as Dictionary).get("unsure", 0))
		head = I18n.t("1 area to check") if u == 1 else I18n.t("%d areas to check") % u
	return head + (sep + ", ".join(parts) if not parts.is_empty() else "")


## Where the state badge goes on a thumbnail `pic`: its upper right corner (tiles) / upper left corner (compact list) —
## opposite the kind badge `kind_box`. Beside or below that one when the picture is too small for both corners.
static func prep_badge_rect(kind_box: Rect2, pic: Rect2, bs: float, compact: bool) -> Rect2:
	var gap := float(UI.s(2))
	if compact:
		var c := Rect2(pic.position - Vector2(gap, gap), Vector2(bs, bs))
		if not c.intersects(kind_box):
			return c
		return Rect2(Vector2(kind_box.position.x - bs - 1.0, kind_box.position.y), c.size) if pic.size.x >= pic.size.y \
			else Rect2(Vector2(kind_box.position.x, kind_box.position.y - bs - 1.0), c.size)
	var inset := float(UI.s(4))
	var r := Rect2(Vector2(pic.end.x - inset - bs, pic.position.y + inset), Vector2(bs, bs))
	if r.intersects(kind_box.grow(1.0)):
		r.position = Vector2(kind_box.position.x, kind_box.end.y + gap)
	return r


## State badge of the tile under a list position ("" if none) — for tests.
func prep_badge_at(idx: int) -> String:
	if idx < 0 or idx >= _ids.size() or not show_kind_badges or view_mode != "grid":
		return ""
	return prep_state(Library.get_item(_ids[idx]))


## Badge of the tile under a list position ("" if none) — for tooltips / tests.
func kind_badge_at(idx: int) -> String:
	if idx < 0 or idx >= _ids.size():
		return ""
	if not show_kind_badges or view_mode != "grid":
		return ""
	return badge_of(Library.get_item(_ids[idx]))


func _on_import_pressed() -> void:
	import_dialog()


func _build_tag_menu() -> void:
	var pm := _tag_btn.get_popup()
	pm.clear()
	var counts := Library.tag_counts(filter)
	var tags: Array = counts.keys()
	for t in _tags:
		if not tags.has(t):
			tags.append(t)
	tags.sort_custom(func(a: String, b: String) -> bool:
		var sa := _tags.has(a)
		var sb := _tags.has(b)
		if sa != sb:
			return sa
		var ca := int(counts.get(a, 0))
		var cb := int(counts.get(b, 0))
		if ca != cb:
			return ca > cb
		return a.naturalnocasecmp_to(b) < 0)
	if tags.size() > 250:
		tags.resize(250)
	_tag_menu_tags = tags
	if tags.is_empty():
		pm.add_item(tr("No tags yet"))
		pm.set_item_disabled(0, true)
		return
	for t: String in tags:
		pm.add_check_item("%s  (%d)" % [t, int(counts.get(t, 0))])
		pm.set_item_checked(pm.item_count - 1, _tags.has(t))
	if not _tags.is_empty():
		pm.add_separator()
		pm.add_item(tr("Reset tag filter"))


func _on_tag_menu(idx: int) -> void:
	var pm := _tag_btn.get_popup()
	if idx >= _tag_menu_tags.size():
		_tags.clear()
		pm.hide()
	else:
		var t: String = _tag_menu_tags[idx]
		if _tags.has(t):
			_tags.erase(t)
		else:
			_tags.append(t)
		pm.set_item_checked(idx, _tags.has(t))
	_update_tag_button()
	filter_changed.emit()
	_fill_now()


func _update_tag_button() -> void:
	_tag_btn.text = I18n.t("Tags##library") if _tags.is_empty() else tr("Tags (%d)") % _tags.size()
	_tag_btn.tooltip_text = tr("Filter by tags") if _tags.is_empty() else tr("Filter: %s") % ", ".join(PackedStringArray(_tags))

# ================================================================ list

func _refresh_if_visible() -> void:
	if _dirty and is_visible_in_tree():
		_fill()
	elif is_visible_in_tree():
		_queue_visible()


func _fill_now() -> void:
	_dirty = true
	if is_visible_in_tree():
		_fill()


func _fill() -> void:
	_dirty = false
	_refresh_timer.stop()
	var keep := selected_ids()
	var scroll := list.get_v_scroll_bar().value
	_gen += 1
	_ids = PackedStringArray()
	list.clear()
	_index_of.clear()
	_thumbed.clear()
	if not Library.is_loaded():
		_overlay.text = tr("Loading library …")
		_overlay.visible = true
		_status.text = ""
		return
	var eff := effective_filter()
	var filter_key := var_to_str(eff)
	var same_filter := filter_key == _filter_key
	_filter_key = filter_key
	_ids = Library.organizer.search(eff) if group_variants else Library.query_ids(eff)
	if recent_order:
		var ordered := PackedStringArray()
		for id: String in Library.organizer.recent():
			if _ids.has(id):
				ordered.append(id)
		_ids = ordered
	elif group_variants and view_mode == "grid":
		_ids = Library.organizer.collapse(_ids, expanded_groups)
	list.set_count(_ids.size())
	_overlay.visible = _ids.is_empty()
	if _ids.is_empty():
		var narrowed := is_narrowed()
		_overlay.text = tr("Nothing matches this search.") if narrowed else tr("No entries yet.\nDrop files here or import them.")
		if not narrowed and not _folder.is_empty():
			_overlay.text = tr("Every entry lies in a folder.") if _folder == LibFolders.NONE else tr("This folder is empty.\nDrag entries onto it or drop files here.")
	var want := _select_after_fill
	_select_after_fill = ""
	if not want.is_empty() and _row_of(want) >= 0:
		list.select(_row_of(want), true)
		list.ensure_current_is_visible.call_deferred()
	else:
		var first := true
		for id in keep:
			var row := _row_of(id)
			if row >= 0:
				list.select(row, first or not multi_select)
				first = false
		if same_filter:
			_restore_scroll.call_deferred(scroll)
	_update_status()
	_recent.refresh()
	_queue_selection()
	_queue_visible()


## Row of an id in the current list (-1 = not listed).
func _row_of(id: String) -> int:
	if _index_of.is_empty():
		for i in _ids.size():
			_index_of[_ids[i]] = i
	return _index_of.get(id, -1)


func _restore_scroll(v: float) -> void:
	list.get_v_scroll_bar().value = v


static func _title(it: Dictionary) -> String:
	return ("★ " if it.get("favorite", false) == true else "") + str(it.get("name", ""))


func _update_status() -> void:
	var n := _ids.size()
	var text := tr("1 entry") if n == 1 else tr("%d entries") % n
	var sel := list.get_selected_items().size()
	if sel > 1:
		text += " · " + tr("%d selected") % sel
	_status.text = text


func _on_item_changed(id: String) -> void:
	if _dirty:
		return                          # filled again anyway
	var idx := _row_of(id)
	if (idx >= 0) != Library.matches(id, effective_filter()):
		refresh()
	elif idx >= 0:
		list.refresh_item(idx)
		_thumbed.erase(idx)
		_queue_visible()


func _on_import_finished(result: Dictionary) -> void:
	if not _await_import:
		return
	_await_import = false
	var id := str(result.get("primary_id", ""))
	if id.is_empty() and not (result.get("item_ids", []) as Array).is_empty():
		id = str(result["item_ids"][0])
	if id.is_empty() and not (result.get("duplicate_ids", []) as Array).is_empty():
		id = str(result["duplicate_ids"][0])
	if not id.is_empty():
		_select_after_fill = id
		refresh()

# ---- selection

func _queue_selection() -> void:
	if _sel_pending:
		return
	_sel_pending = true
	_emit_selection.call_deferred()


func _emit_selection() -> void:
	_sel_pending = false
	var ids := selected_ids()
	_update_status()
	if ids == _last_sel:
		return
	_last_sel = ids
	selection_changed.emit(ids)
	if ids.size() == 1:
		var it := Library.get_item(ids[0])
		if not it.is_empty():
			item_selected.emit(it)


func _on_activated(idx: int) -> void:
	if idx >= 0 and idx < _ids.size():
		var it := Library.get_item(_ids[idx])
		if not it.is_empty():
			Library.organizer.remember(str(it["id"]))
			item_activated.emit(it)


func _on_item_clicked(idx: int, _pos: Vector2, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT and idx >= 0 and idx < _ids.size():
		_last_sel = PackedStringArray(["\t"])       # force a selection update before the menu opens
		_emit_selection()
		var it := Library.get_item(_ids[idx])
		if not it.is_empty():
			context_requested.emit(it)

# ---- drag & drop

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and not _dragged.is_empty():      # dropped somewhere it is good for: it was used
		if is_inside_tree() and get_viewport().gui_is_drag_successful():
			Library.organizer.remember(_dragged)
		_dragged = ""


func _get_drag_data(_at_position: Vector2) -> Variant:
	return _drag_from_list(list.get_local_mouse_position())


func _drag_from_list(at: Vector2) -> Variant:
	var idx := list.get_item_at_position(at, true)
	if idx < 0 or idx >= _ids.size():
		return null
	var id := _ids[idx]
	var it := Library.get_item(id)
	if it.is_empty():
		return null
	var ids := Array(selected_ids())
	if not ids.has(id):
		ids = [id]
	if get_viewport().gui_is_dragging():
		var pic := list.get_item_icon(idx)
		DragCard.put(self, str(it["name"]), pic if pic != null else "file", ids.size())
		_dragged = id
	return {"type": "library_item", "id": id, "ids": ids, "kind": str(it["kind"]), "category": str(it["category"])}

# ---- lazy thumbnails

func _queue_visible() -> void:
	if _visible_pending or not is_inside_tree():
		return
	_visible_pending = true
	_load_visible.call_deferred()


## Rows on screen plus a margin above and below (their thumbnails are loaded ahead).
func visible_range() -> Vector2i:
	if list.item_count != _ids.size():
		return Vector2i(0, -1)
	return list.visible_rows(list.size.y * 0.6)


func _load_visible() -> void:
	_visible_pending = false
	if not is_visible_in_tree() or _ids.is_empty():
		return
	var r := visible_range()
	var px := maxi(_px, 1)
	for idx in range(r.x, r.y + 1):
		if _thumbed.has(idx):
			continue
		_thumbed[idx] = true
		var id := _ids[idx]
		if Library.has_item(id):
			Library.request_thumbnail(id, _on_thumb.bind(id, _gen), px)
	if _thumbed.size() > 1500:
		# far away rows fall back to the placeholder so the thumbnail cache can evict them
		for idx: int in _thumbed.keys():
			if idx < r.x - 400 or idx > r.y + 400:
				_thumbed.erase(idx)
				list.reset_item_icon(idx)


func _on_thumb(tex: Texture2D, id: String, gen: int) -> void:
	if gen != _gen:
		return
	var idx := _row_of(id)
	if idx < 0:
		return
	if tex == null:
		# the request was dropped (queue overflow while scrolling): ask again — right away when the
		# row is still on screen, there may be no redraw that would trigger it otherwise
		_thumbed.erase(idx)
		_queue_visible()
		return
	if not _thumbed.has(idx):
		return
	# a failed bucket answers with the placeholder tile: never let it replace a real thumbnail
	# (e.g. the smaller one that is already shown while a sharper one was requested)
	var it := Library.get_item(id)
	var placeholder := Library.kind_icon(it)
	if tex == placeholder and list.get_item_icon(idx) != null and list.get_item_icon(idx) != placeholder:
		return
	list.set_item_icon(idx, tex)

func _group_rect(i: int) -> Rect2:
	var rect := list.get_item_rect(i, false)
	return Rect2(rect.end.x - UI.s(32), rect.position.y - list.get_v_scroll_bar().value + UI.s(3), UI.s(28), UI.s(21))


func _draw_groups() -> void:
	if not group_variants or view_mode != "grid" or list.item_count != _ids.size() or is_compact():
		return
	var r := visible_range()
	for i in range(r.x, r.y + 1):
		var g := Library.organizer.group(_ids[i])
		if g.is_empty():
			continue
		var rect := _group_rect(i)
		list.draw_rect(rect, AppTheme.ACCENT if expanded_groups.has(g.id) else Color(0.06, 0.1, 0.1, 0.9))
		list.draw_string(ThemeDB.fallback_font, rect.position + UI.sv(0, 15), str(g.items.size()), HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, UI.s(13), Color.BLACK if expanded_groups.has(g.id) else Color.WHITE)


func _toggle_group(i: int, pos: Vector2) -> bool:
	if not group_variants or is_compact() or view_mode != "grid" or not _group_rect(i).has_point(pos):
		return false
	var g := Library.organizer.group(_ids[i])
	if g.is_empty():
		return false
	if not expanded_groups.erase(g.id):
		expanded_groups[g.id] = true
	refresh()
	return true
