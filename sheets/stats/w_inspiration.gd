extends SheetWidget
## Heroic Inspiration (2024) / Inspiration (2014) – the template's label "inspiration" (design 4.4 "inspiration"). A switch
## that writes sheet.inspiration through the session (SheetActions.set_inspiration).

const H := preload("res://sheets/stats/stat_kit.gd")

var _toggle: CheckButton


func _build() -> void:
	var title := session.template.label("inspiration", I18n.t("Heroic Inspiration")) if session.template != null else I18n.t("Heroic Inspiration")
	_toggle = UI.toggle(title, false, func(on: bool) -> void:
		if on != bool(SheetDoc.dig(session.doc, ["sheet", "inspiration"])):
			H.report(session.act("set_inspiration", {"on": on})))
	_toggle.name = "Inspiration"
	_toggle.disabled = not editable()
	_toggle.tooltip_text = I18n.t("Gives advantage on one d20 test (spend it when you roll).")
	add_child(_toggle)


func refresh() -> void:
	if session == null or _toggle == null:
		return
	var on := bool(SheetDoc.dig(session.doc, ["sheet", "inspiration"]))
	if _toggle.button_pressed != on:
		_toggle.set_pressed_no_signal(on)
