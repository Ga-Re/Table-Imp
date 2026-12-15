class_name MapOutliner
extends VBoxContainer
## Outliner of the fixed layer frame (wave 9, KEY layersedit): one collapsible section per
## fixed layer (Pointers … Maps, top -> bottom) with item counts; sub-layers and groups as nested rows; item rows with
## icon + name. Reusable: everything comes from a MapOutlinerSource (map editor: EdOutlinerSource; Play: its own).
##
##   * click selects (⇧ / ⌘ for several) and centers the map on a single item; double click renames
##   * drag rows: reorder in z, move to another sub-layer / group / fixed layer (the source decides what is allowed)
##   * row buttons: eye / lock / GM only; the bottom strip of a focused layer row: opacity, options, actions
##   * search field: filters by name and kind, unfolds the sections with matches
##   * folding animates (rows appear one after another, like the old editor outline); one Tree, no control per row
##
## Public: set_source(src), rebuild(), set_filter(text), is_folding(), row(key) -> TreeItem, `tree` (the Tree).

const FOLD_SEC := 0.18
const CAP := 150                 # item rows per container
const B_VISIBLE := 0
const B_LOCKED := 1
const B_GM := 2
const B_SQUAD := 3                  # wave 10 (linking): the squad badge of a row (clicking it selects the squad)

var source: MapOutlinerSource
var tree: Tree
var search: LineEdit
var _strip: Collapsible
var _strip_box: VBoxContainer
var _focus: Dictionary = {}
var _collapsed: Dictionary = {}  # key -> bool (user fold state)
var _rows: Dictionary = {}       # "kind:id" -> TreeItem (item rows)
var _keys: Dictionary = {}       # node key -> TreeItem
var _filter := ""
var _stale := true
var _syncing := false
var _pending_sel := false
var _fold_tween: Tween
var _fold_guard := false
var _search_timer: Timer
var _opacity_slider: HSlider
var _opacity_label: Label


class OTree:
	extends Tree
	var host: MapOutliner

	func _get_drag_data(at_position: Vector2) -> Variant:
		return host._drag_data(at_position)

	func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
		return host._can_drop(at_position, data)

	func _drop_data(at_position: Vector2, data: Variant) -> void:
		host._drop(at_position, data)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search = UI.search_box(I18n.t("Search layers and items …"), func(_t: String) -> void: _search_timer.start())
	add_child(search)
	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = 0.15
	_search_timer.timeout.connect(func() -> void: set_filter(search.text))
	add_child(_search_timer)
	var t := OTree.new()
	t.host = self
	tree = t
	tree.hide_root = true
	tree.columns = 1
	tree.select_mode = Tree.SELECT_MULTI
	tree.allow_reselect = true
	tree.allow_rmb_select = true
	tree.focus_mode = Control.FOCUS_CLICK
	tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size.y = UI.s(160)
	tree.multi_selected.connect(_on_multi_selected)
	tree.item_activated.connect(_on_activated)
	tree.item_edited.connect(_on_edited)
	tree.button_clicked.connect(_on_button)
	tree.item_collapsed.connect(_on_item_collapsed)
	tree.item_mouse_selected.connect(_on_mouse_selected)
	add_child(tree)
	_strip_box = UI.vbox([], 6)
	var sp := PanelContainer.new()
	sp.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 6, Color.TRANSPARENT, 0.0, 8, 6))
	sp.add_child(_strip_box)
	_strip = UI.collapsible(sp, false)
	add_child(_strip)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree() and _stale:
			rebuild())


func set_source(src: MapOutlinerSource) -> void:
	if source != null:
		if source.changed.is_connected(_queue):
			source.changed.disconnect(_queue)
		if source.selection_changed.is_connected(_sync_selection):
			source.selection_changed.disconnect(_sync_selection)
	source = src
	_focus = {}
	if source != null:
		source.changed.connect(_queue)
		source.selection_changed.connect(_sync_selection)
	_queue()


func _queue() -> void:
	_stale = true
	if is_visible_in_tree():
		rebuild.call_deferred()


## Row of a node key (frame:<id>, layer:<id>, <kind>:<id> …) or null.
func row(key: String) -> TreeItem:
	return _keys.get(key)

# ================================================================ build

func rebuild() -> void:
	if source == null:
		return
	_stale = false
	if _fold_tween != null and _fold_tween.is_valid():
		_fold_tween.kill()
	_fold_tween = null
	_syncing = true
	var top_key := ""
	var top_it := tree.get_item_at_position(Vector2(UI.s(8), UI.s(8)))
	if top_it != null and top_it.get_metadata(0) is Dictionary:
		top_key = str((top_it.get_metadata(0) as Dictionary).get("key", ""))
	tree.clear()
	_rows = {}
	_keys = {}
	var root := tree.create_item()
	for n: Variant in source.tree():
		if n is Dictionary:
			_add(root, n, 0)
	_syncing = false
	_apply_filter()
	_sync_selection()
	if not top_key.is_empty() and _keys.has(top_key):
		_restore_scroll.call_deferred(top_key)
	# the focused layer row may have changed (renamed, removed, new opacity)
	if not _focus.is_empty():
		var f := _find_node(source.tree(), str(_focus.get("key", "")))
		_set_focus(f, false)


func _restore_scroll(key: String) -> void:
	var it: TreeItem = _keys.get(key)
	if it != null and is_instance_valid(it):
		tree.scroll_to_item(it, false)


func _add(parent: TreeItem, n: Dictionary, depth: int) -> TreeItem:
	var it := tree.create_item(parent)
	var key := str(n.get("key", ""))
	var type := str(n.get("type", "item"))
	var count := int(n.get("count", -1))
	var text := str(n.get("label", ""))
	if count >= 0 and type != "item":
		text = "%s  (%d)" % [text, count]
	var squad := str(n.get("squad", ""))
	if not squad.is_empty():   # wave 10 (linking, D14): the squad is part of the row
		text = "%s   · %s" % [text, squad]
	it.set_text(0, text)
	var col: Color = n.get("color", AppTheme.TEXT if type != "frame" else AppTheme.MUTED)
	if str(n.get("icon", "")) != "":
		it.set_icon(0, UI.icon(str(n["icon"]), 14, col))
	if n.has("tooltip"):
		it.set_tooltip_text(0, str(n["tooltip"]))
	it.set_metadata(0, n)
	if type == "frame":
		it.set_custom_color(0, AppTheme.MUTED)
		it.set_custom_font_size(0, int(tree.get_theme_font_size("font_size") * 0.92))
	if bool(n.get("active", false)):
		it.set_custom_color(0, AppTheme.ACCENT)
		it.set_custom_bg_color(0, Color(AppTheme.ACCENT, 0.10))
	elif type == "sublayer" or type == "group":
		it.set_custom_bg_color(0, Color(1, 1, 1, 0.025 if type == "sublayer" else 0.0))
	if type == "info":
		it.set_selectable(0, false)
		it.set_custom_color(0, AppTheme.FAINT)
	elif type != "item":
		it.set_selectable(0, true)
	for tk: Variant in n.get("toggles", []):
		match str(tk):
			"visible":
				var vis := bool(n.get("visible", true))
				it.add_button(0, UI.icon("eye" if vis else "eye-off", 14, Color(1, 1, 1, 0.85 if vis else 0.4)), B_VISIBLE, false, I18n.t("Show / hide"))
			"locked":
				var lk := bool(n.get("locked", false))
				it.add_button(0, UI.icon("lock" if lk else "lock-open", 14, Color(1, 1, 1, 0.9 if lk else 0.28)), B_LOCKED, false, I18n.t("Lock / unlock"))
			"gm_only":
				var gm := bool(n.get("gm_only", false))
				it.add_button(0, UI.icon("drama", 14, AppTheme.ACCENT if gm else Color(1, 1, 1, 0.28)), B_GM, false, I18n.t("Visible to the GM only"))
	if not squad.is_empty():
		it.add_button(0, UI.icon("flag", 14, AppTheme.ACCENT), B_SQUAD, false, I18n.t("Squad “%s” – click selects all of it") % squad)
	_keys[key] = it
	if type == "item" and n.has("kind"):
		_rows[str(n["kind"]) + ":" + str(n.get("id", ""))] = it
	var kids: Array = n.get("children", [])
	var shown := 0
	var items_total := 0
	for c: Variant in kids:
		if not (c is Dictionary):
			continue
		if str((c as Dictionary).get("type", "")) == "item":
			items_total += 1
			if items_total > CAP:
				continue
		_add(it, c, depth + 1)
		shown += 1
	if items_total > CAP:
		var more := tree.create_item(it)
		more.set_text(0, I18n.t("… and %d more") % (items_total - CAP))
		more.set_selectable(0, false)
		more.set_custom_color(0, AppTheme.FAINT)
	if shown > 0:
		var default_closed := bool(n.get("collapsed", type == "frame" and count == 0))
		it.collapsed = bool(_collapsed.get(key, default_closed))
	return it


func _find_node(nodes: Array, key: String) -> Dictionary:
	for n: Variant in nodes:
		if not (n is Dictionary):
			continue
		if str((n as Dictionary).get("key", "")) == key:
			return n
		var f := _find_node((n as Dictionary).get("children", []), key)
		if not f.is_empty():
			return f
	return {}

# ================================================================ search

## Filter the rows by name / kind (case-insensitive). Containers with matches unfold; "" restores the user's folds.
func set_filter(text: String) -> void:
	_filter = text.strip_edges().to_lower()
	if search != null and search.text.strip_edges().to_lower() != _filter:
		search.text = text
	_apply_filter()


func get_filter() -> String:
	return _filter


func _apply_filter() -> void:
	var root := tree.get_root()
	if root == null:
		return
	_fold_guard = true
	for top in root.get_children():
		_filter_item(top, false)
	_fold_guard = false


## Returns true if the item (or a descendant) matches.
func _filter_item(it: TreeItem, parent_matches: bool) -> bool:
	var m: Variant = it.get_metadata(0)
	var n: Dictionary = m if m is Dictionary else {}
	var self_match := _filter.is_empty() or (not n.is_empty() and source.matches(n, _filter))
	var any_child := false
	for c in it.get_children():
		if _filter_item(c, parent_matches or (self_match and not _filter.is_empty() and str(n.get("type", "")) != "frame")):
			any_child = true
	var vis := _filter.is_empty() or self_match or any_child or parent_matches
	it.visible = vis
	if it.get_child_count() > 0:
		if _filter.is_empty():
			it.collapsed = bool(_collapsed.get(str(n.get("key", "")), it.collapsed))
		elif any_child:
			it.collapsed = false
	return (self_match and not _filter.is_empty()) or any_child

# ================================================================ folding (animated)

func _on_item_collapsed(item: TreeItem) -> void:
	if _fold_guard or _syncing:
		return
	var m: Variant = item.get_metadata(0)
	if m is Dictionary:
		_collapsed[str((m as Dictionary).get("key", ""))] = item.collapsed
	animate_fold(item, not item.collapsed)


## Animate the rows of a section that was just unfolded (opening) or folded.
func animate_fold(item: TreeItem, opening: bool) -> void:
	_finish_fold()
	var rows: Array[TreeItem] = item.get_children().filter(func(r: TreeItem) -> bool: return r.visible)
	if rows.is_empty() or not is_visible_in_tree():
		return
	var n := clampi(int(tree.size.y / maxf(1.0, float(UI.s(22)))) + 1, 1, rows.size())
	if opening:
		for r in rows:
			r.visible = false
	else:
		_fold_guard = true
		item.collapsed = false
		_fold_guard = false
		for i in range(n, rows.size()):
			rows[i].visible = false
	_fold_tween = create_tween()
	_fold_tween.tween_method(_fold_step.bind(rows, n, opening), 0.0, 1.0, FOLD_SEC).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_fold_tween.tween_callback(_fold_end.bind(item, rows, opening))


func _fold_step(t: float, rows: Array[TreeItem], n: int, opening: bool) -> void:
	var k := roundi(t * n)
	for i in n:
		rows[i].visible = (i < k) if opening else (i < n - k)


func _fold_end(item: TreeItem, rows: Array[TreeItem], opening: bool) -> void:
	_fold_tween = null
	if not opening:
		_fold_guard = true
		item.collapsed = true
		_fold_guard = false
	for r in rows:
		r.visible = true


func is_folding() -> bool:
	return _fold_tween != null and _fold_tween.is_valid() and _fold_tween.is_running()


func _finish_fold() -> void:
	if _fold_tween != null and _fold_tween.is_valid():
		_fold_tween.custom_step(10.0)
	_fold_tween = null


## Fold / unfold a row by key (animated like a click on its arrow).
func set_collapsed(key: String, on: bool) -> void:
	var it: TreeItem = _keys.get(key)
	_collapsed[key] = on
	if it != null and it.collapsed != on:
		it.collapsed = on

# ================================================================ selection

func _on_multi_selected(item: TreeItem, _col: int, selected: bool) -> void:
	if _syncing:
		return
	var m: Variant = item.get_metadata(0)
	if selected and m is Dictionary and str((m as Dictionary).get("type", "")) != "item":
		# a container row: focus it (strip), let the source react (active sub-layer, group selection)
		_syncing = true
		item.deselect(0)
		_syncing = false
		var mods := {"shift": Input.is_key_pressed(KEY_SHIFT), "cmd": Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_CTRL)}
		_set_focus(m, true)
		source.click(m, mods)
		return
	if not _pending_sel:
		_pending_sel = true
		_push_selection.call_deferred()


func _push_selection() -> void:
	_pending_sel = false
	var list: Array = []
	var it := tree.get_next_selected(null)
	while it != null:
		var m: Variant = it.get_metadata(0)
		if m is Dictionary and str((m as Dictionary).get("type", "")) == "item":
			list.append({"kind": m["kind"], "id": m["id"]})
		it = tree.get_next_selected(it)
	_syncing = true
	source.select_items(list, false)
	_syncing = false
	if list.size() == 1:
		source.focus_item(list[0])


## Select rows by entries [{kind, id}] as if clicked (tests, Play).
func select_entries(entries: Array) -> void:
	_syncing = true
	tree.deselect_all()
	for e: Variant in entries:
		var r: TreeItem = _rows.get(str((e as Dictionary).get("kind", "")) + ":" + str((e as Dictionary).get("id", "")))
		if r != null:
			r.select(0)
	_syncing = false
	_push_selection()


func _sync_selection() -> void:
	if _syncing or source == null or _rows.is_empty():
		return
	_syncing = true
	tree.deselect_all()
	var keys := source.selected_keys()
	var n := 0
	var first: TreeItem = null
	var first_key := ""
	for k: String in keys:
		var r: TreeItem = _rows.get(k)
		if r != null and n < 200:
			r.select(0)
			if first == null:
				first = r
				first_key = k
			n += 1
	_syncing = false
	# a selection made on the map: unfold the rows that hold the first selected item and scroll it into view
	if first != null and n <= 50 and _filter.is_empty():
		var p := first.get_parent()
		_fold_guard = true
		while p != null and p != tree.get_root():
			if p.collapsed:
				p.collapsed = false
				var pm: Variant = p.get_metadata(0)
				if pm is Dictionary:
					_collapsed[str((pm as Dictionary).get("key", ""))] = false
			p = p.get_parent()
		_fold_guard = false
		# integrate (wave 9, layersplay request): defer by row KEY — a rebuild before the deferred call frees the
		# TreeItem, and scroll_to_item(<freed item>) crashes the engine (signal 11)
		_scroll_to_key.call_deferred(first_key)


func _scroll_to_key(key: String) -> void:
	var it: Variant = _rows.get(key)
	if it != null and is_instance_valid(it) and it is TreeItem:
		tree.scroll_to_item(it as TreeItem, false)


func _on_mouse_selected(_pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_RIGHT or App.is_headless():
		return
	var it := tree.get_selected()
	if it == null:
		return
	var m: Variant = it.get_metadata(0)
	if not (m is Dictionary):
		return
	var entries := context_entries(m)
	if not entries.is_empty():
		UI.context_menu(self, entries)


## Context menu entries of a node (source + the outliner's own "Rename").
func context_entries(n: Dictionary) -> Array:
	var sel: Array = []
	var it := tree.get_next_selected(null)
	while it != null:
		var m: Variant = it.get_metadata(0)
		if m is Dictionary:
			sel.append(m)
		it = tree.get_next_selected(it)
	var out: Array = []
	if bool(n.get("editable", false)):
		out.append([I18n.t("Rename") + "  ⏎", "pencil", func() -> void: begin_rename(str(n.get("key", "")))])
	var extra: Array = source.context_menu(n, sel)
	if not out.is_empty() and not extra.is_empty():
		out.append(null)
	out.append_array(extra)
	return out

# ================================================================ rename (double click)

func _on_activated() -> void:
	var it := tree.get_selected()
	if it == null:
		return
	var m: Variant = it.get_metadata(0)
	if not (m is Dictionary):
		return
	if bool((m as Dictionary).get("editable", false)):
		begin_rename(str((m as Dictionary).get("key", "")))
	else:
		source.activate(m)


## Start editing the name of a row in place.
func begin_rename(key: String) -> void:
	var it: TreeItem = _keys.get(key)
	if it == null:
		return
	var n: Dictionary = it.get_metadata(0)
	it.set_text(0, str(n.get("raw_name", n.get("label", ""))))
	it.set_editable(0, true)
	tree.set_selected(it, 0)
	if not App.is_headless():
		tree.edit_selected(true)


func _on_edited() -> void:
	var it := tree.get_edited()
	if it == null:
		return
	it.set_editable(0, false)
	var n: Dictionary = it.get_metadata(0)
	var t := it.get_text(0).strip_edges()
	if t.is_empty() or t == str(n.get("raw_name", n.get("label", ""))) or not source.rename(n, t):
		_queue()


## Rename through the source directly (tests / scripts).
func rename_key(key: String, new_name: String) -> bool:
	var it: TreeItem = _keys.get(key)
	return it != null and source.rename(it.get_metadata(0), new_name)

# ================================================================ row buttons

func _on_button(item: TreeItem, _col: int, id: int, _mouse: int) -> void:
	var m: Variant = item.get_metadata(0)
	if not (m is Dictionary):
		return
	source.toggle(m, ["visible", "locked", "gm_only", "squad"][clampi(id, 0, 3)])


## Press a row button by key (tests).
func press_toggle(key: String, toggle: String) -> void:
	var it: TreeItem = _keys.get(key)
	if it != null:
		source.toggle(it.get_metadata(0), toggle)

# ================================================================ strip of the focused layer row

## Focus a frame / sub-layer / group row by key (shows its strip: opacity, options, actions).
func focus_key(key: String) -> void:
	_set_focus(_find_node(source.tree(), key), true)


func get_focus() -> Dictionary:
	return _focus


func _set_focus(n: Dictionary, animate: bool) -> void:
	_focus = n
	UI.clear(_strip_box)
	_opacity_slider = null
	_opacity_label = null
	var has := not n.is_empty() and str(n.get("type", "")) in ["frame", "sublayer", "group"]
	if has:
		var title := UI.hbox([UI.icon_rect(str(n.get("icon", "layers")), 14, AppTheme.MUTED), UI.label(str(n.get("raw_name", n.get("label", ""))), "Small")], 6)
		(title.get_child(1) as Label).clip_text = true
		(title.get_child(1) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		(title.get_child(1) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var acts := UI.hbox([], 2)
		for a: Variant in source.strip_actions(n):
			var ad: Dictionary = a
			var b := UI.icon_button(str(ad.get("icon", "")), str(ad.get("tooltip", "")), ad.get("call", Callable()), 15)
			if bool(ad.get("danger", false)):
				b.modulate = Color(1.0, 0.75, 0.75)
			acts.add_child(b)
		title.add_child(acts)
		_strip_box.add_child(title)
		if n.has("opacity") and Store.f(n["opacity"], -1.0) >= 0.0:
			var v := Store.f(n["opacity"], 1.0)
			_opacity_label = UI.label("%d %%" % roundi(v * 100.0), "Small")
			_opacity_label.custom_minimum_size.x = UI.s(40)
			_opacity_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_opacity_slider = UI.slider(0.0, 100.0, 1.0, v * 100.0)
			var key := str(n.get("key", ""))
			_opacity_slider.value_changed.connect(func(x: float) -> void:
				_opacity_label.text = "%d %%" % roundi(x)
				source.set_opacity(_focus_node(key), x / 100.0, false))
			_opacity_slider.drag_ended.connect(func(_changed: bool) -> void: source.set_opacity(_focus_node(key), _opacity_slider.value / 100.0, true))
			_strip_box.add_child(UI.hbox([UI.label(I18n.t("Opacity"), "Small"), _opacity_slider, _opacity_label], 6))
		for o: Variant in source.options(n):
			var od: Dictionary = o
			var ok_key := str(od.get("key", ""))
			var nkey := str(n.get("key", ""))
			var cb := UI.check(str(od.get("label", "")), bool(od.get("value", false)), func(on: bool) -> void: source.set_option(_focus_node(nkey), ok_key, on))
			cb.tooltip_text = str(od.get("tooltip", ""))
			_strip_box.add_child(cb)
	if animate:
		_strip.expanded = has
	else:
		_strip.set_expanded(has, false)


func _focus_node(key: String) -> Dictionary:
	if str(_focus.get("key", "")) == key:
		return _focus
	return _find_node(source.tree(), key)


## Opacity slider of the strip (null if the focused row has none) — tests drive it.
func opacity_slider() -> HSlider:
	return _opacity_slider

# ================================================================ drag and drop

func _drag_data(at_position: Vector2) -> Variant:
	var under := tree.get_item_at_position(at_position)
	if under == null:
		return null
	var nodes: Array = []
	var um: Variant = under.get_metadata(0)
	if not (um is Dictionary) or str((um as Dictionary).get("type", "")) in ["frame", "info"]:
		return null
	if str((um as Dictionary).get("type", "")) == "item":
		var it := tree.get_next_selected(null)
		while it != null:
			var m: Variant = it.get_metadata(0)
			if m is Dictionary and str((m as Dictionary).get("type", "")) == "item":
				nodes.append(m)
			it = tree.get_next_selected(it)
		if not nodes.has(um):
			nodes = [um]
	else:
		nodes = [um]
	var lbl := UI.label(str((nodes[0] as Dictionary).get("raw_name", (nodes[0] as Dictionary).get("label", ""))) + ("  +%d" % (nodes.size() - 1) if nodes.size() > 1 else ""), "Small")
	lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tree.set_drag_preview(UI.panel(UI.margin(lbl, 6), "Card"))
	tree.drop_mode_flags = Tree.DROP_MODE_INBETWEEN | Tree.DROP_MODE_ON_ITEM
	return {"outliner": get_instance_id(), "nodes": nodes}


func _drop_target(at_position: Vector2) -> Array:
	var it := tree.get_item_at_position(at_position)
	if it == null:
		return []
	var m: Variant = it.get_metadata(0)
	if not (m is Dictionary):
		return []
	var where := tree.get_drop_section_at_position(at_position)
	if where == -100:
		return []
	return [m, where]


func _can_drop(at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary) or int((data as Dictionary).get("outliner", 0)) != get_instance_id():
		return false
	var t := _drop_target(at_position)
	return not t.is_empty() and source.can_drop((data as Dictionary)["nodes"], t[0], int(t[1]))


func _drop(at_position: Vector2, data: Variant) -> void:
	tree.drop_mode_flags = Tree.DROP_MODE_DISABLED
	var t := _drop_target(at_position)
	if t.is_empty():
		return
	source.drop((data as Dictionary)["nodes"], t[0], int(t[1]))


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and tree != null:
		tree.drop_mode_flags = Tree.DROP_MODE_DISABLED
