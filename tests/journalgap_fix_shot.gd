extends "res://tests/journalgap_shot.gd"
## Visual driver for wave 8 journalgap-fix. Same seed as journal_shot.gd.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-journalgap-fix/en- tools/shot.sh campaigns /tmp/dmc-shots-w8-journalgap-fix/en-x.png 10 '{}' res://tests/journalgap_fix_shot.gd
## Saves: 1 Play-dock panel (340 px) with HP entries written by the REAL Play wiring (initiative damage / heals →
## the journal's HP watcher), long rows wrapped; 2 the same dock after an app restart (paused session still shown,
## End session at hand); 3 HP events settings (new texts).


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	var cid := str(d["c"]["id"])
	var sid2 := str(d["s2"]["id"])
	var sc := Campaigns.create_scene(cid, sid2, "Lighthouse stairs")
	CampaignOps.start_scene(sc)   # Play: the session goes live
	await frames(8)
	var ini: PlayInitiative = Play.initiative
	var mira := PlayInitiative.combatant("Mira", "pc")
	mira["hp"] = 27
	mira["hp_max"] = 27
	var brom := PlayInitiative.combatant("Brom", "pc")
	brom["hp"] = 9
	brom["hp_max"] = 31
	var sah := PlayInitiative.combatant("Sahuagin", "monster")
	sah["hp"] = 22
	sah["hp_max"] = 22
	for c: Dictionary in [mira, brom, sah]:
		ini.add(c)
	SessionLog._clock_skew = 0.0
	ini.damage(str(sah["id"]), 13)
	SessionLog._clock_skew += 40.0
	ini.damage(str(mira["id"]), 15)
	SessionLog._clock_skew += 40.0
	ini.damage(str(mira["id"]), 7)
	SessionLog._clock_skew += 40.0
	ini.damage(str(brom["id"]), 9)
	SessionLog._clock_skew += 6.0
	ini.heal(str(brom["id"]), 8)   # Healing Word right after the knock-out: kept (review finding 5)
	SessionLog._clock_skew = 0.0
	SessionLog.flush()
	App.navigate("campaigns", {"campaign_id": cid, "session_id": sid2})
	await frames(10)
	view = _find_view(get_tree().root)
	var host := _host(340, 0)
	var p := SessionLogPanel.new()
	p.setup()
	host.add_child(UI.margin(p, 10))
	await snap("1_dock_hp_play", 20)
	host.queue_free()
	# the evening ends without "End session": Play stops, the app is closed and opened again
	Play.stop()
	await frames(4)
	SessionLog.flush()
	Campaigns.reload()
	SessionLog._on_workspace_changed()
	await frames(4)
	var host2 := _host(340, 0)
	var p2 := SessionLogPanel.new()
	p2.setup()
	host2.add_child(UI.margin(p2, 10))
	await snap("2_dock_after_restart", 20)
	host2.queue_free()
	var host3 := _host(500, 520, Vector2(300, 70))
	var hp := JournalHpSettings.new()
	hp.setup(cid)
	host3.add_child(UI.margin(UI.vbox([UI.h3(tr("HP events – %s") % str(d["c"]["name"])), hp], 12), 16))
	await snap("3_hp_settings", 16)
