class_name PlayWikiPanel
extends PlayPanel
## Dock tab "Wiki" (wiki stage 4; also a panel of the map and scene editor, see `place_of`): the pages of the running scene – its place (and the place that lies around it), NPCs with
## a token on the map, pages the scene text and its handouts name – and the open quests, plus a search over all pages of
## the world. A row opens the page as a floating card; the eye sets what the players of the campaign know.
## "Smart folders": the world's smart folders (WikiSmart) that have entries in the running campaign, folded (name and
## count); unfolded they list their entries as the same rows. Their pages come from WikiSmart's cache, so a rebuild stays
## cheap; token changes only rebuild when the NPC tokens on the map changed.

const FOLDER_ROWS := 60                  # entries an unfolded smart folder lists

## The editors: Callable -> {scene, cid, wid, scenes} – the scene that is open ({} in the map editor), campaign, world,
## the scenes that use the open map. Without it: what runs in Play.
var place_of := Callable()
var _search: LineEdit
var _body: VBoxContainer
var _phones: CheckButton                 # wiki stage 5: "What we know" on the players' phones (running campaign)
var _unfolded := {}                      # smart folder id -> true: its entries are shown
var _tokens_sig := "-"                   # the NPC tokens on the map when last looked (see _on_tokens)


func setup() -> void:
	if place_of.is_valid():
		WorldContext.bus().changed.connect(invalidate)
		Campaigns.changed.connect(func(_k: String, _i: String) -> void: invalidate())
	else:
		Play.scene_changed.connect(invalidate)
		Play.tokens_changed.connect(_on_tokens)
	Wiki.bus().changed.connect(func(_w: String) -> void: invalidate())
	Notes.changed.connect(func(_id: String) -> void: invalidate())
	_search = UI.search_box(tr("Search pages …"), func(_t: String) -> void: invalidate())
	_body = UI.vbox([], 4)
	_phones = UI.toggle(tr("“What we know” on the phones"), false, func(on: bool) -> void:
		Wiki.set_phones(str(Play.active_scene().get("campaign_id", "")), on))
	_phones.tooltip_text = tr("The players' phones show the pages this campaign knows (rumours by title only), never the parts only for you")
	_phones.visible = not place_of.is_valid()
	var list := UI.scroll(_body)
	add_child(UI.vbox([_phones, _search, list], 8))
	DropVeil.over(list, {"takes": func(data: Variant) -> bool: return not tab_drop(data).is_empty(), "plan": func(_at: Vector2, data: Variant) -> Dictionary:
		var p := tab_drop(data)
		p["rect"] = Rect2(Vector2.ZERO, list.size)
		return p})
	(get_child(0) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL


## A generator result dropped here (or on the tab) becomes an entry of the wiki.
func tab_drop(data: Variant) -> Dictionary:
	if DragData.type_of(data) != "dmc_gen":
		return {}
	var r: Dictionary = data["result"]
	var text := I18n.t("New NPC: %s") if str(r.get("kind", "")) == "npc" else I18n.t("New entry: %s")
	return {"ok": true, "text": text % str(r.get("title", "")), "run": func() -> void:
		var where: String = str(place_of.call().cid) if place_of.is_valid() else str(Play.active_scene().get("campaign_id", ""))
		GenActions.save_note(r, where if not where.is_empty() else GenActions.default_campaign())}


func rebuild() -> void:
	UI.clear(_body)
	var sc := {}
	var cid := ""
	var wid := ""
	var scenes := []
	if place_of.is_valid():
		var at: Dictionary = place_of.call()
		sc = at.scene
		cid = at.cid
		wid = at.wid
		scenes = at.get("scenes", [])
		if wid.is_empty():
			_body.add_child(UI.muted(tr("There is no world yet."), true))
			return
	else:
		sc = Play.active_scene()
		cid = str(sc.get("campaign_id", ""))
		if sc.is_empty() or cid.is_empty():
			_body.add_child(UI.muted(tr("No scene running."), true))
			return
		wid = str(Wiki.world_of(cid).get("id", ""))
	_phones.set_pressed_no_signal(Wiki.phones_on(cid))
	var q := _search.text.strip_edges().to_lower()
	if not q.is_empty():
		var hits := Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return str(p["title"]).to_lower().contains(q))
		for p: Dictionary in Wiki.pages(wid):
			if hits.size() < 40 and not hits.has(p) and WikiText.body_of(p).to_lower().contains(q):
				hits.append(p)
		_section(tr("Found"), hits.slice(0, 40), cid, wid, tr("No page found."))
		return
	if not sc.is_empty():
		_section(tr("This scene"), scene_pages(cid, sc), cid, wid, tr("This scene has no place on a world map, no NPC tokens and names no page."))
	else:
		var used := []
		var ids := []
		for s: Dictionary in scenes.slice(0, 8):
			for p: Dictionary in scene_pages(str(s.get("campaign_id", "")), s):
				if not ids.has(p.id):
					ids.append(p.id)
					used.append(p)
		_section(tr("Scenes with this map"), used, cid, wid, tr("No scene with this map names a page yet."))
		_section(tr("Places"), Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return Wiki.kind_of(p) in ["location", "region"] and not ids.has(p.id)).slice(0, 40), cid, wid, tr("No places yet."))
	var quests: Array = Wiki.pages(wid).filter(func(p: Dictionary) -> bool:
		var st := str(Wiki.field(p, "status"))
		return Wiki.kind_of(p) in ["quest", "questline"] and (st.is_empty() or st == "open" or st == "active"))
	_section(tr("Open quests"), quests, cid, wid, tr("No open quests."))
	var smart := UI.vbox([], 2)
	smart.name = "SmartFolders"
	_body.add_child(smart)
	fill_smart(smart, cid, wid)


## Hit points, conditions or a move of a token change nothing here: only a token of an NPC that comes, goes or is renamed
## (the pages of the scene) rebuilds the tab.
func _on_tokens() -> void:
	var sig := _token_sig()
	if sig != _tokens_sig:
		_tokens_sig = sig
		invalidate()


static func _token_sig() -> String:
	if not Play.is_running():
		return ""
	var parts := PackedStringArray()
	for t: Variant in Play.tokens():
		if t is Dictionary and str((t as Dictionary).get("kind", "")) in ["npc", "monster"]:
			parts.append("%s|%s|%s" % [t.get("id", ""), t.get("npc_id", ""), t.get("name", "")])
	return ",".join(parts)


## The section "Smart folders" in box: every smart folder of the world with entries in campaign cid (folded: name and
## count, the rules as tooltip); a click unfolds it, its entries are the tab's rows. Nothing when no folder has entries.
func fill_smart(box: VBoxContainer, cid: String, wid: String) -> void:
	UI.clear(box)
	var rows: Array = []
	for f: Dictionary in WikiSmart.list(wid):
		var pages := WikiSmart.pages(wid, f, cid)
		if not pages.is_empty():
			rows.append([f, pages])
	if rows.is_empty():
		return
	box.add_child(UI.label(tr("Smart folders").to_upper(), "Small"))
	for r: Array in rows:
		var f: Dictionary = r[0]
		var pages: Array = r[1]
		var id := str(f["id"])
		var open := _unfolded.has(id)
		var b := UI.button(str(f["name"]), "chevron-down" if open else "chevron-right", func() -> void:
			if _unfolded.has(id):
				_unfolded.erase(id)
			else:
				_unfolded[id] = true
			(func() -> void:                          # not inside the button's own signal; the tab may be rebuilt meanwhile
				if is_instance_valid(box) and not box.is_queued_for_deletion():
					fill_smart(box, cid, wid)).call_deferred(), "Flat", WikiSmart.describe(wid, f))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.x = UI.s(60)
		b.set_meta("smart_folder", id)
		var count := UI.muted(str(pages.size()))
		count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.hbox([b, UI.icon_rect(WikiSmart.icon_of(f), 14, WikiSmart.color_of(f)), count], 6))
		if open:
			var list := UI.vbox([], 2)
			for p: Dictionary in pages.slice(0, FOLDER_ROWS):
				list.add_child(_row(p, cid, wid))
			if pages.size() > FOLDER_ROWS:
				list.add_child(UI.muted("…"))
			var indent := MarginContainer.new()
			indent.add_theme_constant_override("margin_left", UI.s(18))
			indent.add_child(list)
			box.add_child(indent)
	box.add_child(UI.spacer(UI.s(6)))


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
	else:
		for nid: Variant in sc.get("npc_ids", []):
			add.call(str(NpcStore.get_npc(str(nid)).get("page_id", "")))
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
		tr("Open as a card over the map · drag it onto the map, a figure or into a text"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.x = UI.s(60)
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		DragCard.put(b, str(p["title"]), str(Wiki.kind(wid, Wiki.kind_of(p))[2]))
		var d := WikiDrop.page_data([id])
		d["world_id"] = wid
		return d, Callable(), Callable())
	var sub := UI.muted(str(Wiki.badge(p)[0]))
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if cid.is_empty():
		return UI.hbox([b, sub], 6)
	var state := Wiki.known(cid, id)
	var eye := UI.icon_button(WikiPagePanel.STATE_ICONS[state], "%s – %s" % [I18n.t(WikiPagePanel.STATE_LABELS[state]), tr("Click: unknown → rumour → known")], func() -> void:
		var i := Wiki.STATES.find(state)
		Wiki.set_known(cid, id, Wiki.STATES[(i + 1) % Wiki.STATES.size()]), 16)
	eye.add_theme_color_override("icon_normal_color", WikiPagePanel.STATE_COLORS[state])
	eye.modulate = WikiPagePanel.STATE_COLORS[state].lightened(0.2)
	return UI.hbox([b, sub, eye], 6)
