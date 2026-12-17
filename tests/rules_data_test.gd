extends Node
## Data tests for the official rules package 5E 2024 (SRD 5.2.1), official-packages/rules-dnd5e-2024.json, made by
## tools/rules/build_rules.py --edition 2024. Reads the JSON with FileAccess/JSON only (no engine classes of the rules
## helper): format header, class tables, core tables, feature coverage, German names and headings, equipment options,
## species lineages, swap modes, magic item effects, the spell index, value specs and the attribution.
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_data_test.gd

const RULES_FILE := "res://official-packages/rules-dnd5e-2024.json"
const GERMAN_FILE := "res://official-packages/compendium-de-srd521-source.json"
const CLASSES := ["barbarian", "bard", "cleric", "druid", "fighter", "monk", "paladin", "ranger", "rogue", "sorcerer", "warlock", "wizard"]
const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]
## Fields of an effect that hold a value spec (design 2.5).
const SPEC_FIELDS := ["value", "max", "min", "n"]
const SPEC_OPS := ["bonus", "set_min", "set_score", "resource", "mastery", "speed"]

var failures := 0
var data: Dictionary = {}
var german: Dictionary = {}  # "<type>:<slug>" -> German compendium entry
var spec_re := RegEx.new()


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	spec_re.compile("^@(pb|level|caster_level|plus|(mod|score)\\.(str|dex|con|int|wis|cha)|class\\.[a-z0-9-]+|class_col\\.[a-z0-9-]+\\.[a-z0-9_]+)$")
	data = _load(RULES_FILE)
	check(not data.is_empty(), "rules package parses")
	if data.is_empty():
		return
	_index_german()
	test_header()
	test_core()
	test_classes()
	test_features()
	test_german_headings()
	test_subclasses()
	test_names()
	test_equipment()
	test_species()
	test_backgrounds_feats()
	test_items()
	test_magic_items()
	test_spells()
	test_value_specs()
	test_attribution()
	print("rules_data_test: %d failure(s)" % failures)


func _load(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _index_german() -> void:
	var pkg := _load(GERMAN_FILE)
	check(not pkg.is_empty(), "German SRD package parses")
	for e: Variant in pkg.get("entries", []):
		if e is Dictionary:
			var id := str((e as Dictionary).get("id", ""))
			german["%s:%s" % [(e as Dictionary).get("type", ""), id.get_slice(":", id.get_slice_count(":") - 1)]] = e


func _table(key: String) -> Dictionary:
	var t: Variant = data.get(key, {})
	return t if t is Dictionary else {}


func _de(entry: Variant) -> String:
	if not (entry is Dictionary):
		return ""
	var n: Variant = (entry as Dictionary).get("name", {})
	return str((n as Dictionary).get("de", "")) if n is Dictionary else ""


func test_header() -> void:
	eq(data.get("format"), "table-imp-rules", "format")
	eq(int(data.get("format_version", 0)), 1, "format_version")
	eq(data.get("id"), "dnd5e-2024", "id")
	eq(data.get("system"), "dnd5e-2024", "system")
	eq(data.get("edition"), "2024", "edition")
	check(str(data.get("version", "")).split(".").size() == 3, "version is x.y.z")
	eq(data.get("license"), "CC-BY-4.0", "license")
	var title := JSON.stringify(data.get("title", {})).to_lower()
	check(title.contains("srd 5.2.1"), "title names the SRD")
	check(not title.contains("d&d") and not title.contains("dungeons"), "no product identity in the title")


func test_core() -> void:
	var core: Dictionary = data.get("core", {})
	var pb: Array = core.get("pb", [])
	eq(pb.size(), 20, "pb rows")
	var want_pb := [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6]
	for i in mini(pb.size(), 20):
		eq(int(pb[i]), want_pb[i], "pb level %d" % (i + 1))
	var xp: Array = core.get("xp", [])
	eq(xp.size(), 20, "xp rows")
	if xp.size() == 20:
		eq(int(xp[1]), 300, "xp level 2")
		eq(int(xp[19]), 355000, "xp level 20")
	var mc: Array = core.get("mc_slots", [])
	eq(mc.size(), 20, "mc_slots rows")
	if mc.size() == 20:
		eq((mc[4] as Array).map(func(v: Variant) -> int: return int(v)), [4, 3, 2], "mc_slots[4]")
		eq((mc[19] as Array).map(func(v: Variant) -> int: return int(v)), [4, 3, 3, 3, 3, 2, 2, 1, 1], "mc_slots[19]")
	eq((core.get("skills", {}) as Dictionary).size(), 18, "18 skills")
	eq(int(core.get("ability_max", 0)), 20, "ability_max")
	eq(int(core.get("attunement_max", 0)), 3, "attunement_max")
	eq(int((core.get("point_buy", {}) as Dictionary).get("budget", 0)), 27, "point buy budget")
	eq((core.get("standard_array", []) as Array).map(func(v: Variant) -> int: return int(v)), [15, 14, 13, 12, 10, 8], "standard array")
	var sab: Dictionary = core.get("standard_array_by_class", {})
	for c: String in CLASSES:
		check(sab.has(c), "standard array for " + c)
	var langs: Dictionary = core.get("languages", {})
	check((langs.get("standard", []) as Array).has("common"), "Common is a standard language")
	check((langs.get("rare", []) as Array).has("thieves-cant"), "Thieves' Cant is a rare language")


func test_classes() -> void:
	var classes := _table("classes")
	eq(classes.size(), 12, "12 classes")
	for c: String in CLASSES:
		var cls: Dictionary = classes.get(c, {})
		check(not cls.is_empty(), "class %s exists" % c)
		if cls.is_empty():
			continue
		eq((cls.get("levels", []) as Array).size(), 20, "%s has 20 level rows" % c)
		eq(int(cls.get("subclass_level", 0)), 3, "%s subclass level" % c)
		eq(int(cls.get("boon", 0)), 19, "%s epic boon level" % c)
		check((cls.get("asi", []) as Array).has(4.0) or (cls.get("asi", []) as Array).has(4), "%s ASI at 4" % c)
		eq((cls.get("saves", []) as Array).size(), 2, "%s has two saves" % c)
		check(not (cls.get("mc", {}) as Dictionary).get("req", {}).is_empty(), "%s has a multiclass prerequisite" % c)
		var opts: Array = (cls.get("equip", {}) as Dictionary).get("options", [])
		check(opts.size() >= 2, "%s has starting equipment options" % c)
		for col: String in (cls.get("columns", {}) as Dictionary):
			eq(((cls["columns"] as Dictionary)[col] as Array).size(), 20, "%s column %s has 20 values" % [c, col])
	var fighter: Dictionary = classes.get("fighter", {})
	eq((fighter.get("asi", []) as Array).map(func(v: Variant) -> int: return int(v)), [4, 6, 8, 12, 14, 16], "fighter ASI levels")
	eq((classes.get("rogue", {}).get("asi", []) as Array).map(func(v: Variant) -> int: return int(v)), [4, 8, 10, 12, 16], "rogue ASI levels")
	# spell swap modes (design 2.3 / 2.8 (6))
	var swaps := {
		"bard": ["level_up_one", "level_up_one"], "sorcerer": ["level_up_one", "level_up_one"], "warlock": ["level_up_one", "level_up_one"],
		"paladin": ["long_rest_one", "level_up_one"], "ranger": ["long_rest_one", "level_up_one"],
		"cleric": ["long_rest_any", "level_up_one"], "druid": ["long_rest_any", "level_up_one"], "wizard": ["long_rest_any", "long_rest_one"],
	}
	for c: String in swaps:
		var sw: Dictionary = (classes.get(c, {}).get("cast", {}) as Dictionary).get("swap", {})
		eq(sw.get("spells"), swaps[c][0], "%s spell swap mode" % c)
		eq(sw.get("cantrips"), swaps[c][1], "%s cantrip swap mode" % c)
	for c: String in ["barbarian", "fighter", "monk", "rogue"]:
		check(not (classes.get(c, {}) as Dictionary).has("cast"), "%s does not cast" % c)
	# a few table values
	var wiz: Array = classes.get("wizard", {}).get("levels", [])
	if wiz.size() == 20:
		eq((wiz[0].get("s", []) as Array).map(func(v: Variant) -> int: return int(v)), [2], "wizard level 1 slots")
		eq(int(wiz[0].get("c", 0)), 3, "wizard level 1 cantrips")
		eq(int(wiz[0].get("p", 0)), 4, "wizard level 1 prepared")
	var fcols: Dictionary = fighter.get("columns", {})
	check(fcols.has("second_wind"), "fighter column second_wind")
	# multiclass gains with choices (Bard, Ranger, Rogue)
	for c: String in ["bard", "ranger", "rogue"]:
		var gain: Dictionary = (classes.get(c, {}).get("mc", {}) as Dictionary).get("gain", {})
		var ch: Array = gain.get("choose", [])
		check(ch.any(func(x: Variant) -> bool: return (x as Dictionary).get("kind") == "skill" and int((x as Dictionary).get("n", 0)) == 1), "%s multiclass gain has 1 skill choice" % c)
	check((classes.get("rogue", {}).get("mc", {}).get("gain", {}).get("tools", []) as Array).has("thieves-tools"), "rogue multiclass gains Thieves' Tools")


func _row_features() -> Array:
	var ids: Array = []
	for c: Dictionary in _table("classes").values():
		for row: Dictionary in c.get("levels", []):
			for fid: Variant in row.get("f", []):
				if not ids.has(fid):
					ids.append(fid)
	for s: Dictionary in _table("subclasses").values():
		for lv: String in (s.get("features", {}) as Dictionary):
			for fid: Variant in s["features"][lv]:
				if not ids.has(fid):
					ids.append(fid)
	return ids


func test_features() -> void:
	var features := _table("features")
	check(features.size() > 200, "more than 200 features")
	for fid: Variant in _row_features():
		var f: Variant = features.get(fid)
		check(f is Dictionary, "level row feature %s exists" % fid)
		if f is Dictionary:
			check(not ((f as Dictionary).get("effects", []) as Array).is_empty(), "feature %s has effects or a note" % fid)
	eq(_de(features.get("second-wind")), "Durchschnaufen", "Second Wind German name")
	var sw: Array = features.get("second-wind", {}).get("effects", [])
	check(sw.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "resource" and (e as Dictionary).get("max") == "@class_col.fighter.second_wind"), "Second Wind uses the class column")
	var ud: Array = features.get("unarmored-defense-barbarian", {}).get("effects", [])
	check(ud.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "ac_formula" and (e as Dictionary).get("add") == ["dex", "con"]), "barbarian Unarmored Defense formula")
	var jat: Array = features.get("jack-of-all-trades", {}).get("effects", [])
	check(jat.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "half_prof"), "Jack of All Trades is half proficiency")
	var loh: Array = features.get("lay-on-hands", {}).get("effects", [])
	check(loh.any(func(e: Variant) -> bool: return (e as Dictionary).get("max") is Dictionary and (e as Dictionary)["max"].get("ref") == "@class.paladin" and int((e as Dictionary)["max"].get("mul", 0)) == 5), "Lay on Hands pool is 5 x paladin level")
	# every option feature names its parent
	for fid: String in features:
		var f: Dictionary = features[fid]
		if f.get("kind") == "option":
			check(features.has(str(f.get("option_of", ""))), "option feature %s has a parent" % fid)


func _heading_body(f: Dictionary) -> String:
	var ref: Dictionary = f.get("text_ref", {})
	var e: Variant = german.get("%s:%s" % [ref.get("kind", ""), ref.get("slug", "")])
	return str((e as Dictionary).get("body_md", "")) if e is Dictionary else ""


func _section(body: String, level: int, title: String) -> String:
	var head := "### Stufe %d: %s" % [level, title]
	var at := -1
	for line_start in _line_starts(body, head):
		at = line_start
		break
	if at < 0:
		return ""
	var rest := body.substr(at + head.length())
	var nxt := rest.find("\n#")
	return rest if nxt < 0 else rest.substr(0, nxt)


func _line_starts(body: String, head: String) -> Array:
	var res: Array = []
	var from := 0
	while true:
		var i := body.find(head, from)
		if i < 0:
			break
		var line_end := body.find("\n", i)
		var line := body.substr(i, (line_end if line_end >= 0 else body.length()) - i).strip_edges()
		if (i == 0 or body[i - 1] == "\n") and line == head:
			res.append(i)
		from = i + 1
	return res


func test_german_headings() -> void:
	var features := _table("features")
	var resolved := 0
	for fid: String in features:
		var f: Dictionary = features[fid]
		if not f.has("text_ref"):
			continue
		var body := _heading_body(f)
		check(not body.is_empty(), "feature %s: German text entry exists" % fid)
		var de := _de(f)
		var kind := str((f["text_ref"] as Dictionary).get("kind", ""))
		var ok := false
		if f.get("kind") == "option":
			var p: Dictionary = features.get(str(f.get("option_of", "")), {})
			ok = not p.is_empty() and _section(body, int(p.get("level", 0)), _de(p)).contains(de)
		elif kind == "class" or kind == "subclass":
			ok = not _line_starts(body, "### Stufe %d: %s" % [int(f.get("level", 0)), de]).is_empty()
		else:
			ok = not _line_starts(body, "## " + de).is_empty() or not _line_starts(body, "### " + de).is_empty()
		check(ok, "feature %s resolves to a German heading (%s)" % [fid, de])
		if ok:
			resolved += 1
	check(resolved > 250, "most features resolve to German headings (%d)" % resolved)


func test_subclasses() -> void:
	var subs := _table("subclasses")
	var spells := _table("spells")
	eq(subs.size(), 12, "12 SRD subclasses")
	for ss: String in subs:
		var s: Dictionary = subs[ss]
		check(_table("classes").has(str(s.get("class", ""))), "subclass %s has a known class" % ss)
		check(((_table("classes").get(str(s.get("class", "")), {}) as Dictionary).get("subclasses", []) as Array).has(ss), "class lists subclass %s" % ss)
		for lv: String in (s.get("spells", {}) as Dictionary):
			for r: Variant in s["spells"][lv]:
				check(spells.has(r), "subclass %s spell %s is in the spell index" % [ss, r])
		for land: String in (s.get("spells_by_land", {}) as Dictionary):
			for lv: String in (s["spells_by_land"][land] as Dictionary):
				for r: Variant in s["spells_by_land"][land][lv]:
					check(spells.has(r), "subclass %s (%s) spell %s is in the spell index" % [ss, land, r])
	check(((subs.get("life-domain", {}) as Dictionary).get("spells", {}).get("3", []) as Array).has("bless"), "Life Domain spells include Bless")


func test_names() -> void:
	for table: String in ["classes", "subclasses", "species", "backgrounds", "feats", "features", "spells", "magic_items", "armor", "weapons", "gear"]:
		var t := _table(table)
		for slug: String in t:
			check(not _de(t[slug]).is_empty(), "%s.%s has name.de" % [table, slug])
	for sp: String in _table("species"):
		var lin: Dictionary = (_table("species")[sp] as Dictionary).get("lineages", {})
		for ln: String in lin:
			check(not _de(lin[ln]).is_empty(), "species %s lineage %s has name.de" % [sp, ln])
	var names: Dictionary = (data.get("core", {}) as Dictionary).get("names", {})
	for kind: String in ["skill", "language", "tool", "damage", "mastery"]:
		var t: Dictionary = names.get(kind, {})
		check(not t.is_empty(), "core.names.%s exists" % kind)
		for k: String in t:
			check(not str((t[k] as Dictionary).get("de", "")).is_empty(), "core.names.%s.%s has de" % [kind, k])
	for s: String in (data.get("core", {}).get("skills", {}) as Dictionary):
		check(names.get("skill", {}).has(s), "skill %s has a name" % s)
	var al: Dictionary = data.get("aliases", {})
	var sp_al: Dictionary = al.get("species", {})
	eq(sp_al.get("hochelf"), "elf/high-elf", "alias Hochelf")
	eq(sp_al.get("waldelf"), "elf/wood-elf", "alias Waldelf")
	eq(sp_al.get("felsgnom"), "gnome/rock-gnome", "alias Felsgnom")
	eq(sp_al.get("hügelzwerg"), "dwarf", "alias Hügelzwerg")
	eq(sp_al.get("halbork"), "orc", "alias Halbork")
	eq(sp_al.get("halbelf"), "elf", "alias Halbelf")
	var cl_al: Dictionary = al.get("class", {})
	eq(cl_al.get("kämpferin"), "fighter", "alias Kämpferin")
	eq(cl_al.get("magierin"), "wizard", "alias Magierin")
	eq(cl_al.get("schurkin"), "rogue", "alias Schurkin")
	eq((al.get("language", {}) as Dictionary).get("zwergisch"), "dwarvish", "alias Zwergisch")


func _option(opts: Array, id: String) -> Dictionary:
	for o: Dictionary in opts:
		if o.get("id") == id:
			return o
	return {}


func test_equipment() -> void:
	var classes := _table("classes")
	var opts: Array = classes.get("fighter", {}).get("equip", {}).get("options", [])
	eq(opts.size(), 3, "fighter has three equipment options")
	var c := _option(opts, "C")
	eq(int(c.get("gp", 0)), 155, "fighter option C is 155 GP")
	check((c.get("items", []) as Array).is_empty(), "fighter option C has no items")
	for o: Dictionary in opts:
		for it: Dictionary in o.get("items", []):
			check(it.get("ref") != "shield", "fighter option %s has no shield" % o.get("id"))
	var a := _option(classes.get("bard", {}).get("equip", {}).get("options", []), "A")
	check((a.get("items", []) as Array).any(func(it: Variant) -> bool: return (it as Dictionary).get("pick") == "instrument" and (it as Dictionary).get("from") == "instruments"), "bard option A picks an instrument")
	# every equipment ref exists
	var known := {}
	for t: String in ["armor", "weapons", "gear"]:
		for s: String in _table(t):
			known[s] = true
	for cs: String in classes:
		for o: Dictionary in classes[cs].get("equip", {}).get("options", []):
			for it: Dictionary in o.get("items", []):
				if it.has("ref"):
					check(known.has(it["ref"]), "%s equipment %s exists" % [cs, it["ref"]])
				else:
					check(it.has("pick"), "%s equipment entry is a ref or a pick" % cs)


func test_species() -> void:
	var species := _table("species")
	eq(species.size(), 9, "9 species")
	var lin := func(sp: String) -> Array:
		var keys: Array = ((species.get(sp, {}) as Dictionary).get("lineages", {}) as Dictionary).keys()
		keys.sort()
		return keys
	eq(lin.call("elf"), ["drow", "high-elf", "wood-elf"], "elf lineages")
	eq(lin.call("gnome"), ["forest-gnome", "rock-gnome"], "gnome lineages")
	eq(lin.call("tiefling"), ["abyssal", "chthonic", "infernal"], "tiefling legacies")
	eq((lin.call("dragonborn") as Array).size(), 10, "10 draconic ancestries")
	eq((lin.call("goliath") as Array).size(), 6, "6 giant ancestries")
	for sp: String in ["dwarf", "halfling", "human", "orc"]:
		check((lin.call(sp) as Array).is_empty(), "%s has no lineages" % sp)
	var human: Dictionary = species.get("human", {})
	check((human.get("size", []) as Array).has("small") and (human.get("size", []) as Array).has("medium"), "human chooses Small or Medium")
	var he: Array = human.get("effects", [])
	check(he.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "rest_grant" and (e as Dictionary).get("what") == "inspiration"), "human Resourceful grants Heroic Inspiration")
	check(he.any(func(e: Variant) -> bool: return (e as Dictionary).get("id") == "species:human:skillful"), "human Skillful choice")
	check(he.any(func(e: Variant) -> bool: return (e as Dictionary).get("id") == "species:human:versatile" and (e as Dictionary).get("kind") == "feat"), "human Versatile origin feat choice")
	var elf: Array = species.get("elf", {}).get("effects", [])
	check(elf.any(func(e: Variant) -> bool: return (e as Dictionary).get("id") == "species:elf:spell-ability"), "elf lineage spell ability choice")
	var drow: Array = species.get("elf", {}).get("lineages", {}).get("drow", {}).get("effects", [])
	check(drow.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "set_min" and (e as Dictionary).get("target") == "darkvision_ft" and int((e as Dictionary).get("value", 0)) == 120), "drow darkvision 120")
	var dwarf: Array = species.get("dwarf", {}).get("effects", [])
	check(dwarf.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "bonus" and (e as Dictionary).get("target") == "hp_per_level"), "Dwarven Toughness adds HP per level")
	check(dwarf.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "situational"), "Dwarven Resilience is a situational row")
	eq(int(species.get("dwarf", {}).get("darkvision", 0)), 120, "dwarf darkvision 120")


func test_backgrounds_feats() -> void:
	var bgs := _table("backgrounds")
	var keys: Array = bgs.keys()
	keys.sort()
	eq(keys, ["acolyte", "criminal", "sage", "soldier"], "SRD backgrounds")
	var feats := _table("feats")
	for bs: String in bgs:
		var b: Dictionary = bgs[bs]
		eq((b.get("abilities", []) as Array).size(), 3, "%s has three abilities" % bs)
		check(feats.has(str((b.get("feat", {}) as Dictionary).get("ref", ""))), "%s origin feat exists" % bs)
		eq((b.get("skills", []) as Array).size(), 2, "%s grants two skills" % bs)
	var soldier_a := _option(bgs.get("soldier", {}).get("equip", {}).get("options", []), "A")
	check((soldier_a.get("items", []) as Array).any(func(it: Variant) -> bool: return (it as Dictionary).get("same_as") == "background:soldier:tool"), "soldier gaming set is the same as the tool choice")
	eq(feats.size(), 17, "17 SRD feats")
	var gr: Dictionary = feats.get("grappler", {})
	eq(int((gr.get("prereq", {}) as Dictionary).get("level", 0)), 4, "Grappler needs level 4")
	var anyp: Dictionary = (gr.get("prereq", {}) as Dictionary).get("any", {})
	check(int(anyp.get("str", 0)) == 13 and int(anyp.get("dex", 0)) == 13, "Grappler needs STR or DEX 13")
	check(bool(feats.get("ability-score-improvement", {}).get("asi", false)), "Ability Score Improvement is flagged as the ASI option")
	check(bool(feats.get("ability-score-improvement", {}).get("repeatable", false)), "Ability Score Improvement is repeatable")
	var alert: Array = feats.get("alert", {}).get("effects", [])
	check(alert.any(func(e: Variant) -> bool: return (e as Dictionary).get("target") == "init" and (e as Dictionary).get("value") == "@pb"), "Alert adds PB to Initiative")
	var defense: Array = feats.get("defense", {}).get("effects", [])
	check(defense.any(func(e: Variant) -> bool: return (e as Dictionary).get("target") == "ac" and (e as Dictionary).get("when") == ["armor"]), "Defense only in armor")
	eq(data.get("lists", {}).get("fighting_style_feats", []), ["archery", "defense", "great-weapon-fighting", "two-weapon-fighting"], "fighting style feats")


func test_items() -> void:
	var armor := _table("armor")
	eq(armor.get("shield", {}).get("cat"), "shield", "shield category is shield")
	eq(int(armor.get("shield", {}).get("bonus", 0)), 2, "shield +2")
	eq(int(armor.get("plate-armor", {}).get("base", 0)), 18, "plate armor AC 18")
	eq(armor.get("plate-armor", {}).get("cat"), "heavy", "plate armor is heavy")
	eq(int(armor.get("half-plate-armor", {}).get("dex_max", 0)), 2, "half plate Dex max 2")
	var weapons := _table("weapons")
	var ls: Dictionary = weapons.get("longsword", {})
	eq(ls.get("cat"), "martial", "longsword is martial")
	eq(ls.get("die"), "1d8", "longsword die")
	eq(ls.get("versatile"), "1d10", "longsword versatile die")
	eq(ls.get("mastery"), "sap", "longsword mastery")
	for ws: String in weapons:
		check(not str((weapons[ws] as Dictionary).get("mastery", "")).is_empty(), "weapon %s has a mastery" % ws)
	var gear := _table("gear")
	check(gear.has("dungeoneers-pack") and not (gear["dungeoneers-pack"].get("pack", []) as Array).is_empty(), "Dungeoneer's Pack lists its contents")
	for g: String in gear:
		for c: Dictionary in (gear[g] as Dictionary).get("pack", []):
			var r := str(c.get("ref", ""))
			check(gear.has(r) or weapons.has(r) or armor.has(r), "pack %s content %s exists" % [g, r])


func _has_bonus(effs: Array, target: String, value: Variant) -> bool:
	return effs.any(func(e: Variant) -> bool:
		var d: Dictionary = e
		return d.get("op") == "bonus" and d.get("target") == target and (d.get("value") == value or (value is int and d.get("value") is float and int(d["value"]) == value)))


func test_magic_items() -> void:
	var mi := _table("magic_items")
	check(mi.size() >= 300, "the SRD magic items are listed (%d)" % mi.size())
	for s: String in mi:
		check((mi[s] as Dictionary).get("attune") is bool, "magic item %s has attune" % s)
	var rop: Dictionary = mi.get("ring-of-protection", {})
	check(bool(rop.get("attune", false)), "Ring of Protection needs attunement")
	check(_has_bonus(rop.get("effects", []), "ac", 1), "Ring of Protection AC +1")
	check(_has_bonus(rop.get("effects", []), "save.all", 1), "Ring of Protection saves +1")
	check(_has_bonus(mi.get("cloak-of-protection", {}).get("effects", []), "ac", 1), "Cloak of Protection AC +1")
	var boh: Array = mi.get("amulet-of-health", {}).get("effects", [])
	check(boh.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "set_score" and (e as Dictionary).get("ability") == "con" and int((e as Dictionary).get("value", 0)) == 19), "Amulet of Health sets CON 19")
	var gop: Array = mi.get("gauntlets-of-ogre-power", {}).get("effects", [])
	check(gop.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "set_score" and (e as Dictionary).get("ability") == "str"), "Gauntlets of Ogre Power set STR")
	var bracers: Array = mi.get("bracers-of-defense", {}).get("effects", [])
	check(bracers.any(func(e: Variant) -> bool: return (e as Dictionary).get("target") == "ac" and (e as Dictionary).get("when") == ["no_armor", "no_shield"]), "Bracers of Defense only without armor and shield")
	var wpn: Dictionary = mi.get("weapon-1-2-or-3", {})
	eq((wpn.get("plus", []) as Array).map(func(v: Variant) -> int: return int(v)), [1, 2, 3], "+N weapon plus values")
	check(_has_bonus(wpn.get("effects", []), "attack.self", "@plus") and _has_bonus(wpn.get("effects", []), "damage.self", "@plus"), "+N weapon attack and damage")
	eq(wpn.get("base"), "weapon", "+N weapon base")
	for fam: String in ["armor-1-2-or-3", "shield-1-2-or-3", "ammunition-1-2-or-3"]:
		eq((mi.get(fam, {}).get("plus", []) as Array).size(), 3, "%s offers +1..+3" % fam)
	var ls2: Dictionary = mi.get("longsword-2", {})
	eq(ls2.get("base"), "longsword", "Longsword +2 base")
	check(_has_bonus(ls2.get("effects", []), "attack.self", 2), "Longsword +2 attack bonus")
	check(_has_bonus(mi.get("stone-of-good-luck-luckstone", {}).get("effects", []), "check.all", 1), "Stone of Good Luck checks +1")
	var wand: Dictionary = mi.get("wand-of-the-war-mage-1-2-or-3", {})
	check(_has_bonus(wand.get("effects", []), "spell_attack", "@plus"), "Wand of the War Mage spell attack")
	check((wand.get("attune_by", []) as Array).has("spellcaster"), "Wand of the War Mage attunes to spellcasters")
	var belts: Array = mi.get("belt-of-giant-strength", {}).get("variants", [])
	check(belts.size() >= 5, "Belt of Giant Strength variants")
	for b: Variant in belts:
		check((mi.get(b, {}).get("effects", []) as Array).any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "set_score"), "%s sets STR" % b)
	var cloak: Array = mi.get("cloak-of-elvenkind", {}).get("effects", [])
	check(cloak.any(func(e: Variant) -> bool: return (e as Dictionary).get("op") == "situational"), "Cloak of Elvenkind is a situational row")
	eq((mi.get("holy-avenger", {}).get("attune_by", []) as Array), ["paladin"], "Holy Avenger attunes to paladins")


func test_spells() -> void:
	var spells := _table("spells")
	check(spells.size() >= 300, "full spell index (%d)" % spells.size())
	var fb: Dictionary = spells.get("fireball", {})
	eq(int(fb.get("level", -1)), 3, "Fireball level 3")
	check((fb.get("classes", []) as Array).has("wizard") and (fb.get("classes", []) as Array).has("sorcerer"), "Fireball for wizard and sorcerer")
	eq((fb.get("damage", {}) as Dictionary).get("dice"), "8d6", "Fireball 8d6")
	eq((fb.get("damage", {}) as Dictionary).get("type"), "fire", "Fireball fire damage")
	eq((fb.get("damage", {}) as Dictionary).get("scale"), "slot", "Fireball scales by slot")
	eq(fb.get("save"), "dex", "Fireball DEX save")
	var bolt: Dictionary = spells.get("fire-bolt", {})
	eq(int(bolt.get("level", -1)), 0, "Fire Bolt is a cantrip")
	eq((bolt.get("damage", {}) as Dictionary).get("scale"), "cantrip", "Fire Bolt scales as a cantrip")
	eq(bolt.get("attack"), "ranged", "Fire Bolt is a ranged spell attack")
	check((spells.get("bless", {}).get("classes", []) as Array).has("cleric"), "Bless is a cleric spell")
	check((data.get("lists", {}).get("cleric_spells", []) as Array).has("bless"), "cleric list contains Bless")
	check(bool(spells.get("detect-magic", {}).get("ritual", false)), "Detect Magic is a ritual")
	check(bool(spells.get("bless", {}).get("concentration", false)), "Bless needs concentration")
	for s: String in spells:
		var sp: Dictionary = spells[s]
		var lvl := int(sp.get("level", -1))
		check(lvl >= 0 and lvl <= 9, "spell %s level" % s)
		for c: Variant in sp.get("classes", []):
			check(CLASSES.has(c), "spell %s class %s" % [s, c])


func _walk_effects(node: Variant, where: String, out: Array) -> void:
	if node is Dictionary:
		var d: Dictionary = node
		if d.has("op") and d.get("op") is String:
			out.append([where, d])
		for k: String in d:
			_walk_effects(d[k], where + "." + k, out)
	elif node is Array:
		var i := 0
		for x: Variant in node:
			_walk_effects(x, "%s[%d]" % [where, i], out)
			i += 1


func _spec_ok(v: Variant, op: String) -> bool:
	if v is float or v is int:
		return true
	if v is String:
		return (op == "speed" and v == "=walk") or spec_re.search(v) != null
	if v is Dictionary:
		var d: Dictionary = v
		for k: String in d:
			if not ["ref", "mul", "div", "add", "min", "max"].has(k):
				return false
		return d.get("ref") is String and spec_re.search(d["ref"]) != null
	return false


func test_value_specs() -> void:
	var effs: Array = []
	_walk_effects(data, "", effs)
	check(effs.size() > 300, "effects found (%d)" % effs.size())
	var specs := 0
	for pair: Array in effs:
		var e: Dictionary = pair[1]
		var op := str(e.get("op"))
		if not SPEC_OPS.has(op):
			continue
		for k: String in SPEC_FIELDS:
			if e.has(k) and not (op == "resource" and k == "n"):
				specs += 1
				check(_spec_ok(e[k], op), "%s: %s %s is a value spec of the pre-derive namespace (%s)" % [pair[0], op, k, e[k]])
	check(specs > 100, "value specs checked (%d)" % specs)
	# no formula strings anywhere: every "@" string in the file is a value spec reference
	var strings: Array = []
	_collect_at_strings(data, strings)
	for s: String in strings:
		check(spec_re.search(s) != null, "'%s' is a pre-derive reference" % s)
	check(spec_re.search("@ac") == null and spec_re.search("@hp.max") == null and spec_re.search("@calc.x") == null, "derived values are not references")


func _collect_at_strings(node: Variant, out: Array) -> void:
	if node is Dictionary:
		for k: String in node:
			_collect_at_strings(node[k], out)
	elif node is Array:
		for x: Variant in node:
			_collect_at_strings(x, out)
	elif node is String and (node as String).begins_with("@"):
		out.append(node)


func test_attribution() -> void:
	var a := str(data.get("attribution", ""))
	check(a.contains("SRD 5.2.1"), "attribution names the SRD 5.2.1")
	check(a.contains("Creative Commons Attribution 4.0"), "attribution names CC BY 4.0")
	check(a.contains("Wizards of the Coast"), "attribution names Wizards of the Coast")
	eq(data.get("license_url"), "https://creativecommons.org/licenses/by/4.0/legalcode", "license url")
