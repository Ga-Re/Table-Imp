class_name StartRow
extends Control
## The tiles of the start screen (app/views/dashboard_view.gd) in one of three layouts (`mode`):
##   "line" one row that grows to the right · "flow" as many tiles side by side as fit, in rows · "list" one below the other
## Each tile sits in a slot that this control places itself: a tile that the search or the world filter hides fades out
## and the others move up smoothly; a tile shown again fades in. replace() swaps all of them (tabs, views, order): the
## old tiles fade out downwards, the new ones fade in one after the other.
##   row.add_heading("Ardmoor")      row.add_tile(card, "c:<id>", shown)      row.filter(func(key: String) -> bool: …)
##   row.replace(build)
## A heading belongs to the tiles after it and is shown while one of them is (the tiles "new" and "none" do not count).
## Without motion (setting start_motion off) everything happens at once.

const DUR := 0.34
## Delay between the tiles fading in one after the other (at most STAGGER_MAX tiles wait).
const STAGGER := 0.045
const STAGGER_MAX := 12
## Height of a heading and the extra room before the next group (logical px).
const HEAD_H := 28.0
const GROUP_GAP := 16.0
## Tiles that belong to no group.
const LOOSE := ["new", "none"]

var motion := true
var mode := "line"
## Room between the tiles (logical px).
var gap := Vector2(20, 12)
var _slots: Array[Control] = []
var _busy := 0                        # tweens running (App.set_continuous while > 0, see is_animating)
var _swap: Tween
var _queued := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	resized.connect(func() -> void: _arrange(false))


func is_animating() -> bool:
	return _busy > 0


func _tiles() -> Array:
	return _slots.filter(func(s: Control) -> bool: return not bool(s.get_meta("head")))


func keys() -> Array:
	return _tiles().map(func(s: Control) -> String: return str(s.get_meta("key")))


## Keys of the tiles shown now.
func shown_keys() -> Array:
	return _tiles().filter(func(s: Control) -> bool: return bool(s.get_meta("on"))).map(func(s: Control) -> String: return str(s.get_meta("key")))


## Texts of the headings shown now.
func shown_headings() -> Array:
	return _slots.filter(func(s: Control) -> bool: return bool(s.get_meta("head")) and bool(s.get_meta("on"))).map(func(s: Control) -> String: return str(s.get_meta("key")))


func clear() -> void:
	for s: Control in _slots:
		_kill(s)
		remove_child(s)
		s.queue_free()
	_slots.clear()


func add_tile(tile: Control, key: String, shown: bool = true) -> void:
	_add(tile, key, shown, false)


func add_heading(text: String) -> void:
	var l := UI.label(text, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.custom_minimum_size.y = UI.s(HEAD_H)
	_add(l, text, false, true)


func _add(tile: Control, key: String, shown: bool, head: bool) -> void:
	var slot := Control.new()
	slot.name = "Slot"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.set_meta("key", key)
	slot.set_meta("on", shown)
	slot.set_meta("head", head)
	slot.visible = shown
	slot.add_child(tile)
	tile.modulate.a = 1.0 if shown else 0.0
	tile.minimum_size_changed.connect(_arrange_soon)
	add_child(slot)
	_slots.append(slot)
	_arrange_soon()


## Places the tiles again (after `mode` or `gap` changed).
func arrange() -> void:
	_arrange(false)


func _arrange_soon() -> void:
	if not _queued:
		_queued = true
		(func() -> void:
			_queued = false
			_arrange(false)).call_deferred()


func _ready() -> void:
	_arrange(false)

# ================================================================ layout

## Headings are shown while a tile of their group is.
func _update_headings() -> void:
	var head: Control = null
	for s: Control in _slots:
		if bool(s.get_meta("head")):
			head = s
			head.set_meta("want", false)
		elif head != null and bool(s.get_meta("on")) and not LOOSE.has(str(s.get_meta("key"))):
			head.set_meta("want", true)
	for s: Control in _slots:
		if bool(s.get_meta("head")):
			s.set_meta("on", bool(s.get_meta("want")))


## Puts every slot where it belongs. animate: tiles that move or change between shown and hidden do so smoothly.
func _arrange(animate: bool) -> void:
	_update_headings()
	var g := Vector2(UI.s(gap.x), UI.s(gap.y))
	var heads := _slots.any(func(s: Control) -> bool: return bool(s.get_meta("head")) and bool(s.get_meta("on")))
	var x := 0.0
	var y := 0.0
	var row_h := 0.0                     # height of the row being filled (flow), of the tallest tile (line)
	var last_h := 0.0
	var top := float(UI.s(HEAD_H)) if heads else 0.0
	var open: Control = null             # the heading whose group is being placed (line)
	var open_x := 0.0
	var delay := 0
	var width := maxf(size.x, 1.0)
	for s: Control in _slots:
		var tile := s.get_child(0) as Control
		var ms := tile.get_combined_minimum_size()
		var on := bool(s.get_meta("on"))
		var key := str(s.get_meta("key"))
		var at := Vector2(x, y)
		var sz := ms
		if bool(s.get_meta("head")):
			if on:
				if mode == "line":
					if x > 0.0:
						x += UI.s(GROUP_GAP)
					at = Vector2(x, 0)
					open = s
					open_x = x
				else:
					if x > 0.0:
						y += row_h + g.y
						x = 0.0
						row_h = 0.0
					if y > 0.0:
						y += UI.s(GROUP_GAP * 0.5)
					at = Vector2(0, y)
					y += ms.y + UI.s(4)
				sz = Vector2(width, ms.y)
		elif mode == "line":
			at = Vector2(x, top)
			if on:
				if LOOSE.has(key):
					open = null
				x += ms.x + g.x
				row_h = maxf(row_h, ms.y)
				if open != null:
					open.size.x = x - g.x - open_x
					(open.get_child(0) as Control).size.x = open.size.x
		elif mode == "list":
			at = Vector2(0, y)
			sz = Vector2(width, ms.y)
			if on:
				y += ms.y + g.y
		else:
			# as many as fit, the room left over is shared out between them
			var n := maxi(1, floori((width + g.x) / (ms.x + g.x)))
			sz.x = floorf((width - g.x * (n - 1)) / n)
			if tile.has_method("height_for"):
				sz.y = float(tile.call("height_for", sz.x))
			elif last_h > 0.0:
				sz.y = last_h             # "New …": as high as the tiles
			if on:
				if x > 0.0 and x + sz.x > width + 1.0:
					x = 0.0
					y += row_h + g.y
					row_h = 0.0
				at = Vector2(x, y)
				x += sz.x + g.x
				row_h = maxf(row_h, sz.y)
				if tile.has_method("height_for"):
					last_h = sz.y
		var fresh := on and not s.visible and not bool(s.get_meta("head"))
		_put(s, at, sz, on, animate, delay * STAGGER)
		if fresh:
			delay = mini(delay + 1, STAGGER_MAX)
	var need := Vector2(maxf(0.0, x - g.x), top + row_h)
	if mode == "list":
		need = Vector2(0, maxf(0.0, y - g.y))
	elif mode != "line":
		need = Vector2(0, y + row_h)
	if custom_minimum_size != need:
		custom_minimum_size = need


func _put(slot: Control, at: Vector2, sz: Vector2, on: bool, animate: bool, delay: float) -> void:
	var tile := slot.get_child(0) as Control
	var was: bool = slot.get_meta("shown", slot.visible)
	var from: Vector2 = slot.get_meta("at", at)
	slot.set_meta("shown", on)
	slot.set_meta("at", at)
	slot.size = sz
	if tile.size != sz:
		tile.size = sz
	if not animate or not motion or not is_inside_tree():
		if from != at or was != on or not slot.has_meta("tw"):
			if was != on or str(slot.get_meta("tw_kind", "")) != "in":
				_kill(slot)
				tile.modulate.a = 1.0 if on else 0.0
				tile.scale = Vector2.ONE
				slot.visible = on
			slot.position = at
		return
	if was == on and from == at:
		return
	if was == on and not on:
		slot.position = at
		return
	_kill(slot)
	tile.position = Vector2.ZERO
	tile.pivot_offset = sz * 0.5
	var tw := _tween(slot, "move")
	if on:
		if not was:
			slot.position = at
			slot.visible = true
			tile.modulate.a = 0.0
			tile.scale = Vector2(0.94, 0.94)
		tw.tween_property(slot, "position", at, DUR)
		tw.tween_property(tile, "modulate:a", 1.0, DUR).set_delay(delay if not was else 0.0)
		tw.tween_property(tile, "scale", Vector2.ONE, DUR).set_delay(delay if not was else 0.0)
	else:
		tw.tween_property(tile, "modulate:a", 0.0, DUR * 0.55)
		tw.tween_property(tile, "scale", Vector2(0.94, 0.94), DUR * 0.55)
	tw.chain().tween_callback(func() -> void:
		_busy -= 1
		slot.remove_meta("tw")
		slot.visible = on
		slot.position = at
		tile.scale = Vector2.ONE)


func _tween(slot: Control, kind: String) -> Tween:
	var tw := slot.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_busy += 1
	slot.set_meta("tw", tw)
	slot.set_meta("tw_kind", kind)
	return tw


func _kill(slot: Control) -> void:
	if slot.has_meta("tw"):
		var tw: Tween = slot.get_meta("tw")
		if tw != null and tw.is_valid():
			tw.kill()
			_busy -= 1
		slot.remove_meta("tw")

# ================================================================ search and swap

## Shows the tiles `keep(key)` is true for; the others fade out and the ones after them move up.
func filter(keep: Callable) -> void:
	for s: Control in _slots:
		if not bool(s.get_meta("head")):
			s.set_meta("on", bool(keep.call(str(s.get_meta("key")))))
	_arrange(true)


## Replaces every tile: the old ones fade out, `build` adds the new ones (add_tile), which fade in one after the other.
func replace(build: Callable) -> void:
	if _swap != null and _swap.is_valid():
		_swap.kill()
		_busy -= 1
	_swap = null
	if not motion or not is_inside_tree() or _slots.is_empty():
		_rebuild(build, false)
		return
	_busy += 1
	_swap = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	for s: Control in _slots:
		_kill(s)
		var tile := s.get_child(0) as Control
		_swap.tween_property(tile, "modulate:a", 0.0, 0.16)
		_swap.tween_property(tile, "position:y", UI.s(12), 0.16)
	_swap.chain().tween_callback(func() -> void:
		_busy -= 1
		_swap = null
		_rebuild(build, true))


func _rebuild(build: Callable, fade_in: bool) -> void:
	clear()
	build.call()
	_arrange(false)
	if not fade_in or not motion:
		return
	var n := 0
	for s: Control in _slots:
		if not bool(s.get_meta("on")):
			continue
		var tile := s.get_child(0) as Control
		tile.modulate.a = 0.0
		tile.position.y = UI.s(16)
		var tw := _tween(s, "in")
		tw.tween_property(tile, "modulate:a", 1.0, DUR).set_delay(n * STAGGER)
		tw.tween_property(tile, "position:y", 0.0, DUR + 0.06).set_delay(n * STAGGER)
		tw.chain().tween_callback(func() -> void:
			_busy -= 1
			s.remove_meta("tw"))
		n = mini(n + 1, STAGGER_MAX)
