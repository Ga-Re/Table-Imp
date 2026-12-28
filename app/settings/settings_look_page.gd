class_name SettingsLookPage
extends SettingsPage
## Appearance: the designs as a list, beside it a large preview. Pointing at a name shows that design, a click picks it.
## Below the preview: accent colour, ornament, icons and the size of the interface. Light or dark is chosen in the head of
## the page (mode_box). Everything but the size is only picked here: “Apply” in the bar at the foot puts all of it to use
## (LookChoice.choose_all, the app is built anew once).

## The page was built (again): `details` is new.
signal built

const InterfaceScale := preload("res://app/views/interface_scale.gd")
## The groups of the list; designs that are not named here stand below “More”.
const GROUPS := [["Plain##look", ["standard", "minimal", "contrast"]], ["Peoples##look", ["dwarf", "elf", "gnome"]], ["Magic##look", ["arcane", "celestial", "infernal"]],
	["Places##look", ["crypt", "grove", "nautical", "parchment"]], ["Future##look", ["scifi", "cyberpunk"]]]
const MODES := [["Light##mode", AppLooks.LIGHT, "sun"], ["Dark##mode", AppLooks.DARK, "moon"], ["System##mode", AppLooks.SYSTEM, "monitor"]]
const LIST_W := 200.0

## Stands below the page while something is picked that is not in use yet.
var bar: PanelContainer
## Light / dark / as the system: stands in the head of the page.
var mode_box: HBoxContainer
## The part at the right that scrolls (colour, ornament, icons, size).
var details: ScrollContainer
var _rows: Dictionary = {}               # look id -> Button
var _picked_look := ""
var _pointed := ""                       # design under the pointer ("" = none): the preview shows it
var _pend_mode := ""                     # as the setting AppLooks.MODE_SETTING ("" = as the design was made)
var _pend_accent := ""                   # accent of the picked design ("" = its own colours)
var _pend_orn := "full"
var _pend_icons := ""
var _want_preview := ""                  # key of the preview asked for last
var _pic: TextureRect
var _name: Label
var _ornament: OptionButton
var _colour: VBoxContainer
var _icons: OptionButton
var _bar_name: Label
var _apply_btn: Button
var _undo_btn: Button


func _init() -> void:
	super()
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mode_box = UI.hbox([], 2)
	mode_box.name = "Mode"
	bar = PanelContainer.new()
	bar.name = "PendingBar"
	bar.visible = false


func build() -> void:
	_build_bar()
	_build_modes()
	_rows.clear()
	var sides := UI.hbox([_design_list(), _right_side()], 22)
	sides.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(sides)
	_pend_mode = AppLooks.mode_setting()
	_pick(AppLooks.current)
	built.emit()


## The names of all designs, in groups.
func _design_list() -> Control:
	var names := {}
	for c: Array in AppLooks.choices():
		names[str(c[1])] = str(c[0])
	var list := UI.vbox([], 1)
	list.name = "Designs"
	var rest: Array = names.keys()
	for g: Array in GROUPS:
		var here: Array = (g[1] as Array).filter(func(id: String) -> bool: return names.has(id))
		rest = rest.filter(func(id: String) -> bool: return not here.has(id))
		_add_group(list, I18n.t(str(g[0])), here, names)
	_add_group(list, I18n.t("More##look"), rest, names)
	list.mouse_exited.connect(_point.bind(""))
	var scroll := UI.scroll(UI.margin(list, 0, 6, 8))
	scroll.name = "DesignList"
	scroll.follow_focus = true
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", SettingsKit.box(AppTheme.SURFACE2, 10, Color(AppTheme.BORDER, 0.7), 1, 1, 1))
	card.add_child(scroll)
	card.custom_minimum_size.x = UI.s(LIST_W)
	return card


func _add_group(list: Control, title: String, ids: Array, names: Dictionary) -> void:
	if ids.is_empty():
		return
	var l := UI.label(title, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var pad := UI.margin(l, 0, 8, 0)
	pad.add_theme_constant_override("margin_top", UI.s(10 if list.get_child_count() > 0 else 0))
	pad.add_theme_constant_override("margin_bottom", UI.s(2))
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(pad)
	for id: String in ids:
		var b := Button.new()
		b.name = "Look_" + id.validate_node_name()
		b.theme_type_variation = "Nav"
		b.text = str(names[id])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for st: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(st, Color.WHITE)          # the sample keeps its own colours
		b.set_meta("find", {"title": str(names[id]), "text": tr("Design of the app")})
		b.set_meta("control", b)
		if id == AppLooks.current:
			b.tooltip_text = I18n.t("in use##look")
			var tick := UI.icon_rect("check", 15, AppTheme.ACCENT)
			tick.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
			tick.position.x -= UI.s(8)
			tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(tick)
		b.pressed.connect(_pick.bind(id))
		b.mouse_entered.connect(_point.bind(id))
		b.focus_entered.connect(_point.bind(id))
		b.focus_exited.connect(_point.bind(""))
		_rows[id] = b
		list.add_child(b)


## Four colours of a design as a small strip.
static func swatch(look: String, setting: String) -> Texture2D:
	var c := AppLooks.colours_of(look, setting)
	var svg := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"16\" viewBox=\"0 0 40 16\"><defs><clipPath id=\"r\"><rect width=\"40\" height=\"16\" rx=\"4\"/></clipPath></defs><g clip-path=\"url(#r)\">"
	var i := 0
	for k: String in ["bg", "surface3", "text", "accent"]:
		svg += "<rect x=\"%d\" width=\"10\" height=\"16\" fill=\"%s\"/>" % [i * 10, str(c[k])]
		i += 1
	svg += "</g><rect x=\"0.5\" y=\"0.5\" width=\"39\" height=\"15\" rx=\"3.5\" fill=\"none\" stroke=\"#%s\" stroke-opacity=\"0.7\"/></svg>" % AppTheme.BORDER.to_html(false)
	var img := Image.new()
	return ImageTexture.create_from_image(img) if img.load_svg_from_string(svg, UI.scale) == OK else null


func _right_side() -> Control:
	_pic = TextureRect.new()
	_pic.name = "Preview"
	_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var frame := AspectRatioContainer.new()
	frame.name = "PreviewFrame"
	frame.ratio = float(DesignPreview.W) / DesignPreview.H
	frame.alignment_horizontal = AspectRatioContainer.ALIGNMENT_BEGIN
	frame.alignment_vertical = AspectRatioContainer.ALIGNMENT_BEGIN
	frame.add_child(_pic)
	_name = UI.label("", "Bold")
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_colour = UI.vbox([])
	_ornament = UI.option(AppDesign.LEVELS.map(func(l: Array) -> Array: return [tr(str(l[0])), l[1]]), str(App.get_setting("ornament", "full")), func(v: Variant) -> void:
		_pend_orn = str(v)
		_show_pending())
	_ornament.name = "Ornament"
	_icons = UI.option([], null, func(v: Variant) -> void:
		_pend_icons = str(v)
		_show_pending())
	_icons.name = "Icons"
	_icons.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var size_box := InterfaceScale.new()
	size_box.scale_requested.connect(func(factor: float) -> void: App.set_setting("ui_scale", factor))
	var page := UI.vbox([SettingsKit.section("", [
		SettingsKit.wide(tr("Accent colour"), "", _colour, tr("The accent colour belongs to the design.")),
		SettingsKit.row(tr("Ornament"), "", _ornament, tr("How much of the frames is drawn.") + " " + tr("It also counts for handouts and waiting screens of the player display.") + " "
			+ tr("The map editor and Play never use more than “Subtle”, so that the map keeps its room") + "."),
		SettingsKit.row(tr("Icons"), "", _icons, tr("An icon set changes the icons of the whole app.")),
		SettingsKit.wide(tr("Interface size"), tr("Changes when you let go of the slider."), size_box),
	])], 14)
	for o: OptionButton in [_ornament, _icons]:              # beside the list there is less room than on the other pages
		o.custom_minimum_size.x = UI.s(150)
		o.size_flags_horizontal = Control.SIZE_SHRINK_END | Control.SIZE_EXPAND
	for t: Array in AppLooks.troubles():
		page.add_child(SettingsKit.colored("%s: %s" % [t[0], t[1]], AppTheme.WARNING))
	page.add_child(UI.flow([UI.button(tr("More designs …"), "download", func() -> void: PackDialog.open(self, "look", refresh), "", tr("Designs from the Table Imp repository: install, update, remove")),
		UI.button(tr("More icon sets …"), "download", func() -> void: PackDialog.open(self, "icons", refresh))], 8))
	details = UI.scroll(UI.margin(page, 0, 0, 0))
	details.name = "Details"
	details.follow_focus = true
	var out := UI.vbox([frame, _name, details], 8)
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the preview is as wide as the page, but leaves half of a low window to the settings below it
	out.resized.connect(func() -> void: frame.custom_minimum_size.y = roundf(minf(out.size.x / frame.ratio, out.size.y * 0.5)))
	return out


func _build_modes() -> void:
	UI.clear(mode_box)
	var group := ButtonGroup.new()
	for m: Array in MODES:
		if str(m[1]) == AppLooks.SYSTEM and not DisplayServer.is_dark_mode_supported() and not App.is_headless():
			continue
		var b := UI.chip(I18n.t(str(m[0])))
		b.name = "Mode_" + str(m[1])
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.icon = UI.icon(str(m[2]), 14)
		b.button_group = group
		b.set_meta("mode", str(m[1]))
		b.pressed.connect(func() -> void:
			_pend_mode = str(m[1])
			_show_versions()
			_show_pending())
		mode_box.add_child(b)


func _build_bar() -> void:
	UI.clear(bar)
	bar.add_theme_stylebox_override("panel", SettingsKit.box(AppTheme.SURFACE3, 0, Color.TRANSPARENT, 0, 28, 12))
	_bar_name = UI.label("", "Bold")
	_bar_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_bar_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var texts := UI.vbox([_bar_name, UI.muted(tr("Preview only, not in use yet."), true)], 2)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_undo_btn = UI.button(tr("Discard##look"), "undo-2", func() -> void:
		_pend_mode = AppLooks.mode_setting()
		_pick(AppLooks.current), "", tr("Back to what is in use"))
	_apply_btn = UI.primary(tr("Apply##look"), "check", _apply_look)
	for b: Button in [_undo_btn, _apply_btn]:
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(UI.hbox([texts, _undo_btn, _apply_btn], 12))


## Design or icon packages were installed or removed, or the colours changed: the page is built again.
func refresh() -> void:
	if is_inside_tree():
		rebuild()
		load_previews()


## Pick a design (without switching to it). Colour, ornament and icons start as they are saved, light or dark stays.
func _pick(look: String) -> void:
	_picked_look = look
	_pend_accent = _saved_accent(look)
	_pend_orn = str(App.get_setting("ornament", "full"))
	_pend_icons = IconPacks.chosen()
	for id: String in _rows:
		(_rows[id] as Button).set_pressed_no_signal(id == look)
	UI.option_select(_ornament, _pend_orn)
	_bar_name.text = _name_of(look)
	UI.clear(_colour)
	_colour.add_child(_accent_row() if LookChoice.tintable(look) else UI.muted(tr("This design has its own fixed colours.")))
	var own := I18n.t("As the design (its own icons)") if LookChoice.has_icons(look) else I18n.t("As the design")
	var items: Array = [[own, ""], [tr("Built-in icons"), IconPacks.PLAIN]]
	for p: Dictionary in IconPacks.installed():
		items.append([str(p["name"]), str(p["id"])])
	UI.option_set_items(_icons, items, _pend_icons)
	_show_versions()
	_show_pending()


func _name_of(look: String) -> String:
	return (_rows[look] as Button).text if _rows.has(look) else look


## The pointer (or the keyboard) is on a design: the preview shows it until it leaves.
func _point(look: String) -> void:
	if _pointed != look:
		_pointed = look
		_show_preview()


## The accent colour saved for a design ("" = the design's own colours).
func _saved_accent(look: String) -> String:
	var all: Variant = App.settings.get("accents", {})
	var v := str((all as Dictionary).get(look, "")) if all is Dictionary else ""
	return v if Color.html_is_valid(v) and LookChoice.tintable(look) else ""


## Is something picked that is not in use yet?
func has_pending() -> bool:
	return _picked_look != AppLooks.current or _pend_mode != AppLooks.mode_setting() or _pend_accent != _saved_accent(_picked_look) \
		or _pend_orn != str(App.get_setting("ornament", "full")) or _pend_icons != IconPacks.chosen()


## Light or dark: the buttons, and the samples in the list in that version. Nothing chosen yet = as the design was made.
func _show_versions() -> void:
	var now := _pend_mode if not _pend_mode.is_empty() else AppLooks.kind_of(AppLooks.colours_of(_picked_look, ""))
	for b: Button in mode_box.get_children():
		b.set_pressed_no_signal(str(b.get_meta("mode")) == now)
	for id: String in _rows:
		(_rows[id] as Button).icon = swatch(id, _pend_mode)
	load_previews.call_deferred()


## The preview and the bar follow the choices.
func _show_pending() -> void:
	bar.visible = has_pending()
	_show_preview()


func _show_preview() -> void:
	var look := _picked_look if _pointed.is_empty() else _pointed
	_name.text = _name_of(look) + (" · " + I18n.t("in use##look") if look == AppLooks.current else "")
	if not is_visible_in_tree():
		return
	var opts := {"mode": _pend_mode}
	if look == _picked_look:
		opts = {"mode": _pend_mode, "accent": _pend_accent, "ornament": _pend_orn, "icons": _pend_icons}
	else:
		opts["ornament"] = _pend_orn
	var want := DesignPreview.key_of(look, opts)
	_want_preview = want
	DesignPreview.request(self, look, func(t: Texture2D) -> void:
		if is_instance_valid(self) and _want_preview == want and t != null:
			_pic.texture = t, opts)


## “Apply”: design, light or dark, colour, ornament and icons go into use together.
func _apply_look() -> void:
	if _picked_look.is_empty() or not has_pending():
		return
	LookChoice.choose_all(self, _picked_look, _pend_accent if LookChoice.tintable(_picked_look) else null, _pend_orn, _pend_icons, _pend_mode)


## The pictures of all designs are drawn ahead (once, then kept as files), so that pointing at a name shows them at once.
func load_previews() -> void:
	if not is_visible_in_tree():
		return
	_show_preview()
	for look: String in _rows:
		DesignPreview.request(self, look, func(_t: Texture2D) -> void: pass, {"mode": _pend_mode, "ornament": str(App.get_setting("ornament", "full"))})


## Round colour buttons: the offered accents and one of the user's own.
func _accent_row() -> Control:
	var look := _picked_look
	var row := UI.flow([], 8)
	row.name = "Accent"
	var listed := false
	var dots: Array[Button] = []
	for a: Array in AppLooks.ACCENTS:
		var hex := str(a[1])
		listed = listed or hex == _pend_accent
		var own := str(((LookChoice.doc_of(look).get("colors", {}) as Dictionary)).get("accent", "")) if hex.is_empty() else ""
		var b := Button.new()
		b.theme_type_variation = "Flat"
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = UI.sv(30, 30)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = I18n.t(str(a[0]))
		b.set_meta("accent", hex)
		var col := Color.html(hex) if not hex.is_empty() else (Color.html(own) if Color.html_is_valid(own) else AppTheme.MUTED)
		b.draw.connect(func() -> void:
			var c := b.size * 0.5
			if hex == _pend_accent:
				b.draw_circle(c, UI.s(14), AppTheme.TEXT, false, UI.s(2), true)
			b.draw_circle(c, UI.s(10), col, true, -1.0, true))
		dots.append(b)
		row.add_child(b)
	var pick := UI.color_button(_pend_accent if not _pend_accent.is_empty() else "#c6d3db")
	pick.tooltip_text = tr("Any other colour")
	pick.custom_minimum_size = UI.sv(56, 30)
	var own_note := UI.muted(tr("own colour"))
	own_note.visible = not listed
	var chosen := func(hex: String) -> void:
		_pend_accent = hex
		own_note.visible = not AppLooks.ACCENTS.any(func(a: Array) -> bool: return str(a[1]) == hex)
		for d: Button in dots:
			d.queue_redraw()
		_show_pending()
	for d: Button in dots:
		d.pressed.connect(chosen.bind(str(d.get_meta("accent"))))
	# only when the picker closes: one preview for the colour that was settled on
	pick.popup_closed.connect(func() -> void:
		var hex := "#" + pick.color.to_html(false)
		if hex != (_pend_accent if not _pend_accent.is_empty() else "#c6d3db"):
			chosen.call(hex))
	row.add_child(pick)
	row.add_child(own_note)
	return row
