class_name LayerWheel
extends Control
## wave 10 (KEY assets): radial chooser in the style of the macOS radial menu (user decision D19) — a ring of separate,
## evenly spaced CIRCULAR buttons around a point (no pie segments), each a light grey disc with the dark line icon of
## its entry; a small grey close button with "×" in the middle cancels (Esc / a click outside too). The hovered or
## keyboard-focused button turns black with a white icon and a white rounded "pill" tooltip with a small downward
## pointer shows its name above it. No text on the ring. Opening / closing animate (scale + fade); the backdrop stays
## visible (a subtle dim only); soft shadows keep it readable on dark and light maps.
##
## Reusable: the drop layer chooser of Play and the map editor (library / Finder drops) and its follow-up choice
## "Token / Picture" (morph()). Keyboard: arrows / Tab move the focus, Enter / Space choose, 1–9 choose directly, Esc
## cancels. It lives on the owner's window above the view (a full-window control that swallows the input while open).
##
##   LayerWheel.open(owner, window_pos, [{id, label, icon}, …], func(id): …, {preselect, on_cancel})
##   wheel.morph(entries, preselect, on_pick)  — inside on_pick: keep the wheel open with other entries

signal picked(id: String)
signal cancelled

const BUTTON_D := 60.0          # logical px (D19: 56–64)
const CLOSE_D := 30.0
const ANIM := 0.16
const FILL := Color("#ebebee")
const FILL_HOT := Color("#111111")
const ICON := Color("#26272b")
const ICON_HOT := Color("#ffffff")
const CLOSE_FILL := Color("#c9c9ce")
const PILL := Color("#ffffff")
const PILL_TEXT := Color("#1c1c1f")

var entries: Array = []          # [{id, label, icon}]
var center := Vector2.ZERO       # in this control's (= the window's) coordinates
var focus_index := -1            # keyboard focus / preselection
var hover_index := -1            # -2 = the close button
var on_pick := Callable()
var on_cancel := Callable()

var _t := 0.0                    # 0 … 1 open animation
var _tween: Tween
var _closing := false
var _morphed := false
var _icons: Dictionary = {}


## Open a wheel on `owner`'s window at `window_pos` (window coordinates; e.g. owner.get_global_mouse_position()).
## opts: preselect (entry id that starts focused), on_cancel (Callable). Returns the wheel (already shown).
static func open(owner: Node, window_pos: Vector2, p_entries: Array, p_on_pick: Callable, opts: Dictionary = {}) -> LayerWheel:
	var w := LayerWheel.new()
	w.entries = p_entries.duplicate(true)
	w.on_pick = p_on_pick
	w.on_cancel = opts.get("on_cancel", Callable())
	w.center = window_pos
	w.focus_index = maxi(0, w._index_of(str(opts.get("preselect", ""))))
	var host: Node = owner.get_window() if owner != null and owner.is_inside_tree() else (Engine.get_main_loop() as SceneTree).root
	host.add_child(w)
	return w


## The wheel that is open right now (null = none) — tests / drivers answer it with choose().
static func current() -> LayerWheel:
	var root := (Engine.get_main_loop() as SceneTree).root
	for c in root.get_children():
		if c is LayerWheel and not (c as LayerWheel).is_closing():
			return c
	return null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	z_index = 100
	_clamp_center()
	grab_focus()
	_animate(1.0)


## Replace the entries while open (follow-up choice, e.g. Token / Picture after Characters). Call it from on_pick to
## keep the wheel open; p_on_pick receives the next choice.
func morph(p_entries: Array, preselect: String = "", p_on_pick: Callable = Callable()) -> void:
	entries = p_entries.duplicate(true)
	if p_on_pick.is_valid():
		on_pick = p_on_pick
	focus_index = maxi(0, _index_of(preselect))
	hover_index = -1
	_morphed = true
	_icons.clear()
	_clamp_center()
	_t = 0.35
	_animate(1.0)


## Choose an entry by id (as a click would). Tests / drivers use it too.
func choose(id: String) -> void:
	if _closing or _index_of(id) < 0:
		return
	_morphed = false
	picked.emit(id)
	if on_pick.is_valid():
		on_pick.call(id)
	if not _morphed:
		close()


func cancel() -> void:
	if _closing:
		return
	cancelled.emit()
	if on_cancel.is_valid():
		on_cancel.call()
	close()


func close() -> void:
	if _closing:
		return
	_closing = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not is_inside_tree() or App.is_headless():
		queue_free()
		return
	_animate(0.0, queue_free)


func is_closing() -> bool:
	return _closing


## Id of the entry that is focused (keyboard) — the preselected one right after opening.
func focused_id() -> String:
	return str(entries[focus_index]["id"]) if focus_index >= 0 and focus_index < entries.size() else ""


func _index_of(id: String) -> int:
	for i in entries.size():
		if str(entries[i].get("id", "")) == id:
			return i
	return -1

# ---------------------------------------------------------------- geometry

func _r() -> float:
	return UI.s(BUTTON_D) * 0.5


func ring_radius() -> float:
	var n := entries.size()
	if n <= 1:
		return 0.0
	if n == 2:
		return UI.s(62)
	# neighbouring buttons ~14 logical px apart: chord = 2 R sin(pi / n) >= D + gap
	return maxf(UI.s(64), (UI.s(BUTTON_D) + UI.s(14)) / (2.0 * sin(PI / n)))


## Centre of button i (fully open).
func button_center(i: int) -> Vector2:
	var n := entries.size()
	if n <= 1:
		return center
	var start := -PI * 0.5 if n != 2 else PI
	return center + Vector2.from_angle(start + TAU * i / n) * ring_radius()


func _clamp_center() -> void:
	var sz := size if size.x > 0.0 else (get_viewport_rect().size if is_inside_tree() else Vector2(1e5, 1e5))
	var ext := ring_radius() + _r() + UI.s(8)
	var top := ext + UI.s(40)   # room for the pill above the top button
	center.x = clampf(center.x, ext, maxf(ext, sz.x - ext))
	center.y = clampf(center.y, top, maxf(top, sz.y - ext - UI.s(36)))   # integrate: room for a pill below the bottom button


func _hit(p: Vector2) -> int:
	if p.distance_to(center) <= UI.s(CLOSE_D) * 0.5 + UI.s(3):
		return -2
	for i in entries.size():
		if p.distance_to(button_center(i)) <= _r() + UI.s(2):
			return i
	return -1

# ---------------------------------------------------------------- input

func _gui_input(e: InputEvent) -> void:
	if _closing:
		return
	if e is InputEventMouseMotion:
		var h := _hit((e as InputEventMouseMotion).position)
		if h != hover_index:
			hover_index = h
			if h >= 0:
				focus_index = h
			queue_redraw()
		accept_event()
	elif e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
		var mb := e as InputEventMouseButton
		accept_event()
		if mb.button_index != MOUSE_BUTTON_LEFT:
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				cancel()
			return
		var h2 := _hit(mb.position)
		if h2 >= 0:
			choose(str(entries[h2]["id"]))
		else:
			cancel()
	elif e is InputEventKey and (e as InputEventKey).pressed:
		_key(e as InputEventKey)
		accept_event()


func _key(k: InputEventKey) -> void:
	var n := entries.size()
	match k.keycode:
		KEY_ESCAPE:
			cancel()
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if focus_index >= 0 and focus_index < n:
				choose(str(entries[focus_index]["id"]))
		KEY_RIGHT, KEY_DOWN:
			_step(1)
		KEY_LEFT, KEY_UP:
			_step(-1)
		KEY_TAB:
			_step(-1 if k.shift_pressed else 1)
		_:
			var digit := k.keycode - KEY_1
			if digit >= 0 and digit < mini(9, n):
				choose(str(entries[digit]["id"]))


func _step(d: int) -> void:
	if entries.is_empty():
		return
	focus_index = posmod(focus_index + d, entries.size())
	hover_index = -1
	queue_redraw()

# ---------------------------------------------------------------- drawing

func _animate(to: float, done: Callable = Callable()) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if not is_inside_tree() or App.is_headless():
		_t = to
		queue_redraw()
		if done.is_valid():
			done.call()
		return
	_tween = create_tween()
	_tween.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK if to > 0.5 else Tween.TRANS_QUAD)
	_tween.tween_method(func(v: float) -> void:
		_t = v
		queue_redraw(), _t, to, ANIM)
	if done.is_valid():
		_tween.tween_callback(done)


func _icon(name: String, hot: bool) -> Texture2D:
	var key := name + ("|h" if hot else "")
	if not _icons.has(key):
		_icons[key] = UI.icon(name if UI.has_icon(name) else "circle", BUTTON_D * 0.42, ICON_HOT if hot else ICON)
	return _icons[key]


func _active() -> int:
	return hover_index if hover_index >= 0 else focus_index


func _draw() -> void:
	var a := clampf(_t, 0.0, 1.0)
	if a <= 0.001:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.10 * a))
	var k := lerpf(0.55, 1.0, _t)   # TRANS_BACK may overshoot slightly: a little pop
	var r := _r() * clampf(k, 0.4, 1.12)
	var act := _active()
	for i in entries.size():
		var c := center + (button_center(i) - center) * k
		var hot := i == act
		_disc(c, r, FILL_HOT if hot else FILL, a)
		var tex := _icon(str(entries[i].get("icon", "")), hot)
		if tex != null:
			var ts := tex.get_size() * clampf(k, 0.4, 1.0)
			draw_texture_rect(tex, Rect2(c - ts * 0.5, ts), false, Color(1, 1, 1, a))
	# close button in the middle
	var cr := UI.s(CLOSE_D) * 0.5 * clampf(k, 0.4, 1.0)
	_disc(center, cr, FILL_HOT if hover_index == -2 else CLOSE_FILL, a)
	var x := UI.icon("x", CLOSE_D * 0.5, ICON_HOT if hover_index == -2 else ICON)
	if x != null:
		draw_texture_rect(x, Rect2(center - x.get_size() * 0.5, x.get_size()), false, Color(1, 1, 1, a))
	if act >= 0 and act < entries.size() and _t > 0.6:
		_pill(center + (button_center(act) - center) * k, r, str(entries[act].get("label", "")), a)


func _disc(c: Vector2, r: float, col: Color, a: float) -> void:
	# soft shadow: two faint, slightly larger discs below
	draw_circle(c + Vector2(0, UI.s(3)), r + UI.s(3), Color(0, 0, 0, 0.10 * a))
	draw_circle(c + Vector2(0, UI.s(1.5)), r + UI.s(1), Color(0, 0, 0, 0.22 * a))
	draw_circle(c, r, Color(col, col.a * a))


func _pill(c: Vector2, r: float, text: String, a: float) -> void:
	if text.is_empty():
		return
	var font := get_theme_font("font", "Label")
	var fs := get_theme_font_size("font_size", "Label")
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var h := font.get_height(fs) + UI.s(10)
	var w := tw + UI.s(22)
	var arrow := UI.s(6)
	var bottom := c.y - r - UI.s(8)
	var rect := Rect2(Vector2(c.x - w * 0.5, bottom - arrow - h), Vector2(w, h))
	var vw := size.x if size.x > 0.0 else 1e5
	rect.position.x = clampf(rect.position.x, UI.s(4), maxf(UI.s(4), vw - w - UI.s(4)))
	# integrate (wave 10): above the BOTTOM button the pill would cover the × in the middle — there it hangs below
	# the button instead (pointer up), so the close button always stays visible
	var cr := UI.s(CLOSE_D) * 0.5 + UI.s(4)
	var below := rect.intersects(Rect2(center - Vector2(cr, cr), Vector2(cr, cr) * 2.0))
	var tip := PackedVector2Array([Vector2(c.x - arrow, bottom - arrow - 1), Vector2(c.x + arrow, bottom - arrow - 1), Vector2(c.x, bottom)])
	if below:
		var top := c.y + r + UI.s(8)
		rect.position.y = top + arrow
		tip = PackedVector2Array([Vector2(c.x - arrow, top + arrow + 1), Vector2(c.x + arrow, top + arrow + 1), Vector2(c.x, top)])
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(PILL, a)
	sb.set_corner_radius_all(int(h * 0.5))
	sb.shadow_color = Color(0, 0, 0, 0.22 * a)
	sb.shadow_size = UI.s(6)
	sb.shadow_offset = Vector2(0, UI.s(2))
	draw_style_box(sb, rect)
	draw_colored_polygon(tip, Color(PILL, a))
	draw_string(font, Vector2(rect.position.x + (w - tw) * 0.5, rect.position.y + (h - font.get_height(fs)) * 0.5 + font.get_ascent(fs)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(PILL_TEXT, a))
