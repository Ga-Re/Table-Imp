class_name SeProps
extends RefCounted
## The properties of the selection in the scene editor (Select tool, approved previews SeAuswahlNsc / SeAuswahlAsset):
## which panel a selection gets, its header and hint chip. Pure dispatch + texts; the panels are SeProps* classes.
##
##   SeProps.what(ed) -> String        none | multi | npc | enemy | pc | state | asset | area | note | token
##   SeProps.head(ed) -> Dictionary    {icon, title, info, badge, badge_color} of the panel header
##   SeProps.chip(ed) -> Dictionary    {title, text, color} of the hint chip on the canvas
##   SeProps.build(ed, box) -> Control the panel (SePropsBase subclass or the "nothing selected" box) added to box

const ICONS := {"npc": "user", "enemy": "swords", "pc": "person-standing", "asset": "box", "area": "pentagon", "note": "map-pin",
	"token": "user", "multi": "mouse-pointer-2", "none": "mouse-pointer-2"}


## What the selection is (the panel it gets).
static func what(ed: SceneEditorView) -> String:
	if ed.sel.is_empty():
		return "none"
	if ed.sel.size() > 1:
		return "multi"
	var kind := str(ed.sel[0]["kind"])
	var id := str(ed.sel[0]["id"])
	if ed.is_map_item(kind, id):
		return "state"
	return what_item(kind, ed.find(kind, id))


## The panel of the scene's own item.
static func what_item(kind: String, it: Dictionary) -> String:
	match kind:
		"token":
			if not str(it.get("npc_id", "")).is_empty() or str(it.get("kind", "")) == "npc":
				return "npc"
			if bool(it.get("unknown", false)) or str(it.get("kind", "")) == "monster":
				return "enemy"
			return "pc"
		"object", "light", "sound":
			return "asset"
		"region":
			return "area"
		"note":
			return "note"
	return "token"


static func _title(ed: SceneEditorView) -> String:
	var kind := str(ed.sel[0]["kind"])
	var it := ed.find(kind, str(ed.sel[0]["id"]))
	if kind == "token" and not str(it.get("npc_id", "")).is_empty():
		var npc := NpcStore.get_npc(str(it["npc_id"]))
		if not npc.is_empty():
			return str(npc.get("name", ""))
	return EdInspector.title_of(kind, it)


static func head(ed: SceneEditorView) -> Dictionary:
	var w := what(ed)
	match w:
		"none":
			return {"icon": "mouse-pointer-2", "title": I18n.t("Select##tool"), "info": I18n.t("Properties of what you click on the map."), "badge": "V"}
		"multi":
			return {"icon": "mouse-pointer-2", "title": I18n.tf("Selection: %d items", [ed.sel.size()]),
				"info": I18n.t("What you change here applies to every selected item of this scene.")}
	var kind := str(ed.sel[0]["kind"])
	var title := I18n.tf("Selection: %s", [_title(ed)])
	match w:
		"state":
			return {"icon": EdOps.kind_icon(kind), "title": title, "info": I18n.t("Properties of what you click on the map."),
				"badge": I18n.t("from the map"), "badge_color": SeTool.COL_STATE}
		"npc":
			return {"icon": "user", "title": title, "info": I18n.t("What comes from the wiki applies everywhere – the rest only in this scene."),
				"badge": I18n.t("NPC##tool"), "badge_color": SeTool.COL_NPC}
		"enemy":
			return {"icon": "swords", "title": title, "info": I18n.t("A figure of this scene – its type comes from the bestiary."),
				"badge": I18n.t("Enemy"), "badge_color": SeTool.COL_ENEMY}
		"pc":
			return {"icon": "person-standing", "title": title, "info": I18n.t("A figure of the party in this scene."),
				"badge": I18n.t("Party##scene"), "badge_color": SeTool.COL_PC}
		"asset":
			return {"icon": EdOps.kind_icon(kind), "title": title, "info": I18n.t("Exists only in this scene – everything can be changed."),
				"badge": I18n.t("Scene asset"), "badge_color": AppTheme.SUCCESS}
		"area":
			return {"icon": "pentagon", "title": title, "info": I18n.t("Players never see areas. Triggers react when figures enter them."),
				"badge": I18n.t("Area##tool"), "badge_color": SeTool.COL_AREA}
		"note":
			return {"icon": "map-pin", "title": title, "info": I18n.t("Only you see note pins – never the players."),
				"badge": I18n.t("Note pin"), "badge_color": SeTool.COL_NOTE}
	return {"icon": EdOps.kind_icon(kind), "title": title, "info": ""}


static func chip(ed: SceneEditorView) -> Dictionary:
	var w := what(ed)
	match w:
		"none":
			return {"title": I18n.t("Select##tool"), "text": I18n.t("Click a figure, area or asset: its properties on the right"), "color": AppTheme.ACCENT}
		"multi":
			return {"title": I18n.tf("%d selected", [ed.sel.size()]), "text": I18n.t("Drag: move the scene's own items · Del: remove them"), "color": AppTheme.ACCENT}
		"state":
			return {"title": I18n.tf("Selection: %s · from the map", [_title(ed)]), "text": I18n.t("Fixed on the map – here only its state at the start"), "color": SeTool.COL_STATE}
	var col: Color = {"npc": SeTool.COL_NPC, "enemy": SeTool.COL_ENEMY, "pc": SeTool.COL_PC, "area": SeTool.COL_AREA, "note": SeTool.COL_NOTE}.get(w, AppTheme.ACCENT)
	return {"title": I18n.tf("Selection: %s", [_title(ed)]), "text": I18n.t("Drag: move · handles: size & rotation · Del: remove"), "color": col}


## Build the panel of the selection into `box`; returns it (has refresh() when it is a SePropsBase).
static func build(ed: SceneEditorView, box: VBoxContainer) -> Control:
	var w := what(ed)
	var p: SePropsBase = null
	var kind := str(ed.sel[0]["kind"]) if not ed.sel.is_empty() else ""
	var id := str(ed.sel[0]["id"]) if not ed.sel.is_empty() else ""
	match w:
		"none":
			var n := _nothing(ed)
			box.add_child(n)
			return n
		"multi":
			p = SePropsMulti.new()
		"state":
			p = SePropsState.new()
		"npc":
			p = SePropsNpc.new()
		"enemy":
			p = SePropsEnemy.new()
		"pc":
			p = SePropsPc.new()
		"asset":
			p = SePropsAsset.new()
		"area":
			p = SePropsArea.new()
		"note":
			p = SePropsNote.new()
		_:
			p = SePropsPc.new()
	p.name = "Props_" + w
	box.add_child(p)
	p.setup(ed, kind, id)
	return p


## Nothing selected: what Select does and "map or scene?".
static func _nothing(ed: SceneEditorView) -> Control:
	var v := UI.vbox([], 10)
	v.name = "Props_none"
	SePropsBase.note(v, I18n.t("Click a figure, an area or an asset on the map – its properties appear here. ⇧ click selects several."))
	var t := UI.label(I18n.t("Map or scene?").to_upper(), "Small")
	t.add_theme_color_override("font_color", AppTheme.MUTED)
	v.add_child(t)
	var a := UI.vbox([UI.hbox([UI.icon_rect("lock", 14, SeTool.COL_STATE), UI.label(I18n.t("From the map"), "")], 6)], 2)
	SePropsBase.note(a, I18n.t("In every scene of this map. Here only its state: on / off, open / closed. Everything else in the map editor."))
	var b := UI.vbox([UI.hbox([UI.icon_rect("sparkles", 14, AppTheme.SUCCESS), UI.label(I18n.t("Scene asset"), "")], 6)], 2)
	SePropsBase.note(b, I18n.t("Only in this scene. Everything can be changed. New ones with the tool Assets (O)."))
	v.add_child(UI.panel(UI.margin(UI.vbox([a, UI.sep(), b], 8), 0, 10, 8), "Inset"))
	var n_tokens := ed.arr("token").filter(func(t2: Variant) -> bool: return t2 is Dictionary and not ed.is_map_item("token", str((t2 as Dictionary).get("id", "")))).size()
	SePropsBase.note(v, I18n.tf("This level: %d figures, %d areas, %d note pins of the scene.", [n_tokens,
		ed.arr("region").filter(func(r: Variant) -> bool: return r is Dictionary and not ed.is_map_item("region", str((r as Dictionary).get("id", "")))).size(),
		ed.arr("note").filter(func(r: Variant) -> bool: return r is Dictionary and not ed.is_map_item("note", str((r as Dictionary).get("id", "")))).size()]))
	return v

