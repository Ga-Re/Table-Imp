extends Node
## Wave 7 levels-fix round 2 (reviewer R2-1), headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/levelsfix_audio_test.gd
## Map sounds (R1 ambience) are stored per level. A GM peek keeps the party level's sounds in the room, and
## the GM's live mixer state (volume / mute / off) is kept PER LEVEL: across peeks, manual level switches, the
## party changing level, and a scene switch (state.json "audio.map_sounds_levels").

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	await _test_levels_audio()
	_test_old_state()
	_test_i18n()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	print("levelsfix_audio_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func _scene(title: String, doc: Dictionary) -> Dictionary:
	var c := Campaigns.create_campaign("Audio " + title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", title, {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _ms(entry_id: String) -> AudioMapSound:
	var i: int = Play.audio.find_map_sound(entry_id)
	return Play.audio.map_sound(i)


func _state() -> String:
	var parts := PackedStringArray()
	for ms: AudioMapSound in Play.audio.map_sounds():
		parts.append("%s(active=%s vol=%.2f muted=%s)" % [ms.entry_id(), str(ms.is_active()), ms.volume(), str(ms.is_muted())])
	return ", ".join(parts)


## Inn: level 1 ("main") with the PC + map sound "tavern", level 2 "Cellar" with "cellar_growl". Returns [doc, cellar id].
func _doc() -> Array:
	var d := Model.map("Inn", 2000, 1200)
	var t := Model.token("Aria")
	t["kind"] = "pc"
	t["id"] = "aria"
	t["pos"] = [300, 300]
	d["tokens"].append(t)
	var tav := Model.map_sound_entry("snd-tavern")
	tav["id"] = "tavern"
	d["map_sounds"] = [tav]
	MapLevels.migrate(d)
	var l2 := MapLevels.add(d, "Cellar")
	var cel := Model.map_sound_entry("snd-cellar")
	cel["id"] = "cellar_growl"
	MapLevels.data_of(d, str(l2["id"]))["map_sounds"] = [cel]
	return [d, str(l2["id"])]


func _test_levels_audio() -> void:
	var made := _doc()
	var cellar: String = made[1]
	var main := MapLevels.FIRST_ID
	var sc := _scene("Inn", made[0])
	var other := _scene("Empty", Model.map("Empty", 800, 600))
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	Play.start_scene(sc)
	await _frames()
	var a: PlayAudio = Play.audio
	check(_ms("tavern") != null and _ms("tavern").is_active() and _ms("cellar_growl") == null, "start: the party level's map sound plays (%s)" % _state())
	a.set_map_sound_volume(a.find_map_sound("tavern"), 0.2)

	# --- A3: a GM peek keeps the party level's sounds in the room
	PlayLevels.show(cellar)
	await _frames()
	check(PlayLevels.is_peeking(), "peek active")
	check(_ms("cellar_growl") == null, "peek: the peeked level's sound is NOT played to the table (%s)" % _state())
	check(_ms("tavern") != null and _ms("tavern").is_active() and is_equal_approx(_ms("tavern").volume(), 0.2), "peek: the tavern keeps playing at the GM's volume (%s)" % _state())
	check(a.map_sound_level() == main, "peek: the bound sound level stays the party's level")

	# --- A4: back on the party level, the GM's volume is kept
	PlayLevels.show(main)
	await _frames()
	check(not PlayLevels.is_peeking(), "back: no peek")
	check(_ms("tavern") != null and is_equal_approx(_ms("tavern").volume(), 0.2), "back: GM's tavern volume 0.2 kept (%s)" % _state())

	# --- A5/A6: switched off stays off after a peek and back
	a.set_map_sound_on(a.find_map_sound("tavern"), false)
	PlayLevels.show(cellar)
	await _frames(2)
	PlayLevels.show(main)
	await _frames(2)
	check(_ms("tavern") != null and not _ms("tavern").is_active() and _ms("tavern").live.get("on", true) == false, "peek + back: the switched-off tavern stays off (%s)" % _state())
	a.set_map_sound_on(a.find_map_sound("tavern"), true)
	a.set_map_sound_muted(a.find_map_sound("tavern"), true)

	# --- manual mode: the speakers follow the shown level, every level keeps its own live state
	PlayLevels.set_follow(false)
	PlayLevels.show(cellar)
	await _frames()
	check(_ms("cellar_growl") != null and _ms("cellar_growl").is_active() and _ms("tavern") == null, "manual: the shown level's sound plays (%s)" % _state())
	check(a.map_sound_level() == cellar, "manual: bound sound level = cellar")
	a.set_map_sound_volume(a.find_map_sound("cellar_growl"), 0.5)
	PlayLevels.show(main)
	await _frames()
	check(_ms("tavern") != null and _ms("tavern").is_muted() and is_equal_approx(float(_ms("tavern").live.get("volume", -1.0)), 0.2) and _ms("tavern").is_active(), "manual back: tavern keeps mute + 0.2 (%s)" % _state())
	PlayLevels.show(cellar)
	await _frames()
	check(_ms("cellar_growl") != null and is_equal_approx(_ms("cellar_growl").volume(), 0.5), "manual: the cellar keeps its own 0.5 (%s)" % _state())

	# --- state.json: every level's live state is saved
	var st: Dictionary = Play.export_state()
	var lv: Dictionary = st["audio"].get("map_sounds_levels", {})
	check(lv.has(main) and lv.has(cellar), "state: map_sounds_levels has both levels (%s)" % str(lv.keys()))
	check(lv.has(main) and bool(((lv[main] as Dictionary).get("tavern", {}) as Dictionary).get("muted", false)), "state: level 1 tavern muted saved")
	check((st["audio"]["map_sounds"] as Dictionary).has("cellar_growl"), "state: map_sounds = shown level's live state (old format kept)")

	# --- the party changes level (follow mode): the sounds follow with that level's state
	PlayLevels.show(main)
	await _frames()
	PlayLevels.set_follow(true)
	var view: MapView = Play.get_view()
	MapLevels.move_token(Play.active_map(), "aria", cellar)
	view.set_level(cellar)
	await _frames()
	check(PlayLevels.party_level() == cellar and not PlayLevels.is_peeking(), "party on the cellar: no peek")
	check(_ms("cellar_growl") != null and is_equal_approx(_ms("cellar_growl").volume(), 0.5) and _ms("tavern") == null, "party in the cellar: cellar sound at its 0.5 (%s)" % _state())

	# --- scene switch and back: the per-level state comes back from state.json
	Play.switch_scene(other)
	await _frames()
	check(a.map_sound_count() == 0, "other scene: no map sounds")
	Play.switch_scene(Campaigns.find_scene(str(sc["id"])))
	await _frames()
	check(_ms("cellar_growl") != null and is_equal_approx(_ms("cellar_growl").volume(), 0.5), "restored: cellar 0.5 (%s)" % _state())
	MapLevels.move_token(Play.active_map(), "aria", main)
	Play.get_view().set_level(main)
	await _frames()
	check(_ms("tavern") != null and _ms("tavern").is_muted() and is_equal_approx(float(_ms("tavern").live.get("volume", -1.0)), 0.2), "restored: level 1 tavern muted + 0.2 from state.json (%s)" % _state())
	Play.stop()
	await _frames(2)
	check(a.map_sound_count() == 0 and a.export_map_sounds_levels().is_empty(), "stop: map sounds + per-level cache cleared")


## An older state file (only "map_sounds") still restores the shown level.
func _test_old_state() -> void:
	var a: PlayAudio = Play.audio
	var out: Dictionary = a._bind_map_levels({"map_sounds": {"tavern": {"volume": 0.3}}})
	check(out.has("tavern") and is_equal_approx(float(out["tavern"]["volume"]), 0.3), "old state: map_sounds used for the shown level")
	out = a._bind_map_levels({"map_sounds": {}, "map_sounds_levels": {"": {"x": {"on": false}}}})
	check(out.has("x"), "new state: per-level entry of the shown level wins")
	a._bind_map_levels({})


## R2-2: no sound-layer key translates to "Ebene" (glossary: Ebene = map level / floor).
func _test_i18n() -> void:
	var prev := I18n.language
	I18n.setup("de")
	for k in ["Add layer", "Remove layer", "Ambience layers", "Volume of this layer", "Listen to all enabled layers together",
			"Move to the ambience layers", "“%s” is already an ambience layer.", "No ambience layers yet. Add as many as you like – they all play together.",
			"Add layer …", "Remove layer##sound", "Add an ambience layer"]:
		var de := I18n.t(k)
		check(de != k.split("##")[0] and not ("Ebene" in de), "German sound layer without \"Ebene\": %s -> %s" % [k, de])
	check(I18n.t("Add layer") != I18n.t("Add level"), "German: \"Add layer\" (sound) differs from \"Add level\" (map)")
	I18n.setup(prev)
