extends Node
## Headless tests of the wave-5 play work (review findings + action menu / rotation / random encounters):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_wave5_test.gd

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	MapAssets.register_composite("pw5-torch", _torch_doc())
	await _test_autoplace_marker()
	await _test_missing_map_keeps_state()
	await _test_tokens_added_later()
	await _test_map_changed()
	await _test_deleted_session()
	await _test_traces()
	await _test_actions_persist()
	await _test_hp_conditions()
	await _test_encounter()
	await _test_view_menu()
	Play.stop()
	print("play_wave5_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


# ---------------------------------------------------------------- fixtures

static func _torch_doc() -> Dictionary:
	var c := Model.composite("Torch")
	c["components"] = [Model.component("sprite"), Model.component("light"), Model.component("particles")]
	return c


## Map 1600×1000, a wall between left and right half with a door, a monster in the right room,
## optionally a party marker in the left room, a torch object and a trace image.
func _map_doc(with_marker: bool) -> Dictionary:
	var doc := Model.map("W5 test map", 1600, 1000)
	var w := Model.wall()
	w["points"] = [[800, 0], [800, 450]]
	doc["walls"].append(w)
	var w2 := Model.wall()
	w2["points"] = [[800, 550], [800, 1000]]
	doc["walls"].append(w2)
	var door := Model.wall("door")
	door["points"] = [[800, 450], [800, 550]]
	door["door"] = Model.DOOR_DOOR
	door["id"] = "door1"
	doc["walls"].append(door)
	var mon := Model.token("Ogre")
	mon["id"] = "mon1"
	mon["kind"] = "monster"
	mon["pos"] = [1250, 450]
	doc["tokens"].append(mon)
	if with_marker:
		var m := Model.token("Party")
		m["id"] = "marker1"
		m["kind"] = "marker"
		m["pos"] = [350, 450]
		doc["tokens"].append(m)
	var o := Model.map_object("pw5-torch")
	o["id"] = "torch1"
	o["pos"] = [400, 300]
	doc["objects"].append(o)
	var tr_d: Dictionary = Model.trace_image("")
	tr_d["id"] = "trace1"
	tr_d["visible"] = true
	doc["traces"] = [tr_d]
	return doc


## Campaign with 2 active characters, one session, one scene on a fresh map item.
func _setup(with_marker: bool) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("W5 campaign %d" % _n)
	for nm in ["Ada", "Bo"]:
		var ch := Model.character(nm)
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "S")
	var item: Dictionary = Library.create_item("map", "W5 map %d" % _n, {"doc": _map_doc(with_marker)})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Scene %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"campaign": c, "session": s, "scene": sc, "map_id": str(item["id"])}


func _pcs() -> Array:
	var out: Array = []
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			out.append(t)
	return out


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}

# ---------------------------------------------------------------- findings

## Finding 3: party only around a party marker, never next to the first (monster) token.
func _test_autoplace_marker() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	var pcs := _pcs()
	check(pcs.size() == 2, "autoplace: 2 PCs placed around the party marker (got %d)" % pcs.size())
	var cell := Play.get_view().get_cell_px()
	for t in pcs:
		check(Store.v2(t["pos"]).distance_to(Vector2(350, 450)) <= cell * 2.9, "autoplace: PC next to the marker, not the monster")
		check(Store.v2(t["pos"]).x < 800.0, "autoplace: PC stays in the marker's room")
	Play.stop()
	var b := _setup(false)
	Play.start_scene(b["scene"])
	check(_pcs().is_empty(), "autoplace: no party marker → nothing placed next to the monster")
	Play.get_view().flush_updates()
	check(not Play.get_view().is_position_visible_to_players(Vector2(1250, 450)), "autoplace: the monster's room is not revealed")
	Play.place_party(Vector2(300, 300))
	check(_pcs().size() == 2, "place_party places the missing characters")
	check(Play.place_party(Vector2(300, 300)).is_empty(), "place_party does not duplicate")
	Play.stop()


## Finding 2: a scene whose map cannot be resolved keeps its saved map state; the map coming back
## loads it again (also the "library not loaded yet" case: the map shows up later).
func _test_missing_map_keeps_state() -> void:
	var a := _setup(true)
	var sc: Dictionary = a["scene"]
	Play.start_scene(sc)
	var pc := str(_pcs()[0]["id"])
	Play.get_view().move_token(pc, Vector2(550, 750))
	Play.initiative.add(PlayInitiative.combatant("Ogre"))
	Play.stop()
	var doc: Dictionary = Library.load_doc(str(a["map_id"])).duplicate(true)
	Library.delete_item(str(a["map_id"]))
	await frames(2)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	check(Play.is_running() and not Play.has_map(), "missing map: scene runs without a map")
	check(Play.initiative.combatants.size() == 1, "missing map: saved initiative kept")
	Play.save_now()
	var st := _state(sc)
	check(st.get("map") is Dictionary and (st["map"]["tokens"] as Array).size() == 4, "missing map: saved map section carried over (tokens %s)" % str((st.get("map", {}) as Dictionary).get("tokens", []).size() if st.get("map") is Dictionary else -1))
	check(st.has("gm_view") and st.has("environment") and str(st.get("map_id", "")) == str(a["map_id"]), "missing map: environment / gm view / map id kept")
	# the map comes back under the same id (trash restore, editor re-creates it) while the scene runs
	Library.create_item("map", "W5 restored", {"id": str(a["map_id"]), "doc": doc})
	await frames(4)
	check(Play.has_map(), "map restored → loaded into the running scene")
	check(Store.v2(Play.find_token(pc).get("pos")).distance_to(Vector2(550, 750)) < 1.0, "map restored → saved token position back")
	check(_pcs().size() == 2, "map restored → no duplicate party")
	Play.stop()


## Finding 4: tokens added to the map in the editor after the first start appear; tokens removed
## during play do not come back.
func _test_tokens_added_later() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	Play.remove_token("mon1")
	Play.stop()
	var doc: Dictionary = Library.load_doc(str(a["map_id"])).duplicate(true)
	var t := Model.token("AddedInEditor")
	t["kind"] = "npc"
	t["pos"] = [200, 800]
	doc["tokens"].append(t)
	Library.save_doc(str(a["map_id"]), doc)
	Play.start_scene(Campaigns.find_scene(str(a["scene"]["id"])))
	check(not Play.find_token(str(t["id"])).is_empty(), "token added in the editor after the first start appears")
	check(Play.find_token("mon1").is_empty(), "token removed during play stays removed")
	check(_pcs().size() == 2, "party kept")
	Play.stop()


## Finding 5: the running scene gets another map → reload with the new map, state belongs to it.
func _test_map_changed() -> void:
	var a := _setup(true)
	var sc: Dictionary = a["scene"]
	Play.start_scene(sc)
	var doc_b := _map_doc(false)
	var nt := Model.token("OrcB")
	nt["id"] = "orcB"
	nt["kind"] = "monster"
	nt["pos"] = [1300, 800]
	doc_b["tokens"].append(nt)
	var item_b: Dictionary = Library.create_item("map", "W5 map B", {"doc": doc_b})
	var live: Dictionary = Campaigns.find_scene(str(sc["id"]))
	live["map_id"] = str(item_b["id"])
	Campaigns.save_scene(live)
	await frames(2)
	check(Play.has_map() and not Play.find_token("orcB").is_empty(), "map change → the running scene shows map B")
	check(_pcs().is_empty(), "map change → map B has no marker: no party placed")
	Play.save_now()
	check(str(_state(sc).get("map_id", "")) == str(item_b["id"]), "map change → state.json belongs to map B")
	Play.stop()
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	check(not Play.find_token("orcB").is_empty() and _pcs().is_empty(), "restart → map B with its own tokens (not A's)")
	Play.stop()


## Findings 7 / 8: deleting the session of the running scene stops Play without writing into the
## trashed folder.
func _test_deleted_session() -> void:
	var a := _setup(true)
	var sc: Dictionary = a["scene"]
	Play.start_scene(sc)
	var dir: String = Campaigns.scene_dir(sc)
	Play.get_view().move_token(str(_pcs()[0]["id"]), Vector2(500, 500))
	Play.mark_dirty()
	Campaigns.delete_session(str(a["campaign"]["id"]), str(a["session"]["id"]))
	await frames(2)
	check(not Play.is_running(), "deleted session → Play stops")
	Play.save_now()
	await get_tree().create_timer(1.8).timeout
	check(not DirAccess.dir_exists_absolute(dir), "deleted session → no zombie scene folder (%s)" % dir)
	var b := _setup(true)
	Play.start_scene(b["scene"])
	var dir2: String = Campaigns.scene_dir(b["scene"])
	Campaigns.delete_campaign(str(b["campaign"]["id"]))
	await frames(2)
	check(not Play.is_running(), "deleted campaign → Play stops")
	await get_tree().create_timer(1.8).timeout
	check(not DirAccess.dir_exists_absolute(dir2), "deleted campaign → no zombie folder")


## Finding 9: trace images are hidden on the GM play map unless switched on.
func _test_traces() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	check(Play.has_traces(), "trace fixture present")
	check(not bool(Play.active_map()["traces"][0]["visible"]), "trace image hidden in play by default")
	Play.set_show_traces(true)
	check(bool(Play.active_map()["traces"][0]["visible"]), "trace image can be switched on")
	Play.set_show_traces(false)
	var lib: Dictionary = Library.load_doc(str(a["map_id"]))
	check(bool(lib["traces"][0]["visible"]), "the library map keeps its trace visibility")
	Play.stop()

# ---------------------------------------------------------------- wave-5 features

## Action menu actions (torch, door, token rotation / visibility, object visibility) persist with
## the scene and come back on restart.
func _test_actions_persist() -> void:
	var a := _setup(true)
	var sc: Dictionary = a["scene"]
	Play.start_scene(sc)
	var acts := Play.item_actions("object", "torch1")
	var ids: Array = []
	for x in acts:
		ids.append(x["id"])
	check(ids.has("switch_off:light"), "torch offers extinguish (got %s)" % str(ids))
	check(Play.run_item_action("object", "torch1", "switch_off:light"), "extinguish runs")
	check(Play.has_unsaved_changes(), "action marks the scene dirty")
	check(Play.run_item_action("wall", "door1", "open"), "door opens through the action menu")
	check(Play.run_item_action("token", "mon1", "rotate_cw"), "rotate 90° right")
	Play.run_item_action("token", "mon1", "rotate", {"deg": 15.0})
	check(absf(Store.f(Play.find_token("mon1")["rotation"]) - 105.0) < 0.5, "token rotation 105°")
	Play.run_item_action("token", "mon1", "hide")
	check(bool(Play.find_token("mon1")["hidden"]), "hide token")
	Play.run_item_action("object", "torch1", "hide")
	check(bool(Play.get_view().find_item("object", "torch1")["gm_only"]), "hide object")
	Play.stop()
	var st := _state(sc)
	check(st.get("map") is Dictionary and st["map"].get("switches", {}).has("torch1"), "switch state saved in state.json")
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	var v: MapView = Play.get_view()
	check(not v.get_object_switch("torch1", "light"), "torch stays extinguished after restart")
	check(v.get_door_state("door1") == Model.DOOR_OPEN, "door stays open after restart")
	check(absf(Store.f(Play.find_token("mon1")["rotation"]) - 105.0) < 0.5, "rotation restored")
	check(bool(Play.find_token("mon1")["hidden"]), "hidden token restored")
	check(bool(v.find_item("object", "torch1")["gm_only"]), "hidden object restored")
	check(str(_state(sc).get("fog_size", [])) != "[]", "fog_size stored next to fog.png")
	Play.stop()


func _test_hp_conditions() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	var t := Play.find_token("mon1")
	t["hp"] = 20
	t["hp_max"] = 30
	Play.token_add_hp("mon1", -5)
	check(Store.i(Play.find_token("mon1")["hp"]) == 15, "token hp -5 (no combatant)")
	Play.token_add_hp("mon1", 50)
	check(Store.i(Play.find_token("mon1")["hp"]) == 30, "heal capped at max")
	check(Play.token_toggle_condition("mon1", "Prone") and Play.token_conditions("mon1").has("Prone"), "condition on a token")
	# PC with a combatant: through the initiative → token + character sheet
	var pc: Dictionary = _pcs()[0]
	var ch: Dictionary = Campaigns.get_character(str(pc["character_id"]))
	ch["hp"] = 10
	ch["hp_max"] = 12
	Play.add_party_to_initiative()
	Play.token_add_hp(str(pc["id"]), -3)
	check(Store.i(Play.initiative.find_by_token(str(pc["id"]))["hp"]) == 7, "pc damage goes through the initiative")
	check(Store.i(Campaigns.get_character(str(pc["character_id"]))["hp"]) == 7, "pc damage reaches the sheet")
	Play.token_toggle_condition(str(pc["id"]), "Poisoned")
	check(Play.find_token(str(pc["id"]))["conditions"].has("Poisoned"), "pc condition mirrored to the token")
	Play.stop()


func _test_encounter() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	var e1 := Model.encounter_entry("Goblin")
	e1["count"] = 3
	e1["hp"] = 7
	var e2 := Model.encounter_entry("Wolf")
	e2["hp"] = 11
	var before := Play.tokens().size()
	check(Play.encounter_anchor().distance_to(Vector2(350, 450)) < 1.0, "encounter anchor = party marker")
	var n := Play.spawn_encounter([e1, e2], Vector2.INF, true, true)
	check(n == 4 and Play.tokens().size() == before + 4, "random encounter spawned 4 tokens (n=%d)" % n)
	var hidden_all := true
	for t in Play.tokens():
		if str(t.get("name", "")).begins_with("Goblin") or str(t.get("name", "")).begins_with("Wolf"):
			hidden_all = hidden_all and bool(t["hidden"])
			check(Store.v2(t["pos"]).distance_to(Vector2(350, 450)) < 800.0 and Store.v2(t["pos"]).distance_to(Vector2(350, 450)) > 150.0, "spawned near (not on) the party marker")
	check(hidden_all, "spawned enemies are hidden from the players (GM only)")
	check(Play.initiative.combatants.size() == 4, "spawned enemies are in the initiative")
	var linked := true
	for c in Play.initiative.combatants:
		linked = linked and not str(c["token_id"]).is_empty()
	check(linked, "combatants linked to their tokens")
	# at a clicked point
	var e3 := Model.encounter_entry("Bandit")
	Play.spawn_encounter([e3], Vector2(1200, 800), false, false)
	var bandit: Dictionary = {}
	for t in Play.tokens():
		if str(t.get("name", "")).begins_with("Bandit"):
			bandit = t
	check(not bandit.is_empty() and Store.v2(bandit["pos"]).distance_to(Vector2(1200, 800)) < 120.0 and not bool(bandit["hidden"]), "spawn at a clicked point, visible on request")
	Play.stop()


## The play view: action popover (open on a token, run an action, Esc closes), the spawn bar and
## the fog legend are real controls inside the window.
func _test_view_menu() -> void:
	var a := _setup(true)
	Play.start_scene(a["scene"])
	var host := Control.new()
	host.size = Vector2(1400, 860)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(3)
	await frames(10)
	var runs0: int = pv.get("compact_runs")
	await frames(30)
	check(int(pv.get("compact_runs")) == runs0, "toolbar compaction settles (no layout feedback loop: %d → %d)" % [runs0, int(pv.get("compact_runs"))])
	host.size = Vector2(1100, 680)
	await frames(5)
	var runs1: int = pv.get("compact_runs")
	await frames(30)
	check(int(pv.get("compact_runs")) == runs1, "toolbar compaction settles at the minimum size")
	host.size = Vector2(1400, 860)
	await frames(3)
	var menu: PlayActionMenu = pv.call("action_menu")
	var tools: PlayTools = pv.get("tools")
	tools.item_menu_requested.emit("token", "mon1", Vector2(1250, 450), Vector2(300, 200))
	await frames(2)
	check(menu.is_open() and menu.kind == "token" and menu.item_id == "mon1", "token click opens the action menu")
	check(menu.get_parent() != null and pv.is_ancestor_of(menu), "the menu is mounted in the play view (in-window)")
	var texts := _texts(menu)
	check(texts.has("Rotate 90° right") or _has_tooltip(menu, "Rotate 90° right"), "menu offers rotation")
	check(texts.has("Hide from players"), "menu offers hide (got %s)" % str(texts))
	check(texts.has("Center TV view on this token") and texts.has("Ping") and texts.has("Remove token"), "menu offers TV / ping / remove")
	_press(menu, "Hide from players")
	await frames(2)
	check(bool(Play.find_token("mon1")["hidden"]), "menu action hides the token")
	check(menu.is_open() and _texts(menu).has("Show to players"), "menu stays open and follows the new state")
	check(not menu.call("_focus_inside"), "the menu does not steal the keyboard focus on open")
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	tab.pressed = true
	menu._input(tab)
	check(menu.call("_focus_inside"), "Tab moves the keyboard focus into the menu")
	var sp := InputEventKey.new()
	sp.keycode = KEY_SPACE
	sp.pressed = true
	menu._input(sp)
	check(not menu.call("_focus_inside"), "Space releases the menu focus (stays 'next turn')")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	menu._input(esc)
	check(not menu.is_open(), "Esc closes the menu")
	tools.item_menu_requested.emit("object", "torch1", Vector2(400, 300), Vector2(200, 150))
	await frames(2)
	check(_texts(menu).has("Extinguish"), "torch menu: Extinguish")
	_press(menu, "Extinguish")
	await frames(2)
	check(not Play.get_view().get_object_switch("torch1", "light"), "torch extinguished from the menu")
	tools.map_menu_requested.emit(Vector2(300, 300), Vector2(100, 100))
	await frames(2)
	check(menu.kind == "map" and _texts(menu).has("Send TV view here"), "map point menu")
	menu.close()
	# rotation with the tools (Shift+wheel uses rotate_by_steps)
	tools.rotate_by_steps("mon1", 1.0)
	check(absf(Store.f(Play.find_token("mon1")["rotation"]) - 15.0) < 0.5, "Shift+wheel step = 15°")
	# random encounter result → spawn bar → near the party
	var e := Model.encounter_entry("Kobold")
	e["count"] = 2
	pv.call("encounter_ready", [e])
	var bar: Control = pv.get("_spawn_bar")
	check(bar.visible, "encounter result shows the spawn bar")
	var n: int = pv.call("spawn_pending")
	check(n == 2 and not bar.visible, "spawn bar places the encounter near the party")
	# placement mode: next click spawns
	pv.call("encounter_ready", [Model.encounter_entry("Rat")])
	tools.begin_place(func(p: Vector2) -> void: pv.call("spawn_pending", p), "x")
	check(tools.is_placing(), "placement mode on")
	tools.cancel()
	check(not tools.is_placing(), "Esc cancels the placement mode")
	pv.free()
	host.free()
	Play.stop()


func _texts(n: Node) -> Array:
	var out: Array = []
	for c in n.find_children("*", "Button", true, false):
		out.append((c as Button).text)
	return out


func _has_tooltip(n: Node, tip: String) -> bool:
	for c in n.find_children("*", "Button", true, false):
		if (c as Button).tooltip_text == tip:
			return true
	return false


func _press(n: Node, text: String) -> void:
	for c in n.find_children("*", "Button", true, false):
		if (c as Button).text == text:
			(c as Button).pressed.emit()
			return
	check(false, "button '%s' not found" % text)
