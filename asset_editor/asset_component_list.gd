class_name AssetComponentList
extends VBoxContainer
## Left panel of the asset editor: the "Add" block palette (image, light, sound, particles, light
## blocker, sound blocker — click to add at the origin, drag onto the canvas to place) and the
## components of the asset as a layer list (top row = drawn in front). Eye / lock / switch buttons,
## multi-selection, inline rename (double click), drag & drop to change the z order, right click for
## the context menu.
##
## The layer list is FLAT on purpose (z order = list order, no groups): no row has children, so
## there is nothing to expand or collapse (fix-input campaign #3 does not apply to this Tree).

signal add_requested(type: String)
signal context_requested(id: String)
## The switch button of a row was clicked: toggle that switch in the preview.
signal switch_toggle_requested(switch_id: String)

const BTN_EYE := 0
const BTN_LOCK := 1
const BTN_SWITCH := 2

var session: AssetSession
var tree: Tree
## Preview state of a switch id -> bool (set by the view: AssetCanvas.get_preview_switch).
var preview_state: Callable
## The block buttons by component type (tests, screenshots).
var blocks: Dictionary = {}

var _empty: Label
var _sig := ""
var _syncing := false
var _sel_queued := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	# ---- block palette: every component type as a visible, draggable block
	# short names two per row, the (long) blocker names on a full row each
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UI.s(4))
	grid.add_theme_constant_override("v_separation", UI.s(4))
	var head := UI.label(tr("ADD – click or drag onto the canvas"), "Small")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.custom_minimum_size.x = UI.s(60)
	var rows: Array = [head, grid]
	for t in AssetDoc.TYPES:
		if AssetDoc.SHAPE_TYPES.has(t):
			rows.append(_block(t))
		else:
			grid.add_child(_block(t))
	add_child(UI.vbox(rows, 4))
	add_child(UI.hbox([UI.label(tr("COMPONENTS"), "Small")], 6))

	tree = Tree.new()
	tree.hide_root = true
	tree.columns = 1
	tree.select_mode = Tree.SELECT_MULTI
	tree.allow_rmb_select = true
	tree.allow_reselect = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size = UI.sv(200, 120)
	tree.add_theme_constant_override("v_separation", UI.s(5))
	tree.multi_selected.connect(_on_multi_selected)
	tree.item_activated.connect(begin_rename)
	tree.item_edited.connect(_on_edited)
	tree.button_clicked.connect(_on_button)
	tree.item_mouse_selected.connect(_on_mouse_selected)
	tree.empty_clicked.connect(_on_empty_clicked)
	tree.set_drag_forwarding(_get_drag, _can_drop, _drop)
	add_child(tree)

	_empty = UI.muted(tr("No components yet.\nAdd an image, a light or a sound – or drag something from the palette onto the canvas."), true)
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UI.s(14))
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tree.add_child(_empty)
	add_child(UI.muted(tr("Top = front. Drag to reorder, double-click to rename."), true))


func set_session(s: AssetSession) -> void:
	if session != null:
		session.changed.disconnect(_on_changed)
		session.selection_changed.disconnect(_sync_selection)
	session = s
	_sig = "<none>"                      # never a real signature: the list is built anew (an empty asset's is "")
	if session != null:
		session.changed.connect(_on_changed)
		session.selection_changed.connect(_sync_selection)
	refresh()


func _block(type: String) -> Button:
	var b := Button.new()
	b.text = AssetDoc.type_label(type)
	b.icon = UI.icon(str(AssetDoc.TYPE_ICONS[type]), 16, Store.color(AssetDoc.TYPE_COLORS[type]))
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.x = UI.s(60)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = "%s\n%s\n%s" % [AssetDoc.add_label(type), AssetDoc.type_hint(type), tr("Click: add at the origin · drag onto the canvas: place it there")]
	b.pressed.connect(func() -> void: add_requested.emit(type))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		if session == null:
			return null
		var l := UI.label(AssetDoc.type_label(type))
		b.set_drag_preview(UI.panel(UI.hbox([UI.icon_rect(str(AssetDoc.TYPE_ICONS[type]), 16, Store.color(AssetDoc.TYPE_COLORS[type])), l], 6), "Toast"))
		return {"type": "asset_block", "block": type}, Callable(), Callable())
	blocks[type] = b
	return b


func _on_changed(_structural: bool, _ids: PackedStringArray) -> void:
	refresh()


func _signature() -> String:
	var parts := PackedStringArray()
	for c: Dictionary in session.components():
		var sw := MapComposite.component_switch(session.doc, c)
		parts.append("%s|%s|%s|%s|%s|%s|%s" % [c["id"], c["type"], c.get("name", ""), c.get("visible", true), c.get("locked", false), sw, _switch_on(sw)])
	for d in AssetDoc.switch_defs(session.doc):
		parts.append("%s=%s:%s" % [d["id"], d["label"], d["icon"]])
	return ";".join(parts)


func _switch_on(id: String) -> bool:
	if id.is_empty():
		return true
	return bool(preview_state.call(id)) if preview_state.is_valid() else true


func refresh() -> void:
	if session == null:
		tree.clear()
		return
	var sig := _signature()
	if sig == _sig and tree.get_root() != null:
		return
	_sig = sig
	_syncing = true
	tree.clear()
	var root := tree.create_item()
	var comps := session.components()
	for i in range(comps.size() - 1, -1, -1):
		var c: Dictionary = comps[i]
		var type := str(c["type"])
		var visible := bool(c.get("visible", true))
		var locked := bool(c.get("locked", false))
		var it := tree.create_item(root)
		it.set_metadata(0, str(c["id"]))
		it.set_auto_translate_mode(0, Node.AUTO_TRANSLATE_MODE_DISABLED)
		it.set_text(0, str(c.get("name", "")))
		it.set_icon(0, UI.icon(str(AssetDoc.TYPE_ICONS.get(type, "circle")), 16, Store.color(AssetDoc.TYPE_COLORS.get(type, "#ffffff"))))
		var tip := "%s · %s" % [AssetDoc.type_label(type), _describe(c)]
		var swl := MapComposite.component_switch(session.doc, c)
		if not swl.is_empty():
			tip += "\n" + tr("Switch: %s") % AssetDoc.switch_label(session.doc, swl)
		it.set_tooltip_text(0, tip)
		if not visible:
			it.set_custom_color(0, AppTheme.FAINT)
		var sw := MapComposite.component_switch(session.doc, c)
		if not sw.is_empty():
			var on := _switch_on(sw)
			var label := AssetDoc.switch_label(session.doc, sw)
			var sw_icon := "flame"
			for d in AssetDoc.switch_defs(session.doc):
				if str(d["id"]) == sw:
					sw_icon = str(d["icon"])
			var sw_tip := (tr("Switch “%s” – on in the preview (click: off)") if on else tr("Switch “%s” – off in the preview (click: on)")) % label
			it.add_button(0, UI.icon(sw_icon, 15, AppTheme.ACCENT if on else AppTheme.FAINT), BTN_SWITCH, false, sw_tip)
			it.set_meta("switch", sw)
		it.add_button(0, UI.icon("eye" if visible else "eye-off", 15, AppTheme.MUTED if visible else AppTheme.FAINT), BTN_EYE, false, tr("Hide") if visible else tr("Show"))
		it.add_button(0, UI.icon("lock" if locked else "lock-open", 15, AppTheme.WARNING if locked else AppTheme.FAINT), BTN_LOCK, false, tr("Unlock") if locked else tr("Lock (cannot be clicked on the canvas)"))
	_empty.visible = comps.is_empty()
	_syncing = false
	_sync_selection()


func _describe(c: Dictionary) -> String:
	match str(c["type"]):
		"sprite":
			var it := Library.get_item(str(c["sprite"].get("asset_id", "")))
			return str(it.get("name", tr("no image"))) if not it.is_empty() else tr("no image")
		"light":
			return tr("bright %s / dim %s cells") % [AssetDoc.format_cells(Store.f(c["light"].get("bright", 0))), AssetDoc.format_cells(Store.f(c["light"].get("dim", 0)))]
		"sound":
			var it := Library.get_item(str(c["sound"].get("asset_id", "")))
			return tr("%s, radius %s cells") % [str(it.get("name", tr("no sound"))) if not it.is_empty() else tr("no sound"), AssetDoc.format_cells(Store.f(c["sound"].get("radius", 0)))]
		"particles":
			return AssetDoc.particle_label(str(c["particles"].get("preset", "")))
		"occluder", "sound_blocker":
			return tr("%d points") % (c[str(c["type"])].get("points", []) as Array).size()
	return ""


func _item_for(id: String) -> TreeItem:
	var root := tree.get_root()
	if root == null:
		return null
	for it in root.get_children():
		if str(it.get_metadata(0)) == id:
			return it
	return null


func _sync_selection() -> void:
	var root := tree.get_root()
	if root == null or session == null:
		return
	_syncing = true
	for it in root.get_children():
		var want := session.selection.has(str(it.get_metadata(0)))
		if want and not it.is_selected(0):
			it.select(0)
		elif not want and it.is_selected(0):
			it.deselect(0)
	_syncing = false


func _on_multi_selected(_item: TreeItem, _column: int, _selected: bool) -> void:
	if _syncing or _sel_queued:
		return
	_sel_queued = true
	_push_selection.call_deferred()


func _push_selection() -> void:
	_sel_queued = false
	var root := tree.get_root()
	if root == null or session == null:
		return
	var ids: Array = []
	for it in root.get_children():
		if it.is_selected(0):
			ids.append(str(it.get_metadata(0)))
	session.select(ids)


func _on_empty_clicked(_pos: Vector2, _button: int) -> void:
	if session != null:
		session.clear_selection()


func _on_mouse_selected(_pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_RIGHT:
		return
	var it := tree.get_item_at_position(tree.get_local_mouse_position())
	if it == null:
		return
	var id := str(it.get_metadata(0))
	if not session.selection.has(id):
		session.select([id])
	context_requested.emit(id)


func _on_button(item: TreeItem, _column: int, id: int, mouse_button: int) -> void:
	if mouse_button != MOUSE_BUTTON_LEFT:
		return
	var cid := str(item.get_metadata(0))
	var c := session.find(cid)
	if id == BTN_SWITCH:
		switch_toggle_requested.emit(MapComposite.component_switch(session.doc, c))
	elif id == BTN_EYE:
		session.set_visible(cid, not bool(c.get("visible", true)))
	elif id == BTN_LOCK:
		session.set_locked(cid, not bool(c.get("locked", false)))

# ---- rename

## Start inline renaming of the selected row.
func begin_rename() -> void:
	var it := tree.get_selected()
	if it == null and session != null and session.selection.size() == 1:
		it = _item_for(session.selection[0])
	if it == null:
		return
	it.set_editable(0, true)
	tree.set_selected(it, 0)
	tree.edit_selected(true)


func _on_edited() -> void:
	var it := tree.get_edited()
	if it == null:
		return
	it.set_editable(0, false)
	var id := str(it.get_metadata(0))
	var text := it.get_text(0).strip_edges()
	if text.is_empty():
		it.set_text(0, str(session.find(id).get("name", "")))
	else:
		session.rename_component(id, text)

# ---- drag & drop reorder

func _get_drag(at: Vector2) -> Variant:
	var it := tree.get_item_at_position(at)
	if it == null or session == null:
		return null
	var id := str(it.get_metadata(0))
	var ids: Array = Array(session.selection) if session.selection.has(id) else [id]
	var l := UI.label(it.get_text(0) if ids.size() == 1 else tr("%d components") % ids.size())
	tree.set_drag_preview(UI.panel(l, "Toast"))
	return {"type": "asset_components", "ids": ids, "source": get_instance_id()}


func _can_drop(at: Vector2, data: Variant) -> bool:
	var ok: bool = data is Dictionary and (data as Dictionary).get("type") == "asset_components" and data.get("source") == get_instance_id()
	tree.drop_mode_flags = Tree.DROP_MODE_INBETWEEN if ok else Tree.DROP_MODE_DISABLED
	return ok and (tree.get_item_at_position(at) != null or true)


func _drop(at: Vector2, data: Variant) -> void:
	tree.drop_mode_flags = Tree.DROP_MODE_DISABLED
	var root := tree.get_root()
	if root == null:
		return
	var ids: Array = data["ids"]
	var rows := root.get_children()
	var target := tree.get_item_at_position(at)
	var display_index := rows.size()
	if target != null:
		display_index = rows.find(target)
		if tree.get_drop_section_at_position(at) > 0:
			display_index += 1
	session.move_components(ids, drop_index(session.components(), ids, display_index))


## Document index for move_components() when dropping before display row `display_index`
## (the list shows the components reversed: top row = last component).
static func drop_index(comps: Array, ids: Array, display_index: int) -> int:
	var rest_before := 0
	var rest_total := 0
	var n := comps.size()
	for d in n:
		var c: Dictionary = comps[n - 1 - d]
		if ids.has(str(c["id"])):
			continue
		rest_total += 1
		if d < display_index:
			rest_before += 1
	return rest_total - rest_before
