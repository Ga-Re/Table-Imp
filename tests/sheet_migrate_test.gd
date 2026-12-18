extends Node
## Tests for sheets/migrate (P5): SheetMapper (matching, confidences, class parsing, scores, edition signals) and
## SheetMigrate (rule set choice, blank = new character, missing rules package + remap, helper decision, every flat
## projection value kept, SaveBonus unchanged, add_level after migration, backup / restore, idempotent ensure).
## Uses the REAL official 2024 rules package (installed into the scratch workspace) and P2's mini 2014 fixture as the
## 2014 rule set (id dnd5e-2014; the real 2014 package is built in the same layer).
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_migrate_test.gd

const RULES24 := "res://official-packages/rules-dnd5e-2024.json"
const MINI14 := "res://tests/fixtures/sheets/rules_mini_2014.json"
const FIX := "res://tests/fixtures/sheets/legacy_%s.json"
const NOW := 1766000000
const FIXTURES: Array[String] = ["brom", "multi", "mismatch", "rockgnome", "hilldwarf", "halforc", "goliath", "woodelf", "empty",
	"hexenjaeger", "pf2e", "saves_fighter", "saves_wizard", "dying", "defaults", "str22", "fuzzy"]

var failures := 0
var rs24: RuleSet
var rs14: RuleSet
var rs14g: RuleSet      # mini 2014 + a gnome with the Rock Gnome subrace (tie test)


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	var lang := I18n.language
	I18n.setup("en")
	_clean_rules()
	var r := RuleSets.install_file(RULES24, "official")
	check(bool(r["ok"]), "install the real 2024 rules package (%s)" % str(r.get("error", "")))
	rs24 = RuleSets.get_set("dnd5e-2024")
	check(rs24 != null, "2024 rule set loads")
	rs14 = RuleSet.from_data(mini14(false), "official")
	rs14g = RuleSet.from_data(mini14(true), "official")
	check(rs14 != null and rs14g != null, "mini 2014 rule sets load")
	if rs24 == null or rs14 == null or rs14g == null:
		print("sheet_migrate_test: %d failure(s)" % failures)
		return
	test_mapper_match()
	test_parse_classes()
	test_rule_choice()
	test_blank()
	test_every_fixture("en")
	I18n.setup("de")
	test_every_fixture("de")
	I18n.setup("en")
	test_helper_decisions()
	test_mismatch()
	test_missing_package_and_remap()
	test_fuzzy_confirm()
	test_add_level_after_migration()
	await test_ensure_backup_restore()
	test_ensure_campaign_and_blank()
	_clean_rules()
	RuleSets.refresh()
	I18n.setup(lang)
	print("sheet_migrate_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- helpers

func _clean_rules() -> void:
	var d := RuleSets.dir()
	if DirAccess.dir_exists_absolute(d):
		for f: String in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))
	RuleSets.refresh()


static func read_json(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


## P2's mini 2014 fixture as the official 2014 rule set; with_gnome adds a gnome species with the Rock Gnome subrace.
func mini14(with_gnome: bool) -> Dictionary:
	var d := read_json(MINI14)
	d["id"] = "dnd5e-2014"
	d["system"] = "dnd5e-2014"
	if with_gnome:
		var g: Dictionary = (d["species"]["dwarf"] as Dictionary).duplicate(true)
		g["name"] = {"en": "Gnome", "de": "Gnom"}
		g["size"] = ["small"]
		g["lineages"] = {"rock-gnome": {"name": {"en": "Rock Gnome", "de": "Felsgnom"}, "asi": {"con": 1}}}
		d["species"]["gnome"] = g
	return d


## A legacy fixture as Campaigns.reload loads it (Model.fill).
func legacy(fx: String) -> Dictionary:
	var d := read_json(FIX % fx)
	check(not d.is_empty(), "fixture %s loads" % fx)
	return Model.fill(d, Model.character())


func ctx(sets: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var c := {"rule_sets": sets, "campaign_system": "", "default_rules": "dnd5e-2024", "helper_default": true, "now": NOW}
	c.merge(extra, true)
	return c


func ctx24(extra: Dictionary = {}) -> Dictionary:
	return ctx({"dnd5e-2024": rs24}, extra)


func ctx_both(extra: Dictionary = {}) -> Dictionary:
	return ctx({"dnd5e-2024": rs24, "dnd5e-2014": rs14}, extra)


## The context each fixture is migrated with in the value tests.
func ctx_for(fx: String) -> Dictionary:
	match fx:
		"hilldwarf", "halforc":
			return ctx_both()
		"rockgnome":
			return ctx({"dnd5e-2024": rs24, "dnd5e-2014": rs14g})
		"pf2e":
			return ctx24({"campaign_system": "pf2e"})
	return ctx24()


## The rule set a fixture was migrated with.
func _rs_for(d: Dictionary, fx: String) -> RuleSet:
	var id := str(sheet(d).get("rules", ""))
	return rs14g if id == "dnd5e-2014" and fx == "rockgnome" else rs_of(id)


func rs_of(id: String) -> RuleSet:
	match id:
		"dnd5e-2024":
			return rs24
		"dnd5e-2014":
			return rs14
	return null


func sheet(doc: Dictionary) -> Dictionary:
	return doc["sheet"] if doc.get("sheet") is Dictionary else {}


## Flat name key -> rules kind (the names that may change by language only, SheetMigrate.drop_exact_names).
const NAME_KINDS := {"species": "species", "class_name": "class", "subclass": "subclass", "background": "background"}


## True when `old` -> `now` of a flat name key is a language-only change: both texts name exactly the same rules keys
## (an old name that is the rule set's own name shows in the UI language).
func same_names(k: String, old: Variant, now: Variant, rs: RuleSet) -> bool:
	if not NAME_KINDS.has(k) or rs == null:
		return false
	var a := exact_refs(rs, str(NAME_KINDS[k]), str(old))
	return not a.is_empty() and a == exact_refs(rs, str(NAME_KINDS[k]), str(now))


func exact_refs(rs: RuleSet, kind: String, text: String) -> Array:
	var out: Array = []
	if kind == "class":
		for c: Dictionary in SheetMapper.parse_classes(text, 0):
			var h := SheetMapper.exact(rs, "class", str(c["name"]))
			if h.is_empty():
				return []
			out.append("%s:%d" % [h["ref"], int(c["level"]) if bool(c.get("numbered", false)) else 0])
		return out
	var h2 := SheetMapper.exact(rs, kind, text)
	return [str(h2["ref"]) + "/" + str(h2["lineage"])] if not h2.is_empty() else []


func saves_of(doc: Dictionary) -> Array:
	var out: Array = []
	for a: String in SheetDoc.ABILITIES:
		var d := SaveBonus.detail(doc, a)
		for k: String in ["sheet", "other", "situational"]:   # P16: extra keys of a sheet character's save (numbers compared above)
			d.erase(k)
		out.append(d)
	return out

# ---------------------------------------------------------------- SheetMapper

func test_mapper_match() -> void:
	var m := SheetMapper.match(rs24, "class", "Kämpfer")
	eq(m["ref"], "fighter", "Kämpfer -> fighter")
	eq(m["conf"], "exact", "Kämpfer is a data name (exact)")
	eq(SheetMapper.match(rs24, "class", "fighter")["conf"], "exact", "slug: exact")
	m = SheetMapper.match(rs24, "class", "Kriegerin")
	eq([m["ref"], m["conf"]], ["fighter", "alias"], "Kriegerin -> fighter (alias of the rules package)")
	m = SheetMapper.match(rs24, "class", "Kaempfer")
	eq([m["ref"], m["conf"]], ["fighter", "alias"], "Kaempfer -> fighter (alias of SaveBonus.CLASS_ALIASES)")
	m = SheetMapper.match(rs24, "class", "Kämpfr")
	eq([m["ref"], m["conf"]], ["fighter", "fuzzy"], "Kämpfr -> fighter (fuzzy)")
	check(not (m["candidates"] as Array).is_empty() and str(m["candidates"][0]["ref"]) == "fighter", "fuzzy candidates")
	m = SheetMapper.match(rs24, "class", "Hexenjäger")
	eq([m["ref"], m["conf"]], ["", "none"], "Hexenjäger: none")
	eq(SheetMapper.match(rs24, "class", "Magir")["conf"], "none", "short words are never fuzzy")
	m = SheetMapper.match(rs24, "species", "Hochelf")
	eq([m["ref"], m["lineage"], m["conf"]], ["elf", "high-elf", "exact"], "Hochelf -> elf / high-elf")
	m = SheetMapper.match(rs24, "species", "Felsgnom")
	eq([m["ref"], m["lineage"]], ["gnome", "rock-gnome"], "Felsgnom -> gnome / rock-gnome")
	m = SheetMapper.match(rs24, "species", "Elf (Waldelf)")
	eq([m["ref"], m["lineage"]], ["elf", "wood-elf"], "Elf (Waldelf): the most specific piece")
	m = SheetMapper.match(rs24, "species", "Hügelzwerg")
	eq([m["ref"], m["conf"]], ["dwarf", "alias"], "Hügelzwerg in 2024: dwarf (alias)")
	m = SheetMapper.match(rs14, "species", "Hügelzwerg")
	eq([m["ref"], m["lineage"]], ["dwarf", "hill-dwarf"], "Hügelzwerg in 2014: the hill dwarf subrace")
	m = SheetMapper.match(rs14, "species", "Waldelf")
	eq([m["ref"], m["lineage"]], ["elf", ""], "an alias lineage the rule set lacks is dropped")
	eq(SheetMapper.match(rs24, "background", "Soldatin")["ref"], "soldier", "Soldatin -> soldier")
	eq(SheetMapper.match(rs24, "subclass", "Champion")["ref"], "champion", "Champion -> champion")
	var lm := SheetMapper.map_languages(rs24, "Gemeinsprache, Zwergisch und Geheimsprache der Diebe")
	eq(lm["refs"], ["common", "dwarvish"], "languages: refs")
	eq(lm["rest"], ["Geheimsprache der Diebe"], "languages: unmatched words")
	var conf := {"class": {"kämpfr": "wizard"}}
	m = SheetMapper.match(rs24, "class", "Kämpfr", conf)
	eq([m["ref"], m["conf"]], ["wizard", "alias"], "a confirmed pick wins")
	eq(SheetMapper.match(rs24, "class", "Kämpfr", {"class": {"kämpfr": ""}})["conf"], "none", "'leave free' answer")
	eq(SheetMapper.levenshtein("kämpfr", "kämpfer"), 1, "levenshtein")
	eq(SheetMapper.levenshtein("abc", "xyz"), 3, "levenshtein 3")


func test_parse_classes() -> void:
	var p := SheetMapper.parse_classes("Kämpferin 3 / Magierin 2", 5)
	eq(p.map(func(c: Dictionary) -> Array: return [c["name"], c["level"]]), [["Kämpferin", 3], ["Magierin", 2]], "multiclass parse")
	p = SheetMapper.parse_classes("Fighter 3 Wizard 2", 5)
	eq(p.map(func(c: Dictionary) -> Array: return [c["name"], c["level"]]), [["Fighter", 3], ["Wizard", 2]], "parse without separator")
	p = SheetMapper.parse_classes("Kämpfer", 7)
	eq(p.map(func(c: Dictionary) -> Array: return [c["name"], c["level"]]), [["Kämpfer", 7]], "single class takes the flat level")
	p = SheetMapper.parse_classes("Kämpfer 3 (Champion)", 3)
	eq(p.map(func(c: Dictionary) -> Array: return [c["name"], c["level"]]), [["Kämpfer", 3]], "a bracketed remark is no class")
	p = SheetMapper.parse_classes("Paladin (Stufe 4)", 4)
	eq(p.map(func(c: Dictionary) -> Array: return [c["name"], c["level"]]), [["Paladin", 4]], "level word")
	eq(SheetMapper.parse_classes("", 3), [], "empty text")
	var a := SheetMapper.adjust_levels(SheetMapper.parse_classes("Kämpfer / Magier", 5), 5)
	eq(a.map(func(c: Dictionary) -> int: return c["level"]), [4, 1], "unnumbered classes: the rest goes to the first")
	a = SheetMapper.adjust_levels(SheetMapper.parse_classes("Kämpfer 3 / Magier 3", 5), 5)
	eq(a.map(func(c: Dictionary) -> int: return c["level"]), [3, 2], "surplus taken off the last class")
	a = SheetMapper.adjust_levels(SheetMapper.parse_classes("Kämpfer 1 / Magier 1 / Schurke 1", 2), 2)
	eq(a.map(func(c: Dictionary) -> int: return c["level"]), [1, 1], "a class without any level left is dropped")


func test_rule_choice() -> void:
	eq(SheetMigrate.pick_rules(legacy("hilldwarf"), ctx_both())["id"], "dnd5e-2014", "Hügelzwerg Kleriker -> 2014 (signal)")
	eq(SheetMigrate.pick_rules(legacy("halforc"), ctx_both())["id"], "dnd5e-2014", "Halbork Barbar -> 2014 (signal)")
	eq(SheetMigrate.pick_rules(legacy("goliath"), ctx_both())["id"], "dnd5e-2024", "Goliath Kämpfer -> 2024 (signal)")
	eq(SheetMigrate.pick_rules(legacy("woodelf"), ctx_both())["id"], "dnd5e-2024", "Waldelf Waldläufer -> 2024 (signal)")
	eq(SheetMigrate.pick_rules(legacy("goliath"), ctx_both())["why"], "score", "decided by the score")
	var both_g := ctx({"dnd5e-2024": rs24, "dnd5e-2014": rs14g})
	var rg := legacy("rockgnome")
	eq(SheetMapper.score(rg, rs24), SheetMapper.score(rg, rs14g), "Felsgnom Magier: equal scores (Rock Gnome exists in both)")
	eq(SheetMigrate.pick_rules(rg, both_g), {"id": "dnd5e-2024", "why": "setting"}, "tie -> setting (2024)")
	both_g["default_rules"] = "dnd5e-2014"
	eq(SheetMigrate.pick_rules(rg, both_g)["id"], "dnd5e-2014", "tie -> setting (2014)")
	eq(SheetMigrate.pick_rules(legacy("hilldwarf"), ctx_both({"campaign_system": "dnd5e-2024"})), {"id": "dnd5e-2024", "why": "campaign"},
		"the campaign system wins over the signals")
	eq(SheetMigrate.pick_rules(legacy("goliath"), ctx_both({"campaign_system": "dnd5e"}))["id"], "dnd5e-2024", "system dnd5e -> 2024")
	eq(SheetMigrate.pick_rules(legacy("goliath"), ctx_both({"campaign_system": "pf2e"}))["id"], "", "pf2e -> no rules")
	eq(SheetMigrate.pick_rules(legacy("hilldwarf"), ctx24())["why"], "setting", "only one rule set installed -> setting")
	var sig := SheetMapper.signals({"species": "Hochelf", "background": ""})
	eq(sig, {"2014": 0, "2024": 0}, "High Elf is no edition signal")
	eq(SheetMapper.signals({"species": "Felsgnom", "background": ""}), {"2014": 0, "2024": 0}, "Rock Gnome is no edition signal")
	eq(SheetMapper.signals({"species": "Mensch", "background": "Krimineller"}), {"2014": 0, "2024": 1}, "Criminal: 2024")
	eq(SheetMapper.signals({"species": "Half-Orc", "background": ""}), {"2014": 1, "2024": 0}, "Half-Orc: 2014, not Orc")


func test_blank() -> void:
	var b := Model.character("Quick")
	var res := SheetMigrate.migrate_v0(b, ctx24())
	var d: Dictionary = res["doc"]
	var s := sheet(d)
	check(bool(res["report"]["new"]), "blank: new character")
	eq(s.get("v"), SheetDoc.VERSION, "blank: sheet version")
	eq(s.get("rules"), "dnd5e-2024", "blank: default rules")
	eq(s.get("template"), "dnd5e-2024", "blank: template of the rules")
	eq(s.get("helper"), true, "blank: helper = sheet_helper_default (true)")
	eq(s.get("overrides"), {}, "blank: no overrides")
	eq(s.get("levels"), [], "blank: no levels")
	eq(s.get("legacy_until"), 0, "blank: legacy_until 0")
	eq(s.get("mapped"), {}, "blank: mapped {}")
	eq(res["report"]["backup"], "", "blank: no backup")
	check(not b.get("sheet") is Dictionary or (b["sheet"] as Dictionary).is_empty(), "migrate_v0 is pure (input unchanged)")
	res = SheetMigrate.migrate_v0(Model.character("Quick"), ctx24({"helper_default": false}))
	eq(sheet(res["doc"]).get("helper"), false, "blank: helper default off")
	check(SheetMigrate.is_blank(legacy("empty")), "the empty fixture is blank")
	check(not SheetMigrate.is_blank(legacy("defaults")), "names with factory numbers are not blank")
	res = SheetMigrate.migrate_v0(legacy("empty"), ctx24({"campaign_system": "dnd5e-2014"}))
	eq(sheet(res["doc"]).get("rules"), "dnd5e-2014", "blank: rules of the campaign system")

# ---------------------------------------------------------------- every fixture

func test_every_fixture(lang: String) -> void:
	for fx: String in FIXTURES:
		var before := legacy(fx)
		var snap: Dictionary = before.duplicate(true)
		var c := ctx_for(fx)
		var res := SheetMigrate.migrate_v0(before, c)
		var d: Dictionary = res["doc"]
		var rep: Dictionary = res["report"]
		var tag := "%s [%s]" % [fx, lang]
		check(SheetDoc.same(before, snap), tag + ": migrate_v0 leaves its input unchanged")
		check(SheetDoc.has_sheet(d), tag + ": has a sheet")
		# EVERY projection key keeps its value (save_proficiencies: an empty old list becomes the computed set)
		for k: String in SheetDoc.PROJECTION_KEYS:
			if k == "save_proficiencies" and (snap.get(k, []) as Array).is_empty():
				continue
			check(d.has(k) == snap.has(k), "%s: key %s present as before" % [tag, k])
			if snap.has(k) and d.has(k):
				check(SheetDoc.same(snap[k], d[k]) or same_names(k, snap[k], d[k], _rs_for(d, fx)),
					"%s: %s kept (%s -> %s)" % [tag, k, snap[k], d[k]])
		# SaveBonus gives the same numbers for all six abilities
		eq(saves_of(d), saves_of(snap), tag + ": SaveBonus.detail unchanged")
		# state and unknown keys untouched
		for k: Variant in snap:
			if str(k) in SheetDoc.PROJECTION_KEYS or str(k) == "sheet":
				continue
			check(d.has(k) and SheetDoc.same(snap[k], d[k]), "%s: key %s untouched" % [tag, k])
		check(d.has("death_saves") == snap.has("death_saves"), tag + ": death_saves presence unchanged")
		var s := sheet(d)
		if fx == "empty":
			check(bool(rep["new"]), tag + ": blank -> new")
			continue
		eq(s.get("abilities_final"), true, tag + ": abilities_final")
		eq(s.get("abilities_method"), "legacy", tag + ": abilities method legacy")
		eq(s.get("legacy_until"), Store.i(snap.get("level"), 1), tag + ": legacy_until = level")
		for a: String in SheetDoc.ABILITIES:
			eq(s["abilities_base"][a], Store.i(snap["abilities"][a]), "%s: abilities_base.%s" % [tag, a])
		for row: Variant in s.get("levels", []):
			eq((row as Dictionary).get("hp_how"), "legacy", tag + ": levels hp_how legacy")
		eq(s.get("feats"), [], tag + ": no feats mapped")
		var mp: Dictionary = s.get("mapped", {})
		check(bool(mp.get("pending", false)), tag + ": mapped.pending")
		eq(mp.get("from", {}).get("class_name"), str(snap.get("class_name", "")), tag + ": mapped.from keeps the old class text")
		# a following open (derive + project, as SheetSession does) changes nothing
		var rs := rs_of(str(s.get("rules", "")))
		if str(s.get("rules", "")) == "dnd5e-2014" and fx == "rockgnome":
			rs = rs14g
		var reopen: Dictionary = d.duplicate(true)
		var dv := CharCalc.derive(reopen, rs)
		var released := SheetDoc.release_pins(reopen, dv)
		eq(released, [], tag + ": no pin released on open")
		eq(SheetProject.foreign_edits(reopen), {}, tag + ": no foreign edits right after the migration")
		var hp: Variant = reopen.get("hp")
		var changed := SheetProject.write(reopen, dv)
		changed.erase("hp")
		changed.erase("save_proficiencies")
		eq(changed, [], tag + ": re-projection on open changes nothing")
		eq(reopen.get("hp"), hp, tag + ": hp unchanged by a re-projection")
		# migrated characters: open choices are legacy infos, never choice_missing
		if rs != null:
			for i: Dictionary in dv.get("issues", []):
				check(str(i.get("code", "")) != "choice_missing", "%s: no choice_missing (%s)" % [tag, i.get("key", "")])
	# fixture-specific results
	var brom := SheetMigrate.migrate_v0(legacy("brom"), ctx24())
	var bs := sheet(brom["doc"])
	eq(bs["rules"], "dnd5e-2024", "Brom: 2024")
	eq(bs["species"]["ref"], "dwarf", "Brom: dwarf")
	eq(bs["background"]["ref"], "soldier", "Brom: soldier")
	eq(bs["levels"].size(), 5, "Brom: five levels")
	eq(bs["levels"][0]["class"], "fighter", "Brom: fighter levels")
	eq(bs["helper"], true, "Brom: helper on")
	eq(bs["overrides"]["ac"]["mode"], "offset", "Brom: hand-typed AC 18 is an offset override")
	eq(bs["overrides"]["ac"]["value"], 18, "Brom: AC own value")
	eq(bs["overrides"]["ac"]["origin"], "import", "Brom: AC origin import")
	check(not bool(bs["overrides"]["ac"].get("default", false)), "Brom: AC is not a factory default")
	var has_legacy := false
	var der := CharCalc.derive(brom["doc"], rs24)
	for i: Dictionary in der["issues"]:
		has_legacy = has_legacy or str(i["code"]) == "choice_legacy"
	check(has_legacy, "Brom: open choices are listed as choice_legacy")
	eq(brom["doc"]["homebrew_flag"], {"keep": true, "n": 3}, "Brom: unknown key kept")
	var dy := SheetMigrate.migrate_v0(legacy("dying"), ctx24())
	eq(dy["doc"].get("death_saves"), {"success": 1, "fail": 2}, "dying: death_saves untouched")
	eq(dy["doc"].get("hp"), 0, "dying: hp stays 0")
	var df := SheetMigrate.migrate_v0(legacy("defaults"), ctx24())
	var ov: Dictionary = sheet(df["doc"])["overrides"]
	for k: String in ov:
		if str(ov[k].get("mode")) == "pin" and k in SheetDoc.FACTORY_DEFAULTS:
			check(bool(ov[k].get("default", false)), "defaults: factory value %s flagged default" % k)
	check(ov.has("darkvision_ft") and bool(ov["darkvision_ft"].get("default", false)), "defaults: dwarf darkvision 0 kept as a default pin")
	check(ov.has("languages_text") and bool(ov["languages_text"].get("default", false)), "defaults: the empty languages text is a default pin")
	var sf := SheetMigrate.migrate_v0(legacy("saves_fighter"), ctx24())
	var pe: Array = sheet(sf["doc"])["profs_extra"]["saves"]
	eq(pe, [{"key": "wis", "origin": "import"}], "fighter [str,con,wis]: wis as an imported extra save")
	eq(sf["doc"]["save_proficiencies"], ["str", "con", "wis"], "fighter: save list kept")
	var sw := SheetMigrate.migrate_v0(legacy("saves_wizard"), ctx24())
	eq(sheet(sw["doc"])["profs_removed"]["saves"], [{"key": "int", "origin": "import"}], "wizard [wis]: int removed")
	eq(sw["doc"]["save_proficiencies"], ["wis"], "wizard: save list kept")
	var pf := SheetMigrate.migrate_v0(legacy("pf2e"), ctx24({"campaign_system": "pf2e"}))
	eq(sheet(pf["doc"])["rules"], "", "pf2e: rules ''")
	eq(sheet(pf["doc"])["template"], "free", "pf2e: template free")
	eq(sheet(pf["doc"])["helper"], false, "pf2e: helper off")
	eq(pf["report"]["pending_rules"], false, "pf2e: nothing to install")
	var hj := SheetMigrate.migrate_v0(legacy("hexenjaeger"), ctx24())
	eq(sheet(hj["doc"])["classes_free"], [{"name": "Hexenjäger", "level": 3}], "Hexenjäger: free class")
	eq(sheet(hj["doc"])["helper"], false, "Hexenjäger: helper off (no class maps)")
	eq(hj["report"]["helper_off"]["why"], "no_class", "Hexenjäger: why")
	var hd := SheetMigrate.migrate_v0(legacy("hilldwarf"), ctx_both())
	eq(sheet(hd["doc"])["rules"], "dnd5e-2014", "Hügelzwerg: 2014")
	eq([sheet(hd["doc"])["species"]["ref"], sheet(hd["doc"])["species"]["lineage"]], ["dwarf", "hill-dwarf"], "Hügelzwerg: subrace")
	var ml := SheetMigrate.migrate_v0(legacy("multi"), ctx24())
	var cl := SheetDoc.class_levels(ml["doc"])
	eq(cl, {"fighter": 3, "wizard": 2}, "Kämpferin 3 / Magierin 2: class levels")
	eq([sheet(ml["doc"])["species"]["ref"], sheet(ml["doc"])["species"]["lineage"]], ["elf", "high-elf"], "Hochelf")
	check((sheet(ml["doc"])["choices"].get("languages:legacy", []) as Array).has("draconic"), "multi: languages recorded")

# ---------------------------------------------------------------- helper, mismatch, missing package

func test_helper_decisions() -> void:
	var r := SheetMigrate.migrate_v0(legacy("str22"), ctx24())
	eq(sheet(r["doc"])["helper"], false, "STR 22: helper off")
	eq(r["report"]["helper_off"]["why"], "errors", "STR 22: because of errors")
	var codes: Array = (r["report"]["helper_off"]["issues"] as Array).map(func(i: Dictionary) -> String: return str(i["code"]))
	check("ability_over_max" in codes, "STR 22: ability_over_max (%s)" % str(codes))
	eq(r["doc"]["abilities"]["str"], 22, "STR 22 kept")
	r = SheetMigrate.migrate_v0(legacy("brom"), ctx({}, {"campaign_system": "dnd5e-2024"}))
	eq(sheet(r["doc"])["helper"], false, "package missing: helper off")
	r = SheetMigrate.migrate_v0(legacy("goliath"), ctx24())
	eq(sheet(r["doc"])["helper"], true, "Goliath Kämpfer: helper on")


func test_mismatch() -> void:
	var r := SheetMigrate.migrate_v0(legacy("mismatch"), ctx24())
	var d: Dictionary = r["doc"]
	eq(d["level"], 5, "mismatch: the flat level wins")
	eq(SheetDoc.class_levels(d), {"fighter": 3, "wizard": 2}, "mismatch: levels taken off the last class")
	eq(d["class_name"], "Kämpfer 3 / Magier 3", "mismatch: the old class text stays (pin)")
	var codes: Array = (r["report"]["issues"] as Array).map(func(i: Dictionary) -> String: return str(i["code"]))
	check("level_mismatch" in codes, "mismatch: level_mismatch info")
	for i: Dictionary in r["report"]["issues"]:
		if str(i["code"]) == "level_mismatch":
			eq(i["sev"], "info", "level_mismatch is an info")
			eq(i["args"], [5, 6], "level_mismatch args: flat level, parsed sum")


func test_missing_package_and_remap() -> void:
	var before := legacy("brom")
	var r := SheetMigrate.migrate_v0(before, ctx({}, {"campaign_system": "dnd5e-2024"}))
	var d: Dictionary = r["doc"]
	var s := sheet(d)
	eq(s["rules"], "dnd5e-2024", "missing: the rules id is kept")
	eq(s["helper"], false, "missing: helper false")
	check(bool(s["mapped"]["pending_rules"]), "missing: pending_rules")
	eq(r["report"]["helper_off"]["why"], "rules_missing", "missing: why")
	var keys: Array = (s["overrides"] as Dictionary).keys()
	# the free sheet holds species, background and class itself (no pin: a pin would hide a name picked later); the empty
	# subclass is no own value
	for k: String in ["class_text", "subclass_text", "species_text", "background_text"]:
		check(not (k in keys), "missing: no %s pin" % k)
	for k: String in ["ac", "hp_max", "init", "speed", "passive_perception", "spell_dc", "darkvision_ft", "languages_text"]:
		check(k in keys, "missing: %s pinned" % k)
		if k in keys:
			eq(s["overrides"][k]["mode"], "pin", "missing: %s is a pin" % k)
			eq(s["overrides"][k]["origin"], "manual", "missing: %s is a manual pin" % k)
	eq(s["species"]["name"], "Zwerg", "missing: species as free text")
	eq(s["classes_free"], [{"name": "Kämpfer", "level": 5}], "missing: class as free class")
	for k: String in SheetDoc.PROJECTION_KEYS:
		check(SheetDoc.same(before.get(k), d.get(k)), "missing: %s kept" % k)
	# a free derive (session open while the package is missing) keeps every value
	var der := CharCalc.derive(d, null)
	var reopen: Dictionary = d.duplicate(true)
	SheetProject.write(reopen, der)
	for k: String in SheetDoc.PROJECTION_KEYS:
		check(SheetDoc.same(before.get(k), reopen.get(k)), "missing, reopened: %s kept" % k)
	# some sheet work done meanwhile survives the remap
	s["items"].append({"uid": "i1", "ref": "", "name": "Seil", "qty": 1, "equipped": false})
	s["text"]["backstory"] = "Aus den Bergen."
	var rep := SheetMigrate.remap(d, rs24)
	check(bool(rep.get("ok", false)), "remap ok")
	s = sheet(d)
	eq(s["helper"], true, "remap: helper on")
	eq(s["mapped"]["pending_rules"], false, "remap: no longer pending")
	eq(s["species"]["ref"], "dwarf", "remap: species mapped")
	eq(SheetDoc.class_levels(d), {"fighter": 5}, "remap: class levels")
	eq(s["classes_free"], [], "remap: no free class left")
	eq(s["items"].size(), 1, "remap: items kept")
	eq(s["text"]["backstory"], "Aus den Bergen.", "remap: texts kept")
	for k: String in SheetDoc.PROJECTION_KEYS:
		if k == "save_proficiencies":
			continue
		check(SheetDoc.same(before.get(k), d.get(k)) or same_names(k, before.get(k), d.get(k), rs24),
			"remap: %s kept (%s -> %s)" % [k, before.get(k), d.get(k)])
	eq(saves_of(d), saves_of(before), "remap: SaveBonus unchanged")
	for k: Variant in s["overrides"]:
		check(str(s["overrides"][k]["origin"]) != "manual", "remap with the helper on: no manual override left (%s)" % k)
	eq(remap_missing(), false, "remap without rules is refused")


func remap_missing() -> bool:
	return bool(SheetMigrate.remap(legacy("brom"), rs24).get("ok", false))


func test_fuzzy_confirm() -> void:
	var r := SheetMigrate.migrate_v0(legacy("fuzzy"), ctx24())
	var d: Dictionary = r["doc"]
	eq(sheet(d)["classes_free"], [{"name": "Kämpfr", "level": 2}], "fuzzy: stays a free class until confirmed")
	eq(sheet(d)["helper"], false, "fuzzy: helper off")
	eq(r["report"]["result"]["classes"][0]["conf"], "fuzzy", "fuzzy: reported as fuzzy")
	eq(r["report"]["result"]["classes"][0]["ref"], "fighter", "fuzzy: suggestion fighter")
	var rep := SheetMigrate.remap(d, rs24, {"class": {"kämpfr": "fighter"}})
	check(bool(rep.get("ok", false)), "fuzzy: confirm via remap")
	eq(SheetDoc.class_levels(d), {"fighter": 2}, "fuzzy: confirmed -> fighter levels")
	eq(sheet(d)["helper"], true, "fuzzy: helper on after the confirmation")
	eq(d["class_name"], "Kämpfr", "fuzzy: the old text stays pinned")
	eq(d["hp_max"], 19, "fuzzy: hp_max kept")

# ---------------------------------------------------------------- add_level after migration

func test_add_level_after_migration() -> void:
	var lb := legacy("brom")
	lb["class_name"] = "Kämpferin"
	var r := SheetMigrate.migrate_v0(lb, ctx24())
	var d: Dictionary = r["doc"]
	eq(sheet(d)["helper"], true, "Brom: helper on before the level-up")
	check((sheet(d)["overrides"] as Dictionary).has("class_text"), "Brom (en): own wording 'Kämpferin' pinned against 'Fighter'")
	eq(d["class_name"], "Kämpferin", "Brom: own class wording kept")
	var plain := SheetMigrate.migrate_v0(legacy("brom"), ctx24())
	check(not (sheet(plain["doc"])["overrides"] as Dictionary).has("class_text"), "Brom (en): the data name 'Kämpfer' needs no pin")
	eq(plain["doc"]["class_name"], "Fighter", "Brom (en): 'Kämpfer' shows as the rules name in the UI language")
	var r_before: Variant = SheetDoc.computed(CharCalc.derive(d, rs24), "hp_max")
	var b := CharBuild.add_level(d, rs24, {"class": "wizard", "hp_how": "avg"})
	check(bool(b["ok"]), "add_level wizard on migrated Brom (%s)" % str(b.get("error", "")))
	if not bool(b["ok"]):
		return
	var d2: Dictionary = b["doc"]
	var der := CharCalc.derive(d2, rs24)
	var released := SheetDoc.release_pins(d2, der)
	check("class_text" in released, "the class_text pin is released (%s)" % str(released))
	var eff := SheetDoc.effective(der, d2)
	var grow := int(SheetDoc.computed(der, "hp_max")) - int(r_before)
	eq(grow, 4 + 2 + 1, "the rules value grows by the average (d6: 4) + CON (+2) + Dwarven Toughness (+1)")
	eq(eff["hp_max"], 44 + grow, "hp_max 44 grows by the same amount: the import offset is kept")
	eq(eff["ac"], 18, "AC offset still 18")
	SheetProject.write(d2, der, {"level_up": true})
	eq(d2["class_name"], "Fighter 5 / Wizard 1", "class_name follows the rules now")
	eq(d2["level"], 6, "level 6")
	eq(d2["hp_max"], 51, "flat hp_max 51")

# ---------------------------------------------------------------- ensure, backup, restore (workspace)

func test_ensure_backup_restore() -> void:
	var doc := legacy("brom")
	Campaigns.save_character(doc)
	var path := App.ws("people", "characters", doc["id"] + ".json")
	var file_before := read_json(path)
	check(not file_before.is_empty(), "ensure: the character file exists")
	check(not SheetMigrate.has_backup(doc["id"]), "no backup yet")
	var live := Campaigns.get_character(doc["id"])
	var res := SheetMigrate.ensure(live)
	check(bool(res["migrated"]), "ensure migrates")
	check(bool(res["report"]["saved"]), "ensure saves")
	check(SheetDoc.has_sheet(Campaigns.get_character(doc["id"])), "the live character has its sheet (in place)")
	check(SheetDoc.has_sheet(read_json(path)), "the file has its sheet")
	var bpath := SheetMigrate.backup_path(doc["id"])
	eq(res["report"]["backup"], bpath, "report: backup path")
	eq(sheet(live)["mapped"]["backup"], bpath, "mapped.backup")
	check(SheetDoc.same(read_json(bpath), file_before), "the backup equals the pre-migration JSON")
	var again := SheetMigrate.ensure(live)
	check(not bool(again["migrated"]), "a second ensure does nothing (idempotent)")
	var rev := SheetDoc.same(read_json(path), live)
	check(rev, "nothing written by the second ensure")
	# restore
	check(SheetMigrate.restore(doc["id"]), "restore")
	check(SheetDoc.same(read_json(path), file_before), "restore puts the file back")
	check(not SheetDoc.has_sheet(Campaigns.get_character(doc["id"])), "restore: the loaded character has no sheet again")
	eq(Campaigns.get_character(doc["id"])["ac"], 18, "restore: values back")
	# edited after the restore, migrated again: the first backup is not overwritten
	var live2 := Campaigns.get_character(doc["id"])
	live2["notes"] = "changed after the restore"
	Campaigns.save_character(live2)
	check(bool(SheetMigrate.ensure(live2)["migrated"]), "migrated again after the restore")
	check(SheetDoc.same(read_json(bpath), file_before), "the backup is not overwritten by a second migration")
	check(not SheetMigrate.restore("no-such-character"), "restore without a backup: false")
	await get_tree().process_frame


func test_ensure_campaign_and_blank() -> void:
	# a blank character: new, no backup
	var blank := Model.character("Blank")
	Campaigns.save_character(blank)
	var res := SheetMigrate.ensure(Campaigns.get_character(blank["id"]))
	check(bool(res["migrated"]) and bool(res["report"]["new"]), "ensure: blank -> new character")
	check(not SheetMigrate.has_backup(blank["id"]), "ensure: blank -> no backup")
	eq(sheet(Campaigns.get_character(blank["id"]))["helper"], bool(App.get_setting("sheet_helper_default", true)),
		"ensure: blank helper = setting")
	# the campaign system wins
	var gol := legacy("goliath")
	gol["id"] = "legacy-goliath-camp"
	Campaigns.save_character(gol)
	var camp := Campaigns.create_campaign("Old campaign")
	camp["system"] = "dnd5e-2014"
	camp["character_ids"] = [gol["id"]]
	Campaigns.save_campaign(camp)
	res = SheetMigrate.ensure(Campaigns.get_character(gol["id"]))
	eq(res["report"]["rules"], "dnd5e-2014", "ensure: rules from the campaign system")
	eq(res["report"]["rules_why"], "campaign", "ensure: why campaign")
	check(bool(res["report"]["pending_rules"]), "ensure: 2014 not installed -> pending_rules")
	# pf2e campaign
	var pf := legacy("pf2e")
	Campaigns.save_character(pf)
	var camp2 := Campaigns.create_campaign("Pathfinder")
	camp2["system"] = "pf2e"
	camp2["character_ids"] = [pf["id"]]
	Campaigns.save_campaign(camp2)
	res = SheetMigrate.ensure(Campaigns.get_character(pf["id"]))
	eq([res["report"]["rules"], res["report"]["template"]], ["", "free"], "ensure: pf2e -> rules '' + template free")
	# install the 2014 rule set later and remap the pending character
	var inst := RuleSets.install_data(mini14(false), "official")
	check(bool(inst.get("ok", false)), "install the 2014 rule set (%s)" % str(inst.get("error", "")))
	var g := Campaigns.get_character(gol["id"])
	var before_ac: Variant = g["ac"]
	var rep := SheetMigrate.remap(g, RuleSets.get_set("dnd5e-2014"))
	check(bool(rep.get("ok", false)), "remap after installing 2014")
	eq(g["ac"], before_ac, "remap: ac kept")
	eq(g["class_name"], "Fighter", "remap: the class text (a data name) in the UI language")
