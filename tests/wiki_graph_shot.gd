extends "res://tests/remote_atlas_shot.gd"
## Visual driver (wiki stage 5): the graph in the wiki, neighbours under a page, a graph card in Play, "What we know" on a
## phone (headless Edge). C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/wiki_graph_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("wiki_graph_shot", true)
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
	var mk := func(kind: String, title: String, body: String = "") -> Dictionary: return Wiki.create_page(wid, kind, title, body)
	var region: Dictionary = mk.call("place", "Brebisch")
	var town: Dictionary = mk.call("place", "Grauenfels", "## Beschreibung\nEine Festungsstadt über der Fährstelle. Die [[Fährgilde]] kontrolliert den Fluss.\n\n" + Wiki.with_gm_text("", "Der Stadtrat ist bestechlich."))
	var inn: Dictionary = mk.call("place", "Zum Fährmann", "Gasthaus am Hafen.")
	var guild: Dictionary = mk.call("faction", "Fährgilde", "Alte Gilde der Fährleute. Sucht die [[Die verlorene Fährglocke]].")
	var cult: Dictionary = mk.call("faction", "Die Graue Hand")
	var bell: Dictionary = mk.call("quest", "Die verlorene Fährglocke")
	var ring: Dictionary = mk.call("item", "Siegelring des Fährmeisters")
	var god: Dictionary = mk.call("deity", "Ulmar, Herr der Ströme")
	Wiki.set_field(Notes.get_note(str(town["id"])), "category", "town")
	Wiki.set_field(Notes.get_note(str(town["id"])), "population", "2400")
	var mara := NpcStore.create("Mara Fährfrau", {"world_id": wid, "campaign_ids": [cid], "occupation": "Fährfrau", "species": "Mensch", "attitude": "friendly",
		"appearance": "Wettergegerbt, eine Hand aus Holz.", "secret": "Sie schmuggelt nachts.", "portrait_asset": world_picture()})
	var halm := NpcStore.create("Bruder Halm", {"world_id": wid, "campaign_ids": [cid], "occupation": "Mönch"})
	var witwe := NpcStore.create("Die Graue Witwe", {"world_id": wid, "campaign_ids": [cid], "occupation": "Hehlerin", "attitude": "hostile"})
	var pg := func(npc: Dictionary) -> Dictionary: return Notes.get_note(str(NpcStore.get_npc(str(npc["id"]))["page_id"]))
	var link := func(n: Dictionary, rel: String, to: Dictionary) -> void: Wiki.add_link(Notes.get_note(str(n["id"])), rel, str(to["id"]))
	link.call(town, "located_in", region)
	link.call(inn, "located_in", town)
	link.call(pg.call(mara), "lives_in", town)
	link.call(pg.call(mara), "member_of", guild)
	link.call(pg.call(halm), "lives_in", inn)
	link.call(pg.call(halm), "worships", god)
	link.call(pg.call(witwe), "member_of", cult)
	link.call(pg.call(witwe), "enemy", pg.call(mara))
	link.call(guild, "seat", town)
	link.call(bell, "giver", pg.call(mara))
	link.call(bell, "quest_place", town)
	link.call(bell, "reward", ring)
	link.call(cult, "enemy", guild)
	var mara_pid := str(pg.call(mara)["id"])
	for id: String in [str(town["id"]), str(region["id"]), mara_pid, str(guild["id"]), str(bell["id"])]:
		Wiki.set_known(cid, id, "known")
	Wiki.set_known(cid, str(cult["id"]), "rumour")
	App.navigate("wiki", {"world_id": wid})
	await get_tree().create_timer(0.6).timeout
	var view := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("wiki_view.gd"))[0] as Control
	view.call("set_graph", true)
	await get_tree().create_timer(3.0).timeout
	await snap("g1_graph")
	view.call("_set_view", cid)
	await get_tree().create_timer(2.5).timeout
	await snap("g2_graph_players")
	view.call("_set_view", "")
	App.navigate("wiki", {"page_id": mara_pid})
	await get_tree().create_timer(2.0).timeout
	await snap("g3_neighbours")
	if not OS.get_environment("GRAPH_ONLY").is_empty():
		return                                   # looks check: only the wiki pictures
	# Play: a graph card
	var doc := Model.map("Stadttor", 2000, 1200)
	var item := Library.create_item("map", "Stadttor", {"doc": doc})
	var s := Campaigns.create_session(cid, "Ankunft")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Am Stadttor")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	App.navigate("play", {"tab": "wiki"})
	await get_tree().create_timer(0.8).timeout
	WikiDiscover.clear()
	var pv := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("play_view.gd"))[0] as Control
	(pv.call("wiki_cards") as WikiCardHost).open_graph(mara_pid)
	await get_tree().create_timer(2.5).timeout
	await snap("g4_play_card")
	# a phone
	var ada := Model.character("Ada")
	Campaigns.save_character(ada)
	(a["character_ids"] as Array).append(ada["id"])
	Campaigns.save_campaign(a)
	Wiki.set_phones(cid, true)
	Remote.start("127.0.0.1", 8792)
	var url := Remote.base_url() + "#k=" + Remote.character_link(str(ada["id"])).get_slice("#k=", 1) + "&t=wiki"
	await web("g5_phone_list", url, 420, 860)
	await web("g6_phone_page", url, 420, 860, "3.0", "(async () => { openWiki('%s'); await new Promise((f) => setTimeout(f, 1500)); return 1; })()" % str(town["id"]))
	Remote.stop()
	Play.stop()
