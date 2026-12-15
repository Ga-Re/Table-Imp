class_name NotesTree
extends Control
## Folder tree of the notes view: custom drawn and virtualised (only visible rows are drawn), with
## animated expand / collapse, drag & drop targets and keyboard navigation.
##
## The owner supplies the rows in display (pre-)order through set_nodes():
##   {key: String, parent: String ("" = top level), depth: int, label: String, icon: String,
##    count: int (-1 = none), kind: String ("all" | "inbox" | "scope" | "folder" | …),
##    droppable: bool, draggable: bool, header: bool (small caption row, not selectable),
##    badge: int (> 0 = highlighted row: accent icon + count pill, e.g. new notes in the inbox)}
##
## Drag data understood / produced (plain dictionaries):
##   {type = "dmc_notes", ids = [...]}                 notes dragged from NotesList
##   {type = "dmc_note_folder", key = <row key>}       a folder row dragged inside the tree

signal selected(key: String)
signal context_requested(key: String)
## The user expanded / collapsed a row.
signal toggled(key: String, expanded: bool)
signal notes_dropped(ids: Array, key: String)
signal folder_dropped(from_key: String, to_key: String)
signal rename_requested(key: String)
signal delete_requested(key: String)

const ROW_H := 28.0
const HEADER_H := 26.0
const INDENT := 14.0
const DURATION := 0.18

var _nodes: Array[Dictionary] = []
var _index: Dictionary = {}              # key -> index in _nodes
var _has_children: Dictionary = {}       # key -> true
var _collapsed: Dictionary = {}          # key -> true
var _anim: Dictionary = {}               # key -> 0..1 (running fold animation of the row's children)
var _tweens: Dictionary = {}             # key -> Tween
var _y: PackedFloat32Array = PackedFloat32Array()        # top of every row (content space)
var _f: PackedFloat32Array = PackedFloat32Array()        # visible fraction of every row (0..1)
var _total := 0.0
var _selected := ""
var _hover := -1
var _drop := -1
var _bar: VScrollBar
var _lines: Dictionary = {}


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = UI.sv(120, 120)
	_bar = VScrollBar.new()
	_bar.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_bar.step = 1.0
	_bar.value_changed.connect(func(_v: float) -> void: queue_redraw())
	add_child(_bar)
	resized.connect(func() -> void:
		_lines.clear()
		_update_bar())
	mouse_exited.connect(func() -> void:
		_hover = -1
		_drop = -1
		queue_redraw())

# ================================================================ data

func set_nodes(nodes: Array[Dictionary]) -> void:
	_nodes = nodes
	_index.clear()
	_has_children.clear()
	for i in nodes.size():
		_index[str(nodes[i]["key"])] = i
		var parent := str(nodes[i].get("parent", ""))
		if not parent.is_empty():
			_has_children[parent] = true
	_lines.clear()
	_hover = -1
	_drop = -1
	_layout()


func node_count() -> int:
	return _nodes.size()


func has_node_key(key: String) -> bool:
	return _index.has(key)


func get_node_data(key: String) -> Dictionary:
	return _nodes[_index[key]] if _index.has(key) else {}


func get_selected() -> String:
	return _selected


## Select a row (no signal). Collapsed ancestors are expanded so the row is visible.
func set_selected(key: String, reveal: bool = true) -> void:
	_selected = key
	if reveal and _index.has(key):
		var parent := str(_nodes[_index[key]].get("parent", ""))
		while not parent.is_empty() and _index.has(parent):
			if _collapsed.has(parent):
				set_expanded(parent, true, false)
			parent = str(_nodes[_index[parent]].get("parent", ""))
		_ensure_visible(_index[key])
	queue_redraw()


func is_expanded(key: String) -> bool:
	return not _collapsed.has(key)


## Keys of all collapsed rows (to persist).
func collapsed_keys() -> Array:
	return _collapsed.keys()


func set_collapsed_keys(keys: Array) -> void:
	_collapsed.clear()
	for k in keys:
		_collapsed[str(k)] = true
	_anim.clear()
	_layout()


func set_expanded(key: String, on: bool, animate: bool = true) -> void:
	if on == is_expanded(key):
		return
	if on:
		_collapsed.erase(key)
	else:
		_collapsed[key] = true
	if _tweens.has(key) and (_tweens[key] as Tween).is_valid():
		(_tweens[key] as Tween).kill()
	_tweens.erase(key)
	var target := 1.0 if on else 0.0
	if not animate or not is_inside_tree() or not is_visible_in_tree() or DisplayServer.get_name() == "headless":
		_anim.erase(key)
		_layout()
		return
	var from := float(_anim.get(key, 0.0 if on else 1.0))
	_anim[key] = from
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float) -> void:
		_anim[key] = v
		_layout(), from, target, DURATION)
	tw.finished.connect(func() -> void:
		_anim.erase(key)
		_tweens.erase(key)
		_layout())
	_tweens[key] = tw


## Height of all rows in the current fold state (pixels).
func content_height() -> float:
	return _total

# ================================================================ layout

func _row_h(i: int) -> float:
	return float(UI.s(HEADER_H if _nodes[i].get("header", false) else ROW_H))


## Fraction (0..1) of a row's children that is unfolded right now.
func _open(key: String) -> float:
	if _anim.has(key):
		return float(_anim[key])
	return 0.0 if _collapsed.has(key) else 1.0


func _layout() -> void:
	var n := _nodes.size()
	_y.resize(n)
	_f.resize(n)
	var y := 0.0
	# pre-order: the fraction of a row = product of the open fractions of its ancestors
	var frac := {"": 1.0}
	for i in n:
		var node := _nodes[i]
		var f := float(frac.get(str(node.get("parent", "")), 1.0))
		_y[i] = y
		_f[i] = f
		y += _row_h(i) * f
		frac[str(node["key"])] = f * _open(str(node["key"]))
	_total = y
	_update_bar()


func _update_bar() -> void:
	_bar.max_value = maxf(_total, size.y)
	_bar.page = size.y
	_bar.visible = _total > size.y + 0.5
	_bar.value = clampf(_bar.value, 0.0, maxf(0.0, _total - size.y))
	queue_redraw()


func _ensure_visible(i: int) -> void:
	if i < 0 or i >= _y.size():
		return
	var top := _y[i]
	var h := _row_h(i)
	if top < _bar.value:
		_bar.value = top
	elif top + h > _bar.value + size.y:
		_bar.value = top + h - size.y


## Index of the row at a local y position (-1 = none). Binary search over the row tops.
func _index_at(py: float) -> int:
	var y := py + _bar.value
	if _nodes.is_empty() or y < 0.0 or y >= _total:
		return -1
	var lo := 0
	var hi := _nodes.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if _y[mid] <= y:
			lo = mid
		else:
			hi = mid - 1
	# rows folded to nothing share their top with the next visible row: take the last one that has height
	while lo > 0 and _f[lo] <= 0.001:
		lo -= 1
	return lo


func _chevron_x(i: int) -> float:
	return float(UI.s(6 + INDENT * int(_nodes[i].get("depth", 0))))

# ================================================================ input

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _index_at(event.position.y)
		if h != _hover:
			_hover = h
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_bar.value -= UI.s(ROW_H) * 1.5
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_bar.value += UI.s(ROW_H) * 1.5
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			grab_focus()
			var i := _index_at(mb.position.y)
			if i < 0 or _nodes[i].get("header", false):
				return
			var key := str(_nodes[i]["key"])
			var on_chevron := _has_children.has(key) and mb.position.x >= _chevron_x(i) - UI.s(4) and mb.position.x < _chevron_x(i) + UI.s(18)
			if mb.button_index == MOUSE_BUTTON_LEFT and (on_chevron or (mb.double_click and _has_children.has(key))):
				set_expanded(key, not is_expanded(key))
				toggled.emit(key, is_expanded(key))
				accept_event()
				if on_chevron:
					return
			if key != _selected:
				_selected = key
				queue_redraw()
				selected.emit(key)
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				context_requested.emit(key)
			accept_event()
	elif event is InputEventPanGesture:
		_bar.value += (event as InputEventPanGesture).delta.y * UI.s(ROW_H) * 0.6
		accept_event()
	elif event is InputEventKey and event.pressed:
		_key_input(event as InputEventKey)


func _key_input(k: InputEventKey) -> void:
	var cur: int = _index.get(_selected, -1)
	match k.keycode:
		KEY_DOWN, KEY_UP:
			var step := 1 if k.keycode == KEY_DOWN else -1
			var i := cur + step
			while i >= 0 and i < _nodes.size() and (_f[i] < 0.999 or _nodes[i].get("header", false)):
				i += step
			if i >= 0 and i < _nodes.size():
				_selected = str(_nodes[i]["key"])
				_ensure_visible(i)
				queue_redraw()
				selected.emit(_selected)
			accept_event()
		KEY_RIGHT:
			if cur >= 0 and _has_children.has(_selected) and not is_expanded(_selected):
				set_expanded(_selected, true)
				toggled.emit(_selected, true)
			accept_event()
		KEY_LEFT:
			if cur >= 0 and _has_children.has(_selected) and is_expanded(_selected):
				set_expanded(_selected, false)
				toggled.emit(_selected, false)
			elif cur >= 0:
				var parent := str(_nodes[cur].get("parent", ""))
				if _index.has(parent) and not _nodes[_index[parent]].get("header", false):
					_selected = parent
					_ensure_visible(_index[parent])
					queue_redraw()
					selected.emit(_selected)
			accept_event()
		KEY_F2, KEY_ENTER, KEY_KP_ENTER:
			if cur >= 0:
				rename_requested.emit(_selected)
				accept_event()
		KEY_DELETE, KEY_BACKSPACE:
			if cur >= 0 and (k.keycode == KEY_DELETE or k.meta_pressed or k.ctrl_pressed):
				delete_requested.emit(_selected)
				accept_event()

# ================================================================ drag & drop

func _get_drag_data(at: Vector2) -> Variant:
	var i := _index_at(at.y)
	if i < 0 or not _nodes[i].get("draggable", false):
		return null
	var l := UI.label(str(_nodes[i]["label"]))
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var p := UI.panel(UI.hbox([UI.icon_rect("folder", 15, AppTheme.ACCENT), l], 6), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE3, 6, AppTheme.BORDER, 1, 8, 4))
	if get_viewport() != null and get_viewport().gui_is_dragging():
		set_drag_preview(p)
	else:
		p.free()
	return {"type": "dmc_note_folder", "key": str(_nodes[i]["key"])}


func _drop_target(at: Vector2, data: Variant) -> int:
	if not (data is Dictionary):
		return -1
	var type := str((data as Dictionary).get("type", ""))
	if type != "dmc_notes" and type != "dmc_note_folder":
		return -1
	var i := _index_at(at.y)
	if i < 0 or not _nodes[i].get("droppable", false):
		return -1
	if type == "dmc_note_folder":
		var from := str(data.get("key", ""))
		var to := str(_nodes[i]["key"])
		# not onto itself, its own parent (no change) or one of its descendants
		if from == to or str(get_node_data(from).get("parent", "")) == to:
			return -1
		var p := to
		while not p.is_empty() and _index.has(p):
			if p == from:
				return -1
			p = str(_nodes[_index[p]].get("parent", ""))
	return i


func _can_drop_data(at: Vector2, data: Variant) -> bool:
	var i := _drop_target(at, data)
	if i != _drop:
		_drop = i
		queue_redraw()
	return i >= 0


func _drop_data(at: Vector2, data: Variant) -> void:
	var i := _drop_target(at, data)
	_drop = -1
	queue_redraw()
	if i < 0:
		return
	var key := str(_nodes[i]["key"])
	if str(data.get("type", "")) == "dmc_notes":
		notes_dropped.emit((data.get("ids", []) as Array).duplicate(), key)
	else:
		folder_dropped.emit(str(data.get("key", "")), key)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and _drop >= 0:
		_drop = -1
		queue_redraw()

# ================================================================ drawing

func _line(key: String, text: String, font: Font, font_size: int, width: float) -> TextLine:
	if _lines.has(key):
		return _lines[key]
	var tl := TextLine.new()
	tl.add_string(text, font, font_size)
	tl.width = maxf(8.0, width)
	tl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_lines[key] = tl
	return tl


func _draw() -> void:
	if _nodes.is_empty():
		return
	var w := size.x - (_bar.size.x + UI.s(2) if _bar.visible else 0.0)
	var font := get_theme_font("font", "Label")
	var fs := get_theme_font_size("font_size", "Label")
	var fs_small := get_theme_font_size("font_size", "Small")
	var ci := get_canvas_item()
	var top := _bar.value
	var bottom := top + size.y
	# first row that can be visible
	var i := maxi(0, _index_at(0.0))
	while i > 0 and _y[i] + _row_h(i) * _f[i] > top:
		i -= 1
	var icon_px := 16.0
	while i < _nodes.size() and _y[i] < bottom:
		var f := _f[i]
		if f <= 0.02:
			i += 1
			continue
		var node := _nodes[i]
		var key := str(node["key"])
		var rh := _row_h(i)
		var y := _y[i] - top                           # folding rows close up like an accordion
		var alpha := clampf(f * f, 0.0, 1.0)
		if node.get("header", false):
			var hl := _line(key + "|h", str(node["label"]).to_upper(), font, fs_small, w - UI.s(16))
			hl.draw(ci, Vector2(UI.s(8), y + UI.s(7)), Color(AppTheme.FAINT, alpha))
			i += 1
			continue
		var rect := Rect2(UI.s(2), y + 1.0, w - UI.s(4), rh - 2.0)
		var is_sel := key == _selected
		if i == _drop:
			draw_style_box(AppTheme.sb(Color(AppTheme.ACCENT, 0.22), 6, AppTheme.ACCENT, 1.5, 0, 0), rect)
		elif is_sel:
			draw_style_box(AppTheme.sb(Color(AppTheme.ACCENT, 0.16 * alpha), 6, Color.TRANSPARENT, 0, 0, 0), rect)
		elif i == _hover:
			draw_style_box(AppTheme.sb(Color(1, 1, 1, 0.05 * alpha), 6, Color.TRANSPARENT, 0, 0, 0), rect)
		var x := _chevron_x(i)
		var cy := y + (rh - UI.s(icon_px)) * 0.5
		if _has_children.has(key):
			# rotate the chevron with the fold animation
			var open := _open(key)
			var center := Vector2(x + UI.s(7), y + rh * 0.5)
			draw_set_transform(center, open * PI * 0.5, Vector2.ONE)
			draw_texture(UI.icon("chevron-right", 14, AppTheme.MUTED), Vector2(-UI.s(7), -UI.s(7)), Color(1, 1, 1, alpha))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		x += UI.s(18)
		var icon_name := str(node.get("icon", "folder"))
		if icon_name == "folder" and _has_children.has(key) and is_expanded(key):
			icon_name = "folder-open"
		var badge := int(node.get("badge", 0))
		var icon_col := AppTheme.ACCENT if is_sel or badge > 0 else AppTheme.MUTED
		draw_texture(UI.icon(icon_name, icon_px, icon_col), Vector2(x, cy), Color(1, 1, 1, alpha))
		x += UI.s(icon_px + 7)
		var count := int(node.get("count", -1))
		var count_w := 0.0
		if badge > 0:
			# highlighted: "<new> new" pill in the accent colour instead of the plain count
			var bl := _line("%s|b|%d" % [key, badge], tr("%d new") % badge, font, fs_small, 120.0 * UI.scale)
			var bw := bl.get_line_width() + UI.s(12)
			var bh := bl.get_size().y + UI.s(2)
			var br := Rect2(w - UI.s(6) - bw, y + (rh - bh) * 0.5, bw, bh)
			draw_style_box(AppTheme.sb(Color(AppTheme.ACCENT, alpha), bh * 0.5 / UI.scale, Color.TRANSPARENT, 0, 0, 0), br)
			bl.draw(ci, Vector2(br.position.x + UI.s(6), br.position.y + UI.s(1)), Color(1, 1, 1, alpha))
			count_w = bw + UI.s(8)
		elif count >= 0:
			var cl := _line("%s|c|%d" % [key, count], str(count), font, fs_small, 80.0 * UI.scale)
			count_w = cl.get_line_width() + UI.s(10)
			cl.draw(ci, Vector2(w - UI.s(8) - cl.get_line_width(), y + (rh - cl.get_size().y) * 0.5), Color(AppTheme.FAINT, alpha))
		var tl := _line(key + "|t", str(node["label"]), font, fs, w - x - count_w - UI.s(4))
		var col := AppTheme.ACCENT if is_sel else (AppTheme.TEXT if str(node.get("kind", "")) != "folder" else AppTheme.TEXT.darkened(0.08))
		tl.draw(ci, Vector2(x, y + (rh - tl.get_size().y) * 0.5), Color(col, alpha))
		i += 1
	if has_focus():
		draw_rect(Rect2(0, 0, w, size.y), Color(AppTheme.ACCENT, 0.2), false, 1.0)
