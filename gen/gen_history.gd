class_name GenHistory
extends RefCounted
## One history for everything that is rolled: all generators, the roll and loot tables, the quick rolls of Play and of the
## editors. `<workspace>/gen/history.json`: {version, entries: [{id, at (unix), day ("2026-12-31"), session, star, pin, result}]},
## newest first.
##
##   var id := GenHistory.add(result)            # after a roll
##   GenHistory.update(id, result)               # the same result with one line rolled again or locked
##   GenHistory.set_star(id, true) / set_pin     # star = kept for good, pin = stays on top; two things
##   GenHistory.remove(id) -> receipt / tidy() -> receipt / restore(receipt)
##   GenHistory.hub().changed
##
## MAX results stay; the oldest go first, results with a star or a pin never. A result carries the id of its entry in
## result[ID], so every card can show its star. The old "Recent" lists (gen/recent.json) are taken over once.

const MAX := 200
const ID := "hid"
const SAVE_AFTER := 0.8


class Hub extends RefCounted:
	signal changed


static var _hub: Hub
static var _entries: Array = []
static var _from := ""                   # the file _entries were read from
static var _dirty := false
static var _waiting := false


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
		if App != null:
			App.workspace_leaving.connect(flush)
	return _hub


static func path() -> String:
	return App.ws("gen", "history.json")


## All entries, newest first (the list itself: do not change it).
static func entries() -> Array:
	if _from != path():
		flush()
		_from = path()
		_entries = _read()
	return _entries


static func _read() -> Array:
	var out: Array = []
	var d: Variant = Store.read_json(path(), null)
	if d is Dictionary:
		for e: Variant in (d as Dictionary).get("entries", []) if (d as Dictionary).get("entries") is Array else []:
			if e is Dictionary and _fine((e as Dictionary).get("result")):
				var id := str((e as Dictionary).get("id", ""))
				if id.is_empty():
					id = Store.new_id()
				e["id"] = id
				e["result"][ID] = id
				out.append(e)
		return out
	return _take_over()


static func _fine(r: Variant) -> bool:
	return r is Dictionary and not (r as Dictionary).is_empty() and (r as Dictionary).get("fields") is Array


## The "Recent" lists from before December 2026.
static func _take_over() -> Array:
	var out: Array = []
	var old := GenEngine.recent_path()
	if not FileAccess.file_exists(old):
		return out
	var at := int(FileAccess.get_modified_time(old))
	var d: Variant = Store.read_json(old, {})
	for tab: Variant in d if d is Dictionary else {}:
		var n := 0
		for r: Variant in d[tab] if d[tab] is Array else []:
			if _fine(r):
				out.append(_entry(r, at - n))
				n += 1
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["at"] > b["at"])
	_dirty = not out.is_empty()
	_save_soon()
	return out


static func _entry(result: Dictionary, at: int) -> Dictionary:
	var id := Store.new_id()
	result[ID] = id
	return {"id": id, "at": at, "day": _day(at), "session": "", "star": false, "pin": false, "result": result}


## The day of the table: what is rolled after midnight still belongs to the evening before.
static func _day(at: int) -> String:
	var off := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return Time.get_date_string_from_unix_time(at + off - 4 * 3600)


static func today() -> String:
	return _day(int(Time.get_unix_time_from_system()))

# ================================================================ reading

static func find(id: String) -> Dictionary:
	if not id.is_empty():
		for e: Dictionary in entries():
			if str(e["id"]) == id:
				return e
	return {}


static func of(result: Dictionary) -> Dictionary:
	return find(str(result.get(ID, "")))


## What an entry belongs to, for the filter: the kind, own generators each for themselves.
static func kind_of(result: Dictionary) -> String:
	var kind := str(result.get("kind", ""))
	if kind == "own":
		return "own:" + str((result.get("opts", {}) as Dictionary).get("generator", ""))
	if kind == "treasure" and not str((result.get("opts", {}) as Dictionary).get("table_id", "")).is_empty():
		return "loot"
	return kind


## Entries that fit: query (words in title and text), star (only favourites), kinds ([] = all; see kind_of).
static func filtered(query: String = "", star: bool = false, kinds: Array = []) -> Array:
	var words := query.to_lower().split(" ", false)
	return entries().filter(func(e: Dictionary) -> bool:
		if star and not bool(e.get("star", false)):
			return false
		var r: Dictionary = e["result"]
		if not kinds.is_empty() and not kinds.has(kind_of(r)):
			return false
		if words.is_empty():
			return true
		var text := (GenEngine.one_line(r) + " " + subtitle(r)).to_lower()
		for w in words:
			if not text.contains(w):
				return false
		return true)


## The latest entry of one of these kinds ({} = none).
static func latest(kinds: Array) -> Dictionary:
	for e: Dictionary in entries():
		if kinds.has(kind_of(e["result"])):
			return e
	return {}


## The result of an entry in the language of the app (made again when it can be: GenEngine.translate).
static func result_of(e: Dictionary) -> Dictionary:
	var r: Dictionary = e.get("result", {})
	if not r.is_empty() and str(r.get("lang", "")) != GenEngine.lang_of():
		var t := GenEngine.translate(r)
		if not is_same(t, r):
			t[ID] = str(e["id"])
			e["result"] = t
			_touch()
			return t
	return r


## Second line of an entry: "NPC · Innkeeper".
static func subtitle(r: Dictionary) -> String:
	var kind := GenEngine.kind_label(r)
	var more := ""
	match str(r.get("kind", "")):
		"npc":
			more = GenEngine.field_text(r, "occupation")
			if more.is_empty():
				more = GenEngine.field_text(r, "species")
		"tavern":
			more = GenEngine.field_text(r, "quality")
		"rumour":
			more = GenEngine.field_text(r, "truth")
		"table":
			more = GenEngine.field_text(r, "result").replace("\n", ", ")
		"treasure":
			more = GenEngine.field_text(r, "total")
		"names":
			more = ", ".join(PackedStringArray((GenEngine.get_field(r, "names").get("items", []) as Array).slice(0, 4)))
		"shop":
			more = ""
		_:
			for f: Dictionary in r.get("fields", []):
				var t := str(f.get("text", "")).replace("\n", " ")
				if not t.is_empty() and t != str(r.get("title", "")):
					more = t
					break
	return kind if more.is_empty() or more == kind else "%s · %s" % [kind, more]

# ================================================================ changing

## A new roll. `session` = title of the session it was rolled in ("" = the one that runs in Play).
static func add(result: Dictionary, session: String = "") -> String:
	if not _fine(result):
		return ""
	var e := _entry(result, int(Time.get_unix_time_from_system()))
	e["session"] = session if not session.is_empty() else _session_now()
	entries().push_front(e)
	_trim()
	_touch()
	return str(e["id"])


static func _session_now() -> String:
	var play := GenEngine._autoload("Play")
	if play == null or not play.has_method("active_scene"):
		return ""
	var sc: Dictionary = play.call("active_scene")
	if sc.is_empty():
		return ""
	return str(Campaigns.get_session(str(sc.get("campaign_id", "")), str(sc.get("session_id", ""))).get("title", ""))


## The entry shows the result as it is now (one line rolled again, a lock). False when the entry is gone.
static func update(id: String, result: Dictionary) -> bool:
	var e := find(id)
	if e.is_empty() or not _fine(result):
		return false
	result[ID] = id
	e["result"] = result
	_touch()
	return true


static func _trim() -> void:
	var free := 0
	var i := 0
	while i < _entries.size():
		var e: Dictionary = _entries[i]
		if not _kept(e):
			free += 1
			if free > MAX:
				_entries.remove_at(i)
				continue
		i += 1


static func _kept(e: Dictionary) -> bool:
	return bool(e.get("star", false)) or bool(e.get("pin", false))


static func is_star(id: String) -> bool:
	return bool(find(id).get("star", false))


static func is_pin(id: String) -> bool:
	return bool(find(id).get("pin", false))


static func set_star(id: String, on: bool) -> void:
	_mark(id, "star", on)


static func set_pin(id: String, on: bool) -> void:
	_mark(id, "pin", on)


static func _mark(id: String, key: String, on: bool) -> void:
	var e := find(id)
	if not e.is_empty() and bool(e.get(key, false)) != on:
		e[key] = on
		_touch()


## The German names of magic items were changed.
static func relocalize() -> void:
	for e: Dictionary in entries():
		if kind_of(e["result"]) in ["treasure", "shop", "loot"]:
			GenEngine.relocalize(e["result"])
	_touch()


## Takes an entry out. Receipt for restore(): [[index, entry]].
static func remove(id: String) -> Array:
	for i in entries().size():
		if str(_entries[i]["id"]) == id:
			var out := [[i, _entries[i]]]
			_entries.remove_at(i)
			_touch()
			return out
	return []


## Takes everything out that has neither a star nor a pin (`only`: of these entries). Receipt for restore().
static func tidy(only: Array = []) -> Array:
	var out: Array = []
	var keep: Array = []
	for i in entries().size():
		var e: Dictionary = _entries[i]
		if _kept(e) or (not only.is_empty() and not only.has(e)):
			keep.append(e)
		else:
			out.append([i, e])
	if not out.is_empty():
		_entries = keep
		_touch()
	return out


static func restore(receipt: Array) -> void:
	for p: Array in receipt:
		entries().insert(clampi(int(p[0]), 0, _entries.size()), p[1])
	_touch()

# ================================================================ file

static func _touch() -> void:
	_dirty = true
	_save_soon()
	hub().changed.emit()


static func _save_soon() -> void:
	if _waiting:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		flush()
		return
	_waiting = true
	tree.create_timer(SAVE_AFTER).timeout.connect(func() -> void:
		_waiting = false
		flush())


## Writes what is not written yet (also called when the Generators view goes and when the app closes).
static func flush() -> void:
	if not _dirty or _from.is_empty() or not App.configured:
		return
	_dirty = false
	Store.ensure_dir(_from.get_base_dir())
	Store.write_json(_from, {"version": 1, "entries": _entries}, false)


## Tests: read the file again.
static func forget() -> void:
	flush()
	_from = ""
	_entries = []
