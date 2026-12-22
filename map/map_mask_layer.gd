class_name MapMaskLayer
extends Node2D
## Base of the painted map layers (MapTerrain, MapCave): one or two CPU images ("planes") covering
## the whole map at reduced resolution, shown through chunk sprites that all share one
## ShaderMaterial. Edits go through native Image.blend_rect() and only the chunks touched by an
## edit are re-uploaded (once per frame).
##
## Chunk texture layout: (CHUNK + 2 * pad) texels square per plane, planes stacked vertically; the
## sprite shows the inner CHUNK x CHUNK region, the padding makes bilinear filtering (and shader
## taps) seamless across chunks.

## Pixels of the layer changed (emitted once per frame after edits; also after load / clear).
signal changed

const CHUNK := 128
const MAX_SIDE := 4096

var plane_count := 1
## Planes are always RGBA8 with alpha 255 (Image.blend_rect needs equal formats and then is a
## plain lerp); `save_format` is what get_image() / save_png() write (L8 or RGB8).
var format := Image.FORMAT_RGBA8
var save_format := Image.FORMAT_L8
var pad := 1
var fill_color := Color.BLACK
var tex_size := Vector2i.ZERO            # texels
var texel_px := 12.5                     # map px per texel
var map_size := Vector2.ZERO
var planes: Array[Image] = []
var chunk_material: ShaderMaterial
## True once anything was painted / loaded (an untouched layer need not be saved).
var touched := false

var _chunks: Array[Dictionary] = []      # {sprite, tex, cx, cy}
var _cols := 0
var _rows := 0
var _dirty := Rect2i()
var _has_dirty := false
var _flush_queued := false
var _load_gen := 0


func is_configured() -> bool:
	return not planes.is_empty()


## Allocate (or re-allocate) the layer for a map. Existing content is kept if the texel grid is
## unchanged, resampled otherwise.
func configure(p_map_size: Vector2, cell_px: float, texels_per_cell: float) -> void:
	var tpx := cell_px / clampf(texels_per_cell, 1.0, 32.0)
	var side := maxf(p_map_size.x, p_map_size.y)
	if side / tpx > MAX_SIDE:
		tpx = side / MAX_SIDE
	var size := Vector2i(maxi(1, int(ceil(p_map_size.x / tpx))), maxi(1, int(ceil(p_map_size.y / tpx))))
	var same := is_configured() and size == tex_size and is_equal_approx(tpx, texel_px) and p_map_size.is_equal_approx(map_size)
	map_size = p_map_size
	if same:
		return
	var old := planes
	var old_px := texel_px
	var old_size := tex_size
	texel_px = tpx
	tex_size = size
	planes = []
	for i in plane_count:
		var img := Image.create(size.x, size.y, false, format)
		img.fill(fill_color)
		if i < old.size() and old[i] != null and touched:
			# carry content over (map resized: same texel size -> crop / extend; else resample)
			if is_equal_approx(old_px, tpx):
				img.blit_rect(old[i], Rect2i(Vector2i.ZERO, old_size), Vector2i.ZERO)
			else:
				var scaled: Image = old[i].duplicate()
				scaled.resize(maxi(1, int(round(old_size.x * old_px / tpx))), maxi(1, int(round(old_size.y * old_px / tpx))), Image.INTERPOLATE_BILINEAR)
				img.blit_rect(scaled, Rect2i(Vector2i.ZERO, scaled.get_size()), Vector2i.ZERO)
		planes.append(img)
	_build_chunks()
	changed.emit()


## Free all memory (layer disabled).
func clear() -> void:
	_load_gen += 1
	planes = []
	tex_size = Vector2i.ZERO
	touched = false
	_has_dirty = false
	for c in _chunks:
		(c["sprite"] as Node).queue_free()
	_chunks.clear()


func _build_chunks() -> void:
	for c in _chunks:
		(c["sprite"] as Node).queue_free()
	_chunks.clear()
	_has_dirty = false
	_cols = int(ceil(float(tex_size.x) / CHUNK))
	_rows = int(ceil(float(tex_size.y) / CHUNK))
	var span := CHUNK + pad * 2
	for cy in _rows:
		for cx in _cols:
			var s := Sprite2D.new()
			s.centered = false
			s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			s.texture_repeat = CanvasItem.TEXTURE_REPEAT_DISABLED
			s.material = chunk_material
			var tex := ImageTexture.create_from_image(_chunk_image(cx, cy))
			s.texture = tex
			# visible part: inner texels, cut at the map border
			var vw := minf(CHUNK, map_size.x / texel_px - cx * CHUNK)
			var vh := minf(CHUNK, map_size.y / texel_px - cy * CHUNK)
			s.region_enabled = true
			s.region_rect = Rect2(pad, pad, vw, vh)
			s.position = Vector2(cx * CHUNK, cy * CHUNK) * texel_px
			s.scale = Vector2(texel_px, texel_px)
			add_child(s)
			_chunks.append({"sprite": s, "tex": tex, "cx": cx, "cy": cy})
	if chunk_material != null:
		chunk_material.set_shader_parameter("plane_step", 1.0 / float(plane_count))
		chunk_material.set_shader_parameter("texel_uv", Vector2(1.0 / float(span), 1.0 / float(span * plane_count)))
		chunk_material.set_shader_parameter("texel_px", texel_px)


func chunk_count() -> int:
	return _chunks.size()


func _chunk_image(cx: int, cy: int) -> Image:
	var span := CHUNK + pad * 2
	var img := Image.create(span, span * plane_count, false, format)
	img.fill(fill_color)
	var src := Rect2i(cx * CHUNK - pad, cy * CHUNK - pad, span, span)
	var clipped := src.intersection(Rect2i(Vector2i.ZERO, tex_size))
	if clipped.has_area():
		for p in plane_count:
			img.blit_rect(planes[p], clipped, clipped.position - src.position + Vector2i(0, p * span))
	return img


## Mark a texel rectangle as changed (chunks are re-uploaded on the next frame).
func mark_dirty(rect: Rect2i) -> void:
	rect = rect.intersection(Rect2i(Vector2i.ZERO, tex_size))
	if not rect.has_area():
		return
	touched = true
	_dirty = rect if not _has_dirty else _dirty.merge(rect)
	_has_dirty = true
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


func is_pending() -> bool:
	return _flush_queued


func _flush() -> void:
	_flush_queued = false
	flush()


## Upload pending changes now and emit `changed`.
func flush() -> void:
	if not _has_dirty or not is_configured():
		return
	_has_dirty = false
	var r := _dirty.grow(pad)
	var x0 := clampi(r.position.x / CHUNK, 0, _cols - 1)
	var y0 := clampi(r.position.y / CHUNK, 0, _rows - 1)
	var x1 := clampi((r.end.x - 1) / CHUNK, 0, _cols - 1)
	var y1 := clampi((r.end.y - 1) / CHUNK, 0, _rows - 1)
	for cy in range(y0, y1 + 1):
		for cx in range(x0, x1 + 1):
			var c: Dictionary = _chunks[cy * _cols + cx]
			(c["tex"] as ImageTexture).update(_chunk_image(cx, cy))
	changed.emit()

# ================================================================ editing primitives

func to_texel(map_pos: Vector2) -> Vector2:
	return map_pos / texel_px


## Blend `colors[plane]` into every plane with a round brush. radius in map px.
func stamp(map_pos: Vector2, radius_px: float, softness: float, strength: float, colors: Array) -> void:
	if not is_configured():
		return
	var size := maxi(1, int(round(radius_px * 2.0 / texel_px)))
	var c := to_texel(map_pos)
	var dst := Vector2i(int(round(c.x - size * 0.5)), int(round(c.y - size * 0.5)))
	for p in plane_count:
		var b := MapRaster.brush(size, softness, colors[p], strength)
		planes[p].blend_rect(b, Rect2i(0, 0, size, size), dst)
	mark_dirty(Rect2i(dst, Vector2i(size, size)))


## Brush stroke segment from a to b (map px): dabs every ~1/3 radius. The dab at `a` itself is only
## made with include_start (a stroke is: stamp(first) then stroke(prev, cur) per mouse move, so
## partial strengths do not double up at the joints). a == b gives one dab.
func stroke(a: Vector2, b: Vector2, radius_px: float, softness: float, strength: float, colors: Array, include_start: bool = false) -> void:
	if a.distance_to(b) < 0.01:
		stamp(a, radius_px, softness, strength, colors)
		return
	var step := maxf(texel_px, radius_px * 0.35)
	var n := maxi(1, int(ceil(a.distance_to(b) / step)))
	for i in range(0 if include_start else 1, n + 1):
		stamp(a.lerp(b, float(i) / float(n)), radius_px, softness, strength, colors)


## Set every texel of every plane.
func fill_all(colors: Array) -> void:
	if not is_configured():
		return
	for p in plane_count:
		planes[p].fill(colors[p])
	mark_dirty(Rect2i(Vector2i.ZERO, tex_size))


## Fill polygons (map px, even-odd) with `colors[plane]`; feather_px > 0 softens the edge.
func fill_polygons(polys: Array, colors: Array, feather_px: float = 0.0) -> void:
	if not is_configured():
		return
	var box := Rect2()
	var first := true
	for poly: PackedVector2Array in polys:
		if poly.size() < 3:
			continue
		var b := MapGeo.polygon_bounds(poly)
		box = b if first else box.merge(b)
		first = false
	if first:
		return
	var margin := int(ceil(feather_px / texel_px)) * 2 + 2
	var r := Rect2i(Vector2i((box.position / texel_px).floor()) - Vector2i(margin, margin), Vector2i((box.size / texel_px).ceil()) + Vector2i(margin, margin) * 2)
	r = r.intersection(Rect2i(Vector2i.ZERO, tex_size))
	if not r.has_area():
		return
	var xf := Transform2D(0.0, Vector2(1.0 / texel_px, 1.0 / texel_px), 0.0, -Vector2(r.position))
	var levels := 2 if r.size.x * r.size.y < 400000 else 1
	var cache := {}
	for p in plane_count:
		var col: Color = colors[p]
		var key := col.to_html(false)
		if not cache.has(key):
			var cov := MapRaster.coverage(polys, r.size.x, r.size.y, xf, col, Image.FORMAT_RGBA8, levels)
			if feather_px > texel_px:
				cov = MapRaster.blurred(cov, clampi(int(round(log(feather_px / texel_px) / log(2.0))), 1, 5))
			cache[key] = cov
		planes[p].blend_rect(cache[key], Rect2i(Vector2i.ZERO, r.size), r.position)
	mark_dirty(r)


## Blend ready-made RGBA images (one per plane, alpha = weight) at texel position `at`.
func blend_images(images: Array, at: Vector2i) -> void:
	if not is_configured():
		return
	var size := Vector2i.ZERO
	for p in plane_count:
		var src: Image = images[p]
		size = src.get_size()
		planes[p].blend_rect(src, Rect2i(Vector2i.ZERO, size), at)
	mark_dirty(Rect2i(at, size))


## Raw value of a plane at a map position (nearest texel).
func value_at(map_pos: Vector2, plane: int = 0) -> Color:
	if not is_configured():
		return fill_color
	var t := Vector2i(to_texel(map_pos).floor())
	if t.x < 0 or t.y < 0 or t.x >= tex_size.x or t.y >= tex_size.y:
		return fill_color
	return planes[plane].get_pixelv(t)

# ================================================================ persistence

## All planes stacked vertically in one image (what save_png writes).
func get_image() -> Image:
	if not is_configured():
		return null
	if plane_count == 1:
		var one: Image = planes[0].duplicate()
		one.convert(save_format)
		return one
	var img := Image.create(tex_size.x, tex_size.y * plane_count, false, format)
	for p in plane_count:
		img.blit_rect(planes[p], Rect2i(Vector2i.ZERO, tex_size), Vector2i(0, p * tex_size.y))
	img.convert(save_format)
	return img


## Replace the content (image as returned by get_image(); other sizes are resampled).
func set_image(img: Image) -> bool:
	if not is_configured() or img == null or img.is_empty():
		return false
	var work: Image = img.duplicate()
	if work.is_compressed():
		work.decompress()
	work.clear_mipmaps()
	if work.get_format() != format:
		work.convert(format)
	if work.get_size() != Vector2i(tex_size.x, tex_size.y * plane_count):
		work.resize(tex_size.x, tex_size.y * plane_count, Image.INTERPOLATE_BILINEAR)
	for p in plane_count:
		planes[p].blit_rect(work, Rect2i(0, p * tex_size.y, tex_size.x, tex_size.y), Vector2i.ZERO)
	mark_dirty(Rect2i(Vector2i.ZERO, tex_size))
	return true


## Absolute path for a stored `file` value (workspace-relative or absolute).
static func resolve_path(file: String) -> String:
	if file.is_empty():
		return ""
	if file.is_absolute_path():
		return file
	return App.ws(file)


## Workspace-relative form of an absolute path (unchanged if it is outside the workspace).
static func relative_path(path: String) -> String:
	var root := App.ws()
	if not root.ends_with("/"):
		root += "/"
	return path.substr(root.length()) if path.begins_with(root) else path


## False: not on disk yet (Store keeps the mask, tells the user and tries again).
func save_png(path: String) -> bool:
	var img := get_image()
	return img != null and MapTasks.save_png(img, path, true)


## Save on a worker thread (autosave). `done` is called with (ok: bool) on the main thread.
func save_png_async(path: String, done: Callable = Callable()) -> void:
	var img := get_image()
	if img == null:
		if done.is_valid():
			done.call(false)
		return
	MapTasks.spawn(_save_task.bind(img, path, MapTasks.png_ticket(path), done), "MapMaskLayer save")


static func _save_task(img: Image, path: String, ticket: int, done: Callable) -> void:
	var ok := MapTasks.write_png(img, path, ticket, true)
	if done.is_valid():
		done.call_deferred(ok)


func load_png(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var img := Image.load_from_file(path)
	return set_image(img)


## Load on a worker thread; `done` is called with (ok: bool) on the main thread. A newer load /
## clear() cancels an older one.
func load_png_async(path: String, done: Callable = Callable()) -> void:
	_load_gen += 1
	var gen := _load_gen
	if not FileAccess.file_exists(path):
		if done.is_valid():
			done.call(false)
		return
	MapTasks.spawn(_load_task.bind(get_instance_id(), path, gen, done), "MapMaskLayer load")


static func _load_task(oid: int, path: String, gen: int, done: Callable) -> void:
	_load_deliver.call_deferred(oid, gen, Image.load_from_file(path), done)


static func _load_deliver(oid: int, gen: int, img: Image, done: Callable) -> void:
	var o := instance_from_id(oid) as MapMaskLayer
	if o != null:
		o._loaded(gen, img, done)


func _loaded(gen: int, img: Image, done: Callable) -> void:
	var ok := gen == _load_gen and set_image(img)
	if done.is_valid():
		done.call(ok)
