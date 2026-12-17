class_name StepOffer
extends WizardStep
## The level-up assistant without the character's rules package (design 3.6, 5.7): the install offer (SheetRulesOffer).
## Once installed, the assistant shows its real pages.


func _init() -> void:
	id = "offer"


func title() -> String:
	return I18n.t("Rules package")


func rules_id() -> String:
	var wl := wiz as WizardLevel
	if wl == null:
		return ""
	return str(CharCalc.sheet_of(wl.base).get("rules", ""))


func validate(_before: Dictionary, _after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	out.append(I18n.t("Install the rules package first."))
	return out


func build(box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	var rid := rules_id()
	if rid.is_empty():
		box.add_child(UI.muted(I18n.t("This character has no rules (free sheet). Change the level on the sheet."), true))
		return
	var offer := SheetRulesOffer.make(rid)
	offer.installed.connect(func(_r: String) -> void:
		var wl := wiz as WizardLevel
		if wl != null:
			wl.restart.call_deferred())
	box.add_child(offer)
