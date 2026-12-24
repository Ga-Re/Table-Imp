class_name LibFolderButton
extends HBoxContainer
## "Folder: Stone" button with the folder tree as a drop-down, for narrow lists (AssetBrowser, texture palette). Not visible
## while the shown kind of entries has no folders.
##
##   var b := LibFolderButton.new()
##   b.picked.connect(func(folder: String) -> void: …)     "" = all, a folder id, LibFolders.NONE = in no folder
##   b.show_for(filter, folder)

signal picked(folder: String)

const WIDTH := 240.0
const HEIGHT := 360.0

var filter: Dictionary = {}
var folder := ""
var tree: LibFolderTree                 # inside the drop-down (null until it was open once)

var _btn: Button
var _clear: Button
var _popup: PopupPanel
var _open: Dictionary = {}


func _init() -> void:
	add_theme_constant_override("separation", UI.s(2))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn = UI.button("", "folder", toggle)
	_btn.name = "FolderButton"
	_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_btn.clip_text = true
	_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn.focus_mode = Control.FOCUS_NONE
	_clear = UI.icon_button("x", tr("Show all folders"), func() -> void: _choose(""), 15)
	_clear.name = "FolderClear"
	add_child(_btn)
	add_child(_clear)
	visible = false


func _ready() -> void:
	Library.folders.changed.connect(func() -> void: show_for(filter, folder))


## What the list shows now. A folder that is gone or belongs to another kind of entries: see usable().
func show_for(p_filter: Dictionary, p_folder: String) -> void:
	filter = p_filter
	folder = p_folder
	visible = Library.is_loaded() and has_folders(filter)
	_clear.visible = not folder.is_empty()
	var f := Library.folders.get_folder(folder)
	var icon := "folder"
	var tint := Color.WHITE
	if folder == LibFolders.NONE:
		_btn.text = tr("In no folder")
		icon = "inbox"
	elif f.is_empty():
		_btn.text = tr("All folders")
	else:
		_btn.text = Library.folders.path_text(folder)
		if not str(f["icon"]).is_empty():
			icon = str(f["icon"])
		tint = LibFolderTree.tint(f["color"], Color.WHITE)
	_btn.icon = UI.icon(icon, 16, tint)
	LibFolderTree.keep_icon_color(_btn, tint != Color.WHITE)
	_btn.tooltip_text = tr("Show only one of your folders") if folder.is_empty() else _btn.text


static func has_folders(p_filter: Dictionary) -> bool:
	for c: String in Library.folders.cats_of_filter(p_filter):
		if not Library.folders.children(c).is_empty():
			return true
	return false


## The folder when it still exists and can hold what the filter lists, else "".
static func usable(p_filter: Dictionary, p_folder: String) -> String:
	if p_folder.is_empty() or not Library.is_loaded():
		return p_folder
	if p_folder == LibFolders.NONE:
		return p_folder if has_folders(p_filter) else ""
	var f := Library.folders.get_folder(p_folder)
	return p_folder if not f.is_empty() and Library.folders.cats_of_filter(p_filter).has(str(f["cat"])) else ""


func toggle() -> void:
	if _popup == null:
		_popup = PopupPanel.new()
		_popup.name = "FolderPopup"
		tree = LibFolderTree.new()
		tree.name = "FolderTree"
		tree.hide_empty = true
		tree.always_open = true
		tree.open = _open
		tree.picked.connect(func(_key: String, fid: String) -> void: _choose.call_deferred(fid))
		tree.height_changed.connect(_fit)
		_popup.add_child(tree)
		add_child(_popup)
	if _popup.visible:
		_popup.hide()
		return
	var groups := LibFolderTree.groups_for(filter)
	for g: Dictionary in groups:
		_open["k:" + str(g["key"])] = true
	tree.fill(groups)
	tree.select_at(_key_of(folder), folder)
	var at := _btn.get_screen_position() + Vector2(0, _btn.size.y + UI.s(2))
	_popup.popup(Rect2i(Vector2i(at), Vector2i(maxi(int(_btn.size.x), UI.s(WIDTH)), _height())))
	tree.grab_focus()


func _key_of(fid: String) -> String:
	if not Library.folders.has_folder(fid):
		return ""
	var c := str(Library.folders.get_folder(fid)["cat"])
	return c if tree.row_of(c) != null else ""


func _height() -> int:
	return int(clampf(tree.content_height() + UI.s(20), UI.s(80), UI.s(HEIGHT)))


func _fit() -> void:
	if _popup != null and _popup.visible:
		_popup.size.y = _height()


func _choose(fid: String) -> void:
	if _popup != null:
		_popup.hide()
	if fid == folder:
		return
	show_for(filter, fid)
	picked.emit(fid)
