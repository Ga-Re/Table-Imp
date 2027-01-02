class_name DrawnList
extends ScrollContainer
## A long list that is drawn instead of built from controls: only the rows in view cost anything, the rest is a number.
## The owner says how a row looks and what its parts (a star, a switch, a pencil) are; clicks, hover, keys, tooltips and
## dragging come back with the row and the part.
##
##   var l := DrawnList.new()
##   l.paint = func(r: Rect2, row: Dictionary, hot: bool, part: String) -> void: l.put(row.text, …)
##   l.part = func(r: Rect2, row: Dictionary, at: Vector2) -> String: return "star" if … else ""
##   l.clicked.connect(func(row: Dictionary, part: String, twice: bool) -> void: …)
##   l.set_rows([[46.0, {"id": "a"}], [28.0, {"head": "Today"}]])       heights in design pixels; "head" = no row to click

signal clicked(row: Dictionary, part: String, twice: bool)
signal asked(row: Dictionary)                 # right click
signal key(event: InputEventKey)              # accept_event() on `sheet` when it was used

var paint := Callable()                       # (rect, row, hot, part)
var part := Callable()                        # (rect, row, at) -> String
var tip := Callable()                         # (row, part) -> String
var drag := Callable()                        # (row, part) -> Variant
var sheet: Sheet
var _blocks: Array = []                       # [Rect2, row]
var _hover := -1
var _part := ""
var _pressed := -1
var _pressed_part := ""
var _lines := {}
var _wanted := Callable()                     # reveal() of a row that is not laid out yet


class Sheet extends Control:
	var list: DrawnList

	func _draw() -> void:
		list._paint()

	func _gui_input(event: InputEvent) -> void:
		list._on_input(event)

	func _get_tooltip(at: Vector2) -> String:
		return list._tip(at)

	func _get_drag_data(at: Vector2) -> Variant:
		return list._drag(at)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT:
			list._point(-1, "")
		elif what == NOTIFICATION_DRAG_BEGIN:
			list._pressed = -1


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	sheet = Sheet.new()
	sheet.list = self
	sheet.name = "Sheet"
	sheet.focus_mode = Control.FOCUS_CLICK
	sheet.mouse_filter = Control.MOUSE_FILTER_PASS
	sheet.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	sheet.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sheet.resized.connect(_wide)
	add_child(sheet)
	get_v_scroll_bar().value_changed.connect(func(_v: float) -> void:
		_hover = -1
		sheet.queue_redraw())


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and sheet != null:
		_lines.clear()
		sheet.queue_redraw()
	elif what == NOTIFICATION_RESIZED and sheet != null:         # a taller list shows more rows
		sheet.queue_redraw()
	elif what == NOTIFICATION_SORT_CHILDREN and _wanted.is_valid():
		_show_wanted.call_deferred()                                 # not now: a container that is being sorted misses it


## [[height, row], …] from top to bottom.
func set_rows(rows: Array) -> void:
	_blocks.clear()
	_hover = -1
	var y := 0.0
	for p: Array in rows:
		var h := float(UI.s(float(p[0])))
		_blocks.append([Rect2(0, y, sheet.size.x, h), p[1]])
		y += h
	sheet.custom_minimum_size.y = y
	sheet.queue_redraw()


func rows() -> Array:
	return _blocks.map(func(b: Array) -> Dictionary: return b[1]).filter(func(d: Dictionary) -> bool: return not d.has("head"))


func redraw() -> void:
	sheet.queue_redraw()


## Where a row lies on the sheet; an empty rect when it is not there.
func rect_of(fits: Callable) -> Rect2:
	for b: Array in _blocks:
		if not (b[1] as Dictionary).has("head") and fits.call(b[1]):
			return b[0]
	return Rect2()


## Scrolls so that the row can be seen; right after set_rows or while the list is hidden it happens as soon as it is laid out.
func reveal(fits: Callable) -> void:
	_wanted = fits
	_show_wanted()


func _show_wanted() -> void:
	# scrolling before the new height is laid out would leave the scroll bar with the old one
	if not _wanted.is_valid() or not is_visible_in_tree() or get_v_scroll_bar().max_value < sheet.custom_minimum_size.y - 1.0:
		return
	var r := rect_of(_wanted)
	_wanted = Callable()
	if not r.has_area():
		return
	if r.position.y < scroll_vertical:
		scroll_vertical = int(r.position.y)
	elif r.end.y > scroll_vertical + size.y:
		scroll_vertical = int(r.end.y - size.y)


func _wide() -> void:
	for b: Array in _blocks:
		b[0] = Rect2(0, (b[0] as Rect2).position.y, sheet.size.x, (b[0] as Rect2).size.y)
	sheet.queue_redraw()

# ================================================================ drawing, for `paint`

func _paint() -> void:
	if not paint.is_valid():
		return
	if _lines.size() > 800:
		_lines.clear()
	var top := float(scroll_vertical)
	for i in _blocks.size():
		var r: Rect2 = _blocks[i][0]
		if r.end.y < top:
			continue
		if r.position.y > top + size.y:
			break
		paint.call(r, _blocks[i][1], i == _hover, _part if i == _hover else "")


## The background of a row that is under the pointer or chosen.
func put_box(r: Rect2, on: bool, hot: bool) -> void:
	if on or hot:
		sheet.draw_style_box(get_theme_stylebox(("hovered_selected" if hot else "selected") if on else "hovered", "ItemList"), r.grow_individual(0, -1, 0, -1))


## Text in one line, cut with "…"; `at` = its left end (right end with `right`) at half height. -> its width
func put(text: String, at: Vector2, width: float, color: Color, variation := "", right := false) -> float:
	if text.is_empty() or width < UI.s(8):
		return 0.0
	var k := "%s|%d|%s" % [text, int(width), variation]
	var l: TextLine = _lines.get(k)
	if l == null:
		l = TextLine.new()
		var type := variation if not variation.is_empty() else "Label"
		l.add_string(text, get_theme_font("font", type), get_theme_font_size("font_size", type))
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.width = width
		_lines[k] = l
	var w := minf(width, l.get_line_width())
	l.draw(sheet.get_canvas_item(), Vector2(at.x - (w if right else 0.0), at.y - l.get_size().y * 0.5).round(), color)
	return w


func put_icon(icon: String, center: Vector2, px: float, color: Color) -> void:
	var tex := UI.icon(icon, px, color)
	sheet.draw_texture(tex, (center - tex.get_size() * 0.5).round())


## A small word in a frame, as "own" or "changed". `x` = its left end. -> its width
func put_badge(text: String, x: float, mid: float, color: Color) -> float:
	var font := get_theme_font("font", "Small")
	var px := get_theme_font_size("font_size", "Small")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x + UI.s(12)
	var h := float(UI.s(18))
	sheet.draw_style_box(AppTheme.sb(Color(color, 0.12), 9, Color(color, 0.45), 1, 0, 0), Rect2(x, mid - h * 0.5, w, h))
	put(text, Vector2(x + UI.s(6), mid), w, color, "Small")
	return w


## The switch of the design (CheckButton), centred.
func put_switch(center: Vector2, on: bool, faint := false) -> void:
	var tex := get_theme_icon("checked" if on else "unchecked", "CheckButton")
	sheet.draw_texture(tex, (center - tex.get_size() * 0.5).round(), Color(1, 1, 1, 0.45 if faint else 1.0))


func switch_size() -> Vector2:
	return get_theme_icon("checked", "CheckButton").get_size()

# ================================================================ pointer and keys

func _at(p: Vector2) -> int:
	for i in _blocks.size():
		if (_blocks[i][0] as Rect2).has_point(p):
			return i if not (_blocks[i][1] as Dictionary).has("head") else -1
	return -1


func _part_at(i: int, p: Vector2) -> String:
	return str(part.call(_blocks[i][0], _blocks[i][1], p)) if i >= 0 and part.is_valid() else ""


func _point(i: int, p: String) -> void:
	if i != _hover or p != _part:
		_hover = i
		_part = p
		sheet.queue_redraw()


func _on_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var i := _at(event.position)
		_point(i, _part_at(i, event.position))
		return
	if event is InputEventKey:
		if event.is_pressed():
			key.emit(event)
		return
	var mb := event as InputEventMouseButton
	if mb == null:
		return
	var i := _at(mb.position)
	if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and i >= 0:
		sheet.accept_event()
		asked.emit(_blocks[i][1])
	elif mb.button_index == MOUSE_BUTTON_LEFT:
		sheet.accept_event()
		if mb.pressed:
			_pressed = i
			_pressed_part = _part_at(i, mb.position)
			if mb.double_click and i >= 0:
				_pressed = -1
				clicked.emit(_blocks[i][1], _pressed_part, true)
		elif i >= 0 and i == _pressed and _pressed_part == _part_at(i, mb.position):
			_pressed = -1
			clicked.emit(_blocks[i][1], _pressed_part, false)


func _tip(p: Vector2) -> String:
	var i := _at(p)
	return str(tip.call(_blocks[i][1], _part_at(i, p))) if i >= 0 and tip.is_valid() else ""


func _drag(p: Vector2) -> Variant:
	var i := _at(p)
	return drag.call(_blocks[i][1], _part_at(i, p)) if i >= 0 and drag.is_valid() else null
