extends Node
## Shot driver for the dashboard: seeds two campaigns (one with a planned session and scenes),
## a player and a character, then re-opens the dashboard. User data stays language neutral.

func run() -> void:
	var c := Campaigns.create_campaign("Curse of the Amber Vault")
	c["description"] = "A gothic mystery around a sealed dwarven vault and the family that guards it."
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(c["id"])
	s["date"] = "2026-12-19"
	Campaigns.save_session(s)
	Campaigns.create_scene(c["id"], s["id"], "The Yawning Portal")
	Campaigns.create_scene(c["id"], s["id"])
	var c2 := Campaigns.create_campaign(Model.campaign()["name"])
	c2["status"] = "paused"
	Campaigns.save_campaign(c2)
	var p := Model.player()
	Campaigns.save_player(p)
	Campaigns.save_character(Model.character())
	App.navigate("dashboard", {})
	for i in 6:
		await get_tree().process_frame
