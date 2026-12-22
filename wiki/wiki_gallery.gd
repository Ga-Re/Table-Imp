class_name WikiGallery
extends VBoxContainer
## The entries the wiki list shows, as picture cards (plan docs/PLAN-wiki-merge.md §4.1 / §7): the entry's picture (or the
## NPC portrait / character picture), else its template symbol on the template colour. Click opens the entry.
## Also the entries of one folder or smart folder of the list, with its name as the title (show_pages(…, title)).

signal open_page(id: String)

const CARD_W := 150
const PIC_H := 150

var title := ""                          # the folder whose entries are shown ("" = the list's entries)
var _title: Label
var _flow: HFlowContainer
var _count: Label


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_title = UI.h2("")
	_title.name = "GalleryTitle"
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.visible = false
	add_child(_title)
	_count = UI.muted("")
	add_child(_count)
	_flow = HFlowContainer.new()
	_flow.name = "GalleryCards"
	_flow.add_theme_constant_override("h_separation", UI.s(10))
	_flow.add_theme_constant_override("v_separation", UI.s(10))
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_flow)


## The cards of the entries (A–Z; keep_order: in the order given, e.g. a smart folder's own sort). heading: the name of
## the folder shown ("" = none).
func show_pages(wid: String, pages: Array, heading: String = "", keep_order: bool = false) -> void:
	UI.clear(_flow)
	title = heading
	_title.text = heading
	_title.visible = not heading.is_empty()
	var sorted := pages.duplicate()
	if not keep_order:
		sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	_count.text = tr("%d entries") % sorted.size() if sorted.size() != 1 else tr("1 entry")
	for p: Dictionary in sorted.slice(0, 400):
		_flow.add_child(_card(wid, p))


func cards() -> Array:
	return _flow.get_children()


func _card(wid: String, p: Dictionary) -> Control:
	var n := Notes.get_note(str(p["id"]))
	var t := WikiTpl.get_tpl(wid, Wiki.kind_of(p))
	var color := Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))
	var cover := WikiImages.cover(n) if not n.is_empty() else {}
	var pic_box := PanelContainer.new()
	pic_box.custom_minimum_size = UI.sv(CARD_W, PIC_H)
	var sb := StyleBoxFlat.new()
	sb.bg_color = color.darkened(0.55)
	sb.set_corner_radius_all(UI.s(6))
	pic_box.add_theme_stylebox_override("panel", sb)
	pic_box.clip_contents = true
	if not cover.is_empty():
		var tr_ := TextureRect.new()
		tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		WikiImages.load_into(tr_, cover, 256)
		pic_box.add_child(tr_)
	else:
		var ic := UI.icon_rect(str(t.get("icon", "file-text")) if not str(t.get("icon", "")).is_empty() else "file-text", 40, color.lightened(0.2))
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pic_box.add_child(ic)
	var title := UI.label(str(p["title"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = UI.s(CARD_W)
	var sub := UI.label(I18n.t(str(t.get("label", ""))), "Small")
	sub.add_theme_color_override("font_color", color)
	var box := UI.vbox([pic_box, title, sub], 3)
	var b := Button.new()
	b.flat = true
	b.name = "Card_" + str(p["id"])
	b.tooltip_text = str(Wiki.field(p, "summary"))
	b.custom_minimum_size = UI.sv(CARD_W + 8, PIC_H + 52)
	var m := UI.margin(box, 4)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(m)
	for c: Control in [box, pic_box, title, sub]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Node in pic_box.get_children():
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var id := str(p["id"])
	b.pressed.connect(func() -> void: open_page.emit(id))
	b.set_drag_forwarding(func(_pos: Vector2) -> Variant:
		var d := WikiDrop.page_data([id])
		b.set_drag_preview(UI.label(str(p["title"])))
		return d, Callable(), Callable())
	return b
