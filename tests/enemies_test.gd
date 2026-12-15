extends Node
## Logic tests of enemies/: EncounterGen (budgets, generation, rerolls, dice, tables), EnemyDB
## (records, filters, groups, overlay, conversion), EncounterTables storage, EnemyForm round trip,
## EncounterPanel headless.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/enemies_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func rec(ref: String, name: String, cr: String, type: String = "humanoid", envs: Array = []) -> Dictionary:
	return {"ref": ref, "src": "mine" if ref.begins_with("lib:") else "compendium", "id": ref.substr(4), "name": name,
		"cr": cr, "cr_num": EnemyDB.cr_value(cr), "xp": EnemyDB.cr_xp(cr), "type": type, "type_text": type,
		"size": "Medium", "envs": envs, "token_asset": "", "portrait_asset": "", "source_name": "", "summary": "", "hp": 7, "ac": 12}


func pool() -> Array:
	return [
		rec("cmp:a:goblin", "Goblin", "1/4", "humanoid", ["forest", "hill"]),
		rec("cmp:a:wolf", "Wolf", "1/4", "beast", ["forest", "grassland"]),
		rec("cmp:a:bugbear", "Bugbear", "1", "humanoid", ["forest"]),
		rec("cmp:a:ogre", "Ogre", "2", "giant", ["hill"]),
		rec("cmp:a:owlbear", "Owlbear", "3", "monstrosity", ["forest"]),
		rec("cmp:a:troll", "Troll", "5", "giant", ["mountain"]),
		rec("cmp:a:rat", "Rat", "0", "beast", ["urban"]),
		rec("cmp:a:dragon", "Young Dragon", "10", "dragon", ["mountain"]),
	]


func run() -> void:
	await Library.wait_idle()
	EnemyDB.reset_cache()
	test_budgets()
	test_generate()
	test_dice()
	test_tables_logic()
	test_db()
	test_tables_storage()
	test_form()
	await test_panel()
	print("enemies tests done, failures: %d" % failures)


func test_budgets() -> void:
	# SRD 5.2 Combat Encounters: XP Budget per Character
	check(EncounterGen.budget([1, 1, 1, 1], "moderate") == 300, "4 × level 1 moderate = 300")
	check(EncounterGen.budget([5, 5, 5, 5, 5], "moderate") == 3750, "5 × level 5 moderate = 3750 (DMG 2024 example)")
	check(EncounterGen.budget([15, 15, 15, 15, 15, 15], "high") == 46800, "6 × level 15 high = 46800")
	check(EncounterGen.budget([20], "high") == 22000, "level 20 high = 22000")
	check(EncounterGen.budget([3, 4], "low") == 400, "mixed levels sum")
	var b := EncounterGen.budgets([3, 3, 3, 3])
	check(int(b["low"]) == 600 and int(b["moderate"]) == 900 and int(b["high"]) == 1600, "budgets dict for 4 × level 3: %s" % b)
	check(EncounterGen.rate(600, [3, 3, 3, 3]) == "low", "600 XP low")
	check(EncounterGen.rate(601, [3, 3, 3, 3]) == "moderate", "601 XP moderate")
	check(EncounterGen.rate(1600, [3, 3, 3, 3]) == "high", "1600 XP high")
	check(EncounterGen.rate(1601, [3, 3, 3, 3]) == "over", "1601 over")
	check(EncounterGen.rate(0, [3]) == "", "0 XP no rating")
	check(EncounterGen.party({"party_level": 4, "party_size": 3}) == [4, 4, 4], "party from level/size")
	check(EnemyDB.cr_xp("1/4") == 50 and EnemyDB.cr_xp(0.5) == 100 and EnemyDB.cr_xp("30") == 155000, "CR -> XP")
	check(EnemyDB.normalize_cr(0.125) == "1/8" and EnemyDB.cr_value("1/2") == 0.5 and EnemyDB.cr_value("") < 0.0, "CR normalisation")


func test_generate() -> void:
	var opts := {"pool": pool(), "levels": [3, 3, 3, 3], "difficulty": "moderate", "seed": 42}
	var a := EncounterGen.generate(opts)
	var b := EncounterGen.generate(opts)
	check(JSON.stringify(a["groups"]) == JSON.stringify(b["groups"]), "same seed -> same encounter")
	check(not (a["groups"] as Array).is_empty(), "something generated")
	check(int(a["xp"]) <= int(a["budget"]) and int(a["budget"]) == 900, "within budget: %d / %d" % [a["xp"], a["budget"]])
	check(int(a["xp"]) == EncounterGen.total_xp(a["groups"]), "xp total consistent")
	var different := false
	for s in range(1, 30):
		opts["seed"] = s
		var r := EncounterGen.generate(opts)
		check(int(r["xp"]) <= 900, "seed %d within budget (%d)" % [s, r["xp"]])
		check(EncounterGen.total_count(r["groups"]) <= 8, "seed %d max creatures default 2/char" % s)
		check((r["groups"] as Array).size() <= 3, "seed %d max 3 stat blocks" % s)
		check(int(r["xp"]) >= 450, "seed %d spends a fair share of the budget (%d)" % [s, r["xp"]])
		if JSON.stringify(r["groups"]) != JSON.stringify(a["groups"]):
			different = true
	check(different, "different seeds give different encounters")
	# filters
	var f := EncounterGen.generate({"pool": pool(), "levels": [3, 3, 3, 3], "difficulty": "high", "seed": 7, "envs": ["hill"]})
	for g: Dictionary in f["groups"]:
		check(str(g["ref"]) in ["cmp:a:goblin", "cmp:a:ogre"], "env filter respected: %s" % g["ref"])
	var t := EncounterGen.generate({"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 3, "types": ["giant"]})
	for g: Dictionary in t["groups"]:
		check(g["type"] == "giant", "type filter respected")
	var c := EncounterGen.generate({"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 3, "cr_min": 1.0, "cr_max": 3.0})
	for g: Dictionary in c["groups"]:
		check(EnemyDB.cr_value(g["cr"]) >= 1.0 and EnemyDB.cr_value(g["cr"]) <= 3.0, "CR filter respected")
	var one := EncounterGen.generate({"pool": pool(), "levels": [3, 3, 3, 3], "seed": 5, "max_creatures": 2, "max_kinds": 1})
	check(EncounterGen.total_count(one["groups"]) <= 2 and (one["groups"] as Array).size() <= 1, "max creatures / kinds respected")
	var same := EncounterGen.generate({"pool": pool(), "levels": [3, 3, 3, 3], "difficulty": "high", "seed": 11, "same_type": true, "max_kinds": 3})
	var types := {}
	for g: Dictionary in same["groups"]:
		types[g["type"]] = true
	check(types.size() <= 1, "same_type: one creature type")
	var none := EncounterGen.generate({"pool": pool(), "levels": [1], "seed": 1, "envs": ["underwater"]})
	check((none["groups"] as Array).is_empty() and (none["warnings"] as Array).has("No enemies match the filters."), "empty pool warns")
	var tiny := EncounterGen.generate({"pool": [rec("cmp:a:dragon", "Young Dragon", "10", "dragon")], "levels": [1], "seed": 1})
	check((tiny["groups"] as Array).is_empty() and (tiny["warnings"] as Array).has("No enemy fits into the XP budget."), "nothing fits warns")
	# CR 0 only when asked for (SRD: use CR 0 creatures sparingly)
	var rats := [rec("cmp:a:rat", "Rat", "0", "beast")]
	check((EncounterGen.generate({"pool": rats, "levels": [1, 1], "seed": 2})["groups"] as Array).is_empty(), "CR 0 excluded by default")
	check(not (EncounterGen.generate({"pool": rats, "levels": [1, 1], "seed": 2, "cr_min": 0.0})["groups"] as Array).is_empty(), "CR 0 allowed with CR from 0")
	# locks and rerolls
	opts["seed"] = 42
	var base := EncounterGen.generate({"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 99})
	check((base["groups"] as Array).size() >= 1, "base encounter")
	base["groups"][0]["locked"] = true
	var kept_ref: String = base["groups"][0]["ref"]
	var kept_count: int = base["groups"][0]["count"]
	var again := EncounterGen.reroll_unlocked(base, {"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 100})
	var found := false
	for g: Dictionary in again["groups"]:
		if g["ref"] == kept_ref and int(g["count"]) == kept_count and bool(g["locked"]):
			found = true
	check(found, "locked group survives reroll")
	check(int(again["xp"]) <= int(again["budget"]), "reroll within budget")
	var two := EncounterGen.generate({"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 1234, "max_kinds": 3})
	if (two["groups"] as Array).size() >= 2:
		var old_ref: String = two["groups"][1]["ref"]
		var other_ref: String = two["groups"][0]["ref"]
		var rr := EncounterGen.reroll_one(two, 1, {"pool": pool(), "levels": [5, 5, 5, 5], "difficulty": "high", "seed": 77})
		var refs: Array = (rr["groups"] as Array).map(func(g: Dictionary) -> String: return str(g["ref"]))
		check(refs.has(other_ref), "reroll_one keeps the other entries")
		check(not refs.has(old_ref) or (rr["warnings"] as Array).has("No other enemy fits into the XP budget."), "reroll_one replaces the entry")
		check(int(rr["xp"]) <= int(rr["budget"]), "reroll_one within budget")
	# recompute after a manual count change
	two["groups"][0]["count"] = 30
	var over := EncounterGen.recompute(two)
	check(over["rating"] == "over", "manual count over budget rated 'over'")
	# entries without refs (manual) convert
	var e := EncounterGen.to_entries([{"ref": "", "name": "Bandit", "count": 3, "cr": "1/8", "xp": 25}])
	check(e.size() == 1 and int(e[0]["count"]) == 3 and e[0]["name"] == "Bandit" and e[0]["cr"] == "1/8", "manual group -> encounter entry")


func test_dice() -> void:
	check(EncounterGen.valid_dice("1d4+1") and EncounterGen.valid_dice("2d6 - 1") and EncounterGen.valid_dice("d8") and EncounterGen.valid_dice("3") and EncounterGen.valid_dice("2W6"), "valid dice")
	check(not EncounterGen.valid_dice("abc") and not EncounterGen.valid_dice("") and not EncounterGen.valid_dice("1d0"), "invalid dice")
	check(EncounterGen.dice_range("1d4+1") == Vector2i(2, 5), "range 1d4+1")
	check(EncounterGen.dice_range("2d6") == Vector2i(2, 12), "range 2d6")
	check(EncounterGen.average("2d6+2") == 9 and EncounterGen.average("4d8") == 18, "averages")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var lo := 99
	var hi := 0
	for i in 400:
		var v := EncounterGen.roll("1d4+1", rng)
		lo = mini(lo, v)
		hi = maxi(hi, v)
	check(lo == 2 and hi == 5, "rolls cover 2..5 (%d..%d)" % [lo, hi])
	check(EncounterGen.roll("3", rng) == 3, "constant quantity")


func test_tables_logic() -> void:
	var t := Model.encounter_table("Test")
	var r1 := Model.encounter_table_row("nothing")
	r1["weight"] = 10
	var r2 := Model.encounter_table_row("enemies")
	r2["weight"] = 6
	r2["enemies"] = [{"ref": "", "name": "Goblin", "qty": "1d4+1"}]
	var r3 := Model.encounter_table_row("text")
	r3["weight"] = 4
	r3["text"] = "A storm"
	t["rows"] = [r1, r2, r3]
	check(EncounterGen.table_die(t) == 20, "die = sum of weights")
	var ranges := EncounterGen.table_ranges(t)
	check(ranges[0] == Vector2i(1, 10) and ranges[1] == Vector2i(11, 16) and ranges[2] == Vector2i(17, 20), "ranges")
	check(EncounterGen.range_text(ranges[1]) == "11–16" and EncounterGen.range_text(Vector2i(3, 3)) == "3", "range text")
	check(EncounterGen.row_for_face(t, 1) == 0 and EncounterGen.row_for_face(t, 16) == 1 and EncounterGen.row_for_face(t, 20) == 2 and EncounterGen.row_for_face(t, 21) == -1, "face -> row")
	var res := EncounterGen.roll_table(t, {"face": 12, "seed": 3, "levels": [1, 1, 1, 1]})
	check(res["ok"] and res["row_index"] == 1 and res["kind"] == "enemies", "forced face 12 -> enemy row")
	var g: Dictionary = res["groups"][0]
	check(int(g["count"]) >= 2 and int(g["count"]) <= 5 and g["name"] == "Goblin", "quantity rolled 1d4+1: %s" % g)
	var ev := EncounterGen.roll_table(t, {"face": 18})
	check(ev["kind"] == "text" and ev["text"] == "A storm" and (ev["groups"] as Array).is_empty(), "event row")
	var counts := [0, 0, 0]
	for s in 600:
		var rr := EncounterGen.roll_table(t, {"seed": s})
		counts[int(rr["row_index"])] += 1
	check(counts[0] > counts[1] and counts[1] > counts[2] and counts[2] > 0, "weights shape the distribution: %s" % [counts])
	var a := EncounterGen.roll_table(t, {"seed": 9})
	var b := EncounterGen.roll_table(t, {"seed": 9})
	check(a["roll"] == b["roll"] and JSON.stringify(a["groups"]) == JSON.stringify(b["groups"]), "table roll deterministic per seed")
	check(not EncounterGen.roll_table(Model.encounter_table("x"))["ok"], "empty table not rollable")


func test_db() -> void:
	var it := EnemyDB.create_custom("Cave Troll")
	var id := str(it["id"])
	var doc := Library.load_doc(id)
	doc["cr"] = "5"
	doc["xp"] = 1800
	doc["type"] = "Giant"
	doc["size"] = "Large"
	doc["hp"] = 84
	doc["ac"] = 15
	doc["abilities"]["dex"] = 13
	doc["init_bonus"] = 3
	doc["environments"] = ["underdark", "mountain"]
	doc["actions"] = [{"name": "Claw", "desc": "*Melee Attack Roll:* +7", "kind": "action"}, {"name": "Roar", "desc": "x", "kind": "bonus"}]
	EnemyDB.save_custom(id, doc)
	var r := EnemyDB.record("lib:" + id)
	check(r["name"] == "Cave Troll" and r["src"] == "mine" and r["cr"] == "5" and int(r["xp"]) == 1800, "library record: %s" % r)
	check(r["type"] == "giant" and r["size"] == "Large" and (r["envs"] as Array).has("underdark"), "type/size/env facts")
	var all := EnemyDB.records()
	check(not EnemyDB.filter(all, {"envs": ["underdark"]}).is_empty(), "env filter finds the troll")
	check(EnemyDB.filter(all, {"envs": ["desert"], "source": "mine"}).filter(func(x: Dictionary) -> bool: return x["ref"] == "lib:" + id).is_empty(), "env filter excludes")
	check(EnemyDB.filter(all, {"text": "cave tro"}).size() >= 1, "text search")
	check(EnemyDB.filter(all, {"cr_min": 6.0}).filter(func(x: Dictionary) -> bool: return x["ref"] == "lib:" + id).is_empty(), "cr filter excludes")
	check(EnemyDB.type_key("Humanoid (Goblinoid)") == "humanoid" and EnemyDB.type_key("swarm of Tiny beasts") == "beast" and EnemyDB.type_key("thing") == "", "type keys")
	check(EnemyDB.size_key("large") == "Large" and EnemyDB.size_key("Medium or Small") == "Medium", "size keys")
	# entry conversion
	var e := EnemyDB.encounter_entry("lib:" + id, 2)
	check(e["creature_id"] == id and int(e["count"]) == 2 and int(e["hp"]) == 84 and int(e["ac"]) == 15 and e["cr"] == "5" and int(e["init_bonus"]) == 3, "encounter entry from custom enemy: %s" % e)
	var entries := EncounterGen.to_entries({"groups": [{"ref": "lib:" + id, "name": "Cave Troll", "count": 3, "cr": "5", "xp": 1800}]})
	check(entries.size() == 1 and entries[0]["creature_id"] == id and int(entries[0]["count"]) == 3, "to_entries uses the doc")
	for k: String in Model.encounter_entry().keys():
		check(entries[0].has(k), "entry has key " + k)
	# drag data
	var dd := EnemyDB.drag_data(r)
	check(dd["type"] == "dmc_enemy" and dd["creature_id"] == id and dd["ref"] == "lib:" + id, "drag data")
	# groups
	var g := EnemyDB.create_group("Trolls")
	EnemyDB.set_in_group(str(g["id"]), "lib:" + id, true)
	check(EnemyDB.groups_of("lib:" + id).has(str(g["id"])), "group membership")
	check(EnemyDB.filter(EnemyDB.records(), {"group_id": str(g["id"])}).size() == 1, "group filter")
	EnemyDB.reset_cache()
	check(EnemyDB.get_group(str(g["id"]))["name"] == "Trolls", "groups persisted")
	EnemyDB.rename_group(str(g["id"]), "Hill trolls")
	check(EnemyDB.get_group(str(g["id"]))["name"] == "Hill trolls", "rename group")
	var empty_g := EnemyDB.create_group("Empty")
	check(EnemyDB.filter(EnemyDB.records(), {"group_id": str(empty_g["id"])}).is_empty(), "empty group matches nothing")
	# generator with group theme over the real DB
	var gen := EncounterGen.generate({"levels": [5, 5, 5, 5], "difficulty": "high", "seed": 1, "group_id": str(g["id"])})
	check((gen["groups"] as Array).size() == 1 and gen["groups"][0]["ref"] == "lib:" + id, "theme group drives the generator: %s" % [gen["groups"]])
	# overlay (compendium monster additions)
	EnemyDB.set_overlay("src:monster:x", {"environments": ["forest"], "token_asset": "tok1"})
	EnemyDB.reset_cache()
	var o := EnemyDB.overlay("src:monster:x")
	check(o["environments"] == ["forest"] and o["token_asset"] == "tok1" and o["portrait_asset"] == "", "overlay persisted")
	EnemyDB.set_overlay("src:monster:x", {})
	check(EnemyDB.overlay("src:monster:x")["environments"].is_empty(), "overlay cleared")
	# set_field on a custom enemy
	EnemyDB.set_field("lib:" + id, "portrait_asset", "p1")
	check(str(Library.load_doc(id).get("portrait_asset", "")) == "p1", "set_field writes the doc")
	# duplicate + delete
	var copy := EnemyDB.duplicate_custom("lib:" + id)
	check(not copy.is_empty() and str(copy["id"]) != id and Library.load_doc(str(copy["id"]))["hp"] == 84, "duplicate custom enemy")
	EnemyDB.delete_custom(str(copy["id"]))
	check(not Library.has_item(str(copy["id"])), "delete custom enemy")
	EnemyDB.delete_custom(id)
	check(not EnemyDB.groups_of("lib:" + id).has(str(g["id"])), "deleting forgets group refs")
	check(EnemyDB.record("lib:" + id).is_empty() and EnemyDB.record("cmp:nope:monster:x").is_empty(), "unknown refs")
	check(EnemyDB.creature_doc("cmp:nope:monster:x").is_empty() and EnemyDB.duplicate_custom("cmp:nope").is_empty(), "unknown compendium refs are handled")
	# render does not crash and shows sections
	var d2 := Model.creature("X")
	d2["actions"] = [{"name": "Bite", "desc": "**Hit:** 5", "kind": "action"}, {"name": "Tail", "desc": "", "kind": "legendary"}]
	d2["legendary_intro"] = "3 per round"
	d2["environments"] = ["forest"]
	var bb := EnemyRender.bbcode(d2)
	check(bb.contains("Bite") and bb.contains("3 per round") and bb.contains("Forest") and bb.contains("Legendary actions"), "render: actions, legendary intro, environments")


func test_tables_storage() -> void:
	var t := EncounterTables.create("Road", "Kingdom")
	var row := Model.encounter_table_row("text")
	row["weight"] = 3
	row["text"] = "Merchants"
	t["rows"] = [row]
	EncounterTables.save(t)
	var back := EncounterTables.get_table(str(t["id"]))
	check(back["name"] == "Road" and back["region"] == "Kingdom" and int(back["rows"][0]["weight"]) == 3, "table round trip")
	check(EncounterTables.list().size() >= 1, "list tables")
	var dup := EncounterTables.duplicate_table(str(t["id"]))
	check(not dup.is_empty() and str(dup["id"]) != str(t["id"]) and str(dup["rows"][0]["id"]) != str(row["id"]), "duplicate table")
	var ex := EncounterTables.create_example(pool())
	check(EncounterGen.table_die(ex) == 20, "example table is a d20 (got d%d)" % EncounterGen.table_die(ex))
	var ex0 := EncounterTables.create_example([])
	check(EncounterGen.table_die(ex0) == 20, "example table without enemies is a d20")
	EncounterTables.delete(str(t["id"]))
	check(EncounterTables.get_table(str(t["id"])).is_empty(), "delete table")
	# tolerant loading: missing keys, bad weights
	Store.write_json(EncounterTables.tables_dir().path_join("broken.json"), {"name": "Old", "rows": [{"kind": "text", "weight": 0}]})
	var b := EncounterTables.get_table("broken")
	check(b["id"] == "broken" and int(b["rows"][0]["weight"]) == 1 and b["rows"][0].has("enemies"), "old/partial table filled")


func test_form() -> void:
	var f := EnemyForm.new()
	add_child(f)
	var d := Model.creature("Goblin Boss")
	d["type"] = "Humanoid (Goblinoid)"
	d["size"] = "Small"
	d["cr"] = "1"
	d["xp"] = 200
	d["hp"] = 21
	d["hit_dice"] = "6d6"
	d["abilities"]["dex"] = 15
	d["environments"] = ["forest"]
	d["traits"] = [{"name": "Nimble", "desc": "Disengage"}]
	d["actions"] = [{"name": "Scimitar", "desc": "+4", "kind": "action"}, {"name": "Redirect", "desc": "x", "kind": "reaction"}]
	d["legendary_intro"] = ""
	d["custom_key"] = 5
	f.load_doc(d)
	var out := f.get_doc()
	check(out["name"] == "Goblin Boss" and out["size"] == "Small" and out["cr"] == "1" and int(out["xp"]) == 200, "form basics")
	check(str(out["type"]) == "Humanoid (Goblinoid)", "type round trip: %s" % out["type"])
	check(int(out["hp"]) == 21 and out["hit_dice"] == "6d6" and int(out["abilities"]["dex"]) == 15, "form numbers")
	check(out["environments"] == ["forest"], "form environments")
	check((out["traits"] as Array).size() == 1 and (out["actions"] as Array).size() == 2, "traits/actions kept")
	var kinds: Array = (out["actions"] as Array).map(func(a: Dictionary) -> String: return str(a["kind"]))
	check(kinds == ["action", "reaction"], "action kinds kept: %s" % [kinds])
	check(int(out.get("custom_key", 0)) == 5, "unknown keys preserved")
	f.queue_free()


func test_panel() -> void:
	var p := EncounterPanel.new()
	p.custom_minimum_size = Vector2(900, 600)
	add_child(p)
	p.setup({"party_level": 2, "party_size": 3})
	await get_tree().process_frame
	check(p.party_levels() == [2, 2, 2], "panel party from opts: %s" % [p.party_levels()])
	p.show_groups([{"ref": "", "name": "Bandit", "count": 4, "cr": "1/8", "xp": 25, "locked": false}])
	check(int(p.result["xp"]) == 100 and p.entries().size() == 1, "panel shows external groups")
	p.generate()
	check(not p.result.is_empty(), "panel generate runs headless")
	# XP numbers use the locale's digit grouping (German: 1.050, English: 1,050)
	var lang := I18n.language
	I18n.language = "de"
	check(EncounterPanel._thousands(1050) == "1.050", "German digit grouping: %s" % EncounterPanel._thousands(1050))
	I18n.language = "en"
	check(EncounterPanel._thousands(-1234567) == "-1,234,567", "English digit grouping")
	I18n.language = lang
	p.queue_free()
	await get_tree().process_frame
