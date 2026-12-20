extends SheetWidget
## Spell list (template "spell_list", design 4.4 / 5.2 / 2.8 (6)): the character's spells grouped by level (or by class),
## each with a prepare toggle (preparing casters), its name as a link to the compendium card, the flags C (concentration),
## R (ritual) and M (material component), casting time and range from the compendium card (distances in the campaign's
## unit) and badges: always prepared, rule issues of the spell and – with the rules helper on – a replacement that is not
## allowed now ("Tausch erst nach langer Rast"). Every change goes through session.act, so the strict checks of the rules
## helper apply (too many prepared spells, swap budget). Edit place: "+ Add…" opens the add panel on its spells tab.

const COLUMNS: Array[String] = ["level", "name", "time", "range", "flags", "notes"]
## Badge text of a replacement that is not possible now, per swap mode (2.8 (6)).
const SWAP_BADGES := {"long_rest_one": "Swap only after a long rest", "level_up_one": "Swap only on a level-up", "never": "Cannot be replaced"}

var _list: VBoxContainer
var _status: Label
var _mrx: RegEx


func _build() -> void:
	_mrx = RegEx.create_from_string("(^|[\\s,(])M([\\s,(]|$)")
	_list = UI.vbox([], 4)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)
	CompArt.hub().changed.connect(_on_art_changed)      # pictures assigned in the Compendium
	if editable() and place == "edit":
		add_child(UI.flow([UI.button(I18n.t("Add…"), "plus", _open_panel, "Flat", I18n.t("Spells from the rules package and the compendium"))], 6))


func _on_art_changed(_id: String) -> void:
	if is_inside_tree():
		refresh_soon()


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.spells") or s.begins_with("sheet.swaps") or s.begins_with("sheet.levels") or s.begins_with("sheet.feats") \
				or s.begins_with("sheet.species") or s.begins_with("sheet.items") or s.begins_with("sheet.subclasses") or s == "abilities":
			return true
	return false


func columns() -> Array[String]:
	var out: Array[String] = []
	var want: Variant = params.get("columns", [])
	for c: String in COLUMNS:
		if want is Array and not (want as Array).is_empty() and not (c in want):
			continue
		out.append(c)
	return out


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var rows: Array = []
	for s: Variant in session.derived.get("spells", []):
		if s is Dictionary:
			rows.append(s)
	if rows.is_empty():
		_list.add_child(UI.muted(I18n.t("No spells yet."), true))
		return
	var by_class := str(params.get("group", "level")) == "class"
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if by_class and str(a.get("class", "")) != str(b.get("class", "")):
			return str(a.get("class", "")) < str(b.get("class", ""))
		if Store.i(a.get("level", 0)) != Store.i(b.get("level", 0)):
			return Store.i(a.get("level", 0)) < Store.i(b.get("level", 0))
		return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0)
	var cols := columns()
	var issues := _issues()
	var cur := ""
	for r: Dictionary in rows:
		var g := _group_of(r, by_class)
		if g != cur:
			cur = g
			var t := SheetGearUI.group_title(g)
			t.set_meta("group", g)
			_list.add_child(t)
		_list.add_child(_row(r, cols, issues, by_class))


func _group_of(r: Dictionary, by_class: bool) -> String:
	if by_class:
		var cls := str(r.get("class", ""))
		return session.name_of("class", cls) if not cls.is_empty() else I18n.t("Other spells")
	var lv := Store.i(r.get("level", 0))
	return I18n.t("Cantrips") if lv == 0 else I18n.t("Level %d##spell") % lv


## Rule issues of single spells: "spells.<class>.<ref>" -> [issue].
func _issues() -> Dictionary:
	var out := {}
	for i: Variant in session.issues:
		if i is Dictionary and str((i as Dictionary).get("key", "")).begins_with("spells.") and str((i as Dictionary).get("key", "")).count(".") >= 2:
			var k := str(i["key"])
			if not out.has(k):
				out[k] = []
			(out[k] as Array).append(i)
	return out


func _row(r: Dictionary, cols: Array[String], issues: Dictionary, by_class: bool) -> Control:
	var ref := str(r.get("ref", ""))
	var cls := str(r.get("class", ""))
	var lv := Store.i(r.get("level", 0))
	var state := str(r.get("state", ""))
	var always := bool(r.get("always", false)) or state == "always"
	var sys := SheetGearUI.system_of(session)
	var card: Dictionary = RulesRefs.spell_card(sys, ref, session.campaign_id()) if not ref.is_empty() and not sys.is_empty() else {}
	var box := UI.vbox([], 2)
	box.set_meta("spell", ref if not ref.is_empty() else str(r.get("name", "")))
	box.set_meta("class", cls)
	var line := UI.hbox([], 6)
	box.add_child(line)
	# prepare toggle (levelled spells of preparing casters)
	var sc := _cast_row(cls)
	if lv > 0 and not always and bool(sc.get("prepares", false)) and str(r.get("src", "class")) == "class":
		var on := state == "prepared"
		var t := Button.new()
		t.name = "Prepared"
		t.flat = true
		t.focus_mode = Control.FOCUS_NONE
		t.icon = UI.check_icon("on" if on else "off", not editable(), 18.0)
		t.tooltip_text = I18n.t("Prepared") if on else I18n.t("Not prepared – click to prepare")
		t.disabled = not editable()
		t.set_meta("prepared", on)
		t.pressed.connect(func() -> void: set_prepared(ref, cls, not on))
		line.add_child(t)
	var nm := str(r.get("name", ""))
	if nm.is_empty():
		nm = session.name_of("spell", ref)
	var eid := str(card.get("id", "")) if not card.is_empty() else ""
	var pic := SheetGearUI.entry_thumb(session, eid)
	if pic != null:
		line.add_child(pic)
	var rt := SheetGearUI.rich(SheetGearUI.link_bb(nm, eid))
	rt.name = "Name"
	line.add_child(rt)
	if "flags" in cols:
		var fl := flags(r, card)
		if not fl.is_empty():
			var f := UI.label(fl, "Small")
			f.name = "Flags"
			f.tooltip_text = _flags_tip(r, card)
			line.add_child(f)
	if editable() and place == "edit" and not always and str(r.get("src", "class")) in ["class", "manual"]:
		line.add_child(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void: remove(ref, cls, nm), 16))
	# details
	var det := PackedStringArray()
	if "level" in cols and by_class:
		det.append(I18n.t("Cantrip") if lv == 0 else I18n.t("Level %d##spell") % lv)
	if "time" in cols and not str(card.get("casting_time", "")).is_empty():
		det.append(SheetGearUI.Norm.time_text(str(card["casting_time"]), true))
	if "range" in cols and not str(card.get("range", "")).is_empty():
		det.append(SheetGearUI.Norm.range_text(str(card["range"])))
	if not str(r.get("damage", "")).is_empty():
		det.append(("%s %s" % [str(r["damage"]), SheetGearUI.damage_name(session, str(r.get("damage_type", "")))]).strip_edges())
		if int(r.get("beams", 1)) > 1:
			det.append(I18n.t("%d beams, each rolls its own attack and damage") % int(r["beams"]))
	if not str(r.get("save", "")).is_empty():
		det.append(I18n.t("%s save") % SheetDoc.ability_name(str(r["save"])))
	if "notes" in cols:
		for s: Variant in SheetGearUI.sheet_of(session.doc).get("spells", []):
			if s is Dictionary and str((s as Dictionary).get("ref", "")) == ref and str((s as Dictionary).get("class", "")) == cls \
					and not str((s as Dictionary).get("note", "")).is_empty():
				det.append(str(s["note"]))
	var dl := SheetGearUI.detail(" · ".join(det))
	dl.name = "Details"
	box.add_child(dl)
	# badges
	var badges := UI.flow([], 4)
	badges.name = "Badges"
	if always:
		badges.add_child(SheetGearUI.badge(I18n.t("Always prepared"), "info"))
	if ref.is_empty() or not bool(r.get("known", true)):
		badges.add_child(SheetGearUI.badge(I18n.t("No rules data"), ""))
	for i: Variant in issues.get("spells.%s.%s" % [cls, ref], []):
		badges.add_child(SheetGearUI.badge(CharValidate.text(i), "danger" if str((i as Dictionary).get("sev", "")) == "error" else "warn"))
	var sw := swap_badge(ref, cls)
	if not sw.is_empty():
		badges.add_child(SheetGearUI.badge(sw, "warn"))
	badges.visible = badges.get_child_count() > 0
	box.add_child(badges)
	return box


## "C R M" flags of a spell row (concentration, ritual, material component from the compendium card).
func flags(r: Dictionary, card: Dictionary) -> String:
	var out := PackedStringArray()
	if bool(r.get("concentration", card.get("concentration", false))):
		out.append(I18n.t("C##concentration"))
	if bool(r.get("ritual", card.get("ritual", false))):
		out.append(I18n.t("R##ritual"))
	if _mrx != null and _mrx.search(str(card.get("components", ""))) != null:
		out.append(I18n.t("M##material"))
	return " ".join(out)


func _flags_tip(r: Dictionary, card: Dictionary) -> String:
	var out := PackedStringArray()
	if bool(r.get("concentration", false)):
		out.append(I18n.t("Concentration"))
	if bool(r.get("ritual", false)):
		out.append(I18n.t("Ritual"))
	if not str(card.get("components", "")).is_empty():
		out.append("%s: %s" % [I18n.t("Components"), str(card["components"])])
	return "\n".join(out)


## The derived.spellcasting row of a class ({} for none).
func _cast_row(cls: String) -> Dictionary:
	for sc: Variant in session.derived.get("spellcasting", []):
		if sc is Dictionary and str((sc as Dictionary).get("class", "")) == cls:
			return sc
	return {}


## The badge of a spell whose replacement is not allowed now (helper on): unpreparing or removing it while the class is at
## its maximum would be a replacement without budget (2.8 (6)). "" when nothing blocks it.
func swap_badge(ref: String, cls: String) -> String:
	if not session.helper_on() or ref.is_empty() or cls.is_empty():
		return ""
	var sc := _cast_row(cls)
	if sc.is_empty():
		return ""
	var new_state := "spellbook" if bool(sc.get("spellbook", false)) else "known"
	var sw := CharValidate.swap_check(session.doc, session.rs, session.derived, ref, cls, new_state)
	if bool(sw.get("ok", true)):
		sw = CharValidate.swap_check(session.doc, session.rs, session.derived, ref, cls, "")
	if bool(sw.get("ok", true)):
		return ""
	var mode := session.rs.swap_mode(cls, str(sw.get("what", "spells")))
	return I18n.t(str(SWAP_BADGES.get(mode, "Cannot be replaced")))


## Prepares / unprepares a spell (strict: the prepared maximum and the swap budget). -> the action result.
func set_prepared(ref: String, cls: String, on: bool) -> Dictionary:
	var sc := _cast_row(cls)
	var off_state := "spellbook" if bool(sc.get("spellbook", false)) else "known"
	var res := session.act("set_spell_state", {"ref": ref, "class": cls, "state": "prepared" if on else off_state})
	SheetGearUI.report(_status, res)
	return res


## Removes a spell; a free spell (no rules ref) is found by its name.
func remove(ref: String, cls: String, spell_name: String = "") -> Dictionary:
	var res: Dictionary
	if not ref.is_empty():
		res = session.act("remove_spell", {"ref": ref, "class": cls})
	else:
		res = _remove_free(cls, spell_name)
	SheetGearUI.report(_status, res)
	return res


## CharBuild finds spells by ref + class only: free spells (ref "") of the class are removed and the others added again,
## as one undo step.
func _remove_free(cls: String, spell_name: String) -> Dictionary:
	var keep: Array = []
	var found := false
	for s: Variant in SheetGearUI.sheet_of(session.doc).get("spells", []):
		if s is Dictionary and str((s as Dictionary).get("ref", "")).is_empty() and str((s as Dictionary).get("class", "")) == cls:
			if not found and str((s as Dictionary).get("name", "")) == spell_name:
				found = true
			else:
				keep.append((s as Dictionary).duplicate(true))
	if not found:
		return {"ok": false, "error": I18n.t("This spell is not on the sheet.")}
	return session.batch(I18n.t("Remove spell"), func() -> Dictionary:
		for i in keep.size() + 1:
			var r := session.act("remove_spell", {"ref": "", "class": cls})
			if not bool(r.get("ok", false)):
				return r
		for s: Dictionary in keep:
			var a := s.duplicate(true)
			var r2 := session.act("add_spell", a)
			if not bool(r2.get("ok", false)):
				return r2
		return {"ok": true})


func _open_panel() -> void:
	var p := SheetAddPanel.make(session, "spell")
	UI.dialog(self, I18n.t("Add to the sheet"), p, Callable(), I18n.t("Close"), 640.0, 560.0)
