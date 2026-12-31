class_name JournalStore
extends RefCounted
## File format of a session log (plain JSON next to the session in the campaign files):
##   campaigns/<cid>/sessions/<sid>/log.json
## {
##   "version": 1, "campaign_id", "session_id",
##   "runs":    [{"start": iso, "end": iso | ""}],      live periods (start/stop of the session)
##   "entries": [entry, …]                              chronological (oldest first)
##   "summary": "",                                     editable end-of-session summary (markdown draft)
##   "summary_note_id": "",                             note the summary was saved to ("" = none yet)
##   "summary_synced": ""                               note body as of the last save / load ("" = unknown):
##                                                      tells edits in the note (Notes view, sync) from
##                                                      edits of the draft (#13)
##   "state": "",                                       journalgap (wave 8) lifecycle: "" (never played) |
##                                                      "live" | "paused" | "ended"; older files: derived
##                                                      (see log_state)
##   "paused_at": "", "pause_reason": ""                local ISO time + reason of the last pause
##                                                      (gm | play | quit | workspace | displaced | crash)
## }
## entry = {
##   "id", "time": local ISO "YYYY-MM-DDTHH:MM:SS", "unix": float seconds,
##   "game_time": "" (in-game date/time label when the campaign has a calendar), "game": {} (raw calendar stamp),
##   "kind": JournalKinds key (or any custom string), "text": user data (generated in the UI language
##   active at creation), "refs": {scene, map, level, token, enemy, …: id}, "gm_only": bool,
##   "auto": bool (true = written by the app, false = typed by the GM)
## }
## Headless-safe static helpers; SessionLog (autoload) owns the live state and caching.

const FILE := "log.json"
const VERSION := 1


static func path_for(campaign_id: String, session_id: String) -> String:
	return Campaigns.session_dir(campaign_id, session_id).path_join(FILE)


static func empty_log(campaign_id: String, session_id: String) -> Dictionary:
	return {
		"version": VERSION, "campaign_id": campaign_id, "session_id": session_id,
		"runs": [], "entries": [], "summary": "", "summary_note_id": "", "summary_synced": "",
		"state": "", "paused_at": "", "pause_reason": "",
	}


## Reads a log file; a missing or broken file gives an empty log (never null).
static func read(campaign_id: String, session_id: String) -> Dictionary:
	var d: Variant = Store.read_json(path_for(campaign_id, session_id), {})
	return normalize(d if d is Dictionary else {}, campaign_id, session_id)


## Writes the log next to the session. `path` = the absolute file the log was read from (SessionLog
## keeps it, so a log loaded in one workspace is never written into another one after a workspace
## switch, #12); "" = the session folder of the current workspace. Refuses (false) when the session
## folder does not exist any more (session or campaign deleted) so a late save never resurrects
## trashed folders.
static func write(journal: Dictionary, path: String = "") -> bool:
	var cid := str(journal.get("campaign_id", ""))
	var sid := str(journal.get("session_id", ""))
	if cid.is_empty() or sid.is_empty():
		return false
	var file := path if not path.is_empty() else path_for(cid, sid)
	if not DirAccess.dir_exists_absolute(file.get_base_dir()):
		return false
	return Store.write_json(file, journal)


## Repairs a loaded document: missing keys, wrong types, entries without id/kind/text.
static func normalize(d: Dictionary, campaign_id: String, session_id: String) -> Dictionary:
	var out := empty_log(campaign_id, session_id)
	for k in ["summary", "summary_note_id", "summary_synced", "state", "paused_at", "pause_reason"]:
		out[k] = str(d.get(k, ""))
	var runs: Variant = d.get("runs", [])
	if runs is Array:
		for r: Variant in runs:
			if r is Dictionary:
				out["runs"].append({"start": str(r.get("start", "")), "end": str(r.get("end", ""))})
	var entries: Variant = d.get("entries", [])
	if entries is Array:
		for e: Variant in entries:
			if e is Dictionary:
				out["entries"].append(normalize_entry(e))
	return out


static func normalize_entry(e: Dictionary) -> Dictionary:
	var refs: Variant = e.get("refs", {})
	var clean_refs := {}
	if refs is Dictionary:
		for k: Variant in refs:
			clean_refs[str(k)] = str(refs[k])
	var game: Variant = e.get("game", {})
	var out := {
		"id": str(e.get("id", "")) if not str(e.get("id", "")).is_empty() else Store.new_id(),
		"time": str(e.get("time", "")),
		"unix": Store.f(e.get("unix", 0.0)),
		"game_time": str(e.get("game_time", "")),
		"game": game if game is Dictionary else {},
		"kind": str(e.get("kind", "note")) if not str(e.get("kind", "")).is_empty() else "note",
		"text": str(e.get("text", "")),
		"refs": clean_refs,
		"gm_only": bool(e.get("gm_only", false)),
		"auto": bool(e.get("auto", false)),
	}
	if e.get("fight") is Dictionary:
		out["fight"] = e["fight"]
	return out


## New entry stamped with the current real time. data: gm_only, auto, refs {…}, flat ref keys
## (JournalKinds.REF_KEYS), game_time (label) / game (raw stamp).
static func make_entry(kind: String, text: String, data: Dictionary = {}) -> Dictionary:
	var refs := {}
	var given: Variant = data.get("refs", {})
	if given is Dictionary:
		for k: Variant in given:
			if str(given[k]) != "":
				refs[str(k)] = str(given[k])
	for k: String in JournalKinds.REF_KEYS:
		if data.has(k) and str(data[k]) != "" and not refs.has(k):
			refs[k] = str(data[k])
	var game: Variant = data.get("game", {})
	var out := {
		"id": Store.new_id(),
		"time": Store.now_iso(),
		"unix": Time.get_unix_time_from_system(),
		"game_time": str(data.get("game_time", "")),
		"game": game if game is Dictionary else {},
		"kind": kind if not kind.strip_edges().is_empty() else "note",
		"text": text.strip_edges(),
		"refs": refs,
		"gm_only": bool(data.get("gm_only", false)),
		"auto": bool(data.get("auto", true)),
	}
	if data.get("fight") is Dictionary:
		out["fight"] = data["fight"]             # the evaluation of a fight (PlayFightRecord.summary)
	return out


static func find_entry(journal: Dictionary, entry_id: String) -> Dictionary:
	for e: Dictionary in journal.get("entries", []):
		if str(e["id"]) == entry_id:
			return e
	return {}


## "HH:MM" of an entry's real time ("" if unknown).
static func clock(entry: Dictionary) -> String:
	var t := str(entry.get("time", ""))
	return t.substr(11, 5) if t.length() >= 16 else ""


## Closes a run left open (the app crashed or was killed while live) at the time of the last entry
## (never before the run's start). Returns true if a run was closed.
static func close_open_run(journal: Dictionary) -> bool:
	var runs: Array = journal.get("runs", [])
	if runs.is_empty() or not str(runs[-1].get("end", "")).is_empty():
		return false
	var start := str(runs[-1].get("start", ""))
	var end := start
	var entries: Array = journal.get("entries", [])
	if not entries.is_empty():
		var last := str(entries[-1].get("time", ""))
		if _unix(last) > _unix(start):
			end = last
	runs[-1]["end"] = end
	return true


## Lifecycle state of a log (journalgap, wave 8): "new" (nothing played yet) | "live" (a run is open) |
## "paused" (the last run was closed without "Session ended": Play left, app quit, GM pause, another
## session took over) | "ended" (the GM ended the session). Logs written before wave 8 have no "state":
## derived from the last lifecycle entry and the runs.
static func log_state(journal: Dictionary) -> String:
	var runs: Array = journal.get("runs", [])
	var st := str(journal.get("state", ""))
	if st in ["live", "paused", "ended"]:
		if st == "live" and (runs.is_empty() or not str(runs[-1].get("end", "")).is_empty()):
			return "paused"
		return st
	var entries: Array = journal.get("entries", [])
	if runs.is_empty() and entries.is_empty():
		return "new"
	for i in range(entries.size() - 1, -1, -1):
		var k := str(entries[i].get("kind", ""))
		if k == "session_end":
			return "ended"
		if k == "session_start" or k == "session_resume":
			break
	if not runs.is_empty() and str(runs[-1].get("end", "")).is_empty():
		return "live"
	return "paused" if not runs.is_empty() else "new"


## When the log was paused (local ISO): paused_at, else the end of the last run, else the last entry.
static func paused_time(journal: Dictionary) -> String:
	var at := str(journal.get("paused_at", ""))
	if not at.is_empty():
		return at
	var runs: Array = journal.get("runs", [])
	if not runs.is_empty() and not str(runs[-1].get("end", "")).is_empty():
		return str(runs[-1]["end"])
	var entries: Array = journal.get("entries", [])
	return str(entries[-1].get("time", "")) if not entries.is_empty() else ""


## Same game night: the same local date, or less than `hours` later (a game that runs past midnight).
static func same_game_day(earlier_iso: String, later_iso: String, hours: float = 6.0) -> bool:
	if earlier_iso.length() < 10 or later_iso.length() < 10:
		return false
	if earlier_iso.substr(0, 10) == later_iso.substr(0, 10):
		return true
	var a := _unix(earlier_iso)
	var b := _unix(later_iso)
	return a > 0.0 and b >= a and b - a < hours * 3600.0


## Played minutes over all runs (open runs count up to `now_iso`).
static func played_minutes(journal: Dictionary, now_iso: String = "") -> int:
	var total := 0.0
	for r: Dictionary in journal.get("runs", []):
		var a := _unix(str(r.get("start", "")))
		var end := str(r.get("end", ""))
		if end.is_empty():
			end = now_iso if not now_iso.is_empty() else Store.now_iso()
		var b := _unix(end)
		if a > 0.0 and b > a:
			total += b - a
	return int(total / 60.0)


static func _unix(iso: String) -> float:
	if iso.length() < 19:
		return 0.0
	return float(Time.get_unix_time_from_datetime_string(iso.substr(0, 19)))
