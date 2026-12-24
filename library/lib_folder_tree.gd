class_name LibFolderTree
extends Tree
## The user's own folders (Library.folders) as a tree: one row per group (a category of the library), its folders below it,
## then "In no folder". Used by the rail of the library view (editable: drag and drop, menu, keys) and, for choosing only, by the
## pickers, the folder button of AssetBrowser and the "Move to folder" dialog.
##
##   tree.fill([{key, cat, label, icon, count, filter, hint}, …])     cat "" = a row without folders; filter = count only these items
##   tree.select_at(key, folder)                                 folder: "" = the group itself, a folder id, LibFolders.NONE
##
## Dragged folder: {"type": "library_folder", "id": folder id, "cat": category}. Folder names are user data, never translated.

## The user chose a row (mouse or arrow keys).
signal picked(key: String, folder: String)
## Right click on a row.
signal menu_requested(key: String, folder: String)
## F2 ("rename") / Delete ("delete") on a folder.
signal key_action(action: String, folder: String)
signal items_dropped(ids: Array, folder: String)
signal folder_dropped(folder: String, parent: String)
## A row was unfolded or folded (save `open`).
signal open_changed
## The number of visible rows changed.
signal height_changed

const DRAG_FOLDER := "library_folder"
const STEP := 9.0                     # indentation per level: eight levels fit into the rail with a few letters left

## Unfolded rows: group key with "k:" in front / folder id -> true. New rows start folded.
var open: Dictionary = {}
var editable := false
## Folders without a matching item are left out (pickers).
var hide_empty := false
## This folder and everything below it are left out ("Move folder").
var without := ""
## One group only: it cannot be folded.
var always_open := false
var show_unsorted := true

var _groups: Array = []
var _rows := ""                       # what the rows were built from
var _at := ["", ""]                   # chosen [key, folder]
var _quiet := false
var _refilled := 0                    # how often the rows were built (tests)


func _init() -> void:
	columns = 2
	hide_root = true
	select_mode = Tree.SELECT_ROW
	allow_rmb_select = false
	focus_mode = Control.FOCUS_CLICK
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	scroll_horizontal_enabled = false
	add_theme_constant_override("v_separation", UI.s(1))
	add_theme_constant_override("item_margin", UI.s(STEP))
	add_theme_constant_override("inner_item_margin_right", UI.s(4))
	add_theme_icon_override("arrow", UI.icon("chevron-down", 12, AppTheme.MUTED))            # the engine's own is hardly seen on light designs
	add_theme_icon_override("arrow_collapsed", UI.icon("chevron-right", 12, AppTheme.MUTED))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_column_expand(0, true)
	set_column_clip_content(0, true)
	set_column_expand(1, false)
	item_selected.connect(_on_selected)
	item_collapsed.connect(_on_collapsed)
	gui_input.connect(_on_input)
	set_drag_forwarding(_drag, _can_drop, _drop)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		drop_mode_flags = Tree.DROP_MODE_DISABLED
	elif what == NOTIFICATION_THEME_CHANGED and not _rows.is_empty():
		_rows = ""
		_refill.call_deferred()

# ================================================================ rows

## The groups a filter (Library.query) can show folders of. One category: its folders below "All folders"; several: "All
## folders", then the categories that have some.
static func groups_for(filter: Dictionary) -> Array:
	var cats: Array = []
	for c: String in Library.folders.cats_of_filter(filter):
		if not Library.folders.children(c).is_empty():
			cats.append(c)
	if cats.is_empty():
		return []
	var out: Array = [{"key": "", "cat": str(cats[0]) if cats.size() == 1 else "", "label": I18n.t("All folders"), "icon": "library",
		"count": -1, "filter": filter}]
	if cats.size() > 1:
		for c: String in cats:
			out.append({"key": c, "cat": c, "label": label_of(c), "icon": icon_of(c), "count": -1, "filter": filter, "title": true})
	return out


## English label and icon of a category: those of the library's rail.
const LOOKS := {
	"map": ["Maps", "map"], "map_image": ["Map pictures", "grid-3x3"], "image": ["Images / objects", "image"],
	"surface": ["Terrain & textures", "mountain"], "token": ["Tokens", "circle-dot"], "effect": ["Effects", "sparkles"], "sound": ["Sounds", "volume-2"],
	"light": ["Lights", "lightbulb"], "composite": ["Assets (composite)", "component"], "creature": ["Creatures", "skull"], "handout": ["Handouts", "file-image"],
}


## Colour a folder's symbol is drawn with: its own, on a light or very dark design moved until it is seen (3 : 1).
static func tint(color: Variant, standard: Color) -> Color:
	var c := WikiLook.color_or(color, standard)
	if WikiLook.clean_color(color).is_empty():
		return c
	var to := Color.BLACK if AppLooks.contrast(Color.BLACK, AppTheme.BG) > AppLooks.contrast(Color.WHITE, AppTheme.BG) else Color.WHITE
	for i in 12:
		if AppLooks.contrast(c, AppTheme.BG) >= 3.0:
			break
		c = c.lerp(to, 0.1)
	return c


static func label_of(cat: String) -> String:
	return I18n.t(str(LOOKS[cat][0])) if LOOKS.has(cat) else cat


## A button whose icon has a folder's own colour: light designs would draw every button icon dark. colored false = as the design.
static func keep_icon_color(b: Button, colored: bool) -> void:
	for c: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		if colored:
			b.add_theme_color_override(c, Color.WHITE)
		else:
			b.remove_theme_color_override(c)


static func icon_of(cat: String) -> String:
	return str(LOOKS[cat][1]) if LOOKS.has(cat) else "folder"


## count -1 = no number. title: true = the row only folds, it cannot be chosen. hide_empty: true = as `hide_empty` for this group
## (keep: a folder that is shown nevertheless).
func fill(groups: Array) -> void:
	_groups = groups
	_refill()


func _refill() -> void:
	var rows: Array = []
	for g: Dictionary in _groups:
		var list: Array = []
		var cat := str(g.get("cat", ""))
		if not cat.is_empty() and not Library.folders.children(cat).is_empty():
			var hide: bool = hide_empty or g.get("hide_empty", false) == true
			var out := Library.folders.branch(without) if not without.is_empty() else PackedStringArray()
			for e: Dictionary in Library.folders.tree(cat, g.get("filter", {})):
				if out.has(str(e["id"])):
					continue
				if not hide or int(e["total"]) > 0 or Library.folders.branch(str(e["id"])).has(str(g.get("keep", ""))):
					list.append(e)
		var none := -1
		if show_unsorted and not list.is_empty() and not (hide_empty and _groups.size() > 1):   # several groups: one row for all, below
			none = int(Library.folders.counts(cat, g.get("filter", {})).get("", 0)) if not hide_empty else _unsorted_of(g)
		rows.append([g, list, none])
	if hide_empty and show_unsorted and rows.size() > 1:
		rows.append([{"key": "", "cat": "", "label": "", "icon": ""}, [], _unsorted_of(_groups[0])])
	var sig := var_to_str(rows)
	if sig == _rows:
		_mark()
		return
	_rows = sig
	_refilled += 1
	_build(rows)
	_mark()
	height_changed.emit()


static func _unsorted_of(g: Dictionary) -> int:
	return Library.count((g.get("filter", {}) as Dictionary).merged({"folder": LibFolders.NONE}, true))


func _build(rows: Array) -> void:
	_quiet = true
	var bar := _bar()
	var scroll := bar.value if bar != null else 0.0
	clear()
	var root := create_item()
	var widest := 0
	for r: Array in rows:
		var g: Dictionary = r[0]
		var key := str(g["key"])
		if str(g["label"]).is_empty():
			_none_row(root, key, "", int(r[2]))
			continue
		var top := create_item(root)
		_row(top, str(g["label"]), str(g["icon"]), AppTheme.MUTED, int(g.get("count", -1)), {"key": key, "cat": str(g["cat"]), "folder": ""}, str(g.get("hint", g["label"])))
		widest = maxi(widest, int(g.get("count", -1)))
		if g.get("title", false) == true:
			top.set_selectable(0, false)
			top.set_selectable(1, false)
			top.set_custom_color(0, AppTheme.MUTED)
		var at: Array = [top]             # depth -> parent row
		for e: Dictionary in r[1]:
			var depth := int(e["depth"])
			at.resize(depth + 1)
			while at[depth] == null:      # (cannot happen: parents come first)
				depth -= 1
			var it := create_item(at[depth])
			var fid := str(e["id"])
			var icon := str(e["icon"]) if not str(e["icon"]).is_empty() else "folder"
			_row(it, str(e["name"]), icon, tint(e["color"], AppTheme.MUTED), int(e["total"]), {"key": key, "cat": str(g["cat"]), "folder": fid},
				"%s\n%s" % [Library.folders.path_text(fid), I18n.t("1 entry") if int(e["total"]) == 1 else I18n.t("%d entries") % int(e["total"])])
			it.collapsed = not open.has(fid)
			at.append(it)
		if int(r[2]) >= 0 and not (r[1] as Array).is_empty():
			_none_row(top, key, str(g["cat"]), int(r[2]))
		if always_open and rows.size() == 1:
			top.disable_folding = true
		else:
			top.collapsed = not open.has("k:" + key)
	for r: Array in rows:
		widest = maxi(widest, int(r[2]))
	var font := get_theme_font("font", "Tree")
	if font != null:
		set_column_custom_minimum_width(1, ceili(font.get_string_size(str(maxi(widest, 0)), HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12)).x) + UI.s(12))
	_quiet = false
	if bar != null and scroll > 0.0:
		bar.set_value.call_deferred(scroll)


func _row(it: TreeItem, text: String, icon: String, tint: Color, count: int, meta: Dictionary, tip: String) -> void:
	it.set_text(0, text)
	it.set_text_overrun_behavior(0, TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE)      # without FORCE a short rest gets no "…"
	it.set_icon(0, UI.icon(icon, 16, tint))
	it.set_metadata(0, meta)
	it.set_text(1, str(count) if count >= 0 else "")
	it.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
	it.set_text_overrun_behavior(1, TextServer.OVERRUN_NO_TRIMMING)
	it.set_custom_font_size(1, UI.s(12))
	it.set_custom_color(1, AppTheme.MUTED)
	it.set_tooltip_text(0, tip)
	it.set_tooltip_text(1, tip)


func _none_row(under: TreeItem, key: String, cat: String, count: int) -> void:
	var it := create_item(under)
	_row(it, I18n.t("In no folder"), "inbox", AppTheme.FAINT, count, {"key": key, "cat": cat, "folder": LibFolders.NONE}, I18n.t("Entries that lie in no folder"))
	it.set_custom_color(0, AppTheme.MUTED)


func _bar() -> VScrollBar:
	for c: Node in get_children(true):
		if c is VScrollBar:
			return c
	return null

# ================================================================ choosing

## Mark a row and unfold what is above it (nothing is emitted). false = there is no such row.
func select_at(key: String, folder: String = "", unfold: bool = true) -> bool:
	_at = [key, folder]
	if unfold:
		var was := open.size()
		if not folder.is_empty():
			open["k:" + key] = true
		var up := str(Library.folders.get_folder(folder).get("parent", ""))
		while not up.is_empty():
			open[up] = true
			up = str(Library.folders.get_folder(up).get("parent", ""))
		if open.size() != was:
			open_changed.emit()
	return _mark(unfold)


func current() -> Array:
	return _at.duplicate()


func _mark(unfold: bool = false) -> bool:
	var it := row_of(str(_at[0]), str(_at[1]))
	_quiet = true
	if it == null:
		deselect_all()
	else:
		if unfold:
			var up := it.get_parent()
			while up != null:
				up.collapsed = false
				up = up.get_parent()
		if get_selected() != it:
			deselect_all()
			it.select(0)
		if unfold:
			_show.call_deferred(str(_at[0]), str(_at[1]))
	_quiet = false
	if unfold:
		height_changed.emit()
	return it != null


## Unfold a group and bring it to the top of the list, so its folders are seen.
func show_group(key: String) -> void:
	open["k:" + key] = true
	open_changed.emit()
	var it := row_of(key)
	if it == null:
		return
	it.collapsed = false
	height_changed.emit()
	await get_tree().process_frame
	await get_tree().process_frame       # the list has its new height
	it = row_of(key)
	var bar := _bar()
	if it != null and bar != null:
		bar.value = get_item_area_rect(it).position.y


func _show(key: String, folder: String) -> void:
	var it := row_of(key, folder)
	if it != null and is_inside_tree():
		scroll_to_item(it)


func row_of(key: String, folder: String = "") -> TreeItem:
	return _find(get_root(), key, folder)


func _find(it: TreeItem, key: String, folder: String) -> TreeItem:
	if it == null:
		return null
	for c: TreeItem in it.get_children():
		var m: Dictionary = c.get_metadata(0)
		if str(m["key"]) == key and str(m["folder"]) == folder:
			return c
		var deep := _find(c, key, folder)
		if deep != null:
			return deep
	return null


func _on_selected() -> void:
	var it := get_selected()
	if _quiet or it == null:
		return
	var m: Dictionary = it.get_metadata(0)
	_at = [str(m["key"]), str(m["folder"])]
	picked.emit(_at[0], _at[1])


func _on_collapsed(it: TreeItem) -> void:
	if _quiet or it == get_root():
		return
	var m: Dictionary = it.get_metadata(0)
	var key := str(m["folder"]) if not str(m["folder"]).is_empty() else "k:" + str(m["key"])
	if it.collapsed:
		open.erase(key)
	else:
		open[key] = true
	open_changed.emit()
	height_changed.emit()


## Number of rows that are not folded away.
func shown_rows() -> int:
	var n := 0
	var it := get_root().get_next_visible() if get_root() != null else null
	while it != null:
		n += 1
		it = it.get_next_visible()
	return n


## Height (px) of all visible rows.
func content_height() -> float:
	var last := get_root()
	if last == null or last.get_child_count() == 0:
		return 0.0
	while last.get_child_count() > 0 and (last == get_root() or not last.collapsed):
		last = last.get_child(last.get_child_count() - 1)
	var sb := get_theme_stylebox("panel")
	var pad := sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM) if sb != null else 0.0
	return get_item_area_rect(last).end.y + pad + UI.s(2)


func _on_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		accept_event()
		var it := get_item_at_position((e as InputEventMouseButton).position)
		if e.pressed and it != null and editable:
			var m: Dictionary = it.get_metadata(0)
			menu_requested.emit.call_deferred(str(m["key"]), str(m["folder"]))
	elif e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and e.pressed:
		var it := get_item_at_position((e as InputEventMouseButton).position)
		if it != null and not it.is_selectable(0) and it.get_child_count() > 0:
			it.collapsed = not it.collapsed
			accept_event()
	elif editable and e is InputEventKey and e.pressed and not e.echo and Library.folders.has_folder(str(_at[1])):
		var k := e as InputEventKey
		if k.keycode == KEY_F2:
			key_action.emit("rename", str(_at[1]))
			accept_event()
		elif k.keycode == KEY_DELETE or (k.keycode == KEY_BACKSPACE and UI.cmd_pressed(k)):
			key_action.emit("delete", str(_at[1]))
			accept_event()

# ================================================================ drag and drop

func _drag(at: Vector2) -> Variant:
	var it := get_item_at_position(at)
	if not editable or it == null:
		return null
	var m: Dictionary = it.get_metadata(0)
	if not Library.folders.has_folder(str(m["folder"])):
		return null
	if get_viewport().gui_is_dragging():
		var l := UI.label(it.get_text(0))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		set_drag_preview(UI.panel(UI.margin(UI.hbox([UI.icon_rect("folder", 16, AppTheme.MUTED), l], 6), 6), "Card"))
	return {"type": DRAG_FOLDER, "id": str(m["folder"]), "cat": str(m["cat"])}


## [category, folder] a drop at this place goes to, [] = nowhere.
func target_at(at: Vector2) -> Array:
	var it := get_item_at_position(at)
	if it == null:
		return []
	var m: Dictionary = it.get_metadata(0)
	if str(m["cat"]).is_empty():
		return []
	return [str(m["cat"]), "" if str(m["folder"]) == LibFolders.NONE else str(m["folder"])]


func _can_drop(at: Vector2, data: Variant) -> bool:
	drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	return can_take(target_at(at), data)


## Items of the category that do not lie there yet, or a folder that can go there.
func can_take(target: Array, data: Variant) -> bool:
	if not editable or target.is_empty() or not (data is Dictionary):
		return false
	if str(data.get("type", "")) == DRAG_FOLDER:
		return str(data.get("cat", "")) == str(target[0]) and Library.folders.check_move(str(data.get("id", "")), str(target[1])).is_empty()
	if str(data.get("type", "")) != "library_item":
		return false
	for id: Variant in data.get("ids", []):
		if Library.folders.cat_of(str(id)) == str(target[0]) and Library.folders.folder_of(str(id)) != str(target[1]):
			return true
	return false


func _drop(at: Vector2, data: Variant) -> void:
	var t := target_at(at)
	if not can_take(t, data):
		return
	if str(data["type"]) == DRAG_FOLDER:
		folder_dropped.emit(str(data["id"]), str(t[1]))
		return
	# what belongs to another category stays where it is
	var ids: Array = (data["ids"] as Array).filter(func(id: Variant) -> bool: return Library.folders.cat_of(str(id)) == str(t[0]))
	items_dropped.emit(ids, str(t[1]))
