class_name MapFitHost
extends Node
## wave 11 (KEY fitsession): runs a MapFitSession on a MapView — the glue every host (map editor, Play, the library
## dialog, tests) shares. It owns the GM-only parts and nothing else:
##   * the gizmo (crosshair / highlighted cell / handles) on view.tool_overlay (LAYER_TOOL: this view only — not the
##     loupe, not the TV);
##   * the helper grid (view.set_grid_helper: GM layer, hairline; the map grid on the TV is untouched);
##   * the loupe (MapLoupe) and the step bar (MapFitBar) as children of `ui_parent` (a Control over the map);
##   * INPUT FIRST: it listens to view.gui_input (emitted before MapView's own handling) and accepts what the session
##     uses — left button, motion while dragging, pinch in SIZE, ⌥+wheel, keys while the view has focus. Hosts whose
##     keys arrive elsewhere call handle_key(e). Space + left drag is left to MapView (it pans; fitsession-fix).
##   * the grid type chooser follows the session (also when ⌘Z / Back undo a grid-type change: session.grid_restored →
##     opts.on_grid_type(old type), so the host's own grid follows too).
## The live result goes through opts.apply_pose (default: the map image `session.target.id` of the view's document is
## updated in place — what a test / library dialog wants; the editor wraps it in its transaction, Play in a scene
## override). When the session ends, everything is removed again and `finished(ok, result)` fires (result = session.
## result()). The caller makes the ONE undo step of the session from it (or rolls back on cancel).

signal finished(ok: bool, result: Dictionary)

const GIZMO_COLOR := Color("#e0a84a")
const HELPER_COLOR := Color(1.0, 0.32, 0.78, 0.9)   # pink: readable on dark and light pictures, unlike the gizmo amber

var view: MapView
var session: MapFitSession
var bar: MapFitBar
var loupe: MapLoupe
var ui_parent: Control
var gizmo: MapDrawNode
var gizmo_color := GIZMO_COLOR
var helper_color := HELPER_COLOR

var _opts: Dictionary = {}
var _running := false
var _helper_key := ""


## Create a host as a child of `ui_parent` and start it. opts:
##   apply_pose     Callable(pose)        live preview (default: update the view's map image target.id)
##   options        Array                 bar check boxes of the host [{id, label, value, tooltip}]
##   on_option      Callable(id, on)
##   on_grid_type   Callable(type)        the grid type chooser is editable only with it (else shown read-only)
##   grid_type_reason  String (English)   tooltip of a read-only grid type
##   show_grid_type bool (default true)
##   color          Color                 gizmo colour
##   helper_color   Color                 helper grid colour
##   embedded       bool                  the host has its own Back / Next / Done / Cancel (MapFitBar.set_embedded)
##   extra          Control               embedded: shown in the bar instead of those buttons
static func open(p_view: MapView, p_session: MapFitSession, p_ui_parent: Control, opts: Dictionary = {}) -> MapFitHost:
	var h := MapFitHost.new()
	h.name = "MapFitHost"
	p_ui_parent.add_child(h)
	h.start(p_view, p_session, p_ui_parent, opts)
	return h


func start(p_view: MapView, p_session: MapFitSession, p_ui_parent: Control, opts: Dictionary = {}) -> void:
	view = p_view
	session = p_session
	ui_parent = p_ui_parent
	_opts = opts
	gizmo_color = opts.get("color", GIZMO_COLOR) if opts.get("color") is Color else GIZMO_COLOR
	helper_color = opts.get("helper_color", HELPER_COLOR) if opts.get("helper_color") is Color else HELPER_COLOR
	if not session.apply_pose.is_valid():
		session.apply_pose = opts["apply_pose"] if opts.get("apply_pose") is Callable else _default_apply
	session.px = view.get_px_size()
	session.ui_scale = UI.scale
	session.view_rect = view.get_view_rect()
	# gizmo on the tool layer
	gizmo = MapDrawNode.new()
	gizmo.name = "FitGizmo"
	gizmo.material = MapView.unshaded_material()
	gizmo.draw_fn = func(ci: MapDrawNode) -> void: session.draw(ci, view.get_px_size() * UI.scale, gizmo_color)
	view.tool_overlay.add_child(gizmo)
	# loupe + bar
	loupe = MapLoupe.new()
	loupe.name = "FitLoupe"
	ui_parent.add_child(loupe)
	loupe.setup(view)
	loupe.set_zoom(session.loupe_zoom)
	bar = MapFitBar.new()
	bar.name = "FitBar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.offset_top = UI.s(10)
	ui_parent.add_child(bar)
	if bool(opts.get("embedded", false)):
		bar.set_embedded(opts.get("extra") as Control)
		session.goes_on = true
	bar.set_options(opts.get("options", []) if opts.get("options") is Array else [])
	bar.set_grid_type_visible(bool(opts.get("show_grid_type", true)))
	_sync_grid_type()
	_connect_bar()
	session.changed.connect(_on_changed)
	session.finished.connect(_on_finished)
	session.grid_restored.connect(_on_grid_restored)
	view.gui_input.connect(_on_view_input)
	view.view_changed.connect(_on_view_changed)
	ui_parent.resized.connect(_on_resized)
	bar.resized.connect(_update_loupe)
	_running = true
	_apply_helper()
	_on_resized()
	bar.sync(session)
	bar.show_bar(true)
	view.grab_focus()
	_on_changed()


func running() -> bool:
	return _running


func _connect_bar() -> void:
	bar.step_chosen.connect(func(s: int) -> void:
		session.go_to(s)
		bar.sync(session))
	bar.back_pressed.connect(func() -> void: session.back())
	bar.next_pressed.connect(func() -> void: session.next())
	bar.done_pressed.connect(func() -> void: session.done())
	bar.cancel_pressed.connect(func() -> void: session.cancel())
	bar.aspect_lock_toggled.connect(func(on: bool) -> void: session.set_aspect_lock(on))
	bar.loupe_zoom_chosen.connect(func(k: int) -> void: session.set_loupe_zoom(k))
	bar.show_grid_toggled.connect(func(on: bool) -> void: session.set_show_grid(on))
	bar.two_crossings_toggled.connect(func(on: bool) -> void: session.set_two_mode(on))
	bar.cells_changed.connect(func(c: int, r: int) -> void:
		session.two_cols = c
		session.two_rows = r
		_on_changed())
	bar.free_rotation_toggled.connect(func(on: bool) -> void: session.two_free = on)
	bar.option_toggled.connect(func(id: String, on: bool) -> void:
		if _opts.get("on_option") is Callable:
			(_opts["on_option"] as Callable).call(id, on))
	bar.grid_type_chosen.connect(func(t: String) -> void:
		if _opts.get("on_grid_type") is Callable:
			(_opts["on_grid_type"] as Callable).call(t)
		_sync_grid_type())


func _sync_grid_type() -> void:
	var editable := _opts.get("on_grid_type") is Callable
	var reason := str(_opts.get("grid_type_reason", "The map's grid type is set in the grid settings."))
	if editable:
		reason = "" if session.step == MapFitSession.OFFSET else "Changing the grid type starts again at step 1 (Offset)."
	bar.set_grid_type(session.scene_type(), editable, reason)


## ⌘Z / Back undid a grid-type change: the host's own grid goes back too (its set_grid call only adopts it).
func _on_grid_restored(g: Dictionary) -> void:
	if _opts.get("on_grid_type") is Callable:
		(_opts["on_grid_type"] as Callable).call(str(g.get("type", "square")))


## Keys for hosts whose key events do not reach the view (true = consumed).
func handle_key(e: InputEvent) -> bool:
	if not _running or not (e is InputEventKey):
		return false
	session.px = view.get_px_size()
	return session.key(e as InputEventKey)


func _on_view_input(e: InputEvent) -> void:
	if not _running:
		return
	session.px = view.get_px_size()
	if _leave_to_pan(e):
		return
	var pos := view.get_local_mouse_position()
	if e is InputEventMouse:
		pos = (e as InputEventMouse).position
	if e is InputEventMagnifyGesture:
		pos = (e as InputEventMagnifyGesture).position
	if session.input(e, view.screen_to_map(pos)):
		view.accept_event()


## Space + left drag pans the view (MapView's own handling, ARCH §6k D9) — never a session drag (fitsession-fix).
func _leave_to_pan(e: InputEvent) -> bool:
	if e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := e as InputEventMouseButton
		if mb.pressed:
			return Input.is_key_pressed(KEY_SPACE) and session.dragging == ""
		return view.is_panning()
	if e is InputEventMouseMotion:
		return view.is_panning()
	return false


func _on_view_changed() -> void:
	if not _running:
		return
	session.px = view.get_px_size()
	session.view_rect = view.get_view_rect()
	gizmo.queue_redraw()
	_update_loupe()


func _on_changed() -> void:
	if not _running:
		return
	gizmo.queue_redraw()
	_sync_grid_type()
	loupe.set_zoom(session.loupe_zoom)
	if session.show_grid != view.is_grid_helper_on():
		_apply_helper()
	elif session.show_grid:
		view.refresh_grid_helper(session.picture_bounds().grow(view.get_cell_px() * 2.0))
	if view.is_grid_helper_on() and _helper_key != var_to_str(session.grid):
		_apply_helper()
	bar.sync(session)
	_update_loupe()


func _apply_helper() -> void:
	_helper_key = var_to_str(session.grid)
	if session.show_grid:
		view.set_grid_helper(true, {"grid": session.grid, "color": helper_color, "width_px": 1.0,
			"cover": session.picture_bounds().grow(view.get_cell_px() * 2.0)})
	else:
		view.set_grid_helper(false)


func _on_resized() -> void:
	if bar != null:
		bar.fit_width(ui_parent.size.x)
	_update_loupe()


## The loupe beside its focus point (in ui_parent px), kept out of the bar; hidden when the focus is off screen.
func _update_loupe() -> void:
	if not _running or loupe == null:
		return
	var f := session.loupe_focus()
	var sp := view.map_to_screen(f)
	var inside := Rect2(Vector2.ZERO, view.size).has_point(sp)
	loupe.show_loupe(inside and session.active())
	if not inside:
		return
	loupe.set_focus(f)
	var to_ui := ui_parent.get_global_transform().affine_inverse() * view.get_global_transform()
	var anchor := to_ui * sp
	var top := 0.0
	if bar != null and bar.visible:
		# the bar's height settles a frame after a width change (its rows wrap): never give it more than half the host
		top = minf(bar.position.y + bar.size.y + UI.s(8), ui_parent.size.y * 0.5)
	var host := Rect2(Vector2(0, top), Vector2(ui_parent.size.x, maxf(loupe.size.y, ui_parent.size.y - top)))
	loupe.place_near(anchor, host)


func _default_apply(pose: Dictionary) -> void:
	var id := str(session.target.get("id", ""))
	var d := view.find_item("image", id)
	if d.is_empty():
		return
	for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
		if pose.has(k):
			d[k] = pose[k]
	view.update_item("image", id)


func _on_finished(ok: bool) -> void:
	var res := session.result()
	stop()
	finished.emit(ok, res)


## Remove the GM parts (the session is not changed). Called when the session ends; hosts may call it to abort.
func stop() -> void:
	if not _running:
		return
	_running = false
	if view.gui_input.is_connected(_on_view_input):
		view.gui_input.disconnect(_on_view_input)
	if view.view_changed.is_connected(_on_view_changed):
		view.view_changed.disconnect(_on_view_changed)
	if ui_parent.resized.is_connected(_on_resized):
		ui_parent.resized.disconnect(_on_resized)
	if session.changed.is_connected(_on_changed):
		session.changed.disconnect(_on_changed)
	if session.finished.is_connected(_on_finished):
		session.finished.disconnect(_on_finished)
	if session.grid_restored.is_connected(_on_grid_restored):
		session.grid_restored.disconnect(_on_grid_restored)
	view.set_grid_helper(false)
	if is_instance_valid(gizmo):
		gizmo.queue_free()
	if is_instance_valid(loupe):
		loupe.queue_free()
	if is_instance_valid(bar):
		bar.fade_out_and_free()
	queue_free()
