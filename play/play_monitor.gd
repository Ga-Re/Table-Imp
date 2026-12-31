class_name PlayMonitor
extends Window
## The GM's control picture: a second look at the player display, on the GM's side of the table. It shows the very
## picture the players get (black, pause, codes and frozen included) – the finished picture is shown again, nothing is
## drawn twice. Above the picture a bar tells the state and switches pause, black and freeze.
##   where     "window" (a window to place freely, its place is remembered) or a screen's index (fills that screen)
##   upright   a turned player display is shown the right way up for the GM (off: turned exactly as on the display)
## Opened and closed on its own (open / close), whether or not the player display runs.

const SETTING := "play_monitor"
const BAR_H_PX := 40

static var _inst: PlayMonitor

var _dot: PlayTvMenu.Dot
var _state: Label
var _hint: Label
var _buttons := {}                 # "ready" / "blackout" / "freeze" -> Button
var _picture: Picture
var _fills_screen := false
var _save_timer: Timer


## {where: "window" or a screen index, upright: bool, pos: [x, y], size: [w, h]}.
static func settings() -> Dictionary:
	var out := {"where": "window", "upright": true, "pos": [], "size": []}
	var saved: Variant = App.get_setting(SETTING, {})
	if saved is Dictionary:
		for key: String in out.keys():
			if (saved as Dictionary).has(key):
				out[key] = saved[key]
	if not (out["where"] is String):
		out["where"] = int(out["where"])
	return out


static func _store(key: String, value: Variant) -> void:
	var s := settings()
	s[key] = value
	App.set_setting(SETTING, s)


## The choices of "where": [[label, value], …] – a window, or one of the screens.
static func places() -> Array:
	var out: Array = [[I18n.t("Window##monitor"), "window"]]
	for s in Play.screens():
		out.append([str(s["label"]), int(s["index"])])
	return out


## The chosen place; a screen that is gone falls back to the window.
static func where() -> Variant:
	var w: Variant = settings()["where"]
	if w is int and (int(w) < 0 or int(w) >= Play.screen_count()):
		return "window"
	return w


static func set_where(value: Variant) -> void:
	_store("where", value)
	if is_open():
		close()
		open()
	else:
		Play.tv_changed.emit()


static func upright() -> bool:
	return bool(settings()["upright"])


static func set_upright(on: bool) -> void:
	_store("upright", on)
	if is_open():
		_inst._picture.queue_redraw()
	Play.tv_changed.emit()


static func is_open() -> bool:
	return is_instance_valid(_inst)


static func window() -> PlayMonitor:
	return _inst if is_open() else null


static func open() -> void:
	if is_open() or App.is_headless():
		return
	var m := PlayMonitor.new()
	_inst = m
	m.visible = false
	m._place()
	# it shows a finished picture again: waiting for its own screen's refresh as well would only slow every frame
	Play.add_child(m)
	if m._fills_screen:
		m.mode = Window.MODE_FULLSCREEN   # before it is shown, like the player display
	m.show()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED, m.get_window_id())
	# keep the keyboard on the GM window
	Play.get_tree().root.grab_focus.call_deferred()
	Play.tv_changed.emit()


## The player display was opened after the control picture: the control picture is drawn after it again, so it shows
## this frame's picture and not the one before.
static func follow_display() -> void:
	if not is_open():
		return
	var rid := _inst.get_viewport_rid()
	RenderingServer.viewport_set_active(rid, false)
	RenderingServer.viewport_set_active(rid, true)


static func close() -> void:
	if not is_open():
		return
	var m := _inst
	_inst = null
	m._remember()
	m.hide()
	m.queue_free()
	Play.tv_changed.emit()


static func toggle() -> void:
	if is_open():
		close()
	else:
		open()

## The switches pause, black and freeze ("ready" / "blackout" / "freeze" in `into`), here and in Play's panel.
static func switches(into: Dictionary) -> Array[Button]:
	var out: Array[Button] = []
	for def: Array in [["ready", "hourglass", "Pause##display", func(on: bool) -> void: Play.set_ready_screen(on)],
			["blackout", "eclipse", "Black##display", func(on: bool) -> void: Play.set_blackout(on, str(Play.tv["blackout_text"]))],
			["freeze", "snowflake", "Freeze##display", func(on: bool) -> void: Play.set_freeze(on)]]:
		var b := UI.button(I18n.t(str(def[2])), str(def[1]), Callable(), "Tool")
		b.name = str(def[0]).capitalize()
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.toggled.connect(def[3])
		into[def[0]] = b
		out.append(b)
	return out


static func sync_switches(buttons: Dictionary) -> void:
	for key: String in buttons:
		var b: Button = buttons[key]
		b.set_pressed_no_signal(bool(Play.tv[key]))
		b.disabled = key == "freeze" and not Play.is_player_window_open()

# ================================================================ the window

func _init() -> void:
	title = tr("Table Imp – Control picture")
	transient = false
	exclusive = false
	wrap_controls = false
	min_size = Vector2i(UI.s(360), UI.s(240))
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	UI.full_rect(bg)
	add_child(bg)
	_dot = PlayTvMenu.Dot.new()
	_dot.custom_minimum_size = UI.sv(12, 12)
	_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_state = UI.label("")
	_state.name = "State"
	_state.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint = UI.muted("")
	_hint.name = "Hint"
	_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.clip_text = true
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var bar := UI.hbox([_dot, _state, _hint], 8)
	bar.name = "Bar"
	for b in switches(_buttons):
		bar.add_child(b)
	var shut := UI.icon_button("x", I18n.t("Close the control picture"), func() -> void: PlayMonitor.close(), 16)
	shut.name = "Close"
	bar.add_child(shut)
	var top := UI.margin(bar, 10, 10, 6)
	top.custom_minimum_size.y = UI.s(BAR_H_PX)
	_picture = Picture.new()
	_picture.name = "Picture"
	_picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := UI.vbox([top, _picture], 0)
	UI.full_rect(box)
	add_child(box)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 1.0
	_save_timer.timeout.connect(_remember)
	add_child(_save_timer)


func _ready() -> void:
	close_requested.connect(func() -> void: PlayMonitor.close())
	size_changed.connect(func() -> void:
		if _save_timer.is_inside_tree():
			_save_timer.start())
	Play.tv_changed.connect(_refresh)
	Play.state_changed.connect(_refresh)
	_refresh()


func _exit_tree() -> void:
	Play.tv_changed.disconnect(_refresh)
	Play.state_changed.disconnect(_refresh)


## Size and place from the settings: a screen is filled, a window comes back where it was left.
func _place() -> void:
	var s := PlayMonitor.settings()
	var w: Variant = PlayMonitor.where()
	initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
	if w is int:
		_fills_screen = true
		borderless = false   # macOS hides a borderless one when the app loses the focus (see Play._open_window)
		position = DisplayServer.screen_get_position(int(w))
		size = DisplayServer.screen_get_size(int(w))
		current_screen = int(w)
		return
	var scr := DisplayServer.window_get_current_screen()
	var area := DisplayServer.screen_get_usable_rect(scr)
	var sz := Vector2i(UI.s(640), UI.s(360) + UI.s(BAR_H_PX))
	var at := area.position + (area.size - sz) / 2
	var saved_size: Array = s["size"] if s["size"] is Array else []
	var saved_pos: Array = s["pos"] if s["pos"] is Array else []
	if saved_size.size() == 2 and saved_pos.size() == 2:
		var r := Rect2i(Vector2i(int(saved_pos[0]), int(saved_pos[1])), Vector2i(int(saved_size[0]), int(saved_size[1])))
		# only where a screen still is: a window left on a monitor that is gone comes back in the middle
		for i in DisplayServer.get_screen_count():
			if DisplayServer.screen_get_usable_rect(i).encloses(r):
				sz = r.size
				at = r.position
				break
	size = sz
	position = at


func _remember() -> void:
	if _fills_screen or not is_inside_tree() or mode != Window.MODE_WINDOWED:
		return
	var s := PlayMonitor.settings()
	s["pos"] = [position.x, position.y]
	s["size"] = [size.x, size.y]
	App.set_setting(SETTING, s)


func _refresh() -> void:
	var st := PlayTvMenu.state()
	_dot.color = st["color"]
	_state.text = str(st["text"])
	_hint.text = PlayTvMenu.HINTS_T(st["key"])
	sync_switches(_buttons)
	_picture.queue_redraw()


## The player display's picture, as large as it fits, never cut.
class Picture extends Control:
	func _init() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	## Where the picture lies in this control (for checks).
	func picture_rect() -> Rect2:
		var w := Play.window
		if w == null:
			return Rect2()
		var l := _seen(w)
		var sc := minf(size.x / l.x, size.y / l.y)
		return Rect2((size - l * sc) * 0.5, l * sc)

	func _turn(w: PlayWindow) -> int:
		return w.rotation_deg if PlayMonitor.upright() else 0

	func _seen(w: PlayWindow) -> Vector2:
		var ts := Vector2(w.size)
		return Vector2(ts.y, ts.x) if _turn(w) % 180 != 0 else ts

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color.BLACK)
		var w := Play.window
		if w == null:
			var f := get_theme_default_font()
			var fs := int(UI.s(15))
			var text := I18n.t("The player display is closed.")
			var tw := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(f, Vector2((size.x - tw) * 0.5, size.y * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.MUTED)
			return
		var ts := Vector2(w.size)
		var r := picture_rect()
		var sc := r.size.x / _seen(w).x
		# the display turns its picture for the table; turned back, the GM reads it without tilting the head
		draw_set_transform(size * 0.5, deg_to_rad(-float(_turn(w))), Vector2.ONE)
		draw_texture_rect(w.get_texture(), Rect2(-ts * sc * 0.5, ts * sc), false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
