extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 3): start page, a place and an NPC to read, the players' view, editing, templates.
##   C1_OUT=<dir> C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/wiki_view_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("wiki_view_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var a := Campaigns.create_campaign("Schatten über Grauenfels")
	var cid := str(a["id"])
	var wid := str(a["world_id"])
	Wiki.rename_world(wid, "Nordmark")
	Campaigns.create_campaign("Die Nordrunde", wid)
	var s := CampaignOps.create_session(cid, "Ankunft")
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Am Stadttor")
	var wm := Atlas.add_map(cid, world_picture(), "Nordmark")
	var city := Atlas.add_place(cid, str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	var region := Atlas.add_place(cid, str(wm["id"]), Vector2(0.6, 0.4), "Brebisch")
	var sub := Atlas.add_map(cid, world_picture(), "Grauenfels Altstadt")
	Atlas.get_place(cid, str(city["id"]))["submap_id"] = sub["id"]
	Atlas.get_place(cid, str(city["id"]))["description"] = "Der Stadtrat ist bestechlich."
	Atlas.save(cid)
	Atlas.add_place(cid, str(sub["id"]), Vector2(0.5, 0.5), "Zum Fährmann")
	var city_pid := str(Atlas.get_place(cid, str(city["id"]))["page_id"])
	var region_pid := str(Atlas.get_place(cid, str(region["id"]))["page_id"])
	var rp := Notes.get_note(region_pid)
	Wiki.set_field(rp, "category", "region")
	var cp := Notes.get_note(city_pid)
	Wiki.set_field(cp, "category", "town", false)
	Wiki.set_field(cp, "population", "2400", false)
	Wiki.add_link(cp, "located_in", region_pid, false)
	cp["body"] = "## Beschreibung\nEine Festungsstadt auf einem Felsen über der Fährstelle. Die Fährgilde kontrolliert den Fluss, und Mara Fährfrau bringt jeden hinüber, der zahlt.\n\n## Gerüchte\n- In der Glockengasse spukt es.\n- Die verlorene Fährglocke soll im Fluss liegen.\n\n" + Wiki.with_gm_text("", "Der Stadtrat ist bestechlich.")
	Notes.save_note(cp)
	var mara := NpcStore.create("Mara Fährfrau", {"campaign_ids": [cid], "occupation": "Fährfrau", "species": "Mensch", "age": "54",
		"attitude": "friendly", "location": "Grauenfels", "faction": "Fährgilde", "appearance": "Wettergegerbt, eine Hand aus Holz.",
		"personality": "Wortkarg, aber ehrlich. Kennt jeden in Grauenfels.", "secret": "Sie schmuggelt nachts.", "portrait_asset": world_picture()})
	NpcStore.create("Bruder Halm", {"campaign_ids": [cid], "occupation": "Mönch", "species": "Zwerg", "attitude": "neutral"})
	var quest := Wiki.new_page(wid, "quest", "Die verlorene Fährglocke")
	Wiki.set_field(quest, "status", "active")
	var guild := Notes.get_note(Wiki.find(wid, "Fährgilde"))
	if not guild.is_empty():
		Wiki.add_link(guild, "seat", city_pid)
	Notes.create_note(cid, "Vorbereitung Session 2", {"body": "Die Gruppe erreicht Grauenfels in der Dämmerung."})
	sc["description"] = "Regen. Das Tor von Grauenfels ist verschlossen."
	sc["place_id"] = str(city["id"])
	Campaigns.save_scene(sc)
	SessionLog.add_to(cid, str(s["id"]), "note", "Die Gruppe fragt nach [[Grauenfels]].")
	var mara_pid := str(NpcStore.get_npc(str(mara["id"]))["page_id"])
	Wiki.set_known(cid, mara_pid, "known")
	Wiki.set_known(cid, region_pid, "known")
	Atlas.set_status(cid, str(city["id"]), "rumour")
	App.navigate("wiki", {"world_id": wid})
	await get_tree().create_timer(1.0).timeout
	await snap("w1_home")
	App.navigate("wiki", {"page_id": city_pid})
	await get_tree().create_timer(1.2).timeout
	await snap("w2_place")
	App.navigate("wiki", {"page_id": mara_pid})
	await get_tree().create_timer(1.2).timeout
	await snap("w3_npc")
	App.navigate("wiki", {"page_id": city_pid, "view": cid})
	await get_tree().create_timer(1.0).timeout
	await snap("w4_players")
	App.navigate("wiki", {"view": ""})
	App.navigate("wiki", {"page_id": city_pid, "edit": true})
	await get_tree().create_timer(1.0).timeout
	await snap("w5_edit")
	var view := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("wiki_view.gd"))[0] as Control
	view.call("_toggle_edit")
	view.call("_edit_templates")
	await get_tree().create_timer(0.8).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("w6_templates", (dlgs.back() as Window) if not dlgs.is_empty() else null)
	if not dlgs.is_empty():
		(dlgs.back() as AcceptDialog).hide()
	App.navigate("notes", {"note_id": city_pid})
	await get_tree().create_timer(1.0).timeout
	await snap("w7_notes_button")
