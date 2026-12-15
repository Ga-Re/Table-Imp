extends Node
## journalgap-fix (wave 8): regression tests for the review findings on journalgap
## (docs/reports/fix-input/w8-journalgap.md):
## 1 the HP event settings apply in the running app (the journal watches Play itself; legacy Play entries
##   suppressed), 2 a switched-off most severe threshold falls back to an enabled one it crossed,
## 3 a hidden PC going down stays GM only (exports / summaries), 4 friendly NPCs count as party,
## 5 a real heal right after "down" is logged and keeps the "down" (only an exact undo takes it back),
## 6 a paused session survives an app restart (Play dock can still end it), 7 dock rows show the full text.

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
	_test_side_of()
	_test_fallback()
	_test_major_undo()
	await _test_play_settings_apply()
	await _test_play_tokens_and_hidden()
	await _test_play_reload_no_events()
	await _test_restart_keeps_pause()
	await _test_panel_rows()
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	SessionLog._clock_skew = 0.0
	print("journalgap_fix_test: %d failures" % failures)

# ---------------------------------------------------------------- fixtures

func _campaign() -> String:
	_n += 1
	return str(Campaigns.create_campaign("JGF %d" % _n)["id"])


func _live(cid: String) -> String:
	var s := Campaigns.create_session(cid, "JGF session %d" % _n)
	SessionLog.start(cid, str(s["id"]))
	return str(s["id"])


func _texts(cid: String, sid: String, from: int = 0) -> Array:
	var out: Array = []
	var es: Array = SessionLog.entries(cid, sid)
	for i in range(from, es.size()):
		out.append(str(es[i]["text"]))
	return out


func _with(cid: String, sid: String, needle: String) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid):
		if str(e["text"]).contains(needle):
			out.append(e)
	return out


## A running session with a scene that shows a map: Ogre (monster token, hidden = false), a friendly NPC
## token "Berta", a PC token "Kip" (no initiative), the party marker.
func _scene_with_map(cid: String) -> Dictionary:
	var doc := Model.map("JGF map", 1600, 1000)
	var ogre := Model.token("Ogre")
	ogre["id"] = "jgf-ogre"
	ogre["kind"] = "monster"
	ogre["hp"] = 40
	ogre["hp_max"] = 40
	ogre["pos"] = [1200, 500]
	doc["tokens"].append(ogre)
	var berta := Model.token("Berta")
	berta["id"] = "jgf-berta"
	berta["kind"] = "npc"
	berta["disposition"] = "friendly"
	berta["hp"] = 12
	berta["hp_max"] = 12
	berta["pos"] = [400, 500]
	doc["tokens"].append(berta)
	var kip := Model.token("Kip")
	kip["id"] = "jgf-kip"
	kip["kind"] = "pc"
	kip["hp"] = 8
	kip["hp_max"] = 8
	kip["pos"] = [450, 500]
	doc["tokens"].append(kip)
	var marker := Model.token("Party")
	marker["id"] = "jgf-marker"
	marker["kind"] = "marker"
	marker["pos"] = [350, 450]
	doc["tokens"].append(marker)
	var s := Campaigns.create_session(cid, "JGF play %d" % _n)
	s["status"] = "running"
	Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "JGF map %d" % _n, {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Bridge %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"sid": str(s["id"]), "scene": sc}

# ---------------------------------------------------------------- 4 friendly NPCs

func _test_side_of() -> void:
	check(JournalHp.side_of({"kind": "npc", "disposition": "friendly"}) == "party", "#4 friendly NPC = party")
	check(JournalHp.side_of({"kind": "npc", "disposition": "neutral"}) == "enemies", "#4 neutral NPC = enemies (GM only)")
	check(JournalHp.side_of({"kind": "npc", "disposition": "hostile"}) == "enemies", "#4 hostile NPC = enemies")
	check(JournalHp.side_of({"kind": "pc", "disposition": "hostile"}) == "party", "#4 a pc is party whatever its ring")
	check(JournalHp.side_of({"kind": "monster", "disposition": "friendly"}) == "enemies", "#4 'Enemy' tokens keep the default friendly ring: still enemies")
	check(JournalHp.side_of({"side": "enemy", "kind": "npc", "disposition": "friendly"}) == "enemies", "#4 an explicit side wins")
	check(JournalHp.side_of("friendly") == "party", "#4 side string friendly")

# ---------------------------------------------------------------- 2 fallback

func _test_fallback() -> void:
	var cid := _campaign()
	var sid := _live(cid)
	SessionLog._clock_skew = 10000.0
	check(JournalHp.crossed(0, 2) == ["critical", "bloodied"] and JournalHp.crossed(1, 2) == ["critical"], "#2 crossed() most severe first")
	check(JournalHp.crossed(0, 3) == ["down"] and JournalHp.crossed(3, 0) == ["back_up", "recovered"] and JournalHp.crossed(2, 1) == [], "#2 crossed(): no fallback from down")
	SessionLog.set_hp_event(cid, "critical", "party", false)
	var a := SessionLog.hp_event({"id": "pcA", "name": "Aria", "side": "party"}, 20, 4, 20)
	check(str(a.get("text", "")) == "Aria is bloodied (4/20 HP)", "#2 party critical off: the crossed bloodied is logged: %s" % [a])
	SessionLog.reset_hp_settings(cid)
	var o := SessionLog.hp_event({"id": "ogre", "name": "Ogre", "side": "enemy"}, 59, 3, 59)
	check(str(o.get("text", "")) == "Ogre is bloodied (3/59 HP)" and bool(o.get("gm_only", false)), "#2 enemy defaults: a big hit logs bloodied (GM only): %s" % [o])
	SessionLog._clock_skew += 300.0
	check(SessionLog.hp_event({"id": "ogre", "name": "Ogre", "side": "enemy"}, 3, 20, 59).is_empty(), "#2 healing to band 1 is no event")
	check(SessionLog.hp_event({"id": "gob", "name": "Goblin", "side": "enemy"}, 30, 0, 30).is_empty(), "#2 enemy at 0: no fallback from down (defeated covers it)")
	# the fallback respects the repeat window
	SessionLog.set_hp_event(cid, "critical", "party", false)
	SessionLog._clock_skew += 300.0
	var b1 := SessionLog.hp_event({"id": "pcB", "name": "Bo", "side": "party"}, 20, 10, 20)
	SessionLog._clock_skew += 20.0
	SessionLog.hp_event({"id": "pcB", "name": "Bo", "side": "party"}, 10, 12, 20)
	SessionLog._clock_skew += 20.0
	var b2 := SessionLog.hp_event({"id": "pcB", "name": "Bo", "side": "party"}, 12, 3, 20)
	check(not b1.is_empty() and b2.is_empty(), "#2 fallback bloodied is not repeated within the repeat window")
	# back on their feet switched off → recovered when healed above half
	SessionLog.reset_hp_settings(cid)
	SessionLog.set_hp_event(cid, "back_up", "party", false)
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	SessionLog._clock_skew += 300.0
	SessionLog.hp_event({"id": "pcC", "name": "Cy", "side": "party"}, 10, 0, 10)
	SessionLog._clock_skew += 30.0
	var up := SessionLog.hp_event({"id": "pcC", "name": "Cy", "side": "party"}, 0, 9, 10)
	check(str(up.get("text", "")) == "Cy has recovered (9/10 HP)", "#2 back_up off → recovered: %s" % [up])
	SessionLog.reset_hp_settings(cid)
	SessionLog.end()
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 5 major undo

func _test_major_undo() -> void:
	var cid := _campaign()
	var sid := _live(cid)
	SessionLog._clock_skew = 20000.0
	var brom := {"id": "brom", "name": "Brom", "side": "party"}
	SessionLog.hp_event(brom, 20, 10, 20)
	SessionLog._clock_skew += 30.0
	var down := SessionLog.hp_event(brom, 10, 0, 20)
	SessionLog._clock_skew += 6.0
	var up := SessionLog.hp_event(brom, 0, 7, 20)   # Healing Word right after the knock-out
	check(str(up.get("text", "")) == "Brom is back on their feet (7/20 HP)", "#5 a real heal 6 s after down is logged: %s" % [up])
	check(not JournalStore.find_entry(SessionLog.get_log(cid, sid), str(down.get("id", ""))).is_empty(), "#5 the down entry stays")
	# an exact undo (the HP from before the change) is still a correction
	SessionLog._clock_skew += 60.0
	var d2 := SessionLog.hp_event(brom, 7, 0, 20)
	SessionLog._clock_skew += 3.0
	check(SessionLog.hp_event(brom, 0, 7, 20).is_empty(), "#5 exact undo → no back-on-feet entry")
	check(JournalStore.find_entry(SessionLog.get_log(cid, sid), str(d2.get("id", ""))).is_empty(), "#5 exact undo takes the down back")
	# after another change the old entry can no longer be undone (only the very next change can)
	SessionLog._clock_skew += 60.0
	var d3 := SessionLog.hp_event(brom, 7, 0, 20)
	SessionLog._clock_skew += 2.0
	var u3 := SessionLog.hp_event(brom, 0, 3, 20)
	SessionLog._clock_skew += 2.0
	SessionLog.hp_event(brom, 3, 1, 20)
	SessionLog._clock_skew += 2.0
	var d4 := SessionLog.hp_event(brom, 1, 0, 20)
	check(not u3.is_empty() and not d4.is_empty() and not JournalStore.find_entry(SessionLog.get_log(cid, sid), str(d3.get("id", ""))).is_empty(),
		"#5 down → heal → hit → down: nothing taken back")
	# a dead mark cleared right away is a correction
	var cara := {"id": "cara", "name": "Cara", "side": "party"}
	SessionLog._clock_skew += 60.0
	var death := SessionLog.death_event({"id": "cara", "name": "Cara", "side": "party", "hp": 0, "hp_max": 10})
	SessionLog._clock_skew += 2.0
	SessionLog.hp_event(cara, 0, 1, 10)
	check(not death.is_empty() and JournalStore.find_entry(SessionLog.get_log(cid, sid), str(death["id"])).is_empty(), "#5 death mark undone → entry taken back")
	# the same change reported twice (watcher + a direct call) is logged once
	SessionLog._clock_skew += 200.0
	var dup1 := SessionLog.hp_event({"id": "dup", "name": "Dee", "side": "party"}, 20, 9, 20)
	var dup2 := SessionLog.hp_event({"id": "dup", "name": "Dee", "side": "party"}, 20, 9, 20)
	check(not dup1.is_empty() and dup2.is_empty() and _with(cid, sid, "Dee").size() == 1, "same change twice → one entry")
	SessionLog.end()
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 1 + 3: Play wiring (initiative)

func _test_play_settings_apply() -> void:
	var cid := _campaign()
	var s := Campaigns.create_session(cid, "Arena session")
	var sid := str(s["id"])
	var sc := Campaigns.create_scene(cid, sid, "Arena")
	CampaignOps.start_scene(sc)
	await frames(2)
	check(SessionLog.live().get("session_id", "") == sid, "#1 live with Play")
	check(SessionLog.hp_watch != null and SessionLog.hp_watch.active, "#1 the journal's HP watcher is connected to Play")
	SessionLog.set_hp_event(cid, "bloodied", "party", false)
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	var ini: PlayInitiative = Play.initiative
	var pc := PlayInitiative.combatant("Mira", "pc")
	pc["hp"] = 20
	pc["hp_max"] = 20
	ini.add(pc)
	var hurt := PlayInitiative.combatant("Scout", "npc")
	hurt["hp"] = 2
	hurt["hp_max"] = 10
	ini.add(hurt)
	var hid := PlayInitiative.combatant("Shade", "pc")
	hid["hp"] = 10
	hid["hp_max"] = 10
	hid["hidden"] = true
	ini.add(hid)
	var orc := PlayInitiative.combatant("Orc", "monster")
	orc["hp"] = 15
	orc["hp_max"] = 15
	ini.add(orc)
	await frames(1)
	var m0 := SessionLog.entries(cid, sid).size()
	SessionLog._clock_skew = 30000.0
	ini.damage(str(pc["id"]), 10)   # 20 → 10 bloodied: switched OFF for the party
	SessionLog._clock_skew += 30.0
	ini.damage(str(pc["id"]), 6)    # 10 → 4 critical (on)
	SessionLog._clock_skew += 30.0
	ini.heal(str(pc["id"]), 16)     # 4 → 20 recovered (on)
	SessionLog._clock_skew += 30.0
	ini.damage(str(pc["id"]), 10)   # bloodied (off)
	SessionLog._clock_skew += 5.0
	ini.heal(str(pc["id"]), 1)      # 10 → 11: recovered again within the repeat window → not repeated
	SessionLog._clock_skew += 5.0
	ini.damage(str(pc["id"]), 1)
	var t := _texts(cid, sid, m0)
	check(_with(cid, sid, "Mira is bloodied").is_empty(), "#1 party bloodied switched off → never logged (legacy Play entry suppressed): %s" % [t])
	check(_with(cid, sid, "Mira is critically wounded (4/20 HP)").size() == 1, "#1 critical logged once: %s" % [t])
	check(_with(cid, sid, "Mira has recovered").size() == 1, "#1 recovered (switched on) logged once: %s" % [t])
	check(_with(cid, sid, "Scout").is_empty(), "#1 a combatant added already hurt is no event")
	SessionLog._clock_skew += 100.0
	ini.damage(str(hid["id"]), 10)   # hidden PC down
	var shade := _with(cid, sid, "Shade is down")
	check(shade.size() == 1 and bool((shade[0] as Dictionary)["gm_only"]), "#3 hidden PC down: one GM-only entry (%d)" % shade.size())
	check(not SessionLog.export_markdown(cid, sid, false).contains("Shade"), "#3 player export has no hidden PC")
	check(not SessionLog.generate_summary(cid, sid, false).contains("Shade"), "#3 player summary has no hidden PC")
	SessionLog.generate_summary(cid, sid, true)
	ini.damage(str(orc["id"]), 15)   # Play marks it dead; enemy down / death are off by default
	check(_with(cid, sid, "Orc defeated").size() == 1 and _with(cid, sid, "Orc died").is_empty() and _with(cid, sid, "Orc is down").is_empty(), "#1 enemy killed: only Play's 'defeated'")
	# a PC marked dead by the GM
	ini.set_dead(str(hid["id"]), true)
	check(_with(cid, sid, "Shade died").size() == 1 and bool((_with(cid, sid, "Shade died")[0] as Dictionary)["gm_only"]), "#1 dead mark → death (GM only for the hidden PC)")
	SessionLog.reset_hp_settings(cid)
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 1 + 4: tokens without initiative, linked tokens

func _test_play_tokens_and_hidden() -> void:
	var cid := _campaign()
	var a := _scene_with_map(cid)
	var sid := str(a["sid"])
	Play.start_scene(a["scene"])
	await frames(2)
	check(SessionLog.live().get("session_id", "") == sid, "tokens: live")
	SessionLog._clock_skew = 40000.0
	Play.token_add_hp("jgf-ogre", -25)   # 40 → 15: bloodied (critical off for enemies)
	var og := _with(cid, sid, "Ogre is bloodied (15/40 HP)")
	check(og.size() == 1 and bool((og[0] as Dictionary)["gm_only"]) and str(((og[0] as Dictionary)["refs"] as Dictionary).get("token", "")) == "jgf-ogre", "#1 token without initiative: enemy bloodied, GM only, token ref")
	SessionLog._clock_skew += 100.0
	Play.token_add_hp("jgf-berta", -6)   # friendly NPC 12 → 6
	var be := _with(cid, sid, "Berta is bloodied")
	check(be.size() == 1 and not bool((be[0] as Dictionary)["gm_only"]), "#4 friendly NPC token: party event, public")
	SessionLog._clock_skew += 100.0
	Play.token_add_hp("jgf-kip", -8)     # PC token to 0
	check(_with(cid, sid, "Kip is down").size() == 1, "#1 PC token down: exactly one entry (legacy Play entry suppressed, %d)" % _with(cid, sid, "Kip is down").size())
	# a token linked to a combatant is ONE creature: no double entries from token + combatant
	SessionLog._clock_skew += 100.0
	var c := PlayInitiative.combatant("Ogre", "monster")
	c["hp"] = 15
	c["hp_max"] = 40
	c["token_id"] = "jgf-ogre"
	Play.initiative.add(c)
	SessionLog._clock_skew += 100.0
	Play.token_add_hp("jgf-ogre", 30)    # through the combatant: 15 → 40 (recovered off) …
	SessionLog._clock_skew += 100.0
	Play.token_add_hp("jgf-ogre", -21)   # … 40 → 19: bloodied again
	check(_with(cid, sid, "Ogre is bloodied (19/40 HP)").size() == 1, "#1 linked token + combatant: one entry per change")
	# hidden token → GM only
	SessionLog._clock_skew += 100.0
	Play.set_token_hidden("jgf-berta", true)
	Play.token_add_hp("jgf-berta", -6)   # 6 → 0
	var bd := _with(cid, sid, "Berta is down")
	check(bd.size() == 1 and bool((bd[0] as Dictionary)["gm_only"]), "#3 hidden friendly NPC down is GM only")
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0


## Restoring / resetting a scene and changing levels are no HP events.
func _test_play_reload_no_events() -> void:
	var cid := _campaign()
	var a := _scene_with_map(cid)
	var sid := str(a["sid"])
	Play.start_scene(a["scene"])
	await frames(2)
	SessionLog._clock_skew = 50000.0
	Play.token_add_hp("jgf-ogre", -30)   # 40 → 10
	Play.save_now()
	var n := SessionLog.entries(cid, sid).size()
	Play.reset_scene()                   # back to 40/40 from the map
	await frames(1)
	var hp_after := 0
	for e: Dictionary in SessionLog.entries(cid, sid).slice(n):
		if str(e["kind"]) in ["hp", "character_down", "death"]:
			hp_after += 1
	check(hp_after == 0, "#1 resetting the scene is no HP event (%d)" % hp_after)
	SessionLog._clock_skew += 100.0
	Play.token_add_hp("jgf-ogre", -25)   # the watcher works after the reset: 40 → 15
	check(_with(cid, sid, "Ogre is bloodied (15/40 HP)").size() == 1, "#1 watcher continues after a reset")
	Play.stop()
	await frames(2)
	SessionLog.end(cid, sid)
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- 6 restart

func _restart() -> void:
	SessionLog.flush()
	SessionLog._live_cid = ""
	SessionLog._live_sid = ""
	Campaigns.reload()
	SessionLog._on_workspace_changed()
	await frames(1)


func _test_restart_keeps_pause() -> void:
	var cid := _campaign()
	var s := Campaigns.create_session(cid, "Evening")
	var sid := str(s["id"])
	var sc := Campaigns.create_scene(cid, sid, "Inn")
	CampaignOps.start_scene(sc)
	await frames(2)
	Play.stop()
	await frames(2)
	check(SessionLog.log_state(cid, sid) == "paused", "#6 Play stop → paused")
	await _restart()
	check(SessionLog.paused_session().get("session_id", "") == sid, "#6 paused session known after a restart: %s" % [SessionLog.paused_session()])
	check(SessionLog.recent_session().get("session_id", "") == sid and SessionLog.is_paused(sid), "#6 recent + is_paused after a restart")
	var p := SessionLogPanel.new()
	p.setup()
	add_child(p)
	await frames(1)
	check(p.session_id == sid and not p._idle.visible and p._sub.text.begins_with("Paused until you play on"), "#6 the Play dock panel shows the paused session: " + p._sub.text)
	var has_end := false
	for b in p._actions.get_children():
		if b is Button and (b as Button).tooltip_text.begins_with("End session"):
			has_end = true
	check(has_end, "#6 End session at hand after a restart")
	check(p.end_session(false, false), "#6 the paused session can be ended from the dock")
	check(SessionLog.log_state(cid, sid) == "ended", "#6 ended")
	p.queue_free()
	await frames(1)
	# a GM pause survives a restart: Play events still do not restart the session
	var s2 := Campaigns.create_session(cid, "GM pause")
	s2["status"] = "running"
	Campaigns.save_session(s2)
	var sid2 := str(s2["id"])
	SessionLog.start(cid, sid2)
	SessionLog.pause()
	var now := Time.get_unix_time_from_datetime_string(Store.now_iso().substr(0, 19))
	SessionLog.get_log(cid, sid2)["paused_at"] = Time.get_datetime_string_from_unix_time(now - 3600)   # paused an hour ago
	SessionLog._dirty[sid2] = true
	await _restart()
	check(SessionLog.pause_reason(sid2) == "gm", "#6 GM pause survives a restart")
	# a log still open from a crash ("live" on disk) of a running session is a soft pause after the restart
	var s3 := Campaigns.create_session(cid, "Crash")
	s3["status"] = "running"
	Campaigns.save_session(s3)
	var sid3 := str(s3["id"])
	SessionLog.start(cid, sid3)
	SessionLog.flush()
	await _restart()
	check(SessionLog.is_paused(sid3) and SessionLog.pause_reason(sid3) == "quit" and SessionLog.log_state(cid, sid3) == "paused", "#6 crashed live log → soft pause (%s)" % SessionLog.pause_reason(sid3))
	check(SessionLog.paused_session().get("session_id", "") == sid3, "#6 the newest paused session is offered")
	SessionLog.start(cid, sid3)
	check(SessionLog.entries(cid, sid3).size() == 1, "#6 resuming it the same evening is quiet")
	SessionLog.end()
	SessionLog.end(cid, sid2)

# ---------------------------------------------------------------- 7 dock rows

func _test_panel_rows() -> void:
	var cid := _campaign()
	var sid := _live(cid)
	SessionLog._clock_skew = 60000.0
	SessionLog.hp_event({"id": "mira", "name": "Mira", "side": "party"}, 27, 5, 27)
	var p := SessionLogPanel.new()
	p.setup()
	p.custom_minimum_size = Vector2(UI.s(340), 0)
	add_child(p)
	await frames(1)
	var it: TreeItem = p._tree.get_root().get_first_child()
	check(it != null, "#7 rows")
	if it != null:
		check(it.get_text(1) == "Mira is critically wounded (5/27\u00a0HP)", "#7 row text keeps '(5/27 HP)' together: " + it.get_text(1))
		check(SessionLogPanel._row_text("Session started") == "Session started" and SessionLogPanel._row_text("Loot (a very long description here)") == "Loot (a very long description here)", "#7 only short closing groups are glued")
		check(it.get_tooltip_text(1).begins_with("Mira is critically wounded (5/27 HP)\n"), "#7 the tooltip leads with the full text: " + it.get_tooltip_text(1))
		check(it.get_autowrap_mode(1) != TextServer.AUTOWRAP_OFF, "#7 long entries wrap instead of being cut off")
	p.queue_free()
	await frames(1)
	SessionLog.end()
	SessionLog._clock_skew = 0.0
