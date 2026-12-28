class_name LibGrid
extends Control
## Virtual thumbnail grid / list of the AssetBrowser. Godot's ItemList lays out EVERY row again whenever one row changes
## (each arriving thumbnail, caption or tooltip); with 100,000+ library entries that is a stall of 100 ms and more per
## change. Here all cells have the same size, so positions are computed, only the visible rows are drawn, and nothing is
## stored per row except what differs from the providers (icons that arrived, the selection).
##
## The names follow ItemList (fixed_icon_size, icon_mode, select(), get_item_rect(), item_activated …), theme values come
## from the "ItemList" type. get_item_rect() is in content space: subtract get_v_scroll_bar().value for the screen.
##
##   grid.text_provider = func(i: int) -> String: …      # caption
##   grid.icon_provider = func(i: int) -> Texture2D: …   # placeholder until set_item_icon()
##   grid.set_count(150000)

signal item_selected(index: int)
signal multi_selected(index: int, selected: bool)
signal item_activated(index: int)
signal item_clicked(index: int, at_position: Vector2, mouse_button_index: int)
signal empty_clicked(at_position: Vector2, mouse_button_index: int)
## All rows are painted: draw badges and the like on top here (the built-in `draw` signal comes BEFORE _draw(), so the
## pictures would cover them).
signal drawn

const THEME := &"ItemList"
const SEARCH_RESET_MS := 1200            # type-ahead: a pause starts a new word

var text_provider := Callable()
var icon_provider := Callable()
var tooltip_provider := Callable()
## func(row: int, text: String) -> Control: content of the tooltip (LibHover.card), null = the plain text.
var tooltip_maker := Callable()
var badge_pressed := Callable()

## Number of rows (read only, see set_count()).
var item_count: int:
	get: return _count
var select_mode: int = ItemList.SELECT_SINGLE
var fixed_icon_size := Vector2i(64, 64):
	set(v):
		if v != fixed_icon_size:
			fixed_icon_size = v
			_relayout()
var icon_mode: int = ItemList.ICON_MODE_TOP:
	set(v):
		if v != icon_mode:
			icon_mode = v
			_relayout()
var max_text_lines := 2:
	set(v):
		if v != max_text_lines:
			max_text_lines = v
			_relayout()
## 1 = one full-width row per item, 0 = as many columns as fit.
var max_columns := 0:
	set(v):
		if v != max_columns:
			max_columns = v
			_relayout()
## Column width; with max_columns = 1 the width of the caption.
var fixed_column_width := 100:
	set(v):
		if v != fixed_column_width:
			fixed_column_width = v
			_relayout()

var _count := 0
var _cols := 1
var _row_h := 1.0                        # whole px: positions stay exact in float32 rects far down a long list
var _line_h := 1.0
var _bar := VScrollBar.new()
var _icons: Dictionary = {}              # row -> Texture2D (replaces the provider's)
var _captions: Dictionary = {}           # row -> TextParagraph, only around the visible rows
var _sel: Dictionary = {}                # row -> true
var _cursor := -1
var _anchor := -1                        # start of a ⇧ range
var _hover := -1
var _collapse_to := -1                   # pressed inside a multi-selection: collapses on release (a drag keeps it)
var _typed := ""
var _typed_at := 0


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	add_child(_bar)
	_bar.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_bar.value_changed.connect(func(_v: float) -> void:
		_update_hover()
		queue_redraw())


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_RESIZED, NOTIFICATION_THEME_CHANGED:
			_relayout()
		NOTIFICATION_MOUSE_EXIT:
			_set_hover(-1)
		NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
			queue_redraw()
		NOTIFICATION_DRAG_BEGIN:
			_collapse_to = -1

# ================================================================ rows

## Show n rows; selection, icons and captions start over. The scroll position stays where it still fits.
func set_count(n: int) -> void:
	_count = maxi(0, n)
	_icons.clear()
	_sel.clear()
	_cursor = -1
	_anchor = -1
	_hover = -1
	_collapse_to = -1
	_relayout()


func clear() -> void:
	set_count(0)


func get_item_text(idx: int) -> String:
	return str(text_provider.call(idx)) if text_provider.is_valid() and idx >= 0 and idx < _count else ""


func get_item_icon(idx: int) -> Texture2D:
	if _icons.has(idx):
		return _icons[idx]
	return icon_provider.call(idx) as Texture2D if icon_provider.is_valid() and idx >= 0 and idx < _count else null


func set_item_icon(idx: int, tex: Texture2D) -> void:
	if idx < 0 or idx >= _count or _icons.get(idx) == tex:
		return
	_icons[idx] = tex
	queue_redraw()


## Back to the provider's icon (frees the texture for the thumbnail cache).
func reset_item_icon(idx: int) -> void:
	if _icons.erase(idx):
		queue_redraw()


## The provider's caption of a row changed.
func refresh_item(idx: int) -> void:
	_captions.erase(idx)
	queue_redraw()

# ================================================================ selection

func select(idx: int, single: bool = true) -> void:
	if idx < 0 or idx >= _count:
		return
	if single or select_mode == ItemList.SELECT_SINGLE:
		_sel.clear()
	_sel[idx] = true
	_cursor = idx
	if single or _anchor < 0:
		_anchor = idx
	queue_redraw()


func deselect(idx: int) -> void:
	if _sel.erase(idx):
		queue_redraw()


func deselect_all() -> void:
	_sel.clear()
	_cursor = -1
	_anchor = -1
	queue_redraw()


## Select every row (multi-selection only). Emits multi_selected once.
func select_all() -> void:
	if select_mode == ItemList.SELECT_SINGLE or _count == 0:
		return
	for i in _count:
		_sel[i] = true
	queue_redraw()
	multi_selected.emit(0, true)


func is_selected(idx: int) -> bool:
	return _sel.has(idx)


## Selected rows, top to bottom.
func get_selected_items() -> PackedInt32Array:
	var out := PackedInt32Array(_sel.keys())
	out.sort()
	return out


func ensure_current_is_visible() -> void:
	if _cursor < 0:
		return
	var top := _pad(SIDE_TOP) + float(_cursor / _cols) * _row_h
	if top < _bar.value:
		_bar.value = top - _pad(SIDE_TOP)
	elif top + _row_h > _bar.value + size.y:
		_bar.value = top + _row_h + _pad(SIDE_BOTTOM) - size.y


func _select_range(a: int, b: int, keep: bool) -> void:
	if not keep:
		_sel.clear()
	for i in range(mini(a, b), maxi(a, b) + 1):
		_sel[i] = true
	_cursor = b
	queue_redraw()


func _emit_selected(idx: int, on: bool = true) -> void:
	if select_mode == ItemList.SELECT_SINGLE:
		item_selected.emit(idx)
	else:
		multi_selected.emit(idx, on)

# ================================================================ geometry

func get_v_scroll_bar() -> VScrollBar:
	return _bar


## Cell of a row in content space. expand: the full row width in a one-column list.
func get_item_rect(idx: int, expand: bool = true) -> Rect2:
	if idx < 0 or idx >= _count:
		return Rect2()
	var w := float(_cell_w())
	if max_columns == 1 and expand:
		w = _inner_w()
	var step := _cell_w() + get_theme_constant("h_separation", THEME)
	return Rect2(_pad(SIDE_LEFT) + (idx % _cols) * step, _pad(SIDE_TOP) + float(idx / _cols) * _row_h, w, _row_h)


## Row at a position of this control. exact = false: the nearest one.
func get_item_at_position(at: Vector2, exact: bool = false) -> int:
	if _count == 0:
		return -1
	var y := at.y + _bar.value - _pad(SIDE_TOP)
	var x := at.x - _pad(SIDE_LEFT)
	var step := float(_cell_w() + get_theme_constant("h_separation", THEME))
	var col := int(floorf(x / step))
	var row := int(floorf(y / _row_h))
	if max_columns == 1:
		col = 0 if x >= 0.0 and x <= _inner_w() else -1
	elif exact and x - col * step > _cell_w():
		return -1
	if exact and (col < 0 or col >= _cols or row < 0):
		return -1
	var idx := maxi(row, 0) * _cols + clampi(col, 0, _cols - 1)
	if idx >= _count:
		return -1 if exact else _count - 1
	return idx


## First and last row on screen, widened by `margin` px above and below ((0, -1) when empty).
func visible_rows(margin: float = 0.0) -> Vector2i:
	if _count == 0:
		return Vector2i(0, -1)
	var top := _bar.value - _pad(SIDE_TOP)
	var last_row := (_count - 1) / _cols
	var a := clampi(int(floorf((top - margin) / _row_h)), 0, last_row)
	var b := clampi(int(floorf((top + size.y + margin) / _row_h)), a, last_row)
	return Vector2i(a * _cols, mini((b + 1) * _cols, _count) - 1)


func _pad(side: int) -> float:
	var sb := get_theme_stylebox("panel", THEME)
	return sb.get_margin(side) if sb != null else 0.0


func _inner_w() -> float:
	return maxf(1.0, size.x - _pad(SIDE_LEFT) - _pad(SIDE_RIGHT) - _bar.get_combined_minimum_size().x)


func _cell_w() -> int:
	return maxi(1, fixed_column_width if icon_mode == ItemList.ICON_MODE_TOP or max_columns != 1 else int(_inner_w()))


func _relayout() -> void:
	_captions.clear()
	var hsep := get_theme_constant("h_separation", THEME)
	var vsep := get_theme_constant("v_separation", THEME)
	var font := get_theme_font("font", THEME)
	_line_h = font.get_height(get_theme_font_size("font_size", THEME)) if font != null else 16.0
	_cols = maxi(1, int((_inner_w() + hsep) / float(_cell_w() + hsep)))
	if max_columns > 0:
		_cols = mini(_cols, max_columns)
	if icon_mode == ItemList.ICON_MODE_TOP:
		_row_h = ceilf(fixed_icon_size.y + get_theme_constant("icon_margin", THEME) * 2 + _line_h * max_text_lines + vsep)
	else:
		_row_h = ceilf(maxf(fixed_icon_size.y, _line_h) + vsep)
	var rows := ceili(float(_count) / _cols)
	_bar.max_value = rows * _row_h + _pad(SIDE_TOP) + _pad(SIDE_BOTTOM)
	_bar.page = size.y
	_bar.visible = _bar.max_value > size.y
	if not _bar.visible:
		_bar.value = 0.0
	queue_redraw()

# ================================================================ drawing

func _draw() -> void:
	_draw_rows()
	drawn.emit()


func _draw_rows() -> void:
	var panel := get_theme_stylebox("panel", THEME)
	if panel != null:
		draw_style_box(panel, Rect2(Vector2.ZERO, size))
	if _count == 0:
		return
	var r := visible_rows()
	if _captions.size() > 4 * (r.y - r.x + 1) + 64:
		for idx: int in _captions.keys():
			if idx < r.x or idx > r.y:
				_captions.erase(idx)
	var focused := has_focus()
	var styles := {}
	for s: String in ["selected", "selected_focus", "hovered", "hovered_selected", "hovered_selected_focus"]:
		styles[s] = get_theme_stylebox(s, THEME)
	var cursor_box := get_theme_stylebox("cursor" if focused else "cursor_unfocused", THEME)
	var color := get_theme_color("font_color", THEME)
	var sel_color := get_theme_color("font_selected_color", THEME)
	var hover_color := get_theme_color("font_hovered_color", THEME)
	var hsep := float(get_theme_constant("h_separation", THEME))
	var half_v := float(get_theme_constant("v_separation", THEME) / 2)
	var margin := float(get_theme_constant("icon_margin", THEME))
	var isz := Vector2(fixed_icon_size)
	var scroll := _bar.value
	var rid := get_canvas_item()
	for idx in range(r.x, r.y + 1):
		var rect := get_item_rect(idx)
		rect.position.y -= scroll
		var on := _sel.has(idx)
		var hot := idx == _hover
		if on or hot:
			var key := ("hovered_selected" if hot else "selected") + ("_focus" if focused else "") if on else "hovered"
			draw_style_box(styles[key], rect)
		if idx == _cursor and cursor_box != null:
			draw_style_box(cursor_box, rect)
		var area: Rect2
		var text_at: Vector2
		var para := _caption(idx)
		if icon_mode == ItemList.ICON_MODE_TOP:
			area = Rect2(rect.position + Vector2(floorf((rect.size.x - isz.x) * 0.5), half_v + margin), isz)
			text_at = Vector2(rect.position.x, area.end.y + margin)
		else:
			area = Rect2(rect.position + Vector2(hsep * 0.5, floorf((rect.size.y - isz.y) * 0.5)), isz)
			text_at = Vector2(area.end.x + margin, rect.position.y + floorf((rect.size.y - _line_h) * 0.5))
		var tex := get_item_icon(idx)
		if tex != null:
			draw_texture_rect(tex, fit_in(tex, area), false)
		para.draw(rid, text_at.round(), sel_color if on else (hover_color if hot else color))


## The rect a texture is drawn in when fitted into `area` keeping its aspect.
static func fit_in(tex: Texture2D, area: Rect2) -> Rect2:
	if tex == null or tex.get_width() <= 0 or tex.get_height() <= 0:
		return area
	var ts := Vector2(tex.get_size())
	var sz := ts * minf(area.size.x / ts.x, area.size.y / ts.y)
	return Rect2(area.position + (area.size - sz) * 0.5, sz)


## Shaped caption, broken at words, cut with an ellipsis after max_text_lines.
func _caption(idx: int) -> TextParagraph:
	if _captions.has(idx):
		return _captions[idx]
	var p := TextParagraph.new()
	var w := float(fixed_column_width)
	if icon_mode == ItemList.ICON_MODE_TOP:
		p.alignment = HORIZONTAL_ALIGNMENT_CENTER
	elif max_columns != 1:
		w -= fixed_icon_size.x + get_theme_constant("icon_margin", THEME) + get_theme_constant("h_separation", THEME)
	p.width = maxf(1.0, w)
	p.max_lines_visible = max_text_lines
	p.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	p.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	p.add_string(get_item_text(idx).replace("\n", " "), get_theme_font("font", THEME), get_theme_font_size("font_size", THEME))
	_captions[idx] = p
	return p

# ================================================================ input

func _get_tooltip(at: Vector2) -> String:
	var idx := get_item_at_position(at, true)
	return str(tooltip_provider.call(idx)) if idx >= 0 and tooltip_provider.is_valid() else ""


func _make_custom_tooltip(for_text: String) -> Object:
	var idx := get_item_at_position(get_local_mouse_position(), true)
	return tooltip_maker.call(idx, for_text) if idx >= 0 and tooltip_maker.is_valid() else null


func _set_hover(idx: int) -> void:
	if idx != _hover:
		_hover = idx
		queue_redraw()


func _update_hover() -> void:
	if _hover >= 0:
		_set_hover(get_item_at_position(get_local_mouse_position(), true))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_set_hover(get_item_at_position((event as InputEventMouseMotion).position, true))
	elif event is InputEventPanGesture:
		_scroll_by((event as InputEventPanGesture).delta.y * _bar.page / 8.0)
	elif event is InputEventMouseButton:
		_mouse_button(event as InputEventMouseButton)
	elif event is InputEventKey and event.is_pressed():
		_key(event as InputEventKey)


func _scroll_by(px: float) -> void:
	var was := _bar.value
	_bar.value += px
	if _bar.value != was:
		accept_event()


func _mouse_button(mb: InputEventMouseButton) -> void:
	if not mb.pressed:
		if mb.button_index == MOUSE_BUTTON_LEFT and _collapse_to >= 0:
			var to := _collapse_to
			_collapse_to = -1
			select(to)
			_emit_selected(to)
		return
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			_scroll_by(-_bar.page * mb.factor / 8.0)
			return
		MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_by(_bar.page * mb.factor / 8.0)
			return
		MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT:
			pass
		_:
			return
	_typed = ""
	_collapse_to = -1
	var idx := get_item_at_position(mb.position, true)
	if idx >= 0 and mb.button_index == MOUSE_BUTTON_LEFT and badge_pressed.is_valid() and badge_pressed.call(idx, mb.position):
		accept_event()
		return
	if idx < 0:
		empty_clicked.emit(mb.position, mb.button_index)
		return
	var multi := select_mode != ItemList.SELECT_SINGLE
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if not _sel.has(idx):
			select(idx)
			_emit_selected(idx)
	elif multi and mb.is_command_or_control_pressed():
		if _sel.has(idx):
			deselect(idx)
			_cursor = idx
		else:
			select(idx, false)
		_anchor = idx
		_emit_selected(idx, _sel.has(idx))
	elif multi and mb.shift_pressed and _anchor >= 0:
		_select_range(_anchor, idx, false)
		_emit_selected(idx)
	elif multi and _sel.size() > 1 and _sel.has(idx) and not mb.double_click:
		_collapse_to = idx
		_cursor = idx
	else:
		select(idx)
		_emit_selected(idx)
	item_clicked.emit(idx, mb.position, mb.button_index)
	if mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
		item_activated.emit(idx)


func _key(e: InputEventKey) -> void:
	if _count == 0:
		return
	var page := maxi(1, int(size.y / _row_h)) * _cols
	var to := -1
	var cur := maxi(_cursor, 0)
	if e.is_action("ui_up", false):
		to = cur - _cols if cur >= _cols else cur
	elif e.is_action("ui_down", false):
		to = mini(cur + _cols, _count - 1) if _cursor >= 0 else 0
	elif e.is_action("ui_left", false) and _cols > 1:
		to = maxi(cur - 1, 0)
	elif e.is_action("ui_right", false) and _cols > 1:
		to = mini(cur + 1, _count - 1)
	elif e.is_action("ui_page_up", false):
		to = cur - page if cur >= page else cur % _cols
	elif e.is_action("ui_page_down", false):
		to = mini(cur + page, _count - 1)
	elif e.is_action("ui_home", false):
		to = 0
	elif e.is_action("ui_end", false):
		to = _count - 1
	elif e.is_action("ui_accept", true) and e.keycode != KEY_SPACE and _cursor >= 0:
		if not e.echo:
			item_activated.emit(_cursor)
		accept_event()
		return
	elif e.unicode > 32 or (e.unicode == 32 and not _typed.is_empty()):
		if not e.is_command_or_control_pressed() and not e.alt_pressed:
			to = _type_ahead(char(e.unicode))
			accept_event()
			if to < 0:
				return
	if to < 0:
		return
	if e.shift_pressed and select_mode != ItemList.SELECT_SINGLE and _anchor >= 0 and e.unicode == 0:
		_select_range(_anchor, to, false)
	else:
		select(to)
	ensure_current_is_visible()
	_emit_selected(to)
	accept_event()


## Next row whose caption starts with the letters typed so far (-1 = none).
func _type_ahead(ch: String) -> int:
	var now := Time.get_ticks_msec()
	if now - _typed_at > SEARCH_RESET_MS:
		_typed = ""
	_typed_at = now
	_typed += ch.to_lower()
	var start := maxi(_cursor, 0) + (1 if _typed.length() == 1 and _cursor >= 0 else 0)
	for k in _count:
		var i := (start + k) % _count
		if get_item_text(i).to_lower().begins_with(_typed):
			return i
	return -1
