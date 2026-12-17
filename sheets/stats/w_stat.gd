extends SheetWidget
## A calculated number of the template (design 4.4 "stat"): params.label ({lang: text}), params.value (a SheetFormula over
## the sheet's namespace, e.g. "@calc.carry"), params.unit, params.roll (optional dice template such as "1d20+{@mod.str}"
## – the value becomes a roll button). A formula that cannot be evaluated shows "—".

const H := preload("res://sheets/stats/stat_kit.gd")

var _value_box: HBoxContainer


func _build() -> void:
	var title := UI.label(SheetTemplate.text_of(params.get("label", ""), ""), "Small")
	title.name = "Title"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.custom_minimum_size.x = UI.s(60)
	_value_box = UI.hbox([], 4)
	_value_box.name = "Value"
	add_child(UI.hbox([title, _value_box], 8))


func refresh() -> void:
	if session == null or _value_box == null:
		return
	UI.clear(_value_box)
	var text := value_text()
	var roll := str(params.get("roll", "")).strip_edges()
	if not roll.is_empty():
		var f := SheetFormula.dice_text(roll, session.resolver())
		if bool(f.get("ok", false)):
			_value_box.add_child(H.roll_button(self, "formula:" + str(f["formula"]), text, str(f["formula"])))
			return
	var l := UI.label(text, "H3")
	l.name = "Number"
	_value_box.add_child(l)


## The shown value: the formula result with its unit, or "—".
func value_text() -> String:
	var src := str(params.get("value", "")).strip_edges()
	if src.is_empty():
		return "—"
	var r := SheetFormula.evaluate(src, session.resolver())
	if not bool(r.get("ok", false)) or r.get("value") == null:
		return "—"
	var v: Variant = r["value"]
	var t := ""
	if v is bool:
		t = I18n.t("yes") if v else I18n.t("no")
	else:
		t = PeopleUtil.num_text(Store.f(v))
	var unit := str(params.get("unit", "")).strip_edges()
	return t if unit.is_empty() else "%s %s" % [t, unit]
