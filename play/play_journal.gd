class_name PlayJournal
extends Node
## Play → session log (wave 7, KEY playint, F2). Child of the `Play` autoload (`Play.journal`): writes the
## automatic entries of a live game into the SessionLog autoload (journal/), and ties the live session to
## Play: starting a scene of a running session logs it live, ending the scene ("End scene") ends the run.
##
## Logged here: scene / map / level switches, doors (opened / closed / locked), combat start / end, enemies
## defeated, tokens removed (GM only), encounters rolled / added, handouts shown. NOT here (the journal wires them
## itself): dice rolls (DiceHub.rolled, GM-only rolls as GM-only entries), calendar time / rests and — since
## wave 8 (journalgap-fix, playgap) — every HP threshold event (bloodied, critical, down, back up, death:
## SessionLog.hp_watch watches Play, the campaign's "HP events" settings apply). Weather changes come from PlaySky.
## "End scene" / leaving Play pauses the live session softly (SessionLog.pause("play")); Play.end_session() ends it.
##
## Every entry is a no-op while no session is live (SessionLog.add returns {}). Nothing is logged while
## Play loads / restores a scene (Play._loading): restoring a saved state is not an event.

var _scene_id := ""
var _session := {}          # {campaign_id, session_id} of the scene shown last
var _map_id := ""
var _round := 0
var _dead: Dictionary = {}       # combatant id -> true
var _known: Dictionary = {}      # combatant ids seen before (a combatant ADDED hurt / dead is not an event)
var _defeated_tokens: Dictionary = {}   # token id -> true (already logged as defeated)
var _level := ""             # playint-fix: level the players are on in the log (a GM peek / the return from it is no visit)


func _ready() -> void:
	var p := _play()
	if p != null and p.has_signal("tv_changed"):
		p.connect("tv_changed", _on_tv_changed)


func _log() -> Node:
	return get_node_or_null("/root/SessionLog")


func _play() -> Node:
	return get_parent()


## Is anything logging right now? (also true when the next add() would auto-start the session)
func is_live() -> bool:
	var l := _log()
	return l != null and bool(l.call("is_live"))


## SessionLog.add(); {} when the journal module is missing or nothing is live.
func add(kind: String, text: String, data: Dictionary = {}) -> Dictionary:
	var l := _log()
	if l == null or _loading():
		return {}
	var r: Variant = l.call("add", kind, text, data)
	if not (r is Dictionary):
		return {}
	Play.history.log_added(r)
	return r


## SessionLog.log_event() with the journal's suggested text (JournalKinds).
func event(kind: String, args: Variant = [], data: Dictionary = {}) -> Dictionary:
	return add(kind, JournalKinds.text_for(kind, args), data)


func _loading() -> bool:
	var p := _play()
	return p != null and (bool(p.get("_loading")) or Play.history.busy)

# ================================================================ wiring (called by Play)

## Connect the live MapView's signals (Play._ensure_view).
func bind_view(v: MapView) -> void:
	if not v.door_changed.is_connected(_on_door):
		v.door_changed.connect(_on_door)
	if not v.level_changed.is_connected(_on_level):
		v.level_changed.connect(_on_level)


## Play.scene_changed: a scene was started / switched / stopped (or reloaded).
func on_scene_changed() -> void:
	var p := _play()
	var running := bool(p.call("is_running"))
	var sc: Dictionary = p.call("active_scene")
	var sid := str(sc.get("id", ""))
	if not running:
		if not _scene_id.is_empty():
			_end_live()
		_scene_id = ""
		_map_id = ""
		_level = ""
		_snapshot_initiative()
		return
	var new_scene := sid != _scene_id
	_scene_id = sid
	_session = {"campaign_id": str(sc.get("campaign_id", "")), "session_id": str(sc.get("session_id", ""))}
	_snapshot_initiative()
	_defeated_tokens.clear()
	_level = _players_level()
	if new_scene:
		_start_live()
		event("scene", [str(sc.get("title", I18n.t("Scene")))], {"scene": sid})
	var mid := str(p.get("_map_id"))
	if mid != _map_id:
		_map_id = mid
		if not mid.is_empty() and bool(p.call("has_map")):
			var name := str(Library.get_item(mid).get("name", ""))
			if name.is_empty():
				name = str((p.call("active_map") as Dictionary).get("name", ""))
			if not name.is_empty():
				event("map", [name], {"map": mid})


## A scene of a RUNNING session started: log it live (the journal also does this itself; doing it first
## here makes sure the session start precedes the "Scene: …" entry and a paused log resumes).
func _start_live() -> void:
	var l := _log()
	if l == null:
		return
	var cid := str(_session.get("campaign_id", ""))
	var sid := str(_session.get("session_id", ""))
	if sid.is_empty() or str(Campaigns.get_session(cid, sid).get("status", "")) != "running":
		return
	var live: Dictionary = l.call("live")
	if str(live.get("session_id", "")) != sid:
		l.call("start", cid, sid)


## Play stopped ("End scene", leaving Play): the live session PAUSES softly (playgap, wave 8: journal lifecycle
## `pause("play")`, no entry; the next scene of the same game night continues quietly). Ending the session is the
## explicit "End session …" (Play.end_session / the log tab).
func _end_live() -> void:
	var l := _log()
	if l == null:
		return
	var live: Dictionary = l.call("live")
	var sid := str(_session.get("session_id", ""))
	if sid.is_empty() or str(live.get("session_id", "")) != sid:
		return
	if Campaigns.get_session(str(_session.get("campaign_id", "")), sid).is_empty():
		return   # session deleted / workspace switched: the journal handles that itself
	if l.has_method("pause"):
		l.call("pause", "play")
	else:
		l.call("stop")

# ================================================================ map events

func _on_door(id: String, state: int) -> void:
	var p := _play()
	if p == null or not bool(p.call("is_running")) or _loading():
		return
	var w: Dictionary = (p.call("get_view") as MapView).find_item("wall", id)
	var secret := int(w.get("door", Model.DOOR_DOOR)) == Model.DOOR_SECRET
	var text := ""
	match state:
		Model.DOOR_OPEN:
			text = I18n.t("Secret door opened") if secret else JournalKinds.text_for("door")
		Model.DOOR_LOCKED:
			text = I18n.t("Secret door locked") if secret else I18n.t("Door locked")
		_:
			text = I18n.t("Secret door closed") if secret else I18n.t("Door closed")
	var data := {"door": id}
	if secret and state != Model.DOOR_OPEN:
		data["gm_only"] = true   # playint-fix: closing / locking a secret door the players may never have found is no news for them
	add("door", text, data)


## Level the players are on: the shown level, or the party's level while the GM peeks / the TV is held on it.
func _players_level() -> String:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return ""
	# playgap: during a GM peek the TV (and the party) stay on their own level
	return PlayLevels.tv_level()


## playint-fix: a peek can end without a level switch ("Follow party" switched off: the TV now shows the level the
## GM looks at). Checked deferred — show() thaws right before it switches back to the party's level.
func _on_tv_changed() -> void:
	if not _tv_check_queued:
		_tv_check_queued = true
		_check_players_level.call_deferred()


var _tv_check_queued := false


func _check_players_level() -> void:
	_tv_check_queued = false
	var p := _play()
	if p == null or not bool(p.call("is_running")) or not bool(p.call("has_map")) or _loading() or _level.is_empty():
		return
	var now := _players_level()
	if not now.is_empty() and now != _level and not PlayLevels.is_peeking():
		_on_level(now)


func _on_level(level_id: String) -> void:
	var p := _play()
	if p == null or not bool(p.call("has_map")) or _loading():
		return
	# playint-fix: a GM peek (PlayLevels.on_level_changed ran first) is no level visit, and neither is the
	# return to the level the players are already on
	if PlayLevels.is_peeking() or level_id == _level:
		return
	_level = level_id
	event("level", [MapLevels.level_name(p.call("active_map"), level_id)], {"level": level_id})

# ================================================================ initiative / tokens

## Remember the current combat state without logging (scene load / restore).
func _snapshot_initiative() -> void:
	var p := _play()
	var ini: PlayInitiative = p.get("initiative") if p != null else null
	_dead.clear()
	_known.clear()
	_round = 0
	if ini == null:
		return
	_round = ini.round_no
	for c in ini.combatants:
		var id := str(c["id"])
		_known[id] = true
		if bool(c["dead"]):
			_dead[id] = true


## Play._on_initiative_changed: compare with the last state and log what happened.
func on_initiative_changed() -> void:
	var p := _play()
	if p == null:
		return
	if _loading() or not bool(p.call("is_running")):
		_snapshot_initiative()
		return
	var ini: PlayInitiative = p.get("initiative")
	if _round == 0 and ini.round_no > 0:
		var names := PackedStringArray()
		for c in ini.combatants:
			if str(c["kind"]) != "pc" and not bool(c["hidden"]) and names.size() < 6:
				names.append(str(c["name"]))
		if names.is_empty():
			add("combat_start", JournalKinds.label("combat_start"), {})
		else:
			event("combat_start", [", ".join(names)])
	elif _round > 0 and ini.round_no == 0:
		var sum := ini.record.summary(_round)
		if (sum["rows"] as Array).is_empty():
			event("combat_end", [str(_round)])
		else:
			add("combat_end", PlayFightRecord.log_text(sum), {"fight": sum})
	_round = ini.round_no
	var seen := {}
	for c in ini.combatants:
		var id := str(c["id"])
		seen[id] = true
		var kind := str(c["kind"])
		var known := _known.has(id)
		_known[id] = true
		var refs := {}
		if not str(c["token_id"]).is_empty():
			refs["token"] = str(c["token_id"])
		var enemy := str(c.get("creature_id", ""))
		if enemy.is_empty() and not str(c.get("compendium_id", "")).is_empty():
			enemy = "cmp:" + str(c["compendium_id"])
		if not enemy.is_empty():
			refs["enemy"] = enemy
		if not str(c.get("character_id", "")).is_empty():
			refs["character"] = str(c["character_id"])
		var dead := bool(c["dead"])
		# playgap (wave 8): a friendly NPC (hireling, companion) is no "defeated enemy" — the journal logs its death
		# as a party event (JournalHp.side_of); HP thresholds / "down" are logged by the journal's own watcher
		if dead and not _dead.has(id) and kind != "pc" and known and not _is_friend(c):
			var d := refs.duplicate()
			d["gm_only"] = bool(c["hidden"])
			event("enemy_defeated", [str(c["name"])], d)
			if refs.has("token"):
				_defeated_tokens[refs["token"]] = true
		if dead:
			_dead[id] = true
		else:
			_dead.erase(id)
	for d: Dictionary in [_dead, _known]:
		for id: String in d.keys():
			if not seen.has(id):
				d.erase(id)


## A token without a combatant reached 0 HP (action menu / Tokens tab). PCs and friendly NPCs going down are
## logged by the journal's HP watcher (playgap, wave 8: the wave-7 "character down" entry here was a duplicate);
## an enemy at 0 HP is "defeated".
func token_dropped(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	if _defeated_tokens.has(id) or str(t.get("kind", "")) == "pc" or _is_friend(t):
		return
	var data := {"token": id, "gm_only": bool(t.get("hidden", false))}
	if not str(t.get("creature_id", "")).is_empty():
		data["enemy"] = str(t["creature_id"])
	_defeated_tokens[id] = true
	event("enemy_defeated", [str(t.get("name", ""))], data)


## Party side by the journal's rule (JournalHp.side_of): a PC, or an NPC (any kind but "monster") with a friendly
## token ring. A combatant takes the disposition of its linked token.
func _is_friend(c: Dictionary) -> bool:
	var probe := {"kind": str(c.get("kind", "")), "disposition": str(c.get("disposition", ""))}
	var tid := str(c.get("token_id", ""))
	if probe["disposition"] == "" and not tid.is_empty():
		var p := _play()
		var t: Dictionary = p.call("find_token_any", tid) if p != null else {}
		probe["disposition"] = str(t.get("disposition", ""))
	return JournalHp.side_of(probe) == "party"


## A token is taken off the map (Play.remove_token). Defeated enemies are already logged; anything else
## is a GM-only housekeeping entry. The party marker is not logged.
func token_removed(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	if t.is_empty() or str(t.get("kind", "")) == "marker":
		return
	if _defeated_tokens.has(id):
		_defeated_tokens.erase(id)
		return
	add("token_removed", I18n.t("%s removed from the map") % str(t.get("name", "")), {"token": id, "gm_only": true})


## Encounters: rolled = random encounter (EncounterDialog), else the scene's own encounter. hidden: placed hidden
## from the players (an ambush) → a GM-only entry (playint-fix).
func encounter(entries: Array, rolled: bool, hidden: bool = false) -> void:
	var names := PackedStringArray()
	for e in entries:
		if e is Dictionary:
			var n := maxi(1, Store.i((e as Dictionary).get("count", 1), 1))
			var nm := str(e.get("name", ""))
			names.append(nm if n == 1 else "%d× %s" % [n, nm])
	if names.is_empty():
		return
	var data := {"gm_only": true} if hidden else {}
	if rolled:
		event("encounter", [", ".join(names)], data)
	else:
		add("encounter", I18n.t("Encounter of the scene: %s") % ", ".join(names), data)


## Play.handout_shown.
func on_handout(h: Dictionary) -> void:
	var title := str(h.get("caption", h.get("title", "")))
	if title.is_empty():
		var nid := str(h.get("note_id", ""))
		if not nid.is_empty():
			title = str(Notes.get_note(nid).get("title", ""))
	if title.is_empty():
		title = str(Library.get_item(str(h.get("asset_id", ""))).get("name", I18n.t("Handout")))
	var data := {}
	if not str(h.get("id", "")).is_empty():
		data["handout"] = str(h["id"])
	event("handout", [title], data)
