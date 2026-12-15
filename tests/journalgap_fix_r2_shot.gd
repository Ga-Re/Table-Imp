extends "res://tests/journalgap_shot.gd"
## Visual driver for wave 8 journalgap-fix round 2. Same seed as journal_shot.gd.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-journalgap-fix/r2-en- tools/shot.sh campaigns /tmp/dmc-shots-w8-journalgap-fix/r2-en-x.png 10 '{}' res://tests/journalgap_fix_r2_shot.gd
## Saves: 1 the Play-dock panel (340 px) with entries written by the REAL Play wiring for the round-2 cases
## (back on their feet → down again; an unlinked PC combatant + token logged once; a friendly NPC at 0 HP taken
## off the map died; a bounce that ends with the current state); 2 the HP events settings with the new texts,
## the death hint (normally a tooltip) shown below it.


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	var cid := str(d["c"]["id"])
	var sid2 := str(d["s2"]["id"])
	var camp := Campaigns.get_campaign(cid)
	var sera := Model.character("Sera")
	sera["hp"] = 30
	sera["hp_max"] = 30
	Campaigns.save_character(sera)
	var ids: Array = (camp.get("character_ids", []) as Array).duplicate()
	ids.append(str(sera["id"]))
	camp["character_ids"] = ids
	Campaigns.save_campaign(camp)
	var doc := Model.map("Sea cave", 1600, 1000)
	var berta := Model.token("Berta")
	berta["id"] = "r2shot-berta"
	berta["kind"] = "npc"
	berta["disposition"] = "friendly"
	berta["hp"] = 6
	berta["hp_max"] = 6
	berta["pos"] = [400, 500]
	doc["tokens"].append(berta)
	var item: Dictionary = Library.create_item("map", "Sea cave", {"doc": doc})
	var sc := Campaigns.create_scene(cid, sid2, "Sea cave")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	CampaignOps.start_scene(sc)   # Play: the session goes live
	await frames(8)
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	var ini: PlayInitiative = Play.initiative
	Play.add_party_to_initiative(false)    # party in the initiative first …
	await frames(2)
	Play.place_party(Vector2(600, 500))    # … tokens placed afterwards (not linked)
	await frames(2)
	var mira := PlayInitiative.combatant("Mira", "pc")
	mira["hp"] = 20
	mira["hp_max"] = 20
	ini.add(mira)
	await frames(2)
	SessionLog._clock_skew = 0.0
	ini.damage(str(mira["id"]), 25)           # down
	SessionLog._clock_skew += 30.0
	ini.heal(str(mira["id"]), 5)              # back on their feet
	SessionLog._clock_skew += 4.0
	ini.damage(str(mira["id"]), 9)            # down again 4 s later
	SessionLog._clock_skew += 40.0
	var sc_c := ini.find_by_character(str(sera["id"]))
	ini.damage(str(sc_c["id"]), 16)           # Sera bloodied — once, although combatant and token are separate
	Play.save_now()
	await frames(4)
	SessionLog._clock_skew += 40.0
	Play.token_add_hp("r2shot-berta", -6)     # friendly NPC down …
	SessionLog._clock_skew += 40.0
	Play.remove_token("r2shot-berta")         # … taken off the map: died
	await frames(2)
	SessionLog._clock_skew += 40.0
	for i in 4:                               # Sera bounces around half …
		ini.heal(str(sc_c["id"]), 2)
		SessionLog._clock_skew += 15.0
		ini.damage(str(sc_c["id"]), 2)
		SessionLog._clock_skew += 15.0
	ini.heal(str(sc_c["id"]), 2)              # … and ends above it
	SessionLog._clock_skew += SessionLog.HP_REPEAT_SECONDS
	SessionLog.hp_catch_up()                  # the window passed: the current state is logged
	SessionLog._clock_skew = 0.0
	SessionLog.flush()
	App.navigate("campaigns", {"campaign_id": cid, "session_id": sid2})
	await frames(10)
	view = _find_view(get_tree().root)
	var host := _host(340, 0)
	var p := SessionLogPanel.new()
	p.setup()
	host.add_child(UI.margin(p, 10))
	await snap("1_dock_r2", 20)
	host.queue_free()
	var host3 := _host(500, 600, Vector2(300, 40))
	var hp := JournalHpSettings.new()
	hp.setup(cid)
	var hint := UI.muted(tr("Death") + ": " + JournalHp.hint("death"), true)
	host3.add_child(UI.margin(UI.vbox([UI.h3(tr("HP events – %s") % str(d["c"]["name"])), hp, HSeparator.new(), hint], 12), 16))
	await snap("2_hp_settings_r2", 16)
	Play.stop()
	await frames(4)
