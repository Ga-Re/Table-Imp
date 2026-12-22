class_name PlayWikiQuick
extends PopupPanel
## ⌘K in Play (wiki stage 4): quick search over the wiki pages of the running world, its smart folders (WikiQuick.folder_rows)
## and the compendium entries of the enabled sources of the campaign's rule system. Enter / click opens the result as a
## floating card (WikiCard; a smart folder as its folder card).

const LIMIT_PAGES := 30
const LIMIT_CMP := 12

var _search: LineEdit
var _list: ItemList
var _cid := ""


static func open_for(owner: Control) -> PlayWikiQuick:
	var q := PlayWikiQuick.new()
	owner.add_child(q)
	q.popup_centered_clamped(Vector2i(UI.s(520), UI.s(420)), 0.9)
	q.position.y = owner.get_screen_position().y as int + UI.s(70) if owner.is_inside_tree() else q.position.y
	q._search.grab_focus.call_deferred()
	return q


func _init() -> void:
	_cid = str(Play.active_scene().get("campaign_id", "")) if Play.is_running() else AppLinks.context_campaign()
	_search = UI.search_box(tr("Wiki and compendium …"))
	_search.text_changed.connect(func(_t: String) -> void: _fill())
	_search.text_submitted.connect(func(_t: String) -> void: _take(_list.get_selected_items()[0] if not _list.get_selected_items().is_empty() else 0))
	_search.gui_input.connect(_on_keys)
	_list = ItemList.new()
	_list.custom_minimum_size = UI.sv(500, 340)
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.item_activated.connect(_take)
	_list.item_clicked.connect(func(i: int, _p: Vector2, mb: int) -> void:
		if mb == MOUSE_BUTTON_LEFT:
			_take(i))
	var hint := UI.muted(tr("↑ ↓ choose · Enter opens a card · Esc closes"))
	add_child(UI.margin(UI.vbox([_search, _list, hint], 8), 10))
	popup_hide.connect(queue_free)
	_fill()


func _fill() -> void:
	_list.clear()
	var q := _search.text.strip_edges().to_lower()
	var w := Wiki.world_of(_cid) if not _cid.is_empty() else {}
	var wid := str(w.get("id", ""))
	if not wid.is_empty():
		if not q.is_empty():
			for r: Dictionary in WikiQuick.folder_rows(wid, _cid, Array(q.split(" ", false))):
				var fi := _list.add_item("%s  ·  %s" % [r["title"], r["sub"]], UI.icon(str(r["icon"]), 16, AppTheme.ACCENT))
				_list.set_item_metadata(fi, ["smart", str(r["id"]), wid])
		var pages := Wiki.pages(wid)
		var hits: Array = pages.filter(func(p: Dictionary) -> bool: return q.is_empty() or str(p["title"]).to_lower().contains(q))
		hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var sa := str(a["title"]).to_lower().begins_with(q)
			var sb := str(b["title"]).to_lower().begins_with(q)
			return sa and not sb if sa != sb else str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
		for p: Dictionary in hits.slice(0, LIMIT_PAGES):
			var i := _list.add_item("%s  ·  %s" % [p["title"], Wiki.badge(p)[0]], UI.icon(str(Wiki.kind(wid, Wiki.kind_of(p))[2]), 16, AppTheme.ACCENT))
			_list.set_item_metadata(i, ["page", str(p["id"])])
	if q.length() >= 2:
		var system := str(Campaigns.get_campaign(_cid).get("system", "")) if not _cid.is_empty() else ""
		for e: Dictionary in Compendium.search(q, [], LIMIT_CMP, {"system": system} if not system.is_empty() else {}):
			var i := _list.add_item("%s  ·  %s" % [e.get("name", ""), Compendium.type_label(str(e.get("type", "")))], UI.icon("book-open", 16, AppTheme.MUTED))
			_list.set_item_metadata(i, ["cmp", str(e.get("id", ""))])
	if _list.item_count > 0:
		_list.select(0)
	elif not q.is_empty():
		_list.add_item(tr("Nothing found."))
		_list.set_item_disabled(0, true)


func _on_keys(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed or _list.item_count == 0:
		return
	var sel := _list.get_selected_items()
	var i := sel[0] if not sel.is_empty() else -1
	if k.keycode == KEY_DOWN:
		i = mini(i + 1, _list.item_count - 1)
	elif k.keycode == KEY_UP:
		i = maxi(i - 1, 0)
	else:
		return
	_list.select(i)
	_list.ensure_current_is_visible()
	_search.accept_event()


func _take(i: int) -> void:
	if i < 0 or i >= _list.item_count or _list.is_item_disabled(i):
		return
	var m: Variant = _list.get_item_metadata(i)
	if not (m is Array):
		return
	var owner := get_parent()
	hide()
	if str(m[0]) == "page":
		WikiCard.show_page(owner, str(m[1]))
	elif str(m[0]) == "smart":
		var host: Node = owner.get_tree().get_first_node_in_group(WikiCardHost.GROUP) if owner != null and owner.is_inside_tree() else null
		if host != null:
			host.call("open_folder", str(m[2]), str(m[1]))
	else:
		WikiCard.show_link(owner, AppLinks.href("cmp", str(m[1])))
