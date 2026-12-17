extends Node
## Tests for sheets/wizard (design 5.7, 2.8, 3.2, 3.6; Q3): the creation and level-up assistants through their test API
## (set_step_value / next / back / finish / cancel / step_errors).
## - without a rules package: the install offer and free creation; the level-up shows the offer only;
## - 2024 Dwarf Fighter, Soldier: AC 16, HP 13, saves, languages, 18 GP in the campaign purse, membership + player;
##   option C → no class items and 155 GP + background gold; point buy over budget blocks Next; helper off allows 18/18/18;
## - 2014 Hill Dwarf Cleric (real 2014 package): +2 CON +1 WIS, domain at level 1, race before background;
## - 2024 High Elf wizard asks the lineage spell ability; ability rolls with visibility "gm";
## - start level 5: four level passes, subclass at 3, ASI at 4;
## - level-up: Grappler with STR 13 allowed / STR 12 DEX 12 refused; Wizard multiclass refused with INT 8, allowed with 13;
##   HP roll recorded; "Maximum" only with the house rule (and add_level max refused without it); Bard swap; Finish is ONE
##   undo step; Cancel leaves the character untouched.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_wizard_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"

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


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func _offline(_url: String, _opts: Dictionary) -> Dictionary:
	return {"ok": false, "code": 0, "body": PackedByteArray()}


func run() -> void:
	I18n.setup("en")
	OfficialPacks.fetch_override = _offline
	OfficialPacks.reset()
	await test_no_package()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	await test_dwarf_fighter()
	test_option_c()
	test_point_buy_blocks()
	test_helper_off_manual()
	test_cleric_2014()
	test_high_elf_wizard()
	test_ability_rolls()
	test_start_level_5()
	test_grappler()
	test_multiclass()
	test_hp_roll_and_undo()
	await test_hp_max_house_rule()
	test_bard_swap()
	test_cancel()
	test_first_level()
	await test_ui_pages()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("sheet_wizard_test: %d failure(s)" % failures)

# ================================================================ helpers

## Moves on with next() until the step is current. -> reached
func goto(w: WizardSteps, step_id: String) -> bool:
	var guard := 0
	while w.current() != step_id and guard < 40:
		guard += 1
		if not w.next():
			print("TEST FAIL: cannot leave '%s' towards '%s': %s" % [w.current(), step_id, w.step_errors()])
			failures += 1
			return false
	return w.current() == step_id


## Fills every open choice of a page with the first allowed values (data-independent).
func fill(w: WizardSteps, step_id: String, f: Callable) -> void:
	var i := w.index_of(step_id)
	for cp: Dictionary in StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), w.step(step_id).values, f):
		var have := RuleEffects.chosen(CharCalc.sheet_of(w.doc_after(i)), str(cp["id"]))
		for x: Variant in cp.get("from", []):
			if have.size() < int(cp["n"]) and not have.has(x):
				have.append(x)
		w.set_step_value(step_id, "choice:" + str(cp["id"]), have)


## Builds every page up to the current one (catches script errors in the page code); ends on the current page.
func build_all(w: WizardSteps) -> void:
	var here := w.current()
	for sid: String in w.step_ids():
		if w.index_of(sid) > w.index_of(here):
			break
		w.cur = w.index_of(sid)
		w.rebuild_now()
		check(w.find_children("Page", "", true, false).size() == 1, "page %s built" % sid)
	eq(w.current(), here, "back on the page %s" % here)


func campaign(campaign_name: String, rules_on: Dictionary = {}) -> String:
	var c := Campaigns.create_campaign(campaign_name)
	if not rules_on.is_empty():
		c["settings"]["rules"] = {"on": rules_on, "own": []}
	Campaigns.save_campaign(c)
	return str(c["id"])


func player(player_name: String) -> String:
	var p := Model.player(player_name)
	Campaigns.save_player(p)
	return str(p["id"])


## Steps 1–4 of a 2024 character (rules, class, background, species).
func start_2024(w: WizardCreate, char_name: String, cls: String, bg: String, bg_asi: Dictionary, sp: String, helper: bool = true, level: int = 1) -> void:
	w.set_step_value("rules", "name", char_name)
	w.set_step_value("rules", "rules", "dnd5e-2024")
	w.set_step_value("rules", "helper", helper)
	w.set_step_value("rules", "level", level)
	goto(w, "class")
	w.set_step_value("class", "class", cls)
	goto(w, "background")
	w.set_step_value("background", "ref", bg)
	if not bg_asi.is_empty():
		w.set_step_value("background", "asi", bg_asi)
	if bg == "soldier":
		w.set_step_value("background", "choice:background:soldier:tool", ["gaming-set-dice"])
	fill(w, "background", (w.step("background") as StepBackground).mine)
	goto(w, "species")
	w.set_step_value("species", "ref", sp)


## Fighter options + languages (2024).
func fighter_options(w: WizardCreate) -> void:
	goto(w, "options")
	w.set_step_value("options", "choice:fighter:skills", ["athletics", "perception"])
	w.set_step_value("options", "choice:fighter:fighting-style", ["great-weapon-fighting"])
	w.set_step_value("options", "choice:fighter:mastery", ["greatsword", "flail", "javelin"])
	goto(w, "languages")
	w.set_step_value("languages", "choice:languages:start", ["dwarvish", "elvish"])


## A 2024 Dwarf Fighter (Soldier) up to the equipment page.
func dwarf_fighter(w: WizardCreate, char_name: String) -> void:
	start_2024(w, char_name, "fighter", "soldier", {"str": 2, "con": 1}, "dwarf")
	goto(w, "abilities")
	eq(w.step("abilities").call("method"), "standard", "abilities default to the standard array")
	w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended("fighter"))
	fighter_options(w)
	goto(w, "equipment")


func purse_cp(ch: Dictionary, cid: String) -> float:
	var all: Dictionary = ch.get("purses", {}) if ch.get("purses") is Dictionary else {}
	return CampaignMoney.worth(CampaignMoney.coins(cid), all.get(cid, {}) if all.get(cid) is Dictionary else {})


func item_refs(ch: Dictionary) -> Array:
	var out: Array = []
	for it: Variant in CharCalc.sheet_of(ch).get("items", []):
		out.append(str((it as Dictionary).get("ref", "")))
	return out


## A saved character built with CharBuild (helper on), its session.
func saved(doc: Dictionary) -> SheetSession:
	Campaigns.save_character(doc)
	var s := SheetSession.open(str(doc["id"]))
	check(s != null, "session opens for " + str(doc.get("name", "")))
	return s


func build(rs: RuleSet, char_name: String, base: Dictionary, levels: Array, method: String = "point_buy") -> Dictionary:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	var r := CharBuild.set_abilities(doc, rs, {"method": method, "base": base})
	check(bool(r["ok"]), "set_abilities %s: %s" % [char_name, r["error"]])
	doc = r["doc"]
	for c: Variant in levels:
		var r2 := CharBuild.add_level(doc, rs, {"class": str(c), "hp_how": "avg"})
		check(bool(r2["ok"]), "add_level %s %s: %s" % [char_name, c, r2["error"]])
		doc = r2["doc"]
	return doc

# ================================================================ tests

func test_no_package() -> void:
	check(not RuleSets.is_installed("dnd5e-2024"), "no rules package installed yet")
	var cid := campaign("No package")
	var w := WizardCreate.make({"campaign_id": cid})
	add_child(w)
	w.rebuild_now()
	await frames()
	check(not w.find_children("SheetRulesOffer", "", true, false).is_empty(), "the rules step shows the install offer")
	check(not w.step_errors("rules").is_empty(), "without the package (and not free) Next is blocked")
	w.set_step_value("rules", "name", "Freya")
	w.set_step_value("rules", "free", true)
	eq(w.step_errors("rules"), [], "free creation: the rules step is complete")
	check(w.rules() == null, "free creation has no rule set")
	check(not "class" in w.step_ids() and "details" in w.step_ids() and "summary" in w.step_ids(), "free: only details and summary follow")
	check(Campaigns.get_character(w.char_id).is_empty(), "nothing is saved before Finish")
	var r := w.finish()
	check(bool(r.get("ok", false)), "free creation finishes: %s" % str(r.get("error", "")))
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	eq(str(ch.get("name", "")), "Freya", "free character saved")
	eq(bool(CharCalc.sheet_of(ch).get("helper", true)), false, "free character: helper off")
	check(str(Campaigns.get_campaign(cid).get("character_ids", [])).contains(w.char_id), "free character joins the campaign")
	w.queue_free()
	# level-up without the package: the offer only
	var s := SheetSession.open(w.char_id)
	var doc := s.doc
	(doc["sheet"] as Dictionary)["rules"] = "dnd5e-2024"
	var wl := WizardLevel.make(s)
	eq(wl.step_ids(), ["offer"], "level-up without the package shows the offer only")
	check(not wl.step_errors().is_empty() and not bool(wl.finish().get("ok", true)), "level-up without the package cannot finish")
	add_child(wl)
	wl.rebuild_now()
	await frames()
	check(not wl.find_children("SheetRulesOffer", "", true, false).is_empty(), "level-up shows SheetRulesOffer")
	wl.queue_free()


func test_dwarf_fighter() -> void:
	var cid := campaign("Fighters")
	var pid := player("Anna")
	var w := WizardCreate.make({"campaign_id": cid, "player_id": pid})
	add_child(w)
	dwarf_fighter(w, "Brom")
	w.set_step_value("equipment", "class", {"option": "A"})
	w.set_step_value("equipment", "background", {"option": "A"})
	eq(w.step_errors("equipment"), [], "equipment complete")
	goto(w, "summary")
	build_all(w)
	await frames()
	check(not w.find_children("W_combat_strip", "", true, false).is_empty(), "summary shows the combat strip widget (preview)")
	check(Campaigns.get_character(w.char_id).is_empty(), "nothing saved before Finish")
	var done: Array = []
	w.finished.connect(func(r: Dictionary) -> void: done.append(r))
	var r := w.finish()
	check(bool(r.get("ok", false)), "finish ok: %s" % str(r.get("error", "")))
	eq(done.size(), 1, "finished signal once")
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	eq(Store.i(ch.get("ac")), 16, "AC 16 (chain mail, no shield)")
	eq(Store.i(ch.get("hp_max")), 13, "HP max 13 (10 + CON 2 + Dwarven Toughness 1)")
	eq(Store.i(ch.get("hp")), 13, "HP = max")
	var saves: Array = ch.get("save_proficiencies", [])
	saves.sort()
	eq(saves, ["con", "str"], "saves STR / CON")
	var langs := str(ch.get("languages", ""))
	eq(langs.split(",").size(), 3, "Common + 2 languages (%s)" % langs)
	check(langs.contains("Common") or langs.contains("Gemeinsprache"), "Common is one of them")
	eq(purse_cp(ch, cid), 1800.0, "18 GP in the campaign purse (4 + 14)")
	check(item_refs(ch).has("item:chain-mail") and not item_refs(ch).has("item:shield"), "chain mail, no shield")
	eq(str(ch.get("player_id", "")), pid, "player set")
	check((Campaigns.get_campaign(cid).get("character_ids", []) as Array).has(w.char_id), "campaign membership")
	var d := CharCalc.derive(ch, rs24)
	var skills: Array = []
	for k: String in ["athletics", "perception"]:
		if int(((d["skills"] as Dictionary)[k] as Dictionary)["prof"]) >= 1:
			skills.append(k)
	eq(skills, ["athletics", "perception"], "chosen skills proficient")
	eq(int((d["abilities"]["str"] as Dictionary)["score"]), 17, "STR 15 + 2 (Soldier)")
	check(not CharValidate.has_error(d["issues"]), "the new character has no rule errors")
	w.queue_free()


func test_option_c() -> void:
	var cid := campaign("Option C")
	var w := WizardCreate.make({"campaign_id": cid})
	dwarf_fighter(w, "Cora")
	w.set_step_value("equipment", "class", {"option": "C"})
	w.set_step_value("equipment", "background", {"option": "A"})
	var r := w.finish()
	check(bool(r.get("ok", false)), "option C finishes: %s" % str(r.get("error", "")))
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	check(not item_refs(ch).has("item:chain-mail") and not item_refs(ch).has("item:greatsword"), "option C: no class items")
	eq(purse_cp(ch, cid), (155 + 14) * 100.0, "155 GP + 14 GP background gold")
	w.free()
	var w2 := WizardCreate.make({"campaign_id": cid})
	dwarf_fighter(w2, "Cid")
	w2.set_step_value("equipment", "class", {"option": "C"})
	w2.set_step_value("equipment", "background", {"option": "B"})
	check(bool(w2.finish().get("ok", false)), "C + B finishes")
	var ch2: Dictionary = Campaigns.get_character(w2.char_id)
	eq(item_refs(ch2), [], "C + B: no items at all")
	eq(purse_cp(ch2, cid), 20500.0, "155 + 50 GP")
	w2.free()


func test_point_buy_blocks() -> void:
	var w := WizardCreate.make({})
	start_2024(w, "Pia", "fighter", "soldier", {"str": 2, "con": 1}, "dwarf")
	goto(w, "abilities")
	w.set_step_value("abilities", "method", "point_buy")
	eq(w.step_errors(), [], "point buy all 8 is fine")
	w.set_step_value("abilities", "base", {"str": 15, "dex": 15, "con": 15, "int": 10, "wis": 8, "cha": 8})
	check(not w.step_errors().is_empty(), "point buy over budget (29) has an error")
	check(not w.next(), "point buy over budget blocks Next")
	eq(w.current(), "abilities", "still on the abilities page")
	w.set_step_value("abilities", "base", {"str": 15, "dex": 14, "con": 13, "int": 10, "wis": 10, "cha": 8})
	eq(w.step_errors(), [], "27 points are fine: %s" % [w.step_errors()])
	check(w.next(), "Next works again")
	eq(w.current(), "options", "on the class options page")
	check(w.back() and w.current() == "abilities", "Back returns to the abilities page")
	w.free()


func test_helper_off_manual() -> void:
	var w := WizardCreate.make({})
	w.set_step_value("rules", "name", "Hulk")
	w.set_step_value("rules", "helper", false)
	goto(w, "class")
	w.set_step_value("class", "class", "fighter")
	goto(w, "abilities")
	w.set_step_value("abilities", "method", "manual")
	w.set_step_value("abilities", "base", {"str": 18, "dex": 18, "con": 18, "int": 18, "wis": 18, "cha": 18})
	eq(w.step_errors(), [], "helper off: manual 18/18/18 has no error")
	var r := w.finish()
	check(bool(r.get("ok", false)), "helper off finishes without background / species: %s" % str(r.get("error", "")))
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	eq(Store.i((ch.get("abilities", {}) as Dictionary).get("str")), 18, "STR 18 kept")
	eq(bool(CharCalc.sheet_of(ch).get("helper", true)), false, "helper stays off")
	w.free()
	# the same with the helper on is refused
	var w2 := WizardCreate.make({})
	start_2024(w2, "Stricty", "fighter", "soldier", {"str": 2, "con": 1}, "dwarf")
	goto(w2, "abilities")
	w2.set_step_value("abilities", "method", "manual")
	w2.set_step_value("abilities", "base", {"str": 18, "dex": 18, "con": 18, "int": 18, "wis": 18, "cha": 18})
	check(not w2.step_errors().is_empty(), "helper on: manual scores refused")
	w2.free()


func test_cleric_2014() -> void:
	var w := WizardCreate.make({})
	w.set_step_value("rules", "name", "Thorin")
	w.set_step_value("rules", "rules", "dnd5e-2014")
	check(w.index_of("species") < w.index_of("background"), "2014: race before background")
	eq(w.step("species").title(), I18n.t("Race"), "2014 page title Race")
	goto(w, "class")
	w.set_step_value("class", "class", "cleric")
	check(not w.step_errors().is_empty(), "2014 cleric: the domain is asked at level 1")
	w.set_step_value("class", "subclass", "life-domain")
	eq(w.step_errors(), [], "domain chosen")
	goto(w, "species")
	w.set_step_value("species", "ref", "dwarf")
	check(not w.step_errors().is_empty(), "subrace still to choose")
	w.set_step_value("species", "lineage", "hill-dwarf")
	w.set_step_value("species", "choice:species:dwarf:tools", ["smiths-tools"])
	eq(w.step_errors(), [], "race complete")
	goto(w, "background")
	w.set_step_value("background", "ref", "acolyte")
	w.set_step_value("background", "choice:background:acolyte:languages", ["elvish", "giant"])
	eq(w.step_errors(), [], "acolyte complete")
	goto(w, "abilities")
	w.set_step_value("abilities", "base", {"str": 14, "dex": 8, "con": 13, "int": 10, "wis": 15, "cha": 12})
	eq(w.step_errors(), [], "standard array")
	goto(w, "options")
	w.set_step_value("options", "choice:cleric:skills", ["insight", "medicine"])
	goto(w, "equipment")
	w.set_step_value("equipment", "pick:class:holy-symbol", "amulet")
	w.set_step_value("equipment", "pick:background:holy-symbol", "amulet")
	var errs := w.step_errors()
	if not errs.is_empty():
		# the pick ids/lists depend on the data: take the first value of every open pick
		var st := w.step("equipment") as StepEquipment
		var before := w.doc_before(w.index_of("equipment"))
		for scope: String in ["class", "background"]:
			var e := st.class_equip(before) if scope == "class" else st.bg_equip(before)
			for p: Dictionary in st.pick_entries(scope, e):
				var vals := rs14.list_values(p["from"])
				w.set_step_value("equipment", "pick:" + str(p["key"]).trim_prefix("equip:"), str(vals[0]) if int(p["n"]) == 1 else vals.slice(0, int(p["n"])))
	eq(w.step_errors(), [], "2014 equipment complete")
	goto(w, "summary")
	build_all(w)
	var r := w.finish()
	check(bool(r.get("ok", false)), "2014 cleric finishes: %s" % str(r.get("error", "")))
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	var d := CharCalc.derive(ch, rs14)
	eq(int((d["abilities"]["con"] as Dictionary)["score"]), 15, "CON 13 + 2 (dwarf)")
	eq(int((d["abilities"]["wis"] as Dictionary)["score"]), 16, "WIS 15 + 1 (hill dwarf)")
	eq(str((CharCalc.sheet_of(ch).get("subclasses", {}) as Dictionary).get("cleric", "")), "life-domain", "domain at level 1")
	check(not item_refs(ch).is_empty(), "2014 starting equipment added")
	w.free()


func test_high_elf_wizard() -> void:
	var w := WizardCreate.make({})
	start_2024(w, "Elandra", "wizard", "sage", {"int": 2, "con": 1}, "elf")
	w.set_step_value("species", "lineage", "high-elf")
	w.set_step_value("species", "choice:species:elf:keen-senses", ["perception"])
	var errs := w.step_errors("species")
	check(not errs.is_empty() and str(errs).contains(I18n.t("Ability")), "the lineage spell ability is asked: %s" % [errs])
	var forms := StepChoices.relevant(w, w.doc_before(w.index_of("species")), w.doc_after(w.index_of("species")), w.step("species").values,
		(w.step("species") as StepSpecies).mine)
	check(forms.any(func(cp: Dictionary) -> bool: return str(cp["id"]) == "species:elf:spell-ability"), "spell-ability choice on the species page")
	w.set_step_value("species", "choice:species:elf:spell-ability", ["int"])
	eq(w.step_errors("species"), [], "species complete with the spell ability")
	w.free()


func test_ability_rolls() -> void:
	var w := WizardCreate.make({})
	start_2024(w, "Rolf", "fighter", "soldier", {"str": 2, "con": 1}, "dwarf")
	goto(w, "abilities")
	var n0 := DiceTray.hub().history.size()
	var rolls := (w.step("abilities") as StepAbilities).roll_dice()
	eq(rolls.size(), 6, "six rolls")
	var hist := DiceTray.hub().history
	eq(hist.size() - n0, 6, "six rolls recorded in the roll history")
	for i in range(maxi(0, hist.size() - 6), hist.size()):
		eq(str(hist[i].get("visibility", "")), "gm", "ability roll visibility gm (never on the TV)")
		eq(str(hist[i].get("kind", "")), "ability_roll", "ability roll kind")
	eq(w.step_errors(), [], "rolled scores assigned once each")
	var b := (w.step("abilities") as StepAbilities).base(w.doc_before(w.index_of("abilities")))
	var dex_v := int(b["dex"])
	w.set_step_value("abilities", "score:str", dex_v)
	eq(w.step_errors(), [], "re-assigning a roll swaps the two scores")
	w.free()


func test_start_level_5() -> void:
	var w := WizardCreate.make({})
	start_2024(w, "Fünf", "fighter", "soldier", {"str": 2, "con": 1}, "dwarf", true, 5)
	goto(w, "abilities")
	w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended("fighter"))
	fighter_options(w)
	var ids := w.step_ids()
	check(ids.has("level:2") and ids.has("level:5") and not ids.has("level:6"), "four level passes 2..5: %s" % [ids])
	goto(w, "level:2")
	eq(w.step_errors(), [], "level 2: nothing to choose (HP average)")
	goto(w, "level:3")
	check(str(w.step_errors()).contains(I18n.t("Choose a subclass.")), "level 3 asks the subclass")
	w.set_step_value("level:3", "subclass", "champion")
	eq(w.step_errors(), [], "subclass chosen: %s" % [w.step_errors()])
	goto(w, "level:4")
	var e4 := w.step_errors()
	check(str(e4).contains(I18n.t("Increase one ability by 2 or two abilities by 1.")), "level 4 asks the ASI: %s" % [e4])
	w.set_step_value("level:4", "asi", {"str": 2})
	for cp: Dictionary in StepChoices.relevant(w, w.doc_before(w.index_of("level:4")), w.doc_after(w.index_of("level:4")),
			w.step("level:4").values, (w.step("level:4") as StepLevel).choice_filter()):
		if str(cp["kind"]) == "mastery":
			var have := RuleEffects.chosen(CharCalc.sheet_of(w.doc_before(w.index_of("level:4"))), str(cp["id"]))
			var more: Array = (cp["from"] as Array).filter(func(x: Variant) -> bool: return not have.has(x))
			w.set_step_value("level:4", "choice:" + str(cp["id"]), have + [more[0]])
	eq(w.step_errors(), [], "level 4 complete: %s" % [w.step_errors()])
	goto(w, "level:5")
	eq(w.step_errors(), [], "level 5 complete")
	goto(w, "equipment")
	w.set_step_value("equipment", "class", {"option": "A"})
	w.set_step_value("equipment", "background", {"option": "A"})
	goto(w, "summary")
	build_all(w)
	var r := w.finish()
	check(bool(r.get("ok", false)), "level 5 finishes: %s" % str(r.get("error", "")))
	var ch: Dictionary = Campaigns.get_character(w.char_id)
	var lv: Array = CharCalc.sheet_of(ch).get("levels", [])
	eq(lv.size(), 5, "five levels")
	eq(Store.i(ch.get("level")), 5, "flat level 5")
	eq(str((lv[1] as Dictionary).get("hp_how", "")), "avg", "HP average in batch mode")
	eq(Store.i(ch.get("hp_max")), 13 + 4 * 9, "HP 13 + 4 × (6 + 2 + 1)")
	eq(str((CharCalc.sheet_of(ch).get("subclasses", {}) as Dictionary).get("fighter", "")), "champion", "champion at 3")
	eq(Store.i((ch["abilities"] as Dictionary)["str"]), 19, "STR 17 + 2 (ASI at 4)")
	w.free()


func test_grappler() -> void:
	for pair: Array in [[12, 12, false], [13, 12, true]]:
		var base := {"str": int(pair[0]), "dex": int(pair[1]), "con": 15, "int": 8, "wis": 10, "cha": 8}
		var s := saved(build(rs24, "Grip%d" % int(pair[0]), base, ["fighter", "fighter", "fighter"]))
		var w := WizardLevel.make(s)
		w.set_step_value("class", "class", "fighter")
		check(w.step_ids().has("asi"), "fighter 4 has the ASI page")
		var opts := (w.step("asi") as StepLevel).feat_options()
		eq(bool((opts.get("grappler", {}) as Dictionary).get("ok", false)), bool(pair[2]), "Grappler offered ok=%s with STR %d DEX %d" % [pair[2], pair[0], pair[1]])
		check(bool((opts.get("alert", {"ok": true}) as Dictionary).get("ok", false)) or not opts.has("alert"), "feats without prerequisite are allowed")
		w.set_step_value("asi", "mode", "feat")
		w.set_step_value("asi", "feat", "grappler")
		w.cur = w.index_of("asi")
		w.rebuild_now()
		check(not w.find_children("Feat_grappler", "", true, false).is_empty(), "the feat list shows Grappler")
		var errs := w.step_errors("asi")
		if bool(pair[2]):
			var only_choice := errs.all(func(e: String) -> bool: return e.begins_with(I18n.t("Choose %d: %s").get_slice("%", 0)))
			check(only_choice, "Grappler allowed with STR 13 (only its own choice left): %s" % [errs])
		else:
			check(str(errs).contains("Grappler") or str(errs).contains(I18n.t("Strength")), "Grappler refused with STR 12 / DEX 12: %s" % [errs])
		w.free()
		s.close()


func test_multiclass() -> void:
	for intel: int in [8, 13]:
		var base := {"str": 15, "dex": 13, "con": 14, "int": 8, "wis": 12, "cha": 10} if intel < 13 \
			else {"str": 15, "dex": 10, "con": 14, "int": 13, "wis": 12, "cha": 8}
		var s := saved(build(rs24, "Multi%d" % intel, base, ["fighter"], "standard"))
		var w := WizardLevel.make(s)
		w.set_step_value("class", "class", "wizard")
		var ok := bool((w.step("class") as StepLevel).class_info("wizard")["ok"])
		eq(ok, intel >= 13, "wizard multiclass info with INT %d" % intel)
		if intel < 13:
			check(not w.step_errors("class").is_empty(), "INT 8: the wizard level is refused (strict)")
			check(not w.next(), "INT 8: Next blocked")
		else:
			eq(w.step_errors("class"), [], "INT 13: the wizard level is allowed")
		w.free()
		s.close()


func test_hp_roll_and_undo() -> void:
	var base := {"str": 15, "dex": 13, "con": 14, "int": 8, "wis": 10, "cha": 8}
	var s := saved(build(rs24, "Roller", base, ["fighter"]))
	check(not s.can_undo(), "fresh session: no undo")
	var before_hp := Store.i(s.doc.get("hp_max"))
	var w := WizardLevel.make(s)
	goto(w, "hp")
	w.set_step_value("hp", "hp_how", "roll")
	check(not w.step_errors().is_empty(), "roll without a value is incomplete")
	var n0 := DiceTray.hub().history.size()
	var v := (w.step("hp") as StepLevel).roll_hp()
	check(v >= 1 and v <= 10, "rolled 1..10")
	eq(DiceTray.hub().history.size(), n0 + 1, "the HP roll is in the roll history")
	eq(str(DiceTray.hub().history[-1].get("kind", "")), "hit_points", "HP roll kind")
	eq(w.step_errors(), [], "rolled HP complete")
	check(Store.i(s.doc.get("hp_max")) == before_hp, "nothing changes before Finish")
	var r := w.finish()
	check(bool(r.get("ok", false)), "level-up finishes: %s" % str(r.get("error", "")))
	var lv: Array = CharCalc.sheet_of(s.doc).get("levels", [])
	eq(lv.size(), 2, "level 2")
	eq(str((lv[-1] as Dictionary).get("hp_how", "")), "roll", "hp_how roll recorded")
	eq(Store.i((lv[-1] as Dictionary).get("hp", 0)), v, "rolled HP recorded")
	eq(Store.i(s.doc.get("hp_max")), before_hp + v + 2, "HP max grows by roll + CON")
	check(s.can_undo(), "Finish made an undo step")
	check(s.undo(), "undo")
	eq((CharCalc.sheet_of(s.doc).get("levels", []) as Array).size(), 1, "undo removes the level")
	check(not s.can_undo(), "Finish was ONE undo step")
	eq(Store.i(s.doc.get("hp_max")), before_hp, "HP max back")
	w.free()
	s.close()


func test_hp_max_house_rule() -> void:
	var base := {"str": 15, "dex": 13, "con": 14, "int": 8, "wis": 10, "cha": 8}
	var doc := build(rs24, "Maxi", base, ["fighter"])
	var s := saved(doc)
	var w := WizardLevel.make(s)
	check(not (w.step("hp") as StepLevel).hp_options().has("max"), "no 'Maximum' without the house rule")
	add_child(w)
	goto(w, "hp")
	w.rebuild_now()
	await frames()
	check(w.find_children("Hp_max", "", true, false).is_empty(), "no Maximum chip without the house rule")
	check(not w.find_children("Hp_avg", "", true, false).is_empty(), "Average chip shown")
	w.set_step_value("hp", "hp_how", "max")
	check(not w.step_errors("hp").is_empty(), "'max' refused without the house rule")
	var r := CharBuild.add_level(s.doc, rs24, {"class": "fighter", "hp_how": "max", "house": {}})
	check(not bool(r["ok"]), "add_level with max refused without hp_max_level")
	w.queue_free()
	s.close()
	var cid := campaign("Generous", {"hp_max_level": true})
	var c: Dictionary = Campaigns.get_campaign(cid)
	PeopleUtil.set_membership(c, str(doc["id"]), true)
	Campaigns.save_campaign(c)
	var s2 := SheetSession.open(str(doc["id"]))
	check(bool(s2.house().get("hp_max", false)), "the session sees the house rule")
	var w2 := WizardLevel.make(s2)
	check((w2.step("hp") as StepLevel).hp_options().has("max"), "'Maximum' offered with the house rule")
	add_child(w2)
	goto(w2, "hp")
	w2.set_step_value("hp", "hp_how", "max")
	w2.rebuild_now()
	await frames()
	check(not w2.find_children("Hp_max", "", true, false).is_empty(), "Maximum chip with the house rule")
	eq(w2.step_errors(), [], "'max' allowed with the house rule")
	var r2 := w2.finish()
	check(bool(r2.get("ok", false)), "level-up with max finishes: %s" % str(r2.get("error", "")))
	var lv: Array = CharCalc.sheet_of(s2.doc).get("levels", [])
	eq(str((lv[-1] as Dictionary).get("hp_how", "")), "max", "hp_how max")
	eq(Store.i((lv[-1] as Dictionary).get("hp", 0)), 10, "max of d10")
	s2.close()


func test_bard_swap() -> void:
	var base := {"str": 8, "dex": 14, "con": 13, "int": 10, "wis": 12, "cha": 15}
	var doc := build(rs24, "Barde", base, ["bard"], "standard")
	# Expertise (level 2) needs trained skills: the bard's three skill picks
	var rk := CharBuild.set_choice(doc, rs24, {"id": "bard:skills", "values": ["persuasion", "deception", "performance"]})
	check(bool(rk["ok"]), "bard skills: %s" % rk["error"])
	doc = rk["doc"]
	var list := rs24.spell_list("bard")
	var lvl1: Array = []
	var cantrips: Array = []
	for sp: String in list:
		var lv := Store.i(rs24.spell(sp).get("level", -1))
		if lv == 1 and lvl1.size() < 3:
			lvl1.append(sp)
		elif lv == 0 and cantrips.size() < 2:
			cantrips.append(sp)
	for sp2: Variant in cantrips + lvl1.slice(0, 2):
		var r := CharBuild.add_spell(doc, rs24, {"ref": str(sp2), "class": "bard"})
		check(bool(r["ok"]), "bard spell %s: %s" % [sp2, r["error"]])
		doc = r["doc"]
	var s := saved(doc)
	var w := WizardLevel.make(s)
	w.set_step_value("hp", "hp_how", "avg")
	check(w.step_ids().has("spells"), "bard level-up has a spells page")
	var st := w.step("spells") as StepLevel
	check(st.swap_offered(), "bard level-up offers one replacement (level_up_one)")
	check(st.own_spells().has(str(lvl1[0])), "own spells listed for the replacement")
	w.set_step_value("spells", "spells_remove", [{"ref": str(lvl1[0]), "class": "bard"}])
	st.pick_spell({"slug": str(lvl1[2]), "args": {"ref": str(lvl1[2]), "class": "bard"}})
	# the level brings Expertise / Jack of All Trades choices: fill what is open
	for cp: Dictionary in StepChoices.relevant(w, w.base, w.doc_after(0), w.step("features").values, (w.step("features") as StepLevel).choice_filter()):
		var have: Array = []
		for x: Variant in cp["from"]:
			if have.size() < int(cp["n"]):
				have.append(x)
		w.set_step_value("features", "choice:" + str(cp["id"]), have)
	var errs := w.all_errors()
	eq(errs, {}, "bard swap plan complete")
	goto(w, "summary")
	build_all(w)
	var r2 := w.finish()
	check(bool(r2.get("ok", false)), "bard level-up finishes: %s" % str(r2.get("error", "")))
	var refs: Array = []
	for sp3: Variant in CharCalc.sheet_of(s.doc).get("spells", []):
		refs.append(str((sp3 as Dictionary).get("ref", "")))
	check(not refs.has(str(lvl1[0])) and refs.has(str(lvl1[2])), "spell replaced: %s" % [refs])
	w.free()
	s.close()


func test_cancel() -> void:
	var base := {"str": 15, "dex": 13, "con": 14, "int": 8, "wis": 10, "cha": 8}
	var s := saved(build(rs24, "Stay", base, ["fighter"]))
	var before: Dictionary = s.doc.duplicate(true)
	var w := WizardLevel.make(s)
	w.set_step_value("hp", "hp_how", "avg")
	goto(w, "summary")
	var got: Array = []
	w.canceled.connect(func() -> void: got.append(true))
	w.cancel()
	eq(got.size(), 1, "canceled signal")
	check(SheetDoc.same(s.doc, before), "Cancel leaves the character untouched")
	check(not s.can_undo(), "Cancel adds no undo step")
	eq(Store.i(Campaigns.get_character(s.id).get("level")), 1, "the saved character keeps level 1")
	w.free()
	s.close()


func test_first_level() -> void:
	# a blank sheet: the level-up assistant takes the first level (no hit point page: level 1 = the full die)
	var doc := CharBuild.new_doc("Neu", "dnd5e-2024", "dnd5e-2024", true)
	var s := saved(doc)
	var w := WizardLevel.make(s)
	check(not w.step_errors("class").is_empty(), "first level: choose a class")
	w.set_step_value("class", "class", "fighter")
	check(not w.step_ids().has("hp"), "first level: no hit point page")
	check(str(w.step_errors("features")).contains("Skills") or str(w.step_errors("features")).contains(I18n.t("Skills")), "first level asks the class skills: %s" % [w.step_errors("features")])
	fill(w, "features", (w.step("features") as StepLevel).choice_filter())
	eq(w.all_errors(), {}, "first level complete")
	check(bool(w.finish().get("ok", false)), "first level finishes")
	eq(Store.i(s.doc.get("hp_max")), 10 + CharCalc.ability_mod(8), "fighter level 1: d10 + CON mod")
	w.free()
	s.close()


func test_ui_pages() -> void:
	# every page of a 2024 wizard and a level-up builds without script errors
	var w := WizardCreate.make({})
	add_child(w)
	start_2024(w, "Pages", "wizard", "sage", {"int": 2, "con": 1}, "elf", true, 3)
	for sid: String in w.step_ids():
		var i := w.index_of(sid)
		if i > w.cur:
			break
		w.go_to(sid)
		w.rebuild_now()
	await frames()
	check(w.find_children("Page", "", true, false).size() == 1, "one page container")
	w.queue_free()
	var host := Node.new()
	add_child(host)
	var w2 := WizardCreate.open(host, {})
	check(w2.dialog() != null and w2.dialog().visible, "open() shows a dialog")
	w2.cancel()
	await frames()
	check(not is_instance_valid(w2) or w2.is_queued_for_deletion() or not w2.is_inside_tree(), "cancel closes the dialog")
	host.queue_free()
