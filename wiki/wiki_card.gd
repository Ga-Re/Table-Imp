class_name WikiCard
extends PanelContainer
## A floating card over Play (wiki stage 4): a wiki page to read (compact WikiPage) with the knowledge of the running
## campaign, "Show on the TV", a note to the session log and – for an NPC – its actions; or an entry of the app's links
## (compendium …); or the entries of a smart folder (WikiSmart, from ⌘K), each opening as a card of its own.
## Moved by its head, closed with ×. Lives in a WikiCardHost (the layer over the battle map).

signal closed

const W := 440.0
const MAX_H := 560.0
const MAX_ROWS := 200                    # entries a folder card lists

var page_id := ""                        # wiki page shown ("" = a link card)
var href := ""                           # app link shown (compendium entry …)
var graph_of := ""                       # wiki stage 5: a graph card around this page
var folder_id := ""                      # a smart folder whose entries are shown (folder_wid: its world)
var folder_wid := ""
var _graph_btn: Button
var _body: VBoxContainer
var _scroll: ScrollContainer
var _title: Label
var _icon: TextureRect
var _drag := false
var _queued := false
var _wid := ""                           # world of what is shown ("" = none or unknown)
var _reader: WikiPage


## Open a wiki page as a card in Play and in the map and scene editor; elsewhere (no card layer) the page opens in the wiki.
static func show_page(from: Node, pid: String) -> void:
	var host := WikiCardHost.of(from)
	if host != null:
		host.open_page(pid)
	else:
		App.navigate("wiki", {"page_id": pid})


## Open an app link (cmp/<id> …) as a card where there is a card layer; elsewhere its info window.
static func show_link(from: Node, link: String) -> void:
	var host := WikiCardHost.of(from)
	if host != null:
		host.open_link(link)
	else:
		AppLinks.show(from, link)


func _init() -> void:
	custom_minimum_size.x = UI.s(W)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE, 10, AppTheme.BORDER, 1, 14, 12))
	_icon = UI.icon_rect("book", 16, AppTheme.ACCENT)
	_icon.mouse_filter = Control.MOUSE_FILTER_STOP
	_icon.mouse_default_cursor_shape = Control.CURSOR_DRAG
	_icon.tooltip_text = tr("Drag from here: onto the map, onto a figure or into a text")
	_icon.set_drag_forwarding(_drag_out, Callable(), Callable())
	_title = UI.label("", "Bold")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.mouse_filter = Control.MOUSE_FILTER_PASS
	_title.mouse_default_cursor_shape = Control.CURSOR_MOVE
	var head := UI.hbox([_icon, _title], 8)
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.mouse_default_cursor_shape = Control.CURSOR_MOVE
	head.gui_input.connect(_on_head_input)
	head.add_child(UI.icon_button("book", tr("Open in wiki"), func() -> void:
		if not page_id.is_empty():
			App.navigate("wiki", {"page_id": page_id})
		elif not folder_id.is_empty():
			App.navigate("wiki", {"smart_folder": folder_id, "world_id": folder_wid})
		elif not href.is_empty():
			var go: Variant = AppLinks.resolve(href).get("go")
			if go is Callable and (go as Callable).is_valid():
				(go as Callable).call(), 16))
	_graph_btn = UI.icon_button("waypoints", tr("Who and what is connected with it (graph)"), func() -> void:
		var host := get_parent()
		if host != null and host.has_method("open_graph"):
			host.call("open_graph", page_id), 16)
	head.add_child(_graph_btn)
	head.add_child(UI.icon_button("x", tr("Close"), close, 16))
	_body = UI.vbox([], 10)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(_body)
	_scroll.custom_minimum_size.y = UI.s(120)
	add_child(UI.vbox([head, UI.sep(), _scroll], 8))


func _ready() -> void:
	Wiki.bus().changed.connect(func(w: String) -> void:
		if w.is_empty() or _wid.is_empty() or w == _wid or w == str(Campaigns.get_campaign(_cid()).get("world_id", "")):  # (another world changes nothing here)
			_refresh_soon())
	Notes.changed.connect(func(id: String) -> void:
		if id == page_id or not folder_id.is_empty():     # a folder: any page may come or go (a deleted one too)
			_refresh_soon())


## The entry of the card on its way: a spell onto the map, a thing onto a character …
func _drag_out(_at: Vector2) -> Variant:
	var d := {}
	if not page_id.is_empty():
		d = WikiDrop.page_data([page_id])
	elif str(AppLinks.parse(href).get("kind", "")) == "cmp":
		var row := Compendium.get_row(str(AppLinks.parse(href)["id"]))
		if not row.is_empty():
			d = WikiDrop.compendium_data(row)
	if d.is_empty():
		return null
	DragCard.put(_icon, str(d.get("name", _title.text)), _icon.texture)
	return d


func close() -> void:
	closed.emit()
	queue_free()


func show_wiki(pid: String) -> void:
	page_id = pid
	href = ""
	graph_of = ""
	folder_id = ""
	_refresh()


## Wiki stage 5: the pages around `pid` (2 steps) as a graph; a click opens a page as a card.
func show_graph(pid: String) -> void:
	graph_of = pid
	page_id = ""
	href = ""
	folder_id = ""
	_refresh()


func show_href(link: String) -> void:
	href = link
	page_id = ""
	folder_id = ""
	_refresh()


## The entries of a smart folder of world wid (for the running campaign); follows changes of pages, knowledge and rules.
func show_folder(wid: String, id: String) -> void:
	folder_wid = wid
	folder_id = id
	page_id = ""
	href = ""
	graph_of = ""
	_refresh()


func _refresh_soon() -> void:
	if _queued or page_id.is_empty() and graph_of.is_empty() and folder_id.is_empty():
		return
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and is_ancestor_of(f):
		return                                   # the GM types a note here
	_queued = true
	(func() -> void:
		_queued = false
		if is_inside_tree() and not _is_current():
			_refresh()).call_deferred()


## An entry that shows exactly this already and is not changed since.
func _is_current() -> bool:
	return not page_id.is_empty() and graph_of.is_empty() and folder_id.is_empty() and is_instance_valid(_reader) and _reader.is_current(page_id, "", _cid())


func _refresh() -> void:
	UI.clear(_body)
	_reader = null
	_wid = folder_wid if not folder_id.is_empty() else Wiki.world_id_of(Notes.get_note(graph_of if not graph_of.is_empty() else page_id))
	_graph_btn.visible = not page_id.is_empty()
	if not graph_of.is_empty():
		_fill_graph()
	elif not folder_id.is_empty():
		_fill_folder()
	elif not page_id.is_empty():
		_fill_page()
	else:
		_fill_link()
	_fit_height.call_deferred()


func _fit_height() -> void:
	if not is_inside_tree():
		return
	var want := _body.get_combined_minimum_size().y + UI.s(8)
	var room := (get_parent() as Control).size.y - position.y - UI.s(70) if get_parent() is Control else MAX_H
	_scroll.custom_minimum_size.y = clampf(want, UI.s(120), minf(UI.s(MAX_H), maxf(UI.s(160), room)))
	size = Vector2(size.x, 0)


func _cid() -> String:
	var host := get_parent() as WikiCardHost
	if host != null and host.campaign_of.is_valid():
		return host.campaign_of.call()
	return str(Play.active_scene().get("campaign_id", "")) if Play.is_running() else ""


func _fill_page() -> void:
	var n := Notes.get_note(page_id)
	if n.is_empty():
		_title.text = tr("Page not found")
		return
	var wid := Wiki.world_id_of(n)
	_title.text = str(n["title"])
	_icon.texture = UI.icon(str(Wiki.kind(wid, Wiki.kind_of(n))[2]), 16, AppTheme.ACCENT)
	var reader := WikiPage.new()                 # wiki merge: the entry by its template, compact
	reader.compact = true
	reader.open_page.connect(func(id: String) -> void: WikiCard.show_page(self, id))
	reader.menu_requested.connect(func() -> void: App.navigate("wiki", {"page_id": page_id}))
	_body.add_child(reader)
	reader.show_page(n, "", _cid())
	_reader = reader
	# NPC actions
	var npc_id := str(Wiki.field(n, "dmc_npc"))
	if not npc_id.is_empty() and not NpcActions.of(NpcStore.get_npc(npc_id)).is_empty():
		_body.add_child(UI.label(tr("Actions").to_upper(), "Small"))
		_body.add_child(NpcActions.buttons(self, npc_id))
	# TV and log: only while playing
	if (get_parent() as WikiCardHost) != null and (get_parent() as WikiCardHost).campaign_of.is_valid():
		return
	var cid := _cid()
	var tv := UI.button(tr("Show on the TV"), "tv", func() -> void: show_on_tv(), "",
		tr("The page without the parts only for you, as a handout on the player display. The players know it then."))
	tv.disabled = cid.is_empty()
	var note := UI.line_edit(tr("Note about “%s” for the session log …") % n["title"])
	note.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var send := func() -> void:
		if note.text.strip_edges().is_empty():
			return
		var slog := get_node_or_null("/root/SessionLog")
		var e: Variant = slog.call("add", "note", "[[%s]]: %s" % [n["title"], note.text.strip_edges()]) if slog != null else {}
		if e is Dictionary and not (e as Dictionary).is_empty():
			note.text = ""
			App.toast(tr("Noted in the session log."), "success")
		else:
			App.toast(tr("The session log is not running: start the session first."), "warning")
	note.text_submitted.connect(func(_t: String) -> void: send.call())
	var send_btn := UI.icon_button("send", tr("Into the session log"), send, 16)
	_body.add_child(UI.sep())
	_body.add_child(UI.hbox([note, send_btn], 6))
	_body.add_child(tv)
	tv.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


## The page (without GM parts) as a handout on the TV; the players of the running campaign know it then.
func show_on_tv() -> void:
	var n := Notes.get_note(page_id)
	var cid := _cid()
	if n.is_empty() or cid.is_empty():
		return
	Play.show_handout(handout_of(n, _cid()))
	Wiki.set_known(cid, page_id, "known", tr("shown on the TV"))
	if not Play.is_player_window_open():
		App.toast(tr("The player window is not open. The handout appears as soon as you open it."), "warning")


## Handout of a page: title, its picture (or the NPC's portrait) and the text without GM parts.
static func handout_of(n: Dictionary, cid: String = "") -> Dictionary:
	var md := "# %s\n\n" % n["title"]
	var pic := Wiki.image_path(n)
	if pic.is_empty() and Wiki.kind_of(n) == "npc":
		var asset := str(NpcStore.get_npc(str(Wiki.field(n, "dmc_npc"))).get("portrait_asset", ""))
		pic = Library.file_path(asset) if not asset.is_empty() else ""
	if not pic.is_empty():
		md += "![](<%s>)\n\n" % pic
	md += Wiki.players_md(cid, n) if not cid.is_empty() else Wiki.strip_gm(str(n.get("body", "")))   # held back parts stay out
	return {"id": "wiki:" + str(n["id"]), "title": str(n["title"]), "note_id": str(n["id"]), "text": md, "caption": ""}


func _fill_graph() -> void:
	var n := Notes.get_note(graph_of)
	_title.text = tr("Around “%s”") % str(n.get("title", ""))
	_icon.texture = UI.icon("waypoints", 16, AppTheme.ACCENT)
	if n.is_empty():
		return
	var g := WikiGraphPanel.new(true)
	g.custom_minimum_size.y = UI.s(340)
	g.graph.compact = false
	g.open_page.connect(func(id: String) -> void: WikiCard.show_page(self, id))
	g.selected.connect(func(id: String) -> void: WikiCard.show_page(self, id))
	_body.add_child(g)
	g.show_world(Wiki.world_id_of(n), "", graph_of, 2)
	_body.add_child(UI.muted(tr("Click a page to open it as a card."), true))


## A smart folder: category and count, its rules, then its entries (a click opens one as a card).
func _fill_folder() -> void:
	var f := WikiSmart.get_folder(folder_wid, folder_id)
	if f.is_empty():
		_title.text = tr("Smart folder")
		_icon.texture = UI.icon(WikiSmart.DEFAULT_ICON, 16, AppTheme.ACCENT)
		_body.add_child(UI.muted(tr("Missing smart folder"), true))
		return
	_title.text = str(f["name"])
	_icon.texture = UI.icon(WikiSmart.icon_of(f), 16, WikiSmart.color_of(f))
	var cid := _cid()
	if cid.is_empty() or str(Wiki.world_of(cid).get("id", "")) != folder_wid:
		cid = WorldContext.campaign_id(folder_wid)
	var pages := WikiSmart.pages(folder_wid, f, cid)
	var n := pages.size()
	var head := UI.muted("%s · %s" % [WikiSmart.category_label(folder_wid, str(f["category"])), tr("1 entry") if n == 1 else tr("%d entries") % n])
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_body.add_child(head)
	var rules := UI.muted(WikiSmart.describe(folder_wid, f), true)
	rules.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rules.add_theme_font_size_override("font_size", UI.s(11))
	_body.add_child(rules)
	if pages.is_empty():
		_body.add_child(UI.muted(tr("No entry matches the rules yet."), true))
		return
	var list := UI.vbox([], 1)
	list.name = "FolderEntries"
	for p: Dictionary in pages.slice(0, MAX_ROWS):
		var id := str(p["id"])
		var b := UI.button(str(p["title"]), str(Wiki.kind(folder_wid, Wiki.kind_of(p))[2]), func() -> void: WikiCard.show_page(self, id), "Flat",
			tr("Open as a card over the map"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.x = UI.s(60)
		b.set_meta("page_id", id)
		var sub := UI.muted(str(Wiki.badge(p)[0]))
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		list.add_child(UI.hbox([b, sub], 6))
	if n > MAX_ROWS:
		list.add_child(UI.muted("…"))
	_body.add_child(list)
	_body.add_child(UI.muted(tr("Click a page to open it as a card."), true))


func _fill_link() -> void:
	var r := AppLinks.resolve(href)
	_title.text = str(r.get("title", ""))
	_icon.texture = UI.icon("book-open", 16, AppTheme.ACCENT)
	if not bool(r.get("exists", false)):
		_body.add_child(UI.muted(tr("This entry no longer exists."), true))
		return
	if not str(r.get("sub", "")).is_empty():
		var s := UI.muted(str(r["sub"]), true)
		s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_body.add_child(s)
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.text = TermLinker.markdown_bb(str(r["md"]), AppLinks.term_opts(href)) if not str(r.get("md", "")).is_empty() else "[i]%s[/i]" % tr("Nothing written yet.")
	TermLinker.attach(rt, self)
	rt.meta_clicked.connect(func(meta: Variant) -> void:
		if not AppLinks.handle(self, str(meta)) and AppLinks.is_link(str(meta)):
			WikiCard.show_link(self, str(meta)))
	rt.tree_entered.connect(func() -> void: MarkdownEditor.ensure_styles(rt), CONNECT_ONE_SHOT)
	_body.add_child(rt)


func _on_head_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		_drag = mb.pressed
		if mb.pressed and get_parent() != null:
			get_parent().move_child(self, -1)        # to the front
		accept_event()
		return
	var mm := e as InputEventMouseMotion
	if mm != null and _drag:
		position += mm.relative
		_keep_inside()
		accept_event()


func _keep_inside() -> void:
	var p := get_parent() as Control
	if p == null:
		return
	position = position.clamp(Vector2(-size.x + UI.s(80), 0), p.size - Vector2(UI.s(80), UI.s(40)))
