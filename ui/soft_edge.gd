class_name SoftEdge
extends RefCounted
## Scroll areas fade out softly at an edge while there is more to see beyond it. The content itself turns see-through, so
## it looks right on every ground (patterns and gradients of the designs too).
##   UI.scroll() has it already · SoftEdge.on(scroll) for a ScrollContainer made by hand ·
##   box.add_child(SoftEdge.wrap(tree)) for Tree, ItemList and other controls that scroll by themselves.
##
## A mask by clip_children: such groups cannot be nested. So an area inside another soft one stays as it is, and nothing
## inside may use clip_children – round pictures are cut by SoftEdge.round_off() instead (PLAIN in the meta otherwise).

const HEIGHT := 40.0
const META := "soft_edge"
## Set on a scroll area (true) that must keep hard edges.
const PLAIN := "hard_edge"
const STEPS := 6

static var _round: Shader


## `scroll` fades at its upper and lower (or left and right) edge.
static func on(scroll: ScrollContainer) -> ScrollContainer:
	_watch(scroll, scroll.get_v_scroll_bar(), scroll.get_h_scroll_bar())
	return scroll


## A box around a control that scrolls by itself. It takes over how the control fills its place and hides with it.
static func wrap(c: Control) -> Control:
	var box := MarginContainer.new()
	box.name = "Soft"
	for side: String in ["left", "right", "top", "bottom"]:
		box.add_theme_constant_override("margin_" + side, 0)
	box.size_flags_horizontal = c.size_flags_horizontal
	box.size_flags_vertical = c.size_flags_vertical
	box.size_flags_stretch_ratio = c.size_flags_stretch_ratio
	box.visible = c.visible
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(c)
	c.visibility_changed.connect(func() -> void:
		if box.visible != c.visible:
			box.visible = c.visible)
	var v: ScrollBar = null
	var h: ScrollBar = null
	for n: Node in c.get_children(true):
		if n is VScrollBar:
			v = n
		elif n is HScrollBar:
			h = n
	if v != null:
		_watch(box, v, h)
	return box


static func _watch(area: Control, v: ScrollBar, h: ScrollBar) -> void:
	if area.has_meta(META):
		return
	area.set_meta(META, [v, h])
	var look := _look.bind(area)
	for bar: ScrollBar in [v, h]:
		if bar != null:
			bar.value_changed.connect(func(_x: float) -> void: look.call())
			bar.changed.connect(look)
	area.resized.connect(look)
	area.draw.connect(_mask.bind(area))


## How strongly the edges fade, 0..1: [near, far] of the direction it scrolls in (upper / lower, else left / right).
static func strength(area: Control) -> Vector2:
	var bars: Array = area.get_meta(META, [null, null])
	var bar := _bar(bars)
	if bar == null:
		return Vector2.ZERO
	var rest := bar.max_value - bar.page - bar.value
	return Vector2(clampf(bar.value / UI.s(HEIGHT), 0.0, 1.0), clampf(rest / UI.s(HEIGHT), 0.0, 1.0))


## Hard edges for a while (true), or soft ones again.
static func set_plain(area: Control, plain: bool) -> void:
	if plain:
		area.set_meta(PLAIN, true)
	elif area.has_meta(PLAIN):
		area.remove_meta(PLAIN)
	_look(area)


static func _bar(bars: Array) -> ScrollBar:
	for bar: Variant in bars:
		if is_instance_valid(bar) and (bar as ScrollBar).max_value - (bar as ScrollBar).page > 1.0:
			return bar
	return null


static func _nested(area: Control) -> bool:
	var up := area.get_parent()
	while up is Control:
		if (up as Control).clip_children != CanvasItem.CLIP_CHILDREN_DISABLED:
			return true
		if up.has_meta(META) and not up.has_meta(PLAIN):
			return true
		up = up.get_parent()
	return false


static func _look(area: Control) -> void:
	if not is_instance_valid(area) or not area.is_inside_tree():
		return
	var wanted := strength(area) != Vector2.ZERO and not area.has_meta(PLAIN) and not _nested(area)
	area.clip_children = CanvasItem.CLIP_CHILDREN_ONLY if wanted else CanvasItem.CLIP_CHILDREN_DISABLED
	if wanted:
		area.queue_redraw()


## What the area shows of its content: all of it in the middle and under the scroll bar, less and less towards an edge.
static func _mask(area: Control) -> void:
	if area.clip_children != CanvasItem.CLIP_CHILDREN_ONLY:
		return
	var by := strength(area)
	var bars: Array = area.get_meta(META)
	var bar := _bar(bars)
	var size := area.size
	if bar is HScrollBar:
		var strip := bar.size.y if bar.visible else 0.0
		var wide := minf(UI.s(HEIGHT), size.x * 0.2)
		_ramp(area, by, wide, size.x, func(a: float, b: float) -> Rect2: return Rect2(a, 0, b - a, size.y - strip), false)
		if strip > 0.0:
			area.draw_rect(Rect2(0, size.y - strip, size.x, strip), Color.WHITE)
		return
	var side := bar.size.x if bar != null and bar.visible else 0.0
	var high := minf(UI.s(HEIGHT), size.y * 0.2)
	_ramp(area, by, high, size.y, func(a: float, b: float) -> Rect2: return Rect2(0, a, size.x - side, b - a), true)
	if side > 0.0:
		area.draw_rect(Rect2(size.x - side, 0, side, size.y), Color.WHITE)


static func _ramp(area: Control, by: Vector2, depth: float, length: float, at: Callable, down: bool) -> void:
	var near := depth if by.x > 0.0 else 0.0
	var far := depth if by.y > 0.0 else 0.0
	area.draw_rect(at.call(near, length - far), Color.WHITE)
	for i in STEPS:
		var a := float(i) / STEPS
		var b := float(i + 1) / STEPS
		if near > 0.0:
			_band(area, at.call(near * a, near * b), 1.0 - by.x * (1.0 - smoothstep(0.0, 1.0, a)), 1.0 - by.x * (1.0 - smoothstep(0.0, 1.0, b)), down)
		if far > 0.0:
			_band(area, at.call(length - far * b, length - far * a), 1.0 - by.y * (1.0 - smoothstep(0.0, 1.0, b)), 1.0 - by.y * (1.0 - smoothstep(0.0, 1.0, a)), down)


static func _band(area: Control, r: Rect2, from: float, to: float, down: bool) -> void:
	var a := Color(1, 1, 1, from)
	var b := Color(1, 1, 1, to)
	area.draw_polygon([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)], [a, a, b, b] if down else [a, b, b, a])

# ================================================================ round pictures

## Cuts a control that draws itself over its whole rect (TextureRect, AnimThumb) to round corners: one radius (px) or one
## per corner (upper left, upper right, lower right, lower left).
static func round_off(c: Control, radius: Variant) -> void:
	if _round == null:
		_round = load("res://ui/round_off.gdshader")
	var m := ShaderMaterial.new()
	m.shader = _round
	m.set_shader_parameter("radius", radius if radius is Vector4 else Vector4.ONE * float(radius))
	m.set_shader_parameter("box", c.size)
	c.material = m
	c.resized.connect(func() -> void: m.set_shader_parameter("box", c.size))
