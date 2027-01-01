class_name EnemyFinder
extends VBoxContainer
## Search through every enemy type there is (own ones and the Compendium's): search field, filters, three views, the
## types used last. The same list in the scene editor, in Play and wherever a type is chosen. In a wide panel the
## filters stand beside the list.
##
##   var f := EnemyFinder.new().setup({place: "scene", add: true, recent: true, party_cr: 3.0, ref: "", text: ""})
##   f.picked / f.accepted (double click, Enter) / f.added ("+")      (ref)
##   f.mark(ref, counts)                      what is chosen, how many of each are in the group
##   EnemyFinder.choose_dialog(owner, title, func(ref): …, {ref}) -> AcceptDialog
## View, size of the tiles, order and filters are remembered for each place (setting "enemy_finder").

signal picked(ref: String)
signal accepted(ref: String)
signal added(ref: String)

const SETTING := "enemy_finder"
const WIDE := 620.0                       # from this width on the filters stand beside the list
const SIDE := 210.0
const NARROW := 350.0                     # below it the slider of the tiles takes the place of the number of hits
const FACE := 30.0

var place := "scene"
var add := false
var recent := false
var party_cr := -1.0
var text := ""
var filters := EnemyFilters.NONE.duplicate(true)
var hits: EnemyHits
var drag_of := Callable():
	set(v):
		drag_of = v
		if hits != null:
			hits.drag_of = v
var _search: LineEdit
var _filter_btn: Button
var _views := {}
var _slider: HSlider
var _slider_row: Control
var _order: MenuButton
var _chips: HFlowContainer
var _count: Label
var _empty: Label
var _recent: HBoxContainer
var _recent_row: Control
var _side: ScrollContainer
var _main: VBoxContainer
var _wide := false
var _dirty := true


func setup(opts: Dictionary = {}) -> EnemyFinder:
	place = str(opts.get("place", place))
	add = bool(opts.get("add", false))
	recent = bool(opts.get("recent", false))
	party_cr = float(opts.get("party_cr", -1.0))
	text = str(opts.get("text", ""))
	name = "EnemyFinder"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var kept: Dictionary = _kept()
	filters = EnemyFilters.clean(kept.get("filters"))
	_build()
	hits.view = str(kept.get("view", "list")) if EnemyHits.VIEWS.any(func(v: Array) -> bool: return v[0] == kept.get("view", "")) else "list"
	hits.tile = clampf(float(kept.get("tile", 96.0)), EnemyHits.TILE_MIN, EnemyHits.TILE_MAX)
	hits.group = str(kept.get("group", ""))
	hits.sort_by = str(kept.get("sort", "cr"))
	hits.current = str(opts.get("ref", ""))
	hits.can_add = add
	_slider.set_value_no_signal(hits.tile)
	_sync()
	EnemyDB.all()                        # (hooks the signals the list hears below)
	return self


func _enter_tree() -> void:
	Compendium.changed.connect(_later)
	Library.changed.connect(_later)
	TokenArt.hub().source_changed.connect(_on_art)
	App.setting_changed.connect(_on_setting)


func _exit_tree() -> void:
	Compendium.changed.disconnect(_later)
	Library.changed.disconnect(_later)
	TokenArt.hub().source_changed.disconnect(_on_art)
	App.setting_changed.disconnect(_on_setting)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_VISIBILITY_CHANGED:
			if _dirty and is_visible_in_tree():
				fill()
		NOTIFICATION_RESIZED:
			_lay_out()


func _on_art(kind: String, _id: String) -> void:
	if kind == "enemy":
		_later()


func _on_setting(key: String) -> void:
	if key == PlayRecentFigures.KEY and recent:
		_fill_recent.call_deferred()


## The list is read again once, when it is seen.
func _later() -> void:
	if not _dirty:
		_dirty = true
		(func() -> void:
			if _dirty and is_visible_in_tree():
				fill()).call_deferred()


func _kept() -> Dictionary:
	var all: Variant = App.get_setting(SETTING, {})
	var mine: Variant = (all as Dictionary).get(place) if all is Dictionary else null
	return mine if mine is Dictionary else {}


func _keep() -> void:
	var all: Variant = App.get_setting(SETTING, {})
	var out: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	out[place] = {"view": hits.view, "tile": hits.tile, "group": hits.group, "sort": hits.sort_by, "filters": filters.duplicate(true)}
	App.set_setting(SETTING, out)

# ================================================================ build

func _build() -> void:
	add_theme_constant_override("separation", 0)
	_search = UI.search_box(I18n.t("Search enemies …"), func(t: String) -> void:
		text = t
		fill(true))
	_search.name = "EnemySearch"
	_search.text = text
	_search.custom_minimum_size.x = UI.s(90)
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_btn = UI.button("", "filter", _open_filters, "", I18n.t("Filter by challenge rating, type, size, environment, source"))
	_filter_btn.name = "FilterButton"
	_filter_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var seg := UI.hbox([], 2)
	var group := ButtonGroup.new()
	for v: Array in EnemyHits.VIEWS:
		var key := str(v[0])
		var b := UI.tool_button(str(v[1]), I18n.t(str(v[2])), group)
		b.name = "View_" + key
		b.pressed.connect(func() -> void: set_view(key))
		_views[key] = b
		seg.add_child(b)
	var seg_p := UI.panel(UI.margin(seg, 0, 2, 2), "Inset")
	seg_p.name = "Views"
	_slider = UI.slider(EnemyHits.TILE_MIN, EnemyHits.TILE_MAX, 1.0, 96.0, func(v: float) -> void:
		hits.tile = v
		hits._place())
	_slider.name = "TileSize"
	_slider.tooltip_text = I18n.t("Size of the tiles, up to cards with their values")
	_slider.custom_minimum_size.x = UI.s(96)
	_slider.drag_ended.connect(func(_c: bool) -> void: _keep())
	_slider_row = UI.hbox([UI.icon_rect("layout-grid", 13, AppTheme.MUTED), _slider, UI.icon_rect("image", 16, AppTheme.MUTED)], 5)
	_slider_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_count = UI.label("", "Small")
	_count.name = "HitCount"
	_count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_count.add_theme_color_override("font_color", AppTheme.FAINT)
	_order = MenuButton.new()
	_order.name = "Order"
	_order.flat = true
	_order.focus_mode = Control.FOCUS_NONE
	_order.icon = UI.icon("chevron-down", 14, AppTheme.MUTED)
	_order.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_order.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_order.add_theme_font_size_override("font_size", UI.s(12))
	_order.add_theme_color_override("font_color", AppTheme.MUTED)
	_order.tooltip_text = I18n.t("Order and headings")
	_order.about_to_popup.connect(_fill_order)
	_order.get_popup().index_pressed.connect(_on_order)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chips = UI.flow([], 4)
	_chips.name = "FilterChips"
	_recent = UI.hbox([], 5)
	var last := UI.label(I18n.t("Recent##used"), "Small")
	last.add_theme_color_override("font_color", AppTheme.MUTED)
	last.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_recent_row = UI.hbox([last, _recent], 8)
	_recent_row.name = "Recent"
	_recent_row.visible = false
	hits = EnemyHits.new()
	hits.name = "Hits"
	hits.custom_minimum_size.y = UI.s(130)
	hits.drag_of = drag_of
	hits.chosen.connect(func(r: String) -> void:
		hits.current = r
		picked.emit(r))
	hits.activated.connect(func(r: String) -> void:
		hits.current = r
		accepted.emit(r))
	hits.added.connect(func(r: String) -> void: added.emit(r))
	hits.looked.connect(func(r: String, at: Rect2) -> void: look(r, at))
	hits.sort_asked.connect(sort_by)
	hits.menu_asked.connect(_menu)
	_empty = UI.muted("", true)
	_empty.name = "NoHits"
	_empty.visible = false
	_main = UI.vbox([UI.hbox([_search, _filter_btn, seg_p], 6), UI.hbox([_slider_row, _count, gap, _order], 8), _chips, _recent_row, _empty, hits], 7)
	_main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side = UI.scroll()
	_side.name = "FilterColumn"
	_side.size_flags_horizontal = Control.SIZE_FILL
	_side.custom_minimum_size.x = UI.s(SIDE)
	_side.visible = false
	var both := UI.hbox([_side, _main], 14)
	both.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(both)


## Narrow: a filter button and a popup. Wide: the filters stand beside the list.
func _lay_out() -> void:
	if _main == null:
		return
	_fit_recent()
	_count.visible = hits.view != "tiles" or size.x >= UI.s(NARROW)
	var wide := size.x >= UI.s(WIDE)
	if wide == _wide:
		return
	_wide = wide
	_side.visible = wide
	_filter_btn.visible = not wide
	UI.clear(_side)
	if wide:
		_side_form()
	_sync()


func _side_form() -> void:
	UI.clear(_side)
	var form := EnemyFilters.new().setup(filters, party_cr)
	form.changed.connect(set_filters)
	_side.add_child(form)


func _open_filters() -> void:
	EnemyFilters.open(_filter_btn, filters, party_cr, set_filters)


func set_filters(v: Dictionary) -> void:
	filters = EnemyFilters.clean(v)
	_keep()
	_sync()
	fill(true)


func set_view(v: String) -> void:
	hits.view = v
	_keep()
	_sync()
	hits._place()
	hits.reveal(hits.current, true)


## A second click on the same head turns the order round.
func sort_by(key: String) -> void:
	hits.sort_by = key + "_desc" if hits.sort_by == key else key
	_keep()
	_sync()
	fill(true)


func _sync() -> void:
	for v: String in _views:
		(_views[v] as Button).set_pressed_no_signal(v == hits.view)
	_slider_row.visible = hits.view == "tiles"
	_count.visible = hits.view != "tiles" or size.x >= UI.s(NARROW)
	var list := EnemyFilters.chips(filters)
	_filter_btn.text = str(list.size()) if not list.is_empty() else ""
	UI.clear(_chips)
	_chips.visible = not list.is_empty() and not _wide
	for c: Array in list:
		var b := Button.new()
		b.theme_type_variation = "Chip"
		b.text = str(c[0])
		b.icon = UI.icon("x", 12, AppTheme.MUTED)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.focus_mode = Control.FOCUS_NONE
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.tooltip_text = I18n.t("Remove this filter")
		b.pressed.connect(func() -> void:
			set_filters(EnemyFilters.without(filters, str(c[1]), str(c[2]))))
		_chips.add_child(b)
	_order.text = I18n.t(str(BY.get(hits.group if not hits.group.is_empty() else hits.sort_by.trim_suffix("_desc"), "")))


const ORDERS := [["cr", "Challenge rating"], ["name", "Name"], ["ac", "Armor Class"], ["hp", "Hit points"], ["size", "Size"], ["source", "Source"]]
const BY := {"cr": "by CR", "name": "by name", "ac": "by AC", "hp": "by HP", "size": "by size", "source": "by source", "type": "by type", "xp": "by XP"}
const GROUPS := [["", "No headings"], ["cr", "By challenge rating"], ["type", "By creature type"]]


func _fill_order() -> void:
	var p := _order.get_popup()
	p.clear()
	p.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	p.add_separator(I18n.t("Order##sort"))
	for o: Array in ORDERS:
		p.add_radio_check_item(I18n.t(str(o[1])))
		p.set_item_checked(-1, hits.sort_by.trim_suffix("_desc") == str(o[0]))
		p.set_item_metadata(-1, ["sort", o[0]])
	p.add_separator(I18n.t("Headings"))
	for g: Array in GROUPS:
		p.add_radio_check_item(I18n.t(str(g[1])))
		p.set_item_checked(-1, hits.group == str(g[0]))
		p.set_item_metadata(-1, ["group", g[0]])


func _on_order(i: int) -> void:
	var m: Variant = _order.get_popup().get_item_metadata(i)
	if not (m is Array):
		return
	if str(m[0]) == "sort":
		hits.sort_by = str(m[1])
	else:
		hits.group = str(m[1])
	_keep()
	_sync()
	fill(true)

# ================================================================ content

## The records that pass the filters, in their order.
func found() -> Array[Dictionary]:
	var f := {"text": text, "source": filters["source"], "types": filters["types"], "sizes": filters["sizes"], "envs": filters["envs"],
		"cr_min": filters["cr_min"], "cr_max": filters["cr_max"]}
	var out := EnemyDB.filter(EnemyDB.all(), f)
	EnemyDB.sort(out, hits.sort_by)
	return out


func fill(from_top := false) -> void:
	if not is_inside_tree():
		return
	if from_top:
		hits.scroll.scroll_vertical = 0
	_dirty = false
	var recs := found()
	_count.text = I18n.t("1 hit") if recs.size() == 1 else I18n.tf("%d hits", [recs.size()])
	_empty.visible = recs.is_empty()
	hits.visible = not recs.is_empty()
	if recs.is_empty():
		_empty.text = I18n.t("No hits – loosen the filters.") if not EnemyDB.all().is_empty() else I18n.t("Nothing to choose yet: enable a compendium source or make your own enemies in the compendium (Monsters).")
	hits.show_records(recs)
	if recent:
		_fill_recent()


func mark(ref: String, counts := {}) -> void:
	hits.counts = counts
	hits.current = ref


## The faces of the types used last; as many as fit.
func _fill_recent() -> void:
	if not is_inside_tree():
		return
	UI.clear(_recent)
	for e: Dictionary in PlayRecentFigures.list():
		var ref := CombatStart.creature_ref(e)
		var rec := EnemyDB.record(ref) if not ref.is_empty() else {}
		if not rec.is_empty():
			_recent.add_child(_recent_face(rec))
	_recent_row.visible = _recent.get_child_count() > 0
	_fit_recent()


func _recent_face(rec: Dictionary) -> Control:
	var ref := str(rec["ref"])
	var face: Dictionary = EnemyPick.look_of(ref)["face"]
	var b := FigureFace.of(face, FACE)
	b.name = "Recent_" + ref.replace(":", "_")
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = "%s\n%s" % [rec["name"], EnemyHits.line_of(rec)]
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		return drag_of.call(ref, b) if drag_of.is_valid() else EnemyDB.drag_data(rec), Callable(), Callable())
	b.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and Rect2(Vector2.ZERO, b.size).has_point(mb.position) and not get_viewport().gui_is_dragging():
			hits.current = ref
			hits.reveal(ref)
			picked.emit(ref))
	return b


func _fit_recent() -> void:
	if _recent == null or not _recent_row.visible:
		return
	var room := size.x - (UI.s(SIDE + 14) if _wide else 0) - UI.s(60)
	var n := int(room / UI.s(FACE + 5))
	for i in _recent.get_child_count():
		(_recent.get_child(i) as Control).visible = i < n


## The large view of a type beside its entry.
func look(ref: String, at: Rect2) -> PopupPanel:
	return EnemyLook.open(self, ref, at, (func(r: String) -> void: added.emit(r)) if add else Callable())


func _menu(ref: String) -> void:
	var items: Array = [[I18n.t("Large view"), "maximize", func() -> void: look(ref, hits.place_of(ref))],
		[I18n.t("Stat block"), "scroll", func() -> void: SePropsBase.show_stat_block(self, str(EnemyDB.record(ref).get("name", "")), ref)]]
	if add:
		items.push_front([I18n.t("One more for the group"), "plus", func() -> void: added.emit(ref)])
	items.append([I18n.t("Show in the Compendium"), "book-open", func() -> void: App.navigate("compendium", {"ref": ref})])
	UI.context_menu(self, items)

# ================================================================ choosing a type

## A dialog with the list: on_pick(ref) after "Choose", a double click or Enter.
static func choose_dialog(owner: Node, title: String, on_pick: Callable, opts: Dictionary = {}) -> AcceptDialog:
	var f := EnemyFinder.new()
	var o := {"place": "choose"}
	o.merge(opts, true)
	f.setup(o)
	f.custom_minimum_size = UI.sv(620, 460)
	var dlg := UI.dialog(owner, title, f, func() -> void:
		if not f.hits.current.is_empty():
			on_pick.call(f.hits.current), I18n.t("Choose"), 660, 0)
	dlg.get_ok_button().disabled = f.hits.current.is_empty()
	f.picked.connect(func(_r: String) -> void: dlg.get_ok_button().disabled = false)
	f.accepted.connect(func(r: String) -> void:
		on_pick.call(r)
		dlg.hide()
		dlg.queue_free())
	f._search.grab_focus.call_deferred()
	return dlg
