extends Node
## journalgap-fix round 2 (wave 8): regression tests for the re-review findings
## (docs/reports/fix-input/w8-journalgap.md, round 2):
## 1 a PC whose combatant and token are not linked is ONE creature (no duplicate public entries),
## 2 "back on their feet" followed by a new drop to 0 keeps both entries and logs the second "down",
## 3 death: a non-player token at 0 HP taken off the map died; a player character at 0 HP does not (dying),
##   the hint describes exactly that,
## 4 HP bouncing around a threshold: never the same statement twice in a row, the log changes at most once
##   per HP_REPEAT_SECONDS, and the current state is logged once the window has passed (or the run closes).

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	SessionLog._clock_skew = 0.0
	_test_back_up_then_down()
	await _test_back_up_then_down_play()
	await _test_unlinked_pc_is_one_creature()
	await _test_removed_token_death()
	_test_bounce_final_state()
	await _test_bounce_play_and_close()
	_test_texts()
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	SessionLog._clock_skew = 0.0
	print("journalgap_fix_r2_test: %d failures" % failures)

# ---------------------------------------------------------------- fixtures

func _campaign() -> String:
	_n += 1
	return str(Campaigns.create_campaign("JGF2 %d" % _n)["id"])


func _live(cid: String) -> String:
	var s := Campaigns.create_session(cid, "JGF2 session %d" % _n)
	SessionLog.start(cid, str(s["id"]))
	return str(s["id"])


func _with(cid: String, sid: String, needle: String) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid):
		if str(e["text"]).contains(needle):
			out.append(e)
	return out


func _hp_texts(cid: String, sid: String) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid):
		if str(e["kind"]) in ["hp", "character_down", "death"]:
			out.append(str(e["text"]))
	return out


## A running session whose scene shows a map with the given tokens.
func _scene_with_map(cid: String, tokens: Array) -> Dictionary:
	_n += 1
	var doc := Model.map("JGF2 map", 1600, 1000)
	for t: Dictionary in tokens:
		doc["tokens"].append(t)
	var s := Campaigns.create_session(cid, "JGF2 play %d" % _n)
	s["status"] = "running"
	Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "JGF2 map %d" % _n, {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Hall %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"sid": str(s["id"]), "scene": sc}


func _token(id: String, name: String, kind: String, hp: int, disposition: String = "") -> Dictionary:
	var t := Model.token(name)
	t["id"] = id
	t["kind"] = kind
	t["hp"] = hp
	t["hp_max"] = hp
	t["pos"] = [300 + 60 * _n, 400]
	if not disposition.is_empty():
		t["disposition"] = disposition
	return t

# ---------------------------------------------------------------- 2 back on their feet → down again

func _test_back_up_then_down() -> void:
	var cid := _campaign()
	var sid := _live(cid)
	SessionLog._clock_skew = 70000.0
	var mira := {"id": "mira2", "name": "Mira", "side": "party"}
	SessionLog.hp_event(mira, 20, 0, 20)
	SessionLog._clock_skew += 30.0
	var up := SessionLog.hp_event(mira, 0, 5, 20)       # Healing Word
	SessionLog._clock_skew += 4.0
	var down2 := SessionLog.hp_event(mira, 5, 0, 20)    # the next goblin drops her again
	check(not up.is_empty() and not JournalStore.find_entry(SessionLog.get_log(cid, sid), str(up.get("id", ""))).is_empty(),
		"#2 'back on their feet' stays when she drops again 4 s later")
	check(str(down2.get("text", "")) == "Mira is down", "#2 the second drop to 0 is logged: %s" % [down2])
	check(_with(cid, sid, "Mira is down").size() == 2 and _with(cid, sid, "back on their feet").size() == 1, "#2 two downs + one back up: %s" % [_hp_texts(cid, sid)])
	# even right away (1 s): a drop back to 0 is a new "down", never an undo of the heal
	SessionLog._clock_skew += 60.0
	var up2 := SessionLog.hp_event(mira, 0, 3, 20)
	SessionLog._clock_skew += 1.0
	SessionLog.hp_event(mira, 3, 0, 20)
	check(not up2.is_empty() and _with(cid, sid, "Mira is down").size() == 3 and _with(cid, sid, "back on their feet").size() == 2, "#2 heal + immediate drop: both logged")
	# "down": an exact undo is still a correction — but only within HP_MAJOR_CORRECTION_SECONDS
	var brom := {"id": "brom2", "name": "Brom", "side": "party"}
	SessionLog._clock_skew += 60.0
	var d1 := SessionLog.hp_event(brom, 7, 0, 20)
	SessionLog._clock_skew += 2.0
	check(SessionLog.hp_event(brom, 0, 7, 20).is_empty() and JournalStore.find_entry(SessionLog.get_log(cid, sid), str(d1.get("id", ""))).is_empty(),
		"#2 a misclick (down undone exactly within 2 s) is still taken back")
	SessionLog._clock_skew += 60.0
	var d2 := SessionLog.hp_event(brom, 7, 0, 20)
	SessionLog._clock_skew += SessionLog.HP_MAJOR_CORRECTION_SECONDS + 1.0
	var u2 := SessionLog.hp_event(brom, 0, 7, 20)   # a real heal of exactly the lost HP, 5 s later
	check(str(u2.get("text", "")) == "Brom is back on their feet (7/20 HP)" and not JournalStore.find_entry(SessionLog.get_log(cid, sid), str(d2.get("id", ""))).is_empty(),
		"#2 a heal of exactly the lost HP after the misclick window is real: down kept, back on feet logged (%s)" % [u2])
	SessionLog.end()
	SessionLog._clock_skew = 0.0


## The reviewer's probe A with the real initiative: damage 25 → heal 5 (30 s later) → a hit for 9 (4 s later).
func _test_back_up_then_down_play() -> void:
	var cid := _campaign()
	var s := Campaigns.create_session(cid, "Arena")
	var sid := str(s["id"])
	CampaignOps.start_scene(Campaigns.create_scene(cid, sid, "Arena"))
	await frames(2)
	var ini: PlayInitiative = Play.initiative
	var mira := PlayInitiative.combatant("Mira", "pc")
	mira["hp"] = 20
	mira["hp_max"] = 20
	ini.add(mira)
	await frames(1)
	SessionLog._clock_skew = 71000.0
	ini.damage(str(mira["id"]), 25)
	SessionLog._clock_skew += 30.0
	ini.heal(str(mira["id"]), 5)
	SessionLog._clock_skew += 4.0
	ini.damage(str(mira["id"]), 9)
	await frames(1)
	check(_with(cid, sid, "Mira is down").size() == 2 and _with(cid, sid, "Mira is back on their feet (5/20 HP)").size() == 1,
		"#2 Play: down, back on their feet, down: %s" % [_hp_texts(cid, sid)])
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 1 unlinked combatant + token of one PC

func _test_unlinked_pc_is_one_creature() -> void:
	var cid := _campaign()
	var camp := Campaigns.get_campaign(cid)
	var ch := Model.character("Sera")
	ch["hp"] = 30
	ch["hp_max"] = 30
	Campaigns.save_character(ch)
	var chid := str(ch["id"])
	camp["character_ids"] = [chid]
	Campaigns.save_campaign(camp)
	var a := _scene_with_map(cid, [])
	var sid := str(a["sid"])
	Play.start_scene(a["scene"])
	await frames(2)
	check(SessionLog.live().get("session_id", "") == sid, "#1 live")
	SessionLog.set_hp_event(cid, "recovered", "party", true)   # a stale token copy must not read as "recovered"
	Play.add_party_to_initiative(false)    # Initiative → Party first …
	await frames(1)
	var placed := Play.place_party(Vector2(500, 500))   # … Tokens → Place party afterwards
	await frames(1)
	var comb := Play.initiative.find_by_character(chid)
	# playgap (wave 8) closed journalgap-fix's request: place_party now links the waiting combatant to the new token.
	# Two unlinked copies of one PC still occur (a combatant added by hand), so the fixture unlinks it again.
	check(placed.size() == 1 and str(comb.get("token_id", "")) == str(placed[0]["id"]), "#1 place_party links the combatant (playgap)")
	comb["token_id"] = ""
	var keys := SessionLog.hp_watch.creatures().keys()
	check(keys == ["ch:" + chid], "#1 the watcher sees ONE creature: %s" % [keys])
	SessionLog._clock_skew = 72000.0
	Play.initiative.damage(str(comb["id"]), 16)    # 30 → 14 bloodied (the token still shows 30)
	await frames(1)
	Play.initiative.changed.emit()                 # any other initiative change before the autosave
	await frames(1)
	Play.save_now()                                 # sheet saved → Campaigns.changed(character) → PC token mirrors 14
	await frames(3)
	var bl := _with(cid, sid, "Sera is bloodied")
	check(bl.size() == 1, "#1 one bloodied entry (got %d): %s" % [bl.size(), _hp_texts(cid, sid)])
	check(_with(cid, sid, "Sera has recovered").is_empty(), "#1 the stale token copy (30) is no 'recovered'")
	if bl.size() == 1:
		var refs: Dictionary = (bl[0] as Dictionary)["refs"]
		check(str(refs.get("character", "")) == chid and str(refs.get("token", "")) == str(placed[0]["id"]) and not bool((bl[0] as Dictionary)["gm_only"]),
			"#1 the entry names the character and its token, public: %s" % [refs])
	# the token itself is damaged (Tokens tab: the combatant is not linked, so Play changes token + sheet only)
	SessionLog._clock_skew += 100.0
	Play.token_add_hp(str(placed[0]["id"]), -8)    # 14 → 6: critical
	await frames(1)
	Play.save_now()
	await frames(3)
	check(_with(cid, sid, "Sera is critically wounded (6/30 HP)").size() == 1, "#1 a change of the unlinked token is logged once: %s" % [_hp_texts(cid, sid)])
	SessionLog._clock_skew += 100.0
	Play.initiative.changed.emit()                 # Play mirrors the combatant's 14 back to the sheet …
	await frames(1)
	Play.save_now()
	await frames(3)
	var crit := _with(cid, sid, "Sera is critically wounded").size()
	var bloodied := _with(cid, sid, "Sera is bloodied").size()
	check(crit == 1 and bloodied <= 1, "#1 no flapping between the two copies (critical %d, bloodied %d): %s" % [crit, bloodied, _hp_texts(cid, sid)])
	SessionLog.reset_hp_settings(cid)
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 3 death when taken off the map

func _test_removed_token_death() -> void:
	var cid := _campaign()
	var berta := _token("jgf2-berta", "Berta", "npc", 6, "friendly")
	var kip := _token("jgf2-kip", "Kip", "pc", 8)
	var ogre := _token("jgf2-ogre", "Ogre", "monster", 30)
	var wolf := _token("jgf2-wolf", "Wolf", "monster", 11)
	var bard := _token("jgf2-bard", "Bard", "npc", 9, "friendly")
	var a := _scene_with_map(cid, [berta, kip, ogre, wolf, bard])
	var sid := str(a["sid"])
	Play.start_scene(a["scene"])
	await frames(2)
	SessionLog._clock_skew = 73000.0
	Play.token_add_hp("jgf2-berta", -6)    # friendly NPC down
	SessionLog._clock_skew += 60.0
	Play.remove_token("jgf2-berta")        # taken off the map because she died
	await frames(1)
	var bd := _with(cid, sid, "Berta died")
	check(bd.size() == 1 and not bool((bd[0] as Dictionary)["gm_only"]) and str(((bd[0] as Dictionary)["refs"] as Dictionary).get("token", "")) == "jgf2-berta",
		"#3 friendly NPC at 0 HP taken off the map: 'Berta died' (party, public): %s" % [_hp_texts(cid, sid)])
	# a player character at 0 HP is dying, not dead: removing the token is no death
	SessionLog._clock_skew += 60.0
	Play.token_add_hp("jgf2-kip", -8)
	SessionLog._clock_skew += 60.0
	Play.remove_token("jgf2-kip")
	await frames(1)
	check(_with(cid, sid, "Kip is down").size() == 1 and _with(cid, sid, "Kip died").is_empty(), "#3 a PC token at 0 HP removed: down, but no death")
	# a creature with hit points left that is removed did not die
	SessionLog._clock_skew += 60.0
	Play.remove_token("jgf2-bard")
	await frames(1)
	check(_with(cid, sid, "Bard").is_empty() or _with(cid, sid, "Bard died").is_empty(), "#3 a healthy token removed: no death")
	# enemies: death off by default (Play logs "defeated"); switched on → GM-only death
	SessionLog._clock_skew += 60.0
	Play.token_add_hp("jgf2-wolf", -11)
	SessionLog._clock_skew += 60.0
	Play.remove_token("jgf2-wolf")
	await frames(1)
	check(_with(cid, sid, "Wolf died").is_empty(), "#3 enemy death is off by default")
	SessionLog.set_hp_event(cid, "death", "enemies", true)
	SessionLog._clock_skew += 60.0
	Play.token_add_hp("jgf2-ogre", -30)
	SessionLog._clock_skew += 60.0
	Play.remove_token("jgf2-ogre")
	await frames(1)
	var od := _with(cid, sid, "Ogre died")
	check(od.size() == 1 and bool((od[0] as Dictionary)["gm_only"]), "#3 enemy death switched on: one GM-only 'Ogre died'")
	SessionLog.reset_hp_settings(cid)
	# the rule itself
	check(JournalHpWatch.removal_is_death({"id": "t", "kind": "npc"}) and not JournalHpWatch.removal_is_death({"id": "t", "kind": "pc"})
		and not JournalHpWatch.removal_is_death({"id": "t", "kind": "npc", "character_id": "c1"}) and not JournalHpWatch.removal_is_death({"id": "", "kind": "monster"}),
		"#3 removal_is_death: non-player tokens only")
	# a PC marked dead in the initiative list (Kill) still logs death
	var pc := PlayInitiative.combatant("Dara", "pc")
	pc["hp"] = 10
	pc["hp_max"] = 10
	Play.initiative.add(pc)
	await frames(1)
	SessionLog._clock_skew += 60.0
	Play.initiative.damage(str(pc["id"]), 10)
	SessionLog._clock_skew += 60.0
	Play.initiative.set_dead(str(pc["id"]), true)
	await frames(1)
	check(_with(cid, sid, "Dara died").size() == 1, "#3 Kill in the initiative list → death")
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 4 sustained bounce

func _test_bounce_final_state() -> void:
	var cid := _campaign()
	var sid := _live(cid)
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	SessionLog._clock_skew = 74000.0
	var kai := {"id": "kai", "name": "Kai", "side": "party"}
	var times: Array = []   # [unix, text] of every logged HP entry
	var hp := 20
	for i in 8:
		var to := 10
		var e := SessionLog.hp_event(kai, hp, to, 20)
		hp = to
		if not e.is_empty():
			times.append([SessionLog._now(), str(e["text"])])
		SessionLog._clock_skew += 15.0
		e = SessionLog.hp_event(kai, hp, 11, 20)
		hp = 11
		if not e.is_empty():
			times.append([SessionLog._now(), str(e["text"])])
		SessionLog._clock_skew += 15.0
	var texts := _hp_texts(cid, sid)
	# never the same statement twice in a row
	var repeated := false
	for i in range(1, texts.size()):
		if texts[i] == texts[i - 1]:
			repeated = true
	check(not repeated, "#4 a sustained bounce never repeats the same statement in a row: %s" % [texts])
	check(texts.size() <= 4, "#4 4 minutes of bouncing every 15 s: at most one change per 90 s (%d entries): %s" % [texts.size(), texts])
	check(SessionLog._hp_timer != null and not SessionLog._hp_timer.is_stopped(), "#4 a held-back final state arms the catch-up timer")
	# the window passes: the current state (11/20, above half) is logged
	SessionLog._clock_skew += SessionLog.HP_REPEAT_SECONDS
	SessionLog.hp_catch_up()
	texts = _hp_texts(cid, sid)
	check(not texts.is_empty() and str(texts[-1]) == "Kai has recovered (11/20 HP)", "#4 the log ends with the current state: %s" % [texts])
	check(SessionLog._hp_timer.is_stopped(), "#4 nothing held back → the timer is idle")
	# a held-back state that no longer holds is not logged
	var n := texts.size()
	SessionLog._clock_skew += 300.0
	SessionLog.hp_event(kai, 11, 10, 20)   # bloodied (logged: the last entry is recovered, > 90 s ago)
	SessionLog._clock_skew += 10.0
	SessionLog.hp_event(kai, 10, 11, 20)   # recovered within 90 s → held back
	SessionLog._clock_skew += 10.0
	SessionLog.hp_event(kai, 11, 10, 20)   # back to bloodied: the log already says so
	SessionLog._clock_skew += SessionLog.HP_REPEAT_SECONDS
	SessionLog.hp_catch_up()
	texts = _hp_texts(cid, sid)
	check(texts.size() == n + 1 and str(texts[-1]) == "Kai is bloodied (10/20 HP)", "#4 a reversal that did not last is never logged: %s" % [texts.slice(n)])
	# a switched-off opposite event is not caught up either, and does not block a later real bloodied
	SessionLog.set_hp_event(cid, "recovered", "party", false)
	SessionLog._clock_skew += 300.0
	SessionLog.hp_event(kai, 10, 20, 20)   # full heal (recovered off)
	SessionLog._clock_skew += 300.0
	var again := SessionLog.hp_event(kai, 20, 10, 20)
	check(str(again.get("text", "")) == "Kai is bloodied (10/20 HP)", "#4 a later real bloodied after an unlogged recovery counts: %s" % [again])
	SessionLog.reset_hp_settings(cid)
	SessionLog.end()
	SessionLog._clock_skew = 0.0


## The reviewer's probe C with the real initiative; leaving Play writes the held-back current state at once.
func _test_bounce_play_and_close() -> void:
	var cid := _campaign()
	var s := Campaigns.create_session(cid, "Bounce")
	var sid := str(s["id"])
	CampaignOps.start_scene(Campaigns.create_scene(cid, sid, "Arena"))
	await frames(2)
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	var kai := PlayInitiative.combatant("Kai", "pc")
	kai["hp"] = 20
	kai["hp_max"] = 20
	Play.initiative.add(kai)
	await frames(1)
	SessionLog._clock_skew = 75000.0
	for i in 8:
		Play.initiative.damage(str(kai["id"]), 1 if i > 0 else 10)
		SessionLog._clock_skew += 15.0
		Play.initiative.heal(str(kai["id"]), 1)
		SessionLog._clock_skew += 15.0
	await frames(1)
	var before := _hp_texts(cid, sid)
	check(_with(cid, sid, "Kai is bloodied").size() <= 2, "#4 Play bounce: bloodied at most twice in 4 min: %s" % [before])
	Play.stop()    # leaving Play pauses the log: the held-back state is written first
	await frames(2)
	var after := _hp_texts(cid, sid)
	check(not after.is_empty() and str(after[-1]) == "Kai has recovered (11/20 HP)", "#4 closing the run logs the current state: %s" % [after])
	SessionLog.reset_hp_settings(cid)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 3 + 4 texts

func _test_texts() -> void:
	var hint := str(JournalHp.HINTS["death"])
	check(not hint.contains("because it died") and hint.contains("initiative list") and hint.contains("non-player"), "#3 the death hint says what really happens: " + hint)
	var p := JournalHpSettings.new()
	p.setup("")
	add_child(p)
	var all := ""
	for c in p.get_children():
		if c is Label:
			all += (c as Label).text + "\n"
	check(not all.contains("logged only once") and all.contains("at most once every 90 seconds"), "#4 the dialog text is honest about the bounce rule: " + all)
	p.queue_free()
	I18n.setup("de")
	var de := I18n.t(str(JournalHp.HINTS["death"]))
	check(de != hint and de.contains("Initiativeliste"), "#3 German death hint: " + de)
	I18n.setup("en")
