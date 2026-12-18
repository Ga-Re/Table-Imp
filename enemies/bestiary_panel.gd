class_name BestiaryPanel
extends Control
## The GM's bestiary as an embeddable panel (enemiestab, wave 9: the "Enemies" tab of the people view —
## before wave 9 this was the sidebar view "enemies"). Custom enemies from the library +
## compendium monsters (EnemyDB) with search / filters / sorting, a stat block detail pane with token /
## portrait / environments / groups, a stat block editor for custom enemies, duplicate / delete,
## "Add to scene …" and drag & drop ({type: "dmc_enemy"}) onto a scene's encounter.
##
##   var b := BestiaryPanel.new()
##   b.campaign_source = func() -> String: return "<campaign id>"   # preselects "Add to scene …"
##   host.add_child(b)
##   b.open({"entry_id": id})   # | {item_id} | {ref} | {creature_id} | {compendium_id} | {group_id}
##
## The compendium is read (EnemyDB.records()) when the panel enters the tree for the first time: hosts create
## it lazily (people view: when the Enemies tab is opened for the first time).

## Settings key (unchanged from the former view: sort, filters and split survive the move).
const SETTING := "enemies_view"
const SORTS := [["Name", "name"], ["CR ascending", "cr"], ["CR descending", "cr_desc"], ["Type##sort", "type"], ["Source", "source"]]

## Returns the campaign id the host is showing ("" = none); preselects the campaign of "Add to scene …".
var campaign_source: Callable = Callable()

var _search: LineEdit
var _sort_opt: OptionButton
var _filter_btn: Button
var _filters: Collapsible
var _f_source: OptionButton
var _f_type: OptionButton
var _f_size: OptionButton
var _f_env: OptionButton
var _f_crmin: OptionButton
var _f_crmax: OptionButton
var _f_group: OptionButton
var _count: Label
var _tree: Tree
var _tree_items: Dictionary = {}       # ref -> TreeItem
var _all: Array[Dictionary] = []
var _shown: Array[Dictionary] = []
var _selected_ref := ""
var _refresh_timer: Timer
var _search_timer: Timer
var _save_timer: Timer
var _detail: VBoxContainer
var _detail_scroll: ScrollContainer
var _list_empty: Control
var _list_box: Control
var _split: HSplitContainer
var _form: EnemyForm
var _editing_ref := ""
var _art: TextureRect
var _dirty := false
var _detail_stale := false           # the shown stat block was built with other settings (term links)
var _building := false
var _pending: Dictionary = {}          # open() args that arrived before _ready


func _ready() -> void:
	_build()
	Library.changed.connect(_schedule_refresh)
	Library.item_changed.connect(_on_item_changed)
	Compendium.changed.connect(_schedule_refresh)
	App.setting_changed.connect(func(key: String) -> void:
		if key == TermLinker.SETTING:          # term links on / off: the stat block is built again
			_detail_stale = true
			if is_visible_in_tree():
				_detail_stale = false
				_flush_form()
				_show_detail())
	App.workspace_changed.connect(func() -> void:
		EnemyDB.reset_cache()
		_schedule_refresh())
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree() and _dirty:
			_refresh_list()
		if is_visible_in_tree() and _detail_stale:
			_detail_stale = false
			_flush_form()
			_show_detail())
	_refresh_list()
	if not _pending.is_empty():
		var p := _pending
		_pending = {}
		open(p)


func _exit_tree() -> void:
	_flush_form()

# ================================================================ layout

func _build() -> void:
	_building = true
	var st := _settings()
	# ---- list
	_search = UI.search_box(I18n.t("Search enemies …"), func(_t: String) -> void: _search_timer.start())
	_sort_opt = UI.option(SORTS.map(func(s: Array) -> Array: return [I18n.t(str(s[0])), s[1]]), str(st.get("sort", "name")), func(_v: Variant) -> void:
		_save_settings()
		_apply_filter())
	_sort_opt.fit_to_longest_item = false
	_sort_opt.custom_minimum_size.x = UI.s(120)
	_sort_opt.tooltip_text = I18n.t("Sort")
	_filter_btn = UI.icon_button("sliders-horizontal", I18n.t("Filters"), func() -> void:
		_filters.expanded = not _filters.is_expanded()
		_filter_btn.modulate = AppTheme.ACCENT if _filters.is_expanded() else Color.WHITE
		_save_settings())
	var src_items := [[I18n.t("All sources"), "all"], [I18n.t("My enemies"), "mine"], [I18n.t("Compendium"), "compendium"]]
	_f_source = _filter_opt(src_items, str(st.get("source", "all")))
	var type_items: Array = [[I18n.t("Any type"), ""]]
	for t: Array in EnemyDB.TYPES:
		type_items.append([I18n.t(str(t[1])), t[0]])
	_f_type = _filter_opt(type_items, str(st.get("type", "")))
	var size_items: Array = [[I18n.t("Any size"), ""]]
	for s: Array in EnemyDB.SIZES:
		size_items.append([I18n.t(str(s[1])), s[0]])
	_f_size = _filter_opt(size_items, str(st.get("size", "")))
	var env_items: Array = [[I18n.t("Any environment"), ""]]
	for e: Array in EnemyDB.ENVIRONMENTS:
		env_items.append([I18n.t(str(e[1])), e[0]])
	_f_env = _filter_opt(env_items, str(st.get("env", "")))
	var cr_min: Array = [[I18n.t("CR from"), ""]]
	var cr_max: Array = [[I18n.t("CR to"), ""]]
	for c: String in EnemyDB.CR_STEPS:
		cr_min.append([I18n.t("from %s") % c, c])
		cr_max.append([I18n.t("to %s") % c, c])
	_f_crmin = _filter_opt(cr_min, str(st.get("cr_min", "")))
	_f_crmax = _filter_opt(cr_max, str(st.get("cr_max", "")))
	_f_group = OptionButton.new()
	_f_group.focus_mode = Control.FOCUS_NONE
	_f_group.fit_to_longest_item = false
	_f_group.clip_text = true
	_f_group.custom_minimum_size.x = UI.s(120)
	_f_group.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_f_group.item_selected.connect(func(_i: int) -> void:
		_save_settings()
		_apply_filter())
	_fill_group_filter(str(st.get("group", "")))
	var reset := UI.button(I18n.t("Reset"), "x", _reset_filters, "Flat")
	var fl := UI.flow([_f_source, _f_type, _f_size, _f_env, _f_crmin, _f_crmax, _f_group, reset], 6)
	_filters = UI.collapsible(UI.margin(fl, 0, 0, 2), bool(st.get("filters_open", false)))
	_filter_btn.modulate = AppTheme.ACCENT if _filters.is_expanded() else Color.WHITE
	_count = UI.label("", "Small")
	_tree = Tree.new()
	LibHover.attach(_tree, func(at: Vector2) -> Variant:
		var ti := _tree.get_item_at_position(at)
		return _art_of(ti.get_metadata(0)) if ti != null and ti.get_metadata(0) is Dictionary else "")
	_tree.columns = 3
	_tree.hide_root = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.column_titles_visible = true
	_tree.set_column_title(0, I18n.t("Name"))
	_tree.set_column_title(1, I18n.t("CR"))
	_tree.set_column_title(2, I18n.t("Type##creature"))
	_tree.set_column_expand(0, true)
	_tree.set_column_expand(1, false)
	_tree.set_column_expand(2, false)
	_tree.set_column_custom_minimum_width(1, UI.s(52))
	_tree.set_column_custom_minimum_width(2, UI.s(118))
	_tree.set_column_clip_content(0, true)
	_tree.set_column_clip_content(2, true)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.add_theme_constant_override("icon_max_width", UI.s(28))
	_tree.item_selected.connect(_on_tree_selected)
	_tree.column_title_clicked.connect(func(col: int, _b: int) -> void:
		var cur := str(UI.option_value(_sort_opt))
		var next := "name"
		match col:
			1: next = "cr_desc" if cur == "cr" else "cr"
			2: next = "type"
		UI.option_select(_sort_opt, next)
		_save_settings()
		_apply_filter())
	_tree.set_drag_forwarding(_get_drag, Callable(), Callable())
	_tree.item_mouse_selected.connect(func(_p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT:
			_context_menu())
	_list_empty = UI.empty_state("skull", I18n.t("No enemies yet"),
		I18n.t("Create your own enemies with a full stat block, or set up a compendium source to browse its monsters here."),
		I18n.t("New enemy"), new_enemy)
	var comp_btn := UI.button(I18n.t("Set up compendium"), "book-open", func() -> void: App.navigate("compendium", {"type": "monster"}), "Flat")
	comp_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	(_list_empty.get_child(0) as VBoxContainer).add_child(comp_btn)
	_list_box = UI.vbox([UI.expand(UI.panel(_tree, "Inset"))], 0)
	_list_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := UI.vbox([UI.hbox([_search, _filter_btn, _sort_opt], 6), _filters, _list_box, _list_empty, _count], 8)
	left.custom_minimum_size.x = UI.s(320)

	# ---- detail
	_detail = UI.vbox([], 12)
	_detail_scroll = UI.scroll(UI.margin(_detail, 0, 4, 0))
	var right := MarginContainer.new()         # a container: the split knows the detail's real minimum width
	right.custom_minimum_size.x = UI.s(420)
	for side in ["left", "top", "right", "bottom"]:
		right.add_theme_constant_override("margin_" + side, 0)
	right.add_child(_detail_scroll)
	_split = UI.hsplit(left, right, float(st.get("split", 400)))
	_split.dragged.connect(func(_o: int) -> void: _save_settings())
	add_child(UI.full_rect(_split))

	_refresh_timer = _timer(0.3)
	_search_timer = _timer(0.2)
	_save_timer = _timer(0.8)
	_refresh_timer.timeout.connect(_refresh_list)
	_search_timer.timeout.connect(_apply_filter)
	_save_timer.timeout.connect(_flush_form)
	_show_detail()
	_building = false


func _timer(sec: float) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = sec
	add_child(t)
	return t


func _filter_opt(items: Array, selected: String) -> OptionButton:
	var o := UI.option(items, selected, func(_v: Variant) -> void:
		_save_settings()
		_apply_filter())
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(120)
	return o


func _fill_group_filter(select_id: String) -> void:
	_f_group.clear()
	_f_group.add_item(I18n.t("Any group"))
	_f_group.set_item_metadata(0, "")
	for g in EnemyDB.groups():
		_f_group.add_item(str(g["name"]))
		_f_group.set_item_metadata(_f_group.item_count - 1, str(g["id"]))
		if str(g["id"]) == select_id:
			_f_group.select(_f_group.item_count - 1)


func _group_filter() -> String:
	return str(_f_group.get_item_metadata(_f_group.selected)) if _f_group.selected >= 0 else ""


func _settings() -> Dictionary:
	var s: Variant = App.get_setting(SETTING, {})
	return s if s is Dictionary else {}


func _save_settings() -> void:
	if _building or _split == null:
		return
	App.set_setting(SETTING, {
		"sort": UI.option_value(_sort_opt), "filters_open": _filters.is_expanded(),
		"source": UI.option_value(_f_source), "type": UI.option_value(_f_type), "size": UI.option_value(_f_size),
		"env": UI.option_value(_f_env), "cr_min": UI.option_value(_f_crmin), "cr_max": UI.option_value(_f_crmax),
		"group": _group_filter(), "split": _split.split_offset / UI.scale,
	})


func _campaign() -> String:
	return str(campaign_source.call()) if campaign_source.is_valid() else ""

# ================================================================ public API

## Navigation into the bestiary. args: {ref} | {item_id} | {creature_id} (custom enemy = library creature) |
## {entry_id} | {compendium_id} (compendium monster) | {group_id} (filter by an enemy group) | {search}.
func open(args: Dictionary) -> void:
	if not is_node_ready():
		_pending = args.duplicate()
		return
	var ref := ref_from_args(args)
	if not ref.is_empty():
		show_ref(ref)
		return
	var gid := str(args.get("group_id", ""))
	if not gid.is_empty() and not EnemyDB.get_group(gid).is_empty():
		_building = true
		for o: OptionButton in [_f_type, _f_size, _f_env, _f_crmin, _f_crmax]:
			o.select(0)
		UI.option_select(_f_source, "all")
		_search.text = ""
		_fill_group_filter(gid)
		_building = false
		_save_settings()
		_apply_filter()
	if args.has("search"):
		_search.text = str(args["search"])
		_apply_filter()


## Enemy ref ("lib:<id>" | "cmp:<id>") named by navigation args, "" if none.
static func ref_from_args(args: Dictionary) -> String:
	var ref := str(args.get("ref", ""))
	if ref.begins_with("lib:") or ref.begins_with("cmp:"):
		return ref
	for k: String in ["item_id", "creature_id"]:
		if not str(args.get(k, "")).is_empty():
			return "lib:" + str(args[k])
	for k: String in ["entry_id", "compendium_id"]:
		if not str(args.get(k, "")).is_empty():
			return "cmp:" + str(args[k])
	return ""


## Select an enemy (clears filters that would hide it).
func show_ref(ref: String) -> void:
	if not is_node_ready():
		_pending = {"ref": ref}
		return
	if _all.is_empty() or not _tree_items.has(ref):
		_refresh_list()
	if not _tree_items.has(ref):
		_reset_filters()
	_select_ref(ref)


## The selected enemy's ref ("" = none).
func selected_ref() -> String:
	return _selected_ref


## Refs of the rows currently listed (after search / filters), in list order.
func shown_refs() -> Array[String]:
	var out: Array[String] = []
	for r in _shown:
		out.append(str(r["ref"]))
	return out


## Set the search text and filter right away (tests, drivers).
func set_search(text: String) -> void:
	_search.text = text
	_apply_filter()


## Save a pending stat block edit now.
func flush() -> void:
	_flush_form()


## Re-read enemies if something changed while hidden.
func refresh_if_dirty() -> void:
	if _dirty and is_visible_in_tree():
		_refresh_list()

# ================================================================ list

func _schedule_refresh() -> void:
	if not is_visible_in_tree():
		_dirty = true
		return
	_refresh_timer.start()


func _refresh_list() -> void:
	_dirty = false
	_all = EnemyDB.records()
	_fill_group_filter(_group_filter())
	_apply_filter()


func _reset_filters() -> void:
	_building = true
	for o: OptionButton in [_f_type, _f_size, _f_env, _f_crmin, _f_crmax, _f_group]:
		o.select(0)
	UI.option_select(_f_source, "all")
	_search.text = ""
	_building = false
	_save_settings()
	_apply_filter()


func _current_filter() -> Dictionary:
	var f := {"text": _search.text, "source": UI.option_value(_f_source)}
	if not str(UI.option_value(_f_type)).is_empty():
		f["types"] = [UI.option_value(_f_type)]
	if not str(UI.option_value(_f_size)).is_empty():
		f["sizes"] = [UI.option_value(_f_size)]
	if not str(UI.option_value(_f_env)).is_empty():
		f["envs"] = [UI.option_value(_f_env)]
	if not str(UI.option_value(_f_crmin)).is_empty():
		f["cr_min"] = EnemyDB.cr_value(UI.option_value(_f_crmin))
	if not str(UI.option_value(_f_crmax)).is_empty():
		f["cr_max"] = EnemyDB.cr_value(UI.option_value(_f_crmax))
	if not _group_filter().is_empty():
		f["group_id"] = _group_filter()
	return f


func _active_filter_count() -> int:
	var n := 0
	for o: OptionButton in [_f_type, _f_size, _f_env, _f_crmin, _f_crmax, _f_group]:
		if o.selected > 0:
			n += 1
	if str(UI.option_value(_f_source)) != "all":
		n += 1
	return n


## The larger picture of a record for the tooltip: portrait, else token.
static func _art_of(rec: Dictionary) -> String:
	var id := str(rec.get("portrait_asset", ""))
	return id if not id.is_empty() else str(rec.get("token_asset", ""))


func _apply_filter() -> void:
	_search_timer.stop()
	_shown = EnemyDB.filter(_all, _current_filter())
	EnemyDB.sort(_shown, str(UI.option_value(_sort_opt)))
	_tree.clear()
	_tree_items.clear()
	var root := _tree.create_item()
	var mine_icon := UI.icon("skull", 18, AppTheme.MUTED)
	var cmp_icon := UI.icon("book-open", 18, AppTheme.FAINT)
	var sel_item: TreeItem = null
	for r in _shown:
		var it := _tree.create_item(root)
		it.set_text(0, str(r["name"]))
		it.set_icon(0, mine_icon if r["src"] == "mine" else cmp_icon)
		it.set_icon_max_width(0, UI.s(28))
		it.set_text(1, str(r["cr"]))
		it.set_text_alignment(1, HORIZONTAL_ALIGNMENT_CENTER)
		it.set_text(2, EnemyDB.type_label(str(r["type"])) if not str(r["type"]).is_empty() else str(r["type_text"]))
		it.set_custom_color(1, AppTheme.MUTED)
		it.set_custom_color(2, AppTheme.MUTED)
		it.set_tooltip_text(0, "%s\n%s · %s" % [r["name"], r["summary"], r["source_name"]])
		it.set_metadata(0, r)
		_tree_items[r["ref"]] = it
		if r["ref"] == _selected_ref:
			sel_item = it
		var art := str(r["token_asset"]) if not str(r["token_asset"]).is_empty() else str(r["portrait_asset"])
		if not art.is_empty() and Library.has_item(art):
			var ref: String = r["ref"]
			Library.request_thumbnail(art, func(tex: Texture2D) -> void:
				var ti: TreeItem = _tree_items.get(ref)
				if tex != null and ti != null and is_instance_valid(ti):
					ti.set_icon(0, tex), 128)
	var total := _all.size()
	var nf := _active_filter_count()
	var t := I18n.t("%d enemies") % _shown.size() if _shown.size() == total else I18n.t("%d of %d enemies") % [_shown.size(), total]
	if nf > 0:
		t += "  ·  " + (I18n.t("%d filters active") % nf if nf > 1 else I18n.t("1 filter active"))
	_count.text = t
	_list_empty.visible = total == 0
	_list_box.visible = total > 0
	if sel_item != null:
		sel_item.select(0)
		_scroll_to_selected.call_deferred()
	elif not _selected_ref.is_empty() and EnemyDB.record(_selected_ref).is_empty():
		_selected_ref = ""
		_show_detail()


## Scrolls the list to the selected row once it has a size (never deferred with the TreeItem itself: another
## refresh in the same frame frees it).
func _scroll_to_selected() -> void:
	for _i in 4:
		if not is_instance_valid(_tree) or not _tree.is_inside_tree():
			return
		if _tree.size.y > 0.0 and _tree.is_visible_in_tree():
			break
		await get_tree().process_frame
	if not is_instance_valid(_tree) or not _tree.is_inside_tree():
		return
	var it := _tree.get_selected()
	if it != null:
		_tree.scroll_to_item(it, true)


func _select_ref(ref: String) -> void:
	_flush_form()
	_selected_ref = ref
	_editing_ref = ""
	var it: TreeItem = _tree_items.get(ref)
	if it != null:
		_tree.set_selected(it, 0)
		_scroll_to_selected.call_deferred()
	_show_detail()


func _on_tree_selected() -> void:
	var it := _tree.get_selected()
	if it == null:
		return
	var r: Dictionary = it.get_metadata(0)
	if r["ref"] == _selected_ref:
		return
	_flush_form()
	_selected_ref = r["ref"]
	_editing_ref = ""
	_show_detail()


func _on_item_changed(id: String) -> void:
	var ref := "lib:" + id
	if not _tree_items.has(ref):
		return
	var rec := EnemyDB.record(ref)
	var it: TreeItem = _tree_items[ref]
	if rec.is_empty() or not is_instance_valid(it):
		_schedule_refresh()
		return
	it.set_text(0, str(rec["name"]))
	it.set_text(1, str(rec["cr"]))
	it.set_text(2, EnemyDB.type_label(str(rec["type"])) if not str(rec["type"]).is_empty() else str(rec["type_text"]))
	it.set_metadata(0, rec)
	for i in _all.size():
		if _all[i]["ref"] == ref:
			_all[i] = rec
	if ref == _selected_ref and _editing_ref != ref:
		_show_detail()


func _get_drag(at: Vector2) -> Variant:
	var it := _tree.get_item_at_position(at)
	if it == null:
		return null
	var r: Dictionary = it.get_metadata(0)
	var prev := UI.panel(UI.hbox([UI.icon_rect("skull", 16, AppTheme.ACCENT), UI.label(str(r["name"]))], 6), "Toast")
	_tree.set_drag_preview(prev)
	return EnemyDB.drag_data(r)


func _context_menu() -> void:
	var r := EnemyDB.record(_selected_ref)
	if r.is_empty():
		return
	var items: Array = []
	if r["src"] == "mine":
		items.append([I18n.t("Edit"), "pencil", func() -> void: _edit(r["ref"])])
	items.append([I18n.t("Duplicate as custom enemy") if r["src"] == "compendium" else I18n.t("Duplicate"), "copy", func() -> void: _duplicate(r["ref"])])
	items.append([I18n.t("Add to scene …"), "plus", func() -> void: add_to_scene(r["ref"])])
	if r["src"] == "mine" and str(r["ref"]).begins_with("lib:"):   # wiki stage 6
		items.append([I18n.t("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["monsters", str(r["ref"]).trim_prefix("lib:")]])])
	if r["src"] == "mine":
		items.append(null)
		items.append([I18n.t("Delete"), "trash-2", func() -> void: _delete(r["ref"])])
	UI.context_menu(self, items)

# ================================================================ detail

func _show_detail() -> void:
	UI.clear(_detail)
	_form = null
	_art = null
	var rec := EnemyDB.record(_selected_ref) if not _selected_ref.is_empty() else {}
	if rec.is_empty():
		var e := UI.empty_state("skull", I18n.t("No enemy selected"), I18n.t("Select an enemy on the left. Drag it onto a scene's encounter to add it."))
		e.custom_minimum_size.y = UI.s(420)
		_detail.add_child(e)
		return
	var ref: String = rec["ref"]
	var mine: bool = rec["src"] == "mine"
	# ---- head
	_art = TextureRect.new()
	_art.custom_minimum_size = UI.sv(96, 96)
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.texture = UI.icon("skull" if mine else "book-open", 48, AppTheme.FAINT)
	var art_id := str(rec["portrait_asset"]) if not str(rec["portrait_asset"]).is_empty() else str(rec["token_asset"])
	if not art_id.is_empty() and Library.has_item(art_id):
		var holder := _art
		_art.tooltip_text = str(rec["name"])
		LibHover.attach(_art, func(_at: Vector2) -> Variant: return art_id)
		Library.request_thumbnail(art_id, func(tex: Texture2D) -> void:
			if tex != null and is_instance_valid(holder):
				holder.texture = tex, 256)
	var name := UI.h1(str(rec["name"]))
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sub := UI.muted(str(rec["summary"]), true)
	var src := UI.label((I18n.t("Custom enemy") if mine else I18n.t("Compendium")) + "  ·  " + str(rec["source_name"]), "Small")
	src.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var titles := UI.vbox([name, sub, src], 4)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([_art, titles], 14)
	var tok_art := TokenArt.of_enemy(rec)
	if tok_art.has("art_crop"):
		# token art (A3): no token picture — the type's tokens show this round crop of the portrait
		var tok := CropDialog.round_view(56)
		tok.name = "TokenPreview"
		tok.tooltip_text = I18n.t("Token: a crop of the portrait (Artwork → Crop token from portrait …)")
		tok.mouse_filter = Control.MOUSE_FILTER_PASS
		tok.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		tok.show_art(str(tok_art["asset_id"]), tok_art["art_crop"], MapToken.DISPOSITION_COLORS["hostile"])
		head.add_child(tok)
	_detail.add_child(head)

	var editing := _editing_ref == ref and mine
	var actions := UI.flow([], 6)
	if editing:
		actions.add_child(UI.primary(I18n.t("Done"), "check", func() -> void:
			_flush_form()
			_editing_ref = ""
			_show_detail()))
		actions.add_child(UI.muted(I18n.t("Changes are saved automatically.")))
	else:
		if mine:
			actions.add_child(UI.primary(I18n.t("Edit"), "pencil", func() -> void: _edit(ref)))
			actions.add_child(UI.button(I18n.t("Duplicate"), "copy", func() -> void: _duplicate(ref)))
		else:
			actions.add_child(UI.primary(I18n.t("Duplicate as custom enemy"), "copy", func() -> void: _duplicate(ref)))
			actions.add_child(UI.button(I18n.t("Open in compendium"), "book-open", func() -> void: App.navigate("compendium", {"entry_id": rec["id"]}), "Flat"))
		actions.add_child(UI.button(I18n.t("Add to scene …"), "plus", func() -> void: add_to_scene(ref)))
		actions.add_child(_art_menu(ref, rec))
		actions.add_child(_groups_menu(ref))
		if mine:
			actions.add_child(UI.button(I18n.t("Delete"), "trash-2", func() -> void: _delete(ref), "Danger"))
	_detail.add_child(actions)
	if editing:
		_form = EnemyForm.new()
		_form.load_doc(EnemyDB.creature_doc(ref))
		_form.changed_doc.connect(func() -> void: _save_timer.start())
		_detail.add_child(_form)
		return
	# ---- environments + groups chips
	var chips := UI.flow([], 6)
	for e: Variant in rec["envs"]:
		chips.add_child(_tag_chip(EnemyDB.env_label(str(e)), "trees"))
	for gid in EnemyDB.groups_of(ref):
		chips.add_child(_tag_chip(str(EnemyDB.get_group(gid).get("name", "")), "users"))
	if chips.get_child_count() > 0:
		_detail.add_child(chips)
	if not mine:
		_detail.add_child(_env_editor(ref, rec))
	# ---- stat block (layout D): dice links roll in the dice tray, terms get their hover card, a click opens their window
	var sb: StatBlockD = null
	var term := {"place": "bestiary"}
	if mine:
		var doc := EnemyDB.creature_doc(ref)
		var entry := StatBlockD.from_creature(doc)
		if Store.i(entry["data"].get("xp", 0)) <= 0 and not str(entry["data"].get("cr", "")).is_empty():
			entry["data"]["xp"] = EnemyDB.cr_xp(str(entry["data"]["cr"]))
		var envs := PackedStringArray()
		for e: Variant in doc.get("environments", []):
			envs.append(EnemyDB.env_label(str(e)))
		entry["data"]["habitat"] = ", ".join(envs)
		StatBlockD.set_attr(entry, Compendium.creature_attr(doc, Library.get_item(EnemyDB.ref_id(ref))))   # copied from a package: its attribution in the footer
		var o1 := TermLinker.statblock_opts(term)
		o1["show_name"] = false
		sb = StatBlockD.create(entry, {}, o1)
	else:
		var entry := Compendium.get_entry(str(rec["id"]))
		if entry.is_empty():
			var rt := EnemyRender.rich_label()
			rt.text = "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), I18n.t("The stat block is not in the local compendium cache. Sync the source in the compendium.")]
			_detail.add_child(UI.panel(rt, "Card"))
		else:
			# a packaged source's attribution is in the block's footer (licence requirement); distances are converted already
			var csrc := Compendium.get_source(str(entry.get("source", "")))
			term["self_id"] = str(entry.get("id", ""))
			term["system"] = str(csrc.get("system", ""))
			var o2 := TermLinker.statblock_opts(term)
			o2["show_name"] = false
			sb = StatBlockD.create(entry, csrc, o2)
	if sb != null:
		sb.name = "StatBlock"
		sb.link_clicked.connect(func(m: Variant) -> void: AppLinks.handle(self, str(m)))
		TermLinker.attach_all(sb.text_labels(), self)
		_detail.add_child(sb)
	_detail_scroll.scroll_vertical = 0


func _tag_chip(text: String, icon: String) -> Control:
	var b := UI.button(text, "", Callable(), "Chip")
	b.icon = UI.icon(icon, 13, AppTheme.MUTED)
	b.toggle_mode = false
	b.mouse_default_cursor_shape = Control.CURSOR_ARROW
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return b


## Environments of a compendium monster (stored locally: the compendium sources carry none).
func _env_editor(ref: String, rec: Dictionary) -> Control:
	var envs: Array = (rec["envs"] as Array).duplicate()
	var fl := UI.flow([], 6)
	for e: Array in EnemyDB.ENVIRONMENTS:
		var key: String = e[0]
		fl.add_child(UI.chip(I18n.t(str(e[1])), envs.has(key), func(on: bool) -> void:
			if on and not envs.has(key):
				envs.append(key)
			elif not on:
				envs.erase(key)
			EnemyDB.set_field(ref, "environments", envs.duplicate())
			_schedule_refresh()))
	var hint := UI.muted(I18n.t("The compendium sources do not list environments. Choose them here for the random encounter generator; they are saved in your workspace."), true)
	return UI.fold(I18n.t("Environments"), UI.vbox([fl, hint], 6), envs.is_empty() == false)


func _art_menu(ref: String, rec: Dictionary) -> Button:
	var mb := EnemyRender.popup_button(I18n.t("Artwork"), "image", I18n.t("Token and portrait"))
	var pm: PopupMenu = mb.get_meta("popup")
	pm.add_item(I18n.t("Choose token …"), 0)
	pm.add_item(I18n.t("Choose portrait …"), 1)
	if not str(rec["token_asset"]).is_empty():
		pm.add_item(I18n.t("Remove token"), 2)
	if not str(rec["portrait_asset"]).is_empty():
		pm.add_item(I18n.t("Remove portrait"), 3)
		# token art (A3): without a token picture the type's tokens are a round crop of the portrait
		pm.add_separator()
		pm.add_item(I18n.t("Crop token from portrait …"), 4)
		if not str(rec["token_asset"]).is_empty():
			pm.set_item_disabled(pm.get_item_index(4), true)
			pm.set_item_tooltip(pm.get_item_index(4), I18n.t("The token picture is used. Remove it to use a crop of the portrait."))
	pm.id_pressed.connect(_on_art_menu.bind(ref))
	BlendDialog.extend_menu(pm, self, str(rec["token_asset"]), str(rec["portrait_asset"]))   # token art (B2): remove background
	return mb


func _on_art_menu(id: int, ref: String) -> void:
	if id == 0:
		AssetPicker.pick(self, {"kind": "image", "category": ["token", "object", "portrait", ""]}, func(it: Dictionary) -> void:
			EnemyDB.set_field(ref, "token_asset", str(it["id"]))
			_after_art_change(), I18n.t("Choose token"))
	elif id == 1:
		AssetPicker.pick(self, {"kind": "image", "category": ["portrait", "token", "other", ""]}, func(it: Dictionary) -> void:
			EnemyDB.set_field(ref, "portrait_asset", str(it["id"]))
			_after_art_change(), I18n.t("Choose portrait"))
	elif id == 2:
		EnemyDB.set_field(ref, "token_asset", "")
		_after_art_change()
	elif id == 3:
		EnemyDB.set_field(ref, "portrait_asset", "")
		_after_art_change()
	elif id == 4:
		crop_token(ref)


## Token art (A3): "Crop token from portrait …" — the crop dialog for the type's portrait; saves token_crop (library doc
## or compendium overlay); placed tokens of the type follow.
func crop_token(ref: String) -> void:
	var rec := EnemyDB.record(ref)
	if str(rec.get("portrait_asset", "")).is_empty():
		return
	CropDialog.open(self, str(rec["portrait_asset"]), rec.get("token_crop", {}) if rec.get("token_crop") is Dictionary else {}, func(c: Dictionary) -> void:
		EnemyDB.set_field(ref, "token_crop", c)
		_after_art_change(), MapToken.DISPOSITION_COLORS["hostile"])


func _after_art_change() -> void:
	_show_detail()
	_schedule_refresh()


func _groups_menu(ref: String) -> Button:
	var mb := EnemyRender.popup_button(I18n.t("Groups"), "users", I18n.t("Enemy groups are themes for the random encounter generator, e.g. “Goblin tribe”."))
	var pm: PopupMenu = mb.get_meta("popup")
	pm.hide_on_checkable_item_selection = false
	var gs := EnemyDB.groups()
	var mine := EnemyDB.groups_of(ref)
	for i in gs.size():
		pm.add_check_item(str(gs[i]["name"]), i)
		pm.set_item_checked(pm.item_count - 1, mine.has(str(gs[i]["id"])))
	if not gs.is_empty():
		pm.add_separator()
	pm.add_item(I18n.t("New group …"), 1000)
	if not gs.is_empty():
		pm.add_item(I18n.t("Manage groups …"), 1001)
	pm.id_pressed.connect(func(id: int) -> void:
		if id == 1000:
			UI.prompt(self, I18n.t("New group"), I18n.t("Name of the group"), "", func(n: String) -> void:
				add_to_enemy_group(ref, n))
		elif id == 1001:
			_manage_groups()
		elif id >= 0 and id < gs.size():
			var gid := str(gs[id]["id"])
			var idx := pm.get_item_index(id)
			var on := not pm.is_item_checked(idx)
			pm.set_item_checked(idx, on)
			EnemyDB.set_in_group(gid, ref, on)
			_groups_changed.call_deferred())
	return mb


## Creates the group `group_name` and puts the enemy `ref` into it. Returns the group.
func add_to_enemy_group(ref: String, group_name: String) -> Dictionary:
	var g := EnemyDB.create_group(group_name)
	if g.is_empty():
		return g
	EnemyDB.set_in_group(str(g["id"]), ref, true)
	_groups_changed()
	return g


func _groups_changed() -> void:
	_fill_group_filter(_group_filter())
	if _editing_ref.is_empty():
		_show_detail()
	if not _group_filter().is_empty():
		_apply_filter()


func _manage_groups() -> void:
	var box := UI.vbox([], 6)
	var holder := {"dlg": null}
	var fill := func(fill_ref: Callable) -> void:
		UI.clear(box)
		var gs := EnemyDB.groups()
		if gs.is_empty():
			box.add_child(UI.muted(I18n.t("No groups."), true))
		for g in gs:
			var gid := str(g["id"])
			var name := UI.line_edit(I18n.t("Name"), str(g["name"]))
			name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			name.text_submitted.connect(func(t: String) -> void:
				if not t.strip_edges().is_empty():
					EnemyDB.rename_group(gid, t.strip_edges())
					_groups_changed())
			name.focus_exited.connect(func() -> void:
				if not name.text.strip_edges().is_empty() and name.text.strip_edges() != str(g["name"]):
					EnemyDB.rename_group(gid, name.text.strip_edges())
					_groups_changed())
			var count := UI.muted(I18n.t("%d enemies") % (g["refs"] as Array).size())
			# enemiestab (wave 9): the generator lives in Generators → Encounters now
			var roll := UI.icon_button("dices", I18n.t("Random encounter with this group"), func() -> void:
				var d: Variant = holder["dlg"]
				if d is Window and is_instance_valid(d):
					(d as Window).hide()
					(d as Window).queue_free()
				App.navigate("generators", {"section": "encounter", "group_id": gid, "campaign_id": _campaign()}), 15)
			var del := UI.icon_button("trash-2", I18n.t("Delete group"), func() -> void:
				EnemyDB.delete_group(gid)
				_groups_changed()
				fill_ref.call(fill_ref), 15)
			box.add_child(UI.hbox([name, count, roll, del], 6))
	fill.call(fill)
	holder["dlg"] = UI.dialog(self, I18n.t("Enemy groups"), UI.vbox([UI.muted(I18n.t("Deleting a group does not delete its enemies."), true), box], 10), Callable(), I18n.t("Close"), 420)

# ================================================================ actions

## Creates a custom enemy and opens its stat block editor.
func new_enemy() -> Dictionary:
	var it := EnemyDB.create_custom(I18n.t("New enemy"))
	_after_create(it)
	return it


func _after_create(it: Dictionary) -> void:
	if it.is_empty():
		return
	_all = EnemyDB.records()
	# make sure a filter does not hide the new enemy
	var ref := "lib:" + str(it["id"])
	_selected_ref = ref
	if EnemyDB.filter([EnemyDB.record(ref)], _current_filter()).is_empty():
		_reset_filters()
	else:
		_apply_filter()
	_editing_ref = ref
	_select_after_create(ref)


func _select_after_create(ref: String) -> void:
	_selected_ref = ref
	var ti: TreeItem = _tree_items.get(ref)
	if ti != null:
		_tree.set_selected(ti, 0)
		_scroll_to_selected.call_deferred()
	_editing_ref = ref
	_show_detail()


func _edit(ref: String) -> void:
	if EnemyDB.ref_src(ref) != "mine":
		return
	_editing_ref = ref
	_show_detail()


func _duplicate(ref: String) -> void:
	var it := EnemyDB.duplicate_custom(ref)
	if it.is_empty():
		App.toast(I18n.t("The stat block is not in the local compendium cache. Sync the source in the compendium."), "error")
		return
	App.toast(I18n.t("“%s” is now a custom enemy you can edit.") % str(it["name"]), "success")
	_after_create(it)


func _delete(ref: String) -> void:
	var r := EnemyDB.record(ref)
	if r.is_empty() or r["src"] != "mine":
		return
	UI.confirm(self, I18n.t("Delete enemy"), I18n.t("Delete “%s”? Scenes that use it keep their encounter entries.") % str(r["name"]), func() -> void:
		_save_timer.stop()
		_editing_ref = ""
		EnemyDB.delete_custom(str(r["id"]))
		_selected_ref = ""
		_refresh_list()
		_show_detail()
		App.toast(I18n.t("Enemy deleted"), "info"), I18n.t("Delete"))


## "Add to scene …": scene chooser (campaign preselected from the host), then one encounter entry.
func add_to_scene(ref: String) -> void:
	EncounterPanel.pick_scene(self, {"campaign_id": _campaign()}, func(scene: Dictionary) -> void:
		add_to_scene_doc(ref, scene))


## Appends one encounter entry of `ref` to the scene document and saves it. Returns the entry ({} if unknown).
func add_to_scene_doc(ref: String, scene: Dictionary) -> Dictionary:
	if EnemyDB.record(ref).is_empty() or scene.is_empty():
		return {}
	var entry := EnemyDB.encounter_entry(ref, 1)
	var enc: Array = scene.get("encounter", []) if scene.get("encounter") is Array else []
	enc.append(entry)
	scene["encounter"] = enc
	Campaigns.save_scene(scene)
	App.toast(I18n.t("Added %d creatures to “%s”") % [1, str(scene.get("title", ""))], "success")
	return entry


func _flush_form() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if _form == null or not is_instance_valid(_form) or _editing_ref.is_empty():
		return
	var id := EnemyDB.ref_id(_editing_ref)
	if not Library.has_item(id):
		return
	var doc := _form.get_doc()
	var old := Library.load_doc(id)
	if JSON.stringify(old) == JSON.stringify(doc):
		return
	EnemyDB.save_custom(id, doc)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if UI.is_cmd_key(event, KEY_S) and _form != null:
		_flush_form()
		App.toast(I18n.t("Saved"), "success")
		accept_event()
	elif UI.is_cmd_key(event, KEY_F):
		_search.grab_focus()
		_search.select_all()
		accept_event()
