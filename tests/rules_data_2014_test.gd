extends Node
## Data tests for the official rules package 5E 2014 (SRD 5.1), official-packages/rules-dnd5e-2014.json, made by
## tools/rules/build_rules.py --edition 2014. Reads the JSON with FileAccess/JSON only (no engine classes of the rules
## helper): format header, class tables (known/prepared casters, pact magic, ASI and subclass levels, swap modes),
## starting equipment groups and wealth, races and subraces, feature coverage, German names, the spell index, magic
## item effects, value specs and the attribution.
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_data_2014_test.gd

const RULES_FILE := "res://official-packages/rules-dnd5e-2014.json"
const CLASSES := ["barbarian", "bard", "cleric", "druid", "fighter", "monk", "paladin", "ranger", "rogue", "sorcerer", "warlock", "wizard"]
const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]
const SUBCLASS_LEVEL := {"cleric": 1, "sorcerer": 1, "warlock": 1, "druid": 2, "wizard": 2}
const KNOWN_CASTERS := ["bard", "ranger", "sorcerer", "warlock"]
const PREPARING_CASTERS := ["cleric", "druid", "paladin", "wizard"]
## Fields of an effect that hold a value spec (design 2.5).
const SPEC_FIELDS := ["value", "max", "min", "n"]
const SPEC_OPS := ["bonus", "set_min", "set_score", "resource", "mastery", "speed"]

var failures := 0
var data: Dictionary = {}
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
	test_header()
	test_core()
	test_classes()
	test_casters()
	test_equipment()
	test_species()
	test_subclasses()
	test_features()
	test_names()
	test_backgrounds_feats()
	test_items()
	test_spells()
	test_magic_items()
	test_value_specs()
	test_attribution()
	print("rules_data_2014_test: %d failure(s)" % failures)


func _load(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _table(key: String) -> Dictionary:
	var t: Variant = data.get(key, {})
	return t if t is Dictionary else {}


func _klass(slug: String) -> Dictionary:
	var k: Variant = _table("classes").get(slug, {})
	return k if k is Dictionary else {}


func _row(slug: String, level: int) -> Dictionary:
	var rows: Array = _klass(slug).get("levels", [])
	return rows[level - 1] if rows.size() >= level and rows[level - 1] is Dictionary else {}


func _ints(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if v is Array else []):
		out.append(int(x))
	return out


func test_header() -> void:
	eq(data.get("format"), "table-imp-rules", "format")
	eq(int(data.get("format_version", 0)), 2, "format_version")
	eq(data.get("id"), "dnd5e-2014", "id")
	eq(data.get("edition"), "2014", "edition")
	eq(data.get("system"), "dnd5e-2014", "system")
	check(not str(data.get("version", "")).is_empty(), "version set")
	eq(bool(data.get("official", false)), true, "official flag")
	var title: Dictionary = data.get("title", {})
	eq(title.get("en"), "5E 2014 (SRD 5.1)", "English title")
	check(not JSON.stringify(title).to_lower().contains("d&d") and not JSON.stringify(title).to_lower().contains("dungeons"), "no product identity in the title")


func test_core() -> void:
	var core: Dictionary = data.get("core", {})
	eq(_ints(core.get("pb")), [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6], "proficiency bonus table")
	eq((core.get("xp", []) as Array).size(), 20, "xp table has 20 rows")
	eq((core.get("mc_slots", []) as Array).size(), 20, "multiclass slot table has 20 rows")
	eq(_ints(core.get("mc_slots", [])[4]), [4, 3, 2], "multiclass caster level 5: 4/3/2 slots")
	eq((core.get("skills", {}) as Dictionary).size(), 18, "18 skills")
	eq(int(core.get("attunement_max", 0)), 3, "attunement maximum 3")
	var langs: Dictionary = core.get("languages", {})
	check("draconic" in langs.get("rare", []), "Draconic is an exotic language in 2014")
	check("elvish" in langs.get("standard", []), "Elvish is a standard language")
	var ex: Array = core.get("exhaustion", [])
	eq(ex.size(), 6, "exhaustion has 6 steps")
	if ex.size() == 6:
		eq(int(ex[3].get("level", 0)), 4, "exhaustion row 4")
		check(str(ex[3].get("effect", {}).get("en", "")).to_lower().contains("hit point maximum halved"), "exhaustion 4 halves the hit point maximum")
		eq(str(ex[5].get("effect", {}).get("en", "")), "Death", "exhaustion 6 is death")
		for row: Variant in ex:
			check(not str((row as Dictionary).get("effect", {}).get("de", "")).is_empty(), "exhaustion row %s has German text" % (row as Dictionary).get("level"))


func test_classes() -> void:
	var classes := _table("classes")
	eq(classes.size(), 12, "12 classes")
	for c: String in CLASSES:
		var k := _klass(c)
		check(not k.is_empty(), "class %s exists" % c)
		eq((k.get("levels", []) as Array).size(), 20, "%s has 20 level rows" % c)
		eq(int(k.get("subclass_level", 0)), int(SUBCLASS_LEVEL.get(c, 3)), "%s subclass level" % c)
		check(not (k.get("subclasses", []) as Array).is_empty(), "%s has an SRD subclass" % c)
		check(not k.has("boon"), "%s has no epic boon in 2014" % c)
		var saves: Array = k.get("saves", [])
		eq(saves.size(), 2, "%s has two saving throw proficiencies" % c)
		check(int(k.get("hd", 0)) in [6, 8, 10, 12], "%s hit die" % c)
	var asi_expect := {"fighter": [4, 6, 8, 12, 14, 16, 19], "rogue": [4, 8, 10, 12, 16, 19]}
	for c: String in CLASSES:
		eq(_ints(_klass(c).get("asi")), asi_expect.get(c, [4, 8, 12, 16, 19]), "%s ASI levels" % c)
	check(12 in _ints(_klass("cleric").get("asi")), "cleric ASI at 12")
	check(16 in _ints(_klass("warlock").get("asi")), "warlock ASI at 16")
	eq(int(_klass("wizard").get("hd", 0)), 6, "wizard d6")
	eq(int(_klass("barbarian").get("hd", 0)), 12, "barbarian d12")
	# multiclass prerequisites and gains
	eq(_klass("fighter").get("mc", {}).get("req", {}), {"any": {"str": 13.0, "dex": 13.0}}, "fighter multiclass: STR or DEX 13")
	eq(_klass("monk").get("mc", {}).get("req", {}), {"all": {"dex": 13.0, "wis": 13.0}}, "monk multiclass: DEX and WIS 13")
	for c: String in ["bard", "ranger", "rogue"]:
		var ch: Array = _klass(c).get("mc", {}).get("gain", {}).get("choose", [])
		check(ch.size() >= 1 and str(ch[0].get("kind", "")) == "skill" and int(ch[0].get("n", 0)) == 1, "%s multiclass gain chooses one skill" % c)
	check("thieves-tools" in _klass("rogue").get("mc", {}).get("gain", {}).get("tools", []), "rogue multiclass gains thieves' tools")
	# class columns
	eq(int(_row("barbarian", 1).get("x", {}).get("rages", 0)), 2, "barbarian rages at 1")
	eq(int(_row("barbarian", 9).get("x", {}).get("rage_damage", 0)), 3, "barbarian rage damage at 9")
	eq(str(_row("rogue", 5).get("x", {}).get("sneak_attack", "")), "3d6", "rogue sneak attack at 5")
	eq(int(_row("monk", 2).get("x", {}).get("ki", 0)), 2, "monk ki points at 2")
	eq(int(_row("fighter", 17).get("x", {}).get("action_surge", 0)), 2, "fighter action surge at 17")
	eq(int(_row("cleric", 6).get("x", {}).get("channel_divinity", 0)), 2, "cleric channel divinity at 6")
	eq(int(_row("sorcerer", 2).get("x", {}).get("sorcery_points", 0)), 2, "sorcery points at 2")


func test_casters() -> void:
	var swap_spells := {"bard": "level_up_one", "ranger": "level_up_one", "sorcerer": "level_up_one", "warlock": "level_up_one",
		"cleric": "long_rest_any", "druid": "long_rest_any", "paladin": "long_rest_any", "wizard": "long_rest_any"}
	for c: String in swap_spells:
		var cast: Dictionary = _klass(c).get("cast", {})
		check(not cast.is_empty(), "%s casts spells" % c)
		eq(cast.get("swap", {}).get("spells"), swap_spells[c], "%s spell swap mode" % c)
		eq(cast.get("swap", {}).get("cantrips"), "never", "%s cantrips are never swapped" % c)
		eq(bool(cast.get("prepares", false)), c in PREPARING_CASTERS, "%s prepares spells" % c)
		eq(cast.get("list"), c, "%s spell list" % c)
	for c: String in ["barbarian", "fighter", "monk", "rogue"]:
		check(not _klass(c).has("cast"), "%s does not cast spells" % c)
	eq(_klass("paladin").get("cast", {}).get("type"), "half", "paladin is a half caster")
	eq(_klass("warlock").get("cast", {}).get("type"), "pact", "warlock uses pact magic")
	eq(bool(_klass("wizard").get("cast", {}).get("spellbook", false)), true, "wizard has a spellbook")
	# known tables (column "k") for the known casters, none for preparing casters
	for c: String in KNOWN_CASTERS:
		for lv in range(1, 21):
			check(_row(c, lv).has("k"), "%s row %d has known spells" % [c, lv])
	for c: String in PREPARING_CASTERS:
		check(not _row(c, 5).has("k") and not _row(c, 5).has("p"), "%s prepares (no known/prepared column)" % c)
	eq(int(_row("bard", 1).get("k", 0)), 4, "bard knows 4 spells at 1")
	eq(int(_row("bard", 20).get("k", 0)), 22, "bard knows 22 spells at 20")
	eq(int(_row("sorcerer", 1).get("k", 0)), 2, "sorcerer knows 2 spells at 1")
	eq(int(_row("ranger", 1).get("k", 0)), 0, "ranger knows no spells at 1")
	eq(int(_row("ranger", 2).get("k", 0)), 2, "ranger knows 2 spells at 2")
	eq(int(_row("warlock", 20).get("k", 0)), 15, "warlock knows 15 spells at 20")
	eq(int(_row("bard", 1).get("c", 0)), 2, "bard cantrips at 1")
	eq(int(_row("wizard", 1).get("c", 0)), 3, "wizard cantrips at 1")
	eq(int(_row("cleric", 10).get("c", 0)), 5, "cleric cantrips at 10")
	check(not _row("paladin", 1).has("c"), "paladin has no cantrips")
	# slots
	eq(_ints(_row("wizard", 1).get("s")), [2], "wizard slots at 1")
	eq(_ints(_row("wizard", 20).get("s")), [4, 3, 3, 3, 3, 2, 2, 1, 1], "wizard slots at 20")
	eq(_ints(_row("paladin", 1).get("s")), [], "paladin has no slots at 1")
	eq(_ints(_row("paladin", 2).get("s")), [2], "paladin slots at 2")
	eq(_ints(_row("ranger", 1).get("s")), [], "ranger has no slots at 1")
	eq(_ints(_row("ranger", 5).get("s")), [4, 2], "ranger slots at 5")
	# pact magic: [slots, slot level], no slot row
	eq(_ints(_row("warlock", 1).get("pact")), [1, 1], "warlock pact at 1")
	eq(_ints(_row("warlock", 2).get("pact")), [2, 1], "warlock pact at 2")
	eq(_ints(_row("warlock", 11).get("pact")), [3, 5], "warlock pact at 11")
	eq(_ints(_row("warlock", 17).get("pact")), [4, 5], "warlock pact at 17")
	check(not _row("warlock", 5).has("s"), "warlock rows carry no slot row")


func _equip_items(eq_d: Dictionary) -> Array:
	var out: Array = []
	for g: Variant in eq_d.get("groups", []):
		for alt: Variant in (g as Dictionary).get("from", []):
			out.append_array(alt)
	out.append_array(eq_d.get("fixed", []))
	return out


func _item_known(ref: String) -> bool:
	return _table("armor").has(ref) or _table("weapons").has(ref) or _table("gear").has(ref)


func test_equipment() -> void:
	var lists := _table("lists")
	var owners: Array = []
	for c: String in CLASSES:
		owners.append(["classes." + c, _klass(c).get("equip", {})])
	for b: Variant in _table("backgrounds"):
		owners.append(["backgrounds." + str(b), (_table("backgrounds")[b] as Dictionary).get("equip", {})])
	for pair: Array in owners:
		var e: Dictionary = pair[1]
		check(e.get("groups") is Array, "%s equip has groups" % pair[0])
		check(not e.has("options"), "%s equip has no 2024 options" % pair[0])
		for it: Variant in _equip_items(e):
			var d: Dictionary = it
			if d.has("ref"):
				check(_item_known(str(d["ref"])), "%s: equipment ref %s exists" % [pair[0], d["ref"]])
			else:
				check(d.has("pick"), "%s: equipment item has ref or pick" % pair[0])
				check(d.has("same_as") or lists.has(str(d.get("from", ""))), "%s: pick list %s exists" % [pair[0], d.get("from")])
		if str(pair[0]).begins_with("classes."):
			check(e.get("wealth") is Dictionary, "%s has starting wealth" % pair[0])
	var fighter: Dictionary = _klass("fighter").get("equip", {})
	var martial := false
	for it: Variant in _equip_items(fighter):
		if (it as Dictionary).get("from") == "martial_weapons":
			martial = true
	check(martial, "fighter equipment offers a martial weapon pick")
	eq(fighter.get("wealth"), {"dice": "5d4", "mul": 10.0}, "fighter starting wealth 5d4 x 10")
	eq(_klass("monk").get("equip", {}).get("wealth"), {"dice": "5d4", "mul": 1.0}, "monk starting wealth 5d4 (no multiplier)")
	eq(_klass("barbarian").get("equip", {}).get("wealth", {}).get("dice"), "2d4", "barbarian starting wealth 2d4 x 10")
	eq(_klass("rogue").get("equip", {}).get("wealth", {}).get("dice"), "4d4", "rogue starting wealth 4d4 x 10")
	var fg: Array = fighter.get("groups", [])
	eq(fg.size(), 4, "fighter has four equipment choice lines")
	var shield_alt := false
	for g: Variant in fg:
		for alt: Variant in (g as Dictionary).get("from", []):
			var refs: Array = []
			for it: Variant in alt:
				refs.append(str((it as Dictionary).get("ref", (it as Dictionary).get("pick", ""))))
			if "shield" in refs and "martial" in refs:
				shield_alt = true
	check(shield_alt, "fighter: a martial weapon and a shield")
	var bard_fixed: Array = []
	for it: Variant in _klass("bard").get("equip", {}).get("fixed", []):
		bard_fixed.append(str((it as Dictionary).get("ref", "")))
	check("leather-armor" in bard_fixed and "dagger" in bard_fixed, "bard always gets leather armor and a dagger")
	var acolyte: Dictionary = _table("backgrounds").get("acolyte", {}).get("equip", {})
	eq(int(acolyte.get("gp", 0)), 15, "acolyte starts with 15 gp")


func test_species() -> void:
	var sp := _table("species")
	eq(sp.size(), 9, "9 races")
	for r: String in ["dwarf", "elf", "halfling", "human", "dragonborn", "gnome", "half-elf", "half-orc", "tiefling"]:
		check(sp.has(r), "race %s exists" % r)
	var lineages := {}
	for r: Variant in sp:
		for l: Variant in ((sp[r] as Dictionary).get("lineages", {}) as Dictionary):
			lineages[str(l)] = str(r)
	eq(lineages, {"hill-dwarf": "dwarf", "high-elf": "elf", "lightfoot-halfling": "halfling", "rock-gnome": "gnome"}, "the four SRD subraces")
	eq(sp.get("dwarf", {}).get("asi"), {"con": 2.0}, "dwarf +2 CON")
	eq(sp.get("dwarf", {}).get("lineages", {}).get("hill-dwarf", {}).get("asi"), {"wis": 1.0}, "hill dwarf +1 WIS on top")
	eq(int(sp.get("dwarf", {}).get("speed", 0)), 25, "dwarf speed 25")
	check("dwarven-toughness" in sp.get("dwarf", {}).get("lineages", {}).get("hill-dwarf", {}).get("traits", []), "hill dwarf has Dwarven Toughness")
	var tough: Array = _table("features").get("dwarven-toughness", {}).get("effects", [])
	check(not tough.is_empty() and str(tough[0].get("target", "")) == "hp_per_level", "Dwarven Toughness adds hit points per level")
	eq(sp.get("elf", {}).get("lineages", {}).get("high-elf", {}).get("asi"), {"int": 1.0}, "high elf +1 INT")
	eq(sp.get("halfling", {}).get("lineages", {}).get("lightfoot-halfling", {}).get("asi"), {"cha": 1.0}, "lightfoot +1 CHA")
	eq(sp.get("gnome", {}).get("lineages", {}).get("rock-gnome", {}).get("asi"), {"con": 1.0}, "rock gnome +1 CON")
	eq(sp.get("human", {}).get("asi"), {"str": 1.0, "dex": 1.0, "con": 1.0, "int": 1.0, "wis": 1.0, "cha": 1.0}, "human +1 to every ability")
	var he: Dictionary = sp.get("half-elf", {})
	eq(he.get("asi"), {"cha": 2.0}, "half-elf +2 CHA")
	var he_choice := {}
	for e: Variant in he.get("effects", []):
		if str((e as Dictionary).get("op", "")) == "asi" and (e as Dictionary).get("choose") is Dictionary:
			he_choice = e["choose"]
	eq(int(he_choice.get("n", 0)), 2, "half-elf chooses two +1 bonuses")
	check(not ("cha" in he_choice.get("from", [])), "half-elf choice excludes CHA")
	eq(he.get("languages", {}).get("choose"), 1.0, "half-elf chooses one extra language")
	eq(sp.get("half-orc", {}).get("asi"), {"str": 2.0, "con": 1.0}, "half-orc +2 STR +1 CON")
	eq(sp.get("dwarf", {}).get("languages"), ["common", "dwarvish"], "dwarf languages")
	var anc: Array = _table("features").get("draconic-ancestry", {}).get("effects", [])
	check(not anc.is_empty() and str(anc[0].get("kind", "")) == "feature" and (anc[0].get("from", []) as Array).size() == 10, "dragonborn chooses one of 10 ancestries")
	var red: Array = _table("features").get("draconic-ancestry-red", {}).get("effects", [])
	check(not red.is_empty() and str(red[0].get("op", "")) == "resist" and str(red[0].get("key", "")) == "fire", "red ancestry resists fire")
	var aliases: Dictionary = data.get("aliases", {}).get("species", {})
	eq(aliases.get("hügelzwerg"), "dwarf/hill-dwarf", "alias Hügelzwerg")
	eq(aliases.get("felsgnom"), "gnome/rock-gnome", "alias Felsgnom")
	eq(aliases.get("halbork"), "half-orc", "alias Halbork")
	eq(aliases.get("halbelf"), "half-elf", "alias Halbelf")
	eq(data.get("aliases", {}).get("class", {}).get("kämpferin"), "fighter", "alias Kämpferin")


func test_subclasses() -> void:
	var subs := _table("subclasses")
	eq(subs.size(), 12, "12 SRD subclasses")
	for s: Variant in subs:
		var sd: Dictionary = subs[s]
		check(_table("classes").has(str(sd.get("class", ""))), "subclass %s belongs to a class" % s)
		check(str(s) in _klass(str(sd.get("class", ""))).get("subclasses", []), "class lists subclass %s" % s)
	var life: Dictionary = subs.get("life-domain", {}).get("spells", {})
	eq(life.get("1"), ["bless", "cure-wounds"], "life domain spells at 1")
	check("guardian-of-faith" in life.get("7", []), "life domain spells at 7 include Guardian of Faith (input fix)")
	check(subs.get("life-domain", {}).get("features", {}).has("1"), "life domain features start at cleric level 1")
	eq((subs.get("circle-of-the-land", {}).get("spells_by_land", {}) as Dictionary).size(), 7, "circle of the land: 7 lands")
	eq(subs.get("circle-of-the-land", {}).get("choice"), "land", "circle of the land asks for a land")
	var fiend_extra := false
	for e: Variant in subs.get("the-fiend", {}).get("effects", []):
		if str((e as Dictionary).get("op", "")) == "spell_list_extra" and "fireball" in (e as Dictionary).get("refs", []):
			fiend_extra = true
	check(fiend_extra, "the Fiend widens the warlock list")
	check(subs.get("draconic-bloodline", {}).get("features", {}).has("1"), "draconic bloodline at sorcerer level 1")
	check(subs.get("school-of-evocation", {}).get("features", {}).has("2"), "school of evocation at wizard level 2")


func _referenced_features() -> Dictionary:
	var out := {}
	for c: Variant in _table("classes"):
		for row: Variant in (_table("classes")[c] as Dictionary).get("levels", []):
			for f: Variant in (row as Dictionary).get("f", []):
				out[str(f)] = "classes.%s" % c
	for s: Variant in _table("subclasses"):
		var fs: Dictionary = (_table("subclasses")[s] as Dictionary).get("features", {})
		for lv: Variant in fs:
			for f: Variant in fs[lv]:
				out[str(f)] = "subclasses.%s" % s
	for r: Variant in _table("species"):
		var sd: Dictionary = _table("species")[r]
		for t: Variant in sd.get("traits", []):
			out[str(t)] = "species.%s" % r
		for l: Variant in (sd.get("lineages", {}) as Dictionary):
			for t: Variant in (sd["lineages"][l] as Dictionary).get("traits", []):
				out[str(t)] = "species.%s.%s" % [r, l]
	return out


func test_features() -> void:
	var feats := _table("features")
	var refs := _referenced_features()
	check(refs.size() > 200, "level rows, subclasses and races reference features")
	for fid: String in refs:
		check(feats.has(fid), "%s: feature %s exists" % [refs[fid], fid])
		var effs: Array = feats.get(fid, {}).get("effects", [])
		check(not effs.is_empty(), "feature %s has effects or a note" % fid)
	for fid: Variant in feats:
		var f: Dictionary = feats[fid]
		check(f.get("text_ref") is Dictionary, "feature %s has a text reference" % fid)
		if str(f.get("kind", "")) == "option":
			check(feats.has(str(f.get("option_of", ""))), "option feature %s names the feature that offers it" % fid)
	for c: String in CLASSES:
		var sl := int(_klass(c).get("subclass_level", 3))
		var has_sub := false
		for f: Variant in _row(c, sl).get("f", []):
			if str(feats.get(str(f), {}).get("kind", "")) == "subclass":
				has_sub = true
		check(has_sub, "%s: the subclass choice sits in level row %d" % [c, sl])
		for lv: int in _ints(_klass(c).get("asi")):
			check(("ability-score-improvement-" + c) in _row(c, lv).get("f", []), "%s: ASI feature in row %d" % [c, lv])
	var rage: Array = feats.get("rage", {}).get("effects", [])
	check(not rage.is_empty() and str(rage[0].get("max", "")) == "@class_col.barbarian.rages" and str(rage[0].get("reset", "")) == "long", "rage uses the rages column and resets on a long rest")
	check(not feats.get("extra-attack-fighter", {}).is_empty(), "fighter extra attack is one merged feature")
	var fs: Array = feats.get("fighting-style-fighter", {}).get("effects", [])
	check(not fs.is_empty() and (fs[0].get("from", []) as Array).size() == 6, "fighter picks one of six fighting styles")
	var dueling: Array = feats.get("fighting-style-dueling", {}).get("effects", [])
	check(not dueling.is_empty() and "one_handed_melee" in dueling[0].get("when", []), "Dueling is gated to one-handed melee weapons")
	var inv: Array = feats.get("eldritch-invocations", {}).get("effects", [])
	var inv_total := 0
	for e: Variant in inv:
		inv_total += int((e as Dictionary).get("n", 0))
	eq(inv_total, 8, "eldritch invocations add up to 8 at level 18")
	var ld: Array = feats.get("lay-on-hands", {}).get("effects", [])
	check(not ld.is_empty() and ld[0].get("max") == {"ref": "@class.paladin", "mul": 5.0}, "lay on hands pool = 5 x paladin level")


func test_names() -> void:
	for table: String in ["classes", "subclasses", "species", "backgrounds", "feats", "features", "spells", "armor", "weapons", "gear", "magic_items"]:
		var t := _table(table)
		for slug: Variant in t:
			var n: Variant = (t[slug] as Dictionary).get("name", {})
			check(n is Dictionary and not str((n as Dictionary).get("de", "")).is_empty() and not str((n as Dictionary).get("en", "")).is_empty(),
				"%s.%s has en and de names" % [table, slug])
	for r: Variant in _table("species"):
		for l: Variant in ((_table("species")[r] as Dictionary).get("lineages", {}) as Dictionary):
			check(not str(_table("species")[r]["lineages"][l].get("name", {}).get("de", "")).is_empty(), "subrace %s has a German name" % l)
	eq(_table("classes").get("fighter", {}).get("name", {}).get("de"), "Kämpfer", "German class name")
	eq(_table("species").get("dwarf", {}).get("lineages", {}).get("hill-dwarf", {}).get("name", {}).get("de"), "Hügelzwerg", "German subrace name")
	eq(_table("features").get("second-wind", {}).get("name", {}).get("de"), "Durchschnaufen", "Second Wind in German")
	eq(_table("spells").get("fireball", {}).get("name", {}).get("de"), "Feuerball", "German spell name")


func test_backgrounds_feats() -> void:
	var bg: Dictionary = _table("backgrounds").get("acolyte", {})
	check(not bg.is_empty(), "acolyte background")
	eq(bg.get("skills"), ["insight", "religion"], "acolyte skills")
	eq(bg.get("languages"), {"choose": 2.0, "from": "languages"}, "acolyte chooses two languages")
	check(not bg.has("feat") and not bg.has("abilities"), "a 2014 background grants no feat and no ability scores")
	var gr: Dictionary = _table("feats").get("grappler", {})
	check(not gr.is_empty(), "grappler feat")
	eq(gr.get("prereq"), {"all": {"str": 13.0}}, "grappler needs STR 13")
	eq(gr.get("category"), "general", "grappler is a general feat")


func test_items() -> void:
	eq(_table("armor").get("shield", {}).get("cat"), "shield", "shield category")
	eq(int(_table("armor").get("shield", {}).get("bonus", 0)), 2, "shield +2")
	eq(int(_table("armor").get("plate-armor", {}).get("str", 0)), 15, "plate needs STR 15")
	eq(_table("armor").get("half-plate-armor", {}).get("dex_max"), 2.0, "half plate Dex max 2")
	eq(_table("weapons").size(), 37, "37 SRD weapons")
	var ls: Dictionary = _table("weapons").get("longsword", {})
	eq([ls.get("cat"), ls.get("kind"), ls.get("die"), ls.get("versatile")], ["martial", "melee", "1d8", "1d10"], "longsword")
	check(not ls.has("mastery"), "no weapon mastery in 2014")
	eq(_table("weapons").get("longbow", {}).get("ammo"), "arrow", "longbow uses arrows")
	for w: Variant in _table("weapons"):
		check(not ("monk" in (_table("weapons")[w] as Dictionary).get("props", [])), "weapon %s has no 'monk' tag" % w)
	eq(int(_table("gear").get("arrow", {}).get("count", 0)), 20, "arrows come in 20s")
	check(not (_table("gear").get("explorers-pack", {}).get("pack", []) as Array).is_empty(), "explorer's pack has contents")
	for lid: String in ["holy_symbols", "arcane_foci", "druidic_foci", "instruments", "gaming", "artisan_tools", "martial_weapons", "simple_weapons"]:
		check(not (_table("lists").get(lid, []) as Array).is_empty(), "list %s" % lid)


func test_spells() -> void:
	var spells := _table("spells")
	check(spells.size() >= 300, "full SRD 5.1 spell index (%d)" % spells.size())
	var fb: Dictionary = spells.get("fire-bolt", {})
	eq(int(fb.get("level", -1)), 0, "fire bolt is a cantrip")
	eq(fb.get("damage"), {"dice": "1d10", "type": "fire", "scale": "cantrip"}, "fire bolt damage scales with character level")
	eq(fb.get("attack"), "ranged", "fire bolt is a ranged spell attack")
	var fireball: Dictionary = spells.get("fireball", {})
	eq(int(fireball.get("level", 0)), 3, "fireball level 3")
	eq(fireball.get("damage", {}).get("dice"), "8d6", "fireball 8d6")
	eq(fireball.get("save"), "dex", "fireball dex save")
	var cleric_list: Array = []
	for s: Variant in spells:
		if "cleric" in (spells[s] as Dictionary).get("classes", []):
			cleric_list.append(str(s))
	check("bless" in cleric_list, "cleric list has bless")
	check("cure-wounds" in cleric_list, "cleric list has cure wounds")
	check(not ("fireball" in cleric_list), "fireball is not a cleric spell")
	eq(_table("lists").get("cleric_spells", []).size(), cleric_list.size(), "lists.cleric_spells matches the spell index")
	for s: Variant in spells:
		for c: Variant in (spells[s] as Dictionary).get("classes", []):
			check(_table("classes").has(str(c)), "spell %s: class %s exists" % [s, c])
		var d: Variant = (spells[s] as Dictionary).get("damage")
		if d is Dictionary:
			var want := "slot"
			if int(spells[s].get("level", 0)) == 0:
				want = "beams" if str(s) == "eldritch-blast" else "cantrip"     # Eldritch Blast fires more beams, not more dice
			eq((d as Dictionary).get("scale"), want, "spell %s damage scale" % s)
	eq(int((spells.get("chill-touch", {}) as Dictionary).get("range_ft", -1)), 120, "2014 Chill Touch: 120 feet")
	eq(int((spells.get("shocking-grasp", {}) as Dictionary).get("range_ft", -1)), 0, "Shocking Grasp: Touch is 0 feet")


func test_magic_items() -> void:
	var mi := _table("magic_items")
	check(mi.size() >= 300, "all SRD 5.1 magic items (%d)" % mi.size())
	var rop: Dictionary = mi.get("ring-of-protection", {})
	eq(rop.get("attune"), true, "ring of protection needs attunement")
	check({"op": "bonus", "target": "ac", "value": 1.0} in rop.get("effects", []), "ring of protection: AC +1")
	check({"op": "bonus", "target": "save.all", "value": 1.0} in rop.get("effects", []), "ring of protection: saves +1")
	eq(mi.get("amulet-of-health", {}).get("effects"), [{"op": "set_score", "ability": "con", "value": 19.0}], "amulet of health sets CON 19")
	var w: Dictionary = mi.get("weapon-1-2-or-3", {})
	eq(_ints(w.get("plus")), [1, 2, 3], "+N weapon offers +1/+2/+3")
	eq(w.get("base"), "weapon", "+N weapon base")
	check({"op": "bonus", "target": "attack.self", "value": "@plus"} in w.get("effects", []), "+N weapon attack bonus uses @plus")
	eq(mi.get("weapon-2", {}).get("variant_of"), "weapon-1-2-or-3", "weapon +2 is a variant")
	check({"op": "bonus", "target": "attack.self", "value": 2.0} in mi.get("weapon-2", {}).get("effects", []), "weapon +2 has its bonus filled in")
	eq(mi.get("belt-of-giant-strength-storm", {}).get("effects"), [{"op": "set_score", "ability": "str", "value": 29.0}], "storm giant belt STR 29")
	eq(mi.get("staff-of-power", {}).get("attune_by"), ["sorcerer", "warlock", "wizard"], "staff of power attunement classes")
	eq(mi.get("wand-of-the-war-mage-1", {}).get("attune_by"), ["spellcaster"], "wand of the war mage: spellcaster")
	eq(mi.get("bag-of-holding", {}).get("attune"), false, "bag of holding needs no attunement")
	check(mi.get("cloak-of-elvenkind", {}).get("effects", [{}])[0].get("op") == "situational", "cloak of elvenkind is a situational row")
	for slug: Variant in mi:
		var m: Dictionary = mi[slug]
		check(m.get("attune") is bool, "magic item %s: attune is a bool" % slug)
		if m.has("variant_of"):
			check(mi.has(str(m["variant_of"])), "magic item %s: family %s exists" % [slug, m["variant_of"]])


func _walk_effects(node: Variant, where: String, out: Array) -> void:
	if node is Dictionary:
		var d: Dictionary = node
		if d.has("op") and d.get("op") is String:
			out.append([d, where])
		for k: Variant in d:
			_walk_effects(d[k], where + "." + str(k), out)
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
		for k: Variant in d:
			if not (str(k) in ["ref", "mul", "div", "add", "min", "max"]):
				return false
		return d.get("ref") is String and spec_re.search(str(d["ref"])) != null
	return false


func test_value_specs() -> void:
	var effs: Array = []
	for table: String in ["features", "species", "backgrounds", "feats", "magic_items", "subclasses", "classes"]:
		_walk_effects(_table(table), table, effs)
	check(effs.size() > 400, "effects found (%d)" % effs.size())
	var n := 0
	for pair: Array in effs:
		var e: Dictionary = pair[0]
		var op := str(e.get("op", ""))
		if not (op in SPEC_OPS):
			continue
		for k: String in SPEC_FIELDS:
			if e.has(k) and not (op == "speed" and k != "value"):
				n += 1
				check(_spec_ok(e[k], op), "%s: %s.%s is a value spec of the pre-derive namespace (%s)" % [pair[1], op, k, e[k]])
				if e[k] is String and str(e[k]) == "@plus":
					check(str(pair[1]).begins_with("magic_items"), "%s: @plus only in magic items" % pair[1])
	check(n > 100, "value specs checked (%d)" % n)
	# class columns used by value specs exist and are numeric
	for pair: Array in effs:
		for k: String in SPEC_FIELDS:
			var v: Variant = (pair[0] as Dictionary).get(k)
			var ref := str(v.get("ref", "")) if v is Dictionary else str(v) if v is String else ""
			if ref.begins_with("@class_col."):
				var parts := ref.split(".")
				var col: Variant = _klass(parts[1]).get("columns", {}).get(parts[2], null)
				check(col is Array and (col as Array).size() == 20 and (col[0] is float or col[0] is int), "%s: column %s is numeric" % [pair[1], ref])


func test_attribution() -> void:
	var att := str(data.get("attribution", ""))
	check(att.contains("SRD 5.1"), "attribution names the SRD 5.1")
	check(att.contains("Creative Commons Attribution 4.0"), "attribution names CC BY 4.0")
	check(att.contains("Wizards of the Coast"), "attribution names Wizards of the Coast")
	eq(data.get("license"), "CC-BY-4.0", "licence")
	eq(data.get("license_url"), "https://creativecommons.org/licenses/by/4.0/legalcode", "licence URL")
	check(data.get("fixes", {}).get("items") is Array and not (data.get("fixes", {}).get("items", []) as Array).is_empty(), "documented data fixes")
