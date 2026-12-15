extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 4): Play with the dock tab "Wiki", floating cards, a discovery question and ⌘K.
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/wiki_play_shot.gd


func run() -> void:
	App.set_language("de")
	App.set_continuous("wiki_play_shot", true)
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
	var wm := Atlas.add_map(cid, world_picture(), "Nordmark")
	var region := Atlas.add_place(cid, str(wm["id"]), Vector2(0.6, 0.4), "Brebisch")
	var city := Atlas.add_place(cid, str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	var city_pid := str(Atlas.get_place(cid, str(city["id"]))["page_id"])
	var region_pid := str(Atlas.get_place(cid, str(region["id"]))["page_id"])
	var cp := Notes.get_note(city_pid)
	Wiki.set_field(cp, "category", "town", false)
	Wiki.set_field(cp, "population", "2400", false)
	Wiki.add_link(cp, "located_in", region_pid, false)
	cp["body"] = "## Beschreibung\nEine Festungsstadt über der Fährstelle. Die Fährgilde kontrolliert den Fluss.\n\n" + Wiki.with_gm_text("", "Der Stadtrat ist bestechlich.")
	Notes.save_note(cp)
	var mara := NpcStore.create("Mara Fährfrau", {"campaign_ids": [cid], "occupation": "Fährfrau", "species": "Mensch", "age": "54",
		"attitude": "friendly", "location": "Grauenfels", "faction": "Fährgilde", "appearance": "Wettergegerbt, eine Hand aus Holz.",
		"secret": "Sie schmuggelt nachts.", "portrait_asset": world_picture()})
	var npc := NpcStore.get_npc(str(mara["id"]))
	var act := NpcActions.blank("quest")
	act["title"] = "Die verlorene Fährglocke"
	npc["actions"] = [act]
	NpcStore.save(npc)
	var quest := Wiki.new_page(wid, "quest", "Die verlorene Fährglocke")
	Wiki.set_field(quest, "status", "active")
	var doc := Model.map("Stadttor", 2000, 1200)
	var t := Model.token("Mara Fährfrau")
	t["kind"] = "npc"
	t["pos"] = Store.arr(Vector2(700, 600))
	t["id"] = "mara1"
	t["npc_id"] = str(mara["id"])
	doc["tokens"].append(t)
	var item := Library.create_item("map", "Stadttor", {"doc": doc})
	var s := Campaigns.create_session(cid, "Ankunft")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Am Stadttor")
	sc["map_id"] = str(item["id"])
	sc["place_id"] = str(city["id"])
	sc["description"] = "Regen. Die Fährgilde bewacht das Tor."
	Campaigns.save_scene(sc)
	Wiki.set_known(cid, str(npc["page_id"]), "known")
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(6)
	App.navigate("play", {"tab": "wiki"})
	await get_tree().create_timer(1.2).timeout
	await snap("p1_tab_question")
	var view := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("play_view.gd"))[0] as Control
	WikiCard.show_page(view, str(npc["page_id"]))
	WikiCard.show_page(view, city_pid)
	await get_tree().create_timer(1.0).timeout
	await snap("p2_cards")
	(view.call("wiki_cards") as WikiCardHost).close_all()
	var q: PlayWikiQuick = view.call("open_wiki_search")
	q._search.text = "f"
	q._fill()
	await get_tree().create_timer(0.8).timeout
	await snap("p3_quick", q)
	q.hide()
	Play.stop()


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
