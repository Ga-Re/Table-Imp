extends Node
## Package 4, "Start a fight": who the window offers (CombatStart.candidates) and what "Fight!" does (CombatStart.begin).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/combat_start_test.gd

var failures := 0
var _n := 0
var _creature_id := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	var cr: Dictionary = Library.create_item("creature", "Goblin", {"doc": {"name": "Goblin", "abilities": {"dex": 14}, "init_bonus": 2, "hp": 7, "ac": 15}})
	_creature_id = str(cr["id"])
	await _seen_rules()
	await _selection_rules()
	await _bonus_rules()
	await _existing_combatants()
	await _no_map_and_no_party()
	if has_method("_task2"):
		await call("_task2")
	Play.stop()


# ---------------------------------------------------------------- fixtures

## Two rooms split by a wall at x = 800. Left: the party marker, Goblin A, a hidden Ogre, a neutral Merchant.
## Right (behind the wall): Goblin B.
func _map_doc() -> Dictionary:
	var doc := Model.map("Fight", 1600, 1000)
	doc["fog"]["mode"] = "vision"
	var w := Model.wall()
	w["points"] = [[800, 0], [800, 1000]]
	doc["walls"].append(w)
	var m := Model.token("Party")
	m["id"] = "marker1"
	m["kind"] = "marker"
	m["pos"] = [300, 500]
	doc["tokens"].append(m)
	doc["tokens"].append(_tok("gob_a", "Goblin A", "monster", "hostile", [550, 650]))
	doc["tokens"].append(_tok("gob_b", "Goblin B", "monster", "hostile", [1250, 450]))
	var ogre := _tok("ogre", "Ogre", "monster", "hostile", [450, 250])
	ogre["hidden"] = true
	doc["tokens"].append(ogre)
	doc["tokens"].append(_tok("merchant", "Merchant", "npc", "neutral", [600, 300]))
	return doc


func _tok(id: String, name: String, kind: String, disp: String, pos: Array) -> Dictionary:
	var t := Model.token(name)
	t["id"] = id
	t["kind"] = kind
	t["disposition"] = disp
	t["pos"] = pos
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	if name.begins_with("Goblin"):
		t["creature_id"] = _creature_id
	return t


## A running scene on a fresh map, campaign with Ada (init bonus 2) and Bo.
func _start(with_party: bool = true, with_map: bool = true) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("Fight campaign %d" % _n)
	if with_party:
		for nm in ["Ada", "Bo"]:
			var ch := Model.character(nm)
			ch["init_bonus"] = 2 if nm == "Ada" else 0
			Campaigns.save_character(ch)
			(c["character_ids"] as Array).append(ch["id"])
		Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "S")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Scene %d" % _n)
	if with_map:
		var item: Dictionary = Library.create_item("map", "Fight map %d" % _n, {"doc": _map_doc()})
		sc["map_id"] = str(item["id"])
	else:
		var e := Model.encounter_entry("Wolf")
		e["count"] = 2
		e["init_bonus"] = 2
		sc["encounter"] = [e]
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await _frames(4)
	if Play.has_map():
		Play.view.flush_updates()
		await _frames(2)
		Play.view.flush_updates()
	Play.initiative.clear()
	Play.clear_selection()
	return {"campaign": c, "scene": sc}


static func names(rows: Array) -> Array:
	var out: Array = []
	for r: Dictionary in rows:
		out.append(str(r["name"]))
	out.sort()
	return out


static func row(rows: Array, name: String) -> Dictionary:
	for r: Dictionary in rows:
		if str(r["name"]) == name:
			return r
	return {}


# ---------------------------------------------------------------- task 1: candidates

func _seen_rules() -> void:
	await _start()
	var rows := CombatStart.candidates()
	check(names(rows["party"]) == ["Ada", "Bo"], "party = the campaign's characters (%s)" % str(names(rows["party"])))
	check((rows["party"] as Array).all(func(r: Dictionary) -> bool: return bool(r["checked"]) and str(r["value"]).is_empty()), "party rows checked, fields empty")
	check(names(rows["enemies"]) == ["Goblin A"], "enemies = what the party sees (%s)" % str(names(rows["enemies"])))
	check(bool(row(rows["enemies"], "Goblin A").get("checked", false)), "seen enemy is checked")
	var more := names(rows["more"])
	check(more.has("Goblin B") and more.has("Ogre") and more.has("Merchant"), "more = unseen, hidden and neutral (%s)" % str(more))
	check((rows["more"] as Array).all(func(r: Dictionary) -> bool: return not bool(r["checked"])), "more rows unchecked")
	check(bool(row(rows["more"], "Ogre").get("hidden", false)), "the hidden ogre is marked hidden")
	check(not more.has("Party"), "the party marker is never offered")


func _selection_rules() -> void:
	await _start()
	var pc_ids: Array = []
	for t: Dictionary in Play.tokens():
		if str(t["kind"]) == "pc":
			pc_ids.append(str(t["id"]))
	check(pc_ids.size() == 2, "both PCs have tokens (%d)" % pc_ids.size())
	Play.select_tokens([pc_ids[0], "gob_b", "merchant"])
	var rows := CombatStart.candidates()
	check(names(rows["enemies"]) == ["Goblin B", "Merchant"], "a selection: its enemies and NPCs (%s)" % str(names(rows["enemies"])))
	check(names(rows["party"]) == ["Ada", "Bo"], "a selected PC is not doubled (%s)" % str(names(rows["party"])))
	check(names(rows["more"]).has("Goblin A"), "the unselected seen goblin is under more")
	Play.clear_selection()


func _bonus_rules() -> void:
	await _start()
	check(CombatStart.creature_bonus(Play.find_token("gob_a")) == 2, "a token of a dex-14 creature: +2 (%d)" % CombatStart.creature_bonus(Play.find_token("gob_a")))
	var e := Model.encounter_entry("Orc")
	e["init_bonus"] = 5
	check(CombatStart.creature_bonus(e) == 5, "an entry's own init bonus counts")
	check(CombatStart.creature_bonus(Play.find_token("merchant")) == 0, "a token without creature: +0")
	check(CombatStart.is_enemy(Play.find_token("gob_a")) and CombatStart.is_enemy(Play.find_token("ogre")), "monsters are enemies")
	check(not CombatStart.is_enemy(Play.find_token("merchant")) and not CombatStart.is_enemy(Play.find_token("marker1")), "neutral NPC and marker are not")
	var pc: Dictionary = {}
	for t: Dictionary in Play.tokens():
		if str(t["kind"]) == "pc":
			pc = t.duplicate()
	pc["disposition"] = "hostile"
	check(not CombatStart.is_enemy(pc), "a PC is never an enemy, even hostile")


func _existing_combatants() -> void:
	await _start()
	PlayTools.token_to_initiative(Play.find_token("gob_a"))
	Play.initiative.add(PlayInitiative.combatant("Ghost", "monster"))
	var rat := PlayInitiative.combatant("Rat", "monster")
	rat["dead"] = true
	Play.initiative.add(rat)
	var rows := CombatStart.candidates()
	var en := names(rows["enemies"])
	check(en.count("Goblin A") == 1, "a linked token appears once (%s)" % str(en))
	check(en.has("Ghost") and bool(row(rows["enemies"], "Ghost")["checked"]), "a hand-added combatant is offered, checked")
	check(not en.has("Rat") and not names(rows["more"]).has("Rat"), "a dead combatant is not offered")
	check(not str(row(rows["enemies"], "Goblin A").get("combatant_id", "")).is_empty(), "the goblin row knows its combatant")


func _no_map_and_no_party() -> void:
	await _start(false, false)
	var rows := CombatStart.candidates()
	check((rows["party"] as Array).is_empty(), "no characters: an empty party")
	check((rows["enemies"] as Array).size() == 1 and str((rows["enemies"][0] as Dictionary)["type"]) == "entry", "no map: the scene's encounter entry")
	check(str((rows["enemies"][0] as Dictionary)["name"]).contains("Wolf"), "the entry row names the wolf")
	check((rows["more"] as Array).is_empty(), "no map: nothing more")


# ---------------------------------------------------------------- task 2: begin

func _task2() -> void:
	await _typed_values_exact()
	await _empty_is_rolled()
	await _invalid_field_blocks()
	await _enemy_bonus()
	await _group_roll()
	await _unchecked_and_dead_removed()
	await _no_duplicates()
	await _hidden_ambush()
	await _context_menu_bonus()
	await _entries_without_map()
	await _guest_pc_kept()
	await _no_map_no_duplicates()
	await _party_fields_empty()


func _set_value(rows: Dictionary, name: String, value: String) -> void:
	row(rows["party"], name)["value"] = value


func _pc(name: String) -> Dictionary:
	for c: Dictionary in Play.initiative.combatants:
		if str(c["kind"]) == "pc" and str(c["name"]) == name:
			return c
	return {}


func _of_token(tid: String) -> Array:
	return Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c.get("token_id", "")) == tid)


func _typed_values_exact() -> void:
	await _start()
	var rows := CombatStart.candidates()
	_set_value(rows, "Ada", "17")
	_set_value(rows, "Bo", "12,5")
	check(CombatStart.begin(rows), "begin succeeds")
	check(is_equal_approx(float(_pc("Ada").get("init", 0.0)), 17.0), "Ada keeps the typed 17 (%s)" % str(_pc("Ada").get("init")))
	check(is_equal_approx(float(_pc("Bo").get("init", 0.0)), 12.5), "Bo keeps 12,5 (%s)" % str(_pc("Bo").get("init")))
	check(Play.initiative.round_no == 1 and Play.initiative.turn == 0, "round 1, first turn")
	var top := float(Play.initiative.combatants[0]["init"])
	check(Play.initiative.combatants.all(func(c: Dictionary) -> bool: return float(c["init"]) <= top), "sorted, highest first")
	check(not str(_pc("Ada").get("token_id", "")).is_empty(), "Ada is linked to her token")
	check(_of_token("gob_a").size() == 1, "the seen goblin joined")
	check(_of_token("gob_b").is_empty() and _of_token("ogre").is_empty(), "unseen and hidden enemies did not join")
	check(CombatStart.parse_init("-1") is float and is_equal_approx(CombatStart.parse_init("-1"), -1.0), "-1 is a valid value")
	check(CombatStart.parse_init("12.5") is float and CombatStart.parse_init("") == null and CombatStart.parse_init("x") is bool, "parse: dot, empty = roll, text = invalid")


func _empty_is_rolled() -> void:
	await _start()
	Play.initiative.rng.seed = 7
	var rows := CombatStart.candidates()
	check(CombatStart.begin(rows), "begin with empty fields")
	var ada := _pc("Ada")
	check(bool(ada.get("rolled", false)) and float(ada["init"]) >= 3.0 and float(ada["init"]) <= 22.0, "an empty field is rolled d20 + 2 (%s)" % str(ada.get("init")))
	check(not str(ada.get("init_roll", "")).is_empty(), "the roll is shown")


func _invalid_field_blocks() -> void:
	await _start()
	var rows := CombatStart.candidates()
	_set_value(rows, "Ada", "12a")
	check(CombatStart.invalid_rows(rows) == [0], "the invalid field is found (%s)" % str(CombatStart.invalid_rows(rows)))
	check(not CombatStart.begin(rows), "begin refuses")
	check(Play.initiative.combatants.is_empty() and Play.initiative.round_no == 0, "nothing changed")
	row(rows["party"], "Ada")["checked"] = false
	check(CombatStart.invalid_rows(rows).is_empty(), "an unchecked row does not block")


func _enemy_bonus() -> void:
	await _start()
	check(CombatStart.begin(CombatStart.candidates()), "begin")
	var g: Array = _of_token("gob_a")
	check(g.size() == 1 and int((g[0] as Dictionary)["init_bonus"]) == 2, "the goblin rolls with its creature's +2")
	check(g.size() == 1 and float((g[0] as Dictionary)["init"]) >= 3.0 and not str((g[0] as Dictionary).get("init_roll", "")).is_empty(), "rolled d20 + 2")


func _group_roll() -> void:
	var before: Variant = App.get_setting("play_group_init", false)
	for together: bool in [true, false]:
		App.set_setting("play_group_init", together)
		await _start()
		Play.select_tokens(["gob_a", "gob_b"])
		var rows := CombatStart.candidates()
		Play.clear_selection()
		var tried := 0
		var same := true
		while tried < 6:
			tried += 1
			Play.initiative.clear()
			check(CombatStart.begin(rows), "begin (%s)" % together)
			var a := float((_of_token("gob_a")[0] as Dictionary)["init"])
			var b := float((_of_token("gob_b")[0] as Dictionary)["init"])
			same = is_equal_approx(a, b)
			if together or not same:
				break
		check(same == together, "same creature, group roll %s: equal = %s" % [together, same])
	App.set_setting("play_group_init", before)


func _unchecked_and_dead_removed() -> void:
	await _start()
	Play.initiative.add(PlayInitiative.combatant("Ghost", "monster"))
	var spirit := PlayInitiative.combatant("Spirit", "monster")
	spirit["init"] = 11.0
	spirit["rolled"] = true
	Play.initiative.add(spirit)
	var rat := PlayInitiative.combatant("Rat", "monster")
	rat["dead"] = true
	Play.initiative.add(rat)
	var rows := CombatStart.candidates()
	row(rows["enemies"], "Ghost")["checked"] = false
	check(CombatStart.begin(rows), "begin")
	var names_now: Array = Play.initiative.combatants.map(func(c: Dictionary) -> String: return str(c["name"]))
	check(not names_now.has("Ghost"), "an unchecked combatant leaves the list")
	check(not names_now.has("Rat"), "a dead combatant from before leaves the list")
	var sp: Array = Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c["name"]) == "Spirit")
	check(sp.size() == 1 and is_equal_approx(float((sp[0] as Dictionary)["init"]), 11.0), "a checked combatant keeps its value")


func _no_duplicates() -> void:
	await _start()
	PlayTools.token_to_initiative(Play.find_token("gob_a"))
	check(CombatStart.begin(CombatStart.candidates()), "begin")
	check(_of_token("gob_a").size() == 1, "a goblin already in the list is there once (%d)" % _of_token("gob_a").size())
	check(Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c["kind"]) == "pc").size() == 2, "each PC once")


func _hidden_ambush() -> void:
	await _start()
	var rows := CombatStart.candidates()
	row(rows["more"], "Ogre")["checked"] = true
	check(CombatStart.begin(rows), "begin")
	var o: Array = _of_token("ogre")
	check(o.size() == 1 and bool((o[0] as Dictionary)["hidden"]), "a hidden ambusher joins hidden on the player list")


func _context_menu_bonus() -> void:
	await _start()
	PlayTools.token_to_initiative(Play.find_token("gob_a"))
	var g: Array = _of_token("gob_a")
	check(g.size() == 1 and int((g[0] as Dictionary)["init_bonus"]) == 2 and not str((g[0] as Dictionary).get("init_roll", "")).is_empty(), "the token menu rolls with the creature's bonus too")


func _entries_without_map() -> void:
	await _start(true, false)
	check(CombatStart.begin(CombatStart.candidates()), "begin without map")
	var wolves: Array = Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c["name"]).begins_with("Wolf"))
	check(wolves.size() == 2, "the encounter's two wolves joined (%d)" % wolves.size())
	check(Play.initiative.round_no == 1, "round 1")


# ---------------------------------------------------------------- review fixes

## A player character added by hand (a guest, not in the campaign) stays in the fight with its value.
func _guest_pc_kept() -> void:
	await _start()
	var g := PlayInitiative.combatant("Guest", "pc")
	g["init"] = 13.0
	g["rolled"] = true
	Play.initiative.add(g)
	var rows := CombatStart.candidates()
	var gr := row(rows["party"], "Guest")
	check(not gr.is_empty() and bool(gr["checked"]) and str(gr["type"]) == "combatant", "a hand-added PC is offered in the party, checked")
	check(CombatStart.begin(rows), "begin")
	var left: Array = Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c["name"]) == "Guest")
	check(left.size() == 1 and is_equal_approx(float((left[0] as Dictionary)["init"]), 13.0), "the guest stays with its 13")


## Without a map: enemies of the encounter already in the list (alive or dead) are not added again.
func _no_map_no_duplicates() -> void:
	await _start(true, false)
	for e: Dictionary in Play.active_scene().get("encounter", []):
		Play.spawn_entry(e, false, true)
	check(Play.initiative.combatants.size() == 2, "the encounter's wolves are in the list (%d)" % Play.initiative.combatants.size())
	var rows := CombatStart.candidates()
	check((rows["enemies"] as Array).filter(func(r: Dictionary) -> bool: return str(r["type"]) == "entry").is_empty(), "the entry is not offered again")
	check(CombatStart.begin(rows), "begin")
	var wolves: Array = Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return str(c["name"]).begins_with("Wolf"))
	check(wolves.size() == 2, "still two wolves (%d)" % wolves.size())
	Play.initiative.stop()
	for c: Dictionary in wolves:
		c["dead"] = true
	rows = CombatStart.candidates()
	check((rows["enemies"] as Array).is_empty(), "dead wolves of the encounter do not come back (%d rows)" % (rows["enemies"] as Array).size())


## Every new fight: the players roll again – the party's fields start empty, even after an earlier fight.
func _party_fields_empty() -> void:
	await _start()
	var rows := CombatStart.candidates()
	_set_value(rows, "Ada", "14")
	CombatStart.begin(rows)
	Play.initiative.stop()
	rows = CombatStart.candidates()
	check(str(row(rows["party"], "Ada")["value"]).is_empty(), "after an earlier fight Ada's field is empty again (%s)" % str(row(rows["party"], "Ada")["value"]))
