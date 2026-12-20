class_name CompOwnEditor
extends RefCounted
## The dialog for an own compendium entry (Compendium.own_save): name, rules system, summary, the facts of its type and
## the text (Markdown). One form for every type of Compendium.OWN_TYPES, driven by FIELDS.
##
##   CompOwnEditor.open(owner, type, entry := {}, system := "", on_saved := Callable()) -> AcceptDialog
##     entry {} = a new one; on_saved.call(id) after "Save".
##   CompOwnEditor.collect(type, values) -> data      (pure: the entry's data from the form values; tests)

## type -> [[data key, English label, kind, extra]]; kind: "text" | "int" (extra [min, max]) | "bool" | "option" (extra
## [[English label, value], …]).
const FIELDS := {
	"spell": [["level", "Level##spell field", "int", [0, 9]], ["school", "School", "text", []], ["casting_time", "Casting time", "text", []],
		["range", "Range##spell", "text", []], ["components", "Components", "text", []], ["duration", "Duration##spell", "text", []],
		["concentration", "Concentration", "bool", []], ["ritual", "Ritual", "bool", []], ["classes", "Classes", "text", []]],
	"item": [["category", "Category", "text", []], ["cost", "Cost", "text", []], ["weight", "Weight", "text", []],
		["damage", "Damage", "text", []], ["properties", "Properties", "text", []]],
	"magic_item": [["category", "Category", "text", []],
		["rarity", "Rarity", "option", [["–", ""], ["Common", "common"], ["Uncommon", "uncommon"], ["Rare", "rare"], ["Very rare", "very rare"], ["Legendary", "legendary"], ["Artifact", "artifact"]]],
		["attunement", "Requires attunement", "bool", []]],
	"species": [["creature_type", "Creature type", "text", []], ["size", "Size", "text", []], ["speed", "Speed", "text", []]],
	"class": [["hit_die", "Hit die", "text", []], ["primary_abilities", "Primary abilities", "text", []], ["saving_throws", "Saving throws", "text", []],
		["caster_type", "Spellcasting", "text", []]],
	"subclass": [["subclass_of", "Class", "text", []]],
	"feat": [["category", "Category", "text", []], ["prerequisite", "Prerequisite", "text", []]],
	"background": [["ability_scores", "Ability scores", "text", []], ["feat", "Feat", "text", []], ["skills", "Skills", "text", []], ["tools", "Tools", "text", []]],
	"rule": [],
}
const LABEL_W := 130.0


static func open(owner: Node, type: String, entry: Dictionary = {}, system := "", on_saved: Callable = Callable()) -> AcceptDialog:
	var is_new := entry.is_empty()
	var data: Dictionary = entry["data"] if entry.get("data") is Dictionary else {}
	var name_edit := UI.line_edit(I18n.t("Name"), str(entry.get("name", "")))
	name_edit.name = "Name"
	name_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sys_items: Array = [[I18n.t("No system"), ""]]
	for s in Compendium.systems():
		if not str(s["key"]).is_empty():
			sys_items.append([str(s["label"]), str(s["key"])])
	var sys_value := str(entry.get("system", system))
	if not sys_items.any(func(i: Array) -> bool: return str(i[1]) == sys_value):
		sys_items.append([Compendium.system_label(sys_value), sys_value])
	var sys_opt := UI.option(sys_items, sys_value)
	sys_opt.name = "System"
	var summary := UI.line_edit(I18n.t("One line for lists and hover cards"), str(entry.get("summary", "")))
	summary.name = "Summary"
	summary.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var form := UI.vbox([UI.form_row(I18n.t("Name"), name_edit, LABEL_W), UI.form_row(I18n.t("Rules system"), sys_opt, LABEL_W),
		UI.form_row(I18n.t("Summary"), summary, LABEL_W)], 8)
	var inputs := {}
	for f: Array in FIELDS.get(type, []):
		var key := str(f[0])
		var c: Control
		match str(f[2]):
			"int":
				c = UI.spin(float(f[3][0]), float(f[3][1]), 1.0, float(int(data.get(key, 0))))
			"bool":
				c = UI.check("", bool(data.get(key, false)))
			"option":
				var items: Array = []
				for it: Array in f[3]:
					items.append([I18n.t(str(it[0])), it[1]])
				c = UI.option(items, str(data.get(key, "")).to_lower())
			_:
				var v: Variant = data.get(key, "")
				var le := UI.line_edit("", ", ".join(PackedStringArray(v)) if v is Array else str(v))
				le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				c = le
		c.name = "F_" + key
		inputs[key] = c
		form.add_child(UI.form_row(I18n.t(str(f[1])), c, LABEL_W))
	var body := UI.text_edit(str(entry.get("body_md", "")), I18n.t("Text (Markdown)"), 180.0)
	body.name = "Body"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	form.add_child(body)
	var title := (I18n.t("New own entry: %s") if is_new else I18n.t("Edit own entry: %s")) % Compendium.type_label(type)
	var d := UI.dialog(owner, title, form, func() -> void:
		var values := {}
		for key: String in inputs:
			values[key] = _value(inputs[key])
		var id := Compendium.own_save({"id": str(entry.get("id", "")), "type": type, "name": name_edit.text, "system": str(UI.option_value(sys_opt)),
			"summary": summary.text, "data": collect(type, values, data), "body_md": body.text})
		if id.is_empty():
			App.toast(I18n.t("The entry needs a name."), "warning")
		elif on_saved.is_valid():
			on_saved.call(id), I18n.t("Save"), 560.0, 0.0)
	d.name = "OwnEntry"
	d.get_ok_button().disabled = name_edit.text.strip_edges().is_empty()
	name_edit.text_changed.connect(func(t: String) -> void: d.get_ok_button().disabled = t.strip_edges().is_empty())
	name_edit.grab_focus.call_deferred()
	return d


static func _value(c: Control) -> Variant:
	if c is SpinBox:
		return int((c as SpinBox).value)
	if c is OptionButton:
		return UI.option_value(c as OptionButton)
	if c is BaseButton:
		return (c as BaseButton).button_pressed
	return (c as LineEdit).text.strip_edges()


## The entry's data from the form values: empty texts and unset switches are left out (they would show as empty
## facts); keys of `keep` the form does not know stay as they are.
static func collect(type: String, values: Dictionary, keep: Dictionary = {}) -> Dictionary:
	var known := {}
	for f: Array in FIELDS.get(type, []):
		known[str(f[0])] = str(f[2])
	var out := {}
	for k: Variant in keep:
		if not known.has(str(k)):
			out[k] = keep[k]
	for key: String in known:
		var v: Variant = values.get(key)
		match str(known[key]):
			"int":
				out[key] = int(v) if v != null else 0
			"bool":
				if v != null and bool(v):
					out[key] = true
			_:
				if v != null and not str(v).strip_edges().is_empty():
					out[key] = str(v).strip_edges()
	return out
