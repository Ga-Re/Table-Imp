extends SheetWidget
## Species traits (template "traits", design 4.4 / 3.3): the traits of the species and its lineage (derived.traits) with
## their rules text from the compendium species entry (term links of the sheet), plus damage resistances / immunities and
## the situational reminders of the character (Dwarven Resilience: advantage against poison …). Free species names are
## shown escaped. Play place: names only; preview: names only.

var _list: VBoxContainer
var _open: Dictionary = {}


func _build() -> void:
	_list = UI.vbox([], 4)
	add_child(_list)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.species") or s.begins_with("sheet.choices") or s.begins_with("sheet.items") or s.begins_with("sheet.feats"):
			return true
	return false


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var sys := SheetGearUI.system_of(session)
	var sp: Dictionary = SheetGearUI.sheet_of(session.doc).get("species", {}) if SheetGearUI.sheet_of(session.doc).get("species") is Dictionary else {}
	var sp_ref := str(sp.get("ref", ""))
	var head := str(session.derived.get("species_text", ""))
	if head.is_empty():
		head = str(sp.get("name", ""))
	if not head.is_empty():
		var eid := RulesRefs.entry_id(sys, "species", sp_ref) if not sys.is_empty() and not sp_ref.is_empty() else ""
		var h := SheetGearUI.rich(SheetGearUI.link_bb(head, eid, true))
		h.name = "Species"
		_list.add_child(h)
	for t: Variant in session.derived.get("traits", []):
		if t is Dictionary:
			_list.add_child(_row(t, sys, sp_ref))
	var extra := _defences()
	if not extra.is_empty():
		var d := SheetGearUI.detail(extra)
		d.name = "Defences"
		_list.add_child(d)
	if _list.get_child_count() == 0:
		_list.add_child(UI.muted(I18n.t("No species traits."), true))


func _row(t: Dictionary, sys: String, sp_ref: String) -> Control:
	var tid := str(t.get("id", ""))
	var box := UI.vbox([], 2)
	box.set_meta("trait", tid)
	var line := UI.hbox([], 6)
	box.add_child(line)
	var body: RichTextLabel = null
	if place == "edit":
		var md := text_of(t, sys, sp_ref)
		if not md.is_empty():
			body = SheetGearUI.rich(SheetGearUI.rules_bb(md, sys))
			body.name = "Text"
			line.add_child(SheetGearUI.fold_button(body, bool(_open.get(tid, false)), func(o: bool) -> void: _open[tid] = o))
	var title := SheetGearUI.rich(SheetGearUI.link_bb(str(t.get("name", "")), "", true))
	title.name = "Name"
	line.add_child(title)
	if body != null:
		box.add_child(body)
	return box


## Markdown of a trait: the section of the species entry headed by the trait's name ("" without a source).
func text_of(t: Dictionary, sys: String, sp_ref: String) -> String:
	if sys.is_empty() or sp_ref.is_empty():
		return ""
	var names: Dictionary = {}
	if session.rs != null:
		var n: Variant = session.rs.feature(str(t.get("id", ""))).get("name")
		if n is Dictionary:
			names = (n as Dictionary).duplicate()
	names["shown"] = str(t.get("name", ""))
	return RulesRefs.feature_text(sys, "species", sp_ref, names, 0)


## "Resistance: poison · Immunity: … · Advantage: against poison" (rules data texts).
func _defences() -> String:
	var bits := PackedStringArray()
	var res: Array = session.derived.get("resist", []) if session.derived.get("resist") is Array else []
	if not res.is_empty():
		bits.append(I18n.t("Resistance: %s") % ", ".join(PackedStringArray(res.map(func(x: Variant) -> String: return SheetGearUI.damage_name(session, str(x))))))
	var imm: Array = session.derived.get("immune", []) if session.derived.get("immune") is Array else []
	if not imm.is_empty():
		bits.append(I18n.t("Immunity: %s") % ", ".join(PackedStringArray(imm.map(func(x: Variant) -> String: return SheetGearUI.damage_name(session, str(x))))))
	var sit: Variant = session.derived.get("situational", {})
	if sit is Dictionary:
		for k: Variant in sit:
			for r: Variant in (sit as Dictionary)[k]:
				if not (r is Dictionary):
					continue
				var src := str((r as Dictionary).get("src", ""))
				if src.begins_with("species") or src.begins_with("lineage"):
					var txt := RuleSet.localized((r as Dictionary).get("text", ""), "")
					if not txt.is_empty() and not (txt in bits):
						bits.append(txt)
	return " · ".join(bits)
