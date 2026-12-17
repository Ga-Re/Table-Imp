extends SheetWidget
## Spell slots (template "spell_slots", design 4.4 / 5.3): one row per spell level with a pip per slot (filled = expended)
## and the pact magic slots. Clicking a free pip expends a slot, clicking an expended one regains it – both through
## session.act("use_slot" | "use_pact"), so the bounds of the slot table hold and every click is one undo step.

var _box: VBoxContainer
var _status: Label


func _build() -> void:
	_box = UI.vbox([], 4)
	add_child(_box)
	_status = SheetGearUI.status_line()
	add_child(_status)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.slots_used") or s.begins_with("sheet.pact_used") or s.begins_with("sheet.levels") or s.begins_with("sheet.subclasses"):
			return true
	return false


func refresh() -> void:
	if _box == null or session == null:
		return
	UI.clear(_box)
	var any := false
	for sl: Variant in session.derived.get("slots", []):
		if not (sl is Dictionary) or Store.i((sl as Dictionary).get("max", 0)) <= 0:
			continue
		any = true
		var lv := Store.i((sl as Dictionary).get("level", 0))
		_box.add_child(_row(I18n.t("Level %d##spell") % lv, Store.i(sl["max"]), Store.i((sl as Dictionary).get("used", 0)),
			func(delta: int) -> void: _use("use_slot", {"level": lv, "delta": delta}), "slot_%d" % lv))
	var pact: Dictionary = session.derived.get("pact", {}) if session.derived.get("pact") is Dictionary else {}
	if Store.i(pact.get("max", 0)) > 0:
		any = true
		_box.add_child(_row(I18n.t("Pact magic (level %d)") % Store.i(pact.get("level", 1)), Store.i(pact["max"]), Store.i(pact.get("used", 0)),
			func(delta: int) -> void: _use("use_pact", {"delta": delta}), "pact"))
	if not any:
		_box.add_child(UI.muted(I18n.t("No spell slots."), true))


## A labelled row of pips. on_click(delta): +1 expend, -1 regain.
func _row(label: String, mx: int, used: int, on_click: Callable, key: String) -> Control:
	var line := UI.flow([], 4)
	line.name = "Row_" + key
	line.set_meta("slots", key)
	var l := UI.label(label, "Small")
	l.custom_minimum_size.x = UI.s(110 if place != "play" else 70)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.add_child(l)
	for i in mx:
		var spent := i < used
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.theme_type_variation = "Flat"
		b.icon = UI.check_icon("on" if spent else "off", place == "preview", 18.0)
		b.tooltip_text = I18n.t("Expended – click to regain") if spent else I18n.t("Free – click to expend")
		b.disabled = not editable()
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.set_meta("pip", i)
		b.pressed.connect(func() -> void: on_click.call(-1 if spent else 1))
		line.add_child(b)
	line.add_child(UI.label("%d/%d" % [mx - used, mx], "Small"))
	return line


func _use(action: String, args: Dictionary) -> void:
	SheetGearUI.report(_status, session.act(action, args))


## The pip buttons of a row ("slot_1", "pact"), for tests and the play table.
func pips(key: String) -> Array[Button]:
	var out: Array[Button] = []
	for c: Node in _box.get_children():
		if c.has_meta("slots") and str(c.get_meta("slots")) == key:
			for b: Node in c.get_children():
				if b is Button and b.has_meta("pip"):
					out.append(b)
	return out
