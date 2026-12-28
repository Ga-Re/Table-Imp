class_name StepSpecies
extends WizardStep
## Creation step "Spezies" (2024) / "Volk + Untervolk" (2014) (design 5.7 step 4): the species, its lineage / legacy /
## ancestry (2024: Elf Drow / High Elf / Wood Elf, Gnome Forest / Rock, Tiefling, Dragonborn, Goliath; 2014: subraces),
## the size where there is a choice (Human, Tiefling), and the species' own choices (Keen Senses, Skillful, the
## spellcasting ability of lineage spells …).
##
## Values: ref, lineage, size, "choice:<id>".


func _init() -> void:
	id = "species"


func title() -> String:
	var rs := wiz.rules()
	return I18n.t("Race") if rs != null and rs.edition == "2014" else I18n.t("Species")


func applies(_before: Dictionary) -> bool:
	return wiz.rules() != null


func ref() -> String:
	return str(values.get("ref", ""))


func mine(cp: Dictionary) -> bool:
	var cid := str(cp.get("id", ""))
	return cid.begins_with("species:") or cid.begins_with("lineage:")


func set_value(key: String, v: Variant) -> bool:
	if key == "ref" and str(v) != ref():
		for k: Variant in values.keys():
			if str(k).begins_with("choice:") or str(k) in ["lineage", "size"]:
				values.erase(k)
	values[key] = v
	return true


func lineages() -> PackedStringArray:
	var rs := wiz.rules()
	return rs.lineages_of(ref()) if rs != null and not ref().is_empty() else PackedStringArray()


func sizes() -> Array:
	var rs := wiz.rules()
	if rs == null or ref().is_empty():
		return []
	var s: Variant = rs.species(ref()).get("size", [])
	return s if s is Array else []


func apply(before: Dictionary) -> Dictionary:
	if ref().is_empty():
		return {"ok": true, "doc": before, "errors": []}
	var a := {"ref": ref()}
	if not str(values.get("lineage", "")).is_empty():
		a["lineage"] = str(values["lineage"])
	if not str(values.get("size", "")).is_empty():
		a["size"] = str(values["size"])
	var r := wiz.build_action(before, "set_species", a)
	var errs: Array[String] = r["errors"]
	var c := StepChoices.apply_choices(wiz, r["doc"], values, mine)
	errs.append_array(c["errors"])
	return {"ok": true, "doc": c["doc"], "errors": errs}


func validate(_before: Dictionary, after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not wiz.strict(after):
		return out
	if ref().is_empty():
		out.append(I18n.t("Choose a species.") if wiz.rules().edition == "2024" else I18n.t("Choose a race."))
		return out
	if not lineages().is_empty() and str(values.get("lineage", "")).is_empty():
		out.append(I18n.t("Choose a lineage.") if wiz.rules().edition == "2024" else I18n.t("Choose a subrace."))
	if sizes().size() > 1 and str(values.get("size", "")).is_empty():
		out.append(I18n.t("Choose a size."))
	out.append_array(StepChoices.missing(wiz, after, mine))
	return out


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	var rs := wiz.rules()
	var flow := UI.flow([], 6)
	flow.name = "SpeciesList"
	for s: String in WorldPrefs.allowed(wiz.campaign(), "species", rs.species_list(), ref()):
		var chip := UI.chip(wiz.name_of("species", s), s == ref(), func(_on: bool) -> void: wiz.set_step_value(id, "ref", s))
		chip.name = "Sp_" + s
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		flow.add_child(chip)
	box.add_child(flow)
	if ref().is_empty():
		return
	var sd := rs.species(ref())
	var cid := wiz.campaign()
	var lines := PackedStringArray()
	lines.append(I18n.t("Speed %s") % CampaignUnits.feet(cid, float(Store.i(sd.get("speed", 30), 30))))
	if Store.i(sd.get("darkvision", 0)) > 0:
		lines.append(I18n.t("Darkvision %s") % CampaignUnits.feet(cid, float(Store.i(sd["darkvision"]))))
	var tr_names := PackedStringArray()
	for t: Variant in sd.get("traits", []):
		tr_names.append(wiz.name_of("feature", str(t)))
	if not tr_names.is_empty():
		lines.append(I18n.t("Traits: %s") % ", ".join(tr_names))
	box.add_child(WizardSteps.text("\n".join(lines), "Muted"))
	var lins := lineages()
	if not lins.is_empty():
		var items: Array = [[I18n.t("(choose)"), ""]]
		for l: String in lins:
			items.append([wiz.name_of("lineage", l), l])
		var o := UI.option(items, str(values.get("lineage", "")), func(v: Variant) -> void: wiz.set_step_value(id, "lineage", str(v)))
		o.name = "Lineage"
		var lbl := RuleSet.localized(sd.get("lineage_label", ""), I18n.t("Lineage") if rs.edition == "2024" else I18n.t("Subrace"))
		var row := UI.form_row(lbl, o)
		box.add_child(row)
	var sz := sizes()
	if sz.size() > 1:
		var items2: Array = [[I18n.t("(choose)"), ""]]
		for s2: Variant in sz:
			items2.append([rs.name_of("size", str(s2)), str(s2)])
		var o2 := UI.option(items2, str(values.get("size", "")), func(v: Variant) -> void: wiz.set_step_value(id, "size", str(v)))
		o2.name = "Size"
		box.add_child(UI.form_row(I18n.t("Size"), o2))
	StepChoices.add_forms(box, self, before, after, mine)
