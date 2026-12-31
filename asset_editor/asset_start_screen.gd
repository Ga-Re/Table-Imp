class_name AssetStartScreen
extends Control
## Start screen of the asset editor: the composite assets with search, sort, tags, favourites and quick filters (click opens,
## right click for more). "New asset" asks whether to start empty or from a template.

signal open_requested(id: String)
signal new_requested
signal template_requested(key: String)

const SETTINGS_KEY := "asset_list"
const PARTS := [["light", "With light", "lightbulb"], ["sound", "With sound", "volume-2"], ["particles", "With particles", "sparkles"]]

var browser: AssetBrowser
var filters: LibFilterRow
var list: LibGrid

var _empty: Control
var _found: Control


func _init() -> void:
	browser = AssetBrowser.new()
	browser.show_kind_badges = false           # every entry is an asset
	browser.show_recent = false                # the list is sorted by the last change
	browser.recall(SETTINGS_KEY, {"size": 112.0, "sort": "updated"})
	browser.context_requested.connect(_menu)
	list = browser.list
	list.item_clicked.connect(func(i: int, _pos: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			open_requested.emit(browser.listed_ids()[i]))
	browser.item_activated.connect(func(it: Dictionary) -> void: open_requested.emit(str(it["id"])))
	list.tooltip_provider = func(i: int) -> String:
		var it := Library.get_item(browser.listed_ids()[i])
		return "" if it.is_empty() else "%s\n%s" % [str(it["name"]), _describe(it)]
	filters = LibFilterRow.new()
	filters.setup(browser, {"kind": "composite"}, {"parts": PARTS})
	_found = UI.vbox([filters, browser], 10)
	_found.size_flags_vertical = Control.SIZE_EXPAND_FILL

	_empty = UI.empty_state("component", tr("No assets of your own yet"), tr("Start with a template or an empty asset. An asset combines images, light, sound and particles into one object that you drag onto maps like a single image."), tr("New asset …"), ask_new)
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty.visible = false

	var body := UI.vbox([
		UI.header(tr("Asset editor"), [
			UI.button(I18n.t("Object variants"), "layers", _pick_asset.bind(false)),
			UI.button(I18n.t("Edit actions"), "zap", _pick_asset.bind(true)),
			UI.primary(tr("New asset …"), "plus", ask_new)],
			tr("Build your own assets from images, light, sound and particles.")),
		_found, _empty,
	], 14)
	add_child(UI.full_rect(UI.margin(body, 20)))

	Library.changed.connect(refresh)
	Library.loaded.connect(refresh)
	visibility_changed.connect(refresh)


## "New asset": an empty one or one of the templates. A click on a card creates it.
func ask_new() -> AcceptDialog:
	var cards := UI.grid(2, [])
	cards.add_theme_constant_override("h_separation", UI.s(10))
	cards.add_theme_constant_override("v_separation", UI.s(10))
	var box := UI.vbox([UI.muted(tr("Start empty, or take a template and change whatever you like.")),
		], 10)
	var made := {}
	var choose := func(key: String) -> void:
		var d: AcceptDialog = made["dialog"]
		d.hide()
		d.queue_free()
		if key.is_empty():
			new_requested.emit()
		else:
			template_requested.emit(key)
	box.add_child(_card("plus", tr("Empty asset"), tr("Put images, light, sound and particles together yourself"), choose.bind("")))
	box.add_child(UI.label(tr("OR FROM A TEMPLATE"), "Small"))
	for t in AssetDoc.TEMPLATES:
		var key := str(t["key"])
		cards.add_child(_card(str(t["icon"]), AssetDoc.template_name(key), AssetDoc.template_text(key), choose.bind(key)))
	box.add_child(cards)
	var dialog := UI.dialog(self, tr("New asset"), box, Callable(), tr("Cancel"), 620)
	made["dialog"] = dialog
	return dialog


func _card(icon: String, title: String, text: String, press: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = UI.sv(290, 80)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var sub := UI.label(text, "Small")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.custom_minimum_size.x = UI.s(180)
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := UI.vbox([UI.label(title, "H3"), sub], 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	var row := UI.hbox([UI.min_size(UI.icon_rect(icon, 26, AppTheme.ACCENT), 32, 32), col], 10)
	var m := UI.margin(row, 0, 12, 8)
	for c: Control in [m, row, col]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(m))
	b.pressed.connect(press)
	return b


func refresh() -> void:
	if not is_visible_in_tree():
		return
	var none := Library.is_loaded() and Library.count({"kind": "composite"}) == 0
	_empty.visible = none
	_found.visible = not none


func _describe(it: Dictionary) -> String:
	var meta: Variant = it.get("meta", {})
	var comps: Variant = (meta as Dictionary).get("components", {}) if meta is Dictionary else {}
	var parts := PackedStringArray()
	if comps is Dictionary:
		for t in AssetDoc.TYPES:
			var n := Store.i((comps as Dictionary).get(t, 0))
			if n > 0:
				parts.append("%d × %s" % [n, AssetDoc.type_label(t)])
	return ", ".join(parts) if not parts.is_empty() else tr("Empty asset")


func _menu(it: Dictionary) -> void:
	var id := str(it["id"])
	UI.context_menu(self, [
		[tr("Open"), "square-pen", func() -> void: open_requested.emit(id)],
		[tr("Duplicate"), "copy", _duplicate.bind(id)],
		[tr("Show in library"), "library", func() -> void: App.navigate("library", {"kind": "composite", "item_id": id})],
		null,
		[tr("Delete …"), "trash-2", _delete.bind(id)],
	])


func _duplicate(id: String) -> void:
	var copy := Library.duplicate_item(id)
	if not copy.is_empty():
		App.toast(tr("“%s” created.") % str(copy["name"]), "success")


func _delete(id: String) -> void:
	var name := str(Library.get_item(id).get("name", ""))
	UI.confirm(self, tr("Delete asset"), tr("Delete “%s”? Maps that use the asset will then show a placeholder.") % name,
		func() -> void: Library.delete_item(id), tr("Delete"))


func _pick_asset(actions: bool) -> void:
	AssetPicker.pick(self, {"kind": ["image", "composite"]}, func(item: Dictionary) -> void:
		if actions:
			AssetActionEditor.edit(self, item.id)
		else:
			LibVariants.edit(self, [item.id]))
