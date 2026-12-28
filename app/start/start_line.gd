class_name StartLine
extends StartCard
## One row of the start screen's list: a small picture, the texts of the columns (StartViews.COLUMNS), and at the right end
## the quick actions (while hovered) and the star. Behaves like a tile (StartCard) but does not lift or tilt.
## StartLine.Head is the row of column titles above the list; a click sorts by that column.

const ROW_H := 46.0
const PIC := Vector2(50, 34)
const PAD := 6.0
const BTN := 26.0

## Set before setup(): the columns, and their texts {column key: text or [text, Color]}.
var columns: Array = []
var cells: Dictionary = {}
var _labels: Array[Label] = []
var _bg: StyleBoxFlat
var _pic_box: Control


## Room for the picture (left) and for the buttons (right) of a row with n quick actions, px.
static func room_left() -> float:
	return UI.s(PAD + PIC.x + 14.0)


static func room_right(n: int) -> float:
	return UI.s(PAD + 8.0 + 22.0 + n * (BTN + 4.0) + 8.0)


func setup(p_key: String, title: String, _line1: String, _line2: String, color: Color, _chips: Array, action: String, _action_icon: String) -> StartCard:
	key = p_key
	style = "list"
	_color = color
	_open_text = action
	_lift = 0.0
	custom_minimum_size = Vector2(0, UI.s(ROW_H))
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_btn = Button.new()
	add_child(_btn)
	_panel = PanelContainer.new()
	_bg = StyleBoxFlat.new()
	_bg.set_corner_radius_all(UI.s(7))
	_bg.set_border_width_all(maxi(1, UI.s(1)))
	_panel.add_theme_stylebox_override("panel", _bg)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)
	_pic_box = Control.new()
	_pic_box.clip_contents = true
	_pic_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pic_box.size = UI.sv(PIC.x, PIC.y)
	add_child(_pic_box)
	var tint := ColorRect.new()
	tint.color = AppTheme.wash(color, 0.72)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pic_box.add_child(UI.full_rect(tint))
	_ph = UI.icon_rect("image", 16, Color(AppTheme.ink(color), 0.6))
	_pic_box.add_child(UI.full_rect(_ph))
	_pic = TextureRect.new()
	_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pic.resized.connect(func() -> void: _pic.pivot_offset = _pic.size * 0.5)
	_pic_box.add_child(UI.full_rect(_pic))
	_line = ColorRect.new()                                    # the mark in the row's colour at its left edge
	_line.color = color
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_line)
	for c: Dictionary in columns:
		var first := str(c["key"]) == "name"
		var v: Variant = title if first else cells.get(c["key"], "")
		var l := UI.label(str(v[0]) if v is Array else str(v), "Bold" if first else "Small")
		if v is Array:
			l.add_theme_color_override("font_color", v[1])
		elif not first:
			l.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.15))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(l)
		_labels.append(l)
	_quick = _make_quick(BTN)
	add_child(_quick)
	if _make_star() != null:
		add_child(_star)
	_setup_button(title)
	resized.connect(_layout)
	_layout()
	return self


func height_for(_width: float) -> float:
	return UI.s(ROW_H)


func set_initial(text: String) -> void:
	super(text)
	var l := _pic_box.find_child("Initial", true, false) as Label
	if l != null:
		l.add_theme_font_size_override("font_size", UI.s(17))


func _layout() -> void:
	if _panel == null:
		return
	_btn.size = size
	_panel.size = size
	_pic_box.position = Vector2(UI.s(PAD), roundf((size.y - _pic_box.size.y) * 0.5))
	_line.position = Vector2(0, UI.s(8))
	_line.size = Vector2(UI.s(3), size.y - 2.0 * UI.s(8))
	var spans := StartViews.column_spans(columns, size.x, room_left(), room_right(actions.size()))
	for i in _labels.size():
		_labels[i].visible = spans[i].y > 0.0
		_labels[i].position = Vector2(spans[i].x, 0)
		_labels[i].size = Vector2(spans[i].y, size.y)
	var x := size.x - UI.s(PAD + 4.0)
	if _star != null:
		_star.size = UI.sv(22, 22)
		x -= _star.size.x
		_star.position = Vector2(x, roundf((size.y - _star.size.y) * 0.5))
	_quick.size = _quick.get_combined_minimum_size()
	_quick.position = Vector2(x - UI.s(6) - _quick.size.x, roundf((size.y - _quick.size.y) * 0.5))
	_apply(_h)


func _apply(v: float) -> void:
	_h = v
	_bg.bg_color = Color(AppTheme.SURFACE.lerp(_color, 0.12 * v), 0.9)
	_bg.border_color = Color(AppTheme.TEXT, 0.1).lerp(Color(_color, 0.75), v)
	_line.modulate.a = v
	_show_buttons(v)


func _enter() -> void:
	hovered.emit()
	_animate(1.0)


## The column titles above the list.
class Head extends Control:
	signal picked(key: String)
	const H := 26.0
	## The tiles below: the titles stand over their columns.
	var row: Control
	var columns: Array = []
	var actions := 0
	var _btns: Array[Button] = []

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size.y = UI.s(H)
		resized.connect(_place)

	func show_columns(cols: Array, n_actions: int, sort: Dictionary) -> void:
		UI.clear(self)
		_btns.clear()
		columns = cols
		actions = n_actions
		for c: Dictionary in cols:
			var on := str(c["key"]) == str(sort["key"])
			var b := UI.button(I18n.t(str(c["label"])), ("arrow-down" if bool(sort["desc"]) else "arrow-up") if on else "", picked.emit.bind(str(c["key"])), "Flat",
				I18n.t("Sort by this column; again: the other direction"))
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			b.clip_text = true
			b.focus_mode = Control.FOCUS_NONE
			b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			b.add_theme_font_size_override("font_size", UI.s(12))
			b.add_theme_constant_override("icon_max_width", UI.s(12))
			b.add_theme_color_override("font_color", AppTheme.TEXT if on else AppTheme.MUTED)
			var none := StyleBoxEmpty.new()
			for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
				b.add_theme_stylebox_override(st, none)
			add_child(b)
			_btns.append(b)
		_place()

	func _place() -> void:
		if row == null or columns.is_empty() or not is_inside_tree():
			return
		var x0 := row.global_position.x - global_position.x
		var spans := StartViews.column_spans(columns, row.size.x, StartLine.room_left(), StartLine.room_right(actions))
		for i in _btns.size():
			_btns[i].visible = spans[i].y > 0.0
			_btns[i].position = Vector2(x0 + spans[i].x, 0)
			_btns[i].size = Vector2(spans[i].y, UI.s(H))
