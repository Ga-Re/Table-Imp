extends Node
## gen/ (F5 random generators): determinism with seeds, locks / single-field re-roll, name rules,
## treasure value ranges, shop + tavern prices from SRD 5.2.1, roll table parsing / nested references,
## notes integration, German generation.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	_test_data()
	_test_dice()
	_test_names()
	_test_determinism()
	_test_locks()
	_test_treasure()
	_test_shop_tavern()
	_test_tables_parse()
	_test_tables_roll()
	_test_notes()
	_test_german()
	I18n.setup("en")
	print("gen_engine_test: %d failures" % failures)


func _test_data() -> void:
	for n: String in ["names", "npc", "tavern", "rumours", "treasure", "shop", "srd_magic_items"]:
		check(not GenEngine.data(n).is_empty(), "data file %s loads" % n)
	check(GenNames.cultures().size() >= 15, "many name cultures: %d" % GenNames.cultures().size())
	check((GenEngine.data("srd_magic_items").get("items", []) as Array).size() > 200, "SRD magic item fallback list")
	check(str(GenEngine.data("srd_magic_items").get("license", "")) == "CC-BY-4.0", "SRD list carries its licence")


func _test_dice() -> void:
	check(GenEngine.dice_range("2d6+3") == Vector2i(5, 15), "2d6+3 range")
	check(GenEngine.dice_range("3d6x10") == Vector2i(30, 180), "3d6x10 range")
	check(GenEngine.dice_range("2W6") == Vector2i(2, 12), "German W dice")
	check(GenEngine.dice_range("1d4-1") == Vector2i(0, 3), "1d4-1 clamps at 0")
	check(not GenEngine.valid_dice("abc") and GenEngine.valid_dice("d%"), "dice validation")
	var r := GenEngine.rng(5, "x")
	for _i in 200:
		var v := GenEngine.roll_dice("2d6+3", r)
		if v < 5 or v > 15:
			check(false, "roll out of range: %d" % v)
			break


func _test_names() -> void:
	var r := GenEngine.rng(1, "n")
	for c: Dictionary in GenNames.cultures():
		for _i in 20:
			var n := GenNames.full(str(c["key"]), "", r)
			check(n.length() >= 3 and n.length() <= 48, "%s name length: %s" % [c["key"], n])
			check(GenNames.acceptable(n.split(" ")[0]) or n.split(" ")[0].length() <= 14, "%s name acceptable: %s" % [c["key"], n])
	check(not GenNames.acceptable("Shitar"), "bad-word filter")
	check(not GenNames.acceptable("Aaab"), "triple letters rejected")
	var a := GenEngine.names(12, {"culture": "elvish", "seed": 42})
	var b := GenEngine.names(12, {"culture": "elvish", "seed": 42})
	check(a == b and a.size() == 12, "names deterministic for a seed")
	check(GenEngine.names(12, {"culture": "elvish", "seed": 43}) != a, "other seed, other names")
	# patronyms / epithets
	var nordic := GenNames.full("northern", "f", GenEngine.rng(3, "x"))
	check(nordic.ends_with("sdottir"), "northern female patronym: " + nordic)
	var orc := GenNames.full("orcish", "m", GenEngine.rng(3, "x"))
	check(orc.contains(" the "), "orcish epithet: " + orc)
	var samples := PackedStringArray(["Aranel", "Belaril", "Corisel", "Daranis", "Elanor", "Faeril", "Galadis", "Ithrel"])
	var mk := GenNames.markov(samples, GenEngine.rng(9, "m"))
	check(mk.length() >= 3 and not samples.has(mk), "markov name from samples: " + mk)


func _test_determinism() -> void:
	for kind: String in ["npc", "tavern", "rumour", "hook", "treasure", "shop"]:
		var opts := {"mode": "hoard", "tier": "t2"} if kind == "treasure" else {}
		var a := GenEngine.generate(kind, opts, 1234)
		var b := GenEngine.generate(kind, opts, 1234)
		check(not a.is_empty() and JSON.stringify(a) == JSON.stringify(b), "%s deterministic for seed" % kind)
		var c := GenEngine.generate(kind, opts, 1235)
		check(JSON.stringify(a["fields"]) != JSON.stringify(c["fields"]), "%s differs for another seed" % kind)
		check(not str(a.get("title", "")).is_empty(), "%s has a title" % kind)
		var md := GenEngine.to_markdown(a)
		check(md.begins_with("# ") and md.length() > 40, "%s markdown" % kind)
	var n := GenEngine.npc({}, 7)
	for k: String in ["name", "species", "occupation", "appearance", "personality", "quirk", "voice", "secret", "motivation"]:
		check(not GenEngine.field_text(n, k).is_empty(), "npc field %s filled" % k)
	var dw := GenEngine.npc({"species": "dwarf", "gender": "f"}, 8)
	check(GenEngine.field_text(dw, "species").begins_with("Dwarf (female"), "npc species/gender option: " + GenEngine.field_text(dw, "species"))


func _test_locks() -> void:
	var n := GenEngine.npc({}, 100)
	n = GenEngine.set_locked(n, "name", true)
	var name := GenEngine.field_text(n, "name")
	var n2 := GenEngine.reroll(n, "", 101)
	check(GenEngine.field_text(n2, "name") == name, "locked name survives re-roll")
	check(bool(GenEngine.get_field(n2, "name").get("locked", false)), "lock flag kept")
	check(GenEngine.field_text(n2, "secret") != GenEngine.field_text(n, "secret") or GenEngine.field_text(n2, "quirk") != GenEngine.field_text(n, "quirk"), "unlocked fields change")
	var n3 := GenEngine.reroll(n2, "quirk", 555)
	var same := 0
	for k: String in ["name", "species", "occupation", "appearance", "personality", "voice", "secret", "motivation"]:
		if GenEngine.field_text(n3, k) == GenEngine.field_text(n2, k):
			same += 1
	check(same == 8, "single-field re-roll keeps all other fields (%d/8)" % same)
	# derived fields are never locked
	var t := GenEngine.treasure({"mode": "hoard", "tier": "t1"}, 5)
	t = GenEngine.set_locked(t, "total", true)
	check(not bool(GenEngine.get_field(t, "total").get("locked", false)), "derived total cannot be locked")
	t = GenEngine.set_locked(t, "coins", true)
	var t2 := GenEngine.reroll(t, "", 6)
	check(GenEngine.field_text(t2, "coins") == GenEngine.field_text(t, "coins"), "locked coins kept")


func _test_treasure() -> void:
	# individual: coins per tier within the table's dice ranges (gp value bounds)
	# own tables (wave 7 fix: values derived from SRD 5.2.1 magic item values, not a rulebook's dice)
	var bounds := {"t1": [0.1, 32.0], "t2": [3.5, 290.0], "t3": [55.0, 910.0], "t4": [390.0, 5300.0]}
	for tier: String in GenEngine.TIERS:
		var lo := 1e12
		var hi := 0.0
		for s in 300:
			var t := GenEngine.treasure({"mode": "individual", "tier": tier}, s)
			var gp := float(GenEngine.get_field(t, "coins")["data"]["gp"])
			lo = minf(lo, gp)
			hi = maxf(hi, gp)
		var b: Array = bounds[tier]
		check(lo >= float(b[0]) and hi <= float(b[1]), "individual %s gp in [%s, %s]: %s..%s" % [tier, b[0], b[1], lo, hi])
	# hoards: total = coins + valuables + magic, tiers grow, magic items have SRD values
	var avg := {}
	for tier: String in GenEngine.TIERS:
		var sum := 0.0
		for s in 60:
			var h := GenEngine.treasure({"mode": "hoard", "tier": tier, "magic_source": "srd"}, s)
			var total := float(GenEngine.get_field(h, "total")["data"]["gp"])
			var parts := float(GenEngine.get_field(h, "coins")["data"]["gp"])
			for k: String in ["valuables", "magic"]:
				for row: Dictionary in GenEngine.get_field(h, k).get("data", {}).get("rows", []):
					parts += float(row["gp"])
					if k == "magic":
						check(int(row["gp"]) in [50, 100, 200, 400, 1000, 2000, 4000, 20000, 40000, 100000, 200000, 30, 300, 3000, 25000, 30000], "magic value from SRD table: %s %s" % [row["name"], row["gp"]])
			check(absf(total - parts) < 0.01, "hoard total = sum of parts")
			sum += total
		avg[tier] = sum / 60.0
	check(float(avg["t1"]) < float(avg["t2"]) and float(avg["t2"]) < float(avg["t3"]) and float(avg["t3"]) < float(avg["t4"]), "hoard value grows with tier: %s" % [avg])
	check(GenEngine.tier_for_cr("1/4") == "t1" and GenEngine.tier_for_cr(7) == "t2" and GenEngine.tier_for_cr("16") == "t3" and GenEngine.tier_for_cr(21) == "t4", "tier for CR")
	check(GenEngine.magic_value({"rarity": "rare"}) == 4000 and GenEngine.magic_value({"rarity": "rare", "consumable": true}) == 2000, "SRD rarity values, consumables halved")
	check(GenEngine.magic_items("uncommon", ["potion"], "srd").size() > 3, "potion filter")
	var ind3 := GenEngine.treasure({"mode": "individual", "tier": "t1", "count": 3}, 9)
	check(str(ind3["title"]).contains("× 3"), "count in title")
	check(str(ind3.get("attribution", "")).contains("SRD 5.2.1"), "treasure attribution")


func _test_shop_tavern() -> void:
	for s in 20:
		var sh := GenEngine.shop({"kind": "weapons", "settlement": "city"}, s)
		var rows: Array = GenEngine.get_field(sh, "stock")["data"]["rows"]
		check(not rows.is_empty(), "weapon shop has stock")
		var factor := float(GenEngine.get_field(sh, "mood")["data"]["factor"])
		for row: Dictionary in rows:
			if str(row["name"]) == "Longsword":
				check(int(row["cp"]) == GenEngine.round_price(1500 * factor), "longsword priced from SRD (15 gp × mood)")
	var mg := GenEngine.shop({"kind": "magic", "settlement": "village"}, 3)
	for row: Dictionary in GenEngine.get_field(mg, "magic").get("data", {}).get("rows", []):
		check(str(row["rarity"]) == "common", "village magic shop: commons only")
	var tv := GenEngine.tavern({"tier": "poor"}, 11)
	check(GenEngine.field_text(tv, "rooms").begins_with("1 sp"), "poor inn room = 1 sp (SRD): " + GenEngine.field_text(tv, "rooms"))
	check(GenEngine.get_field(tv, "menu").get("items", []).size() >= 3, "tavern menu items")
	check(GenEngine.price(4) == "4 cp" and GenEngine.price(250) == "2 gp 5 sp" and GenEngine.price(150000) == "1,500 gp", "price formatting: " + GenEngine.price(150000))


func _test_tables_parse() -> void:
	var md := "# Weather\n| d8 | Weather |\n|---|---|\n| 1-3 | Clear |\n| 4–6 | Rain |\n| 7 | Storm |\n| 8 | Fog |\n"
	var p := GenTables.parse(md)
	check(p["ok"] and str(p["name"]) == "Weather", "markdown table parsed with name")
	check((p["rows"] as Array).size() == 4 and int(p["rows"][0]["weight"]) == 3 and int(p["rows"][2]["weight"]) == 1, "md ranges → weights")
	var t := {"rows": p["rows"]}
	check(GenTables.die_size(t) == 8 and GenTables.die_label(t) == "d8", "d8 table")
	check(GenTables.row_for_face(t, 5) == 1 and GenTables.row_for_face(t, 8) == 3, "faces → rows")
	var csv := "weight,text\n3,\"Goblins, lots of them\"\n1,A lost child\n"
	var pc := GenTables.parse(csv)
	check(pc["ok"] and (pc["rows"] as Array).size() == 2 and int(pc["rows"][0]["weight"]) == 3 and str(pc["rows"][0]["text"]) == "Goblins, lots of them", "csv with weights + quotes: %s" % [pc["rows"]])
	var csv2 := "1-2,Wolves\n3-6,Nothing\n"
	var pc2 := GenTables.parse(csv2)
	check((pc2["rows"] as Array).size() == 2 and GenTables.die_size({"rows": pc2["rows"]}) == 6, "csv ranges")
	var lst := GenTables.parse("- Apple\n- Pear\n- Plum")
	check((lst["rows"] as Array).size() == 3 and GenTables.die_size({"rows": lst["rows"]}) == 3, "plain list")
	var d100 := GenTables.parse("| d100 | Loot |\n|--|--|\n| 01-50 | Copper |\n| 51-99 | Silver |\n| 00 | Gold |")
	check(GenTables.die_size({"rows": d100["rows"]}) == 100, "d100 with 00 = 100: %d" % GenTables.die_size({"rows": d100["rows"]}))
	var gap := GenTables.parse("1-2 | A\n4 | B")
	check(not (gap["warnings"] as Array).is_empty(), "gap warning")
	var rt := GenTables.to_text({"rows": p["rows"]})
	check(rt.begins_with("1-3 | Clear") and GenTables.parse(rt)["rows"] == p["rows"], "to_text round trip")
	check(not GenTables.parse("")["ok"], "empty text not ok")


func _test_tables_roll() -> void:
	var w := GenTables.create("Weather", [{"weight": 1, "text": "Rain for [[1d4]] hours"}])
	var road := GenTables.create("Road", [{"weight": 1, "text": "Weather: [[table:weather]] · [[gen:name:dwarvish]] · [[table:Missing]] · [[My note]]"}])
	var r := GenTables.roll(road, {"seed": 4})
	check(r["ok"] and str(r["text"]).begins_with("Weather: Rain for "), "nested table + dice: " + str(r["text"]))
	check(str(r["text"]).contains("[Missing?]"), "unknown table marked")
	check(str(r["text"]).contains("[[My note]]"), "unknown [[link]] kept literally")
	var r2 := GenTables.roll(road, {"seed": 4})
	check(r2["text"] == r["text"], "table roll deterministic")
	var loop := GenTables.create("Loop", [{"weight": 1, "text": "again [[table:Loop]]"}])
	var rl := GenTables.roll(loop, {"seed": 1})
	check(str(rl["text"]) == "again …", "self reference stops: " + str(rl["text"]))
	check(GenTables.find("ROAD")["id"] == road["id"], "find by name, case-insensitive")
	var res := GenEngine.generate("table", {"table_id": road["id"]}, 8)
	check(res.get("kind", "") == "table" and GenEngine.field_text(res, "roll") == "1–1: 1", "table result: %s" % GenEngine.field_text(res, "roll"))
	var again := GenEngine.reroll(res, "", 9)
	check(again.get("kind", "") == "table", "table re-roll")
	check(GenTables.list().size() == 3, "list tables")
	GenTables.delete(loop["id"])
	check(GenTables.get_table(loop["id"]).is_empty(), "delete table")
	var ex := GenTables.create_example()
	check(GenTables.die_size(ex) == 8, "example weather table d8")
	# import file
	var path := App.ws("cache", "gen_import_test.md")
	Store.ensure_dir(path.get_base_dir())
	Store.write_text(path, "# Trinkets\n| d4 | Trinket |\n|---|---|\n| 1 | A tin whistle |\n| 2 | A glass eye |\n| 3-4 | A map scrap |\n")
	var imp := GenTables.import_file(path)
	check(imp["ok"] and str(imp["table"]["name"]) == "Trinkets" and GenTables.die_size(imp["table"]) == 4, "import md file")
	for t in GenTables.list():
		GenTables.delete(str(t["id"]))
	check(w.has("id"), "weather table created")


func _test_notes() -> void:
	var c := Campaigns.create_campaign("Gen test")
	var s := Campaigns.create_session(c["id"], "S1")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Market")
	var n := GenEngine.npc({}, 77)
	var note := GenEngine.save_note(n, c["id"])
	check(str(note.get("type", "")) == "npc" and str(note.get("title", "")) == GenEngine.field_text(n, "name"), "save as NPC note")
	var full := Notes.get_note(str(note["id"]))
	check(str(full.get("body", "")).contains(GenEngine.field_text(n, "secret")), "note body contains the fields")
	var tv := GenEngine.tavern({}, 5)
	var n2 := GenEngine.add_to_scene(tv, sc)
	check(str(n2.get("scene", "")) == str(sc["id"]) and str(n2.get("type", "")) == "location", "add to scene → linked location note")
	check(Notes.notes_for_scene(str(sc["id"])).size() == 1, "scene lists the note")


func _test_german() -> void:
	I18n.setup("de")
	var n := GenEngine.npc({"species": "dwarf", "gender": "f"}, 8)
	check(GenEngine.field_text(n, "species").begins_with("Zwergin (weiblich"), "German species/gender: " + GenEngine.field_text(n, "species"))
	check(GenEngine.field_text(n, "appearance").contains("; hat "), "German appearance pattern")
	var tv := GenEngine.tavern({"tier": "modest"}, 3)
	check(GenEngine.field_text(tv, "atmosphere").contains("Es riecht nach"), "German tavern atmosphere")
	check(GenEngine.field_text(tv, "rooms").contains("SM"), "German coin abbreviation: " + GenEngine.field_text(tv, "rooms"))
	var names_de: Array[String] = []
	for s in 40:
		names_de.append(GenEngine.tavern_name(GenEngine.rng(s, "t")))
	var zum := 0
	for t: String in names_de:
		if t.begins_with("Zum ") or t.begins_with("Zur "):
			zum += 1
	check(zum > 5, "German tavern names use Zum/Zur: %s" % [names_de.slice(0, 5)])
	check(GenEngine.num(12345) == "12.345", "German thousands separator")
	var md := GenEngine.to_markdown(GenEngine.rumour({}, 2))
	check(md.contains("**Gerücht:**") or md.contains("Gerücht"), "German labels in markdown: " + md.left(80))
	I18n.setup("en")
