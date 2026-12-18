class_name SePropsArea
extends SePropsBase
## A scene AREA selected (region of this scene): name, colour, revealed at the start, note; the triggers that react to it
## (SceneFlow.triggers_of_area) with a jump into the flow; footer. Players never see areas.


func build() -> void:
	var f := form()
	add_child(f)
	f.text(I18n.t("Name"), "name")
	f.color(I18n.t("Colour"), "color")
	f.check(I18n.t("Revealed at the start"), "revealed", I18n.t("The fog over the area is lifted when the scene starts"))
	f.multiline(I18n.t("Note"), "note", 60.0)
	var trig := SceneFlow.triggers_of_area(ed.record().get("triggers", []), id)
	var box := UI.vbox([], 4)
	box.name = "AreaTriggers"
	var t := UI.label(I18n.t("Triggers").to_upper() + "   ·  %d" % trig.size(), "Small")
	t.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(t)
	if trig.is_empty():
		note(box, I18n.t("No trigger reacts to this area yet – add one in the flow (A)."))
	for tr2: Variant in trig:
		if tr2 is Dictionary:
			var b := UI.button(str((tr2 as Dictionary).get("name", "")), "zap", func() -> void: ed.set_tool("flow"), "Chip")
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			box.add_child(b)
	add_child(box)
	actions(self, [duplicate_button(), remove_button()])
