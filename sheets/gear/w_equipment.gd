extends SheetWidget
## Equipment (template "equipment", design 4.4 / 1.3): the items of sheet.items with quantity, weight, cost, charges,
## an "equipped" toggle (worn / wielded – armor, weapons, rings …) and an "attuned" toggle for items that need attunement.
## An item's effects only apply while it is active (equipped, and attuned when required); an unattuned attunement item
## says "nicht eingestimmt – keine Wirkung". Every change goes through session.act("update_item" …), so the strict rules
## hold (at most three attuned items, attune_by). Edit place: "+ Add…" (add panel) and a free text field that adds an
## item by name (rules item, else compendium, else a free item). Bottom line: carried weight / carrying capacity.

const COLUMNS: Array[String] = ["name", "qty", "weight", "equipped", "attuned", "charges", "cost", "notes"]

var _list: VBoxContainer
var _status: Label
var _carry: Label
var _new: LineEdit


func _build() -> void:
	CompArt.hub().changed.connect(_on_art_changed)      # pictures assigned in the Compendium
	_list = UI.vbox([], 4)
	add_child(_list)
	_carry = SheetGearUI.detail("")
	_carry.name = "Carry"
	add_child(_carry)
	_status = SheetGearUI.status_line()
	add_child(_status)
	if editable() and place == "edit":
		_new = UI.line_edit(I18n.t("Item name"))
		_new.name = "NewItem"
		_new.custom_minimum_size.x = UI.s(120)
		_new.text_submitted.connect(func(_t: String) -> void: add_by_name(_new.text))
		var bar := UI.flow([_new, UI.button(I18n.t("Add"), "plus", func() -> void: add_by_name(_new.text), "Flat"),
			UI.button(I18n.t("Add…"), "package", _open_panel, "Flat", I18n.t("Items from the rules package and the compendium"))], 6)
		add_child(bar)


func _on_art_changed(_id: String) -> void:
	if is_inside_tree():
		refresh_soon()


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.items") or s == "abilities" or s.begins_with("sheet.levels"):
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
	var cols := columns()
	var items: Array = SheetGearUI.sheet_of(session.doc).get("items", []) if SheetGearUI.sheet_of(session.doc).get("items") is Array else []
	for it: Variant in items:
		if it is Dictionary:
			_list.add_child(_row(it, cols))
	if items.is_empty():
		_list.add_child(UI.muted(I18n.t("No items yet."), true))
	var carry: Dictionary = session.derived.get("carry", {}) if session.derived.get("carry") is Dictionary else {}
	_carry.text = I18n.t("Carried: %s of %s") % [SheetGearUI.weight_text(Store.f(carry.get("weight", 0.0)), session.campaign_id()) if Store.f(carry.get("weight", 0.0)) > 0.0 else "0",
		SheetGearUI.weight_text(Store.f(carry.get("capacity", 0.0)), session.campaign_id())] if not carry.is_empty() else ""
	_carry.visible = not _carry.text.is_empty()


func _row(item: Dictionary, cols: Array[String]) -> Control:
	var uid := str(item.get("uid", ""))
	var ref := str(item.get("ref", ""))
	var st := SheetGearUI.item_state(session, uid)
	var data := RuleEffects.item_data(item, session.rs)
	var card: Dictionary = RulesRefs.item_card(SheetGearUI.system_of(session), ref, session.campaign_id()) \
		if not ref.is_empty() and not SheetGearUI.system_of(session).is_empty() else {}
	var can := editable() and place != "preview"
	var box := UI.vbox([], 2)
	box.set_meta("item", uid)
	var line := UI.hbox([], 6)
	box.add_child(line)
	if "equipped" in cols:
		var on := bool(item.get("equipped", false))
		var eb := _toggle(on, I18n.t("Equipped – click to take off") if on else I18n.t("Not equipped – click to equip"), can,
			func() -> void: set_equipped(uid, not on))
		eb.name = "Equipped"
		line.add_child(eb)
	var nm := SheetGearUI.item_name(session, item)
	var pic := SheetGearUI.entry_thumb(session, str(card.get("id", "")))
	if pic != null:
		line.add_child(pic)
	var rt := SheetGearUI.rich(SheetGearUI.link_bb(nm, str(card.get("id", ""))))
	rt.name = "Name"
	line.add_child(rt)
	if "qty" in cols:
		if can and place == "edit":
			var sp := UI.spin(0, 9999, 1, Store.i(item.get("qty", 1), 1))
			sp.name = "Qty"
			sp.custom_minimum_size.x = UI.s(80)
			sp.tooltip_text = I18n.t("Quantity")
			sp.value_changed.connect(func(v: float) -> void:
				if int(v) != Store.i(item.get("qty", 1), 1):
					_update({"uid": uid, "qty": int(v)}))
			line.add_child(sp)
		elif Store.i(item.get("qty", 1), 1) != 1:
			line.add_child(UI.label("× %d" % Store.i(item.get("qty", 1), 1), "Small"))
	if can and place == "edit":
		line.add_child(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void: remove(uid), 16))
	# second line: attunement, details, state
	var more := UI.flow([], 6)
	more.name = "More"
	var needs := bool(st.get("needs_attune", data.get("attune", false)))
	if "attuned" in cols and (needs or bool(item.get("attuned", false))):
		var on2 := bool(item.get("attuned", false))
		var ab := _toggle(on2, I18n.t("Attuned – click to end the attunement") if on2 else I18n.t("Not attuned – click to attune"), can,
			func() -> void: set_attuned(uid, not on2))
		ab.name = "Attuned"
		more.add_child(UI.hbox([ab, UI.label(I18n.t("Attunement"), "Small")], 2))
	var det := PackedStringArray()
	if "weight" in cols:
		var w := Store.f(item.get("weight", 0.0))
		if w <= 0.0:
			w = Store.f(data.get("weight", 0.0))
		var wt := SheetGearUI.weight_text(w, session.campaign_id())
		if not wt.is_empty():
			det.append(wt)
	if "cost" in cols:
		var c := SheetGearUI.cost_text(Store.i(data.get("cost_cp", 0)))
		if c.is_empty():
			c = str(card.get("cost", ""))
		if not c.is_empty():
			det.append(c)
	if "charges" in cols:
		var ch: Dictionary = item.get("charges", {}) if item.get("charges") is Dictionary else {}
		if Store.i(ch.get("max", 0)) > 0:
			det.append(I18n.t("Charges %d/%d") % [Store.i(ch["max"]) - Store.i(ch.get("used", 0)), Store.i(ch["max"])])
	var rar := SheetGearUI.rarity_text(str(data.get("rarity", "")))
	if not rar.is_empty() and ref.begins_with("magic_item:"):
		det.append(rar)
	if "notes" in cols and not str(item.get("notes", "")).is_empty():
		det.append(str(item["notes"]))
	if not det.is_empty():
		more.add_child(SheetGearUI.detail(" · ".join(det)))
	match str(st.get("why", "")):
		"not_attuned":
			if needs:
				more.add_child(SheetGearUI.badge(I18n.t("not attuned – no effect"), "warn"))
	if str(st.get("effects_from", "")) == "rules" and bool(st.get("active", false)):
		more.add_child(SheetGearUI.badge(I18n.t("active"), "ok"))
	if ref.is_empty():
		more.add_child(SheetGearUI.badge(I18n.t("Free item"), ""))
	more.visible = more.get_child_count() > 0
	box.add_child(more)
	return box


func _toggle(on: bool, tip: String, enabled: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.icon = UI.check_icon("on" if on else "off", not enabled, 18.0)
	b.tooltip_text = tip
	b.disabled = not enabled
	b.set_meta("on", on)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(cb)
	return b


## Equip / take off an item (one undo step). -> the action result.
func set_equipped(uid: String, on: bool) -> Dictionary:
	return _update({"uid": uid, "equipped": on})


## Attune / end the attunement (strict: at most core.attunement_max items, attune_by). -> the action result.
func set_attuned(uid: String, on: bool) -> Dictionary:
	return _update({"uid": uid, "attuned": on})


func remove(uid: String) -> Dictionary:
	var res := session.act("remove_item", {"uid": uid})
	SheetGearUI.report(_status, res)
	return res


## Adds an item by name: a rules item (both languages), else a compendium item, else a free item.
func add_by_name(text: String) -> Dictionary:
	var t := text.strip_edges()
	if t.is_empty():
		return {"ok": false, "error": ""}
	var res := session.act("add_item_by_name", {"name": t})
	if SheetGearUI.report(_status, res) and _new != null:
		_new.text = ""
	return res


func _update(args: Dictionary) -> Dictionary:
	var res := session.act("update_item", args)
	SheetGearUI.report(_status, res)
	return res


func _open_panel() -> void:
	var p := SheetAddPanel.make(session, "item")
	UI.dialog(self, I18n.t("Add to the sheet"), p, Callable(), I18n.t("Close"), 640.0, 560.0)
