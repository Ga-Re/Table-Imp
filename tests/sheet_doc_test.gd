extends Node
## Tests for sheets/model: the character factory (sheet, save_proficiencies, no death_saves), SheetDoc (defaults, normalize,
## effective values with offset/pin/default/proj fallback, release_pins, overrides, class levels) and SheetProject
## (projection types and units, sheet.proj, HP rules, null keys, foreign edits incl. language-only differences).
## Run with a scratch workspace: DMC_WORKSPACE=<dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_doc_test.gd

const FIXTURE := "res://tests/fixtures/sheets/derived_fixture.json"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s (%s), expected %s (%s)" % [msg, a, type_string(typeof(a)), b, type_string(typeof(b))])


func run() -> void:
	test_factory()
	test_reload_keeps_no_death_saves()
	test_empty_and_sheet()
	test_normalize_round_trip()
	test_effective()
	test_release_pins()
	test_overrides()
	test_class_levels()
	test_write()
	test_write_hp()
	test_write_null_keys()
	test_write_rules_missing()
	test_foreign_edits()
	test_adopt_foreign()
	test_labels()
	print("sheet_doc_test: %d failure(s)" % failures)


func derived() -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	check(d is Dictionary, "derived fixture parses")
	return d if d is Dictionary else {}


## Brom: Kämpfer 3 / Magier 2 with a version-1 sheet and the helper on.
func brom() -> Dictionary:
	var doc := Model.character("Brom")
	var sh := SheetDoc.empty("dnd5e-2024", "dnd5e-2024", true)
	for i in 3:
		(sh["levels"] as Array).append({"class": "fighter", "hp": 6, "hp_how": "avg"})
	for i in 2:
		(sh["levels"] as Array).append({"class": "wizard", "hp": 4, "hp_how": "avg"})
	sh["subclasses"] = {"fighter": "champion"}
	doc["sheet"] = sh
	return doc


func test_factory() -> void:
	var ch := Model.character()
	check(ch.has("sheet") and ch["sheet"] is Dictionary and (ch["sheet"] as Dictionary).is_empty(), "factory has an empty sheet")
	check(ch.get("save_proficiencies") is Array and (ch["save_proficiencies"] as Array).is_empty(), "factory has save_proficiencies []")
	check(not ch.has("death_saves"), "factory has NO death_saves (absence = not dying)")
	# Model.fill on load keeps unknown sheet keys and does not add defaults into a filled sheet
	var loaded := {"id": "x", "sheet": {"v": 1, "zzz": {"keep": true}, "overrides": {"ac": {"value": 18}}}}
	Model.fill(loaded, Model.character())
	check(loaded["sheet"].has("zzz") and loaded["sheet"]["zzz"]["keep"] == true, "Model.fill keeps unknown sheet keys")
	check(not loaded["sheet"].has("items"), "Model.fill adds no sheet defaults")
	check(not loaded.has("death_saves"), "Model.fill brings no death_saves")


func test_reload_keeps_no_death_saves() -> void:
	var ch := Model.character("Dying Dora")
	ch["hp"] = 0
	ch["death_saves"] = {"success": 1, "fail": 1}
	Campaigns.save_character(ch)
	# healing erases the optional key; the file is written without it
	ch.erase("death_saves")
	ch["hp"] = 5
	ch["sheet"] = {"v": 1, "rules": "dnd5e-2024", "zzz": 7}
	Campaigns.save_character(ch)
	Campaigns.reload()
	var back := Campaigns.get_character(str(ch["id"]))
	check(not back.is_empty(), "character re-read after reload")
	check(not back.has("death_saves"), "no death_saves key after Campaigns.reload() (Model.fill on load)")
	check(back.get("sheet") is Dictionary and int(back["sheet"].get("zzz", 0)) == 7, "unknown sheet key survives reload")
	check(back.get("save_proficiencies") is Array, "save_proficiencies filled on load")
	Campaigns.delete_character(str(ch["id"]))


func test_empty_and_sheet() -> void:
	var sh := SheetDoc.empty("dnd5e-2014", "dnd5e-2014", false)
	eq(sh["v"], SheetDoc.VERSION, "empty v")
	eq(sh["rules"], "dnd5e-2014", "empty rules")
	eq(sh["helper"], false, "empty helper")
	for k: String in ["rules_version", "template_version", "rev", "proj", "legacy_until", "swaps", "abilities_base", "abilities_method",
			"abilities_rolls", "abilities_final", "species", "background", "levels", "subclasses", "classes_free", "choices", "feats", "asi",
			"profs_extra", "profs_removed", "spells", "slots_used", "pact_used", "hit_dice_spent", "resources", "items", "attacks_extra",
			"inspiration", "xp", "text", "custom", "overrides", "mapped"]:
		check(sh.has(k), "empty sheet has " + k)
	eq(sh["abilities_base"]["str"], 8, "abilities_base default 8")
	var doc := Model.character()
	check(not SheetDoc.has_sheet(doc), "factory character has no sheet yet")
	var detached := SheetDoc.sheet(doc)
	check(detached.has("items") and (doc["sheet"] as Dictionary).is_empty(), "sheet() of a doc without sheet is detached")
	doc["sheet"] = {"v": 1.0, "rules": "dnd5e-2024", "xp": 300.0, "own": "kept"}
	check(SheetDoc.has_sheet(doc), "has_sheet with v 1.0 (JSON float)")
	var filled := SheetDoc.sheet(doc)
	check(filled == doc["sheet"], "sheet() fills in place")
	check(filled.has("items") and filled.has("profs_extra") and filled["own"] == "kept", "sheet() fills defaults, keeps unknown keys")
	eq(filled["xp"], 300, "sheet() types xp as int")


func test_normalize_round_trip() -> void:
	var doc := brom()
	var sh: Dictionary = doc["sheet"]
	sh["rev"] = 3
	sh["xp"] = 6500
	sh["abilities_rolls"] = [[4, 6, 3, 5]]
	sh["slots_used"] = {"1": 2}
	sh["hit_dice_spent"] = {"d10": 1}
	sh["resources"] = {"second-wind": {"used": 1}}
	sh["items"] = [{"uid": "i1", "ref": "item:chain-mail", "qty": 1, "plus": 0, "equipped": true, "attuned": false,
		"charges": {"max": 3, "used": 1}, "weight": 55}]
	sh["asi"] = [{"at": 4, "class": "fighter", "inc": {"str": 2}}]
	sh["classes_free"] = [{"name": "Hexenjäger", "level": 2}]
	sh["swaps"] = {"bard": {"spells": 1}}
	sh["unknown_future_key"] = {"a": [1, 2]}
	SheetDoc.set_override(doc, "ac", 18, 16, "import", "offset")
	SheetDoc.set_override(doc, "class_text", "Kämpferin 3 / Magierin 2", "Kämpfer 3 / Magier 2", "import", "pin")
	sh["proj"] = {"ac": 18, "darkvision": 24.0, "abilities": {"str": 16}}
	var path := App.ws("sheet_doc_test.json")
	check(Store.write_json(path, doc), "fixture written")
	var back: Dictionary = Store.read_json(path, {})
	check(back["sheet"]["rev"] is float, "JSON gives floats (precondition)")
	SheetDoc.normalize(back)
	var s: Dictionary = back["sheet"]
	eq(s["v"], 1, "v int")
	eq(s["rev"], 3, "rev int")
	eq(s["xp"], 6500, "xp int")
	eq(s["helper"], true, "helper bool")
	eq(s["abilities_base"]["str"], 8, "abilities_base int")
	eq(s["abilities_rolls"][0][1], 6, "rolls int")
	eq(s["levels"][0]["hp"], 6, "level hp int")
	eq(s["slots_used"]["1"], 2, "slots_used int")
	eq(s["hit_dice_spent"]["d10"], 1, "hit dice int")
	eq(s["resources"]["second-wind"]["used"], 1, "resource used int")
	eq(s["items"][0]["qty"], 1, "item qty int")
	eq(s["items"][0]["plus"], 0, "item plus int")
	eq(s["items"][0]["equipped"], true, "item equipped bool")
	eq(s["items"][0]["charges"]["used"], 1, "charges int")
	eq(s["items"][0]["weight"], 55.0, "weight float")
	eq(s["asi"][0]["inc"]["str"], 2, "asi inc int")
	eq(s["asi"][0]["at"], 4, "asi at int")
	eq(s["classes_free"][0]["level"], 2, "free class level int")
	eq(s["swaps"]["bard"]["spells"], 1, "swaps int")
	eq(s["overrides"]["ac"]["value"], 18, "override value int")
	eq(s["overrides"]["ac"]["rule"], 16, "override rule int")
	eq(s["overrides"]["class_text"]["value"], "Kämpferin 3 / Magierin 2", "text override intact")
	eq(s["proj"]["ac"], 18, "proj ac int")
	eq(s["proj"]["darkvision"], 24.0, "proj darkvision float")
	eq(s["proj"]["abilities"]["str"], 16, "proj abilities int")
	check(s.has("unknown_future_key") and SheetDoc.same(s["unknown_future_key"], {"a": [1, 2]}), "unknown keys kept")
	check(SheetDoc.same(back, doc), "round trip equals the original (same())")


func test_effective() -> void:
	var d := derived()
	var doc := brom()
	# no overrides: computed values
	var eff := SheetDoc.effective(d, doc)
	eq(eff["ac"], 18, "eff ac computed")
	eq(eff["hp_max"], 44, "eff hp_max computed")
	eq(eff["class_text"], "Kämpfer 3 / Magier 2", "eff class text")
	eq(eff["subclass_text"], "Champion", "eff subclass text from the first subclass")
	eq(eff["ability.str"], 16, "eff ability")
	eq(eff["save.con"], 6, "eff save")
	eq(eff["skill.sleight_of_hand"], 1, "eff skill")
	eq(eff["darkvision_ft"], 120, "eff darkvision ft")
	check(d["eff"] == eff, "effective stores derived.eff")
	# offset: rule 16, value 18, r 18 -> 20 (the own +2 follows the rules)
	SheetDoc.set_override(doc, "ac", 18, 16, "import", "offset")
	eq(SheetDoc.effective(d, doc)["ac"], 20, "offset: r + value - rule")
	# pin
	SheetDoc.set_override(doc, "hp_max", 50, 44, "manual", "pin")
	eq(SheetDoc.effective(d, doc)["hp_max"], 50, "pin: value")
	# default pin (import of an old factory value)
	SheetDoc.set_override(doc, "spell_dc", 0, 13, "import", "pin", {"default": true})
	eq(SheetDoc.effective(d, doc)["spell_dc"], 0, "default pin: value")
	check(bool(doc["sheet"]["overrides"]["spell_dc"]["default"]), "default flag stored")
	# text override is always a pin
	SheetDoc.set_override(doc, "class_text", "Kämpferin 3 / Magierin 2", "Kämpfer 3 / Magier 2", "import", "offset")
	eq(doc["sheet"]["overrides"]["class_text"]["mode"], "pin", "text override forced to pin")
	eq(SheetDoc.effective(d, doc)["class_text"], "Kämpferin 3 / Magierin 2", "text pin")
	# fallback to sheet.proj: free derive (rs null) without ac / hp_max / darkvision
	var free := {"rules_state": "missing", "level": 5, "pb": 3, "abilities": d["abilities"], "init": {"bonus": 1}}
	var doc2 := brom()
	doc2["sheet"]["proj"] = {"ac": 17, "hp_max": 40, "darkvision": 24.0, "init_bonus": 4, "class_name": "Kämpfer 3 / Magier 2",
		"abilities": {"str": 17, "dex": 12, "con": 16, "int": 14, "wis": 10, "cha": 8}}
	var e2 := SheetDoc.effective(free, doc2)
	eq(e2["ac"], 17, "proj fallback ac")
	eq(e2["hp_max"], 40, "proj fallback hp_max")
	eq(e2["darkvision_ft"], 120, "proj fallback darkvision cells -> ft")
	eq(e2["init"], 4, "rules missing: proj preferred over the free derive")
	eq(e2["ability.str"], 17, "rules missing: proj abilities")
	eq(e2["class_text"], "Kämpfer 3 / Magier 2", "proj fallback class text")
	check(not e2.has("spell_attack"), "no value at all -> key absent")
	# offset while the rules cannot be computed: the last projected value
	SheetDoc.set_override(doc2, "hp_max", 44, 40, "import", "offset")
	eq(SheetDoc.effective(free, doc2)["hp_max"], 40, "offset without r -> proj")
	# rules state "none" (free template): computed where possible, proj only for the rest
	var none := {"rules_state": "none", "init": {"bonus": 2}}
	var e3 := SheetDoc.effective(none, doc2)
	eq(e3["init"], 2, "rules none: computed init")
	eq(e3["ac"], 17, "rules none: proj for uncomputed ac")


func test_release_pins() -> void:
	var d := derived()
	var doc := brom()
	SheetDoc.set_override(doc, "class_text", "Kämpferin 3 / Magierin 2", "Kämpfer 3 / Magier 2", "import", "pin")
	SheetDoc.set_override(doc, "species_text", "Bergzwerg", "Zwerg", "foreign", "pin")
	SheetDoc.set_override(doc, "background_text", "Söldner", "Soldat", "manual", "pin")
	SheetDoc.set_override(doc, "ac", 18, 16, "import", "offset")
	SheetDoc.set_override(doc, "spell_dc", 0, 13, "import", "pin", {"default": true})
	var rel := SheetDoc.release_pins(doc, d)
	check(rel.is_empty(), "nothing released while r == rule (got %s)" % str(rel))
	# the computed values move
	d["class_text"] = "Kämpfer 4 / Magier 2"
	d["species_text"] = "Zwerg (Hügel)"
	d["background_text"] = "Weiser"
	d["ac"]["value"] = 19
	d["spell_dc"] = 14
	var off := doc.duplicate(true)
	off["sheet"]["helper"] = false
	check(SheetDoc.release_pins(off, d).is_empty(), "helper off: nothing released")
	var missing := d.duplicate(true)
	missing["rules_state"] = "missing"
	check(SheetDoc.release_pins(doc.duplicate(true), missing).is_empty(), "rules missing: nothing released")
	rel = SheetDoc.release_pins(doc, d)
	rel.sort()
	eq(rel, ["class_text", "species_text", "spell_dc"] as Array[String], "import/foreign pins whose rule moved are released")
	var ov: Dictionary = doc["sheet"]["overrides"]
	check(ov.has("background_text"), "manual pin never released")
	check(ov.has("ac"), "offset never released")
	# a pin without a rule value gets the computed value instead of being dropped
	SheetDoc.set_override(doc, "subclass_text", "Meister", null, "foreign", "pin")
	check(SheetDoc.release_pins(doc, d).is_empty(), "rule-less pin not released")
	eq(doc["sheet"]["overrides"]["subclass_text"]["rule"], "Champion", "rule-less pin rebased to r")


func test_overrides() -> void:
	var doc := brom()
	for k: String in ["ac", "hp_max", "subclass_text", "ability.str", "save.wis", "skill.sleight_of_hand", "skill.animal-handling", "level", "pb"]:
		check(SheetDoc.is_overridable(k), "overridable: " + k)
	for k: String in ["hp", "conditions", "ability.luck", "save.", "skill.", "skill.Bad Key", "ability.str.x", "abilities", ""]:
		check(not SheetDoc.is_overridable(k), "not overridable: " + k)
	SheetDoc.set_override(doc, "hp", 3, 1, "manual", "pin")
	check(not doc["sheet"]["overrides"].has("hp"), "set_override ignores a state key")
	SheetDoc.set_override(doc, "ac", 18.0, 16.0, "weird", "offset")
	var o: Dictionary = doc["sheet"]["overrides"]["ac"]
	eq(o["value"], 18, "set_override stores ints")
	eq(o["origin"], "manual", "unknown origin -> manual")
	check(o.has("at") and o.has("note") and o["mode"] == "offset", "record fields")
	check(SheetDoc.clear_override(doc, "ac") and not doc["sheet"]["overrides"].has("ac"), "clear_override")
	check(not SheetDoc.clear_override(doc, "ac"), "clear_override of a missing key")
	var a := SheetDoc.new_uid("i")
	var b := SheetDoc.new_uid("i")
	check(a.begins_with("i") and a.length() == 9 and a != b, "new_uid prefix + 8 chars, unique (%s %s)" % [a, b])


func test_class_levels() -> void:
	var doc := brom()
	eq(SheetDoc.class_levels(doc), {"fighter": 3, "wizard": 2}, "class levels from sheet.levels")
	doc["sheet"]["classes_free"] = [{"name": "Hexenjäger", "level": 3.0}]
	eq(SheetDoc.class_levels(doc), {"fighter": 3, "wizard": 2, "hexenjäger": 3}, "free classes included")
	eq(SheetDoc.class_levels(Model.character()), {}, "no sheet -> {}")
	eq(SheetDoc.class_text([{"name": "Kämpfer", "level": 3}]), "Kämpfer", "single class text without level")
	eq(SheetDoc.class_text([{"name": "Kämpfer", "level": 3}, {"name": "Magier", "level": 2}]), "Kämpfer 3 / Magier 2", "multiclass text")
	eq(SheetDoc.class_text([]), "", "no class -> empty text")


func test_write() -> void:
	var d := derived()
	var doc := brom()
	doc["hp"] = 44
	doc["hp_max"] = 44
	var changed := SheetProject.write(doc, d)
	eq(doc["abilities"], {"str": 16, "dex": 12, "con": 16, "int": 14, "wis": 10, "cha": 8}, "abilities ints")
	check(doc["abilities"]["str"] is int, "ability type int")
	eq(doc["level"], 5, "level = sum of classes")
	eq(doc["class_name"], "Kämpfer 3 / Magier 2", "class_name multiclass text")
	eq(doc["subclass"], "Champion", "subclass display name")
	eq(doc["species"], "Zwerg", "species text")
	eq(doc["background"], "Soldat", "background text")
	eq(doc["ac"], 18, "ac int")
	eq(doc["hp_max"], 44, "hp_max int")
	eq(doc["init_bonus"], 1, "init_bonus int")
	eq(doc["speed"], 30, "speed ft int")
	eq(doc["passive_perception"], 13, "passive perception int")
	eq(doc["spell_save_dc"], 13, "spell_save_dc int")
	eq(doc["darkvision"], 24.0, "darkvision 120 ft -> 24.0 cells")
	eq(doc["save_proficiencies"], ["str", "con"], "save proficiencies in ability order")
	eq(doc["languages"], "Gemeinsprache, Zwergisch", "languages text")
	for k: String in SheetDoc.PROJECTION_KEYS:
		check(doc["sheet"]["proj"].has(k), "proj has " + k)
		check(SheetDoc.same(doc["sheet"]["proj"][k], doc[k]), "proj equals flat " + k)
	check("ac" in changed and "class_name" in changed and not ("hp_max" in changed), "changed keys (%s)" % str(changed))
	check(SheetProject.write(doc, d).is_empty(), "second write changes nothing")
	# overrides reach the flat keys
	SheetDoc.set_override(doc, "ac", 18, 16, "import", "offset")
	SheetDoc.set_override(doc, "class_text", "Kämpferin 3 / Magierin 2", "Kämpfer 3 / Magier 2", "import", "pin")
	SheetProject.write(doc, d)
	eq(doc["ac"], 20, "offset override projected")
	eq(doc["class_name"], "Kämpferin 3 / Magierin 2", "text pin projected")
	# class text built from derived.classes when the derive has no class_text
	var d2 := derived()
	d2.erase("class_text")
	var doc2 := brom()
	SheetProject.write(doc2, d2)
	eq(doc2["class_name"], "Kämpfer 3 / Magier 2", "class text from classes")
	(d2["classes"] as Array).pop_back()
	SheetProject.write(doc2, d2)
	eq(doc2["class_name"], "Kämpfer", "single class text")


func test_write_hp() -> void:
	var d := derived()
	var doc := brom()
	doc["hp_max"] = 40
	doc["hp"] = 30
	SheetProject.write(doc, d)
	eq(doc["hp"], 30, "hp unchanged without level_up")
	doc["hp_max"] = 40
	doc["hp"] = 30
	var changed := SheetProject.write(doc, d, {"level_up": true})
	eq(doc["hp"], 34, "level_up: hp grows by the hp_max growth")
	check("hp" in changed, "hp listed as changed")
	doc["hp"] = 44
	d["hp_max"]["value"] = 30
	SheetProject.write(doc, d, {"level_up": true})
	eq(doc["hp"], 30, "hp clamped when hp_max shrinks")
	doc["hp"] = -4
	SheetProject.write(doc, d)
	eq(doc["hp"], 0, "hp clamped at 0")
	doc["hp"] = 12.0
	SheetProject.write(doc, d)
	eq(doc["hp"], 12, "hp typed int")


func test_write_null_keys() -> void:
	# a blank new character: no levels -> level / class_name / subclass untouched
	var doc := Model.character("Blank")
	doc["sheet"] = SheetDoc.empty("dnd5e-2024", "dnd5e-2024", true)
	doc["level"] = 1
	doc["class_name"] = "old text"
	doc["subclass"] = "old sub"
	var d := derived()
	d["level"] = 0
	d["classes"] = []
	d["class_text"] = ""
	d.erase("hp_max")
	var vals := SheetProject.values(doc, d)
	check(not vals.has("level") and not vals.has("class_name") and not vals.has("subclass"), "no classes -> level/class keys skipped")
	check(not vals.has("hp_max"), "uncomputed hp_max without proj skipped")
	SheetProject.write(doc, d)
	eq(doc["level"], 1, "level untouched")
	eq(doc["class_name"], "old text", "class_name untouched")
	eq(doc["subclass"], "old sub", "subclass untouched")
	eq(doc["hp_max"], 10, "hp_max untouched")
	check(not doc["sheet"]["proj"].has("level"), "skipped keys not in proj")


func test_write_rules_missing() -> void:
	# helper on, rules package missing: free derive; the last projected values stay (3.6)
	var d := derived()
	var doc := brom()
	SheetProject.write(doc, d)
	var before := doc.duplicate(true)
	var free := {"rules_state": "missing", "free": true, "level": 5, "pb": 3, "init": {"bonus": 1},
		"abilities": {"str": {"score": 15}, "dex": {"score": 12}, "con": {"score": 16}, "int": {"score": 14}, "wis": {"score": 10}, "cha": {"score": 8}},
		"saves": {"str": {"bonus": 2, "prof": 0}}}
	var changed := SheetProject.write(doc, free)
	check(changed.is_empty(), "rules missing: nothing changes (%s)" % str(changed))
	for k: String in SheetDoc.PROJECTION_KEYS:
		check(SheetDoc.same(doc[k], before[k]), "rules missing keeps " + k)


func test_foreign_edits() -> void:
	var d := derived()
	var doc := brom()
	SheetProject.write(doc, d)
	check(SheetProject.foreign_edits(doc).is_empty(), "no foreign edits right after write")
	doc["ac"] = 19
	doc["save_proficiencies"] = ["con", "str"]
	doc["darkvision"] = 24
	var fe := SheetProject.foreign_edits(doc)
	eq(fe, {"ac": 19}, "changed ac detected; reordered saves and int/float darkvision are no edits")
	doc["class_name"] = "Fighter 3 / Wizard 2"
	check(SheetProject.foreign_edits(doc).has("class_name"), "changed class text without names callable")
	var names := func(key: String, a: String, b: String) -> bool:
		return key == "class_name" and a == "Fighter 3 / Wizard 2" and b == "Kämpfer 3 / Magier 2"
	fe = SheetProject.foreign_edits(doc, names)
	check(not fe.has("class_name") and fe.has("ac"), "language-only class text difference ignored via names")
	doc["class_name"] = "Barbar 5"
	check(SheetProject.foreign_edits(doc, names).has("class_name"), "a real class text change is still reported")
	var no_proj := Model.character()
	check(SheetProject.foreign_edits(no_proj).is_empty(), "no sheet -> no foreign edits")


func test_adopt_foreign() -> void:
	var d := derived()
	var doc := brom()
	SheetProject.write(doc, d)
	doc["ac"] = 19
	doc["species"] = "Bergzwerg"
	doc["abilities"]["str"] = 18
	doc["save_proficiencies"] = ["str", "con", "wis"]
	doc["darkvision"] = 12.0
	var keys := SheetProject.adopt_foreign(doc, d, SheetProject.foreign_edits(doc))
	keys.sort()
	eq(keys, ["ability.str", "ac", "darkvision_ft", "save.wis", "species_text"] as Array[String], "adopted keys")
	var ov: Dictionary = doc["sheet"]["overrides"]
	eq(ov["ac"]["mode"], "offset", "helper on: number -> offset")
	eq(ov["ac"]["origin"], "foreign", "origin foreign")
	eq(ov["ac"]["rule"], 18, "rule = computed value")
	eq(ov["species_text"]["mode"], "pin", "text -> pin")
	eq(ov["darkvision_ft"]["value"], 60, "darkvision cells -> ft")
	check(SheetDoc.same(doc["sheet"]["profs_extra"]["saves"], [{"key": "wis", "origin": "foreign"}]), "extra save proficiency")
	SheetProject.write(doc, d)
	eq(doc["ac"], 19, "foreign ac kept by the next write")
	eq(doc["species"], "Bergzwerg", "foreign species kept")
	eq(doc["abilities"]["str"], 18, "foreign ability kept")
	eq(doc["darkvision"], 12.0, "foreign darkvision kept")
	check(SheetProject.foreign_edits(doc).is_empty(), "no foreign edits after adopting + writing")
	d["ac"]["value"] = 20
	SheetProject.write(doc, d)
	eq(doc["ac"], 21, "the foreign +1 follows the rules")
	# helper off -> manual pins
	var doc2 := brom()
	doc2["sheet"]["helper"] = false
	SheetProject.write(doc2, derived())
	doc2["hp_max"] = 50
	SheetProject.adopt_foreign(doc2, derived(), SheetProject.foreign_edits(doc2))
	eq(doc2["sheet"]["overrides"]["hp_max"]["origin"], "manual", "helper off: manual")
	eq(doc2["sheet"]["overrides"]["hp_max"]["mode"], "pin", "helper off: pin")


func test_labels() -> void:
	I18n.setup("de")
	eq(SheetDoc.label("ac"), "Rüstungsklasse", "label ac (de)")
	eq(SheetDoc.label("speed"), "Bewegungsrate", "label speed##sheet (de)")
	eq(SheetDoc.label("ability.str"), "Stärke", "label ability (de)")
	eq(SheetDoc.label("save.dex"), "Rettungswurf: Geschicklichkeit", "label save (de)")
	eq(SheetDoc.label("skill.sleight_of_hand", func(s: String) -> String: return "Fingerfertigkeit" if s == "sleight_of_hand" else s),
		"Fingerfertigkeit", "skill label via callable")
	I18n.setup("en")
	eq(SheetDoc.label("speed"), "Speed", "label speed (en, context stripped)")
	eq(SheetDoc.label("skill.sleight_of_hand"), "Sleight Of Hand", "skill label fallback")
