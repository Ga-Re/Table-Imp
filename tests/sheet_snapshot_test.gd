extends Node
## Tests for sheets/session/sheet_snapshot.gd (design 6.0, Q2): compact ≤ 64 KB for a level-20 wizard with 40 spells, every
## roll row parses, can_tick false by default and true with the campaign table setting phone_sheet of the RUNNING campaign,
## "cmd" only on slots / resources / hit dice / inspiration and only when can_tick, attribution from the installed rules
## package, paper pages that reference existing sections, full texts only in full/paper.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_snapshot_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const KINDS := ["grid", "list", "table", "slots", "counters", "text"]
const TICK_SECTIONS := ["spell_slots", "resources", "hit_dice", "vitals"]

var failures := 0
var rs: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	if rs == null:
		failures += 1
		return
	var wiz := wizard20()
	test_compact(wiz)
	test_full_and_paper(wiz)
	await test_can_tick()
	test_free_sheet()
	print("sheet_snapshot_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

## A level-20 wizard (free mode, rules on) with 40 spells, a staff and a long backstory.
func wizard20() -> String:
	var doc := CharBuild.new_doc("Elminster Probe", rs.id, rs.id, false)
	doc = CharBuild.set_abilities(doc, rs, {"method": "manual", "base": {"str": 8, "dex": 14, "con": 14, "int": 20, "wis": 12, "cha": 10}})["doc"]
	for i in 20:
		doc = CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg"})["doc"]
	var n := 0
	for slug: String in rs.spell_list("wizard"):
		if n >= 40:
			break
		doc = CharBuild.add_spell(doc, rs, {"ref": slug, "class": "wizard", "state": "prepared" if n % 2 == 0 else "spellbook"})["doc"]
		n += 1
	doc = CharBuild.add_item(doc, rs, {"ref": "quarterstaff", "equipped": true})["doc"]
	doc["sheet"]["text"]["backstory"] = "A long life. ".repeat(400)
	doc["notes"] = "Notes " + "x".repeat(2000)
	Campaigns.save_character(doc)
	return str(doc["id"])


func all_rows(snap: Dictionary) -> Array:
	var out: Array = []
	for sec: Dictionary in snap["sections"]:
		for row: Variant in sec["rows"]:
			out.append([str(sec["key"]), row])
	return out

# ---------------------------------------------------------------- tests

func test_compact(id: String) -> void:
	var snap := SheetSnapshot.build(id, "compact")
	check(not snap.is_empty(), "compact snapshot")
	eq(int(snap["v"]), 1, "format version 1")
	var size := SheetSnapshot.size_of(snap)
	check(size <= SheetSnapshot.MAX_COMPACT, "compact ≤ 64 KB (%d bytes)" % size)
	print("sheet_snapshot_test: compact level-20 wizard = %d bytes" % size)
	eq(str(snap["name"]), "Elminster Probe", "name")
	check(str(snap["line"]).contains("Wizard"), "line names the class (%s)" % snap["line"])
	check(str(snap["attribution"]).contains("SRD 5.2.1"), "attribution from the installed rules package")
	check(not bool(snap["can_tick"]), "can_tick false by default")
	var spells := 0
	var parsed := 0
	for pair: Array in all_rows(snap):
		var row: Dictionary = pair[1]
		check(not row.has("cmd"), "no cmd without can_tick (%s)" % pair[0])
		for k: String in ["roll", "roll2"]:
			if row.has(k):
				parsed += 1
				check(bool(DiceEngine.parse(str(row[k]))["ok"]), "roll row parses: %s %s" % [pair[0], row[k]])
		if str(pair[0]) == "spells":
			spells += 1
	check(parsed >= 30, "many roll rows (%d)" % parsed)
	eq(spells, 40, "40 spells listed")
	var keys: Array = []
	for sec: Dictionary in snap["sections"]:
		keys.append(sec["key"])
		check(str(sec["kind"]) in KINDS, "known kind %s" % sec["kind"])
		check(not str(sec.get("title", "")).is_empty(), "section %s has a title" % sec["key"])
	for k: String in ["vitals", "abilities", "saves", "skills", "attacks", "spellcasting", "spell_slots", "hit_dice", "spells", "equipment"]:
		check(k in keys, "compact has section %s" % k)
	check(not ("personality" in keys) and not ("notes" in keys), "compact leaves out personality and notes")
	check(not JSON.stringify(snap).contains("[b]"), "no BBCode in a snapshot")


func test_full_and_paper(id: String) -> void:
	var full := SheetSnapshot.build(id, "full")
	var keys: Array = []
	for sec: Dictionary in full["sections"]:
		keys.append(sec["key"])
	check("personality" in keys and "notes" in keys, "full has personality and notes")
	var paper := SheetSnapshot.build(id, "paper")
	check(paper.has("pages") and not (paper["pages"] as Array).is_empty(), "paper has pages")
	check(str(paper.get("paper", "")) in ["a4", "letter"], "paper size")
	var have := {}
	for sec: Dictionary in paper["sections"]:
		have[str(sec["key"])] = true
	var placed := {}
	for pg: Dictionary in paper["pages"]:
		for row: Dictionary in pg["rows"]:
			eq((row["cols"] as Array).size(), (row["weights"] as Array).size(), "one weight per column")
			for col: Array in row["cols"]:
				for k: Variant in col:
					check(have.has(str(k)), "page key %s is a section" % k)
					check(not placed.has(str(k)), "section %s placed once" % k)
					placed[str(k)] = true
	eq(placed.size(), have.size(), "every section is on a page")
	var backstory := ""
	for sec: Dictionary in paper["sections"]:
		if str(sec["key"]) == "personality":
			backstory = str(sec["rows"][0]["md"])
	check(backstory.length() > 4000, "paper keeps the full text")
	eq(str(paper.get("portrait", "")), "", "no portrait without a picture")


func test_can_tick() -> void:
	var doc := CharBuild.new_doc("Phone", rs.id, rs.id, true)
	for i in 3:
		doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	Campaigns.save_character(doc)
	var id := str(doc["id"])
	var c := Campaigns.create_campaign("Phones")
	var cid := str(c["id"])
	PeopleUtil.set_membership(c, id, true)
	Campaigns.save_campaign(c)
	var sess := Campaigns.create_session(cid)
	var sc := Campaigns.create_scene(cid, str(sess["id"]))
	Play.start_scene(sc)
	await frames(2)
	check(Play.is_running() and RemoteApi.running_campaign_id() == cid, "campaign running")
	check(not SheetSnapshot.tick_allowed(), "phone_sheet off by default (Q2)")
	check(not bool(SheetSnapshot.build(id, "compact")["can_tick"]), "running campaign without phone_sheet: no ticking")
	(CampaignRules.of(cid)["on"] as Dictionary)["phone_sheet"] = true
	Campaigns.save_campaign(Campaigns.get_campaign(cid))
	var snap := SheetSnapshot.build(id, "compact")
	check(bool(snap["can_tick"]), "can_tick with phone_sheet on in the running campaign")
	var cmds := {}
	for pair: Array in all_rows(snap):
		var row: Dictionary = pair[1]
		if row.has("cmd"):
			check(str(pair[0]) in TICK_SECTIONS, "cmd only on slots/resources/hit dice/inspiration (%s)" % pair[0])
			check(str(row["cmd"]) in ["sheet.slot", "sheet.pact", "sheet.resource", "sheet.hit_die", "sheet.inspiration"], "known cmd %s" % row["cmd"])
			check(row.get("args") is Dictionary, "cmd rows carry args")
			cmds[str(row["cmd"])] = true
	check(cmds.has("sheet.resource") and cmds.has("sheet.hit_die") and cmds.has("sheet.inspiration"), "fighter: resource, hit die and inspiration cmds (%s)" % str(cmds.keys()))
	check(not bool(SheetSnapshot.build(id, "compact", {"can_tick": false})["can_tick"]), "opts override")
	Play.stop()
	await frames(1)
	check(not SheetSnapshot.tick_allowed(), "nothing running → no ticking")


func test_free_sheet() -> void:
	var doc := CharBuild.new_doc("Free", "", "free", false)
	Campaigns.save_character(doc)
	var snap := SheetSnapshot.build(str(doc["id"]), "compact")
	check(not snap.is_empty() and str(snap["attribution"]).is_empty(), "free sheet: no attribution")
	check(SheetSnapshot.size_of(snap) < SheetSnapshot.MAX_COMPACT, "free sheet snapshot small")
	check(SheetSnapshot.build("unknown-id").is_empty(), "unknown character → {}")
