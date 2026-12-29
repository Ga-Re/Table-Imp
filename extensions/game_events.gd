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
##   dice.rolled       {total, kind, who, crit, fumble, natural (kept d20, -1 = none), formula, group, character_id,
##                     damage: [damage types]}      names of SceneFlow.DAMAGE_TYPES, for damage rolls
##   weather.lightning {distant}
##   weather.changed   {kind}
##   time.changed      {phase}                          part of the day (calendar)
##   time.rest         {long}
##   scene.changed     {scene_id, title, map, light}    "" = nothing runs any more; light: the mood chosen for the room ("" = none)
##   scene.trigger     {id, title}
##   combat.started    {}        combat.ended {}        combat.round {round}
##   combat.turn       {id, name, kind}
##   figure.hurt       {id, token_id, character_id, name, kind, amount, hp_max}      figure.healed  (the same)
##   figure.down       {id, token_id, character_id, name, kind, dead}
##   figure.conditions {character_id, conditions: [English names], down}      a player character's conditions changed
##   music.changed     {asset_id, title, playing}
##   sound.played      {asset_id, title}                a pad of the sound board, a sound of a trigger
##   display.changed   {black, pause}                   what covers the players' picture
## Taking a change back (undo) and restoring a saved scene are no events. now() is the state without waiting for one.

static var _bus: Bus
static var _on := false
static var _scene := ""
static var _fight := {}                  # {scene, round, turn}: the last state that was told
static var _music := ""
static var _conds := {}                  # character id -> its conditions as last told
static var _display := {}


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
		[Play.audio.music.changed, _music_changed], [Play.audio.board.fired, _sound], [CampaignCalendar.bus().time_advanced, _advanced],
		[Play.tv_changed, _display_changed], [Play.presentation.changed, _display_changed]]


## The state of the game: {scene_id, title, light, campaign_id, phase, darkness (0 … 1, night), weather ("" = none), music, fight, turn {…} | {},
## turn_seen, conditions {character id: {conditions, down}}, black, pause, shown (false: the players' display is open and does not show this
## scene yet, because the GM did not present it)}
static func now() -> Dictionary:
	var sc := Play.active_scene()
	var cid := str(sc.get("campaign_id", ""))
	var cal := not cid.is_empty() and CampaignCalendar.has_calendar(cid)
	var l := CampaignCalendar.light_state(cid) if cal else {}
	var w := ""
	if Play.weather.covers():
		w = Play.weather.clock.kind
	elif cal:
		w = str(CampaignCalendar.weather_state(cid).get("state", ""))
	var c := Play.initiative.current() if Play.initiative.in_combat() else {}
	var d := _display_now()
	return {"scene_id": str(sc.get("id", "")), "title": str(sc.get("title", "")), "light": str(sc.get("room_light", "")), "campaign_id": cid,
		"phase": str(l.get("phase", "")), "darkness": float(l.get("darkness", 0.0)), "weather": w, "music": _music_now(), "fight": Play.initiative.in_combat(),
		"turn": {"id": str(c["id"]), "name": str(c["name"]), "kind": str(c["kind"]), "character_id": str(c["character_id"])} if not c.is_empty() else {},
		"turn_seen": not c.is_empty() and not bool(c["hidden"]), "conditions": _conds_now(), "black": d["black"], "pause": d["pause"],
		"shown": not Play.is_player_window_open() or not Play.presentation.enabled or str(Play.presentation.picture.get("id", "")) == str(sc.get("id", ""))}


static func start() -> void:
	if _on:
		return
	_on = true
	_scene = _scene_id()
	_fight = _fight_now()
	_music = _music_now()
	_conds = _conds_now()
	_display = _display_now()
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
		"formula": str(r.get("formula", "")), "group": str(r.get("group", "")), "character_id": _character_named(str(r.get("who", ""))), "damage": damage_types(r)}, str(r.get("visibility", "gm")) == "public")


static func _character_named(who: String) -> String:
	if not who.is_empty():
		for ch: Dictionary in Campaigns.characters_of_campaign(str(Play.active_scene().get("campaign_id", ""))):
			if str(ch.get("name", "")) == who:
				return str(ch["id"])
	return ""


## The damage types of a damage roll, in English: from the labels of its dice ("2d6[fire]") and its title.
static func damage_types(r: Dictionary) -> Array:
	if str(r.get("kind", "")) != "damage":
		return []
	var text := ("%s %s %s" % [r.get("formula", ""), r.get("label", ""), r.get("damage_type", "")]).to_lower()
	var out: Array = []
	for d: String in SceneFlow.DAMAGE_TYPES:
		var here := I18n.t(str(SceneFlow.DAMAGE_LABELS[d])).to_lower()
		if text.contains(d) or (here.length() > 3 and text.contains(here)):
			out.append(d)
	return out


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
	_conds = _conds_now()
	tell("scene.changed", {"scene_id": id, "title": str(Play.active_scene().get("title", "")), "map": Play.has_map(),
		"light": str(Play.active_scene().get("room_light", ""))})


static func _trigger(t: Dictionary, _results: Array) -> void:
	tell("scene.trigger", {"id": str(t.get("id", "")), "title": str(t.get("title", t.get("name", "")))}, false)


static func _fight_now() -> Dictionary:
	var ini := Play.initiative
	return {"scene": _scene_id(), "round": ini.round_no, "turn": ini.current_id() if ini.in_combat() else ""}


static func _fight_changed() -> void:
	var was := _fight
	_fight = _fight_now()
	if str(was["scene"]) != str(_fight["scene"]) or bool(Play.get("_loading")):
		_conds = _conds_now()
		return
	_tell_conditions()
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
		tell("combat.turn", {"id": str(c["id"]), "name": str(c["name"]), "kind": str(c["kind"]), "character_id": str(c["character_id"])}, not bool(c["hidden"]))


static func _conds_now() -> Dictionary:
	var out := {}
	for c: Dictionary in Play.initiative.combatants:
		if str(c["kind"]) == "pc" and not str(c["character_id"]).is_empty() and not bool(c["hidden"]):
			out[str(c["character_id"])] = {"conditions": (c["conditions"] as Array).map(func(x: Variant) -> String: return str(x)),
				"down": Store.i(c["hp_max"]) > 0 and Store.i(c["hp"]) <= 0}
	return out


static func _tell_conditions() -> void:
	var was := _conds
	_conds = _conds_now()
	for id: String in _conds:
		if str(was.get(id, {"conditions": [], "down": false})) != str(_conds[id]):
			tell("figure.conditions", (_conds[id] as Dictionary).merged({"character_id": id}))
	for id: String in was:
		if not _conds.has(id):
			tell("figure.conditions", {"character_id": id, "conditions": [], "down": false})


## PlayInitiative.struck: {id, token_id, name, kind, hidden, change (hit points), down, dead}
static func _struck(e: Dictionary) -> void:
	var c := Play.initiative.find(str(e["id"]))
	var d := {"id": e["id"], "token_id": e["token_id"], "name": e["name"], "kind": e["kind"], "character_id": str(c.get("character_id", "")),
		"hp_max": Store.i(c.get("hp_max", 0))}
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


static func _sound(asset_id: String) -> void:
	tell("sound.played", {"asset_id": asset_id, "title": str(Library.get_item(asset_id).get("name", ""))})


static func _advanced(cid: String, _from: int, _to: int, reason: String) -> void:
	if reason in ["short_rest", "long_rest"] and (cid == str(Play.active_scene().get("campaign_id", "")) or not Play.is_running()):
		tell("time.rest", {"long": reason == "long_rest"})


static func _display_now() -> Dictionary:
	var none := Play.presentation.enabled and Play.presentation.picture.is_empty()
	return {"black": bool(Play.tv.get("blackout", false)) or none, "pause": bool(Play.tv.get("ready", false))}


static func _display_changed() -> void:
	var d := _display_now()
	if d != _display:
		_display = d
		tell("display.changed", d)
