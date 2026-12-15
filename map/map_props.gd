class_name MapProps
extends RefCounted
## Map properties (wave 7), pure and headless-safe: the map's background image (which one, how it is
## fitted to the grid / the map), grid calibration math and the migration of older map documents.
##
## Background image = the entry of `doc.images` with `background: true`; maps from before wave 7 have no
## flag → the first image on the ground layer (the lowest one drawn) counts as the background.
## Fit modes (Model.map_image().fit):
##   free     position / scale as set by hand
##   grid     "grid follows image": grid.px = image px per cell × scale, grid offset = image corner
##   image    "image follows grid": scale = grid.px / image px per cell (the picture's cells match the map grid)
##   stretch  the image (rotated) exactly covers the map rectangle (non-uniform `stretch`)
## Units: map px; image px per cell = px of the picture file per grid cell drawn in it.

const FIT_MODES: Array[String] = ["free", "grid", "image", "stretch"]
## English labels / tooltips, translated at display.
const FIT_LABELS := {"free": "Free", "grid": "Grid follows image", "image": "Image follows grid", "stretch": "Stretch to map"}
const FIT_TIPS := {
	"free": "Position and scale as you set them",
	"grid": "The grid takes the cell size of the picture (image px per cell × scale)",
	"image": "The picture is scaled so that its cells match the map grid",
	"stretch": "The picture covers the whole map (may distort)",
}


## Fill keys added in wave 7 into the image entries and map sounds of an (older) map document.
## Map-level keys (grid.tv_visible, map_sounds …) are filled by Model.fill(doc, Model.map()). Returns doc.
static func migrate(doc: Dictionary) -> Dictionary:
	var img_def := Model.map_image()
	img_def.erase("id")
	for img: Variant in doc.get("images", []):
		if img is Dictionary:
			Model.fill(img, img_def)
	if not (doc.get("map_sounds") is Array):
		doc["map_sounds"] = []
	var snd_def := Model.map_sound_entry()
	var keep: Array = []
	for e: Variant in doc["map_sounds"]:
		if e is Dictionary:
			if str((e as Dictionary).get("id", "")).is_empty():
				(e as Dictionary)["id"] = Store.new_id()
			Model.fill(e, snd_def)
			keep.append(e)
	if keep.size() != (doc["map_sounds"] as Array).size():
		doc["map_sounds"] = keep
	return doc

# ================================================================ background image

## mapgap-fix: a map that is nothing but a library picture "wrapped" into a map (Play.map_doc_for for a scene whose
## map is an image / video, campaign "map from picture", maps of that shape from before wave 8): one untouched
## picture at the map's corner, the grid at the picture's cell size but at offset 0 – while the picture's own lines
## cross at item_grid_origin(). Moves the grid through that crossing (in place) and returns true; any other map is
## left alone (false). `item` = the picture's library item. Called by MapView.set_map, so the editor, Play and the
## TV draw the grid on the picture's lines.
static func align_wrapped_grid(doc: Dictionary, item: Dictionary) -> bool:
	var imgs: Variant = doc.get("images", [])
	if not (imgs is Array) or (imgs as Array).size() != 1 or not ((imgs as Array)[0] is Dictionary):
		return false
	var img: Dictionary = (imgs as Array)[0]
	if item.is_empty() or str(img.get("asset_id", "")) != str(item.get("id", "")) or not str(item.get("kind", "")) in ["image", "video"]:
		return false
	var levels: Variant = doc.get("levels", [])
	if levels is Array and (levels as Array).size() > 1:
		return false
	for key: String in ["walls", "objects", "tokens", "lights", "regions", "paths", "shapes", "drawings", "waters", "roofs"]:
		if doc.get(key) is Array and not (doc[key] as Array).is_empty():
			return false
	var grid: Variant = doc.get("grid", {})
	if not (grid is Dictionary) or str((grid as Dictionary).get("type", "square")) != "square":
		return false
	var g: Dictionary = grid
	if Store.v2(g.get("offset", [0, 0])).length() > 0.001:
		return false
	var st := grid_status(item)
	var origin: Vector2 = st["origin"]
	var px := float(st["px"])
	if not str(st["state"]) in ["file", "detected"] or origin.length() < 0.001 or absf(Store.f(g.get("px", 0.0)) - px) > 0.01:
		return false
	# the picture exactly as wrapped: at the corner, unscaled, unrotated, no own calibration
	if Store.v2(img.get("pos", [0, 0])).length() > 0.001 or absf(Store.f(img.get("scale", 1.0), 1.0) - 1.0) > 0.000001 \
			or absf(Store.f(img.get("rotation", 0.0))) > 0.001 or Store.v2(img.get("stretch", [1, 1]), Vector2.ONE) != Vector2.ONE \
			or Store.f(img.get("ppc", 0.0)) >= 1.0 or Store.v2(img.get("grid_origin", [0, 0])).length() > 0.001 \
			or str(img.get("fit", "free")) != "free" or bool(img.get("background", false)):
		return false   # (a picture the editor made the background was placed with the grid through its crossing)
	var o := wrap_offset(origin, px)
	g["offset"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
	return true


## Index of the background image in doc.images (-1 = the map has no background: no image, or only images on
## layers above the first one).
static func background_index(doc: Dictionary) -> int:
	var imgs: Array = doc.get("images", [])
	if imgs.is_empty():
		return -1
	for i in imgs.size():
		if imgs[i] is Dictionary and bool((imgs[i] as Dictionary).get("background", false)):
			return i
	var first_layer := "ground"
	var layers: Array = doc.get("layers", [])
	if not layers.is_empty() and layers[0] is Dictionary:
		first_layer = str((layers[0] as Dictionary).get("id", "ground"))
	for i in imgs.size():
		if imgs[i] is Dictionary and str((imgs[i] as Dictionary).get("layer", "ground")) == first_layer:
			return i
	# images only on higher layers are overlays (props, roofs …), never the background
	return -1


## The background image entry ({} = none). The dictionary of the document (edit in place).
static func background(doc: Dictionary) -> Dictionary:
	var i := background_index(doc)
	return doc["images"][i] if i >= 0 else {}


## Image px per grid cell a library item declares (meta.grid_px, or width / cols); 0 = unknown.
## Known = from the file name / pack / user input, or detected by image analysis with high confidence (wave 8).
## An estimate (importer's size guess, a weak or "please check" detection) does NOT count as known – see
## item_ppc_estimate() / grid_status().
static func item_ppc(item: Dictionary) -> float:
	var st := grid_status(item)
	return float(st["px"]) if str(st["state"]) in ["file", "detected"] else 0.0


## True if the item's cell size is only an estimate (the importer's guess or an unsure detection).
static func is_grid_guess(item: Dictionary) -> bool:
	return str(grid_status(item)["state"]) in ["estimated", "check"]


## The estimated px per cell (importer's guess or an unsure detection) – a starting point only; 0 = none.
static func item_ppc_estimate(item: Dictionary) -> float:
	var st := grid_status(item)
	return float(st["px"]) if str(st["state"]) in ["estimated", "check"] else 0.0


## Where the cell size of a library picture comes from (wave 8, KEY mapgap; see Library "grid detection"):
## {state, px, origin: Vector2 (a grid line crossing in picture px), confidence} with state
##   "file"       declared (file name "30x20" / "70px", pack, entered by the user)      → known
##   "detected"   found by image analysis with confidence >= LibGridDetect.HIGH          → known
##   "check"      found with medium confidence ("detected – please check")               → start value
##   "estimated"  guessed from the image size or a weak detection                        → start value
##   "unknown"    nothing
## + note (mapgap-fix): why a "check" / "estimated" detection is unsure – "tiles" (straight seams that may be floor
## tiles), "small" (cells below LibGridDetect.MIN_CELL), "stagger" (a floor pattern: bricks, parquet …), "hex_h" /
## "hex_v" (a hex grid: px = hex size, origin = lattice offset), "axis" (lines in one direction only), else "".
static func grid_status(item: Dictionary) -> Dictionary:
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	var gp := Store.f(meta.get("grid_px", 0.0))
	var origin := Store.v2(meta.get("grid_origin", [0, 0])) if meta.get("grid_origin") is Array else Vector2.ZERO
	var conf := Store.f(meta.get("grid_confidence", 0.0))
	var src := str(meta.get("grid_source", ""))
	if gp >= 8.0:
		var state := "file"
		if src == "detected":
			state = "detected" if conf >= LibGridDetect.HIGH else ("check" if conf >= LibGridDetect.MEDIUM else "estimated")
		elif src == "estimated" or meta.get("grid_guess", false) == true:
			state = "estimated"
		# mapgap-fix: the detector's reason for an unsure result ("tiles", "small", "stagger"); "" for known values
		var note := str(meta.get("grid_note", "")) if state in ["check", "estimated"] else ""
		return {"state": state, "px": gp, "origin": origin, "confidence": conf, "note": note}
	var cols := Store.f(meta.get("cols", 0.0))
	var w := Store.f(meta.get("w", 0.0))
	if cols >= 1.0 and w > 0.0 and w / cols >= 8.0:
		return {"state": "file", "px": w / cols, "origin": Vector2.ZERO, "confidence": 1.0, "note": ""}
	return {"state": "unknown", "px": 0.0, "origin": Vector2.ZERO, "confidence": 0.0, "note": ""}


## The picture's grid line crossing a library item declares / was detected (picture px; ZERO = its corner).
static func item_grid_origin(item: Dictionary) -> Vector2:
	return grid_status(item)["origin"]


## English UI text for a grid status (translate at display): "from the file", "detected", …
static func grid_source_label(state: String) -> String:
	match state:
		"file":
			return "from the file"
		"detected":
			return "detected"
		"check":
			return "detected – please check"
		"estimated":
			return "estimated – calibrate"
	return "unknown"


## English UI sentence for a detection note (grid_status().note; translate at display), "" = none.
static func grid_note_text(note: String) -> String:
	match note:
		"tiles":
			return "The lines may be floor tiles rather than a drawn grid."
		"small":
			return "Very small cells – make sure this is the grid and not a floor pattern."
		"stagger":
			# mapgap-fix r2: neutral – a hex grid the detector could not confirm also has staggered edges
			return "No square grid found: the lines are staggered like a floor pattern (bricks, flagstones, parquet). If this is a hex map, choose a hex grid and calibrate it."
		"hex_h":
			return "The picture shows a hex grid (pointy-top rows), not a square one. Use the grid type “Hex (rows)” and calibrate it."
		"hex_v":
			return "The picture shows a hex grid (flat-top columns), not a square one. Use the grid type “Hex (columns)” and calibrate it."
		"axis":
			return "Grid lines were found in one direction only, so the grid position is unknown – calibrate the grid on the picture."
	return ""


## mapgap-fix r2: the hex grid type the detector recognised in a library picture ("hex_h" | "hex_v"), "" = none.
## grid_status(item).px is then the hex size (distance of neighbouring centres) and .origin the lattice offset.
static func item_hex_type(item: Dictionary) -> String:
	# wave 11 (fitcore): an explicit grid type (alignment record / meta.grid_type) wins — the detector's note is dropped
	# once the user confirms a size, the type must not be lost with it
	var explicit := _item_explicit_type(item)
	if not explicit.is_empty():
		return explicit if explicit in ["hex_h", "hex_v"] else ""
	var st := grid_status(item)
	var note := str(st.get("note", ""))
	return note if note in ["hex_h", "hex_v"] else ""


## wave 11 (fitcore): the grid type of a library picture's own grid: "square" | "hex_h" | "hex_v" | "iso" — the
## alignment record (meta.align.grid_type), else meta.grid_type, else a recognised hex (detector note), else "square".
static func item_grid_type(item: Dictionary) -> String:
	var explicit := _item_explicit_type(item)
	if not explicit.is_empty():
		return explicit
	var hex := item_hex_type(item)
	return hex if not hex.is_empty() else "square"


static func _item_explicit_type(item: Dictionary) -> String:
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	var al: Variant = meta.get("align")
	if al is Dictionary and str((al as Dictionary).get("grid_type", "")) in MapFit.GRID_TYPES:
		return str((al as Dictionary)["grid_type"])
	var t := str(meta.get("grid_type", ""))
	return t if t in MapFit.GRID_TYPES else ""


## Image px per cell of a placed image: its own (calibrated / entered) value, else the library item's.
static func image_ppc(img: Dictionary, item: Dictionary = {}) -> float:
	var own := Store.f(img.get("ppc", 0.0))
	return own if own >= 1.0 else item_ppc(item)


## wave 11 (fitcore): picture px per cell along the picture's Y axis (per-axis alignment): the image's own `ppc_y`
## (a MISSING key = its ppc, i.e. uniform — never a Model default), else the library picture's alignment record
## (ppc × its aspect), else image_ppc(). 0 = unknown.
static func image_ppc_y(img: Dictionary, item: Dictionary = {}) -> float:
	var own := Store.f(img.get("ppc", 0.0))
	if own >= 1.0:
		var oy := Store.f(img.get("ppc_y", 0.0))
		return oy if oy >= 1.0 else own
	var ip := item_ppc(item)
	if ip >= 1.0 and MapFit.has_align(item):
		return ip * MapFit.aspect(MapFit.record(item))
	return ip


## Where the effective px per cell of a placed picture comes from (wave 8): {px, state} with state
## "own" (calibrated / entered on this map) or the library item's grid_status state ("file", "detected",
## "check", "estimated", "unknown"). px is the value to SHOW (an estimate included); image_ppc() is the one to
## USE for fits (known values only).
static func image_ppc_info(img: Dictionary, item: Dictionary = {}) -> Dictionary:
	var own := Store.f(img.get("ppc", 0.0))
	if own >= 1.0:
		return {"px": own, "state": "own"}
	var st := grid_status(item)
	return {"px": float(st["px"]), "state": str(st["state"])}


## The picture's grid phase in picture px: its own (calibrated / picked on this map) or, while it has none, the
## one the library detected / declared for the picture file.
static func image_origin(img: Dictionary, item: Dictionary = {}) -> Vector2:
	var own := Store.v2(img.get("grid_origin", [0, 0]))
	if own != Vector2.ZERO or Store.f(img.get("ppc", 0.0)) >= 1.0 or item.is_empty():
		return own
	return item_grid_origin(item)


## Rotation in quarter turns 0..3 (the nearest multiple of 90°).
static func quarter(deg: float) -> int:
	return posmod(roundi(deg / 90.0), 4)


## True if `deg` is a multiple of 90° (within 0.01°). Wave 8: backgrounds rotate freely; the fit modes that align
## the picture's grid with the (axis-aligned) map grid only exist at right angles.
static func is_right_angle(deg: float) -> bool:
	return absf(deg - roundf(deg / 90.0) * 90.0) <= 0.01


## Angle normalised to 0 ≤ deg < 360 (0.01° steps).
static func norm_deg(deg: float) -> float:
	var d := snappedf(fposmod(deg, 360.0), 0.01)
	return 0.0 if d >= 360.0 else d


## Can `mode` be applied to a picture at its rotation? ("free" always; the others only at right angles.)
static func fit_possible(img: Dictionary, mode: String) -> bool:
	return mode == "free" or is_right_angle(Store.f(img.get("rotation", 0.0)))


## Repeat of a grid's offset lattice: squares (px, px); pointy-top hex rows (px, 2 · row distance); flat-top hex
## columns (2 · column distance, px). Offsets / origins are only meaningful modulo this.
static func grid_period(px: float, type: String = "square") -> Vector2:
	match type:
		"hex_h":
			return Vector2(px, 2.0 * MapGeo.HEX_H * px)
		"hex_v":
			return Vector2(2.0 * MapGeo.HEX_H * px, px)
		"iso":
			return Vector2(px, MapGeo.ISO_H * px)   # wave 11: diamond width × height (+ the half-shifted nodes between)
	return Vector2(px, px)


## `p` wrapped into the grid's offset lattice (see grid_period).
static func wrap_offset(p: Vector2, px: float, type: String = "square") -> Vector2:
	var per := grid_period(px, type)
	if per.x < 0.0001 or per.y < 0.0001:
		return p
	return Vector2(fposmod(p.x, per.x), fposmod(p.y, per.y))


## Per-axis factor of an image (scale × stretch).
static func factor(img: Dictionary) -> Vector2:
	var sc := maxf(0.001, Store.f(img.get("scale", 1.0), 1.0))
	var st := Store.v2(img.get("stretch", [1.0, 1.0]), Vector2.ONE)
	if st.x <= 0.0 or st.y <= 0.0:
		st = Vector2.ONE
	return Vector2(sc * st.x, sc * st.y)


## Factor along the MAP axes: at 90° / 270° the map's x axis is the picture's y axis. At other angles neither
## map axis follows a picture axis: the mean factor on both.
static func map_axis_factor(img: Dictionary) -> Vector2:
	var f := factor(img)
	var deg := Store.f(img.get("rotation", 0.0))
	if not is_right_angle(deg):
		var m := (f.x + f.y) * 0.5
		return Vector2(m, m)
	return Vector2(f.y, f.x) if quarter(deg) % 2 == 1 else f


## Picture px per cell from a calibrated map cell size `px`. `axis` = the map axis that was measured
## (0 = x, 1 = y, -1 = both → mean), so rotated, non-uniformly stretched pictures give the right value.
static func ppc_from_map_px(img: Dictionary, px: float, axis: int = -1) -> float:
	var f := map_axis_factor(img)
	match axis:
		0:
			return px / maxf(0.000001, f.x)
		1:
			return px / maxf(0.000001, f.y)
	return (px / maxf(0.000001, f.x) + px / maxf(0.000001, f.y)) * 0.5


## Node transform of a placed image: picture (natural) px → map px.
static func image_xform(img: Dictionary) -> Transform2D:
	return Transform2D(deg_to_rad(Store.f(img.get("rotation", 0.0))), factor(img), 0.0, Store.v2(img.get("pos", [0, 0])))


## The picture's own grid origin (a grid line crossing in picture px, mod the grid period; [0, 0] = its corner).
## Hex grids (wave 8): the lattice anchor (= what the map grid's offset is for the map), not wrapped.
static func grid_origin(img: Dictionary, ppc: float = 0.0, type: String = "square") -> Vector2:
	var o := Store.v2(img.get("grid_origin", [0, 0]))
	if ppc >= 1.0 and type == "square":
		o = wrap_offset(o, ppc)
	return o


## Grid origin in picture px for a map grid crossing at `map_point` (e.g. the calibrated grid offset).
static func origin_for(img: Dictionary, map_point: Vector2, ppc: float, type: String = "square") -> Vector2:
	var local := image_xform(img).affine_inverse() * map_point
	if ppc >= 1.0 and type == "square":
		local = wrap_offset(local, ppc)   # a hex lattice in picture space depends on the rotation: kept as measured
	return Vector2(snappedf(local.x, 0.01), snappedf(local.y, 0.01))


## Map position of the picture's grid origin (a crossing of the picture's own grid).
static func origin_on_map(img: Dictionary, ppc: float = 0.0, type: String = "square") -> Vector2:
	return image_xform(img) * grid_origin(img, ppc, type)


## Drawn size before rotation (natural texture size × scale × stretch).
static func shown_size(img: Dictionary, natural: Vector2) -> Vector2:
	return natural * factor(img)


## Map-space bounding rect of an image of drawn size `size` at `pos` rotated by `deg` (pivot = pos).
static func rotated_bounds(pos: Vector2, size: Vector2, deg: float) -> Rect2:
	return Transform2D(deg_to_rad(deg), pos) * Rect2(Vector2.ZERO, size)


## Node position that puts the top-left corner of the rotated image's bounds at `offset`.
static func pos_for_offset(offset: Vector2, size: Vector2, deg: float) -> Vector2:
	return offset - rotated_bounds(Vector2.ZERO, size, deg).position


## Top-left corner of the image's bounds in map space (what the UI calls "offset").
static func offset_of(img: Dictionary, natural: Vector2) -> Vector2:
	return rotated_bounds(Store.v2(img.get("pos", [0, 0])), shown_size(img, natural), Store.f(img.get("rotation", 0.0))).position


## Bounds size of the (rotated) image.
static func bounds_size(img: Dictionary, natural: Vector2) -> Vector2:
	return rotated_bounds(Vector2.ZERO, shown_size(img, natural), Store.f(img.get("rotation", 0.0))).size


## Compute a fit. Returns the values to write: {"image": {pos, scale, stretch, rotation, fit},
## "grid": {px, offset} (only keys that change)}. Pure: nothing is modified.
##   natural  natural size of the picture in map px at scale 1 (texture size × library texture scale)
##   ppc      image px per cell (MapProps.image_ppc) — needed by "grid" / "image", 0 = unknown
## "grid" / "image" keep the picture's own grid phase (img.grid_origin): its grid crossings, not its corner,
## land on the map grid. Wave 8: the rotation is kept as it is (any angle); "grid", "image" and "stretch" need a
## right angle (an axis-aligned map grid cannot follow a picture rotated by e.g. 30°) – at other angles the
## result is "free" with the picture unchanged (callers check fit_possible() first and explain it).
static func fit(doc: Dictionary, img: Dictionary, natural: Vector2, mode: String, ppc: float, ppc_y: float = 0.0) -> Dictionary:
	var deg := norm_deg(Store.f(img.get("rotation", 0.0)))
	if is_right_angle(deg):
		deg = float(quarter(deg)) * 90.0
	elif mode != "free":
		mode = "free"
	var grid: Dictionary = doc.get("grid", {})
	var gtype := str(grid.get("type", "square"))
	var gpx := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
	var map_size := Store.v2(doc.get("size", [3000, 2000]))
	var sc := maxf(0.001, Store.f(img.get("scale", 1.0), 1.0))
	# wave 11 (fitcore): per-axis picture cells (an aligned picture: ppc_y ≠ ppc) survive "grid" / "image" fits — the
	# y axis gets stretch ppc / ppc_y; ppc_y 0 = the image's own ppc_y when `ppc` is its own ppc, else uniform
	if ppc_y < 1.0:
		ppc_y = ppc
		var own := Store.f(img.get("ppc", 0.0))
		if own >= 1.0 and absf(own - ppc) < 0.0001 and Store.f(img.get("ppc_y", 0.0)) >= 1.0:
			ppc_y = Store.f(img["ppc_y"])
	var k := MapFit.axis_k(gtype, quarter(deg))
	var stretch := Vector2.ONE
	if mode == "free":
		stretch = Store.v2(img.get("stretch", [1.0, 1.0]), Vector2.ONE)
	elif mode in ["grid", "image"] and ppc >= 1.0:
		stretch = Vector2(1.0, (k.y / ppc_y) / (k.x / ppc))
	var offset := offset_of(img, natural)
	var g_out: Dictionary = {}
	if mode == "image" and ppc >= 1.0:
		sc = gpx * k.x / ppc
	elif mode == "stretch":
		sc = 1.0
		var target := map_size
		if quarter(deg) % 2 == 1:
			target = Vector2(map_size.y, map_size.x)
		if natural.x > 0.0 and natural.y > 0.0:
			stretch = Vector2(target.x / natural.x, target.y / natural.y)
		offset = Vector2.ZERO
	var size := natural * Vector2(sc * stretch.x, sc * stretch.y)
	var pos := pos_for_offset(offset, size, deg)
	if mode in ["grid", "image"] and ppc >= 1.0:
		var placed := {"pos": [pos.x, pos.y], "scale": sc, "stretch": [stretch.x, stretch.y], "rotation": deg,
			"flip_h": img.get("flip_h", false), "flip_v": img.get("flip_v", false)}
		var lo := Store.v2(img.get("grid_origin", [0, 0]))
		if gtype == "square":
			lo = Vector2(fposmod(lo.x, ppc), fposmod(lo.y, ppc_y))
		# fitcore-fix (wave 11): fit a lattice NODE, not the anchor. For hex the anchor is not a node (hex (0, 0)'s
		# centre is hex_center0 · ppc from it) and (½, HEX_R) is no hex lattice vector, so a turned / mirrored anchor
		# snapped onto the map's anchor lattice put the centres half a hex off. The picture's own hex type at this
		# quarter turn is scene_type_for(map type, quarter) (rows ↔ columns is an involution); square / iso: node = anchor.
		var ptype := MapFit.scene_type_for(gtype, quarter(deg))
		var lo_node := lo + MapFit.node0(ptype) * Vector2(ppc, ppc_y)
		var o := MapFit.xform(placed, natural) * lo_node   # wave 11: flips included (the node transform of MapImage)
		if mode == "grid":
			var px := ppc * sc / k.x
			var w := wrap_offset(o - MapFit.node0(gtype) * px, px, gtype)
			g_out["px"] = snappedf(px, 0.0001)
			g_out["offset"] = [snappedf(w.x, 0.0001), snappedf(w.y, 0.0001)]
		else:
			# keep the picture's cells on the grid: move its lattice node onto the nearest lattice node of the grid
			# (an unknown / "none" type snaps to squares, as before)
			var lg: Dictionary = grid if MapFit.GRID_TYPES.has(gtype) else {"type": "square", "px": gpx, "offset": grid.get("offset", [0, 0])}
			pos += MapGeo.lattice_node(o, lg) - o
	return {
		"image": {"pos": [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01)], "scale": snappedf(sc, 0.000001), "stretch": [snappedf(stretch.x, 0.000001), snappedf(stretch.y, 0.000001)], "rotation": deg, "fit": mode},
		"grid": g_out,
	}


## Map size (rounded px) that exactly holds the (rotated) image.
static func map_size_for(img: Dictionary, natural: Vector2) -> Vector2:
	var s := bounds_size(img, natural)
	return Vector2(maxf(64.0, roundf(s.x)), maxf(64.0, roundf(s.y)))

# ================================================================ grid calibration

## Box over cols × rows cells → {px, offset, axis, point (a measured crossing, map px)}. The ideal block is centred in the box (rounding of the drag).
static func calibrate_box(rect: Rect2, cols: int, rows: int) -> Dictionary:
	var r := rect.abs()
	cols = maxi(1, cols)
	rows = maxi(1, rows)
	var px_x := r.size.x / cols
	var px_y := r.size.y / rows
	var px := (px_x + px_y) * 0.5
	if px_x < 1.0:
		px = px_y
	elif px_y < 1.0:
		px = px_x
	if px < 1.0:
		return {"px": 0.0, "offset": Vector2.ZERO}
	var start := r.position + (r.size - Vector2(cols, rows) * px) * 0.5
	var axis := 1 if px_x < 1.0 else (0 if px_y < 1.0 else -1)
	return {"px": px, "offset": Vector2(fposmod(start.x, px), fposmod(start.y, px)), "axis": axis, "point": start}


## Two clicks on grid line crossings `cells` cells apart (horizontally, vertically or diagonally) →
## {px, offset, axis, point}. The longer axis of the span defines the cell size; `a` lies on a grid corner.
static func calibrate_span(a: Vector2, b: Vector2, cells: int) -> Dictionary:
	cells = maxi(1, cells)
	var d := (b - a).abs()
	var px := maxf(d.x, d.y) / cells
	if px < 1.0:
		return {"px": 0.0, "offset": Vector2.ZERO}
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	# measured map axis (for MapProps.ppc_from_map_px): the longer one; a diagonal measures both
	var axis := -1 if absf(d.x - d.y) <= 0.02 * maxf(d.x, d.y) else (0 if d.x > d.y else 1)
	return {"px": px, "offset": Vector2(fposmod(lo.x, px), fposmod(lo.y, px)), "axis": axis, "point": lo}


## Wave 8 (KEY mapgap): the full calibration of a gesture on the map, for every grid type and every picture rotation.
##   img        the background image ({} = none: the gesture is measured on the map only)
##   gtype      grid type ("square", "hex_h", "hex_v")
##   mode       "box" (a, b = opposite corners of the dragged box over cols × rows cells) or
##              "span" (a, b = two grid line crossings – hex: two hex CENTRES – `cells` cells apart)
## → {px, offset (map grid), axis, point (map px of a measured crossing / hex lattice anchor),
##    ppc (picture px per cell), origin (picture px), picture_axes (true = measured along the rotated picture)}
## Squares on a picture at a right angle: map-space measurement (calibrate_box / calibrate_span), the picture's
## px per cell along the measured map axis. Squares on a picture at ANY other angle: the clicks are transformed
## into picture space and measured along the picture's own axes (box: the picture axis closer to the screen's
## horizontal counts the columns); the map grid gets the same cell size (picture px × mean factor) through the
## measured crossing – it cannot follow the rotated lines, which the editor explains. Hex: map space (a hex
## lattice has no single "picture axis"); the picture's px per hex = map px / mean factor.
static func calibrate(img: Dictionary, gtype: String, mode: String, a: Vector2, b: Vector2, cols: int = 1, rows: int = 1, cells: int = 1) -> Dictionary:
	var hex := gtype == "hex_h" or gtype == "hex_v"
	var has_img := not img.is_empty()
	var rot := Store.f(img.get("rotation", 0.0)) if has_img else 0.0
	var res: Dictionary
	if hex:
		res = calibrate_hex_box(Rect2(a, b - a).abs(), cols, rows, gtype) if mode == "box" else calibrate_hex_span(a, b, cells, gtype)
	elif has_img and mode == "box" and _non_uniform(img):
		# mapgap-fix: a box on a non-uniformly stretched picture ("Stretch to map") at a right angle – its cells are
		# not square on the map, so the block is measured and centred per picture axis (a mean map cell would put
		# the block's crossings off the picture's lines)
		return _calibrate_on_picture(img, mode, a, b, cols, rows, cells)
	elif not has_img or is_right_angle(rot):
		res = calibrate_box(Rect2(a, b - a).abs(), cols, rows) if mode == "box" else calibrate_span(a, b, cells)
	else:
		return _calibrate_on_picture(img, mode, a, b, cols, rows, cells)
	res["picture_axes"] = false
	if float(res["px"]) < 1.0 or not has_img:
		return res
	var ppc := ppc_from_map_px(img, float(res["px"]), int(res.get("axis", -1)))
	res["ppc"] = ppc
	res["origin"] = origin_for(img, res["point"], ppc, gtype)
	return res


## True if the picture's per-axis factors differ (non-uniform stretch, e.g. "Stretch to map").
static func _non_uniform(img: Dictionary) -> bool:
	var f := factor(img)
	return absf(f.x - f.y) > 0.0005 * maxf(f.x, f.y)


## Squares on a picture rotated by a non-right angle (or a box on a non-uniformly stretched one): measured in
## picture px (see calibrate()).
static func _calibrate_on_picture(img: Dictionary, mode: String, a: Vector2, b: Vector2, cols: int, rows: int, cells: int) -> Dictionary:
	var xf := image_xform(img)
	var inv := xf.affine_inverse()
	var a2 := inv * a
	var b2 := inv * b
	var d := (b2 - a2).abs()
	var ppc := 0.0
	var start := a2
	if mode == "box":
		var xdir := xf.x.normalized()
		var swap := absf(xdir.y) > absf(xdir.x)   # the picture's x axis runs closer to the screen's vertical
		var cx := float(maxi(1, rows if swap else cols))
		var cy := float(maxi(1, cols if swap else rows))
		var px_x := d.x / cx
		var px_y := d.y / cy
		ppc = (px_x + px_y) * 0.5
		if px_x < 1.0:
			ppc = px_y
		elif px_y < 1.0:
			ppc = px_x
		var lo := Vector2(minf(a2.x, b2.x), minf(a2.y, b2.y))
		start = lo + (d - Vector2(cx, cy) * ppc) * 0.5
	else:
		var k := float(maxi(1, cells))
		var diag := absf(d.x - d.y) <= 0.02 * maxf(d.x, d.y)
		ppc = ((d.x + d.y) * 0.5 if diag else maxf(d.x, d.y)) / k
	if ppc < 1.0:
		return {"px": 0.0, "offset": Vector2.ZERO}
	var f := factor(img)
	var px := ppc * (f.x + f.y) * 0.5
	var point := xf * start
	return {"px": px, "offset": Vector2(fposmod(point.x, px), fposmod(point.y, px)), "axis": -1, "point": point,
		"ppc": ppc, "origin": Vector2(snappedf(fposmod(start.x, ppc), 0.01), snappedf(fposmod(start.y, ppc), 0.01)), "picture_axes": true}


## Centre of hex (0, 0) relative to the grid offset, in cells (MapGeo.cell_center).
static func hex_center0(gtype: String) -> Vector2:
	return Vector2(MapGeo.HEX_R, 0.5) if gtype == "hex_v" else Vector2(0.5, MapGeo.HEX_R)


## Hex calibration by two clicks on hex CENTRES `cells` hexes apart along a straight hex line (any of the six
## directions: neighbouring centres are one cell apart) → {px, offset, axis -1, point (lattice anchor)}.
static func calibrate_hex_span(a: Vector2, b: Vector2, cells: int, gtype: String = "hex_h") -> Dictionary:
	var px := a.distance_to(b) / maxi(1, cells)
	if px < 1.0:
		return {"px": 0.0, "offset": Vector2.ZERO}
	var anchor := a - hex_center0(gtype) * px
	return {"px": px, "offset": wrap_offset(anchor, px, gtype), "axis": -1, "point": anchor}


## Size of a block of cols × rows hexes in cells (its bounding box): pointy-top rows (hex_h) are
## cols + ½ wide (from the second row on) and (rows − 1) · 0.866 + 1.155 high; flat-top columns (hex_v) swapped.
static func hex_block(cols: int, rows: int, gtype: String = "hex_h") -> Vector2:
	cols = maxi(1, cols)
	rows = maxi(1, rows)
	if gtype == "hex_v":
		return Vector2((cols - 1) * MapGeo.HEX_H + 2.0 * MapGeo.HEX_R, rows + (0.5 if cols > 1 else 0.0))
	return Vector2(cols + (0.5 if rows > 1 else 0.0), (rows - 1) * MapGeo.HEX_H + 2.0 * MapGeo.HEX_R)


## Hex calibration by a box drawn tightly around cols × rows hexes (the first row / column of the block is the
## one that reaches the box's left / top edge) → {px, offset, axis -1, point (= the box corner, lattice anchor)}.
static func calibrate_hex_box(rect: Rect2, cols: int, rows: int, gtype: String = "hex_h") -> Dictionary:
	var r := rect.abs()
	var blk := hex_block(cols, rows, gtype)
	var px_x := r.size.x / blk.x
	var px_y := r.size.y / blk.y
	var px := (px_x + px_y) * 0.5
	if px_x < 1.0:
		px = px_y
	elif px_y < 1.0:
		px = px_x
	if px < 1.0:
		return {"px": 0.0, "offset": Vector2.ZERO}
	# the ideal block is centred in the dragged box (rounding of the drag)
	var anchor := r.position + (r.size - blk * px) * 0.5
	return {"px": px, "offset": wrap_offset(anchor, px, gtype), "axis": -1, "point": anchor}


## Hex outlines (map px, closed: 7 points each) of a hex grid inside `rect` for previews; [] if more than
## `max_cells` would be needed.
static func hex_outlines(rect: Rect2, px: float, offset: Vector2, gtype: String, max_cells: int = 3000) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if px < 2.0:
		return out
	var grid := {"type": gtype, "px": px, "offset": [offset.x, offset.y]}
	var c0 := MapGeo.cell_of(rect.position, grid) - Vector2i(2, 2)
	var c1 := MapGeo.cell_of(rect.end, grid) + Vector2i(2, 2)
	if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) > max_cells:
		return out
	var rad := MapGeo.HEX_R * px
	var start := PI / 6.0 if gtype == "hex_h" else 0.0
	var corners := PackedVector2Array()
	for i in 7:
		var ang := start + i * PI / 3.0
		corners.append(Vector2(cos(ang), sin(ang)) * rad)
	for cy in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := MapGeo.cell_center(Vector2i(cx, cy), grid)
			if not rect.grow(px).has_point(c):
				continue
			var poly := PackedVector2Array()
			for k in 7:
				poly.append(c + corners[k])
			out.append(poly)
	return out


## Grid lines of a picture's OWN grid (picture px per cell `ppc`, crossing `origin`), as map-space segments
## [a, b, a, b, …] clipped to the picture (`natural` = its natural size): the preview of a calibration on a
## rotated picture. Empty if more than max_lines per axis.
static func picture_grid_segments(img: Dictionary, natural: Vector2, ppc: float, origin: Vector2, max_lines: int = 300) -> PackedVector2Array:
	var out := PackedVector2Array()
	if ppc < 1.0 or natural.x <= 0.0 or natural.y <= 0.0 or natural.x / ppc > max_lines or natural.y / ppc > max_lines:
		return out
	var xf := image_xform(img)
	var x := fposmod(origin.x, ppc)
	while x <= natural.x:
		out.append(xf * Vector2(x, 0.0))
		out.append(xf * Vector2(x, natural.y))
		x += ppc
	var y := fposmod(origin.y, ppc)
	while y <= natural.y:
		out.append(xf * Vector2(0.0, y))
		out.append(xf * Vector2(natural.x, y))
		y += ppc
	return out


## Grid line positions (map px) of a grid with cell `px` and `offset` inside `rect` (for previews).
## Capped at `max_lines` per axis (returns empty arrays if the cells are too small to draw).
static func grid_lines(rect: Rect2, px: float, offset: Vector2, max_lines: int = 400) -> Dictionary:
	var xs := PackedFloat32Array()
	var ys := PackedFloat32Array()
	if px < 1.0 or rect.size.x / px > max_lines or rect.size.y / px > max_lines:
		return {"x": xs, "y": ys}
	var x := rect.position.x + fposmod(offset.x - rect.position.x, px)
	while x <= rect.end.x:
		xs.append(x)
		x += px
	var y := rect.position.y + fposmod(offset.y - rect.position.y, px)
	while y <= rect.end.y:
		ys.append(y)
		y += px
	return {"x": xs, "y": ys}
