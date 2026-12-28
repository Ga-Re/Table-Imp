class_name LootEntryPicker
extends VBoxContainer
## Search for one item: equipment and magic items of the Compendium and the item pages of the current world's wiki.
##   LootEntryPicker.open(owner, func(href, name): …) -> AcceptDialog

signal picked(href: String, name: String)

var _search: LineEdit
var _list: ItemList
var _hits: Array = []        # [{href, name}]
var _world := ""             # only the item pages of this world


func _init(world: String = "") -> void:
	_world = world
	add_theme_constant_override("separation", UI.s(8))
	_search = UI.search_box(I18n.t("Search items …"), func(_t: String) -> void: _fill())
	_list = ItemList.new()
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size.y = UI.s(300)
	_list.item_activated.connect(func(i: int) -> void:
		if i >= 0 and i < _hits.size():
			picked.emit(str(_hits[i]["href"]), str(_hits[i]["name"])))
	add_child(_search)
	add_child(_list)
	add_child(UI.muted(I18n.t("Double-click an item. Missing something? Make it in the wiki under “Items” or as an own Compendium entry.") if world.is_empty() else I18n.t("The items of this world’s wiki. Double-click one."), true))


func _ready() -> void:
	_fill()
	_search.grab_focus.call_deferred()


## The marked hit ({} = none).
func current() -> Dictionary:
	var sel := _list.get_selected_items()
	return _hits[sel[0]] if not sel.is_empty() and sel[0] < _hits.size() else {}


func _fill() -> void:
	_list.clear()
	_hits = hits(_search.text, 60, _world)
	for h: Dictionary in _hits:
		_list.add_item("%s  ·  %s" % [h["name"], h["sub"]], UI.icon(str(h["icon"]), 16))


## What fits a text: wiki item pages first, then Compendium items. [{href, name, sub, icon}]
## world: only the pages of that one.
static func hits(text: String, limit: int = 60, world: String = "") -> Array:
	var q := text.strip_edges().to_lower()
	var out: Array = []
	var wid := world if not world.is_empty() else WorldContext.world_id()
	if not wid.is_empty():
		for p: Dictionary in Wiki.pages(wid):
			var k := Wiki.kind_of(p)
			if not LootTables.ITEM_TEMPLATES.has(k):
				continue
			var title := str(p.get("title", ""))
			if q.is_empty() or title.to_lower().contains(q):
				out.append({"href": TypeLinks.href(k, str(p["id"])), "name": title, "sub": I18n.t("Wiki"), "icon": "book-open"})
	if not world.is_empty():
		return out.slice(0, limit)
	for r: Dictionary in Compendium.search(q, ["item", "magic_item"], limit):
		out.append({"href": AppLinks.href("cmp", str(r["id"])), "name": str(r["name"]), "sub": Compendium.type_label(str(r["type"])), "icon": "package"})
	return out.slice(0, limit)


static func open(owner: Node, cb: Callable, world: String = "") -> AcceptDialog:
	var panel := LootEntryPicker.new(world)
	panel.custom_minimum_size = UI.sv(460, 380)
	var dlg := UI.dialog(owner, I18n.t("Choose an item"), panel, func() -> void:
		var h := panel.current()
		if not h.is_empty() and cb.is_valid():
			cb.call(str(h["href"]), str(h["name"])), I18n.t("Choose"), 500, 0)
	panel.picked.connect(func(href: String, name: String) -> void:
		if cb.is_valid() and not href.is_empty():
			cb.call(href, name)
		dlg.hide()
		dlg.queue_free())
	return dlg
