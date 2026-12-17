extends SheetWidget
## Spellcasting stats (template "spellcasting", design 4.4): one line per spellcasting class of derived.spellcasting –
## spellcasting ability and modifier, spell save DC, spell attack (roll button) and the counts of cantrips and prepared /
## known spells against their maximums. Free sheets without a rule set show the effective DC / attack only.

var _box: VBoxContainer


func _build() -> void:
	_box = UI.vbox([], 4)
	add_child(_box)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.spells") or s.begins_with("sheet.levels") or s == "abilities" or s.begins_with("sheet.overrides") \
				or s.begins_with("sheet.items") or s.begins_with("sheet.feats"):
			return true
	return false


func refresh() -> void:
	if _box == null or session == null:
		return
	UI.clear(_box)
	var rows: Array = session.derived.get("spellcasting", []) if session.derived.get("spellcasting") is Array else []
	var eff: Dictionary = session.derived.get("eff", {}) if session.derived.get("eff") is Dictionary else {}
	if rows.is_empty():
		var dc: Variant = eff.get("spell_dc", session.derived.get("spell_dc"))
		if dc == null or Store.i(dc) <= 0:
			_box.add_child(UI.muted(I18n.t("No spellcasting."), true))
			return
		var line := UI.flow([], 8)
		line.add_child(_stat(I18n.t("Spell save DC"), str(Store.i(dc))))
		var atk: Variant = eff.get("spell_attack", session.derived.get("spell_attack"))
		if atk != null:
			line.add_child(_attack_button(Store.i(atk)))
		_box.add_child(line)
		return
	var counts := _counts()
	for sc: Variant in rows:
		if sc is Dictionary:
			_box.add_child(_class_row(sc, counts))


func _class_row(sc: Dictionary, counts: Dictionary) -> Control:
	var cls := str(sc.get("class", ""))
	var v := UI.vbox([], 2)
	v.set_meta("class", cls)
	if (session.derived.get("spellcasting", []) as Array).size() > 1:
		v.add_child(SheetGearUI.group_title(str(sc.get("name", session.name_of("class", cls)))))
	var line := UI.flow([], 8)
	line.name = "Stats"
	var ab := str(sc.get("ability", ""))
	line.add_child(_stat(I18n.t("Spellcasting ability"), "%s (%s)" % [SheetDoc.ability_name(ab), SheetGearUI.signed(Store.i(sc.get("mod", 0)))]))
	var eff: Dictionary = session.derived.get("eff", {}) if session.derived.get("eff") is Dictionary else {}
	var dc := Store.i(sc.get("dc", 0))
	var atk := Store.i(sc.get("attack", 0))
	# a single caster shows the effective values (overrides); multiclass rows show their own class values
	if (session.derived.get("spellcasting", []) as Array).size() == 1:
		dc = Store.i(eff.get("spell_dc", dc), dc)
		atk = Store.i(eff.get("spell_attack", atk), atk)
	line.add_child(_stat(I18n.t("Spell save DC"), str(dc)))
	line.add_child(_attack_button(atk))
	v.add_child(line)
	var c: Dictionary = counts.get(cls, {"cantrips": 0, "prepared": 0, "known": 0})
	var bits := PackedStringArray()
	if Store.i(sc.get("cantrips_max", 0)) > 0:
		bits.append("%s %d/%d" % [I18n.t("Cantrips"), int(c["cantrips"]), Store.i(sc["cantrips_max"])])
	if Store.i(sc.get("known_max", -1)) >= 0:
		bits.append("%s %d/%d" % [I18n.t("Known##spell"), int(c["known"]), Store.i(sc["known_max"])])
	if Store.i(sc.get("prepared_max", -1)) >= 0:
		bits.append("%s %d/%d" % [I18n.t("Prepared"), int(c["prepared"]), Store.i(sc["prepared_max"])])
	var cnt := SheetGearUI.detail(" · ".join(bits))
	cnt.name = "Counts"
	v.add_child(cnt)
	return v


## Counted spells per class (sheet spells of the class, not always-prepared): {class: {cantrips, prepared, known}}.
func _counts() -> Dictionary:
	var out := {}
	for s: Variant in session.derived.get("spells", []):
		if not (s is Dictionary):
			continue
		var r: Dictionary = s
		if bool(r.get("always", false)) or str(r.get("src", "class")) != "class":
			continue
		var cls := str(r.get("class", ""))
		if not out.has(cls):
			out[cls] = {"cantrips": 0, "prepared": 0, "known": 0}
		if Store.i(r.get("level", 0)) == 0:
			out[cls]["cantrips"] += 1
		elif str(r.get("state", "")) == "prepared":
			out[cls]["prepared"] += 1
		elif str(r.get("state", "")) == "known":
			out[cls]["known"] += 1
	return out


func _stat(label: String, value: String) -> Control:
	var v := UI.vbox([UI.label(label, "Small"), UI.label(value, "Bold")], 0)
	v.set_meta("stat", label)
	return v


func _attack_button(atk: int) -> Control:
	var b := SheetGearUI.roll_button(session, SheetGearUI.signed(atk), "spell_attack", ["attack", "spell_attack"], I18n.t("Spell attack"))
	b.name = "SpellAttack"
	b.disabled = place == "preview"
	var v := UI.vbox([UI.label(I18n.t("Spell attack"), "Small"), b], 0)
	return v
