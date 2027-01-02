class_name AppHeader
extends Container
## The one page header: titles (title + subtitle) on the left, the actions on the right. While there is room every
## button stays visible; when there is not, the subtitle gives way first (it ends in "…"), then buttons move into a
## "⋯" menu from the back – the main action (Primary) last. Icon buttons, menus, pickers and labels never move (pickers
## shrink by themselves). The header only needs the room of what can never move, so it never widens a view.

var overflow_menu: MenuButton

var _titles: Control
var _slots: Array[Control] = []          # one wrapper per action (we fold the wrapper, the owner the button)
var _moved: Array[Control] = []
var _fit_w := -1.0
var _dirty := true
var _fitting := false


static func make(titles: Control, actions: Array) -> AppHeader:
	var h := AppHeader.new()
	h._titles = titles
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(titles)
	for a: Variant in actions:
		if a == null:
			continue
		var slot := HBoxContainer.new()          # no margins of its own: exactly the size of its button
		slot.add_theme_constant_override("separation", 0)
		slot.mouse_filter = Control.MOUSE_FILTER_PASS
		slot.add_child(a as Control)
		(a as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		(a as Control).visibility_changed.connect(h._mark)
		(a as Control).minimum_size_changed.connect(h._mark)
		h._slots.append(slot)
		h.add_child(slot)
	h.overflow_menu = MenuButton.new()
	h.overflow_menu.flat = true
	h.overflow_menu.icon = UI.icon("ellipsis", 18)
	h.overflow_menu.tooltip_text = I18n.t("More actions")
	h.overflow_menu.focus_mode = Control.FOCUS_NONE
	h.overflow_menu.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	h.overflow_menu.visible = false
	h.overflow_menu.about_to_popup.connect(h._fill_menu)
	h.overflow_menu.get_popup().id_pressed.connect(h._on_menu)
	h.add_child(h.overflow_menu)
	return h


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _enter_tree() -> void:
	if not App.language_changed.is_connected(refit):
		App.language_changed.connect(refit)


func _exit_tree() -> void:
	if App.language_changed.is_connected(refit):
		App.language_changed.disconnect(refit)


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		_layout()
	elif what == NOTIFICATION_THEME_CHANGED:
		_mark()


func refit() -> void:
	_mark()


## The buttons that sit in "⋯" right now.
func overflowed() -> Array:
	var out: Array = []
	for s: Control in _moved:
		out.append(_button(s))
	return out


func _mark() -> void:
	if _fitting:
		return
	_dirty = true
	queue_sort()
	update_minimum_size()


func _button(slot: Control) -> Control:
	return slot.get_child(0) as Control if slot.get_child_count() > 0 else null


func _shown(slot: Control) -> bool:
	var b := _button(slot)
	return b != null and b.visible


## Only plain buttons with a text move; icon buttons, menus, pickers and labels stay.
func _movable(slot: Control) -> bool:
	var b := _button(slot)
	return b is Button and not (b is MenuButton) and not (b is OptionButton) and not (b as Button).text.is_empty()


func _sep() -> float:
	return float(UI.s(8))


func _w(c: Control) -> float:
	return c.get_combined_minimum_size().x


func _get_minimum_size() -> Vector2:
	var w := _w(_titles) if _titles != null else 0.0
	var h := _titles.get_combined_minimum_size().y if _titles != null else 0.0
	var any_movable := false
	for s: Control in _slots:
		if not _shown(s):
			continue
		var b := _button(s)
		h = maxf(h, b.get_combined_minimum_size().y)
		if _movable(s):
			any_movable = true
		else:
			w += _sep() + _w(b)
	if any_movable and overflow_menu != null:
		w += _sep() + _w_menu()
	return Vector2(w, h)


## A hidden button measures just like a shown one. Never switch it on for this: _get_minimum_size() asks here, and every
## switch tells the header to measure again (since Godot 4.8 without end, until the app crashes).
func _w_menu() -> float:
	return _w(overflow_menu)


func _fit(w: float) -> void:
	_moved.clear()
	var need := _w(_titles)
	for s: Control in _slots:
		s.visible = true
		if _shown(s):
			need += _sep() + _w(_button(s))
	if need > w:
		var order: Array[Control] = []
		for i in range(_slots.size() - 1, -1, -1):
			var s := _slots[i]
			if _shown(s) and _movable(s) and str((_button(s) as Button).theme_type_variation) != "Primary":
				order.append(s)
		for i in range(_slots.size() - 1, -1, -1):
			var s := _slots[i]
			if _shown(s) and _movable(s) and str((_button(s) as Button).theme_type_variation) == "Primary":
				order.append(s)
		need += _sep() + _w_menu()
		for s: Control in order:
			if need <= w:
				break
			need -= _sep() + _w(_button(s))
			s.visible = false
			_moved.push_front(s)
	overflow_menu.visible = not _moved.is_empty()


func _layout() -> void:
	if _titles == null:
		return
	var w := size.x
	if _dirty or not is_equal_approx(w, _fit_w):
		_dirty = false
		_fit_w = w
		_fitting = true
		_fit(w)
		_fitting = false
	var h := size.y
	var x := w
	var right: Array[Control] = []
	for s: Control in _slots:
		if s.visible and _shown(s):
			right.append(s)
	if overflow_menu.visible:
		right.append(overflow_menu)
	for i in range(right.size() - 1, -1, -1):
		var c := right[i]
		var cw := _w(c)
		var ch := c.get_combined_minimum_size().y
		x -= cw
		fit_child_in_rect(c, Rect2(x, (h - ch) * 0.5, cw, ch))
		x -= _sep()
	fit_child_in_rect(_titles, Rect2(0, 0, maxf(0.0, x), h))


func _fill_menu() -> void:
	var pm := overflow_menu.get_popup()
	pm.clear()
	for i in _slots.size():
		var s := _slots[i]
		if not _moved.has(s) or not _shown(s):
			continue
		var b := _button(s) as Button
		if b.icon != null:
			pm.add_icon_item(b.icon, b.text, i)
		else:
			pm.add_item(b.text, i)
		pm.set_item_disabled(pm.item_count - 1, b.disabled)
		if not b.tooltip_text.is_empty():
			pm.set_item_tooltip(pm.item_count - 1, b.tooltip_text)


func _on_menu(id: int) -> void:
	if id < 0 or id >= _slots.size():
		return
	var b := _button(_slots[id]) as Button
	if b != null and not b.disabled:
		b.pressed.emit()
