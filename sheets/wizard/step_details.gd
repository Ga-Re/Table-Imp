class_name StepDetails
extends WizardStep
## Creation step "Details" (design 5.7 step 10): alignment, appearance, personality, ideals, bonds, flaws, backstory and
## portrait / token from the library (AssetPicker, as on the sheet). User data – never translated.
##
## Values: alignment, "text:<key>", portrait_asset, token_asset.

const ALIGNMENTS := preload("res://sheets/stats/w_alignment.gd").ALIGNMENTS
## Text fields of sheet.text with their English labels.
const TEXTS := [["appearance", "Appearance##sheet"], ["personality", "Personality"], ["ideals", "Ideals"], ["bonds", "Bonds"],
	["flaws", "Flaws"], ["backstory", "Backstory"]]


func _init() -> void:
	id = "details"


func title() -> String:
	return I18n.t("Details")


func set_value(key: String, v: Variant) -> bool:
	values[key] = v
	return not key.begins_with("text:")


func apply(before: Dictionary) -> Dictionary:
	var doc: Dictionary = before.duplicate(true)
	if values.has("alignment"):
		doc["alignment"] = str(values["alignment"])
	if not str(values.get("deity", "")).is_empty():
		doc["deity"] = str(values["deity"])
	for k: String in ["portrait_asset", "token_asset"]:
		if values.has(k):
			doc[k] = str(values[k])
	var sh: Dictionary = doc.get("sheet") if doc.get("sheet") is Dictionary else {}
	if not sh.is_empty():
		if not (sh.get("text") is Dictionary):
			sh["text"] = {}
		for k2: Variant in values:
			if str(k2).begins_with("text:"):
				sh["text"][str(k2).substr(5)] = str(values[k2])
	return {"ok": true, "doc": doc, "errors": []}


func build(box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	var items: Array = [[I18n.t("(none)"), ""]]
	for a: String in ALIGNMENTS:
		items.append([I18n.t(a), I18n.t(a)])
	var al := UI.option(items, str(values.get("alignment", "")), func(v: Variant) -> void: wiz.set_step_value(id, "alignment", str(v)))
	al.name = "Alignment"
	box.add_child(UI.form_row(I18n.t("Alignment"), al))
	var wid := WorldGods.world_of(wiz.doc) if "doc" in wiz and wiz.doc is Dictionary else ""
	if wid.is_empty():
		wid = WorldContext.world_id()
	if not WorldGods.list(wid).is_empty():
		var god := UI.option(WorldGods.choices(wid, str(values.get("deity", ""))), str(values.get("deity", "")), func(v: Variant) -> void: wiz.set_step_value(id, "deity", str(v)))
		god.name = "Deity"
		god.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(I18n.t("Deity"), god))
	for pair: Array in TEXTS:
		var key: String = pair[0]
		var te := UI.text_edit(str(values.get("text:" + key, "")), "", 54.0, func(t: String) -> void: wiz.set_step_value(id, "text:" + key, t))
		te.name = "Text_" + key
		box.add_child(UI.vbox([UI.label(I18n.t(str(pair[1]))), te], 2))
	var row := UI.hbox([], 8)
	for pk: Array in [["portrait_asset", "Choose portrait", "portrait"], ["token_asset", "Choose token", "token"]]:
		var key2: String = pk[0]
		var cur := str(values.get(key2, ""))
		var chosen := func(item: Dictionary) -> void:
			if item.has("id") and is_instance_valid(wiz):
				wiz.set_step_value(id, key2, str(item["id"]))
		var filter := {"kind": "image", "category": str(pk[2])}
		var b := UI.button(I18n.t(str(pk[1])) + (" ✓" if not cur.is_empty() else ""), "image", func() -> void:
			AssetPicker.pick(box, filter, chosen, I18n.t(str(pk[1]))))
		AssetPicker.drop_on(b, filter, chosen)
		b.name = "Pick_" + key2
		row.add_child(b)
	box.add_child(row)
