class_name StartCard
extends Control
## A tile of the start screen (a campaign, a world or a player). Pointing at it (or focusing it with the keyboard) lifts it, gives it
## a glow and a frame in its colour, zooms its picture slowly, lets a light sweep over the picture, draws a line in its
## colour under the picture and shows the action ("Open" / "Edit world"). While the pointer moves over it, the tile tilts
## towards the pointer (`tilting`; drawn by start_tilt.gdshader from the picture of the whole tile). The whole tile is one
## button; on top of it, while hovered, the quick actions (`actions`) and the star that pins it (`can_pin`). A right click
## opens all of that as a menu.
## style (set before setup()): "large" picture with texts below · "small" the same, small, with one line (`short`) ·
## "poster" an upright picture with the texts on it. A row of the list is StartLine.

signal hovered
signal activated
signal pin_toggled

const W := 268.0
const PIC_H := 150.0
const BODY_H := 96.0
const LIFT := 8.0
const RADIUS := 10.0
const SMALL_W := 168.0
const SMALL_PIC_H := 76.0
const SMALL_BODY_H := 50.0
const SMALL_LIFT := 6.0
## Width of a poster for each px of its height.
const POSTER := 0.68
## How far a tile turns (radians) and moves (logical px) towards the pointer, how fast it follows, and from how far away
## it is seen (logical px).
const TILT := 0.13
const FOLLOW := 3.0
const FOLLOW_SPEED := 9.0
const EYE := 800.0
## How long (seconds) a tile must have reached the resting pointer before it stops following it, see _process.
const REST := 0.25
static var _shader: Shader

var key := ""
## Height of the picture (logical px); set before setup(). The start screen makes it lower in a low window.
var pic_h := PIC_H
var style := "large"
## Quick actions: [icon, text, Callable].
var actions: Array = []
## The star that pins the tile, and whether it is pinned.
var can_pin := false
var pinned := false
## The one line of text of a small tile ("" = line 2).
var short := ""
## The tile tilts towards the pointer.
var tilting := false
var _w := W                    # the sizes of the style (logical px)
var _body_h := BODY_H
var _lift := LIFT
var _open_text := ""
var _group: Control            # everything drawn as one picture, which the shader turns
var _mat: ShaderMaterial
var _quick: Control            # the quick actions
var _star: Button
var _in := false               # the pointer is on the tile
var _tilt := Vector2.ZERO      # -1 … 1 per axis, follows the pointer
var _light := 0.0
var _rest := 0.0               # seconds the tile has rested at the pointer
var _color := AppTheme.ACCENT
var _panel: PanelContainer
var _lit: Control              # the design's outline in the tile's colour (null = the design draws none)
var _glow: Panel
var _ph: Control               # the placeholder under the picture (an image icon, or the initial of set_initial)
var _pic: TextureRect
var _shine: TextureRect
var _line: ColorRect
var _go: Control
var _btn: Button
var _h := 0.0
var _tween: Tween
var _zoom_tween: Tween
var _shine_tween: Tween


## title, two lines of text below it, chips on the picture ([text, colour], top left / right), the action shown on hover.
func setup(p_key: String, title: String, line1: String, line2: String, color: Color, chips: Array, action: String, action_icon: String) -> StartCard:
	key = p_key
	_color = color
	_open_text = action
	var small := style == "small"
	var poster := style == "poster"
	if small:
		_w = SMALL_W
		pic_h = SMALL_PIC_H
		_body_h = SMALL_BODY_H
		_lift = SMALL_LIFT
	elif poster:                                             # as high as a large tile: the picture is all of it
		pic_h += BODY_H
		_body_h = 0.0
		_w = roundf(pic_h * POSTER)
	custom_minimum_size = Vector2(UI.s(_w), UI.s(pic_h + _body_h + _lift))
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_glow = Panel.new()
	var gs := StyleBoxFlat.new()
	gs.draw_center = false                                     # the ring itself is drawn with the tile (it tilts with it)
	gs.set_corner_radius_all(UI.s(RADIUS + 1))
	gs.shadow_color = Color(color, 0.16)                       # a soft light under the tile, not a halo
	gs.shadow_size = UI.s(10)
	gs.shadow_offset = Vector2(0, UI.s(5))
	_glow.add_theme_stylebox_override("panel", gs)
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.modulate.a = 0.0
	add_child(_glow)

	_btn = Button.new()                                        # below the tile, which lets the pointer through to it
	add_child(_btn)

	_group = Control.new()
	_group.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	if _shader == null:
		_shader = load("res://app/start/start_tilt.gdshader")
	_mat.shader = _shader
	_mat.set_shader_parameter("radius", float(UI.s(RADIUS)))
	_mat.set_shader_parameter("dist", float(UI.s(EYE)))
	_mat.set_shader_parameter("ring_w", float(maxi(1, UI.s(1.5))))
	_mat.set_shader_parameter("ring", Color(color, 0.0))
	_group.material = _mat
	# drawn as one picture (as a CanvasGroup does, but a Control keeps the theme), with room around it for the tilt
	RenderingServer.canvas_item_set_canvas_group_mode(_group.get_canvas_item(), RenderingServer.CANVAS_GROUP_MODE_TRANSPARENT,
		5.0, true, float(UI.s(14)), false)
	add_child(_group)

	_panel = PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = AppTheme.SURFACE
	ps.border_color = Color(AppTheme.TEXT, 0.16)
	ps.set_border_width_all(maxi(1, UI.s(1)))
	ps.set_corner_radius_all(UI.s(RADIUS))
	_panel.add_theme_stylebox_override("panel", ps)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_group.add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(col)

	# ---- picture with chips, light sweep, action and line
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, UI.s(pic_h))
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(holder)
	var tint := ColorRect.new()
	tint.color = AppTheme.wash(color, 0.72)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(UI.full_rect(tint))
	_ph = UI.icon_rect("image", 26 if small else 40, Color(AppTheme.ink(color), 0.55))
	holder.add_child(UI.full_rect(_ph))
	_pic = TextureRect.new()
	_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(UI.full_rect(_pic))
	_pic.resized.connect(func() -> void: _pic.pivot_offset = _pic.size * 0.5)
	_shine = TextureRect.new()
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0))
	g.add_point(0.5, Color(1, 1, 1, 0.2))
	g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 64
	gt.height = 4
	_shine.texture = gt
	_shine.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_shine.stretch_mode = TextureRect.STRETCH_SCALE
	_shine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shine.size = Vector2(UI.s(_w * 0.45), UI.s(pic_h * 1.6))
	_shine.position = Vector2(-UI.s(_w), -UI.s(pic_h * 0.3))
	_shine.rotation = deg_to_rad(14)
	holder.add_child(_shine)
	var chip_row := HBoxContainer.new()
	chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip_row.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	chip_row.offset_left = UI.s(10)
	chip_row.offset_right = -UI.s(10)
	chip_row.offset_top = UI.s(10)
	holder.add_child(chip_row)
	for i in (0 if small else mini(chips.size(), 1) if poster else chips.size()):
		if i == 1:
			chip_row.add_child(UI.spacer())
		chip_row.add_child(_chip(str(chips[i][0]), chips[i][1], i == 1))
	_go = _action_pill(action, action_icon)
	_go.visible = style == "large"                       # the others are too narrow for it next to the quick actions
	holder.add_child(_go)
	_go.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_go.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_go.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_go.offset_right = -UI.s(10)
	_go.offset_bottom = -UI.s(10)
	_go.modulate.a = 0.0
	_line = ColorRect.new()
	_line.color = color
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_line.offset_top = -UI.s(3)
	_line.offset_right = 0
	holder.add_child(_line)

	# ---- texts
	var t := UI.label(title, "H3")
	t.uppercase = AppDesign.upper()
	t.add_theme_font_size_override("font_size", UI.s(14 if small else 17))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var l1 := UI.label(line1, "Small")
	var l2 := UI.label((short if not short.is_empty() else line2) if small else line2, "Small")
	l2.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.15))
	for l: Label in [t, l1, l2]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l1.visible = not small
	if poster:                            # narrow: a long title takes two lines, the last line only its main part
		t.clip_text = false
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t.max_lines_visible = 2
		if not short.is_empty():
			l2.text = short
	var head := UI.hbox([t, _make_star()], 4)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quick = _make_quick(24.0 if small else 28.0)
	if poster:
		# on the picture, over a dark gradient; the quick actions above them
		l1.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.1))
		var texts := UI.vbox([_quick, head, l1, l2], 4)
		texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var over := UI.margin(texts, 0, 12, 12)
		over.mouse_filter = Control.MOUSE_FILTER_IGNORE
		over.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		over.grow_vertical = Control.GROW_DIRECTION_BEGIN
		var shade := _shade()
		holder.add_child(shade)
		holder.add_child(over)
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	else:
		holder.add_child(_quick)
		_quick.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
		_quick.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_quick.offset_left = UI.s(6 if small else 10)
		_quick.offset_bottom = -UI.s(6 if small else 10)
		var body := UI.margin(UI.vbox([head, l1, l2], 1 if small else 5), 0, 10 if small else 16, 6 if small else 12)
		body.custom_minimum_size.y = UI.s(_body_h)
		body.mouse_filter = Control.MOUSE_FILTER_IGNORE
		(body.get_child(0) as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(body)
	holder.move_child(_line, -1)
	_quick.modulate.a = 0.0
	# ---- the design's line around the tile (over the picture), in the tile's colour while hovered
	StartLook.outline(_panel)
	_lit = StartLook.outline(_panel, "#" + color.to_html(false))
	if _lit != null:
		_lit.modulate.a = 0.0

	_setup_button(title)
	resized.connect(_layout)
	_layout()
	return self


## The whole tile is one button.
func _setup_button(title: String) -> void:
	_btn.theme_type_variation = "Flat"
	_btn.flat = true
	_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn.tooltip_text = title
	var none := StyleBoxEmpty.new()
	for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed", "disabled"]:
		_btn.add_theme_stylebox_override(st, none)
	_btn.pressed.connect(func() -> void: activated.emit())
	_btn.focus_entered.connect(_enter)
	_btn.focus_exited.connect(_leave)
	_btn.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_btn.accept_event()
			UI.context_menu(self, menu_items()))
	var on_tile: Array[Button] = [_btn]
	if _star != null:
		on_tile.append(_star)
	for b: Node in _quick.get_children():
		if b is Button:
			on_tile.append(b as Button)
	for b: Button in on_tile:             # from one button of the tile to the other the pointer stays on the tile
		b.mouse_entered.connect(_pointer_in)
		b.mouse_exited.connect(_pointer_out)
		b.gui_input.connect(_pointer_moved)


## The right-click menu: open, the quick actions, pin (UI.context_menu items).
func menu_items() -> Array:
	var out: Array = [[_open_text, "arrow-right", func() -> void: activated.emit()]]
	for a: Array in actions:
		out.append([str(a[1]), str(a[0]), a[2]])
	if can_pin:
		out.append(null)
		out.append([_pin_text(), "star", func() -> void: pin_toggled.emit()])
	return out


func _pin_text() -> String:
	return I18n.t("Unpin##start") if pinned else tr("Pin to the front")


## The star of the tile (null = it cannot be pinned): always seen on a pinned tile, else only while hovered.
func _make_star() -> Button:
	if not can_pin:
		return null
	_star = UI.icon_button("star", _pin_text(), func() -> void: pin_toggled.emit(), 15)
	_star.focus_mode = Control.FOCUS_NONE
	_star.custom_minimum_size = UI.sv(22, 22)
	_star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_star.modulate = _color if pinned else Color(1, 1, 1, 0)
	var none := StyleBoxEmpty.new()
	for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		_star.add_theme_stylebox_override(st, none)
	return _star


func _make_quick(px: float) -> HBoxContainer:
	var row := UI.hbox([], 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for a: Array in actions:
		var b := UI.icon_button(str(a[0]), str(a[1]), a[2], px * 0.55)
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.custom_minimum_size = UI.sv(px, px)
		for st: Array in [["normal", Color(AppTheme.ground(0.45), 0.86)], ["hover", _color], ["pressed", _color.darkened(0.2)], ["hover_pressed", _color]]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = st[1]
			sb.set_corner_radius_all(UI.s(6))
			b.add_theme_stylebox_override(str(st[0]), sb)
		b.add_theme_color_override("icon_hover_color", StartLook.on(_color))
		b.add_theme_color_override("icon_pressed_color", StartLook.on(_color))
		row.add_child(b)
	return row


## Dark towards the bottom, under the texts of a poster.
func _shade() -> TextureRect:
	var g := Gradient.new()
	var dark := AppTheme.ground(0.55)
	g.offsets = PackedFloat32Array([0.0, 0.35, 0.72, 1.0])
	g.colors = PackedColorArray([Color(dark, 0.0), Color(dark, 0.08), Color(dark, 0.82), Color(dark, 0.95)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 4
	gt.height = 128
	gt.fill_to = Vector2(0, 1)
	var r := TextureRect.new()
	r.texture = gt
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## The tile lies at the edge of a scroll area: it fades out there. near / far: x = the edge in px of this tile, y = how strongly.
func soft_edge(near: Vector2, far: Vector2, depth: float, down: bool) -> void:
	if _mat == null or _group == null:
		return
	var off := _group.position.y if down else _group.position.x
	_mat.set_shader_parameter("edge_near", near - Vector2(off, 0))
	_mat.set_shader_parameter("edge_far", far - Vector2(off, 0))
	_mat.set_shader_parameter("edge_depth", depth)
	_mat.set_shader_parameter("edge_down", down)


## Height of the tile when it is `w` px wide (StartRow, "flow"): a poster keeps its shape.
func height_for(w: float) -> float:
	if style == "poster":
		return roundf(w / POSTER) + UI.s(_lift)
	return float(UI.s(pic_h + _body_h + _lift))


## The picture of the tile (null keeps the placeholder).
func set_picture(tex: Texture2D) -> void:
	if is_instance_valid(_pic):
		_pic.texture = tex


## A big initial in the tile's colour instead of the image placeholder (player tiles); a picture still covers it.
func set_initial(text: String) -> void:
	if not is_instance_valid(_ph) or text.is_empty():
		return
	var l := UI.label(text, "H1")
	l.name = "Initial"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", UI.s(34 if style == "small" else 64))
	l.add_theme_color_override("font_color", Color(AppTheme.ink(_color), 0.75))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var holder := _ph.get_parent()
	holder.add_child(UI.full_rect(l))
	holder.move_child(l, _ph.get_index() + 1)
	_ph.visible = false


func _chip(text: String, color: Variant, right: bool) -> Control:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var dark := color is Color and right
	l.add_theme_color_override("font_color", StartLook.on(color) if dark else (color if color is Color else AppTheme.TEXT))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color, 0.92) if dark else Color(AppTheme.ground(0.45), 0.8)
	sb.set_corner_radius_all(UI.s(4))
	sb.content_margin_left = UI.s(8)
	sb.content_margin_right = UI.s(8)
	sb.content_margin_top = UI.s(3)
	sb.content_margin_bottom = UI.s(3)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p


func _action_pill(text: String, icon_name: String) -> Control:
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", StartLook.on(_color))
	var row := UI.hbox([UI.icon_rect(icon_name, 13, StartLook.on(_color)), l], 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = _color
	sb.set_corner_radius_all(UI.s(6))
	sb.content_margin_left = UI.s(10)
	sb.content_margin_right = UI.s(12)
	sb.content_margin_top = UI.s(5)
	sb.content_margin_bottom = UI.s(5)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(row)
	return p


## A size given before the card was in the tree sent no `resized` (StartRow, or the minimum size alone): lay out now.
func _ready() -> void:
	set_process(false)
	_layout()


func _layout() -> void:
	if _group == null:
		return
	var box := Vector2(size.x, size.y - UI.s(_lift))
	_group.size = box
	_panel.size = box
	if style == "poster":                 # the picture is the whole tile
		(_line.get_parent() as Control).custom_minimum_size.y = maxf(0.0, box.y - 2.0 * maxi(1, UI.s(1)))
	_glow.size = box
	_mat.set_shader_parameter("tile", box)
	_btn.position = Vector2.ZERO
	_btn.size = size
	_apply(_h)


func _apply(v: float) -> void:
	_h = v
	var at := Vector2(0, UI.s(_lift) * (1.0 - v)) + _tilt * UI.s(FOLLOW)
	_group.position = at
	_glow.position = at
	_glow.modulate.a = v
	_line.offset_right = _panel.size.x * v
	_go.modulate.a = v
	_mat.set_shader_parameter("ring", Color(_color, 0.75 * v))
	_show_buttons(v)
	if _lit != null:
		_lit.modulate.a = v


func _show_buttons(v: float) -> void:
	_quick.modulate.a = v
	if _star != null and not pinned:
		_star.modulate.a = v

# ================================================================ pointer

func _pointer_in() -> void:
	if _in:
		return
	_in = true
	_rest = 0.0
	set_process(tilting)
	_enter()


## The pointer moved on the tile (or the wheel turned and the tile moves under it): follow it again.
func _pointer_moved(event: InputEvent) -> void:
	if _in and tilting and event is InputEventMouse and not is_processing():
		_rest = 0.0
		set_process(true)


## The pointer left one of the tile's buttons: it may be on another one of them now.
func _pointer_out() -> void:
	(func() -> void:
		if not _in or not is_inside_tree():
			return
		var c := get_viewport().gui_get_hovered_control()
		if c != null and is_ancestor_of(c):
			return
		_in = false
		set_process(tilting)   # swing back (it may have come to rest at the pointer)
		if not _btn.has_focus():
			_leave()).call_deferred()


## The tile follows the pointer, and swings back when the pointer has left it.
## Performance package 5: it also stops once it has reached a pointer that rests on it (REST), and follows again at the
## next movement (_pointer_moved). Before, a tile under a resting pointer kept the whole app drawing at full rate for
## as long as the pointer stayed there, and work that waits for a calm moment (App.is_calm: ViewWarmup.when_idle builds
## the hidden views ahead) never ran: the click then built its view itself (about 90 to 135 ms instead of 3 to 7).
func _process(delta: float) -> void:
	var want := Vector2.ZERO
	if _in and size.x > 0.0 and size.y > 0.0:
		var m := get_local_mouse_position()
		want = (m / size * 2.0 - Vector2.ONE).clampf(-1.0, 1.0)
		_mat.set_shader_parameter("spot", m - _group.position)
	var k := 1.0 - exp(-delta * FOLLOW_SPEED)
	_tilt = _tilt.lerp(want, k)
	_light = lerpf(_light, 1.0 if _in else 0.0, k)
	if not _in and _tilt.length() < 0.004 and _light < 0.01:
		_tilt = Vector2.ZERO
		_light = 0.0
		set_process(false)
	elif _in and _tilt.distance_to(want) < 0.004 and _light > 0.99:
		_rest += delta
		if _rest >= REST:
			set_process(false)
	else:
		_rest = 0.0
	_mat.set_shader_parameter("tilt", _tilt * TILT)
	_mat.set_shader_parameter("spot_a", _light * 0.09)
	_apply(_h)


func _enter() -> void:
	hovered.emit()
	_animate(1.0)
	if _shine_tween != null and _shine_tween.is_valid():
		_shine_tween.kill()
	_shine.position.x = -UI.s(_w * 0.6)
	_shine_tween = create_tween()
	_shine_tween.tween_property(_shine, "position:x", maxf(UI.s(_w * 1.2), size.x * 1.1), 1.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _leave() -> void:
	if _in:
		return
	_animate(0.0)


func _animate(to: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_method(_apply, _h, to, 0.4 if to > 0.5 else 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if _zoom_tween != null and _zoom_tween.is_valid():
		_zoom_tween.kill()
	_zoom_tween = create_tween()
	_zoom_tween.tween_property(_pic, "scale", Vector2.ONE * (1.1 if to > 0.5 else 1.0), 1.8 if to > 0.5 else 0.6) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## True while one of its animations runs (the start screen draws continuously then). A tile that has come to rest under
## the pointer is not animating.
func is_animating() -> bool:
	for t: Tween in [_tween, _zoom_tween, _shine_tween]:
		if t != null and t.is_valid() and t.is_running():
			return true
	return is_processing() and tilting


func grab_button_focus() -> void:
	_btn.grab_focus()
