class_name EncounterTablesPanel
extends HBoxContainer
## Editor for random encounter tables (per region dice tables with weighted rows) + rolling.
## Rolled enemy rows can be added to a scene or opened in the generator (signal open_in_generator).

signal open_in_generator(groups: Array)

var party_levels: Callable = Callable()   # -> Array of character levels (for the rating of a roll)
var campaign_id: Callable = Callable()    # -> String (preselects the scene picker)

var _list: ItemList
var _editor: VBoxContainer
var _empty: Control
var _table: Dictionary = {}
var _rows_box: VBoxContainer
var _row_panels: Array = []
var _die_label: Label
var _roll_box: VBoxContainer
var _last_roll: Dictionary = {}
var _save_timer: Timer
var _dup_btn: Button
var _del_btn: Button


func _init() -> void:
	add_theme_constant_override("separation", UI.s(16))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.6
	_save_timer.timeout.connect(_save_now)
	add_child(_save_timer)
	# ---- left: tables
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.item_selected.connect(func(i: int) -> void: _open(str(_list.get_item_metadata(i))))
	var new_btn := UI.button(I18n.t("New table"), "plus", _new_table)
	_dup_btn = UI.icon_button("copy", I18n.t("Duplicate table"), func() -> void:
		if not _table.is_empty():
			_save_now()
			var t := EncounterTables.duplicate_table(str(_table["id"]))
			reload(str(t.get("id", ""))))
	_del_btn = UI.icon_button("trash-2", I18n.t("Delete table"), _delete_table)
	var pack_btn := UI.icon_button("package", I18n.t("Export as package …"), func() -> void:   # wiki stage 6
		if not _table.is_empty():
			_save_now()
			PkgBuildDialog.open(self, [["encounter_tables", str(_table["id"])]]))
	# gengap (wave 8): link to the generators' roll tables (request from wave7-gen)
	var gen_link := UI.button(I18n.t("Other roll tables …"), "table", func() -> void: App.navigate("generators", {"tab": "tables"}), "Flat",
		I18n.t("Weather, rumours, loot and more: the roll tables in Generators (they can roll these encounter tables too)"))
	var left := UI.vbox([UI.hbox([UI.h3(I18n.t("Tables")), UI.spacer(), pack_btn, _dup_btn, _del_btn], 4), _list, new_btn, gen_link], 8)
	left.custom_minimum_size.x = UI.s(220)
	add_child(left)
	# ---- right: editor
	_editor = UI.vbox([], 12)
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty = UI.empty_state("table", I18n.t("No encounter tables yet"),
		I18n.t("A table lists what can happen in a region, e.g. “Forest by night” on a d20: rows with enemies and dice quantities like 1d4+1 goblins, or an event without combat."),
		I18n.t("Create example table"), func() -> void:
			var t := EncounterTables.create_example(EnemyDB.records())
			reload(str(t["id"])))
	var right := UI.vbox([_empty, UI.scroll(_editor)], 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	reload()


func reload(select_id: String = "") -> void:
	if select_id.is_empty() and not _table.is_empty():
		select_id = str(_table["id"])
	_list.clear()
	var sel := -1
	for t in EncounterTables.list():
		var label := str(t["name"])
		if not str(t["region"]).is_empty():
			label = "%s · %s" % [t["region"], t["name"]]
		var idx := _list.add_item(label, UI.icon("table", 15, AppTheme.MUTED))
		_list.set_item_metadata(idx, str(t["id"]))
		_list.set_item_tooltip(idx, I18n.t("d%d · %d rows") % [EncounterGen.table_die(t), (t["rows"] as Array).size()])
		if str(t["id"]) == select_id:
			sel = idx
	if sel < 0 and _list.item_count > 0:
		sel = 0
	if sel >= 0:
		_list.select(sel)
		_open(str(_list.get_item_metadata(sel)))
	else:
		_table = {}
		_show_editor()


func _new_table() -> void:
	_save_now()
	var t := EncounterTables.create(I18n.t("New table"))
	var row := Model.encounter_table_row("enemies")
	t["rows"] = [row]
	EncounterTables.save(t)
	reload(str(t["id"]))


func _delete_table() -> void:
	if _table.is_empty():
		return
	var id := str(_table["id"])
	UI.confirm(self, I18n.t("Delete table"), I18n.t("Delete the table “%s”? It is moved to the trash.") % str(_table["name"]), func() -> void:
		_save_timer.stop()
		EncounterTables.delete(id)
		_table = {}
		reload(), I18n.t("Delete"))


func _open(id: String) -> void:
	if not _table.is_empty() and str(_table["id"]) == id:
		return
	_save_now()
	_table = EncounterTables.get_table(id)
	_last_roll = {}
	_show_editor()


func _changed(rebuild_rows: bool = false) -> void:
	_save_timer.start()
	_update_ranges()
	if rebuild_rows:
		_build_rows()


func _save_now() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if _table.is_empty():
		return
	EncounterTables.save(_table)
	for i in _list.item_count:
		if str(_list.get_item_metadata(i)) == str(_table["id"]):
			var label := str(_table["name"])
			if not str(_table["region"]).is_empty():
				label = "%s · %s" % [_table["region"], _table["name"]]
			_list.set_item_text(i, label)


func _exit_tree() -> void:
	_save_now()


func _show_editor() -> void:
	UI.clear(_editor)
	_empty.visible = _table.is_empty()
	_editor.get_parent().visible = not _table.is_empty()
	_dup_btn.disabled = _table.is_empty()
	_del_btn.disabled = _table.is_empty()
	if _table.is_empty():
		return
	var name := UI.line_edit(I18n.t("Name"), str(_table["name"]), func(t: String) -> void:
		_table["name"] = t.strip_edges() if not t.strip_edges().is_empty() else I18n.t("New table")
		_changed())
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var region := UI.line_edit(I18n.t("e.g. Forest, Underdark, City"), str(_table["region"]), func(t: String) -> void:
		_table["region"] = t.strip_edges()
		_changed())
	region.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var desc := UI.text_edit(str(_table["description"]), I18n.t("When to roll, notes (Markdown)"), 40, func(t: String) -> void:
		_table["description"] = t
		_changed())
	desc.scroll_fit_content_height = true
	_editor.add_child(UI.form_row(I18n.t("Name"), name, 90))
	_editor.add_child(UI.form_row(I18n.t("Region"), region, 90))
	_editor.add_child(UI.form_row(I18n.t("Notes"), desc, 90))
	# roll
	_die_label = UI.label("", "H2")
	var roll_btn := UI.primary(I18n.t("Roll"), "dices", _roll)
	_roll_box = UI.vbox([], 8)
	_editor.add_child(UI.panel(UI.vbox([UI.flow([roll_btn, _die_label], 12), _roll_box], 8), "Card"))
	# rows
	_rows_box = UI.vbox([], 8)
	var add_row := UI.button(I18n.t("Add row"), "plus", func() -> void:
		(_table["rows"] as Array).append(Model.encounter_table_row("enemies"))
		_changed(true), "Flat")
	add_row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_editor.add_child(UI.section(I18n.t("Rows"), UI.vbox([UI.muted(I18n.t("The weight is the number of die faces a row covers. The die is the sum of all weights (d20 for 20)."), true), _rows_box, add_row], 8)))
	_build_rows()
	_show_roll()


func _build_rows() -> void:
	UI.clear(_rows_box)
	_row_panels.clear()
	var rows: Array = _table["rows"]
	for i in rows.size():
		var p := _row_ui(i, rows[i])
		_row_panels.append(p)
		_rows_box.add_child(p)
	_update_ranges()


func _update_ranges() -> void:
	if _table.is_empty() or _die_label == null:
		return
	var die := EncounterGen.table_die(_table)
	_die_label.text = I18n.t("d%d") % die if die > 0 else I18n.t("Empty table")
	var ranges := EncounterGen.table_ranges(_table)
	for i in mini(ranges.size(), _row_panels.size()):
		var p: Control = _row_panels[i]
		if is_instance_valid(p) and p.has_meta("range"):
			(p.get_meta("range") as Label).text = EncounterGen.range_text(ranges[i])
			var hit: bool = not _last_roll.is_empty() and int(_last_roll.get("row_index", -1)) == i
			p.self_modulate = Color(1.25, 1.15, 0.9) if hit else Color.WHITE


func _row_ui(i: int, row: Dictionary) -> Control:
	var rows: Array = _table["rows"]
	var range_l := UI.label("", "H3")
	range_l.custom_minimum_size.x = UI.s(56)
	var weight := UI.spin(1, 100, 1, maxi(1, Store.i(row["weight"], 1)), func(v: float) -> void:
		row["weight"] = int(v)
		_changed())
	weight.prefix = "×"
	weight.custom_minimum_size.x = UI.s(72)
	weight.tooltip_text = I18n.t("Weight: faces of the die")
	var kind := UI.option([[I18n.t("Enemies"), "enemies"], [I18n.t("Event"), "text"], [I18n.t("Nothing happens"), "nothing"]], str(row["kind"]), func(v: Variant) -> void:
		row["kind"] = str(v)
		_changed(true))
	kind.fit_to_longest_item = false
	var up := UI.icon_button("chevron-up", I18n.t("Move up"), func() -> void:
		if i > 0:
			rows.remove_at(i)
			rows.insert(i - 1, row)
			_changed(true), 15)
	var down := UI.icon_button("chevron-down", I18n.t("Move down"), func() -> void:
		if i < rows.size() - 1:
			rows.remove_at(i)
			rows.insert(i + 1, row)
			_changed(true), 15)
	var del := UI.icon_button("trash-2", I18n.t("Remove row"), func() -> void:
		rows.remove_at(i)
		_changed(true), 15)
	var box := UI.vbox([UI.hbox([range_l, weight, kind, UI.spacer(), up, down, del], 4)], 6)
	if str(row["kind"]) == "enemies":
		var en_box := UI.vbox([], 4)
		var enemies: Array = row["enemies"]
		for j in enemies.size():
			en_box.add_child(_enemy_line(row, j))
		var add := UI.button(I18n.t("Add enemy"), "plus", func() -> void:
			EncounterTablesPanel.pick_enemy(self, func(rec: Dictionary) -> void:
				enemies.append({"ref": rec["ref"], "name": rec["name"], "qty": "1"})
				_changed(true)), "Flat")
		add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		box.add_child(en_box)
		box.add_child(add)
	if str(row["kind"]) != "nothing" or not str(row["text"]).is_empty():
		var text := UI.text_edit(str(row["text"]), I18n.t("Event or description (Markdown)") if str(row["kind"]) != "enemies" else I18n.t("Optional: situation, tactics (Markdown)"), 36, func(t: String) -> void:
			row["text"] = t
			_changed())
		text.scroll_fit_content_height = true
		box.add_child(text)
	var p := UI.panel(box, "Card")
	p.set_meta("range", range_l)
	return p


func _enemy_line(row: Dictionary, j: int) -> Control:
	var enemies: Array = row["enemies"]
	var en: Dictionary = enemies[j]
	var qty := UI.line_edit("1d4+1", str(en.get("qty", "1")))
	qty.custom_minimum_size.x = UI.s(76)
	qty.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	qty.tooltip_text = I18n.t("Quantity: a number or dice, e.g. 2, 1d4+1, 2d6")
	qty.text_changed.connect(func(t: String) -> void:
		en["qty"] = t.strip_edges()
		qty.modulate = Color.WHITE if EncounterGen.valid_dice(t) else Color(1, 0.6, 0.6)
		_changed())
	qty.modulate = Color.WHITE if EncounterGen.valid_dice(str(en.get("qty", "1"))) else Color(1, 0.6, 0.6)
	var rec := EnemyDB.record(str(en.get("ref", ""))) if not str(en.get("ref", "")).is_empty() else {}
	var name := UI.label(str(rec.get("name", en.get("name", "?"))))
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var info := UI.muted(I18n.t("CR %s") % str(rec["cr"]) if not rec.is_empty() and not str(rec["cr"]).is_empty() else (I18n.t("missing") if rec.is_empty() and not str(en.get("ref", "")).is_empty() else ""))
	var change := UI.icon_button("pencil", I18n.t("Choose another enemy"), func() -> void:
		EncounterTablesPanel.pick_enemy(self, func(r: Dictionary) -> void:
			en["ref"] = r["ref"]
			en["name"] = r["name"]
			_changed(true)), 15)
	var del := UI.icon_button("x", I18n.t("Remove"), func() -> void:
		enemies.remove_at(j)
		_changed(true), 15)
	return UI.hbox([qty, UI.muted("×"), name, info, change, del], 6)

# ================================================================ roll

func _roll() -> void:
	if _table.is_empty() or EncounterGen.table_die(_table) <= 0:
		App.toast(I18n.t("Add rows to the table first."), "warning")
		return
	var levels: Array = party_levels.call() if party_levels.is_valid() else []
	_last_roll = EncounterGen.roll_table(_table, {"levels": levels})
	GenHistory.add(GenTables.encounter_table_result(_table, _last_roll))
	_update_ranges()
	_show_roll()


func _show_roll() -> void:
	UI.clear(_roll_box)
	if _last_roll.is_empty():
		_roll_box.add_child(UI.muted(I18n.t("Roll the table to see what the party meets."), true))
		return
	var head := UI.h3(I18n.t("Rolled %d") % int(_last_roll["roll"]))
	_roll_box.add_child(head)
	var text := str(_last_roll["text"]).strip_edges()
	if not text.is_empty():
		var rt := EnemyRender.rich_label()
		rt.text = Markdown.to_bbcode(text)
		_roll_box.add_child(rt)
	var groups: Array = _last_roll["groups"]
	if str(_last_roll["kind"]) == "nothing" and text.is_empty():
		_roll_box.add_child(UI.muted(I18n.t("Nothing happens."), true))
	for g: Dictionary in groups:
		var l := UI.label("%d × %s" % [int(g["count"]), g["name"]])
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var meta := UI.muted("(%s)  %s" % [str(g["qty"]), (I18n.t("CR %s") % str(g["cr"])) if not str(g["cr"]).is_empty() else ""])
		_roll_box.add_child(UI.hbox([l, meta], 8))
	if not groups.is_empty():
		var rating := str(_last_roll["rating"])
		var sum := UI.label(I18n.t("%d XP") % int(_last_roll["xp"]) + ("  ·  " + EncounterGen.difficulty_label(rating) if not rating.is_empty() else ""), "H3")
		sum.add_theme_color_override("font_color", EncounterGen.rating_color(rating))
		var to_gen := UI.button(I18n.t("Open in generator"), "dices", func() -> void: open_in_generator.emit(groups.duplicate(true)), "", I18n.t("Adjust counts, lock and reroll entries"))
		var to_scene := UI.button(I18n.t("Add to scene …"), "plus", func() -> void:
			var entries := EncounterGen.to_entries(groups)
			EncounterPanel.pick_scene(self, {"campaign_id": campaign_id.call() if campaign_id.is_valid() else ""}, func(scene: Dictionary) -> void:
				var enc: Array = scene.get("encounter", []) if scene.get("encounter") is Array else []
				enc.append_array(entries)
				scene["encounter"] = enc
				Campaigns.save_scene(scene)
				App.toast(I18n.t("Added %d creatures to “%s”") % [EncounterGen.total_count(groups), str(scene.get("title", ""))], "success")))
		_roll_box.add_child(sum)
		# gengap (wave 8): "Roll loot" for the rolled creatures
		var loot := UI.button(I18n.t("Roll loot"), "crown", func() -> void:
			GenLoot.open(self, groups, {"campaign_id": campaign_id.call() if campaign_id.is_valid() else ""}), "Flat",
			I18n.t("Treasure for these creatures: individual treasure per creature by challenge rating, or a hoard"))
		_roll_box.add_child(UI.flow([to_gen, to_scene, loot], 8))

# ================================================================ enemy picker

## Small search dialog over all enemies. cb.call(record).
static func pick_enemy(owner: Node, cb: Callable) -> void:
	var all := EnemyDB.records()
	EnemyDB.sort(all, "name")
	var search := UI.search_box(I18n.t("Search enemies …"))
	var list := ItemList.new()
	list.custom_minimum_size = UI.sv(460, 340)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var fill := func() -> void:
		list.clear()
		for r in EnemyDB.filter(all, {"text": search.text}):
			var idx := list.add_item("%s   —   %s" % [r["name"], r["summary"]], UI.icon("skull" if r["src"] == "mine" else "book-open", 15, AppTheme.MUTED))
			list.set_item_metadata(idx, r)
			if list.item_count >= 500:
				break
	var empty_hint := UI.muted(I18n.t("No enemies yet: create own enemies in the compendium (Monsters) or set up a compendium source."), true)
	empty_hint.visible = all.is_empty()
	var content := UI.vbox([search, list, empty_hint], 8)
	var dlg := UI.dialog(owner, I18n.t("Choose enemy"), content, func() -> void:
		var sel := list.get_selected_items()
		if not sel.is_empty():
			cb.call(list.get_item_metadata(sel[0])), I18n.t("Select"), 520, 460)
	search.text_changed.connect(func(_t: String) -> void: fill.call())
	list.item_activated.connect(func(i: int) -> void:
		cb.call(list.get_item_metadata(i))
		dlg.hide()
		dlg.queue_free())
	fill.call()
	search.grab_focus.call_deferred()
