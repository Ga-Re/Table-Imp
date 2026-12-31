class_name PlayHistory
extends Node
## Undo for what happens on the running map (31 Dec 2026): figures (place, level, hit points, conditions, hidden …), the
## fight (turns, order, who is in it), fog, doors, lights, areas, sounds and markers on the map, placed pictures, the
## light of the scene, line of sight. ⌘Z / ⇧⌘Z and the arrow with its list in the header (PlayHistoryButton).
## Child of the `Play` autoload (`Play.history`).
##
## It WATCHES instead of being told by every tool: whatever changes ends in Play.mark_dirty(). Shortly after (SETTLE
## seconds, and never while a mouse button is held) the state is compared with the one before, and the difference becomes
## one step with a name of its own ("Goblin 2 moved"). So a phone, a trigger and a dialog are covered like the map tools.
##   PlayItems keeps its own steps for pictures and layers; a step here only knows how many of those belong to it.
##   Explored fog lives on the graphics card: a copy (FogShot) is read back once after a change and packed on a worker.
##   Entries the session log wrote by itself in a step go when it is taken back and come back with "redo".
## Not part of it: sound, weather, calendar, player display, handouts, dice – they have switches of their own.

signal changed

const MAX := 60
const SETTLE := 0.3

## [array of the level, field, name in MapView.state_of_data(), kind of MapView.update_items]
const MAP_FIELDS := [["walls", "door_state", "doors", "wall"], ["walls", "door", "door_types", "wall"], ["lights", "enabled", "lights", "light"],
	["lights", "anim_off", "light_anim_off", "light"], ["sounds", "enabled", "sounds", "sound"], ["regions", "revealed", "regions", "region"],
	["roofs", "hidden", "roofs", "roof"]]
const SHEET_KEYS: Array[String] = ["hp", "hp_temp", "conditions", "death_saves"]

## Oldest first: {title, icon, clock ("20:15"), items_from, items_to, parts, fog: {level: [FogShot, FogShot]}, log: [entries]}
var steps: Array[Dictionary] = []
## Taken back, the next one to redo last.
var undone: Array[Dictionary] = []
## A step is being taken back or done again: session log, triggers and this watcher look away.
var busy := false

var _timer := Timer.new()
var _last := {}
var _depth := 0                          # PlayItems.undo_depth() of the last step
var _fogs := {}                          # level id -> FogShot, as last seen
var _log: Array = []                     # entries of the session log since the last step
var _moves := 0                          # steps taken back or done again so far


## The explored fog of one level. The picture is packed on a worker, about a thousandth of its size.
class FogShot:
	extends RefCounted
	var state := 0
	var manual := 0
	var revealed := 0.0
	var _snap := {}
	var _box := {}
	var _task := -1

	func _init(fog: MapFog = null) -> void:
		if fog == null:
			return
		state = fog.state
		manual = fog.manual_state
		revealed = fog.revealed_fraction()
		if fog.read_explored(_arrived.bind(weakref(self))):
			_box["asked"] = true
			_snap = fog.snapshot(false)
			App.keep_smooth(0.2)         # it only comes while frames are drawn
		else:
			_snap = fog.snapshot()
			_store(_snap.get("img"))
		_snap.erase("img")

	static func _arrived(img: Image, ref: WeakRef) -> void:
		var shot: FogShot = ref.get_ref()
		if shot != null:
			shot._box.erase("asked")
			shot._store(img)

	func _store(img: Variant) -> void:
		if img is Image and _task < 0:
			_box["img"] = img
			_task = WorkerThreadPool.add_task(_pack.bind(_box), false, "fog for undo")

	static func _pack(box: Dictionary) -> void:
		var img: Image = box["img"]
		img.convert(Image.FORMAT_RG8)
		box["size"] = img.get_size()
		box["bytes"] = img.get_data().compress(FileAccess.COMPRESSION_ZSTD)
		box.erase("img")

	func _wait() -> void:
		for i in 6:                      # needed before a frame was drawn (window covered, taken back at once)
			if not _box.has("asked"):
				break
			RenderingServer.force_draw(false)
		if _task >= 0:
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1

	## As MapFog.snapshot().
	func snapshot() -> Dictionary:
		_wait()
		var out := _snap.duplicate()
		if _box.has("bytes"):
			var sz: Vector2i = _box["size"]
			out["img"] = Image.create_from_data(sz.x, sz.y, false, Image.FORMAT_RG8, (_box["bytes"] as PackedByteArray).decompress(sz.x * sz.y * 2, FileAccess.COMPRESSION_ZSTD))
		return out

	## The same picture, seen as the fog is now (it was just put back).
	func now(fog: MapFog) -> FogShot:
		_wait()
		var s := FogShot.new()
		s.state = fog.state
		s.manual = fog.manual_state
		s.revealed = revealed
		s._snap = _snap
		s._box = _box
		return s

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and _task >= 0:
			WorkerThreadPool.wait_for_task_completion(_task)


func _ready() -> void:
	_timer.one_shot = true
	_timer.timeout.connect(_on_time)
	add_child(_timer)
	Play.scene_changed.connect(reset)
	Play.map_reloaded.connect(rebase)
	Campaigns.changed.connect(func(kind: String, _id: String) -> void:       # death saves are on the sheet only
		if kind == "character":
			touch())


## Another scene: nothing to take back yet.
func reset() -> void:
	steps.clear()
	undone.clear()
	_fogs.clear()
	_log.clear()
	_last = {}
	if Play.has_map():
		rebase()
	changed.emit()


## What is there now is the starting point: the change just made is no step (map reloaded, pictures of figures renewed).
func rebase() -> void:
	if busy or not Play.has_map():
		return
	_last = _state()
	_depth = Play.items.undo_depth()
	_log.clear()
	touch()                              # the fog is looked at when it is drawn


## Something changed (Play.mark_dirty).
func touch() -> void:
	if not busy and is_inside_tree() and _timer.is_stopped() and Play.has_map():
		_timer.start(SETTLE)


func _on_time() -> void:
	if Input.get_mouse_button_mask() != 0 or bool(Play._loading):
		_timer.start(SETTLE * 0.5)
	else:
		settle()


## The session log wrote something by itself (PlayJournal).
func log_added(entry: Dictionary) -> void:
	if not entry.is_empty() and not busy and not _log.has(entry):
		_log.append(entry)
		touch()


func can_undo() -> bool:
	return not steps.is_empty() or not _timer.is_stopped()


func can_redo() -> bool:
	return not undone.is_empty()

# ================================================================ writing steps

## Notes down what changed since the last step, now.
func settle() -> void:
	_timer.stop()
	if busy or not Play.has_map() or bool(Play._loading):
		return
	var walkers := _walking()
	var now := _state()
	if not walkers.is_empty() and not _last.is_empty():
		_hold(now, walkers)
	if _last.is_empty():
		_last = now
		_depth = Play.items.undo_depth()
	var parts := _difference(_last, now)
	# a squad on its way: its places, its pictures and what it discovers belong to the step of its arrival
	var depth := Play.items.undo_depth() if walkers.is_empty() else _depth
	if depth < _depth:                   # an aborted gesture took a step of the pictures back
		_depth = depth
		for s in steps:
			s["items_from"] = mini(s["items_from"], depth)
			s["items_to"] = mini(s["items_to"], depth)
	var fog := _look_at_fog() if walkers.is_empty() else {"levels": {}, "manual": false}
	var was := _last
	_last = now
	if parts.is_empty() and depth == _depth and not bool(fog["manual"]):
		if not steps.is_empty():         # what a figure sees arrives a moment after its step
			for lid: String in fog["levels"]:
				if (steps.back()["fog"] as Dictionary).has(lid):
					steps.back()["fog"][lid][1] = fog["levels"][lid][1]
		return
	var name := PlayHistoryNames.of(was, now, parts, fog)
	steps.append({"title": name[0], "icon": name[1], "clock": Time.get_time_string_from_system().left(5), "items_from": _depth, "items_to": depth,
		"parts": parts, "fog": fog["levels"], "log": _log})
	_log = []
	_depth = depth
	if steps.size() > MAX:
		steps.pop_front()
	undone.clear()
	changed.emit()


## Token ids on their way right now (walk tool).
func _walking() -> Array:
	return Play.walkers.call() if Play.walkers.is_valid() else []


## The walkers and whatever hangs on them stay where the last step had them.
func _hold(now: Dictionary, walkers: Array) -> void:
	var held := {}
	for id: String in walkers:
		held[id] = true
	var more := true
	while more:
		more = false
		for id: String in now["tokens"]:
			if not held.has(id) and held.has(str((now["tokens"][id]["d"] as Dictionary).get("attached_to", ""))):
				held[id] = true
				more = true
	for id: String in held:
		if (now["tokens"] as Dictionary).has(id) and (_last["tokens"] as Dictionary).has(id):
			for k: String in ["pos", "attach_offset", "rotation"]:
				var old: Dictionary = _last["tokens"][id]["d"]
				if old.has(k):
					now["tokens"][id]["d"][k] = old[k]


func _state() -> Dictionary:
	var map := Play.active_map()
	var fog: Dictionary = map.get("fog", {}) if map.get("fog") is Dictionary else {}
	var out := {"tokens": {}, "map": {}, "env": {}, "sheets": {}, "items": {}, "fight": Play.initiative.snapshot(), "pins": Play.pins.export_state(),
		"flow": Play.flow.export_state(), "sight": {"los": Play.los, "fog": bool(fog.get("enabled", true)), "mode": str(fog.get("mode", "both"))}}
	var people := {}
	for e in MapLevels.all_tokens(map):
		var t: Dictionary = e["token"]
		out["tokens"][str(t.get("id", ""))] = {"level": str(e["level"]), "d": t.duplicate(true)}
		people[str(t.get("character_id", ""))] = true
	for c in Play.initiative.combatants:
		people[str(c["character_id"])] = true
	for cid: String in people:
		var ch: Dictionary = Campaigns.get_character(cid) if not cid.is_empty() else {}
		if not ch.is_empty():
			var s := {}
			for k in SHEET_KEYS:
				if ch.has(k):
					s[k] = ch[k].duplicate(true) if ch[k] is Array or ch[k] is Dictionary else ch[k]
			out["sheets"][cid] = s
	for lid in MapLevels.ids(map):
		var data := MapLevels.data_of(map, lid)
		var l := {}
		for f: Array in MAP_FIELDS:
			var vals := {}
			for d: Variant in data.get(f[0], []):
				if d is Dictionary and not (f[0] == "walls" and int((d as Dictionary).get("door", 0)) == Model.DOOR_NONE):
					vals[str((d as Dictionary).get("id", ""))] = (d as Dictionary).get(f[1], f[1] == "enabled")
			l[f[2]] = vals
		var sw := {}
		for o: Variant in data.get("objects", []):
			if o is Dictionary and (o as Dictionary).get("switches") is Dictionary and not (o["switches"] as Dictionary).is_empty():
				sw[str(o.get("id", ""))] = (o["switches"] as Dictionary).duplicate()
		l["switches"] = sw
		out["map"][lid] = l
		var env: Dictionary = (data.get("environment", {}) as Dictionary).duplicate(true)
		if bool(env.get(CampaignCalendar.MAP_FLAG, false)):      # follows the time of day: these two are its result
			env.erase("darkness")
			env.erase("ambient")
		out["env"][lid] = env
	for d in Play.items.list:
		out["items"][str(d.get("id", ""))] = {"name": PlayItems.title(d), "pos": str(d.get("pos")), "all": d.hash()}
	return out


## {part: {key: [before, after]}} of what differs. tokens: {id: {"level": […], "whole": […]} | {"b": {field: value}, "a": {…}}}
static func _difference(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	var toks := {}
	for id: String in _keys(a["tokens"], b["tokens"]):
		var x: Dictionary = (a["tokens"] as Dictionary).get(id, {})
		var y: Dictionary = (b["tokens"] as Dictionary).get(id, {})
		if x.is_empty() or y.is_empty():
			toks[id] = {"whole": [x, y]}
		elif x["level"] != y["level"] or x["d"] != y["d"]:
			var f := _fields(x["d"], y["d"])
			f["level"] = [x["level"], y["level"]]
			toks[id] = f
	if not toks.is_empty():
		out["tokens"] = toks
	for part: String in ["sheets", "env"]:
		var d := {}
		for k: String in _keys(a[part], b[part]):
			if (a[part] as Dictionary).has(k) and (b[part] as Dictionary).has(k) and a[part][k] != b[part][k]:
				d[k] = [a[part][k], b[part][k]]
		if not d.is_empty():
			out[part] = d
	for part: String in ["fight", "pins", "flow", "sight"]:
		if a[part] != b[part]:
			out[part] = [a[part], b[part]]
	var maps := {}
	for lid: String in _keys(a["map"], b["map"]):
		if not (a["map"] as Dictionary).has(lid) or not (b["map"] as Dictionary).has(lid):
			continue
		var l := {}
		for f: Array in MAP_FIELDS:
			var x: Dictionary = a["map"][lid][f[2]]
			var y: Dictionary = b["map"][lid][f[2]]
			for id: String in x:
				if y.has(id) and x[id] != y[id]:         # sounds that came or went are pins
					(l.get_or_add(f[2], {}) as Dictionary)[id] = [x[id], y[id]]
		if a["map"][lid]["switches"] != b["map"][lid]["switches"]:
			l["switches"] = [a["map"][lid]["switches"], b["map"][lid]["switches"]]
		if not l.is_empty():
			maps[lid] = l
	if not maps.is_empty():
		out["map"] = maps
	return out


static func _keys(a: Dictionary, b: Dictionary) -> Array:
	var out := a.keys()
	for k: Variant in b:
		if not a.has(k):
			out.append(k)
	return out


## The fields that differ: {"b": {…}, "a": {…}}; a field missing on one side is missing there.
static func _fields(x: Dictionary, y: Dictionary) -> Dictionary:
	var out := {"b": {}, "a": {}}
	for k: Variant in _keys(x, y):
		if x.has(k) and y.has(k) and typeof(x[k]) == typeof(y[k]) and x[k] == y[k]:
			continue
		if x.has(k):
			out["b"][k] = x[k]
		if y.has(k):
			out["a"][k] = y[k]
	return out


## The live fog of the shown level and of the level the players see: {level: MapFog}
func _live_fogs() -> Dictionary:
	var out := {}
	if Play.view != null and Play.has_map():
		out[MapLevels.active_id(Play.active_map())] = Play.view.fog
		if Play.tv_level != null and Play.tv_level.is_active():
			out[Play.tv_level.level_id] = Play.tv_level.view.fog
	return out


## {levels: {level: [before, after]}, manual: the GM painted (not only discovered by a figure)}
func _look_at_fog() -> Dictionary:
	var out := {"levels": {}, "manual": false}
	var live := _live_fogs()
	for lid: String in live:
		var fog: MapFog = live[lid]
		var old: FogShot = _fogs.get(lid)
		if old != null and old.state == fog.state:
			continue
		var shot := FogShot.new(fog)
		_fogs[lid] = shot
		if old != null:
			out["levels"][lid] = [old, shot]
			out["manual"] = bool(out["manual"]) or old.manual != shot.manual
	return out


## Another level is shown: the fog there is looked at anew, without a step.
func on_level_changed(level_id: String) -> void:
	_fogs.erase(level_id)
	touch()

# ================================================================ back and forth

## Takes back the last step; its title, "" when there is nothing (or it could not be done).
func undo() -> String:
	return _go(steps, undone, 0)


## Does again what was taken back last; its title or "".
func redo() -> String:
	return _go(undone, steps, 1)


## Takes back everything down to and with steps[index]. How many.
func undo_to(index: int) -> int:
	var n := 0
	while steps.size() > maxi(0, index):
		if undo().is_empty():
			break
		n += 1
	return n


func _go(from: Array[Dictionary], to: Array[Dictionary], side: int) -> String:
	if not Play.has_map() or busy:
		return ""
	if Play.stop_walkers.is_valid():
		Play.stop_walkers.call()
	settle()
	if from.is_empty():
		return ""
	var s: Dictionary = from.pop_back()
	busy = true
	Play.flow.look_away(true)
	var ok := _items_to(int(s["items_from" if side == 0 else "items_to"]))
	if ok:
		_apply(s, side)
		_put_log(s, side == 0)
		to.append(s)
	_last = _state()
	_depth = Play.items.undo_depth()
	_log.clear()
	Play.flow.look_away(false)
	busy = false
	if not ok:                           # "Keep in this scene" that was edited since: PlaySceneKeep said why
		from.clear()
	Play.mark_fog_dirty()
	_moves += 1
	_calm(_moves)
	changed.emit()
	return str(s["title"]) if ok else ""


## What the step still moves by itself in the next two frames (things that hang on a figure …) is no new step.
func _calm(no: int) -> void:
	for i in 2:
		await get_tree().process_frame
	if no == _moves and not busy and Play.has_map() and not _last.is_empty():
		_last = _state()


## The pictures and layers of PlayItems go to this depth of their own steps. false: one of them cannot be taken back.
func _items_to(depth: int) -> bool:
	while Play.items.undo_depth() > depth:
		if not Play.items.undo():
			return false
	while Play.items.undo_depth() < depth and Play.items.can_redo():
		if not Play.items.redo():
			return false
	return true


func _put_log(s: Dictionary, away: bool) -> void:
	var hub := get_node_or_null("/root/SessionLog")
	var sc := Play.active_scene()
	if hub == null:
		return
	for e: Dictionary in s["log"]:
		if away:
			hub.call("remove_entry", str(sc.get("campaign_id", "")), str(sc.get("session_id", "")), str(e["id"]))
		else:
			hub.call("put_back", str(sc.get("campaign_id", "")), str(sc.get("session_id", "")), e)


func _apply(s: Dictionary, side: int) -> void:
	var parts: Dictionary = s["parts"]
	var map := Play.active_map()
	var tv := Play.tv_level
	if parts.has("sight"):
		var w: Dictionary = parts["sight"][side]
		if bool(w["los"]) != Play.los:
			Play.set_los(bool(w["los"]))
		var fog: Dictionary = map["fog"]
		if bool(fog.get("enabled", true)) != bool(w["fog"]):
			Play.set_fog_enabled(bool(w["fog"]))
		if str(fog.get("mode", "both")) != str(w["mode"]):
			Play.set_fog_mode(str(w["mode"]))
	for lid: String in parts.get("env", {}):
		if MapLevels.has(map, lid):
			var env: Dictionary = MapLevels.data_of(map, lid)["environment"]
			var want: Dictionary = parts["env"][lid][side]
			for k: Variant in env.keys():
				if not want.has(k) and not str(k) in ["darkness", "ambient"]:
					env.erase(k)
			env.merge(want.duplicate(true), true)
	if parts.has("env"):
		Play.sky.apply_light(true)
		Play.view.update_environment()
		tv.environment_changed()
		Play.sky.changed.emit()
	for lid: String in parts.get("map", {}):
		if MapLevels.has(map, lid):
			_apply_map(lid, parts["map"][lid], side)
	if parts.has("pins"):
		Play.pins.restore(parts["pins"][side])
	_apply_tokens(parts.get("tokens", {}), side)
	for cid: String in parts.get("sheets", {}):
		var ch: Dictionary = Campaigns.get_character(cid)
		if ch.is_empty():
			continue
		var want: Dictionary = parts["sheets"][cid][side]
		for k in SHEET_KEYS:
			if want.has(k):
				ch[k] = want[k].duplicate(true) if want[k] is Array or want[k] is Dictionary else want[k]
			else:
				ch.erase(k)
		Play._dirty_chars[cid] = true
	if parts.has("flow"):
		Play.flow.take_back(parts["flow"][side])
	if parts.has("fight"):
		Play.initiative.restore(parts["fight"][side])
	elif parts.has("sheets"):
		Play.initiative_changed.emit()
	for lid: String in s["fog"]:
		_put_fog(lid, s["fog"][lid][side])
	Play.tokens_changed.emit()
	Play.state_changed.emit()


func _apply_map(lid: String, l: Dictionary, side: int) -> void:
	var map := Play.active_map()
	var st := {"version": 1}
	var ids := {}                        # kind -> ids, for the level the players see
	for f: Array in MAP_FIELDS:
		for id: String in l.get(f[2], {}):
			(st.get_or_add(f[2], {}) as Dictionary)[id] = l[f[2]][id][side]
			(ids.get_or_add(f[3], {}) as Dictionary)[id] = true
	var data := MapLevels.data_of(map, lid)
	if l.has("switches"):
		st["version"] = 2
		st["switches"] = l["switches"][side]
		for o: Dictionary in data.get("objects", []):
			if (l["switches"][0] as Dictionary).has(str(o.get("id", ""))) or (l["switches"][1] as Dictionary).has(str(o.get("id", ""))):
				(ids.get_or_add("object", {}) as Dictionary)[str(o["id"])] = true
	if lid == MapLevels.active_id(map):
		Play.view.import_state(st)
	else:
		if not st.has("switches"):
			st["switches"] = MapView.state_of_data(data)["switches"]
		MapView.apply_state_to_data(data, st)
	if Play.tv_level.is_active() and Play.tv_level.level_id == lid:
		for kind: String in ids:
			Play.tv_level.view.update_items(kind, (ids[kind] as Dictionary).keys())
	for kind: String in ids:
		for id: String in ids[kind]:
			Play.item_state_changed.emit(kind, id)


func _apply_tokens(toks: Dictionary, side: int) -> void:
	var map := Play.active_map()
	var v := Play.view
	var shown := MapLevels.active_id(map)
	for id: String in toks:
		var e: Dictionary = toks[id]
		var lid := MapLevels.token_level(map, id)
		if e.has("whole"):
			var w: Dictionary = e["whole"][side]
			if w.is_empty():
				if not lid.is_empty():
					_take_out(id, lid)
			elif lid.is_empty():
				_put_in((w["d"] as Dictionary).duplicate(true), str(w["level"]))
			continue
		if lid.is_empty():
			continue                     # gone by other ways (deleted in the editor)
		var t := Play.find_token_any(id)
		var want: Dictionary = e["b" if side == 0 else "a"]
		var other: Dictionary = e["a" if side == 0 else "b"]
		var node := v.get_token_node(id) if lid == shown else null
		var from := node.position if node != null else Vector2.INF
		for k: Variant in other:
			if not want.has(k):
				t.erase(k)
		for k: Variant in want:
			t[k] = want[k].duplicate(true) if want[k] is Array or want[k] is Dictionary else want[k]
		var goal := str(e["level"][side])
		if goal != lid and MapLevels.has(map, goal):
			_take_out(id, lid)
			_put_in(t, goal)
		elif lid == shown:
			v.update_token(id)
			_glide(id, from)
		Play.tv_level.token_changed(id)
	Play.prune_token_selection()


func _take_out(id: String, lid: String) -> void:
	var map := Play.active_map()
	if lid == MapLevels.active_id(map):
		Play.view.remove_token(id)
	else:
		var list: Array = MapLevels.data_of(map, lid)["tokens"]
		for t: Dictionary in list.duplicate():
			if str(t.get("id", "")) == id:
				list.erase(t)
	Play.tv_level.token_changed(id)


func _put_in(t: Dictionary, lid: String) -> void:
	var map := Play.active_map()
	if lid == MapLevels.active_id(map) or not MapLevels.has(map, lid):
		Play.view.add_token(t)
	else:
		(MapLevels.data_of(map, lid)["tokens"] as Array).append(t)
	Play.tv_level.token_changed(str(t.get("id", "")))


## The figure is where it belongs at once; only its picture glides there, so the eye can follow.
func _glide(id: String, from: Vector2) -> void:
	var n := Play.view.get_token_node(id)
	if n == null or from == Vector2.INF or App.is_headless() or n.position.distance_to(from) < 1.0:
		return
	var to := n.position
	n.position = from
	n.create_tween().tween_property(n, "position", to, 0.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	App.keep_smooth(0.35)


func _put_fog(lid: String, shot: FogShot) -> void:
	if not MapLevels.has(Play.active_map(), lid):
		return
	var snap := shot.snapshot()
	Play.view.set_level_fog(lid, snap)
	if Play.tv_level.is_active() and Play.tv_level.level_id == lid:
		Play.tv_level.view.set_level_fog(lid, snap)
	var live := _live_fogs()
	if live.has(lid):
		_fogs[lid] = shot.now(live[lid])
	else:
		_fogs.erase(lid)
