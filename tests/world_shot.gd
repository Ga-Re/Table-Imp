extends "res://tests/atlas_land_shot.gd"
## Visual driver (worlds above campaigns): tree, world page tabs, wizard.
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
	App.navigate("campaigns", {"world_id": wid})
	await get_tree().create_timer(1.0).timeout
	await snap("v1_world")
	var view := get_tree().root.find_children("*", "CampaignView", true, false)[0] as CampaignView
	view.detail_panel().show_tab("wiki")
	await snap("v2_wiki")
	view.detail_panel().show_tab("maps")
	await get_tree().create_timer(0.8).timeout
	await snap("v2b_maps")
	view.detail_panel().show_tab("npcs")
	await get_tree().create_timer(0.8).timeout
	await snap("v2e_npcs")
	view.detail_panel().call("_open_map", str(sub["id"]), false)
	await get_tree().create_timer(1.0).timeout
	await snap("v2c_map_opened")
	view.select_world(wid)
	await get_tree().create_timer(0.3).timeout
	view.detail_panel().show_tab("settings")
	await snap("v3_settings")
	view.select_campaign(str(b["id"]))
	view.detail_panel().show_tab("settings")
	await snap("v4_campaign_settings")
	App.navigate("notes", {"note_id": str(Atlas.get_place(str(a["id"]), str(city["id"]))["page_id"])})
	await get_tree().create_timer(1.0).timeout
	await snap("v7_place_page")
	App.navigate("notes", {"note_id": str(NpcStore.get_npc(str(mara["id"]))["page_id"])})
	await get_tree().create_timer(1.0).timeout
	await snap("v8_npc_page")
	App.navigate("people", {"tab": "npcs", "npc_id": str(mara["id"])})
	await get_tree().create_timer(1.0).timeout
	await snap("v9_npc_panel")
	App.navigate("campaigns", {"world_id": wid})
	await get_tree().create_timer(0.6).timeout
	view.new_campaign(wid)
	await get_tree().create_timer(0.6).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("v5_wizard", (dlgs.back() as Window) if not dlgs.is_empty() else null)
	if not dlgs.is_empty():
		var wz := (dlgs.back() as Node).find_children("*", "CampaignWizard", true, false)
		if not wz.is_empty():
			(wz[0] as CampaignWizard).find_children("*", "LineEdit", true, false)[0].set("text", "Dritte Gruppe")
			(wz[0] as CampaignWizard).go(1)
			await snap("v6_wizard_time", dlgs.back() as Window)
