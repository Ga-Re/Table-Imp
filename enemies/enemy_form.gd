class_name EnemyForm
extends VBoxContainer
## Embedded stat block editor of a custom enemy (Model.creature()). Build with `load_doc(doc)`,
## read the edited document with `get_doc()`. Emits `changed_doc` on every edit (the view saves
## debounced) and `size_changed(cells)` hints. Descriptions are Markdown.

signal changed_doc

const SECTIONS := [["trait", "Traits", "Add trait"], ["action", "Actions", "Add action"], ["bonus", "Bonus actions", "Add bonus action"],
	["reaction", "Reactions", "Add reaction"], ["legendary", "Legendary actions", "Add legendary action"]]

var _doc: Dictionary = {}
var _f: Dictionary = {}                 # field -> control
var _lists: Dictionary = {}             # section kind -> VBoxContainer of rows
var _mods: Dictionary = {}
var _env_chips: Dictionary = {}
var _loading := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func load_doc(doc: Dictionary) -> void:
	_loading = true
	_doc = doc.duplicate(true)
	Model.fill(_doc, Model.creature(str(doc.get("name", ""))))
	UI.clear(self)
	_f.clear()
	_lists.clear()
	_mods.clear()
	_env_chips.clear()
	_build()
	_loading = false


func _emit() -> void:
	if not _loading:
		changed_doc.emit()


func _line(key: String, placeholder: String = "") -> LineEdit:
	var e := UI.line_edit(placeholder, str(_doc.get(key, "")), func(_t: String) -> void: _emit())
	e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_f[key] = e
	return e


func _row(label: String, c: Control) -> HBoxContainer:
	return UI.form_row(label, c, 118)


func _build() -> void:
	# ---- identity
	var head := UI.vbox([], 8)
	head.add_child(_row(I18n.t("Name"), _line("name", I18n.t("Name"))))
	var size_opt := UI.option(EnemyDB.SIZES.map(func(s: Array) -> Array: return [I18n.t(str(s[1])), s[0]]),
		EnemyDB.size_key(str(_doc["size"])) if not EnemyDB.size_key(str(_doc["size"])).is_empty() else "Medium",
		func(_v: Variant) -> void: _emit())
	size_opt.fit_to_longest_item = false
	_f["size"] = size_opt
	var tk := EnemyDB.type_key(str(_doc["type"]))
	var type_items: Array = [[I18n.t("Other##creature type"), ""]]
	for t: Array in EnemyDB.TYPES:
		type_items.append([I18n.t(str(t[1])), t[0]])
	var type_opt := UI.option(type_items, tk, func(_v: Variant) -> void: _emit())
	type_opt.fit_to_longest_item = false
	_f["type_key"] = type_opt
	var sub := str(_doc["type"])
	if not tk.is_empty():
		var p := sub.find("(")
		sub = sub.substr(p + 1).trim_suffix(")").strip_edges() if p >= 0 else ""
	var sub_edit := UI.line_edit(I18n.t("Tag, e.g. goblinoid") if not tk.is_empty() else I18n.t("Type, e.g. swarm of tiny beasts"), sub, func(_t: String) -> void: _emit())
	sub_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_f["type_sub"] = sub_edit
	type_opt.item_selected.connect(func(_i: int) -> void:
		sub_edit.placeholder_text = I18n.t("Tag, e.g. goblinoid") if not str(UI.option_value(type_opt)).is_empty() else I18n.t("Type, e.g. swarm of tiny beasts"))
	head.add_child(_row(I18n.t("Size / type"), UI.flow([size_opt, type_opt, UI.min_size(sub_edit, 140)], 6)))
	head.add_child(_row(I18n.t("Alignment##creature"), _line("alignment", I18n.t("e.g. neutral evil"))))
	add_child(UI.section(I18n.t("Identity"), head))

	# ---- combat values
	var combat := UI.vbox([], 8)
	var cr := EnemyDB.normalize_cr(_doc["cr"])
	var cr_opt := UI.option(EnemyDB.CR_STEPS, cr if EnemyDB.CR_STEPS.has(cr) else "1")
	cr_opt.fit_to_longest_item = false
	_f["cr"] = cr_opt
	var xp := UI.spin(0, 1000000, 1, Store.f(_doc["xp"]) if Store.i(_doc["xp"]) > 0 else float(EnemyDB.cr_xp(cr)), func(_v: float) -> void: _emit(), " " + I18n.t("XP"))
	xp.custom_minimum_size.x = UI.s(120)
	_f["xp"] = xp
	cr_opt.item_selected.connect(func(_i: int) -> void:
		xp.value = EnemyDB.cr_xp(UI.option_value(cr_opt))
		_emit())
	combat.add_child(_row(I18n.t("Challenge"), UI.flow([cr_opt, xp], 6)))
	var ac := UI.spin(0, 40, 1, Store.f(_doc["ac"]), func(_v: float) -> void: _emit())
	_f["ac"] = ac
	combat.add_child(_row(I18n.t("Armor Class"), UI.hbox([ac, UI.spacer()])))
	var hp := UI.spin(1, 9999, 1, maxf(1.0, Store.f(_doc["hp"])), func(_v: float) -> void: _emit())
	_f["hp"] = hp
	var hd := _line("hit_dice", I18n.t("e.g. 2d6+2"))
	hd.custom_minimum_size.x = UI.s(130)
	hd.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var avg := UI.icon_button("dices", I18n.t("Set hit points to the average of the hit dice"), func() -> void:
		if EncounterGen.valid_dice(hd.text):
			hp.value = maxi(1, EncounterGen.average(hd.text))
		else:
			App.toast(I18n.t("Enter hit dice like 2d6+2 first."), "warning"))
	hd.text_changed.connect(func(t: String) -> void:
		hd.modulate = Color.WHITE if t.strip_edges().is_empty() or EncounterGen.valid_dice(t) else Color(1, 0.6, 0.6))
	combat.add_child(_row(I18n.t("Hit Points"), UI.flow([hp, hd, avg], 6)))
	combat.add_child(_row(I18n.t("Speed##creature"), _line("speed", I18n.t("30 ft., climb 30 ft."))))
	var init := UI.spin(-10, 30, 1, Store.f(_doc["init_bonus"]), func(_v: float) -> void: _emit())
	_f["init_bonus"] = init
	var tsize := UI.spin(0.5, 8, 0.5, Store.f(_doc["token_size"], 1.0), func(_v: float) -> void: _emit(), " " + I18n.t("cells"))
	tsize.custom_minimum_size.x = UI.s(110)
	_f["token_size"] = tsize
	size_opt.item_selected.connect(func(_i: int) -> void: tsize.value = float(EnemyDB.SIZE_CELLS.get(UI.option_value(size_opt), 1.0)))
	combat.add_child(_row(I18n.t("Initiative"), UI.hbox([init, UI.spacer()])))
	combat.add_child(_row(I18n.t("Token size"), UI.hbox([tsize, UI.spacer()])))
	add_child(UI.section(I18n.t("Combat"), combat))

	# ---- abilities
	var grid := UI.grid(6)
	grid.add_theme_constant_override("h_separation", UI.s(6))
	var ab: Dictionary = _doc["abilities"]
	for a: Array in EnemyRender.ABILITIES:
		var key: String = a[0]
		var m := UI.muted(EnemyRender.signed(EnemyRender.mod(Store.i(ab.get(key, 10), 10))))
		m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_mods[key] = m
		var sp := UI.spin(1, 30, 1, Store.f(ab.get(key, 10), 10.0), func(v: float) -> void:
			m.text = EnemyRender.signed(EnemyRender.mod(int(v)))
			_emit())
		sp.custom_minimum_size.x = UI.s(64)
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_f["ab_" + key] = sp
		var lab := UI.label(I18n.t(str(a[1])), "Small")
		lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var cell := UI.vbox([lab, sp, m], 2)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cell)
	add_child(UI.section(I18n.t("Ability scores"), grid))

	# ---- properties
	var props := UI.vbox([], 8)
	for p: Array in [["saves", "Saving throws", "Dex +4, Wis +2"], ["skills", "Skills", "Perception +4, Stealth +6"],
			["senses", "Senses", "Darkvision 60 ft., Passive Perception 14"], ["languages", "Languages", "Common, Goblin"],
			["resistances", "Resistances", ""], ["immunities", "Immunities", ""], ["vulnerabilities", "Vulnerabilities", ""],
			["condition_immunities", "Condition immunities", ""]]:
		props.add_child(_row(I18n.t(str(p[1])), _line(str(p[0]), I18n.t(str(p[2])) if not str(p[2]).is_empty() else "")))
	var dv := UI.spin(0, 60, 1, Store.f(_doc["darkvision"]), func(_v: float) -> void: _emit(), " " + I18n.t("cells"))
	dv.custom_minimum_size.x = UI.s(110)
	dv.tooltip_text = I18n.t("Darkvision range in cells (60 ft. = 12 cells). Used for vision and fog on the map.")
	_f["darkvision"] = dv
	props.add_child(_row(I18n.t("Darkvision (map)"), UI.hbox([dv, UI.spacer()])))
	add_child(UI.fold(I18n.t("Properties"), UI.margin(props, 0, 0, 4), true))

	# ---- environments
	var envs: Array = _doc["environments"] if _doc["environments"] is Array else []
	var chips := UI.flow([], 6)
	for e: Array in EnemyDB.ENVIRONMENTS:
		var key: String = e[0]
		var c := UI.chip(I18n.t(str(e[1])), envs.has(key), func(_on: bool) -> void: _emit())
		_env_chips[key] = c
		chips.add_child(c)
	add_child(UI.section(I18n.t("Environments"), UI.vbox([chips, UI.muted(I18n.t("Used by the random encounter generator's environment filter."), true)], 4)))

	# ---- traits and actions
	for s: Array in SECTIONS:
		var kind: String = s[0]
		var list := UI.vbox([], 8)
		_lists[kind] = list
		var src: Array = _doc["traits"] if kind == "trait" else (_doc["actions"] as Array).filter(func(a: Variant) -> bool: return a is Dictionary and str(a.get("kind", "action")) == kind)
		for el: Variant in src:
			if el is Dictionary:
				list.add_child(_entry_row(el))
		var add := UI.button(I18n.t(str(s[2])), "plus", func() -> void:
			var r := _entry_row({})
			list.add_child(r)
			(r.get_meta("name_edit") as LineEdit).grab_focus.call_deferred()
			_emit(), "Flat")
		add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var body := UI.vbox([list, add], 6)
		if kind == "legendary":
			var intro := UI.text_edit(str(_doc["legendary_intro"]), I18n.t("Legendary Action Uses: 3 (4 in Lair). Immediately after another creature's turn, the enemy can expend a use to take one of the following actions."), 50, func(_t: String) -> void: _emit())
			intro.scroll_fit_content_height = true
			_f["legendary_intro"] = intro
			body.add_child(intro)
			body.move_child(intro, 0)
		add_child(UI.fold("%s (%d)" % [I18n.t(str(s[1])), src.size()] if not src.is_empty() else I18n.t(str(s[1])), body, not src.is_empty() or kind == "action"))

	# ---- notes
	var notes := UI.text_edit(str(_doc["notes"]), I18n.t("Tactics, loot, description … (Markdown)"), 90, func(_t: String) -> void: _emit())
	notes.scroll_fit_content_height = true
	_f["notes"] = notes
	add_child(UI.fold(I18n.t("Notes"), notes, not str(_doc["notes"]).is_empty()))


func _entry_row(el: Dictionary) -> Control:
	var name := UI.line_edit(I18n.t("Name"), str(el.get("name", "")), func(_t: String) -> void: _emit())
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var desc := UI.text_edit(str(el.get("desc", "")), I18n.t("Description (Markdown), e.g. *Melee Attack Roll:* +4, reach 5 ft. *Hit:* 5 (1d6 + 2) Slashing damage."), 54, func(_t: String) -> void: _emit())
	desc.scroll_fit_content_height = true
	var box := UI.vbox([], 4)
	var up := UI.icon_button("chevron-up", I18n.t("Move up"), func() -> void:
		var p := box.get_parent()
		if p != null and box.get_index() > 0:
			p.move_child(box, box.get_index() - 1)
			_emit(), 15)
	var down := UI.icon_button("chevron-down", I18n.t("Move down"), func() -> void:
		var p := box.get_parent()
		if p != null and box.get_index() < p.get_child_count() - 1:
			p.move_child(box, box.get_index() + 1)
			_emit(), 15)
	var del := UI.icon_button("trash-2", I18n.t("Remove"), func() -> void:
		box.queue_free()
		box.get_parent().remove_child(box)
		_emit(), 15)
	box.add_child(UI.hbox([name, up, down, del], 2))
	box.add_child(desc)
	box.set_meta("name_edit", name)
	box.set_meta("desc_edit", desc)
	return box


## The edited document (a copy; unknown keys of the loaded doc are kept).
func get_doc() -> Dictionary:
	var d := _doc.duplicate(true)
	for k: String in ["name", "alignment", "hit_dice", "speed", "saves", "skills", "senses", "languages",
			"resistances", "immunities", "vulnerabilities", "condition_immunities"]:
		if _f.has(k):
			d[k] = (_f[k] as LineEdit).text.strip_edges()
	if str(d["name"]).is_empty():
		d["name"] = _doc.get("name", I18n.t("New enemy"))
	d["size"] = str(UI.option_value(_f["size"]))
	var tk := str(UI.option_value(_f["type_key"]))
	var sub := (_f["type_sub"] as LineEdit).text.strip_edges()
	if tk.is_empty():
		d["type"] = sub
	else:
		d["type"] = EnemyDB.type_label(tk) + ((" (%s)" % sub) if not sub.is_empty() else "")
	d["cr"] = str(UI.option_value(_f["cr"]))
	d["xp"] = int((_f["xp"] as SpinBox).value)
	d["ac"] = int((_f["ac"] as SpinBox).value)
	d["hp"] = int((_f["hp"] as SpinBox).value)
	d["init_bonus"] = int((_f["init_bonus"] as SpinBox).value)
	d["token_size"] = float((_f["token_size"] as SpinBox).value)
	d["darkvision"] = float((_f["darkvision"] as SpinBox).value)
	var ab := {}
	for a: Array in EnemyRender.ABILITIES:
		ab[a[0]] = int((_f["ab_" + str(a[0])] as SpinBox).value)
	d["abilities"] = ab
	var envs: Array = []
	for e: Array in EnemyDB.ENVIRONMENTS:
		if (_env_chips[e[0]] as Button).button_pressed:
			envs.append(e[0])
	d["environments"] = envs
	var traits: Array = []
	var actions: Array = []
	for s: Array in SECTIONS:
		var kind: String = s[0]
		for row: Node in (_lists[kind] as Node).get_children():
			if row.is_queued_for_deletion():
				continue
			var n := (row.get_meta("name_edit") as LineEdit).text.strip_edges()
			var ds := (row.get_meta("desc_edit") as TextEdit).text.strip_edges()
			if n.is_empty() and ds.is_empty():
				continue
			if kind == "trait":
				traits.append({"name": n, "desc": ds})
			else:
				actions.append({"name": n, "desc": ds, "kind": kind})
	d["traits"] = traits
	d["actions"] = actions
	d["legendary_intro"] = (_f["legendary_intro"] as TextEdit).text.strip_edges()
	d["notes"] = (_f["notes"] as TextEdit).text
	return d
