extends Node
## Autoload `SessionLog` — the running session log (F2).
##
## One log per campaign session, stored as JSON next to the session (see JournalStore).
## A session is LIVE while it is being played: it starts automatically when a session CHANGES to
## "Running" (Campaigns → Start session, starting a scene), when Play shows a scene of a running
## session, or on "Resume" of a running session another session had taken over. Lifecycle (wave 8):
## pause(reason) closes the run silently (Play left the scene, the window closes, the GM pauses), the
## same game night continues quietly; end() ("End session", finishing the session) writes "Session
## ended" and offers the summary (signal session_ended). Saving a running session (recap, checklist,
## rename) never starts or steals the log. While live, anything may log events:
##
##     SessionLog.add("door", "", {"door": wall_id})                 # suggested text "Door opened"
##     SessionLog.add("enemy_defeated", JournalKinds.text_for("enemy_defeated", "Goblin"), {"token": tid})
##     SessionLog.log_event("encounter", ["3 Goblins"], {"scene": scene_id})
##
## add() is a no-op (returns {}) when no session is live and never raises: bad input is
## coerced. Standard kinds + suggested texts: JournalKinds (journal/journal_kinds.gd).
## Logs of other (not live) sessions are read/edited through the *_to / get_log functions.

## The live session changed (started, stopped or switched).
signal live_changed
## Entries (or the summary) of a session log changed.
signal log_changed(session_id: String)
## The GM ended a session (end(): "End session" or finishing it) — the UI may offer the summary.
signal session_ended(campaign_id: String, session_id: String)
## The HP event settings of a campaign changed (set_hp_event / reset_hp_settings).
signal hp_settings_changed(campaign_id: String)

const SAVE_DELAY := 1.5
## Identical automatic events (kind + text + refs + gm_only) closer than this are merged (double wiring
## safety) — only when a ref names the object (door, token, roll …), never manual or ref-less entries.
const DEDUPE_SECONDS := 2.0
## Refs that only give context: they do not make two events "the same object".
const CONTEXT_REFS := ["scene", "map", "level"]
const _DICE_HUB := "res://dice/dice_hub.gd"
const _CALENDAR := "res://calendar/campaign_calendar.gd"
const _CALENDAR_STAMPS := ["stamp", "now_text"]
## A pause shorter than this (or on the same date) is the same game night: resuming writes nothing.
const QUIET_RESUME_HOURS := 6.0
## HP events (journalgap): an HP change undone within this many seconds is a correction / bounce — the
## entry it caused is taken back. A minor event (bloodied, critical, recovered) is not repeated for the
## same creature within HP_REPEAT_SECONDS, nor logged when it reverses the creature's previous minor
## event within that time (HP bouncing around a threshold) — journalgap-fix r2: such a held-back event is
## logged once the window has passed if the creature is still in that state (the log ends with the current
## state), and a minor event that only repeats what the log already says is never logged again.
const HP_CORRECTION_SECONDS := 10.0
const HP_REPEAT_SECONDS := 90.0
## journalgap-fix r2: a MAJOR event ("down") is taken back only by an exact undo within this many seconds (a
## misclick); "back on their feet" is never taken back by a new drop to 0 — that is a new "down".
const HP_MAJOR_CORRECTION_SECONDS := 4.0
## After a quit request the app normally exits at once; if it is still running after this many seconds
## (quit cancelled), the paused run is reopened quietly.
const QUIT_CHECK_SECONDS := 3.0

var _live_cid := ""
var _live_sid := ""
var _logs: Dictionary = {}          # session id -> log doc (cache)
var _paths: Dictionary = {}         # session id -> absolute log.json path, fixed when the log was loaded (#12)
var _dirty: Dictionary = {}         # session id -> true
var _seen_status: Dictionary = {}   # session id -> last observed status (seeded from disk at start-up)
var _paused: Dictionary = {}        # session id -> campaign id: the GM paused logging (no automatic restart)
var _last_paused := {}              # {campaign_id, session_id} of the most recently paused session
var _displaced: Dictionary = {}     # session id -> true: still "running", but another session took the log over
var _play_scene_id := ""            # last Play scene seen (a different id = a scene was started)
var _play_sid := ""                 # session of the last scene Play ran (journalgap: Play left → pause("play"))
var _save_timer: Timer
# journalgap (wave 8)
var _soft: Dictionary = {}          # session id -> campaign id: paused softly (Play left, quit, displaced …)
var _ended: Dictionary = {}         # session id -> campaign id: ended by the GM (no automatic restart)
var _last_live: Dictionary = {}     # campaign id -> session id that was live last (in-game time stamps)
var _recent := {}                   # {campaign_id, session_id} live most recently
var _quit_session := {}             # {campaign_id, session_id} paused by a quit request
var _quit_timer: Timer
var _hp: Dictionary = {}            # session id -> {token key -> {band, last: {event, entry, unix, prev}, at: {event -> unix}}}
var _hits: Dictionary = {}          # token key -> {entry, amount, actor, target, unix}: the last damage of a character (merged)
var _hp_settings: Dictionary = {}   # campaign id -> JournalHp settings (cache)
var _clock_skew := 0.0              # tests: shifts the clock of the HP dedupe windows
var _hp_timer: Timer                # journalgap-fix r2: logs held-back HP events when their window has passed
## journalgap-fix: the journal's own Play HP watcher (JournalHpWatch) — HP events need no call from play/.
var hp_watch: JournalHpWatch
## Entry kinds of Play's wave-7 HP logging (PlayJournal: "bloodied" as kind "hp", party "character_down").
## While hp_watch is active, automatic add() calls of these kinds are dropped: the watcher logs them as
## configured (JournalHp settings, GM-only rules, dedupe). Manual entries (auto = false) are kept.
const WATCHED_KINDS := ["hp", "character_down"]


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DELAY
	_save_timer.timeout.connect(flush)
	add_child(_save_timer)
	_quit_timer = Timer.new()
	_quit_timer.one_shot = true
	_quit_timer.wait_time = QUIT_CHECK_SECONDS
	_quit_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_quit_timer.timeout.connect(_on_quit_cancelled)
	add_child(_quit_timer)
	_hp_timer = Timer.new()
	_hp_timer.one_shot = true
	_hp_timer.timeout.connect(_on_hp_timer)
	add_child(_hp_timer)
	App.workspace_changed.connect(_on_workspace_changed)
	Campaigns.changed.connect(_on_campaigns_changed)
	var play := _play()
	if play != null and play.has_signal("scene_changed"):
		play.connect("scene_changed", _on_play_scene_changed)
	if play != null and bool(play.call("is_running")):
		_play_scene_id = str((play.call("active_scene") as Dictionary).get("id", ""))
		_play_sid = str((play.call("active_scene") as Dictionary).get("session_id", ""))
	_seed_status()
	_seed_paused()
	_connect_calendar.call_deferred()
	_connect_dice.call_deferred()
	hp_watch = JournalHpWatch.new(self)
	hp_watch.connect_play(play)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_live():
		# closing the window = a soft pause (no "Session ended"): the session stays "running" and the
		# same game night continues quietly after a restart
		_quit_session = live()
		pause("quit")
		if _quit_timer != null and _quit_timer.is_inside_tree():
			_quit_timer.start()
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		flush()


## Still running QUIT_CHECK_SECONDS after a close request: the quit was cancelled — reopen the run.
func _on_quit_cancelled() -> void:
	var q := _quit_session
	_quit_session = {}
	if q.is_empty() or is_live() or not _soft.has(str(q.get("session_id", ""))):
		return
	start(str(q["campaign_id"]), str(q["session_id"]))


func _exit_tree() -> void:
	flush()

# ================================================================ live session

func is_live() -> bool:
	return not _live_sid.is_empty()


## {campaign_id, session_id} of the live session ({} if none).
func live() -> Dictionary:
	return {"campaign_id": _live_cid, "session_id": _live_sid} if is_live() else {}


## The live session document ({} if none).
func live_session() -> Dictionary:
	return Campaigns.get_session(_live_cid, _live_sid) if is_live() else {}


## Start logging `session_id` live (an explicit start: "Log live now", Start session / Resume, a scene
## start in Play). Another live session is paused first (it was displaced, no "Session ended").
## Lifecycle entries (journalgap, wave 8): "Session started" on the very first run; "Session resumed"
## after a real end() of THIS session, or after a pause on another game day; continuing on the same
## game day after a pause (Play left, app quit, GM pause) writes nothing — only a new run starts.
## Returns false if the session does not exist.
func start(campaign_id: String, session_id: String) -> bool:
	if campaign_id.is_empty() or session_id.is_empty():
		return false
	if _live_sid == session_id and _live_cid == campaign_id:
		return true
	var s := Campaigns.get_session(campaign_id, session_id)
	if s.is_empty():
		return false
	if is_live():
		var old_sid := _live_sid
		var old := Campaigns.get_session(_live_cid, old_sid)
		pause("displaced")
		if str(old.get("status", "")) == "running":
			_displaced[old_sid] = true   # "Resume" on it later takes the log back
	_unpause(session_id)
	_ended.erase(session_id)
	_displaced.erase(session_id)
	_quit_session = {}
	_live_cid = campaign_id
	_live_sid = session_id
	_last_live[campaign_id] = session_id
	_recent = {"campaign_id": campaign_id, "session_id": session_id}
	_seen_status[session_id] = str(s.get("status", ""))
	var journal := get_log(campaign_id, session_id)
	var runs: Array = journal["runs"]
	var first: bool = runs.is_empty()
	# the app was quit (or crashed) while live: close that run at its last entry
	JournalStore.close_open_run(journal)
	var kind := "session_start"
	if not first:
		var state := JournalStore.log_state(journal)
		kind = "session_resume"
		if state != "ended" and JournalStore.same_game_day(JournalStore.paused_time(journal), Store.now_iso(), QUIET_RESUME_HOURS):
			kind = ""   # the same game night continues: no "Session resumed" noise
	runs.append({"start": Store.now_iso(), "end": ""})
	journal["state"] = "live"
	journal["paused_at"] = ""
	journal["pause_reason"] = ""
	if not kind.is_empty():
		_append(journal, JournalStore.make_entry(kind, JournalKinds.text_for(kind), _stamp_data(campaign_id, {})))
	_mark(session_id, true)
	live_changed.emit()
	return true


## End the session (the explicit "End session"): writes "Session ended", closes the run, saves at once
## and emits session_ended (the UI offers the summary). Works on the live session, or — with ids or
## when nothing is live — on a paused one. After an end, automatic starts (Play events, add()) do not
## restart the session; start() / Resume / a scene START in Play / the status changing to running do,
## and then write "Session resumed". Returns false if there was nothing to end.
func end(campaign_id: String = "", session_id: String = "") -> bool:
	var cid := campaign_id
	var sid := session_id
	if sid.is_empty():
		if is_live():
			cid = _live_cid
			sid = _live_sid
		else:
			var p := paused_session()
			cid = str(p.get("campaign_id", ""))
			sid = str(p.get("session_id", ""))
	if sid.is_empty() or Campaigns.get_session(cid, sid).is_empty():
		return false
	var was_live := sid == _live_sid and cid == _live_cid
	if was_live:
		hp_catch_up(true)   # journalgap-fix r2: the log ends with the creatures' current state
	var journal := get_log(cid, sid)
	if not was_live:
		var state := JournalStore.log_state(journal)
		if state == "ended" or state == "new":
			return false
		JournalStore.close_open_run(journal)
	var stamp := _stamp_data(cid, {}) if _stampable(cid, sid) else {}
	_append(journal, JournalStore.make_entry("session_end", JournalKinds.text_for("session_end"), stamp))
	var runs: Array = journal["runs"]
	if not runs.is_empty() and str(runs[-1].get("end", "")).is_empty():
		runs[-1]["end"] = Store.now_iso()
	journal["state"] = "ended"
	journal["paused_at"] = ""
	journal["pause_reason"] = ""
	_unpause(sid)
	_displaced.erase(sid)
	_ended[sid] = cid
	_recent = {"campaign_id": cid, "session_id": sid}
	if was_live:
		_live_cid = ""
		_live_sid = ""
	_mark(sid, true)
	live_changed.emit()
	session_ended.emit(cid, sid)
	return true


## Old name of end() (kept for compatibility): ends the live session with "Session ended" — with one
## exception: the wave-7 Play wiring (PlayJournal._end_live) calls stop() right when Play stops showing a
## scene of the live session ("End scene" / leaving Play). That is no end of the session but a soft
## pause("play"), so the same game night continues quietly. New code calls pause("play") / end() directly
## (see journal/README.md "Lifecycle — what Play calls").
func stop() -> void:
	if not is_live():
		return
	if _play_left_live_scene():
		pause("play")
	else:
		end()


## Play is not running any more, but the scene it showed last belonged to the live session.
func _play_left_live_scene() -> bool:
	var play := _play()
	if play == null or bool(play.call("is_running")):
		return false
	return not _play_sid.is_empty() and _play_sid == _live_sid


## Pause the live session: the run closes, NO entry is written. reason:
##   "gm"        the GM paused logging ("Pause logging"): no automatic restart until start() ("Log live
##               now" / resume()), a scene START in Play or the session status changing to running
##   "play"      Play left the scene ("End scene" / "Stop playing")    — soft pause
##   "quit"      the app window is closing                              — soft pause
##   "workspace" / "displaced" (another session took the log) / any other — soft pause
## A soft pause resumes by itself on the next Play scene / event of that session (the same game day:
## quietly, see start()). Nothing happens when no session is live.
func pause(reason: String = "gm") -> void:
	if not is_live():
		return
	hp_catch_up(true)   # journalgap-fix r2: held-back HP events are written before the run closes
	var sid := _live_sid
	var cid := _live_cid
	var journal := get_log(cid, sid)
	var runs: Array = journal["runs"]
	var now := Store.now_iso()
	if not runs.is_empty() and str(runs[-1].get("end", "")).is_empty():
		runs[-1]["end"] = now
	journal["state"] = "paused"
	journal["paused_at"] = now
	journal["pause_reason"] = reason if not reason.is_empty() else "gm"
	if reason == "gm" or reason.is_empty():
		_paused[sid] = cid
	else:
		_soft[sid] = cid
	_last_paused = {"campaign_id": cid, "session_id": sid}
	_recent = {"campaign_id": cid, "session_id": sid}
	_live_cid = ""
	_live_sid = ""
	_mark(sid, true)
	live_changed.emit()


## Resume a paused session (the GM's "Resume logging"): the given one, else the most recently paused
## one, else the session of the scene Play is showing. Same rules as start(). False if none.
func resume(campaign_id: String = "", session_id: String = "") -> bool:
	var cid := campaign_id
	var sid := session_id
	if sid.is_empty():
		var p := paused_session()
		if p.is_empty():
			var play := _play()
			if play != null and bool(play.call("is_running")):
				var sc: Dictionary = play.call("active_scene")
				p = {"campaign_id": str(sc.get("campaign_id", "")), "session_id": str(sc.get("session_id", ""))}
		cid = str(p.get("campaign_id", ""))
		sid = str(p.get("session_id", ""))
	return start(cid, sid)


## True while `session_id` is paused (by the GM, or softly: Play left, app quit, displaced).
func is_paused(session_id: String) -> bool:
	return _paused.has(session_id) or _soft.has(session_id)


## Why `session_id` is paused ("gm", "play", "quit", "workspace", "displaced" …; "" = not paused).
func pause_reason(session_id: String) -> String:
	if _paused.has(session_id):
		return "gm"
	if _soft.has(session_id):
		return str(get_log(str(_soft[session_id]), session_id).get("pause_reason", "play"))
	return ""


## {campaign_id, session_id} of the most recently paused session that is still paused ({} if none).
func paused_session() -> Dictionary:
	if _last_paused.is_empty() or not is_paused(str(_last_paused.get("session_id", ""))):
		return {}
	return _last_paused.duplicate()


## The session that was live most recently (live, paused or just ended; {} if none since start-up).
## The live-following log panel stays on it, so "Resume logging" / the summary are at hand.
func recent_session() -> Dictionary:
	if is_live():
		return live()
	if _recent.is_empty() or Campaigns.get_session(str(_recent.get("campaign_id", "")), str(_recent.get("session_id", ""))).is_empty():
		return {}
	return _recent.duplicate()


## Lifecycle state of a session log: "live" | "paused" | "ended" | "new" (see JournalStore.log_state).
func log_state(campaign_id: String, session_id: String) -> String:
	if session_id == _live_sid and campaign_id == _live_cid and is_live():
		return "live"
	var st := JournalStore.log_state(get_log(campaign_id, session_id))
	return "paused" if st == "live" else st


func _unpause(session_id: String) -> void:
	var had := _paused.erase(session_id)
	had = _soft.erase(session_id) or had
	if had:
		if str(_last_paused.get("session_id", "")) == session_id:
			_last_paused = {}
		live_changed.emit()

# ================================================================ adding entries

## Log an event in the LIVE session. kind: JournalKinds key (or any string); text "" = suggested
## text of the kind. data: gm_only (bool), auto (bool, default true), refs {…} and/or flat ref
## keys (scene, map, level, token, enemy, character, door, handout, note, encounter, roll),
## game_time (label override). The active Play scene is added to refs automatically.
## Returns the entry, {} when no session is live (no-op).
func add(kind: String, text: String = "", data: Dictionary = {}) -> Dictionary:
	if str(kind) in WATCHED_KINDS and hp_watch != null and hp_watch.active and not (data is Dictionary and not bool(data.get("auto", true))):
		return {}   # journalgap-fix: Play's legacy HP entries — the HP watcher logs these (see WATCHED_KINDS)
	if not is_live():
		_auto_start_from_play()
	if not is_live():
		return {}
	return add_to(_live_cid, _live_sid, kind, text, data)


## add() with a suggested text built from args (see JournalKinds.text_for).
func log_event(kind: String, args: Variant = [], data: Dictionary = {}) -> Dictionary:
	return add(kind, JournalKinds.text_for(str(kind), args), data)


## Add an entry to any session's log (live or not; used by the GM's manual entries).
## Returns the entry ({} if the session does not exist or the text is empty for a manual note).
func add_to(campaign_id: String, session_id: String, kind: String, text: String = "", data: Dictionary = {}) -> Dictionary:
	if Campaigns.get_session(str(campaign_id), str(session_id)).is_empty():
		return {}
	var k := str(kind).strip_edges()
	if k.is_empty():
		k = "note"
	var t := str(text).strip_edges()
	if t.is_empty():
		t = JournalKinds.text_for(k)
	if t.is_empty() or t == "%s":
		return {}
	var d: Dictionary = data.duplicate(true) if data is Dictionary else {}
	if session_id == _live_sid:
		var play := _play()
		if play != null and bool(play.call("is_running")):
			var sc: Dictionary = play.call("active_scene")
			if str(sc.get("session_id", "")) == session_id and not d.has("scene") and not (d.get("refs", {}) is Dictionary and (d.get("refs", {}) as Dictionary).has("scene")):
				d["scene"] = str(sc.get("id", ""))
	# the calendar's CURRENT in-game time belongs only to the session being played (live, or paused
	# while no other session of the campaign was played since): an entry added later to a past session
	# gets no in-game time (it would shift that session's span, #15)
	if _stampable(campaign_id, session_id):
		d = _stamp_data(campaign_id, d)
	var entry := JournalStore.make_entry(k, t, d)
	var journal := get_log(campaign_id, session_id)
	var same := _duplicate_of(journal["entries"], entry)
	if not same.is_empty():
		return same
	_append(journal, entry)
	_mark(session_id)
	return entry


## The earlier entry `entry` repeats (double wiring of the same event), {} if it is a new event.
## A dice roll id is unique: the same roll is never logged twice. Other automatic events merge only
## with the previous entry when kind, text, gm_only and refs match, a ref names the object (door,
## token …) and they are < DEDUPE_SECONDS apart. Manual entries and ref-less events never merge.
func _duplicate_of(entries_arr: Array, entry: Dictionary) -> Dictionary:
	if entries_arr.is_empty() or not bool(entry.get("auto", true)):
		return {}
	var refs: Dictionary = entry["refs"]
	var roll := str(refs.get("roll", ""))
	if not roll.is_empty():
		for i in range(entries_arr.size() - 1, maxi(-1, entries_arr.size() - 41), -1):
			if str((entries_arr[i]["refs"] as Dictionary).get("roll", "")) == roll:
				return entries_arr[i]
		return {}
	var identifying := false
	for key: String in refs:
		if not key in CONTEXT_REFS:
			identifying = true
	if not identifying:
		return {}
	var last: Dictionary = entries_arr[-1]
	if bool(last.get("auto", false)) and str(last["kind"]) == entry["kind"] and str(last["text"]) == entry["text"] \
			and bool(last["gm_only"]) == bool(entry["gm_only"]) and last["refs"] == refs \
			and absf(Store.f(last["unix"]) - Store.f(entry["unix"])) < DEDUPE_SECONDS:
		return last
	return {}


## Does the calendar's current in-game time belong to this session? The live session, or a paused one
## (Play left, GM pause, app restarted) while no other session of its campaign was live after it.
func _stampable(campaign_id: String, session_id: String) -> bool:
	if session_id == _live_sid and campaign_id == _live_cid:
		return true
	if _live_cid == campaign_id and is_live():
		return false
	var last := str(_last_live.get(campaign_id, ""))
	if not last.is_empty() and last != session_id:
		return false
	var journal := get_log(campaign_id, session_id)
	if not JournalStore.log_state(journal) in ["paused", "live"]:
		return false
	if last == session_id:
		return true
	# nothing of this campaign was live since the app started: only a running session paused on this
	# game day (old logs of past sessions keep their in-game span)
	return str(Campaigns.get_session(campaign_id, session_id).get("status", "")) == "running" \
		and JournalStore.same_game_day(JournalStore.paused_time(journal), Store.now_iso(), QUIET_RESUME_HOURS)


func _append(journal: Dictionary, entry: Dictionary) -> void:
	(journal["entries"] as Array).append(entry)

# ================================================================ reading / editing logs

## The (cached) log document of a session. Never null: unknown sessions give an empty log.
## Mutate only through the functions below (they mark it dirty and emit log_changed).
func get_log(campaign_id: String, session_id: String) -> Dictionary:
	if _logs.has(session_id):
		return _logs[session_id]
	var journal := JournalStore.read(campaign_id, session_id)
	if not Campaigns.get_session(campaign_id, session_id).is_empty():
		_logs[session_id] = journal
		# written back to THIS file even after a workspace switch (never into another workspace, #12)
		_paths[session_id] = JournalStore.path_for(campaign_id, session_id)
		# a run still open on disk while the session is not live = the app crashed / was killed while
		# live: end it at its last entry so the played time does not grow forever
		if session_id != _live_sid and JournalStore.close_open_run(journal):
			_dirty[session_id] = true
	return journal


## Entries of a session, chronological (shared dictionaries — do not mutate directly).
func entries(campaign_id: String, session_id: String) -> Array:
	return get_log(campaign_id, session_id)["entries"]


func has_entries(campaign_id: String, session_id: String) -> bool:
	return not entries(campaign_id, session_id).is_empty()


## changes: text, kind, gm_only (other keys ignored). Returns false if the entry is unknown.
func update_entry(campaign_id: String, session_id: String, entry_id: String, changes: Dictionary) -> bool:
	var e := JournalStore.find_entry(get_log(campaign_id, session_id), entry_id)
	if e.is_empty():
		return false
	if changes.has("text") and not str(changes["text"]).strip_edges().is_empty():
		e["text"] = str(changes["text"]).strip_edges()
	if changes.has("kind") and not str(changes["kind"]).is_empty():
		e["kind"] = str(changes["kind"])
	if changes.has("gm_only"):
		e["gm_only"] = bool(changes["gm_only"])
	_mark(session_id)
	return true


## An entry that was removed comes back to its place in time (redo in Play).
func put_back(campaign_id: String, session_id: String, entry: Dictionary) -> void:
	var list: Array = get_log(campaign_id, session_id)["entries"]
	if JournalStore.find_entry({"entries": list}, str(entry["id"])).is_empty():
		var at := list.size()
		while at > 0 and float((list[at - 1] as Dictionary).get("unix", 0.0)) > float(entry.get("unix", 0.0)):
			at -= 1
		list.insert(at, entry)
		_mark(session_id)


func remove_entry(campaign_id: String, session_id: String, entry_id: String) -> bool:
	var entries_arr: Array = get_log(campaign_id, session_id)["entries"]
	for i in entries_arr.size():
		if str(entries_arr[i]["id"]) == entry_id:
			entries_arr.remove_at(i)
			_mark(session_id)
			return true
	return false


## Remove all entries and runs of a session log (the summary draft stays).
func clear_log(campaign_id: String, session_id: String) -> void:
	var journal := get_log(campaign_id, session_id)
	(journal["entries"] as Array).clear()
	(journal["runs"] as Array).clear()
	if session_id == _live_sid:
		(journal["runs"] as Array).append({"start": Store.now_iso(), "end": ""})
	_mark(session_id, true)


## Editable summary draft of a session (markdown, "" = not written / generated yet).
func get_summary(campaign_id: String, session_id: String) -> String:
	return str(get_log(campaign_id, session_id).get("summary", ""))


func set_summary(campaign_id: String, session_id: String, text: String) -> void:
	var journal := get_log(campaign_id, session_id)
	if str(journal.get("summary", "")) == text:
		return
	journal["summary"] = text
	_mark(session_id)


## Generate (and keep as draft) the end-of-session summary. See JournalSummary.generate.
func generate_summary(campaign_id: String, session_id: String, include_gm: bool = true) -> String:
	var md := JournalSummary.generate(Campaigns.get_session(campaign_id, session_id), get_log(campaign_id, session_id), include_gm)
	set_summary(campaign_id, session_id, md)
	return md


## Save the summary draft (generated first if empty — with GM-only entries only if include_gm) as a
## Markdown note of type "session" in the notes folder "Sessions" of the campaign — it syncs like every
## other note. Updates the same note on later calls. Returns the note ({} on failure).
## Edits made in the note itself (Notes view, sync) are never lost silently (#13): if only the note
## changed, its text is taken into the draft first (nothing is overwritten); if the note AND the draft
## changed ("conflict"), the note is overwritten only with overwrite_note_edits = true, else {} is
## returned and nothing is written (the summary editor asks the GM first).
func save_summary_note(campaign_id: String, session_id: String, include_gm: bool = true, overwrite_note_edits: bool = false) -> Dictionary:
	var s := Campaigns.get_session(campaign_id, session_id)
	if s.is_empty():
		return {}
	var state := refresh_summary(campaign_id, session_id)
	if state == "conflict" and not overwrite_note_edits:
		return {}
	var md := get_summary(campaign_id, session_id)
	if md.strip_edges().is_empty():
		md = generate_summary(campaign_id, session_id, include_gm)
	var journal := get_log(campaign_id, session_id)
	var n := JournalSummary.save_note(s, md, str(journal.get("summary_note_id", "")))
	if n.is_empty():
		return n
	journal["summary_note_id"] = str(n["id"])
	journal["summary_synced"] = str(n.get("body", md))
	_mark(session_id, true)
	return n


## How the summary draft relates to its saved note (#13; the note body is read fresh from disk):
##   "none"     no note saved (or it was deleted)
##   "same"     draft and note have the same text
##   "draft"    the draft has unsaved edits, the note is unchanged since the last save
##   "note"     the note was edited outside the editor (Notes view, sync), the draft is unchanged
##   "conflict" both changed since the last save (or unknown for logs of older versions)
func summary_state(campaign_id: String, session_id: String) -> String:
	var note := summary_note(campaign_id, session_id)
	if note.is_empty():
		return "none"
	var journal := get_log(campaign_id, session_id)
	var body := _norm_md(str(note.get("body", "")))
	var draft := _norm_md(str(journal.get("summary", "")))
	if body == draft:
		return "same"
	var synced_raw := str(journal.get("summary_synced", ""))
	if synced_raw.is_empty():
		# saved by an older version: an empty draft simply follows the note
		return "note" if draft.is_empty() else "conflict"
	var synced := _norm_md(synced_raw)
	if body == synced:
		return "draft"
	if draft == synced:
		return "note"
	return "conflict"


## Bring the draft up to date with the saved note: when only the note was edited (state "note"), the
## draft becomes the note body (log_changed is emitted). Returns the state BEFORE (see summary_state);
## "note" therefore means "the note's text was taken over".
func refresh_summary(campaign_id: String, session_id: String) -> String:
	var state := summary_state(campaign_id, session_id)
	var journal := get_log(campaign_id, session_id)
	if state == "note":
		load_summary_from_note(campaign_id, session_id)
	elif state == "same":
		var body := str(summary_note(campaign_id, session_id).get("body", ""))
		if str(journal.get("summary_synced", "")) != body:
			journal["summary_synced"] = body
			_dirty[session_id] = true
	return state


## Replace the draft with the text of the saved note ("Load note"). Returns false if there is no note.
func load_summary_from_note(campaign_id: String, session_id: String) -> bool:
	var note := summary_note(campaign_id, session_id)
	if note.is_empty():
		return false
	var journal := get_log(campaign_id, session_id)
	var body := str(note.get("body", ""))
	journal["summary"] = body
	journal["summary_synced"] = body
	_mark(session_id)
	return true


## The newest summary text of a session: the note's text when it was edited outside the editor
## (states "note" / "conflict"), else the draft. Read-only (used by "Previously on…").
func summary_text(campaign_id: String, session_id: String) -> String:
	var state := summary_state(campaign_id, session_id)
	if state == "note" or state == "conflict":
		return str(summary_note(campaign_id, session_id).get("body", ""))
	return get_summary(campaign_id, session_id)


## Markdown compared for "did it change": line endings, trailing spaces and the final newline (which
## sync round trips drop) do not count — nor (journalgap, wave 8) what sync targets rewrite without
## changing the content: "*" / "+" bullets vs "-", "1)" vs "1.", trailing-backslash or two-space hard
## breaks, tabs vs spaces in indentation, runs of blank lines, "__bold__" vs "**bold**".
static func _norm_md(md: String) -> String:
	var lines := PackedStringArray()
	var blank := false
	for raw in md.replace("\r", "").split("\n"):
		var l := raw.replace("\t", "    ").strip_edges(false, true)
		if l.ends_with("\\"):
			l = l.trim_suffix("\\").strip_edges(false, true)
		var body := l.strip_edges(true, false)
		var indent := l.substr(0, l.length() - body.length())
		if body.begins_with("* ") or body.begins_with("+ "):
			body = "- " + body.substr(2)
		var dot := body.find(") ")
		if dot > 0 and dot <= 3 and body.substr(0, dot).is_valid_int():
			body = body.substr(0, dot) + ". " + body.substr(dot + 2)
		body = body.replace("__", "**")
		if body.is_empty():
			if blank:
				continue
			blank = true
		else:
			blank = false
		lines.append(indent + body)
	return "\n".join(lines).strip_edges()


## The note a session's summary was saved to ({} if none / deleted).
func summary_note(campaign_id: String, session_id: String) -> Dictionary:
	var id := str(get_log(campaign_id, session_id).get("summary_note_id", ""))
	return Notes.get_note(id) if not id.is_empty() and Notes.has_note(id) else {}


## "Previously on…" recap of the session played before `session_id` (see JournalSummary.previously_on).
func previously_on(campaign_id: String, session_id: String) -> Dictionary:
	return JournalSummary.previously_on(campaign_id, session_id)


## Full chronological log as Markdown (for export).
func export_markdown(campaign_id: String, session_id: String, include_gm: bool = true) -> String:
	return JournalSummary.log_markdown(Campaigns.get_session(campaign_id, session_id), get_log(campaign_id, session_id), include_gm)

# ================================================================ persistence

func _mark(session_id: String, immediate: bool = false) -> void:
	_dirty[session_id] = true
	log_changed.emit(session_id)
	if immediate:
		flush()
	elif is_inside_tree() and _save_timer != null and _save_timer.is_stopped():
		_save_timer.start()   # not restarted by later changes: dense events must not postpone the save


## Write all pending logs now.
func flush() -> void:
	if _save_timer != null and is_instance_valid(_save_timer):
		_save_timer.stop()
	for sid: String in _dirty.keys():
		if _logs.has(sid):
			JournalStore.write(_logs[sid], str(_paths.get(sid, "")))
	_dirty.clear()


## Pending unsaved changes (tests / quit handling).
func has_pending() -> bool:
	return not _dirty.is_empty()

# ================================================================ automatic start / stop

func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "campaign" and not id.is_empty() and Campaigns.get_campaign(id).is_empty():
		_forget_campaign(id)
		return
	if kind != "session" or id.is_empty():
		return
	var s := _find_session(id)
	if s.is_empty():
		# deleted session: drop its cached log (its folder went to the trash)
		_logs.erase(id)
		_paths.erase(id)
		_dirty.erase(id)
		_seen_status.erase(id)
		_displaced.erase(id)
		_ended.erase(id)
		_hp.erase(id)
		_unpause(id)
		if id == _live_sid:
			_live_cid = ""
			_live_sid = ""
			live_changed.emit()
		return
	var status := str(s.get("status", ""))
	var before := str(_seen_status.get(id, ""))
	_seen_status[id] = status
	if status != "running":
		if status == "done" or before == "running":
			_displaced.erase(id)
			if id == _live_sid:
				end()
			elif status == "done" and before != "done" and JournalStore.log_state(get_log(str(s["campaign_id"]), id)) in ["paused", "live"]:
				end(str(s["campaign_id"]), id)   # finishing a paused session (Play left, app restarted) ends it
			_unpause(id)
		return
	if id == _live_sid:
		return
	if before != "running":
		start(str(s["campaign_id"]), id)   # a real change to "running": Start session / start scene
	elif _displaced.has(id) and not is_live() and not _paused.has(id):
		# "Resume" of a session another session had taken over (that one is finished now). A plain edit
		# of a running session never starts it while another session is live (#3).
		start(str(s["campaign_id"]), id)


func _forget_campaign(cid: String) -> void:
	for sid: String in _logs.keys():
		if str(_logs[sid].get("campaign_id", "")) == cid:
			_logs.erase(sid)
			_paths.erase(sid)
			_dirty.erase(sid)
	for sid: String in _paused.keys() + _soft.keys():
		if (str(_paused.get(sid, "")) == cid or str(_soft.get(sid, "")) == cid):
			_unpause(sid)
	for sid: String in _ended.keys():
		if str(_ended[sid]) == cid:
			_ended.erase(sid)
	_last_live.erase(cid)
	_hp_settings.erase(cid)
	if str(_recent.get("campaign_id", "")) == cid:
		_recent = {}
	if _live_cid == cid:
		_live_cid = ""
		_live_sid = ""
		live_changed.emit()


func _on_play_scene_changed() -> void:
	var play := _play()
	var sc: Dictionary = play.call("active_scene") if play != null and bool(play.call("is_running")) else {}
	var scene_id := str(sc.get("id", ""))
	if sc.is_empty():
		# Play stopped ("End scene", leaving Play): a soft pause of the session it showed, never an end
		# (normally PlayJournal already did this through stop(); this covers Play builds without it)
		if is_live() and not _play_sid.is_empty() and _play_sid == _live_sid:
			pause("play")
		_play_scene_id = ""
		_play_sid = ""
		return
	_play_sid = str(sc.get("session_id", ""))
	var started := scene_id != _play_scene_id and not scene_id.is_empty()
	if started:
		_unpause(str(sc.get("session_id", "")))   # the GM started a scene: play (and log) again
		_ended.erase(str(sc.get("session_id", "")))
	_play_scene_id = scene_id
	_auto_start_from_play()


## Play shows a scene of a session that is not live: log it live — only if that session is "running"
## (a finished session stays finished while its scene is still on screen) and not paused by the GM.
func _auto_start_from_play() -> void:
	var play := _play()
	if play == null or not bool(play.call("is_running")):
		return
	var sc: Dictionary = play.call("active_scene")
	var cid := str(sc.get("campaign_id", ""))
	var sid := str(sc.get("session_id", ""))
	if sid.is_empty() or sid == _live_sid or _paused.has(sid) or _ended.has(sid):
		return
	if str(Campaigns.get_session(cid, sid).get("status", "")) != "running":
		return
	start(cid, sid)


func _find_session(session_id: String) -> Dictionary:
	if _logs.has(session_id):
		var cid := str(_logs[session_id].get("campaign_id", ""))
		var s := Campaigns.get_session(cid, session_id)
		if not s.is_empty():
			return s
	for c: Dictionary in Campaigns.list_campaigns():
		var s2 := Campaigns.get_session(str(c["id"]), session_id)
		if not s2.is_empty():
			return s2
	return {}


## Runs after Campaigns reloaded the NEW workspace. The cached logs still belong to the old one: flush()
## writes each to the file it was loaded from (_paths), so the old workspace keeps its last entries and
## the closed run, and a copy of it with the same ids is never overwritten (#12).
func _on_workspace_changed() -> void:
	var was := is_live()
	if was and _logs.has(_live_sid):
		# the run ends now (a soft pause, like quitting); the session stays "running" and resumes later
		var journal: Dictionary = _logs[_live_sid]
		var runs: Array = journal["runs"]
		var now := Store.now_iso()
		if not runs.is_empty() and str(runs[-1].get("end", "")).is_empty():
			runs[-1]["end"] = now
		journal["state"] = "paused"
		journal["paused_at"] = now
		journal["pause_reason"] = "workspace"
		_dirty[_live_sid] = true
	flush()
	_logs.clear()
	_paths.clear()
	_dirty.clear()
	_paused.clear()
	_last_paused = {}
	_displaced.clear()
	_soft.clear()
	_ended.clear()
	_last_live.clear()
	_recent = {}
	_quit_session = {}
	_hp.clear()
	_hp_settings.clear()
	_live_cid = ""
	_live_sid = ""
	var play := _play()
	_play_scene_id = str((play.call("active_scene") as Dictionary).get("id", "")) if play != null and bool(play.call("is_running")) else ""
	_play_sid = str((play.call("active_scene") as Dictionary).get("session_id", "")) if not _play_scene_id.is_empty() else ""
	_seed_status()   # Campaigns reloaded first (it connected to workspace_changed before us)
	_seed_paused()
	if hp_watch != null:
		hp_watch.reset()
	if was or not _last_paused.is_empty():
		live_changed.emit()


## Remember the status of every session, so only a real CHANGE to "running" starts the log — not the
## first save of a session that was already running before the app started (#3).
func _seed_status() -> void:
	_seen_status.clear()
	for c: Dictionary in Campaigns.list_campaigns():
		for s: Dictionary in Campaigns.list_sessions(str(c["id"])):
			_seen_status[str(s["id"])] = str(s.get("status", ""))


## journalgap-fix: the pause bookkeeping (_paused / _soft / _last_paused) lives in memory — after an app
## restart or a workspace switch it is rebuilt from disk. A session that is still "running" and whose log
## is paused (Play left, app quit, GM pause) — or still open from a crash — is paused again (a GM pause
## keeps blocking automatic restarts), and the most recently paused one becomes paused_session() /
## recent_session(): the Play dock's log panel shows it with "End session …" and the summary at hand.
## Only logs of running sessions are read (normally one or two files).
func _seed_paused() -> void:
	var best := {}
	var best_at := ""
	for c: Dictionary in Campaigns.list_campaigns():
		var cid := str(c["id"])
		for s: Dictionary in Campaigns.list_sessions(cid):
			var sid := str(s["id"])
			if str(s.get("status", "")) != "running" or sid == _live_sid or is_paused(sid):
				continue
			if not FileAccess.file_exists(JournalStore.path_for(cid, sid)):
				continue
			var journal := get_log(cid, sid)
			if not JournalStore.log_state(journal) in ["paused", "live"]:
				continue
			if str(journal.get("pause_reason", "")) == "gm":
				_paused[sid] = cid
			else:
				_soft[sid] = cid
				if str(journal.get("state", "")) != "paused" or str(journal.get("pause_reason", "")).is_empty():
					# open from a crash / written before wave 8: a soft pause from now on
					journal["state"] = "paused"
					journal["pause_reason"] = "quit"
					if str(journal.get("paused_at", "")).is_empty():
						journal["paused_at"] = JournalStore.paused_time(journal)
					_dirty[sid] = true
			var at := JournalStore.paused_time(journal)
			if best.is_empty() or at > best_at:
				best = {"campaign_id": cid, "session_id": sid}
				best_at = at
	if not best.is_empty():
		_last_paused = best
		if _recent.is_empty():
			_recent = best.duplicate()


func _play() -> Node:
	return get_node_or_null("/root/Play")

# ================================================================ HP events (journalgap, wave 8)

## HP event settings of a campaign (see JournalHp: {event: {party: bool, enemies: bool}}, cached).
func hp_settings(campaign_id: String) -> Dictionary:
	if not _hp_settings.has(campaign_id):
		_hp_settings[campaign_id] = JournalHp.load_settings(campaign_id)
	return _hp_settings[campaign_id]


## Switch one HP event (JournalHp.EVENTS) for one side ("party" | "enemies") on or off; saved at once in
## campaigns/<cid>/journal.json. False for unknown events / sides or a missing campaign.
func set_hp_event(campaign_id: String, event: String, side: String, on: bool) -> bool:
	if not event in JournalHp.EVENTS or not side in JournalHp.SIDES:
		return false
	var st: Dictionary = hp_settings(campaign_id).duplicate(true)
	st[event][side] = on
	if not JournalHp.save_settings(campaign_id, st):
		return false
	_hp_settings[campaign_id] = st
	hp_settings_changed.emit(campaign_id)
	return true


## Back to JournalHp.DEFAULTS. False if the campaign folder is gone.
func reset_hp_settings(campaign_id: String) -> bool:
	var st := JournalHp.default_settings()
	if not JournalHp.save_settings(campaign_id, st):
		return false
	_hp_settings[campaign_id] = st
	hp_settings_changed.emit(campaign_id)
	return true


## Play calls this whenever a creature's hit points change (token or initiative combatant; HP set,
## damage, healing, the character sheet mirrored). Logs the crossed threshold as configured for the
## campaign (hp_settings): bloodied (≤ 50 %), critical (≤ 25 %), down (0 HP), back on their feet (healed
## from 0), recovered (back above 50 %); death when token.dead / token.removed is true (or death_event()).
## token: {id, name, side ("party" | "enemy"; also "pc"/"ally"/"monster"/"npc", or kind), hidden (bool),
## dead (bool), removed (bool), character_id, creature_id} — only id + name + side are required.
## Enemy (and hidden) events are GM only. Deduplicated: a change undone within HP_CORRECTION_SECONDS
## takes its minor entry back ("down": an exact undo within HP_MAJOR_CORRECTION_SECONDS; "back on their
## feet" is never taken back — a new drop to 0 is a new "down"); minor events are not repeated within
## HP_REPEAT_SECONDS, a minor event that reverses the previous one within that time (HP bouncing around a
## threshold) is held back and logged when the window has passed if it still holds (hp_catch_up), and a
## minor event that only repeats what the log already says is dropped; down / back on their feet / death
## always count. Returns the entry, {} if nothing was logged (no live session, no threshold crossed,
## switched off, deduplicated, held back).
func hp_event(token: Dictionary, old_hp: int, new_hp: int, max_hp: int) -> Dictionary:
	if not is_live():
		_auto_start_from_play()
	if not is_live():
		return {}
	var cid := _live_cid
	var sid := _live_sid
	hp_catch_up()   # held-back events that are due first (keeps the order of the log)
	# journalgap-fix: "key" tracks a creature without a token (initiative-only combatant, JournalHpWatch);
	# refs.token is only ever a real token id
	var token_id := str(token.get("id", ""))
	var key := str(token.get("key", ""))
	if key.is_empty():
		key = token_id if not token_id.is_empty() else "name:" + str(token.get("name", ""))
	var side := JournalHp.side_of(token)
	var mx := maxi(0, max_hp)
	var old_b := JournalHp.band(old_hp, mx)
	var new_b := JournalHp.band(new_hp, mx)
	if not _hp.has(sid):
		_hp[sid] = {}
	var tokens: Dictionary = _hp[sid]
	if not tokens.has(key):
		tokens[key] = {"band": old_b, "shown": old_b, "last": {}, "at": {}, "dead": false, "change": {}, "due": 0.0}
	var rec: Dictionary = tokens[key]
	var now := _now()
	var dead := bool(token.get("dead", false)) or bool(token.get("removed", false))
	# the same change reported twice (the journal's own Play watcher AND a direct call): logged once
	var change: Dictionary = rec.get("change", {})
	if not dead and old_hp != new_hp and not change.is_empty() and int(change["old"]) == old_hp and int(change["new"]) == new_hp \
			and now - float(change["unix"]) < DEDUPE_SECONDS:
		return {}
	rec["change"] = {"old": old_hp, "new": new_hp, "unix": now}
	_hit(cid, sid, key, token, side, old_hp, new_hp, now)
	# what a held-back event needs later (hp_catch_up)
	rec["cid"] = cid
	rec["info"] = token.duplicate()
	rec["side"] = side
	rec["hp"] = new_hp
	rec["max"] = mx
	var candidates: Array = []
	if dead:
		if bool(rec["dead"]):
			return {}   # death is logged once (until the creature is back on its feet)
		rec["dead"] = true
		candidates = ["death"]
		if new_b == 3 and old_b != 3:
			candidates.append("down")   # killed outright (Play marks a monster dead at 0): "down" if death is off
	else:
		var was_dead := bool(rec["dead"])
		if new_hp > 0:
			rec["dead"] = false
		# a correction: the change that caused the last entry is undone right away. Minor events (bloodied,
		# critical, recovered): back in the previous band within HP_CORRECTION_SECONDS. "down": only an EXACT
		# undo (the HP from before the change) within HP_MAJOR_CORRECTION_SECONDS — a real heal right after a
		# knock-out (Healing Word, a potion) is "back on their feet", and the "down" stays. "back on their feet"
		# (journalgap-fix r2): never — every drop back to 0 matches its 0 HP before, and a hit right after a
		# heal is a new "down". Death: the dead mark was cleared again within HP_CORRECTION_SECONDS.
		var last: Dictionary = rec["last"]
		if not last.is_empty() and now - float(last["unix"]) < HP_CORRECTION_SECONDS:
			var ev_last := str(last["event"])
			var undo := false
			if ev_last == "death":
				undo = was_dead
			elif ev_last == "down":
				undo = old_hp != new_hp and new_hp == int(last.get("prev_hp", -9999)) \
					and now - float(last["unix"]) < HP_MAJOR_CORRECTION_SECONDS
			elif not ev_last in JournalHp.MAJOR:
				undo = old_b != new_b and new_b == int(last["prev"])
			if undo and _take_back(cid, sid, str(last["entry"]), str(last["text"])):
				(rec["at"] as Dictionary).erase(ev_last)
				rec["last"] = {}
				rec["band"] = new_b
				rec["shown"] = new_b
				rec["due"] = 0.0
				rec["dead"] = false if ev_last == "death" else rec["dead"]
				return {}
		if old_b != new_b or (not last.is_empty() and str(last["event"]) in JournalHp.MAJOR and old_hp != new_hp):
			rec["last"] = {}   # journalgap-fix: only the very NEXT change can undo an entry (20→10→4→20→10 keeps "critical")
		candidates = JournalHp.crossed(old_b, new_b)
	rec["band"] = new_b
	var st := hp_settings(cid)
	var event := ""
	for ev: String in candidates:
		if JournalHp.enabled(st, ev, side):
			event = ev
			break
	if event.is_empty():
		if not candidates.is_empty() or old_b != new_b:
			rec["shown"] = new_b   # nothing to say about this change (switched off / no event): the log is current
		return {}
	var at: Dictionary = rec["at"]
	if not event in JournalHp.MAJOR:
		# journalgap-fix r2: the log already says so (the reverse event was held back, HP came back): nothing new
		if new_b == int(rec.get("shown", -1)):
			return {}
		# the same minor event again within HP_REPEAT_SECONDS: not repeated
		if at.has(event) and now - float(at[event]) < HP_REPEAT_SECONDS:
			rec["shown"] = new_b
			return {}
		# its opposite across the SAME threshold (bloodied ↔ recovered, 50 %) within HP_REPEAT_SECONDS = HP
		# bouncing around a threshold: held back, logged when the window has passed if it still holds
		# (journalgap-fix: a heal from "critical" back above half crosses two thresholds — no bounce)
		var other := "recovered" if event == "bloodied" else ("bloodied" if event == "recovered" else "")
		if not other.is_empty() and at.has(other) and now - float(at[other]) < HP_REPEAT_SECONDS:
			var due := float(at[other]) + HP_REPEAT_SECONDS
			rec["due"] = due
			_hp_schedule(due)
			return {}
	return _hp_log(cid, sid, rec, event, new_hp, mx, now, old_b, old_hp)


## A character whose turn it is takes HP from an enemy: "Thalia deals 24 damage to Goblin 2". Hits of the same character
## on the same enemy within HIT_MERGE_SECONDS are one entry (24 + 6 = 30); a quick heal right after it corrects it. The spell
## or weapon can be added later in the entry ("/" in its text).
const HIT_MERGE_SECONDS := 8.0


func _hit(cid: String, sid: String, key: String, token: Dictionary, side: String, old_hp: int, new_hp: int, now: float) -> void:
	if side != "enemies" or not Play.is_running() or not Play.initiative.in_combat():
		return
	var cur: Dictionary = Play.initiative.current()
	var last: Dictionary = _hits.get(key, {})
	var fresh := not last.is_empty() and now - float(last["unix"]) < HIT_MERGE_SECONDS
	if new_hp > old_hp:                      # healed at once: a correction of the hit before
		if fresh:
			var left := int(last["amount"]) - (new_hp - old_hp)
			if left <= 0:
				remove_entry(cid, sid, str(last["entry"]))
				_hits.erase(key)
			else:
				last["amount"] = left
				update_entry(cid, sid, str(last["entry"]), {"text": _hit_text(last)})
		return
	if new_hp >= old_hp or cur.is_empty() or str(cur.get("kind", "")) != "pc":
		return
	var actor := "[%s](%s)" % [cur["name"], AppLinks.href("character", str(cur["character_id"]))] if not str(cur.get("character_id", "")).is_empty() else str(cur["name"])
	var foe: Dictionary = Play.initiative.find_by_token(str(token.get("id", "")))
	var ref := ("lib:" + str(foe["creature_id"])) if not str(foe.get("creature_id", "")).is_empty() else (("cmp:" + str(foe["compendium_id"])) if not str(foe.get("compendium_id", "")).is_empty() else "")
	var name := str(token.get("name", foe.get("name", ""))).strip_edges()
	var target := "[%s](%s)" % [name, AppLinks.href("enemy", ref)] if not ref.is_empty() else name
	if fresh and str(last["actor"]) == actor:
		last["amount"] = int(last["amount"]) + old_hp - new_hp
		last["unix"] = now
		update_entry(cid, sid, str(last["entry"]), {"text": _hit_text(last)})
		return
	var hit := {"amount": old_hp - new_hp, "actor": actor, "target": target, "unix": now}
	var e := add("damage", _hit_text(hit), {"auto": true})
	if not e.is_empty():
		hit["entry"] = str(e["id"])
		_hits[key] = hit


static func _hit_text(h: Dictionary) -> String:
	return I18n.t("{actor} deals {n} damage to {target}").replace("{actor}", str(h["actor"])).replace("{target}", str(h["target"])).replace("{n}", str(h["amount"]))


## Writes the entry of an HP event and remembers it on the creature's record.
func _hp_log(cid: String, sid: String, rec: Dictionary, event: String, hp: int, mx: int, at_time: float,
		prev_band: int, prev_hp: int) -> Dictionary:
	var token: Dictionary = rec.get("info", {})
	var side := str(rec.get("side", JournalHp.side_of(token)))
	var name := str(token.get("name", "")).strip_edges()
	if name.is_empty():
		name = I18n.t("Unknown creature")
	var text := JournalHp.text(event, name, maxi(0, hp), mx)
	var data := {"gm_only": side == "enemies" or bool(token.get("hidden", false))}
	var token_id := str(token.get("id", ""))
	if not token_id.is_empty():
		data["token"] = token_id
	if not str(token.get("character_id", "")).is_empty():
		data["character"] = str(token["character_id"])
	if not str(token.get("creature_id", "")).is_empty():
		data["enemy"] = str(token["creature_id"])
	var e := add_to(cid, sid, JournalHp.kind_of(event, side), text, data)
	if e.is_empty():
		return e
	rec["last"] = {"event": event, "entry": str(e["id"]), "unix": at_time, "prev": prev_band, "prev_hp": prev_hp, "text": str(e["text"])}
	(rec["at"] as Dictionary)[event] = at_time
	rec["shown"] = JournalHp.band(hp, mx)
	rec["due"] = 0.0
	return e


## journalgap-fix r2: logs the HP events of the live session that were held back as a bounce once their
## window has passed — if the creature is still in that state (its band differs from what the log says).
## force: everything held back, now (the session ends or pauses). Runs from a one-shot timer, and before
## every hp_event (tests move the clock with _clock_skew).
func hp_catch_up(force: bool = false) -> void:
	if not is_live() or not _hp.has(_live_sid):
		return
	var sid := _live_sid
	var now := _now()
	var tokens: Dictionary = _hp[sid]
	for key: String in tokens:
		var rec: Dictionary = tokens[key]
		var due := float(rec.get("due", 0.0))
		if due <= 0.0 or (not force and now < due):
			continue
		rec["due"] = 0.0
		var band := int(rec["band"])
		var shown := int(rec.get("shown", band))
		if band == shown or bool(rec["dead"]) or band == 3:
			continue
		var cid := str(rec.get("cid", _live_cid))
		var st := hp_settings(cid)
		var event := ""
		for ev: String in JournalHp.crossed(shown, band):
			if JournalHp.enabled(st, ev, str(rec.get("side", "enemies"))):
				event = ev
				break
		if event.is_empty() or event in JournalHp.MAJOR:
			rec["shown"] = band
			continue
		if _hp_log(cid, sid, rec, event, int(rec.get("hp", 0)), int(rec.get("max", 0)), minf(now, due), shown, int(rec.get("hp", 0))).is_empty():
			continue
		rec["last"] = {}   # a caught-up entry is no correction target
	_hp_schedule_next()


func _hp_schedule(due: float) -> void:
	if _hp_timer == null or not _hp_timer.is_inside_tree():
		return
	var wait := maxf(0.05, due - _now())
	if _hp_timer.is_stopped() or wait < _hp_timer.time_left:
		_hp_timer.start(wait)


## Re-arms the timer for the earliest held-back event of the live session (stops it when there is none).
func _hp_schedule_next() -> void:
	if _hp_timer == null or not _hp_timer.is_inside_tree():
		return
	var next := INF
	if is_live() and _hp.has(_live_sid):
		for key: String in _hp[_live_sid]:
			var due := float((_hp[_live_sid][key] as Dictionary).get("due", 0.0))
			if due > 0.0:
				next = minf(next, due)
	if next == INF:
		_hp_timer.stop()
	else:
		_hp_timer.start(maxf(0.05, next - _now()))


func _on_hp_timer() -> void:
	hp_catch_up()


## A creature died (token marked dead or taken off the map because it died): hp_event with dead = true.
func death_event(token: Dictionary) -> Dictionary:
	var t := token.duplicate()
	t["dead"] = true
	var hp := Store.i(token.get("hp", 0))
	return hp_event(t, hp, hp, Store.i(token.get("hp_max", 0)))


## Removes an automatic HP entry that was not edited since (text unchanged). True if removed.
func _take_back(campaign_id: String, session_id: String, entry_id: String, text: String) -> bool:
	var e := JournalStore.find_entry(get_log(campaign_id, session_id), entry_id)
	if e.is_empty() or not bool(e.get("auto", false)) or str(e["text"]) != text:
		return false
	return remove_entry(campaign_id, session_id, entry_id)


func _now() -> float:
	return Time.get_unix_time_from_system() + _clock_skew


# ================================================================ dice rolls

## Every roll of the dice module (DiceHub.rolled: dice tray, stat-block attacks/damage, remote) is
## logged as a "dice" entry of the live session; GM-only rolls (visibility "gm") as GM-only entries.
## Called dynamically so journal/ also works without dice/. Other modules need not wire it.
func _connect_dice() -> void:
	if not ResourceLoader.exists(_DICE_HUB):
		return
	var script: Variant = load(_DICE_HUB)
	if not (script is GDScript) or not _has_static(script, "get_hub"):
		return
	var hub: Variant = (script as GDScript).call("get_hub")
	if hub is Object and (hub as Object).has_signal("rolled") and not (hub as Object).is_connected("rolled", _on_dice_rolled):
		(hub as Object).connect("rolled", _on_dice_rolled)


func _on_dice_rolled(result: Dictionary) -> void:
	if not bool(result.get("ok", false)):
		return
	add("dice", dice_text(result), {"roll": str(result.get("id", "")), "gm_only": str(result.get("visibility", "gm")) != "public"})


## Log line of a dice result: "Goblin: Scimitar 1d20+4 = 15 (natural 20)".
static func dice_text(result: Dictionary) -> String:
	var notation := str(result.get("notation", ""))
	if notation.is_empty():
		notation = str(result.get("formula", ""))
	var label := str(result.get("label", "")).strip_edges()
	var s := notation
	if not label.is_empty() and not notation.contains(label):
		s = label + " " + notation
	s += " = " + str(Store.i(result.get("total", 0)))
	var notes := PackedStringArray()
	match str(result.get("mode", "")):
		"adv":
			notes.append(I18n.t("with advantage##log"))
		"dis":
			notes.append(I18n.t("with disadvantage##log"))
	# integrate (wave 8, dicegap-fix request): word cs/cf crits from the rolled face ("critical, natural 19")
	if bool(result.get("crit", false)) or bool(result.get("fumble", false)):
		var crit_note := DiceEngine.crit_text(result, true)
		if crit_note.is_empty():
			crit_note = I18n.t("natural 20##log") if bool(result.get("crit", false)) else I18n.t("natural 1##log")
		notes.append(crit_note)
	if not notes.is_empty():
		s += " (" + ", ".join(notes) + ")"
	var who := str(result.get("who", "")).strip_edges()
	return (who + ": " + s) if not who.is_empty() else s

# ================================================================ in-game time

## Calendar time changes of the live campaign (rests, travel, advancing the clock) are logged
## automatically ("rest" / "time" entries) — other modules need not wire them.
func _connect_calendar() -> void:
	var script := _calendar_script()
	if script == null or not _has_static(script, "bus"):
		return
	var bus: Variant = script.call("bus")
	if bus is Object and (bus as Object).has_signal("time_advanced"):
		(bus as Object).connect("time_advanced", _on_calendar_time)


func _on_calendar_time(campaign_id: String, from_minute: int, to_minute: int, reason: String) -> void:
	if not is_live() or campaign_id != _live_cid:
		return
	var mins := to_minute - from_minute
	match reason:
		"short_rest":
			add("rest", I18n.t("Short rest##log"))
		"long_rest":
			add("rest", I18n.t("Long rest##log"))
		"set":
			add("time", JournalKinds.text_for("time", [I18n.t("date set##log")]))
		_:
			var span := JournalSummary.duration(absi(mins))
			var what := I18n.t("travelled %s") % span if reason == "travel" else ("+" if mins >= 0 else "−") + span
			add("time", JournalKinds.text_for("time", [what]))


func _calendar_script() -> GDScript:
	if not ResourceLoader.exists(_CALENDAR):
		return null
	var script: Variant = load(_CALENDAR)
	if not (script is GDScript) or not (script as GDScript).can_instantiate():
		return null
	return script


func _has_static(script: GDScript, fn: String) -> bool:
	for m: Dictionary in script.get_script_method_list():
		if str(m.get("name", "")) == fn:
			return true
	return false

## Adds the in-game time stamp of the campaign calendar (calendar/ module, if present) to `data`.
func _stamp_data(campaign_id: String, data: Dictionary) -> Dictionary:
	if data.has("game_time"):
		return data
	var st := game_stamp(campaign_id)
	if not st.is_empty():
		data["game_time"] = str(st.get("label", ""))
		data["game"] = st
	return data


## In-game date/time of a campaign from the calendar module (calendar/, wave 7 F6):
## {label: "Thursday, 10 March 1000, 08:30", minute, date, time, day, weather, temp, phase} — the
## CampaignCalendar.stamp() snapshot plus "label". {} if the campaign has no calendar (never creates
## one) or the module is missing. Called dynamically so journal/ also works without calendar/.
func game_stamp(campaign_id: String) -> Dictionary:
	var script: GDScript = _calendar_script() if not campaign_id.is_empty() else null
	if script == null:
		return {}
	var names := {}
	for m: Dictionary in script.get_script_method_list():
		names[str(m.get("name", ""))] = true
	if names.has("has_calendar") and not bool(script.call("has_calendar", campaign_id)):
		return {}
	for fn: String in _CALENDAR_STAMPS:
		if not names.has(fn):
			continue
		var r: Variant = script.call(fn, campaign_id)
		if r is Dictionary:
			var d: Dictionary = (r as Dictionary).duplicate()
			var label := str(d.get("label", d.get("text", "")))
			if label.is_empty():
				return {}
			d["label"] = label
			return d
		if r is String and not (r as String).is_empty():
			return {"label": r}
		return {}
	return {}
