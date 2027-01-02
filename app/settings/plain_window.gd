class_name PlainWindow
extends Window
## A window of its own beside the app: a real, non-exclusive window that may stay open or stand on another screen. Closing
## (⌘W, Esc) only hides it. It hangs under the tree root, so it survives the rebuild of the app window after a change of
## design or language and is then built anew on the same page (rebuild). Subclasses: SettingsWindow, WorldWindow.
##
## The view inside has open(args), current() (its page), scroll_of(page) and scroll_to(page, y).

var view: Control


## The script of the view, the title, and the app setting {x, y, w, h} with the place where it was closed.
func _view_path() -> String:
	return ""


func _title() -> String:
	return ""


func _place_key() -> String:
	return ""


## Size at first and the smallest one (logical px).
func _first_size() -> Vector2:
	return Vector2(1000, 720)


func _least() -> Vector2:
	return Vector2(840, 480)


## What the new view opens with after rebuild(), beside its page.
func _kept() -> Dictionary:
	return {}


## Another view of the app was opened from here (a link in a page): the app window comes to the front.
func give_way() -> void:
	if visible and not App.is_headless() and not get_tree().root.has_focus():
		get_tree().root.grab_focus()


func _init() -> void:
	visible = false
	transient = false
	exclusive = false
	wrap_controls = false
	close_requested.connect(close)
	window_input.connect(_on_input)


func _ready() -> void:
	rebuild()
	App.setting_changed.connect(func(key: String) -> void:
		if key == "ui_scale":
			_follow_scale.call_deferred())      # after the app window took it over
	files_dropped.connect(func(files: PackedStringArray) -> void:
		if not FileDrop.take(self, Platform.paths(files)):
			App.toast(I18n.t("These files do not fit here. Drop a picture onto a picture field."), "warning"))
	set_meta(FileDrop.HOOK, true)                # the drop is handled here, not once more by a picture field


func rebuild() -> void:
	var kept := _kept()
	var page := ""
	var y := 0
	if view != null:
		page = view.call("current")
		y = view.call("scroll_of", page)
		remove_child(view)
		view.queue_free()
	title = _title()
	view = (load(_view_path()) as GDScript).new()
	add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_follow_scale()
	if not page.is_empty():
		view.call("open", {"tab": page}.merged(kept))
		if y > 0:
			view.call("scroll_to", page, y)


## As large as the interface of the app: controls are built in UI.scale units, the rest is the factor of the app window.
func _follow_scale() -> void:
	var k := get_tree().root.content_scale_factor
	content_scale_factor = k
	var least := _least() * UI.scale * k
	if not App.is_headless():
		least = least.min(Vector2(DisplayServer.screen_get_usable_rect(_screen()).size) * 0.95)
	min_size = Vector2i(least)
	if size.x < min_size.x or size.y < min_size.y:
		size = size.max(min_size)
	_keep_focus_seen()


## At another size the pages are longer or shorter: the slider that was just moved stays in sight.
func _keep_focus_seen() -> void:
	for i in 3:
		await get_tree().process_frame
	var c := gui_get_focus_owner()
	if c == null or not c.is_visible_in_tree():
		return
	var up := c.get_parent()
	while up != null and up != self:
		if up is ScrollContainer:
			(up as ScrollContainer).ensure_control_visible(c)
			return
		up = up.get_parent()


func _screen() -> int:
	return current_screen if visible else get_tree().root.current_screen


func present() -> void:
	if not visible:
		var root := get_tree().root
		# beside an app in fullscreen a free window would open on another desktop
		transient = root.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
		_place(root)
		show()
	elif mode == Window.MODE_MINIMIZED:
		mode = Window.MODE_WINDOWED
	if not App.is_headless():
		grab_focus()


## Where it was closed, if that still lies on a screen, else in the middle of the app window.
func _place(root: Window) -> void:
	var saved: Variant = App.get_setting(_place_key(), {})
	if App.is_headless():
		size = Vector2i(_first_size() * UI.scale)
		return
	if saved is Dictionary and WindowState.fits(saved, WindowState.screen_rects(), min_size):
		initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		size = Vector2i(int(saved["w"]), int(saved["h"]))
		position = Vector2i(int(saved["x"]), int(saved["y"]))
		return
	var room := DisplayServer.screen_get_usable_rect(root.current_screen)
	var want := Vector2i((_first_size() * UI.scale * content_scale_factor).min(Vector2(room.size) * 0.92))
	size = want.max(min_size)
	initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
	var at := root.position + (root.size - size) / 2
	position = at.clamp(room.position, (room.end - size).max(room.position))


func close() -> void:
	_save()
	hide()


func _save() -> void:
	if visible and not App.is_headless() and mode == Window.MODE_WINDOWED:
		App.set_setting(_place_key(), {"x": position.x, "y": position.y, "w": size.x, "h": size.y})


func _notification(what: int) -> void:
	if what == NOTIFICATION_EXIT_TREE:
		_save()


func _on_input(event: InputEvent) -> void:
	if UI.is_cmd_key(event, KEY_W):
		close()
		set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		# Esc leaves a field first
		var f := gui_get_focus_owner()
		if f is LineEdit and (f as LineEdit).is_editing():
			return
		close()
		set_input_as_handled()
