extends Node
## Wiki stage 6: .timp packages – build (dependencies, pictures), read safely, import with new ids and remapped
## references, "already there" (skip / copy), provenance, the list of installed packages, the dialogs.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/packages_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Pack source")
	var cid := str(c["id"])
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color.DARK_GREEN)
	var png := App.cache_dir("pack_test").path_join("goblin face.png")
	img.save_png(png)
	var pic := Library.import_file(png)
	check(not pic.is_empty(), "a picture in the library")
	var doc := Model.creature("Bog Goblin")
	doc["cr"] = "1/2"
	doc["portrait_asset"] = str(pic["id"])
	var mon := Library.create_item("creature", "Bog Goblin", {"doc": doc})
	var npc := NpcStore.create("Mara", {"campaign_ids": [cid], "occupation": "Ferrywoman", "secret": "Smuggles salt.", "portrait_asset": str(pic["id"])})
	var n := NpcStore.get_npc(str(npc["id"]))
	n["statblock"] = {"ref": "lib:" + str(mon["id"]), "name": "Bog Goblin"}
	var quest := NpcActions.blank("quest")
	quest["title"] = "Find the bell"
	var place := NpcActions.blank("place")
	n["actions"] = [quest, place]
	NpcStore.save(n)
	var ch := Model.character("Ada")
	ch["player_id"] = "someone"
	ch["purses"] = {cid: {"gp": 12}}
	ch["portrait_asset"] = str(pic["id"])
	Campaigns.save_character(ch)
	var rt := GenTables.create("Weather", [{"weight": 2, "text": "Rain"}, {"weight": 1, "text": "Fog"}])
	var et := EncounterTables.create("Bog", "Marsh")
	var row := Model.encounter_table_row()
	row["enemies"] = [{"ref": "lib:" + str(mon["id"]), "name": "Bog Goblin", "qty": "1d4"}, {"ref": "cmp:srd:goblin", "name": "Goblin", "qty": "1"}]
	et["rows"] = [row]
	EncounterTables.save(et)
	var tr_e := AtlasMeet.prepare(cid, {"title": "Peddler", "mood": "friendly", "text": "A peddler with a mule.", "where": "region-id-123"})
	test_paths()
	# ---- build
	var path := App.cache_dir("pack_test").path_join("bog.timp")
	var picks := [["npcs", str(npc["id"])], ["characters", str(ch["id"])], ["roll_tables", str(rt["id"])], ["encounter_tables", str(et["id"])],
		["travel", "%s/%s" % [cid, tr_e["id"]]]]
	var b := Packages.build(path, {"title": "Bog pack", "author": "Tester", "version": "1.2", "license": {"spdx": "CC-BY-4.0"}, "attribution": "Art by me"}, picks)
	check(bool(b["ok"]) and FileAccess.file_exists(path), "a package is written (%s)" % b.get("error", ""))
	eq(int(b["entries"]), 6, "the NPC's own stat block came along")
	var r := DmcPack.read(path)
	check(bool(r["ok"]), "and read again")
	var m: Dictionary = r["manifest"]
	eq([m["title"], m["author"], m["version"], m["license"]["spdx"]], ["Bog pack", "Tester", "1.2", "CC-BY-4.0"], "manifest")
	eq(int(m["counts"]["monsters"]), 1, "counts per area")
	check((r["files"] as Dictionary).keys().any(func(k: String) -> bool: return k.begins_with("media/")), "pictures inside")
	var npc_entry := DmcPack.json_of(r["files"], "npcs/%s.json" % str(npc["id"]))
	eq((npc_entry["data"]["actions"] as Array).map(func(a: Dictionary) -> String: return a["kind"]), ["quest"], "actions that point into this workspace stay here")
	var ch_entry := DmcPack.json_of(r["files"], "characters/%s.json" % str(ch["id"]))
	check(not JSON.stringify(ch_entry).contains("someone") and not JSON.stringify(ch_entry).contains("\"gp\""), "a pregenerated character: no player, no money")
	var tr_entry := DmcPack.json_of(r["files"], "travel/%s-%s.json" % [cid, tr_e["id"]])
	eq(str(tr_entry.get("data", {}).get("where", "x")), "", "a region of this workspace is not taken along")
	# ---- import into another world and campaign
	var c2 := Campaigns.create_campaign("Pack target")
	var c2id := str(c2["id"])
	var w2 := str(c2["world_id"])
	var pre := Packages.inspect(path)
	check(bool(pre["ok"]) and (pre["entries"] as Array).size() == 6, "inspect")
	var res := Packages.install(pre, {"world_id": w2, "campaign_id": c2id})
	eq([int(res["made"]), int(res["skipped"]), int(res["failed"])], [6, 0, 0], "everything made")
	var made := {}
	for e: Dictionary in res["entries"]:
		made[str(e["area"])] = str(e["local"])
	check(made["monsters"] != str(mon["id"]), "new ids")
	var n2 := NpcStore.get_npc(made["npcs"])
	eq(str(n2["statblock"]["ref"]), "lib:" + made["monsters"], "the NPC's stat block points at the imported monster")
	eq(Wiki.world_id_of(Notes.get_note(str(n2["page_id"]))), w2, "its page in the chosen world")
	check((n2["campaign_ids"] as Array).has(c2id), "and the chosen campaign")
	eq(str(n2["package"]["id"]), str(m["id"]), "provenance")
	check(str(n2["secret"]) == "Smuggles salt.", "the text came along")
	eq((n2["actions"] as Array).size(), 1, "the portable action")
	var et2 := EncounterTables.get_table(made["encounter_tables"])
	eq((et2["rows"][0]["enemies"] as Array).map(func(e: Dictionary) -> String: return e["ref"]), ["lib:" + made["monsters"], "cmp:srd:goblin"], "encounter refs remapped")
	var ch2 := Campaigns.get_character(made["characters"])
	eq([str(ch2["player_id"]), (ch2["purses"] as Dictionary).size()], ["", 0], "a pregenerated character")
	check(not str(ch2["portrait_asset"]).is_empty(), "with its portrait")
	eq(str(AtlasMeet.get_one(c2id, made["travel"].get_slice("/", 1)).get("title", "")), "Peddler", "travel encounter in the chosen campaign")
	var mon2 := Library.get_item(made["monsters"])
	eq(str(mon2["source"]["author"]), "Tester", "library provenance: author")
	eq(GenTables.get_table(made["roll_tables"])["rows"].size(), 2, "roll table")
	# ---- again: already there
	var pre2 := Packages.inspect(path)
	check((pre2["entries"] as Array).all(func(e: Dictionary) -> bool: return not str(e["existing"]).is_empty()), "the second time: all already there")
	var npc_count := NpcStore.list().size()
	var res2 := Packages.install(pre2, {"world_id": w2, "campaign_id": c2id})
	eq([int(res2["made"]), int(res2["skipped"])], [0, 6], "skipped by default")
	eq(NpcStore.list().size(), npc_count, "nothing doubled")
	var npc_eid := ""
	for e: Dictionary in pre2["entries"]:
		if str(e["area"]) == "npcs":
			npc_eid = str(e["id"])
	var res3 := Packages.install(pre2, {"world_id": w2, "copy": {npc_eid: true}})
	eq(int(res3["made"]), 1, "a copy when asked")
	var n3 := NpcStore.get_npc(str((res3["entries"] as Array).filter(func(e: Dictionary) -> bool: return e["area"] == "npcs" and e["local"] != made["npcs"])[0]["local"]))
	eq(str(n3["statblock"]["ref"]), "lib:" + made["monsters"], "the copy points at the monster that was already there")
	var inst := Packages.installed()
	eq(inst.size(), 1, "one installed package")
	eq(str(inst[0]["title"]), "Bog pack", "listed with its title")
	# ---- a travel encounter without a campaign cannot be made
	var res4 := Packages.install(pre2, {"world_id": w2, "copy": {"%s-%s" % [cid, tr_e["id"]]: true}})
	eq(int(res4["failed"]), 1, "travel needs a campaign")
	test_bad()
	await test_dialogs(path, str(npc["id"]))
	print("packages_test: %d failure(s)" % failures)


func test_paths() -> void:
	check(DmcPack.safe_path("npcs/abc-123.json"), "a normal entry path")
	check(DmcPack.safe_path("media/goblin-1a2b.png"), "a media path")
	for bad: String in ["../evil.json", "npcs/../../x.json", "/etc/passwd", "evil/x.json", "npcs/sub/x.json", "media/.hidden", "C:/x.json", "npcs\\x.json"]:
		check(not DmcPack.safe_path(bad), "refused: " + bad)


func test_bad() -> void:
	var dir := App.cache_dir("pack_test")
	var junk := dir.path_join("junk.timp")
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_string("not a zip")
	f.close()
	check(not bool(DmcPack.read(junk)["ok"]), "not a zip")
	var nomf := dir.path_join("nomf.timp")
	var zp := ZIPPacker.new()
	zp.open(nomf)
	zp.start_file("npcs/a.json")
	zp.write_file("{}".to_utf8_buffer())
	zp.close_file()
	zp.close()
	check(str(DmcPack.read(nomf)["error"]).contains("manifest"), "no manifest")
	var newer := dir.path_join("newer.timp")
	DmcPack.write(newer, {"format": DmcPack.FORMAT, "format_version": 99, "entries": []}, {})
	check(str(DmcPack.read(newer)["error"]).contains("newer"), "made by a newer app")
	var evil := dir.path_join("evil.timp")
	DmcPack.write(evil, {"format": DmcPack.FORMAT, "format_version": 1, "entries": []}, {"../escape.txt": "x", "npcs/ok.json": "{}"})
	var r := DmcPack.read(evil)
	check(bool(r["ok"]) and not (r["files"] as Dictionary).has("../escape.txt") and (r["files"] as Dictionary).has("npcs/ok.json"), "unsafe paths are not read")


func test_dialogs(path: String, npc_id: String) -> void:
	var bd := PkgBuildDialog.new()
	bd._picked["npcs|" + npc_id] = true
	add_child(bd)
	bd._fill()
	await get_tree().process_frame
	eq(bd.picks(), [["npcs", npc_id]], "the build dialog keeps what was chosen")
	var ticked := 0
	var g := bd._tree.get_root().get_first_child()
	while g != null:
		var it := g.get_first_child()
		while it != null:
			if it.is_checked(0):
				ticked += 1
			it = it.get_next()
		g = g.get_next()
	eq(ticked, 1, "ticked in the list")
	bd.queue_free()
	var idl := PkgImportDialog.new()
	add_child(idl)
	idl.show_package(Packages.inspect(path))
	await get_tree().process_frame
	var ch := idl.choices()
	eq((ch["skip"] as Dictionary).size(), 0, "everything ticked")
	check(idl._target.visible, "NPCs ask for the world")
	var first: TreeItem = idl._rows()[0]
	first.set_checked(0, false)
	eq((idl.choices()["skip"] as Dictionary).size(), 1, "an unticked entry is skipped")
	idl._all_existing(true)
	check((idl.choices()["copy"] as Dictionary).size() >= 5, "copy all")
	idl.queue_free()
