extends Node
## The party table on the wiki's party page (WikiParty, wiki merge step D): every column computed like the old people
## view's party table, retired characters last and greyed, add an existing character, take one out, make a new one,
## the chip opens (or makes) the character's page, the players' view only reads, the page embeds the table and it
## follows the characters by itself.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_party_test.gd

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
	I18n.setup("en")
	get_window().size = Vector2i(1400, 900)
	var c := Campaigns.create_campaign("Party campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var p := Model.player("Lena")
	Campaigns.save_player(p)
	var ada := Model.character("Ada")
	ada.merge({"player_id": str(p["id"]), "species": "Dwarf", "class_name": "Fighter", "subclass": "Champion", "level": 5, "ac": 18,
		"hp": 23, "hp_max": 31, "hp_temp": 5, "passive_perception": 14, "darkvision": 12.0, "speed": 25, "spell_save_dc": 0,
		"languages": "Common, Dwarvish", "conditions": ["Prone", "Exhaustion 3"]}, true)
	Campaigns.save_character(ada)
	var bo := Model.character("Bo")
	bo.merge({"class_name": "Wizard", "level": 4, "ac": 12, "hp": 10, "hp_max": 22, "passive_perception": 11, "speed": 30,
		"spell_save_dc": 13, "status": "retired"}, true)
	Campaigns.save_character(bo)
	var cara := Model.character("Cara")
	cara["class_name"] = "Rogue"
	Campaigns.save_character(cara)
	var camp := Campaigns.get_campaign(cid)
	PeopleUtil.set_membership(camp, str(ada["id"]), true)
	PeopleUtil.set_membership(camp, str(bo["id"]), true)
	Campaigns.save_campaign(camp)
	test_values(cid, ada, bo)
	await test_table(wid, cid, ada, bo, cara)
	await test_players(wid, cid, ada)
	await test_page(wid, cid, ada)
	await test_empty(wid)
	print("wiki_party_test: %d failure(s)" % failures)


func test_values(cid: String, ada: Dictionary, bo: Dictionary) -> void:
	var v := WikiParty.values(Campaigns.get_character(str(ada["id"])), cid)
	eq(v["player"], "Lena", "player")
	eq(v["class"], "Dwarf · Fighter (Champion) 5", "species, class with the subclass, level")
	eq(v["ac"], "18", "armour class")
	eq(v["hp"], "23 / 31  (+5)", "hit points with temporary ones")
	eq(v["perception"], "14", "passive perception")
	eq(v["darkvision"], "60 ft", "darkvision (12 cells)")
	eq(v["speed"], "25 ft", "speed")
	eq(v["dc"], "—", "no spell save DC")
	eq(v["languages"], "Common, Dwarvish", "languages")
	eq(v["conditions"], "Prone, Exhaustion 3", "conditions by their labels")
	var w := WikiParty.values(Campaigns.get_character(str(bo["id"])), cid)
	eq([w["player"], w["class"], w["darkvision"], w["dc"], w["languages"], w["conditions"]], ["No player", "Wizard 4", "—", "13", "—", "—"],
		"a character without player, darkvision, languages and conditions")
	eq(WikiParty.stats_text(cid), "1 active · avg. level 5 · lowest passive perception 14 · 1 with darkvision", "the line above the table (active ones)")


func _texts(root: Node) -> Array:
	var out: Array = []
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is Button:
			out.append((n as Button).text)
	return out


func test_table(wid: String, cid: String, ada: Dictionary, bo: Dictionary, cara: Dictionary) -> void:
	var t := WikiParty.table(cid, "", wid)
	add_child(t)
	await frames(2)
	var grid := t.find_child("PartyGrid", true, false) as GridContainer
	check(grid != null, "the table")
	if grid == null:
		return
	eq(grid.columns, 11, "10 columns + the remove button for the GM")
	eq(grid.get_child_count(), 11 * 3, "a header row and two characters")
	var texts := _texts(grid)
	for h: String in ["CHARACTER", "CLASS", "AC", "HP", "PERC.", "DARKV.", "SPEED", "DC", "LANGUAGES", "CONDITIONS"]:
		check(texts.has(h), "header %s" % h)
	for key: String in ["player", "class", "ac", "hp", "perception", "darkvision", "speed", "languages", "conditions"]:
		var val := str(WikiParty.values(Campaigns.get_character(str(ada["id"])), cid)[key])
		check(texts.has(val), "Ada's %s shows: %s" % [key, val])
	check(texts.has("13") and texts.has("No player"), "Bo's spell save DC and no player")
	var ada_row := t.find_child("Who_" + str(ada["id"]), true, false) as Control
	var bo_row := t.find_child("Who_" + str(bo["id"]), true, false) as Control
	check(ada_row != null and bo_row != null and ada_row.get_parent() == grid and ada_row.get_index() < bo_row.get_index(), "the retired character comes last")
	var bo_chip := t.find_child("Char_" + str(bo["id"]), true, false) as Button
	check(bo_chip != null and bo_chip.text.contains("(Retired)"), "…with its state")
	check(ada_row != null and (ada_row.find_child("Player", true, false) as Label).text == "Lena", "the player below the character")
	var cond: Label = grid.get_child(ada_row.get_index() + 8) as Label if ada_row != null else null
	check(cond != null and cond.text == "Prone, Exhaustion 3" and cond.tooltip_text == cond.text, "conditions in their column with the full text as tooltip")
	check(t.find_child("AddCharacter", true, false) != null and t.find_child("NewCharacter", true, false) != null, "GM: add and new")
	# add an existing character
	var add := t.addable()
	check(add.any(func(a: Array) -> bool: return str(a[1]) == str(cara["id"])) and not add.any(func(a: Array) -> bool: return str(a[1]) == str(ada["id"])),
		"only characters outside the campaign can be added")
	WikiParty.set_member(cid, str(cara["id"]), true)
	check(PeopleUtil.is_member(Campaigns.get_campaign(cid), str(cara["id"])), "added to the campaign")
	await frames(2)
	check(t.find_child("Char_" + str(cara["id"]), true, false) != null, "the table follows by itself")
	# take one out
	var rm := t.find_child("Remove_" + str(cara["id"]), true, false) as Button
	check(rm != null, "a remove button per row")
	if rm != null:
		rm.pressed.emit()
	check(not PeopleUtil.is_member(Campaigns.get_campaign(cid), str(cara["id"])), "taken out of the campaign")
	await frames(2)
	check(t.find_child("Char_" + str(cara["id"]), true, false) == null, "…and out of the table")
	# the chip makes the missing page and opens it
	var opened: Array = []
	t.open_page.connect(func(id: String) -> void: opened.append(id))
	eq(TypeLinks.page_of_character(str(ada["id"])), "", "Ada has no page yet")
	(t.find_child("Char_" + str(ada["id"]), true, false) as Button).pressed.emit()
	var pid := TypeLinks.page_of_character(str(ada["id"]))
	check(not pid.is_empty() and opened == [pid], "the chip made the page and opened it (%s)" % str(opened))
	var pg := Notes.get_note(pid)
	check(Wiki.kind_of(pg) == "pc" and Wiki.world_id_of(pg) == wid and str(pg.get("campaign", "")) == cid, "…a pc page of the world in the campaign")
	await frames(2)
	(t.find_child("Char_" + str(ada["id"]), true, false) as Button).pressed.emit()
	eq(opened, [pid, pid], "the second click opens the same page")
	eq(TypeLinks.page_of_character(str(ada["id"])), pid, "…no second page")
	# a new character
	var n := WikiParty.make_character(wid, cid, "Dorn")
	check(not n.is_empty() and Wiki.kind_of(n) == "pc" and Wiki.world_id_of(n) == wid, "a new character page")
	var dorn := Campaigns.get_character(str(Wiki.field(n, TypeLinks.CHARACTER_KEY)))
	check(not dorn.is_empty() and str(dorn["name"]) == "Dorn" and PeopleUtil.is_member(Campaigns.get_campaign(cid), str(dorn["id"])), "…with its character in the campaign")
	await frames(2)
	check(t.find_child("Char_" + str(dorn["id"]), true, false) != null, "…and in the table")
	WikiParty.set_member(cid, str(dorn["id"]), false)
	t.queue_free()
	await frames(1)


func test_players(wid: String, cid: String, ada: Dictionary) -> void:
	var bo_less := Model.character("Eik")
	Campaigns.save_character(bo_less)
	WikiParty.set_member(cid, str(bo_less["id"]), true)
	var t := WikiParty.table(cid, cid, wid)
	add_child(t)
	await frames(2)
	var grid := t.find_child("PartyGrid", true, false) as GridContainer
	check(grid != null and grid.columns == 10, "players: the 10 columns, no remove")
	check(t.find_child("AddCharacter", true, false) == null and t.find_child("NewCharacter", true, false) == null, "players: no actions")
	check(t.find_children("Remove_*", "", true, false).is_empty(), "players: no remove buttons")
	check(_texts(t).has("Prone, Exhaustion 3"), "players: the values are there")
	var opened: Array = []
	t.open_page.connect(func(id: String) -> void: opened.append(id))
	(t.find_child("Char_" + str(bo_less["id"]), true, false) as Button).pressed.emit()
	check(opened.is_empty() and TypeLinks.page_of_character(str(bo_less["id"])).is_empty(), "players: a character without page makes none")
	(t.find_child("Char_" + str(ada["id"]), true, false) as Button).pressed.emit()
	eq(opened, [TypeLinks.page_of_character(str(ada["id"]))], "players: a character's page opens")
	WikiParty.set_member(cid, str(bo_less["id"]), false)
	t.queue_free()
	await frames(1)


func test_page(wid: String, cid: String, ada: Dictionary) -> void:
	var party := WikiMerge.make_party(cid)
	check(not party.is_empty() and Wiki.kind_of(party) == "party", "the party page")
	var page := WikiPage.new()
	page.size = Vector2(1100, 800)
	add_child(page)
	page.show_page(Notes.get_note(str(party["id"])), "", cid)
	await frames(2)
	var tables := page.find_children("*", "WikiParty", true, false)
	check(tables.size() == 1, "the page embeds the table")
	if tables.is_empty():
		page.queue_free()
		return
	var t := tables[0] as WikiParty
	check(t.find_child("AddCharacter", true, false) != null, "GM page: the actions")
	var opened: Array = []
	page.open_page.connect(func(id: String) -> void: opened.append(id))
	(t.find_child("Char_" + str(ada["id"]), true, false) as Button).pressed.emit()
	eq(opened, [TypeLinks.page_of_character(str(ada["id"]))], "the page passes the chip on")
	# live: a hit point change shows without rebuilding the page (also while editing)
	var ch := Campaigns.get_character(str(ada["id"]))
	ch["hp"] = 7
	Campaigns.save_character(ch)
	await frames(2)
	check(_texts(t).has("7 / 31  (+5)"), "the table follows the hit points by itself")
	# players' view
	Wiki.set_known(cid, str(party["id"]), "known")
	page.show_page(Notes.get_note(str(party["id"])), cid, cid)
	await frames(2)
	tables = page.find_children("*", "WikiParty", true, false)
	check(tables.size() == 1 and (tables[0] as Node).find_child("AddCharacter", true, false) == null, "players' view of the page: the table without actions")
	page.queue_free()
	await frames(1)


func test_empty(wid: String) -> void:
	var c := Campaigns.create_campaign("Lonely", wid)
	var t := WikiParty.table(str(c["id"]), "", wid)
	add_child(t)
	await frames(2)
	check(t.find_child("PartyGrid", true, false) == null and _texts(t).has("No characters in this campaign yet."), "an empty party")
	check(t.find_child("AddCharacter", true, false) != null, "…the GM can still add one")
	t.queue_free()
	await frames(1)
