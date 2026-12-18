extends Node
## Scene-editor package P1: the map editor's new shell and the pieces the scene editor shares.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapeditor_shell_test.gd
##
## A  rail (EdRail): sections + order of the approved preview, short labels + key hints, the active row, accordion,
##    icon strip at a narrow window, footer "Set up a scene …"
## B  retired letters (T N F I Z G) choose no tool; the off-rail tools still work through set_tool
## C  dock: Properties (tool options + inspector) · Layers · Assets; the former tab ids map onto it
## D  quick bar: grid / snap / animation are VIEW settings (document + history untouched, settings remembered), ⇧G = view
##    grid, pan mode (a left press pans, the tool gets nothing), select, fit; bottom-centre banners stand above it
## E  MapView view APIs: set_animations_enabled freezes light flicker, set_pan_mode
## F  map settings window: opens at a section, six sections in order, nav, trace images (add / edit / remove = undo
##    steps), levels, closes with the editor; context menu + inspector point to it
## G  scenes of the map: count on the menu button, create a scene with this map (+ a new session), the menu rows, opening
##    navigates to the scene editor view, the new-scene dialog, the rail footer
## H  the hint for maps that still hold tokens / areas
## I  a subclass that replaces the shell (no top bar / status bar / quick bar / start screen, its own tools, flat rail):
##    every editor path survives the missing controls (null guards for package P3)
## J  package P3: the map editor has no scene mode any more — {scene_id} is redirected to the scene editor view

var failures := 0
var checks := 0
var ed: MapEditorView
var _navs: Array = []


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(str(a) == str(b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func key(code: Key, shift: bool = false) -> bool:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.shift_pressed = shift
	return ed.handle_key(e)


func _on_nav(view_id: String, args: Dictionary) -> void:
	_navs.append([view_id, args])


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	App.navigate_requested.connect(_on_nav)
	var doc := Model.map("Crossing", 3000, 2000)
	var lt := Model.light()
	lt["id"] = "torch1"
	lt["pos"] = [500.0, 500.0]
	lt["anim"] = {"type": "torch", "speed": 1.0, "intensity": 0.5}
	doc["lights"] = [lt]
	var item := Library.create_item("map", "Crossing", {"doc": doc})
	var mid := str(item["id"])
	ed = MapEditorView.new()
	ed.size = Vector2(1600, 900)
	add_child(ed)
	await frames(3)
	check(ed.open_map(mid), "fixture: the map opens")
	await frames(3)
	_rail()
	_keys()
	await _dock()
	await _quickbar()
	await _view_apis()
	await _settings(mid)
	await _scenes(mid)
	await _hint(mid)
	await _scene_mode(mid)
	ed.queue_free()
	await frames(2)
	await _subclass()
	App.navigate_requested.disconnect(_on_nav)
	print("mapeditor_shell: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- A

func _rail() -> void:
	var rail := ed.find_child("ToolRail", true, false) as EdRail
	check(rail != null and rail.accordion, "(A) the map editor has an accordion rail")
	if rail == null:
		return
	var heads: Array = []
	for g: Dictionary in ed.tool_groups():
		heads.append(str(g["id"]))
	eq(heads, ["terrain", "build", "furnish", "light", "annotate"], "(A) the sections in the order of the preview")
	ed.sync_rail_layout(1800.0)
	var sel := rail.buttons.get("select") as Button
	check(sel != null and sel.text == I18n.t("Select##rail"), "(A) the select row is labelled")
	var wall := rail.buttons.get("wall") as Button
	check(wall != null and (wall.get_node("Key") as Label).text == "W", "(A) a row shows its key hint")
	check(rail.buttons.get("stairs") != null and not (rail.buttons["stairs"].get_node("Key") as Label).visible, "(A) stairs: no key hint")
	ed.set_tool("wall")
	check(wall.button_pressed and rail.active() == "wall", "(A) the active row is pressed")
	check((rail.folds["build"] as Collapsible).is_expanded() and not (rail.folds["terrain"] as Collapsible).is_expanded(), "(A) only the active section is open")
	rail.group_opened.emit("terrain")
	eq(ed.tool.id, "terrain", "(A) a section head activates its last tool")
	check((rail.folds["terrain"] as Collapsible).is_expanded(), "(A) …and unfolds the section")
	rail.tool_picked.emit("door")
	eq(ed.tool.id, "door", "(A) a row picks its tool")
	# icon strip at a narrow window, labels again when wide
	check(ed.sync_rail_layout(900.0), "(A) narrow: icon strip")
	check(wall.text.is_empty() and rail.custom_minimum_size.x <= UI.s(EdRail.COMPACT_W) + 0.5, "(A) the strip shows icons only")
	check(not ed.sync_rail_layout(1800.0), "(A) wide: labelled rail")
	check(wall.text == I18n.t("Wall") and rail.custom_minimum_size.x >= UI.s(EdRail.FULL_W) - 0.5, "(A) labels are back")
	check(rail.footer != null and rail.footer_button.text == I18n.t("Set up a scene …"), "(A) the footer offers the scene editor")
	ed.set_tool("select")
	await _rail_height()


## P8: a flat rail with a text footer (the scene editor's) in a short window — the footer's text folds away so the rows
## fit, the scroll shows a bar if they still do not, and the text comes back when there is room.
func _rail_height() -> void:
	var defs: Array = []
	for i in 14:
		defs.append({"id": "t%d" % i, "label": "Tool %d" % i, "icon": "circle", "key": ""})
	var r := EdRail.new().setup({"accordion": false, "top": [defs[0]], "groups": [
		{"id": "a", "title": "A", "tools": defs.slice(1, 7)}, {"id": "b", "title": "B", "tools": defs.slice(7)}],
		"footer": {"title": "The map is fixed", "icon": "lock", "text": "Walls, doors and the picture belong to the map. Change them in the map editor; every scene on this map follows."}})
	var host := Control.new()
	host.size = Vector2(300, 2000)
	add_child(host)
	host.add_child(r)
	r.position = Vector2.ZERO
	r.size = Vector2(UI.s(EdRail.FULL_W), 2000)
	await frames(4)
	check(not r.footer_folded(), "(A) tall: the rail footer shows its text")
	var sc := r.find_child("RailScroll", true, false) as ScrollContainer
	eq(sc.vertical_scroll_mode, ScrollContainer.SCROLL_MODE_AUTO, "(A) rows that do not fit show a scrollbar")
	var rows_h := (sc.get_child(0) as Control).get_combined_minimum_size().y
	r.size = Vector2(r.size.x, rows_h + r.footer.size.y * 0.6)
	await frames(4)
	check(r.footer_folded(), "(A) short: the footer's text folds away")
	check(r.footer.is_visible_in_tree(), "(A) …the footer's title stays")
	var area := sc.get_global_rect()
	var hidden: Array = []
	for id: String in r.buttons:
		var br := (r.buttons[id] as Control).get_global_rect()
		if br.end.y > area.end.y + 0.5:
			hidden.append(id)
	check(hidden.is_empty(), "(A) every row is inside the visible rail (cut off: %s)" % str(hidden))
	eq(r.footer_fold_level(), 1, "(A) …only the text folded")
	r.size = Vector2(r.size.x, rows_h + UI.s(12))
	await frames(4)
	eq(r.footer_fold_level(), 2, "(A) very short: a text-only footer is hidden")
	check(not r.footer.visible, "(A) …the footer box is gone")
	r.size = Vector2(r.size.x, 2000)
	await frames(4)
	check(not r.footer_folded(), "(A) tall again: the text is back")
	host.queue_free()
	await frames(1)

# ---------------------------------------------------------------- B

func _keys() -> void:
	for k: Key in [KEY_T, KEY_N, KEY_F, KEY_I, KEY_Z]:
		ed.set_tool("select")
		key(k)
		eq(ed.tool.id, "select", "(B) the retired letter %s chooses no tool" % OS.get_keycode_string(k))
	for tid: String in ["token", "region", "fog", "image", "trace", "grid"]:
		ed.set_tool(tid)
		eq(ed.tool.id, tid, "(B) set_tool still reaches " + tid)
		check(ed._rail.active() == tid and not ed._rail.buttons.values().any(func(b: Button) -> bool: return b.button_pressed), "(B) no row is pressed for " + tid)
	ed.set_tool("select")
	key(KEY_W)
	eq(ed.tool.id, "wall", "(B) W = wall")
	key(KEY_S)
	eq(ed.tool.id, "sound", "(B) S = sound source")
	ed.set_tool("select")

# ---------------------------------------------------------------- C

func _dock() -> void:
	var pages := ed.get("_dock") as AppTabPages
	eq(Array(pages.keys()), ["props", "layers", "assets"], "(C) three tabs")
	ed.show_dock_tab("layers")
	eq(ed.dock_tab(), "layers", "(C) layers")
	ed.show_dock_tab("tool")
	eq(ed.dock_tab(), "props", "(C) 'tool' = Properties")
	ed.show_dock_tab("assets")
	ed.focus_inspector()
	eq(ed.dock_tab(), "props", "(C) focus_inspector = Properties")
	var props := pages.page("props")
	check(props.find_child("ToolTitle", true, false) != null and props.find_child("inspector", true, false) != null, "(C) tool options and the inspector on one page")
	check(props.find_child("MapSettingsHint", true, false) != null, "(C) the pointer to the map settings")
	ed.set_tool("wall")
	check((ed.get("_opt_title") as Label).text.begins_with(I18n.t("Tool: %s").replace("%s", "")), "(C) the heading names the tool")
	check(ed._opt_box.get_child_count() > 0, "(C) the wall options are built")
	ed.select([{"kind": "light", "id": "torch1"}])
	await frames(2)
	var insp := ed.get("_inspector") as EdInspector
	insp.rebuild()
	check(insp.get("_form") != null, "(C) the inspector shows the selected light below the options")
	# P8: focus_inspector brings the inspector's TOP into view (a tall inspector is not bottom-aligned)
	var old_size := ed.size
	ed.size = Vector2(1600, 560)
	ed.set_tool("select")
	ed.show_dock_tab("tool")
	await frames(3)
	var psc := ed.get("_props_scroll") as ScrollContainer
	eq(psc.scroll_vertical, 0, "(C) 'tool' shows the top of Properties")
	ed.focus_inspector()
	await frames(4)
	var top := int(insp.position.y)
	check(psc.scroll_vertical <= top and top < psc.scroll_vertical + int(psc.size.y) - UI.s(20), "(C) focus_inspector shows the inspector's top (scroll %d, top %d, page %d)" % [psc.scroll_vertical, top, int(psc.size.y)])
	ed.size = old_size
	ed.clear_selection()
	ed.set_tool("select")
	# P8: the map editor makes no tokens — its Assets tab has no "Tokens" chip and "All" leaves creatures out
	var assets := pages.page("assets")
	check(assets.find_child("AssetTab_Tokens", true, false) == null, "(C) no Tokens chip in the map editor's Assets tab")
	check(assets.find_child("AssetTab_Objects", true, false) != null and assets.find_child("AssetTab_All", true, false) != null, "(C) the other chips stay")
	var all_kinds: Array = []
	for t: Array in ed.asset_tabs():
		if str(t[0]) == "All":
			all_kinds = (t[1] as Dictionary)["kind"]
	check(not all_kinds.is_empty() and not all_kinds.has("creature") and all_kinds.has("image"), "(C) 'All' without creatures, token pictures stay (%s)" % str(all_kinds))
	eq(ed.asset_tabs().size(), MapEditorView.ASSET_TABS.size() - 1, "(C) one chip fewer than the scene editor's")

# ---------------------------------------------------------------- D

func _quickbar() -> void:
	var qb := ed.quick_bar()
	check(qb != null and qb.get_parent() == ed.map_host, "(D) the quick bar is on the canvas")
	if qb == null:
		return
	check(ed.map_host.has_meta(LibActionBanner.RESERVE_META) and Store.f(ed.map_host.get_meta(LibActionBanner.RESERVE_META)) > 0.0, "(D) the bottom strip is reserved")
	var before := JSON.stringify(ed.doc)
	var undo_before := ed.hist.can_undo()
	qb.press("grid")
	check(not ed.view_grid and not bool(ed.view.effective_grid().get("visible", true)), "(D) grid off hides the grid in the view")
	check(JSON.stringify(ed.doc) == before and ed.hist.can_undo() == undo_before, "(D) …without touching the document or the history")
	eq(App.get_setting("editor_qb_grid", true), false, "(D) …remembered as a view setting")
	check(key(KEY_G, true) and ed.view_grid and qb.get_state()["grid"], "(D) ⇧G switches the view grid back on")
	check(JSON.stringify(ed.doc) == before, "(D) ⇧G leaves the document alone")
	# P8: working on the grid shows the hidden view grid again (the grid tool, the Grid section, "Show grid")
	ed.set_view_grid(false)
	ed.set_tool("grid")
	check(ed.view_grid and bool(ed.view.effective_grid().get("visible", true)), "(D) the grid tool shows the hidden view grid")
	ed.set_tool("select")
	ed.set_view_grid(false)
	ed.map_panel.set_grid("unit", "m")
	check(not ed.view_grid, "(D) a grid unit change keeps the view grid hidden")
	ed.map_panel.set_grid("opacity", 0.5)
	check(ed.view_grid, "(D) changing the grid's look in Map settings shows it")
	ed.set_view_grid(false)
	ed.set_grid_visible(true)
	check(ed.view_grid, "(D) the map's own 'Show grid' shows it here too")
	ed.undo()
	ed.undo()
	before = JSON.stringify(ed.doc)
	qb.press("snap")
	check(not ed.snap_on and App.get_setting("editor_qb_snap", true) == false, "(D) snap off")
	check(ed.snap(Vector2(123, 77)) == Vector2(123, 77), "(D) snapping is off for the tools")
	key(KEY_S, true)
	check(ed.snap_on and qb.get_state()["snap"], "(D) ⇧S on again, the bar follows")
	qb.press("anim")
	check(not ed.anim_on and not ed.view.animations_enabled and App.get_setting("editor_qb_anim", true) == false, "(D) animation off")
	qb.press("anim")
	check(ed.view.animations_enabled, "(D) animation on")
	# pan mode: a left press pans, the tool gets nothing
	ed.set_tool("wall")
	qb.press("pan")
	check(ed.is_pan_mode() and ed.view.pan_mode and qb.get_state()["mode"] == "pan", "(D) pan mode")
	var got := []
	var cb := func(e: InputEvent, _p: Vector2) -> void:
		if e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			got.append(e)
	ed.view.map_input.connect(cb)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = Vector2(300, 300)
	ed.view._gui_input(mb)
	check(got.is_empty() and ed.view.is_panning(), "(D) in pan mode the press pans and reaches no tool")
	mb = mb.duplicate()
	mb.pressed = false
	ed.view._gui_input(mb)
	ed.view.map_input.disconnect(cb)
	check(not ed.view.is_panning(), "(D) release ends the drag")
	ed.set_tool("door")
	check(not ed.is_pan_mode(), "(D) choosing a tool ends pan mode")
	qb.press("pan")
	key(KEY_ESCAPE)
	check(not ed.is_pan_mode() and ed.tool.id == "door", "(D) Esc ends pan mode (the tool stays)")
	ed.set_tool("select")
	qb.press("pan")
	key(KEY_V)
	check(not ed.is_pan_mode() and ed.tool.id == "select" and qb.get_state()["mode"] == "select", "(D) V ends pan mode also when select is active")
	qb.press("pan")
	qb.press("select")
	check(not ed.is_pan_mode() and ed.tool.id == "select" and qb.get_state()["mode"] == "select", "(D) Select: the select tool, pan off")
	qb.press("fit")
	# bottom-centre banners stand above the bar
	var b := LibActionBanner.show_on(ed.map_host, "x", "y", Callable(), 0.0)
	check(b != null and b.offset_bottom < -UI.s(18) - 1.0, "(D) an action banner keeps clear of the quick bar")
	if b != null:
		b.queue_free()
	await frames(1)

# ---------------------------------------------------------------- E

func _view_apis() -> void:
	await frames(2)
	ed.view.refresh_culling()
	await frames(2)
	check(bool(ed.view.get("_animated")), "(E) the torch flickers")
	ed.set_animations(false)
	ed.view.refresh_culling()
	await frames(2)
	check(not bool(ed.view.get("_animated")), "(E) animations off: nothing advances")
	ed.set_animations(true)
	ed.view.refresh_culling()
	await frames(2)
	check(bool(ed.view.get("_animated")), "(E) on again")
	# P8: the particles of composites freeze with the animations (they run their own process)
	var c := Model.composite("Torch")
	c["components"] = [Model.component("sprite"), Model.component("light"), Model.component("particles")]
	MapAssets.register_composite("shell-torch", c)
	var o := Model.map_object("shell-torch")
	o["pos"] = [800.0, 800.0]
	ed.add_items("o", [{"kind": "object", "item": o}], false)
	ed.view.flush_updates()
	await frames(2)
	var on := ed.view.get_item_node("object", str(o["id"])) as MapObject
	var parts: Array = on.composite.particles if on != null and on.composite != null else []
	check(not parts.is_empty(), "(E) fixture: the torch has particles")
	ed.set_animations(false)
	check(parts.all(func(p: CPUParticles2D) -> bool: return p.process_mode == Node.PROCESS_MODE_DISABLED), "(E) animations off freezes the particles")
	ed.view.rebuild()
	ed.view.flush_updates()
	await frames(2)
	on = ed.view.get_item_node("object", str(o["id"])) as MapObject
	parts = on.composite.particles if on != null and on.composite != null else []
	check(not parts.is_empty() and parts.all(func(p: CPUParticles2D) -> bool: return p.process_mode == Node.PROCESS_MODE_DISABLED), "(E) a composite built while animations are off is frozen too")
	ed.set_animations(true)
	check(parts.all(func(p: CPUParticles2D) -> bool: return p.process_mode == Node.PROCESS_MODE_INHERIT), "(E) on again: the particles run")
	ed.undo()
	ed.view.set_pan_mode(true)
	eq(ed.view.mouse_default_cursor_shape, Control.CURSOR_MOVE, "(E) pan mode cursor")
	ed.view.set_pan_mode(false)
	eq(ed.view.mouse_default_cursor_shape, Control.CURSOR_ARROW, "(E) normal cursor")

# ---------------------------------------------------------------- F

func _settings(mid: String) -> void:
	var w := ed.map_settings()
	check(w != null and not w.visible, "(F) the settings window exists, hidden")
	ed.show_map_properties("grid")
	await frames(3)
	check(w.visible and w.current_section() == "grid", "(F) opens at the grid section")
	check(w.title.contains("Crossing"), "(F) the title names the map")
	var nav := w.find_child("Nav_grid", true, false) as Button
	check(nav != null and nav.button_pressed, "(F) the nav marks the section")
	# P8: the last sections cannot scroll to the top — a nav click keeps its highlight at the end of the scroll
	for k: String in ["sounds", "tv"]:
		(w.find_child("Nav_" + k, true, false) as Button).pressed.emit()
		await frames(4)
		eq(w.current_section(), k, "(F) nav '%s' stays highlighted after the scroll" % k)
		check((w.find_child("Nav_" + k, true, false) as Button).button_pressed, "(F) …its nav button is marked (%s)" % k)
	(w.find_child("Nav_grid", true, false) as Button).pressed.emit()
	await frames(4)
	eq(w.current_section(), "grid", "(F) back at the grid section")
	var keys: Array = []
	for c in ed.map_panel.find_children("Section_*", "", true, false):
		keys.append(str(c.name).trim_prefix("Section_"))
	eq(keys, ["background", "grid", "trace", "size", "tv", "sounds"], "(F) six sections in order")
	check(ed.map_panel.is_section_open("general"), "(F) the former 'general' maps to Size & levels")
	check(ed.map_panel.find_child("Levels", true, false) != null and ed.map_panel.find_child("AddLevel", true, false) != null, "(F) the levels in Size & levels")
	check(ed.map_panel.find_child("GridFineTune", true, false) != null, "(F) the grid can be fine-tuned on the map")
	(ed.map_panel.find_child("GridFineTune", true, false) as Button).pressed.emit()
	eq(ed.tool.id, "grid", "(F) …with the grid tool")
	ed.set_tool("select")
	# trace images
	var pic := Library.create_item("image", "Sketch", {"meta": {"w": 600, "h": 400}})
	var tid := ed.map_panel.add_trace(str(pic["id"]))
	check(not tid.is_empty() and not ed.find("trace", tid).is_empty(), "(F) add a trace image")
	ed.map_panel.rebuild()
	check(ed.map_panel.find_child("Trace_" + tid, true, false) != null, "(F) its card in the Trace image section")
	ed.undo()
	check(ed.find("trace", tid).is_empty(), "(F) adding is one undo step")
	ed.redo()
	ed.map_panel.remove_trace(tid)
	check(ed.find("trace", tid).is_empty(), "(F) remove")
	ed.undo()
	check(not ed.find("trace", tid).is_empty(), "(F) remove is undoable")
	# the map's own "show grid" lives here (document data, one undo step)
	ed.map_panel.set_grid("visible", false)
	check(not bool(ed.doc["grid"]["visible"]), "(F) the map's own grid switch")
	# gate P1: the window has its own keyboard focus — ⌘Z / ⇧⌘Z typed there reach the editor's history
	var kz := InputEventKey.new()
	kz.keycode = KEY_Z
	kz.pressed = true
	kz.meta_pressed = true
	w.call("_on_window_input", kz)
	check(bool(ed.doc["grid"]["visible"]), "(F) ⌘Z in the window undoes")
	kz.shift_pressed = true
	w.call("_on_window_input", kz)
	check(not bool(ed.doc["grid"]["visible"]), "(F) ⇧⌘Z in the window redoes")
	ed.undo()
	# context menu + inspector
	var found := false
	for e: Dictionary in ed.context_entries(Vector2(2900, 1900)):
		if str(e.get("text", "")) == I18n.t("Map settings …"):
			found = true
	check(found, "(F) the map's context menu opens the map settings")
	(w.find_child("CloseSettings", true, false) as Button).pressed.emit()
	check(not w.visible, "(F) Close hides the window")
	ed.show_map_properties()
	ed.visible = false
	await frames(1)
	check(not w.visible, "(F) the window hides with its editor")
	ed.visible = true
	await frames(1)
	ed.show_dock_tab("map")
	check(w.visible, "(F) the former 'map' tab id opens the window")
	w.hide()
	check(mid == ed.map_id, "(F) still on the map")

# ---------------------------------------------------------------- G

func _scenes(mid: String) -> void:
	var menu := ed.find_child("ScenesMenu", true, false) as MenuButton
	ed.fit_topbar(3000.0)   # the whole bar (a narrow one shortens the button)
	check(menu != null and menu.text == I18n.t("Scenes with this map (%d)") % 0, "(G) no scene yet (%s)" % (menu.text if menu != null else "-"))
	var c := Campaigns.create_campaign("Grauwacht")
	var se := Campaigns.create_session(str(c["id"]), "Bridge")
	var sc := ed.create_scene_with_map(str(c["id"]), str(se["id"]), "Ambush at the bridge")
	check(not sc.is_empty() and str(sc["map_id"]) == mid and str(sc["session_id"]) == str(se["id"]), "(G) a scene with this map")
	await frames(2)
	eq(ed.scene_count(), 1, "(G) counted")
	ed.fit_topbar(3000.0)
	check(menu.text == I18n.t("Scenes with this map (%d)") % 1, "(G) the button shows the count")
	var sc2 := ed.create_scene_with_map(str(c["id"]), EdScenes.NEW_SESSION, "")
	check(not sc2.is_empty() and str(sc2["session_id"]) != str(se["id"]) and str(sc2["title"]) == "Crossing", "(G) a new session + the map name as title")
	await frames(2)
	var rows := ed.scene_list.entries()
	eq(rows.size(), 2, "(G) two rows in the menu")
	check(rows.any(func(r: Dictionary) -> bool: return str(r["title"]) == "Ambush at the bridge" and str(r["meta"]).begins_with("Grauwacht › ")), "(G) a row names campaign › session")
	_navs.clear()
	ed.open_in_scene_editor(str(sc["id"]))
	var want := MapEditorView.SCENE_EDITOR_VIEW
	check(_navs.size() == 1 and str(_navs[0][0]) == want and str((_navs[0][1] as Dictionary).get("scene_id", "")) == str(sc["id"]), "(G) opening navigates to %s {scene_id} (%s)" % [want, str(_navs)])
	check(ed.create_scene_with_map("nope", "", "x").is_empty(), "(G) an unknown campaign creates nothing")
	var d := ed.new_scene_dialog()
	check(d != null and d.find_child("Campaign", true, false) is OptionButton and d.find_child("Session", true, false) is OptionButton and d.find_child("Title", true, false) is LineEdit, "(G) the dialog asks campaign, session, title")
	if d != null:
		var sess := d.find_child("Session", true, false) as OptionButton
		check((sess.get_meta("values") as Array).has(EdScenes.NEW_SESSION), "(G) …or a new session")
		d.queue_free()
	# the rail footer with two scenes: the menu (headless: nothing pops up, no navigation)
	_navs.clear()
	ed.setup_scene()
	check(_navs.is_empty(), "(G) several scenes: the footer shows the menu, it does not navigate")
	await frames(1)

# ---------------------------------------------------------------- H

func _hint(mid: String) -> void:
	var hint := ed.find_child("SceneHint", true, false) as Control
	check(hint == null or not hint.visible, "(H) no hint for a map without tokens / areas")
	var t := Model.token("Bandit")
	t["pos"] = [800.0, 800.0]
	ed.add_items("token", [{"kind": "token", "item": t}])
	await frames(2)
	hint = ed.find_child("SceneHint", true, false) as Control
	check(hint != null and hint.visible, "(H) a map with a token shows the hint")
	check(hint != null and hint.find_child("SceneFromMap", true, false) != null, "(H) …with 'Create a scene from this map'")
	ed.undo()
	await frames(2)
	check(not hint.visible, "(H) gone with the token")
	check(mid == ed.map_id, "(H) still on the map")
	# package P2's migration: a new scene takes the map's tokens as its start setup, the editor reloads the map file
	var t2 := Model.token("Captain")
	t2["pos"] = [900.0, 900.0]
	ed.add_items("token", [{"kind": "token", "item": t2}])
	await frames(2)
	check(hint.visible, "(H) the hint is back with a new token")
	var c := Campaigns.create_campaign("Hint")
	var se := Campaigns.create_session(str(c["id"]), "S")
	var sc := ed.create_scene_with_map(str(c["id"]), str(se["id"]), "From the hint")
	await frames(2)
	check(not sc.is_empty() and ed.arr("token").is_empty(), "(H) the token left the map file (migrated into the scene)")
	check(not hint.visible, "(H) …and the hint is gone")
	check(not str(Campaigns.find_scene(str(sc["id"])).get("map_id", "")).is_empty(), "(H) the scene is saved with the map")

# ---------------------------------------------------------------- J

func _scene_mode(mid: String) -> void:
	var c := Campaigns.create_campaign("Legacy")
	var se := Campaigns.create_session(str(c["id"]), "One")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Old scene")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	_navs.clear()
	ed.open({"scene_id": str(sc["id"])})
	await frames(2)
	check(not ed.scene.active() and ed.map_id == mid, "(J) the map editor stays on its map file")
	check(_navs.size() == 1 and str(_navs[0][0]) == MapEditorView.SCENE_EDITOR_VIEW and str((_navs[0][1] as Dictionary).get("scene_id", "")) == str(sc["id"]), "(J) {scene_id} is redirected to the scene editor (%s)" % str(_navs))
	_navs.clear()
	check(not ed.open_scene(str(sc["id"])) and not ed.scene.active(), "(J) open_scene refuses in the map editor …")
	check(_navs.size() == 1 and str(_navs[0][0]) == MapEditorView.SCENE_EDITOR_VIEW, "(J) … and navigates to the scene editor")
	check(ed.find_child("SceneCaption", true, false) == null and ed.find_child("EditBase", true, false) == null, "(J) no scene caption / 'Edit the map itself' in the map editor's top bar")

# ---------------------------------------------------------------- I

class _Shell extends MapEditorView:
	func tool_defs() -> Array:
		return [{"id": "select", "title": "Select##tool", "label": "Select##rail", "key": KEY_V, "icon": "mouse-pointer-2"},
			{"id": "measure", "title": "Measure", "label": "Measure", "key": KEY_M, "icon": "ruler"},
			{"id": "note", "title": "Note pin", "label": "Note pin", "key": KEY_K, "icon": "map-pin"}]

	func tool_groups() -> Array:
		return [{"id": "check", "title": "Check", "icon": "ruler", "tools": ["measure"]}, {"id": "notes", "title": "Notes", "icon": "map-pin", "tools": ["note"]}]

	func rail_accordion() -> bool:
		return false

	func rail_footer() -> Dictionary:
		return {}

	func _build_topbar() -> Control:
		return null

	func _build_statusbar() -> Control:
		return null

	func _build_quickbar() -> QuickBar:
		return null

	func _build_start() -> Control:
		return null


func _subclass() -> void:
	var sh := _Shell.new()
	ed = sh
	add_child(sh)
	await frames(2)
	eq(sh.tools.keys().size(), 3, "(I) only the subclass' tools are loaded")
	var rail := sh.find_child("ToolRail", true, false) as EdRail
	check(rail != null and not rail.accordion and rail.footer == null, "(I) a flat rail without footer")
	sh.load_doc(Model.map("Shell", 1000, 800))
	await frames(2)
	check(sh.has_map(), "(I) a document opens without top bar / status bar / start screen")
	key(KEY_M)
	eq(sh.tool.id, "measure", "(I) the subclass' keys")
	key(KEY_W)
	eq(sh.tool.id, "measure", "(I) the map editor's keys are not there")
	sh.set_tool("note")
	check(rail.buttons["note"].button_pressed, "(I) the flat rail marks the tool")
	eq(sh.fit_topbar(500.0), 0.0, "(I) fit_topbar without a bar")
	sh.set_snap(false)
	sh.set_view_grid(false)
	sh.set_player_preview(true)
	sh.set_player_preview(false)
	sh.refresh_hint()
	sh.set_job_text("x")
	sh.mark_dirty()
	sh.save_now(true)
	sh.show_map_properties("grid")
	await frames(1)
	sh.map_settings().hide()
	sh.close_map()
	check(not sh.has_map(), "(I) close without a start screen")
	sh.queue_free()
	await frames(1)
