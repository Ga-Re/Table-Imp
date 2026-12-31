class_name EdRail
extends PanelContainer
## The labelled tool rail on the left of the map editor and the scene editor.
##
##   var rail := EdRail.new().setup({
##       "accordion": true,                       # map editor: only one section open (animated); false = all rows shown
##       "top": [def, …],                         # rows above the sections (Select)
##       "groups": [{id, title, icon, tools: [def, …]}, …],
##       "footer": {title?, text, button?, icon, action: Callable},   # optional box at the bottom (muted text + button;
##                                                                    # without "button" a text-only box, e.g. the scene editor's)
##   })
##   def = {id, label (shown), tooltip, key (hint text, "" = none), icon}   — every text already translated
##   rail.tool_picked.connect(…)  ·  rail.group_opened.connect(…)  ·  rail.set_active(id)  ·  rail.open_group(gid)
##   rail.set_compact(true)        # icon strip (COMPACT_W) for narrow windows: labels, key hints and texts fold away
##
## Section headers are small capitals (the accordion's are flat buttons with a chevron, the flat rail's plain labels);
## a row is a "Tool" variation toggle button (icon + label) with its key hint on the right — the active row shows the
## variation's pressed look. Nothing here hard-codes colours: the theme variations dress the rail in every design.

signal tool_picked(id: String)
signal group_opened(id: String)

const FULL_W := 176.0       # minimum width with labels (grows with the widest row)
const COMPACT_W := 52.0

var accordion := true
## tool id -> row Button; group id -> Collapsible (accordion) / header (Button in the accordion, Label otherwise)
var buttons: Dictionary = {}
var folds: Dictionary = {}
var heads: Dictionary = {}
var footer: PanelContainer
var footer_button: Button

var _defs: Dictionary = {}           # tool id -> def
var _groups: Array = []
var _keys: Dictionary = {}           # tool id -> key hint Label
var _head_titles: Dictionary = {}    # group id -> title text
var _footer_text: Label
var _footer_title: HBoxContainer
var _footer_def: Dictionary = {}
var _seps: Array[Control] = []       # flat rail: separators shown between the sections in the icon strip
var _group := ButtonGroup.new()
var _open := ""
var _active := ""
var _compact := false
var _full_w := 0.0
var _scroll: ScrollContainer
var _col: VBoxContainer
var _rows: VBoxContainer
var _fold_level := 0                 # P8: 1 = the footer's text folded away, 2 = a text-only footer hidden (short window)
var _footer_full_h := 0.0
var _footer_small_h := 0.0
var _fit_queued := false


func setup(opts: Dictionary) -> EdRail:
	accordion = bool(opts.get("accordion", true))
	_groups = opts.get("groups", [])
	theme_type_variation = "Sidebar"
	var box := UI.vbox([], 2)
	box.name = "Rows"
	for def: Dictionary in opts.get("top", []):
		box.add_child(_row(def))
	if not (opts.get("top", []) as Array).is_empty():
		box.add_child(UI.sep())
	for g: Dictionary in _groups:
		var gid := str(g["id"])
		var inner := UI.vbox([], 2)
		for def: Dictionary in g.get("tools", []):
			inner.add_child(_row(def))
		_head_titles[gid] = str(g.get("title", ""))
		if accordion:
			var head := Button.new()
			head.name = "Head_" + gid
			head.theme_type_variation = "Flat"
			head.focus_mode = Control.FOCUS_NONE
			head.alignment = HORIZONTAL_ALIGNMENT_LEFT
			head.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			head.custom_minimum_size.y = UI.s(30)
			head.add_theme_font_size_override("font_size", UI.s(11))
			head.tooltip_text = str(g.get("title", ""))
			head.pressed.connect(func() -> void: group_opened.emit(gid))
			heads[gid] = head
			var fold := UI.collapsible(inner, false)
			fold.name = "Fold_" + gid
			folds[gid] = fold
			box.add_child(head)
			box.add_child(fold)
		else:
			var sep := UI.sep()
			sep.visible = false
			_seps.append(sep)
			box.add_child(sep)
			var title := UI.label(str(g.get("title", "")).to_upper(), "Small")
			title.name = "Head_" + gid
			title.add_theme_color_override("font_color", AppTheme.MUTED)
			var tm := UI.margin(title, 0, 8, 2)
			tm.name = "HeadBox_" + gid
			heads[gid] = title
			box.add_child(tm)
			box.add_child(inner)
	var sc := UI.scroll(box)
	sc.name = "RailScroll"
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO   # P8: rows that do not fit show a scrollbar (never hidden)
	_scroll = sc
	_rows = box
	sc.size_flags_horizontal = Control.SIZE_FILL
	var col := UI.vbox([sc], 6)
	_col = col
	_footer_def = opts.get("footer", {})
	if not _footer_def.is_empty():
		var parts: Array = []
		# optional title line (scene editor: "The map is fixed") — icon + small heading
		if not str(_footer_def.get("title", "")).is_empty():
			_footer_title = UI.hbox([UI.icon_rect(str(_footer_def.get("icon", "lock")), 14, AppTheme.MUTED), UI.label(str(_footer_def["title"]), "Small")], 6)
			_footer_title.name = "RailFooterTitle"
			parts.append(_footer_title)
		_footer_text = UI.muted(str(_footer_def.get("text", "")), true)
		_footer_text.theme_type_variation = "Small"
		_footer_text.add_theme_color_override("font_color", AppTheme.MUTED)
		parts.append(_footer_text)
		if not str(_footer_def.get("button", "")).is_empty():
			footer_button = UI.button(str(_footer_def.get("button", "")), str(_footer_def.get("icon", "")), _footer_def.get("action", Callable()), "", str(_footer_def.get("text", "")))
			footer_button.name = "RailFooterButton"
			footer_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			# The dock measures the full footer label. Compact mode removes the text.
			footer_button.clip_text = false
			parts.append(footer_button)
		footer = UI.panel(UI.margin(UI.vbox(parts, 6), 8), "Inset")
		footer.name = "RailFooter"
		footer.tooltip_text = str(_footer_def.get("text", ""))
		col.add_child(footer)
	add_child(col)
	_sync_heads()
	_apply_compact()
	col.resized.connect(_queue_fit)
	box.minimum_size_changed.connect(_queue_fit)
	if footer != null:
		footer.resized.connect(_queue_fit)
	return self


func _row(def: Dictionary) -> Button:
	var id := str(def["id"])
	_defs[id] = def
	var b := Button.new()
	b.name = "Tool_" + id
	b.theme_type_variation = "Tool"
	b.toggle_mode = true
	b.button_group = _group
	b.focus_mode = Control.FOCUS_NONE
	b.icon = UI.icon(str(def.get("icon", "circle")), 18)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.tooltip_text = str(def.get("tooltip", def.get("label", id)))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.pressed.connect(func() -> void: tool_picked.emit(id))
	var key := UI.label(str(def.get("key", "")), "Small")
	key.name = "Key"
	key.add_theme_color_override("font_color", AppTheme.FAINT)
	key.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	b.add_child(key)
	key.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	key.offset_left = -UI.s(28)
	key.offset_right = -UI.s(8)
	_keys[id] = key
	buttons[id] = b
	return b


## The user assigned another key to this tool.
func set_key(id: String, text: String) -> void:
	(_defs[id] as Dictionary)["key"] = text
	(_keys[id] as Label).text = text
	(_keys[id] as Label).visible = not _compact and not text.is_empty()
	_measure.call_deferred()


## Marks the row of `id` as the active tool (no row when the tool is not on the rail).
func set_active(id: String) -> void:
	_active = id
	for k: String in buttons:
		(buttons[k] as Button).set_pressed_no_signal(k == id)


func active() -> String:
	return _active


## Accordion: unfold section `gid` (animated) and fold the others. No-op on a flat rail.
func open_group(gid: String, animate: bool = true) -> void:
	if not accordion or not folds.has(gid):
		return
	_open = gid
	for k: String in folds:
		(folds[k] as Collapsible).set_expanded(k == gid, animate)
	_sync_heads()


func open_group_id() -> String:
	return _open


## Icon strip (true) or labelled rail (false).
func set_compact(on: bool) -> void:
	if on == _compact:
		return
	_compact = on
	_apply_compact()


func is_compact() -> bool:
	return _compact


## Width of the labelled rail (the host decides with it whether the strip is needed).
func full_width() -> float:
	return maxf(UI.s(FULL_W), _full_w)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and not buttons.is_empty():
		_measure.call_deferred()


## The widest labelled row decides the rail width (German labels, big fonts of a design).
func _measure() -> void:
	if not is_inside_tree():
		return
	var w := 0.0
	for id: String in buttons:
		var b := buttons[id] as Button
		var keep := b.text
		b.text = str((_defs[id] as Dictionary).get("label", ""))
		var need := b.get_minimum_size().x + (_keys[id] as Label).get_minimum_size().x + UI.s(14)
		b.text = keep
		w = maxf(w, need)
	for gid: String in heads:
		if heads[gid] is Button:
			w = maxf(w, (heads[gid] as Button).get_minimum_size().x + UI.s(8))
	_full_w = ceilf(w + UI.s(12))
	if not _compact:
		custom_minimum_size.x = full_width()


func _apply_compact() -> void:
	for id: String in buttons:
		var b := buttons[id] as Button
		b.text = "" if _compact else str((_defs[id] as Dictionary).get("label", ""))
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER if _compact else HORIZONTAL_ALIGNMENT_LEFT
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if _compact else HORIZONTAL_ALIGNMENT_LEFT
		(_keys[id] as Label).visible = not _compact and not str((_defs[id] as Dictionary).get("key", "")).is_empty()
	if not accordion:
		for gid: String in heads:
			var box := (heads[gid] as Control).get_parent() as Control
			if box != null:
				box.visible = not _compact
		for s in _seps:
			s.visible = _compact
	if _footer_text != null:
		if _footer_title != null:
			_footer_title.visible = not _compact
		if footer_button != null:
			footer_button.text = "" if _compact else str(_footer_def.get("button", ""))
			footer_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if _compact else HORIZONTAL_ALIGNMENT_LEFT
			footer_button.icon = UI.icon(str(_footer_def.get("icon", "film")), 16)
		_apply_fold()   # the text (and a text-only box: nothing to show in the icon strip) by compact + fold level
	_sync_heads()
	custom_minimum_size.x = UI.s(COMPACT_W) if _compact else full_width()
	if not _compact:
		_measure.call_deferred()
		if is_inside_tree():
			_queue_fit()


## P8: at a small window height the rows must stay reachable — when they do not fit above the footer, the footer's
## text folds away (its title / button stay, the text is in the tooltip); a text-only footer that still leaves too
## little room is hidden. Both come back once there is room again. Rows that still do not fit show the scrollbar.
func footer_folded() -> bool:
	return _fold_level > 0


## 0 = the whole footer, 1 = its text folded away, 2 = a text-only footer hidden.
func footer_fold_level() -> int:
	return _fold_level


func _queue_fit() -> void:
	if _fit_queued or footer == null or _footer_text == null:
		return
	_fit_queued = true
	_fit_footer.call_deferred()


## The footer is laid out at its real width (a wrapping text at width 0 is very tall).
func _footer_settled() -> bool:
	return footer.visible and footer.size.y > 0.0 and footer.size.y <= footer.get_combined_minimum_size().y + 1.0 \
		and (not _footer_text.visible or _footer_text.size.x >= UI.s(40))


func _fit_footer() -> void:
	_fit_queued = false
	if not is_inside_tree() or _col == null or _rows == null or footer == null or _compact:
		return
	if _footer_settled():
		if _fold_level == 0:
			_footer_full_h = footer.size.y
		elif _fold_level == 1:
			_footer_small_h = footer.size.y
	if _footer_full_h <= 0.0:
		return
	# the column's height does not change with the fold: no back and forth
	var need := _rows.get_combined_minimum_size().y
	var sep := float(_col.get_theme_constant("separation"))
	var level := 0
	if _col.size.y - sep - _footer_full_h + 0.5 < need:
		level = 1
		if footer_button == null and _footer_small_h > 0.0 and _col.size.y - sep - _footer_small_h + 0.5 < need:
			level = 2
	if level != _fold_level:
		_fold_level = level
		_apply_fold()


func _apply_fold() -> void:
	if _footer_text == null:
		return
	_footer_text.visible = not _compact and _fold_level == 0
	if footer_button == null and footer != null:
		footer.visible = not _compact and _fold_level < 2


func _sync_heads() -> void:
	if not accordion:
		return
	for g: Dictionary in _groups:
		var gid := str(g["id"])
		var head := heads.get(gid) as Button
		if head == null:
			continue
		var on := gid == _open
		if _compact:
			head.text = ""
			head.icon = UI.icon(str(g.get("icon", "folder")), 18, AppTheme.ACCENT if on else AppTheme.MUTED)
			head.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		else:
			head.text = str(_head_titles.get(gid, "")).to_upper()
			head.icon = UI.icon("chevron-down" if on else "chevron-right", 14, AppTheme.ACCENT if on else AppTheme.MUTED)
			head.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		head.add_theme_color_override("font_color", AppTheme.TEXT if on else AppTheme.MUTED)
