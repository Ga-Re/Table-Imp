extends Control
## Library view (view id "library"): kind / collection / tag rail on the left, thumbnail grid in the
## middle (AssetBrowser), detail pane on the right (LibDetail). Import by toolbar or drag & drop.
## Navigation: App.navigate("library", {kind, text, item_id, folder})
##   kind: all | map | map_image | video | image | surface | token | effect | sound | light | composite | creature | handout
##         | conditions (moved: leads to the Compendium, type "Conditions" – the Library holds no assignments)
## The rail's categories unfold to the user's own folders (Library.folders, LibFolderTree): click = show it, drag = move, right
## click / F2 / Delete, files from the Finder dropped onto a row are imported there. Place and unfolded rows are remembered.
##   wave 12 (KEY library, N6): "map" = map FILES only, "map_image" = map pictures + video maps (Library.is_map_picture)

## Labels are English source strings, translated where the rail is filled.
const RAIL := [
	{"key": "all", "label": "All", "icon": "layout-grid", "filter": {}},
	{"key": "map", "label": "Maps", "icon": "map", "filter": {"kind": "map"}},
	{"key": "map_image", "label": "Map pictures", "icon": "grid-3x3", "filter": {"map_picture": true}},
	{"key": "video", "label": "Videos", "icon": "film", "filter": {"kind": "video"}},
	{"key": "image", "label": "Images / objects", "icon": "image", "filter": {"kind": "image", "category": ["object", "portal", "wall", "light_texture", "portrait", "other", ""]}},
	{"key": "surface", "label": "Terrain & textures", "icon": "mountain", "filter": {"kind": "image", "category": ["texture", "terrain", "path", "pattern", "roof"]}},
	{"key": "token", "label": "Tokens", "icon": "circle-dot", "filter": {"kind": "image", "category": "token"}},
	{"key": "effect", "label": "Effects", "icon": "sparkles", "filter": {"kind": "image", "category": "effect"}},
	{"key": "sound", "label": "Sounds", "icon": "volume-2", "filter": {"kind": "sound"}},
	{"key": "light", "label": "Lights", "icon": "lightbulb", "filter": {"kind": "light"}},
	{"key": "composite", "label": "Assets (composite)", "icon": "component", "filter": {"kind": "composite"}},
	{"key": "creature", "label": "Creatures", "icon": "skull", "filter": {"kind": "creature"}},
	{"key": "handout", "label": "Handouts", "icon": "file-image", "filter": {"kind": "handout"}},
]
## Rail entries that offer a category chip row above the grid: rail key -> categories.
const SUB_CATEGORIES := {
	"surface": ["terrain", "path", "pattern", "roof", "texture"],
	"image": ["object", "portal", "wall", "light_texture", "portrait", "other"],
	"sound": ["ambience", "music", "sfx"],
}
## wave 12 (KEY library, N6): chip rows that filter by more than a category: rail key -> [[chip key, English label,
## filter merged over the rail filter]].
const SUB_FILTERS := {
	"map_image": [["image", "Pictures", {"kind": "image"}], ["video", "Video maps", {"kind": "video"}],
		[TODO_CHIP, "Not prepared", {}]],
}
## Prepare map: the chip with the map pictures nobody prepared yet (its filter: _todo_filter).
const TODO_CHIP := "unprepared"
const PLACE_KEY := "library/place"            # {workspace: {rail, folder, open}}: shown last, unfolded rows (LibFolderTree.open)
const PLACES := 12                            # so many workspaces are remembered
const RAIL_KEY := "library/rail_width"        # logical px, set with the divider
const RAIL_WIDTH := 206.0                     # wide enough for the longest German rail entry plus its count
const RAIL_WIDE := 280.0                      # first width when the view is WIDE_FROM wide
const WIDE_FROM := 1300.0                      # width of the view without the menu bar (logical px)

var _browser: AssetBrowser
var _detail: LibDetail
var _panel: VBoxContainer
var _pinned := false
var _floating_details: AcceptDialog
var _tray := LibTray.new()
var _special := {}
var _types := {}
var _biomes := {}
var _facets := UI.flow([], 4)
var _special_row := UI.hbox()
var _shortcuts := UI.vbox([], 2)
var _kinds: LibFolderTree               # categories with their own folders
var _folder := ""                      # own folder inside the current rail entry ("" = all, LibFolders.NONE = in no folder)
var _parked := ""                      # the folder that was shown before folders.json could not be read
var _place_of := ""                    # workspace the place was recalled for
var _offer: LibFolderOffer
var _split: HSplitContainer
var _suggest_btn: Button
var _folder_new: Button
var _rail: ScrollContainer
var _cols: ItemList
var _tags: ItemList
var _tag_search: LineEdit
var _tag_reset: Button
var _subtitle: Label
var _progress: ProgressBar
var _progress_label: Label
var _progress_row: Collapsible
var _cat_bar: Collapsible
var _cat_flow: HFlowContainer
var _cat_bar_key := ""
var _sub_cat := ""                     # category chip chosen inside the current rail entry ("" = all)
var _rail_timer: Timer

var _rail_key := "all"
var _browse_area: Control               # grid + detail (hidden while the condition manager shows)
var _collection := ""
var _sel_tags: Array = []
var _col_ids: Array = []               # row -> collection id ("" = all)
var _tag_rows: Array = []              # row -> tag
var _rail_dirty := true
var _await_import := false
var _pending_open: Dictionary = {}


func _ready() -> void:
	var import_btn := _menu_button(tr("Import …"), "download", [
		[tr("Files …"), "file-plus", _import_files_dialog],
		[I18n.t("Example variants …"), "layers", func() -> void: LibVariants.examples(self)],
		[tr("Folder …"), "folder-open", _import_folder_dialog],
	], true)
	import_btn.tooltip_text = tr("Import images, sounds, video maps, archives (ZIP, 7z, RAR), Dungeondraft packs and Universal VTT maps.\nYou can also drop files onto the window.")
	var new_btn := _menu_button(tr("New"), "plus", [
		[tr("Map"), "map", _new_map],
		[I18n.t("Encounter sets"), "layers", _sets],
		[I18n.t("Smart folder"), "sparkles", _rule],
		[tr("Texture biome …"), "trees", func() -> void: LibBiomeEditor.edit(self)],
		[tr("Composite asset"), "component", _new_composite],
		[tr("Creature"), "skull", _new_creature],
		[tr("Light preset"), "lightbulb", _new_light],
		null,
		[tr("Folder"), "folder-plus", _new_folder],
		[tr("Collection"), "boxes", _new_collection],
	])
	var grounds_btn := UI.button(tr("Grounds & footsteps …"), "footprints", func() -> void: LibGroundsPanel.open_dialog(self), "Flat", tr("Sounds, colours and own grounds"))
	grounds_btn.name = "OpenGrounds"
	var header := UI.header(tr("Library"), [grounds_btn, new_btn, import_btn], tr("Maps, images, videos, tokens, sounds, lights, assets and creatures"))
	_subtitle = header.get_child(0).get_child(1) as Label

	_progress = ProgressBar.new()
	_progress.show_percentage = false
	_progress.custom_minimum_size = UI.sv(220, 6)
	_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress_label = UI.muted("")
	_progress_row = UI.collapsible(UI.hbox([UI.icon_rect("loader", 16, AppTheme.ACCENT), _progress, _progress_label], 10), false)

	_browser = AssetBrowser.new()
	_browser.multi_select = true
	_browser.group_variants = true
	_browser.show_tags = false
	_browser.folder_mode = "off"          # the rail shows the folders
	_browser.icon_size = Store.f(App.get_setting("library_icon_size", 104.0), 104.0)
	_browser.view_mode = str(App.get_setting("library_view_mode", "grid"))
	_browser.view_mode_changed.connect(func(mode: String) -> void: App.set_setting("library_view_mode", mode))
	_browser.selection_changed.connect(_on_selection)
	_browser.item_activated.connect(_on_activated)
	_browser.context_requested.connect(_on_context)
	_browser.list.gui_input.connect(_on_list_input)

	_detail = LibDetail.new()
	_detail.explorer = true
	_detail.custom_minimum_size.x = UI.s(330)
	_detail.size_flags_horizontal = Control.SIZE_FILL
	_detail.action_requested.connect(_on_action)

	# category chips of the current rail entry (folds away when the entry has none)
	_cat_flow = UI.flow([], 4)
	_cat_bar = UI.collapsible(_cat_flow, false)
	_offer = LibFolderOffer.new()
	var middle := UI.vbox([_offer, _special_row, _facets, _cat_bar, _browser], 6)
	_special_row.hide()
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pin := UI.icon_button("bookmark", I18n.t("Pin details"), func() -> void:
		_pinned = not _pinned
		App.set_setting("library_pin", _pinned))
	pin.toggle_mode = true
	_pinned = App.get_setting("library_pin", false)
	pin.button_pressed = _pinned
	var close := UI.icon_button("x", I18n.t("Close"), func() -> void:
		_pinned = false
		pin.button_pressed = false
		App.set_setting("library_pin", false)
		_browser.clear_selection()
		_panel.hide())
	_panel = UI.vbox([UI.hbox([UI.h3(I18n.t("Details")), UI.spacer(), pin, close]), _detail], 4)
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.size_flags_horizontal = Control.SIZE_FILL
	_panel.visible = _pinned
	var right := UI.hsplit(middle, _panel, 0)
	_browse_area = right
	var body := UI.hsplit(_build_rail(), right, 0)
	_split = body
	body.drag_ended.connect(func() -> void: App.set_setting(RAIL_KEY, roundf(_rail.size.x / UI.s(100.0) * 100.0)))
	body.resized.connect(_fit_rail)
	_tray.setup("", "", true)
	_tray.activated.connect(_use)
	add_child(UI.full_rect(UI.margin(UI.vbox([header, _progress_row, body, _tray], 10), AppDesign.view_margin(20))))

	_rail_timer = Timer.new()
	_rail_timer.one_shot = true
	_rail_timer.wait_time = 0.2
	_rail_timer.timeout.connect(_refresh_rail_if_visible)
	add_child(_rail_timer)

	Library.changed.connect(_mark_rail_dirty)
	Library.organizer.changed.connect(_organizer_changed)
	_refresh_shortcuts()
	Library.loaded.connect(_on_library_loaded)
	Library.item_changed.connect(func(_id: String) -> void: _mark_rail_dirty())
	Library.folders.changed.connect(_on_folders_changed)
	Library.import_progress.connect(_on_import_progress)
	Library.import_finished.connect(_on_import_finished)
	Library.video_progress.connect(_on_video_progress)
	visibility_changed.connect(_on_visibility)
	_recall_place()
	_apply_filter()
	_refresh_rail_if_visible()


func _exit_tree() -> void:
	if _browser != null:
		App.set_setting("library_icon_size", _browser.icon_size)

# ================================================================ view contract

## args: {kind, text, item_id, folder (id of an own folder: its category opens by itself)}
func open(args: Dictionary) -> void:
	if args.has("tray_session"):
		_tray.cid = args.tray_campaign
		_tray.sid = args.tray_session
		_tray.refresh()
	if args.is_empty():
		return
	if not Library.is_loaded():
		_pending_open = args.duplicate()
		return
	_pending_open = {}
	var changed := false
	if args.has("kind"):
		changed = true
		_types.clear()
		_biomes.clear()
		_special = {}
		_special_row.hide()
		_browser.recent_order = false
		var key := str(args["kind"])
		if key.is_empty():
			key = "all"
		if key == "conditions":
			# the Library holds pictures, sounds and assets; conditions (an assignment) live in the Compendium
			App.navigate("compendium", {"type": "condition"})
			return
		for r in RAIL:
			if r["key"] == key and (_rail_key != key or not _folder.is_empty()):
				_rail_key = key
				_sub_cat = ""
				_folder = ""
				changed = true
	if Library.folders.has_folder(str(args.get("folder", ""))):
		_folder = str(args["folder"])
		_rail_key = str(Library.folders.get_folder(_folder)["cat"])
		_sub_cat = ""
		changed = true
	if args.has("text"):
		_browser.set_text(str(args["text"]))
	if changed:
		_sel_tags.clear()
		_apply_filter()
		_refresh_rail()
	var id := str(args.get("item_id", ""))
	if not id.is_empty():
		_show_item(id)


func handle_files_dropped(files: PackedStringArray) -> bool:
	_import(files)
	return true


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not (event is InputEventKey) or not event.pressed:
		return
	var e := event as InputEventKey
	if ((e.meta_pressed or e.ctrl_pressed) and e.keycode == KEY_F) or (e.keycode == KEY_SLASH and not get_viewport().gui_get_focus_owner() is LineEdit):
		_browser.focus_search()
		accept_event()
	elif UI.is_cmd_key(e, KEY_Z):
		if LibFolderOps.undo(_browser.list):
			accept_event()
	elif UI.is_cmd_key(e, KEY_Z, true):
		if LibFolderOps.redo(_browser.list):
			accept_event()


func _on_visibility() -> void:
	if is_visible_in_tree():
		_refresh_rail_if_visible()
	elif _browser != null:
		App.set_setting("library_icon_size", _browser.icon_size)


func _on_library_loaded() -> void:
	_types.clear()
	_biomes.clear()
	_special = {}
	_special_row.hide()
	_browser.recent_order = false
	_browser.expanded_groups.clear()
	_refresh_shortcuts()
	if _place_of != App.workspace:       # another workspace: what was shown there last
		_recall_place()
	_apply_filter()
	_mark_rail_dirty()
	if not _pending_open.is_empty():
		open.call_deferred(_pending_open)

# ================================================================ rail

func _build_rail() -> Control:
	_kinds = LibFolderTree.new()
	_kinds.name = "Folders"
	_kinds.editable = true
	_kinds.open_changed.connect(_keep_place)
	_kinds.picked.connect(func(key: String, folder: String) -> void: _go_to.call_deferred(key, folder))
	_kinds.menu_requested.connect(func(key: String, folder: String) -> void:
		var items := rail_menu(key, folder)
		if not items.is_empty():
			UI.context_menu(self, items))
	_kinds.key_action.connect(func(action: String, folder: String) -> void:
		if action == "rename":
			LibFolderOps.rename(self, _browser.list, folder)
		else:
			LibFolderOps.remove(self, _browser.list, folder))
	_kinds.items_dropped.connect(func(ids: Array, folder: String) -> void: LibFolderOps.assign(_browser.list, ids, folder))
	_kinds.folder_dropped.connect(func(folder: String, parent: String) -> void: LibFolderOps.move_folder(_browser.list, folder, parent))
	_kinds.height_changed.connect(_fit_folders)
	FileDrop.on(_kinds, _drop_on_folder)
	_suggest_btn = UI.icon_button("wand-sparkles", tr("Suggest folders for this category"), func() -> void: _suggest(_cat()), 15)
	_suggest_btn.name = "SuggestFolders"
	_folder_new = UI.icon_button("folder-plus", tr("Create a new folder"), _new_folder, 15)
	_folder_new.name = "NewFolder"
	var kind_head := UI.hbox([UI.label(tr("CATEGORIES"), "Small"), _suggest_btn, _folder_new], 4)
	(kind_head.get_child(0) as Label).clip_text = true
	(kind_head.get_child(0) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_cols = _rail_list()
	_cols.custom_minimum_size.y = UI.s(60)       # fitted to its rows (max. 7) in _fit_collections()
	_cols.allow_rmb_select = true
	FileDrop.on(_cols, func(files: PackedStringArray) -> bool:      # onto a collection: into it
		var i := _cols.get_item_at_position(_cols.get_local_mouse_position(), true)
		return drop_on_collection(str(_col_ids[i]) if i >= 0 and i < _col_ids.size() else "", files))
	_cols.item_selected.connect(func(i: int) -> void:
		_collection = str(_col_ids[i]) if i < _col_ids.size() else ""
		_apply_filter()
		_refresh_rail.call_deferred())
	_cols.item_clicked.connect(func(i: int, _p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT and i < _col_ids.size() and not str(_col_ids[i]).is_empty():
			_collection_menu(str(_col_ids[i])))
	var col_head := UI.hbox([UI.label(tr("COLLECTIONS"), "Small"), UI.spacer(), UI.icon_button("plus", tr("Create a new collection"), _new_collection, 15)], 4)

	_tag_search = UI.search_box(tr("Filter tags …"), func(_t: String) -> void: _refresh_tags())
	_tags = _rail_list()
	_tags.select_mode = ItemList.SELECT_TOGGLE
	_tags.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tags.custom_minimum_size.y = UI.s(72)          # the rail fits the smallest window (680 px high)
	_tags.multi_selected.connect(_on_tag_toggled)
	_tag_reset = UI.icon_button("x", tr("Reset tag filter"), func() -> void:
		_sel_tags.clear()
		_apply_filter()
		_refresh_rail(), 15)
	_tag_reset.visible = false
	var tag_head := UI.hbox([UI.label(tr("TAGS"), "Small"), UI.spacer(), _tag_reset], 4)

	var hover := UI.icon_button("eye", I18n.t("Hover preview"), func() -> void: App.set_setting("library_hover", not App.get_setting("library_hover", true)), 15)
	hover.toggle_mode = true
	hover.button_pressed = App.get_setting("library_hover", true)
	var quick := UI.hbox([UI.label(I18n.t("Quick access"), "Small"), UI.spacer(), UI.icon_button("filter", I18n.t("Filter"), _filters, 15), hover, UI.icon_button("sparkles", I18n.t("Smart folder"), _rule, 15)])
	var v := UI.vbox([quick, _shortcuts, _section(kind_head, SoftEdge.wrap(_kinds), "categories"),
		_section(col_head, SoftEdge.wrap(_cols), "collections"), _section(tag_head, UI.vbox([_tag_search, SoftEdge.wrap(_tags)]), "tags")], 6)
	v.custom_minimum_size.x = UI.s(RAIL_WIDTH)
	# gate (token art B2): with "Effects" and "Conditions" the rail is taller than the smallest window (680 px) once there
	# are a few collections – it scrolls then instead of pushing the tag list out of the window
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sc := ScrollContainer.new()
	sc.name = "RailScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	_rail = sc
	sc.resized.connect(_fit_folders)
	return sc


## The category list is as tall as its rows, but leaves room for the lists below it: then it scrolls by itself (11 rows at least).
func _fit_folders() -> void:
	if _kinds == null or _kinds.get_root() == null or _rail == null:
		return
	var all := _kinds.content_height()
	var row := all / maxf(1.0, _kinds.shown_rows())
	var rest := (_rail.get_child(0) as Control).get_combined_minimum_size().y - _kinds.get_combined_minimum_size().y
	var want := minf(all, maxf(row * 11.0, _rail.size.y - rest))
	if not is_equal_approx(want, _kinds.custom_minimum_size.y):
		_kinds.custom_minimum_size.y = want


## Folder category of the current rail entry, "" = none ("All").
func _cat(key: String = _rail_key) -> String:
	return "map_image" if key == "video" else ("" if key == "all" else key)


## Show a category ("" = everything in it) or one of its folders.
func _go_to(key: String, folder: String) -> void:
	if key == _rail_key and folder == _folder and _special.is_empty() and _types.is_empty():
		return
	_special = {}
	_special_row.hide()
	_browser.recent_order = false
	_types.clear()
	if key != _rail_key:
		_sub_cat = ""
	_rail_key = key
	_folder = folder
	_keep_place()
	_apply_filter()
	_refresh_rail()


## Not while the folders are unknown (loading, damaged file): the place would be forgotten.
func _keep_place() -> void:
	if not Library.is_loaded() or Library.folders.broken or _place_of != App.workspace:
		return
	var all := _places()
	all.erase(App.workspace)            # the newest last
	all[App.workspace] = {"rail": _rail_key, "folder": _folder,
		"open": _kinds.open.keys().filter(func(k: String) -> bool: return k.begins_with("k:") or Library.folders.has_folder(k))}
	while all.size() > PLACES:
		all.erase(all.keys()[0])
	App.set_setting(PLACE_KEY, all)


static func _places() -> Dictionary:
	var v: Variant = App.get_setting(PLACE_KEY, {})
	return (v as Dictionary).duplicate() if v is Dictionary else {}


func _recall_place() -> void:
	_place_of = App.workspace
	_parked = ""
	_folder = ""
	_sub_cat = ""
	_kinds.open.clear()
	var p: Variant = _places().get(App.workspace)
	if not (p is Dictionary):
		return
	for key: Variant in p["open"] if p.get("open") is Array else []:
		_kinds.open[str(key)] = true
	for r in RAIL:
		if str(r["key"]) == str(p.get("rail", "")):
			_rail_key = str(r["key"])
			_folder = str(p.get("folder", ""))


## Width of the rail: as the user left it, else wider in a wide window.
func _fit_rail() -> void:
	var w := Store.f(App.get_setting(RAIL_KEY, 0.0))
	if w <= 0.0:
		w = RAIL_WIDE if _split.size.x >= UI.s(WIDE_FROM) else RAIL_WIDTH
	_split.split_offset = UI.s(w)         # the rail does not expand: the offset is its width


## The folder that is shown was deleted (or belongs to another workspace): its category.
func _check_folder() -> bool:
	if _folder.is_empty() or not Library.is_loaded() or LibFolderButton.usable(_rail_filter(), _folder) == _folder:
		return true
	if Library.folders.broken:
		_parked = _folder
	_folder = ""
	_keep_place()
	return false


func _on_folders_changed() -> void:
	_refresh_shortcuts()
	if not _parked.is_empty() and not Library.folders.broken:      # restored: back to where the user was
		if _folder.is_empty() and Library.folders.has_folder(_parked) and str(Library.folders.get_folder(_parked)["cat"]) == _cat():
			_folder = _parked
			_apply_filter()
		_parked = ""
	if not _check_folder():
		_apply_filter()
	_mark_rail_dirty()
	_refresh_rail_if_visible()


## Menu of a row of the rail ([label, icon, callable] / null).
func rail_menu(key: String, folder: String) -> Array:
	var cat := _cat(key)
	if cat.is_empty() or folder == LibFolders.NONE:
		return []
	var host := _browser.list
	var items: Array = [[tr("New folder …") if folder.is_empty() else tr("New subfolder …"), "folder-plus", func() -> void: _make_folder(key, folder)]]
	if folder.is_empty():
		items.append([I18n.t("Smart folder"), "sparkles", func() -> void: LibExplorer.rule(self, RAIL, key, {})])
		items.append([tr("Suggest folders …"), "wand-sparkles", func() -> void: _suggest(cat)])
		return items
	var starred := Library.organizer.records("stars").has(folder)
	items.append([I18n.t("Unpin folder") if starred else I18n.t("Pin folder"), "bookmark", func() -> void: Library.organizer.put("stars", folder, {} if starred else {"key": key})])
	items.append([tr("Rename …"), "pencil", func() -> void: LibFolderOps.rename(self, host, folder)])
	items.append([tr("Symbol and colour …"), "palette", func() -> void: LibFolderOps.look(self, host, folder)])
	items.append([tr("Move folder …"), "move", func() -> void: LibFolderOps.choose_parent(self, host, folder)])
	items.append(null)
	items.append([tr("Delete folder …"), "trash-2", func() -> void: LibFolderOps.remove(self, host, folder)])
	return items


## "Folder" / "+": below what is chosen in the rail.
func _new_folder() -> void:
	if _cat().is_empty():
		App.toast(tr("A folder belongs to a category. Choose one on the left first."), "info")
		return
	_make_folder(_rail_key, _folder if Library.folders.has_folder(_folder) else "")


func _make_folder(key: String, parent: String, ids: Array = []) -> void:
	if key == "video" and ids.is_empty():
		key = "map_image"               # the folders are the same; an empty one is shown only there
	LibFolderOps.new_folder(self, _browser.list, _cat(key), parent, ids, func(fid: String) -> void:
		_kinds.open["k:" + key] = true
		if not parent.is_empty():
			_kinds.open[parent] = true
		_kinds.open_changed.emit()
		if ids.is_empty():
			_go_to(key, fid))


func _suggest(cat: String) -> void:
	if cat.is_empty():
		App.toast(tr("A folder belongs to a category. Choose one on the left first."), "info")
		return
	LibFolderSuggestPanel.start(self, _browser.list, cat, _show_sorted)


## After sorting: the new folders are seen – the category that is shown, or the first sorted one, is unfolded and on top.
func _show_sorted(cats: Array) -> void:
	for c: Variant in cats:
		_kinds.open["k:" + str(c)] = true
	_refresh_rail()
	if not cats.is_empty():
		_kinds.show_group(_rail_key if cats.has(_cat()) else str(cats[0]))


## Files from the Finder on a row of the rail: imported into that folder / category.
func _drop_on_folder(files: PackedStringArray) -> bool:
	var at := _kinds.get_local_mouse_position() if FileDrop.test_pos == null else _kinds.get_global_transform_with_canvas().affine_inverse() * (FileDrop.test_pos as Vector2)
	var it := _kinds.get_item_at_position(at)
	if it == null:
		return false
	var m: Dictionary = it.get_metadata(0)
	var folder := str(m["folder"])
	if not Library.folders.has_folder(folder):
		return false
	_go_to(str(m["key"]), folder)
	_import(files, true)
	return true


func _rail_list() -> ItemList:
	var l := ItemList.new()
	l.focus_mode = Control.FOCUS_NONE
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # collection names and tags are user data
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _mark_rail_dirty() -> void:
	_rail_dirty = true
	if is_visible_in_tree() and _rail_timer != null:
		_rail_timer.start()


func _refresh_rail_if_visible() -> void:
	if _rail_dirty and is_visible_in_tree():
		if not _special.is_empty():
			_apply_filter()
		_refresh_rail()


func _scope() -> Dictionary:
	var f := {}
	if not _collection.is_empty():
		f["collection"] = _collection
	return f


func _rail_filter() -> Dictionary:
	for r in RAIL:
		if r["key"] == _rail_key:
			return (r["filter"] as Dictionary).duplicate(true)
	return {}


func _base_filter() -> Dictionary:
	var f := _rail_filter()
	if not _sub_cat.is_empty() and (SUB_CATEGORIES.get(_rail_key, []) as Array).has(_sub_cat):
		f["category"] = _sub_cat
	elif not _sub_cat.is_empty():
		for chip: Array in SUB_FILTERS.get(_rail_key, []):
			if str(chip[0]) == _sub_cat:
				f.merge(_todo_filter() if _sub_cat == TODO_CHIP else (chip[2] as Dictionary).duplicate(true), true)
	f.merge(_scope(), true)
	if not _special.is_empty():
		f["ids"] = LibExplorer.matches(_special)
	if not _biomes.is_empty():
		var seen := {}
		for b: Dictionary in LibBiomes.list_all():
			if _biomes.has(b.id):
				for id: String in b.get("members", []) + LibBiomes.subset(b).ids:
					seen[id] = true
		f["ids"] = f.ids.filter(func(id: String) -> bool: return seen.has(id)) if f.has("ids") else seen.keys()
	var union := []
	for r: Dictionary in RAIL:
		if _types.has(r.key):
			union.append(r.filter)
	if not union.is_empty():
		f.any = union
	return f


## Prepare map: everything but the prepared pictures and those of finished maps (Universal VTT). A list of what is left
## OUT, so pictures imported meanwhile show at once; _refresh_rail brings it up to date after a change.
func _todo_filter() -> Dictionary:
	var out: Array = []
	for it: Dictionary in Library.query({"map_picture": true}):
		if not wants_prepare(it):
			out.append(str(it["id"]))
	out.sort()
	return {"not_ids": out}


func _apply_filter() -> void:
	_refresh_facets()
	_browser.filter = _base_filter()
	_browser.set_folder(_folder)
	_browser.set_tags(_sel_tags)
	_browser.import_opts = _import_opts()
	_refresh_cat_bar()
	_offer.hint_for(_cat(), func() -> void: _suggest(_cat()))


## Category chips ("Terrain", "Path", …) for rail entries that span several categories.
func _refresh_cat_bar() -> void:
	if _cat_bar == null:
		return
	# [chip key, translated label]: category chips, or the wave-12 filter chips (SUB_FILTERS)
	var cats: Array = []
	for c: String in SUB_CATEGORIES.get(_rail_key, []):
		cats.append([c, Library.category_label(c)])
	for chip: Array in SUB_FILTERS.get(_rail_key, []):
		cats.append([str(chip[0]), tr(str(chip[1]))])
	_cat_bar.expanded = not cats.is_empty()
	if cats.is_empty():
		return                          # keep the old chips while the bar folds away
	if _cat_bar_key != _rail_key:
		_cat_bar_key = _rail_key
		for c in _cat_flow.get_children():
			_cat_flow.remove_child(c)
			c.queue_free()
		var group := ButtonGroup.new()
		var all := UI.chip(tr("All"), true)
		all.button_group = group
		all.set_meta("cat", "")
		all.pressed.connect(_on_cat_chip.bind(""))
		_cat_flow.add_child(all)
		for pair: Array in cats:
			var cat := str(pair[0])
			var chip := UI.chip(str(pair[1]), false)
			chip.button_group = group
			chip.set_meta("cat", cat)
			chip.pressed.connect(_on_cat_chip.bind(cat))
			_cat_flow.add_child(chip)
		if _rail_key == "surface":
			_cat_flow.add_child(UI.button(tr("Biomes …"), "trees", func() -> void: LibBiomeEditor.manage(self)))
	for c in _cat_flow.get_children():
		if c is Button and c.has_meta("cat"):
			(c as Button).set_pressed_no_signal(str(c.get_meta("cat", "")) == _sub_cat)


func _on_cat_chip(cat: String) -> void:
	if _sub_cat == cat:
		return
	_sub_cat = cat
	_apply_filter()
	_refresh_rail()                     # the numbers of the folders follow the chip


func _refresh_rail() -> void:
	_rail_dirty = false
	_rail_timer.stop()
	if not Library.is_loaded():
		_subtitle.text = tr("Loading library …")
		return
	var collections := Library.collections()
	if not _collection.is_empty():
		var found := false
		for c in collections:
			if c["id"] == _collection:
				found = true
		if not found:
			_collection = ""
			_apply_filter()
	if _sub_cat == TODO_CHIP:
		var f_todo := _base_filter()
		if f_todo != _browser.filter:
			_browser.filter = f_todo
	var total := Library.item_count()
	_subtitle.text = (tr("%d entries in 1 collection") % total) if collections.size() == 1 else (tr("%d entries in %d collections") % [total, collections.size()])

	# ---- kinds with their folders
	if not _check_folder():
		_apply_filter()
	var scope := _scope()
	var groups: Array = []
	for r in RAIL:
		var key := str(r["key"])
		var f: Dictionary = (r["filter"] as Dictionary).duplicate(true)
		f.merge(scope, true)
		# what the numbers of the folders are narrowed to: collection, the chip of the shown entry, videos
		var only := scope.duplicate()
		if key == "video":
			only["kind"] = "video"
		elif key == _rail_key and not _sub_cat.is_empty():
			only = _base_filter()
		var g := {"key": key, "cat": _cat(key), "label": tr(str(r["label"])), "icon": str(r["icon"]), "count": Library.count(f), "filter": only}
		if key == "video":
			g.merge({"hide_empty": true, "keep": _folder, "hint": "%s\n%s" % [g["label"], tr("Shares its folders with the map pictures")]})
		groups.append(g)
	_kinds.fill(groups)
	_kinds.select_at(_rail_key, _folder)
	_suggest_btn.disabled = _cat().is_empty()
	_folder_new.disabled = _cat().is_empty()
	_offer.hint_for(_cat(), func() -> void: _suggest(_cat()))

	# ---- collections
	_cols.clear()
	_col_ids = [""]
	_cols.add_item(tr("All collections  ·  %d") % total, UI.icon("boxes", 16, AppTheme.MUTED))
	for c in collections:
		var icon := "package"
		if c["id"] == "local":
			icon = "hard-drive"
		elif c["id"] == "starter":
			icon = "sparkles"
		_cols.add_item("%s  ·  %d" % [c["name"], int(c["count"])], UI.icon(icon, 16, AppTheme.MUTED))
		var desc := str(c.get("description", ""))
		_cols.set_item_tooltip(_cols.item_count - 1, str(c["name"]) + (("\n" + desc) if not desc.is_empty() else "") + "\n" + tr("Right-click for options"))
		_col_ids.append(c["id"])
	_cols.select(maxi(0, _col_ids.find(_collection)))
	_fit_collections.call_deferred()
	_refresh_tags()


## The collection list is as tall as its rows (up to 7, then it scrolls) so the tag list below
## gets the remaining height instead of an empty gap.
func _fit_collections() -> void:
	if _cols.item_count == 0:
		return
	var rows := mini(_cols.item_count, 7)
	var last := _cols.get_item_rect(rows - 1)
	var sb := _cols.get_theme_stylebox("panel")
	var pad := (sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM)) if sb != null else 0.0
	if last.size.y > 0.0:
		_cols.custom_minimum_size.y = last.end.y + pad + UI.s(2)
	_fit_folders()


func _refresh_tags() -> void:
	if not Library.is_loaded():
		return
	var f := _base_filter()
	f["folder"] = _folder
	if not _sel_tags.is_empty():
		f["tags"] = _sel_tags.duplicate()
	var counts := Library.tag_counts(f)
	var names: Array = counts.keys()
	for t in _sel_tags:
		if not names.has(t):
			names.append(t)
	names.sort_custom(func(a: String, b: String) -> bool:
		var sa := _sel_tags.has(a)
		var sb := _sel_tags.has(b)
		if sa != sb:
			return sa
		return a.naturalnocasecmp_to(b) < 0)
	var needle := _tag_search.text.strip_edges().to_lower()
	_tags.clear()
	_tag_rows.clear()
	for t: String in names:
		if not needle.is_empty() and not t.to_lower().contains(needle) and not _sel_tags.has(t):
			continue
		_tags.add_item("%s  ·  %d" % [t, int(counts.get(t, 0))], UI.icon("tag", 14, AppTheme.MUTED))
		_tag_rows.append(t)
		if _sel_tags.has(t):
			_tags.select(_tags.item_count - 1, false)
	if _tag_rows.is_empty():
		_tags.add_item(tr("No tags") if needle.is_empty() else tr("No matching tag"), null, false)
		_tags.set_item_disabled(0, true)
	_tag_reset.visible = not _sel_tags.is_empty()


func _on_tag_toggled(idx: int, selected: bool) -> void:
	if idx >= _tag_rows.size():
		return
	var t: String = _tag_rows[idx]
	if selected and not _sel_tags.has(t):
		_sel_tags.append(t)
	elif not selected:
		_sel_tags.erase(t)
	_browser.set_tags(_sel_tags)
	_refresh_tags.call_deferred()


func _collection_menu(id: String) -> void:
	var items: Array = [
		[tr("Rename …"), "pencil", func() -> void:
			var current := ""
			for c in Library.collections():
				if c["id"] == id:
					current = str(c["name"])
			UI.prompt(self, tr("Rename collection"), tr("Name"), current, func(name: String) -> void: Library.rename_collection(id, name))],
		[tr("Show in Finder"), "folder-open", func() -> void: UI.reveal(Library.collection_dir(id))],
	]
	if id != "local":
		items.append(null)
		items.append([tr("Delete collection …"), "trash-2", func() -> void:
			var n := Library.count({"collection": id})
			UI.confirm(self, tr("Delete collection"), tr("The collection and all %d entries in it will be moved to the trash. Maps and assets that use them lose this content.") % n, func() -> void:
				Library.delete_collection(id)
				App.toast(tr("Collection deleted."), "info"), tr("Delete"))])
	UI.context_menu(self, items)

# ================================================================ selection / actions

func _on_selection(ids: PackedStringArray) -> void:
	if not ids.is_empty() and _split.size.x > 0 and _split.size.x < UI.s(850) and not App.is_headless():
		_panel.hide()
		if is_instance_valid(_floating_details):
			_floating_details.queue_free()
		var details := LibDetail.new()
		details.explorer = true
		_floating_details = UI.dialog(self, I18n.t("Details"), details, Callable(), I18n.t("Close"), 410, 500)
		App.workspace_leaving.connect(_floating_details.queue_free)
		details.action_requested.connect(func(action: String, keys: PackedStringArray) -> void:
			if is_instance_valid(_floating_details):
				_floating_details.hide()
				_floating_details.queue_free()
			_on_action.call_deferred(action, keys))
		details.show_items(ids)
		return
	if ids.is_empty() and _pinned and not _detail.shown_ids().is_empty():
		return
	_panel.visible = _pinned or not ids.is_empty()
	_detail.show_items(ids)


func _on_activated(item: Dictionary) -> void:
	_open_item(str(item["id"]))


func _open_item(id: String) -> void:
	Library.organizer.remember(id)
	var it := Library.get_item(id)
	if it.is_empty():
		return
	match str(it["kind"]):
		"map":
			App.navigate("map_editor", {"map_id": id})
		"composite":
			App.navigate("asset_editor", {"asset_id": id})
		"creature":
			LibCreatureEditor.open(self, id)
		"image", "handout":
			_detail.call("_open_viewer", id)
		"video":
			_detail.toggle_video()


func _on_list_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var e := event as InputEventKey
		if e.keycode == KEY_DELETE or (e.keycode == KEY_BACKSPACE and (e.meta_pressed or e.ctrl_pressed)):
			var ids := _browser.selected_ids()
			if not ids.is_empty():
				_delete(ids)
				_browser.list.accept_event()
		elif e.keycode == KEY_A and (e.meta_pressed or e.ctrl_pressed):
			_browser.list.select_all()
			_browser.list.accept_event()


func _on_context(item: Dictionary) -> void:
	var id := str(item["id"])
	var ids := _browser.selected_ids()
	var items: Array = []
	var selection := ids if ids.size() > 1 else PackedStringArray([id])
	items.append([I18n.t("Add to session tray"), "list-plus", _tray.add.bind(Array(selection))])
	if LibVariants.possible(Array(selection)) or (selection.size() == 1 and not Library.organizer.group(id).is_empty()):
		items.append([I18n.t("Object variants"), "layers", LibVariants.edit.bind(self, Array(selection))])
	var textures := PackedStringArray()
	for key in selection:
		var it := Library.get_item(key)
		if it.get("kind") == "image" and it.get("category") in LibBiomeEditor.CATEGORIES:
			textures.append(key)
	if not textures.is_empty():
		items.append([tr("Assign textures to biome …"), "trees", LibBiomeEditor.assign.bind(self, textures)])
		items.append(null)
	if ids.size() > 1:
		var maps := map_pictures(ids)
		if not maps.is_empty():
			items.append([tr("Prepare map …") if maps.size() == 1 else tr("Prepare %d maps …") % maps.size(), "wand-sparkles",
				func() -> void: LibPrepareDialog.open_queue(self, maps)])
			items.append(null)
		items.append_array([
			[tr("Add to favorites"), "star", func() -> void:
				for i in ids:
					Library.set_favorite(i, true)],
			[tr("Remove from favorites"), "x", func() -> void:
				for i in ids:
					Library.set_favorite(i, false)],
			null,
		])
		items.append_array(_folder_items(ids))
		items.append_array([
			null,
			[tr("Delete %d entries …") % ids.size(), "trash-2", func() -> void: _delete(ids)],
		])
	else:
		match str(item["kind"]):
			"map":
				items.append([tr("Open in map editor"), "map", func() -> void: _open_item(id)])
				items.append([tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.open_map_editor(id)])
			"composite": items.append([tr("Open in asset editor"), "component", func() -> void: _open_item(id)])
			"creature": items.append([tr("Edit stats …"), "square-pen", func() -> void: _open_item(id)])
			"image", "handout":
				items.append([tr("View full size"), "maximize", func() -> void: _open_item(id)])
				items.append([tr("New map from image …"), "map", func() -> void: _map_from_image(id)])
				if is_map_picture(Library.get_item(id)):
					items.append([tr("Prepare map …"), "wand-sparkles", func() -> void: LibPrepareDialog.open_item(self, id)])
					items.append([tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.align_item(self, id)])
			"video":
				items.append([tr("Play / pause preview"), "play", func() -> void: _open_item(id)])
				items.append([tr("New map from video …"), "map", func() -> void: _map_from_image(id)])
				items.append([tr("Prepare map …"), "wand-sparkles", func() -> void: LibPrepareDialog.open_item(self, id)])
				items.append([tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.align_item(self, id)])
		var fav: bool = item["favorite"] == true
		items.append([tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: Library.set_favorite(id, not fav)])
		items.append_array(_folder_items(PackedStringArray([id])))
		items.append([tr("Duplicate"), "copy", func() -> void: _duplicate(id)])
		items.append([tr("Show in Finder"), "folder-open", func() -> void: Library.reveal(id)])
		items.append(null)
		items.append([tr("Delete …"), "trash-2", func() -> void: _delete(PackedStringArray([id]))])
	UI.context_menu(self, items)


## "Move to folder …", "New folder from selection …", "Take out of the folder" for these entries.
func _folder_items(ids: PackedStringArray) -> Array:
	var items: Array = [[tr("Move to folder …"), "folder", func() -> void: LibFolderOps.choose(self, _browser.list, Array(ids))]]
	var cats := {}
	var sorted := false
	for id in ids:
		cats[Library.folders.cat_of(id)] = true
		sorted = sorted or not Library.folders.folder_of(id).is_empty()
	if ids.size() > 1 and cats.size() == 1:
		var key := str(cats.keys()[0]) if _cat() != str(cats.keys()[0]) else _rail_key
		items.append([tr("New folder from selection …"), "folder-plus", func() -> void:
			_make_folder(key, _folder if key == _rail_key and Library.folders.has_folder(_folder) else "", Array(ids))])
	if sorted:
		items.append([tr("Take out of the folder"), "inbox", func() -> void: LibFolderOps.assign(_browser.list, Array(ids), "")])
	return items


func _on_action(action: String, ids: PackedStringArray) -> void:
	if ids.is_empty():
		return
	match action:
		"tray": _tray.add(Array(ids))
		"biome": LibExplorer.assign(self, Array(ids))
		"play": _use(ids[0])
		"brush":
			var id := ids[0]
			AssetPicker.pick(self, {"kind": "map"}, func(map: Dictionary) -> void:
				Library.organizer.remember(id)
				App.navigate("map_editor", {"map_id": map.id, "brush_id": id}), I18n.t("Choose the map to paint"))
		"delete": _delete(ids)
		"duplicate": _duplicate(ids[0])
		"map_from_image": _map_from_image(ids[0])
		"align": LibAlignDialog.align_item(self, ids[0])
		"prepare": LibPrepareDialog.open_queue(self, map_pictures(ids))
		"open": _open_item(ids[0])
		"select": _show_item(ids[0])
		"folder": LibFolderOps.choose(self, _browser.list, Array(ids))


func _delete(ids: PackedStringArray) -> void:
	var text := ""
	if ids.size() == 1:
		var it := Library.get_item(ids[0])
		if it.is_empty():
			return
		text = tr("“%s” will be moved to the trash. Maps, scenes or assets that reference it lose this content.") % str(it["name"])
	else:
		text = tr("%d entries will be moved to the trash. Maps, scenes or assets that reference them lose this content.") % ids.size()
	var list := Array(ids)
	UI.confirm(self, tr("Delete"), text, func() -> void:
		Library.delete_items(list)
		App.toast(tr("1 entry deleted.") if list.size() == 1 else tr("%d entries deleted.") % list.size(), "info"), tr("Delete"))


func _duplicate(id: String) -> void:
	var copy := Library.duplicate_item(id)
	if copy.is_empty():
		return
	App.toast(tr("Created “%s”.") % str(copy["name"]), "success")
	_show_item(str(copy["id"]))


## Select an item; filters that would hide it are reset.
func _show_item(id: String) -> void:
	if not Library.has_item(id):
		return
	var g := Library.organizer.group(id)
	if not g.is_empty() and g.cover != id:
		_browser.expanded_groups[g.id] = true
		_browser.refresh()
	if not Library.matches(id, _browser.effective_filter()):
		_types.clear()
		_biomes.clear()
		_special = {}
		_special_row.hide()
		_browser.recent_order = false
		# wave 12 (KEY library): a cross-link lands in the item's own rail entry (Maps / Map pictures …), else "All"
		_rail_key = "all"
		for r in RAIL:
			if str(r["key"]) != "all" and Library.matches(id, r["filter"]):
				_rail_key = str(r["key"])
				break
		_sub_cat = ""
		_folder = ""
		_collection = ""
		_sel_tags.clear()
		_browser.set_text("")
		_browser.set_favorites_only(false)
		_apply_filter()
		_refresh_rail()
	_browser.select_id(id)

# ================================================================ create

func _target_collection() -> String:
	return _collection if not _collection.is_empty() and _collection != "starter" else "local"


func _new_map() -> void:
	UI.prompt(self, tr("New map"), tr("Map name"), tr("New map"), func(name: String) -> void:
		var it := Library.create_item("map", name, {"collection": _target_collection(), "folder": _folder})
		_show_item(str(it["id"]))
		App.navigate("map_editor", {"map_id": it["id"]}))


func _new_composite() -> void:
	UI.prompt(self, tr("New composite asset"), tr("Asset name (e.g. “Wall torch”)"), tr("New asset"), func(name: String) -> void:
		var it := Library.create_item("composite", name, {"collection": _target_collection(), "folder": _folder})
		_show_item(str(it["id"]))
		App.navigate("asset_editor", {"asset_id": it["id"]}))


func _new_creature() -> void:
	UI.prompt(self, tr("New creature"), tr("Name"), tr("New creature"), func(name: String) -> void:
		var it := Library.create_item("creature", name, {"collection": _target_collection(), "folder": _folder})
		var id := str(it["id"])
		_show_item(id)
		LibCreatureEditor.open.call_deferred(self, id))


func _new_light() -> void:
	UI.prompt(self, tr("New light preset"), tr("Name (e.g. “Oil lamp”)"), tr("New light preset"), func(name: String) -> void:
		var it := Library.create_item("light", name, {"collection": _target_collection(), "folder": _folder})
		_show_item(str(it["id"]))
		App.toast(tr("Light preset created – adjust its values on the right."), "success"))


func _new_collection() -> void:
	UI.prompt(self, tr("New collection"), tr("Collection name"), tr("My collection"), func(name: String) -> void:
		var c := Library.create_collection(name)
		_collection = str(c["id"])
		_apply_filter()
		_refresh_rail())


## "New map from image / video": map sized to the image (or video) with a map_image referencing it.
## wave 11 (fitlibrary, M4): the form is LibNewMapPanel (grid type, "Align …" before the map exists); after the map is
## created a banner offers aligning it in the map editor.
## wave 12 (KEY library, N7): a picture a map file already uses asks first — "Use the existing map" (default) selects
## that map, "Create another map" continues with the form.
func _map_from_image(id: String) -> void:
	LibMapReuse.ask(self, id, func(mid: String) -> void:
		_show_item(mid)
		App.toast(tr("Using the existing map “%s”.") % str(Library.get_item(mid).get("name", "")), "info"),
		_new_map_form.bind(id))


func _new_map_form(id: String) -> void:
	LibNewMapPanel.open_dialog(self, id, _target_collection(), func(map_item: Dictionary) -> void:
		if map_item.is_empty():
			return
		var name := str(map_item.get("name", ""))
		_show_item(str(map_item["id"]))
		var mid := str(map_item["id"])
		LibActionBanner.show_on(_browser.list, tr("Created map “%s”. Double-click opens it in the map editor.") % name, tr("Align map …"),
			func() -> void: LibAlignDialog.open_map_editor(mid)))

# ================================================================ import

func _import_opts() -> Dictionary:
	var opts := {}
	if not _collection.is_empty() and _collection != "starter":
		opts["collection"] = _collection
	return opts


## Import options with the folder that is shown: loose files go into it (an archive only when it was dropped onto the folder).
func _opts_for(paths: PackedStringArray, onto: bool) -> Dictionary:
	var opts := _import_opts()
	if Library.folders.has_folder(_folder) and (onto or not LibFolderOps.has_archive(paths)):
		opts.merge(LibFolderOps.import_opts(_folder, _sub_cat, onto))
	return opts


## Files dropped onto a row of the collections: shown and imported there ("" = no collection, "starter" takes none).
func drop_on_collection(id: String, files: PackedStringArray) -> bool:
	if id.is_empty() or id == "starter":
		return false
	_collection = id
	_apply_filter()
	_refresh_rail()
	_import(files)
	return true


func _import_files_dialog() -> void:
	UI.pick_file(self, func(paths: PackedStringArray) -> void: _import(paths), "open_many", AssetBrowser.import_filters(), tr("Import files"))


func _import_folder_dialog() -> void:
	UI.pick_file(self, func(path: String) -> void: _import(PackedStringArray([path])), "dir", [], tr("Import folder (subfolders become tags)"))


func _import(paths: PackedStringArray, onto: bool = false) -> void:
	if paths.is_empty():
		return
	var opts := _opts_for(paths, onto)
	# wave 10 (assets, D7): folders and several pictures go through the import preview (thumbnails, detected size,
	# layer per picture, shared defaults); archives, packs, sounds and single files import right away.
	# assets-fix: folders are walked once, on a worker; the preview lists (and imports) exactly what it found.
	LibDrop.collect_async(paths, func(col: Dictionary) -> void:
		if not is_inside_tree():
			return
		var pics: PackedStringArray = col["files"]
		if not pics.is_empty() and (int(col["folders"]) > 0 or pics.size() > 1):
			LibImportPanel.open_dialog(self, paths, {"place": false, "view_key": "library", "collected": col}, func(res: Dictionary) -> void:
				var o := opts.duplicate()
				o.merge(res.get("opts", {}), true)
				_start_import(res["paths"], o))
			return
		_start_import(paths, opts))


func _start_import(paths: PackedStringArray, opts: Dictionary) -> void:
	_await_import = true
	_progress_row.expanded = true
	_progress.value = 0.0
	_progress_label.text = tr("Preparing import …")
	Library.import_paths(paths, opts)


func _on_import_progress(done: int, total: int, label: String) -> void:
	if label.is_empty() and done >= total:
		_progress_row.expanded = Library.is_busy() and _await_import
		return
	_progress_row.expanded = true
	_progress.max_value = maxi(1, total)
	_progress.value = done
	_progress_label.text = tr("%d of %d  ·  %s") % [done, total, label]


func _on_video_progress(name: String, fraction: float) -> void:
	if fraction < 0.0 or fraction > 1.0:
		return                          # the regular import progress / finish takes over again
	_progress_row.expanded = true
	_progress.max_value = 100.0
	_progress.value = fraction * 100.0
	_progress_label.text = tr("Converting video “%s”  ·  %d %%") % [name, int(fraction * 100.0)]


func _on_import_finished(result: Dictionary) -> void:
	_mark_rail_dirty()
	if not _await_import:
		return
	if not Library.is_busy():
		_await_import = false
		_progress_row.expanded = false
	var id := str(result.get("primary_id", ""))
	if id.is_empty() and not (result.get("item_ids", []) as Array).is_empty():
		id = str(result["item_ids"][0])
	if id.is_empty() and not (result.get("duplicate_ids", []) as Array).is_empty():
		id = str(result["duplicate_ids"][0])
	if not id.is_empty() and is_visible_in_tree():
		_show_item.call_deferred(id)
	_after_import(result)
	_offer_folders(result.get("item_ids", []))


## New entries that lie in no folder yet and fit into one: a line above the grid offers it.
func _offer_folders(ids: Array) -> void:
	if ids.is_empty() or not is_visible_in_tree() or App.get_setting(LibFolders.OFFER_KEY, true) != true or Library.folders.broken:
		return
	var by := {}
	for id: Variant in ids:
		var c := Library.folders.cat_of(str(id))
		if not c.is_empty():
			(by.get_or_add(c, []) as Array).append(str(id))
	var out := {}
	for c: String in by:
		var s: Dictionary = await Library.folders.suggest_async(c, by[c])
		if not is_inside_tree():
			return
		if not (s["groups"] as Array).is_empty():
			out[c] = s
	_offer.offer_import(out, func() -> void:
		# asked again: entries may have been sorted, deleted or changed since
		var now: Array = Library.folders.suggest_new(ids).values()
		if now.is_empty():
			App.toast(tr("Every entry already lies in a folder."), "info")
		else:
			LibFolderSuggestPanel.open_dialog(self, _browser.list, now, _show_sorted))


## Prepare map: imported map pictures / video maps nobody prepared yet → a banner offers it (grid, ground): one
## picture directly, several one after the other. It never opens by itself. Finished maps (Universal VTT) bring grid and
## walls, so they are not offered. (Pictures whose alignment record an import changed get the M6 question from Library
## itself, for every import caller: fitlibrary-fix.)
func _after_import(result: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	var ids := PackedStringArray()
	for key: String in ["item_ids", "duplicate_ids"]:
		for id: Variant in result.get(key, []):
			if not ids.has(str(id)) and wants_prepare(Library.get_item(str(id))):
				ids.append(str(id))
	if ids.is_empty():
		return
	if ids.size() == 1:
		LibActionBanner.show_on(_browser.list, tr("“%s” imported. Prepare it as a map now?") % str(Library.get_item(ids[0]).get("name", "")),
			tr("Prepare map …"), func() -> void: LibPrepareDialog.open_item(self, ids[0]), 12.0, "wand-sparkles")
		return
	LibActionBanner.show_on(_browser.list, tr("%d map pictures imported. Prepare them one after the other?") % ids.size(),
		tr("Prepare maps …"), func() -> void: LibPrepareDialog.open_queue(self, ids), 12.0, "wand-sparkles")


## Prepare map: a map picture that is worth offering: nothing prepared yet and not the picture of a finished map.
static func wants_prepare(it: Dictionary) -> bool:
	return is_map_picture(it) and AssetBrowser.prep_state(it).is_empty() and str((it.get("source", {}) as Dictionary).get("via", "")) != "uvtt"


## The map pictures / video maps among `ids`, in this order.
static func map_pictures(ids: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for id in ids:
		if is_map_picture(Library.get_item(id)):
			out.append(id)
	return out


## A picture that is (or becomes) a map: map pictures, video maps, pictures whose default layer is Maps.
## wave 12 (KEY library): one rule for the rail, badges and banners — Library.is_map_picture (D18).
static func is_map_picture(it: Dictionary) -> bool:
	return Library.is_map_picture(it)

# ================================================================ helpers

## items: [label, icon, Callable] or null (separator)
func _menu_button(text: String, icon_name: String, items: Array, primary: bool = false) -> MenuButton:
	var mb := MenuButton.new()
	mb.text = text
	mb.icon = UI.icon(icon_name, 16)
	mb.flat = false
	mb.focus_mode = Control.FOCUS_NONE
	mb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		mb.theme_type_variation = "Primary"
	var pm := mb.get_popup()
	for it in items:
		if it == null:
			pm.add_separator()
		else:
			pm.add_icon_item(UI.icon(str(it[1]), 16), str(it[0]))
	pm.index_pressed.connect(func(i: int) -> void:
		if items[i] != null:
			(items[i][2] as Callable).call())
	return mb
func _section(head: HBoxContainer, body: Control, key: String) -> Control:
	var fold := UI.icon_button("chevron-down", I18n.t("Collapse section"), Callable(), 14)
	var show_body := func(opened: bool) -> void:
		body.visible = opened
		fold.icon = UI.icon("chevron-down" if opened else "chevron-right", 14)
	show_body.call(App.get_setting("library_section_" + key, true))
	fold.pressed.connect(func() -> void:
		show_body.call(not body.visible)
		App.set_setting("library_section_" + key, body.visible))
	head.add_child(fold)
	head.move_child(fold, 0)
	return UI.vbox([head, body], 3)


func _use(id: String) -> void:
	var it := Library.get_item(id)
	if it.get("kind") in ["sound", "handout"] or Library.folders.cat_of(it) == "surface":
		Library.organizer.remember(id)
		_show_item(id)
		return
	App.navigate("play", {"tray_item": id, "tray_session": _tray.sid, "tray_campaign": _tray.cid})


func _sets() -> void:
	LibEncounter.browse(self, func(d: Dictionary) -> void: _use(d.id), _tray.add)


func _rule(rule := {}) -> void:
	LibExplorer.rule(self, RAIL, _rail_key, rule)


func _shortcut(title: String, icon: String, fn: Callable) -> void:
	var b := UI.button(title, icon, fn, "Flat", title)
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_shortcuts.add_child(b)


func _refresh_shortcuts() -> void:
	UI.clear(_shortcuts)
	var recent := {"name": I18n.t("Recently used"), "recent": true}
	_shortcut(recent.name, "history", _special_filter.bind(recent))
	_shortcut(I18n.t("Encounter sets"), "layers", _sets)
	_shortcut(I18n.t("Texture biomes"), "trees", func() -> void: LibBiomeEditor.manage(self))
	var stars := Library.organizer.records("stars")
	for id: String in stars:
		if Library.folders.has_folder(id):
			_shortcut(Library.folders.path_text(id), "bookmark", _go_to.bind(stars[id].key, id))
	for rule: Dictionary in Library.organizer.records("rules").values():
		_shortcut(rule.name, "sparkles", _special_filter.bind(rule))


func _special_filter(d: Dictionary) -> void:
	_types.clear()
	_special = d
	_browser.recent_order = d.has("recent")
	_rail_key = d.get("key", "all")
	_folder = ""
	_sub_cat = ""
	UI.clear(_special_row)
	_special_row.show()
	var label := UI.h3(d.name)
	label.clip_text = true
	_special_row.add_child(UI.expand(label, true, false))
	if d.has("recent"):
		_special_row.add_child(UI.icon_button("trash-2", I18n.t("Clear history"), Library.organizer.remember.bind("")))
	else:
		_special_row.add_child(UI.icon_button("pencil", I18n.t("Edit"), _rule.bind(d)))
		_special_row.add_child(UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
			UI.confirm(self, I18n.t("Delete"), d.name, Library.organizer.put.bind("rules", d.id, {}))))
	_special_row.add_child(UI.icon_button("x", I18n.t("Close"), _go_to.bind("all", "")))
	_apply_filter()
	_refresh_rail()


func _organizer_changed(section: String) -> void:
	if section in ["stars", "rules", "biomes"]:
		_refresh_shortcuts()
	if section == "biomes" and not _biomes.is_empty():
		_apply_filter()
	if section == "groups":
		_browser.refresh()
		_detail._queue_rebuild()
	if not _special.is_empty():
		if _special.has("recent"):
			_apply_filter()
		else:
			var r: Dictionary = Library.organizer.records("rules").get(_special.id, {})
			if r.is_empty():
				_go_to("all", "")
			else:
				_special_filter(r)
func _refresh_facets() -> void:
	UI.clear(_facets)
	_facets.visible = not _types.is_empty() or not _biomes.is_empty()
	for group: Dictionary in [_types, _biomes]:
		for id: String in group:
			_facets.add_child(UI.button(group[id], "x", func() -> void:
				group.erase(id)
				_apply_filter(), "Flat"))


func _filters() -> void:
	var types := _types.duplicate()
	var biomes := _biomes.duplicate()
	var category := UI.vbox()
	var biome := UI.vbox()
	var buttons := []
	var update := func() -> void:
		var scope := _scope()
		scope.text = _browser.get_text()
		scope.tags = _sel_tags
		if _browser.is_favorites_only():
			scope.favorite = true
		var union := []
		var members := {}
		for entry: Dictionary in buttons:
			if entry.has("filter") and types.has(entry.id):
				union.append(entry.filter)
			elif entry.has("members") and biomes.has(entry.id):
				for id: String in entry.members:
					members[id] = true
		for entry: Dictionary in buttons:
			var f := scope.duplicate()
			if entry.has("filter"):
				f.merge(entry.filter)
				if not biomes.is_empty():
					f.ids = members.keys()
			else:
				f.ids = entry.members
				if not union.is_empty():
					f.any = union
			entry.button.text = entry.title + " · " + str(Library.count(f))
	var add := func(box: VBoxContainer, group: Dictionary, entry: Dictionary) -> void:
		var cb := UI.check(entry.title, group.has(entry.id))
		entry.button = cb
		cb.toggled.connect(func(on: bool) -> void:
			if on:
				group[entry.id] = entry.title
			else:
				group.erase(entry.id)
			update.call())
		buttons.append(entry)
		box.add_child(cb)
	for r: Dictionary in RAIL:
		if r.key != "all":
			add.call(category, types, {"id": r.key, "title": tr(r.label), "filter": r.filter})
	for b: Dictionary in LibBiomes.list_all():
		add.call(biome, biomes, {"id": b.id, "title": b.name, "members": b.get("members", []) + LibBiomes.subset(b).ids})
	update.call()
	var box := UI.hbox([UI.vbox([UI.h3(tr("CATEGORIES")), category]), UI.vbox([UI.h3(I18n.t("Texture biomes")), biome])], 24)
	var popup := UI.dialog(self, I18n.t("Filter"), UI.scroll(box), func() -> void:
		_rail_key = "all"
		_sub_cat = ""
		_folder = ""
		_special = {}
		_special_row.hide()
		_browser.recent_order = false
		_types = types
		_biomes = biomes
		_apply_filter()
		_refresh_rail(), I18n.t("Apply"), 570, 490)
	App.workspace_leaving.connect(popup.queue_free)
