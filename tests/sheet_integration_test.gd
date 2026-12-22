extends Node
## Cross-module integration of the character sheets (P16, design 1.7 / 7.2) with the REAL official rules packages installed
## into the scratch workspace:
## - a legacy character opened in the character sheet is migrated; every flat projection / state value stays, and Play's
##   token_from_character and SaveBonus.detail give the same numbers before and after (all legacy fixtures of P5);
## - multiclass: PeopleUtil.class_line shows "Fighter 3 / Wizard 2" without an extra level, SaveBonus.class_levels reads
##   sheet.levels; Monk 14 gives every save once (set semantics);
## - Play damage on the token reaches the open session;
## - NpcActions.give_to puts items on the sheet (rules ref when the name matches, free item else), the notes stay;
## - package round trip of a character with an own template into a fresh workspace;
## - print writes an HTML file; the phone's sheet.get works for a migrated character;
## - rules package removed: the sheet still opens with the projected values;
## - a Play save (SaveBonus.detail) equals the sheet's save with Ring of Protection, Aura of Protection and a manual save
##   proficiency (Resilient is not part of the SRD: modelled as profs_extra.saves);
## - no Expression.new / str_to_var in rules/ or sheets/.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_integration_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
const FIX := "res://tests/fixtures/sheets/"
const LEGACY: Array[String] = ["legacy_brom", "legacy_multi", "legacy_mismatch", "legacy_rockgnome", "legacy_hilldwarf", "legacy_halforc",
	"legacy_goliath", "legacy_woodelf", "legacy_empty", "legacy_hexenjaeger", "legacy_pf2e", "legacy_saves_fighter", "legacy_saves_wizard",
	"legacy_dying", "legacy_defaults", "legacy_str22", "legacy_fuzzy"]
const TOKEN_KEYS: Array[String] = ["name", "kind", "character_id", "asset_id", "size", "vision", "light", "hp", "hp_max", "ac", "conditions"]
const PlayScript := preload("res://play/play.gd")
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}

var failures := 0
var checks := 0
var rs24: RuleSet
var rs14: RuleSet
var _n := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	checks += 1
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	OfficialPacks.fetch_override = func(_url: String, _opts: Dictionary) -> Dictionary: return {"ok": false, "code": 0, "body": PackedByteArray()}
	OfficialPacks.reset()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	await test_people_view_migration()
	test_legacy_numbers()
	test_multiclass()
	await test_play_damage()
	test_give_to()
	test_print_and_phone()
	test_save_equality()
	test_rules_removed()
	test_no_expression()
	await test_package_round_trip()
	Play.stop()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("sheet_integration_test: %d checks, %d failure(s)" % [checks, failures])

# ---------------------------------------------------------------- helpers

## A legacy fixture of P5 saved as an old character (no sheet yet) under a new id; returns the id.
func legacy(file: String) -> String:
	_n += 1
	var d: Variant = Store.read_json(FIX + file + ".json")
	check(d is Dictionary, "fixture %s" % file)
	var doc: Dictionary = Model.fill((d as Dictionary).duplicate(true), Model.character())
	doc.erase("sheet")
	doc["id"] = "%s-p16-%d" % [str(doc.get("id", file)), _n]
	Campaigns.save_character(doc)
	return str(doc["id"])


func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s" % [what, str(r.get("error", ""))])
	return r["doc"]


## A saved character with the helper on: base scores (a standard array permutation), then one add_level per entry of
## `levels` ({class, subclass?, asi?}).
func build(rs: RuleSet, char_name: String, base: Dictionary, levels: Array) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": base}), "set_abilities " + char_name)
	var i := 0
	for l: Variant in levels:
		i += 1
		var a: Dictionary = {"class": l, "hp_how": "avg"} if l is String else (l as Dictionary).duplicate()
		if not a.has("hp_how"):
			a["hp_how"] = "avg"
		doc = _ok(CharBuild.add_level(doc, rs, a), "%s level %d" % [char_name, i])
	Campaigns.save_character(doc)
	var s := SheetSession.open(str(doc["id"]))            # project once (class_name, level, saves …) and save
	if s != null:
		s.edited([])
		s.flush()
	return str(doc["id"])


## Flat projection + state values. An empty legacy save list becomes the computed one (design 1.6 step 4 – SaveBonus
## derived the same list from the class before; saves() compares the numbers), so save_proficiencies is compared only when
## the old list was set. Empty purses the coins widget adds for display are ignored.
## Names (species, class, subclass, background) that are exactly the rule set's own names of `rs` are compared by what they
## name: an old name in another language shows in the UI language after the migration (SheetMigrate.drop_exact_names).
func flat(ch: Dictionary, old_saves: Variant = null, rs: RuleSet = null) -> Dictionary:
	var out := {}
	for k: String in SheetDoc.PROJECTION_KEYS + SheetDoc.STATE_KEYS:
		if ch.has(k):
			out[k] = ch[k]
	if rs != null:
		for k: String in NAME_KINDS:
			if out.has(k):
				var refs := exact_refs(rs, str(NAME_KINDS[k]), str(out[k]))
				if not refs.is_empty():
					out[k] = refs
	if old_saves is Array and (old_saves as Array).is_empty():
		out.erase("save_proficiencies")
	if out.get("purses") is Dictionary:
		var p: Dictionary = (out["purses"] as Dictionary).duplicate(true)
		for cid: Variant in p.keys():
			if p[cid] is Dictionary and (p[cid] as Dictionary).is_empty():
				p.erase(cid)
		out["purses"] = p
	return out.duplicate(true)


const NAME_KINDS := {"species": "species", "class_name": "class", "subclass": "subclass", "background": "background"}


## The rules keys a name names exactly (SheetMapper.exact; classes with their numbers), [] when it is no exact data name.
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


## The rule set of a migrated character (null without rules).
func rs_of(ch: Dictionary) -> RuleSet:
	return RuleSets.get_set(str(SheetDoc.sheet(ch).get("rules", "")))


func token(ch: Dictionary) -> Dictionary:
	var t := PlayScript.token_from_character(ch)
	var out := {}
	for k: String in TOKEN_KEYS:
		out[k] = t.get(k)
	return out


func saves(ch: Dictionary, conditions: Array = []) -> Dictionary:
	var out := {}
	for ab: String in SaveBonus.ABILITIES:
		var d := SaveBonus.detail(ch, ab, conditions)
		out[ab] = [int(d["bonus"]), bool(d["proficient"]), str(d["mode"])]
	return out

# ---------------------------------------------------------------- legacy: the sheet host + numbers

## The character sheet (on the character's wiki page since the people view is gone) migrates a legacy character when it
## opens it, without changing a single number.
func test_people_view_migration() -> void:
	var id := legacy("legacy_brom")
	var before := Campaigns.get_character(id).duplicate(true)
	var tok := token(before)
	var sv := saves(before)
	var cs: Control = (load("res://people/character_sheet.gd") as GDScript).new()
	cs.size = Vector2(1400, 860)
	add_child(cs)
	await frames()
	cs.call("edit", id)
	await frames()
	var after := Campaigns.get_character(id)
	check(SheetDoc.has_sheet(after), "the legacy character opened in the sheet got its sheet")
	eq(str(SheetDoc.sheet(after).get("rules", "")), "dnd5e-2024", "mapped to the 2024 rules")
	eq(flat(after, before["save_proficiencies"], rs_of(after)), flat(before, before["save_proficiencies"], rs_of(after)),
		"sheet host: every flat value unchanged")
	eq(token(after), tok, "sheet host: Play token_from_character unchanged")
	eq(saves(after), sv, "sheet host: SaveBonus.detail unchanged")
	check(bool(SaveBonus.detail(after, "con").get("sheet", false)), "the save now comes from the sheet")
	cs.call("flush")
	cs.queue_free()
	await frames()


func test_legacy_numbers() -> void:
	for file: String in LEGACY:
		var id := legacy(file)
		var before := Campaigns.get_character(id).duplicate(true)
		var tok := token(before)
		var sv := saves(before)
		var sv_cond := saves(before, ["Unconscious", "Exhaustion 2"])
		var s := SheetSession.open(id)
		check(s != null, "%s: session opens" % file)
		if s == null:
			continue
		s.flush()
		var after := Campaigns.get_character(id)
		check(SheetDoc.has_sheet(after), "%s: migrated" % file)
		if file != "legacy_empty":        # a blank character is a NEW character (1.6 step 5): its values follow the rules
			eq(flat(after, before["save_proficiencies"], rs_of(after)), flat(before, before["save_proficiencies"], rs_of(after)),
				"%s: every flat value unchanged" % file)
		else:
			check(SheetDoc.sheet(after).get("overrides", {}).is_empty(), "legacy_empty: a blank character gets no overrides")
		eq(token(after), tok, "%s: Play token_from_character unchanged" % file)
		eq(saves(after), sv, "%s: SaveBonus.detail unchanged" % file)
		eq(saves(after, ["Unconscious", "Exhaustion 2"]), sv_cond, "%s: SaveBonus.detail with conditions unchanged" % file)
		s.close()

# ---------------------------------------------------------------- multiclass, set semantics

func test_multiclass() -> void:
	var id := build(rs24, "Mira", {"str": 15, "dex": 12, "con": 14, "int": 13, "wis": 10, "cha": 8},
		["fighter", "fighter", {"class": "fighter", "subclass": "champion"}, "wizard", "wizard"])
	var ch := Campaigns.get_character(id)
	eq(str(ch.get("class_name", "")), "Fighter 3 / Wizard 2", "projected class text")
	eq(Store.i(ch.get("level")), 5, "flat level = sum")
	eq(PeopleUtil.class_line(ch), "Fighter 3 / Wizard 2", "class_line: no extra level for a multiclass text")
	eq(PeopleUtil.class_line({"class_name": "Fighter", "subclass": "Champion", "level": 5}), "Fighter (Champion) 5", "class_line: a single class keeps level and subclass")
	eq(SaveBonus.class_levels(ch), {"fighter": 3, "wizard": 2}, "SaveBonus.class_levels from sheet.levels")
	# a hand-written class text in another language does not matter: the sheet's levels count
	ch["class_name"] = "Kämpferin 3 / Magierin 2"   # i18n-ok
	eq(SaveBonus.class_levels(ch), {"fighter": 3, "wizard": 2}, "class_levels prefers sheet.levels over the text")
	ch["class_name"] = "Fighter 3 / Wizard 2"
	var sv := saves(ch)
	eq([sv["str"][1], sv["con"][1], sv["int"][1], sv["wis"][1]], [true, true, false, false], "multiclass: only the first class's saves")
	# Monk 14: every save proficient, each exactly once
	var lv: Array = []
	for i in 14:
		var step: Dictionary = {"class": "monk"}
		if i == 2:
			step["subclass"] = "warrior-of-the-open-hand"
		elif i + 1 in [4, 8, 12]:
			step["asi"] = {"dex": 1, "wis": 1}
		lv.append(step)
	var mid := build(rs24, "Monk", {"str": 10, "dex": 15, "con": 13, "int": 8, "wis": 14, "cha": 12}, lv)
	var monk := Campaigns.get_character(mid)
	var sp: Array = monk.get("save_proficiencies", [])
	var uniq := {}
	for a: Variant in sp:
		uniq[str(a)] = true
	eq([sp.size(), uniq.size()], [6, 6], "Monk 14: six save proficiencies, no duplicate")
	eq(SaveBonus.proficient_saves(monk).size(), 6, "SaveBonus.proficient_saves: six, no duplicate")
	var d := SheetService.peek(monk)
	for ab: String in SaveBonus.ABILITIES:
		var det := SaveBonus.detail(monk, ab)
		eq(int(det["bonus"]), int(d["eff"]["save." + ab]), "Monk 14 %s save equals the sheet" % ab)
		eq(int(det["bonus"]), int(det["mod"]) + int(det["pb"]), "Monk 14 %s: proficiency added once" % ab)

# ---------------------------------------------------------------- Play damage → open session

func test_play_damage() -> void:
	var id := build(rs24, "Tok", STD, ["fighter", "fighter"])
	var c := Campaigns.create_campaign("Integration play")
	PeopleUtil.set_membership(c, id, true)
	Campaigns.save_campaign(c)
	var sess := Campaigns.create_session(str(c["id"]), "S")
	var item: Dictionary = Library.create_item("map", "Integration map", {"doc": _map_doc()})
	var sc := Campaigns.create_scene(str(c["id"]), str(sess["id"]), "Scene")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await frames(2)
	var tid := Play.token_of_character(id)
	check(not tid.is_empty(), "the PC token is placed")
	if tid.is_empty():
		return
	var s := SheetSession.open(id)
	var seen: Array = []
	s.changed.connect(func(keys: Array) -> void: seen.append(keys))
	var hp0 := Store.i(s.doc.get("hp", 0))
	check(hp0 > 3, "the character has hit points (%d)" % hp0)
	Play.token_add_hp(tid, -3)
	await frames(2)
	eq(Store.i(Campaigns.get_character(id).get("hp", 0)), hp0 - 3, "Play damaged the character")
	eq(Store.i(s.doc.get("hp", 0)), hp0 - 3, "the open session shows the new HP")
	eq(SheetFormula.num(s.value("@hp")), float(hp0 - 3), "the session's formula namespace has the new HP")
	check(not seen.is_empty(), "the session announced the change")
	Play.stop()
	await frames(2)


func _map_doc() -> Dictionary:
	var doc := Model.map("Integration map", 1600, 1000)
	var m := Model.token("Party")
	m["id"] = "marker1"
	m["kind"] = "marker"
	m["pos"] = [350, 450]
	doc["tokens"].append(m)
	return doc

# ---------------------------------------------------------------- NpcActions.give_to

func test_give_to() -> void:
	var id := build(rs24, "Taker", STD, ["fighter"])
	var c := Campaigns.create_campaign("Gifts")
	PeopleUtil.set_membership(c, id, true)
	Campaigns.save_campaign(c)
	var cid := str(c["id"])
	var ch := Campaigns.get_character(id)
	ch["notes"] = "Own notes"
	Campaigns.save_character(ch)
	var give := NpcActions.blank("give")
	give["items"] = "Chain Mail\nKettenpanzer\n2 Torch\nMysterious idol"   # i18n-ok
	give["gold"] = 3.0
	NpcActions.give_to(Campaigns.get_character(id), give, cid)
	var hero := Campaigns.get_character(id)
	eq(str(hero.get("notes", "")), "Own notes", "notes unchanged for a sheet character")
	var items: Array = SheetDoc.sheet(hero).get("items", [])
	var refs: Array = items.map(func(it: Variant) -> String: return str((it as Dictionary).get("ref", "")))
	eq(refs.count("item:chain-mail"), 2, "English and German name both match the rules armor")
	var torch: Array = items.filter(func(it: Variant) -> bool: return str((it as Dictionary).get("ref", "")) == "item:torch")
	check(torch.size() == 1 and Store.i((torch[0] as Dictionary).get("qty", 0)) == 2, "“2 Torch” → 2 torches (%s)" % str(torch))
	var free: Array = items.filter(func(it: Variant) -> bool: return str((it as Dictionary).get("name", "")) == "Mysterious idol")
	check(free.size() == 1 and str((free[0] as Dictionary).get("ref", "")).is_empty(), "an unknown name becomes a free item")
	check(CampaignMoney.worth(CampaignMoney.coins(cid), CampaignMoney.character_purse(hero, cid)) >= 300.0, "gold into the purse")
	check(Store.i(SheetDoc.sheet(hero).get("rev", 0)) > 0, "the sheet was saved through the service (rev)")
	# a character without a sheet keeps the old behaviour
	var old := Model.character("Oldie")
	Campaigns.save_character(old)
	var g2 := NpcActions.blank("give")
	g2["items"] = "Lantern"
	g2["gold"] = 0.0
	NpcActions.give_to(Campaigns.get_character(str(old["id"])), g2, cid)
	var o2 := Campaigns.get_character(str(old["id"]))
	check(str(o2.get("notes", "")).contains("- Lantern") and not SheetDoc.has_sheet(o2), "without a sheet: the notes line as before")
	eq(NpcActions.item_qty("3x Arrow"), {"name": "Arrow", "qty": 3}, "item_qty 3x")
	eq(NpcActions.item_qty("Rope (50 ft)"), {"name": "Rope (50 ft)", "qty": 1}, "item_qty plain")

# ---------------------------------------------------------------- print + phone

func test_print_and_phone() -> void:
	var id := legacy("legacy_multi")
	var s := SheetSession.open(id)
	check(s != null and SheetDoc.has_sheet(s.doc), "migrated on open")
	if s != null:
		s.close()
	var path := SheetPrint.write(id)
	check(not path.is_empty() and FileAccess.file_exists(path), "print writes an HTML file (%s)" % path)
	var html := FileAccess.get_file_as_string(path)
	check(html.begins_with("<!DOCTYPE html>") and html.contains(str(Campaigns.get_character(id).get("name", "?"))), "the HTML has the character")
	var allow := {"hp": false, "dice": true}
	var r := RemoteApi.player_command(id, "sheet.get", {}, allow, "player")
	check(bool(r.get("ok", false)), "phone sheet.get for a migrated character (%s)" % str(r.get("error", "")))
	if bool(r.get("ok", false)):
		var snap: Dictionary = r["sheet"]
		eq(str(snap.get("name", "")), str(Campaigns.get_character(id).get("name", "")), "snapshot name")
		check(not bool(snap.get("can_tick", true)), "no ticks without the campaign setting")
		check((snap.get("sections", []) as Array).size() > 3, "snapshot has sections")
	# a never-opened legacy character: the phone migrates it on its first request
	var id2 := legacy("legacy_saves_wizard")
	var r2 := RemoteApi.gm_command("sheet.get", {"id": id2})
	check(bool(r2.get("ok", false)), "GM sheet.get migrates an unopened legacy character")
	check(SheetDoc.has_sheet(Campaigns.get_character(id2)), "… and it has its sheet now")

# ---------------------------------------------------------------- Play save == sheet save

func test_save_equality() -> void:
	var lv: Array = []
	for i in 6:
		var step: Dictionary = {"class": "paladin"}
		if i == 2:
			step["subclass"] = "oath-of-devotion"
		elif i == 3:
			step["asi"] = {"cha": 2}
		lv.append(step)
	var id := build(rs24, "Aurelia", {"str": 15, "dex": 10, "con": 13, "int": 8, "wis": 12, "cha": 14}, lv)
	var s := SheetSession.open(id)
	var r := s.act("add_item", {"ref": "magic_item:ring-of-protection"})
	check(bool(r.get("ok", false)), "ring added (%s)" % str(r.get("error", "")))
	var uid := ""
	for it: Variant in SheetDoc.sheet(s.doc).get("items", []):
		if str((it as Dictionary).get("ref", "")) == "magic_item:ring-of-protection":
			uid = str(it["uid"])
	r = s.act("update_item", {"uid": uid, "equipped": true, "attuned": true})
	check(bool(r.get("ok", false)), "ring equipped and attuned (%s)" % str(r.get("error", "")))
	# Resilient (Constitution) is not in the SRD: a save proficiency added on the sheet (profs_extra), as a free feat would
	(SheetDoc.sheet(s.doc)["profs_extra"]["saves"] as Array).append({"key": "con", "origin": "manual"})
	s.edited(["sheet.profs_extra"])
	s.flush()
	var ch := Campaigns.get_character(id)
	var d := s.derived
	var cha := CharCalc.ability_mod(int(d["abilities"]["cha"]["score"]))
	eq(cha, 3, "CHA 16 (+3)")
	var pb := int(d["pb"])
	eq(pb, 3, "pb +3 at level 6")
	var expected := {}
	for ab: String in SaveBonus.ABILITIES:
		var prof := ab in ["wis", "cha", "con"]
		expected[ab] = CharCalc.ability_mod(int(d["abilities"][ab]["score"])) + (pb if prof else 0) + cha + 1
	for ab: String in SaveBonus.ABILITIES:
		var det := SaveBonus.detail(ch, ab)
		eq(int(d["eff"]["save." + ab]), int(expected[ab]), "sheet %s save = mod + prof + aura + ring" % ab)
		eq(int(det["bonus"]), int(d["eff"]["save." + ab]), "Play %s save equals the sheet" % ab)
		eq(int(det["aura"]), cha, "%s: aura reported" % ab)
		eq(bool(det["proficient"]), ab in ["wis", "cha", "con"], "%s: proficiency (Resilient CON)" % ab)
		eq(int(det["other"]), 1, "%s: the ring is the other bonus" % ab)
		var roll := SheetActions.roll_formula(d, "save." + ab)
		check(str(roll.get("formula", "")).ends_with("%+d" % int(det["bonus"])) or (int(det["bonus"]) == 0 and str(roll.get("formula", "")) == "1d20"),
			"%s: the sheet's roll formula %s uses the same bonus" % [ab, str(roll.get("formula", ""))])
	check(SaveBonus.explain(SaveBonus.detail(ch, "wis")).contains("Bonus +1"), "explain names the ring bonus")
	# Incapacitated: no aura on the Play roll
	var inc := SaveBonus.detail(ch, "wis", ["Unconscious"])
	eq([int(inc["bonus"]), int(inc["aura"])], [int(expected["wis"]) - cha, 0], "Unconscious: the aura drops out")
	# the ring taken off: both follow
	r = s.act("update_item", {"uid": uid, "equipped": false})
	s.flush()
	ch = Campaigns.get_character(id)
	eq(int(SaveBonus.detail(ch, "dex")["bonus"]), int(expected["dex"]) - 1, "ring off: the Play save drops by 1")
	eq(int(s.derived["eff"]["save.dex"]), int(expected["dex"]) - 1, "ring off: the sheet save drops by 1")
	s.close()

# ---------------------------------------------------------------- rules package removed

func test_rules_removed() -> void:
	var id := build(rs24, "Lost", STD, ["fighter", "fighter", "fighter"])
	var before := flat(Campaigns.get_character(id))
	var sv := saves(Campaigns.get_character(id))
	var live := SheetSession.live(id)
	if live != null:
		live.close()
	check(RuleSets.remove("dnd5e-2024"), "rules package removed")
	SheetService.clear_cache()
	var s := SheetSession.open(id)
	check(s != null, "the sheet still opens")
	if s != null:
		check(not s.helper_available(), "helper unavailable")
		eq(str(s.derived.get("rules_state", "")), "missing", "rules_state missing")
		eq(int(s.derived["eff"]["ac"]), int(before["ac"]), "AC from sheet.proj")
		eq(int(s.derived["eff"]["hp_max"]), int(before["hp_max"]), "HP max from sheet.proj")
		s.flush()
		eq(flat(Campaigns.get_character(id)), before, "flat values unchanged without the rules package")
		eq(saves(Campaigns.get_character(id)), sv, "SaveBonus unchanged without the rules package")
		s.close()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "rules package back")
	rs24 = RuleSets.get_set("dnd5e-2024")

# ---------------------------------------------------------------- no Expression

func test_no_expression() -> void:
	var hits: Array[String] = []
	for dir: String in ["res://rules", "res://sheets"]:
		_scan(dir, hits)
	eq(hits, [], "no Expression.new / str_to_var in rules/ or sheets/")


func _scan(dir: String, hits: Array[String]) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	for f: String in da.get_files():
		if f.ends_with(".gd"):
			var text := FileAccess.get_file_as_string(dir.path_join(f))
			if text.contains("Expression.new") or text.contains("str_to_var(") or text.contains("Expression)"):
				hits.append(dir.path_join(f))
	for sub: String in da.get_directories():
		_scan(dir.path_join(sub), hits)

# ---------------------------------------------------------------- package round trip into a fresh workspace

func test_package_round_trip() -> void:
	var dup := SheetPacks.duplicate_template("dnd5e-2024")
	check(bool(dup.get("ok", false)), "own template (copy of the built-in) installed (%s)" % str(dup.get("error", "")))
	var tid := str(dup.get("id", ""))
	var id := build(rs24, "Wanderer", STD, ["fighter", "fighter"])
	var s := SheetSession.open(id)
	s.doc["sheet"]["template"] = tid
	s.edited(["sheet.template"])
	s.flush()
	s.close()
	var src := Campaigns.get_character(id).duplicate(true)
	var out_dir := App.workspace + "-p16-out"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join("wanderer.timp")
	var b := Packages.build(path, {"title": "Wanderer", "author": "Tests", "version": "1.0", "no_record": true}, [["characters", id]])
	check(bool(b.get("ok", false)), "character package built (%s)" % str(b.get("error", "")))
	eq(int(b.get("entries", 0)), 2, "character + own template")
	var home := App.workspace
	var fresh := home + "-p16-fresh"
	App.set_workspace(fresh)
	await Library.wait_idle()
	await frames(2)
	check(Campaigns.get_character(id).is_empty(), "fresh workspace has no characters")
	check(SheetTemplates.get_template(tid) == null, "fresh workspace has no own template")
	var pre := Packages.inspect(path)
	check(bool(pre.get("ok", false)), "inspect (%s)" % str(pre.get("error", "")))
	var res := Packages.install(pre)
	eq([int(res.get("made", 0)), int(res.get("failed", 0))], [2, 0], "template + character imported")
	check(SheetTemplates.get_template(tid) != null, "the own template arrived")
	var imported: Dictionary = {}
	for ch: Dictionary in Campaigns.list_characters():
		if str(ch.get("name", "")) == "Wanderer":
			imported = ch
	check(not imported.is_empty(), "the character arrived")
	if not imported.is_empty():
		var ish := SheetDoc.sheet(imported)
		eq([ish.get("template"), ish.get("rules"), (ish.get("levels", []) as Array).size()], [tid, "dnd5e-2024", 2], "the sheet came along")
		check(not RuleSets.is_installed("dnd5e-2024"), "official rules are not bundled")
		var s2 := SheetSession.open(str(imported["id"]))
		check(s2 != null and not s2.helper_available(), "opens without the rules package (helper unavailable)")
		if s2 != null:
			eq(int(s2.derived["eff"]["ac"]), int(src["ac"]), "AC from the projection")
			s2.close()
		check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "rules package installed in the fresh workspace")
		var s3 := SheetSession.open(str(imported["id"]))
		check(s3 != null and s3.helper_available(), "helper available after installing the rules")
		if s3 != null:
			eq(int(s3.derived["eff"]["hp_max"]), int(src["hp_max"]), "same HP max as at home")
			s3.close()
	App.set_workspace(home)
	await Library.wait_idle()
	await frames(2)
	check(not Campaigns.get_character(id).is_empty(), "back home: the original character is there")
