extends Node
## Logic tests for campaign/: CampaignOps (create / duplicate / move / delete / session flow / dates)
## and EncounterMath. Run: tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func titles(cid: String, sid: String) -> Array:
	var out: Array = []
	for sc in Campaigns.list_scenes(cid, sid):
		out.append(sc["title"])
	return out


func run() -> void:
	_test_dates()
	_test_encounter_math()
	_test_create_and_order()
	_test_duplicate()
	_test_move()
	_test_session_flow()
	_test_delete()
	_test_misc()
	_test_i18n()
	await _test_video_maps()
	print("campaign_test: %d failure(s)" % failures)


func _test_dates() -> void:
	eq(CampaignOps.parse_date("2026-12-24"), "2026-12-24", "iso date")
	eq(CampaignOps.parse_date("24.12.2026"), "2026-12-24", "german date")
	eq(CampaignOps.parse_date("4.1.26"), "2026-01-04", "short german date")
	eq(CampaignOps.parse_date("29.02.2024"), "2024-02-29", "leap day")
	eq(CampaignOps.parse_date("29.02.2025"), "", "invalid leap day")
	eq(CampaignOps.parse_date("31.04.2026"), "", "april has 30 days")
	eq(CampaignOps.parse_date("morgen"), "", "garbage")
	eq(CampaignOps.parse_date(""), "", "empty")
	var year := int(Time.get_date_dict_from_system()["year"])
	eq(CampaignOps.parse_date("24.12."), "%04d-12-24" % year, "date without year")
	check(CampaignOps.is_valid_date_input(""), "empty date input is valid")
	check(not CampaignOps.is_valid_date_input("32.01.2026"), "32nd is invalid")
	eq(CampaignOps.format_date("2026-12-24"), "2026-12-24", "format date")
	eq(CampaignOps.format_date("2026-12-24", true), "Thu, 2026-12-24", "format date with weekday")
	eq(CampaignOps.format_date(""), "", "format empty date")


func _test_encounter_math() -> void:
	eq(EncounterMath.normalize_cr(0.25), "1/4", "cr 0.25")
	eq(EncounterMath.normalize_cr("0.5"), "1/2", "cr '0.5'")
	eq(EncounterMath.normalize_cr(3.0), "3", "cr 3.0")
	eq(EncounterMath.normalize_cr(" 1/8 "), "1/8", "cr 1/8 trimmed")
	eq(EncounterMath.cr_to_xp("1/4"), 50, "xp cr 1/4")
	eq(EncounterMath.cr_to_xp(5), 1800, "xp cr 5")
	eq(EncounterMath.cr_to_xp(""), -1, "xp unknown cr")
	eq(EncounterMath.cr_to_xp("abc"), -1, "xp garbage cr")
	check(is_equal_approx(EncounterMath.cr_value("1/2"), 0.5), "cr value 1/2")
	var a := Model.encounter_entry("Goblin")
	a["count"] = 4
	a["cr"] = "1/4"
	a["hp"] = 7
	var b := Model.encounter_entry("Oger")
	b["cr"] = "2"
	b["hp"] = 59
	var c := Model.encounter_entry("Unbekannt")
	c["count"] = 2
	var t := EncounterMath.totals([a, b, c])
	eq(t["xp"], 4 * 50 + 450, "total xp")
	eq(t["count"], 7, "total count")
	eq(t["unknown"], 2, "unknown cr count")
	eq(t["hp"], 4 * 7 + 59 + 2 * 10, "total hp")
	eq(EncounterMath.total_count([a, b]), 5, "total_count")
	# 2024 budget: 4 characters of level 3 -> low 600, moderate 900, high 1600
	var bud := EncounterMath.budget([3, 3, 3, 3], "dnd5e-2024")
	eq(bud["values"], [600, 900, 1600], "2024 budget")
	var r := EncounterMath.rate([a, b], [3, 3, 3, 3], "dnd5e-2024")
	eq(r["xp"], 650, "rate xp")
	eq(r["label"], "Moderate", "650 xp vs 600/900/1600 is moderate")
	b["count"] = 4
	r = EncounterMath.rate([a, b], [3, 3, 3, 3], "dnd5e-2024")
	eq(r["label"], "Over budget", "2000 xp is over budget")
	b["count"] = 1
	# 2014: 650 xp * 2 (5 monsters) = 1300 vs 300/600/900/1600 -> hard
	r = EncounterMath.rate([a, b], [3, 3, 3, 3], "dnd5e-2014")
	eq(r["adjusted_xp"], 1300, "2014 adjusted xp")
	eq(r["label"], "Hard", "2014 hard")
	eq(EncounterMath.rate([a], [], "dnd5e-2024")["label"], "", "no party -> no rating")
	eq(EncounterMath.rate([a], [5], "pf2e")["label"], "", "other system -> no rating")
	check(EncounterMath.budget([5], "other").is_empty(), "no budget for other systems")
	var e := EncounterMath.entry_from_compendium({"id": "srd:monster:goblin", "name": "Goblin", "data": {"hp": 7, "ac": 15, "cr": 0.25, "abilities": {"dex": 14}}})
	eq(e["name"], "Goblin", "compendium entry name")
	eq(e["compendium_id"], "srd:monster:goblin", "compendium id")
	eq(e["hp"], 7, "compendium hp")
	eq(e["ac"], 15, "compendium ac")
	eq(e["cr"], "1/4", "compendium cr")
	eq(e["init_bonus"], 2, "init from dex")
	var bare := EncounterMath.entry_from_compendium({"id": "x", "name": "Schatten"})
	eq(bare["hp"], 10, "index row without data keeps defaults")
	var doc := Model.creature("Troll")
	doc["hp"] = 84
	doc["ac"] = 15
	doc["cr"] = "5"
	doc["init_bonus"] = 1
	var ce := EncounterMath.entry_from_creature({"id": "lib1", "name": "Troll"}, doc)
	eq(ce["creature_id"], "lib1", "creature id")
	eq(ce["hp"], 84, "creature hp")
	eq(ce["cr"], "5", "creature cr")


func _test_create_and_order() -> void:
	var c := CampaignOps.create_campaign("  Fluch von Strahd ")
	eq(c["name"], "Fluch von Strahd", "campaign name trimmed")
	check(FileAccess.file_exists(App.ws("campaigns", c["id"], "campaign.json")), "campaign.json written")
	eq(CampaignOps.create_campaign("")["name"], "New campaign", "default campaign name")
	var s1 := CampaignOps.create_session(c["id"], "Ankunft in Barovia", "24.12.2026")
	var s2 := CampaignOps.create_session(c["id"])
	eq(s1["number"], 1, "first session number")
	eq(s1["date"], "2026-12-24", "session date parsed")
	eq(s2["number"], 2, "second session number")
	eq(s2["title"], "Session 2", "default session title")
	eq(CampaignOps.session_label(s1), "Session 1 · Ankunft in Barovia", "session label")
	eq(CampaignOps.session_label(s2), "Session 2", "default session label")
	check(CampaignOps.create_session("nope").is_empty(), "no session without campaign")
	var a := CampaignOps.create_scene(c["id"], s1["id"], "Tor", "travel")
	var b := CampaignOps.create_scene(c["id"], s1["id"], "Dorf")
	var d := CampaignOps.create_scene(c["id"], s1["id"], "Kampf im Wald", "combat")
	eq(a["kind"], "travel", "scene kind")
	eq(d["kind"], "combat", "scene kind combat")
	eq(titles(c["id"], s1["id"]), ["Tor", "Dorf", "Kampf im Wald"], "scene order after creation")
	check(CampaignOps.create_scene(c["id"], "nope").is_empty(), "no scene without session")
	check(CampaignOps.shift_scene(d, -1), "shift scene up")
	eq(titles(c["id"], s1["id"]), ["Tor", "Kampf im Wald", "Dorf"], "order after shift up")
	check(not CampaignOps.shift_scene(a, -1), "cannot shift first scene up")
	check(CampaignOps.shift_scene(a, 1), "shift first scene down")
	eq(titles(c["id"], s1["id"]), ["Kampf im Wald", "Tor", "Dorf"], "order after shift down")
	check(CampaignOps.move_scene(b, s1["id"], 0), "reorder inside session via move_scene")
	eq(titles(c["id"], s1["id"]), ["Dorf", "Kampf im Wald", "Tor"], "order after move to index 0")
	# persisted?
	Campaigns.reload()
	eq(titles(c["id"], s1["id"]), ["Dorf", "Kampf im Wald", "Tor"], "order survives reload")
	var p := CampaignOps.campaign_progress(c["id"])
	eq(p["sessions"], 2, "progress sessions")
	eq(p["scenes"], 3, "progress scenes")
	eq(p["scenes_done"], 0, "progress scenes done")


func _test_duplicate() -> void:
	var c := CampaignOps.create_campaign("Dup")
	var s := CampaignOps.create_session(c["id"], "Gruft")
	CampaignOps.checklist_add(s, "Minis einpacken")
	(s["prep_checklist"] as Array)[0]["done"] = true
	s["date"] = "2026-01-10"
	s["status"] = "done"
	Campaigns.save_session(s)
	var sc := CampaignOps.create_scene(c["id"], s["id"], "Sarkophag", "combat")
	var other := CampaignOps.create_scene(c["id"], s["id"], "Ausgang")
	CampaignOps.add_handout(sc, "Karte der Gruft", "asset123")
	var th := CampaignOps.add_text_handout(sc, "Brief des Barons", "Kommt *schnell*!")
	(sc["handouts"] as Array)[0]["shown"] = true
	var en := Model.encounter_entry("Skelett")
	en["count"] = 3
	(sc["encounter"] as Array).append(en)
	(sc["playlist"] as Array).append("sound1")
	sc["map_id"] = "map1"
	sc["status"] = "done"
	Campaigns.save_scene(sc)
	var note := Notes.create_note(c["id"], "Szenennotiz", {"type": "scene", "session": s["id"], "scene": sc["id"], "body": "Falle bei der Tür"})
	Store.write_text(Campaigns.scene_dir(sc).path_join("handouts/brief.txt"), "hallo")
	Store.write_text(Campaigns.scene_dir(sc).path_join("state.json"), "{}")
	Store.write_text(Campaigns.scene_dir(sc).path_join("fog.png"), "x")
	# P8 (scene editor): note pins of the scene's overlay — one at the scene's own note, one at a note outside the scene
	var world_note := Notes.create_note(CampaignOps.create_campaign("Andere")["id"], "Fremde Notiz", {"body": "Woanders"})
	var pin_a := Model.map_note("Tür")
	pin_a["note_id"] = str(note["id"])
	var pin_b := Model.map_note("Welt")
	pin_b["note_id"] = str(world_note["id"])
	MapOverlay.save_file(Campaigns.scene_dir(sc), {"version": MapOverlay.VERSION, "base_id": "map1", "levels": {"main": {"add": {"notes": [pin_a, pin_b]}}}})

	var copy := CampaignOps.duplicate_scene(sc)
	check(not copy.is_empty(), "duplicate scene returns copy")
	check(copy["id"] != sc["id"], "copy has new id")
	eq(copy["title"], "Sarkophag (copy)", "copy title")
	eq(copy["status"], "planned", "copy is planned")
	eq(copy["map_id"], "map1", "copy keeps map")
	eq(copy["playlist"], ["sound1"], "copy keeps playlist")
	eq(titles(c["id"], s["id"]), ["Sarkophag", "Sarkophag (copy)", "Ausgang"], "copy placed after original")
	eq((copy["handouts"] as Array).size(), 2, "handouts copied")
	check(copy["handouts"][0]["id"] != sc["handouts"][0]["id"], "handout got new id")
	eq(copy["handouts"][0]["asset_id"], "asset123", "handout asset kept")
	eq(copy["handouts"][0]["shown"], false, "copied handout is not shown")
	eq(sc["handouts"][0]["shown"], true, "original handout untouched")
	check(copy["handouts"][1]["note_id"] != th["note_id"] and Notes.has_note(copy["handouts"][1]["note_id"]), "text handout note was copied")
	eq(str(Notes.get_note(copy["handouts"][1]["note_id"]).get("body", "")).strip_edges(), "Kommt *schnell*!", "text handout body copied")
	check(copy["encounter"][0]["id"] != en["id"], "encounter entry got new id")
	eq(copy["encounter"][0]["count"], 3, "encounter count kept")
	copy["encounter"][0]["count"] = 9
	eq(sc["encounter"][0]["count"], 3, "deep copy: original encounter untouched")
	check(FileAccess.file_exists(Campaigns.scene_dir(copy).path_join("handouts/brief.txt")), "scene folder files copied")
	check(not FileAccess.file_exists(Campaigns.scene_dir(copy).path_join("state.json")), "runtime state not copied")
	check(not FileAccess.file_exists(Campaigns.scene_dir(copy).path_join("fog.png")), "fog not copied")
	check(FileAccess.file_exists(Campaigns.scene_dir(copy).path_join("scene.json")), "copy scene.json written")
	eq(CampaignOps.scene_note_count(copy["id"]), 1, "scene note copied (handout note not counted)")
	var pn := CampaignOps.primary_scene_note(copy["id"])
	check(not pn.is_empty() and pn["id"] != note["id"], "primary note of the copy is a new note")
	var pins := {}
	for pin: Dictionary in PkgWorld.overlay_items(MapOverlay.load_file(Campaigns.scene_dir(copy)), "notes"):
		pins[str(pin["title"])] = str(pin.get("note_id", ""))
	eq(pins.get("Tür", ""), str(pn.get("id", "-")), "P8: a pin at the scene's note points at the copied note")
	eq(pins.get("Welt", ""), str(world_note["id"]), "P8: a pin at a note outside the scene keeps it")
	check(PkgWorld.overlay_items(MapOverlay.load_file(Campaigns.scene_dir(sc)), "notes").any(func(p: Dictionary) -> bool: return str(p["note_id"]) == str(note["id"])),
		"P8: the original's pin is untouched")
	eq(CampaignOps.duplicate_scene(sc)["title"], "Sarkophag (copy 2)", "second copy title")
	eq(CampaignOps.unique_copy_name("A (copy)", ["A (copy)"]), "A (copy 2)", "copy of a copy")
	eq(CampaignOps.unique_copy_name("A (Kopie)", ["A (Kopie)"]), "A (copy)", "a German copy suffix is replaced, not stacked")

	Notes.create_note(c["id"], "Sessionnotiz", {"type": "session", "session": s["id"]})
	var s_copy := CampaignOps.duplicate_session(s)
	check(s_copy["id"] != s["id"], "session copy has new id")
	eq(s_copy["number"], 2, "session copy number")
	eq(s_copy["title"], "Gruft (copy)", "session copy title")
	eq(s_copy["status"], "planned", "session copy planned")
	eq(s_copy["date"], "", "session copy date cleared")
	eq(s_copy["prep_checklist"][0]["done"], false, "checklist unchecked in copy")
	eq(s["prep_checklist"][0]["done"], true, "original checklist untouched")
	eq(titles(c["id"], s_copy["id"]), titles(c["id"], s["id"]), "session copy has the same scenes")
	var ids := {}
	for x in Campaigns.list_scenes(c["id"], s["id"]) + Campaigns.list_scenes(c["id"], s_copy["id"]):
		ids[x["id"]] = true
	eq(ids.size(), 8, "all scene ids unique after session copy")
	eq(Notes.notes_for_session(s_copy["id"]).size(), 1, "session note copied")
	Campaigns.reload()
	eq(Campaigns.list_scenes(c["id"], s_copy["id"]).size(), 4, "session copy persisted")

	Notes.create_note(c["id"], "Weltnotiz")
	var c_copy := CampaignOps.duplicate_campaign(Campaigns.get_campaign(c["id"]))
	eq(c_copy["name"], "Dup (copy)", "campaign copy name")
	eq(Campaigns.list_sessions(c_copy["id"]).size(), 2, "campaign copy sessions")
	eq(CampaignOps.campaign_progress(c_copy["id"])["scenes"], 8, "campaign copy scenes")
	var top := 0
	for n in Notes.list_notes(c_copy["id"]):
		if n["session"] == "" and n["scene"] == "":
			top += 1
	eq(top, 1, "campaign level note copied")
	check(other["id"] != "", "sanity")


func _test_move() -> void:
	var c := CampaignOps.create_campaign("Move")
	var s1 := CampaignOps.create_session(c["id"])
	var s2 := CampaignOps.create_session(c["id"])
	var s3 := CampaignOps.create_session(c["id"], "Finale")
	var a := CampaignOps.create_scene(c["id"], s1["id"], "A")
	var b := CampaignOps.create_scene(c["id"], s1["id"], "B")
	var x := CampaignOps.create_scene(c["id"], s2["id"], "X")
	var y := CampaignOps.create_scene(c["id"], s2["id"], "Y")
	var note := Notes.create_note(c["id"], "zu A", {"type": "scene", "session": s1["id"], "scene": a["id"]})
	Store.write_text(Campaigns.scene_dir(a).path_join("extra.txt"), "bleibt")
	check(CampaignOps.move_scene(a, s2["id"], 1), "move scene to other session")
	eq(a["session_id"], s2["id"], "scene session updated")
	eq(titles(c["id"], s2["id"]), ["X", "A", "Y"], "inserted at index 1")
	eq(titles(c["id"], s1["id"]), ["B"], "removed from old session")
	eq(Store.i(b["order"]), 0, "old session order normalized")
	check(FileAccess.file_exists(Campaigns.scene_dir(a).path_join("extra.txt")), "scene folder moved with files")
	eq(Notes.get_note(note["id"])["session"], s2["id"], "scene note follows the scene")
	check(CampaignOps.move_scene_next_to(b, y, true), "move next to (after)")
	eq(titles(c["id"], s2["id"]), ["X", "A", "Y", "B"], "after Y")
	check(CampaignOps.move_scene_next_to(b, x, false), "move next to (before)")
	eq(titles(c["id"], s2["id"]), ["B", "X", "A", "Y"], "before X")
	check(CampaignOps.move_scene_next_to(y, x, false), "reorder in same session before X")
	eq(titles(c["id"], s2["id"]), ["B", "Y", "X", "A"], "Y before X")
	check(CampaignOps.move_scene(x, s1["id"]), "move to empty session (append)")
	eq(titles(c["id"], s1["id"]), ["X"], "appended")
	check(not CampaignOps.move_scene(x, "nope"), "move to unknown session fails")
	Campaigns.reload()
	eq(titles(c["id"], s2["id"]), ["B", "Y", "A"], "move persisted")
	# drop rules
	var other := CampaignOps.create_campaign("Other")
	var os := CampaignOps.create_session(other["id"])
	var m_scene := {"kind": "scene", "campaign_id": c["id"], "session_id": s2["id"], "scene_id": a["id"]}
	check(CampaignOps.can_drop(m_scene, {"kind": "session", "campaign_id": c["id"], "session_id": s1["id"], "scene_id": ""}), "scene on session")
	check(CampaignOps.can_drop(m_scene, {"kind": "scene", "campaign_id": c["id"], "session_id": s2["id"], "scene_id": "zzz"}), "scene next to scene")
	check(not CampaignOps.can_drop(m_scene, m_scene), "scene on itself")
	check(not CampaignOps.can_drop(m_scene, {"kind": "session", "campaign_id": other["id"], "session_id": os["id"], "scene_id": ""}), "no cross campaign drop")
	check(not CampaignOps.can_drop(m_scene, {"kind": "campaign", "campaign_id": c["id"], "session_id": "", "scene_id": ""}), "scene on campaign")
	var m_sess := {"kind": "session", "campaign_id": c["id"], "session_id": s1["id"], "scene_id": ""}
	check(CampaignOps.can_drop(m_sess, {"kind": "session", "campaign_id": c["id"], "session_id": s2["id"], "scene_id": ""}), "session next to session")
	check(not CampaignOps.can_drop(m_sess, m_scene), "session on scene")
	# session reorder + renumber
	s1 = Campaigns.get_session(c["id"], s1["id"])
	s2 = Campaigns.get_session(c["id"], s2["id"])
	s3 = Campaigns.get_session(c["id"], s3["id"])
	check(CampaignOps.move_session_next_to(s3, s1, false), "move session to front")
	eq([Store.i(s3["number"]), Store.i(s1["number"]), Store.i(s2["number"])], [1, 2, 3], "sessions renumbered")
	eq(s3["title"], "Finale", "custom title kept")
	eq(s1["title"], "Session 2", "default title follows number")


func _test_session_flow() -> void:
	var c := CampaignOps.create_campaign("Flow")
	var s := CampaignOps.create_session(c["id"])
	check(CampaignOps.first_unplayed_scene(s).is_empty(), "no scene yet")
	check(CampaignOps.start_session(s).is_empty(), "start without scenes returns {}")
	eq(s["status"], "running", "session running even without scenes")
	eq(s["date"], Store.today(), "date set on start")
	var a := CampaignOps.create_scene(c["id"], s["id"], "A")
	var b := CampaignOps.create_scene(c["id"], s["id"], "B")
	a["status"] = "done"
	Campaigns.save_scene(a)
	eq(CampaignOps.first_unplayed_scene(s)["id"], b["id"], "first unplayed skips done scenes")
	s["status"] = "planned"
	var started := CampaignOps.start_session(s)
	eq(started["id"], b["id"], "start_session starts first unplayed scene")
	eq(b["status"], "active", "started scene is active")
	var d := CampaignOps.create_scene(c["id"], s["id"], "D")
	CampaignOps.start_scene(d)
	eq(b["status"], "done", "previous active scene becomes done")
	eq(d["status"], "active", "new scene active")
	var p := CampaignOps.session_progress(s)
	eq(p["scenes"], 3, "session progress scenes")
	eq(p["scenes_done"], 2, "session progress done")
	CampaignOps.finish_session(s)
	eq(s["status"], "done", "session done")
	eq(d["status"], "done", "active scene closed with the session")
	eq(CampaignOps.campaign_progress(c["id"])["ratio"], 1.0, "campaign progress complete")


func _test_delete() -> void:
	var c := CampaignOps.create_campaign("Del")
	var s := CampaignOps.create_session(c["id"])
	var a := CampaignOps.create_scene(c["id"], s["id"], "A")
	var b := CampaignOps.create_scene(c["id"], s["id"], "B")
	var keep := Notes.create_note(c["id"], "Wichtig", {"type": "scene", "session": s["id"], "scene": a["id"]})
	var h := CampaignOps.add_text_handout(a, "Zettel")
	Campaigns.save_scene(a)
	var dir := Campaigns.scene_dir(a)
	CampaignOps.delete_scene(a)
	check(not DirAccess.dir_exists_absolute(dir), "scene folder gone")
	check(Campaigns.find_scene(a["id"]).is_empty(), "scene removed from cache")
	eq(Store.i(b["order"]), 0, "remaining scene order normalized")
	check(Notes.has_note(keep["id"]), "scene note survives")
	var kept := Notes.get_note(keep["id"])
	eq(kept["scene"], "", "note detached from scene")
	eq(kept["session"], s["id"], "note kept on the session")
	check(not Notes.has_note(h["note_id"]), "text handout note trashed with the scene")
	var sdir := Campaigns.session_dir(c["id"], s["id"])
	CampaignOps.delete_session(s)
	check(not DirAccess.dir_exists_absolute(sdir), "session folder gone")
	eq(Notes.get_note(keep["id"])["session"], "", "note detached from session")
	eq(Campaigns.list_sessions(c["id"]).size(), 0, "no sessions left")
	CampaignOps.delete_campaign(Campaigns.get_campaign(c["id"]))
	check(Campaigns.get_campaign(c["id"]).is_empty(), "campaign deleted")
	check(not Notes.has_note(keep["id"]), "campaign notes gone with the campaign")


func _test_misc() -> void:
	var list := ["a", "b", "c"]
	check(CampaignOps.shift_item(list, 0, 1), "shift item")
	eq(list, ["b", "a", "c"], "shifted list")
	check(not CampaignOps.shift_item(list, 2, 1), "cannot shift last down")
	eq(CampaignOps.label_of(CampaignOps.SCENE_KINDS, "combat"), "Combat", "kind label")
	eq(CampaignOps.kind_icon("combat"), "swords", "kind icon")
	for k in CampaignOps.KIND_ICONS.values():
		check(UI.has_icon(k), "icon exists: " + k)
	var s := Model.session("x")
	check(not CampaignOps.checklist_add(s, "  "), "empty checklist item rejected")
	check(CampaignOps.checklist_add(s, " Karten drucken "), "checklist add")
	eq(s["prep_checklist"][0]["text"], "Karten drucken", "checklist text trimmed")


## Pictures and videos (animated maps, ARCHITECTURE §6d) can be wrapped into a scene map.
func _test_video_maps() -> void:
	if Library.has_method("wait_idle"):
		await Library.call("wait_idle")
	var video: Dictionary = Library.create_item("video", "Lavafluss", {"category": "map_video", "meta": {"w": 1920, "h": 1080, "fps": 30}})
	check(not video.is_empty(), "video item created")
	var m := CampaignOps.create_map_from_asset(video)
	check(not m.is_empty() and str(m["kind"]) == "map", "map created from video")
	eq(str(m["name"]), "Lavafluss", "map takes the video name")
	var doc: Dictionary = Library.load_doc(str(m["id"]))
	eq((doc["images"] as Array).size(), 1, "map has one background")
	eq(str(doc["images"][0]["asset_id"]), str(video["id"]), "background references the video")
	eq(Store.i(doc["size"][0]), 1920, "map width from video")
	eq(Store.i(doc["size"][1]), 1080, "map height from video")
	eq(CampaignOps.map_video_ids(str(m["id"])), [str(video["id"])], "map_video_ids finds the video")
	var plain: Dictionary = Library.create_item("map", "Statisch", {"doc": Model.map("Statisch")})
	check(CampaignOps.map_video_ids(str(plain["id"])).is_empty(), "static map has no videos")
	check(CampaignOps.map_video_ids("unknown").is_empty(), "unknown map has no videos")
	check(CampaignOps.create_map_from_asset({"kind": "sound", "id": "x"}).is_empty(), "sounds cannot become maps")
	check(CampaignOps.create_map_from_asset({}).is_empty(), "empty item cannot become a map")
	var kinds: Array = []
	for f: Dictionary in CampaignOps.MAP_SOURCE_FILTER["any"]:
		kinds.append(f["kind"])
	check(kinds.has("video") and kinds.has("map") and kinds.has("image"), "map picker offers maps, pictures and videos")
	check(Library.matches(str(video["id"]), CampaignOps.MAP_SOURCE_FILTER), "library filter accepts the video")


## English is the source language; German comes from campaign/i18n_de.gd.
func _test_i18n() -> void:
	eq(I18n.language, "en", "tests run in English")
	I18n.setup("de")
	eq(CampaignOps.label_of(CampaignOps.SCENE_KINDS, "combat"), "Kampf", "de: kind label (const table)")
	eq(CampaignOps.label_of(CampaignOps.SESSION_STATUS, "done"), "Abgeschlossen", "de: status label (const table)")
	eq(CampaignOps.format_date("2026-12-24", true), "Do, 24.12.2026", "de: date pattern + weekday")
	eq(CampaignOps.parse_date("24.12.2026"), "2026-12-24", "de: German date input still parses")
	eq(CampaignOps.plural(3, I18n.t("%d scene"), I18n.t("%d scenes")), "3 Szenen", "de: plural pair, formatted after translating")
	eq(CampaignOps.plural(1, I18n.t("%d note"), I18n.t("%d notes")), "1 Notiz", "de: singular")
	eq(CampaignOps.unique_copy_name("A", ["A"]), "A (Kopie)", "de: copy suffix in the active language")
	eq(CampaignOps.unique_copy_name("A (copy)", ["A (copy)"]), "A (Kopie)", "de: an English copy suffix is replaced")
	check(CampaignOps.is_default_session_title("Session 3", 3), "de: default session title recognised")
	var keys := PackedStringArray()
	for table: Array in [CampaignOps.CAMPAIGN_STATUS, CampaignOps.SESSION_STATUS, CampaignOps.SCENE_STATUS, CampaignOps.SCENE_KINDS]:
		for row: Array in table:
			keys.append(str(row[0]))
	keys.append("Other system")
	for d: String in CampaignOps.WEEKDAYS:
		keys.append(d)
	eq(Array(I18n.missing("de", keys)), [], "de: every const-table label has a German translation")
	I18n.setup("en")
	eq(CampaignOps.label_of(CampaignOps.SCENE_KINDS, "combat"), "Combat", "back to English")
