class_name StepBackground
extends WizardStep
## Creation step "Hintergrund" (design 5.7 step 3; 2024 before the species, 2014 after the race): skills, tool and origin
## feat preview; 2024 ability increases +2/+1 or +1/+1/+1 among the background's three abilities; the background's own
## choices (tool, languages) and the choices of its origin feat (Magic Initiate list, cantrips, spell, ability).
##
## Values: ref, asi ({ability: n}), "choice:<id>".


func _init() -> void:
	id = "background"


func title() -> String:
	return I18n.t("Background")


func applies(_before: Dictionary) -> bool:
	return wiz.rules() != null


func ref() -> String:
	return str(values.get("ref", ""))


func mine(cp: Dictionary) -> bool:
	var cid := str(cp.get("id", ""))
	return cid.begins_with("background:") or cid.begins_with("feat:")


func set_value(key: String, v: Variant) -> bool:
	if key == "ref" and str(v) != ref():
		for k: Variant in values.keys():
			if str(k).begins_with("choice:") or str(k) == "asi":
				values.erase(k)
	values[key] = v
	if key == "ref":
		values["asi"] = suggest_asi()
	return true


## +2 / +1 for the class's primary ability (and Constitution) when the background offers them.
func suggest_asi() -> Dictionary:
	var rs := wiz.rules()
	if rs == null or rs.edition != "2024":
		return {}
	var bd := rs.background(ref())
	var allowed: Array = bd.get("abilities", []) if bd.get("abilities") is Array else []
	if allowed.size() < 2:
		return {}
	var order: Array = []
	var cls := _class_of(wiz.doc_before(wiz.index_of(id)))
	for a: Variant in rs.klass(cls).get("primary", []):
		if str(a) in allowed and not str(a) in order:
			order.append(str(a))
	for a: String in ["con", "dex", "str", "wis", "int", "cha"]:
		if a in allowed and not a in order:
			order.append(a)
	return {order[0]: 2, order[1]: 1}


static func _class_of(doc: Dictionary) -> String:
	var lv := CharCalc.class_levels(doc)
	return str(lv.keys()[0]) if not lv.is_empty() else ""


func apply(before: Dictionary) -> Dictionary:
	if ref().is_empty():
		return {"ok": true, "doc": before, "errors": []}
	var a := {"ref": ref()}
	if values.get("asi") is Dictionary and wiz.rules().edition == "2024":
		a["asi"] = values["asi"]
	var r := wiz.build_action(before, "set_background", a)
	var errs: Array[String] = r["errors"]
	var c := StepChoices.apply_choices(wiz, r["doc"], values, mine)
	errs.append_array(c["errors"])
	return {"ok": true, "doc": c["doc"], "errors": errs}


func validate(_before: Dictionary, after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var strict_on := wiz.strict(after)
	if ref().is_empty():
		if strict_on:
			out.append(I18n.t("Choose a background."))
		return out
	var rs := wiz.rules()
	if rs.edition == "2024" and strict_on:
		var asi: Dictionary = values.get("asi", {}) if values.get("asi") is Dictionary else {}
		if not CharValidate.background_asi_ok(asi, rs.background(ref()), false):
			out.append(I18n.t("Increase one ability by 2 and another by 1, or three abilities by 1 – only among the background's abilities."))
	out.append_array(StepChoices.missing(wiz, after, mine))
	return out


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	var rs := wiz.rules()
	var flow := UI.flow([], 6)
	flow.name = "Backgrounds"
	for b: String in rs.backgrounds():
		var chip := UI.chip(wiz.name_of("background", b), b == ref(), func(_on: bool) -> void: wiz.set_step_value(id, "ref", b))
		chip.name = "Bg_" + b
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		flow.add_child(chip)
	box.add_child(flow)
	if ref().is_empty():
		return
	var bd := rs.background(ref())
	var lines := PackedStringArray()
	var sk := PackedStringArray()
	for s: Variant in bd.get("skills", []):
		sk.append(wiz.name_of("skill", str(s)))
	if not sk.is_empty():
		lines.append(I18n.t("Skills: %s") % ", ".join(sk))
	var tl := PackedStringArray()
	for t: Variant in bd.get("tools", []):
		tl.append(wiz.name_of("tool", str(t)))
	if not tl.is_empty():
		lines.append(I18n.t("Tools: %s") % ", ".join(tl))
	var feat := rs.adapter.origin_feat(after, rs)
	if not feat.is_empty():
		lines.append(I18n.t("Origin feat: %s") % wiz.name_of("feat", feat))
	box.add_child(WizardSteps.text("\n".join(lines), "Muted"))
	if rs.edition == "2024":
		box.add_child(_asi_form(rs, bd))
	StepChoices.add_forms(box, self, before, after, mine)


func _asi_form(rs: RuleSet, bd: Dictionary) -> Control:
	var allowed: Array = bd.get("abilities", []) if bd.get("abilities") is Array else []
	var asi: Dictionary = values.get("asi", {}) if values.get("asi") is Dictionary else {}
	var three := asi.size() == 3
	var mode := UI.option([[I18n.t("+2 and +1"), "21"], [I18n.t("+1 to all three"), "111"]], "111" if three else "21", func(v: Variant) -> void:
		if str(v) == "111":
			var d := {}
			for a: Variant in allowed:
				d[str(a)] = 1
			wiz.set_step_value(id, "asi", d)
		else:
			wiz.set_step_value(id, "asi", suggest_asi()))
	mode.name = "AsiMode"
	var box := UI.vbox([UI.form_row(I18n.t("Increase"), mode)], 4)
	if not three:
		var two := ""
		var one := ""
		for a: Variant in asi:
			if Store.i(asi[a]) == 2:
				two = str(a)
			elif Store.i(asi[a]) == 1:
				one = str(a)
		var items: Array = []
		for a: Variant in allowed:
			items.append([CharValidate.ability_label(str(a)), str(a)])
		var o2 := UI.option(items, two, func(v: Variant) -> void:
			var d := {str(v): 2}
			if not one.is_empty() and one != str(v):
				d[one] = 1
			elif one == str(v) and not two.is_empty():
				d[two] = 1
			wiz.set_step_value(id, "asi", d))
		o2.name = "Plus2"
		var o1 := UI.option(items, one, func(v: Variant) -> void:
			var d := {str(v): 1}
			if not two.is_empty() and two != str(v):
				d[two] = 2
			elif two == str(v) and not one.is_empty():
				d[one] = 2
			wiz.set_step_value(id, "asi", d))
		o1.name = "Plus1"
		box.add_child(UI.hbox([UI.label("+2"), o2, UI.label("+1"), o1], 8))
	if rs == null:
		return box
	return WizardSteps.group(I18n.t("Ability score increases"), box)
