class_name TermPins
extends RefCounted
## Pinned term cards: they stay open at the right edge of the window – several stacked, newest on top, × closes
## one – and survive view changes for the session. Pinned cards keep their text short (it scrolls); when the stack is
## taller than the window the oldest pins go (fit()). Cards live in a CanvasLayer of the root window ("TermCards") that also
## hosts the hover card of TermHover.

const MAX := 5
const LAYER := 95

static var _metas := PackedStringArray()
static var _layer: CanvasLayer = null
static var _host: Control = null
static var _stack: VBoxContainer = null


## Links of the pinned cards, oldest first.
static func pinned() -> PackedStringArray:
	return _metas.duplicate()


static func is_pinned(meta: String) -> bool:
	return _metas.has(meta)


## Pin the card of a link (again = nothing). More than MAX: the oldest goes.
static func pin(meta: String) -> void:
	if meta.is_empty() or _metas.has(meta):
		return
	_metas.append(meta)
	while _metas.size() > MAX:
		_metas.remove_at(0)
	_refresh()


static func unpin(meta: String) -> void:
	var i := _metas.find(meta)
	if i < 0:
		return
	_metas.remove_at(i)
	_refresh()


static func clear() -> void:
	_metas.clear()
	_refresh()


## The full-window control of the card layer (created on first use; mouse passes through where there is no card).
static func host() -> Control:
	if is_instance_valid(_host):
		return _host
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	_layer = CanvasLayer.new()
	_layer.name = "TermCards"
	_layer.layer = LAYER
	_host = Control.new()
	_host.name = "Host"
	_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(_host)
	_stack = VBoxContainer.new()
	_stack.name = "Pins"
	_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_theme_constant_override("separation", UI.s(10))
	_stack.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_stack.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_stack.offset_right = -UI.s(16)
	_stack.offset_top = UI.s(64)
	_host.add_child(_stack)
	tree.root.add_child.call_deferred(_layer)
	return _host


## The card layer of another window (a dialog is a window of its own): hover cards of its labels appear there, under
## the pointer. The root window (or null) uses host().
static func host_for(w: Window) -> Control:
	var tree := Engine.get_main_loop() as SceneTree
	if w == null or tree == null or w == tree.root or not is_instance_valid(w):
		return host()
	var layer := w.get_node_or_null("TermCards") as CanvasLayer
	if layer == null:
		layer = CanvasLayer.new()
		layer.name = "TermCards"
		layer.layer = LAYER
		var h := Control.new()
		h.name = "Host"
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer.add_child(h)
		w.add_child(layer, false, Node.INTERNAL_MODE_BACK)
	return layer.get_node("Host") as Control


## The pinned card controls (tests).
static func cards() -> Array[TermCard]:
	var out: Array[TermCard] = []
	if is_instance_valid(_stack):
		for c in _stack.get_children():
			if c is TermCard and not c.is_queued_for_deletion():
				out.append(c)
	return out


static func _refresh() -> void:
	if host() == null:
		return
	for c in _stack.get_children():
		_stack.remove_child(c)
		c.queue_free()
	for k in range(_metas.size() - 1, -1, -1):
		var card := TermCard.build(_metas[k], "pinned")
		card.close_pressed.connect(unpin)
		_stack.add_child(card)
	fit.call_deferred()


## Drop the oldest pins while the stack does not fit the window (the newest always stays).
static func fit() -> void:
	if not is_instance_valid(_stack) or not _stack.is_inside_tree() or _metas.size() < 2:
		return
	var room := _stack.get_viewport_rect().size.y - _stack.offset_top - UI.s(16)
	if _stack.get_combined_minimum_size().y <= room:
		return
	_metas.remove_at(0)
	_refresh()
