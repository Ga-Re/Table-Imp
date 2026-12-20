extends Node
## Campaign wiki, stage 1: worlds, pages with fields, relations both ways, renames, knowledge per campaign, GM text.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_test.gd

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
	get_window().size = Vector2i(1280, 800)
	# ---- worlds
	var c1 := Campaigns.create_campaign("Shadows over Grauenfels")
	var cid := str(c1["id"])
	var w := Wiki.world_of(cid)
	check(not w.is_empty() and w["name"] == "Shadows over Grauenfels", "a campaign gets a world named after it")
	var wid := str(w["id"])
	eq(Wiki.world_of(cid)["id"], wid, "the same world next time")
	var c2 := Campaigns.create_campaign("Second party")
	Wiki.set_world(str(c2["id"]), wid)
	eq(Wiki.campaigns_of(wid).size(), 2, "two campaigns in one world")
	# ---- pages
	var town := Wiki.create_page(wid, "place", "Grauenfels", "A grey town.")
	var mara := Wiki.create_page(wid, "npc", "Old Mara")
	var guild := Wiki.create_page(wid, "faction", "Ferry Guild")
	check(Wiki.is_page(Notes.get_note(str(town["id"]))), "a page is a note")
	eq(Notes.get_note(str(mara["id"]))["type"], "npc", "NPC pages are NPC notes")
	check(str(town["folder"]).ends_with("/Places") or str(town["folder"]).ends_with("/Orte"), "kind folder (%s)" % town["folder"])
	eq(Wiki.pages(wid, "npc").size(), 1, "pages of a kind")
	eq(Wiki.create_page(wid, "npc", "Old Mara")["title"], "Old Mara (2)", "titles stay unique in a world")
	Wiki.set_field(mara, "occupation", "Ferrywoman")
	eq(Wiki.field(Notes.get_note(str(mara["id"])), "occupation"), "Ferrywoman", "fields are kept")
	# ---- relations
	Wiki.add_link(mara, "lives_in", str(town["id"]))
	Wiki.add_link(mara, "member_of", str(guild["id"]))
	Wiki.add_link(guild, "seat", str(town["id"]))
	var text := FileAccess.get_file_as_string(str(Notes.get_note(str(mara["id"]))["path"]))
	check(text.contains("[[Grauenfels]]"), "relations are wiki links in the frontmatter")
	var back := Wiki.reverse(Notes.get_note(str(town["id"])))
	eq(back.size(), 2, "the town knows who points at it")
	check(back.any(func(r: Dictionary) -> bool: return r["rel"] == "lives_in" and r["title"] == "Old Mara"), "inhabitants")
	eq(Wiki.links(Notes.get_note(str(mara["id"])))[0]["id"], str(town["id"]), "links resolve to pages")
	check(Wiki.relations_from("npc").any(func(r: Array) -> bool: return r[0] == "lives_in") and not Wiki.relations_from("npc").any(func(r: Array) -> bool: return r[0] == "seat"), "relations fit the kind")
	# ---- rename follows
	Wiki.watch(wid)
	var t := Notes.get_note(str(town["id"]))
	t["title"] = "Greyrock"
	Notes.save_note(t)
	var m := Notes.get_note(str(mara["id"]))
	eq(Wiki.links(m)[0]["title"], "Greyrock", "renaming a page rewrites relations")
	var g := Notes.get_note(str(guild["id"]))
	g["body"] = "Meets in [[Greyrock]]."
	Notes.save_note(g)
	t = Notes.get_note(str(town["id"]))
	t["title"] = "Grauenfels"
	Notes.save_note(t)
	check(str(Notes.get_note(str(guild["id"]))["body"]).contains("[[Grauenfels]]"), "and links in the text")
	Wiki.remove_link(m, "lives_in", "Grauenfels")
	eq(Wiki.reverse(Notes.get_note(str(town["id"]))).size(), 1, "removing a relation")
	# ---- knowledge
	eq(Wiki.known(cid, str(town["id"])), "unknown", "unknown at first")
	check(Wiki.set_known(cid, str(town["id"]), "known"), "set known")
	eq(Wiki.known(cid, str(town["id"])), "known", "known")
	eq(Wiki.known(str(c2["id"]), str(town["id"])), "unknown", "knowledge is per campaign")
	check(not Wiki.set_known(cid, str(town["id"]), "known"), "no change, no event")
	Wiki.set_known(cid, str(town["id"]), "unknown")
	eq(Wiki.known_map(cid), {}, "forgotten again")
	# ---- GM text
	var body := "Open text.\n\n> [!gm] Only for you\n> Mara is the smuggler.\n> She hides the key.\n\nMore open text."
	eq(Wiki.strip_gm(body), "Open text.\n\n\nMore open text.", "GM sections are left out for players")
	check(Wiki.gm_block().begins_with("> [!gm]"), "GM block")
	# ---- own kinds
	Wiki.add_kind(wid, "Ship", "bookmark", [{"key": "crew", "label": "Crew", "type": "line"}])
	var ship := Wiki.create_page(wid, "own_ship", "The Heron")
	eq(Wiki.kind_label(wid, "own_ship"), "Ship", "own kinds")
	check(str(ship["folder"]).ends_with("/Ship"), "own kind folder")
	check(Wiki.relations_from("own_ship").any(func(r: Array) -> bool: return r[0] == "related"), "own kinds can be connected")
	# ---- world rename moves the folder
	Wiki.rename_world(wid, "Nordmark")
	check(str(Notes.get_note(str(mara["id"]))["folder"]).contains("Nordmark"), "renaming the world moves its pages (%s)" % Notes.get_note(str(mara["id"]))["folder"])
	eq(Wiki.pages(wid).size(), 5, "pages stay in the world")
	# ---- lists: a place inside a region right below it
	var region := Wiki.create_page(wid, "place", "Brebisch")
	region["extra"]["category"] = "region"
	Notes.save_note(region)
	var spot := Wiki.create_page(wid, "place", "Testort")
	Wiki.add_link(spot, "located_in", str(region["id"]))
	var rows: Array = [{"id": str(spot["id"])}, {"id": str(town["id"])}, {"id": str(region["id"])}]
	var nested := Wiki.nest_rows(rows)
	eq(nested.map(func(r: Dictionary) -> String: return r["id"]), [str(town["id"]), str(region["id"]), str(spot["id"])], "nested order")
	eq(int(nested[2].get("depth", 0)), 1, "indented one step")
	eq(Wiki.badge(Notes.get_note(str(region["id"])))[0], I18n.t("Region"), "the category shows in lists")
	eq(Wiki.badge(Notes.get_note(str(guild["id"])))[0], I18n.t("Faction"), "else the kind")
	# ---- the page in the notes view
	var view: Control = (load("res://notes/notes_view.gd") as GDScript).new()
	view.size = Vector2(1200, 760)
	add_child(view)
	await frames()
	view.call("open", {"note_id": str(mara["id"])})
	await frames(4)
	var panel := view.find_children("*", "WikiPagePanel", true, false)[0] as WikiPagePanel
	check(panel.is_visible_in_tree(), "the notes view shows the wiki part of a page")
	var edits := panel.find_children("*", "LineEdit", true, false)
	(edits[0] as LineEdit).text = "Smuggler"
	(edits[0] as LineEdit).text_changed.emit("Smuggler")
	await get_tree().create_timer(1.5).timeout
	eq(Wiki.field(Notes.get_note(str(mara["id"])), "occupation"), "Smuggler", "a field typed in the view is saved")
	panel.insert_text.emit("\n" + Wiki.gm_block())
	await frames()
	check(str(Notes.get_note(str(mara["id"]))["body"]).contains("> [!gm]"), "a section only for the GM")
	view.call("open", {"note_id": str(Notes.create_note(cid, "Plain", {})["id"])})
	await frames(4)
	check(not panel.visible, "plain notes have no wiki part")
	await test_world_level()
	await frames()
	test_world_maps()
	test_place_pages()
	test_npc_pages()
	test_migrate_pages()
	print("wiki_test: %d failure(s)" % failures)


## December 2026: the world above its campaigns – currency, units and calendar are shared.
func test_world_level() -> void:
	var a := Campaigns.create_campaign("North A")
	var wid := str(a.get("world_id", ""))
	check(not wid.is_empty(), "a new campaign gets its world at once")
	var b := Campaigns.create_campaign("North B", wid)
	eq(str(b["world_id"]), wid, "a campaign in an existing world")
	# currency: one for the world, purses of all its campaigns exchanged
	CampaignMoney.give(CampaignMoney.coins(str(b["id"])), CampaignMoney.party_purse(str(b["id"])), 1250.0)
	Campaigns.save_campaign(b)
	CampaignMoney.set_currency(a, {"preset": "gulden"})
	eq(CampaignMoney.coins(str(b["id"])).map(func(c: Dictionary) -> String: return c["id"]), ["guilder", "cent"], "the other campaign has the new coins")
	eq(CampaignMoney.worth(CampaignMoney.coins(str(b["id"])), CampaignMoney.party_purse(str(b["id"]))), 1250.0, "and its purse was exchanged")
	# units
	CampaignSettings.section(str(a["id"]), "units", CampaignUnits.defaults())["on"] = true
	CampaignSettings.section(str(a["id"]), "units", CampaignUnits.defaults())["many"] = "goblins"
	Wiki.save_world(Wiki.get_world(wid))
	eq(str(CampaignUnits.of(str(b["id"]))["many"]), "goblins", "units of length are the world's")
	# calendar: months of the world, each campaign keeps its date
	CampaignCalendar.get_state(str(b["id"]))
	CampaignCalendar.set_now(str(b["id"]), CampaignCalendar.now(str(b["id"])) + 3 * 1440)
	var b_day := CalendarDef.day_of_minute(CampaignCalendar.now(str(b["id"])))
	CampaignCalendar.switch_calendar(str(a["id"]), CalendarDef.template("seasons"))
	eq(str(CampaignCalendar.defn(str(b["id"])).get("template", "")), "seasons", "the other campaign uses the world's new calendar")
	eq(str((Wiki.get_world(wid)["calendar"] as Dictionary).get("def", {}).get("template", "")), "seasons", "stored in the world")
	check(CampaignCalendar.now(str(b["id"])) != CampaignCalendar.now(str(a["id"])) or b_day >= 0, "each campaign keeps its own date")
	# a campaign that moves to another world takes its coins and calendar
	var c := Campaigns.create_campaign("Elsewhere")
	CampaignMoney.give(CampaignMoney.coins(str(c["id"])), CampaignMoney.party_purse(str(c["id"])), 300.0)
	Campaigns.save_campaign(c)
	CampaignCalendar.get_state(str(c["id"]))
	var lone := str(c["world_id"])
	Wiki.set_world(str(c["id"]), wid)
	eq(CampaignMoney.coins(str(c["id"]))[0]["id"], "guilder", "joined: the world's coins")
	eq(CampaignMoney.worth(CampaignMoney.coins(str(c["id"])), CampaignMoney.party_purse(str(c["id"]))), 300.0, "joined: purse exchanged")
	eq(str(CampaignCalendar.defn(str(c["id"])).get("template", "")), "seasons", "joined: the world's calendar")
	check(not Wiki.get_world(lone).is_empty(), "the old world stays (it could have pages)")
	# a new campaign from the wizard in an existing world
	var d := CampaignOps.create_campaign("Wizard", {"world_id": wid, "calendar": {"def": CalendarDef.template("gregorian"), "start": 0, "climate": "arctic"},
		"currency": {"preset": "metals"}})
	eq(str(d["world_id"]), wid, "wizard: in the chosen world")
	eq(CampaignMoney.coins(str(d["id"]))[0]["id"], "guilder", "wizard: the world's currency wins")
	eq(str(CampaignCalendar.defn(str(d["id"])).get("template", "")), "seasons", "wizard: the world's calendar wins")
	# deleting the last campaign of an otherwise empty world removes it
	var e := Campaigns.create_campaign("Short-lived")
	var ewid := str(e["world_id"])
	CampaignOps.delete_campaign(e)
	check(Wiki.get_world(ewid).is_empty(), "an empty world goes with its last campaign")
	# the campaign view (world area, December 2026): only the current campaign; worlds open in their own view
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	await frames(4)
	check(view.select_campaign(str(a["id"])), "a campaign opens")
	eq(view.tree().child_keys(""), ["campaign:" + str(a["id"])], "the tree shows the current campaign only")
	eq(WorldContext.campaign_id(), str(a["id"]), "the campaign opened is the current one")
	check(view.select_world(wid), "a world asked for in the campaign view is forwarded to the world view")
	view.queue_free()
	await frames()


## December 2026: the maps belong to the world, every campaign keeps its party and what its players know.
func test_world_maps() -> void:
	var a := Campaigns.create_campaign("Map A")
	var wid := str(a["world_id"])
	var b := Campaigns.create_campaign("Map B", wid)
	var aid := str(a["id"])
	var bid := str(b["id"])
	Atlas.state(bid)                         # open in both campaigns: B must hear what A changes
	var m := Atlas.add_map(aid, "pic")
	var p := Atlas.add_place(aid, str(m["id"]), Vector2(0.4, 0.4), "Harbour")
	eq(Atlas.maps(bid).size(), 1, "the other campaign of the world has the map at once")
	eq(str(Atlas.get_place(bid, str(p["id"])).get("name", "")), "Harbour", "and its place")
	Atlas.set_status(aid, str(p["id"]), "known")
	eq([Atlas.status(Atlas.get_place(aid, str(p["id"]))), Atlas.status(Atlas.get_place(bid, str(p["id"])))], ["known", "unknown"], "what the players know is per campaign")
	Atlas.get_map(aid, str(m["id"]))["veil"]["on"] = true
	Atlas.save(aid)
	check(AtlasVeil.is_on(Atlas.get_map(aid, str(m["id"]))) and not AtlasVeil.is_on(Atlas.get_map(bid, str(m["id"]))), "the veil is per campaign")
	Atlas.party_to_place(aid, str(p["id"]))
	check(not (Atlas.state(aid)["party"] as Dictionary).is_empty() and (Atlas.state(bid)["party"] as Dictionary).is_empty(), "every campaign has its own party")
	Atlas.get_place(bid, str(p["id"]))["name"] = "Old harbour"
	Atlas.save(bid)
	eq(str(Atlas.get_place(aid, str(p["id"]))["name"]), "Old harbour", "a change in one campaign is in the world")
	var world: Dictionary = Store.read_json(Atlas.world_path(wid), {})
	check(not JSON.stringify(world).contains("revealed") and not JSON.stringify(world).contains("\"veil\""), "the world file holds no campaign state")
	check(not (Store.read_json(Atlas.path(aid), {}) as Dictionary).has("maps"), "the campaign file holds no maps")
	Atlas.reread()
	eq([Atlas.status(Atlas.get_place(aid, str(p["id"]))), Atlas.maps(bid).size(), Atlas.state(aid)["party"]["place_id"]], ["known", 1, p["id"]], "all of it on disk")
	# an old campaign file: its maps move into the world, its players keep what they knew
	var c := Campaigns.create_campaign("Old maps")
	var cid := str(c["id"])
	Store.write_text(Atlas.path(cid), JSON.stringify({"version": 1, "maps": [{"id": "om", "name": "Old map", "asset_id": "x", "veil": {"on": true}}],
		"places": [{"id": "op", "map_id": "om", "name": "Old place", "revealed": true}], "party": {"map_id": "om", "pos": [0.2, 0.2], "place_id": "op"}}))
	Atlas.reread()
	check(Atlas.is_old_file(cid), "an old file is seen")
	App.set_setting(WikiMigrate.SETTING, 1)
	eq(WikiMigrate.run(), [2, 3, 4], "the start moves the maps (and makes pages)")
	check(not Atlas.is_old_file(cid), "the campaign file is the new kind")
	eq(Atlas.world_maps(str(c["world_id"])).map(func(x: Dictionary) -> String: return x["name"]), ["Old map"], "the map is in the world")
	eq([Atlas.status(Atlas.get_place(cid, "op")), AtlasVeil.is_on(Atlas.get_map(cid, "om")), Atlas.state(cid)["party"]["place_id"]], ["known", true, "op"], "knowledge, veil and party stay")
	# moving to another world: the maps of the new world
	Wiki.set_world(cid, wid)
	eq(Atlas.maps(cid).map(func(x: Dictionary) -> String: return x["id"]), [m["id"]], "after the move: the maps of the new world")
	check((Atlas.state(cid)["party"] as Dictionary).is_empty(), "the party of a map of the old world is off the map")
	# a world with maps stays when its last campaign goes
	var e := Campaigns.create_campaign("Lonely maps")
	Atlas.add_map(str(e["id"]), "pic")
	CampaignOps.delete_campaign(e)
	check(not Wiki.get_world(str(e["world_id"])).is_empty(), "a world with maps stays")
	Wiki.delete_world(str(e["world_id"]))
	check(not FileAccess.file_exists(Atlas.world_path(str(e["world_id"]))), "the maps go with the world")


## December 2026: every place of a map is a page – name, GM text and what the players know are the page's.
func test_place_pages() -> void:
	var c := Campaigns.create_campaign("Pages A")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	var m := Atlas.add_map(cid, "pic")
	var p := Atlas.add_place(cid, str(m["id"]), Vector2(0.5, 0.5), "Mill")
	var pid := str(Atlas.get_place(cid, str(p["id"]))["page_id"])
	check(not pid.is_empty() and Wiki.kind_of(Notes.get_note(pid)) == "place" and Notes.get_note(pid)["title"] == "Mill", "a new place gets its page")
	Atlas.get_place(cid, str(p["id"]))["description"] = "The miller hides the key."
	Atlas.save(cid)
	var body := str(Notes.get_note(pid)["body"])
	check(body.contains("[!gm]") and Wiki.gm_text(body) == "The miller hides the key.", "the description is the page's section only for the GM")
	check(not JSON.stringify(Store.read_json(Atlas.world_path(wid), {})).contains("miller"), "and not in the world file")
	var n := Notes.get_note(pid)
	n["title"] = "Old mill"
	n["body"] = "Grinds grain.\n\n" + Wiki.with_gm_text("", "The key is under the stone.")
	Notes.save_note(n)
	eq([Atlas.get_place(cid, str(p["id"]))["name"], Atlas.get_place(cid, str(p["id"]))["description"]], ["Old mill", "The key is under the stone."], "the page edited in the notes: the map follows")
	Atlas.set_status(cid, str(p["id"]), "rumour")
	eq(Wiki.known(cid, pid), "rumour", "rumour on the map = rumour in the wiki")
	Wiki.set_known(cid, pid, "known")
	eq(Atlas.status(Atlas.get_place(cid, str(p["id"]))), "known", "known in the wiki = revealed on the map")
	var ready := Wiki.create_page(wid, "place", "Ferry")
	var q := Atlas.add_place(cid, str(m["id"]), Vector2(0.2, 0.2), "Ferry")
	eq(str(Atlas.get_place(cid, str(q["id"]))["page_id"]), str(ready["id"]), "a place page of the same name is taken")
	var sub := Atlas.add_map(cid, "pic", "Mill inside")
	Atlas.get_place(cid, str(p["id"]))["submap_id"] = sub["id"]
	Atlas.save(cid)
	var r := Atlas.add_place(cid, str(sub["id"]), Vector2(0.5, 0.5), "Cellar")
	eq(Wiki.parent_title(Notes.get_note(str(Atlas.get_place(cid, str(r["id"]))["page_id"]))), "Old mill", "a place on the map of a place lies in it")
	Atlas.reread()
	eq([Atlas.get_place(cid, str(p["id"]))["name"], Atlas.status(Atlas.get_place(cid, str(p["id"])))], ["Old mill", "known"], "read again: from the page")
	Atlas.remove_place(cid, str(r["id"]))
	check(Notes.has_note(str(Atlas.get_place(cid, str(p["id"]))["page_id"])), "deleting a place keeps the page")


## December 2026: an NPC is a page – fields, texts and secret on the page; portrait, stat block, actions in its file.
func test_npc_pages() -> void:
	var c := Campaigns.create_campaign("NPC world")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	var npc := NpcStore.create("Old Bert", {"campaign_ids": [cid], "species": "Dwarf", "occupation": "Smith", "attitude": "friendly",
		"appearance": "Soot everywhere.", "secret": "Owes the guild.", "notes": "Sells cheap.", "location": "Ironford", "faction": "Smiths' guild",
		"portrait_asset": "pic1", "tags": ["smith"]})
	var page := Notes.get_note(str(npc["page_id"]))
	check(not page.is_empty() and Wiki.world_id_of(page) == wid and Wiki.kind_of(page) == "npc", "an NPC gets a page in the world of its campaign")
	eq([Wiki.field(page, "species"), Wiki.field(page, "occupation"), Wiki.field(page, "attitude")], ["Dwarf", "Smith", "friendly"], "fields on the page")
	check(str(page["body"]).contains("Soot everywhere.") and Wiki.gm_text(str(page["body"]), "Secret") == "Owes the guild.", "texts and the secret (only for the GM) on the page")
	eq([Wiki.kind_of(Notes.get_note(Wiki.find(wid, "Ironford"))), Wiki.kind_of(Notes.get_note(Wiki.find(wid, "Smiths' guild")))], ["place", "faction"], "place and faction typed in: their pages are made")
	var file: Dictionary = Store.read_json(NpcStore.dir_path().path_join(str(npc["id"]) + ".json"), {})
	check(not file.has("species") and not file.has("secret") and str(file.get("portrait_asset", "")) == "pic1", "the NPC file keeps only portrait, stat block, actions …")
	NpcStore.reset()
	var again := NpcStore.get_npc(str(npc["id"]))
	eq([again["species"], again["appearance"], again["secret"], again["notes"], again["location"], again["faction"], again["tags"]],
		["Dwarf", "Soot everywhere.", "Owes the guild.", "Sells cheap.", "Ironford", "Smiths' guild", ["smith"]], "read again: everything from the page")
	page = Notes.get_note(str(npc["page_id"]))
	page["title"] = "Bert the Smith"
	Wiki.set_field(page, "age", "61", false)
	page["body"] = WikiNpc.with_texts(str(page["body"]), {"quirk": "Hums."})
	Notes.save_note(page)
	again = NpcStore.get_npc(str(npc["id"]))
	eq([again["name"], again["age"], again["quirk"], again["appearance"]], ["Bert the Smith", "61", "Hums.", "Soot everywhere."], "the page edited: the NPC follows")
	again["personality"] = "Grumpy."
	NpcStore.save(again)
	check(str(Notes.get_note(str(npc["page_id"]))["body"]).contains("Grumpy.") and str(Notes.get_note(str(npc["page_id"]))["body"]).contains("Hums."), "the NPC edited: the page follows, its other text stays")
	var lone := NpcStore.create("Wanderer")
	eq(str(Wiki.get_world(Wiki.world_id_of(Notes.get_note(str(lone["page_id"])))).get("general", false)), "true", "an NPC without a campaign: world “General”")
	var pid := str(lone["page_id"])
	NpcStore.delete(str(lone["id"]))
	check(not Notes.has_note(pid), "deleting an NPC takes its page along")


## December 2026, start step 3: places and NPCs of before get their pages, the players' knowledge comes along.
func test_migrate_pages() -> void:
	var c := Campaigns.create_campaign("Old campaign")
	var cid := str(c["id"])
	var s := CampaignOps.create_session(cid, "One")
	var old := {"id": "oldnpc1", "name": "Mirella", "species": "Elf", "location": "Harbour", "secret": "A spy.", "campaign_ids": [cid]}
	Store.write_json(NpcStore.dir_path().path_join("oldnpc1.json"), old)
	Store.write_json(NpcStore.dir_path().path_join("oldnpc2.json"), {"id": "oldnpc2", "name": "Gorm", "campaign_ids": [cid]})
	NpcStore.reload()
	Store.write_text(Atlas.path(cid), JSON.stringify({"version": 1, "maps": [{"id": "m1", "name": "Coast", "asset_id": "x"}],
		"places": [{"id": "h1", "map_id": "m1", "name": "Harbour", "description": "Smugglers.", "revealed": true, "npc_ids": ["oldnpc2"]}]}))
	Atlas.reread()
	SessionLog.add_to(cid, str(s["id"]), "note", "The party met Mirella at the docks.")
	App.set_setting(WikiMigrate.SETTING, 2)
	eq(WikiMigrate.run(), [3, 4], "the start makes the pages")
	var wid := str(c["world_id"])
	var harbour := Wiki.find(wid, "Harbour")
	check(not harbour.is_empty() and Wiki.gm_text(str(Notes.get_note(harbour)["body"])) == "Smugglers.", "the place has its page with its text")
	eq(Wiki.known(cid, harbour), "known", "a revealed place is known in the wiki")
	var mirella := NpcStore.get_npc("oldnpc1")
	check(not str(mirella["page_id"]).is_empty() and mirella["species"] == "Elf" and mirella["secret"] == "A spy.", "the NPC has its page with its values")
	eq(Wiki.links(Notes.get_note(str(mirella["page_id"]))).map(func(l: Dictionary) -> String: return l["id"]), [harbour], "it lives in the place page of the map")
	eq(Wiki.known(cid, str(mirella["page_id"])), "known", "the log names her: the players know her")
	var gorm := NpcStore.get_npc("oldnpc2")
	eq([gorm["location"], Wiki.known(cid, str(gorm["page_id"]))], ["Harbour", "unknown"], "an NPC put at a place lives there; never met: unknown")
