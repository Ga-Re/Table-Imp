class_name JournalHpWatch
extends RefCounted
## journalgap-fix (wave 8): the session log watches Play's hit points ITSELF — the same way it hooks the dice
## hub and the calendar — so the HP event settings (JournalHp, "HP events …") apply in the running app
## without any call from play/. Owned by the SessionLog autoload (SessionLog.hp_watch).
##
## How: Play emits `initiative_changed` after every combatant change (damage, heal, set HP, dead) and after
## mirroring HP to tokens / character sheets, and `tokens_changed` after token HP changes (token_add_hp,
## token_updated). The watcher keeps one HP snapshot per creature and turns every difference into
## SessionLog.hp_event() / death (which apply settings, GM-only rules and dedupe).
## ONE creature per being (journalgap-fix r2): everything that belongs to one player character — its
## initiative combatant(s) and its token(s), linked or not — is keyed "ch:<character id>"; otherwise a
## combatant with a token is keyed by the token id (combatant + token = one creature), a combatant without
## a token "c:<combatant id>", a token without a combatant by its id. When a creature has several sources
## (combatant + an unlinked token of the same character, two tokens of one character), its HP is the value
## of the source that CHANGED; a copy that has not caught up yet (Play mirrors the sheet to PC tokens only
## after the autosave) is no event.
## Loading / restoring / resetting a scene, a creature that appears (added already hurt) and the level
## switch are no events: the snapshot is rebuilt silently.
## Death (journalgap-fix r2): a dead mark (initiative "Kill", Play marks a non-player combatant dead at 0 HP),
## or a NON-PLAYER token at 0 HP (or marked dead) taken off the map (it exists on no level any more). A
## player character at 0 HP is dying, not dead (SRD 5.2 death saving throws), so removing its token is no
## death — the GM marks it dead in the initiative list.
## Play's own wave-7 HP entries ("bloodied" kind "hp", party "character_down") are suppressed in
## SessionLog.add() while this watcher is active, so they are not logged twice (and no longer ignore the
## settings). "… defeated" (enemy_defeated) stays Play's.

var active := false
var _log: Node
var _play: Node
var _snap: Dictionary = {}       # creature key -> {hp, max, dead, c (the creature dictionary)}
var _src: Dictionary = {}        # source key ("cmb:<id>" / "tok:<id>") -> {hp, max, dead}: last seen value of each source
var _map_ref: Dictionary = {}    # the Play map document the snapshot belongs to (a reload replaces it)
var _scene_id := ""
var _stale := true               # rebuild silently on the next check (scene loaded / restored)
var _queued := false


func _init(session_log: Node) -> void:
	_log = session_log


## Connect to the Play autoload. False (and inactive) when Play lacks the signals.
func connect_play(play: Node) -> bool:
	if play == null or not play.has_signal("initiative_changed") or not play.has_signal("tokens_changed"):
		return false
	_play = play
	if not play.is_connected("initiative_changed", check):
		play.connect("initiative_changed", check)
	if not play.is_connected("tokens_changed", check):
		play.connect("tokens_changed", check)
	if play.has_signal("scene_changed") and not play.is_connected("scene_changed", reset):
		play.connect("scene_changed", reset)
	if not Campaigns.changed.is_connected(_on_campaigns_changed):
		Campaigns.changed.connect(_on_campaigns_changed)
	active = true
	reset()
	return true


## Forget the snapshot: the next check takes the current HP as the baseline (no events).
func reset() -> void:
	_snap.clear()
	_src.clear()
	_stale = true
	if _play != null and _running():
		check()


## A character sheet changed (People view, remote): Play mirrors it to PC tokens in its own handler —
## look after it has run.
func _on_campaigns_changed(kind: String, _id: String) -> void:
	if kind == "character" and active and not _queued:
		_queued = true
		_deferred_check.call_deferred()


func _deferred_check() -> void:
	_queued = false
	check()


func _running() -> bool:
	return _play != null and is_instance_valid(_play) and bool(_play.call("is_running"))


## Compare the creatures' HP with the snapshot and log the differences.
func check() -> void:
	if not active:
		return
	if not _running():
		_snap.clear()
		_src.clear()
		_stale = true
		return
	if bool(_play.get("_loading")):
		_stale = true   # restoring a saved state / resetting the scene is not an event
		return
	var map_ref: Variant = _play.get("_map")
	var scene_id := str((_play.call("active_scene") as Dictionary).get("id", ""))
	if not (map_ref is Dictionary and is_same(map_ref, _map_ref)) or scene_id != _scene_id:
		_stale = true
	var col := _collect()
	var now: Dictionary = col["creatures"]
	if _stale:
		_stale = false
		_map_ref = map_ref if map_ref is Dictionary else {}
		_scene_id = scene_id
		_snap = _states(now)
		_src = col["sources"]
		return
	for key: String in now:
		var c: Dictionary = now[key]
		if not _snap.has(key):
			continue   # a creature that just appeared (added already hurt, other level): baseline only
		var o: Dictionary = _snap[key]
		var hp := Store.i(c["hp"])
		var old_hp := Store.i(o["hp"])
		var dead := bool(c["dead"])
		if dead and not bool(o["dead"]):
			_log.call("hp_event", c, old_hp, hp, Store.i(c["hp_max"]))   # c.dead = true → death (or down)
		elif hp != old_hp or (bool(o["dead"]) and not dead):
			var alive := c.duplicate()
			alive["dead"] = false
			_log.call("hp_event", alive, old_hp, hp, Store.i(c["hp_max"]))
	# journalgap-fix r2: a non-player token at 0 HP (or marked dead) taken off the map died
	for key: String in _snap:
		if now.has(key):
			continue
		var o: Dictionary = _snap[key]
		var gone: Dictionary = o.get("c", {})
		if (Store.i(o["hp"]) > 0 and not bool(o["dead"])) or not removal_is_death(gone) or not _token_gone(str(gone.get("id", ""))):
			continue
		var t := gone.duplicate()
		t["removed"] = true
		_log.call("hp_event", t, Store.i(o["hp"]), Store.i(o["hp"]), Store.i(o["max"]))
	_snap = _states(now)
	_src = col["sources"]


## A creature that vanished counts as dead when it was a NON-PLAYER creature standing on the map (token id):
## Play treats a non-player creature at 0 HP as defeated / dead (it marks such combatants dead). A player
## character at 0 HP makes death saving throws — its token leaving the map proves nothing.
static func removal_is_death(c: Dictionary) -> bool:
	return not str(c.get("id", "")).is_empty() and str(c.get("character_id", "")).is_empty() \
		and str(c.get("kind", "")) not in ["pc", "marker"]


## The token exists on no level of the live map any more (removed — not just on another level).
func _token_gone(token_id: String) -> bool:
	if token_id.is_empty() or not _running():
		return false
	var found: Variant = _play.call("find_token_any", token_id) if _play.has_method("find_token_any") else _play.call("find_token", token_id)
	return not (found is Dictionary) or (found as Dictionary).is_empty()


static func _states(now: Dictionary) -> Dictionary:
	var out := {}
	for key: String in now:
		var c: Dictionary = now[key]
		out[key] = {"hp": Store.i(c["hp"]), "max": Store.i(c["hp_max"]), "dead": bool(c["dead"]), "c": c}
	return out


## Creatures with hit points Play knows now: key -> hp_event token dictionary {key, id (token id or ""),
## name, kind, disposition, side, hidden, dead, hp, hp_max, character_id, creature_id}. One entry per
## being (see the header: "ch:<character id>" merges a player character's combatant and tokens).
func creatures() -> Dictionary:
	return _collect()["creatures"]


## {creatures: key -> creature, sources: source key -> {hp, max, dead}} (sources: the value of every combatant /
## token seen, so the next check knows which source of a merged creature changed).
func _collect() -> Dictionary:
	var groups := {}       # creature key -> Array of {skey, c}; combatants first
	var order: Array = []
	var sources := {}
	if not _running():
		return {"creatures": {}, "sources": sources}
	var linked := {}
	var ini: Variant = _play.get("initiative")
	if ini is Object and (ini as Object).get("combatants") is Array:
		for c: Variant in (ini as Object).get("combatants"):
			if not (c is Dictionary):
				continue
			var cd: Dictionary = c
			var tid := str(cd.get("token_id", ""))
			var tok: Dictionary = {}
			if not tid.is_empty():
				linked[tid] = true
				var found: Variant = _play.call("find_token_any", tid) if _play.has_method("find_token_any") else _play.call("find_token", tid)
				if found is Dictionary:
					tok = found
			var chid := str(cd.get("character_id", ""))
			var key := "ch:" + chid if not chid.is_empty() else (tid if not tid.is_empty() else "c:" + str(cd.get("id", "")))
			if Store.i(cd.get("hp_max", 0)) <= 0 and Store.i(cd.get("hp", 0)) <= 0 and not _snap.has(key):
				continue   # no hit points tracked
			var enemy := str(cd.get("creature_id", ""))
			if enemy.is_empty() and not str(cd.get("compendium_id", "")).is_empty():
				enemy = "cmp:" + str(cd["compendium_id"])
			var cr := _creature(key, tid, str(cd.get("name", "")), str(cd.get("kind", "")),
				str(tok.get("disposition", "")), bool(cd.get("hidden", false)) or bool(tok.get("hidden", false)),
				bool(cd.get("dead", false)), Store.i(cd.get("hp", 0)), Store.i(cd.get("hp_max", 0)), chid, enemy)
			_group(groups, order, sources, key, "cmb:" + str(cd.get("id", "")), cr)
	var toks: Variant = _play.call("tokens")
	if toks is Array:
		for t: Variant in toks:
			if not (t is Dictionary):
				continue
			var td: Dictionary = t
			var id := str(td.get("id", ""))
			if id.is_empty() or linked.has(id) or str(td.get("kind", "")) == "marker":
				continue
			var chid := str(td.get("character_id", ""))
			var key := "ch:" + chid if not chid.is_empty() else id
			if Store.i(td.get("hp_max", 0)) <= 0 and Store.i(td.get("hp", 0)) <= 0 and not _snap.has(key):
				continue   # a token without tracked hit points
			var cr := _creature(key, id, str(td.get("name", "")), str(td.get("kind", "")), str(td.get("disposition", "")),
				bool(td.get("hidden", false)), bool(td.get("dead", false)), Store.i(td.get("hp", 0)), Store.i(td.get("hp_max", 0)),
				chid, str(td.get("creature_id", "")))
			_group(groups, order, sources, key, "tok:" + id, cr)
	var out := {}
	for key: String in order:
		out[key] = _merge(key, groups[key])
	return {"creatures": out, "sources": sources}


static func _group(groups: Dictionary, order: Array, sources: Dictionary, key: String, skey: String, c: Dictionary) -> void:
	if not groups.has(key):
		groups[key] = []
		order.append(key)
	(groups[key] as Array).append({"skey": skey, "c": c})
	sources[skey] = {"hp": Store.i(c["hp"]), "max": Store.i(c["hp_max"]), "dead": bool(c["dead"])}


## One creature from its sources: the first source (combatants first) whose own value changed since the last
## check; if none changed, the creature keeps the value it had (a copy that has not caught up is no event).
## Token ref = the first token id among the sources; hidden / dead if any source is.
func _merge(key: String, srcs: Array) -> Dictionary:
	var first: Dictionary = (srcs[0] as Dictionary)["c"]
	if srcs.size() == 1:
		return first
	var chosen: Dictionary = {}
	for s: Dictionary in srcs:
		var c: Dictionary = s["c"]
		var skey := str(s["skey"])
		var was: Dictionary = _src.get(skey, {})
		if not was.is_empty() and (Store.i(was["hp"]) != Store.i(c["hp"]) or Store.i(was["max"]) != Store.i(c["hp_max"]) \
				or bool(was["dead"]) != bool(c["dead"])):
			chosen = c
			break
	var out: Dictionary
	if not chosen.is_empty():
		out = chosen.duplicate()
	else:
		out = first.duplicate()
		if _snap.has(key):
			out["hp"] = Store.i(_snap[key]["hp"])
			out["hp_max"] = Store.i(_snap[key]["max"])
	out["key"] = key
	var dead := false
	var hidden := false
	for s: Dictionary in srcs:
		var c: Dictionary = s["c"]
		dead = dead or bool(c["dead"])
		hidden = hidden or bool(c["hidden"])
		if str(out.get("id", "")).is_empty() and not str(c.get("id", "")).is_empty():
			out["id"] = str(c["id"])
		if str(out.get("disposition", "")).is_empty() and not str(c.get("disposition", "")).is_empty():
			out["disposition"] = str(c["disposition"])
	out["dead"] = dead
	out["hidden"] = hidden
	out.erase("side")
	out["side"] = JournalHp.side_of(out)
	return out


static func _creature(key: String, token_id: String, name: String, kind: String, disposition: String, hidden: bool,
		dead: bool, hp: int, hp_max: int, character_id: String, creature_id: String) -> Dictionary:
	var c := {"key": key, "id": token_id, "name": name, "kind": kind, "disposition": disposition, "hidden": hidden,
		"dead": dead, "hp": hp, "hp_max": hp_max, "character_id": character_id, "creature_id": creature_id}
	c["side"] = JournalHp.side_of(c)
	return c
