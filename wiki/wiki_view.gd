extends Control
## Wiki view (view id "wiki"; plan docs/PLAN-wiki-merge.md §4): one place for the world's entries, the campaign's entries
## and the notes (the former views "Notes" and "Players & characters" lead here; players: the start screen).
##   header: world · current campaign · whose view (GM / the players of the campaign) · on the phones · graph · ⋯ · + New
##   left:   WikiList (categories, smart folders, folders, places nested, filters) in a side panel that folds to a narrow
##           bar (AppSidePane)
##   right:  back / forward / start page / where it lies · Edit | Done · the entry (WikiPage) or the start page (WikiHome)
##           or the graph of the world
##
## open(args): {world_id} | {page_id[, edit = true]} | {note_id} (= page_id) | {campaign_id} (its world, current) |
##             {view = campaign id ("" = the GM)} | {panel = "sync"} | {character_id} | {npc_id} | {graph = true}
##             (a character's / NPC's page is made when it has none) |
##             {smart_folder = id[, world_id]} | {folder = "<category id>|<rel>"[, world_id]}: that smart folder / normal
##             folder: the list unfolds, marks and scrolls to it, the right side shows its entries as the gallery with
##             the folder's name as the title (⌘K, the wiki panel in Play; the same as "Show as gallery" of the list)

const SETTINGS_KEY := "wiki_view"

var _wid := ""
var _cid := ""                           # the current campaign of the world ("" = none)
var _players := ""                       # "" = the GM's view; else what the players of this campaign know
var _page_id := ""                       # "" = start page
var _editing := false
var _hist: Array = [""]
var _hist_i := 0
var _prefs: Dictionary = {}
var _queued := false
var _ours: Dictionary = {}                # ids of the entries of the world at the last refresh
var _looks: Dictionary = {}               # character id -> hash of what the wiki may show of it (see _shows_change)
var _report_shown := false

var _subtitle: Label
var _world_opt: OptionButton
var _camp_opt: OptionButton
var _view_opt: OptionButton
var _phones: CheckButton
var _list: WikiList
var _side: AppSidePane
var _crumb_scroll: ScrollContainer
var _side_badge: Label
var _back: Button
var _fwd: Button
var _crumb: HBoxContainer
var _edit_btn: Button
var _graph_btn: Button
var _graph: WikiGraphPanel
var _graph_on := false
var _gallery_btn: Button
var _gallery: WikiGallery
var _gallery_on := false
var _gallery_src := ""                   # the gallery shows a folder of the list (WikiList meta), "" = the listed entries
var _scroll: ScrollContainer
var _home: WikiHome
var _page: WikiPage
var _empty: Control
var _banner: Control


func _ready() -> void:
	_load_prefs()
	# ---- header
	_subtitle = UI.muted("")
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_world_opt = UI.option([], null, func(v: Variant) -> void: _set_world(str(v)))
	_world_opt.tooltip_text = tr("World")
	_camp_opt = UI.option([], null, func(v: Variant) -> void: _set_campaign(str(v)))
	_camp_opt.tooltip_text = tr("Current campaign: its entries show with the world's, and what its players know")
	_view_opt = UI.option([], null, func(v: Variant) -> void: _set_view(str(v)))
	_view_opt.tooltip_text = tr("Whose view: yours (everything) or what the players of the campaign know")
	for o: OptionButton in [_world_opt, _camp_opt, _view_opt]:
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		o.fit_to_longest_item = false
		o.clip_text = true
		o.custom_minimum_size.x = UI.s(150)
	_phones = UI.toggle(tr("On the phones"), false, func(on: bool) -> void:
		if not _cid.is_empty():
			Wiki.set_phones(_cid, on)
			_phones.set_pressed_no_signal(Wiki.phones_on(_cid)))
	_phones.tooltip_text = tr("The players' phones show “What we know”: the pages this campaign knows (rumours by title only), never the parts only for you")
	_graph_btn = UI.button(tr("Graph"), "waypoints", func() -> void: set_graph(not _graph_on), "", tr("All entries of the world and how they are connected"))
	_graph_btn.toggle_mode = true
	_gallery_btn = UI.button(tr("Gallery"), "layout-grid", func() -> void: set_gallery(not _gallery_on), "",
		tr("The entries of the list as picture cards"))
	_gallery_btn.toggle_mode = true
	_gallery_btn.name = "GalleryButton"
	var more := UI.icon_button("ellipsis", tr("More actions"), _header_menu)
	more.name = "WikiMenu"
	var new_btn := UI.primary(tr("New"), "plus", _new_menu)
	new_btn.name = "NewEntry"
	var header := UI.header_with(UI.header_titles(tr("Wiki"), _subtitle), [UI.icon_rect("globe", 16, AppTheme.MUTED), _world_opt,
		UI.icon_rect("scroll", 16, AppTheme.MUTED), _camp_opt, UI.icon_rect("eye", 16, AppTheme.MUTED), _view_opt, _phones, _gallery_btn, _graph_btn, more, new_btn])
	# ---- list
	_list = WikiList.new()
	_list.prefs = (_prefs.get("list", {}) as Dictionary).duplicate() if _prefs.get("list") is Dictionary else {}
	for k: Variant in _prefs.get("folded", []):
		_list.folded[str(k)] = true
	_list.open_page.connect(_open_page)
	_list.new_page.connect(_new_page)
	_list.new_page_in.connect(func(key: String, rel: String) -> void: _new_page(key, rel))
	_list.new_page_below.connect(func(key: String, parent_id: String) -> void: _new_page(key, "", parent_id))
	_list.show_folder.connect(show_folder)
	_list.files_on_page.connect(func(id: String, files: PackedStringArray) -> void:
		if id == _page_id and _page.visible:
			_page.drop_pictures(files)
		else:
			WikiImages.take_files(id, files, Callable(), func(n: int) -> void:
				var title := str(Notes.get_note(id).get("title", ""))
				App.toast(tr("%d pictures added to “%s”.") % [n, title] if n != 1 else tr("Picture added to “%s”.") % title, "success" if n > 0 else "warning")))
	_list.folded_changed.connect(_write_prefs)
	_list.shown_changed.connect(func() -> void:
		if _gallery_on and _gallery.visible:
			if not _gallery_src.is_empty() and not _list.has_folder(_gallery_src):
				_show_current()                  # the folder is gone (deleted, renamed): its gallery ends
			else:
				_fill_gallery())
	# ---- right
	_back = UI.icon_button("arrow-left", tr("Back"), func() -> void: _go(-1))
	_fwd = UI.icon_button("arrow-right", tr("Forward"), func() -> void: _go(1))
	var home := UI.icon_button("house", tr("Start page of the world"), func() -> void: _open_page(""))
	_crumb = UI.hbox([], 4)
	_crumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# a long path must not widen the page (the side panel would lose its width): it scrolls, the entry itself in sight
	_crumb_scroll = UI.scroll(_crumb, true)
	_crumb_scroll.name = "Crumbs"
	_crumb_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_crumb_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_crumb_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumb_scroll.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_crumb_scroll.get_h_scroll_bar().changed.connect(func() -> void:
		_crumb_scroll.set_deferred("scroll_horizontal", int(_crumb_scroll.get_h_scroll_bar().max_value)))
	_edit_btn = UI.button(tr("Edit"), "pencil", _toggle_edit, "", tr("Edit the entry here (fields, texts, tabs)"))
	_edit_btn.name = "EditButton"
	var bar := UI.hbox([_back, _fwd, home, UI.sep(true), _crumb_scroll, _edit_btn], 6)
	_home = WikiHome.new()
	_home.open_page.connect(_open_page)
	_home.new_page.connect(_new_page)
	_page = WikiPage.new()
	_page.open_page.connect(_open_page)
	_page.saved.connect(func() -> void: _queue_refresh())
	_page.menu_requested.connect(_page_menu)
	_page.edit_requested.connect(func() -> void:
		if not _editing:
			_toggle_edit())
	_page.edit_template.connect(_edit_template)
	_gallery = WikiGallery.new()
	_gallery.visible = false
	_gallery.open_page.connect(func(id: String) -> void:
		set_gallery(false)
		_open_page(id))
	var holder := UI.vbox([_home, _page, _gallery], 0)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(UI.margin(holder, 6, 10, 6))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	FileDrop.on(_scroll, func(files: PackedStringArray) -> bool: return _page.is_visible_in_tree() and _page.drop_pictures(files))
	_empty = UI.empty_state("book", tr("No world yet"), tr("A world holds the wiki of its campaigns. Make a campaign or a world first."),
		tr("Go to the world"), func() -> void: App.navigate("world", {}))
	_graph = WikiGraphPanel.new()
	_graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph.visible = false
	_graph.open_page.connect(func(id: String) -> void:
		set_graph(false)
		_open_page(id))
	_graph.selected.connect(func(id: String) -> void:
		if id != _page_id:
			_page_id = id
			_push_hist(id)
			_fill_crumb()
			_list.set_current(id))
	_banner = UI.vbox([], 0)
	var right := UI.panel(UI.vbox([_banner, bar, UI.sep(), _scroll, _graph, _empty], 8), "Card")
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the list in a side panel that folds to a narrow bar: search and filter on it
	_side = AppSidePane.new()
	_side.width = float(_prefs.get("side_w", _side.default_w))
	_side.pinned = bool(_prefs.get("side_pinned", true))
	_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar_search := UI.icon_button("search", tr("Filter entries …"), func() -> void:
		_side.slide_out()
		_list.focus_filter())
	var bar_filter := UI.icon_button("filter", tr("Filters"), func() -> void:
		_side.slide_out()
		_list.show_filters(true))
	for b: Button in [bar_search, bar_filter]:
		b.focus_mode = Control.FOCUS_NONE
	_side_badge = WikiList.count_badge(bar_filter)
	_side.setup(_list, right, [bar_search, bar_filter])
	_side.changed.connect(func() -> void:
		_prefs["side_w"] = _side.width
		_prefs["side_pinned"] = _side.pinned
		_write_prefs())
	_list.shown_changed.connect(_fill_side)
	add_child(UI.full_rect(UI.margin(UI.vbox([header, _side], 12), 20, 24, 18)))
	Notes.changed.connect(func(id: String) -> void:
		if not _elsewhere(id):
			_queue_refresh())
	Wiki.bus().changed.connect(func(w: String) -> void:
		if w.is_empty() or _wid.is_empty() or w == _wid:
			_queue_refresh()
		elif is_visible_in_tree():
			_fill_header.call_deferred())        # another world: only its name may stand in the header
	ArtPacks.hub().changed.connect(_queue_refresh)
	WorldContext.bus().changed.connect(func() -> void:
		if WorldContext.world_id() != _wid or WorldContext.campaign_id(_wid) != _cid:
			_choose_world(WorldContext.world_id())
			_refresh_all())
	Campaigns.changed.connect(func(kind: String, id: String) -> void:
		var sheet := _page.shown_sheet()
		if sheet != null and (kind == "character" or kind == "player"):
			sheet.call("sync", kind, id)
			# the sheet follows its own character in place: no rebuild while the GM types in it
			if kind == "character" and id == str(sheet.call("current_id")) and not Campaigns.get_character(id).is_empty():
				return
		if kind == "campaign" or kind == "character" and _shows_change(id):
			_queue_refresh())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_page.flush()
		else:
			_queue_refresh()
			_maybe_report())
	_choose_world("")
	_graph_on = bool(_prefs.get("graph", false))
	_refresh_all()
	_maybe_report.call_deferred()


func open(args: Dictionary) -> void:
	if not is_node_ready():
		await ready
	if str(args.get("panel", "")) == "sync":
		SyncPanel.open(self)
	if args.has("smart_folder") or args.has("folder"):
		_open_folder(args)
		return
	var pid := str(args.get("page_id", args.get("note_id", "")))
	if pid.is_empty() and not str(args.get("character_id", "")).is_empty():     # its page, made when missing
		pid = PlayerWindow.character_page(str(args["character_id"]), str(args.get("campaign_id", "")))
	if pid.is_empty() and not str(args.get("npc_id", "")).is_empty():
		pid = NpcStore.ensure_page(str(args["npc_id"]))
	var page := Notes.get_note(pid) if not pid.is_empty() else {}
	if not page.is_empty() and Wiki.is_page(page):
		_graph_on = bool(args.get("graph", false))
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
	var camp := str(args.get("campaign_id", ""))
	if wid.is_empty() and not camp.is_empty():
		wid = str(Wiki.world_of(camp).get("id", ""))
	if wid.is_empty() and not args.has("view"):
		wid = WorldContext.world_id()
	if not wid.is_empty() and wid != _wid:
		_choose_world(wid)
		_hist = [""]
		_hist_i = 0
		_page_id = ""
	if not camp.is_empty() and camp != _cid and Wiki.campaigns_of(_wid).any(func(c: Dictionary) -> bool: return str(c["id"]) == camp):
		_cid = camp
	if args.has("view"):
		_set_view(str(args["view"]))
	if args.has("graph"):
		_graph_on = bool(args["graph"])
	_refresh_all()
	if not str(args.get("new", "")).is_empty() and WikiTpl.exists(_wid, str(args["new"])):
		_new_page(str(args["new"]))
	elif bool(args.get("templates", false)):
		_edit_template("")


## open({smart_folder = id | folder = "<category id>|<rel>"}): the folder's world (world_id; else the world that has
## the smart folder, else the current one), then its entries as the gallery.
func _open_folder(args: Dictionary) -> void:
	var wid := str(args.get("world_id", ""))
	var smart := args.has("smart_folder")
	var meta := WikiList.META_SMART + str(args["smart_folder"]) if smart else WikiList.META_FOLDER + str(args["folder"])
	if wid.is_empty() and smart:
		wid = _world_with_smart(str(args["smart_folder"]))
	if wid.is_empty():
		wid = _wid if not _wid.is_empty() else WorldContext.world_id()
	if not wid.is_empty() and wid != _wid:
		_choose_world(wid)
		_hist = [""]
		_hist_i = 0
		_page_id = ""
	var camp := str(args.get("campaign_id", ""))
	if not camp.is_empty() and camp != _cid and Wiki.campaigns_of(_wid).any(func(c: Dictionary) -> bool: return str(c["id"]) == camp):
		_cid = camp
	if args.has("view"):
		_set_view(str(args["view"]))
	_refresh_all()
	if not _list.has_folder(meta):
		App.toast(tr("This smart folder does not exist any more.") if smart else tr("This folder does not exist any more."), "warning")
		return
	show_folder(meta)


## The world that has the smart folder (the shown one first; "" = none).
func _world_with_smart(id: String) -> String:
	if not _wid.is_empty() and not WikiSmart.get_folder(_wid, id).is_empty():
		return _wid
	for w: Dictionary in Wiki.worlds():
		if not WikiSmart.get_folder(str(w["id"]), id).is_empty():
			return str(w["id"])
	return ""


## The entries of a folder of the list (WikiList.META_SMART + id | META_FOLDER + "<category id>|<rel>") as the gallery
## with the folder's name as its title; the list unfolds and marks the folder. The gallery button or opening an entry
## ends it.
func show_folder(meta: String) -> void:
	if _editing:
		_page.flush()
		_editing = false
	_gallery_src = meta
	_gallery_on = true
	_graph_on = false
	_list.mark_folder(meta)
	_show_current()


## The folder the gallery shows ("" = the listed entries).
func gallery_folder() -> String:
	return _gallery_src if _gallery_on else ""


func _fill_gallery() -> void:
	if _gallery_src.is_empty():
		_gallery.show_pages(_wid, _list.shown_pages())
	else:
		_gallery.show_pages(_wid, _list.folder_pages(_gallery_src), _list.folder_title(_gallery_src), _gallery_src.begins_with(WikiList.META_SMART))

# ================================================================ world, campaign, view

func _choose_world(wid: String) -> void:
	var worlds := Wiki.worlds()
	var ids := worlds.map(func(w: Dictionary) -> String: return str(w["id"]))
	if wid.is_empty() or not ids.has(wid):
		wid = WorldContext.world_id()
	if not ids.has(wid):
		wid = str(_prefs.get("world", ""))
	if not ids.has(wid):
		wid = str(ids[0]) if not ids.is_empty() else ""
	if wid != _wid:
		_page.flush()
		_wid = wid
		_players = ""
		_editing = false
		_gallery_src = ""
		Wiki.watch(wid)
	_cid = WorldContext.campaign_id(wid) if not wid.is_empty() else ""
	_prefs["world"] = wid
	_write_prefs()


func _set_world(wid: String) -> void:
	if wid == _wid:
		return
	WorldContext.set_world(wid)
	_choose_world(wid)
	_hist = [""]
	_hist_i = 0
	_page_id = ""
	_refresh_all()


func _set_campaign(cid: String) -> void:
	if cid == _cid:
		return
	_page.flush()
	if not cid.is_empty():
		WorldContext.set_campaign(cid)
	_cid = cid
	if not _players.is_empty():
		_players = cid
	_refresh_all()


func _set_view(cid: String) -> void:
	if cid == _players:
		return
	if not cid.is_empty() and not Wiki.campaigns_of(_wid).any(func(c: Dictionary) -> bool: return str(c["id"]) == cid):
		return
	if _editing:
		_toggle_edit()
	_players = cid
	if not cid.is_empty():
		_cid = cid
	_refresh_all()


func _fill_header() -> void:
	UI.option_set_items(_world_opt, WorldContext.worlds().map(func(w: Dictionary) -> Array: return [str(w["name"]), str(w["id"])]), _wid)
	var camps: Array = [[tr("No campaign"), ""]]
	for c: Dictionary in Wiki.campaigns_of(_wid):
		camps.append([str(c["name"]), str(c["id"])])
	UI.option_set_items(_camp_opt, camps, _cid)
	_camp_opt.disabled = camps.size() <= 1
	var views: Array = [[tr("GM view (everything)"), ""]]
	if not _cid.is_empty():
		views.append([tr("What the players know"), _cid])
	UI.option_set_items(_view_opt, views, _players)
	_view_opt.disabled = views.size() <= 1
	_phones.visible = not _cid.is_empty()
	_phones.set_pressed_no_signal(Wiki.phones_on(_cid))
	var n := Wiki.pages(_wid).size() if not _wid.is_empty() else 0
	var w := Wiki.get_world(_wid)
	_subtitle.text = "%s · %s" % [str(w.get("name", "")), tr("%d entries") % n if n != 1 else tr("1 entry")] if not w.is_empty() else ""

# ================================================================ refresh

## The number of entries below the list, the number of filters on the narrow bar.
func _fill_side() -> void:
	_side.status.text = _list.count_text()
	WikiList.set_badge(_side_badge, _list.filter_count())


## Is it an entry of another world (and was none of ours at the last refresh)?
func _elsewhere(id: String) -> bool:
	if id.is_empty() or _wid.is_empty() or _ours.has(id):
		return false
	var n := Notes.get_note(id)
	return not n.is_empty() and Wiki.is_page(n) and Wiki.world_id_of(n) != _wid


## Did a character change in something the wiki may show? Hit points and conditions in play do not count: only the party
## table (it follows by itself) and the players' view of the character's own entry show them.
func _shows_change(id: String) -> bool:
	var ch := Campaigns.get_character(id) if not id.is_empty() else {}
	if ch.is_empty() or str(Wiki.field(_page.note, TypeLinks.CHARACTER_KEY)) == id:
		return true
	var look := _look_of(ch)
	var same: bool = _looks.get(id, 0) == look
	_looks[id] = look
	return not same


static func _look_of(ch: Dictionary) -> int:
	var c := ch.duplicate()
	for k: String in ["hp", "hp_temp", "conditions", "death_saves", "updated"]:
		c.erase(k)
	return hash(c)


func _queue_refresh() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		if is_visible_in_tree():
			_refresh_all(true)).call_deferred()


func _refresh_all(soft: bool = false) -> void:
	SlowLog.mark("wiki: refresh")
	var has_world := not _wid.is_empty() and not Wiki.get_world(_wid).is_empty()
	if not has_world and not Wiki.worlds().is_empty():
		_choose_world("")
		has_world = not _wid.is_empty()
	_empty.visible = not has_world
	_fill_header()
	_fill_banner()
	_list.show_world(_wid, _cid, _players, _page_id)
	_ours.clear()
	for p: Dictionary in Wiki.pages(_wid):
		_ours[str(p["id"])] = true
	for ch: Dictionary in Campaigns.characters_of_campaign(_cid) if not _cid.is_empty() else []:
		_looks[str(ch["id"])] = _look_of(ch)
	if not _page_id.is_empty() and not Notes.has_note(_page_id):
		_page_id = ""
		_editing = false
	if soft and _editing:
		_page.follow_outside()
		_fill_crumb()
		return                                   # the page keeps its editors while the GM writes
	_show_current()


func set_gallery(on: bool) -> void:
	if on and _editing:
		_page.flush()
		_editing = false
	_gallery_on = on
	_gallery_src = ""
	if on:
		_graph_on = false
	_show_current()


func set_graph(on: bool) -> void:
	if on and _editing:
		_page.flush()
		_editing = false
	if on:
		_gallery_on = false
	_graph_on = on
	_prefs["graph"] = on
	_write_prefs()
	_show_current()


func _show_current() -> void:
	var has_world := not _wid.is_empty()
	if _gallery_on and not _gallery_src.is_empty() and not _list.has_folder(_gallery_src):
		_gallery_on = false                      # the folder whose gallery was shown is gone
		_gallery_src = ""
	var page := Notes.get_note(_page_id) if not _page_id.is_empty() else {}
	_editing = _editing and not page.is_empty() and _players.is_empty()
	if _graph_on:
		_editing = false
	if _gallery_on:
		_editing = false
	_home.visible = has_world and page.is_empty() and not _graph_on and not _gallery_on
	_page.visible = has_world and not page.is_empty() and not _graph_on and not _gallery_on
	_gallery.visible = has_world and _gallery_on and not _graph_on
	_scroll.visible = has_world and not _graph_on
	_graph.visible = has_world and _graph_on
	_graph_btn.set_pressed_no_signal(_graph_on)
	_gallery_btn.set_pressed_no_signal(_gallery_on)
	if _gallery.visible:
		_fill_gallery()
	if _graph.visible:
		_graph.show_world(_wid, _players, _page_id)
	if _home.visible:
		_home.show_world(_wid, _players)
	elif _page.visible and (_editing or not _page.is_current(_page_id, _players, _cid)):
		var v := _scroll.scroll_vertical
		var same := str(_page.note.get("id", "")) == _page_id and _page.editing == _editing
		_page.show_page(page, _players, _cid, _editing)
		if same:
			(func() -> void: _scroll.scroll_vertical = v).call_deferred()
	_edit_btn.visible = not page.is_empty() and not _graph_on and not _gallery_on and _players.is_empty()
	_edit_btn.text = tr("Done") if _editing else tr("Edit")
	_edit_btn.icon = UI.icon("check" if _editing else "pencil", 16)
	_back.disabled = _hist_i <= 0
	_fwd.disabled = _hist_i >= _hist.size() - 1
	_fill_crumb()
	if _gallery.visible and not _gallery_src.is_empty():
		_list.mark_folder(_gallery_src, false)
	else:
		_list.set_current(_page_id)


func _fill_crumb() -> void:
	UI.clear(_crumb)
	var w := Wiki.get_world(_wid)
	if w.is_empty():
		return
	var chain: Array = []
	var cur := Notes.get_note(_page_id) if not _page_id.is_empty() else {}
	var guard := 0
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
		var t := WikiTpl.get_tpl(_wid, Wiki.kind_of(p))
		var b := UI.button(str(p["title"]), str(t.get("icon", "")), func() -> void: _open_page(id), "Flat")
		b.add_theme_constant_override("icon_max_width", UI.s(15))
		b.add_theme_color_override("icon_normal_color", AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_crumb.add_child(b)

# ================================================================ pages

func _push_hist(id: String) -> void:
	_hist = _hist.slice(0, _hist_i + 1)
	if _hist.is_empty() or str(_hist.back()) != id:
		_hist.append(id)
	_hist_i = _hist.size() - 1


func _open_page(id: String) -> void:
	SlowLog.mark("wiki: open an entry")
	_gallery_on = false
	_gallery_src = ""
	if id == _page_id and not _hist.is_empty():
		_show_current()
		return
	_page.flush()
	var page := Notes.get_note(id) if not id.is_empty() else {}
	if not page.is_empty() and not Wiki.is_page(page):
		App.toast(tr("“%s” is not an entry of the wiki.") % str(page.get("title", "")), "warning")
		return
	if not page.is_empty() and Wiki.world_id_of(page) != _wid:
		_choose_world(Wiki.world_id_of(page))
		_fill_header()
	_push_hist(id)
	_page_id = id
	if _graph_on:
		_graph_on = false
	_scroll.scroll_vertical = 0
	if not _list.shows(_wid, _cid, _players):
		_list.show_world(_wid, _cid, _players, _page_id)   # another world: its rows (the same: _show_current marks the row)
	_show_current()


func _go(step: int) -> void:
	var i := clampi(_hist_i + step, 0, _hist.size() - 1)
	if i == _hist_i:
		return
	_page.flush()
	_hist_i = i
	_page_id = str(_hist[i])
	if not _page_id.is_empty() and not Notes.has_note(_page_id):
		_page_id = ""
	_show_current()


## Is the entry read only because its world is protected? Entries of a single campaign are not.
func _guarded(page: Dictionary) -> bool:
	return str(page.get("campaign", "")).is_empty() and WorldPrefs.refuse(_wid)


func _toggle_edit() -> void:
	if _page_id.is_empty():
		return
	if _editing:
		_page.flush()
		_editing = false
	elif _guarded(Notes.get_note(_page_id)):
		return
	else:
		_players = ""
		_editing = true
		_graph_on = false
		_fill_header()
	_show_current()


func _new_menu() -> void:
	if _wid.is_empty():
		return
	var items: Array = []
	for cat: Dictionary in WikiTpl.categories(_wid):
		var keys: Array = (cat["templates"] as Array).filter(func(k: String) -> bool: return WikiTpl.is_on(_wid, k))
		if keys.is_empty():
			continue
		if not items.is_empty():
			items.append(null)
		for k: String in keys:
			var t := WikiTpl.get_tpl(_wid, k)
			items.append([tr(str(t["label"])), str(t.get("icon", "file-text")), func() -> void: _new_page(k)])
	UI.context_menu(self, items)


## "New …": name and "applies to", then the entry opens to be edited. rel: made inside that folder of the template's
## category ("New entry here …" of a folder in the list). below: put below that entry (WikiNest), by default in its campaign.
func _new_page(key: String, rel: String = "", below: String = "") -> void:
	var t := WikiTpl.get_tpl(_wid, key)
	var scope_opt := UI.option([[tr("The whole world"), ""]], "")
	scope_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if not _cid.is_empty():
		UI.option_set_items(scope_opt, [[tr("The whole world"), ""], [tr("Only the campaign “%s”") % str(Campaigns.get_campaign(_cid).get("name", "")), _cid]],
			_cid if WikiScope.default_scope(_wid, key, _cid) == "campaign" or not below.is_empty() and str(Notes.get_note(below).get("campaign", "")) == _cid else "")
	var name_edit := UI.line_edit(tr("Name"))
	name_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var box := UI.vbox([UI.label(tr("Name")), name_edit, UI.label(tr("Applies to")), scope_opt], 6)
	var make := func() -> void:
		if str(UI.option_value(scope_opt)).is_empty() and WorldPrefs.refuse(_wid):
			return
		var n := make_entry(key, name_edit.text, str(UI.option_value(scope_opt)), rel, below)
		if n.is_empty():
			return
		_open_page(str(n["id"]))
		if not _editing:
			_toggle_edit()
	name_edit.text_submitted.connect(func(_x: String) -> void:
		var d := name_edit.get_parent().get_parent()
		while d != null and not (d is AcceptDialog):
			d = d.get_parent()
		if d != null:
			(d as AcceptDialog).hide()
		make.call())
	UI.dialog(self, tr("New %s") % tr(str(t.get("label", key))), box, make, tr("Create"), 380)
	name_edit.grab_focus.call_deferred()


## A new entry of template key in the world (scope_cid "") or a campaign, inside the folder rel of its category ("" =
## the top) or below another entry. -> the entry ({} = not made).
func make_entry(key: String, title: String, scope_cid: String = "", rel: String = "", below: String = "") -> Dictionary:
	var n := Wiki.new_entry(_wid, key, title, scope_cid)
	if not n.is_empty() and not below.is_empty():
		_list.put_below([str(n["id"])], below)
		return Notes.get_note(str(n["id"]))
	if n.is_empty() or rel.strip_edges().is_empty():
		return n
	if WikiFolders.move_pages(_wid, [str(n["id"])], rel, WikiTpl.category_of(_wid, key)) > 0:
		n = Notes.get_note(str(n["id"]))
	return n


func _page_menu() -> void:
	var page := Notes.get_note(_page_id)
	if page.is_empty():
		return
	var id := _page_id
	var items: Array = [
		[tr("Duplicate"), "copy", func() -> void:
			_page.flush()
			var copy := Wiki.duplicate_entry(id)
			if not copy.is_empty():
				_open_page(str(copy["id"]))],
		[tr("Export as Markdown …"), "upload", func() -> void:
			_page.flush()
			WikiTools.export_markdown(self, [id])],
		[tr("Clean up formatting …"), "wand-sparkles", func() -> void:
			_page.flush()
			WikiTools.clean_formatting(self, [id])],
		[tr("Print …"), "file-text", func() -> void:
			_page.flush()
			_print([id], str(page["title"]))],
		[tr("Open in Obsidian"), "external-link", func() -> void: WikiTools.open_in_obsidian(id)],
		[tr("Show in Finder"), "folder-open", func() -> void: UI.reveal(str(page.get("path", "")))],
	]
	if WikiTools.has_conflict(id):
		items.append([tr("Resolve sync conflict …"), "triangle-alert", func() -> void: WikiTools.resolve_conflict(self, id)])
	items.append(null)
	items.append([tr("Delete …"), "trash-2", func() -> void: _delete(page)])
	UI.context_menu(self, items)


## Print view in the browser: the GM version, or what the players of the current campaign know.
func _print(ids: Array, title: String) -> void:
	WikiTools.print_entries(self, ids, title, _players, _cid)


func _delete(page: Dictionary) -> void:
	if _guarded(page):
		return
	if not WikiText.marker(page).is_empty():
		UI.confirm(self, tr("Delete entry"), tr("“%s” is on a world map. Delete the entry and take it off the map too?") % page["title"], func() -> void:
			_editing = false
			var id := str(page["id"])
			Atlas.remove_by_page(Wiki.world_id_of(page), id)
			Notes.delete_note(id)
			_after_delete(), tr("Delete"))
		return
	var npc_id := str(Wiki.field(page, "dmc_npc"))
	var npc := NpcStore.get_npc(npc_id) if not npc_id.is_empty() else {}
	var text := tr("Delete the NPC “%s” with its page? Linked notes stay.") % page["title"] if not npc.is_empty() \
		else tr("Delete the entry “%s”? It goes to the trash; links to it stay as text.") % page["title"]
	UI.confirm(self, tr("Delete entry"), text, func() -> void:
		_editing = false
		if not npc.is_empty():
			NpcStore.delete(npc_id)
		else:
			Notes.delete_note(str(page["id"]))
		_after_delete(), tr("Delete"))


func _after_delete() -> void:
	_page_id = ""
	_hist = [""]
	_hist_i = 0
	_refresh_all()

# ================================================================ header menu

func _header_menu() -> void:
	var listed := func() -> Array:
		return _list.visible_pages().map(func(p: Dictionary) -> String: return str(p["id"]))
	var items: Array = [
		[tr("Templates & categories …"), "settings", func() -> void: _edit_template("")],
		[tr("Sync targets …"), "cloud", func() -> void:
			_page.flush()
			SyncPanel.open(self)],
		null,
		[tr("Print the listed entries …"), "file-text", func() -> void:
			_page.flush()
			var ids: Array = _list.shown_pages().map(func(p: Dictionary) -> String: return str(p["id"]))
			_print(ids, str(Wiki.get_world(_wid).get("name", "")))],
		[tr("Export the listed entries as Markdown …"), "upload", func() -> void:
			_page.flush()
			WikiTools.export_markdown(self, listed.call())],
		[tr("Clean up formatting of the listed entries …"), "wand-sparkles", func() -> void:
			_page.flush()
			WikiTools.clean_formatting(self, listed.call())],
		[tr("Clean up unused pictures …"), "image", func() -> void: WikiTools.clean_up_pictures(self, _cid)],
		[tr("Show the world's folder in Finder"), "folder-open", func() -> void:
			UI.reveal(Notes.folder_path("", str(Wiki.get_world(_wid).get("folder", ""))))],
		[tr("Re-read from disk"), "refresh-cw", func() -> void:
			_page.flush()
			WikiTools.reread()],
		null,
		[tr("Players …"), "users", func() -> void: App.navigate("dashboard", {"tab": "players"})],
		[tr("Monsters in the compendium …"), "skull", func() -> void: App.navigate("compendium", {"type": "monster"})],
		null,
		[tr("What the merge changed …"), "history", func() -> void: show_report(true)],
		[tr("World page"), "globe", func() -> void: App.navigate("world", {"world_id": _wid})],
	]
	if not _players.is_empty():
		# the export copies the note files as they are (GM parts, secrets): not from the players' view
		items = items.filter(func(i: Variant) -> bool: return i == null or str((i as Array)[0]) != tr("Export the listed entries as Markdown …"))
	UI.context_menu(self, items)


## The template editor (stage E4); key "" = the overview of all templates and categories.
func _edit_template(key: String) -> void:
	_page.flush()
	WikiTplEditor.open(self, _wid, key)

# ================================================================ the merge: report, paused

func _fill_banner() -> void:
	UI.clear(_banner)
	if not WikiMerge.paused():
		return
	var text := UI.label(tr("Wiki, notes and characters are not merged: the merge was undone and waits."))
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var go := UI.button(tr("Merge now"), "play", func() -> void:
		UI.confirm(self, tr("Merge now"), tr("Merge wiki, notes and characters again? A backup is made first."), func() -> void:
			WikiMerge.resume()
			_report_shown = false
			_refresh_all()
			show_report(false), tr("Merge")))
	var p := UI.panel(UI.margin(UI.hbox([UI.icon_rect("pause", 16, AppTheme.WARNING), text, go], 8), 8), "Card")
	_banner.add_child(p)
	_banner.add_child(UI.spacer(4))


func _maybe_report() -> void:
	if _report_shown or not is_visible_in_tree():
		return
	var r := WikiMerge.report()
	if r.is_empty() or bool(r.get("seen", false)):
		return
	_report_shown = true
	show_report(false)


## The report of the last merge: what changed, with "Undo the merge".
func show_report(always: bool) -> void:
	var r := WikiMerge.report()
	if r.is_empty():
		if always:
			UI.alert(self, tr("Merge of wiki and notes"), tr("There is no report of a merge."))
		return
	# a report of a later update alone (population as a number, WikiMigrate step 10) has no merge to undo
	var after := bool(r.get("after_merge", false)) and str(r.get("backup", "")).is_empty()
	var box := UI.vbox([], 6)
	var intro := UI.paragraph(tr("This update of the app changed the wiki. A backup of everything before lies in the workspace's backups folder.") if after
		else tr("Wiki, notes and “Players & characters” are one wiki now. This is what the app changed. A backup of everything before lies in the workspace's backups folder."))
	intro.custom_minimum_size.x = UI.s(520)
	box.add_child(intro)
	var groups := {}
	var order: Array = []
	for e: Dictionary in r.get("entries", []):
		var k := str(e.get("kind", ""))
		if not groups.has(k):
			groups[k] = []
			order.append(k)
		(groups[k] as Array).append(e)
	if groups.has("population") or after:
		var pop := UI.paragraph(tr("Population is a number field now: written numbers became numbers, anything else written there stays as a note next to it."))
		pop.custom_minimum_size.x = UI.s(520)
		box.add_child(pop)
	var labels := {"template": "Templates", "place": "Places##category", "pc": "Player characters", "party": "Parties", "note": "Notes##category",
		"duplicate": "Same titles", "link": "Links##merge", "missing": "Links without a target", "relation": "Relations##tab", "event": "Events", "voice": "Voices",
		"population": "Population"}
	var list := UI.vbox([], 8)
	for k: String in order:
		var rows := UI.vbox([], 2)
		for e: Dictionary in (groups[k] as Array).slice(0, 40):
			var ids: Array = e.get("ids", [])
			var line := UI.label("• " + str(e.get("text", "")))
			line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var row := UI.hbox([line], 6)
			if not ids.is_empty() and Notes.has_note(str(ids[0])):
				var first := str(ids[0])
				row.add_child(UI.button(tr("Open"), "", func() -> void: _open_page(first), "Flat"))
			rows.add_child(row)
		if (groups[k] as Array).size() > 40:
			rows.add_child(UI.muted(tr("… and %d more") % ((groups[k] as Array).size() - 40)))
		list.add_child(UI.vbox([UI.label("%s (%d)" % [tr(str(labels.get(k, k.capitalize()))), (groups[k] as Array).size()], "Bold"), rows], 3))
	if order.is_empty():
		list.add_child(UI.muted(tr("Nothing needed changing.")))
	var sc := UI.scroll(list)
	sc.custom_minimum_size = UI.sv(540, 320)
	box.add_child(sc)
	if after:
		var only := UI.muted(tr("This update changed numbers only; the backup lies in the backups folder."), true)
		only.name = "NumbersOnly"
		box.add_child(only)
		var d2 := UI.dialog(self, tr("What the update changed"), box, Callable(), tr("OK"), 580)
		d2.visibility_changed.connect(func() -> void:
			if not d2.visible:
				WikiMerge.mark_seen())
		return
	var undo := UI.button(tr("Undo the merge …"), "rotate-ccw", func() -> void:
		UI.confirm(self, tr("Undo the merge"), tr("Put back wiki, notes and characters as they were before the merge? Changes made since then are lost (they go to the trash)."), func() -> void:
			if WikiMerge.undo():
				App.toast(tr("The merge was undone."), "success")
			else:
				App.toast(tr("There is no backup to put back."), "warning")
			_page_id = ""
			_hist = [""]
			_hist_i = 0
			_refresh_all(), tr("Undo")), "Flat")
	box.add_child(UI.hbox([UI.spacer(), undo], 6))
	var dlg := UI.dialog(self, tr("Merge of wiki and notes"), box, Callable(), tr("OK"), 580)
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			WikiMerge.mark_seen())

# ================================================================ prefs

func _load_prefs() -> void:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	_prefs = (all[App.workspace] as Dictionary).duplicate(true) if all is Dictionary and (all as Dictionary).get(App.workspace) is Dictionary else {}


func _write_prefs() -> void:
	if _list != null:
		_prefs["folded"] = _list.folded.keys()
		_prefs["list"] = _list.prefs.duplicate()
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var store: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	store[App.workspace] = _prefs.duplicate(true)
	App.set_setting(SETTINGS_KEY, store)
