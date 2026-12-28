class_name LibOrganizer
extends RefCounted
## Workspace-only references. Never change packages, the library index or placed items.
signal changed(section: String)

var _path := ""
var _state: Dictionary
var _groups := {}
var _broken := false


func reset() -> void:
	_path = ""
	_state = {}
	_groups.clear()


func _ensure() -> void:
	var path := App.ws("library", "organizer.json")
	if _path == path:
		return
	_path = path
	var raw: Variant = Store.read_json_guarded(path, {})
	_broken = Store.read_failed(path) or not raw is Dictionary
	if not _broken:
		for section in ["groups", "sets", "trays", "rules", "biomes", "stars"]:
			var records: Variant = raw.get(section, {})
			if not records is Dictionary:
				_broken = true
				break
			for key: Variant in records:
				var r: Variant = records[key]
				if not r is Dictionary or not r.get("items", []) is Array:
					_broken = true
					break
				if section in ["groups", "sets", "rules"] and (r.get("id") != key or not r.get("name") is String):
					_broken = true
				if section in ["groups", "sets"] and r.get("items", []).is_empty():
					_broken = true
				if section == "groups" and (not r.get("cover") is String or not r.get("random") is bool):
					_broken = true
				if section == "rules" and (not r.get("filter") is Dictionary or not r.get("key") is String):
					_broken = true
				if section == "stars" and not r.get("key") is String:
					_broken = true
				for member: Variant in r.get("items", []):
					if not member is Dictionary or not member.get("id") is String:
						_broken = true
						break
					if section == "groups" and not member.get("name") is String:
						_broken = true
					if section == "sets" and (not member.get("hidden") is bool or typeof(member.get("x")) not in [TYPE_INT, TYPE_FLOAT] or typeof(member.get("y")) not in [TYPE_INT, TYPE_FLOAT]):
						_broken = true
	if not _broken and not raw.get("recent", []) is Array:
		_broken = true
	_state = {} if _broken else raw
	_index()


func _index() -> void:
	_groups.clear()
	for g: Dictionary in _state.get("groups", {}).values():
		for m: Dictionary in g.get("items", []):
			_groups[m.id] = g


func records(section: String) -> Dictionary:
	_ensure()
	return _state.get(section, {}).duplicate(true)


func _save(next: Dictionary, section: String) -> bool:
	if _broken or not Store.write_json_guarded(_path, next):
		App.toast(I18n.t("Could not save library organization."))
		return false
	_state = next
	if section == "groups":
		_index()
	changed.emit(section)
	return true


func put(section: String, key: String, record: Dictionary) -> bool:
	var entries := records(section)
	if record.is_empty():
		entries.erase(key)
	else:
		entries[key] = record.duplicate(true)
	var next := _state.duplicate()
	next[section] = entries
	return _save(next, section)


func recent() -> Array:
	_ensure()
	return _state.get("recent", []).duplicate()


func remember(id: String) -> void:
	var a := recent()
	if not id.is_empty():
		if not a.is_empty() and a.front() == id:
			return
		a.erase(id)
		a.push_front(id)
		a.resize(mini(24, a.size()))
	else:
		a.clear()
	var next := _state.duplicate()
	next["recent"] = a
	_save(next, "recent")


func group(id: String) -> Dictionary:
	_ensure()
	return _groups.get(id, {}).duplicate(true)


func save_group(g: Dictionary) -> bool:
	var seen := {}
	var cat := ""
	if g.items.size() < 2 or g.name.strip_edges().is_empty():
		return false
	for m: Dictionary in g.items:
		var c := Library.folders.cat_of(m.id)
		if c.is_empty() or (not cat.is_empty() and c != cat) or seen.has(m.id) or m.name.strip_edges().is_empty():
			return false
		if group(m.id).get("id", g.id) != g.id:
			return false
		cat = c
		seen[m.id] = true
	if not seen.has(g.cover):
		return false
	return put("groups", g.id, g)


## Only collapse matches. A search or folder may deliberately exclude the cover.
func collapse(ids: PackedStringArray, expanded: Dictionary) -> PackedStringArray:
	_ensure()
	if _groups.is_empty():
		return ids
	var present := {}
	for id in ids:
		if _groups.has(id):
			present[id] = true
	var out := PackedStringArray()
	var seen := {}
	for id in ids:
		var g: Dictionary = _groups.get(id, {})
		if g.is_empty() or expanded.has(g.id):
			out.append(id)
		elif not seen.has(g.id):
			seen[g.id] = true
			out.append(g.cover if present.has(g.cover) else id)
	return out


func next_variant(id: String) -> String:
	var options := []
	for m: Dictionary in group(id).get("items", []):
		if not Library.get_item(m.id).is_empty() and m.id != id:
			options.append(m.id)
	return id if options.is_empty() else options.pick_random()


func tray(sid: String) -> Array:
	_ensure()
	return _state.get("trays", {}).get(sid, {}).get("items", []).duplicate(true)


func arrange(cid: String, sid: String, ids: Array, remove := false) -> bool:
	if sid.is_empty() or Campaigns.get_session(cid, sid).is_empty():
		return false
	var members := tray(sid)
	for id: String in ids:
		var ref := {"id": id}
		if remove:
			members.erase(ref)
		elif not members.has(ref):
			members.append(ref)
	return put("trays", sid, {"campaign_id": cid, "items": members} if not members.is_empty() else {})

## Include user-defined labels without changing package metadata or the main search index.
func search(f: Dictionary) -> PackedStringArray:
	var result := Library.query_ids(f)
	var words := str(f.get("text", "")).to_lower().split(" ", false)
	if words.is_empty():
		return result
	_ensure()
	var scope := f.duplicate()
	scope.erase("text")
	for g: Dictionary in _state.get("groups", {}).values():
		for m: Dictionary in g.items:
			var label := (str(g.name) + " " + str(m.name) + " " + str(Library.get_item(m.id).get("name", ""))).to_lower()
			var fits := true
			for word in words:
				if not label.contains(word):
					fits = false
					break
			if fits and not result.has(m.id) and Library.matches(m.id, scope):
				result.append(m.id)
	return result
