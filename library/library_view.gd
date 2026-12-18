extends Control
## Library view (view id "library"): kind / collection / tag rail on the left, thumbnail grid in the
## middle (AssetBrowser), detail pane on the right (LibDetail). Import by toolbar or drag & drop.
## Navigation: App.navigate("library", {kind, text, item_id})
##   kind: all | map | map_image | video | image | surface | token | effect | sound | light | composite | creature | handout
##         | conditions (token art B2: the condition manager, global, in place of the grid)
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
	"map_image": [["image", "Pictures", {"kind": "image"}], ["video", "Video maps", {"kind": "video"}]],
}

var _browser: AssetBrowser
var _detail: LibDetail
var _kinds: ItemList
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
var _cond_host: MarginContainer         # token art (B2): holds the browse area and the condition manager
var _cond_panel: ConditionsPanel
var _cond_on := false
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
		[tr("Folder …"), "folder-open", _import_folder_dialog],
	], true)
	import_btn.tooltip_text = tr("Import images, sounds, video maps, archives (ZIP, 7z, RAR), Dungeondraft packs and Universal VTT maps.\nYou can also drop files onto the window.")
	var new_btn := _menu_button(tr("New"), "plus", [
		[tr("Map"), "map", _new_map],
		[tr("Composite asset"), "component", _new_composite],
		[tr("Creature"), "skull", _new_creature],
		[tr("Light preset"), "lightbulb", _new_light],
		null,
		[tr("Collection"), "folder-plus", _new_collection],
	])
	var header := UI.header(tr("Library"), [new_btn, import_btn], tr("Maps, images, videos, tokens, sounds, lights, assets and creatures"))
	_subtitle = header.get_child(0).get_child(1) as Label

	_progress = ProgressBar.new()
	_progress.show_percentage = false
	_progress.custom_minimum_size = UI.sv(220, 6)
	_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress_label = UI.muted("")
	_progress_row = UI.collapsible(UI.hbox([UI.icon_rect("loader", 16, AppTheme.ACCENT), _progress, _progress_label], 10), false)

	_browser = AssetBrowser.new()
	_browser.multi_select = true
	_browser.show_tags = false
	_browser.icon_size = Store.f(App.get_setting("library_icon_size", 104.0), 104.0)
	_browser.view_mode = str(App.get_setting("library_view_mode", "grid"))
	_browser.view_mode_changed.connect(func(mode: String) -> void: App.set_setting("library_view_mode", mode))
	_browser.selection_changed.connect(_on_selection)
	_browser.item_activated.connect(_on_activated)
	_browser.context_requested.connect(_on_context)
	_browser.list.gui_input.connect(_on_list_input)

	_detail = LibDetail.new()
	_detail.custom_minimum_size.x = UI.s(330)
	_detail.size_flags_horizontal = Control.SIZE_FILL
	_detail.action_requested.connect(_on_action)

	# category chips of the current rail entry (folds away when the entry has none)
	_cat_flow = UI.flow([], 4)
	_cat_bar = UI.collapsible(_cat_flow, false)
	var middle := UI.vbox([_cat_bar, _browser], 6)
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var right := UI.hsplit(middle, _detail, 0)
	_browse_area = right
	_cond_host = MarginContainer.new()
	_cond_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cond_host.add_child(right)
	var body := UI.hsplit(_build_rail(), _cond_host, 0)
	add_child(UI.full_rect(UI.margin(UI.vbox([header, _progress_row, body], 12), AppDesign.view_margin(20))))

	_rail_timer = Timer.new()
	_rail_timer.one_shot = true
	_rail_timer.wait_time = 0.2
	_rail_timer.timeout.connect(_refresh_rail_if_visible)
	add_child(_rail_timer)

	Library.changed.connect(_mark_rail_dirty)
	Library.loaded.connect(_on_library_loaded)
	Library.item_changed.connect(func(_id: String) -> void: _mark_rail_dirty())
	Library.import_progress.connect(_on_import_progress)
	Library.import_finished.connect(_on_import_finished)
	Library.video_progress.connect(_on_video_progress)
	visibility_changed.connect(_on_visibility)
	_apply_filter()
	_refresh_rail_if_visible()


func _exit_tree() -> void:
	if _browser != null:
		App.set_setting("library_icon_size", _browser.icon_size)

# ================================================================ view contract

## args: {kind, text, item_id}
func open(args: Dictionary) -> void:
	if args.is_empty():
		return
	if not Library.is_loaded():
		_pending_open = args.duplicate()
		return
	_pending_open = {}
	var changed := false
	if args.has("kind"):
		var key := str(args["kind"])
		if key.is_empty():
			key = "all"
		_show_conditions(key == "conditions")
		for r in RAIL:
			if r["key"] == key and _rail_key != key:
				_rail_key = key
				_sub_cat = ""
				changed = true
	elif args.has("text") or not str(args.get("item_id", "")).is_empty():
		_show_conditions(false)                  # gate (B2): a search or an item to show needs the grid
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
	if (e.meta_pressed or e.ctrl_pressed) and e.keycode == KEY_F:
		_browser.focus_search()
		accept_event()


func _on_visibility() -> void:
	if is_visible_in_tree():
		_refresh_rail_if_visible()
	elif _browser != null:
		App.set_setting("library_icon_size", _browser.icon_size)


func _on_library_loaded() -> void:
	_mark_rail_dirty()
	if not _pending_open.is_empty():
		open.call_deferred(_pending_open)

# ================================================================ rail

func _build_rail() -> Control:
	_kinds = _rail_list()
	_kinds.auto_height = true
	_kinds.item_selected.connect(func(i: int) -> void:
		_show_conditions(i >= RAIL.size())
		if i >= RAIL.size():
			return
		_rail_key = str(RAIL[i]["key"])
		_sub_cat = ""
		_apply_filter()
		_refresh_rail.call_deferred())

	_cols = _rail_list()
	_cols.custom_minimum_size.y = UI.s(60)       # fitted to its rows (max. 7) in _fit_collections()
	_cols.allow_rmb_select = true
	_cols.item_selected.connect(func(i: int) -> void:
		_show_conditions(false)                  # gate (B2): a collection shows the grid again
		_collection = str(_col_ids[i]) if i < _col_ids.size() else ""
		_apply_filter()
		_refresh_rail.call_deferred())
	_cols.item_clicked.connect(func(i: int, _p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT and i < _col_ids.size() and not str(_col_ids[i]).is_empty():
			_collection_menu(str(_col_ids[i])))
	var col_head := UI.hbox([UI.label(tr("COLLECTIONS"), "Small"), UI.spacer(), UI.icon_button("folder-plus", tr("Create a new collection"), _new_collection, 15)], 4)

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

	var v := UI.vbox([_kinds, col_head, _cols, tag_head, _tag_search, _tags], 6)
	v.custom_minimum_size.x = UI.s(206)       # wide enough for the longest German rail entry plus its count
	# gate (token art B2): with "Effects" and "Conditions" the rail is taller than the smallest window (680 px) once there
	# are a few collections – it scrolls then instead of pushing the tag list out of the window
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sc := ScrollContainer.new()
	sc.name = "RailScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	return sc


## Token art (B2): the condition manager (global target) in place of the grid and the detail pane.
func _show_conditions(on: bool) -> void:
	if on == _cond_on and (not on or _cond_panel != null):
		return
	_cond_on = on
	if on and _cond_panel == null:
		_cond_panel = ConditionsPanel.new()
		_cond_panel.name = "Conditions"
		_cond_host.add_child(_cond_panel)
		_cond_panel.setup("")
	if _cond_panel != null:
		_cond_panel.visible = on
		if not on:
			_cond_panel.flush()
	_browse_area.visible = not on
	if _kinds != null and _kinds.item_count > RAIL.size():
		if on:
			_kinds.select(RAIL.size())
		else:
			for i in RAIL.size():
				if RAIL[i]["key"] == _rail_key:
					_kinds.select(i)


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
				f.merge((chip[2] as Dictionary).duplicate(true), true)
	f.merge(_scope(), true)
	return f


func _apply_filter() -> void:
	_browser.filter = _base_filter()
	_browser.set_tags(_sel_tags)
	_browser.import_opts = _import_opts()
	_refresh_cat_bar()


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
	for c in _cat_flow.get_children():
		if c is Button:
			(c as Button).set_pressed_no_signal(str(c.get_meta("cat", "")) == _sub_cat)


func _on_cat_chip(cat: String) -> void:
	if _sub_cat == cat:
		return
	_sub_cat = cat
	_apply_filter()
	_refresh_tags()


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
	var total := Library.item_count()
	_subtitle.text = (tr("%d entries in 1 collection") % total) if collections.size() == 1 else (tr("%d entries in %d collections") % [total, collections.size()])

	# ---- kinds
	_kinds.clear()
	var scope := _scope()
	for i in RAIL.size():
		var f: Dictionary = (RAIL[i]["filter"] as Dictionary).duplicate(true)
		f.merge(scope, true)
		var n := Library.count(f)
		_kinds.add_item("%s  ·  %d" % [tr(str(RAIL[i]["label"])), n], UI.icon(RAIL[i]["icon"], 16, AppTheme.MUTED))
		if RAIL[i]["key"] == _rail_key and not _cond_on:
			_kinds.select(i)
	# token art (B2): the condition manager (global) after the kinds
	_kinds.add_item(tr("Conditions"), UI.icon("heart-pulse", 16, AppTheme.MUTED))
	_kinds.set_item_tooltip(_kinds.item_count - 1, tr("Conditions: pictures on tokens, own conditions, who sees what"))
	if _cond_on:
		_kinds.select(_kinds.item_count - 1)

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


func _refresh_tags() -> void:
	if not Library.is_loaded():
		return
	var f := _base_filter()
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
	_show_conditions(false)                      # gate (B2): a tag shows the grid again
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
		[tr("Show in Finder"), "folder-open", func() -> void: OS.shell_show_in_file_manager(Library.collection_dir(id))],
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
	_detail.show_items(ids)


func _on_activated(item: Dictionary) -> void:
	_open_item(str(item["id"]))


func _open_item(id: String) -> void:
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
	if ids.size() > 1:
		items = [
			[tr("Add to favorites"), "star", func() -> void:
				for i in ids:
					Library.set_favorite(i, true)],
			[tr("Remove from favorites"), "x", func() -> void:
				for i in ids:
					Library.set_favorite(i, false)],
			null,
			[tr("Delete %d entries …") % ids.size(), "trash-2", func() -> void: _delete(ids)],
		]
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
					items.append([tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.align_item(self, id)])
			"video":
				items.append([tr("Play / pause preview"), "play", func() -> void: _open_item(id)])
				items.append([tr("New map from video …"), "map", func() -> void: _map_from_image(id)])
				items.append([tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.align_item(self, id)])
		var fav: bool = item["favorite"] == true
		items.append([tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: Library.set_favorite(id, not fav)])
		items.append([tr("Duplicate"), "copy", func() -> void: _duplicate(id)])
		items.append([tr("Show in Finder"), "folder-open", func() -> void: Library.reveal(id)])
		items.append(null)
		items.append([tr("Delete …"), "trash-2", func() -> void: _delete(PackedStringArray([id]))])
	UI.context_menu(self, items)


func _on_action(action: String, ids: PackedStringArray) -> void:
	if ids.is_empty():
		return
	match action:
		"delete": _delete(ids)
		"duplicate": _duplicate(ids[0])
		"map_from_image": _map_from_image(ids[0])
		"align": LibAlignDialog.align_item(self, ids[0])
		"open": _open_item(ids[0])
		"select": _show_item(ids[0])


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
	if not Library.matches(id, _browser.effective_filter()):
		# wave 12 (KEY library): a cross-link lands in the item's own rail entry (Maps / Map pictures …), else "All"
		_rail_key = "all"
		for r in RAIL:
			if str(r["key"]) != "all" and Library.matches(id, r["filter"]):
				_rail_key = str(r["key"])
				break
		_sub_cat = ""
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
		var it := Library.create_item("map", name, {"collection": _target_collection()})
		_show_item(str(it["id"]))
		App.navigate("map_editor", {"map_id": it["id"]}))


func _new_composite() -> void:
	UI.prompt(self, tr("New composite asset"), tr("Asset name (e.g. “Wall torch”)"), tr("New asset"), func(name: String) -> void:
		var it := Library.create_item("composite", name, {"collection": _target_collection()})
		_show_item(str(it["id"]))
		App.navigate("asset_editor", {"asset_id": it["id"]}))


func _new_creature() -> void:
	UI.prompt(self, tr("New creature"), tr("Name"), tr("New creature"), func(name: String) -> void:
		var it := Library.create_item("creature", name, {"collection": _target_collection()})
		var id := str(it["id"])
		_show_item(id)
		LibCreatureEditor.open.call_deferred(self, id))


func _new_light() -> void:
	UI.prompt(self, tr("New light preset"), tr("Name (e.g. “Oil lamp”)"), tr("New light preset"), func(name: String) -> void:
		var it := Library.create_item("light", name, {"collection": _target_collection()})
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
		LibActionBanner.show_on(self, tr("Created map “%s”. Double-click opens it in the map editor.") % name, tr("Align map …"),
			func() -> void: LibAlignDialog.open_map_editor(mid)))

# ================================================================ import

func _import_opts() -> Dictionary:
	var opts := {}
	if not _collection.is_empty() and _collection != "starter":
		opts["collection"] = _collection
	return opts


func _import_files_dialog() -> void:
	UI.pick_file(self, func(paths: PackedStringArray) -> void: _import(paths), "open_many", AssetBrowser.import_filters(), tr("Import files"))


func _import_folder_dialog() -> void:
	UI.pick_file(self, func(path: String) -> void: _import(PackedStringArray([path])), "dir", [], tr("Import folder (subfolders become tags)"))


func _import(paths: PackedStringArray) -> void:
	if paths.is_empty():
		return
	# wave 10 (assets, D7): folders and several pictures go through the import preview (thumbnails, detected size,
	# layer per picture, shared defaults); archives, packs, sounds and single files import right away.
	# assets-fix: folders are walked once, on a worker; the preview lists (and imports) exactly what it found.
	LibDrop.collect_async(paths, func(col: Dictionary) -> void:
		if not is_inside_tree():
			return
		var pics: PackedStringArray = col["files"]
		if not pics.is_empty() and (int(col["folders"]) > 0 or pics.size() > 1):
			LibImportPanel.open_dialog(self, paths, {"place": false, "view_key": "library", "collected": col}, func(res: Dictionary) -> void:
				var o := _import_opts()
				o.merge(res.get("opts", {}), true)
				_start_import(res["paths"], o))
			return
		_start_import(paths, _import_opts()))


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


## wave 11 (fitlibrary, M4): a single map picture / video map imported without an alignment → a banner offers
## "Align map …". (Pictures whose alignment record an import changed — aligned in the import preview, also existing
## duplicates — get the M6 question from Library itself, for every import caller: fitlibrary-fix.)
func _after_import(result: Dictionary) -> void:
	var ids: Array = (result.get("item_ids", []) as Array).duplicate()
	ids.append_array(result.get("duplicate_ids", []))
	if ids.size() != 1 or not is_visible_in_tree():
		return
	var it := Library.get_item(str(ids[0]))
	if not is_map_picture(it) or MapFit.has_align(it):
		return
	var pid2 := str(it["id"])
	LibActionBanner.show_on(self, tr("“%s” imported. Align its grid now?") % str(it.get("name", "")), tr("Align map …"),
		func() -> void: LibAlignDialog.align_item(self, pid2))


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
