extends SheetWidget
## Attunement (template "attunement", design 4.4 / 1.3 / 2.8 (9)): "Attuned 1 / 3", the attuned items and the carried items
## that need attunement but are not attuned ("nicht eingestimmt – keine Wirkung") with a button to attune them. Attuning goes
## through session.act("update_item"), so the rules helper refuses a fourth item and attune_by restrictions.

var _head: Label
var _list: VBoxContainer
var _status: Label


func _build() -> void:
	_head = UI.label("", "Bold")
	_head.name = "Count"
	add_child(_head)
	_list = UI.vbox([], 4)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		if str(k).begins_with("sheet.items") or str(k).begins_with("sheet.levels"):
			return true
	return false


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var att: Dictionary = session.derived.get("attunement", {}) if session.derived.get("attunement") is Dictionary else {}
	var mx := Store.i(att.get("max", 3), 3)
	var used := 0
	var waiting: Array = []
	for it: Variant in SheetGearUI.sheet_of(session.doc).get("items", []):
		if not (it is Dictionary):
			continue
		var item: Dictionary = it
		var uid := str(item.get("uid", ""))
		var st := SheetGearUI.item_state(session, uid)
		if bool(item.get("attuned", false)):
			used += 1
			_list.add_child(_row(item, true))
		elif bool(st.get("needs_attune", false)):
			waiting.append(item)
	_head.text = I18n.t("Attuned %d / %d") % [used, mx]
	for item: Dictionary in waiting:
		_list.add_child(_row(item, false))
	if _list.get_child_count() == 0:
		_list.add_child(UI.muted(I18n.t("No items that need attunement."), true))


func _row(item: Dictionary, attuned: bool) -> Control:
	var uid := str(item.get("uid", ""))
	var line := UI.hbox([], 6)
	line.set_meta("item", uid)
	var eid := SheetGearUI.item_entry(SheetGearUI.system_of(session), str(item.get("ref", "")))
	var rt := SheetGearUI.rich(SheetGearUI.link_bb(SheetGearUI.item_name(session, item), eid))
	rt.name = "Name"
	line.add_child(rt)
	if not attuned:
		line.add_child(SheetGearUI.badge(I18n.t("not attuned – no effect"), "warn"))
	if editable() and place != "preview":
		var b := UI.button(I18n.t("End attunement") if attuned else I18n.t("Attune"), "", func() -> void: set_attuned(uid, not attuned), "Flat")
		b.name = "Toggle"
		line.add_child(b)
	return line


func set_attuned(uid: String, on: bool) -> Dictionary:
	var res := session.act("update_item", {"uid": uid, "attuned": on})
	SheetGearUI.report(_status, res)
	return res
