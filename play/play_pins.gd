class_name PlayPins
extends RefCounted
## What the GM put on the running map by dragging it there: sounds that sound at their place and markers that open a wiki
## entry or a handout. They belong to the scene's saved state, never to the map file: Play puts them into its live copy of
## the map after loading (inject), so drawing, hit test, mixer and menus treat them like the map's own.
##
## Every entry carries play_added: true. Markers: {title, icon, note_id | handout {…} | text}. GM only, like all notes.

const FLAG := "play_added"
const KEYS := {"sound": "sounds", "note": "notes"}

var _levels: Dictionary = {}             # level id -> {sounds: [..], notes: [..]} – the same dictionaries as in the live map


func clear() -> void:
	_levels.clear()


func is_empty() -> bool:
	return _levels.values().all(func(l: Dictionary) -> bool: return (l["sounds"] as Array).is_empty() and (l["notes"] as Array).is_empty())


func load_state(st: Variant) -> void:
	_levels.clear()
	if not (st is Dictionary):
		return
	for lid: Variant in st:
		var from: Dictionary = st[lid] if st[lid] is Dictionary else {}
		var l := {"sounds": [], "notes": []}
		for kind: String in KEYS:
			for d: Variant in from.get(KEYS[kind], []) if from.get(KEYS[kind], []) is Array else []:
				if d is Dictionary and not str((d as Dictionary).get("id", "")).is_empty():
					var full := Model.fill((d as Dictionary).duplicate(true), Model.sound() if kind == "sound" else Model.map_note(""))
					full[FLAG] = true
					(l[KEYS[kind]] as Array).append(full)
		_levels[str(lid)] = l


func export_state() -> Dictionary:
	return _levels.duplicate(true) if not is_empty() else {}


## Puts everything into the live copy of the map (before MapView.set_map).
func inject(map: Dictionary) -> void:
	for lid: String in _levels:
		if not MapLevels.has(map, lid):
			continue
		var data := MapLevels.data_of(map, lid)
		for key: String in KEYS.values():
			if not (data.get(key) is Array):
				data[key] = []
			(data[key] as Array).append_array(_levels[lid][key])


static func is_added(d: Dictionary) -> bool:
	return bool(d.get(FLAG, false))


## A new sound / marker on the shown level. Returns its id.
func add(kind: String, d: Dictionary) -> String:
	var v := Play.get_view()
	if not Play.has_map():
		return ""
	d[FLAG] = true
	var map := Play.active_map()
	var lid := MapLevels.active_id(map)
	if not _levels.has(lid):
		_levels[lid] = {"sounds": [], "notes": []}
	(_levels[lid][KEYS[kind]] as Array).append(d)
	var data := MapLevels.data_of(map, lid)
	if not (data.get(KEYS[kind]) is Array):
		data[KEYS[kind]] = []
	(data[KEYS[kind]] as Array).append(d)
	v.update_item(kind, str(d["id"]))
	_changed(kind, str(d["id"]))
	return str(d["id"])


func remove(kind: String, id: String) -> Dictionary:
	var gone := {}
	var map := Play.active_map()
	for lid: String in _levels:
		var list: Array = _levels[lid][KEYS[kind]]
		for d: Dictionary in list.duplicate():
			if str(d["id"]) == id:
				gone = d
				list.erase(d)
				if MapLevels.has(map, lid):
					(MapLevels.data_of(map, lid)[KEYS[kind]] as Array).erase(d)
	if not gone.is_empty() and Play.has_map():
		Play.get_view().update_item(kind, id)
		_changed(kind, id)
	return gone


## Back to an export_state() (PlayHistory): what was not there goes, what is missing comes, the rest gets its old values.
func restore(st: Dictionary) -> void:
	var map := Play.active_map()
	var was := _levels
	var next := PlayPins.new()
	next.load_state(st)
	_levels = {}
	for lid: String in PlayHistory._keys(was, next._levels):
		if not MapLevels.has(map, lid):
			continue
		var data := MapLevels.data_of(map, lid)
		_levels[lid] = {"sounds": [], "notes": []}
		for kind: String in KEYS:
			var key: String = KEYS[kind]
			var old := {}
			for d: Dictionary in (was.get(lid, {}) as Dictionary).get(key, []):
				old[str(d["id"])] = d
			if not (data.get(key) is Array):
				data[key] = []
			var here: Array = data[key]
			for want: Dictionary in (next._levels.get(lid, {}) as Dictionary).get(key, []):
				var id := str(want["id"])
				var d: Dictionary = old.get(id, {})
				if d.is_empty():
					here.append(d)
				d.clear()
				d.merge(want)
				old.erase(id)
				(_levels[lid][key] as Array).append(d)
				_refresh(kind, id, lid)
			for id: String in old:
				for i in range(here.size() - 1, -1, -1):
					if str((here[i] as Dictionary).get("id", "")) == id:
						here.remove_at(i)
				_refresh(kind, id, lid)


func _refresh(kind: String, id: String, lid: String) -> void:
	if lid == MapLevels.active_id(Play.active_map()):
		Play.get_view().update_item(kind, id)
	Play.item_state_changed.emit(kind, id)


## The entry changed in place (moved, louder, wider).
func update(kind: String, id: String) -> void:
	if Play.has_map():
		Play.get_view().update_item(kind, id)
		_changed(kind, id)


func _changed(kind: String, id: String) -> void:
	Play.mark_dirty()
	Play.item_state_changed.emit(kind, id)


## A sound at a place: music and ambience go on, an effect is heard once (again from its menu).
static func sound_at(asset_id: String, pos: Vector2) -> Dictionary:
	var it := Library.get_item(asset_id)
	var d := Model.sound(asset_id)
	d["name"] = str(it.get("name", ""))
	d["pos"] = Store.arr(pos)
	d["loop"] = PlayAudio.channel_for(it) != "sfx"
	if not d["loop"]:
		d["trigger"] = "manual"
	return d


static func marker_at(pos: Vector2, title: String, icon: String, more: Dictionary = {}) -> Dictionary:
	var d := Model.map_note(title)
	d["pos"] = Store.arr(pos)
	d["icon"] = icon
	d.merge(more, true)
	return d
