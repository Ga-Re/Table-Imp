class_name MarketGallery
extends VBoxContainer
## Browser for a Piwigo gallery source (Forgotten Adventures Live Gallery) inside the market view:
## album tree (loaded level by level, cached), image grid (ItemList: virtualised, lazy cached
## thumbnails), gallery-wide search, multi-selection (Cmd/Shift-click, "Select" mode for touch
## pads, "Select all" loads the rest of the album politely) and "Download selected": one album
## package per album -> one group in the Downloads tab and one library collection
## "<author> – <album>", every image with provenance, licence and import hints.
##
## The market view embeds it while such a source is selected: the view's search field calls
## set_query(), a single selected image is shown in the view's detail pane (signal
## image_focused), the view's "Download" of that image calls download_images().

signal image_focused(pkg: Dictionary)        # exactly one image selected ({} = none / several)
signal status_changed(text: String)

const THUMB_PX := 80
const COL_W := 100
const TREE_W := 180
const SELECT_ALL_CONFIRM := 200
const MAX_LOADED := 3000
## Album names looked up per download (newest images / search results only know album ids); the
## rest goes into the "Live Gallery" collection. One cached request per album, ≤ 1 per second.
const MAX_RESOLVE := 60

var source: Dictionary = {}

var _tree: Tree
var _tree_box: Control
var _tree_toggle: Button
var _list: ItemList
var _crumb: Label
var _sub_toggle: CheckButton
var _select_mode: Button
var _sel_label: Label
var _dl_btn: Button
var _all_btn: Button
var _clear_btn: Button
var _more: Button
var _status: Label
var _empty: Control
var _thumb_timer: Timer
var _sel_timer: Timer
var _mark_timer: Timer
var _placeholder: Texture2D

var _album: Dictionary = {}           # current album ({} = newest images of the gallery)
var _query := ""
var _include_sub := false
var _items: Array[Dictionary] = []    # image packages shown in the grid (in order)
var _index: Dictionary = {}           # package id -> row
var _picked: Dictionary = {}          # package id -> image package (kept across albums)
var _page := 0
var _total := 0
var _has_more := false
var _loading := false
var _gen := 0
var _error := ""
var _thumb_asked: Dictionary = {}     # package id -> true
var _installed: Dictionary = {}       # file key -> package id (gallery-wide)
var _albums: Dictionary = {}          # album id -> album dict (every album seen)
var _syncing := false
var _focused_id := ""
var _resolved: Dictionary = {}        # album id -> {id, name, path_ids, path_names} ({} = lookup failed)
var _resolving := false
## API access (tests may replace it): func(source, op, args, ttl) -> {data, error, text}
var api: Callable = MarketListing.piwigo_call


static func create(src: Dictionary) -> MarketGallery:
	var g := MarketGallery.new()
	g.source = src
	return g


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(8))
	_placeholder = UI.icon("image", THUMB_PX, AppTheme.FAINT)
	_thumb_timer = _timer(0.08, _request_visible_thumbs)
	_sel_timer = _timer(0.03, _selection_changed)
	_mark_timer = _timer(0.3, _refresh_installed)
	_build()
	Downloads.installed_changed.connect(_on_installed_changed)     # a method: disconnected when freed
	_load_roots()
	_open_album({})


func _on_installed_changed(_pid: String) -> void:
	_mark_timer.start()


func _timer(wait: float, cb: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = wait
	t.timeout.connect(cb)
	add_child(t)
	return t


func _build() -> void:
	# ---- row 1: albums toggle, breadcrumb, sub-albums
	_tree_toggle = UI.icon_button("panel-left", tr("Show / hide the albums"), _toggle_tree, 16)
	_crumb = UI.label("", "")
	_crumb.clip_text = true
	_crumb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_crumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED        # album names
	_sub_toggle = MarketUi.toggle(tr("Include sub-albums"), false, func(on: bool) -> void:
		_include_sub = on
		if not _album.is_empty():
			_reload())
	_sub_toggle.tooltip_text = tr("Also show the images of all albums inside this one")
	var open_btn := UI.icon_button("external-link", tr("Open in browser"), _open_in_browser, 16)
	var row1 := UI.hbox([_tree_toggle, _crumb, _sub_toggle, open_btn], 8)

	# ---- row 2: selection tools (wrap in narrow windows)
	_select_mode = UI.button(tr("Select"), "mouse-pointer-2", Callable(), "Chip",
		tr("Click toggles images without ⌘ / Shift (for touch pads)"))
	_select_mode.toggle_mode = true
	_all_btn = UI.button(tr("Select all"), "check-check" if UI.has_icon("check-check") else "check", _select_all, "", tr("Select every image of this album or search (loads the remaining pages)"))
	_clear_btn = UI.button(tr("Clear"), "x", _clear_selection, "Flat", tr("Clear the selection"))
	_sel_label = UI.muted("")
	_sel_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_dl_btn = UI.primary(tr("Download selected (%d)") % 0, "download", _download_picked)
	var row2 := UI.flow([_select_mode, _all_btn, _clear_btn, _sel_label, _dl_btn], 8)
	for c in row2.get_children():
		(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER

	# ---- body: album tree | image grid
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.select_mode = Tree.SELECT_SINGLE
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED         # album names
	_tree.item_collapsed.connect(_on_tree_collapsed)
	_tree.item_selected.connect(_on_tree_selected)
	_tree.create_item()
	var tree_panel := UI.panel(_tree, "Inset")
	tree_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree_box = UI.margin(tree_panel, 0)
	_tree_box.add_theme_constant_override("margin_right", UI.s(8))
	_tree_box.custom_minimum_size.x = UI.s(TREE_W)
	_tree_box.size_flags_vertical = Control.SIZE_EXPAND_FILL

	_list = ItemList.new()
	_list.select_mode = ItemList.SELECT_MULTI
	_list.max_columns = 0
	_list.icon_mode = ItemList.ICON_MODE_TOP
	_list.same_column_width = true
	_list.fixed_column_width = UI.s(COL_W)
	_list.fixed_icon_size = Vector2i(UI.s(THUMB_PX), UI.s(THUMB_PX))
	_list.max_text_lines = 1          # long FA names end in "…", the tooltip has the whole name
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED         # file names
	_list.allow_reselect = true
	_list.multi_selected.connect(func(_i: int, _on: bool) -> void:
		if not _syncing:
			_sel_timer.start())
	LibHover.attach(_list, func(at: Vector2) -> Variant:
		var i := _list.get_item_at_position(at, true)
		return _list.get_item_icon(i) if i >= 0 and _list.get_item_icon(i) != _placeholder else null)
	_list.gui_input.connect(_on_list_input)
	_list.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void:
		_thumb_timer.start()
		_maybe_autoload())
	_list.resized.connect(func() -> void: _thumb_timer.start())
	_empty = UI.empty_state("image", "", "")
	_empty.visible = false
	_empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var grid_stack := UI.vbox([_list, _empty], 0)
	grid_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := UI.hbox([_tree_box, grid_stack], 0)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# ---- footer
	_status = UI.muted("")
	_status.clip_text = true
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_more = UI.button(tr("Load more"), "chevron-down", _load_next)
	var foot := UI.hbox([_status, _more], 8)
	add_child(row1)
	add_child(row2)
	add_child(body)
	add_child(foot)
	_update_selection_ui()


func _toggle_tree() -> void:
	var show := not (_tree_box.visible and _tree_box.custom_minimum_size.x > 0.0)
	UI.slide(_tree_box, show, TREE_W + 8)
	_thumb_timer.start()

# ================================================================ albums

func _root_ids() -> Array:
	var out: Array = []
	for r: Variant in source.get("root_albums", []):
		out.append(int(MarketPath.to_number(r)))
	return out


func _load_roots() -> void:
	var root := _tree.get_root()
	var newest := _tree.create_item(root)
	newest.set_text(0, tr("Newest images"))
	newest.set_icon(0, UI.icon("sparkles" if UI.has_icon("sparkles") else "clock", 14, AppTheme.MUTED))
	newest.set_metadata(0, {})
	# highlight only: _ready opens the newest images itself (selecting with signals would start a
	# second load of the same view)
	_tree.set_block_signals(true)
	newest.select(0)
	_tree.set_block_signals(false)
	_fetch_roots()


func _retry_roots(it: TreeItem) -> void:
	if is_instance_valid(it):
		it.free()
	_fetch_roots()


func _fetch_roots() -> void:
	var root := _tree.get_root()
	var res: Dictionary = await api.call(source, "albums", {"cat_id": 0}, MarketPiwigo.ALBUM_TTL)
	if not is_instance_valid(self):
		return
	if not str(res["error"]).is_empty():
		# the grid shows its own error; the tree offers to try again
		var retry := _tree.create_item(root)
		retry.set_text(0, tr("Albums unavailable – click to retry"))
		retry.set_tooltip_text(0, str(res["error"]))
		retry.set_icon(0, UI.icon("rotate-cw", 14, AppTheme.WARNING))
		retry.set_metadata(0, {"retry_roots": true})
		return
	var roots := _root_ids()
	for a: Dictionary in MarketPiwigo.parse_albums(res["data"]):
		if not roots.is_empty() and not roots.has(int(a["id"])):
			continue
		_add_album_item(root, a)


func _add_album_item(parent: TreeItem, a: Dictionary) -> TreeItem:
	_albums[int(a["id"])] = a
	var it := _tree.create_item(parent)
	var name := str(a["name"])
	if name.begins_with("FA "):
		name = name.substr(3)
	it.set_text(0, "%s (%d)" % [name, int(a["count"])])
	it.set_tooltip_text(0, "%s – %s" % [str(a["name"]), tr("%d images") % int(a["count"])])
	it.set_metadata(0, a)
	if int(a["children"]) > 0:
		var dummy := _tree.create_item(it)
		dummy.set_text(0, tr("Loading …"))
		dummy.set_metadata(0, {"dummy": true})
		it.collapsed = true
	return it


func _on_tree_collapsed(item: TreeItem) -> void:
	if item.collapsed:
		return
	var first := item.get_first_child()
	if first == null or not (first.get_metadata(0) is Dictionary) or not bool((first.get_metadata(0) as Dictionary).get("dummy", false)):
		return
	if bool((first.get_metadata(0) as Dictionary).get("loading", false)):
		return                                  # closed and opened again while the answer is on its way
	first.set_metadata(0, {"dummy": true, "loading": true})
	var a: Dictionary = item.get_metadata(0)
	# a click on the arrow arrives INSIDE the tree's mouse handling, where it refuses new items – and a
	# cached answer returns at once, still inside that click. So always leave the click first.
	await get_tree().process_frame
	if not is_instance_valid(self) or not is_instance_valid(item):
		return
	var res: Dictionary = await api.call(source, "albums", {"cat_id": int(a["id"])}, MarketPiwigo.ALBUM_TTL)
	if not is_instance_valid(self) or not is_instance_valid(item):
		return
	if not str(res["error"]).is_empty():
		# keep the placeholder and close the album: opening it again tries again
		if is_instance_valid(first):
			first.set_metadata(0, {"dummy": true})
		item.collapsed = true
		App.toast(str(res["error"]), "warning")
		return
	if is_instance_valid(first):
		first.free()
	for c: Dictionary in MarketPiwigo.parse_albums(res["data"], int(a["id"])):
		# only direct children (path = the album's path + own id)
		var cp: PackedStringArray = c["path_ids"]
		var ap: PackedStringArray = a["path_ids"]
		if cp.size() == ap.size() + 1 and cp.slice(0, ap.size()) == ap:
			_add_album_item(item, c)


func _on_tree_selected() -> void:
	var it := _tree.get_selected()
	if it == null:
		return
	var meta: Variant = it.get_metadata(0)
	if not (meta is Dictionary) or bool((meta as Dictionary).get("dummy", false)):
		return
	if bool((meta as Dictionary).get("retry_roots", false)):
		_retry_roots.call_deferred(it)          # never free a TreeItem inside its own signal
		return
	_open_album(meta)


## Show an album ({} = the newest images of the whole gallery).
func open_album(a: Dictionary) -> void:
	_open_album(a)


func _open_album(a: Dictionary) -> void:
	_album = a
	_query = ""
	_reload()


## Gallery-wide search (the API cannot limit a search to an album); "" goes back to the album.
func set_query(q: String) -> void:
	var t := q.strip_edges()
	if t == _query:
		return
	if not t.is_empty() and t.length() < 3:
		return                                 # avoid one-letter requests while typing
	_query = t
	_reload()


func _path_names(a: Dictionary) -> Array:
	var out: Array = []
	for id: String in a.get("path_ids", PackedStringArray()):
		var al: Dictionary = _albums.get(int(id), {})
		if not al.is_empty():
			out.append(str(al["name"]))
	return out


func _reload() -> void:
	_gen += 1
	# a page of the previous view may still be on its way: its answer is dropped by the
	# generation check in _load_next, so this view may start its own request right away
	_loading = false
	_items.clear()
	_index.clear()
	_thumb_asked.clear()
	_list.clear()
	_page = 0
	_total = 0
	_has_more = false
	_error = ""
	_update_crumb()
	_load_next()


func _update_crumb() -> void:
	if not _query.is_empty():
		_crumb.text = tr("Search: “%s” (whole gallery)") % _query
	elif _album.is_empty():
		_crumb.text = tr("Newest images")
	else:
		var names := _path_names(_album)
		for i in names.size():
			if str(names[i]).begins_with("FA "):
				names[i] = str(names[i]).substr(3)
		_crumb.text = " › ".join(PackedStringArray(names)) if not names.is_empty() else str(_album.get("name", ""))
	_crumb.tooltip_text = _crumb.text
	_sub_toggle.disabled = not _query.is_empty() or _album.is_empty()


func _request_args() -> Array:
	var per_page := int(source.get("per_page", MarketPiwigo.PER_PAGE))
	if not _query.is_empty():
		return ["search", {"query": _query, "page": _page + 1, "per_page": per_page}, MarketPiwigo.SEARCH_TTL]
	if _album.is_empty():
		var roots := _root_ids()
		return ["images", {"cat_id": int(roots[0]) if not roots.is_empty() else 0, "recursive": true, "order": "date_available DESC",
			"page": _page + 1, "per_page": per_page}, MarketPiwigo.IMAGES_TTL]
	return ["images", {"cat_id": int(_album["id"]), "recursive": _include_sub, "page": _page + 1, "per_page": per_page}, MarketPiwigo.IMAGES_TTL]


func _album_ctx() -> Dictionary:
	if _album.is_empty() or not _query.is_empty():
		return {}
	# images of sub-albums are grouped under the browsed album (one collection per download)
	return {"album": {"id": int(_album["id"]), "name": str(_album["name"]),
		"path_ids": _album["path_ids"], "path_names": _path_names(_album)}}


func _load_next() -> void:
	if _loading:
		return
	if _page > 0 and not _has_more:
		return
	_loading = true
	_error = ""
	var gen := _gen
	_update_status()
	var args := _request_args()
	var res: Dictionary = await api.call(source, str(args[0]), args[1], int(args[2]))
	if not is_instance_valid(self) or gen != _gen:
		return                    # a newer view replaced this one (and reset _loading)
	_loading = false
	if not str(res["error"]).is_empty():
		_error = str(res["error"])
		_update_status()
		return
	add_page(str(res["text"]))


## Add one fetched page of images (API answer text) to the grid.
func add_page(text: String) -> void:
	var parsed := MarketPiwigo.parse_images(source, text, _album_ctx())
	_error = str(parsed["error"])
	_page = maxi(_page + 1, int(parsed["page"]))
	_total = int(parsed["total"])
	if _installed.is_empty():
		_installed = Downloads.installed_file_keys(str(source.get("id", "")))
	_syncing = true
	for p: Dictionary in parsed["packages"]:
		var id := str(p["id"])
		if _index.has(id):
			continue
		# the album of a sub-album image: give it the browsed album's tags / name
		if int(p.get("album_id", 0)) > 0 and _albums.has(int(p["album_id"])):
			p["album_name"] = str(_albums[int(p["album_id"])]["name"])
		var row := _list.add_item(_item_text(p), _placeholder)
		_list.set_item_tooltip(row, _item_tooltip(p))
		_list.set_item_metadata(row, id)
		_items.append(p)
		_index[id] = row
		_mark_row(row, p)
		if _picked.has(id):
			_list.select(row, false)
	_syncing = false
	_has_more = bool(parsed["has_more"]) and _items.size() < MAX_LOADED
	_update_status()
	_update_selection_ui()
	_thumb_timer.start()


func _item_text(p: Dictionary) -> String:
	return str(p.get("title", ""))


func _item_tooltip(p: Dictionary) -> String:
	var d: Dictionary = (p.get("download_urls", []) as Array)[0] if not (p.get("download_urls", []) as Array).is_empty() else {}
	var lines := PackedStringArray([str(p.get("title", "")), str(d.get("filename", "")), str(d.get("description", ""))])
	if _is_installed(p):
		lines.append(tr("Installed"))
	return "\n".join(lines)


func _is_installed(p: Dictionary) -> bool:
	for d: Dictionary in p.get("download_urls", []):
		if _installed.has(MarketPkg.file_key(d)):
			return true
	return Downloads.is_installed(str(p.get("id", "")))


func _mark_row(row: int, p: Dictionary) -> void:
	var inst := _is_installed(p)
	_list.set_item_text(row, ("✓ " if inst else "") + _item_text(p))
	if inst:
		_list.set_item_custom_fg_color(row, AppTheme.SUCCESS.lightened(0.2))
	else:
		_list.set_item_custom_fg_color(row, Color())


func _refresh_installed() -> void:
	_installed = Downloads.installed_file_keys(str(source.get("id", "")))
	for i in _items.size():
		_mark_row(i, _items[i])
		_list.set_item_tooltip(i, _item_tooltip(_items[i]))


func _update_status() -> void:
	var t := ""
	if not _error.is_empty():
		t = _error
	elif _loading and _items.is_empty():
		t = tr("Loading …")
	elif _total > 0:
		t = tr("%d of %d images") % [_items.size(), _total]
	elif not _loading:
		t = tr("No images")
	if _loading and not _items.is_empty():
		t += " · " + tr("Loading …")
	_status.text = t
	_status.tooltip_text = t
	_status.add_theme_color_override("font_color", AppTheme.WARNING if not _error.is_empty() else AppTheme.MUTED)
	_more.visible = _has_more
	_more.disabled = _loading
	_more.text = tr("Loading …") if _loading else tr("Load more (%d more)") % maxi(0, _total - _items.size())
	var show_empty := _items.is_empty() and not _loading
	_empty.visible = show_empty
	_list.visible = not show_empty
	if show_empty:
		UI.clear(_empty)
		var es: Control
		if not _error.is_empty():
			es = UI.empty_state("triangle-alert", tr("Gallery unreachable"), _error, tr("Try again"), _retry)
			for b in es.find_children("*", "Button", true, false):
				(b as Button).icon = UI.icon("rotate-cw", 16)
		elif not _query.is_empty():
			es = UI.empty_state("search", tr("Nothing found"), tr("The search covers the whole gallery: words must all appear (file:Barrel* searches file names)."))
		elif not _album.is_empty() and int(_album.get("own", 0)) == 0 and not _include_sub:
			es = UI.empty_state("folder", tr("This album only contains sub-albums"), tr("Open a sub-album on the left or switch on “Include sub-albums”."))
		else:
			es = UI.empty_state("image", tr("No images"), "")
		_empty.add_child(UI.full_rect(es))
	# the market view shows this next to its search field: keep it short (the full error is below)
	status_changed.emit(tr("Gallery unreachable") if not _error.is_empty() else t)


func _retry() -> void:
	if _page == 0:
		_reload()
	else:
		_load_next()


## Automatically load the next page when the grid is scrolled to its end.
func _maybe_autoload() -> void:
	if not _has_more or _loading:
		return
	var sb := _list.get_v_scroll_bar()
	if sb.max_value - (sb.value + sb.page) < UI.s(200):
		_load_next()

# ================================================================ thumbnails

## Requests the thumbnails of the rows that are (nearly) visible; cached on disk forever (the
## square derivatives are static files whose path contains the image's MD5).
func _request_visible_thumbs() -> void:
	if not is_visible_in_tree() or _items.is_empty():
		return
	var scroll := _list.get_v_scroll_bar().value
	var view := Rect2(Vector2(0, scroll - UI.s(260)), Vector2(_list.size.x, _list.size.y + UI.s(520)))
	var gen := _gen
	var any_rect := false
	for i in _items.size():
		var r := _list.get_item_rect(i)
		if r.size.y > 0.0:
			any_rect = true
		var visible_row := view.intersects(r) if any_rect else i < 60
		if not visible_row:
			continue
		var p: Dictionary = _items[i]
		var id := str(p["id"])
		if _thumb_asked.has(id):
			continue
		var url := str(p.get("thumbnail_url", ""))
		if url.is_empty():
			continue
		_thumb_asked[id] = true
		# a bound method (not a lambda): it is dropped when the panel is closed before the answer
		MarketThumbs.request(url, _on_thumb.bind(gen, id))


func _on_thumb(tex: Texture2D, gen: int, id: String) -> void:
	if tex == null and gen == _gen:
		_thumb_asked.erase(id)               # asked for again when its row is looked at
	if tex == null or gen != _gen or not _index.has(id):
		return
	_list.set_item_icon(int(_index[id]), tex)

# ================================================================ selection

func _on_list_input(e: InputEvent) -> void:
	if not _select_mode.button_pressed:
		return
	var mb := e as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT or mb.shift_pressed or mb.meta_pressed or mb.ctrl_pressed:
		return
	var i := _list.get_item_at_position(mb.position, true)
	if i < 0:
		return
	# "Select" mode: a plain click toggles the image (no modifier keys needed)
	if _list.is_selected(i):
		_list.deselect(i)
	else:
		_list.select(i, false)
	_list.accept_event()
	_sel_timer.start()


func _selection_changed() -> void:
	# the grid shows the current album: sync its rows into the album-spanning selection
	for i in _items.size():
		var id := str(_items[i]["id"])
		if _list.is_selected(i):
			_picked[id] = _items[i]
		else:
			_picked.erase(id)
	_update_selection_ui()


func _update_selection_ui() -> void:
	var n := _picked.size()
	_dl_btn.text = tr("Download selected (%d)") % n
	_dl_btn.disabled = n == 0 or _resolving
	_clear_btn.visible = n > 0
	var outside := 0
	for id: String in _picked:
		if not _index.has(id):
			outside += 1
	_sel_label.text = (tr("1 image selected") if n == 1 else tr("%d images selected") % n) if n > 0 else ""
	if outside > 0:
		_sel_label.text += " " + tr("(%d in other albums)") % outside
	_sel_label.visible = n > 0
	var focus: Dictionary = _picked.values()[0] if n == 1 else {}
	var fid := str(focus.get("id", ""))
	if fid != _focused_id:
		_focused_id = fid
		image_focused.emit(focus)


## Ids of the selected images (all albums).
func picked_ids() -> PackedStringArray:
	return PackedStringArray(_picked.keys())


func select_rows(rows: Array, add: bool = false) -> void:
	_syncing = true
	if not add:
		_list.deselect_all()
	for r: Variant in rows:
		if int(r) >= 0 and int(r) < _list.item_count:
			_list.select(int(r), false)
	_syncing = false
	_selection_changed()


func _clear_selection() -> void:
	_syncing = true
	_list.deselect_all()
	_syncing = false
	_picked.clear()
	_update_selection_ui()


## Select every image of the album / search: loads the remaining pages first (Http keeps at most
## one request per second for the gallery host), asks before more than SELECT_ALL_CONFIRM images.
func _select_all() -> void:
	var rest := maxi(0, mini(_total, MAX_LOADED) - _items.size())
	if not _has_more or rest == 0:
		select_rows(range(_items.size()), true)
		_report_select_all()
		return
	var go := func() -> void: _load_all_then_select()
	if _total > SELECT_ALL_CONFIRM:
		UI.confirm(self, tr("Select all"), select_all_prompt(_items.size(), _total), go, tr("Load and select"))
	else:
		go.call()


## Question before "Select all" loads more pages: honest about the MAX_LOADED limit of one view.
func select_all_prompt(loaded: int, total: int) -> String:
	var rest := maxi(0, mini(total, MAX_LOADED) - loaded)
	if total > MAX_LOADED:
		return tr("This view has %d images; at most %d are loaded at once. Load up to %d more images and select them?") % [total, MAX_LOADED, rest]
	return tr("Load %d more images and select them?") % rest


## After "Select all": say so when the view holds more images than could be loaded.
func _report_select_all() -> void:
	if _total > _items.size():
		App.toast(tr("%d of %d images selected – one view loads at most %d images. Open a smaller album to get the rest.") % [_items.size(), _total, MAX_LOADED], "info")


func _load_all_then_select() -> void:
	var gen := _gen
	var guard := 0
	while _has_more and gen == _gen and is_instance_valid(self) and guard < 200:
		guard += 1
		if _loading:
			await get_tree().create_timer(0.1).timeout
			continue
		await _load_next()
		if not _error.is_empty():
			break
	if is_instance_valid(self) and gen == _gen:
		select_rows(range(_items.size()), true)
		_report_select_all()

# ================================================================ downloads

func _download_picked() -> void:
	if _resolving:
		return
	download_images(_picked.values())


## Download images (image packages) into the library: one album package per album (search
## results without a known album share one "Live Gallery" package). Asks for the licence once.
func download_images(images: Array) -> void:
	if images.is_empty():
		return
	var sid := str(source.get("id", ""))
	var ok_map: Variant = App.get_setting("market_license_ok", {})
	if bool(source.get("license_confirm", false)) and not (ok_map is Dictionary and bool((ok_map as Dictionary).get(sid, false))):
		UI.confirm(self, tr("License"), I18n.t(str(source.get("license_notice", ""))), func() -> void:
			var m: Dictionary = (App.get_setting("market_license_ok", {}) as Dictionary).duplicate() if App.get_setting("market_license_ok", {}) is Dictionary else {}
			m[sid] = true
			App.set_setting("market_license_ok", m)
			_enqueue(images), tr("Download"))
		return
	_enqueue(images)


func _enqueue(images: Array) -> PackedStringArray:
	if images.size() > 0:
		await resolve_albums(images)
	if not is_instance_valid(self):
		return PackedStringArray()
	var groups := group_by_album(images)
	var ids := PackedStringArray()
	for key: String in groups:
		var g: Dictionary = groups[key]
		var pkg := MarketPiwigo.album_package(source, key, str(g["label"]), g["images"])
		ids.append_array(Downloads.enqueue_package(pkg, [], true))
	if ids.is_empty():
		App.toast(tr("No download started."), "warning")
	else:
		App.toast(tr("%d image(s) are being downloaded into the library – see the “Downloads” tab.") % ids.size(), "info")
	return ids


## Newest images and search hits only know their album's id: look the albums up (one cached
## request each, at most MAX_RESOLVE per download) and re-file the images under them – album
## name, tags and classification as if the album had been browsed.
func resolve_albums(images: Array) -> void:
	var need: Array = []
	for p: Variant in images:
		if not (p is Dictionary):
			continue
		var pd: Dictionary = p
		var aid := int(pd.get("album_id", 0))
		if aid <= 0 or not str(pd.get("album_name", "")).is_empty():
			continue
		if not _resolved.has(aid) and not need.has(aid):
			var local := _local_album_info(aid)
			if not local.is_empty():
				_resolved[aid] = local
			else:
				need.append(aid)
	if need.size() > MAX_RESOLVE:
		need.resize(MAX_RESOLVE)
	if not need.is_empty():
		_resolving = true
		_dl_btn.disabled = true
		var n := 0
		for aid: int in need:
			n += 1
			_status.text = tr("Looking up album names … (%d/%d)") % [n, need.size()]
			var res: Dictionary = await api.call(source, "album", {"cat_id": aid}, MarketPiwigo.ALBUM_TTL)
			if not is_instance_valid(self):
				return
			var info: Dictionary = {}
			if str(res.get("error", "")).is_empty() and res.get("data") is Dictionary:
				info = MarketPiwigo.parse_album_info(res["data"], aid)
			_resolved[aid] = info
		_resolving = false
		_update_status()
		_update_selection_ui()
	for p: Variant in images:
		if not (p is Dictionary):
			continue
		var pd: Dictionary = p
		var aid := int(pd.get("album_id", 0))
		if aid > 0 and str(pd.get("album_name", "")).is_empty() and not (_resolved.get(aid, {}) as Dictionary).is_empty():
			MarketPiwigo.apply_album(source, pd, _resolved[aid])


## Album info from the tree when the album and all of its parents are loaded there ({} otherwise).
func _local_album_info(aid: int) -> Dictionary:
	if not _albums.has(aid):
		return {}
	var a: Dictionary = _albums[aid]
	var ids: PackedStringArray = a.get("path_ids", PackedStringArray())
	var names: Array = []
	for id in ids:
		if not _albums.has(int(id)):
			return {}
		names.append(str(_albums[int(id)]["name"]))
	return {"id": aid, "name": str(a["name"]), "path_ids": ids, "path_names": names}


## {key ("album:<id>" | "gallery"): {label, images: []}}. Images whose album is unknown (search
## hits, failed lookups) share the "Live Gallery" package – never a bare album number.
func group_by_album(images: Array) -> Dictionary:
	var out := {}
	for p: Variant in images:
		if not (p is Dictionary):
			continue
		var aid := int((p as Dictionary).get("album_id", 0))
		var label := str((p as Dictionary).get("album_name", ""))
		if label.is_empty() and aid > 0:
			if not (_resolved.get(aid, {}) as Dictionary).is_empty():
				label = str(_resolved[aid]["name"])
			elif _albums.has(aid):
				label = str(_albums[aid]["name"])
		var key := "album:%d" % aid if aid > 0 and not label.is_empty() else "gallery"
		if not out.has(key):
			out[key] = {"label": label if key != "gallery" else I18n.t("Live Gallery"), "images": []}
		(out[key]["images"] as Array).append(p)
	return out


func _open_in_browser() -> void:
	var url := str(_album.get("url", "")) if not _album.is_empty() else ""
	if _picked.size() == 1:
		url = str((_picked.values()[0] as Dictionary).get("page_url", url))
	if url.is_empty():
		url = str(source.get("homepage", source.get("url", "")))
	if url.begins_with("http"):
		OS.shell_open(url)


## Test / driver access.
func items() -> Array[Dictionary]:
	return _items


func item_list() -> ItemList:
	return _list


func tree() -> Tree:
	return _tree


## Reload the current album / search (the listing cache answers within its TTL).
func reload() -> void:
	_reload()
