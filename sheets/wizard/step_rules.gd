class_name StepRules
extends WizardStep
## Creation step 1 "Regelwerk & Bogen" (design 5.7): rules (5E 2024 / 2014 / an installed package rule set; default from
## the campaign's system, else the setting), sheet template, rules helper on/off, start level 1–20 and the name.
## Without the chosen rules package: the install offer (SheetRulesOffer) and "Create freely (without rules helper)" –
## then only the name, the template and the empty sheet remain.
##
## Values: name, rules, template, helper (bool), level (1..20), free (bool).


func _init() -> void:
	id = "rules"


func title() -> String:
	return I18n.t("Rules & sheet")


func _cw() -> WizardCreate:
	return wiz as WizardCreate


## The chosen rules id.
func rules_id() -> String:
	return str(values.get("rules", _cw().default_rules()))


## The chosen template id (default: the template for new characters of the rules).
func template_id() -> String:
	var t := str(values.get("template", ""))
	if t.is_empty() or SheetTemplates.get_template(t) == null:
		t = SheetTemplates.for_rules(rules_id())
	return t


func helper() -> bool:
	return bool(values.get("helper", App.get_setting("sheet_helper_default", true))) and not is_free()


func start_level() -> int:
	return clampi(Store.i(values.get("level", 1), 1), 1, 20) if not is_free() else 1


## Free creation: chosen explicitly, and only while the rules package is not installed.
func is_free() -> bool:
	return bool(values.get("free", false)) and not RuleSets.is_installed(rules_id())


func char_name() -> String:
	return str(values.get("name", "")).strip_edges()


func set_value(key: String, v: Variant) -> bool:
	if key == "rules" and str(v) != rules_id():
		values.erase("template")
	values[key] = v
	return key != "name"


func apply(_before: Dictionary) -> Dictionary:
	var cw := _cw()
	var nm := char_name() if not char_name().is_empty() else I18n.t("New character")
	var doc := CharBuild.new_doc(nm, rules_id(), template_id(), helper())
	doc["id"] = cw.char_id
	var pid := str(cw.opts.get("player_id", ""))
	if not pid.is_empty():
		doc["player_id"] = pid
	return {"ok": true, "doc": doc, "errors": []}


func validate(_before: Dictionary, _after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if char_name().is_empty():
		out.append(I18n.t("Enter a name."))
	if not is_free() and not RuleSets.is_installed(rules_id()):
		out.append(I18n.t("Install the rules package or create the character freely."))
	return out


func build(box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	var name_edit := UI.line_edit(I18n.t("Character name"), str(values.get("name", "")), func(t: String) -> void:
		wiz.set_step_value(id, "name", t))
	name_edit.name = "Name"
	box.add_child(UI.form_row(I18n.t("Name"), name_edit))
	var items: Array = []
	for rid: String in _cw().rules_choices():
		items.append([RuleSets.known_title(rid) + ("" if RuleSets.is_installed(rid) else "  (" + I18n.t("not installed") + ")"), rid])
	var ro := UI.option(items, rules_id(), func(v: Variant) -> void: wiz.set_step_value(id, "rules", str(v)))
	ro.name = "Rules"
	box.add_child(UI.form_row(I18n.t("Rules"), ro))
	var t_items: Array = []
	var rid2 := rules_id()
	for t: Dictionary in SheetTemplates.list("*"):
		if str(t["rules"]) == rid2 or str(t["rules"]).is_empty():
			t_items.append([str(t["title"]), str(t["id"])])
	var to := UI.option(t_items, template_id(), func(v: Variant) -> void: wiz.set_step_value(id, "template", str(v)))
	to.name = "Template"
	box.add_child(UI.form_row(I18n.t("Sheet template"), to))
	if not RuleSets.is_installed(rid2):
		var offer := SheetRulesOffer.make(rid2)
		offer.installed.connect(func(_rid: String) -> void:
			values.erase("free")
			wiz.invalidate(0)
			wiz.refresh_ui())
		box.add_child(offer)
		var fr := UI.check(I18n.t("Create freely (without rules helper)"), is_free(), func(on: bool) -> void:
			wiz.set_step_value(id, "free", on))
		fr.name = "Free"
		box.add_child(fr)
		if is_free():
			box.add_child(UI.muted(I18n.t("A free sheet: you fill in every value yourself. You can switch the rules helper on later, once the rules package is installed."), true))
		return
	var hl := UI.check(I18n.t("Rules helper"), helper(), func(on: bool) -> void: wiz.set_step_value(id, "helper", on))
	hl.name = "Helper"
	hl.tooltip_text = I18n.t("On: every choice is checked strictly against the rules. Off: the assistant only fills in suggestions.")
	box.add_child(hl)
	var lv := UI.spin(1, 20, 1, start_level(), func(v: float) -> void: wiz.set_step_value(id, "level", int(v)))
	lv.name = "Level"
	box.add_child(UI.form_row(I18n.t("Start level"), lv))
	if start_level() > 1:
		var later := I18n.t("Level 2 is added after the first level, with its hit points and choices.") if start_level() == 2 \
			else I18n.t("Levels 2 to %d are added one by one after the first level, each with its hit points and choices.") % start_level()
		box.add_child(UI.muted(later, true))
