class_name PlayWikiPanel
extends PlayPanel
## Dock tab "Wiki" (wiki stage 4): the pages of the running scene – its place (and the place that lies around it), NPCs with
## a token on the map, pages the scene text and its handouts name – and the open quests, plus a search over all pages of
## the world. A row opens the page as a floating card; the eye sets what the players of the campaign know.

var _search: LineEdit
var _body: VBoxContainer
var _phones: CheckButton                 # wiki stage 5: "What we know" on the players' phones (running campaign)


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	Play.tokens_changed.connect(invalidate)
	Wiki.bus().changed.connect(func(_w: String) -> void: invalidate())
	Notes.changed.connect(func(_id: String) -> void: invalidate())
	_search = UI.search_box(tr("Search pages …"), func(_t: String) -> void: invalidate())
	_body = UI.vbox([], 4)
	_phones = UI.toggle(tr("“What we know” on the phones"), false, func(on: bool) -> void:
		Wiki.set_phones(str(Play.active_scene().get("campaign_id", "")), on))
	_phones.tooltip_text = tr("The players' phones show the pages this campaign knows (rumours by title only), never the parts only for you")
	add_child(UI.vbox([_phones, _search, UI.scroll(_body)], 8))
	(get_child(0) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL


func rebuild() -> void:
	UI.clear(_body)
	var sc := Play.active_scene()
	var cid := str(sc.get("campaign_id", ""))
	if sc.is_empty() or cid.is_empty():
		_body.add_child(UI.muted(tr("No scene running."), true))
		return
	var wid := str(Wiki.world_of(cid).get("id", ""))
	_phones.set_pressed_no_signal(Wiki.phones_on(cid))
	var q := _search.text.strip_edges().to_lower()
	if not q.is_empty():
		var hits := Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return str(p["title"]).to_lower().contains(q))
		for p: Dictionary in Wiki.pages(wid):
			if hits.size() < 40 and not hits.has(p) and WikiText.body_of(p).to_lower().contains(q):
				hits.append(p)
		_section(tr("Found"), hits.slice(0, 40), cid, wid, tr("No page found."))
		return
	_section(tr("This scene"), scene_pages(cid, sc), cid, wid, tr("This scene has no place on a world map, no NPC tokens and names no page."))
	var quests: Array = Wiki.pages(wid).filter(func(p: Dictionary) -> bool:
		var st := str(Wiki.field(p, "status"))
		return Wiki.kind_of(p) in ["quest", "questline"] and (st.is_empty() or st == "open" or st == "active"))
	_section(tr("Open quests"), quests, cid, wid, tr("No open quests."))


## Light entries of the pages that belong to the scene, in order: place, the place around it, NPCs on the map, named pages.
static func scene_pages(cid: String, sc: Dictionary) -> Array:
	var wid := str(Wiki.world_of(cid).get("id", ""))
	var ids: Array = []
	var add := func(id: String) -> void:
		if not id.is_empty() and not ids.has(id) and Notes.has_note(id):
			ids.append(id)
	var place := Atlas.get_place(cid, str(sc.get("place_id", ""))) if not str(sc.get("place_id", "")).is_empty() else {}
	var place_pid := str(place.get("page_id", ""))
	add.call(place_pid)
	if not place_pid.is_empty():
		var parent := Wiki.parent_title(Notes.get_note(place_pid))
		if not parent.is_empty():
			add.call(Wiki.find(wid, parent))
	if Play.is_running() and str(Play.active_scene().get("id", "")) == str(sc.get("id", "")):
		for t: Variant in Play.tokens():
			if t is Dictionary and str((t as Dictionary).get("kind", "")) in ["npc", "monster"]:
				add.call(str(NpcActions.npc_of_token(t).get("page_id", "")))
	var text := str(sc.get("description", ""))
	for h: Variant in sc.get("handouts", []):
		if h is Dictionary:
			text += "\n" + str((h as Dictionary).get("title", ""))
			if not str(h.get("note_id", "")).is_empty():
				var hn := Notes.get_note(str(h["note_id"]))
				if Wiki.is_page(hn):
					add.call(str(hn["id"]))
				text += "\n" + Wiki.strip_gm(str(hn.get("body", "")))
	for p: Dictionary in Wiki.pages(wid):
		if WikiText.names(text, str(p["title"])):
			add.call(str(p["id"]))
	var out: Array = []
	for id: String in ids:
		var e := Notes.get_note(id)
		if Wiki.is_page(e) and Wiki.world_id_of(e) == wid:
			out.append(e)
	return out


func _section(title: String, pages: Array, cid: String, wid: String, empty_text: String) -> void:
	_body.add_child(UI.label(title.to_upper(), "Small"))
	if pages.is_empty():
		_body.add_child(UI.muted(empty_text, true))
	for p: Dictionary in pages:
		_body.add_child(_row(p, cid, wid))
	_body.add_child(UI.spacer(UI.s(6)))


func _row(p: Dictionary, cid: String, wid: String) -> Control:
	var id := str(p["id"])
	var b := UI.button(str(p["title"]), str(Wiki.kind(wid, Wiki.kind_of(p))[2]), func() -> void: WikiCard.show_page(self, id), "Flat",
		tr("Open as a card over the map"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.x = UI.s(60)
	var sub := UI.muted(str(Wiki.badge(p)[0]))
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var state := Wiki.known(cid, id)
	var eye := UI.icon_button(WikiPagePanel.STATE_ICONS[state], "%s – %s" % [I18n.t(WikiPagePanel.STATE_LABELS[state]), tr("Click: unknown → rumour → known")], func() -> void:
		var i := Wiki.STATES.find(state)
		Wiki.set_known(cid, id, Wiki.STATES[(i + 1) % Wiki.STATES.size()]), 16)
	eye.add_theme_color_override("icon_normal_color", WikiPagePanel.STATE_COLORS[state])
	eye.modulate = WikiPagePanel.STATE_COLORS[state].lightened(0.2)
	return UI.hbox([b, sub, eye], 6)
