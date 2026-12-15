extends Node
## Reviewer driver (pipeline lens, WINDOWED): compendium monster -> library -> encounter -> play initiative + stat block.
const OUT := "/tmp/dmc-review-pipeline/"


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png(OUT + name)


func run() -> void:
	await Library.wait_idle()
	App.navigate("compendium", {"type": "monster"})
	await frames(30)
	await _shot("comp_view.png")
	var ge := Compendium.get_entry(str(Compendium.search("Goblin Warrior", ["monster"], 1)[0]["id"]))
	var item := Library.create_item("creature", str(ge["name"]), {"doc": Compendium.to_creature(ge)})
	var camp := Campaigns.create_campaign("C")
	var sess := Campaigns.create_session(str(camp["id"]), "S")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Ambush")
	var mitem := Library.create_item("map", "M", {"doc": Model.map("M", 2000, 2000)})
	sc["map_id"] = mitem["id"]
	var entry := EncounterMath.entry_from_creature(item, Library.load_doc(str(item["id"])))
	entry["count"] = 3
	(sc["encounter"] as Array).append(entry)
	Campaigns.save_scene(sc)
	App.set_setting("play_dock_tab", 0)
	Play.start_scene(sc)
	App.navigate("play")
	await frames(20)
	Play.spawn_entry(entry, true, true, Vector2.INF, false)
	await frames(10)
	var pv: Node = null
	for n in get_tree().root.find_children("*", "TabContainer", true, false):
		var tc := n as TabContainer
		for i in tc.get_tab_count():
			print("R: tab %d %s" % [i, tc.get_tab_title(i)])
			if tc.get_tab_title(i).to_lower().contains("init"):
				tc.current_tab = i
				pv = tc
	await frames(20)
	await _shot("comp_play_init.png")
	var c0: Dictionary = Play.initiative.combatants[0]
	PlayPanel.show_stat_block(pv, str(c0["name"]), PlayPanel.stat_block_md(str(c0["creature_id"]), str(c0["compendium_id"]), ""))
	await frames(20)
	await _shot("comp_play_statblock.png")
	print("R: DONE")
