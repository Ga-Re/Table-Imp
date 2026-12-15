extends Node
## Headless logic tests of the DM audio mixer (play/play_audio.gd + play/audio_*.gd):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/audio_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	_test_buses()
	_test_music_deck()
	var d := _seed()
	await _test_scene_mixer(d)
	await _test_persistence(d)
	await _test_campaign_edit(d)
	_test_board_modes(d)
	_test_legacy_api(d)
	_test_panel(d)
	Play.stop()
	_test_unload()
	_test_i18n()
	print("audio_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _sound(name: String, category: String) -> String:
	return str(Library.create_item("sound", name, {"category": category})["id"])


func _seed() -> Dictionary:
	var d := {}
	d["m1"] = _sound("Tavern Song", "music")
	d["m2"] = _sound("Battle Drums", "music")
	d["m3"] = _sound("Sad Lute", "music")
	d["rain"] = _sound("Rain", "ambience")
	d["fire"] = _sound("Fire", "ambience")
	d["crowd"] = _sound("Tavern Crowd", "ambience")
	d["thunder"] = _sound("Thunder", "sfx")
	d["door"] = _sound("Door Creak", "sfx")
	var c := Campaigns.create_campaign("Audio Campaign")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc1 := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Tavern")
	sc1["playlist"] = [d["m1"], d["m2"], d["rain"]]
	var layer := Model.ambience_layer(str(d["crowd"]))
	sc1["ambience"] = [layer]
	sc1["soundboard"] = [d["door"]]
	Campaigns.save_scene(sc1)
	var sc2 := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Road")
	Campaigns.save_scene(sc2)
	d["sc1"] = sc1
	d["sc2"] = sc2
	return d

# ---------------------------------------------------------------- buses

func _test_buses() -> void:
	AudioBuses.ensure()
	for b: StringName in [AudioBuses.MUSIC, AudioBuses.AMBIENCE, AudioBuses.EFFECTS, AudioBuses.MAP]:
		var i := AudioServer.get_bus_index(b)
		check(i > 0, "bus %s exists" % b)
		if i > 0:
			check(AudioServer.get_bus_send(i) == AudioBuses.MASTER, "bus %s sends to Master" % b)
	var n := AudioServer.bus_count
	AudioBuses.ensure()
	check(AudioServer.bus_count == n, "ensure() is idempotent")
	var a: PlayAudio = Play.audio
	a.set_bus_volume(AudioBuses.MUSIC, 0.5)
	var mi := AudioServer.get_bus_index(AudioBuses.MUSIC)
	check(absf(AudioServer.get_bus_volume_db(mi) - linear_to_db(0.5)) < 0.01, "music bus volume in dB")
	check(absf(a.bus_volume(AudioBuses.MUSIC) - 0.5) < 0.001, "bus_volume reads back")
	a.set_bus_muted(AudioBuses.MUSIC, true)
	check(AudioServer.is_bus_mute(mi), "mute flag on the bus")
	check(absf(a.bus_volume(AudioBuses.MUSIC) - 0.5) < 0.001, "mute keeps the slider value")
	a.set_bus_muted(AudioBuses.MUSIC, false)
	check(not AudioServer.is_bus_mute(mi), "unmute")
	a.master = 0.7
	check(absf(a.bus_volume(AudioBuses.MASTER) - 0.7) < 0.001, "master property = Master bus")
	a._flush_settings()
	var saved: Variant = App.get_setting(PlayAudio.BUS_SETTING, {})
	check(saved is Dictionary and absf(float((saved as Dictionary).get("Music", {}).get("volume", 0.0)) - 0.5) < 0.001, "bus volumes persisted in settings")
	check(AudioBuses.peak(AudioBuses.MUSIC) == 0.0, "meter is silent headless")
	check(AudioBuses.map_bus() != AudioBuses.AMBIENCE, "map strip never controls the ambience bus")
	a.set_bus_volume(AudioBuses.MUSIC, 0.8)
	a.master = 1.0

# ---------------------------------------------------------------- music deck (pure)

func _test_music_deck() -> void:
	var m := AudioMusic.new()
	add_child(m)
	var fin := {"n": 0}
	m.finished.connect(func() -> void: fin["n"] += 1)
	m.set_repeat("off")
	m.set_queue(["a", "b", "c", "a", ""])
	check(str(m.queue()) == str(["a", "b", "c"]), "queue deduplicated")
	m.play("a")
	check(m.current() == "a" and m.is_playing(), "plays a")
	check(m.next() == "b", "next → b")
	m.track_ended()
	check(m.current() == "c", "track end advances to c")
	m.track_ended()
	check(m.current() == "" and fin["n"] == 1, "repeat off: stops at the end")
	m.set_repeat("all")
	m.play("c")
	m.track_ended()
	check(m.current() == "a", "repeat all wraps around")
	m.set_repeat("one")
	m.track_ended()
	check(m.current() == "a", "repeat one keeps the track")
	check(m.cycle_repeat() == "off" and m.cycle_repeat() == "all", "repeat cycles one → off → all")
	m.play("b")
	check(m.prev() == "a", "prev → the track before")
	m.set_paused(true)
	check(m.is_paused() and not m.is_playing(), "paused")
	m.play("a")
	check(m.is_playing(), "play() of the paused track resumes")
	m.set_shuffle(true)
	for i in 20:
		var before := m.current()
		m.next()
		check(m.current() != before and m.queue().has(m.current()), "shuffle picks another queued track")
	m.play("x")
	check(m.current() == "x", "ad-hoc track outside the queue")
	m.stop()
	check(m.current() == "" and not m.is_playing(), "stopped")
	m.queue_free()

# ---------------------------------------------------------------- scene binding

func _test_scene_mixer(d: Dictionary) -> void:
	var a: PlayAudio = Play.audio
	Play.start_scene(d["sc1"])
	await get_tree().process_frame
	check(a.has_scene(), "mixer bound to the scene")
	check(str(a.music.queue()) == str([d["m1"], d["m2"]]), "music queue = music entries of the playlist")
	check(a.layer_count() == 1 and a.layer(0).is_active(), "enabled layer of the scene starts")
	# several simultaneous ambience layers
	var ri := a.add_layer(d["rain"])
	var fi := a.add_layer(d["fire"])
	check(ri == 1 and fi == 2 and a.layer_count() == 3, "three layers")
	var active := 0
	for l in a.layers():
		if l.is_active():
			active += 1
	check(active == 3, "rain + tavern + fire play at the same time")
	a.set_layer_volume(fi, 0.3)
	check(absf(float(d["sc1"]["ambience"][2]["volume"]) - 0.3) < 0.001, "layer volume written to the scene doc")
	a.set_layer_enabled(ri, false)
	check(not a.layer(ri).is_active() and not bool(d["sc1"]["ambience"][1]["enabled"]), "layer off (scene doc enabled=false)")
	# random interval layer
	var ti := a.add_layer(d["thunder"])
	a.set_layer_random(ti, true, 20.0, 60.0)
	var tl := a.layer(ti)
	check(tl.is_random() and tl.is_active(), "random layer active")
	var t := tl.time_to_next()
	check(t >= 20.0 and t <= 60.0, "next random trigger within 20–60 s (got %f)" % t)
	var fired := {"n": 0}
	tl.triggered.connect(func() -> void: fired["n"] += 1)
	tl._on_timer()
	check(fired["n"] == 1 and tl.time_to_next() >= 20.0, "random trigger fires and reschedules")
	a.set_layer_random(ti, true, 1.0, 0.5)
	check(tl.interval().x >= AudioLayer.MIN_INTERVAL and tl.interval().y >= tl.interval().x, "interval sanitised")
	a.move_layer(ti, -1)
	check(a.layer(2) == tl and str(d["sc1"]["ambience"][2]["asset_id"]) == d["thunder"], "move layer (doc order too)")
	a.remove_layer(2)
	check(a.layer_count() == 3 and a.find_layer(d["thunder"]) < 0, "remove layer")
	# soundboard
	check(str(a.scene_pads()) == str([d["door"]]), "scene pads from the doc")
	check(a.add_pad(d["thunder"], false), "add scene pad")
	check(a.add_pad(d["thunder"], false, 0) and a.scene_pads()[0] == d["thunder"], "re-adding moves the pad")
	a.add_pad(d["rain"], true)
	check(a.is_favourite(d["rain"]), "favourite added")
	check(str(a.all_pads()) == str([d["thunder"], d["door"], d["rain"]]), "keyboard order: scene pads, then favourites")
	check(a.pad_for_key(3) == d["rain"] and a.pad_for_key(9) == "", "pad_for_key")
	var shots := a.board.oneshots_fired
	a.trigger_pad(d["door"])
	check(a.board.oneshots_fired == shots + 1, "sfx pad = one-shot")
	a.trigger_pad(d["rain"])
	check(a.board.is_loop_on(d["rain"]), "ambience pad = loop toggled on")
	# music
	a.play_music(d["m2"])
	check(a.music.current() == d["m2"], "music plays")
	a.music_next()
	check(a.music.current() == d["m1"], "next wraps to the first track")
	# playlist edits
	a.add_to_playlist(d["m3"])
	check(a.music.queue().has(d["m3"]) and (d["sc1"]["playlist"] as Array).has(d["m3"]), "playlist add → queue")
	a.move_in_playlist(d["m3"], -1)
	check((d["sc1"]["playlist"] as Array).find(d["m3"]) == 2, "playlist move")
	a.remove_from_playlist(d["m3"])
	check(not a.music.queue().has(d["m3"]), "playlist remove → queue")
	check(a.is_anything_playing(), "something plays")


func _test_persistence(d: Dictionary) -> void:
	var a: PlayAudio = Play.audio
	a._save_scene_now()
	var raw: Variant = Store.read_json(Campaigns.scene_dir(d["sc1"]).path_join("scene.json"), {})
	check(raw is Dictionary and (raw["ambience"] as Array).size() == 3, "ambience layers saved in scene.json")
	check(raw is Dictionary and str(raw["soundboard"]) == str([d["thunder"], d["door"]]), "pads saved in scene.json")
	var st := Play.export_state()
	check(st.get("audio") is Dictionary and str(st["audio"]["music"]["id"]) == d["m1"], "play state has the music track")
	check((st["audio"]["loops"] as Array).has(d["rain"]), "play state has the running loop")
	# switch scene: everything of scene 1 fades, scene 2 is silent
	Play.start_scene(d["sc2"])
	await get_tree().process_frame
	check(a.layer_count() == 0, "scene 2 has no layers")
	check(a.music.current() == "", "ad-hoc music of scene 1 stopped (not in scene 2's playlist)")
	check(not a.board.is_loop_on(d["rain"]), "loops of scene 1 stopped")
	check(a.favourites().has(d["rain"]), "favourites are global")
	# back to scene 1: layers + music + loops restored
	Play.start_scene(d["sc1"])
	await get_tree().process_frame
	check(a.layer_count() == 3, "layers restored")
	var on := 0
	for l in a.layers():
		if l.is_active():
			on += 1
	check(on == 2, "enabled layers restored (rain was off)")
	check(a.music.current() == d["m1"], "music track restored from the play state")
	check(a.board.is_loop_on(d["rain"]), "loop restored from the play state")
	# panic
	a.panic(0.0)
	check(not a.is_anything_playing(), "panic silences everything")
	check(not bool(d["sc1"]["ambience"][0]["enabled"]), "panic switches the layers off in the scene")


func _test_campaign_edit(d: Dictionary) -> void:
	var a: PlayAudio = Play.audio
	a._save_scene_now()
	# another view saves a FRESH copy of the running scene with an extra layer
	var fresh: Dictionary = (d["sc1"] as Dictionary).duplicate(true)
	var l := Model.ambience_layer(str(d["thunder"]))
	(fresh["ambience"] as Array).append(l)
	Campaigns.save_scene(fresh)
	await get_tree().process_frame
	check(a.layer_count() == 4 and a.find_layer(d["thunder"]) == 3, "external scene edit adds a layer")
	check(a.layer(3).is_active(), "new enabled layer starts")
	(fresh["ambience"] as Array).remove_at(3)
	Campaigns.save_scene(fresh)
	check(a.layer_count() == 3, "external removal")
	d["sc1"] = fresh


func _test_board_modes(d: Dictionary) -> void:
	var a: PlayAudio = Play.audio
	check(AudioBoard.pad_mode(d["door"]) == "oneshot", "sfx defaults to one-shot")
	check(AudioBoard.pad_mode(d["crowd"]) == "loop", "ambience defaults to loop")
	a.set_pad_mode(d["door"], "loop")
	check(AudioBoard.pad_mode(d["door"]) == "loop", "mode override persisted")
	a.trigger_pad(d["door"])
	check(a.board.is_loop_on(d["door"]), "door now loops")
	a.set_pad_mode(d["door"], "oneshot")
	check(not a.board.is_loop_on(d["door"]), "switching to one-shot stops the loop")
	a.remove_pad(d["rain"], true)
	check(not a.is_favourite(d["rain"]), "favourite removed")


func _test_legacy_api(d: Dictionary) -> void:
	var a: PlayAudio = Play.audio
	Play.play_sound(d["m2"])
	check(a.current("music") == d["m2"], "Play.play_sound(music) → deck")
	Play.play_sound(d["fire"])
	check(a.current("ambience") != "" and a.layer(a.find_layer(d["fire"])).is_active(), "Play.play_sound(ambience) → layer on")
	a.stop("ambience")
	check(a.current("ambience") == "", "stop(ambience) turns all layers off")
	a.set_volume("sfx", 0.4)
	check(absf(a.bus_volume(AudioBuses.EFFECTS) - 0.4) < 0.001, "legacy sfx volume = Effects bus")
	a.set_volume("sfx", 1.0)
	Play.play_sound("missing-sound")
	check(a.current("music") == d["m2"], "missing sound changes nothing")
	check(Play.playlist().size() == 3, "Play.playlist() still lists all entries")
	check(PlayAudio.channel_for(Library.get_item(d["thunder"])) == "sfx", "channel_for by category")


func _test_panel(d: Dictionary) -> void:
	var p := PlaySoundPanel.new()
	p.size = Vector2(400, 900)
	add_child(p)
	p.rebuild()
	check(p._pads_scene.get_child_count() == Play.audio.scene_pads().size(), "pad grid has one pad per scene pad")
	check(p._layer_list.get_child_count() == Play.audio.layer_count(), "one row per layer")
	check(p._music_list.get_child_count() == Play.playlist().size(), "one row per playlist entry")
	# keys 1–9
	var shots := Play.audio.board.oneshots_fired
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = KEY_2
	p._unhandled_key_input(e)
	check(Play.audio.board.oneshots_fired == shots + 1, "key 2 fires the second pad (door)")
	# drop a library sound onto the scene grid
	var before := Play.audio.scene_pads().size()
	var data := {"type": "library_item", "id": d["crowd"], "ids": [d["crowd"]], "kind": "sound"}
	check(AudioPad.drop_id(data) == d["crowd"], "library drag payload accepted")
	check(AudioPad.drop_id({"type": "library_item", "id": "nope"}) == "", "unknown item refused")
	Play.audio.add_pad(AudioPad.drop_id(data), false)
	check(Play.audio.scene_pads().size() == before + 1, "drop adds a pad")
	p.queue_free()


func _test_unload() -> void:
	var a: PlayAudio = Play.audio
	check(not a.has_scene() and a.layer_count() == 0, "Play.stop unloads the mixer")
	check(a.music.current() == "" and a.board.active_loops().is_empty(), "nothing left playing")
	check(a.add_layer("x") == -1 and not a.add_pad("x", false), "no scene: layers / pads refused")


func _test_i18n() -> void:
	I18n.setup("de")
	check(AudioBuses.label(AudioBuses.EFFECTS) == "Effekte", "de: bus label")
	check(AudioBuses.label(AudioBuses.MAP) == "Karte", "de: map strip label")
	check(I18n.t(str(AudioMusic.REPEAT_LABELS["one"])) == "Titel wiederholen", "de: repeat label")
	I18n.setup("en")
