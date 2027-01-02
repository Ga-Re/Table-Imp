extends Control
## View "generators" (F5): quick NPCs, names, taverns, rumours & plot hooks, treasure, shops, the GM's own generators
## (GenKit) and roll tables. Every result can be re-rolled as a whole or per field (locked fields stay), copied as Markdown,
## saved as a note (NPCs as real NPCs in people/) or added to the current scene as a linked note.
## Right of the page: the history of everything that was rolled (GenHistoryPanel), in every tab the same.
## The last tab "Lists" shows what the generators draw from (GenListsPanel); "Adjust" beside a generator leads to its lists.
##
## Navigation args: {tab = "npc" | "names" | "tavern" | "rumour" | "treasure" | "loot" | "shop" | "own:<id>" | "tables" |
##   "encounter" | "lists", list = id of a list, kind = only the lists of this generator}
## {tab = "loot", table_id}: LootTablesPanel; Treasure's kind "Own composition" is a row list (LootRowsEditor) that can be kept
## as a loot table.
## Tab "encounter" (GenEncounters): {section = "encounter", campaign_id, scene_id, party_level, party_size, group_id}
## | {section = "tables", table_id}. {tab = "tables"} stays the GM's own roll tables.

const SETTING := "gen_view"
## The tabs in their order: id, English label, icon. Own generators stand behind the shop.
const TABS := [
	["npc", "NPC", "user"], ["names", "Names", "tag"], ["tavern", "Tavern", "flame"], ["rumour", "Rumours & hooks", "message-square"],
	["treasure", "Treasure", "crown"], ["loot", "Loot tables", "package"], ["shop", "Shop", "store"],
	["tables", "Roll tables", "table"], ["encounter", "Encounters", "swords"], ["lists", "Lists##gen", "list"],
]
## The tab was once kept as a number, in this order.
const OLD_TABS := ["npc", "names", "tavern", "rumour", "treasure", "shop", "tables", "encounter", "loot"]
## What of the history belongs to a tab (GenHistory.kind_of).
const KINDS := {"npc": ["npc"], "names": ["names"], "tavern": ["tavern"], "rumour": ["rumour", "hook"], "treasure": ["treasure"], "loot": ["loot"], "shop": ["shop"],
	"tables": ["table"], "encounter": ["encounter"]}
const MIN_MIDDLE := 640.0                    # with less room for the page the history steps back

var _tabs: AppTabs
var _tab := ""
var _pages: Dictionary = {}                  # tab id -> Control
var _page_host: Control
var _split: HSplitContainer
var _side: Control                           # the history
var _history: GenHistoryPanel
var _hist_btn: Button
var _new_btn: Button
var _notes_to: Control
var _set_row: Control
var _campaign_opt: OptionButton
var _st: Dictionary = {}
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
var _nm_samples: TextEdit
var _env_rows: Array = []                    # [row, dropdown] of every page that asks where it is
var _culture_opts: Array = []                # [dropdown, first label]: an own list of names comes and goes
var _tables: GenTablesPanel
var _encounters: GenEncounters
var _lists: GenListsPanel
var _msrc: Array = []                        # cached GenEngine.magic_sources(): one compendium scan per tab show / change
var _msrc_ok := false
var _msrc_refresh_queued := false
var _sync_queued := false


func _ready() -> void:
	var s: Variant = App.get_setting(SETTING, {})
	_st = (s as Dictionary).duplicate() if s is Dictionary else {}
	_build()
	Campaigns.changed.connect(func(kind: String, _id: String) -> void:
		if kind == "campaign":
			_fill_campaigns())
	var comp := get_node_or_null("/root/Compendium")
	if comp != null and comp.has_signal("changed"):
		comp.connect("changed", _on_compendium_changed)
	GenKit.hub().changed.connect(_sync_soon)
	GenLists.hub().changed.connect(_sync_soon)
	WorldContext.bus().changed.connect(_sync_soon)
	resized.connect(_fit_side)


func open(args: Dictionary) -> void:
	var tab := str(args.get("tab", ""))
	# enemiestab (wave 9): {section = "encounter" | "tables"} opens the Encounters tab
	var section := str(args.get("section", ""))
	if section in ["encounter", "tables", "travel"]:
		tab = "encounter"
	if tab == "encounter" and (not section.is_empty() or args.has("table_id")):
		(_page("encounter") as GenEncounters).open(args)       # before the tab is shown: activate() then keeps the requested section
	if tab == "loot" and args.has("table_id"):
		_loot.select_table(str(args["table_id"]))
	if tab == "lists" and (args.has("kind") or args.has("list")):
		(_page("lists") as GenListsPanel).show_for(str(args.get("kind", "")), str(args.get("list", "")))
	if _tabs.keys().has(tab):
		show_tab(tab)


## The Encounters tab (enemiestab, wave 9).
func encounters() -> GenEncounters:
	return _encounters

# ================================================================ layout

func _build() -> void:
	_tabs = AppTabs.new()
	_tabs.keep_titles()
	_tabs.tab_selected.connect(show_tab)
	_new_btn = UI.icon_button("plus", I18n.t("New generator of your own …"), _new_menu)
	_new_btn.name = "NewGenerator"
	var picker := GenSetPicker.new().setup(true)
	picker.custom_minimum_size.x = UI.s(250)
	_set_row = UI.hbox([UI.label(I18n.t("Selection"), "Muted"), picker], 8)
	_set_row.visible = false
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
	_notes_to = UI.hbox([UI.label(tr("Notes go to"), "Muted"), _campaign_opt], 8)
	_hist_btn = UI.tool_button("history", tr("Show or hide the history"), null, func(on: bool) -> void:
		_set_setting(_side_key(), on)
		_fit_side())
	_hist_btn.name = "HistoryButton"
	var header := UI.header(tr("Generators"), [_notes_to, _set_row, _hist_btn])
	_page_host = Control.new()
	_page_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history = GenHistoryPanel.new().setup()
	_history.picked.connect(open_entry)
	_side = UI.panel(_history, "Card")
	_side.custom_minimum_size.x = UI.s(286)
	_split = HSplitContainer.new()
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.add_child(_page_host)
	_split.add_child(_side)
	add_child(UI.full_rect(UI.margin(UI.vbox([header, UI.hbox([_tabs, _new_btn], 6), _split], 12), AppDesign.view_margin(20))))
	_add_page("npc", _npc_form(), func() -> Array: return _kind_opts("npc"))
	_add_page("names", _names_form(), func() -> Array: return _kind_opts("names"))
	_add_page("tavern", _tavern_form(), func() -> Array: return _kind_opts("tavern"))
	_add_page("rumour", _rumour_form(), func() -> Array: return _kind_opts("rumour"))
	_add_page("treasure", _treasure_form(), func() -> Array: return _kind_opts("treasure"))
	_add_page("shop", _shop_form(), func() -> Array: return _kind_opts("shop"))
	_loot = LootTablesPanel.new()
	_loot.campaign = _selected_campaign
	_loot.magic_source = _magic_source
	_host_page("loot", _loot)
	_tables = GenTablesPanel.new()
	_tables.set_campaign(_selected_campaign())
	_host_page("tables", _tables)
	_encounters = GenEncounters.new()
	_encounters.note_campaign = _selected_campaign
	_host_page("encounter", _encounters)
	_sync_tabs()
	_sync_lists()
	var want := str(_st.get("tab_key", ""))
	if want.is_empty():
		want = str(OLD_TABS[clampi(int(_st.get("tab", 0)), 0, OLD_TABS.size() - 1)])
	show_tab(want if _tabs.keys().has(want) else "npc")


func _host_page(id: String, page: Control) -> void:
	_pages[id] = page
	_page_host.add_child(UI.full_rect(page))
	page.visible = false


func _add_page(id: String, form: Array, opts: Callable) -> void:
	_host_page(id, _make_page(id, form, opts))


func _make_page(id: String, form: Array, opts: Callable) -> GenPage:
	if id in ["npc", "tavern", "rumour", "shop"] or id.begins_with("own:"):
		form.append(_env_row())
	var page := GenPage.new().setup(id, KINDS.get(id, [id]), form, opts, _selected_campaign)
	page.shown.connect(func(r: Dictionary) -> void:
		if _tab == id:
			_history.current = str(r.get(GenHistory.ID, "")))
	page.adjust.connect(func(kind: String) -> void: _adjust(kind))
	match id:
		"treasure":
			page.bar.add_child(UI.button(tr("Coins to the party purse"), "plus", func() -> void: GenActions.to_purse(page.result, _selected_campaign()), "Flat",
				tr("Puts the coins of this treasure into the purse of the chosen campaign")))
		"names":
			(page.card as GenNamesCard).build_npc.connect(_npc_with_name)
	if GenKit.TEMPLATES.has(id):
		page.put_below(UI.button(tr("Build your own from it …"), "hammer", func() -> void: _rebuild(id), "Flat",
			tr("A copy of this generator whose rows you can change, take out and add to")))
	return page


## The page of a tab; the lists are built when they are opened for the first time.
func _page(id: String) -> Control:
	if id == "lists" and _lists == null:
		_lists = GenListsPanel.new()
		_lists.open_generator.connect(show_tab)
		_host_page("lists", _lists)
	if id.begins_with("own:") and not _pages.has(id):
		_own_page(id)
	return _pages.get(id)


func _fill_campaigns() -> void:
	UI.option_set_items(_campaign_opt, GenActions.campaign_items(), GenActions.default_campaign())
	if _tables != null:
		_tables.set_campaign(_selected_campaign())


## The "Notes go to" choice ("" = general notes).
func _selected_campaign() -> String:
	var v: Variant = UI.option_value(_campaign_opt)
	return str(v) if v != null else ""


func show_tab(id: String) -> void:
	var page := _page(id)
	if page == null:
		return
	_tab = id
	_tabs.select(id)
	for k: String in _pages:
		(_pages[k] as Control).visible = k == id
	_set_setting("tab_key", id)
	_set_row.visible = id == "lists"             # the lists are about selections, nothing is saved there
	_notes_to.visible = id != "lists"
	_new_btn.visible = id != "lists"
	if id == "treasure" or id == "shop":
		_refresh_magic_opts()
	if id == "encounter":
		_encounters.activate()
	if page is GenPage or page is GenKitPage:
		page.call("wake")
	_history.current = str(result_of(id).get(GenHistory.ID, ""))
	_history.set_context(_title_of(id), KINDS.get(id, [id]) if id != "lists" else [])
	_fit_side()


func _title_of(id: String) -> String:
	for t: Array in TABS:
		if t[0] == id:
			return I18n.t(str(t[1]))
	return GenKit.name_of(id.substr(4))


## The generators have the history open unless it was closed; beside tables, lists and the kit it comes on demand.
func _side_key() -> String:
	return "side" if _page(_tab) is GenPage or _page(_tab) is GenKitPage else "side_more"


func _fit_side() -> void:
	if _tab.is_empty():
		return
	var page := _page(_tab)
	var none := _tab == "lists" or (page is GenKitPage and (page as GenKitPage).editing())
	var on := bool(_st.get(_side_key(), page is GenPage or page is GenKitPage))
	_hist_btn.visible = not none
	_hist_btn.set_pressed_no_signal(on)
	_side.visible = on and not none and (size.x <= 0.0 or size.x >= UI.s(MIN_MIDDLE + 286) or _st.has(_side_key()))


## An entry of the history: shown where it came from, else in a window of its own.
func open_entry(e: Dictionary) -> void:
	var r := GenHistory.result_of(e)
	var kind := GenHistory.kind_of(r)
	var id := kind
	for k: String in KINDS:
		if (KINDS[k] as Array).has(kind):
			id = k
	var shown := false
	if id == "loot" or id == "tables":
		show_tab(id)
		shown = bool(_page(id).call("open_result", r))
	elif id == "encounter":
		_encounters.show_section("encounter")
		show_tab(id)
		_encounters.generator().open_result(r)
		shown = true
	elif _tabs.keys().has(id):
		show_tab(id)
		(_page(id) as GenPage if _page(id) is GenPage else (_page(id) as GenKitPage).show_page()).show_result(r)
		shown = true
	_history.current = str(e["id"])
	if not shown:
		GenActions.show_window(self, r)

# ================================================================ own generators

## Tabs for the generators that are there now.
func _sync_tabs() -> void:
	var want: Array = []
	for t: Array in TABS:
		if t[0] == "tables":
			for d: Dictionary in GenKit.all():
				want.append(["own:" + str(d["id"]), GenEngine.loc(d["name"]), str(d["icon"])])
		want.append([t[0], I18n.t(str(t[1])), t[2]])
	var state := JSON.stringify(want)
	if state == str(_tabs.get_meta("state", "")):
		return
	_tabs.set_meta("state", state)
	_tabs.clear_tabs()
	for w: Array in want:
		_tabs.add_tab(str(w[0]), str(w[1]), str(w[2]))
	for id: String in _pages.keys():
		if id.begins_with("own:") and not _tabs.keys().has(id):
			(_pages[id] as Control).queue_free()
			_pages.erase(id)
	if not _tab.is_empty():
		if _tabs.keys().has(_tab):
			_tabs.select(_tab)
		else:
			show_tab("npc")


## Lists, generators or the world changed: once, when everything of it is through.
func _sync_soon() -> void:
	if _sync_queued:
		return
	_sync_queued = true
	(func() -> void:
		_sync_queued = false
		if is_inside_tree():
			_sync_tabs()
			_sync_lists()).call_deferred()


## What the options offer because of the lists: own name cultures, and "Surroundings" when an entry asks for them.
func _sync_lists() -> void:
	for c: Array in _culture_opts:
		if is_instance_valid(c[0]):
			UI.option_set_items(c[0], _culture_items(str(c[1])))
	_env_rows = _env_rows.filter(func(e: Array) -> bool: return is_instance_valid(e[0]))
	var asked := GenLists.asks_for("place")
	for e: Array in _env_rows:
		(e[0] as Control).visible = asked


func _env_row() -> Control:
	var o := UI.option(GenActions.env_items(), GenActions.env(), func(v: Variant) -> void:
		GenActions.set_env(str(v))
		for e: Array in _env_rows:
			UI.option_select(e[1], str(v)))
	o.fit_to_longest_item = false
	o.clip_text = true
	o.tooltip_text = tr("Some entries of your lists only come up in certain surroundings")
	var row := UI.form_row(tr("Surroundings"), o, 82)
	row.name = "Surroundings"
	_env_rows.append([row, o])
	return row


func _own_page(id: String) -> void:
	var gen := id.substr(4)
	if GenKit.get_def(gen).is_empty():
		return
	var page := GenKitPage.new()
	page.gen = gen
	page.setup(_make_page(id, [], func() -> Array: return ["own", {"generator": gen}.merged(GenActions.env_opts())]))
	_host_page(id, page)
	page.switched.connect(_fit_side)
	page.open_generator.connect(func(other: String) -> void:
		_sync_tabs()
		show_tab("own:" + other)
		(_page("own:" + other) as GenKitPage).edit())
	page.open_list.connect(func(l: String) -> void:
		(_page("lists") as GenListsPanel).show_for("", l)
		show_tab("lists"))


func _adjust(kind: String) -> void:
	(_page("lists") as GenListsPanel).show_for(kind, _names_list() if kind == "names" else "")
	show_tab("lists")


## The list behind the culture that is chosen on the page "Names" ("" = any).
func _names_list() -> String:
	var c := str(_st.get("nm_culture", ""))
	return c.trim_prefix(GenLists.CULTURE) if c.begins_with(GenLists.CULTURE) else GenLists.NAMES + c if not GenNames.culture(c).is_empty() else ""


func _new_menu() -> void:
	var items: Array = [[tr("Empty generator"), "plus", func() -> void: _edit_new(GenKit.create(tr("New generator")))], null]
	for k: String in GenKit.TEMPLATES:
		items.append([tr("From “%s”") % GenEngine.kind_label({"kind": k}), str(GenKit.TEMPLATES[k][0]), func() -> void: _rebuild(k)])
	items.append(null)
	items.append([tr("More in the marketplace …"), "store", func() -> void: App.navigate("market", {"category": "lists"})])
	UI.context_menu(self, items)


func _rebuild(kind: String) -> void:
	_edit_new(GenKit.from_supplied(kind))


func _edit_new(def: Dictionary) -> void:
	if def.is_empty():
		return
	_sync_tabs()
	show_tab("own:" + str(def["id"]))
	(_page("own:" + str(def["id"])) as GenKitPage).edit()

# ================================================================ options of the generators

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


func _culture_opt(first: String, key: String) -> OptionButton:
	var o := _opt(_culture_items(first), key, "")
	_culture_opts.append([o, first])
	return o


func _gender_items() -> Array:
	return [[I18n.t("Any##gender"), ""], [tr("Female"), "f"], [tr("Male"), "m"]]


func _npc_form() -> Array:
	var sp: Array = [[I18n.t("Any##species"), ""]]
	for s: Dictionary in GenEngine.species_list():
		sp.append([str(s["label"]), str(s["key"])])
	_npc_species = _opt(sp, "npc_species", "")
	_npc_gender = _opt(_gender_items(), "npc_gender", "")
	_npc_culture = _culture_opt(tr("Matching the species"), "npc_culture")
	var occ: Array = [[I18n.t("Any##occupation"), ""]]
	for o: Array in GenLists.OCCUPATION_TAGS:
		occ.append([tr(str(o[1])), o[0]])
	_npc_occ = _opt(occ, "npc_occ", "")
	return [UI.form_row(tr("Species"), _npc_species, 82), UI.form_row(tr("Gender"), _npc_gender, 82),
		UI.form_row(tr("Names"), _npc_culture, 82), UI.form_row(tr("Occupation"), _npc_occ, 82)]


func _tavern_form() -> Array:
	var tiers: Array = [[I18n.t("Any##quality"), ""]]
	for t: Dictionary in GenEngine.tavern_tiers():
		tiers.append([str(t["label"]), str(t["key"])])
	_tav_tier = _opt(tiers, "tav_tier", "")
	_tav_culture = _culture_opt(I18n.t("Any##culture"), "tav_culture")
	return [UI.form_row(tr("Quality"), _tav_tier, 82), UI.form_row(tr("Names"), _tav_culture, 82),
		UI.muted(tr("Meal, lodging, ale and wine prices follow the SRD 5.2.1 lifestyle tiers."), true)]


func _rumour_form() -> Array:
	_rum_type = _opt([[tr("Rumour"), "rumour"], [tr("Plot hook"), "hook"]], "rum_type", "rumour", func() -> void: (_pages["rumour"] as GenPage).generate())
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


func _names_form() -> Array:
	var culture := _culture_opt(I18n.t("Any##culture"), "nm_culture")
	var gender := _opt(_gender_items(), "nm_gender", "")
	var surname := UI.check(tr("With family names"), bool(_st.get("nm_surname", true)), func(on: bool) -> void: _set_setting("nm_surname", on))
	var count := _opt([["12", "12"], ["24", "24"], ["48", "48"]], "nm_count", "24")
	_nm_samples = UI.text_edit(str(_st.get("nm_samples", "")), tr("One name per line, at least 5 …"), 110, func(_t: String) -> void:
		_set_setting("nm_samples", _nm_samples.text))
	var learn := UI.button(tr("Generate from examples"), "sparkles", learn_names)
	var keep := UI.button(tr("Keep as a name culture …"), "list-plus", _keep_samples, "Flat", tr("An own list of names that every generator can use"))
	var learn_box := UI.vbox([UI.muted(tr("Paste names from your setting; new names follow their letter patterns."), true), _nm_samples, UI.flow([learn, keep], 4)], 6)
	return [UI.form_row(tr("Culture"), culture, 82), UI.form_row(tr("Gender"), gender, 82), UI.form_row(tr("Count"), count, 82), surname,
		UI.fold(tr("Learn from example names"), learn_box, bool(_st.get("nm_fold", false)), func(on: bool) -> void: _set_setting("nm_fold", on))]


func _samples() -> PackedStringArray:
	var out := PackedStringArray()
	for l in _nm_samples.text.split("\n"):
		if not l.strip_edges().is_empty():
			out.append(l.strip_edges())
	if out.size() < 5:
		App.toast(tr("Enter at least 5 example names, one per line."), "warning")
		out.clear()
	return out


## New names after the pattern of the examples.
func learn_names() -> void:
	var s := _samples()
	if s.is_empty():
		return
	var r := GenEngine.names_result({"samples": Array(s), "count": int(str(_st.get("nm_count", "24"))), "label": tr("Learned from your examples")})
	if r.is_empty():
		App.toast(tr("No new names could be built from these examples. Add more or longer names."), "warning")
		return
	(_pages["names"] as GenPage)._take(r)


func _keep_samples() -> void:
	var s := _samples()
	if s.is_empty():
		return
	UI.prompt(self, tr("New name culture"), tr("Name"), tr("My names"), func(t: String) -> void:
		if t.strip_edges().is_empty():
			return
		var id := GenLists.create_list({"name": t.strip_edges(), "mode": "culture", "learn": true}, Array(s).map(func(n: String) -> Dictionary: return {"text": n}))
		_set_setting("nm_culture", GenLists.CULTURE + id)
		App.toast(tr("“%s” can be chosen as a name culture now.") % t.strip_edges(), "success"))


func _npc_with_name(n: String) -> void:
	var keep := {"name": {"key": "name", "label": "Name", "text": n, "locked": true}}
	var r := GenEngine.npc(_kind_opts("npc")[1], -1, keep)
	GenHistory.add(r)
	show_tab("npc")
	(_pages["npc"] as GenPage).show_result(r)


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
	if _msrc_refresh_queued or not is_visible_in_tree() or not _tab in ["treasure", "shop"]:
		return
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
	o.custom_minimum_size.x = UI.s(130)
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
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return b


## Opens the German item names editor; afterwards the results that are kept use the new names.
func open_item_names() -> AcceptDialog:
	return GenItemNames.open(self, _relocalize_results)


func _relocalize_results() -> void:
	if not is_inside_tree():
		return
	GenHistory.relocalize()
	for tab: String in ["treasure", "shop"]:
		var page: GenPage = _pages[tab]
		if not page.result.is_empty():
			GenEngine.relocalize(page.result)
			page.refresh()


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
				"culture": _st.get("npc_culture", ""), "occupation_tag": _st.get("npc_occ", "")}.merged(GenActions.env_opts())]
		"names":
			var c := str(_st.get("nm_culture", ""))
			var label := I18n.t("Any##culture")
			for e: Dictionary in GenEngine.cultures():
				if str(e["key"]) == c:
					label = str(e["label"])
			return ["names", {"culture": c, "gender": _st.get("nm_gender", ""), "surname": bool(_st.get("nm_surname", true)), "count": int(str(_st.get("nm_count", "24"))), "label": label}]
		"tavern":
			return ["tavern", {"tier": _st.get("tav_tier", ""), "culture": _st.get("tav_culture", "")}.merged(GenActions.env_opts())]
		"rumour":
			return [str(_st.get("rum_type", "rumour")), {"tier": _st.get("rum_tier", "t1")}.merged(GenActions.env_opts())]
		"treasure":
			if str(_st.get("tr_mode", "individual")) == "custom" and _tr_rows != null:
				return ["treasure", {"rows": _tr_rows.rows(), "name": tr("Treasure"), "magic_source": _magic_source()}]
			return ["treasure", {"mode": _st.get("tr_mode", "individual"), "tier": _st.get("tr_tier", "t1"),
				"count": int(_st.get("tr_count", 1)), "magic_source": _magic_source()}]
		"shop":
			return ["shop", {"kind": _st.get("shop_kind", ""), "settlement": _st.get("shop_settle", "town"), "magic_source": _magic_source()}.merged(_shop_level()).merged(GenActions.env_opts())]
	return ["", {}]


## Current result of a tab ({} if none) — for tests / drivers.
func result_of(tab: String) -> Dictionary:
	var p: Control = _pages.get(tab)
	if p is GenKitPage:
		p = (p as GenKitPage).page
	return (p as GenPage).result if p is GenPage else {}
