extends SheetWidget
## Languages (design 4.4 "languages"): the languages of the rules (species, background, choices) as text with the deviation
## marker; with the rules helper on they are chosen in the assistants / issues bar. Free mode: one text field, an own
## value of the sheet (override "languages_text").

const H := preload("res://sheets/stats/stat_kit.gd")

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 4)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var text := str(H.eff(session, "languages_text")) if H.eff(session, "languages_text") != null else ""
	var title := UI.label(I18n.t("Languages"), "Small")
	if H.free_edit(self):
		var e := H.line(text, I18n.t("Common, Elvish, Dwarvish …"), func(t: String) -> void:
			H.report(session.set_value("languages_text", H.text_or_null(t))))
		e.name = "LanguagesEdit"
		var row := UI.hbox([e], 4)
		var there := WorldPrefs.languages(WorldPrefs.world_for(session.campaign_id()))
		if not there.is_empty():
			var pick := UI.icon_button("quote", I18n.t("Languages of the world"), Callable(), 16)
			pick.name = "WorldLanguages"
			pick.pressed.connect(func() -> void:
				var has := Array(text.split(",", false)).map(func(l: String) -> String: return l.strip_edges())
				UI.context_menu(pick, Array(there).map(func(l: String) -> Array:
					return [l, "", func() -> void:
						var now := has.filter(func(x: String) -> bool: return x != l) + ([] if has.has(l) else [l])
						H.report(session.set_value("languages_text", H.text_or_null(", ".join(PackedStringArray(now))))), {"check": true, "checked": has.has(l)}])))
			row.add_child(pick)
		var m := H.marker(self, "languages_text")
		if m != null:
			row.add_child(m)
		_body.add_child(title)
		_body.add_child(row)
		return
	var l := UI.paragraph(text if not text.is_empty() else "—")
	l.name = "LanguagesText"
	var row2 := UI.hbox([l], 4)
	var m2 := H.marker(self, "languages_text")
	if m2 != null:
		row2.add_child(m2)
	_body.add_child(title)
	_body.add_child(row2)
	var open := 0
	for c: Variant in H.arr(session.derived.get("choices_open")):
		if c is Dictionary and str((c as Dictionary).get("kind", "")) == "language":
			open += Store.i((c as Dictionary).get("n", 1), 1)
	if open > 0:
		_body.add_child(UI.muted(I18n.t("Languages still to choose: %d") % open, true))
