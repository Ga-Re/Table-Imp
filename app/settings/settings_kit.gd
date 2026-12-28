class_name SettingsKit
extends RefCounted
## Building blocks of the settings window: sections with rows, rows with a short sentence and a "?" for the longer
## explanation, choices as small pictures. Only the colours of the design, no drawn frames (AppDesign.plainly).
## Every row carries the meta "find" {title, text}: the search of the window lists it (SettingsView).

const ROW_H := 48.0
const CONTROL_W := 230.0
const GROW := 1.45                       # how much wider than planned a picture tile may get


## Page background, sidebar and cards in the colours of the design. The cards stand out from the ground in every design.
static func ground() -> Color:
	return AppTheme.SURFACE


static func box(bg: Color, radius: float = 10.0, line: Color = Color.TRANSPARENT, w: float = 0.0, pad_h: float = 0.0, pad_v: float = 0.0) -> StyleBoxFlat:
	return AppDesign.plainly(func() -> StyleBoxFlat: return AppTheme.sb(bg, radius, line, w, pad_h, pad_v))


## A titled card with rows. The help text (if any) opens with the "?" beside the title.
static func section(title: String, rows: Array, help: String = "") -> VBoxContainer:
	var list := Rows.new()
	for r: Variant in rows:
		if r != null:
			list.add_child(r)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", box(AppTheme.SURFACE2, 10, Color(AppTheme.BORDER, 0.7), 1, 1, 1))
	card.add_child(list)
	var out := UI.vbox([], 8)
	out.set_meta("section", title)
	out.set_meta("rows", list)
	out.set_meta("card", card)
	if not title.is_empty():
		var l := UI.label(title, "H3")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var head := UI.hbox([l], 6)
		out.add_child(UI.margin(head, 0, 4, 0))
		if not help.is_empty():
			var more := _help_fold(help)
			head.add_child(_help_button(more))
			out.add_child(more)
	out.add_child(card)
	return out


## Everything of an embedded panel in a card of its own.
static func panel(title: String, content: Control, help: String = "") -> VBoxContainer:
	return section(title, [UI.margin(content, 14)], help)


## One setting: title and sentence at the left, the control at the right.
static func row(title: String, hint: String, control: Control, help: String = "") -> MarginContainer:
	var line := UI.hbox([], 16)
	line.custom_minimum_size.y = UI.s(ROW_H - 16)
	var texts := _texts(title, hint)
	line.add_child(texts)
	if control != null:
		control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		control.size_flags_horizontal = Control.SIZE_SHRINK_END
		if control is OptionButton:
			var o := control as OptionButton
			o.clip_text = true
			o.fit_to_longest_item = false
			o.custom_minimum_size.x = UI.s(CONTROL_W)
		line.add_child(control)
	return _finish(line, texts, title, hint, help, control)


## One setting whose control needs the whole width (pictures, colours): it stands below the title.
static func wide(title: String, hint: String, control: Control, help: String = "") -> MarginContainer:
	var texts := _texts(title, hint)
	return _finish(UI.vbox([texts, control], 10), texts, title, hint, help, control)


static func toggle(title: String, hint: String, on: bool, cb: Callable, help: String = "") -> MarginContainer:
	return row(title, hint, UI.toggle("", on, cb), help)


static func option(title: String, hint: String, items: Array, value: Variant, cb: Callable, help: String = "") -> MarginContainer:
	var o := UI.option(items, value, cb)
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return row(title, hint, o, help)


static func buttons(title: String, hint: String, list: Array, help: String = "") -> MarginContainer:
	return row(title, hint, UI.hbox(list, 8), help)


## A slider for a share (0 … 1), its value beside it.
static func percent(title: String, hint: String, value: float, cb: Callable, help: String = "") -> MarginContainer:
	var number := UI.label("%d %%" % roundi(value * 100.0))
	number.custom_minimum_size.x = UI.s(46)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var sl := UI.slider(0.0, 1.0, 0.01, value, func(v: float) -> void:
		number.text = "%d %%" % roundi(v * 100.0)
		cb.call(v))
	sl.scrollable = false
	sl.custom_minimum_size.x = UI.s(CONTROL_W - 54)
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var r := row(title, hint, UI.hbox([sl, number], 8), help)
	r.set_meta("control", sl)
	r.set_meta("number", number)
	return r


## Seconds with half steps.
static func seconds(title: String, hint: String, value: float, cb: Callable, help: String = "") -> MarginContainer:
	return row(title, hint, UI.spin(0, 10, 0.5, value, cb, " s"), help)


## A choice as small pictures. items: [value, title, picture] – picture: Texture2D or Callable(canvas: Control, lit: bool)
## that draws into the whole control. cb(value). The meta "tiles" of the result: value -> Tile.
static func pictures(items: Array, value: Variant, cb: Callable, w: float = 150.0, h: float = 88.0) -> HFlowContainer:
	var flow := UI.flow([], 14)
	flow.add_theme_constant_override("v_separation", UI.s(12))
	var group := ButtonGroup.new()
	var tiles := {}
	for it: Array in items:
		var t := Tile.new()
		t.setup(str(it[1]), it[2], w, h)
		t.button_group = group
		t.set_pressed_no_signal(typeof(it[0]) == typeof(value) and it[0] == value)
		t.sync()
		t.pressed.connect(func() -> void: cb.call(it[0]))
		tiles[it[0]] = t
		flow.add_child(t)
	flow.set_meta("tiles", tiles)
	flow.resized.connect(func() -> void: _fill(flow, w, h))
	return flow


## The tiles use the width there is: as many as fit in a row share it, a single short row grows by up to GROW.
static func _fill(flow: HFlowContainer, w: float, h: float) -> void:
	var tiles: Array = (flow.get_meta("tiles") as Dictionary).values()
	if tiles.is_empty():
		return
	var gap := float(flow.get_theme_constant("h_separation"))
	var least := UI.s(w) + 2.0 * UI.s(4)
	var columns := clampi(floori((flow.size.x + gap) / (least + gap)), 1, tiles.size())
	var each := clampf(floorf((flow.size.x - gap * (columns - 1)) / columns), least, least * (GROW if tiles.size() > 1 else 1.0))
	for t: Tile in tiles:
		t.set_width(each, h / w)


## The tile of this value is the chosen one (nothing is sent).
static func choose(flow: Control, value: Variant) -> void:
	var tiles: Dictionary = flow.get_meta("tiles")
	for v: Variant in tiles:
		(tiles[v] as Tile).set_pressed_no_signal(typeof(v) == typeof(value) and v == value)
		(tiles[v] as Tile).sync()


## The control of a row (for later changes).
static func control(r: Control) -> Control:
	return r.get_meta("control") as Control


static func set_hint(r: Control, text: String) -> void:
	var l: Label = r.get_meta("hint")
	l.text = text
	l.visible = not text.is_empty()


static func colored(text: String, color: Color) -> Label:
	var l := UI.muted(text, true)
	l.add_theme_color_override("font_color", color)
	return l


static func _texts(title: String, hint: String) -> VBoxContainer:
	var l := UI.label(title)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var h := UI.muted(hint, true)
	h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	h.visible = not hint.is_empty()
	var v := UI.vbox([l, h], 2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.set_meta("title", l)
	v.set_meta("hint", h)
	return v


static func _finish(line: Control, texts: VBoxContainer, title: String, hint: String, help: String, control: Control) -> MarginContainer:
	if not help.is_empty():
		# the "?" right behind the title
		var l: Label = texts.get_meta("title")
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		var more := _help_fold(help)
		texts.remove_child(l)
		var ask := _help_button(more)
		var head := UI.hbox([l, ask], 6)
		texts.set_meta("ask", ask)
		texts.set_meta("more", more)
		texts.add_child(head)
		texts.move_child(head, 0)
		texts.add_child(more)
	var m := UI.margin(line, 0, 14, 8)
	m.set_meta("find", {"title": title, "text": hint + " " + help})
	m.set_meta("hint", texts.get_meta("hint"))
	m.set_meta("control", control)
	m.set_meta("texts", texts)
	return m


## A changing explanation of a row that was made with a help text: its first sentence below the title, the rest behind
## the "?".
static func explain(r: Control, text: String) -> void:
	var cut := text.find(". ")
	var texts: Control = r.get_meta("texts")
	set_hint(r, text if cut < 0 else text.left(cut + 1))
	var rest := "" if cut < 0 else text.substr(cut + 2)
	var more: Collapsible = texts.get_meta("more")
	(more.get_meta("text") as Label).text = rest
	(texts.get_meta("ask") as Control).visible = not rest.is_empty()
	more.visible = more.expanded and not rest.is_empty()
	r.set_meta("find", {"title": r.get_meta("find")["title"], "text": text})


static func _help_fold(text: String) -> Collapsible:
	var l := UI.muted(text, true)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.4))
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(Color(AppTheme.ACCENT, 0.1), 7, Color.TRANSPARENT, 0, 10, 8))
	p.add_child(l)
	var c := UI.collapsible(p, false)
	c.name = "Help"
	c.set_meta("text", l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func _help_button(more: Collapsible) -> Button:
	var b := UI.icon_button("circle-help", I18n.t("More about this"), Callable(), 15)
	b.name = "HelpButton"
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_ALL
	b.modulate = Color(1, 1, 1, 0.65)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for st: String in ["normal", "hover", "pressed", "hover_pressed"]:
		b.add_theme_stylebox_override(st, box(Color.TRANSPARENT, 6, Color.TRANSPARENT, 0, 2, 0))
	b.mouse_entered.connect(func() -> void: b.modulate.a = 1.0)
	b.mouse_exited.connect(func() -> void: b.modulate.a = 0.65)
	b.pressed.connect(func() -> void: more.expanded = not more.expanded)
	return b


## Rows below each other with a fine line between them (hidden rows have none).
class Rows:
	extends VBoxContainer

	func _init() -> void:
		add_theme_constant_override("separation", 0)
		sort_children.connect(queue_redraw)

	func _draw() -> void:
		var first := true
		for c: Node in get_children():
			var k := c as Control
			if k == null or not k.visible or k.size.y < 1.0:
				continue
			if not first:
				var y := roundf(k.position.y)
				draw_line(Vector2(UI.s(14), y), Vector2(size.x - UI.s(14), y), Color(AppTheme.BORDER, 0.7), maxf(1.0, UI.scale * 0.5))
			first = false


## A small picture with its name; the chosen one has a frame in the accent colour.
class Tile:
	extends Button
	var pic: Control
	var caption: Label
	var _draw_pic: Callable

	func setup(title: String, picture: Variant, w: float, h: float) -> void:
		toggle_mode = true
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		tooltip_text = title
		for st: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			add_theme_stylebox_override(st, StyleBoxEmpty.new())
		if picture is Callable:
			pic = Control.new()
			_draw_pic = picture
			pic.draw.connect(func() -> void: _draw_pic.call(pic, button_pressed))
		else:
			var t := TextureRect.new()
			t.texture = picture
			t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			pic = t
		pic.clip_contents = true
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		var g := UI.s(4)
		pic.offset_left = g
		pic.offset_right = -g
		pic.offset_top = g
		pic.offset_bottom = g + UI.s(h)
		add_child(pic)
		caption = UI.label(title, "Small")
		caption.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		caption.offset_top = -UI.s(20)
		add_child(caption)
		custom_minimum_size = Vector2(UI.s(w) + 2 * g, UI.s(h) + 2 * g + UI.s(24))
		toggled.connect(func(_on: bool) -> void: sync())

	func set_width(px: float, ratio: float) -> void:
		var g := UI.s(4)
		var high := roundf((px - 2 * g) * ratio)
		if is_equal_approx(custom_minimum_size.x, px) and is_equal_approx(pic.offset_bottom, g + high):
			return
		pic.offset_bottom = g + high
		custom_minimum_size = Vector2(px, high + 2 * g + UI.s(24))
		queue_redraw()

	func sync() -> void:
		caption.add_theme_color_override("font_color", AppTheme.TEXT if button_pressed else AppTheme.MUTED)
		pic.queue_redraw()
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, Vector2(size.x, pic.size.y + 2 * UI.s(4)))
		if button_pressed:
			draw_style_box(SettingsKit.box(Color.TRANSPARENT, 8, AppTheme.ACCENT, 2), r)
		elif has_focus() or is_hovered():
			draw_style_box(SettingsKit.box(Color.TRANSPARENT, 8, Color(AppTheme.TEXT, 0.35), 1), r)
