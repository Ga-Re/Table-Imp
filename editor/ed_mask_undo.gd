class_name EdMaskUndo
extends RefCounted
## Undo / redo for the painted layers (terrain splat, cave mask): only the 128-texel tiles a
## gesture touched are kept (PNG-compressed, one colour for a plain tile), never whole-map snapshots.
##
##   undo.begin(ed, "terrain")
##   undo.cover_segment(a, b, radius_px)   # BEFORE every paint call (cheap: each tile is saved once)
##   view.terrain.paint_stroke(...)
##   undo.commit("Paint terrain")          # one undo step for the whole stroke
##
## cover_all() is for whole-layer operations (fill, flood fill, reset): unchanged tiles are dropped
## again on commit.

const TILE := 128

var ed: MapEditorView
var key := "terrain"
var layer: MapMaskLayer
var _tiles: Dictionary = {}       # Vector2i -> Array[Image] (one per plane, state before the gesture)
var _open := false


func is_open() -> bool:
	return _open


func begin(p_ed: MapEditorView, p_key: String) -> bool:
	ed = p_ed
	key = p_key
	layer = ed.view.terrain if key == "terrain" else ed.view.cave
	_tiles = {}
	_open = layer != null and layer.is_configured()
	return _open


func _tile_rect(t: Vector2i) -> Rect2i:
	return Rect2i(t * TILE, Vector2i(TILE, TILE)).intersection(Rect2i(Vector2i.ZERO, layer.tex_size))


## Remember the tiles under a texel rectangle (only those not remembered yet).
func cover(rect: Rect2i) -> void:
	if not _open:
		return
	rect = rect.intersection(Rect2i(Vector2i.ZERO, layer.tex_size))
	if not rect.has_area():
		return
	var t0 := rect.position / TILE
	var t1 := (rect.end - Vector2i.ONE) / TILE
	for ty in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			var t := Vector2i(tx, ty)
			if _tiles.has(t):
				continue
			var r := _tile_rect(t)
			var imgs: Array = []
			for p in layer.plane_count:
				imgs.append(layer.planes[p].get_region(r))
			_tiles[t] = imgs


## Tiles under a brush segment (map px).
func cover_segment(a: Vector2, b: Vector2, radius_px: float) -> void:
	if not _open:
		return
	var pad := Vector2(radius_px, radius_px) + Vector2(layer.texel_px, layer.texel_px) * 3.0
	var lo := (a.min(b) - pad) / layer.texel_px
	var hi := (a.max(b) + pad) / layer.texel_px
	cover(Rect2i(Vector2i(lo.floor()), Vector2i((hi - lo).ceil()) + Vector2i.ONE))


func cover_all() -> void:
	if _open:
		cover(Rect2i(Vector2i.ZERO, layer.tex_size))


## Close the gesture: registers one undo step. Returns false if no texel changed.
func commit(label: String) -> bool:
	if not _open:
		return false
	_open = false
	var list: Array = []
	var bytes := 0
	for t: Vector2i in _tiles:
		var r := _tile_rect(t)
		var before: Array = _tiles[t]
		var now: Array = []
		var same := true
		for p in layer.plane_count:
			var img: Image = layer.planes[p].get_region(r)
			now.append(img)
			if same and img.get_data() != (before[p] as Image).get_data():
				same = false
		if same:
			continue
		var b: Array = []
		var a: Array = []
		for p in layer.plane_count:
			b.append(_pack(before[p]))
			a.append(_pack(now[p]))
			bytes += EdHistory.weigh(b[p]) + EdHistory.weigh(a[p])
		list.append({"pos": r.position, "before": b, "after": a})
	_tiles = {}
	if list.is_empty():
		return false
	var e := ed
	var k := key
	var size := layer.tex_size
	ed.hist.add_custom(label, func() -> void: EdMaskUndo.apply(e, k, size, list, "after"), func() -> void: EdMaskUndo.apply(e, k, size, list, "before"), true, bytes)
	ed.mark_paint_dirty(key)
	return true


## A tile for the history: its colour when every texel is the same (fill, clear), else PNG bytes.
static func _pack(img: Image) -> Variant:
	var c := img.get_pixel(0, 0)
	if img.get_pixel(img.get_width() - 1, img.get_height() - 1) == c and img.get_pixel(img.get_width() / 2, img.get_height() / 2) == c:
		var flat := Image.create(img.get_width(), img.get_height(), false, img.get_format())
		flat.fill(c)
		if flat.get_data() == img.get_data():
			return c
	return img.save_png_to_buffer()


## Throw the gesture away and restore the remembered tiles (ESC).
func abort() -> void:
	if not _open:
		return
	_open = false
	for t: Vector2i in _tiles:
		var r := _tile_rect(t)
		for p in layer.plane_count:
			layer.planes[p].blit_rect(_tiles[t][p], Rect2i(Vector2i.ZERO, r.size), r.position)
		layer.mark_dirty(r)
	_tiles = {}


static func apply(p_ed: MapEditorView, p_key: String, size: Vector2i, list: Array, which: String) -> void:
	if not is_instance_valid(p_ed) or p_ed.doc.is_empty():
		return
	var l: MapMaskLayer = p_ed.view.terrain if p_key == "terrain" else p_ed.view.cave
	if not l.is_configured() or l.tex_size != size:
		return
	for e: Dictionary in list:
		var pos: Vector2i = e["pos"]
		var bufs: Array = e[which]
		var rect := Rect2i()
		for p in mini(l.plane_count, bufs.size()):
			if bufs[p] is Color:
				rect = Rect2i(pos, Vector2i(TILE, TILE)).intersection(Rect2i(Vector2i.ZERO, size))
				l.planes[p].fill_rect(rect, bufs[p])
				continue
			var img := Image.new()
			if img.load_png_from_buffer(bufs[p]) != OK:
				continue
			if img.get_format() != l.planes[p].get_format():
				img.convert(l.planes[p].get_format())
			l.planes[p].blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), pos)
			rect = Rect2i(pos, img.get_size())
		if rect.has_area():
			l.mark_dirty(rect)
	p_ed.mark_paint_dirty(p_key)


# ---------------------------------------------------------------- switching a painted layer on

## Switch doc.terrain / doc.cave on or off and tell the view (no undo entry).
static func set_enabled(p_ed: MapEditorView, p_key: String, on: bool) -> void:
	if not is_instance_valid(p_ed) or p_ed.doc.is_empty():
		return
	var st: Dictionary = p_ed.doc.get(p_key, {})
	st["enabled"] = on
	if on:
		st["file"] = ""       # start blank: the strokes that follow rebuild the content
	if p_key == "terrain":
		p_ed.view.update_terrain()
	else:
		p_ed.view.update_cave()
	p_ed.mark_paint_dirty(p_key)


## Enable a painted layer as an undoable step (first stroke on a map). True if it was switched on now.
static func enable(p_ed: MapEditorView, p_key: String, label: String) -> bool:
	if bool((p_ed.doc.get(p_key, {}) as Dictionary).get("enabled", false)):
		return false
	set_enabled(p_ed, p_key, true)
	p_ed.hist.add_custom(label, func() -> void: EdMaskUndo.set_enabled(p_ed, p_key, true), func() -> void: EdMaskUndo.set_enabled(p_ed, p_key, false))
	return true
