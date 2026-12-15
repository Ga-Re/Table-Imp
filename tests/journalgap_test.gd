extends Node
## journalgap (wave 8): regression tests for the closed session-log gaps.
## (1) configurable HP events (JournalHp + SessionLog.hp_event / death_event, per-campaign settings, dedupe),
## (2) lifecycle pause(reason) / resume() / end(): quiet same-day resume, quit = soft pause, End session,
## (3) in-game stamps of paused sessions (#15 follow-up), quit cancelled reopens the run, fewer false
## summary-note conflicts, legacy logs, panel UI (End session, HP events dialog content).

var failures := 0
var _ended_signal: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	SessionLog.session_ended.connect(func(c: String, s: String) -> void: _ended_signal.append([c, s]))
	var c := Campaigns.create_campaign("Journal Gap")
	var cid := str(c["id"])
	_test_hp_units()
	_test_hp_settings(cid)
	_test_hp_events(cid)
	_test_hp_dedupe(cid)
	_test_hp_death_and_major(cid)
	_test_hp_german(cid)
	await _test_hp_settings_ui(cid)
	_test_pause_quiet_resume(cid)
	_test_resume_other_day(cid)
	await _test_end_blocks_autostart(cid)
	_test_quit(cid)
	await _test_restart_and_legacy(cid)
	_test_finish_paused(cid)
	_test_stamp_paused(cid)
	await _test_play_scene_resume(cid)
	await _test_panel_end(cid)
	await _test_play_stop_compat(cid)
	await _test_session_page_summary(cid)
	_test_norm_md(cid)
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	SessionLog._clock_skew = 0.0
	I18n.setup("en")
	print("journalgap_test: %d failures" % failures)


func _kinds(cid: String, sid: String, n: int) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid).slice(-n):
		out.append(str(e["kind"]))
	return out


func _count(cid: String, sid: String, kind: String) -> int:
	var n := 0
	for e: Dictionary in SessionLog.entries(cid, sid):
		if str(e["kind"]) == kind:
			n += 1
	return n


func _iso_ago(seconds: int) -> String:
	var now := Time.get_unix_time_from_datetime_string(Store.now_iso().substr(0, 19))
	return Time.get_datetime_string_from_unix_time(now - seconds)


func _restart() -> void:
	SessionLog.flush()
	Campaigns.reload()
	SessionLog._on_workspace_changed()
	await get_tree().process_frame


func _live_session(cid: String, title: String) -> String:
	var s := Campaigns.create_session(cid, title)
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	SessionLog._hp.erase(sid)
	return sid

# ================================================================ (1) HP events

func _test_hp_units() -> void:
	check(JournalHp.band(20, 20) == 0 and JournalHp.band(11, 20) == 0, "band healthy above half")
	check(JournalHp.band(10, 20) == 1 and JournalHp.band(6, 20) == 1, "band bloodied at / below half")
	check(JournalHp.band(5, 20) == 2 and JournalHp.band(1, 20) == 2, "band critical at / below a quarter")
	check(JournalHp.band(0, 20) == 3 and JournalHp.band(-4, 20) == 3, "band down at 0")
	check(JournalHp.band(7, 0) == 0 and JournalHp.band(0, 0) == 3, "without a maximum only up / down")
	check(JournalHp.transition(0, 1) == "bloodied", "0→1 bloodied")
	check(JournalHp.transition(0, 2) == "critical" and JournalHp.transition(1, 2) == "critical", "→2 critical (jump = most severe)")
	check(JournalHp.transition(1, 3) == "down" and JournalHp.transition(0, 3) == "down", "→3 down")
	check(JournalHp.transition(3, 2) == "back_up" and JournalHp.transition(3, 0) == "back_up", "3→ back up")
	check(JournalHp.transition(2, 0) == "recovered" and JournalHp.transition(1, 0) == "recovered", "→0 recovered")
	check(JournalHp.transition(2, 1) == "" and JournalHp.transition(1, 1) == "", "critical→bloodied / no change: nothing")
	check(JournalHp.side_of({"side": "party"}) == "party" and JournalHp.side_of({"kind": "pc"}) == "party", "party side")
	check(JournalHp.side_of({"side": "enemy"}) == "enemies" and JournalHp.side_of({"kind": "monster"}) == "enemies" and JournalHp.side_of("npc") == "enemies", "enemy side")
	check(JournalHp.side_of("ally") == "party", "allies count as party")
	check(JournalKinds.is_known("hp") and JournalKinds.is_known("death") and JournalKinds.group("death") == "combat", "hp / death kinds")


func _test_hp_settings(cid: String) -> void:
	SessionLog._hp_settings.erase(cid)
	var st := SessionLog.hp_settings(cid)
	check(JournalHp.enabled(st, "bloodied", "party") and JournalHp.enabled(st, "bloodied", "enemies"), "default: bloodied for both")
	check(not JournalHp.enabled(st, "recovered", "party") and not JournalHp.enabled(st, "death", "enemies"), "default: recovered off, enemy death off")
	check(SessionLog.set_hp_event(cid, "recovered", "party", true), "set recovered for the party")
	check(not SessionLog.set_hp_event(cid, "nonsense", "party", true) and not SessionLog.set_hp_event(cid, "down", "aliens", true), "unknown event / side refused")
	check(not SessionLog.set_hp_event("no-such-campaign", "down", "party", false), "missing campaign refused")
	var file: Variant = Store.read_json(JournalHp.path_for(cid), {})
	check(file is Dictionary and bool(((file as Dictionary).get("hp_events", {}) as Dictionary).get("recovered", {}).get("party", false)), "saved in campaigns/<cid>/journal.json")
	SessionLog._hp_settings.clear()
	check(JournalHp.enabled(SessionLog.hp_settings(cid), "recovered", "party"), "persisted across a cache reset")
	check(SessionLog.reset_hp_settings(cid) and not JournalHp.enabled(SessionLog.hp_settings(cid), "recovered", "party"), "reset to defaults")
	# unknown keys in the file are ignored, missing keys fall back to defaults
	Store.write_json(JournalHp.path_for(cid), {"hp_events": {"down": {"party": false}, "junk": {"party": true}}, "other": 1})
	SessionLog._hp_settings.clear()
	var st2 := SessionLog.hp_settings(cid)
	check(not JournalHp.enabled(st2, "down", "party") and JournalHp.enabled(st2, "bloodied", "party") and not st2.has("junk"), "partial file merged with defaults")
	SessionLog.set_hp_event(cid, "critical", "enemies", false)
	check(int((Store.read_json(JournalHp.path_for(cid), {}) as Dictionary).get("other", 0)) == 1, "other keys of journal.json are kept")
	SessionLog.reset_hp_settings(cid)


func _test_hp_events(cid: String) -> void:
	if SessionLog.is_live():
		SessionLog.stop()
	check(SessionLog.hp_event({"id": "t0", "name": "Nobody", "side": "party"}, 20, 5, 20).is_empty(), "no live session: no-op")
	var sid := _live_session(cid, "HP")
	var aria := {"id": "aria", "name": "Aria", "side": "party", "character_id": "ch1"}
	var e := SessionLog.hp_event(aria, 20, 10, 20)
	check(str(e.get("text", "")) == "Aria is bloodied (10/20 HP)" and str(e.get("kind", "")) == "hp", "party bloodied: %s" % [e])
	check(not bool(e.get("gm_only", true)), "party HP events are public")
	check(str((e.get("refs", {}) as Dictionary).get("token", "")) == "aria" and str((e.get("refs", {}) as Dictionary).get("character", "")) == "ch1", "token + character refs")
	SessionLog._clock_skew += 30.0
	var crit := SessionLog.hp_event(aria, 10, 4, 20)
	check(str(crit.get("text", "")) == "Aria is critically wounded (4/20 HP)", "party critical: %s" % [crit])
	SessionLog._clock_skew += 30.0
	var down := SessionLog.hp_event(aria, 4, 0, 20)
	check(str(down.get("kind", "")) == "character_down" and str(down.get("text", "")) == "Aria is down", "party down: %s" % [down])
	SessionLog._clock_skew += 30.0
	var up := SessionLog.hp_event(aria, 0, 7, 20)
	check(str(up.get("text", "")) == "Aria is back on their feet (7/20 HP)", "back on their feet: %s" % [up])
	SessionLog._clock_skew += 200.0
	check(SessionLog.hp_event(aria, 7, 18, 20).is_empty(), "recovered is off by default")
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	SessionLog._clock_skew += 200.0
	SessionLog.hp_event(aria, 18, 9, 20)   # bloodied again (long after the first)
	SessionLog._clock_skew += 200.0
	var rec := SessionLog.hp_event(aria, 9, 15, 20)
	check(str(rec.get("text", "")) == "Aria has recovered (15/20 HP)", "recovered when switched on: %s" % [rec])
	SessionLog.reset_hp_settings(cid)
	# a big hit logs only the most severe threshold
	var gob := {"id": "gob1", "name": "Goblin", "side": "enemy", "creature_id": "cr-gob"}
	var n := SessionLog.entries(cid, sid).size()
	var g := SessionLog.hp_event(gob, 30, 12, 30)
	check(str(g.get("text", "")) == "Goblin is bloodied (12/30 HP)" and bool(g.get("gm_only", false)), "enemy bloodied is GM only: %s" % [g])
	check(str((g.get("refs", {}) as Dictionary).get("enemy", "")) == "cr-gob", "enemy ref")
	var ogre := {"id": "ogre", "name": "Ogre", "side": "enemy"}
	# journalgap-fix: the old expectation ("enemy critical off → nothing logged") WAS the defect (review finding 2):
	# a switched-off most severe threshold falls back to the enabled one it also crossed
	var og := SessionLog.hp_event(ogre, 59, 3, 59)
	check(str(og.get("text", "")) == "Ogre is bloodied (3/59 HP)", "enemy critical off → the crossed bloodied is logged: %s" % [og])
	check(SessionLog.entries(cid, sid).size() == n + 2, "one entry for each of the two enemy hits")
	SessionLog.set_hp_event(cid, "critical", "enemies", true)
	var ogre2 := {"id": "ogre2", "name": "Ogre", "side": "enemy"}
	var big := SessionLog.hp_event(ogre2, 59, 3, 59)
	check(str(big.get("text", "")) == "Ogre is critically wounded (3/59 HP)" and _count(cid, sid, "hp") >= 1, "jump logs critical, not bloodied too")
	SessionLog.reset_hp_settings(cid)
	var hidden_pc := SessionLog.hp_event({"id": "sneak", "name": "Shade", "side": "party", "hidden": true}, 10, 5, 10)
	check(bool(hidden_pc.get("gm_only", false)), "hidden token → GM only")
	check(SessionLog.hp_event(aria, 15, 15, 20).is_empty(), "no change, no entry")
	check(not str(SessionLog.hp_event({"name": "", "side": "party"}, 10, 0, 10).get("text", "")).is_empty(), "nameless creature still logged")
	SessionLog.stop()


func _test_hp_dedupe(cid: String) -> void:
	var sid := _live_session(cid, "HP bounce")
	SessionLog._clock_skew = 1000.0
	var tok := {"id": "brom", "name": "Brom", "side": "party"}
	# a correction within a few seconds takes the entry back
	var a := SessionLog.hp_event(tok, 11, 10, 20)
	check(not a.is_empty(), "bloodied logged")
	SessionLog._clock_skew += 3.0
	check(SessionLog.hp_event(tok, 10, 11, 20).is_empty(), "undo → nothing new")
	check(JournalStore.find_entry(SessionLog.get_log(cid, sid), str(a["id"])).is_empty(), "the undone entry was taken back")
	# fast bouncing around 50 %: never more than one entry
	for i in 6:
		SessionLog._clock_skew += 2.0
		SessionLog.hp_event(tok, 11, 10, 20)
		SessionLog._clock_skew += 2.0
		SessionLog.hp_event(tok, 10, 11, 20)
	SessionLog._clock_skew += 2.0
	SessionLog.hp_event(tok, 11, 10, 20)
	check(_count(cid, sid, "hp") == 1, "fast bounce leaves one entry (got %d)" % _count(cid, sid, "hp"))
	# slow bouncing (outside the correction window) with "recovered" on: no flood
	SessionLog.set_hp_event(cid, "recovered", "party", true)
	SessionLog._clock_skew += 20.0
	check(SessionLog.hp_event(tok, 10, 11, 20).is_empty(), "recovered right after bloodied is a bounce")
	SessionLog._clock_skew += 20.0
	check(SessionLog.hp_event(tok, 11, 10, 20).is_empty(), "bloodied again within the repeat window is not repeated")
	SessionLog._clock_skew += 20.0
	SessionLog.hp_event(tok, 10, 11, 20)
	check(_count(cid, sid, "hp") == 1, "slow bounce: still one entry (got %d)" % _count(cid, sid, "hp"))
	SessionLog._clock_skew += SessionLog.HP_REPEAT_SECONDS + 5.0
	SessionLog.hp_event(tok, 11, 9, 20)
	check(_count(cid, sid, "hp") == 2, "after the repeat window a real new threshold counts (got %d)" % _count(cid, sid, "hp"))
	# an entry the GM edited is never taken back
	SessionLog._clock_skew += SessionLog.HP_REPEAT_SECONDS + 5.0
	var tok2 := {"id": "cara", "name": "Cara", "side": "party"}
	var b := SessionLog.hp_event(tok2, 20, 10, 20)
	SessionLog.update_entry(cid, sid, str(b["id"]), {"text": "Cara is bloodied by the trap"})
	SessionLog._clock_skew += 2.0
	SessionLog.hp_event(tok2, 10, 20, 20)
	check(not JournalStore.find_entry(SessionLog.get_log(cid, sid), str(b["id"])).is_empty(), "an edited entry is kept on undo")
	SessionLog.reset_hp_settings(cid)
	SessionLog.stop()
	SessionLog._clock_skew = 0.0


func _test_hp_death_and_major(cid: String) -> void:
	var sid := _live_session(cid, "HP major")
	SessionLog._clock_skew = 5000.0
	var pc := {"id": "dain", "name": "Dain", "side": "party", "hp": 0, "hp_max": 12}
	SessionLog.hp_event(pc, 6, 0, 12)
	SessionLog._clock_skew += 15.0
	SessionLog.hp_event(pc, 0, 4, 12)
	SessionLog._clock_skew += 15.0
	SessionLog.hp_event(pc, 4, 0, 12)
	check(_count(cid, sid, "character_down") == 2, "dropping twice within the repeat window logs twice (major events)")
	var d := SessionLog.death_event(pc)
	check(str(d.get("kind", "")) == "death" and str(d.get("text", "")) == "Dain died" and not bool(d.get("gm_only", true)), "party death: %s" % [d])
	check(SessionLog.death_event(pc).is_empty(), "death logged once")
	var removed := SessionLog.hp_event({"id": "eve", "name": "Eve", "side": "party", "removed": true}, 3, 3, 10)
	check(str(removed.get("kind", "")) == "death", "removed token counts as death")
	check(SessionLog.death_event({"id": "gob9", "name": "Goblin", "side": "enemy"}).is_empty(), "enemy death off by default (Play logs “defeated”)")
	SessionLog.set_hp_event(cid, "death", "enemies", true)
	var ed := SessionLog.death_event({"id": "gob8", "name": "Bugbear", "side": "enemy"})
	check(str(ed.get("text", "")) == "Bugbear died" and bool(ed.get("gm_only", false)), "enemy death when switched on, GM only")
	SessionLog.reset_hp_settings(cid)
	SessionLog.stop()
	var md := SessionLog.generate_summary(cid, sid)
	check(md.contains("Dain died") and md.contains("Dain is down"), "summary keeps full death / down texts:\n" + md)
	SessionLog._clock_skew = 0.0


func _test_hp_german(cid: String) -> void:
	I18n.setup("de")
	check(JournalHp.text("bloodied", "Aria", 10, 20) == "Aria ist angeschlagen (10/20 TP)", "German bloodied: " + JournalHp.text("bloodied", "Aria", 10, 20))
	check(JournalHp.text("death", "Aria", 0, 20) == "Aria ist gestorben", "German death")
	check(JournalHp.label("down") == "Kampfunfähig (0 TP)", "German label")
	I18n.setup("en")


func _test_hp_settings_ui(cid: String) -> void:
	var ui := JournalHpSettings.new()
	ui.setup(cid)
	add_child(ui)
	await get_tree().process_frame
	var cb: CheckBox = ui._checks["recovered|party"]
	check(not cb.button_pressed, "UI shows recovered off")
	cb.button_pressed = true
	check(JournalHp.enabled(SessionLog.hp_settings(cid), "recovered", "party"), "UI toggle saves the setting")
	SessionLog.reset_hp_settings(cid)
	await get_tree().process_frame
	check(not (ui._checks["recovered|party"] as CheckBox).button_pressed, "UI follows a reset")
	ui.queue_free()
	await get_tree().process_frame

# ================================================================ (2) lifecycle

func _test_pause_quiet_resume(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Lifecycle")
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	check(_kinds(cid, sid, 1) == ["session_start"], "first start writes Session started")
	SessionLog.add("note", "something", {"auto": false})
	var n := SessionLog.entries(cid, sid).size()
	SessionLog.pause("play")
	check(not SessionLog.is_live() and SessionLog.is_paused(sid) and SessionLog.pause_reason(sid) == "play", "pause(play)")
	check(SessionLog.entries(cid, sid).size() == n, "pause writes no entry")
	check(SessionLog.log_state(cid, sid) == "paused", "state paused")
	var file: Dictionary = Store.read_json(JournalStore.path_for(cid, sid), {})
	check(str(file.get("state", "")) == "paused" and str(file.get("pause_reason", "")) == "play" and not str(file.get("paused_at", "")).is_empty(), "pause persisted: %s" % [file.get("state")])
	var runs: Array = SessionLog.get_log(cid, sid)["runs"]
	check(not str(runs[-1]["end"]).is_empty(), "run closed on pause")
	check(SessionLog.paused_session().get("session_id", "") == sid and SessionLog.recent_session().get("session_id", "") == sid, "paused / recent session")
	check(SessionLog.resume(), "resume() picks the paused session")
	check(SessionLog.live().get("session_id", "") == sid and SessionLog.entries(cid, sid).size() == n, "same-day resume is quiet")
	check((SessionLog.get_log(cid, sid)["runs"] as Array).size() == 2, "a new run started")
	SessionLog.pause()   # GM pause (default reason)
	check(SessionLog.pause_reason(sid) == "gm", "default pause reason gm")
	check(SessionLog.add("door", "", {"door": "d"}).is_empty(), "GM pause: events do not restart")
	SessionLog.start(cid, sid)
	check(SessionLog.entries(cid, sid).size() == n, "Log live now after a GM pause is quiet the same day")
	SessionLog.end()


func _test_resume_other_day(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Two evenings")
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	SessionLog.pause("quit")
	var j := SessionLog.get_log(cid, sid)
	j["paused_at"] = _iso_ago(3 * 86400)
	(j["runs"] as Array)[-1]["end"] = _iso_ago(3 * 86400)
	SessionLog.start(cid, sid)
	check(_kinds(cid, sid, 1) == ["session_resume"], "resume on another day writes Session resumed")
	check(JournalStore.same_game_day("2026-12-10T23:30:00", "2026-12-11T01:10:00") and not JournalStore.same_game_day("2026-12-10T12:00:00", "2026-12-11T12:00:00"), "game night past midnight")
	SessionLog.end()


func _test_end_blocks_autostart(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Ended while shown")
	var sid := str(s["id"])
	var sc := Campaigns.create_scene(cid, sid, "Crypt")
	CampaignOps.start_scene(sc)
	await get_tree().process_frame
	check(SessionLog.live().get("session_id", "") == sid, "scene start makes it live")
	_ended_signal.clear()
	check(SessionLog.end(), "end()")
	check(_kinds(cid, sid, 1) == ["session_end"] and SessionLog.log_state(cid, sid) == "ended", "Session ended + state ended")
	check(_ended_signal.size() == 1 and _ended_signal[0] == [cid, sid], "session_ended signal")
	check(not SessionLog.end(), "nothing left to end")
	check(SessionLog.log_event("enemy_defeated", ["Goblin"], {"token": "g"}).is_empty(), "an event does not restart an ended session while Play shows its scene")
	check(SessionLog.hp_event({"id": "x", "name": "X", "side": "party"}, 10, 0, 10).is_empty(), "hp_event does not restart it either")
	check(not SessionLog.is_live(), "still ended")
	check(str(Campaigns.get_session(cid, sid)["status"]) == "running", "end() leaves the session status alone")
	check(SessionLog.start(cid, sid) and _kinds(cid, sid, 1) == ["session_resume"], "start after a real end = Session resumed")
	SessionLog.stop()
	check(_kinds(cid, sid, 1) == ["session_end"], "stop() = end()")
	Play.stop()
	await get_tree().process_frame
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


func _test_quit(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Quit")
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	var n := SessionLog.entries(cid, sid).size()
	SessionLog._notification(NOTIFICATION_WM_CLOSE_REQUEST)
	SessionLog._quit_timer.stop()
	check(not SessionLog.is_live() and SessionLog.pause_reason(sid) == "quit", "closing the window = soft pause")
	check(SessionLog.entries(cid, sid).size() == n and str((Store.read_json(JournalStore.path_for(cid, sid), {}) as Dictionary).get("state", "")) == "paused", "no entry, paused on disk")
	SessionLog._on_quit_cancelled()
	check(SessionLog.live().get("session_id", "") == sid and SessionLog.entries(cid, sid).size() == n, "quit cancelled → run reopened quietly")
	check(str((SessionLog.get_log(cid, sid)["runs"] as Array)[-1]["end"]).is_empty(), "open run again")
	SessionLog.end()


func _test_restart_and_legacy(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Restart")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	var n := SessionLog.entries(cid, sid).size()
	SessionLog._notification(NOTIFICATION_WM_CLOSE_REQUEST)
	SessionLog._quit_timer.stop()
	await _restart()
	SessionLog.start(cid, sid)
	check(SessionLog.entries(cid, sid).size() == n, "app restart the same evening: no Session resumed")
	SessionLog.pause("play")
	# a log written before wave 8 (no "state"): quit while live → derived "paused"
	var s2 := Campaigns.create_session(cid, "Legacy quit")
	var j := JournalStore.empty_log(cid, str(s2["id"]))
	j.erase("state")
	j["runs"] = [{"start": _iso_ago(7200), "end": _iso_ago(3600)}]
	j["entries"] = [JournalStore.make_entry("session_start", "Session started")]
	JournalStore.write(j)
	var s3 := Campaigns.create_session(cid, "Legacy ended")
	var j3 := JournalStore.empty_log(cid, str(s3["id"]))
	j3.erase("state")
	j3["runs"] = [{"start": _iso_ago(7200), "end": _iso_ago(3600)}]
	j3["entries"] = [JournalStore.make_entry("session_start", "Session started"), JournalStore.make_entry("session_end", "Session ended")]
	JournalStore.write(j3)
	await _restart()
	check(SessionLog.log_state(cid, str(s2["id"])) == "paused" and SessionLog.log_state(cid, str(s3["id"])) == "ended", "legacy states derived")
	SessionLog.start(cid, str(s2["id"]))
	check(_kinds(cid, str(s2["id"]), 1) == ["session_start"], "legacy quit log resumes quietly")
	SessionLog.start(cid, str(s3["id"]))
	check(_kinds(cid, str(s3["id"]), 1) == ["session_resume"], "legacy ended log resumes with Session resumed")
	check(SessionLog.log_state(cid, str(Campaigns.create_session(cid, "Fresh")["id"])) == "new", "fresh log is new")
	SessionLog.end()
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


func _test_finish_paused(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Finish paused")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	SessionLog.pause("play")
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))
	check(_kinds(cid, sid, 1) == ["session_end"] and SessionLog.log_state(cid, sid) == "ended", "finishing a softly paused session ends its log")
	check(not SessionLog.is_paused(sid), "pause cleared")


func _test_stamp_paused(cid: String) -> void:
	var path := "res://calendar/campaign_calendar.gd"
	if not ResourceLoader.exists(path):
		print("journalgap_test: calendar module missing — stamp test skipped")
		return
	var cal: GDScript = load(path)
	cal.call("get_state", cid)
	cal.call("save", cid)
	var s := Campaigns.create_session(cid, "Stamp")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	SessionLog.pause("play")
	var e := SessionLog.add_to(cid, sid, "note", "noted during the break", {"auto": false})
	check(not str(e.get("game_time", "")).is_empty(), "#15 follow-up: an entry of the paused session gets the in-game time")
	var other := Campaigns.create_session(cid, "Stamp other")
	SessionLog.start(cid, str(other["id"]))
	SessionLog.end()
	var late := SessionLog.add_to(cid, sid, "note", "after another session was played", {"auto": false})
	check(str(late.get("game_time", "")).is_empty(), "no stamp once another session of the campaign was played")
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


func _test_play_scene_resume(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Play pause")
	var sid := str(s["id"])
	var a := Campaigns.create_scene(cid, sid, "Road")
	var b := Campaigns.create_scene(cid, sid, "Inn")
	CampaignOps.start_scene(a)
	await get_tree().process_frame
	check(SessionLog.live().get("session_id", "") == sid, "live with Play")
	# what Play does when it leaves a scene (documented contract): pause("play")
	SessionLog.pause("play")
	var n := _count(cid, sid, "session_resume") + _count(cid, sid, "session_end")
	CampaignOps.start_scene(b)
	await get_tree().process_frame
	check(SessionLog.live().get("session_id", "") == sid, "the next scene start resumes the paused session")
	check(_count(cid, sid, "session_resume") + _count(cid, sid, "session_end") == n, "no lifecycle noise between the scenes")
	Play.stop()
	await get_tree().process_frame
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


func _test_panel_end(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Panel end")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sid := str(s["id"])
	var p := SessionLogPanel.new()
	p.setup()
	add_child(p)
	SessionLog.start(cid, sid)
	await get_tree().process_frame
	SessionLog.pause("play")
	await get_tree().process_frame
	check(p.session_id == sid and p._sub.text.begins_with("Paused until you play on"), "soft pause text: " + p._sub.text)
	var has_end := false
	for b in p._actions.get_children():
		if b is Button and (b as Button).tooltip_text.begins_with("End session"):
			has_end = true
	check(has_end, "End session button in the header while paused")
	var content := p.end_dialog_content()
	check(p._end_check != null and p._end_check.button_pressed, "dialog offers marking the session completed")
	content.free()
	check(p.end_session(true, false), "panel end_session")
	await get_tree().process_frame
	check(str(Campaigns.get_session(cid, sid)["status"]) == "done" and SessionLog.log_state(cid, sid) == "ended", "ended + completed")
	check(_count(cid, sid, "session_end") == 1, "exactly one Session ended")
	check(p.session_id == sid and p._sub.text.begins_with("Session ended"), "panel stays on the ended session: " + p._sub.text)
	p.queue_free()
	await get_tree().process_frame

## The wave-7 Play wiring (PlayJournal._end_live → SessionLog.stop() when Play stops) must be a soft
## pause: "End scene" / leaving Play writes no "Session ended" and the next scene continues quietly.
func _test_play_stop_compat(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Play stop compat")
	var sid := str(s["id"])
	var a := Campaigns.create_scene(cid, sid, "Gate")
	var b := Campaigns.create_scene(cid, sid, "Hall")
	CampaignOps.start_scene(a)
	await get_tree().process_frame
	check(SessionLog.live().get("session_id", "") == sid, "compat: live with Play")
	SessionLog.add("note", "inside", {"auto": false})
	Play.stop()   # what "End scene" / leaving Play does today
	await get_tree().process_frame
	check(not SessionLog.is_live() and SessionLog.pause_reason(sid) == "play", "compat: Play.stop() = pause(play), reason " + SessionLog.pause_reason(sid))
	check(_count(cid, sid, "session_end") == 0, "compat: no Session ended when Play stops")
	check(SessionLog.log_state(cid, sid) == "paused", "compat: state paused")
	CampaignOps.start_scene(b)
	await get_tree().process_frame
	check(SessionLog.live().get("session_id", "") == sid and _count(cid, sid, "session_resume") == 0, "compat: next scene continues quietly")
	Play.stop()
	await get_tree().process_frame
	# stop() outside of Play (Play not showing that session) still ends the session
	SessionLog.start(cid, sid)
	SessionLog.stop()
	check(_count(cid, sid, "session_end") == 1 and SessionLog.log_state(cid, sid) == "ended", "stop() without Play = end()")
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


## The session page unfolds its "Summary for next time" when the session ends (panel End / Finish).
func _test_session_page_summary(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Page summary")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	await get_tree().process_frame
	view.open({"campaign_id": cid, "session_id": sid})
	for i in 3:
		await get_tree().process_frame
	var panel: Variant = view.detail_panel()
	check(panel is SessionDetailPanel, "session page open")
	if panel is SessionDetailPanel:
		var fold: VBoxContainer = (panel as SessionDetailPanel)._summary_fold
		check(fold != null and not (fold.get_meta("collapsible") as Collapsible).is_expanded(), "summary folded while running")
		var logs: Array = []
		_find(panel, SessionLogPanel, logs)
		check(logs.size() == 1, "session page has a log panel")
		if logs.size() == 1:
			(logs[0] as SessionLogPanel).end_session(false, true)
			await get_tree().process_frame
			check((fold.get_meta("collapsible") as Collapsible).is_expanded(), "End session unfolds the summary on the page (no dialog)")
			check(SessionLog.log_state(cid, sid) == "ended", "page End session ended the log")
	view.queue_free()
	await get_tree().process_frame
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))


func _find(node: Node, type: Variant, out: Array) -> void:
	if is_instance_of(node, type):
		out.append(node)
	for c in node.get_children():
		_find(c, type, out)

# ================================================================ (3) other

func _test_norm_md(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Norm")
	var sid := str(s["id"])
	SessionLog.set_summary(cid, sid, "## Story\n- One\n- Two\n\n1. first\n**bold**\n")
	var n := SessionLog.save_summary_note(cid, sid)
	n["body"] = "## Story\n* One\n+ Two\n\n\n1) first\t\n__bold__\\\n"
	Notes.save_note(n)
	check(SessionLog.summary_state(cid, sid) == "same", "sync rewrites (bullets, numbering, hard breaks, blank lines) are not an edit: " + SessionLog.summary_state(cid, sid))
	n["body"] = "## Story\n- One\n- Two and three\n"
	Notes.save_note(n)
	check(SessionLog.summary_state(cid, sid) == "note", "a real edit still counts")
