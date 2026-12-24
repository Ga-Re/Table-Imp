class_name MapOverlay
extends RefCounted
## wave 12 (KEY overlay, N1 / N2 / N3): a SCENE builds on top of a map FILE without ever writing it. What the scene
## changed is kept per scene in `<scene_dir>/map_overlay.json`; the scene's map = apply(base, overlay). Pure data,
## static, headless-safe (only `normalize` asks the Library for a wrapped picture's grid, like MapView.set_map does).
##
## FILE (version 1; every key optional, a MISSING file = the scene shows the map file unchanged):
##   version   1
##   base_id   library id of the map file the overlay was made for (another map's overlay is never applied: when the
##             scene's map is switched it is parked in `map_overlays/<base_id>/` and comes back with that map)
##   base_sig  MD5 of the map file at the last overlay save (information: "the map changed since")
##   levels    {level id: {add: {key: [items]}, change: {key: {item id: {field: value | null}}}, remove: {key: [ids]},
##              order: {key: [ids]}}}
##             key = a per-level array of the map doc (MapLevels.LEVEL_KEYS: walls, lights, objects, images, tokens,
##             layers, groups, map_sounds, stairs …). `change` = field patches (null = the scene removed the key);
##             `order` = the scene's full id order of that array, written only when it differs from the natural order
##             (map order of the kept map items, then the scene's own items).
##   sections  {level id: {grid | environment | terrain | cave | level: {field: value | null}}} — per-level dictionaries;
##             `level` = the level's own entry (name, elevation, outdoor …; never its id / data)
##   shared    {key: {field: value | null}} — document-wide dictionaries (fog settings, fixed-layer frames)
##   rasters   {"terrain:<level id>" | "cave:<level id>": file name in the scene folder} — the scene's own painted
##             masks (copied on the first stroke); apply() points the level's terrain / cave `file` at them
##   prep_fog  "prep_fog.png" when the scene has its own initial fog (MapLevels.level_file per level), else absent
##
## RULES (N2): a map item the scene did not touch follows the map file; a field the scene changed wins over the map's;
## changes / removals of items the map file no longer has are dropped (orphans() lists them, the editor says so once).
## N3: levels cannot be added / removed / reordered and the map size cannot change in a scene — diff() never records
## them (`size`, `levels` order, `active_level`, `name`, `version`).
##
##   MapOverlay.normalize(doc) -> doc                 # in place: what every loader does (fill, migrate, wrapped grid)
##   MapOverlay.stamp_ids(doc) -> int                 # missing item ids stamped (the only allowed map file write)
##   MapOverlay.compose(base_raw, scene_dir, map_id) -> {doc, base, overlay, orphans, dir}   # only map_id's overlay
##   MapOverlay.park(scene_dir, map_id) -> {parked, restored}   # another map's overlay moved to map_overlays/<id>/
##   MapOverlay.apply(base, ov, {scene_dir}) -> doc   # NEW document (base untouched)
##   MapOverlay.diff(base, edited, {scene_dir, base_id, base_sig, prep_fog}) -> ov
##   MapOverlay.orphans(base, ov) -> Array            # [{level, key, kind, id, what: "change" | "level"}]
##   MapOverlay.origin(index, level, key, item) -> "map" | "scene" | "changed"
##   MapOverlay.removed(base, edited) -> Array        # map items the scene removed [{level, key, kind, id, item, index}]
##   MapOverlay.native_first                          # the fast comparison (performance package 5): see below

const VERSION := 1
const FILE := "map_overlay.json"
const PREP_FOG := "prep_fog.png"
## Per-level dictionaries (field patches in `sections`).
const SECTION_KEYS: Array[String] = ["grid", "environment", "terrain", "cave"]
## Painted masks that live in a PNG next to the document (`file`).
const RASTER_KEYS: Array[String] = ["terrain", "cave"]
## Document keys a scene never changes (N3) or that are not content.
const SHARED_SKIP: Array[String] = ["levels", "active_level", "size", "version", "name"]
## Item kind of the per-level arrays that are not MapView kinds.
const EXTRA_KINDS := {"map_sounds": "map_sound", "layers": "layer", "groups": "group"}
## Kinds whose items sit on a sub-layer (`layer`), as in the editor (EdOps.LAYER_KINDS).
const LAYER_KINDS: Array[String] = ["image", "object", "drawing", "path", "shape", "water", "roof", "label"]


# ================================================================ files

static func path(scene_dir: String) -> String:
	return "" if scene_dir.is_empty() else scene_dir.path_join(FILE)


## The overlay of a scene folder ({} when there is none or it cannot be read: unreadable()).
static func load_file(scene_dir: String) -> Dictionary:
	var p := path(scene_dir)
	if p.is_empty():
		return {}
	var d: Variant = Store.read_json(p, {})
	return d if d is Dictionary else {}


## The scene folder has an overlay, but the last load_file() could not read it (empty, damaged, no access).
static func unreadable(scene_dir: String) -> bool:
	var p := path(scene_dir)
	return not p.is_empty() and Store.read_failed(p) and FileAccess.file_exists(p)


## Rename an unreadable overlay (it stays beside the new one), so the scene can start without it. Returns success.
static func set_aside(scene_dir: String) -> bool:
	var p := path(scene_dir)
	var to := p + ".unreadable-" + Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	if FileAccess.file_exists(to) or DirAccess.rename_absolute(p, to) != OK:
		return false
	Store.forget_pending(p)
	load_file(scene_dir)   # no file any more: the read error is forgotten
	return true


## Write the overlay (an empty one removes the file). Returns true on success. An overlay that could not be read is never
## replaced or removed (false; see set_aside). retry: a failed write is kept and tried again (Store.write_bytes) – leave
## it off where a failure is reported or taken back.
static func save_file(scene_dir: String, ov: Dictionary, retry: bool = false) -> bool:
	var p := path(scene_dir)
	if p.is_empty() or unreadable(scene_dir):
		return false
	if is_empty(ov):
		Store.forget_pending(p)
		if FileAccess.file_exists(p):
			return DirAccess.remove_absolute(p) == OK
		return true
	Store.ensure_dir(scene_dir)
	return Store.write_json(p, ov, false, retry)


## The map a scene shows: `base_raw` (the map file's document; not changed) normalized, plus the scene's overlay FOR
## THAT MAP. `map_id` = the library id of `base_raw` (the scene's map_id): an overlay made for another map file (the
## scene's map was switched; overlay-fix) is never applied — the parked overlay of `map_id` is used when the scene had
## that map before (overlay_dir). Without map_id the scene folder's overlay is trusted (tests / legacy callers).
## {doc (composed, NEW), base (normalized copy of the map file), overlay, orphans, dir (the folder the overlay and its
## rasters / prep fog come from; "" = none)} — Play and the editor's scene mode compose the same way.
static func compose(base_raw: Dictionary, scene_dir: String, map_id: String = "") -> Dictionary:
	var base := normalize(base_raw.duplicate(true))
	var od := scene_dir if map_id.is_empty() else overlay_dir(scene_dir, map_id)
	var ov := load_file(od)
	var doc := apply(base, ov, {"scene_dir": od})
	return {"doc": doc, "base": base, "overlay": ov, "orphans": orphans(base, ov), "dir": od}

# ================================================================ overlays of other map files (overlay-fix)

## Sub-folder of a scene folder keeping the overlays of map files the scene used before: `map_overlays/<map id>/`
## (map_overlay.json + its rasters + prep fog, the same file names as in the scene folder).
const PARK_DIR := "map_overlays"
## File name stem of the scene's own painted masks (`map_terrain[.<level>].png`, `map_cave[…].png`).
const RASTER_STEM := "map_"


## The map file the scene folder's overlay was made for ("" = no overlay, or an overlay that names none).
static func base_of(scene_dir: String) -> String:
	return str(load_file(scene_dir).get("base_id", ""))


static func park_dir(scene_dir: String, map_id: String) -> String:
	return "" if scene_dir.is_empty() or map_id.is_empty() else scene_dir.path_join(PARK_DIR).path_join(map_id.validate_filename())


## The folder holding the scene's overlay of `map_id`: the scene folder when its overlay was made for that map (or
## names no map: legacy / none), the parked copy when the scene used that map before and now uses another, "" when
## the scene has no overlay for this map (the scene folder's overlay belongs to another map file).
static func overlay_dir(scene_dir: String, map_id: String) -> String:
	if scene_dir.is_empty():
		return ""
	var bid := base_of(scene_dir)
	if map_id.is_empty() or bid == map_id:
		return scene_dir
	var pd := park_dir(scene_dir, map_id)
	if FileAccess.file_exists(path(pd)):
		return pd
	return scene_dir if bid.is_empty() else ""


## Before a scene edits / shows `map_id` with files: an overlay of ANOTHER map file in the scene folder is moved aside
## (`map_overlays/<its map id>/`, an older parked one of that map is replaced), and a parked overlay of `map_id` comes
## back into the scene folder. Returns {parked: the other map's id or "", restored: bool}.
static func park(scene_dir: String, map_id: String) -> Dictionary:
	var out := {"parked": "", "restored": false}
	if scene_dir.is_empty() or map_id.is_empty() or not DirAccess.dir_exists_absolute(scene_dir):
		return out
	var bid := base_of(scene_dir)
	if not bid.is_empty() and bid != map_id:
		var to := park_dir(scene_dir, bid)
		if DirAccess.dir_exists_absolute(to):
			for f in DirAccess.get_files_at(to):
				DirAccess.remove_absolute(to.path_join(f))
		_move_overlay_files(scene_dir, to)
		out["parked"] = bid
	var pd := park_dir(scene_dir, map_id)
	if FileAccess.file_exists(path(pd)) and not FileAccess.file_exists(path(scene_dir)):
		_move_overlay_files(pd, scene_dir)
		DirAccess.remove_absolute(pd)
		DirAccess.remove_absolute(scene_dir.path_join(PARK_DIR))   # only when empty
		out["restored"] = true
	return out


## True for the files an overlay owns in a scene folder (the overlay, scene rasters, prep fog of every level).
static func is_overlay_file(file_name: String) -> bool:
	if file_name == FILE:
		return true
	if file_name.get_extension() != "png":
		return false
	for k: String in RASTER_KEYS:
		if file_name.begins_with(RASTER_STEM + k + "."):
			return true
	return file_name.begins_with(PREP_FOG.get_basename() + ".")


static func _move_overlay_files(from: String, to: String) -> void:
	if not DirAccess.dir_exists_absolute(from):
		return
	Store.ensure_dir(to)
	for f in DirAccess.get_files_at(from):
		if is_overlay_file(f):
			if DirAccess.rename_absolute(from.path_join(f), to.path_join(f)) == OK:
				Store.move_pending(from.path_join(f), to.path_join(f))


## True when the overlay changes nothing (no file needed).
static func is_empty(ov: Dictionary) -> bool:
	for k: String in ["levels", "sections", "shared", "rasters"]:
		if ov.get(k) is Dictionary and not (ov[k] as Dictionary).is_empty():
			return false
	return str(ov.get("prep_fog", "")).is_empty()


## MD5 of a file ("" when missing) — base_sig of a map file.
static func file_sig(file: String) -> String:
	return FileAccess.get_md5(file) if not file.is_empty() and FileAccess.file_exists(file) else ""

# ================================================================ base preparation

## What every loader does to a map document (in place): Model.fill, MapProps.migrate (image / map sound defaults),
## MapLevels.migrate (levels, MapLayers frames), a wrapped picture's grid through its crossing. Base and composed
## documents go through the same steps, so filled defaults never look like scene changes. Returns doc.
static func normalize(doc: Dictionary) -> Dictionary:
	Model.fill(doc, Model.map())
	MapProps.migrate(doc)
	MapLevels.migrate(doc)
	var imgs: Variant = doc.get("images", [])
	if imgs is Array and (imgs as Array).size() == 1 and (imgs as Array)[0] is Dictionary:
		var wid := str(((imgs as Array)[0] as Dictionary).get("asset_id", ""))
		if not wid.is_empty():
			var lib: Node = _library()
			if lib != null:
				MapProps.align_wrapped_grid(doc, lib.call("get_item", wid))
	for lid in MapLevels.ids(doc):
		MapLevels.data_of(doc, lid)   # missing per-level keys of inactive levels get their defaults (both sides alike)
	return doc


static func _arr(v: Variant) -> Array:
	return v if v is Array else []


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _library() -> Node:
	var ml := Engine.get_main_loop()
	return (ml as SceneTree).root.get_node_or_null("Library") if ml is SceneTree else null


## Items without an id (pictures of very old maps, map sounds before wave 7) cannot be referred to by a scene: stamp
## one (in place, every level). Returns the number of stamped items — the caller saves the map file ONCE then (the
## only write of a map file the scene editor does).
static func stamp_ids(doc: Dictionary) -> int:
	var n := 0
	var holders: Array = [doc]
	for l: Variant in _arr(doc.get("levels")):
		if l is Dictionary and (l as Dictionary).get("data") is Dictionary:
			holders.append((l as Dictionary)["data"])
	for h: Dictionary in holders:
		for key in _array_keys():
			var a: Variant = h.get(key)
			if not (a is Array):
				continue
			for it: Variant in a:
				if it is Dictionary and str((it as Dictionary).get("id", "")).is_empty():
					(it as Dictionary)["id"] = Store.new_id()
					n += 1
	return n


## Per-level array keys (every LEVEL_KEY that is not a section).
static func _array_keys() -> Array[String]:
	var out: Array[String] = []
	for k in MapLevels.LEVEL_KEYS:
		if not SECTION_KEYS.has(k):
			out.append(k)
	return out


## Item kind of a per-level array key (MapView kinds; map_sound / layer / group for the others).
static func kind_of(key: String) -> String:
	if EXTRA_KINDS.has(key):
		return str(EXTRA_KINDS[key])
	for k: String in MapView.ALL_ARRAYS:
		if str(MapView.ALL_ARRAYS[k]) == key:
			return k
	return key


static func key_of(kind: String) -> String:
	if MapView.ALL_ARRAYS.has(kind):
		return str(MapView.ALL_ARRAYS[kind])
	for k: String in EXTRA_KINDS:
		if str(EXTRA_KINDS[k]) == kind:
			return k
	return ""

# ================================================================ apply

## The scene's map: a NEW document = base (deep copy) + overlay. opts.scene_dir resolves the scene's own painted masks.
## Changes of items / levels the base no longer has are skipped (orphans()). Links to items that are gone are cut, items
## on a missing sub-layer go to their kind's default sub-layer, references to a missing group are cleared.
static func apply(base: Dictionary, ov: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var doc := base.duplicate(true)
	if ov.is_empty():
		return doc
	var scene_dir := str(opts.get("scene_dir", ""))
	var lv_all: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	var sec_all: Dictionary = ov.get("sections", {}) if ov.get("sections") is Dictionary else {}
	var touched := {}
	for lid: String in lv_all:
		if not MapLevels.has(doc, lid) or not (lv_all[lid] is Dictionary):
			continue
		_apply_level(MapLevels.data_of(doc, lid), lv_all[lid])
		touched[lid] = true
	for lid: String in sec_all:
		if not MapLevels.has(doc, lid) or not (sec_all[lid] is Dictionary):
			continue
		var data := MapLevels.data_of(doc, lid)
		var secs: Dictionary = sec_all[lid]
		for key: String in secs:
			if not (secs[key] is Dictionary):
				continue
			if key == "level":
				var patch: Dictionary = (secs[key] as Dictionary).duplicate(true)
				patch.erase("id")
				patch.erase("data")
				_patch(MapLevels.find(doc, lid), patch)
			elif SECTION_KEYS.has(key) and data.get(key) is Dictionary:
				_patch(data[key], secs[key])
	var rasters: Dictionary = ov.get("rasters", {}) if ov.get("rasters") is Dictionary else {}
	if not scene_dir.is_empty():
		for rk: String in rasters:
			var parts := rk.split(":", true, 1)
			if parts.size() != 2 or not RASTER_KEYS.has(parts[0]) or not MapLevels.has(doc, parts[1]):
				continue
			var f := scene_dir.path_join(str(rasters[rk]).get_file())
			if not FileAccess.file_exists(f):
				continue   # the scene's copy is gone: the map's own mask shows again
			var st: Variant = MapLevels.data_of(doc, parts[1]).get(parts[0])
			if st is Dictionary:
				(st as Dictionary)["file"] = MapMaskLayer.relative_path(f)
	var shared: Dictionary = ov.get("shared", {}) if ov.get("shared") is Dictionary else {}
	for key: String in shared:
		if SHARED_SKIP.has(key) or MapLevels.LEVEL_KEYS.has(key) or not (shared[key] is Dictionary):
			continue
		if not (doc.get(key) is Dictionary):
			doc[key] = {}
		_patch(doc[key], shared[key])
	for lid: String in touched:
		repair_links(MapLevels.data_of(doc, lid))
	return doc


static func _apply_level(data: Dictionary, lv: Dictionary) -> void:
	var change: Dictionary = lv.get("change", {}) if lv.get("change") is Dictionary else {}
	var remove: Dictionary = lv.get("remove", {}) if lv.get("remove") is Dictionary else {}
	var add: Dictionary = lv.get("add", {}) if lv.get("add") is Dictionary else {}
	var order: Dictionary = lv.get("order", {}) if lv.get("order") is Dictionary else {}
	var keys := {}
	for d: Dictionary in [change, remove, add, order]:
		for k: String in d:
			keys[k] = true
	for key: String in keys:
		if SECTION_KEYS.has(key):
			continue
		if not (data.get(key) is Array):
			data[key] = []
		var a: Array = data[key]
		var patches: Dictionary = change.get(key, {}) if change.get(key) is Dictionary else {}
		if not patches.is_empty():
			for it: Variant in a:
				if it is Dictionary and patches.has(str((it as Dictionary).get("id", ""))):
					var p: Variant = patches[str((it as Dictionary)["id"])]
					if p is Dictionary:
						_patch(it, p)
		var gone := {}
		for rid: Variant in _arr(remove.get(key)):
			gone[str(rid)] = true
		if not gone.is_empty():
			var kept: Array = a.filter(func(it: Variant) -> bool: return not (it is Dictionary and gone.has(str((it as Dictionary).get("id", "")))))
			a.assign(kept)
		var adds: Array = add.get(key, []) if add.get(key) is Array else []
		if not adds.is_empty():
			var idx := _index_of_ids(a)
			for it: Variant in adds:
				if not (it is Dictionary):
					continue
				var nid := str((it as Dictionary).get("id", ""))
				if idx.has(nid):
					# an id the map file got in the meantime (practically never): the scene's item wins
					var cur: Dictionary = a[int(idx[nid])]
					cur.clear()
					cur.merge((it as Dictionary).duplicate(true))
				else:
					a.append((it as Dictionary).duplicate(true))
					idx[nid] = a.size() - 1
		var ord: Variant = order.get(key)
		if ord is Array and not (ord as Array).is_empty():
			_reorder(a, ord)


## Put the items named in `ord` into the slots those items occupy, in the order of `ord`. Items the order does not
## name (new map items) keep their slots.
static func _reorder(a: Array, ord: Array) -> void:
	var rank := {}
	for i in ord.size():
		rank[str(ord[i])] = i
	var slots: Array[int] = []
	var named: Array = []
	for i in a.size():
		if a[i] is Dictionary and rank.has(str((a[i] as Dictionary).get("id", ""))):
			slots.append(i)
			named.append(a[i])
	named.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(rank[str(x["id"])]) < int(rank[str(y["id"])]))
	for i in slots.size():
		a[slots[i]] = named[i]


static func _index_of_ids(a: Array) -> Dictionary:
	var idx := {}
	for i in a.size():
		if a[i] is Dictionary:
			idx[str((a[i] as Dictionary).get("id", ""))] = i
	return idx


## Field patch in place: value = set (deep copy), null = erase.
static func _patch(target: Dictionary, patch: Dictionary) -> void:
	for k: String in patch:
		var v: Variant = patch[k]
		if v == null:
			target.erase(k)
		else:
			target[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v


## One level's content after composing (in place): links to items that are gone are cut (and rings), items on a
## sub-layer the level no longer has go to the default one of their kind, references to missing groups are cleared.
## Returns the number of repairs.
static func repair_links(data: Dictionary) -> int:
	var n := 0
	var pool: Array = []
	for key: String in ["tokens", "objects"]:
		if data.get(key) is Array:
			pool.append_array(data[key])
	var ids := {}
	for it: Variant in pool:
		if it is Dictionary:
			ids[str((it as Dictionary).get("id", ""))] = true
	for it: Variant in pool:
		if it is Dictionary and MapAttach.is_attached(it) and not ids.has(MapAttach.parent_id(it)):
			MapAttach.detach(it)
			n += 1
	n += MapAttach.sanitize(pool)
	var layers: Array = data.get("layers", []) if data.get("layers") is Array else []
	var lids := {}
	for l: Variant in layers:
		if l is Dictionary:
			lids[str((l as Dictionary).get("id", ""))] = true
	var gids := {}
	for g: Variant in _arr(data.get("groups")):
		if g is Dictionary:
			gids[str((g as Dictionary).get("id", ""))] = true
	for kind: String in MapView.ALL_ARRAYS:
		var a: Variant = data.get(str(MapView.ALL_ARRAYS[kind]))
		if not (a is Array):
			continue
		for it: Variant in a:
			if not (it is Dictionary):
				continue
			var d: Dictionary = it
			if not layers.is_empty() and d.has("layer") and kind in LAYER_KINDS and not lids.has(str(d.get("layer", ""))):
				var nl := MapLayers.layer_for_kind(layers, kind)
				if not nl.is_empty():
					d["layer"] = nl
					n += 1
			var gid := str(d.get("group", ""))
			if not gid.is_empty() and not gids.has(gid):
				d["group"] = ""
				n += 1
	return n

# ================================================================ diff

## The overlay that turns `base` into `edited` (both normalized documents; neither is changed except that missing
## per-level keys get their defaults). opts: scene_dir (painted masks inside it become `rasters`), base_id, base_sig,
## prep_fog (file name of the scene's initial fog, "" = none). Switching the active level is not a change.
static func diff(base: Dictionary, edited: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var ov := {"version": VERSION}
	if not str(opts.get("base_id", "")).is_empty():
		ov["base_id"] = str(opts["base_id"])
	if not str(opts.get("base_sig", "")).is_empty():
		ov["base_sig"] = str(opts["base_sig"])
	var scene_dir := str(opts.get("scene_dir", ""))
	var levels := {}
	var sections := {}
	var rasters := {}
	for lid in MapLevels.ids(edited):
		if not MapLevels.has(base, lid):
			continue   # N3: a scene never adds levels
		var bd := MapLevels.data_of(base, lid)
		var edd := MapLevels.data_of(edited, lid)
		var lv := {}
		for key in _array_keys():
			var ad := _array_diff(bd.get(key, []) if bd.get(key) is Array else [], edd.get(key, []) if edd.get(key) is Array else [])
			for part: String in ad:
				(lv.get_or_add(part, {}) as Dictionary)[key] = ad[part]
		if not lv.is_empty():
			levels[lid] = lv
		var secs := {}
		for key in SECTION_KEYS:
			var b: Dictionary = bd.get(key, {}) if bd.get(key) is Dictionary else {}
			var e: Dictionary = edd.get(key, {}) if edd.get(key) is Dictionary else {}
			var p := dict_patch(b, e)
			if RASTER_KEYS.has(key) and p.has("file") and not scene_dir.is_empty():
				var full := MapMaskLayer.resolve_path(str(e.get("file", "")))
				if full.begins_with(scene_dir.trim_suffix("/") + "/"):
					rasters["%s:%s" % [key, lid]] = full.get_file()
					p.erase("file")
			if not p.is_empty():
				secs[key] = p
		var lb := MapLevels.find(base, lid).duplicate()
		var le := MapLevels.find(edited, lid).duplicate()
		for k: String in ["id", "data"]:
			lb.erase(k)
			le.erase(k)
		var lp := dict_patch(lb, le)
		if not lp.is_empty():
			secs["level"] = lp
		if not secs.is_empty():
			sections[lid] = secs
	var shared := {}
	for key: String in edited:
		if SHARED_SKIP.has(key) or MapLevels.LEVEL_KEYS.has(key) or not (edited[key] is Dictionary):
			continue
		var sp := dict_patch(base.get(key, {}) if base.get(key) is Dictionary else {}, edited[key])
		if not sp.is_empty():
			shared[key] = sp
	if not levels.is_empty():
		ov["levels"] = levels
	if not sections.is_empty():
		ov["sections"] = sections
	if not shared.is_empty():
		ov["shared"] = shared
	if not rasters.is_empty():
		ov["rasters"] = rasters
	if not str(opts.get("prep_fog", "")).is_empty():
		ov["prep_fog"] = str(opts["prep_fog"])
	return ov


## {add?: [items], change?: {id: patch}, remove?: [ids], order?: [ids]} of one array (only the non-empty parts).
static func _array_diff(b: Array, e: Array) -> Dictionary:
	var out := {}
	var bidx := {}
	for it: Variant in b:
		if it is Dictionary:
			bidx[str((it as Dictionary).get("id", ""))] = it
	var eids := {}
	var adds: Array = []
	var change := {}
	var e_order: Array = []
	for it: Variant in e:
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var id := str(d.get("id", ""))
		if id.is_empty():
			id = Store.new_id()
			d["id"] = id
		eids[id] = true
		e_order.append(id)
		if bidx.has(id):
			var p := dict_patch(bidx[id], d)
			p.erase("id")
			if not p.is_empty():
				change[id] = p
		else:
			adds.append(d.duplicate(true))
	var remove: Array = []
	var natural: Array = []
	for it: Variant in b:
		if it is Dictionary:
			var id := str((it as Dictionary).get("id", ""))
			if eids.has(id):
				natural.append(id)
			elif not id.is_empty():
				remove.append(id)
	for it: Dictionary in adds:
		natural.append(str(it["id"]))
	if not adds.is_empty():
		out["add"] = adds
	if not change.is_empty():
		out["change"] = change
	if not remove.is_empty():
		out["remove"] = remove
	if natural != e_order:
		out["order"] = e_order
	return out


## Performance package 5: almost every item of a scene's document is an untouched deep copy of its map item (compose()
## copies the base, apply() copies it again), and comparing all of them field by field in script took 50 ms on a map with
## 4000 objects, at every save. So the engine's own deep comparison is asked first: it is exact and strict about types
## (1 is not 1.0, NaN is not NaN), which means whatever it calls equal is also equal for same() and needs no patch. What
## it does not call equal goes through the plain comparison as before, so the result is the same in every case.
## false = the plain comparison alone: the reference the tests compare the fast one with (tests/overlay_fast_test.gd).
static var native_first := true


## Field patch from b to e: changed / new fields (deep copies), null for fields e no longer has.
static func dict_patch(b: Dictionary, e: Dictionary) -> Dictionary:
	if native_first and b == e:
		return {}
	var p := {}
	for k: Variant in e:
		if not b.has(k) or not same(b[k], e[k]):
			var v: Variant = e[k]
			p[str(k)] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	for k: Variant in b:
		if not e.has(k):
			p[str(k)] = null
	return p


## Deep equality for JSON-like values: numbers compared approximately (JSON turns ints into floats), arrays /
## dictionaries element-wise, null only equals null.
static func same(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	if ta == TYPE_NIL or tb == TYPE_NIL:
		return ta == tb
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		return is_equal_approx(float(a), float(b))
	if a is Array and b is Array:
		var aa: Array = a
		var bb: Array = b
		if aa.size() != bb.size():
			return false
		for i in aa.size():
			if not same(aa[i], bb[i]):
				return false
		return true
	if a is Dictionary and b is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not same(da[k], db[k]):
				return false
		return true
	if (ta == TYPE_STRING or ta == TYPE_STRING_NAME) and (tb == TYPE_STRING or tb == TYPE_STRING_NAME):
		return str(a) == str(b)
	if ta != tb:
		return false
	return a == b


## Two documents show the same content on every level (per-level content, level entries, shared dictionaries).
## The active level does not matter. Used by tests and by the editor's "is there anything to save" check.
static func same_content(a: Dictionary, b: Dictionary) -> bool:
	if MapLevels.ids(a) != MapLevels.ids(b):
		return false
	return is_empty(diff(a, b))

# ================================================================ inspection

## Scene changes the base cannot take any more: items the map file no longer has (what "change") and levels it no
## longer has (what "level"). Removals of items that are gone anyway are not listed (nothing is lost).
static func orphans(base: Dictionary, ov: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lv_all: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	for lid: String in lv_all:
		if not (lv_all[lid] is Dictionary):
			continue
		var lv: Dictionary = lv_all[lid]
		if not MapLevels.has(base, lid):
			out.append({"level": lid, "key": "", "kind": "", "id": "", "what": "level", "count": count_level(lv)})
			continue
		var data := MapLevels.data_of(base, lid)
		var change: Dictionary = lv.get("change", {}) if lv.get("change") is Dictionary else {}
		for key: String in change:
			var idx := _index_of_ids(data.get(key, []) if data.get(key) is Array else [])
			for id: String in _dict(change[key]):
				if not idx.has(id):
					out.append({"level": lid, "key": key, "kind": kind_of(key), "id": id, "what": "change"})
	for sk: String in ["sections", "rasters"]:
		var d: Dictionary = ov.get(sk, {}) if ov.get(sk) is Dictionary else {}
		for k: String in d:
			var lid := k.split(":", true, 1)[1] if sk == "rasters" and k.contains(":") else k
			if not MapLevels.has(base, lid) and not out.any(func(o: Dictionary) -> bool: return str(o["level"]) == lid and str(o["what"]) == "level"):
				out.append({"level": lid, "key": "", "kind": "", "id": "", "what": "level", "count": 1})
	return out


## Number of item changes of one level entry (adds + changes + removals).
static func count_level(lv: Dictionary) -> int:
	var n := 0
	for part: String in ["add", "remove"]:
		var d: Variant = lv.get(part)
		if d is Dictionary:
			for k: String in d:
				n += (d[k] as Array).size() if d[k] is Array else 0
	var c: Variant = lv.get("change")
	if c is Dictionary:
		for k: String in c:
			n += (c[k] as Dictionary).size() if c[k] is Dictionary else 0
	return n


## {added, changed, removed, sections, rasters} of an overlay (summaries in the UI).
static func counts(ov: Dictionary) -> Dictionary:
	var out := {"added": 0, "changed": 0, "removed": 0, "sections": 0, "rasters": 0}
	var lv_all: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	for lid: String in lv_all:
		var lv: Dictionary = lv_all[lid] if lv_all[lid] is Dictionary else {}
		for part: Array in [["add", "added"], ["remove", "removed"]]:
			var d: Variant = lv.get(part[0])
			if d is Dictionary:
				for k: String in d:
					out[part[1]] = int(out[part[1]]) + ((d[k] as Array).size() if d[k] is Array else 0)
		var c: Variant = lv.get("change")
		if c is Dictionary:
			for k: String in c:
				out["changed"] = int(out["changed"]) + ((c[k] as Dictionary).size() if c[k] is Dictionary else 0)
	for sk: String in ["sections", "shared"]:
		var d: Variant = ov.get(sk)
		if d is Dictionary:
			for k: String in d:
				out["sections"] = int(out["sections"]) + ((d[k] as Dictionary).size() if sk == "sections" and d[k] is Dictionary else 1)
	if ov.get("rasters") is Dictionary:
		out["rasters"] = (ov["rasters"] as Dictionary).size()
	return out


## {level id: {key: {item id: item}}} of a (normalized) document — the base items for origin().
static func index(doc: Dictionary) -> Dictionary:
	var out := {}
	for lid in MapLevels.ids(doc):
		var data := MapLevels.data_of(doc, lid)
		var per := {}
		for key in _array_keys():
			var m := {}
			for it: Variant in _arr(data.get(key)):
				if it is Dictionary:
					m[str((it as Dictionary).get("id", ""))] = it
			per[key] = m
		out[lid] = per
	return out


## Where an item of the scene's map comes from: "scene" (added in the scene), "changed" (a map item the scene changed),
## "map" (the map file's item, untouched). `idx` = index(base).
static func origin(idx: Dictionary, level: String, key: String, item: Dictionary) -> String:
	var b: Variant = ((idx.get(level, {}) as Dictionary).get(key, {}) as Dictionary).get(str(item.get("id", "")))
	if not (b is Dictionary):
		return "scene"
	return "map" if (native_first and (b as Dictionary) == item) or same(b, item) else "changed"


## The base item of a map item ({} = the scene added it).
static func base_item(idx: Dictionary, level: String, key: String, id: String) -> Dictionary:
	var b: Variant = ((idx.get(level, {}) as Dictionary).get(key, {}) as Dictionary).get(id)
	return b if b is Dictionary else {}


## Map items the scene removed: [{level, key, kind, id, item (the base item), index (in the base array)}], levels in
## map order, items in array order.
static func removed(base: Dictionary, edited: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for lid in MapLevels.ids(base):
		if not MapLevels.has(edited, lid):
			continue
		var bd := MapLevels.data_of(base, lid)
		var edd := MapLevels.data_of(edited, lid)
		for key in _array_keys():
			var eidx := _index_of_ids(edd.get(key, []) if edd.get(key) is Array else [])
			var ba: Array = bd.get(key, []) if bd.get(key) is Array else []
			for i in ba.size():
				if ba[i] is Dictionary and not eidx.has(str((ba[i] as Dictionary).get("id", ""))):
					out.append({"level": lid, "key": key, "kind": kind_of(key), "id": str((ba[i] as Dictionary).get("id", "")), "item": ba[i], "index": i})
	return out


## Index in `cur` (the scene's array) where a removed map item goes back: right after the nearest map item that comes
## before it in the map's order and is still there (0 when none).
static func restore_index(base_arr: Array, cur: Array, id: String) -> int:
	var cidx := _index_of_ids(cur)
	var pos := -1
	for i in base_arr.size():
		if base_arr[i] is Dictionary and str((base_arr[i] as Dictionary).get("id", "")) == id:
			pos = i
			break
	for j in range(pos - 1, -1, -1):
		if base_arr[j] is Dictionary:
			var pid := str((base_arr[j] as Dictionary).get("id", ""))
			if cidx.has(pid):
				return int(cidx[pid]) + 1
	return 0
