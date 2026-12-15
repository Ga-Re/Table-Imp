extends Node
## Wiki stage 7: worlds, pages, world maps, battle maps (foreign pictures → rendered picture), adventures (a campaign with
## sessions, scenes, handouts, encounters, notes), calendars and designs in packages; import as a new campaign in a new
## world, the second import, pages merged into an existing world.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/packages_world_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func _png(name: String, c: Color) -> String:
	var img := Image.create(24, 24, false, Image.FORMAT_RGBA8)
	img.fill(c)
	var p := App.cache_dir("pkgw").path_join(name)
	img.save_png(p)
	return p


func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Shadows")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	Wiki.rename_world(wid, "Nordmark")
	Wiki.add_kind(wid, "Ship", "bookmark")
	var own := Library.import_file(_png("own.png", Color.RED))
	var foreign := Library.import_file(_png("bought.png", Color.BLUE))
	foreign["source"] = {"source_id": "shop", "author": "Some Studio", "license": ""}
	foreign["name"] = "Bought tree"
	Library.save_item(foreign)
	var free := Library.import_file(_png("free.png", Color.GREEN))
	free["source"] = {"source_id": "wiki", "license": "CC-BY-4.0"}
	Library.save_item(free)
	check(PkgWorld.shareable(str(own["id"])), "own pictures may go")
	check(not PkgWorld.shareable(str(foreign["id"])), "bought ones not")
	check(PkgWorld.shareable(str(free["id"])), "freely licensed ones may")
	check(PkgWorld.shareable(str(foreign["id"]), {str(foreign["id"]): true}), "the GM may decide otherwise")
	# world map with a place (its page), pages, an NPC
	var wm := Atlas.add_map(cid, str(own["id"]), "Nordmark map")
	var place := Atlas.add_place(cid, str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	var town := Notes.get_note(str(Atlas.get_place(cid, str(place["id"]))["page_id"]))
	town["body"] = "A grey town.\n\n" + Wiki.with_gm_text("", "The council takes bribes.")
	Notes.save_note(town)
	var att := Notes.add_attachment(town, _png("gate.png", Color.GRAY))
	town["body"] = str(town["body"]) + "\n\n![Gate](%s)" % att
	Notes.save_note(town)
	Wiki.set_image(town, _png("town.png", Color.YELLOW))
	var guild := Wiki.create_page(wid, "faction", "Ferry Guild", "Rows the river.")
	Wiki.add_link(guild, "seat", str(town["id"]))
	var ship := Wiki.create_page(wid, str(Wiki.kinds(wid).back()[0]), "The Grey Barge")
	var mon := Library.create_item("creature", "Bog Goblin", {"doc": Model.creature("Bog Goblin")})
	var npc := NpcStore.create("Mara", {"world_id": wid, "campaign_ids": [cid], "occupation": "Ferrywoman", "location": "Grauenfels"})
	var mara_page := Notes.get_note(str(NpcStore.get_npc(str(npc["id"]))["page_id"]))
	Wiki.add_link(mara_page, "member_of", str(guild["id"]))
	Wiki.set_known(cid, str(town["id"]), "known")
	# battle map: own picture, a bought tree, a wall, a painted mask
	var doc := Model.map("Gate", 1000, 800)
	(doc["images"] as Array).append(Model.map_image(str(own["id"])))
	(doc["objects"] as Array).append(Model.map_object(str(foreign["id"])))
	(doc["walls"] as Array).append({"id": "w1", "points": [[0, 0], [100, 0]]})
	var bm := Library.create_item("map", "Gate", {"doc": doc})
	var mask := _png("mask.png", Color.WHITE)
	var d2 := Library.load_doc(str(bm["id"]))
	d2["terrain"]["enabled"] = true
	d2["terrain"]["file"] = mask
	Library.save_doc(str(bm["id"]), d2)
	# the adventure: a session, a scene, handouts, an encounter, notes
	var s := Campaigns.create_session(cid, "Arrival")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "At the gate")
	var letter := Notes.create_note(cid, "Letter", {"type": "handout", "body": "Meet me at the ferry."})
	var lpic := Notes.add_attachment(letter, _png("seal.png", Color.BLACK))
	letter["body"] = str(letter["body"]) + "\n\n![Seal](%s)" % lpic
	Notes.save_note(letter)
	sc["map_id"] = str(bm["id"])
	sc["place_id"] = str(place["id"])
	sc["description"] = "Rain."
	sc["handouts"] = [{"id": "h1", "title": "Letter", "asset_id": "", "note_id": str(letter["id"]), "shown": true},
		{"id": "h2", "title": "Gate picture", "asset_id": str(own["id"]), "note_id": "", "shown": false}]
	var enc := Model.encounter_entry("Bog Goblin")
	enc["creature_id"] = str(mon["id"])
	sc["encounter"] = [enc]
	sc["status"] = "done"
	Campaigns.save_scene(sc)
	var prep := Notes.create_note(cid, "Prep", {"folder": "Plans", "session": str(s["id"]), "body": "Bring rain."})
	var cal := CalendarFiles.save_campaign(cid, "Test calendar")
	var look := _design()
	# ---- scan and build
	var picks := [["campaign", cid], ["calendars", str(cal["id"])], ["designs", look]]
	var scan := Packages.scan(picks)
	check((scan["foreign"] as Dictionary).has(str(foreign["id"])), "the bought tree is foreign")
	check((scan["foreign_maps"] as Dictionary).has(str(bm["id"])), "the map using it gets a rendered picture")
	var path := App.cache_dir("pkgw").path_join("adventure.timp")
	var render := Image.create(50, 40, false, Image.FORMAT_RGBA8)
	render.fill(Color.ORANGE)
	var b := Packages.build(path, {"title": "Shadows adventure", "author": "GM", "renders": {str(bm["id"]): render}}, picks)
	check(bool(b["ok"]), "an adventure package (%s)" % b.get("error", ""))
	var r := DmcPack.read(path)
	var areas := {}
	for e: Dictionary in r["manifest"]["entries"]:
		areas[str(e["area"])] = int(areas.get(str(e["area"]), 0)) + 1
	for a: String in ["campaign", "world", "pages", "npcs", "world_maps", "maps", "notes", "monsters", "calendars", "designs"]:
		check(areas.has(a), "the package holds " + a)
	check(not (r["files"] as Dictionary).keys().any(func(k: String) -> bool: return k.begins_with("media/") and k.contains(str(foreign["id"]).left(24))), "the bought tree is not inside")
	check((r["manifest"]["refs"] as Dictionary).size() == 1, "only its name")
	# ---- the recipient does not have the tree
	foreign["name"] = "Something else"
	Library.save_item(foreign)
	var looks_before := AppLooks.choices().size()
	var cals_before := CalendarFiles.ids().size()
	var camps_before := Campaigns.list_campaigns().size()
	var pre := Packages.inspect(path)
	var res := Packages.install(pre, {"world_id": "new"})
	eq(int(res["failed"]), 0, "everything made")
	eq(Campaigns.list_campaigns().size(), camps_before + 1, "a new campaign")
	var nc: Dictionary = Campaigns.list_campaigns().filter(func(x: Dictionary) -> bool: return x.get("package") is Dictionary)[0]
	var nwid := str(nc["world_id"])
	check(nwid != wid, "in a new world")
	eq(str(Wiki.get_world(nwid)["name"]), "Nordmark (2)", "named after the world, kept apart")
	check(Wiki.kinds(nwid).any(func(k: Array) -> bool: return str(k[1]) == "Ship"), "own kinds came along")
	var ntown := Notes.get_note(Wiki.find(nwid, "Grauenfels"))
	check(not ntown.is_empty() and Wiki.gm_text(str(ntown["body"])) == "The council takes bribes.", "a page with its part only for the GM")
	var refs := Notes.parse_image_refs(str(ntown["body"]))
	check(refs.size() == 1 and not Notes.resolve_attachment(ntown, str(refs[0]["path"])).is_empty(), "its picture in the text came along")
	check(not Wiki.image_path(ntown).is_empty() and FileAccess.file_exists(Wiki.image_path(ntown)), "and its own picture")
	var nguild := Notes.get_note(Wiki.find(nwid, "Ferry Guild"))
	eq(Wiki.links(nguild)[0]["id"], str(ntown["id"]), "connections between the pages")
	var nmara_id := Wiki.find(nwid, "Mara")
	var nmara := Notes.get_note(nmara_id)
	check(not str(Wiki.field(nmara, "dmc_npc")).is_empty() and NpcStore.get_npc(str(Wiki.field(nmara, "dmc_npc")))["occupation"] == "Ferrywoman", "the NPC with its page")
	check(Wiki.links(nmara).any(func(l: Dictionary) -> bool: return l["rel"] == "member_of" and l["id"] == str(nguild["id"])), "the NPC page keeps its other connections")
	eq(Wiki.pages(nwid).size(), Wiki.pages(wid).size(), "every page once")
	var nplaces := Atlas.world_places(nwid)
	check(nplaces.size() == 1 and str(nplaces[0]["page_id"]) == str(ntown["id"]), "the world map place points at the new page")
	eq(Atlas.world_maps(nwid).size(), 1, "the world map")
	eq(Wiki.known_map(str(nc["id"])).size(), 0, "fresh: the players know nothing")
	var ss := Campaigns.list_sessions(str(nc["id"]))
	eq(ss.size(), 1, "the session")
	var nsc: Dictionary = Campaigns.list_scenes(str(nc["id"]), str(ss[0]["id"]))[0]
	eq(str(nsc["status"]), "planned", "the scene starts unplayed")
	var nmap := Library.get_item(str(nsc["map_id"]))
	check(not nmap.is_empty() and str(nmap["id"]) != str(bm["id"]), "the scene's battle map came along")
	var ndoc := Library.load_doc(str(nmap["id"]))
	eq((ndoc["objects"] as Array).size(), 0, "the missing tree's map uses the finished picture")
	check((ndoc["images"] as Array).any(func(i: Dictionary) -> bool: return bool(i.get("background", false)) and str(i.get("fit", "")) == "stretch"), "as its background")
	eq((ndoc["walls"] as Array).size(), 1, "walls stay real")
	var tf := str(ndoc["terrain"]["file"])
	check(not tf.is_empty() and FileAccess.file_exists(tf if tf.is_absolute_path() else App.ws().path_join(tf)), "the painted mask came along")
	eq(str(nsc["place_id"]), str(nplaces[0]["id"]), "the scene plays at the new place")
	var hn := Notes.get_note(str((nsc["handouts"] as Array)[0]["note_id"]))
	check(not hn.is_empty() and str(hn["campaign"]) == str(nc["id"]), "the note handout points at the imported note")
	check(Notes.parse_image_refs(str(hn["body"])).size() == 1 and not Notes.resolve_attachment(hn, str(Notes.parse_image_refs(str(hn["body"]))[0]["path"])).is_empty(), "with its picture")
	eq(bool((nsc["handouts"] as Array)[0]["shown"]), false, "nothing shown yet")
	var ncr := str((nsc["encounter"] as Array)[0]["creature_id"])
	check(not ncr.is_empty() and ncr != str(mon["id"]) and str(Library.get_item(ncr).get("name", "")) == "Bog Goblin", "the encounter's monster came along")
	var nprep: Array = Notes.list_notes(str(nc["id"])).filter(func(n: Dictionary) -> bool: return n["title"] == "Prep")
	check(nprep.size() == 1 and str(nprep[0]["folder"]) == "Plans" and str(nprep[0]["session"]) == str(ss[0]["id"]), "notes with folder and session")
	eq(CalendarFiles.ids().size(), cals_before + 1, "the calendar file")
	eq(AppLooks.choices().size(), looks_before + 1, "the design (offered, not switched on)")
	check(prep.size() > 0, "")
	# ---- again: all there
	var pre2 := Packages.inspect(path)
	check((pre2["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e["area"]) in ["campaign", "world", "pages", "maps", "notes", "world_maps"]).all(func(e: Dictionary) -> bool: return not str(e["existing"]).is_empty()), "the second time: already there")
	var res2 := Packages.install(pre2, {"world_id": nwid})
	eq(Campaigns.list_campaigns().size(), camps_before + 1, "no second campaign")
	eq(Atlas.world_places(nwid).size(), 1, "no second place")
	check(int(res2["made"]) <= 2, "only designs and calendars have no 'already there' (%d)" % int(res2["made"]))
	# ---- pages merged into an existing world
	var path2 := App.cache_dir("pkgw").path_join("pages.timp")
	Packages.build(path2, {"title": "Some pages"}, [["pages", str(guild["id"])], ["pages", str(ship["id"])]])
	var other := Campaigns.create_campaign("Other")
	var owid := str(other["world_id"])
	Wiki.create_page(owid, "faction", "Ferry Guild", "Theirs.")
	Packages.install(Packages.inspect(path2), {"world_id": owid})
	eq(Wiki.pages(owid, "faction").size(), 1, "same title and kind: merged")
	eq(str(Notes.get_note(Wiki.find(owid, "Ferry Guild"))["body"]), "Theirs.", "the world's own page stays")
	check(not Wiki.find(owid, "The Grey Barge").is_empty(), "the other page is added")
	print("packages_world_test: %d failure(s)" % failures)


## An own design folder (a copy of the standard design).
func _design() -> String:
	var from := "res://ui/designs/standard"
	var to := AppLooks.dir().path_join("mytest")
	Store.ensure_dir(to)
	for f in DirAccess.get_files_at(from):
		if f.get_extension() in ["json", "svg"]:
			var bytes := FileAccess.get_file_as_bytes(from.path_join(f))
			if f == "design.json":
				var d: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
				d["name"] = "My test design"
				bytes = JSON.stringify(d).to_utf8_buffer()
			Store.write_bytes(to.path_join(f), bytes)
	return "folder:mytest"
