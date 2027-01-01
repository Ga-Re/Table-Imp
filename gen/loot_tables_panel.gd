class_name LootTablesPanel
extends HSplitContainer
## "Loot tables" tab of the Generators view: the GM's loot tables (LootTables) — list on the left; on the right name,
## rows (LootRowsEditor), a test roll, and who drops from this table (monsters; rules by creature type and challenge).
##   var campaign: Callable   -> String (where "Save as note" writes; the Generators view's "Notes go to")
##   var magic_source: Callable -> String
##   select_table(id), refresh(), current_id()

const CR_STEPS := [0.0, 0.125, 0.25, 0.5, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0, 18.0, 19.0, 20.0,
	21.0, 22.0, 23.0, 24.0, 25.0, 26.0, 27.0, 28.0, 29.0, 30.0]

var campaign: Callable
var magic_source: Callable

var _list: ItemList
var _tables: Array[Dictionary] = []
var _detail: VBoxContainer
var _cur: Dictionary = {}
var _want := ""
var _name: LineEdit
var _notes: LineEdit
var _rows: LootRowsEditor
var _card: GenCard
var _result: Dictionary = {}
var _used: VBoxContainer
var _save_timer: Timer


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	split_offset = UI.s(270)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.5
	_save_timer.timeout.connect(_save_now)
	add_child(_save_timer)
	var new_btn := UI.primary(I18n.t("New loot table"), "plus", _new)
	var rules_btn := UI.icon_button("list-plus", I18n.t("Rules: which creature types and challenges drop from which table"), open_rules)
	_list = ItemList.new()
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int) -> void: _select(i))
	_list.item_clicked.connect(func(i: int, _p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT:
			_list.select(i)
			_select(i)
			_context(i))
	var left := UI.panel(UI.vbox([UI.hbox([new_btn, UI.spacer(), rules_btn], 4), _list], 8), "Card")
	left.custom_minimum_size.x = UI.s(240)
	add_child(left)
	_detail = UI.vbox([], 10)
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_detail)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			refresh())
	refresh()


func _exit_tree() -> void:
	if _save_timer != null and not _save_timer.is_stopped():
		_save_now()


func current_id() -> String:
	return str(_cur.get("id", ""))


## Show this table (now, or as soon as the panel is shown).
func select_table(id: String) -> void:
	_want = id
	if is_inside_tree():
		refresh()


func refresh() -> void:
	if _list == null:
		return
	if _save_timer != null and not _save_timer.is_stopped():
		_save_now()
	var keep := _want if not _want.is_empty() else current_id()
	_want = ""
	_tables = LootTables.list()
	_list.clear()
	var sel := -1
	for i in _tables.size():
		var t := _tables[i]
		var n := LootTables.monsters_of(str(t["id"])).size()
		_list.add_item(str(t["name"]) + ("  ·  %d" % n if n > 0 else ""), UI.icon("package", 16, AppTheme.TEXT))
		_list.set_item_tooltip(i, I18n.t("%d rows · %d monsters") % [(t["rows"] as Array).size(), n])
		if str(t["id"]) == keep:
			sel = i
	if sel < 0 and not _tables.is_empty():
		sel = 0
	if sel >= 0:
		_list.select(sel)
		if str(_tables[sel]["id"]) != current_id() or _name == null:
			_select(sel)
	else:
		_cur = {}
		_show_empty()


func _show_empty() -> void:
	UI.clear(_detail)
	_name = null
	_detail.add_child(UI.empty_state("package", I18n.t("No loot tables yet"),
		I18n.t("A loot table says what a monster, a chest or a hoard drops: rows with a chance and an amount. Give tables to monsters and roll them in Play with “Loot”."),
		I18n.t("Make three examples"), func() -> void:
			var first := LootTables.create_examples()
			select_table(str(first["id"]))))


func _new() -> void:
	var t := LootTables.create(I18n.t("New loot table"), LootTables.default_rows())
	select_table(str(t["id"]))
	if _name != null:
		_name.grab_focus()
		_name.select_all()


func _context(i: int) -> void:
	var id := str(_tables[i]["id"])
	UI.context_menu(self, [
		[I18n.t("Duplicate"), "copy", func() -> void:
			var d := LootTables.duplicate_table(id)
			if not d.is_empty():
				select_table(str(d["id"]))],
		null,
		[I18n.t("Delete"), "trash-2", func() -> void:
			UI.confirm(self, I18n.t("Delete loot table"), I18n.t("Delete “%s”? Monsters that used it drop nothing afterwards.") % str(_tables[i]["name"]), func() -> void:
				_save_timer.stop()
				LootTables.delete(id)
				_cur = {}
				refresh(), I18n.t("Delete"))],
	])


func _select(i: int) -> void:
	if i < 0 or i >= _tables.size():
		return
	if _save_timer != null and not _save_timer.is_stopped():
		_save_now()
	_cur = LootTables.get_table(str(_tables[i]["id"]))
	_result = {}
	_build_detail()


func _build_detail() -> void:
	UI.clear(_detail)
	if _cur.is_empty():
		_show_empty()
		return
	_name = UI.line_edit(I18n.t("Name"), str(_cur["name"]), func(t: String) -> void:
		_cur["name"] = t
		_queue_save())
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notes = UI.line_edit(I18n.t("Note for you, e.g. where this table is meant for"), str(_cur.get("notes", "")), func(t: String) -> void:
		_cur["notes"] = t
		_queue_save())
	_notes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows = LootRowsEditor.new()
	_rows.set_rows(_cur["rows"])
	_rows.changed.connect(func() -> void:
		_cur["rows"] = _rows.rows()
		_queue_save())
	_used = UI.vbox([], 6)
	_fill_used()
	_card = GenCard.new()
	_card.reroll_field.connect(func(key: String) -> void:
		if not _result.is_empty():
			var r := GenEngine.reroll(_result, key)
			GenHistory.update(str(_result.get(GenHistory.ID, "")), r)
			_show(r))
	_card.lock_changed.connect(func(key: String, on: bool) -> void:
		if not _result.is_empty():
			GenEngine.set_locked(_result, key, on)
			_card.show_result(_result))
	_card.visible = false
	var roll := UI.primary(I18n.t("Test roll"), "dices", roll_now)
	roll.tooltip_text = I18n.t("Rolls this table once, to see what it gives")
	var copy := UI.button(I18n.t("Copy"), "copy", func() -> void: GenActions.copy(_result), "Flat", I18n.t("Copy as Markdown"))
	var note := UI.button(I18n.t("Save as note"), "notebook-pen", func() -> void:
		GenActions.save_note(_result, _campaign()), "Flat")
	var purse := UI.button(I18n.t("Coins to the party purse"), "plus", func() -> void: GenActions.to_purse(_result, _campaign()), "Flat")
	var left := UI.vbox([UI.form_row(I18n.t("Name"), _name, 70), UI.form_row(I18n.t("Note"), _notes, 70),
		UI.section(I18n.t("What drops"), _rows), UI.section(I18n.t("Who drops this"), _used)], 12)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var right := UI.vbox([UI.flow([roll, copy, note, purse], 6), _card,
		UI.muted(I18n.t("Every row is rolled on its own. Items that are entries of the Compendium or the wiki are links."), true)], 10)
	right.custom_minimum_size.x = UI.s(300)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ls := UI.scroll(UI.margin(left, 0, 0, 0))
	ls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ls.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ls.size_flags_stretch_ratio = 1.3
	var rs := UI.scroll(UI.margin(right, 0, 0, 0))
	rs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var both := UI.hbox([ls, rs], 16)
	both.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail.add_child(both)


func _campaign() -> String:
	return str(campaign.call()) if campaign.is_valid() else GenActions.default_campaign()


## Rolls the shown table and shows the result (also for tests).
func roll_now() -> Dictionary:
	if _cur.is_empty():
		return {}
	_cur["rows"] = _rows.rows()
	var r := LootTables.roll(_cur, {"magic_source": str(magic_source.call()) if magic_source.is_valid() else "auto", "table_id": str(_cur["id"])})
	GenHistory.add(r)
	_show(r)
	return _result


## A roll out of the history: its table is chosen, when it is still there. -> false = the table is gone
func open_result(r: Dictionary) -> bool:
	var id := str((r.get("opts", {}) as Dictionary).get("table_id", ""))
	if LootTables.get_table(id).is_empty():
		return false
	select_table(id)
	if current_id() != id:
		return false
	_show(r)
	return true


func _show(r: Dictionary) -> void:
	_result = r
	_card.visible = not r.is_empty()
	_card.show_result(r)


func _queue_save() -> void:
	_save_timer.start()


func _save_now() -> void:
	if _cur.is_empty() or str(_cur.get("name", "")).strip_edges().is_empty():
		return
	LootTables.save(_cur)
	for i in _tables.size():
		if str(_tables[i]["id"]) == str(_cur["id"]) and str(_tables[i]["name"]) != str(_cur["name"]):
			_tables[i]["name"] = _cur["name"]
			var n := LootTables.monsters_of(str(_cur["id"])).size()
			_list.set_item_text(i, str(_cur["name"]) + ("  ·  %d" % n if n > 0 else ""))

# ================================================================ who drops this

func _fill_used() -> void:
	UI.clear(_used)
	var id := current_id()
	var refs := LootTables.monsters_of(id)
	var chips := UI.flow([], 6)
	for ref: String in refs:
		var rec := EnemyDB.record(ref)
		var b := UI.button(str(rec.get("name", ref)), "x" if UI.has_icon("x") else "trash-2", func() -> void:
			LootTables.set_monster_table(ref, "")
			_fill_used()
			_relabel(), "", I18n.t("Take this table from the monster"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chips.add_child(b)
	chips.add_child(UI.button(I18n.t("Add monster …"), "plus", func() -> void:
		EnemyFinder.choose_dialog(self, I18n.t("Choose a monster"), func(ref: String) -> void:
			LootTables.set_monster_table(ref, id)
			_fill_used()
			_relabel()), "Flat", I18n.t("A monster of your bestiary or the Compendium drops from this table")))
	_used.add_child(chips)
	var rule_lines: Array = []
	for r: Dictionary in LootTables.rules():
		if str(r.get("table", "")) == id:
			rule_lines.append(LootTables.rule_text(r))
	var rules_text := I18n.t("Rules: %s") % ", ".join(PackedStringArray(rule_lines)) if not rule_lines.is_empty() else I18n.t("No rule uses this table.")
	_used.add_child(UI.hbox([UI.muted(rules_text, true), UI.button(I18n.t("Rules …"), "list-plus", open_rules, "Flat",
		I18n.t("Give tables to whole groups, e.g. every undead of challenge 0–4"))], 8))
	(_used.get_child(1).get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_used.add_child(UI.muted(I18n.t("Order: a token's own table, then the monster's, then the first rule that fits. Without a table a monster drops nothing."), true))


func _relabel() -> void:
	for i in _tables.size():
		var n := LootTables.monsters_of(str(_tables[i]["id"])).size()
		_list.set_item_text(i, str(_tables[i]["name"]) + ("  ·  %d" % n if n > 0 else ""))


## The rules dialog: creature type + challenge range → table, first match wins.
func open_rules() -> AcceptDialog:
	var rules := LootTables.rules()
	var box := UI.vbox([], 6)
	var tables: Array = [[I18n.t("Choose a table …"), ""]]
	for t: Dictionary in LootTables.list():
		tables.append([str(t["name"]), str(t["id"])])
	var types: Array = [[I18n.t("Every creature type"), ""]]
	for t2: Array in EnemyDB.TYPES:
		types.append([I18n.t(str(t2[1])), t2[0]])
	var cr_min: Array = []
	var cr_max: Array = [[I18n.t("and above"), -1.0]]
	for v: float in CR_STEPS:
		cr_min.append([LootTables._cr(v), v])
		cr_max.append([LootTables._cr(v), v])
	var rebuild := func(self_ref: Callable) -> void:
		UI.clear(box)
		if rules.is_empty():
			box.add_child(UI.muted(I18n.t("No rules yet. A rule gives a table to every monster of a creature type and challenge range that has no table of its own."), true))
		for i in rules.size():
			var r: Dictionary = rules[i]
			var ty := UI.option(types, str(r.get("type", "")), func(v: Variant) -> void: r["type"] = str(v))
			var mn := UI.option(cr_min, float(r.get("cr_min", 0.0)), func(v: Variant) -> void: r["cr_min"] = float(v))
			var mx := UI.option(cr_max, float(r.get("cr_max", -1.0)), func(v: Variant) -> void: r["cr_max"] = float(v))
			var tb := UI.option(tables, str(r.get("table", "")), func(v: Variant) -> void: r["table"] = str(v))
			tb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			for o: OptionButton in [ty, tb]:
				o.fit_to_longest_item = false
				o.clip_text = true
				o.custom_minimum_size.x = UI.s(150)
			var up := UI.icon_button("chevron-up" if UI.has_icon("chevron-up") else "arrow-up", I18n.t("Earlier rules win: move up"), func() -> void:
				if i > 0:
					rules.remove_at(i)
					rules.insert(i - 1, r)
					self_ref.call(self_ref), 16)
			up.disabled = i == 0
			var del := UI.icon_button("trash-2", I18n.t("Remove this rule"), func() -> void:
				rules.remove_at(i)
				self_ref.call(self_ref), 16)
			box.add_child(UI.panel(UI.flow([ty, UI.label(I18n.t("CR"), "Muted"), mn, UI.label("–", "Muted"), mx, UI.label("→", "Muted"), tb, up, del], 6), "Inset"))
		box.add_child(UI.button(I18n.t("Add rule"), "plus", func() -> void:
			rules.append({"id": Store.new_id(), "type": "", "cr_min": 0.0, "cr_max": -1.0, "table": ""})
			self_ref.call(self_ref)))
	rebuild.call(rebuild)
	var content := UI.vbox([UI.muted(I18n.t("The first rule that fits a monster wins. A table given to the monster itself or to a token always comes first."), true),
		UI.scroll(box)], 10)
	(content.get_child(1) as Control).custom_minimum_size.y = UI.s(300)
	(content.get_child(1) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	return UI.dialog(self, I18n.t("Loot rules"), content, func() -> void:
		LootTables.set_rules(rules.filter(func(r: Dictionary) -> bool: return not str(r.get("table", "")).is_empty()))
		if is_inside_tree() and not _cur.is_empty():
			_fill_used(), I18n.t("Save"), 760, 420)
