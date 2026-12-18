extends "res://editor/tools/tool_note.gd"
## Note pin (K) — the scene's own note pins (only the GM sees them; never on the player display). Uses the map editor's
## note tool (click places a pin and selects it, click a pin selects / moves it, title / text / icon / linked note) on
## the scene's document: pins placed here are scene items (overlay add.notes); the map's own pins stay fixed (they can
## be selected and read, not moved or changed). The panel lists the scene's pins (select / show) and says how many the
## map brings along.
##
## Public (tests): place_at(p) -> id (inherited), scene_pins() -> Array, map_pin_count() -> int.

var kit: SeTool


func _init_tool() -> void:
	super._init_tool()
	kit = SeTool.new()
	kit.ed = ed
	kit.view = view
	kit.id = id


func se() -> SceneEditorView:
	return ed as SceneEditorView


func panel_info() -> String:
	return I18n.t("Note pins are only for you – never on the player display.")


func chip() -> Dictionary:
	return {"title": I18n.t("Note pin"), "text": I18n.t("Click on the map: set a pin – only you see it"), "color": SeTool.COL_NOTE}


func hint() -> String:
	return I18n.t("Note pin – click: set a pin of this scene (GM only) · click a pin: select / move it · double click: its properties · Esc: done")


func panel_follows_selection() -> bool:
	return true


## Doc edits (a pin placed / changed): the form refreshes itself; the list is rebuilt when nothing in the panel has the
## focus.
func refresh_panel() -> void:
	se().rebuild_options.call_deferred()


func scene_pins() -> Array:
	return ed.arr("note").filter(func(n: Variant) -> bool: return n is Dictionary and not se().is_map_item("note", str((n as Dictionary).get("id", ""))))


func map_pin_count() -> int:
	return ed.arr("note").size() - scene_pins().size()


## The base form edits the selected pin — a pin of the map only shows its values (the scene cannot change it).
func build_options(box: VBoxContainer) -> void:
	var cur := ed.single("note")
	if not cur.is_empty() and se().is_map_item("note", str(cur.get("id", ""))):
		var badge := UI.panel(UI.margin(UI.hbox([UI.icon_rect("lock", 14, SeTool.COL_STATE), UI.label(I18n.t("A pin of the map – change it in the map editor"), "")], 6), 0, 10, 6), "Inset")
		badge.name = "MapPinBadge"
		box.add_child(badge)
		kit.row(box, "map-pin", str(cur.get("title", "")), str(cur.get("text", "")).get_slice("\n", 0).left(80), [], SeTool.COL_NOTE)
	else:
		super.build_options(box)
		SeTool.narrow_options(box)
	var pins := scene_pins()
	var list := kit.section(box, I18n.tf("Note pins of this scene (%d)", [pins.size()]))
	list.name = "ScenePins"
	if pins.is_empty():
		kit.note(list, I18n.t("No pins of this scene yet – click on the map to set one."))
	for n: Dictionary in pins:
		var nid := str(n.get("id", ""))
		var sel_b := UI.icon_button("mouse-pointer-2", I18n.t("Select"), func() -> void: ed.select([{"kind": "note", "id": nid}]), 15)
		var show := UI.icon_button("crosshair", I18n.t("Show##map"), func() -> void: kit.show_item("note", nid), 15)
		var r := kit.row(list, "map-pin", str(n.get("title", I18n.t("Note pin"))), str(n.get("text", "")).get_slice("\n", 0).left(60), [sel_b, show], SeTool.COL_NOTE)
		r.name = "Pin_" + nid
	var mp := map_pin_count()
	if mp > 0:
		kit.note(list, I18n.tf("%d pins come from the map – they are there in every scene.", [mp]) if mp != 1 else I18n.t("1 pin comes from the map – it is there in every scene."))
