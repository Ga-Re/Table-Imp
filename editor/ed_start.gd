class_name EdStart
extends Control
## Start screen of the map editor: all maps with search, sort, tags, favourites and quick filters (campaign, collection,
## what is on them) + create / import actions. Double click opens a map.

const SETTINGS_KEY := "map_list"
const PARTS := [["walls", "With walls", "brick-wall"], ["lights", "With light", "lightbulb"], ["sounds", "With sound", "volume-2"], ["tokens", "With tokens", "users"]]

var ed: MapEditorView
var browser: AssetBrowser
var filters: LibFilterRow
var _empty: Control
var _found: Control


func setup(p_ed: MapEditorView) -> void:
	ed = p_ed


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	browser = AssetBrowser.new()
	browser.show_kind_badges = false           # every entry is a map
	browser.show_recent = false                # the list is sorted by the last change
	browser.recall(SETTINGS_KEY, {"size": 168.0, "sort": "updated"})
	browser.item_activated.connect(func(it: Dictionary) -> void: ed.open_map(str(it["id"])))
	browser.context_requested.connect(_menu)
	browser.list.tooltip_provider = func(i: int) -> String: return _describe(Library.get_item(browser.listed_ids()[i]))
	filters = LibFilterRow.new()
	filters.setup(browser, {"kind": "map"}, {"campaigns": true, "parts": PARTS})
	var hint := UI.muted(tr("Double click opens a map · right click for more actions · images, videos and .dd2vtt files can also simply be dropped into the window."))
	hint.theme_type_variation = "Small"
	_found = UI.vbox([filters, browser, hint], 10)
	_found.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty = UI.empty_state("map", tr("No maps yet"), tr("Create an empty map, build one around a map image or video – or import a Universal VTT file (.dd2vtt / .uvtt) from Dungeondraft and similar tools."), tr("New map"), func() -> void: EdDialogs.new_map(ed))
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var actions: Array = [
		UI.button(tr("Import Universal VTT"), "download", import_uvtt, "", tr("Map from Dungeondraft, Dungeon Alchemist, Arkenforge … (.dd2vtt, .uvtt, .df2vtt)")),
		UI.button(tr("Create from image"), "image-plus", from_image, "", tr("New map built around a map image or a video map")),
		UI.primary(tr("New map"), "plus", func() -> void: EdDialogs.new_map(ed)),
	]
	var body := UI.vbox([UI.header(tr("Map editor"), actions, tr("Draw and light maps and prepare them for play")), _found, _empty], 12)
	add_child(UI.full_rect(UI.margin(body, 20)))
	Library.loaded.connect(refresh)
	refresh()


## The list keeps itself up to date; this only swaps it for the "no maps yet" page.
func refresh() -> void:
	if browser == null or not is_visible_in_tree():
		return
	var none := Library.is_loaded() and Library.count({"kind": "map"}) == 0
	_empty.visible = none
	_found.visible = not none


func _describe(it: Dictionary) -> String:
	if it.is_empty():
		return ""
	var meta: Dictionary = it["meta"]
	var gp := maxf(1.0, Store.f(meta.get("grid_px", 100.0), 100.0))
	# i18n: the line break is part of the pattern
	var text := tr("%s\n%d × %d cells · %d walls · %d lights · %d tokens") % [
		str(it["name"]), roundi(Store.f(meta.get("w", 0)) / gp), roundi(Store.f(meta.get("h", 0)) / gp),
		Store.i(meta.get("walls", 0)), Store.i(meta.get("lights", 0)), Store.i(meta.get("tokens", 0))]
	return text + ("\n" + tr("Last opened") if str(it["id"]) == str(App.get_setting("editor_last_map", "")) else "")


func _menu(it: Dictionary) -> void:
	if App.is_headless():
		return
	var id := str(it["id"])
	var nm := str(it["name"])
	UI.context_menu(self, [
		[tr("Open"), "folder-open", func() -> void: ed.open_map(id)],
		[tr("Rename …"), "pencil", func() -> void:
			UI.prompt(self, tr("Rename map"), tr("Name"), nm, func(t: String) -> void: rename_map(id, t))],
		[tr("Duplicate"), "copy", func() -> void:
			var d := Library.duplicate_item(id)
			if not d.is_empty():
				App.toast(tr("Map duplicated."), "success")],
		[tr("Show in the library"), "library", func() -> void: App.navigate("library", {"kind": "map", "item_id": id})],
		null,
		[tr("Delete …"), "trash-2", func() -> void:
			UI.confirm(self, tr("Delete map"), tr("Really delete “%s”? Scenes that use this map will lose their map.") % nm, func() -> void:
				Library.delete_item(id)
				var fp := EdOps.fog_path(id)
				if not fp.is_empty() and FileAccess.file_exists(fp):
					DirAccess.remove_absolute(fp), tr("Delete"))],
	])


static func rename_map(id: String, new_name: String) -> void:
	var item := Library.get_item(id)
	if item.is_empty() or new_name.strip_edges().is_empty():
		return
	var d := Library.load_doc(id)
	item["name"] = new_name.strip_edges()
	Library.save_item(item)
	if not d.is_empty():
		d["name"] = new_name.strip_edges()
		Library.save_doc(id, d)


## "Create from image": pick a library image / video (the picker can import files too).
## wave 12 (library-fix, N7): a picture a map file already uses asks first (LibMapReuse) — "Use the existing map"
## (default) opens that map, "Create another map" creates a new one as before; Cancel does nothing.
func from_image() -> void:
	AssetPicker.pick(ed, {"kind": ["image", "video"], "category": ["map_image", "map_video", "texture", "other", ""]}, func(item: Dictionary) -> void:
		if not item.is_empty():
			# wave 11 (fiteditor, M4): create_map offers "Align map …" in a banner (the old grid calibration is gone)
			LibMapReuse.ask(ed, str(item.get("id", "")), _open_existing_map,
				func() -> void: ed.create_map(str(item.get("name", tr("New map"))), 30, 20, 100.0, item)), tr("Choose a map image or video map"))


## wave 12 (library-fix, N7): "Use the existing map" in the reuse question → open that map file.
func _open_existing_map(mid: String) -> void:
	if ed.open_map(mid):
		App.toast(tr("Using the existing map “%s”.") % str(Library.get_item(mid).get("name", "")), "info")


func import_uvtt() -> void:
	UI.pick_file(ed, func(path: String) -> void: ed.import_uvtt(path), "open", ["*.dd2vtt,*.uvtt,*.df2vtt;Universal VTT"], tr("Import Universal VTT map"))
