extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 1: a page made from an NPC, connections, knowledge, the connect dialog):
##   C1_OUT=<dir> C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/wiki_shot.gd


func portrait() -> String:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	for y in 256:
		for x in 256:
			var d := Vector2(x - 128, y - 110).length()
			var face := d < 60.0 or (y > 170 and absf(x - 128) < 90 - (y - 170) * 0.2)
			img.set_pixel(x, y, Color("#c9a27e") if face else Color("#33475b").lerp(Color("#5b7a8c"), y / 256.0))
	var p := App.cache_dir("wiki_shot").path_join("Mara.png")
	img.save_png(p)
	return str(Library.import_file(p).get("id", ""))


func run() -> void:
	App.set_language("de")
	App.set_continuous("wiki_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var c1 := Campaigns.create_campaign("Schatten über Grauenfels")
	var c2 := Campaigns.create_campaign("Die Nordrunde")
	var cid := str(c1["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	Wiki.rename_world(wid, "Nordmark")
	Wiki.set_world(str(c2["id"]), wid)
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	var town := Wiki.create_page(wid, "place", "Grauenfels", "Eine graue Stadt am Fluss.")
	town["extra"]["category"] = "town"
	town["extra"]["population"] = "2 400"
	Notes.save_note(town)
	Wiki.create_page(wid, "faction", "Fährgilde", "Die Fährleute des Flusses.")
	var npc := NpcStore.create("Mara Fährfrau", {"campaign_ids": [cid], "occupation": "Fährfrau", "species": "Mensch", "age": "54",
		"attitude": "friendly", "location": "Grauenfels", "faction": "Fährgilde",
		"appearance": "Wettergegerbt, eine Hand aus Holz.", "personality": "Wortkarg, ehrlich, misstraut Magiern.",
		"voice": "Tiefe Stimme, spricht in kurzen Sätzen.", "motivation": "Will die alte Fährglocke zurück.",
		"secret": "Sie schmuggelt nachts für die Diebe vom Alten Stollen.", "notes": "Kennt jeden, der über den Fluss will."})
	npc["portrait_asset"] = portrait()
	NpcStore.save(npc)
	var page := Notes.get_note(str(NpcStore.get_npc(str(npc["id"]))["page_id"]))
	var quest := Wiki.create_page(wid, "quest", "Die verlorene Fährglocke", "Die Glocke liegt im Alten Stollen.")
	quest["extra"]["status"] = "active"
	Notes.save_note(quest)
	Wiki.add_link(Notes.get_note(str(quest["id"])), "giver", str(page["id"]))
	var ring := Wiki.create_page(wid, "npc", "Bruder Halm", "")
	Wiki.add_link(Notes.get_note(str(ring["id"])), "kin", str(page["id"]))
	Wiki.set_known(cid, str(page["id"]), "known")
	Wiki.set_known(str(c2["id"]), str(page["id"]), "rumour")
	var f := FileAccess.open(out.path_join("page.md"), FileAccess.WRITE)
	f.store_string(FileAccess.get_file_as_string(str(Notes.get_note(str(page["id"]))["path"])))
	f.close()
	var region := Wiki.create_page(wid, "place", "Brebisch")
	region["extra"]["category"] = "region"
	Notes.save_note(region)
	Wiki.add_link(Notes.get_note(str(town["id"])), "located_in", str(region["id"]))
	var spot := Wiki.create_page(wid, "place", "Testort")
	spot["extra"]["category"] = "village"
	Notes.save_note(spot)
	Wiki.add_link(Notes.get_note(str(spot["id"])), "located_in", str(region["id"]))
	App.navigate("notes", {"note_id": str(page["id"])})
	await get_tree().create_timer(1.2).timeout
	await snap("w1_page")
	for l in get_tree().root.find_children("*", "NotesList", true, false):
		(l as NotesList).set_mode("compact")
	await snap("w0_compact")
	for l in get_tree().root.find_children("*", "NotesList", true, false):
		(l as NotesList).set_mode("list")
	var panel := get_tree().root.find_children("*", "WikiPagePanel", true, false)[0] as WikiPagePanel
	panel.pick_relation()
	await get_tree().create_timer(0.5).timeout
	for w in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		var le := (w as Node).find_children("*", "LineEdit", true, false)
		if not le.is_empty():
			(le[0] as LineEdit).text = "Alter St"
			(le[0] as LineEdit).text_changed.emit("Alter St")
	var dlgs := get_tree().root.find_children("*", "ConfirmationDialog", true, false)
	await snap("w2_connect", (dlgs[0] as Window) if not dlgs.is_empty() else null)
	for w in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		(w as Window).queue_free()
	await get_tree().process_frame
	App.navigate("campaigns", {"campaign_id": cid, "tab": "settings"})
	await get_tree().create_timer(1.0).timeout
	await snap("w3_campaign")
