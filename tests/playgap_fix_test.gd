extends Node
## Wave 8 playgap-fix regression tests (headless) — the seven findings of the independent review of playgap:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/playgap_fix_test.gd
## (1) no Callable / lambda kept in a static var of play/ (it aborted every process that built the Play view at exit,
##     rc 134); the play view wires bound methods into the Play autoload and clears them when it leaves the tree.
##     The exit code itself is checked by tests/playgap_fix_exit.sh (a test cannot see its own exit code).
## (2) the editor deletes the level the GM looks at → the remaining levels keep their running tokens (manual, peek,
##     another library level active), also after the autosave.
## (3) LOS off / on patches and restores the walls of EVERY level (TV level view during a peek, level switches).
## (4) picture maps: stable signature, tags / rename reload nothing, a grid change reloads exactly once.
## (5) "heard" weather re-evaluated after a live reload (time of day off, level indoors).
## (6) TV "Follow GM view" holds the players' view during a GM peek (also across a live reload), chip tooltip says so.
## (7) token deletions / level moves of the editor are decided map-wide.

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
	_test_no_static_callables()
	await _test_view_wiring()
	await _test_deleted_level_manual()
	await _test_deleted_level_other_active()
	await _test_deleted_level_peek()
	_test_merge_promote_pure()
	await _test_los_all_levels()
	await _test_picture_signature()
	await _test_heard_after_reload()
	await _test_follow_hold()
	await _test_token_moves_map_wide()
	_test_i18n()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	print("playgap_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	return t


## ground ("main"): PC + goblin (7 HP) + wall; "Oben": orc + wall; "Keller": rat. Returns [doc, up id, cellar id].
func _doc() -> Array:
	var doc := Model.map("Turm", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	var gob := _token("Goblin", Vector2(600, 600), "monster", "gob1")
	gob["hp"] = 7
	gob["hp_max"] = 7
	doc["tokens"].append(gob)
	var w := Model.wall("solid")
	w["id"] = "wall_main"
	w["points"] = [[1000, 0], [1000, 1200]]
	doc["walls"].append(w)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Oben")
	var upd := MapLevels.data_of(doc, str(up["id"]))
	(upd["tokens"] as Array).append(_token("Orc", Vector2(900, 300), "monster", "orc1"))
	var w2 := Model.wall("solid")
	w2["id"] = "wall_up"
	w2["points"] = [[500, 0], [500, 1200]]
	(upd["walls"] as Array).append(w2)
	var cel := MapLevels.add(doc, "Keller")
	var rat := _token("Rat", Vector2(400, 400), "monster", "rat1")
	(MapLevels.data_of(doc, str(cel["id"]))["tokens"] as Array).append(rat)
	return [doc, str(up["id"]), str(cel["id"])]


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("GapFix %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	s["status"] = "running"
	Campaigns.save_session(s)
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _level_of(id: String) -> String:
	for e in MapLevels.all_tokens(Play.active_map()):
		if str((e["token"] as Dictionary).get("id", "")) == id:
			return str(e["level"])
	return ""


func _count(id: String) -> int:
	var n := 0
	for e in MapLevels.all_tokens(Play.active_map()):
		if str((e["token"] as Dictionary).get("id", "")) == id:
			n += 1
	return n


## The library doc of the running scene's map without `lid` (what the editor saves after deleting that level).
func _save_without_level(map_id: String, lid: String, active := "") -> void:
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	MapLevels.migrate(lib)
	if MapLevels.active_id(lib) == lid:
		MapLevels.switch(lib, MapLevels.FIRST_ID)
	var keep: Array = []
	for l in lib["levels"]:
		if str(l["id"]) != lid:
			keep.append(l)
	lib["levels"] = keep
	if not active.is_empty():
		MapLevels.switch(lib, active)
	Library.save_doc(map_id, lib)

# ================================================================ (1) static callables / view wiring

func _test_no_static_callables() -> void:
	var re := RegEx.create_from_string("^\\s*static\\s+var\\s+\\w+\\s*(:\\s*Callable|:?=\\s*(func\\b|Callable\\())")
	var re_assign := RegEx.create_from_string("\\b(PlaySaves|PlayLevels|PlayTools|PlayPanel|PlaySky|PlayFx)\\.\\w+\\s*=\\s*func\\b")
	var bad: Array = []
	for f in DirAccess.get_files_at("res://play"):
		if not f.ends_with(".gd"):
			continue
		var text := FileAccess.get_file_as_string("res://play/" + f)
		var ln := 0
		for line in text.split("\n"):
			ln += 1
			if re.search(line) != null or re_assign.search(line) != null:
				bad.append("%s:%d" % [f, ln])
	check(bad.is_empty(), "(1) no Callable / lambda in a static var of play/ (aborts the process at exit): %s" % str(bad))
	check(not FileAccess.get_file_as_string("res://play/play_saves.gd").contains("static var target_source"), "(1) the static PlaySaves.target_source is gone")
	check("save_target_source" in Play, "(1) Play.save_target_source exists (autoload member)")


func _test_view_wiring() -> void:
	var r := _doc()
	var sc := _scene("Wiring", r[0])
	Play.start_scene(sc)
	await frames(2)
	var host := Control.new()
	host.size = Vector2(1100, 680)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	await frames(4)
	var tools: Variant = pv.get("tools")
	check(tools is PlayTools, "(1) the play view built its tools")
	var src: Callable = Play.save_target_source
	check(src.is_valid() and src.get_object() == tools and src.get_method() == &"save_targets", "(1) save targets = bound method PlayTools.save_targets (no lambda)")
	var busy: Callable = Play.interaction_busy
	check(busy.is_valid() and busy.get_object() == tools and busy.get_method() == &"is_busy", "(1) interaction_busy = bound method PlayTools.is_busy")
	check(PlaySaves.target_tokens() is PackedStringArray, "(1) target_tokens() works through the autoload member")
	host.remove_child(pv)
	check(not Play.save_target_source.is_valid() and not Play.interaction_busy.is_valid(), "(1) leaving the tree clears both hooks")
	host.add_child(pv)
	await frames(1)
	check(Play.save_target_source.is_valid() and Play.save_target_source.get_object() == tools, "(1) re-entering the tree wires them again")
	host.queue_free()
	await frames(3)
	check(not Play.save_target_source.is_valid() and not Play.interaction_busy.is_valid(), "(1) a freed view leaves no hook behind")
	Play.stop()
	await frames(2)

# ================================================================ (2) the editor deletes the GM's level

func _test_deleted_level_manual() -> void:
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	var r := _doc()
	var cel: String = r[2]
	var sc := _scene("DelManual", r[0])
	Play.start_scene(sc)
	await frames(2)
	Play.get_view().move_token("pc1", Vector2(420, 380))
	Play.token_add_hp("gob1", -3)
	PlayLevels.show(cel)
	check(PlayLevels.active() == cel, "(2) GM looks at the cellar")
	_save_without_level(str(sc["map_id"]), cel)
	check(Play.reload_map_live(), "(2) reload")
	var pc := Play.find_token_any("pc1")
	var gob := Play.find_token_any("gob1")
	check(not pc.is_empty() and Store.v2(pc.get("pos")).distance_to(Vector2(420, 380)) < 0.5, "(2) the PC keeps its running position (%s)" % str(pc.get("pos")))
	check(not gob.is_empty() and Store.i(gob.get("hp", -1)) == 4, "(2) the goblin keeps its running HP (%s)" % str(gob.get("hp")))
	check(Play.find_token_any("rat1").is_empty(), "(2) the deleted level's rat is gone (on %s)" % _level_of("rat1"))
	check(_level_of("pc1") == MapLevels.FIRST_ID and _level_of("orc1") == str(r[1]), "(2) tokens stay on their levels")
	check(PlayLevels.active() == MapLevels.FIRST_ID, "(2) the GM is on the party's level now (%s)" % PlayLevels.active())
	# the autosave writes the right state
	Play.save_now()
	var st: Dictionary = Store.read_json(Play.state_path(), {})
	var ids: Array = []
	for t in (st.get("map", {}) as Dictionary).get("tokens", []):
		ids.append(str(t.get("id", "")))
	check(ids.has("pc1") and ids.has("gob1") and not ids.has("rat1"), "(2) state.json keeps the PC and goblin (%s)" % str(ids))
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.stop()
	await frames(2)


func _test_deleted_level_other_active() -> void:
	# the editor saved with ANOTHER remaining level active ("Oben"): the GM goes to the party's level, not the editor's
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	var r := _doc()
	var up: String = r[1]
	var cel: String = r[2]
	var sc := _scene("DelOther", r[0])
	Play.start_scene(sc)
	await frames(2)
	Play.get_view().move_token("pc1", Vector2(430, 330))
	PlayLevels.show(cel)
	_save_without_level(str(sc["map_id"]), cel, up)
	check(Play.reload_map_live(), "(2b) reload")
	check(PlayLevels.active() == MapLevels.FIRST_ID, "(2b) shown: the party's level (%s)" % PlayLevels.active())
	check(Store.v2(Play.find_token_any("pc1").get("pos")).distance_to(Vector2(430, 330)) < 0.5 and _count("pc1") == 1, "(2b) PC kept once")
	check(_level_of("orc1") == up and _count("orc1") == 1 and _count("gob1") == 1, "(2b) the other levels' tokens are kept once")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.stop()
	await frames(2)


func _test_deleted_level_peek() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("DelPeek", r[0])
	Play.start_scene(sc)
	await frames(2)
	Play.get_view().move_token("pc1", Vector2(430, 390))
	Play.token_add_hp("gob1", -2)
	PlayLevels.show(up)
	check(PlayLevels.is_peeking(), "(2c) peeking at the upper floor")
	_save_without_level(str(sc["map_id"]), up)
	check(Play.reload_map_live(), "(2c) reload")
	check(Store.v2(Play.find_token_any("pc1").get("pos")).distance_to(Vector2(430, 390)) < 0.5, "(2c) PC kept (%s on %s)" % [str(Play.find_token_any("pc1").get("pos")), _level_of("pc1")])
	check(Store.i(Play.find_token_any("gob1").get("hp", -1)) == 5, "(2c) goblin HP kept")
	check(Play.find_token_any("orc1").is_empty(), "(2c) the deleted level's orc is gone")
	check(_count("pc1") == 1 and _count("rat1") == 1, "(2c) no duplicates")
	check(PlayLevels.active() == MapLevels.FIRST_ID and not PlayLevels.is_peeking(), "(2c) GM back on the party's level, no peek left")
	Play.stop()
	await frames(2)


func _test_merge_promote_pure() -> void:
	var r := _doc()
	var old_lib: Dictionary = r[0]
	var cel: String = r[2]
	var new_lib := old_lib.duplicate(true)
	var keep: Array = []
	for l in new_lib["levels"]:
		if str(l["id"]) != cel:
			keep.append(l)
	new_lib["levels"] = keep
	var st := {
		"environment": {"darkness": 0.9, "ambient": "#000000", "global_light": false},
		"map": {"level": cel, "tokens": [{"id": "rat1", "pos": [1, 1]}], "doors": {}, "fog": {"enabled": true, "mode": "both"},
			"levels": {"main": {"tokens": [{"id": "pc1", "pos": [7, 7]}], "doors": {"d": 1}},
				str(r[1]): {"tokens": [{"id": "orc1", "pos": [3, 3]}]}},
			"level_env": {"main": {"darkness": 0.2, "ambient": "#ffffff", "global_light": true}, cel: {"darkness": 0.9}}}}
	Play.merge_library_edits(st, old_lib, new_lib, "main")
	var rt: Dictionary = st["map"]
	check(str(rt.get("level", "")) == "main", "(2d) merge: the preferred level is promoted (%s)" % str(rt.get("level")))
	check(str(((rt.get("tokens", []) as Array)[0] as Dictionary).get("id", "")) == "pc1" and (rt["tokens"] as Array).size() == 1, "(2d) merge: its tokens are the top-level tokens")
	check(not (rt["levels"] as Dictionary).has("main") and (rt["levels"] as Dictionary).has(str(r[1])), "(2d) merge: levels hold the other remaining level only")
	check(not (rt["level_env"] as Dictionary).has(cel), "(2d) merge: the deleted level's environment is dropped")
	check(is_equal_approx(Store.f(st["environment"]["darkness"]), 0.2), "(2d) merge: the top-level environment is the promoted level's")
	check(rt.get("fog") is Dictionary, "(2d) merge: shared fog settings stay")

# ================================================================ (3) LOS on every level

func _test_los_all_levels() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("Los", r[0])
	Play.start_scene(sc)
	await frames(2)
	var s_main := int(Play.get_view().find_item("wall", "wall_main").get("sight", -1))
	check(s_main > 0, "(3) the wall blocks sight (%d)" % s_main)
	Play.set_los(false)
	check(int(MapLevels.data_of(Play.active_map(), up)["walls"][0].get("sight", -1)) == 0, "(3) LOS off reaches the other levels' walls too")
	PlayLevels.show(up)
	await frames(1)
	check(PlayLevels.is_peeking(), "(3) peeking")
	check(int(PlayLevels.tv_view().find_item("wall", "wall_main").get("sight", -1)) == 0, "(3) the TV level is see-through while LOS is off")
	check(int(Play.get_view().find_item("wall", "wall_up").get("sight", -1)) == 0, "(3) the GM's peeked level is see-through while LOS is off")
	Play.set_los(true)
	await frames(1)
	check(int(PlayLevels.tv_view().find_item("wall", "wall_main").get("sight", -1)) == s_main, "(3) LOS back on during the peek: the TV's wall blocks again (%s)" % str(PlayLevels.tv_view().find_item("wall", "wall_main").get("sight")))
	check(int(Play.get_view().find_item("wall", "wall_up").get("sight", -1)) == s_main, "(3) and the GM's level too")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	check(not PlayLevels.is_peeking() and int(Play.get_view().find_item("wall", "wall_main").get("sight", -1)) == s_main, "(3) after the peek the wall blocks sight")
	# off → switch level (manual) → on: both levels restored
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	Play.set_los(false)
	PlayLevels.show(up)
	check(int(Play.get_view().find_item("wall", "wall_up").get("sight", -1)) == 0, "(3) a level switched to while LOS is off is see-through")
	Play.set_los(true)
	PlayLevels.show(MapLevels.FIRST_ID)
	check(int(Play.get_view().find_item("wall", "wall_main").get("sight", -1)) == s_main and int(MapLevels.data_of(Play.active_map(), up)["walls"][0].get("sight", -1)) == s_main, "(3) LOS on restores every level")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.stop()
	await frames(2)

# ================================================================ (4) picture maps

func _test_picture_signature() -> void:
	var item := Library.create_item("image", "Cave picture", {})
	item["meta"] = {"w": 2000, "h": 1400, "grid_px": 100.0}
	Library.save_item(item)
	var id := str(item["id"])
	var c := Campaigns.create_campaign("GapFix Pic")
	var s := Campaigns.create_session(str(c["id"]), "S")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Pic")
	sc["map_id"] = id
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	check(Play.map_signature(id, Play.map_doc_for(id)) == Play.map_signature(id, Play.map_doc_for(id)), "(4) the signature of an unchanged picture is stable")
	var n0 := Play.live_reloads
	var it: Dictionary = Library.get_item(id)
	it["tags"] = ["cave", "dark"]
	Library.save_item(it)
	await get_tree().create_timer(1.0).timeout
	check(Play.live_reloads == n0, "(4) tagging the picture reloads nothing (%d)" % (Play.live_reloads - n0))
	it = Library.get_item(id)
	it["name"] = "Cave picture (renamed)"
	Library.save_item(it)
	await get_tree().create_timer(1.0).timeout
	check(Play.live_reloads == n0, "(4) renaming the picture reloads nothing")
	it = Library.get_item(id)
	(it["meta"] as Dictionary)["grid_px"] = 140.0
	Library.save_item(it)
	await get_tree().create_timer(3.0).timeout
	check(Play.live_reloads == n0 + 1, "(4) a new grid size reloads exactly once, the late check adds none (%d)" % (Play.live_reloads - n0))
	check(is_equal_approx(Store.f(Play.active_map()["grid"]["px"]), 140.0), "(4) the new grid is live")
	Play.stop()
	await frames(2)

# ================================================================ (5) heard after a live reload

func _test_heard_after_reload() -> void:
	var was_auto := PlaySky.auto_sounds()
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, true)
	for variant in ["daylight", "outdoor"]:
		var doc := Model.map("Wiese", 1500, 1000)
		doc["tokens"].append(_token("Aria", Vector2(300, 300), "pc", "pc1"))
		doc["environment"]["daylight"] = true
		MapLevels.migrate(doc)
		MapLevels.find(doc, MapLevels.FIRST_ID)["outdoor"] = true
		var sc := _scene("Heard " + variant, doc)
		var snd := Library.create_item("audio", "Rain loop " + variant, {})
		Play.start_scene(sc)
		await frames(2)
		check(Play.sky.heard_now() == 1, "(5 %s) outdoors with time of day: heard" % variant)
		Play.sky.add_sound(str(snd.get("id", "")))
		check(not Play.sky.weather_layers().is_empty(), "(5 %s) a weather layer plays" % variant)
		var lib: Dictionary = Library.load_doc(str(sc["map_id"])).duplicate(true)
		MapLevels.migrate(lib)
		if variant == "daylight":
			lib["environment"]["daylight"] = false
		else:
			MapLevels.find(lib, MapLevels.FIRST_ID)["outdoor"] = false
		Library.save_doc(str(sc["map_id"]), lib)
		check(Play.reload_map_live(), "(5 %s) reload" % variant)
		await frames(2)
		check(Play.sky.heard_now() == 0, "(5 %s) not heard any more (%d)" % [variant, Play.sky.heard_now()])
		check(int(Play.sky.get("_heard_state")) == 0, "(5 %s) PlaySky re-evaluated heard after the reload" % variant)
		check(Play.sky.weather_layers().is_empty(), "(5 %s) the weather sounds stopped (automatic mode)" % variant)
		Play.stop()
		await frames(2)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, was_auto)

# ================================================================ (6) follow GM view during a peek

func _test_follow_hold() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("Follow", r[0])
	Play.start_scene(sc)
	await frames(2)
	var v := Play.get_view()
	# a) "Follow" chosen during the peek: the TV keeps what the players saw
	Play.set_tv_mode("physical")
	var c0 := Play.tv_center()
	var z0 := Play.tv_zoom()
	PlayLevels.show(up)
	check(PlayLevels.is_peeking(), "(6) peeking")
	Play.set_tv_mode("follow")
	v.set_view(Vector2(1500, 900), 1.5)
	check(Play.is_follow_held(), "(6) the follow camera is held during the peek")
	check(Play.tv_center().distance_to(c0) < 0.5 and is_equal_approx(Play.tv_zoom(), z0), "(6) the TV keeps the players' view, not the GM's peek camera (%s vs %s)" % [str(Play.tv_center()), str(c0)])
	var bar := PlayLevels.build_bar()
	add_child(bar)
	var chip: Control = bar.find_child("TvLevel", true, false)
	check(chip != null and chip.tooltip_text.contains(I18n.t("“Follow GM view” holds the players' view until you are back on their level.")), "(6) the TV chip says the follow view is held")
	bar.queue_free()
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	check(not Play.is_follow_held() and Play.tv_center().distance_to(v.get_center()) < 0.5, "(6) after the peek the TV follows the GM again")
	# b) "Follow" before the peek: held at the GM camera of the moment the peek began, also across a live reload
	v.set_view(Vector2(500, 400), 1.0)
	var c1 := Play.tv_center()
	check(c1.distance_to(Vector2(500, 400)) < 0.5, "(6) following the GM view")
	PlayLevels.show(up)
	v.set_view(Vector2(1600, 1000), 2.0)
	check(Play.tv_center().distance_to(c1) < 0.5, "(6) the GM pans on the peeked level: the TV stays (%s)" % str(Play.tv_center()))
	var lib: Dictionary = Library.load_doc(str(sc["map_id"])).duplicate(true)
	lib["name"] = "Turm (edited)"
	Library.save_doc(str(sc["map_id"]), lib)
	check(Play.reload_map_live(), "(6) live reload during the peek")
	check(PlayLevels.is_peeking() and Play.tv_center().distance_to(c1) < 0.5, "(6) still held after the reload (%s)" % str(Play.tv_center()))
	PlayLevels.show(MapLevels.FIRST_ID)
	check(Play.tv_center().distance_to(v.get_center()) < 0.5, "(6) released at the end of the peek")
	Play.set_tv_mode("physical")
	Play.stop()
	await frames(2)

# ================================================================ (7) token deletions / moves map-wide

func _test_token_moves_map_wide() -> void:
	var r := _doc()
	var up: String = r[1]
	var cel: String = r[2]
	var sc := _scene("Tokens", r[0])
	var map_id := str(sc["map_id"])
	Play.start_scene(sc)
	await frames(2)
	var v := Play.get_view()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	# in play: the orc comes down to the ground floor, the goblin goes up and loses HP
	Play.token_add_hp("gob1", -3)
	v.move_token_to_level("gob1", up)
	PlayLevels.show(up)
	v.move_token_to_level("orc1", MapLevels.FIRST_ID)
	PlayLevels.show(MapLevels.FIRST_ID)
	check(_level_of("orc1") == MapLevels.FIRST_ID and _level_of("gob1") == up, "(7) setup: orc on ground, goblin upstairs")
	var lib: Dictionary = Library.load_doc(map_id).duplicate(true)
	MapLevels.migrate(lib)
	# editor: deletes the orc (still upstairs in the library), moves the goblin to the cellar (play moved it already:
	# play wins), moves the rat from the cellar to the ground floor (not moved in play: it follows the editor)
	(MapLevels.data_of(lib, up)["tokens"] as Array).clear()
	MapLevels.move_token(lib, "gob1", cel)
	MapLevels.move_token(lib, "rat1", MapLevels.FIRST_ID, Vector2(1200, 300))
	Library.save_doc(map_id, lib)
	check(Play.reload_map_live(), "(7) reload")
	check(Play.find_token_any("orc1").is_empty(), "(7) the orc deleted in the editor is gone although it took the stairs in play (on %s)" % _level_of("orc1"))
	check(_level_of("gob1") == up and _count("gob1") == 1 and Store.i(Play.find_token_any("gob1").get("hp", -1)) == 4, "(7) the goblin play moved stays where play put it, once, with its HP (%s ×%d)" % [_level_of("gob1"), _count("gob1")])
	check(_level_of("rat1") == MapLevels.FIRST_ID and _count("rat1") == 1, "(7) the rat the editor moved follows to the ground floor, once (%s ×%d)" % [_level_of("rat1"), _count("rat1")])
	check(Store.v2(Play.find_token_any("rat1").get("pos")).distance_to(Vector2(1200, 300)) < 0.5, "(7) at the editor's position")
	check(_count("pc1") == 1, "(7) the PC is untouched")
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.stop()
	await frames(2)

# ================================================================ i18n

func _test_i18n() -> void:
	var de: Dictionary = (load("res://play/i18n_de.gd") as GDScript).get_script_constant_map().get("DATA", {})
	var key := "“Follow GM view” holds the players' view until you are back on their level."
	check(de.has(key) and str(de[key]) != key, "(i18n) German for the held follow view")
