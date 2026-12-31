class_name AppTheme
extends RefCounted
## Builds the application Theme in code. All pixel values are multiplied by UI.scale (HiDPI).
## Type variations: Label -> H1, H2, H3, Muted, Small, Accent
##                  PanelContainer -> Card, Sidebar, Toolbar, Inset, Toast, Overlay
##                  Button -> Primary, Danger, Flat, Nav, Tool, Chip

static var BG := Color("#121317")
static var SURFACE := Color("#1a1c22")
static var SURFACE2 := Color("#22252d")
static var SURFACE3 := Color("#2c303a")
static var BORDER := Color("#363b48")
static var TEXT := Color("#e7e9ee")
static var MUTED := Color("#9aa1b0")
static var FAINT := Color("#6b7282")
static var ACCENT := Color("#e0a84a")
static var ACCENT_DIM := Color("#8a6a33")
static var ON_ACCENT := Color("#1c1407")
static var DANGER := Color("#e5484d")
static var SUCCESS := Color("#46a758")
static var WARNING := Color("#f5a524")
static var INFO := Color("#5b9dff")


static func sb(bg: Color, radius: float = 6.0, border: Color = Color.TRANSPARENT, border_w: float = 0.0, pad_h: float = 10.0, pad_v: float = 6.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	var k := UI.scale
	s.bg_color = bg
	if AppDesign.radius >= 0.0 and AppDesign.active():
		radius = minf(radius, AppDesign.radius)
	s.set_corner_radius_all(int(radius * k))
	s.border_color = border
	s.set_border_width_all(int(ceil(border_w * k)) if border_w > 0.0 else 0)
	s.content_margin_left = pad_h * k
	s.content_margin_right = pad_h * k
	s.content_margin_top = pad_v * k
	s.content_margin_bottom = pad_v * k
	s.anti_aliasing = true
	return s


## Small boxes (tiles, rows, day cells): the design's "tile" in these colours, otherwise the same as sb(). A see-through
## background stays plain.
static func frame(bg: Color, radius: float = 6.0, border: Color = Color.TRANSPARENT, border_w: float = 0.0, pad_h: float = 10.0, pad_v: float = 6.0) -> StyleBox:
	return _drawn("tile", bg, radius, border, border_w, pad_h, pad_v)


## Very small boxes (day cells, thumbnails): like frame(), without ornament in the corners.
static func cell(bg: Color, radius: float = 6.0, border: Color = Color.TRANSPARENT, border_w: float = 0.0, pad_h: float = 10.0, pad_v: float = 6.0) -> StyleBox:
	return _drawn("cell", bg, radius, border, border_w, pad_h, pad_v)


## Filling of a ProgressBar in another colour (hit points).
static func bar(color: Color) -> StyleBox:
	var b := AppDesign.box("progress_fill", "", null, {"bar": "#" + color.to_html(false), "bar_hi": "#" + color.lightened(0.25).to_html(false)}) if AppDesign.has("progress_fill") else null
	return b if b != null else sb(color, 5, Color.TRANSPARENT, 0, 0, 0)


## A text colour that reads well on `bg` in the design in use: the design's own colours first (text, on-accent, ground),
## black or white when none of them does (contrast 4.5).
static func readable_on(bg: Color) -> Color:
	var solid := Color(bg, 1.0)
	for c: Color in [TEXT, ON_ACCENT, BG]:
		if AppLooks.contrast(c, solid) >= 4.5:
			return c
	return Color.BLACK if AppLooks.contrast(Color.BLACK, solid) >= AppLooks.contrast(Color.WHITE, solid) else Color.WHITE


static func is_light() -> bool:
	return BG.get_luminance() > 0.4


## The ground pushed away from the text: darker in a dark design, lighter in a light one. For veils over pictures that
## carry text in the design's colours.
static func ground(amount: float) -> Color:
	return BG.lightened(amount) if is_light() else BG.darkened(amount)


static var _inks := {}                      # colour -> ink() on the light ground _inks_on (long lists ask for each row)
static var _inks_on: Array = []


## A colour that belongs to a thing (category, state, tile) as text, icon or line on the design's surfaces: `lift` lighter
## in a dark design; in a light one as dark as reading needs it.
static func ink(color: Color, lift: float = 0.0) -> Color:
	if not is_light():
		return color.lightened(lift) if lift > 0.0 else color
	if _inks_on != [SURFACE, BG]:
		_inks.clear()
		_inks_on = [SURFACE, BG]
	if _inks.has(color):
		return _inks[color]
	var c := Color(color, 1.0)
	for i in 24:
		if AppLooks.contrast(c, SURFACE) >= 4.5 and AppLooks.contrast(c, BG) >= 4.5:
			break
		c = c.darkened(0.06)
	_inks[color] = Color(c, color.a)
	return _inks[color]


## The area behind something in that colour (a tile without a picture).
static func wash(color: Color, amount: float) -> Color:
	return color.lightened(amount) if is_light() else color.darkened(amount)


## Badges and tags: the design's "badge", otherwise sb(). A see-through colour is laid over the surface.
static func pill(bg: Color, radius: float = 9.0, border: Color = Color.TRANSPARENT, border_w: float = 0.0, pad_h: float = 8.0, pad_v: float = 1.0) -> StyleBox:
	return _drawn("badge", SURFACE2.blend(bg), radius, border, border_w, pad_h, pad_v)


static func _drawn(part: String, bg: Color, radius: float, border: Color, border_w: float, pad_h: float, pad_v: float) -> StyleBox:
	var plain := sb(bg, radius, border, border_w, pad_h, pad_v)
	if not AppDesign.has(part) or bg.a < 0.9:
		return plain
	var line: Variant = "#" + SURFACE2.blend(border).to_html(false)
	if border_w <= 0.0 or border.a <= 0.0:
		line = "#" + bg.lightened(0.08).to_html(false)
	elif border == BORDER:
		line = ["line", 0.62]
	var b := AppDesign.box(part, "strong" if border_w > 1.0 else "", plain, {"fill": "#" + bg.to_html(false), "fill_hi": "#" + bg.lightened(0.035).to_html(false), "line": line})
	return b if b != null else plain


## Only the line of a frame(), to be drawn above a picture.
static func outline(border: Color, radius: float = 8.0, border_w: float = 1.0) -> StyleBox:
	if AppDesign.has("outline"):
		var line: Variant = ["line", 0.62] if border == BORDER else "#" + border.to_html(false)
		return AppDesign.box("outline", "strong" if border_w > 1.0 else "", null, {"line": line})
	var plain := sb(Color.TRANSPARENT, radius, border, border_w, 0, 0)
	plain.draw_center = false
	return plain


## The big frame of a card with the given inner margins (never less than its drawn edge), e.g. for lists that go to the rim.
static func card(pad_h: float, pad_v: float) -> StyleBox:
	var part := "card" if AppDesign.rich() else "card.light"
	if not AppDesign.has(part):
		return sb(SURFACE, 10, BORDER, 1, pad_h, pad_v)
	var b := AppDesign.box(part)
	var e := AppDesign.edge(part)
	for side in 4:
		b.set_content_margin(side, UI.s(maxf(pad_h if side in [SIDE_LEFT, SIDE_RIGHT] else pad_v, e)))
	return b


## ornament: level of the design parts (AppDesign), "" = the user's setting.
static func build(ornament: String = "") -> Theme:
	var k := UI.scale
	var t := Theme.new()
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Inter", "SF Pro Text", "Helvetica Neue", "Segoe UI", "Noto Sans", "sans-serif"])  # i18n-ok
	font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	var bold_face := SystemFont.new()
	bold_face.font_names = font.font_names
	bold_face.font_weight = 650
	# foundation-fix (wave 8): the macOS lookup resolves weight/italic requests for Helvetica Neue to
	# the Regular face, so [b]/[i] and the H1–H3 headers rendered plain. styled() keeps a real face when
	# the system has one and synthesises the missing style otherwise.
	var bold := styled(font, bold_face, true, false)
	var italic := styled(font, _italic(font), false, true)
	var bold_italic := styled(font, _italic(bold_face), true, true)
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["SF Mono", "Menlo", "JetBrains Mono", "Consolas", "monospace"])
	t.default_font = font
	t.default_font_size = int(14 * k)

	# ---- Label
	t.set_color("font_color", "Label", TEXT)
	# "Number": figures in tables – the body's bold face always (a design's heading face may have old-style figures: "10" ~ "IO")
	for v: Array in [["H1", 24, TEXT, true], ["H2", 18, TEXT, true], ["H3", 15, TEXT, true], ["Muted", 13, MUTED, false], ["Small", 12, MUTED, false], ["Accent", 14, ACCENT, true], ["Number", 15, TEXT, true]]:
		t.set_type_variation(v[0], "Label")
		t.set_font_size("font_size", v[0], int(v[1] * k))
		t.set_color("font_color", v[0], v[2])
		if v[3]:
			t.set_font("font", v[0], bold)

	# ---- Button
	var focus := sb(Color.TRANSPARENT, 6, ACCENT.darkened(0.2), 1.5)
	focus.draw_center = false
	_button(t, "Button", SURFACE3, SURFACE3.lightened(0.08), SURFACE3.darkened(0.15), TEXT, focus)
	t.set_color("font_disabled_color", "Button", FAINT)
	t.set_color("icon_disabled_color", "Button", FAINT)
	t.set_constant("h_separation", "Button", int(6 * k))
	t.set_type_variation("Primary", "Button")
	_button(t, "Primary", ACCENT, ACCENT.lightened(0.12), ACCENT.darkened(0.12), ON_ACCENT, focus)
	t.set_font("font", "Primary", bold)
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		t.set_color(c, "Primary", ON_ACCENT)
	t.set_type_variation("Danger", "Button")
	if BG.get_luminance() > 0.4:                 # dark text needs a light tint of the colour
		_button(t, "Danger", SURFACE.lerp(DANGER, 0.2), SURFACE.lerp(DANGER, 0.3), SURFACE.lerp(DANGER, 0.38), TEXT, focus)
	else:
		_button(t, "Danger", DANGER.darkened(0.35), DANGER.darkened(0.2), DANGER.darkened(0.45), TEXT, focus)
	t.set_type_variation("Flat", "Button")
	_button(t, "Flat", Color.TRANSPARENT, Color(TEXT, 0.07), Color(TEXT, 0.12), TEXT, focus, 6, 4)
	# sidebar navigation entries (toggle)
	t.set_type_variation("Nav", "Button")
	_button(t, "Nav", Color.TRANSPARENT, Color(TEXT, 0.05), Color(ACCENT, 0.16), MUTED, focus, 12, 8)
	t.set_color("font_pressed_color", "Nav", ACCENT)
	t.set_color("font_hover_pressed_color", "Nav", ACCENT)
	t.set_color("icon_pressed_color", "Nav", ACCENT)
	t.set_color("icon_hover_pressed_color", "Nav", ACCENT)
	t.set_color("icon_normal_color", "Nav", MUTED)
	t.set_color("font_hover_color", "Nav", TEXT)
	t.set_constant("h_separation", "Nav", int(10 * k))
	# editor tool buttons (square toggle)
	t.set_type_variation("Tool", "Button")
	_button(t, "Tool", Color.TRANSPARENT, Color(TEXT, 0.07), Color(ACCENT, 0.22), TEXT, focus, 7, 7)
	t.set_color("icon_pressed_color", "Tool", ACCENT)
	t.set_color("icon_hover_pressed_color", "Tool", ACCENT)
	# small pill (tags / filters, toggle)
	t.set_type_variation("Chip", "Button")
	_button(t, "Chip", SURFACE2, SURFACE3, Color(ACCENT, 0.25), MUTED, focus, 10, 2, 12)
	t.set_font_size("font_size", "Chip", int(12 * k))
	var chosen := ACCENT                          # a chosen pill is tinted with the accent: its text has to read on that
	for under: Color in [BG, SURFACE]:
		if AppLooks.contrast(ACCENT, under.lerp(ACCENT, 0.25)) < 4.6:
			chosen = TEXT
	for c: String in ["font_pressed_color", "font_hover_pressed_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		t.set_color(c, "Chip", chosen)

	# OptionButton / MenuButton / CheckBox / CheckButton
	_button(t, "OptionButton", SURFACE2, SURFACE3, SURFACE2.darkened(0.1), TEXT, focus)
	t.set_stylebox("normal", "OptionButton", sb(SURFACE2, 6, BORDER, 1))
	_button(t, "MenuButton", Color.TRANSPARENT, Color(TEXT, 0.07), Color(TEXT, 0.12), TEXT, focus)
	for cls in ["CheckBox", "CheckButton"]:
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_hover_color", cls, TEXT)
		t.set_color("font_pressed_color", cls, TEXT)
		t.set_constant("h_separation", cls, int(6 * k))
		t.set_color("font_hover_pressed_color", cls, TEXT)
		t.set_color("font_focus_color", cls, TEXT)
		t.set_color("font_disabled_color", cls, FAINT)
		for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			t.set_stylebox(st, cls, sb(Color.TRANSPARENT, 4, Color.TRANSPARENT, 0, 2, 3))
	_checks(t)

	# ---- text inputs
	var input := sb(BG.lightened(0.02), 6, BORDER, 1, 8, 5)
	var input_focus := sb(BG.lightened(0.02), 6, ACCENT_DIM, 1, 8, 5)
	for cls in ["LineEdit", "TextEdit", "CodeEdit"]:
		t.set_stylebox("normal", cls, input)
		t.set_stylebox("focus", cls, input_focus)
		t.set_stylebox("read_only", cls, sb(SURFACE, 6, BORDER, 1, 8, 5))
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_placeholder_color", cls, FAINT)
		t.set_color("caret_color", cls, ACCENT)
		t.set_color("selection_color", cls, Color(ACCENT, 0.35))
	t.set_color("font_uneditable_color", "LineEdit", MUTED)
	t.set_color("background_color", "TextEdit", Color.TRANSPARENT)
	t.set_color("background_color", "CodeEdit", Color.TRANSPARENT)
	t.set_color("current_line_color", "CodeEdit", Color(TEXT, 0.03))
	t.set_color("line_number_color", "CodeEdit", FAINT)
	t.set_font("font", "CodeEdit", mono)
	t.set_font_size("font_size", "CodeEdit", int(13 * k))
	t.set_constant("line_spacing", "TextEdit", int(5 * k))
	t.set_constant("line_spacing", "CodeEdit", int(5 * k))

	# ---- panels
	t.set_stylebox("panel", "PanelContainer", sb(SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	t.set_stylebox("panel", "Panel", sb(SURFACE, 0))
	for v: Array in [
		["Card", sb(SURFACE2, 10, BORDER, 1, 14, 12)],
		["Sidebar", sb(SURFACE, 0, Color.TRANSPARENT, 0, 8, 10)],
		["Toolbar", sb(SURFACE, 0, Color.TRANSPARENT, 0, 10, 6)],
		["Inset", sb(BG, 8, BORDER, 1, 8, 8)],
		["Toast", sb(SURFACE3, 10, BORDER, 1, 14, 10)],
		["Overlay", sb(Color(SURFACE, 0.92), 10, BORDER, 1, 10, 8)],
	]:
		t.set_type_variation(v[0], "PanelContainer")
		t.set_stylebox("panel", v[0], v[1])

	# ---- windows / dialogs / popups
	t.set_stylebox("panel", "AcceptDialog", sb(SURFACE, 0, Color.TRANSPARENT, 0, 16, 16))
	t.set_stylebox("embedded_border", "Window", sb(SURFACE, 8, BORDER, 1))
	t.set_stylebox("panel", "PopupPanel", sb(SURFACE2, 8, BORDER, 1, 8, 8))
	t.set_stylebox("panel", "PopupMenu", sb(SURFACE2, 8, BORDER, 1, 6, 6))
	t.set_stylebox("hover", "PopupMenu", sb(Color(ACCENT, 0.2), 5))
	t.set_stylebox("separator", "PopupMenu", _line(BORDER))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", TEXT)
	t.set_color("font_disabled_color", "PopupMenu", FAINT)
	t.set_color("font_separator_color", "PopupMenu", MUTED)
	t.set_constant("v_separation", "PopupMenu", int(8 * k))
	t.set_constant("h_separation", "PopupMenu", int(8 * k))
	t.set_constant("item_start_padding", "PopupMenu", int(8 * k))
	t.set_constant("item_end_padding", "PopupMenu", int(8 * k))
	t.set_stylebox("panel", "TooltipPanel", sb(SURFACE3, 6, BORDER, 1, 8, 5))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", int(12 * k))

	# ---- Tree / ItemList
	for cls in ["Tree", "ItemList"]:
		t.set_stylebox("panel", cls, sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 4, 4))
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
		t.set_stylebox("selected", cls, sb(Color(ACCENT, 0.18), 5))
		t.set_stylebox("selected_focus", cls, sb(Color(ACCENT, 0.24), 5))
		t.set_stylebox("hovered", cls, sb(Color(TEXT, 0.05), 5))
		t.set_stylebox("cursor", cls, StyleBoxEmpty.new())
		t.set_stylebox("cursor_unfocused", cls, StyleBoxEmpty.new())
		t.set_color("font_color", cls, TEXT)
		t.set_color("font_selected_color", cls, TEXT)
		t.set_color("font_hovered_color", cls, TEXT)
		t.set_color("guide_color", cls, Color.TRANSPARENT)
	t.set_stylebox("hovered_dimmed", "Tree", sb(Color(TEXT, 0.03), 5))
	t.set_stylebox("hovered_selected", "Tree", sb(Color(ACCENT, 0.24), 5))
	t.set_stylebox("hovered_selected_focus", "Tree", sb(Color(ACCENT, 0.28), 5))
	t.set_stylebox("hovered_selected", "ItemList", sb(Color(ACCENT, 0.24), 5))
	t.set_stylebox("hovered_selected_focus", "ItemList", sb(Color(ACCENT, 0.28), 5))
	t.set_stylebox("title_button_normal", "Tree", sb(SURFACE2, 0, Color.TRANSPARENT, 0, 8, 4))
	t.set_stylebox("title_button_hover", "Tree", sb(SURFACE3, 0, Color.TRANSPARENT, 0, 8, 4))
	t.set_stylebox("title_button_pressed", "Tree", sb(SURFACE3, 0, Color.TRANSPARENT, 0, 8, 4))
	t.set_color("title_button_color", "Tree", MUTED)
	t.set_color("relationship_line_color", "Tree", BORDER)
	t.set_color("children_hl_line_color", "Tree", BORDER)
	t.set_color("parent_hl_line_color", "Tree", BORDER)
	t.set_color("drop_position_color", "Tree", ACCENT)
	t.set_constant("v_separation", "Tree", int(6 * k))
	t.set_constant("icon_h_separation", "Tree", int(6 * k))
	t.set_constant("inner_item_margin_left", "Tree", int(4 * k))
	t.set_constant("item_margin", "Tree", int(16 * k))
	t.set_constant("draw_relationship_lines", "Tree", 0)
	t.set_constant("v_separation", "ItemList", int(6 * k))
	t.set_constant("h_separation", "ItemList", int(6 * k))
	t.set_constant("icon_margin", "ItemList", int(6 * k))

	# ---- Tabs
	var tab_sel := sb(SURFACE2, 0, Color.TRANSPARENT, 0, 14, 7)
	tab_sel.border_color = ACCENT
	tab_sel.border_width_bottom = int(2 * k)
	var tab_un := sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 14, 7)
	var tab_hover := sb(Color(TEXT, 0.04), 0, Color.TRANSPARENT, 0, 14, 7)
	for cls in ["TabContainer", "TabBar"]:
		t.set_stylebox("tab_selected", cls, tab_sel)
		t.set_stylebox("tab_unselected", cls, tab_un)
		t.set_stylebox("tab_hovered", cls, tab_hover)
		t.set_stylebox("tab_focus", cls, StyleBoxEmpty.new())
		t.set_stylebox("tab_disabled", cls, tab_un)
		t.set_color("font_selected_color", cls, TEXT)
		t.set_color("font_unselected_color", cls, MUTED)
		t.set_color("font_hovered_color", cls, TEXT)
		# icons are white pictures: tinted like the text (on a light design a white icon would hardly show)
		t.set_color("icon_selected_color", cls, TEXT)
		t.set_color("icon_unselected_color", cls, MUTED)
		t.set_color("icon_hovered_color", cls, TEXT)
		t.set_color("icon_disabled_color", cls, FAINT)
	# icon-only tabs (AppTabs once only the current tab keeps its title): the same look with tighter padding, so a side
	# panel keeps every tab within one click; the current tab keeps its own box (and a design's tab picture)
	t.set_type_variation("TabBarCompact", "TabBar")
	t.set_stylebox("tab_unselected", "TabBarCompact", sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 7, 7))
	t.set_stylebox("tab_hovered", "TabBarCompact", sb(Color(TEXT, 0.04), 0, Color.TRANSPARENT, 0, 7, 7))
	t.set_stylebox("tab_disabled", "TabBarCompact", sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 7, 7))
	t.set_stylebox("panel", "TabContainer", sb(SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	t.set_stylebox("tabbar_background", "TabContainer", sb(SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	t.set_constant("side_margin", "TabContainer", 0)
	t.set_constant("icon_separation", "TabContainer", int(6 * k))
	t.set_constant("h_separation", "TabBar", int(6 * k))

	# ---- scrollbars / sliders / progress / separators / split
	for cls in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", cls, sb(Color.TRANSPARENT, 4, Color.TRANSPARENT, 0, 4, 4))
		t.set_stylebox("scroll_focus", cls, sb(Color.TRANSPARENT, 4, Color.TRANSPARENT, 0, 4, 4))
		t.set_stylebox("grabber", cls, sb(Color(TEXT, 0.14), 4, Color.TRANSPARENT, 0, 4, 4))
		t.set_stylebox("grabber_highlight", cls, sb(Color(TEXT, 0.24), 4, Color.TRANSPARENT, 0, 4, 4))
		t.set_stylebox("grabber_pressed", cls, sb(Color(ACCENT, 0.6), 4, Color.TRANSPARENT, 0, 4, 4))
	for cls in ["HSlider", "VSlider"]:
		t.set_stylebox("slider", cls, sb(SURFACE3, 3, Color.TRANSPARENT, 0, 2, 2))
		t.set_stylebox("grabber_area", cls, sb(ACCENT_DIM, 3, Color.TRANSPARENT, 0, 2, 2))
		t.set_stylebox("grabber_area_highlight", cls, sb(ACCENT, 3, Color.TRANSPARENT, 0, 2, 2))
		var knob := UI.disc_texture(int(14 * k), TEXT)
		t.set_icon("grabber", cls, knob)
		t.set_icon("grabber_highlight", cls, knob)
		t.set_icon("grabber_disabled", cls, UI.disc_texture(int(14 * k), FAINT))
	t.set_stylebox("background", "ProgressBar", sb(SURFACE3, 5, Color.TRANSPARENT, 0, 0, 0))
	t.set_stylebox("fill", "ProgressBar", sb(ACCENT, 5, Color.TRANSPARENT, 0, 0, 0))
	t.set_color("font_color", "ProgressBar", TEXT)
	t.set_font_size("font_size", "ProgressBar", int(11 * k))
	t.set_stylebox("separator", "HSeparator", _line(BORDER))
	t.set_stylebox("separator", "VSeparator", _line(BORDER, true))
	t.set_constant("separation", "HSeparator", int(9 * k))
	t.set_constant("separation", "VSeparator", int(9 * k))
	for cls in ["SplitContainer", "HSplitContainer", "VSplitContainer"]:
		t.set_constant("separation", cls, int(6 * k))
		t.set_constant("minimum_grab_thickness", cls, int(8 * k))
		t.set_constant("autohide", cls, 1)

	# ---- containers
	for cls in ["HBoxContainer", "VBoxContainer"]:
		t.set_constant("separation", cls, int(8 * k))
	t.set_constant("h_separation", "GridContainer", int(10 * k))
	t.set_constant("v_separation", "GridContainer", int(8 * k))
	t.set_constant("h_separation", "HFlowContainer", int(8 * k))
	t.set_constant("v_separation", "HFlowContainer", int(8 * k))
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		t.set_constant(side, "MarginContainer", int(12 * k))

	# ---- number fields: the arrows are white pictures, tinted like text (white would vanish on a light design)
	for c: String in ["up_icon_modulate", "down_icon_modulate"]:
		t.set_color(c, "SpinBox", MUTED)
	for c: String in ["up_hover_icon_modulate", "up_pressed_icon_modulate", "down_hover_icon_modulate", "down_pressed_icon_modulate"]:
		t.set_color(c, "SpinBox", TEXT)
	for c: String in ["up_disabled_icon_modulate", "down_disabled_icon_modulate"]:
		t.set_color(c, "SpinBox", FAINT)

	# ---- RichTextLabel
	t.set_color("default_color", "RichTextLabel", TEXT)
	t.set_font("bold_font", "RichTextLabel", bold)
	t.set_font("mono_font", "RichTextLabel", mono)
	t.set_font("italics_font", "RichTextLabel", italic)
	t.set_font("bold_italics_font", "RichTextLabel", bold_italic)
	for fs in ["normal_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size", "mono_font_size"]:
		t.set_font_size(fs, "RichTextLabel", int(14 * k))
	t.set_constant("line_separation", "RichTextLabel", int(4 * k))
	t.set_stylebox("focus", "RichTextLabel", StyleBoxEmpty.new())

	# ---- FoldableContainer
	if ClassDB.class_exists("FoldableContainer"):
		t.set_stylebox("title_panel", "FoldableContainer", sb(SURFACE2, 6, Color.TRANSPARENT, 0, 8, 5))
		t.set_stylebox("title_hover_panel", "FoldableContainer", sb(SURFACE3, 6, Color.TRANSPARENT, 0, 8, 5))
		t.set_stylebox("title_collapsed_panel", "FoldableContainer", sb(SURFACE2, 6, Color.TRANSPARENT, 0, 8, 5))
		t.set_stylebox("title_collapsed_hover_panel", "FoldableContainer", sb(SURFACE3, 6, Color.TRANSPARENT, 0, 8, 5))
		t.set_stylebox("panel", "FoldableContainer", sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 4, 8))
		t.set_stylebox("focus", "FoldableContainer", StyleBoxEmpty.new())
		t.set_color("font_color", "FoldableContainer", TEXT)
		t.set_font("font", "FoldableContainer", bold)
	AppDesign.dress(t, ornament if not ornament.is_empty() else AppDesign.level)
	return t


static func _button(t: Theme, type: String, normal: Color, hover: Color, pressed: Color, text: Color, focus: StyleBox, pad_h: float = 12.0, pad_v: float = 6.0, radius: float = 6.0) -> void:
	t.set_stylebox("normal", type, sb(normal, radius, Color.TRANSPARENT, 0, pad_h, pad_v))
	t.set_stylebox("hover", type, sb(hover, radius, Color.TRANSPARENT, 0, pad_h, pad_v))
	t.set_stylebox("pressed", type, sb(pressed, radius, Color.TRANSPARENT, 0, pad_h, pad_v))
	t.set_stylebox("hover_pressed", type, sb(pressed, radius, Color.TRANSPARENT, 0, pad_h, pad_v))
	t.set_stylebox("disabled", type, sb(Color(normal, normal.a * 0.5), radius, Color.TRANSPARENT, 0, pad_h, pad_v))
	t.set_stylebox("focus", type, focus)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, type, text)
	for c in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		t.set_color(c, type, text)


## checkbox (wave 12): the app's own check marks (UI kit renderer, rasterised at UI.scale) on every
## control that draws one — CheckBox (box + radio), CheckButton (switch incl. mirrored), PopupMenu
## (full box for check items, unchecked visible too; radio circle for radio items — also every
## OptionButton list) and Tree check cells (incl. indeterminate). Per-control overrides win over these:
## only the deliberate ones stay (green checklist circles, the notes eye icons).
const CHECK_PX := 18.0          # CheckBox / radio (logical px)
const MENU_CHECK_PX := 16.0     # PopupMenu / OptionButton list
const TREE_CHECK_PX := 16.0     # Tree check cells
const SWITCH_H := 20.0          # CheckButton (34 × 20)

static func _checks(t: Theme) -> void:
	for d: bool in [false, true]:
		var sfx := "_disabled" if d else ""
		for spec: Array in [["CheckBox", CHECK_PX], ["PopupMenu", MENU_CHECK_PX]]:
			t.set_icon("checked" + sfx, spec[0], UI.check_icon("on", d, spec[1]))
			t.set_icon("unchecked" + sfx, spec[0], UI.check_icon("off", d, spec[1]))
			t.set_icon("radio_checked" + sfx, spec[0], UI.radio_icon(true, d, spec[1]))
			t.set_icon("radio_unchecked" + sfx, spec[0], UI.radio_icon(false, d, spec[1]))
		t.set_icon("checked" + sfx, "Tree", UI.check_icon("on", d, TREE_CHECK_PX))
		t.set_icon("unchecked" + sfx, "Tree", UI.check_icon("off", d, TREE_CHECK_PX))
		t.set_icon("indeterminate" + sfx, "Tree", UI.check_icon("mixed", d, TREE_CHECK_PX))
		for m: bool in [false, true]:
			var msfx := "_mirrored" if m else ""
			t.set_icon("checked" + sfx + msfx, "CheckButton", UI.switch_icon(true, d, m, SWITCH_H))
			t.set_icon("unchecked" + sfx + msfx, "CheckButton", UI.switch_icon(false, d, m, SWITCH_H))
	t.set_constant("check_h_separation", "Tree", UI.s(4))   # Godot default 4, scaled
	# the drop-down arrows of OptionButton and Tree range cells (Godot's are unscaled 1× bitmaps too)
	var chevron := UI.icon("chevron-down", 14, MUTED)
	t.set_icon("arrow", "OptionButton", chevron)
	t.set_icon("select_arrow", "Tree", chevron)


static func _line(c: Color, vertical: bool = false) -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = c
	l.thickness = maxi(1, int(UI.scale))
	l.vertical = vertical
	return l


static func _italic(base: SystemFont) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = base.font_names
	f.font_weight = base.font_weight
	f.font_italic = true
	return f


# ---------------------------------------------------------------- bold / italic faces

## Synthetic style strength (the same values MarkdownEditor / RichEditor use).
const EMBOLDEN := 0.55
const SLANT := 0.2

## `face` (a SystemFont asking for bold and/or italic) if the system really resolved such a face,
## otherwise a FontVariation over it that synthesises the missing style(s). `regular` is the
## theme's normal font, the reference for "is it really bolder".
static func styled(regular: Font, face: Font, want_bold: bool, want_italic: bool) -> Font:
	var need_bold := want_bold and not is_bold(face, regular)
	var need_italic := want_italic and not is_italic(face)
	if not need_bold and not need_italic:
		return face
	var fv := FontVariation.new()
	fv.base_font = face
	if need_bold:
		fv.variation_embolden = EMBOLDEN
	if need_italic:
		fv.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(SLANT, 1.0), Vector2.ZERO)
	return fv


## True if `f` renders bolder than `regular`: a heavier resolved face, a synthetic embolden, or (for
## variable system fonts whose reported weight stays 400) a visibly wider advance.
static func is_bold(f: Font, regular: Font) -> bool:
	if f == null:
		return false
	if f is FontVariation and (f as FontVariation).variation_embolden > 0.0:
		return true
	if regular == null:
		return false
	if _weight(f) > _weight(regular) + 50:
		return true
	var probe := "Hamburgefonstiv 0123"  # i18n-ok (font metric sample, never shown)
	var w_f := f.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var w_r := regular.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	return w_r > 0.0 and w_f > w_r * 1.02


## True if `f` is a real italic face or a synthetic slant.
static func is_italic(f: Font) -> bool:
	if f == null:
		return false
	if f is FontVariation and absf((f as FontVariation).variation_transform.y.x) > 0.01:
		return true
	var rids: Array = f.get_rids()
	if rids.is_empty():
		return false
	return (TextServerManager.get_primary_interface().font_get_style(rids[0]) & TextServer.FONT_ITALIC) != 0


static func _weight(f: Font) -> int:
	var rids: Array = f.get_rids() if f != null else []
	return TextServerManager.get_primary_interface().font_get_weight(rids[0]) if not rids.is_empty() else 400
