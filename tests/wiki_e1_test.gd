extends Node
## Wiki merge E1 (docs/PLAN-wiki-merge.md): templates per world, categories, select fields with sources & filters,
## sections and own tabs, knowledge v2, typed links, link words, "applies to".
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_e1_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


## A page of a template (E1 has no create flow for the new keys yet: the kind is set directly).
func page(wid: String, key: String, title: String, extra: Dictionary = {}) -> Dictionary:
	var n := Wiki.create_page(wid, "npc", title)
	n["extra"]["dmc_kind"] = key
	n["extra"].merge(extra, true)
	Notes.save_note(n)
	return Notes.get_note(str(n["id"]))


func run() -> void:
	var c := Campaigns.create_campaign("E1 campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	test_standard(wid)
	test_deviation(wid)
	test_own(wid)
	test_fields(wid)
	test_categories(wid)
	test_sanitize()
	test_sources(wid, cid)
	test_sections(wid)
	test_knowledge(wid, cid)
	test_type_links(wid, cid)
	test_link_words(wid)
	test_scope(wid, cid)
	print("wiki_e1_test: %d failure(s)" % failures)


func test_standard(wid: String) -> void:
	var all := WikiTplStd.all()
	eq(all.size(), 27, "27 standard templates")
	var cat_keys: Array = []
	for cat: Array in WikiTplStd.CATEGORIES:
		cat_keys.append_array(cat[2])
	for key: String in all:
		var std: Dictionary = all[key]
		var t := WikiTpl.get_tpl(wid, key)
		check(cat_keys.has(key), "%s is in a category" % key)
		eq(WikiTpl.diff(std, t), {}, "%s: the shipped template is clean (no deviation after cleaning)" % key)
		var secs: Array = (t["sections"] as Array).map(func(s: Array) -> String: return str(s[0]))
		check(secs.has("body") and secs.has("secret"), "%s has description and secrets" % key)
		check(not (std.get("words", {}) as Dictionary).is_empty(), "%s has link words" % key)
		for f: Dictionary in t["fields"]:
			if str(f["type"]) == "select":
				check(not (f["sources"] as Array).is_empty(), "%s.%s has a source" % [key, f["key"]])
				eq((f["sources"] as Array).size(), (WikiTplStd.get_template(key)["fields"] as Array).filter(
					func(x: Dictionary) -> bool: return x["key"] == f["key"])[0]["sources"].size(), "%s.%s keeps all its sources" % [key, f["key"]])
			for s: Dictionary in f["sources"]:
				if s["kind"] == "wiki":
					for tk: String in s["templates"]:
						check(all.has(tk), "%s.%s points at a template that exists (%s)" % [key, f["key"], tk])
			if not str(f["rel"]).is_empty():
				check(not Wiki.relation(str(f["rel"])).is_empty(), "%s.%s relation exists" % [key, f["key"]])
	check(WikiTpl.is_on(wid, "npc") and WikiTpl.is_on(wid, "note"), "core templates are on")
	check(not WikiTpl.is_on(wid, "deity") and not WikiTpl.is_on(wid, "shop"), "the new categories ship switched off")


func test_deviation(wid: String) -> void:
	var t := WikiTpl.get_tpl(wid, "npc")
	t["label"] = "Person"
	WikiTpl.add_field(t, "Favourite drink")
	WikiTpl.remove_field(t, "voice")
	WikiTpl.save_tpl(wid, t)
	var rec: Dictionary = Wiki.get_world(wid)["templates_v2"]["npc"]
	check((rec["dev"] as Dictionary).has("label") and (rec["dev"] as Dictionary).has("fields"), "only the deviation is stored")
	check(not (rec["dev"] as Dictionary).has("icon"), "unchanged properties are not stored")
	var again := WikiTpl.get_tpl(wid, "npc")
	eq(again["label"], "Person", "the deviation applies")
	check(WikiTpl.field_keys(again).has("favourite_drink") and not WikiTpl.field_keys(again).has("voice"), "added and removed fields")
	check(bool(again["modified"]), "marked as changed")
	# an app update brings a new field and keeps the removed one away
	var std := WikiTplStd.get_template("npc")
	(std["fields"] as Array).append({"key": "new_in_update", "label": "New", "type": "text"})
	var merged := WikiTpl.merge(std, rec)
	check(WikiTpl.field_keys(merged).has("new_in_update"), "fields of an app update arrive in a changed template")
	check(not WikiTpl.field_keys(merged).has("voice"), "a field the GM removed stays removed")
	# reset + undo
	var old := WikiTpl.reset(wid, "npc")
	eq(WikiTpl.get_tpl(wid, "npc")["label"], "NPC##wiki", "reset gives the standard")
	WikiTpl.restore(wid, "npc", old)
	eq(WikiTpl.get_tpl(wid, "npc")["label"], "Person", "undo brings the change back")
	WikiTpl.reset(wid, "npc")


func test_own(wid: String) -> void:
	var ship := WikiTpl.create(wid, "Schiff", "", "trade")
	eq(ship["key"], "x_schiff", "own key from the name")
	eq(WikiTpl.create(wid, "Schiff")["key"], "x_schiff_2", "a counter on a clash")
	check(WikiTpl.is_own(wid, "x_schiff") and WikiTpl.is_on(wid, "x_schiff"), "own templates are on")
	eq(WikiTpl.category_of(wid, "x_schiff"), "trade", "in the chosen category")
	eq(WikiTpl.category_of(wid, "x_schiff_2"), WikiTplStd.MISC, "without category: misc")
	var copy := WikiTpl.duplicate_tpl(wid, "location")
	check(str(copy["key"]).begins_with("x_") and WikiTpl.field_keys(copy).has("located_in"), "a copy keeps the fields")
	eq(WikiTpl.category_of(wid, str(copy["key"])), "places", "the copy stays in its category")
	page(wid, "x_schiff", "Seagull")
	check(WikiTpl.delete_tpl(wid, "x_schiff").is_empty(), "a used template cannot be deleted")
	check(not WikiTpl.delete_tpl(wid, "x_schiff_2").is_empty() and not WikiTpl.exists(wid, "x_schiff_2"), "an unused one can")
	check(WikiTpl.delete_tpl(wid, "npc").is_empty(), "standard templates cannot be deleted")
	var w2 := Wiki.create_world("Other world")
	var k2 := WikiTpl.copy_to_world(wid, "x_schiff", str(w2["id"]))
	eq(k2, "x_schiff", "copy into another world")
	eq(WikiTpl.copy_to_world(wid, "x_schiff", str(w2["id"]), "both"), "x_schiff_2", "keep both: a new key")


func test_fields(wid: String) -> void:
	var t := WikiTpl.get_tpl(wid, "x_schiff")
	var f := WikiTpl.add_field(t, "Kapitän", "select")
	eq(f["key"], "kapitaen", "readable key")
	WikiTpl.remove_field(t, "kapitaen")
	eq(WikiTpl.add_field(t, "Kapitän")["key"], "kapitaen_2", "a retired key is not used again")
	var log := WikiTpl.add_field(t, "Logbuch", "longtext")
	var secs: Array = (t["sections"] as Array).map(func(s: Array) -> String: return str(s[0]))
	check(secs.find("f:" + str(log["key"])) == secs.find("secret") - 1, "a longtext field becomes a section right before the secrets")
	check(WikiTpl.is_locked(t, "f:logbuch") and not WikiTpl.move_section(t, "f:logbuch", ""), "field sections cannot be hidden")
	WikiTpl.set_field_type(t, "logbuch", "text")
	check(not (t["sections"] as Array).any(func(s: Array) -> bool: return s[0] == "f:logbuch"), "type text: no section any more")
	var tab := WikiTpl.add_tab(t, "Crew")
	WikiTpl.move_section(t, "relations", tab)
	eq(WikiTpl.sections_in(t, tab), ["relations"], "a section moves into a tab")
	t["tabs"][1][2] = true
	check(not WikiTpl.visible_tabs(t).any(func(x: Array) -> bool: return x[0] == tab), "a hidden tab is not shown")
	t["tabs"][1][2] = false
	check(not WikiTpl.visible_tabs(t, [tab]).any(func(x: Array) -> bool: return x[0] == tab), "hidden on one page")
	check(WikiTpl.remove_tab(t, tab) and WikiTpl.sections_in(t, "general").has("relations"), "sections of a removed tab go to the first")
	WikiTpl.set_combat(t, true)
	check(WikiTpl.sections_in(t, "general").has("combat"), "the combat switch adds its section")
	t = WikiTpl.save_tpl(wid, t)
	eq(t["retired"], ["kapitaen"], "retired keys are stored")
	check(WikiTpl.field_keys(WikiTpl.get_tpl(wid, "x_schiff")).has("kapitaen_2"), "own template saved")


func test_categories(wid: String) -> void:
	var id := WikiTpl.add_category(wid, "Seefahrt")
	eq(id, "c_seefahrt", "category id")
	WikiTpl.set_category(wid, "x_schiff", id)
	eq(WikiTpl.category_of(wid, "x_schiff"), id, "moved into it")
	WikiTpl.rename_category(wid, id, "See & Schiff")
	eq(WikiTpl.categories(wid).filter(func(x: Dictionary) -> bool: return x["id"] == id)[0]["label"], "See & Schiff", "renamed")
	WikiTpl.move_category(wid, id, -1)
	var ids: Array = WikiTpl.categories(wid).map(func(x: Dictionary) -> String: return x["id"])
	check(ids.find(id) < ids.find("notes"), "moved up")
	var removed := WikiTpl.delete_category(wid, id)
	eq(WikiTpl.category_of(wid, "x_schiff"), WikiTplStd.MISC, "deleting a category moves its templates to misc")
	WikiTpl.restore_category(wid, removed)
	eq(WikiTpl.category_of(wid, "x_schiff"), id, "undo")
	WikiTpl.set_category_on(wid, "faith", true)
	check(WikiTpl.is_on(wid, "deity") and WikiTpl.is_on(wid, "culture"), "a category switch turns all its templates on")
	WikiTpl.set_category_on(wid, "faith", false)
	check(not WikiTpl.enabled(wid).has("deity"), "and off")


func test_sanitize() -> void:
	var t := WikiTpl.sanitize({"label": "<b>Ship</b>", "color": "red", "words": {"de": ["Mein Schiff", "mein schiff"]},
		"fields": [{"key": "a", "label": "A", "type": "rocket"}, {"key": "a", "label": "twice"}, {"key": "bad key!", "label": "x"},
			{"key": "who", "label": "Who", "type": "select", "sources": [{"kind": "wiki", "templates": ["npc"], "where": [{"op": "nope"}]}, {"kind": "zzz"}]},
			{"key": "log", "label": "Log", "type": "checklist"}],
		"tabs": [["general", "General", false], ["general", "dup", false]], "sections": [["secret", "nowhere"], ["unknown", "general"]]})
	eq(t["label"], "bShip/b", "markup characters are removed")
	eq(t["color"], WikiTpl.DEFAULT_COLOR, "a bad colour becomes the default")
	eq(t["words"], {"de": ["meinschiff"]}, "link words: no spaces, no doubles")
	eq(WikiTpl.field_keys(t), ["a", "who", "log"], "doubles and bad keys are dropped")
	eq(t["fields"][0]["type"], "text", "an unknown type becomes text")
	eq(t["fields"][1]["sources"].size(), 1, "unknown sources are dropped")
	eq(t["fields"][1]["sources"][0]["where"], [], "unknown conditions are dropped")
	eq((t["tabs"] as Array).size(), 1, "double tabs are dropped")
	var secs: Array = (t["sections"] as Array).map(func(s: Array) -> String: return str(s[0]))
	check(secs.has("body") and secs.has("secret") and secs.has("f:log") and not secs.has("unknown"), "required sections are added, unknown ones dropped")


func test_sources(wid: String, cid: String) -> void:
	var north := page(wid, "region", "North")
	var south := page(wid, "region", "South")
	var town := page(wid, "location", "Grauenfels")
	Wiki.add_link(town, "located_in", str(north["id"]))
	var harbour := page(wid, "location", "Harbour")
	Wiki.add_link(harbour, "located_in", str(town["id"]))
	var east := page(wid, "location", "Eastwick")
	Wiki.add_link(east, "located_in", str(south["id"]))
	var mara := page(wid, "npc", "Mara")
	Wiki.add_link(mara, "lives_in", str(harbour["id"]))
	var bram := page(wid, "npc", "Bram")
	Wiki.add_link(bram, "lives_in", str(east["id"]))
	var quest := page(wid, "quest", "Lost cargo")
	var tq := WikiTpl.get_tpl(wid, "quest")
	var giver := WikiTpl.find_field(tq, "giver")
	var ctx := WikiSource.Ctx.new(wid, cid, quest, tq)
	var all_people: Array = WikiSource.candidates(ctx, giver).map(func(x: Dictionary) -> String: return x["label"])
	check(all_people.has("Mara") and all_people.has("Bram"), "a living filter that is still empty does not filter")
	WikiSource.write(ctx, quest, WikiTpl.find_field(tq, "region"), ["wiki/" + str(north["id"])])
	Notes.save_note(quest)
	ctx = WikiSource.Ctx.new(wid, cid, Notes.get_note(str(quest["id"])), tq)
	var near: Array = WikiSource.candidates(ctx, giver).map(func(x: Dictionary) -> String: return x["label"])
	check(near.has("Mara") and not near.has("Bram"), "only people living in the region, over all levels (%s)" % [near])
	check(not near.has("Grauenfels"), "only the templates of the source")
	check(WikiSource.fits(ctx, giver, "wiki/" + str(mara["id"])) and not WikiSource.fits(ctx, giver, "wiki/" + str(bram["id"])), "fits() tells which values still pass")
	eq(WikiSource.candidates(ctx, giver, "ma").size(), 1, "search text")
	# values: wiki refs readable, others with dmc_ref_
	var q := Notes.get_note(str(quest["id"]))
	WikiSource.write(ctx, q, giver, ["wiki/" + str(mara["id"])])
	Notes.save_note(q)
	q = Notes.get_note(str(quest["id"]))
	eq(Wiki.field(q, "giver"), ["[[Mara]]"], "a wiki value is a wiki link under the relation key")
	eq(Wiki.links(q).filter(func(l: Dictionary) -> bool: return l["rel"] == "giver")[0]["id"], str(mara["id"]), "and a wiki relation")
	eq(WikiSource.read(ctx, q, giver), ["wiki/" + str(mara["id"])], "read back")
	var player := Model.player("Anna")
	Campaigns.save_player(player)
	var f_pl := {"key": "played_by", "type": "select", "multi": true, "sources": [{"kind": "players"}, {"kind": "options", "options": [["guest", "Guest"]]}]}
	WikiSource.write(ctx, q, f_pl, ["player/" + str(player["id"]), "opt/guest"])
	eq(Wiki.field(q, "played_by"), ["Anna", "guest"], "readable values in the frontmatter")
	eq(Wiki.field(q, "dmc_ref_played_by"), ["player/" + str(player["id"]), ""], "stable refs beside them")
	eq(WikiSource.read(ctx, q, f_pl), ["player/" + str(player["id"]), "opt/guest"], "read back by ref")
	WikiSource.write(ctx, q, f_pl, ["opt/guest"])
	check(not (q["extra"] as Dictionary).has("dmc_ref_played_by"), "no refs key when every value is plain")
	# "quest>region": a clue's place lies in the region of its quest
	var clue := page(wid, "clue", "Torn map")
	var tc := WikiTpl.get_tpl(wid, "clue")
	var cctx := WikiSource.Ctx.new(wid, cid, clue, tc)
	WikiSource.write(cctx, clue, WikiTpl.find_field(tc, "quest"), ["wiki/" + str(quest["id"])])
	Notes.save_note(clue)
	cctx = WikiSource.Ctx.new(wid, cid, Notes.get_note(str(clue["id"])), tc)
	var places: Array = WikiSource.candidates(cctx, WikiTpl.find_field(tc, "found_at")).map(func(x: Dictionary) -> String: return x["label"])
	check(places.has("Harbour") and places.has("Grauenfels") and not places.has("Eastwick"), "a path through a linked page (%s)" % [places])
	# reverse: "Ruled by" on a place edits the other side
	var tl := WikiTpl.get_tpl(wid, "location")
	var rulers := WikiTpl.find_field(tl, "rulers")
	var lctx := WikiSource.Ctx.new(wid, cid, town, tl)
	var others := WikiSource.write(lctx, Notes.get_note(str(town["id"])), rulers, ["wiki/" + str(bram["id"])])
	for o: Dictionary in others:
		Notes.save_note(o)
	check(Wiki.field(Notes.get_note(str(bram["id"])), "rules") == ["[[Grauenfels]]"], "a reverse field stores the relation on the other page")
	eq(WikiSource.read(WikiSource.Ctx.new(wid, cid, Notes.get_note(str(town["id"])), tl), Notes.get_note(str(town["id"])), rulers),
		["wiki/" + str(bram["id"])], "and reads it from there")
	# conditions
	var tagged := page(wid, "npc", "Cultist")
	tagged["tags"] = ["kult"]
	Notes.save_note(tagged)
	ctx = WikiSource.Ctx.new(wid, cid, Notes.get_note(str(quest["id"])), tq)
	var f_tag := {"key": "x", "type": "select", "sources": [WikiSource.clean_source({"kind": "wiki", "templates": ["npc"], "where": [{"op": "tag", "value": "#Kult"}]})]}
	eq(WikiSource.candidates(ctx, f_tag).map(func(x: Dictionary) -> String: return x["label"]), ["Cultist"], "tag condition")
	var f_not := {"key": "x", "type": "select", "sources": [{"kind": "wiki", "templates": ["npc"], "where": [{"field": "lives_in", "op": "within", "value": str(north["id"])}]}]}
	eq(WikiSource.candidates(ctx, f_not).map(func(x: Dictionary) -> String: return x["label"]), ["Mara"], "a field that lies within a page, any depth")
	var f_cat := {"key": "x", "type": "select", "sources": [{"kind": "wiki", "templates": [], "categories": ["places"], "where": []}]}
	var by_cat: Array = WikiSource.candidates(ctx, f_cat).map(func(x: Dictionary) -> String: return x["label"])
	check(by_cat.has("North") and by_cat.has("Harbour") and not by_cat.has("Mara"), "a whole category as source")
	var f_w := {"key": "x", "type": "select", "sources": [{"kind": "weather"}]}
	eq(WikiSource.candidates(ctx, f_w).size(), CalendarWeather.STATES.size(), "weather source")
	# values of the same field in other pages
	var i1 := page(wid, "npc", "V1", {"occupation": "Smith"})
	page(wid, "npc", "V2", {"occupation": "Smith"})
	var vctx := WikiSource.Ctx.new(wid, cid, i1, WikiTpl.get_tpl(wid, "npc"))
	eq(WikiSource.candidates(vctx, {"key": "occupation", "type": "select", "sources": [{"kind": "values"}]}).map(
		func(x: Dictionary) -> String: return x["ref"]), ["opt/Smith"], "earlier values, once")
	# cycles do not hang
	Wiki.add_link(north, "located_in", str(harbour["id"]))
	check(not WikiSource.Ctx.new(wid, cid).ancestors(str(harbour["id"])).has(str(harbour["id"])), "a circle of places ends")


func test_sections(wid: String) -> void:
	var tpl := WikiTpl.get_tpl(wid, "location")
	var body := "A grey town.\n\n> [!gm] Only for you\n> The mayor is a spy.\n\n## Features\n\nA bridge.\n\n## My notes\n\nMine."
	eq(WikiSections.key_of("Features", tpl), "f:features", "a field section by its English heading")
	eq(WikiSections.key_of("Besonderheiten", tpl), "f:features" if I18n.catalog("de").get("Features", "") == "Besonderheiten" else "", "and by its German one")
	eq(WikiSections.get_text(body, "f:features", tpl), "A bridge.", "read a field section")
	eq(WikiSections.get_text(body, "secret", tpl), "The mayor is a spy.", "the secret is the GM callout")
	var main := WikiSections.get_text(body, "body", tpl)
	check(main.contains("A grey town.") and main.contains("## My notes") and not main.contains("spy") and not main.contains("bridge"), "body: text and unknown headings, no secrets")
	var b2 := WikiSections.set_text(body, "body", "A GREY town.\n\n## My notes\n\nMine too.", tpl)
	check(b2.contains("A GREY town.") and b2.contains("The mayor is a spy.") and b2.contains("A bridge."), "writing the body keeps secrets and field sections")
	var b3 := WikiSections.set_text(b2, "f:rumours", "They say …", tpl)
	eq(WikiSections.get_text(b3, "f:rumours", tpl), "They say …", "a new field section")
	check(b3.contains("## " + I18n.t("Rumours")), "written with the heading of the app language")
	eq(WikiSections.get_text(WikiSections.set_text(b3, "f:rumours", "", tpl), "f:rumours", tpl), "", "an empty section goes away")
	# own tabs
	var n := page(wid, "location", "Tabtown")
	n["body"] = b3
	WikiSections.set_tab(n, "Handout", "For the table.")
	WikiSections.set_tab(n, "Plans", "Secret plans.")
	check(str(n["body"]).contains(WikiSections.MARKER), "own tabs below the marker")
	eq(WikiSections.tab_names(n), ["Handout", "Plans"], "own tabs in order")
	WikiSections.move_tab(n, "Plans", 0)
	eq(n["extra"][WikiSections.TABS_KEY], ["Plans", "Handout"], "the order is kept in dmc_tabs")
	check(WikiSections.rename_tab(n, "Handout", "Letter") and WikiSections.tab_text(n, "Letter") == "For the table.", "rename a tab")
	eq(WikiSections.remove_tab(n, "Plans"), "Secret plans.", "remove a tab (its text for undo)")
	eq(WikiSections.get_text(str(n["body"]), "f:features", tpl), "A bridge.", "sections above the marker stay")
	check(not WikiSections.get_text(str(n["body"]), "body", tpl).contains("For the table."), "tabs are not part of the body")
	WikiSections.set_tab_hidden(n, "tab:Letter", true)
	eq(WikiSections.hidden_tabs(n), ["tab:Letter"], "a tab hidden on this page")
	WikiSections.set_tab_hidden(n, "tab:Letter", false)
	check(not (n["extra"] as Dictionary).has(WikiSections.HIDDEN_KEY), "shown again")
	# checklists
	var md := WikiSections.checklist_md([{"text": "Find the map"}, {"text": "Ask Mara", "done": true}])
	eq(md, "- [ ] Find the map\n- [x] Ask Mara", "checklist as Markdown tasks")
	eq(WikiSections.checklist(WikiSections.toggle(md, 0, true)).map(func(x: Dictionary) -> bool: return x["done"]), [true, true], "tick a step")
	# wares
	var wmd := WikiSections.wares_md([{"item": "Rope", "price": "1 gp", "qty": "3"}, {"item": "Long|sword", "ref": "item/srd:item:longsword", "price": "15 gp", "qty": ""}])
	var rows := WikiSections.wares(wmd)
	eq(rows.size(), 2, "two wares")
	eq([rows[0]["item"], rows[0]["price"], rows[0]["qty"]], ["Rope", "1 gp", "3"], "a plain ware")
	eq([rows[1]["item"], rows[1]["ref"]], ["Long/sword", "item/srd:item:longsword"], "a ware with a link")


func test_knowledge(wid: String, cid: String) -> void:
	var tower := page(wid, "location", "Tower")
	var id := str(tower["id"])
	Wiki.set_known(cid, id, "rumour")
	Wiki.set_rumour(cid, id, "They say the tower is empty.")
	eq(Wiki.rumour(cid, id), "They say the tower is empty.", "a rumour text")
	eq(Wiki.known(cid, id), "rumour", "the old map still works")
	check(Wiki.set_held(cid, id, "f:dangers", true) and Wiki.set_held(cid, id, "tab:Letter", true), "hold sections back")
	eq(Wiki.held(cid, id), ["f:dangers", "tab:Letter"], "held")
	Wiki.set_held(cid, id, "f:dangers", false)
	eq(Wiki.held(cid, id), ["tab:Letter"], "give one free")
	var file: Dictionary = Store.read_json(App.ws("campaigns", cid, "wiki.json"))
	check(file.has("known") and file.has("rumour") and file.has("held"), "wiki.json v2: known, rumour, held")
	Wiki.set_rumour(cid, id, "")
	eq(Wiki.rumour(cid, id), "", "rumour text removed")


func test_type_links(wid: String, cid: String) -> void:
	var hedda := page(wid, "npc", "Hedda", {"dmc_npc": "oldnpc7"})
	var id := str(hedda["id"])
	var md := TypeLinks.make("Hedda [the brave]", "npc", id)
	eq(md, "[Hedda (the brave)](dmc:npc/%s)" % id, "a typed link")
	var l := TypeLinks.parse_md(md)
	eq([l["type"], l["id"], l["name"]], ["npc", id, "Hedda (the brave)"], "parsed back")
	var found := TypeLinks.find_all("Ask %s and [a goblin](dmc:monster/srd%%3Amonster%%3Agoblin)." % md)
	eq(found.map(func(x: Dictionary) -> String: return x["type"]), ["npc", "monster"], "every typed link in a text")
	eq(found[1]["id"], "srd:monster:goblin", "ids are URI decoded")
	eq(TypeLinks.to_ref("npc", id), "wiki/" + id, "a page link is a wiki ref")
	eq(TypeLinks.to_ref("monster", "srd:monster:goblin"), "monster/srd:monster:goblin", "a compendium link keeps its type")
	eq(TypeLinks.from_ref("wiki/" + id), ["npc", id], "a wiki ref gets the page's template")
	var r := TypeLinks.resolve("dmc:npc/oldnpc7")
	check(r["exists"] and r["id"] == id and r["type"] == "npc", "an old NPC link finds the page")
	eq(TypeLinks.modernize("dmc:npc/oldnpc7"), "dmc:npc/" + id, "and is rewritten")
	var pc := page(wid, "pc", "Thorin", {TypeLinks.CHARACTER_KEY: "char9"})
	eq(TypeLinks.modernize("dmc:character/char9"), "dmc:pc/" + str(pc["id"]), "an old character link becomes a pc link")
	hedda["extra"]["dmc_kind"] = "enemy"
	Notes.save_note(hedda)
	eq(TypeLinks.modernize("dmc:npc/" + id), "dmc:enemy/" + id, "a page whose template changed gets its new type")
	check(not TypeLinks.resolve("dmc:location/missing")["exists"], "a deleted page: exists false")
	eq(TypeLinks.resolve("dmc:template/npc")["kind"], "template", "template links")


func test_link_words(wid: String) -> void:
	check(LinkWords.types_of(wid, "nsc").has("npc") and LinkWords.types_of(wid, "NPC").has("npc"), "German and English words both count")
	check(LinkWords.types_of(wid, "monster").has("monster"), "compendium types have words")
	check(LinkWords.types_of(wid, "sitzung").has("session"), "app things have words")
	check(not LinkWords.types_of(wid, "gott").has("deity"), "switched-off templates have no words")
	var item := LinkWords.types_of(wid, "gegenstand")
	check(item.size() >= 2 and item[0] == "item" and item.has("magic_item"), "a word may name several types, wiki first (%s)" % [item])
	var q := LinkWords.split_query(wid, "nsc:Hed")
	eq([q["word"], q["types"][0], q["rest"]], ["nsc", "npc", "Hed"], "the slash query is split")
	eq(LinkWords.split_query(wid, "Hedda")["types"], [], "no colon: a plain search")
	var t := WikiTpl.get_tpl(wid, "x_schiff")
	t["words"] = {"de": ["schiff", "ort"]}
	WikiTpl.save_tpl(wid, t)
	check(LinkWords.types_of(wid, "schiff").has("x_schiff"), "own templates bring their words")
	check(LinkWords.clashes(wid, "x_schiff").has("ort"), "a word another type uses is reported")


func test_scope(wid: String, cid: String) -> void:
	var inn := page(wid, "location", "Grey Ox")
	var id := str(inn["id"])
	eq(WikiScope.scope_of(inn), "world", "a page in the world folder applies to the world")
	check(WikiScope.move(id, cid), "move to the campaign")
	var moved := Notes.get_note(id)
	eq([WikiScope.scope_of(moved), WikiScope.campaign_of(moved)], ["campaign", cid], "now it applies to the campaign")
	check(str(moved["path"]).contains("/campaigns/%s/notes/Wiki/" % cid), "the file lies in the campaign (%s)" % moved["path"])
	check(Wiki.pages(wid, "location").any(func(p: Dictionary) -> bool: return p["id"] == id), "still a page of the world")
	check(WikiScope.move(id, "") and WikiScope.scope_of(Notes.get_note(id)) == "world", "and back to the world")
	var other := Campaigns.create_campaign("Elsewhere")
	Wiki.set_world(str(other["id"]), str(Wiki.create_world("Far")["id"]))
	check(not WikiScope.move(id, str(other["id"])), "never into a campaign of another world")
	eq(WikiScope.default_scope(wid, "quest", cid), "campaign", "quests start in the campaign")
	eq(WikiScope.default_scope(wid, "npc", cid), "world", "NPCs in the world")
