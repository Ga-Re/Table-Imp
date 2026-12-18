extends Node
## Scene editor shell (package P3): SceneEditorView, its rail / panel / top bar / status bar, the states-only rule on the
## edit paths, the scene record (scene.json) and the Select tool's property panels — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_editor_test.gd
## A  start screen with empty args ("Choose a scene": recent scenes of the active campaign), smoke of open({})
## B  open a scene: rail = decision 3 (rows + key hints + small-caps sections + text footer), quick bar prefix "scene_qb_",
##    top bar (breadcrumb, map chip, Edit the map ↗, Test run (P6), Start in play ▶), status bar, hint chip
## C  every rail tool: its script in scene_editor/tools/, letter key switches to it, its panel skeleton (title + one
##    explanation line + sections) and hint chip
## D  map items: locked (no drag / nudge / delete / duplicate / reorder / ⌘G), structure not pickable (plain walls),
##    doors pickable; the state toggle works (state card, set_item_state, run_map_action) and is one undo step
## E  scene assets are fully editable (form edit of a light, move, delete); add_items refuses walls
## F  save writes only what SceneRules allows (+ the transient test figure never) and scene.json npc_ids / record keys
##    (edit_record undo / redo, only changed keys written, external record changes merged)
## G  the Select panel per selection kind: none, npc, enemy (+ "Set type"), pc, state, asset, area, note, multi
## H  "Start in play ▶": saves and starts the scene in Play; the TV hold while the running scene is edited
## I  context menu: state actions + "Edit in the map editor ↗" for map items, remove / duplicate for scene items
## J  fit_topbar at the minimum window; the rail folds to an icon strip

var failures := 0
var checks := 0
var ed: SceneEditorView
var _navs: Array = []


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _on_nav(id: String, args: Dictionary) -> void:
	_navs.append([id, args])


func _key(code: Key, shift: bool = false, cmd: bool = false) -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	k.shift_pressed = shift
	k.meta_pressed = cmd
	return k


func _wall(x: float, id: String, door: int = 0) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 100.0], [x, 700.0]]
	w["door"] = door
	return w


func _tok(id: String, kind: String, pos: Array, extra: Dictionary = {}) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["kind"] = kind
	t["pos"] = pos
	t.merge(extra, true)
	return t


## The widest control chain (diagnostics of the width checks).
func _widest(n: Node, depth: int = 0) -> String:
	var best: Control = null
	for ch in n.get_children():
		if ch is Control and (ch as Control).visible and (best == null or (ch as Control).get_combined_minimum_size().x > best.get_combined_minimum_size().x):
			best = ch
	if best == null or depth > 24:
		return "·"
	var txt := ""
	if best is Label or best is Button:
		txt = " “%s”" % str(best.get("text")).left(40)
	return "%s(%s %d%s) > %s" % [best.name, best.get_class(), int(best.get_combined_minimum_size().x), txt, _widest(best, depth + 1)]


func _panel_has(node_name: String) -> bool:
	return ed.panel.find_child(node_name, true, false) != null


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	App.navigate_requested.connect(_on_nav)
	# ---- fixture: a map with walls, a door, lights, an object; a campaign with a scene; an NPC
	var doc := Model.map("Bridge", 2400, 1600)
	doc["walls"] = [_wall(300, "w_plain"), _wall(900, "w_door", Model.DOOR_DOOR)]
	var lamp := Model.light()
	lamp["id"] = "lamp"
	lamp["name"] = "Bridge lantern"
	lamp["pos"] = [600.0, 400.0]
	doc["lights"] = [lamp]
	var snd := Model.sound("")
	snd["id"] = "mill_snd"
	snd["pos"] = [1200.0, 400.0]
	doc["sounds"] = [snd]
	var obj := Model.map_object("crate")
	obj["id"] = "crate"
	obj["pos"] = [1500.0, 900.0]
	doc["objects"] = [obj]
	var mid := str(Library.create_item("map", "Bridge", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("Curse")
	var se := Campaigns.create_session(str(c["id"]), "Session 4")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Ambush at the bridge")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var sdir := Campaigns.scene_dir(sc)
	var npc := NpcStore.create("Mira", {"attitude": "friendly", "occupation": "Ferrywoman", "secret": "Told the bandits the way."})
	var npc_id := str(npc.get("id", ""))
	check(not npc_id.is_empty(), "fixture: NPC created")
	App.set_setting("campaigns_selection", {"campaign_id": str(c["id"])})
	var h0 := FileAccess.get_md5(Library.doc_path(mid))

	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)

	# ---------------------------------------------------------------- A start screen
	ed.open({})
	await frames(1)
	check(not ed.has_map(), "(A) no scene: the start screen")
	var start: Control = ed.find_child("SceneStart", true, false)
	check(start != null and start.visible, "(A) the start screen is shown")
	check(ed.find_child("Scene_" + sid, true, false) != null, "(A) the scene is listed among the recent scenes")
	var rows := SeStart.recent()
	check(rows.size() == 1 and str((rows[0]["scene"] as Dictionary)["id"]) == sid and str(rows[0]["map"]) == "Bridge", "(A) recent(): scene + map name")
	var open_btn: Button = ed.find_child("Open_" + sid, true, false)
	check(open_btn != null and not open_btn.disabled, "(A) 'Set up' opens it")
	open_btn.pressed.emit()
	await frames(2)

	# ---------------------------------------------------------------- B shell
	check(ed.has_map() and ed.scene.active() and ed.scene.scene_id() == sid, "(B) the scene is open")
	eq(ed.quickbar_prefix(), "scene_qb_", "(B) quick bar settings are the scene editor's")
	check(ed.quick_bar() != null, "(B) the quick bar is on the canvas")
	var rail: EdRail = ed.find_child("ToolRail", true, false)
	check(rail != null and not rail.accordion, "(B) the rail is flat")
	var want := {"select": "V", "lineup": "U", "enemy": "G", "npc": "N", "start": "P", "asset": "O", "flow": "A", "area": "R",
		"states": "T", "fog": "F", "music": "M", "note": "K", "testfig": "X"}
	for tid: String in want:
		var b: Button = rail.buttons.get(tid)
		check(b != null, "(B) rail row %s" % tid)
		eq(ed.tool_key_text(tid), str(want[tid]), "(B) key of %s" % tid)
	for gid: String in ["figures", "furnish", "flow", "map", "mood", "notes", "check"]:
		check(rail.heads.has(gid), "(B) rail section %s" % gid)
	eq(rail.buttons.size(), want.size(), "(B) exactly the tools of decision 3")
	var foot: Control = rail.find_child("RailFooter", true, false)
	check(foot != null and rail.footer_button == null and (rail.find_child("RailFooterTitle", true, false) != null), "(B) the rail footer is a text box (the map is fixed)")
	var crumb: Label = ed.find_child("Breadcrumb", true, false)
	check(crumb != null and crumb.text.contains("Curse") and crumb.text.contains("Ambush at the bridge"), "(B) breadcrumb (%s)" % (crumb.text if crumb else ""))
	var chip_lbl: Label = ed.find_child("MapChipLabel", true, false)
	check(chip_lbl != null and chip_lbl.text.contains("Bridge"), "(B) map chip")
	var trun: Button = ed.find_child("TestRun", true, false)
	check(trun != null and not trun.disabled and trun.toggle_mode and not trun.tooltip_text.is_empty(), "(B) 'Test run' (package P6: enabled toggle, tooltip)")
	check(ed.find_child("StartInPlay", true, false) != null and ed.find_child("EditMap", true, false) != null, "(B) Start in play / Edit the map")
	var save_lbl: Label = ed.find_child("SaveState", true, false)
	check(save_lbl != null and not save_lbl.text.is_empty(), "(B) save state")
	ed.mouse_map = Vector2(250, 150)
	ed.call("_update_status_pos")
	var pos_lbl: Label = ed.find_child("StatusPos", true, false)
	check(pos_lbl != null and pos_lbl.text.contains("%"), "(B) status bar: cell · zoom (%s)" % (pos_lbl.text if pos_lbl else ""))
	check(not (ed.find_child("StatusHint", true, false) as Label).text.is_empty(), "(B) status bar: the tool hint")
	check(bool(ed.hint_chip()["visible"]) and not str(ed.hint_chip()["title"]).is_empty(), "(B) the hint chip on the canvas")
	check(ed.map_settings() == null, "(B) no map settings window (the map is fixed)")

	# ---------------------------------------------------------------- C every tool
	for tid: String in want:
		check(ResourceLoader.exists("res://scene_editor/tools/tool_%s.gd" % tid), "(C) script of %s" % tid)
		check(ed.handle_key(_key(OS.find_keycode_from_string(str(want[tid])))), "(C) key %s" % want[tid])
		eq(ed.tool.id, tid, "(C) key %s selects %s" % [want[tid], tid])
		check(not ed.panel_title().is_empty(), "(C) %s: panel title" % tid)
		check(ed.panel.body.get_child_count() > 0, "(C) %s: panel content" % tid)
		check(not str(ed.hint_chip()["title"]).is_empty(), "(C) %s: hint chip" % tid)
	ed.set_tool("lineup")
	check(_panel_has("Groups") and _panel_has("Party") and _panel_has("NotPlaced") and _panel_has("AlsoAtStart"), "(C) line-up skeleton (groups, party, not placed, also at the start)")
	ed.set_tool("enemy")
	check(_panel_has("TypeFromBestiary") and _panel_has("PlaceAs") and _panel_has("SavedGroups") and _panel_has("QuickWithoutType"), "(C) enemies skeleton (1 type, 2 place as, saved groups, quick)")
	ed.set_tool("npc")
	check(_panel_has("AtThisPlace") and _panel_has("MoreOfWorld"), "(C) NPC skeleton")
	ed.set_tool("flow")
	check(_panel_has("StartCard") and _panel_has("Triggers") and _panel_has("Areas") and _panel_has("Mood"), "(C) flow skeleton (start, triggers, areas, mood)")
	ed.set_tool("states")
	check(_panel_has("ChangedStates") and _panel_has("TimeOfDay"), "(C) doors & lights skeleton")
	ed.set_tool("testfig")
	check(_panel_has("Figure") and _panel_has("Readouts") and _panel_has("TriggersHere"), "(C) test figure skeleton")
	ed.set_tool("select")

	# ---------------------------------------------------------------- D map items: locked, states work
	var kinds: Array = (ed.tool as EdTool).call("pick_kinds")
	check(not kinds.has("wall") and kinds.has("door") and not kinds.has("image") and not kinds.has("path"), "(D) pickable: doors yes, plain walls / images / paths no (%s)" % str(kinds))
	var hits: Array = ed.view.pick(Vector2(300, 400), kinds, {})
	check(not hits.any(func(h: Dictionary) -> bool: return str(h["id"]) == "w_plain"), "(D) a click on a plain wall picks nothing of it")
	check(ed.is_map_item("light", "lamp") and ed.is_locked("light", ed.find("light", "lamp")), "(D) the map light is locked")
	ed.select([{"kind": "light", "id": "lamp"}])
	await frames(2)
	check(not ed.begin_move(Vector2(600, 400)), "(D) no drag")
	ed.nudge_selection(Vector2.RIGHT, false)
	eq(ed.find("light", "lamp")["pos"], [600.0, 400.0], "(D) no nudge")
	ed.delete_selection()
	check(not ed.find("light", "lamp").is_empty(), "(D) no delete")
	eq(ed.duplicate_selection().size(), 0, "(D) no duplicate")
	var v_before := ed.hist.ur.get_version()
	ed.reorder_selection(true)
	ed.group_selection(true)
	ed.set_locked_selection(true)
	eq(ed.hist.ur.get_version(), v_before, "(D) reorder / group / lock do nothing to a map item")
	check(ed.panel_title().contains("Bridge lantern"), "(D) panel: “Selection: Bridge lantern” (%s)" % ed.panel_title())
	check(_panel_has("FromMapBadge") and _panel_has("StateRows") and _panel_has("MapValues") and _panel_has("EditInMapEditor"), "(D) the state card (badge, state, read-only values, Edit in the map editor ↗)")
	var seg: HFlowContainer = ed.panel.find_child("State_enabled", true, false)
	check(seg != null and seg.get_child_count() == 2, "(D) segmented On / Off")
	(seg.get_child(1) as Button).pressed.emit()   # Off
	check(not bool(ed.find("light", "lamp").get("enabled", true)), "(D) the state toggle switches the lamp off at the start")
	eq(ed.hist.ur.get_version(), v_before + 1, "(D) one undo step")
	eq(ed.origin_of("light", "lamp"), "changed", "(D) origin changed")
	ed.edit("Move", [{"kind": "light", "id": "lamp"}], func(d: Dictionary) -> void:
		d["pos"] = [10.0, 10.0]
		d["dim"] = 99.0
		d["enabled"] = true)
	eq(ed.find("light", "lamp")["pos"], [600.0, 400.0], "(D) edit() keeps a map item's position")
	check(Store.f(ed.find("light", "lamp").get("dim", 0)) != 99.0, "(D) … and its radius")
	check(bool(ed.find("light", "lamp").get("enabled", false)), "(D) … but takes its state")
	ed.undo()
	check(not bool(ed.find("light", "lamp").get("enabled", true)), "(D) undo")
	check(ed.run_map_action("wall", "w_door", "lock"), "(D) the door's state action runs")
	eq(int(ed.find("wall", "w_door").get("door_state", 0)), Model.DOOR_LOCKED, "(D) the door starts locked")
	var acts := ed.map_actions("wall", "w_door").map(func(a: Dictionary) -> String: return str(a["id"]))
	check(not acts.has("reveal"), "(D) no structure action (secret door reveal) on a map door")
	ed.clear_selection()

	# ---------------------------------------------------------------- E scene assets
	var fire := Model.light()
	fire["id"] = "fire"
	fire["name"] = "Camp fire"
	fire["pos"] = [400.0, 1000.0]
	ed.add_items("Add light", [{"kind": "light", "item": fire}])
	check(not ed.is_map_item("light", "fire") and not ed.is_locked("light", ed.find("light", "fire")), "(E) a scene light is free")
	await frames(2)
	check(ed.panel_title().contains("Camp fire") and _panel_has("SceneAssetBadge"), "(E) the panel shows the scene asset (%s)" % ed.panel_title())
	var props := ed.panel.find_child("Props_asset", true, false) as SePropsBase
	check(props != null and not props._forms.is_empty(), "(E) the asset's form")
	(props._forms[0] as EdForm).setter.call("dim", 12.0)
	eq(Store.f(ed.find("light", "fire").get("dim", 0)), 12.0, "(E) the form edits the scene light")
	check(ed.begin_move(Vector2(400, 1000)), "(E) the scene light can be dragged")
	ed.update_move(Vector2(600, 1000))
	ed.end_move(true)
	check(Store.v2(ed.find("light", "fire")["pos"]).x > 450.0, "(E) … and moves")
	ed.add_items("Add wall", [{"kind": "wall", "item": _wall(2000, "w_new")}])
	check(ed.find("wall", "w_new").is_empty(), "(E) a wall cannot be added in a scene")
	ed.edit_section("Grid", "grid", func() -> void: ed.doc["grid"]["px"] = 10.0)
	check(Store.f(ed.doc["grid"]["px"]) != 10.0, "(E) the grid is the map's")

	# ---------------------------------------------------------------- F save: overlay + record
	ed.add_items("Add tokens", [{"kind": "token", "item": _tok("t_npc", "npc", [500.0, 800.0], {"npc_id": npc_id, "name": "Mira"})},
		{"kind": "token", "item": _tok("t_band", "monster", [700.0, 800.0], {"name": "Bandit", "hp": 11, "hp_max": 11, "ac": 12})},
		{"kind": "token", "item": _tok("t_unk", "monster", [800.0, 800.0], {"name": "?", "unknown": true})},
		{"kind": "token", "item": _tok("t_pc", "pc", [900.0, 800.0], {"name": "Brom"})},
		{"kind": "token", "item": _tok(SceneEditorView.TRANSIENT_PREFIX + "1", "pc", [950.0, 800.0], {"name": "Test"})}], false)
	var area := Model.region("Bridge middle")
	area["id"] = "a_mid"
	area["points"] = [[1000.0, 300.0], [1300.0, 300.0], [1300.0, 600.0], [1000.0, 600.0]]
	var pin := Model.map_note()
	pin["id"] = "pin1"
	pin["title"] = "Loot in the tower"
	pin["pos"] = [1700.0, 300.0]
	ed.add_items("Add", [{"kind": "region", "item": area}, {"kind": "note", "item": pin}], false)
	var vr := ed.hist.ur.get_version()
	var g := Model.scene_group("Bandits at the bank", "enemies")
	ed.edit_record("Add group", func(r: Dictionary) -> void: (r["groups"] as Array).append(g))
	eq(ed.hist.ur.get_version(), vr + 1, "(F) a record edit is one undo step")
	ed.set_record_value("Name", "combat_music", "snd1", "cm")
	ed.set_record_value("Name", "combat_music", "snd2", "cm")
	eq(ed.hist.ur.get_version(), vr + 2, "(F) rapid edits with one merge key are one step")
	ed.undo()
	eq(str(ed.record_value("combat_music")), "", "(F) undo restores the record value")
	ed.redo()
	eq(str(ed.record_value("combat_music")), "snd2", "(F) redo")
	ed.save_now(true)
	eq(FileAccess.get_md5(Library.doc_path(mid)), h0, "(F) the map file is never written")
	var ov := MapOverlay.load_file(sdir)
	check(SceneRules.is_clean(ov), "(F) the overlay holds only what a scene may change")
	var ovs := JSON.stringify(ov)
	check(ovs.contains("t_npc") and ovs.contains("fire") and ovs.contains("a_mid") and ovs.contains("pin1"), "(F) scene items are saved")
	check(not ovs.contains(SceneEditorView.TRANSIENT_PREFIX), "(F) the transient test figure is never saved")
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get("main", {})
	var ch: Dictionary = lv.get("change", {})
	eq((ch.get("lights", {}) as Dictionary).get("lamp", {}), {"enabled": false}, "(F) the lamp: only its state")
	eq((ch.get("walls", {}) as Dictionary).get("w_door", {}), {"door_state": Model.DOOR_LOCKED}, "(F) the door: only its state")
	var rec: Dictionary = Store.read_json(sdir.path_join("scene.json"), {})
	eq(rec.get("npc_ids", []), [npc_id], "(F) scene.json npc_ids = the placed NPCs")
	eq((rec.get("groups", []) as Array).size(), 1, "(F) scene.json groups")
	eq(str(rec.get("combat_music", "")), "snd2", "(F) scene.json combat music")
	eq(str(rec.get("title", "")), "Ambush at the bridge", "(F) the record's other keys stay")
	var mentions := WikiText.mentions(Notes.get_note(str(NpcStore.get_npc(npc_id).get("page_id", ""))), "") if not str(NpcStore.get_npc(npc_id).get("page_id", "")).is_empty() else []
	check(mentions.is_empty() or mentions.any(func(m: Dictionary) -> bool: return bool(m.get("placed", false))), "(F) the NPC page lists the scene as placed")
	# an outside change of a key the editor did not touch is taken over (the scene page's encounter tab)
	var outside := Campaigns.find_scene(sid)
	(outside["encounter"] as Array).append(Model.encounter_entry("Wolf"))
	Campaigns.save_scene(outside)
	eq((ed.record_value("encounter", []) as Array).size(), 1, "(F) external encounter edit merged into the editor's record")
	ed.save_now(true)
	eq((Campaigns.find_scene(sid)["encounter"] as Array).size(), 1, "(F) … and not overwritten by the next save")
	# P8: undo / redo of a record step touch only the keys that step changed — never a key changed outside meanwhile
	ed.edit_record("Add start point", func(r: Dictionary) -> void: (r["start_points"] as Array).append(Model.start_point(Vector2(100, 100))))
	ed.save_now(true)
	var outside2 := Campaigns.find_scene(sid)
	outside2["music_autostart"] = true
	outside2["playlist"] = ["snd_x"]
	Campaigns.save_scene(outside2)
	eq(ed.record_value("playlist", []), ["snd_x"], "(F) P8: the outside playlist is merged")
	ed.undo()
	eq((ed.record_value("start_points", []) as Array).size(), 0, "(F) P8: undo takes the start point away")
	eq(ed.record_value("playlist", []), ["snd_x"], "(F) P8: … and leaves the outside playlist alone")
	check(bool(ed.record_value("music_autostart", false)), "(F) P8: … and the outside autostart")
	ed.save_now(true)
	var rec_u: Dictionary = Campaigns.find_scene(sid)
	check(bool(rec_u.get("music_autostart", false)) and MapOverlay.same(rec_u.get("playlist", []), ["snd_x"]) and (rec_u.get("start_points", []) as Array).is_empty(),
		"(F) P8: the save writes the undone start point, not the old playlist / autostart (%s)" % str([rec_u.get("music_autostart"), rec_u.get("playlist"), rec_u.get("start_points")]))
	ed.redo()
	eq((ed.record_value("start_points", []) as Array).size(), 1, "(F) P8: redo brings the start point back")
	eq(ed.record_value("playlist", []), ["snd_x"], "(F) P8: … the playlist still the outside one")
	# a key changed outside without the editor hearing of it (no merge yet) is not written over at save either
	var outside3 := Campaigns.find_scene(sid)   # (the cached record itself: changed without a "changed" signal)
	outside3["handouts"] = [{"id": "h_out"}]
	ed.set_record_value("Combat music", "combat_music", "snd3")
	ed.save_now(true)
	eq((Campaigns.find_scene(sid).get("handouts", []) as Array).size(), 1, "(F) P8: the outside handout survives the editor's save")
	eq(str(Campaigns.find_scene(sid).get("combat_music", "")), "snd3", "(F) P8: the editor's own change is written")

	# ---------------------------------------------------------------- G panels per selection kind
	ed.set_tool("select")
	var cases := [["none", []], ["npc", [{"kind": "token", "id": "t_npc"}]], ["enemy", [{"kind": "token", "id": "t_band"}]],
		["enemy", [{"kind": "token", "id": "t_unk"}]], ["pc", [{"kind": "token", "id": "t_pc"}]], ["state", [{"kind": "light", "id": "lamp"}]],
		["state", [{"kind": "wall", "id": "w_door"}]], ["state", [{"kind": "sound", "id": "mill_snd"}]], ["asset", [{"kind": "light", "id": "fire"}]],
		["area", [{"kind": "region", "id": "a_mid"}]], ["note", [{"kind": "note", "id": "pin1"}]],
		["multi", [{"kind": "token", "id": "t_band"}, {"kind": "light", "id": "lamp"}]]]
	for cs: Array in cases:
		ed.select(cs[1])
		await frames(2)
		eq(SeProps.what(ed), str(cs[0]), "(G) what() of %s" % str(cs[1]))
		check(_panel_has("Props_" + str(cs[0])), "(G) the %s panel is shown" % cs[0])
	# P8: the Select panels fit the right panel of the smallest window (PANEL_MIN_W) in English and German
	var lang0 := I18n.language
	for lg: String in ["en", "de"]:
		I18n.setup(lg)
		for cs: Array in [["npc", [{"kind": "token", "id": "t_npc"}]], ["enemy", [{"kind": "token", "id": "t_band"}]],
				["state", [{"kind": "light", "id": "lamp"}]], ["asset", [{"kind": "light", "id": "fire"}]],
				["multi", [{"kind": "token", "id": "t_band"}, {"kind": "token", "id": "t_unk"}]]]:
			ed.select(cs[1])
			ed.rebuild_options()
			await frames(2)
			var pw := ed.panel.get_combined_minimum_size().x
			check(pw <= UI.s(SceneEditorView.PANEL_MIN_W) + 1.0, "(G) P8: the %s panel fits the smallest width in %s (%d: %s)" % [cs[0], lg, int(pw), _widest(ed.panel)])
	I18n.setup(lang0)
	ed.select([{"kind": "token", "id": "t_npc"}])
	await frames(2)
	check(ed.panel_title().contains("Mira") and _panel_has("NpcHead") and _panel_has("OpenWikiPage"), "(G) NPC: head + wiki button")
	check(_panel_has("Conversation") and _panel_has("ShowSecret"), "(G) NPC: conversation with the hidden secret")
	var sec_lbl: Label = ed.panel.find_child("Secret", true, false)
	check(sec_lbl != null and not sec_lbl.visible, "(G) the secret stays hidden until clicked")
	var np := ed.panel.find_child("Props_npc", true, false) as SePropsBase
	(np._forms[0] as EdForm).setter.call("__attitude", "hostile")
	eq(str(ed.find("token", "t_npc").get("attitude", "")), "hostile", "(G) attitude in this scene")
	eq(str(ed.find("token", "t_npc").get("disposition", "")), "hostile", "(G) … sets the disposition")
	(np._forms[0] as EdForm).setter.call("__visible", false)
	check(bool(ed.find("token", "t_npc").get("hidden", false)), "(G) 'Visible at the start' off = hidden")
	ed.select([{"kind": "token", "id": "t_unk"}])
	await frames(2)
	var en := ed.panel.find_child("Props_enemy", true, false) as SePropsEnemy
	var set_btn: Button = ed.panel.find_child("SetType", true, false)
	check(en != null and set_btn != null and set_btn.text == I18n.t("Set type …"), "(G) a ? figure offers 'Set type …'")
	check(not SePropsBase.apply_type({"unknown": true}, "cmp:does-not-exist"), "(G) an unknown bestiary ref is refused")
	var cust := EnemyDB.create_custom("Bandit chief")
	var cref := "lib:" + str(cust.get("id", ""))
	await Library.wait_idle()
	check(en.set_type(cref), "(G) set the type of the ? figure (%s)" % cref)
	var typed := ed.find("token", "t_unk")
	check(not bool(typed.get("unknown", false)) and SePropsBase.token_ref(typed) == cref and str(typed.get("name", "")) == "Bandit chief", "(G) the figure has the type, its name and stats now (%s)" % str(typed.get("name", "")))
	await frames(2)
	var set_btn2: Button = ed.panel.find_child("SetType", true, false)
	check(set_btn2 != null and set_btn2.text == I18n.t("Change type …"), "(G) the panel follows: 'Change type …'")
	ed.select([{"kind": "token", "id": "t_band"}, {"kind": "token", "id": "t_pc"}, {"kind": "light", "id": "lamp"}])
	await frames(2)
	var ag: OptionButton = ed.panel.find_child("AssignGroup", true, false)
	check(ag != null, "(G) multi: assign a group")
	(ed.panel.find_child("HideAll", true, false) as Button).pressed.emit()
	check(bool(ed.find("token", "t_band").get("hidden", false)) and bool(ed.find("token", "t_pc").get("hidden", false)), "(G) multi: hidden at the start")
	ed.clear_selection()

	# ---------------------------------------------------------------- I context menu
	var ents := ed.context_entries(Vector2(600, 400))
	var texts := ents.filter(func(e: Dictionary) -> bool: return e.has("text")).map(func(e: Dictionary) -> String: return str(e["text"]))
	check(texts.has(I18n.t("Edit in the map editor ↗")), "(I) map item: 'Edit in the map editor ↗'")
	check(not texts.any(func(t: String) -> bool: return t.begins_with(I18n.t("Duplicate"))), "(I) map item: no duplicate")
	ed.clear_selection()
	var ents2 := ed.context_entries(Vector2(Store.v2(ed.find("light", "fire")["pos"])))
	var texts2 := ents2.filter(func(e: Dictionary) -> bool: return e.has("text")).map(func(e: Dictionary) -> String: return str(e["text"]))
	check(texts2.any(func(t: String) -> bool: return t.begins_with(I18n.t("Remove from the scene"))), "(I) scene item: remove from the scene")
	ed.clear_selection()

	# ---------------------------------------------------------------- H start in play + TV hold
	ed.set_item_state("light", "lamp", "enabled", true)
	check(ed.dirty, "fixture: unsaved change")
	check(ed.start_in_play(), "(H) Start in play")
	check(not ed.dirty, "(H) saved first")
	check(Play.is_running() and str(Play.active_scene().get("id", "")) == sid, "(H) the scene runs in Play")
	eq(str(Campaigns.find_scene(sid).get("status", "")), "active", "(H) the scene is active")
	ed.call("_sync_tv_hold")
	check(Play.is_tv_held(SceneEditorView.TV_HOLD_KEY), "(H) the TV holds while the running scene is edited")
	ed.visible = false
	await frames(1)
	check(not Play.is_tv_held(SceneEditorView.TV_HOLD_KEY), "(H) hidden: the hold ends")
	ed.visible = true
	await frames(1)
	Play.stop()
	await frames(1)
	check(not Play.is_tv_held(SceneEditorView.TV_HOLD_KEY), "(H) Play stopped: no hold")

	# ---------------------------------------------------------------- J narrow window
	var w := ed.fit_topbar(860.0)
	check(w <= 860.0, "(J) the top bar fits 860 px (%d)" % int(w))
	check(ed.sync_rail_layout(UI.s(700)), "(J) a narrow view folds the rail to an icon strip")
	check(not ed.sync_rail_layout(UI.s(1600)), "(J) a wide view shows the labelled rail")
	# P8 gate: the smallest window in German — every rail row is inside the visible rail, or the rail shows its scrollbar
	var size0 := ed.size
	var lang_j := I18n.language
	I18n.setup("de")
	ed.size = Vector2(1043, 680)
	await frames(4)
	var jrail: EdRail = ed.find_child("ToolRail", true, false)
	var jsc: ScrollContainer = (jrail.find_child("RailScroll", true, false) as ScrollContainer) if jrail != null else null
	check(jsc != null, "(J) P8: the rail has its scroll")
	if jsc != null:
		var jarea := jsc.get_global_rect()
		var cut: Array = []
		for tid: String in jrail.buttons:
			var jbr := (jrail.buttons[tid] as Control).get_global_rect()
			if jbr.end.y > jarea.end.y + 0.5:
				cut.append(tid)
		check(cut.is_empty() or jsc.get_v_scroll_bar().visible, "(J) P8: 1043×680 DE: every rail row is visible or the rail scrolls with a bar (cut off: %s)" % str(cut))
	I18n.setup(lang_j)
	ed.size = size0
	await frames(2)

	# ---------------------------------------------------------------- K the map file changed elsewhere (gate P3)
	# "Edit the map ↗" → map editor saves the map file → back into the scene editor: the scene shows the map as it is now
	ed.save_now(true)
	await frames(1)
	var md := Library.load_doc(mid)
	(md["walls"] as Array).append(_wall(1900, "w_new"))
	Library.save_doc(mid, md)
	check(ed.find("wall", "w_new").is_empty(), "(K) fixture: the editor still shows the map as it was")
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.scene.active() and ed.scene.scene_id() == sid and not ed.find("wall", "w_new").is_empty(), "(K) same scene again: the changed map file is shown")
	var d_k := ed.doc
	ed.open({"scene_id": sid})
	await frames(1)
	check(is_same(ed.doc, d_k), "(K) an unchanged map file is not reopened")
	md["walls"] = (md["walls"] as Array).filter(func(w2: Dictionary) -> bool: return str(w2["id"]) != "w_new")
	Library.save_doc(mid, md)
	ed.open({})
	await frames(2)
	check(ed.scene.active() and ed.find("wall", "w_new").is_empty(), "(K) open({}) also follows a changed map file")

	# ---------------------------------------------------------------- redirect + back
	_navs.clear()
	ed.back_to_scene_page()
	check(_navs.size() == 1 and str(_navs[0][0]) == "campaigns" and str((_navs[0][1] as Dictionary).get("scene_id", "")) == sid, "back to the scene page")
	_navs.clear()
	check(not ed.open_map(mid) and _navs.size() == 1 and str(_navs[0][0]) == "map_editor", "the scene editor never opens a map file itself")
	ed.close_map()
	ed.queue_free()
	await frames(2)
	print("scene_editor_test: %d checks, %d failures" % [checks, failures])
