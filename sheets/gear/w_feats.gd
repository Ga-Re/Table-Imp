extends SheetWidget
## Feats (template "feats", design 4.4 / 3.3): the feats of derived.feats (background, species, level-up and manual ones)
## with their origin, a link to the compendium entry, the rule notes of their effects and the feat text (term links of the
## sheet). Edit place: "+ Add…" opens the add panel on its feats tab (strict: prerequisites, repeats); manual feats can be
## removed. Play / preview: names only.

var _list: VBoxContainer
var _status: Label
var _open: Dictionary = {}


func _build() -> void:
	_list = UI.vbox([], 4)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)
	if editable() and place == "edit":
		add_child(UI.flow([UI.button(I18n.t("Add…"), "plus", _open_panel, "Flat", I18n.t("Feats from the rules package and the compendium"))], 6))


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.feats") or s.begins_with("sheet.background") or s.begins_with("sheet.species") or s.begins_with("sheet.levels") \
				or s.begins_with("sheet.choices"):
			return true
	return false


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var sys := SheetGearUI.system_of(session)
	for f: Variant in session.derived.get("feats", []):
		if f is Dictionary:
			_list.add_child(_row(f, sys))
	if _list.get_child_count() == 0:
		_list.add_child(UI.muted(I18n.t("No feats yet."), true))


func _row(f: Dictionary, sys: String) -> Control:
	var ref := str(f.get("ref", ""))
	var src := str(f.get("src", ""))
	var box := UI.vbox([], 2)
	box.set_meta("feat", ref)
	var line := UI.hbox([], 6)
	box.add_child(line)
	var body: RichTextLabel = null
	if place == "edit" and not sys.is_empty():
		var md := RulesRefs.entry_md(sys, "feat", ref)
		if not md.is_empty():
			body = SheetGearUI.rich(SheetGearUI.rules_bb(md, sys))
			body.name = "Text"
			line.add_child(SheetGearUI.fold_button(body, bool(_open.get(ref, false)), func(o: bool) -> void: _open[ref] = o))
	var eid := RulesRefs.entry_id(sys, "feat", ref) if not sys.is_empty() else ""
	var title := SheetGearUI.rich(SheetGearUI.link_bb(str(f.get("name", "")), eid, true))
	title.name = "Name"
	line.add_child(title)
	line.add_child(UI.label(_src_text(src), "Small"))
	if editable() and place == "edit" and src == "manual":
		line.add_child(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void: remove(ref), 16))
	if not bool(f.get("ok", true)):
		box.add_child(SheetGearUI.badge(I18n.t("Not in the rules package."), "warn"))
	var notes := _notes(ref)
	if not notes.is_empty() and place != "preview":
		box.add_child(SheetGearUI.detail(notes))
	if body != null:
		box.add_child(body)
	return box


func _src_text(src: String) -> String:
	if src == "background":
		return I18n.t("Background")
	if src == "species":
		return I18n.t("Species")
	if src == "manual":
		return I18n.t("Own choice")
	if src.begins_with("level"):
		var lv := src.get_slice(":", 1)
		return I18n.t("Level %d") % lv.to_int() if lv.is_valid_int() else I18n.t("Level up")
	return RuleSet.pretty(src)


## The note effects of a feat (rules data texts).
func _notes(ref: String) -> String:
	if session.rs == null:
		return ""
	var out := PackedStringArray()
	for e: Variant in session.rs.feat(ref).get("effects", []):
		if e is Dictionary and str((e as Dictionary).get("op", "")) == "note":
			out.append(RuleSet.localized((e as Dictionary).get("text", ""), ""))
	return " ".join(out)


## Removes a manually added feat.
func remove(ref: String) -> Dictionary:
	var res := session.act("remove_feat", {"ref": ref, "from": "manual"})
	SheetGearUI.report(_status, res)
	return res


func _open_panel() -> void:
	var p := SheetAddPanel.make(session, "feat")
	UI.dialog(self, I18n.t("Add to the sheet"), p, Callable(), I18n.t("Close"), 640.0, 560.0)
