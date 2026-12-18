class_name SePropsPc
extends SePropsBase
## A figure of the party (player character / party marker) selected: CHARACTER (linked character, "Open character"),
## TOKEN (name, picture, size, rotation, visible), SIGHT (vision, range, darkvision, carried light). The party lines up
## on the scene's start points at the first start (tool Start points, P) — start_point_info() describes one star.


func build() -> void:
	var it := item()
	if it.is_empty():
		return
	var cid := str(it.get("character_id", ""))
	if not cid.is_empty():
		var box := UI.hbox([UI.icon_rect("person-standing", 18, SeTool.COL_PC), UI.label(str(it.get("name", "")), "")], 8)
		(box.get_child(1) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		(box.get_child(1) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(UI.button(I18n.t("Open character"), "user", func() -> void: App.navigate("people", {"character_id": cid}), "Flat"))
		box.name = "CharacterRow"
		add_child(box)
	elif str(it.get("kind", "")) == "marker":
		note(self, I18n.t("The party marker stands for the party with physical miniatures: it sees and hears for them."))
	var sp: Array = ed.record().get("start_points", [])
	note(self, I18n.tf("At the scene's first start the party lines up on the start points ★1–★%d (tool Start points, P).", [sp.size()]) if not sp.is_empty()
		else I18n.t("No start points yet – the party stands at the party marker at the first start (tool Start points, P)."))
	var f := form()
	add_child(f)
	fold(f, I18n.t("Token"), I18n.t("only this scene"))
	f.text(I18n.t("Name"), "name")
	f.option(I18n.t("Type"), "kind", EdOps.tr_items(EdForms.TOKEN_KINDS))
	f.asset(I18n.t("Picture"), "asset_id", {"kind": "image", "category": ["token", "portrait"]}, I18n.t("Choose a token image"))
	f.spin(I18n.t("Size"), "size", 0.25, 12.0, 0.25, I18n.t(" cells"))
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 359.0, 1.0)
	f.check(I18n.t("Visible at the start"), "__visible")
	fold(f, I18n.t("Vision"))
	f.check(I18n.t("Has vision (reveals fog)"), "vision.enabled")
	f.spin(I18n.t("Vision range"), "vision.range", 0.0, 500.0, 1.0, I18n.t(" cells")).tooltip_text = I18n.t("0 = unlimited")
	f.spin(I18n.t("Darkvision"), "vision.darkvision", 0.0, 500.0, 1.0, I18n.t(" cells"))
	EdForms.token_light(f)
	f.end_fold()
	actions(self, [duplicate_button(), remove_button()])


## One start point of the scene (★n): {number, cell, level} for the Start points tool (package P4) / tests.
static func start_point_info(ed: SceneEditorView, index: int) -> Dictionary:
	var sp: Array = ed.record().get("start_points", [])
	if index < 0 or index >= sp.size() or not (sp[index] is Dictionary):
		return {}
	var p := Store.v2((sp[index] as Dictionary).get("pos", [0, 0]))
	var lv := str((sp[index] as Dictionary).get("level", ""))
	return {"number": index + 1, "cell": MapGeo.cell_of(p, ed.doc.get("grid", {})), "level": lv,
		"level_name": MapLevels.level_name(ed.doc, lv) if not lv.is_empty() else ""}
