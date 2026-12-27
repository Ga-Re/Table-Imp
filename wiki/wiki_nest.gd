class_name WikiNest
## Entries put below another entry by hand in the wiki list (a note below a session, up to MAX steps in). Kept in the
## entry's frontmatter as KEY: "[[Title]]", so a rename of the upper entry is followed (Wiki._on_note_changed) and other
## editors show a link. Upper and lower entry share a category and lie in the same folder; places are left out, they nest
## by the place they lie in. Wiki.parent_title() reads KEY first.
##
##   WikiNest.can_put(wid, ids, parent_id) / put(wid, ids, parent_id)   # -> how many were put below
##   WikiNest.lift(wid, ids)        # one step up         WikiNest.release(wid, ids)   # to the top of their folder
##   WikiNest.with_children(wid, ids)    # these and everything put below them

const KEY := "below_entry"
const MAX := 3

static var _stamp := ""
static var _by_id := {}                  # page id -> light entry
static var _up := {}                     # page id -> id of the entry it shows below ("" = none)
static var _down := {}                   # page id -> [ids shown below it]


static func _read(wid: String) -> void:
	var stamp := "%s|%d|%d|%d" % [wid, Notes.revision, Wiki.revision(), Wiki.world_revision()]
	if stamp == _stamp:
		return
	_stamp = stamp
	_by_id = {}
	_up = {}
	_down = {}
	var by_title := {}
	var pages := Wiki.pages(wid)
	for p: Dictionary in pages:
		_by_id[str(p["id"])] = p
		by_title[str(p["title"]).strip_edges().to_lower()] = str(p["id"])
	for p: Dictionary in pages:
		var id := str(p["id"])
		var up := str(by_title.get(Wiki.parent_title(p).strip_edges().to_lower(), ""))
		if up.is_empty() or up == id or _cat(wid, up) != _cat(wid, id):
			continue
		_up[id] = up
		if not _down.has(up):
			_down[up] = []
		(_down[up] as Array).append(id)


static func _cat(wid: String, id: String) -> String:
	return WikiTpl.category_of(wid, Wiki.kind_of(_by_id[id])) if _by_id.has(id) else ""


## Can this entry be put below another one / have entries put below it?
static func takes(wid: String, id: String) -> bool:
	_read(wid)
	return _by_id.has(id) and not WikiFolders.is_place_key(wid, Wiki.kind_of(_by_id[id]))


## The entry this one shows below ("" = none).
static func parent(wid: String, id: String) -> String:
	_read(wid)
	return str(_up.get(id, ""))


## Was it put below its upper entry by hand (not by a field like "Quest line")?
static func is_put(wid: String, id: String) -> bool:
	_read(wid)
	return _by_id.has(id) and not str((_by_id[id]["extra"] as Dictionary).get(KEY, "")).is_empty()


## Steps in from the left: 0 = on top.
static func depth(wid: String, id: String) -> int:
	_read(wid)
	var n := 0
	var at := str(_up.get(id, ""))
	while not at.is_empty() and n < 20:
		n += 1
		at = str(_up.get(at, ""))
	return n


static func _height(id: String, guard: int = 0) -> int:
	var h := 0
	if guard < 20:
		for c: String in _down.get(id, []):
			h = maxi(h, 1 + _height(c, guard + 1))
	return h


static func _is_above(up: String, id: String) -> bool:
	var at := str(_up.get(id, ""))
	var guard := 0
	while not at.is_empty() and guard < 20:
		if at == up:
			return true
		at = str(_up.get(at, ""))
		guard += 1
	return false


## Of these entries the ones without an upper entry among them (the others come along).
static func _roots(ids: Array) -> Array:
	return ids.map(func(x: Variant) -> String: return str(x)).filter(func(id: String) -> bool:
		return not ids.any(func(o: Variant) -> bool: return _is_above(str(o), id)))


## All of them: same world and category, no places, no circle, not deeper than MAX steps, and at least one is not there yet.
static func can_put(wid: String, ids: Array, parent_id: String) -> bool:
	if ids.is_empty() or ids.has(parent_id) or not takes(wid, parent_id):
		return false
	var cat := _cat(wid, parent_id)
	var deep := depth(wid, parent_id) + 1
	var fresh := false
	for id: String in _roots(ids):
		if not takes(wid, id) or _cat(wid, id) != cat or _is_above(id, parent_id) or deep + _height(id) > MAX:
			return false
		fresh = fresh or str(_up.get(id, "")) != parent_id
	return fresh


static func put(wid: String, ids: Array, parent_id: String) -> int:
	if not can_put(wid, ids, parent_id):
		return 0
	var up: Dictionary = _by_id[parent_id]
	var link := "[[%s]]" % str(up["title"])
	var cat := _cat(wid, parent_id)
	var roots := _roots(ids)
	if WikiFolders.allowed(wid, cat):
		WikiFolders.move_pages(wid, with_children(wid, roots), WikiFolders.rel_of(up), cat)
	for id: String in roots:
		_store(id, link)
	return roots.size()


## One step up: below the entry above its upper entry, or to the top of the folder. -> how many moved
static func lift(wid: String, ids: Array) -> int:
	_read(wid)
	var n := 0
	var plan := {}
	for id: String in _roots(ids):
		if is_put(wid, id):
			var over := str(_up.get(str(_up.get(id, "")), ""))
			plan[id] = "[[%s]]" % str(_by_id[over]["title"]) if not over.is_empty() else ""
	for id: String in plan:
		_store(id, plan[id])
		n += 1
	return n


## Not below another entry any more. -> how many were
static func release(wid: String, ids: Array) -> int:
	_read(wid)
	var put_ones := _roots(ids).filter(func(id: String) -> bool: return is_put(wid, id))
	for id: String in put_ones:
		_store(id, "")
	return put_ones.size()


## These entries and everything put below them by hand.
static func with_children(wid: String, ids: Array) -> Array:
	_read(wid)
	var out: Array = []
	var todo := ids.map(func(x: Variant) -> String: return str(x))
	while not todo.is_empty():
		var id: String = todo.pop_front()
		if out.has(id):
			continue
		out.append(id)
		todo.append_array((_down.get(id, []) as Array).filter(func(c: String) -> bool: return is_put(wid, c)))
	return out


## The entries of the category these can be put below, A–Z: [[title, id], …]
static func choices(wid: String, ids: Array, pages: Array) -> Array:
	var out: Array = []
	for p: Dictionary in pages:
		if can_put(wid, ids, str(p["id"])):
			out.append([str(p["title"]), str(p["id"])])
	out.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	return out


static func _store(id: String, link: String) -> void:
	var n := Notes.get_note(id)
	if n.is_empty():
		return
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	if link.is_empty():
		(n["extra"] as Dictionary).erase(KEY)
	else:
		n["extra"][KEY] = link
	Notes.save_note(n)
