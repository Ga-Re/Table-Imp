class_name GenQuickPopup
extends VBoxContainer
## Small generator panel for use during play (play-integration agent): one click for a name, an NPC,
## loot, a rumour, a tavern or a roll on one of the GM's tables. Result below with Re-roll / Copy /
## Save as note / Add to scene.
##
##   var q := GenQuickPopup.new()          # embed anywhere (min. ~300 × 260 logical px)
##   q.setup({"campaign_id": cid, "tier": "t2"})
##   q.result_ready.connect(func(r: Dictionary) -> void: …)
##   GenQuickPopup.open(owner)             # or as a native dialog window (returns the AcceptDialog)
## opts: campaign_id (notes target; default GenActions.default_campaign()), tier ("t1".."t4", loot + hooks),
##       scene (Callable -> the scene "Add to scene" means, {} = ask; default: the running one),
##       culture (names), kind (generate this immediately: "name" | "npc" | "loot" | "rumour" | "tavern").

signal result_ready(result: Dictionary)

const BUTTONS := [["name", "Name", "tag"], ["npc", "NPC", "user"], ["loot", "Loot", "crown"], ["rumour", "Rumour", "message-square"], ["tavern", "Tavern", "flame"]]

var opts: Dictionary = {}
var result: Dictionary = {}
var _card: GenCard
var _culture: OptionButton
var _tier: OptionButton
var _table: OptionButton
var _save: Button
var _last_kind := ""


static func open(owner: Node, o: Dictionary = {}) -> AcceptDialog:
	var q := GenQuickPopup.new()
	q.custom_minimum_size = UI.sv(380, 340)
	q.setup(o)
	var d := UI.dialog(owner, I18n.t("Quick generators"), q, Callable(), I18n.t("Close"), 400, 380)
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
	var row := UI.flow([], 4)
	for b: Array in BUTTONS:
		var kind := str(b[0])
		var btn := UI.button(I18n.t(str(b[1])), str(b[2]), func() -> void: generate(kind), "", "")
		row.add_child(btn)
	var cultures: Array = [[I18n.t("Any##culture"), ""]]
	for c: Dictionary in GenEngine.cultures():
		cultures.append([str(c["label"]), str(c["key"])])
	_culture = UI.option(cultures, "")
	_culture.fit_to_longest_item = false
	_culture.clip_text = true
	_culture.tooltip_text = I18n.t("Names")
	var tiers: Array = []
	for t: Dictionary in GenEngine.treasure_tiers():
		tiers.append([str(t["label"]), str(t["key"])])
	_tier = UI.option(tiers, "t1")
	_tier.fit_to_longest_item = false
	_tier.tooltip_text = I18n.t("Challenge")
	_table = OptionButton.new()
	_table.fit_to_longest_item = false
	_table.clip_text = true
	_table.focus_mode = Control.FOCUS_NONE
	_table.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var roll_t := UI.button(I18n.t("Roll"), "dices", _roll_table)
	var opts_row := UI.hbox([_culture, _tier], 4)
	for c: Control in [_culture, _tier]:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card = GenCard.new()
	_card.compact = true
	var sc := UI.scroll(_card)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var reroll := UI.icon_button("refresh-cw", I18n.t("Re-roll"), func() -> void:
		if _last_kind == "name":
			generate("name")
		elif _last_kind == "table":
			_roll_table()
		elif not result.is_empty():
			_show(GenEngine.reroll(result)))
	var copy := UI.icon_button("copy", I18n.t("Copy as Markdown"), func() -> void: GenActions.copy(result))
	_save = UI.icon_button("notebook-pen", I18n.t("Save as note"), func() -> void:
		GenActions.save_note(result, str(opts.get("campaign_id", GenActions.default_campaign()))))
	var scene := UI.icon_button("drama", I18n.t("Add to scene"), func() -> void: GenActions.add_to_scene(self, result, opts.get("scene", Callable())))
	var actions := UI.hbox([reroll, copy, _save, scene], 4)
	add_child(row)
	add_child(opts_row)
	add_child(UI.hbox([_table, roll_t], 4))
	add_child(sc)
	add_child(actions)
	_fill_tables()
	_apply_opts()
	# The popup lives as long as Play's dock: tables created / deleted in Generators meanwhile must show up.
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_fill_tables())
	_card.show_result({})
	if not str(opts.get("kind", "")).is_empty():
		generate(str(opts["kind"]))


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


## Generate: "name" | "npc" | "loot" | "rumour" | "tavern" | "hook".
func generate(kind: String) -> void:
	_last_kind = kind
	var culture := str(UI.option_value(_culture)) if _culture != null and UI.option_value(_culture) != null else str(opts.get("culture", ""))
	var tier := str(UI.option_value(_tier)) if _tier != null and UI.option_value(_tier) != null else str(opts.get("tier", "t1"))
	var r: Dictionary = {}
	match kind:
		"name":
			var n := GenEngine.npc({"culture": culture})
			# a name result: name + who
			r = {"kind": "npc", "seed": n["seed"], "opts": n["opts"], "lang": n["lang"], "title": n["title"], "attribution": "",
				"fields": [GenEngine.get_field(n, "name"), GenEngine.get_field(n, "species")]}
		"npc":
			r = GenEngine.npc({"culture": culture})
		"loot":
			r = GenEngine.treasure({"mode": "individual", "tier": tier})
		"rumour":
			r = GenEngine.rumour()
		"hook":
			r = GenEngine.hook({"tier": tier, "culture": culture})
		"tavern":
			r = GenEngine.tavern({"culture": culture})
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
			_show(LootTables.roll(t))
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


func _show(r: Dictionary) -> void:
	if r.is_empty():
		return
	result = r
	_card.show_result(r)
	if _save != null:
		_save.tooltip_text = GenActions.save_label(r)
	result_ready.emit(r)
