extends Node
## Headless logic tests of the play module:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, msg: String, eps: float = 0.01) -> void:
	check(absf(a - b) <= eps, "%s (got %f, expected %f)" % [msg, a, b])


func run() -> void:
	_test_calibration()
	_test_initiative()
	_test_placement()
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/play_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	await _test_scene_flow(d)
	_test_handouts(d)
	await _test_switching(d)
	await _test_language_switch(d)
	Play.stop()
	_test_i18n()
	print("play_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _test_calibration() -> void:
	# 43" 4K: sqrt(3840² + 2160²) / 43 = 102.46 ppi
	near(PlayCalibration.ppi(43.0, 3840, 2160), 102.46, "ppi 43in 4K")
	near(PlayCalibration.ppi(43.0, 1920, 1080), 51.23, "ppi 43in 1080p")
	near(PlayCalibration.ppi(0.0, 1920, 1080), 0.0, "ppi without diagonal")
	# 43" 16:9 is 951.9 mm wide
	near(PlayCalibration.width_mm_from_diagonal(43.0, 1920, 1080), 951.94, "width from diagonal", 0.05)
	near(PlayCalibration.diagonal_from_width_mm(951.94, 1920, 1080), 43.0, "diagonal from width", 0.01)
	near(PlayCalibration.ppi_from_width(951.94, 1920), 51.23, "ppi from width")
	# 1 inch cells of a 100 px grid on 51.23 ppi → zoom 0.5123
	near(PlayCalibration.zoom_for(51.23, 25.4, 100.0), 0.5123, "zoom for 1 inch", 0.0005)
	near(PlayCalibration.zoom_for(102.46, 25.4, 70.0), 1.4637, "zoom for 4K, 70 px grid", 0.0005)
	near(PlayCalibration.zoom_for(51.23, 38.1, 100.0), 0.7685, "zoom for 1.5 inch", 0.0005)
	near(PlayCalibration.zoom_for(51.23, 25.4, 100.0, 1.02), 0.5225, "zoom with fine tune", 0.0005)
	near(PlayCalibration.cell_mm_at(51.23, PlayCalibration.zoom_for(51.23, 25.0, 140.0), 140.0), 25.0, "cell size round trip", 0.001)
	var p := PlayCalibration.default_profile(3840, 2160)
	check(not PlayCalibration.is_calibrated(p), "default profile is not calibrated")
	p["diagonal_in"] = 55.0
	check(PlayCalibration.is_calibrated(p), "profile with diagonal is calibrated")
	# the framebuffer may be scaled (1920 wide on a 4K panel): same physical size, half the ppi
	near(PlayCalibration.profile_ppi(p, 3840.0), 80.11, "profile ppi native")
	near(PlayCalibration.profile_ppi(p, 1920.0), 40.05, "profile ppi scaled")
	near(PlayCalibration.profile_zoom(p, 1920.0, 100.0), 0.4005, "profile zoom", 0.0005)
	p["width_mm"] = 1000.0
	near(PlayCalibration.profile_width_mm(p), 1000.0, "measured width wins")
	PlayCalibration.save_profile("9:100x100", p)
	var back := PlayCalibration.load_profile("9:100x100", Vector2i(100, 100))
	near(Store.f(back.get("width_mm")), 1000.0, "profile persisted in settings")
	check(PlayCalibration.profile_key(1, Vector2i(3840, 2160)) == "1:3840x2160", "profile key")


func _test_initiative() -> void:
	var ini := PlayInitiative.new()
	ini.rng.seed = 7
	var signals := [0]
	ini.changed.connect(func() -> void: signals[0] += 1)
	var defs := [["Thalia", "pc", 18.0, 4], ["Goblin", "monster", 18.0, 2], ["Oger", "monster", 5.0, -1], ["Borin", "pc", 12.0, 0]]
	var ids: Array = []
	for def: Array in defs:
		var c := PlayInitiative.combatant(str(def[0]), str(def[1]))
		c["init"] = def[2]
		c["init_bonus"] = def[3]
		c["hp"] = 20
		c["hp_max"] = 20
		ini.add(c)
		ids.append(c["id"])
	check(signals[0] == 4, "add emits changed")
	check(not ini.in_combat() and ini.round_no == 0, "not in combat before start")
	ini.start()
	var order: Array = []
	for c in ini.combatants:
		order.append(c["name"])
	check(order == ["Thalia", "Goblin", "Borin", "Oger"], "order by init, tie by bonus: %s" % str(order))
	check(ini.round_no == 1 and ini.current()["name"] == "Thalia", "start → round 1, first combatant")
	ini.next_turn()
	check(ini.current()["name"] == "Goblin", "next turn")
	ini.prev_turn()
	ini.prev_turn()
	check(ini.current()["name"] == "Thalia" and ini.round_no == 1, "cannot go before the first turn")
	for i in 4:
		ini.next_turn()
	check(ini.round_no == 2 and ini.current()["name"] == "Thalia", "round counter increments after the last combatant")
	ini.prev_turn()
	check(ini.round_no == 1 and ini.current()["name"] == "Oger", "previous turn goes back a round")
	ini.next_turn()
	# hp
	var gob := str(ids[1])
	ini.set_temp_hp(gob, 5)
	ini.damage(gob, 8)
	check(Store.i(ini.find(gob)["hp"]) == 17 and Store.i(ini.find(gob)["hp_temp"]) == 0, "temp hp absorb damage first")
	ini.heal(gob, 100)
	check(Store.i(ini.find(gob)["hp"]) == 20, "heal caps at max")
	ini.damage(gob, 50)
	check(Store.i(ini.find(gob)["hp"]) == 0, "hp does not go below 0")
	check(bool(ini.find(gob)["dead"]), "monster at 0 hp is dead")
	ini.next_turn()
	check(ini.current()["name"] == "Borin", "dead combatants are skipped")
	var thalia := str(ids[0])
	ini.damage(thalia, 50)
	check(not bool(ini.find(thalia)["dead"]) and ini.has_condition(thalia, "Unconscious"), "PC at 0 hp is unconscious, not dead")
	ini.heal(thalia, 3)
	check(not ini.has_condition(thalia, "Unconscious"), "healing wakes a PC")
	# conditions / concentration
	check(ini.toggle_condition(thalia, "Poisoned") and ini.has_condition(thalia, "Poisoned"), "toggle condition on")
	check(not ini.toggle_condition(thalia, "Poisoned") and not ini.has_condition(thalia, "Poisoned"), "toggle condition off")
	ini.set_concentration(thalia, true)
	check(bool(ini.find(thalia)["concentration"]), "concentration flag")
	# adding mid-combat keeps the current turn
	var cur := ini.current_id()
	var late := PlayInitiative.combatant("Nachzügler", "npc")
	late["init"] = 30.0
	ini.add(late)
	check(ini.current_id() == cur and ini.combatants[0]["name"] == "Nachzügler", "adding mid-combat keeps the turn and sorts")
	ini.set_init(str(ids[2]), 25.0)
	check(ini.combatants[1]["name"] == "Oger" and ini.current_id() == cur, "manual initiative re-sorts, keeps turn")
	# encounter entries
	var e := Model.encounter_entry("Wolf")
	e["count"] = 3
	e["init_bonus"] = 2
	e["hp"] = 11
	var wolves := ini.add_encounter_entry(e, true, true)
	check(wolves.size() == 3 and wolves[0]["name"] == "Wolf 1" and wolves[2]["name"] == "Wolf 3", "encounter copies are numbered")
	check(is_equal_approx(float(wolves[0]["init"]), float(wolves[2]["init"])), "group roll shares one initiative")
	check(float(wolves[0]["init"]) >= 3.0 and float(wolves[0]["init"]) <= 22.0, "roll is d20 + bonus")
	check(Store.i(wolves[1]["hp_max"]) == 11, "entry hp copied")
	# public order hides hidden combatants and monster hp
	wolves[0]["hidden"] = true
	var pub := ini.public_order()
	var names: Array = []
	for r in pub:
		names.append(str(r.get("name", "")))
	check(not names.has("Wolf 1") and names.has("Wolf 2"), "hidden combatants are not in the public order")
	for r in pub:
		if str(r.get("name", "")) == "Wolf 2":
			check(not r.has("hp") or str(r.get("hp", "")).is_empty() or Store.i(r.get("hp_max", 0)) == 0, "monster hp hidden from players: %s" % str(r))
	# remove / persistence
	ini.remove(str(wolves[1]["id"]))
	check(ini.find(str(wolves[1]["id"])).is_empty(), "remove")
	var dump: Variant = JSON.parse_string(JSON.stringify(ini.to_dict()))
	var other := PlayInitiative.new()
	other.from_dict(dump)
	check(other.combatants.size() == ini.combatants.size() and other.round_no == ini.round_no and other.current_id() == ini.current_id(), "initiative JSON round trip")
	ini.stop()
	check(not ini.in_combat() and ini.current().is_empty(), "stop ends combat")
	ini.clear()
	check(ini.is_empty(), "clear")


func _test_placement() -> void:
	var grid := Model.grid()
	var cell: float = MapGeo.grid_px(grid)
	var anchor := Vector2(cell * 5.5, cell * 5.5)
	var spots := Play.placement_positions(anchor, 5, grid, [anchor])
	check(spots.size() == 5, "placement count")
	var seen := {}
	for p in spots:
		check(p.distance_to(anchor) > cell * 0.5, "occupied anchor cell is skipped")
		check(p.distance_to(anchor) < cell * 1.6, "first ring is used first")
		check(is_equal_approx(fposmod(p.x, cell), cell * 0.5) and is_equal_approx(fposmod(p.y, cell), cell * 0.5), "snapped to cell centres")
		check(not seen.has(p), "no duplicates")
		seen[p] = true
	# blocked cells come last
	var blocked := func(_a: Vector2, b: Vector2) -> bool: return b.x > anchor.x + 1.0
	var s2 := Play.placement_positions(anchor, 3, grid, [], blocked)
	for p in s2:
		check(p.x <= anchor.x + 1.0, "reachable cells are preferred")
	var s3 := Play.placement_positions(anchor, 2, grid, [], Callable(), Rect2(anchor - Vector2(cell, cell) * 0.6, Vector2(cell, cell) * 1.2))
	check(s3.size() == 2, "placement falls back to the anchor when out of room")
	var ch := Model.character("Borin")
	ch["darkvision"] = 12.0
	ch["vision_range"] = 20.0
	ch["light"] = {"bright": 4.0, "dim": 8.0, "color": "#ffb561"}
	ch["token_asset"] = "asset-x"
	ch["hp"] = 7
	ch["hp_max"] = 30
	ch["conditions"] = ["Prone"]
	var t := Play.token_from_character(ch)
	check(t["kind"] == "pc" and t["character_id"] == ch["id"], "token links the character")
	check(is_equal_approx(float(t["vision"]["darkvision"]), 12.0) and is_equal_approx(float(t["vision"]["range"]), 20.0) and bool(t["vision"]["enabled"]), "vision from the sheet")
	check(is_equal_approx(float(t["light"]["bright"]), 4.0), "carried light from the sheet")
	check(t["asset_id"] == "asset-x" and t["hp"] == 7 and t["hp_max"] == 30 and t["conditions"] == ["Prone"], "image / hp / conditions from the sheet")


func _pcs() -> Array:
	var out: Array = []
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			out.append(t)
	return out


func _test_scene_flow(d: Dictionary) -> void:
	var scene: Dictionary = d["scenes"][0]
	check(not Play.is_running() and Play.active_scene().is_empty(), "nothing runs initially")
	Play.start_scene(scene)
	check(Play.is_running() and Play.has_map(), "scene with map is running")
	check(Play.active_scene()["id"] == scene["id"], "active scene")
	check(str(Campaigns.find_scene(str(scene["id"])).get("status", "")) == "active", "scene marked active")
	check(str(Campaigns.get_session(str(scene["campaign_id"]), str(scene["session_id"])).get("status", "")) == "running", "session marked running")
	check(Play.get_view() != null and Play.get_view().get_map() == Play.active_map(), "live MapView shows the live map")
	# no party marker on the map → nothing is auto-placed (review tv-fog finding 3); the GM places
	# the party: 3 active characters (not the retired one)
	check(_pcs().is_empty(), "no auto placement without a party marker")
	var anchor := Store.v2(Play.tokens()[0]["pos"])
	Play.place_party(anchor)
	var pcs := _pcs()
	check(pcs.size() == 3, "3 PC tokens placed, got %d" % pcs.size())
	var cell := Play.get_view().get_cell_px()
	for t in pcs:
		check(Store.v2(t["pos"]).distance_to(anchor) <= cell * 2.9, "PC placed near the first token")
		check(not Campaigns.get_character(str(t["character_id"])).is_empty(), "PC token linked to a character")
	var borin: Dictionary = {}
	for t in pcs:
		if str(t["name"]).begins_with("Borin"):
			borin = t
	check(not borin.is_empty() and Store.f(borin["light"].get("bright", 0.0)) == 4.0 and Store.f(borin["vision"]["darkvision"]) == 12.0, "sheet light + darkvision on the token")
	check(borin.get("color", "") == "#e0a84a", "token colour from the player")
	check(Play.auto_place_pcs().is_empty(), "no second auto placement")
	# the library document is untouched (live copy)
	var lib_doc: Dictionary = Library.load_doc(str(d["map_id"]))
	check((lib_doc["tokens"] as Array).size() == Play.tokens().size() - 3, "library map is not modified by live play")

	# mutate: token, door, light, fog mode, darkness, initiative, tv view
	var view: MapView = Play.get_view()
	var tid := str(pcs[0]["id"])
	view.move_token(tid, Vector2(750, 1050))
	Play.set_token_hidden(str(Play.tokens()[0]["id"]), false)
	var door := ""
	for w in Play.active_map()["walls"]:
		if Store.i(w.get("door", 0)) == Model.DOOR_DOOR and Store.i(w.get("door_state", 0)) == Model.DOOR_CLOSED:
			door = str(w["id"])
			break
	check(not door.is_empty(), "demo map has a closed door")
	check(Play.toggle_door(door) == Model.DOOR_OPEN, "door opens")
	var light_id := str(Play.active_map()["lights"][0]["id"])
	check(not Play.toggle_light(light_id), "light switched off")
	Play.set_fog_mode("manual")
	Play.set_darkness(0.4)
	Play.add_party_to_initiative()
	check(Play.initiative.combatants.size() == 3, "party in initiative")
	check(not str(Play.initiative.combatants[0]["token_id"]).is_empty(), "combatants linked to tokens")
	var spawned := Play.spawn_entry(scene["encounter"][0], true, true, Vector2(900, 1500))
	check(spawned.size() == 2 and Play.tokens().size() == pcs.size() + 3 + 2, "encounter spawned tokens + combatants")
	var gt := Play.find_token(str(spawned[0]["token_id"]))
	check(not gt.is_empty() and bool(gt["hidden"]) and bool(spawned[0]["hidden"]), "spawned monsters start hidden and linked")
	Play.initiative.start()
	Play.initiative.next_turn()
	# hp / conditions mirror to token + character sheet
	var pc_c := Play.initiative.find_by_token(tid)
	Play.initiative.damage(str(pc_c["id"]), 5)
	Play.initiative.toggle_condition(str(pc_c["id"]), "Prone")
	var ch: Dictionary = Campaigns.get_character(str(pc_c["character_id"]))
	check(Store.i(Play.find_token(tid)["hp"]) == Store.i(pc_c["hp"]) and (Play.find_token(tid)["conditions"] as Array).has("Prone"), "hp + conditions mirrored to the token")
	check(Store.i(ch["hp"]) == Store.i(pc_c["hp"]) and (ch["conditions"] as Array).has("Prone"), "hp + conditions mirrored to the character sheet")
	Play.set_tv_mode("free")
	Play.set_tv_zoom(0.8)
	Play.send_tv_view(Vector2(1234, 567), false)
	check(Play.tv_view_rect().get_center().distance_to(Vector2(1234, 567)) < 0.5, "tv view rect follows send_tv_view")
	near(Play.tv_view_rect().size.x, Play.tv_logical_size().x / 0.8, "tv rect size = screen / zoom", 0.5)
	Play.set_tv_mode("fit")
	check(Play.tv_view_rect().grow(1.0).encloses(view.get_map_rect()), "fit shows the whole map")
	Play.set_tv_mode("physical")
	near(Play.tv_zoom(), Play.physical_zoom(), "physical mode uses the locked zoom", 0.0001)
	Play.set_tv_mode("free")
	Play.set_tv_zoom(0.8)
	Play.send_tv_view(Vector2(1234, 567), false)
	Play.set_tv_rotation(90)
	check(Play.tv_logical_size().x < Play.tv_logical_size().y, "rotation swaps the logical screen size")
	Play.set_tv_rotation(0)
	check(Play.has_unsaved_changes(), "changes mark the state dirty")
	var round_no := Play.initiative.round_no
	var cur := Play.initiative.current_id()
	var n_tokens := Play.tokens().size()

	# stop → state.json; restart → everything restored
	Play.stop()
	check(not Play.is_running() and not Play.has_map(), "stopped")
	var path: String = Campaigns.scene_dir(scene).path_join("state.json")
	check(FileAccess.file_exists(path), "state.json written on stop")
	var st: Variant = Store.read_json(path, {})
	check(st is Dictionary and Store.i(st.get("version", 0)) == Play.STATE_VERSION and st.get("map_id", "") == d["map_id"], "state header")
	Play.start_scene(Campaigns.find_scene(str(scene["id"])))
	view = Play.get_view()
	check(Play.tokens().size() == n_tokens, "token count restored (%d vs %d)" % [Play.tokens().size(), n_tokens])
	check(Store.v2(Play.find_token(tid).get("pos")).distance_to(Vector2(750, 1050)) < 1.0, "token position restored")
	check(Store.i(Play.find_token(tid).get("hp", 0)) == Store.i(pc_c["hp"]) and (Play.find_token(tid)["conditions"] as Array).has("Prone"), "token hp + conditions restored")
	check(not bool(Play.tokens()[0].get("hidden", true)), "token visibility restored")
	check(view.get_door_state(door) == Model.DOOR_OPEN, "door state restored")
	check(not bool(view.find_item("light", light_id).get("enabled", true)), "light flag restored")
	check(str(Play.active_map()["fog"]["mode"]) == "manual", "fog mode restored")
	near(Play.darkness(), 0.4, "darkness restored")
	check(Play.initiative.combatants.size() == 5 and Play.initiative.round_no == round_no and Play.initiative.current_id() == cur, "initiative restored")
	check(str(Play.tv["mode"]) == "free" and is_equal_approx(float(Play.tv["zoom"]), 0.8) and Store.v2(Play.tv["center"]).distance_to(Vector2(1234, 567)) < 0.5, "tv view restored")
	check(_pcs().size() == 3, "no duplicate PCs after restore")

	# line of sight off patches the live walls only, and is restored
	var sight_before: Variant = Play.active_map()["walls"][0]["sight"]
	Play.set_los(false)
	check(Store.i(Play.active_map()["walls"][0]["sight"]) == Model.SENSE_NONE, "LOS off: walls do not block sight")
	Play.set_los(true)
	check(Play.active_map()["walls"][0]["sight"] == sight_before, "LOS on: wall sight restored")
	# nudge + wall check
	var from := Store.v2(Play.find_token(tid)["pos"])
	check(Play.nudge_token(tid, Vector2i(0, 1)), "nudge moves a token")
	near(Store.v2(Play.find_token(tid)["pos"]).y, from.y + view.get_cell_px(), "nudge = one cell")
	# party marker
	var m := Play.place_party_marker(Vector2(650, 650))
	check(str(m.get("kind", "")) == "marker" and bool(m["vision"]["enabled"]), "party marker is a vision source")
	var m2 := Play.place_party_marker(Vector2(850, 650))
	check(m2["id"] == m["id"] and Store.v2(Play.party_marker()["pos"]).distance_to(Vector2(850, 650)) < 1.0, "party marker is moved, not duplicated")
	# remove token unlinks the combatant
	Play.remove_token(tid)
	check(Play.find_token(tid).is_empty(), "remove token")
	check(Play.initiative.find_by_token(tid).is_empty(), "combatant unlinked from the removed token")

	# reset: back to the library map, auto placement again, no initiative
	Play.reset_scene()
	check(not FileAccess.file_exists(Campaigns.scene_dir(scene).path_join("fog.png")), "fog file removed by reset")
	check(Play.initiative.is_empty(), "initiative cleared by reset")
	check(_pcs().is_empty() and Play.party_marker().is_empty(), "reset reloads the map (no marker: no party placed)")
	check(view.get_door_state(door) == Model.DOOR_CLOSED, "door closed again after reset")
	await get_tree().process_frame


func _test_handouts(d: Dictionary) -> void:
	var scene: Dictionary = Play.active_scene()
	var h1: Dictionary = scene["handouts"][0]
	var h2: Dictionary = scene["handouts"][1]
	var shown := [0, 0]
	var on_shown := func(_h: Dictionary) -> void: shown[0] += 1
	var on_cleared := func() -> void: shown[1] += 1
	Play.handout_shown.connect(on_shown)
	Play.handout_cleared.connect(on_cleared)
	check(Play.current_handout().is_empty(), "no handout initially")
	Play.show_handout(h1)
	check(Play.current_handout()["id"] == h1["id"] and shown[0] == 1, "show_handout")
	Play.queue_handout(h2, 5.0)
	check(Play.current_handout()["id"] == h1["id"] and Play.queued_handouts().size() == 1, "queued behind the current handout")
	Play.clear_handout()
	check(Play.current_handout()["id"] == h2["id"] and Play.queued_handouts().is_empty() and shown[0] == 2 and shown[1] == 1, "clear shows the next queued handout")
	check(Play.handout_seconds_left() > 4.0, "auto-close timer runs for timed handouts")
	Play.show_handout(h1)
	check(Play.current_handout()["id"] == h1["id"] and is_zero_approx(Play.handout_seconds_left()), "show replaces the current handout and its timer")
	Play.queue_handout(h2)
	Play.clear_all_handouts()
	check(Play.current_handout().is_empty() and Play.queued_handouts().is_empty(), "clear_all empties the queue")
	Play.clear_handout()
	check(shown[1] == 2, "clearing nothing emits nothing (%d)" % shown[1])
	Play.queue_handout(h2)
	check(Play.current_handout()["id"] == h2["id"], "queue shows immediately when idle")
	Play.show_handout({})
	check(Play.current_handout()["id"] == h2["id"], "empty handout is ignored")
	Play.clear_all_handouts()
	Play.handout_shown.disconnect(on_shown)
	Play.handout_cleared.disconnect(on_cleared)
	check(d.has("campaign"), "seed present")


func _test_switching(d: Dictionary) -> void:
	var s1: Dictionary = d["scenes"][0]
	var s2: Dictionary = d["scenes"][1]
	var s3: Dictionary = d["scenes"][2]
	check(Play.session_scenes().size() == 3, "session has 3 scenes")
	check(Play.neighbour_scene(-1).is_empty() and Play.neighbour_scene(1)["id"] == s2["id"], "neighbour scenes")
	var view: MapView = Play.get_view()
	if _pcs().is_empty():
		Play.place_party(Vector2(750, 750))
	var tid := str(_pcs()[0]["id"])
	view.move_token(tid, Vector2(1050, 450))
	Play.add_party_to_initiative()
	Play.initiative.start()
	# → scene without map (theater of the mind)
	Play.switch_scene(Play.neighbour_scene(1))
	check(Play.is_running() and not Play.has_map() and Play.active_scene()["id"] == s2["id"], "scene without map runs")
	check(Play.tokens().is_empty() and Play.initiative.is_empty(), "fresh scene has its own empty state")
	check(str(Campaigns.find_scene(str(s1["id"])).get("status", "")) == "done", "previous scene marked done")
	check(Play.get_view() == view, "the live MapView persists across scenes")
	Play.add_party_to_initiative()
	check(Play.initiative.combatants.size() == 3, "initiative works without a map")
	Play.initiative.next_turn()
	check(Play.tv_view_rect().size == Vector2.ZERO, "no tv rect without a map")
	# → third scene: same map item, independent state
	Play.switch_scene(Campaigns.find_scene(str(s3["id"])))
	check(Play.has_map() and _pcs().is_empty(), "third scene: no party without a marker")
	Play.place_party(Vector2(750, 750))
	check(_pcs().size() == 3, "third scene: party placed")
	check(Store.v2(_pcs()[0]["pos"]).distance_to(Vector2(1050, 450)) > 1.0, "scenes with the same map keep separate state")
	check(Play.initiative.is_empty(), "third scene starts without initiative")
	# ← back to the first: its state returns
	Play.switch_scene(Campaigns.find_scene(str(s1["id"])))
	check(Store.v2(Play.find_token(tid).get("pos")).distance_to(Vector2(1050, 450)) < 1.0, "scene 1 token position survived switching")
	check(Play.initiative.combatants.size() == 3 and Play.initiative.in_combat(), "scene 1 initiative survived switching")
	Play.switch_scene(Campaigns.find_scene(str(s2["id"])))
	check(Play.initiative.combatants.size() == 3 and Play.initiative.round_no == 1, "scene 2 (no map) initiative survived switching")
	# headless: never a player window
	Play.open_player_window()
	Play.open_player_preview()
	check(not Play.is_player_window_open(), "no player window in headless mode")
	Play.set_blackout(true, "Pause")
	check(bool(Play.tv["blackout"]) and Play.tv["blackout_text"] == "Pause", "blackout state without a window")
	Play.set_blackout(false)
	Play.set_freeze(true)
	check(not bool(Play.tv["freeze"]), "freeze needs an open window")
	Play.ping(Vector2(10, 10))
	await get_tree().process_frame


func _find_text(node: Node, text: String) -> bool:
	# the player display button adds its state after a dot ("Player display · Closed")
	if (node is Button or node is Label) and (str(node.get("text")) == text or str(node.get("text")).begins_with(text + " · ")):
		return true
	for c in node.get_children():
		if _find_text(c, text):
			return true
	return false


## App.set_language() emits language_changed and reloads the main scene: the session, the live
## MapView and its runtime state must survive, and the rebuilt play view must re-attach to it.
func _test_language_switch(d: Dictionary) -> void:
	var s1: Dictionary = d["scenes"][0]
	Play.switch_scene(Campaigns.find_scene(str(s1["id"])))
	var view_script: GDScript = load("res://play/play_view.gd")
	var host := Control.new()
	host.size = Vector2(1600, 900)
	get_tree().root.add_child(host)
	var pv: Control = view_script.new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	var live: MapView = Play.get_view()
	check(pv.is_ancestor_of(live), "the play view shows the live MapView")
	check(_find_text(pv, "Player display"), "English play view texts")
	var overlay_before := live.overlay.get_child_count()
	var tokens_before := Play.tokens().size()
	var combatants_before := Play.initiative.combatants.size()
	# what App.set_language("de") does, minus reload_current_scene (the runner has no main scene)
	I18n.setup("de")
	App.language_changed.emit()
	check(is_instance_valid(live) and not pv.is_ancestor_of(live), "language switch parks the live MapView outside the UI")
	pv.free()
	await get_tree().process_frame
	check(is_instance_valid(live) and Play.get_view() == live, "the live MapView survives the UI rebuild")
	check(Play.is_running() and Play.active_scene()["id"] == s1["id"], "the scene keeps running across the language switch")
	check(Play.tokens().size() == tokens_before and Play.initiative.combatants.size() == combatants_before, "runtime state survives the language switch")
	var pv2: Control = view_script.new()
	host.add_child(pv2)
	pv2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	check(pv2.is_ancestor_of(live), "the rebuilt play view re-attaches the live MapView")
	check(live.overlay.get_child_count() == overlay_before, "no stale tool gizmo is left on the live map (%d → %d)" % [overlay_before, live.overlay.get_child_count()])
	check(_find_text(pv2, "Spieleranzeige") and not _find_text(pv2, "Player display"), "the rebuilt play view is German")
	check(PlayFx.label("rain") == "Regen" and PlayTools.tool_label("measure") == "Messen", "const tables follow the language")
	# the player window is a child of the autoload: it stays open and only re-labels itself
	var win := PlayWindow.new()
	check(win.title == "Table Imp – Spieleranzeige", "player window title in German")
	I18n.setup("en")
	win.refresh_texts()
	check(win.title == "Table Imp – Player display", "player window re-titles on language change")
	win.free()
	App.language_changed.emit()
	pv2.free()
	host.free()
	await get_tree().process_frame
	check(Play.is_running() and Play.get_view() == live, "session still alive after switching back")


func _test_i18n() -> void:
	I18n.setup("de")
	check(I18n.language == "de", "German active")
	check(I18n.t("No scene running") == "Keine Szene aktiv", "de: empty state")
	check(I18n.t("Round %d") % 3 == "Runde 3", "de: format pattern")
	check(I18n.t("Free##view") == "Frei" and I18n.t("Hide##fog") == "Verbergen", "de: context keys")
	check(PlayAudio.channel_label("ambience") == "Atmosphäre", "de: channel label from const table")
	check(PlayPanel.condition_label("Poisoned") == "Vergiftet", "de: condition label, stable English key")
	check(PlayPanel.scene_kind_label("combat") == "Kampf", "de: scene kind label")
	check(PlayCalibration.describe({}) == "Nicht kalibriert", "de: calibration summary")
	I18n.setup("en")
	check(I18n.t("Free##view") == "Free" and PlayFx.label("fog") == "Mist", "en: context suffix is stripped")
	check(PlayPanel.condition_label("Poisoned") == "Poisoned" and PlayCalibration.describe({}) == "Not calibrated", "back to English")
