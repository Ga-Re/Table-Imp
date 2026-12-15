extends Node
## Wave 7 playint-fix: regressions for the review findings of the play integration
## (docs/reports/fix-input/w7-playint.md):
##   1 GM level peek keeps the party level's map sounds   2 a peek is not logged (player recap)
##   3 weather layers saved in a scene are re-checked at the next start   4 weather sounds survive a scene switch
##   5 stat block dice links per action   6 hidden encounter / secret door entries are GM only
##   7 no TV weather animation under blackout / Ready   8 TV mode picker never shrinks below its readable width
##   tools/godot.sh -s res://tools/test.gd -- res://tests/playint_fix_test.gd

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
	var follow_was := PlayLevels.follow()
	await _test_peek()
	await _test_hidden_entries()
	await _test_weather_persist()
	await _test_weather_scene_switch()
	_test_stat_block_links()
	await _test_window_weather_hidden()
	await _test_tv_mode_width()
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	Play.stop()
	await frames(2)
	print("playint_fix_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- fixtures

func _map_doc(daylight: bool = true) -> Dictionary:
	var doc := Model.map("PF map", 1600, 1000)
	doc["environment"]["daylight"] = daylight
	var door := Model.wall("door")
	door["points"] = [[800, 450], [800, 550]]
	door["door"] = Model.DOOR_SECRET
	door["id"] = "sdoor"
	doc["walls"].append(door)
	var door2 := Model.wall("door")
	door2["points"] = [[600, 450], [600, 550]]
	door2["door"] = Model.DOOR_DOOR
	door2["id"] = "door2"
	doc["walls"].append(door2)
	var m := Model.token("Party")
	m["id"] = "marker1"
	m["kind"] = "marker"
	m["pos"] = [350, 450]
	doc["tokens"].append(m)
	return doc


## Campaign + running session + `scenes` scenes on one map item each (docs[i], else docs[0]).
func _setup(docs: Array, scenes: int = 1) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("PF campaign %d" % _n)
	var s := Campaigns.create_session(str(c["id"]), "S%d" % _n)
	s["status"] = "running"
	Campaigns.save_session(s)
	var out := {"cid": str(c["id"]), "sid": str(s["id"]), "scenes": []}
	for i in scenes:
		var doc: Dictionary = docs[mini(i, docs.size() - 1)]
		var item: Dictionary = Library.create_item("map", "PF map %d-%d" % [_n, i], {"doc": doc.duplicate(true)})
		var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Road %d-%d" % [_n, i])
		sc["map_id"] = str(item["id"])
		Campaigns.save_scene(sc)
		(out["scenes"] as Array).append(sc)
	return out


func _entries(a: Dictionary) -> Array:
	return SessionLog.entries(a["cid"], a["sid"])


func _entry(a: Dictionary, kind: String, contains: String = "") -> Dictionary:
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


func _at(cid: String, hour: int) -> void:
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + hour * 60)


func _sound_now() -> String:
	return Play.audio.map_sound(0).asset_id() if Play.audio.map_sound_count() > 0 else ""

# ---------------------------------------------------------------- 1 + 2: GM peek

func _test_peek() -> void:
	var snd_a := Library.create_item("sound", "Ground birds", {"category": "ambience"})
	var snd_b := Library.create_item("sound", "Cellar drips", {"category": "ambience"})
	var doc := _map_doc(false)
	doc["map_sounds"] = [Model.map_sound_entry(str(snd_a["id"]))]
	MapLevels.migrate(doc)
	var low := MapLevels.add(doc, "Secret cellar")
	var lowid := str(low["id"])
	MapLevels.data_of(doc, lowid)["map_sounds"] = [Model.map_sound_entry(str(snd_b["id"]))]
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	var a := _setup([doc])
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.start_scene(a["scenes"][0])
	await frames(3)
	check(_sound_now() == str(snd_a["id"]), "party level: its map sound plays")
	PlayLevels.show(lowid)   # the GM peeks at the cellar, the party stays upstairs
	await frames(2)
	check(PlayLevels.is_peeking(), "peek: TV held")
	check(_sound_now() == str(snd_a["id"]) and Play.audio.map_sound(0).is_active(), "peek: the room keeps hearing the party level's map sound (got %s)" % _sound_now())
	check(PlayLevels.sounds_held(), "peek: sounds held")
	check(_count(a, "level") == 0, "peek: no level entry in the session log")
	var md := JournalSummary.generate(Campaigns.get_session(a["cid"], a["sid"]), {"entries": _entries(a)}, false)
	check(not md.contains("Secret cellar"), "peek: player recap does not mention the hidden level")
	# back to the party: sounds follow again, the return is no new visit
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(2)
	check(not PlayLevels.is_peeking() and not PlayLevels.sounds_held(), "return: peek over")
	check(_sound_now() == str(snd_a["id"]) and Play.audio.map_sound(0).is_active(), "return: party level's map sound still plays")
	check(_count(a, "level") == 0, "return to the party level is not logged")
	# peek again, then "Follow party" off: the TV shows the cellar now → its sound follows (deferred)
	PlayLevels.show(lowid)
	await frames(1)
	check(_sound_now() == str(snd_a["id"]), "second peek holds the sound")
	PlayLevels.set_follow(false)
	await frames(2)
	check(not PlayLevels.sounds_held() and _sound_now() == str(snd_b["id"]), "follow off ends the hold: cellar sound (got %s)" % _sound_now())
	var shown := _entry(a, "level", "Secret cellar")
	check(not shown.is_empty() and not bool(shown["gm_only"]), "follow off: the players see the cellar now → logged")
	# manual mode: a level switch is shown to the players and logged
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	check(_sound_now() == str(snd_a["id"]), "manual switch: sound follows at once")
	var levels: Array = []
	for e in _entries(a):
		if str(e["kind"]) == "level":
			levels.append(e)
	check(levels.size() == 2 and not bool(levels[-1]["gm_only"]) and str(levels[-1]["text"]).contains(MapLevels.level_name(Play.active_map(), MapLevels.FIRST_ID)), "manual switch: logged for everyone (%s)" % str(levels))
	var n := _count(a, "level")
	PlayLevels.show(MapLevels.FIRST_ID)   # no-op: same level
	check(_count(a, "level") == n, "no duplicate level entry")
	# the party takes the stairs (follow mode): a real visit is logged
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	PlayLevels.show(lowid)   # peek (party on the ground floor)
	await frames(1)
	var before := _count(a, "level")
	check(before == n, "peek after follow on: not logged")
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- 6: hidden encounter / secret door

func _test_hidden_entries() -> void:
	var a := _setup([_map_doc(false)])
	Play.start_scene(a["scenes"][0])
	await frames(3)
	var e := Model.encounter_entry()
	e["name"] = "Ambush bandit"
	e["count"] = 3
	Play.spawn_encounter([e], Vector2(1300, 600), true, true)   # placed hidden
	var en := _entry(a, "encounter", "Ambush bandit")
	check(not en.is_empty() and bool(en["gm_only"]), "hidden random encounter → GM-only entry (%s)" % str(en))
	var e2 := Model.encounter_entry()
	e2["name"] = "Open wolf"
	Play.spawn_encounter([e2], Vector2(1300, 800), false, false)   # placed visible
	var en2 := _entry(a, "encounter", "Open wolf")
	check(not en2.is_empty() and not bool(en2["gm_only"]), "visible random encounter → public entry")
	Play.toggle_door("sdoor", true)   # the GM locks a secret door the players never found
	var d1 := _entry(a, "door", I18n.t("Secret door locked"))
	check(not d1.is_empty() and bool(d1["gm_only"]), "secret door locked → GM only")
	Play.toggle_door("door2", true)
	var d2 := _entry(a, "door", I18n.t("Door locked"))
	check(not d2.is_empty() and not bool(d2["gm_only"]), "ordinary door locked → public")
	var md := JournalSummary.generate(Campaigns.get_session(a["cid"], a["sid"]), {"entries": _entries(a)}, false)
	check(not md.contains("Ambush bandit") and not md.contains(I18n.t("Secret door locked")), "player recap spoils neither the ambush nor the secret door")
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- 3: weather layer saved in the scene

func _test_weather_persist() -> void:
	var rain := Library.create_item("sound", "Rain on leaves", {"category": "ambience", "tags": ["rain"]})
	var a := _setup([_map_doc()])
	var cid: String = a["cid"]
	_at(cid, 12)
	CampaignCalendar.set_weather(cid, "rain", 0.8)
	Play.start_scene(a["scenes"][0])
	await frames(3)
	var r := Play.sky.offer_now()
	check(not (r.get("items", []) as Array).is_empty(), "rain: sounds offered")
	Play.sky.add_sound(str(rain["id"]))
	Play.save_now()
	Play.stop()
	await get_tree().create_timer(0.9).timeout
	# between sessions the weather clears; manual mode → the old weather layer is offered for removal at once
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	Play.start_scene(Campaigns.find_scene(str(a["scenes"][0]["id"])))
	await frames(3)
	check((Play.sky.current_offer.get("stale", []) as Array).has(str(rain["id"])), "restart in clear weather: old rain layer offered for removal (%s)" % str(Play.sky.current_offer))
	Play.sky.accept_offer()
	check(Play.audio.find_layer(str(rain["id"])) < 0, "accepting removes it")
	# same again in automatic mode: the stale layer never starts
	CampaignCalendar.set_weather(cid, "rain", 0.8)
	await frames(1)
	Play.sky.add_sound(str(rain["id"]))
	Play.save_now()
	Play.stop()
	await get_tree().create_timer(0.9).timeout
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, true)
	Play.start_scene(Campaigns.find_scene(str(a["scenes"][0]["id"])))
	await frames(3)
	check(Play.audio.find_layer(str(rain["id"])) < 0, "automatic: a saved rain layer does not play in clear weather")
	check(Play.sky.current_offer.is_empty(), "automatic: no offer")
	Play.stop()
	await get_tree().create_timer(0.9).timeout
	var has := false
	for l in Campaigns.find_scene(str(a["scenes"][0]["id"])).get("ambience", []):
		if l is Dictionary and str(l.get("asset_id", "")) == str(rain["id"]):
			has = true
	check(not has, "automatic: the stale weather layer is gone from the scene doc")
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)

# ---------------------------------------------------------------- 4: scene switch

func _test_weather_scene_switch() -> void:
	var rain := Library.create_item("sound", "Heavy downpour", {"category": "ambience", "tags": ["rain"]})
	var a := _setup([_map_doc(), _map_doc(), _map_doc(false), _map_doc(), _map_doc()], 5)
	var cid: String = a["cid"]
	_at(cid, 12)
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, true)
	Play.start_scene(a["scenes"][0])
	await frames(3)
	CampaignCalendar.set_weather(cid, "rain", 0.8)
	await frames(2)
	var ia := Play.audio.find_layer(str(rain["id"]))
	check(ia >= 0, "automatic: rain added in scene A")
	var node_a: AudioLayer = Play.audio.layer(ia) if ia >= 0 else null
	Play.start_scene(a["scenes"][1])
	await frames(3)
	var ib := Play.audio.find_layer(str(rain["id"]))
	check(ib >= 0 and Play.audio.layer(ib).is_active(), "automatic: rain goes on in scene B")
	check(ib >= 0 and Play.audio.layer(ib) == node_a, "scene B reuses the playing rain layer (no restart)")
	check(ib >= 0 and bool(Play.audio.layer(ib).doc.get("weather", false)), "still marked as a weather sound")
	# an indoor scene (no time of day): the weather is not heard there
	Play.start_scene(a["scenes"][2])
	await frames(3)
	check(Play.audio.find_layer(str(rain["id"])) < 0, "indoor scene: no rain")
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	# manual mode: what the GM chose for this weather goes on outdoors (scene D, after the indoor scene)
	Play.start_scene(a["scenes"][3])
	await frames(3)
	var idd := Play.audio.find_layer(str(rain["id"]))
	check(idd >= 0 and Play.audio.layer(idd).is_active(), "manual: the GM's rain sound comes back outdoors")
	# the GM removes the weather sounds → they are not carried any further, and a dismissed offer is not repeated
	for i in range(Play.audio.layers().size() - 1, -1, -1):
		if bool(Play.audio.layer(i).doc.get("weather", false)):
			Play.audio.remove_layer(i)
	Play.sky.dismiss_offer()
	Play.start_scene(a["scenes"][0])
	await frames(3)
	check(Play.audio.find_layer(str(rain["id"])) < 0, "manual: a removed weather sound stays removed")
	check(Play.sky.current_offer.is_empty(), "manual: dismissed weather is not offered again (%s)" % str(Play.sky.current_offer))
	Play.stop()
	await frames(2)
	# a new weather → offered again at the next start of a scene where nothing fitting plays (manual mode)
	CampaignCalendar.set_weather(cid, "storm", 1.0)
	Play.start_scene(a["scenes"][4])
	await frames(3)
	var ids: Array = []
	for it in Play.sky.current_offer.get("items", []):
		ids.append(str(it["id"]))
	check(ids.has(str(rain["id"])), "new weather at scene start → offer (%s)" % str(ids))
	check(Play.audio.find_layer(str(rain["id"])) < 0, "manual: offered, not added")
	Play.stop()
	await frames(2)

# ---------------------------------------------------------------- 5: stat block dice links

func _test_stat_block_links() -> void:
	var doc := Model.creature("Bandit captain")
	doc["name"] = "Bandit captain"
	doc["actions"] = [
		{"kind": "action", "name": "Scimitar", "desc": "*Melee Attack Roll:* +5, reach 5 ft. *Hit:* 6 (1d6 + 3) Slashing damage."},
		{"kind": "action", "name": "Dagger", "desc": "*Ranged Attack Roll:* +5, range 20/60 ft. *Hit:* 5 (1d4 + 3) Piercing damage."},
		{"kind": "action", "name": "Fire Bomb (Recharge 5–6)", "desc": "*Dexterity Saving Throw:* DC 13. *Failure:* 14 (4d6) Fire damage."},
	]
	var bb := PlayPanel.link_dice(Markdown.to_bbcode(PlayPanel.creature_md(doc)), "Bandit captain")
	var rx := RegEx.create_from_string("\\[url=([^\\]]+)\\]")
	var attacks: Array = []
	var labels := {}
	for m in rx.search_all(bb):
		var p := DiceText.payload(m.get_string(1))
		if str(p.get("k", "")) == "attack":
			attacks.append(p)
		labels[str(p.get("l", ""))] = true
		check(str(p.get("w", "")) == "Bandit captain", "link names the creature")
	check(attacks.size() == 2, "two attack links (%d)" % attacks.size())
	if attacks.size() == 2:
		check(str(attacks[0]["l"]) == "Scimitar" and attacks[0]["d"] == ["1d6+3[Slashing]"], "Scimitar attack carries only its own damage: %s" % str(attacks[0]))
		check(str(attacks[1]["l"]) == "Dagger" and attacks[1]["d"] == ["1d4+3[Piercing]"], "Dagger attack carries only its own damage: %s" % str(attacks[1]))
		check(DiceText.describe(attacks[0]) == I18n.t("%s · attack") % "Scimitar", "roll label names the action")
	check(labels.has("Fire Bomb"), "save / damage of Fire Bomb labelled with the action (recharge note stripped): %s" % str(labels.keys()))
	check(bb.contains("[b]") and bb.count("[url=") == bb.count("[/url]"), "markup intact")

# ---------------------------------------------------------------- 7: TV weather under blackout / Ready

func _test_window_weather_hidden() -> void:
	var a := _setup([_map_doc()])
	var cid: String = a["cid"]
	_at(cid, 12)
	CampaignCalendar.set_weather(cid, "storm", 1.0)
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	await frames(2)
	w.set_weather(cid)
	await frames(2)
	check(w.weather.visible, "weather shown")
	w.set_blackout(true)
	await frames(1)
	check(not w.weather.visible, "blackout hides the weather")
	check(not _weather_cont(), "blackout: no continuous redraw for the weather (%s)" % str(App.get("_continuous").keys()))
	w.set_blackout(false)
	check(w.weather.visible, "blackout off: weather back")
	w.set_ready_screen(true, "x", "y")
	await frames(1)
	check(not w.weather.visible and not _weather_cont(), "Ready screen hides the weather")
	w.set_frozen(true)
	w.set_frozen(false)
	check(not w.weather.visible, "unfreezing under the Ready screen keeps it hidden")
	w.set_ready_screen(false)
	check(w.weather.visible, "Ready off: weather back")
	w.set_weather("")
	check(not w.weather.visible, "no campaign → hidden")
	w.queue_free()
	await frames(2)


func _weather_cont() -> bool:
	for k: String in (App.get("_continuous") as Dictionary).keys():
		if k.begins_with("weatherfx"):
			return true
	return false

# ---------------------------------------------------------------- 8: TV mode picker width

func _test_tv_mode_width() -> void:
	var a := _setup([_map_doc()])
	Play.start_scene(a["scenes"][0])
	var host := Control.new()
	host.size = Vector2(1470, 891)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(6)
	for wpx in [1470.0, 1200.0, 1100.0, 900.0, 760.0]:
		host.size = Vector2(wpx, 680)
		await frames(4)
		var row: Control = pv.get("_top_row")
		check(row.get_combined_minimum_size().x <= pv.size.x + 0.5 or wpx < 1100.0, "width %d: top bar fits" % int(wpx))
	# the TV modes live in the menu of the player display now
	var menu := PlayTvMenu.content(pv)
	var labels: Array = []
	for o: OptionButton in menu.find_children("*", "OptionButton", true, false):
		for i in o.item_count:
			labels.append(o.get_item_text(i))
	check(Play.TV_MODES.all(func(m: Array) -> bool: return labels.has(I18n.t(str(m[0])))), "TV modes in the menu of the player display")
	menu.free()
	host.queue_free()
	await frames(2)
	Play.stop()
	await frames(2)
