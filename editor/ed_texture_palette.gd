class_name EdTexturePalette
extends VBoxContainer
## Compact, fast texture chooser for the drawing tools: the textures of the app (assets/textures) of the
## given MapTextures categories plus the library images of the given library categories, in ONE
## ItemList (no control per entry). Thumbnails of library images are requested lazily in batches,
## built-in previews are generated once on a worker thread and shared by every palette.
##
##   var pal := EdTexturePalette.create(["path", "wall"], ["path", "wall"], src, func(s): ...)
##   picked(src): {"asset_id": id}  or  {"asset_id": "", "builtin": key}  — merge it into the item.
##
## The user's own library folders (LibFolderButton) narrow the library pictures down ("Stone" while painting); the folder stays
## chosen per kind of textures, also after another tool was used.
##
## `EdTexturePalette.remember(tool_id, src)` / `recall(tool_id, fallback)` keep the last used
## texture per tool across sessions.

signal picked(src: Dictionary)

const BATCH := 48
const SETTING := "editor_tex_"
const FOLDER_SETTING := "editor_tex_folder"   # {library categories: folder id}

var lib_categories: Array = []
var builtin_categories: Array = []
var allow_none := false
var rows := 2: set = set_rows

var _list: ItemList
var _search: LineEdit
var _folder := ""                  # own folder of the library ("" = all, with the built-in textures)
var _folder_btn: LibFolderButton
var _timer: Timer
var _current: Dictionary = {}
var _gen := 0
var _requested := 0
var _lib_from := 0                 # list index of the first library entry
var _lib_ids := PackedStringArray()
var _text := ""
var _allowed: Dictionary = {}

static var _previews: Dictionary = {}    # builtin key -> ImageTexture (flat colour until generated)
static var _none_tex: Texture2D


static func create(lib_cats: Array, builtin_cats: Array, current: Dictionary, on_pick: Callable = Callable(), p_allow_none: bool = false) -> EdTexturePalette:
	var p := EdTexturePalette.new()
	p.lib_categories = lib_cats
	p.builtin_categories = builtin_cats
	p.allow_none = p_allow_none
	p._current = {"asset_id": str(current.get("asset_id", "")), "builtin": str(current.get("builtin", ""))}
	if on_pick.is_valid():
		p.picked.connect(on_pick)
	return p

# ---------------------------------------------------------------- last used texture per tool

static func remember(tool_id: String, src: Dictionary) -> void:
	App.set_setting(SETTING + tool_id, {"asset_id": str(src.get("asset_id", "")), "builtin": str(src.get("builtin", ""))})


## The remembered texture of a tool ({asset_id, builtin}), `fallback` if none / no longer there.
static func recall(tool_id: String, fallback: Dictionary = {}) -> Dictionary:
	var v: Variant = App.get_setting(SETTING + tool_id, null)
	if v is Dictionary:
		var id := str((v as Dictionary).get("asset_id", ""))
		var key := str((v as Dictionary).get("builtin", ""))
		if not id.is_empty() and not Library.has_item(id):
			id = ""
		if not id.is_empty() or MapTextures.has_builtin(key):
			return {"asset_id": id, "builtin": key if MapTextures.has_builtin(key) else str(fallback.get("builtin", ""))}
	return {"asset_id": str(fallback.get("asset_id", "")), "builtin": str(fallback.get("builtin", ""))}


## Display name of a texture source.
static func source_name(src: Dictionary) -> String:
	var id := str(src.get("asset_id", ""))
	if not id.is_empty():
		var it := Library.get_item(id)
		return str(it.get("name", id)) if not it.is_empty() else I18n.t("(missing in the library)")
	var key := str(src.get("builtin", ""))
	if key.is_empty() or not MapTextures.has_builtin(key):
		return I18n.t("None (transparent)")
	return I18n.t(MapTextures.label(key))


## Shared preview texture of a built-in texture: a flat colour at first, the real pixels arrive
## from a worker thread (every control showing the texture updates by itself).
static func builtin_preview(key: String) -> Texture2D:
	if _previews.has(key):
		return _previews[key]
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(MapTextures.color(key))
	var tex := ImageTexture.create_from_image(img)
	_previews[key] = tex
	if not App.is_headless():
		# tracked task (joined on quit): an un-waited pool task leaks its payload and crashes the
		# engine teardown (review-perf P3 / P4)
		Store.spawn(_preview_task.bind(key), "editor texture preview")
	return tex


static func _preview_task(key: String) -> void:
	var img := MapTextures.preview(key, 96)
	_preview_done.bind(key, img).call_deferred()


static func _preview_done(key: String, img: Image) -> void:
	if img != null and not img.is_empty() and _previews.has(key):
		(_previews[key] as ImageTexture).set_image(img)


static func none_texture() -> Texture2D:
	if _none_tex == null:
		var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		for y in 16:
			for x in 16:
				img.set_pixel(x, y, Color(0.32, 0.32, 0.36) if ((x >> 3) + (y >> 3)) % 2 == 0 else Color(0.2, 0.2, 0.23))
		_none_tex = ImageTexture.create_from_image(img)
	return _none_tex


## Swatch of any source (terrain slot buttons): library thumbnail (async via cb) or built-in preview.
static func swatch(src: Dictionary, cb: Callable) -> Texture2D:
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and Library.has_item(id):
		Library.request_thumbnail(id, _swatch_done.bind(cb), 128)
		return Library.kind_icon(Library.get_item(id))
	var key := str(src.get("builtin", ""))
	if key.is_empty() or not MapTextures.has_builtin(key):
		return none_texture()
	return builtin_preview(key)


static func _swatch_done(tex: Texture2D, cb: Callable) -> void:
	if tex != null and cb.is_valid():
		cb.call(tex)


## Thumbnail callbacks without an owning instance (tools are RefCounted and may be gone when a
## thumbnail arrives): `Library.request_thumbnail(id, EdTexturePalette.icon_to.bind(node, tag))`.
## Sets `icon` (Button) / `texture` (TextureRect) if the node still exists and still carries `tag`
## in its meta "thumb_tag" (pass "" to skip the check).
static func icon_to(tex: Texture2D, node: Variant, tag: String = "") -> void:
	if tex == null or not is_instance_valid(node):
		return
	var n: Object = node
	if not tag.is_empty() and str(n.get_meta("thumb_tag", "")) != tag:
		return
	if n is TextureRect:
		(n as TextureRect).texture = tex
	elif n is Button:
		(n as Button).icon = tex


## Same for an ItemList entry: only if entry `idx` still has the metadata `meta`.
static func icon_to_item(tex: Texture2D, list: Variant, idx: int, meta: String) -> void:
	if tex == null or not is_instance_valid(list):
		return
	var l: ItemList = list
	if idx < l.item_count and str(l.get_item_metadata(idx)) == meta:
		l.set_item_icon(idx, tex)

# ---------------------------------------------------------------- control

func _init() -> void:
	add_theme_constant_override("separation", UI.s(4))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search = UI.search_box(I18n.t("Search textures …"), func(t: String) -> void:
		_text = t
		_timer.start())
	_search.visible = false
	add_child(_search)
	_folder_btn = LibFolderButton.new()
	_folder_btn.picked.connect(set_folder)
	add_child(_folder_btn)
	_list = ItemList.new()
	_list.icon_mode = ItemList.ICON_MODE_TOP
	_list.max_columns = 0
	_list.same_column_width = true
	_list.fixed_column_width = UI.s(66)
	_list.fixed_icon_size = Vector2i(UI.s(46), UI.s(46))
	_list.icon_scale = 1.0
	_list.max_text_lines = 1
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.add_theme_font_size_override("font_size", UI.s(11))
	_list.add_theme_constant_override("h_separation", UI.s(4))
	_list.add_theme_constant_override("v_separation", UI.s(4))
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.focus_mode = Control.FOCUS_NONE
	LibHover.attach(_list, func(at: Vector2) -> Variant:
		var i := _list.get_item_at_position(at, true)
		return [str(source_at(i).get("asset_id", "")), _list.get_item_icon(i)] if i >= 0 else null)
	_list.item_selected.connect(_on_selected)
	add_child(_list)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.2
	_timer.timeout.connect(refresh)
	add_child(_timer)
	set_rows(rows)


func _ready() -> void:
	_list.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _request_more())
	var kept: Variant = App.get_setting(FOLDER_SETTING, {})
	if kept is Dictionary:
		_folder = str((kept as Dictionary).get("|".join(PackedStringArray(lib_categories)), ""))
	Library.folders.changed.connect(refresh)
	refresh()


func set_rows(n: int) -> void:
	rows = n
	if _list != null:
		_list.custom_minimum_size.y = UI.s(8 + 70 * n)


## Show only the textures of an own folder ("" = all, LibFolders.NONE = those in no folder).
func set_folder(folder: String) -> void:
	_folder = folder
	var kept: Variant = App.get_setting(FOLDER_SETTING, {})
	var all: Dictionary = (kept as Dictionary).duplicate() if kept is Dictionary else {}
	all["|".join(PackedStringArray(lib_categories))] = folder
	App.set_setting(FOLDER_SETTING, all)
	refresh()


func current() -> Dictionary:
	return _current


func set_current(src: Dictionary) -> void:
	_current = {"asset_id": str(src.get("asset_id", "")), "builtin": str(src.get("builtin", ""))}
	_select_current()


func count() -> int:
	return _list.item_count


## Source of a list entry (tests).
func source_at(i: int) -> Dictionary:
	return _list.get_item_metadata(i) if i >= 0 and i < _list.item_count else {}


## Pick an entry programmatically (tests / keyboard): emits picked.
func pick_index(i: int) -> void:
	if i >= 0 and i < _list.item_count:
		_list.select(i)
		_on_selected(i)


## Temporarily limit the palette to a named collection, independent of the
## remembered folder. Empty filter restores the full folder browser.
func set_subset(subset: Dictionary) -> void:
	_allowed = subset
	if is_inside_tree():
		refresh()


func refresh() -> void:
	_gen += 1
	_requested = 0
	_list.clear()
	var words := _text.strip_edges().to_lower()
	var lib_filter := {"kind": "image", "category": lib_categories}
	if not _allowed.is_empty():
		_folder_btn.hide()
		lib_filter.ids = _allowed.ids
	elif lib_categories.is_empty():
		_folder = ""
	else:
		_folder = LibFolderButton.usable(lib_filter, _folder)
		_folder_btn.show_for(lib_filter, _folder)
	if allow_none and words.is_empty():
		var n := _list.add_item(I18n.t("None"), none_texture())
		_list.set_item_metadata(n, {"asset_id": "", "builtin": ""})
		_list.set_item_tooltip(n, I18n.t("None (transparent)"))
	for cat: String in builtin_categories if _folder.is_empty() or not _allowed.is_empty() else []:      # the built-in ones lie in no folder of the user
		for key in MapTextures.keys(cat):
			if not _allowed.is_empty() and not _allowed.builtins.has(key):
				continue
			var label := I18n.t(MapTextures.label(key))
			if not words.is_empty() and not label.to_lower().contains(words):
				continue
			var i := _list.add_item(label, builtin_preview(key))
			_list.set_item_metadata(i, {"asset_id": "", "builtin": key})
			_list.set_item_tooltip(i, label + "  ·  " + I18n.t("built-in"))
	_lib_from = _list.item_count
	_lib_ids = PackedStringArray()
	if not lib_categories.is_empty():
		var f := lib_filter.merged({"limit": 2000, "folder": _folder if _allowed.is_empty() else ""})
		if not words.is_empty():
			f["text"] = words
		_lib_ids = Library.query_ids(f)
		for id in _lib_ids:
			var it := Library.get_item(id)
			var i2 := _list.add_item(str(it.get("name", id)), Library.kind_icon(it))
			_list.set_item_metadata(i2, {"asset_id": id})
			_list.set_item_tooltip(i2, str(it.get("name", id)))
	_search.visible = _list.item_count > 10 or not words.is_empty() or not _folder.is_empty()
	_select_current()
	_request_more()


func _select_current() -> void:
	if _list == null:
		return
	_list.deselect_all()
	var id := str(_current.get("asset_id", ""))
	var key := str(_current.get("builtin", ""))
	for i in _list.item_count:
		var m: Dictionary = _list.get_item_metadata(i)
		var hit := (str(m.get("asset_id", "")) == id) if not id.is_empty() else (str(m.get("asset_id", "")).is_empty() and str(m.get("builtin", "")) == key)
		if hit:
			_list.select(i, true)
			if is_inside_tree():
				_list.ensure_current_is_visible.call_deferred()
			return


## Thumbnails for the next batch of library entries (first batch at once, more while scrolling).
func _request_more() -> void:
	if _lib_ids.is_empty() or _requested >= _lib_ids.size():
		return
	var sb := _list.get_v_scroll_bar()
	var want := BATCH
	if sb.max_value > sb.page and sb.page > 0.0:
		want = int(ceil((sb.value + sb.page * 2.0) / sb.max_value * _lib_ids.size())) + BATCH / 2
	want = mini(want, _lib_ids.size())
	var gen := _gen
	while _requested < want:
		var idx := _lib_from + _requested
		var id := _lib_ids[_requested]
		_requested += 1
		Library.request_thumbnail(id, _on_thumb.bind(idx, gen), 128)


## Bound method (not a lambda): the Callable becomes invalid when the palette is freed.
func _on_thumb(tex: Texture2D, idx: int, gen: int) -> void:
	if gen == _gen and tex != null and idx < _list.item_count:
		_list.set_item_icon(idx, tex)


func _on_selected(i: int) -> void:
	var m: Dictionary = _list.get_item_metadata(i)
	var src := m.duplicate()
	var id := str(src.get("asset_id", ""))
	_current["asset_id"] = id
	if src.has("builtin"):
		_current["builtin"] = str(src["builtin"])
	picked.emit(src)
