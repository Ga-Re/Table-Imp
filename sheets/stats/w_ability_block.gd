extends SheetWidget
## Ability scores (design 4.4 "ability_block", 5.2): score, modifier (rolls the ability check) and – with params.saves – the
## saving throw (proficiency dot, bonus that rolls, the situational reminders of the rules such as the dwarf's advantage
## against poison). Rules helper on: read-only labels with the parts tooltip; free mode: SpinBoxes and clickable proficiency
## dots. params.layout: "column" (default: one row per ability) | "row" (ability boxes side by side, wrapping).
## Hook "save_hint": the Label under the block that explains where the save proficiencies come from.

const H := preload("res://sheets/stats/stat_kit.gd")

var _body: VBoxContainer
var _save_hint: Label


func _build() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_body = UI.vbox([], 6)
	add_child(_body)
	if _saves():
		_save_hint = UI.muted("", true)
		_save_hint.name = "SaveHint"
		add_child(_save_hint)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var row_layout := str(params.get("layout", "column")) == "row"
	var holder: Container
	if row_layout:
		holder = UI.flow([], 8)
	else:
		holder = UI.vbox([], 6)
	holder.name = "Abilities"
	for a: String in SheetDoc.ABILITIES:
		holder.add_child(_ability_row(a) if not row_layout else _ability_box(a))
	_body.add_child(holder)
	if _saves():
		var general: Array = []
		for t: String in ["save.all", "save"]:
			general.append_array(H.arr(H.dict(session.derived.get("situational")).get(t)))
		for r: Variant in general:
			var l := UI.muted(H.sit_line(r), true)
			l.name = "SaveSituational"
			_body.add_child(l)
	_update_hint()


func hook(hook_name: String) -> Object:
	if hook_name.trim_prefix("_") == "save_hint":
		return _save_hint
	return null


## Sets an ability score (host hook _set_ability). Free mode: the base score moves so that the computed score becomes
## `score` (everything that depends on it follows); an existing own value of that ability is updated instead. Refused
## while the rules helper is on.
func set_ability(a: String, score: int) -> Dictionary:
	if not (a in SheetDoc.ABILITIES):
		return {"ok": false, "error": ""}
	if session.strict():
		return H.report(session.set_value("ability." + a, score))
	# rules package missing: the projected scores win over the base (SheetDoc.effective), so the score is an own value
	if not H.override_of(session, "ability." + a).is_empty() or H.rules_state(session) == "missing":
		return H.report(session.set_value("ability." + a, score))
	var computed := Store.i(SheetDoc.dig(session.derived, ["abilities", a, "score"]), 10)
	var base := Store.i(SheetDoc.dig(session.doc, ["sheet", "abilities_base", a]), computed)
	return H.report(session.set_value("sheet.abilities_base." + a, clampi(base + score - computed, 1, 30)))

# ================================================================ parts

func _saves() -> bool:
	return bool(params.get("saves", true))


func _ability_row(a: String) -> Control:
	var head := UI.vbox([_abbr(a), _name(a)], 0)
	head.custom_minimum_size.x = UI.s(78)
	var parts: Array = [head, _score(a), _mod(a)]
	if _saves():
		parts.append(_save(a, false))
	var f := UI.flow(parts, 10)
	var p := UI.panel(UI.margin(f, 6, 8, 4), "Inset")
	p.name = "Ability_" + a
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


func _ability_box(a: String) -> Control:
	var abbr := _abbr(a)
	abbr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var mod := _mod(a)
	mod.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var score := _score(a)
	score.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var v := UI.vbox([abbr, mod, score], 4)
	if _saves():
		var sv := _save(a, true)
		sv.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(sv)
	var p := UI.panel(UI.margin(v, 6), "Inset")
	p.name = "Ability_" + a
	p.custom_minimum_size.x = UI.s(96)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


func _abbr(a: String) -> Label:
	var l := UI.label(PeopleUtil.ability_label(a), "H3")
	l.tooltip_text = SheetDoc.ability_name(a)
	return l


func _name(a: String) -> Label:
	return H.caption(SheetDoc.ability_name(a))


func _score(a: String) -> Control:
	var key := "ability." + a
	var parts: Variant = SheetDoc.dig(session.derived, ["abilities", a, "parts"])
	var tip := ""
	if bool(SheetDoc.dig(session.derived, ["abilities", a, "over"])):
		tip = I18n.t("Above the maximum of %d.") % Store.i(SheetDoc.dig(session.derived, ["abilities", a, "cap"]), 20)
	var f := H.value_field(self, key, SheetDoc.ability_name(a), parts, {"min": 1, "max": 30, "width": 70, "tip": tip,
		"set": func(v: int) -> Dictionary: return set_ability(a, v)})
	f.set_meta("ability", a)
	return f


func _mod(a: String) -> Button:
	var score := H.eff_int(session, "ability." + a, 10)
	var b := H.roll_button(self, "check." + a, H.signed(CharCalc.ability_mod(score)), I18n.t("%s check") % SheetDoc.ability_name(a))
	b.add_theme_font_size_override("font_size", UI.s(20 if place != "play" else 17))
	b.custom_minimum_size.x = UI.s(52)
	return b


## The saving throw of `a`: proficiency dot, caption ("Saving throw"; in the narrow boxes the short form) and the roll.
func _save(a: String, short: bool) -> Control:
	var key := "save." + a
	var prof := Store.f(SheetDoc.dig(session.derived, ["saves", a, "prof"]), 0.0) >= 1.0
	var row := UI.hbox([], 4)
	row.name = "Save_" + a
	row.set_meta("save_row", a)
	var dot_text := H.ORANGE_DOT if prof else "○"
	if H.free_edit(self):
		var dot := UI.button(dot_text, "", Callable(), "Flat", I18n.t("Proficient in this saving throw: click to change"))
		dot.name = "SaveDot"
		dot.set_meta("prof", prof)
		dot.pressed.connect(func() -> void: _toggle_save(a))
		row.add_child(dot)
	else:
		var l := UI.label(dot_text)
		l.name = "SaveDot"
		l.set_meta("prof", prof)
		l.tooltip_text = I18n.t("Proficient") if prof else I18n.t("Not proficient")
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(l)
	if prof:
		(row.get_child(0) as Control).add_theme_color_override("font_color", AppTheme.ACCENT)
	var cap := UI.label(I18n.t("Save##short") if short else I18n.t("Saving throw"), "Small")
	cap.name = "SaveCaption"
	cap.tooltip_text = I18n.t("Saving throw")
	cap.mouse_filter = Control.MOUSE_FILTER_STOP
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(cap)
	var bonus := H.eff_int(session, key)
	var tip := H.parts_text(session, I18n.t("%s saving throw") % SheetDoc.ability_name(a), bonus, SheetDoc.dig(session.derived, ["saves", a, "parts"]))
	row.add_child(H.roll_button(self, key, H.signed(bonus), tip))
	var m := H.marker(self, key)
	if m != null:
		row.add_child(m)
	var sm := H.situational_mark(session, key)
	if sm != null:
		row.add_child(sm)
	return row


func _toggle_save(a: String) -> void:
	var list: Array = []
	for x: Variant in H.arr(session.derived.get("save_proficiencies")):
		list.append(str(x))
	if a in list:
		list.erase(a)
	else:
		list.append(a)
	var ordered: Array = []
	for k: String in SheetDoc.ABILITIES:
		if k in list:
			ordered.append(k)
	H.report(session.set_value("save_proficiencies", ordered))


func _update_hint() -> void:
	if _save_hint == null:
		return
	var names := PackedStringArray()
	for a: Variant in H.arr(session.derived.get("save_proficiencies")):
		names.append(PeopleUtil.ability_label(str(a)))
	var list := ", ".join(names)
	if session.strict():
		_save_hint.text = I18n.t("No saving throw proficiencies.") if names.is_empty() else I18n.t("Saving throw proficiencies from the rules: %s.") % list
	elif names.is_empty():
		_save_hint.text = I18n.t("No saving throw proficiencies. Click a dot to add one.")
	else:
		_save_hint.text = I18n.t("Saving throw proficiencies: %s. Click a dot to change them.") % list
