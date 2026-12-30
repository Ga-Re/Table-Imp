class_name WorldOverview
extends VBoxContainer
## Overview tab of the world view: first steps (while the world is new), "Continue where you were" for the current
## campaign, the campaigns of the world (the current one marked; "+ New campaign" lives only here), the description,
## the wiki (search, kinds, recently edited) and the NPCs.

const RECENT := 4
const NPC_ROWS := 6

var view: WorldView
var _wid := ""
var _wiki_query := ""
var _desc: MarkdownEditor
var _desc_wid := ""
var _desc_timer: Timer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(14))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_desc_timer = Timer.new()
	_desc_timer.one_shot = true
	_desc_timer.wait_time = 0.6
	_desc_timer.timeout.connect(_save_description)
	add_child(_desc_timer)


func refresh(wid: String) -> void:
	if CampaignUi.text_focus_inside(self):
		return
	_save_description()
	_wid = wid
	for c: Node in get_children():
		if c != _desc_timer:
			remove_child(c)
			c.queue_free()
	_desc = null
	if Wiki.get_world(wid).is_empty():
		return
	if not WorldOps.steps_done(wid):
		add_child(_steps_card())
	var current := WorldContext.campaign(wid)
	if not current.is_empty():
		add_child(_continue_card(current))
	add_child(_campaigns_card(current))
	var cols := UI.hbox([], 14)
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var left := UI.vbox([_description_card()], 14)
	var right := UI.vbox([_wiki_card(), _npc_card()], 14)
	for c: Control in [left, right]:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.size_flags_stretch_ratio = 1.0
		cols.add_child(c)
	add_child(cols)

# ================================================================ first steps

func _steps_card() -> Control:
	var texts := {
		"campaign": [tr("Start a campaign"), tr("Use “+ New campaign” in the campaigns of this world below.")],
		"map": [tr("Add a world map"), tr("Maps belong to the world: every campaign of it uses them.")],
		"page": [tr("Write a first wiki page"), tr("A place, a faction, a god – whatever the world starts with.")],
		"cover": [tr("Choose a title picture"), tr("A world map or an own picture at the top of this page.")],
	}
	var actions := {
		"map": [tr("Add map …"), func() -> void: view.open_map("", true)],
		"page": [tr("New page …"), _new_page_menu],
		"cover": [tr("Choose …"), func() -> void: view.open_settings("look")],
	}
	var list := UI.vbox([], 6)
	var done := 0
	for s: Dictionary in WorldOps.steps(_wid):
		var key := str(s["key"])
		var ok := bool(s["done"])
		done += int(ok)
		var title := UI.label(str(texts[key][0]), "Bold")
		if ok:
			title.modulate = AppTheme.MUTED
		var t := UI.vbox([title, UI.muted(str(texts[key][1]), true)], 1)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := UI.hbox([UI.icon_rect("circle-check" if ok else "circle", 18, AppTheme.ACCENT if ok else AppTheme.FAINT), t], 10)
		if not ok and actions.has(key):
			var b := UI.button(str(actions[key][0]), "", actions[key][1] as Callable, "Flat")
			b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(b)
		row.name = "Step_" + key
		list.add_child(row)
	var card := CampaignUi.card(tr("First steps") + "  ·  %d/4" % done, list, [], "list-checks")
	card.name = "StepsCard"
	return card

# ================================================================ continue

func _continue_card(c: Dictionary) -> Control:
	var cid := str(c["id"])
	var info := WorldOps.campaign_info(c)
	var last: Dictionary = info["last"]
	var next: Dictionary = info["next"]
	var head := UI.label(str(c["name"]), "H3")
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var meta := UI.muted(str(info["last_text"]))
	meta.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var texts := UI.vbox([head, meta], 4)
	var recap := str(last.get("summary", "")).strip_edges()
	if not recap.is_empty():
		var r := UI.muted(recap.left(280) + ("…" if recap.length() > 280 else ""), true)
		r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		texts.add_child(r)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var buttons := UI.hbox([], 8)
	if not last.is_empty():
		var lid := str(last["id"])
		buttons.add_child(UI.button(tr("View last session"), "scroll", func() -> void:
			App.navigate("campaigns", {"campaign_id": cid, "session_id": lid}), "Flat"))
	if not next.is_empty():
		var nid := str(next["id"])
		var label := tr("Continue session %d") % int(next["number"]) if str(next["status"]) == "running" else tr("Prepare session %d") % int(next["number"])
		buttons.add_child(UI.primary(label, "pencil", func() -> void:
			WorldContext.set_campaign(cid)
			App.navigate("campaigns", {"campaign_id": cid, "session_id": nid})))
	else:
		buttons.add_child(UI.primary(tr("Plan next session"), "plus", func() -> void:
			WorldContext.set_campaign(cid)
			var s := CampaignOps.create_session(cid)
			App.navigate("campaigns", {"campaign_id": cid, "session_id": str(s.get("id", ""))})))
	var body := UI.hbox([CampaignUi.thumb(str(c.get("cover_asset", "")), 120, 76, "scroll"), texts, buttons], 14)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var card := CampaignUi.card(tr("Continue where you were"), body, [], "circle-play")
	card.name = "ContinueCard"
	return card

# ================================================================ campaigns

func _campaigns_card(current: Dictionary) -> Control:
	var list := UI.vbox([], 8)
	list.name = "CampaignRows"
	var camps := Wiki.campaigns_of(_wid)
	if camps.is_empty():
		list.add_child(UI.muted(tr("No campaign plays here yet."), true))
	for c: Dictionary in camps:
		list.add_child(campaign_row(c, str(c["id"]) == str(current.get("id", ""))))
	var add := UI.button(tr("New campaign"), "plus", func() -> void: WorldOps.new_campaign(self, _wid), "Flat")
	add.name = "NewCampaign"
	var card := CampaignUi.card(tr("Campaigns in this world"), list, [add], "scroll")
	card.name = "CampaignsCard"
	return card


func campaign_row(c: Dictionary, is_current: bool) -> Control:
	var cid := str(c["id"])
	var info := WorldOps.campaign_info(c)
	var name := UI.label(str(c["name"]), "Bold")
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var title := UI.hbox([name], 8)
	if is_current:
		var badge := UI.label(tr("CURRENT"), "Small")
		badge.add_theme_color_override("font_color", AppTheme.ACCENT)
		badge.name = "CurrentBadge"
		title.add_child(badge)
	var parts := PackedStringArray([CampaignOps.label_of(CampaignOps.CAMPAIGN_STATUS, str(c["status"])), str(info["last_text"])])
	if not str(info["date"]).is_empty():
		parts.append(str(info["date"]))
	var meta := UI.muted(" · ".join(parts))
	meta.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var texts := UI.vbox([title, meta], 2)
	var next: Dictionary = info["next"]
	if not next.is_empty():
		var when := str(info["next_date"])
		var line := tr("Next: %s") % CampaignOps.session_label(next) + (" · " + when if not when.is_empty() else "")
		var n := UI.label(line, "Small")
		n.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		texts.add_child(n)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := UI.hbox([CampaignUi.thumb(str(c.get("cover_asset", "")), 64, 44, "scroll"), texts], 12)
	var avatars := UI.hbox([], 3)
	for p: String in (info["players"] as PackedStringArray).slice(0, 5):
		avatars.add_child(_avatar(p))
	avatars.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(avatars)
	var open := UI.button(tr("Open"), "", func() -> void:
		WorldContext.set_campaign(cid)
		App.navigate("campaigns", {"campaign_id": cid}), "Flat")
	open.name = "Open"
	open.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(open)
	if is_current:
		var play := UI.primary(tr("Play"), "circle-play", func() -> void: WorldOps.play(cid))
		play.name = "Play"
		play.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(play)
	var frame := PanelContainer.new()
	frame.name = "Campaign_" + cid
	frame.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2 if is_current else AppTheme.SURFACE, 8.0,
		AppTheme.ACCENT if is_current else AppTheme.BORDER, 1.0, 10.0, 8.0))
	frame.add_child(row)
	return frame


func _avatar(name: String) -> Control:
	var l := UI.label(WorldOps.initials(name), "Small")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var p := PanelContainer.new()
	p.custom_minimum_size = UI.sv(26, 26)
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3, 13.0, AppTheme.BORDER, 1.0, 0.0, 0.0))
	p.tooltip_text = name
	p.add_child(l)
	return p

# ================================================================ description

func _description_card() -> Control:
	var w := Wiki.get_world(_wid)
	_desc = MarkdownEditor.new()
	_desc.custom_minimum_size.y = UI.s(200)
	_desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_desc.text = str(w.get("description", ""))
	_desc_wid = _wid
	_desc.text_changed.connect(func(_t: String) -> void: _desc_timer.start())
	var card := CampaignUi.card(tr("Description"), _desc, [], "file-text")
	card.name = "DescriptionCard"
	return card


func _save_description() -> void:
	if _desc == null or not is_instance_valid(_desc) or _desc_wid.is_empty():
		return
	_desc_timer.stop()
	var w := Wiki.get_world(_desc_wid)
	if w.is_empty() or str(w.get("description", "")) == _desc.text:
		return
	w["description"] = _desc.text
	Wiki.save_world(w)

# ================================================================ wiki

func _wiki_card() -> Control:
	var pages := Wiki.pages(_wid)
	var box := UI.vbox([], 10)
	var results := UI.vbox([], 4)
	results.name = "WikiResults"
	var search := UI.search_box(tr("Search the wiki of this world …"))
	search.name = "WikiSearch"
	search.text = _wiki_query
	search.text_changed.connect(func(t: String) -> void:
		_wiki_query = t
		_fill_wiki_results(results, pages))
	box.add_child(search)
	var chips: Array = []
	var count := {}
	for p: Dictionary in pages:
		var of := Wiki.kind_of(p)
		count[of] = int(count.get(of, 0)) + 1
	for k: Array in Wiki.kinds(_wid):
		var key := str(k[0])
		var n := int(count.get(key, 0))
		if n == 0:
			continue
		var b := UI.button("%s · %d" % [Wiki.kind_label(_wid, key), n], str(k[2]), func() -> void:
			App.navigate("wiki", {"world_id": _wid}), "Chip")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chips.append(b)
	if not chips.is_empty():
		box.add_child(UI.flow(chips, 5))
	box.add_child(results)
	_fill_wiki_results(results, pages)
	var card := CampaignUi.card(tr("Wiki"), box, [
		UI.button(tr("New page …"), "plus", _new_page_menu, "Flat"),
		UI.button(tr("Open wiki"), "book-open", func() -> void: App.navigate("wiki", {"world_id": _wid}), "Flat"),
	], "book-open")
	card.name = "WikiCard"
	return card


## Matching titles while searching, else the recently edited pages.
func _fill_wiki_results(box: VBoxContainer, pages: Array) -> void:
	UI.clear(box)
	var q := _wiki_query.strip_edges().to_lower()
	var list: Array
	if q.is_empty():
		list = pages.duplicate()
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
		list = list.slice(0, RECENT)
		if not list.is_empty():
			box.add_child(UI.label(tr("Recently edited"), "Small"))
	else:
		list = pages.filter(func(p: Dictionary) -> bool: return str(p["title"]).to_lower().contains(q)).slice(0, 8)
		if list.is_empty():
			box.add_child(UI.muted(tr("Nothing found.")))
	if pages.is_empty():
		box.add_child(UI.muted(tr("No wiki page yet."), true))
	for p: Dictionary in list:
		var pid := str(p["id"])
		var k := Wiki.kind(_wid, Wiki.kind_of(p))
		var b := UI.button(str(p["title"]), str(k[2]), func() -> void: App.navigate("wiki", {"page_id": pid}), "Flat")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(b)


func _new_page_menu() -> void:
	var items: Array = []
	for k: Array in Wiki.kinds(_wid):
		var key := str(k[0])
		if key == "npc":
			continue
		items.append([Wiki.kind_label(_wid, key), str(k[2]), func() -> void: _new_page(key)])
	UI.context_menu(self, items)


func _new_page(kind_key: String) -> void:
	var wid := _wid
	UI.prompt(self, tr("New %s") % Wiki.kind_label(wid, kind_key), tr("Name"), "", func(title: String) -> void:
		var n := Wiki.new_page(wid, kind_key, title)
		if not n.is_empty():
			App.navigate("wiki", {"page_id": str(n["id"]), "edit": true}))

# ================================================================ NPCs

func _npc_card() -> Control:
	var box := UI.vbox([], 6)
	var npcs: Array = []
	for e: Dictionary in Wiki.pages(_wid, "npc"):
		var npc := NpcStore.get_npc(str((e.get("extra", {}) as Dictionary).get("dmc_npc", "")))
		if not npc.is_empty():
			npcs.append(npc)
	if npcs.is_empty():
		box.add_child(UI.muted(tr("No NPC in this world yet. NPCs belong to the world: every campaign of it can meet them."), true))
	for npc: Dictionary in npcs.slice(0, NPC_ROWS):
		var id := str(npc["id"])
		var name := UI.label(str(npc["name"]), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line := UI.muted(NpcStore.summary(npc))
		line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		CampaignUi.ellipsis(line)
		var texts := UI.vbox([name, line], 1)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(CampaignUi.click_card(UI.hbox([CampaignUi.thumb(str(npc.get("portrait_asset", "")), 34, 34, "user"), texts], 10),
			func() -> void: App.navigate("wiki", {"npc_id": id}), 0, 0, tr("Open NPC")))
	var actions: Array = [UI.button(tr("New NPC"), "plus", _new_npc, "Flat")]
	if npcs.size() > NPC_ROWS:
		var wid := _wid
		actions.append(UI.button(tr("All NPCs (%d)") % npcs.size(), "drama", func() -> void:
			App.navigate("wiki", {"world_id": wid}), "Flat"))         # the wiki lists them under NPCs
	var card := CampaignUi.card(tr("NPCs"), box, actions, "drama")
	card.name = "NpcCard"
	return card


func _new_npc() -> void:
	var wid := _wid
	UI.prompt(self, tr("New NPC"), tr("Name"), "", func(name: String) -> void:
		var cid := WorldContext.campaign_id(wid)
		var npc := NpcStore.create(name, {"world_id": wid, "campaign_ids": [cid] if not cid.is_empty() else []})
		App.navigate("wiki", {"npc_id": str(npc["id"]), "edit": true}))
