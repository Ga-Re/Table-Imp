class_name WorldDetailPanel
extends CampaignDetailBase
## World page (December 2026): the world above its campaigns. Tabs: overview (description, campaigns that play in it),
## wiki (pages by kind), world maps (Atlas: they belong to the world, edited on the map tab of one of its campaigns), settings (name, currency, units of length, calendar – shared by all its campaigns).
## doc = the world (Wiki.get_world, shared); changed() saves it through the view (Wiki.save_world).

var _title: Label
var _subtitle: Label
var _camps_box: VBoxContainer
var _wiki_box: VBoxContainer
var _maps_box: VBoxContainer
var _npcs_box: VBoxContainer
var _currency_label: Label
var _calendar_label: Label
var _cond_label: Label                   # token art (B2): "Conditions of this world"


func build() -> void:
	kind = "world"
	_title = UI.h1("")
	CampaignUi.ellipsis(_title)
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_subtitle = UI.muted("")
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var titles := UI.vbox([_title, _subtitle], 2)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var new_camp := UI.primary(tr("New campaign"), "plus", func() -> void: view.new_campaign(str(doc["id"])))
	new_camp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var more := UI.icon_button("ellipsis", tr("More actions"), func() -> void: view.show_menu(view.meta_for("world", doc)))
	more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tab_page(UI.header_with(titles, [new_camp, more]))

	# ---- overview
	var body := add_tab("overview", tr("Overview"), "layout-dashboard")
	_camps_box = UI.vbox([], 8)
	body.add_child(CampaignUi.card(tr("Campaigns in this world"), _camps_box, [
		UI.button(tr("New campaign"), "plus", func() -> void: view.new_campaign(str(doc["id"])), "Flat")], "scroll"))
	body.add_child(CampaignUi.card(tr("Description"), bind_markdown("description", 240), [], "file-text"))

	# ---- wiki
	_wiki_box = UI.vbox([], 10)
	add_tab("wiki", tr("Wiki"), "book-open").add_child(CampaignUi.card(tr("Wiki"), _wiki_box, [
		UI.button(tr("Open in notes"), "notebook-pen", func() -> void: App.navigate("notes", {"campaign_id": "", "folder": str(doc["folder"])}), "Flat"),
		UI.button(tr("Open the wiki"), "book", func() -> void: App.navigate("wiki", {"world_id": str(doc["id"])}), "Flat"),
	], "book-open"))

	# ---- NPCs
	_npcs_box = UI.vbox([], 6)
	add_tab("npcs", tr("NPCs"), "drama").add_child(CampaignUi.card(tr("NPCs"), _npcs_box, [
		UI.button(tr("New NPC"), "plus", _new_npc, "Flat"),
	], "drama"))
	NpcStore.bus().changed.connect(_on_npcs_changed)

	# ---- world maps
	_maps_box = UI.vbox([], 8)
	add_tab("maps", tr("World maps"), "map").add_child(CampaignUi.card(tr("World maps"), _maps_box, [
		UI.button(tr("Add map …"), "plus", func() -> void: _open_map("", true), "Flat"),
	], "map"))
	Atlas.bus().changed.connect(_on_atlas_changed)

	# ---- settings
	_build_settings(add_tab("settings", tr("Settings"), "settings"))
	_refresh()
	_syncers.append(_refresh)
	tabs_done()


func _build_settings(body: VBoxContainer) -> void:
	var name := UI.line_edit(tr("Name of the world"), str(doc["name"]))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var apply_name := func() -> void:
		if name.text.strip_edges() != str(doc["name"]) and not name.text.strip_edges().is_empty():
			Wiki.rename_world(str(doc["id"]), name.text)
			_refresh()
			view.refresh_now()
	name.text_submitted.connect(func(_t: String) -> void: apply_name.call())
	name.focus_exited.connect(apply_name)
	_syncers.append(func() -> void:
		if is_instance_valid(name) and not name.has_focus():
			name.text = str(doc["name"]))
	body.add_child(CampaignUi.card(tr("World"), UI.vbox([
		UI.form_row(tr("Name"), name, 96),
		UI.muted(tr("Everything below applies to every campaign of this world. Rule system and house rules stay with each campaign."), true)], 8), [], "globe"))

	_calendar_label = UI.label("")
	_calendar_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(_calendar_label)
	_calendar_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(CampaignUi.card(tr("Calendar"), UI.hbox([_calendar_label,
		UI.button(tr("Change calendar …"), "calendar", _change_calendar, "", tr("Months, weekdays and holidays of the world; each campaign keeps its own date"))], 10), [], "calendar"))

	var save := func() -> void: Wiki.save_world(doc)
	body.add_child(CampaignUi.card(tr("Units of length"), CampaignUnits.form(Wiki.section(str(doc["id"]), "units", CampaignUnits.defaults()), save), [], "ruler"))
	_currency_label = UI.label("")
	_currency_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(_currency_label)
	_currency_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(CampaignUi.card(tr("Currency"), UI.hbox([_currency_label, UI.button(tr("Change currency …"), "pencil", _edit_currency)], 10), [], "package"))
	body.add_child(_conditions_card())


## Token art (B2): the world's own conditions and changes of the global ones (pictures, who sees them); the manager
## opens with this world as its target.
func _conditions_card() -> Control:
	_cond_label = UI.label("")
	_cond_label.name = "ConditionsSummary"
	_cond_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(_cond_label)
	_cond_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var manage := UI.button(tr("Manage conditions …"), "heart-pulse", func() -> void: ConditionsPanel.open(self, str(doc["id"])), "",
		tr("Pictures on tokens, own conditions and who sees them – only in this world"))
	manage.name = "ManageConditions"
	ConditionStore.changed.connect(_on_conditions_changed)
	_sync_conditions()
	return CampaignUi.card(tr("Conditions of this world"), UI.vbox([UI.hbox([_cond_label, manage], 10),
		UI.muted(tr("Without changes here the world uses the global conditions (Library → Conditions)."), true)], 6), [], "heart-pulse")


func _on_conditions_changed(wid: String) -> void:
	if wid.is_empty() or wid == str(doc.get("id", "")):
		_sync_conditions()


func _sync_conditions() -> void:
	if not is_instance_valid(_cond_label):
		return
	var data := ConditionStore.world_data(str(doc["id"]))
	var own := 0
	for e: Variant in data.get("custom", []):
		if e is Dictionary and not bool((e as Dictionary).get("removed", false)):
			own += 1
	var n_changed := (data.get("defs", {}) as Dictionary).size() if data.get("defs") is Dictionary else 0
	var parts := PackedStringArray()
	parts.append(tr("1 own condition") if own == 1 else tr("%d own conditions") % own)
	parts.append(tr("1 change of the global ones") if n_changed == 1 else tr("%d changes of the global ones") % n_changed)
	_cond_label.text = " · ".join(parts)
	_cond_label.tooltip_text = _cond_label.text


func _refresh() -> void:
	if not is_instance_valid(_title):
		return
	_title.text = str(doc["name"])
	var camps := Wiki.campaigns_of(str(doc["id"]))
	var pages := Wiki.pages(str(doc["id"]))
	_subtitle.text = "%s · %s" % [tr("World"), tr("%d campaigns, %d wiki pages") % [camps.size(), pages.size()]]
	rebuild_box(_camps_box, func() -> void:
		if camps.is_empty():
			_camps_box.add_child(UI.muted(tr("No campaign plays here yet."), true))
		for c: Dictionary in camps:
			var row := UI.hbox([UI.icon_rect("scroll", 16, AppTheme.ACCENT), UI.label(str(c["name"])), UI.spacer(),
				UI.muted(CampaignOps.label_of(CampaignOps.CAMPAIGN_STATUS, str(c["status"])))], 8)
			(row.get_child(1) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			var cid := str(c["id"])
			_camps_box.add_child(CampaignUi.click_card(row, func() -> void: view.select_campaign(cid), 0, 0, tr("Open campaign"))))
	rebuild_box(_wiki_box, func() -> void: _fill_wiki(pages))
	rebuild_box(_maps_box, _fill_maps)
	rebuild_box(_npcs_box, _fill_npcs)
	_calendar_label.text = _calendar_text(camps)
	_calendar_label.tooltip_text = _calendar_label.text
	var names := PackedStringArray()
	for coin: Dictionary in CampaignMoney.coins_of(Wiki.section(str(doc["id"]), "currency", CampaignMoney.defaults())):
		names.append("%s (%s)" % [coin["name"], CampaignMoney.short_of(coin)])
	_currency_label.text = ", ".join(names)
	_currency_label.tooltip_text = _currency_label.text


func _fill_wiki(pages: Array) -> void:
	var wid := str(doc["id"])
	for k: Array in Wiki.kinds(wid):
		var key := str(k[0])
		var mine := pages.filter(func(p: Dictionary) -> bool: return Wiki.kind_of(p) == key)
		var chips: Array = []
		for p: Dictionary in mine.slice(0, 24):
			var pid := str(p["id"])
			var b := UI.button(str(p["title"]), "", func() -> void: App.navigate("wiki", {"page_id": pid}), "Chip")
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			chips.append(b)
		if mine.size() > 24:
			chips.append(UI.muted(tr("+ %d more") % (mine.size() - 24)))
		var head := UI.hbox([UI.icon_rect(str(k[2]), 16, AppTheme.ACCENT), UI.label("%s · %d" % [Wiki.kind_label(wid, key), mine.size()], "Bold"), UI.spacer(),
			UI.button(tr("New"), "plus", func() -> void: _new_page(key), "Flat", tr("New page of this kind"))], 8)
		(head.get_child(1) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_wiki_box.add_child(UI.vbox([head, UI.flow(chips, 5)], 6))


func _on_npcs_changed(_id: String) -> void:
	if is_instance_valid(_npcs_box) and is_visible_in_tree():
		rebuild_box(_npcs_box, _fill_npcs)


## The NPCs whose page is in this world (portrait, name, short line, what the players know per campaign).
func _fill_npcs() -> void:
	var wid := str(doc["id"])
	var npcs: Array = []
	for e: Dictionary in Wiki.pages(wid, "npc"):
		var npc := NpcStore.get_npc(str((e.get("extra", {}) as Dictionary).get("dmc_npc", "")))
		if not npc.is_empty():
			npcs.append(npc)
	if npcs.is_empty():
		_npcs_box.add_child(UI.muted(tr("No NPC in this world yet. NPCs belong to the world: every campaign of it can meet them."), true))
		return
	var camps := Wiki.campaigns_of(wid)
	for npc: Dictionary in npcs:
		var id := str(npc["id"])
		var name := UI.label(str(npc["name"]), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line := UI.muted(NpcStore.summary(npc))
		line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var texts := UI.vbox([name, line], 2)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var row := UI.hbox([CampaignUi.thumb(str(npc.get("portrait_asset", "")), 40, 40, "user"), texts], 10)
		for c: Dictionary in camps:
			var k := Wiki.known(str(c["id"]), str(npc["page_id"]))
			var chip := UI.icon_rect(str(WikiPagePanel.STATE_ICONS[k]), 15, WikiPagePanel.STATE_COLORS[k])
			chip.tooltip_text = "%s: %s" % [c["name"], I18n.t(str(WikiPagePanel.STATE_LABELS[k]))]
			chip.mouse_filter = Control.MOUSE_FILTER_PASS
			row.add_child(chip)
		_npcs_box.add_child(CampaignUi.click_card(row, func() -> void: App.navigate("people", {"tab": "npcs", "npc_id": id}), 0, 0, tr("Open NPC")))


func _new_npc() -> void:
	var wid := str(doc["id"])
	UI.prompt(self, tr("New NPC"), tr("Name"), "", func(name: String) -> void:
		var camps := Wiki.campaigns_of(wid)
		var npc := NpcStore.create(name, {"world_id": wid, "campaign_ids": [str(camps[0]["id"])] if not camps.is_empty() else []})
		App.navigate("people", {"tab": "npcs", "npc_id": str(npc["id"])}))


func _on_atlas_changed(_cid: String) -> void:
	if is_instance_valid(_maps_box) and is_visible_in_tree():
		rebuild_box(_maps_box, _fill_maps)


func _fill_maps() -> void:
	var wid := str(doc["id"])
	var maps := Atlas.world_maps(wid)
	var places := Atlas.world_places(wid)
	if maps.is_empty():
		_maps_box.add_child(UI.muted(tr("No map yet. Maps belong to the world: every campaign of it uses them, each with its own party, veil and what its players know."), true))
		return
	_maps_box.add_child(UI.muted(tr("Every campaign of this world uses these maps, each with its own party, veil and what its players know."), true))
	for m: Dictionary in maps:
		var mid := str(m["id"])
		var n := places.filter(func(p: Dictionary) -> bool: return str(p.get("map_id", "")) == mid).size()
		var parent := ""
		for p: Dictionary in places:
			if str(p.get("submap_id", "")) == mid and str(p.get("map_id", "")) != mid:
				parent = str(p.get("name", ""))
		var sub := tr("1 place") if n == 1 else tr("%d places") % n
		if not parent.is_empty():
			sub = "%s · %s" % [tr("Map of %s") % parent, sub]
		var name := UI.label(str(m.get("name", "")), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line := UI.muted(sub)
		line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var texts := UI.vbox([name, line], 2)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var row := UI.hbox([CampaignUi.thumb(str(m.get("asset_id", "")), 96, 60, "map"), texts, UI.icon_rect("chevron-right", 16, AppTheme.FAINT)], 12)
		_maps_box.add_child(CampaignUi.click_card(row, _open_map.bind(mid, false), 0, 0, tr("Open map")))


## Maps are edited on the map tab of a campaign of the world (party, veil and knowledge are the campaign's).
func _open_map(map_id: String, add: bool) -> void:
	var camps := Wiki.campaigns_of(str(doc["id"]))
	if camps.is_empty():
		UI.alert(self, tr("World maps"), tr("Create a campaign in this world first: maps are edited on its map tab and then belong to the whole world."))
		return
	var args := {"campaign_id": str(camps[0]["id"]), "tab": "atlas"}
	if not map_id.is_empty():
		args["map_id"] = map_id
	if add:
		args["add_map"] = true
	App.navigate("campaigns", args)


func _new_page(kind_key: String) -> void:
	var wid := str(doc["id"])
	UI.prompt(self, tr("New %s") % Wiki.kind_label(wid, kind_key), tr("Name"), "", func(title: String) -> void:
		var n := Wiki.new_page(wid, kind_key, title)
		if not n.is_empty():
			App.navigate("wiki", {"page_id": str(n["id"]), "edit": true}))


func _calendar_text(camps: Array) -> String:
	var wc: Variant = doc.get("calendar", {})
	var def: Dictionary = (wc as Dictionary).get("def", {}) if wc is Dictionary and (wc as Dictionary).get("def") is Dictionary else {}
	if def.is_empty():
		def = CalendarDef.template("gregorian")
	var key := str(def.get("template", ""))
	var label := I18n.t(CalendarDef.TEMPLATE_LABELS["custom"])
	for c: Array in CalendarFiles.choices():
		if c[1] == key:
			label = str(c[0])
	return label


## The calendar setup lives on the calendar tab of a campaign; what it changes there applies to the whole world.
func _change_calendar() -> void:
	var camps := Wiki.campaigns_of(str(doc["id"]))
	if camps.is_empty():
		UI.alert(self, tr("Calendar"), tr("Create a campaign in this world first: the calendar is set up on its calendar tab and then applies to the whole world."))
		return
	App.navigate("campaigns", {"campaign_id": str(camps[0]["id"]), "tab": "calendar", "setup": true})


func _edit_currency() -> void:
	var wid := str(doc["id"])
	var cur := Wiki.section(wid, "currency", CampaignMoney.defaults()).duplicate(true)
	var content := UI.vbox([CampaignMoney.form(cur, func() -> void: pass),
		UI.muted(tr("Purses of all campaigns of this world are exchanged automatically."), true)], 12)
	UI.dialog(self, tr("Currency"), UI.margin(content, 4), func() -> void:
		var camps := Wiki.campaigns_of(wid)
		if camps.is_empty():
			Wiki.section(wid, "currency", CampaignMoney.defaults()).merge(cur, true)
			Wiki.save_world(doc)
		else:
			CampaignMoney.set_currency(camps[0], cur)
		_refresh(), tr("Apply"), 560, 300)
