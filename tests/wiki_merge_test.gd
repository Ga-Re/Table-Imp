extends Node
## Wiki merge E2: migration steps 5–9 (docs/PLAN-wiki-merge.md §5), backup, report, undo.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_merge_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


## A page as an older app version wrote it.
func old_page(wid: String, kind: String, title: String, body: String = "", extra: Dictionary = {}) -> Dictionary:
	var n := Wiki.create_page(wid, "note", title, body)
	n["extra"]["dmc_kind"] = kind
	n["extra"].merge(extra, true)
	Notes.save_note(n)
	return Notes.get_note(str(n["id"]))


func run() -> void:
	WikiMigrate.set_step(4)
	WikiMerge.set_paused(false)
	# ---- an old workspace
	var c := Campaigns.create_campaign("Old campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var w := Wiki.get_world(wid)
	w["kinds"] = [{"key": "own_ship", "label": "Ship", "icon": "anchor", "folder": "Ship", "fields": [{"key": "crew", "label": "Crew", "type": "line"},
		{"key": "kind", "label": "Kind", "type": "choice", "options": [["cog", "Cog"]]}]}]
	w["templates"] = {"quest": "## Hook\n\n## Twist\n", "place": "## Sights\n"}
	Wiki.save_world(w)
	var region := old_page(wid, "place", "Brebisch", "Hills.", {"category": "region"})
	var town := old_page(wid, "place", "Grauenfels", "A grey town.\n\n## Sights\n\nThe bridge.", {"category": "town"})
	var mill := old_page(wid, "place", "Mill")
	var ship := old_page(wid, "own_ship", "Heron", "", {"crew": "12"})
	var god := old_page(wid, "deity", "Ilmater", "## Teachings\n\nBear pain.\n\n## Myths\n\nThe broken god.")
	var ev := old_page(wid, "event", "Flood", "", {"when": "1023"})
	var ev2 := old_page(wid, "event", "Fire", "", {"when": "spring"})
	var npc := NpcStore.create("Mara", {"world_id": wid, "campaign_ids": [cid], "voice": "Raspy", "appearance": "Tall."})
	var mara_id := str(NpcStore.get_npc(str(npc["id"]))["page_id"])
	var mara := Notes.get_note(mara_id)
	mara["extra"]["ally"] = ["[[Grauenfels]]"]
	mara["extra"]["enemy"] = ["[[Nobody]]"]
	Notes.save_note(mara)
	var player := Model.player("Anna")
	Campaigns.save_player(player)
	var ch := Model.character("Thorin")
	ch["player_id"] = str(player["id"])
	ch["notes"] = "Likes cats."
	Campaigns.save_character(ch)
	c = Campaigns.get_campaign(cid)
	(c["character_ids"] as Array).append(str(ch["id"]))
	Campaigns.save_campaign(c)
	var lone := Model.character("Lone")
	Campaigns.save_character(lone)
	var s := CampaignOps.create_session(cid, "One")
	var free := Notes.create_note("", "Ideas", {"body": "See [[Grauenfels]] and [[Nowhere]]. ![[pic.png]]\n\n```\n[[Grauenfels]]\n```\n[[Grauenfels|the town]] [[Grauenfels#Sights]]"})
	var sess := Notes.create_note(cid, "Prep", {"type": "session", "session": str(s["id"]), "body": "Meet [Mara](dmc:npc/%s). Visit [[Mill]]." % npc["id"]})
	var dbl := Notes.create_note(cid, "Mill", {"type": "location", "body": "Old notes."})
	var cnote := Notes.create_note(cid, "Hooks", {"body": "[[Grauenfels]]"})
	# ---- run
	var steps := WikiMigrate.run()
	eq(steps, [5, 6, 7, 8, 9, 10], "the merge steps run once")
	eq(WikiMigrate.run(), [], "a second start does nothing")
	# step 5
	var keys := WikiTpl.keys(wid)
	check(keys.has("x_ship"), "own kind -> own template")
	var tship := WikiTpl.get_tpl(wid, "x_ship")
	eq(WikiTpl.field_keys(tship), ["crew", "kind"], "fields kept 1:1")
	eq(tship["fields"][1]["type"], "select", "choice -> select")
	eq(Wiki.kind_of(Notes.get_note(str(ship["id"]))), "x_ship", "its pages follow")
	eq(Wiki.field(Notes.get_note(str(ship["id"])), "crew"), "12", "values stay")
	eq(WikiTpl.get_tpl(wid, "quest")["start"], "## Hook\n\n## Twist\n", "old Markdown template -> start text")
	check(Wiki.get_world(wid)["kinds"].is_empty() and Wiki.get_world(wid)["templates"].is_empty(), "old kinds and templates gone")
	# step 6
	eq(Wiki.kind_of(Notes.get_note(str(region["id"]))), "region", "region")
	eq(str((Notes.get_note(str(region["id"]))["extra"] as Dictionary).get("dmc_kind")), "region", "stored as region")
	check(str(Notes.get_note(str(region["id"]))["folder"]).ends_with("/Regions"), "regions move to Regions/")
	eq(str(Notes.get_note(str(town["id"]))["extra"]["dmc_kind"]), "location", "place -> location")
	eq(WikiSections.get_text(str(Notes.get_note(str(town["id"]))["body"]), "f:features", WikiTpl.get_tpl(wid, "location")), "The bridge.", "old headings are sections")
	check(WikiTpl.is_on(wid, "deity"), "a used template is switched on")
	eq(WikiSections.get_text(str(Notes.get_note(str(god["id"]))["body"]), "f:commandments", WikiTpl.get_tpl(wid, "deity")), "Bear pain.", "teachings")
	eq([Wiki.field(Notes.get_note(str(ev["id"])), "year"), Wiki.field(Notes.get_note(str(ev2["id"])), "date")], [1023, "spring"], "when -> year / date")
	mara = Notes.get_note(mara_id)
	eq(Wiki.field(mara, "voice"), "Raspy", "a one-line voice is a field")
	check(not str(mara["body"]).contains("Raspy"), "and no section")
	eq(NpcStore.get_npc(str(npc["id"]))["voice"], "Raspy", "the NPC still has its voice")
	check(not (mara["extra"] as Dictionary).has("ally") and not (mara["extra"] as Dictionary).has("enemy"), "old relations leave the frontmatter")
	var rels := WikiRelations.of_page(mara)
	eq(rels.map(func(r: Dictionary) -> String: return "%s:%s:%s" % [r["kind"], r["name"], r["id"]]), ["ally:Grauenfels:%s" % town["id"], "enemy:Nobody:"], "-> the section Relations")
	# step 7
	var thorin := Campaigns.get_character(str(ch["id"]))
	var pc := Notes.get_note(str(thorin.get("page_id", "")))
	check(not pc.is_empty() and Wiki.kind_of(pc) == "pc" and str(pc["campaign"]) == cid, "a pc page in the campaign")
	eq([Wiki.field(pc, "player"), Wiki.field(pc, "dmc_ref_player")], ["Anna", "player/" + str(player["id"])], "with its player")
	check(str(pc["body"]).contains("Likes cats."), "the character's notes are its text")
	var lp := Notes.get_note(str(Campaigns.get_character(str(lone["id"])).get("page_id", "")))
	check(not lp.is_empty() and Wiki.world_id_of(lp) == str(Wiki.general_world()["id"]), "without campaign: the world General")
	check(not WikiMerge.party_page(cid).is_empty(), "every campaign gets a party page")
	# step 8
	var fn := Notes.get_note(str(free["id"]))
	eq([Wiki.kind_of(fn), Wiki.world_id_of(fn)], ["note", str(Wiki.general_world()["id"])], "a free note -> note of the world General")
	var sn := Notes.get_note(str(sess["id"]))
	eq([Wiki.kind_of(sn), Wiki.world_id_of(sn), Wiki.field(sn, "dmc_ref_session")], ["session_note", wid, "session/" + str(s["id"])], "session note")
	eq(Wiki.kind_of(Notes.get_note(str(cnote["id"]))), "note", "a campaign note -> note")
	check(str(Notes.get_note(str(dbl["id"]))["body"]).contains("(dmc:location/%s)" % mill["id"]), "a location note gets a link to the page")
	var rep := WikiMerge.report()
	check(not rep.is_empty() and not bool(rep["seen"]), "a report")
	var kinds: Array = (rep["entries"] as Array).map(func(e: Dictionary) -> String: return e["kind"])
	check(kinds.has("duplicate"), "possible doubles are reported")
	# step 9
	var ft := str(Notes.get_note(str(free["id"]))["body"])
	check(ft.contains("[[Nowhere]]") and ft.contains("![[pic.png]]") and ft.contains("[[Grauenfels#Sights]]"), "missing, pictures and headings stay: %s" % ft)
	check(ft.contains("```\n[[Grauenfels]]\n```"), "code stays")
	check(ft.contains("See [[Grauenfels]]"), "a page of another world is not linked")
	var ct := str(Notes.get_note(str(cnote["id"]))["body"])
	eq(ct, "[Grauenfels](dmc:location/%s)" % town["id"], "[[Title]] -> typed link")
	var st := str(Notes.get_note(str(sess["id"]))["body"])
	check(st.contains("[Mara](dmc:npc/%s)" % mara_id), "old NPC link -> page link: %s" % st)
	check(st.contains("[[Mill]]"), "an ambiguous title stays")
	check(kinds.has("ambiguous") and kinds.has("missing"), "and both are reported")
	# ---- rename follows typed links and select fields
	var t2 := Notes.get_note(str(town["id"]))
	Wiki.watch(wid)
	t2["title"] = "Greyfels"
	Notes.save_note(t2)
	check(str(Notes.get_note(str(cnote["id"]))["body"]).begins_with("[Greyfels](dmc:location/"), "a rename updates the link text")
	# ---- undo
	check(WikiMerge.undo(), "undo")
	check(WikiMerge.paused() and WikiMigrate.step() == 4, "the merge waits after undo")
	eq(str(Notes.get_note(str(region["id"]))["extra"].get("dmc_kind")), "place", "the old pages are back")
	check(not Notes.has_note(str(pc["id"])), "made pages are gone")
	eq(Wiki.get_world(wid)["kinds"].size(), 1, "the old world is back")
	eq(WikiMigrate.run(), [], "nothing runs while paused")
	eq(WikiMerge.resume(), [5, 6, 7, 8, 9, 10], "resume runs it again")
	check(not Notes.get_note(str(Campaigns.get_character(str(ch["id"])).get("page_id", ""))).is_empty(), "pages again")
	print("wiki_merge_test: %d failure(s)" % failures)
