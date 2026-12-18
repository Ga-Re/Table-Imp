extends SheetWidget
## Conditions (design 4.4 "conditions"): a chip per condition and Exhaustion with its level (1–6). The flat `conditions`
## array stays the format Play, tokens, phones and SaveBonus read ("Exhaustion" = level 1, "Exhaustion N"). The effect of
## the exhaustion level comes from the rules edition (2024: −2 per level on d20 tests, −5 ft speed per level; 2014: the
## six-step table). Conditions the character is immune to are marked. Hook "exh_spin": the exhaustion level SpinBox.

const H := preload("res://sheets/stats/stat_kit.gd")

var _chips: Dictionary = {}      # condition -> Button
var _exh_chip: Button
var _exh_spin: SpinBox
var _effect: Label


func _build() -> void:
	add_theme_constant_override("separation", UI.s(8))
	var flow := UI.flow([], 6)
	flow.name = "Chips"
	for cond: String in Model.CONDITIONS:
		if cond == "Exhaustion":
			continue
		var chip := UI.chip(PeopleUtil.condition_label(cond), false, _on_chip.bind(cond))
		PeopleUtil.style_chip(chip)
		chip.name = "Cond_" + cond
		chip.tooltip_text = PeopleUtil.condition_label(cond)
		chip.disabled = not editable()
		_chips[cond] = chip
		flow.add_child(chip)
	add_child(flow)
	_exh_chip = UI.chip(PeopleUtil.condition_label("Exhaustion"), false, _on_exh_chip)
	PeopleUtil.style_chip(_exh_chip)
	_exh_chip.name = "Cond_Exhaustion"
	_exh_chip.tooltip_text = PeopleUtil.condition_label("Exhaustion")
	_exh_chip.disabled = not editable()
	_exh_spin = UI.spin(1, 6, 1, 1, _on_exh_level)
	_exh_spin.name = "ExhaustionLevel"
	_exh_spin.custom_minimum_size.x = UI.s(64)
	_exh_spin.tooltip_text = I18n.t("Exhaustion level (1–6)")
	_effect = UI.muted("", true)
	_effect.name = "ExhaustionEffect"
	_effect.custom_minimum_size.x = UI.s(120)
	var row := UI.flow([UI.hbox([_exh_chip, UI.muted(I18n.t("Level##exhaustion")), _exh_spin], 6), _effect], 8)
	row.name = "Exhaustion"
	add_child(row)


func refresh() -> void:
	if session == null or _exh_spin == null:
		return
	var list := _conditions()
	var immune := H.arr(session.derived.get("cond_immune"))
	for cond: String in _chips:
		var chip: Button = _chips[cond]
		if chip.button_pressed != (cond in list):
			chip.set_pressed_no_signal(cond in list)
		var imm := cond.to_lower() in immune
		chip.tooltip_text = PeopleUtil.condition_label(cond) + ("\n" + I18n.t("Immune to this condition") if imm else "")
		chip.modulate.a = 0.55 if imm and not (cond in list) else 1.0
	var lv := PeopleUtil.exhaustion_level(list)
	if _exh_chip.button_pressed != (lv > 0):
		_exh_chip.set_pressed_no_signal(lv > 0)
	if lv > 0 and int(_exh_spin.value) != lv:
		_exh_spin.set_value_no_signal(float(lv))
	_exh_spin.editable = lv > 0 and editable()
	_effect.text = _effect_text(lv)


func hook(hook_name: String) -> Object:
	if hook_name.trim_prefix("_") == "exh_spin":
		return _exh_spin
	return null


func _conditions() -> Array:
	var c: Variant = session.doc.get("conditions")
	return (c as Array).duplicate() if c is Array else []


func _on_chip(on: bool, cond: String) -> void:
	var list := _conditions()
	if on and not (cond in list):
		list.append(cond)
	elif not on:
		list.erase(cond)
	H.report(session.set_value("conditions", list))


func _on_exh_chip(on: bool) -> void:
	var list := _conditions()
	PeopleUtil.set_exhaustion(list, int(_exh_spin.value) if on else 0)
	H.report(session.set_value("conditions", list))


func _on_exh_level(v: float) -> void:
	var list := _conditions()
	if PeopleUtil.exhaustion_level(list) <= 0:
		return
	PeopleUtil.set_exhaustion(list, int(v))
	H.report(session.set_value("conditions", list))


## What the exhaustion level does under the character's rules.
func _effect_text(lv: int) -> String:
	if lv <= 0:
		return ""
	var ex := H.dict(session.derived.get("exhaustion"))
	var bits := PackedStringArray()
	if Store.i(ex.get("level", lv), lv) >= 6 or bool(ex.get("dead", false)):
		return I18n.t("Level 6: the character dies.")
	if Store.i(ex.get("d20", 0)) != 0:
		bits.append(I18n.t("%d on every d20 test") % Store.i(ex["d20"]))
	if Store.i(ex.get("speed", 0)) != 0:
		bits.append(I18n.t("speed %s") % CampaignUnits.feet(session.campaign_id(), float(Store.i(ex["speed"]))))
	if bool(ex.get("check_dis", false)):
		bits.append(I18n.t("disadvantage on ability checks"))
	if bool(ex.get("speed_zero", false)):
		bits.append(I18n.t("speed 0"))
	elif bool(ex.get("speed_half", false)):
		bits.append(I18n.t("speed halved"))
	if bool(ex.get("attack_save_dis", false)):
		bits.append(I18n.t("disadvantage on attack rolls and saving throws"))
	if bool(ex.get("hp_half", false)):
		bits.append(I18n.t("hit point maximum halved"))
	if bits.is_empty() and str(session.derived.get("rules_state", "")) != "ok":
		bits.append(I18n.t("%d on every d20 test") % (-2 * lv))
	return ", ".join(bits)
