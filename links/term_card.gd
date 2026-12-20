class_name TermCard
extends PanelContainer
## Card of a linked term (variant B: colour + icon per kind). At the top the entry's picture over the whole width (when
## it has one; its height follows its shape), then the header with icon, KIND, title and the English term, a short text
## (TermLinker.describe; a longer one scrolls and fades out at its lower end), footer with the licence of the source
## and – by mode – the buttons. No frame in the kind's colour: a soft shadow lifts the card.
##   "hover"   Pin (a pin icon) + Open (TermHover)
##   "pinned"  × in the header + Open (TermPins)
##   "tooltip" no buttons, "Click for everything" (AppLinks.card: tooltips cannot be clicked)

signal pin_pressed(meta: String)
signal open_pressed(meta: String)
signal close_pressed(meta: String)

const WIDTH := 360.0
## The text of a card hugs its content up to this height; a longer text scrolls (pinned cards stay small so several
## fit the window). The window can make it smaller still: the whole card always fits its height.
const TEXT_MAX_PX := 320.0
const PINNED_TEXT_PX := 150.0
## The entry's picture fills the card's width; its height follows the picture's shape up to this (a square picture is
## shown whole, a taller one is cut at top and bottom). Pinned cards and low windows get less (_picture_height).
const PICTURE_MAX_PX := 360.0
const PICTURE_MIN_PX := 90.0
const PINNED_PICTURE_PX := 150.0
## Height of the soft fade at the lower end of a text that goes on (it scrolls).
const FADE_PX := 34.0

var meta := ""
var mode := "hover"
var info: Dictionary = {}
var _body: RichTextLabel = null
var _title: Label = null
var _shrink_queued := false
var _pic_box: Control = null           # the picture's frame (its height: _fit_picture)
var _pic_shape := Vector2.ONE          # the picture's width : height
var _fade: TextureRect = null          # over the lower end of a text that scrolls


static func build(link: String, card_mode: String = "hover") -> TermCard:
	return from_info(TermLinker.describe(link), link, card_mode)


## The card of a TermLinker.describe() result.
static func from_info(card_info: Dictionary, link: String = "", card_mode: String = "hover") -> TermCard:
	var c := TermCard.new()
	c.meta = link
	c.mode = card_mode
	c.info = card_info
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
	# no frame in the kind's colour: a faint edge, and a soft shadow lifts the card off what is below it (a tooltip is a
	# window of its own, a shadow would be cut at its edge)
	var card_sb := AppTheme.sb(bg, 12, AppTheme.BORDER.lerp(bg, 0.4), 1, 0, 0)
	if mode != "tooltip":
		card_sb.shadow_color = Color(0, 0, 0, 0.45)
		card_sb.shadow_size = UI.s(16)
		card_sb.shadow_offset = Vector2(0, UI.s(5))
	add_theme_stylebox_override("panel", card_sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(box)
	var exists := bool(info.get("exists", false))
	# the picture assigned in the Compendium, over the whole width at the top (animated ones play); its height follows
	# its shape
	var pic := str(info.get("picture", ""))
	var has_pic := exists and not pic.is_empty() and Library.has_item(pic)
	if has_pic:
		var meta_: Dictionary = Library.get_item(pic).get("meta", {})
		if float(meta_.get("w", 0)) > 0.0 and float(meta_.get("h", 0)) > 0.0:
			_pic_shape = Vector2(float(meta_["w"]), float(meta_["h"]))
		var thumb := AnimThumb.new()
		thumb.name = "Picture"
		thumb.side = 512
		thumb.cover = true
		thumb.show_asset(pic)
		var clip := Panel.new()            # cuts the picture to the card's round upper corners
		var cs := StyleBoxFlat.new()
		cs.bg_color = Color.WHITE
		cs.corner_radius_top_left = card_sb.corner_radius_top_left
		cs.corner_radius_top_right = card_sb.corner_radius_top_right
		clip.add_theme_stylebox_override("panel", cs)
		clip.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
		clip.mouse_filter = Control.MOUSE_FILTER_PASS
		clip.add_child(UI.full_rect(thumb))
		_pic_box = clip
		_fit_picture()
		box.add_child(clip)
	# header: icon, KIND / title, English term – tinted in the kind's colour when it is the top of the card, plain below
	# a picture
	var head := PanelContainer.new()
	var hs := AppTheme.sb(Color.TRANSPARENT if has_pic else bg.lerp(col, 0.12), 12, Color.TRANSPARENT, 0, 14, 10)
	hs.corner_radius_bottom_left = 0
	hs.corner_radius_bottom_right = 0
	if has_pic:
		hs.content_margin_top = UI.s(12)
		hs.content_margin_bottom = UI.s(2)
	head.add_theme_stylebox_override("panel", hs)
	head.mouse_filter = Control.MOUSE_FILTER_PASS
	var kl := _label(TermLinker.kind_label(kind).to_upper(), col, 11)
	var title := _label(str(info.get("title", "")) if exists else I18n.t("Not found"), AppTheme.TEXT, 0, "H3")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = title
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
		_body.add_theme_color_override("default_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.25))
		# a text that goes on (it scrolls) fades out softly at its lower end instead of being cut
		var grad := Gradient.new()
		grad.set_color(0, Color(bg, 0.0))
		grad.set_color(1, bg)
		var gt := GradientTexture2D.new()
		gt.gradient = grad
		gt.width = 4
		gt.height = 32
		gt.fill_from = Vector2(0, 0)
		gt.fill_to = Vector2(0, 1)
		_fade = TextureRect.new()
		_fade.name = "Fade"
		_fade.texture = gt
		_fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_fade.stretch_mode = TextureRect.STRETCH_SCALE
		_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fade.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		_fade.offset_top = -UI.s(FADE_PX)
		_fade.offset_bottom = 0
		_fade.visible = false
		_body.add_child(_fade)
		_body.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _sync_fade())
		box.add_child(UI.margin(_body, 14, 16, 10))
	# footer: licence + buttons
	var foot := UI.hbox([], 8)
	foot.mouse_filter = Control.MOUSE_FILTER_PASS
	var lic := _label(str(info.get("licence", "")), AppTheme.FAINT, 12)
	lic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(lic)
	if exists and mode == "hover":
		var pin := UI.icon_button("map-pin", I18n.t("Keep this card open"), func() -> void: pin_pressed.emit(meta), 16)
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
	# Hover and pinned cards hang on a CanvasLayer, and a theme does not reach through one: without this the card had
	# the engine's font and sizes (title and text too small on a scaled screen) instead of the app's.
	if theme == null and mode != "tooltip" and get_tree().root.theme != null:
		theme = get_tree().root.theme
	if _body != null:
		MarkdownEditor.ensure_styles(_body)
	# A tooltip window takes the card's minimum size right after adding it – before any container has laid it out – and
	# only ever grows. So the sizes are made right here, not after the first layout:
	_fit_title()
	_fit_picture()
	_fit_text()
	minimum_size_changed.connect(_queue_shrink)
	_queue_shrink()


## The title wraps (autowrap), and a wrapping label measures its height at its current width. Before the first layout
## that width is ~0: every letter on a line of its own and a card several times its height. The title gets the width it
## will have in the header instead.
func _fit_title() -> void:
	if _title == null:
		return
	var titles := _title.get_parent() as Control
	var row := titles.get_parent() as Control if titles != null else null
	var head := row.get_parent() as Control if row != null else null
	if row == null or head == null:
		return
	var inner := float(UI.s(WIDTH)) - get_theme_stylebox("panel").get_minimum_size().x \
		- head.get_theme_stylebox("panel").get_minimum_size().x
	var others := row.get_combined_minimum_size().x - titles.get_combined_minimum_size().x
	var w := maxf(float(UI.s(80)), inner - others)
	_title.custom_minimum_size.x = w
	_title.size = Vector2(w, _title.size.y)        # measured at this width from now on, not after the first layout
	_title.update_minimum_size()


## The picture is as wide as the card and as high as its shape asks, between PICTURE_MIN_PX and what the card may give
## it: PICTURE_MAX_PX (pinned: PINNED_PICTURE_PX), and never more than about two fifths of the window, so the text
## keeps its room.
func _fit_picture() -> void:
	if _pic_box == null:
		return
	var w := float(UI.s(WIDTH))
	var cap := float(UI.s(PINNED_PICTURE_PX if mode == "pinned" else PICTURE_MAX_PX))
	var room := _room_height()
	if room > 0.0:
		cap = minf(cap, room * 0.42)
	var h := w * _pic_shape.y / maxf(1.0, _pic_shape.x)
	_pic_box.custom_minimum_size = Vector2(w, roundf(clampf(h, minf(float(UI.s(PICTURE_MIN_PX)), cap), cap)))


## The fade shows while there is more text below.
func _sync_fade() -> void:
	if _fade == null or _body == null:
		return
	var bar := _body.get_v_scroll_bar()
	_fade.visible = _body.scroll_active and bar.value < bar.max_value - bar.page - 1.0


## The text hugs its content up to the highest it may be (text_max_height); a longer text scrolls.
func _fit_text() -> void:
	if _body == null:
		return
	_body.fit_content = true
	_body.scroll_active = false
	_body.custom_minimum_size.y = 0
	_body.size = Vector2(maxf(_body.size.x, _body.custom_minimum_size.x), _body.size.y)
	var full := float(_body.get_content_height())
	var cap := text_max_height()
	if full > cap:
		_body.fit_content = false
		_body.scroll_active = true
		_body.custom_minimum_size.y = cap
	if _fade != null:
		_fade.visible = full > cap


## Highest the text of this card may be: TEXT_MAX_PX (pinned: PINNED_TEXT_PX), less when the window is lower than the
## card would be.
func text_max_height() -> float:
	var cap := float(UI.s(PINNED_TEXT_PX if mode == "pinned" else TEXT_MAX_PX))
	var room := _room_height()
	if room <= 0.0 or _body == null:
		return cap
	var block := _body.get_parent() as Control
	var rest := get_combined_minimum_size().y - (block.get_combined_minimum_size().y if block != null else 0.0) \
		+ (block.get_theme_constant("margin_top") + block.get_theme_constant("margin_bottom") if block is MarginContainer else 0)
	return clampf(room - rest - UI.s(32), float(UI.s(60)), cap)


## Height of the window the card is shown in (a tooltip: the window of the label it belongs to).
func _room_height() -> float:
	if not is_inside_tree():
		return 0.0
	var w := get_window()
	if mode == "tooltip" and w is Popup and w.get_parent() != null and w.get_parent().is_inside_tree():
		return w.get_parent().get_viewport().get_visible_rect().size.y
	return get_viewport_rect().size.y


func _queue_shrink() -> void:
	if _shrink_queued:
		return
	_shrink_queued = true
	_shrink.call_deferred()


## Controls and windows only ever grow to their minimum size by themselves: the card (or the tooltip window it sits in)
## is set back to it, so it hugs its content after every change.
func _shrink() -> void:
	_shrink_queued = false
	if not is_inside_tree():
		return
	var p := get_parent()
	if p is Window:
		if (p as Window).get_child_count() == 1:
			(p as Window).reset_size()
	elif not (p is Container):
		size = Vector2(size.x, 0)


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
