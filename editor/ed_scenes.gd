class_name EdScenes
extends RefCounted
## Scenes of the open map in the map editor (scene-editor package P1):
##   * the top bar menu "Scenes with this map (N) ▾" — open one of them in the scene editor,
##   * "+ New scene with this map" — asks campaign / session / title, creates the scene with this map, opens it,
##   * the rail footer "Set up a scene …" (no scene → new, one → open it, several → the menu),
##   * the hint on the canvas while the map itself still holds tokens or free areas ("Create a scene from this map";
##     areas of rooms / buildings are map content, F1).
## Scenes open in the view SCENE_EDITOR_VIEW ("scene_editor", package P3: SceneEditorView).

const NEW_SESSION := "__new_session"

var ed: MapEditorView
var hint: PanelContainer
var _hint_lbl: Label
var _dismissed: Dictionary = {}     # map id -> true: the hint was closed for this map (until the app restarts)


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed

# ================================================================ data

## The map file the scenes are about ("" = none / not in the library).
func map_id() -> String:
	return ed.edited_map_id() if not ed.doc.is_empty() else ""


## Every scene that uses the open map, most recently changed first.
func list() -> Array[Dictionary]:
	var out := EdScene.scenes_using(map_id())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("updated", "")) > str(b.get("updated", "")))
	return out


## "Campaign › Session" of a scene.
static func where(sc: Dictionary) -> String:
	var c := Campaigns.get_campaign(str(sc.get("campaign_id", "")))
	var se := Campaigns.get_session(str(sc.get("campaign_id", "")), str(sc.get("session_id", "")))
	var sname := str(se.get("title", ""))
	if sname.is_empty():
		sname = I18n.t("Session %d") % Store.i(se.get("number", 0))
	return "%s › %s" % [str(c.get("name", "")), sname]


## Menu rows: [{id, title, meta}] (the scenes of this map).
func entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for sc: Dictionary in list():
		out.append({"id": str(sc["id"]), "title": str(sc.get("title", "")), "meta": where(sc)})
	return out

# ================================================================ open / create

## Opens a scene in the scene editor view (the map editor saves when it hides).
static func open_scene(scene_id: String) -> void:
	if scene_id.is_empty():
		return
	App.navigate(MapEditorView.SCENE_EDITOR_VIEW, {"scene_id": scene_id})


## The map editor (not the scene editor) that has the map file `map_id` open (null = none; a hidden cached view counts).
static func map_editor_for(map_id: String) -> MapEditorView:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null or map_id.is_empty():
		return null
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MapEditorView:
			var e := n as MapEditorView
			if not e.scene_shell() and e.map_id == map_id and e.has_map():
				return e
			continue
		stack.append_array(n.get_children())
	return null


## Creates a scene in campaign / session (NEW_SESSION = a new session) that uses the open map. Returns the scene ({} when
## it could not be created: no map, unknown campaign).
func create(campaign_id: String, session_id: String, title: String) -> Dictionary:
	var mid := map_id()
	if mid.is_empty() or Campaigns.get_campaign(campaign_id).is_empty():
		return {}
	if ed.dirty or ed.fog_dirty:
		ed.save_sync()   # the scene composes the map file from disk
		if ed.dirty or ed.fog_dirty:
			App.toast(I18n.t("The map could not be saved."), "error")
			return {}
	var sid := session_id
	if sid == NEW_SESSION or Campaigns.get_session(campaign_id, sid).is_empty():
		sid = str(Campaigns.create_session(campaign_id).get("id", ""))
	var t := title.strip_edges()
	if t.is_empty():
		t = str(Library.get_item(mid).get("name", I18n.t("New scene")))
	var sc := Campaigns.create_scene(campaign_id, sid, t)
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var report := _adopt(sc)
	if not report.is_empty():
		Campaigns.save_scene(sc)   # the migration may have added a start point (at the party marker) to the record
		if int(report.get("tokens", 0)) + int(report.get("regions", 0)) > 0 and not ed.scene.active() and ed.map_id == mid:
			ed.open_map(mid)   # the map file changed on disk (its tokens / areas went into the scene)
	return sc


## SceneMigration.adopt_map_for_new_scene when the map file still holds scene content: its report ({tokens, regions,
## …}), {} when there was nothing to move.
static func _adopt(sc: Dictionary) -> Dictionary:
	if not SceneMigration.scene_needs_migration(sc):
		return {}
	return SceneMigration.adopt_map_for_new_scene(sc)


## "Set up a scene …": no scene with this map → the new-scene dialog; one → open it; several → the scenes menu.
func setup() -> void:
	if map_id().is_empty():
		App.toast(I18n.t("Save the map in the library first."), "warning")
		return
	var all := list()
	if all.is_empty():
		dialog()
	elif all.size() == 1:
		open_scene(str(all[0]["id"]))
	else:
		ed.show_scenes_menu()


## The dialog of "+ New scene with this map": campaign, session (or a new one), title. Returns it (tests) or null when
## there is no campaign (a short dialog points to the campaigns then).
func dialog() -> AcceptDialog:
	if map_id().is_empty():
		App.toast(I18n.t("Save the map in the library first."), "warning")
		return null
	var camps := Campaigns.list_campaigns()
	if camps.is_empty():
		var msg := UI.paragraph(I18n.t("There is no campaign yet. A scene belongs to a session of a campaign – create a campaign first."))
		return UI.dialog(ed, I18n.t("New scene with this map"), UI.margin(msg, 4), func() -> void: App.navigate("campaigns"), I18n.t("Open campaigns"))
	var items: Array = []
	for c: Dictionary in camps:
		items.append([str(c.get("name", "")), str(c["id"])])
	var cur := AppLinks.context_campaign()
	if Campaigns.get_campaign(cur).is_empty():
		cur = str(camps[0]["id"])
	var camp := UI.option(items, cur)
	camp.name = "Campaign"
	var sess := UI.option([])
	sess.name = "Session"
	var fill := func(cid: String) -> void:
		var rows: Array = []
		for se: Dictionary in Campaigns.list_sessions(cid):
			var t := str(se.get("title", ""))
			rows.append(["%d · %s" % [Store.i(se.get("number", 0)), t if not t.is_empty() else I18n.t("Session %d") % Store.i(se.get("number", 0))], str(se["id"])])
		rows.append([I18n.t("+ New session"), NEW_SESSION])
		var last := Campaigns.list_sessions(cid)
		UI.option_set_items(sess, rows, str(last[last.size() - 1]["id"]) if not last.is_empty() else NEW_SESSION)
	fill.call(cur)
	camp.item_selected.connect(func(_i: int) -> void: fill.call(str(UI.option_value(camp))))
	var title := UI.line_edit(I18n.t("Title of the scene"), str(Library.get_item(map_id()).get("name", "")))
	title.name = "Title"
	for c: Control in [camp, sess]:
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		(c as OptionButton).clip_text = true
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var note := UI.muted(I18n.t("The scene uses this map as its fixed base. Tokens, areas, fog and music are set up in the scene editor."), true)
	note.theme_type_variation = "Small"
	var box := UI.vbox([UI.form_row(I18n.t("Campaign"), camp, 96), UI.form_row(I18n.t("Session"), sess, 96), UI.form_row(I18n.t("Title"), title, 96), note], 8)
	box.name = "NewSceneForm"
	var d := UI.dialog(ed, I18n.t("New scene with this map"), box, func() -> void:
		var sc := create(str(UI.option_value(camp)), str(UI.option_value(sess)), title.text)
		if sc.is_empty():
			App.toast(I18n.t("The scene could not be created."), "error")
			return
		App.toast(I18n.t("Scene “%s” created.") % str(sc.get("title", "")), "success")
		open_scene(str(sc["id"])), I18n.t("Create and open"), 460)
	d.register_text_enter(title)
	return d

# ================================================================ hint on the canvas

## Scene content the map FILE itself holds (every level): tokens + FREE areas. Areas of rooms / buildings (their group
## is shared with walls of the same level, SceneRules.is_room_region) are map content and do not count (F1).
func leftovers() -> int:
	if ed.doc.is_empty():
		return 0
	return SceneRules.scene_content_count(ed.doc)


## Shows / hides the hint (top left of the canvas) for a library map that still holds tokens or areas.
func sync_hint(banner_busy: bool) -> void:
	var mid := ed.map_id
	var want := not ed.doc.is_empty() and not mid.is_empty() and not ed.scene.active() and not banner_busy \
		and not _dismissed.has(mid) and leftovers() > 0
	if not want:
		if hint != null:
			hint.visible = false
		return
	if hint == null:
		_build_hint()
	_hint_lbl.text = I18n.t("This map still holds tokens or areas. They belong in a scene now – a scene keeps them as its start setup.")
	hint.visible = true
	hint.reset_size()
	_place_hint()


func _build_hint() -> void:
	_hint_lbl = UI.label("", "Small")
	_hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_lbl.custom_minimum_size.x = UI.s(240)
	_hint_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var go := UI.button(I18n.t("Create a scene from this map"), "film", func() -> void: dialog(), "Primary")
	go.name = "SceneFromMap"
	var close := UI.icon_button("x", I18n.t("Close"), func() -> void:
		_dismissed[ed.map_id] = true
		hint.visible = false, 14)
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var col := UI.vbox([_hint_lbl, go], 6)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	go.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	hint = UI.panel(UI.hbox([UI.icon_rect("info", 16, AppTheme.INFO), col, close], 8), "Overlay")
	hint.name = "SceneHint"
	hint.position = UI.sv(12, 12)
	hint.custom_minimum_size.x = UI.s(320)
	ed.map_host.add_child(hint)
	for c: Control in [ed.map_host, hint, ed.map_host.get_node_or_null("LevelBar")]:
		if c != null:
			c.resized.connect(_place_hint)


## On a narrow canvas the hint goes below the level bar, never over it.
func _place_hint() -> void:
	var bar := ed.map_host.get_node_or_null("LevelBar") as Control
	var meets := bar != null and bar.visible and UI.s(12) + hint.size.x + UI.s(8) > bar.position.x
	hint.position = Vector2(UI.s(12), bar.position.y + bar.size.y + UI.s(8) if meets else UI.s(12))
