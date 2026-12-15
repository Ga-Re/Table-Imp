extends Node
## Visual driver (units, currency, house rules): C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/campaign_c3_shot.gd

var out := OS.get_environment("C1_OUT")


func snap(name: String, vp: Viewport = null) -> void:
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	(vp if vp != null else get_viewport()).get_texture().get_image().save_png(out.path_join(name + ".png"))


func run() -> void:
	App.set_language(OS.get_environment("TT_LANG") if not OS.get_environment("TT_LANG").is_empty() else "en")
	App.set_continuous("c3_shot", true)
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var c := Campaigns.get_campaign(cid)
	App.navigate("campaigns", {"campaign_id": cid})
	await get_tree().create_timer(0.4).timeout
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	view.new_campaign()
	var w: CampaignWizard = get_tree().root.find_children("*", "CampaignWizard", true, false)[0]
	w._name.text = "Test"
	w._name.text_changed.emit("Test")
	w.go(2)
	(w._pages[2].find_children("*", "CheckBox", true, false)[0] as CheckBox).button_pressed = true
	var preset: OptionButton = w.find_child("CurrencyPreset", true, false)
	UI.option_select(preset, "custom")
	preset.item_selected.emit(preset.selected)
	await snap("w_units", w.get_window())
	w.go(3)
	await snap("w_rules", w.get_window())
	w._close()
	c["settings"]["units"] = {"on": true, "count": 0.5, "one": "Goblin", "many": "Goblins", "tv_measure": true, "show": {"map": {"gm": "both", "players": "own"}}}
	c["settings"]["rules"] = {"on": {"ammo": true, "rations": true, "flanking": true, "potion_bonus": true}, "own": ["Pizza mitbringen gibt Inspiration"]}
	CampaignMoney.set_currency(c, {"preset": "gulden", "coins": []})
	CampaignMoney.give(CampaignMoney.coins(cid), CampaignMoney.party_purse(cid), 12345)
	Campaigns.save_campaign(c)
	view.open({"campaign_id": cid, "tab": "settings"})
	await snap("settings")
	view.open({"campaign_id": cid, "tab": "party"})
	await snap("party")
	var ch: Dictionary = Campaigns.characters_of_campaign(cid)[0]
	App.navigate("people", {"character_id": str(ch["id"])})
	await get_tree().create_timer(0.4).timeout
	var pe: Array = get_tree().root.find_children("*", "PurseEditor", true, false).filter(func(n: Node) -> bool: return (n as Control).is_visible_in_tree())
	if not pe.is_empty():
		var n: Node = pe[0]
		while n != null and not (n is ScrollContainer):
			n = n.get_parent()
		(n as ScrollContainer).scroll_vertical += int((pe[0] as Control).global_position.y - (n as Control).global_position.y - 200)
	await snap("sheet")
	Play.start_scene(sc)
	App.navigate("play", {"tab": "scene"})
	await get_tree().create_timer(0.8).timeout
	var v := Play.get_view()
	var at := v.snap(v.get_center() - Vector2(0, 200), "half")
	var cell := v.get_cell_px()
	for i in 3:
		var t := Model.token(["Held", "Ork", "Heldin"][i])
		t["kind"] = ["npc", "monster", "npc"][i]
		t["disposition"] = ["friendly", "hostile", "friendly"][i]
		t["pos"] = Store.arr(at + Vector2(cell * i, 0))
		Play.add_token(t)
	Play.initiative.add({"name": "Ork", "init": 12})
	Play.open_player_preview(Vector2i(1280, 720))
	var pv: Control = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("play_view.gd"))[0]
	(pv.get("tools") as PlayTools).set_template("circle", at + Vector2(0, cell * 3), at + Vector2(cell * 3, cell * 3))
	await get_tree().create_timer(0.8).timeout
	await snap("play")
	await snap("tv", Play.window)
	Play.close_player_window()
