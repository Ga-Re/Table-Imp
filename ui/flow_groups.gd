class_name FlowGroups
extends Container
## An option bar for any width: groups of controls next to each other. A group moves to the next row as a whole; only a
## group wider than the whole bar is broken up. So the same bar is one line above a map and a block in a side panel.
## `pinned` (a child) stays at the right end of the first row while there is room for it.

var gap := 14.0                    # between groups (logical px)
var row_gap := 4.0
var pinned: Control
var _w := -1.0


static func of(groups: Array, last: Control = null) -> FlowGroups:
	var f := FlowGroups.new()
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for g: Control in groups:
		f.add_child(g)
	if last != null:
		f.add_child(last)
		f.pinned = last
	return f


static func group(controls: Array, sep := 6.0) -> Group:
	var g := Group.new()
	g.sep = sep
	for c: Control in controls:
		g.add_child(c)
	return g


static func _shown(box: Node) -> Array:
	return box.get_children().filter(func(c: Node) -> bool: return c is Control and c.visible and not c.top_level)


## Width of everything in one row.
func natural() -> float:
	var out := 0.0
	for c: Control in _shown(self):
		if _wide(c) > 0.0:
			out += _wide(c) + UI.s(gap)
	return maxf(0.0, out - UI.s(gap))


func _wide(c: Control) -> float:
	return c.natural() if c is Group else c.get_combined_minimum_size().x


func _high(c: Control, w: float) -> float:
	return c.height_for(w) if c is Group else c.get_combined_minimum_size().y


## Where everything goes at this width: [[control, rect], …], the height last.
func _plan(w: float) -> Array:
	var out := []
	var room := w
	var kids := _shown(self).filter(func(c: Control) -> bool: return _wide(c) > 0.0)
	var pin := pinned != null and kids.has(pinned) and w - _wide(pinned) - UI.s(gap) >= UI.s(240)
	if pin:
		kids.erase(pinned)
		room -= _wide(pinned) + UI.s(gap)
	var y := 0.0
	var i := 0
	while i < kids.size() or (pin and y == 0.0):
		var row := []
		var x := 0.0
		var high := _high(pinned, _wide(pinned)) if pin and y == 0.0 else 0.0
		while i < kids.size():
			var c: Control = kids[i]
			var cw := minf(_wide(c), room)
			if x > 0.0 and x + cw > room + 0.5:
				break
			row.append([c, Rect2(x, y, cw, _high(c, cw))])
			high = maxf(high, row[-1][1].size.y)
			x += cw + UI.s(gap)
			i += 1
		if pin and y == 0.0:
			var pw := _wide(pinned)
			row.append([pinned, Rect2(w - pw, y, pw, _high(pinned, pw))])
		for e: Array in row:
			e[1].position.y += roundf((high - e[1].size.y) * 0.5)
		out.append_array(row)
		y += high + UI.s(row_gap)
	out.append(maxf(0.0, y - UI.s(row_gap)))
	return out


func _get_minimum_size() -> Vector2:
	var w := 0.0
	for c: Control in _shown(self):
		w = maxf(w, c.get_combined_minimum_size().x)
	return Vector2(w, _plan(size.x if size.x > 1.0 else 100000.0)[-1])


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		var plan := _plan(size.x)
		plan.pop_back()
		for e: Array in plan:
			fit_child_in_rect(e[0], e[1])
	elif what == NOTIFICATION_RESIZED and not is_equal_approx(_w, size.x):
		_w = size.x
		update_minimum_size()


## Controls that belong together.
class Group extends Container:
	var sep := 6.0
	var _sig := -1.0

	func natural() -> float:
		var out := 0.0
		for c: Control in FlowGroups._shown(self):
			out += c.get_combined_minimum_size().x + UI.s(sep)
		return maxf(0.0, out - UI.s(sep))

	func _rows(w: float) -> Array:
		var rows := [[]]
		var x := 0.0
		for c: Control in FlowGroups._shown(self):
			var cw := c.get_combined_minimum_size().x
			if x > 0.0 and x + cw > w + 0.5:
				rows.append([])
				x = 0.0
			rows[-1].append(c)
			x += cw + UI.s(sep)
		return rows

	func _row_h(row: Array) -> float:
		return row.reduce(func(h: float, c: Control) -> float: return maxf(h, c.get_combined_minimum_size().y), 0.0)

	func height_for(w: float) -> float:
		var out := 0.0
		for row: Array in _rows(w):
			out += _row_h(row) + UI.s(4)
		return maxf(0.0, out - UI.s(4))

	func _get_minimum_size() -> Vector2:
		var w := 0.0
		for c: Control in FlowGroups._shown(self):
			w = maxf(w, c.get_combined_minimum_size().x)
		return Vector2(w, 0.0)

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN:
			return
		var y := 0.0
		for row: Array in _rows(size.x):
			var h := _row_h(row)
			var x := 0.0
			for c: Control in row:
				var m := c.get_combined_minimum_size()
				fit_child_in_rect(c, Rect2(x, y, m.x, h) if c is Separator else Rect2(x, y + roundf((h - m.y) * 0.5), m.x, m.y))
				x += m.x + UI.s(sep)
			y += h + UI.s(4)
		# the bar only hears of a change of the least width by itself
		var sig := natural() * 1000.0 + height_for(100000.0)
		if not is_equal_approx(sig, _sig):
			_sig = sig
			var bar := get_parent() as FlowGroups
			if bar != null:
				bar.update_minimum_size()
				bar.queue_sort()
