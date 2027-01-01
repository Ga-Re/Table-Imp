class_name GenQuickPopup
extends VBoxContainer
## The generators for use at the table: one click for a name, an NPC, loot, a rumour, a tavern, an own generator (GenKit) or a
## roll on one of the GM's tables. Under the result the history that the Generators view shows too (GenHistory).
##
##   var q := GenQuickPopup.new()          # embed anywhere (min. ~300 × 260 logical px)
##   q.setup({"campaign_id": cid, "tier": "t2"})
##   q.result_ready.connect(func(r: Dictionary) -> void: …)
##   GenQuickPopup.open(owner)             # or as a native dialog window (returns the AcceptDialog)
## opts: campaign_id (notes target; default GenActions.default_campaign()), tier ("t1".."t4", loot + hooks),
##       scene (Callable -> the scene "Add to scene" means, {} = ask; default: the running one),
##       culture (names), kind (generate this immediately: "name" | "npc" | "loot" | "rumour" | "tavern" | "own:<id>").

signal result_ready(result: Dictionary)

const BUTTONS := [["name", "Name", "tag"], ["npc", "NPC", "user"], ["loot", "Loot", "crown"], ["rumour", "Rumour", "message-square"], ["tavern", "Tavern", "flame"]]
const SETTING := "gen_quick_more"            # the options are unfolded

var opts: Dictionary = {}
var result: Dictionary = {}
var _card: GenCard
var _scroll: ScrollContainer
var _result_box: Control
var _buttons: HFlowContainer
var _more: Control
var _culture: OptionButton
var _tier: OptionButton
var _env: OptionButton
var _env_row: Control
var _table: OptionButton
var _save: Button
var _history: GenHistoryPanel
var _last_kind := ""


static func open(owner: Node, o: Dictionary = {}) -> AcceptDialog:
	var q := GenQuickPopup.new()
	q.custom_minimum_size = UI.sv(380, 520)
	q.setup(o)
	var d := UI.dialog(owner, I18n.t("Quick generators"), q, Callable(), I18n.t("Close"), 400, 560)
	return d


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func setup(o: Dictionary) -> void:
	opts = o.duplicate()
	if is_inside_tree() or get_child_count() > 0:
		_fill_tables()
		_apply_opts()


func _ready() -> void:
	_buttons = UI.flow([], 4)
	_buttons.name = "QuickButtons"
	add_child(_buttons)
	var again := UI.button(I18n.t("New##roll"), "refresh-cw", roll_again, "", I18n.t("The same once more"))
	again.name = "Again"
	var more_btn := UI.tool_button("sliders-horizontal", I18n.t("Options"), null, func(on: bool) -> void:
		App.set_setting(SETTING, on)
		_more.visible = on)
	more_btn.name = "MoreOptions"
	var picker := GenSetPicker.new().setup()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([picker, again, more_btn], 4))
	_culture = _option(_cultures())
	_culture.tooltip_text = I18n.t("Names")
	var tiers: Array = []
	for t: Dictionary in GenEngine.treasure_tiers():
		tiers.append([str(t["label"]), str(t["key"])])
	_tier = _option(tiers)
	_tier.tooltip_text = I18n.t("Challenge")
	_env = _option(GenActions.env_items(), func(v: Variant) -> void: GenActions.set_env(str(v)))
	_env.tooltip_text = I18n.t("Some entries of your lists only come up in certain surroundings")
	_env_row = UI.form_row(I18n.t("Surroundings"), _env, 82)
	var adjust := UI.button(I18n.t("Adjust the lists …"), "list", func() -> void: App.navigate("generators", {"tab": "lists"}), "Flat")
	adjust.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_more = UI.vbox([UI.form_row(I18n.t("Names"), _culture, 82), UI.form_row(I18n.t("Challenge"), _tier, 82), _env_row, adjust], 6)
	_more.visible = bool(App.get_setting(SETTING, false))
	more_btn.set_pressed_no_signal(_more.visible)
	add_child(_more)
	_table = OptionButton.new()
	_table.fit_to_longest_item = false
	_table.clip_text = true
	_table.focus_mode = Control.FOCUS_NONE
	_table.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([_table, UI.button(I18n.t("Roll"), "dices", _roll_table)], 4))
	_card = GenCard.new()
	_card.compact = true
	_card.bare = true
	_scroll = UI.scroll(_card)
	_scroll.size_flags_vertical = Control.SIZE_FILL
	_save = UI.icon_button("notebook-pen", I18n.t("Save as note"), func() -> void:
		GenActions.save_note(result, str(opts.get("campaign_id", GenActions.default_campaign()))))
	var actions := UI.hbox([UI.icon_button("copy", I18n.t("Copy as Markdown"), func() -> void: GenActions.ask_copy(self, result)), _save,
		UI.icon_button("drama", I18n.t("Add to scene"), func() -> void: GenActions.add_to_scene(self, result, opts.get("scene", Callable())))], 4)
	_result_box = UI.panel(UI.vbox([_scroll, actions], 4), "Inset")
	_result_box.visible = false
	add_child(_result_box)
	_history = GenHistoryPanel.new().setup(true)
	_history.picked.connect(func(e: Dictionary) -> void:
		_last_kind = ""
		_display(GenHistory.result_of(e)))
	add_child(_history)
	_card.minimum_size_changed.connect(_fit)
	resized.connect(_fit)
	_fill_buttons()
	_fill_tables()
	_apply_opts()
	GenKit.hub().changed.connect(_fill_buttons)
	GenLists.hub().changed.connect(_sync_lists)
	_sync_lists()
	# The popup lives as long as Play's dock: tables created / deleted in Generators meanwhile must show up.
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_fill_tables()
			_sync_lists())
	if not str(opts.get("kind", "")).is_empty():
		generate(str(opts["kind"]))


func _option(items: Array, on := Callable()) -> OptionButton:
	var o := UI.option(items, items[0][1] if not items.is_empty() else null, on)
	o.fit_to_longest_item = false
	o.clip_text = true
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return o


## The result takes the room it needs, but leaves some for the history.
func _fit() -> void:
	_scroll.custom_minimum_size.y = minf(_card.get_combined_minimum_size().y, maxf(UI.s(110), size.y * 0.4))


func _fill_buttons() -> void:
	UI.clear(_buttons)
	for b: Array in BUTTONS:
		_buttons.add_child(UI.button(I18n.t(str(b[1])), str(b[2]), generate.bind(str(b[0]))))
	for d: Dictionary in GenKit.all():
		var btn := UI.button(GenEngine.loc(d["name"]), str(d["icon"]), generate.bind("own:" + str(d["id"])))
		btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_buttons.add_child(btn)


func _cultures() -> Array:
	return [[I18n.t("Any##culture"), ""]] + GenEngine.cultures().map(func(c: Dictionary) -> Array: return [str(c["label"]), str(c["key"])])


func _sync_lists() -> void:
	if is_inside_tree() and not is_visible_in_tree():
		return
	UI.option_set_items(_culture, _cultures())
	_env_row.visible = GenLists.asks_for("place")
	UI.option_select(_env, GenActions.env())


func _apply_opts() -> void:
	if _culture == null:
		return
	if opts.has("culture"):
		UI.option_select(_culture, str(opts["culture"]))
	if opts.has("tier"):
		UI.option_select(_tier, str(opts["tier"]))


## (Re)fill the table picker from disk; the selected table stays selected (by id) while it exists.
func _fill_tables() -> void:
	if _table == null:
		return
	var keep := ""
	if not _table.disabled and _table.selected >= 0:
		keep = str(_table.get_item_metadata(_table.selected))
	_table.clear()
	for l in LootTables.list():
		_table.add_item("%s (%s)" % [l["name"], I18n.t("Loot table")])
		_table.set_item_metadata(_table.item_count - 1, "l:" + str(l["id"]))
	for t in GenTables.list():
		_table.add_item(str(t["name"]))
		_table.set_item_metadata(_table.item_count - 1, "t:" + str(t["id"]))
	for e in GenTables.encounter_tables():
		_table.add_item("%s (%s)" % [e.get("name", ""), I18n.t("Encounter table")])
		_table.set_item_metadata(_table.item_count - 1, "e:" + str(e.get("id", "")))
	if _table.item_count == 0:
		_table.add_item(I18n.t("No roll tables yet"))
		_table.disabled = true
	else:
		_table.disabled = false
		var sel := 0
		for i in _table.item_count:
			if str(_table.get_item_metadata(i)) == keep:
				sel = i
				break
		_table.select(sel)


## The same once more: the button pressed last with the options as they are now, else what the history showed.
func roll_again() -> void:
	if _last_kind == "table":
		_roll_table()
	elif not _last_kind.is_empty() or result.is_empty():
		generate(_last_kind if not _last_kind.is_empty() else "npc")
	else:
		var r := GenEngine.again(result)
		if r.is_empty():
			App.toast(I18n.t("This table no longer exists."), "warning")
		_show(r)


## Generate: "name" | "npc" | "loot" | "rumour" | "tavern" | "hook" | "own:<id>".
func generate(kind: String) -> void:
	_last_kind = kind
	var culture := str(UI.option_value(_culture)) if _culture != null and UI.option_value(_culture) != null else str(opts.get("culture", ""))
	var tier := str(UI.option_value(_tier)) if _tier != null and UI.option_value(_tier) != null else str(opts.get("tier", "t1"))
	var r: Dictionary = {}
	var where := GenActions.env_opts()
	if kind.begins_with("own:"):
		r = GenEngine.generate("own", {"generator": kind.substr(4)}.merged(where))
	match kind:
		"name":
			var n := GenEngine.npc({"culture": culture}.merged(where))
			# a name result: name + who
			r = {"kind": "npc", "seed": n["seed"], "opts": n["opts"], "lang": n["lang"], "title": n["title"], "attribution": "",
				"fields": [GenEngine.get_field(n, "name"), GenEngine.get_field(n, "species")]}
		"npc":
			r = GenEngine.npc({"culture": culture}.merged(where))
		"loot":
			r = GenEngine.treasure({"mode": "individual", "tier": tier})
		"rumour":
			r = GenEngine.rumour(where)
		"hook":
			r = GenEngine.hook({"tier": tier, "culture": culture}.merged(where))
		"tavern":
			r = GenEngine.tavern({"culture": culture}.merged(where))
	_show(r)


## Roll the table selected in the picker (also what "Re-roll" does after a table roll).
func _roll_table() -> void:
	if _table.disabled or _table.selected < 0:
		return
	_last_kind = "table"
	var m := str(_table.get_item_metadata(_table.selected))
	var t: Dictionary
	if m.begins_with("l:"):
		t = LootTables.get_table(m.substr(2))
		if t.is_empty():
			App.toast(I18n.t("This table no longer exists."), "warning")
			_fill_tables()
		else:
			_show(LootTables.roll(t, {"table_id": str(t["id"])}))
		return
	if m.begins_with("e:"):
		t = GenTables.get_encounter_table(m.substr(2))
	else:
		t = GenTables.get_table(m.substr(2))
	if t.is_empty():
		# deleted in Generators since the list was filled
		App.toast(I18n.t("This table no longer exists."), "warning")
		_fill_tables()
		return
	var r: Dictionary
	if m.begins_with("e:"):
		r = GenTables.roll_encounter_result(t)
	else:
		r = GenTables.roll_result(t)
	_show(r)


## A fresh roll: into the history and on the card.
func _show(r: Dictionary) -> void:
	if r.is_empty():
		return
	GenHistory.add(r)
	_display(r)
	result_ready.emit(r)


func _display(r: Dictionary) -> void:
	result = r
	_result_box.visible = true
	_card.show_result(r)
	_save.tooltip_text = GenActions.save_label(r)
	_history.current = str(r.get(GenHistory.ID, ""))
	_fit()
