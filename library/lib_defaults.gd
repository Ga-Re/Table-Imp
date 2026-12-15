class_name LibDefaults
extends RefCounted
## wave 10 (KEY assets): the per-asset DEFAULTS of a library item (the "AssetDefinition") and the one resolver of the
## natural size of a picture on the map. Static, headless-safe.
##
## RECORD  item.defaults (Model.library_item, additive; a missing key = the derived value of of()):
##   frame         default fixed layer of new instances: map | prop | mount | character | attachment | note
##   visible       new instances are shown to the players (false = GM only / hidden token)
##   locked        new instances cannot be dragged by accident (derived: true on the Map layer)
##   rotation      degrees for new instances
##   scale_mode    auto | dpi | cols | rows  — HOW BIG the picture is on the map (LIVE: every placed copy follows)
##   dpi           picture px per grid cell (scale_mode dpi)
##   cols / rows   the picture is N cells wide / high (scale_mode cols / rows)
##   label_mode    none | filename | custom — the canvas label new instances get
##   custom_label  label text for label_mode custom
##
## LIVE vs COPIED (user decision D3): the size keys are read every time a copy is drawn (ppc_for), so changing them
## resizes every placed copy in every map and scene. visible / locked / rotation / label / frame are COPIED into an
## instance when it is placed (apply_to) — later edits of the defaults touch existing copies only when the GM says so
## ("Edit defaults" asks; Play: PlayItems.apply_defaults, editor: MapEditorView.apply_asset_defaults).
##
## SIZE  ppc_for(item) = picture px per grid cell: dpi / width ÷ cols / height ÷ rows for the explicit modes; "auto" =
## meta.ppc (file name "<n>dpi" / "WxH" footprint, pack, library detail, default 256 for objects and tokens), else the
## picture's grid (meta.grid_px / width ÷ cols — map pictures: from the file name, detected or estimated), else
## Model.ASSET_PPC. MapAssets.ppc() (MapObject, Play's natural size) and the editor's image tool use it — one rule for
## the editor AND Play (before wave 10 a map picture placed as an object ignored its grid and came out 256 px per cell).
##
## FILE NAMES (user decision D6): "WxH" (1–3 digits each, 1x1 allowed: "Ogre_2x2", "map 30x20", "token-1x1@2x") and
## "<n>dpi" (1–4 digits; also ppi / ppc / px). WxH means the map grid (cols × rows) on the Map layer and the footprint
## in cells on every other layer — both give the same px per cell (width ÷ cols), so the import stores one value and
## the chosen layer only decides what the numbers are called and which tool takes the picture.

const KEYS: Array[String] = ["frame", "visible", "locked", "rotation", "scale_mode", "dpi", "cols", "rows", "label_mode", "custom_label"]
## Keys copied into new instances (D3) — "Edit defaults" may push them to the copies of the current scene / map.
const COPIED: Array[String] = ["frame", "visible", "locked", "rotation", "label_mode", "custom_label"]
## Keys read live (every placed copy follows).
const SIZE_KEYS: Array[String] = ["scale_mode", "dpi", "cols", "rows"]
const SCALE_MODES: Array[String] = ["auto", "dpi", "cols", "rows"]
const LABEL_MODES: Array[String] = ["none", "filename", "custom"]
## The six picture layers, back to front (Play's drop layers).
const FRAMES: Array[String] = ["map", "prop", "mount", "character", "attachment", "note"]
## English labels (translate at display).
const SCALE_LABELS := {"auto": "Automatic", "dpi": "Pixels per cell", "cols": "Cells wide", "rows": "Cells high"}
const LABEL_LABELS := {"none": "No label", "filename": "File name", "custom": "Custom text"}
## Long side up to this many cells in a "WxH" file name (and a picture that is not big) = a piece (prop, token …),
## not a battle map.
const PIECE_MAX_CELLS := 8
## Version marker of instances placed with the wave-10 size rule (LibDefaults.migrate_instance).
const SIZE_V := 1


## The defaults the item stores (may be partial / empty).
static func raw(item: Dictionary) -> Dictionary:
	var d: Variant = item.get("defaults", {})
	return d if d is Dictionary else {}


## The derived default layer of a library item ("" = not placeable as a picture: textures, sounds …).
static func frame_for(item: Dictionary) -> String:
	match str(item.get("kind", "")):
		"video":
			return "map"
		"composite":
			return "prop"
		"creature":
			return "character"
		"image", "handout":
			match str(item.get("category", "")):
				"map_image":
					return "map"
				"token", "portrait":
					return "character"
				"texture", "terrain", "path", "pattern", "roof", "wall", "light_texture":
					return ""
			return "prop"
	return ""


## The effective defaults: the stored ones over the derived ones (always every key).
static func of(item: Dictionary) -> Dictionary:
	var r := raw(item)
	var frame := str(r.get("frame", ""))
	if not FRAMES.has(frame):
		frame = frame_for(item)
	var mode := str(r.get("scale_mode", "auto"))
	if not SCALE_MODES.has(mode):
		mode = "auto"
	var lm := str(r.get("label_mode", "none"))
	if not LABEL_MODES.has(lm):
		lm = "none"
	return {
		"frame": frame,
		"visible": bool(r.get("visible", true)),
		"locked": bool(r.get("locked", frame == "map")),
		"rotation": Store.f(r.get("rotation", 0.0)),
		"scale_mode": mode,
		"dpi": maxf(0.0, Store.f(r.get("dpi", 0.0))),
		"cols": maxf(0.0, Store.f(r.get("cols", 0.0))),
		"rows": maxf(0.0, Store.f(r.get("rows", 0.0))),
		"label_mode": lm,
		"custom_label": str(r.get("custom_label", "")),
	}


## A clean defaults record from edited values (only known keys, typed).
static func clean(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in KEYS:
		if not d.has(k):
			continue
		match k:
			"frame":
				if FRAMES.has(str(d[k])):
					out[k] = str(d[k])
			"visible", "locked":
				out[k] = bool(d[k])
			"rotation":
				out[k] = wrapf(Store.f(d[k]), -180.0, 180.0)
			"scale_mode":
				if SCALE_MODES.has(str(d[k])):
					out[k] = str(d[k])
			"label_mode":
				if LABEL_MODES.has(str(d[k])):
					out[k] = str(d[k])
			"custom_label":
				out[k] = str(d[k]).strip_edges()
			_:
				out[k] = maxf(0.0, Store.f(d[k]))
	return out


## Store new defaults on a library item (merged over the old ones; Library.item_changed redraws every placed copy, so
## size changes are live). Returns the keys whose effective value changed.
static func save(item_id: String, changes: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var it := Library.get_item(item_id)
	if it.is_empty():
		return out
	var before := of(it)
	var d := raw(it).duplicate(true)
	d.merge(clean(changes), true)
	it["defaults"] = d
	var after := of(it)
	for k: String in KEYS:
		if before[k] != after[k]:
			out.append(k)
	if not out.is_empty():
		Library.save_item(it)
	return out

# ================================================================ size (LIVE)

## Picture px of an item (meta w / h; Vector2.ZERO = unknown).
static func pixel_size(item: Dictionary) -> Vector2:
	var meta: Variant = item.get("meta", {})
	if not (meta is Dictionary):
		return Vector2.ZERO
	return Vector2(Store.f((meta as Dictionary).get("w", 0.0)), Store.f((meta as Dictionary).get("h", 0.0)))


## Picture px per grid cell of a library item — THE size resolver (see the header). Always > 0.
static func ppc_for(item: Dictionary) -> float:
	var d := of(item)
	var px := pixel_size(item)
	match str(d["scale_mode"]):
		"dpi":
			if float(d["dpi"]) >= 1.0:
				return float(d["dpi"])
		"cols":
			if float(d["cols"]) > 0.0 and px.x > 0.0:
				return maxf(1.0, px.x / float(d["cols"]))
		"rows":
			if float(d["rows"]) > 0.0 and px.y > 0.0:
				return maxf(1.0, px.y / float(d["rows"]))
	return auto_ppc(item)


## The "auto" size: the picture's alignment record (wave 11: ppc along its x axis), else meta.ppc, else the picture's
## grid, else Model.ASSET_PPC.
static func auto_ppc(item: Dictionary) -> float:
	if MapFit.has_align(item):
		return MapFit.ppc(MapFit.raw(item)).x
	var meta: Variant = item.get("meta", {})
	if meta is Dictionary:
		var v := Store.f((meta as Dictionary).get("ppc", 0.0))
		if v > 0.0:
			return v
	if not item.is_empty():
		var st := MapProps.grid_status(item)
		if float(st["px"]) >= 8.0:
			return float(st["px"])
	return Model.ASSET_PPC


## The px per cell an instance placed BEFORE wave 10 was drawn with (meta.ppc or 256 — the picture's grid was ignored).
static func legacy_ppc(item: Dictionary) -> float:
	var meta: Variant = item.get("meta", {})
	if meta is Dictionary:
		var v := Store.f((meta as Dictionary).get("ppc", 0.0))
		if v > 0.0:
			return v
	return Model.ASSET_PPC


## Is the size of the picture KNOWN (an explicit mode, a file-name size, a declared / detected grid)? Play keeps a
## known size at the drop instead of fitting the picture to the layer (props ≤ 6 cells, characters 1 cell …).
static func size_known(item: Dictionary) -> bool:
	if str(of(item)["scale_mode"]) != "auto":
		return true
	var meta: Variant = item.get("meta", {})
	if meta is Dictionary and str((meta as Dictionary).get("size_source", "")) == "file":
		return true
	if meta is Dictionary and Store.f((meta as Dictionary).get("ppc", 0.0)) > 0.0:
		return false   # the 256 default of objects / tokens says nothing
	return str(MapProps.grid_status(item)["state"]) in ["file", "detected"]


## Natural size in cells (picture px ÷ ppc_for; Vector2.ZERO = unknown).
static func natural_cells(item: Dictionary) -> Vector2:
	var px := pixel_size(item)
	return px / ppc_for(item) if px.x > 0.0 and px.y > 0.0 else Vector2.ZERO


## Short text of the size for lists / the import preview: "2 × 2 cells · from the file name".
static func size_text(item: Dictionary) -> String:
	var c := natural_cells(item)
	if c.x <= 0.0:
		return I18n.t("size unknown")
	var mode := str(of(item)["scale_mode"])
	# fitlibrary-fix: a map picture with an alignment record — the record is the source, per axis (Maps layer: the map
	# grid follows ppc.x, the y cells are stretched to it)
	if mode == "auto" and MapFit.has_align(item) and frame_for(item) == "map":
		var px := pixel_size(item)
		var p := MapFit.ppc(MapFit.record(item))
		if px.x > 0.0 and px.y > 0.0 and p.x > 0.0 and p.y > 0.0:
			return "%s · %s" % [I18n.t("%s × %s cells") % [_num(px.x / p.x), _num(px.y / p.y)], I18n.t("aligned")]
	var t := I18n.t("%s × %s cells") % [_num(c.x), _num(c.y)]
	var src := ""
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	if mode != "auto":
		src = I18n.t(str(SCALE_LABELS[mode]))
	elif str(MapProps.grid_status(item)["state"]) == "file" and str(meta.get("grid_source", "")) == "user" and str(meta.get("size_source", "")) != "file":
		src = I18n.t("entered")
	elif str(meta.get("size_source", "")) == "file" or str(MapProps.grid_status(item)["state"]) == "file":
		src = I18n.t("from the file name")
	elif str(MapProps.grid_status(item)["state"]) == "detected":
		src = I18n.t("detected")
	elif str(MapProps.grid_status(item)["state"]) in ["check", "estimated"]:
		src = I18n.t("estimated")
	return t if src.is_empty() else "%s · %s" % [t, src]


static func _num(v: float) -> String:
	var r := snappedf(v, 0.1)
	return str(int(r)) if is_equal_approx(r, roundf(r)) else String.num(r, 1)

# ================================================================ file names (D6)

## Size hints in a file name: {cols, rows} from "WxH" (1–250 each, 1x1 allowed) and {dpi} from "<n>dpi" (1–4 digits,
## also ppi / ppc / px; 8–4000). Case and separators do not matter ("Ogre_2x2", "map 30x20 140dpi", "token-1x1@2x").
static func name_size(file_name: String) -> Dictionary:
	var out := {}
	var low := file_name.get_file().get_basename().to_lower() if file_name.contains("/") else file_name.to_lower()
	var re := RegEx.new()
	re.compile("(?<![0-9])([0-9]{1,3})\\s*[x×]\\s*([0-9]{1,3})(?![0-9])")
	for m in re.search_all(low):
		var c := m.get_string(1).to_int()
		var r := m.get_string(2).to_int()
		# "@2x" (retina suffix) has no second number and never matches; "x" between two numbers only
		if c >= 1 and r >= 1 and c <= 250 and r <= 250:
			out["cols"] = c
			out["rows"] = r
			break
	re.compile("(?<![0-9])([0-9]{1,4})\\s*(dpi|ppi|ppc|px)(?![a-z])")
	var m2 := re.search(low)
	if m2 != null:
		var v := m2.get_string(1).to_int()
		if v >= 8 and v <= 4000:
			out["dpi"] = v
	return out


## px per cell a "WxH" footprint gives a w × h picture: width ÷ cols when the cells come out square (within 4 %), the
## swapped reading (rows × cols) when only that fits, else width ÷ cols. 0 = no size.
static func ppc_from_cells(w: float, h: float, cols: float, rows: float) -> float:
	if w <= 0.0 or h <= 0.0 or cols <= 0.0 or rows <= 0.0:
		return 0.0
	var gx := w / cols
	var gy := h / rows
	if absf(gx - gy) / maxf(gx, gy) < 0.04:
		return (gx + gy) * 0.5
	var sx := w / rows
	var sy := h / cols
	if absf(sx - sy) / maxf(sx, sy) < 0.04:
		return (sx + sy) * 0.5
	return gx


## Size meta from a file name for a w × h picture placed / imported on a fixed layer (D6): on the Map layer the WxH is
## the map grid ({grid_px, cols, rows, grid_source "file"}); on any other layer the footprint ({ppc, cols, rows,
## size_source "file"}); dpi alone = px per cell for every layer. {} = the name says nothing.
static func meta_for_layer(file_name: String, w: float, h: float, frame: String) -> Dictionary:
	var ns := name_size(file_name)
	var px := 0.0
	var cols := 0
	var rows := 0
	if ns.has("cols"):
		px = ppc_from_cells(w, h, float(ns["cols"]), float(ns["rows"]))
		cols = int(ns["cols"])
		rows = int(ns["rows"])
		if px > 0.0 and absf(w / px - rows) < absf(w / px - cols) and cols != rows:
			var t := cols
			cols = rows
			rows = t
	elif ns.has("dpi"):
		px = float(ns["dpi"])
	if px <= 0.0:
		return {}
	var out := {}
	if frame == "map":
		out["grid_px"] = snappedf(px, 0.01)
		out["grid_source"] = "file"
	else:
		out["ppc"] = snappedf(px, 0.01)
		out["size_source"] = "file"
	if cols > 0:
		out["cols"] = cols
		out["rows"] = rows
	return out

# ================================================================ labels + placement (COPIED keys)

## The canvas label a NEW instance gets ("" = none).
static func label_text(item: Dictionary, defaults: Dictionary = {}) -> String:
	var d := defaults if not defaults.is_empty() else of(item)
	match str(d.get("label_mode", "none")):
		"filename":
			return str(item.get("name", ""))
		"custom":
			return str(d.get("custom_label", ""))
	return ""


## Copy the asset's defaults into a NEW instance (every placement path: Play drops, editor tools, palette / Finder
## drops). kind: "object" / "runtime" (map_object dictionaries), "image" (map_image), "token". Sets visibility
## (gm_only / hidden), lock, rotation and the label (tokens: the name); the layer is the caller's business (the
## chosen layer wins over the default one). Returns the instance.
static func apply_to(inst: Dictionary, item: Dictionary, kind: String) -> Dictionary:
	if item.is_empty():
		return inst
	var d := of(item)
	var rot := float(d["rotation"])
	match kind:
		"token":
			inst["hidden"] = not bool(d["visible"])
			inst["locked"] = bool(d["locked"])
			inst["rotation"] = fposmod(rot, 360.0)
			var lbl := label_text(item, d)
			if str(d["label_mode"]) == "custom" and not lbl.is_empty():
				inst["name"] = lbl
		_:
			inst["gm_only"] = not bool(d["visible"])
			inst["locked"] = bool(d["locked"])
			inst["rotation"] = wrapf(rot, -180.0, 180.0)
			inst["label"] = label_text(item, d)
			if kind == "image" and str(d["label_mode"]) == "custom":
				inst["name"] = str(d["custom_label"])
			inst["size_v"] = SIZE_V
	return inst


## Push changed COPIED defaults onto an existing instance (Edit defaults → "also update the copies"). keys ⊆ COPIED
## ("frame" is handled by the callers: a layer change may convert the instance). Returns true if anything changed.
static func push_to(inst: Dictionary, item: Dictionary, kind: String, keys: PackedStringArray) -> bool:
	var d := of(item)
	var before := inst.duplicate(true)
	for k in keys:
		match k:
			"visible":
				if kind == "token":
					inst["hidden"] = not bool(d["visible"])
				else:
					inst["gm_only"] = not bool(d["visible"])
			"locked":
				inst["locked"] = bool(d["locked"])
			"rotation":
				inst["rotation"] = fposmod(float(d["rotation"]), 360.0) if kind == "token" else wrapf(float(d["rotation"]), -180.0, 180.0)
			"label_mode", "custom_label":
				if kind == "token":
					if str(d["label_mode"]) == "custom" and not str(d["custom_label"]).is_empty():
						inst["name"] = str(d["custom_label"])
				else:
					inst["label"] = label_text(item, d)
	return inst != before


## One-time size migration of an instance placed before wave 10 (map_object / scene item dictionaries): its asset is a
## map picture whose grid is known, so ppc_for() now draws it with the picture's grid instead of 256 px per cell.
## assets-fix: EVERY such copy keeps its size on the map (scale compensated: scale × now / old) — also the untouched
## ones at scale 1 (wave-9 Play put map pictures on the Maps layer at scale 1), so old maps and scenes open unchanged
## and tokens aligned to them still line up. Marks the instance (size_v). Returns true if it changed.
static func migrate_instance(d: Dictionary) -> bool:
	if d.has("size_v"):
		return false
	var id := str(d.get("asset_id", ""))
	if id.is_empty() or not Library.has_item(id):
		return false
	var it := Library.get_item(id)
	var now := ppc_for(it)
	var old := legacy_ppc(it)
	if is_equal_approx(now, old):
		return false   # drawn the same as before: nothing to do (no marker, the file stays as it was)
	d["size_v"] = SIZE_V
	var sc := Store.f(d.get("scale", 1.0), 1.0)
	d["scale"] = snappedf(sc * now / old, 0.0001)
	return true

# ================================================================ map images placed from the library (assets-fix)

## Scale of a map image placed from the library onto the Maps layer of a map with `grid_px` px per cell: the asset's
## cells match the map's cells — the same size Play gives the picture (one resolver: ppc_for).
static func image_scale(item: Dictionary, grid_px: float) -> float:
	return snappedf(maxf(1.0, grid_px) / ppc_for(item), 0.000001)


## D3 for map images (map_image dictionaries): a picture sized from its asset (asset_ppc > 0) follows a later change of
## the asset's size (Edit defaults: size mode / dpi / cells, or a re-detected grid): scale × old / new, the picture's
## middle stays where it is. Pictures with their own size never follow: asset_ppc 0 (old maps, the first picture of a
## map), a calibrated px per cell on this map (ppc), or a "grid" / "stretch" fit (the map grid / size follows THEM).
## Called by MapView whenever it draws a map image (so undo / redo / reload / other maps all show the live size).
## Returns true if the dictionary changed.
## wave 11 (fitcore): PER AXIS — `asset_ppc` is the asset's px per cell along the picture's x axis, `asset_ppc_y` along y
## (a MISSING key = asset_ppc: placed uniform, before alignment records existed — never a Model default). The asset's y
## size = ppc_for × aspect_for (its alignment record). A picture with a stored alignment record keeps its LATTICE PHASE:
## it is scaled about the record's lattice node nearest its middle and, given the map `grid` it lies on (MapView / the
## level ghost pass it), re-snapped so that node sits on the nearest map lattice node (like fit "image"); without a
## record the middle stays (as before). fitcore-fix: an OFFSET-only change of the record re-snaps too, for a picture
## stamped with the offset it follows (`asset_align_o`, see stamp_align; a missing stamp = legacy, not followed).
static func follow_image(d: Dictionary, grid: Dictionary = {}) -> bool:
	var was := Store.f(d.get("asset_ppc", 0.0))
	if was <= 0.0:
		return false
	if Store.f(d.get("ppc", 0.0)) >= 1.0 or str(d.get("fit", "free")) in ["grid", "stretch"]:
		return false
	var id := str(d.get("asset_id", ""))
	if id.is_empty() or not Library.has_item(id):
		return false
	var it := Library.get_item(id)
	var now := ppc_for(it)
	var was_y := Store.f(d.get("asset_ppc_y", was), was)
	if was_y <= 0.0:
		was_y = was
	var now_y := now * aspect_for(it)
	var aligned := MapFit.has_align(it)
	var rec := MapFit.record(it) if aligned else {}
	if is_equal_approx(now, was) and is_equal_approx(now_y, was_y):
		# fitcore-fix (wave 11): an OFFSET-only change of the alignment record (same cell size) moves the record's
		# lattice inside the picture — re-snap the copy (kx = ky = 1 below) if it was stamped with another offset
		# (asset_align_o; a MISSING stamp = legacy: placed before stamps existed, offset changes are not followed until
		# the next size follow stamps it). Nothing to do without a map grid it can be aligned to.
		if not aligned or not d.has("asset_align_o") or grid.is_empty() or not MapFit.supported(grid, rec, d):
			return false
		var p := MapFit.ppc(rec)
		if MapFit.offset_distance(Store.v2(d["asset_align_o"]), MapFit.offset(rec), p, MapFit.type_of(rec)) <= 0.01:
			return false   # the same lattice (0.01 picture px)
	var kx := was / now
	var ky := was_y / now_y
	var px := pixel_size(it)
	var pivot := px * 0.5
	if aligned and px.x > 0.0 and px.y > 0.0:
		pivot = MapFit.record_node(rec, px * 0.5)
	var m0 := MapFit.xform(d, px) * pivot
	var sc := maxf(0.000001, Store.f(d.get("scale", 1.0), 1.0))
	if is_equal_approx(kx, ky):
		d["scale"] = snappedf(sc * kx, 0.000001)   # uniform change: the stretch stays exactly as it was
	else:
		var f := MapProps.factor(d)
		MapFit.set_factor(d, Vector2(f.x * kx, f.y * ky))
		d["scale"] = snappedf(Store.f(d["scale"], 1.0), 0.000001)
	if px.x > 0.0 and px.y > 0.0:
		var np := Store.v2(d.get("pos", [0, 0])) + m0 - MapFit.xform(d, px) * pivot
		if aligned and not grid.is_empty() and MapFit.supported(grid, rec, d):
			np += MapGeo.lattice_node(m0, grid) - m0   # the pivot node (still at m0) → onto the nearest map lattice node
		d["pos"] = [snappedf(np.x, 0.01), snappedf(np.y, 0.01)]
	d["asset_ppc"] = now
	if d.has("asset_ppc_y") or not is_equal_approx(now_y, now):
		d["asset_ppc_y"] = now_y
	stamp_align(d, it)
	return true


## fitcore-fix (wave 11): stamp a map image that follows its asset with the record OFFSET it now follows
## (`asset_align_o` [x, y], picture px; an OPTIONAL key — never a Model default, a MISSING key = legacy) so a later
## offset-only change of the record re-snaps it (follow_image). A picture without a record drops a stale stamp.
static func stamp_align(d: Dictionary, item: Dictionary) -> void:
	if MapFit.has_align(item):
		var o := MapFit.offset(MapFit.record(item))
		d["asset_align_o"] = [o.x, o.y]
	else:
		d.erase("asset_align_o")


## wave 11 (fitcore): y / x px per cell of a library picture (its alignment record; 1 without one). Map pictures only —
## objects and scene items stay uniform (user decision M12).
static func aspect_for(item: Dictionary) -> float:
	return MapFit.aspect(MapFit.raw(item)) if MapFit.has_align(item) else 1.0
