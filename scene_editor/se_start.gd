class_name SeStart
extends Control
## Start screen of the scene editor (no scene open, e.g. App.navigate("scene_editor") from a saved "last view"):
## "Choose a scene" — the recently changed scenes of the active campaign (all campaigns when none is active), each with
## its campaign › session and map; a click opens it in the scene editor. Without scenes: a pointer to the campaigns.

const MAX_ROWS := 14

var ed: SceneEditorView
var _list: VBoxContainer
var _empty: Control
var _sub: Label


func setup(p_ed: SceneEditorView) -> void:
	ed = p_ed


func _ready() -> void:
	name = "SceneStart"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sub = UI.muted("", true)
	_sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list = UI.vbox([], 6)
	_list.name = "SceneRows"
	_empty = UI.empty_state("film", tr("No scenes yet"), tr("A scene belongs to a session of a campaign. Create one there – or in the map editor with “+ New scene with this map”."),
		tr("Open campaigns"), func() -> void: App.navigate("campaigns"))
	_empty.name = "NoScenes"
	var head := UI.header(tr("Choose a scene"), [UI.button(tr("Open campaigns"), "scroll", func() -> void: App.navigate("campaigns"))],
		tr("The scene editor sets up one scene on its map: figures, areas, triggers and the states of the map."))
	var body := UI.vbox([head, _sub, UI.scroll(UI.margin(_list, 0, 0, 4)), _empty], 12)
	(body.get_child(2) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.full_rect(UI.margin(body, 20)))
	refresh()


## Recent scenes, most recently changed first: [{scene, where, map}] (the active campaign's, else every campaign's).
static func recent(limit: int = MAX_ROWS) -> Array[Dictionary]:
	var cid := AppLinks.context_campaign()
	var camps: Array = [cid] if not Campaigns.get_campaign(cid).is_empty() else Campaigns.list_campaigns().map(func(c: Dictionary) -> String: return str(c["id"]))
	var all: Array[Dictionary] = []
	for c: Variant in camps:
		for se: Dictionary in Campaigns.list_sessions(str(c)):
			for sc: Dictionary in Campaigns.list_scenes(str(c), str(se["id"])):
				all.append(sc)
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("updated", "")) > str(b.get("updated", "")))
	var out: Array[Dictionary] = []
	for sc in all.slice(0, limit):
		var mid := str(sc.get("map_id", ""))
		out.append({"scene": sc, "where": EdScenes.where(sc), "map": str(Library.get_item(mid).get("name", "")) if not mid.is_empty() else ""})
	return out


func refresh() -> void:
	if _list == null:
		return
	UI.clear(_list)
	var rows := recent()
	var cid := AppLinks.context_campaign()
	var camp := Campaigns.get_campaign(cid)
	_sub.text = (tr("Recent scenes of “%s”") % str(camp.get("name", ""))) if not camp.is_empty() else tr("Recent scenes of all campaigns")
	_sub.visible = not rows.is_empty()
	_empty.visible = rows.is_empty()
	for r: Dictionary in rows:
		_list.add_child(_row(r))


func _row(r: Dictionary) -> Control:
	var sc: Dictionary = r["scene"]
	var sid := str(sc["id"])
	var title := UI.label(str(sc.get("title", "")), "")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var meta := str(r["where"])
	meta += "  ·  " + ((tr("Map: %s") % str(r["map"])) if not str(r["map"]).is_empty() else tr("no map yet"))
	var sub := UI.label(meta, "Small")
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sub.add_theme_color_override("font_color", AppTheme.MUTED)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var col := UI.vbox([title, sub], 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var open := UI.button(tr("Set up"), "film", func() -> void: ed.open({"scene_id": sid}), "", tr("Open this scene in the scene editor"))
	open.name = "Open_" + sid
	open.disabled = str(sc.get("map_id", "")).is_empty()
	if open.disabled:
		open.tooltip_text = tr("This scene has no map yet – choose one on the scene page.")
	var row := UI.panel(UI.margin(UI.hbox([UI.icon_rect("film", 18, AppTheme.ACCENT), col, open], 10), 0, 12, 8), "Card")
	row.name = "Scene_" + sid
	return row
