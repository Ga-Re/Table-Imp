extends SheetWidget
## Weapons & damage cantrips (template "attacks", design 4.4 / 5.2): one row per attack of derived.attacks – equipped weapons
## with bonus and damage from the rules engine (magic +N included), manual rows (sheet.attacks_extra) and attack spells.
## Bonus and damage are roll buttons (right click: advantage, disadvantage, hidden, situational reminders). params.columns
## picks the detail columns (name, bonus, damage, type, range, props, mastery, notes); the mastery column only shows while
## the template option weapon_mastery is on. Edit place: "+ Add…" (add panel, weapons tab) and own manual rows.

const COLUMNS: Array[String] = ["name", "bonus", "damage", "type", "range", "props", "mastery", "notes"]

var _list: VBoxContainer
var _status: Label
var _bar: HFlowContainer


func _build() -> void:
	_list = UI.vbox([], 6)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)
	_bar = UI.flow([], 6)
	if editable() and place == "edit":
		_bar.add_child(UI.button(I18n.t("Add…"), "plus", _open_panel, "Flat", I18n.t("Weapons and armor from the compendium")))
		_bar.add_child(UI.button(I18n.t("Own attack"), "swords", _add_manual, "Flat"))
		add_child(_bar)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.items") or s.begins_with("sheet.attacks_extra") or s.begins_with("sheet.spells") or s == "abilities" \
				or s.begins_with("sheet.levels") or s.begins_with("sheet.feats") or s == "conditions":
			return true
	return false


## The columns shown: params.columns (else all) without mastery unless the template option is on.
func columns() -> Array[String]:
	var out: Array[String] = []
	var want: Variant = params.get("columns", [])
	for c: String in COLUMNS:
		if want is Array and not (want as Array).is_empty() and not (c in want):
			continue
		if c == "mastery" and not mastery_on():
			continue
		out.append(c)
	return out


## Weapon mastery column: only with the template option weapon_mastery (2024 templates).
func mastery_on() -> bool:
	return session != null and session.template != null and bool(session.template.option("weapon_mastery", false))


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var cols := columns()
	var rows: Array = session.derived.get("attacks", []) if session.derived.get("attacks") is Array else []
	if rows.is_empty():
		_list.add_child(UI.muted(I18n.t("No weapons equipped."), true))
	for a: Variant in rows:
		if a is Dictionary:
			_list.add_child(_row(a, cols))


func _row(a: Dictionary, cols: Array[String]) -> Control:
	var uid := str(a.get("uid", ""))
	var kind := str(a.get("kind", ""))
	var box := UI.vbox([], 2)
	box.set_meta("attack", uid)
	var line := UI.hbox([], 6)
	box.add_child(line)
	var nm := _name(a)
	var rt := SheetGearUI.rich(SheetGearUI.link_bb(nm, _entry(a), true))
	rt.name = "Name"
	line.add_child(rt)
	var targets: Array = ["attack", "attack.weapon" if kind in ["melee", "ranged"] else "attack.spell"]
	if kind in ["melee", "ranged"]:
		targets.append("attack." + kind)
	if "bonus" in cols:
		var b := SheetGearUI.roll_button(session, SheetGearUI.signed(Store.i(a.get("bonus", 0))), "attack." + uid, targets,
			_parts_tip(a.get("parts", []), I18n.t("Attack roll")))
		b.name = "Bonus"
		b.disabled = place == "preview"
		line.add_child(b)
	var dmg := str(a.get("damage", ""))
	if "damage" in cols and not dmg.is_empty():
		var d := SheetGearUI.roll_button(session, dmg, "damage." + uid, [], I18n.t("Roll damage"))
		d.name = "Damage"
		d.disabled = place == "preview" or str(a.get("damage_roll", "")).is_empty()
		line.add_child(d)
	if kind == "manual" and editable() and place == "edit":
		line.add_child(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void: _remove_manual(uid), 16))
		box.add_child(_manual_editor(uid))
	var det := PackedStringArray()
	if "type" in cols and not str(a.get("damage_type", "")).is_empty():
		det.append(SheetGearUI.damage_name(session, str(a["damage_type"])))
	if "range" in cols:
		var r := SheetGearUI.range_text(session, a.get("range", ""))
		if not r.is_empty():
			det.append(r)
	if "props" in cols:
		var props := PackedStringArray()
		for p: Variant in a.get("props", []):
			props.append(session.rs.name_of("weapon_prop", str(p)) if session.rs != null else RuleSet.pretty(str(p)))
		if not str(a.get("versatile", "")).is_empty():
			props.append(I18n.t("Two-handed: %s") % str(a["versatile"]))
		if not props.is_empty():
			det.append(", ".join(props))
	if "mastery" in cols and not str(a.get("mastery", "")).is_empty():
		var m := session.rs.name_of("mastery", str(a["mastery"])) if session.rs != null else RuleSet.pretty(str(a["mastery"]))
		det.append(I18n.t("Mastery: %s") % m if bool(a.get("mastery_on", false)) else I18n.t("Mastery: %s (not chosen)") % m)
	if kind in ["melee", "ranged"] and not bool(a.get("prof", true)):
		det.append(I18n.t("not proficient"))
	if int(a.get("beams", 1)) > 1:
		det.append(I18n.t("%d beams, each rolls its own attack and damage") % int(a["beams"]))
	if "notes" in cols and not str(a.get("notes", "")).is_empty():
		det.append(str(a["notes"]))
	var dl := SheetGearUI.detail(" · ".join(det))
	dl.name = "Details"
	box.add_child(dl)
	return box


## Display name: the item's own name / "<base> +N" for weapons, the derive's name otherwise.
func _name(a: Dictionary) -> String:
	var uid := str(a.get("uid", ""))
	if str(a.get("kind", "")) in ["melee", "ranged"]:
		var it := SheetGearUI.item_by_uid(session, uid)
		if not it.is_empty():
			return SheetGearUI.item_name(session, it)
	return str(a.get("name", ""))


func _entry(a: Dictionary) -> String:
	var sys := SheetGearUI.system_of(session)
	var ref := str(a.get("ref", ""))
	if ref.begins_with("spell:"):
		return RulesRefs.entry_id(sys, "spell", ref.substr(6)) if not sys.is_empty() else ""
	return SheetGearUI.item_entry(sys, ref)


## Tooltip "Attack roll = Strength +3 + Proficiency +2 + Longsword, +2 +2".
func _parts_tip(parts: Variant, title: String) -> String:
	if not (parts is Array) or (parts as Array).is_empty():
		return title
	var bits := PackedStringArray()
	for p: Variant in parts:
		if p is Dictionary:
			bits.append("%s %s" % [_src_label(str((p as Dictionary).get("src", ""))), SheetGearUI.signed(Store.i((p as Dictionary).get("v", 0)))])
	return "%s: %s" % [title, " · ".join(bits)]


func _src_label(src: String) -> String:
	match src:
		"mod":
			return I18n.t("Modifier")
		"pb":
			return I18n.t("Proficiency bonus")
	if src.begins_with("item:") or src.begins_with("magic_item:"):
		return SheetGearUI.ref_name(session, src)
	return RuleSet.pretty(src)


func _open_panel() -> void:
	var p := SheetAddPanel.make(session, "weapon")
	UI.dialog(self, I18n.t("Add to the sheet"), p, Callable(), I18n.t("Close"), 640.0, 560.0)


func _add_manual() -> void:
	var rows: Array = (SheetGearUI.sheet_of(session.doc).get("attacks_extra", []) as Array).duplicate(true)
	rows.append({"uid": SheetDoc.new_uid("a"), "name": I18n.t("Attack"), "bonus": "+0", "damage": "1d4", "notes": ""})
	SheetGearUI.report(_status, session.set_value("sheet.attacks_extra", rows))


## Name, bonus and damage fields of an own attack row (saved when the field loses focus or Enter is pressed).
func _manual_editor(uid: String) -> Control:
	var row := {}
	for r: Variant in SheetGearUI.sheet_of(session.doc).get("attacks_extra", []):
		if r is Dictionary and str((r as Dictionary).get("uid", "")) == uid:
			row = r
	var flow := UI.flow([], 6)
	flow.name = "ManualEdit"
	for f: Array in [["name", I18n.t("Name"), 2.0], ["bonus", I18n.t("Bonus"), 0.6], ["damage", I18n.t("Damage"), 1.0], ["notes", I18n.t("Notes"), 1.4]]:
		var key := str(f[0])
		var e := UI.line_edit(str(f[1]), str(row.get(key, "")))
		e.name = "Edit_" + key
		e.custom_minimum_size.x = UI.s(70.0 * float(f[2]))
		e.size_flags_horizontal = Control.SIZE_FILL
		e.text_submitted.connect(func(_t: String) -> void: _set_manual(uid, key, e.text))
		e.focus_exited.connect(func() -> void: _set_manual(uid, key, e.text))
		flow.add_child(e)
	return flow


## Writes one field of an own attack row.
func _set_manual(uid: String, key: String, v: String) -> void:
	var rows: Array = (SheetGearUI.sheet_of(session.doc).get("attacks_extra", []) as Array).duplicate(true)
	for r: Variant in rows:
		if r is Dictionary and str((r as Dictionary).get("uid", "")) == uid:
			if str((r as Dictionary).get(key, "")) == v:
				return
			(r as Dictionary)[key] = v
	SheetGearUI.report(_status, session.set_value("sheet.attacks_extra", rows))


func _remove_manual(uid: String) -> void:
	var rows: Array = (SheetGearUI.sheet_of(session.doc).get("attacks_extra", []) as Array).duplicate(true)
	rows = rows.filter(func(r: Variant) -> bool: return not (r is Dictionary and str((r as Dictionary).get("uid", "")) == uid))
	SheetGearUI.report(_status, session.set_value("sheet.attacks_extra", rows))
