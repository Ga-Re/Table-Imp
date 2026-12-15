class_name EdSelectBox
extends RefCounted
## AutoCAD-style box selection for the map editor (used by the select tool, testable headless).
##
## Drag LEFT → RIGHT = WINDOW: only items lying COMPLETELY inside the box.
## Drag RIGHT → LEFT = CROSSING: every item the box touches or contains.
## Real geometry (see MapHit): walls / doors / paths / freehand lines as polylines, regions, rooms,
## roofs and water as polygons, objects / images / labels / trace images as rotated rectangles,
## tokens as circles, lights / sounds / notes by their on-screen icon (not their radius).
## Eligibility mirrors the click selection (MapView.pick): kinds of the tool's filter, items on
## hidden layers never, locked items / items on locked layers only with ⌥ (include_locked).
## Walls, doors, lights, sounds, notes and regions are skipped while their overlay (view.gizmos)
## is switched off: what the GM cannot see on the map is never swept up by a box.
##
## build() snapshots the geometry once per drag into a uniform-grid spatial index; query() is
## then cheap enough to run every frame while dragging, also with thousands of items.
## Light / sound / note icons are stored as points; their on-screen radius (icon_radius) is
## applied at query time, so zooming during a drag does not rebuild the index.

const MODE_REPLACE := "replace"
const MODE_ADD := "add"
const MODE_TOGGLE := "toggle"
const MODE_REMOVE := "remove"
## Bounding boxes spanning more grid cells than this go to a list that every query scans.
const BIG_CELLS := 64

var include_locked := false
var icon_radius := 0.0

var _kind := PackedStringArray()
var _id := PackedStringArray()
var _type := PackedByteArray()
var _pts: Array[PackedVector2Array] = []
var _pad := PackedFloat32Array()
var _box: Array[Rect2] = []
var _icon := PackedByteArray()        # 1 = light / sound / note icon (radius = icon_radius)
var _grid: Dictionary = {}            # Vector2i -> Array of entry indices
var _big: Array = []
var _gs := 512.0
var _stamp := PackedInt32Array()
var _q := 0
var _layers: Dictionary = {}          # layer id -> layer dict
var _first_layer := ""
var _giz: Dictionary = {}             # copy of view.gizmos at build time
var _doc: Dictionary = {}             # wave 9: the document of the last build (fixed-layer switches)


## Window (false) or crossing (true) from the drag direction, AutoCAD convention.
static func is_crossing(start: Vector2, end: Vector2) -> bool:
	return end.x < start.x


## Combination mode from the modifiers: ⇧ adds, ⌘/Ctrl toggles, ⇧⌘ removes, none replaces.
static func mode_of(m: Dictionary) -> String:
	var shift := bool(m.get("shift", false))
	var cmd := bool(m.get("cmd", false))
	if shift and cmd:
		return MODE_REMOVE
	if cmd:
		return MODE_TOGGLE
	if shift:
		return MODE_ADD
	return MODE_REPLACE


## The selection that results from `hits` applied to `base` in `mode`. Order: kept base entries
## first, new hits after them in hit order.
static func combine(base: Array, hits: Array, mode: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if mode == MODE_REPLACE:
		for h: Dictionary in hits:
			out.append({"kind": h["kind"], "id": h["id"]})
		return out
	var hk := {}
	for h: Dictionary in hits:
		hk[str(h["kind"]) + ":" + str(h["id"])] = true
	var bk := {}
	for s: Dictionary in base:
		var key := str(s["kind"]) + ":" + str(s["id"])
		bk[key] = true
		if mode == MODE_ADD or not hk.has(key):
			out.append({"kind": s["kind"], "id": s["id"]})
	if mode == MODE_ADD or mode == MODE_TOGGLE:
		for h: Dictionary in hits:
			var key2 := str(h["kind"]) + ":" + str(h["id"])
			if not bk.has(key2):
				out.append({"kind": h["kind"], "id": h["id"]})
	return out

# ---------------------------------------------------------------- index

func size() -> int:
	return _id.size()


func entry(i: int) -> Dictionary:
	return {"kind": _kind[i], "id": _id[i]}


func kind_of(i: int) -> String:
	return _kind[i]


func id_of(i: int) -> String:
	return _id[i]


func entry_key(i: int) -> String:
	return _kind[i] + ":" + _id[i]


func entry_shape(i: int) -> Dictionary:
	if _icon[i] == 1:
		return {"type": int(_type[i]), "points": _pts[i], "pad": icon_radius, "bounds": _box[i].grow(icon_radius)}
	return {"type": int(_type[i]), "points": _pts[i], "pad": _pad[i], "bounds": _box[i]}


## On-screen radius of light / sound / note icons in map px (changes with the zoom; no rebuild).
func set_icon_radius(r: float) -> void:
	icon_radius = maxf(0.0, r)


## Snapshot the selectable geometry of the editor's document. kinds = the select tool's
## pick_kinds(false); p_icon_radius = gizmo radius of lights / sounds / notes in map px.
func build(ed: MapEditorView, kinds: Array, p_include_locked: bool, p_icon_radius: float) -> void:
	include_locked = p_include_locked
	icon_radius = p_icon_radius
	_doc = ed.doc
	_kind.clear()
	_id.clear()
	_type.clear()
	_pts.clear()
	_pad.clear()
	_box.clear()
	_icon.clear()
	_read_layers(ed.doc)
	# wave 9 (layersedit): hidden groups / fixed layers are never boxed, locked ones only with ⌥
	var hidden_g := MapLayers.hidden_groups(ed.doc)
	var locked_g := MapLayers.locked_groups(ed.doc)
	var view := ed.view
	_giz = (view.gizmos as Dictionary).duplicate()
	var cell := view.get_cell_px()
	for kind: String in kinds:
		var layered := kind in EdOps.LAYER_KINDS
		var lockable := not include_locked and kind != "drawing" and kind in EdOps.LOCK_KINDS
		var giz_key := str(GIZMO_OF.get(kind, ""))
		if not giz_key.is_empty() and kind != "wall" and not bool(_giz.get(giz_key, true)):
			continue      # the whole kind is hidden in the overlay menu
		var lay_ok := {}      # item "layer" value -> eligible (resolved once per kind)
		for it: Variant in ed.arr(kind):
			if not (it is Dictionary):
				continue
			var d: Dictionary = it
			var id := str(d.get("id", ""))
			if id.is_empty():
				continue
			var gid := str(d.get("group", ""))
			if not gid.is_empty() and (hidden_g.has(gid) or (not include_locked and locked_g.has(gid))):
				continue
			if layered or kind == "token":
				var lv := "%s|%s" % [str(d.get("layer", "")), str(d.get("frame", ""))]
				var okv: Variant = lay_ok.get(lv)
				if okv == null:
					okv = _layer_ok(kind, d)
					lay_ok[lv] = okv
				if not okv:
					continue
			if lockable and bool(d.get("locked", false)):
				continue
			match kind:
				"wall":
					if not _wall_visible(d):
						continue
					var wp := Store.points(d.get("points", []))
					if not wp.is_empty():
						_add(kind, id, MapHit.RING if bool(d.get("closed", false)) and wp.size() > 2 else MapHit.POLYLINE, wp, 0.0)
				"light", "sound", "note", "stair":
					_add(kind, id, MapHit.CIRCLE, PackedVector2Array([Store.v2(d.get("pos", [0, 0]))]), 0.0)
					_icon[_icon.size() - 1] = 1
				"token":
					var t := view.get_token_node(id)
					if t != null:
						_add(kind, id, MapHit.CIRCLE, PackedVector2Array([t.position]), t.get_radius_px())
					else:
						var r := maxf(0.1, Store.f(d.get("size", 1.0), 1.0)) * cell * 0.5
						_add(kind, id, MapHit.CIRCLE, PackedVector2Array([Store.v2(d.get("pos", [0, 0]))]), r)
				"region":
					var rp := Store.points(d.get("points", []))
					if rp.size() >= 3:
						_add(kind, id, MapHit.POLYGON, rp, 0.0)
				"object", "image":
					var o := view.item_outline(kind, id)
					if o.size() >= 3:
						_add(kind, id, MapHit.POLYGON, o, 0.0)
				"drawing":
					_add_drawing(id, d, view.get_item_node("drawing", id) as MapDrawing)
				"path":
					var pn := view.get_item_node("path", id) as MapPath
					if pn != null and not pn.get_curve().is_empty():
						var closed := bool(d.get("closed", false)) and pn.get_curve().size() > 2
						_add(kind, id, MapHit.RING if closed else MapHit.POLYLINE, pn.get_curve(), pn.get_width_px() * 0.5)
				_:
					# shape, water, roof, label, trace: the node's outline (filled area / frame)
					var dn := view.get_item_node(kind, id) as MapDecor
					if dn == null or (kind == "trace" and not dn.visible):
						continue
					var ol := dn.get_outline()
					if ol.size() >= 3:
						_add(kind, id, MapHit.POLYGON, ol, 0.0)
	_build_grid(cell)


func _add(kind: String, id: String, type: int, pts: PackedVector2Array, pad: float) -> void:
	_kind.append(kind)
	_id.append(id)
	_type.append(type)
	_pts.append(pts)
	_pad.append(pad)
	_box.append(MapHit.bounds(type, pts, pad))
	_icon.append(0)


func _add_drawing(id: String, d: Dictionary, node: MapDrawing) -> void:
	var pts := Store.points(d.get("points", []))
	if pts.is_empty():
		return
	var w := Store.f(d.get("stroke_width", 4.0), 4.0) * 0.5
	var filled := Store.color(d.get("fill", "#00000000"), Color.TRANSPARENT).a > 0.02
	var dk := str(d.get("kind", "freehand"))
	match dk:
		"text":
			if node == null:
				return
			var b := node.get_bounds()     # measured with the node's font
			_add("drawing", id, MapHit.BOX, PackedVector2Array([b.position, b.end]), 0.0)
		"rect", "ellipse":
			if pts.size() < 2:
				return
			var r := Rect2(pts[0], pts[1] - pts[0]).abs()
			var poly := MapGeo.rect_polygon(r) if dk == "rect" else MapGeo.ellipse_polygon(r, 48)
			_add("drawing", id, MapHit.POLYGON if filled else MapHit.RING, poly, w)
		"polygon":
			_add("drawing", id, MapHit.POLYGON if filled and pts.size() >= 3 else MapHit.RING, pts, w)
		_:
			_add("drawing", id, MapHit.POLYLINE, pts, w)


# ---- eligibility (same rules as MapView.pick)

func _read_layers(doc: Dictionary) -> void:
	_layers.clear()
	_first_layer = ""
	for l: Variant in doc.get("layers", []):
		if l is Dictionary and not str(l.get("id", "")).is_empty() and not _layers.has(str(l["id"])):
			_layers[str(l["id"])] = l
			if _first_layer.is_empty():
				_first_layer = str(l["id"])


# MapView._layer_for(): the item's layer, else the kind's default layer, else the first layer.
func _layer_of(kind: String, d: Dictionary) -> Dictionary:
	var fallback := "ground" if kind == "image" else ("drawings" if kind == "drawing" else str(MapView.DECOR_LAYER.get(kind, "objects")))
	var lid := str(d.get("layer", fallback))
	if _layers.has(lid):
		return _layers[lid]
	if _layers.has(fallback):
		return _layers[fallback]
	return _layers.get(_first_layer, {})


## Overlay switch (MapView.gizmos) that shows each kind on the map.
const GIZMO_OF := {"wall": "walls", "light": "lights", "sound": "sounds", "note": "notes", "region": "regions", "stair": "stairs"}


func _layer_ok(kind: String, d: Dictionary) -> bool:
	var f := MapLayers.item_frame(kind, d, _doc.get("layers", []))
	if not f.is_empty() and (not MapLayers.frame_visible(_doc, f) or (not include_locked and MapLayers.frame_locked(_doc, f))):
		return false
	if kind == "token" or (kind == "object" and MapLayers.OBJECT_FRAMES.has(str(d.get("frame", "")))):
		return true
	var l := _layer_of(kind, d)
	if not bool(l.get("visible", true)):
		return false
	return include_locked or not bool(l.get("locked", false))


# A wall is drawn while the walls overlay is on; a door also shows its badge with the doors overlay.
func _wall_visible(d: Dictionary) -> bool:
	if bool(_giz.get("walls", true)):
		return true
	return int(d.get("door", 0)) != Model.DOOR_NONE and bool(_giz.get("doors", true))


## Same rules as build() for a single item (tests / callers outside a build).
func _eligible(kind: String, d: Dictionary) -> bool:
	if kind in EdOps.LAYER_KINDS and not _layer_ok(kind, d):
		return false
	# drawings carry no lock of their own (click selection ignores the field as well)
	if not include_locked and kind != "drawing" and kind in EdOps.LOCK_KINDS and bool(d.get("locked", false)):
		return false
	if kind == "wall":
		return _wall_visible(d)
	if GIZMO_OF.has(kind):
		return bool(_giz.get(GIZMO_OF[kind], true))
	return true


## The overlay of this item kind is visible (view.gizmos). kind as in MapView.pick ("door" too).
static func gizmo_visible(view: MapView, kind: String, item: Dictionary = {}) -> bool:
	var g: Dictionary = view.gizmos
	match kind:
		"door":
			return bool(g.get("walls", true)) or bool(g.get("doors", true))
		"wall":
			return bool(g.get("walls", true)) or (int(item.get("door", 0)) != Model.DOOR_NONE and bool(g.get("doors", true)))
	return bool(g.get(str(GIZMO_OF.get(kind, "")), true)) if GIZMO_OF.has(kind) else true


# ---- spatial grid

func _build_grid(cell: float) -> void:
	_grid.clear()
	_big.clear()
	_gs = clampf(cell * 4.0, 128.0, 2048.0)
	_stamp.resize(_id.size())
	_stamp.fill(0)
	_q = 0
	for i in _id.size():
		var b: Rect2 = _box[i]
		var c0 := Vector2i(floori(b.position.x / _gs), floori(b.position.y / _gs))
		var c1 := Vector2i(floori(b.end.x / _gs), floori(b.end.y / _gs))
		if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) > BIG_CELLS:
			_big.append(i)
			continue
		for cy in range(c0.y, c1.y + 1):
			for cx in range(c0.x, c1.x + 1):
				var key := Vector2i(cx, cy)
				if _grid.has(key):
					(_grid[key] as Array).append(i)
				else:
					_grid[key] = [i]

# ---------------------------------------------------------------- query

## Entry indices selected by `rect` (map space), ascending (= document order per kind).
func query(rect: Rect2, crossing: bool) -> PackedInt32Array:
	rect = rect.abs()
	if _id.is_empty():
		return PackedInt32Array()
	var out: Array = []
	_q += 1
	# icons sit in the grid as points: widen the scanned cells by their radius
	var cr := rect.grow(icon_radius)
	var c0 := Vector2i(floori(cr.position.x / _gs), floori(cr.position.y / _gs))
	var c1 := Vector2i(floori(cr.end.x / _gs), floori(cr.end.y / _gs))
	var ncells := (c1.x - c0.x + 1) * (c1.y - c0.y + 1)
	if ncells > _grid.size():
		for key: Vector2i in _grid:
			if key.x >= c0.x and key.x <= c1.x and key.y >= c0.y and key.y <= c1.y:
				_scan(_grid[key], rect, crossing, out)
	else:
		for cy in range(c0.y, c1.y + 1):
			for cx in range(c0.x, c1.x + 1):
				var bucket: Variant = _grid.get(Vector2i(cx, cy))
				if bucket != null:
					_scan(bucket, rect, crossing, out)
	_scan(_big, rect, crossing, out)
	var res := PackedInt32Array(out)
	res.sort()
	return res


func _scan(list: Array, rect: Rect2, crossing: bool, out: Array) -> void:
	for i: int in list:
		if _stamp[i] == _q:
			continue
		_stamp[i] = _q
		if test(i, rect, crossing):
			out.append(i)


## Exact test of one entry.
func test(i: int, rect: Rect2, crossing: bool) -> bool:
	var b: Rect2 = _box[i]
	var pad: float = _pad[i]
	if _icon[i] == 1:
		pad = icon_radius
		b = b.grow(pad)
	if MapHit.encloses(rect, b):
		return true
	if not crossing or not MapHit.overlaps(rect, b):
		return false
	return MapHit.touches(_type[i], _pts[i], pad, rect)


## Hits of `rect` as [{kind, id}].
func hits(rect: Rect2, crossing: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in query(rect, crossing):
		out.append(entry(i))
	return out
