extends Node
## Links in texts (/ menu), hover cards, windows, NPC actions, damage in the session log.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/links_test.gd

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


func key(c: Control, code: Key, unicode: int = 0) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.unicode = unicode
	e.pressed = true
	if c is RichEditor:
		c.call("_key", e)
	else:
		c.gui_input.emit(e)
		if unicode > 0 and c is LineEdit:
			(c as LineEdit).insert_text_at_caret(String.chr(unicode))
			(c as LineEdit).text_changed.emit((c as LineEdit).text)


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("World")
	var cid := str(c["id"])
	var ch := Model.character("Thalia")
	Campaigns.save_character(ch)
	c["character_ids"] = [ch["id"]]
	Campaigns.save_campaign(c)
	var npc := NpcStore.create("Old Mara", {"campaign_ids": [cid], "occupation": "Ferrywoman"})
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Ferry at night")
	var img := App.cache_dir("links_test").path_join("w.png")
	Image.create(400, 200, false, Image.FORMAT_RGB8).save_png(img)
	var mid := str(Atlas.add_map(cid, str(Library.import_file(img).get("id", "")))["id"])
	var place := Atlas.add_place(cid, mid, Vector2(0.5, 0.5), "Mara's Ferry")
	place["description"] = "A rope ferry."
	Notes.create_note(cid, "Ferry rules", {"body": "No fare after dark."})
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	# ---- links
	var h := AppLinks.href("place", cid + "/" + str(place["id"]))
	eq(AppLinks.parse(h), {"kind": "place", "cid": cid, "id": str(place["id"])}, "place link")
	eq(AppLinks.parse(AppLinks.href("cmp", "srd:spell:fire ball")), {"kind": "cmp", "id": "srd:spell:fire ball"}, "ids with : and spaces")
	eq(AppLinks.parse("https://x"), {}, "web links are not ours")
	var titles := func(q: String) -> Array: return AppLinks.search(q, cid).map(func(r: Dictionary) -> String: return r["title"])
	check(titles.call("mar").has("Old Mara") and titles.call("mar").has("Mara's Ferry"), "search finds NPCs and places (%s)" % [titles.call("mar")])
	eq(titles.call("thal"), ["Thalia"], "characters")
	check(titles.call("ferry").has("Ferry at night") and titles.call("ferry").has("Ferry rules"), "scenes and notes")
	var r := AppLinks.resolve(h)
	check(bool(r["exists"]) and r["title"] == "Mara's Ferry" and str(r["md"]).contains("rope ferry"), "resolve a place")
	check(not bool(AppLinks.resolve(AppLinks.href("npc", "gone"))["exists"]), "a deleted thing")
	check(AppLinks.card(AppLinks.href("npc", str(npc["id"]))) != null and AppLinks.card("https://x") == null, "cards only for our links")
	var d := AppLinks.show(self, AppLinks.href("npc", str(npc["id"])))
	check(d != null, "window of an NPC")
	d.queue_free()
	# ---- the slash menu in the rich editor
	var ed := MarkdownEditor.new()
	ed.size = Vector2(700, 400)
	add_child(ed)
	ed.set_view("rich")
	await frames()
	var rich := ed.get_rich_editor()
	rich.grab_focus()
	for chr in "Ask /":
		key(rich, KEY_NONE, chr.unicode_at(0))
	await frames()
	var slash := LinkSlash.of(rich)
	check(slash.is_open(), "/ opens the menu")
	for chr in "mara":
		key(rich, KEY_NONE, chr.unicode_at(0))
	await frames()
	key(rich, KEY_DOWN)
	key(rich, KEY_ENTER)
	await frames()
	ed.flush()
	check(not slash.is_open() and ed.text.begins_with("Ask [") and ed.text.contains("](dmc:"), "Enter puts in a link: %s" % ed.text)
	ed.text = "Path: "
	rich.document.set_caret(rich.document.doc_end())
	for chr in "x /thal":
		key(rich, KEY_NONE, chr.unicode_at(0))
	await frames()
	key(rich, KEY_ESCAPE)
	check(not slash.is_open() and rich.get_markdown().ends_with("/thal"), "Esc leaves the text as it is")
	ed.text = "a/b"
	rich.document.set_caret(rich.document.doc_end())
	key(rich, KEY_NONE, "/".unicode_at(0))
	await frames()
	check(not slash.is_open(), "a / inside a word is a slash")
	# a click on the link opens its window instead of putting the caret there
	ed.text = "[Thalia](%s)" % AppLinks.href("character", str(ch["id"]))
	await frames(2)
	var got := []
	ed.link_clicked.connect(func(m: String) -> void: got.append(m))
	check(rich._opens_on_click({"href": AppLinks.href("character", "x")}) and not rich._opens_on_click({"href": "https://x"}), "our links and notes open with a plain click")
	ed.queue_free()
	# ---- the session log: plain names in the field, links in the entry
	SessionLog.start(cid, str(s["id"]))
	var panel := SessionLogPanel.new()
	panel.campaign_id = cid
	panel.session_id = str(s["id"])
	panel.size = Vector2(500, 500)
	add_child(panel)
	await frames()
	var input: LineEdit = panel.get("_input")
	input.grab_focus()
	for chr in "/thal":
		key(input, KEY_NONE, chr.unicode_at(0))
	await frames()
	var ls := LinkSlash.of(input)
	check(ls.is_open(), "the log input has the menu")
	key(input, KEY_ENTER)
	await frames()
	input.insert_text_at_caret("opens a chest")
	eq(input.text, "Thalia opens a chest", "plain name in the field")
	panel.call("_add_manual")
	var last: Dictionary = SessionLog.entries(cid, str(s["id"])).back()
	eq(str(last["text"]), "[Thalia](%s) opens a chest" % AppLinks.href("character", str(ch["id"])), "the entry links the character")
	eq(SessionLogPanel.links_in(str(last["text"])).size(), 1, "links of an entry")
	panel.queue_free()
	# ---- NPC actions
	npc = NpcStore.get_npc(str(npc["id"]))
	var show_place := NpcActions.blank("place")
	show_place["place"] = cid + "/" + str(place["id"])
	show_place["status"] = "rumour"
	var give := NpcActions.blank("give")
	give["items"] = "Rope (50 ft)\nLantern"
	give["gold"] = 12.0
	var quest := NpcActions.blank("quest")
	quest["title"] = "The lost ferry bell"
	npc["actions"] = [show_place, give, quest]
	NpcStore.save(npc)
	eq(NpcActions.label(show_place), "Shows the way to Mara's Ferry", "automatic label")
	NpcActions.run(self, str(npc["id"]), str(show_place["id"]))
	eq(Atlas.status(Atlas.get_place(cid, str(place["id"]))), "rumour", "the place is a rumour for the players now")
	var before := SessionLog.entries(cid, str(s["id"])).size()
	NpcActions.give_to(Campaigns.get_character(str(ch["id"])), give, cid)
	var hero := Campaigns.get_character(str(ch["id"]))
	check(str(hero["notes"]).contains("- Lantern") and CampaignMoney.worth(CampaignMoney.coins(cid), CampaignMoney.character_purse(hero, cid)) >= 1200.0, "items into the notes, gold into the purse")
	NpcActions.run(self, str(npc["id"]), str(quest["id"]))
	var qn := Notes.list_notes(cid).filter(func(n: Dictionary) -> bool: return n["title"] == "The lost ferry bell")
	check(qn.size() == 1 and str(qn[0]["type"]) == "quest" and NpcStore.get_npc(str(npc["id"]))["note_ids"].has(qn[0]["id"]), "a quest note, linked with the NPC")
	check(SessionLog.entries(cid, str(s["id"])).size() > before, "written to the log")
	eq(NpcStore.get_npc(str(npc["id"]))["actions"][0]["used"], 1, "counted")
	# ---- damage of a character on an enemy during its turn
	Play.start_scene(sc)
	await frames(3)
	Play.initiative.clear()
	Play.initiative.add_character(Campaigns.get_character(str(ch["id"])))
	Play.initiative.round_no = 1
	Play.initiative.turn = 0
	var goblin := {"id": "", "key": "goblin2", "name": "Goblin 2", "kind": "monster"}
	var n0 := SessionLog.entries(cid, str(s["id"])).size()
	SessionLog.hp_event(goblin, 20, 14, 20)
	var hit: Dictionary = SessionLog.entries(cid, str(s["id"])).filter(func(e: Dictionary) -> bool: return e["kind"] == "damage").back()
	eq(str(hit["text"]), "[Thalia](%s) deals 6 damage to Goblin 2" % AppLinks.href("character", str(ch["id"])), "damage of the character whose turn it is")
	SessionLog.hp_event(goblin, 14, 10, 20)
	SessionLog.hp_event(goblin, 10, 12, 20)
	var hits := SessionLog.entries(cid, str(s["id"])).filter(func(e: Dictionary) -> bool: return e["kind"] == "damage")
	check(hits.size() == 1 and str(hits[0]["text"]).contains("deals 8 damage"), "quick hits are one entry, a quick heal corrects it (%s)" % [hits.map(func(e: Dictionary) -> String: return e["text"])])
	Play.initiative.round_no = 0
	SessionLog.hp_event({"id": "", "key": "goblin3", "name": "Goblin 3", "kind": "monster"}, 20, 10, 20)
	eq(SessionLog.entries(cid, str(s["id"])).filter(func(e: Dictionary) -> bool: return e["kind"] == "damage").size(), 1, "outside of a fight nobody is named")
	check(SessionLog.entries(cid, str(s["id"])).size() > n0, "")
	Play.stop()
	SessionLog.end(cid, str(s["id"]))
	await frames()
	print("links_test: %d failure(s)" % failures)
