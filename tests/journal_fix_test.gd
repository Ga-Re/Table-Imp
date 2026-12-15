extends Node
## journal-fix (wave 7): regression tests for the review findings of docs/reports/fix-input/w7-journal.md.
## #1 finished session restarted by Play, #2 pause undone by events, #3 edits of running sessions after a
## restart steal the log, #4 summary note ignores "Include GM-only entries", #5 Resume of a displaced
## session, #6 dedupe identity, #7 crashed open run grows forever, #8 Notion round trip of the summary,
## #9 next-time heading in another language, #11 dice rolls logged automatically.
## Round 2: #12 workspace switch while live writes into the new workspace, #13 edits made in the summary
## note are overwritten / ignored, #15 late entries of past sessions get the current in-game time.

var failures := 0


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
	var c := Campaigns.create_campaign("Journal Fix")
	var cid := str(c["id"])
	await _test_finished_not_restarted(cid)
	await _test_pause(cid)
	await _test_restart_edit(cid)
	await _test_summary_gm(cid)
	_test_resume_displaced(cid)
	_test_dedupe(cid)
	await _test_crash_run(cid)
	_test_notion_roundtrip(cid)
	_test_next_time_language(cid)
	_test_dice(cid)
	await _test_panel_paused(cid)
	await _test_workspace_switch(cid)
	await _test_note_edits(cid)
	_test_note_edit_conflict(cid)
	_test_next_time_from_note(cid)
	await _test_late_entry_game_time(cid)
	if Play.is_running():
		Play.stop()
	if SessionLog.is_live():
		SessionLog.stop()
	I18n.setup("en")
	print("journal_fix_test: %d failures" % failures)


func _kinds(cid: String, sid: String, n: int) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid).slice(-n):
		out.append(str(e["kind"]))
	return out


## Simulated app restart for the session log: Campaigns reloads from disk, then SessionLog's workspace
## handler runs (same order as on App.workspace_changed). The signal itself is not emitted: other
## autoloads (Library scan) would keep working and stall later tests in the same process.
func _restart() -> void:
	SessionLog.flush()
	Campaigns.reload()
	SessionLog._on_workspace_changed()
	await get_tree().process_frame


## #1: Finish while Play still shows the scene; reset scene / events must not make it live again.
func _test_finished_not_restarted(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Finished")
	var sid := str(s["id"])
	var sc := Campaigns.create_scene(cid, sid, "Cellar")
	CampaignOps.start_scene(sc)
	await get_tree().process_frame
	check(SessionLog.is_live() and SessionLog.live()["session_id"] == sid, "#1 start_scene makes the session live")
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))
	check(not SessionLog.is_live(), "#1 finish stops the log")
	check(Play.is_running(), "#1 precondition: Play still shows the scene")
	Play.reset_scene()
	await get_tree().process_frame
	check(not SessionLog.is_live(), "#1 reset scene does not restart a finished session")
	check(SessionLog.log_event("enemy_defeated", ["Goblin"], {"token": "t1"}).is_empty(), "#1 event does not restart a finished session")
	check(not SessionLog.is_live(), "#1 still not live after an event")
	check(_kinds(cid, sid, 1) == ["session_end"], "#1 last entry stays session_end: %s" % [_kinds(cid, sid, 2)])
	var runs: Array = SessionLog.get_log(cid, sid)["runs"]
	check(not str(runs[-1]["end"]).is_empty(), "#1 no open run")
	check(str(Campaigns.get_session(cid, sid)["status"]) == "done", "#1 status stays done")
	Play.stop()
	await get_tree().process_frame


## #2: "Pause logging" survives automatic events and scene resets; Log live now / a scene start resume.
func _test_pause(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Paused")
	var sid := str(s["id"])
	var sc1 := Campaigns.create_scene(cid, sid, "Gate")
	var sc2 := Campaigns.create_scene(cid, sid, "Hall")
	CampaignOps.start_scene(sc1)
	await get_tree().process_frame
	check(SessionLog.is_live(), "#2 live after scene start")
	SessionLog.pause()
	check(not SessionLog.is_live() and SessionLog.is_paused(sid), "#2 paused")
	check(SessionLog.paused_session().get("session_id", "") == sid, "#2 paused_session()")
	var n := SessionLog.entries(cid, sid).size()
	check(SessionLog.add("door", "", {"door": "w1"}).is_empty(), "#2 add() while paused is a no-op")
	Play.reset_scene()
	await get_tree().process_frame
	check(not SessionLog.is_live(), "#2 scene reset does not undo the pause")
	Campaigns.save_session(Campaigns.get_session(cid, sid))   # an edit of the running session
	check(not SessionLog.is_live(), "#2 saving the session does not undo the pause")
	check(SessionLog.entries(cid, sid).size() == n, "#2 nothing logged while paused")
	var runs_before := (SessionLog.get_log(cid, sid)["runs"] as Array).size()
	check(SessionLog.start(cid, sid) and not SessionLog.is_paused(sid), "#2 Log live now resumes and clears the pause")
	# wave 8 journalgap: a pause no longer writes "Session ended", and resuming on the same game day writes
	# no "Session resumed" (the old expectation encoded that noise) — only a new run starts
	check(_kinds(cid, sid, 1) != ["session_resume"] and (SessionLog.get_log(cid, sid)["runs"] as Array).size() == runs_before + 1, "#2 quiet resume, new run")
	SessionLog.pause()
	CampaignOps.start_scene(sc2)   # the GM starts the next scene: play and log again
	await get_tree().process_frame
	check(SessionLog.is_live() and SessionLog.live()["session_id"] == sid, "#2 a scene START resumes logging")
	check(not SessionLog.is_paused(sid), "#2 pause cleared by the scene start")
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))
	Play.stop()
	await get_tree().process_frame
	check(SessionLog.paused_session().is_empty(), "#2 nothing paused after finishing")


## #3: After a restart, saving another "running" session never starts it or displaces the live one.
func _test_restart_edit(cid: String) -> void:
	var a := Campaigns.create_session(cid, "A")
	var b := Campaigns.create_session(cid, "B")
	a["status"] = "running"
	Campaigns.save_session(a)
	b["status"] = "running"
	Campaigns.save_session(b)
	SessionLog.stop()
	await _restart()
	var a2 := Campaigns.get_session(cid, str(a["id"]))
	a2["summary"] = "edited recap"
	Campaigns.save_session(a2)
	check(not SessionLog.is_live(), "#3 editing a running session after a restart does not start its log")
	SessionLog.start(cid, str(b["id"]))
	var nb := SessionLog.entries(cid, str(b["id"])).size()
	a2 = Campaigns.get_session(cid, str(a["id"]))
	(a2["prep_checklist"] as Array).append({"text": "Bring dice", "done": true})
	Campaigns.save_session(a2)
	check(SessionLog.live().get("session_id", "") == str(b["id"]), "#3 the played session B stays live")
	check(SessionLog.entries(cid, str(b["id"])).size() == nb, "#3 B got no session_end")
	check(_kinds(cid, str(a["id"]), 1) != ["session_resume"], "#3 A got no session_resume")
	# a real transition still starts: A planned → running
	a2 = Campaigns.get_session(cid, str(a["id"]))
	a2["status"] = "planned"
	Campaigns.save_session(a2)
	a2["status"] = "running"
	Campaigns.save_session(a2)
	check(SessionLog.live().get("session_id", "") == str(a["id"]), "#3 a real change to running still starts the log")
	for sid: String in [str(a["id"]), str(b["id"])]:
		CampaignOps.finish_session(Campaigns.get_session(cid, sid))
	check(not SessionLog.is_live(), "#3 cleanup")


## #4: "Save as note" with an empty draft and the GM box unchecked leaves GM-only entries out.
func _test_summary_gm(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Secrets")
	var sid := str(s["id"])
	SessionLog.add_to(cid, sid, "note", "TOPSECRET the duke is a vampire", {"gm_only": true, "auto": false})
	SessionLog.add_to(cid, sid, "note", "The party reached the inn", {"auto": false})
	var ed := SessionSummaryEditor.new()
	ed.setup(cid, sid, 200)
	add_child(ed)
	await get_tree().process_frame
	ed._gm_check.button_pressed = false
	ed._save_note()
	var body := str(SessionLog.summary_note(cid, sid).get("body", ""))
	check(body.contains("reached the inn"), "#4 public entry in the note")
	check(not body.contains("TOPSECRET"), "#4 GM-only entry NOT in the note when the box is unchecked")
	check(not ed.get_text().contains("TOPSECRET"), "#4 editor shows the GM-free text")
	ed.queue_free()
	var s2 := Campaigns.create_session(cid, "Secrets 2")
	SessionLog.add_to(cid, str(s2["id"]), "note", "TOPSECRET 2", {"gm_only": true, "auto": false})
	check(not str(SessionLog.save_summary_note(cid, str(s2["id"]), false).get("body", "")).contains("TOPSECRET"), "#4 API include_gm=false")
	check(str(SessionLog.save_summary_note(cid, Campaigns.create_session(cid, "S3")["id"]).get("body", "")) != "", "#4 default still works")


## #5: Resume of a running session whose log another session had taken over.
func _test_resume_displaced(cid: String) -> void:
	var cs := Campaigns.create_session(cid, "C")
	var ds := Campaigns.create_session(cid, "D")
	cs["status"] = "running"
	Campaigns.save_session(cs)
	ds["status"] = "running"
	Campaigns.save_session(ds)
	check(SessionLog.live().get("session_id", "") == str(ds["id"]), "#5 D displaced C")
	var c2 := Campaigns.get_session(cid, str(cs["id"]))
	c2["summary"] = "edit while D is live"
	Campaigns.save_session(c2)
	check(SessionLog.live().get("session_id", "") == str(ds["id"]), "#5 editing displaced C does not steal D's log")
	CampaignOps.finish_session(Campaigns.get_session(cid, str(ds["id"])))
	check(not SessionLog.is_live(), "#5 D finished")
	CampaignOps.start_session(Campaigns.get_session(cid, str(cs["id"])))   # "Resume" (no scenes)
	check(SessionLog.live().get("session_id", "") == str(cs["id"]), "#5 Resume restarts C's log")
	# wave 8 journalgap: being displaced is a pause (no "Session ended"); Resume on the same game day is quiet
	var c_runs: Array = SessionLog.get_log(cid, str(cs["id"]))["runs"]
	check(not _kinds(cid, str(cs["id"]), 3).has("session_end") and str(c_runs[-1]["end"]).is_empty(), "#5 C resumed (quietly, open run)")
	CampaignOps.finish_session(Campaigns.get_session(cid, str(cs["id"])))


## #6: dedupe only merges the same object event; never separate rolls, never across gm_only.
func _test_dedupe(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Dedupe")
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	var a := SessionLog.add("dice", "Goblin: Scimitar 1d20+4 = 15")
	var b := SessionLog.add("dice", "Goblin: Scimitar 1d20+4 = 15")
	check(not a.is_empty() and str(a["id"]) != str(b["id"]), "#6 two identical rolls are two entries")
	var r1 := SessionLog.add("dice", "x = 3", {"roll": "r1"})
	var r1b := SessionLog.add("dice", "x = 3 (other wiring)", {"roll": "r1"})
	check(str(r1["id"]) == str(r1b["id"]), "#6 the same roll id is logged once")
	var p := SessionLog.add("note", "Berta lies", {"token": "berta"})
	var g := SessionLog.add("note", "Berta lies", {"token": "berta", "gm_only": true})
	check(str(p["id"]) != str(g["id"]) and bool(g["gm_only"]) and not bool(p["gm_only"]), "#6 gm_only is part of the identity")
	var d1 := SessionLog.add("door", "", {"door": "w9"})
	var d2 := SessionLog.add("door", "", {"door": "w9"})
	check(str(d1["id"]) == str(d2["id"]), "#6 the same door event (double wiring) is merged")
	var e1 := SessionLog.log_event("enemy_defeated", ["Goblin"])
	var e2 := SessionLog.log_event("enemy_defeated", ["Goblin"])
	check(str(e1["id"]) != str(e2["id"]), "#6 ref-less identical events are kept")
	var m1 := SessionLog.add("note", "same", {"auto": false, "token": "x"})
	var m2 := SessionLog.add("note", "same", {"auto": false, "token": "x"})
	check(str(m1["id"]) != str(m2["id"]), "#6 manual entries never merge")
	SessionLog.stop()


func _iso_ago(seconds: int) -> String:
	var now := Time.get_unix_time_from_datetime_string(Store.now_iso().substr(0, 19))
	return Time.get_datetime_string_from_unix_time(now - seconds)


## #7: a run left open by a crash is closed at its last entry; the played time stops growing.
func _test_crash_run(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Crash")
	var sid := str(s["id"])
	s["status"] = "running"
	Campaigns.save_session(s)
	SessionLog.stop()
	var j := JournalStore.empty_log(cid, sid)
	j["runs"] = [{"start": _iso_ago(26 * 3600), "end": ""}]
	var e := JournalStore.make_entry("note", "last thing before the crash")
	e["time"] = _iso_ago(25 * 3600)
	j["entries"] = [e]
	check(JournalStore.write(j), "#7 crafted crashed log written")
	await _restart()
	CampaignOps.finish_session(Campaigns.get_session(cid, sid))
	check(not SessionLog.is_live(), "#7 finishing does not go live")
	var mins := JournalStore.played_minutes(SessionLog.get_log(cid, sid))
	check(mins >= 59 and mins <= 61, "#7 played time capped at the last entry (60 min), got %d" % mins)
	SessionLog.flush()
	SessionLog._logs.clear()
	check(not str((SessionLog.get_log(cid, sid)["runs"] as Array)[-1]["end"]).is_empty(), "#7 closed run persisted")
	check(not JournalStore.close_open_run({"runs": [{"start": "x", "end": "y"}]}), "#7 closed runs untouched")


## #8: the generated summary survives NotionMd.to_notion → from_notion unchanged.
func _test_notion_roundtrip(cid: String) -> void:
	var path := "res://sync/notion_md.gd"
	if not ResourceLoader.exists(path):
		print("journal_fix_test: sync/notion_md.gd missing — Notion round trip skipped")
		return
	var nmd: GDScript = load(path)
	var s := Campaigns.create_session(cid, "Notion")
	var sid := str(s["id"])
	s["date"] = "2026-12-10"
	Campaigns.save_session(s)
	SessionLog.start(cid, sid)
	SessionLog.add("npc", "Met Old Berta", {"auto": false, "game_time": "Day 3, 08:30"})
	SessionLog.add("loot", "Loot: 40 gp", {"auto": false, "game_time": "Day 3, 10:00"})
	SessionLog.stop()
	var md := SessionLog.generate_summary(cid, sid)
	check(not md.contains("  \n"), "#8 no trailing-space hard breaks in the summary")
	check(md.split("\n")[0].contains("**Date:** 2026-12-10 · **Played:**"), "#8 meta line in one paragraph: " + md.split("\n")[0])
	var back := str(nmd.call("from_notion", nmd.call("to_notion", md)))
	# NotionMd drops the final line break of every document (not specific to the summary)
	check(back == md.trim_suffix("\n"), "#8 Notion round trip keeps the summary:\n%s\n---\n%s" % [JSON.stringify(md), JSON.stringify(back)])
	var ex := SessionLog.export_markdown(cid, sid)
	check(not ex.contains("  \n"), "#8 no hard breaks in the export")


## #9: a German summary's "Notes for next time" are found with an English UI (and vice versa).
func _test_next_time_language(cid: String) -> void:
	var s1 := Campaigns.create_session(cid, "Lang 1")
	var s2 := Campaigns.create_session(cid, "Lang 2")
	I18n.setup("de")
	var md := SessionLog.generate_summary(cid, str(s1["id"]))
	var heading := "## " + I18n.t("Notes for next time")
	check(heading != "## Notes for next time" and md.contains(heading + "\n- "), "#9 German heading in the summary")
	SessionLog.set_summary(cid, str(s1["id"]), md.replace(heading + "\n- ", heading + "\n- Die Fähre fährt um Mitternacht"))
	I18n.setup("en")
	var p := SessionLog.previously_on(cid, str(s2["id"]))
	check(str(p.get("next_time", "")).contains("Fähre"), "#9 German next-time notes found in the English UI: %s" % [p])
	check(JournalSummary.next_time_notes("## Notes for next time\n- Bring rope\n## Other\n- no") == "- Bring rope", "#9 English heading")
	I18n.setup("de")
	check(JournalSummary.next_time_notes("## notes for next time\n- Bring rope") == "- Bring rope", "#9 English summary in the German UI")
	I18n.setup("en")


## #11: rolls of the dice module are logged automatically (GM-only unless public), once per roll.
func _test_dice(cid: String) -> void:
	var path := "res://dice/dice_hub.gd"
	if not ResourceLoader.exists(path):
		print("journal_fix_test: dice module missing — dice logging skipped")
		return
	var hub: Object = (load(path) as GDScript).call("get_hub")
	var s := Campaigns.create_session(cid, "Dice")
	var sid := str(s["id"])
	hub.call("record", {"ok": true, "notation": "1d20", "total": 7, "visibility": "public"})
	check(SessionLog.entries(cid, sid).is_empty(), "#11 no log without a live session")
	SessionLog.start(cid, sid)
	var r: Dictionary = hub.call("record", {"ok": true, "notation": "1d20+4", "label": "Scimitar", "total": 24, "who": "Goblin", "crit": true, "visibility": "gm"})
	var last: Dictionary = SessionLog.entries(cid, sid)[-1]
	check(str(last["kind"]) == "dice", "#11 dice entry logged")
	check(str(last["text"]) == "Goblin: Scimitar 1d20+4 = 24 (natural 20)", "#11 dice text: " + str(last["text"]))
	check(bool(last["gm_only"]), "#11 GM roll is GM-only")
	check(str(last["refs"].get("roll", "")) == str(r["id"]), "#11 roll id in refs")
	hub.call("record", {"ok": true, "notation": "2d20kh1+5", "total": 18, "mode": "adv", "visibility": "public"})
	last = SessionLog.entries(cid, sid)[-1]
	check(not bool(last["gm_only"]) and str(last["text"]) == "2d20kh1+5 = 18 (with advantage)", "#11 public roll: " + str(last["text"]))
	var n := SessionLog.entries(cid, sid).size()
	hub.call("record", {"ok": false, "error": "bad", "formula": "1dx"})
	check(SessionLog.entries(cid, sid).size() == n, "#11 failed rolls are not logged")
	I18n.setup("de")
	check(SessionLog.dice_text({"notation": "1d20", "total": 1, "fumble": true, "mode": "dis"}) == "1d20 = 1 (mit Nachteil, natürliche 1)", "#11 German dice text: " + SessionLog.dice_text({"notation": "1d20", "total": 1, "fumble": true, "mode": "dis"}))
	I18n.setup("en")
	SessionLog.stop()


## The live-following panel (Play dock) stays on a paused session and says so.
func _test_panel_paused(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Panel pause")
	var sid := str(s["id"])
	var p := SessionLogPanel.new()
	p.setup()
	add_child(p)
	SessionLog.start(cid, sid)
	await get_tree().process_frame
	SessionLog.pause()
	await get_tree().process_frame
	check(p.session_id == sid and p._body.visible, "panel stays on the paused session")
	check(p._sub.text.begins_with("Paused"), "panel says paused: " + p._sub.text)
	s = Campaigns.get_session(cid, sid)
	CampaignOps.finish_session(s)
	await get_tree().process_frame
	check(SessionLog.paused_session().is_empty(), "finish clears the pause")
	p.queue_free()
	await get_tree().process_frame


# ================================================================ round 2

## Switch the workspace the way App.set_workspace does (path, Campaigns reload, SessionLog handler)
## without emitting the signal (see _restart).
func _switch_workspace(path: String) -> void:
	App._set_workspace_path(path)
	Campaigns.reload()
	SessionLog._on_workspace_changed()
	await get_tree().process_frame


func _texts(path: String) -> Array:
	var d: Variant = Store.read_json(path, {})
	var out: Array = []
	for e: Variant in (d.get("entries", []) if d is Dictionary else []):
		out.append(str(e.get("text", "")))
	return out


## #12: switching the workspace while live flushes the live log into the OLD workspace (pending entry +
## closed run) and never overwrites the log of a copy of that workspace with the same ids.
func _test_workspace_switch(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Switch")
	var sid := str(s["id"])
	var old_ws := App.workspace
	var old_path := JournalStore.path_for(cid, sid)
	var ws2 := old_ws.get_base_dir().path_join("jfix-copy-%d" % Time.get_ticks_msec())
	var sess_rel := Campaigns.session_dir(cid, sid).trim_prefix(old_ws)
	var camp_rel := Campaigns.campaign_dir(cid).trim_prefix(old_ws)
	DirAccess.make_dir_recursive_absolute(ws2 + sess_rel)
	for f in DirAccess.get_files_at(old_ws + camp_rel):
		if f.ends_with(".json"):
			Store.write_json(ws2 + camp_rel + "/" + f, Store.read_json(old_ws + camp_rel + "/" + f, {}))
	for f in DirAccess.get_files_at(old_ws + sess_rel):
		if f.ends_with(".json") and f != JournalStore.FILE:
			Store.write_json(ws2 + sess_rel + "/" + f, Store.read_json(old_ws + sess_rel + "/" + f, {}))
	var copy_log := JournalStore.empty_log(cid, sid)
	copy_log["entries"] = [JournalStore.make_entry("note", "COPY-ONLY entry")]
	Store.write_json(ws2 + sess_rel + "/" + JournalStore.FILE, copy_log)
	SessionLog.start(cid, sid)
	SessionLog.add("note", "said right before the switch", {"auto": false})
	check(SessionLog.has_pending(), "#12 precondition: the entry is not saved yet")
	await _switch_workspace(ws2)
	check(not SessionLog.is_live(), "#12 not live after the switch")
	var old_texts := _texts(old_path)
	check(old_texts.has("said right before the switch"), "#12 the old workspace keeps the pending entry: %s" % [old_texts])
	var runs: Array = (Store.read_json(old_path, {}) as Dictionary).get("runs", [])
	check(not runs.is_empty() and not str(runs[-1].get("end", "")).is_empty(), "#12 the old workspace's run is closed: %s" % [runs])
	var copy_texts := _texts(ws2 + sess_rel + "/" + JournalStore.FILE)
	check(copy_texts == ["COPY-ONLY entry"], "#12 the copy's log is untouched: %s" % [copy_texts])
	var in_copy: Array = []
	for e: Dictionary in SessionLog.entries(cid, sid):
		in_copy.append(str(e["text"]))
	check(in_copy == ["COPY-ONLY entry"], "#12 after the switch the copy's own log is shown: %s" % [in_copy])
	# an edit in the new workspace goes to the new workspace only
	SessionLog.add_to(cid, sid, "note", "edited in the copy", {"auto": false})
	SessionLog.flush()
	check(_texts(ws2 + sess_rel + "/" + JournalStore.FILE).has("edited in the copy"), "#12 edits in the copy are saved in the copy")
	check(not _texts(old_path).has("edited in the copy"), "#12 ... and not in the old workspace")
	await _switch_workspace(old_ws)
	check(App.workspace == old_ws and not Campaigns.get_session(cid, sid).is_empty(), "#12 back in the old workspace")
	check(JournalStore.write({"campaign_id": cid, "session_id": "gone"}, "/nonexistent-dir-jfix/log.json") == false, "#12 write to a missing folder is refused")


## #13: edits made in the saved summary note (Notes view, sync) are taken into the editor and never
## overwritten by "Update note".
func _test_note_edits(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Note edits")
	var sid := str(s["id"])
	SessionLog.add_to(cid, sid, "story", "The party found the sewers", {"auto": false})
	var n := SessionLog.save_summary_note(cid, sid)
	check(not n.is_empty() and SessionLog.summary_state(cid, sid) == "same", "#13 saved note is in sync")
	# the GM edits the note on the go (Notes view / synced back from Notion)
	var note := Notes.get_note(str(n["id"]))
	note["body"] = str(note["body"]).trim_suffix("\n") + "\n- Bring the map of the sewers"
	Notes.save_note(note)
	check(SessionLog.summary_state(cid, sid) == "note", "#13 the note edit is detected: " + SessionLog.summary_state(cid, sid))
	var ed := SessionSummaryEditor.new()
	ed.setup(cid, sid, 200)
	add_child(ed)
	await get_tree().process_frame
	check(ed.get_text().contains("Bring the map of the sewers"), "#13 the editor shows the note's edit")
	check(not ed.has_conflict(), "#13 no conflict when only the note changed")
	ed._save_note()   # "Update note"
	check(str(Notes.get_note(str(n["id"]))["body"]).contains("Bring the map of the sewers"), "#13 Update note keeps the note's edit")
	# an edit arriving while the editor is open is taken over at once
	note = Notes.get_note(str(n["id"]))
	note["body"] = str(note["body"]) + "\n- Ask about the key"
	Notes.save_note(note)
	await get_tree().process_frame
	check(ed.get_text().contains("Ask about the key"), "#13 a note edit while the editor is open appears in it")
	_free(ed)
	# API: a stale draft never overwrites the note silently
	SessionLog.get_log(cid, sid)["summary"] = "stale"
	note = Notes.get_note(str(n["id"]))
	note["body"] = str(note["body"]) + "\n- Third edit"
	Notes.save_note(note)
	check(SessionLog.save_summary_note(cid, sid).is_empty(), "#13 conflicting save is refused without overwrite")
	check(str(Notes.get_note(str(n["id"]))["body"]).contains("Third edit"), "#13 the note keeps its edit")
	check(not SessionLog.save_summary_note(cid, sid, true, true).is_empty(), "#13 ... and written with overwrite")


## #13: note AND draft changed → the editor shows the bar; Load note / overwrite resolve it.
func _test_note_edit_conflict(cid: String) -> void:
	var s := Campaigns.create_session(cid, "Conflict")
	var sid := str(s["id"])
	SessionLog.set_summary(cid, sid, "# Summary\n- base")
	var n := SessionLog.save_summary_note(cid, sid)
	SessionLog.set_summary(cid, sid, "# Summary\n- base\n- mine")
	var note := Notes.get_note(str(n["id"]))
	note["body"] = "# Summary\n- base\n- theirs"
	Notes.save_note(note)
	check(SessionLog.summary_state(cid, sid) == "conflict", "#13 both changed = conflict")
	var ed := SessionSummaryEditor.new()
	ed.setup(cid, sid, 200)
	add_child(ed)
	check(ed.has_conflict() and ed.get_text().contains("mine"), "#13 editor keeps the draft and shows the conflict bar")
	ed._load_note()
	check(ed.get_text().contains("theirs") and not ed.has_conflict(), "#13 Load note takes the note's text")
	check(SessionLog.summary_state(cid, sid) == "same", "#13 in sync after Load note")
	# conflict while the editor is open: the GM typed, then the note changes; the GM confirms the overwrite
	ed._editor.text = "# Summary\n- mine again"
	SessionLog.set_summary(cid, sid, "# Summary\n- mine again")
	note = Notes.get_note(str(n["id"]))
	note["body"] = "# Summary\n- theirs again"
	Notes.save_note(note)
	check(ed.has_conflict() and ed.get_text().contains("mine again"), "#13 a note edit during typing shows the bar, the typed text stays")
	ed._do_save(true)
	check(str(Notes.get_note(str(n["id"]))["body"]).contains("mine again"), "#13 confirmed overwrite writes the draft")
	check(SessionLog.summary_state(cid, sid) == "same" and not ed.has_conflict(), "#13 in sync after the overwrite")
	_free(ed)
	# unsaved draft edits with an unchanged note are not a conflict
	SessionLog.set_summary(cid, sid, "# Summary\n- only mine")
	check(SessionLog.summary_state(cid, sid) == "draft", "#13 draft-only change")
	# a sync round trip that only drops the final newline / trailing spaces is no change
	SessionLog.save_summary_note(cid, sid)
	note = Notes.get_note(str(n["id"]))
	note["body"] = str(note["body"]).strip_edges().replace("\n", "  \n")
	Notes.save_note(note)
	check(SessionLog.summary_state(cid, sid) == "same", "#13 whitespace-only differences are no edit")
	# logs saved by the previous version (no summary_synced): an empty draft follows the note
	SessionLog.get_log(cid, sid)["summary_synced"] = ""
	SessionLog.get_log(cid, sid)["summary"] = ""
	check(SessionLog.refresh_summary(cid, sid) == "note" and SessionLog.get_summary(cid, sid).contains("only mine"), "#13 legacy log: empty draft takes the note")


## #13: "Previously on" reads the notes for next time from the note when it was edited there.
func _test_next_time_from_note(cid: String) -> void:
	var s1 := Campaigns.create_session(cid, "Prev 1")
	var s2 := Campaigns.create_session(cid, "Prev 2")
	var sid1 := str(s1["id"])
	var md := SessionLog.generate_summary(cid, sid1)
	SessionLog.set_summary(cid, sid1, md.replace("## Notes for next time\n- ", "## Notes for next time\n- Bring rope"))
	var n := SessionLog.save_summary_note(cid, sid1)
	var note := Notes.get_note(str(n["id"]))
	note["body"] = str(note["body"]).replace("- Bring rope", "- Bring rope\n- Ask the duke about the key")
	Notes.save_note(note)
	var p := SessionLog.previously_on(cid, str(s2["id"]))
	check(str(p.get("next_time", "")).contains("Ask the duke"), "#13 previously_on uses the note's edit: %s" % [p.get("next_time", "")])
	check(SessionLog.summary_text(cid, sid1).contains("Ask the duke"), "#13 summary_text = note")
	# draft edited, note unchanged → the draft is newer
	SessionLog.refresh_summary(cid, sid1)
	SessionLog.set_summary(cid, sid1, SessionLog.get_summary(cid, sid1).replace("- Bring rope", "- Bring rope and torches"))
	p = SessionLog.previously_on(cid, str(s2["id"]))
	check(str(p.get("next_time", "")).contains("torches"), "#13 an unsaved draft edit is newer than the note: %s" % [p.get("next_time", "")])


## #15: a manual entry added later to a past session gets no in-game time from today's calendar.
func _test_late_entry_game_time(cid: String) -> void:
	var path := "res://calendar/campaign_calendar.gd"
	if not ResourceLoader.exists(path):
		print("journal_fix_test: calendar module missing — #15 skipped")
		return
	var cal: GDScript = load(path)
	cal.call("get_state", cid)
	cal.call("save", cid)
	var s := Campaigns.create_session(cid, "Bridge")
	var sid := str(s["id"])
	SessionLog.start(cid, sid)
	var live_e := SessionLog.add("note", "Fought at the bridge", {"auto": false})
	SessionLog.stop()
	check(not str(live_e.get("game_time", "")).is_empty(), "#15 live entries are stamped with the in-game time")
	var before := SessionLog.generate_summary(cid, sid).split("\n")[0]
	cal.call("advance", cid, 60 * 24 * 40, "advance")
	var panel := SessionLogPanel.new()
	panel.setup({"campaign_id": cid, "session_id": sid})
	add_child(panel)
	await get_tree().process_frame
	var late := panel.add_manual("Forgot: they kept the silver key")
	panel.queue_free()
	check(not late.is_empty() and str(late.get("game_time", "")).is_empty(), "#15 late entry has no in-game time: '%s'" % str(late.get("game_time", "")))
	var after := SessionLog.generate_summary(cid, sid).split("\n")[0]
	check(before.get_slice("In-game:", 1) == after.get_slice("In-game:", 1), "#15 the session's in-game span is unchanged:\n%s\n%s" % [before, after])
	var explicit := SessionLog.add_to(cid, sid, "note", "explicit time", {"auto": false, "game_time": "Day 1"})
	check(str(explicit.get("game_time", "")) == "Day 1", "#15 an explicit game_time is kept")
	SessionLog.remove_entry(cid, sid, str(explicit["id"]))


func _free(c: Node) -> void:
	if c.get_parent() != null:
		c.get_parent().remove_child(c)
	c.free()
