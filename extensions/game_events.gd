class_name GameEvents
extends RefCounted
## What happens in the game, as one stable list for extensions (lights, sounds, effects). It listens to the signals the app
## has anyway, and only while an extension runs.
##
##   GameEvents.bus().happened.connect(func(name: String, data: Dictionary, players: bool) -> void: …)
##
## players = the players may know: false for hidden rolls, hidden figures and what the GM only prepares. An extension that
## shows something in the room must skip events with players == false.
##
##   dice.rolled       {total, kind, who, crit, fumble, natural (kept d20, -1 = none), formula, group}
##   weather.lightning {distant}
##   weather.changed   {kind}
##   time.changed      {phase}                          part of the day (calendar)
##   scene.changed     {scene_id, title, map}           "" = nothing runs any more
##   scene.trigger     {id, title}
##   combat.started    {}        combat.ended {}        combat.round {round}
##   combat.turn       {id, name, kind}
##   figure.hurt       {id, token_id, name, kind, amount}      figure.healed  (the same)
##   figure.down       {id, token_id, name, kind, dead}
##   music.changed     {asset_id, title, playing}
## Taking a change back (undo) and restoring a saved scene are no events.

static var _bus: Bus
static var _on := false
static var _scene := ""
static var _fight := {}                  # {scene, round, turn}: the last state that was told
static var _music := ""


class Bus extends RefCounted:
	signal happened(name: String, data: Dictionary, players: bool)


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


static func tell(name: String, data: Dictionary = {}, players: bool = true) -> void:
	if _on:
		bus().happened.emit(name, data, players)


static func _wires() -> Array:
	return [[DiceHub.get_hub().rolled, _dice], [Play.lightning_flashed, _flash], [Play.weather.clock.lightning, _strike],
		[Play.weather.clock.kind_changed, _weather], [CampaignCalendar.bus().phase_changed, _phase], [Play.scene_changed, _scene_changed],
		[Play.flow.runner.trigger_ran, _trigger], [Play.initiative_changed, _fight_changed], [Play.initiative.struck, _struck],
		[Play.audio.music.changed, _music_changed]]


static func start() -> void:
	if _on:
		return
	_on = true
	_scene = _scene_id()
	_fight = _fight_now()
	_music = _music_now()
	for w: Array in _wires():
		(w[0] as Signal).connect(w[1])


static func stop() -> void:
	if not _on:
		return
	_on = false
	for w: Array in _wires():
		if (w[0] as Signal).is_connected(w[1]):
			(w[0] as Signal).disconnect(w[1])


static func _scene_id() -> String:
	return str(Play.active_scene().get("id", ""))


static func _dice(r: Dictionary) -> void:
	tell("dice.rolled", {"total": int(r.get("total", 0)), "kind": str(r.get("kind", "")), "who": str(r.get("who", "")), "crit": bool(r.get("crit", false)),
		"fumble": bool(r.get("fumble", false)), "natural": int(r.get("crit_raw", -1)) if int(r.get("crit_sides", 0)) == 20 else -1,
		"formula": str(r.get("formula", "")), "group": str(r.get("group", ""))}, str(r.get("visibility", "gm")) == "public")


## The GM's button. While the map has its own weather, the clock tells the strike (_strike).
static func _flash() -> void:
	if not Play.weather.covers():
		tell("weather.lightning", {"distant": false})


static func _strike(_at: Vector2, distant: bool, _m: float) -> void:
	tell("weather.lightning", {"distant": distant})


static func _weather(kind: String) -> void:
	tell("weather.changed", {"kind": kind})


static func _phase(cid: String, _before: String, now: String) -> void:
	if cid == str(Play.active_scene().get("campaign_id", "")):
		tell("time.changed", {"phase": now})


static func _scene_changed() -> void:
	var id := _scene_id()
	if id == _scene:
		return
	_scene = id
	_fight = _fight_now()                    # a fight the scene was saved with is no event
	tell("scene.changed", {"scene_id": id, "title": str(Play.active_scene().get("title", "")), "map": Play.has_map()})


static func _trigger(t: Dictionary, _results: Array) -> void:
	tell("scene.trigger", {"id": str(t.get("id", "")), "title": str(t.get("title", t.get("name", "")))}, false)


static func _fight_now() -> Dictionary:
	var ini := Play.initiative
	return {"scene": _scene_id(), "round": ini.round_no, "turn": ini.current_id() if ini.in_combat() else ""}


static func _fight_changed() -> void:
	var was := _fight
	_fight = _fight_now()
	if str(was["scene"]) != str(_fight["scene"]) or bool(Play.get("_loading")):
		return
	var r := int(_fight["round"])
	if r > 0 and int(was["round"]) == 0:
		tell("combat.started")
	elif r == 0 and int(was["round"]) > 0:
		tell("combat.ended")
		return
	if r > int(was["round"]):
		tell("combat.round", {"round": r})
	if not str(_fight["turn"]).is_empty() and (str(_fight["turn"]) != str(was["turn"]) or r > int(was["round"])):
		var c := Play.initiative.current()
		tell("combat.turn", {"id": str(c["id"]), "name": str(c["name"]), "kind": str(c["kind"])}, not bool(c["hidden"]))


## PlayInitiative.struck: {id, token_id, name, kind, hidden, change (hit points), down, dead}
static func _struck(e: Dictionary) -> void:
	var d := {"id": e["id"], "token_id": e["token_id"], "name": e["name"], "kind": e["kind"]}
	var seen := not bool(e["hidden"])
	if int(e["change"]) != 0:
		tell("figure.hurt" if int(e["change"]) < 0 else "figure.healed", d.merged({"amount": absi(int(e["change"]))}), seen)
	if bool(e["down"]):
		tell("figure.down", d.merged({"dead": bool(e["dead"])}), seen)


static func _music_now() -> String:
	var m := Play.audio.music
	return m.current() if m.is_playing() else ""


static func _music_changed() -> void:
	var now := _music_now()
	if now == _music:
		return
	_music = now
	tell("music.changed", {"asset_id": now, "title": str(Library.get_item(now).get("name", "")) if not now.is_empty() else "", "playing": not now.is_empty()})
