class_name WikiGallery
extends VBoxContainer
## The entries the wiki list shows, as picture cards (plan docs/PLAN-wiki-merge.md §4.1 / §7): the entry's picture (or the
## NPC portrait / character picture), else its template symbol on the template colour. Click opens the entry.
## Also the entries of one folder or smart folder of the list, with its name as the title (show_pages(…, title)).

signal open_page(id: String)

const CARD_W := 150
const PIC_H := 150
const CHUNK := 60                        # cards made at once; the rest a few per frame
const MAX_CARDS := 400

var title := ""                          # the folder whose entries are shown ("" = the list's entries)
var _title: Label
var _flow: HFlowContainer
var _count: Label
var _wid := ""
var _stamp: Array = []                   # what is shown: heading, entries, WikiStamp
var _todo: Array = []                    # the entries to show, _made of them have their card
var _made := 0
var _cards: Dictionary = {}              # page id -> [its card, hash of what it shows]
var _files: Dictionary = {}              # picture file of a card -> its file time
var _tpls: Dictionary = {}               # template key -> template (one filling)


func _init() -> void:
	set_process(false)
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
## the folder shown ("" = none). The first ones are made at once, the rest over the next frames; a card whose entry did
## not change stays, and nothing happens when nothing changed at all.
func show_pages(wid: String, pages: Array, heading: String = "", keep_order: bool = false) -> void:
	var sorted := pages.duplicate()
	if not keep_order:
		sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	var stamp: Array = [heading, sorted.map(func(p: Dictionary) -> String: return str(p["id"])), WikiStamp.of(wid)]
	if stamp == _stamp and _files_same():
		return
	_stamp = stamp
	title = heading
	_title.text = heading
	_title.visible = not heading.is_empty()
	_count.text = tr("%d entries") % sorted.size() if sorted.size() != 1 else tr("1 entry")
	_wid = wid
	_todo = sorted.slice(0, MAX_CARDS)
	_made = 0
	_files.clear()
	var ids := {}
	for p: Dictionary in _todo:
		ids[str(p["id"])] = true
	for id: String in _cards.keys():
		if not ids.has(id):
			_drop(id)
	_tpls.clear()
	while _made < mini(CHUNK, _todo.size()):
		_next()
	set_process(_made < _todo.size())


func _process(_d: float) -> void:
	if not is_visible_in_tree():
		return
	var until := Time.get_ticks_usec() + 3000
	while _made < _todo.size() and Time.get_ticks_usec() < until:
		_next()
	App.keep_smooth(0.2)
	if _made >= _todo.size():
		set_process(false)


## The card of the next entry: the one that is there when it would look the same, else a new one.
func _next() -> void:
	var p: Dictionary = _todo[_made]
	var key := Wiki.kind_of(p)
	if not _tpls.has(key):
		_tpls[key] = WikiTpl.get_tpl(_wid, key)
	var t: Dictionary = _tpls[key]
	var cover := WikiImages.shown(p, _wid)
	var file := str(cover.get("file", ""))
	if not file.is_empty() or WikiImages.count_named(p) > 0:
		_files[file] = _file_time(file)          # "" = a picture that is missing: it may come any time
	var look := hash([p["title"], Wiki.field(p, "summary"), t.get("icon", ""), t.get("color", ""), t.get("label", ""), cover, _files.get(file, 0), _asset_look(str(cover.get("asset", "")))])
	var id := str(p["id"])
	if _cards.has(id) and int(_cards[id][1]) != look:
		_drop(id)
	if not _cards.has(id):
		_cards[id] = [_card(p, t, cover), look]
		_flow.add_child(_cards[id][0])
	_flow.move_child(_cards[id][0], _made)
	_made += 1


func _drop(id: String) -> void:
	var c: Control = _cards[id][0]
	_cards.erase(id)
	_flow.remove_child(c)
	c.queue_free()


## What decides how the thumbnail of a Library picture looks (replaced file, removed colour, new map thumbnail).
static func _asset_look(asset: String) -> Array:
	var look: Array = []
	var it := Library.get_item(asset) if not asset.is_empty() else {}
	for i in 2:                              # an item without a picture of its own shows another item's
		if it.is_empty():
			break
		var meta: Dictionary = it["meta"]
		var ref := str(meta.get("thumb_asset", ""))
		look.append([it["id"], it["file"], meta.get("hash"), meta.get("blend"), meta.get("thumb_file"), meta.get("thumb_stamp")])
		it = Library.get_item(ref) if not ref.is_empty() else {}
	return look


static func _file_time(f: String) -> int:
	return FileAccess.get_modified_time(f) if not f.is_empty() and FileAccess.file_exists(f) else 0


## Are the picture files of the cards the ones they were made with (replaced outside the app)?
func _files_same() -> bool:
	for f: String in _files:
		if f.is_empty() or _file_time(f) != int(_files[f]):
			return false
	return true


func cards() -> Array:
	return _flow.get_children()


func _card(p: Dictionary, t: Dictionary, cover: Dictionary) -> Control:
	var color := Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))
	var pic_box := PanelContainer.new()
	pic_box.custom_minimum_size = UI.sv(CARD_W, PIC_H)
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.wash(color, 0.55)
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
		var ic := UI.icon_rect(str(t.get("icon", "file-text")) if not str(t.get("icon", "")).is_empty() else "file-text", 40, AppTheme.ink(color, 0.2))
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
