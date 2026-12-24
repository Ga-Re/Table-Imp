class_name LootRowsEditor
extends VBoxContainer
## Editor of loot rows (LootTables): one line per row — chance, amount, what — that wraps in narrow panels.
## Used by the loot table editor and by the treasure generator's own composition.
##   var ed := LootRowsEditor.new(); ed.set_rows(rows); ed.changed.connect(...); ed.rows()

signal changed

var _rows: Array = []
var _list: VBoxContainer
var _empty: Label


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list = UI.vbox([], 6)
	_empty = UI.muted(I18n.t("No rows yet. Add what can drop: coins, gems, equipment, magic items or a certain item."), true)
	var add := UI.button(I18n.t("Add row"), "plus", _add_menu, "", I18n.t("Add something that can drop"))
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(_empty)
	add_child(_list)
	add_child(add)


func set_rows(rows: Array) -> void:
	_rows = LootTables.clean_rows(rows)
	_rebuild()


## A clean copy of the rows.
func rows() -> Array:
	return LootTables.clean_rows(_rows)


func _add_menu() -> void:
	var items: Array = []
	for k: String in LootTables.KINDS:
		items.append([LootTables.kind_label(k), str(LootTables.KIND_ICONS.get(k, "")), _add.bind(k)])
	UI.context_menu(self, items)


func _add(kind: String) -> void:
	_rows.append(LootTables.new_row(kind))
	_rebuild()
	changed.emit()


func _rebuild() -> void:
	UI.clear(_list)
	_empty.visible = _rows.is_empty()
	for i in _rows.size():
		_list.add_child(_row_ui(i))


func _touch() -> void:
	changed.emit()


func _row_ui(i: int) -> Control:
	var row: Dictionary = _rows[i]
	var kind := str(row["kind"])
	var chance := UI.spin(0, 100, 1, float(row["chance"]), func(v: float) -> void:
		row["chance"] = v
		_touch(), " %")
	chance.custom_minimum_size.x = UI.s(84)
	chance.tooltip_text = I18n.t("Chance that this row drops at all")
	var amount := UI.line_edit("1", str(row["amount"]))
	amount.custom_minimum_size.x = UI.s(70)
	amount.tooltip_text = I18n.t("How many: a number (2), a range (0-2) or dice (1d4, 3d6x10)")
	amount.text_changed.connect(func(t: String) -> void:
		var ok := LootTables.valid_amount(t)
		amount.modulate = Color.WHITE if ok else Color(AppTheme.WARNING, 1.0)
		if ok:
			row["amount"] = t.strip_edges()
			_touch())
	var icon := UI.icon_rect(str(LootTables.KIND_ICONS.get(kind, "package")), 16, Color(1, 1, 1, 0.7))
	var kind_l := UI.label(LootTables.kind_label(kind))
	kind_l.tooltip_text = _kind_tip(kind)
	kind_l.mouse_filter = Control.MOUSE_FILTER_STOP
	var parts: Array = [chance, amount, UI.label("×", "Muted"), icon, kind_l]
	parts.append_array(_detail(row))
	var del := UI.icon_button("trash-2", I18n.t("Remove this row"), func() -> void:
		_rows.remove_at(i)
		_rebuild()
		_touch(), 16)
	var flow := UI.flow(parts, 6)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	del.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var p := UI.panel(UI.hbox([flow, del], 6), "Inset")
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


func _kind_tip(kind: String) -> String:
	match kind:
		"coins":
			return I18n.t("Coins of one kind. The amount can be dice, e.g. 3d6x10.")
		"gem":
			return I18n.t("Random gems of a value step.")
		"art":
			return I18n.t("Random art objects of a value step.")
		"equipment":
			return I18n.t("Random mundane equipment (SRD 5.2.1), linked to the Compendium when it has the entry.")
		"consumable":
			return I18n.t("A random potion or scroll of a rarity.")
		"magic":
			return I18n.t("A random magic item of a rarity and kind.")
		"entry":
			return I18n.t("Exactly this item: an entry of the Compendium or a wiki page.")
		"wiki":
			return I18n.t("A random item page of the current world.")
		"text":
			return I18n.t("Anything else, as you write it.")
		"table":
			return I18n.t("Rolls on another loot table, as often as the amount says.")
	return ""


func _opt(items: Array, row: Dictionary, key: String, min_w: float = 120.0) -> OptionButton:
	var o := UI.option(items, row.get(key), func(v: Variant) -> void:
		row[key] = v
		_touch())
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(min_w)
	return o


func _rarity_items() -> Array:
	var items: Array = [[I18n.t("Any rarity"), ""]]
	for r: String in GenEngine.RARITIES:
		items.append([LootTables.rarity_label(r), r])
	return items


func _detail(row: Dictionary) -> Array:
	match str(row["kind"]):
		"coins":
			var items: Array = []
			for c: String in LootTables.COINS:
				items.append([I18n.t(c), c])
			return [_opt(items, row, "coin", 76)]
		"gem", "art":
			var items2: Array = [[I18n.t("Any value"), 0]]
			for v: int in LootTables.value_steps(str(row["kind"])):
				items2.append([GenEngine.gold(v), v])
			return [_opt(items2, row, "value", 140)]
		"equipment":
			var items3: Array = []
			for e: Array in LootTables.EQUIPMENT:
				items3.append([I18n.t(str(e[1])), e[0]])
			return [_opt(items3, row, "category", 130)]
		"consumable":
			return [_opt(_rarity_items(), row, "rarity", 130)]
		"magic":
			var cats: Array = []
			for c2: String in LootTables.MAGIC_CATEGORIES:
				cats.append([I18n.t("Any kind##loot") if c2.is_empty() else preload("res://compendium/compendium_normalize.gd").item_category_label(c2), c2])
			return [_opt(_rarity_items(), row, "rarity", 130), _opt(cats, row, "category", 130)]
		"entry":
			var b := UI.button(str(row.get("name", "")) if not str(row.get("name", "")).is_empty() else I18n.t("Choose an item …"), "search")
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.clip_text = true
			b.custom_minimum_size.x = UI.s(180)
			b.pressed.connect(func() -> void:
				LootEntryPicker.open(self, func(href: String, name: String) -> void:
					row["href"] = href
					row["name"] = name
					b.text = name
					_touch()))
			return [b]
		"wiki":
			var wid := WorldContext.world_id()
			var tpls: Array = [[I18n.t("Every item template"), ""]]
			for k: String in LootTables.ITEM_TEMPLATES:
				if not wid.is_empty() and WikiTpl.exists(wid, k):
					tpls.append([I18n.t(str(WikiTpl.get_tpl(wid, k).get("label", k))), k])
			return [_opt(tpls, row, "template", 150)]
		"text":
			var le := UI.line_edit(I18n.t("e.g. Rusty key"), str(row.get("text", "")), func(t: String) -> void:
				row["text"] = t
				_touch())
			le.custom_minimum_size.x = UI.s(180)
			le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			return [le]
		"table":
			var tabs: Array = [[I18n.t("Choose a table …"), ""]]
			for t: Dictionary in LootTables.list():
				tabs.append([str(t["name"]), str(t["id"])])
			var o := _opt(tabs, row, "table", 160)
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			return [o]
	return []
