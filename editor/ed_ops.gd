class_name EdOps
extends RefCounted
## Pure document / geometry operations of the map editor (no nodes, no UI): wall point and
## segment editing, door cutting, room shapes, grid calibration, item transforms, map resize.
## Everything works on Model.* dictionaries and is covered by tests/editor_test.gd.

const SENSE_ITEMS := [["None", 0], ["Limited", 10], ["Normal", 20], ["Proximity", 30], ["Distance", 40]]
const DIR_ITEMS := [["Both sides", 0], ["From the left only", 1], ["From the right only", 2]]
## English source labels; translated at display by kind_label() / kind_plural() / tr_items().
const KIND_LABELS := {
	"image": "Map image", "object": "Object", "wall": "Wall", "light": "Light", "sound": "Sound",
	"token": "Token", "region": "Region", "drawing": "Drawing", "note": "Note", "stair": "Stairs##kind",
}
const KIND_PLURALS := {
	"image": "Map images", "object": "Objects", "wall": "Walls", "light": "Lights", "sound": "Sounds",
	"token": "Tokens", "region": "Regions", "drawing": "Drawings", "note": "Notes", "stair": "Stairs##plural",
}
const KIND_ICONS := {
	"image": "image", "object": "box", "wall": "brick-wall", "light": "lightbulb", "sound": "volume-2",
	"token": "user", "region": "pentagon", "drawing": "pencil", "note": "map-pin", "stair": "footprints",
}
const POINT_KINDS := ["wall", "region", "drawing"]
## Kinds that live on a document layer (visibility / lock / GM-only of the layer applies).
const LAYER_KINDS := ["image", "object", "drawing", "path", "shape", "water", "roof", "label"]
## Kinds ordered by their `z` value inside a layer (everything else: order of the document array).
const Z_KINDS := ["object", "path", "shape", "water", "roof", "label"]
## Kinds with a `locked` flag of their own.
const LOCK_KINDS := ["object", "image", "token", "path", "shape", "water", "roof", "label", "trace"]


## Display name of an item kind (wave 3 kinds come from MapItems and are translated).
static func kind_label(kind: String) -> String:
	if MapItems.LABELS.has(kind):
		return I18n.t(str(MapItems.LABELS[kind]))
	return I18n.t(str(KIND_LABELS.get(kind, "Element")))


static func kind_plural(kind: String) -> String:
	if MapItems.PLURALS.has(kind):
		return I18n.t(str(MapItems.PLURALS[kind]))
	return I18n.t(str(KIND_PLURALS.get(kind, "Elements")))


## Translated copy of an option table [[English label, value, ...], ...] held in a const.
## Kind noun for use inside a sentence ("Change wall", "2 lights"): the labels are written as
## headings ("Wall"), so they are lower-cased mid-sentence — except in German, where nouns keep
## their capital.
static func kind_inline(kind: String, plural: bool = false) -> String:
	var s := kind_plural(kind) if plural else kind_label(kind)
	return s if I18n.language == "de" else s.to_lower()


## A number for display: rounded to `step`, no trailing ".0" for whole values, decimal comma in
## German (same convention as play/: "1,5 Felder", "5 ft").
static func num(v: float, step: float = 0.01) -> String:
	var x := snappedf(v, step) if step > 0.0 else v
	var s: String
	if is_equal_approx(x, roundf(x)):
		s = str(int(roundf(x)))
	else:
		var decimals := 2
		var st := step if step > 0.0 else 0.01
		for d in 5:
			var m := st * pow(10.0, d)
			if absf(m - roundf(m)) < 1e-6:
				decimals = d
				break
		s = ("%." + str(maxi(1, decimals)) + "f") % x
		while s.contains(".") and s.ends_with("0"):
			s = s.left(s.length() - 1)
	return s.replace(".", ",") if I18n.language == "de" else s


## "3 walls" / "1 wall".
static func count_label(n: int, kind: String) -> String:
	return "%d %s" % [n, kind_inline(kind, n != 1)]


## Let the labels of all check boxes below `root` wrap, so long translations never widen the dock.
static func wrap_checks(root: Node) -> void:
	for c in root.get_children():
		if c is CheckBox and not (root is HBoxContainer or root is FlowContainer):   # rows of several checks keep their width
			(c as CheckBox).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		wrap_checks(c)


static func tr_items(items: Array) -> Array:
	var out: Array = []
	for it: Array in items:
		var row := it.duplicate()
		row[0] = I18n.t(str(row[0]))
		out.append(row)
	return out


static func kind_icon(kind: String) -> String:
	if MapItems.ICONS.has(kind):
		var ic := str(MapItems.ICONS[kind])
		return ic if UI.has_icon(ic) else "box"
	return str(KIND_ICONS.get(kind, "box"))
const EPS := 0.01

# ================================================================ helpers

static func pts(item: Dictionary) -> PackedVector2Array:
	return Store.points(item.get("points", []))


static func set_pts(item: Dictionary, p: PackedVector2Array) -> void:
	var out: Array = []
	for q in p:
		out.append([q.x, q.y])
	item["points"] = out


static func dedupe(p: PackedVector2Array, closed: bool = false) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in p:
		if out.is_empty() or out[out.size() - 1].distance_to(q) > EPS:
			out.append(q)
	if closed and out.size() > 1 and out[0].distance_to(out[out.size() - 1]) <= EPS:
		out.remove_at(out.size() - 1)
	return out


static func polyline_length(p: PackedVector2Array, closed: bool = false) -> float:
	var l := 0.0
	for i in range(1, p.size()):
		l += p[i - 1].distance_to(p[i])
	if closed and p.size() > 2:
		l += p[p.size() - 1].distance_to(p[0])
	return l


static func seg_count(n: int, closed: bool) -> int:
	if n < 2:
		return 0
	return n if (closed and n > 2) else n - 1


## Where a library map keeps its initial explored-fog mask (next to the map document).
static func fog_path(map_id: String) -> String:
	var lib: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("Library")
	if lib == null or map_id.is_empty():
		return ""
	var p := str(lib.call("doc_path", map_id))
	return "" if p.is_empty() else p.get_basename() + ".fog.png"

# ================================================================ walls

## Nearest segment of a polyline: {index (segment start vertex), point, dist, t}. index -1 if < 2 points.
static func nearest_segment(points: PackedVector2Array, closed: bool, p: Vector2) -> Dictionary:
	var best := {"index": -1, "point": p, "dist": INF, "t": 0.0}
	var n := points.size()
	for i in seg_count(n, closed):
		var a := points[i]
		var b := points[(i + 1) % n]
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := q.distance_to(p)
		if d < float(best["dist"]):
			var len := a.distance_to(b)
			best = {"index": i, "point": q, "dist": d, "t": (a.distance_to(q) / len) if len > 0.0001 else 0.0}
	return best


## Nearest vertex: {index, dist}.
static func nearest_vertex(points: PackedVector2Array, p: Vector2) -> Dictionary:
	var best := {"index": -1, "dist": INF}
	for i in points.size():
		var d := points[i].distance_to(p)
		if d < float(best["dist"]):
			best = {"index": i, "dist": d}
	return best


## Copy of a wall (all channel / door properties) with a new id and the given points.
static func clone_wall(wall: Dictionary, points: PackedVector2Array, keep_id: bool = false) -> Dictionary:
	var w: Dictionary = wall.duplicate(true)
	if not keep_id:
		w["id"] = Store.new_id()
	set_pts(w, points)
	return w


## Apply a Model.WALL_PRESETS entry to a wall (keeps points, direction, id).
static func apply_preset(wall: Dictionary, preset: String) -> void:
	var p: Dictionary = Model.WALL_PRESETS.get(preset, Model.WALL_PRESETS["solid"])
	wall["preset"] = preset
	for k in ["move", "sight", "light", "sound", "door"]:
		wall[k] = p[k]
	if int(p["door"]) == Model.DOOR_NONE:
		wall["door_state"] = Model.DOOR_CLOSED


## Preset whose channels match the wall ("" = custom).
static func matching_preset(wall: Dictionary) -> String:
	for key: String in Model.WALL_PRESETS:
		var p: Dictionary = Model.WALL_PRESETS[key]
		var same := true
		for k in ["move", "sight", "light", "sound", "door"]:
			if int(wall.get(k, 0)) != int(p[k]):
				same = false
				break
		if same:
			return key
	return ""


## Insert a vertex on segment `seg` (start index). Returns the index of the new vertex.
static func wall_insert_vertex(wall: Dictionary, seg: int, p: Vector2) -> int:
	var points := pts(wall)
	var at := clampi(seg + 1, 0, points.size())
	points.insert(at, p)
	set_pts(wall, points)
	return at


## Remove a vertex. Returns false if the wall has fewer than 2 points afterwards (delete it).
static func wall_delete_vertex(wall: Dictionary, idx: int) -> bool:
	var points := pts(wall)
	if idx < 0 or idx >= points.size():
		return points.size() >= 2
	points.remove_at(idx)
	if points.size() < 3:
		wall["closed"] = false
	set_pts(wall, points)
	return points.size() >= 2


## Remove one segment. A closed wall opens up (one wall), an open wall splits into up to two.
## Returns the walls that replace the original (the first keeps its id); may be empty.
static func wall_delete_segment(wall: Dictionary, seg: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var points := pts(wall)
	var n := points.size()
	var closed := bool(wall.get("closed", false)) and n > 2
	if seg < 0 or seg >= seg_count(n, closed):
		out.append(wall)
		return out
	if closed:
		var rot := PackedVector2Array()
		for k in n:
			rot.append(points[(seg + 1 + k) % n])
		var w := clone_wall(wall, rot, true)
		w["closed"] = false
		out.append(w)
		return out
	var left := points.slice(0, seg + 1)
	var right := points.slice(seg + 1)
	if left.size() >= 2:
		out.append(clone_wall(wall, left, true))
	if right.size() >= 2:
		out.append(clone_wall(wall, right, out.is_empty()))
	return out


## Split at a vertex: an open wall becomes two walls sharing that point, a closed wall is opened
## there. Returns the replacement walls (first keeps the id).
static func wall_split(wall: Dictionary, idx: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var points := pts(wall)
	var n := points.size()
	var closed := bool(wall.get("closed", false)) and n > 2
	if idx < 0 or idx >= n:
		out.append(wall)
		return out
	if closed:
		var rot := PackedVector2Array()
		for k in n + 1:
			rot.append(points[(idx + k) % n])
		var w := clone_wall(wall, rot, true)
		w["closed"] = false
		out.append(w)
		return out
	if idx == 0 or idx == n - 1:
		out.append(wall)
		return out
	out.append(clone_wall(wall, points.slice(0, idx + 1), true))
	out.append(clone_wall(wall, points.slice(idx)))
	return out


## Join two open walls whose endpoints touch (within tol). Returns the merged wall (id and
## properties of `a`) or {} if they do not touch. A loop is closed automatically.
static func wall_join(a: Dictionary, b: Dictionary, tol: float = 1.0) -> Dictionary:
	if bool(a.get("closed", false)) or bool(b.get("closed", false)):
		return {}
	var pa := pts(a)
	var pb := pts(b)
	if pa.size() < 2 or pb.size() < 2:
		return {}
	var merged := PackedVector2Array()
	var rb := pb.duplicate()
	rb.reverse()
	if pa[pa.size() - 1].distance_to(pb[0]) <= tol:
		merged = pa + pb.slice(1)
	elif pa[pa.size() - 1].distance_to(pb[pb.size() - 1]) <= tol:
		merged = pa + rb.slice(1)
	elif pa[0].distance_to(pb[pb.size() - 1]) <= tol:
		merged = pb + pa.slice(1)
	elif pa[0].distance_to(pb[0]) <= tol:
		merged = rb + pa.slice(1)
	else:
		return {}
	var w := clone_wall(a, merged, true)
	if merged.size() > 3 and merged[0].distance_to(merged[merged.size() - 1]) <= tol:
		merged.remove_at(merged.size() - 1)
		set_pts(w, merged)
		w["closed"] = true
	return w


## Append points to an open wall at the end that touches `from` (within tol). Returns false if
## `from` is not an endpoint. Used for Cmd-chaining.
static func wall_extend(wall: Dictionary, from: Vector2, extra: PackedVector2Array, tol: float = 1.0) -> bool:
	var points := pts(wall)
	if points.size() < 2 or bool(wall.get("closed", false)):
		return false
	if points[points.size() - 1].distance_to(from) <= tol:
		points.append_array(extra)
	elif points[0].distance_to(from) <= tol:
		points.reverse()
		points.append_array(extra)
	else:
		return false
	set_pts(wall, dedupe(points))
	return true


## Cut a door / window into the wall segment nearest to `a`: both points are projected onto that
## segment. Returns {walls: [remaining wall pieces, the first keeps the id], door: new 2-point wall}
## or {} if the cut would be empty.
static func cut_door(wall: Dictionary, a: Vector2, b: Vector2, preset: String = "door") -> Dictionary:
	var points := pts(wall)
	var n := points.size()
	var closed := bool(wall.get("closed", false)) and n > 2
	var ns := nearest_segment(points, closed, a)
	var i := int(ns["index"])
	if i < 0:
		return {}
	var s0 := points[i]
	var s1 := points[(i + 1) % n]
	var len := s0.distance_to(s1)
	if len < 0.001:
		return {}
	var ta := float(ns["t"])
	var tb := clampf((b - s0).dot(s1 - s0) / (len * len), 0.0, 1.0)
	if ta > tb:
		var tmp := ta
		ta = tb
		tb = tmp
	var pa := s0.lerp(s1, ta)
	var pb := s0.lerp(s1, tb)
	if pa.distance_to(pb) < 1.0:
		return {}
	var door := Model.wall(preset)
	door["dir"] = int(wall.get("dir", 0)) if preset == "window" else Model.DIR_BOTH
	if not str(wall.get("group", "")).is_empty():
		door["group"] = str(wall["group"])      # a door cut into a building stays part of it
	set_pts(door, PackedVector2Array([pa, pb]))
	var walls: Array[Dictionary] = []
	if closed:
		var ring := PackedVector2Array([pb])
		for k in n:
			ring.append(points[(i + 1 + k) % n])
		ring.append(pa)
		ring = dedupe(ring)
		if ring.size() >= 2 and polyline_length(ring) > 1.0:
			var w := clone_wall(wall, ring, true)
			w["closed"] = false
			walls.append(w)
	else:
		var before := dedupe(points.slice(0, i + 1) + PackedVector2Array([pa]))
		var after := dedupe(PackedVector2Array([pb]) + points.slice(i + 1))
		if before.size() >= 2:
			walls.append(clone_wall(wall, before, true))
		if after.size() >= 2:
			walls.append(clone_wall(wall, after, walls.is_empty()))
	return {"walls": walls, "door": door}


## True if a 2-point door does not touch any other wall vertex (UVTT "freestanding").
static func door_is_freestanding(door: Dictionary, walls: Array, tol: float = 1.5) -> bool:
	var dp := pts(door)
	for w in walls:
		if not (w is Dictionary) or str(w.get("id", "")) == str(door.get("id", "")):
			continue
		for q in pts(w):
			for p in dp:
				if p.distance_to(q) <= tol:
					return false
	return true

# ================================================================ rooms

## Outline of a room shape between two drag corners. shape: rect | ellipse.
static func room_points(shape: String, a: Vector2, b: Vector2, segments: int = 32) -> PackedVector2Array:
	var r := Rect2(a, b - a).abs()
	if shape == "ellipse":
		return MapGeo.ellipse_polygon(r, maxi(8, segments))
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


## Closed wall loop for a room outline.
static func make_room_wall(points: PackedVector2Array, preset: String = "solid") -> Dictionary:
	var w := Model.wall(preset)
	set_pts(w, dedupe(points, true))
	w["closed"] = pts(w).size() >= 3
	return w


static func make_region(points: PackedVector2Array, name: String) -> Dictionary:
	var r := Model.region(name)
	set_pts(r, dedupe(points, true))
	return r


## "Room 3" — next free numbered name among items with a `name`/`title` key.
static func next_name(items: Array, base: String, key: String = "name") -> String:
	var n := 1
	while true:
		var cand := "%s %d" % [base, n]
		var used := false
		for it in items:
			if it is Dictionary and str(it.get(key, "")) == cand:
				used = true
				break
		if not used:
			return cand
		n += 1
	return base

# ================================================================ grid

## Grid calibration: the user dragged `rect` over cols × rows known cells of the background.
## Returns {px, offset: Vector2} (square cells: the average of both axes; offset in 0..px).
static func calibrate_grid(rect: Rect2, cols: int, rows: int) -> Dictionary:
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
	# center the ideal cols × rows block inside the dragged box, then reduce to one cell
	var start := r.position + (r.size - Vector2(cols, rows) * px) * 0.5
	return {"px": px, "offset": Vector2(fposmod(start.x, px), fposmod(start.y, px))}


## Scale all placed content (positions, polylines, image scales, map size, grid offset) by
## `factor` — used when the cell size changes and "Inhalte mitskalieren" is on.
static func rescale_content(doc: Dictionary, factor: float) -> void:
	if factor <= 0.0 or is_equal_approx(factor, 1.0):
		return
	var size := Store.v2(doc.get("size", [3000, 2000])) * factor
	doc["size"] = [roundf(size.x), roundf(size.y)]
	var grid: Dictionary = doc.get("grid", {})
	grid["offset"] = Store.arr(Store.v2(grid.get("offset", [0, 0])) * factor)
	for kind: String in MapView.ALL_ARRAYS:
		for it: Variant in doc.get(MapView.ALL_ARRAYS[kind], []):
			if it is Dictionary:
				scale_item(kind, it, Vector2.ZERO, factor, Vector2.ZERO, false)


## Resize the map canvas. anchor (0..1, 0..1) says where the existing content stays (0,0 = top
## left, 0.5,0.5 = centered, 1,1 = bottom right): content is shifted by (new - old) * anchor.
static func resize_map(doc: Dictionary, new_size: Vector2, anchor: Vector2 = Vector2.ZERO) -> Vector2:
	var old := Store.v2(doc.get("size", [3000, 2000]))
	new_size = Vector2(maxf(64.0, roundf(new_size.x)), maxf(64.0, roundf(new_size.y)))
	var delta := ((new_size - old) * anchor).round()
	doc["size"] = [new_size.x, new_size.y]
	if delta != Vector2.ZERO:
		for kind: String in MapView.ALL_ARRAYS:
			for it: Variant in doc.get(MapView.ALL_ARRAYS[kind], []):
				if it is Dictionary:
					translate_item(kind, it, delta)
					if kind == "stair":
						it["target_pos"] = Store.arr(Store.v2(it.get("target_pos")) + delta)
		var grid: Dictionary = doc.get("grid", {})
		var px := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
		var off := MapProps.wrap_offset(Store.v2(grid.get("offset", [0, 0])) + delta, px, MapGeo.grid_type(grid))   # wave 11 (iso): the type's period
		grid["offset"] = [off.x, off.y]
	return delta

## Move every item of a level's content dictionary (MapLevels.data_of) by delta and keep its grid aligned
## (wave 7: resizing a multi-level map shifts the hidden levels like the shown one).
static func shift_level_data(data: Dictionary, delta: Vector2) -> void:
	if delta == Vector2.ZERO:
		return
	for kind: String in MapView.ALL_ARRAYS:
		for it: Variant in data.get(MapView.ALL_ARRAYS[kind], []):
			if it is Dictionary:
				translate_item(kind, it, delta)
				if kind == "stair":
					it["target_pos"] = Store.arr(Store.v2(it.get("target_pos")) + delta)
	var grid: Dictionary = data.get("grid", {})
	var px := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
	var off := MapProps.wrap_offset(Store.v2(grid.get("offset", [0, 0])) + delta, px, MapGeo.grid_type(grid))   # wave 11 (iso): the type's period
	grid["offset"] = [off.x, off.y]

# ================================================================ item transforms

## Reference position of an item: `pos` for positioned kinds, centroid of the points otherwise.
## Images use their top-left `pos`.
static func item_anchor(kind: String, item: Dictionary) -> Vector2:
	if MapItems.is_kind(kind):
		return MapItems.anchor(kind, item)
	if POINT_KINDS.has(kind):
		var p := pts(item)
		if p.is_empty():
			return Vector2.ZERO
		var b := MapGeo.polygon_bounds(p)
		return b.get_center()
	return Store.v2(item.get("pos", [0, 0]))


static func translate_item(kind: String, item: Dictionary, delta: Vector2) -> void:
	if MapItems.is_kind(kind):
		MapItems.translate(kind, item, delta)
		return
	if POINT_KINDS.has(kind):
		var p := pts(item)
		for i in p.size():
			p[i] += delta
		set_pts(item, p)
	else:
		item["pos"] = Store.arr(Store.v2(item.get("pos", [0, 0])) + delta)


## Center of a map image (pos is its top-left corner; size = unscaled pixel size).
## fitcore (wave 11): stretch-aware (MapProps.factor = scale × stretch), so per-axis aligned pictures keep their middle
## when they are rotated / scaled / mirrored.
static func image_center(item: Dictionary, size: Vector2) -> Vector2:
	return Store.v2(item.get("pos", [0, 0])) + (size * MapProps.factor(item) * 0.5).rotated(deg_to_rad(Store.f(item.get("rotation", 0.0))))


static func set_image_center(item: Dictionary, size: Vector2, center: Vector2) -> void:
	item["pos"] = Store.arr(center - (size * MapProps.factor(item) * 0.5).rotated(deg_to_rad(Store.f(item.get("rotation", 0.0)))))


## Rotate an item by `deg` around `pivot`. `size` = unscaled image size (only for kind "image").
static func rotate_item(kind: String, item: Dictionary, pivot: Vector2, deg: float, size: Vector2 = Vector2.ZERO) -> void:
	var rad := deg_to_rad(deg)
	if MapItems.is_kind(kind):
		MapItems.rotate(kind, item, pivot, deg)
		return
	if POINT_KINDS.has(kind):
		var p := pts(item)
		for i in p.size():
			p[i] = pivot + (p[i] - pivot).rotated(rad)
		set_pts(item, p)
		return
	if kind == "image":
		var c := pivot + (image_center(item, size) - pivot).rotated(rad)
		item["rotation"] = wrapf(Store.f(item.get("rotation", 0.0)) + deg, -180.0, 180.0)
		set_image_center(item, size, c)
		return
	item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot).rotated(rad))
	if item.has("rotation"):
		item["rotation"] = wrapf(Store.f(item.get("rotation", 0.0)) + deg, -180.0, 180.0)


## Scale an item by `factor` around `pivot`. With scale_radii, light / sound radii and token
## sizes follow (group scaling); rescale_content() keeps them (they are measured in cells).
static func scale_item(kind: String, item: Dictionary, pivot: Vector2, factor: float, size: Vector2 = Vector2.ZERO, scale_radii: bool = true) -> void:
	if MapItems.is_kind(kind):
		MapItems.scale(kind, item, pivot, factor, scale_radii)
		return
	if POINT_KINDS.has(kind):
		var p := pts(item)
		for i in p.size():
			p[i] = pivot + (p[i] - pivot) * factor
		set_pts(item, p)
		if kind == "drawing":
			item["stroke_width"] = maxf(0.5, Store.f(item.get("stroke_width", 4.0), 4.0) * factor)
			item["font_size"] = maxi(6, roundi(Store.f(item.get("font_size", 32), 32.0) * factor))
		return
	match kind:
		"image":
			if size == Vector2.ZERO:
				item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * factor)
				item["scale"] = maxf(0.001, Store.f(item.get("scale", 1.0), 1.0) * factor)
			else:
				var c := pivot + (image_center(item, size) - pivot) * factor
				item["scale"] = maxf(0.001, Store.f(item.get("scale", 1.0), 1.0) * factor)
				set_image_center(item, size, c)
		"object":
			item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * factor)
			if scale_radii:
				item["scale"] = clampf(Store.f(item.get("scale", 1.0), 1.0) * factor, 0.02, 100.0)
		_:
			item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * factor)
			if scale_radii:
				match kind:
					"light":
						item["bright"] = snappedf(Store.f(item.get("bright", 4.0)) * factor, 0.01)
						item["dim"] = snappedf(Store.f(item.get("dim", 8.0)) * factor, 0.01)
					"sound":
						item["radius"] = snappedf(Store.f(item.get("radius", 6.0)) * factor, 0.01)


## wave 10 (interact, D4): mirror an item around `pivot` — flip = (-1 | 1, -1 | 1) per world axis (a scale handle
## dragged past the centre of a multi-selection). A mirrored picture / token / object flips (flip_h / flip_v) and its
## rotation turns to −rotation; mirrored on both axes = a half turn (no flip). `size` = unscaled image size (images).
static func mirror_item(kind: String, item: Dictionary, pivot: Vector2, flip: Vector2i, size: Vector2 = Vector2.ZERO) -> void:
	if flip == Vector2i.ONE:
		return
	var f := Vector2(flip)
	if MapItems.is_kind(kind):
		if kind == "label" or kind == "trace":
			item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * f)
			_mirror_rotation(item, flip, false)
		elif MapItems.is_box(kind, item):
			var r := MapItems.box(item)
			var c := pivot + (r.get_center() - pivot) * f
			MapItems.set_points(item, PackedVector2Array([c - r.size * 0.5, c + r.size * 0.5]))
			_mirror_rotation(item, flip, false)
		else:
			var mp := MapItems.points(item)
			for i in mp.size():
				mp[i] = pivot + (mp[i] - pivot) * f
			MapItems.set_points(item, mp)
		return
	if POINT_KINDS.has(kind):
		var p := pts(item)
		for i in p.size():
			p[i] = pivot + (p[i] - pivot) * f
		set_pts(item, p)
		return
	match kind:
		"image":
			var c2 := pivot + (image_center(item, size) - pivot) * f
			_mirror_rotation(item, flip, true)
			set_image_center(item, size, c2)
		"object", "token":
			item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * f)
			_mirror_rotation(item, flip, true)
		_:
			item["pos"] = Store.arr(pivot + (Store.v2(item.get("pos", [0, 0])) - pivot) * f)


static func _mirror_rotation(item: Dictionary, flip: Vector2i, flips: bool) -> void:
	var rot := Store.f(item.get("rotation", 0.0))
	if flip.x < 0 and flip.y < 0:
		rot += 180.0
	else:
		rot = -rot
		if flips:
			var key := "flip_h" if flip.x < 0 else "flip_v"
			item[key] = not bool(item.get(key, false))
	if item.has("rotation") or rot != 0.0:
		item["rotation"] = wrapf(rot, -180.0, 180.0)


## Deep copy with a fresh id, moved by delta.
static func duplicate_item(kind: String, item: Dictionary, delta: Vector2 = Vector2.ZERO) -> Dictionary:
	var d: Dictionary = item.duplicate(true)
	d["id"] = Store.new_id()
	if delta != Vector2.ZERO:
		translate_item(kind, d, delta)
	return d


## layersedit-fix: attachments of copies (duplicate, paste, duplicate group). copies = [{kind, item}] with fresh ids,
## id_map = original id -> copy id. A copy whose parent was copied too is attached to that copy (same offset: both moved
## by the same delta); a copy whose parent was not copied is detached (it must not follow the original's parent).
static func remap_attached(copies: Array, id_map: Dictionary) -> void:
	for e: Dictionary in copies:
		var item: Dictionary = e["item"]
		if not MapAttach.is_attached(item):
			continue
		var pid := MapAttach.parent_id(item)
		if id_map.has(pid):
			item["attached_to"] = id_map[pid]
		else:
			MapAttach.detach(item)


## Bounding box of item anchors / points (for paste placement and group pivots).
static func items_bounds(entries: Array) -> Rect2:
	var first := true
	var r := Rect2()
	for e: Dictionary in entries:
		var kind := str(e["kind"])
		var item: Dictionary = e["item"]
		var points := pts(item) if (POINT_KINDS.has(kind) or MapItems.POINT_KINDS.has(kind)) else PackedVector2Array([Store.v2(item.get("pos", [0, 0]))])
		for p in points:
			if first:
				r = Rect2(p, Vector2.ZERO)
				first = false
			else:
				r = r.expand(p)
	return r

# ================================================================ misc

## Step for arrow-key nudging: one snap subdivision of the grid (1 px when snapping is off).
static func nudge_step(grid: Dictionary, snap_on: bool) -> float:
	var px := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
	if not snap_on:
		return 1.0
	match str(grid.get("snap", "half")):
		"full":
			return px
		"quarter":
			return px * 0.25
		"none":
			return 1.0
	return px * 0.5


## Default document for "new map": cols × rows cells of `px`.
static func new_map_doc(name: String, cols: int, rows: int, px: float) -> Dictionary:
	var doc := Model.map(name, roundi(cols * px), roundi(rows * px))
	doc["grid"]["px"] = px
	return doc


## Environment quick presets (day / dusk / night / dark); labels are translated.
static func env_presets() -> Array[Dictionary]:
	var out: Array[Dictionary] = [
		{"id": "day", "label": I18n.t("Day"), "darkness": 0.0, "ambient": "#ffffff", "global_light": true},
		{"id": "dusk", "label": I18n.t("Dusk"), "darkness": 0.4, "ambient": "#ffc9a0", "global_light": true},
		{"id": "night", "label": I18n.t("Night"), "darkness": 0.75, "ambient": "#8fa8ff", "global_light": false},
		{"id": "dark", "label": I18n.t("Dark"), "darkness": 1.0, "ambient": "#ffffff", "global_light": false},
	]
	return out


## Keep only the manually revealed part (G) of an explored-fog mask: what test-dragging tokens
## explored in the editor (R) must not become the map's initial state. Returns an RGB8 copy. Works on any thread.
static func strip_explored(img: Image) -> Image:
	if img == null or img.is_empty():
		return img
	var out: Image = img.duplicate()
	if out.is_compressed():
		out.decompress()
	out.convert(Image.FORMAT_RGB8)
	var data := out.get_data()
	for i in range(0, data.size(), 3):
		data[i] = 0
	return Image.create_from_data(out.get_width(), out.get_height(), false, Image.FORMAT_RGB8, data)


## Write the manually revealed part of a fog mask as a map's initial fog; nothing revealed = no file. False: failed.
static func write_start_fog(mask: Image, path: String) -> bool:
	return write_fog_jobs([fog_job(mask, path)])


## A start fog to write: take it on the main thread (the newest job of a path wins), then write_fog_jobs() on any.
static func fog_job(mask: Image, path: String) -> Dictionary:
	return {"img": mask, "path": path, "ticket": MapTasks.png_ticket(path)}


## Strip, encode and write start fogs (fog_job()). The masks are only read. False: one of them failed.
static func write_fog_jobs(jobs: Array) -> bool:
	var ok := true
	for j: Dictionary in jobs:
		var path := str(j["path"])
		if j["img"] == null:
			ok = false   # the mask could not be read back: the file stays as it is
			continue
		var img := strip_explored(j["img"])
		if img == null or img.is_empty() or img.get_data().count(0) == img.get_data_size():
			Store.forget_pending(path)
			ok = (not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) == OK) and ok
		else:
			ok = MapTasks.write_png(img, path, int(j["ticket"]), true) and ok
	return ok
