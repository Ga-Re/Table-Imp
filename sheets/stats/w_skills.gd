extends SheetWidget
## Skills (design 4.4 "skills", 5.2): proficiency mark (○ none, ◐ half – Jack of All Trades, ● proficient, ◉ expertise),
## name, ability, bonus (rolls the skill check), own-value marker and the situational reminders of the rules. Free mode:
## the mark cycles the extra proficiency (none → proficient → expertise) and the roll menu offers an own value.
## params.columns 1 | 2 (two columns wrap to one when narrow), params.compact (name + bonus only; always in "play").

const H := preload("res://sheets/stats/stat_kit.gd")
const MARKS := {0.0: "○", 0.5: "◐", 1.0: "●", 2.0: "◉"}

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 4)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var sk := H.dict(session.derived.get("skills"))
	var keys: Array = sk.keys()
	keys.sort_custom(func(x: Variant, y: Variant) -> bool:
		return H.skill_name(session, str(x)).naturalnocasecmp_to(H.skill_name(session, str(y))) < 0)
	var cols := clampi(Store.i(params.get("columns", 1), 1), 1, 2)
	var flow := UI.flow([], 12)
	flow.name = "Columns"
	var per := ceili(keys.size() / float(cols)) if cols > 1 else keys.size()
	for c in cols:
		var col := UI.vbox([], 2)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.custom_minimum_size.x = UI.s(200 if cols > 1 else 0)
		for i in range(c * per, mini(keys.size(), (c + 1) * per)):
			col.add_child(_row(str(keys[i]), H.dict(sk[keys[i]])))
		flow.add_child(col)
	_body.add_child(flow)
	if keys.is_empty():
		_body.add_child(UI.muted(I18n.t("No skills."), true))


func _compact() -> bool:
	return bool(params.get("compact", false)) or place == "play"


func _row(slug: String, info: Dictionary) -> Control:
	var key := "skill." + slug
	var prof := Store.f(info.get("prof", 0), 0.0)
	var row := UI.hbox([], 6)
	row.name = "Skill_" + slug.replace("-", "_")
	row.set_meta("skill", slug)
	if not _compact():
		row.add_child(_mark(slug, prof))
	var nm := UI.label(H.skill_name(session, slug))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.tooltip_text = nm.text
	nm.mouse_filter = Control.MOUSE_FILTER_STOP
	nm.custom_minimum_size.x = UI.s(60)
	row.add_child(nm)
	if not _compact():
		var ab := UI.label(PeopleUtil.ability_label(str(info.get("ability", ""))), "Small")
		ab.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(ab)
	var sm := H.situational_mark(session, key)
	if sm != null:
		row.add_child(sm)
	var m := H.marker(self, key)
	if m != null:
		row.add_child(m)
	var bonus := H.eff_int(session, key)
	var b := H.roll_button(self, key, H.signed(bonus), H.parts_text(session, H.skill_name(session, slug), bonus, info.get("parts")))
	b.custom_minimum_size.x = UI.s(46)
	row.add_child(b)
	return row


func _mark(slug: String, prof: float) -> Control:
	var text := str(MARKS.get(snappedf(prof, 0.5), "●" if prof > 0.0 else "○"))
	var tip := I18n.t("Not proficient")
	if prof >= 2.0:
		tip = I18n.t("Expertise")
	elif prof >= 1.0:
		tip = I18n.t("Proficient")
	elif prof > 0.0:
		tip = I18n.t("Half proficiency")
	var c: Control
	if H.free_edit(self):
		var b := UI.button(text, "", func() -> void: _cycle(slug), "Flat", tip + "\n" + I18n.t("Click: none → proficient → expertise"))
		c = b
	else:
		var l := UI.label(text)
		l.tooltip_text = tip
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		c = l
	c.name = "Mark"
	c.set_meta("prof", prof)
	if prof >= 1.0:
		c.add_theme_color_override("font_color", AppTheme.ACCENT)
	return c


## Free mode: the extra proficiency of a skill cycles none → 1 → 2 → none (sheet.profs_extra.skills).
func _cycle(slug: String) -> void:
	var extra: Dictionary = H.dict(SheetDoc.dig(session.doc, ["sheet", "profs_extra", "skills"])).duplicate()
	var cur := Store.i(extra.get(slug, 0))
	if cur == 0 and Store.f(SheetDoc.dig(session.derived, ["skills", slug, "prof"]), 0.0) >= 1.0:
		cur = 1        # the rules already grant it: the next step is expertise
	var nxt := (cur + 1) % 3
	if nxt == 0:
		extra.erase(slug)
	else:
		extra[slug] = nxt
	H.report(session.set_value("sheet.profs_extra.skills", extra))
