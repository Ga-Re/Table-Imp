extends Node
## Autoload `ConditionStore`: where the condition definitions live (read them through the static Conditions).
##
## Storage
##   global:  <workspace>/conditions/conditions.json   {version: 1, defs: {key: patch}, custom: [{key, name, …}]}
##   world:   world.settings.conditions (same shape; Wiki world json). Read without ever making a world; written through
##            Wiki.section + Wiki.save_world only when the world exists.
##   patch:   {art: {asset_id, placement, scale, opacity}, badge: {asset_id, scale, opacity, use_picture}, picture: {asset_id},
##            players, hidden; own conditions also name, implies}
##   custom:  own conditions {key: "custom:<id>", name, …patch fields}; a deleted one stays as {key, name, removed: true}
##            so tokens that still carry it show its name.
##
## `changed(world_id)` fires after every change ("" = global, also after a workspace switch) and when the active world
## changes (Conditions.active_world: Play sets it while a scene runs; editors call set_active_world()).

signal changed(world_id: String)

const VERSION := 1

## Bumped on every change; Conditions caches its merged tables against it.
var rev := 0

var _global: Dictionary = {}
var _global_ws := "?"
var _world_hash: Dictionary = {}     # world id -> hash of its settings.conditions (to see foreign writes)
var _wiki_hooked := false
var _play_world := false             # active_world was set by Play


func _ready() -> void:
	App.workspace_changed.connect(_on_workspace_changed)
	_hook_play.call_deferred()


static func blank() -> Dictionary:
	return {"version": VERSION, "defs": {}, "custom": []}


func path() -> String:
	return App.ws("conditions", "conditions.json")


# ================================================================ reading

func global_data() -> Dictionary:
	if _global_ws != App.workspace:
		_global_ws = App.workspace
		var d: Variant = Store.read_json(path(), {})
		_global = _normalised(d if d is Dictionary else {})
	return _global


## The world's part ({version, defs, custom}); a blank one (not attached) when the world or its section is missing.
func world_data(world_id: String) -> Dictionary:
	if world_id.is_empty() or world_id == "-":
		return blank()
	_hook_wiki()
	var w := Wiki.get_world(world_id)
	if w.is_empty():
		return blank()
	var s: Variant = (w["settings"] as Dictionary).get("conditions")
	if not _world_hash.has(world_id):
		_world_hash[world_id] = hash(s)
	if s is Dictionary and _is_normal(s):
		return s
	return _normalised(s.duplicate(true) if s is Dictionary else {})


# ================================================================ writing

## Changes the definition of `key` for the target ("" = global, else a world id). Patch fields: art, picture (merged per field),
## players, implies, hidden, name (the last two only for own conditions). An own condition of the target itself is
## changed in place; everything else gets an override in `defs`.
func set_def(target: String, key: String, patch: Dictionary) -> void:
	key = Conditions.base_key(key)
	var clean := Conditions.clean_patch(key, patch)
	if not Conditions.is_known(key) or clean.is_empty():
		return
	clean = _settled(target, key, clean)
	var data := _edit(target)
	if data.is_empty():
		return
	var entry := _custom_entry(data, key)
	if entry.is_empty() or bool(entry.get("removed", false)):
		var defs: Dictionary = data["defs"]
		if not (defs.get(key) is Dictionary):
			defs[key] = {}
		entry = defs[key]
	_merge(entry, clean)
	_save(target)


## A new own condition of the target; returns its key ("custom:<id>"), "" when the target world does not exist.
func add_custom(target: String, name: String) -> String:
	var data := _edit(target)
	if data.is_empty():
		return ""
	var n := name.strip_edges().left(Conditions.NAME_MAX)
	var key := Conditions.CUSTOM_PREFIX + Store.new_id()
	(data["custom"] as Array).append({"key": key, "name": n if not n.is_empty() else I18n.t("New condition")})
	_save(target)
	return key


## Deletes an own condition of the target. Its name stays as a tombstone (labels of tokens that still carry it).
func remove_custom(target: String, key: String) -> void:
	var peek := _custom_entry(_peek(target), key)
	if peek.is_empty() or bool(peek.get("removed", false)):
		return
	var data := _edit(target)
	var entry := _custom_entry(data, key) if not data.is_empty() else {}
	if entry.is_empty() or bool(entry.get("removed", false)):
		return
	var n := str(entry.get("name", ""))
	entry.clear()
	entry.merge({"key": key, "name": n, "removed": true})
	(data["defs"] as Dictionary).erase(key)
	_save(target)


## Back to the defaults (global target) or to the global definition (world target): the override goes; an own
## condition of the target keeps only its name.
func reset_def(target: String, key: String) -> void:
	key = Conditions.base_key(key)
	var peek := _peek(target)
	if not (peek["defs"] as Dictionary).has(key) and _custom_entry(peek, key).size() <= 2:
		return
	var data := _edit(target)
	if data.is_empty():
		return
	var did := (data["defs"] as Dictionary).erase(key)
	var entry := _custom_entry(data, key)
	if not entry.is_empty() and not bool(entry.get("removed", false)):
		var n := str(entry.get("name", ""))
		if entry.size() > 2:
			did = true
		entry.clear()
		entry.merge({"key": key, "name": n})
	if did:
		_save(target)


## Someone else wrote condition data (a package import into world.settings.conditions, a sync): drop the caches and
## tell everyone. world_id "" = global (the file is read again).
func notify(world_id: String = "") -> void:
	if world_id.is_empty():
		_global_ws = "?"
	else:
		_world_hash.erase(world_id)
	_bump(world_id)


## The world whose overrides apply to lookups without an explicit world (Conditions.active_world).
func set_active_world(world_id: String) -> void:
	_play_world = false
	_set_active(world_id)


# ================================================================ internals

## The target's data for reading (a world's blank data is not attached to it).
func _peek(target: String) -> Dictionary:
	return global_data() if target.is_empty() else world_data(target)


## The target's data for writing (attached to the world; {} when the world does not exist).
func _edit(target: String) -> Dictionary:
	if target.is_empty():
		return global_data()
	if Wiki.get_world(target).is_empty():
		return {}
	var s := Wiki.section(target, "conditions", blank())
	if not (s["defs"] is Dictionary):
		s["defs"] = {}
	if not (s["custom"] is Array):
		s["custom"] = []
	return s


func _save(target: String) -> void:
	if target.is_empty():
		Store.write_json(path(), _global)
	else:
		var w := Wiki.get_world(target)
		if w.is_empty():
			return
		_world_hash[target] = hash((w["settings"] as Dictionary).get("conditions"))
		Wiki.save_world(w)
	_bump(target)


func _bump(world_id: String) -> void:
	rev += 1
	Conditions.invalidate()
	changed.emit(world_id)


static func _custom_entry(data: Dictionary, key: String) -> Dictionary:
	for e: Variant in data.get("custom", []):
		if e is Dictionary and str((e as Dictionary).get("key", "")) == key:
			return e
	return {}


## A symbol still stored the old way (the effect placed "badge", Conditions.split_badge): a change of the effect or the
## symbol writes both slots out whole, as they read now, with the change on top – else a new effect picture would read
## as the symbol again. A patch that itself places the effect "badge" is the old way of writing and stays as it is.
func _settled(target: String, key: String, clean: Dictionary) -> Dictionary:
	if not (clean.has("art") or clean.has("badge")):
		return clean
	if clean.has("art") and str((clean["art"] as Dictionary).get("placement", "")) == "badge":
		return clean
	var d := Conditions.def(key, "-" if target.is_empty() else target)
	if not bool(d.get("art_as_badge", false)):
		return clean
	var out := clean.duplicate(true)
	var art: Dictionary = Conditions.ART_DEFAULT.duplicate()
	art.merge(clean.get("art", {}), true)
	out["art"] = art
	var badge: Dictionary = (d["badge"] as Dictionary).duplicate()
	badge.merge(clean.get("badge", {}), true)
	out["badge"] = badge
	return out


static func _merge(entry: Dictionary, clean: Dictionary) -> void:
	for f: String in clean:
		if f in Conditions.STORED_FIELDS:
			if not (entry.get(f) is Dictionary):
				entry[f] = {}
			(entry[f] as Dictionary).merge(clean[f], true)
		else:
			entry[f] = clean[f]


static func _is_normal(d: Dictionary) -> bool:
	return d.get("defs") is Dictionary and d.get("custom") is Array


static func _normalised(d: Dictionary) -> Dictionary:
	var out := blank()
	if d.get("defs") is Dictionary:
		out["defs"] = d["defs"]
	if d.get("custom") is Array:
		out["custom"] = d["custom"]
	if d.has("version"):
		out["version"] = d["version"]
	for k: Variant in d:
		if not out.has(k):
			out[k] = d[k]
	return out


func _on_workspace_changed() -> void:
	_global_ws = "?"
	_world_hash.clear()
	Conditions.active_world = ""
	_play_world = false
	_bump("")


## A world json was saved by someone else: only a real change of its conditions counts.
func _on_wiki_changed(world_id: String) -> void:
	if world_id.is_empty() or not _world_hash.has(world_id):
		return
	var w := Wiki.get_world(world_id)
	var h := hash((w["settings"] as Dictionary).get("conditions")) if not w.is_empty() else hash(null)
	if h != int(_world_hash[world_id]):
		_world_hash[world_id] = h
		_bump(world_id)


func _hook_wiki() -> void:
	if not _wiki_hooked:
		_wiki_hooked = true
		Wiki.bus().changed.connect(_on_wiki_changed)


# ---------------------------------------------------------------- active world from Play

func _hook_play() -> void:
	var play := get_node_or_null("/root/Play")
	if play != null and play.has_signal("state_changed"):
		play.connect("state_changed", _sync_play_world)


## Gives the active world back to Play: its campaign's world while Play runs, else none (used by the map and scene
## editor when they are hidden or closed).
func restore_play_world() -> void:
	var play := get_node_or_null("/root/Play")
	if play != null and bool(play.call("is_running")):
		_sync_play_world()
	else:
		_play_world = false
		_set_active("")


func _sync_play_world() -> void:
	var play := get_node_or_null("/root/Play")
	if play == null:
		return
	if bool(play.call("is_running")):
		var c: Dictionary = play.call("active_campaign")
		_play_world = true
		_set_active(Conditions.world_of_campaign(str(c.get("id", ""))))
	elif _play_world:
		_play_world = false
		_set_active("")


func _set_active(world_id: String) -> void:
	if Conditions.active_world == world_id:
		return
	Conditions.active_world = world_id
	_bump(world_id)
