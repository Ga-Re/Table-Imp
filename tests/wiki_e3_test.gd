extends Node
## Wiki merge E3–E6 (plan docs/PLAN-wiki-merge.md): the list, an entry by its template (read + edit), computed sections,
## people (pc with sheet, party), the template editor, typed links in AppLinks, routes of the old views, duplicates.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_e3_test.gd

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
	var c := Campaigns.create_campaign("E3 campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var data := _seed(wid, cid)
	test_computed(wid, cid, data)
	test_people(wid, cid)
	test_links(data)
	test_routes(data)
	test_duplicate(wid, data)
	await test_list(wid, cid, data)
	await test_page(wid, cid, data)
	await test_editor(wid)
	print("wiki_e3_test: %d failure(s)" % failures)


func _seed(wid: String, cid: String) -> Dictionary:
	var region := Wiki.new_entry(wid, "region", "Nordmark")
	var town := Wiki.new_entry(wid, "location", "Grauenfels")
	var t := Notes.get_note(str(town["id"]))
	Wiki.add_link(t, "located_in", str(region["id"]))
	var mill := Wiki.new_entry(wid, "location", "Old mill")
	var m := Notes.get_note(str(mill["id"]))
	Wiki.add_link(m, "located_in", str(town["id"]))
	var mara := Wiki.new_entry(wid, "npc", "Mara")
	var mm := Notes.get_note(str(mara["id"]))
	Wiki.add_link(mm, "lives_in", str(town["id"]))
	var era := Wiki.new_entry(wid, "era", "Age of Ash")
	var ev1 := Wiki.new_entry(wid, "event", "The fall")
	var ev2 := Wiki.new_entry(wid, "event", "The founding")
	for pair: Array in [[ev1, "300"], [ev2, "120"]]:
		var e := Notes.get_note(str(pair[0]["id"]))
		e["extra"]["year"] = pair[1]
		e["extra"]["era"] = "[[Age of Ash]]"
		Notes.save_note(e)
	var guild := Wiki.new_entry(wid, "faction", "Ferry guild")
	var g := Notes.get_note(str(guild["id"]))
	g["extra"]["reputation"] = "friendly"
	Notes.save_note(g)
	var note := Wiki.new_entry(wid, "note", "Loose thought")
	var camp_note := Wiki.new_entry(wid, "note", "Campaign idea", cid)
	return {"region": str(region["id"]), "town": str(town["id"]), "mill": str(mill["id"]), "mara": str(mara["id"]), "era": str(era["id"]),
		"ev1": str(ev1["id"]), "ev2": str(ev2["id"]), "guild": str(guild["id"]), "note": str(note["id"]), "camp_note": str(camp_note["id"])}


func test_computed(wid: String, cid: String, d: Dictionary) -> void:
	var ctx := WikiSource.Ctx.new(wid, cid)
	var titles := func(rows: Array) -> Array: return rows.map(func(r: Dictionary) -> String: return str(r["title"]))
	eq(titles.call(WikiComputed.rows(ctx, Notes.get_note(d["town"]), "residents")), ["Mara"], "residents: who lives here")
	eq(titles.call(WikiComputed.rows(ctx, Notes.get_note(d["town"]), "children")), ["Old mill"], "places lying here")
	var rp: Array = titles.call(WikiComputed.rows(ctx, Notes.get_note(d["region"]), "region_places"))
	check(rp.has("Grauenfels") and rp.has("Old mill"), "places of a region at any depth: %s" % [rp])
	eq(titles.call(WikiComputed.rows(ctx, Notes.get_note(d["era"]), "timeline")), ["The founding", "The fall"], "a timeline by year")
	var rep := WikiComputed.rows(ctx, Notes.get_note(d["era"]), "reputation")
	check(rep.any(func(r: Dictionary) -> bool: return str(r["title"]) == "Ferry guild" and str(r["sub"]) == I18n.t("Friendly##scale")), "reputation of the factions")
	Wiki.set_known(cid, d["mara"], "unknown")
	eq(WikiComputed.rows(ctx, Notes.get_note(d["town"]), "residents", true).size(), 0, "players: unknown entries left out")
	# family from relations
	var bro := Wiki.new_entry(wid, "npc", "Tomas")
	var mm := Notes.get_note(d["mara"])
	WikiRelations.set_on_page(mm, [{"kind": "sibling", "name": "Tomas", "type": "npc", "id": str(bro["id"]), "note": "younger"}])
	Notes.save_note(mm)
	var fam := WikiComputed.rows(WikiSource.Ctx.new(wid, cid), Notes.get_note(str(bro["id"])), "family")
	check(fam.size() == 1 and str(fam[0]["title"]) == "Mara", "family: named by the other side too")


func test_people(wid: String, cid: String) -> void:
	var pc := Wiki.new_entry(wid, "pc", "Ada", cid)
	check(not pc.is_empty() and Wiki.kind_of(pc) == "pc" and str(pc.get("campaign", "")) == cid, "a player character in the campaign")
	var ch := Campaigns.get_character(str(Wiki.field(pc, TypeLinks.CHARACTER_KEY)))
	check(not ch.is_empty() and str(ch["name"]) == "Ada", "…with its character")
	check(Campaigns.characters_of_campaign(cid).any(func(x: Dictionary) -> bool: return str(x["id"]) == str(ch["id"])), "…in the party")
	eq(TypeLinks.page_of_character(str(ch["id"])), str(pc["id"]), "the page of a character")


func test_links(d: Dictionary) -> void:
	var r := AppLinks.resolve(TypeLinks.href("location", d["town"]))
	check(bool(r["exists"]) and str(r["title"]) == "Grauenfels", "a typed link resolves in AppLinks")
	var r2 := AppLinks.resolve(AppLinks.href("npc", d["mara"]))
	check(bool(r2["exists"]) and str(r2["title"]) == "Mara", "an npc link naming the page id")


func test_routes(d: Dictionary) -> void:
	var r := Views.resolve("notes", {"note_id": d["note"]})
	eq(str(r["view"]), "wiki", "notes → wiki")
	eq(str(r["args"].get("page_id", "")), d["note"], "…the note as an entry")
	var npc_id := str(Wiki.field(Notes.get_note(d["mara"]), "dmc_npc"))
	var r2 := Views.resolve("people", {"tab": "npcs", "npc_id": npc_id})
	check(str(r2["view"]) == "wiki" and str(r2["args"].get("page_id", "")) == d["mara"], "an NPC opens its page")
	var r3 := Views.resolve("people", {"tab": "enemies"})
	eq(str(r3["view"]), "compendium", "the bestiary is the compendium's monsters (the people view is gone)")
	eq(str(r3["args"].get("type", "")), "monster", "…on its Monster area")
	check(not Views.LIST.any(func(v: Dictionary) -> bool: return str(v["id"]) in ["notes", "people"]), "notes and people left the sidebar")


func test_duplicate(wid: String, d: Dictionary) -> void:
	var copy := Wiki.duplicate_entry(d["town"])
	check(not copy.is_empty() and Wiki.kind_of(copy) == "location" and str(copy["title"]).begins_with("Grauenfels"), "a copy of an entry")
	check(str(copy["id"]) != d["town"] and Wiki.world_id_of(copy) == wid, "…a new entry of the same world")
	var npc_copy := Wiki.duplicate_entry(d["mara"])
	check(not npc_copy.is_empty() and str(Wiki.field(npc_copy, "dmc_npc")) != str(Wiki.field(Notes.get_note(d["mara"]), "dmc_npc")), "an NPC copy has its own NPC")
	Notes.delete_note(str(copy["id"]))


func test_list(wid: String, cid: String, d: Dictionary) -> void:
	var list := WikiList.new()
	list.size = Vector2(300, 700)
	add_child(list)
	list.show_world(wid, cid, "", "")
	await frames(2)
	var tree := list.find_child("WikiTree", true, false) as Tree
	var town := _find(tree.get_root(), d["town"])
	check(town != null and str(town.get_parent().get_metadata(0)) == d["region"], "a place below the region it lies in")
	var mill := _find(tree.get_root(), d["mill"])
	check(mill != null and mill.get_parent() == town, "…and the mill below the town")
	var note := _find(tree.get_root(), d["note"])
	check(note != null and str(note.get_parent().get_metadata(0)) == WikiList.META_CAT + "notes", "a world note in the Notes category")
	check(_find(tree.get_root(), d["camp_note"]) != null, "the campaign's notes show with the world's")
	list.prefs["scope"] = "world"
	list.refresh()
	check(_find(tree.get_root(), d["camp_note"]) == null, "filter: only the world")
	list.prefs["scope"] = "both"
	(list.find_child("Filter", true, false) as LineEdit).text = "mill"
	list.refresh()
	check(_find(tree.get_root(), d["mill"]) != null and _find(tree.get_root(), d["mara"]) == null, "quick filter")
	(list.find_child("Filter", true, false) as LineEdit).text = ""
	Wiki.set_known(cid, d["town"], "known")
	list.show_world(wid, cid, cid, "")
	check(_find(tree.get_root(), d["town"]) != null and _find(tree.get_root(), d["mara"]) == null, "players' view: only what they know")
	list.queue_free()


func test_page(wid: String, cid: String, d: Dictionary) -> void:
	var page := WikiPage.new()
	page.size = Vector2(1100, 800)
	add_child(page)
	page.show_page(Notes.get_note(d["mara"]), "", cid, true)
	await frames(2)
	check(page.find_child("TemplateChip", true, false) != null and page.find_child("Knowledge", true, false) != null, "header chips")
	(page.find_child("TitleEdit", true, false) as LineEdit).text = "Mara Ferrywoman"
	(page.find_child("SummaryEdit", true, false) as LineEdit).text = "Rows the ferry."
	var occ := page.find_child("Field_occupation", true, false) as LineEdit
	occ.text = "Ferrywoman"
	page.call("_mark")
	page.save_now()
	var n := Notes.get_note(d["mara"])
	eq(str(n["title"]), "Mara Ferrywoman", "title saved")
	eq(str(Wiki.field(n, "summary")), "Rows the ferry.", "short description saved")
	eq(str(Wiki.field(n, "occupation")), "Ferrywoman", "a text field saved")
	check(str(NpcStore.get_npc(str(Wiki.field(n, "dmc_npc"))).get("name", "")) == "Mara Ferrywoman", "the NPC follows its page")
	# a select field through its values
	var values: Dictionary = page.get("_values")
	values["member_of"] = ["wiki/" + d["guild"]]
	page.call("_mark")
	page.save_now()
	check(str(Notes.get_note(d["mara"])["extra"].get("member_of", "")).contains("Ferry guild"), "a select field stores the wiki link")
	# relations
	page.tab = "relations"
	page.call("_rebuild_tab")
	await frames(2)
	var lists: Dictionary = page.get("_lists")
	(lists["relations"] as Array).append({"kind": "ally", "name": "Old mill", "type": "location", "id": d["mill"], "note": "hides there"})
	page.call("_mark")
	page.save_now()
	var rels := WikiRelations.of_page(Notes.get_note(d["mara"]))
	check(rels.any(func(r: Dictionary) -> bool: return str(r["id"]) == d["mill"] and str(r["note"]) == "hides there"), "a relation with a note")
	# own tab
	var nn := Notes.get_note(d["mara"])
	WikiSections.set_tab(nn, "Diary", "Day one.")
	NotesOps.save(nn)
	page.show_page(Notes.get_note(d["mara"]), "", cid, false)
	await frames(2)
	check(page.find_child("Tab_own_Diary", true, false) != null, "an own tab shows")
	# knowledge: rumour with what they heard
	Wiki.set_known(cid, d["mara"], "rumour")
	page.show_page(Notes.get_note(d["mara"]), "", cid, false)
	await frames(2)
	var heard := page.find_child("RumourText", true, false) as LineEdit
	check(heard != null, "a rumour: a line for what they heard")
	if heard != null:
		heard.text = "She is a witch."
		heard.text_submitted.emit(heard.text)
	eq(Wiki.rumour(cid, d["mara"]), "She is a witch.", "the rumour text is stored")
	page.show_page(Notes.get_note(d["mara"]), cid, cid, false)
	await frames(2)
	check(_labels(page).has("She is a witch.") and page.find_child("Tabs", true, false) == null, "players: a rumour shows its title and what they heard")
	# held sections
	Wiki.set_known(cid, d["mara"], "known")
	Wiki.set_held(cid, d["mara"], "relations", true)
	page.tab = "relations"
	page.show_page(Notes.get_note(d["mara"]), cid, cid, false)
	await frames(2)
	check(page.find_child("Section_relations", true, false) == null, "a held section is not shown to the players")
	# scope: move to the campaign
	page.show_page(Notes.get_note(d["mara"]), "", cid, false)
	page.call("_move_scope", d["mara"], cid)
	eq(str(Notes.get_note(d["mara"]).get("campaign", "")), cid, "applies to: moved into the campaign")
	page.call("_move_scope", d["mara"], "")
	eq(str(Notes.get_note(d["mara"]).get("campaign", "")), "", "…and back to the world")
	# a checklist (quest steps)
	var q := Wiki.new_entry(wid, "quest", "Lost bell")
	page.show_page(Notes.get_note(str(q["id"])), "", cid, true)
	var tpl := WikiTpl.get_tpl(wid, "quest")
	var step_key := ""
	for f: Dictionary in tpl["fields"]:
		if str(f["type"]) == "checklist":
			step_key = "f:" + str(f["key"])
	check(not step_key.is_empty(), "the quest has a checklist")
	if not step_key.is_empty():
		for tb: Array in tpl["tabs"]:
			if WikiTpl.sections_in(tpl, str(tb[0])).has(step_key):
				page.tab = str(tb[0])
		page.call("_rebuild_tab")
		await frames(2)
		var l2: Dictionary = page.get("_lists")
		(l2[step_key] as Array).append({"text": "Find the bell", "done": false})
		(l2[step_key] as Array).append({"text": "Ring it", "done": true})
		page.call("_mark")
		page.save_now()
		var items := WikiSections.checklist(WikiSections.get_text(str(Notes.get_note(str(q["id"]))["body"]), step_key, tpl))
		eq(items.size(), 2, "checklist saved")
		check(items.size() == 2 and bool(items[1]["done"]), "…with its ticks")
	page.queue_free()


func test_editor(wid: String) -> void:
	var host := Control.new()
	add_child(host)
	var d := WikiTplEditor.open(host, wid, "location")
	await frames(2)
	var ed := d.find_children("*", "WikiTplEditor", true, false)[0] as WikiTplEditor
	eq(ed.key, "location", "the editor opens on the template")
	ed.t["badge"] = "Lx"
	WikiTpl.add_field(ed.t, "Harbour master", "text")
	ed.call("_restructure")
	check(not WikiTpl.find_field(WikiTpl.get_tpl(wid, "location"), "harbour_master").is_empty(), "a new field is saved")
	eq(str(WikiTpl.get_tpl(wid, "location")["badge"]), "Lx", "the badge is saved")
	var tab := WikiTpl.add_tab(ed.t, "Trade")
	WikiTpl.move_section(ed.t, "f:rumours", tab)
	ed.call("_restructure")
	check(WikiTpl.sections_in(WikiTpl.get_tpl(wid, "location"), tab).has("f:rumours"), "a section moved into a new tab")
	check(ed.find_child("Board", true, false) != null, "the tabs board")
	# back to the standard, then undo
	ed.call("_reset", "location")
	await frames(1)
	for w: Node in d.find_children("*", "ConfirmationDialog", true, false):
		w.queue_free()                       # the confirm only asks; "_new_template" below opens its own dialog
	await frames(1)
	var rec := WikiTpl.reset(wid, "location")
	check(not rec.is_empty(), "the location template had changes")
	check(WikiTpl.find_field(WikiTpl.get_tpl(wid, "location"), "harbour_master").is_empty(), "standard again")
	WikiTpl.restore(wid, "location", rec)
	check(not WikiTpl.find_field(WikiTpl.get_tpl(wid, "location"), "harbour_master").is_empty(), "undo brings the changes back")
	# own template, delete with undo
	ed.call("_new_template", "")
	var own := WikiTpl.create(wid, "Ship")
	ed.select(str(own["key"]))
	check(ed.find_child("Templates", true, false) != null and ed.key == str(own["key"]), "an own template in the editor")
	var removed := WikiTpl.delete_tpl(wid, str(own["key"]))
	check(not removed.is_empty() and not WikiTpl.exists(wid, str(own["key"])), "an unused own template can be deleted")
	WikiTpl.restore(wid, str(own["key"]), removed, "misc")
	check(WikiTpl.exists(wid, str(own["key"])), "…and come back")
	d.queue_free()
	host.queue_free()


func _find(it: TreeItem, id: String) -> TreeItem:
	if it == null:
		return null
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == id:
			return c
		var f := _find(c, id)
		if f != null:
			return f
		c = c.get_next()
	return null


func _labels(n: Node) -> Array:
	var out: Array = []
	for l: Node in n.find_children("*", "Label", true, false):
		out.append((l as Label).text)
	return out
