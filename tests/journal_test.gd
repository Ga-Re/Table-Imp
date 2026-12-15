extends Node
## journal/ (F2 session log): no-session no-op, add/persist/load, automatic start/stop through the
## session status, dedupe, edit/remove, summary generation, summary note, "Previously on…",
## export, deleted sessions, the reusable panel and German suggested texts.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	if SessionLog.is_live():
		SessionLog.stop()
	_test_noop()
	var c := Campaigns.create_campaign("Journal Test")
	var cid := str(c["id"])
	var s1 := Campaigns.create_session(cid, "The Sunken Tower")
	var s2 := Campaigns.create_session(cid, "")
	_test_add_persist(cid, str(s1["id"]))
	_test_summary(cid, str(s1["id"]))
	_test_note(cid, str(s1["id"]))
	_test_auto_start_stop(cid, s1)
	_test_previously(cid, s1, s2)
	_test_edit_remove(cid, str(s1["id"]))
	await _test_panel(cid, str(s2["id"]))
	_test_deleted(cid)
	_test_calendar()
	_test_german()
	I18n.setup("en")
	print("journal_test: %d failures" % failures)


func _test_noop() -> void:
	check(not SessionLog.is_live(), "nothing live at start")
	check(SessionLog.add("door").is_empty(), "add() without a live session is a no-op")
	check(SessionLog.log_event("enemy_defeated", ["Goblin"]).is_empty(), "log_event() without a session is a no-op")
	# garbage must not crash
	check(SessionLog.add("", "", {"refs": "nonsense", "gm_only": "yes"}).is_empty(), "garbage add is a no-op")
	check(SessionLog.add_to("nope", "nope", "note", "x").is_empty(), "add_to unknown session is a no-op")
	check(not SessionLog.start("", ""), "start without ids refuses")
	check(not SessionLog.start("nope", "nope"), "start of unknown session refuses")
	check(SessionLog.get_log("nope", "nope")["entries"].is_empty(), "unknown log is empty")


func _test_add_persist(cid: String, sid: String) -> void:
	check(SessionLog.start(cid, sid), "start live session")
	check(SessionLog.is_live() and SessionLog.live()["session_id"] == sid, "live session id")
	var e1 := SessionLog.add("door", "", {"door": "w1", "scene": "sc1"})
	check(str(e1.get("text", "")) == "Door opened", "suggested text for door, got " + str(e1.get("text", "")))
	check(e1.get("refs", {}).get("door", "") == "w1" and e1["refs"].get("scene", "") == "sc1", "flat refs collected")
	check(bool(e1.get("auto", false)), "code entries are automatic")
	var dup := SessionLog.add("door", "", {"door": "w1", "scene": "sc1"})
	check(str(dup.get("id", "")) == str(e1["id"]), "identical event within 2 s is merged")
	SessionLog.log_event("enemy_defeated", ["Goblin"], {"token": "t1"})
	SessionLog.log_event("enemy_defeated", ["Goblin"], {"token": "t2"})
	SessionLog.log_event("enemy_defeated", "Bugbear", {"refs": {"token": "t3", "enemy": "bugbear"}})
	SessionLog.add("dice", "Mira: 1d20+5 = 17")
	SessionLog.add("dice", "GM: 2d6 = 9", {"gm_only": true})
	SessionLog.add("loot", "Loot: 40 gp and a silver key", {"auto": false})
	SessionLog.add("npc", "Met Old Berta the ferrywoman", {"auto": false})
	SessionLog.add("quest", "The key opens the lighthouse", {"gm_only": true, "auto": false})
	SessionLog.add("decision", "The party spared the smuggler")
	SessionLog.add("custom_kind_from_mod", "Something odd")
	var entries: Array = SessionLog.entries(cid, sid)
	check(entries.size() == 12, "12 entries incl. session start, got %d" % entries.size())
	check(str(entries[0]["kind"]) == "session_start", "first entry is session_start")
	check(str(entries[-1]["kind"]) == "custom_kind_from_mod", "unknown kinds are accepted")
	check(str(entries[2]["text"]) == "Goblin defeated", "text_for enemy_defeated")
	check(SessionLog.has_pending(), "changes pending before flush")
	SessionLog.flush()
	check(not SessionLog.has_pending(), "flushed")
	var path := JournalStore.path_for(cid, sid)
	check(FileAccess.file_exists(path), "log.json written next to the session: " + path)
	check(path.contains("/sessions/" + sid + "/"), "log lives in the session folder")
	# reload from disk
	SessionLog._logs.clear()
	var again: Array = SessionLog.entries(cid, sid)
	check(again.size() == 12, "reloaded 12 entries, got %d" % again.size())
	check(str(again[1]["refs"].get("door", "")) == "w1", "refs persisted")
	check(bool(again[6]["gm_only"]), "gm_only persisted")
	check(str(again[1]["time"]).length() == 19 and Store.f(again[1]["unix"]) > 0.0, "time stamps persisted")
	check((SessionLog.get_log(cid, sid)["runs"] as Array).size() == 1, "one run")


func _test_summary(cid: String, sid: String) -> void:
	var s := Campaigns.get_session(cid, sid)
	var md := JournalSummary.generate(s, SessionLog.get_log(cid, sid), true)
	check(md.contains("## Combat"), "summary has a combat section")
	check(md.contains("Defeated: Goblin ×2, Bugbear"), "defeated enemies merged: " + md)
	check(md.contains("## Loot & treasure") and md.contains("40 gp"), "loot section")
	check(md.contains("## NPCs met") and md.contains("Old Berta"), "npc section")
	check(md.contains("## Player decisions"), "decision section")
	check(md.contains("(GM only)"), "GM-only entries are marked")
	check(md.contains("2 dice rolls"), "dice counted, not listed")
	check(not md.contains("1d20+5"), "dice not listed in the summary")
	check(not md.contains("Session started"), "system entries not in the summary")
	check(md.contains("## Notes for next time"), "notes for next time section")
	var pub := JournalSummary.generate(s, SessionLog.get_log(cid, sid), false)
	check(not pub.contains("lighthouse") and not pub.contains("(GM only)"), "include_gm=false hides GM entries")
	check(pub.contains("1 dice roll"), "only the public roll counted")
	var exp := SessionLog.export_markdown(cid, sid)
	check(exp.contains("1d20+5") and exp.contains("Door opened") and exp.contains("Session started"), "export has every entry")
	check(exp.begins_with("# Session log – Session 1 · The Sunken Tower"), "export title: " + exp.get_slice("\n", 0))
	var empty := JournalSummary.generate(s, JournalStore.empty_log(cid, sid))
	check(empty.contains("Nothing was logged"), "empty log summary")


func _test_note(cid: String, sid: String) -> void:
	var draft := SessionLog.generate_summary(cid, sid)
	draft = draft.replace("## Notes for next time\n- ", "## Notes for next time\n- Berta owes them a favour")
	SessionLog.set_summary(cid, sid, draft)
	var n := SessionLog.save_summary_note(cid, sid)
	check(not n.is_empty(), "summary note created")
	check(str(n.get("type", "")) == "session", "note type session")
	check(str(n.get("folder", "")) == "Sessions", "note folder Sessions, got " + str(n.get("folder", "")))
	check(str(n.get("session", "")) == sid, "note linked to the session")
	check(str(n.get("body", "")).contains("Berta owes them"), "note body = edited draft")
	var n2 := SessionLog.save_summary_note(cid, sid)
	check(str(n2.get("id", "")) == str(n["id"]), "second save updates the same note")
	check(SessionLog.summary_note(cid, sid).get("id", "") == n["id"], "summary_note() finds it")
	SessionLog.flush()
	SessionLog._logs.clear()
	check(SessionLog.get_summary(cid, sid).contains("Berta owes them"), "summary draft persisted")


func _test_auto_start_stop(cid: String, s1: Dictionary) -> void:
	SessionLog.stop()
	check(not SessionLog.is_live(), "stopped")
	var entries: Array = SessionLog.entries(cid, str(s1["id"]))
	check(str(entries[-1]["kind"]) == "session_end", "stop writes session_end")
	var runs: Array = SessionLog.get_log(cid, str(s1["id"]))["runs"]
	check(not str(runs[-1]["end"]).is_empty(), "run closed")
	# status → running starts the log automatically (Campaigns.changed), done stops it
	s1["status"] = "running"
	Campaigns.save_session(s1)
	check(SessionLog.is_live() and SessionLog.live()["session_id"] == s1["id"], "running session goes live automatically")
	check(str(SessionLog.entries(cid, str(s1["id"]))[-1]["kind"]) == "session_resume", "second start = resumed")
	check(SessionLog.add("weather", "Weather: heavy rain").size() > 0, "add works while live")
	CampaignOps.finish_session(s1)
	check(not SessionLog.is_live(), "finishing the session stops the log")
	check(SessionLog.add("door").is_empty(), "no-op after finish")
	check(JournalStore.played_minutes(SessionLog.get_log(cid, str(s1["id"]))) >= 0, "played minutes")


func _test_previously(cid: String, s1: Dictionary, s2: Dictionary) -> void:
	var p := SessionLog.previously_on(cid, str(s2["id"]))
	check(not p.is_empty(), "previously on found")
	check(str(p.get("session", {}).get("id", "")) == str(s1["id"]), "previous = session 1")
	var text := str(p.get("text", ""))
	check(text.contains("Old Berta") and text.contains("spared the smuggler"), "recap from log: " + text)
	check(not text.contains("lighthouse"), "recap hides GM-only entries")
	check(not text.contains("1d20"), "recap has no dice")
	check(text.contains("Defeated: Goblin ×2, Bugbear"), "recap mentions defeated enemies")
	check(str(p.get("next_time", "")).contains("Berta owes them"), "next-time notes carried over")
	check(SessionLog.previously_on(cid, str(s1["id"])).is_empty(), "first session has no previous")
	s1["summary"] = "The heroes reached the tower."
	Campaigns.save_session(s1)
	p = SessionLog.previously_on(cid, str(s2["id"]))
	check(str(p.get("text", "")) == "The heroes reached the tower." and str(p.get("source", "")) == "recap", "GM recap wins")


func _test_edit_remove(cid: String, sid: String) -> void:
	var entries: Array = SessionLog.entries(cid, sid)
	var n := entries.size()
	var e: Dictionary = entries[3]
	check(SessionLog.update_entry(cid, sid, str(e["id"]), {"text": "Hobgoblin defeated", "gm_only": true, "kind": "note"}), "update entry")
	check(str(e["text"]) == "Hobgoblin defeated" and bool(e["gm_only"]) and str(e["kind"]) == "note", "entry updated")
	check(not SessionLog.update_entry(cid, sid, "missing", {"text": "x"}), "update unknown entry")
	check(SessionLog.remove_entry(cid, sid, str(e["id"])), "remove entry")
	check(SessionLog.entries(cid, sid).size() == n - 1, "entry removed")
	SessionLog.flush()
	SessionLog._logs.clear()
	check(SessionLog.entries(cid, sid).size() == n - 1, "removal persisted")


func _test_panel(cid: String, sid: String) -> void:
	var p := SessionLogPanel.new()
	p.setup({"campaign_id": cid, "session_id": sid, "show_title": false})
	add_child(p)
	await get_tree().process_frame
	check(p._body.visible, "panel shows the session body")
	check(p._recap_holder.get_child_count() == 1, "panel shows previously on")
	var e := p.add_manual("A golden idol", "loot")
	check(str(e.get("text", "")) == "Loot: A golden idol", "quick tag prefixes text, got " + str(e.get("text", "")))
	check(not bool(e.get("auto", true)), "manual entries are not automatic")
	var e2 := p.add_manual("Grappling uses Athletics", "rule", true)
	check(bool(e2.get("gm_only", false)), "manual GM-only entry")
	await get_tree().process_frame
	await get_tree().process_frame
	var root := p._tree.get_root()
	check(root != null and root.get_child_count() == 2, "tree shows 2 entries")
	if root != null and root.get_child_count() > 0:
		check(root.get_child(0).get_text(1) == "Rule: Grappling uses Athletics", "newest entry first")
	p._filter = "loot"
	p._fill_tree()
	check(p._tree.get_root().get_child_count() == 1, "filter by group")
	# live-following panel without a live session shows the idle state
	var live_p := SessionLogPanel.new()
	live_p.setup()
	add_child(live_p)
	await get_tree().process_frame
	check(live_p._idle.visible and not live_p._body.visible, "live panel idle without a running session")
	SessionLog.start(cid, sid)
	await get_tree().process_frame
	check(live_p.session_id == sid and live_p._body.visible, "live panel follows the live session")
	SessionLog.stop()
	p.queue_free()
	live_p.queue_free()
	await get_tree().process_frame


func _test_deleted(cid: String) -> void:
	var s3 := Campaigns.create_session(cid, "Doomed")
	var sid := str(s3["id"])
	SessionLog.start(cid, sid)
	SessionLog.add("note", "will vanish")
	Campaigns.delete_session(cid, sid)
	check(not SessionLog.is_live(), "deleting the live session ends live logging")
	SessionLog.flush()
	check(not DirAccess.dir_exists_absolute(Campaigns.session_dir(cid, sid)), "no folder resurrected for a deleted session")
	check(not JournalStore.write(JournalStore.empty_log(cid, sid)), "write refuses for missing session folder")


func _test_german() -> void:
	I18n.setup("de")
	check(JournalKinds.text_for("enemy_defeated", ["Goblin"]) == "Goblin besiegt", "German suggested text: " + JournalKinds.text_for("enemy_defeated", ["Goblin"]))
	check(JournalKinds.text_for("door") == "Tür geöffnet", "German label as text: " + JournalKinds.text_for("door"))
	check(JournalKinds.label("npc") != "NPC met", "kind label translated")
	# summary bullets drop the kind's own prefix/suffix under its heading (German "%s getroffen")
	var e := {"text": JournalKinds.text_for("npc", ["Berta"]), "kind": "npc"}
	check(JournalSummary._untagged(e) == "Berta", "German suffix stripped: " + JournalSummary._untagged(e))
	e = {"text": JournalKinds.text_for("loot", ["40 GM"]), "kind": "loot"}
	check(JournalSummary._untagged(e) == "40 GM", "German prefix stripped")
	for k: String in JournalKinds.KINDS:
		var info: Dictionary = JournalKinds.KINDS[k]
		check(I18n.t(str(info["label"])) != str(info["label"]) or str(info["label"]) == "Quest", "German label for " + k)
		var pat := str(info["text"])
		if pat != "%s":
			check(I18n.t(pat).count("%s") == pat.count("%s"), "pattern placeholders kept for " + k)
	for g: Array in JournalKinds.GROUPS:
		check(I18n.t(str(g[1])) != str(g[1]) or str(g[1]) == "Quests", "German group heading " + str(g[1]))
	I18n.setup("en")


## In-game time stamps + automatic rest/time entries through the calendar module (if present).
func _test_calendar() -> void:
	var path := "res://calendar/campaign_calendar.gd"
	var script: Variant = load(path) if ResourceLoader.exists(path) else null
	if not (script is GDScript) or not (script as GDScript).can_instantiate():
		print("journal_test: calendar module missing — in-game time test skipped")
		return
	var cal := script as GDScript
	var c := Campaigns.create_campaign("Calendar Journal")
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "Clockwork")
	SessionLog.start(cid, str(s["id"]))
	var e0 := SessionLog.add("note", "before the calendar exists")
	check(str(e0.get("game_time", "")).is_empty(), "no in-game time without a calendar")
	check(not bool(cal.call("has_calendar", cid)), "game_stamp must not create a calendar")
	cal.call("set_state", cid, cal.call("new_state"))
	var e1 := SessionLog.add("note", "with calendar")
	check(not str(e1.get("game_time", "")).is_empty(), "in-game time stamped: " + str(e1.get("game_time", "")))
	check(e1.get("game", {}).has("minute"), "raw calendar stamp kept")
	cal.call("long_rest", cid)
	var last: Dictionary = SessionLog.entries(cid, str(s["id"]))[-1]
	check(str(last["kind"]) == "rest" and str(last["text"]) == "Long rest", "long rest logged automatically: " + str(last["text"]))
	cal.call("advance", cid, 90)
	last = SessionLog.entries(cid, str(s["id"]))[-1]
	check(str(last["kind"]) == "time" and str(last["text"]).contains("1 h 30 min"), "time advance logged: " + str(last["text"]))
	SessionLog.stop()
	cal.call("advance", cid, 30)
	check(str(SessionLog.entries(cid, str(s["id"]))[-1]["kind"]) == "session_end", "no time entries when not live")
