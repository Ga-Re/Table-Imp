extends "res://editor/tools/tool_select.gd"
## Select (V) in the scene editor — the map editor's select tool with the scene's rules: items of the map are selectable
## (to show and change their STATE) but locked (no move / rotate / resize / delete: SceneEditorView.is_locked), the
## map's structure is not pickable at all (SceneEditorView.pickable_kinds). The right panel shows the PROPERTIES of the
## selection (scene_editor/props/, SeProps): NPC, enemy / "?" figure, player character, map item (state card), scene
## asset (light / sound / object), area, note pin, several items.

var _props: Control


func panel_follows_selection() -> bool:
	return true


func panel_head() -> Dictionary:
	if aligning():
		return {}
	return SeProps.head(ed as SceneEditorView)


func chip() -> Dictionary:
	return SeProps.chip(ed as SceneEditorView)


func hint() -> String:
	if aligning() or not _mode.is_empty():
		return super.hint()
	var se := ed as SceneEditorView
	if ed.sel.size() == 1:
		var k := str(ed.sel[0]["kind"])
		var nm := EdInspector.title_of(k, ed.find(k, str(ed.sel[0]["id"])))
		if se.is_map_item(k, str(ed.sel[0]["id"])):
			return I18n.tf("Select – “%s” belongs to the map: only its state in this scene can change · Esc: clear the selection", [nm])
		return I18n.tf("Select – “%s” belongs to this scene: drag to move it, change everything on the right · Esc: clear the selection", [nm])
	return I18n.t("Select – click a figure, area or asset: its properties on the right · ⇧ click: several · Esc: clear the selection")


func build_options(box: VBoxContainer) -> void:
	_props = null
	if aligning():
		super.build_options(box)
		return
	_props = SeProps.build(ed as SceneEditorView, box)


func refresh_panel() -> void:
	if _props != null and is_instance_valid(_props) and _props.has_method("refresh"):
		_props.call("refresh")


## Select-all (⌘A) never takes the map's items here (they cannot be moved anyway).
func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if mod(m, "cmd") and e.keycode == KEY_A and not aligning():
		var se := ed as SceneEditorView
		var own: Array = []
		for k: Variant in pick_kinds(false):
			for it: Variant in ed.arr(str(k)):
				if it is Dictionary and not se.is_map_item(str(k), str((it as Dictionary).get("id", ""))):
					own.append({"kind": str(k), "id": str((it as Dictionary).get("id", ""))})
		ed.select(own)
		return true
	return super.on_key(e, m)
