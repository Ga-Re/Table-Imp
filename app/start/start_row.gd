class_name StartRow
extends HBoxContainer
## The row of tiles of the start screen (app/views/dashboard_view.gd). Each tile sits in a slot whose width is animated:
## a tile that the search or the world filter hides fades out while its slot shrinks, so the tiles after it move up
## smoothly; a tile shown again grows its slot and fades in. replace() swaps the whole row (tabs "Campaigns | Worlds"):
## the old tiles fade out downwards, the new ones fade in one after the other.
##   row.add_tile(card, "c:<id>", shown)      row.filter(func(key: String) -> bool: …)      row.replace(build)
## Without motion (setting start_motion off) everything happens at once.

## Space after each tile (part of its slot, so a hidden tile leaves no gap).
const GAP := 20.0
const DUR := 0.34
## Delay between the tiles fading in one after the other.
const STAGGER := 0.045

var motion := true
var _slots: Array[Control] = []
var _busy := 0                        # tweens running (App.set_continuous while > 0, see is_animating)
var _swap: Tween


func _init() -> void:
	add_theme_constant_override("separation", 0)


func is_animating() -> bool:
	return _busy > 0


func keys() -> Array:
	return _slots.map(func(s: Control) -> String: return str(s.get_meta("key")))


## Keys of the tiles shown now.
func shown_keys() -> Array:
	return _slots.filter(func(s: Control) -> bool: return bool(s.get_meta("on"))).map(func(s: Control) -> String: return str(s.get_meta("key")))


func clear() -> void:
	for s: Control in _slots:
		remove_child(s)
		s.queue_free()
	_slots.clear()


func add_tile(tile: Control, key: String, shown: bool = true) -> void:
	var slot := Control.new()
	slot.name = "Slot"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.set_meta("key", key)
	slot.set_meta("on", shown)
	var ms := tile.get_combined_minimum_size()
	slot.set_meta("w", ms.x + UI.s(GAP))
	slot.custom_minimum_size = Vector2(ms.x + UI.s(GAP) if shown else 0.0, ms.y)
	slot.visible = shown
	slot.add_child(tile)
	tile.position = Vector2.ZERO
	tile.modulate.a = 1.0 if shown else 0.0
	tile.minimum_size_changed.connect(_fit.bind(slot))
	add_child(slot)
	_slots.append(slot)
	# the size only once the tile is in the tree: a tile lays itself out on `resized`, which is not sent outside it
	if tile.is_inside_tree():
		_fit(slot)
	else:
		tile.tree_entered.connect(_fit.bind(slot), CONNECT_ONE_SHOT | CONNECT_DEFERRED)


## A tile's size follows its own minimum size (never the slot's animated width).
func _fit(slot: Control) -> void:
	if not is_instance_valid(slot) or slot.get_child_count() == 0:
		return
	var tile := slot.get_child(0) as Control
	if not tile.is_inside_tree():
		return                            # a size set outside the tree sends no `resized`: wait for tree_entered
	var ms := tile.get_combined_minimum_size()
	tile.size = ms
	slot.set_meta("w", ms.x + UI.s(GAP))
	slot.custom_minimum_size.y = ms.y
	if bool(slot.get_meta("on")) and not slot.has_meta("tw"):
		slot.custom_minimum_size.x = ms.x + UI.s(GAP)


## Shows the tiles `keep(key)` is true for; the others fade out and their slots shrink.
func filter(keep: Callable) -> void:
	var n := 0
	for s: Control in _slots:
		var on := bool(keep.call(str(s.get_meta("key"))))
		if on != bool(s.get_meta("on")):
			_set_shown(s, on, n * STAGGER if on else 0.0)
			if on:
				n += 1


func _set_shown(slot: Control, on: bool, delay: float) -> void:
	slot.set_meta("on", on)
	var tile := slot.get_child(0) as Control
	var w := float(slot.get_meta("w"))
	_kill(slot)
	if not motion or not is_inside_tree():
		slot.visible = on
		slot.custom_minimum_size.x = w if on else 0.0
		tile.modulate.a = 1.0 if on else 0.0
		tile.scale = Vector2.ONE
		return
	slot.visible = true
	tile.pivot_offset = tile.size / 2.0
	var tw := slot.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_busy += 1
	slot.set_meta("tw", tw)
	if on:
		tile.scale = Vector2(0.94, 0.94)
		tw.tween_property(slot, "custom_minimum_size:x", w, DUR).set_delay(delay)
		tw.tween_property(tile, "modulate:a", 1.0, DUR).set_delay(delay + 0.08)
		tw.tween_property(tile, "scale", Vector2.ONE, DUR).set_delay(delay + 0.08)
	else:
		tw.tween_property(tile, "modulate:a", 0.0, DUR * 0.55)
		tw.tween_property(tile, "scale", Vector2(0.94, 0.94), DUR * 0.55)
		tw.tween_property(slot, "custom_minimum_size:x", 0.0, DUR).set_delay(0.06)
	tw.chain().tween_callback(func() -> void:
		_busy -= 1
		if is_instance_valid(slot):
			slot.remove_meta("tw")
			slot.visible = bool(slot.get_meta("on"))
			tile.scale = Vector2.ONE)


func _kill(slot: Control) -> void:
	if slot.has_meta("tw"):
		var tw: Tween = slot.get_meta("tw")
		if tw != null and tw.is_valid():
			tw.kill()
			_busy -= 1
		slot.remove_meta("tw")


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
	for s: Control in _slots:
		_kill(s)
	clear()
	build.call()
	if not fade_in or not motion:
		return
	var n := 0
	for s: Control in _slots:
		if not bool(s.get_meta("on")):
			continue
		var tile := s.get_child(0) as Control
		tile.modulate.a = 0.0
		tile.position.y = UI.s(16)
		var tw := s.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_busy += 1
		s.set_meta("tw", tw)
		tw.tween_property(tile, "modulate:a", 1.0, DUR).set_delay(n * STAGGER)
		tw.tween_property(tile, "position:y", 0.0, DUR + 0.06).set_delay(n * STAGGER)
		tw.chain().tween_callback(func() -> void:
			_busy -= 1
			if is_instance_valid(s):
				s.remove_meta("tw"))
		n += 1
