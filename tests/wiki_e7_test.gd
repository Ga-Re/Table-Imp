extends Node
## Wiki merge E7–E8 (plan docs/PLAN-wiki-merge.md): ⌘K search, typed / links with type words and "create", drag data
## for Play and the scene editor, typed links ↔ [[links]] in sync targets.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_e7_test.gd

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
	get_window().size = Vector2i(1400, 900)
	var c := Campaigns.create_campaign("E7 campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var town := Wiki.new_entry(wid, "location", "Grauenfels")
	var mara := Wiki.new_entry(wid, "npc", "Mara Eisenhut")
	var n := Notes.get_note(str(mara["id"]))
	n["body"] = "Mara sells rope in [Grauenfels](dmc:location/%s) and hates goblins." % town["id"]
	n["tags"] = ["trader"]
	Notes.save_note(n)
	var pc := Wiki.new_entry(wid, "pc", "Ilka", cid)
	test_quick(wid, cid, town, mara)
	test_slash(cid, mara)
	test_drop(mara, pc)
	test_sync(wid, cid, town, mara)
	test_typed_mentions(wid, town, mara)
	test_card(town)
	test_compendium(wid, mara)
	await test_adopt(wid, cid)
	test_copies(wid, cid, mara, pc)
	test_players_text(wid, cid, town)
	test_template_package(wid)
	test_images_print(wid, cid, town, mara)
	await test_gallery(wid)
	await test_overlay()
	print("wiki_e7_test: %d failure(s)" % failures)


func _ids(rows: Array, kind: String = "page") -> Array:
	return rows.filter(func(r: Dictionary) -> bool: return str(r["kind"]) == kind).map(func(r: Dictionary) -> String: return str(r["id"]))


func test_quick(wid: String, cid: String, town: Dictionary, mara: Dictionary) -> void:
	var empty := WikiQuick.results("", wid, cid)
	check(_ids(empty).has(str(mara["id"])), "⌘K without text: recent entries")
	check(not _ids(empty, "cmd").is_empty(), "and commands")
	eq(_ids(WikiQuick.results("grauen", wid, cid)).front(), str(town["id"]), "a title hit first")
	var body := WikiQuick.results("goblins", wid, cid)
	check(_ids(body).has(str(mara["id"])), "words in the text are found")
	var row: Dictionary = body.filter(func(r: Dictionary) -> bool: return str(r["id"]) == str(mara["id"]))[0]
	check(str(row["snippet"]).contains("goblins"), "with a snippet")
	check(_ids(WikiQuick.results("#trader", wid, cid)) == [str(mara["id"])], "#tag")
	check(not _ids(WikiQuick.results("t:npc", wid, cid)).has(str(town["id"])), "t:type keeps to the type")
	check(_ids(WikiQuick.results("t:npc", wid, cid)).has(str(mara["id"])), "t:type finds the type")
	check(_ids(WikiQuick.results("templates", wid, cid), "cmd").has("templates"), "commands are searched")


func test_slash(cid: String, mara: Dictionary) -> void:
	var rows := AppLinks.search("mara", cid)
	var hit := rows.filter(func(r: Dictionary) -> bool: return str(r["href"]).contains(str(mara["id"])))
	check(not hit.is_empty(), "/ finds a wiki entry")
	if not hit.is_empty():
		check(str(hit[0]["md"]).begins_with("[Mara Eisenhut](dmc:"), "as a typed link")
	var created := rows.filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "create")
	check(created.is_empty() or str(created[0]["title"]).contains("mara"), "the create row names the text")
	var fresh := AppLinks.search("npc:Brakmoor", cid).filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "create")
	check(not fresh.is_empty(), "/npc:Name offers to create the entry")
	if not fresh.is_empty():
		var made := AppLinks.make_entry(fresh[0])
		var l := TypeLinks.parse_md(str(made.get("md", "")))
		check(not l.is_empty() and not Notes.get_note(str(l["id"])).is_empty(), "creating gives a link to the new entry")


func test_drop(mara: Dictionary, pc: Dictionary) -> void:
	var d := WikiDrop.page_data([str(mara["id"])])
	check(str(d["type"]) in ["dmc_npc", "dmc_wiki"], "an NPC entry drags as an NPC (or a page)")
	eq(d["wiki_ids"], [str(mara["id"])], "with the entry ids")
	var p := WikiDrop.page_data([str(pc["id"])])
	eq(str(p["type"]), "dmc_pc", "a player character drags as its character")
	check(not str(p.get("character_id", "")).is_empty(), "with the character id")
	eq(str(WikiDrop.page_data([str(mara["id"]), str(pc["id"])])["type"]), "dmc_wiki", "several entries: plain pages")
	eq(str(WikiDrop.compendium_data({"type": "monster", "id": "goblin", "name": "Goblin"})["ref"]), "cmp:goblin", "a monster drags as an enemy")
	check(not WikiDrop.play_accepts({"type": "dmc_wiki"}), "plain pages do not drop on Play")


func test_sync(wid: String, cid: String, town: Dictionary, mara: Dictionary) -> void:
	var idx := SyncEngine.wiki_links_snapshot()
	check((idx["pages"] as Dictionary).has(str(town["id"])), "the snapshot knows the entries")
	var raw := SyncEngine.read_file(str(Notes.get_note(str(mara["id"]))["path"]))
	var out := SyncEngine.links_out(raw, idx)
	check(out.contains("[[Grauenfels]]") and not out.contains("dmc:location"), "typed links go out as [[links]]")
	var back := SyncEngine.links_in(out, idx)
	check(back.contains("[Grauenfels](dmc:location/%s)" % town["id"]), "and come back as typed links")
	eq(SyncEngine.links_out(back, idx), out, "the round trip is stable")
	var renamed := "x [Die Stadt](dmc:location/%s) y" % town["id"]
	var front := "---\ndmc_world: %s\n---\n" % wid
	var o2 := SyncEngine.links_out(front + renamed, idx)
	check(o2.contains("[[Grauenfels|Die Stadt]]"), "another shown name: [[Title|Name]]")
	check(SyncEngine.links_in(o2, idx).contains("[Die Stadt](dmc:location/"), "comes back with its name")
	var other := SyncEngine.links_in(front + "[[Nowhere]] ![[pic.png]] [[Grauenfels#Market]]", idx)
	check(other.contains("[[Nowhere]]") and other.contains("![[pic.png]]") and other.contains("[[Grauenfels#Market]]"),
		"unknown titles, pictures and parts stay")
	var code := SyncEngine.links_out(front + "```\n[a](dmc:location/%s)\n```" % town["id"], idx)
	check(code.contains("(dmc:location/"), "code stays")
	eq(SyncEngine.links_in("[[Grauenfels]]", idx), "[[Grauenfels]]", "without a world nothing is guessed")
	check(SyncEngine.links_in("[[Grauenfels]]", idx, wid).contains("dmc:location"), "the note's world from before helps")


func test_typed_mentions(wid: String, town: Dictionary, mara: Dictionary) -> void:
	var m := WikiText.mentions(Notes.get_note(str(town["id"])))
	check(m.any(func(r: Dictionary) -> bool: return str(r["id"]) == str(mara["id"])), "a typed link counts as a mention")
	var g := WikiGraphData.build(wid, {"links": true})
	check((g["edges"] as Array).any(func(e: Dictionary) -> bool:
		return bool(e["link"]) and [str(e["a"]), str(e["b"])].has(str(town["id"])) and [str(e["a"]), str(e["b"])].has(str(mara["id"]))),
		"and an edge in the graph")


func test_card(town: Dictionary) -> void:
	var r := AppLinks.resolve(TypeLinks.href("location", str(town["id"])))
	check(r.has("facts") and r["facts"] is Array, "a hover card of an entry has its key lines")
	var card := AppLinks.card(TypeLinks.href("location", str(town["id"])))
	check(card != null, "and builds")
	if card != null:
		card.free()


func test_compendium(wid: String, mara: Dictionary) -> void:
	var e := WikiCmp.enemy_from_monster(wid, "srd-goblin", "Goblin")
	check(not e.is_empty() and Wiki.kind_of(e) == "enemy", "a monster becomes an enemy entry")
	var used := WikiCmp.used_in(wid, "monster", "srd-goblin")
	check(used.any(func(r: Dictionary) -> bool: return str(r["id"]) == str(e["id"])), "the compendium sees it uses the monster")
	var n := Notes.get_note(str(mara["id"]))
	n["body"] += "\nShe fears [Owlbears](dmc:monster/srd-owlbear)."
	Notes.save_note(n)
	var linked := WikiCmp.used_in(wid, "monster", "srd-owlbear")
	check(linked.size() == 1 and str(linked[0]["how"]) == I18n.t("Link"), "a typed link in the text counts too")
	var npc := NpcStore.get_npc(str(Wiki.field(Notes.get_note(str(e["id"])), "dmc_npc")))
	eq(str((npc.get("statblock", {}) as Dictionary).get("ref", "")), "cmp:srd-goblin", "its NPC data fights with the monster")
	eq(str(WikiDrop.page_data([str(e["id"])])["type"]), "dmc_npc", "the enemy drags as its NPC (with the monster's stats)")
	var basis := WikiSource.raw_refs(WikiSource.Ctx.new(wid), Notes.get_note(str(e["id"])), "basis")
	eq(basis, ["monster/srd-goblin"], "and is based on the monster")


func test_adopt(wid: String, cid: String) -> void:
	check(not WikiMerge.merged(), "before the migration nothing is adopted")
	WikiMigrate.run()
	check(WikiMerge.merged(), "after it the workspace counts as merged")
	var plain := Notes.create_note(cid, "Scene note from elsewhere", {"type": "scene"})
	await frames(2)
	var n := Notes.get_note(str(plain["id"]))
	eq(Wiki.world_id_of(n), wid, "a note made outside the wiki joins it")
	eq(Wiki.kind_of(n), "scene_note", "with the template of its type")
	var g := GenActions.save_note({"kind": "tavern", "title": "The Rusty Anchor", "fields": []}, cid)
	check(not g.is_empty() and Wiki.kind_of(g) == "location", "a generated tavern is saved as a place")
	check(GenActions.save_label({"kind": "hook"}).contains(I18n.t("Quest")), "the button names the template")


## A copy of a page made in a sync target (same extra, new id) and a page made in a template folder there.
func test_copies(wid: String, cid: String, mara: Dictionary, pc: Dictionary) -> void:
	var src_pc := Notes.get_note(str(pc["id"]))
	var ch := Campaigns.get_character(str(Wiki.field(src_pc, TypeLinks.CHARACTER_KEY)))
	ch["player_id"] = "someone"
	Campaigns.save_character(ch)
	var copy := Notes.create_note(str(src_pc.get("campaign", "")), "Ilka 2", {"folder": str(src_pc.get("folder", ""))})
	copy["extra"] = (src_pc["extra"] as Dictionary).duplicate(true)
	Notes.save_note(copy)
	var src_npc := Notes.get_note(str(mara["id"]))
	var copy2 := Notes.create_note(str(src_npc.get("campaign", "")), "Mara 2", {"folder": str(src_npc.get("folder", ""))})
	copy2["extra"] = (src_npc["extra"] as Dictionary).duplicate(true)
	Notes.save_note(copy2)
	var folder := "%s/%s" % [Wiki.get_world(wid)["folder"], WikiScope.template_folder(wid, "npc")]
	var fresh := Notes.create_note("", "Brakmoor", {"folder": folder})
	eq(WikiMerge.after_sync([str(copy["id"]), str(copy2["id"]), str(fresh["id"])]), 2, "two copies get their own people data")
	var c1 := Notes.get_note(str(copy["id"]))
	var ch2 := Campaigns.get_character(str(Wiki.field(c1, TypeLinks.CHARACTER_KEY)))
	check(not ch2.is_empty() and str(ch2["id"]) != str(ch["id"]), "the pc copy has a sheet of its own")
	eq(str(ch2.get("player_id", "")), "", "without a player")
	eq(str(ch2.get("page_id", "")), str(copy["id"]), "linked to the copy")
	check((Campaigns.get_campaign(cid).get("character_ids", []) as Array).has(str(ch2["id"])), "in the same campaign")
	eq(str(Campaigns.get_character(str(ch["id"])).get("page_id", "")), str(pc["id"]), "the original keeps its page")
	var npc2 := NpcStore.get_npc(str(Wiki.field(Notes.get_note(str(copy2["id"])), "dmc_npc")))
	check(not npc2.is_empty() and str(npc2["page_id"]) == str(copy2["id"]), "the NPC copy has an NPC of its own")
	eq(Wiki.known(cid, str(copy2["id"])), "unknown", "the players do not know the copy")
	var f := Notes.get_note(str(fresh["id"]))
	eq(Wiki.world_id_of(f), wid, "a page made in a world folder joins that world")
	eq(Wiki.kind_of(f), "npc", "with the template of its folder")
	check(not NpcStore.get_npc(str(Wiki.field(f, "dmc_npc"))).is_empty(), "and gets its NPC")


func test_players_text(wid: String, cid: String, town: Dictionary) -> void:
	var n := Notes.get_note(str(town["id"]))
	n["body"] = "A grey town.\n\n> [!gm] Only for you\n> The mayor is a vampire."
	WikiSections.set_tab(n, "Handout", "The letter of the mayor.")
	WikiSections.set_tab(n, "Plans", "Attack at dawn.")
	Notes.save_note(n)
	n = Notes.get_note(str(town["id"]))
	Wiki.set_held(cid, str(town["id"]), "tab:Plans", true)
	var md := Wiki.players_md(cid, n)
	check(md.contains("A grey town."), "players read the text")
	check(md.contains("The letter of the mayor."), "and the own tabs")
	check(not md.contains("vampire"), "not the GM part")
	check(not md.contains("Attack at dawn"), "not a held back tab")
	var vault_md := ObsidianVault.template_md(wid, Wiki.kinds(wid).filter(func(k: Array) -> bool: return str(k[0]) == "quest")[0])
	check(vault_md.contains("dmc_kind: quest") and vault_md.contains("## "), "an Obsidian template has the sections as headings")


## A world's own template travels with its page in a package and lands in another world.
func test_template_package(wid: String) -> void:
	var own := WikiTpl.create(wid, "Ship")
	WikiTpl.add_field(own, "Crew", "number")
	WikiTpl.save_tpl(wid, own)
	var key := str(own["key"])
	var ship := Wiki.new_entry(wid, key, "Seawolf")
	check(PkgTemplates.items().any(func(i: Dictionary) -> bool: return str(i["id"]) == "%s/%s" % [wid, key]), "the own template is offered")
	var path := OS.get_cache_dir().path_join("e7_tpl_%d.timp" % Time.get_ticks_msec())
	var b := Packages.build(path, {"title": "Ships", "author": "T", "version": "1.0", "license": {"spdx": "CC0-1.0"}}, [["pages", str(ship["id"])]])
	check(bool(b["ok"]), "a page package builds")
	var pre := Packages.inspect(path)
	check((pre["entries"] as Array).any(func(e: Dictionary) -> bool: return str(e["area"]) == "templates"), "its own template goes along")
	var other := Wiki.create_world("Other world")
	var r := Packages.install(pre, {"world_id": str(other["id"])})
	check(int(r.get("made", 0)) >= 2, "page and template made: %s" % str(r))
	var got := Wiki.find(str(other["id"]), "Seawolf")
	check(not got.is_empty(), "the page is in the other world")
	if not got.is_empty():
		var k := Wiki.kind_of(Notes.get_note(got))
		check(WikiTpl.exists(str(other["id"]), k) and str(WikiTpl.get_tpl(str(other["id"]), k)["label"]) == "Ship", "with its template there")
		check(not WikiTpl.find_field(WikiTpl.get_tpl(str(other["id"]), k), "crew").is_empty(), "and the template's fields")
	DirAccess.remove_absolute(path)


func test_images_print(wid: String, cid: String, town: Dictionary, mara: Dictionary) -> void:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var src := OS.get_cache_dir().path_join("e7_pic_%d.png" % Time.get_ticks_msec())
	img.save_png(src)
	var n := Notes.get_note(str(town["id"]))
	check(WikiImages.add(n, src), "a first picture")
	check(WikiImages.add(Notes.get_note(str(town["id"])), src, "The gate"), "a second picture")
	var list := WikiImages.list(Notes.get_note(str(town["id"])))
	eq(list.size(), 2, "two pictures")
	eq(str(list[1]["caption"]), "The gate", "with its caption")
	check(not Wiki.image_path(Notes.get_note(str(town["id"]))).is_empty(), "the first is the main picture")
	WikiImages.make_main(Notes.get_note(str(town["id"])), 1)
	eq(str(WikiImages.list(Notes.get_note(str(town["id"])))[0]["caption"]), "The gate", "another one becomes the main picture")
	WikiImages.remove(Notes.get_note(str(town["id"])), 0)
	eq(WikiImages.list(Notes.get_note(str(town["id"]))).size(), 1, "removed")
	check(not WikiImages.cover(Notes.get_note(str(town["id"]))).is_empty(), "the gallery has a cover")
	DirAccess.remove_absolute(src)
	# print
	var gm := WikiPrint.html([str(town["id"]), str(mara["id"])], "")
	check(gm.contains("<h1>Grauenfels</h1>") and gm.contains("vampire"), "the GM version has everything")
	check(not gm.contains("dmc:"), "links read as names")
	var pl := WikiPrint.html([str(town["id"])], cid)
	check(not pl.contains("vampire") and not pl.contains("Attack at dawn"), "the players' version leaves out secrets and held tabs")
	Wiki.set_known(cid, str(mara["id"]), "unknown")
	check(not WikiPrint.html([str(mara["id"])], cid).contains("<article>"), "an unknown entry is not printed for the players")


func test_gallery(wid: String) -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	add_child(view)
	await frames(3)
	view.call("open", {"world_id": wid})
	await frames(2)
	view.call("set_gallery", true)
	await frames(3)
	var g := view.find_children("*", "WikiGallery", true, false)[0] as WikiGallery
	check(g.visible and g.cards().size() > 3, "the gallery shows the listed entries as cards")
	view.call("set_gallery", false)
	view.queue_free()


func test_overlay() -> void:
	var host := Control.new()
	host.size = Vector2(1200, 800)
	get_tree().root.add_child(host)
	WikiQuick.toggle(host)
	await frames(2)
	check(WikiQuick.is_open(), "⌘K opens the overlay")
	WikiQuick.toggle(host)
	await frames(2)
	check(not WikiQuick.is_open(), "and closes it again")
	host.queue_free()
