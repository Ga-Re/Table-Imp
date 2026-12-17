extends SheetWidget
## Death saving throws (design 4.4 "death_saves"): unfolds only while the character is dying (0 HP, tracks HP, not dead).
## It reads and writes the OPTIONAL top-level key `death_saves` {success, fail} that the phones use too (a missing key means
## "not dying"; healing erases it). Buttons: roll (d20 through the dice tray, the result is applied), success, failure,
## reset. Hook "death_box": the Collapsible (expanded only at 0 HP).

const H := preload("res://sheets/stats/stat_kit.gd")

var _box: Collapsible
var _state: Label
var _buttons: HFlowContainer


func _build() -> void:
	_state = UI.label("")
	_state.name = "DeathState"
	_state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buttons = UI.flow([
		H.roll_button(self, "death", I18n.t("Roll##death save"), I18n.t("Roll a death save (d20)")),
		UI.button(I18n.t("Success"), "check", func() -> void: death_step("success"), "Flat", I18n.t("Add a successful death save")),
		UI.button(I18n.t("Failure"), "x", func() -> void: death_step("fail"), "Flat", I18n.t("Add a failed death save")),
		UI.button("", "rotate-ccw", func() -> void: death_step("reset"), "Flat", I18n.t("Reset the death saves")),
	], 6)
	_buttons.visible = editable()
	_box = UI.collapsible(UI.vbox([UI.label(I18n.t("Death saves"), "Small"), _state, _buttons], 6), false)
	_box.name = "DeathBox"
	add_child(_box)


func refresh() -> void:
	if session == null or _box == null:
		return
	var doc := session.doc
	var dying := SheetActions.is_dying(doc)
	if _box.expanded != dying:
		_box.set_expanded(dying, is_inside_tree())
	if not dying:
		return
	var d := SheetActions.death_counts(doc)
	var s := int(d["success"])
	var f := int(d["fail"])
	var state := SheetActions.death_state(doc)
	var word := I18n.t("dying")
	var col := AppTheme.WARNING
	if state == "dead":
		word = I18n.t("dead – three failures")
		col = AppTheme.DANGER
	elif state == "stable":
		word = I18n.t("stable – three successes")
		col = AppTheme.SUCCESS
	_state.text = "%s %s   %s %s  · %s" % [I18n.t("Successes"), "●".repeat(s) + "○".repeat(3 - s), I18n.t("Failures"),
		"●".repeat(f) + "○".repeat(3 - f), word]
	_state.tooltip_text = I18n.t("%d of 3 successes, %d of 3 failures") % [s, f]
	_state.add_theme_color_override("font_color", col)
	var sit := H.situational(session, "death")
	if not sit.is_empty():
		_state.tooltip_text += "\n" + H.situational_text(sit)


func hook(hook_name: String) -> Object:
	if hook_name.trim_prefix("_") == "death_box":
		return _box
	return null


## One step (host hook _death_step): "success" | "fail" | "reset". Only while dying (SheetActions refuses otherwise).
func death_step(op: String) -> Dictionary:
	if session == null or (op != "reset" and not SheetActions.is_dying(session.doc)):
		return {"ok": false}
	return H.report(session.act("death_save", {"op": op}))
