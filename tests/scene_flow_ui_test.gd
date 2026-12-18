extends Node
## Flow & dressing of the scene editor (package P5), headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_flow_ui_test.gd
## A  flow (A): triggers from the quick chips, every condition and effect type with its fields (pickers: scene areas
##    AND the map's rooms, groups, lights, doors, handouts + a new text handout, library sounds, map sound sources),
##    mode / once / active, move / duplicate / delete, one undo step each, the card UI (editor nodes, mode buttons, quiet
##    typing keeps the field), map: badge / area clicks, highlights; saved in scene.json
## B  area (R): draw rectangle / circle, scene colour + name, "give it a trigger?", rename, colour, revealed at the start
##    (also the start fog), the map's room only changes "revealed", delete
## C  doors & lights (T): clicks toggle door / light / sound / object switch START states of MAP items only, the list of
##    changes + "Like in the map" (one / all), the time of day at the start (+ like in the map)
## D  fog at the start (F): reveal an area (start state + fog mask, marked for the scene's prep fog), reveal / hide all
##    (one undo step for the areas), saved state
## E  music & sound (M): playlist, autostart, ambience layers, combat music, map sound source on / off → scene.json /
##    overlay state
## F  assets (O): objects / lights / sound sources placed as scene assets (overlay add), fully editable; library drops
## G  note pins (K): scene pins saved, map pins fixed
## H  saved overlay is clean (SceneRules), the map file untouched, every panel builds

var failures := 0
var checks := 0
var ed: SceneEditorView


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


func _wall(pts: Array, id: String, door: int = 0, group: String = "") -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = pts
	w["door"] = door
	w["group"] = group
	return w


func _panel_has(node_name: String) -> bool:
	return ed.panel.find_child(node_name, true, false) != null


func _panel(node_name: String) -> Node:
	return ed.panel.find_child(node_name, true, false)


func _trig(id: String) -> Dictionary:
	return SceneFlow.find(ed.record().get("triggers", []), id)


## The deepest control wider than `limit` (diagnostics of the width checks).
func _widest(n: Node, limit: float, depth: int = 0) -> String:
	var best: Control = null
	for ch in n.get_children():
		if ch is Control and (ch as Control).visible and (best == null or (ch as Control).get_combined_minimum_size().x > best.get_combined_minimum_size().x):
			best = ch
	if best == null or depth > 20:
		return "·"
	var txt := ""
	if best is Label or best is Button:
		txt = " “%s”" % str(best.get("text")).left(40)
	return "%s(%s %d%s) > %s" % [best.name, best.get_class(), int(best.get_combined_minimum_size().x), txt, _widest(best, limit, depth + 1)]


static func torch_doc() -> Dictionary:
	var c := Model.composite("Torch")
	var spr := Model.component("sprite")
	var li := Model.component("light")
	c["components"] = [spr, li]
	return c


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	MapAssets.register_composite("p5-torch", torch_doc())
	# ---- fixture: a map with a door, a plain wall, a room (walls + area of one group), a lamp, a sound source, a torch,
	# a map pin; library sounds / an image / a light preset; a campaign with a scene and two groups
	var doc := Model.map("Bridge", 2400, 1600)
	doc["walls"] = [_wall([[900.0, 100.0], [900.0, 700.0]], "w_door", Model.DOOR_DOOR),
		_wall([[1600.0, 1000.0], [2000.0, 1000.0]], "w_room", 0, "room1")]
	var room := Model.region("Mill inside")
	room["id"] = "r_mill"
	room["group"] = "room1"
	room["points"] = [[1600.0, 1000.0], [2000.0, 1000.0], [2000.0, 1400.0], [1600.0, 1400.0]]
	doc["regions"] = [room]
	var lamp := Model.light()
	lamp["id"] = "lamp"
	lamp["name"] = "Bridge lantern"
	lamp["pos"] = [600.0, 400.0]
	doc["lights"] = [lamp]
	var snd := Model.sound("")
	snd["id"] = "mill_snd"
	snd["name"] = "Mill wheel"
	snd["pos"] = [1200.0, 400.0]
	doc["sounds"] = [snd]
	var torch := Model.map_object("p5-torch")
	torch["id"] = "torch"
	torch["pos"] = [400.0, 1200.0]
	doc["objects"] = [torch]
	var mpin := Model.map_note("Map pin")
	mpin["id"] = "mpin"
	mpin["pos"] = [2200.0, 200.0]
	doc["notes"] = [mpin]
	var mid := str(Library.create_item("map", "Bridge", {"doc": doc})["id"])
	var music := str(Library.create_item("sound", "River bank (day)", {"category": "music"})["id"])
	var tension := str(Library.create_item("sound", "Tension", {"category": "music"})["id"])
	var fight := str(Library.create_item("sound", "Fight – bandits", {"category": "music"})["id"])
	var river := str(Library.create_item("sound", "River", {"category": "ambience"})["id"])
	var horn := str(Library.create_item("sound", "Horn", {"category": "sfx"})["id"])
	var fire_img := str(Library.create_item("image", "Bandit campfire", {"category": "prop"})["id"])
	var c := Campaigns.create_campaign("Curse")
	var se := Campaigns.create_session(str(c["id"]), "Session 4")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Ambush at the bridge")
	sc["map_id"] = mid
	var g1 := Model.scene_group("Bandits at the bank")
	var g2 := Model.scene_group("Reinforcements")
	g2["visible"] = false
	sc["groups"] = [g1, g2]
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var sdir := Campaigns.scene_dir(sc)
	App.set_setting("campaigns_selection", {"campaign_id": str(c["id"])})
	var h0 := FileAccess.get_md5(Library.doc_path(mid))
	await Library.wait_idle()

	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.has_map() and ed.scene.active(), "fixture: the scene is open")
	ed.view.set_zoom(1.0)   # screen-constant gizmos (badges) at a known size
	check(ed.is_map_item("region", "r_mill") and ed.is_map_item("light", "lamp"), "fixture: room + lamp are map items")

	# ---------------------------------------------------------------- B area tool (first: the flow needs areas)
	ed.set_tool("area")
	var at: EdTool = ed.tool
	check(_panel_has("Draw") and _panel_has("Areas") and _panel_has("Shape"), "(B) area panel: draw (shape), list")
	at.set("color", "#ff8800")
	var a_east := str(at.call("create_region", PackedVector2Array([Vector2(1000, 200), Vector2(1400, 200), Vector2(1400, 600), Vector2(1000, 600)]), ""))
	check(not a_east.is_empty() and not ed.is_map_item("region", a_east), "(B) a rectangle becomes a scene area")
	var ar := ed.find("region", a_east)
	eq(str(ar.get("color", "")), "#ff8800", "(B) … in the tool's colour")
	check(str(ar.get("name", "")).begins_with(I18n.t("Area")), "(B) … named “Area n” (%s)" % str(ar.get("name", "")))
	await frames(2)
	check(_panel_has("AskTrigger") and _panel_has("AskYes"), "(B) after drawing: “give it a trigger?”")
	at.call("rename", a_east, "East bank")
	eq(str(ed.find("region", a_east).get("name", "")), "East bank", "(B) rename")
	at.call("set_color", a_east, "#3bb3a4")
	eq(str(ed.find("region", a_east).get("color", "")), "#3bb3a4", "(B) colour")
	var v0 := ed.hist.ur.get_version()
	at.call("set_revealed", a_east, true)
	check(bool(ed.find("region", a_east).get("revealed", false)), "(B) revealed at the start")
	check(ed.view.fog.is_revealed(Vector2(1200, 400)), "(B) … also lifts the start fog over it")
	check(ed.fog_dirty, "(B) … the start fog is marked unsaved")
	eq(ed.hist.ur.get_version(), v0 + 1, "(B) the start state is one undo step")
	# P8: flag and start fog are ONE step — undo takes both back, redo brings both
	ed.undo()
	check(not bool(ed.find("region", a_east).get("revealed", false)), "(B) P8: undo: not revealed at the start")
	check(not ed.view.fog.is_revealed(Vector2(1200, 400)), "(B) P8: … and the start fog over it is back")
	ed.redo()
	check(bool(ed.find("region", a_east).get("revealed", false)) and ed.view.fog.is_revealed(Vector2(1200, 400)), "(B) P8: redo: flag and fog again")
	at.call("set_revealed", "r_mill", true)
	check(bool(ed.find("region", "r_mill").get("revealed", false)), "(B) the map's room can be revealed at the start")
	eq(ed.origin_of("region", "r_mill"), "changed", "(B) … as a state of the map item")
	at.call("rename", "r_mill", "Renamed")
	eq(str(ed.find("region", "r_mill").get("name", "")), "Mill inside", "(B) … but not renamed")
	at.call("delete_area", "r_mill")
	check(not ed.find("region", "r_mill").is_empty(), "(B) … nor deleted")
	# circle by mouse
	at.call("set_mode", "circle")
	at.on_press(Vector2(400, 600), {})
	at.on_move(Vector2(500, 600), {})
	at.on_release(Vector2(500, 600), {})
	var a_mid := str(at.get("asked"))
	check(not a_mid.is_empty() and a_mid != a_east and SceneFlow.polygon_of(ed.find("region", a_mid)).size() >= 20, "(B) a circle area by dragging")
	at.call("rename", a_mid, "Bridge middle")
	# a throwaway area deleted again
	var a_tmp := str(at.call("create_region", PackedVector2Array([Vector2(100, 100), Vector2(200, 100), Vector2(200, 200)]), "Tmp"))
	at.call("delete_area", a_tmp)
	check(ed.find("region", a_tmp).is_empty(), "(B) a scene area can be deleted")
	ed.select([{"kind": "region", "id": a_east}])
	await frames(2)
	check(_panel_has("SelectedArea") and _panel_has("AreaName") and _panel_has("AreaRevealed"), "(B) the selected area's card")
	ed.select([{"kind": "region", "id": "r_mill"}])
	await frames(2)
	check(_panel_has("SelectedArea") and not _panel_has("AreaName") and _panel_has("AreaRevealed"), "(B) a map room: only revealed at the start")
	ed.clear_selection()

	# ---------------------------------------------------------------- A flow
	ed.set_tool("flow")
	var fl: EdTool = ed.tool
	var ops: SeFlowEdit = fl.get("ops")
	check(ops != null, "(A) flow operations")
	await frames(1)
	check(_panel_has("StartCard") and _panel_has("Triggers") and _panel_has("AddTrigger") and _panel_has("Areas") and _panel_has("Mood"), "(A) flow panel skeleton")
	for wt: String in SceneFlow.QUICK_WHEN:
		check(_panel_has("Quick_" + wt), "(A) quick chip %s" % wt)
	# area pickers: scene areas AND the map's room
	var areas: Array = fl.call("area_items")
	var area_ids := areas.map(func(a: Array) -> String: return str(a[1]))
	check(area_ids.has(a_east) and area_ids.has(a_mid) and area_ids.has("r_mill"), "(A) area picker: scene areas and the map's room (%s)" % str(area_ids))
	check((fl.call("light_items") as Array).any(func(a: Array) -> bool: return str(a[1]) == "lamp"), "(A) light picker")
	check((fl.call("door_items") as Array).any(func(a: Array) -> bool: return str(a[1]) == "w_door"), "(A) door picker (doors only)")
	check(not (fl.call("door_items") as Array).any(func(a: Array) -> bool: return str(a[1]) == "w_room"), "(A) … no plain walls")
	check((fl.call("map_sound_items") as Array).any(func(a: Array) -> bool: return str(a[1]) == "mill_snd"), "(A) map sound source picker")
	eq((fl.call("group_items") as Array).size(), 2, "(A) group picker")
	var snds: Array = fl.call("sound_items", true, "")
	check(str((snds[0] as Array)[1]) in [music, tension, fight] and snds.any(func(a: Array) -> bool: return str(a[1]) == horn), "(A) sound picker: music first, all sounds")
	# quick chips: area entered uses the selected area
	fl.call("pick_area", a_east)
	v0 = ed.hist.ur.get_version()
	var t1 := str(fl.call("quick_add", "enter_area"))
	eq(ed.hist.ur.get_version(), v0 + 1, "(A) a new trigger = one undo step")
	var tr1 := _trig(t1)
	eq(str(tr1.get("mode", "")), "confirm", "(A) area entered: mode with confirmation")
	eq(str(((tr1["when"] as Array)[0] as Dictionary).get("area_id", "")), a_east, "(A) … the selected area")
	eq(str(fl.get("sel_trigger")), t1, "(A) … selected")
	await frames(2)
	check(_panel_has("Trigger_" + t1) and _panel_has("Editor") and _panel_has("TriggerName") and _panel_has("Conditions") and _panel_has("Effects")
		and _panel_has("Mode") and _panel_has("Once") and _panel_has("Enabled") and _panel_has("DeleteTrigger"), "(A) the card opens its editor")
	var t_round := str(fl.call("quick_add", "round"))
	eq(int(((_trig(t_round)["when"] as Array)[0] as Dictionary).get("round", 0)), 3, "(A) round reached: round 3")
	var t_hand := str(fl.call("quick_add", "manual"))
	eq(str(_trig(t_hand).get("mode", "")), "manual", "(A) by hand: mode by hand")
	var t_end := str(fl.call("quick_add", "combat_end"))
	var t_time := str(fl.call("quick_add", "time"))
	eq(str(((_trig(t_time)["when"] as Array)[0] as Dictionary).get("phase", "")), "night", "(A) time of day: night")
	eq((ed.record()["triggers"] as Array).size(), 5, "(A) five triggers")
	# every condition type on one trigger (alternatives) with fields
	for ct: String in SceneFlow.WHEN_TYPES:
		ops.add_condition(t_hand, ct)
	var when: Array = _trig(t_hand)["when"]
	eq(when.size(), 1 + SceneFlow.WHEN_TYPES.size(), "(A) every condition type added")
	var i_area := 1 + SceneFlow.WHEN_TYPES.find("enter_area")
	ops.set_condition(t_hand, i_area, "area_id", "r_mill")
	ops.set_condition(t_hand, i_area, "who", "any")
	var i_round := 1 + SceneFlow.WHEN_TYPES.find("round")
	ops.set_condition(t_hand, i_round, "round", 4)
	var i_time := 1 + SceneFlow.WHEN_TYPES.find("time")
	ops.set_condition(t_hand, i_time, "phase", "dawn")
	when = _trig(t_hand)["when"]
	eq(str((when[i_area] as Dictionary).get("area_id", "")), "r_mill", "(A) condition: the map's room as area")
	eq(str((when[i_area] as Dictionary).get("who", "")), "any", "(A) condition: who")
	eq(int((when[i_round] as Dictionary).get("round", 0)), 4, "(A) condition: round")
	eq(str((when[i_time] as Dictionary).get("phase", "")), "dawn", "(A) condition: phase")
	ops.set_condition_type(t_hand, i_round, "combat_start")
	eq(str((_trig(t_hand)["when"] as Array)[i_round].get("type", "")), "combat_start", "(A) condition type changed")
	ops.remove_condition(t_hand, i_round)
	eq((_trig(t_hand)["when"] as Array).size(), SceneFlow.WHEN_TYPES.size(), "(A) condition removed")
	check(SceneFlow.matches(ed.record()["triggers"], {"type": "enter_area", "area_id": "r_mill", "token": {"kind": "monster"}}).any(func(t: Dictionary) -> bool: return str(t["id"]) == t_hand), "(A) the engine matches the edited condition")
	# every effect type with its fields
	var nh := ops.add_text_handout("Letter from the mayor", "Dear adventurers …")
	check(not nh.is_empty() and (ed.record().get("handouts", []) as Array).size() == 1, "(A) a new text handout of the scene")
	check(not ops.handout_note(nh).is_empty() and str(ops.handout_note(nh).get("body", "")).contains("Dear"), "(A) … with its note (text)")
	for ft: String in SceneFlow.THEN_TYPES:
		ops.add_effect(t1, ft)
	var then: Array = _trig(t1)["then"]
	eq(then.size(), SceneFlow.THEN_TYPES.size(), "(A) every effect type added")
	var fx := func(type: String) -> int: return SceneFlow.THEN_TYPES.find(type)
	ops.set_effect(t1, fx.call("read_aloud"), "text", "The planks creak …")
	ops.set_effect(t1, fx.call("gm_note"), "text", "Mira warned them")
	ops.set_effect(t1, fx.call("handout"), "handout_id", nh)
	ops.set_effect(t1, fx.call("music"), "sound_id", tension)
	ops.set_effect(t1, fx.call("sound"), "sound_id", horn)
	ops.set_effect(t1, fx.call("light"), "light_id", "lamp")
	ops.set_effect(t1, fx.call("light"), "on", false)
	ops.set_effect(t1, fx.call("door"), "door_id", "w_door")
	ops.set_effect(t1, fx.call("door"), "state", 2)
	ops.set_effect(t1, fx.call("trap"), "dc", 13)
	ops.set_effect(t1, fx.call("trap"), "damage", "3d6")
	ops.set_effect(t1, fx.call("trap"), "save", "con")
	ops.set_effect(t1, fx.call("trap"), "half", false)
	ops.set_effect(t1, fx.call("trap"), "detect_skill", "investigation")
	ops.set_effect(t1, fx.call("group_appears"), "group_id", str(g2["id"]))
	ops.set_effect(t1, fx.call("reveal_area"), "area_id", a_mid)
	var names := ops.names()
	eq(SceneFlow.validate(_trig(t1), names), [], "(A) every effect filled: no problems (%s)" % str(SceneFlow.validate(_trig(t1), names)))
	then = _trig(t1)["then"]
	eq(str((then[fx.call("handout")] as Dictionary).get("handout_id", "")), nh, "(A) effect: handout")
	eq(int((then[fx.call("door")] as Dictionary).get("state", 0)), 2, "(A) effect: door locked")
	check(not bool((then[fx.call("light")] as Dictionary).get("on", true)), "(A) effect: light off")
	var trap: Dictionary = then[fx.call("trap")]
	check(int(trap["dc"]) == 13 and str(trap["damage"]) == "3d6" and str(trap["save"]) == "con" and not bool(trap["half"]) and str(trap["detect_skill"]) == "investigation", "(A) effect: trap fields")
	check(str(SceneFlow.describe_effect(then[fx.call("group_appears")], names)["label"]).contains("Reinforcements"), "(A) group appears describes the group")
	# the sound effect switches to a map sound source
	ops.set_effect_fields(t1, fx.call("sound"), {"sound_id": "", "map_sound_id": "mill_snd"})
	check(str(SceneFlow.describe_effect((_trig(t1)["then"] as Array)[fx.call("sound")], ops.names())["label"]).contains("Mill wheel"), "(A) sound effect: a map sound source")
	ops.set_effect_type(t1, fx.call("start_combat"), "gm_note")
	eq(str((_trig(t1)["then"] as Array)[fx.call("start_combat")].get("type", "")), "gm_note", "(A) effect type changed")
	ops.set_effect_type(t1, fx.call("start_combat"), "start_combat")
	ops.move_effect(t1, 0, 1)
	eq(str((_trig(t1)["then"] as Array)[1].get("type", "")), "read_aloud", "(A) effect moved down")
	ops.move_effect(t1, 1, -1)
	var n_fx := (_trig(t1)["then"] as Array).size()
	ops.remove_effect(t1, fx.call("gm_note"))
	eq((_trig(t1)["then"] as Array).size(), n_fx - 1, "(A) effect removed")
	# mode, once, active
	ops.set_trigger(t1, "mode", "auto")
	ops.set_trigger(t1, "once", false)
	ops.set_trigger(t1, "enabled", false)
	tr1 = _trig(t1)
	check(str(tr1["mode"]) == "auto" and not bool(tr1["once"]) and not bool(tr1["enabled"]), "(A) mode / once / active")
	check(not SceneFlow.can_fire(tr1), "(A) a switched-off trigger never fires")
	ops.set_trigger(t1, "enabled", true)
	ed.undo()
	check(not bool(_trig(t1)["enabled"]), "(A) undo")
	ed.redo()
	check(bool(_trig(t1)["enabled"]), "(A) redo")
	# the card UI: mode buttons, the once box, quiet typing
	fl.call("pick_trigger", t1, true)
	await frames(2)
	var seg: PanelContainer = _panel("Mode")
	var mb: Dictionary = seg.get_meta("buttons")
	(mb["manual"] as Button).pressed.emit()
	eq(str(_trig(t1)["mode"]), "manual", "(A) the mode buttons set the mode")
	await frames(2)
	var once_box: CheckBox = _panel("Once")
	once_box.button_pressed = true
	check(bool(_trig(t1)["once"]), "(A) the once box")
	await frames(2)
	var name_e: LineEdit = _panel("TriggerName")
	name_e.grab_focus()   # typing happens with the focus in the field
	var vq := ed.hist.ur.get_version()
	name_e.text = "Rotten planks"
	name_e.text_changed.emit("Rotten planks")
	name_e.text_changed.emit("Rotten planks!")
	await frames(2)
	eq(str(_trig(t1)["name"]), "Rotten planks!", "(A) typing renames the trigger")
	check(is_instance_valid(name_e) and name_e.is_inside_tree() and _panel("TriggerName") == name_e, "(A) quiet edits keep the field (no rebuild)")
	eq(ed.hist.ur.get_version(), vq + 1, "(A) typing merges into one undo step")
	var title: Label = (_panel("Trigger_" + t1) as Node).find_child("TriggerTitle", true, false)
	check(title != null and title.text.contains("Rotten planks!"), "(A) the card title follows the typing")
	name_e.release_focus()
	check(_panel_has("NewTextHandout") and _panel_has("FxHandout") and _panel_has("FxSave") and _panel_has("FxDamage") and _panel_has("FxGroup")
		and _panel_has("FxLight") and _panel_has("FxDoor") and _panel_has("FxArea") and _panel_has("FxSoundSource") and _panel_has("FxText"), "(A) effect pickers in the editor")
	check(_panel_has("GroupLink"), "(A) “→ group appears” as a link chip")
	# move / duplicate / delete
	ops.move_trigger(t1, 1)
	eq(ops.index_of(t1), 1, "(A) trigger moved down")
	ops.move_trigger(t1, -1)
	var t_dup := ops.duplicate_trigger(t_round)
	eq(ops.index_of(t_dup), ops.index_of(t_round) + 1, "(A) duplicate right after the original")
	check(str(_trig(t_dup)["name"]).contains(str(_trig(t_round)["name"])), "(A) duplicate name")
	fl.call("delete_trigger", t_dup)
	check(_trig(t_dup).is_empty(), "(A) delete")
	ed.undo()
	check(not _trig(t_dup).is_empty(), "(A) undo brings it back")
	ed.redo()
	check(_trig(t_dup).is_empty(), "(A) redo deletes again")
	# ⌫ deletes the selected trigger (nothing selected on the map)
	ed.clear_selection()
	fl.call("pick_trigger", t_end, false)
	var kdel := InputEventKey.new()
	kdel.keycode = KEY_DELETE
	kdel.pressed = true
	check(ed.handle_key(kdel), "(A) ⌫ handled")
	check(_trig(t_end).is_empty(), "(A) ⌫ deletes the selected trigger")
	ed.undo()
	check(not _trig(t_end).is_empty(), "(A) … undo")
	# the map: highlights, badges, clicks
	fl.call("pick_trigger", t1, true)
	var hot: Dictionary = fl.call("hot_areas")
	check(hot.has(a_east) and hot.has(a_mid), "(A) the selected trigger's areas are highlighted (condition + reveal)")
	ed.redraw()
	await frames(2)
	var badge := SeFlowCanvas.badge_pos(fl, ed.find("region", a_east))
	eq(SeFlowCanvas.badge_at(fl, badge, ed.record()["triggers"]), a_east, "(A) the lightning badge of the area")
	fl.call("pick_trigger", "", false)
	fl.on_press(badge, {})
	eq(str(fl.get("sel_trigger")), t1, "(A) a click on the badge opens its trigger")
	fl.on_press(Vector2(1800, 1200), {})
	eq(str(fl.get("sel_area")), "r_mill", "(A) a click into an area selects it")
	eq(str(fl.get("sel_trigger")), "", "(A) … and clears the trigger")
	await frames(2)
	check(not str(ed.hint_chip()["title"]).is_empty(), "(A) the hint chip follows")
	check(_panel_has("AreaGo_" + a_east) and _panel_has("DrawArea"), "(A) the area rows with their triggers + draw")
	check(fl.cancel(), "(A) Esc clears the selection")
	# the area tool's question → a trigger for that area
	ed.set_tool("area")
	at.set("asked", a_mid)
	var t_mid := str(at.call("add_trigger", a_mid))
	eq(ed.tool.id, "flow", "(B) “+ Trigger” switches to the flow")
	eq(str(((_trig(t_mid)["when"] as Array)[0] as Dictionary).get("area_id", "")), a_mid, "(B) … a trigger for the new area")
	ed.set_tool("flow")

	# ---------------------------------------------------------------- C doors & lights
	ed.set_tool("states")
	var st: EdTool = ed.tool
	await frames(1)
	check(_panel_has("ChangedStates") and _panel_has("MapItems") and _panel_has("TimeOfDay") and _panel_has("EnvPresets") and _panel_has("Darkness"), "(C) panel: changed, the map's items, time of day")
	check(_panel_has("Item_w_door") and _panel_has("Item_lamp") and _panel_has("Item_mill_snd") and _panel_has("Item_torch"), "(C) door / light / sound / switchable object listed")
	check(st.call("toggle", "wall", "w_door"), "(C) door click")
	eq(int(ed.find("wall", "w_door")["door_state"]), 1, "(C) closed → open")
	st.call("toggle", "door", "w_door")
	eq(int(ed.find("wall", "w_door")["door_state"]), 2, "(C) open → locked")
	st.call("toggle", "wall", "w_door")
	eq(int(ed.find("wall", "w_door")["door_state"]), 0, "(C) locked → closed")
	st.call("toggle", "wall", "w_door")
	check(st.call("toggle", "light", "lamp"), "(C) light click")
	check(not bool(ed.find("light", "lamp")["enabled"]), "(C) the lamp is off at the start")
	check(st.call("toggle", "sound", "mill_snd"), "(C) sound click")
	check(not bool(ed.find("sound", "mill_snd")["enabled"]), "(C) the sound source is off at the start")
	ed.view.flush_updates()
	var sw_acts: Array = st.call("_switch_actions", "torch")
	check(not sw_acts.is_empty(), "(C) the torch has a switch")
	check(st.call("toggle", "object", "torch"), "(C) object switch click")
	var sw: Dictionary = ed.find("object", "torch").get("switches", {})
	check(not sw.is_empty(), "(C) the torch switch is changed at the start (%s)" % str(sw))
	# a click on the map position of the lamp toggles it back
	ed.view.flush_updates()
	st.on_press(Vector2(600, 400), {})
	check(bool(ed.find("light", "lamp")["enabled"]), "(C) a click on the lamp on the map switches it")
	st.call("toggle", "light", "lamp")
	# only map items
	var own := Model.light()
	own["id"] = "own_light"
	own["pos"] = [300.0, 300.0]
	ed.add_items("Add light", [{"kind": "light", "item": own}], false)
	check(not st.call("toggle", "light", "own_light"), "(C) a scene light is not toggled here")
	check(bool(ed.find("light", "own_light")["enabled"]), "(C) … it stays on")
	ed.remove_items("x", [{"kind": "light", "id": "own_light"}])
	var changed: Array = st.call("changed")
	var cids := changed.map(func(e: Dictionary) -> String: return str(e["id"]))
	check(cids.has("w_door") and cids.has("lamp") and cids.has("mill_snd") and cids.has("torch"), "(C) the changes are listed (%s)" % str(cids))
	await frames(2)
	check(_panel_has("Reset_lamp") and _panel_has("ResetAll"), "(C) “Like in the map” per item and for all")
	check(st.call("reset", "light", "lamp"), "(C) the lamp like in the map")
	eq(ed.origin_of("light", "lamp"), "map", "(C) … unchanged again")
	st.call("toggle", "light", "lamp")
	v0 = ed.hist.ur.get_version()
	st.call("reset_all")
	eq(ed.hist.ur.get_version(), v0 + 1, "(C) all like in the map = one undo step")
	eq((st.call("changed") as Array).size(), 0, "(C) … nothing changed any more")
	ed.undo()
	check((st.call("changed") as Array).size() >= 4, "(C) undo brings the changes back")
	# time of day at the start
	st.call("set_env_preset", "night")
	check(is_equal_approx(Store.f(ed.doc["environment"]["darkness"]), 0.75) and not bool(ed.doc["environment"]["global_light"]), "(C) night at the start")
	check(st.call("env_changed"), "(C) the environment differs from the map")
	st.call("set_darkness", 0.5)
	check(is_equal_approx(Store.f(ed.doc["environment"]["darkness"]), 0.5), "(C) darkness")
	check(st.call("env_like_map"), "(C) environment like in the map")
	check(not st.call("env_changed"), "(C) … the map's again")
	st.call("set_env_preset", "dusk")

	# ---------------------------------------------------------------- D fog at the start
	ed.set_tool("fog")
	var fg: EdTool = ed.tool
	await frames(1)
	check(_panel_has("Paint") and _panel_has("Areas") and _panel_has("All") and _panel_has("RevealArea_" + a_mid) and _panel_has("FogSettings"), "(D) fog panel: paint, areas, whole map, settings")
	eq(ed.fog_file(), sdir.path_join(MapOverlay.PREP_FOG), "(D) the start fog is the scene's own file (prep fog)")
	ed.fog_dirty = false
	v0 = ed.hist.ur.get_version()
	fg.call("reveal_area", a_mid, true)
	check(bool(ed.find("region", a_mid).get("revealed", false)), "(D) the area is revealed at the start")
	check(ed.view.fog.is_revealed(Vector2(420, 600)), "(D) … the fog over it is lifted")
	check(ed.fog_dirty, "(D) … the start fog of the scene is unsaved")
	check(ed.hist.ur.get_version() > v0, "(D) undoable start state")
	fg.call("reveal_area", a_mid, false)
	check(not bool(ed.find("region", a_mid).get("revealed", true)) and not ed.view.fog.is_revealed(Vector2(420, 600)), "(D) hidden again")
	fg.call("reveal_area", a_mid, true)
	v0 = ed.hist.ur.get_version()
	fg.call("hide_all")
	check(not bool(ed.find("region", a_east).get("revealed", true)) and not bool(ed.find("region", "r_mill").get("revealed", true)), "(D) hide all hides every area")
	eq(ed.hist.ur.get_version(), v0 + 1, "(D) … one undo step for the areas")
	ed.undo()
	check(bool(ed.find("region", a_east).get("revealed", false)) and bool(ed.find("region", a_mid).get("revealed", false)), "(D) undo: revealed again")
	fg.call("brush_stroke", Vector2(2200, 1400), Vector2(2300, 1400), true)
	check(ed.view.fog.is_revealed(Vector2(2250, 1400)), "(D) the brush reveals")

	# ---------------------------------------------------------------- E music & sound
	ed.set_tool("music")
	var mu: EdTool = ed.tool
	await frames(1)
	check(_panel_has("SceneMusic") and _panel_has("Ambience") and _panel_has("CombatMusic") and _panel_has("SoundSources") and _panel_has("Autostart"), "(E) music panel")
	check(mu.call("add_track", music) and mu.call("add_track", tension), "(E) two tracks")
	check(not mu.call("add_track", music), "(E) no track twice")
	mu.call("move_track", 1, -1)
	eq(ed.record()["playlist"], [tension, music], "(E) reordered")
	mu.call("remove_track", 0)
	eq(ed.record()["playlist"], [music], "(E) removed")
	mu.call("set_autostart", true)
	check(bool(ed.record()["music_autostart"]), "(E) autostart")
	check(mu.call("add_layer", river), "(E) an ambience layer")
	mu.call("set_layer_volume", 0, 0.4)
	mu.call("set_layer_enabled", 0, false)
	var layer: Dictionary = (ed.record()["ambience"] as Array)[0]
	check(is_equal_approx(Store.f(layer["volume"]), 0.4) and not bool(layer["enabled"]), "(E) layer volume / off at the start")
	mu.call("set_combat_music", fight)
	eq(str(ed.record()["combat_music"]), fight, "(E) combat music")
	ed.undo()
	eq(str(ed.record()["combat_music"]), "", "(E) undo")
	ed.redo()
	mu.call("set_map_sound", "mill_snd", true)
	check(bool(ed.find("sound", "mill_snd")["enabled"]), "(E) a map sound source on at the start")
	check(mu.call("set_map_sound", "mill_snd", false), "(E) … and off again")
	await frames(2)
	check(_panel_has("Track_0") and _panel_has("Layer_0") and _panel_has("MapSound_mill_snd") and _panel_has("PlaceSoundSource"), "(E) rows")

	# ---------------------------------------------------------------- F assets
	ed.set_tool("asset")
	var asst: EdTool = ed.tool
	await frames(1)
	check(_panel_has("Library") and _panel_has("LibKind") and _panel_has("LibSearch") and _panel_has("Quick") and _panel_has("QuickLight") and _panel_has("QuickSound") and _panel_has("SceneAssets"),
		"(F) asset panel: library, quick, scene assets")
	check(_panel_has("Lib_" + fire_img), "(F) the library lists the image")
	check(asst.call("arm_object", fire_img), "(F) arm the campfire")
	await frames(1)
	check(_panel_has("Armed"), "(F) the armed card")
	var oid := str(asst.call("place", Vector2(820, 1250), {}))
	check(not oid.is_empty() and not ed.find("object", oid).is_empty(), "(F) a click places the object")
	check(not ed.is_map_item("object", oid) and not ed.is_locked("object", ed.find("object", oid)), "(F) … a free scene asset")
	ed.edit("Scale", [{"kind": "object", "id": oid}], func(d: Dictionary) -> void:
		d["scale"] = 2.0
		d["rotation"] = 45.0
		d["gm_only"] = true)
	var o := ed.find("object", oid)
	check(is_equal_approx(Store.f(o["scale"]), 2.0) and is_equal_approx(Store.f(o["rotation"]), 45.0) and bool(o["gm_only"]), "(F) fully editable (scale, rotation, visibility)")
	ed.select([{"kind": "object", "id": oid}])
	check(ed.begin_move(Store.v2(o["pos"])), "(F) movable")
	ed.update_move(Store.v2(o["pos"]) + Vector2(100, 0))
	ed.end_move(true)
	asst.call("arm_light", "")
	var lid := str(asst.call("place", Vector2(700, 1300), {"alt": true}))
	check(not lid.is_empty() and not ed.is_map_item("light", lid), "(F) quick light placed")
	eq(Store.v2(ed.find("light", lid)["pos"]), Vector2(700, 1300), "(F) ⌥ = no snapping")
	ed.edit("dim", [{"kind": "light", "id": lid}], func(d: Dictionary) -> void: d["dim"] = 12.0)
	eq(Store.f(ed.find("light", lid)["dim"]), 12.0, "(F) the scene light's radius can change")
	asst.call("arm_sound", river)
	var sndid := str(asst.call("place", Vector2(900, 1300), {}))
	check(not sndid.is_empty() and str(ed.find("sound", sndid).get("asset_id", "")) == river, "(F) sound source placed with its sound")
	asst.call("disarm")
	eq(str(asst.get("mode")), "", "(F) Esc / done puts it away")
	# a library drop on the map
	ed.set_tool("select")
	var before_objs := ed.arr("object").size()
	ed.place_assets([fire_img], Vector2(1000, 1300))
	eq(ed.arr("object").size(), before_objs + 1, "(F) a dropped library picture becomes a scene object")
	eq(ed.tool.id, "asset", "(F) … with the asset tool")
	ed.place_assets([fire_img], Vector2(1100, 1300), "map")
	eq(ed.arr("object").size(), before_objs + 2, "(F) the layer wheel's “Map” becomes Props (no map image)")
	eq(ed.arr("image").size(), 0, "(F) … no map image")
	await frames(2)
	check(_panel_has("Asset_" + oid), "(F) the scene assets list")

	# ---------------------------------------------------------------- G note pins
	ed.set_tool("note")
	var nt: EdTool = ed.tool
	var pid := str(nt.place_at(Vector2(1300, 900)))
	check(not pid.is_empty() and not ed.is_map_item("note", pid), "(G) a scene pin")
	await frames(2)
	check(_panel_has("ScenePins") and _panel_has("Pin_" + pid), "(G) listed")
	eq((nt.call("scene_pins") as Array).size(), 1, "(G) one scene pin")
	eq(int(nt.call("map_pin_count")), 1, "(G) the map's pin counted")
	ed.select([{"kind": "note", "id": "mpin"}])
	check(not ed.begin_move(Vector2(2200, 200)), "(G) a map pin is not moved")
	ed.clear_selection()

	# ---------------------------------------------------------------- H save
	ed.save_now(true)
	eq(FileAccess.get_md5(Library.doc_path(mid)), h0, "(H) the map file is never written")
	var ov := MapOverlay.load_file(sdir)
	check(SceneRules.is_clean(ov), "(H) the overlay is clean")
	var lv: Dictionary = (ov.get("levels", {}) as Dictionary).get("main", {})
	var add: Dictionary = lv.get("add", {})
	var add_ids := func(key: String) -> Array: return (add.get(key, []) as Array).map(func(it: Dictionary) -> String: return str(it.get("id", "")))
	check((add_ids.call("objects") as Array).has(oid) and (add_ids.call("lights") as Array).has(lid) and (add_ids.call("sounds") as Array).has(sndid), "(H) scene assets = overlay add")
	var saved_o: Array = (add.get("objects", []) as Array).filter(func(it: Dictionary) -> bool: return str(it.get("id", "")) == oid)
	check(not saved_o.is_empty() and is_equal_approx(Store.f((saved_o[0] as Dictionary)["scale"]), 2.0), "(H) … with their edits")
	check((add_ids.call("regions") as Array).has(a_east) and (add_ids.call("regions") as Array).has(a_mid), "(H) scene areas saved")
	var saved_a: Array = (add.get("regions", []) as Array).filter(func(it: Dictionary) -> bool: return str(it.get("id", "")) == a_east)
	check(not saved_a.is_empty() and str((saved_a[0] as Dictionary).get("color", "")) == "#3bb3a4" and bool((saved_a[0] as Dictionary).get("revealed", false)), "(H) … with colour + revealed at the start")
	check((add_ids.call("notes") as Array).has(pid), "(H) the scene pin saved")
	var ch: Dictionary = lv.get("change", {})
	eq((ch.get("regions", {}) as Dictionary).get("r_mill", {}), {"revealed": true}, "(H) the map room: only its revealed state")
	eq((ch.get("sounds", {}) as Dictionary).get("mill_snd", {}), {"enabled": false}, "(H) the map sound source: only its state")
	check((ch.get("objects", {}) as Dictionary).has("torch"), "(H) the torch switch: its state")
	var rec: Dictionary = Store.read_json(sdir.path_join("scene.json"), {})
	eq((rec.get("triggers", []) as Array).size(), (ed.record()["triggers"] as Array).size(), "(H) scene.json triggers")
	var saved_t1 := SceneFlow.find(rec.get("triggers", []), t1)
	check(str(saved_t1.get("name", "")) == "Rotten planks!" and str(saved_t1.get("mode", "")) == "manual" and bool(saved_t1.get("once", false)), "(H) … with name / mode / once")
	check((saved_t1.get("then", []) as Array).any(func(f: Dictionary) -> bool: return str(f.get("type", "")) == "trap" and int(f.get("dc", 0)) == 13), "(H) … with the trap")
	eq(rec.get("playlist", []), [music], "(H) scene.json playlist")
	check(bool(rec.get("music_autostart", false)), "(H) scene.json autostart")
	eq(str(rec.get("combat_music", "")), fight, "(H) scene.json combat music")
	check((rec.get("ambience", []) as Array).size() == 1 and str(((rec["ambience"] as Array)[0] as Dictionary).get("asset_id", "")) == river, "(H) scene.json ambience")
	check((rec.get("handouts", []) as Array).any(func(h: Dictionary) -> bool: return str(h.get("id", "")) == nh), "(H) scene.json handouts (the text handout)")
	check(not lv.has("rasters") and not (ov.get("sections", {}) as Dictionary).has("grid"), "(H) nothing of the map's structure")
	# every P5 panel builds and fits its width (368 px) — in English and in German (longer texts), the flow with the
	# full editor of the trigger that has every effect, the area tool with a selected area, assets armed
	# P8: at the smallest window's panel width (PANEL_MIN_W, ~300 px), and an open card with ONLY a trap effect (its
	# save / DC rows were the widest)
	var lang := I18n.language
	var t_trap := SceneFlow.new_trigger("Trap", "enter_area")
	t_trap["then"] = [SceneFlow.new_effect("trap")]
	ed.edit_record("Trap trigger", func(r: Dictionary) -> void: (r["triggers"] as Array).append(t_trap))
	for lg: String in ["en", "de"]:
		I18n.setup(lg)
		for tid: String in ["flow", "flow_trap", "area", "states", "fog", "music", "asset", "note"]:
			ed.set_tool(tid.trim_suffix("_trap"))
			match tid:
				"flow_trap":
					ed.tool.call("pick_trigger", str(t_trap["id"]), true)
				"flow":
					ed.tool.call("pick_trigger", t1, true)
				"area":
					ed.select([{"kind": "region", "id": a_east}])
				"asset":
					ed.tool.call("arm_light", "")
			ed.rebuild_options()
			await frames(2)
			check(ed.panel.body.get_child_count() > 0 and not ed.panel_title().is_empty(), "(H) %s panel (%s)" % [tid, lg])
			var w := ed.panel.get_combined_minimum_size().x
			check(w <= UI.s(SceneEditorView.PANEL_MIN_W) + 1.0, "(H) the %s panel fits the smallest width in %s (%d: %s)" % [tid, lg, int(w), _widest(ed.panel, UI.s(SceneEditorView.PANEL_MIN_W) - 40.0)])
			ed.clear_selection()
		ed.get_tool("asset").call("disarm")
	I18n.setup(lang)
	ed.undo()   # (the trap trigger)
	# leaving the view stops a sound preview (gate fix: it kept playing after navigating away)
	var mt := ed.get_tool("music")
	mt.set("previewing", music)
	ed.hide()
	await frames(1)
	eq(str(mt.get("previewing")), "", "(H) hiding the view stops the sound preview")
	ed.queue_free()
	await frames(2)
	print("scene_flow_ui_test: %d checks, %d failures" % [checks, failures])
