class_name FileDrop
extends RefCounted
## Files dragged from the Finder onto a control (a picture field, a list, a dialog).
##   FileDrop.on(control, take)          take.call(PackedStringArray) -> bool: true = taken
##   AssetPicker.drop_on(control, filter, cb)   the same for a field that takes a library item (imports the file first)
## The control under the pointer decides: it, else the next one around it that takes files. What covers a field also keeps
## drops from it. Works in every window; the main window calls take() itself (app/main.gd) and goes on with the shown
## view, then the Library, when nobody takes the files. opts: {whole: true} = also for drops beside it in its dialog.

const KEY := "file_drop"
const HOOK := "file_drop_window"

## Tests: the pointer (px in the window) in place of the real one.
static var test_pos: Variant = null


static func on(c: Control, take_files: Callable, opts: Dictionary = {}) -> Control:
	var known := c.has_meta(KEY)
	c.set_meta(KEY, {"take": take_files, "whole": bool(opts.get("whole", false))})
	if not known:
		c.tree_entered.connect(_hook.bind(c))
		if c.is_inside_tree():
			_hook(c)
	return c


## Dialogs are windows of their own: the first field in one makes it listen.
static func _hook(c: Control) -> void:
	var w := c.get_window()
	if w == null or w == c.get_tree().root or w.has_meta(HOOK):
		return
	w.set_meta(HOOK, true)
	w.files_dropped.connect(func(files: PackedStringArray) -> void:
		if not take(w, Platform.paths(files)):
			App.toast(I18n.t("These files do not fit here. Drop a picture onto a picture field."), "warning"))


## Files were dropped on window w. -> did a control take them?
static func take(w: Window, files: PackedStringArray) -> bool:
	if files.is_empty():
		return false
	var pos: Vector2 = w.get_mouse_position() if test_pos == null else test_pos
	var n: Node = _pick(w, pos)
	while n != null and n != w:
		if n is Control and _offer(n as Control, files):
			return true
		n = n.get_parent()
	for c: Node in w.find_children("*", "Control", true, false):
		if c.has_meta(KEY) and bool((c.get_meta(KEY) as Dictionary)["whole"]) and c.get_window() == w and (c as Control).is_visible_in_tree():
			if _offer(c as Control, files):
				return true
	return false


static func _offer(c: Control, files: PackedStringArray) -> bool:
	if not c.has_meta(KEY) or (c is BaseButton and (c as BaseButton).disabled):
		return false
	var fn: Callable = (c.get_meta(KEY) as Dictionary)["take"]
	if not fn.is_valid() or not bool(fn.call(files)):
		return false
	if is_instance_valid(c) and c.is_inside_tree():
		_flash(c)
	return true


## The topmost control at pos that the pointer can reach.
static func _pick(n: Node, pos: Vector2) -> Control:
	var kids := n.get_children()
	kids.reverse()
	for layers: bool in [true, false]:         # canvas layers lie above
		for k: Node in kids:
			if k is Window or (k is CanvasLayer) != layers or (k is CanvasLayer and not (k as CanvasLayer).visible) \
					or (k is CanvasItem and not (k as CanvasItem).visible):
				continue
			var c := k as Control
			var inside := c != null and Rect2(Vector2.ZERO, c.size).has_point(c.get_global_transform_with_canvas().affine_inverse() * pos)
			if c != null and c.clip_contents and not inside:
				continue
			var hit := _pick(k, pos)
			if hit != null:
				return hit
			if inside and (c.mouse_filter != Control.MOUSE_FILTER_IGNORE or c.has_meta(KEY)):
				return c
	return null


## The field that took the files lights up for a moment.
static func _flash(c: Control) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var p := Panel.new()
	p.top_level = true
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := AppTheme.sb(Color(AppTheme.ACCENT, 0.18), 8, AppTheme.ACCENT, 2)
	p.add_theme_stylebox_override("panel", sb)
	c.get_window().add_child(p)
	p.global_position = c.get_global_rect().position
	p.size = c.size
	var tw := p.create_tween()
	tw.tween_property(p, "modulate:a", 0.0, 0.7).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_callback(p.queue_free)
