extends Node
## Wave 7 levels-fix regression tests (reviewer findings on multi-level maps), headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/levelsfix_test.gd
## #1/#2 TV guard state (peek without a window, set_freeze, scene change, restart on the party level),
## #3 initiative links to tokens on hidden levels, #4/#5 per-level fog files on reset / first start / duplicate,
## #6 duplicate level without PCs + party marker, #7 German audio "Klangspur" (Ebene = level only),
## #8 export file name + level note. The windowed player-display part is tests/levelsfix_tv_shot.gd.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	_test_duplicate_level()
	_test_level_files()
	_test_export_names()
	await _test_editor_duplicate()
	await _test_initiative_links()
	await _test_guard_state()
	await _test_fog_files()
	_test_i18n()
	print("levelsfix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _token(name: String, pos: Vector2, kind: String, id: String = "") -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	if not id.is_empty():
		t["id"] = id
	return t


## Ground floor ("main") with a PC + a goblin, an empty upper level "Oben". Returns [doc, up id].
func _doc() -> Array:
	var doc := Model.map("Turm", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	var gob := _token("Goblin", Vector2(600, 600), "monster", "gob1")
	gob["hp"] = 7
	gob["hp_max"] = 7
	doc["tokens"].append(gob)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Oben")
	return [doc, str(up["id"])]


func _scene(title: String, doc: Dictionary) -> Dictionary:
	var c := Campaigns.create_campaign("Fix " + title)
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", title, {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))

# ================================================================ #6 duplicate level

func _test_duplicate_level() -> void:
	var d := Model.map("Dup", 1000, 800)
	var pc := _token("Brom", Vector2(100, 100), "pc")
	pc["character_id"] = "char-brom"
	d["tokens"].append(pc)
	d["tokens"].append(_token("Party", Vector2(150, 150), "marker"))
	d["tokens"].append(_token("Orc", Vector2(300, 300), "monster"))
	MapLevels.migrate(d)
	var dup := MapLevels.duplicate_level(d, MapLevels.FIRST_ID)
	var kinds := {}
	for e in MapLevels.all_tokens(d):
		var k := str((e["token"] as Dictionary)["kind"])
		kinds[k] = int(kinds.get(k, 0)) + 1
	check(int(kinds.get("pc", 0)) == 1 and int(kinds.get("marker", 0)) == 1, "#6 duplicate level: PC + party marker stay unique (%s)" % str(kinds))
	check(int(kinds.get("monster", 0)) == 2, "#6 duplicate level: other tokens are copied")
	check(MapLevels.token_level(d, str(pc["id"])) == MapLevels.FIRST_ID, "#6 the PC stays on its level")
	check((MapLevels.data_of(d, str(dup["id"]))["tokens"] as Array).size() == 1, "#6 the copy holds only the monster")


func _test_editor_duplicate() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	var d := Model.map("Burg", 2000, 1200)
	d["tokens"].append(_token("Aria", Vector2(100, 100), "pc"))
	d["tokens"].append(_token("Party", Vector2(150, 150), "marker"))
	ed.load_doc(d)
	var nid := ed.levels.duplicate_level()
	check(not nid.is_empty() and ed.view.get_level() == nid, "#6 editor duplicate shows the copy")
	check(ed.arr("token").is_empty(), "#6 editor duplicate: no PC / marker on the copy")
	ed.hist.undo()
	check(MapLevels.count(ed.doc) == 1 and ed.arr("token").size() == 2, "#6 undo of the duplicate restores the original")
	ed.queue_free()
	await get_tree().process_frame

# ================================================================ files + export names

func _test_level_files() -> void:
	var dir := App.ws("levelsfix_files")
	DirAccess.make_dir_recursive_absolute(dir)
	for f in ["fog.png", "fog.abc.png", "fog.old-level.png", "fogger.png", "fog.json", "state.json"]:
		Store.write_text(dir.path_join(f), "x")
	var got := MapLevels.level_files(dir.path_join("fog.png"))
	var names: Array = []
	for p in got:
		names.append(p.get_file())
	names.sort()
	check(names == ["fog.abc.png", "fog.old-level.png", "fog.png"], "#4 level_files finds fog.png + every per-level fog file (%s)" % str(names))
	check(MapLevels.level_files("").is_empty(), "level_files of an empty path")


func _test_export_names() -> void:
	var single := Model.map("Turm", 1000, 800)
	MapLevels.migrate(single)
	check(EdExport.default_name(single, "dd2vtt") == "Turm.dd2vtt", "#8 single-level default name unchanged")
	check(EdExport.level_note(single) == null, "#8 no level note for a single level")
	var r := _doc()
	var doc: Dictionary = r[0]
	check(EdExport.default_name(doc, "dd2vtt") == "Turm - %s.dd2vtt" % MapLevels.level_name(doc, MapLevels.FIRST_ID), "#8 multi-level default name carries the level (%s)" % EdExport.default_name(doc, "dd2vtt"))
	MapLevels.switch(doc, str(r[1]))
	check(EdExport.default_name(doc, "png") == "Turm - Oben.png", "#8 each floor gets its own default name")
	var note := EdExport.level_note(doc)
	check(note is Label and (note as Label).text.contains("Oben"), "#8 the dialogs name the exported level")
	if note != null:
		note.free()

# ================================================================ #3 initiative across levels

func _test_initiative_links() -> void:
	var r := _doc()
	var up: String = r[1]
	Play.start_scene(_scene("Init", r[0]))
	await get_tree().process_frame
	var v := Play.get_view()
	var cb := PlayInitiative.combatant("Goblin", "monster")
	cb["token_id"] = "gob1"
	cb["hp"] = 7
	cb["hp_max"] = 7
	cb = Play.initiative.add(cb)
	var cid := str(cb["id"])
	PlayLevels.show(up)   # the GM peeks at the upper floor
	check(v.get_level() == up and Play.find_token("gob1").is_empty(), "#3 the goblin's level is not shown")
	Play.initiative.damage(cid, 2)
	check(str(Play.initiative.find(cid).get("token_id", "")) == "gob1", "#3 the link survives an initiative change while the token's level is hidden")
	check(Store.i(Play.find_token_any("gob1").get("hp", -1)) == 5, "#3 hp is written into the hidden level's token")
	PlayLevels.show(MapLevels.FIRST_ID)
	Play.initiative.damage(cid, 1)
	check(Store.i(Play.find_token("gob1").get("hp", -1)) == 4 and Store.i(Play.initiative.find(cid).get("hp", -1)) == 4, "#3 token and combatant stay in sync after returning")
	# the token takes the stairs mid-combat (moves to a level that is not shown)
	check(v.move_token_to_level("gob1", up), "#3 goblin moves to the upper floor")
	Play.initiative.damage(cid, 1)
	check(str(Play.initiative.find(cid).get("token_id", "")) == "gob1", "#3 the link survives the token changing levels")
	check(Store.i(Play.find_token_any("gob1").get("hp", -1)) == 3, "#3 hp follows the token onto the other level")
	# the token really disappears (no level) → only then the link is cleared
	var data := MapLevels.data_of(Play.active_map(), up)
	(data["tokens"] as Array).assign((data["tokens"] as Array).filter(func(t: Variant) -> bool: return str((t as Dictionary).get("id", "")) != "gob1"))
	Play.initiative.damage(cid, 1)
	check(str(Play.initiative.find(cid).get("token_id", "")) == "", "#3 the link is cleared when the token exists on no level")
	Play.stop()
	await get_tree().process_frame

# ================================================================ #1 / #2 TV guard (state; windowed part: levelsfix_tv_shot.gd)

func _test_guard_state() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("Guard", r[0])
	var other := _scene("Other", (_doc()[0] as Dictionary))
	Play.start_scene(sc)
	await get_tree().process_frame
	var v := Play.get_view()
	check(PlayLevels.tv_may_show_level() and not PlayLevels.is_peeking(), "guard: party level shown")
	PlayLevels.show(up)
	check(not PlayLevels.tv_may_show_level(), "guard: a level without the party must not reach the TV")
	check(PlayLevels.is_peeking(), "#1A a peek is remembered even without an open player display")
	Play.set_freeze(true)
	Play.set_freeze(false)
	check(PlayLevels.is_peeking(), "#1C the freeze button does not end a peek")
	PlayLevels.show(MapLevels.FIRST_ID)
	check(not PlayLevels.is_peeking() and PlayLevels.tv_may_show_level(), "back on the party's level: peek over")
	# a level switch that bypasses PlayLevels.show still starts a peek
	v.set_level(up)
	check(PlayLevels.is_peeking(), "guard: any switch to a level without the party starts a peek")
	v.set_level(MapLevels.FIRST_ID)
	check(not PlayLevels.is_peeking(), "guard: returning ends it")
	# manual mode: no guard
	PlayLevels.set_follow(false)
	PlayLevels.show(up)
	check(PlayLevels.tv_may_show_level() and not PlayLevels.is_peeking(), "manual mode: the TV shows the GM's level")
	PlayLevels.show(MapLevels.FIRST_ID)
	PlayLevels.set_follow(true)
	# #2 next scene during a peek
	PlayLevels.show(up)
	check(PlayLevels.is_peeking(), "#2 peeking before the next scene")
	Play.start_scene(other)
	await get_tree().process_frame
	check(not PlayLevels.is_peeking() and not PlayLevels.is_blind(), "#2 the next scene ends the peek")
	# a state saved while peeking restarts on the party's level (follow mode)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	PlayLevels.show(up)
	Play.save_now()
	Play.stop()
	await get_tree().process_frame
	check(not PlayLevels.is_peeking(), "#2 stop ends the peek")
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	check(Play.get_view().get_level() == MapLevels.FIRST_ID and not PlayLevels.is_peeking(), "#2 restart after saving during a peek: party level shown")
	# reset during a peek
	PlayLevels.show(up)
	Play.reset_scene()
	await get_tree().process_frame
	check(not PlayLevels.is_peeking() and Play.get_view().get_level() == MapLevels.FIRST_ID, "#2 reset ends the peek")
	Play.stop()
	await get_tree().process_frame

# ================================================================ #4 / #5 fog files

func _write_png(path: String) -> void:
	var img := Image.create(8, 8, false, Image.FORMAT_L8)
	img.fill(Color.WHITE)
	img.save_png(path)


func _test_fog_files() -> void:
	var r := _doc()
	var up: String = r[1]
	var sc := _scene("Fog", r[0])
	Play.start_scene(sc)
	await get_tree().process_frame
	Play.save_now()
	var fog1 := Play.fog_path()
	var fog2 := MapLevels.level_file(fog1, up)
	var stale := MapLevels.level_file(fog1, "deleted-level")
	for p in [fog1, fog2, stale]:
		_write_png(p)
	Play.reset_scene()
	await get_tree().process_frame
	check(not FileAccess.file_exists(fog1) and not FileAccess.file_exists(fog2) and not FileAccess.file_exists(stale), "#4 reset removes the explored fog of every level")
	Play.save_now()
	Play.stop()
	await get_tree().process_frame
	# #5 duplicate scene: copy must not show the original's explored levels
	_write_png(fog2)
	var copy := CampaignOps.duplicate_scene(Campaigns.find_scene(str(sc["id"])))
	check(not copy.is_empty(), "#5 scene duplicated")
	var cdir := Campaigns.scene_dir(copy)
	var copied := FileAccess.file_exists(cdir.path_join(fog2.get_file()))
	Play.start_scene(Campaigns.find_scene(str(copy["id"])))
	await get_tree().process_frame
	check(not FileAccess.file_exists(cdir.path_join(fog2.get_file())), "#5 first start of the copy drops per-level fog copied with it (copied=%s)" % str(copied))
	check(FileAccess.file_exists(fog2), "#5 the original scene keeps its fog")
	Play.stop()
	await get_tree().process_frame
	# #4 map changed while the scene was not running: first start drops the old map's level fog
	_write_png(fog2)
	var r2 := _doc()
	var item2 := Library.create_item("map", "Neu", {"doc": r2[0]})
	var sc2 := Campaigns.find_scene(str(sc["id"]))
	sc2["map_id"] = str(item2["id"])
	Campaigns.save_scene(sc2)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await get_tree().process_frame
	check(not FileAccess.file_exists(fog2), "#4 changed map: per-level fog of the old map removed")
	Play.stop()
	await get_tree().process_frame

# ================================================================ #7 German

func _test_i18n() -> void:
	var prev := I18n.language
	I18n.setup("de")
	for key in ["Add layer …", "Add an ambience layer", "Fade in all layers", "Fade out all layers", "Fade in / out time of the layers",
			"Add as ambience layer", "Layer on / off (fades)", "Remove layer##sound", "Layer volume", "%d ambience layer(s)", "Add as an ambience layer",
			"No ambience layers. Add rain, a tavern and a fire – they all play at the same time.",
			"Double-click: play · right-click: more · drag onto pads, layers or the playlist"]:
		var de := I18n.t(key)
		check(de != key.get_slice("##", 0) and not de.contains("Ebene"), "#7 audio layer is not 'Ebene' in German: %s → %s" % [key, de])
	check(I18n.t("Remove layer##sound") == "Klangspur entfernen", "#7 Klangspur")
	check(I18n.t("Level %d##floor") == "Geschoss %d", "the level is 'Geschoss' (layersedit, wave-9 glossary: Ebene = layer)")
	for key in ["The player display stays frozen while you look at another level – go back to the party's level or switch off “Follow party”.",
			"Player characters and the party marker were not copied – they stay on their level.",
			"Exports only the shown level “%s”. Switch the level to export the other floors."]:
		check(I18n.t(key) != key, "German for '%s'" % key)
	I18n.setup(prev)
