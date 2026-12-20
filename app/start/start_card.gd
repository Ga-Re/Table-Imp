class_name StartCard
extends Control
## A tile of the start screen (a campaign or a world). Pointing at it (or focusing it with the keyboard) lifts it, gives it
## a glow and a frame in its colour, zooms its picture slowly, lets a light sweep over the picture, draws a line in its
## colour under the picture and shows the action ("Open" / "Edit world"). The whole tile is one button.

signal hovered
signal activated

const W := 268.0
const PIC_H := 150.0
const BODY_H := 96.0
const LIFT := 8.0
const RADIUS := 10.0

var key := ""
var _color := AppTheme.ACCENT
var _panel: PanelContainer
var _lit: Control              # the design's outline in the tile's colour (null = the design draws none)
var _glow: Panel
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
	custom_minimum_size = Vector2(UI.s(W), UI.s(PIC_H + BODY_H + LIFT))
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_glow = Panel.new()
	var gs := StyleBoxFlat.new()
	gs.bg_color = Color(color, 0.75)
	gs.set_corner_radius_all(UI.s(RADIUS + 1))
	gs.shadow_color = Color(color, 0.16)                       # a soft light under the tile, not a halo
	gs.shadow_size = UI.s(10)
	gs.shadow_offset = Vector2(0, UI.s(5))
	_glow.add_theme_stylebox_override("panel", gs)
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.modulate.a = 0.0
	add_child(_glow)

	_panel = PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = AppTheme.SURFACE                           # opaque: the panel is the clip mask of the picture
	ps.border_color = Color(AppTheme.TEXT, 0.16)
	ps.set_border_width_all(maxi(1, UI.s(1)))
	ps.set_corner_radius_all(UI.s(RADIUS))
	_panel.add_theme_stylebox_override("panel", ps)
	_panel.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW      # the picture keeps the rounded corners
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(col)

	# ---- picture with chips, light sweep, action and line
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, UI.s(PIC_H))
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(holder)
	var tint := ColorRect.new()
	tint.color = color.darkened(0.72)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(UI.full_rect(tint))
	var ph := UI.icon_rect("image", 40, Color(color, 0.55))
	holder.add_child(UI.full_rect(ph))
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
	_shine.size = Vector2(UI.s(W * 0.45), UI.s(PIC_H * 1.6))
	_shine.position = Vector2(-UI.s(W), -UI.s(PIC_H * 0.3))
	_shine.rotation = deg_to_rad(14)
	holder.add_child(_shine)
	var chip_row := HBoxContainer.new()
	chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip_row.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	chip_row.offset_left = UI.s(10)
	chip_row.offset_right = -UI.s(10)
	chip_row.offset_top = UI.s(10)
	holder.add_child(chip_row)
	for i in chips.size():
		if i == 1:
			chip_row.add_child(UI.spacer())
		chip_row.add_child(_chip(str(chips[i][0]), chips[i][1], i == 1))
	_go = _action_pill(action, action_icon)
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
	t.add_theme_font_size_override("font_size", UI.s(17))
	var l1 := UI.label(line1, "Small")
	var l2 := UI.label(line2, "Small")
	l2.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.15))
	for l: Label in [t, l1, l2]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.tooltip_text = title
	var body := UI.margin(UI.vbox([t, l1, l2], 5), 0, 16, 12)
	body.custom_minimum_size.y = UI.s(BODY_H)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(body)
	# ---- the design's line around the tile (over the picture), in the tile's colour while hovered
	StartLook.outline(_panel)
	_lit = StartLook.outline(_panel, "#" + color.to_html(false))
	if _lit != null:
		_lit.modulate.a = 0.0

	# ---- the whole tile is one button
	_btn = Button.new()
	_btn.theme_type_variation = "Flat"
	_btn.flat = true
	_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_btn.tooltip_text = title
	var none := StyleBoxEmpty.new()
	for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed", "disabled"]:
		_btn.add_theme_stylebox_override(st, none)
	_btn.mouse_entered.connect(_enter)
	_btn.focus_entered.connect(_enter)
	_btn.mouse_exited.connect(_leave)
	_btn.focus_exited.connect(_leave)
	_btn.pressed.connect(func() -> void: activated.emit())
	add_child(_btn)
	resized.connect(_layout)
	_layout()
	return self


## The picture of the tile (null keeps the placeholder).
func set_picture(tex: Texture2D) -> void:
	if is_instance_valid(_pic):
		_pic.texture = tex


func _chip(text: String, color: Variant, right: bool) -> Control:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var dark := color is Color and right
	l.add_theme_color_override("font_color", StartLook.on(color) if dark else (color if color is Color else AppTheme.TEXT))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color, 0.92) if dark else Color(AppTheme.BG.darkened(0.45), 0.8)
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
	_layout()


func _layout() -> void:
	if _panel == null:
		return
	var w := size.x
	var h := UI.s(PIC_H + BODY_H)
	_panel.size = Vector2(w, h)
	_glow.size = Vector2(w, h) + Vector2.ONE * UI.s(2)
	_btn.position = Vector2.ZERO
	_btn.size = size
	_apply(_h)


func _apply(v: float) -> void:
	_h = v
	var y := UI.s(LIFT) * (1.0 - v)
	_panel.position = Vector2(0, y)
	_glow.position = Vector2(-UI.s(1), y - UI.s(1))
	_glow.modulate.a = v
	_line.offset_right = _panel.size.x * v
	_go.modulate.a = v
	if _lit != null:
		_lit.modulate.a = v


func _enter() -> void:
	hovered.emit()
	_animate(1.0)
	if _shine_tween != null and _shine_tween.is_valid():
		_shine_tween.kill()
	_shine.position.x = -UI.s(W * 0.6)
	_shine_tween = create_tween()
	_shine_tween.tween_property(_shine, "position:x", UI.s(W * 1.2), 1.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _leave() -> void:
	if _btn.has_focus() and _btn.get_global_rect().has_point(_btn.get_global_mouse_position()):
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


## True while one of its animations runs (the start screen draws continuously then).
func is_animating() -> bool:
	for t: Tween in [_tween, _zoom_tween, _shine_tween]:
		if t != null and t.is_valid() and t.is_running():
			return true
	return false


func grab_button_focus() -> void:
	_btn.grab_focus()
