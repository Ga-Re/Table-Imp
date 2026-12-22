class_name AppSidePane
extends Container
## A side panel left of a content area that can be folded to a narrow bar. The small button at the bottom of the panel
## (and at the same place on the bar) folds and unfolds it.
##   pinned (unfolded): the panel stands beside the content; the grip between them sets its width (double-click: default).
##   folded: only the bar is left (the panel slid out has the grip too). Pointing at it (or a button on it) slides the panel out over the content; it slides
##   back when the pointer leaves it, on a click outside or with Esc. It stays while something is typed in it, dragged, or
##   a menu is open.
##   pane.setup(side, content, [buttons for the top of the bar])   pane.width / pane.pinned   signal changed (to save them)

signal changed

## Tests: a pointer position (Vector2, global) in place of the real one (their window has neither focus nor a pointer).
static var test_pointer: Variant = null
const BAR_W := 44.0
const GRIP_W := 12.0
const MIN_W := 230.0
const MAX_W := 4000.0                  # in practice the window sets the limit (_free_px)
## The content keeps at least this width (logical px).
const CONTENT_MIN := 320.0
## Slid out over the content it may leave less of it free.
const FLY_MIN := 90.0
const PIN_TIME := 0.32
const FLY_TIME := 0.28
const OPEN_DELAY := 0.12
const CLOSE_DELAY := 0.35

var default_w := 320.0
var width := 320.0:                       # logical px
	set(v):
		width = clampf(v, MIN_W, MAX_W)
		queue_sort()
var pinned := true
## The short text beside the button at the bottom of the panel.
var status: Label
var _content: Control
var _clip: Control                        # what of the panel is seen (it slides out of the bar)
var _back: Panel                          # opaque ground and shadow of the panel over the content
var _side: PanelContainer
var _bar: PanelContainer
var _grip: Control
var _toggles: Array[Button] = []
var _dock := 1.0                          # 0 = folded … 1 = beside the content
var _fly := 1.0                           # 0 = in the bar … 1 = slid out
var _out := false                         # slid out (or on its way) while folded
var _tween: Tween
var _anim_key := "side_pane_%d" % get_instance_id()      # App.set_continuous while it slides
var _in_t := 0.0
var _out_t := 0.0
var _drag := false
var _drag_at := 0.0
var _drag_w := 0.0


func setup(side: Control, content: Control, bar_items: Array = []) -> AppSidePane:
	_content = content
	add_child(content)
	_back = Panel.new()
	_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_back)
	_clip = Control.new()
	_clip.name = "SideClip"
	_clip.clip_contents = true
	_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_clip)
	status = UI.muted("")
	status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.clip_text = true
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.add_theme_font_size_override("font_size", UI.s(12))
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side = UI.panel(UI.margin(UI.vbox([side, UI.hbox([_toggle(), status], 8)], 6), 8), "Card")
	_side.name = "SidePanel"
	_clip.add_child(_side)
	_bar = UI.panel(UI.vbox(bar_items + [UI.spacer(), _toggle()], 4), "Card")
	_bar.name = "SideBar"
	add_child(_bar)
	_grip = Control.new()
	_grip.name = "SideGrip"
	_grip.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_grip.tooltip_text = I18n.t("Drag to change the width of the side panel")
	_grip.gui_input.connect(_on_grip)
	_grip.mouse_entered.connect(_grip.queue_redraw)
	_grip.mouse_exited.connect(_grip.queue_redraw)
	_grip.draw.connect(func() -> void:
		var hot := _drag or Rect2(Vector2.ZERO, _grip.size).has_point(_grip.get_local_mouse_position())
		var h := float(UI.s(44 if hot or not pinned else 28))
		_grip.draw_rect(Rect2((_grip.size.x - UI.s(3)) * 0.5, (_grip.size.y - h) * 0.5, UI.s(3), h), Color(AppTheme.ACCENT if hot else AppTheme.TEXT, 0.8 if hot else (0.18 if pinned else 0.5))))
	add_child(_grip)
	set_pinned(pinned, false)
	return self


func _toggle() -> Button:
	var b := UI.icon_button("panel-left", "", func() -> void: set_pinned(not pinned), 16)
	b.name = "SideToggle"
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_toggles.append(b)
	return b


## Unfold beside the content (true) or fold to the narrow bar (false).
func set_pinned(on: bool, animate: bool = true) -> void:
	var was := pinned
	pinned = on
	_out = false
	_in_t = -0.6 if not on else 0.0         # the pointer is still on the button: do not slide out again at once
	for b: Button in _toggles:
		b.tooltip_text = I18n.t("Fold the side panel: it slides out when you point at the narrow bar") if on else I18n.t("Keep the side panel open beside the page")
	_run(1.0 if on else 0.0, 1.0 if on else 0.0, PIN_TIME if animate else 0.0)
	set_process(not on)
	set_process_input(not on)
	if was != on:
		changed.emit()


## Slide the folded panel out over the content (nothing to do when it stands beside it).
func slide_out() -> void:
	if not pinned and not _out:
		_out = true
		_out_t = 0.0
		_run(0.0, 1.0, FLY_TIME)


func slide_in() -> void:
	if not pinned and _out:
		_out = false
		_in_t = 0.0
		var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
		if f != null and _side.is_ancestor_of(f):
			f.release_focus()
		_run(0.0, 0.0, FLY_TIME)


## Is the panel seen (beside the content, or slid out)?
func is_open() -> bool:
	return pinned or _out


func _run(dock: float, fly: float, time: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
		App.set_continuous(_anim_key, false)
	if time <= 0.0 or not is_inside_tree() or not is_visible_in_tree() or DisplayServer.get_name() == "headless":
		_set_dock(dock)
		_set_fly(fly)
		return
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT if dock != _dock else Tween.EASE_OUT)
	_tween.tween_method(_set_dock, _dock, dock, time)
	_tween.tween_method(_set_fly, _fly, fly, time)
	App.set_continuous(_anim_key, true)      # low-processor mode sleeps after every frame: steady frames only like this
	_tween.chain().tween_callback(App.set_continuous.bind(_anim_key, false))


func _exit_tree() -> void:
	if _tween != null and _tween.is_valid():     # it ends here: the callback above would not come
		_tween.kill()
		_set_dock(1.0 if pinned else 0.0)
		_set_fly(1.0 if pinned or _out else 0.0)
	App.set_continuous(_anim_key, false)


func _set_dock(v: float) -> void:
	_dock = v
	queue_sort()


func _set_fly(v: float) -> void:
	_fly = v
	queue_sort()

# ================================================================ layout

func _get_minimum_size() -> Vector2:
	if _content == null:
		return Vector2.ZERO
	var c := _content.get_combined_minimum_size()
	return Vector2(c.x + UI.s(BAR_W + GRIP_W), maxf(c.y, UI.s(160)))


## Width of the panel now, px (a small window leaves the content its room).
func panel_px() -> float:
	return minf(UI.s(width), _free_px())


## The widest it can be now: beside the content that keeps its room, slid out nearly the whole width.
func _free_px() -> float:
	var keep := maxf(UI.s(CONTENT_MIN), _content.get_combined_minimum_size().x + UI.s(GRIP_W)) if _content != null else float(UI.s(CONTENT_MIN))
	return maxf(UI.s(MIN_W), size.x - lerpf(UI.s(FLY_MIN), keep, _dock))


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and _back != null:
		var sb := StyleBoxFlat.new()
		sb.bg_color = AppTheme.BG
		sb.set_corner_radius_all(UI.s(8))
		sb.shadow_color = Color(0, 0, 0, 0.45)
		sb.shadow_size = UI.s(18)
		_back.add_theme_stylebox_override("panel", sb)
	if what != NOTIFICATION_SORT_CHILDREN or _content == null:
		return
	var bar_w := maxf(UI.s(BAR_W), _bar.get_combined_minimum_size().x)
	var w := panel_px()
	var seen := lerpf(bar_w, w, _fly)
	var left := lerpf(bar_w, w, _dock) + UI.s(GRIP_W)
	fit_child_in_rect(_content, Rect2(left, 0, maxf(0.0, size.x - left), size.y))
	fit_child_in_rect(_bar, Rect2(0, 0, bar_w, size.y))
	_clip.position = Vector2.ZERO
	_clip.size = Vector2(seen, size.y)
	_side.size = Vector2(w, size.y)
	_side.position = Vector2(seen - w, 0)    # its right edge leads: it comes out of the bar like a drawer
	_back.position = Vector2.ZERO
	_back.size = Vector2(seen, size.y)
	_back.visible = _fly > 0.001 and _dock < 0.999
	_back.modulate.a = clampf(_fly * 4.0, 0.0, 1.0) * (1.0 - _dock)
	_clip.visible = _fly > 0.001
	_side.modulate.a = clampf(_fly * 2.5, 0.0, 1.0)
	_bar.visible = _fly < 0.999
	_bar.modulate.a = 1.0 - clampf(_fly * 2.5, 0.0, 1.0)
	_grip.visible = _dock > 0.999 or (_dock < 0.001 and _out and _fly > 0.98)
	fit_child_in_rect(_grip, Rect2(w if pinned else w - UI.s(GRIP_W) * 0.5, 0, UI.s(GRIP_W), size.y))


func _on_grip(e: InputEvent) -> void:
	if e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := e as InputEventMouseButton
		if mb.pressed and mb.double_click:
			_drag = false
			width = default_w
			changed.emit()
		elif mb.pressed:
			_drag = true
			_drag_at = get_global_mouse_position().x
			_drag_w = panel_px()
		elif _drag:
			_drag = false
			changed.emit()
		_grip.queue_redraw()
	elif e is InputEventMouseMotion and _drag:
		width = minf(_drag_w + get_global_mouse_position().x - _drag_at, _free_px()) / maxf(UI.scale, 0.01)

# ================================================================ sliding out

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var m: Vector2 = get_global_mouse_position() if test_pointer == null else test_pointer
	if not _out:
		if _bar.get_global_rect().has_point(m) and (test_pointer != null or get_window().has_focus()):
			_in_t += delta
			if _in_t >= OPEN_DELAY:
				slide_out()
		else:
			_in_t = 0.0
		return
	var f := get_viewport().gui_get_focus_owner()
	var typing := f != null and (f is LineEdit or f is TextEdit) and _side.is_ancestor_of(f)
	var on := Rect2(global_position, Vector2(panel_px() + UI.s(GRIP_W), size.y)).has_point(m)
	if on or typing or _drag or get_viewport().gui_is_dragging():
		_out_t = 0.0
		return
	_out_t += delta
	if _out_t >= CLOSE_DELAY:
		_out_t = 0.0
		if not _popup_open():
			slide_in()


## A click outside or Esc ends it at once (also while its search field has the focus).
func _input(e: InputEvent) -> void:
	if not _out or not is_visible_in_tree():
		return
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
		if not Rect2(global_position, Vector2(panel_px() + UI.s(GRIP_W), size.y)).has_point((e as InputEventMouseButton).position):
			slide_in()
	elif e.is_action_pressed("ui_cancel"):
		slide_in()
		get_viewport().set_input_as_handled()


## A menu or dialog is open: the pointer is over it, not over the panel.
func _popup_open() -> bool:
	for w: Node in get_tree().root.find_children("*", "Window", true, false):
		if (w as Window).visible and (w is Popup or w is AcceptDialog):
			return true
	return false
