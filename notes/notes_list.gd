class_name NotesList
extends Control
## Virtual note list with four display modes. Only the visible rows / cards are drawn, so it stays
## fast with thousands of notes. Rows are plain dictionaries:
##   {id, title, type, mtime, time?: String, tags?: Array, folder?: String, flag?: String ("conflict" | "new")}
##
## Modes:  "list"    title + time / type badge + snippet + tags (two lines)
##         "compact" one line: type dot, title, tags, time
##         "cards"   grid of cards (title, first lines, type icon, tags); width = card_size
##         "table"   sortable columns: title, type, folder, tags, modified
##
## Texts are requested lazily: `snippet_provider(id) -> String` (one line) and
## `preview_provider(id) -> String` (first lines, for cards). Multi-selection: Cmd/Ctrl+click,
## Shift+click, Cmd+A. Dragging rows produces {type = "dmc_notes", ids = [...]}.

signal selected(id: String)
signal activated(id: String)
signal context_requested(id: String)
## Delete / Cmd+Backspace on the selection (id = primary row).
signal delete_requested(id: String)
signal selection_changed(ids: Array)
## A table column header was clicked: "title" | "type" | "folder" | "tags" | "mtime".
signal sort_requested(column: String)

const MODES := ["list", "compact", "cards", "table"]
const ROW_H := 62.0
const COMPACT_H := 30.0
const TABLE_H := 30.0
const HEADER_H := 28.0
const CARD_MIN := 150.0
const CARD_MAX := 340.0
const CARD_GAP := 10.0
const TYPE_COLORS := {
	"note": "#9aa1b0", "campaign": "#e0a84a", "session": "#5b9dff", "scene": "#46a758", "npc": "#c678dd",
	"location": "#56b6c2", "handout": "#f5a524", "journal": "#d19a66", "quest": "#c678dd", "inbox": "#e5484d",
}
const TYPE_ICONS := {
	"note": "file-text", "campaign": "flag", "session": "calendar", "scene": "drama", "npc": "user",
	"location": "map-pin", "handout": "scroll", "journal": "book-open", "quest": "flag", "inbox": "inbox",
}
## Table columns: [key, English title, fixed width (0 = flexible), hidden below this list width]
const COLUMNS := [["title", "Title", 0.0, 0.0], ["type", "Type", 96.0, 0.0], ["folder", "Folder", 140.0, 430.0],
	["tags", "Tags", 150.0, 660.0], ["mtime", "Modified", 84.0, 300.0]]

var snippet_provider: Callable = Callable()
var preview_provider: Callable = Callable()
## Column and direction shown in the table header (the owner sorts the rows).
var sort_column := "mtime"
var sort_ascending := false

var _mode := "list"
var _card := 210.0
var _rows: Array[Dictionary] = []
var _index: Dictionary = {}              # id -> row index
var _selected := ""                      # primary row (the one shown in the editor)
var _sel: Dictionary = {}                # id -> true (all selected rows)
var _anchor := ""                        # start of a Shift range
var _pending_single := ""                # press on a selected row: collapse the selection on release
var _hover := -1
var _hover_col := ""
var _bar: VScrollBar
var _lines: Dictionary = {}              # cache key -> TextLine / TextParagraph
var _type_labels: Dictionary = {}


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = UI.sv(180, 120)
	_bar = VScrollBar.new()
	_bar.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_bar.step = 1.0
	_bar.value_changed.connect(func(_v: float) -> void: queue_redraw())
	add_child(_bar)
	resized.connect(_update_bar)
	mouse_exited.connect(func() -> void:
		_hover = -1
		_hover_col = ""
		queue_redraw())

# ================================================================ data / selection

func set_rows(rows: Array[Dictionary]) -> void:
	_rows = rows
	_index.clear()
	for i in rows.size():
		_index[rows[i]["id"]] = i
	for id in _sel.keys():
		if not _index.has(id):
			_sel.erase(id)
	_lines.clear()
	_hover = -1
	_update_bar()
	queue_redraw()


func row_count() -> int:
	return _rows.size()


func get_mode() -> String:
	return _mode


func set_mode(mode: String) -> void:
	if not MODES.has(mode) or mode == _mode:
		return
	var keep := _selected
	_mode = mode
	_lines.clear()
	_bar.value = 0.0
	_update_bar()
	if _index.has(keep):
		_ensure_visible(_index[keep])


## Card width in (unscaled) pixels for the "cards" mode.
func get_card_size() -> float:
	return _card


func set_card_size(px: float) -> void:
	var v := clampf(px, CARD_MIN, CARD_MAX)
	if is_equal_approx(v, _card):
		return
	_card = v
	if _mode == "cards":
		_lines.clear()
		_update_bar()


func get_selected() -> String:
	return _selected


## All selected ids in list order.
func get_selection() -> Array:
	var out: Array = []
	for r in _rows:
		if _sel.has(r["id"]):
			out.append(r["id"])
	return out


## Make `id` the only selected row (no signal).
func set_selected(id: String, scroll_to: bool = true) -> void:
	_selected = id
	_anchor = id
	_sel.clear()
	if not id.is_empty():
		_sel[id] = true
	if scroll_to and _index.has(id):
		_ensure_visible(_index[id])
	queue_redraw()


func index_of(id: String) -> int:
	return _index.get(id, -1)


## Drop cached text layouts of one row (after its title/snippet changed).
func invalidate(id: String) -> void:
	for key in _lines.keys():
		if str(key).begins_with(id + "|"):
			_lines.erase(key)
	queue_redraw()


func _emit_selection() -> void:
	selection_changed.emit(get_selection())

# ================================================================ geometry

func _content_w() -> float:
	return size.x - (_bar.size.x + UI.s(2) if _bar.visible else 0.0)


func _top() -> float:
	return float(UI.s(HEADER_H)) if _mode == "table" else 0.0


func _cols() -> int:
	if _mode != "cards":
		return 1
	var gap := float(UI.s(CARD_GAP))
	return maxi(1, int((_content_w() - gap) / (UI.s(_card) + gap)))


func _cell() -> Vector2:
	match _mode:
		"cards":
			var gap := float(UI.s(CARD_GAP))
			var cols := _cols()
			var cw := floorf((_content_w() - gap * (cols + 1)) / cols)
			return Vector2(cw, floorf(clampf(UI.s(_card) * 0.82, UI.s(128), UI.s(250))))
		"compact":
			return Vector2(_content_w(), UI.s(COMPACT_H))
		"table":
			return Vector2(_content_w(), UI.s(TABLE_H))
	return Vector2(_content_w(), UI.s(ROW_H))


func _pitch() -> float:
	return _cell().y + (UI.s(CARD_GAP) if _mode == "cards" else 0.0)


func _view_h() -> float:
	return maxf(0.0, size.y - _top())


func _total_h() -> float:
	var lines := ceili(float(_rows.size()) / _cols())
	return lines * _pitch() + (UI.s(CARD_GAP) if _mode == "cards" else 0.0)


## Rect of row `i` in content space (before scrolling, without the table header).
func _rect_of(i: int) -> Rect2:
	var cell := _cell()
	if _mode == "cards":
		var gap := float(UI.s(CARD_GAP))
		var cols := _cols()
		@warning_ignore("integer_division")
		return Rect2(gap + (i % cols) * (cell.x + gap), gap + (i / cols) * (cell.y + gap), cell.x, cell.y)
	return Rect2(0, i * cell.y, cell.x, cell.y)


func _update_bar() -> void:
	var total := _total_h()
	var vh := _view_h()
	_bar.offset_top = _top()
	_bar.max_value = maxf(total, vh)
	_bar.page = vh
	var was := _bar.visible
	_bar.visible = total > vh + 0.5
	if was != _bar.visible and _mode == "cards":
		total = _total_h()                       # the column count may change with the scroll bar
		_bar.max_value = maxf(total, vh)
	_bar.value = clampf(_bar.value, 0.0, maxf(0.0, total - vh))
	_lines.clear()
	queue_redraw()


func _ensure_visible(idx: int) -> void:
	var r := _rect_of(idx)
	var pad := float(UI.s(CARD_GAP)) if _mode == "cards" else 0.0
	if r.position.y - pad < _bar.value:
		_bar.value = r.position.y - pad
	elif r.end.y + pad > _bar.value + _view_h():
		_bar.value = r.end.y + pad - _view_h()


func _index_at(pos: Vector2) -> int:
	if pos.y < _top():
		return -1
	var y := pos.y - _top() + _bar.value
	var line := int(floor(y / _pitch()))
	var idx := line
	if _mode == "cards":
		var gap := float(UI.s(CARD_GAP))
		var cell := _cell()
		var col := int(floor((pos.x - gap * 0.5) / (cell.x + gap)))
		if col < 0 or col >= _cols():
			return -1
		idx = line * _cols() + col
		if idx >= 0 and idx < _rows.size() and not _rect_of(idx).has_point(Vector2(pos.x, y)):
			return -1
	return idx if idx >= 0 and idx < _rows.size() else -1


## Visible table columns: [{key, title, x, w}]
func _columns() -> Array:
	var w := _content_w()
	var cols: Array = []
	var fixed := 0.0
	for c: Array in COLUMNS:
		if w < UI.s(float(c[3])):
			continue
		cols.append({"key": c[0], "title": c[1], "w": float(UI.s(float(c[2])))})
		fixed += float(UI.s(float(c[2])))
	var x := 0.0
	for c: Dictionary in cols:
		if float(c["w"]) <= 0.0:
			c["w"] = maxf(UI.s(150), w - fixed)
		c["x"] = x
		x += float(c["w"])
	return cols


func _column_at(x: float) -> String:
	for c: Dictionary in _columns():
		if x >= float(c["x"]) and x < float(c["x"]) + float(c["w"]):
			return str(c["key"])
	return ""

# ================================================================ input

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _index_at(event.position)
		var hc := _column_at(event.position.x) if _mode == "table" and event.position.y < _top() else ""
		if h != _hover or hc != _hover_col:
			_hover = h
			_hover_col = hc
			queue_redraw()
	elif event is InputEventMouseButton:
		_mouse_button(event as InputEventMouseButton)
	elif event is InputEventPanGesture:
		_bar.value += (event as InputEventPanGesture).delta.y * UI.s(ROW_H) * 0.5
		accept_event()
	elif event is InputEventKey and event.pressed:
		_key_input(event as InputEventKey)


func _mouse_button(mb: InputEventMouseButton) -> void:
	if not mb.pressed:
		if mb.button_index == MOUSE_BUTTON_LEFT and not _pending_single.is_empty():
			var id := _pending_single
			_pending_single = ""
			if _sel.size() > 1 and _index.has(id):
				set_selected(id, false)
				selected.emit(id)
				_emit_selection()
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		_bar.value -= UI.s(ROW_H) * 0.6
		accept_event()
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_bar.value += UI.s(ROW_H) * 0.6
		accept_event()
		return
	if mb.button_index != MOUSE_BUTTON_LEFT and mb.button_index != MOUSE_BUTTON_RIGHT:
		return
	grab_focus()
	if _mode == "table" and mb.position.y < _top():
		var col := _column_at(mb.position.x)
		if mb.button_index == MOUSE_BUTTON_LEFT and not col.is_empty():
			sort_requested.emit(col)
		accept_event()
		return
	var idx := _index_at(mb.position)
	if idx < 0:
		return
	var id := str(_rows[idx]["id"])
	var additive := mb.meta_pressed or mb.ctrl_pressed
	_pending_single = ""
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if not _sel.has(id):
			_click_single(id)
		context_requested.emit(id)
	elif mb.shift_pressed and _index.has(_anchor):
		var a: int = _index[_anchor]
		_sel.clear()
		for i in range(mini(a, idx), maxi(a, idx) + 1):
			_sel[_rows[i]["id"]] = true
		_primary(id)
		_emit_selection()
	elif additive:
		if _sel.has(id) and _sel.size() > 1:
			_sel.erase(id)
			if _selected == id:
				_primary(str(get_selection()[0]))
		else:
			_sel[id] = true
			_anchor = id
			_primary(id)
		queue_redraw()
		_emit_selection()
	elif _sel.has(id) and _sel.size() > 1:
		_pending_single = id                     # maybe the start of a drag of the whole selection
		_primary(id)
	else:
		_click_single(id)
		if mb.double_click:
			activated.emit(id)
	accept_event()


func _click_single(id: String) -> void:
	var changed := _sel.size() != 1 or not _sel.has(id)
	_sel.clear()
	_sel[id] = true
	_anchor = id
	_primary(id)
	if changed:
		_emit_selection()


func _primary(id: String) -> void:
	queue_redraw()
	if id == _selected:
		return
	_selected = id
	selected.emit(id)


func _key_input(k: InputEventKey) -> void:
	var cols := _cols()
	var page := maxi(1, int(_view_h() / _pitch()) - 1) * cols
	var step := 0
	match k.keycode:
		KEY_DOWN:
			step = cols
		KEY_UP:
			step = -cols
		KEY_RIGHT:
			step = 1 if _mode == "cards" else 0
		KEY_LEFT:
			step = -1 if _mode == "cards" else 0
		KEY_PAGEDOWN:
			step = page
		KEY_PAGEUP:
			step = -page
		KEY_HOME:
			step = -_rows.size()
		KEY_END:
			step = _rows.size()
		KEY_A:
			if (k.meta_pressed or k.ctrl_pressed) and not _rows.is_empty():
				for r in _rows:
					_sel[r["id"]] = true
				queue_redraw()
				_emit_selection()
				accept_event()
			return
		KEY_DELETE, KEY_BACKSPACE:
			if not _selected.is_empty() and (k.keycode == KEY_DELETE or k.meta_pressed or k.ctrl_pressed):
				delete_requested.emit(_selected)
				accept_event()
			return
		KEY_ENTER, KEY_KP_ENTER:
			if not _selected.is_empty():
				activated.emit(_selected)
				accept_event()
			return
	if step == 0 or _rows.is_empty():
		return
	var cur: int = _index.get(_selected, -1)
	var idx := clampi(cur + step, 0, _rows.size() - 1) if cur >= 0 else 0
	var id := str(_rows[idx]["id"])
	if k.shift_pressed and _index.has(_anchor):
		var a: int = _index[_anchor]
		_sel.clear()
		for i in range(mini(a, idx), maxi(a, idx) + 1):
			_sel[_rows[i]["id"]] = true
	else:
		_sel.clear()
		_sel[id] = true
		_anchor = id
	_ensure_visible(idx)
	_primary(id)
	_emit_selection()
	accept_event()

# ================================================================ drag

func _get_drag_data(at: Vector2) -> Variant:
	var idx := _index_at(at)
	if idx < 0:
		return null
	_pending_single = ""
	var id := str(_rows[idx]["id"])
	var ids: Array = get_selection() if _sel.has(id) else [id]
	var text := str(_rows[idx].get("title", "")) if ids.size() == 1 else I18n.t("%d notes") % ids.size()
	var l := UI.label(text if text.length() <= 40 else text.substr(0, 39) + "…")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var p := UI.panel(UI.hbox([UI.icon_rect("file-text", 15, AppTheme.ACCENT), l], 6), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE3, 6, AppTheme.BORDER, 1, 8, 4))
	if get_viewport() != null and get_viewport().gui_is_dragging():
		set_drag_preview(p)
	else:
		p.free()
	return {"type": "dmc_notes", "ids": ids}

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


func _para(key: String, text: String, font: Font, font_size: int, width: float, max_lines: int) -> TextParagraph:
	if _lines.has(key):
		return _lines[key]
	var tp := TextParagraph.new()
	tp.add_string(text, font, font_size)
	tp.width = maxf(8.0, width)
	tp.max_lines_visible = maxi(1, max_lines)
	tp.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_lines[key] = tp
	return tp


func _type_label(type: String) -> String:
	if not _type_labels.has(type):
		_type_labels[type] = Notes.type_label(type)
	return _type_labels[type]


static func type_color(type: String) -> Color:
	return Color(str(TYPE_COLORS.get(type, "#9aa1b0")))


## Wiki pages: the category or kind ("Region", "Faction" …) instead of the note type.
func _badge(row: Dictionary) -> String:
	return str(row["badge"]) if row.has("badge") else _type_label(str(row.get("type", "note")))


func _icon(row: Dictionary) -> String:
	return str(row["icon"]) if row.has("icon") else str(TYPE_ICONS.get(str(row.get("type", "note")), "file-text"))


## A page inside another listed page (Wiki.nest_rows) is moved right.
func _indent(row: Dictionary) -> float:
	return float(UI.s(18)) * mini(int(row.get("depth", 0)), 6)


func _tags_text(row: Dictionary) -> String:
	if not row.has("_tags"):
		var parts := PackedStringArray()
		for t in row.get("tags", []):
			parts.append("#" + str(t))
		row["_tags"] = " ".join(parts)
	return row["_tags"]


func _snippet(id: String) -> String:
	return str(snippet_provider.call(id)) if snippet_provider.is_valid() else ""


func _draw() -> void:
	if _mode == "table":
		_draw_header()
	if _rows.is_empty():
		return
	var top := _top()
	var pitch := _pitch()
	var cols := _cols()
	var first := maxi(0, int(floor(_bar.value / pitch)) * cols)
	var last := mini(_rows.size() - 1, (int(floor((_bar.value + _view_h()) / pitch)) + 1) * cols - 1)
	var w := _content_w()
	# the table header is drawn above the rows: keep rows from painting into it
	for i in range(first, last + 1):
		var r := _rect_of(i)
		r.position.y += top - _bar.value
		if r.end.y <= top or r.position.y >= size.y:
			continue
		match _mode:
			"cards":
				_draw_card(i, r)
			"compact":
				_draw_compact(i, r)
			"table":
				_draw_table_row(i, r)
			_:
				_draw_row(i, r)
	if _mode == "table":
		_draw_header()                           # again, over rows scrolled partly below it
	if has_focus():
		draw_rect(Rect2(0, 0, w, size.y), Color(AppTheme.ACCENT, 0.25), false, 1.0)


func _row_bg(i: int, rect: Rect2, id: String) -> void:
	if _sel.has(id):
		draw_rect(rect, Color(AppTheme.ACCENT, 0.16))
		if id == _selected:
			draw_rect(Rect2(rect.position.x, rect.position.y, UI.s(3), rect.size.y), AppTheme.ACCENT)
	elif i == _hover:
		draw_rect(rect, Color(1, 1, 1, 0.04))


func _draw_row(i: int, rect: Rect2) -> void:
	var row := _rows[i]
	var id := str(row["id"])
	var ci := get_canvas_item()
	var w := rect.size.x
	var y := rect.position.y
	var pad := float(UI.s(12))
	var font := get_theme_font("font", "Label")
	var bold := get_theme_font("font", "H3")
	var fs_title := get_theme_font_size("font_size", "H3")
	var fs_small := get_theme_font_size("font_size", "Small")
	_row_bg(i, rect, id)
	draw_rect(Rect2(pad, rect.end.y - 1.0, w - pad * 2.0, 1.0), Color(AppTheme.BORDER, 0.5))

	# time (right) + title
	var time_text := str(row.get("time", ""))
	var time_w := 0.0
	if not time_text.is_empty():
		var tt := _line(id + "|time", time_text, font, fs_small, 200.0 * UI.scale)
		time_w = tt.get_line_width() + UI.s(8)
		tt.draw(ci, Vector2(w - pad - tt.get_line_width(), y + UI.s(9)), AppTheme.FAINT)
	var title := str(row.get("title", ""))
	var tl := _line(id + "|title", title if not title.is_empty() else I18n.t("Untitled##note"), bold, fs_title, w - pad * 2.0 - time_w - _indent(row))
	tl.draw(ci, Vector2(pad + _indent(row), y + UI.s(7)), AppTheme.TEXT if not title.is_empty() else AppTheme.MUTED)

	# badge + snippet + tags
	var x := pad + _indent(row)
	var by := y + UI.s(33)
	var type := str(row.get("type", "note"))
	var col := type_color(type)
	var bl := _line(id + "|badge|" + _badge(row), _badge(row), font, fs_small, 160.0 * UI.scale)
	var bw := bl.get_line_width() + UI.s(12)
	draw_style_box(AppTheme.pill(Color(col, 0.16), 8, Color.TRANSPARENT, 0, 0, 0), Rect2(x, by, bw, UI.s(19)))
	bl.draw(ci, Vector2(x + UI.s(6), by + UI.s(1)), col)
	x += bw + UI.s(8)
	if str(row.get("flag", "")) == "conflict":
		var fl := _line(id + "|flag", I18n.t("Conflict"), font, fs_small, 120.0 * UI.scale)
		var fw := fl.get_line_width() + UI.s(12)
		draw_style_box(AppTheme.pill(Color(AppTheme.WARNING, 0.2), 8, Color.TRANSPARENT, 0, 0, 0), Rect2(x, by, fw, UI.s(19)))
		fl.draw(ci, Vector2(x + UI.s(6), by + UI.s(1)), AppTheme.WARNING)
		x += fw + UI.s(8)
	elif str(row.get("flag", "")) == "new":
		var nl := _line(id + "|new", I18n.t("New##inbox note"), font, fs_small, 120.0 * UI.scale)
		var nw := nl.get_line_width() + UI.s(12)
		draw_style_box(AppTheme.pill(AppTheme.ACCENT, 8, Color.TRANSPARENT, 0, 0, 0), Rect2(x, by, nw, UI.s(19)))
		nl.draw(ci, Vector2(x + UI.s(6), by + UI.s(1)), Color.WHITE)
		x += nw + UI.s(8)
	var right := w - pad
	var tags := _tags_text(row)
	if not tags.is_empty() and right - x > UI.s(150):
		var gl := _line(id + "|tags", tags, font, fs_small, minf((right - x) * 0.42, UI.s(170)))
		var gw := minf(gl.get_line_width(), gl.width)
		gl.draw(ci, Vector2(right - gw, by + UI.s(1)), AppTheme.FAINT)
		right -= gw + UI.s(10)
	var snippet := _snippet(id)
	if not snippet.is_empty() and right - x > UI.s(30):
		var sl := _line(id + "|snip|" + str(snippet.hash()), snippet, font, fs_small, right - x)
		sl.draw(ci, Vector2(x, by + UI.s(1)), AppTheme.MUTED)


func _draw_compact(i: int, rect: Rect2) -> void:
	var row := _rows[i]
	var id := str(row["id"])
	var ci := get_canvas_item()
	var w := rect.size.x
	var y := rect.position.y
	var pad := float(UI.s(12))
	var font := get_theme_font("font", "Label")
	var fs := get_theme_font_size("font_size", "Label")
	var fs_small := get_theme_font_size("font_size", "Small")
	_row_bg(i, rect, id)
	var type := str(row.get("type", "note"))
	var ix := pad + _indent(row)
	draw_texture(UI.icon(_icon(row), 14, type_color(type)), Vector2(ix, y + (rect.size.y - UI.s(14)) * 0.5))
	var x := ix + UI.s(22)
	var right := w - pad
	var time_text := str(row.get("time", ""))
	if not time_text.is_empty():
		var tt := _line(id + "|time", time_text, font, fs_small, 200.0 * UI.scale)
		tt.draw(ci, Vector2(right - tt.get_line_width(), y + (rect.size.y - tt.get_size().y) * 0.5), AppTheme.FAINT)
		right -= tt.get_line_width() + UI.s(10)
	if str(row.get("flag", "")) == "conflict":
		draw_texture(UI.icon("triangle-alert", 13, AppTheme.WARNING), Vector2(right - UI.s(13), y + (rect.size.y - UI.s(13)) * 0.5))
		right -= UI.s(20)
	var title := str(row.get("title", ""))
	var tl := _line(id + "|ctitle", title if not title.is_empty() else I18n.t("Untitled##note"), font, fs, right - x)
	if row.has("badge") and right - x - minf(tl.get_line_width(), tl.width) > UI.s(90):
		var cb := _line(id + "|cbadge|" + _badge(row), _badge(row), font, fs_small, UI.s(120))
		right -= cb.get_line_width() + UI.s(10)
		cb.draw(ci, Vector2(right + UI.s(4), y + (rect.size.y - cb.get_size().y) * 0.5), type_color(type))
		tl = _line(id + "|ctitle", title, font, fs, right - x)
	tl.draw(ci, Vector2(x, y + (rect.size.y - tl.get_size().y) * 0.5), AppTheme.TEXT if not title.is_empty() else AppTheme.MUTED)
	var used := minf(tl.get_line_width(), tl.width)
	var tags := _tags_text(row)
	if not tags.is_empty() and right - x - used > UI.s(70):
		var gl := _line(id + "|ctags", tags, font, fs_small, right - x - used - UI.s(14))
		gl.draw(ci, Vector2(x + used + UI.s(12), y + (rect.size.y - gl.get_size().y) * 0.5), AppTheme.FAINT)


func _draw_card(i: int, rect: Rect2) -> void:
	var row := _rows[i]
	var id := str(row["id"])
	var ci := get_canvas_item()
	var font := get_theme_font("font", "Label")
	var bold := get_theme_font("font", "H3")
	var fs_title := get_theme_font_size("font_size", "H3")
	var fs_small := get_theme_font_size("font_size", "Small")
	var is_sel := _sel.has(id)
	var bg := AppTheme.SURFACE2.lightened(0.04) if i == _hover and not is_sel else AppTheme.SURFACE2
	if is_sel:
		bg = AppTheme.SURFACE2.lerp(AppTheme.ACCENT, 0.14)
	var border := AppTheme.ACCENT if id == _selected and is_sel else (AppTheme.ACCENT_DIM if is_sel else AppTheme.BORDER)
	draw_style_box(AppTheme.frame(bg, 9, border, 1.5 if is_sel else 1.0, 0, 0), rect)
	var pad := float(UI.s(11))
	var x := rect.position.x + pad
	var y := rect.position.y + pad
	var w := rect.size.x - pad * 2.0
	var type := str(row.get("type", "note"))
	var col := type_color(type)
	# head: type icon + label, time on the right
	draw_texture(UI.icon(_icon(row), 15, col), Vector2(x, y))
	var time_text := str(row.get("time", ""))
	var time_w := 0.0
	if not time_text.is_empty():
		var tt := _line(id + "|time", time_text, font, fs_small, 200.0 * UI.scale)
		time_w = tt.get_line_width() + UI.s(6)
		tt.draw(ci, Vector2(rect.end.x - pad - tt.get_line_width(), y - UI.s(1)), AppTheme.FAINT)
	var bl := _line(id + "|cbadge|" + _badge(row), _badge(row), font, fs_small, w - UI.s(22) - time_w)
	bl.draw(ci, Vector2(x + UI.s(21), y - UI.s(1)), col)
	if str(row.get("flag", "")) == "conflict":
		var bx := x + UI.s(21) + minf(bl.get_line_width(), bl.width) + UI.s(8)
		if bx + UI.s(13) < rect.end.x - pad - time_w:
			draw_texture(UI.icon("triangle-alert", 13, AppTheme.WARNING), Vector2(bx, y + UI.s(1)))
	y += UI.s(24)
	# title (up to two lines)
	var title := str(row.get("title", ""))
	var tp := _para(id + "|ptitle", title if not title.is_empty() else I18n.t("Untitled##note"), bold, fs_title, w, 2)
	tp.draw(ci, Vector2(x, y), AppTheme.TEXT if not title.is_empty() else AppTheme.MUTED)
	y += tp.get_size().y + UI.s(5)
	# tags at the bottom
	var bottom := rect.end.y - pad
	var tags := _tags_text(row)
	if not tags.is_empty():
		var gl := _line(id + "|ptags", tags, font, fs_small, w)
		bottom -= gl.get_size().y
		gl.draw(ci, Vector2(x, bottom), col.lerp(AppTheme.MUTED, 0.55))
		bottom -= UI.s(5)
	# preview: as many lines as fit
	var preview := str(preview_provider.call(id)) if preview_provider.is_valid() else _snippet(id)
	var line_h := font.get_height(fs_small)
	var max_lines := int(floor((bottom - y) / maxf(1.0, line_h)))
	if not preview.is_empty() and max_lines >= 1:
		var pp := _para("%s|prev|%d|%d" % [id, preview.hash(), max_lines], preview, font, fs_small, w, max_lines)
		pp.draw(ci, Vector2(x, y), AppTheme.MUTED)


func _draw_header() -> void:
	var ci := get_canvas_item()
	var font := get_theme_font("font", "Label")
	var fs_small := get_theme_font_size("font_size", "Small")
	var h := _top()
	draw_rect(Rect2(0, 0, size.x, h), AppTheme.SURFACE)
	draw_rect(Rect2(0, h - 1.0, size.x, 1.0), AppTheme.BORDER)
	for c: Dictionary in _columns():
		var key := str(c["key"])
		var x := float(c["x"])
		var cw := float(c["w"])
		var active := key == sort_column
		if key == _hover_col:
			draw_rect(Rect2(x, 0, cw, h - 1.0), Color(1, 1, 1, 0.05))
		var tl := _line("__head|" + key, I18n.t(str(c["title"])), font, fs_small, cw - UI.s(30))
		var color := AppTheme.TEXT if active else AppTheme.MUTED
		tl.draw(ci, Vector2(x + UI.s(12), (h - tl.get_size().y) * 0.5), color)
		if active:
			var ax := x + UI.s(12) + minf(tl.get_line_width(), tl.width) + UI.s(4)
			draw_texture(UI.icon("arrow-up" if sort_ascending else "arrow-down", 12, AppTheme.ACCENT), Vector2(ax, (h - UI.s(12)) * 0.5))
		if x > 0.0:
			draw_rect(Rect2(x, UI.s(6), 1.0, h - UI.s(12)), Color(AppTheme.BORDER, 0.7))


func _draw_table_row(i: int, rect: Rect2) -> void:
	var row := _rows[i]
	var id := str(row["id"])
	var ci := get_canvas_item()
	var font := get_theme_font("font", "Label")
	var fs := get_theme_font_size("font_size", "Label")
	var fs_small := get_theme_font_size("font_size", "Small")
	var y := rect.position.y
	var h := rect.size.y
	if i % 2 == 1:
		draw_rect(rect, Color(1, 1, 1, 0.018))
	_row_bg(i, rect, id)
	var type := str(row.get("type", "note"))
	var pad := float(UI.s(12))
	for c: Dictionary in _columns():
		var x := float(c["x"]) + pad
		var cw := float(c["w"]) - pad - UI.s(6)
		match str(c["key"]):
			"title":
				x += _indent(row)
				cw -= _indent(row)
				draw_texture(UI.icon(_icon(row), 14, type_color(type)), Vector2(x, y + (h - UI.s(14)) * 0.5))
				var title := str(row.get("title", ""))
				var flag_w := float(UI.s(18)) if str(row.get("flag", "")) == "conflict" else 0.0
				var tl := _line(id + "|ttitle", title if not title.is_empty() else I18n.t("Untitled##note"), font, fs, cw - UI.s(22) - flag_w)
				tl.draw(ci, Vector2(x + UI.s(22), y + (h - tl.get_size().y) * 0.5), AppTheme.TEXT if not title.is_empty() else AppTheme.MUTED)
				if flag_w > 0.0:
					draw_texture(UI.icon("triangle-alert", 13, AppTheme.WARNING), Vector2(x + UI.s(22) + minf(tl.get_line_width(), tl.width) + UI.s(5), y + (h - UI.s(13)) * 0.5))
			"type":
				var bl := _line(id + "|ttype|" + _badge(row), _badge(row), font, fs_small, cw)
				bl.draw(ci, Vector2(x, y + (h - bl.get_size().y) * 0.5), type_color(type))
			"folder":
				var folder := str(row.get("folder_label", row.get("folder", "")))
				# too long: shorten the leading part so the folder itself stays readable
				var cut := folder.find(" › ")
				if cut > 8 and font.get_string_size(folder, HORIZONTAL_ALIGNMENT_LEFT, -1, fs_small).x > cw:
					folder = folder.substr(0, 7).strip_edges() + "…" + folder.substr(cut)
				var fl := _line(id + "|tfolder", folder if not folder.is_empty() else "–", font, fs_small, cw)
				fl.draw(ci, Vector2(x, y + (h - fl.get_size().y) * 0.5), AppTheme.MUTED if not folder.is_empty() else AppTheme.FAINT)
			"tags":
				var tags := _tags_text(row)
				if not tags.is_empty():
					var gl := _line(id + "|ttags", tags, font, fs_small, cw)
					gl.draw(ci, Vector2(x, y + (h - gl.get_size().y) * 0.5), AppTheme.MUTED)
			"mtime":
				var tt := _line(id + "|time", str(row.get("time", "")), font, fs_small, cw)
				tt.draw(ci, Vector2(x, y + (h - tt.get_size().y) * 0.5), AppTheme.FAINT)
