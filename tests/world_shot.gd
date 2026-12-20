extends "res://tests/atlas_land_shot.gd"
## Visual driver (world area, December 2026): world view tabs and settings groups, campaign view, wizard.
##   C1_OUT=<dir> C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/world_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("world_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var a := Campaigns.create_campaign("Schatten über Grauenfels")
	var wid := str(a["world_id"])
	Wiki.rename_world(wid, "Nordmark")
	var b := Campaigns.create_campaign("Die Nordrunde", wid)
	var s := CampaignOps.create_session(str(a["id"]), "Ankunft")
	CampaignOps.create_scene(str(a["id"]), str(s["id"]), "Am Fluss")
	Campaigns.create_campaign("Einzelabenteuer")
	for t: Array in [["place", "Brebisch"], ["place", "Grauenfels"], ["npc", "Mara Fährfrau"], ["faction", "Fährgilde"], ["quest", "Die verlorene Fährglocke"]]:
		Wiki.create_page(wid, t[0], t[1])
	CampaignMoney.set_currency(a, {"preset": "metals"})
	var wm := Atlas.add_map(str(a["id"]), world_picture(), "Nordmark")
	var city := Atlas.add_place(str(a["id"]), str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	Atlas.add_place(str(a["id"]), str(wm["id"]), Vector2(0.6, 0.4), "Brebisch")
	var sub := Atlas.add_map(str(a["id"]), world_picture(), "Grauenfels Altstadt")
	Atlas.get_place(str(a["id"]), str(city["id"]))["submap_id"] = sub["id"]
	Atlas.save(str(a["id"]))
	Atlas.add_place(str(a["id"]), str(sub["id"]), Vector2(0.5, 0.5), "Zum Fährmann")
	var cityp := Atlas.get_place(str(a["id"]), str(city["id"]))
	cityp["description"] = "Der Stadtrat ist bestechlich."
	Atlas.save(str(a["id"]))
	var mara := NpcStore.create("Mara Fährfrau", {"campaign_ids": [str(a["id"])], "occupation": "Fährfrau", "species": "Mensch", "age": "54",
		"attitude": "friendly", "location": "Grauenfels", "faction": "Fährgilde", "appearance": "Wettergegerbt, eine Hand aus Holz.",
		"secret": "Sie schmuggelt nachts.", "portrait_asset": world_picture()})
	NpcStore.create("Bruder Halm", {"campaign_ids": [str(a["id"])], "occupation": "Mönch", "species": "Zwerg", "attitude": "neutral"})
	NpcStore.create("Die Graue Witwe", {"campaign_ids": [str(b["id"])], "occupation": "Hehlerin", "attitude": "hostile"})
	var note := Notes.create_note(str(a["id"]), "Gespräch am Fluss", {"body": "Mara erzählt von der Glocke."})
	NpcStore.link_note(str(mara["id"]), str(note["id"]))
	Wiki.set_known(str(a["id"]), str(NpcStore.get_npc(str(mara["id"]))["page_id"]), "known")
	Atlas.set_status(str(a["id"]), str(city["id"]), "known")
	var done := CampaignOps.create_session(str(a["id"]), "Prolog")
	done["status"] = "done"
	done["summary"] = "Die Gruppe kam mit der letzten Fähre nach Grauenfels und hörte von der verlorenen Glocke."
	Campaigns.save_session(done)
	WorldContext.set_campaign(str(a["id"]))
	App.navigate("world", {"world_id": wid})
	await get_tree().create_timer(1.2).timeout
	await snap("v1_world")
	var wv := get_tree().root.find_children("*", "WorldView", true, false)[0] as WorldView
	wv.show_tab("maps")
	await get_tree().create_timer(0.8).timeout
	await snap("v2_maps")
	for g: String in ["general", "time", "content", "share"]:
		wv.open({"tab": "settings", "group": g})
		await get_tree().create_timer(0.5).timeout
		await snap("v3_settings_" + g)
	App.navigate("campaigns", {})
	await get_tree().create_timer(1.0).timeout
	await snap("v4_campaign")
	App.navigate("world", {"tab": "overview"})
	await get_tree().create_timer(0.6).timeout
	WorldOps.new_campaign(wv, wid)
	await get_tree().create_timer(0.6).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("v5_wizard", (dlgs.back() as Window) if not dlgs.is_empty() else null)
