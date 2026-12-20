extends Node
## Wave 7 play integration (KEY playint): dice, session log, generators, calendar (time of day, weather on
## the TV, weather sounds), levels + map sounds end-to-end, play view wiring.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/playint_test.gd

var failures := 0
var checks := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	App.set_setting(PlaySky.SET_WEATHER_TV, true)
	_test_initiative_dice()
	_test_window_layers()
	await _test_session_log()
	await _test_daylight()
	await _test_weather()
	await _test_levels_map_sounds()
	await _test_view()
	await _test_stair_menu()
	Play.stop()
	await frames(2)
	print("playint_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- fixtures

func _map_doc() -> Dictionary:
	var doc := Model.map("PI map", 1600, 1000)
	var door := Model.wall("door")
	door["points"] = [[800, 450], [800, 550]]
	door["door"] = Model.DOOR_DOOR
	door["id"] = "door1"
	doc["walls"].append(door)
	var mon := Model.token("Ogre")
	mon["id"] = "mon1"
	mon["kind"] = "monster"
	mon["hp"] = 20
	mon["hp_max"] = 20
	mon["pos"] = [1250, 450]
	doc["tokens"].append(mon)
	var m := Model.token("Party")
	m["id"] = "marker1"
	m["kind"] = "marker"
	m["pos"] = [350, 450]
	doc["tokens"].append(m)
	return doc


func _setup(doc: Dictionary, running := true) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("PI campaign %d" % _n)
	var ch := Model.character("Ada")
	ch["hp"] = 10
	ch["hp_max"] = 10
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "S%d" % _n)
	if running:
		s["status"] = "running"
		Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "PI map %d" % _n, {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Gate %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"campaign": c, "cid": str(c["id"]), "session": s, "sid": str(s["id"]), "scene": sc, "map_id": str(item["id"])}


func _entries(a: Dictionary) -> Array:
	return SessionLog.entries(a["cid"], a["sid"])


func _find(a: Dictionary, kind: String, contains: String = "") -> Dictionary:
	for e in _entries(a):
		if str(e["kind"]) == kind and (contains.is_empty() or str(e["text"]).contains(contains)):
			return e
	return {}


func _count(a: Dictionary, kind: String) -> int:
	var n := 0
	for e in _entries(a):
		if str(e["kind"]) == kind:
			n += 1
	return n

# ---------------------------------------------------------------- dice

func _test_initiative_dice() -> void:
	var a := PlayInitiative.new()
	var b := PlayInitiative.new()
	a.rng.seed = 42
	b.rng.seed = 42
	var ra := a.roll_d20(3)
	var rb := b.roll_d20(3)
	check(int(ra["total"]) == int(rb["total"]) and int(ra["total"]) >= 4 and int(ra["total"]) <= 23, "initiative d20+3 via DiceEngine, seeded (%s)" % str(ra))
	check(str(ra["text"]).contains("1d20") and str(ra["text"]).contains("= %d" % int(ra["total"])), "roll text shows the dice: %s" % ra["text"])
	check(int(ra["natural"]) == int(ra["total"]) - 3, "natural d20 value")
	var entry := Model.encounter_entry()
	entry["name"] = "Goblin"
	entry["count"] = 3
	entry["init_bonus"] = 2
	var cs := a.add_encounter_entry(entry, true, false)
	check(cs.size() == 3, "encounter entry → 3 combatants")
	for c in cs:
		check(bool(c["rolled"]) and not str(c.get("init_roll", "")).is_empty() and Store.f(c["init"]) >= 3.0 and Store.f(c["init"]) <= 22.0, "combatant rolled with DiceEngine: %s" % str(c.get("init_roll", "")))
	var g := a.add_encounter_entry(entry, true, true)
	check(Store.f(g[0]["init"]) == Store.f(g[1]["init"]) and Store.f(g[1]["init"]) == Store.f(g[2]["init"]), "group roll shared")
	a.set_init(str(cs[0]["id"]), 7.0)
	check(not cs[0].has("init_roll"), "manual initiative drops the roll text")
	a.roll_all()
	for c in a.combatants:
		check(not str(c.get("init_roll", "")).is_empty(), "roll_all rolls through DiceEngine")
	var d := a.to_dict()
	var back := PlayInitiative.new()
	back.from_dict(JSON.parse_string(JSON.stringify(d)))
	check(str(back.combatants[0].get("init_roll", "")) == str(a.combatants[0].get("init_roll", "")), "roll text persisted")


func _test_window_layers() -> void:
	var w := PlayWindow.new()
	check(w.dice is DiceTvOverlay and w.weather is WeatherFx, "player window hosts the dice overlay + weather fx")
	check(DiceTvOverlay.host_in(w) == w.dice, "DiceTvOverlay.host_in reuses the window's own overlay (no duplicate)")
	check(w.dice.get_parent() == w.fx.get_parent() and w.dice.get_index() > w.fx.get_index(), "dice above the map / fx on the rotating stage")
	check(not w.weather.visible, "no weather by default")
	w.set_weather("")
	check(not w.weather.visible and w.weather_campaign() == "", "weather off")
	w.free()

# ---------------------------------------------------------------- session log

func _test_session_log() -> void:
	var a := _setup(_map_doc())
	Play.start_scene(a["scene"])
	await frames(2)
	check(SessionLog.is_live() and str(SessionLog.live().get("session_id", "")) == a["sid"], "scene start → session log live")
	var es := _entries(a)
	check(es.size() >= 2 and str(es[0]["kind"]) == "session_start", "session start entry first")
	check(not _find(a, "scene", "Gate").is_empty(), "scene entry")
	check(not _find(a, "map", "PI map").is_empty(), "map entry")
	# doors
	Play.toggle_door("door1")
	check(not _find(a, "door", JournalKinds.text_for("door")).is_empty(), "door opened logged")
	Play.toggle_door("door1")
	check(not _find(a, "door", I18n.t("Door closed")).is_empty(), "door closed logged")
	Play.toggle_door("door1", true)
	check(not _find(a, "door", I18n.t("Door locked")).is_empty(), "door locked logged")
	# combat
	var ini: PlayInitiative = Play.initiative
	var c := PlayInitiative.combatant("Ogre", "monster")
	c["hp"] = 20
	c["hp_max"] = 20
	c["token_id"] = "mon1"
	c["init"] = 10.0
	ini.add(c)
	ini.next_turn()
	check(not _find(a, "combat_start", "Ogre").is_empty(), "combat start logged with the enemies")
	var hurt := PlayInitiative.combatant("Wounded scout", "npc")
	hurt["hp"] = 2
	hurt["hp_max"] = 10
	ini.add(hurt)
	check(_find(a, "hp", "Wounded scout").is_empty(), "a combatant added already hurt is not 'bloodied' news")
	ini.damage(str(c["id"]), 12)
	var bl := _find(a, "hp", "Ogre")
	check(not bl.is_empty() and bool(bl["gm_only"]), "bloodied (GM only for enemies)")
	ini.damage(str(c["id"]), 30)
	var def := _find(a, "enemy_defeated", "Ogre")
	check(not def.is_empty() and str((def["refs"] as Dictionary).get("token", "")) == "mon1", "enemy defeated logged with token ref")
	ini.damage(str(c["id"]), 5)
	check(_count(a, "enemy_defeated") == 1, "defeated only once")
	var round_no := ini.round_no
	ini.stop()
	check(not _find(a, "combat_end", str(round_no)).is_empty(), "combat end logged")
	# a defeated enemy removed from the map: no extra entry; another token: GM-only entry
	Play.remove_token("mon1")
	check(_find(a, "token_removed").is_empty(), "removing a defeated enemy is not logged twice")
	var t := Model.token("Crate")
	t["kind"] = "npc"
	t["pos"] = [200, 200]
	Play.add_token(t)
	Play.remove_token(str(t["id"]))
	var rm := _find(a, "token_removed", "Crate")
	check(not rm.is_empty() and bool(rm["gm_only"]), "token removed → GM-only entry")
	# token without initiative dropping to 0
	var g := Model.token("Goblin")
	g["kind"] = "monster"
	g["hp"] = 5
	g["hp_max"] = 5
	g["pos"] = [1200, 800]
	Play.add_token(g)
	Play.token_add_hp(str(g["id"]), -9)
	check(not _find(a, "enemy_defeated", "Goblin").is_empty(), "token at 0 HP → defeated")
	# handout
	Play.show_handout({"id": "h1", "title": "Old map", "text": "X marks the spot"})
	check(not _find(a, "handout", "Old map").is_empty(), "handout shown logged")
	Play.clear_all_handouts()
	# encounter
	var e := Model.encounter_entry()
	e["name"] = "Wolf"
	e["count"] = 2
	Play.spawn_encounter([e])
	check(not _find(a, "encounter", "Wolf").is_empty(), "random encounter logged")
	# dice (wired by the journal itself through DiceHub): public + GM only
	var pub := DiceTray.roll("1d20+2", {"visibility": "public", "open": false, "label": "Perception"})
	var hid := DiceTray.roll("2d6", {"visibility": "gm", "open": false})
	var dpub := {}
	var dhid := {}
	for en in _entries(a):
		if str(en["kind"]) == "dice" and str((en["refs"] as Dictionary).get("roll", "")) == str(pub.get("id", "")):
			dpub = en
		if str(en["kind"]) == "dice" and str((en["refs"] as Dictionary).get("roll", "")) == str(hid.get("id", "")):
			dhid = en
	check(not dpub.is_empty() and not bool(dpub["gm_only"]), "public roll logged")
	check(not dhid.is_empty() and bool(dhid["gm_only"]), "hidden roll logged as GM only")
	check(_count(a, "dice") == 2, "each roll logged once (got %d)" % _count(a, "dice"))
	# restoring a saved state is not an event
	Play.save_now()
	var before := _entries(a).size()
	Play.stop()
	await frames(2)
	check(not SessionLog.is_live(), "Play stop → the live run ends")
	# journalgap (wave 8): leaving Play is a soft pause — no "Session ended" (was the wave-7 gap)
	check(_find(a, "session_end").is_empty() and SessionLog.pause_reason(str(a["sid"])) == "play", "Play stop = pause, no session end entry")
	Play.start_scene(Campaigns.find_scene(str(a["scene"]["id"])))
	await frames(2)
	check(SessionLog.is_live(), "scene restart → live again")
	var after := _entries(a)
	check(_find(a, "session_resume").is_empty(), "same game night: no Session resumed noise (journalgap)")
	var restored_noise := 0
	for i in range(before, after.size()):
		if str(after[i]["kind"]) in ["door", "enemy_defeated", "combat_start", "combat_end", "level"]:
			restored_noise += 1
	check(restored_noise == 0, "restoring the scene logs no doors / defeats / combat (%d)" % restored_noise)
	Play.stop()
	await frames(2)
	# a finished session's scene does not log
	var b := _setup(_map_doc(), false)
	var s: Dictionary = b["session"]
	s["status"] = "done"
	Campaigns.save_session(s)
	Play.start_scene(b["scene"])
	await frames(2)
	# Play marks the session running when a scene starts → it is live (a scene start = playing)
	check(SessionLog.is_live(), "starting a scene of a done session sets it running and logs it")
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- calendar: time of day

func _at(cid: String, hour: int) -> void:
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + hour * 60)


func _test_daylight() -> void:
	var doc := _map_doc()
	doc["environment"]["daylight"] = true
	doc["environment"]["darkness"] = 0.1
	var a := _setup(doc)
	var cid: String = a["cid"]
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	_at(cid, 12)
	Play.start_scene(a["scene"])
	await frames(2)
	var sky: PlaySky = Play.sky
	check(sky.campaign_id == cid and sky.follows_daylight(), "flagged map follows the time of day")
	var noon := Play.darkness()
	_at(cid, 0)
	await frames(1)
	var night := Play.darkness()
	check(night > noon + 0.3, "night darker than noon (%.2f vs %.2f)" % [night, noon])
	check(is_equal_approx(sky.base_darkness(), 0.1), "GM's own darkness kept as the minimum")
	check(noon >= 0.1 - 0.001, "minimum darkness respected at noon")
	# saved at night, loaded at noon: no ratchet
	Play.save_now()
	Play.stop()
	await frames(1)
	_at(cid, 12)
	Play.start_scene(Campaigns.find_scene(str(a["scene"]["id"])))
	await frames(2)
	check(absf(Play.darkness() - noon) < 0.02, "reloaded at noon: noon light (%.2f, expected %.2f)" % [Play.darkness(), noon])
	# slider while following = minimum
	Play.set_darkness(0.6)
	check(is_equal_approx(sky.base_darkness(), 0.6) and Play.darkness() >= 0.6, "darkness slider sets the minimum")
	Play.set_darkness(0.1)
	# switching off restores the GM's own values
	sky.set_daylight(false)
	check(not sky.daylight_on() and is_equal_approx(Play.darkness(), 0.1) and not (Play.active_map()["environment"] as Dictionary).has("base_darkness"), "time of day off → own darkness back")
	_at(cid, 0)
	check(is_equal_approx(Play.darkness(), 0.1), "not following: the calendar does not change the light")
	sky.set_daylight(true)
	check(Play.darkness() > 0.4, "switched on again at night → dark")
	# a light preset replaces the time of day
	Play.apply_env_preset("day")
	check(not sky.daylight_on() and is_equal_approx(Play.darkness(), 0.0), "preset replaces the time of day")
	Play.save_now()
	var st: Variant = Store.read_json(Play.state_path(), {})
	check(st is Dictionary and not bool((st["environment"] as Dictionary).get("daylight", true)), "state.json keeps the switch")
	Play.stop()
	await frames(1)
	# an indoor level never follows
	var doc2 := _map_doc()
	doc2["environment"]["daylight"] = true
	MapLevels.migrate(doc2)
	(doc2["levels"] as Array)[0]["outdoor"] = false
	var b := _setup(doc2)
	_at(b["cid"], 0)
	Play.start_scene(b["scene"])
	await frames(2)
	check(not sky.level_outdoor() and not sky.follows_daylight() and is_equal_approx(Play.darkness(), 0.0), "indoor level: no time of day")
	check(not sky.weather_on_tv(), "indoor level: no weather on the TV")
	Play.stop()
	await frames(1)

# ---------------------------------------------------------------- calendar: weather

func _test_weather() -> void:
	var rain := Library.create_item("sound", "Rain loop", {"category": "ambience", "tags": ["rain"]})
	var wind := Library.create_item("sound", "Howling wind", {"category": "ambience", "tags": ["wind"]})
	var doc := _map_doc()
	doc["environment"]["daylight"] = true
	var a := _setup(doc)
	var cid: String = a["cid"]
	_at(cid, 12)
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	Play.start_scene(a["scene"])
	await frames(2)
	var sky: PlaySky = Play.sky
	check(sky.weather_on_tv(), "outdoor + time of day → weather on the TV")
	App.set_setting(PlaySky.SET_WEATHER_TV, false)
	check(not sky.weather_on_tv(), "setting off → no weather on the TV")
	App.set_setting(PlaySky.SET_WEATHER_TV, true)
	var offers: Array = []
	sky.offer.connect(func(o: Dictionary) -> void: offers.append(o))
	CampaignCalendar.set_weather(cid, "rain", 0.8)
	await frames(1)
	check(not _find(a, "weather", CalendarWeather.label("rain")).is_empty(), "weather change logged")
	check(offers.size() == 1, "weather change → offer (not automatic)")
	var ids: Array = []
	for it in sky.current_offer.get("items", []):
		ids.append(str(it["id"]))
	check(ids.has(str(rain["id"])), "rain sound offered (%s)" % str(ids))
	check(Play.audio.find_layer(str(rain["id"])) < 0, "nothing added without consent")
	sky.add_sound(str(rain["id"]))
	var li := Play.audio.find_layer(str(rain["id"]))
	check(li >= 0 and bool(Play.audio.layer(li).doc.get("weather", false)), "one click adds it as a weather layer")
	# weather turns: the old weather layer is offered for removal
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	await frames(1)
	check((sky.current_offer.get("stale", []) as Array).has(str(rain["id"])), "clear weather → old rain layer offered for removal")
	sky.accept_offer()
	check(Play.audio.find_layer(str(rain["id"])) < 0, "apply removes the old weather layer")
	# automatic mode
	sky.set_auto_sounds(true)
	CampaignCalendar.set_weather(cid, "rain", 0.8)
	await frames(1)
	check(Play.audio.find_layer(str(rain["id"])) >= 0 and sky.current_offer.is_empty(), "automatic weather sounds: added by themselves")
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	await frames(1)
	check(Play.audio.find_layer(str(rain["id"])) < 0, "automatic: faded out when the weather clears")
	sky.set_auto_sounds(false)
	check(wind.has("id"), "wind item")
	# the TV panel shows the status
	var tvp := PlayTvPanel.new()
	add_child(tvp)
	await frames(3)
	tvp.rebuild()
	var status: Label = tvp.get("_sky_status")
	check(status != null and status.text.contains(CalendarWeather.label("clear")), "TV tab shows the calendar weather: %s" % (status.text if status != null else "?"))
	tvp.queue_free()
	Play.stop()
	await frames(1)
	check(sky.campaign_id == "", "stop → sky unbound")

# ---------------------------------------------------------------- levels + map sounds end-to-end

func _test_levels_map_sounds() -> void:
	var snd_a := Library.create_item("sound", "Cellar drips", {"category": "ambience"})
	var snd_b := Library.create_item("sound", "Tower wind", {"category": "ambience"})
	var doc := Model.map("Keep", 1600, 1000)
	var pc := Model.token("Ada")
	pc["kind"] = "marker"
	pc["pos"] = [300, 300]
	doc["tokens"].append(pc)
	var ea := Model.map_sound_entry(str(snd_a["id"]))
	doc["map_sounds"] = [ea]
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Tower")
	var upid := str(up["id"])
	var eb := Model.map_sound_entry(str(snd_b["id"]))
	MapLevels.data_of(doc, upid)["map_sounds"] = [eb]
	var a := _setup(doc)
	var follow_was := PlayLevels.follow()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)   # manual levels: the GM's level is restored as saved
	Play.start_scene(a["scene"])
	await frames(2)
	var au: PlayAudio = Play.audio
	check(au.map_sound_count() == 1 and au.map_sound(0).asset_id() == str(snd_a["id"]), "ground level: its map sound plays")
	check(PlayLevels.show(upid, false), "switch to the tower")
	await frames(1)
	check(au.map_sound_count() == 1 and au.map_sound(0).asset_id() == str(snd_b["id"]), "tower: its own map sound (got %s)" % (au.map_sound(0).asset_id() if au.map_sound_count() > 0 else "none"))
	check(not _find(a, "level", "Tower").is_empty(), "level switch logged")
	au.set_map_sound_on(0, false)
	Play.save_now()
	Play.stop()
	await frames(2)
	check(au.map_sound_count() == 0, "stop unloads map sounds")
	Play.start_scene(Campaigns.find_scene(str(a["scene"]["id"])))
	await frames(2)
	check(Play.get_view().get_level() == upid, "restart on the tower")
	check(au.map_sound_count() == 1 and au.map_sound(0).asset_id() == str(snd_b["id"]) and not au.map_sound(0).is_active(), "tower map sound restored, still switched off")
	check(_count(a, "level") == 1, "restoring the level is not logged again")
	PlayLevels.show(MapLevels.FIRST_ID, false)
	await frames(1)
	check(au.map_sound_count() == 1 and au.map_sound(0).asset_id() == str(snd_a["id"]) and au.map_sound(0).is_active(), "back down: cellar sound plays again")
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- play view

func _find_class(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find_class(c, cls)
		if r != null:
			return r
	return null


func _test_view() -> void:
	var a := _setup(_map_doc())
	Play.start_scene(a["scene"])
	var host := Control.new()
	host.size = Vector2(1470, 891)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(8)
	var dock: AppTabPages = pv.get("_dock")
	var names: Array = Array(dock.keys())
	check(names.has("log") and names.has("gen"), "dock has Session log + Generators tabs: %s" % str(names))
	check(_find_class(pv, "SessionLogPanel") != null, "SessionLogPanel in the play view")
	check(_find_class(pv, "GenQuickPopup") != null, "GenQuickPopup in the play view")
	var cal: CalendarWidget = pv.get("_calendar")
	check(cal != null and cal.campaign_id == a["cid"], "calendar widget follows the scene's campaign")
	check(pv.get("_dice_btn") != null, "dice button in the top bar")
	var gen := _find_class(pv, "PlayGenPanel")
	check(gen != null and str((gen.get("quick") as GenQuickPopup).opts.get("campaign_id", "")) == a["cid"], "generators save to the running campaign")
	# minimum window: the top bar never overflows (everything fits or moves into the ⋮ menu)
	host.size = Vector2(1100, 680)
	await frames(8)
	var row: Control = pv.get("_top_row")
	check(row.get_combined_minimum_size().x <= pv.size.x, "top bar fits at 1100 px (%d > %d)" % [int(row.get_combined_minimum_size().x), int(pv.size.x)])
	var runs: int = pv.get("compact_runs")
	await frames(20)
	check(int(pv.get("compact_runs")) == runs, "top bar compaction settles")
	check(pv.get("_tv_open") != null, "everything about the player display sits behind its own menu")
	# weather offer bar
	Play.sky.current_offer = {"label": "Rain", "items": [{"id": "x", "name": "Rain loop"}], "stale": []}
	Play.sky.offer.emit(Play.sky.current_offer)
	await frames(2)
	var offer_box: Control = (pv.get("_dock") as AppTabPages).page("sound").find_children("*", "PlayWeatherOffer", true, false)[0]
	check(offer_box.visible and str((pv.get("_dock") as AppTabPages).tabs.badge("sound").get("kind")) == "dot", "weather offer waits in the Sound tab (dot at the tab)")
	Play.sky.dismiss_offer()
	await frames(2)
	check(not offer_box.visible, "dismissed")
	var dlg: Variant = pv.call("open_calendar", a["cid"])
	check(dlg is AcceptDialog, "calendar opens as a dialog inside Play")
	if dlg is AcceptDialog:
		(dlg as AcceptDialog).queue_free()
	host.queue_free()
	await frames(2)
	Play.stop()
	await frames(2)


# ---------------------------------------------------------------- stair click menu (run 2)

func _test_stair_menu() -> void:
	var doc := _map_doc()
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Attic")
	var upid := str(up["id"])
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	var pair := MapLevels.add_stair_pair(doc, MapLevels.FIRST_ID, Vector2(600, 200), upid, Vector2(600, 200))
	var lone := Model.stair("ladder")
	lone["pos"] = [1000, 800]
	(doc["stairs"] as Array).append(lone)   # leads nowhere -> no menu
	var a := _setup(doc)
	var follow_was := PlayLevels.follow()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	Play.start_scene(a["scene"])
	var host := Control.new()
	host.size = Vector2(1470, 891)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(6)
	var tl: PlayTools = pv.get("tools")
	var sid := str(pair[0]["id"])
	var hit: Dictionary = tl.menu_item_at(Vector2(600, 200))
	check(str(hit.get("kind", "")) == "stair" and str(hit.get("id", "")) == sid, "click on a stair offers its menu (got %s)" % str(hit))
	check(tl.menu_item_at(Vector2(1000, 800)).is_empty(), "a stair that leads nowhere has no menu")
	var acts := Play.get_view().get_actions("stair", sid)
	check(acts.size() == 1 and str(acts[0]["id"]) == "show_level", "stair action: show the level it leads to")
	pv.call("_on_ui_action", "stair", sid, "show_level")
	await frames(2)
	check(Play.get_view().get_level() == upid, "stair menu shows the attic")
	host.queue_free()
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)
	Play.stop()
	await frames(2)
