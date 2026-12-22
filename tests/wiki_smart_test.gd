extends Node
## Smart folders of the wiki (WikiSmart, WikiSmartEditor; decided 21 Dec 2026): rules with AND / OR groups and "not",
## "lies in" at any depth, numbers read from text, applies to / known by the current campaign, the players' view, the
## category limit, a folder from the list's filter, storage in the world file, the cache, speed on ~400 entries and the
## rule dialog.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_smart_test.gd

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
	test_numbers()
	var d := _seed()
	test_rules(d)
	test_groups(d)
	test_campaign(d)
	test_players(d)
	test_players_sight(d)
	test_category_limit(d)
	test_from_filter(d)
	test_all_campaigns(d)
	test_storage(d)
	test_undo_order(d)
	test_cache(d)
	test_describe(d)
	test_speed()
	await test_dialog(d)
	await test_dialog_fit(d)
	print("wiki_smart_test: %d failure(s)" % failures)

# ================================================================ seeding

func _page(wid: String, kind: String, title: String, extra: Dictionary = {}, body: String = "", tags: Array = [], cid: String = "") -> String:
	var n := Wiki.create_page(wid, kind, title, body)
	var full := Notes.get_note(str(n["id"]))
	for k: String in extra:
		full["extra"][k] = extra[k]
	if not tags.is_empty():
		full["tags"] = tags
	Notes.save_note(full)
	if not cid.is_empty():
		check(WikiScope.move(str(n["id"]), cid), "%s moves into its campaign" % title)
	return str(n["id"])


func _seed() -> Dictionary:
	var c1 := Campaigns.create_campaign("Smart A")
	var cid1 := str(c1["id"])
	var wid := str(Wiki.world_of(cid1)["id"])
	var c2 := Campaigns.create_campaign("Smart B", wid)
	var cid2 := str(c2["id"])
	eq(str(Wiki.world_of(cid2).get("id", "")), wid, "the second campaign plays in the same world")
	var d := {"wid": wid, "cid1": cid1, "cid2": cid2}
	d["R"] = _page(wid, "region", "Schwertküste")
	d["N"] = _page(wid, "location", "Neverwinter", {"category": "town", "located_in": ["[[Schwertküste]]"], "population": 12000})
	d["H"] = _page(wid, "location", "Hafenviertel", {"located_in": ["[[Neverwinter]]"], "population": "ca. 800"})
	d["G"] = _page(wid, "location", "Grauenfels", {"category": "town", "located_in": ["[[Schwertküste]]"], "population": "ca. 12.000"})
	d["K"] = _page(wid, "location", "Kleinbach", {"category": "village", "population": "350"})
	d["T"] = _page(wid, "location", "Tiefwasser", {"category": "city", "population": "1.500.000 (Schätzung)"})
	d["mara"] = _page(wid, "npc", "Mara", {"lives_in": ["[[Hafenviertel]]"], "attitude": "friendly"}, "Mara sells rope.", ["trader"])
	d["bram"] = _page(wid, "npc", "Bram", {"lives_in": ["[[Neverwinter]]"]}, "Bram fishes.\n\n> [!gm] Secret\n> Bram is the Geheimwort spy.\n")
	d["cora"] = _page(wid, "npc", "Cora", {"lives_in": ["[[Grauenfels]]"]}, "", ["trader", "guild"])
	d["vex"] = _page(wid, "enemy", "Vex", {"lives_in": ["[[Neverwinter]]"]})
	d["dax"] = _page(wid, "npc", "Dax", {}, "", ["guild"], cid1)
	d["eli"] = _page(wid, "npc", "Eli", {}, "", [], cid2)
	d["quest"] = _page(wid, "quest", "Harbour trouble", {"quest_place": ["[[Neverwinter]]"]})
	d["item"] = _page(wid, "item", "Old anchor", {"located_in": ["[[Neverwinter]]"]})
	Wiki.set_known(cid1, d["mara"], "known")
	Wiki.set_known(cid1, d["bram"], "rumour")
	Wiki.set_known(cid1, d["dax"], "known")
	Wiki.set_known(cid2, d["cora"], "known")
	Wiki.set_known(cid2, d["eli"], "known")
	return d


## A folder dictionary (not saved).
func _f(cat: String, items: Array, mode: String = "and") -> Dictionary:
	return {"name": "T", "category": cat, "rules": {"mode": mode, "not": false, "items": items}}


func _r(field: String, op: String, value: Variant, negate: bool = false) -> Dictionary:
	return {"field": field, "op": op, "value": value, "not": negate}


func _titles(wid: String, folder: Variant, cid: String, players: String = "", all: bool = false) -> Array:
	return WikiSmart.pages(wid, folder, cid, players, all).map(func(p: Dictionary) -> String: return str(p["title"]))

# ================================================================ tests

func test_numbers() -> void:
	eq(WikiSmart.number_of("ca. 12.000"), 12000.0, "German thousands dots")
	eq(WikiSmart.number_of("12,000"), 12000.0, "English thousands comma")
	eq(WikiSmart.number_of("2,75"), 2.75, "decimal comma")
	eq(WikiSmart.number_of("1.5"), 1.5, "decimal dot")
	eq(WikiSmart.number_of("1.500.000 (Schätzung)"), 1500000.0, "several groups and a note")
	eq(WikiSmart.number_of("1.234,5"), 1234.5, "both separators")
	eq(WikiSmart.number_of("1'200"), 1200.0, "apostrophe groups")
	eq(WikiSmart.number_of("-3 Grad"), -3.0, "a minus")
	eq(WikiSmart.number_of(5000), 5000.0, "numbers stay")
	eq(WikiSmart.number_of("viele"), null, "no number")
	eq(WikiSmart.number_of(""), null, "empty")
	eq(WikiSmart.number_of("Jahr 1492 DR."), 1492.0, "a number inside text")
	eq(WikiSmart.number_of("800 2 Dörfer"), 800.0, "a space before a short group does not join two numbers")
	eq(WikiSmart.number_of("1,2 Mio."), 1200000.0, "a word that multiplies")
	# one reader for the whole app: the rules read numbers exactly as the population conversion and the number fields do
	for t: String in ["ca. 12.000", "12,000", "2,75", "1.5", "1.500.000 (Schätzung)", "1.234,5", "1'200", "-3 Grad", "viele", "",
			"800 2 Dörfer", "0.250", "12 000", "10.000–12.000", "1–2 Mio.", "12k", "ca. 800", "1.5 million"]:
		var p: Dictionary = WikiMigrate.parse_number(t)
		var want: Variant = float(p["value"]) if p["value"] != null else null
		eq(WikiSmart.number_of(t), want, "number_of agrees with WikiMigrate.parse_number for “%s”" % t)
	# rule values are shown as the app writes numbers, and read back
	for n: float in [12000.0, 0.125, 2.5, 1500000.0, -3.0]:
		eq(WikiSmart.format_number(n), WikiMigrate.format_number(n), "format_number as the app writes %s" % str(n))
		eq(WikiSmart.number_of(WikiSmart.format_number(n)), n, "…and number_of reads %s back" % WikiSmart.format_number(n))


func test_rules(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var nw: Array = ["wiki/" + d["N"]]
	eq(_titles(wid, _f("people", [_r("f:lives_in", "within", nw)]), cid), ["Bram", "Mara", "Vex"], "people living in Neverwinter, the district too")
	eq(_titles(wid, _f("people", [_r("f:lives_in", "within", nw), _r("template", "is", "npc")]), cid), ["Bram", "Mara"], "only NPCs")
	eq(_titles(wid, _f("people", [_r("f:lives_in", "is", nw)]), cid), ["Bram", "Vex"], "is: only directly")
	eq(_titles(wid, _f("people", [_r("f:lives_in", "within", [d["N"]])]), cid), ["Bram", "Mara", "Vex"], "a plain page id works too")
	eq(_titles(wid, _f("people", [_r("template", "is_not", "npc")]), cid), ["Vex"], "template is not")
	eq(_titles(wid, _f("places", [_r("position", "within", "wiki/" + d["R"])]), cid), ["Grauenfels", "Hafenviertel", "Neverwinter"],
		"places in the region, any depth, not the region itself")
	eq(_titles(wid, _f("people", [_r("position", "within", nw)]), cid), ["Bram", "Mara", "Vex"], "people anywhere in Neverwinter")
	var big := _f("places", [_r("f:population", "gt", 5000)])
	eq(_titles(wid, big, cid), ["Grauenfels", "Neverwinter", "Tiefwasser"], "population > 5000 from numbers and text")
	eq(_titles(wid, _f("places", [_r("f:population", "gt", 5000), _r("f:category", "is", ["opt/town"])]), cid), ["Grauenfels", "Neverwinter"],
		"towns with more than 5000")
	eq(_titles(wid, _f("places", [_r("f:category", "is", "town")]), cid), ["Grauenfels", "Neverwinter"], "a plain option value works too")
	eq(_titles(wid, _f("places", [_r("f:population", "between", [1000, "20.000"])]), cid), ["Grauenfels", "Neverwinter"], "between")
	eq(_titles(wid, _f("places", [_r("f:population", "le", "ca. 800")]), cid), ["Hafenviertel", "Kleinbach"], "≤ with a text value")
	eq(_titles(wid, _f("places", [_r("f:population", "eq", 350)]), cid), ["Kleinbach"], "=")
	eq(_titles(wid, _f("places", [_r("f:population", "empty", "")]), cid), ["Schwertküste"], "empty")
	eq(_titles(wid, _f("people", [_r("f:attitude", "is", ["opt/friendly"])]), cid), ["Mara"], "an option of a select")
	eq(_titles(wid, _f("people", [_r("title", "starts", "co")]), cid), ["Cora"], "title starts with")
	eq(_titles(wid, _f("people", [_r("text", "contains", "rope")]), cid), ["Mara"], "the text")
	eq(_titles(wid, _f("people", [_r("tag", "has", "#Trader")]), cid), ["Cora", "Mara"], "a tag (any case, with #)")
	eq(_titles(wid, _f("people", [_r("words", "contains", "ma #trader")]), cid), ["Mara"], "words like the list filter")
	eq(_titles(wid, _f("people", [_r("f:lives_in", "within", [])]), cid).size(), 5, "a rule without a value does not filter")
	var ctx := WikiSmart.context(wid, cid, "", "people")
	var mara := Notes.get_note(d["mara"])
	check(WikiSmart.matches(ctx, mara, {"mode": "and", "items": [_r("f:lives_in", "within", nw)]}), "matches() alone")
	check(not WikiSmart.matches(ctx, mara, {"mode": "and", "items": [_r("f:lives_in", "within", nw, true)]}), "matches() with not")


func test_groups(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var or_f := _f("people", [_r("tag", "has", "guild"), _r("f:lives_in", "within", ["wiki/" + d["H"]])], "or")
	eq(_titles(wid, or_f, cid), ["Cora", "Dax", "Mara"], "OR at the top")
	var not_f := _f("people", [_r("template", "is", "npc"), _r("f:lives_in", "within", ["wiki/" + d["N"]], true)])
	eq(_titles(wid, not_f, cid), ["Cora", "Dax"], "not on a rule")
	var g_not := _f("people", [_r("template", "is", "npc"), {"mode": "or", "not": true, "items": [_r("tag", "has", "trader"), _r("tag", "has", "guild")]}])
	eq(_titles(wid, g_not, cid), ["Bram"], "not on a group")
	var nested := _f("people", [_r("template", "is", "npc"), {"mode": "or", "not": false, "items": [_r("tag", "has", "trader"),
		_r("f:lives_in", "within", ["wiki/" + d["N"]])]}])
	eq(_titles(wid, nested, cid), ["Bram", "Cora", "Mara"], "an OR group inside AND")
	var deep := _f("people", [{"mode": "or", "not": false, "items": [_r("tag", "has", "guild"), {"mode": "and", "not": false,
		"items": [_r("template", "is", "enemy"), _r("f:lives_in", "within", ["wiki/" + d["N"]])]}]}])
	eq(_titles(wid, deep, cid), ["Cora", "Dax", "Vex"], "groups nest deeper")
	var empty_group := _f("people", [_r("tag", "has", "trader"), {"mode": "or", "not": true, "items": []}], "or")
	eq(_titles(wid, empty_group, cid), ["Cora", "Mara"], "an empty group does not filter (even with not)")


func test_campaign(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid1: String = d["cid1"]
	var cid2: String = d["cid2"]
	var cur := _f("people", [_r("scope", "is", "current")])
	eq(_titles(wid, cur, cid1), ["Dax"], "entries of the current campaign")
	eq(_titles(wid, cur, cid2), ["Eli"], "follows the current campaign")
	eq(_titles(wid, cur, ""), [], "no current campaign: nothing")
	eq(_titles(wid, _f("people", [_r("scope", "is", {"campaign": true})]), cid1), ["Dax"], "the living value {campaign: true}")
	eq(_titles(wid, _f("people", [_r("scope", "is", "campaign")]), ""), ["Dax", "Eli"], "any campaign (cid \"\" = every campaign)")
	eq(_titles(wid, _f("people", [_r("scope", "is", "campaign/" + cid2)]), ""), ["Eli"], "a named campaign")
	eq(_titles(wid, _f("people", [_r("scope", "is", "world")]), cid1), ["Bram", "Cora", "Mara", "Vex"], "only the world")
	eq(_titles(wid, _f("people", []), cid1), ["Bram", "Cora", "Dax", "Mara", "Vex"], "world + current campaign")
	eq(_titles(wid, _f("people", []), cid1, "", true), ["Bram", "Cora", "Dax", "Eli", "Mara", "Vex"], "all campaigns")
	eq(_titles(wid, _f("people", [_r("known", "is", "known")]), cid1), ["Dax", "Mara"], "known to the players of the current campaign")
	eq(_titles(wid, _f("people", [_r("known", "is", "heard")]), cid1), ["Bram", "Dax", "Mara"], "known or rumour")
	eq(_titles(wid, _f("people", [_r("known", "is", "unknown")]), cid1), ["Cora", "Vex"], "unknown")
	eq(_titles(wid, _f("people", [_r("known", "is", "known")]), cid2), ["Cora", "Eli"], "another campaign knows other things")


func test_players(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	eq(_titles(wid, _f("people", []), cid, cid), ["Bram", "Dax", "Mara"], "players' view: only what the campaign knows")
	var secret := _f("people", [_r("text", "contains", "geheimwort")])
	eq(_titles(wid, secret, cid), ["Bram"], "the GM finds words in GM parts")
	eq(_titles(wid, secret, cid, cid), [], "the players' view does not")


## The players' view sees only what those players can read: nothing but title, template and the rumour text of a page
## they only heard of; of a known page no field or section held back, no link to a page they do not know (also in a
## "lies in" chain and in reverse relations).
func test_players_sight(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var nw: Array = ["wiki/" + d["N"]]
	var bram := Notes.get_note(d["bram"])
	bram["extra"]["attitude"] = "hostile"
	Notes.save_note(bram)
	Wiki.set_rumour(cid, d["bram"], "A friendly trader from Luskan")
	# a rumour: no fields, its text is what the players heard
	var hostile := _f("people", [_r("f:attitude", "is", ["opt/hostile"])])
	eq(_titles(wid, hostile, cid), ["Bram"], "the GM finds the hostile NPC")
	eq(_titles(wid, hostile, cid, cid), [], "the players only heard of him: his attitude stays hidden")
	eq(_titles(wid, _f("people", [_r("f:attitude", "empty", "")]), cid, cid), ["Bram", "Dax"], "for the players a rumour has no fields")
	eq(_titles(wid, _f("people", [_r("text", "contains", "fishes")]), cid, cid), [], "nor his real text")
	eq(_titles(wid, _f("people", [_r("text", "contains", "luskan")]), cid, cid), ["Bram"], "but what they heard")
	eq(_titles(wid, _f("people", [_r("f:lives_in", "within", nw)]), cid, cid), [], "where he lives stays hidden too")
	# a chain of "lies in" only through what the players know
	Wiki.set_known(cid, d["H"], "rumour")
	var within := _f("people", [_r("f:lives_in", "within", nw)])
	eq(_titles(wid, within, cid), ["Bram", "Mara", "Vex"], "the GM: everyone in Neverwinter")
	eq(_titles(wid, within, cid, cid), [], "the players know Mara lives in the district, not where it lies")
	Wiki.set_known(cid, d["H"], "known")
	eq(_titles(wid, within, cid, cid), [], "the district is known, Neverwinter not yet")
	Wiki.set_known(cid, d["N"], "rumour")
	eq(_titles(wid, within, cid, cid), ["Mara"], "now they can follow the chain")
	eq(_titles(wid, _f("people", [_r("position", "within", nw)]), cid, cid), ["Mara"], "“lies / lives in” the same way")
	# a field held back, a section held back, a tab held back
	var friendly := _f("people", [_r("f:attitude", "is", ["opt/friendly"])])
	eq(_titles(wid, friendly, cid, cid), ["Mara"], "a known field")
	Wiki.set_held(cid, d["mara"], "f:attitude", true)
	eq(_titles(wid, friendly, cid, cid), [], "held back: not for the players")
	eq(_titles(wid, friendly, cid), ["Mara"], "the GM still finds her")
	Wiki.set_held(cid, d["mara"], "f:attitude", false)
	var mara := Notes.get_note(d["mara"])
	mara["body"] = "Mara sells rope.\n\n## Goals\n\nShe wants to betray the guild.\n"
	Notes.save_note(mara)
	var goals := _f("people", [_r("f:motivation", "contains", "betray")])
	var betray := _f("people", [_r("text", "contains", "betray")])
	eq(_titles(wid, goals, cid, cid), ["Mara"], "a section the players may read")
	eq(_titles(wid, betray, cid, cid), ["Mara"], "and the text with it")
	Wiki.set_held(cid, d["mara"], "f:motivation", true)
	eq(_titles(wid, goals, cid, cid), [], "a section held back")
	eq(_titles(wid, betray, cid, cid), [], "is not in the players' text either")
	eq(_titles(wid, betray, cid), ["Mara"], "the GM finds it")
	Wiki.set_held(cid, d["mara"], "f:motivation", false)
	Wiki.set_held(cid, d["mara"], "tab:general", true)
	eq(_titles(wid, goals, cid, cid), [], "a section in a tab held back")
	Wiki.set_held(cid, d["mara"], "tab:general", false)
	eq(_titles(wid, goals, cid, cid), ["Mara"], "given back")
	# tags only of known pages
	Wiki.set_known(cid, d["cora"], "rumour")
	var guild := _f("people", [_r("tag", "has", "guild")])
	eq(_titles(wid, guild, cid), ["Cora", "Dax"], "the GM: both guild members")
	eq(_titles(wid, guild, cid, cid), ["Dax"], "the players see no tags of a page they only heard of")
	# reverse relations only from pages the players know
	Wiki.set_known(cid, d["N"], "known")
	var vex := Notes.get_note(d["vex"])
	vex["extra"]["rules"] = ["[[Neverwinter]]"]
	Notes.save_note(vex)
	var ruled := _f("places", [_r("f:rulers", "not_empty", "")])
	eq(_titles(wid, ruled, cid), ["Neverwinter"], "the GM sees who rules Neverwinter")
	eq(_titles(wid, ruled, cid, cid), [], "an unknown ruler does not show to the players")
	Wiki.set_known(cid, d["vex"], "known")
	eq(_titles(wid, ruled, cid, cid), ["Neverwinter"], "a known one does")
	# a folder that shows the players nothing is left out for them
	var f1 := WikiSmart.save_folder(wid, hostile)
	var f2 := WikiSmart.save_folder(wid, guild)
	var ids_of := func(list: Array) -> Array: return list.map(func(f: Dictionary) -> String: return str(f["id"]))
	eq(ids_of.call(WikiSmart.shown(wid, "people", cid)), [str(f1["id"]), str(f2["id"])], "the GM sees every folder")
	eq(ids_of.call(WikiSmart.shown(wid, "people", cid, cid)), [str(f2["id"])], "the players only folders with entries they know")
	WikiSmart.delete_folder(wid, str(f1["id"]))
	WikiSmart.delete_folder(wid, str(f2["id"]))
	# back as the other tests expect it
	vex["extra"].erase("rules")
	Notes.save_note(vex)
	bram["extra"]["attitude"] = ""
	Notes.save_note(bram)
	mara["body"] = "Mara sells rope."
	Notes.save_note(mara)
	Wiki.set_rumour(cid, d["bram"], "")
	for k: String in ["H", "N", "cora", "vex"]:
		Wiki.set_known(cid, d[k], "unknown")


func test_all_campaigns(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var f := WikiSmart.from_filter(wid, {"cat": "people", "scope": "all"}, "")
	eq(str(f.get("campaigns", "")), "all", "the list's “all campaigns” is kept by the folder")
	eq(_titles(wid, f, cid), ["Bram", "Cora", "Dax", "Eli", "Mara", "Vex"], "it finds what the list showed, other campaigns too")
	check(WikiSmart.describe(wid, f).contains(I18n.t("All campaigns")), "and says so")
	eq(_titles(wid, f, cid, cid), ["Bram", "Dax", "Mara"], "the players' view still shows only their campaign")
	var saved := WikiSmart.save_folder(wid, f)
	eq(str(WikiSmart.get_folder(wid, str(saved["id"])).get("campaigns", "")), "all", "stored")
	eq(WikiSmart.count(wid, str(saved["id"]), cid), 6, "by id too")
	WikiSmart.delete_folder(wid, str(saved["id"]))
	eq(str(WikiSmart.from_filter(wid, {"cat": "people", "scope": "both"}, "")["campaigns"]), "current", "else the current campaign")
	eq(str(WikiSmart.clean({"campaigns": "bogus"})["campaigns"]), "current", "unknown values are cleaned")


func test_undo_order(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var before := WikiSmart.list(wid).size()
	var made: Array = []
	for n: String in ["Order A", "Order B", "Order C"]:
		made.append(str(WikiSmart.save_folder(wid, {"name": n, "category": "people"})["id"]))
	var gone := WikiSmart.delete_folder(wid, made[0])
	eq(int(gone.get("at", -1)), before, "delete tells where the folder was")
	WikiSmart.save_folder(wid, gone)
	var order: Array = WikiSmart.list(wid).map(func(f: Dictionary) -> String: return str(f["id"]))
	eq(order.slice(before), made, "undo puts it back at its place")
	gone = WikiSmart.delete_folder(wid, made[1])
	WikiSmart.save_folder(wid, gone)
	order = WikiSmart.list(wid).map(func(f: Dictionary) -> String: return str(f["id"]))
	eq(order.slice(before), made, "also from the middle")
	check(not WikiSmart.get_folder(wid, made[1]).has("at"), "the place is not stored")
	for id: String in made:
		WikiSmart.delete_folder(wid, id)


func test_category_limit(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	eq(_titles(wid, _f("places", [_r("f:lives_in", "within", ["wiki/" + d["N"]])]), cid), [], "a places folder never collects people")
	eq(_titles(wid, _f("places", [_r("position", "within", ["wiki/" + d["N"]])]), cid), ["Hafenviertel"],
		"places in Neverwinter: no people, quests or items")
	eq(_titles(wid, _f("places", []), cid).size(), 6, "a places folder without rules: every place")
	eq(_titles(wid, _f("nowhere", []), cid), [], "an unknown category finds nothing")
	var people_fields: Array = WikiSmart.fields(wid, "people").map(func(f: Dictionary) -> String: return str(f["key"]))
	check(people_fields.has("f:lives_in") and people_fields.has("template") and not people_fields.has("f:population"), "fields of the category only")
	check(WikiSmart.fields(wid, "places").any(func(f: Dictionary) -> bool: return str(f["key"]) == "f:population"), "places have the population")
	check(WikiSmart.ops_for(wid, "places", "f:category").has("is") and not WikiSmart.ops_for(wid, "places", "f:category").has("within"),
		"a select with own options: no 'lies in'")
	check(WikiSmart.ops_for(wid, "people", "f:lives_in").has("within"), "a wiki select: 'lies in'")
	var npc := WikiTpl.get_tpl(wid, "npc")
	var ally := WikiTpl.add_field(npc, "Ally", "select")
	ally["sources"] = [{"kind": "smart", "folder": "any", "where": []}]
	WikiTpl.save_tpl(wid, npc)
	check(WikiSmart.ops_for(wid, "people", "f:" + str(ally["key"])).has("within"), "a smart folder select (wiki refs): 'lies in' too")
	npc = WikiTpl.get_tpl(wid, "npc")
	WikiTpl.remove_field(npc, str(ally["key"]))
	WikiTpl.save_tpl(wid, npc)
	check(WikiSmart.ops_for(wid, "adventure", "f:level").has("contains"), "text ops")
	eq(WikiSmart.value_kind(wid, "places", "f:population", "gt"), "number", "a number value")
	eq(WikiSmart.value_kind(wid, "people", "f:lives_in", "within"), "ref", "a page value")
	eq(WikiSmart.value_kind(wid, "people", "known", "is"), "known", "a knowledge value")


func test_from_filter(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var f := WikiSmart.from_filter(wid, {"tpl": "npc", "tag": "trader", "scope": "world", "cat": ""}, "mara")
	eq(str(f.get("category", "")), "people", "the category of the template")
	eq((f["rules"]["items"] as Array).size(), 4, "template, tag, scope and words")
	eq(_titles(wid, f, cid), ["Mara"], "the draft finds what the filter shows")
	check(str(f["name"]).contains("#trader"), "a name from the filter")
	eq(WikiSmart.from_filter(wid, {}, "mara"), {}, "no category: no draft")
	eq(WikiSmart.from_filter(wid, {"cat": "nowhere"}, ""), {}, "an unknown category: no draft")
	var places := WikiSmart.from_filter(wid, {"cat": "places", "scope": "campaign", "sort": "recent"}, "")
	eq(str(places["category"]), "places", "the chosen category")
	eq(str(places["sort"]), "recent", "the sort of the list")
	eq(_titles(wid, places, cid), [], "only this campaign: no place is in it")


func test_storage(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var events: Array = []
	var on_changed := func(w: String) -> void: events.append(w)
	Wiki.bus().changed.connect(on_changed)
	var f := WikiSmart.save_folder(wid, _f("people", [_r("f:lives_in", "within", ["wiki/" + d["N"]])]))
	check(not str(f.get("id", "")).is_empty() and not str(f.get("created", "")).is_empty(), "a new folder gets an id and a date")
	check(events.has(wid), "saving tells the wiki (Wiki.bus().changed)")
	eq(WikiSmart.list(wid, "people").size(), 1, "listed in its category")
	eq(WikiSmart.list(wid, "places").size(), 0, "not in another")
	var file: Variant = Store.read_json(Wiki.worlds_dir().path_join(Store.safe_filename(wid) + ".json"))
	check(file is Dictionary and (file.get(WikiSmart.KEY, []) as Array).size() == 1, "stored in the world file")
	eq(_titles(wid, str(f["id"]), cid), ["Bram", "Mara", "Vex"], "pages() by id")
	check(WikiSmart.rename(wid, str(f["id"]), "  In Neverwinter "), "rename")
	eq(str(WikiSmart.get_folder(wid, str(f["id"]))["name"]), "In Neverwinter", "the new name, trimmed")
	var copy := WikiSmart.duplicate_folder(wid, str(f["id"]))
	check(str(copy["id"]) != str(f["id"]), "a copy has its own id")
	eq(str(copy["name"]), I18n.t("Copy of %s") % "In Neverwinter", "and is called a copy")
	eq(WikiSmart.list(wid).map(func(x: Dictionary) -> String: return str(x["id"])), [str(f["id"]), str(copy["id"])], "right after the original")
	var gone := WikiSmart.delete_folder(wid, str(copy["id"]))
	eq(str(gone.get("id", "")), str(copy["id"]), "delete gives the folder back")
	eq(WikiSmart.list(wid).size(), 1, "deleted")
	WikiSmart.save_folder(wid, gone)
	eq(WikiSmart.list(wid).size(), 2, "saving it again restores it (undo)")
	WikiSmart.delete_folder(wid, str(gone["id"]))
	eq(WikiSmart.save_folder(wid, _f("nowhere", [])), {}, "an unknown category is not saved")
	var unnamed := WikiSmart.save_folder(wid, {"category": "places"})
	eq(str(unnamed["name"]), I18n.t("Smart folder"), "a folder without a name gets one")
	eq(WikiSmart.search(wid, "neverw").size(), 1, "search by name")
	WikiSmart.delete_folder(wid, str(unnamed["id"]))
	Wiki.bus().changed.disconnect(on_changed)
	d["saved"] = str(f["id"])


func test_cache(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var big := WikiSmart.save_folder(wid, _f("places", [_r("f:population", "gt", 5000)]))
	eq(WikiSmart.count(wid, str(big["id"]), cid), 3, "three big places")
	var t := Time.get_ticks_usec()
	WikiSmart.count(wid, str(big["id"]), cid)
	check(Time.get_ticks_usec() - t < 5000, "a cached result comes fast")
	var k := Notes.get_note(d["K"])
	k["extra"]["population"] = "ca. 9.000"
	Notes.save_note(k)
	eq(WikiSmart.count(wid, str(big["id"]), cid), 4, "after a page edit the folder finds it")
	var changed := WikiSmart.get_folder(wid, str(big["id"]))
	changed["rules"]["items"][0]["value"] = 10000
	WikiSmart.save_folder(wid, changed)
	eq(WikiSmart.count(wid, str(big["id"]), cid), 3, "after the rules changed")
	var known := _f("people", [_r("known", "is", "known")])
	eq(WikiSmart.count(wid, known, cid), 2, "known before")
	Wiki.set_known(cid, d["cora"], "known")
	eq(WikiSmart.count(wid, known, cid), 3, "after the players learned of an entry")
	Wiki.set_known(cid, d["cora"], "unknown")
	eq(WikiSmart.count(wid, known, cid), 2, "and forgot it")
	WikiSmart.delete_folder(wid, str(big["id"]))


func test_describe(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var text := WikiSmart.describe(wid, _f("people", [_r("template", "is", "npc"), _r("f:lives_in", "within", ["wiki/" + d["N"]])]))
	check(text.contains(I18n.t("NPC##wiki")) and text.contains("Neverwinter") and text.contains(" · "), "describe: %s" % text)
	var or_text := WikiSmart.describe(wid, _f("places", [_r("f:population", "gt", 5000), _r("f:category", "is", ["opt/town"], true)], "or"))
	check(or_text.contains("5000") and or_text.contains(I18n.t("or")) and or_text.contains(I18n.t("Town")), "describe with or / not: %s" % or_text)
	check(WikiSmart.describe(wid, _f("places", [])).contains(WikiSmart.category_label(wid, "places")), "describe without rules")
	check(not WikiSmart.describe(wid, _f("people", [_r("scope", "is", "current"), _r("known", "is", "heard")])).is_empty(), "describe of living rules")

# ================================================================ speed

func test_speed() -> void:
	var c := Campaigns.create_campaign("Smart speed")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var t0 := Time.get_ticks_msec()
	var regions: Array = []
	for i in 8:
		regions.append(_page(wid, "region", "Land %d" % i))
	for i in 52:
		var parent := "Land %d" % (i % 8) if i < 26 else "Town %d" % (i - 26)
		_page(wid, "location", "Town %d" % i, {"located_in": ["[[%s]]" % parent], "category": "town" if i % 2 == 0 else "village",
			"population": (i * 400) if i % 3 == 0 else "ca. %d.%03d" % [i / 4, (i * 37) % 1000]})
	var npcs: Array = []
	for i in 300:
		npcs.append(_page(wid, "npc", "Folk %d" % i, {"lives_in": ["[[Town %d]]" % (i % 52)], "attitude": "friendly" if i % 4 == 0 else "neutral"},
			"Folk %d lives in Town %d." % [i, i % 52], ["speed", "t%d" % (i % 5)]))
	for i in 40:
		_page(wid, "note", "Speed note %d" % i)
	for i in 60:
		Wiki.set_known(cid, str(npcs[i]), "known" if i % 2 == 0 else "rumour")
	print("wiki_smart: seeded %d entries in %d ms" % [Wiki.pages(wid).size(), Time.get_ticks_msec() - t0])
	check(Wiki.pages(wid).size() >= 400, "about 400 entries")
	var folders: Array = [
		_f("people", [_r("f:lives_in", "within", ["wiki/" + regions[1]])]),
		_f("places", [_r("f:population", "gt", 5000), _r("f:category", "is", ["opt/town"])]),
		_f("people", [_r("tag", "has", "t1"), {"mode": "or", "not": false, "items": [_r("known", "is", "heard"), _r("f:attitude", "is", ["opt/friendly"])]}]),
	]
	WikiSmart.forget()
	var t := Time.get_ticks_usec()
	var counts: Array = folders.map(func(f: Dictionary) -> int: return WikiSmart.count(wid, f, cid))
	var cold := (Time.get_ticks_usec() - t) / 1000.0
	t = Time.get_ticks_usec()
	for f: Dictionary in folders:
		WikiSmart.count(wid, f, cid)
	var warm := (Time.get_ticks_usec() - t) / 1000.0
	var n := Notes.get_note(str(npcs[3]))
	n["body"] = "Changed."
	Notes.save_note(n)
	t = Time.get_ticks_usec()
	for f: Dictionary in folders:
		WikiSmart.count(wid, f, cid)
	var after_edit := (Time.get_ticks_usec() - t) / 1000.0
	print("wiki_smart: 3 folders on %d entries: first %.1f ms, cached %.2f ms, after an edit %.1f ms — counts %s" % [
		Wiki.pages(wid).size(), cold, warm, after_edit, counts])
	check(int(counts[0]) > 0 and int(counts[1]) > 0 and int(counts[2]) > 0, "every speed folder finds entries")
	check(warm < 20.0, "cached folders stay below 20 ms (%.2f ms)" % warm)
	check(after_edit < 60.0, "after an edit three folders stay fast (%.1f ms)" % after_edit)

# ================================================================ the dialog

## The first OptionButton named `name` below n (tree order).
func _first_option(n: Node, name: String) -> OptionButton:
	for ch: Node in n.get_children():
		if ch is OptionButton and str(ch.name) == name:
			return ch
		var deeper := _first_option(ch, name)
		if deeper != null:
			return deeper
	return null


## Rows of the editor marked as rule / group.
func _rows(n: Node, kind: String) -> int:
	var c := 1 if str(n.get_meta("smart", "")) == kind else 0
	for ch: Node in n.get_children():
		c += _rows(ch, kind)
	return c


func test_dialog(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var saved: Array = []
	var dlg := WikiSmartEditor.open(self, wid, {"category": "people"}, func(f: Dictionary) -> void: saved.append(f), cid)
	await frames()
	var ed := dlg.find_child("WikiSmartEditor", true, false) as WikiSmartEditor
	check(ed != null, "the dialog holds the editor")
	if ed == null:
		return
	check(ed.fixed_category, "the category is fixed when given")
	eq(ed.preview_count, 5, "the preview without rules: the whole category")
	var r := ed.add_rule()
	r["field"] = "f:lives_in"
	r["op"] = "within"
	r["value"] = ["wiki/" + d["N"]]
	ed.rebuild()
	ed.refresh_preview()
	eq(ed.preview_count, 3, "a rule: the preview follows")
	eq(_rows(ed, "rule"), 1, "one rule row")
	check(ed.find_child("RefPicker", true, false) is WikiSelect, "a page value is chosen with the picker")
	var g := ed.add_group()
	var gr: Dictionary = g["items"][0]
	gr["field"] = "template"
	gr["op"] = "is"
	gr["value"] = "enemy"
	var gr2 := ed.add_rule(g)
	gr2["field"] = "tag"
	gr2["op"] = "has"
	gr2["value"] = "trader"
	ed.rebuild()
	ed.refresh_preview()
	eq(ed.preview_count, 2, "a group with OR inside the AND")
	eq(_rows(ed, "group"), 1, "one group box")
	eq(_rows(ed, "rule"), 3, "three rule rows")
	check(str((ed.find_child("Preview", true, false) as Label).text).contains("Mara"), "the preview names the entries")
	# the debounced preview
	gr2["value"] = "guild"
	ed._changed()
	await get_tree().create_timer(0.45).timeout
	eq(ed.preview_count, 1, "the preview updates a moment after a change")
	# choosing another field in the row's own option (the row is built again after the signal)
	var field_opt := _first_option(ed, "Field")
	check(field_opt != null, "a rule row has a field option")
	if field_opt != null:
		var values: Array = field_opt.get_meta("values", [])
		var at := values.find("f:attitude")
		check(at >= 0, "the field option offers the template fields")
		field_opt.select(at)
		field_opt.item_selected.emit(at)
		await frames()
		eq(str(r["field"]), "f:attitude", "the rule takes the chosen field")
		eq(str(r["op"]), "is", "with an op that fits")
		eq(r["value"], [], "and an empty value")
		check(_first_option(ed, "Field") != field_opt, "the row was built again")
		await get_tree().create_timer(0.45).timeout
		eq(ed.preview_count, 3, "an empty value does not filter (only the group does)")
	if not OS.get_environment("SMART_SHOT").is_empty():
		r["field"] = "f:lives_in"
		r["op"] = "within"
		r["value"] = ["wiki/" + d["N"]]
		var r3 := ed.add_rule()
		r3["field"] = "f:attitude"
		r3["op"] = "is"
		r3["value"] = ["opt/friendly"]
		r3["not"] = true
		ed.rebuild()
		ed.refresh_preview()
		await get_tree().create_timer(0.6).timeout
		await RenderingServer.frame_post_draw
		dlg.get_texture().get_image().save_png(OS.get_environment("SMART_SHOT"))
		r3["field"] = "title"
		ed.draft["rules"]["items"].erase(r3)
	# every field and op builds its value editor
	for cat: String in ["people", "places", "adventure", "campaign"]:
		ed.draft["category"] = cat
		for fd: Dictionary in WikiSmart.fields(wid, cat):
			for op: String in WikiSmart.ops_for(wid, cat, str(fd["key"])):
				r["field"] = str(fd["key"])
				r["op"] = op
				r["value"] = WikiSmart.default_value(wid, cat, str(fd["key"]), op)
				ed.rebuild()
	ed.draft["category"] = "people"
	r["field"] = "f:lives_in"
	r["op"] = "within"
	r["value"] = ["wiki/" + d["N"]]
	ed.rebuild()
	(ed.find_child("Name", true, false) as LineEdit).text = "Enemies or guild in Neverwinter"
	dlg.confirmed.emit()
	await frames()
	eq(saved.size(), 1, "OK saves and calls back")
	if saved.is_empty():
		return
	var f: Dictionary = saved[0]
	eq(str(f["name"]), "Enemies or guild in Neverwinter", "with the name")
	eq(WikiSmart.get_folder(wid, str(f["id"])).get("category", ""), "people", "stored in its category")
	eq(_titles(wid, str(f["id"]), cid), ["Vex"], "the stored folder finds what the preview showed")
	# editing it again
	var dlg2 := WikiSmartEditor.open(self, wid, f, Callable(), cid)
	await frames()
	var ed2 := dlg2.find_child("WikiSmartEditor", true, false) as WikiSmartEditor
	check(ed2 != null and ed2.preview_count == 1, "an opened folder shows its entries")
	check(dlg2.title == I18n.t("Edit smart folder"), "the title says edit")
	dlg2.queue_free()
	await frames()
	# a new folder without a category chooses one; a draft from the filter opens too
	var dlg3 := WikiSmartEditor.open(self, wid, {}, Callable(), cid)
	await frames()
	var ed3 := dlg3.find_child("WikiSmartEditor", true, false) as WikiSmartEditor
	check(ed3 != null and not ed3.fixed_category and not str(ed3.draft["category"]).is_empty(), "without a category: a choice")
	check(ed3 != null and ed3.find_child("Category", true, false) is OptionButton, "the category can be chosen")
	dlg3.queue_free()
	await frames()
	var draft := WikiSmart.from_filter(wid, {"tpl": "npc", "tag": "trader"}, "")
	var dlg4 := WikiSmartEditor.open(self, wid, draft, Callable(), cid)
	await frames()
	var ed4 := dlg4.find_child("WikiSmartEditor", true, false) as WikiSmartEditor
	check(ed4 != null and ed4.preview_count == 2, "a draft from the list's filter opens with its entries")
	dlg4.queue_free()
	await frames()


## The value pickers never show one value while the folder filters on another; another category fits the rules to it;
## the campaigns choice.
func test_dialog_fit(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var dlg := WikiSmartEditor.open(self, wid, {}, Callable(), cid)
	await frames()
	var ed := dlg.find_child("WikiSmartEditor", true, false) as WikiSmartEditor
	check(ed != null, "the editor opens without a category")
	if ed == null:
		return
	var cat_opt := _first_option(ed, "Category")
	var cats: Array = cat_opt.get_meta("values", []) if cat_opt != null else []
	check(cats.has("people") and cats.has("places"), "categories to choose")
	if not cats.has("people"):
		return
	cat_opt.select(cats.find("people"))
	cat_opt.item_selected.emit(cats.find("people"))
	await frames()
	ed.refresh_preview()
	eq(ed.preview_count, 5, "people of the world and the current campaign")
	var camps := _first_option(ed, "Campaigns")
	check(camps != null, "a choice of campaigns")
	if camps != null:
		var cv: Array = camps.get_meta("values", [])
		camps.select(cv.find("all"))
		camps.item_selected.emit(cv.find("all"))
		eq(str(ed.draft["campaigns"]), "all", "every campaign of the world")
		ed.refresh_preview()
		eq(ed.preview_count, 6, "the other campaign's people too")
		camps.select(cv.find("current"))
		camps.item_selected.emit(cv.find("current"))
	var r := ed.add_rule()
	r["field"] = "template"
	r["op"] = "is"
	r["value"] = "npc"
	var r2 := ed.add_rule()
	r2["field"] = "f:lives_in"
	r2["op"] = "within"
	r2["value"] = ["wiki/" + d["N"]]
	var r3 := ed.add_rule()
	r3["field"] = "known"
	r3["op"] = "is"
	r3["value"] = "bogus"
	var r4 := ed.add_rule()
	r4["field"] = "scope"
	r4["op"] = "is"
	r4["value"] = "campaign/gone-123"
	ed.rebuild()
	await frames()
	eq(r3["value"], "known", "a knowledge value that is not offered: the rule takes the choice it shows")
	eq(r4["value"], "campaign/gone-123", "a campaign that is gone stays as it is")
	var shows_gone := false
	for o: Node in ed.find_children("Value", "OptionButton", true, false):
		var ob := o as OptionButton
		if ob.selected >= 0 and ob.get_item_text(ob.selected) == I18n.t("Unknown campaign"):
			shows_gone = true
	check(shows_gone, "and shows as an unknown campaign")
	(ed.draft["rules"]["items"] as Array).erase(r3)
	(ed.draft["rules"]["items"] as Array).erase(r4)
	cat_opt.select(cats.find("places"))
	cat_opt.item_selected.emit(cats.find("places"))
	await frames()
	eq(str(ed.draft["category"]), "places", "another category")
	var fields: Array = (ed.draft["rules"]["items"] as Array).map(func(x: Dictionary) -> String: return str(x.get("field", "")))
	check(not fields.has("f:lives_in"), "a rule on a field places do not have goes")
	var first: String = WikiSmart.category_templates(wid, "places")[0]
	eq(r["value"], first, "a template rule takes a template of the new category")
	ed.refresh_preview()
	eq(ed.preview_count, WikiSmart.count(wid, ed.draft, cid), "the preview shows what the folder finds")
	check(ed.preview_count > 0, "and that is not nothing")
	dlg.queue_free()
	await frames()
