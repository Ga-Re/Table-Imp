class_name StepClass
extends WizardStep
## Creation step 2 "Klasse" (design 5.7): a card per class of the rule set with hit die, primary ability, saving throws,
## armor and weapon training and a short text from the compendium. The subclass is asked here only when the class gets it
## at level 1 (2014 Cleric, Sorcerer, Warlock); otherwise the level pass of its subclass level asks for it.
##
## Values: class, subclass. Applies the first level (CharBuild.add_level).


func _init() -> void:
	id = "class"


func title() -> String:
	return I18n.t("Class")


func applies(_before: Dictionary) -> bool:
	return wiz.rules() != null


func cls() -> String:
	return str(values.get("class", ""))


## The class gets its subclass at level 1.
func subclass_now() -> bool:
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return false
	return Store.i(rs.klass(cls()).get("subclass_level", 3), 3) <= 1 and not rs.subclasses_of(cls()).is_empty()


func set_value(key: String, v: Variant) -> bool:
	if key == "class" and str(v) != cls():
		values.erase("subclass")
	values[key] = v
	return true


func apply(before: Dictionary) -> Dictionary:
	if cls().is_empty():
		return {"ok": true, "doc": before, "errors": []}
	var a := {"class": cls()}
	if subclass_now() and not str(values.get("subclass", "")).is_empty():
		a["subclass"] = str(values["subclass"])
	var r := wiz.build_action(before, "add_level", a)
	return {"ok": true, "doc": r["doc"], "errors": r["errors"]}


func validate(_before: Dictionary, after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if cls().is_empty():
		out.append(I18n.t("Choose a class."))
	elif subclass_now() and wiz.strict(after) and str(values.get("subclass", "")).is_empty():
		out.append(I18n.t("Choose a subclass."))
	return out


func build(box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	var rs := wiz.rules()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.name = "Classes"
	grid.add_theme_constant_override("h_separation", UI.s(8))
	grid.add_theme_constant_override("v_separation", UI.s(8))
	for c: String in WorldPrefs.allowed(wiz.campaign(), "class", rs.classes(), cls()):
		grid.add_child(_card(rs, c))
	box.add_child(grid)
	if subclass_now():
		var items: Array = [[I18n.t("(choose)"), ""]]
		for sc: String in rs.subclasses_of(cls()):
			items.append([wiz.name_of("subclass", sc), sc])
		var o := UI.option(items, str(values.get("subclass", "")), func(v: Variant) -> void: wiz.set_step_value(id, "subclass", str(v)))
		o.name = "Subclass"
		box.add_child(UI.form_row(I18n.t("Subclass"), o))


func _card(rs: RuleSet, c: String) -> Control:
	var k := rs.klass(c)
	var lines := PackedStringArray()
	lines.append(I18n.t("Hit die d%d") % Store.i(k.get("hd", 8), 8))
	var prim := PackedStringArray()
	for a: Variant in k.get("primary", []):
		prim.append(CharValidate.ability_label(str(a)))
	if not prim.is_empty():
		lines.append(I18n.t("Primary: %s") % " / ".join(prim))
	var sv := PackedStringArray()
	for a: Variant in k.get("saves", []):
		sv.append(CharValidate.ability_label(str(a)))
	lines.append(I18n.t("Saves: %s") % ", ".join(sv))
	var training := PackedStringArray()
	for a: Variant in k.get("armor", []):
		training.append(rs.name_of("armor_cat", str(a)))
	for wv: Variant in k.get("weapons", []):
		training.append(rs.name_of("weapon_cat", str(wv)))
	if not training.is_empty():
		lines.append(I18n.t("Training: %s") % ", ".join(training))
	var pick := UI.chip(wiz.name_of("class", c), c == cls(), func(_on: bool) -> void: wiz.set_step_value(id, "class", c))
	pick.name = "Class_" + c
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var body := UI.vbox([pick, WizardSteps.text("\n".join(lines), "Muted")], 4)
	var short := TermLinker.first_paragraph(RulesRefs.entry_md(rs.system, "class", c), 160)
	if not short.is_empty():
		body.add_child(WizardSteps.text(short))
	var card := UI.panel(UI.margin(body, 8))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return card
