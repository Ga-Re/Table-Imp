extends Node
## Obsidian target: what a page gets in the vault and loses again when read (ObsidianMd), the vault setup with
## backups (ObsidianVault), and a full sync with an NPC changed, copied and made from the template in the vault.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_obsidian_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 500), JSON.stringify(b).substr(0, 500)])


func _f(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func sync(t: Dictionary) -> Dictionary:
	NotesSync.sync_now(str(t["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	await _f(3)
	return res


func run() -> void:
	_test_md()
	_test_vault()
	await _test_sync()
	_test_migrations()
	print("sync_obsidian_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _test_md() -> void:
	var note := "---\ndmc_id: abc\ntitle: Borin\ntags: [smith]\n---\n\n## Appearance\n\nBroad.\n"
	var d := {"classes": ["ti-page", "ti-npc"], "props": {"portrait": "[[_Table_Imp/Pictures/Borin.png]]", "statblock": "Guard"},
		"top": "> [!ti-infobox] NPC\n> | | |\n> |---|---|\n> | Occupation | Smith |", "section": "## Actions\n\n- Give quest: Hammer", "bottom": "> [!ti-statblock] Guard\n> **AC** 16"}
	var out := ObsidianMd.decorate(note, d)
	check(out.contains("cssclasses: [ti-page, ti-npc]") and out.contains("statblock: \"Guard\""), "frontmatter gets class and properties")
	check(out.find(ObsidianMd.mark("info")) < out.find("## Appearance") and out.find("## Appearance") < out.find(ObsidianMd.mark("actions")), "info box above, actions below the text")
	var back := ObsidianMd.undecorate(out)
	eq(SyncEngine.hash_text(str(back["text"])), SyncEngine.hash_text(note), "round trip gives the note again")
	eq(back["props"], {"portrait": "[[_Table_Imp/Pictures/Borin.png]]", "statblock": "Guard"}, "properties read back")
	eq(back["section"], "## Actions\n\n- Give quest: Hammer", "actions read back")
	check(bool(back["decorated"]), "decorated file is recognised")
	# Obsidian rewrote the properties (block list, no quotes), the user added an own class elsewhere
	var theirs := "---\ndmc_id: abc\ntitle: Borin\ncssclasses:\n  - ti-page\n  - ti-npc\nstatblock: Veteran\nportrait:\n---\nText\n"
	var u := ObsidianMd.undecorate(theirs)
	eq(u["text"], "---\ndmc_id: abc\ntitle: Borin\n---\nText\n", "block list of classes removed")
	eq(u["props"], {"statblock": "Veteran", "portrait": ""}, "plain and empty properties")
	var own := "---\ntitle: X\ncssclasses: [wide]\n---\nText\n"
	eq(ObsidianMd.undecorate(own)["text"], own, "the user's own classes stay")
	eq(ObsidianMd.decorate("No frontmatter", d), "No frontmatter", "a text without frontmatter is left alone")
	eq(ObsidianMd.undecorate(ObsidianMd.decorate("---\ntitle: E\n---\n", d))["text"].strip_edges(), "---\ntitle: E\n---", "empty body")
	eq(ObsidianMd.link_target("![[a/Borin.png|200]]"), "a/Borin.png", "link target")


func _test_vault() -> void:
	var vault := App.workspace.path_join("_vault_cfg")
	var cfg := vault.path_join(".obsidian")
	DirAccess.make_dir_recursive_absolute(cfg)
	FileAccess.open(cfg.path_join("appearance.json"), FileAccess.WRITE).store_string("{\"baseFontSize\": 16, \"enabledCssSnippets\": [\"mine\"]}")
	FileAccess.open(cfg.path_join("core-plugins.json"), FileAccess.WRITE).store_string("[\"file-explorer\", \"graph\"]")
	var world := Wiki.create_world("Cfg world")
	var worlds := [{"id": str(world["id"]), "name": "Cfg world", "kinds": Wiki.kinds(str(world["id"]))}]
	var setup := {"vault": vault, "path": vault.path_join("Table Imp"), "snippet": true, "templates": true, "npc": true}
	check(ObsidianVault.plan(setup).size() >= 4, "plan lists the changes")
	var res := ObsidianVault.apply(setup, {}, worlds)
	check(bool(res["ok"]), "apply works: %s" % str(res.get("error", "")))
	var ap: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(cfg.path_join("appearance.json")))
	eq(ap["enabledCssSnippets"], ["mine", "table-imp"], "snippet switched on, the user's stays")
	check(not FileAccess.get_file_as_string(cfg.path_join("appearance.json")).contains("16.0"), "numbers keep their form: %s" % FileAccess.get_file_as_string(cfg.path_join("appearance.json")))
	check(FileAccess.file_exists(cfg.path_join("snippets/table-imp.css")), "snippet written")
	eq(JSON.parse_string(FileAccess.get_file_as_string(cfg.path_join("core-plugins.json"))), ["file-explorer", "graph", "templates"], "templates plugin on")
	var tdir := str(res["setup"]["templates_dir"])
	eq(str(JSON.parse_string(FileAccess.get_file_as_string(cfg.path_join("templates.json")))["folder"]), tdir, "template folder set")
	var npc_t := FileAccess.get_file_as_string(vault.path_join(tdir).path_join(SyncLayout.clean(I18n.t("NPC##wiki")) + ".md"))
	check(npc_t.contains("dmc_kind: npc") and npc_t.contains("dmc_world: %s" % world["id"]) and npc_t.contains("{{title}}") and not npc_t.contains("dmc_id"), "NPC template: %s" % npc_t)
	check(DirAccess.dir_exists_absolute(str(res["backup"])) and FileAccess.file_exists(str(res["backup"]).path_join("appearance.json")), "backup of the changed settings")
	# a vault that already has a template folder keeps it; ours goes below
	var vault2 := App.workspace.path_join("_vault_cfg2")
	DirAccess.make_dir_recursive_absolute(vault2.path_join(".obsidian"))
	FileAccess.open(vault2.path_join(".obsidian/templates.json"), FileAccess.WRITE).store_string("{\"folder\": \"My templates\"}")
	var res2 := ObsidianVault.apply({"vault": vault2, "path": vault2.path_join("Table Imp"), "snippet": false, "templates": true}, {}, worlds)
	eq(str(res2["setup"]["templates_dir"]), "My templates/Table Imp", "own template folder is kept")
	eq(str(JSON.parse_string(FileAccess.get_file_as_string(vault2.path_join(".obsidian/templates.json")))["folder"]), "My templates", "its setting is untouched")
	check(not FileAccess.file_exists(vault2.path_join(".obsidian/core-plugins.json")) or (JSON.parse_string(FileAccess.get_file_as_string(vault2.path_join(".obsidian/core-plugins.json"))) as Array).has("file-explorer"), "a new plugin list keeps Obsidian's defaults")
	# switching both off takes them away again
	var res3 := ObsidianVault.apply({"vault": vault, "path": vault.path_join("Table Imp"), "snippet": false, "templates": false}, res["setup"], worlds)
	check(bool(res3["ok"]) and not FileAccess.file_exists(cfg.path_join("snippets/table-imp.css")), "snippet removed")
	eq((JSON.parse_string(FileAccess.get_file_as_string(cfg.path_join("appearance.json"))) as Dictionary)["enabledCssSnippets"], ["mine"], "snippet switched off")
	check(not DirAccess.dir_exists_absolute(vault.path_join(tdir)), "templates removed")


func _file(root: String, name: String) -> String:
	for p in Store.walk(root, PackedStringArray(["md"])):
		if p.get_file() == name and not p.contains(ObsidianProvider.SYS_DIR):
			return p
	return ""


func _test_sync() -> void:
	var npcs_before := NpcStore.count()
	var c := Campaigns.create_campaign("Grauenfels campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var town := Wiki.create_page(wid, "place", "Grauenfels", "## Description\n\nA grey town.\n")
	var guard := EnemyDB.create_custom("Test Guard")
	var veteran := EnemyDB.create_custom("Test Veteran")
	var quest := NpcActions.blank("quest")
	quest["title"] = "The lost hammer"
	quest["text"] = "Find it."
	var borin := NpcStore.create("Borin", {"world_id": wid, "campaign_ids": [cid], "occupation": "Smith", "location": "Grauenfels",
		"statblock": {"ref": ObsidianPages.monster_ref("Test Guard"), "name": "Test Guard"}, "actions": [quest]})
	check(not ObsidianPages.monster_ref("Test Guard").is_empty(), "own monster found by name")
	var vault := App.workspace.path_join("_vault")
	var root := vault.path_join("Table Imp")
	DirAccess.make_dir_recursive_absolute(root)
	var setup: Dictionary = ObsidianVault.apply({"vault": vault, "path": root, "snippet": true, "templates": true, "npc": true}, {}, ObsidianVault.worlds_for(cid))["setup"]
	var t := NotesSync.add_target("obsidian", "Obsidian", setup, {"campaign": cid})
	var res := await sync(t)
	check(bool(res["ok"]), "first sync: %s" % str(res.get("errors", [])))
	var bf := _file(root, "Borin.md")
	check(not bf.is_empty(), "NPC page in the vault")
	var raw := FileAccess.get_file_as_string(bf)
	check(raw.contains("cssclasses: [ti-page, ti-npc]") and raw.contains("statblock: \"Test Guard\""), "class and stat block property: %s" % raw.left(500))
	check(raw.contains("[!ti-infobox]") and raw.contains("[[Grauenfels]]") and raw.contains("Smith"), "info box with field and connection")
	check(raw.contains("[!ti-statblock] Test Guard"), "stat block to read")
	check(raw.contains("- %s: The lost hammer — Find it." % ObsidianPages.action_word("quest")), "actions as a list: %s" % raw.right(600))
	var tf := FileAccess.get_file_as_string(_file(root, "Grauenfels.md"))
	check(tf.contains("[[Borin]]"), "the place names its inhabitant: %s" % tf)
	var local := FileAccess.get_file_as_string(str(Notes.get_note(str(borin["page_id"]))["path"]))
	check(not local.contains("cssclasses") and not local.contains("table-imp:") and not local.contains("statblock:"), "the local note carries none of it")
	check(_file(root, SyncLayout.clean(I18n.t("NPC##wiki")) + ".md").is_empty() and Notes.list_notes("*").filter(func(n: Dictionary) -> bool: return str(n["title"]).contains("{{")).is_empty(), "templates are not notes")
	res = await sync(t)
	eq([int(res["pushed"]), int(res["pulled"]), int(res["adopted"]), int(res["conflicts"])], [0, 0, 0, 0], "second sync has nothing to do")
	eq(FileAccess.get_file_as_string(bf), raw, "file is stable")

	# ---- changed in Obsidian: another monster, one more action
	var edited := raw.replace("statblock: \"Test Guard\"", "statblock: test veteran")
	var act_end := edited.find(ObsidianMd.mark("actions", true))
	edited = edited.substr(0, act_end) + "- %s: Rope, 2 potions; 50 gp\n\n" % ObsidianPages.action_word("give") + edited.substr(act_end)
	FileAccess.open(bf, FileAccess.WRITE).store_string(edited)
	res = await sync(t)
	var b2 := NpcStore.get_npc(str(borin["id"]))
	eq(str(b2["statblock"]["ref"]), ObsidianPages.monster_ref("Test Veteran"), "stat block swapped by name")
	eq(NpcActions.of(b2).size(), 2, "action added")
	if NpcActions.of(b2).size() == 2:
		var g: Dictionary = NpcActions.of(b2)[1]
		eq([str(g["kind"]), str(g["items"]), float(g["gold"])], ["give", "Rope\n2 potions", 50.0], "give action read")
		eq(str(NpcActions.of(b2)[0]["id"]), str(quest["id"]), "the unchanged action is the same one")
	eq(int(res["pulled"]), 0, "no note text was pulled for it")
	raw = FileAccess.get_file_as_string(bf)
	check(raw.contains("[!ti-statblock] Test Veteran") and raw.contains("statblock: \"Test Veteran\""), "the page shows the new monster at once: %s" % raw.right(700))

	# ---- an unknown monster: said, nothing changed
	FileAccess.open(bf, FileAccess.WRITE).store_string(raw.replace("statblock: \"Test Veteran\"", "statblock: Nobody"))
	res = await sync(t)
	check((res["warnings"] as Array).any(func(w: String) -> bool: return w.contains("Nobody")), "unknown monster is reported: %s" % str(res["warnings"]))
	eq(str(NpcStore.get_npc(str(borin["id"]))["statblock"]["name"]), "Test Veteran", "stat block stays")
	res = await sync(t)
	raw = FileAccess.get_file_as_string(bf)
	check(raw.contains("statblock: \"Test Veteran\""), "the page shows the valid monster again")

	# ---- the page copied in Obsidian: a new NPC with the same extras
	var copy := raw.replace("title: Borin", "title: Dwalin")
	FileAccess.open(bf.get_base_dir().path_join("Dwalin.md"), FileAccess.WRITE).store_string(copy)
	res = await sync(t)
	var dwalin := {}
	for n: Dictionary in NpcStore.list():
		if str(n["name"]) == "Dwalin":
			dwalin = n
	check(not dwalin.is_empty(), "copied page made an NPC (%s)" % str(NpcStore.list().map(func(n: Dictionary) -> String: return str(n["name"]))))
	if not dwalin.is_empty():
		eq(str(dwalin["statblock"]["name"]), "Test Veteran", "copy has the stat block")
		eq(NpcActions.of(dwalin).size(), 2, "copy has the actions")
		check(str(dwalin["id"]) != str(borin["id"]) and str(dwalin["page_id"]) != str(borin["page_id"]), "copy is its own NPC with its own page")
		eq(str(dwalin["occupation"]), "Smith", "copy has the fields of the page")
	eq(str(NpcStore.get_npc(str(borin["id"]))["page_id"]), str(borin["page_id"]), "the original keeps its page")
	res = await sync(t)
	var df := FileAccess.get_file_as_string(_file(root, "Dwalin.md"))
	check(df.contains("[!ti-statblock] Test Veteran") and df.contains("cssclasses"), "the copy's page is decorated: %s" % df.left(400))

	# ---- a new note from the NPC template
	var tpl := FileAccess.get_file_as_string(vault.path_join(str(setup["templates_dir"])).path_join(SyncLayout.clean(I18n.t("NPC##wiki")) + ".md"))
	check(not tpl.is_empty(), "NPC template exists")
	FileAccess.open(bf.get_base_dir().path_join("Mira.md"), FileAccess.WRITE).store_string(tpl.replace("{{title}}", "Mira").replace("statblock:", "statblock: Test Guard").replace("occupation:", "occupation: Innkeeper"))
	res = await sync(t)
	var mira := {}
	for n: Dictionary in NpcStore.list():
		if str(n["name"]) == "Mira":
			mira = n
	check(not mira.is_empty(), "template page made an NPC")
	if not mira.is_empty():
		eq(str(mira["occupation"]), "Innkeeper", "template field")
		eq(str(mira["statblock"]["name"]), "Test Guard", "template stat block by name")
	eq(NpcStore.count() - npcs_before, 3, "three NPCs in the end")
	check(Wiki.pages(wid, "place").size() == 1 and str(town["title"]) == "Grauenfels", "place untouched")
	check(not veteran.is_empty() and not guard.is_empty(), "fixtures")


func _test_migrations() -> void:
	# the system folder of the first version and its translated template folder get their new names
	var vault := App.workspace.path_join("_vault_old")
	var root := vault.path_join("Table Imp")
	DirAccess.make_dir_recursive_absolute(root.path_join("_Table Imp/Vorlagen"))
	DirAccess.make_dir_recursive_absolute(vault.path_join(".obsidian"))
	FileAccess.open(root.path_join("_Table Imp/Vorlagen/NSC.md"), FileAccess.WRITE).store_string("x")
	FileAccess.open(vault.path_join(".obsidian/templates.json"), FileAccess.WRITE).store_string("{\"folder\": \"Table Imp/_Table Imp/Vorlagen\"}")
	var cfg := ObsidianVault.migrate({"vault": vault, "path": root, "templates": true, "templates_dir": "Table Imp/_Table Imp/Vorlagen"})
	eq(str(cfg.get("templates_dir", "")), "Table Imp/_Table_Imp/Templates", "template folder renamed in the config")
	check(FileAccess.file_exists(root.path_join("_Table_Imp/Templates/NSC.md")) and not DirAccess.dir_exists_absolute(root.path_join("_Table Imp")), "folders renamed on disk")
	eq(str(JSON.parse_string(FileAccess.get_file_as_string(vault.path_join(".obsidian/templates.json")))["folder"]), "Table Imp/_Table_Imp/Templates", "Obsidian's template setting follows")
	eq(ObsidianVault.migrate(cfg), {}, "nothing to do the second time")
	# pictures in the heads: small copies inside the snippet
	var img := Image.create(400, 600, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.6, 0.2, 0.2, 1.0))
	var pic := App.workspace.path_join("_pic.png")
	img.save_png(pic)
	var css := ObsidianVault.pictures_css({"n1": {"head": {"class": "ti-p-abc", "picture": pic, "token": pic, "crop": {}}}, "n2": {}})
	check(css.contains(".ti-page.ti-p-abc .metadata-container::before { background-image: url(\"data:image/jpeg;base64,/9j/") and css.contains("::after"), "picture and token rule: %s" % css.left(200))
	check(css.length() < 40000, "thumbnails are small (%d)" % css.length())
	var names := ObsidianVault.snippet_css(ObsidianVault.labels())
	check(names.contains("[data-property-key=\"occupation\"] .metadata-property-key::after { content: \"%s\"; }" % I18n.t("Occupation")), "the properties show the names of the wiki")
	# world folders with translated names become English, the pages move along
	var w := Wiki.create_world("Altwelt")
	w["folder"] = "Welten/Altwelt"
	Wiki.save_world(w)
	var n := Notes.create_note("", "Alter Schmied", {"folder": "Welten/Altwelt/NSCs", "type": "npc"})
	n["extra"] = {"dmc_world": str(w["id"]), "dmc_kind": "npc"}
	Notes.save_note(n)
	WikiMigrate._step4()
	eq(str(Wiki.get_world(str(w["id"]))["folder"]), "Worlds/Altwelt", "world folder is English")
	eq(str(Notes.get_note(str(n["id"])).get("folder", "")), "Worlds/Altwelt/NPCs", "kind folder is English, the page moved")
	var fresh := Wiki.create_page(str(w["id"]), "place", "Neuer Ort")
	eq(str(fresh["folder"]), "Worlds/Altwelt/Places", "new pages go into English folders")
