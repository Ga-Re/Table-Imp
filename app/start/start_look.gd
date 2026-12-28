class_name StartLook
extends RefCounted
## The chosen design on the start screen and in the guided setup: its drawn frames where it has them, the plain boxes
## of the start screen otherwise (design level "off" or a scheme that only brings colours).
## The colours of moods, worlds and campaigns are content, not design: they stay as they are and only tint the frames.


## Does the design draw this part?
static func has(part: String) -> bool:
	return AppDesign.has(part)


## The card frame of the design's level ("card" in full, "card.light" in light).
static func card_part() -> String:
	return "card" if AppDesign.level == "full" or not AppDesign.has("card.light") else "card.light"


## A panel: the design's card frame, else `plain`. line = colour of the frame line ("" = the design's own, "#hex" or a
## colour name). keep_pad: the inner margins of `plain` (for panels whose content is laid out to them).
static func panel(plain: StyleBox, part: String = "", line: String = "", keep_pad := false) -> StyleBox:
	var p := part if not part.is_empty() else card_part()
	if not AppDesign.has(p):
		return plain
	var b := AppDesign.box(p, "", plain, {} if line.is_empty() else {"line": line})
	if b == null:
		return plain
	if keep_pad and plain != null:
		for i in 4:
			b.set_content_margin(i, plain.get_margin(i))
	return b


## Button looks of a selectable box in the design: its "button" states, the chosen one with the line in `tint`.
## Returns false when the design draws no buttons (the caller keeps its plain look).
static func button(b: Button, chosen: bool, tint: Color, keep_pad: StyleBox = null) -> bool:
	if not AppDesign.has("button"):
		return false
	var hex := "#" + tint.to_html(false)
	for st: Array in [["normal", "pressed" if chosen else "normal"], ["hover", "hover"], ["pressed", "pressed"],
			["hover_pressed", "pressed"], ["disabled", "disabled"]]:
		var vars := {"line": hex} if chosen or str(st[0]) in ["pressed", "hover_pressed"] else {}
		var sb := AppDesign.box("button", str(st[1]), keep_pad, vars)
		if sb == null:
			return false
		if keep_pad != null:
			for i in 4:
				sb.set_content_margin(i, keep_pad.get_margin(i))
		b.add_theme_stylebox_override(str(st[0]), sb)
	return true


## A big button drawn as the design's card: the line in `tint` while hovered (and always when `lit`).
## Returns false when the design draws no cards (the caller keeps its plain look).
static func card_button(b: Button, tint: Color, lit: bool) -> bool:
	var p := card_part()
	if not AppDesign.has(p):
		return false
	var hex := "#" + tint.to_html(false)
	var plain := AppDesign.box(p, "", null, {"line": hex} if lit else {})
	var hot := AppDesign.box(p, "", null, {"line": hex})
	if plain == null or hot == null:
		return false
	for st: Array in [["normal", plain], ["disabled", plain], ["hover", hot], ["pressed", hot], ["hover_pressed", hot]]:
		b.add_theme_stylebox_override(str(st[0]), st[1])
	return true


## The line of the design around a picture (part "outline"), laid over `host` (full rect, no input). null = none.
static func outline(host: Control, line: String = "") -> Control:
	if not AppDesign.has("outline"):
		return null
	var sb := AppDesign.box("outline", "", null, {} if line.is_empty() else {"line": line})
	if sb == null:
		return null
	var p := Panel.new()
	p.name = "DesignOutline"
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", sb)
	host.add_child(UI.full_rect(p))
	return p


## Text colour on a coloured disc, pill or mark: the darkest colour of the design, or its text colour on dark ones.
static func on(c: Color) -> Color:
	if AppTheme.is_light():
		return AppTheme.readable_on(c)
	var dark := AppTheme.BG.darkened(0.5)
	return dark if c.get_luminance() > 0.42 else AppTheme.TEXT


## The warm colour of headings over the start screen (the line above titles, "Recommended"): the design's accent.
static func eyebrow() -> Color:
	return AppTheme.ACCENT


## The colour of a campaign's or world's tile on the start screen as a row of dots: "automatic" (the colour that follows
## from its id, shown in the first dot), the start screen's colours and any other colour.
## hex: the colour chosen now ("" = automatic). on_pick.call(hex).
static func color_row(id: String, hex: String, on_pick: Callable) -> Control:
	var row := UI.flow([], 8)
	row.name = "TileColour"
	var state := {"hex": hex if Color.html_is_valid(hex) else ""}
	var dots: Array[Button] = []
	var choices: Array = [["Automatic##colour", ""]]
	for c: String in StartData.COLORS:
		choices.append(["", c])
	var pick := UI.color_button(str(state["hex"]) if not str(state["hex"]).is_empty() else "#" + StartData.color_of(id).to_html(false))
	pick.name = "Other"
	pick.tooltip_text = I18n.t("Any other colour")
	pick.custom_minimum_size = UI.sv(56, 30)
	var chosen := func(h: String) -> void:
		state["hex"] = h
		for d: Button in dots:
			d.queue_redraw()
		on_pick.call(h)
	for ch: Array in choices:
		var h := str(ch[1])
		var col := Color(h) if not h.is_empty() else StartData.color_of(id)
		var b := Button.new()
		b.theme_type_variation = "Flat"
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = UI.sv(30, 30)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = I18n.t(str(ch[0])) if not str(ch[0]).is_empty() else h
		b.set_meta("color", h)
		b.draw.connect(func() -> void:
			var c := b.size * 0.5
			if str(state["hex"]).to_lower() == h.to_lower():
				b.draw_circle(c, UI.s(14), AppTheme.TEXT, false, UI.s(2), true)
			b.draw_circle(c, UI.s(10), col, true, -1.0, true)
			if h.is_empty():           # automatic: a small "A" on the dot
				var f := b.get_theme_default_font()
				var fs := int(UI.s(11))
				var w := f.get_string_size("A", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				b.draw_string(f, c + Vector2(-w * 0.5, f.get_ascent(fs) * 0.5 - UI.s(1)), "A", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, StartLook.on(col)))
		b.pressed.connect(chosen.bind(h))
		dots.append(b)
		row.add_child(b)
	# only when the picker closes: one save for the colour that was settled on
	pick.popup_closed.connect(func() -> void:
		var h := "#" + pick.color.to_html(false)
		if h != str(state["hex"]):
			chosen.call(h))
	row.add_child(pick)
	return row
