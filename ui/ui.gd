class_name UI
extends RefCounted
## UI kit: static factory helpers so every view looks and behaves the same.
## All UI is built in code (no .tscn per view). Use UI.s(px) for every hard-coded pixel size —
## the app does NOT use viewport stretching; HiDPI is handled by scaling the theme.

## Device/UI scale factor (2.0 on Retina). Set once by app/main.gd before the theme is built.
static var scale: float = 1.0

static var _icon_cache: Dictionary = {}
static var _disc_cache: Dictionary = {}
static var _svg_cache: Dictionary = {}   # checkbox (wave 12): "key|w|h" → Texture2D


## Scale a logical pixel value to device pixels.
static func s(px: float) -> int:
	return int(round(px * scale))


static func sv(x: float, y: float) -> Vector2:
	return Vector2(round(x * scale), round(y * scale))

## Show a file or folder in Finder / Explorer. macOS: a file is selected in its folder, a folder is opened – through the `open`
## program, because the native call blocks the whole app while Finder does not answer. -> false (with a toast) when `path`
## does not exist.
static func reveal(path: String) -> bool:
	var p := ProjectSettings.globalize_path(path) if not path.is_empty() else ""
	if p.is_empty() or not (FileAccess.file_exists(p) or DirAccess.dir_exists_absolute(p)):
		App.toast(I18n.t("The file or folder does not exist (any more)."), "warning")
		return false
	if OS.get_name() == "macOS":
		return OS.create_process("/usr/bin/open", reveal_args(p)) > 0
	return OS.shell_show_in_file_manager(p) == OK


## Arguments of the `open` program (macOS). An .app folder is selected, not started.
static func reveal_args(p: String) -> PackedStringArray:
	if DirAccess.dir_exists_absolute(p) and p.get_extension().to_lower() != "app":
		return PackedStringArray([p])
	return PackedStringArray(["-R", p])

# ================================================================ icons

## Lucide icon as texture (white by default; cached). size in logical px. Names = the files in assets/icons (IconData). An unknown
## icon is a question mark, a broken one a neutral sign.
static func icon(name: String, size: float = 18.0, color: Color = Color.WHITE) -> Texture2D:
	if name.is_empty():
		return null
	if name == "home":
		name = "house"
	var px := maxi(4, s(size))
	var key := "%s|%d|%s|%s" % [name, px, color.to_html(), IconPacks.signature()]
	if _icon_cache.has(key):
		return _icon_cache[key]
	var svg := IconPacks.svg(name)          # the chosen icon package, or the built-in icon in the design's style
	if svg.is_empty():
		push_warning("UI.icon: unknown icon '%s'" % name)
		svg = IconPacks.svg("circle-help")
	if svg.is_empty():
		svg = IconData.NEUTRAL
	if color != Color.WHITE:
		svg = svg.replace("#ffffff", "#" + color.to_html(false))
	var img := Image.new()
	if img.load_svg_from_string(svg, px / maxf(1.0, IconPacks.declared_width(svg))) != OK or img.is_empty():
		img.load_svg_from_string(IconData.NEUTRAL.replace("#ffffff", "#" + color.to_html(false)), px / 24.0)
	var tex := ImageTexture.create_from_image(img)
	_icon_cache[key] = tex
	return tex


static func has_icon(name: String) -> bool:
	return IconData.has(name) or name == "home"


## Filled anti-aliased circle texture (slider knobs, color dots, token fallbacks).
static func disc_texture(px: int, color: Color) -> Texture2D:
	var key := "%d|%s" % [px, color.to_html()]
	if _disc_cache.has(key):
		return _disc_cache[key]
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	var r := px / 2.0
	for y in px:
		for x in px:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			img.set_pixel(x, y, Color(color, color.a * clampf(r - d, 0.0, 1.0)))
	var tex := ImageTexture.create_from_image(img)
	_disc_cache[key] = tex
	return tex

# ================================================================ check boxes, radios, switches (checkbox, wave 12)
# One renderer for every check mark of the app: the theme (AppTheme._checks) puts these on CheckBox,
# CheckButton, PopupMenu (incl. OptionButton lists) and Tree. Rasterised at UI.scale to exactly
# UI.s(w) × UI.s(h) device px (crisp at every UI scale), cached per key + size.

## Unchecked rim + fill: the rim keeps ≥ 3:1 contrast on BG, SURFACE, SURFACE2, SURFACE3 and Inset
## panels (tests/checkbox_theme_test.gd); the fill darkens whatever lies behind a little.
static var CHECK_RIM: Color:
	get:
		return AppTheme.MUTED
const CHECK_FILL_ALPHA := 0.22
## Opacity of the disabled variants.
const CHECK_DISABLED_ALPHA := 0.45


## An SVG `body` drawn in a `vw × vh` viewBox, rasterised to UI.s(w) × UI.s(h) px. Cached by key.
static func svg_texture(key: String, body: String, w: float, h: float, vw: float = -1.0, vh: float = -1.0) -> Texture2D:
	var ck := "%s|%d|%d" % [key, s(w), s(h)]
	if _svg_cache.has(ck):
		return _svg_cache[ck]
	var img := svg_image(body, w, h, vw, vh)
	if img == null:
		return null
	var tex := ImageTexture.create_from_image(img)
	_svg_cache[ck] = tex
	return tex


## The Image behind svg_texture (tests read its pixels; headless textures have none).
static func svg_image(body: String, w: float, h: float, vw: float = -1.0, vh: float = -1.0, k: float = 0.0) -> Image:
	var pw := maxi(1, s(w) if k <= 0.0 else roundi(w * k))
	var ph := maxi(1, s(h) if k <= 0.0 else roundi(h * k))
	var svg := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %s %s\">%s</svg>" % [
		pw, ph, _num(w if vw <= 0.0 else vw), _num(h if vh <= 0.0 else vh), body]
	var img := Image.new()
	if img.load_svg_from_string(svg, 1.0) != OK:
		return null
	if img.get_width() != pw or img.get_height() != ph:   # guard against rounding inside the rasteriser
		img.resize(pw, ph, Image.INTERPOLATE_BILINEAR)
	return img


static func _num(v: float) -> String:
	return str(snappedf(v, 0.001))


static func _hex(c: Color) -> String:
	return "#" + c.to_html(false)


## SVG body of a check box in an 18 × 18 viewBox. state: "on" | "off" | "mixed".
static func check_svg(state: String, disabled: bool = false) -> String:
	var op := str(CHECK_DISABLED_ALPHA) if disabled else "1"
	var inner := ""
	match state:
		"on":
			inner = "<rect x=\"1\" y=\"1\" width=\"16\" height=\"16\" rx=\"4\" fill=\"%s\"/><path d=\"M5 9.3l2.7 2.7L13 6.4\" fill=\"none\" stroke=\"%s\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>" % [_hex(AppTheme.ACCENT), _hex(AppTheme.ON_ACCENT)]
		"mixed":
			inner = "<rect x=\"1\" y=\"1\" width=\"16\" height=\"16\" rx=\"4\" fill=\"%s\"/><path d=\"M5.5 9h7\" fill=\"none\" stroke=\"%s\" stroke-width=\"2\" stroke-linecap=\"round\"/>" % [_hex(AppTheme.ACCENT), _hex(AppTheme.ON_ACCENT)]
		_:
			inner = "<rect x=\"1.75\" y=\"1.75\" width=\"14.5\" height=\"14.5\" rx=\"3.5\" fill=\"#000000\" fill-opacity=\"%s\" stroke=\"%s\" stroke-width=\"1.5\"/>" % [str(CHECK_FILL_ALPHA), _hex(CHECK_RIM)]
	return "<g opacity=\"%s\">%s</g>" % [op, inner]


## SVG body of a radio button in an 18 × 18 viewBox.
static func radio_svg(on: bool, disabled: bool = false) -> String:
	var op := str(CHECK_DISABLED_ALPHA) if disabled else "1"
	var inner := ""
	if on:
		inner = "<circle cx=\"9\" cy=\"9\" r=\"8\" fill=\"%s\"/><circle cx=\"9\" cy=\"9\" r=\"3.2\" fill=\"%s\"/>" % [_hex(AppTheme.ACCENT), _hex(AppTheme.ON_ACCENT)]
	else:
		inner = "<circle cx=\"9\" cy=\"9\" r=\"7.25\" fill=\"#000000\" fill-opacity=\"%s\" stroke=\"%s\" stroke-width=\"1.5\"/>" % [str(CHECK_FILL_ALPHA), _hex(CHECK_RIM)]
	return "<g opacity=\"%s\">%s</g>" % [op, inner]


## SVG body of a switch in a 34 × 20 viewBox. `mirrored` = right-to-left layout (knob sides swapped).
static func switch_svg(on: bool, disabled: bool = false, mirrored: bool = false) -> String:
	var op := str(CHECK_DISABLED_ALPHA) if disabled else "1"
	var knob_right := on != mirrored
	var cx := "24" if knob_right else "10"
	var inner := ""
	if on:
		inner = "<rect x=\"1\" y=\"1\" width=\"32\" height=\"18\" rx=\"9\" fill=\"%s\"/><circle cx=\"%s\" cy=\"10\" r=\"6.5\" fill=\"%s\"/>" % [_hex(AppTheme.ACCENT), cx, _hex(AppTheme.ON_ACCENT)]
	else:
		inner = "<rect x=\"1.75\" y=\"1.75\" width=\"30.5\" height=\"16.5\" rx=\"8.25\" fill=\"#000000\" fill-opacity=\"%s\" stroke=\"%s\" stroke-width=\"1.5\"/><circle cx=\"%s\" cy=\"10\" r=\"5.5\" fill=\"%s\"/>" % [str(CHECK_FILL_ALPHA), _hex(CHECK_RIM), cx, _hex(CHECK_RIM)]
	return "<g opacity=\"%s\">%s</g>" % [op, inner]


## A check mark drawn by the design (null = the kit's own).
static func _design_mark(part: String, disabled: bool, w: float, h: float) -> Texture2D:
	return AppDesign.icon(part, w, h, CHECK_DISABLED_ALPHA if disabled else 1.0)


## Colours or design changed: drawn pictures are made again.
static func clear_drawn() -> void:
	_svg_cache.clear()


## Check box texture, `size` logical px square. state: "on" | "off" | "mixed" (Tree indeterminate).
static func check_icon(state: String, disabled: bool = false, size: float = 18.0) -> Texture2D:
	var own := _design_mark("check_" + state, disabled, size, size)
	if own != null:
		return own
	return svg_texture("cb-%s-%d" % [state, int(disabled)], check_svg(state, disabled), size, size, 18, 18)


## Radio button texture, `size` logical px square.
static func radio_icon(on: bool, disabled: bool = false, size: float = 18.0) -> Texture2D:
	var own := _design_mark("radio_on" if on else "radio_off", disabled, size, size)
	if own != null:
		return own
	return svg_texture("rb-%d-%d" % [int(on), int(disabled)], radio_svg(on, disabled), size, size, 18, 18)


## Switch texture, 34 × 20 logical px (`height` scales it uniformly).
static func switch_icon(on: bool, disabled: bool = false, mirrored: bool = false, height: float = 20.0) -> Texture2D:
	var w := height * 1.7
	return svg_texture("sw-%d-%d-%d" % [int(on), int(disabled), int(mirrored)], switch_svg(on, disabled, mirrored), w, height, 34, 20)

# ================================================================ links

## A link that may be opened from text the app shows (notes from a sync, compendium manifests): web, mail and obsidian
## only – never local files, network shares, scripts or other apps' schemes.
static func is_safe_link(url: String) -> bool:
	var low := url.to_lower()
	for scheme: String in ["https://", "http://", "mailto:", "obsidian://"]:
		if low.begins_with(scheme) and url.length() > scheme.length():
			return true
	return false


## Open a link when it is safe (see is_safe_link), else say why not. -> opened
static func open_link(url: String) -> bool:
	if not is_safe_link(url):
		App.toast(I18n.t("Only web and mail links can be opened."), "warning")
		return false
	OS.shell_open(url)
	return true

# ================================================================ labels

static func label(text: String, variation: String = "") -> Label:
	var l := Label.new()
	l.text = text
	if not variation.is_empty():
		l.theme_type_variation = variation
	return l


## Headings are written in capitals when the design says so (the text itself stays as it is).
static func _heading(l: Label) -> Label:
	l.uppercase = AppDesign.upper()
	return l


static func h1(text: String) -> Label:
	return _heading(label(text, "H1"))


static func h2(text: String) -> Label:
	return label(text, "H2")


static func h3(text: String) -> Label:
	return label(text, "H3")


static func muted(text: String, wrap: bool = false) -> Label:
	var l := label(text, "Muted")
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## Label that wraps and expands horizontally.
static func paragraph(text: String, variation: String = "") -> Label:
	var l := label(text, variation)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func icon_rect(name: String, size: float = 18.0, color: Color = Color.WHITE) -> TextureRect:
	var r := TextureRect.new()
	r.texture = icon(name, size, color)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

# ================================================================ buttons

## variation: "" | "Primary" | "Danger" | "Flat" | "Chip"
static func button(text: String, icon_name: String = "", on_press: Callable = Callable(), variation: String = "", tooltip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	if not icon_name.is_empty():
		b.icon = icon(icon_name, 16)
	if not variation.is_empty():
		b.theme_type_variation = variation
	b.tooltip_text = tooltip
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if on_press.is_valid():
		b.pressed.connect(on_press)
	b.tree_entered.connect(_ellipsis.bind(b), CONNECT_ONE_SHOT)
	return b


## A button that may be narrower than its text ends in "…" instead of in the middle of a letter.
static func _ellipsis(b: Button) -> void:
	if b.clip_text and b.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


static func primary(text: String, icon_name: String = "", on_press: Callable = Callable()) -> Button:
	return button(text, icon_name, on_press, "Primary")


## Flat square icon-only button.
static func icon_button(icon_name: String, tooltip: String = "", on_press: Callable = Callable(), size: float = 18.0) -> Button:
	var b := button("", "", on_press, "Flat", tooltip)
	b.icon = icon(icon_name, size)
	return b


## Toggle button for tool palettes. If `group` is given it behaves like a radio button.
static func tool_button(icon_name: String, tooltip: String = "", group: ButtonGroup = null, on_toggle: Callable = Callable()) -> Button:
	var b := Button.new()
	b.theme_type_variation = "Tool"
	b.icon = icon(icon_name, 20)
	b.tooltip_text = tooltip
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	if group != null:
		b.button_group = group
	if on_toggle.is_valid():
		b.toggled.connect(on_toggle)
	return b


## Toggleable pill (tag / filter).
static func chip(text: String, pressed: bool = false, on_toggle: Callable = Callable()) -> Button:
	var b := Button.new()
	b.theme_type_variation = "Chip"
	b.text = text
	b.toggle_mode = true
	b.button_pressed = pressed
	b.focus_mode = Control.FOCUS_NONE
	if on_toggle.is_valid():
		b.toggled.connect(on_toggle)
	return b

# ================================================================ inputs

static func line_edit(placeholder: String = "", text: String = "", on_change: Callable = Callable()) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = text
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if on_change.is_valid():
		e.text_changed.connect(on_change)
	return e


static func search_box(placeholder: String = I18n.t("Search …"), on_change: Callable = Callable()) -> LineEdit:
	var e := line_edit(placeholder, "", on_change)
	e.right_icon = icon("search", 15, AppTheme.MUTED)
	e.clear_button_enabled = true
	return e


static func text_edit(text: String = "", placeholder: String = "", min_height: float = 80.0, on_change: Callable = Callable()) -> TextEdit:
	var e := TextEdit.new()
	e.text = text
	e.placeholder_text = placeholder
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.custom_minimum_size.y = s(min_height)
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if on_change.is_valid():
		e.text_changed.connect(func() -> void: on_change.call(e.text))
	return e


static func spin(min_v: float, max_v: float, step: float, value: float, on_change: Callable = Callable(), suffix: String = "") -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = min_v
	sp.max_value = max_v
	sp.step = step
	sp.value = value
	sp.suffix = suffix
	sp.custom_minimum_size.x = s(90)
	sp.select_all_on_focus = true
	if on_change.is_valid():
		sp.value_changed.connect(on_change)
	return sp


static func slider(min_v: float, max_v: float, step: float, value: float, on_change: Callable = Callable()) -> HSlider:
	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step
	sl.value = value
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size.x = s(100)
	sl.focus_mode = Control.FOCUS_NONE
	if on_change.is_valid():
		sl.value_changed.connect(on_change)
	return sl


## Check box (icons come from the theme: AppTheme._checks, wave 12).
static func check(text: String, value: bool = false, on_toggle: Callable = Callable()) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = value
	c.focus_mode = Control.FOCUS_NONE
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if on_toggle.is_valid():
		c.toggled.connect(on_toggle)
	return c


## Switch (icons come from the theme: AppTheme._checks, wave 12).
static func toggle(text: String, value: bool = false, on_toggle: Callable = Callable()) -> CheckButton:
	var c := CheckButton.new()
	c.text = text
	c.button_pressed = value
	c.focus_mode = Control.FOCUS_NONE
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if on_toggle.is_valid():
		c.toggled.connect(on_toggle)
	return c


## items: Array of String, or Array of [label, value] pairs. on_select receives the VALUE
## (label string, or the pair's value). `selected` is the value to preselect.
## To change the entries later use UI.option_set_items() (never replace the "values" meta by hand).
static func option(items: Array, selected: Variant = null, on_select: Callable = Callable()) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.tree_entered.connect(_ellipsis.bind(o), CONNECT_ONE_SHOT)
	_option_fill(o, items)
	var idx := (o.get_meta("values") as Array).find(selected)
	if idx >= 0:
		o.select(idx)
	if on_select.is_valid():
		# foundation (wave 8): read the CURRENT values at selection time, so refilling the button
		# (option_set_items, or an older caller that replaced the meta) never breaks the handler.
		o.item_selected.connect(func(i: int) -> void:
			var vals: Array = o.get_meta("values", [])
			if i >= 0 and i < vals.size():
				on_select.call(vals[i]))
	return o


## Replace the entries of an OptionButton made by UI.option() (same item format: Strings or
## [label, value] pairs). Selects `selected` if given and present, otherwise keeps the previous VALUE
## when it is still there, otherwise the first entry (-1 when empty). Emits no item_selected.
## Returns the selected value afterwards (null when nothing is selected).
static func option_set_items(o: OptionButton, items: Array, selected: Variant = null) -> Variant:
	var previous: Variant = option_value(o)
	o.clear()
	_option_fill(o, items)
	var values: Array = o.get_meta("values")
	var idx := values.find(selected) if selected != null else -1
	if idx < 0:
		idx = values.find(previous) if previous != null else -1
	if idx < 0 and not values.is_empty():
		idx = 0
	o.select(idx)
	return option_value(o)


static func _option_fill(o: OptionButton, items: Array) -> void:
	# keep the SAME array object across refills (callers may hold a reference to the meta)
	var values: Array = o.get_meta("values", [])
	if not o.has_meta("values"):
		o.set_meta("values", values)
	values.clear()
	for it in items:
		if it is Array:
			o.add_item(str(it[0]))
			values.append(it[1] if (it as Array).size() > 1 else it[0])
		else:
			o.add_item(str(it))
			values.append(it)


## Current VALUE of an OptionButton created by UI.option().
static func option_value(o: OptionButton) -> Variant:
	var values: Array = o.get_meta("values", [])
	return values[o.selected] if o.selected >= 0 and o.selected < values.size() else null


## Select the entry holding `value` (no signal). Unknown values leave the selection unchanged.
static func option_select(o: OptionButton, value: Variant) -> void:
	var idx: int = (o.get_meta("values", []) as Array).find(value)
	if idx >= 0:
		o.select(idx)


## Color picker button. Value/handler use "#rrggbb(aa)" strings.
static func color_button(value: String = "#ffffff", on_change: Callable = Callable(), alpha: bool = false) -> ColorPickerButton:
	var c := ColorPickerButton.new()
	c.color = Store.color(value)
	c.edit_alpha = alpha
	c.custom_minimum_size = sv(44, 28)
	c.focus_mode = Control.FOCUS_NONE
	if on_change.is_valid():
		c.color_changed.connect(func(col: Color) -> void: on_change.call(Store.color_str(col)))
	return c

# ================================================================ keyboard shortcuts

## The platform command modifier is held: Cmd on macOS, Ctrl elsewhere (either is accepted everywhere).
static func cmd_pressed(e: InputEventWithModifiers) -> bool:
	return e != null and (e.meta_pressed or e.ctrl_pressed) and not altgr(e as InputEventKey)


## Off the Mac two fingers on a touchpad arrive as the wheel, and spreading them as Ctrl + wheel. With this setting the wheel
## moves a map like they do on a Mac, and zooms only with Ctrl.
const WHEEL_PANS := "wheel_pans"


## The way a turn of the wheel moves a map, in pixels. ZERO = it zooms.
static func wheel_pan(mb: InputEventMouseButton) -> Vector2:
	if Platform.mac_keys() or mb.ctrl_pressed or not bool(App.get_setting(WHEEL_PANS, false)):
		return Vector2.ZERO
	var way := s(56) * wheel_factor(mb)
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP: return Vector2(0, way)
		MOUSE_BUTTON_WHEEL_DOWN: return Vector2(0, -way)
		MOUSE_BUTTON_WHEEL_LEFT: return Vector2(way, 0)
		MOUSE_BUTTON_WHEEL_RIGHT: return Vector2(-way, 0)
	return Vector2.ZERO


## How much of a click of the wheel this is: 1 with a mouse, a small part of it with a touchpad on Windows.
static func wheel_factor(mb: InputEventMouseButton) -> float:
	return 1.0 if mb.factor <= 0.0 or Platform.mac_keys() else clampf(mb.factor, 0.02, 3.0)


static var _wheel_sum := 0.0

## Whole clicks of the wheel, up = 1, down = -1, for what goes in steps (turning a figure). The parts a touchpad sends are
## added up; 0 = no whole one yet.
static func wheel_steps(mb: InputEventMouseButton) -> int:
	var way := 1.0 if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT] else -1.0
	if _wheel_sum * way < 0.0:
		_wheel_sum = 0.0
	_wheel_sum += way * wheel_factor(mb)
	var whole := int(_wheel_sum + 0.001 * way)
	_wheel_sum -= whole
	return whole


## A character typed with AltGr ("@", "[", "€"). Windows reports AltGr as Ctrl+Alt.
static func altgr(e: InputEventKey) -> bool:
	return e != null and e.ctrl_pressed and e.alt_pressed and not e.meta_pressed and e.unicode >= 32 and not Platform.mac_keys()


## Redo: ⇧⌘Z, off the Mac also Ctrl+Y.
static func is_redo_key(event: InputEvent, allow_echo: bool = true) -> bool:
	return is_cmd_key(event, KEY_Z, true, false, allow_echo) or not Platform.mac_keys() and is_cmd_key(event, KEY_Y, false, false, allow_echo)


## True for a key press of Cmd+<keycode> with EXACTLY the given extra modifiers, so shortcuts that only
## differ by a modifier never trigger each other: `UI.is_cmd_key(e, KEY_D)` is plain ⌘D and is false for
## ⌘⇧D (dice tray) or ⌥⌘D. Key repeats (echo) count unless `allow_echo` is false — handlers usually
## still CONSUME the echo but act only once (`if not e.echo: …; return true`).
static func is_cmd_key(event: InputEvent, keycode: Key, shift: bool = false, alt: bool = false, allow_echo: bool = true) -> bool:
	var e := event as InputEventKey
	if e == null or not e.pressed or (e.echo and not allow_echo):
		return false
	if not cmd_pressed(e) or e.shift_pressed != shift or e.alt_pressed != alt:
		return false
	return e.keycode == keycode


## The "Duplicate" shortcut: plain ⌘D (Ctrl+D) — never ⌘⇧D (global dice tray) or ⌥⌘D. Use it in every
## duplicate handler instead of testing KEY_D + meta/ctrl by hand (those ignored Shift).
static func is_duplicate_key(event: InputEvent, allow_echo: bool = true) -> bool:
	return is_cmd_key(event, KEY_D, false, false, allow_echo)

# ================================================================ layout

static func hbox(children: Array = [], sep: float = 8.0) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", s(sep if sep < 12.0 else maxf(8.0, AppDesign.room(sep))))
	for c in children:
		if c != null:
			h.add_child(c)
	return h


static func vbox(children: Array = [], sep: float = 8.0) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(sep if sep < 10.0 else maxf(8.0, AppDesign.room(sep))))
	for c in children:
		if c != null:
			v.add_child(c)
	return v


static func flow(children: Array = [], sep: float = 6.0) -> HFlowContainer:
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", s(sep))
	f.add_theme_constant_override("v_separation", s(sep))
	for c in children:
		if c != null:
			f.add_child(c)
	return f


static func grid(columns: int, children: Array = []) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	for c in children:
		if c != null:
			g.add_child(c)
	return g


## Wrap a control in margins (logical px).
static func margin(child: Control, all: float = 12.0, h: float = -1.0, v: float = -1.0) -> MarginContainer:
	var m := MarginContainer.new()
	var mh := AppDesign.room(all if h < 0.0 else h)
	var mv := AppDesign.room(all if v < 0.0 else v)
	m.add_theme_constant_override("margin_left", s(mh))
	m.add_theme_constant_override("margin_right", s(mh))
	m.add_theme_constant_override("margin_top", s(mv))
	m.add_theme_constant_override("margin_bottom", s(mv))
	if child != null:
		m.add_child(child)
	return m


## PanelContainer with a theme variation: Card | Sidebar | Toolbar | Inset | Toast | Overlay | "" (plain surface)
static func panel(child: Control = null, variation: String = "Card") -> PanelContainer:
	var p := PanelContainer.new()
	if not variation.is_empty():
		p.theme_type_variation = variation
	if child != null:
		p.add_child(child)
	return p


## Card with a title row (icon, title, optional action controls on the right) above `body`; on a title plate when the
## design has one.
static func card(title: String, body: Control, actions: Array = [], icon_name: String = "") -> PanelContainer:
	if AppDesign.rich() and AppDesign.has("card") and AppDesign.has("plate"):
		var dc := DesignCard.create(title, body, actions, icon_name)
		dc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		return dc
	var head := hbox([], 8)
	if not icon_name.is_empty():
		head.add_child(icon_rect(icon_name, 16, AppTheme.ACCENT))
	head.add_child(h3(title))
	head.add_child(spacer())
	for a in actions:
		if a != null:
			(a as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
			head.add_child(a)
	var p := panel(vbox([head, body], 10), "Card")
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


## Vertical ScrollContainer around child (child expands horizontally).
static func scroll(child: Control = null, horizontal: bool = false) -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if horizontal else ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if child != null:
		child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(child)
	return SoftEdge.on(sc)


## Expanding empty control for pushing siblings apart in a box.
static func spacer(min_px: float = 0.0) -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.custom_minimum_size = sv(min_px, min_px)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func sep(vertical: bool = false) -> Separator:
	if vertical:
		return VSeparator.new()
	var line := HSeparator.new()
	if AppDesign.rich() and AppDesign.has("sep_gem"):
		# the design's gem in the middle of the line (only where there is room for it)
		var gem := AppDesign.ornament("sep_gem")
		line.add_child(gem)
		line.resized.connect(func() -> void:
			gem.visible = line.size.x > gem.size.x * 5.0 and line.get_theme_constant("rich", "Design") == 1
			gem.position = ((line.size - gem.size) * 0.5).round())
	return line


static func expand(c: Control, horizontal: bool = true, vertical: bool = true) -> Control:
	if horizontal:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if vertical:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


static func full_rect(c: Control) -> Control:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return c


static func min_size(c: Control, w: float, h: float = 0.0) -> Control:
	c.custom_minimum_size = sv(w, h)
	return c


static func hsplit(left: Control, right: Control, offset: float = 280.0) -> HSplitContainer:
	var sp := HSplitContainer.new()
	sp.add_child(left)
	sp.add_child(right)
	sp.split_offset = s(offset)
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return sp


## "Label   [control]" row for property forms. Label column has a fixed logical width.
static func form_row(text: String, control: Control, label_width: float = 120.0) -> HBoxContainer:
	var l := label(text, "Muted")
	l.custom_minimum_size.x = s(label_width)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return hbox([l, control])


## Section with a small header label above content.
static func section(title: String, content: Control) -> VBoxContainer:
	return vbox([AppDesign.trail(label(title.to_upper(), "Small")), content], 6)


## Standard page header: title (+ optional subtitle) on the left, action controls on the right (AppHeader: buttons
## move into "⋯" only when there is no room).
static func header(title: String, actions: Array = [], subtitle: String = "") -> AppHeader:
	return AppHeader.make(header_titles(title, muted(subtitle) if not subtitle.is_empty() else null), actions)


## A header with own titles (breadcrumbs, badges …).
static func header_with(titles: Control, actions: Array) -> AppHeader:
	return AppHeader.make(titles, actions)


## Title + optional subtitle label of a header. The subtitle gives way first at the minimum window (ellipsis, full text
## as tooltip) instead of pushing the actions out of the view.
static func header_titles(title: String, sub: Label = null) -> VBoxContainer:
	var titles := vbox([h1(title)], 2)
	if sub != null:
		sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		sub.mouse_filter = Control.MOUSE_FILTER_PASS
		sub.draw.connect(func() -> void: _overrun_tooltip(sub))
		titles.add_child(sub)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return titles


## Tooltip = full text while a single-line label is cut off by its ellipsis (kept current when the text changes,
## e.g. the library's entry count; runs on redraw only).
static func _overrun_tooltip(l: Label) -> void:
	var f := l.get_theme_font("font")
	var full := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x if f != null else 0.0
	var want := l.text if full > l.size.x + 0.5 else ""
	if l.tooltip_text != want:
		l.tooltip_text = want


## Centered placeholder for empty lists / unselected detail panes.
static func empty_state(icon_name: String, title: String, text: String = "", action_text: String = "", action: Callable = Callable()) -> Control:
	var v := vbox([], 10)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	var art := ArtPacks.find("app", "empty")
	if art.is_empty():
		v.add_child(icon_rect(icon_name, 44, AppTheme.FAINT))
	else:
		v.add_child(_style_picture(art, 150.0))
	var t := h2(title)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	if not text.is_empty():
		var m := label(text, "Muted")
		m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		m.custom_minimum_size.x = s(360)
		v.add_child(m)
	if not action_text.is_empty():
		var b := primary(action_text, "plus", action)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(b)
	var c := CenterContainer.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.add_child(v)
	return c


static func _style_picture(id: String, px: float) -> TextureRect:
	var r := TextureRect.new()
	r.custom_minimum_size = sv(px, px)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ref: WeakRef = weakref(r)
	Library.request_thumbnail(id, func(tex: Variant) -> void:
		var at := ref.get_ref() as TextureRect
		if at != null and tex is Texture2D:
			at.texture = tex, 512)
	return r


## Free all children of a node immediately removing them from layout.
static func clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


# ================================================================ animated folding

## Wrap `content` so it can be folded with a smooth animation: c.expanded = false / true.
## vertical=false folds the width (side panes).
static func collapsible(content: Control, expanded: bool = true, vertical: bool = true) -> Collapsible:
	var c := Collapsible.new()
	c.vertical = vertical
	c.add_child(content)
	c.set_expanded(expanded, false)
	return c


## Foldable section: clickable header (chevron + title) above animated content.
## Returns a VBoxContainer; meta "collapsible" holds the Collapsible, meta "header" the Button.
static func fold(title: String, content: Control, expanded: bool = true, on_toggle: Callable = Callable()) -> VBoxContainer:
	var c := collapsible(content, expanded)
	var head := Button.new()
	head.theme_type_variation = "Flat"
	head.text = title
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.focus_mode = Control.FOCUS_NONE
	head.icon = icon("chevron-down" if expanded else "chevron-right", 16, AppTheme.MUTED)
	head.pressed.connect(func() -> void:
		c.expanded = not c.is_expanded()
		head.icon = icon("chevron-down" if c.is_expanded() else "chevron-right", 16, AppTheme.MUTED)
		if on_toggle.is_valid():
			on_toggle.call(c.is_expanded()))
	var v := vbox([head, c], 2)
	v.set_meta("collapsible", c)
	v.set_meta("header", head)
	return v


## Smoothly show/hide any control inside a box layout by tweening its minimum size + alpha.
## For panes whose size comes from custom_minimum_size (docks, rails). axis: "x" or "y".
static func slide(control: Control, show: bool, extent_px: float, axis: String = "x", duration: float = 0.18) -> void:
	var prop := "custom_minimum_size:" + axis
	var target := float(s(extent_px)) if show else 0.0
	if not control.is_inside_tree() or DisplayServer.get_name() == "headless":
		control.set_indexed(prop, target)
		control.visible = show
		return
	if control.has_meta("_slide_tween"):
		var old: Variant = control.get_meta("_slide_tween")
		if old is Tween and (old as Tween).is_valid():
			(old as Tween).kill()
	if show:
		control.visible = true
	control.clip_contents = true
	var tw := control.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).set_parallel(true)
	tw.tween_property(control, prop, target, duration)
	tw.tween_property(control, "modulate:a", 1.0 if show else 0.0, duration)
	if not show:
		tw.chain().tween_callback(func() -> void: control.visible = false)
	control.set_meta("_slide_tween", tw)

# ================================================================ dialogs

## Yes/No confirmation. on_ok is called on confirm.
static func confirm(owner: Node, title: String, text: String, on_ok: Callable, ok_text: String = I18n.t("OK"), cancel_text: String = I18n.t("Cancel")) -> void:
	var d := ConfirmationDialog.new()
	d.title = title
	d.dialog_text = text
	d.ok_button_text = ok_text
	d.cancel_button_text = cancel_text
	d.dialog_autowrap = true
	d.min_size = Vector2i(s(380), 0)
	d.confirmed.connect(on_ok)
	_run_dialog(owner, d)


static func alert(owner: Node, title: String, text: String) -> void:
	var d := AcceptDialog.new()
	d.title = title
	d.dialog_text = text
	d.dialog_autowrap = true
	d.min_size = Vector2i(s(380), 0)
	_run_dialog(owner, d)


## Single-line text prompt. on_ok.call(text) on confirm (non-empty).
static func prompt(owner: Node, title: String, label_text: String, default_text: String, on_ok: Callable) -> void:
	var d := ConfirmationDialog.new()
	d.title = title
	d.cancel_button_text = I18n.t("Cancel")
	d.min_size = Vector2i(s(400), 0)
	var e := line_edit("", default_text)
	d.add_child(vbox([label(label_text, "Muted"), e]))
	d.register_text_enter(e)
	d.confirmed.connect(func() -> void:
		if not e.text.strip_edges().is_empty():
			on_ok.call(e.text.strip_edges()))
	_run_dialog(owner, d)
	e.grab_focus.call_deferred()
	e.select_all.call_deferred()


## Generic dialog around custom content. Returns the dialog (already shown). on_ok may be invalid
## (then only a close button is shown). The dialog frees itself when closed.
static func dialog(owner: Node, title: String, content: Control, on_ok: Callable = Callable(), ok_text: String = I18n.t("OK"), min_w: float = 480.0, min_h: float = 0.0) -> AcceptDialog:
	var d: AcceptDialog
	if on_ok.is_valid():
		var cd := ConfirmationDialog.new()
		cd.cancel_button_text = I18n.t("Cancel")
		cd.confirmed.connect(on_ok)
		d = cd
	else:
		d = AcceptDialog.new()
	d.title = title
	d.ok_button_text = ok_text
	d.min_size = Vector2i(s(min_w), s(min_h))
	d.add_child(content)
	_run_dialog(owner, d)
	return d


static func _host(owner: Node) -> Node:
	# Parent to the owner's own window so dialogs opened from inside dialogs work
	# (a window can have only one exclusive child).
	if owner != null and owner.is_inside_tree():
		return owner.get_window()
	return (Engine.get_main_loop() as SceneTree).root


## The dialogs that are open over the main window or a window beside it.
static func open_dialogs() -> Array[AcceptDialog]:
	var out: Array[AcceptDialog] = []
	for w in (Engine.get_main_loop() as SceneTree).root.get_children():
		for n: Node in [w] + (w.get_children() if w is Window else []):
			if n is AcceptDialog and (n as AcceptDialog).visible and not n.is_queued_for_deletion():
				out.append(n)
	return out


static func _run_dialog(owner: Node, d: AcceptDialog) -> void:
	_host(owner).add_child(d)
	d.close_requested.connect(d.queue_free)
	d.confirmed.connect(d.queue_free)
	d.canceled.connect(d.queue_free)
	d.popup_centered()
	fit_after_layout(d)


## A label that wraps has no width before its first layout and then reports a very tall minimum, so a dialog holding
## one opens far taller than its content needs (the rule dialog of smart folders: 1318 instead of 600 px). One frame
## later the real minimum is known: the window shrinks back to it, never below its min_size, and is centred again.
## A window resized in between (by code or by the user) keeps its size.
static func fit_after_layout(w: Window) -> void:
	var opened := w.size
	var ref: WeakRef = weakref(w)
	(Engine.get_main_loop() as SceneTree).process_frame.connect(func() -> void:
		var win := ref.get_ref() as Window
		if win == null or not win.visible or win.size != opened:
			return
		var need := win.get_contents_minimum_size()
		var want := Vector2i(mini(opened.x, maxi(win.min_size.x, ceili(need.x))), mini(opened.y, maxi(win.min_size.y, ceili(need.y))))
		if want != opened:
			win.size = want
			win.move_to_center(), CONNECT_ONE_SHOT)


## Native file dialog. mode: "open" | "open_many" | "dir" | "save".
## filters e.g. ["*.png,*.jpg,*.webp;Images", "*.ogg,*.mp3,*.wav;Audio"].
## cb receives: String (open/dir/save) or PackedStringArray (open_many).
static func pick_file(owner: Node, cb: Callable, mode: String = "open", filters: Array = [], title: String = "", default_name: String = "") -> void:
	var d := FileDialog.new()
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.use_native_dialog = true
	match mode:
		"open_many":
			d.file_mode = FileDialog.FILE_MODE_OPEN_FILES
			d.files_selected.connect(func(paths: PackedStringArray) -> void: cb.call(paths))
		"dir":
			d.file_mode = FileDialog.FILE_MODE_OPEN_DIR
			d.dir_selected.connect(func(p: String) -> void: cb.call(p))
		"save":
			d.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			d.file_selected.connect(func(p: String) -> void: cb.call(p))
		_:
			d.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			d.file_selected.connect(func(p: String) -> void: cb.call(p))
	if not title.is_empty():
		d.title = title
	if not filters.is_empty():
		d.filters = PackedStringArray(filters)
	if not default_name.is_empty():
		d.current_file = default_name
	var last: String = str(App.get_setting("last_dir", ""))
	if not last.is_empty() and DirAccess.dir_exists_absolute(last):
		d.current_dir = last
	_host(owner).add_child(d)
	var remember := func(p: Variant) -> void:
		var one: String = p[0] if p is PackedStringArray and not (p as PackedStringArray).is_empty() else str(p)
		App.set_setting("last_dir", one if mode == "dir" else one.get_base_dir())
	d.file_selected.connect(remember)
	d.files_selected.connect(remember)
	d.dir_selected.connect(remember)
	d.file_selected.connect(func(_p: String) -> void: d.queue_free())
	d.files_selected.connect(func(_p: PackedStringArray) -> void: d.queue_free())
	d.dir_selected.connect(func(_p: String) -> void: d.queue_free())
	d.canceled.connect(d.queue_free)
	d.popup_centered(Vector2i(s(800), s(560)))


## Popup context menu at the mouse position. items: Array of [label, icon_name, Callable], null (separator) or a String
## (heading); an Array of items in place of the Callable is a submenu.
## checkbox-fix (wave 12, N9): an optional 4th element makes a TOGGLE row that shows the theme's full box —
## `true` / `false` (checked state) or a Dictionary {checked: bool, radio: bool (circle instead of box),
## disabled: bool}. Never fake a toggle with "check" / "square" icons.
static func context_menu(owner: Node, items: Array) -> PopupMenu:
	var m := context_menu_build(items)
	KeyMap.fit_menu(owner, m)
	m.popup_hide.connect(m.queue_free)
	_host(owner).add_child(m)
	m.position = Vector2i(DisplayServer.mouse_get_position())
	m.popup()
	return m


## The PopupMenu of `context_menu` without showing it (tests, drivers). Same item forms.
static func context_menu_build(items: Array) -> PopupMenu:
	var m := PopupMenu.new()
	var callbacks: Array = []
	for it in items:
		if it == null:
			m.add_separator()
			callbacks.append(Callable())
			continue
		if it is String:
			m.add_separator(it)
			callbacks.append(Callable())
			continue
		var a: Array = it
		var icon_name: String = str(a[1]) if a.size() > 1 else ""
		if a.size() > 2 and a[2] is Array:
			m.add_submenu_node_item(str(a[0]), context_menu_build(a[2]))
			if not icon_name.is_empty():
				m.set_item_icon(m.item_count - 1, icon(icon_name, 16))
			callbacks.append(Callable())
			continue
		if icon_name.is_empty():
			m.add_item(str(a[0]))
		else:
			m.add_icon_item(icon(icon_name, 16), str(a[0]))
		callbacks.append(a[2] if a.size() > 2 else Callable())
		if a.size() > 3 and (a[3] is bool or a[3] is Dictionary):
			var st: Dictionary = a[3] if a[3] is Dictionary else {"checked": a[3]}
			var idx := m.item_count - 1
			if bool(st.get("radio", false)):
				m.set_item_as_radio_checkable(idx, true)
			else:
				m.set_item_as_checkable(idx, true)
			m.set_item_checked(idx, bool(st.get("checked", false)))
			if bool(st.get("disabled", false)):
				m.set_item_disabled(idx, true)
	m.index_pressed.connect(func(i: int) -> void:
		var cb: Callable = callbacks[i]
		if cb.is_valid():
			cb.call())
	return m
