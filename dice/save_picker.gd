class_name SavePicker
extends VBoxContainer
## Target picker for a saving-throw link (dicegap, wave 8), shown inside the dice tray (animated fold).
## Lists the party of a campaign, the current combatants (Play) and manual targets with their computed save
## bonus (SaveBonus; editable per row), the effect's damage formula + "half damage on a success", then rolls
## everything through DiceTray.roll_saves(). "Only a d20" keeps the old behaviour (raw d20 vs the DC).
##
##   var p := SavePicker.new()
##   p.submitted.connect(func(dc, ability, targets, opts): …)   # the tray rolls
##   p.cancelled.connect(…)
##   p.setup(payload, mods)    # payload of a "save" dice link: {k "save", dc, ab, l, w, d, h}

signal submitted(dc: int, ability: String, targets: Array, opts: Dictionary)
signal raw_d20(payload: Dictionary, mods: Dictionary)
signal cancelled

const ABILITY_ORDER := ["str", "dex", "con", "int", "wis", "cha"]

var _payload: Dictionary = {}
var _mods: Dictionary = {}
var _title: Label
var _sub: Label
var _ability: OptionButton
var _dc: SpinBox
var _damage: LineEdit
var _half: CheckBox
var _campaign: OptionButton
var _party_sel: Array[Control] = []    # All / None of the party (hidden while it has no rows)
var _party_box: VBoxContainer
var _cmb_head: Control
var _cmb_box: VBoxContainer
var _man_box: VBoxContainer
var _man_name: LineEdit
var _man_bonus: SpinBox
var _roll_btn: Button
var _note: Label
var _rows: Array[Dictionary] = []      # {target, check: CheckBox, spin: SpinBox, edited: bool, info: Label}
var _manual_n := 0


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(6))
	if get_child_count() == 0:
		_build()


func _build() -> void:
	_title = UI.label("", "")
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var close := UI.icon_button("x", tr("Cancel"), func() -> void: cancelled.emit(), 14)
	add_child(UI.hbox([UI.icon_rect("shield", 16, AppTheme.ACCENT), _title, close], 6))
	_sub = UI.label("", "Small")
	_sub.add_theme_color_override("font_color", AppTheme.MUTED)
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_sub)

	var items: Array = []
	for k: String in ABILITY_ORDER:
		items.append([I18n.t(str(SaveBonus.ABILITY_NAMES[k])), k])
	_ability = UI.option(items, "dex", func(_v: Variant) -> void: _refresh_bonuses())
	_ability.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ability.clip_text = true                     # never widen the drawer (long German ability names)
	_ability.fit_to_longest_item = false
	_ability.custom_minimum_size.x = UI.s(80)
	_dc = UI.spin(1, 40, 1, 10, func(_v: float) -> void: _update_title())
	_dc.custom_minimum_size.x = UI.s(72)
	add_child(UI.hbox([_ability, _small(tr("DC")), _dc], 6))

	_damage = UI.line_edit(tr("Damage on a failed save (optional), e.g. 8d6"))
	_damage.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_damage.text_changed.connect(func(_t: String) -> void: _validate())
	_half = UI.check(tr("Half damage on a success"), false)
	_half.tooltip_text = tr("Only for effects that say so (“half as much damage on a successful one”). Halves round down.")
	add_child(_damage)
	add_child(_half)

	# party
	_campaign = UI.option([], null, func(v: Variant) -> void:
		App.set_setting("dice_save_campaign", str(v))
		_fill_party())
	_campaign.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_campaign.clip_text = true                    # long campaign names are cut, the drawer keeps its width
	_campaign.fit_to_longest_item = false
	_campaign.custom_minimum_size.x = UI.s(60)
	_campaign.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var all := UI.button(tr("All"), "", func() -> void: _check_all(_party_box, true), "Flat", tr("Select the whole party"))
	var none := UI.button(tr("None"), "", func() -> void: _check_all(_party_box, false), "Flat", tr("Clear the selection"))
	_party_sel = [all, none]
	add_child(UI.hbox([_small(tr("Party")), _campaign, all, none], 4))
	_party_box = UI.vbox([], 2)
	add_child(_party_box)
	# combatants (Play)
	var cmb_title := _small(tr("Combatants"))
	var cmb_all := UI.button(tr("All"), "", func() -> void: _check_all(_cmb_box, true), "Flat", tr("Select every combatant"))
	var cmb_none := UI.button(tr("None"), "", func() -> void: _check_all(_cmb_box, false), "Flat", tr("Clear the selection"))
	_cmb_head = UI.hbox([cmb_title, UI.spacer(), cmb_all, cmb_none], 4)
	add_child(_cmb_head)
	_cmb_box = UI.vbox([], 2)
	add_child(_cmb_box)
	# manual targets
	_man_box = UI.vbox([], 2)
	add_child(_man_box)
	_man_name = UI.line_edit(tr("Other target"))
	_man_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_man_name.text_submitted.connect(func(_t: String) -> void: _add_manual())
	_man_bonus = UI.spin(-20, 30, 1, 0)
	_man_bonus.custom_minimum_size.x = UI.s(72)
	_man_bonus.tooltip_text = tr("Save bonus")
	var add := UI.icon_button("plus", tr("Add this target"), _add_manual, 15)
	add_child(UI.hbox([_man_name, _man_bonus, add], 4))

	_note = UI.label("", "Small")
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_color_override("font_color", AppTheme.MUTED)
	add_child(_note)
	_roll_btn = UI.primary(tr("Roll saves"), "dices", _submit)
	_roll_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var raw := UI.button(tr("Only a d20"), "", func() -> void: raw_d20.emit(_payload, _mods), "Flat",
		tr("Roll one d20 against the DC without a target (the old way: add the bonus yourself)"))
	# wraps instead of widening the drawer when the captions are long (German)
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", UI.s(6))
	buttons.add_theme_constant_override("v_separation", UI.s(4))
	buttons.add_child(_roll_btn)
	buttons.add_child(raw)
	add_child(buttons)


func _small(text: String) -> Label:
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	return l

# ================================================================ data

## Fill the picker for a save link payload. mods: click modifiers {adv, dis} → every target's default mode.
func setup(payload: Dictionary, mods: Dictionary = {}) -> void:
	if _title == null:
		_build()
	_payload = payload.duplicate(true)
	_mods = mods.duplicate()
	_manual_n = 0
	_clear_rows(_man_box)
	var ab := SaveBonus.ability_key(str(payload.get("ab", "")))
	UI.option_select(_ability, ab if not ab.is_empty() else "dex")
	_dc.set_value_no_signal(clampi(int(payload.get("dc", 10)), 1, 40))
	var dl: Array = payload.get("d", []) if payload.get("d") is Array else []
	var parts := PackedStringArray()
	for f: Variant in dl:
		parts.append(str(f))
	_damage.text = " + ".join(parts)
	_half.button_pressed = bool(payload.get("h", false))
	var sub := PackedStringArray()
	for k: String in ["l", "w"]:
		if not str(payload.get(k, "")).is_empty():
			sub.append(str(payload[k]))
	_sub.text = " · ".join(sub)
	_sub.visible = not sub.is_empty()
	UI.option_set_items(_campaign, SaveTargets.campaigns(), SaveTargets.default_campaign())
	_fill_party()
	_fill_combatants()
	_update_title()
	_validate()


func _update_title() -> void:
	if _title == null:
		return
	var ab := str(UI.option_value(_ability))
	# short title (the ability is in the field right below): "Saving throw · DC 15"
	_title.text = "%s · %s %d" % [tr("Saving throw"), tr("DC"), int(_dc.value)]
	_title.tooltip_text = "%s %d · %s" % [tr("DC"), int(_dc.value), tr("%s save") % I18n.t(str(SaveBonus.ABILITY_NAMES.get(ab, "Saving throw")))]


func _mode_default() -> String:
	if bool(_mods.get("adv", false)) != bool(_mods.get("dis", false)):
		return "adv" if bool(_mods.get("adv", false)) else "dis"
	return ""


func _fill_party() -> void:
	_clear_rows(_party_box)
	var ab := str(UI.option_value(_ability))
	var in_combat := {}
	for t: Dictionary in SaveTargets.combatants(ab):
		if not str(t.get("character_id", "")).is_empty():
			in_combat[str(t["character_id"])] = true
	var cid: Variant = UI.option_value(_campaign)
	var list := SaveTargets.party(str(cid) if cid != null else "", ab)
	var shown := 0
	for t: Dictionary in list:
		if in_combat.has(str(t["character_id"])):
			continue          # listed under the combatants (with their live conditions)
		_add_row(_party_box, t, true)
		shown += 1
	for c: Control in _party_sel:
		c.visible = shown > 0
	if shown == 0:
		var msg := tr("No characters in this campaign.") if cid != null else tr("No campaign with characters yet: add characters under Players & characters, or add targets below.")
		if not in_combat.is_empty() and not list.is_empty():
			msg = tr("The whole party is listed under the combatants.")
		var l := UI.muted(msg, true)
		l.set_meta("placeholder", true)
		_party_box.add_child(l)
	_validate()


func _fill_combatants() -> void:
	_clear_rows(_cmb_box)
	var list := SaveTargets.combatants(str(UI.option_value(_ability)))
	_cmb_head.visible = not list.is_empty()
	_cmb_box.visible = not list.is_empty()
	for t: Dictionary in list:
		_add_row(_cmb_box, t, str(t["kind"]) == "pc")


func _clear_rows(box: Container) -> void:
	_rows = _rows.filter(func(r: Dictionary) -> bool: return is_instance_valid(r["check"]) and not box.is_ancestor_of(r["check"]))
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _add_row(box: Container, t: Dictionary, checked: bool) -> void:
	var name := str(t["name"])
	if bool(t.get("hidden", false)):
		name += " " + tr("(hidden)")
	var cb := UI.check(name, checked, func(_on: bool) -> void: _validate())
	cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cb.clip_text = true
	cb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var sp := UI.spin(-20, 30, 1, int(t["bonus"]))
	sp.custom_minimum_size.x = UI.s(72)
	var row := {"target": t, "check": cb, "spin": sp, "edited": false, "info": null}
	sp.value_changed.connect(func(_v: float) -> void: row["edited"] = true)
	var line := UI.hbox([cb, sp], 4)
	var col := UI.vbox([line], 0)
	var info := UI.label("", "Small")
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(info)
	row["info"] = info
	_apply_target_info(row)
	_rows.append(row)
	box.add_child(col)


## Tooltip (where the bonus comes from) + the condition note under the row.
func _apply_target_info(row: Dictionary) -> void:
	var t: Dictionary = row["target"]
	var tip := SaveBonus.explain(t["detail"]) if not (t.get("detail", {}) as Dictionary).is_empty() else tr("Typed by hand")
	(row["spin"] as Control).tooltip_text = tip
	(row["check"] as Control).tooltip_text = tip
	var info: Label = row["info"]
	var reason := str(t.get("reason", ""))
	var cond_mode := str(t.get("cond_mode", t.get("mode", "")))
	# SRD 5.2 features that change the roll itself (advantage / Evasion) — the bonus parts are in the tooltip
	var feats := PackedStringArray()
	if str(t.get("feature_mode", "")) == "adv":
		for f: Variant in t.get("features", []):
			if str(f) in ["Danger Sense", "Gnomish Cunning"]:
				feats.append(tr("%s: advantage") % I18n.t(str(f)))
	if bool(t.get("evasion", false)):
		feats.append(tr("Evasion: no damage on a success, half on a failure"))
	var exh := int(t.get("exhaustion", 0))
	if exh > 0:
		var e_txt := tr("Exhaustion %d: %d on the save (included)") % [exh, int(t.get("penalty", -2 * exh))]
		if bool(t.get("exhaustion_assumed", false)):
			e_txt += " · " + tr("level 1 assumed – change the bonus for higher levels")
		feats.append(e_txt)
	if bool(t.get("auto_fail", false)):
		info.text = tr("%s: fails Strength and Dexterity saves automatically") % I18n.t(reason)
		info.add_theme_color_override("font_color", AppTheme.DANGER)
	elif cond_mode == "dis":
		info.text = tr("%s: disadvantage on Dexterity saves") % I18n.t(reason)
		if not feats.is_empty():
			info.text += " · " + " · ".join(feats)
			if str(t.get("feature_mode", "")) == "adv":
				info.text += " " + tr("(they cancel out)")
		info.add_theme_color_override("font_color", AppTheme.WARNING)
	elif not feats.is_empty():
		info.text = " · ".join(feats)
		info.add_theme_color_override("font_color", AppTheme.WARNING if exh > 0 else AppTheme.SUCCESS)
	elif str((t.get("detail", {}) as Dictionary).get("source", "")) == "unknown" and str(t.get("kind", "")) != "manual":
		info.text = tr("No ability scores known: enter the bonus by hand")
		info.add_theme_color_override("font_color", AppTheme.MUTED)
	else:
		info.text = ""
	info.visible = not info.text.is_empty()


## The ability changed: recompute every row that the GM did not edit (and its conditions).
func _refresh_bonuses() -> void:
	var ab := str(UI.option_value(_ability))
	for row: Dictionary in _rows:
		var t: Dictionary = row["target"]
		var fresh := {}
		match str(t.get("kind", "")):
			"manual":
				continue
			_:
				if str(t["id"]).begins_with("cmb:"):
					for c: Dictionary in SaveTargets.combatants(ab):
						if c["id"] == t["id"]:
							fresh = c
				elif str(t["id"]).begins_with("char:"):
					var camps := get_node_or_null("/root/Campaigns")
					var ch: Variant = camps.call("get_character", str(t["character_id"])) if camps != null else {}
					if ch is Dictionary and not (ch as Dictionary).is_empty():
						fresh = SaveTargets.for_character(ch, ab)
		if fresh.is_empty():
			continue
		row["target"] = fresh
		if not bool(row["edited"]):
			(row["spin"] as SpinBox).set_value_no_signal(int(fresh["bonus"]))
		_apply_target_info(row)
	_update_title()


func _check_all(box: Container, on: bool) -> void:
	for row: Dictionary in _rows:
		if is_instance_valid(row["check"]) and box.is_ancestor_of(row["check"]):
			(row["check"] as CheckBox).button_pressed = on
	_validate()


func _add_manual() -> void:
	var t := SaveTargets.manual(_man_name.text, int(_man_bonus.value), _manual_n)
	_manual_n += 1
	_add_row(_man_box, t, true)
	_man_name.text = ""
	_man_bonus.set_value_no_signal(0)
	_validate()


## Selected targets with the bonus as shown (edited values win).
func selected_targets() -> Array:
	var out: Array = []
	var dflt := _mode_default()
	for row: Dictionary in _rows:
		if not is_instance_valid(row["check"]) or not (row["check"] as CheckBox).button_pressed:
			continue
		var t: Dictionary = (row["target"] as Dictionary).duplicate()
		t["bonus"] = int((row["spin"] as SpinBox).value)
		t.erase("detail")
		# ⇧ / ⌥ on the link: one more source of advantage / disadvantage. Every source stays separate
		# (mode, cond_mode, feature_mode, click_mode) so that any adv + any dis cancel exactly once (SRD 5.2)
		if not dflt.is_empty():
			t["click_mode"] = dflt
			t["mode"] = DiceEngine.save_mode(t)
		out.append(t)
	return out


func _validate() -> void:
	if _roll_btn == null:
		return
	var n := selected_targets().size()
	var f := _damage.text.strip_edges()
	var err := DiceEngine.validate(f) if not f.is_empty() else ""
	_roll_btn.disabled = n == 0 or not err.is_empty()
	_roll_btn.text = tr("Roll %d saves") % n if n != 1 else tr("Roll 1 save")
	if not err.is_empty():
		_note.text = err
		_note.add_theme_color_override("font_color", AppTheme.DANGER)
	elif n == 0:
		_note.text = tr("Select who makes the save.")
		_note.add_theme_color_override("font_color", AppTheme.MUTED)
	else:
		var vis := tr("Public: the results appear on the player display") if DiceTray.default_visibility() == "public" else tr("GM only: the results stay hidden")
		_note.text = vis
		_note.add_theme_color_override("font_color", AppTheme.MUTED)


func _submit() -> void:
	var targets := selected_targets()
	if targets.is_empty():
		return
	var opts := {"label": str(_payload.get("l", "")), "who": str(_payload.get("w", "")), "payload": _payload,
		"damage": _damage.text.strip_edges(), "half": _half.button_pressed}
	submitted.emit(int(_dc.value), str(UI.option_value(_ability)), targets, opts)
