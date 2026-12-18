extends Node
## Option lists of the rules helper: Eldritch Invocations (Warlock) and Metamagic (Sorcerer) of the official packages
## 5E 2024 (SRD 5.2.1) and 5E 2014 (SRD 5.1).
## - data: the option lists, the choice points per level (2024: invocations column 1/3/5/6/7/8/9/10, metamagic 2/4/6;
##   2014: 2+1+1+1+1+1+1 invocations, metamagic 2/+1/+1), German names and texts, versions 1.1.0 in package and index;
## - schema: the optional keys (prereq, repeatable, group, replace, grant, known, spell_mod) are checked when present;
## - engine: prerequisites (warlock level, pact, another invocation, a known damage / attack cantrip – a cantrip slot still
##   open counts), options taken twice, repeatable options with their own nested choices, Agonizing Blast adds CHA to
##   the chosen cantrip, Eldritch Mind / Gift of the Depths / Armor of Shadows effects, strict refusals, feature rows with
##   every choice point and the chosen options with their German texts;
## - assistants: the level-up swaps one invocation and adds new ones (blocked options greyed), the creation assistant
##   offers the level-1 invocation of 2024;
## - sheet: the features widget lists the chosen options with their texts;
## - review fixes: Eldritch Blast beams (Agonizing Blast adds CHA to every beam, 2024 and 2014), the copies of a
##   repeatable option choose different values, their own choices follow them when an earlier copy is replaced (set_choice
##   and level-up, undone with the level), the level-up replacement offers no option already in the point and no option
##   that needs the replaced one (and does not offer an option others need), Eldritch Spear only targets cantrips with a
##   range of 10 feet or more, the packages carry format_version 2.
## Run: DMC_WORKSPACE=<fresh dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_options_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
const INDEX := "res://official-packages/index.json"
const STD := {"str": 8, "dex": 14, "con": 13, "int": 12, "wis": 10, "cha": 15}

var failures := 0
var rs24: RuleSet
var rs14: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func _offline(_url: String, _opts: Dictionary) -> Dictionary:
	return {"ok": false, "code": 0, "body": PackedByteArray()}


func run() -> void:
	I18n.setup("en")
	OfficialPacks.fetch_override = _offline
	OfficialPacks.reset()
	test_data()
	test_schema()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "2024 package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "2014 package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	test_prereqs_2024()
	test_agonizing_2024()
	test_pending_cantrip_2024()
	test_repeatable_2024()
	test_effects_2024()
	test_metamagic_2024()
	test_2014()
	test_feature_rows()
	test_level_up_replace()
	test_creation_warlock()
	test_widget()
	test_german()
	test_beams()
	test_distinct_copies()
	test_copy_carry()
	test_replace_review()
	test_eldritch_spear_range()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("rules_options_test: %d failure(s)" % failures)

# ================================================================ helpers

func _json(path: String) -> Dictionary:
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}


func _ok(r: Dictionary, what: String) -> Dictionary:
	check(bool(r.get("ok", false)), "%s: %s" % [what, str(r.get("error", ""))])
	return r["doc"] if bool(r.get("ok", false)) else r.get("doc", {})


## A character of one class (standard array, no species/background), helper on, `level` levels, optional spells.
func char_of(rs: RuleSet, cls: String, level: int, spells: Array = []) -> Dictionary:
	var doc := CharBuild.new_doc("Test " + cls, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}), "abilities")
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}), "%s level %d" % [cls, i + 1])
	for s: Variant in spells:
		doc = _ok(CharBuild.add_spell(doc, rs, {"ref": str(s), "class": cls}), "spell " + str(s))
	return doc


## The same character with choices written directly (no validation): for checking the issues of a state.
func raw(doc: Dictionary, choices: Dictionary) -> Dictionary:
	var d := doc.duplicate(true)
	for k: Variant in choices:
		(d["sheet"]["choices"] as Dictionary)[str(k)] = choices[k]
	return d


func cp_of(d: Dictionary, id: String) -> Dictionary:
	for c: Variant in d.get("choices", []):
		if str((c as Dictionary).get("id", "")) == id:
			return c
	return {}


func blocked_of(cp: Dictionary, v: String) -> Dictionary:
	for b: Variant in cp.get("blocked", []):
		if str((b as Dictionary).get("value", "")) == v:
			return b
	return {}


func codes(d: Dictionary, sev: String = "error") -> Array:
	var out: Array = []
	for i: Variant in d.get("issues", []):
		if str((i as Dictionary).get("sev", "")) == sev:
			out.append(str(i["code"]))
	return out


func spell_row(d: Dictionary, ref: String) -> Dictionary:
	for s: Variant in d.get("spells", []):
		if str((s as Dictionary).get("ref", "")) == ref:
			return s
	return {}


func goto(w: WizardSteps, step_id: String) -> bool:
	var guard := 0
	while w.current() != step_id and guard < 40:
		guard += 1
		if not w.next():
			print("TEST FAIL: cannot leave '%s' towards '%s': %s" % [w.current(), step_id, w.step_errors()])
			failures += 1
			return false
	return w.current() == step_id


## Fills the open choices of a page with the first allowed values.
func fill(w: WizardSteps, step_id: String, f: Callable) -> void:
	for round_i in 3:
		var i := w.index_of(step_id)
		for cp: Dictionary in StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), w.step(step_id).values, f):
			var have := RuleEffects.chosen(CharCalc.sheet_of(w.doc_after(i)), str(cp["id"]))
			if have.size() >= int(cp["n"]):
				continue
			for x: Variant in cp.get("from", []):
				if have.size() < int(cp["n"]) and not have.has(x):
					have.append(x)
			w.set_step_value(step_id, "choice:" + str(cp["id"]), have)

# ================================================================ data

func test_data() -> void:
	var p24 := _json(PKG24)
	var p14 := _json(PKG14)
	eq(str(p24.get("version", "")), "1.1.0", "2024 package version")
	eq(str(p14.get("version", "")), "1.1.0", "2014 package version")
	eq(RulesSchema.FORMAT_VERSION, 2, "the app reads rules format 2")
	eq(int(p24.get("format_version", 0)), 2, "2024 package: format_version 2 (older apps refuse it)")
	eq(int(p14.get("format_version", 0)), 2, "2014 package: format_version 2 (older apps refuse it)")
	for p: Dictionary in [p24, p14]:
		eq(p["spells"]["eldritch-blast"]["damage"], {"dice": "1d10", "type": "force", "scale": "beams"}, "Eldritch Blast fires beams")
	eq(int(p24["spells"]["chill-touch"].get("range_ft", -1)), 0, "2024 Chill Touch: range Touch")
	eq(int(p24["spells"]["eldritch-blast"].get("range_ft", -1)), 120, "Eldritch Blast: 120 feet")
	for e: Variant in _json(INDEX).get("entries", []):
		if str((e as Dictionary).get("type", "")) == "rules_data":
			eq(str(e.get("version", "")), "1.1.0", "index version of %s" % e.get("id", ""))
			var file := PKG24 if str(e["id"]) == "dnd5e-2024" else PKG14
			eq(str(e.get("sha256", "")), FileAccess.get_sha256(file), "index sha256 of %s" % e["id"])
			eq(int(e.get("size", 0)), FileAccess.get_file_as_bytes(file).size(), "index size of %s" % e["id"])
	var f24: Dictionary = p24["features"]
	var inv: Array = p24["lists"].get("eldritch_invocations", [])
	var mm: Array = p24["lists"].get("metamagic_options", [])
	eq(inv.size(), 28, "2024: 28 Eldritch Invocation options")
	eq(mm.size(), 10, "2024: 10 Metamagic options")
	for o: Variant in inv + mm:
		var fd: Dictionary = f24.get(str(o), {})
		check(not fd.is_empty() and str(fd.get("kind", "")) == "option", "option feature %s" % o)
		var nm: Dictionary = fd.get("name", {})
		check(not str(nm.get("de", "")).is_empty() and not str(nm.get("en", "")).is_empty(), "%s has en/de names" % o)
		var note := {}
		for e2: Variant in fd.get("effects", []):
			if str((e2 as Dictionary).get("op", "")) == "note":
				note = e2["text"]
		check(not str(note.get("de", "")).is_empty() and str(note.get("de", "")) != str(note.get("en", "")), "%s has a German text" % o)
		eq(str(fd.get("option_of", "")), "eldritch-invocations" if str(o) in inv else "metamagic", "%s option_of" % o)
	eq(f24["eldritch-invocation-agonizing-blast"]["name"]["de"], "Quälender Strahl", "German name Agonizing Blast")
	eq(f24["pact-of-the-tome"]["name"]["de"], "Pakt des Buches", "German name Pact of the Tome (German package term)")
	check(bool(f24["eldritch-invocation-lessons-of-the-first-ones"].get("repeatable", false)), "Lessons of the First Ones is repeatable")
	eq(f24["eldritch-invocation-thirsting-blade"]["prereq"], {"level": 5, "feature": "pact-of-the-blade"}, "Thirsting Blade prerequisite")
	# choice points from the class columns
	var pts := {}
	for e3: Variant in f24["eldritch-invocations"]["effects"]:
		if str(e3.get("op", "")) == "choose":
			pts[int(e3["level"])] = int(e3["n"])
			eq(str(e3.get("group", "")), "warlock:invocations", "invocation point group")
			eq(str(e3.get("replace", "")), "level_up", "invocations may be replaced on a level-up")
			eq(str(e3.get("id", "")), "warlock:invocations:%d" % int(e3["level"]), "invocation point id")
	eq(pts, {1: 1, 2: 2, 5: 2, 7: 1, 9: 1, 12: 1, 15: 1, 18: 1}, "2024 invocations per level (column 1,3,5,6,7,8,9,10)")
	var mpts := {}
	for e4: Variant in f24["metamagic"]["effects"]:
		if str(e4.get("op", "")) == "choose":
			mpts[int(e4["level"])] = int(e4["n"])
	eq(mpts, {2: 2, 10: 2, 17: 2}, "2024 metamagic 2 at 2, +2 at 10, +2 at 17")
	eq(int(p24["classes"]["sorcerer"]["columns"]["metamagic"][16]), 6, "2024 sorcerer metamagic column")
	check(p24["lists"].has("all_cantrips") and p24["lists"].has("ritual_spells_1"), "2024 lists for Pact of the Tome")
	# 2014
	var f14: Dictionary = p14["features"]
	var n14 := 0
	for e5: Variant in f14["eldritch-invocations"]["effects"]:
		if str(e5.get("op", "")) == "choose":
			n14 += int(e5["n"])
			eq(str(e5.get("group", "")), "warlock:invocations", "2014 invocation group")
			eq(str(e5.get("replace", "")), "level_up", "2014 invocations may be replaced")
	eq(n14, 8, "2014: 8 invocations at level 18")
	for e6: Variant in f14["metamagic"]["effects"]:
		if str(e6.get("op", "")) == "choose":
			eq(str(e6.get("group", "")), "sorcerer:metamagic", "2014 metamagic group")
			check(not e6.has("replace"), "2014 metamagic cannot be replaced")
	var ag: Array = f14["eldritch-invocation-agonizing-blast"]["effects"]
	eq((ag[0] as Dictionary).get("spell_mod"), {"ref": "eldritch-blast", "damage": "@mod.cha"}, "2014 Agonizing Blast spell_mod")
	for e7: Variant in f14["eldritch-invocation-devils-sight"]["effects"]:
		check(str(e7.get("op", "")) == "note", "2014 Devil's Sight is a sense note only")

# ================================================================ schema

func test_schema() -> void:
	var p24 := _json(PKG24)
	eq(RulesSchema.check(p24), [] as Array[String], "2024 package passes the schema")
	eq(RulesSchema.check(_json(PKG14)), [] as Array[String], "2014 package passes the schema")
	check(not RulesSchema.prereq_errors({"level": 30}, "p", p24).is_empty(), "prereq level out of range")
	check(not RulesSchema.prereq_errors({"feature": "no-such-feature"}, "p", p24).is_empty(), "prereq unknown feature")
	check(not RulesSchema.prereq_errors({"cantrip": "fire"}, "p", p24).is_empty(), "prereq unknown cantrip filter")
	check(not RulesSchema.prereq_errors({"color": "red"}, "p", p24).is_empty(), "prereq unknown key")
	eq(RulesSchema.prereq_errors({"level": 5, "feature": "pact-of-the-blade", "cantrip": "attack"}, "p", p24), [] as Array[String], "valid prereq")
	check(not RulesSchema.spell_mod_errors({"ref": "no-such-spell", "damage": "@mod.cha"}, "p", p24).is_empty(), "spell_mod unknown spell")
	check(not RulesSchema.spell_mod_errors({"ref": "eldritch-blast", "damage": "@calc.x"}, "p", p24).is_empty(), "spell_mod damage must be a value spec")
	eq(RulesSchema.spell_mod_errors({"ref": "choice:x", "damage": "@mod.cha"}, "p", p24), [] as Array[String], "spell_mod with a choice ref")
	check(not RulesSchema.effect_errors({"op": "choose", "id": "x", "kind": "feature", "n": 1, "from": [], "replace": "always"}, "e", p24).is_empty(),
		"choose replace must be known")
	check(not RulesSchema.effect_errors({"op": "choose", "id": "x", "kind": "spell", "n": 1, "from": [], "known": "all"}, "e", p24).is_empty(),
		"choose known must be damage or attack")
	check(not RulesSchema.effect_errors({"op": "choose", "id": "x", "kind": "spell", "n": 1, "from": [], "grant": "no"}, "e", p24).is_empty(),
		"choose grant must be a bool")
	check(not RulesSchema.effect_errors({"op": "choose", "id": "x", "kind": "spell", "n": 1, "from": [], "range_min": "far"}, "e", p24).is_empty(),
		"choose range_min must be a number")
	var bad_range := p24.duplicate(true)
	bad_range["spells"]["fire-bolt"]["range_ft"] = -5
	check(RulesSchema.check(bad_range).any(func(e: String) -> bool: return e.contains("range_ft")), "spell range_ft must not be negative")
	var future := p24.duplicate(true)
	future["format_version"] = RulesSchema.FORMAT_VERSION + 1
	eq(RulesSchema.check(future), ["This rules package needs a newer Table Imp."] as Array[String], "a newer format is refused")

# ================================================================ engine 2024

func test_prereqs_2024() -> void:
	var doc := char_of(rs24, "warlock", 1)
	var d := CharCalc.derive(doc, rs24)
	var cp := cp_of(d, "warlock:invocations:1")
	check(not cp.is_empty(), "level 1: one invocation choice")
	eq(int(cp.get("n", 0)), 1, "level 1: n 1")
	check(cp_of(d, "warlock:invocations:2").is_empty(), "level 2 point not before level 2")
	var from: Array = cp.get("from", [])
	for ok: String in ["pact-of-the-blade", "pact-of-the-chain", "pact-of-the-tome", "eldritch-invocation-armor-of-shadows", "eldritch-invocation-eldritch-mind"]:
		check(ok in from, "level 1 offers %s" % ok)
	for no: String in ["eldritch-invocation-devils-sight", "eldritch-invocation-thirsting-blade", "eldritch-invocation-agonizing-blast"]:
		check(not no in from, "level 1 does not offer %s" % no)
	var b := blocked_of(cp, "eldritch-invocation-thirsting-blade")
	eq(str(b.get("reason", "")), "prereq", "Thirsting Blade blocked by its prerequisite")
	check(str(b.get("text", "")).contains("Warlock level 5") and str(b.get("text", "")).contains("Pact of the Blade"), "prereq text: %s" % b.get("text", ""))
	# strict: a blocked option is refused
	var r := CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:1", "values": ["eldritch-invocation-thirsting-blade"]})
	check(not bool(r["ok"]), "Thirsting Blade at level 1 is refused")
	check("option_prereq" in codes(CharCalc.derive(raw(doc, {"warlock:invocations:1": ["eldritch-invocation-thirsting-blade"]}), rs24)),
		"a state with Thirsting Blade at level 1 has an option_prereq error")
	# level 5 with Pact of the Blade: Thirsting Blade offered; the pact is not offered twice
	var doc5 := char_of(rs24, "warlock", 5)
	doc5 = _ok(CharBuild.set_choice(doc5, rs24, {"id": "warlock:invocations:1", "values": ["pact-of-the-blade"]}), "pact of the blade")
	var d5 := CharCalc.derive(doc5, rs24)
	check("eldritch-invocation-thirsting-blade" in (cp_of(d5, "warlock:invocations:5")["from"] as Array), "level 5 offers Thirsting Blade")
	check(not "pact-of-the-blade" in (cp_of(d5, "warlock:invocations:2")["from"] as Array), "a taken option is not offered again")
	eq(str(blocked_of(cp_of(d5, "warlock:invocations:2"), "pact-of-the-blade").get("reason", "")), "repeat", "taken elsewhere: repeat")
	doc5 = _ok(CharBuild.set_choice(doc5, rs24, {"id": "warlock:invocations:5", "values": ["eldritch-invocation-thirsting-blade", "eldritch-invocation-gaze-of-two-minds"]}),
		"thirsting blade at 5")
	# a prerequisite of another invocation cannot be swapped away
	var r2 := CharBuild.set_choice(doc5, rs24, {"id": "warlock:invocations:1", "values": ["pact-of-the-chain"]})
	check(not bool(r2["ok"]), "Pact of the Blade cannot be replaced while Thirsting Blade needs it")
	# the same option in two points
	var dup := CharCalc.derive(raw(doc5, {"warlock:invocations:2": ["pact-of-the-blade", "eldritch-invocation-eldritch-mind"]}), rs24)
	check("option_repeat" in codes(dup), "an option taken in two points: option_repeat (%s)" % [codes(dup)])
	check(not "option_repeat" in codes(CharCalc.derive(doc5, rs24)), "no repeat issue without a repeat")


func test_agonizing_2024() -> void:
	var doc := char_of(rs24, "warlock", 2, ["eldritch-blast", "prestidigitation"])
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:1", "values": ["eldritch-invocation-eldritch-mind"]}), "eldritch mind")
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:2",
		"values": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"]}), "agonizing blast")
	var d := CharCalc.derive(doc, rs24)
	var t := cp_of(d, "warlock:agonizing-blast")
	check(not t.is_empty(), "Agonizing Blast asks for its cantrip")
	eq(t.get("from", []), ["eldritch-blast"], "only known damaging warlock cantrips (not Prestidigitation)")
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:agonizing-blast", "values": ["eldritch-blast"]}), "agonizing target")
	d = CharCalc.derive(doc, rs24)
	eq(str(spell_row(d, "eldritch-blast").get("damage", "")), "1d10+2", "Eldritch Blast + CHA (15 → +2)")
	var atk := ""
	for a: Variant in d.get("attacks", []):
		if str((a as Dictionary).get("ref", "")) == "spell:eldritch-blast":
			atk = str(a["damage"])
	eq(atk, "1d10+2", "the attack row carries the bonus")
	check(str(spell_row(d, "eldritch-blast").get("state", "")) != "always", "the target pick does not grant the cantrip")
	check(not CharValidate.has_error(d["issues"]), "no errors: %s" % [codes(d)])
	eq(str(spell_row(d, "prestidigitation").get("damage", "")), "", "other cantrips unchanged")


func test_pending_cantrip_2024() -> void:
	# level 2 without cantrips: Agonizing Blast may be chosen (a damaging cantrip can still be learned)
	var doc := char_of(rs24, "warlock", 2)
	var d := CharCalc.derive(doc, rs24)
	check("eldritch-invocation-agonizing-blast" in (cp_of(d, "warlock:invocations:2")["from"] as Array), "open cantrip slots: Agonizing Blast allowed")
	# both cantrip slots taken by cantrips without damage: blocked
	var doc2 := char_of(rs24, "warlock", 2, ["prestidigitation", "mage-hand"])
	var d2 := CharCalc.derive(doc2, rs24)
	var b := blocked_of(cp_of(d2, "warlock:invocations:2"), "eldritch-invocation-agonizing-blast")
	eq(str(b.get("reason", "")), "prereq", "no damaging cantrip and no slot left: blocked")
	check(str(b.get("text", "")).contains("cantrip"), "reason names the cantrip: %s" % b.get("text", ""))
	var b2 := blocked_of(cp_of(d2, "warlock:invocations:2"), "eldritch-invocation-repelling-blast")
	eq(str(b2.get("reason", "")), "prereq", "Repelling Blast needs an attack cantrip")


func test_repeatable_2024() -> void:
	var doc := char_of(rs24, "warlock", 5)
	var d0 := raw(doc, {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-lessons-of-the-first-ones", "eldritch-invocation-armor-of-shadows"],
		"warlock:invocations:5": ["eldritch-invocation-lessons-of-the-first-ones", "eldritch-invocation-misty-visions"]})
	var d := CharCalc.derive(d0, rs24)
	check(not "option_repeat" in codes(d), "a repeatable option twice is fine")
	check(not cp_of(d, "warlock:lessons-of-the-first-ones").is_empty() and not cp_of(d, "warlock:lessons-of-the-first-ones:2").is_empty(),
		"each copy has its own feat choice")
	var d2 := raw(d0, {"warlock:lessons-of-the-first-ones": ["alert"], "warlock:lessons-of-the-first-ones:2": ["skilled"]})
	var dd := CharCalc.derive(d2, rs24)
	var refs: Array = (dd.get("feats", []) as Array).map(func(f: Dictionary) -> String: return str(f["ref"]))
	check("alert" in refs and "skilled" in refs, "both origin feats: %s" % [refs])
	var copies: Array = []
	for o: Variant in dd.get("options", []):
		if str((o as Dictionary).get("ref", "")) == "eldritch-invocation-lessons-of-the-first-ones":
			copies.append([int(o["copy"]), (o["sub"] as Array)[0]["values"]])
	eq(copies, [[1, ["alert"]], [2, ["skilled"]]], "derived options list both copies with their feats")
	# a non-repeatable option twice in one point is an error
	var bad := CharCalc.derive(raw(doc, {"warlock:invocations:2": ["eldritch-invocation-armor-of-shadows", "eldritch-invocation-armor-of-shadows"]}), rs24)
	check("choice_invalid" in codes(bad), "the same non-repeatable option twice in one point")


func test_effects_2024() -> void:
	var doc := char_of(rs24, "warlock", 5)
	var d := CharCalc.derive(raw(doc, {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-armor-of-shadows", "eldritch-invocation-devils-sight"],
		"warlock:invocations:5": ["eldritch-invocation-gift-of-the-depths", "eldritch-invocation-witch-sight"]}), rs24)
	var sit: Array = (d.get("situational", {}) as Dictionary).get("save.con", [])
	check(not sit.is_empty() and str(sit[0].get("adv", "")) == "adv", "Eldritch Mind: advantage on CON saves (Concentration)")
	eq(int(d["speed"]["swim"]), int(d["speed"]["walk"]), "Gift of the Depths: swim speed = speed")
	check(str(spell_row(d, "mage-armor").get("state", "")) == "always", "Armor of Shadows: Mage Armor always prepared")
	eq(Store.i(spell_row(d, "water-breathing").get("uses", 0)), 1, "Gift of the Depths: Water Breathing once")
	eq(int(d.get("darkvision_ft", 0)), 0, "Devil's Sight is no darkvision")
	check("option_prereq" in codes(d), "Witch Sight at level 5 is refused (level 15)")


func test_metamagic_2024() -> void:
	var d := CharCalc.derive(char_of(rs24, "sorcerer", 2), rs24)
	var cp := cp_of(d, "sorcerer:metamagic:2")
	eq(int(cp.get("n", 0)), 2, "sorcerer 2: two metamagic options")
	eq((cp.get("from", []) as Array).size(), 10, "all ten options offered")
	eq(str(cp.get("replace", "")), "level_up", "2024 metamagic may be replaced")
	var d10 := CharCalc.derive(char_of(rs24, "sorcerer", 10), rs24)
	eq(int(cp_of(d10, "sorcerer:metamagic:10").get("n", 0)), 2, "sorcerer 10: two more")
	eq(int(cp_of(d10, "sorcerer:metamagic:10").get("level", 0)), 10, "the level-10 point is gained at character level 10")


func test_2014() -> void:
	var doc := char_of(rs14, "warlock", 2, ["eldritch-blast", "mage-hand"])
	var d := CharCalc.derive(doc, rs14)
	var cp := cp_of(d, "warlock:invocations:2")
	eq(int(cp.get("n", 0)), 2, "2014 warlock 2: two invocations")
	check("eldritch-invocation-agonizing-blast" in (cp["from"] as Array), "2014: Agonizing Blast with Eldritch Blast known")
	check(not "eldritch-invocation-thirsting-blade" in (cp["from"] as Array), "2014: Thirsting Blade needs level 5 + Pact of the Blade")
	doc = _ok(CharBuild.set_choice(doc, rs14, {"id": "warlock:invocations:2",
		"values": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"]}), "2014 invocations")
	d = CharCalc.derive(doc, rs14)
	eq(str(spell_row(d, "eldritch-blast").get("damage", "")), "1d10+2", "2014 Agonizing Blast adds CHA")
	eq(int(d.get("darkvision_ft", 0)), 0, "2014 Devil's Sight no longer sets darkvision")
	# cantrips full without Eldritch Blast: Agonizing Blast blocked
	var d2 := CharCalc.derive(char_of(rs14, "warlock", 2, ["mage-hand", "prestidigitation"]), rs14)
	eq(str(blocked_of(cp_of(d2, "warlock:invocations:2"), "eldritch-invocation-agonizing-blast").get("reason", "")), "prereq",
		"2014: no Eldritch Blast and no cantrip slot left")
	var ds := CharCalc.derive(char_of(rs14, "sorcerer", 3), rs14)
	var mp := cp_of(ds, "sorcerer:metamagic:3")
	eq(int(mp.get("n", 0)), 2, "2014 sorcerer 3: two metamagic options")
	check(not mp.has("replace"), "2014 metamagic is not replaced")


func test_feature_rows() -> void:
	var d := CharCalc.derive(raw(char_of(rs24, "warlock", 5), {"warlock:invocations:1": ["pact-of-the-chain"]}), rs24)
	var row: Dictionary = {}
	for f: Variant in d.get("features", []):
		if str((f as Dictionary).get("id", "")) == "eldritch-invocations":
			row = f
	eq(row.get("choices", []), ["warlock:invocations:1", "warlock:invocations:2", "warlock:invocations:5"], "feature row lists every choice point reached")
	eq(str(row.get("choice", "")), "warlock:invocations:1", "first choice point kept as choice")
	var opt: Dictionary = (d.get("options", []) as Array)[0] if not (d.get("options", []) as Array).is_empty() else {}
	eq(str(opt.get("ref", "")), "pact-of-the-chain", "derived options")
	check(str(opt.get("text", "")).begins_with("You learn Find Familiar"), "option text in English: %s" % opt.get("text", ""))
	check(str(spell_row(d, "find-familiar").get("state", "")) == "always", "Pact of the Chain: Find Familiar")

# ================================================================ assistants

func saved(doc: Dictionary) -> SheetSession:
	Campaigns.save_character(doc)
	var s := SheetSession.open(str(doc["id"]))
	check(s != null, "session opens")
	return s


func test_level_up_replace() -> void:
	var doc := char_of(rs24, "warlock", 1, ["eldritch-blast", "prestidigitation"])
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:1", "values": ["pact-of-the-blade"]}), "pact of the blade")
	var s := saved(doc)
	var w := WizardLevel.make(s)
	w.set_step_value("hp", "hp_how", "avg")
	var st := w.step("features") as StepLevel
	var groups := st.replace_groups()
	eq(groups.size(), 1, "one replaceable option list")
	if groups.size() == 1:
		eq(str(groups[0]["group"]), "warlock:invocations", "the invocations")
		eq(groups[0]["chosen"], [["pact-of-the-blade", "warlock:invocations:1"]], "the chosen invocation")
		check(str(groups[0]["label"]) == "Eldritch Invocations", "labelled by the feature: %s" % groups[0]["label"])
	var cands := st.replace_candidates("warlock:invocations:1", "pact-of-the-blade")
	check("pact-of-the-chain" in cands and not "pact-of-the-blade" in cands, "replacement candidates")
	check("eldritch-invocation-devils-sight" in cands, "level-2 invocations can replace after the level")
	check(not "eldritch-invocation-thirsting-blade" in cands, "level-5 invocations cannot")
	w.set_step_value("features", "replace:warlock:invocations", {"id": "warlock:invocations:1", "old": "pact-of-the-blade", "new": ""})
	check(not w.step_errors("features").is_empty(), "a replacement without a new option blocks Next")
	w.set_step_value("features", "replace:warlock:invocations", {"id": "warlock:invocations:1", "old": "pact-of-the-blade", "new": "pact-of-the-chain"})
	w.set_step_value("features", "choice:warlock:invocations:2", ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"])
	w.set_step_value("features", "choice:warlock:agonizing-blast", ["eldritch-blast"])
	fill(w, "features", st.choice_filter())
	# the page: options with a missing prerequisite are greyed, the replacement controls are there
	w.cur = w.index_of("features")
	w.rebuild_now()
	var tb := w.find_child("Opt_eldritch-invocation-thirsting-blade", true, false) as BaseButton
	check(tb != null and tb.disabled, "Thirsting Blade greyed on the level-2 page")
	check(tb != null and tb.tooltip_text.contains("Prerequisite missing"), "with the reason as tooltip")
	var longest := 0
	for ln: String in (tb.tooltip_text if tb != null else "").split("\n"):
		longest = maxi(longest, ln.length())
	check(longest <= 72, "the tooltip is wrapped (longest line %d)" % longest)
	check(w.find_child("ReplaceOld_warlock_invocations", true, false) != null and w.find_child("ReplaceNew_warlock_invocations", true, false) != null,
		"replacement controls on the page")
	var errs := w.all_errors()
	eq(errs, {}, "level-up plan complete")
	var r := w.finish()
	check(bool(r.get("ok", false)), "level-up finishes: %s" % str(r.get("error", "")))
	var ch: Dictionary = CharCalc.sheet_of(s.doc).get("choices", {})
	eq(ch.get("warlock:invocations:1"), ["pact-of-the-chain"], "Pact of the Blade replaced by Pact of the Chain")
	eq(ch.get("warlock:invocations:2"), ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"], "two new invocations")
	eq(str(spell_row(s.derived, "eldritch-blast").get("damage", "")), "1d10+2", "Agonizing Blast on the sheet")
	w.free()
	s.close()


func test_creation_warlock() -> void:
	var w := WizardCreate.make({})
	w.set_step_value("rules", "name", "Hexe")
	w.set_step_value("rules", "rules", "dnd5e-2024")
	w.set_step_value("rules", "helper", true)
	w.set_step_value("rules", "level", 1)
	goto(w, "class")
	w.set_step_value("class", "class", "warlock")
	goto(w, "background")
	w.set_step_value("background", "ref", "acolyte")
	w.set_step_value("background", "asi", {"cha": 2, "wis": 1})
	fill(w, "background", (w.step("background") as StepBackground).mine)
	goto(w, "species")
	w.set_step_value("species", "ref", "dwarf")
	goto(w, "abilities")
	w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended("warlock"))
	if not goto(w, "options"):
		w.free()
		return
	var st := w.step("options") as StepChoices
	var i := w.index_of("options")
	var ids: Array = StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), st.values, st.filter).map(func(c: Dictionary) -> String: return str(c["id"]))
	check("warlock:invocations:1" in ids, "the creation assistant offers the level-1 invocation: %s" % [ids])
	w.set_step_value("options", "choice:warlock:invocations:1", ["pact-of-the-tome"])
	i = w.index_of("options")
	ids = StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), st.values, st.filter).map(func(c: Dictionary) -> String: return str(c["id"]))
	check("warlock:pact-of-the-tome:cantrips" in ids and "warlock:pact-of-the-tome:rituals" in ids, "Pact of the Tome asks for its spells: %s" % [ids])
	check(not w.step_errors("options").is_empty(), "the tome spells are still open")
	fill(w, "options", st.filter)
	eq(w.step_errors("options"), [] as Array[String], "options page complete")
	w.rebuild_now()
	check(w.find_child("Opt_pact-of-the-tome", true, false) != null, "the invocation check box is on the page")
	w.free()


func test_widget() -> void:
	var doc := char_of(rs24, "warlock", 2, ["eldritch-blast", "prestidigitation"])
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:1", "values": ["eldritch-invocation-eldritch-mind"]}), "eldritch mind")
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:2",
		"values": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"]}), "invocations")
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:agonizing-blast", "values": ["eldritch-blast"]}), "target")
	var s := saved(doc)
	var wd := SheetWidgets.make("features", {"w": "features"}, s, "edit")
	var all := PackedStringArray()
	for n: Node in wd.find_children("*", "Label", true, false):
		all.append((n as Label).text)
	var t := "\n".join(all)
	check(t.contains("Eldritch Mind") and t.contains("Agonizing Blast (Eldritch Blast)") and t.contains("Devil's Sight"),
		"the features widget lists every chosen invocation: %s" % t.left(300))
	check(wd.find_child("Option_eldritch-invocation-agonizing-blast", true, false) != null, "the option's text is shown")
	wd.free()
	s.close()


func test_german() -> void:
	I18n.setup("de")
	eq(rs24.name_of("feature", "eldritch-invocation-agonizing-blast"), "Quälender Strahl", "German option name")
	eq(rs24.name_of("feature", "metamagic-quickened-spell"), "Beschleunigter Zauber", "German metamagic name")
	var d := CharCalc.derive(raw(char_of(rs24, "warlock", 1), {"warlock:invocations:1": ["eldritch-invocation-armor-of-shadows"]}), rs24)
	var opt: Dictionary = (d.get("options", []) as Array)[0] if not (d.get("options", []) as Array).is_empty() else {}
	eq(str(opt.get("name", "")), "Schattenrüstung", "German option in the derive")
	check(str(opt.get("text", "")).begins_with("Du kannst Magierrüstung"), "German option text: %s" % opt.get("text", ""))
	var b := blocked_of(cp_of(d, "warlock:invocations:1"), "eldritch-invocation-thirsting-blade")
	check(str(b.get("text", "")).contains("Hexenmeister ab Stufe 5") and str(b.get("text", "")).contains("Pakt der Klinge"), "German prerequisite: %s" % b.get("text", ""))
	var bad := CharCalc.derive(raw(char_of(rs24, "warlock", 1), {"warlock:invocations:1": ["eldritch-invocation-thirsting-blade"]}), rs24)
	var msg := ""
	for i: Variant in bad.get("issues", []):
		if str((i as Dictionary).get("code", "")) == "option_prereq":
			msg = CharValidate.text(i)
	check(msg.begins_with("Durstige Klinge: Voraussetzung nicht erfüllt"), "German issue text: %s" % msg)
	I18n.setup("en")

# ================================================================ review fixes

func attack_row(d: Dictionary, ref: String) -> Dictionary:
	for a: Variant in d.get("attacks", []):
		if str((a as Dictionary).get("ref", "")) == "spell:" + ref:
			return a
	return {}


## Eldritch Blast fires 2/3/4 beams at character levels 5/11/17; each beam rolls 1d10 and Agonizing Blast adds CHA to each.
func test_beams() -> void:
	var doc := char_of(rs24, "warlock", 5, ["eldritch-blast", "prestidigitation"])
	doc = raw(doc, {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"],
		"warlock:agonizing-blast": ["eldritch-blast"]})
	var d := CharCalc.derive(doc, rs24)
	var row := spell_row(d, "eldritch-blast")
	eq(str(row.get("damage", "")), "1d10+2", "level 5: one beam rolls 1d10 + CHA (not 2d10+2)")
	eq(int(row.get("beams", 1)), 2, "level 5: two beams")
	eq(str(row.get("roll", "")), "1d10+2", "the roll is one beam's damage")
	var atk := attack_row(d, "eldritch-blast")
	eq(str(atk.get("damage", "")), "1d10+2", "attack row: one beam's damage")
	eq(int(atk.get("beams", 1)), 2, "attack row: two beams")
	for pair: Array in [[1, 1], [4, 1], [11, 3], [17, 4]]:
		var dl := CharCalc.derive(char_of(rs24, "warlock", int(pair[0]), ["eldritch-blast"]), rs24)
		var r := spell_row(dl, "eldritch-blast")
		eq([str(r.get("damage", "")), int(r.get("beams", 1))], ["1d10", int(pair[1])], "Eldritch Blast at level %d" % int(pair[0]))
	check(not spell_row(CharCalc.derive(char_of(rs24, "warlock", 1, ["eldritch-blast"]), rs24), "eldritch-blast").has("beams"),
		"one beam: no beams key")
	# other cantrips still scale their dice
	var ct := CharCalc.derive(char_of(rs24, "warlock", 5, ["chill-touch"]), rs24)
	eq(str(spell_row(ct, "chill-touch").get("damage", "")), "2d10", "Chill Touch still rolls more dice at level 5")
	# 2014: the same beams
	var d14 := CharCalc.derive(raw(char_of(rs14, "warlock", 5, ["eldritch-blast", "mage-hand"]),
		{"warlock:invocations:2": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"]}), rs14)
	eq([str(spell_row(d14, "eldritch-blast").get("damage", "")), int(spell_row(d14, "eldritch-blast").get("beams", 1))], ["1d10+2", 2],
		"2014 level 5: two beams of 1d10 + CHA")
	# the sheet shows the number of beams
	var s := saved(doc)
	var wd := SheetWidgets.make("attacks", {"w": "attacks"}, s, "edit")
	var all := PackedStringArray()
	for n: Node in wd.find_children("*", "Label", true, false):
		all.append((n as Label).text)
	check("\n".join(all).contains("2 beams"), "the attacks widget names the beams: %s" % "\n".join(all).left(300))
	wd.free()
	s.close()


## The copies of a repeatable option choose different values (SRD: each time a different cantrip / Origin feat).
func test_distinct_copies() -> void:
	var doc := raw(char_of(rs24, "warlock", 5, ["eldritch-blast", "chill-touch"]), {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"],
		"warlock:invocations:5": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-armor-of-shadows"],
		"warlock:agonizing-blast": ["eldritch-blast"]})
	var d := CharCalc.derive(doc, rs24)
	eq(cp_of(d, "warlock:agonizing-blast:2").get("from", []), ["chill-touch"], "copy 2 cannot pick the cantrip of copy 1")
	eq(cp_of(d, "warlock:agonizing-blast").get("from", []), ["chill-touch", "eldritch-blast"], "copy 1 keeps its own pick (copy 2 has none yet)")
	var r := CharBuild.set_choice(doc, rs24, {"id": "warlock:agonizing-blast:2", "values": ["eldritch-blast"]})
	check(not bool(r["ok"]), "the same cantrip for the second Agonizing Blast is refused")
	var both := CharCalc.derive(raw(doc, {"warlock:agonizing-blast:2": ["eldritch-blast"]}), rs24)
	check("choice_invalid" in codes(both), "a state with the same cantrip twice has an error (%s)" % [codes(both)])
	doc = _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:agonizing-blast:2", "values": ["chill-touch"]}), "second cantrip")
	d = CharCalc.derive(doc, rs24)
	eq(str(spell_row(d, "eldritch-blast").get("damage", "")), "1d10+2", "Eldritch Blast + CHA once per beam")
	eq(str(spell_row(d, "chill-touch").get("damage", "")), "2d10+2", "Chill Touch + CHA")
	check(not CharValidate.has_error(d["issues"]), "two different cantrips: no errors (%s)" % [codes(d)])
	# Lessons of the First Ones twice with the same feat
	var lessons := raw(char_of(rs24, "warlock", 5), {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-lessons-of-the-first-ones", "eldritch-invocation-armor-of-shadows"],
		"warlock:invocations:5": ["eldritch-invocation-lessons-of-the-first-ones", "eldritch-invocation-misty-visions"],
		"warlock:lessons-of-the-first-ones": ["skilled"], "warlock:lessons-of-the-first-ones:2": ["skilled"]})
	var dl := CharCalc.derive(lessons, rs24)
	check("choice_invalid" in codes(dl), "the same Origin feat twice through Lessons of the First Ones is an error")
	check(not "skilled" in (cp_of(dl, "warlock:lessons-of-the-first-ones:2").get("from", []) as Array), "copy 2 is not offered copy 1's feat")


## The own choices of a repeatable option follow their copy when an earlier copy is replaced.
func test_copy_carry() -> void:
	var doc := raw(char_of(rs24, "warlock", 5, ["eldritch-blast", "chill-touch"]), {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"],
		"warlock:invocations:5": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-armor-of-shadows"],
		"warlock:agonizing-blast": ["eldritch-blast"], "warlock:agonizing-blast:2": ["chill-touch"]})
	check(not CharValidate.has_error(CharCalc.derive(doc, rs24)["issues"]), "start state valid")
	# set_choice: the first Agonizing Blast becomes Misty Visions
	var d1 := _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:2",
		"values": ["eldritch-invocation-misty-visions", "eldritch-invocation-devils-sight"]}), "replace the first copy")
	var ch: Dictionary = CharCalc.sheet_of(d1).get("choices", {})
	eq(ch.get("warlock:agonizing-blast"), ["chill-touch"], "the remaining copy keeps its cantrip under its new number")
	check(not ch.has("warlock:agonizing-blast:2"), "the old number is dropped")
	var dd := CharCalc.derive(d1, rs24)
	eq(str(spell_row(dd, "eldritch-blast").get("damage", "")), "1d10", "Eldritch Blast lost the bonus with its copy")
	eq(str(spell_row(dd, "chill-touch").get("damage", "")), "2d10+2", "Chill Touch keeps its bonus")
	# a copy removed without a successor: its own choice is dropped
	var d2 := _ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:invocations:5",
		"values": ["eldritch-invocation-misty-visions", "eldritch-invocation-armor-of-shadows"]}), "replace the second copy")
	var ch2: Dictionary = CharCalc.sheet_of(d2).get("choices", {})
	eq([ch2.get("warlock:agonizing-blast"), ch2.has("warlock:agonizing-blast:2")], [["eldritch-blast"], false], "copy 1 unchanged, copy 2's pick dropped")
	# level-up: the same swap through add_level, undone with the level
	var r := CharBuild.run(doc, rs24, "add_level", {"class": "warlock", "hp_how": "avg",
		"choices": {"warlock:invocations:2": ["eldritch-invocation-misty-visions", "eldritch-invocation-devils-sight"]}})
	check(bool(r.get("ok", false)), "level 6 with the swap: %s" % str(r.get("error", "")))
	var d6: Dictionary = r["doc"]
	var ch6: Dictionary = CharCalc.sheet_of(d6).get("choices", {})
	eq([ch6.get("warlock:agonizing-blast"), ch6.has("warlock:agonizing-blast:2")], [["chill-touch"], false], "level-up: the cantrip follows its copy")
	var back := _ok(CharBuild.remove_last_level(d6, rs24), "remove level 6")
	var chb: Dictionary = CharCalc.sheet_of(back).get("choices", {})
	eq([chb.get("warlock:invocations:2"), chb.get("warlock:agonizing-blast"), chb.get("warlock:agonizing-blast:2")],
		[["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"], ["eldritch-blast"], ["chill-touch"]],
		"removing the level restores both copies and their cantrips")
	# the only copy swapped away while a new copy is taken with the same level: the new copy starts without a cantrip
	var six := raw(char_of(rs24, "warlock", 6, ["eldritch-blast", "chill-touch"]), {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-agonizing-blast", "eldritch-invocation-devils-sight"],
		"warlock:invocations:5": ["eldritch-invocation-armor-of-shadows", "eldritch-invocation-gaze-of-two-minds"],
		"warlock:agonizing-blast": ["eldritch-blast"]})
	var r7 := CharBuild.run(six, rs24, "add_level", {"class": "warlock", "hp_how": "avg",
		"choices": {"warlock:invocations:2": ["eldritch-invocation-misty-visions", "eldritch-invocation-devils-sight"],
			"warlock:invocations:7": ["eldritch-invocation-agonizing-blast"]}})
	check(bool(r7.get("ok", false)), "level 7: swap + new copy: %s" % str(r7.get("error", "")))
	check(not (CharCalc.sheet_of(r7["doc"]).get("choices", {}) as Dictionary).has("warlock:agonizing-blast"),
		"the new copy does not inherit the cantrip of the copy that was swapped away")
	var r7b := CharBuild.run(six, rs24, "add_level", {"class": "warlock", "hp_how": "avg",
		"choices": {"warlock:invocations:2": ["eldritch-invocation-misty-visions", "eldritch-invocation-devils-sight"],
			"warlock:invocations:7": ["eldritch-invocation-agonizing-blast"], "warlock:agonizing-blast": ["chill-touch"]}})
	eq(CharCalc.sheet_of(r7b["doc"]).get("choices", {}).get("warlock:agonizing-blast"), ["chill-touch"], "a cantrip chosen with the level is kept")


## Level-up replacement: no option already in the point, nothing that needs the replaced option, no option others need.
func test_replace_review() -> void:
	var base := raw(char_of(rs24, "warlock", 5, ["eldritch-blast", "prestidigitation"]), {"warlock:invocations:1": ["pact-of-the-blade"],
		"warlock:invocations:2": ["eldritch-invocation-devils-sight", "eldritch-invocation-misty-visions"],
		"warlock:invocations:5": ["eldritch-invocation-armor-of-shadows", "eldritch-invocation-eldritch-mind"]})
	check(not CharValidate.has_error(CharCalc.derive(base, rs24)["issues"]), "replace: start state valid")
	var s := saved(base)
	var w := WizardLevel.make(s)
	w.set_step_value("hp", "hp_how", "avg")
	var st := w.step("features") as StepLevel
	var c1 := st.replace_candidates("warlock:invocations:2", "eldritch-invocation-devils-sight")
	check(not "eldritch-invocation-misty-visions" in c1, "an option already in the point is not offered (%s)" % [c1])
	check("eldritch-invocation-thirsting-blade" in c1, "Thirsting Blade is offered while the pact stays")
	var c2 := st.replace_candidates("warlock:invocations:1", "pact-of-the-blade")
	check("pact-of-the-chain" in c2, "another pact can replace the pact")
	for no: String in ["eldritch-invocation-thirsting-blade", "eldritch-invocation-eldritch-smite", "pact-of-the-blade"]:
		check(not no in c2, "replacing Pact of the Blade does not offer %s" % no)
	var olds: Array = []
	for g: Dictionary in st.replace_groups():
		for pair: Array in g["chosen"]:
			olds.append(str(pair[0]))
	check("pact-of-the-blade" in olds, "nothing needs the pact yet: it can be replaced")
	w.free()
	s.close()
	# with Thirsting Blade the pact cannot be replaced
	var tb := raw(base, {"warlock:invocations:5": ["eldritch-invocation-thirsting-blade", "eldritch-invocation-eldritch-mind"]})
	var s2 := saved(tb)
	var w2 := WizardLevel.make(s2)
	w2.set_step_value("hp", "hp_how", "avg")
	var st2 := w2.step("features") as StepLevel
	var olds2: Array = []
	for g2: Dictionary in st2.replace_groups():
		for pair2: Array in g2["chosen"]:
			olds2.append(str(pair2[0]))
	check(not "pact-of-the-blade" in olds2, "Thirsting Blade needs the pact: not replaceable (%s)" % [olds2])
	check("eldritch-invocation-thirsting-blade" in olds2, "Thirsting Blade itself can be replaced")
	w2.free()
	s2.close()


## Eldritch Spear: a known damaging Warlock cantrip with a range of 10 feet or more.
func test_eldritch_spear_range() -> void:
	var doc := raw(char_of(rs24, "warlock", 2, ["eldritch-blast", "chill-touch"]), {"warlock:invocations:1": ["eldritch-invocation-eldritch-mind"],
		"warlock:invocations:2": ["eldritch-invocation-eldritch-spear", "eldritch-invocation-devils-sight"]})
	var d := CharCalc.derive(doc, rs24)
	eq(cp_of(d, "warlock:eldritch-spear").get("from", []), ["eldritch-blast"], "Chill Touch (Touch) is no Eldritch Spear target")
	check(not bool(CharBuild.set_choice(doc, rs24, {"id": "warlock:eldritch-spear", "values": ["chill-touch"]})["ok"]), "Chill Touch refused")
	_ok(CharBuild.set_choice(doc, rs24, {"id": "warlock:eldritch-spear", "values": ["eldritch-blast"]}), "Eldritch Blast accepted")
	eq(cp_of(d, "warlock:agonizing-blast").get("from", []), [], "no Agonizing Blast point without the invocation")
