extends Node
## Wave 8 playgap regression tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/playgap_test.gd
## (1) live reload of the running map when the editor saves it (runtime state kept, editor edits win, never during a
##     drag, painted sidecars count, no reload without a change), (2) the TV keeps the party's level live during a GM
##     peek (own MapView, player window attached to it, no freeze, level state per view, "TV: <level>"), (3) every TV
##     overlay lies below the blackout and stops while covered, (4) "heard" weather re-evaluated live (PlaySky owns the
##     live signals, CalendarPlayLink steps aside), (5) session lifecycle (stop = pause, End session), (6) saving throws
##     for targeted tokens with real bonuses + apply damage once, (7) wave-7/8 requests (exhaustion chips, place_party
##     links its combatant, grid note of estimated pictures, weather on the GM map, initiative crit words).
## The windowed pixel part (no fog leak onto the TV during a peek, blackout over a dice roll) is
## tests/playgap_tv_pixel_shot.gd.

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	await _test_live_reload()
	await _test_reload_busy_and_signature()
	await _test_tv_level()
	await _test_blackout_layers()
	await _test_weather_live()
	await _test_session_lifecycle()
	await _test_saves()
	await _test_requests()
	_test_i18n()
	print("playgap_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	return t


## Ground floor ("main", outdoor) with a PC, a goblin (7 HP) and a door; upper floor "Oben" with an orc.
## Returns [doc, up id].
func _doc() -> Array:
	var doc := Model.map("Turm", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	var gob := _token("Goblin", Vector2(600, 600), "monster", "gob1")
	gob["hp"] = 7
	gob["hp_max"] = 7
	doc["tokens"].append(gob)
	var door := Model.wall("door")
	door["id"] = "door1"
	door["points"] = [[1000, 500], [1000, 600]]
	door["door"] = Model.DOOR_DOOR
	doc["walls"].append(door)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Oben")
	var orc := _token("Orc", Vector2(900, 300), "monster", "orc1")
	(MapLevels.data_of(doc, str(up["id"]))["tokens"] as Array).append(orc)
	return [doc, str(up["id"])]


func _scene(title: String, doc: Dictionary, running: bool = true) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("Gap %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	if running:
		s["status"] = "running"
		Campaigns.save_session(s)
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _lib_tokens(doc: Dictionary, lid: String) -> Array:
	return MapLevels.data_of(doc, lid)["tokens"]

# ================================================================ (1) live reload

func _test_live_reload() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("Reload", r[0])
	Play.start_scene(sc)
	await frames(2)
	var v := Play.get_view()
	var map_id := str(sc["map_id"])
	# runtime state of the game: PC moved, goblin hurt + poisoned, door open, darkness, LOS, GM camera, TV view
	v.move_token("pc1", Vector2(420, 380))
	Play.token_add_hp("gob1", -3)
	Play.token_toggle_condition("gob1", "Poisoned")
	Play.toggle_door("door1")
	Play.set_darkness(0.4)
	v.set_view(Vector2(700, 500), 0.8)
	Play.send_tv_view(Vector2(640, 480), false)
	var tv_c: Vector2 = Store.v2(Play.tv["center"])
	PlayLevels.show(up)   # the GM peeks at the upper floor: the TV keeps the party's level
	check(PlayLevels.is_peeking() and PlayLevels.tv_level() == MapLevels.FIRST_ID, "(1) peek before the reload")
	var gm_c := v.get_center()
	var gm_z := v.get_zoom()
	# the editor saves: a new wall, the goblin renamed, a new token, the orc deleted, the door locked by default
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	MapLevels.migrate(lib)
	var main_d := MapLevels.data_of(lib, MapLevels.FIRST_ID)
	var wall := Model.wall("solid")
	wall["id"] = "newwall"
	wall["points"] = [[100, 900], [600, 900]]
	(main_d["walls"] as Array).append(wall)
	for t in main_d["tokens"]:
		if str(t["id"]) == "gob1":
			t["name"] = "Goblin boss"
	(main_d["tokens"] as Array).append(_token("Wolf", Vector2(300, 700), "monster", "wolf1"))
	var up_d := MapLevels.data_of(lib, up)
	(up_d["tokens"] as Array).clear()
	var reloads := Play.live_reloads
	var got := {"n": 0}
	var cb := func() -> void: got["n"] = int(got["n"]) + 1
	Play.map_reloaded.connect(cb)
	Library.save_doc(map_id, lib)
	await get_tree().create_timer(1.0).timeout   # debounced (0.6 s) through Library.item_changed
	Play.map_reloaded.disconnect(cb)
	check(Play.live_reloads == reloads + 1 and int(got["n"]) == 1, "(1) the editor's save reloads the running map once (%d, %d)" % [Play.live_reloads - reloads, got["n"]])
	check(Play.is_running() and str(Play.active_scene().get("id", "")) == str(sc["id"]), "(1) the scene keeps running")
	var doc := Play.active_map()
	# running state kept
	check(MapLevels.active_id(doc) == up, "(1) the GM's level is kept (%s)" % MapLevels.active_id(doc))
	check(PlayLevels.is_peeking() and PlayLevels.tv_level() == MapLevels.FIRST_ID, "(1) the TV still shows the party's level after the reload")
	var pc := Play.find_token_any("pc1")
	check(Store.v2(pc.get("pos")).distance_to(Vector2(420, 380)) < 0.5, "(1) PC position kept (%s)" % str(pc.get("pos")))
	var gob := Play.find_token_any("gob1")
	check(Store.i(gob.get("hp", -1)) == 4, "(1) goblin HP kept (%s)" % str(gob.get("hp")))
	check((gob.get("conditions", []) as Array).has("Poisoned"), "(1) goblin condition kept")
	check(str(gob.get("name", "")) == "Goblin boss", "(1) the editor's rename wins (%s)" % str(gob.get("name", "")))
	check(not Play.find_token_any("wolf1").is_empty(), "(1) a token added in the editor appears")
	check(Play.find_token_any("orc1").is_empty(), "(1) a token deleted in the editor is gone")
	var walls: Array = MapLevels.data_of(doc, MapLevels.FIRST_ID)["walls"]
	var has_wall := false
	var door_state := -1
	for w in walls:
		if str(w["id"]) == "newwall":
			has_wall = true
		if str(w["id"]) == "door1":
			door_state = int(w.get("door_state", -1))
	check(has_wall, "(1) the new wall is in the live map")
	check(door_state == Model.DOOR_OPEN, "(1) the opened door stays open (%d)" % door_state)
	check(absf(Play.darkness() - 0.4) < 0.01 or absf(PlayLevels.tv_view().get_map()["environment"].get("darkness", 0.0) - 0.4) < 0.01, "(1) the darkness of the party's level is kept")
	check(v.get_center().distance_to(gm_c) < 1.0 and absf(v.get_zoom() - gm_z) < 0.001, "(1) GM camera kept")
	check(Store.v2(Play.tv["center"]).distance_to(tv_c) < 1.0, "(1) TV view kept")
	# the editor locks the door in its defaults: the editor's change wins over the running "open"
	PlayLevels.show(MapLevels.FIRST_ID)
	var lib2: Dictionary = Library.load_doc(map_id).duplicate(true)
	for w in MapLevels.data_of(lib2, MapLevels.FIRST_ID)["walls"]:
		if str(w["id"]) == "door1":
			w["door_state"] = Model.DOOR_LOCKED
	Library.save_doc(map_id, lib2)
	check(Play.reload_map_live(), "(1) direct reload")
	check(v.get_door_state("door1") == Model.DOOR_LOCKED, "(1) a door state changed in the editor wins (%d)" % v.get_door_state("door1"))
	check(Store.v2(Play.find_token("pc1").get("pos")).distance_to(Vector2(420, 380)) < 0.5, "(1) PC still where the game put it")
	# the saved scene state carries the merged result
	Play.save_now()
	var st: Variant = Store.read_json(Play.state_path(), {})
	check(st is Dictionary and str((st as Dictionary).get("map_id", "")) == map_id, "(1) state saved after the reload")
	Play.stop()
	await frames(2)


func _test_reload_busy_and_signature() -> void:
	var r := _doc()
	var sc := _scene("Busy", r[0])
	Play.start_scene(sc)
	await frames(2)
	var map_id := str(sc["map_id"])
	# no content change → nothing reloads
	var n0 := Play.live_reloads
	Library.save_doc(map_id, Library.load_doc(map_id))
	await get_tree().create_timer(0.9).timeout
	check(Play.live_reloads == n0, "(1) a save without a content change reloads nothing")
	check(not Play.reload_map_live(), "(1) reload_map_live() without a change → false")
	# never during an active drag
	var busy := {"on": true}
	var old_busy: Callable = Play.interaction_busy
	Play.interaction_busy = func() -> bool: return bool(busy["on"])
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	lib["name"] = "Turm (edited)"
	Library.save_doc(map_id, lib)
	await get_tree().create_timer(1.2).timeout
	check(Play.live_reloads == n0, "(1) no reload while the GM drags")
	busy["on"] = false
	await get_tree().create_timer(0.8).timeout
	check(Play.live_reloads == n0 + 1, "(1) the reload follows right after the drag (%d)" % (Play.live_reloads - n0))
	check(str(Play.active_map().get("name", "")) == "Turm (edited)", "(1) the new name is live")
	Play.interaction_busy = old_busy
	# painted terrain / cave PNGs (not in the JSON) change the signature
	var s1 := Play.map_signature(map_id, Library.load_doc(map_id))
	var p := Library.doc_path(map_id)
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.save_png(p.get_basename() + ".terrain.png")
	var s2 := Play.map_signature(map_id, Library.load_doc(map_id))
	check(s1 != s2, "(1) a painted terrain file counts as a change")
	img.save_png(MapLevels.level_file(p.get_basename() + ".cave.png", str(r[1])))
	check(Play.map_signature(map_id, Library.load_doc(map_id)) != s2, "(1) a painted file of another level counts too")
	# pure merge: the editor's token move wins, untouched running values stay
	var old_lib: Dictionary = (r[0] as Dictionary).duplicate(true)
	var new_lib: Dictionary = old_lib.duplicate(true)
	for t in new_lib["tokens"]:
		if str(t["id"]) == "gob1":
			t["pos"] = [1500, 900]
	var state := {"map": {"tokens": [{"id": "gob1", "pos": [610, 610], "hp": 2}, {"id": "pc1", "pos": [1, 1]}]}}
	Play.merge_library_edits(state, old_lib, new_lib)
	var toks: Array = state["map"]["tokens"]
	check(Store.v2(toks[0]["pos"]) == Vector2(1500, 900) and int(toks[0]["hp"]) == 2, "(1) merge: the editor's move wins, running HP stays")
	check(Store.v2(toks[1]["pos"]) == Vector2(1, 1), "(1) merge: untouched tokens keep their running position")
	Play.stop()
	await frames(2)

# ================================================================ (2) TV level during a GM peek

func _test_tv_level() -> void:
	var r := _doc()
	var up: String = r[1]
	Play.start_scene(_scene("Tv", r[0]))
	await frames(2)
	var v := Play.get_view()
	# a stand-in player window (headless cannot open the native one)
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	Play.window = w
	PlayLevels.on_window_opened()
	await frames(1)
	check(w.view == v, "(2) no peek: the TV shows the GM's view")
	PlayLevels.show(up)
	await frames(1)
	var tvv := PlayLevels.tv_view()
	check(PlayLevels.is_peeking() and tvv != v and tvv != null, "(2) peek: the TV gets its own MapView")
	check(w.view == tvv and w.has_map(), "(2) the player window is attached to the party's level")
	check(not w.is_frozen() and not bool(Play.tv.get("freeze", false)), "(2) the TV is NOT frozen during a peek")
	check(w.player_viewport().render_target_update_mode == SubViewport.UPDATE_ALWAYS, "(2) the TV keeps rendering live")
	check(MapLevels.active_id(tvv.get_map()) == MapLevels.FIRST_ID and MapLevels.count(tvv.get_map()) == 1, "(2) the TV's world holds only the party's level")
	check(tvv.find_item("token", "orc1").is_empty() and not tvv.find_item("token", "pc1").is_empty(), "(2) the GM's level never enters the TV's world")
	check(MapLevels.active_id(Play.active_map()) == up, "(2) the GM view shows the upper floor")
	check(tvv.get_map_world() != v.get_map_world(), "(2) two worlds: GM level and TV level render separately")
	# live: the goblin's HP (initiative, while the GM looks elsewhere) reaches the TV's level
	var cb := PlayInitiative.combatant("Goblin", "monster")
	cb["token_id"] = "gob1"
	cb["hp"] = 7
	cb["hp_max"] = 7
	cb = Play.initiative.add(cb)
	Play.initiative.damage(str(cb["id"]), 2)
	check(Store.i(tvv.find_item("token", "gob1").get("hp", -1)) == 5, "(2) HP changes reach the TV's level live (%s)" % str(tvv.find_item("token", "gob1").get("hp")))
	# a token arriving by the stairs on the party's level appears on the TV
	check(v.move_token_to_level("orc1", MapLevels.FIRST_ID), "(2) the orc takes the stairs down")
	check(not tvv.find_item("token", "orc1").is_empty(), "(2) …and appears on the TV live")
	# fog per level: a manual reveal on the GM's level does not touch the TV's fog snapshot
	var before := tvv.fog.snapshot()
	v.fog_reveal_rect(Rect2(1300, 750, 400, 300))
	check(str(tvv.fog.snapshot()) == str(before), "(2) the GM's reveal on another level does not reach the TV's fog")
	# the indicator
	var bar := PlayLevels.build_bar()
	add_child(bar)
	var lbl: Label = bar.get_meta("tv_label")
	check(lbl.text == I18n.t("TV: %s") % MapLevels.level_name(Play.active_map(), MapLevels.FIRST_ID), "(2) indicator \"TV: <level>\" (%s)" % lbl.text)
	check(lbl.get_combined_minimum_size().x > 10.0, "(2) the indicator label takes room in the option bar (was clipped to 0 px)")
	# pings on the GM's level do not pan the TV during a peek
	Play.tv["mode"] = "physical"
	var c0: Vector2 = Store.v2(Play.tv["center"])
	Play.ping(Vector2(1900, 1150))
	check(Store.v2(Play.tv["center"]) == c0, "(2) a ping on the GM's level does not pan the TV")
	# back to the party's level: peek over, the window returns to the GM's view
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	check(not PlayLevels.is_peeking() and w.view == v, "(2) back on the party's level: one world again")
	check(Play.tv_level.view == null, "(2) the TV's own MapView is freed (no cost when idle)")
	bar.queue_free()
	Play.window = null
	w.detach()   # like Play.close_player_window: the live view forgets the window's camera
	w.queue_free()
	Play.stop()
	await frames(2)

# ================================================================ (3) blackout above every overlay

func _test_blackout_layers() -> void:
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	await frames(2)
	var order := w.layer_order()
	var bi := order.find(w.blackout_layer())
	check(bi >= 0, "(3) blackout layer found")
	for c: Control in [w.dice, w.weather, w.fx]:
		check(order.find(c) >= 0 and order.find(c) < bi, "(3) %s lies below the blackout" % c.name)
	var handout: Control = w.get("_handout")
	var hud: Control = w.get("_hud")
	var map_rect: Control = w.get("_map_rect")
	for c: Control in [handout, hud, map_rect]:
		check(order.find(c) < bi, "(3) handout / banner + initiative strip / map (pings live in the map world) below the blackout")
	w.set_blackout(true, "Pause")
	check(w.is_covered(), "(3) covered")
	check(w.dice.blocked and w.dice.is_covered(), "(3) the dice overlay is blocked under the blackout")
	check(not w.weather.visible, "(3) no weather animation under the blackout")
	check(w.player_viewport().render_target_update_mode == SubViewport.UPDATE_DISABLED, "(3) the map is not rendered under the blackout")
	w.set_blackout(false)
	check(not w.dice.blocked and w.player_viewport().render_target_update_mode == SubViewport.UPDATE_ALWAYS, "(3) blackout off: everything back")
	w.set_ready_screen(true, "Ready", "")
	check(w.dice.blocked, "(3) the Ready screen covers too")
	w.set_ready_screen(false)
	w.set_calibration(true)
	check(w.dice.blocked, "(3) the calibration screen covers too")
	w.set_calibration(false)
	# through Play (TV tab / B key)
	Play.window = w
	Play.set_blackout(true)
	check(w.is_covered() and w.dice.blocked, "(3) Play.set_blackout covers the dice overlay")
	Play.set_blackout(false)
	Play.window = null
	w.queue_free()
	await frames(2)

# ================================================================ (4) weather heard live

func _test_weather_live() -> void:
	var r := _doc()
	var doc: Dictionary = r[0]
	MapLevels.find(doc, MapLevels.FIRST_ID)["outdoor"] = true
	MapLevels.find(doc, str(r[1]))["outdoor"] = false
	doc["environment"]["daylight"] = true
	var sc := _scene("Sky", doc)
	Play.start_scene(sc)
	await frames(2)
	var cid := str(sc["campaign_id"])
	var bus := CampaignCalendar.bus()
	var mine := false
	for con in bus.ambience_changed.get_connections():
		if (con["callable"] as Callable).get_object() == Play.sky:
			mine = true
	check(mine, "(4) PlaySky listens to the calendar's live signals itself")
	var link := bus.get_node_or_null("PlayLink")
	if link != null and link.has_method("play_handles_live"):
		check(bool(link.call("play_handles_live")), "(4) CalendarPlayLink steps aside")
	check(Play.sky.heard_now() == 1, "(4) outdoors: the weather is heard (%d)" % Play.sky.heard_now())
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	PlayLevels.show(str(r[1]))
	await frames(2)
	check(Play.sky.heard_now() == 0, "(4) the party goes indoors: not heard any more, re-evaluated live (%d)" % Play.sky.heard_now())
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(2)
	check(Play.sky.heard_now() == 1, "(4) outdoors again: heard")
	# GM weather overlay setting (off by default)
	check(not PlaySky.weather_gm_enabled(), "(4) weather on the GM map is off by default")
	Play.sky.set_weather_gm(true)
	CampaignCalendar.set_now(cid, CampaignCalendar.now(cid))
	check(Play.sky.weather_on_gm() == Play.sky.follows_daylight(), "(4) GM weather follows the shown level's time of day")
	Play.sky.set_weather_gm(false)
	Play.stop()
	await frames(2)

# ================================================================ (5) session lifecycle

func _test_session_lifecycle() -> void:
	var r := _doc()
	var sc := _scene("Life", r[0])
	var cid := str(sc["campaign_id"])
	var sid := str(sc["session_id"])
	Play.start_scene(sc)
	await frames(2)
	check(str(SessionLog.live().get("session_id", "")) == sid, "(5) the running session's log is live")
	Play.stop()
	await frames(1)
	check(SessionLog.is_paused(sid), "(5) Play stop = pause of the session log")
	check(str(Campaigns.get_session(cid, sid).get("status", "")) == "running", "(5) stopping a scene does not end the session")
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	check(not SessionLog.is_paused(sid) and str(SessionLog.live().get("session_id", "")) == sid, "(5) the next scene resumes the log")
	check(Play.end_session(true), "(5) End session")
	await frames(1)
	check(not Play.is_running(), "(5) Play stops")
	check(str(Campaigns.get_session(cid, sid).get("status", "")) == "done", "(5) the session is completed")
	var ended := false
	for e in SessionLog.entries(cid, sid):
		if str((e as Dictionary).get("kind", "")) == "session_end":
			ended = true
	check(ended, "(5) the log says the session ended")
	check(not Play.end_session(), "(5) nothing to end when Play is not running")

# ================================================================ (6) saves for targeted tokens

func _test_saves() -> void:
	var r := _doc()
	var doc: Dictionary = r[0]
	var ch := Model.character("Rin")
	ch["class_name"] = "Rogue"
	ch["level"] = 3
	ch["abilities"]["dex"] = 16
	ch["hp"] = 20
	ch["hp_max"] = 20
	Campaigns.save_character(ch)
	for t in doc["tokens"]:
		if str(t["id"]) == "pc1":
			t["character_id"] = str(ch["id"])
			t["hp"] = 20
			t["hp_max"] = 20
	var sc := _scene("Saves", doc)
	Play.start_scene(sc)
	await frames(2)
	var payload := {"k": "save", "dc": 13, "ab": "dex", "l": "Fire breath", "w": "Dragon", "d": ["4d6"], "h": true}
	check(PlaySaves.rollable(payload), "(6) a save link with DC + ability is rollable for tokens")
	Play.save_target_source = func() -> PackedStringArray: return PackedStringArray(["pc1", "gob1"])
	check(PlaySaves.target_tokens() == PackedStringArray(["pc1", "gob1"]), "(6) targets = the template's tokens")
	var res := PlaySaves.roll(payload, PlaySaves.target_tokens())
	check(bool(res.get("ok", false)) and (res.get("saves", []) as Array).size() == 2, "(6) one save per targeted token")
	var by := {}
	for e in res.get("saves", []):
		by[PlaySaves.token_of(e)] = e
	check(int((by.get("pc1", {}) as Dictionary).get("bonus", -99)) == 5, "(6) the rogue's real Dex save bonus +5 (got %s)" % str((by.get("pc1", {}) as Dictionary).get("bonus")))
	check(int((by.get("gob1", {}) as Dictionary).get("bonus", -99)) == 0, "(6) a bare token: bonus 0")
	for id: String in by:
		var e: Dictionary = by[id]
		var ok := int(e.get("total", 0)) >= 13
		check(bool(e.get("success", false)) == ok or bool(e.get("auto_fail", false)), "(6) %s: pass / fail vs DC 13" % id)
	var hp0 := {"pc1": Store.i(Play.find_token("pc1").get("hp")), "gob1": Store.i(Play.find_token("gob1").get("hp"))}
	var n := PlaySaves.apply_damage(res)
	var dmg := {}
	for id: String in by:
		dmg[id] = maxi(0, int((by[id] as Dictionary).get("damage", 0)))
	check(Store.i(Play.find_token("pc1").get("hp")) == maxi(0, int(hp0["pc1"]) - int(dmg["pc1"])), "(6) damage applied to the PC (half on a success / Evasion)")
	check(Store.i(Play.find_token("gob1").get("hp")) == maxi(0, int(hp0["gob1"]) - int(dmg["gob1"])), "(6) damage applied to the goblin")
	check(n == (1 if int(dmg["pc1"]) > 0 else 0) + (1 if int(dmg["gob1"]) > 0 else 0), "(6) apply count")
	check(PlaySaves.apply_damage(res) == 0, "(6) damage is applied once")
	# a save link in Play's stat block rolls for the targets and shows the card in the play view
	var host := Control.new()
	host.size = Vector2(1100, 680)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(6)
	Play.save_target_source = func() -> PackedStringArray: return PackedStringArray(["pc1"])
	check(PlaySaves.handle_meta(DiceText.meta_for(payload)), "(6) the save link is handled by Play")
	await frames(2)
	var card: Control = pv.call("save_card")
	check(card != null and card.visible, "(6) the result card is shown in the play view")
	var hp_before := Store.i(Play.find_token("pc1").get("hp"))
	var applied := false
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text == I18n.t("Apply damage"):
			(b as Button).pressed.emit()
			applied = (b as Button).disabled and (b as Button).text == I18n.t("Damage applied")
	check(applied, "(6) the card's \"Apply damage\" button applies once and says so")
	check(Store.i(Play.find_token("pc1").get("hp")) < hp_before or hp_before == 0, "(6) the card's button took the HP")
	var self_save := PlaySaves.roll({"k": "save", "dc": 10, "ab": "", "l": "x"}, PackedStringArray(["pc1"]))
	check(not bool(self_save.get("ok", true)), "(6) a save without an ability is refused (the picker asks)")
	host.queue_free()
	Play.save_target_source = Callable()
	Play.stop()
	await frames(2)

# ================================================================ (7) open requests

func _test_requests() -> void:
	# gengap: "Exhaustion 3" on a sheet is ON for the Exhaustion chip and reads as its level
	check(PlayPanel.condition_on(["Exhaustion 3"], "Exhaustion"), "(7) Exhaustion chip on at level 3")
	check(PlayPanel.condition_label("Exhaustion", ["Exhaustion 3"]) == I18n.t("Exhaustion %d") % 3, "(7) chip label names the level")
	var l: Array = ["Poisoned", "Exhaustion 3"]
	check(not PlayPanel.toggle_condition_in(l, "Exhaustion") and l == ["Poisoned"], "(7) toggling off removes every level (%s)" % str(l))
	check(PlayPanel.toggle_condition_in(l, "Exhaustion") and l.has("Exhaustion"), "(7) toggling on sets level 1")
	var ini := PlayInitiative.new()
	var c := ini.add(PlayInitiative.combatant("Rin", "pc"))
	c["conditions"] = ["Exhaustion 2"]
	check(ini.has_condition(str(c["id"]), "Exhaustion"), "(7) initiative: any exhaustion level counts")
	# journalgap-fix: a PC placed after joining the initiative is linked to its combatant
	var r := _doc()
	var doc: Dictionary = r[0]
	(doc["tokens"] as Array).assign((doc["tokens"] as Array).filter(func(t: Variant) -> bool: return str((t as Dictionary)["kind"]) != "pc"))
	var sc := _scene("Link", doc)
	var camp := Campaigns.get_campaign(str(sc["campaign_id"]))
	var ch := Model.character("Brom")
	Campaigns.save_character(ch)
	(camp["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(camp)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	for t in Play.tokens():
		if str((t as Dictionary).get("character_id", "")) == str(ch["id"]):
			Play.remove_token(str(t["id"]))
	Play.add_party_to_initiative(false)
	var placed := Play.place_party(Vector2(500, 500))
	var cb := {}
	for x in Play.initiative.combatants:
		if str(x.get("character_id", "")) == str(ch["id"]):
			cb = x
	check(not placed.is_empty() and str(cb.get("token_id", "")) == str(placed[0]["id"]), "(7) place_party links the waiting combatant to the new token")
	Play.stop()
	await frames(2)
	# mapgap: an estimated picture map shows "Grid: estimated" in Play
	var item := Library.create_item("image", "Cave picture", {})
	item["meta"] = {"w": 2000, "h": 1400, "grid_px": 100.0, "grid_guess": true}
	Library.save_item(item)
	var st := MapProps.grid_status(Library.get_item(str(item["id"])))
	var c2 := Campaigns.create_campaign("Pic")
	var s2 := Campaigns.create_session(str(c2["id"]), "S")
	var sc2 := Campaigns.create_scene(str(c2["id"]), str(s2["id"]), "Pic")
	sc2["map_id"] = str(item["id"])
	Campaigns.save_scene(sc2)
	Play.start_scene(Campaigns.find_scene(str(sc2["id"])))
	await frames(2)
	var gs := Play.map_grid_status()
	check(str(gs.get("state", "")) == "estimated" and str(st.get("state", "")) == "estimated", "(7) Play reports the picture's estimated grid (%s)" % str(gs.get("state", "")))
	check(not bool(Play.active_map()["grid"].get("visible", true)), "(7) an estimated grid is not drawn over the picture")
	var host7 := Control.new()
	host7.size = Vector2(1100, 680)
	get_tree().root.add_child(host7)
	var pv7: Control = (load("res://play/play_view.gd") as GDScript).new()
	host7.add_child(pv7)
	pv7.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(8)
	var note: Button = pv7.get("_grid_note")
	check(note != null and note.visible and note.text.contains(I18n.t("estimated – calibrate")), "(7) the option bar says the grid is estimated")
	check(note != null and note.get_parent() is HFlowContainer, "(7) the grid note wraps with the option bar (never widens it past the window)")
	check(pv7.get_combined_minimum_size().x <= 1100.0, "(7) the play view fits the minimum window with the grid note (%d)" % int(pv7.get_combined_minimum_size().x))
	host7.queue_free()
	Play.stop()
	await frames(2)
	# dicegap-fix: initiative crit words come from the dice module
	var ini2 := PlayInitiative.new()
	var seen := false
	for i in 400:
		var rr := ini2.roll_d20(0)
		if int(rr["natural"]) == 20:
			seen = true
			check(str(rr["text"]).ends_with(DiceEngine.crit_text({"crit": true}, true)), "(7) initiative natural 20 wording (%s)" % rr["text"])
			break
	check(seen, "(7) a natural 20 within 400 rolls")


func _test_i18n() -> void:
	var data: Dictionary = preload("res://play/i18n_de.gd").DATA
	for k in ["Map updated", "TV: %s", "Apply damage", "Also on my map", "Stop weather sounds", "Grid: %s", "Damage applied to %d tokens."]:
		check(data.has(k), "(i18n) German for \"%s\"" % k)
