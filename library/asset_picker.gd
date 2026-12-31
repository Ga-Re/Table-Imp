class_name AssetPicker
extends RefCounted
## Modal "choose a library item" dialog used by every module.
##
##   AssetPicker.pick(self, {"kind": "map"}, func(item: Dictionary): ..., tr("Choose map"))
##   AssetPicker.drop_on(field, {"kind": "image"}, func(item: Dictionary): ...)   the same for a file from the Finder
##
## Shows the same thumbnail grid as the library (AssetBrowser): search, tag filter, sort, favorites,
## an "Import …" button, double-click (or "Select") to choose.
##
## wave 12 (KEY library): opts.chips = [[English label, filter], …] puts a chip row above the grid (each chip REPLACES
## the filter; opts.chip = the index shown first). pick_map() = "choose a scene's map": map FILES first, map pictures +
## video maps under their own chip (N6).

## wave 12 (KEY library, N6): the chips of pick_map — map files | map pictures + video maps.
const TREE_WIDTH := 200.0
const MAP_CHIPS := [["Maps", {"kind": "map"}], ["Map pictures", {"map_picture": true}]]


## filter: same keys as Library.query(). cb.call(item) with the chosen library item.
## title: already translated dialog title (default: "Choose from library").
## opts (wave 12): chips [[English label, filter], …], chip (int, first shown; default 0).
static func pick(owner: Node, filter: Dictionary, cb: Callable, title: String = "", opts: Dictionary = {}) -> void:
	if title.is_empty():
		title = I18n.t("Choose from library")
	var browser := AssetBrowser.new()
	var chips: Array = opts.get("chips", []) if opts.get("chips") is Array else []
	var first := clampi(Store.i(opts.get("chip", 0)), 0, maxi(0, chips.size() - 1))
	if not chips.is_empty():
		filter = (chips[first][1] as Dictionary)
	browser.filter = filter
	browser.show_import = true
	browser.import_opts = _import_opts(filter)
	browser.icon_size = 88.0
	var content := with_folders(browser, 760, 500)
	if not chips.is_empty():
		var row := UI.flow([], 4)
		row.name = "PickerChips"
		var group := ButtonGroup.new()
		for i in chips.size():
			var f: Dictionary = chips[i][1]
			var chip := UI.chip("%s  ·  %d" % [I18n.t(str(chips[i][0])), Library.query_ids(f).size()], i == first)
			chip.button_group = group
			chip.set_meta("filter", f)
			chip.pressed.connect(func() -> void:
				browser.filter = f
				browser.import_opts = _import_opts(f))
			row.add_child(chip)
		var box := UI.vbox([row, content], 8)
		box.size_flags_vertical = Control.SIZE_EXPAND_FILL
		content = box
	# files dropped anywhere on the dialog are imported; the first one is selected then
	FileDrop.on(browser, func(files: PackedStringArray) -> bool:
		browser.import_files(files)
		return true, {"whole": true})
	var choose := func() -> void:
		var it := browser.selected_item()
		if not it.is_empty() and cb.is_valid():
			Library.organizer.remember(str(it["id"]))
			cb.call(it)
	# Not UI.dialog(): the picker is also opened from inside other dialogs, so it must become a
	# child of the owner's window (an exclusive dialog cannot get an exclusive sibling).
	var dlg := ConfirmationDialog.new()
	dlg.title = title
	dlg.ok_button_text = I18n.t("Select")
	dlg.cancel_button_text = I18n.t("Cancel")
	dlg.min_size = Vector2i(UI.s(800), UI.s(580))
	dlg.add_child(content)
	dlg.confirmed.connect(choose)
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)
	dlg.close_requested.connect(dlg.queue_free)
	var host: Node = owner.get_window() if owner.is_inside_tree() else null
	if host == null:
		host = (Engine.get_main_loop() as SceneTree).root
	host.add_child(dlg)
	dlg.popup_centered()
	var ok := dlg.get_ok_button()
	ok.disabled = true
	browser.selection_changed.connect(func(ids: PackedStringArray) -> void: ok.disabled = ids.size() != 1)
	# hide BEFORE cb (like "Select": AcceptDialog hides before `confirmed`) — cb may pop its own exclusive dialog
	# (N7 reuse question), and a window can have only one exclusive child (fix-library)
	browser.item_activated.connect(func(it: Dictionary) -> void:
		dlg.hide()
		if cb.is_valid():
			cb.call(it)
		dlg.queue_free())
	browser.focus_search.call_deferred()


## The browser with the user's own folders (Library.folders) as a tree on its left while there are some for what it lists.
## w, h = size without the tree (logical px); with it both are wider, as far as the window allows.
static func with_folders(browser: AssetBrowser, w: float, h: float) -> Control:
	browser.folder_mode = "off"
	var tree := LibFolderTree.new()
	tree.name = "FolderTree"
	tree.hide_empty = true
	tree.always_open = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var side := UI.panel(tree, "Inset")
	side.custom_minimum_size.x = UI.s(TREE_WIDTH)
	side.size_flags_horizontal = Control.SIZE_FILL
	var row := UI.hbox([side, browser], 12)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.custom_minimum_size = UI.sv(w, h)
	var show_tree := func() -> void:
		var groups := LibFolderTree.groups_for(browser.filter) if Library.is_loaded() else []
		side.visible = not groups.is_empty()
		var room := float(UI.s(w))
		if side.visible:
			var win := (Engine.get_main_loop() as SceneTree).root
			room = clampf(win.size.x - UI.s(90), room, UI.s(w + TREE_WIDTH + 12))
		row.custom_minimum_size.x = room
		for g: Dictionary in groups:
			if not tree.has_meta("known"):
				tree.open["k:" + str(g["key"])] = true
		if not groups.is_empty():
			tree.set_meta("known", true)
		tree.fill(groups)
		var cat := str(Library.folders.get_folder(browser.get_folder()).get("cat", ""))
		tree.select_at(cat if tree.row_of(cat) != null else "", browser.get_folder(), false)
	tree.picked.connect(func(_key: String, folder: String) -> void: browser.set_folder.call_deferred(folder))
	browser.folders_offered.connect(show_tree)
	show_tree.call()
	return row


## wave 12 (KEY library, N6): "choose a scene's map" — map files first (pictures first only while there is no map file),
## map pictures + video maps under the second chip. cb.call(item) like pick().
static func pick_map(owner: Node, cb: Callable, title: String = "") -> void:
	var first := 0 if not Library.query_ids(MAP_CHIPS[0][1]).is_empty() else 1
	pick(owner, MAP_CHIPS[0][1], cb, title, {"chips": MAP_CHIPS, "chip": first})


## A field that takes a library item also takes a file dragged onto it from the Finder: it is imported (the category like
## in the picker) and cb.call(item) gets it, as if it had been chosen. filter: that of the field's picker; {"map_picture":
## true} or kind "map" = a map (picture, video, map file).
static func drop_on(field: Control, filter: Dictionary, cb: Callable) -> Control:
	var hint := I18n.t("You can also drag a file from the Finder here.")
	if field is BaseButton and not field.tooltip_text.contains(hint):
		field.tooltip_text = (field.tooltip_text + "\n" + hint).strip_edges()
	return FileDrop.on(field, func(files: PackedStringArray) -> bool:
		var fit := Array(files).filter(func(f: String) -> bool: return accepts(filter, f))
		if fit.is_empty():
			App.toast(I18n.t("This field does not take such a file."), "warning")
			return true
		if fit.size() > 1:
			App.toast(I18n.t("Only one fits here: “%s” is used.") % str(fit[0]).get_file(), "info")
		import_one(str(fit[0]), _import_opts(filter), cb)
		return true)


## Can a file become an item the filter lets through?
static func accepts(filter: Dictionary, path: String) -> bool:
	if DirAccess.dir_exists_absolute(path):
		return false
	var kinds: Array = filter["kind"] if filter.get("kind") is Array else [str(filter.get("kind", ""))]
	var map := bool(filter.get("map_picture", false)) or kinds.has("map")
	var ext := path.get_extension().to_lower()
	if LibImport.IMAGE_EXTS.has(ext):
		return map or kinds.has("image") or kinds.has("handout")
	if VideoTools.is_video(path):
		return map or kinds.has("video")
	if LibImport.UVTT_EXTS.has(ext):
		return map
	return LibImport.AUDIO_EXTS.has(ext) and kinds.has("sound")


## Import one file in the background; cb.call(item) when it is there (a file the Library has already: that item).
static func import_one(path: String, opts: Dictionary, cb: Callable) -> void:
	var box := {}
	box["fn"] = func(result: Dictionary) -> void:
		var id := str((result.get("path_ids", {}) as Dictionary).get(path, ""))
		if id.is_empty() and Library.is_busy():
			return                               # another import that was running
		Library.import_finished.disconnect(box["fn"])
		var item := Library.get_item(id) if not id.is_empty() else {}
		if item.is_empty():
			App.toast(I18n.t("“%s” could not be imported.") % path.get_file(), "error")
		elif cb.is_valid():
			cb.call(item)
	Library.import_finished.connect(box["fn"])
	Library.import_paths(PackedStringArray([path]), opts)


## Imports started from the picker should land where the filter can see them.
static func _import_opts(filter: Dictionary) -> Dictionary:
	var opts := {}
	# typed compares: kind may be an Array (editor "Create from image": ["image", "video"]) — Array == String is a
	# script error in GDScript (library-fix)
	var k: Variant = filter.get("kind")
	if typeof(filter.get("map_picture")) == TYPE_BOOL and bool(filter["map_picture"]) or (k is String and k == "map"):
		opts["category"] = "map_image"      # wave 12: pictures imported while choosing a map are map pictures
		return opts
	var kind: Variant = filter.get("kind")
	if kind is String and (kind == "handout" or kind == "image"):
		opts["kind"] = kind
	var cat: Variant = filter.get("category")
	if cat is String and not (cat as String).is_empty():
		opts["category"] = cat
	elif cat is Array and not (cat as Array).is_empty() and ((cat as Array).size() == 1 or str(cat[0]) in ["token", "portrait"]):
		opts["category"] = str(cat[0])
	return opts
