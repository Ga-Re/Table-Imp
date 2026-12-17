extends SheetWidget
## Class resources (template "resources", design 4.4): every trackable resource of derived.resources (Second Wind, Channel
## Divinity, Rage, Bardic Inspiration, lineage spells per long rest …) with use pips – or a counter for large pools such as
## Lay on Hands – and when it comes back (short / long rest). Using and regaining go through session.act("use_resource").

## Pools larger than this show a counter instead of pips.
const PIP_LIMIT := 10

var _list: VBoxContainer
var _status: Label


func _build() -> void:
	_list = UI.vbox([], 4)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.resources") or s.begins_with("sheet.levels") or s == "abilities" or s.begins_with("sheet.feats") or s.begins_with("sheet.species"):
			return true
	return false


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	for r: Variant in session.derived.get("resources", []):
		if r is Dictionary and Store.i((r as Dictionary).get("max", 0)) > 0:
			_list.add_child(_row(r))
	if _list.get_child_count() == 0:
		_list.add_child(UI.muted(I18n.t("No class resources."), true))


func _row(r: Dictionary) -> Control:
	var rid := str(r.get("id", ""))
	var mx := Store.i(r.get("max", 0))
	var used := Store.i(r.get("used", 0))
	var box := UI.vbox([], 2)
	box.set_meta("resource", rid)
	var line := UI.hbox([], 6)
	box.add_child(line)
	var nm := UI.label(str(r.get("name", session.name_of("feature", rid))), "Bold")
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(nm)
	line.add_child(UI.label("%d/%d" % [mx - used, mx], "Small"))
	var can := editable()
	if mx <= PIP_LIMIT:
		var p := SheetGearUI.pips(mx, used, can, func(delta: int) -> void: use(rid, delta))
		p.name = "Pips"
		box.add_child(p)
	else:
		var minus := UI.button("−1", "", func() -> void: use(rid, 1), "Flat", I18n.t("Use one"))
		var plus := UI.button("+1", "", func() -> void: use(rid, -1), "Flat", I18n.t("Regain one"))
		minus.disabled = not can or used >= mx
		plus.disabled = not can or used <= 0
		line.add_child(minus)
		line.add_child(plus)
	var back := ""
	match str(r.get("reset", "")):
		"short":
			back = I18n.t("Back after a short or long rest")
		"short_one":
			back = I18n.t("One back after a short rest, all after a long rest")
		"long":
			back = I18n.t("Back after a long rest")
	if not back.is_empty() and place != "play":
		box.add_child(SheetGearUI.detail(back))
	return box


## delta > 0 uses, delta < 0 regains. -> the action result.
func use(rid: String, delta: int) -> Dictionary:
	var res := session.act("use_resource", {"id": rid, "delta": delta})
	SheetGearUI.report(_status, res)
	return res
