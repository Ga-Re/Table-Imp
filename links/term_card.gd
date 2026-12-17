class_name TermCard
extends PanelContainer
## Card of a linked term (variant B: colour + icon per kind). Header with icon, KIND, title and the English term, a short
## text (TermLinker.describe), footer with the licence of the source and – by mode – the buttons:
##   "hover"   Pin + Open          (TermHover)
##   "pinned"  × in the header + Open (TermPins)
##   "tooltip" no buttons, "Click for everything" (AppLinks.card: tooltips cannot be clicked)

signal pin_pressed(meta: String)
signal open_pressed(meta: String)
signal close_pressed(meta: String)

const WIDTH := 360.0
## Pinned cards with a longer text show it in a scrolling box of this height.
const PINNED_TEXT_CHARS := 280
const PINNED_TEXT_PX := 150.0

var meta := ""
var mode := "hover"
var info: Dictionary = {}
var _body: RichTextLabel = null


static func build(link: String, card_mode: String = "hover") -> TermCard:
	var c := TermCard.new()
	c.meta = link
	c.mode = card_mode
	c.info = TermLinker.describe(link)
	c._build()
	return c


func _build() -> void:
	name = "TermCard"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	mouse_filter = Control.MOUSE_FILTER_STOP
	var kind := str(info.get("kind", "rule"))
	var col := TermLinker.kind_color(kind)
	var bg := AppTheme.SURFACE2
	custom_minimum_size.x = UI.s(WIDTH)
	add_theme_stylebox_override("panel", AppTheme.sb(bg, 12, col.lerp(bg, 0.45), 1, 0, 0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(box)
	# header: icon, KIND / title, English term
	var head := PanelContainer.new()
	var hs := AppTheme.sb(bg.lerp(col, 0.12), 12, Color.TRANSPARENT, 0, 14, 10)
	hs.corner_radius_bottom_left = 0
	hs.corner_radius_bottom_right = 0
	head.add_theme_stylebox_override("panel", hs)
	head.mouse_filter = Control.MOUSE_FILTER_PASS
	var kl := _label(TermLinker.kind_label(kind).to_upper(), col, 11)
	var exists := bool(info.get("exists", false))
	var title := _label(str(info.get("title", "")) if exists else I18n.t("Not found"), AppTheme.TEXT, 0, "H3")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var titles := UI.vbox([kl, title], 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := UI.hbox([UI.icon_rect(TermLinker.kind_icon(kind), 20, col), titles], 10)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	if not str(info.get("title_en", "")).is_empty():
		var en := _label(str(info["title_en"]), AppTheme.MUTED, 12)
		en.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(en)
	if mode == "pinned":
		var x := UI.icon_button("x", I18n.t("Close"), func() -> void: close_pressed.emit(meta), 16)
		x.name = "Close"
		x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(x)
	head.add_child(row)
	box.add_child(head)
	# text
	if exists and not str(info.get("text_md", "")).is_empty():
		_body = RichTextLabel.new()
		_body.name = "Text"
		_body.bbcode_enabled = true
		_body.fit_content = true
		_body.scroll_active = false
		_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_body.custom_minimum_size.x = UI.s(WIDTH - 32)
		_body.mouse_filter = Control.MOUSE_FILTER_PASS
		_body.text = Markdown.to_bbcode(str(info["text_md"]), {"images": "off"})
		if mode == "pinned" and str(info["text_md"]).length() > PINNED_TEXT_CHARS:
			# a pinned card stays small: its text scrolls (several pinned cards fit the window)
			_body.fit_content = false
			_body.scroll_active = true
			_body.custom_minimum_size.y = UI.s(PINNED_TEXT_PX)
		_body.add_theme_color_override("default_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.25))
		box.add_child(UI.margin(_body, 14, 16, 10))
	# footer: licence + buttons
	var foot := UI.hbox([], 8)
	foot.mouse_filter = Control.MOUSE_FILTER_PASS
	var lic := _label(str(info.get("licence", "")), AppTheme.FAINT, 12)
	lic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(lic)
	if exists and mode == "hover":
		var pin := UI.button(I18n.t("Pin##card"), "", func() -> void: pin_pressed.emit(meta), "", I18n.t("Keep this card open"))
		pin.name = "Pin"
		foot.add_child(pin)
	if exists and mode != "tooltip":
		var open := UI.primary(I18n.t("Open"), "", _on_open)
		open.name = "Open"
		open.tooltip_text = I18n.t("Open the entry in the compendium")
		foot.add_child(open)
	elif exists:
		foot.add_child(_label(I18n.t("Click for everything"), AppTheme.MUTED, 12))
	var fp := PanelContainer.new()
	var fs := AppTheme.sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 14, 8)
	fs.border_color = AppTheme.BORDER
	fs.border_width_top = maxi(1, UI.s(1))
	fp.add_theme_stylebox_override("panel", fs)
	fp.mouse_filter = Control.MOUSE_FILTER_PASS
	fp.add_child(foot)
	box.add_child(fp)
	if mode == "tooltip":
		_ignore_mouse(self)


func _ready() -> void:
	if _body != null:
		MarkdownEditor.ensure_styles(_body)


func _on_open() -> void:
	var id := str(info.get("id", ""))
	# a card inside a dialog (stat card in Play, link window): close that dialog first – dialogs live on the root window
	# and would stay open (and modal) on top of the compendium, like AppLinks.show's "Go there"
	var w := get_window()
	var tree := get_tree()
	open_pressed.emit(meta)
	if w is AcceptDialog and tree != null and w != tree.root and is_instance_valid(w):
		w.hide()
		w.queue_free()
	if not id.is_empty():
		App.navigate("compendium", {"entry_id": id})


static func _label(text: String, color: Color, size_px: int = 0, variation: String = "") -> Label:
	var l := UI.label(text, variation)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", color)
	if size_px > 0:
		l.add_theme_font_size_override("font_size", UI.s(size_px))
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


static func _ignore_mouse(n: Node) -> void:
	if n is Control:
		(n as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in n.get_children():
		_ignore_mouse(c)
