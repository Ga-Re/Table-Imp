class_name Intro
extends RefCounted
## The introduction: a window with a few pages about a view (IntroWindow), opened with "?", the entry in the sidebar or by
## itself the first time a view is seen (setting AUTO), and the spotlight that shows the place in the app (IntroSpot).
##   Intro.open("play")            Intro.open("play", "fog")            Intro.toggle("wiki")

## App settings: does it open by itself · views whose introduction was shown.
const AUTO := "intro_auto"
const SEEN := "intro_seen"
## Seconds a new view is left alone before its introduction opens.
const PATIENCE := 0.8

static var _window: IntroWindow
static var _spot: IntroSpot


static func window() -> IntroWindow:
	return _window if is_instance_valid(_window) and not _window.is_queued_for_deletion() else null


static func spot() -> IntroSpot:
	return _spot if is_instance_valid(_spot) and not _spot.is_queued_for_deletion() else null


static func open(view: String, page: String = "") -> IntroWindow:
	close()
	if not IntroPages.has(view):
		view = ""
	mark(view)
	_window = IntroWindow.new()
	_window.setup(view, page)
	_over(_window)
	return _window


static func toggle(view: String) -> void:
	if window() != null or spot() != null:
		close()
	else:
		open(view)


static func close() -> void:
	for c: Control in [window(), spot()]:
		if c != null:
			c.queue_free()
	_window = null
	_spot = null


## The spotlight on what a page talks about; the introduction steps aside until it is called back.
static func show_place(page: Dictionary) -> void:
	close()
	_spot = IntroSpot.new()
	_spot.setup(page)
	_over(_spot)


## The root control of the app window (the shell), or the window itself without one.
static func shell() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree.current_scene is Control:
		return tree.current_scene
	var main := tree.root.get_node_or_null("Main")
	return main if main is Control else tree.root


static func _over(c: Control) -> void:
	shell().add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

# ---------------------------------------------------------------- by itself

static func enabled() -> bool:
	return bool(App.get_setting(AUTO, true))


static func seen(view: String) -> bool:
	return (App.get_setting(SEEN, []) as Array).has(view)


static func mark(view: String) -> void:
	if not seen(view):
		App.set_setting(SEEN, (App.get_setting(SEEN, []) as Array) + [view])


## Every introduction opens by itself again.
static func forget() -> void:
	App.set_setting(SEEN, [])
	App.set_setting(AUTO, true)


## A view was opened: its introduction follows the first time, when nothing else asks for attention.
static func offer(view: String) -> void:
	if not enabled() or seen(view) or not IntroPages.has(view) or App.is_headless() or OS.has_environment("DMC_WORKSPACE"):
		return
	var tree := Engine.get_main_loop() as SceneTree
	await tree.create_timer(PATIENCE).timeout
	var s := shell()
	if s.get("_current") == view and enabled() and not seen(view) and not busy():
		open(view)


static func busy() -> bool:
	if window() != null or spot() != null or WikiQuick.is_open() or not UI.open_dialogs().is_empty():
		return true
	var s := shell()
	var start: Variant = (s.get("_views") as Dictionary).get("dashboard") if s.get("_views") is Dictionary else null
	var setup: Variant = (start as Object).get("_setup") if start is Object else null
	return is_instance_valid(setup) and (setup as Control).is_visible_in_tree()
