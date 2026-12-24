class_name MapPrep
extends RefCounted
## "Prepare map": what the GM prepared ON a library picture (image / video) before it becomes a map — zones (a mask) and
## walls, doors, windows and open passages. Static, headless-safe; load_* / add_to only read, save() / clear() write the
## library item. Main thread.
##
## FILES beside the picture's entry (the picture itself is never changed; delete / duplicate / packages take them along):
##   Library.doc_path(id)                               the record (JSON)
##   Library.doc_path(id).get_basename() + ".zones.png" the zone mask, RGB8: R = kind (0 … 5), G = 255 where unsure, B = 0
## RECORD {"v": 1, "rev": n, "mask": [w, h] or [],
##   "walls": [{"id", "points": [[x, y] …] ORIGINAL picture px (meta.w × meta.h), "closed", "preset", "door_state",
##              "auto": bool (made from the zones), "from": [[[x, y] …] …] (only a generated wall the GM changed: the
##              border lines it came from, so that "create again" does not put them beside it — ZoneOps.regenerate)}],
##   "passages": [{"id", "a": [x, y], "b": [x, y]}],   an open passage = a gap in the walls; makes no wall in a map
##   "ground": {"base": key, "table": [{"id": number, "key", …}], "mask": [w, h] or []}}   only when grounds are set
## Only these keys are kept (normalized()).
## GROUND (what figures walk on, GroundKinds) is independent of the zones: `base` = the whole picture, exceptions in a mask
##   of its own, <record>.ground.png (same size and format as the zones: R = number of the table, 0 = the base; G = 255
##   unsure = does not count yet). In memory: {"base", "table", "mask": Image or null} (load_ground, save(…, ground)).
##   Only grounds → has_record(), but not has_prep(): no badge, no filter, not "prepared".
## DRAFT  App.ws("library", "prep_drafts")/<id>.json + .zones.png: open work of the "Prepare map" window when the app was
##   quit (save_draft); the window takes it up again. Never used for maps.
## ITEM META: meta.prep = {"rev", "walls", "doors", "windows", "zones": 0|1, "unsure": areas, "ground": 1 (grounds are set),
## "only_ground": true (nothing else is)}, meta.prepared = 1 unless only_ground (the library filter has:["prepared"]). Nothing in it → no prep, no files, no keys.
##
## MAPS: add_to() puts the walls into a document made from the picture, with the picture's FINAL pose. The wall ids come
## from the record and never change: door states are saved by wall id (state.json), and a picture scene is wrapped again
## at every load. Every wall made here carries "prep": "<picture id>:<fingerprint>" — while the fingerprint still fits,
## nobody edited the wall, so LibPrepUpdate may replace it; an edited wall belongs to the map. The picture in the map keeps
## the ids it brought along ("prep_seen"): one of them that is missing was deleted by the GM and is not offered again.
##
## HOLDS (LibAlignUpdate): a held picture scene keeps the walls it had. hold_of() puts them into the hold itself
## (inline_of: meta.prep.inline), because the files only know the newest state. walls_of(item) reads inline walls first.

const UNSET := 0
const OUTSIDE := 1
const INTERIOR := 2
const ROCK := 3
const COVERED := 4
const BREAKTHROUGH := 5

## Tints of the kinds (also told apart by lightness; always shown with their label).
const TINT_UNSET := Color("#8a8f98")
const TINT_OUTSIDE := Color("#8fd16a")
const TINT_INTERIOR := Color("#f4d58d")
const TINT_ROCK := Color("#4f4a63")
const TINT_COVERED := Color("#3f8fc4")
const TINT_BREAKTHROUGH := Color("#e0673c")

## Index = kind. label = English source, translate at display.
const KINDS: Array[Dictionary] = [
	{"kind": UNSET, "key": "unset", "label": "Not set", "icon": "square", "tint": TINT_UNSET},
	{"kind": OUTSIDE, "key": "outside", "label": "Outside", "icon": "trees", "tint": TINT_OUTSIDE},
	{"kind": INTERIOR, "key": "interior", "label": "Interior", "icon": "house", "tint": TINT_INTERIOR},
	{"kind": ROCK, "key": "rock", "label": "Rock", "icon": "mountain", "tint": TINT_ROCK},
	{"kind": COVERED, "key": "covered", "label": "Covered", "icon": "tent", "tint": TINT_COVERED},
	{"kind": BREAKTHROUGH, "key": "breakthrough", "label": "Breakthrough", "icon": "hammer", "tint": TINT_BREAKTHROUGH},
]

const VERSION := 1
const PRESETS: Array[String] = ["solid", "window", "door", "secret", "terrain", "invisible", "ethereal"]
## Long side of the mask at most.
const MASK_MAX := 1024
const MASK_EXT := ".zones.png"
const GROUND_EXT := ".ground.png"
## Limits (foreign packages, broken files): what goes beyond is left out.
const MAX_WALLS := 6000
const MAX_POINTS := 100000
const MAX_PASSAGES := 2000
const MAX_JSON_BYTES := 8 * 1024 * 1024
const MAX_MASK_BYTES := 8 * 1024 * 1024

static var _cache: Dictionary = {}   # item id -> {"path", "rec"} (records as read; never handed out, see load_record)

# ================================================================ read

## Original size of a library picture (px; ZERO = unknown).
static func orig_size(item: Dictionary) -> Vector2:
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	return Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))


## Size of the zone mask for a picture of `orig` px.
static func mask_size(orig: Vector2) -> Vector2i:
	var long := maxf(orig.x, orig.y)
	if long <= 0.0:
		return Vector2i.ZERO
	var k := minf(1.0, float(MASK_MAX) / long)
	return Vector2i(maxi(1, roundi(orig.x * k)), maxi(1, roundi(orig.y * k)))


static func mask_path(id: String) -> String:
	var p := Library.doc_path(id)
	return "" if p.is_empty() else p.get_basename() + MASK_EXT


static func ground_path(id: String) -> String:
	var p := Library.doc_path(id)
	return "" if p.is_empty() else p.get_basename() + GROUND_EXT


static func _is_picture(item: Dictionary) -> bool:
	return str(item.get("kind", "")) in ["image", "video"]


static func _meta_prep(item: Dictionary) -> Dictionary:
	var meta: Variant = item.get("meta", {})
	if not (meta is Dictionary):
		return {}
	var p: Variant = (meta as Dictionary).get("prep")
	return p if p is Dictionary else {}


## Does the entry carry files of a preparation — whatever kind it has now (a picture may become a handout and back)?
static func has_files(item: Dictionary) -> bool:
	return _is_picture(item) or not _meta_prep(item).is_empty()


## Did the GM prepare this picture (zones, walls, openings)? Grounds alone do not count.
static func has_prep(item: Dictionary) -> bool:
	return _is_picture(item) and not _meta_prep(item).is_empty() and _meta_prep(item).get("only_ground", false) != true


## Is anything kept for this picture: zones, walls, openings or grounds?
static func has_record(item: Dictionary) -> bool:
	return _is_picture(item) and not _meta_prep(item).is_empty()


## Are grounds set on this picture?
static func has_ground(item: Dictionary) -> bool:
	return _is_picture(item) and Store.i(_meta_prep(item).get("ground", 0)) > 0


## The record of picture `id` ({} = none); a deep copy.
static func load_record(id: String) -> Dictionary:
	return _peek(id).duplicate(true)


## The cached record (read only).
static func _peek(id: String) -> Dictionary:
	var item := Library.get_item(id)
	if not _is_picture(item):
		return {}
	var path := Library.doc_path(id)
	var c: Dictionary = _cache.get(id, {})
	if str(c.get("path", "")) == path:
		return c["rec"]
	var rec := {}
	if FileAccess.file_exists(path):
		var raw: Variant = Store.read_json(path, {})
		if raw is Dictionary and not (raw as Dictionary).is_empty():
			rec = normalized(raw, orig_size(item))
	_cache[id] = {"path": path, "rec": rec}
	return rec


## Library: the entry changed / is gone (every save) — read the files again. "" = all (another workspace).
static func forget(id: String = "") -> void:
	GroundMap.forget(id)
	if id.is_empty():
		_cache.clear()
	else:
		_cache.erase(id)


## The zone mask of picture `id` (RGB8; null = none). A damaged record does not take the mask with it: then the mask must
## have the size that belongs to the picture.
static func load_mask(id: String) -> Image:
	var rec := _peek(id)
	var size := Vector2i.ZERO
	if not rec.is_empty() and not (rec["mask"] as Array).is_empty():
		size = Vector2i(int(rec["mask"][0]), int(rec["mask"][1]))
	elif rec.is_empty() and _record_damaged(id):
		size = mask_size(orig_size(Library.get_item(id)))
	var path := mask_path(id)
	if size == Vector2i.ZERO or not FileAccess.file_exists(path):
		return null
	return mask_from_png(FileAccess.get_file_as_bytes(path), size)


## The grounds of picture `id`: {"base": key, "table": […], "mask": Image or null}; {} = none. Copies.
static func load_ground(id: String) -> Dictionary:
	var rec := _peek(id)
	if not (rec.get("ground") is Dictionary):
		return {}
	var g: Dictionary = (rec["ground"] as Dictionary).duplicate(true)
	var size: Array = g["mask"]
	g["mask"] = null
	if not size.is_empty() and FileAccess.file_exists(ground_path(id)):
		g["mask"] = mask_from_png(FileAccess.get_file_as_bytes(ground_path(id)), Vector2i(int(size[0]), int(size[1])), GroundKinds.TABLE_MAX)
	return g


## The painted grounds are there but cannot be read (the base ground still counts) – or the whole record, which names them.
static func ground_damaged(id: String) -> bool:
	var rec := _peek(id)
	if rec.is_empty():
		return _record_damaged(id) and (has_ground(Library.get_item(id)) or FileAccess.file_exists(ground_path(id)))
	return rec.get("ground") is Dictionary and not (rec["ground"]["mask"] as Array).is_empty() and load_ground(id)["mask"] == null


static func _record_damaged(id: String) -> bool:
	var path := Library.doc_path(id)
	return not path.is_empty() and FileAccess.file_exists(path) and Store.read_failed(path)


## What of the earlier preparation cannot be read: "" | "walls" (the record: walls and openings) | "zones" (the mask) | "all".
static func damaged(id: String) -> String:
	var rec := _peek(id)
	var walls := rec.is_empty() and _record_damaged(id)
	var expects: bool = walls or (not rec.is_empty() and not (rec["mask"] as Array).is_empty())
	var zones := expects and FileAccess.file_exists(mask_path(id)) and load_mask(id) == null
	return "all" if walls and zones else ("walls" if walls else ("zones" if zones else ""))


## Decode a mask PNG that must have exactly `size` px (checked before decoding; foreign data). null = not usable.
## top: the highest value allowed in R.
static func mask_from_png(bytes: PackedByteArray, size: Vector2i, top: int = BREAKTHROUGH) -> Image:
	if bytes.size() < 33 or bytes.size() > MAX_MASK_BYTES or bytes.slice(1, 4).get_string_from_ascii() != "PNG":
		return null
	var w := (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19]
	var h := (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23]
	if w != size.x or h != size.y or w < 1 or h < 1 or w > MASK_MAX or h > MASK_MAX:
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGB8)
	return img if mask_valid(img, top) else null


## Only known kinds in R?
static func mask_valid(mask: Image, top: int = BREAKTHROUGH) -> bool:
	var r := mask.duplicate() as Image
	r.convert(Image.FORMAT_R8)
	var d := r.get_data()
	if d.is_empty():
		return false
	d.sort()
	return d[d.size() - 1] <= top


## {"walls", "doors", "windows"} of an item (from its metadata).
static func wall_count(item: Dictionary) -> Dictionary:
	var p := _meta_prep(item)
	return {"walls": Store.i(p.get("walls", 0)), "doors": Store.i(p.get("doors", 0)), "windows": Store.i(p.get("windows", 0))}

# ================================================================ record

## A clean record: only the known keys, typed; walls / passages with unusable points (not finite, more than a picture
## size outside, too few) are left out, missing, odd or double ids are replaced. `orig` ZERO = no range check.
static func normalized(raw: Dictionary, orig: Vector2) -> Dictionary:
	var walls: Array = []
	var passages: Array = []
	var ids := {}
	var budget := MAX_POINTS
	for v: Variant in raw["walls"] if raw.get("walls") is Array else []:
		if walls.size() >= MAX_WALLS or budget <= 0:
			break
		if not (v is Dictionary) or not ((v as Dictionary).get("points") is Array):
			continue
		var d: Dictionary = v
		var pts: Array = []
		var ok := (d["points"] as Array).size() <= budget
		for p: Variant in d["points"] if ok else []:
			var q: Variant = _point(p, orig)
			if q == null:
				ok = false
				break
			if pts.is_empty() or pts[-1] != q:
				pts.append(q)
		if not ok or pts.size() < 2:
			continue
		budget -= pts.size()
		var preset := str(d.get("preset", "solid"))
		if not PRESETS.has(preset):
			preset = "solid"
		var is_door: bool = int(Model.WALL_PRESETS[preset]["door"]) != Model.DOOR_NONE
		var wall := {"id": _clean_id(d.get("id"), ids), "points": pts, "closed": d.get("closed", false) == true and pts.size() >= 3,
			"preset": preset, "door_state": clampi(Store.i(d.get("door_state", 0)), Model.DOOR_CLOSED, Model.DOOR_LOCKED) if is_door else Model.DOOR_CLOSED,
			"auto": d.get("auto", false) == true}
		var from: Array = []
		for line: Variant in d["from"] if d.get("from") is Array and not bool(wall["auto"]) else []:
			var l: Array = []
			for p: Variant in line if line is Array and (line as Array).size() <= budget else []:
				var q: Variant = _point(p, orig)
				if q != null and (l.is_empty() or l[-1] != q):
					l.append(q)
			if l.size() >= 2:
				budget -= l.size()
				from.append(l)
		if not from.is_empty():
			wall["from"] = from
		walls.append(wall)
	for v: Variant in raw["passages"] if raw.get("passages") is Array else []:
		if passages.size() >= MAX_PASSAGES:
			break
		if not (v is Dictionary):
			continue
		var a: Variant = _point((v as Dictionary).get("a"), orig)
		var b: Variant = _point((v as Dictionary).get("b"), orig)
		if a == null or b == null or a == b:
			continue
		passages.append({"id": _clean_id((v as Dictionary).get("id"), ids), "a": a, "b": b})
	var out := {"v": VERSION, "rev": maxi(0, Store.i(raw.get("rev", 0))), "mask": _size_of(raw.get("mask")), "walls": walls, "passages": passages}
	if raw.get("ground") is Dictionary:
		var g: Dictionary = raw["ground"]
		var base := str(g.get("base", ""))
		var ground := {"base": base if GroundKinds.valid_key(base) else "", "table": GroundKinds.clean_table(g.get("table")), "mask": _size_of(g.get("mask"))}
		if not str(ground["base"]).is_empty() or not (ground["mask"] as Array).is_empty():
			out["ground"] = ground
	return out


static func _size_of(v: Variant) -> Array:
	if v is Array and (v as Array).size() == 2:
		var s := Vector2i(Store.i(v[0]), Store.i(v[1]))
		if s.x > 0 and s.y > 0 and s.x <= MASK_MAX and s.y <= MASK_MAX:
			return [s.x, s.y]
	return []


static func _point(v: Variant, orig: Vector2) -> Variant:
	if not (v is Array) or (v as Array).size() < 2 or not (v[0] is float or v[0] is int) or not (v[1] is float or v[1] is int):
		return null
	var p := Vector2(float(v[0]), float(v[1]))
	if not p.is_finite():
		return null
	if orig.x > 0.0 and orig.y > 0.0 and not Rect2(-orig, orig * 3.0).has_point(p):
		return null
	return [snappedf(float(v[0]), 0.01), snappedf(float(v[1]), 0.01)]


static func _clean_id(v: Variant, taken: Dictionary) -> String:
	var id := str(v) if v is String else ""
	var ok := not id.is_empty() and id.length() <= 64 and not taken.has(id)
	for i in id.length() if ok else 0:
		var c := id.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 95):
			ok = false
			break
	if not ok:
		id = Store.new_id()
	taken[id] = true
	return id


## Number of connected areas marked unsure (neighbours by edge, same kind).
static func unsure_areas(mask: Image) -> int:
	if mask == null or mask.is_empty():
		return 0
	var data := mask.get_data()
	var w := mask.get_width()
	var parent: Array[int] = []
	var prev: Array[Vector4i] = []       # runs of the row above: x0, x1 (exclusive), kind, label
	var cur: Array[Vector4i] = []
	var row := -1
	var pos := data.find(255)            # only G holds 255: jumps from one unsure run to the next
	while pos >= 0:
		var px := pos / 3
		var y := px / w
		if y != row:
			prev = cur if y == row + 1 else ([] as Array[Vector4i])
			cur = []
			row = y
		var end := (y + 1) * w
		var kind := data[px * 3]
		var x1 := px + 1
		while x1 < end and data[x1 * 3 + 1] == 255 and data[x1 * 3] == kind:
			x1 += 1
		var label := parent.size()
		parent.append(label)
		var a := px - y * w
		var b := x1 - y * w
		for r in prev:
			if r.x < b and r.y > a and r.z == kind:
				parent[_root_of(parent, r.w)] = _root_of(parent, label)
		cur.append(Vector4i(a, b, kind, label))
		pos = data.find(255, x1 * 3)
	var n := 0
	for i in parent.size():
		if parent[i] == i:
			n += 1
	return n


static func _root_of(parent: Array[int], i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


static func _meta_of(rec: Dictionary, mask: Image) -> Dictionary:
	var out := {"rev": int(rec["rev"]), "walls": 0, "doors": 0, "windows": 0, "zones": 1 if mask != null else 0, "unsure": unsure_areas(mask)}
	for w: Dictionary in rec["walls"]:
		var key := "doors" if str(w["preset"]) in ["door", "secret"] else ("windows" if str(w["preset"]) == "window" else "walls")
		out[key] += 1
	if rec.has("ground"):
		out["ground"] = 1
		if mask == null and (rec["walls"] as Array).is_empty() and (rec["passages"] as Array).is_empty():
			out["only_ground"] = true
	return out

# ================================================================ write

## Write what the GM prepared: mask, then record, then the entry — with ONE Library.item_changed. Picture scenes with
## saved play state are held on what they show first (LibAlignUpdate.hold_scenes). align_rec (not {}) also stores a
## changed alignment record. The revision goes up only when the zones, walls or passages changed; nothing changed at all
## → nothing is written. Nothing prepared (no zone set, no walls, no passages, no grounds) → like clear(). No undo.
## false = not saved (the old state stays).
## ground: null = the grounds stay as they are; {"base", "table", "mask": Image or null} = these; {} = none. A "ground" in
## `record` is not looked at. Table rows nothing uses are left out; a mask with nothing but unsure texels is no ground.
static func save(id: String, record: Dictionary, mask: Image, align_rec: Dictionary = {}, ground: Variant = null) -> bool:
	var item := Library.get_item(id)
	if not _is_picture(item):
		return false
	var orig := orig_size(item)
	var old := _peek(id)
	var rec := normalized(record, orig)
	var m := _clean_mask(mask, orig)
	if mask != null and m == null:
		return false
	var keep := not (ground is Dictionary)
	var gm: Image = null                 # the new ground mask
	rec.erase("ground")
	if keep:
		if old.has("ground"):
			rec["ground"] = old["ground"]
	else:
		var given: Variant = (ground as Dictionary).get("mask")
		if given is Image:
			gm = _clean_mask(given, orig, GroundKinds.TABLE_MAX)
			if gm == null:
				return false
			if not _has_sure(gm):
				gm = null
		var g := _ground_record(ground, gm)
		if not g.is_empty():
			rec["ground"] = g
	if m != null and not _has_zone(m):
		m = null
	rec["mask"] = [m.get_width(), m.get_height()] if m != null else []
	var empty := m == null and (rec["walls"] as Array).is_empty() and (rec["passages"] as Array).is_empty() and not rec.has("ground")
	var new_align := not align_rec.is_empty() and not LibAlignUpdate.same_record(item, align_rec)
	var old_mask := load_mask(id)
	var old_ground: Image = load_ground(id).get("mask") if not keep else null
	var stamped := has_record(item)
	var changed := false
	if empty:
		changed = stamped or not old.is_empty()
	else:
		changed = not stamped or old.is_empty() or _content(old) != _content(rec) or not _same_mask(old_mask, m) \
			or (not keep and not _same_mask(old_ground, gm))
	if not changed and not new_align:
		return true
	var prep := {}
	if not empty:
		rec["rev"] = maxi(int(old.get("rev", 0)), Store.i(_meta_prep(item).get("rev", 0))) + (1 if changed else 0)
		prep = _meta_of(rec, m) if changed else _meta_prep(item).duplicate(true)
	# hold what the started scenes show, before any file changes
	var was := item.duplicate(true)
	_set_meta(was, inline_of(item))
	var will := item.duplicate(true)
	var inline := prep.duplicate(true)
	if not empty:
		inline["inline"] = rec["walls"]
	_set_meta(will, inline)
	if new_align:
		MapFit.store(will, align_rec)
	LibAlignUpdate.hold_scenes(id, was, will)
	if old_mask == null and changed:
		_set_aside(mask_path(id))        # a mask nobody could read: kept beside the new one
	if (not keep or (old.is_empty() and _record_damaged(id))) and old_ground == null and changed:
		_set_aside(ground_path(id))      # (without its record nobody knows what the numbers in it mean)
	if changed and not empty and not _write_files(id, rec, {mask_path(id): m} if keep else {mask_path(id): m, ground_path(id): gm}):
		return false
	if not Library.has_item(id):   # gone meanwhile: leave no files behind
		return false
	if changed and empty:
		_drop_files(id)
	item = Library.get_item(id)
	_set_meta(item, prep)
	if new_align:
		MapFit.store(item, align_rec)
	forget(id)
	Library.save_item(item)
	return true


## Remove everything prepared on the picture (files to the trash). Started picture scenes are held first. Maps keep the
## walls they already have. false = there was nothing.
static func clear(id: String) -> bool:
	var item := Library.get_item(id)
	if not _is_picture(item) or (not has_record(item) and _peek(id).is_empty()):
		return false
	return save(id, {}, null, {}, {})


## masks: {path: Image, null = no such file any more}
static func _write_files(id: String, rec: Dictionary, masks: Dictionary) -> bool:
	var jp := Library.doc_path(id)
	Store.ensure_dir(jp.get_base_dir())
	var before := {}
	var ok := true
	for p: String in masks:
		before[p] = FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else PackedByteArray()
	for p: String in masks:
		ok = ok and (masks[p] == null or MapTasks.save_png(masks[p], p))
	ok = ok and Store.write_json(jp, rec, false, false)
	for p: String in masks:
		var old: PackedByteArray = before[p]
		if ok and masks[p] != null:
			continue
		var there := FileAccess.file_exists(p)
		if there and (ok or old.is_empty()):
			DirAccess.remove_absolute(p)
		elif not ok and not old.is_empty() and (not there or FileAccess.get_file_as_bytes(p) != old):
			Store.write_bytes(p, old)
	return ok


## The "ground" of a record from the grounds in memory; {} = none.
static func _ground_record(g: Dictionary, mask: Image) -> Dictionary:
	var base := str(g.get("base", ""))
	if not GroundKinds.valid_key(base):
		base = ""
	if base.is_empty() and mask == null:
		return {}
	var d := PackedByteArray()
	if mask != null:
		var r := mask.duplicate() as Image
		r.convert(Image.FORMAT_R8)
		d = r.get_data()
	var rows: Array = GroundKinds.clean_table(g.get("table")).filter(func(row: Dictionary) -> bool:
		return d.has(int(row["id"])) or row["key"] == base)
	if base.begins_with("own-"):
		GroundKinds.number_in(rows, base)    # so that a package knows its name and colour
	return {"base": base, "table": rows, "mask": [mask.get_width(), mask.get_height()] if mask != null else []}


# is anything set in the mask that is not only a guess?
static func _has_sure(m: Image) -> bool:
	var d := m.get_data()
	if d.find(255) < 0:                  # only G holds 255
		return _has_zone(m)
	for i in range(0, d.size(), 3):
		if d[i] != 0 and d[i + 1] < 128:
			return true
	return false


# a file that could not be read is never replaced or removed: it gets a name of its own, as Store does with JSON
static func _set_aside(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.rename_absolute(path, Store._corrupt_name(path))


static func _drop_files(id: String) -> void:
	var files := PackedStringArray()
	for p: String in [Library.doc_path(id), mask_path(id), ground_path(id)]:
		if FileAccess.file_exists(p):
			files.append(p)
	for p in files:
		if App.is_headless():
			DirAccess.remove_absolute(p)
		else:
			Store.trash(p)


## Write `prep` onto an item dictionary ({} = remove).
static func _set_meta(item: Dictionary, prep: Dictionary) -> void:
	if not (item.get("meta") is Dictionary):
		item["meta"] = {}
	var meta: Dictionary = item["meta"]
	if prep.is_empty():
		meta.erase("prep")
		meta.erase("prepared")
	else:
		meta["prep"] = prep
		if prep.get("only_ground", false) == true:
			meta.erase("prepared")
		else:
			meta["prepared"] = 1


static func _clean_mask(mask: Image, orig: Vector2, top: int = BREAKTHROUGH) -> Image:
	if mask == null or mask.is_empty() or mask.get_size() != mask_size(orig):
		return null
	var m := mask.duplicate() as Image
	if m.is_compressed():
		return null
	m.clear_mipmaps()
	m.convert(Image.FORMAT_RGB8)
	return m if mask_valid(m, top) else null


static func _has_zone(m: Image) -> bool:
	var r := m.duplicate() as Image
	r.convert(Image.FORMAT_R8)
	var d := r.get_data()
	return d.count(0) < d.size()


static func _same_mask(a: Image, b: Image) -> bool:
	if a == null or b == null:
		return a == b
	return a.get_size() == b.get_size() and a.get_data() == b.get_data()


## What counts as "changed" (as text: numbers read from JSON equal the ones just made).
static func _content(rec: Dictionary) -> String:
	return JSON.stringify([rec.get("walls", []), rec.get("passages", []), rec.get("ground", {})])


## Copy the files of picture `from_id` to picture `to_id` (duplicate_item). false = the copy has none.
static func copy_files(from_doc: String, to_doc: String) -> bool:
	if not FileAccess.file_exists(from_doc):
		return false
	Store.ensure_dir(to_doc.get_base_dir())
	for ext: String in [MASK_EXT, GROUND_EXT]:
		var fm := from_doc.get_basename() + ext
		if FileAccess.file_exists(fm) and not Store.copy_file(fm, to_doc.get_basename() + ext):
			return false
	return Store.copy_file(from_doc, to_doc)

# ================================================================ draft (open work of the window)

static func _draft_path(id: String) -> String:
	return App.ws("library", "prep_drafts", id.validate_filename() + ".json")


## Keep open work: the record, the mask (null = none), the changed alignment ({} = unchanged) and the grounds as for save()
## (null = not touched).
static func save_draft(id: String, record: Dictionary, mask: Image, align_rec: Dictionary, ground: Variant = null) -> bool:
	var path := _draft_path(id)
	Store.ensure_dir(path.get_base_dir())
	var mp := path.get_basename() + MASK_EXT
	var zones := mask != null and _has_zone(mask)
	if zones and not MapTasks.save_png(mask, mp):
		return false
	var d := {"record": record, "align": align_rec, "mask": [mask.get_width(), mask.get_height()] if zones else []}
	if ground is Dictionary:
		var gm: Image = (ground as Dictionary).get("mask")
		var painted := gm != null and _has_zone(gm)      # guesses too: this is open work
		if painted and not MapTasks.save_png(gm, path.get_basename() + GROUND_EXT):
			return false
		d["ground"] = {"base": str(ground.get("base", "")), "table": ground.get("table", []), "mask": [gm.get_width(), gm.get_height()] if painted else []}
	return Store.write_json(path, d, false, false)


## {"record", "mask" (Image or null), "align", "ground" (null = not touched, else as load_ground()), "lost": ["zones", "ground"]
## (painted, but the picture of it cannot be read)} or {} (none, or not readable).
static func load_draft(id: String) -> Dictionary:
	var path := _draft_path(id)
	if not FileAccess.file_exists(path):
		return {}
	var raw: Variant = Store.read_json(path, {})
	if not (raw is Dictionary) or not ((raw as Dictionary).get("record") is Dictionary):
		return {}
	var orig := orig_size(Library.get_item(id))
	var m: Image = null
	var lost: Array = []
	var mp := path.get_basename() + MASK_EXT
	if raw.get("mask") is Array and not (raw["mask"] as Array).is_empty():
		m = mask_from_png(FileAccess.get_file_as_bytes(mp), mask_size(orig)) if FileAccess.file_exists(mp) else null
		if m == null:
			lost.append("zones")
	var ground: Variant = null
	if raw.get("ground") is Dictionary:
		var g: Dictionary = raw["ground"]
		var base := str(g.get("base", ""))
		ground = {"base": base if GroundKinds.valid_key(base) else "", "table": GroundKinds.clean_table(g.get("table")), "mask": null}
		var gp := path.get_basename() + GROUND_EXT
		if g.get("mask") is Array and not (g["mask"] as Array).is_empty():
			ground["mask"] = mask_from_png(FileAccess.get_file_as_bytes(gp), mask_size(orig), GroundKinds.TABLE_MAX) if FileAccess.file_exists(gp) else null
			if ground["mask"] == null:
				lost.append("ground")
	return {"record": normalized(raw["record"], orig), "mask": m, "align": raw["align"] if raw.get("align") is Dictionary else {}, "ground": ground, "lost": lost}


static func drop_draft(id: String) -> void:
	var path := _draft_path(id)
	for p: String in [path, path.get_basename() + MASK_EXT, path.get_basename() + GROUND_EXT]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

# ================================================================ walls in a map

## The prepared walls an item dictionary stands for: those inside a hold (inline_of), else the picture's files. Read only.
static func walls_of(item: Dictionary) -> Array:
	var p := _meta_prep(item)
	if p.is_empty():
		return []
	if p.get("inline") is Array:
		return p["inline"]
	return _peek(str(item.get("id", ""))).get("walls", [])


## meta.prep with the walls themselves in it ("inline") — what a hold keeps. {} = nothing prepared.
static func inline_of(item: Dictionary) -> Dictionary:
	var p := _meta_prep(item)
	if p.is_empty() or p.get("inline") is Array:
		return p.duplicate(true)
	var out := p.duplicate(true)
	out["inline"] = walls_of(item).duplicate(true)
	return out


## The prepared walls of `item` as map walls (Model.wall) for the placed picture `img`, without touching a document.
## taken: wall ids used elsewhere in the map — such a wall gets "<id>-<suffix>" (the same one every time).
static func build_walls(item: Dictionary, img: Dictionary, taken: Dictionary = {}, suffix: String = "2") -> Array:
	var out: Array = []
	var xf := MapFit.xform(img, orig_size(item))
	var pic := str(item.get("id", ""))
	for w: Variant in walls_of(item):
		if not (w is Dictionary) or not ((w as Dictionary).get("points") is Array):
			continue
		var src: Dictionary = w
		var d := Model.wall(str(src.get("preset", "solid")))
		var id := str(src.get("id", d["id"]))
		d["id"] = id if not taken.has(id) else "%s-%s" % [id, suffix]
		var pts: Array = []
		for p: Variant in src["points"]:
			var q := xf * Store.v2(p)
			pts.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		d["points"] = pts
		d["closed"] = src.get("closed", false) == true
		if int(d["door"]) != Model.DOOR_NONE:
			d["door_state"] = Store.i(src.get("door_state", 0))
		d["prep"] = pic + ":" + fingerprint(d)
		out.append(d)
	return out


## Note on the placed picture `img` that the map got the walls of `item` (see seen()).
static func mark_seen(img: Dictionary, item: Dictionary) -> void:
	var ids: Array = []
	for w: Variant in walls_of(item):
		if w is Dictionary:
			ids.append(str((w as Dictionary).get("id", "")))
	if not ids.is_empty():
		img["prep_seen"] = ids


## {wall id: true} of the prepared walls the map once got with this placed picture.
static func seen(img: Dictionary) -> Dictionary:
	var out := {}
	for id: Variant in img["prep_seen"] if img.get("prep_seen") is Array else []:
		out[str(id)] = true
	return out


## Put the prepared walls of picture `item` into a map document that was just made from it. `img` = the document's image
## of the picture in its FINAL pose. Every path that makes a map from a picture calls it (Play.picture_doc,
## CampaignOps.create_map_from_asset, LibNewMapPanel, MapEditorView.create_map; EdMapPanel uses build_walls inside its
## undo step) — never for finished maps (LibPrepUpdate asks). A picture without an alignment record gets its grid through
## its line crossing FIRST: MapProps.align_wrapped_grid leaves a map with walls alone. Walls whose id is already there
## are skipped. Returns the number of walls added.
static func add_to(doc: Dictionary, item: Dictionary, img: Dictionary) -> int:
	if walls_of(item).is_empty():
		return 0
	MapProps.align_wrapped_grid(doc, item)
	if not (doc.get("walls") is Array):
		doc["walls"] = []
	var there := {}
	for w: Variant in doc["walls"]:
		if w is Dictionary:
			there[str((w as Dictionary).get("id", ""))] = true
	var n := 0
	for d: Dictionary in build_walls(item, img):
		if not there.has(str(d["id"])):
			(doc["walls"] as Array).append(d)
			n += 1
	mark_seen(img, item)
	return n


## Fingerprint of a map wall (everything the GM can edit on it).
static func fingerprint(w: Dictionary) -> String:
	var t := PackedStringArray([str(w.get("id", "")), str(w.get("preset", "")), str(bool(w.get("closed", false)))])
	for k: String in ["move", "sight", "light", "sound", "dir", "door", "door_state"]:
		t.append(str(Store.i(w.get(k, 0))))
	t.append("%.2f" % Store.f(w.get("threshold", 0.0)))
	for p: Variant in w["points"] if w.get("points") is Array else []:
		var q := Store.v2(p)
		t.append("%.1f,%.1f" % [q.x, q.y])
	return "|".join(t).md5_text().left(12)


## The picture a map wall was made from while nobody edited it ("" = drawn or changed by hand).
static func made_from(w: Dictionary) -> String:
	var tag := str(w.get("prep", ""))
	var i := tag.rfind(":")
	return tag.left(i) if i > 0 and tag.substr(i + 1) == fingerprint(w) else ""
