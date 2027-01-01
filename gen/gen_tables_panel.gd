class_name GenTablesPanel
extends HSplitContainer
## "Roll tables" tab of the Generators view: the GM's own roll tables (create, edit as text, import
## Markdown / CSV, paste, roll 1–10× with nested references) plus the random encounter tables of the
## "Encounters" tab (rolled here, edited there — enemiestab, wave 9). Storage + syntax: GenTables.

const SYNTAX_EN := "One row per line: `1-3 | Clear skies`, `4 | Rain` (faces in order) or just a line of text (one face).\n\nInside a row:\n- `[[2d6]]` rolls dice\n- `[[table:Weather]]` rolls on another table\n- `[[gen:name]]`, `[[gen:name:elvish]]`, `[[gen:npc]]`, `[[gen:tavern]]`, `[[gen:place]]`, `[[gen:rumour]]`, `[[gen:hook]]`, `[[gen:loot]]`\n- `[[encounter:Forest by night]]` rolls an encounter table of the Encounters tab"

var _list: ItemList
var _entries: Array[Dictionary] = []      # {kind: "custom"|"encounter", id, name}
var _detail: VBoxContainer
var _empty: Control
var _cur: Dictionary = {}                 # current table (custom) or encounter table
var _cur_kind := ""
var _name: LineEdit
var _cat: LineEdit
var _text: TextEdit
var _status: Label
var _card: GenCard
var _bar: HFlowContainer
var _count: OptionButton
var _save_timer: Timer
var _result: Dictionary = {}
var _save_btn: Button
var _loading := false
var _shown_id := ""
var _campaign := ""
var _campaign_set := false


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	split_offset = UI.s(270)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.6
	_save_timer.timeout.connect(_save_now)
	add_child(_save_timer)
	_build_left()
	_detail = UI.vbox([], 10)
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_detail)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			refresh())
	refresh()


## Campaign that "Save as note" writes to ("" = general notes). The Generators view passes its
## "Notes go to" choice here; without a call the panel uses GenActions.default_campaign().
func set_campaign(id: String) -> void:
	_campaign = id
	_campaign_set = true


func campaign() -> String:
	return _campaign if _campaign_set else GenActions.default_campaign()


func _exit_tree() -> void:
	if _save_timer != null and not _save_timer.is_stopped():
		_save_now()


func _build_left() -> void:
	var new_btn := UI.primary(I18n.t("New table"), "plus", _new_table)
	var import_btn := UI.icon_button("upload", I18n.t("Import Markdown or CSV file …"), _import)
	var paste_btn := UI.icon_button("clipboard", I18n.t("New table from the clipboard (Markdown table, CSV or list)"), _paste)
	_list = ItemList.new()
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int) -> void: _select(i))
	_list.item_clicked.connect(func(i: int, _p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT:
			_list.select(i)
			_select(i)
			_context(i))
	var left := UI.vbox([UI.hbox([new_btn, UI.spacer(), import_btn, paste_btn], 4), _list], 8)
	var panel := UI.panel(left, "Card")
	panel.custom_minimum_size.x = UI.s(240)
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(panel)


## Reload the list (keeps the selection).
func refresh() -> void:
	if _list == null:
		return
	var sel_id := str(_cur.get("id", ""))
	_entries.clear()
	_list.clear()
	for t in GenTables.list():
		_entries.append({"kind": "custom", "id": str(t["id"]), "name": str(t["name"])})
		var label := str(t["name"])
		if not str(t.get("category", "")).is_empty():
			label = "%s · %s" % [t["category"], t["name"]]
		_list.add_item(label, UI.icon("table", 16, AppTheme.MUTED))
		_list.set_item_tooltip(_list.item_count - 1, "%s · %s" % [GenTables.die_label(t), I18n.t("%d rows") % (t["rows"] as Array).size()])
	for e in GenTables.encounter_tables():
		_entries.append({"kind": "encounter", "id": str(e.get("id", "")), "name": str(e.get("name", ""))})
		_list.add_item(str(e.get("name", "")), UI.icon("skull", 16, AppTheme.MUTED))
		_list.set_item_tooltip(_list.item_count - 1, I18n.t("Random encounter table (Encounters tab)"))
	var idx := -1
	for i in _entries.size():
		if str(_entries[i]["id"]) == sel_id:
			idx = i
	if idx < 0 and not _entries.is_empty() and sel_id.is_empty():
		idx = 0
	if idx >= 0:
		_list.select(idx)
		if str(_entries[idx]["id"]) != _shown_id:
			_select(idx)
	elif _entries.is_empty():
		_show_empty()
	else:
		_select(0)
		_list.select(0)


func _show_empty() -> void:
	_shown_id = ""
	_cur = {}
	_cur_kind = ""
	UI.clear(_detail)
	var e := UI.empty_state("table", I18n.t("No roll tables yet"),
		I18n.t("Make your own tables for weather, loot, travel events … or paste one from your notes. Rows can roll dice and other tables."),
		I18n.t("New table"), _new_table)
	var ex := UI.button(I18n.t("Add two example tables"), "sparkles", func() -> void:
		GenTables.create_example()
		refresh(), "Flat")
	ex.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	(e.get_child(0) as VBoxContainer).add_child(ex)
	_detail.add_child(e)


func _select(i: int) -> void:
	if i < 0 or i >= _entries.size():
		return
	if not _save_timer.is_stopped():
		_save_now()
	var e: Dictionary = _entries[i]
	_cur_kind = str(e["kind"])
	_cur = GenTables.get_table(str(e["id"])) if _cur_kind == "custom" else GenTables.get_encounter_table(str(e["id"]))
	_shown_id = str(e["id"])
	_result = {}
	_build_detail()


func _build_detail() -> void:
	UI.clear(_detail)
	if _cur.is_empty():
		return
	_card = GenCard.new()
	_count = UI.option([["1×", 1], ["3×", 3], ["5×", 5], ["10×", 10]], 1)
	_count.tooltip_text = I18n.t("How many times to roll")
	var roll_btn := UI.primary(I18n.t("Roll"), "dices", _roll)
	var copy := UI.button(I18n.t("Copy"), "copy", func() -> void: GenActions.copy(_result), "Flat", I18n.t("Copy as Markdown"))
	_save_btn = UI.button(I18n.t("Save as note"), "notebook-pen", func() -> void: GenActions.save_note(_result, campaign()), "Flat")
	var scene := UI.button(I18n.t("Add to scene"), "drama", func() -> void: GenActions.add_to_scene(self, _result), "Flat")
	_bar = UI.flow([roll_btn, _count, copy, _save_btn, scene], 6)
	if _cur_kind == "encounter":
		_count.visible = false
		var tid := str(_cur.get("id", ""))
		var open := UI.button(I18n.t("Edit in Encounters"), "swords", func() -> void: App.navigate("generators", {"section": "tables", "table_id": tid}), "Flat")
		var head := UI.hbox([UI.h2(str(_cur.get("name", ""))), UI.spacer(), open])
		(head.get_child(0) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_detail.add_child(head)
		_detail.add_child(UI.muted(I18n.t("A random encounter table of the Encounters tab. Roll it here or use it inside your tables with [[encounter:%s]].") % str(_cur.get("name", "")), true))
		_detail.add_child(_bar)
		_detail.add_child(_result_scroll())
		return
	_loading = true
	_name = UI.line_edit(I18n.t("Name"), str(_cur.get("name", "")), func(_t: String) -> void: _queue_save())
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_cat = UI.line_edit(I18n.t("Category"), str(_cur.get("category", "")), func(_t: String) -> void: _queue_save())
	_cat.custom_minimum_size.x = UI.s(130)
	_cat.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var more := UI.icon_button("ellipsis-vertical", I18n.t("More"), func() -> void: _context(_list.get_selected_items()[0] if not _list.get_selected_items().is_empty() else -1))
	_detail.add_child(UI.hbox([_name, _cat, more], 6))
	(_detail.get_child(0).get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text = TextEdit.new()
	_text.text = GenTables.to_text(_cur)
	_text.placeholder_text = "1-3 | …\n4-5 | …\n6 | …"
	_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_text.custom_minimum_size.y = UI.s(150)
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text.scroll_fit_content_height = false
	_text.add_theme_font_override("font", _mono())
	_text.text_changed.connect(_queue_save)
	_status = UI.label("", "Small")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = UI.s(100)
	var help := RichTextLabel.new()
	help.bbcode_enabled = true
	help.fit_content = true
	help.scroll_active = false
	help.selection_enabled = true
	help.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	help.text = Markdown.to_bbcode(I18n.t(SYNTAX_EN))
	help.custom_minimum_size.x = UI.s(100)
	var fold := UI.fold(I18n.t("How rows work"), UI.margin(help, 0, 4, 2), false)
	_detail.add_child(_text)
	_detail.add_child(_status)
	_detail.add_child(fold)
	_detail.add_child(_bar)
	_detail.add_child(_result_scroll())
	_update_status()
	_loading = false


func _result_scroll() -> Control:
	var sc := UI.scroll(_card)
	sc.custom_minimum_size.y = UI.s(130)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_card.visible = false
	return sc


static func _mono() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["SF Mono", "Menlo", "JetBrains Mono", "Consolas", "monospace"])
	return f


func _queue_save() -> void:
	if _loading or _cur_kind != "custom":
		return
	_save_timer.start()


func _save_now() -> void:
	_save_timer.stop()
	if _cur_kind != "custom" or _cur.is_empty() or _text == null or not is_instance_valid(_text):
		return
	var p := GenTables.parse(_text.text)
	_cur["name"] = _name.text.strip_edges() if not _name.text.strip_edges().is_empty() else I18n.t("Untitled table")
	_cur["category"] = _cat.text.strip_edges()
	_cur["rows"] = p["rows"]
	GenTables.save(_cur)
	_update_status(p)
	for i in _entries.size():
		if str(_entries[i]["id"]) == str(_cur["id"]):
			var label := str(_cur["name"]) if str(_cur["category"]).is_empty() else "%s · %s" % [_cur["category"], _cur["name"]]
			_list.set_item_text(i, label)
			_list.set_item_tooltip(i, "%s · %s" % [GenTables.die_label(_cur), I18n.t("%d rows") % (_cur["rows"] as Array).size()])


func _update_status(p: Dictionary = {}) -> void:
	if _status == null or not is_instance_valid(_status):
		return
	if p.is_empty():
		p = GenTables.parse(_text.text)
	var rows: Array = p.get("rows", [])
	if rows.is_empty():
		_status.text = I18n.t("No rows yet: write one row per line.")
		_status.modulate = Color(AppTheme.WARNING, 1.0)
		return
	var parts: Array[String] = ["%s · %s" % [GenTables.die_label({"rows": rows}), I18n.t("%d rows") % rows.size()]]
	for w: Variant in p.get("warnings", []):
		parts.append(str(w))
	_status.text = "  ·  ".join(parts)
	_status.modulate = Color(AppTheme.WARNING, 1.0) if not (p.get("warnings", []) as Array).is_empty() else Color.WHITE


func _roll() -> void:
	if not _save_timer.is_stopped():
		_save_now()
	var r: Dictionary
	if _cur_kind == "encounter":
		r = GenTables.roll_encounter_result(_cur)
	else:
		r = GenTables.roll_result(_cur, {"count": int(UI.option_value(_count))})
	if r.is_empty():
		App.toast(I18n.t("This table has no rows to roll."), "warning")
		return
	GenHistory.add(r)
	show_result(r)


func show_result(r: Dictionary) -> void:
	_result = r
	if _card != null and is_instance_valid(_card):
		_card.show_result(r)
		_card.visible = true


## A roll out of the history: its table is chosen, when it is still there. -> false = the table is gone
func open_result(r: Dictionary) -> bool:
	var o: Dictionary = r.get("opts", {})
	var id := str(o.get("encounter_id", o.get("table_id", "")))
	refresh()
	for i in _entries.size():
		if str(_entries[i]["id"]) == id:
			_list.select(i)
			if _shown_id != id:
				_select(i)
			show_result(r)
			return true
	return false


func _new_table() -> void:
	var t := GenTables.create(I18n.t("New table"))
	_cur = t
	refresh()
	if _name != null and is_instance_valid(_name):
		_name.grab_focus.call_deferred()
		_name.select_all.call_deferred()


func _import() -> void:
	UI.pick_file(self, func(path: String) -> void:
		var res := GenTables.import_file(path)
		if not res.get("ok", false):
			App.toast(str(res.get("error", I18n.t("Import failed."))), "error")
			return
		_cur = res["table"]
		refresh()
		var made: Array = res.get("tables", [_cur])
		if made.size() > 1:
			App.toast(I18n.t("Imported %d tables from this file.") % made.size(), "success")
		else:
			App.toast(I18n.t("Imported “%s”.") % str(_cur.get("name", "")), "success"),
		"open", ["*.md,*.markdown,*.csv,*.tsv,*.txt;" + I18n.t("Tables")], I18n.t("Import roll table"))


func _paste() -> void:
	var txt := DisplayServer.clipboard_get()
	# gengap (wave 8): several Markdown tables in the clipboard become several tables
	var parts := GenTables.parse_all(txt)
	var made: Array[Dictionary] = []
	for p in parts:
		if bool(p.get("ok", false)):
			var nm := str(p["name"]) if not str(p["name"]).is_empty() else I18n.t("Pasted table")
			made.append(GenTables.create(nm, p["rows"]))
	if made.is_empty():
		App.toast(I18n.t("The clipboard holds no table rows."), "warning")
		return
	var t := made[0]
	_cur = t
	refresh()
	if made.size() > 1:
		App.toast(I18n.t("Created %d tables from the clipboard.") % made.size(), "success")
	else:
		App.toast(I18n.t("Created “%s” with %d rows.") % [t["name"], (t["rows"] as Array).size()], "success")


func _context(i: int) -> void:
	if i < 0 or i >= _entries.size():
		return
	var e: Dictionary = _entries[i]
	if str(e["kind"]) == "encounter":
		var tid := str(e["id"])
		UI.context_menu(self, [[I18n.t("Edit in Encounters"), "swords", func() -> void: App.navigate("generators", {"section": "tables", "table_id": tid})],
			[I18n.t("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["encounter_tables", tid]])]])
		return
	var id := str(e["id"])
	UI.context_menu(self, [
		[I18n.t("Duplicate"), "copy", func() -> void:
			var t := GenTables.duplicate_table(id)
			_cur = t
			refresh()],
		[I18n.t("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["roll_tables", id]])],
		[I18n.t("Copy as Markdown table"), "clipboard", func() -> void:
			DisplayServer.clipboard_set(GenTables.to_markdown(GenTables.get_table(id)))
			App.toast(I18n.t("Copied to the clipboard."), "success")],
		null,
		[I18n.t("Delete"), "trash-2", func() -> void:
			UI.confirm(self, I18n.t("Delete table"), I18n.t("Delete “%s”? The file is moved to the trash.") % str(e["name"]), func() -> void:
				GenTables.delete(id)
				_cur = {}
				refresh(), I18n.t("Delete"))],
	])
