extends SheetWidget
## Play-table roll buttons (template "actions", design 4.4 / 5.3): params.kinds picks the groups – attack (attack and damage
## of every attack row), spell (spell attack, save DC and the damage of prepared spells), check (six ability checks), save
## (six saving throws) and feature (class resources with a "use" button). Every number is a roll button: left click rolls
## through the dice tray (Shift = advantage, Alt = disadvantage), right click offers advantage / disadvantage / hidden and the
## situational reminders of the target.

const KINDS: Array[String] = ["attack", "spell", "check", "save", "feature"]
const ABBR := {"str": "STR", "dex": "DEX", "con": "CON", "int": "INT", "wis": "WIS", "cha": "CHA"}

var _box: VBoxContainer
var _status: Label


func _build() -> void:
	_box = UI.vbox([], 6)
	add_child(_box)
	_status = SheetGearUI.status_line()
	add_child(_status)


func kinds() -> Array[String]:
	var out: Array[String] = []
	var want: Variant = params.get("kinds", [])
	for k: String in KINDS:
		if want is Array and not (want as Array).is_empty() and not (k in want):
			continue
		out.append(k)
	return out


func refresh() -> void:
	if _box == null or session == null:
		return
	UI.clear(_box)
	for k: String in kinds():
		var g: Control = null
		match k:
			"attack":
				g = _attacks()
			"spell":
				g = _spells()
			"check":
				g = _abilities("check")
			"save":
				g = _abilities("save")
			"feature":
				g = _features()
		if g != null:
			g.name = "Group_" + k
			_box.add_child(g)


func _group(title: String, children: Array) -> Control:
	var v := UI.vbox([SheetGearUI.group_title(title)], 2)
	var f := UI.flow(children, 4)
	v.add_child(f)
	return v


func _attacks() -> Control:
	var rows: Array = []
	for a: Variant in session.derived.get("attacks", []):
		if not (a is Dictionary):
			continue
		var uid := str((a as Dictionary).get("uid", ""))
		var kind := str((a as Dictionary).get("kind", ""))
		var nm := str((a as Dictionary).get("name", ""))
		if kind in ["melee", "ranged"]:
			var it := SheetGearUI.item_by_uid(session, uid)
			if not it.is_empty():
				nm = SheetGearUI.item_name(session, it)
		var targets: Array = ["attack"]
		if kind in ["melee", "ranged"]:
			targets.append_array(["attack.weapon", "attack." + kind])
		var line := UI.hbox([], 4)
		var l := UI.label(nm, "Small")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.custom_minimum_size.x = UI.s(60)
		line.add_child(l)
		var b := SheetGearUI.roll_button(session, SheetGearUI.signed(Store.i((a as Dictionary).get("bonus", 0))), "attack." + uid, targets)
		b.disabled = place == "preview"
		line.add_child(b)
		if not str((a as Dictionary).get("damage_roll", "")).is_empty():
			var d := SheetGearUI.roll_button(session, str((a as Dictionary).get("damage", "")), "damage." + uid, [], I18n.t("Roll damage"))
			d.disabled = place == "preview"
			line.add_child(d)
		rows.append(line)
	if rows.is_empty():
		return null
	var v := UI.vbox([SheetGearUI.group_title(I18n.t("Attacks"))], 2)
	for r: Control in rows:
		v.add_child(r)
	return v


func _spells() -> Control:
	var sc: Array = session.derived.get("spellcasting", []) if session.derived.get("spellcasting") is Array else []
	if sc.is_empty():
		return null
	var eff: Dictionary = session.derived.get("eff", {}) if session.derived.get("eff") is Dictionary else {}
	var children: Array = []
	var atk := Store.i(eff.get("spell_attack", session.derived.get("spell_attack", 0)))
	var b := SheetGearUI.roll_button(session, "%s %s" % [I18n.t("Spell attack"), SheetGearUI.signed(atk)], "spell_attack", ["attack", "spell_attack"])
	b.disabled = place == "preview"
	children.append(b)
	children.append(UI.label("%s %d" % [I18n.t("Spell save DC"), Store.i(eff.get("spell_dc", session.derived.get("spell_dc", 0)))], "Small"))
	for s: Variant in session.derived.get("spells", []):
		if not (s is Dictionary):
			continue
		var r: Dictionary = s
		var usable := Store.i(r.get("level", 0)) == 0 or str(r.get("state", "")) in ["prepared", "always"]
		var atk_spell: Variant = r.get("attack", false)
		if not usable or str(r.get("roll", "")).is_empty() or not (atk_spell is bool and not atk_spell):
			continue          # attack spells are in the attack group; here: save / automatic damage
		var txt := "%s %s" % [str(r.get("name", "")), str(r["roll"])]
		var d := SheetGearUI.roll_button(session, txt, "formula:" + str(r["roll"]), [], I18n.t("Roll damage"))
		d.disabled = place == "preview"
		children.append(d)
	return _group(I18n.t("Spells"), children)


func _abilities(kind: String) -> Control:
	var children: Array = []
	for a: String in SheetDoc.ABILITIES:
		var v := 0
		if kind == "save":
			var eff: Dictionary = session.derived.get("eff", {}) if session.derived.get("eff") is Dictionary else {}
			v = Store.i(eff.get("save." + a, SheetDoc.dig(session.derived, ["saves", a, "bonus"])))
		else:
			v = Store.i(SheetDoc.dig(session.derived, ["checks", a]))
		var b := SheetGearUI.roll_button(session, "%s %s" % [I18n.t(str(ABBR[a])), SheetGearUI.signed(v)], "%s.%s" % [kind, a], ["%s.%s" % [kind, a]],
			SheetDoc.ability_name(a))
		b.disabled = place == "preview"
		b.name = "%s_%s" % [kind, a]
		children.append(b)
	return _group(I18n.t("Saving throws") if kind == "save" else I18n.t("Ability checks"), children)


func _features() -> Control:
	var children: Array = []
	for r: Variant in session.derived.get("resources", []):
		if not (r is Dictionary) or Store.i((r as Dictionary).get("max", 0)) <= 0:
			continue
		var rid := str((r as Dictionary).get("id", ""))
		var left := Store.i(r["max"]) - Store.i((r as Dictionary).get("used", 0))
		var b := UI.button("%s (%d)" % [str((r as Dictionary).get("name", rid)), left], "", func() -> void:
			SheetGearUI.report(_status, session.act("use_resource", {"id": rid, "delta": 1})), "", I18n.t("Use one"))
		b.disabled = left <= 0 or not editable()
		b.name = "Use_" + rid
		children.append(b)
	if children.is_empty():
		return null
	return _group(I18n.t("Class resources"), children)
