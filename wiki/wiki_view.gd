extends Control
## Wiki view (view id "wiki"): the pages of one world as a tree by kind (places inside the place they lie in) | the page
## to read (info box, "Mentioned in") or to edit, back / forward, a start page of the world, and a view switch
## "GM / players of a campaign" that shows what those players know.
##
## open(args): {world_id} | {page_id[, edit = true]} | {campaign_id} (its world, seen by the GM) | {view = cid}

const SETTINGS_KEY := "wiki_view"
const SEARCH_DELAY := 0.2

var _wid := ""
var _cid := ""                           # "" = the GM's view; else what the players of this campaign know
var _page_id := ""                       # "" = start page
var _editing := false
var _hist: Array = [""]
var _hist_i := 0
var _prefs: Dictionary = {}
var _folded: Dictionary = {}             # kind key -> true (folded in the tree)
var _queued := false
var _quiet := false                      # rows opened / folded by code: no "folded" bookkeeping, no page opening

var _subtitle: Label
var _world_opt: OptionButton
var _view_opt: OptionButton
var _phones: CheckButton                 # wiki stage 5: "What we know" on the phones of the campaign in view
var _search: LineEdit
var _search_timer: Timer
var _tree: Tree
var _back: Button
var _fwd: Button
var _crumb: HBoxContainer
var _edit_btn: Button
var _graph_btn: Button                   # wiki stage 5: page | graph of the world
var _graph: WikiGraphPanel
var _graph_on := false
var _more_btn: Button
var _scroll: ScrollContainer
var _home: WikiHome
var _reader: WikiReader
var _editor: WikiEditor
var _edit_scroll: ScrollContainer        # the editor scrolls as a whole: fields and connections above, the text below
var _empty: Control


func _ready() -> void:
	_load_prefs()
	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = SEARCH_DELAY
	_search_timer.timeout.connect(_fill_tree)
	add_child(_search_timer)
	# ---- header
	_subtitle = UI.muted("")
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_world_opt = UI.option([], null, func(v: Variant) -> void: _set_world(str(v)))
	_world_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_world_opt.tooltip_text = tr("World")
	_world_opt.custom_minimum_size.x = UI.s(170)
	_view_opt = UI.option([], null, func(v: Variant) -> void: _set_view(str(v)))
	_view_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_view_opt.tooltip_text = tr("Whose view: yours (everything) or what the players of a campaign know")
	_view_opt.custom_minimum_size.x = UI.s(190)
	# long world / campaign names do not widen the header beyond the smallest window: the text is cut, the tooltip helps
	for o: OptionButton in [_world_opt, _view_opt]:
		o.fit_to_longest_item = false
		o.clip_text = true
	_phones = UI.toggle(tr("On the phones"), false, func(on: bool) -> void:
		if not _cid.is_empty():
			Wiki.set_phones(_cid, on))
	_phones.tooltip_text = tr("The players' phones show “What we know”: the pages this campaign knows (rumours by title only), never the parts only for you")
	var more := UI.icon_button("ellipsis", tr("More actions"), _header_menu)
	var new_btn := UI.primary(tr("New page"), "plus", func() -> void: _new_menu())
	var header := UI.header_with(UI.header_titles(tr("Wiki"), _subtitle), [UI.icon_rect("globe", 16, AppTheme.MUTED), _world_opt,
		UI.icon_rect("eye", 16, AppTheme.MUTED), _view_opt, more, new_btn])
	# ---- tree
	_search = UI.search_box(tr("Search pages …"), func(_t: String) -> void: _search_timer.start())
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.item_selected.connect(_on_tree_selected)
	_tree.button_clicked.connect(func(item: TreeItem, _col: int, _id: int, _mb: int) -> void:
		var meta := str(item.get_metadata(0))
		if meta.begins_with("kind:"):
			_new_page(meta.trim_prefix("kind:")))
	_tree.item_collapsed.connect(func(item: TreeItem) -> void:
		var meta := str(item.get_metadata(0))
		if meta.begins_with("kind:") and not _quiet:
			if item.collapsed:
				_folded[meta.trim_prefix("kind:")] = true
			else:
				_folded.erase(meta.trim_prefix("kind:"))
			_write_prefs())
	var left := UI.panel(UI.vbox([_search, _tree], 8), "Card")
	left.custom_minimum_size.x = UI.s(240)
	# ---- page
	_back = UI.icon_button("arrow-left", tr("Back"), func() -> void: _go(-1))
	_fwd = UI.icon_button("arrow-right", tr("Forward"), func() -> void: _go(1))
	var home := UI.icon_button("house", tr("Start page of the world"), func() -> void: _open_page(""))
	_crumb = UI.hbox([], 4)
	_crumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumb.clip_contents = true
	_edit_btn = UI.button(tr("Edit"), "pencil", _toggle_edit, "", tr("Edit the page here (fields, connections, text)"))
	_more_btn = UI.icon_button("ellipsis", tr("More about this page"), _page_menu)
	_graph_btn = UI.button(tr("Graph"), "waypoints", func() -> void: set_graph(not _graph_on), "", tr("All pages of the world and how they are connected"))
	_graph_btn.toggle_mode = true
	var bar := UI.hbox([_back, _fwd, home, UI.sep(true), _crumb, _phones, _graph_btn, _edit_btn, _more_btn], 6)
	_home = WikiHome.new()
	_home.open_page.connect(_open_page)
	_home.new_page.connect(_new_page)
	_reader = WikiReader.new()
	_reader.open_page.connect(_open_page)
	var holder := UI.vbox([_home, _reader], 0)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(UI.margin(holder, 6, 10, 6))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor = WikiEditor.new()
	_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit_scroll = UI.scroll(_editor)
	_edit_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor.open_page.connect(_open_page)
	_editor.saved.connect(_queue_refresh)
	_empty = UI.empty_state("book", tr("No world yet"), tr("A world holds the wiki of its campaigns. Make a campaign or a world first."),
		tr("Go to campaigns"), func() -> void: App.navigate("campaigns", {}))
	_graph = WikiGraphPanel.new()
	_graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph.visible = false
	_graph.open_page.connect(func(id: String) -> void:
		set_graph(false)
		_open_page(id))
	_graph.selected.connect(func(id: String) -> void:
		if id != _page_id:
			_page_id = id                        # the chosen page is where the graph's radius starts; "Back" leads to it too
			_hist = _hist.slice(0, _hist_i + 1)
			_hist.append(id)
			_hist_i = _hist.size() - 1
			_fill_crumb()
			_select_in_tree())
	var right := UI.panel(UI.vbox([bar, UI.sep(), _scroll, _edit_scroll, _graph, _empty], 8), "Card")
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var split := UI.hsplit(left, right, float(_prefs.get("split", 290.0)))
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.dragged.connect(func(off: int) -> void:
		_prefs["split"] = off
		_write_prefs())
	var root := UI.margin(UI.vbox([header, split], 12), 20, 24, 18)
	add_child(UI.full_rect(root))
	Notes.changed.connect(func(_id: String) -> void: _queue_refresh())
	Wiki.bus().changed.connect(func(_w: String) -> void: _queue_refresh())
	Campaigns.changed.connect(func(kind: String, _id: String) -> void:
		if kind == "campaign":
			_queue_refresh())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_editor.flush()
		else:
			_queue_refresh())
	_choose_world("")
	_graph_on = bool(_prefs.get("graph", false))
	_refresh_all()


func open(args: Dictionary) -> void:
	if not is_node_ready():
		await ready
	var pid := str(args.get("page_id", ""))
	var page := Notes.get_note(pid) if not pid.is_empty() else {}
	if not page.is_empty() and Wiki.is_page(page):
		_graph_on = bool(args.get("graph", false))   # a page asked for by another view shows as a page
		if Wiki.world_id_of(page) != _wid:
			_choose_world(Wiki.world_id_of(page))
			_refresh_all()
		_open_page(pid)
		if args.has("view"):
			_set_view(str(args["view"]))
		if bool(args.get("edit", false)) and not _editing:
			_toggle_edit()
		return
	var wid := str(args.get("world_id", ""))
	if wid.is_empty() and not str(args.get("campaign_id", "")).is_empty():
		wid = str(Wiki.world_of(str(args["campaign_id"])).get("id", ""))
	if wid.is_empty() and not args.has("view"):
		wid = WorldContext.world_id()            # the sidebar entry: the wiki of the current world
	if not wid.is_empty() and wid != _wid:
		_choose_world(wid)
		_hist = [""]
		_hist_i = 0
		_page_id = ""
		_refresh_all()
	if args.has("view"):
		_set_view(str(args["view"]))

# ================================================================ world and view

func _choose_world(wid: String) -> void:
	var worlds := Wiki.worlds()
	var ids := worlds.map(func(w: Dictionary) -> String: return str(w["id"]))
	if wid.is_empty() or not ids.has(wid):
		wid = WorldContext.world_id()
	if not ids.has(wid):
		wid = str(_prefs.get("world", ""))
	if not ids.has(wid):
		var cid := AppLinks.context_campaign()
		wid = str(Wiki.world_of(cid).get("id", "")) if not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() else ""
	if not ids.has(wid):
		wid = str(ids[0]) if not ids.is_empty() else ""
	if wid != _wid:
		_editor.flush()
		_wid = wid
		_cid = ""
		Wiki.watch(wid)
	_prefs["world"] = wid
	_write_prefs()


func _set_world(wid: String) -> void:
	if wid == _wid:
		return
	WorldContext.set_world(wid)                  # the world chosen here is the current one everywhere
	_choose_world(wid)
	_hist = [""]
	_hist_i = 0
	_page_id = ""
	_editing = false
	_refresh_all()


func _set_view(cid: String) -> void:
	if cid == _cid:
		return
	if not cid.is_empty() and not Wiki.campaigns_of(_wid).any(func(c: Dictionary) -> bool: return str(c["id"]) == cid):
		return
	if _editing:
		_toggle_edit()
	_cid = cid
	_refresh_all()


func _fill_header() -> void:
	var worlds := Wiki.worlds()
	UI.option_set_items(_world_opt, worlds.map(func(w: Dictionary) -> Array: return [str(w["name"]), str(w["id"])]), _wid)
	var views: Array = [[tr("GM view (everything)"), ""]]
	for c: Dictionary in Wiki.campaigns_of(_wid):
		views.append([tr("Players of “%s”") % str(c["name"]), str(c["id"])])
	UI.option_set_items(_view_opt, views, _cid)
	_view_opt.disabled = views.size() <= 1
	_phones.visible = not _cid.is_empty()
	_phones.set_pressed_no_signal(Wiki.phones_on(_cid))
	var n := Wiki.pages(_wid).size() if not _wid.is_empty() else 0
	var w := Wiki.get_world(_wid)
	_subtitle.text = "%s · %s" % [str(w.get("name", "")), tr("%d pages") % n if n != 1 else tr("1 page")] if not w.is_empty() else ""

# ================================================================ refresh

func _queue_refresh() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		if is_visible_in_tree():
			_refresh_all(true)).call_deferred()


func _refresh_all(soft: bool = false) -> void:
	var has_world := not _wid.is_empty() and not Wiki.get_world(_wid).is_empty()
	if not has_world and not Wiki.worlds().is_empty():
		_choose_world("")
		has_world = not _wid.is_empty()
	_empty.visible = not has_world
	_fill_header()
	_fill_tree()
	if not _page_id.is_empty() and not Notes.has_note(_page_id):
		_page_id = ""
		_editing = false
	if soft and _editing:
		_fill_crumb()
		return                                   # the editor keeps the page while the user writes
	_show_current()


## Page view or the graph of the world (wiki stage 5).
func set_graph(on: bool) -> void:
	if on and _editing:
		_editor.flush()
	_graph_on = on
	_prefs["graph"] = on
	_write_prefs()
	_show_current()


func _show_current() -> void:
	var has_world := not _wid.is_empty()
	var page := Notes.get_note(_page_id) if not _page_id.is_empty() else {}
	_editing = _editing and not page.is_empty()
	if _graph_on:
		_editing = false
	_home.visible = has_world and page.is_empty()
	_reader.visible = has_world and not page.is_empty() and not _editing
	_scroll.visible = has_world and not _editing and not _graph_on
	_edit_scroll.visible = has_world and _editing
	_graph.visible = has_world and _graph_on
	_graph_btn.set_pressed_no_signal(_graph_on)
	if _graph.visible:
		_graph.show_world(_wid, _cid, _page_id)
		_home.visible = false
		_reader.visible = false
	if _home.visible:
		_home.show_world(_wid, _cid)
	elif _reader.visible:
		var v := _scroll.scroll_vertical
		var same := str(_reader.note.get("id", "")) == _page_id
		_reader.show_page(page, _cid)
		if same:
			(func() -> void: _scroll.scroll_vertical = v).call_deferred()
	_edit_btn.visible = not page.is_empty() and not _graph_on
	_more_btn.visible = not page.is_empty() and not _graph_on
	_edit_btn.text = tr("Done") if _editing else tr("Edit")
	_edit_btn.icon = UI.icon("check" if _editing else "pencil", 16)
	_back.disabled = _hist_i <= 0
	_fwd.disabled = _hist_i >= _hist.size() - 1
	_fill_crumb()
	_select_in_tree()


func _fill_crumb() -> void:
	UI.clear(_crumb)
	var w := Wiki.get_world(_wid)
	if w.is_empty():
		return
	var chain: Array = []
	var page := Notes.get_note(_page_id) if not _page_id.is_empty() else {}
	var guard := 0
	var cur := page
	while not cur.is_empty() and guard < 8:
		chain.push_front(cur)
		var pt := Wiki.parent_title(cur)
		var pid := Wiki.find(_wid, pt) if not pt.is_empty() else ""
		cur = Notes.get_note(pid) if not pid.is_empty() and pid != str(cur["id"]) else {}
		guard += 1
	var wb := UI.button(str(w["name"]), "", func() -> void: _open_page(""), "Flat")
	wb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_crumb.add_child(wb)
	for p: Dictionary in chain:
		_crumb.add_child(UI.icon_rect("chevron-right", 12, AppTheme.FAINT))
		var id := str(p["id"])
		var b := UI.button(str(p["title"]), "", func() -> void: _open_page(id), "Flat")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_crumb.add_child(b)

# ================================================================ tree

func _fill_tree() -> void:
	_quiet = true
	_fill_tree_rows()
	_quiet = false


func _fill_tree_rows() -> void:
	_tree.clear()
	var root := _tree.create_item()
	if _wid.is_empty():
		return
	var q := _search.text.strip_edges().to_lower()
	var home := _tree.create_item(root)
	home.set_text(0, tr("Start page"))
	home.set_icon(0, UI.icon("house", 15, AppTheme.MUTED))
	home.set_metadata(0, "")
	var pages := Wiki.pages(_wid)
	for k: Array in Wiki.kinds(_wid):
		var key := str(k[0])
		var mine := pages.filter(func(p: Dictionary) -> bool:
			return Wiki.kind_of(p) == key and (q.is_empty() or str(p["title"]).to_lower().contains(q) or WikiText.body_of(p).to_lower().contains(q)))
		if not q.is_empty() and mine.is_empty():
			continue
		var g := _tree.create_item(root)
		g.set_text(0, "%s  (%d)" % [Wiki.kind_label(_wid, key), mine.size()])
		g.set_icon(0, UI.icon(str(k[2]), 15, AppTheme.ACCENT))
		g.set_metadata(0, "kind:" + key)
		g.set_selectable(0, false)
		g.set_custom_color(0, AppTheme.MUTED)
		g.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 1, false, tr("New page of this kind"))
		# places inside the place they lie in (only within the kind; while searching: flat)
		var by_title := {}
		for p: Dictionary in mine:
			by_title[str(p["title"]).strip_edges().to_lower()] = p
		var items := {}
		var placed := {}
		var add := func(self_ref: Callable, p: Dictionary, depth: int) -> TreeItem:
			var id := str(p["id"])
			if items.has(id):
				return items[id]
			var parent_item: TreeItem = g
			var pt := Wiki.parent_title(p).strip_edges().to_lower() if q.is_empty() else ""
			if not pt.is_empty() and by_title.has(pt) and str(by_title[pt]["id"]) != id and depth < 8 and not placed.has(id):
				placed[id] = true
				parent_item = self_ref.call(self_ref, by_title[pt], depth + 1)
			var it := _tree.create_item(parent_item)
			_page_item(it, p)
			items[id] = it
			return it
		for p: Dictionary in mine:
			add.call(add, p, 0)
		g.collapsed = _folded.has(key) and q.is_empty()


func _page_item(it: TreeItem, p: Dictionary) -> void:
	var id := str(p["id"])
	it.set_text(0, str(p["title"]))
	it.set_metadata(0, id)
	var bd := Wiki.badge(p)
	it.set_tooltip_text(0, str(bd[0]))
	if _cid.is_empty():
		return
	var state := Wiki.known(_cid, id)
	if state == "unknown":
		it.set_custom_color(0, AppTheme.FAINT)
		it.set_icon(0, UI.icon("eye-off", 13, AppTheme.FAINT))
		it.set_tooltip_text(0, "%s · %s" % [bd[0], I18n.t("Unknown##wiki")])
	else:
		it.set_icon(0, UI.icon(WikiPagePanel.STATE_ICONS[state], 13, WikiPagePanel.STATE_COLORS[state]))
		it.set_tooltip_text(0, "%s · %s" % [bd[0], I18n.t(WikiPagePanel.STATE_LABELS[state])])
		if state == "rumour":
			it.set_custom_color(0, WikiPagePanel.STATE_COLORS["rumour"])


func _select_in_tree() -> void:
	var it := _find_item(_tree.get_root(), _page_id)
	if it == null:
		_tree.deselect_all()
		return
	_quiet = true
	var up := it.get_parent()
	while up != null:
		up.collapsed = false
		up = up.get_parent()
	if not it.is_selected(0):
		it.select(0)
	_tree.scroll_to_item(it)
	_quiet = false


func _find_item(it: TreeItem, id: String) -> TreeItem:
	if it == null:
		return null
	if it != _tree.get_root() and str(it.get_metadata(0)) == id:
		return it
	var c := it.get_first_child()
	while c != null:
		var f := _find_item(c, id)
		if f != null:
			return f
		c = c.get_next()
	return null


func _on_tree_selected() -> void:
	var it := _tree.get_selected()
	if it == null or _quiet:
		return
	var meta := str(it.get_metadata(0))
	if meta.begins_with("kind:"):
		return
	if meta != _page_id:
		_open_page(meta)

# ================================================================ pages

## Open a page ("" = the start page of the world), remembered for back / forward.
func _open_page(id: String) -> void:
	if id == _page_id and not _hist.is_empty():
		_show_current()
		return
	_editor.flush()
	var page := Notes.get_note(id) if not id.is_empty() else {}
	if not page.is_empty() and Wiki.world_id_of(page) != _wid:
		_choose_world(Wiki.world_id_of(page))
		_fill_header()
		_fill_tree()
	_hist = _hist.slice(0, _hist_i + 1)
	if _hist.is_empty() or str(_hist.back()) != id:
		_hist.append(id)
	_hist_i = _hist.size() - 1
	_page_id = id
	if _editing and not page.is_empty():
		_editor.edit(page)
	_scroll.scroll_vertical = 0
	_show_current()


func _go(step: int) -> void:
	var i := clampi(_hist_i + step, 0, _hist.size() - 1)
	if i == _hist_i:
		return
	_editor.flush()
	_hist_i = i
	_page_id = str(_hist[i])
	if not _page_id.is_empty() and not Notes.has_note(_page_id):
		_page_id = ""
	if _editing and not _page_id.is_empty():
		_editor.edit(Notes.get_note(_page_id))
	_show_current()


func _toggle_edit() -> void:
	if _page_id.is_empty():
		return
	if _editing:
		_editor.flush()
		_editing = false
		_fill_tree()
	else:
		if not _cid.is_empty():
			_cid = ""                              # edit as the GM: everything shows
			_fill_header()
			_fill_tree()
		_editing = true
		_graph_on = false
		_editor.edit(Notes.get_note(_page_id))
	_show_current()


func _new_menu() -> void:
	if _wid.is_empty():
		return
	var items: Array = []
	for k: Array in Wiki.kinds(_wid):
		var key := str(k[0])
		items.append([Wiki.kind_label(_wid, key), str(k[2]), func() -> void: _new_page(key)])
	UI.context_menu(self, items)


func _new_page(kind_key: String) -> void:
	UI.prompt(self, tr("New %s") % Wiki.kind_label(_wid, kind_key), tr("Name"), "", func(title: String) -> void:
		var n := Wiki.new_page(_wid, kind_key, title)
		if n.is_empty():
			return
		_editing = false
		_fill_tree()
		_open_page(str(n["id"]))
		_toggle_edit())


func _page_menu() -> void:
	var page := Notes.get_note(_page_id)
	if page.is_empty():
		return
	var id := _page_id
	UI.context_menu(self, [
		[tr("Open in the notes"), "notebook-pen", func() -> void:
			_editor.flush()
			App.navigate("notes", {"note_id": id})],
		[tr("Delete page …"), "trash-2", func() -> void: _delete(page)],
	])


func _delete(page: Dictionary) -> void:
	if not WikiText.marker(page).is_empty():
		UI.alert(self, tr("Delete page"), tr("This place lies on a world map. Delete it on the map; its page goes with it."))
		return
	var npc_id := str(Wiki.field(page, "dmc_npc"))
	var npc := NpcStore.get_npc(npc_id) if not npc_id.is_empty() else {}
	var text := tr("Delete the NPC “%s” with its page? Linked notes stay.") % page["title"] if not npc.is_empty() \
		else tr("Delete the page “%s”? It goes to the trash; links to it stay as text.") % page["title"]
	UI.confirm(self, tr("Delete page"), text, func() -> void:
		_editing = false
		if not npc.is_empty():
			NpcStore.delete(npc_id)
		else:
			Notes.delete_note(str(page["id"]))
		_page_id = ""
		_hist = [""]
		_hist_i = 0
		_refresh_all(), tr("Delete"))

# ================================================================ header menu: templates

func _header_menu() -> void:
	UI.context_menu(self, [
		[tr("Templates of new pages …"), "file-text", _edit_templates],
		[tr("World page"), "globe", func() -> void: App.navigate("world", {"world_id": _wid})],
	])


## Dialog: the headings a new page of each kind starts with, for this world.
func _edit_templates() -> void:
	if _wid.is_empty():
		return
	var kinds: Array = Wiki.kinds(_wid).filter(func(k: Array) -> bool: return str(k[0]) != "npc")
	var texts := {}
	for k: Array in kinds:
		texts[str(k[0])] = Wiki.template(_wid, str(k[0]))
	var cur: Array = [str(kinds[0][0])]
	var edit := UI.text_edit(str(texts[cur[0]]), "", 240)
	edit.custom_minimum_size = UI.sv(460, 260)
	edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var opt := UI.option(kinds.map(func(k: Array) -> Array: return [Wiki.kind_label(_wid, str(k[0])), str(k[0])]), cur[0], func(v: Variant) -> void:
		texts[cur[0]] = edit.text
		cur[0] = str(v)
		edit.text = str(texts[cur[0]]))
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var reset := UI.button(tr("Built-in template"), "rotate-ccw", func() -> void: edit.text = Wiki.default_template(str(cur[0])), "Flat",
		tr("Back to the headings the app suggests"))
	var hint := UI.muted(tr("A new page of this kind starts with this text (Markdown). NPC pages have their own parts."), true)
	hint.custom_minimum_size.x = UI.s(460)       # a wrapping label: else the dialog grows to one word per line
	var box := UI.vbox([UI.hbox([UI.label(tr("Kind")), opt, UI.spacer(), reset], 8), edit, hint], 8)
	UI.dialog(self, tr("Templates of new pages"), box, func() -> void:
		texts[cur[0]] = edit.text
		for key: String in texts:
			var t := str(texts[key])
			Wiki.set_template(_wid, key, null if t.strip_edges() == Wiki.default_template(key).strip_edges() else t), tr("Save"), 520)

# ================================================================ prefs

func _load_prefs() -> void:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	_prefs = (all[App.workspace] as Dictionary).duplicate(true) if all is Dictionary and (all as Dictionary).get(App.workspace) is Dictionary else {}
	_folded.clear()
	for k: Variant in _prefs.get("folded", []):
		_folded[str(k)] = true


func _write_prefs() -> void:
	_prefs["folded"] = _folded.keys()
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var store: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	store[App.workspace] = _prefs.duplicate(true)
	App.set_setting(SETTINGS_KEY, store)
