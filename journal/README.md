# journal/ — session log (wave 7, F2)

A running log for every campaign session: timestamps (real time + in-game time when the campaign has a calendar),
automatic events from play, manual entries with quick tags, an editable end-of-session summary saved as a
note (syncs like every other note), Markdown export and a "Previously on …" recap for the next session.

## Files

| File | What |
|---|---|
| `session_log.gd` | autoload **`SessionLog`**: live state, add/edit API, persistence, automatic start/stop |
| `journal_kinds.gd` | `JournalKinds`: standard event kinds, labels, icons, groups, suggested texts |
| `journal_store.gd` | `JournalStore`: file format, read/write/normalize, entry factory |
| `journal_summary.gd` | `JournalSummary`: summary / export / recap Markdown, summary note |
| `session_log_panel.gd` | `SessionLogPanel`: reusable control (Play dock tab, session detail) |
| `summary_editor.gd` | `SessionSummaryEditor`: generate / edit / save-as-note / export the summary |
| `journal_hp.gd` | `JournalHp`: HP thresholds, events, per-campaign settings (`campaigns/<cid>/journal.json`) |
| `hp_settings_panel.gd` | `JournalHpSettings`: the "HP events" settings control (party / enemies per event) |
| `journal_hp_watch.gd` | `JournalHpWatch`: watches Play's HP (initiative + tokens) and calls `SessionLog.hp_event` |

## Logging from other modules

```gdscript
SessionLog.add("door", "", {"door": wall_id})                       # text "" → suggested ("Door opened")
SessionLog.log_event("door", ["Cellar door"], {"door": wall_id})     # "Door opened: Cellar door"
SessionLog.log_event("enemy_defeated", ["Goblin"], {"token": token_id, "enemy": creature_id})
SessionLog.log_event("encounter", ["3 Goblins"], {"scene": scene_id, "encounter": "rolled"})
SessionLog.log_event("scene", [scene["title"]], {"scene": scene["id"], "map": scene["map_id"]})
SessionLog.log_event("level", [level_name], {"level": level_id})
SessionLog.add("note", "Berta lies about the key", {"gm_only": true, "auto": false})
```

* `add()` is a **no-op returning `{}` when no session is live** and never raises (bad input is coerced).
  If Play runs a scene of a *running*, not paused session but nothing is live yet, `add()` starts logging that
  session first (a finished or paused session is never restarted by an event).
* `data`: `gm_only` (bool), `auto` (default true; manual entries pass false), `refs` {…} and/or the flat ref keys
  `scene, map, level, token, enemy, character, door, handout, note, encounter, roll`; `game_time` overrides the
  calendar label. The active Play scene id is added to `refs.scene` automatically.
* Double wiring is harmless: an automatic event with the same kind + text + gm_only + refs as the previous entry
  within 2 s is merged — only when a ref names the object (`door`, `token`, `handout` …; `scene`/`map`/`level`
  alone do not). The same dice roll id (`refs.roll`) is never logged twice. Manual entries never merge.
* **Dice rolls are logged by SessionLog itself** (`DiceHub.get_hub().rolled`: tray, stat-block attacks/damage,
  remote): kind `dice`, text "Goblin: Scimitar 1d20+4 = 15 (natural 20)", `refs.roll` = roll id, GM-only unless
  `visibility == "public"`. Do not wire `DiceHub.rolled` again.
* Kinds (`JournalKinds.KINDS`): `note decision npc loot quest rule` (quick tags), `session_start session_resume
  session_end` (written by SessionLog), `scene map level door handout encounter combat_start combat_end
  enemy_defeated character_down hp death dice time weather rest`. Unknown kinds are accepted (group "story").
* Calendar time changes (rest, travel, advancing the clock) of the live campaign are logged **by SessionLog
  itself** (`CampaignCalendar.bus().time_advanced`) — do not wire them again.

## Live session — lifecycle (wave 8, journalgap)

States of a session log (`SessionLog.log_state(cid, sid)`, persisted in `log.json` `state`): `new` → `live` ⇄
`paused` → `ended` (→ `live` again on an explicit start).

| Action | Call | Entry written |
|---|---|---|
| first start of a session (Start session, a scene start in Play, "Log live now") | `start(cid, sid)` | "Session started" |
| Play leaves the scene ("End scene", leaving Play), the window closes, another session takes the log, workspace switch | `pause(reason)` (`"play"`, `"quit"`, `"displaced"`, `"workspace"`) — *soft* | none |
| GM "Pause logging" | `pause("gm")` / `pause()` | none; no automatic restart until `resume()` / `start()` / a scene START / status → running |
| continue after a pause, same game night (same date or < 6 h later) | `start()` / `resume()` / a scene start / any Play event (soft pause only) | none — the same run of the evening simply continues |
| continue after a pause on another day | same | "Session resumed" |
| explicit "End session" (panel header / menu, dialog "Also mark the session as completed"), finishing the session (status → done) | `end(cid := "", sid := "")` | "Session ended"; signal `session_ended(cid, sid)` → the summary opens |
| start after a real end — the SAME session continues | `start()` / Resume / a scene start | "Session resumed" (a different session gets its own "Session started") |

After `end()` automatic starts (Play events, `add()`, `hp_event()`) never restart the session; only explicit starts do.
Quitting: the close request is a soft pause (`"quit"`); if the app is still running 3 s later (quit cancelled) the run
is reopened quietly. A run left open by a crash is closed at its last entry when the log is loaded. Every cached log
is written back to the file it was loaded from (workspace switch safe).

`stop()` (kept for compatibility) = `end()`, **except** when Play has just stopped showing a scene of the live
session: then it is `pause("play")`. That keeps the wave-7 wiring (`PlayJournal._end_live` → `stop()`) correct. SessionLog
also pauses by itself on `Play.scene_changed` when Play stops running.

### What Play calls (contract for play/)

```gdscript
# leaving a scene / Play ("End scene", Play.stop()):   soft pause, NOT stop()/end()
SessionLog.pause("play")
# scene of a running session started (already done by PlayJournal._start_live):
SessionLog.start(cid, sid)
# optional explicit "End session" button in Play (the log dock tab already has one):
SessionLog.end()                 # or SessionLogPanel.end_session(mark_completed, open_summary)
```
**HP events need NO call from Play (journalgap-fix).** SessionLog watches Play itself (`JournalHpWatch`,
`journal/journal_hp_watch.gd`, `SessionLog.hp_watch`), the same way it hooks the dice hub and the calendar:
`Play.initiative_changed` (damage, heal, set HP, dead mark — after Play mirrored HP to tokens / sheets),
`Play.tokens_changed` (token HP without initiative), `Play.scene_changed` and `Campaigns.changed("character")`. It keeps
one HP snapshot per creature and calls `hp_event()` for every difference. One creature per being (journalgap-fix r2):
a player character's combatant(s) and token(s) — linked or not (Initiative → "Party" first, "Place party" afterwards
leaves them unlinked) — are ONE creature `ch:<character id>`; otherwise a combatant with a token is keyed by the token
id, a combatant without one `c:<combatant id>`, a token without a combatant by its id. With several sources the
creature's HP is the value of the source that CHANGED (a copy Play has not mirrored yet is no event). A non-player
token at 0 HP (or marked dead) that is taken off the map — it exists on no level any more — logs death
(`JournalHpWatch.removal_is_death`); a player character at 0 HP is dying, not dead (SRD 5.2 death saving throws): its
token leaving the map is no death, the GM uses "Kill" in the initiative list. Loading / restoring / resetting a scene, a creature that
just appeared (added already hurt) and a level switch are no events (silent re-baseline). While the watcher is active,
automatic `add()` calls of kind `hp` / `character_down` — Play's wave-7 "bloodied" and party-down entries — are dropped
(`SessionLog.WATCHED_KINDS`), so nothing is logged twice and the campaign settings apply. Manual entries
(`auto = false`) are kept. `enemy_defeated` stays Play's. **Play must not call `hp_event` too** (a repeated identical
change within 2 s is ignored anyway). The legacy blocks in `play/play_journal.gd` (`bloodied`, `character_down` in
`on_initiative_changed` and the PC branch of `token_dropped`) may be removed by play/ — they are inert.

Side of a creature (`JournalHp.side_of`): an explicit `side` wins; else `kind == "pc"` → party; an NPC (any kind but
`monster`) with `disposition == "friendly"` (hireling, companion) → party; everything else → enemies. `monster` stays an
enemy whatever its ring: the map editor's "Enemy" template keeps the token default disposition "friendly".

## HP events (wave 8, journalgap)

Per campaign, per side (party / enemies), saved in `campaigns/<cid>/journal.json` (`JournalHp`):

| Event | When | Default party / enemies | Kind |
|---|---|---|---|
| bloodied | drops to ≤ 50 % HP | on / on | `hp` |
| critical | drops to ≤ 25 % HP (a big hit logs the most severe threshold that is switched ON: critical off → bloodied) | on / off | `hp` |
| down | drops to 0 HP | on / off | `character_down` (party), `hp` (enemies) |
| death | marked dead in the initiative list ("Kill"; Play marks a non-player combatant dead at 0 HP), a non-player token at 0 HP removed from the map (`death_event`, `token.dead`, `token.removed`) | on / off | `death` |
| back_up | healed from 0 HP (switched off → recovered, when healed above half) | on / on | `hp` |
| recovered | healed back above 50 % | off / off | `hp` |

Enemy and hidden-token entries are GM only. Deduplication (journalgap-fix rules): only the very NEXT change can take
an entry back, and only if the GM did not edit it — minor events (bloodied / critical / recovered) within 10 s when the
creature returns to its previous band; "down" only on an EXACT undo (the HP from before the change) within 4 s
(`HP_MAJOR_CORRECTION_SECONDS`, a misclick; a real heal right after a knock-out is logged and the "down" stays);
"back on their feet" never (r2: a drop back to 0 after a heal is a new "down"); death within 10 s when the dead mark is
cleared. Bounce rules (r2): a minor event that only repeats what the log already says is dropped; the same minor
event is not repeated within 90 s; bloodied ↔ recovered (the same 50 % threshold) within 90 s of each other is HELD
BACK and logged when the 90 s are over if the creature is still in that state (one-shot timer `hp_catch_up()`, also
run before every `hp_event` and forced when the run pauses / ends) — the log changes at most once per 90 s per
threshold and ends with the current state. Down / back on their feet / death always count; death is logged once
until the creature is back up. A creature killed outright (Play marks monsters dead at 0) logs death, or down when
death is switched off. UI: panel menu "HP events …" (`JournalHpSettings`).

After an app restart (or a workspace switch) the pause bookkeeping is rebuilt from disk: a running session whose log is
paused (or still open from a crash) is paused again, the newest one is `paused_session()` / `recent_session()`, so the
Play dock still shows it with "End session …"; a GM pause keeps blocking automatic restarts.

In-game time: only entries of the LIVE session are stamped with the campaign calendar's current time. An entry
added later to another session (e.g. a forgotten note on a finished session) gets no in-game time unless
`data.game_time` is given, so that session's in-game span does not change.

Summary draft and summary note: the log keeps the draft (`summary`) and the note body as of the last save/load
(`summary_synced`). Edits made in the note itself (Notes view, sync pull) are never overwritten silently: when only
the note changed, the editor (and `save_summary_note`) take its text over; when the note AND the draft changed,
the editor shows a bar ("Load note" / "Keep this text") and "Update note" asks before it replaces the note.
"Previously on…" reads the newer of both.

## Public API (autoload `SessionLog`)

```
signal live_changed
signal log_changed(session_id: String)
is_live() -> bool
live() -> Dictionary                                   # {campaign_id, session_id} or {}
live_session() -> Dictionary
signal session_ended(campaign_id: String, session_id: String)
signal hp_settings_changed(campaign_id: String)
start(campaign_id: String, session_id: String) -> bool
pause(reason: String = "gm") -> void                   # "gm" | "play" | "quit" | "workspace" | "displaced"
resume(campaign_id := "", session_id := "") -> bool    # the given / most recently paused / Play's session
end(campaign_id := "", session_id := "") -> bool       # "Session ended" + session_ended
stop() -> void                                         # = end(); pause("play") right after Play stopped
is_paused(session_id) -> bool / pause_reason(session_id) -> String
paused_session() -> Dictionary / recent_session() -> Dictionary   # {campaign_id, session_id} or {}
log_state(campaign_id, session_id) -> String           # "new" | "live" | "paused" | "ended"
hp_event(token: Dictionary, old_hp: int, new_hp: int, max_hp: int) -> Dictionary   # token {id (token id or ""), key?,
                                                       #  name, side? | kind + disposition, hidden, dead, removed, character_id, creature_id}
var hp_watch: JournalHpWatch                           # the journal's own Play HP watcher (active, creatures(), check(), reset())
death_event(token: Dictionary) -> Dictionary
hp_catch_up(force: bool = false) -> void               # logs held-back bounce events that are due (force: all, now)
hp_settings(campaign_id) -> Dictionary                 # {event: {party: bool, enemies: bool}}
set_hp_event(campaign_id, event, side, on: bool) -> bool / reset_hp_settings(campaign_id) -> bool
dice_text(result: Dictionary) -> String                # static: log line of a DiceHub result
add(kind: String, text: String = "", data: Dictionary = {}) -> Dictionary
log_event(kind: String, args: Variant = [], data: Dictionary = {}) -> Dictionary
add_to(campaign_id, session_id, kind, text = "", data = {}) -> Dictionary     # any session, live or not;
                                                       # in-game time only for the live session
get_log(campaign_id, session_id) -> Dictionary         # cached doc (never null)
entries(campaign_id, session_id) -> Array              # chronological
has_entries(campaign_id, session_id) -> bool
update_entry(campaign_id, session_id, entry_id, {text?, kind?, gm_only?}) -> bool
remove_entry(campaign_id, session_id, entry_id) -> bool
clear_log(campaign_id, session_id) -> void
get_summary(cid, sid) -> String / set_summary(cid, sid, text) -> void
generate_summary(cid, sid, include_gm := true) -> String
save_summary_note(cid, sid, include_gm := true, overwrite_note_edits := false) -> Dictionary
                                                       # Notes note, type "session", folder "Sessions"; include_gm
                                                       # applies when the draft is empty (generated); {} without
                                                       # writing when note AND draft changed, unless overwrite
summary_note(cid, sid) -> Dictionary
summary_state(cid, sid) -> String                      # "none" | "same" | "draft" | "note" | "conflict"
refresh_summary(cid, sid) -> String                    # takes the note's text when only the note changed
load_summary_from_note(cid, sid) -> bool               # draft = note body ("Load note")
summary_text(cid, sid) -> String                       # newest summary text (note if edited there, else draft)
previously_on(cid, sid) -> Dictionary                  # {session, text, next_time, source} or {}
export_markdown(cid, sid, include_gm := true) -> String
game_stamp(campaign_id) -> Dictionary                  # calendar snapshot + label, {} without calendar
flush() -> void / has_pending() -> bool
```

`JournalKinds.text_for(kind, args := []) -> String` (translated suggested text), `label(kind)`, `icon(kind)`, `group(kind)`.

## UI

```gdscript
var p := SessionLogPanel.new()
p.setup()                                              # follows the live session (Play dock tab)
p.setup({"campaign_id": cid, "session_id": sid, "show_title": false, "show_summary": false, "list_height": 220})
parent.add_child(p)                                    # call setup() BEFORE adding to the tree
```

Fits a 340 px dock. Header: state dot + "Live / Paused until you play on / Paused – nothing is logged / Session
ended", "End session …" button (while live or paused), summary button, menu (export, copy, Pause / Resume logging /
Log live now, End session …, HP events …, Clear log …). Signal `summary_requested(cid, sid)`: when connected (the
session page unfolds its summary), "End session" emits it instead of opening the summary dialog. Double-click edits an entry, right-click: edit / GM only / re-tag / delete, eye button =
GM-only toggle, Backspace/Delete deletes (with confirmation). "Combat ended" with an evaluation (`data` of the entry, see
`PlayFightRecord`) has a button that opens it again. `SessionLog.put_back(…)` returns an entry that undo in Play had removed.

## Storage

`campaigns/<cid>/sessions/<sid>/log.json` — see the header of `journal_store.gd`. Writes are debounced (1.5 s) and
refused when the session folder no longer exists (deleted sessions are never resurrected).
