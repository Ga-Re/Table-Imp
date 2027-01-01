extends Control
## View "compendium": browse the cached rules compendium (spells, monsters, species, classes ...)
## of all attached sources, with type tabs, quick filters and dedicated detail renderers, plus the
## source manager (installed sources, compendium packages, preset gallery, custom sources).
## Bestiary merge (December 2026): the Monster area is the only place for monsters and enemies. The GM's own enemies
## (library creatures, CompEnemies) are listed with the compendium monsters (marked "Own", source "Own entries"), with
## their stat block editor (EnemyForm), duplicate / delete, environments, enemy groups (also as filters), "Add to scene …"
## and drag & drop of a row onto a scene's encounter, Play or the scene editor ({type: "dmc_enemy"}, EnemyDB.drag_data).
## Navigation args: {entry_id} | {query, type} | {tab = "sources"}, and for monsters / enemies:
##   {entry_id | compendium_id}            a compendium monster
##   {ref}                                 "lib:<item id>" own enemy | "cmp:<entry id>" compendium monster
##   {item_id | creature_id}               an own enemy (library creature)
##   {group_id}                            the Monster list filtered to an enemy group
##   {new_enemy: true}                     a new own enemy with its stat block editor open
## (several ids may come together, e.g. an encounter entry's creature_id and compendium_id: the first that exists wins).

const Render := preload("res://compendium/compendium_render.gd")
const Norm := preload("res://compendium/compendium_normalize.gd")

const MAX_ROWS := 6000
## Below this width of the entry pane its pictures stand above the text instead of left of it.
const ART_SIDE_MIN_PX := 600.0
## List pictures: rows above and below the visible part that get theirs too, and how many pictures are kept.
const THUMB_MARGIN := 12
const THUMB_KEEP := 300
const RECOMMENDED := "open5e-srd-2024"
const CR_STEPS := [["0", 0.0], ["1/8", 0.125], ["1/4", 0.25], ["1/2", 0.5], ["1", 1.0], ["2", 2.0], ["3", 3.0], ["4", 4.0],
	["5", 5.0], ["6", 6.0], ["7", 7.0], ["8", 8.0], ["9", 9.0], ["10", 10.0], ["11", 11.0], ["12", 12.0], ["13", 13.0],
	["14", 14.0], ["15", 15.0], ["16", 16.0], ["17", 17.0], ["18", 18.0], ["19", 19.0], ["20", 20.0], ["21", 21.0],
	["22", 22.0], ["23", 23.0], ["24", 24.0], ["25", 25.0], ["26", 26.0], ["27", 27.0], ["28", 28.0], ["29", 29.0], ["30", 30.0]]
## Shorter pill captions so the type row fits one line at the default window width.
## English catalog keys, translated at display (I18n.t).
const TYPE_SHORT := {"magic_item": "Magic items##short", "item": "Equipment"}
const SIZE_RANK := {"tiny": 1, "small": 2, "medium": 3, "large": 4, "huge": 5, "gargantuan": 6}
const LABEL_W := 150                 # label column of the custom source form
## Languages of source content: [English name (catalog key), code]. Other codes show upper-case.
const CONTENT_LANGUAGES := [["English", "en"], ["German", "de"], ["French", "fr"], ["Spanish", "es"], ["Italian", "it"],
	["Portuguese", "pt"], ["Dutch", "nl"], ["Polish", "pl"], ["Russian", "ru"], ["Japanese", "ja"], ["Chinese", "zh"]]

# ---- state
const EVERY := "*"                       # _source: also what the world in use leaves out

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
var _pkg_offers: Array[Dictionary] = []  # compendium packages of the app's repository (offer cards, "Update to" on installed ones)
var _pkg_state := ""                  # "" not asked yet | "loading" | "ok" | "offline" (asked again with "Try again")
var _pkg_busy := false                # a package is being downloaded / installed
var _entry_sig := ""                 # state the shown entry was built with (see _entry_signature)
var _world := ""                      # target of pictures and condition settings: "" = global, else a world id
var _force_browse := false            # browse without any loaded source (conditions and own entries)
var _worlds_shown: Array = []
var _editing_ref := ""                # bestiary merge: the own enemy whose stat block editor is open ("lib:<id>")
var _form: EnemyForm                   # … the editor
var _form_ref := ""                   # … the enemy it edits (saved to this one, whatever is selected meanwhile)
var _own_enemies := -1                # number of own enemies the type pills were counted with
var _own_sig := 0                     # … and the state of their rows the list was built with
var _library_dirty := false           # the Library changed: did the own enemies? (looked up when the view is seen, _check_library)
var _groups_sig := 0                  # enemy groups the quick filters were built with
var _list_units := ""                 # how the list writes distances (metric sources follow the campaign's units)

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
var _world_opt: OptionButton
var _pic_opt: OptionButton             # all entries / with picture / without picture
var _pic_filter := ""                  # "" | "with" | "without"
var _art_bar: CompArtBar               # picture row of the shown entry
var _thumbs: Dictionary = {}           # library item id -> Texture2D (list icons)
var _thumbs_pending: Dictionary = {}   # library item id -> number of the request while its thumbnail loads
var _thumb_serial := 0
var _pic_items: Dictionary = {}        # library item id -> its rows (cleared with the list: rows live as long as it does)
var _thumb_timer: Timer                # asks for the pictures of the rows seen, a moment after scrolling
var _own_btn: Button                   # "+ Own condition" below the list
var _cond_box: VBoxContainer           # "Effect on tokens": the condition's picture on tokens and settings below its rules text
var _cond_panel: ConditionsPanel
var _fav_chip: Button
var _type_row: HFlowContainer
var _type_buttons: Dictionary = {}      # type -> Button (Chip)
var _fonts: Dictionary = {}             # RichTextLabel font overrides (see _rich_fonts)
var _filter_row: HFlowContainer
var _tree: Tree
var _monsters: CompMonsterViews          # the Monster area as a table or as tiles
var _count_label: Label
var _list_empty: Control
var _list_empty_box: VBoxContainer
var _detail_empty: Control
var _detail: SideBox
var _detail_body: VBoxContainer          # what scrolls: (pictures, when the pane is narrow,) stat block, text, token settings
var _art_side: ScrollContainer         # the entry's pictures left of it (wide pane)
var _art_col: VBoxContainer            # … in it: the pictures, below them a condition's token preview
var _cond_side: MarginContainer        # where a condition's token preview stands in a wide pane (ConditionsPanel.preview_host)
var _title: Label
var _subtitle: Label
var _fav_btn: Button
var _actions: HFlowContainer
var _used_box: VBoxContainer             # wiki merge: "Used in the wiki"
var _used_for: Array = []                # … [type, id] it is still to be filled for, a moment after the entry is shown
var _enemy_box: VBoxContainer          # bestiary merge: environments + groups of a monster / own enemy, environment chooser
var _enemy_chips: VBoxContainer        # … its chips
var _save_timer: Timer                 # saves the stat block editor a moment after the last change
var _text: RichTextLabel
var _detail_scroll: ScrollContainer
var _stat_head: VBoxContainer          # monster value tiles + ability row (real controls)
var _attribution: Label               # licence · attribution of the source (a package's: its attribution, whole text in the tooltip)
var _src_line: Label                  # entry of a package: "Source: <package> (<licence>) · <address>", never cut off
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
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.8
	_save_timer.timeout.connect(_flush_form)
	add_child(_save_timer)
	_thumb_timer = Timer.new()
	_thumb_timer.one_shot = true
	_thumb_timer.wait_time = 0.04
	_thumb_timer.timeout.connect(_load_thumbs)
	add_child(_thumb_timer)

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
		# distances of a metric source (German package) follow the campaign's units; term links can be switched off
		if key == "campaigns_selection" or key == TermLinker.SETTING or key == TermLinker.SETTING_NOTES:
			_refresh_if_needed.call_deferred())
	visibility_changed.connect(_refresh_if_needed)
	CompArt.hub().changed.connect(func(_id: String) -> void:
		_list_dirty = true                   # list icons, the picture filter
		_entry_sig = ""                      # the shown entry's actions ("Show on TV") follow its picture
		_refresh_if_needed.call_deferred())
	ConditionStore.changed.connect(func(_w: String) -> void:
		_struct_dirty = true                 # own conditions count in the type pills
		_list_dirty = true
		_refresh_if_needed.call_deferred())
	# bestiary merge: own enemies are library creatures
	Library.changed.connect(_on_library_changed)
	Library.item_changed.connect(func(id: String) -> void:
		if str(Library.get_item(id).get("kind", "")) == "creature":
			_on_library_changed()
		if _pic_items.has(id) or _thumbs.has(id):
			_thumbs.erase(id)                # another picture under the same id (an answer still on its way is old)
			_thumbs_pending.erase(id)
			_thumbs_soon())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_flush_form())
	_refresh_if_needed()


func _exit_tree() -> void:
	_flush_form()


func open(args: Dictionary) -> void:
	_pending_args = args.duplicate()
	var enemy := _enemy_args(args)
	if str(args.get("tab", "")) == "sources":
		_mode = "sources"
		_sources_dirty = true
	elif args.has("entry_id") or args.has("query") or args.has("type") or enemy:
		_mode = "browse"
		if str(args.get("type", "")) == "condition" or CompConditions.is_pseudo(str(args.get("entry_id", ""))):
			_force_browse = true             # conditions need no loaded source
		if enemy or str(args.get("type", "")) == "monster":
			_force_browse = true             # nor do own enemies
	var before := _world
	if args.has("world"):
		_world = str(args["world"]) if not Wiki.get_world(str(args["world"])).is_empty() else ""
	# the list stands as it was, also when only an entry is opened (_select_id). Only what no signal reports is compared
	# here (the worlds, the enemy groups); building 1,900 rows again took ~75 ms every time
	if _world != before or _world_items() != _worlds_shown or _groups_state() != _groups_sig:
		_struct_dirty = true
	_refresh_if_needed.call_deferred()


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not (event is InputEventKey) or not event.pressed:
		return
	var e := KeyMap.read("", event)
	if (e.meta_pressed or e.ctrl_pressed) and e.keycode == KEY_F and _browse.visible:
		_search.grab_focus()
		_search.select_all()
		accept_event()
	elif (e.meta_pressed or e.ctrl_pressed) and e.keycode == KEY_S and _form != null and is_instance_valid(_form):
		_flush_form()
		App.toast(tr("Saved"), "success")
		accept_event()

# ================================================================ refresh plumbing

func _on_compendium_changed() -> void:
	# a source was switched / added / updated / removed: show the selected entry again when it changed
	_drop_stale_entry()
	_struct_dirty = true
	_list_dirty = true
	_sources_dirty = true
	_refresh_if_needed.call_deferred()


func _refresh_if_needed() -> void:
	if not is_visible_in_tree():
		return
	_update_mode()
	_check_library()
	if _list_units != _units_state():
		_list_dirty = true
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


## The Library changed (often something else entirely): the list is built again only when an own enemy did.
func _check_library() -> void:
	if not _library_dirty:
		return
	_library_dirty = false
	if CompEnemies.count() != _own_enemies:
		_struct_dirty = true
	elif hash(CompEnemies.all_rows()) != _own_sig:
		_list_dirty = true
	_thumbs_soon()                       # a picture that was missing may be there now


func _units_state() -> String:
	return CompUnits.convert_distances("9 m")


static func _groups_state() -> int:
	return hash(EnemyDB.groups().map(func(g: Dictionary) -> Array: return [g["id"], g["name"]]))


func _update_mode() -> void:
	var has_sources := not Compendium.sources().is_empty()
	var has_rows := Compendium.count([], {"all": true}) > 0
	var own_enemies := CompEnemies.count() > 0     # bestiary merge: own enemies are browsed here without any source too
	var show_sources := _mode == "sources"
	_sources_panel.visible = show_sources
	if has_rows:
		_force_browse = false
	_first_run.visible = not show_sources and not has_sources and not has_rows and not own_enemies and not _force_browse
	_not_loaded.visible = not show_sources and has_sources and not has_rows and not _force_browse
	_browse.visible = not show_sources and (has_rows or _force_browse or (own_enemies and not has_sources))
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
	if bool(args.get("new_enemy", false)):
		new_enemy()
		return
	# an entry, a monster or an own enemy (entry_id | compendium_id | ref | item_id | creature_id): the first that exists
	var ids := CompEnemies.ids_from_args(args)
	if not ids.is_empty():
		for id in ids:
			if not _row_of(id).is_empty():
				_select_id(id)
				return
		App.toast(tr("This entry is not (or no longer) in the compendium."), "warning")
		return
	if not str(args.get("group_id", "")).is_empty():
		show_group(str(args["group_id"]))
		return
	if args.has("type"):
		_set_type(str(args["type"]))
	if args.has("query") or args.has("search"):
		_query = str(args.get("query", args.get("search", "")))
		_search.text = _query
	_list_dirty = true


## Navigation args that name a monster or an own enemy (or ask for a new one / an enemy group).
static func _enemy_args(args: Dictionary) -> bool:
	for k: String in ["ref", "item_id", "creature_id", "compendium_id", "group_id"]:
		if not str(args.get(k, "")).is_empty():
			return true
	return bool(args.get("new_enemy", false))


## Shows an entry and selects it in the list: a compendium entry, a condition or an own enemy ("lib:<item id>"). Search,
## favourites, system and source are cleared; the type's quick filters only when they would hide it.
func _select_id(id: String) -> void:
	var row := _row_of(id)
	if row.is_empty():
		return
	_check_library()
	var type := str(row["type"])
	var scoped := not _system.is_empty() or not _source.is_empty()
	var stands := type == _type and not scoped and _query.is_empty() and not _fav_only and not _struct_dirty and not _list_dirty \
		and is_visible_in_tree() and _browse.visible
	_mode = "browse"
	_force_browse = true
	_system = ""
	_source = ""
	_query = ""
	_fav_only = false
	_search.text = ""
	_fav_chip.set_pressed_no_signal(false)
	if stands and _select_row(id):
		_show_entry(id)                  # the list already shows it: only the entry changes
		return
	if _struct_dirty or scoped or not _type_buttons.has(type) or CompEnemies.count() != _own_enemies:
		_type = type
		_rebuild_selectors()
		_struct_dirty = false
	elif type != _type:
		_set_type(type)
	_selected_id = id
	_entry = {}
	_list_dirty = true
	_refresh_if_needed()
	if _browse.visible and not _listed(id) and _filters.has(_type):
		_filters.erase(_type)
		_rebuild_filters()
		_refresh_list()


## The Monster list filtered to an enemy group (the bestiary's group links).
func show_group(group_id: String) -> void:
	if EnemyDB.get_group(group_id).is_empty():
		return
	_mode = "browse"
	_force_browse = true
	_query = ""
	_search.text = ""
	_fav_only = false
	_fav_chip.set_pressed_no_signal(false)
	_source = ""                             # a group holds own enemies and monsters of every source
	_filters["monster"] = {"group": group_id}
	_rebuild_selectors()
	_set_type("monster")
	_struct_dirty = false
	_list_dirty = true
	_refresh_if_needed()


## Selects the entry's row in the list as it stands (without showing the entry). False = no such row.
func _select_row(id: String) -> bool:
	var it := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while it != null and str(it.get_metadata(0)) != id:
		it = it.get_next()
	if it == null:
		return false
	_selected_id = id
	_building = true
	it.select(0)
	_building = false
	_scroll_to_selected.call_deferred()
	return true


## Is the entry a row of the list as shown?
func _listed(id: String) -> bool:
	var it := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while it != null:
		if str(it.get_metadata(0)) == id:
			return true
		it = it.get_next()
	return false


## Ids of the rows as listed (tests, drivers).
func shown_ids() -> Array[String]:
	var out: Array[String] = []
	var it := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while it != null:
		out.append(str(it.get_metadata(0)))
		it = it.get_next()
	return out


## The entry shown ("" = none; own enemies "lib:<item id>").
func selected_id() -> String:
	return _selected_id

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
	# two ways to the same rules (SRD 5.2): the user chooses the language
	var en := UI.primary(tr("Add and load SRD 5.2"), "cloud-download", func() -> void: _add_preset(RECOMMENDED))
	var en_note := UI.label(tr("English content · about 1,800 entries"), "Small")
	en_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var de := UI.primary(tr("Install SRD 5.2.1 in German"), "download", _install_german_first)
	var de_note := UI.label(tr("German content · about 1,900 entries incl. rules"), "Small")
	de_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var choices := UI.hbox([UI.vbox([en, en_note], 4), UI.vbox([de, de_note], 4)], 24)
	choices.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(choices)
	var note := UI.label(tr("5E (2024) compatible · CC-BY-4.0 license · you can install both and choose which is active"), "Small")
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(note)
	var more := UI.button(tr("Browse other sources"), "database", _toggle_sources, "Flat")
	more.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(more)
	v.add_child(_conditions_link())
	v.add_child(_enemy_link())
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
		elif not bool(s["installed"]) and not bool(s.get("packaged", false)):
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
	_not_loaded_box.add_child(_conditions_link())
	_not_loaded_box.add_child(_enemy_link())


## Conditions (pictures on tokens, own conditions) work without any rules source.
func _conditions_link() -> Button:
	var b := UI.button(tr("Conditions and their pictures"), "heart-pulse", func() -> void: open({"type": "condition"}), "Flat",
		tr("Conditions: pictures on tokens, own conditions, who sees what"))
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return b


## Own enemies (bestiary merge) work without any rules source too: a new one opens its stat block editor.
func _enemy_link() -> Button:
	var b := UI.button(tr("New enemy"), "skull", func() -> void: open({"new_enemy": true}), "Flat", tr("An enemy of your own with a full stat block"))
	b.name = "NewEnemy"
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return b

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
	_world_opt = UI.option([], "", func(v: Variant) -> void: _set_world(str(v)))
	_world_opt.name = "World"
	_world_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # world names are user data
	_world_opt.clip_text = true
	_world_opt.custom_minimum_size.x = UI.s(170)
	_world_opt.tooltip_text = tr("Pictures and condition settings apply to every world, or only to the chosen one")
	_pic_opt = UI.option([[tr("All entries"), ""], [tr("With picture"), "with"], [tr("Without picture"), "without"]], "", func(v: Variant) -> void:
		_pic_filter = str(v)
		_refresh_list())
	_pic_opt.name = "PictureFilter"
	_pic_opt.tooltip_text = tr("Show only entries that have a picture, or only those still without one")
	var bulk := UI.icon_button("folder-plus", tr("Assign pictures from a folder: the file names are matched to the entries (“goblin.webp” → Goblin), with a check list first"),
		func() -> void: CompArtBulk.open(self, _type, _world), 18)
	bulk.name = "BulkPictures"
	var toolbar := UI.hbox([_system_opt_box, _search, _fav_chip, _pic_opt, bulk, _world_opt], 8)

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
	_tree.set_drag_forwarding(_get_drag, Callable(), Callable())   # bestiary merge: monsters onto scenes, Play, the editor
	UI.expand(_tree)
	_tree.resized.connect(_thumbs_soon)
	_tree.visibility_changed.connect(_thumbs_soon)
	for c in _tree.get_children(true):
		if c is VScrollBar:
			(c as VScrollBar).value_changed.connect(func(_v: float) -> void: _thumbs_soon())
	_count_label = UI.label("", "Small")
	_list_empty_box = UI.vbox([], 8)
	_list_empty_box.alignment = BoxContainer.ALIGNMENT_CENTER
	var le_center := CenterContainer.new()
	le_center.add_child(_list_empty_box)
	_list_empty = UI.expand(le_center)
	_list_empty.visible = false
	_own_btn = UI.button(tr("+ Own entry"), "", _add_own, "", tr("An entry of your own in this category"))
	_own_btn.name = "AddOwn"
	_own_btn.visible = false
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_monsters = CompMonsterViews.new(self)
	_monsters.picked.connect(func(id: String) -> void:
		_select_row(id)
		_show_entry(id))
	_monsters.menu_asked.connect(_row_menu)
	_monsters.switched.connect(func() -> void: _tree.visible = not shown_ids().is_empty() and not _monsters.active())
	_monsters.hits.drag_of = func(ref: String, from: Control) -> Variant:
		var data: Variant = drag_data_for(CompEnemies.list_id(ref))
		if data != null:
			DragCard.put(from, str((data as Dictionary)["name"]), "skull")
		return data
	var left := UI.vbox([_monsters.head, SoftEdge.wrap(_tree), _monsters.hits, _list_empty, UI.hbox([_count_label, _own_btn], 8)], 6)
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
	_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # rules text
	TermLinker.attach(_text, self)
	_stat_head = UI.vbox([], 6)
	_stat_head.visible = false
	_cond_box = UI.vbox([], 8)
	_cond_box.name = "OnTokens"
	_cond_box.visible = false
	_used_box = UI.vbox([], 4)
	_used_box.name = "UsedInWiki"
	_used_box.visible = false
	_enemy_chips = UI.vbox([], 0)
	_enemy_box = UI.vbox([_enemy_chips], 8)
	_enemy_box.name = "EnemyExtras"
	_enemy_box.visible = false
	_detail_body = UI.vbox([_enemy_box, _stat_head, _text, _cond_box, _used_box], 10)
	_detail_scroll = UI.scroll(UI.margin(_detail_body, 0, 0, 2))
	(_detail_scroll.get_child(0) as MarginContainer).add_theme_constant_override("margin_right", UI.s(12))
	_attribution = UI.label("", "Small")
	_attribution.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_attribution.max_lines_visible = 2
	_attribution.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_attribution.mouse_filter = Control.MOUSE_FILTER_STOP
	_attribution.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# a package's licence asks for its attribution next to its text: package + licence on their own line, never cut off
	_src_line = UI.label("", "Small")
	_src_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_src_line.mouse_filter = Control.MOUSE_FILTER_STOP
	_src_line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var foot := UI.vbox([_src_line, _attribution], 2)
	_art_bar = CompArtBar.new()
	_art_bar.name = "ArtBar"
	# the pictures stand left of the entry (title, text …); in a narrow pane above its text (_place_art)
	_cond_side = MarginContainer.new()
	_cond_side.name = "CondPreview"
	_cond_side.visible = false
	for m: String in ["margin_left", "margin_right", "margin_bottom"]:
		_cond_side.add_theme_constant_override(m, 0)
	_art_col = UI.vbox([_art_bar, _cond_side], 0)
	_art_side = UI.scroll(_art_col)
	_art_side.name = "ArtSide"
	_art_side.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_art_side.visible = false
	var entry_col := UI.vbox([UI.hbox([_title, _fav_btn]), _subtitle, _art_bar.add_row, _actions, UI.sep(), _detail_scroll, foot], 8)
	UI.expand(entry_col)
	_detail = SideBox.new()
	_detail.sep = UI.s(16)
	_detail.add_child(_art_side)
	_detail.add_child(entry_col)
	_detail.resized.connect(_place_art)
	_art_bar.layout_changed.connect(_place_art)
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
	if TermLinker.is_term_meta(url):
		# a linked term (rule, condition, spell …): its entry opens here
		var target := str(AppLinks.parse(url).get("id", ""))
		if not target.is_empty() and target != _selected_id:
			open({"entry_id": target})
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
	if _source == EVERY:
		o["all"] = true
	elif not _source.is_empty():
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
	var world := str(Wiki.get_world(WorldPrefs.world_in_use()).get("name", "")) if Compendium.is_filtered() else ""
	var src_items: Array = [[tr("All sources") if world.is_empty() else tr("What exists in “%s”") % world, ""]]
	var src_ok := false
	if not world.is_empty():
		src_items.append([tr("Everything installed"), EVERY])
		src_ok = _source == EVERY
	for s in Compendium.sources():
		if not bool(s["enabled"]) or not bool(s["installed"]) or not Compendium.in_world(str(s["id"])):
			continue
		if not _system.is_empty() and str(s["system"]) != _system:
			continue
		src_items.append([str(s["name"]), str(s["id"])])
		if str(s["id"]) == _source:
			src_ok = true
	src_items.append([tr("Own entries"), Compendium.OWN])
	if _source == Compendium.OWN:
		src_ok = true
	if not src_ok:
		_source = ""
	_fill_worlds()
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
	var pseudo := CompConditions.count(_world_key(), _scope())
	if pseudo > 0:
		counts["condition"] = int(counts.get("condition", 0)) + pseudo
	_own_enemies = CompEnemies.count()
	var mine := CompEnemies.count(_scope())
	if mine > 0:
		counts["monster"] = int(counts.get("monster", 0)) + mine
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
	if not _type.is_empty() and _type != "monster" and int(counts.get(_type, 0)) == 0:
		_type = ""
	UI.clear(_type_row)
	_type_buttons.clear()
	for t in types:
		var n := total if t.is_empty() else int(counts.get(t, 0))
		if n == 0 and not t.is_empty() and t != "monster":
			continue                             # the monsters stay: own enemies are made there (also without any source)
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
	_groups_sig = _groups_state()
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
			nodes.append_array(_enemy_filters())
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


## The bestiary's filters of the Monster area: environment and enemy group (the group one only when there are groups).
func _enemy_filters() -> Array:
	var env_items: Array = [[tr("All environments"), ""]]
	for e: Array in EnemyDB.ENVIRONMENTS:
		env_items.append([I18n.t(str(e[1])), str(e[0])])
	var env := UI.option(env_items, str(_f("env")), func(v: Variant) -> void: _set_f("env", str(v)))
	env.name = "EnvFilter"
	var gs := EnemyDB.groups()
	var g_items: Array = [[tr("All groups"), ""]]
	var known := false
	for g: Dictionary in gs:
		g_items.append([str(g["name"]), str(g["id"])])
		known = known or str(g["id"]) == str(_f("group"))
	if not known:
		(_filters.get(_type, {}) as Dictionary).erase("group")       # a deleted group
	var grp := UI.option(g_items, str(_f("group")), func(v: Variant) -> void: _set_f("group", str(v)))
	grp.name = "GroupFilter"
	grp.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # group names are user data
	grp.visible = not gs.is_empty()
	return [env, grp]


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
	_own_sig = hash(CompEnemies.all_rows())
	_list_units = _units_state()
	# asked for once, not per row
	var layers := CompArt.layers(_world_key())
	var style := ArtPacks.style_of("compendium", _world_key())
	var cid := CompUnits.current_campaign()
	if cid.is_empty():
		cid = CompUnits.NO_CAMPAIGN
	var types: Array = [] if _type.is_empty() else [_type]
	var opts := _search_opts()
	var rows := Compendium.search(_query, types, 0, opts)
	if _type.is_empty() or _type == "condition":
		var extra := CompConditions.rows(_world_key(), _query, opts)
		if _type.is_empty() and not extra.is_empty():
			rows = CompEnemies.merge(rows, extra, _query, false)   # in one walk: "All" can hold thousands of rows
		elif not extra.is_empty():
			rows.append_array(extra)
			rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	if _type.is_empty() or _type == "monster":
		# bestiary merge: the GM's own enemies among the monsters
		rows = CompEnemies.merge(rows, CompEnemies.rows(_query, opts), _query, str(opts.get("sort", "")) == "num")
	if _type == "monster":
		rows = CompEnemies.filter_extra(rows, str(_f("env")), str(_f("group")))
	_own_btn.visible = _type == "condition" or _type == "monster" or Compendium.OWN_TYPES.has(_type)
	_own_btn.tooltip_text = tr("A condition of your own (Burning, Blessed …)") if _type == "condition" else \
		(tr("An enemy of your own with a full stat block") if _type == "monster" else tr("An entry of your own in this category"))
	if not _pic_filter.is_empty():
		var want := _pic_filter == "with"
		rows = rows.filter(func(r: Dictionary) -> bool: return (not _own_picture(r, layers).is_empty()) == want)
	var total := rows.size()
	_pic_items.clear()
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
		var pic := _row_picture(row, layers, style)
		if not pic.is_empty():
			_set_thumb(it, pic)
		var summary := Compendium.row_summary(row, cid)
		if show_type:
			summary = Compendium.type_label(str(row["type"])) + (" · " + summary if not summary.is_empty() else "")
		if bool(row.get("own", false)):
			# own entries are marked as such (and found with the source filter "Own entries")
			summary = (tr("Own · this world") if bool(row.get("world", false)) else tr("Own")) + (" · " + summary if not summary.is_empty() else "")
			it.set_icon(1, UI.icon("user", 14, AppTheme.ACCENT))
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
		_scroll_to_selected.call_deferred()      # by id at call time: the list may be rebuilt again before it runs
	_thumbs_soon()
	var label := (tr("%d entry") if total == 1 else tr("%d entries")) % total
	if total > n:
		label = tr("%d entries · showing the first %d – narrow them down with search or filters") % [total, n]
	elif total == 0:
		if _query.is_empty():
			label = tr("No matches among your favorites") if _fav_only else tr("No matches")
		else:
			label = (tr("No matches for “%s” among your favorites") if _fav_only else tr("No matches for “%s”")) % _query
	_count_label.text = label
	_monsters.show_rows(rows if _type == "monster" else [], _selected_id)
	_tree.visible = total > 0 and not _monsters.active()
	_list_empty.visible = total == 0
	if total == 0:
		_rebuild_list_empty()
	# keep the detail pane in sync with the cache (entry may have been re-normalized or removed)
	if not _selected_id.is_empty():
		if _row_of(_selected_id).is_empty():
			_show_entry("")
		elif _entry.is_empty():
			_show_entry(_selected_id)


## Scroll the list to the selected row. Looked up when it runs – a row object kept across a deferred call would be
## gone when the list was rebuilt meanwhile (two changes in one frame), and the tree would crash on it.
func _scroll_to_selected() -> void:
	if not is_instance_valid(_tree) or _tree.get_root() == null:
		return
	var it := _tree.get_selected()
	if it != null and str(it.get_metadata(0)) == _selected_id:
		_tree.scroll_to_item(it, true)


## Empty list: say why and offer the way out (clear search / favorites / quick filters).
func _rebuild_list_empty() -> void:
	UI.clear(_list_empty_box)
	var has_filters := not (_filters.get(_type, {}) as Dictionary).is_empty()
	_list_empty_box.add_child(UI.icon_rect("star" if _fav_only and _query.is_empty() and not has_filters else "search", 36, AppTheme.FAINT))
	var title := UI.h3(tr("No favorites yet") if _fav_only and _query.is_empty() and not has_filters else tr("No matches"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_list_empty_box.add_child(title)
	var hint := tr("Mark entries with the star to find them here quickly.")
	var no_monsters := _type == "monster" and _query.is_empty() and not has_filters and not _fav_only
	if no_monsters:
		hint = tr("No monsters yet: make an enemy of your own or set up a compendium source.")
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
	if no_monsters:
		_list_empty_box.add_child(_enemy_link())
		var src := UI.button(tr("Manage sources"), "database", _toggle_sources, "Flat")
		src.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_list_empty_box.add_child(src)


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
	if it != null:
		_row_menu(str(it.get_metadata(0)))


func _row_menu(id: String) -> void:
	var fav := Compendium.is_favorite(id)
	if CompConditions.is_pseudo(id):
		UI.context_menu(self, [[tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: _set_favorite(id, not fav)]])
		return
	if CompEnemies.is_ref(id):
		UI.context_menu(self, [
			[tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: _set_favorite(id, not fav)],
			[tr("Edit"), "pencil", func() -> void: _edit_enemy(id)],
			[tr("Duplicate"), "copy", func() -> void: _duplicate_enemy(id)],
			[tr("Add to scene …"), "plus", func() -> void: add_to_scene(id)],
			[tr("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["monsters", EnemyDB.ref_id(id)]])],
			null,
			[tr("Delete"), "trash-2", func() -> void: delete_enemy(id)],
		])
		return
	var items: Array = [
		[tr("Remove from favorites") if fav else tr("Add to favorites"), "star", func() -> void: _set_favorite(id, not fav)],
		[tr("Copy as Markdown"), "copy", func() -> void: _copy_markdown(id)],
	]
	var row := Compendium.get_row(id)
	if str(row.get("type", "")) == "monster":
		items.append(null)
		var copy := Compendium.library_item_for(id)
		items.append([tr("Show own copy") if not copy.is_empty() else tr("Copy as own enemy"), "skull", func() -> void: _add_to_library(id)])
		items.append([tr("Add to scene …"), "plus", func() -> void: add_to_scene(CompEnemies.ref_of(id))])
	UI.context_menu(self, items)

# ================================================================ detail pane

## What the shown entry depends on besides its id: when its source was (re)loaded or installed, whether term links
## are on, and – for a source written in metres – the campaign whose units the distances use.
func _entry_signature(id: String) -> String:
	if id.is_empty():
		return ""
	if CompConditions.is_pseudo(id):
		return "cond"
	if CompEnemies.is_ref(id):
		var it := Library.get_item(EnemyDB.ref_id(id))
		return "enemy|%s|%s|%s" % [it.get("updated", ""), it.get("name", ""), TermLinker.enabled_for("compendium")]
	if Compendium.is_own(id):
		return "own|%d" % hash(Compendium.own_entry(id))
	var row := Compendium.get_row(id)
	var src := Compendium.get_source(str(row.get("source", "")))
	var units := CompUnits.signature()
	return "%s|%s|%s|%s" % [src.get("fetched_at", 0), src.get("package_version", ""), units, TermLinker.enabled_for("compendium")]


## Forget the shown entry when its state changed (the list refresh shows it again). True if dropped.
func _drop_stale_entry() -> bool:
	if _selected_id.is_empty() or _entry.is_empty() or _entry_signature(_selected_id) == _entry_sig:
		return false
	if not _editing_ref.is_empty() and _editing_ref == _selected_id:
		return false                          # the stat block editor is open: it shows the newest state
	_entry = {}
	return true


## The world whose wiki the compendium works with: the chosen picture world, else the current one.
func _wiki_world() -> String:
	return _world if not _world.is_empty() else WorldContext.world_id()


func _enemy_to_wiki(id: String) -> void:
	var e := WikiCmp.enemy_from_monster(_wiki_world(), id, str(_entry.get("name", "")))
	if e.is_empty():
		App.toast(tr("The enemy could not be made."), "error")
		return
	App.navigate("wiki", {"page_id": str(e["id"]), "edit": true})


## Filled two frames after the entry is on the screen: after a change of the wiki the first look reads the whole world.
func _fill_used_soon(type: String, id: String) -> void:
	_used_for = [type, id]
	_next_frame(_fill_used_next)


func _fill_used_next() -> void:
	_next_frame(_fill_used)


func _next_frame(c: Callable) -> void:
	if is_inside_tree() and not get_tree().process_frame.is_connected(c):
		get_tree().process_frame.connect(c, CONNECT_ONE_SHOT)


func _fill_used() -> void:
	if _used_for.is_empty():
		return                               # another entry without this part is shown
	var type := str(_used_for[0])
	var id := str(_used_for[1])
	_used_for = []
	UI.clear(_used_box)
	var rows := WikiCmp.used_in(_wiki_world(), type, id)
	_used_box.visible = not rows.is_empty()
	if rows.is_empty():
		return
	_used_box.add_child(UI.label(tr("Used in the wiki").to_upper(), "Small"))
	var flow := UI.flow([], 6)
	for r: Dictionary in rows:
		var t := WikiTpl.get_tpl(_wiki_world(), str(r["kind"]))
		var b := UI.button(str(r["title"]), str(t.get("icon", "file-text")), func() -> void: App.navigate("wiki", {"page_id": r["id"]}), "Flat",
			"%s · %s" % [I18n.t(str(t.get("label", ""))), r["how"]])
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		flow.add_child(b)
	_used_box.add_child(flow)


func _show_entry(id: String) -> void:
	_flush_form()                             # the stat block editor of an own enemy is built again (or goes)
	_form = null
	_form_ref = ""
	if _editing_ref != id:
		_editing_ref = ""
	_selected_id = id
	_monsters.mark(id)
	_used_for = []
	UI.clear(_used_box)
	_used_box.visible = false
	UI.clear(_enemy_chips)
	for c: Node in _enemy_box.get_children():
		if c != _enemy_chips:
			_enemy_box.remove_child(c)
			c.queue_free()
	_enemy_box.visible = false
	if CompEnemies.is_ref(id):
		_show_enemy(id)
		return
	if CompConditions.is_pseudo(id):
		_show_pseudo(id)
		return
	_entry = Compendium.get_entry(id) if not id.is_empty() else {}
	_entry_sig = _entry_signature(id)
	var has := not _entry.is_empty()
	_detail.visible = has
	_detail_empty.visible = not has
	if not has:
		_show_on_tokens("")
		_art_bar.show_entry("")
		return
	_fav_btn.visible = true
	_art_bar.show_entry(id, _world)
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
		if _lib_items.has(id) and Library.has_item(str(_lib_items[id])):
			# bestiary merge: the own copy is listed here, among the monsters
			var copy := CompEnemies.PREFIX + str(_lib_items[id])
			_actions.add_child(UI.button(tr("Show own copy"), "skull", func() -> void: _select_id(copy), "", tr("Show the own enemy made from this monster")))
		else:
			_lib_items.erase(id)
			var take := UI.primary(tr("Copy as own enemy"), "skull", func() -> void: _add_to_library(id))
			take.tooltip_text = tr("An own enemy made from this monster, with a stat block you can change")
			_actions.add_child(take)
		var wiki_world := _wiki_world()
		if not wiki_world.is_empty() and WikiTpl.is_on(wiki_world, "enemy"):
			_actions.add_child(UI.button(tr("Enemy in the wiki"), "plus", func() -> void: _enemy_to_wiki(id), "",
				tr("A new enemy entry of the world, based on this monster (picture and stat block come from it)")))
		var ref := CompEnemies.ref_of(id)
		_actions.add_child(UI.button(tr("Add to scene …"), "plus", func() -> void: add_to_scene(ref)))
		_actions.add_child(CompEnemyUi.groups_menu(self, ref, _groups_changed))
		_actions.add_child(CompEnemyUi.loot_menu(self, ref))
	if Compendium.is_own(id):
		_subtitle.text = "%s · %s" % [Compendium.type_label(type), tr("Own entry")]
		if not str(_entry.get("system", "")).is_empty():
			_subtitle.text += " · " + Compendium.system_label(str(_entry["system"]))
		_actions.add_child(UI.button(tr("Edit"), "pencil", func() -> void: _edit_own(id), "", tr("Change this own entry")))
		_actions.add_child(UI.button(tr("Delete"), "trash-2", func() -> void: _delete_own(id), "Danger"))
	_add_tv_button(id)
	_actions.add_child(UI.button(tr("Copy"), "copy", func() -> void: _copy_markdown(id), "", tr("Copy the entry to the clipboard as Markdown")))
	var url := str(_entry.get("url", ""))
	if url.begins_with("http"):
		_actions.add_child(UI.button(tr("Source"), "external-link", func() -> void: OS.shell_open(url), "", tr("Open the entry at its source: %s") % url))
	var monster := type == "monster"
	_fill_used_soon(type, id)
	_build_stat_block(src)
	if monster:
		_fill_enemy_box(id)
	# term linking: rules, conditions, spells … of the text get their hover card (never the entry itself)
	_text.visible = not monster
	_text.text = "" if monster else TermLinker.linkify_bbcode(Render.bbcode(_entry, src, false), _term_opts(src))
	_detail_scroll.scroll_vertical = 0
	var attr := str(src.get("attribution", "")).strip_edges()
	var lic := str(src.get("license", _entry.get("license", "")))
	# entry of a package: package + licence (+ address) always in full, its attribution below (whole text in the tooltip)
	var sl := Render.attribution_line(_entry)
	var at: Dictionary = _entry["attr"] if _entry.get("attr") is Dictionary else {}
	var tip := attr
	if not sl.is_empty():
		if not str(at.get("url", "")).is_empty():
			sl += " · " + str(at["url"])
		tip = sl + ("\n\n" + attr if not attr.is_empty() else "")
		if not str(at.get("license_url", "")).is_empty():
			tip += "\n" + str(at["license_url"])
		_attribution.text = attr.replace("\n", " ")
	else:
		_attribution.text = ("%s · %s" % [lic, attr.replace("\n", " ")]) if not attr.is_empty() else lic
	_attribution.tooltip_text = tip
	_attribution.visible = not _attribution.text.is_empty()
	_src_line.text = sl
	_src_line.tooltip_text = tip
	_src_line.visible = not sl.is_empty()
	if monster:
		# the stat block has its own footer (source, licence, attribution)
		_src_line.visible = false
		_attribution.visible = false
	_show_on_tokens(CompConditions.key_for_row(Compendium.get_row(id)))

# ================================================================ conditions (catalogue: pictures on tokens, own ones)

## "-" = global only, else the chosen world (Conditions / CompConditions world argument).
func _world_key() -> String:
	return "-" if _world.is_empty() else _world


## Index row of a compendium entry or pseudo row of a condition or an own enemy ({} if unknown).
func _row_of(id: String) -> Dictionary:
	if CompEnemies.is_ref(id):
		return CompEnemies.row(id)
	if CompConditions.is_pseudo(id):
		return CompConditions.row_for(CompConditions.key_of(id), _world_key())
	return Compendium.get_row(id)


func _world_items() -> Array:
	var items: Array = [[tr("Global (every world)"), ""]]
	for w: Dictionary in Wiki.worlds():
		items.append([tr("World: %s") % str(w["name"]), str(w["id"])])
	return items


func _fill_worlds() -> void:
	var items := _world_items()
	if not _world.is_empty() and Wiki.get_world(_world).is_empty():
		_world = ""
	if items != _worlds_shown or str(UI.option_value(_world_opt)) != _world:
		_worlds_shown = items
		UI.option_set_items(_world_opt, items, _world)
	_world_opt.visible = items.size() > 1


## The target of pictures and condition settings ("" = global).
func _set_world(wid: String) -> void:
	_world = wid if wid.is_empty() or not Wiki.get_world(wid).is_empty() else ""
	UI.option_select(_world_opt, _world)
	if _cond_panel != null:
		_cond_panel.set_target(_world)
	if not _art_bar.entry_id.is_empty():
		_art_bar.show_entry(_art_bar.entry_id, _world)
	_struct_dirty = true                     # a world has own conditions of its own
	_list_dirty = true
	_refresh_if_needed()


## A condition without an entry in the sources: an own condition, or a rule condition no active source describes.
func _show_pseudo(id: String) -> void:
	var row := _row_of(id)
	_entry = {"id": id, "type": "condition", "pseudo": true} if not row.is_empty() else {}
	_art_bar.show_entry(id if not row.is_empty() else "", _world)      # its Compendium picture, as for every entry
	_entry_sig = _entry_signature(id)
	_detail.visible = not row.is_empty()
	_detail_empty.visible = row.is_empty()
	if row.is_empty():
		_show_on_tokens("")
		return
	var own := bool(row.get("own", false))
	_title.text = str(row["name"])
	_title.tooltip_text = _title.text
	_subtitle.text = "%s · %s" % [Compendium.type_label("condition"), tr("Own entry") if own else tr("Rule condition")]
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_fav_btn.visible = true
	_update_fav_button()
	UI.clear(_actions)
	_add_tv_button(id)
	UI.clear(_stat_head)
	_stat_head.visible = false
	_text.visible = not own
	_text.text = "" if own else "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), tr("No loaded source describes this condition. Its rules text appears here once a rules source is active.")]
	_src_line.visible = false
	_attribution.visible = false
	_detail_scroll.scroll_vertical = 0
	_show_on_tokens(str(row["cond_key"]))


## The token settings of a condition below its text (key "" = none: the shown entry is no known condition).
func _show_on_tokens(key: String) -> void:
	if key.is_empty():
		_cond_box.visible = false
		if _cond_panel != null:
			_cond_panel.flush()
		_place_art()
		return
	if _cond_panel == null:
		_cond_panel = ConditionsPanel.new()
		_cond_panel.name = "Conditions"
		_cond_panel.embedded = true
		_cond_box.add_child(UI.sep())
		_cond_box.add_child(UI.h3(tr("Effect on tokens")))
		_cond_box.add_child(_cond_panel)
		_cond_panel.setup(_world, key)
	else:
		if _cond_panel.target != _world:
			_cond_panel.set_target(_world)
		_cond_panel.select(key)
	_cond_box.visible = true
	_place_art()


## The picture of a list row as it applies to the chosen world ("" = none): a condition's Compendium picture (not its
## pictures on tokens), else CompArt; an entry nobody gave a picture shows the one of the picture style or its placeholder.
## layers: CompArt.layers() of a list, style: ArtPacks.style_of(), both read once.
func _row_picture(row: Dictionary, layers: Array = [], style := "") -> String:
	var pic := _own_picture(row, layers)
	return pic if not pic.is_empty() or row.is_empty() else ArtPacks.of_row(_style_row(row), "", false, style if not style.is_empty() else ArtPacks.style_of("compendium", _world_key()))


## A condition's row by its key (it has the English name).
static func _style_row(row: Dictionary) -> Dictionary:
	return {"type": "condition", "name_en": str(row["cond_key"])} if row.has("cond_key") else row


## The picture somebody assigned ("" = none).
func _own_picture(row: Dictionary, layers: Array = []) -> String:
	if CompEnemies.is_ref(str(row.get("id", ""))):
		return CompEnemies.picture_of(row)
	if str(row.get("type", "")) == "condition":
		var key := str(row.get("cond_key", "")) if row.has("cond_key") else CompConditions.key_for_row(row)
		return Conditions.picture_of(key, _world_key()) if not key.is_empty() else ""
	return CompArt.picture_of(CompArt.art_of_row(row, _world_key(), false, layers))


## The row's picture as a small icon before its name. Pictures are loaded for the rows that are seen (_load_thumbs); the
## row has its final height from the start, so nothing moves when they come.
func _set_thumb(it: TreeItem, asset_id: String) -> void:
	it.set_icon_max_width(0, UI.s(22))
	(_pic_items.get_or_add(asset_id, []) as Array).append(it)
	if _thumbs.has(asset_id):
		it.set_icon(0, _thumbs[asset_id])
	var meta: Variant = Library.get_item(asset_id).get("meta")
	if meta is Dictionary and Store.i((meta as Dictionary).get("w", 0)) > 0:
		it.custom_minimum_height = floori(UI.s(22) * float(Store.i((meta as Dictionary).get("h", 0))) / float(Store.i((meta as Dictionary)["w"])))
	it.set_meta("pic", asset_id)


func _thumbs_soon() -> void:
	if _thumb_timer != null and _thumb_timer.is_inside_tree() and _thumb_timer.is_stopped():
		_thumb_timer.start()


## Asks for the pictures of the rows in sight, from top to bottom (the Library serves them in this order), then of a few
## around them.
func _load_thumbs() -> void:
	if not _tree.is_visible_in_tree() or _pic_items.is_empty():
		return
	var it := _tree.get_item_at_position(Vector2(UI.s(8), UI.s(8)))
	if it == null and _tree.get_root() != null:
		it = _tree.get_root().get_first_child()
	var n := THUMB_MARGIN * 2 + ceili(_tree.size.y / UI.s(16))
	var above := 0
	while above < THUMB_MARGIN and it != null and it.get_prev() != null:
		it = it.get_prev()
		above += 1
	var want: Array[String] = []
	while it != null and want.size() < n:
		want.append(str(it.get_meta("pic", "")))
		it = it.get_next()
	want = want.slice(above) + want.slice(0, above)
	for id in want:
		if id.is_empty():
			continue
		if _thumbs.has(id):
			var tex: Texture2D = _thumbs[id]
			_thumbs.erase(id)            # used last
			_thumbs[id] = tex
		elif not _thumbs_pending.has(id):
			_thumb_serial += 1
			_thumbs_pending[id] = _thumb_serial
			Library.request_thumbnail(id, _on_thumb.bind(id, _thumb_serial), 64)
	_trim_thumbs(maxi(THUMB_KEEP, n))


## Lets go of the pictures not seen for the longest time (their rows get them again when they come into sight).
func _trim_thumbs(keep: int) -> void:
	while _thumbs.size() > keep:
		var id: String = _thumbs.keys()[0]
		_thumbs.erase(id)
		for it: TreeItem in _pic_items.get(id, []):
			it.set_icon(0, _star if Compendium.is_favorite(str(it.get_metadata(0))) else null)


func _on_thumb(tex: Variant, asset_id: String, serial: int) -> void:
	if int(_thumbs_pending.get(asset_id, 0)) != serial:
		return                               # the picture was changed meanwhile: its new one is asked for
	_thumbs_pending.erase(asset_id)
	if not (tex is Texture2D) or not is_instance_valid(_tree) or not is_inside_tree():
		return
	_thumbs[asset_id] = tex
	for it: TreeItem in _pic_items.get(asset_id, []):
		it.set_icon(0, tex)


## "Show on TV" for an entry with a picture, while a scene runs. The GM decides: nothing is ever shown by itself.
func _add_tv_button(id: String) -> void:
	var pic := _row_picture(_row_of(id))
	if not Play.is_running() or pic.is_empty() or ArtPacks.is_placeholder(pic):
		return
	var b := UI.button(tr("Show on TV"), "tv", func() -> void: show_on_tv(id), "", tr("Show this entry's picture to the players"))
	b.name = "ShowOnTv"
	_actions.add_child(b)


## The entry's picture as a handout on the player display (title = the entry's name). False = nothing to show.
func show_on_tv(id: String) -> bool:
	var row := _row_of(id)
	var pic := _row_picture(row)
	if pic.is_empty() or ArtPacks.is_placeholder(pic) or not Play.is_running():
		return false
	Play.show_handout({"id": "cmp-image-" + id, "title": str(row.get("name", "")), "caption": "", "asset_id": pic})
	if Play.is_player_window_open():
		App.toast(tr("Shown on the player display."), "success")
	else:
		App.toast(tr("The player display is closed – the picture appears as soon as you open it."), "info")
	return true


## The entry pane: a side column (the first child, as wide as it needs) left of the entry (the second child, the rest).
## Its smallest width is the entry's alone, so the column never makes the pane wider – _place_art() hides the column
## when the pane has no room for both (room_needed()).
class SideBox extends Container:
	var sep := 16

	func _get_minimum_size() -> Vector2:
		return (get_child(1) as Control).get_combined_minimum_size() if get_child_count() > 1 else Vector2.ZERO

	## The width at which both stand side by side.
	func room_needed() -> float:
		if get_child_count() < 2:
			return 0.0
		return (get_child(0) as Control).get_combined_minimum_size().x + sep + (get_child(1) as Control).get_combined_minimum_size().x

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN or get_child_count() < 2:
			return
		var side := get_child(0) as Control
		var main := get_child(1) as Control
		var x := 0.0
		if side.visible:
			var w := side.get_combined_minimum_size().x
			fit_child_in_rect(side, Rect2(0, 0, w, size.y))
			x = w + sep
		fit_child_in_rect(main, Rect2(x, 0, maxf(main.get_combined_minimum_size().x, size.x - x), size.y))


## Where the entry's pictures stand: left of the entry when the pane is wide enough for both, else above its text.
## Without a picture the column is gone (the entry has the whole width).
func _place_art() -> void:
	if _art_bar == null or _detail == null:
		return
	var has := _art_bar.has_pictures()
	# wide: the pane has room for the column next to everything the entry needs
	var wide := _detail.size.x >= maxf(UI.s(ART_SIDE_MIN_PX), _detail.room_needed())
	var above := has and not wide
	var home: Node = _detail_body if above else _art_col
	if _art_bar.get_parent() != home:
		_art_bar.get_parent().remove_child(_art_bar)
		home.add_child(_art_bar)
		home.move_child(_art_bar, 0)
	_art_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# a condition's token preview stands below the entry's picture and stays there while its settings scroll; in a
	# narrow pane it is part of the settings
	var preview_here := wide and _cond_box != null and _cond_box.visible and _cond_panel != null
	_cond_side.visible = preview_here
	_cond_side.add_theme_constant_override("margin_top", UI.s(14) if has else 0)
	if _cond_panel != null:
		_cond_panel.set_preview_host(_cond_side if preview_here else null)
	_art_side.visible = (has and not above) or preview_here


## A picture file dropped on the window while an entry is shown: imported into the Library and assigned to the entry
## (a condition: its picture on tokens).
func handle_files_dropped(files: PackedStringArray) -> bool:
	if not _browse.visible or not _detail.visible or files.is_empty():
		return false
	for path in files:
		if not LibImport.IMAGE_EXTS.has(path.get_extension().to_lower()):
			continue
		if _art_bar.drop_file(path):          # the entry's picture (a condition: its Compendium picture)
			return true
	return false


## "+ Own entry" below the list: an own entry of the shown type.
func _add_own() -> void:
	match _type:
		"condition":
			_ask_own_condition()
		"monster":
			new_enemy()                  # bestiary merge: own enemies live here
		_:
			if Compendium.OWN_TYPES.has(_type):
				CompOwnEditor.open(self, _type, {}, _system, _on_own_saved)


func _edit_own(id: String) -> void:
	var e := Compendium.own_entry(id)
	if not e.is_empty():
		CompOwnEditor.open(self, str(e["type"]), e, "", _on_own_saved)


func _on_own_saved(id: String) -> void:
	_selected_id = id
	_entry = {}                              # shown again (changed text) with the list refresh
	_list_dirty = true
	_refresh_if_needed()
	_show_entry(id)


func _delete_own(id: String) -> void:
	var name := str(Compendium.get_row(id).get("name", ""))
	UI.confirm(self, tr("Delete own entry"), tr("“%s” is deleted. Links to it in notes stay as plain text.") % name, func() -> void:
		CompArt.clear(id, "", false)
		Compendium.own_delete(id), tr("Delete"))


func _ask_own_condition() -> void:
	UI.prompt(self, tr("Own condition"), tr("Name"), "", func(text: String) -> void:
		if text.strip_edges().is_empty():
			return
		var key := ConditionStore.add_custom(_world, text)
		if key.is_empty():
			return
		_selected_id = CompConditions.pseudo_id(key)
		_entry = {}
		_list_dirty = true
		_refresh_if_needed())


## Options of the term links of the shown entry.
func _term_opts(src: Dictionary) -> Dictionary:
	return {"self_id": _selected_id, "system": str(src.get("system", "")), "place": "compendium"}


## Monster: the stat block (layout D) with dice links, term links and recharge chips. Distances are converted already
## (Compendium.get_entry).
func _build_stat_block(src: Dictionary) -> void:
	UI.clear(_stat_head)
	_stat_head.visible = str(_entry.get("type", "")) == "monster"
	if not _stat_head.visible:
		return
	var sbo := TermLinker.statblock_opts(_term_opts(src))
	sbo["show_name"] = false
	var sb := StatBlockD.create(_entry, src, sbo)
	sb.name = "StatBlock"
	sb.link_clicked.connect(_on_meta_clicked)
	TermLinker.attach_all(sb.text_labels(), self)
	_stat_head.add_child(sb)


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


## Markdown of the entry as shown; it ends with the source's licence and attribution.
func _copy_markdown(id: String) -> void:
	var e := Compendium.get_entry(id)
	if e.is_empty():
		return
	DisplayServer.clipboard_set(Render.markdown(e, Compendium.get_source(str(e.get("source", ""))), true))
	App.toast(tr("Copied “%s” as Markdown.") % e["name"], "success")


## "Copy as own enemy" (formerly "Add to library as enemy"): the monster as an own enemy (a library creature with its
## pictures and environments; an earlier copy is reused), shown here at once.
func _add_to_library(id: String) -> void:
	var row := Compendium.get_row(id)
	if row.is_empty():
		return
	var res := CompEnemies.copy_monster(id)
	var item: Dictionary = res.get("item", {})
	if item.is_empty():
		App.toast(tr("“%s” could not be added to the library.") % str(row["name"]), "error")
		return
	_lib_items[id] = str(item["id"])
	if bool(res.get("created", false)):
		App.toast(tr("“%s” is now a custom enemy you can edit.") % str(item["name"]), "success")
	_select_id(CompEnemies.PREFIX + str(item["id"]))

# ================================================================ own enemies (bestiary merge, December 2026)

## An own enemy (row "lib:<item id>"): its stat block (or the stat block editor), pictures, environments and groups, and
## the bestiary's actions.
func _show_enemy(ref: String) -> void:
	var rec := EnemyDB.record(ref)
	_entry = {"id": ref, "type": "monster", "name": str(rec.get("name", "")), "own_enemy": true} if not rec.is_empty() else {}
	_entry_sig = _entry_signature(ref)
	_detail.visible = not rec.is_empty()
	_detail_empty.visible = rec.is_empty()
	UI.clear(_stat_head)
	if rec.is_empty():
		_editing_ref = ""
		_stat_head.visible = false
		_art_bar.show_entry("")
		_show_on_tokens("")
		return
	var editing := _editing_ref == ref
	_fav_btn.visible = true
	_art_bar.show_entry(ref, _world)
	_title.text = str(rec["name"])
	_title.tooltip_text = _title.text
	var sub := PackedStringArray([Compendium.type_label("monster"), tr("Custom enemy")])
	if str(rec["source_name"]) != I18n.t("My enemies"):
		sub.append(str(rec["source_name"]))      # an enemy of another library collection
	_subtitle.text = " · ".join(sub)
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_update_fav_button()
	UI.clear(_actions)
	if editing:
		_actions.add_child(UI.primary(tr("Done"), "check", _finish_edit))
		_actions.add_child(UI.muted(tr("Changes are saved automatically.")))
	else:
		_actions.add_child(UI.primary(tr("Edit"), "pencil", func() -> void: _edit_enemy(ref)))
		_actions.add_child(UI.button(tr("Duplicate"), "copy", func() -> void: _duplicate_enemy(ref)))
		_actions.add_child(UI.button(tr("Add to scene …"), "plus", func() -> void: add_to_scene(ref)))
		_actions.add_child(CompEnemyUi.groups_menu(self, ref, _groups_changed))
		_actions.add_child(CompEnemyUi.loot_menu(self, ref))
		_add_tv_button(ref)
		_actions.add_child(UI.button(tr("Delete"), "trash-2", func() -> void: delete_enemy(ref), "Danger"))
	_used_box.visible = false
	_text.visible = false
	_text.text = ""
	_src_line.visible = false
	_attribution.visible = false
	_stat_head.visible = true
	if editing:
		_form = EnemyForm.new()
		_form.name = "EnemyForm"
		_form.load_doc(EnemyDB.creature_doc(ref))
		_form.changed_doc.connect(func() -> void: _save_timer.start())
		_form_ref = ref
		_stat_head.add_child(_form)
	else:
		_fill_enemy_box(ref)
		var sb := CompEnemyUi.stat_block(ref, _term_opts({}))
		if sb != null:
			sb.link_clicked.connect(_on_meta_clicked)
			TermLinker.attach_all(sb.text_labels(), self)
			_stat_head.add_child(sb)
	_detail_scroll.scroll_vertical = 0
	_show_on_tokens("")


## Environments and groups of a monster or own enemy above its stat block; a compendium monster's environments are chosen
## here (an own enemy's in its stat block editor).
func _fill_enemy_box(id: String) -> void:
	var ref := CompEnemies.ref_of(id)
	var rec := EnemyDB.record(ref)
	if rec.is_empty():
		return
	_fill_enemy_chips(ref)
	if not CompEnemies.is_ref(id):
		_enemy_box.add_child(CompEnemyUi.env_editor(ref, rec, func() -> void: _enemy_extras_changed(ref)))
	_enemy_box.visible = true


func _fill_enemy_chips(ref: String) -> void:
	UI.clear(_enemy_chips)
	var ch := CompEnemyUi.chips(ref, EnemyDB.record(ref))
	if ch != null:
		_enemy_chips.add_child(ch)
	_enemy_chips.visible = ch != null


## A compendium monster's environments changed: its chips, and the list when it is filtered by environment.
func _enemy_extras_changed(ref: String) -> void:
	if CompEnemies.ref_of(_selected_id) == ref:
		_fill_enemy_chips(ref)
	if _type == "monster" and not str(_f("env")).is_empty():
		_refresh_list()


## Enemy groups changed (a group made, renamed, deleted, an enemy put in or taken out).
func _groups_changed() -> void:
	if _type == "monster":
		_rebuild_filters()
	if _editing_ref.is_empty() and not _selected_id.is_empty():
		_entry = {}
		_show_entry(_selected_id)
	if _type == "monster" and not str(_f("group")).is_empty():
		_refresh_list()


## A library creature changed, came or went: the list (and the type pills when the number of own enemies changed).
func _on_library_changed() -> void:
	CompEnemies.invalidate()
	_library_dirty = true
	_refresh_if_needed.call_deferred()


## "+ Own entry" of the Monster area / {new_enemy: true}: a new own enemy, shown with its stat block editor open.
## Returns its library item ({} when the library refused).
func new_enemy() -> Dictionary:
	_flush_form()
	var it := EnemyDB.create_custom(I18n.t("New enemy"))
	if not it.is_empty():
		_after_create(str(it["id"]))
	return it


func _after_create(item_id: String) -> void:
	CompEnemies.invalidate()
	_editing_ref = CompEnemies.PREFIX + item_id
	_select_id(_editing_ref)


## Opens the stat block editor of an own enemy.
func _edit_enemy(ref: String) -> void:
	if EnemyDB.ref_src(ref) != "mine" or EnemyDB.record(ref).is_empty():
		return
	_flush_form()
	_editing_ref = ref
	if _selected_id == ref:
		_entry = {}
		_show_entry(ref)
	else:
		_select_id(ref)


## "Done": the editor closes, the stat block shows the changes.
func _finish_edit() -> void:
	_flush_form()
	_editing_ref = ""
	_entry = {}
	_show_entry(_selected_id)


## "Duplicate": a copy of the own enemy, shown with its stat block editor open.
func _duplicate_enemy(ref: String) -> void:
	_flush_form()
	var it := EnemyDB.duplicate_custom(ref)
	if it.is_empty():
		App.toast(tr("The stat block is not in the local compendium cache. Sync the source in the compendium."), "error")
		return
	App.toast(tr("“%s” is now a custom enemy you can edit.") % str(it["name"]), "success")
	_after_create(str(it["id"]))


## "Delete" of an own enemy (asks first; ask = false: at once). Scenes that use it keep their encounter entries.
func delete_enemy(ref: String, ask: bool = true) -> void:
	var r := EnemyDB.record(ref)
	if r.is_empty() or str(r["src"]) != "mine":
		return
	var go := func() -> void:
		_save_timer.stop()
		if _form_ref == ref:
			_form = null                      # nothing of it is saved any more
			_form_ref = ""
		if _editing_ref == ref:
			_editing_ref = ""
		EnemyDB.delete_custom(str(r["id"]))
		Compendium.set_favorite(ref, false)
		CompEnemies.invalidate()
		if _selected_id == ref:
			_entry = {}
			_show_entry("")
		_struct_dirty = true
		_list_dirty = true
		_refresh_if_needed()
		App.toast(tr("Enemy deleted"), "info")
	if not ask:
		go.call()
		return
	UI.confirm(self, tr("Delete enemy"), tr("Delete “%s”? Scenes that use it keep their encounter entries.") % str(r["name"]), go, tr("Delete"))


## "Add to scene …" of a monster ("cmp:<id>") or an own enemy ("lib:<id>").
func add_to_scene(ref: String) -> void:
	CompEnemyUi.add_to_scene(self, ref)


## Drag data of a list row: a monster or an own enemy drags as {type: "dmc_enemy", ref, …} (EnemyDB.drag_data) onto a
## scene's encounter, Play's map or the scene editor; other entries as {type: "dmc_cmp", id, cmp_type} (WikiDrop): a spell
## onto the map, a condition or a thing onto a figure, anything into a text. null = none.
func drag_data_for(id: String) -> Variant:
	var ref := ""
	if CompEnemies.is_ref(id):
		ref = id
	elif str(Compendium.get_row(id).get("type", "")) == "monster":
		ref = CompEnemies.ref_of(id)
	var rec := EnemyDB.record(ref) if not ref.is_empty() else {}
	if not rec.is_empty():
		return EnemyDB.drag_data(rec)
	if CompConditions.is_pseudo(id):
		var key := id.trim_prefix(CompConditions.PREFIX)
		return {"type": "dmc_cmp", "id": id, "name": Conditions.label(key), "cmp_type": "condition", "cond_key": key}
	var row := Compendium.get_row(id)
	return WikiDrop.compendium_data(row) if not row.is_empty() else null


const DRAG_ICONS := {"monster": "skull", "spell": "wand-sparkles", "condition": "heart-pulse", "item": "package", "magic_item": "sparkles"}


func _get_drag(at: Vector2) -> Variant:
	var it := _tree.get_item_at_position(at)
	if it == null:
		return null
	var data: Variant = drag_data_for(str(it.get_metadata(0)))
	if data != null:
		DragCard.put(_tree, str((data as Dictionary)["name"]), DRAG_ICONS.get(str((data as Dictionary).get("cmp_type", "monster")), "book-open"))
	return data


## Saves the stat block editor now (to the enemy it edits).
func _flush_form() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if _form == null or not is_instance_valid(_form) or _form_ref.is_empty():
		return
	var id := EnemyDB.ref_id(_form_ref)
	if not Library.has_item(id):
		return
	var doc := _form.get_doc()
	var disk := Library.load_doc(id)
	# the pictures belong to the picture row next to the editor (it saves them at once): the form's copy may be old
	for k: String in ["portrait_asset", "token_asset", "token_crop"]:
		if disk.has(k):
			doc[k] = disk[k]
		else:
			doc.erase(k)
	if JSON.stringify(disk) == JSON.stringify(doc):
		return
	EnemyDB.save_custom(id, doc)


## The stat block editor shown ("" = none): the own enemy it edits (tests, drivers).
func editing_ref() -> String:
	return _form_ref if _form != null and is_instance_valid(_form) else ""


## Saves a pending stat block edit now (tests, drivers).
func flush() -> void:
	_flush_form()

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
			if bool(s["enabled"]) and not bool(s.get("packaged", false)):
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

	_sources_box.add_child(UI.hbox([UI.h2(tr("Add a source")), UI.spacer(),
		UI.button(tr("Install from file …"), "file-text", _pick_package_file, "", tr("Install a compendium package (JSON file in the package format)")),
		UI.button(tr("Custom source …"), "plus", func() -> void: _custom_dialog({}))]))
	_build_packages()
	_sources_box.add_child(_wrap_label(tr("Presets only describe where the content lives. Nothing is downloaded until you click, and then directly from that source; it is stored in your workspace only.")))
	for p in Compendium.presets():
		_sources_box.add_child(_preset_card(p))


func _source_card(s: Dictionary) -> Control:
	var id := str(s["id"])
	var syncing := bool(s["syncing"])
	# title + badges wrap, so a long source name never forces the page wider than the window
	var packaged := bool(s.get("packaged", false))
	var title_flow := UI.flow([_plain(UI.h3(str(s["name"]))), _badge(Compendium.system_label(str(s["system"])), AppTheme.ACCENT), _badge(str(s["license"]) if not str(s["license"]).is_empty() else tr("License unknown"), _license_color(s)),
		_language_badge(s)], 8)
	if packaged:
		var pb := _badge(tr("Official package") if str(s.get("provider", "")) == "official" else tr("Package"), AppTheme.INFO)
		pb.tooltip_text = tr("Installed from a compendium package: the entries come ready-made, nothing is downloaded from the source.")
		title_flow.add_child(pb)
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
	elif bool(s["installed"]) and packaged:
		status = (tr("%d entry · version %s · installed %s") if int(s["count"]) == 1 else tr("%d entries · version %s · installed %s")) \
			% [int(s["count"]), str(s.get("package_version", "?")), _date_text(int(s["fetched_at"]))]
	elif packaged:
		status = tr("The entries of this package are missing. Install the package again.")
		color = AppTheme.WARNING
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
	if packaged:
		var offer := _pkg_offer(id)
		if str(s.get("provider", "")) == "official" and not offer.is_empty() and OfficialPacks.is_newer(str(offer.get("version", "")), str(s.get("package_version", ""))):
			var up := UI.primary(tr("Update to %s") % str(offer["version"]), "download", func() -> void: _install_offer(offer))
			up.disabled = _pkg_busy
			row.add_child(up)
		elif str(s.get("provider", "")) == "official" and not offer.is_empty() and not bool(s["installed"]):
			row.add_child(UI.primary(tr("Install again"), "download", func() -> void: _install_offer(offer)))
	elif syncing:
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
	if packaged:
		var attribution := str(s.get("attribution", "")).strip_edges()
		if not attribution.is_empty():
			v.add_child(_attribution_box(attribution))
	row.add_child(UI.spacer())
	row.add_child(UI.button(tr("Remove"), "trash-2", func() -> void:
		var msg := tr("“%s” and all of its loaded entries will be deleted from the workspace. Enemies already added to the library are kept.") % s["name"]
		var back := PackedStringArray()
		for sid: String in Compendium.switched_off_by(id):
			back.append(str(Compendium.get_source(sid).get("name", sid)))
		if not back.is_empty():
			msg += "\n\n" + tr("Switched on again: %s.") % ", ".join(back)
		UI.confirm(self, tr("Remove source?"), msg, func() -> void: Compendium.remove_source(id), tr("Remove")), "Flat"))
	v.add_child(row)
	return UI.panel(v, "Card")


# ---------------------------------------------------------------- compendium packages

## Offers of the app's repository (packages of type "compendium_source"): a card each with Install / "Update to" /
## Installed. Asked once per view life; offline the section says so and offers "Try again".
func _build_packages() -> void:
	if _pkg_state.is_empty():
		_ask_pkg_offers()
	for o in _pkg_offers:
		_sources_box.add_child(_package_card(o))
	var msg := ""
	match _pkg_state:
		"loading":
			msg = tr("Looking for compendium packages …")
		"offline":
			msg = tr("The list of compendium packages could not be loaded. Check the internet connection; you can still install a package file.")
	if not msg.is_empty():
		var row := UI.hbox([_wrap_label(msg, "Small")], 8)
		if _pkg_state == "offline":
			row.add_child(UI.button(tr("Try again"), "refresh-cw", func() -> void:
				_pkg_state = ""
				_sources_dirty = true
				_refresh_if_needed(), "Flat"))
		_sources_box.add_child(row)


## Ask the repository for its compendium packages (await); rebuilds the tab when the answer is there.
func _ask_pkg_offers() -> void:
	_pkg_state = "loading"
	var offers: Array[Dictionary] = await Compendium.official_packages()
	_pkg_offers = offers
	_pkg_state = "ok" if OfficialPacks.is_loaded() else "offline"
	if is_inside_tree():
		_sources_dirty = true
		_refresh_if_needed()


## The repository's offer of a package id ({} if none / not asked).
func _pkg_offer(id: String) -> Dictionary:
	for o in _pkg_offers:
		if str(o.get("id", "")) == id:
			return o
	return {}


## Card of an offered package: title, description in the interface language, size, version, licence, contents per type,
## the full attribution (links clickable, text selectable) – Install, "Update to <version>" or Installed.
func _package_card(o: Dictionary) -> Control:
	Compendium.mark_package_offer(o)
	var title_flow := UI.flow([_plain(UI.h3(str(o.get("title", o["id"]))))], 8)
	title_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_flow.add_child(_badge(tr("Official package"), AppTheme.INFO))
	if not str(o.get("system", "")).is_empty():
		title_flow.add_child(_badge(Compendium.system_label(str(o["system"])), AppTheme.ACCENT))
	if not str(o.get("license", "")).is_empty():
		title_flow.add_child(_plain(_badge(str(o["license"]), _license_color(o))))
	title_flow.add_child(_language_badge({"language": str(o.get("lang", o.get("language", "en")))}))
	var head := UI.hbox([title_flow], 8)
	var btn: Control
	var installed := str(o.get("installed", ""))
	if bool(o.get("own", false)):
		btn = UI.button(tr("Install"), "download", func() -> void:
			UI.confirm(self, tr("Replace source?"), tr("A source with the id “%s” is installed already. Replace it with this package?") % str(o["id"]),
				func() -> void: _install_offer(o), tr("Replace")))
	elif installed.is_empty():
		btn = UI.primary(tr("Install"), "download", func() -> void: _install_offer(o))
	elif bool(o.get("update", false)):
		btn = UI.primary(tr("Update to %s") % str(o.get("version", "")), "download", func() -> void: _install_offer(o))
	else:
		var b := UI.button(tr("Installed"), "check", Callable(), "Flat")
		b.disabled = true
		b.mouse_default_cursor_shape = Control.CURSOR_ARROW
		btn = b
	if btn is Button and _pkg_busy:
		(btn as Button).disabled = true
	btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(btn)
	var v := UI.vbox([head], 6)
	var desc := Compendium.source_description(o)
	if not desc.is_empty():
		v.add_child(_plain(_wrap_label(desc)))
	var facts := PackedStringArray()
	if int(o.get("size", 0)) > 0:
		facts.append(tr("Size: %s") % String.humanize_size(int(o["size"])))
	if not str(o.get("version", "")).is_empty():
		facts.append(tr("Version %s") % str(o["version"]))
	var ct := _counts_text(o.get("counts", {}) if o.get("counts") is Dictionary else {})
	if not ct.is_empty():
		facts.append(ct)
	if not facts.is_empty():
		v.add_child(_plain(_wrap_label(" · ".join(facts), "Small")))
	var attribution := str(o.get("attribution", "")).strip_edges()
	if not attribution.is_empty():
		v.add_child(_attribution_box(attribution))
	if bool(o.get("own", false)):
		var mine := _wrap_label(tr("A source with the id “%s” is installed already. Installing this package replaces it.") % str(o["id"]), "Small")
		mine.add_theme_color_override("font_color", AppTheme.WARNING)
		v.add_child(mine)
	return UI.panel(v, "Card")


## "Attribution" caption + the whole attribution, readable and selectable, its web addresses clickable (licence requirement).
func _attribution_box(attribution: String) -> Control:
	var at := _rich()
	at.fit_content = true
	at.scroll_active = false
	at.selection_enabled = true
	at.context_menu_enabled = true
	at.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	at.add_theme_font_size_override("normal_font_size", UI.s(12))
	at.text = "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), Render.linked_bb(attribution)]
	return UI.vbox([UI.label(tr("Attribution"), "Small"), at], 2)


## Install or update a package of the repository (download checked against the index's sha256).
## First run: install the official German SRD 5.2.1 package (the offer from the app's repository); offline: show the sources.
func _install_german_first() -> void:
	var offers: Array[Dictionary] = await Compendium.official_packages()
	for o: Dictionary in offers:
		if str(o.get("system", "")) == "dnd5e-2024" and str(o.get("lang", o.get("language", ""))).begins_with("de"):
			_install_offer(o)
			return
	App.toast(tr("The list of compendium packages could not be loaded. Check the internet connection or install a package file under Sources."), "warning")
	_toggle_sources()


func _install_offer(offer: Dictionary) -> void:
	if _pkg_busy:
		return
	_pkg_busy = true
	_sources_dirty = true
	_refresh_if_needed()
	App.toast(tr("Downloading “%s” …") % str(offer.get("title", offer.get("id", ""))), "info")
	var r: Dictionary = await Compendium.install_official_package(offer)
	_pkg_busy = false
	_after_package_install(r, self)


## "Install from file …": pick a package file and install it.
func _pick_package_file() -> void:
	UI.pick_file(self, _install_picked, "open", ["*.json;" + tr("JSON files")], tr("Choose a compendium package"))


## A picked package file: ask before it replaces an installed source of the same id, then install it.
func _install_picked(path: String) -> void:
	if _pkg_busy:
		return
	_pkg_busy = true
	var data: Variant = await Store.run_async(Compendium.read_package_file.bind(path), "Compendium package")   # up to 128 MB
	_pkg_busy = false
	var m: Variant = (data as Dictionary).get("manifest") if data is Dictionary else null
	var id := str((m as Dictionary).get("id", "")) if m is Dictionary else ""
	if not id.is_empty() and Compendium.is_packaged(id):
		UI.confirm(self, tr("Replace source?"), tr("A source with the id “%s” is installed already. Replace it with this package?") % id,
			func() -> void: _install_file(path, data), tr("Replace"))
		return
	_install_file(path, data)      # a source of that id that is no package: install_package says so


func _install_file(path: String, data: Variant = null) -> void:
	if _pkg_busy:
		return
	_pkg_busy = true
	var r: Dictionary = await Compendium.install_package(path, "file", data)
	_pkg_busy = false
	if not bool(r["ok"]):
		UI.alert(self, tr("Choose a compendium package"), tr("“%s” could not be installed: %s") % [path.get_file(), str(r["error"])])
		_sources_dirty = true
		_refresh_if_needed()
		return
	_after_package_install(r, self)


## Toast after an install; English sources switched off on the way get their own notice (how to switch them on again).
func _after_package_install(r: Dictionary, _host: Node) -> void:
	_sources_dirty = true
	_refresh_if_needed()
	if not bool(r.get("ok", false)):
		App.toast(str(r.get("error", "")), "error")
		return
	App.toast((tr("“%s” updated.") if bool(r.get("replaced", false)) else tr("“%s” installed.")) % str(r.get("name", r.get("id", ""))), "success")
	var twins: Array = r.get("twins", [])
	if not twins.is_empty():
		_ask_active(str(r.get("id", "")), str(r.get("name", "")), twins)


## Both the new package and a source of the same rules in another language are on: the user picks which stay active.
func _ask_active(id: String, name: String, twins: Array) -> void:
	var other := ", ".join(PackedStringArray(twins.map(func(t: Dictionary) -> String: return str(t["name"]))))
	var text := UI.paragraph(tr("“%s” and “%s” contain the same rules. If both are active, every entry appears twice (in both languages).\n\nWhich compendium should be active? You can change it at any time with the switch of each source under Sources → Installed sources.") % [name, other])
	text.custom_minimum_size.x = UI.s(460)
	var d := UI.dialog(self, tr("Which compendium should be active?"), text, func() -> void: Compendium.choose_active(id, "package"), tr("Only “%s”") % name, 520)
	d.add_button(tr("Only “%s”") % other, false, "other")
	d.add_button(tr("Both##compendium"), false, "both")
	d.custom_action.connect(func(action: StringName) -> void:
		Compendium.choose_active(id, str(action))
		d.queue_free())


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
