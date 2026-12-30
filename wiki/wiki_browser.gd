class_name WikiBrowser
extends VBoxContainer
## The wiki list as folders to click through, in place of its tree. It shows the rows of the list's (hidden) tree, so
## order, filter, players' view, menus and drag rules are the list's own:
##   mode "icons"    tiles with pictures; folders show a small preview of what they hold
##        "rows"     one line per entry
##        "columns"  every level in a column of its own, side by side
## A click opens a folder / shows an entry; the arrow of an entry that holds others (a city) or a double click goes into
## it. While something is searched or filtered all hits show at once, each with its place; afterwards the folder is back.
##   setup(list)   fill() after the rows changed   show_current(id)   go_to([metas])

const TILE_W := 100.0                    # at least; the tiles share the width
const PIC_H := 80.0
const GAP := 6.0
const ROW_H := 36.0
const COL_W := 190.0
const CHUNK := 60                        # tiles made at once; more when scrolled near the end
const DOUBLE_MS := 600

var mode := "icons"
var path: Array = []                     # metas of the open levels, from the category down
var _list: WikiList
var _up: Button
var _crumbs: HBoxContainer
var _plus: Button
var _menu: Button
var _stage: Control                      # the levels slide in here
var _levels: Array[Level] = []
var _wid := ""
var _cur := ""                           # the entry shown on the right, once its place was opened
var _marked := ""
var _picked: Array = []                  # entries chosen with ⌘ / Shift
var _anchor := ""
var _places: Dictionary = {}             # path -> [tiles made, scrolled to]
var _labels: Dictionary = {}             # template key -> its category's label  (both for the hits, until the next filling)
var _bases: Dictionary = {}              # see WikiFolders.rel_of
var _covers: Dictionary = {}             # entry id -> its picture (until the rows change)
var _todo: Array = []                    # [[weakref TextureRect, entry id, px, Callable when it has one], …]
var _entered := -DOUBLE_MS               # when a level was opened (the second click of a double click must not hit it)
var _tween: Tween
var _hot: Button


func _init() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(4))
	_up = UI.icon_button("arrow-up", I18n.t("Up"), go_up, 16)
	_up.name = "FolderUp"
	_crumbs = UI.hbox([], 0)
	_crumbs.name = "FolderPath"
	_crumbs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumbs.clip_contents = true
	_plus = UI.icon_button("plus", I18n.t("New entry here …"), func() -> void:
		var t := _new_target()
		if not t.is_empty():
			_list._new_in_category(t[0], t[1]), 16)
	_menu = UI.icon_button("ellipsis", I18n.t("More actions"), func() -> void: _list._context(_here()), 16)
	for b: Button in [_up, _plus, _menu]:
		b.focus_mode = Control.FOCUS_NONE
	add_child(UI.hbox([_up, _crumbs, _plus, _menu], 2))
	_stage = Control.new()
	_stage.name = "FolderStage"
	_stage.clip_contents = true
	_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage.custom_minimum_size.y = UI.s(60)
	_stage.resized.connect(func() -> void:
		for c: Node in _stage.get_children():
			(c as Control).size = _stage.size)
	add_child(_stage)
	_crumbs.resized.connect(func() -> void: _fill_crumbs.call_deferred())
	set_process(false)


func setup(list: WikiList) -> void:
	_list = list

# ================================================================ where

func _here() -> String:
	return "" if path.is_empty() else str(path.back())


func _root() -> TreeItem:
	return _list._tree.get_root()


## The row of a path (null = it does not exist).
func _item_at(metas: Array) -> TreeItem:
	var it := _root()
	for m: String in metas:
		if it == null:
			return null
		var c := it.get_first_child()
		while c != null and str(c.get_metadata(0)) != m:
			c = c.get_next()
		it = c
	return it


static func _path_of(it: TreeItem, root: TreeItem) -> Array:
	var out: Array = []
	while it != null and it != root:
		out.push_front(str(it.get_metadata(0)))
		it = it.get_parent()
	return out


static func _rows(it: TreeItem) -> Array:
	return it.get_children() if it != null else []


## [category, folder] the "+" makes an entry in ([] = nothing can be made here).
func _new_target() -> Array:
	if not _list.view_cid.is_empty() or _list.is_flat():
		return []
	var h := _here()
	if h.begins_with(WikiList.META_FOLDER):
		return _list._folder_parts(h)
	if h.begins_with(WikiList.META_CAT) and h != WikiList.META_CAT + "stray":
		return [h.trim_prefix(WikiList.META_CAT), ""]
	return []


func go_up() -> void:
	if not path.is_empty() and not _list.is_flat():
		go_to(path.slice(0, -1))


## Open a level (a path of metas, [] = the start).
func go_to(metas: Array, animate: bool = true) -> void:
	if metas == path:
		return
	var deeper := metas.size() > path.size()
	_remember()
	path = metas.duplicate()
	_picked.clear()
	_entered = Time.get_ticks_msec()
	_build()
	if animate:
		_slide(1.0 if deeper else -1.0)


## The entry shown on the right: marked; its folder opens unless it is seen here already.
func show_current(id: String) -> void:
	_marked = id
	if id != _cur and not id.is_empty():
		if _list.is_flat():
			_cur = id
		else:
			var it := _list._find(_root(), id)
			if it != null:
				_cur = id
				if not _sees(id):
					go_to(_path_of(it, _root()).slice(0, -1), false)
				for l: Level in _levels:
					l.reveal(id)
	elif id.is_empty():
		_cur = ""
	_restyle()


## Is the entry a tile of an open level, or the level itself?
func _sees(id: String) -> bool:
	if path.has(id):
		return true
	for i in (path.size() + 1 if mode == "columns" else 1):
		var level := path.slice(0, i) if mode == "columns" else path
		if _rows(_item_at(level)).any(func(c: TreeItem) -> bool: return str(c.get_metadata(0)) == id):
			return true
	return false


func first_page() -> String:
	for l: Level in _levels:
		for n: Dictionary in l.nodes:
			if n["kind"] == "page":
				return str(n["meta"])
	return ""


func selected_ids() -> Array:
	return _picked.duplicate()


## Show the current entry's folder again (the view was just switched on).
func forget() -> void:
	_cur = ""

# ================================================================ filling

## The list's rows changed.
func fill() -> void:
	if _wid != _list.wid:
		_wid = _list.wid
		path = []
		_places.clear()
		_cur = ""
	else:
		_remember()
	_covers.clear()
	while not path.is_empty() and _item_at(path) == null and not _list.is_flat():
		path.pop_back()
	_build()


## What a tile shows, from a row of the tree.
func _node(it: TreeItem) -> Dictionary:
	var meta := str(it.get_metadata(0))
	var kind := "page"
	for k: Array in [[WikiList.META_CAT, "cat"], [WikiList.META_FOLDER, "folder"], [WikiList.META_SMART, "smart"]]:
		if meta.begins_with(k[0]):
			kind = k[1]
	var n := {"meta": meta, "kind": kind, "item": it, "tip": it.get_tooltip_text(0)}
	if kind == "page":
		n["page"] = it.get_meta("page", {})
		n["count"] = it.get_child_count()
	else:
		n["name"] = str(it.get_meta("name", it.get_text(0)))
		n["count"] = int(it.get_meta("count", 0))
		var up := it
		while up.get_parent() != null and up.get_parent() != _root():
			up = up.get_parent()
		n["color"] = it.get_meta("color", AppTheme.ACCENT) if kind == "smart" or bool(it.get_meta("own_color", false)) else up.get_meta("color", AppTheme.MUTED)
		n["icon"] = str(it.get_meta("icon", "folder"))
	return n


func _key(metas: Array) -> String:
	return "%s|%s" % [mode, "/".join(PackedStringArray(metas))]


func _remember() -> void:
	for l: Level in _levels:
		if is_instance_valid(l) and not l.key.is_empty():
			_places[l.key] = [l.made, l.scroll_vertical]


func _build() -> void:
	_todo.clear()
	_labels.clear()
	_bases.clear()
	_levels.clear()
	_hot = null
	UI.clear(_stage)
	var content: Control
	if _list.is_flat():
		var hits: Array = _list._sorted(_list.shown_pages()).map(func(p: Dictionary) -> Dictionary:
			return {"meta": str(p["id"]), "kind": "page", "page": p, "count": 0, "item": null, "place": place_of.bind(p), "tip": str(p["title"])})
		content = _level(hits, "", mode == "icons", "")
	elif mode == "columns":
		var cols := UI.hbox([], 6)
		cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
		cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for i in path.size() + 1:
			var at := path.slice(0, i)
			var l := _level(_rows(_item_at(at)).map(_node), _key(at), false, str(at.back()) if i > 0 else "")
			l.custom_minimum_size.x = UI.s(COL_W)
			if i > 0:
				cols.add_child(UI.sep(true))
			cols.add_child(l)
		var side := ScrollContainer.new()
		side.name = "FolderColumns"
		side.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		side.add_child(cols)
		content = side
		_to_end.call_deferred(side)
	else:
		content = _level(_rows(_item_at(path)).map(_node), _key(path), mode == "icons", _here())
	_stage.add_child(content)
	content.position = Vector2.ZERO
	content.size = _stage.size
	_fill_crumbs()
	_restyle()
	set_process(not _todo.is_empty())


func _to_end(side: ScrollContainer) -> void:
	await get_tree().process_frame
	if is_instance_valid(side):
		side.scroll_horizontal = int(side.get_h_scroll_bar().max_value)


func _level(nodes: Array, key: String, tiles: bool, meta: String) -> Level:
	var l := Level.new()
	l.nodes = nodes
	l.key = key
	l.tiles = tiles
	l.make = _tile if tiles else _row
	l.grown.connect(func() -> void: set_process(not _todo.is_empty()))
	l.start(_places.get(key, [CHUNK, 0]) if not key.is_empty() else [CHUNK, 0])
	if nodes.is_empty() and not _list.is_flat() and not _list.wid.is_empty():
		var none := UI.muted(I18n.t("Nothing in here yet."))
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		none.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.box.add_child(none)
	# the empty space: the menu of the open folder, drops go into it
	l.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and not meta.is_empty():
			l.accept_event()
			_list._context.call_deferred(meta))
	l.set_drag_forwarding(Callable(), func(_at: Vector2, d: Variant) -> bool: return _list.can_drop_on(meta, d),
		func(_at: Vector2, d: Variant) -> void: _list.drop_on(meta, d))
	_levels.append(l)
	return l


func _slide(dir: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if DisplayServer.get_name() == "headless" or not is_visible_in_tree() or mode == "columns" or _stage.get_child_count() == 0:
		return
	var c := _stage.get_child(_stage.get_child_count() - 1) as Control
	c.position.x = UI.s(28) * dir
	c.modulate.a = 0.0
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(c, "position:x", 0.0, 0.2)
	_tween.tween_property(c, "modulate:a", 1.0, 0.16)


## Where an entry lies, for the hits of a search: "Places / Grauenfels", "People / Archive".
func place_of(p: Dictionary) -> String:
	var key := Wiki.kind_of(p)
	if not _labels.has(key):
		_labels[key] = WikiSmart.category_label(_list.wid, WikiTpl.category_of(_list.wid, key))
	var parts := PackedStringArray([_labels[key]])
	var rel := WikiFolders.rel_of(p, _bases)
	if not rel.is_empty():
		parts.append_array(rel.split("/"))
	elif _list.view_cid.is_empty():          # (the players may not know the place it lies in)
		var up := Wiki.parent_title(p).strip_edges()
		if not up.is_empty():
			parts.append(up)
	return " / ".join(parts)

# ================================================================ the path

func _name_of(it: TreeItem) -> String:
	if it == null:
		return ""
	return str((it.get_meta("page") as Dictionary).get("title", "")) if it.has_meta("page") else str(it.get_meta("name", it.get_text(0)))


func _fill_crumbs() -> void:
	if _list == null:
		return
	UI.clear(_crumbs)
	var flat := _list.is_flat()
	_up.disabled = path.is_empty() or flat
	_plus.visible = not _new_target().is_empty()
	_menu.visible = not flat and not path.is_empty() and WikiList._is_group(_here())
	if _list.wid.is_empty():
		return
	if flat:
		var n := _list.shown_pages().size()
		_crumbs.add_child(UI.icon_rect("search", 13, AppTheme.MUTED))
		_crumbs.add_child(_crumb_text(" " + (I18n.t("%d hits##wiki list") % n if n != 1 else I18n.t("1 hit##wiki list"))))
		return
	var home := UI.icon_button("house", I18n.t("All categories"), func() -> void: go_to([]), 14)
	home.focus_mode = Control.FOCUS_NONE
	_crumbs.add_child(home)
	if path.is_empty():
		_crumbs.add_child(_crumb_text(str(Wiki.get_world(_list.wid).get("name", ""))))
		return
	# as many levels as fit; the ones left out are behind "…"
	var names: Array = []
	for i in path.size():
		names.append(_name_of(_item_at(path.slice(0, i + 1))))
	var font := get_theme_font("font", "Button")
	var px := get_theme_font_size("font_size", "Button")
	var wide := func(s: String) -> float: return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x + UI.s(36)
	var room: float = _crumbs.size.x - UI.s(74) - minf(wide.call(names.back()), UI.s(150))
	var from := path.size() - 1
	while from > 0 and room - float(wide.call(names[from - 1])) > 0.0:
		from -= 1
		room -= float(wide.call(names[from]))
	if from > 0:
		_crumbs.add_child(_arrow())
		var hidden: Array = []
		for i in from:
			hidden.append([str(names[i]), "folder", go_to.bind(path.slice(0, i + 1))])
		var dots := UI.icon_button("ellipsis", I18n.t("More levels"), func() -> void: UI.context_menu(self, hidden), 14)
		dots.focus_mode = Control.FOCUS_NONE
		_crumbs.add_child(dots)
	for i in range(from, path.size()):
		_crumbs.add_child(_arrow())
		if i == path.size() - 1:
			_crumbs.add_child(_crumb_text(str(names[i])))
			break
		var at := path.slice(0, i + 1)
		var b := UI.button(str(names[i]), "", go_to.bind(at), "Flat")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.focus_mode = Control.FOCUS_NONE
		var meta := str(at.back())
		b.set_drag_forwarding(Callable(), func(_p: Vector2, d: Variant) -> bool: return _list.can_drop_on(meta, d),
			func(_p: Vector2, d: Variant) -> void: _list.drop_on(meta, d))
		_crumbs.add_child(b)


func _arrow() -> TextureRect:
	return UI.icon_rect("chevron-right", 12, AppTheme.FAINT)


func _crumb_text(text: String) -> Label:
	var l := _text(text)
	l.theme_type_variation = "Bold"
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.tooltip_text = text
	return l

# ================================================================ tiles and rows

static func _text(text: String, small: bool = false) -> Label:
	var l := UI.label(text, "Small" if small else "")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if small:
		l.add_theme_color_override("font_color", AppTheme.MUTED)
	return l


func _tpl_of(p: Dictionary) -> Array:        # [icon, colour]
	var t: Dictionary = _list._tpl(Wiki.kind_of(p))
	var icon := str(t.get("icon", ""))
	return [icon if not icon.is_empty() else "file-text", AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR))))]


func _title(n: Dictionary) -> String:
	var p: Dictionary = n["page"]
	return str(p.get("title", "")) + (" ◦" if not str(p.get("campaign", "")).is_empty() else "")


## The picture of an entry, else its template's symbol on the template's colour.
func _pic(p: Dictionary, w: float, h: float, radius: float, icon_px: float) -> Panel:
	var look := _tpl_of(p)
	var color: Color = look[1]
	var box := Panel.new()
	box.custom_minimum_size = UI.sv(w, h)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.SURFACE2.lerp(color, 0.2)
	sb.set_corner_radius_all(UI.s(radius))
	box.add_theme_stylebox_override("panel", sb)
	var sym := UI.full_rect(UI.icon_rect(str(look[0]), icon_px, color)) as TextureRect
	box.add_child(sym)
	var tr_ := TextureRect.new()
	tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr_.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(UI.full_rect(tr_))
	_todo.append([weakref(tr_), str(p["id"]), 256 if h > 50.0 else 128, func() -> void:
		SoftEdge.round_off(tr_, UI.s(radius))
		sym.visible = false])
	return box


## Pictures come a few at a time: an entry's file is read for them.
func _process(_d: float) -> void:
	var until := Time.get_ticks_usec() + 3000
	while not _todo.is_empty() and Time.get_ticks_usec() < until:
		var t: Array = _todo.pop_front()
		var r := (t[0] as WeakRef).get_ref() as TextureRect
		if r == null or r.is_queued_for_deletion():
			continue
		var id := str(t[1])
		if not _covers.has(id):                  # a placeholder only where the picture is large
			var note := Notes.get_note(id)
			_covers[id] = WikiImages.shown(note, _wid, int(t[2]) < 200) if not note.is_empty() else {}
		if not (_covers[id] as Dictionary).is_empty():
			WikiImages.load_into(r, _covers[id], int(t[2]))
			(t[3] as Callable).call()
	if _todo.is_empty():
		set_process(false)


## The first entries a folder holds, for its preview.
func _inside(it: TreeItem, out: Array) -> Array:
	for c: TreeItem in it.get_children():
		if out.size() >= 4:
			break
		if c.has_meta("page"):
			out.append(c.get_meta("page"))
		elif not str(c.get_metadata(0)).begins_with(WikiList.META_SMART):
			_inside(c, out)
	return out


func _tile(n: Dictionary) -> Button:
	var b := _base(n)
	b.custom_minimum_size = UI.sv(TILE_W, PIC_H + 50)
	var pic: Control
	var lines: Array
	if n["kind"] == "page":
		pic = _pic(n["page"], 40, PIC_H, 8, 30)
		pic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var state := _state(n["page"])
		if not state.is_empty():
			var badge := UI.panel(UI.icon_rect(str(WikiPagePanel.STATE_ICONS[state]), 11, AppTheme.ink(WikiPagePanel.STATE_COLORS[state])))
			badge.add_theme_stylebox_override("panel", _pill())
			badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_corner(pic, badge, Control.PRESET_TOP_RIGHT)
		if int(n["count"]) > 0:
			_corner(pic, _into(n), Control.PRESET_BOTTOM_RIGHT)
		var t := _text(_title(n))
		t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		t.add_theme_font_size_override("font_size", UI.s(12))
		if n.has("place"):
			var where := _text(str((n["place"] as Callable).call()), true)
			where.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			where.add_theme_font_size_override("font_size", UI.s(11))
			lines = [t, where]
		else:
			t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			t.max_lines_visible = 2
			t.size_flags_vertical = Control.SIZE_EXPAND_FILL
			lines = [t]
	else:
		var f := FolderPic.new()
		f.color = n["color"]
		f.custom_minimum_size = UI.sv(40, PIC_H)
		f.mouse_filter = Control.MOUSE_FILTER_IGNORE
		f.symbol_name = str(n["icon"])
		if n["kind"] != "folder" or str(n["icon"]) != "folder":
			f.symbol = UI.icon(str(n["icon"]), 13, AppTheme.ink(n["color"], 0.15))
		for p: Dictionary in _inside(n["item"], []):
			f.add_child(_pic(p, 10, 10, 4, 14))
		pic = f
		var t := _text(str(n["name"]))
		t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		t.add_theme_font_size_override("font_size", UI.s(12))
		var c := _text(str(n["count"]), true)
		c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		c.add_theme_font_size_override("font_size", UI.s(11))
		lines = [t, c]
	b.add_child(_quiet(UI.full_rect(UI.margin(UI.vbox([pic] + lines, 2), 6, 6, 4))))
	return b


func _row(n: Dictionary) -> Button:
	var b := _base(n)
	var texts: Array = []
	var pic: Control
	var tail: Array = []
	if n["kind"] == "page":
		var p: Dictionary = n["page"]
		pic = _pic(p, 26, 26, 5, 15)
		texts.append(_text(_title(n)))
		var sub := str((n["place"] as Callable).call()) if n.has("place") else ""
		if sub.is_empty() and bool(_list.prefs.get("second_line", false)):
			sub = str(Wiki.field(p, "summary")).strip_edges()
		if not sub.is_empty():
			texts.append(_text(sub, true))
		var state := _state(p)
		if not state.is_empty():
			tail.append(UI.icon_rect(str(WikiPagePanel.STATE_ICONS[state]), 12, AppTheme.ink(WikiPagePanel.STATE_COLORS[state])))
		if int(n["count"]) > 0:
			tail.append(_into(n))
	else:
		var c: Color = n["color"]
		pic = UI.icon_rect(str(n["icon"]), 18, c)
		pic.custom_minimum_size = UI.sv(26, 26)
		texts.append(_text(str(n["name"])))
		var count := UI.label(str(n["count"]), "Small")
		count.add_theme_color_override("font_color", AppTheme.MUTED)
		tail.append(count)
		tail.append(UI.icon_rect("chevron-right", 13, AppTheme.FAINT))
	pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var mid := UI.vbox(texts, 0)
	mid.alignment = BoxContainer.ALIGNMENT_CENTER
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_child(_quiet(UI.full_rect(UI.margin(UI.hbox([pic, mid] + tail, 8), 6, 2, 6))))
	b.custom_minimum_size.y = UI.s(ROW_H if texts.size() < 2 else ROW_H + 10)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


## The containers of a tile let the pointer through to it.
func _quiet(c: Control) -> Control:
	if not c is Button:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for k: Node in c.get_children():
			if k is Control:
				_quiet(k as Control)
	return c


func _state(p: Dictionary) -> String:
	var know := _list.view_cid if not _list.view_cid.is_empty() else _list.cid
	var s := Wiki.known(know, str(p["id"])) if not know.is_empty() else "unknown"
	return s if s != "unknown" else ""


static func _corner(on: Control, c: Control, preset: Control.LayoutPreset) -> void:
	on.add_child(c)
	c.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, UI.s(4))
	c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	if preset == Control.PRESET_BOTTOM_RIGHT:
		c.grow_vertical = Control.GROW_DIRECTION_BEGIN


static func _pill(hover: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.ACCENT if hover else Color(AppTheme.BG, 0.82)
	sb.set_corner_radius_all(UI.s(9))
	sb.content_margin_left = UI.s(5)
	sb.content_margin_right = UI.s(4)
	sb.content_margin_top = UI.s(2)
	sb.content_margin_bottom = UI.s(2)
	return sb


## The arrow of an entry that holds others: goes into it.
func _into(n: Dictionary) -> Button:
	var b := Button.new()
	b.name = "Into"
	b.text = str(n["count"])
	b.icon = UI.icon("chevron-right", 12)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.tooltip_text = I18n.t("Show what lies in it")
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", UI.s(11))
	b.add_theme_constant_override("h_separation", UI.s(1))
	b.add_theme_color_override("font_hover_color", AppTheme.ON_ACCENT)
	b.add_theme_color_override("icon_hover_color", AppTheme.ON_ACCENT)
	for s: String in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(s, _pill(s != "normal"))
	b.pressed.connect(func() -> void: _enter.call_deferred(n))
	return b


func _enter(n: Dictionary) -> void:
	if is_instance_valid(n["item"]):
		go_to(_path_of(n["item"], _root()))


## The clickable ground of a tile / row.
func _base(n: Dictionary) -> Button:
	var b := Button.new()
	var meta := str(n["meta"])
	b.set_meta("meta", meta)
	b.tooltip_text = str(n["tip"])
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var twice := [false]
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			twice[0] = mb.double_click
		elif mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			b.accept_event()
			_list._context.call_deferred(meta)
		elif e is InputEventKey and e.pressed and (e as InputEventKey).keycode == KEY_BACKSPACE:
			b.accept_event()
			go_up.call_deferred())
	b.pressed.connect(func() -> void:
		var again: bool = twice[0]
		twice[0] = false
		if again and Time.get_ticks_msec() - _entered < DOUBLE_MS:
			return                             # the second click of the one that opened this level
		_click.call_deferred(n, again, Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_CTRL), Input.is_key_pressed(KEY_SHIFT)))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		return _list._drag_of(n["item"]) if is_instance_valid(n["item"]) else _list._drag_pages(meta, _title(n)),
		func(_at: Vector2, d: Variant) -> bool:
			var ok := _list.can_drop_on(meta, d)
			if ok:
				_heat(b)
			return ok,
		func(_at: Vector2, d: Variant) -> void: _list.drop_on(meta, d))
	if n["kind"] == "page":
		FileDrop.on(b, func(files: PackedStringArray) -> bool:
			if not _list.view_cid.is_empty() or not Array(files).any(func(f: String) -> bool: return AssetPicker.accepts({"kind": "image"}, f)):
				return false
			_list.files_on_page.emit(meta, files)
			return true)
	b.mouse_exited.connect(func() -> void:
		if _hot == b:
			_heat(null))
	return b


func _click(n: Dictionary, again: bool, add: bool, span: bool) -> void:
	var meta := str(n["meta"])
	if n["kind"] != "page":
		if again:
			return
		var at := _path_of(n["item"], _root()) if is_instance_valid(n["item"]) else []
		if at == path:                         # its column is open already
			at.pop_back()
		go_to(at)
		return
	if add or span:
		_pick(meta, span)
		return
	if not _picked.is_empty():
		_picked.clear()
		_restyle()
	_anchor = meta
	if again and int(n["count"]) > 0:
		_enter(n)
	else:
		_list.click_page(meta)


## ⌘ click: one more / less; Shift: all from the last one clicked to this one.
func _pick(id: String, span: bool) -> void:
	if _picked.is_empty() and not _anchor.is_empty() and _sees(_anchor):
		_picked.append(_anchor)
	var ids: Array = []
	for l: Level in _levels:
		var here: Array = l.nodes.filter(func(n: Dictionary) -> bool: return n["kind"] == "page").map(func(n: Dictionary) -> String: return str(n["meta"]))
		if here.has(id):
			ids = here
	var a := ids.find(_anchor)
	if span and a >= 0:
		var z := ids.find(id)
		for i in range(mini(a, z), maxi(a, z) + 1):
			if not _picked.has(ids[i]):
				_picked.append(ids[i])
	elif _picked.has(id):
		_picked.erase(id)
	else:
		_picked.append(id)
	if not span:
		_anchor = id
	_restyle()


func _heat(b: Button) -> void:
	if _hot != b:
		_hot = b
		_restyle()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and _hot != null:
		_heat(null)


## Marks: the entry on the right, the picked ones, the open column's row, the target of a drag.
func _restyle() -> void:
	for l: Level in _levels:
		l.style = _style
		for c: Node in l.box.get_children():
			if c is Button:
				_style(c as Button)


func _style(b: Button) -> void:
	var meta := str(b.get_meta("meta", ""))
	var on := meta == _marked or _picked.has(meta) or b == _hot
	var open := mode == "columns" and path.has(meta)
	for s: String in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(UI.s(8))
		sb.bg_color = Color(AppTheme.ACCENT, 0.2) if on else (Color(AppTheme.TEXT, 0.1) if open else Color.TRANSPARENT)
		if s == "focus":
			sb.bg_color = Color.TRANSPARENT
			sb.set_border_width_all(UI.s(1))
			sb.border_color = Color(AppTheme.ACCENT, 0.6)
		elif s != "normal" and not on:
			sb.bg_color = Color(AppTheme.TEXT, 0.07 if s == "hover" else 0.13)
		if on:
			sb.set_border_width_all(UI.s(1))
			sb.border_color = Color(AppTheme.ACCENT, 0.7)
		b.add_theme_stylebox_override(s, sb)


# ================================================================ parts

## One level: its tiles / rows in a scroll, made as far as they are seen.
class Level extends ScrollContainer:
	signal grown

	var nodes: Array = []
	var key := ""
	var tiles := true
	var make: Callable
	var style := Callable()
	var made := 0
	var box: Container
	var _back := 0

	func start(at: Array) -> void:
		SoftEdge.on(self)
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box = UI.flow([], GAP) if tiles else UI.vbox([], 1)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(box)
		more(maxi(CHUNK, int(at[0])))
		_back = int(at[1])
		resized.connect(_fit)
		get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _near_end())
		get_v_scroll_bar().changed.connect(_near_end)

	func _ready() -> void:
		_fit()
		if _back > 0:
			await get_tree().process_frame
			scroll_vertical = _back

	func more(n: int) -> void:
		for i in range(made, mini(nodes.size(), made + n)):
			var b: Button = make.call(nodes[i])
			box.add_child(b)
			if style.is_valid():
				style.call(b)
			made = i + 1

	func _near_end() -> void:
		var bar := get_v_scroll_bar()
		if made < nodes.size() and bar.value + bar.page > bar.max_value - UI.s(300) and bar.page > 0.0:
			_grow.call_deferred()

	func _grow() -> void:
		var had := made
		more(CHUNK)
		if made > had:
			_fit()
			grown.emit()

	## The tiles share the width.
	func _fit() -> void:
		if not tiles or size.x < 10.0:
			return
		var gap := float(UI.s(GAP))
		var w := size.x - UI.s(14)             # the scroll bar
		var cols := maxi(1, int((w + gap) / (UI.s(TILE_W) + gap)))
		var tw := floorf((w - gap * (cols - 1)) / cols)
		for c: Node in box.get_children():
			if c is Button:
				(c as Button).custom_minimum_size.x = tw

	func reveal(id: String) -> void:
		for i in nodes.size():
			if str(nodes[i]["meta"]) == id:
				if i >= made:
					more(i - made + 1)
					_fit()
				if is_inside_tree():
					await get_tree().process_frame
					await get_tree().process_frame
				if is_instance_valid(self) and i < box.get_child_count():
					ensure_control_visible(box.get_child(i) as Control)
				return


## A folder with the first entries it holds.
class FolderPic extends Control:
	var color := Color.WHITE
	var symbol: Texture2D
	var symbol_name := "folder"

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED or what == NOTIFICATION_ENTER_TREE:
			var r := _body()
			var gap := float(UI.s(4))
			var n := get_child_count()
			var cols := 1 if n < 2 else 2
			var lines := 1 if n < 3 else 2
			var h := minf((r.size.y - UI.s(12) - gap * (lines - 1)) / lines, UI.s(38))
			var w := minf((r.size.x - UI.s(14) - gap * (cols - 1)) / cols, h * 1.5)
			var from := r.get_center() - Vector2(w * cols + gap * (cols - 1), h * lines + gap * (lines - 1)) * 0.5
			for i in n:
				var c := get_child(i) as Control
				c.custom_minimum_size = Vector2.ZERO
				c.position = (from + Vector2((i % 2) * (w + gap), int(i / 2.0) * (h + gap))).round()
				c.size = Vector2(w, h).round()

	func _body() -> Rect2:
		var w := minf(size.x, UI.s(112))
		var top := float(UI.s(16))
		return Rect2((size.x - w) * 0.5, top, w, size.y - top)

	func _draw() -> void:
		var r := _body()
		var tab := StyleBoxFlat.new()
		tab.bg_color = AppTheme.SURFACE2.lerp(color, 0.55)
		tab.corner_radius_top_left = UI.s(6)
		tab.corner_radius_top_right = UI.s(6)
		draw_style_box(tab, Rect2(r.position - Vector2(0, UI.s(9)), Vector2(r.size.x * 0.44, UI.s(20))))
		var body := StyleBoxFlat.new()
		body.bg_color = AppTheme.SURFACE2.lerp(color, 0.32)
		body.set_corner_radius_all(UI.s(7))
		body.corner_radius_top_left = 0
		body.border_width_top = UI.s(1)
		body.border_color = AppTheme.SURFACE2.lerp(color, 0.7)
		draw_style_box(body, r)
		if get_child_count() == 0:              # empty: its symbol, faint
			var big := UI.icon(symbol_name, 28, color)
			draw_texture(big, (r.get_center() - big.get_size() * 0.5).round(), Color(1, 1, 1, 0.5))
		elif symbol != null:
			draw_texture(symbol, Vector2(r.end.x - symbol.get_width() - UI.s(2), r.position.y - symbol.get_height() + UI.s(1)).round())
