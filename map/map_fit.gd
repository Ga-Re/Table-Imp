class_name MapFit
extends RefCounted
## wave 11 (KEY fitcore): the MAP ALIGNMENT model + maths. Static, pure (except store()/save(), which write the library
## item), headless-safe. The 3-step tool (offset · size · refine), the library dialog, the editor and Play build on it.
##
## ALIGNMENT RECORD (owner = the library PICTURE item, user decision M1): item.meta.align =
##   version      1
##   grid_type    "square" | "hex_h" (pointy-top rows) | "hex_v" (flat-top columns) | "iso" (2:1 diamonds)
##   offset_x/y   picture px (ORIGINAL picture px = meta.w × meta.h space, also for downscaled textures / video posters)
##                of the picture's lattice ANCHOR — the point that lands on a map grid's `offset`: square = a line
##                crossing, iso = a diamond vertex, hex = the anchor of the hex lattice (hex (0, 0)'s centre lies
##                MapProps.hex_center0(type) cells from it, as MapGeo.cell_center). Canonical (canonical_offset):
##                the representative inside one lattice period, so equal lattices have equal offsets.
##   scale_x/y    the scale the picture gets along ITS x / y axis on a reference map grid of REF_PX (100) map px per
##                cell: picture px per cell along x = REF_PX / scale_x (ppc().x), along y = REF_PX / scale_y. So on a
##                map with cell size G the picture is drawn with factor (G / ppc.x, G / ppc.y) — independent of any
##                scene. "Per cell" = in MapGeo cell units of the type: square = the cell side; hex = the distance of
##                neighbouring centres (x), y scaled likewise (rows are HEX_H · cell apart); iso = the diamond WIDTH (x),
##                its height is ISO_H × the y cell (a true-isometric picture has scale_y ≈ 0.866 · scale_x).
##   aspect_lock  true = X / Y are scaled together (size step); false = they were refined separately (refine step)
##   source       "user" (aligned / confirmed by the GM) | "import" (an exact grid from UVTT / a pack)
##   updated      ISO time of the last change (informational)
## A MISSING record = legacy: record(item) derives one from the old grid metadata (meta.grid_px / grid_origin /
## grid_type / detector note; scale_x == scale_y) — never stored by reading. store() keeps the legacy keys in sync
## (meta.grid_px = ppc.x, grid_origin = offset, grid_source "user" / "file", grid_type), so every older reader
## (MapProps.grid_status, LibDefaults.ppc_for, wrapped scenes …) keeps working, and the grid detection never
## overwrites it (Library._wants_grid_detection / apply_grid_detection check meta.align).
##
## PLACED PICTURES (map_image dictionaries): factor = MapProps.factor (scale × stretch) per picture axis; an aligned
## picture is written as scale = f.x, stretch = [1, f.y / f.x] (set_factor). Per-axis ppc on an instance: `ppc` +
## `ppc_y` (a MISSING ppc_y = ppc, uniform). Objects / scene items stay uniform (user decision M12, D4).
## Rotation: alignment works at multiples of 90° (flips included); at odd quarter turns a hex_h picture fits a hex_v
## map (and back) and an iso picture needs axis_k() = (½, 2).

const VERSION := 1
## Reference cell size (map px) the record's scales refer to.
const REF_PX := 100.0
const GRID_TYPES: Array[String] = ["square", "hex_h", "hex_v", "iso"]
## English labels (translate at display).
const TYPE_LABELS := {"square": "Squares", "hex_h": "Hex (rows)", "hex_v": "Hex (columns)", "iso": "Isometric"}
const SOURCES: Array[String] = ["user", "import"]
## Sane limits of picture px per cell.
const MIN_PPC := 2.0
const MAX_PPC := 100000.0

## English reasons of why_not() (translate at display).
const WHY_NO_GRID := "This map has no grid to align to."
const WHY_ROTATED := "The picture is turned by an angle that is not a multiple of 90° – turn it back first."
const WHY_TYPE := "The picture's grid type does not match the map grid."
const WHY_NO_RECORD := "The picture has no grid to align yet."

# ================================================================ record

## The stored record of a library item ({} = none). Read only; see record().
static func raw(item: Dictionary) -> Dictionary:
	var meta: Variant = item.get("meta", {})
	if not (meta is Dictionary):
		return {}
	var al: Variant = (meta as Dictionary).get("align")
	return al if al is Dictionary else {}


## True if the library item carries a stored alignment record.
static func has_align(item: Dictionary) -> bool:
	var r := raw(item)
	return not r.is_empty() and Store.f(r.get("scale_x", 0.0)) > 0.0


## The effective record of a library picture: the stored one (normalized, + "state": "aligned"), else a LEGACY one
## derived from the old grid metadata (+ "state" = MapProps.grid_status state: file / detected / check / estimated;
## source "legacy"), else {} (nothing known). The extra key "state" is never stored (normalized() drops it).
static func record(item: Dictionary) -> Dictionary:
	if has_align(item):
		var r := normalized(raw(item))
		r["state"] = "aligned"
		return r
	return legacy_record(item)


## A record derived from meta.grid_px / grid_origin / grid_type (wave 8 metadata); {} if the cell size is unknown.
static func legacy_record(item: Dictionary) -> Dictionary:
	var st := MapProps.grid_status(item)
	var px := float(st["px"])
	if px < 8.0:
		return {}
	var o: Vector2 = st["origin"]
	var r := make(MapProps.item_grid_type(item), Vector2(px, px), o, true, "user")
	r["source"] = "legacy"
	r["state"] = str(st["state"])
	return r


## A normalized record from parts (ppc = picture px per cell per picture axis, offset = anchor in picture px).
static func make(grid_type: String, ppc_v: Vector2, offset_v: Vector2, aspect_lock: bool = true, source: String = "user") -> Dictionary:
	var p := Vector2(clampf(ppc_v.x, MIN_PPC, MAX_PPC), clampf(ppc_v.y if ppc_v.y > 0.0 else ppc_v.x, MIN_PPC, MAX_PPC))
	return normalized({"grid_type": grid_type, "scale_x": REF_PX / p.x, "scale_y": REF_PX / p.y,
		"offset_x": offset_v.x, "offset_y": offset_v.y, "aspect_lock": aspect_lock, "source": source})


## Only the record keys, typed, in range, the offset canonical (unknown type → square, a bad scale → 1, a missing
## scale_y → scale_x, a missing aspect_lock → true, an unknown source → "user").
static func normalized(rec: Dictionary) -> Dictionary:
	var t := str(rec.get("grid_type", "square"))
	if not GRID_TYPES.has(t):
		t = "square"
	var sx := _scale(rec.get("scale_x", 1.0), 1.0)
	var sy := _scale(rec.get("scale_y", sx), sx)
	var p := Vector2(REF_PX / sx, REF_PX / sy)
	var o := canonical_offset(Vector2(Store.f(rec.get("offset_x", 0.0)), Store.f(rec.get("offset_y", 0.0))), p, t)
	var src := str(rec.get("source", "user"))
	var out := {
		"version": VERSION, "grid_type": t,
		"offset_x": snappedf(o.x, 0.0001), "offset_y": snappedf(o.y, 0.0001),
		"scale_x": sx, "scale_y": sy,
		"aspect_lock": bool(rec.get("aspect_lock", true)),
		"source": src if SOURCES.has(src) else "user",
	}
	if rec.has("updated"):
		out["updated"] = str(rec["updated"])
	return out


static func _scale(v: Variant, fallback: float) -> float:
	var s := Store.f(v, fallback)
	if is_nan(s) or is_inf(s) or s <= 0.0:
		s = fallback
	return clampf(s, REF_PX / MAX_PPC, REF_PX / MIN_PPC)


## Picture px per cell along the picture's x / y axis.
static func ppc(rec: Dictionary) -> Vector2:
	return Vector2(REF_PX / _scale(rec.get("scale_x", 1.0), 1.0), REF_PX / _scale(rec.get("scale_y", rec.get("scale_x", 1.0)), 1.0))


## ppc.y / ppc.x (1 = square cells in picture px).
static func aspect(rec: Dictionary) -> float:
	var p := ppc(rec)
	return p.y / p.x


static func offset(rec: Dictionary) -> Vector2:
	return Vector2(Store.f(rec.get("offset_x", 0.0)), Store.f(rec.get("offset_y", 0.0)))


static func type_of(rec: Dictionary) -> String:
	var t := str(rec.get("grid_type", "square"))
	return t if GRID_TYPES.has(t) else "square"


## The same record with other ppc (both axes) and / or offset — e.g. after a session. Keeps type / aspect_lock / source.
static func with_values(rec: Dictionary, ppc_v: Vector2, offset_v: Vector2) -> Dictionary:
	return make(type_of(rec), ppc_v, offset_v, bool(rec.get("aspect_lock", true)), str(rec.get("source", "user")))   # "legacy" → "user"

# ================================================================ store (library item)

## Write a record onto a library item (pure on the dictionary; the caller saves — or use save()). Keeps the legacy
## grid keys in sync (sync_legacy). A map picture whose defaults had an explicit size mode (dpi / cols / rows) goes back
## to "auto": the alignment IS its size from now on. Returns the stored record.
static func store(item: Dictionary, rec: Dictionary) -> Dictionary:
	if not (item.get("meta") is Dictionary):
		item["meta"] = {}
	var r := normalized(rec)
	r["updated"] = Store.now_iso()
	var meta: Dictionary = item["meta"]
	meta["align"] = r
	sync_legacy(meta, r)
	var d: Variant = item.get("defaults", {})
	if d is Dictionary and str((d as Dictionary).get("scale_mode", "auto")) != "auto" and LibDefaults.frame_for(item) == "map" \
			and str((d as Dictionary).get("frame", "map")) == "map":
		for k: String in ["scale_mode", "dpi", "cols", "rows"]:
			(d as Dictionary).erase(k)
	return r


## The legacy grid keys from a record: grid_px = ppc.x, grid_origin = offset, grid_type, grid_source "user" (an
## import record: "file"); the detector's unsure markers go (the record is known).
static func sync_legacy(meta: Dictionary, rec: Dictionary) -> void:
	var p := ppc(rec)
	var o := offset(rec)
	meta["grid_px"] = snappedf(p.x, 0.0001)
	meta["grid_origin"] = [snappedf(o.x, 0.001), snappedf(o.y, 0.001)]
	meta["grid_source"] = "file" if str(rec.get("source", "")) == "import" else "user"
	meta["grid_type"] = type_of(rec)
	for k: String in ["grid_guess", "grid_confidence", "grid_note"]:
		meta.erase(k)


## Remove the record (the legacy keys stay as they are). Pure on the item. Returns true if there was one.
static func clear(item: Dictionary) -> bool:
	var meta: Variant = item.get("meta", {})
	if meta is Dictionary and (meta as Dictionary).has("align"):
		(meta as Dictionary).erase("align")
		return true
	return false


## Store a record on the library item `item_id` and save it (Library.item_changed redraws every copy). NO undo — library
## writes never have one (the UI says so). Returns false if the item does not exist / is not a picture.
static func save(item_id: String, rec: Dictionary) -> bool:
	var it: Dictionary = Library.get_item(item_id)
	if it.is_empty() or not str(it.get("kind", "")) in ["image", "video"]:
		return false
	store(it, rec)
	Library.save_item(it)
	return true

# ================================================================ lattice maths

## Lattice anchor → first NODE, in cell units (hex: the centre of hex (0, 0); square / iso: the anchor is a node).
static func node0(type: String) -> Vector2:
	if type == "hex_h" or type == "hex_v":
		return MapProps.hex_center0(type)
	return Vector2.ZERO


## The canonical representative of a lattice anchor `o` (picture px) for cells `ppc_v` px: inside one period, the
## half-shifted generator of hex / iso folded in — equal lattices give equal offsets.
static func canonical_offset(o: Vector2, ppc_v: Vector2, type: String) -> Vector2:
	var gen := _generators(ppc_v, type)
	var per: Vector2 = gen[0]
	var half: Vector2 = gen[1]
	var y := fposmod(o.y, maxf(0.0001, per.y))
	var x := o.x
	if half != Vector2.ZERO and y >= half.y:
		y -= half.y
		x -= half.x
	return Vector2(fposmod(x, maxf(0.0001, per.x)), y)


## [rectangular period, half-shifted generator (ZERO for squares)] of the anchor lattice of cells `ppc_v` px.
static func _generators(ppc_v: Vector2, type: String) -> Array[Vector2]:
	match type:
		"hex_h":
			return [Vector2(ppc_v.x, 2.0 * MapGeo.HEX_H * ppc_v.y), Vector2(0.5 * ppc_v.x, MapGeo.HEX_H * ppc_v.y)]
		"hex_v":
			return [Vector2(2.0 * MapGeo.HEX_H * ppc_v.x, ppc_v.y), Vector2(MapGeo.HEX_H * ppc_v.x, 0.5 * ppc_v.y)]
		"iso":
			return [Vector2(ppc_v.x, MapGeo.ISO_H * ppc_v.y), Vector2(0.5 * ppc_v.x, 0.5 * MapGeo.ISO_H * ppc_v.y)]
	return [ppc_v, Vector2.ZERO]


## Distance (picture px) between two anchors modulo the lattice (0 = the same lattice) — for comparisons.
static func offset_distance(a: Vector2, b: Vector2, ppc_v: Vector2, type: String) -> float:
	var c := canonical_offset(a - b, ppc_v, type)
	var gen := _generators(ppc_v, type)
	var per: Vector2 = gen[0]
	var half: Vector2 = gen[1]
	var best := INF
	for i in range(-1, 2):
		for j in range(-1, 2):
			for h in [Vector2.ZERO, half]:
				best = minf(best, (c - (h as Vector2) - Vector2(i * per.x, j * per.y)).length())
	return best


## Per-axis factor multiplier at a quarter turn: iso at 90° / 270° maps the picture's diamonds onto the map's with
## (½, 2) (a 2:1 lattice turned is 1:2), every other case (1, 1).
static func axis_k(type: String, quarter: int) -> Vector2:
	if type == "iso" and posmod(quarter, 2) == 1:
		return Vector2(0.5, 2.0)
	return Vector2.ONE


## The map grid type a picture with a `type` grid fits at a quarter turn (hex rows ↔ columns at 90° / 270°).
static func scene_type_for(type: String, quarter: int) -> String:
	if posmod(quarter, 2) == 1:
		if type == "hex_h":
			return "hex_v"
		if type == "hex_v":
			return "hex_h"
	return type


## Per-axis factor (picture axes) that puts the record's cells onto a map grid of `grid_px` px per cell.
static func factor_for(rec: Dictionary, grid_px: float, quarter: int = 0) -> Vector2:
	var p := ppc(rec)
	var k := axis_k(type_of(rec), quarter)
	return Vector2(grid_px * k.x / p.x, grid_px * k.y / p.y)


## The record's lattice NODE nearest a picture-local point (picture px): square crossing, iso vertex, hex centre.
static func record_node(rec: Dictionary, local: Vector2) -> Vector2:
	var p := ppc(rec)
	var o := offset(rec)
	var u := (local - o) / p
	var n := MapGeo.lattice_node(u, {"type": type_of(rec), "px": 1.0, "offset": [0.0, 0.0]})
	return o + n * p

# ================================================================ placed pictures (map_image dictionaries)

## Picture-local px → map px of a placed map image, flips included (= MapImage's node transform). natural = the
## unscaled picture size (MapImage.get_size()).
static func xform(img: Dictionary, natural: Vector2) -> Transform2D:
	var f := MapProps.factor(img)
	var r := deg_to_rad(Store.f(img.get("rotation", 0.0)))
	var pos := Store.v2(img.get("pos", [0, 0]))
	var fh := bool(img.get("flip_h", false))
	var fv := bool(img.get("flip_v", false))
	if fh or fv:
		var shown := natural * f
		pos += Vector2(shown.x if fh else 0.0, shown.y if fv else 0.0).rotated(r)
	return Transform2D(r, Vector2(-f.x if fh else f.x, -f.y if fv else f.y), 0.0, pos)


## Write a per-axis factor as scale = f.x, stretch = [1, f.y / f.x] (the position is not touched).
static func set_factor(img: Dictionary, f: Vector2) -> void:
	var fx := maxf(0.000001, absf(f.x))
	var fy := maxf(0.000001, absf(f.y))
	img["scale"] = fx
	var sy := fy / fx
	img["stretch"] = [1.0, 1.0 if absf(sy - 1.0) < 0.000000001 else sy]


## Change the factor to `f` keeping the picture-local point `pivot_local` where it is on the map (rotation and flips
## aware). pos is moved accordingly.
static func scale_about(img: Dictionary, natural: Vector2, pivot_local: Vector2, f: Vector2) -> void:
	var m0 := xform(img, natural) * pivot_local
	set_factor(img, f)
	var m1 := xform(img, natural) * pivot_local
	var pos := Store.v2(img.get("pos", [0, 0])) + (m0 - m1)
	img["pos"] = [pos.x, pos.y]


## Can a picture with record `rec` be aligned to `grid` (img = the placed picture, {} = rotation 0)?
static func supported(grid: Dictionary, rec: Dictionary, img: Dictionary = {}) -> bool:
	return why_not(grid, rec, img).is_empty()


## Why not ("" = it can) — English source, translate at display.
static func why_not(grid: Dictionary, rec: Dictionary, img: Dictionary = {}) -> String:
	var gt := MapGeo.grid_type(grid)
	if gt == "none":
		return WHY_NO_GRID
	if rec.is_empty():
		return WHY_NO_RECORD
	var deg := Store.f(img.get("rotation", 0.0))
	if not MapProps.is_right_angle(deg):
		return WHY_ROTATED
	if scene_type_for(type_of(rec), MapProps.quarter(deg)) != (gt if GRID_TYPES.has(gt) else "square"):
		return WHY_TYPE
	return ""


## Put a placed picture onto the map lattice with its record: factor from the record (rotation / flips kept), then
## moved so the record's lattice node nearest `near_map` (map px; Vector2.INF = the picture's middle) lands on the
## nearest map lattice node. Returns false (nothing changed) if not supported.
static func place(img: Dictionary, natural: Vector2, rec: Dictionary, grid: Dictionary, near_map: Vector2 = Vector2.INF) -> bool:
	if not supported(grid, rec, img) or natural.x <= 0.0 or natural.y <= 0.0:
		return false
	var q := MapProps.quarter(Store.f(img.get("rotation", 0.0)))
	var xf := xform(img, natural)
	var target := near_map if near_map.is_finite() else xf * (natural * 0.5)
	var pivot := xf.affine_inverse() * target
	scale_about(img, natural, pivot, factor_for(rec, MapGeo.grid_px(grid), q))
	var m := xform(img, natural) * record_node(rec, pivot)
	var s := MapGeo.lattice_node(m, grid)
	var pos := Store.v2(img.get("pos", [0, 0])) + (s - m)
	img["pos"] = [pos.x, pos.y]
	return true


## The inverse of place(): the record a placed picture has relative to `grid` (its factor and where the map lattice
## lies in it). `base` gives aspect_lock / source (default: a new user record). {} if not at a right angle / no grid.
static func record_from_image(img: Dictionary, natural: Vector2, grid: Dictionary, base: Dictionary = {}) -> Dictionary:
	var gt := MapGeo.grid_type(grid)
	var deg := Store.f(img.get("rotation", 0.0))
	if gt == "none" or not MapProps.is_right_angle(deg):
		return {}
	var q := MapProps.quarter(deg)
	var t := scene_type_for(gt if GRID_TYPES.has(gt) else "square", q)   # the involution: the picture's own type
	var f := MapProps.factor(img)
	var k := axis_k(t, q)
	var g := MapGeo.grid_px(grid)
	var p := Vector2(g * k.x / f.x, g * k.y / f.y)
	var xf := xform(img, natural)
	var s := MapGeo.lattice_node(xf * (natural * 0.5), grid)
	var ln := xf.affine_inverse() * s
	var o := ln - p * node0(t)
	var src := str(base.get("source", "user"))
	return make(t, p, o, bool(base.get("aspect_lock", true)), src if SOURCES.has(src) else "user")

# ================================================================ "a picture becomes a map / scene"

## Apply a library picture's STORED alignment record to a map doc that wraps it (every path: Play.map_doc_for,
## CampaignOps.create_map_from_asset, LibraryView._map_from_image, EdMapPanel.set_background on an empty map).
## `img` = the doc's map_image of the picture (in doc.images or about to be added). The map grid follows the picture
## (as before): grid type = the record's, px = ppc.x, offset through the record's anchor; the picture at the corner,
## scale 1 along x, its y cells stretched to the same size (stretch [1, ppc.x / ppc.y]); doc.size grows / shrinks in y
## accordingly; the image carries its own ppc / ppc_y / grid_origin (a finished map keeps its alignment). opts:
## visible (bool, default true). Returns false (nothing changed) for a picture without a stored record — the callers
## keep their legacy behaviour then.
static func wrap_doc(doc: Dictionary, item: Dictionary, img: Dictionary, opts: Dictionary = {}) -> bool:
	if not has_align(item):
		return false
	var rec := record(item)
	var p := ppc(rec)
	var o := offset(rec)
	var t := type_of(rec)
	var fy := p.x / p.y
	img["pos"] = [0.0, 0.0]
	img["scale"] = 1.0
	img["rotation"] = 0.0
	img["stretch"] = [1.0, fy]
	img["fit"] = "free"
	img["ppc"] = snappedf(p.x, 0.0001)
	img["ppc_y"] = snappedf(p.y, 0.0001)
	img["grid_origin"] = [o.x, o.y]
	var size := Store.v2(doc.get("size", [3000, 2000]), Vector2(3000, 2000))
	doc["size"] = [size.x, maxf(64.0, roundf(size.y * fy))]
	if not (doc.get("grid") is Dictionary):
		doc["grid"] = Model.grid()
	var g: Dictionary = doc["grid"]
	g["type"] = t
	g["px"] = snappedf(p.x, 0.0001)
	var anchor := MapProps.wrap_offset(Vector2(o.x, o.y * fy), p.x, t)
	g["offset"] = [snappedf(anchor.x, 0.001), snappedf(anchor.y, 0.001)]
	g["visible"] = bool(opts.get("visible", true))
	return true
