class_name StepSummary
extends WizardStep
## The last page of both assistants "Übersicht" (design 5.7 step 12 / level-up step 6): the derived summary as sheet
## widgets in the "preview" place (SheetWidgets.make on a read-only preview session of the draft) and the issues list.
## Level-up: hit points before → after and the class line.

## Widgets of the summary (template whitelist names).
const WIDGETS: Array[String] = ["combat_strip", "ability_block", "attacks", "spell_list"]


func _init(p_id: String = "summary") -> void:
	id = p_id


func title() -> String:
	return I18n.t("Summary")


## A closed (read-only) session on a copy of a draft, for preview widgets: derived and projected, never saved, never
## registered as the character's live session.
static func preview_session(doc: Dictionary) -> SheetSession:
	var s := SheetSession.new()
	s.id = str(doc.get("id", ""))
	s.doc = doc.duplicate(true)
	s._ws = App.workspace
	s._load_refs()
	s._derive(false)
	s.close()
	return s


## Issues of the draft worth showing (errors, warnings, open choices; no deviations).
func issues(after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if wiz.rules() == null:
		return out
	for i: Variant in wiz.derive(after).get("issues", []):
		var iss: Dictionary = i
		if str(iss.get("sev", "")) in ["error", "warn"]:
			out.append(CharValidate.text(iss))
	return out


func build(box: VBoxContainer, _before: Dictionary, after: Dictionary) -> void:
	var lines := PackedStringArray()
	var nm := str(after.get("name", ""))
	var d := wiz.derive(after)
	var cls_text := str(d.get("class_text", "")) if d.get("class_text") != null else ""      # free derive: null, not "<null>"
	lines.append(nm + ("  ·  " + cls_text if not cls_text.is_empty() else ""))
	if wiz is WizardLevel:
		var db := wiz.derive((wiz as WizardLevel).base)
		lines.append(I18n.t("Hit point maximum: %d → %d") % [int(_d(db.get("hp_max")).get("value", 0)), int(_d(d.get("hp_max")).get("value", 0))])
	box.add_child(WizardSteps.text("\n".join(lines), "H3"))
	var s := preview_session(after)
	for w: String in WIDGETS:
		if w == "spell_list" and (d.get("spellcasting", []) as Array).is_empty():
			continue
		if w == "attacks" and (d.get("attacks", []) as Array).is_empty():
			continue
		var wd := SheetWidgets.make(w, {"w": w}, s, "preview")
		wd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(wd)
	var iss := issues(after)
	if not iss.is_empty():
		var col := UI.vbox([], 2)
		col.name = "Issues"
		for t: String in iss:
			col.add_child(WizardSteps.text("• " + t, "Muted"))
		box.add_child(WizardSteps.group(I18n.t("Notes from the rules helper"), col))


static func _d(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
