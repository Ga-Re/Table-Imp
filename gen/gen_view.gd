extends Control
## View "generators" (F5): quick NPCs, names, taverns, rumours & plot hooks, treasure, shops and the GM's
## own roll tables. Every result can be re-rolled as a whole or per field (locked fields stay), copied as
## Markdown, saved as a note (NPCs as real NPCs in people/ — gengap, wave 8) or added to the current scene as a
## linked note. German results use German item names (GenItems; "German item names …" in Treasure / Shop).
## Navigation args: {tab = "npc" | "names" | "tavern" | "rumour" | "treasure" | "loot" | "shop" | "tables" | "encounter"}
## Loot tables (December 2026): tab "loot" = LootTablesPanel ({tab = "loot", table_id}); the Treasure tab's kind "Own
## composition" is a row list (LootRowsEditor) that can be saved as a loot table.
## enemiestab (wave 9): tab "encounter" = "Encounters" (GenEncounters: random encounter generator + encounter tables,
## formerly in the Enemies view): {section = "encounter", campaign_id, scene_id, party_level, party_size, group_id}
## | {section = "tables", table_id}. Note: {tab = "tables"} stays the GM's own roll tables.

const SETTING := "gen_view"
## [id, English label, icon]
const TABS := [
	["npc", "NPC", "user"], ["names", "Names", "tag"], ["tavern", "Tavern", "flame"],
	["rumour", "Rumours & hooks", "message-square"], ["treasure", "Treasure", "crown"], ["shop", "Shop", "store"],
	["tables", "Roll tables", "table"], ["encounter", "Encounters", "swords"],
	["loot", "Loot tables", "package"],      # appended: the saved tab index of the older tabs stays valid
]
## The order the tabs are shown in (TABS keeps its indexes): the loot tables stand next to Treasure.
const TAB_ORDER := ["npc", "names", "tavern", "rumour", "treasure", "loot", "shop", "tables", "encounter"]
const HISTORY_MAX := 15
const OCCUPATION_TAGS := [["tavern", "Tavern folk"], ["craft", "Crafts"], ["rural", "Countryside"], ["trade", "Trade"],
	["criminal", "Underworld"], ["law", "Law & order"], ["faith", "Faith"], ["learned", "Scholars"], ["noble", "Nobility"],
	["martial", "Soldiers"], ["entertain", "Entertainers"], ["travel", "Travellers"], ["poor", "Poor folk"]]

var _tabs: AppTabs
var _pages: Dictionary = {}          # tab id -> Control
var _page_host: Control
var _campaign_opt: OptionButton
var _st: Dictionary = {}
var _results: Dictionary = {}        # tab id -> result
var _history: Dictionary = {}        # tab id -> Array of results
var _cards: Dictionary = {}          # tab id -> GenCard
var _hist_lists: Dictionary = {}     # tab id -> ItemList
var _save_btns: Dictionary = {}      # tab id -> Button
var _bars: Dictionary = {}           # tab id -> action bar
# options
var _npc_species: OptionButton
var _npc_gender: OptionButton
var _npc_culture: OptionButton
var _npc_occ: OptionButton
var _tav_tier: OptionButton
var _tav_culture: OptionButton
var _rum_type: OptionButton
var _rum_tier: OptionButton
var _tr_mode: OptionButton
var _tr_tier: OptionButton
var _tr_count: SpinBox
var _tr_count_row: Control
var _tr_magic: OptionButton
var _tr_info: Label
var _tr_tier_row: Control
var _tr_rows: LootRowsEditor
var _tr_custom: Control
var _loot: LootTablesPanel
var _shop_magic: OptionButton
var _shop_info: Label
var _shop_kind: OptionButton
var _shop_settle: OptionButton
var _shop_place: OptionButton
# names
var _nm_culture: OptionButton
var _nm_gender: OptionButton
var _nm_surname: CheckBox
var _nm_count: OptionButton
var _nm_samples: TextEdit
var _nm_flow: HFlowContainer
var _nm_title: Label
var _nm_last: PackedStringArray = []
var _tables: GenTablesPanel
var _encounters: GenEncounters
var _msrc: Array = []                # cached GenEngine.magic_sources(): one compendium scan per tab show / change
var _msrc_ok := false
var _msrc_refresh_queued := false


func _ready() -> void:
	var s: Variant = App.get_setting(SETTING, {})
	_st = (s as Dictionary).duplicate() if s is Dictionary else {}
	_build()
	# the main scene is rebuilt after a language switch: write pending recent results first
	App.language_changed.connect(func() -> void:
		if _recent_timer != null and not _recent_timer.is_stopped():
			_recent_timer.stop()
			save_recent_now())
	Campaigns.changed.connect(func(kind: String, _id: String) -> void:
		if kind == "campaign":
			_fill_campaigns())
	var comp := get_node_or_null("/root/Compendium")
	if comp != null and comp.has_signal("changed"):
		comp.connect("changed", _on_compendium_changed)


func open(args: Dictionary) -> void:
	var tab := str(args.get("tab", ""))
	# enemiestab (wave 9): {section = "encounter" | "tables"} opens the Encounters tab
	var section := str(args.get("section", ""))
	if section in ["encounter", "tables", "travel"]:
		tab = "encounter"
	if tab == "encounter" and _encounters != null and (not section.is_empty() or args.has("table_id")):
		_encounters.open(args)       # before the tab is shown: activate() then keeps the requested section
	if tab == "loot" and _loot != null and args.has("table_id"):
		_loot.select_table(str(args["table_id"]))
	for i in TABS.size():
		if str(TABS[i][0]) == tab:
			_tabs.select(tab)
			_show_tab(i)


## The Encounters tab (enemiestab, wave 9).
func encounters() -> GenEncounters:
	return _encounters

# ================================================================ layout

func _build() -> void:
	_tabs = AppTabs.new()
	for key: String in TAB_ORDER:
		var t: Array = TABS[_tab_index(key)]
		_tabs.add_tab(str(t[0]), I18n.t(str(t[1])), str(t[2]))
	_tabs.tab_selected.connect(func(key: String) -> void: _show_tab(_tab_index(key)))
	_campaign_opt = UI.option([], null, func(v: Variant) -> void:
		GenActions.set_campaign(str(v))
		if _tables != null:
			_tables.set_campaign(str(v)))
	_campaign_opt.fit_to_longest_item = false
	_campaign_opt.clip_text = true
	_campaign_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS   # gengap (wave 8): long campaign names end in "…"
	_campaign_opt.custom_minimum_size.x = UI.s(190)
	_campaign_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_campaign_opt.tooltip_text = tr("Campaign whose notes receive saved results")
	_fill_campaigns()
	var notes_to := UI.label(tr("Notes go to"), "Muted")
	var header := UI.header(tr("Generators"), [notes_to, _campaign_opt])
	_page_host = Control.new()
	_page_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.full_rect(UI.margin(UI.vbox([header, _tabs, _page_host], 12), AppDesign.view_margin(20))))
	_pages["npc"] = _gen_page("npc", _npc_form())
	_pages["names"] = _names_page()
	_pages["tavern"] = _gen_page("tavern", _tavern_form())
	_pages["rumour"] = _gen_page("rumour", _rumour_form())
	_pages["treasure"] = _gen_page("treasure", _treasure_form())
	_pages["shop"] = _gen_page("shop", _shop_form())
	_loot = LootTablesPanel.new()
	_loot.campaign = _selected_campaign
	_loot.magic_source = _magic_source
	_pages["loot"] = _loot
	_tables = GenTablesPanel.new()
	_tables.set_campaign(_selected_campaign())
	_pages["tables"] = _tables
	_encounters = GenEncounters.new()
	_encounters.note_campaign = _selected_campaign
	_pages["encounter"] = _encounters
	for id: String in _pages:
		var p: Control = _pages[id]
		_page_host.add_child(UI.full_rect(p))
		p.visible = false
	_load_recent()                       # before the first tab is shown: a restored result is shown, not a new one
	var cur := clampi(int(_st.get("tab", 0)), 0, TABS.size() - 1)
	_tabs.select(str(TABS[cur][0]))
	_show_tab(cur)


func _fill_campaigns() -> void:
	UI.option_set_items(_campaign_opt, GenActions.campaign_items(), GenActions.default_campaign())
	if _tables != null:
		_tables.set_campaign(_selected_campaign())


## The "Notes go to" choice ("" = general notes).
func _selected_campaign() -> String:
	var v: Variant = UI.option_value(_campaign_opt)
	return str(v) if v != null else ""


func _tab_index(key: String) -> int:
	for i in TABS.size():
		if str(TABS[i][0]) == key:
			return i
	return 0


func _show_tab(i: int) -> void:
	var id := str(TABS[i][0])
	for k: String in _pages:
		(_pages[k] as Control).visible = k == id
	_set_setting("tab", i)
	if id == "treasure" or id == "shop":
		_refresh_magic_opts()
	if id == "encounter":
		_encounters.activate()
	elif id != "names" and id != "tables" and id != "loot" and not _results.has(id):
		_generate(id)
	elif id == "names" and _nm_last.is_empty():
		_gen_names()


func _set_setting(key: String, v: Variant) -> void:
	_st[key] = v
	App.set_setting(SETTING, _st.duplicate())


## OptionButton bound to a setting key.
func _opt(items: Array, key: String, def: Variant, then: Callable = Callable()) -> OptionButton:
	var o := UI.option(items, _st.get(key, def), func(v: Variant) -> void:
		_set_setting(key, v)
		if then.is_valid():
			then.call())
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(120)
	return o


func _culture_items(first: String) -> Array:
	var items: Array = [[first, ""]]
	for c: Dictionary in GenEngine.cultures():
		items.append([str(c["label"]), str(c["key"])])
	return items


func _gender_items() -> Array:
	return [[I18n.t("Any##gender"), ""], [tr("Female"), "f"], [tr("Male"), "m"]]

# ================================================================ generator pages

func _gen_page(tab: String, form: Array) -> Control:
	var gen_btn := UI.primary(tr("Generate"), "dices", func() -> void: _generate(tab))
	gen_btn.tooltip_text = tr("New result with all fields")
	var hist := ItemList.new()
	hist.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	hist.custom_minimum_size.y = UI.s(90)
	hist.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hist.item_selected.connect(func(i: int) -> void:
		var list: Array = _history.get(tab, [])
		if i >= 0 and i < list.size():
			_set_result(tab, list[i], false))
	_hist_lists[tab] = hist
	var form_box := UI.vbox(form, 8)
	var left := UI.vbox([UI.section(tr("Options"), form_box), gen_btn, UI.label(tr("Recent").to_upper(), "Small"), hist], 10)
	var left_panel := UI.panel(left, "Card")
	left_panel.custom_minimum_size.x = UI.s(282)   # option texts such as "Matching the species" stay whole
	var card := GenCard.new()
	card.reroll_field.connect(func(key: String) -> void:
		if _results.has(tab):
			_set_result(tab, GenEngine.reroll(_results[tab], key), false))
	card.lock_changed.connect(func(key: String, on: bool) -> void:
		if _results.has(tab):
			GenEngine.set_locked(_results[tab], key, on)
			card.show_result(_results[tab]))
	_cards[tab] = card
	var reroll := UI.button(tr("Re-roll"), "refresh-cw", func() -> void:
		if _results.has(tab):
			_set_result(tab, GenEngine.reroll(_results[tab]), true), "", tr("New values for every field that is not locked"))
	var copy := UI.button(tr("Copy"), "copy", func() -> void: GenActions.copy(_results.get(tab, {})), "Flat", tr("Copy as Markdown"))
	var save := UI.button(tr("Save as note"), "notebook-pen", func() -> void:
		GenActions.save_note(_results.get(tab, {}), _selected_campaign()), "Flat")
	_save_btns[tab] = save
	var scene := UI.button(tr("Add to scene"), "drama", func() -> void: GenActions.add_to_scene(self, _results.get(tab, {})), "Flat",
		tr("Adds the result as a note to the scene running in Play, or to a scene you choose. An NPC also becomes a real NPC."))
	var bar := UI.flow([reroll, copy, save, scene], 6)
	if tab == "treasure":
		bar.add_child(UI.button(tr("Coins to the party purse"), "plus", func() -> void: GenActions.to_purse(_results.get(tab, {}), _selected_campaign()), "Flat",
			tr("Puts the coins of this treasure into the purse of the chosen campaign")))
	_bars[tab] = bar
	var right := UI.vbox([bar, UI.scroll(UI.margin(card, 0, 0, 0))], 10)
	(right.get_child(1) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var left_scroll := UI.scroll(left_panel)
	left_scroll.custom_minimum_size.x = UI.s(282)
	left_scroll.size_flags_horizontal = Control.SIZE_FILL
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var split := UI.hsplit(left_scroll, right, 312)
	return split


func _npc_form() -> Array:
	var sp: Array = [[I18n.t("Any##species"), ""]]
	for s: Dictionary in GenEngine.species_list():
		sp.append([str(s["label"]), str(s["key"])])
	_npc_species = _opt(sp, "npc_species", "")
	_npc_gender = _opt(_gender_items(), "npc_gender", "")
	_npc_culture = _opt(_culture_items(tr("Matching the species")), "npc_culture", "")
	var occ: Array = [[I18n.t("Any##occupation"), ""]]
	for o: Array in OCCUPATION_TAGS:
		occ.append([tr(str(o[1])), o[0]])
	_npc_occ = _opt(occ, "npc_occ", "")
	return [UI.form_row(tr("Species"), _npc_species, 82), UI.form_row(tr("Gender"), _npc_gender, 82),
		UI.form_row(tr("Names"), _npc_culture, 82), UI.form_row(tr("Occupation"), _npc_occ, 82)]


func _tavern_form() -> Array:
	var tiers: Array = [[I18n.t("Any##quality"), ""]]
	for t: Dictionary in GenEngine.tavern_tiers():
		tiers.append([str(t["label"]), str(t["key"])])
	_tav_tier = _opt(tiers, "tav_tier", "")
	_tav_culture = _opt(_culture_items(I18n.t("Any##culture")), "tav_culture", "")
	return [UI.form_row(tr("Quality"), _tav_tier, 82), UI.form_row(tr("Names"), _tav_culture, 82),
		UI.muted(tr("Meal, lodging, ale and wine prices follow the SRD 5.2.1 lifestyle tiers."), true)]


func _rumour_form() -> Array:
	_rum_type = _opt([[tr("Rumour"), "rumour"], [tr("Plot hook"), "hook"]], "rum_type", "rumour", func() -> void: _generate("rumour"))
	_rum_tier = _opt(_tier_items(), "rum_tier", "t1")
	return [UI.form_row(I18n.t("Type##gen"), _rum_type, 82), UI.form_row(tr("Reward"), _rum_tier, 82),
		UI.muted(tr("Rumours come with a truth value only you see."), true)]


func _tier_items() -> Array:
	var items: Array = []
	for t: Dictionary in GenEngine.treasure_tiers():
		items.append([str(t["label"]), str(t["key"])])
	return items


func _treasure_form() -> Array:
	_tr_mode = _opt([[tr("Individual treasure"), "individual"], [tr("Treasure hoard"), "hoard"], [tr("Own composition"), "custom"]], "tr_mode", "individual", _update_treasure_form)
	_tr_mode.tooltip_text = tr("Individual treasure and hoard follow the challenge. Own composition: you set how many items of which kind drop.")
	_tr_tier = _opt(_tier_items(), "tr_tier", "t1")
	_tr_tier_row = UI.form_row(tr("Challenge"), _tr_tier, 82)
	_tr_rows = LootRowsEditor.new()
	_tr_rows.set_rows(_st["tr_rows"] if _st.get("tr_rows") is Array else LootTables.default_rows())
	_tr_rows.changed.connect(func() -> void: _set_setting("tr_rows", _tr_rows.rows()))
	var save_tbl := UI.button(tr("Save as loot table …"), "save" if UI.has_icon("save") else "plus", _save_rows_as_table, "Flat",
		tr("Keeps this composition as a loot table you can give to monsters and roll in Play"))
	var load_tbl := UI.button(tr("Take from a table …"), "package", _load_rows_menu, "Flat", tr("Replaces the rows with those of a loot table"))
	var reset := UI.button(tr("Reset"), "refresh-cw", func() -> void:
		_tr_rows.set_rows(LootTables.default_rows())
		_set_setting("tr_rows", _tr_rows.rows()), "Flat", tr("Back to the starting rows"))
	_tr_custom = UI.vbox([UI.muted(tr("Each row: chance, how many, what. Amounts can be a number, a range (0-2) or dice (1d4)."), true), _tr_rows,
		UI.flow([save_tbl, load_tbl, reset], 4)], 8)
	_tr_count = UI.spin(1, 50, 1, float(_st.get("tr_count", 1)), func(v: float) -> void: _set_setting("tr_count", int(v)))
	_tr_count_row = UI.form_row(tr("Creatures"), _tr_count, 82)
	_tr_magic = _magic_opt()
	_tr_info = UI.muted("", true)
	_update_treasure_form()
	return [UI.form_row(I18n.t("Kind##treasure"), _tr_mode, 82), _tr_tier_row, _tr_count_row, _tr_custom,
		UI.form_row(tr("Magic items"), _tr_magic, 82), _tr_info, _names_button()]


func _save_rows_as_table() -> void:
	UI.prompt(self, tr("Save as loot table"), tr("Name"), tr("New loot table"), func(name: String) -> void:
		if name.strip_edges().is_empty():
			return
		var t := LootTables.create(name.strip_edges(), _tr_rows.rows())
		App.toast(tr("Loot table “%s” saved. Give it to monsters under “Loot tables”.") % str(t["name"]), "success")
		if _loot != null:
			_loot.refresh())


func _load_rows_menu() -> void:
	var items: Array = []
	for t: Dictionary in LootTables.list():
		items.append([str(t["name"]), "package", func() -> void:
			_tr_rows.set_rows(t["rows"])
			_set_setting("tr_rows", _tr_rows.rows())])
	if items.is_empty():
		App.toast(tr("There are no loot tables yet."), "info")
		return
	UI.context_menu(self, items)


func _update_treasure_form() -> void:
	if _tr_count_row == null:
		return
	var mode := str(_st.get("tr_mode", "individual"))
	_tr_count_row.modulate.a = 1.0 if mode == "individual" else 0.4
	_tr_count.editable = mode == "individual"
	_tr_count_row.visible = mode != "custom"
	_tr_tier_row.visible = mode != "custom"
	_tr_custom.visible = mode == "custom"
	_tr_info.text = _magic_info() + " " + tr("The treasure tables are this app's own; coin and magic item values follow SRD 5.2.1.")


## Magic item source choice ("auto" | "srd" | compendium source id), shared by the Treasure and Shop tabs.
func _magic_items() -> Array:
	var items: Array = [[I18n.t("Automatic##magic"), "auto"], [tr("Bundled SRD 5.2.1 list"), "srd"]]
	for src: Dictionary in _magic_srcs():
		items.append([str(src["name"]), str(src["id"])])
	return items


## GenEngine.magic_sources(), cached: the Treasure / Shop pickers, info texts and every Generate reuse one
## compendium scan. Invalidated when one of those tabs is shown and when the compendium changes.
func _magic_srcs() -> Array:
	if not _msrc_ok:
		_msrc = GenEngine.magic_sources()
		_msrc_ok = true
	return _msrc


func _on_compendium_changed() -> void:
	_msrc_ok = false
	if _msrc_refresh_queued or not is_visible_in_tree():
		return
	var shown := false
	for id: String in ["treasure", "shop"]:
		if _pages.has(id) and (_pages[id] as Control).visible:
			shown = true
	if shown:
		_msrc_refresh_queued = true
		(func() -> void:
			_msrc_refresh_queued = false
			if is_inside_tree():
				_refresh_magic_opts()).call_deferred()


func _magic_source() -> String:
	var v := str(_st.get("magic_source", "srd" if bool(_st.get("tr_srd", false)) else "auto"))
	for it: Array in _magic_items():
		if str(it[1]) == v:
			return v
	return "auto"


func _magic_opt() -> OptionButton:
	var o := UI.option(_magic_items(), _magic_source(), func(v: Variant) -> void:
		_set_setting("magic_source", str(v))
		_sync_magic())
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(120)
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.tooltip_text = tr("Where magic items for treasure and shops come from")
	return o


## Re-reads the compendium sources (they may have been synced or switched off since the view was built).
func _refresh_magic_opts() -> void:
	_msrc_ok = false
	var items := _magic_items()
	var values: Array = []
	for it: Array in items:
		values.append(it[1])
	for o: OptionButton in [_tr_magic, _shop_magic]:
		if o == null or values == o.get_meta("values", []):
			continue
		UI.option_set_items(o, items, _magic_source())
	_sync_magic()


func _sync_magic() -> void:
	for o: OptionButton in [_tr_magic, _shop_magic]:
		if o != null:
			UI.option_select(o, _magic_source())
	if _shop_info != null:
		_shop_info.text = tr("Prices follow the SRD 5.2.1 equipment list; magic items by settlement size.") + " " + _magic_info()
	_update_treasure_form()


## Where magic items currently come from (translated sentence).
func _magic_info() -> String:
	var src := _magic_source()
	if src == "srd":
		return tr("Magic items come from the bundled SRD 5.2.1 list (names only).")
	var names: Array[String] = []
	for m: Dictionary in _magic_srcs():
		if (src == "auto" and bool(m["auto"])) or str(m["id"]) == src:
			names.append(str(m["name"]))
	if names.is_empty():
		return tr("No 5E compendium source with magic items is enabled: magic items come from the bundled SRD 5.2.1 list (names only).")
	return tr("Magic items come from your compendium: %s; where it has too few of a rarity, the bundled SRD 5.2.1 list fills in. Each result names the sources it used.") % ", ".join(names)


func _shop_form() -> Array:
	var kinds: Array = [[I18n.t("Any##shop"), ""]]
	for k: Dictionary in GenEngine.shop_kinds():
		kinds.append([str(k["label"]), str(k["key"])])
	_shop_kind = _opt(kinds, "shop_kind", "")
	var st: Array = []
	for s: Dictionary in GenEngine.settlements():
		st.append([str(s["label"]), str(s["key"])])
	_shop_settle = _opt(st, "shop_settle", "town")
	_shop_magic = _magic_opt()
	_shop_info = UI.muted("", true)
	_sync_magic()
	_shop_place = _opt(_shop_places(), "shop_place", "")
	_shop_place.name = "ShopPlace"
	_shop_place.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_shop_place.tooltip_text = tr("Prices, scarce goods and currency of a region or town (card of the place on the world map)")
	return [UI.form_row(tr("Shop"), _shop_kind, 82), UI.form_row(tr("Settlement"), _shop_settle, 82), UI.form_row(tr("Place"), _shop_place, 82),
		UI.form_row(tr("Magic items"), _shop_magic, 82), _shop_info, _names_button()]


## gengap (wave 8): "German item names …" — only in German (English results use the English names).
func _names_button() -> Control:
	var b := UI.button(tr("German item names …"), "languages" if UI.has_icon("languages") else "type", open_item_names, "Flat",
		tr("Check and add German names of magic items"))
	b.visible = I18n.language == "de"
	return b


## Opens the German item names editor; afterwards the shown treasure / shop results use the new names.
func open_item_names() -> AcceptDialog:
	return GenItemNames.open(self, _relocalize_results)


func _relocalize_results() -> void:
	if not is_inside_tree():
		return
	for tab: String in ["treasure", "shop"]:
		for r: Dictionary in _history.get(tab, []):
			GenEngine.relocalize(r)
		if _results.has(tab):
			GenEngine.relocalize(_results[tab])
			var card: GenCard = _cards.get(tab)
			if card != null:
				card.show_result(_results[tab])
	_queue_save_recent()


## Where the shop is: with the party, nowhere special, or in a region or town with its own prices.
func _shop_places() -> Array:
	var cid := GenActions.default_campaign()
	var here := WorldLocal.here(cid)
	var out: Array = [[tr("With the party") + (": " + WorldLocal.title(here[0]) if not here.is_empty() else ""), ""], [tr("Usual prices"), "-"]]
	var wid := WorldPrefs.world_for(cid)
	var towns: Array = []
	for pid: String in WorldLocal.all(wid) if not wid.is_empty() else {}:
		if Notes.has_note(pid):
			towns.append([WorldLocal.title(pid), pid])
	towns.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	return out + towns


func _shop_level() -> Dictionary:
	var cid := GenActions.default_campaign()
	var place := str(_st.get("shop_place", ""))
	if cid.is_empty() or place == "-":
		return {}
	if place.is_empty():
		var here := WorldLocal.here(cid)
		place = here[0] if not here.is_empty() else ""
	if not Notes.has_note(place):
		return {}
	return {"place": place, "level": CampaignMoney.prices(cid, place)}


func _kind_opts(tab: String) -> Array:
	match tab:
		"npc":
			return ["npc", {"species": _st.get("npc_species", ""), "gender": _st.get("npc_gender", ""),
				"culture": _st.get("npc_culture", ""), "occupation_tag": _st.get("npc_occ", "")}]
		"tavern":
			return ["tavern", {"tier": _st.get("tav_tier", ""), "culture": _st.get("tav_culture", "")}]
		"rumour":
			return [str(_st.get("rum_type", "rumour")), {"tier": _st.get("rum_tier", "t1")}]
		"treasure":
			if str(_st.get("tr_mode", "individual")) == "custom" and _tr_rows != null:
				return ["treasure", {"rows": _tr_rows.rows(), "name": tr("Treasure"), "magic_source": _magic_source()}]
			return ["treasure", {"mode": _st.get("tr_mode", "individual"), "tier": _st.get("tr_tier", "t1"),
				"count": int(_st.get("tr_count", 1)), "magic_source": _magic_source()}]
		"shop":
			return ["shop", {"kind": _st.get("shop_kind", ""), "settlement": _st.get("shop_settle", "town"), "magic_source": _magic_source()}.merged(_shop_level())]
	return ["", {}]


func _generate(tab: String) -> void:
	var ko := _kind_opts(tab)
	var r := GenEngine.generate(str(ko[0]), ko[1])
	if not r.is_empty():
		_set_result(tab, r, true)


func _set_result(tab: String, r: Dictionary, to_history: bool) -> void:
	_results[tab] = r
	var card: GenCard = _cards.get(tab)
	if card != null:
		card.show_result(r)
	var save: Button = _save_btns.get(tab)
	if save != null:
		save.text = GenActions.save_label(r)
	if to_history:
		var list: Array = _history.get(tab, [])
		list.push_front(r)
		if list.size() > HISTORY_MAX:
			list.resize(HISTORY_MAX)
		_history[tab] = list
		_fill_history(tab, 0)
		_queue_save_recent()


func _fill_history(tab: String, sel: int) -> void:
	var il: ItemList = _hist_lists.get(tab)
	if il == null:
		return
	il.clear()
	for e: Dictionary in _history.get(tab, []):
		il.add_item(str(e.get("title", "?")))
	if sel >= 0 and sel < il.item_count:
		il.select(sel)


# gengap (wave 8): the "Recent" lists survive a restart (gen/recent.json) and come back in the current language.
func _load_recent() -> void:
	var d := GenEngine.load_recent()
	for tab: String in d:
		if _hist_lists.has(tab) and not (d[tab] as Array).is_empty():
			_history[tab] = d[tab]
			_set_result(tab, d[tab][0], false)
			_fill_history(tab, 0)


var _recent_timer: Timer


func _queue_save_recent() -> void:
	if _recent_timer == null:
		_recent_timer = Timer.new()
		_recent_timer.one_shot = true
		_recent_timer.wait_time = 0.8
		_recent_timer.timeout.connect(save_recent_now)
		add_child(_recent_timer)
	if _recent_timer.is_inside_tree():
		_recent_timer.start()
	else:
		save_recent_now()


func save_recent_now() -> void:
	GenEngine.save_recent(_history, HISTORY_MAX)


func _exit_tree() -> void:
	if _recent_timer != null and not _recent_timer.is_stopped():
		_recent_timer.stop()
		save_recent_now()


## Current result of a tab ({} if none) — for tests / drivers.
func result_of(tab: String) -> Dictionary:
	return _results.get(tab, {})

# ================================================================ names page

func _names_page() -> Control:
	_nm_culture = _opt(_culture_items(I18n.t("Any##culture")), "nm_culture", "")
	_nm_gender = _opt(_gender_items(), "nm_gender", "")
	_nm_surname = UI.check(tr("With family names"), bool(_st.get("nm_surname", true)), func(on: bool) -> void: _set_setting("nm_surname", on))
	_nm_count = _opt([["12", "12"], ["24", "24"], ["48", "48"]], "nm_count", "24")
	var gen_btn := UI.primary(tr("Generate"), "dices", _gen_names)
	_nm_samples = UI.text_edit(str(_st.get("nm_samples", "")), tr("One name per line, at least 5 …"), 110, func(_t: String) -> void:
		_set_setting("nm_samples", _nm_samples.text))
	var learn := UI.button(tr("Generate from examples"), "sparkles", _gen_markov)
	var learn_box := UI.vbox([UI.muted(tr("Paste names from your setting; new names follow their letter patterns."), true), _nm_samples, learn], 6)
	var fold := UI.fold(tr("Learn from example names"), learn_box, bool(_st.get("nm_fold", false)), func(on: bool) -> void: _set_setting("nm_fold", on))
	var left := UI.vbox([UI.section(tr("Options"), UI.vbox([UI.form_row(tr("Culture"), _nm_culture, 82),
		UI.form_row(tr("Gender"), _nm_gender, 82), UI.form_row(tr("Count"), _nm_count, 82), _nm_surname], 8)), gen_btn, fold], 10)
	var left_panel := UI.panel(left, "Card")
	left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left_scroll := UI.scroll(left_panel)
	left_scroll.custom_minimum_size.x = UI.s(250)
	left_scroll.size_flags_horizontal = Control.SIZE_FILL
	_nm_title = UI.label("", "Muted")
	var copy_all := UI.button(tr("Copy all"), "copy", func() -> void:
		DisplayServer.clipboard_set("\n".join(_nm_last))
		App.toast(tr("Copied to the clipboard."), "success"), "Flat")
	_nm_flow = UI.flow([], 6)
	_nm_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var right := UI.vbox([UI.hbox([_nm_title, UI.spacer(), copy_all]), UI.muted(tr("Click a name to copy it or to build an NPC around it."), true), UI.scroll(_nm_flow)], 10)
	(right.get_child(2) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hsplit(left_scroll, right, 270)


func _gen_names() -> void:
	var n := GenEngine.names(int(str(_st.get("nm_count", "24"))), {"culture": _st.get("nm_culture", ""), "gender": _st.get("nm_gender", ""),
		"surname": bool(_st.get("nm_surname", true))})
	var c := str(_st.get("nm_culture", ""))
	var label := I18n.t("Any##culture")
	for e: Dictionary in GenEngine.cultures():
		if str(e["key"]) == c:
			label = str(e["label"])
	_show_names(n, label)


func _gen_markov() -> void:
	var samples := PackedStringArray()
	for l in _nm_samples.text.split("\n"):
		if not l.strip_edges().is_empty():
			samples.append(l.strip_edges())
	if samples.size() < 5:
		App.toast(tr("Enter at least 5 example names, one per line."), "warning")
		return
	var r := GenEngine.rng(GenEngine.new_seed(), "markov")
	var out := PackedStringArray()
	for _i in int(str(_st.get("nm_count", "24"))) * 3:
		var n := GenNames.markov(samples, r)
		if not n.is_empty() and not out.has(n):
			out.append(n)
		if out.size() >= int(str(_st.get("nm_count", "24"))):
			break
	if out.is_empty():
		App.toast(tr("No new names could be built from these examples. Add more or longer names."), "warning")
		return
	_show_names(out, tr("Learned from your examples"))


func _show_names(names: PackedStringArray, label: String) -> void:
	_nm_last = names
	_nm_title.text = tr("%d names · %s") % [names.size(), label]
	UI.clear(_nm_flow)
	for n in names:
		var b := UI.button(n, "", Callable(), "Chip")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.toggle_mode = false
		var name_v := n
		b.pressed.connect(func() -> void: _name_menu(name_v))
		_nm_flow.add_child(b)


func _name_menu(n: String) -> void:
	UI.context_menu(self, [
		[tr("Copy"), "copy", func() -> void:
			DisplayServer.clipboard_set(n)
			App.toast(tr("Copied “%s”.") % n, "success")],
		[tr("Build an NPC with this name"), "user", func() -> void: _npc_with_name(n)],
	])


func _npc_with_name(n: String) -> void:
	var keep := {"name": {"key": "name", "label": "Name", "text": n, "locked": true}}
	var ko := _kind_opts("npc")
	var r := GenEngine.npc(ko[1], -1, keep)
	for i in TABS.size():
		if str(TABS[i][0]) == "npc":
			_tabs.select("npc", true)
	_set_result("npc", r, true)
