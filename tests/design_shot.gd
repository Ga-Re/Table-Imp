extends Node
## Visual driver (designs): DESIGN=<id> C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/design_shot.gd
## The shot tool has no current scene, so the look is set before the main window is built (settings.json of the test workspace).

var out := OS.get_environment("C1_OUT")


func snap(name: String, vp: Viewport = null) -> void:
	await get_tree().create_timer(0.45).timeout
	await RenderingServer.frame_post_draw
	(vp if vp != null else get_viewport()).get_texture().get_image().save_png(out.path_join(OS.get_environment("DESIGN") + "_" + name + ".png"))


func run() -> void:
	App.set_continuous("design_shot", true)
	MarketListing.offline = true
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var c := Campaigns.get_campaign(cid)
	c["pitch"] = "Eine gestohlene Krone, drei verfeindete Häuser und ein Winter, der nicht enden will."
	c["cover_asset"] = str(Library.query({"kind": "image"})[0]["id"])
	Campaigns.save_campaign(c)
	CampaignMoney.give(CampaignMoney.coins(cid), CampaignMoney.party_purse(cid), 12345)
	var only := OS.get_environment("DESIGN_ONLY")
	if only == "look":
		App.navigate("campaigns", {"campaign_id": cid})
		await snap("campaign")
		App.navigate("settings")
		await get_tree().create_timer(0.2).timeout
		for sc3: ScrollContainer in get_tree().root.find_children("*", "ScrollContainer", true, false):
			if sc3.is_visible_in_tree() and sc3.get_v_scroll_bar().max_value > sc3.size.y:
				sc3.scroll_vertical = 330
		await snap("look_settings")
		return
	if only == "people":
		App.navigate("people", {"tab": "party"})
		await snap("party_tab")
		App.navigate("campaigns", {"campaign_id": cid, "tab": "calendar"})
		await snap("calendar")
		App.navigate("people", {"character_id": str(Campaigns.characters_of_campaign(cid)[0]["id"])})
		await snap("people")
		return
	App.navigate("campaigns", {"campaign_id": cid})
	await snap("campaign")
	if only == "campaign":
		return
	App.navigate("campaigns", {"campaign_id": cid, "tab": "settings"})
	await snap("settings")
	App.navigate("campaigns", {"campaign_id": cid, "tab": "party"})
	await snap("party")
	App.navigate("campaigns", {"campaign_id": cid, "session_id": str(sc["session_id"]), "tab": "scenes"})
	await snap("session")
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	view.new_campaign()
	var w: CampaignWizard = get_tree().root.find_children("*", "CampaignWizard", true, false)[0]
	w._name.text = "Die verlorene Krone"
	w._name.text_changed.emit(w._name.text)
	w.go(2)
	await snap("wizard", w.get_window())
	w._close()
	App.navigate("dashboard")
	await snap("dashboard")
	App.navigate("library")
	await snap("library")
	App.navigate("people", {"character_id": str(Campaigns.characters_of_campaign(cid)[0]["id"])})
	await snap("people")
	App.navigate("settings")
	await snap("app_settings")
	for sc2: ScrollContainer in get_tree().root.find_children("*", "ScrollContainer", true, false):
		if sc2.is_visible_in_tree() and sc2.get_v_scroll_bar().max_value > sc2.size.y:
			sc2.scroll_vertical = 330
	await snap("app_settings_scrolled")
	var note: Dictionary = Notes.create_note(cid, "Das Gasthaus zum Roten Drachen", {"type": "location", "body": "Wirtin: **Marla**. Im Keller ein alter Tunnel."})
	App.navigate("notes", {"note_id": str(note.get("id", ""))})
	await snap("notes")
	App.navigate("market")
	await snap("market")
	App.navigate("generators", {"tab": "npc"})
	await snap("generators")
	App.navigate("compendium", {"tab": "sources"})
	await snap("compendium")
	App.navigate("people", {"tab": "party"})
	await snap("party_tab")
	App.navigate("people", {"tab": "players"})
	await snap("players")
	App.navigate("campaigns", {"campaign_id": cid, "tab": "calendar"})
	await snap("calendar")
	Play.start_scene(sc)
	await get_tree().create_timer(0.8).timeout
	await snap("play")
