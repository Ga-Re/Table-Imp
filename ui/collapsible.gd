class_name Collapsible
extends Container
## Animated collapse/expand wrapper for ONE child control. The child keeps its natural size and
## is clipped while the wrapper's own minimum size is tweened — a smooth fold instead of a jump.
##
##   var c := Collapsible.new()          # or UI.collapsible(content, expanded)
##   c.add_child(content)
##   c.expanded = false                  # animates (set_expanded(false, false) = instant)
##
## vertical = true folds the height (sections), false folds the width (side panes, docks).

signal toggled(expanded: bool)

const DURATION := 0.18

var vertical := true
var expanded: bool:
	get:
		return _expanded
	set(value):
		set_expanded(value, true)

var _expanded := true

var _t := 1.0
var _tween: Tween


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_PASS


func set_expanded(value: bool, animate: bool = true) -> void:
	if value == _expanded and (_tween == null or not _tween.is_valid()):
		_set_t(1.0 if value else 0.0)
		return
	_expanded = value
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var target := 1.0 if value else 0.0
	# A collapsed Collapsible hides itself, so ask the parent whether the fold would be seen.
	var parent := get_parent() as CanvasItem
	var shown := is_inside_tree() and (parent == null or parent.is_visible_in_tree()) and (_t > 0.001 or not visible or is_visible_in_tree())
	if not animate or not shown or DisplayServer.get_name() == "headless":
		_set_t(target)
	else:
		if value:
			visible = true
		_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tween.tween_method(_set_t, _t, target, DURATION)
	toggled.emit(value)


func is_expanded() -> bool:
	return _expanded


func _set_t(v: float) -> void:
	_t = v
	visible = v > 0.001
	for c in get_children():
		if c is Control:
			(c as Control).modulate.a = clampf(v * 1.4, 0.0, 1.0)
	update_minimum_size()
	queue_sort()


func _get_minimum_size() -> Vector2:
	var ms := Vector2.ZERO
	for c in get_children():
		if c is Control and (c as Control).visible:
			ms = ms.max((c as Control).get_combined_minimum_size())
	return Vector2(ms.x, ms.y * _t) if vertical else Vector2(ms.x * _t, ms.y)


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		for c in get_children():
			if c is Control:
				var ms := (c as Control).get_combined_minimum_size()
				var sz := Vector2(maxf(size.x, ms.x), ms.y) if vertical else Vector2(ms.x, maxf(size.y, ms.y))
				if vertical and (c as Control).size_flags_vertical & Control.SIZE_EXPAND and _t >= 1.0:
					sz.y = maxf(size.y, ms.y)
				if not vertical and (c as Control).size_flags_horizontal & Control.SIZE_EXPAND and _t >= 1.0:
					sz.x = maxf(size.x, ms.x)
				fit_child_in_rect(c as Control, Rect2(Vector2.ZERO, sz))
