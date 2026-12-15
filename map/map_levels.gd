class_name MapLevels
extends RefCounted
## Multi-level maps (wave 7, F3): floors of one map (cellar, ground floor, tower) — pure data, static,
## headless-safe. Nothing here touches nodes; MapView.set_level() renders a level, the editor and play call
## these helpers for structure edits.
##
## DATA MODEL (core/models.gd: Model.map().levels / active_level / stairs, Model.map_level(), Model.stair())
##   * doc.levels = [Model.map_level()] in order bottom -> top. Every map has at least one level after
##     migrate(); an old single-level map becomes level FIRST_ID ("main") transparently.
##   * The ACTIVE level's content lives in the top-level keys of the document (LEVEL_KEYS): every existing
##     reader (MapView, editor tools, MapItems, UVTT export, play) works on the active level unchanged.
##     Inactive levels keep the same keys in levels[i].data. switch() swaps them (by reference, no copies).
##   * Per level (LEVEL_KEYS): images (background image incl. fit / calibration), objects, walls, lights,
##     sounds, tokens, regions, drawings, notes, paths, shapes, waters, roofs, labels, traces, terrain, cave,
##     map_sounds, grid, environment, stairs.
##   * Shared by all levels: name, size, fog SETTINGS (enabled / mode / colours), fixed-layer settings (frames),
##     version. wave 9: the sub-layer list (layers) and the named groups (groups) are PER LEVEL. The explored fog MASK is per level (MapView keeps one per level, files per level: fog_file()).
##   * Stairs: Model.stair() per level; a pair (A on level 1, B on level 2) links both ways through `link`.
##     The arrival point is the partner's position (or target_pos when the partner was deleted).

const FIRST_ID := "main"
## Document keys that belong to ONE level (see the header).
const LEVEL_KEYS: Array[String] = [
	"images", "objects", "walls", "lights", "sounds", "tokens", "regions", "drawings", "notes",
	"paths", "shapes", "waters", "roofs", "labels", "traces", "terrain", "cave", "map_sounds",
	"grid", "environment", "stairs",
	"layers", "groups",   # wave 9 (layersedit): every level owns its sub-layer list and its named groups
]
## Item kinds (MapView.ALL_ARRAYS keys) whose arrays are per level — all of them.
## Stair kinds: key -> [English label, icon]. Labels are translated at display (I18n.t).
const STAIR_KINDS := {
	"stairs": ["Stairs", "footprints"],
	"ladder": ["Ladder", "list"],
	"trapdoor": ["Trapdoor", "square"],
	"portal": ["Portal", "circle-dot"],
}


# ================================================================ structure

## Make sure the document has at least one level and a valid active level (in place). Old single-level
## maps get one level "main" whose content is the existing top-level content. Returns doc.
static func migrate(doc: Dictionary) -> Dictionary:
	if not (doc.get("levels") is Array):
		doc["levels"] = []
	if not (doc.get("stairs") is Array):
		doc["stairs"] = []
	var levels: Array = doc["levels"]
	var clean: Array = levels.filter(func(l: Variant) -> bool: return l is Dictionary and not str((l as Dictionary).get("id", "")).is_empty())
	if clean.size() != levels.size():
		levels.assign(clean)
	if levels.is_empty():
		var l := Model.map_level(I18n.t("Ground floor"))
		l["id"] = FIRST_ID
		levels.append(l)
	for l: Dictionary in levels:
		Model.fill(l, Model.map_level())
		if not (l.get("data") is Dictionary):
			l["data"] = {}
	var active := str(doc.get("active_level", ""))
	if index_of(doc, active) < 0:
		# the top-level content belongs to the level whose data slot is empty (the active one when it was saved)
		active = ""
		for l: Dictionary in levels:
			if (l["data"] as Dictionary).is_empty():
				active = str(l["id"])
				break
		if active.is_empty():
			active = str(levels[0]["id"])
		doc["active_level"] = active
	(find(doc, active)["data"] as Dictionary).clear()
	# wave 9 (layersedit): layers are per level now — levels saved before share the document's list: every inactive
	# level gets its own copy, then the fixed-layer migration runs on every level (MapLayers.migrate, idempotent)
	if doc.get("layers") is Array:
		for l: Dictionary in levels:
			var data: Dictionary = l["data"]
			if str(l["id"]) != active and not data.is_empty() and not (data.get("layers") is Array):
				data["layers"] = (doc["layers"] as Array).duplicate(true)
	MapLayers.migrate(doc)
	return doc


static func list(doc: Dictionary) -> Array:
	var v: Variant = doc.get("levels")
	return v if v is Array else []


static func count(doc: Dictionary) -> int:
	return maxi(1, list(doc).size())


## More than one level?
static func is_multi(doc: Dictionary) -> bool:
	return list(doc).size() > 1


static func ids(doc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for l in list(doc):
		out.append(str((l as Dictionary).get("id", "")))
	return out


static func active_id(doc: Dictionary) -> String:
	return str(doc.get("active_level", ""))


static func index_of(doc: Dictionary, id: String) -> int:
	var levels := list(doc)
	for i in levels.size():
		if levels[i] is Dictionary and str((levels[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


static func has(doc: Dictionary, id: String) -> bool:
	return index_of(doc, id) >= 0


## Level meta dictionary ({} if unknown).
static func find(doc: Dictionary, id: String) -> Dictionary:
	var i := index_of(doc, id)
	return list(doc)[i] if i >= 0 else {}


static func level_name(doc: Dictionary, id: String) -> String:
	var l := find(doc, id)
	if l.is_empty():
		return ""
	var n := str(l.get("name", ""))
	return n if not n.is_empty() else I18n.t("Level %d##floor") % (index_of(doc, id) + 1)


## "Ground floor · +10 ft" style label (elevation only when not 0).
static func level_label(doc: Dictionary, id: String) -> String:
	var l := find(doc, id)
	if l.is_empty():
		return ""
	var e := Store.f(l.get("elevation", 0.0))
	if is_zero_approx(e):
		return level_name(doc, id)
	var unit := str((data_of(doc, id).get("grid", {}) as Dictionary).get("unit", "ft"))
	return "%s · %s%s %s" % [level_name(doc, id), "+" if e > 0.0 else "−", _num(absf(e)), unit]


static func _num(v: float) -> String:
	return str(int(round(v))) if is_equal_approx(v, round(v)) else "%.1f" % v


## The content dictionary of a level: for the active level a NEW dictionary whose values are the
## top-level arrays / dicts of the document (by reference — mutate them freely); for an inactive level
## its `data` (missing keys filled with defaults).
static func data_of(doc: Dictionary, id: String) -> Dictionary:
	if id == active_id(doc) or (id.is_empty() and not doc.is_empty()):
		var d := {}
		for key in LEVEL_KEYS:
			if not doc.has(key):
				doc[key] = _default(key)
			d[key] = doc[key]
		return d
	var l := find(doc, id)
	if l.is_empty():
		return {}
	if not (l.get("data") is Dictionary):
		l["data"] = {}
	var data: Dictionary = l["data"]
	for key in LEVEL_KEYS:
		if not data.has(key):
			data[key] = _default(key)
		elif data[key] is Dictionary and _default(key) is Dictionary:
			Model.fill(data[key], _default(key))
	return data


static func _default(key: String) -> Variant:
	var m: Variant = _defaults().get(key)
	return m.duplicate(true) if (m is Dictionary or m is Array) else m


static var _defaults_cache: Dictionary = {}


static func _defaults() -> Dictionary:
	if _defaults_cache.is_empty():
		var m := Model.map()
		for key in LEVEL_KEYS:
			_defaults_cache[key] = m.get(key, [])
	return _defaults_cache


## Swap the content: the active level's top-level keys go into its data slot, the target's data becomes the
## top-level content. Pure data, by reference (no copies). Returns false if unknown / already active.
static func switch(doc: Dictionary, id: String) -> bool:
	migrate(doc)
	var cur := active_id(doc)
	if id == cur or not has(doc, id):
		return false
	var cur_l := find(doc, cur)
	var data: Dictionary = {}
	for key in LEVEL_KEYS:
		data[key] = doc.get(key, _default(key))
	cur_l["data"] = data
	var target := data_of(doc, id)
	for key in LEVEL_KEYS:
		doc[key] = target[key]
	find(doc, id)["data"] = {}
	doc["active_level"] = id
	return true


## Empty level content. grid / environment / size alignment come from `from_id` (default: the active level)
## so stairs and the "level below" ghost line up.
static func empty_data(doc: Dictionary, from_id: String = "") -> Dictionary:
	var src := data_of(doc, from_id if not from_id.is_empty() else active_id(doc))
	var d := {}
	for key in LEVEL_KEYS:
		d[key] = _default(key)
	if src.get("grid") is Dictionary:
		d["grid"] = (src["grid"] as Dictionary).duplicate(true)
	if src.get("environment") is Dictionary:
		d["environment"] = (src["environment"] as Dictionary).duplicate(true)
	# wave 9: a new floor starts with the same sub-layer structure (names, frames, flags) as its source level
	if src.get("layers") is Array and not (src["layers"] as Array).is_empty():
		d["layers"] = (src["layers"] as Array).duplicate(true)
	return d


## Add a new empty level. opts: index (position in the list; default above the active level), elevation,
## outdoor, from (level id to copy grid / environment from). Returns the level meta ({} on error).
static func add(doc: Dictionary, name: String = "", opts: Dictionary = {}) -> Dictionary:
	migrate(doc)
	var cur := active_id(doc)
	var idx := int(opts.get("index", index_of(doc, cur) + 1))
	idx = clampi(idx, 0, list(doc).size())
	var l := Model.map_level(name if not name.is_empty() else I18n.t("Level %d##floor") % (list(doc).size() + 1))
	var step := _floor_step(doc)
	var below_l: Dictionary = list(doc)[idx - 1] if idx > 0 else {}
	var above_l: Dictionary = list(doc)[idx] if idx < list(doc).size() else {}
	var elev := 0.0
	if not below_l.is_empty():
		elev = Store.f(below_l.get("elevation", 0.0)) + step
	elif not above_l.is_empty():
		elev = Store.f(above_l.get("elevation", 0.0)) - step
	l["elevation"] = Store.f(opts.get("elevation", elev), elev)
	l["outdoor"] = bool(opts.get("outdoor", Store.f(l["elevation"]) >= 0.0))
	l["data"] = empty_data(doc, str(opts.get("from", cur)))
	(doc["levels"] as Array).insert(idx, l)
	return l


## Typical height of one floor in grid units (10 ft / 3 m).
static func _floor_step(doc: Dictionary) -> float:
	var unit := str((doc.get("grid", {}) as Dictionary).get("unit", "ft")).to_lower()
	return 3.0 if unit in ["m", "meter", "metre", "meters", "metres"] else 10.0


## Deep copy of a level (content with fresh ids, placed above it). Painted terrain / cave files are
## shared until the copy is painted and saved (the editor gives it its own files). PC tokens and the party
## marker are not copied (they exist once per map). Returns the new meta.
static func duplicate_level(doc: Dictionary, id: String, name: String = "") -> Dictionary:
	migrate(doc)
	var src := find(doc, id)
	if src.is_empty():
		return {}
	var l: Dictionary = src.duplicate(true)
	l["id"] = Store.new_id()
	l["name"] = name if not name.is_empty() else I18n.t("%s (copy)") % level_name(doc, id)
	var data: Dictionary = data_of(doc, id).duplicate(true)
	# levels-fix: PC tokens and the party marker exist once per map — a copied floor must not put the same
	# character (or a second party) on two levels (PlayLevels.party_level / party_marker would be ambiguous)
	if data.get("tokens") is Array:
		(data["tokens"] as Array).assign((data["tokens"] as Array).filter(func(t: Variant) -> bool:
			return not (t is Dictionary and str((t as Dictionary).get("kind", "")) in ["pc", "marker"])))
	var id_map := {}
	for kind: String in MapView.ALL_ARRAYS:
		var arr: Variant = data.get(MapView.ALL_ARRAYS[kind])
		if arr is Array:
			for it in arr:
				if it is Dictionary:
					var nid := Store.new_id()
					id_map[str((it as Dictionary).get("id", ""))] = nid
					(it as Dictionary)["id"] = nid
	for e in data.get("map_sounds", []):
		if e is Dictionary:
			(e as Dictionary)["id"] = Store.new_id()
	# layersedit-fix: attachments stay inside the copy (a copied rider rides the copied mount); a child whose parent was
	# not copied (a PC) is detached
	for key2: String in ["tokens", "objects"]:
		for it2 in data.get(key2, []):
			if it2 is Dictionary and MapAttach.is_attached(it2):
				var pid := MapAttach.parent_id(it2)
				if id_map.has(pid) and _has_item(data, str(id_map[pid])):
					(it2 as Dictionary)["attached_to"] = id_map[pid]
				else:
					MapAttach.detach(it2)
	# group ids stay shared inside the copy (rooms keep working), stairs keep their links to other levels
	l["data"] = data
	(doc["levels"] as Array).insert(index_of(doc, id) + 1, l)
	return l


static func _has_item(data: Dictionary, id: String) -> bool:
	for key: String in ["tokens", "objects"]:
		for it in data.get(key, []):
			if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
				return true
	return false


## Remove a level (never the last one). The active level is switched to a neighbour first. Stairs on other
## levels that led there are removed too. Returns false if not possible.
static func remove(doc: Dictionary, id: String) -> bool:
	migrate(doc)
	if not has(doc, id) or list(doc).size() <= 1:
		return false
	if id == active_id(doc):
		var i := index_of(doc, id)
		var other := str((list(doc)[i - 1 if i > 0 else i + 1] as Dictionary)["id"])
		switch(doc, other)
	(doc["levels"] as Array).remove_at(index_of(doc, id))
	for lid in ids(doc):
		var st: Array = data_of(doc, lid)["stairs"]
		st.assign(st.filter(func(s: Variant) -> bool: return s is Dictionary and str((s as Dictionary).get("target_level", "")) != id))
	return true


static func rename(doc: Dictionary, id: String, name: String) -> bool:
	var l := find(doc, id)
	if l.is_empty() or name.strip_edges().is_empty():
		return false
	l["name"] = name.strip_edges()
	return true


## Move a level by delta positions (+1 = one floor up). Returns false if nothing changed.
static func move(doc: Dictionary, id: String, delta: int) -> bool:
	var i := index_of(doc, id)
	if i < 0:
		return false
	var j := clampi(i + delta, 0, list(doc).size() - 1)
	if j == i:
		return false
	var levels: Array = doc["levels"]
	var l: Variant = levels[i]
	levels.remove_at(i)
	levels.insert(j, l)
	return true


## Level directly below / above ("" if none).
static func below(doc: Dictionary, id: String) -> String:
	var i := index_of(doc, id)
	return str((list(doc)[i - 1] as Dictionary)["id"]) if i > 0 else ""


static func above(doc: Dictionary, id: String) -> String:
	var i := index_of(doc, id)
	return str((list(doc)[i + 1] as Dictionary)["id"]) if i >= 0 and i + 1 < list(doc).size() else ""


## +1 if `to` lies above `from`, -1 below, 0 same / unknown.
static func direction(doc: Dictionary, from: String, to: String) -> int:
	var a := index_of(doc, from)
	var b := index_of(doc, to)
	if a < 0 or b < 0 or a == b:
		return 0
	return 1 if b > a else -1

# ================================================================ undo snapshots

## Shared keys that structure edits may change too (resize shifts every level; layer removal).
const SHARED_KEYS: Array[String] = ["name", "size", "frames", "fog"]   # wave 9: layers moved to LEVEL_KEYS


## Deep copy of everything that differs per level + the level list + the shared keys (undo of structure edits).
static func snapshot(doc: Dictionary) -> Dictionary:
	var top := {}
	for key in SHARED_KEYS + LEVEL_KEYS:
		var v: Variant = doc.get(key)
		top[key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	return {"levels": list(doc).duplicate(true), "active": active_id(doc), "top": top}


## Restore a snapshot() in place (the arrays of the document are replaced by fresh copies).
static func restore(doc: Dictionary, snap: Dictionary) -> void:
	doc["levels"] = (snap.get("levels", []) as Array).duplicate(true)
	doc["active_level"] = str(snap.get("active", ""))
	var top: Dictionary = snap.get("top", {})
	for key in SHARED_KEYS:
		if top.has(key):
			var sv: Variant = top[key]
			doc[key] = sv.duplicate(true) if (sv is Dictionary or sv is Array) else sv
	for key in LEVEL_KEYS:
		var v: Variant = top.get(key, _default(key))
		doc[key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	migrate(doc)

# ================================================================ tokens across levels

## Level id of a token ("" if not found anywhere).
static func token_level(doc: Dictionary, token_id: String) -> String:
	for lid in ids(doc):
		for t in data_of(doc, lid).get("tokens", []):
			if t is Dictionary and str((t as Dictionary).get("id", "")) == token_id:
				return lid
	return ""


## Every token of every level: [{level, token}] (token dictionaries by reference).
static func all_tokens(doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if list(doc).is_empty():
		for t in doc.get("tokens", []):
			if t is Dictionary:
				out.append({"level": active_id(doc), "token": t})
		return out
	for lid in ids(doc):
		for t in data_of(doc, lid).get("tokens", []):
			if t is Dictionary:
				out.append({"level": lid, "token": t})
	return out


## Move a token dictionary to another level (data only; MapView.move_token_to_level() also updates the
## nodes). pos = Vector2.INF keeps its position. Returns the token dict ({} if not found / same level).
## layersedit-fix: what is attached to the token goes along (a mount carries its rider, the rider its torch — see
## move_token_family); a token that leaves its parent behind is detached.
static func move_token(doc: Dictionary, token_id: String, to_level: String, pos: Vector2 = Vector2.INF) -> Dictionary:
	return move_token_family(doc, token_id, to_level, pos).get("token", {})


## Move a token AND everything attached to it (MapAttach descendants: tokens, map objects, and runtime scene items
## given in `runtime` — MapView's items of the token's level) to another level (data only). The token is detached when
## it was attached to something (its parent stays). Descendants keep their offsets: after `pos` they follow the token.
## Moved map objects bring their sub-layer / group along (as transfer()); moved runtime items get `level` = to_level.
## Returns {token, tokens: PackedStringArray (descendant token ids), objects: PackedStringArray, runtime:
## PackedStringArray, detached: bool} or {} if not possible.
static func move_token_family(doc: Dictionary, token_id: String, to_level: String, pos: Vector2 = Vector2.INF, runtime: Array = []) -> Dictionary:
	var from := token_level(doc, token_id)
	if from.is_empty() or from == to_level or not has(doc, to_level):
		return {}
	var src_data := data_of(doc, from)
	var target := data_of(doc, to_level)
	var src: Array = src_data["tokens"]
	var src_obj: Array = src_data.get("objects", [])
	var tok: Dictionary = {}
	for t in src:
		if t is Dictionary and str((t as Dictionary).get("id", "")) == token_id:
			tok = t
			break
	if tok.is_empty():
		return {}
	var pool: Array = src.duplicate()
	pool.append_array(src_obj)
	pool.append_array(runtime)
	var out := {"token": tok, "detached": false}
	var ids_t := PackedStringArray()
	var ids_o := PackedStringArray()
	var ids_r := PackedStringArray()
	if MapAttach.is_attached(tok):
		MapAttach.detach(tok)       # it leaves its parent (mount, carrier) behind
		out["detached"] = true
	var fam := MapAttach.descendants(pool, token_id)
	var moving := {token_id: true}
	for c in fam:
		moving[str(c.get("id", ""))] = true
	var fam_tokens: Array = src.filter(func(t: Variant) -> bool: return t is Dictionary and t != tok and moving.has(str((t as Dictionary).get("id", ""))))
	var fam_objects: Array = src_obj.filter(func(o: Variant) -> bool: return o is Dictionary and moving.has(str((o as Dictionary).get("id", ""))))
	src.assign(src.filter(func(t: Variant) -> bool: return not (t is Dictionary and moving.has(str((t as Dictionary).get("id", ""))))))
	if not fam_objects.is_empty():
		src_obj.assign(src_obj.filter(func(o: Variant) -> bool: return not (o is Dictionary and moving.has(str((o as Dictionary).get("id", ""))))))
	if pos != Vector2.INF:
		tok["pos"] = Store.arr(pos)
	(target["tokens"] as Array).append(tok)
	for t2: Dictionary in fam_tokens:
		(target["tokens"] as Array).append(t2)
		ids_t.append(str(t2.get("id", "")))
	if not (target.get("objects") is Array):
		target["objects"] = []
	for o2: Dictionary in fam_objects:
		(target["objects"] as Array).append(o2)
		_transfer_structure(src_data, target, o2, str(o2.get("group", "")))
		ids_o.append(str(o2.get("id", "")))
	for c in fam:
		if runtime.has(c):
			c["level"] = to_level
			ids_r.append(str(c.get("id", "")))
	out["tokens"] = ids_t
	out["objects"] = ids_o
	out["runtime"] = ids_r
	# descendants follow the token's new pose (offsets kept)
	var tpool: Array = (target["tokens"] as Array).duplicate()
	tpool.append_array(target.get("objects", []))
	tpool.append_array(runtime)
	MapAttach.follow(tpool, token_id)
	return out

# ================================================================ stairs

static func stair_kind_label(kind: String) -> String:
	return I18n.t(str((STAIR_KINDS.get(kind, STAIR_KINDS["stairs"]) as Array)[0]))


static func stair_kind_icon(kind: String) -> String:
	return str((STAIR_KINDS.get(kind, STAIR_KINDS["stairs"]) as Array)[1])


## Where a stair leads: {level, pos, stair (partner id or "")}; {} if the target level is gone.
static func stair_target(doc: Dictionary, stair: Dictionary) -> Dictionary:
	var lid := str(stair.get("target_level", ""))
	if not has(doc, lid) or lid == _level_of_stair(doc, str(stair.get("id", ""))):
		return {}
	var link := str(stair.get("link", ""))
	if not link.is_empty():
		for s in data_of(doc, lid).get("stairs", []):
			if s is Dictionary and str((s as Dictionary).get("id", "")) == link:
				return {"level": lid, "pos": Store.v2((s as Dictionary).get("pos")), "stair": link}
	return {"level": lid, "pos": Store.v2(stair.get("target_pos")), "stair": ""}


static func _level_of_stair(doc: Dictionary, stair_id: String) -> String:
	for lid in ids(doc):
		for s in data_of(doc, lid).get("stairs", []):
			if s is Dictionary and str((s as Dictionary).get("id", "")) == stair_id:
				return lid
	return ""


## Stairs of a stair list whose trigger area contains pos (topmost = last first).
static func stairs_at(stairs: Array, pos: Vector2, cell_px: float, extra_px: float = 0.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(stairs.size() - 1, -1, -1):
		var s: Variant = stairs[i]
		if not (s is Dictionary):
			continue
		var r := maxf(0.25, Store.f((s as Dictionary).get("size", 1.0), 1.0)) * cell_px * 0.5 + extra_px
		if Store.v2((s as Dictionary).get("pos")).distance_to(pos) <= r:
			out.append(s)
	return out


## Create a linked pair: stair A on level_a at pos_a and its partner B on level_b at pos_b (data only, both
## appended to their levels). Returns [A, B].
static func add_stair_pair(doc: Dictionary, level_a: String, pos_a: Vector2, level_b: String, pos_b: Vector2, kind: String = "stairs", size: float = 1.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not has(doc, level_a) or not has(doc, level_b) or level_a == level_b:
		return out
	var a := Model.stair(kind)
	var b := Model.stair(kind)
	a["pos"] = Store.arr(pos_a)
	b["pos"] = Store.arr(pos_b)
	a["size"] = size
	b["size"] = size
	a["target_level"] = level_b
	b["target_level"] = level_a
	a["target_pos"] = Store.arr(pos_b)
	b["target_pos"] = Store.arr(pos_a)
	a["link"] = str(b["id"])
	b["link"] = str(a["id"])
	(data_of(doc, level_a)["stairs"] as Array).append(a)
	(data_of(doc, level_b)["stairs"] as Array).append(b)
	out.append(a)
	out.append(b)
	return out

# ================================================================ copy / move items between levels

## Copy (or move) items of the ACTIVE level to another level. entries = [{kind, id}] (MapView.ALL_ARRAYS
## kinds). Copies get fresh ids (group ids are remapped consistently); moved items keep their ids.
## Stairs that would lead to their own level are skipped. Returns the new entries [{kind, id}] on the target.
static func transfer(doc: Dictionary, entries: Array, to_level: String, move_items: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not has(doc, to_level) or to_level == active_id(doc):
		return out
	var target := data_of(doc, to_level)
	var groups := {}
	# layersedit-fix: a moved token / object takes what is attached to it along (a mount its rider, a token its torch)
	if move_items:
		entries = _with_attached(doc, entries)
	var id_map := {}              # old id -> id on the target (copies get new ids)
	var moved: Array[Dictionary] = []
	for e in entries:
		if not (e is Dictionary):
			continue
		var kind := str((e as Dictionary).get("kind", ""))
		if kind == "door":
			kind = "wall"
		var key := str(MapView.ALL_ARRAYS.get(kind, ""))
		if key.is_empty():
			continue
		var src: Array = doc.get(key, [])
		var idx := -1
		for i in src.size():
			if src[i] is Dictionary and str((src[i] as Dictionary).get("id", "")) == str((e as Dictionary).get("id", "")):
				idx = i
				break
		if idx < 0:
			continue
		var item: Dictionary = src[idx]
		if kind == "stair" and str(item.get("target_level", "")) == to_level:
			continue
		var copy: Dictionary = item if move_items else item.duplicate(true)
		if move_items:
			src.remove_at(idx)
		else:
			copy["id"] = Store.new_id()
			var g := str(copy.get("group", ""))
			if not g.is_empty():
				if not groups.has(g):
					groups[g] = Store.new_id()
				copy["group"] = groups[g]
		id_map[str(item.get("id", ""))] = str(copy["id"])
		moved.append(copy)
		if not (target.get(key) is Array):
			target[key] = []
		(target[key] as Array).append(copy)
		_transfer_structure(data_of(doc, active_id(doc)), target, copy, str(item.get("group", "")))
		out.append({"kind": kind, "id": str(copy["id"])})
	# an item whose parent did not come along is detached; copies ride the copy of their parent
	for c in moved:
		if not MapAttach.is_attached(c):
			continue
		var pid := MapAttach.parent_id(c)
		if id_map.has(pid):
			c["attached_to"] = id_map[pid]
		else:
			MapAttach.detach(c)
	# what stayed behind and was attached to a moved item loses its parent
	if move_items:
		var rest: Array = (doc.get("tokens", []) as Array).duplicate()
		rest.append_array(doc.get("objects", []))
		for r in rest:
			if r is Dictionary and id_map.has(MapAttach.parent_id(r)):
				MapAttach.detach(r)
	return out


## Entries plus the attachments (MapAttach descendants among tokens + objects of the active level) of their tokens /
## objects, without duplicates.
static func _with_attached(doc: Dictionary, entries: Array) -> Array:
	var pool: Array = (doc.get("tokens", []) as Array).duplicate()
	pool.append_array(doc.get("objects", []))
	var tokens := {}
	for t in doc.get("tokens", []):
		if t is Dictionary:
			tokens[str((t as Dictionary).get("id", ""))] = true
	var have := {}
	for e in entries:
		if e is Dictionary:
			have[str((e as Dictionary).get("kind", "")) + ":" + str((e as Dictionary).get("id", ""))] = true
	var out: Array = entries.duplicate()
	for e in entries:
		if not (e is Dictionary) or not (str((e as Dictionary).get("kind", "")) in ["token", "object"]):
			continue
		for c in MapAttach.descendants(pool, str((e as Dictionary).get("id", ""))):
			var cid := str(c.get("id", ""))
			var k := "token" if tokens.has(cid) else "object"
			if not have.has(k + ":" + cid):
				have[k + ":" + cid] = true
				out.append({"kind": k, "id": cid})
	return out

## wave 9: layers and groups are per level — a transferred item's sub-layer and named group are created on the
## target level when it has none with that id (same name / flags), so it keeps its place and switches.
## src = the source level's content (data_of(): layers + groups).
static func _transfer_structure(src_data: Dictionary, target: Dictionary, item: Dictionary, src_group: String) -> void:
	var lid := str(item.get("layer", ""))
	if not lid.is_empty() and item.has("layer"):
		if not (target.get("layers") is Array):
			target["layers"] = []
		var tl: Array = target["layers"]
		if MapLayers.find_layer(tl, lid).is_empty():
			var src := MapLayers.find_layer(MapLayers.layers_of(src_data), lid)
			if not src.is_empty():
				tl.append(src.duplicate(true))
	var gid := str(item.get("group", ""))
	var sg := MapLayers.find_group(src_data, src_group)
	if gid.is_empty() or sg.is_empty():
		return
	if not (target.get("groups") is Array):
		target["groups"] = []
	var tg: Array = target["groups"]
	if not tg.any(func(g: Variant) -> bool: return g is Dictionary and str((g as Dictionary).get("id", "")) == gid):
		var ng: Dictionary = sg.duplicate(true)
		ng["id"] = gid
		tg.append(ng)

# ================================================================ files

## Per-level file next to a per-map / per-scene file: the first level ("main") keeps the plain path (so a
## single-level map's fog.png stays valid), every other level gets "<base>.<level id>.png".
static func level_file(path: String, level_id: String) -> String:
	if path.is_empty() or level_id.is_empty() or level_id == FIRST_ID:
		return path
	return path.get_basename() + "." + level_id.validate_filename() + "." + path.get_extension()


## Existing files of `path` for EVERY level, also of levels that no longer exist: the plain path plus every
## "<base>.<anything>.<ext>" next to it (levels-fix: reset / first start / duplicate must not keep or copy the
## explored fog of a level). Absolute paths.
static func level_files(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	if path.is_empty():
		return out
	var dir := path.get_base_dir()
	var stem := path.get_file().get_basename() + "."
	var tail := "." + path.get_extension()
	if FileAccess.file_exists(path):
		out.append(path)
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(stem) and f.ends_with(tail) and f.length() > stem.length() + tail.length():
			out.append(dir.path_join(f))
	return out
