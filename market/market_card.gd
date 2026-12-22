class_name MarketCard
extends PanelContainer
## One package card of the marketplace grid: lazy thumbnail, title, author, license badge,
## price / "Kostenlos", installed marker. The thumbnail is only requested once the view calls
## ensure_thumb() (cards scrolled into view).

signal chosen(pkg: Dictionary)
## Cmd/Ctrl-click (toggle) or Shift-click (range) for selecting several packages.
signal chosen_multi(pkg: Dictionary, range_select: bool)

const W := 208.0
const THUMB_H := 132.0

var pkg: Dictionary = {}

var _thumb: TextureRect
var _area: Control
var _frame: Panel
var _width_px := 0
var _placeholder: Control
var _installed_badge: Control
var _browser_hint: Control
var _dl_icon: Control
var _thumb_requested := false
var _selected := false
var _hover := false

static var _styles: Dictionary = {}


## Lets its child be as tall as it wants but never dictates a width: long badges or host names
## are clipped instead of making one card wider than the others of the grid.
class ClipBox extends Container:
	func _init(child: Control) -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(child)

	func _get_minimum_size() -> Vector2:
		var h := 0.0
		for c in get_children():
			if c is Control and (c as Control).visible:
				h = maxf(h, (c as Control).get_combined_minimum_size().y)
		return Vector2(0, h)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN:
			for c in get_children():
				if c is Control:
					fit_child_in_rect(c as Control, Rect2(Vector2.ZERO, size))


static func create(p: Dictionary) -> MarketCard:
	var c := MarketCard.new()
	c.pkg = p
	return c


static func type_icon(p: Dictionary) -> String:
	var types: Array = p.get("content_types", [])
	if p.has("open_source"):
		return "image"                   # a gallery
	if MarketPkg.has_video(p):
		return "film"
	if types.has("music"):
		return "music"
	if types.has("sound"):
		return "audio-lines"
	if types.has("map"):
		return "map"
	if types.has("token"):
		return "users-round"
	if types.has("tileset"):
		return "grid-3x3"
	for t: Array in [["texture", "grid-3x3"], ["handout", "scroll"], ["frame", "circle-dot"], ["prefab", "house"], ["theme", "palette"]]:
		if types.has(t[0]):
			return str(t[1])
	if types.has("object"):
		return "shapes"
	if types.has("light"):
		return "lightbulb"
	if bool(p.get("requires_login", false)) and (p.get("download_urls", []) as Array).is_empty() and str(p.get("id", "")).ends_with(":bookmark"):
		return "bookmark"
	return "package"


## Small colored pill used on cards and in the detail pane.
static func badge(text: String, bg: Color, fg: Color = AppTheme.TEXT, icon_name: String = "") -> PanelContainer:
	if AppLooks.contrast(fg, Color(bg, 1.0)) < 4.5:
		fg = AppTheme.readable_on(bg)              # e.g. a dark licence colour in a light design
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", fg)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(bg, 5, Color.TRANSPARENT, 0, 6, 1))
	if icon_name.is_empty():
		p.add_child(l)
	else:
		var row := UI.hbox([UI.icon_rect(icon_name, 12, fg), l], 4)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.add_child(row)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return p


static func license_color(p: Dictionary) -> Color:
	match MarketPkg.license_class(p):
		"cc0":
			return AppTheme.SUCCESS.darkened(0.35)
		"cc", "open":
			return AppTheme.INFO.darkened(0.45)
		"cc-nc":
			return AppTheme.WARNING.darkened(0.5)
	return AppTheme.SURFACE3


## Card width in device pixels (the grid stretches cards so that rows fill the width).
func set_card_width(px: int) -> void:
	px = maxi(px, UI.s(120))
	if px == _width_px:
		return
	_width_px = px
	custom_minimum_size.x = px
	if _area != null:
		_area.custom_minimum_size = Vector2(px, roundf(px * THUMB_H / W))


func _ready() -> void:
	if _width_px <= 0:
		_width_px = UI.s(W)
	custom_minimum_size.x = _width_px
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = str(pkg.get("title", ""))
	# package 3: no clipping per card (it cost ~35 ms per frame with 48 cards) – the picture comes with rounded top
	# corners (MarketThumbs.request_card) and the ground behind it has the same corners; the border is drawn by a frame
	# on top (see _apply_style).

	# ---- thumbnail area
	var area := Control.new()
	_area = area
	area.custom_minimum_size = Vector2(_width_px, roundf(_width_px * THUMB_H / W))
	area.clip_contents = true
	area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := Panel.new()
	var bg_box := AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 0, 0)
	bg_box.corner_radius_top_left = int(UI.s(corner_radius()))
	bg_box.corner_radius_top_right = int(UI.s(corner_radius()))
	bg.add_theme_stylebox_override("panel", bg_box)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(UI.full_rect(bg))
	# placeholder: type icon, plus the web site when there is no picture at all (bookmarks,
	# plain archives) so the card says where it leads
	var ph := UI.vbox([UI.icon_rect(type_icon(pkg), 40, AppTheme.FAINT)], 8)
	ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if str(pkg.get("thumbnail_url", "")).is_empty():
		var host := MarketDlProto.host_of(str(pkg.get("page_url", ""))).trim_prefix("www.")
		if not host.is_empty():
			var hl := UI.label(host, "Small")
			hl.add_theme_color_override("font_color", AppTheme.FAINT)
			hl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			hl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hl.clip_text = true
			hl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			ph.add_child(hl)
	ph.alignment = BoxContainer.ALIGNMENT_CENTER
	_placeholder = ph
	area.add_child(UI.full_rect(_placeholder))
	_thumb = TextureRect.new()
	_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(UI.full_rect(_thumb))
	var overlay := UI.margin(null, 8)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(UI.full_rect(overlay))
	var price := MarketPkg.price_text(pkg)
	if not price.is_empty():
		var pb := badge(price, Color(AppTheme.BG, 0.82), AppTheme.SUCCESS.lightened(0.25) if MarketPkg.is_free(pkg) else AppTheme.ACCENT)
		pb.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		overlay.add_child(pb)
	elif bool(pkg.get("patron_only", false)):
		var lb := badge(I18n.t("Patreon"), Color(AppTheme.BG, 0.82), AppTheme.WARNING.lightened(0.2), "lock")
		lb.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		lb.tooltip_text = I18n.t("Patreon supporters only")
		overlay.add_child(lb)
	_installed_badge = badge(I18n.t("Installed"), AppTheme.SUCCESS.darkened(0.2), AppTheme.TEXT, "check")
	_installed_badge.size_flags_vertical = Control.SIZE_SHRINK_END
	overlay.add_child(_installed_badge)
	refresh_installed()

	# ---- texts
	var title := UI.label(str(pkg.get("title", "")), "H3")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	var author_text := str(pkg.get("author", ""))
	if author_text.is_empty():
		author_text = str(pkg.get("source_name", ""))
	var author := UI.label(author_text, "Muted")
	author.clip_text = true
	author.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var foot := UI.hbox([], 6)
	var lic := MarketPkg.license_badge(pkg)
	if not lic.is_empty():
		foot.add_child(badge(lic, license_color(pkg)))
	foot.add_child(UI.spacer())
	if (MarketPkg.selectable_files(pkg)).is_empty():
		var ext := UI.icon_rect("image" if pkg.has("open_source") else "external-link", 14, AppTheme.FAINT)
		ext.tooltip_text = I18n.t("Download via the website")
		foot.add_child(ext)
	else:
		_dl_icon = UI.icon_rect("download", 14, AppTheme.MUTED)
		foot.add_child(_dl_icon)
		# sites that refuse non-browser clients: a badge on the picture says the browser opens,
		# the card tooltip says why (see refresh_browser_hint)
		_browser_hint = badge(I18n.t("Browser download"), Color(AppTheme.BG, 0.82), AppTheme.TEXT, "globe")
		_browser_hint.size_flags_horizontal = Control.SIZE_SHRINK_END
		_browser_hint.size_flags_vertical = Control.SIZE_SHRINK_END     # bottom right; the "Installed" badge takes its place
		overlay.add_child(_browser_hint)
		refresh_browser_hint()
	foot.custom_minimum_size.y = UI.s(20)
	var texts := UI.margin(UI.vbox([title, author, ClipBox.new(foot)], 4), 10, 12, 10)
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := UI.vbox([area, texts], 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	# reserve two title lines so that all cards of a row line up (needs the themed font: in tree)
	title.custom_minimum_size.y = title.get_line_height() * 2 + title.get_theme_constant("line_spacing")
	_frame = Panel.new()
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_frame)
	_apply_style()
	mouse_entered.connect(func() -> void:
		_hover = true
		_apply_style())
	mouse_exited.connect(func() -> void:
		_hover = false
		_apply_style())


## Shows "Browser download" (and explains it in the tooltip) when the package's files can only be
## fetched in a browser – flagged by the source or learned from a refused download / preview.
func refresh_browser_hint() -> void:
	if _browser_hint == null:
		return
	var on: bool = Downloads.needs_browser(pkg)
	_browser_hint.visible = on and not Downloads.is_installed(str(pkg.get("id", "")))
	(_dl_icon as TextureRect).texture = UI.icon("globe" if on else "download", 14, AppTheme.MUTED)
	var tip := str(pkg.get("title", ""))
	if on:
		tip += "\n" + I18n.t("This website only allows downloads in a browser – the file is imported automatically from your Downloads folder.")
	tooltip_text = tip


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		var mb := e as InputEventMouseButton
		if (mb.meta_pressed or mb.ctrl_pressed or mb.shift_pressed) and not pkg.has("open_source"):
			chosen_multi.emit(pkg, mb.shift_pressed)
		else:
			chosen.emit(pkg)
		accept_event()


func set_selected(on: bool) -> void:
	if _selected == on:
		return
	_selected = on
	_apply_style()


func refresh_installed() -> void:
	if _installed_badge == null:
		return
	var on: bool = Downloads.is_installed(str(pkg.get("id", "")))
	_installed_badge.visible = on
	if _browser_hint != null:
		_browser_hint.visible = not on and Downloads.needs_browser(pkg)
	if not on:
		return
	# multi-file packages: "2 of 5 files" while some files are still missing
	var text := I18n.t("Installed")
	var direct := MarketPkg.selectable_files(pkg)
	if direct.size() > 1:
		var missing: int = (Downloads.missing_files(pkg) as Array).size()
		if missing > 0:
			text = I18n.t("%d of %d files") % [direct.size() - missing, direct.size()]
	for l in _installed_badge.find_children("*", "Label", true, false):
		(l as Label).text = text


## Request the thumbnail once (called by the view for cards inside the visible scroll area).
func ensure_thumb() -> void:
	if _thumb_requested:
		return
	_thumb_requested = true
	var url := str(pkg.get("thumbnail_url", ""))
	if not url.is_empty():
		MarketThumbs.request_card(url, W / THUMB_H, corner_radius() / W, _on_thumb)


func _on_thumb(tex: Texture2D) -> void:
	if tex == null:
		_thumb_requested = false             # asked for again when the card is looked at (MarketThumbs decides when)
		return
	if _thumb == null:
		return
	_thumb.texture = tex
	_placeholder.visible = false


## The picture as the card shows it (null = none yet).
func thumb() -> Texture2D:
	return _thumb.texture if _thumb != null else null


## Corner radius of the card (logical px), as the card's frame draws it.
static func corner_radius() -> float:
	return 8.0 if AppDesign.radius < 0.0 else minf(8.0, AppDesign.radius)


func _apply_style() -> void:
	var key := "sel" if _selected else ("hover" if _hover else "normal")
	if not _styles.has(key) or int(_styles.get("_scale_px", 0)) != UI.s(100):
		_styles.clear()
		_styles["_scale_px"] = UI.s(100)
		_styles["normal"] = AppTheme.frame(AppTheme.SURFACE2, 8, Color.TRANSPARENT, 0, 0, 0)
		_styles["hover"] = AppTheme.frame(AppTheme.SURFACE3, 8, Color.TRANSPARENT, 0, 0, 0)
		_styles["sel"] = _styles["hover"]
		for f: Array in [["normal", AppTheme.BORDER, 1.0], ["hover", AppTheme.FAINT, 1.0], ["sel", AppTheme.ACCENT, 2.0]]:
			_styles["frame_" + str(f[0])] = AppTheme.outline(f[1], 8, f[2])
	add_theme_stylebox_override("panel", _styles[key])
	if _frame != null:
		_frame.add_theme_stylebox_override("panel", _styles["frame_" + key])
