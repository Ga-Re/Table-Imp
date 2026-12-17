extends Node
## Tests for sheets/session/sheet_session.gd and sheet_service.gd (design 5.1, 1.5, 3.6, 6.0): one live session per id,
## set_value / act / batch / undo / redo, the 0.6 s debounce (one save), external changes and foreign edits (offset
## override with the helper on), strict refusal and free overrides, house() following the campaign rule, a removed rules
## package (values from sheet.proj), Play changes without Campaigns.changed, a pending save flushed into the OLD workspace
## on a switch, a language switch re-projecting without a foreign override, SheetService.apply / derived / peek (never writes).
## Real 5E 2024 rules package installed into the scratch workspace.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_session_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}

var failures := 0
var rs: RuleSet
var saves := 0
var save_id := ""
var changed_keys: Array = []
var changed_n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	if rs == null:
		failures += 1
		print("TEST FAIL: no rule set")
		return
	Campaigns.changed.connect(_on_campaigns_changed)
	test_open_edit_undo()
	await test_debounce()
	test_external_and_foreign()
	test_strict_and_free()
	test_house_rule()
	test_batch()
	test_play_refresh()
	test_language()
	test_rules_missing()
	test_service_and_peek()
	await test_workspace_switch()
	Campaigns.changed.disconnect(_on_campaigns_changed)
	print("sheet_session_test: %d failure(s)" % failures)


func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "character" and id == save_id:
		saves += 1


func _on_session_changed(keys: Array) -> void:
	changed_n += 1
	changed_keys = keys

# ---------------------------------------------------------------- builders

## A saved level-n fighter (dwarf, soldier, standard array) with the helper on.
func fighter(char_name: String, level: int = 3) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}))
	doc = _ok(CharBuild.set_background(doc, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}}))
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}))
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"}))
	Campaigns.save_character(doc)
	return str(doc["id"])


func _ok(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: build step refused: " + str(r.get("error", "")))
	return r["doc"]


func file_of(id: String) -> Dictionary:
	var d: Variant = Store.read_json(App.ws("people", "characters", id + ".json"), {})
	return d if d is Dictionary else {}

# ---------------------------------------------------------------- tests

func test_open_edit_undo() -> void:
	var id := fighter("Brom")
	var s := SheetSession.open(id)
	check(s != null, "open a character")
	check(SheetSession.open(id) == s, "one live session per id")
	check(SheetSession.open("nope") == null, "unknown id → null")
	check(s.helper_on() and s.helper_available(), "helper on and available")
	eq(str(s.derived.get("rules_state", "")), "ok", "rules_state ok")
	eq(int(s.doc["level"]), 3, "projection: level 3")
	eq(str(s.doc["class_name"]), "Fighter", "projection: class name")
	check(is_same(s.doc, Campaigns.get_character(id)), "the session edits the shared dict")
	s.flush()
	eq(int(file_of(id)["sheet"]["rev"]), 1, "flush saves with rev + 1")
	var hp_max := int(s.doc["hp_max"])
	var r := s.set_value("hp", 5)
	check(bool(r["ok"]), "set hp")
	eq(int(s.doc["hp"]), 5, "hp written")
	check(s.set_value("hp", 999)["ok"] and int(s.doc["hp"]) == hp_max, "hp clamps to the maximum")
	s.set_value("hp", 5)
	s.set_value("sheet.text.backstory", "Born in a mine.")
	eq(str(s.doc["sheet"]["text"]["backstory"]), "Born in a mine.", "sheet text written")
	check(s.can_undo(), "undo possible")
	check(s.undo(), "undo")
	eq(str(s.doc["sheet"]["text"]["backstory"]), "", "undo restores the text")
	check(s.redo(), "redo")
	eq(str(s.doc["sheet"]["text"]["backstory"]), "Born in a mine.", "redo")
	check(not bool(s.set_value("sheet.rev", 9)["ok"]), "sheet.rev is not writable")
	check(not bool(s.set_value("bogus", 1)["ok"]), "unknown key refused")
	var lv := s.act("add_level", {"class": "fighter", "hp_how": "avg"})
	check(bool(lv["ok"]), "act add_level")
	eq(int(s.doc["level"]), 4, "level 4 after act")
	check(int(s.doc["hp"]) > 5, "level-up raises current HP by the growth")
	check(s.undo(), "undo the level-up")
	eq(int(s.doc["level"]), 3, "undo: level 3 again")
	eq((s.doc["sheet"]["levels"] as Array).size(), 3, "undo: three levels")
	s.flush()


func test_debounce() -> void:
	var id := fighter("Debounce")
	var s := SheetSession.open(id)
	s.flush()
	var rev := int(file_of(id)["sheet"]["rev"])
	save_id = id
	saves = 0
	s.set_value("hp", 3)
	s.set_value("hp", 4)
	s.set_value("sheet.xp", 300)
	eq(saves, 0, "no save before the debounce")
	check(s.is_dirty(), "dirty while waiting")
	await wait(0.9)
	eq(saves, 1, "three changes → one save after 0.6 s")
	eq(int(file_of(id)["sheet"]["rev"]), rev + 1, "rev + 1 once")
	eq(int(file_of(id)["hp"]), 4, "the saved file has the last value")
	# a pending save keeps a session alive that nobody holds any more
	s.set_value("hp", 6)
	s = null
	await wait(0.9)
	eq(int(file_of(id)["hp"]), 6, "a dropped session still saves its pending change")
	# in-place edits of a widget (purse editor): edited() re-derives and saves later
	var s2 := SheetSession.open(id)
	saves = 0
	CampaignMoney.character_purse(s2.doc, "")["gp"] = 12
	s2.edited(["purses"])
	await wait(0.9)
	eq(saves, 1, "edited() saves once")
	eq(int(file_of(id)["purses"][""]["gp"]), 12, "in-place purse edit saved")
	save_id = ""


func test_external_and_foreign() -> void:
	var id := fighter("Foreign")
	var s := SheetSession.open(id)
	s.flush()
	s.changed.connect(_on_session_changed)
	changed_n = 0
	var ac := int(s.doc["ac"])
	# another writer (package update, older app): a replaced dict with a different AC
	var copy: Dictionary = s.doc.duplicate(true)
	copy["ac"] = ac + 2
	Campaigns.save_character(copy)
	check(changed_n >= 1, "external change → changed")
	check(is_same(s.doc, Campaigns.get_character(id)), "the session adopts the new dict")
	var o: Dictionary = s.doc["sheet"]["overrides"].get("ac", {})
	eq(str(o.get("origin", "")), "foreign", "foreign AC edit becomes an override")
	eq(str(o.get("mode", "")), "offset", "helper on: numeric foreign edit = offset")
	eq(int(s.doc["ac"]), ac + 2, "the foreign value stays")
	eq(int(s.derived["eff"]["ac"]), ac + 2, "effective AC = foreign value")
	# the offset follows the rules: a shield adds +2 on top
	var sh := s.act("add_item", {"ref": "shield", "equipped": true})
	check(bool(sh["ok"]), "add a shield")
	eq(int(s.doc["ac"]), ac + 4, "offset override moves with the rules (shield +2)")
	s.changed.disconnect(_on_session_changed)
	# external change of the same dict (Play autosave): re-derive without a foreign edit
	changed_n = 0
	s.changed.connect(_on_session_changed)
	s.doc["hp"] = 2
	Campaigns.save_character(s.doc)
	check(changed_n >= 1, "save by another module → changed")
	eq(int(s.value("hp")), 2, "re-derived state")
	s.changed.disconnect(_on_session_changed)
	s.flush()


func test_strict_and_free() -> void:
	var id := fighter("Strict")
	var s := SheetSession.open(id)
	var ac := int(s.doc["ac"])
	var r := s.set_value("ac", ac + 5)
	check(not bool(r["ok"]), "helper on: derived value refused")
	eq(str(r["error"]), I18n.t(str(CharValidate.MSG["helper_locked"])), "the refusal says to turn the helper off")
	check(not s.can_edit("ac") and s.can_edit("hp") and s.can_edit("sheet.text.bonds"), "can_edit")
	check(not bool(s.set_value("sheet.species.name", "Zwerg")["ok"]), "helper on: structural free paths refused")
	var lv := s.act("add_level", {"class": "wizard", "hp_how": "avg"})
	check(not bool(lv["ok"]) and not str(lv["error"]).is_empty(), "strict refusal surfaces the error (wizard needs INT 13)")
	check(bool(s.act("set_helper", {"on": false})["ok"]), "turn the helper off")
	check(not s.helper_on(), "helper off")
	check(bool(s.set_value("ac", ac + 5)["ok"]), "free: own AC")
	eq(int(s.doc["ac"]), ac + 5, "free override projected")
	var o: Dictionary = s.doc["sheet"]["overrides"]["ac"]
	check(str(o["origin"]) == "manual" and str(o["mode"]) == "pin" and int(o["rule"]) == ac, "manual pin with the rule value")
	check(bool(s.set_value("class_name", "Hexenjäger")["ok"]), "free: class text")
	eq(str(s.doc["class_name"]), "Hexenjäger", "class text projected")
	check(bool(s.set_value("ac", null)["ok"]), "↺ back to the rule value")
	eq(int(s.doc["ac"]), ac, "rule AC again")
	check(not s.doc["sheet"]["overrides"].has("ac"), "override removed")
	check(bool(s.set_value("save_proficiencies", ["str", "con", "wis"])["ok"]), "free: save proficiencies")
	eq(s.doc["save_proficiencies"], ["str", "con", "wis"], "save proficiencies projected")
	check(bool(s.set_value("save_proficiencies", ["str"])["ok"]), "free: remove a computed save")
	eq(s.doc["save_proficiencies"], ["str"], "computed CON save removed")
	s.flush()


func test_house_rule() -> void:
	var id := fighter("House")
	var c := Campaigns.create_campaign("House rules")
	var cid := str(c["id"])
	PeopleUtil.set_membership(c, id, true)
	Campaigns.save_campaign(c)
	var s := SheetSession.open(id)
	eq(s.campaign_id(), cid, "campaign_id = the character's campaign")
	check(not bool(s.house()["hp_max"]), "house rule off by default")
	var r := s.act("add_level", {"class": "fighter", "hp_how": "max"})
	check(not bool(r["ok"]), "maximum HP refused without the house rule")
	(CampaignRules.of(cid)["on"] as Dictionary)["hp_max_level"] = true
	Campaigns.save_campaign(Campaigns.get_campaign(cid))
	check(bool(s.house()["hp_max"]), "house() follows the campaign rule")
	r = s.act("add_level", {"class": "fighter", "hp_how": "max"})
	check(bool(r["ok"]), "maximum HP with the house rule")
	var last: Dictionary = (s.doc["sheet"]["levels"] as Array).back()
	check(str(last["hp_how"]) == "max" and int(last["hp"]) == 10, "level stored as max (10)")
	s.flush()


func test_batch() -> void:
	var id := fighter("Batch", 1)
	var s := SheetSession.open(id)
	var r := s.batch("Assistant", func() -> Dictionary:
		s.act("add_level", {"class": "fighter", "hp_how": "avg"})
		s.act("add_level", {"class": "fighter", "hp_how": "avg"})
		return {"ok": true})
	check(bool(r["ok"]), "batch ok")
	eq(int(s.doc["level"]), 3, "batch: two levels")
	s.undo()
	eq(int(s.doc["level"]), 1, "one undo step undoes the whole batch")
	var r2 := s.batch("Failing", func() -> Dictionary:
		s.act("add_level", {"class": "fighter", "hp_how": "avg"})
		return {"ok": false, "error": "stop"})
	check(not bool(r2["ok"]), "failing batch reports")
	eq(int(s.doc["level"]), 1, "a failing batch changes nothing")
	s.flush()


func test_play_refresh() -> void:
	var id := fighter("Played")
	var s := SheetSession.open(id)
	s.flush()
	s.changed.connect(_on_session_changed)
	changed_n = 0
	save_id = id
	saves = 0
	# Play writes into the shared dict and only marks the character dirty
	s.doc["hp"] = 1
	Play.tokens_changed.emit()
	check(changed_n >= 1, "Play token damage refreshes the session")
	eq(int(s.value("hp")), 1, "the session sees the new HP")
	eq(saves, 0, "…without Campaigns.changed")
	s.doc["conditions"] = ["Exhaustion 2"]
	Play.state_changed.emit()
	eq(int(s.derived["exhaustion"]["level"]), 2, "conditions from Play re-derive (exhaustion)")
	s.changed.disconnect(_on_session_changed)
	s.doc["conditions"] = []
	Play.state_changed.emit()
	save_id = ""
	s.flush()


func test_language() -> void:
	var id := fighter("Sprache")
	var s := SheetSession.open(id)
	s.flush()
	eq(str(s.doc["class_name"]), "Fighter", "English class name")
	I18n.setup("de")
	App.language_changed.emit()
	eq(str(s.doc["class_name"]), "Kämpfer", "language switch re-projects the class name")
	check(not s.doc["sheet"]["overrides"].has("class_text"), "no foreign override after a language switch")
	s.flush()
	s.sync("character", id)
	check(not s.doc["sheet"]["overrides"].has("class_text"), "still no override after a re-check")
	# a flat text in the other language than sheet.proj is not a foreign edit (synced devices in two languages)
	s.doc["class_name"] = "Fighter"
	s.sync("character", id)
	check(not s.doc["sheet"]["overrides"].has("class_text"), "English text on a German device is no foreign edit")
	eq(str(s.doc["class_name"]), "Kämpfer", "…and is projected in the UI language")
	I18n.setup("en")
	App.language_changed.emit()
	eq(str(s.doc["class_name"]), "Fighter", "back to English")
	s.flush()


func test_rules_missing() -> void:
	var id := fighter("Missing")
	var s := SheetSession.open(id)
	s.flush()
	var ac := int(s.doc["ac"])
	var hp_max := int(s.doc["hp_max"])
	check(RuleSets.remove("dnd5e-2024"), "remove the rules package")
	check(not s.helper_available() and not s.helper_on(), "helper unavailable")
	check(s.strict(), "sheet.helper stays on on disk")
	eq(str(s.derived["rules_state"]), "missing", "rules_state missing")
	eq(int(s.doc["ac"]), ac, "AC from sheet.proj")
	eq(int(s.doc["hp_max"]), hp_max, "HP maximum from sheet.proj")
	eq(str(s.doc["class_name"]), "Fighter", "class name from sheet.proj")
	check(not bool(s.act("add_level", {"class": "fighter"})["ok"]), "rules-only editing refused while the package is missing")
	check(bool(s.set_value("hp", 3)["ok"]), "state editing still works")
	check(s.issues.any(func(i: Dictionary) -> bool: return str(i["code"]) == "rules_missing"), "rules_missing issue")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "reinstall")
	check(s.helper_on(), "helper back after installing")
	eq(str(s.derived["rules_state"]), "ok", "rules_state ok again")
	eq(int(s.doc["ac"]), ac, "AC unchanged after reinstalling")
	rs = RuleSets.get_set("dnd5e-2024")
	s.flush()


func test_service_and_peek() -> void:
	var id := fighter("Service")
	var s := SheetSession.open(id)
	s.flush()
	var rev := int(file_of(id)["sheet"]["rev"])
	var hp := int(s.doc["hp"])
	var r := SheetService.apply(id, "damage", {"amount": 3})
	check(bool(r["ok"]), "SheetService.apply damage")
	eq(int(file_of(id)["sheet"]["rev"]), rev + 1, "apply saves at once with rev + 1")
	eq(int(file_of(id)["hp"]), hp - 3, "apply wrote HP")
	var it := SheetService.add_item_by_name(Campaigns.get_character(id), "Kettenpanzer")
	check(bool(it["ok"]) and str(it["result"]["ref"]) == "item:chain-mail", "SheetService.add_item_by_name (NpcActions path)")
	var d := SheetService.derived(id)
	check(not d.is_empty() and d.has("eff"), "SheetService.derived")
	eq(int(d["eff"]["ac"]), int(s.doc["ac"]), "service derive = session derive")
	var res := SheetService.resolver(s.doc, d)
	eq(res.call("level"), 3.0, "resolver @level")
	eq(res.call("mod.str"), float(CharCalc.ability_mod(int(s.doc["abilities"]["str"]))), "resolver @mod.str")
	eq(res.call("skill.sleight_of_hand"), float(d["skills"]["sleight-of-hand"]["bonus"]), "resolver @skill.sleight_of_hand")
	eq(res.call("class.fighter"), 3.0, "resolver @class.fighter")
	check(res.call("res.second_wind.max") is float and float(res.call("res.second_wind.max")) >= 2.0, "resolver @res.second_wind.max")
	eq(s.value("calc.carry"), float(int(s.doc["abilities"]["str"]) * 15), "template calc via the session")
	check(res.call("bogus") == null, "unknown ref → null")
	# peek never writes
	var path := App.ws("people", "characters", id + ".json")
	var before := FileAccess.get_file_as_string(path)
	var doc: Dictionary = Campaigns.get_character(id)
	doc["sheet"]["overrides"]["ac"] = {"value": 30, "rule": 0, "origin": "manual", "mode": "pin"}
	var p := SheetService.peek(doc)
	eq(int(p["eff"]["ac"]), 30, "peek applies overrides")
	eq(FileAccess.get_file_as_string(path), before, "peek() never writes the file")
	doc["sheet"]["overrides"].erase("ac")
	var legacy := Model.character("Legacy")
	check(SheetService.peek(legacy).is_empty(), "peek of a character without a sheet → {}")
	check(not legacy["sheet"] is Dictionary or (legacy["sheet"] as Dictionary).is_empty(), "peek does not migrate")
	s.flush()


func test_workspace_switch() -> void:
	var id := fighter("Switch")
	var s := SheetSession.open(id)
	s.flush()
	var old_ws := App.workspace
	var old_file := App.ws("people", "characters", id + ".json")
	s.set_value("sheet.text.bonds", "pending")
	check(s.is_dirty(), "a save is pending")
	var new_ws := old_ws.path_join("other-ws")
	App.set_workspace(new_ws)
	var saved: Variant = Store.read_json(old_file, {})
	eq(str((saved as Dictionary).get("sheet", {}).get("text", {}).get("bonds", "")), "pending", "the pending save went into the OLD workspace")
	check(not FileAccess.file_exists(App.ws("people", "characters", id + ".json")), "nothing written into the new workspace")
	check(s.is_closed(), "workspace switch closes the session")
	check(SheetSession.live(id) == null, "no live session after the switch")
	await wait(0.8)
	check(not FileAccess.file_exists(App.ws("people", "characters", id + ".json")), "no late debounced save into the new workspace")
	App.set_workspace(old_ws)
	check(not Campaigns.get_character(id).is_empty(), "back in the old workspace")
	check(RuleSets.is_installed("dnd5e-2024"), "rules package of the old workspace visible again")
