extends Node
## Wiki stage 4: the wiki in Play – questions of the automatic discovery (scene at a place, NPC token seen, handout,
## NPC action), the dock tab "Wiki", floating cards (TV handout, log note), ⌘K over wiki and compendium, token menu.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_play_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1500, 900)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Wiki in Play")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	var f := App.cache_dir("wiki_play").path_join("world.png")
	Image.create(800, 400, false, Image.FORMAT_RGB8).save_png(f)
	var wm := Atlas.add_map(cid, str(Library.import_file(f).get("id", "")), "Nordmark")
	var region := Atlas.add_place(cid, str(wm["id"]), Vector2(0.6, 0.4), "Brebisch")
	var town := Atlas.add_place(cid, str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	var town_pid := str(Atlas.get_place(cid, str(town["id"]))["page_id"])
	var region_pid := str(Atlas.get_place(cid, str(region["id"]))["page_id"])
	Wiki.add_link(Notes.get_note(town_pid), "located_in", region_pid)
	var mara := NpcStore.create("Mara Ferrywoman", {"campaign_ids": [cid]})
	var mara_pid := str(NpcStore.get_npc(str(mara["id"]))["page_id"])
	var bell := Wiki.new_page(wid, "quest", "The lost bell")
	Wiki.set_field(bell, "status", "open")
	var guild := Wiki.create_page(wid, "faction", "Ferry Guild", "Rows across the river.\n\n" + Wiki.with_gm_text("", "Smuggles salt."))
	test_questions(cid, town_pid, region_pid)
	test_handout(cid, guild, bell)
	await test_play(cid, wid, town, town_pid, region_pid, mara, mara_pid, guild)
	print("wiki_play_test: %d failure(s)" % failures)


func test_questions(cid: String, town_pid: String, region_pid: String) -> void:
	WikiDiscover.clear()
	WikiDiscover.propose(cid, town_pid, "rumour", "test")
	WikiDiscover.propose(cid, town_pid, "known", "stronger")
	eq(WikiDiscover.pending().size(), 1, "one question per page")
	eq(str(WikiDiscover.pending()[0]["state"]), "known", "the stronger one wins")
	eq(Wiki.known(cid, town_pid), "unknown", "nothing changes without an answer")
	WikiDiscover.answer(str(WikiDiscover.pending()[0]["key"]), true)
	eq(Wiki.known(cid, town_pid), "known", "yes: the players know it")
	WikiDiscover.propose(cid, town_pid, "rumour", "weaker")
	eq(WikiDiscover.pending().size(), 0, "never downgraded, no question")
	WikiDiscover.propose(cid, region_pid, "rumour", "x")
	WikiDiscover.answer(str(WikiDiscover.pending()[0]["key"]), false)
	WikiDiscover.propose(cid, region_pid, "rumour", "x")
	eq(WikiDiscover.pending().size(), 0, "no: not asked again in this scene")
	eq(Wiki.known(cid, region_pid), "unknown", "no: unknown stays")
	WikiDiscover.clear()
	Wiki.set_known(cid, town_pid, "unknown")


func test_handout(cid: String, guild: Dictionary, bell: Dictionary) -> void:
	WikiDiscover.clear()
	WikiDiscover.handout_shown(cid, {"title": "Letter", "text": "Meet me at the Ferry Guild about the lost bell."})
	var states := {}
	for p: Dictionary in WikiDiscover.pending():
		states[str(p["page_id"])] = str(p["state"])
	eq(states.get(str(guild["id"]), ""), "rumour", "a handout naming a page: rumour")
	WikiDiscover.clear()
	WikiDiscover.handout_shown(cid, {"title": "Guild", "note_id": str(guild["id"])})
	eq(WikiDiscover.pending().map(func(p: Dictionary) -> String: return str(p["state"])), ["known"], "a page shown as a handout: known")
	WikiDiscover.clear()
	var h := WikiCard.handout_of(Notes.get_note(str(guild["id"])))
	check(str(h["text"]).contains("Rows across the river.") and not str(h["text"]).contains("Smuggles"), "a page on the TV has no GM parts")
	check(str(h["text"]).begins_with("# Ferry Guild"), "and its title")
	check(bell.size() > 0, "")


func test_play(cid: String, wid: String, town: Dictionary, town_pid: String, region_pid: String, mara: Dictionary, mara_pid: String, guild: Dictionary) -> void:
	var doc := Model.map("Gate", 2000, 1200)
	var t := Model.token("Mara Ferrywoman")
	t["kind"] = "npc"
	t["pos"] = Store.arr(Vector2(400, 400))
	t["id"] = "mara1"
	t["npc_id"] = str(mara["id"])
	t["hidden"] = true
	doc["tokens"].append(t)
	var item := Library.create_item("map", "Gate", {"doc": doc})
	var s := Campaigns.create_session(cid, "S1")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "At the gate")
	sc["map_id"] = str(item["id"])
	sc["place_id"] = str(town["id"])
	sc["description"] = "The Ferry Guild watches the gate."
	Campaigns.save_scene(sc)
	sc = Campaigns.find_scene(str(sc["id"]))
	var view: Control = (load("res://play/play_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	add_child(view)
	WikiDiscover.clear()
	Play.start_scene(sc)
	await frames(4)
	var asked := {}
	for p: Dictionary in WikiDiscover.pending():
		asked[str(p["page_id"])] = str(p["state"])
	eq(asked.get(town_pid, ""), "known", "scene at a place: asks for the place")
	eq(asked.get(region_pid, ""), "rumour", "and a rumour of the place around it")
	var bar := view.find_children("*", "PlayDiscoveryBar", true, false)[0] as PlayDiscoveryBar
	await frames(2)
	var yes: Array = bar.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == I18n.t("Yes"))
	check(not yes.is_empty(), "the questions show over the map")
	if not yes.is_empty():
		(yes[0] as Button).pressed.emit()
	await frames(2)
	eq(Wiki.known(cid, town_pid), "known", "Yes in Play")
	# NPC token seen
	var mv: MapView = Play.get_view()
	check(not mv.token_seen_by_players("mara1"), "a hidden token is not seen")
	Play.fog_reveal_all()
	Play.set_token_hidden("mara1", false)
	await frames(3)
	check(mv.token_seen_by_players("mara1"), "shown: the players see it")
	WikiDiscover.check_tokens(true)
	check(WikiDiscover.pending().any(func(p: Dictionary) -> bool: return str(p["page_id"]) == mara_pid and str(p["state"]) == "known"), "an NPC token seen: asks for the NPC")
	# NPC action
	WikiDiscover.clear()
	var npc := NpcStore.get_npc(str(mara["id"]))
	var a := NpcActions.blank("quest")
	a["title"] = "Find the bell"
	npc["actions"] = [a]
	NpcStore.save(npc)
	NpcActions.run(self, str(mara["id"]), str(a["id"]))
	check(WikiDiscover.pending().any(func(p: Dictionary) -> bool: return str(p["page_id"]) == mara_pid), "an NPC action: asks for the NPC")
	WikiDiscover.clear()
	# dock tab
	var panel := view.find_children("*", "PlayWikiPanel", true, false)[0] as PlayWikiPanel
	var ids := PlayWikiPanel.scene_pages(cid, sc).map(func(p: Dictionary) -> String: return str(p["id"]))
	check(ids.has(town_pid) and ids.has(region_pid) and ids.has(mara_pid) and ids.has(str(guild["id"])), "pages of the scene: place, around it, NPC token, named page")
	eq(ids[0], town_pid, "the scene's place first")
	panel.rebuild()
	check(panel.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.text == "The lost bell"), "open quests in the tab")
	# cards
	var host: WikiCardHost = view.call("wiki_cards")
	WikiCard.show_page(panel, mara_pid)
	await frames(3)
	eq(host.cards().size(), 1, "a page opens as a card over the map")
	WikiCard.show_page(panel, mara_pid)
	eq(host.cards().size(), 1, "the same page comes to the front")
	WikiCard.show_page(panel, town_pid)
	await frames(3)
	eq(host.cards().size(), 2, "several cards")
	var card := host.cards()[1] as WikiCard
	card.show_on_tv()
	eq(str(Play.current_handout().get("id", "")), "wiki:" + town_pid, "Show on the TV: a handout of the page")
	eq(Wiki.known(cid, town_pid), "known", "and the players know it")
	var reader := card.find_children("*", "WikiReader", true, false)[0] as WikiReader
	check(reader.compact and reader.known_cid == cid, "a compact page with the running campaign's knowledge")
	WikiCard.show_link(panel, AppLinks.href("cmp", "nothing:here"))
	await frames(2)
	eq(host.cards().size(), 3, "a compendium entry as a card")
	host.close_all()
	await frames(2)
	eq(host.cards().size(), 0, "closed")
	# ⌘K
	var q: PlayWikiQuick = view.call("open_wiki_search")
	await frames(2)
	q._search.text = "grau"
	q._fill()
	var texts: Array = []
	for i in q._list.item_count:
		texts.append(q._list.get_item_text(i))
	check(texts.any(func(x: String) -> bool: return x.begins_with("Grauenfels")), "⌘K finds a page (%s)" % str(texts))
	q._take(0)
	await frames(3)
	eq(host.cards().size(), 1, "Enter opens it as a card")
	Play.stop()
	await frames(2)
	view.queue_free()
	check(wid != "", "")
